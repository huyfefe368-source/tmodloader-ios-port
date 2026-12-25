/* SPDX-License-Identifier: MIT. Real SDL event queue, test-created events in own process only.
   This is not a physical touchscreen test. */
#define SDL_MAIN_HANDLED
#include "sdl-touch-bridge.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
static void push(Uint32 type,Uint32 window,SDL_TouchID device,SDL_FingerID finger,float x,float y) {
    SDL_Event e; SDL_zero(e);e.tfinger.type=type;e.tfinger.touchId=device;
    e.tfinger.windowID=window;e.tfinger.fingerId=finger;e.tfinger.x=x;e.tfinger.y=y;
    assert(SDL_PushEvent(&e)==1);
}
static void send_window(Uint32 win,Uint8 sub) {
    SDL_Event e;SDL_zero(e);e.window.type=SDL_WINDOWEVENT;e.window.windowID=win;e.window.event=sub;
    assert(SDL_PushEvent(&e)==1);
}
static TMLIFrame drain(TMLISDLTouch *b) {
    SDL_Event e;while(SDL_PollEvent(&e)) tmli_sdl_touch_event(b,&e);
    TMLIFrame f;tmli_input_consume(b->state,&f);return f;
}
int main(void) {
    SDL_SetMainReady();
    assert(SDL_Init(SDL_INIT_VIDEO|SDL_INIT_EVENTS)==0);
    SDL_Window *w=SDL_CreateWindow("isolated queue",0,0,640,360,SDL_WINDOW_HIDDEN);
    assert(w); TMLISDLTouch b;assert(tmli_sdl_touch_init(&b,w));
    Uint32 id=SDL_GetWindowID(w);TMLICircle c;assert(tmli_input_control(b.state,TMLI_CONTROL_JUMP,&c));
    SDL_FlushEvents(SDL_FIRSTEVENT,SDL_LASTEVENT);
    float x=(float)(c.x/640.),y=(float)(c.y/360.);
    push(SDL_FINGERDOWN,id+1,17,9,x,y);push(SDL_FINGERDOWN,id,SDL_MOUSE_TOUCHID,9,x,y);
    assert(!drain(&b).buttons_held);
    push(SDL_FINGERDOWN,id,17,9,x,y);push(SDL_FINGERDOWN,id,18,9,x,y);
    TMLIFrame f=drain(&b);assert(f.buttons_pressed==1 && f.buttons_held==1);
    push(SDL_FINGERUP,id,17,9,x,y);assert(drain(&b).buttons_held==1);
    push(SDL_FINGERUP,id,18,9,x,y);f=drain(&b);assert(f.buttons_released==1 && !f.buttons_held);
    push(SDL_FINGERDOWN,id,55,41,.5f,.25f);push(SDL_FINGERMOTION,id,55,41,.75f,.5f);
    f=drain(&b);assert(f.aim_pressed && f.aim_held && fabs(f.aim_x-480.)<.01 && fabs(f.aim_y-180.)<.01);
    send_window(id,SDL_WINDOWEVENT_FOCUS_LOST);
    push(SDL_FINGERDOWN,id,55,42,x,y);
    f=drain(&b);assert(!f.buttons_held && !f.aim_held && f.aim_released);
    send_window(id,SDL_WINDOWEVENT_FOCUS_GAINED);
    push(SDL_FINGERDOWN,id,55,42,x,y);push(SDL_FINGERUP,id,55,42,x,y);
    f=drain(&b);assert(f.buttons_pressed==1 && f.buttons_released==1 && !f.buttons_held);
    f=drain(&b);assert(!f.buttons_pressed && !f.buttons_released);
    push(SDL_APP_WILLENTERBACKGROUND,0,0,0,0,0);
    send_window(id,SDL_WINDOWEVENT_RESTORED);push(SDL_FINGERDOWN,id,55,43,x,y);
    assert(!drain(&b).buttons_held);
    push(SDL_APP_DIDENTERFOREGROUND,0,0,0,0,0);push(SDL_FINGERDOWN,id,55,44,x,y);
    assert(drain(&b).buttons_held==1);
    assert(tmli_input_control(b.state,TMLI_CONTROL_MOVE,&c));x=(float)(c.x/640.);y=(float)(c.y/360.);
    push(SDL_FINGERDOWN,id,17,51,x,y);push(SDL_FINGERMOTION,id,17,51,x+.15f,y);
    f=drain(&b);assert((f.directions&TMLI_DIR_RIGHT) && f.buttons_held==1);
    SDL_SetWindowSize(w,700,380);assert(tmli_sdl_touch_layout(&b));f=drain(&b);
    assert(!f.buttons_held && f.buttons_released==1 && !f.directions);
    tmli_input_destroy(b.state);SDL_DestroyWindow(w);SDL_Quit();
    puts("SDL2 queue touch bridge PASS: attribution, two devices, normalized aim, multi-action, focus/background, short-tap and resize.");
    return 0;
}
