/* TMLI experimental single-primary iPhone scene port. Original code, zlib license.
 * Included by SDL_uikitappdelegate.m only; SDL2 public ABI is unchanged. */
#import "SDL_uikit_scene_state.h"

@interface SDLUIKitDelegate (TMLIStart)
- (void)postFinishLaunch;
@end

@interface TMLIUIKitSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

static __weak UIWindowScene *tmliScene;
static __weak TMLIUIKitSceneDelegate *tmliDelegate;
static __weak UIWindow *tmliPlaceholder;
static TMLISceneState tmliLifecycle;
static UIInterfaceOrientation tmliLastOrientation = UIInterfaceOrientationUnknown;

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

void TMLI_DidShowSDLWindow(UIWindow *window)
{
    if (!tmliScene || window.windowScene != tmliScene) return;
    UIWindow *previous = tmliDelegate.window;
    tmliDelegate.window = window;
    if (previous != window) previous.hidden = YES;
    tmliPlaceholder = nil;
}
void TMLI_WillDestroySDLWindow(UIWindow *window)
{
    if (tmliDelegate.window == window) {
        tmliDelegate.window = nil;
    }
}

static void TMLI_HideUnreplacedPlaceholder(void)
{
    if (tmliPlaceholder && tmliDelegate.window == tmliPlaceholder) {
        tmliPlaceholder.hidden = YES;
        tmliDelegate.window = nil;
    }
    tmliPlaceholder = nil;
}

static void TMLI_OrientationChanged(void)
{
    UIInterfaceOrientation orientation = TMLI_SceneOrientation();
    if (orientation != UIInterfaceOrientationUnknown && orientation != tmliLastOrientation) {
        tmliLastOrientation = orientation;
        if (tmliLifecycle.running && SDL_GetVideoDevice()) {
            SDL_OnApplicationDidChangeStatusBarOrientation();
        }
    }
}

static void TMLI_ForwardLifecycle(TMLISceneEvent event)
{
    unsigned actions = TMLI_SceneTransition(&tmliLifecycle, event);
    if (actions & TMLI_WILL_BG) SDL_OnApplicationWillResignActive();
    if (actions & TMLI_DID_BG) SDL_OnApplicationDidEnterBackground();
    if (actions & TMLI_WILL_FG) SDL_OnApplicationWillEnterForeground();
    if (actions & TMLI_DID_FG) SDL_OnApplicationDidBecomeActive();
    if (actions & TMLI_QUIT) SDL_SendQuit();
    if (actions & TMLI_SCHEDULE) {
        [[SDLUIKitDelegate sharedAppDelegate] performSelector:@selector(postFinishLaunch)
                                                   withObject:nil afterDelay:0.0];
    }
}

@implementation TMLIUIKitSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options
{
    (void)options;
    if (![scene isKindOfClass:UIWindowScene.class] ||
        ![session.role isEqualToString:UIWindowSceneSessionRoleApplication] ||
        tmliScene || tmliLifecycle.phase != TMLI_DETACHED || tmliLifecycle.started) {
        return;
    }
    tmliScene = (UIWindowScene *)scene;
    tmliDelegate = self;
    tmliLastOrientation = UIInterfaceOrientationUnknown;
    TMLI_ForwardLifecycle(TMLI_CONNECT);
    /* A real scene-bound UIKit window during boot. No game/rendering claims. */
    self.window = [[UIWindow alloc] initWithWindowScene:tmliScene];
    tmliPlaceholder = self.window;
    UIViewController *placeholder = [UIViewController new];
    placeholder.view.backgroundColor = UIColor.blackColor;
    self.window.rootViewController = placeholder;
    [self.window makeKeyAndVisible];
    TMLI_OrientationChanged();
}
- (void)sceneDidBecomeActive:(UIScene *)scene
{
    if (scene != tmliScene) return;
    TMLI_OrientationChanged();
    TMLI_ForwardLifecycle(TMLI_ACTIVATE);
}
- (void)sceneWillResignActive:(UIScene *)scene
{
    if (scene == tmliScene) TMLI_ForwardLifecycle(TMLI_RESIGN);
}
- (void)sceneDidEnterBackground:(UIScene *)scene
{
    if (scene == tmliScene) TMLI_ForwardLifecycle(TMLI_ENTER_BG);
}
- (void)sceneWillEnterForeground:(UIScene *)scene
{
    if (scene == tmliScene) TMLI_ForwardLifecycle(TMLI_ENTER_FG);
}
- (void)sceneDidDisconnect:(UIScene *)scene
{
    if (scene != tmliScene) return;
    TMLI_ForwardLifecycle(TMLI_DISCONNECT);
    [NSObject cancelPreviousPerformRequestsWithTarget:[SDLUIKitDelegate sharedAppDelegate]
                                             selector:@selector(postFinishLaunch) object:nil];
    self.window.hidden = YES;
    self.window = nil;
    tmliPlaceholder = nil;
    tmliDelegate = nil;
    tmliScene = nil;
    tmliLastOrientation = UIInterfaceOrientationUnknown;
}
/* iOS 15–25 public callback. Newer SDKs use effectiveGeometry below. */
- (void)windowScene:(UIWindowScene *)scene didUpdateCoordinateSpace:(id<UICoordinateSpace>)space
      interfaceOrientation:(UIInterfaceOrientation)orientation traitCollection:(UITraitCollection *)traits
{
    (void)space; (void)orientation; (void)traits;
    if (scene == tmliScene) TMLI_OrientationChanged();
}
/* iOS 26+ public callback. View-controller layout remains SDL's resize source. */
- (void)windowScene:(UIWindowScene *)scene didUpdateEffectiveGeometry:(UIWindowSceneGeometry *)previous API_AVAILABLE(ios(26.0))
{
    (void)previous;
    if (scene == tmliScene) TMLI_OrientationChanged();
}
@end
