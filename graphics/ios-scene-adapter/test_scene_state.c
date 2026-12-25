/* Original deterministic SDL scene state tests. C11. No UIKit SDK claim. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "SDL_uikit_scene_state.h"

#define STEP(s,e,a) do { unsigned got=TMLI_SceneTransition(&(s),(e)); assert(got==(a)); } while(0)
static void normal(void) {
    TMLISceneState s={0};
    STEP(s,TMLI_ACTIVATE,0);
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ENTER_FG,0);
    STEP(s,TMLI_ACTIVATE,TMLI_SCHEDULE);
    STEP(s,TMLI_ACTIVATE,0);
    STEP(s,TMLI_START,TMLI_BEGIN);
    STEP(s,TMLI_START,0);
    STEP(s,TMLI_RESIGN,TMLI_WILL_BG);
    STEP(s,TMLI_RESIGN,0);
    STEP(s,TMLI_ENTER_BG,TMLI_DID_BG);
    STEP(s,TMLI_ENTER_BG,0);
    STEP(s,TMLI_ENTER_FG,TMLI_WILL_FG);
    STEP(s,TMLI_ENTER_FG,0);
    STEP(s,TMLI_ACTIVATE,TMLI_DID_FG);
    STEP(s,TMLI_ACTIVATE,0);
    STEP(s,TMLI_RETURN,0);
    STEP(s,TMLI_DISCONNECT,0);
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ACTIVATE,0);
    STEP(s,TMLI_START,0);
    assert(s.started && !s.running && s.phase==TMLI_STOPPED);
}
static void delayed(void) {
    TMLISceneState s={0};
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ACTIVATE,TMLI_SCHEDULE);
    STEP(s,TMLI_RESIGN,0);
    STEP(s,TMLI_START,0);
    assert(!s.started && !s.scheduled);
    STEP(s,TMLI_ENTER_BG,0);
    STEP(s,TMLI_ENTER_FG,0);
    STEP(s,TMLI_ACTIVATE,TMLI_SCHEDULE);
    STEP(s,TMLI_START,TMLI_BEGIN);
    STEP(s,TMLI_RESIGN,TMLI_WILL_BG);
    STEP(s,TMLI_ACTIVATE,TMLI_DID_FG);
}
static void disconnected(void) {
    TMLISceneState s={0};
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ACTIVATE,TMLI_SCHEDULE);
    STEP(s,TMLI_DISCONNECT,0);
    STEP(s,TMLI_START,0);
    assert(s.phase==TMLI_DETACHED && !s.started && !s.scheduled);
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ACTIVATE,TMLI_SCHEDULE);
    STEP(s,TMLI_START,TMLI_BEGIN);
    STEP(s,TMLI_DISCONNECT,TMLI_WILL_BG|TMLI_DID_BG|TMLI_QUIT);
    STEP(s,TMLI_DISCONNECT,0);
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ACTIVATE,0);
    STEP(s,TMLI_START,0);
}
static void skipped_callbacks(void) {
    TMLISceneState s={0};
    STEP(s,TMLI_CONNECT,0);
    STEP(s,TMLI_ACTIVATE,TMLI_SCHEDULE);
    STEP(s,TMLI_START,TMLI_BEGIN);
    STEP(s,TMLI_ENTER_BG,TMLI_WILL_BG|TMLI_DID_BG);
    STEP(s,TMLI_ACTIVATE,TMLI_WILL_FG|TMLI_DID_FG);
    STEP(s,TMLI_ENTER_BG,TMLI_WILL_BG|TMLI_DID_BG);
    STEP(s,TMLI_DISCONNECT,TMLI_QUIT);
}
static unsigned reachable(void) {
    /* Explore every reachable tuple and all eight subsequent events. */
    TMLISceneState states[48]={{0}};
    unsigned size=1, checked=0;
    for(unsigned i=0;i<size;i++) {
        TMLISceneState before=states[i];
        for(int e=TMLI_CONNECT;e<=TMLI_RETURN;e++) {
            TMLISceneState after=before;
            unsigned a=TMLI_SceneTransition(&after,(TMLISceneEvent)e);
            checked++;
            assert(!before.started || after.started);
            assert(!after.running || after.started);
            assert(!after.scheduled || !after.started);
            if(a&TMLI_BEGIN) assert(!before.started && before.phase==TMLI_ACTIVE && after.running);
            if(a&TMLI_SCHEDULE) assert(!after.started && after.phase==TMLI_ACTIVE && after.scheduled);
            if(a&TMLI_QUIT) assert(before.running && !after.running && after.phase==TMLI_STOPPED);
            if(before.phase==TMLI_STOPPED) assert(a==0 && after.phase==TMLI_STOPPED);
            if(!before.running) assert(!(a&(TMLI_WILL_BG|TMLI_DID_BG|TMLI_WILL_FG|TMLI_DID_FG|TMLI_QUIT)));
            assert((a&~127u)==0);
            unsigned j;
            for(j=0;j<size;j++) if(after.phase==states[j].phase && after.started==states[j].started &&
                after.running==states[j].running && after.scheduled==states[j].scheduled) break;
            if(j==size) { assert(size<48); states[size++]=after; }
        }
    }
    return checked;
}
int main(void) {
    normal(); delayed(); disconnected(); skipped_callbacks();
    unsigned checked=reachable();
    printf("PASS: four scenario sequences; exhaustive reachable-state event edges=%u\n",checked);
    return 0;
}
