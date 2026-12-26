#!/usr/bin/env python3
"""Source-patch contract tests (no fake UIKit, no claim of SDK compilation)."""
import hashlib
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from apply_scene_patch import BASE, EXTRA, HERE, MANAGED_EXTRA

SOURCE = pathlib.Path(sys.argv.pop(1)).resolve()
DIR = "src/video/uikit"
def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
def snapshot(d):
    return {p.name:digest(p) for p in d.iterdir() if p.is_file()}
def patch_cmd(root, *extra):
    return subprocess.run([sys.executable,str(HERE/"apply_scene_patch.py"),"--source",str(root),*extra],
                          capture_output=True,text=True)
class Tests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=pathlib.Path(self.temp.name)/"SDL2"
        self.d=self.root/DIR
        self.d.mkdir(parents=True)
        (self.root/"include").mkdir()
        shutil.copy2(SOURCE/"include/SDL_version.h",self.root/"include")
        for name,dig in BASE.items():
            self.assertEqual(digest(SOURCE/DIR/name),dig)
            shutil.copy2(SOURCE/DIR/name,self.d)
    def test_check_and_apply(self):
        original=snapshot(self.d)
        rc=patch_cmd(self.root,"--check-only")
        self.assertEqual(rc.returncode,0,rc.stderr)
        self.assertEqual(snapshot(self.d),original)
        rc=patch_cmd(self.root)
        self.assertEqual(rc.returncode,0,rc.stderr)
        changed=snapshot(self.d)
        self.assertEqual(set(changed),set(BASE)|set(EXTRA))
        for n in BASE:
            self.assertNotEqual(changed[n],original[n])
            self.assertIn("Copyright (C) 1997-2025 Sam Lantinga",(self.d/n).read_text())
            self.assertIn("modified from SDL 2.32.10",(self.d/n).read_text())
        for n in EXTRA:
            self.assertEqual(changed[n],digest(HERE/n))
        # Fail closed on reapply, without changing patched files.
        self.assertEqual(patch_cmd(self.root).returncode,2)
        self.assertEqual(snapshot(self.d),changed)
    def test_managed_only_bootstrap_and_boundary(self):
        before=snapshot(self.d)
        self.assertEqual(patch_cmd(self.root,"--managed-scene","--check-only").returncode,0)
        self.assertEqual(snapshot(self.d),before)
        rc=patch_cmd(self.root,"--managed-scene")
        self.assertEqual(rc.returncode,0,rc.stderr)
        self.assertEqual(set(snapshot(self.d)),set(BASE)|set(EXTRA)|set(MANAGED_EXTRA))
        unit=(self.d/"SDL_uikitappdelegate.m").read_text()
        for forbidden in ("UIApplicationMain(", "@implementation ", "forward_main", "postFinishLaunch",
                          '#import "SDL_uikit_scene_adapter.inc"'):
            self.assertNotIn(forbidden,unit)
        self.assertIn('#import "SDL_uikit_managed_scene.inc"',unit)
        self.assertIn("#if !defined(TMLI_SDL2_SINGLE_SCENE) || !defined(TMLI_SDL2_MANAGED_SCENE)",unit)
        impl=(self.d/"SDL_uikit_managed_scene.inc").read_text()
        self.assertNotIn("UIApplicationMain(",impl)
        self.assertNotIn("@implementation",impl)
        for fn in ("Attach", "Phase", "Geometry", "Detach"):
            self.assertEqual(impl.count("TMLI_EXPORT int TMLI_ManagedScene"+fn+"("),1)
        for guard in ("NSThread.isMainThread", "UIWindowScene.class", "UIWindowSceneSessionRoleApplication",
                      "UISceneActivationStateForegroundActive", "(__bridge void *)tmliScene == handle",
                      "TMLI_AdoptActiveScene", "TMLI_ManagedPhaseTransition", "SDL_GetVideoDevice()"):
            self.assertIn(guard,impl)
        for n in MANAGED_EXTRA:
            self.assertEqual(digest(self.d/n),digest(HERE/n))
        self.assertEqual(patch_cmd(self.root,"--managed-scene").returncode,2)
    def test_managed_conflict_no_partial_write(self):
        (self.d/MANAGED_EXTRA[1]).write_text("conflict")
        initial=snapshot(self.d)
        self.assertEqual(patch_cmd(self.root,"--managed-scene").returncode,2)
        self.assertEqual(snapshot(self.d),initial)
    def test_bad_pin_no_partial_write(self):
        f=self.d/"SDL_uikitvideo.m"
        with f.open("ab") as a:a.write(b"\n/* drift */\n")
        original=snapshot(self.d)
        rc=patch_cmd(self.root)
        self.assertEqual(rc.returncode,2)
        self.assertIn("unexpected pinned base SHA-256",rc.stderr)
        self.assertEqual(snapshot(self.d),original)
    def test_conflicting_new_file_no_partial_write(self):
        (self.d/EXTRA[0]).write_text("unexpected")
        original=snapshot(self.d)
        self.assertEqual(patch_cmd(self.root).returncode,2)
        self.assertEqual(snapshot(self.d),original)
    def test_manifest(self):
        with (HERE/"SceneManifest.plist").open("rb") as f:
            p=plistlib.load(f)["UIApplicationSceneManifest"]
        self.assertIs(p["UIApplicationSupportsMultipleScenes"],False)
        cfg=p["UISceneConfigurations"]
        self.assertEqual(list(cfg),["UIWindowSceneSessionRoleApplication"])
        self.assertEqual(cfg["UIWindowSceneSessionRoleApplication"],[{
            "UISceneConfigurationName":"TMLISDL2PrimaryScene",
            "UISceneClassName":"UIWindowScene",
            "UISceneDelegateClassName":"TMLIUIKitSceneDelegate"}])
    def test_scene_contract(self):
        rc=patch_cmd(self.root)
        self.assertEqual(rc.returncode,0,rc.stderr)
        app=(self.d/"SDL_uikitappdelegate.m").read_text()
        inc=(self.d/"SDL_uikit_scene_adapter.inc").read_text()
        win=(self.d/"SDL_uikitwindow.m").read_text()
        events=(self.d/"SDL_uikitevents.m").read_text()
        modes=(self.d/"SDL_uikitmodes.m").read_text()
        self.assertIn("TMLI_SceneTransition(&tmliLifecycle, TMLI_START)",app)
        self.assertIn("config.delegateClass = TMLIUIKitSceneDelegate.class",app)
        self.assertIn("initWithWindowScene:scene",win)
        self.assertIn("TMLI_DidShowSDLWindow(data.uiwindow)",win)
        self.assertIn("TMLI_WillDestroySDLWindow(data.uiwindow)",win)
        self.assertIn("if (_this->GL_MakeCurrent)",win)
        self.assertIn("scene.effectiveGeometry.coordinateSpace.bounds",inc)
        self.assertIn("scene.effectiveGeometry.interfaceOrientation",inc)
        self.assertIn("scene != tmliScene",inc)
        self.assertIn("SDL_SendQuit()",inc)
        self.assertIn("SDL_OnApplicationDidEnterBackground()",inc)
        self.assertIn("#if !defined(TMLI_SDL2_SINGLE_SCENE)\n        [notificationCenter addObserver:self selector:@selector(applicationDidBecomeActive)",events)
        self.assertIn("UIScreen *screen = TMLI_PrimaryScreen()",modes)
        self.assertNotIn("[UIApplication sharedApplication].statusBarOrientation",inc)
        self.assertNotIn("[UIScreen mainScreen]",inc)
        self.assertNotIn("initWithFrame:",inc)
if __name__=="__main__":
    unittest.main(verbosity=2)
