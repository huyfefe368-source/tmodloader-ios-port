/* TMLI single-primary iPhone scene port. Original code, zlib license. */
#ifndef TMLI_UIKIT_SCENE_ADAPTER_H
#define TMLI_UIKIT_SCENE_ADAPTER_H
#if defined(TMLI_SDL2_SINGLE_SCENE)
#import <UIKit/UIKit.h>
#import <TargetConditionals.h>
#if !TARGET_OS_IOS || TARGET_OS_MACCATALYST || TARGET_OS_TV
#error TMLI_SDL2_SINGLE_SCENE supports only iOS/iPadOS
#endif
#if !defined(__IPHONE_OS_VERSION_MAX_ALLOWED) || __IPHONE_OS_VERSION_MAX_ALLOWED < 260000
#error TMLI_SDL2_SINGLE_SCENE requires iPhoneOS SDK 26 or later
#endif
#if !defined(__IPHONE_OS_VERSION_MIN_REQUIRED) || __IPHONE_OS_VERSION_MIN_REQUIRED < 150000
#error TMLI_SDL2_SINGLE_SCENE requires deployment target iOS 15 or later
#endif
UIWindowScene *TMLI_PrimaryWindowScene(void);
UIScreen *TMLI_PrimaryScreen(void);
CGRect TMLI_SceneBounds(void);
UIInterfaceOrientation TMLI_SceneOrientation(void);
void TMLI_DidShowSDLWindow(UIWindow *window);
void TMLI_WillDestroySDLWindow(UIWindow *window);
#endif
#endif
