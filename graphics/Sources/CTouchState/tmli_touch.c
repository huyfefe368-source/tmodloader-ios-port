#include "tmli_touch.h"
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

enum Capture { IGNORE = 0, MOVE, ACTION, AIM };
typedef struct {
    uint64_t device, finger;
    uint32_t used, action;
    enum Capture kind;
} Contact;
struct TMLIInput {
    TMLIMetrics metrics;
    TMLIRect render, safe;
    TMLICircle circles[5];
    uint32_t valid, controls_valid;
    Contact contacts[TMLI_MAX_CONTACTS];
    TMLIFrame frame;
};

static double min_d(double a, double b) { return a < b ? a : b; }
static double max_d(double a, double b) { return a > b ? a : b; }
static double clamp_d(double x, double low, double high) { return min_d(max_d(x, low), high); }
static int within(double x, double y) {
    return isfinite(x) && isfinite(y) && fabs(x) <= 1e9 && fabs(y) <= 1e9;
}
static int positive_dim(double x) { return isfinite(x) && x >= 1.0 && x <= 1e6; }
static int valid_inset(double x) { return isfinite(x) && x >= 0 && x <= 1e6; }
static int inside(TMLIRect r, double x, double y) {
    return r.width > 0 && r.height > 0 &&
        x >= r.x && x <= r.x+r.width && y >= r.y && y <= r.y+r.height;
}
static int circle_hit(TMLICircle c, double x, double y) {
    return c.radius > 0 && hypot(x-c.x, y-c.y) <= c.radius;
}
static TMLIRect intersection(TMLIRect a, TMLIRect b) {
    double left=max_d(a.x,b.x),top=max_d(a.y,b.y);
    double right=min_d(a.x+a.width,b.x+b.width),bottom=min_d(a.y+a.height,b.y+b.height);
    return (TMLIRect){left,top,max_d(0,right-left),max_d(0,bottom-top)};
}
static int same_metrics(const TMLIMetrics *a, const TMLIMetrics *b) {
    return a->view_width == b->view_width && a->view_height == b->view_height &&
        a->logical_width == b->logical_width && a->logical_height == b->logical_height &&
        a->safe_top == b->safe_top && a->safe_left == b->safe_left &&
        a->safe_bottom == b->safe_bottom && a->safe_right == b->safe_right;
}
static Contact *find_contact(TMLIInput *s, uint64_t d, uint64_t f) {
    for (uint32_t i=0;i<TMLI_MAX_CONTACTS;i++) {
        Contact *c=&s->contacts[i];
        if(c->used && c->device==d && c->finger==f) return c;
    }
    return NULL;
}
static Contact *owner(TMLIInput *s, enum Capture type) {
    for(uint32_t i=0;i<TMLI_MAX_CONTACTS;i++) {
        Contact *c=&s->contacts[i]; if(c->used && c->kind==type) return c;
    }
    return NULL;
}
static uint32_t has_action(const TMLIInput *s, uint32_t action) {
    for(uint32_t i=0;i<TMLI_MAX_CONTACTS;i++) {
        const Contact *c=&s->contacts[i];
        if(c->used && c->kind==ACTION && c->action==action) return 1;
    }
    return 0;
}
static void set_movement(TMLIInput *s, double x, double y) {
    TMLICircle c=s->circles[TMLI_CONTROL_MOVE];
    double dx=x-c.x,dy=c.y-y; /* convert screen Y-down to movement Y-up */
    double distance=hypot(dx,dy);
    const double dead=0.18,threshold=0.35;
    double nx=0,ny=0;
    if(distance>c.radius*dead && c.radius>0) {
        double strength=(min_d(1,distance/c.radius)-dead)/(1-dead);
        nx=(dx/distance)*strength;
        ny=(dy/distance)*strength;
    }
    s->frame.move_x=nx;s->frame.move_y=ny;
    s->frame.directions=(nx < -threshold ? TMLI_DIR_LEFT : 0u) |
        (nx > threshold ? TMLI_DIR_RIGHT : 0u) |
        (ny > threshold ? TMLI_DIR_UP : 0u) |
        (ny < -threshold ? TMLI_DIR_DOWN : 0u);
}
static void set_aim(TMLIInput *s, double x, double y) {
    /* Once captured, continuing motion beyond viewport clamps to the edge.
       This does not start a new touch or click. */
    TMLIRect r=s->render;
    s->frame.aim_x=clamp_d((x-r.x)/r.width,0,1)*s->metrics.logical_width;
    s->frame.aim_y=clamp_d((y-r.y)/r.height,0,1)*s->metrics.logical_height;
    s->frame.aim_valid=1;
}
uint32_t tmli_input_abi_version(void) { return TMLI_TOUCH_ABI_VERSION; }
TMLIInput *tmli_input_create(void) { return calloc(1,sizeof(TMLIInput)); }
void tmli_input_destroy(TMLIInput *s) { free(s); }
void tmli_input_cancel_all(TMLIInput *s) {
    if(!s) return;
    memset(s->contacts,0,sizeof s->contacts);
    s->frame.buttons_released|=s->frame.buttons_held;
    s->frame.buttons_pressed=0; /* do not replay stale actions after interruption */
    s->frame.buttons_held=0;
    if(s->frame.aim_held) s->frame.aim_released=1;
    s->frame.aim_held=0;
    s->frame.aim_pressed=0;
    s->frame.aim_valid=0;
    s->frame.move_x=s->frame.move_y=0;s->frame.directions=0;
}
uint32_t tmli_input_configure(TMLIInput *s,const TMLIMetrics *m) {
    if(!s) return 0;
    const uint32_t valid=m && positive_dim(m->view_width) && positive_dim(m->view_height) &&
        positive_dim(m->logical_width) && positive_dim(m->logical_height) &&
        valid_inset(m->safe_top) && valid_inset(m->safe_left) &&
        valid_inset(m->safe_bottom) && valid_inset(m->safe_right);
    if(valid && s->valid && same_metrics(&s->metrics,m)) return 1;
    tmli_input_cancel_all(s); /* preserve releases for a host tick */
    s->valid=s->controls_valid=0;
    memset(&s->render,0,sizeof s->render);memset(&s->safe,0,sizeof s->safe);
    memset(s->circles,0,sizeof s->circles);
    if(!valid) return 0;
    s->metrics=*m;
    double scale=min_d(m->view_width/m->logical_width,m->view_height/m->logical_height);
    double rw=m->logical_width*scale,rh=m->logical_height*scale;
    s->render=(TMLIRect){(m->view_width-rw)*.5,(m->view_height-rh)*.5,rw,rh};
    TMLIRect usable={m->safe_left,m->safe_top,
        max_d(0,m->view_width-m->safe_left-m->safe_right),
        max_d(0,m->view_height-m->safe_top-m->safe_bottom)};
    s->safe=intersection(s->render,usable);s->valid=1;
    const double w=s->safe.width,h=s->safe.height;
    if(w<120 || h<80) return 1; /* too small for safe controls, pointer remains possible */
    double radius=min_d(58,min_d(h*.23,w*.15));
    double br=min_d(34,min_d(h*.13,w*.075));
    double pad=min_d(16,min_d(h*.04,w*.025)),gap=max_d(4,pad*.6);
    double left=s->safe.x,right=left+w,bottom=s->safe.y+h;
    s->circles[0]=(TMLICircle){left+pad+radius,bottom-pad-radius,radius};
    const double near=right-pad-br,far=near-2*br-gap;
    const double low=bottom-pad-br,high=low-2*br-gap;
    s->circles[1]=(TMLICircle){far,low,br}; /* jump */
    s->circles[2]=(TMLICircle){near,low,br}; /* attack */
    s->circles[3]=(TMLICircle){near,high,br}; /* interact */
    s->circles[4]=(TMLICircle){far,high,br}; /* inventory */
    s->controls_valid=1;
    return 1;
}
uint32_t tmli_input_render_rect(const TMLIInput *s,TMLIRect *out) {
    if(!s || !s->valid || !out) return 0;
    *out=s->render;return 1;
}
uint32_t tmli_input_safe_rect(const TMLIInput *s,TMLIRect *out) {
    if(!s || !s->valid || !out) return 0;
    *out=s->safe;return 1;
}
uint32_t tmli_input_control(const TMLIInput *s,uint32_t i,TMLICircle *out) {
    if(!s || !s->controls_valid || i>=5 || !out) return 0;
    *out=s->circles[i];return 1;
}
uint32_t tmli_input_logical_point(const TMLIInput *s,double x,double y,double *lx,double *ly) {
    if(!s || !s->valid || !lx || !ly || !within(x,y) || !inside(s->render,x,y)) return 0;
    *lx=clamp_d((x-s->render.x)/s->render.width,0,1)*s->metrics.logical_width;
    *ly=clamp_d((y-s->render.y)/s->render.height,0,1)*s->metrics.logical_height;
    return 1;
}
uint32_t tmli_input_window_point(const TMLIInput *s,double nx,double ny,double *x,double *y) {
    if(!s || !s->valid || !x || !y || !within(nx,ny)) return 0;
    double vx=nx*s->metrics.view_width,vy=ny*s->metrics.view_height;
    if(!within(vx,vy)) return 0;
    *x=vx;*y=vy;return 1;
}
void tmli_input_begin(TMLIInput *s,uint64_t d,uint64_t f,double x,double y) {
    if(!s || !s->valid || !within(x,y) || find_contact(s,d,f)) return;
    Contact *c=NULL;
    for(uint32_t i=0;i<TMLI_MAX_CONTACTS;i++) if(!s->contacts[i].used) {c=&s->contacts[i];break;}
    if(!c) return; /* bounded; excess contacts cannot displace a captured owner */
    *c=(Contact){.device=d,.finger=f,.used=1,.kind=IGNORE};
    if(!inside(s->safe,x,y)) return;
    if(s->controls_valid) {
        if(circle_hit(s->circles[0],x,y)) {
            if(owner(s,MOVE)) return;
            c->kind=MOVE;set_movement(s,x,y);return;
        }
        for(uint32_t i=0;i<TMLI_ACTION_COUNT;i++) {
            if(circle_hit(s->circles[i+1],x,y)) {
                uint32_t bit=1u<<i;
                c->kind=ACTION;c->action=i;
                if(!(s->frame.buttons_held & bit)) s->frame.buttons_pressed|=bit;
                s->frame.buttons_held|=bit;return;
            }
        }
    }
    if(owner(s,AIM)) return;
    c->kind=AIM;s->frame.aim_held=1;s->frame.aim_pressed=1;set_aim(s,x,y);
}
void tmli_input_move(TMLIInput *s,uint64_t d,uint64_t f,double x,double y) {
    if(!s) return;
    Contact *c=find_contact(s,d,f);if(!c) return;
    if(!within(x,y)) {tmli_input_end(s,d,f);return;}
    if(c->kind==MOVE) set_movement(s,x,y);
    if(c->kind==AIM) set_aim(s,x,y);
    /* A captured button remains held until its own contact ends.
       An ignored or action contact never slides into another control. */
}
void tmli_input_end(TMLIInput *s,uint64_t d,uint64_t f) {
    if(!s) return;
    Contact *c=find_contact(s,d,f);if(!c) return;
    enum Capture k=c->kind;uint32_t a=c->action;c->used=0;
    if(k==MOVE) {s->frame.move_x=s->frame.move_y=0;s->frame.directions=0;}
    else if(k==ACTION && !has_action(s,a)) {
        uint32_t bit=1u<<a;
        s->frame.buttons_held&=~bit;s->frame.buttons_released|=bit;
    } else if(k==AIM) {
        s->frame.aim_held=0;s->frame.aim_released=1;
        /* Last point remains valid for short taps consumed after release. */
    }
}
void tmli_input_consume(TMLIInput *s,TMLIFrame *out) {
    if(!out) return;
    if(!s) {memset(out,0,sizeof *out);return;}
    *out=s->frame;
    s->frame.buttons_pressed=s->frame.buttons_released=0;
    s->frame.aim_pressed=s->frame.aim_released=0;
}
