// SPDX-License-Identifier: MIT
// Own only the native window/device. C# owns the UIKit run loop and calls
// genuine FNA3D Clear/Swap/ReadBackbuffer exports itself, once per active tick.
#define SDL_MAIN_HANDLED
#include <SDL.h>
#include <SDL_vulkan.h>
#include <FNA3D.h>
#include <stdio.h>

#define API __attribute__((visibility("default")))
#define INIT (SDL_INIT_VIDEO | SDL_INIT_EVENTS)
static SDL_Window *window;
static FNA3D_Device *device;
static SDL_threadID owner;
static SDL_SpinLock lock;
static char detail[512];
static void remember(const char *stage, const char *message) {
    SDL_AtomicLock(&lock);
    if (!detail[0]) SDL_snprintf(detail, sizeof(detail), "%s: %s", stage, message ? message : "");
    SDL_AtomicUnlock(&lock);
}
static int failed(void) {
    int result;
    SDL_AtomicLock(&lock); result=detail[0]!=0; SDL_AtomicUnlock(&lock);
    return result;
}
static void FNA3DCALL notice(const char *message) { fprintf(stderr, "FNA: %s\n", message); }
static void FNA3DCALL fna_error(const char *message) { remember("FNA3D", message); }
// Copy the first failure under lock. Returned snapshot remains valid until the next call.
API const char *TMLI_FrameLastError(void) {
    static char snapshot[sizeof(detail)];
    SDL_AtomicLock(&lock); SDL_strlcpy(snapshot, detail, sizeof(snapshot)); SDL_AtomicUnlock(&lock);
    return snapshot;
}
API int TMLI_FrameDrawable(int *width, int *height) {
    if (!width || !height) { remember("drawable","null outputs"); return -1; }
    *width=0; *height=0;
    if (!owner || owner!=SDL_ThreadID() || !window) { remember("drawable","no owned window on caller thread"); return -1; }
    SDL_Vulkan_GetDrawableSize(window, width, height);
    return *width >= 0 && *height >= 0 ? 0 : -2;
}
API int TMLI_FrameDestroy(void) {
    if (!owner || owner!=SDL_ThreadID()) { remember("destroy","not the owner thread"); return -1; }
    if (device) { FNA3D_DestroyDevice(device); device=NULL; }
    if (window) { SDL_DestroyWindow(window); window=NULL; }
    SDL_QuitSubSystem(INIT);
    owner=0;
    return failed() ? -2 : 0;
}
API int TMLI_FrameCreate(void **window_out, void **device_out) {
    if (!window_out || !device_out) { remember("create","null handle outputs"); return -1; }
    *window_out=NULL; *device_out=NULL;
    if (owner || SDL_WasInit(INIT)) { remember("create","SDL video/events or window already owned"); return -1; }
    SDL_AtomicLock(&lock); detail[0]=0; SDL_AtomicUnlock(&lock);
    if (FNA3D_LinkedVersion()!=231000u) { remember("version", "unexpected FNA3D library"); return -2; }
    SDL_SetMainReady();
#if defined(__IPHONEOS__)
    // Managed driver already attached the active scene; do not pump UIKit
    // recursively from a CADisplayLink tick or duplicate scene notifications.
    SDL_iOSSetEventPump(SDL_FALSE);
#endif
    if (SDL_InitSubSystem(INIT)!=0) {
        remember("SDL_InitSubSystem",SDL_GetError());
        // There was no preexisting VIDEO/EVENTS owner. Unwind partially
        // initialized subsystems too, but do not quit unrelated SDL users.
        SDL_QuitSubSystem(INIT);
        return -3;
    }
    owner=SDL_ThreadID();
    FNA3D_HookLogFunctions(notice,notice,fna_error);
    SDL_SetHintWithPriority("FNA3D_FORCE_DRIVER","Vulkan",SDL_HINT_OVERRIDE);
    SDL_SetHintWithPriority("FNA3D_VULKAN_PIPELINE_CACHE_FILE_NAME","",SDL_HINT_OVERRIDE);
    Uint32 flags=FNA3D_PrepareWindowAttributes();
    if (!(flags & SDL_WINDOW_VULKAN) || failed()) { remember("prepare Vulkan",SDL_GetError()); goto bad; }
    window=SDL_CreateWindow("Managed FNA frames",SDL_WINDOWPOS_CENTERED,SDL_WINDOWPOS_CENTERED,
                            320,180,flags|SDL_WINDOW_SHOWN|SDL_WINDOW_ALLOW_HIGHDPI);
    if (!window) { remember("SDL_CreateWindow",SDL_GetError()); goto bad; }
    FNA3D_PresentationParameters pp={0};
    pp.backBufferWidth=320; pp.backBufferHeight=180; pp.backBufferFormat=FNA3D_SURFACEFORMAT_COLOR;
    pp.deviceWindowHandle=window; pp.depthStencilFormat=FNA3D_DEPTHFORMAT_NONE;
    pp.presentationInterval=FNA3D_PRESENTINTERVAL_ONE; pp.renderTargetUsage=FNA3D_RENDERTARGETUSAGE_PRESERVECONTENTS;
    device=FNA3D_CreateDevice(&pp,0);
    if (!device || failed()) { remember("FNA3D_CreateDevice",SDL_GetError()); goto bad; }
    int dw=0,dh=0;
    if (TMLI_FrameDrawable(&dw,&dh)!=0 || dw<1 || dh<1) {
        remember("initial drawable","no physical pixels"); goto bad;
    }
    int32_t bw=0,bh=0; FNA3D_GetBackbufferSize(device,&bw,&bh);
    if (bw!=320 || bh!=180 || FNA3D_GetBackbufferSurfaceFormat(device)!=FNA3D_SURFACEFORMAT_COLOR) {
        remember("backbuffer","expected 320x180 Color"); goto bad;
    }
    *window_out=window; *device_out=device; return 0;
bad:
    (void)TMLI_FrameDestroy(); return -4;
}
API int TMLI_FrameReady(int active) {
    if (!owner || owner!=SDL_ThreadID() || !device) { remember("ready","no owned device on caller thread"); return -1; }
    if (failed()) return -1;
    if (!active) return 0;
    // No second consumer: leave finger/key/window events for a future
    // engine-owned dispatcher. The short diagnostic has no input consumer.
    SDL_PumpEvents();
    if (SDL_HasEvent(SDL_QUIT) || SDL_HasEvent(SDL_APP_TERMINATING)) {
        remember("SDL event","window quit or application terminating"); return -2;
    }
    int width=0,height=0;
    if (TMLI_FrameDrawable(&width,&height)!=0) return -3;
    return width>0 && height>0;
}
