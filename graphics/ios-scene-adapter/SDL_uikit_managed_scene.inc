/* SPDX-License-Identifier: Zlib
 * Single, externally owned UIKit scene for the original managed frame host.
 * In this build no SDL UIKit application or scene delegate implementation exists.
 */
#import "SDL_uikit_managed_phase.h"
#define TMLI_EXPORT __attribute__((visibility("default")))
static __weak UIWindowScene *tmliScene;
static UIInterfaceOrientation tmliLastOrientation = UIInterfaceOrientationUnknown;
static TMLISceneState tmliManagedState;
static BOOL tmliManagedAttached;

UIWindowScene *TMLI_PrimaryWindowScene(void) { return tmliScene; }
UIScreen *TMLI_PrimaryScreen(void) { return tmliScene.screen; }
CGRect TMLI_SceneBounds(void)
{
    UIWindowScene *scene = tmliScene;
    if (!scene) return CGRectZero;
    CGRect frame;
    if (@available(iOS 26.0, *)) {
        frame = scene.effectiveGeometry.coordinateSpace.bounds;
    } else {
        frame = scene.coordinateSpace.bounds;
    }
    frame.origin = CGPointZero;
    return frame;
}
UIInterfaceOrientation TMLI_SceneOrientation(void)
{
    UIWindowScene *scene = tmliScene;
    if (!scene) return UIInterfaceOrientationUnknown;
    if (@available(iOS 26.0, *)) {
        return scene.effectiveGeometry.interfaceOrientation;
    }
    return scene.interfaceOrientation;
}

/* SDL owns its own UIWindow; the host retains and restores the report window. */
void TMLI_DidShowSDLWindow(UIWindow *window) { (void)window; }
void TMLI_WillDestroySDLWindow(UIWindow *window) { (void)window; }

static int TMLI_ManagedOwner(void *handle)
{
    if (!NSThread.isMainThread || !tmliManagedAttached || !handle) return 0;
    return tmliScene != nil && (__bridge void *)tmliScene == handle;
}

/* The handle MUST originate from managed UIWindowScene.Handle, not user data. */
TMLI_EXPORT int TMLI_ManagedSceneAttach(void *handle)
{
    if (!NSThread.isMainThread || !handle || tmliManagedAttached ||
        tmliScene || tmliManagedState.phase != TMLI_DETACHED || SDL_GetVideoDevice())
        return -1;
    UIWindowScene *scene = (__bridge UIWindowScene *)handle;
    if (![scene isKindOfClass:UIWindowScene.class] ||
        ![scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication] ||
        scene.activationState != UISceneActivationStateForegroundActive)
        return -2;
    if (TMLI_AdoptActiveScene(&tmliManagedState) < 0) return -3;
    tmliScene = scene;
    tmliManagedAttached = YES;
    tmliLastOrientation = TMLI_SceneOrientation();
    /* Deliberately never dispatch TMLI_SCHEDULE or call postFinishLaunch. */
    return 0;
}

/* 1=will resign, 2=entered background, 3=will enter foreground, 4=became active. */
TMLI_EXPORT int TMLI_ManagedScenePhase(void *handle, int event)
{
    if (!TMLI_ManagedOwner(handle)) return -1;
    unsigned act;
    int active = TMLI_ManagedPhaseTransition(&tmliManagedState, event, &act);
    if (active < 0) return -1;
    if (SDL_GetVideoDevice()) {
        if (act & TMLI_WILL_BG) SDL_OnApplicationWillResignActive();
        if (act & TMLI_DID_BG) SDL_OnApplicationDidEnterBackground();
        if (act & TMLI_WILL_FG) SDL_OnApplicationWillEnterForeground();
        if (act & TMLI_DID_FG) SDL_OnApplicationDidBecomeActive();
    }
    return active;
}

TMLI_EXPORT int TMLI_ManagedSceneGeometry(void *handle)
{
    if (!TMLI_ManagedOwner(handle)) return -1;
    UIInterfaceOrientation next = TMLI_SceneOrientation();
    if (next != UIInterfaceOrientationUnknown && next != tmliLastOrientation) {
        tmliLastOrientation = next;
        if (SDL_GetVideoDevice()) SDL_OnApplicationDidChangeStatusBarOrientation();
    }
    return 0;
}

/* Release the SDL/FNA device/window before this call, on the same main thread. */
TMLI_EXPORT int TMLI_ManagedSceneDetach(void *handle)
{
    if (!TMLI_ManagedOwner(handle) || SDL_GetVideoDevice()) return -1;
    (void)TMLI_SceneTransition(&tmliManagedState, TMLI_DISCONNECT);
    tmliManagedState = (TMLISceneState){0};
    tmliManagedAttached = NO;
    tmliScene = nil;
    tmliLastOrientation = UIInterfaceOrientationUnknown;
    return 0;
}
#undef TMLI_EXPORT

/* Keep SDL's public ABI present without letting a caller start a second app. */
int SDL_UIKitRunApp(int argc, char *argv[], SDL_main_func mainFunction)
{
    (void)argc; (void)argv; (void)mainFunction;
    return SDL_SetError("The managed host already owns the UIKit application");
}
