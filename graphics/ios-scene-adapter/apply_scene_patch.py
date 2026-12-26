#!/usr/bin/env python3
"""Apply original TMLI opt-in patch to exact SDL2 2.32.10 source copy only."""
import argparse, hashlib, pathlib, sys
HERE = pathlib.Path(__file__).resolve().parent
BASE = {
    "SDL_uikitappdelegate.m": "97b59c6205da0cb8c3f0be852db183eb96f4e8e4bc022be0491b36f07403c59b",
    "SDL_uikitevents.m": "3c3e6224606af9724deabf375cab04cbb55f3b90f796bfddaa2263530732c50f",
    "SDL_uikitwindow.m": "1e1b9ddba8c69f7f5289c8bec8a60113e9b5e27304116405ce430dcb709a62d5",
    "SDL_uikitvideo.m": "c97cee172db90df72be4c3dde214de6948417ad6b711dc84de8564b040637775",
    "SDL_uikitmodes.m": "c01f623e3cd43ace8bc8d4b84b9d4351dc98ccaa69fcd9a4923428eacb54fb4f",
    "SDL_uikitmessagebox.m": "74316ee1f272f013a4efe8e6a5c72c0a850eeff205ec3a69a65af635923a9e40",
}
EXTRA = ("SDL_uikit_scene_state.h", "SDL_uikit_scene_adapter.h", "SDL_uikit_scene_adapter.inc")
MANAGED_EXTRA = ("SDL_uikit_managed_phase.h", "SDL_uikit_managed_scene.inc")
MARK = "/* TMLI: opt-in single-primary UIScene integration (modified from SDL 2.32.10). */\n"
GUARD = "defined(TMLI_SDL2_SINGLE_SCENE)"
def replace(s, old, new, count=1):
    if s.count(old) != count:
        raise ValueError(f"expected {count} matches, got {s.count(old)}: {old[:100]!r}")
    return s.replace(old, new)
def choice(old, new):
    return f"#if {GUARD}\n{new}\n#else\n{old}\n#endif"
def disabled(old):
    return f"#if !{GUARD}\n{old}\n#endif"
def enabled(new):
    return f"#if {GUARD}\n{new}\n#endif"
def patch(src):
    out = {n: MARK + v for n,v in src.items()}
    for n in out:
        s=out[n]
        # Include only after SDL's driver compile guard, not in desktop builds.
        key = "#ifdef SDL_VIDEO_DRIVER_UIKIT"
        # SDL2 source writes #if SDL_VIDEO_DRIVER_UIKIT.
        key2 = "#if SDL_VIDEO_DRIVER_UIKIT"
        k = key if key in s else key2
        out[n]=replace(s,k,k+'\n\n#import "SDL_uikit_scene_adapter.h"')
    n="SDL_uikitappdelegate.m"; s=out[n]
    # Do not compile deprecated app-global launch-image/orientation helpers in
    # the scene variant; UIKit supplies the app's launch screen.
    begin=s.index("#if !TARGET_OS_TV\n/* Load a launch image")
    end=s.index("@implementation SDLUIKitDelegate {",begin)
    s=s[:begin]+disabled(s[begin:end].rstrip())+"\n\n"+s[end:]
    s=replace(s,"@implementation SDLUIKitDelegate {",enabled('#import "SDL_uikit_scene_adapter.inc"')+"\n\n@implementation SDLUIKitDelegate {")
    s=replace(s,"- (void)postFinishLaunch\n{","- (void)postFinishLaunch\n{\n"+enabled("    if (!tmliScene || !(TMLI_SceneTransition(&tmliLifecycle, TMLI_START) & TMLI_BEGIN)) return;"))
    s=replace(s,"    SDL_iPhoneSetEventPump(SDL_FALSE);","    SDL_iPhoneSetEventPump(SDL_FALSE);\n"+enabled("    TMLI_SceneTransition(&tmliLifecycle, TMLI_RETURN);\n    TMLI_HideUnreplacedPlaceholder();"))
    s=replace(s,"#ifdef SDL_IPHONE_LAUNCHSCREEN","#if defined(SDL_IPHONE_LAUNCHSCREEN) && !"+GUARD)
    s=replace(s,"    SDL_SetMainReady();\n    [self performSelector:@selector(postFinishLaunch) withObject:nil afterDelay:0.0];","    SDL_SetMainReady();\n"+disabled("    [self performSelector:@selector(postFinishLaunch) withObject:nil afterDelay:0.0];"))
    s=replace(s,"- (UIWindow *)window\n{",enabled('''- (UISceneConfiguration *)application:(UIApplication *)application
             configurationForConnectingSceneSession:(UISceneSession *)session
             options:(UISceneConnectionOptions *)options
{
    (void)application; (void)options;
    UISceneConfiguration *config = [[UISceneConfiguration alloc]
        initWithName:@"TMLISDL2PrimaryScene" sessionRole:session.role];
    if ([session.role isEqualToString:UIWindowSceneSessionRoleApplication]) {
        config.sceneClass = UIWindowScene.class;
        config.delegateClass = TMLIUIKitSceneDelegate.class;
    }
    return config;
}''')+"\n\n- (UIWindow *)window\n{")
    s=replace(s,"    return nil;\n}\n\n- (void)setWindow:",choice("    return nil;","    return tmliDelegate.window;")+"\n}\n\n- (void)setWindow:")
    out[n]=s
    n="SDL_uikitevents.m"; s=out[n]
    start="        [notificationCenter addObserver:self selector:@selector(applicationDidBecomeActive)"
    i=s.index(start); j=s.index("        [notificationCenter addObserver:self selector:@selector(applicationWillTerminate)",i)
    s=s[:i]+disabled(s[i:j].rstrip())+"\n"+s[j:]
    s=replace(s,"#if !TARGET_OS_TV\n        [notificationCenter addObserver:self selector:@selector(applicationDidChangeStatusBarOrientation)", "#if !TARGET_OS_TV && !"+GUARD+"\n        [notificationCenter addObserver:self selector:@selector(applicationDidChangeStatusBarOrientation)")
    out[n]=s
    n="SDL_uikitwindow.m"; s=out[n]
    screen_expr="(TMLI_PrimaryScreen())"
    # Replace primary-screen references in this file with compile-time-selected
    # equivalent; legacy non-opt-in mode remains [UIScreen mainScreen].
    s=replace(s,'#import "SDL_uikit_scene_adapter.h"', '#import "SDL_uikit_scene_adapter.h"\n'+choice('#define TMLI_WINDOW_PRIMARY_SCREEN ([UIScreen mainScreen])','#define TMLI_WINDOW_PRIMARY_SCREEN '+screen_expr))
    s=s.replace('[UIScreen mainScreen]', 'TMLI_WINDOW_PRIMARY_SCREEN')
    # Restore original macro's right-hand side.
    s=replace(s,'#define TMLI_WINDOW_PRIMARY_SCREEN (TMLI_WINDOW_PRIMARY_SCREEN)','#define TMLI_WINDOW_PRIMARY_SCREEN ([UIScreen mainScreen])')
    s=replace(s,"#if !TARGET_OS_TV\n    if (displaydata.uiscreen == TMLI_WINDOW_PRIMARY_SCREEN)", "#if !TARGET_OS_TV && !"+GUARD+"\n    if (displaydata.uiscreen == TMLI_WINDOW_PRIMARY_SCREEN)")
    i=s.index("        /* If monitor has a resolution"); j=s.index("        if (SetupWindowData(",i)
    legacy=s[i:j].rstrip()
    scene='''        UIWindowScene *scene = TMLI_PrimaryWindowScene();
        if (!scene || data.uiscreen != scene.screen) {
            return SDL_SetError("SDL expects an attached primary UIWindowScene");
        }
        uiwindow = [[SDL_uikitwindow alloc] initWithWindowScene:scene];
        if (!uiwindow) return SDL_OutOfMemory();
        uiwindow.frame = TMLI_SceneBounds();'''
    s=s[:i]+choice(legacy,scene)+"\n\n"+s[j:]
    s=replace(s,"#if !TARGET_OS_TV\n        const CGSize origsize", "#if !TARGET_OS_TV && !"+GUARD+"\n        const CGSize origsize")
    s=replace(s,"        [data.uiwindow makeKeyAndVisible];","        [data.uiwindow makeKeyAndVisible];\n"+enabled("        TMLI_DidShowSDLWindow(data.uiwindow);"))
    s=replace(s,"    _this->GL_MakeCurrent(_this, _this->current_glwin, _this->current_glctx);",choice("    _this->GL_MakeCurrent(_this, _this->current_glwin, _this->current_glctx);","    if (_this->GL_MakeCurrent) {\n        _this->GL_MakeCurrent(_this, _this->current_glwin, _this->current_glctx);\n    }"))
    i=s.index("        if (window->flags &",s.index("static void UIKit_UpdateWindowBorder")); j=s.index("        [viewcontroller setNeedsStatusBarAppearanceUpdate];",i)
    s=s[:i]+disabled(s[i:j].rstrip())+"\n\n"+s[j:]
    s=replace(s,"            data.uiwindow.rootViewController = nil;",enabled("            TMLI_WillDestroySDLWindow(data.uiwindow);")+"\n            data.uiwindow.rootViewController = nil;")
    out[n]=s
    n="SDL_uikitvideo.m"; s=out[n]
    i=s.index("    SDL_WindowData *data =",s.index("CGRect UIKit_ComputeViewFrame")); j=s.index("\n}",i)
    s=s[:i]+choice(s[i:j],'''    SDL_WindowData *data = (__bridge SDL_WindowData *) window->driverdata;
    (void)screen;
    if (data != nil && data.uiwindow != nil) return data.uiwindow.bounds;
    return TMLI_SceneBounds();''')+s[j:]
    out[n]=s
    n="SDL_uikitmodes.m"; s=out[n]
    s=replace(s,'#import "SDL_uikit_scene_adapter.h"', '#import "SDL_uikit_scene_adapter.h"\n'+choice('#define TMLI_MODE_PRIMARY_SCREEN ([UIScreen mainScreen])\n#define TMLI_MODE_ORIENTATION ([UIApplication sharedApplication].statusBarOrientation)','#define TMLI_MODE_PRIMARY_SCREEN (TMLI_PrimaryScreen())\n#define TMLI_MODE_ORIENTATION (TMLI_SceneOrientation())'))
    s=s.replace('[UIScreen mainScreen]', 'TMLI_MODE_PRIMARY_SCREEN').replace('[UIApplication sharedApplication].statusBarOrientation','TMLI_MODE_ORIENTATION')
    s=replace(s,'#define TMLI_MODE_PRIMARY_SCREEN (TMLI_MODE_PRIMARY_SCREEN)','#define TMLI_MODE_PRIMARY_SCREEN ([UIScreen mainScreen])')
    s=replace(s,'#define TMLI_MODE_ORIENTATION (TMLI_MODE_ORIENTATION)','#define TMLI_MODE_ORIENTATION ([UIApplication sharedApplication].statusBarOrientation)')
    s=replace(s,'        return UIInterfaceOrientationIsLandscape(TMLI_MODE_ORIENTATION);',enabled('''        if (TMLI_MODE_ORIENTATION == UIInterfaceOrientationUnknown) {
            CGRect frame = TMLI_SceneBounds();
            return frame.size.width > frame.size.height;
        }''')+'\n        return UIInterfaceOrientationIsLandscape(TMLI_MODE_ORIENTATION);')
    i=s.index("        for (UIScreen *uiscreen in [UIScreen screens])"); j=s.index("#if !TARGET_OS_TV",i)
    s=s[:i]+choice(s[i:j].rstrip(),'''        UIScreen *screen = TMLI_PrimaryScreen();
        if (!screen) return SDL_SetError("No attached primary UIWindowScene");
        if (UIKit_AddDisplay(screen, SDL_FALSE) < 0) return -1;''')+"\n"+s[j:]
    s=replace(s,"        [SDL_DisplayWatch start];",disabled("        [SDL_DisplayWatch start];"))
    s=replace(s,"    [SDL_DisplayWatch stop];",disabled("    [SDL_DisplayWatch stop];"))
    s=replace(s,"        [data.uiscreen setCurrentMode:modedata.uiscreenmode];",choice("        [data.uiscreen setCurrentMode:modedata.uiscreenmode];",'''        /* Scene geometry belongs to UIKit, not SDL display mode requests. */
        if (!CGSizeEqualToSize(data.uiscreen.currentMode.size, modedata.uiscreenmode.size)) {
            return SDL_SetError("Physical display mode changes are unsupported in single-scene mode");
        }'''))
    s=replace(s,"        CGRect frame = data.uiscreen.bounds;",choice("        CGRect frame = data.uiscreen.bounds;","        CGRect frame = TMLI_SceneBounds();\n        (void)data;"))
    s=replace(s,"    BOOL isLandscape = UIInterfaceOrientationIsLandscape(TMLI_MODE_ORIENTATION);","    UIInterfaceOrientation interfaceOrientation = TMLI_MODE_ORIENTATION;\n"+enabled("    if (interfaceOrientation == UIInterfaceOrientationUnknown) return;")+"\n    BOOL isLandscape = UIInterfaceOrientationIsLandscape(interfaceOrientation);")
    s=replace(s,"        switch (TMLI_MODE_ORIENTATION) {","        switch (interfaceOrientation) {")
    out[n]=s
    n="SDL_uikitmessagebox.m"; s=out[n]
    s=replace(s,"        alertwindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];",choice("        alertwindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];",'''        UIWindowScene *scene = TMLI_PrimaryWindowScene();
        if (!scene) return NO;
        alertwindow = [[UIWindow alloc] initWithWindowScene:scene];
        if (!alertwindow) return NO;'''))
    out[n]=s
    return out
def managed_app_delegate(patched):
    # Preserve SDL's pinned imports and UIKit platform guard, but compile no native
    # app bootstrap or delegate classes at all in this separately prepared variant.
    start = "static SDL_main_func forward_main;"
    end = "#endif /* SDL_VIDEO_DRIVER_UIKIT */"
    if patched.count(start) != 1 or patched.count(end) != 1:
        raise ValueError("unknown SDL UIKit bootstrap boundaries")
    prefix, body = patched.split(start)
    _, suffix = body.split(end)
    return prefix + """#if !defined(TMLI_SDL2_SINGLE_SCENE) || !defined(TMLI_SDL2_MANAGED_SCENE)
#error Managed scene SDL requires both single-scene and managed-scene build flags
#endif
#import "SDL_uikit_managed_scene.inc"

""" + end + suffix

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--source",required=True,type=pathlib.Path,help="fresh disposable exact SDL2 2.32.10 source tree")
    ap.add_argument("--check-only",action="store_true",help="validate and plan without writing")
    ap.add_argument("--managed-scene", action="store_true", help="replace SDL UIKit bootstrap with externally owned scene shim")
    args=ap.parse_args()
    root=args.source.resolve()
    d=root/"src/video/uikit"
    try:
        if not d.is_dir() or not (root/"include/SDL_version.h").is_file(): raise ValueError("not an SDL2 source tree")
        raw={}
        for n,digest in BASE.items():
            path=d/n
            if path.is_symlink(): raise ValueError(f"symlinked base: {n}")
            content=path.read_bytes()
            if hashlib.sha256(content).hexdigest()!=digest: raise ValueError(f"unexpected pinned base SHA-256: {n}")
            raw[n]=content.decode("utf-8")
        extras = EXTRA + (MANAGED_EXTRA if args.managed_scene else ())
        for n in extras:
            if (d/n).exists() or (d/n).is_symlink(): raise ValueError(f"unexpected existing file: {n}")
        modified=patch(raw)
        if args.managed_scene:
            n = "SDL_uikitappdelegate.m"
            modified[n] = managed_app_delegate(modified[n])
        artifacts={n:modified[n].encode("utf-8") for n in modified}
        artifacts.update({n:(HERE/n).read_bytes() for n in extras})
        if not args.check_only:
            # All expected hashes, anchors and added paths were validated above.
            for n,content in artifacts.items():
                (d/n).write_bytes(content)
        for n,content in artifacts.items():
            print(f"{hashlib.sha256(content).hexdigest()}  {n}")
        print("CHECK PASS (no writes)" if args.check_only else "PATCH APPLIED (opt-in macro still required)")
    except (ValueError,OSError) as e:
        print(f"scene patch refused: {e}",file=sys.stderr)
        return 2
    return 0
if __name__=="__main__":
    raise SystemExit(main())
