"""Source contract for managed scene geometry across UIKit versions.

These checks and the portable C phase tests neither load UIKit nor prove a
physical device frame, JIT, or resolution of a native startup crash.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGED = (ROOT / "runtime/DeviceProbe/GpuSceneLifecycle.cs").read_text()
NATIVE = (ROOT / "graphics/ios-scene-adapter/SDL_uikit_managed_scene.inc").read_text()
WINDOW = (ROOT / "graphics/managed-frame-followon/WindowHost.c").read_text()


def between(text, start, end):
    return text.split(start, 1)[1].split(end, 1)[0]


class ManagedGeometryTests(unittest.TestCase):
    def test_older_os_delegate_signature(self):
        # Keep the older geometry notification on iOS versions that deliver
        # it, but do not expose a newer UIKit class in registrar metadata.
        self.assertIn("override void DidUpdateCoordinateSpace(UIWindowScene", MANAGED)
        self.assertNotIn("UIWindowSceneGeometry", MANAGED)
        self.assertNotIn("override void DidUpdateEffectiveGeometry(", MANAGED)

    def test_active_tick_samples_before_ready_and_draw(self):
        tick = between(MANAGED, "internal void Tick(CADisplayLink sender)", "internal void Disconnect()")
        guard = "if (!active || !attached || !created || completed || disconnected || ending || sender != clock) return;"
        sample = 'GpuNative.Check(GpuNative.TMLI_ManagedSceneGeometry(scene.Handle), "sync scene geometry");'
        self.assertEqual(tick.count(sample), 1)
        self.assertLess(tick.index(guard), tick.index("try {"))
        self.assertLess(tick.index("try {"), tick.index(sample))
        self.assertLess(tick.index(sample), tick.index("GpuNative.TMLI_FrameReady(1)"))
        self.assertLess(tick.index("GpuNative.TMLI_FrameReady(1)"), tick.index("client.Draw("))
        # A native failure throws to the outer cleanup handler; do not use
        # Geometry() here, because it catches internally and returns.
        self.assertNotIn("Geometry();", tick)
        self.assertIn("catch (Exception ex) { Finish(false, ex.ToString()); }", tick)

    def test_availability_and_deduplicated_orientation(self):
        orientation = between(NATIVE, "UIInterfaceOrientation TMLI_SceneOrientation(void)", "/* SDL owns")
        self.assertIn("@available(iOS 26.0, *)", orientation)
        self.assertIn("return scene.effectiveGeometry.interfaceOrientation;", orientation)
        self.assertIn("return scene.interfaceOrientation;", orientation)
        bounds = between(NATIVE, "CGRect TMLI_SceneBounds(void)", "UIInterfaceOrientation TMLI_SceneOrientation(void)")
        self.assertIn("scene.effectiveGeometry.coordinateSpace.bounds", bounds)
        self.assertIn("scene.coordinateSpace.bounds", bounds)
        geometry = between(NATIVE, "TMLI_EXPORT int TMLI_ManagedSceneGeometry(void *handle)", "/* Release the SDL/FNA")
        self.assertIn("if (!TMLI_ManagedOwner(handle)) return -1;", geometry)
        self.assertIn("next != UIInterfaceOrientationUnknown && next != tmliLastOrientation", geometry)
        self.assertLess(geometry.index("tmliLastOrientation = next;"), geometry.index("SDL_OnApplicationDidChangeStatusBarOrientation();"))
        # Drawable dimensions are still sampled independently. A 180-degree
        # rotation need not change width/height to be observed by geometry.
        self.assertIn("SDL_Vulkan_GetDrawableSize(window, width, height);", WINDOW)
        self.assertIn("GpuNative.TMLI_FrameDrawable(out int width, out int height)", MANAGED)

    def test_phase_and_teardown_guards_remain(self):
        pause = between(MANAGED, "internal void Pause(int phase, string name)", "internal void Geometry()")
        self.assertLess(pause.index("active = false;"), pause.index("clock.Paused = true;"))
        self.assertIn("GpuNative.TMLI_ManagedScenePhase(scene.Handle, phase)", pause)
        finish = MANAGED.split("void Finish(bool passed, string detail)", 1)[1]
        for marker in ("ending = true;", "active = false;", "oldClock.Invalidate();", "GpuNative.TMLI_FrameDestroy()", "GpuNative.TMLI_ManagedSceneDetach(scene.Handle)"):
            self.assertIn(marker, finish)
        self.assertLess(finish.index("active = false;"), finish.index("oldClock.Invalidate();"))
        self.assertLess(finish.index("oldClock.Invalidate();"), finish.index("GpuNative.TMLI_FrameDestroy()"))
        self.assertLess(finish.index("GpuNative.TMLI_FrameDestroy()"), finish.index("GpuNative.TMLI_ManagedSceneDetach(scene.Handle)"))
        self.assertNotIn("TMLI_ManagedSceneGeometry(", finish)


if __name__ == "__main__":
    unittest.main()
