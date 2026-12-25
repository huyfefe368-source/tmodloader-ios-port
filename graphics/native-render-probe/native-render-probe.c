// SPDX-License-Identifier: MIT
/* Original native graphics capability probe, not Terraria.
   Uses the pinned FNA3D 23.10.0 public API and SDL2 Vulkan path.
   No assets, managed runtime, external input injection or game logic. */
#include <SDL.h>
#include <FNA3D.h>
#include "sdl-touch-bridge.h"
#include <errno.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { WIDTH = 320, HEIGHT = 180, DEFAULT_PHASE_FRAMES = 30 };
static _Atomic(unsigned) errors = 0;
#if defined(TMLI_DEVICE_PROBE_APP)
#include "ProbeResult.h"
static unsigned lifecycle_epoch;
static unsigned logged_sizes;
#define STAGE(label) do { current_stage=(label); TMLIProbeLine("Stage: %s",current_stage); } while (0)
#else
#define STAGE(label) ((void)0)
#endif
static void FNA3DCALL log_info(const char *msg) { fprintf(stderr,"FNA3D info: %s\n",msg); }
static void FNA3DCALL log_warn(const char *msg) { fprintf(stderr,"FNA3D warn: %s\n",msg); }
static void FNA3DCALL log_error(const char *msg) {
    ++errors; fprintf(stderr,"FNA3D error: %s\n",msg);
}

typedef struct ProbeColor {
    const char *name;
    FNA3D_Vec4 clear;
    uint8_t rgba[4];
} ProbeColor;
static const ProbeColor palette[] = {
    {"red", {1.0f,0.0f,0.0f,1.0f}, {255,0,0,255}},
    {"green", {0.0f,1.0f,0.0f,1.0f}, {0,255,0,255}},
    {"blue", {0.0f,0.0f,1.0f,1.0f}, {0,0,255,255}}
};

#if !defined(TMLI_DEVICE_PROBE_APP)
static int parse_frames(int argc, char **argv, int *frames) {
    *frames=DEFAULT_PHASE_FRAMES;
    if(argc==1) return 1;
    if(argc==2 && strcmp(argv[1],"--help")==0) {
        puts("native-render-probe [--phase-frames 1..120]");
        return 0;
    }
    if(argc!=3 || strcmp(argv[1],"--phase-frames")!=0) return -1;
    char *end=NULL;
    errno=0;
    long n=strtol(argv[2],&end,10);
    if(errno!=0 || end==argv[2] || *end!='\0' || n<1 || n>120) return -1;
    *frames=(int)n;return 1;
}

#endif

/* Native event lifecycle only; no game. Never render while backgrounded.
   This is a bounded diagnostic, not a permanent event/render loop. */
static int pump_events(int *active, SDL_Window *window,TMLISDLTouch *touch) {
    SDL_Event e;
    (void)tmli_sdl_touch_layout(touch);
    while(SDL_PollEvent(&e)) {
        tmli_sdl_touch_event(touch,&e);
#if defined(TMLI_DEVICE_PROBE_APP)
        switch(e.type) {
            case SDL_APP_WILLENTERBACKGROUND: ++lifecycle_epoch; TMLIProbeLine("App will enter background"); break;
            case SDL_APP_DIDENTERBACKGROUND: ++lifecycle_epoch; TMLIProbeLine("App did enter background"); break;
            case SDL_APP_WILLENTERFOREGROUND: ++lifecycle_epoch; TMLIProbeLine("App will enter foreground"); break;
            case SDL_APP_DIDENTERFOREGROUND: ++lifecycle_epoch; TMLIProbeLine("App did enter foreground"); break;
            case SDL_WINDOWEVENT:
                if (e.window.windowID==SDL_GetWindowID(window) && e.window.event==SDL_WINDOWEVENT_SIZE_CHANGED && logged_sizes<16) {
                    ++logged_sizes;
                    TMLIProbeLine("SDL window resized: %dx%d", (int)e.window.data1,(int)e.window.data2);
                }
                break;
        }
#endif
        if(e.type==SDL_QUIT || e.type==SDL_APP_TERMINATING) return 0;
        if(e.type==SDL_APP_WILLENTERBACKGROUND || e.type==SDL_APP_DIDENTERBACKGROUND) *active=0;
        if(e.type==SDL_APP_DIDENTERFOREGROUND) *active=1;
        if(e.type==SDL_WINDOWEVENT && e.window.windowID==SDL_GetWindowID(window)) {
            if(e.window.event==SDL_WINDOWEVENT_CLOSE) return 0;
            if(e.window.event==SDL_WINDOWEVENT_MINIMIZED) *active=0;
            if(e.window.event==SDL_WINDOWEVENT_RESTORED) *active=1;
        }
    }
    return 1;
}

static int check_color(FNA3D_Device *device,const ProbeColor *color) {
    /* The pinned Vulkan implementation performs pending clears during
       SwapBuffers and retains its faux-backbuffer texture. Read *after* the
       present call. Use distinct primaries so wrong/stale channel order fails. */
    uint8_t pixel[4]={0x7e,0x7e,0x7e,0x7e};
    FNA3D_ReadBackbuffer(device,WIDTH/2,HEIGHT/2,1,1,pixel,(int32_t)sizeof pixel);
    int ok=memcmp(pixel,color->rgba,sizeof pixel)==0 && errors==0;
#if defined(TMLI_DEVICE_PROBE_APP)
    TMLIProbeLine("GPU backbuffer %s: actual=%u,%u,%u,%u expected=%u,%u,%u,%u %s", color->name,
          (unsigned)pixel[0],(unsigned)pixel[1],(unsigned)pixel[2],(unsigned)pixel[3],
          (unsigned)color->rgba[0],(unsigned)color->rgba[1],(unsigned)color->rgba[2],(unsigned)color->rgba[3], ok?"PASS":"FAIL");
#endif
    printf("readback %s expected=%u,%u,%u,%u actual=%u,%u,%u,%u %s\n",
           color->name,
           (unsigned)color->rgba[0],(unsigned)color->rgba[1],
           (unsigned)color->rgba[2],(unsigned)color->rgba[3],
           (unsigned)pixel[0],(unsigned)pixel[1],(unsigned)pixel[2],
           (unsigned)pixel[3],ok?"PASS":"FAIL");
    fflush(stdout);
    return ok;
}

int main(int argc,char **argv) {
#if defined(TMLI_DEVICE_PROBE_APP)
    const char *current_stage="version check";
    const int phase_frames=DEFAULT_PHASE_FRAMES;
    (void)argc; (void)argv; /* iOS may supply its own launch arguments. */
    TMLIProbeBegin();
#else
    int phase_frames;
    int parsed=parse_frames(argc,argv,&phase_frames);
    if(parsed<=0) {
        if(parsed<0) fprintf(stderr,"usage: native-render-probe [--phase-frames 1..120]\n");
        return parsed<0 ? 2 : 0;
    }
    #endif
    int code=1,active=1,presented=0,readbacks=0;
    TMLISDLTouch touch={0};
    SDL_Window *window=NULL;FNA3D_Device *device=NULL;
    SDL_version actual_sdl;
    SDL_GetVersion(&actual_sdl);
    printf("Native FNA3D capability diagnostic (not Terraria)\nSDL=%u.%u.%u FNA3D=%u\n",
           (unsigned)actual_sdl.major,(unsigned)actual_sdl.minor,(unsigned)actual_sdl.patch,
           (unsigned)FNA3D_LinkedVersion());
    if(actual_sdl.major!=2 || actual_sdl.minor<26 || FNA3D_LinkedVersion()!=231000u) {
        fprintf(stderr,"Unsupported SDL/FNA3D versions; expected SDL2 >=2.26 and FNA3D 23.10.0\n");
#if defined(TMLI_DEVICE_PROBE_APP)
        TMLIProbeFinish(0,current_stage,0,0,0);
#endif
        return 1;
    }
    STAGE("SDL_Init");
    FNA3D_HookLogFunctions(log_info,log_warn,log_error);
    if(SDL_Init(SDL_INIT_VIDEO|SDL_INIT_EVENTS)!=0) {
        fprintf(stderr,"SDL_Init: %s\n",SDL_GetError());
#if defined(TMLI_DEVICE_PROBE_APP)
        TMLIProbeLine("SDL_Init failed: %s",SDL_GetError()); TMLIProbeFinish(0,current_stage,0,0,0);
#endif
        return 1;
    }
    /* Never fall back to OpenGL: iOS pin's backend is Vulkan over MoltenVK.
       This is a normal public library hint; no code-signing changes. */
    if(SDL_SetHintWithPriority("FNA3D_FORCE_DRIVER","Vulkan",SDL_HINT_OVERRIDE)!=SDL_TRUE) {
        fprintf(stderr,"Cannot select pinned Vulkan driver\n");goto cleanup;
    }
    STAGE("Vulkan driver preparation");
    uint32_t flags=FNA3D_PrepareWindowAttributes();
    if(errors!=0 || (flags & SDL_WINDOW_VULKAN)==0) {
        fprintf(stderr,"Pinned Vulkan driver failed to prepare a Vulkan window\n");
        goto cleanup;
    }
    STAGE("SDL window creation");
    window=SDL_CreateWindow("TML native graphics diagnostic (not game)",
             SDL_WINDOWPOS_CENTERED,SDL_WINDOWPOS_CENTERED,WIDTH,HEIGHT,
             flags|SDL_WINDOW_ALLOW_HIGHDPI|SDL_WINDOW_SHOWN);
    if(!window) {fprintf(stderr,"SDL_CreateWindow: %s\n",SDL_GetError());goto cleanup;}
    if(!tmli_sdl_touch_init(&touch,window)) {fprintf(stderr,"Touch state allocation failed\n");goto cleanup;}
    FNA3D_PresentationParameters pp;
    memset(&pp,0,sizeof pp);
    pp.backBufferWidth=WIDTH;
    pp.backBufferHeight=HEIGHT;
    pp.backBufferFormat=FNA3D_SURFACEFORMAT_COLOR;
    pp.multiSampleCount=0;
    pp.deviceWindowHandle=window;
    pp.depthStencilFormat=FNA3D_DEPTHFORMAT_NONE;
    pp.presentationInterval=FNA3D_PRESENTINTERVAL_ONE;
    pp.displayOrientation=FNA3D_DISPLAYORIENTATION_DEFAULT;
    pp.renderTargetUsage=FNA3D_RENDERTARGETUSAGE_PRESERVECONTENTS;
    STAGE("FNA3D device creation");
    device=FNA3D_CreateDevice(&pp,0);
    if(!device || errors!=0) {fprintf(stderr,"FNA3D_CreateDevice failed\n");goto cleanup;}

    int32_t bw=0,bh=0;int ww=0,wh=0,pw=0,ph=0;
    FNA3D_GetBackbufferSize(device,&bw,&bh);
    SDL_GetWindowSize(window,&ww,&wh);
    SDL_GetWindowSizeInPixels(window,&pw,&ph);
    printf("backend=Vulkan window_points=%dx%d drawable_pixels=%dx%d backbuffer=%dx%d\n",
           ww,wh,pw,ph,(int)bw,(int)bh);
    fflush(stdout);
    if(bw!=WIDTH || bh!=HEIGHT || FNA3D_GetBackbufferSurfaceFormat(device)!=FNA3D_SURFACEFORMAT_COLOR) {
        fprintf(stderr,"Unexpected backbuffer size or format\n");goto cleanup;
    }
#if defined(TMLI_DEVICE_PROBE_APP)
    TMLIProbeLine("SDL points=%dx%d, drawable pixels=%dx%d, fixed backbuffer=%dx%d",ww,wh,pw,ph,(int)bw,(int)bh);
    if (pw<=0 || ph<=0) goto cleanup;
    Uint64 active_ms=0, last_ticks=SDL_GetTicks64();
    unsigned last_epoch=lifecycle_epoch;
    STAGE("RGB readback");
#else
    const Uint64 start=SDL_GetTicks64();
#endif
    for(size_t phase=0;phase<sizeof palette/sizeof palette[0];phase++) {
#if defined(TMLI_DEVICE_PROBE_APP)
        const Uint64 phase_start=active_ms;
        TMLIProbeLine("Begin %s: rotate or briefly leave and return while colors are visible",palette[phase].name);
        for(int frame=0;frame<phase_frames || active_ms-phase_start<6500u;) {
#else
        for(int frame=0;frame<phase_frames;) {
#endif
            if(!pump_events(&active,window,&touch)) {
                fprintf(stderr,"Cancelled before diagnostic completed\n");goto cleanup;
            }
            TMLIFrame input;
            tmli_input_consume(touch.state,&input);
            if(input.buttons_pressed || input.buttons_released || input.aim_pressed || input.aim_released) {
                printf("SDL touch snapshot actionsPressed=%u actionsReleased=%u aimPressed=%u aimReleased=%u\n",
                       input.buttons_pressed,input.buttons_released,input.aim_pressed,input.aim_released);
#if defined(TMLI_DEVICE_PROBE_APP)
                static unsigned recorded_touch_edges;
                if(recorded_touch_edges<32) {
                    ++recorded_touch_edges;
                    TMLIProbeLine("Touch edges: action down=%u up=%u aim down=%u up=%u",
                       input.buttons_pressed,input.buttons_released,input.aim_pressed,input.aim_released);
                }
#endif
            }
#if defined(TMLI_DEVICE_PROBE_APP)
            const Uint64 now=SDL_GetTicks64();
            if (active && last_epoch==lifecycle_epoch) active_ms+=now-last_ticks;
            last_ticks=now; last_epoch=lifecycle_epoch;
            if(active_ms>75000u) {
#else
            if(SDL_GetTicks64()-start>45000u) {
#endif
                fprintf(stderr,"Diagnostic timed out\n");goto cleanup;
            }
            if(!active) {SDL_Delay(20);continue;}
            FNA3D_Vec4 clear=palette[phase].clear;
            FNA3D_Clear(device,FNA3D_CLEAROPTIONS_TARGET,&clear,1.0f,0);
            FNA3D_SwapBuffers(device,NULL,NULL,window);
            if(errors!=0) goto cleanup;
            ++presented;++frame;
        }
        if(!check_color(device,&palette[phase])) goto cleanup;
        ++readbacks;
    }
    code=0;
cleanup:
    tmli_input_destroy(touch.state);
#if defined(TMLI_DEVICE_PROBE_APP)
    if(code!=0) TMLIProbeLine("Failure before cleanup; stage=%s; last SDL diagnostic (can be stale): %s",current_stage,SDL_GetError());
#endif
    if(device) FNA3D_DestroyDevice(device);
    if(window) SDL_DestroyWindow(window);
    SDL_Quit();
    if(errors!=0) code=1;
    printf("NATIVE_RENDER_PROBE %s backend=Vulkan presents=%d readbacks=%d/3 errors=%u\n",
           code==0?"PASS":"FAIL",presented,readbacks,errors);
    printf("Scope: native diagnostic only; no Terraria, managed mod loader or device JIT evidence.\n");
#if defined(TMLI_DEVICE_PROBE_APP)
    TMLIProbeFinish(code==0,code==0?"completed":current_stage,presented,readbacks,errors);
#endif
    return code;
}
