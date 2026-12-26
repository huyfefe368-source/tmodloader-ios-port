/* SPDX-License-Identifier: Zlib. Only for an externally owned UIKit run loop. */
#ifndef TMLI_MANAGED_PHASE_H
#define TMLI_MANAGED_PHASE_H
#include "SDL_uikit_scene_state.h"

/* Pre-holder supplied a real, already foreground-active application scene. */
static inline int TMLI_AdoptActiveScene(TMLISceneState *s)
{
    if (s->phase != TMLI_DETACHED || s->started || s->scheduled || s->running) return -1;
    /* Consume the legacy transitions locally. Do not dispatch SCHEDULE/BEGIN. */
    (void)TMLI_SceneTransition(s, TMLI_CONNECT);
    (void)TMLI_SceneTransition(s, TMLI_ACTIVATE);
    (void)TMLI_SceneTransition(s, TMLI_START);
    return s->phase == TMLI_ACTIVE && s->started && s->running && !s->scheduled ? 0 : -1;
}

/* Return -1 on invalid callback, else 1 if rendering is enabled, 0 if paused. */
static inline int TMLI_ManagedPhaseTransition(TMLISceneState *s, int phase, unsigned *actions)
{
    static const TMLISceneEvent events[] = {
        TMLI_RESIGN, TMLI_ENTER_BG, TMLI_ENTER_FG, TMLI_ACTIVATE
    };
    *actions = 0;
    if (!s->running || phase < 1 || phase > 4) return -1;
    *actions = TMLI_SceneTransition(s, events[phase - 1]);
    return s->phase == TMLI_ACTIVE;
}
#endif
