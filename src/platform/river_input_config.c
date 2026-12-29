/*
 * ziui River input device configuration backend:
 * - river-libinput-config-v1: touchpad tap-to-click, natural scroll, pointer accel speed/profile, DWT
 * - river-input-management-v1: keyboard repeat rate & delay
 *
 * Binds on the main Wayland display so newly hot-plugged mice, touchpads, and keyboards
 * automatically receive the active desktop.conf input settings without blocking.
 */
#define _POSIX_C_SOURCE 200809L

#include <wayland-client.h>
#include "river_input_mgr_protocol.h"
#include "river_libinput_protocol.h"

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#define ZIUI_INPUT_MAX_DEVS 64

typedef struct {
    bool tap_to_click;
    bool natural_scroll;
    bool disable_while_typing;
    bool accel_flat;      /* false = adaptive, true = flat */
    float pointer_accel;  /* -1.0 .. 1.0 */
    int32_t kb_repeat_rate;  /* chars/sec, e.g. 35 */
    int32_t kb_repeat_delay; /* ms, e.g. 300 */
} ZiuiInputConfig;

typedef struct {
    bool in_use;
    struct river_input_device_v1 *proxy;
    uint32_t dev_type;
} InputDevSlot;

typedef struct {
    bool in_use;
    struct river_libinput_device_v1 *proxy;
} LibinputDevSlot;

static struct {
    bool initialized;
    bool has_cfg;
    ZiuiInputConfig cfg;
    struct wl_display *display;
    struct wl_registry *registry;
    struct river_input_manager_v1 *input_mgr;
    struct river_libinput_config_v1 *libinput_cfg;
    InputDevSlot input_devs[ZIUI_INPUT_MAX_DEVS];
    LibinputDevSlot libinput_devs[ZIUI_INPUT_MAX_DEVS];
} g_in = {0};

static void on_result_done(void *d, struct river_libinput_result_v1 *res) {
    (void)d;
    if (res) river_libinput_result_v1_destroy(res);
}

static const struct river_libinput_result_v1_listener k_result_listener = {
    .success = on_result_done,
    .unsupported = on_result_done,
    .invalid = on_result_done,
};

static void watch_result(struct river_libinput_result_v1 *res) {
    if (res) {
        river_libinput_result_v1_add_listener(res, &k_result_listener, NULL);
    }
}

static void apply_to_libinput_dev(struct river_libinput_device_v1 *dev) {
    if (!dev || !g_in.has_cfg) return;

    watch_result(river_libinput_device_v1_set_tap(
        dev,
        g_in.cfg.tap_to_click
            ? RIVER_LIBINPUT_DEVICE_V1_TAP_STATE_ENABLED
            : RIVER_LIBINPUT_DEVICE_V1_TAP_STATE_DISABLED));

    watch_result(river_libinput_device_v1_set_natural_scroll(
        dev,
        g_in.cfg.natural_scroll
            ? RIVER_LIBINPUT_DEVICE_V1_NATURAL_SCROLL_STATE_ENABLED
            : RIVER_LIBINPUT_DEVICE_V1_NATURAL_SCROLL_STATE_DISABLED));

    watch_result(river_libinput_device_v1_set_dwt(
        dev,
        g_in.cfg.disable_while_typing
            ? RIVER_LIBINPUT_DEVICE_V1_DWT_STATE_ENABLED
            : RIVER_LIBINPUT_DEVICE_V1_DWT_STATE_DISABLED));

    watch_result(river_libinput_device_v1_set_accel_profile(
        dev,
        g_in.cfg.accel_flat
            ? RIVER_LIBINPUT_DEVICE_V1_ACCEL_PROFILE_FLAT
            : RIVER_LIBINPUT_DEVICE_V1_ACCEL_PROFILE_ADAPTIVE));

    double spd = (double)g_in.cfg.pointer_accel;
    if (spd < -1.0) spd = -1.0;
    if (spd > 1.0) spd = 1.0;
    struct wl_array arr;
    arr.size = sizeof(spd);
    arr.alloc = sizeof(spd);
    arr.data = &spd;
    watch_result(river_libinput_device_v1_set_accel_speed(dev, &arr));
}

static void apply_to_input_dev(InputDevSlot *slot) {
    if (!slot || !slot->in_use || !slot->proxy || !g_in.has_cfg) return;
    if (slot->dev_type == RIVER_INPUT_DEVICE_V1_TYPE_KEYBOARD) {
        int32_t rate = g_in.cfg.kb_repeat_rate;
        int32_t delay = g_in.cfg.kb_repeat_delay;
        if (rate < 1) rate = 1;
        if (rate > 120) rate = 120;
        if (delay < 100) delay = 100;
        if (delay > 1500) delay = 1500;
        river_input_device_v1_set_repeat_info(slot->proxy, rate, delay);
    }
}

static void on_input_dev_removed(void *data, struct river_input_device_v1 *dev) {
    InputDevSlot *slot = (InputDevSlot *)data;
    if (dev) river_input_device_v1_destroy(dev);
    if (slot) memset(slot, 0, sizeof(*slot));
}

static void on_input_dev_type(void *data, struct river_input_device_v1 *dev, uint32_t type) {
    (void)dev;
    InputDevSlot *slot = (InputDevSlot *)data;
    if (!slot) return;
    slot->dev_type = type;
    if (type == RIVER_INPUT_DEVICE_V1_TYPE_KEYBOARD) {
        apply_to_input_dev(slot);
    }
}

static void on_input_dev_name(void *d, struct river_input_device_v1 *dev, const char *name) {
    (void)d; (void)dev; (void)name;
}

static void on_input_dev_done(void *d, struct river_input_device_v1 *dev) {
    (void)d; (void)dev;
}

static const struct river_input_device_v1_listener k_input_dev_listener = {
    .removed = on_input_dev_removed,
    .type = on_input_dev_type,
    .name = on_input_dev_name,
    .done = on_input_dev_done,
};

static void on_input_mgr_finished(void *d, struct river_input_manager_v1 *mgr) {
    (void)d;
    if (mgr && mgr == g_in.input_mgr) {
        river_input_manager_v1_destroy(g_in.input_mgr);
        g_in.input_mgr = NULL;
    }
}

static void on_input_mgr_device(void *d, struct river_input_manager_v1 *mgr, struct river_input_device_v1 *dev) {
    (void)d; (void)mgr;
    for (int i = 0; i < ZIUI_INPUT_MAX_DEVS; ++i) {
        if (!g_in.input_devs[i].in_use) {
            g_in.input_devs[i].in_use = true;
            g_in.input_devs[i].proxy = dev;
            g_in.input_devs[i].dev_type = 0xFFFFFFFFu;
            river_input_device_v1_add_listener(dev, &k_input_dev_listener, &g_in.input_devs[i]);
            return;
        }
    }
    river_input_device_v1_destroy(dev);
}

static const struct river_input_manager_v1_listener k_input_mgr_listener = {
    .finished = on_input_mgr_finished,
    .input_device = on_input_mgr_device,
};

static void on_libinput_cfg_finished(void *d, struct river_libinput_config_v1 *cfg) {
    (void)d;
    if (cfg && cfg == g_in.libinput_cfg) {
        river_libinput_config_v1_destroy(g_in.libinput_cfg);
        g_in.libinput_cfg = NULL;
    }
}

static void on_libinput_dev_removed(void *data, struct river_libinput_device_v1 *dev) {
    LibinputDevSlot *slot = (LibinputDevSlot *)data;
    if (dev) river_libinput_device_v1_destroy(dev);
    if (slot) memset(slot, 0, sizeof(*slot));
}
static void on_libinput_noop_void(void *d, struct river_libinput_device_v1 *dev) { (void)d; (void)dev; }
static void on_libinput_noop_u32(void *d, struct river_libinput_device_v1 *dev, uint32_t v) { (void)d; (void)dev; (void)v; }
static void on_libinput_noop_i32(void *d, struct river_libinput_device_v1 *dev, int32_t v) { (void)d; (void)dev; (void)v; }
static void on_libinput_noop_arr(void *d, struct river_libinput_device_v1 *dev, struct wl_array *a) { (void)d; (void)dev; (void)a; }
static void on_libinput_noop_idev(void *d, struct river_libinput_device_v1 *dev, struct river_input_device_v1 *i) { (void)d; (void)dev; (void)i; }

static const struct river_libinput_device_v1_listener k_libinput_dev_listener = {
    .removed = on_libinput_dev_removed,
    .input_device = on_libinput_noop_idev,
    .send_events_support = on_libinput_noop_u32,
    .send_events_default = on_libinput_noop_u32,
    .send_events_current = on_libinput_noop_u32,
    .tap_support = on_libinput_noop_i32,
    .tap_default = on_libinput_noop_u32,
    .tap_current = on_libinput_noop_u32,
    .tap_button_map_default = on_libinput_noop_u32,
    .tap_button_map_current = on_libinput_noop_u32,
    .drag_default = on_libinput_noop_u32,
    .drag_current = on_libinput_noop_u32,
    .drag_lock_default = on_libinput_noop_u32,
    .drag_lock_current = on_libinput_noop_u32,
    .three_finger_drag_support = on_libinput_noop_i32,
    .three_finger_drag_default = on_libinput_noop_u32,
    .three_finger_drag_current = on_libinput_noop_u32,
    .calibration_matrix_support = on_libinput_noop_i32,
    .calibration_matrix_default = on_libinput_noop_arr,
    .calibration_matrix_current = on_libinput_noop_arr,
    .accel_profiles_support = on_libinput_noop_u32,
    .accel_profile_default = on_libinput_noop_u32,
    .accel_profile_current = on_libinput_noop_u32,
    .accel_speed_default = on_libinput_noop_arr,
    .accel_speed_current = on_libinput_noop_arr,
    .natural_scroll_support = on_libinput_noop_i32,
    .natural_scroll_default = on_libinput_noop_u32,
    .natural_scroll_current = on_libinput_noop_u32,
    .left_handed_support = on_libinput_noop_i32,
    .left_handed_default = on_libinput_noop_u32,
    .left_handed_current = on_libinput_noop_u32,
    .click_method_support = on_libinput_noop_u32,
    .click_method_default = on_libinput_noop_u32,
    .click_method_current = on_libinput_noop_u32,
    .clickfinger_button_map_default = on_libinput_noop_u32,
    .clickfinger_button_map_current = on_libinput_noop_u32,
    .middle_emulation_support = on_libinput_noop_i32,
    .middle_emulation_default = on_libinput_noop_u32,
    .middle_emulation_current = on_libinput_noop_u32,
    .scroll_method_support = on_libinput_noop_u32,
    .scroll_method_default = on_libinput_noop_u32,
    .scroll_method_current = on_libinput_noop_u32,
    .scroll_button_default = on_libinput_noop_u32,
    .scroll_button_current = on_libinput_noop_u32,
    .scroll_button_lock_default = on_libinput_noop_u32,
    .scroll_button_lock_current = on_libinput_noop_u32,
    .dwt_support = on_libinput_noop_i32,
    .dwt_default = on_libinput_noop_u32,
    .dwt_current = on_libinput_noop_u32,
    .dwtp_support = on_libinput_noop_i32,
    .dwtp_default = on_libinput_noop_u32,
    .dwtp_current = on_libinput_noop_u32,
    .rotation_support = on_libinput_noop_i32,
    .rotation_default = on_libinput_noop_u32,
    .rotation_current = on_libinput_noop_u32,
    .done = on_libinput_noop_void,
};

static void on_libinput_cfg_device(void *d, struct river_libinput_config_v1 *cfg, struct river_libinput_device_v1 *dev) {
    (void)d; (void)cfg;
    for (int i = 0; i < ZIUI_INPUT_MAX_DEVS; ++i) {
        if (!g_in.libinput_devs[i].in_use) {
            g_in.libinput_devs[i].in_use = true;
            g_in.libinput_devs[i].proxy = dev;
            river_libinput_device_v1_add_listener(dev, &k_libinput_dev_listener, &g_in.libinput_devs[i]);
            apply_to_libinput_dev(dev);
            return;
        }
    }
    river_libinput_device_v1_destroy(dev);
}

static const struct river_libinput_config_v1_listener k_libinput_cfg_listener = {
    .finished = on_libinput_cfg_finished,
    .libinput_device = on_libinput_cfg_device,
};

static void on_reg_global(void *d, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t ver) {
    (void)d;
    if (strcmp(iface, river_input_manager_v1_interface.name) == 0 && !g_in.input_mgr) {
        uint32_t bind_v = ver < 2 ? ver : 2;
        g_in.input_mgr = wl_registry_bind(reg, name, &river_input_manager_v1_interface, bind_v);
        if (g_in.input_mgr) {
            river_input_manager_v1_add_listener(g_in.input_mgr, &k_input_mgr_listener, NULL);
        }
    } else if (strcmp(iface, river_libinput_config_v1_interface.name) == 0 && !g_in.libinput_cfg) {
        uint32_t bind_v = ver < 1 ? ver : 1;
        g_in.libinput_cfg = wl_registry_bind(reg, name, &river_libinput_config_v1_interface, bind_v);
        if (g_in.libinput_cfg) {
            river_libinput_config_v1_add_listener(g_in.libinput_cfg, &k_libinput_cfg_listener, NULL);
        }
    }
}

static void on_reg_remove(void *d, struct wl_registry *reg, uint32_t name) {
    (void)d; (void)reg; (void)name;
}

static const struct wl_registry_listener k_reg_listener = {
    .global = on_reg_global,
    .global_remove = on_reg_remove,
};

bool ziui_river_input_init(void *wl_display_ptr) {
    if (!wl_display_ptr) return false;
    if (g_in.initialized) return (g_in.input_mgr != NULL || g_in.libinput_cfg != NULL);

    memset(&g_in, 0, sizeof(g_in));
    g_in.display = (struct wl_display *)wl_display_ptr;
    g_in.registry = wl_display_get_registry(g_in.display);
    if (!g_in.registry) return false;
    wl_registry_add_listener(g_in.registry, &k_reg_listener, NULL);
    wl_display_roundtrip(g_in.display);
    g_in.initialized = true;
    return (g_in.input_mgr != NULL || g_in.libinput_cfg != NULL);
}

void ziui_river_input_apply(const ZiuiInputConfig *cfg) {
    if (!cfg || !g_in.initialized) return;
    g_in.cfg = *cfg;
    g_in.has_cfg = true;
    for (int i = 0; i < ZIUI_INPUT_MAX_DEVS; ++i) {
        if (g_in.libinput_devs[i].in_use) {
            apply_to_libinput_dev(g_in.libinput_devs[i].proxy);
        }
        if (g_in.input_devs[i].in_use) {
            apply_to_input_dev(&g_in.input_devs[i]);
        }
    }
    if (g_in.display) wl_display_flush(g_in.display);
}

void ziui_river_input_shutdown(void) {
    if (!g_in.initialized) return;
    for (int i = 0; i < ZIUI_INPUT_MAX_DEVS; ++i) {
        if (g_in.libinput_devs[i].in_use && g_in.libinput_devs[i].proxy) {
            river_libinput_device_v1_destroy(g_in.libinput_devs[i].proxy);
        }
        if (g_in.input_devs[i].in_use && g_in.input_devs[i].proxy) {
            river_input_device_v1_destroy(g_in.input_devs[i].proxy);
        }
    }
    if (g_in.libinput_cfg) river_libinput_config_v1_destroy(g_in.libinput_cfg);
    if (g_in.input_mgr) river_input_manager_v1_destroy(g_in.input_mgr);
    if (g_in.registry) wl_registry_destroy(g_in.registry);
    memset(&g_in, 0, sizeof(g_in));
}
