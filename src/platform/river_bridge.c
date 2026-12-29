/*
 * ziui River protocol C bridge (river-window-management-v1 & river-xkb-bindings-v1).
 * Owns Wayland proxies in flat integer-indexed tables and queues strongly-typed
 * events for the pure-Zig WmState machine, keeping zero raw void* in Zig business logic.
 */
#define _POSIX_C_SOURCE 200809L

#include <wayland-client.h>
#include <linux/input-event-codes.h>
#include <xkbcommon/xkbcommon-keysyms.h>
#include "river_protocols.h"

#include <dirent.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define RIVER_MAX_WINDOWS 128
#define RIVER_MAX_OUTPUTS 8
#define RIVER_MAX_SEATS 4
#define RIVER_MAX_SHELLS 16
#define RIVER_EVENT_CAP 512
#define RIVER_TEXT_MAX 96

enum {
    RIVER_EV_NONE = 0,
    RIVER_EV_UNAVAILABLE = 1,
    RIVER_EV_FINISHED = 2,
    RIVER_EV_MANAGE_START = 3,
    RIVER_EV_RENDER_START = 4,

    RIVER_EV_WINDOW_CREATED = 10,
    RIVER_EV_WINDOW_CLOSED = 11,
    RIVER_EV_WINDOW_DIMENSIONS = 12,
    RIVER_EV_WINDOW_DIMENSIONS_HINT = 13,
    RIVER_EV_WINDOW_TITLE = 14,
    RIVER_EV_WINDOW_APP_ID = 15,
    RIVER_EV_WINDOW_MOVE_REQ = 16,
    RIVER_EV_WINDOW_RESIZE_REQ = 17,
    RIVER_EV_WINDOW_MINIMIZE_REQ = 18,
    RIVER_EV_WINDOW_MAXIMIZE_REQ = 19,
    RIVER_EV_WINDOW_UNMAXIMIZE_REQ = 20,
    RIVER_EV_WINDOW_DECO_HINT = 21,
    RIVER_EV_WINDOW_FULLSCREEN_REQ = 22,
    RIVER_EV_WINDOW_EXIT_FULLSCREEN_REQ = 23,

    RIVER_EV_OUTPUT_CREATED = 30,
    RIVER_EV_OUTPUT_REMOVED = 31,
    RIVER_EV_OUTPUT_POSITION = 32,
    RIVER_EV_OUTPUT_DIMENSIONS = 33,

    RIVER_EV_SEAT_CREATED = 40,
    RIVER_EV_SEAT_REMOVED = 41,
    RIVER_EV_SEAT_WINDOW_INTERACTION = 42,
    RIVER_EV_SEAT_POINTER_ENTER = 43,
    RIVER_EV_SEAT_POINTER_LEAVE = 44,
    RIVER_EV_SEAT_OP_DELTA = 45,
    RIVER_EV_SEAT_OP_RELEASE = 46,
    RIVER_EV_SEAT_POINTER_POS = 47,

    RIVER_EV_PTR_BIND_PRESSED = 50,
    RIVER_EV_PTR_BIND_RELEASED = 51,
    RIVER_EV_KEY_BIND_PRESSED = 52,
};

enum {
    RIVER_PTR_ACT_MOVE = 1,
    RIVER_PTR_ACT_RESIZE = 2,
};

enum {
    RIVER_KEY_ACT_CLOSE = 1,
    RIVER_KEY_ACT_CYCLE_FOCUS = 2,
    RIVER_KEY_ACT_SPAWN_TERM = 3,
    RIVER_KEY_ACT_EXIT_SESSION = 4,
    RIVER_KEY_ACT_VOL_UP = 5,
    RIVER_KEY_ACT_VOL_DOWN = 6,
    RIVER_KEY_ACT_VOL_MUTE = 7,
    RIVER_KEY_ACT_BRIGHT_UP = 8,
    RIVER_KEY_ACT_BRIGHT_DOWN = 9,
    RIVER_KEY_ACT_SCREENSHOT_FULL = 10,
    RIVER_KEY_ACT_SCREENSHOT_REGION = 11,
    RIVER_KEY_ACT_SWITCHER_ALT_NEXT = 12,
    RIVER_KEY_ACT_SWITCHER_ALT_PREV = 13,
    RIVER_KEY_ACT_SWITCHER_SUPER_NEXT = 14,
    RIVER_KEY_ACT_SWITCHER_SUPER_PREV = 15,
    RIVER_KEY_ACT_SNAP_LEFT = 16,
    RIVER_KEY_ACT_SNAP_RIGHT = 17,
    RIVER_KEY_ACT_SNAP_UP = 18,
    RIVER_KEY_ACT_SNAP_DOWN = 19,
    RIVER_KEY_ACT_START_MENU = 20,
    RIVER_KEY_ACT_FULLSCREEN = 21,
    RIVER_KEY_ACT_LOCK_SCREEN = 22,
};

typedef struct {
    int32_t kind;
    int32_t id;
    int32_t aux_id;
    int32_t a;
    int32_t b;
    int32_t c;
    int32_t d;
    uint32_t text_len;
    char text[RIVER_TEXT_MAX];
} ZiuiRiverEvent;

typedef struct {
    bool in_use;
    int32_t id;
    struct river_window_v1 *proxy;
    struct river_node_v1 *node;
    struct river_decoration_v1 *deco_above;
    struct river_decoration_v1 *deco_below;
} RiverWinSlot;

typedef struct {
    bool in_use;
    int32_t id;
    struct river_output_v1 *proxy;
} RiverOutSlot;

typedef struct {
    bool in_use;
    int32_t id;
    struct river_seat_v1 *proxy;
    struct river_pointer_binding_v1 *ptr_move;
    struct river_pointer_binding_v1 *ptr_resize;
    struct river_xkb_binding_v1 *key_close;
    struct river_xkb_binding_v1 *key_cycle;
    struct river_xkb_binding_v1 *key_alt_tab;
    struct river_xkb_binding_v1 *key_super_shift_tab;
    struct river_xkb_binding_v1 *key_alt_shift_tab;
    struct river_xkb_binding_v1 *key_term;
    struct river_xkb_binding_v1 *key_exit;
    struct river_xkb_binding_v1 *key_vol_up;
    struct river_xkb_binding_v1 *key_vol_down;
    struct river_xkb_binding_v1 *key_vol_mute;
    struct river_xkb_binding_v1 *key_bright_up;
    struct river_xkb_binding_v1 *key_bright_down;
    struct river_xkb_binding_v1 *key_shot_full;
    struct river_xkb_binding_v1 *key_shot_full_alt;
    struct river_xkb_binding_v1 *key_shot_region;
    struct river_xkb_binding_v1 *key_shot_region_alt;
    struct river_xkb_binding_v1 *key_snap_left;
    struct river_xkb_binding_v1 *key_snap_right;
    struct river_xkb_binding_v1 *key_snap_up;
    struct river_xkb_binding_v1 *key_snap_down;
    struct river_xkb_binding_v1 *key_fullscreen;
    struct river_xkb_binding_v1 *key_lock;
    struct river_xkb_binding_v1 *key_super_l;
    struct river_xkb_binding_v1 *key_super_r;
    bool super_tap_armed;
    bool ptr_bindings_enabled;
    bool xkb_bindings_enabled;
} RiverSeatSlot;

typedef struct {
    bool in_use;
    int32_t id;
    struct river_shell_surface_v1 *proxy;
    struct river_node_v1 *node;
} RiverShellSlot;

static struct {
    bool initialized;
    struct wl_display *display;
    struct wl_registry *registry;
    struct river_window_manager_v1 *wm;
    struct river_xkb_bindings_v1 *xkb_bindings;

    RiverWinSlot wins[RIVER_MAX_WINDOWS];
    RiverOutSlot outs[RIVER_MAX_OUTPUTS];
    RiverSeatSlot seats[RIVER_MAX_SEATS];
    RiverShellSlot shells[RIVER_MAX_SHELLS];

    ZiuiRiverEvent events[RIVER_EVENT_CAP];
    uint32_t ev_head;
    uint32_t ev_tail;
} g_rv;

static void push_ev(const ZiuiRiverEvent *ev) {
    /* Any other key/pointer binding or drag cancels a pending bare Super tap */
    if ((ev->kind == RIVER_EV_KEY_BIND_PRESSED && ev->a != RIVER_KEY_ACT_START_MENU) ||
        ev->kind == RIVER_EV_PTR_BIND_PRESSED ||
        ev->kind == RIVER_EV_SEAT_OP_DELTA) {
        if (ev->id >= 0 && ev->id < RIVER_MAX_SEATS) {
            g_rv.seats[ev->id].super_tap_armed = false;
        }
    }
    /* Coalesce high-frequency absolute pointer_pos / op_delta (scan back 4 slots to handle POS/DELTA alternation) */
    bool is_motion = (ev->kind == RIVER_EV_SEAT_POINTER_POS || ev->kind == RIVER_EV_SEAT_OP_DELTA);
    if (is_motion && g_rv.ev_head != g_rv.ev_tail) {
        uint32_t cur = g_rv.ev_tail;
        for (int back = 0; back < 4 && cur != g_rv.ev_head; ++back) {
            cur = (cur + RIVER_EVENT_CAP - 1) % RIVER_EVENT_CAP;
            if (g_rv.events[cur].kind == ev->kind && g_rv.events[cur].id == ev->id) {
                g_rv.events[cur] = *ev;
                return;
            }
            /* Never coalesce across a transaction boundary */
            if (g_rv.events[cur].kind == RIVER_EV_MANAGE_START ||
                g_rv.events[cur].kind == RIVER_EV_RENDER_START)
            {
                break;
            }
        }
    }
    uint32_t next = (g_rv.ev_tail + 1) % RIVER_EVENT_CAP;
    if (next == g_rv.ev_head) {
        /* Never evict manage_start / render_start or lifecycle events; drop redundant motion first */
        if (is_motion) return;
        bool freed = false;
        uint32_t idx = g_rv.ev_head;
        while (idx != g_rv.ev_tail) {
            int32_t k = g_rv.events[idx].kind;
            if (k == RIVER_EV_SEAT_OP_DELTA || k == RIVER_EV_SEAT_POINTER_POS) {
                /* Compact out this droppable motion event */
                uint32_t p = idx;
                uint32_t n = (p + 1) % RIVER_EVENT_CAP;
                while (n != g_rv.ev_tail) {
                    g_rv.events[p] = g_rv.events[n];
                    p = n;
                    n = (n + 1) % RIVER_EVENT_CAP;
                }
                g_rv.ev_tail = p;
                next = (g_rv.ev_tail + 1) % RIVER_EVENT_CAP;
                freed = true;
                break;
            }
            idx = (idx + 1) % RIVER_EVENT_CAP;
        }
        if (!freed) {
            /* All queued events are critical; refuse to overwrite manage/render/lifecycle head */
            int32_t hk = g_rv.events[g_rv.ev_head].kind;
            if (hk == RIVER_EV_MANAGE_START || hk == RIVER_EV_RENDER_START ||
                hk == RIVER_EV_WINDOW_CLOSED || hk == RIVER_EV_OUTPUT_REMOVED ||
                hk == RIVER_EV_SEAT_REMOVED)
            {
                return;
            }
            g_rv.ev_head = (g_rv.ev_head + 1) % RIVER_EVENT_CAP;
        }
    }
    g_rv.events[g_rv.ev_tail] = *ev;
    g_rv.ev_tail = next;
}

static void push_text_ev(int32_t kind, int32_t id, const char *str) {
    ZiuiRiverEvent ev = {0};
    ev.kind = kind;
    ev.id = id;
    if (str) {
        size_t n = strlen(str);
        if (n >= RIVER_TEXT_MAX) n = RIVER_TEXT_MAX - 1;
        memcpy(ev.text, str, n);
        ev.text[n] = '\0';
        ev.text_len = (uint32_t)n;
    }
    push_ev(&ev);
}

static int32_t find_win_id(struct river_window_v1 *p) {
    if (!p) return -1;
    for (int i = 0; i < RIVER_MAX_WINDOWS; ++i) {
        if (g_rv.wins[i].in_use && g_rv.wins[i].proxy == p) return i;
    }
    return -1;
}

static int32_t find_seat_id(struct river_seat_v1 *p) {
    if (!p) return -1;
    for (int i = 0; i < RIVER_MAX_SEATS; ++i) {
        if (g_rv.seats[i].in_use && g_rv.seats[i].proxy == p) return i;
    }
    return -1;
}

static int32_t find_output_id(struct river_output_v1 *p) {
    if (!p) return -1;
    for (int i = 0; i < RIVER_MAX_OUTPUTS; ++i) {
        if (g_rv.outs[i].in_use && g_rv.outs[i].proxy == p) return i;
    }
    return -1;
}

/* ---- Window listener ---- */

static void on_win_closed(void *data, struct river_window_v1 *w) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_CLOSED, .id = slot->id };
    push_ev(&ev);
}

static void on_win_dim_hint(void *data, struct river_window_v1 *w, int32_t min_w, int32_t min_h, int32_t max_w, int32_t max_h) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_DIMENSIONS_HINT, .id = slot->id, .a = min_w, .b = min_h, .c = max_w, .d = max_h };
    push_ev(&ev);
}

static void on_win_dims(void *data, struct river_window_v1 *w, int32_t width, int32_t height) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_DIMENSIONS, .id = slot->id, .a = width, .b = height };
    push_ev(&ev);
}

static void on_win_app_id(void *data, struct river_window_v1 *w, const char *app_id) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    push_text_ev(RIVER_EV_WINDOW_APP_ID, slot->id, app_id);
}

static void on_win_title(void *data, struct river_window_v1 *w, const char *title) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    push_text_ev(RIVER_EV_WINDOW_TITLE, slot->id, title);
}

static void on_win_parent(void *d, struct river_window_v1 *w, struct river_window_v1 *p) { (void)d; (void)w; (void)p; }
static void on_win_deco_hint(void *data, struct river_window_v1 *w, uint32_t hint) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_DECO_HINT, .id = slot->id, .a = (int32_t)hint };
    push_ev(&ev);
}

static void on_win_move_req(void *data, struct river_window_v1 *w, struct river_seat_v1 *seat) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_MOVE_REQ, .id = slot->id, .aux_id = find_seat_id(seat) };
    push_ev(&ev);
}

static void on_win_resize_req(void *data, struct river_window_v1 *w, struct river_seat_v1 *seat, uint32_t edges) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_RESIZE_REQ, .id = slot->id, .aux_id = find_seat_id(seat), .a = (int32_t)edges };
    push_ev(&ev);
}

static void on_win_menu_req(void *d, struct river_window_v1 *w, int32_t x, int32_t y) { (void)d; (void)w; (void)x; (void)y; }

static void on_win_max_req(void *data, struct river_window_v1 *w) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_MAXIMIZE_REQ, .id = slot->id };
    push_ev(&ev);
}

static void on_win_unmax_req(void *data, struct river_window_v1 *w) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_UNMAXIMIZE_REQ, .id = slot->id };
    push_ev(&ev);
}

static void on_win_fs_req(void *data, struct river_window_v1 *w, struct river_output_v1 *o) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = {
        .kind = RIVER_EV_WINDOW_FULLSCREEN_REQ,
        .id = slot->id,
        .aux_id = find_output_id(o),
    };
    push_ev(&ev);
}

static void on_win_exit_fs_req(void *data, struct river_window_v1 *w) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_EXIT_FULLSCREEN_REQ, .id = slot->id };
    push_ev(&ev);
}

static void on_win_min_req(void *data, struct river_window_v1 *w) {
    (void)w;
    RiverWinSlot *slot = (RiverWinSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_MINIMIZE_REQ, .id = slot->id };
    push_ev(&ev);
}

static void on_win_pid(void *d, struct river_window_v1 *w, int32_t p) { (void)d; (void)w; (void)p; }
static void on_win_pres_hint(void *d, struct river_window_v1 *w, uint32_t h) { (void)d; (void)w; (void)h; }
static void on_win_ident(void *d, struct river_window_v1 *w, const char *s) { (void)d; (void)w; (void)s; }
static void on_win_capture(void *d, struct river_window_v1 *w, uint32_t c) { (void)d; (void)w; (void)c; }
static void on_win_touch_move(void *d, struct river_window_v1 *w, struct river_seat_v1 *s, int32_t tp) { (void)d; (void)w; (void)s; (void)tp; }
static void on_win_touch_resize(void *d, struct river_window_v1 *w, struct river_seat_v1 *s, int32_t tp, uint32_t e) { (void)d; (void)w; (void)s; (void)tp; (void)e; }

static const struct river_window_v1_listener k_win_listener = {
    .closed = on_win_closed,
    .dimensions_hint = on_win_dim_hint,
    .dimensions = on_win_dims,
    .app_id = on_win_app_id,
    .title = on_win_title,
    .parent = on_win_parent,
    .decoration_hint = on_win_deco_hint,
    .pointer_move_requested = on_win_move_req,
    .pointer_resize_requested = on_win_resize_req,
    .show_window_menu_requested = on_win_menu_req,
    .maximize_requested = on_win_max_req,
    .unmaximize_requested = on_win_unmax_req,
    .fullscreen_requested = on_win_fs_req,
    .exit_fullscreen_requested = on_win_exit_fs_req,
    .minimize_requested = on_win_min_req,
    .unreliable_pid = on_win_pid,
    .presentation_hint = on_win_pres_hint,
    .identifier = on_win_ident,
    .capture_sessions = on_win_capture,
    .touch_move_requested = on_win_touch_move,
    .touch_resize_requested = on_win_touch_resize,
};

/* ---- Output listener ---- */

static void on_out_removed(void *data, struct river_output_v1 *o) {
    (void)o;
    RiverOutSlot *slot = (RiverOutSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_OUTPUT_REMOVED, .id = slot->id };
    push_ev(&ev);
}
static void on_out_wl_output(void *d, struct river_output_v1 *o, uint32_t n) { (void)d; (void)o; (void)n; }
static void on_out_pos(void *data, struct river_output_v1 *o, int32_t x, int32_t y) {
    (void)o;
    RiverOutSlot *slot = (RiverOutSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_OUTPUT_POSITION, .id = slot->id, .a = x, .b = y };
    push_ev(&ev);
}
static void on_out_dims(void *data, struct river_output_v1 *o, int32_t w, int32_t h) {
    (void)o;
    RiverOutSlot *slot = (RiverOutSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_OUTPUT_DIMENSIONS, .id = slot->id, .a = w, .b = h };
    push_ev(&ev);
}
static void on_out_capture(void *d, struct river_output_v1 *o, uint32_t c) { (void)d; (void)o; (void)c; }

static const struct river_output_v1_listener k_out_listener = {
    .removed = on_out_removed,
    .wl_output = on_out_wl_output,
    .position = on_out_pos,
    .dimensions = on_out_dims,
    .capture_sessions = on_out_capture,
};

/* ---- Pointer & XKB binding listeners ---- */

static void on_ptr_move_pressed(void *data, struct river_pointer_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_PTR_BIND_PRESSED, .id = slot->id, .a = RIVER_PTR_ACT_MOVE };
    push_ev(&ev);
}
static void on_ptr_move_released(void *data, struct river_pointer_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_PTR_BIND_RELEASED, .id = slot->id, .a = RIVER_PTR_ACT_MOVE };
    push_ev(&ev);
}
static const struct river_pointer_binding_v1_listener k_ptr_move_listener = {
    .pressed = on_ptr_move_pressed,
    .released = on_ptr_move_released,
};

static void on_ptr_resize_pressed(void *data, struct river_pointer_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_PTR_BIND_PRESSED, .id = slot->id, .a = RIVER_PTR_ACT_RESIZE };
    push_ev(&ev);
}
static void on_ptr_resize_released(void *data, struct river_pointer_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_PTR_BIND_RELEASED, .id = slot->id, .a = RIVER_PTR_ACT_RESIZE };
    push_ev(&ev);
}
static const struct river_pointer_binding_v1_listener k_ptr_resize_listener = {
    .pressed = on_ptr_resize_pressed,
    .released = on_ptr_resize_released,
};

static void on_key_noop_rel(void *d, struct river_xkb_binding_v1 *b) { (void)d; (void)b; }
static void on_key_noop_rep(void *d, struct river_xkb_binding_v1 *b) { (void)d; (void)b; }

static void on_key_close_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_CLOSE };
    push_ev(&ev);
}
static void on_key_cycle_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_CYCLE_FOCUS };
    push_ev(&ev);
}
static void on_key_term_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SPAWN_TERM };
    push_ev(&ev);
}
static void on_key_exit_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_EXIT_SESSION };
    push_ev(&ev);
}
static void on_key_vol_up_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_VOL_UP };
    push_ev(&ev);
}
static void on_key_vol_down_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_VOL_DOWN };
    push_ev(&ev);
}
static void on_key_vol_mute_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_VOL_MUTE };
    push_ev(&ev);
}
static void on_key_bright_up_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_BRIGHT_UP };
    push_ev(&ev);
}
static void on_key_bright_down_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_BRIGHT_DOWN };
    push_ev(&ev);
}
static void on_key_shot_full_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SCREENSHOT_FULL };
    push_ev(&ev);
}
static void on_key_shot_region_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SCREENSHOT_REGION };
    push_ev(&ev);
}
static void on_key_switcher_alt_next_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SWITCHER_ALT_NEXT };
    push_ev(&ev);
}
static void on_key_switcher_alt_prev_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SWITCHER_ALT_PREV };
    push_ev(&ev);
}
static void on_key_switcher_super_next_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SWITCHER_SUPER_NEXT };
    push_ev(&ev);
}
static void on_key_switcher_super_prev_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SWITCHER_SUPER_PREV };
    push_ev(&ev);
}

static const struct river_xkb_binding_v1_listener k_key_close_listener = { .pressed = on_key_close_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_cycle_listener = { .pressed = on_key_cycle_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_term_listener = { .pressed = on_key_term_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_exit_listener = { .pressed = on_key_exit_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_vol_up_listener = { .pressed = on_key_vol_up_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_vol_down_listener = { .pressed = on_key_vol_down_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_vol_mute_listener = { .pressed = on_key_vol_mute_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_bright_up_listener = { .pressed = on_key_bright_up_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_bright_down_listener = { .pressed = on_key_bright_down_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_shot_full_listener = { .pressed = on_key_shot_full_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_shot_region_listener = { .pressed = on_key_shot_region_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_switcher_alt_next_listener = { .pressed = on_key_switcher_alt_next_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_switcher_alt_prev_listener = { .pressed = on_key_switcher_alt_prev_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_switcher_super_next_listener = { .pressed = on_key_switcher_super_next_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static void on_key_snap_left_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SNAP_LEFT };
    push_ev(&ev);
}
static void on_key_snap_right_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SNAP_RIGHT };
    push_ev(&ev);
}
static void on_key_snap_up_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SNAP_UP };
    push_ev(&ev);
}
static void on_key_snap_down_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_SNAP_DOWN };
    push_ev(&ev);
}
static const struct river_xkb_binding_v1_listener k_key_snap_left_listener = { .pressed = on_key_snap_left_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_snap_right_listener = { .pressed = on_key_snap_right_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_snap_up_listener = { .pressed = on_key_snap_up_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static void on_key_fullscreen_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    slot->super_tap_armed = false;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_FULLSCREEN };
    push_ev(&ev);
}
static const struct river_xkb_binding_v1_listener k_key_snap_down_listener = { .pressed = on_key_snap_down_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static void on_key_lock_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    slot->super_tap_armed = false;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_LOCK_SCREEN };
    push_ev(&ev);
}
static const struct river_xkb_binding_v1_listener k_key_fullscreen_listener = { .pressed = on_key_fullscreen_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static const struct river_xkb_binding_v1_listener k_key_lock_listener = { .pressed = on_key_lock_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };
static void on_key_super_tap_pressed(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    slot->super_tap_armed = true;
}
static void on_key_super_tap_released(void *data, struct river_xkb_binding_v1 *b) {
    (void)b;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    if (slot->super_tap_armed) {
        slot->super_tap_armed = false;
        ZiuiRiverEvent ev = { .kind = RIVER_EV_KEY_BIND_PRESSED, .id = slot->id, .a = RIVER_KEY_ACT_START_MENU };
        push_ev(&ev);
    }
}
static const struct river_xkb_binding_v1_listener k_key_super_tap_listener = {
    .pressed = on_key_super_tap_pressed,
    .released = on_key_super_tap_released,
    .stop_repeat = on_key_noop_rep,
};
static const struct river_xkb_binding_v1_listener k_key_switcher_super_prev_listener = { .pressed = on_key_switcher_super_prev_pressed, .released = on_key_noop_rel, .stop_repeat = on_key_noop_rep };

/* ---- Seat listener ---- */

static void on_seat_removed(void *data, struct river_seat_v1 *s) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_REMOVED, .id = slot->id };
    push_ev(&ev);
}
static void on_seat_wl_seat(void *d, struct river_seat_v1 *s, uint32_t n) { (void)d; (void)s; (void)n; }
static void on_seat_ptr_enter(void *data, struct river_seat_v1 *s, struct river_window_v1 *w) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_POINTER_ENTER, .id = slot->id, .aux_id = find_win_id(w) };
    push_ev(&ev);
}
static void on_seat_ptr_leave(void *data, struct river_seat_v1 *s) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_POINTER_LEAVE, .id = slot->id };
    push_ev(&ev);
}
static void on_seat_win_inter(void *data, struct river_seat_v1 *s, struct river_window_v1 *w) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_WINDOW_INTERACTION, .id = slot->id, .aux_id = find_win_id(w) };
    push_ev(&ev);
}
static void on_seat_shell_inter(void *d, struct river_seat_v1 *s, struct river_shell_surface_v1 *sh) { (void)d; (void)s; (void)sh; }
static void on_seat_op_delta(void *data, struct river_seat_v1 *s, int32_t dx, int32_t dy) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_OP_DELTA, .id = slot->id, .a = dx, .b = dy };
    push_ev(&ev);
}
static void on_seat_op_release(void *data, struct river_seat_v1 *s) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_OP_RELEASE, .id = slot->id };
    push_ev(&ev);
}
static void on_seat_ptr_pos(void *data, struct river_seat_v1 *s, int32_t x, int32_t y) {
    (void)s;
    RiverSeatSlot *slot = (RiverSeatSlot *)data;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_POINTER_POS, .id = slot->id, .a = x, .b = y };
    push_ev(&ev);
}
static void on_seat_op_dtouch(void *d, struct river_seat_v1 *s, int32_t tp, int32_t dx, int32_t dy) { (void)d; (void)s; (void)tp; (void)dx; (void)dy; }
static void on_seat_op_rtouch(void *d, struct river_seat_v1 *s, int32_t tp) { (void)d; (void)s; (void)tp; }
static void on_seat_op_ctouch(void *d, struct river_seat_v1 *s, int32_t tp) { (void)d; (void)s; (void)tp; }
static void on_seat_kb_input(void *d, struct river_seat_v1 *s) { (void)d; (void)s; }

static const struct river_seat_v1_listener k_seat_listener = {
    .removed = on_seat_removed,
    .wl_seat = on_seat_wl_seat,
    .pointer_enter = on_seat_ptr_enter,
    .pointer_leave = on_seat_ptr_leave,
    .window_interaction = on_seat_win_inter,
    .shell_surface_interaction = on_seat_shell_inter,
    .op_delta = on_seat_op_delta,
    .op_release = on_seat_op_release,
    .pointer_position = on_seat_ptr_pos,
    .op_delta_touch = on_seat_op_dtouch,
    .op_release_touch = on_seat_op_rtouch,
    .op_cancel_touch = on_seat_op_ctouch,
    .keyboard_input = on_seat_kb_input,
};

/* ---- Window Manager listener ---- */

static void on_wm_unavailable(void *d, struct river_window_manager_v1 *wm) {
    (void)d; (void)wm;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_UNAVAILABLE };
    push_ev(&ev);
}
static void on_wm_finished(void *d, struct river_window_manager_v1 *wm) {
    (void)d; (void)wm;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_FINISHED };
    push_ev(&ev);
}
static void on_wm_manage_start(void *d, struct river_window_manager_v1 *wm) {
    (void)d; (void)wm;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_MANAGE_START };
    push_ev(&ev);
}
static void on_wm_render_start(void *d, struct river_window_manager_v1 *wm) {
    (void)d; (void)wm;
    ZiuiRiverEvent ev = { .kind = RIVER_EV_RENDER_START };
    push_ev(&ev);
}
static void on_wm_locked(void *d, struct river_window_manager_v1 *wm) { (void)d; (void)wm; }
static void on_wm_unlocked(void *d, struct river_window_manager_v1 *wm) { (void)d; (void)wm; }

static void on_wm_window(void *d, struct river_window_manager_v1 *wm, struct river_window_v1 *win) {
    (void)d; (void)wm;
    for (int i = 0; i < RIVER_MAX_WINDOWS; ++i) {
        if (!g_rv.wins[i].in_use) {
            RiverWinSlot *slot = &g_rv.wins[i];
            memset(slot, 0, sizeof(*slot));
            slot->in_use = true;
            slot->id = i;
            slot->proxy = win;
            slot->node = river_window_v1_get_node(win);
            river_window_v1_add_listener(win, &k_win_listener, slot);
            ZiuiRiverEvent ev = { .kind = RIVER_EV_WINDOW_CREATED, .id = i };
            push_ev(&ev);
            return;
        }
    }
    river_window_v1_destroy(win);
}

static void on_wm_output(void *d, struct river_window_manager_v1 *wm, struct river_output_v1 *out) {
    (void)d; (void)wm;
    for (int i = 0; i < RIVER_MAX_OUTPUTS; ++i) {
        if (!g_rv.outs[i].in_use) {
            RiverOutSlot *slot = &g_rv.outs[i];
            memset(slot, 0, sizeof(*slot));
            slot->in_use = true;
            slot->id = i;
            slot->proxy = out;
            river_output_v1_add_listener(out, &k_out_listener, slot);
            ZiuiRiverEvent ev = { .kind = RIVER_EV_OUTPUT_CREATED, .id = i };
            push_ev(&ev);
            return;
        }
    }
    river_output_v1_destroy(out);
}

static void ensure_seat_xkb_bindings(RiverSeatSlot *slot) {
    if (!slot || !slot->in_use || !g_rv.xkb_bindings) return;
    if (!slot->key_close) {
        slot->key_close = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_q, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_close) river_xkb_binding_v1_add_listener(slot->key_close, &k_key_close_listener, slot);
    }
    if (!slot->key_cycle) {
        slot->key_cycle = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Tab, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_cycle) river_xkb_binding_v1_add_listener(slot->key_cycle, &k_key_switcher_super_next_listener, slot);
    }
    if (!slot->key_super_shift_tab) {
        slot->key_super_shift_tab = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_ISO_Left_Tab, RIVER_SEAT_V1_MODIFIERS_MOD4 | RIVER_SEAT_V1_MODIFIERS_SHIFT);
        if (slot->key_super_shift_tab) river_xkb_binding_v1_add_listener(slot->key_super_shift_tab, &k_key_switcher_super_prev_listener, slot);
    }
    if (!slot->key_alt_tab) {
        slot->key_alt_tab = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Tab, RIVER_SEAT_V1_MODIFIERS_MOD1);
        if (slot->key_alt_tab) river_xkb_binding_v1_add_listener(slot->key_alt_tab, &k_key_switcher_alt_next_listener, slot);
    }
    if (!slot->key_alt_shift_tab) {
        slot->key_alt_shift_tab = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_ISO_Left_Tab, RIVER_SEAT_V1_MODIFIERS_MOD1 | RIVER_SEAT_V1_MODIFIERS_SHIFT);
        if (slot->key_alt_shift_tab) river_xkb_binding_v1_add_listener(slot->key_alt_shift_tab, &k_key_switcher_alt_prev_listener, slot);
    }
    if (!slot->key_term) {
        slot->key_term = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Return, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_term) river_xkb_binding_v1_add_listener(slot->key_term, &k_key_term_listener, slot);
    }
    if (!slot->key_exit) {
        slot->key_exit = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_E, RIVER_SEAT_V1_MODIFIERS_MOD4 | RIVER_SEAT_V1_MODIFIERS_SHIFT);
        if (slot->key_exit) river_xkb_binding_v1_add_listener(slot->key_exit, &k_key_exit_listener, slot);
    }
    if (!slot->key_vol_up) {
        slot->key_vol_up = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_XF86AudioRaiseVolume, 0);
        if (slot->key_vol_up) river_xkb_binding_v1_add_listener(slot->key_vol_up, &k_key_vol_up_listener, slot);
    }
    if (!slot->key_vol_down) {
        slot->key_vol_down = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_XF86AudioLowerVolume, 0);
        if (slot->key_vol_down) river_xkb_binding_v1_add_listener(slot->key_vol_down, &k_key_vol_down_listener, slot);
    }
    if (!slot->key_vol_mute) {
        slot->key_vol_mute = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_XF86AudioMute, 0);
        if (slot->key_vol_mute) river_xkb_binding_v1_add_listener(slot->key_vol_mute, &k_key_vol_mute_listener, slot);
    }
    if (!slot->key_bright_up) {
        slot->key_bright_up = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_XF86MonBrightnessUp, 0);
        if (slot->key_bright_up) river_xkb_binding_v1_add_listener(slot->key_bright_up, &k_key_bright_up_listener, slot);
    }
    if (!slot->key_bright_down) {
        slot->key_bright_down = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_XF86MonBrightnessDown, 0);
        if (slot->key_bright_down) river_xkb_binding_v1_add_listener(slot->key_bright_down, &k_key_bright_down_listener, slot);
    }
    if (!slot->key_shot_full) {
        slot->key_shot_full = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Print, 0);
        if (slot->key_shot_full) river_xkb_binding_v1_add_listener(slot->key_shot_full, &k_key_shot_full_listener, slot);
    }
    if (!slot->key_shot_full_alt) {
        slot->key_shot_full_alt = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_P, RIVER_SEAT_V1_MODIFIERS_MOD4 | RIVER_SEAT_V1_MODIFIERS_SHIFT);
        if (slot->key_shot_full_alt) river_xkb_binding_v1_add_listener(slot->key_shot_full_alt, &k_key_shot_full_listener, slot);
    }
    if (!slot->key_shot_region) {
        slot->key_shot_region = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Print, RIVER_SEAT_V1_MODIFIERS_SHIFT);
        if (slot->key_shot_region) river_xkb_binding_v1_add_listener(slot->key_shot_region, &k_key_shot_region_listener, slot);
    }
    if (!slot->key_shot_region_alt) {
        slot->key_shot_region_alt = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_S, RIVER_SEAT_V1_MODIFIERS_MOD4 | RIVER_SEAT_V1_MODIFIERS_SHIFT);
        if (slot->key_shot_region_alt) river_xkb_binding_v1_add_listener(slot->key_shot_region_alt, &k_key_shot_region_listener, slot);
    }
    if (!slot->key_snap_left) {
        slot->key_snap_left = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Left, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_snap_left) river_xkb_binding_v1_add_listener(slot->key_snap_left, &k_key_snap_left_listener, slot);
    }
    if (!slot->key_snap_right) {
        slot->key_snap_right = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Right, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_snap_right) river_xkb_binding_v1_add_listener(slot->key_snap_right, &k_key_snap_right_listener, slot);
    }
    if (!slot->key_snap_up) {
        slot->key_snap_up = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Up, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_snap_up) river_xkb_binding_v1_add_listener(slot->key_snap_up, &k_key_snap_up_listener, slot);
    }
    if (!slot->key_snap_down) {
        slot->key_snap_down = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Down, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_snap_down) river_xkb_binding_v1_add_listener(slot->key_snap_down, &k_key_snap_down_listener, slot);
    }
    if (!slot->key_fullscreen) {
        slot->key_fullscreen = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_f, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_fullscreen) river_xkb_binding_v1_add_listener(slot->key_fullscreen, &k_key_fullscreen_listener, slot);
    }
    if (!slot->key_lock) {
        slot->key_lock = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_l, RIVER_SEAT_V1_MODIFIERS_MOD4);
        if (slot->key_lock) river_xkb_binding_v1_add_listener(slot->key_lock, &k_key_lock_listener, slot);
    }
    if (!slot->key_super_l) {
        slot->key_super_l = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Super_L, 0);
        if (slot->key_super_l) river_xkb_binding_v1_add_listener(slot->key_super_l, &k_key_super_tap_listener, slot);
    }
    if (!slot->key_super_r) {
        slot->key_super_r = river_xkb_bindings_v1_get_xkb_binding(g_rv.xkb_bindings, slot->proxy, XKB_KEY_Super_R, 0);
        if (slot->key_super_r) river_xkb_binding_v1_add_listener(slot->key_super_r, &k_key_super_tap_listener, slot);
    }
}

static void on_wm_seat(void *d, struct river_window_manager_v1 *wm, struct river_seat_v1 *seat) {
    (void)d; (void)wm;
    for (int i = 0; i < RIVER_MAX_SEATS; ++i) {
        if (!g_rv.seats[i].in_use) {
            RiverSeatSlot *slot = &g_rv.seats[i];
            memset(slot, 0, sizeof(*slot));
            slot->in_use = true;
            slot->id = i;
            slot->proxy = seat;
            river_seat_v1_add_listener(seat, &k_seat_listener, slot);

            slot->ptr_move = river_seat_v1_get_pointer_binding(seat, BTN_LEFT, RIVER_SEAT_V1_MODIFIERS_MOD4);
            if (slot->ptr_move) river_pointer_binding_v1_add_listener(slot->ptr_move, &k_ptr_move_listener, slot);

            slot->ptr_resize = river_seat_v1_get_pointer_binding(seat, BTN_RIGHT, RIVER_SEAT_V1_MODIFIERS_MOD4);
            if (slot->ptr_resize) river_pointer_binding_v1_add_listener(slot->ptr_resize, &k_ptr_resize_listener, slot);

            ensure_seat_xkb_bindings(slot);

            ZiuiRiverEvent ev = { .kind = RIVER_EV_SEAT_CREATED, .id = i };
            push_ev(&ev);
            return;
        }
    }
    river_seat_v1_destroy(seat);
}

static const struct river_window_manager_v1_listener k_wm_listener = {
    .unavailable = on_wm_unavailable,
    .finished = on_wm_finished,
    .manage_start = on_wm_manage_start,
    .render_start = on_wm_render_start,
    .session_locked = on_wm_locked,
    .session_unlocked = on_wm_unlocked,
    .window = on_wm_window,
    .output = on_wm_output,
    .seat = on_wm_seat,
};

/* ---- Registry ---- */

static void on_rv_global(void *d, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t ver) {
    (void)d;
    if (strcmp(iface, river_window_manager_v1_interface.name) == 0) {
        if (g_rv.wm) return;
        uint32_t bind_ver = ver < 7 ? ver : 7;
        g_rv.wm = wl_registry_bind(reg, name, &river_window_manager_v1_interface, bind_ver);
        if (g_rv.wm) {
            river_window_manager_v1_add_listener(g_rv.wm, &k_wm_listener, NULL);
        }
    } else if (strcmp(iface, river_xkb_bindings_v1_interface.name) == 0) {
        if (g_rv.xkb_bindings) return;
        uint32_t bind_ver = ver < 3 ? ver : 3;
        g_rv.xkb_bindings = wl_registry_bind(reg, name, &river_xkb_bindings_v1_interface, bind_ver);
        if (!g_rv.xkb_bindings) return;
        /* Handle registry ordering where seats arrived before river_xkb_bindings_v1 */
        bool any_seat = false;
        for (int i = 0; i < RIVER_MAX_SEATS; ++i) {
            if (g_rv.seats[i].in_use) {
                ensure_seat_xkb_bindings(&g_rv.seats[i]);
                any_seat = true;
            }
        }
        if (any_seat && g_rv.wm) {
            river_window_manager_v1_manage_dirty(g_rv.wm);
        }
    }
}
static void on_rv_global_remove(void *d, struct wl_registry *r, uint32_t n) { (void)d; (void)r; (void)n; }

static const struct wl_registry_listener k_rv_registry_listener = {
    .global = on_rv_global,
    .global_remove = on_rv_global_remove,
};

/* ---- Public C API ---- */

void ziui_river_shutdown(void);

bool ziui_river_init(void *wl_display_ptr) {
    if (g_rv.initialized) return true;
    if (!wl_display_ptr) return false;
    memset(&g_rv, 0, sizeof(g_rv));
    g_rv.display = (struct wl_display *)wl_display_ptr;
    g_rv.registry = wl_display_get_registry(g_rv.display);
    if (!g_rv.registry) return false;
    wl_registry_add_listener(g_rv.registry, &k_rv_registry_listener, NULL);
    wl_display_roundtrip(g_rv.display);
    if (!g_rv.wm) {
        g_rv.initialized = true;
        ziui_river_shutdown();
        return false;
    }
    g_rv.initialized = true;
    return true;
}

void ziui_river_window_destroy(int32_t id) {
    if (id < 0 || id >= RIVER_MAX_WINDOWS || !g_rv.wins[id].in_use) return;
    if (g_rv.wins[id].deco_above) river_decoration_v1_destroy(g_rv.wins[id].deco_above);
    if (g_rv.wins[id].deco_below) river_decoration_v1_destroy(g_rv.wins[id].deco_below);
    if (g_rv.wins[id].node) river_node_v1_destroy(g_rv.wins[id].node);
    if (g_rv.wins[id].proxy) river_window_v1_destroy(g_rv.wins[id].proxy);
    memset(&g_rv.wins[id], 0, sizeof(g_rv.wins[id]));
}

void ziui_river_output_destroy(int32_t id) {
    if (id < 0 || id >= RIVER_MAX_OUTPUTS || !g_rv.outs[id].in_use) return;
    if (g_rv.outs[id].proxy) river_output_v1_destroy(g_rv.outs[id].proxy);
    memset(&g_rv.outs[id], 0, sizeof(g_rv.outs[id]));
}

void ziui_river_seat_destroy(int32_t id) {
    if (id < 0 || id >= RIVER_MAX_SEATS || !g_rv.seats[id].in_use) return;
    RiverSeatSlot *s = &g_rv.seats[id];
    if (s->ptr_move) river_pointer_binding_v1_destroy(s->ptr_move);
    if (s->ptr_resize) river_pointer_binding_v1_destroy(s->ptr_resize);
    if (s->key_close) river_xkb_binding_v1_destroy(s->key_close);
    if (s->key_cycle) river_xkb_binding_v1_destroy(s->key_cycle);
    if (s->key_super_shift_tab) river_xkb_binding_v1_destroy(s->key_super_shift_tab);
    if (s->key_alt_tab) river_xkb_binding_v1_destroy(s->key_alt_tab);
    if (s->key_alt_shift_tab) river_xkb_binding_v1_destroy(s->key_alt_shift_tab);
    if (s->key_term) river_xkb_binding_v1_destroy(s->key_term);
    if (s->key_exit) river_xkb_binding_v1_destroy(s->key_exit);
    if (s->key_vol_up) river_xkb_binding_v1_destroy(s->key_vol_up);
    if (s->key_vol_down) river_xkb_binding_v1_destroy(s->key_vol_down);
    if (s->key_vol_mute) river_xkb_binding_v1_destroy(s->key_vol_mute);
    if (s->key_bright_up) river_xkb_binding_v1_destroy(s->key_bright_up);
    if (s->key_bright_down) river_xkb_binding_v1_destroy(s->key_bright_down);
    if (s->key_shot_full) river_xkb_binding_v1_destroy(s->key_shot_full);
    if (s->key_shot_full_alt) river_xkb_binding_v1_destroy(s->key_shot_full_alt);
    if (s->key_shot_region) river_xkb_binding_v1_destroy(s->key_shot_region);
    if (s->key_shot_region_alt) river_xkb_binding_v1_destroy(s->key_shot_region_alt);
    if (s->key_snap_left) river_xkb_binding_v1_destroy(s->key_snap_left);
    if (s->key_snap_right) river_xkb_binding_v1_destroy(s->key_snap_right);
    if (s->key_snap_up) river_xkb_binding_v1_destroy(s->key_snap_up);
    if (s->key_snap_down) river_xkb_binding_v1_destroy(s->key_snap_down);
    if (s->key_fullscreen) river_xkb_binding_v1_destroy(s->key_fullscreen);
    if (s->key_lock) river_xkb_binding_v1_destroy(s->key_lock);
    if (s->key_super_l) river_xkb_binding_v1_destroy(s->key_super_l);
    if (s->key_super_r) river_xkb_binding_v1_destroy(s->key_super_r);
    if (s->proxy) river_seat_v1_destroy(s->proxy);
    memset(s, 0, sizeof(*s));
}

void ziui_river_shell_destroy(int32_t id) {
    if (id < 0 || id >= RIVER_MAX_SHELLS || !g_rv.shells[id].in_use) return;
    if (g_rv.shells[id].node) river_node_v1_destroy(g_rv.shells[id].node);
    if (g_rv.shells[id].proxy) river_shell_surface_v1_destroy(g_rv.shells[id].proxy);
    memset(&g_rv.shells[id], 0, sizeof(g_rv.shells[id]));
}

void ziui_river_shutdown(void) {
    if (!g_rv.initialized) return;
    for (int i = 0; i < RIVER_MAX_SHELLS; ++i) ziui_river_shell_destroy(i);
    for (int i = 0; i < RIVER_MAX_WINDOWS; ++i) ziui_river_window_destroy(i);
    for (int i = 0; i < RIVER_MAX_SEATS; ++i) ziui_river_seat_destroy(i);
    for (int i = 0; i < RIVER_MAX_OUTPUTS; ++i) ziui_river_output_destroy(i);
    if (g_rv.xkb_bindings) river_xkb_bindings_v1_destroy(g_rv.xkb_bindings);
    if (g_rv.wm) river_window_manager_v1_destroy(g_rv.wm);
    if (g_rv.registry) wl_registry_destroy(g_rv.registry);
    memset(&g_rv, 0, sizeof(g_rv));
}

bool ziui_river_pop_event(ZiuiRiverEvent *out_ev) {
    if (g_rv.ev_head == g_rv.ev_tail) return false;
    *out_ev = g_rv.events[g_rv.ev_head];
    g_rv.ev_head = (g_rv.ev_head + 1) % RIVER_EVENT_CAP;
    return true;
}

void ziui_river_manage_finish(void) {
    if (g_rv.wm) river_window_manager_v1_manage_finish(g_rv.wm);
}

void ziui_river_manage_dirty(void) {
    if (g_rv.wm) river_window_manager_v1_manage_dirty(g_rv.wm);
}

void ziui_river_render_finish(void) {
    if (g_rv.wm) river_window_manager_v1_render_finish(g_rv.wm);
}

void ziui_river_exit_session(void) {
    if (g_rv.wm && wl_proxy_get_version((struct wl_proxy *)g_rv.wm) >= 4) {
        river_window_manager_v1_exit_session(g_rv.wm);
    }
}

void ziui_river_seat_enable_bindings(int32_t seat_id) {
    if (seat_id < 0 || seat_id >= RIVER_MAX_SEATS || !g_rv.seats[seat_id].in_use) return;
    RiverSeatSlot *s = &g_rv.seats[seat_id];
    if (!s->ptr_bindings_enabled) {
        if (s->ptr_move) river_pointer_binding_v1_enable(s->ptr_move);
        if (s->ptr_resize) river_pointer_binding_v1_enable(s->ptr_resize);
        river_seat_v1_set_xcursor_theme(s->proxy, "default", 24);
        s->ptr_bindings_enabled = true;
    }
    if (!s->xkb_bindings_enabled && g_rv.xkb_bindings) {
        ensure_seat_xkb_bindings(s);
        if (s->key_close) river_xkb_binding_v1_enable(s->key_close);
        if (s->key_cycle) river_xkb_binding_v1_enable(s->key_cycle);
        if (s->key_super_shift_tab) river_xkb_binding_v1_enable(s->key_super_shift_tab);
        if (s->key_alt_tab) river_xkb_binding_v1_enable(s->key_alt_tab);
        if (s->key_alt_shift_tab) river_xkb_binding_v1_enable(s->key_alt_shift_tab);
        if (s->key_term) river_xkb_binding_v1_enable(s->key_term);
        if (s->key_exit) river_xkb_binding_v1_enable(s->key_exit);
        if (s->key_vol_up) river_xkb_binding_v1_enable(s->key_vol_up);
        if (s->key_vol_down) river_xkb_binding_v1_enable(s->key_vol_down);
        if (s->key_vol_mute) river_xkb_binding_v1_enable(s->key_vol_mute);
        if (s->key_bright_up) river_xkb_binding_v1_enable(s->key_bright_up);
        if (s->key_bright_down) river_xkb_binding_v1_enable(s->key_bright_down);
        if (s->key_shot_full) river_xkb_binding_v1_enable(s->key_shot_full);
        if (s->key_shot_full_alt) river_xkb_binding_v1_enable(s->key_shot_full_alt);
        if (s->key_shot_region) river_xkb_binding_v1_enable(s->key_shot_region);
        if (s->key_shot_region_alt) river_xkb_binding_v1_enable(s->key_shot_region_alt);
        if (s->key_snap_left) river_xkb_binding_v1_enable(s->key_snap_left);
        if (s->key_snap_right) river_xkb_binding_v1_enable(s->key_snap_right);
        if (s->key_snap_up) river_xkb_binding_v1_enable(s->key_snap_up);
        if (s->key_snap_down) river_xkb_binding_v1_enable(s->key_snap_down);
        if (s->key_fullscreen) river_xkb_binding_v1_enable(s->key_fullscreen);
        if (s->key_lock) river_xkb_binding_v1_enable(s->key_lock);
        if (s->key_super_l) river_xkb_binding_v1_enable(s->key_super_l);
        if (s->key_super_r) river_xkb_binding_v1_enable(s->key_super_r);
        s->xkb_bindings_enabled = true;
    }
}

void ziui_river_seat_focus_window(int32_t seat_id, int32_t win_id) {
    if (seat_id < 0 || seat_id >= RIVER_MAX_SEATS || !g_rv.seats[seat_id].in_use) return;
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_seat_v1_focus_window(g_rv.seats[seat_id].proxy, g_rv.wins[win_id].proxy);
}

void ziui_river_seat_focus_shell_surface(int32_t seat_id, int32_t shell_id) {
    if (seat_id < 0 || seat_id >= RIVER_MAX_SEATS || !g_rv.seats[seat_id].in_use) return;
    if (shell_id < 0 || shell_id >= RIVER_MAX_SHELLS || !g_rv.shells[shell_id].in_use) return;
    river_seat_v1_focus_shell_surface(g_rv.seats[seat_id].proxy, g_rv.shells[shell_id].proxy);
}

void ziui_river_seat_clear_focus(int32_t seat_id) {
    if (seat_id < 0 || seat_id >= RIVER_MAX_SEATS || !g_rv.seats[seat_id].in_use) return;
    river_seat_v1_clear_focus(g_rv.seats[seat_id].proxy);
}

void ziui_river_seat_op_start_pointer(int32_t seat_id) {
    if (seat_id < 0 || seat_id >= RIVER_MAX_SEATS || !g_rv.seats[seat_id].in_use) return;
    river_seat_v1_op_start_pointer(g_rv.seats[seat_id].proxy);
}

void ziui_river_seat_op_end(int32_t seat_id) {
    if (seat_id < 0 || seat_id >= RIVER_MAX_SEATS || !g_rv.seats[seat_id].in_use) return;
    river_seat_v1_op_end(g_rv.seats[seat_id].proxy);
}

void ziui_river_window_propose_dimensions(int32_t win_id, int32_t w, int32_t h) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_propose_dimensions(g_rv.wins[win_id].proxy, w, h);
}

void ziui_river_window_hide(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_hide(g_rv.wins[win_id].proxy);
}

void ziui_river_window_show(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_show(g_rv.wins[win_id].proxy);
}

void ziui_river_window_close(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_close(g_rv.wins[win_id].proxy);
}

void ziui_river_window_inform_resize_start(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_inform_resize_start(g_rv.wins[win_id].proxy);
}

void ziui_river_window_inform_resize_end(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_inform_resize_end(g_rv.wins[win_id].proxy);
}

void ziui_river_window_set_position(int32_t win_id, int32_t x, int32_t y) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].node) river_node_v1_set_position(g_rv.wins[win_id].node, x, y);
}

void ziui_river_window_place_top(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].node) river_node_v1_place_top(g_rv.wins[win_id].node);
}

void ziui_river_window_set_borders(int32_t win_id, uint32_t edges, int32_t width, uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_set_borders(g_rv.wins[win_id].proxy, edges, width, r, g, b, a);
}

void ziui_river_window_set_clip_box(int32_t win_id, int32_t x, int32_t y, int32_t w, int32_t h) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (!g_rv.wins[win_id].proxy) return;
    if (wl_proxy_get_version((struct wl_proxy *)g_rv.wins[win_id].proxy) < 2) return;
    river_window_v1_set_clip_box(g_rv.wins[win_id].proxy, x, y, w > 0 ? w : 0, h > 0 ? h : 0);
}

void ziui_river_window_use_ssd(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_use_ssd(g_rv.wins[win_id].proxy);
}

void ziui_river_window_use_csd(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_use_csd(g_rv.wins[win_id].proxy);
}

void ziui_river_window_set_capabilities(int32_t win_id, uint32_t caps) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_set_capabilities(g_rv.wins[win_id].proxy, caps);
}

void ziui_river_window_inform_maximized(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_inform_maximized(g_rv.wins[win_id].proxy);
}

void ziui_river_window_inform_unmaximized(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_inform_unmaximized(g_rv.wins[win_id].proxy);
}

void ziui_river_window_inform_fullscreen(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_inform_fullscreen(g_rv.wins[win_id].proxy);
}

void ziui_river_window_inform_not_fullscreen(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_inform_not_fullscreen(g_rv.wins[win_id].proxy);
}

void ziui_river_window_fullscreen(int32_t win_id, int32_t out_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (out_id < 0 || out_id >= RIVER_MAX_OUTPUTS || !g_rv.outs[out_id].in_use) return;
    river_window_v1_fullscreen(g_rv.wins[win_id].proxy, g_rv.outs[out_id].proxy);
}

void ziui_river_window_exit_fullscreen(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_exit_fullscreen(g_rv.wins[win_id].proxy);
}

void ziui_river_window_set_tiled(int32_t win_id, uint32_t edges) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    river_window_v1_set_tiled(g_rv.wins[win_id].proxy, edges);
}

bool ziui_river_window_attach_decoration(int32_t win_id, void *wl_surface_ptr) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use || !wl_surface_ptr) return false;
    RiverWinSlot *slot = &g_rv.wins[win_id];
    if (slot->deco_above) return true;
    slot->deco_above = river_window_v1_get_decoration_above(slot->proxy, (struct wl_surface *)wl_surface_ptr);
    return slot->deco_above != NULL;
}

void ziui_river_window_destroy_decoration(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].deco_above) {
        river_decoration_v1_destroy(g_rv.wins[win_id].deco_above);
        g_rv.wins[win_id].deco_above = NULL;
    }
}

void ziui_river_window_set_decoration_offset(int32_t win_id, int32_t x, int32_t y) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].deco_above) {
        river_decoration_v1_set_offset(g_rv.wins[win_id].deco_above, x, y);
    }
}

void ziui_river_window_sync_decoration_commit(int32_t win_id) {
#ifdef ZIUI_USE_VULKAN
    /* Mesa Vulkan Wayland WSI commits asynchronously on its present queue;
     * emitting sync_next_commit before render_finish() triggers a protocol error. */
    (void)win_id;
    return;
#else
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].deco_above) {
        river_decoration_v1_sync_next_commit(g_rv.wins[win_id].deco_above);
    }
#endif
}

bool ziui_river_window_attach_decoration_below(int32_t win_id, void *wl_surface_ptr) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use || !wl_surface_ptr) return false;
    RiverWinSlot *slot = &g_rv.wins[win_id];
    if (slot->deco_below) return true;
    slot->deco_below = river_window_v1_get_decoration_below(slot->proxy, (struct wl_surface *)wl_surface_ptr);
    return slot->deco_below != NULL;
}

void ziui_river_window_destroy_decoration_below(int32_t win_id) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].deco_below) {
        river_decoration_v1_destroy(g_rv.wins[win_id].deco_below);
        g_rv.wins[win_id].deco_below = NULL;
    }
}

void ziui_river_window_set_decoration_below_offset(int32_t win_id, int32_t x, int32_t y) {
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].deco_below) {
        river_decoration_v1_set_offset(g_rv.wins[win_id].deco_below, x, y);
    }
}

void ziui_river_window_sync_decoration_below_commit(int32_t win_id) {
#ifdef ZIUI_USE_VULKAN
    (void)win_id;
    return;
#else
    if (win_id < 0 || win_id >= RIVER_MAX_WINDOWS || !g_rv.wins[win_id].in_use) return;
    if (g_rv.wins[win_id].deco_below) {
        river_decoration_v1_sync_next_commit(g_rv.wins[win_id].deco_below);
    }
#endif
}

int32_t ziui_river_attach_shell_surface(void *wl_surface_ptr) {
    if (!g_rv.wm || !wl_surface_ptr) return -1;
    for (int i = 0; i < RIVER_MAX_SHELLS; ++i) {
        if (!g_rv.shells[i].in_use) {
            RiverShellSlot *slot = &g_rv.shells[i];
            memset(slot, 0, sizeof(*slot));
            slot->in_use = true;
            slot->id = i;
            slot->proxy = river_window_manager_v1_get_shell_surface(g_rv.wm, (struct wl_surface *)wl_surface_ptr);
            if (!slot->proxy) {
                memset(slot, 0, sizeof(*slot));
                return -1;
            }
            slot->node = river_shell_surface_v1_get_node(slot->proxy);
            return i;
        }
    }
    return -1;
}

void ziui_river_shell_set_position(int32_t shell_id, int32_t x, int32_t y) {
    if (shell_id < 0 || shell_id >= RIVER_MAX_SHELLS || !g_rv.shells[shell_id].in_use) return;
    if (g_rv.shells[shell_id].node) river_node_v1_set_position(g_rv.shells[shell_id].node, x, y);
}

void ziui_river_shell_place_top(int32_t shell_id) {
    if (shell_id < 0 || shell_id >= RIVER_MAX_SHELLS || !g_rv.shells[shell_id].in_use) return;
    if (g_rv.shells[shell_id].node) river_node_v1_place_top(g_rv.shells[shell_id].node);
}

void ziui_river_shell_place_bottom(int32_t shell_id) {
    if (shell_id < 0 || shell_id >= RIVER_MAX_SHELLS || !g_rv.shells[shell_id].in_use) return;
    if (g_rv.shells[shell_id].node) river_node_v1_place_bottom(g_rv.shells[shell_id].node);
}

void ziui_river_shell_sync_next_commit(int32_t shell_id) {
    if (shell_id < 0 || shell_id >= RIVER_MAX_SHELLS || !g_rv.shells[shell_id].in_use) return;
    if (g_rv.shells[shell_id].proxy) river_shell_surface_v1_sync_next_commit(g_rv.shells[shell_id].proxy);
}

void ziui_river_ignore_sigchld(void) {
    signal(SIGCHLD, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
}

void ziui_river_spawn_terminal(void) {
    pid_t pid = fork();
    if (pid == 0) {
        /* Restore default SIGCHLD/SIGPIPE so child shells/tools behave normally */
        signal(SIGCHLD, SIG_DFL);
        signal(SIGPIPE, SIG_DFL);
        setsid();
        const char *env_term = getenv("TERMINAL");
        if (env_term && env_term[0] != '\0') {
            execlp(env_term, env_term, (char *)NULL);
        }
        static const char *const fallbacks[] = { "foot", "alacritty", "kitty", "wezterm", "xterm" };
        for (size_t i = 0; i < sizeof(fallbacks) / sizeof(fallbacks[0]); ++i) {
            execlp(fallbacks[i], fallbacks[i], (char *)NULL);
        }
        _exit(127);
    }
}

void ziui_river_local_clock(int32_t *out_hour, int32_t *out_min, int32_t *out_sec, int32_t *out_msec, int64_t *out_epoch_min) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    time_t now = ts.tv_sec;
    struct tm tm_val;
    localtime_r(&now, &tm_val);
    if (out_hour) *out_hour = tm_val.tm_hour;
    if (out_min) *out_min = tm_val.tm_min;
    if (out_sec) *out_sec = tm_val.tm_sec;
    if (out_msec) *out_msec = (int32_t)(ts.tv_nsec / 1000000L);
    if (out_epoch_min) *out_epoch_min = (int64_t)(now / 60);
}

typedef void (*ZiuiDesktopFileCb)(void *user_data, const uint8_t *data, size_t len);

static void scan_desktop_dir(const char *dir_path, ZiuiDesktopFileCb cb, void *user_data) {
    DIR *dir = opendir(dir_path);
    if (!dir) return;
    const size_t buf_cap = 65536;
    uint8_t *file_buf = (uint8_t *)malloc(buf_cap);
    if (!file_buf) {
        closedir(dir);
        return;
    }
    char path_buf[512];
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        size_t n = strlen(ent->d_name);
        if (n < 9 || strcmp(ent->d_name + n - 8, ".desktop") != 0) continue;
        int written = snprintf(path_buf, sizeof(path_buf), "%s/%s", dir_path, ent->d_name);
        if (written <= 0 || (size_t)written >= sizeof(path_buf)) continue;
        FILE *fp = fopen(path_buf, "rb");
        if (!fp) continue;
        size_t rd = fread(file_buf, 1, buf_cap, fp);
        fclose(fp);
        if (rd > 0) cb(user_data, file_buf, rd);
    }
    free(file_buf);
    closedir(dir);
}

static uint64_t hash_dir_mtime(uint64_t h, const char *path) {
    struct stat st;
    h ^= 0x9e3779b97f4a7c15ULL;
    if (stat(path, &st) == 0) {
        h = (h ^ (uint64_t)st.st_mtim.tv_sec) * 0x100000001b3ULL;
        h = (h ^ (uint64_t)st.st_mtim.tv_nsec) * 0x100000001b3ULL;
    } else {
        h = (h ^ 0xffULL) * 0x100000001b3ULL;
    }
    return h;
}

uint64_t ziui_river_desktop_dirs_stamp(void) {
    uint64_t h = 0xcbf29ce484222325ULL;
    const char *home = getenv("HOME");
    if (home && home[0] != '\0') {
        char buf[512];
        int n = snprintf(buf, sizeof(buf), "%s/.local/share/applications", home);
        if (n > 0 && (size_t)n < sizeof(buf)) h = hash_dir_mtime(h, buf);
        n = snprintf(buf, sizeof(buf), "%s/.local/share/flatpak/exports/share/applications", home);
        if (n > 0 && (size_t)n < sizeof(buf)) h = hash_dir_mtime(h, buf);
    }
    h = hash_dir_mtime(h, "/usr/share/applications");
    h = hash_dir_mtime(h, "/var/lib/flatpak/exports/share/applications");
    return h;
}

void ziui_river_scan_desktop_apps(ZiuiDesktopFileCb cb, void *user_data) {
    if (!cb) return;
    const char *home = getenv("HOME");
    if (home && home[0] != '\0') {
        char local_dir[512];
        int n = snprintf(local_dir, sizeof(local_dir), "%s/.local/share/applications", home);
        if (n > 0 && (size_t)n < sizeof(local_dir)) {
            scan_desktop_dir(local_dir, cb, user_data);
        }
        n = snprintf(local_dir, sizeof(local_dir), "%s/.local/share/flatpak/exports/share/applications", home);
        if (n > 0 && (size_t)n < sizeof(local_dir)) {
            scan_desktop_dir(local_dir, cb, user_data);
        }
    }
    scan_desktop_dir("/usr/share/applications", cb, user_data);
    scan_desktop_dir("/var/lib/flatpak/exports/share/applications", cb, user_data);
}

void ziui_river_init_session_env(void) {
    setenv("XDG_CURRENT_DESKTOP", "ziui", 0);
    setenv("XDG_SESSION_TYPE", "wayland", 1);
}

void ziui_river_spawn_command(const char *cmd, size_t len, bool in_terminal) {
    if (!cmd || len == 0 || len >= 2048) return;
    char cmd_buf[2048];
    memcpy(cmd_buf, cmd, len);
    cmd_buf[len] = '\0';

    pid_t pid = fork();
    if (pid == 0) {
        pid_t grand = fork();
        if (grand == 0) {
            signal(SIGCHLD, SIG_DFL);
            signal(SIGPIPE, SIG_DFL);
            setsid();
            if (in_terminal) {
                const char *env_term = getenv("TERMINAL");
                if (env_term && env_term[0] != '\0') {
                    execlp(env_term, env_term, "-e", "sh", "-c", cmd_buf, (char *)NULL);
                }
                static const char *const terms[] = { "foot", "alacritty", "kitty", "wezterm", "xterm" };
                for (size_t i = 0; i < sizeof(terms) / sizeof(terms[0]); ++i) {
                    execlp(terms[i], terms[i], "-e", "sh", "-c", cmd_buf, (char *)NULL);
                }
            } else {
                execl("/bin/sh", "sh", "-c", cmd_buf, (char *)NULL);
            }
            _exit(127);
        }
        _exit(grand < 0 ? 1 : 0);
    } else if (pid > 0) {
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
}

/* Splits a Freedesktop Desktop Entry Exec string into argv[] without invoking /bin/sh. */
void ziui_river_spawn_desktop_exec(const char *exec_str, size_t len, bool in_terminal) {
    if (!exec_str || len == 0 || len >= 2048) return;
    char storage[2048];
    char *argv[64];
    int argc = 0;
    size_t out = 0;
    size_t i = 0;

    while (i < len && argc < 60) {
        while (i < len && (exec_str[i] == ' ' || exec_str[i] == '\t')) ++i;
        if (i >= len) break;
        if (out >= sizeof(storage) - 1) return;
        argv[argc++] = &storage[out];
        char quote = 0;
        while (i < len) {
            char c = exec_str[i];
            if (quote == 0) {
                if (c == ' ' || c == '\t') break;
                if (c == '"' || c == '\'') {
                    quote = c;
                    ++i;
                    continue;
                }
                if (c == '\\' && i + 1 < len) {
                    ++i;
                    c = exec_str[i];
                }
                if (out >= sizeof(storage) - 1) return;
                storage[out++] = c;
                ++i;
            } else if (quote == '\'') {
                if (c == '\'') {
                    quote = 0;
                    ++i;
                    continue;
                }
                if (out >= sizeof(storage) - 1) return;
                storage[out++] = c;
                ++i;
            } else {
                if (c == '"') {
                    quote = 0;
                    ++i;
                    continue;
                }
                if (c == '\\' && i + 1 < len) {
                    char next = exec_str[i + 1];
                    if (next == '"' || next == '\\' || next == '$' || next == '`') {
                        ++i;
                        c = exec_str[i];
                    }
                }
                if (out >= sizeof(storage) - 1) return;
                storage[out++] = c;
                ++i;
            }
        }
        storage[out++] = '\0';
    }
    if (argc == 0) return;
    argv[argc] = NULL;

    pid_t pid = fork();
    if (pid == 0) {
        pid_t grand = fork();
        if (grand == 0) {
            signal(SIGCHLD, SIG_DFL);
            signal(SIGPIPE, SIG_DFL);
            setsid();
            if (in_terminal) {
                char *term_argv[66];
                term_argv[1] = "-e";
                for (int k = 0; k <= argc; ++k) term_argv[2 + k] = argv[k];
                const char *env_term = getenv("TERMINAL");
                if (env_term && env_term[0] != '\0') {
                    term_argv[0] = (char *)env_term;
                    execvp(env_term, term_argv);
                }
                static const char *const terms[] = { "foot", "alacritty", "kitty", "wezterm", "xterm" };
                for (size_t t = 0; t < sizeof(terms) / sizeof(terms[0]); ++t) {
                    term_argv[0] = (char *)terms[t];
                    execvp(terms[t], term_argv);
                }
            } else {
                execvp(argv[0], argv);
            }
            _exit(127);
        }
        _exit(grand < 0 ? 1 : 0);
    } else if (pid > 0) {
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
}

int32_t ziui_river_config_watch_init(const char *dir_path, size_t len) {
    if (!dir_path || len == 0 || len >= 512) return -1;
    char path_buf[512];
    memcpy(path_buf, dir_path, len);
    path_buf[len] = '\0';
    mkdir(path_buf, 0755);

    int fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (fd < 0) return -1;
    int wd = inotify_add_watch(fd, path_buf, IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE);
    if (wd < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

bool ziui_river_config_watch_drain(int32_t fd) {
    if (fd < 0) return false;
    char buf[1024] __attribute__((aligned(__alignof__(struct inotify_event))));
    bool changed = false;
    for (;;) {
        ssize_t n = read(fd, buf, sizeof(buf));
        if (n <= 0) break;
        size_t off = 0;
        while (off + sizeof(struct inotify_event) <= (size_t)n) {
            const struct inotify_event *ev = (const struct inotify_event *)(buf + off);
            if (ev->len > 0 && strcmp(ev->name, "desktop.conf") == 0) {
                changed = true;
            }
            off += sizeof(struct inotify_event) + ev->len;
        }
    }
    return changed;
}

void ziui_river_config_watch_close(int32_t fd) {
    if (fd >= 0) close(fd);
}
