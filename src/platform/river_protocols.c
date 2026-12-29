#include "river_protocols.h"

/* Auto-generated from official river-window-management-v1.xml & river-xkb-bindings-v1.xml */

static const struct wl_interface *ziui_river_null_types[] = {
    NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
};

static const struct wl_interface *river_window_manager_v1_requests_get_shell_surface_types[] = { &river_shell_surface_v1_interface, &wl_surface_interface };
static const struct wl_message river_window_manager_v1_requests[] = {
    { "stop", "", ziui_river_null_types },
    { "destroy", "", ziui_river_null_types },
    { "manage_finish", "", ziui_river_null_types },
    { "manage_dirty", "", ziui_river_null_types },
    { "render_finish", "", ziui_river_null_types },
    { "get_shell_surface", "no", river_window_manager_v1_requests_get_shell_surface_types },
    { "exit_session", "4", ziui_river_null_types },
};
static const struct wl_interface *river_window_manager_v1_events_window_types[] = { &river_window_v1_interface };
static const struct wl_interface *river_window_manager_v1_events_output_types[] = { &river_output_v1_interface };
static const struct wl_interface *river_window_manager_v1_events_seat_types[] = { &river_seat_v1_interface };
static const struct wl_message river_window_manager_v1_events[] = {
    { "unavailable", "", ziui_river_null_types },
    { "finished", "", ziui_river_null_types },
    { "manage_start", "", ziui_river_null_types },
    { "render_start", "", ziui_river_null_types },
    { "session_locked", "", ziui_river_null_types },
    { "session_unlocked", "", ziui_river_null_types },
    { "window", "n", river_window_manager_v1_events_window_types },
    { "output", "n", river_window_manager_v1_events_output_types },
    { "seat", "n", river_window_manager_v1_events_seat_types },
};
const struct wl_interface river_window_manager_v1_interface = {
    "river_window_manager_v1", 7,
    7, river_window_manager_v1_requests,
    9, river_window_manager_v1_events,
};

static const struct wl_interface *river_window_v1_requests_get_node_types[] = { &river_node_v1_interface };
static const struct wl_interface *river_window_v1_requests_get_decoration_above_types[] = { &river_decoration_v1_interface, &wl_surface_interface };
static const struct wl_interface *river_window_v1_requests_get_decoration_below_types[] = { &river_decoration_v1_interface, &wl_surface_interface };
static const struct wl_interface *river_window_v1_requests_fullscreen_types[] = { &river_output_v1_interface };
static const struct wl_message river_window_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "close", "", ziui_river_null_types },
    { "get_node", "n", river_window_v1_requests_get_node_types },
    { "propose_dimensions", "ii", ziui_river_null_types },
    { "hide", "", ziui_river_null_types },
    { "show", "", ziui_river_null_types },
    { "use_csd", "", ziui_river_null_types },
    { "use_ssd", "", ziui_river_null_types },
    { "set_borders", "uiuuuu", ziui_river_null_types },
    { "set_tiled", "u", ziui_river_null_types },
    { "get_decoration_above", "no", river_window_v1_requests_get_decoration_above_types },
    { "get_decoration_below", "no", river_window_v1_requests_get_decoration_below_types },
    { "inform_resize_start", "", ziui_river_null_types },
    { "inform_resize_end", "", ziui_river_null_types },
    { "set_capabilities", "u", ziui_river_null_types },
    { "inform_maximized", "", ziui_river_null_types },
    { "inform_unmaximized", "", ziui_river_null_types },
    { "inform_fullscreen", "", ziui_river_null_types },
    { "inform_not_fullscreen", "", ziui_river_null_types },
    { "fullscreen", "o", river_window_v1_requests_fullscreen_types },
    { "exit_fullscreen", "", ziui_river_null_types },
    { "set_clip_box", "2iiii", ziui_river_null_types },
    { "set_content_clip_box", "3iiii", ziui_river_null_types },
    { "set_dimension_bounds", "4ii", ziui_river_null_types },
};
static const struct wl_interface *river_window_v1_events_parent_types[] = { &river_window_v1_interface };
static const struct wl_interface *river_window_v1_events_pointer_move_requested_types[] = { &river_seat_v1_interface };
static const struct wl_interface *river_window_v1_events_pointer_resize_requested_types[] = { &river_seat_v1_interface, NULL };
static const struct wl_interface *river_window_v1_events_fullscreen_requested_types[] = { &river_output_v1_interface };
static const struct wl_interface *river_window_v1_events_touch_move_requested_types[] = { &river_seat_v1_interface, NULL };
static const struct wl_interface *river_window_v1_events_touch_resize_requested_types[] = { &river_seat_v1_interface, NULL, NULL };
static const struct wl_message river_window_v1_events[] = {
    { "closed", "", ziui_river_null_types },
    { "dimensions_hint", "iiii", ziui_river_null_types },
    { "dimensions", "ii", ziui_river_null_types },
    { "app_id", "?s", ziui_river_null_types },
    { "title", "?s", ziui_river_null_types },
    { "parent", "?o", river_window_v1_events_parent_types },
    { "decoration_hint", "u", ziui_river_null_types },
    { "pointer_move_requested", "o", river_window_v1_events_pointer_move_requested_types },
    { "pointer_resize_requested", "ou", river_window_v1_events_pointer_resize_requested_types },
    { "show_window_menu_requested", "ii", ziui_river_null_types },
    { "maximize_requested", "", ziui_river_null_types },
    { "unmaximize_requested", "", ziui_river_null_types },
    { "fullscreen_requested", "?o", river_window_v1_events_fullscreen_requested_types },
    { "exit_fullscreen_requested", "", ziui_river_null_types },
    { "minimize_requested", "", ziui_river_null_types },
    { "unreliable_pid", "2i", ziui_river_null_types },
    { "presentation_hint", "4u", ziui_river_null_types },
    { "identifier", "4s", ziui_river_null_types },
    { "capture_sessions", "5u", ziui_river_null_types },
    { "touch_move_requested", "6oi", river_window_v1_events_touch_move_requested_types },
    { "touch_resize_requested", "6oiu", river_window_v1_events_touch_resize_requested_types },
};
const struct wl_interface river_window_v1_interface = {
    "river_window_v1", 7,
    24, river_window_v1_requests,
    21, river_window_v1_events,
};

static const struct wl_message river_decoration_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "set_offset", "ii", ziui_river_null_types },
    { "sync_next_commit", "", ziui_river_null_types },
};
const struct wl_interface river_decoration_v1_interface = {
    "river_decoration_v1", 7,
    3, river_decoration_v1_requests,
    0, NULL,
};

static const struct wl_interface *river_shell_surface_v1_requests_get_node_types[] = { &river_node_v1_interface };
static const struct wl_message river_shell_surface_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "get_node", "n", river_shell_surface_v1_requests_get_node_types },
    { "sync_next_commit", "", ziui_river_null_types },
};
const struct wl_interface river_shell_surface_v1_interface = {
    "river_shell_surface_v1", 7,
    3, river_shell_surface_v1_requests,
    0, NULL,
};

static const struct wl_interface *river_node_v1_requests_place_above_types[] = { &river_node_v1_interface };
static const struct wl_interface *river_node_v1_requests_place_below_types[] = { &river_node_v1_interface };
static const struct wl_message river_node_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "set_position", "ii", ziui_river_null_types },
    { "place_top", "", ziui_river_null_types },
    { "place_bottom", "", ziui_river_null_types },
    { "place_above", "o", river_node_v1_requests_place_above_types },
    { "place_below", "o", river_node_v1_requests_place_below_types },
};
const struct wl_interface river_node_v1_interface = {
    "river_node_v1", 7,
    6, river_node_v1_requests,
    0, NULL,
};

static const struct wl_message river_output_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "set_presentation_mode", "4u", ziui_river_null_types },
};
static const struct wl_message river_output_v1_events[] = {
    { "removed", "", ziui_river_null_types },
    { "wl_output", "u", ziui_river_null_types },
    { "position", "ii", ziui_river_null_types },
    { "dimensions", "ii", ziui_river_null_types },
    { "capture_sessions", "5u", ziui_river_null_types },
};
const struct wl_interface river_output_v1_interface = {
    "river_output_v1", 7,
    2, river_output_v1_requests,
    5, river_output_v1_events,
};

static const struct wl_interface *river_seat_v1_requests_focus_window_types[] = { &river_window_v1_interface };
static const struct wl_interface *river_seat_v1_requests_focus_shell_surface_types[] = { &river_shell_surface_v1_interface };
static const struct wl_interface *river_seat_v1_requests_get_pointer_binding_types[] = { &river_pointer_binding_v1_interface, NULL, NULL };
static const struct wl_message river_seat_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "focus_window", "o", river_seat_v1_requests_focus_window_types },
    { "focus_shell_surface", "o", river_seat_v1_requests_focus_shell_surface_types },
    { "clear_focus", "", ziui_river_null_types },
    { "op_start_pointer", "", ziui_river_null_types },
    { "op_end", "", ziui_river_null_types },
    { "get_pointer_binding", "nuu", river_seat_v1_requests_get_pointer_binding_types },
    { "set_xcursor_theme", "2su", ziui_river_null_types },
    { "pointer_warp", "3ii", ziui_river_null_types },
    { "op_start_touch", "6i", ziui_river_null_types },
    { "op_end_touch", "6i", ziui_river_null_types },
    { "notify_next_keyboard_input", "7", ziui_river_null_types },
};
static const struct wl_interface *river_seat_v1_events_pointer_enter_types[] = { &river_window_v1_interface };
static const struct wl_interface *river_seat_v1_events_window_interaction_types[] = { &river_window_v1_interface };
static const struct wl_interface *river_seat_v1_events_shell_surface_interaction_types[] = { &river_shell_surface_v1_interface };
static const struct wl_message river_seat_v1_events[] = {
    { "removed", "", ziui_river_null_types },
    { "wl_seat", "u", ziui_river_null_types },
    { "pointer_enter", "o", river_seat_v1_events_pointer_enter_types },
    { "pointer_leave", "", ziui_river_null_types },
    { "window_interaction", "o", river_seat_v1_events_window_interaction_types },
    { "shell_surface_interaction", "o", river_seat_v1_events_shell_surface_interaction_types },
    { "op_delta", "ii", ziui_river_null_types },
    { "op_release", "", ziui_river_null_types },
    { "pointer_position", "2ii", ziui_river_null_types },
    { "op_delta_touch", "6iii", ziui_river_null_types },
    { "op_release_touch", "6i", ziui_river_null_types },
    { "op_cancel_touch", "6i", ziui_river_null_types },
    { "keyboard_input", "7", ziui_river_null_types },
};
const struct wl_interface river_seat_v1_interface = {
    "river_seat_v1", 7,
    12, river_seat_v1_requests,
    13, river_seat_v1_events,
};

static const struct wl_message river_pointer_binding_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "enable", "", ziui_river_null_types },
    { "disable", "", ziui_river_null_types },
};
static const struct wl_message river_pointer_binding_v1_events[] = {
    { "pressed", "", ziui_river_null_types },
    { "released", "", ziui_river_null_types },
};
const struct wl_interface river_pointer_binding_v1_interface = {
    "river_pointer_binding_v1", 7,
    3, river_pointer_binding_v1_requests,
    2, river_pointer_binding_v1_events,
};

static const struct wl_interface *river_xkb_bindings_v1_requests_get_xkb_binding_types[] = { &river_seat_v1_interface, &river_xkb_binding_v1_interface, NULL, NULL };
static const struct wl_interface *river_xkb_bindings_v1_requests_get_seat_types[] = { &river_xkb_bindings_seat_v1_interface, &river_seat_v1_interface };
static const struct wl_message river_xkb_bindings_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "get_xkb_binding", "onuu", river_xkb_bindings_v1_requests_get_xkb_binding_types },
    { "get_seat", "2no", river_xkb_bindings_v1_requests_get_seat_types },
};
const struct wl_interface river_xkb_bindings_v1_interface = {
    "river_xkb_bindings_v1", 3,
    3, river_xkb_bindings_v1_requests,
    0, NULL,
};

static const struct wl_message river_xkb_binding_v1_requests[] = {
    { "destroy", "", ziui_river_null_types },
    { "set_layout_override", "u", ziui_river_null_types },
    { "enable", "", ziui_river_null_types },
    { "disable", "", ziui_river_null_types },
};
static const struct wl_message river_xkb_binding_v1_events[] = {
    { "pressed", "", ziui_river_null_types },
    { "released", "", ziui_river_null_types },
    { "stop_repeat", "2", ziui_river_null_types },
};
const struct wl_interface river_xkb_binding_v1_interface = {
    "river_xkb_binding_v1", 3,
    4, river_xkb_binding_v1_requests,
    3, river_xkb_binding_v1_events,
};

static const struct wl_message river_xkb_bindings_seat_v1_requests[] = {
    { "destroy", "2", ziui_river_null_types },
    { "ensure_next_key_eaten", "2", ziui_river_null_types },
    { "cancel_ensure_next_key_eaten", "2", ziui_river_null_types },
    { "modifiers_watch", "3u", ziui_river_null_types },
};
static const struct wl_message river_xkb_bindings_seat_v1_events[] = {
    { "ate_unbound_key", "2", ziui_river_null_types },
    { "modifiers_update", "3uu", ziui_river_null_types },
};
const struct wl_interface river_xkb_bindings_seat_v1_interface = {
    "river_xkb_bindings_seat_v1", 3,
    4, river_xkb_bindings_seat_v1_requests,
    2, river_xkb_bindings_seat_v1_events,
};
