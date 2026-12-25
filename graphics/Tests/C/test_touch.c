#include "tmli_touch.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>

#define CLOSE(a,b) assert(fabs((a)-(b)) < 1e-8)
#define BIT(i) (1u<<(i))
static TMLIMetrics metrics(double w,double h) {
    return (TMLIMetrics){.view_width=w,.view_height=h,.logical_width=1280,.logical_height=720};
}
static TMLIFrame consume(TMLIInput *s) { TMLIFrame f;tmli_input_consume(s,&f);return f; }
static TMLICircle circle(TMLIInput *s,uint32_t control) { TMLICircle c;assert(tmli_input_control(s,control,&c));return c; }
static TMLIInput *state(void) {
    TMLIInput *s=tmli_input_create();assert(s);
    TMLIMetrics m=metrics(844,390);m.safe_left=44;m.safe_right=44;m.safe_bottom=21;
    assert(tmli_input_configure(s,&m));return s;
}
static void viewport_test(void) {
    TMLIInput *s=state();TMLIRect r;assert(tmli_input_render_rect(s,&r));
    CLOSE(r.width,390*1280.0/720.0);CLOSE(r.height,390);CLOSE(r.x,(844-r.width)/2);CLOSE(r.y,0);
    double x=0,y=0;
    assert(tmli_input_logical_point(s,r.x+r.width*.5,r.y+r.height*.5,&x,&y));
    CLOSE(x,640);CLOSE(y,360);
    assert(tmli_input_logical_point(s,r.x,r.y,&x,&y));CLOSE(x,0);CLOSE(y,0);
    assert(tmli_input_logical_point(s,r.x+r.width,r.y+r.height,&x,&y));CLOSE(x,1280);CLOSE(y,720);
    assert(!tmli_input_logical_point(s,0,195,&x,&y));
    assert(!tmli_input_logical_point(s,NAN,195,&x,&y));
    assert(tmli_input_window_point(s,.5,.5,&x,&y));CLOSE(x,422);CLOSE(y,195);
    assert(tmli_input_window_point(s,-.1,1.25,&x,&y));CLOSE(x,-84.4);CLOSE(y,487.5);
    assert(!tmli_input_logical_point(s,x,y,&x,&y));
    tmli_input_destroy(s);puts("PASS viewport aspect-fit/letterbox/normalized mapping");
}
static void layout_test(void) {
    TMLIInput *s=state();
    const double sizes[][2]={{844,390},{520,230},{385,170},{390,844},{1024,768},{120,220},{220,96}};
    for(uint32_t j=0;j<sizeof sizes/sizeof *sizes;j++) {
        TMLIMetrics m=metrics(sizes[j][0],sizes[j][1]);
        m.safe_left=8;m.safe_top=8;m.safe_right=8;m.safe_bottom=8;
        assert(tmli_input_configure(s,&m));
        TMLIRect r;assert(tmli_input_safe_rect(s,&r));
        if(r.width<120 || r.height<80) {TMLICircle c;assert(!tmli_input_control(s,0,&c));continue;}
        TMLICircle c[5];
        for(uint32_t i=0;i<5;i++){
            c[i]=circle(s,i);
            assert(c[i].x-c[i].radius>=r.x-1e-8);
            assert(c[i].y-c[i].radius>=r.y-1e-8);
            assert(c[i].x+c[i].radius<=r.x+r.width+1e-8);
            assert(c[i].y+c[i].radius<=r.y+r.height+1e-8);
        }
        for(uint32_t a=0;a<5;a++)for(uint32_t b=a+1;b<5;b++)
            assert(hypot(c[a].x-c[b].x,c[a].y-c[b].y)>=c[a].radius+c[b].radius);
    }
    tmli_input_destroy(s);puts("PASS 7 geometry layouts including portrait, tiny and unavailable controls");
}
static void joystick_test(void) {
    TMLIInput *s=state();TMLICircle c=circle(s,TMLI_CONTROL_MOVE);
    tmli_input_begin(s,10,1,c.x,c.y);TMLIFrame f=consume(s);CLOSE(f.move_x,0);CLOSE(f.move_y,0);
    tmli_input_move(s,10,1,c.x+c.radius*.1,c.y);f=consume(s);CLOSE(f.move_x,0);
    tmli_input_move(s,10,1,c.x+c.radius*3,c.y);f=consume(s);CLOSE(f.move_x,1);assert(f.directions==TMLI_DIR_RIGHT);
    tmli_input_move(s,10,1,c.x-c.radius*2,c.y-c.radius*2);f=consume(s);
    CLOSE(hypot(f.move_x,f.move_y),1);assert(f.directions==(TMLI_DIR_LEFT|TMLI_DIR_UP));
    tmli_input_begin(s,20,1,c.x,c.y); /* same finger number, distinct device */
    tmli_input_move(s,20,1,c.x+c.radius,c.y);f=consume(s);assert(f.directions==(TMLI_DIR_LEFT|TMLI_DIR_UP));
    tmli_input_end(s,10,1);f=consume(s);CLOSE(f.move_x,0);CLOSE(f.move_y,0);
    tmli_input_move(s,20,1,c.x+c.radius,c.y);f=consume(s);assert(f.directions==0);
    tmli_input_end(s,20,1);tmli_input_destroy(s);puts("PASS radial deadzone, normalized diagonal and single joystick capture");
}
static void concurrent_test(void) {
    TMLIInput *s=state();
    TMLICircle j=circle(s,0),attack=circle(s,2),jump=circle(s,1);
    tmli_input_begin(s,0,1,j.x,j.y);tmli_input_move(s,0,1,j.x-j.radius*2,j.y);
    tmli_input_begin(s,0,2,attack.x,attack.y);
    tmli_input_begin(s,0,3,jump.x,jump.y);tmli_input_end(s,0,3);
    TMLIFrame f=consume(s);assert(f.buttons_held==BIT(TMLI_ACTION_ATTACK));
    assert(f.buttons_pressed==(BIT(TMLI_ACTION_ATTACK)|BIT(TMLI_ACTION_JUMP)));
    assert(f.buttons_released==BIT(TMLI_ACTION_JUMP));CLOSE(f.move_x,-1);
    f=consume(s);assert(!f.buttons_pressed&&!f.buttons_released);
    tmli_input_begin(s,0,4,attack.x,attack.y);f=consume(s);assert(!f.buttons_pressed);
    tmli_input_end(s,0,2);f=consume(s);assert(f.buttons_held==BIT(TMLI_ACTION_ATTACK)&&!f.buttons_released);
    tmli_input_move(s,0,4,jump.x,jump.y);f=consume(s);
    assert(f.buttons_held==BIT(TMLI_ACTION_ATTACK)&&!f.buttons_pressed);
    tmli_input_end(s,0,4);f=consume(s);assert(f.buttons_released==BIT(TMLI_ACTION_ATTACK)&&!f.buttons_held);
    tmli_input_end(s,0,1);f=consume(s);CLOSE(f.move_x,0);
    tmli_input_destroy(s);puts("PASS simultaneous movement/actions, fast tap edges, same-button ownership, no slide retarget");
}
static void pointer_test(void) {
    TMLIInput *s=state();TMLIRect r;assert(tmli_input_render_rect(s,&r));
    double cx=r.x+r.width*.5,cy=r.y+r.height*.5;
    tmli_input_begin(s,1,1,0,cy); /* letterbox */
    tmli_input_move(s,1,1,cx,cy);TMLIFrame f=consume(s);assert(!f.aim_held&&!f.aim_pressed);
    tmli_input_end(s,1,1);
    tmli_input_begin(s,1,2,cx,cy);f=consume(s);assert(f.aim_held&&f.aim_pressed&&f.aim_valid);
    CLOSE(f.aim_x,640);CLOSE(f.aim_y,360);
    tmli_input_begin(s,1,3,cx+8,cy+8);f=consume(s);assert(!f.aim_pressed);
    TMLICircle a=circle(s,2);
    tmli_input_move(s,1,2,a.x,a.y);f=consume(s);assert(f.aim_held&&!f.buttons_held);
    tmli_input_move(s,1,2,-50,r.y+r.height+30);f=consume(s);CLOSE(f.aim_x,0);CLOSE(f.aim_y,720);
    tmli_input_end(s,1,2);f=consume(s);assert(f.aim_released&&!f.aim_held&&f.aim_valid);
    tmli_input_move(s,1,3,cx,cy);f=consume(s);assert(!f.aim_held);
    tmli_input_end(s,1,3);
    tmli_input_begin(s,1,4,cx,cy);tmli_input_end(s,1,4);f=consume(s);
    assert(f.aim_pressed&&f.aim_released&&!f.aim_held&&f.aim_valid);
    tmli_input_destroy(s);puts("PASS one pointer owner, letterbox rejection, live clamping and tap retention");
}
static void resize_cancel_test(void) {
    TMLIInput *s=state();TMLICircle a=circle(s,2),j=circle(s,0);
    tmli_input_begin(s,0,1,j.x,j.y);tmli_input_move(s,0,1,j.x,j.y-j.radius);
    tmli_input_begin(s,0,2,a.x,a.y);
    TMLIMetrics unchanged=metrics(844,390);unchanged.safe_left=44;unchanged.safe_right=44;unchanged.safe_bottom=21;
    assert(tmli_input_configure(s,&unchanged));
    TMLIFrame f=consume(s);assert(f.buttons_held==BIT(TMLI_ACTION_ATTACK));CLOSE(f.move_y,1);
    TMLIMetrics portrait=metrics(390,844);portrait.safe_top=44;portrait.safe_bottom=34;
    assert(tmli_input_configure(s,&portrait));f=consume(s);
    assert(!f.buttons_held && f.buttons_released==BIT(TMLI_ACTION_ATTACK));CLOSE(f.move_y,0);
    tmli_input_move(s,0,1,25,25);tmli_input_end(s,0,2);f=consume(s);assert(!f.buttons_released&&!f.directions);
    a=circle(s,2);tmli_input_begin(s,0,3,a.x,a.y);tmli_input_cancel_all(s);
    f=consume(s);assert(!f.buttons_pressed && !f.buttons_held && f.buttons_released==BIT(TMLI_ACTION_ATTACK));
    assert(!f.aim_valid);
    tmli_input_end(s,0,3);f=consume(s);assert(!f.buttons_pressed&&!f.buttons_released);
    tmli_input_destroy(s);puts("PASS no-op resize preserves; rotation/background cancel clears held and stale press");
}
static void invalid_capacity_test(void) {
    TMLIInput *s=state();TMLICircle a=circle(s,2);
    tmli_input_begin(s,0,1,NAN,a.y);TMLIFrame f=consume(s);assert(!f.buttons_held);
    tmli_input_begin(s,0,1,a.x,a.y);tmli_input_begin(s,0,1,a.x,a.y);
    f=consume(s);assert(f.buttons_pressed==BIT(TMLI_ACTION_ATTACK));
    tmli_input_move(s,0,1,INFINITY,a.y);f=consume(s);assert(f.buttons_released==BIT(TMLI_ACTION_ATTACK));
    for(uint64_t i=0;i<TMLI_MAX_CONTACTS;i++)tmli_input_begin(s,9,i,a.x,a.y);
    tmli_input_begin(s,99,99,a.x,a.y);
    for(uint64_t i=0;i<TMLI_MAX_CONTACTS;i++)tmli_input_end(s,9,i);
    f=consume(s);assert(!f.buttons_held && f.buttons_released==BIT(TMLI_ACTION_ATTACK));
    tmli_input_end(s,99,99);f=consume(s);assert(!f.buttons_released);
    TMLIMetrics m=metrics(0,390);assert(!tmli_input_configure(s,&m));
    assert(!tmli_input_control(s,2,&a));
    tmli_input_begin(s,0,4,a.x,a.y);f=consume(s);assert(!f.buttons_held&&!f.aim_held);
    m=metrics(50,50);assert(tmli_input_configure(s,&m));assert(!tmli_input_control(s,0,&a));
    tmli_input_destroy(s);puts("PASS invalid metrics/events, duplicate IDs, bounded contacts and small display");
}
static uint32_t rng=0x741b2c95;
static uint32_t rand32(void) { rng^=rng<<13;rng^=rng>>17;rng^=rng<<5;return rng; }
static void fuzz_test(void) {
    TMLIInput *s=state();
    for(unsigned i=0;i<100000;i++) {
        uint32_t op=rand32()%40;uint64_t device=rand32()%3,finger=rand32()%21;
        double x=(double)(rand32()%1400)-200,y=(double)(rand32()%900)-100;
        if(op<13)tmli_input_begin(s,device,finger,x,y);
        else if(op<28)tmli_input_move(s,device,finger,x,y);
        else if(op<38)tmli_input_end(s,device,finger);
        else if(op==38)tmli_input_cancel_all(s);
        else {TMLIMetrics m=metrics((double)(rand32()%900+200),(double)(rand32()%700+100));assert(tmli_input_configure(s,&m));}
        TMLIFrame f=consume(s);
        assert(isfinite(f.move_x)&&isfinite(f.move_y));
        assert(hypot(f.move_x,f.move_y)<=1.00000001);
        assert(((f.buttons_held|f.buttons_pressed|f.buttons_released)&~15u)==0);
        assert((f.directions&~15u)==0);
        if(f.aim_valid)assert(isfinite(f.aim_x)&&isfinite(f.aim_y)&&f.aim_x>=0&&f.aim_x<=1280&&f.aim_y>=0&&f.aim_y<=720);
    }
    tmli_input_cancel_all(s);TMLIFrame f=consume(s);assert(!f.buttons_held&&!f.directions&&!f.aim_held);
    tmli_input_destroy(s);puts("PASS 100,000 deterministic mixed input / resize events");
}
int main(void) {
    assert(tmli_input_abi_version()==1u);
    viewport_test();layout_test();joystick_test();concurrent_test();pointer_test();
    resize_cancel_test();invalid_capacity_test();fuzz_test();
    puts("8/8 host touch core test groups passed");
    return 0;
}
