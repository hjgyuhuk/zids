/*
 * Native zwlr_output_manager_v1 client for querying and applying display scale
 * on wlroots/River compositors without external CLI tools (wlr-randr).
 */
#include <wayland-client.h>
#include "wlr_output_protocols.h"

#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ZIUI_WLR_MAX_HEADS 16
#define ZIUI_WLR_MAX_MODES 64
#define ZIUI_WLR_MAX_RULES 8

typedef struct {
    char name[64];
    int32_t enabled;
    int32_t width;
    int32_t height;
    int32_t refresh_mhz;
    int32_t x;
    int32_t y;
    float scale;
} ZiuiWlrOutputInfo;

typedef struct {
    char name[64];
    int32_t enabled;
    int32_t x;
    int32_t y;
    float scale;
} ZiuiWlrOutputRule;

typedef struct {
    struct zwlr_output_mode_v1 *proxy;
    int32_t w;
    int32_t h;
    int32_t refresh_mhz;
    bool preferred;
} ZiuiWlrModeInfo;

struct ZiuiWlrCtx;

typedef struct {
    struct ZiuiWlrCtx *ctx;
    struct zwlr_output_head_v1 *proxy;
    char name[64];
    bool enabled;
    struct zwlr_output_mode_v1 *current_mode;
    bool has_pos;
    int32_t x, y;
    bool has_transform;
    int32_t transform;
    float scale;
    ZiuiWlrModeInfo modes[ZIUI_WLR_MAX_MODES];
    size_t mode_count;
} ZiuiWlrHead;

typedef struct ZiuiWlrCtx {
    struct wl_display *display;
    struct wl_registry *registry;
    struct zwlr_output_manager_v1 *manager;
    uint32_t manager_version;
    uint32_t serial;
    bool done;
    bool finished;

    ZiuiWlrHead heads[ZIUI_WLR_MAX_HEADS];
    size_t head_count;

    int cfg_result; /* 0 = pending, 1 = succeeded, -1 = failed, -2 = cancelled */
} ZiuiWlrCtx;

/* ---- zwlr_output_mode_v1 listener ---- */
static void on_mode_size(void *data, struct zwlr_output_mode_v1 *mode, int32_t w, int32_t h) {
    (void)mode;
    ZiuiWlrModeInfo *mi = (ZiuiWlrModeInfo *)data;
    if (mi) {
        mi->w = w;
        mi->h = h;
    }
}
static void on_mode_refresh(void *data, struct zwlr_output_mode_v1 *mode, int32_t refresh) {
    (void)mode;
    ZiuiWlrModeInfo *mi = (ZiuiWlrModeInfo *)data;
    if (mi) mi->refresh_mhz = refresh;
}
static void on_mode_preferred(void *data, struct zwlr_output_mode_v1 *mode) {
    (void)mode;
    ZiuiWlrModeInfo *mi = (ZiuiWlrModeInfo *)data;
    if (mi) mi->preferred = true;
}
static void on_mode_finished(void *data, struct zwlr_output_mode_v1 *mode) {
    (void)data; (void)mode;
}
static const struct zwlr_output_mode_v1_listener k_mode_listener = {
    .size = on_mode_size,
    .refresh = on_mode_refresh,
    .preferred = on_mode_preferred,
    .finished = on_mode_finished,
};

/* ---- zwlr_output_head_v1 listener ---- */
static void on_head_name(void *data, struct zwlr_output_head_v1 *head, const char *name) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (!h || !name) return;
    snprintf(h->name, sizeof(h->name), "%s", name);
}
static void on_head_description(void *data, struct zwlr_output_head_v1 *head, const char *desc) {
    (void)data; (void)head; (void)desc;
}
static void on_head_physical_size(void *data, struct zwlr_output_head_v1 *head, int32_t w, int32_t h) {
    (void)data; (void)head; (void)w; (void)h;
}
static void on_head_mode(void *data, struct zwlr_output_head_v1 *head, struct zwlr_output_mode_v1 *mode) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (h && h->mode_count < ZIUI_WLR_MAX_MODES) {
        ZiuiWlrModeInfo *mi = &h->modes[h->mode_count++];
        memset(mi, 0, sizeof(*mi));
        mi->proxy = mode;
        zwlr_output_mode_v1_add_listener(mode, &k_mode_listener, mi);
    } else if (h && h->ctx && h->ctx->manager_version >= 3) {
        zwlr_output_mode_v1_release(mode);
    } else {
        zwlr_output_mode_v1_destroy(mode);
    }
}
static void on_head_enabled(void *data, struct zwlr_output_head_v1 *head, int32_t enabled) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (h) h->enabled = (enabled != 0);
}
static void on_head_current_mode(void *data, struct zwlr_output_head_v1 *head, struct zwlr_output_mode_v1 *mode) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (h) h->current_mode = mode;
}
static void on_head_position(void *data, struct zwlr_output_head_v1 *head, int32_t x, int32_t y) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (h) {
        h->has_pos = true;
        h->x = x;
        h->y = y;
    }
}
static void on_head_transform(void *data, struct zwlr_output_head_v1 *head, int32_t transform) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (h) {
        h->has_transform = true;
        h->transform = transform;
    }
}
static void on_head_scale(void *data, struct zwlr_output_head_v1 *head, wl_fixed_t scale) {
    (void)head;
    ZiuiWlrHead *h = (ZiuiWlrHead *)data;
    if (h) h->scale = (float)wl_fixed_to_double(scale);
}
static void on_head_finished(void *data, struct zwlr_output_head_v1 *head) {
    (void)data; (void)head;
}
static void on_head_make(void *data, struct zwlr_output_head_v1 *head, const char *make) {
    (void)data; (void)head; (void)make;
}
static void on_head_model(void *data, struct zwlr_output_head_v1 *head, const char *model) {
    (void)data; (void)head; (void)model;
}
static void on_head_serial_number(void *data, struct zwlr_output_head_v1 *head, const char *sn) {
    (void)data; (void)head; (void)sn;
}
static void on_head_adaptive_sync(void *data, struct zwlr_output_head_v1 *head, uint32_t state) {
    (void)data; (void)head; (void)state;
}

static const struct zwlr_output_head_v1_listener k_head_listener = {
    .name = on_head_name,
    .description = on_head_description,
    .physical_size = on_head_physical_size,
    .mode = on_head_mode,
    .enabled = on_head_enabled,
    .current_mode = on_head_current_mode,
    .position = on_head_position,
    .transform = on_head_transform,
    .scale = on_head_scale,
    .finished = on_head_finished,
    .make = on_head_make,
    .model = on_head_model,
    .serial_number = on_head_serial_number,
    .adaptive_sync = on_head_adaptive_sync,
};

/* ---- zwlr_output_manager_v1 listener ---- */
static void on_mgr_head(void *data, struct zwlr_output_manager_v1 *mgr, struct zwlr_output_head_v1 *head) {
    (void)mgr;
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (!ctx || ctx->head_count >= ZIUI_WLR_MAX_HEADS) {
        if (ctx && ctx->manager_version >= 3) zwlr_output_head_v1_release(head);
        else zwlr_output_head_v1_destroy(head);
        return;
    }
    ZiuiWlrHead *h = &ctx->heads[ctx->head_count++];
    memset(h, 0, sizeof(*h));
    h->ctx = ctx;
    h->proxy = head;
    h->scale = 1.0f;
    zwlr_output_head_v1_add_listener(head, &k_head_listener, h);
}
static void on_mgr_done(void *data, struct zwlr_output_manager_v1 *mgr, uint32_t serial) {
    (void)mgr;
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (ctx) {
        ctx->serial = serial;
        ctx->done = true;
    }
}
static void on_mgr_finished(void *data, struct zwlr_output_manager_v1 *mgr) {
    (void)mgr;
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (ctx) ctx->finished = true;
}

static const struct zwlr_output_manager_v1_listener k_mgr_listener = {
    .head = on_mgr_head,
    .done = on_mgr_done,
    .finished = on_mgr_finished,
};

/* ---- zwlr_output_configuration_v1 listener ---- */
static void on_cfg_succeeded(void *data, struct zwlr_output_configuration_v1 *cfg) {
    (void)cfg;
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (ctx) ctx->cfg_result = 1;
}
static void on_cfg_failed(void *data, struct zwlr_output_configuration_v1 *cfg) {
    (void)cfg;
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (ctx) ctx->cfg_result = -1;
}
static void on_cfg_cancelled(void *data, struct zwlr_output_configuration_v1 *cfg) {
    (void)cfg;
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (ctx) ctx->cfg_result = -2;
}

static const struct zwlr_output_configuration_v1_listener k_cfg_listener = {
    .succeeded = on_cfg_succeeded,
    .failed = on_cfg_failed,
    .cancelled = on_cfg_cancelled,
};

/* ---- wl_registry listener ---- */
static void on_reg_global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t ver) {
    ZiuiWlrCtx *ctx = (ZiuiWlrCtx *)data;
    if (strcmp(iface, zwlr_output_manager_v1_interface.name) == 0 && !ctx->manager) {
        uint32_t bind_ver = ver < 4 ? ver : 4;
        ctx->manager = (struct zwlr_output_manager_v1 *)wl_registry_bind(reg, name, &zwlr_output_manager_v1_interface, bind_ver);
        ctx->manager_version = bind_ver;
        if (ctx->manager) {
            zwlr_output_manager_v1_add_listener(ctx->manager, &k_mgr_listener, ctx);
        }
    }
}
static void on_reg_global_remove(void *data, struct wl_registry *reg, uint32_t name) {
    (void)data; (void)reg; (void)name;
}
static const struct wl_registry_listener k_reg_listener = {
    .global = on_reg_global,
    .global_remove = on_reg_global_remove,
};

static bool wlr_ctx_connect(ZiuiWlrCtx *ctx) {
    memset(ctx, 0, sizeof(*ctx));
    ctx->display = wl_display_connect(NULL);
    if (!ctx->display) return false;
    ctx->registry = wl_display_get_registry(ctx->display);
    if (!ctx->registry) {
        wl_display_disconnect(ctx->display);
        ctx->display = NULL;
        return false;
    }
    wl_registry_add_listener(ctx->registry, &k_reg_listener, ctx);
    wl_display_roundtrip(ctx->display);
    if (!ctx->manager) return false;
    /* Wait for manager.done with all heads/modes */
    wl_display_roundtrip(ctx->display);
    return ctx->done && !ctx->finished;
}

static void wlr_ctx_destroy(ZiuiWlrCtx *ctx) {
    if (!ctx) return;
    for (size_t i = 0; i < ctx->head_count; ++i) {
        ZiuiWlrHead *h = &ctx->heads[i];
        for (size_t m = 0; m < h->mode_count; ++m) {
            if (h->modes[m].proxy) {
                if (ctx->manager_version >= 3) zwlr_output_mode_v1_release(h->modes[m].proxy);
                else zwlr_output_mode_v1_destroy(h->modes[m].proxy);
            }
        }
        if (h->proxy) {
            if (ctx->manager_version >= 3) zwlr_output_head_v1_release(h->proxy);
            else zwlr_output_head_v1_destroy(h->proxy);
        }
    }
    if (ctx->manager) {
        zwlr_output_manager_v1_stop(ctx->manager);
        zwlr_output_manager_v1_destroy(ctx->manager);
    }
    if (ctx->registry) wl_registry_destroy(ctx->registry);
    if (ctx->display) wl_display_disconnect(ctx->display);
    memset(ctx, 0, sizeof(*ctx));
}

typedef struct {
    ZiuiWlrOutputRule rules[ZIUI_WLR_MAX_RULES];
    int32_t rule_count;
    float fallback_scale; /* >= 1.0 applies to heads without a matching rule */
} ZiuiWlrApplyReq;

static pthread_mutex_t g_wlr_apply_mu = PTHREAD_MUTEX_INITIALIZER;
static ZiuiWlrApplyReq g_wlr_pending_req;
static bool g_wlr_has_pending = false;
static bool g_wlr_worker_running = false;

static struct zwlr_output_mode_v1 *wlr_pick_preferred_mode(const ZiuiWlrHead *h) {
    if (h->current_mode) return h->current_mode;
    for (size_t m = 0; m < h->mode_count; ++m) {
        if (h->modes[m].preferred && h->modes[m].proxy) return h->modes[m].proxy;
    }
    return h->mode_count > 0 ? h->modes[0].proxy : NULL;
}

static bool wlr_apply_outputs_sync(const ZiuiWlrApplyReq *req) {
    for (int attempt = 0; attempt < 2; ++attempt) {
        ZiuiWlrCtx ctx;
        if (!wlr_ctx_connect(&ctx)) {
            wlr_ctx_destroy(&ctx);
            return false;
        }
        if (ctx.head_count == 0) {
            wlr_ctx_destroy(&ctx);
            return false;
        }

        struct zwlr_output_configuration_v1 *cfg = zwlr_output_manager_v1_create_configuration(ctx.manager, ctx.serial);
        if (!cfg) {
            wlr_ctx_destroy(&ctx);
            return false;
        }
        zwlr_output_configuration_v1_add_listener(cfg, &k_cfg_listener, &ctx);

        struct zwlr_output_configuration_head_v1 *cfg_heads[ZIUI_WLR_MAX_HEADS] = {0};
        size_t cfg_head_count = 0;

        /* Safety guard: ensure at least one head remains enabled so we never black out all monitors */
        size_t will_enable = 0;
        for (size_t i = 0; i < ctx.head_count; ++i) {
            const ZiuiWlrHead *h = &ctx.heads[i];
            bool en = h->enabled;
            for (int32_t r = 0; r < req->rule_count; ++r) {
                if (req->rules[r].name[0] && strcmp(req->rules[r].name, h->name) == 0) {
                    en = (req->rules[r].enabled != 0);
                    break;
                }
            }
            if (en) will_enable++;
        }

        for (size_t i = 0; i < ctx.head_count; ++i) {
            ZiuiWlrHead *h = &ctx.heads[i];
            if (!h->proxy) continue;

            const ZiuiWlrOutputRule *matched = NULL;
            for (int32_t r = 0; r < req->rule_count; ++r) {
                if (req->rules[r].name[0] && strcmp(req->rules[r].name, h->name) == 0) {
                    matched = &req->rules[r];
                    break;
                }
            }

            bool target_enabled = matched ? (matched->enabled != 0) : h->enabled;
            if (will_enable == 0 && i == 0) target_enabled = true;

            if (target_enabled) {
                struct zwlr_output_configuration_head_v1 *ch = zwlr_output_configuration_v1_enable_head(cfg, h->proxy);
                if (ch) {
                    struct zwlr_output_mode_v1 *mode = wlr_pick_preferred_mode(h);
                    if (mode) zwlr_output_configuration_head_v1_set_mode(ch, mode);
                    if (matched) {
                        zwlr_output_configuration_head_v1_set_position(ch, matched->x, matched->y);
                    } else if (h->has_pos) {
                        zwlr_output_configuration_head_v1_set_position(ch, h->x, h->y);
                    }
                    if (h->has_transform) zwlr_output_configuration_head_v1_set_transform(ch, h->transform);
                    float sc = h->scale > 0.0f ? h->scale : 1.0f;
                    if (matched && matched->scale >= 1.0f && matched->scale <= 3.0f) {
                        sc = matched->scale;
                    } else if (!matched && req->fallback_scale >= 1.0f && req->fallback_scale <= 3.0f) {
                        sc = req->fallback_scale;
                    }
                    zwlr_output_configuration_head_v1_set_scale(ch, wl_fixed_from_double((double)sc));
                    if (cfg_head_count < ZIUI_WLR_MAX_HEADS) cfg_heads[cfg_head_count++] = ch;
                }
            } else {
                zwlr_output_configuration_v1_disable_head(cfg, h->proxy);
            }
        }

        zwlr_output_configuration_v1_apply(cfg);
        while (ctx.cfg_result == 0) {
            if (wl_display_dispatch(ctx.display) < 0) break;
        }

        int res = ctx.cfg_result;
        for (size_t i = 0; i < cfg_head_count; ++i) {
            zwlr_output_configuration_head_v1_destroy(cfg_heads[i]);
        }
        zwlr_output_configuration_v1_destroy(cfg);
        wlr_ctx_destroy(&ctx);

        if (res == 1) return true;
        if (res != -2) return false; /* retry only if cancelled due to serial race */
    }
    return false;
}

static void *wlr_apply_scale_thread(void *arg) {
    (void)arg;
    for (;;) {
        pthread_mutex_lock(&g_wlr_apply_mu);
        if (!g_wlr_has_pending) {
            g_wlr_worker_running = false;
            pthread_mutex_unlock(&g_wlr_apply_mu);
            break;
        }
        ZiuiWlrApplyReq req = g_wlr_pending_req;
        g_wlr_has_pending = false;
        pthread_mutex_unlock(&g_wlr_apply_mu);

        wlr_apply_outputs_sync(&req);
    }
    return NULL;
}

/* Coalesced atomic async apply via a single detached worker thread:
 * - Never blocks River WM's main thread (prevents manage/render deadlock).
 * - Coalesces rapid preset clicks / slider drags so the latest configuration always wins. */
bool ziui_wlr_apply_outputs(const ZiuiWlrOutputRule *rules, int32_t rule_count, float fallback_scale) {
    if (rule_count < 0) rule_count = 0;
    if (rule_count > ZIUI_WLR_MAX_RULES) rule_count = ZIUI_WLR_MAX_RULES;
    if (rule_count == 0 && (fallback_scale < 1.0f || fallback_scale > 3.0f)) return false;

    pthread_mutex_lock(&g_wlr_apply_mu);
    memset(&g_wlr_pending_req, 0, sizeof(g_wlr_pending_req));
    if (rules && rule_count > 0) {
        memcpy(g_wlr_pending_req.rules, rules, (size_t)rule_count * sizeof(ZiuiWlrOutputRule));
        g_wlr_pending_req.rule_count = rule_count;
    }
    g_wlr_pending_req.fallback_scale = fallback_scale;
    g_wlr_has_pending = true;
    if (g_wlr_worker_running) {
        pthread_mutex_unlock(&g_wlr_apply_mu);
        return true;
    }
    g_wlr_worker_running = true;
    pthread_mutex_unlock(&g_wlr_apply_mu);

    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    int rc = pthread_create(&tid, &attr, wlr_apply_scale_thread, NULL);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        pthread_mutex_lock(&g_wlr_apply_mu);
        g_wlr_worker_running = false;
        g_wlr_has_pending = false;
        pthread_mutex_unlock(&g_wlr_apply_mu);
        return false;
    }
    return true;
}

bool ziui_wlr_apply_output_scale(float scale) {
    return ziui_wlr_apply_outputs(NULL, 0, scale);
}

int32_t ziui_wlr_list_outputs(ZiuiWlrOutputInfo *out_buf, int32_t max_count) {
    if (!out_buf || max_count <= 0) return 0;
    ZiuiWlrCtx ctx;
    if (!wlr_ctx_connect(&ctx)) {
        wlr_ctx_destroy(&ctx);
        return 0;
    }
    int32_t count = 0;
    for (size_t i = 0; i < ctx.head_count && count < max_count; ++i) {
        const ZiuiWlrHead *h = &ctx.heads[i];
        ZiuiWlrOutputInfo *dst = &out_buf[count++];
        memset(dst, 0, sizeof(*dst));
        snprintf(dst->name, sizeof(dst->name), "%s", h->name[0] ? h->name : "Output");
        dst->enabled = h->enabled ? 1 : 0;
        dst->x = h->x;
        dst->y = h->y;
        dst->scale = h->scale > 0.0f ? h->scale : 1.0f;

        /* Resolve active or preferred mode dimensions & refresh rate */
        const ZiuiWlrModeInfo *mi = NULL;
        if (h->current_mode) {
            for (size_t m = 0; m < h->mode_count; ++m) {
                if (h->modes[m].proxy == h->current_mode) { mi = &h->modes[m]; break; }
            }
        }
        if (!mi) {
            for (size_t m = 0; m < h->mode_count; ++m) {
                if (h->modes[m].preferred) { mi = &h->modes[m]; break; }
            }
        }
        if (!mi && h->mode_count > 0) mi = &h->modes[0];
        if (mi) {
            dst->width = mi->w;
            dst->height = mi->h;
            dst->refresh_mhz = mi->refresh_mhz;
        }
    }
    wlr_ctx_destroy(&ctx);
    return count;
}

bool ziui_wlr_query_primary_output(float *out_scale, char *out_name, size_t name_cap) {
    ZiuiWlrCtx ctx;
    if (!wlr_ctx_connect(&ctx)) {
        wlr_ctx_destroy(&ctx);
        return false;
    }
    bool found = false;
    for (size_t i = 0; i < ctx.head_count; ++i) {
        if (ctx.heads[i].enabled) {
            if (out_scale) *out_scale = ctx.heads[i].scale > 0.0f ? ctx.heads[i].scale : 1.0f;
            if (out_name && name_cap > 0) {
                snprintf(out_name, name_cap, "%s", ctx.heads[i].name[0] ? ctx.heads[i].name : "Output");
            }
            found = true;
            break;
        }
    }
    wlr_ctx_destroy(&ctx);
    return found;
}
