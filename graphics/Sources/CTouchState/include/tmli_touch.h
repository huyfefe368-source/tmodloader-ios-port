#ifndef TMLI_TOUCH_H
#define TMLI_TOUCH_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Independent, original touch-input prototype. No tModLoader or SDL symbols.
   Coordinates are VIEW POINTS, not Retina drawable pixels.
   Single-writer/event-thread use. No events are injected into other apps. */
#define TMLI_TOUCH_ABI_VERSION 1u
#define TMLI_MAX_CONTACTS 16u

typedef struct TMLIInput TMLIInput;
typedef struct { double x, y, width, height; } TMLIRect;
typedef struct { double x, y, radius; } TMLICircle;
typedef struct {
    double view_width, view_height;
    double logical_width, logical_height;
    double safe_top, safe_left, safe_bottom, safe_right;
} TMLIMetrics;
typedef struct {
    /* Movement Y positive UP, X positive RIGHT, independent of display DPI. */
    double move_x, move_y;
    /* Last pointer position in logical game coordinates, Y positive DOWN. */
    double aim_x, aim_y;
    uint32_t directions;
    uint32_t buttons_held, buttons_pressed, buttons_released;
    uint32_t aim_held, aim_pressed, aim_released, aim_valid;
} TMLIFrame;
enum {
    TMLI_DIR_LEFT = 1u, TMLI_DIR_RIGHT = 2u,
    TMLI_DIR_UP = 4u, TMLI_DIR_DOWN = 8u
};
/* Action index is also bit position; these are abstract actions, not
   Terraria bindings. A future host can customize bindings in-game. */
enum {
    TMLI_ACTION_JUMP = 0u, TMLI_ACTION_ATTACK = 1u,
    TMLI_ACTION_INTERACT = 2u, TMLI_ACTION_INVENTORY = 3u,
    TMLI_ACTION_COUNT = 4u
};
enum {
    TMLI_CONTROL_MOVE = 0u, TMLI_CONTROL_JUMP = 1u,
    TMLI_CONTROL_ATTACK = 2u, TMLI_CONTROL_INTERACT = 3u,
    TMLI_CONTROL_INVENTORY = 4u
};
uint32_t tmli_input_abi_version(void);
TMLIInput *tmli_input_create(void);
void tmli_input_destroy(TMLIInput *state);

/* Configure aspect-fit game viewport, and safe overlay clipped to it.
   Returns 0 on invalid metrics. A changed geometry cancels all contacts.
   A no-op configuration does not reset held inputs. */
uint32_t tmli_input_configure(TMLIInput *state, const TMLIMetrics *metrics);
uint32_t tmli_input_render_rect(const TMLIInput *state, TMLIRect *out);
uint32_t tmli_input_safe_rect(const TMLIInput *state, TMLIRect *out);
uint32_t tmli_input_control(const TMLIInput *state, uint32_t control, TMLICircle *out);
/* Reject letterbox bars: no clamped synthetic click. Use for new touches. */
uint32_t tmli_input_logical_point(const TMLIInput *state, double view_x, double view_y,
                                  double *logical_x, double *logical_y);
/* SDL touch x/y are normalized to the window; they may be outside 0..1.
   Transform only, do not clamp. Then pass through begin or move. */
uint32_t tmli_input_window_point(const TMLIInput *state, double nx, double ny,
                                 double *view_x, double *view_y);

/* Device+finger pair preserves independent SDL contacts. One joystick and
   one world pointer owner. The initial hit decides capture until end/cancel;
   sliding into another action never creates a new action. */
void tmli_input_begin(TMLIInput *state, uint64_t device, uint64_t finger, double x, double y);
void tmli_input_move(TMLIInput *state, uint64_t device, uint64_t finger, double x, double y);
void tmli_input_end(TMLIInput *state, uint64_t device, uint64_t finger);
void tmli_input_cancel_all(TMLIInput *state);
/* Snapshot current held state; consume accumulated edges once. This preserves
   a short down+up between frames, with pressed and released both set. */
void tmli_input_consume(TMLIInput *state, TMLIFrame *out);
#ifdef __cplusplus
}
#endif
#endif
