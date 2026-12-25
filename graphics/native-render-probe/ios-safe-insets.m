/* SPDX-License-Identifier: MIT. Public SDL2/UIKit only; caller is SDL's app main thread. */
#import <UIKit/UIKit.h>
#include <SDL.h>
#include <SDL_syswm.h>
#include "tmli_touch.h"
int tmli_ios_safe_insets(SDL_Window *window,TMLIMetrics *m) {
    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    if(!SDL_GetWindowWMInfo(window,&info) || info.subsystem!=SDL_SYSWM_UIKIT) return 0;
    UIWindow *w=info.info.uikit.window;
    if(!w || !w.windowScene) return 0;
    UIEdgeInsets i=w.safeAreaInsets;
    m->safe_top=i.top;m->safe_left=i.left;m->safe_bottom=i.bottom;m->safe_right=i.right;
    return 1;
}
