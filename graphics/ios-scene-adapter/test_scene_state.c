/* Original deterministic SDL scene state tests. C11. No UIKit SDK claim. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "SDL_uikit_managed_phase.h"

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
static void managed_phases(void)
{
    const int paths[][3]={{0,0,0},{1,0,0},{1,2,0},{1,2,3}};
    const TMLIScenePhase expected[][4]={
        {TMLI_INACTIVE,TMLI_BACKGROUND,TMLI_ACTIVE,TMLI_ACTIVE},
        {TMLI_INACTIVE,TMLI_BACKGROUND,TMLI_INACTIVE,TMLI_ACTIVE},
        {TMLI_BACKGROUND,TMLI_BACKGROUND,TMLI_FOREGROUND,TMLI_ACTIVE},
        {TMLI_FOREGROUND,TMLI_BACKGROUND,TMLI_FOREGROUND,TMLI_ACTIVE}
    };
    const unsigned notification[][4]={
        {TMLI_WILL_BG,TMLI_WILL_BG|TMLI_DID_BG,0,0},
        {0,TMLI_DID_BG,0,TMLI_DID_FG},
        {0,0,TMLI_WILL_FG,TMLI_WILL_FG|TMLI_DID_FG},
        {0,TMLI_WILL_BG|TMLI_DID_BG,0,TMLI_DID_FG}
    };
    for (int row=0;row<4;row++) {
        TMLISceneState base={0}; unsigned a=255;
        assert(TMLI_ManagedPhaseTransition(&base,4,&a)==-1 && a==0);
        assert(TMLI_AdoptActiveScene(&base)==0);
        assert(TMLI_AdoptActiveScene(&base)==-1);
        for (int i=0;i<3 && paths[row][i];i++)
            assert(TMLI_ManagedPhaseTransition(&base,paths[row][i],&a)>=0);
        for (int e=1;e<=4;e++) {
            TMLISceneState clone=base;
            int result=TMLI_ManagedPhaseTransition(&clone,e,&a);
            assert(clone.phase==expected[row][e-1]);
            assert(result==(clone.phase==TMLI_ACTIVE));
            assert(a==notification[row][e-1]);
        }
        for (int e=-8;e<=10;e++) if (e<1 || e>4) {
            TMLISceneState clone=base;
            assert(TMLI_ManagedPhaseTransition(&clone,e,&a)==-1 && a==0);
            assert(clone.phase==base.phase && clone.running && !clone.scheduled);
        }
        (void)TMLI_SceneTransition(&base,TMLI_DISCONNECT);
        assert(TMLI_ManagedPhaseTransition(&base,4,&a)==-1 && a==0);
    }
}
int main(void) {
    normal(); delayed(); disconnected(); skipped_callbacks(); managed_phases();
    unsigned checked=reachable();
    printf("PASS: four native scenarios, 16 managed phase pairs and invalid inputs; exhaustive reachable-state event edges=%u\n",checked);
    return 0;
}
