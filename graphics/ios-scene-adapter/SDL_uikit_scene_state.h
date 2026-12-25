/* TMLI experimental single-primary iPhone scene port. Original code, zlib license.
 * All transitions are on UIKit's main thread. No SDL/UI dependencies. */
#ifndef TMLI_SCENE_STATE_H
#define TMLI_SCENE_STATE_H
typedef enum { TMLI_DETACHED, TMLI_INACTIVE, TMLI_ACTIVE, TMLI_BACKGROUND, TMLI_FOREGROUND, TMLI_STOPPED } TMLIScenePhase;
typedef enum { TMLI_CONNECT, TMLI_ACTIVATE, TMLI_RESIGN, TMLI_ENTER_BG, TMLI_ENTER_FG, TMLI_DISCONNECT, TMLI_START, TMLI_RETURN } TMLISceneEvent;
enum { TMLI_SCHEDULE = 1, TMLI_BEGIN = 2, TMLI_WILL_BG = 4, TMLI_DID_BG = 8, TMLI_WILL_FG = 16, TMLI_DID_FG = 32, TMLI_QUIT = 64 };
typedef struct { TMLIScenePhase phase; unsigned started, running, scheduled; } TMLISceneState;
static inline unsigned TMLI_SceneTransition(TMLISceneState *s, TMLISceneEvent e)
{
    unsigned a = 0;
    TMLIScenePhase old = s->phase;
    switch (e) {
    case TMLI_CONNECT:
        if (old == TMLI_DETACHED && !s->started) s->phase = TMLI_INACTIVE;
        break;
    case TMLI_ACTIVATE:
        if (old != TMLI_INACTIVE && old != TMLI_FOREGROUND && old != TMLI_BACKGROUND) break;
        s->phase = TMLI_ACTIVE;
        if (!s->started && !s->scheduled) {
            s->scheduled = 1;
            a = TMLI_SCHEDULE;
        } else if (s->running) {
            if (old == TMLI_BACKGROUND) a = TMLI_WILL_FG;
            a |= TMLI_DID_FG;
        }
        break;
    case TMLI_RESIGN:
        if (old != TMLI_ACTIVE) break;
        s->phase = TMLI_INACTIVE;
        if (s->running) a = TMLI_WILL_BG;
        break;
    case TMLI_ENTER_BG:
        if (old != TMLI_ACTIVE && old != TMLI_INACTIVE && old != TMLI_FOREGROUND) break;
        s->phase = TMLI_BACKGROUND;
        if (s->running) {
            if (old == TMLI_ACTIVE || old == TMLI_FOREGROUND) a = TMLI_WILL_BG;
            a |= TMLI_DID_BG;
        }
        break;
    case TMLI_ENTER_FG:
        if (old != TMLI_BACKGROUND) break;
        s->phase = TMLI_FOREGROUND;
        if (s->running) a = TMLI_WILL_FG;
        break;
    case TMLI_DISCONNECT:
        if (old == TMLI_DETACHED || old == TMLI_STOPPED) break;
        s->scheduled = 0;
        if (s->running) {
            if (old == TMLI_ACTIVE || old == TMLI_FOREGROUND) a = TMLI_WILL_BG;
            if (old != TMLI_BACKGROUND) a |= TMLI_DID_BG;
            a |= TMLI_QUIT;
        }
        s->phase = s->started ? TMLI_STOPPED : TMLI_DETACHED;
        s->running = 0;
        break;
    case TMLI_START:
        if (!s->scheduled) break;
        s->scheduled = 0;
        if (old == TMLI_ACTIVE && !s->started) {
            s->started = s->running = 1;
            a = TMLI_BEGIN;
        }
        break;
    case TMLI_RETURN:
        if (s->started) {
            s->running = s->scheduled = 0;
            s->phase = TMLI_STOPPED;
        }
        break;
    }
    return a;
}
#endif
