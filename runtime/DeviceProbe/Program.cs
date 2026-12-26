// SPDX-License-Identifier: MIT
using Foundation;
using UIKit;

namespace TmlIos.DeviceProbe;

public static class Program
{
    public static void Main(string[] args) =>
        UIApplication.Main(args, null, typeof(AppDelegate));
}

[Register("TmlProbeAppDelegate")]
public sealed class AppDelegate : UIApplicationDelegate
{
    // Scene-based lifecycle is required when building with the Xcode 27 SDK.
    public override UISceneConfiguration GetConfiguration(
        UIApplication application, UISceneSession connectingSceneSession,
        UISceneConnectionOptions options) =>
        new UISceneConfiguration("Probe", connectingSceneSession.Role)
        {
            DelegateType = typeof(ProbeSceneDelegate)
        };
}

[Register("TmlProbeSceneDelegate")]
public sealed partial class ProbeSceneDelegate : UIWindowSceneDelegate
{
    public override UIWindow? Window { get; set; }

    public override void WillConnect(UIScene scene, UISceneSession session,
        UISceneConnectionOptions connectionOptions)
    {
        if (scene is not UIWindowScene windowScene)
            return;

        var panel = new UIViewController();
        UIView view = panel.View!;
        view.BackgroundColor = UIColor.SystemBackground;

        var report = new UITextView
        {
            TranslatesAutoresizingMaskIntoConstraints = false,
            Editable = false,
            Selectable = true,
            BackgroundColor = UIColor.SystemBackground,
            TextColor = UIColor.Label,
            Font = UIFont.SystemFontOfSize(17),
            Text = "Starting managed diagnostic…"
        };
        view.AddSubview(report);
        var safeArea = view.SafeAreaLayoutGuide;
        NSLayoutConstraint.ActivateConstraints(new[]
        {
            report.TopAnchor.ConstraintEqualTo(safeArea.TopAnchor, 12),
            report.BottomAnchor.ConstraintEqualTo(safeArea.BottomAnchor, -12),
            report.LeadingAnchor.ConstraintEqualTo(safeArea.LeadingAnchor, 16),
            report.TrailingAnchor.ConstraintEqualTo(safeArea.TrailingAnchor, -16)
        });

        var window = new UIWindow(windowScene) { RootViewController = panel };
        Window = window;
        window.MakeKeyAndVisible();
#if TMLI_MANAGED_GPU_HOST
        render = new GpuSceneSession(windowScene, window, report, new RgbFrameClient());
        if (windowScene.ActivationState == UISceneActivationState.ForegroundActive)
            render.Activate(this);
#else
        report.Text = DeviceReport.GetOrRun();
#endif
    }
}
