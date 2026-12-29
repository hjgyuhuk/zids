#ifndef ZIUI_RIVER_PROTOCOLS_H
#define ZIUI_RIVER_PROTOCOLS_H

/* Auto-generated from official river-window-management-v1.xml & river-xkb-bindings-v1.xml */
#include <stdint.h>
#include <stddef.h>
#include <wayland-client.h>

#ifdef __cplusplus
extern "C" {
#endif

struct river_window_manager_v1;
struct river_window_v1;
struct river_decoration_v1;
struct river_shell_surface_v1;
struct river_node_v1;
struct river_output_v1;
struct river_seat_v1;
struct river_pointer_binding_v1;
struct river_xkb_bindings_v1;
struct river_xkb_binding_v1;
struct river_xkb_bindings_seat_v1;

extern const struct wl_interface river_window_manager_v1_interface;
extern const struct wl_interface river_window_v1_interface;
extern const struct wl_interface river_decoration_v1_interface;
extern const struct wl_interface river_shell_surface_v1_interface;
extern const struct wl_interface river_node_v1_interface;
extern const struct wl_interface river_output_v1_interface;
extern const struct wl_interface river_seat_v1_interface;
extern const struct wl_interface river_pointer_binding_v1_interface;
extern const struct wl_interface river_xkb_bindings_v1_interface;
extern const struct wl_interface river_xkb_binding_v1_interface;
extern const struct wl_interface river_xkb_bindings_seat_v1_interface;

enum river_window_manager_v1_error {
    RIVER_WINDOW_MANAGER_V1_ERROR_SEQUENCE_ORDER = 0,
    RIVER_WINDOW_MANAGER_V1_ERROR_ROLE = 1,
    RIVER_WINDOW_MANAGER_V1_ERROR_UNRESPONSIVE = 2,
};

struct river_window_manager_v1_listener {
    void (*unavailable)(void *data, struct river_window_manager_v1 *river_window_manager_v1);
    void (*finished)(void *data, struct river_window_manager_v1 *river_window_manager_v1);
    void (*manage_start)(void *data, struct river_window_manager_v1 *river_window_manager_v1);
    void (*render_start)(void *data, struct river_window_manager_v1 *river_window_manager_v1);
    void (*session_locked)(void *data, struct river_window_manager_v1 *river_window_manager_v1);
    void (*session_unlocked)(void *data, struct river_window_manager_v1 *river_window_manager_v1);
    void (*window)(void *data, struct river_window_manager_v1 *river_window_manager_v1, struct river_window_v1 * id);
    void (*output)(void *data, struct river_window_manager_v1 *river_window_manager_v1, struct river_output_v1 * id);
    void (*seat)(void *data, struct river_window_manager_v1 *river_window_manager_v1, struct river_seat_v1 * id);
};

static inline int river_window_manager_v1_add_listener(struct river_window_manager_v1 *river_window_manager_v1, const struct river_window_manager_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_window_manager_v1, (void (**)(void))listener, data);
}

#define RIVER_WINDOW_MANAGER_V1_STOP 0
#define RIVER_WINDOW_MANAGER_V1_DESTROY 1
#define RIVER_WINDOW_MANAGER_V1_MANAGE_FINISH 2
#define RIVER_WINDOW_MANAGER_V1_MANAGE_DIRTY 3
#define RIVER_WINDOW_MANAGER_V1_RENDER_FINISH 4
#define RIVER_WINDOW_MANAGER_V1_GET_SHELL_SURFACE 5
#define RIVER_WINDOW_MANAGER_V1_EXIT_SESSION 6

static inline void river_window_manager_v1_set_user_data(struct river_window_manager_v1 *river_window_manager_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_window_manager_v1, user_data);
}
static inline void *river_window_manager_v1_get_user_data(struct river_window_manager_v1 *river_window_manager_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_window_manager_v1);
}

static inline void river_window_manager_v1_stop(struct river_window_manager_v1 *river_window_manager_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_STOP, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), 0);
}

static inline void river_window_manager_v1_destroy(struct river_window_manager_v1 *river_window_manager_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_window_manager_v1_manage_finish(struct river_window_manager_v1 *river_window_manager_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_MANAGE_FINISH, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), 0);
}

static inline void river_window_manager_v1_manage_dirty(struct river_window_manager_v1 *river_window_manager_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_MANAGE_DIRTY, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), 0);
}

static inline void river_window_manager_v1_render_finish(struct river_window_manager_v1 *river_window_manager_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_RENDER_FINISH, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), 0);
}

static inline struct river_shell_surface_v1 * river_window_manager_v1_get_shell_surface(struct river_window_manager_v1 *river_window_manager_v1, struct wl_surface * surface) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_GET_SHELL_SURFACE, &river_shell_surface_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), 0, NULL, surface);
    return (struct river_shell_surface_v1 *)id;
}

static inline void river_window_manager_v1_exit_session(struct river_window_manager_v1 *river_window_manager_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_manager_v1, RIVER_WINDOW_MANAGER_V1_EXIT_SESSION, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_manager_v1), 0);
}

enum river_window_v1_error {
    RIVER_WINDOW_V1_ERROR_NODE_EXISTS = 0,
    RIVER_WINDOW_V1_ERROR_INVALID_DIMENSIONS = 1,
    RIVER_WINDOW_V1_ERROR_INVALID_BORDER = 2,
    RIVER_WINDOW_V1_ERROR_INVALID_CLIP_BOX = 3,
};

enum river_window_v1_decoration_hint {
    RIVER_WINDOW_V1_DECORATION_HINT_ONLY_SUPPORTS_CSD = 0,
    RIVER_WINDOW_V1_DECORATION_HINT_PREFERS_CSD = 1,
    RIVER_WINDOW_V1_DECORATION_HINT_PREFERS_SSD = 2,
    RIVER_WINDOW_V1_DECORATION_HINT_NO_PREFERENCE = 3,
};

enum river_window_v1_edges {
    RIVER_WINDOW_V1_EDGES_NONE = 0,
    RIVER_WINDOW_V1_EDGES_TOP = 1,
    RIVER_WINDOW_V1_EDGES_BOTTOM = 2,
    RIVER_WINDOW_V1_EDGES_LEFT = 4,
    RIVER_WINDOW_V1_EDGES_RIGHT = 8,
};

enum river_window_v1_capabilities {
    RIVER_WINDOW_V1_CAPABILITIES_WINDOW_MENU = 1,
    RIVER_WINDOW_V1_CAPABILITIES_MAXIMIZE = 2,
    RIVER_WINDOW_V1_CAPABILITIES_FULLSCREEN = 4,
    RIVER_WINDOW_V1_CAPABILITIES_MINIMIZE = 8,
};

struct river_window_v1_listener {
    void (*closed)(void *data, struct river_window_v1 *river_window_v1);
    void (*dimensions_hint)(void *data, struct river_window_v1 *river_window_v1, int32_t min_width, int32_t min_height, int32_t max_width, int32_t max_height);
    void (*dimensions)(void *data, struct river_window_v1 *river_window_v1, int32_t width, int32_t height);
    void (*app_id)(void *data, struct river_window_v1 *river_window_v1, const char * app_id);
    void (*title)(void *data, struct river_window_v1 *river_window_v1, const char * title);
    void (*parent)(void *data, struct river_window_v1 *river_window_v1, struct river_window_v1 * parent);
    void (*decoration_hint)(void *data, struct river_window_v1 *river_window_v1, uint32_t hint);
    void (*pointer_move_requested)(void *data, struct river_window_v1 *river_window_v1, struct river_seat_v1 * seat);
    void (*pointer_resize_requested)(void *data, struct river_window_v1 *river_window_v1, struct river_seat_v1 * seat, uint32_t edges);
    void (*show_window_menu_requested)(void *data, struct river_window_v1 *river_window_v1, int32_t x, int32_t y);
    void (*maximize_requested)(void *data, struct river_window_v1 *river_window_v1);
    void (*unmaximize_requested)(void *data, struct river_window_v1 *river_window_v1);
    void (*fullscreen_requested)(void *data, struct river_window_v1 *river_window_v1, struct river_output_v1 * output);
    void (*exit_fullscreen_requested)(void *data, struct river_window_v1 *river_window_v1);
    void (*minimize_requested)(void *data, struct river_window_v1 *river_window_v1);
    void (*unreliable_pid)(void *data, struct river_window_v1 *river_window_v1, int32_t unreliable_pid);
    void (*presentation_hint)(void *data, struct river_window_v1 *river_window_v1, uint32_t hint);
    void (*identifier)(void *data, struct river_window_v1 *river_window_v1, const char * identifier);
    void (*capture_sessions)(void *data, struct river_window_v1 *river_window_v1, uint32_t count);
    void (*touch_move_requested)(void *data, struct river_window_v1 *river_window_v1, struct river_seat_v1 * seat, int32_t touch_point);
    void (*touch_resize_requested)(void *data, struct river_window_v1 *river_window_v1, struct river_seat_v1 * seat, int32_t touch_point, uint32_t edges);
};

static inline int river_window_v1_add_listener(struct river_window_v1 *river_window_v1, const struct river_window_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_window_v1, (void (**)(void))listener, data);
}

#define RIVER_WINDOW_V1_DESTROY 0
#define RIVER_WINDOW_V1_CLOSE 1
#define RIVER_WINDOW_V1_GET_NODE 2
#define RIVER_WINDOW_V1_PROPOSE_DIMENSIONS 3
#define RIVER_WINDOW_V1_HIDE 4
#define RIVER_WINDOW_V1_SHOW 5
#define RIVER_WINDOW_V1_USE_CSD 6
#define RIVER_WINDOW_V1_USE_SSD 7
#define RIVER_WINDOW_V1_SET_BORDERS 8
#define RIVER_WINDOW_V1_SET_TILED 9
#define RIVER_WINDOW_V1_GET_DECORATION_ABOVE 10
#define RIVER_WINDOW_V1_GET_DECORATION_BELOW 11
#define RIVER_WINDOW_V1_INFORM_RESIZE_START 12
#define RIVER_WINDOW_V1_INFORM_RESIZE_END 13
#define RIVER_WINDOW_V1_SET_CAPABILITIES 14
#define RIVER_WINDOW_V1_INFORM_MAXIMIZED 15
#define RIVER_WINDOW_V1_INFORM_UNMAXIMIZED 16
#define RIVER_WINDOW_V1_INFORM_FULLSCREEN 17
#define RIVER_WINDOW_V1_INFORM_NOT_FULLSCREEN 18
#define RIVER_WINDOW_V1_FULLSCREEN 19
#define RIVER_WINDOW_V1_EXIT_FULLSCREEN 20
#define RIVER_WINDOW_V1_SET_CLIP_BOX 21
#define RIVER_WINDOW_V1_SET_CONTENT_CLIP_BOX 22
#define RIVER_WINDOW_V1_SET_DIMENSION_BOUNDS 23

static inline void river_window_v1_set_user_data(struct river_window_v1 *river_window_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_window_v1, user_data);
}
static inline void *river_window_v1_get_user_data(struct river_window_v1 *river_window_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_window_v1);
}

static inline void river_window_v1_destroy(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_window_v1_close(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_CLOSE, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline struct river_node_v1 * river_window_v1_get_node(struct river_window_v1 *river_window_v1) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_GET_NODE, &river_node_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, NULL);
    return (struct river_node_v1 *)id;
}

static inline void river_window_v1_propose_dimensions(struct river_window_v1 *river_window_v1, int32_t width, int32_t height) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_PROPOSE_DIMENSIONS, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, width, height);
}

static inline void river_window_v1_hide(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_HIDE, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_show(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SHOW, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_use_csd(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_USE_CSD, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_use_ssd(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_USE_SSD, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_set_borders(struct river_window_v1 *river_window_v1, uint32_t edges, int32_t width, uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SET_BORDERS, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, edges, width, r, g, b, a);
}

static inline void river_window_v1_set_tiled(struct river_window_v1 *river_window_v1, uint32_t edges) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SET_TILED, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, edges);
}

static inline struct river_decoration_v1 * river_window_v1_get_decoration_above(struct river_window_v1 *river_window_v1, struct wl_surface * surface) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_GET_DECORATION_ABOVE, &river_decoration_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, NULL, surface);
    return (struct river_decoration_v1 *)id;
}

static inline struct river_decoration_v1 * river_window_v1_get_decoration_below(struct river_window_v1 *river_window_v1, struct wl_surface * surface) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_GET_DECORATION_BELOW, &river_decoration_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, NULL, surface);
    return (struct river_decoration_v1 *)id;
}

static inline void river_window_v1_inform_resize_start(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_INFORM_RESIZE_START, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_inform_resize_end(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_INFORM_RESIZE_END, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_set_capabilities(struct river_window_v1 *river_window_v1, uint32_t caps) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SET_CAPABILITIES, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, caps);
}

static inline void river_window_v1_inform_maximized(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_INFORM_MAXIMIZED, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_inform_unmaximized(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_INFORM_UNMAXIMIZED, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_inform_fullscreen(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_INFORM_FULLSCREEN, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_inform_not_fullscreen(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_INFORM_NOT_FULLSCREEN, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_fullscreen(struct river_window_v1 *river_window_v1, struct river_output_v1 * output) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_FULLSCREEN, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, output);
}

static inline void river_window_v1_exit_fullscreen(struct river_window_v1 *river_window_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_EXIT_FULLSCREEN, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0);
}

static inline void river_window_v1_set_clip_box(struct river_window_v1 *river_window_v1, int32_t x, int32_t y, int32_t width, int32_t height) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SET_CLIP_BOX, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, x, y, width, height);
}

static inline void river_window_v1_set_content_clip_box(struct river_window_v1 *river_window_v1, int32_t x, int32_t y, int32_t width, int32_t height) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SET_CONTENT_CLIP_BOX, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, x, y, width, height);
}

static inline void river_window_v1_set_dimension_bounds(struct river_window_v1 *river_window_v1, int32_t max_width, int32_t max_height) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_window_v1, RIVER_WINDOW_V1_SET_DIMENSION_BOUNDS, NULL, wl_proxy_get_version((struct wl_proxy *)river_window_v1), 0, max_width, max_height);
}

enum river_decoration_v1_error {
    RIVER_DECORATION_V1_ERROR_NO_COMMIT = 0,
};

#define RIVER_DECORATION_V1_DESTROY 0
#define RIVER_DECORATION_V1_SET_OFFSET 1
#define RIVER_DECORATION_V1_SYNC_NEXT_COMMIT 2

static inline void river_decoration_v1_set_user_data(struct river_decoration_v1 *river_decoration_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_decoration_v1, user_data);
}
static inline void *river_decoration_v1_get_user_data(struct river_decoration_v1 *river_decoration_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_decoration_v1);
}

static inline void river_decoration_v1_destroy(struct river_decoration_v1 *river_decoration_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_decoration_v1, RIVER_DECORATION_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_decoration_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_decoration_v1_set_offset(struct river_decoration_v1 *river_decoration_v1, int32_t x, int32_t y) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_decoration_v1, RIVER_DECORATION_V1_SET_OFFSET, NULL, wl_proxy_get_version((struct wl_proxy *)river_decoration_v1), 0, x, y);
}

static inline void river_decoration_v1_sync_next_commit(struct river_decoration_v1 *river_decoration_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_decoration_v1, RIVER_DECORATION_V1_SYNC_NEXT_COMMIT, NULL, wl_proxy_get_version((struct wl_proxy *)river_decoration_v1), 0);
}

enum river_shell_surface_v1_error {
    RIVER_SHELL_SURFACE_V1_ERROR_NODE_EXISTS = 0,
    RIVER_SHELL_SURFACE_V1_ERROR_NO_COMMIT = 1,
};

#define RIVER_SHELL_SURFACE_V1_DESTROY 0
#define RIVER_SHELL_SURFACE_V1_GET_NODE 1
#define RIVER_SHELL_SURFACE_V1_SYNC_NEXT_COMMIT 2

static inline void river_shell_surface_v1_set_user_data(struct river_shell_surface_v1 *river_shell_surface_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_shell_surface_v1, user_data);
}
static inline void *river_shell_surface_v1_get_user_data(struct river_shell_surface_v1 *river_shell_surface_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_shell_surface_v1);
}

static inline void river_shell_surface_v1_destroy(struct river_shell_surface_v1 *river_shell_surface_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_shell_surface_v1, RIVER_SHELL_SURFACE_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_shell_surface_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline struct river_node_v1 * river_shell_surface_v1_get_node(struct river_shell_surface_v1 *river_shell_surface_v1) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_shell_surface_v1, RIVER_SHELL_SURFACE_V1_GET_NODE, &river_node_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_shell_surface_v1), 0, NULL);
    return (struct river_node_v1 *)id;
}

static inline void river_shell_surface_v1_sync_next_commit(struct river_shell_surface_v1 *river_shell_surface_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_shell_surface_v1, RIVER_SHELL_SURFACE_V1_SYNC_NEXT_COMMIT, NULL, wl_proxy_get_version((struct wl_proxy *)river_shell_surface_v1), 0);
}

#define RIVER_NODE_V1_DESTROY 0
#define RIVER_NODE_V1_SET_POSITION 1
#define RIVER_NODE_V1_PLACE_TOP 2
#define RIVER_NODE_V1_PLACE_BOTTOM 3
#define RIVER_NODE_V1_PLACE_ABOVE 4
#define RIVER_NODE_V1_PLACE_BELOW 5

static inline void river_node_v1_set_user_data(struct river_node_v1 *river_node_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_node_v1, user_data);
}
static inline void *river_node_v1_get_user_data(struct river_node_v1 *river_node_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_node_v1);
}

static inline void river_node_v1_destroy(struct river_node_v1 *river_node_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_node_v1, RIVER_NODE_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_node_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_node_v1_set_position(struct river_node_v1 *river_node_v1, int32_t x, int32_t y) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_node_v1, RIVER_NODE_V1_SET_POSITION, NULL, wl_proxy_get_version((struct wl_proxy *)river_node_v1), 0, x, y);
}

static inline void river_node_v1_place_top(struct river_node_v1 *river_node_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_node_v1, RIVER_NODE_V1_PLACE_TOP, NULL, wl_proxy_get_version((struct wl_proxy *)river_node_v1), 0);
}

static inline void river_node_v1_place_bottom(struct river_node_v1 *river_node_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_node_v1, RIVER_NODE_V1_PLACE_BOTTOM, NULL, wl_proxy_get_version((struct wl_proxy *)river_node_v1), 0);
}

static inline void river_node_v1_place_above(struct river_node_v1 *river_node_v1, struct river_node_v1 * other) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_node_v1, RIVER_NODE_V1_PLACE_ABOVE, NULL, wl_proxy_get_version((struct wl_proxy *)river_node_v1), 0, other);
}

static inline void river_node_v1_place_below(struct river_node_v1 *river_node_v1, struct river_node_v1 * other) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_node_v1, RIVER_NODE_V1_PLACE_BELOW, NULL, wl_proxy_get_version((struct wl_proxy *)river_node_v1), 0, other);
}

enum river_output_v1_error {
    RIVER_OUTPUT_V1_ERROR_INVALID_PRESENTATION_MODE = 0,
};

enum river_output_v1_presentation_mode {
    RIVER_OUTPUT_V1_PRESENTATION_MODE_VSYNC = 0,
    RIVER_OUTPUT_V1_PRESENTATION_MODE_ASYNC = 1,
};

struct river_output_v1_listener {
    void (*removed)(void *data, struct river_output_v1 *river_output_v1);
    void (*wl_output)(void *data, struct river_output_v1 *river_output_v1, uint32_t name);
    void (*position)(void *data, struct river_output_v1 *river_output_v1, int32_t x, int32_t y);
    void (*dimensions)(void *data, struct river_output_v1 *river_output_v1, int32_t width, int32_t height);
    void (*capture_sessions)(void *data, struct river_output_v1 *river_output_v1, uint32_t count);
};

static inline int river_output_v1_add_listener(struct river_output_v1 *river_output_v1, const struct river_output_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_output_v1, (void (**)(void))listener, data);
}

#define RIVER_OUTPUT_V1_DESTROY 0
#define RIVER_OUTPUT_V1_SET_PRESENTATION_MODE 1

static inline void river_output_v1_set_user_data(struct river_output_v1 *river_output_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_output_v1, user_data);
}
static inline void *river_output_v1_get_user_data(struct river_output_v1 *river_output_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_output_v1);
}

static inline void river_output_v1_destroy(struct river_output_v1 *river_output_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_output_v1, RIVER_OUTPUT_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_output_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_output_v1_set_presentation_mode(struct river_output_v1 *river_output_v1, uint32_t mode) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_output_v1, RIVER_OUTPUT_V1_SET_PRESENTATION_MODE, NULL, wl_proxy_get_version((struct wl_proxy *)river_output_v1), 0, mode);
}

enum river_seat_v1_modifiers {
    RIVER_SEAT_V1_MODIFIERS_NONE = 0,
    RIVER_SEAT_V1_MODIFIERS_SHIFT = 1,
    RIVER_SEAT_V1_MODIFIERS_CTRL = 4,
    RIVER_SEAT_V1_MODIFIERS_MOD1 = 8,
    RIVER_SEAT_V1_MODIFIERS_MOD3 = 32,
    RIVER_SEAT_V1_MODIFIERS_MOD4 = 64,
    RIVER_SEAT_V1_MODIFIERS_MOD5 = 128,
};

struct river_seat_v1_listener {
    void (*removed)(void *data, struct river_seat_v1 *river_seat_v1);
    void (*wl_seat)(void *data, struct river_seat_v1 *river_seat_v1, uint32_t name);
    void (*pointer_enter)(void *data, struct river_seat_v1 *river_seat_v1, struct river_window_v1 * window);
    void (*pointer_leave)(void *data, struct river_seat_v1 *river_seat_v1);
    void (*window_interaction)(void *data, struct river_seat_v1 *river_seat_v1, struct river_window_v1 * window);
    void (*shell_surface_interaction)(void *data, struct river_seat_v1 *river_seat_v1, struct river_shell_surface_v1 * shell_surface);
    void (*op_delta)(void *data, struct river_seat_v1 *river_seat_v1, int32_t dx, int32_t dy);
    void (*op_release)(void *data, struct river_seat_v1 *river_seat_v1);
    void (*pointer_position)(void *data, struct river_seat_v1 *river_seat_v1, int32_t x, int32_t y);
    void (*op_delta_touch)(void *data, struct river_seat_v1 *river_seat_v1, int32_t touch_point, int32_t dx, int32_t dy);
    void (*op_release_touch)(void *data, struct river_seat_v1 *river_seat_v1, int32_t touch_point);
    void (*op_cancel_touch)(void *data, struct river_seat_v1 *river_seat_v1, int32_t touch_point);
    void (*keyboard_input)(void *data, struct river_seat_v1 *river_seat_v1);
};

static inline int river_seat_v1_add_listener(struct river_seat_v1 *river_seat_v1, const struct river_seat_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_seat_v1, (void (**)(void))listener, data);
}

#define RIVER_SEAT_V1_DESTROY 0
#define RIVER_SEAT_V1_FOCUS_WINDOW 1
#define RIVER_SEAT_V1_FOCUS_SHELL_SURFACE 2
#define RIVER_SEAT_V1_CLEAR_FOCUS 3
#define RIVER_SEAT_V1_OP_START_POINTER 4
#define RIVER_SEAT_V1_OP_END 5
#define RIVER_SEAT_V1_GET_POINTER_BINDING 6
#define RIVER_SEAT_V1_SET_XCURSOR_THEME 7
#define RIVER_SEAT_V1_POINTER_WARP 8
#define RIVER_SEAT_V1_OP_START_TOUCH 9
#define RIVER_SEAT_V1_OP_END_TOUCH 10
#define RIVER_SEAT_V1_NOTIFY_NEXT_KEYBOARD_INPUT 11

static inline void river_seat_v1_set_user_data(struct river_seat_v1 *river_seat_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_seat_v1, user_data);
}
static inline void *river_seat_v1_get_user_data(struct river_seat_v1 *river_seat_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_seat_v1);
}

static inline void river_seat_v1_destroy(struct river_seat_v1 *river_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_seat_v1_focus_window(struct river_seat_v1 *river_seat_v1, struct river_window_v1 * window) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_FOCUS_WINDOW, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, window);
}

static inline void river_seat_v1_focus_shell_surface(struct river_seat_v1 *river_seat_v1, struct river_shell_surface_v1 * shell_surface) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_FOCUS_SHELL_SURFACE, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, shell_surface);
}

static inline void river_seat_v1_clear_focus(struct river_seat_v1 *river_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_CLEAR_FOCUS, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0);
}

static inline void river_seat_v1_op_start_pointer(struct river_seat_v1 *river_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_OP_START_POINTER, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0);
}

static inline void river_seat_v1_op_end(struct river_seat_v1 *river_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_OP_END, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0);
}

static inline struct river_pointer_binding_v1 * river_seat_v1_get_pointer_binding(struct river_seat_v1 *river_seat_v1, uint32_t button, uint32_t modifiers) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_GET_POINTER_BINDING, &river_pointer_binding_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, NULL, button, modifiers);
    return (struct river_pointer_binding_v1 *)id;
}

static inline void river_seat_v1_set_xcursor_theme(struct river_seat_v1 *river_seat_v1, const char * name, uint32_t size) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_SET_XCURSOR_THEME, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, name, size);
}

static inline void river_seat_v1_pointer_warp(struct river_seat_v1 *river_seat_v1, int32_t x, int32_t y) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_POINTER_WARP, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, x, y);
}

static inline void river_seat_v1_op_start_touch(struct river_seat_v1 *river_seat_v1, int32_t touch_point) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_OP_START_TOUCH, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, touch_point);
}

static inline void river_seat_v1_op_end_touch(struct river_seat_v1 *river_seat_v1, int32_t touch_point) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_OP_END_TOUCH, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0, touch_point);
}

static inline void river_seat_v1_notify_next_keyboard_input(struct river_seat_v1 *river_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_seat_v1, RIVER_SEAT_V1_NOTIFY_NEXT_KEYBOARD_INPUT, NULL, wl_proxy_get_version((struct wl_proxy *)river_seat_v1), 0);
}

struct river_pointer_binding_v1_listener {
    void (*pressed)(void *data, struct river_pointer_binding_v1 *river_pointer_binding_v1);
    void (*released)(void *data, struct river_pointer_binding_v1 *river_pointer_binding_v1);
};

static inline int river_pointer_binding_v1_add_listener(struct river_pointer_binding_v1 *river_pointer_binding_v1, const struct river_pointer_binding_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_pointer_binding_v1, (void (**)(void))listener, data);
}

#define RIVER_POINTER_BINDING_V1_DESTROY 0
#define RIVER_POINTER_BINDING_V1_ENABLE 1
#define RIVER_POINTER_BINDING_V1_DISABLE 2

static inline void river_pointer_binding_v1_set_user_data(struct river_pointer_binding_v1 *river_pointer_binding_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_pointer_binding_v1, user_data);
}
static inline void *river_pointer_binding_v1_get_user_data(struct river_pointer_binding_v1 *river_pointer_binding_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_pointer_binding_v1);
}

static inline void river_pointer_binding_v1_destroy(struct river_pointer_binding_v1 *river_pointer_binding_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_pointer_binding_v1, RIVER_POINTER_BINDING_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_pointer_binding_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_pointer_binding_v1_enable(struct river_pointer_binding_v1 *river_pointer_binding_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_pointer_binding_v1, RIVER_POINTER_BINDING_V1_ENABLE, NULL, wl_proxy_get_version((struct wl_proxy *)river_pointer_binding_v1), 0);
}

static inline void river_pointer_binding_v1_disable(struct river_pointer_binding_v1 *river_pointer_binding_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_pointer_binding_v1, RIVER_POINTER_BINDING_V1_DISABLE, NULL, wl_proxy_get_version((struct wl_proxy *)river_pointer_binding_v1), 0);
}

enum river_xkb_bindings_v1_error {
    RIVER_XKB_BINDINGS_V1_ERROR_OBJECT_ALREADY_CREATED = 0,
};

#define RIVER_XKB_BINDINGS_V1_DESTROY 0
#define RIVER_XKB_BINDINGS_V1_GET_XKB_BINDING 1
#define RIVER_XKB_BINDINGS_V1_GET_SEAT 2

static inline void river_xkb_bindings_v1_set_user_data(struct river_xkb_bindings_v1 *river_xkb_bindings_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_xkb_bindings_v1, user_data);
}
static inline void *river_xkb_bindings_v1_get_user_data(struct river_xkb_bindings_v1 *river_xkb_bindings_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_xkb_bindings_v1);
}

static inline void river_xkb_bindings_v1_destroy(struct river_xkb_bindings_v1 *river_xkb_bindings_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_v1, RIVER_XKB_BINDINGS_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline struct river_xkb_binding_v1 * river_xkb_bindings_v1_get_xkb_binding(struct river_xkb_bindings_v1 *river_xkb_bindings_v1, struct river_seat_v1 * seat, uint32_t keysym, uint32_t modifiers) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_v1, RIVER_XKB_BINDINGS_V1_GET_XKB_BINDING, &river_xkb_binding_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_v1), 0, seat, NULL, keysym, modifiers);
    return (struct river_xkb_binding_v1 *)id;
}

static inline struct river_xkb_bindings_seat_v1 * river_xkb_bindings_v1_get_seat(struct river_xkb_bindings_v1 *river_xkb_bindings_v1, struct river_seat_v1 * seat) {
    struct wl_proxy *id = wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_v1, RIVER_XKB_BINDINGS_V1_GET_SEAT, &river_xkb_bindings_seat_v1_interface, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_v1), 0, NULL, seat);
    return (struct river_xkb_bindings_seat_v1 *)id;
}

struct river_xkb_binding_v1_listener {
    void (*pressed)(void *data, struct river_xkb_binding_v1 *river_xkb_binding_v1);
    void (*released)(void *data, struct river_xkb_binding_v1 *river_xkb_binding_v1);
    void (*stop_repeat)(void *data, struct river_xkb_binding_v1 *river_xkb_binding_v1);
};

static inline int river_xkb_binding_v1_add_listener(struct river_xkb_binding_v1 *river_xkb_binding_v1, const struct river_xkb_binding_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_xkb_binding_v1, (void (**)(void))listener, data);
}

#define RIVER_XKB_BINDING_V1_DESTROY 0
#define RIVER_XKB_BINDING_V1_SET_LAYOUT_OVERRIDE 1
#define RIVER_XKB_BINDING_V1_ENABLE 2
#define RIVER_XKB_BINDING_V1_DISABLE 3

static inline void river_xkb_binding_v1_set_user_data(struct river_xkb_binding_v1 *river_xkb_binding_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_xkb_binding_v1, user_data);
}
static inline void *river_xkb_binding_v1_get_user_data(struct river_xkb_binding_v1 *river_xkb_binding_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_xkb_binding_v1);
}

static inline void river_xkb_binding_v1_destroy(struct river_xkb_binding_v1 *river_xkb_binding_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_binding_v1, RIVER_XKB_BINDING_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_binding_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_xkb_binding_v1_set_layout_override(struct river_xkb_binding_v1 *river_xkb_binding_v1, uint32_t layout) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_binding_v1, RIVER_XKB_BINDING_V1_SET_LAYOUT_OVERRIDE, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_binding_v1), 0, layout);
}

static inline void river_xkb_binding_v1_enable(struct river_xkb_binding_v1 *river_xkb_binding_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_binding_v1, RIVER_XKB_BINDING_V1_ENABLE, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_binding_v1), 0);
}

static inline void river_xkb_binding_v1_disable(struct river_xkb_binding_v1 *river_xkb_binding_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_binding_v1, RIVER_XKB_BINDING_V1_DISABLE, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_binding_v1), 0);
}

struct river_xkb_bindings_seat_v1_listener {
    void (*ate_unbound_key)(void *data, struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1);
    void (*modifiers_update)(void *data, struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1, uint32_t old, uint32_t new);
};

static inline int river_xkb_bindings_seat_v1_add_listener(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1, const struct river_xkb_bindings_seat_v1_listener *listener, void *data) {
    return wl_proxy_add_listener((struct wl_proxy *)river_xkb_bindings_seat_v1, (void (**)(void))listener, data);
}

#define RIVER_XKB_BINDINGS_SEAT_V1_DESTROY 0
#define RIVER_XKB_BINDINGS_SEAT_V1_ENSURE_NEXT_KEY_EATEN 1
#define RIVER_XKB_BINDINGS_SEAT_V1_CANCEL_ENSURE_NEXT_KEY_EATEN 2
#define RIVER_XKB_BINDINGS_SEAT_V1_MODIFIERS_WATCH 3

static inline void river_xkb_bindings_seat_v1_set_user_data(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1, void *user_data) {
    wl_proxy_set_user_data((struct wl_proxy *)river_xkb_bindings_seat_v1, user_data);
}
static inline void *river_xkb_bindings_seat_v1_get_user_data(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1) {
    return wl_proxy_get_user_data((struct wl_proxy *)river_xkb_bindings_seat_v1);
}

static inline void river_xkb_bindings_seat_v1_destroy(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_seat_v1, RIVER_XKB_BINDINGS_SEAT_V1_DESTROY, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_seat_v1), WL_MARSHAL_FLAG_DESTROY);
}

static inline void river_xkb_bindings_seat_v1_ensure_next_key_eaten(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_seat_v1, RIVER_XKB_BINDINGS_SEAT_V1_ENSURE_NEXT_KEY_EATEN, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_seat_v1), 0);
}

static inline void river_xkb_bindings_seat_v1_cancel_ensure_next_key_eaten(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_seat_v1, RIVER_XKB_BINDINGS_SEAT_V1_CANCEL_ENSURE_NEXT_KEY_EATEN, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_seat_v1), 0);
}

static inline void river_xkb_bindings_seat_v1_modifiers_watch(struct river_xkb_bindings_seat_v1 *river_xkb_bindings_seat_v1, uint32_t modifiers) {
    wl_proxy_marshal_flags((struct wl_proxy *)river_xkb_bindings_seat_v1, RIVER_XKB_BINDINGS_SEAT_V1_MODIFIERS_WATCH, NULL, wl_proxy_get_version((struct wl_proxy *)river_xkb_bindings_seat_v1), 0, modifiers);
}

#ifdef __cplusplus
}
#endif
#endif /* ZIUI_RIVER_PROTOCOLS_H */
