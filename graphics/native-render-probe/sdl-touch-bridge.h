/* SPDX-License-Identifier: MIT. Diagnostic adapter for the SDL window owned by this process. */
#ifndef TMLI_SDL_TOUCH_BRIDGE_H
#define TMLI_SDL_TOUCH_BRIDGE_H
#include <SDL.h>
#include "tmli_touch.h"

typedef struct {
    TMLIInput *state;
    SDL_Window *window;
    Uint32 window_id;
    int app_active, focused, visible;
} TMLISDLTouch;

/* The diagnostic uses window-point coordinates; a real game's viewport and
   HUD layout must configure their own logical coordinate transform. */
#ifdef __IPHONEOS__
int tmli_ios_safe_insets(SDL_Window *, TMLIMetrics *);
#endif
static int tmli_sdl_touch_layout(TMLISDLTouch *b) {
    int w=0,h=0;
    SDL_GetWindowSize(b->window,&w,&h);
    TMLIMetrics m={(double)w,(double)h,(double)w,(double)h,0,0,0,0};
#ifdef __IPHONEOS__
    if(!tmli_ios_safe_insets(b->window,&m)) {
        (void)tmli_input_configure(b->state,NULL); return 0;
    }
#endif
    return (int)tmli_input_configure(b->state,&m);
}
static int tmli_sdl_touch_init(TMLISDLTouch *b,SDL_Window *w) {
    *b=(TMLISDLTouch){.window=w,.window_id=SDL_GetWindowID(w),
                     .app_active=1,.focused=1,.visible=1};
    b->state=tmli_input_create();
    if(b->state) (void)tmli_sdl_touch_layout(b); /* UIKit scene can still be laying out. */
    return b->state!=NULL;
}
static void tmli_sdl_touch_event(TMLISDLTouch *b,const SDL_Event *e) {
    switch(e->type) {
    case SDL_APP_TERMINATING: case SDL_QUIT:
    case SDL_APP_WILLENTERBACKGROUND: case SDL_APP_DIDENTERBACKGROUND:
        b->app_active=0;tmli_input_cancel_all(b->state);return;
    case SDL_APP_DIDENTERFOREGROUND:
        b->app_active=1;return;
    case SDL_WINDOWEVENT:
        if(e->window.windowID!=b->window_id) return;
        switch(e->window.event) {
        case SDL_WINDOWEVENT_FOCUS_LOST:
            b->focused=0;tmli_input_cancel_all(b->state);return;
        case SDL_WINDOWEVENT_FOCUS_GAINED: b->focused=1;return;
        case SDL_WINDOWEVENT_MINIMIZED: case SDL_WINDOWEVENT_HIDDEN: case SDL_WINDOWEVENT_CLOSE:
            b->visible=0;tmli_input_cancel_all(b->state);return;
        case SDL_WINDOWEVENT_RESTORED: case SDL_WINDOWEVENT_SHOWN: b->visible=1;return;
        case SDL_WINDOWEVENT_SIZE_CHANGED: (void)tmli_sdl_touch_layout(b);return;
        default:return;
        }
    case SDL_FINGERDOWN: case SDL_FINGERMOTION: case SDL_FINGERUP: break;
    default: return;
    }
    const SDL_TouchFingerEvent *f=&e->tfinger;
    if(f->windowID!=b->window_id || f->touchId==SDL_MOUSE_TOUCHID ||
       !b->app_active || !b->visible || !b->focused) return;
    uint64_t d=(uint64_t)f->touchId,id=(uint64_t)f->fingerId;
    if(e->type==SDL_FINGERUP) {
        tmli_input_end(b->state,d,id);return;
    }
    double x,y;
    if(!tmli_input_window_point(b->state,f->x,f->y,&x,&y)) {
        if(e->type==SDL_FINGERMOTION) tmli_input_end(b->state,d,id);
        return;
    }
    if(e->type==SDL_FINGERDOWN) tmli_input_begin(b->state,d,id,x,y);
    else tmli_input_move(b->state,d,id,x,y);
}
#endif
