// SPDX-License-Identifier: MIT
#if TMLI_MANAGED_GPU_HOST
using CoreAnimation;
using Foundation;
using ObjCRuntime;
using UIKit;

namespace TmlIos.DeviceProbe;

public sealed partial class ProbeSceneDelegate
{
    GpuSceneSession? render;
    public override void DidBecomeActive(UIScene scene) => render?.Activate(this);
    public override void WillResignActive(UIScene scene) => render?.Pause(1, "will resign active");
    public override void DidEnterBackground(UIScene scene) => render?.Pause(2, "did enter background");
    public override void WillEnterForeground(UIScene scene) => render?.Pause(3, "will enter foreground");
    public override void DidDisconnect(UIScene scene)
    {
        render?.Disconnect();
        render = null;
        Window = null;
    }

    public override void DidUpdateCoordinateSpace(UIWindowScene windowScene, IUICoordinateSpace previousCoordinateSpace,
        UIInterfaceOrientation previousInterfaceOrientation, UITraitCollection previousTraitCollection) => render?.Geometry();

    [Export("tmliRenderTick:")]
    public void RenderTick(CADisplayLink link) => render?.Tick(link);
}

internal sealed class GpuSceneSession
{
    readonly UIWindowScene scene;
    readonly UIWindow reportWindow;
    readonly UITextView view;
    readonly IManagedFrameClient client;
    readonly System.Text.StringBuilder lines = new();
    StreamWriter? output;
    CADisplayLink? clock;
    IntPtr device, window;
    bool active, attached, created, completed, disconnected, ending;
    double lastTick;
    int lastWidth = -1, lastHeight = -1;
    double noDrawableTime;

    internal GpuSceneSession(UIWindowScene scene, UIWindow reportWindow, UITextView view, IManagedFrameClient client)
    {
        this.scene = scene;
        this.reportWindow = reportWindow;
        this.view = view;
        this.client = client;
        string file = "managed-render-" + Guid.NewGuid().ToString("D") + ".txt";
        try
        {
            string folder = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            output = new StreamWriter(Path.Combine(folder, file), false) { AutoFlush = true };
        }
        catch (Exception ex) { Note("Report file unavailable: " + ex.Message); }
        Note("TMLI MANAGED RENDER HOST");
        Note("Started UTC: " + DateTimeOffset.UtcNow.ToString("O"));
        if (output != null) Note("Files > On My iPhone > this app > " + file);
        Note("Original renderer client. No Terraria engine, game, mods or native JIT tested.");
        Note("Waiting for foreground activation.");
    }

    void Note(string message)
    {
        lines.AppendLine(message);
        try { output?.WriteLine(message); }
        catch (Exception ex) {
            lines.AppendLine("Report write failed: " + ex.Message);
            var failed = output; output = null;
            try { failed?.Dispose(); } catch (IOException) { }
        }
        Console.WriteLine(message);
        view.Text = lines.ToString();
    }

    internal void Activate(ProbeSceneDelegate owner)
    {
        if (disconnected || ending) return;
        if (completed) { reportWindow.MakeKeyAndVisible(); return; }
        if (active) return;
        active = true;
        lastTick = 0;
        try {
            if (!attached) {
                Note("Stage: bind active UIKit scene before SDL video initialization");
                GpuNative.Check(GpuNative.TMLI_ManagedSceneAttach(scene.Handle), "attach");
                attached = true;
            }
            int phase = GpuNative.TMLI_ManagedScenePhase(scene.Handle, 4);
            GpuNative.Check(phase, "activate");
            if (phase != 1) throw new InvalidOperationException("native scene stayed inactive");
            if (!created) {
                Note("Stage: create SDL window + FNA3D device (fixed 320x180)");
                int rc = GpuNative.TMLI_FrameCreate(out window, out device);
                GpuNative.Check(rc, "create");
                created = true;
                if (window == IntPtr.Zero || device == IntPtr.Zero)
                    throw new InvalidOperationException("create returned null handle");
            }
            if (clock == null) {
                clock = CADisplayLink.Create(owner, new Selector("tmliRenderTick:"));
                clock.Paused = true;
                clock.AddToRunLoop(NSRunLoop.Main, NSRunLoopMode.Common);
            }
            clock.Paused = false;
            Note("Active; display link running.");
        } catch (Exception ex) { Finish(false, ex.ToString()); }
    }

    internal void Pause(int phase, string name)
    {
        if (completed || disconnected || ending) return;
        active = false;
        lastTick = 0;
        if (clock != null) clock.Paused = true;
        try {
            if (attached) GpuNative.Check(GpuNative.TMLI_ManagedScenePhase(scene.Handle, phase), name);
            Note("Lifecycle: " + name);
        } catch (Exception ex) { Finish(false, ex.ToString()); }
    }

    internal void Geometry()
    {
        if (!attached || completed || disconnected || ending) return;
        try { GpuNative.Check(GpuNative.TMLI_ManagedSceneGeometry(scene.Handle), "geometry"); }
        catch (Exception ex) { Finish(false, ex.ToString()); }
    }

    internal void Tick(CADisplayLink sender)
    {
        if (!active || !attached || !created || completed || disconnected || ending || sender != clock) return;
        try {
            // The legacy UIKit callback may not be delivered on new systems.
            // Sample native scene geometry on every active tick instead of
            // exposing a newer SDK-only Objective-C type in the managed delegate.
            // The native bridge selects the available API and deduplicates rotations.
            GpuNative.Check(GpuNative.TMLI_ManagedSceneGeometry(scene.Handle), "sync scene geometry");
            double now = sender.Timestamp;
            double dt = lastTick == 0 ? 0 : Math.Clamp(now - lastTick, 0, 0.1);
            lastTick = now;
            int ready = GpuNative.TMLI_FrameReady(1);
            GpuNative.Check(ready, "ready");
            if (ready == 0) {
                if ((noDrawableTime += dt) >= 15.0) throw new TimeoutException("No drawable while active for 15s.");
                return;
            }
            GpuNative.Check(GpuNative.TMLI_FrameDrawable(out int width, out int height), "drawable");
            if (width <= 0 || height <= 0) {
                if ((noDrawableTime += dt) >= 15.0) throw new TimeoutException("Drawable remained zero-sized for 15s.");
                return;
            }
            noDrawableTime = 0;
            if (width != lastWidth || height != lastHeight) {
                lastWidth = width; lastHeight = height;
                Note("Drawable pixels: " + width + "x" + height);
            }
            if (client.Draw(device, window, dt, Note)) Finish(true, client.Summary);
        } catch (Exception ex) { Finish(false, ex.ToString()); }
    }

    internal void Disconnect()
    {
        disconnected = true;
        active = false;
        if (!completed) Finish(false, "Scene disconnected before completion; no pass.");
    }

    void Finish(bool passed, string detail)
    {
        if (ending || completed) return;
        ending = true;
        active = false;
        Note(detail);
        void Cleanup(Action action, string name) {
            try { action(); }
            catch (Exception ex) { passed = false; Note("Cleanup " + name + " failed: " + ex); }
        }
        if (clock != null) {
            var oldClock = clock; clock = null;
            Cleanup(() => { oldClock.Paused = true; oldClock.Invalidate(); oldClock.Dispose(); }, "display link");
        }
        Cleanup(client.Dispose, "client");
        if (created) {
            Cleanup(() => GpuNative.Check(GpuNative.TMLI_FrameDestroy(), "destroy"), "frame");
            created = false; device = window = IntPtr.Zero;
        }
        if (attached) {
            Cleanup(() => GpuNative.Check(GpuNative.TMLI_ManagedSceneDetach(scene.Handle), "detach"), "scene");
            attached = false;
        }
        completed = true;
        Note(passed ? "FINAL MANAGED GPU READBACK PASS" : "FINAL MANAGED GPU READBACK INCOMPLETE");
        Note("Readback and swap requests do not prove visibility, JIT or gameplay.");
        Cleanup(() => { output?.Dispose(); output = null; }, "report");
        ending = false;
        if (!disconnected && scene.ActivationState == UISceneActivationState.ForegroundActive)
            reportWindow.MakeKeyAndVisible();
    }
}
#endif
