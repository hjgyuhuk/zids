/*
 * ziui StatusNotifierItem (SNI) System Tray via libsystemd sd-bus.
 * Automatically acts as org.kde.StatusNotifierWatcher in standalone River sessions,
 * or falls back to StatusNotifierHost when nested inside an existing desktop session.
 * Integrates sd_bus_get_fd() directly into the single main poll() loop (0% idle CPU).
 */
#define _POSIX_C_SOURCE 200809L

#include <systemd/sd-bus.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define SNI_MAX_ITEMS 16
#define SNI_MAX_MENU_ITEMS 32
#define SNI_STR_MAX 96
#define NOTIF_QUEUE_CAP 16

typedef struct {
    uint8_t kind;      /* 1 = notify, 2 = close */
    uint8_t urgency;   /* 0 = low, 1 = normal, 2 = critical */
    uint16_t pad;
    uint32_t id;
    int32_t expire_ms;
    uint32_t app_len;
    uint32_t summary_len;
    uint32_t body_len;
    char app[64];
    char summary[96];
    char body[192];
} ZiuiNotifEvent;

typedef struct {
    bool in_use;
    uint32_t gen;
    char service[SNI_STR_MAX];
    char owner[SNI_STR_MAX];
    char object_path[SNI_STR_MAX];
    char menu_path[SNI_STR_MAX];
    char id[SNI_STR_MAX];
    char title[SNI_STR_MAX];
    char icon_name[SNI_STR_MAX];
    uint32_t icon_gen;
    int32_t icon_w;
    int32_t icon_h;
    uint8_t *icon_rgba;
} SniItem;

typedef struct {
    int32_t id;
    bool enabled;
    bool is_separator;
    bool checked;
    uint32_t label_len;
    char label[SNI_STR_MAX];
} ZiuiTrayMenuItem;

typedef struct {
    uint32_t title_len;
    char title[SNI_STR_MAX];
    uint32_t id_len;
    char id[SNI_STR_MAX];
} ZiuiTrayItemView;

static struct {
    bool initialized;
    bool is_watcher;
    bool dirty;
    uint32_t next_gen;
    int32_t menu_slot_idx;
    uint32_t menu_gen;
    uint32_t menu_req_gen;
    int32_t menu_req_slot_idx;
    uint32_t menu_req_item_gen;
    sd_bus_slot *menu_req_slot;
    bool menu_ready;
    bool menu_fallback_context;
    int32_t menu_ready_tray_idx;
    int32_t menu_ready_count;
    ZiuiTrayMenuItem menu_ready_items[SNI_MAX_MENU_ITEMS];
    sd_bus *bus;
    sd_bus_slot *vtable_slot;
    sd_bus_slot *notif_vtable_slot;
    sd_bus_slot *name_slot;
    sd_bus_slot *reg_slot;
    sd_bus_slot *unreg_slot;
    sd_bus_slot *new_icon_slot;
    SniItem items[SNI_MAX_ITEMS];
    uint32_t notif_next_id;
    ZiuiNotifEvent notif_q[NOTIF_QUEUE_CAP];
    uint32_t notif_q_head;
    uint32_t notif_q_count;
} g_sni;

static void copy_str(char *dst, size_t cap, const char *src) {
    if (!src || cap == 0) {
        if (cap > 0) dst[0] = '\0';
        return;
    }
    size_t len = strlen(src);
    size_t n = len < cap ? len : (cap - 1);
    if (n < len) {
        /* Back up to UTF-8 codepoint boundary so truncated multibyte sequences never remain */
        while (n > 0 && (((uint8_t)src[n]) & 0xC0) == 0x80) {
            n--;
        }
    }
    memcpy(dst, src, n);
    dst[n] = '\0';
}

typedef struct {
    int32_t slot_idx;
    uint32_t gen;
    uint8_t field; /* 0 = Title, 1 = Id, 2 = Menu (object path), 3 = IconPixmap */
} SniPropReq;

static void free_item_icon(SniItem *it) {
    if (!it) return;
    if (it->icon_rgba) {
        free(it->icon_rgba);
        it->icon_rgba = NULL;
    }
    it->icon_w = 0;
    it->icon_h = 0;
}

static void parse_icon_pixmap_variant(sd_bus_message *m, SniItem *it) {
    if (sd_bus_message_enter_container(m, 'v', "a(iiay)") < 0) return;
    if (sd_bus_message_enter_container(m, 'a', "(iiay)") < 0) {
        sd_bus_message_exit_container(m);
        return;
    }

    int32_t best_w = 0;
    int32_t best_h = 0;
    int32_t best_score = 0x7fffffff;
    const uint8_t *best_argb = NULL;
    size_t best_len = 0;

    while (sd_bus_message_enter_container(m, 'r', "iiay") > 0) {
        int32_t w = 0, h = 0;
        const void *arr = NULL;
        size_t len = 0;
        if (sd_bus_message_read(m, "ii", &w, &h) >= 0 &&
            sd_bus_message_read_array(m, 'y', &arr, &len) >= 0)
        {
            if (w > 0 && h > 0 && w <= 128 && h <= 128 &&
                arr != NULL && len == (size_t)w * (size_t)h * 4)
            {
                int32_t score = (w >= 32) ? (w - 32) : (32 - w + 4);
                if (score < best_score) {
                    best_score = score;
                    best_w = w;
                    best_h = h;
                    best_argb = (const uint8_t *)arr;
                    best_len = len;
                }
            }
        }
        sd_bus_message_exit_container(m);
    }

    if (best_argb && best_len > 0) {
        uint8_t *rgba = (uint8_t *)malloc(best_len);
        if (rgba) {
            /* SNI IconPixmap is network byte order ARGB32 -> convert to RGBA8 */
            for (size_t i = 0; i < best_len; i += 4) {
                rgba[i + 0] = best_argb[i + 1];
                rgba[i + 1] = best_argb[i + 2];
                rgba[i + 2] = best_argb[i + 3];
                rgba[i + 3] = best_argb[i + 0];
            }
            bool same = (it->icon_rgba != NULL &&
                         it->icon_w == best_w && it->icon_h == best_h &&
                         memcmp(it->icon_rgba, rgba, best_len) == 0);
            if (same) {
                free(rgba);
            } else {
                free_item_icon(it);
                it->icon_rgba = rgba;
                it->icon_w = best_w;
                it->icon_h = best_h;
                it->icon_gen++;
                g_sni.dirty = true;
            }
        }
    }

    sd_bus_message_exit_container(m); /* array */
    sd_bus_message_exit_container(m); /* variant */
}

static int on_prop_reply(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)err;
    SniPropReq *req = (SniPropReq *)userdata;
    if (!req) return 0;
    int32_t idx = req->slot_idx;
    uint32_t gen = req->gen;
    uint8_t field = req->field;

    if (!g_sni.initialized || idx < 0 || idx >= SNI_MAX_ITEMS) return 0;
    SniItem *it = &g_sni.items[idx];
    if (!it->in_use || it->gen != gen) return 0;
    if (sd_bus_message_is_method_error(m, NULL)) return 0;

    if (field == 3) {
        parse_icon_pixmap_variant(m, it);
        return 0;
    }

    if (field == 2) {
        if (sd_bus_message_enter_container(m, 'v', "o") >= 0) {
            const char *val = NULL;
            if (sd_bus_message_read(m, "o", &val) >= 0 && val && val[0] == '/') {
                copy_str(it->menu_path, sizeof(it->menu_path), val);
            }
            sd_bus_message_exit_container(m);
        }
        return 0;
    }

    if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
        const char *val = NULL;
        if (sd_bus_message_read(m, "s", &val) >= 0 && val && val[0] != '\0') {
            if (field == 0) copy_str(it->title, sizeof(it->title), val);
            else copy_str(it->id, sizeof(it->id), val);
            g_sni.dirty = true;
        }
        sd_bus_message_exit_container(m);
    }
    return 0;
}

static void fetch_item_prop_async(int32_t slot_idx, uint8_t field) {
    if (!g_sni.bus || slot_idx < 0 || slot_idx >= SNI_MAX_ITEMS || field >= 4) return;
    SniItem *it = &g_sni.items[slot_idx];
    if (!it->in_use) return;

    static const char *const prop_names[4] = { "Title", "Id", "Menu", "IconPixmap" };
    SniPropReq *req = (SniPropReq *)malloc(sizeof(SniPropReq));
    if (!req) return;
    req->slot_idx = slot_idx;
    req->gen = it->gen;
    req->field = field;
    sd_bus_slot *slot = NULL;
    int r = sd_bus_call_method_async(
        g_sni.bus, &slot, it->service, it->object_path,
        "org.freedesktop.DBus.Properties", "Get",
        on_prop_reply, req, "ss",
        "org.kde.StatusNotifierItem", prop_names[field]
    );
    if (r < 0) {
        free(req);
    } else if (slot) {
        sd_bus_slot_set_destroy_callback(slot, free);
        sd_bus_slot_set_floating(slot, 1);
    }
}

static void fetch_item_props_async(int32_t slot_idx) {
    for (uint8_t f = 0; f < 4; ++f) {
        fetch_item_prop_async(slot_idx, f);
    }
}

static int on_item_new_icon(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata;
    (void)err;
    if (!g_sni.initialized) return 0;
    const char *sender = sd_bus_message_get_sender(m);
    const char *path = sd_bus_message_get_path(m);
    if (!sender || !path) return 0;
    for (int32_t i = 0; i < SNI_MAX_ITEMS; ++i) {
        SniItem *it = &g_sni.items[i];
        if (!it->in_use) continue;
        bool sender_match = (strcmp(it->service, sender) == 0) ||
                            (it->owner[0] != '\0' && strcmp(it->owner, sender) == 0);
        if (sender_match && strcmp(it->object_path, path) == 0) {
            fetch_item_prop_async(i, 3);
            break;
        }
    }
    return 0;
}

static int32_t add_item_from_spec(const char *sender, const char *service_or_path) {
    if (!service_or_path || service_or_path[0] == '\0') return -1;
    char svc[SNI_STR_MAX] = {0};
    char path[SNI_STR_MAX] = {0};

    if (service_or_path[0] == '/') {
        if (!sender || sender[0] == '\0') return -1;
        copy_str(svc, sizeof(svc), sender);
        copy_str(path, sizeof(path), service_or_path);
    } else {
        const char *slash = strchr(service_or_path, '/');
        if (slash) {
            size_t slen = (size_t)(slash - service_or_path);
            if (slen >= sizeof(svc)) slen = sizeof(svc) - 1;
            memcpy(svc, service_or_path, slen);
            svc[slen] = '\0';
            copy_str(path, sizeof(path), slash);
        } else {
            copy_str(svc, sizeof(svc), service_or_path);
            copy_str(path, sizeof(path), "/StatusNotifierItem");
        }
    }

    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        if (g_sni.items[i].in_use &&
            strcmp(g_sni.items[i].service, svc) == 0 &&
            strcmp(g_sni.items[i].object_path, path) == 0)
        {
            return -1;
        }
    }
    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        if (!g_sni.items[i].in_use) {
            SniItem *it = &g_sni.items[i];
            memset(it, 0, sizeof(*it));
            it->in_use = true;
            it->gen = ++g_sni.next_gen;
            copy_str(it->service, sizeof(it->service), svc);
            if (sender && sender[0] != '\0') {
                copy_str(it->owner, sizeof(it->owner), sender);
            }
            copy_str(it->object_path, sizeof(it->object_path), path);
            g_sni.dirty = true;
            return i;
        }
    }
    return -1;
}

static void remove_items_for_service(const char *svc_or_full) {
    if (!svc_or_full || svc_or_full[0] == '\0') return;
    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        if (!g_sni.items[i].in_use) continue;
        char full[SNI_STR_MAX * 2];
        snprintf(full, sizeof(full), "%s%s", g_sni.items[i].service, g_sni.items[i].object_path);
        if (strcmp(g_sni.items[i].service, svc_or_full) == 0 ||
            strcmp(full, svc_or_full) == 0 ||
            (g_sni.items[i].owner[0] != '\0' && strcmp(g_sni.items[i].owner, svc_or_full) == 0))
        {
            free_item_icon(&g_sni.items[i]);
            memset(&g_sni.items[i], 0, sizeof(g_sni.items[i]));
            g_sni.dirty = true;
            if (g_sni.is_watcher && g_sni.bus) {
                sd_bus_emit_signal(g_sni.bus, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                                   "StatusNotifierItemUnregistered", "s", full);
            }
        }
    }
}

/* ---- Watcher D-Bus vtable ---- */

static int method_register_item(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    const char *service = NULL;
    int r = sd_bus_message_read(m, "s", &service);
    if (r < 0) return r;
    const char *sender = sd_bus_message_get_sender(m);
    int32_t slot_idx = add_item_from_spec(sender, service);

    char full[SNI_STR_MAX * 2];
    if (service && service[0] == '/' && sender) {
        snprintf(full, sizeof(full), "%s%s", sender, service);
    } else if (service && strchr(service, '/')) {
        copy_str(full, sizeof(full), service);
    } else if (service) {
        snprintf(full, sizeof(full), "%s/StatusNotifierItem", service);
    } else {
        full[0] = '\0';
    }

    /* Reply & emit signal BEFORE querying item properties so single-threaded clients never deadlock */
    int reply_r = sd_bus_reply_method_return(m, "");
    sd_bus_emit_signal(g_sni.bus, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                       "StatusNotifierItemRegistered", "s", full);
    if (slot_idx >= 0) fetch_item_props_async(slot_idx);
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
    return reply_r;
}

static int method_register_host(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    const char *service = NULL;
    int r = sd_bus_message_read(m, "s", &service);
    if (r < 0) return r;
    sd_bus_emit_signal(g_sni.bus, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                       "StatusNotifierHostRegistered", "");
    return sd_bus_reply_method_return(m, "");
}

static int prop_registered_items(sd_bus *bus, const char *path, const char *iface,
                                 const char *prop, sd_bus_message *reply, void *userdata, sd_bus_error *err) {
    (void)bus; (void)path; (void)iface; (void)prop; (void)userdata; (void)err;
    int r = sd_bus_message_open_container(reply, 'a', "s");
    if (r < 0) return r;
    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        if (!g_sni.items[i].in_use) continue;
        char full[SNI_STR_MAX * 2];
        snprintf(full, sizeof(full), "%s%s", g_sni.items[i].service, g_sni.items[i].object_path);
        r = sd_bus_message_append(reply, "s", full);
        if (r < 0) return r;
    }
    return sd_bus_message_close_container(reply);
}

static int prop_host_registered(sd_bus *bus, const char *path, const char *iface,
                                const char *prop, sd_bus_message *reply, void *userdata, sd_bus_error *err) {
    (void)bus; (void)path; (void)iface; (void)prop; (void)userdata; (void)err;
    return sd_bus_message_append(reply, "b", 1);
}

static int prop_protocol_version(sd_bus *bus, const char *path, const char *iface,
                                 const char *prop, sd_bus_message *reply, void *userdata, sd_bus_error *err) {
    (void)bus; (void)path; (void)iface; (void)prop; (void)userdata; (void)err;
    return sd_bus_message_append(reply, "i", 0);
}

static const sd_bus_vtable k_watcher_vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("RegisterStatusNotifierItem", "s", "", method_register_item, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("RegisterStatusNotifierHost", "s", "", method_register_host, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_PROPERTY("RegisteredStatusNotifierItems", "as", prop_registered_items, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("IsStatusNotifierHostRegistered", "b", prop_host_registered, 0, SD_BUS_VTABLE_PROPERTY_CONST),
    SD_BUS_PROPERTY("ProtocolVersion", "i", prop_protocol_version, 0, SD_BUS_VTABLE_PROPERTY_CONST),
    SD_BUS_SIGNAL("StatusNotifierItemRegistered", "s", 0),
    SD_BUS_SIGNAL("StatusNotifierItemUnregistered", "s", 0),
    SD_BUS_SIGNAL("StatusNotifierHostRegistered", "", 0),
    SD_BUS_VTABLE_END,
};

/* ---- Signal callbacks ---- */

static int on_name_owner_changed(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    const char *name = NULL, *old_owner = NULL, *new_owner = NULL;
    if (sd_bus_message_read(m, "sss", &name, &old_owner, &new_owner) >= 0) {
        if (new_owner && new_owner[0] == '\0' && name && name[0] != '\0') {
            remove_items_for_service(name);
        }
    }
    return 0;
}

static int on_watcher_item_registered(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    const char *spec = NULL;
    if (sd_bus_message_read(m, "s", &spec) >= 0 && spec) {
        int32_t idx = add_item_from_spec(NULL, spec);
        if (idx >= 0) fetch_item_props_async(idx);
    }
    return 0;
}

static int on_watcher_item_unregistered(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    const char *spec = NULL;
    if (sd_bus_message_read(m, "s", &spec) >= 0 && spec) {
        remove_items_for_service(spec);
    }
    return 0;
}

/* ---- org.freedesktop.Notifications D-Bus server ---- */

static void notif_push_event(const ZiuiNotifEvent *ev) {
    if (g_sni.notif_q_count >= NOTIF_QUEUE_CAP) {
        g_sni.notif_q_head = (g_sni.notif_q_head + 1) % NOTIF_QUEUE_CAP;
        g_sni.notif_q_count--;
    }
    uint32_t tail = (g_sni.notif_q_head + g_sni.notif_q_count) % NOTIF_QUEUE_CAP;
    g_sni.notif_q[tail] = *ev;
    g_sni.notif_q_count++;
    g_sni.dirty = true;
}

static int method_notif_get_capabilities(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    return sd_bus_reply_method_return(m, "as", 1, "body");
}

static int method_notif_get_server_info(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    return sd_bus_reply_method_return(m, "ssss", "ziui-desktop", "ziui", "0.1", "1.2");
}

static int method_notif_notify(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    const char *app_name = NULL;
    uint32_t replaces_id = 0;
    const char *app_icon = NULL;
    const char *summary = NULL;
    const char *body = NULL;

    int r = sd_bus_message_read(m, "susss", &app_name, &replaces_id, &app_icon, &summary, &body);
    if (r < 0) return r;
    (void)app_icon;

    /* Skip actions (as) */
    r = sd_bus_message_skip(m, "as");
    if (r < 0) return r;

    /* Parse hints (a{sv}) for optional urgency byte */
    uint8_t urgency = 1;
    if (sd_bus_message_enter_container(m, 'a', "{sv}") >= 0) {
        while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
            const char *key = NULL;
            if (sd_bus_message_read(m, "s", &key) >= 0 && key && strcmp(key, "urgency") == 0) {
                if (sd_bus_message_enter_container(m, 'v', "y") >= 0) {
                    uint8_t u = 1;
                    if (sd_bus_message_read(m, "y", &u) >= 0 && u <= 2) urgency = u;
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else {
                sd_bus_message_skip(m, "v");
            }
            sd_bus_message_exit_container(m);
        }
        sd_bus_message_exit_container(m);
    }

    int32_t expire_timeout = -1;
    (void)sd_bus_message_read(m, "i", &expire_timeout);

    uint32_t id = replaces_id;
    if (id == 0) {
        g_sni.notif_next_id++;
        if (g_sni.notif_next_id == 0) g_sni.notif_next_id = 1;
        id = g_sni.notif_next_id;
    } else if (id > g_sni.notif_next_id && id < 0xFFFFFF00u) {
        g_sni.notif_next_id = id;
    }

    ZiuiNotifEvent ev;
    memset(&ev, 0, sizeof(ev));
    ev.kind = 1;
    ev.urgency = urgency;
    ev.id = id;
    ev.expire_ms = expire_timeout;
    copy_str(ev.app, sizeof(ev.app), app_name);
    ev.app_len = (uint32_t)strlen(ev.app);
    copy_str(ev.summary, sizeof(ev.summary), summary);
    ev.summary_len = (uint32_t)strlen(ev.summary);
    copy_str(ev.body, sizeof(ev.body), body);
    ev.body_len = (uint32_t)strlen(ev.body);
    notif_push_event(&ev);

    return sd_bus_reply_method_return(m, "u", id);
}

static int method_notif_close(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)userdata; (void)err;
    uint32_t id = 0;
    int r = sd_bus_message_read(m, "u", &id);
    if (r < 0) return r;

    if (id != 0) {
        ZiuiNotifEvent ev;
        memset(&ev, 0, sizeof(ev));
        ev.kind = 2;
        ev.id = id;
        notif_push_event(&ev);
    }
    return sd_bus_reply_method_return(m, "");
}

static const sd_bus_vtable k_notif_vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("GetCapabilities", "", "as", method_notif_get_capabilities, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("GetServerInformation", "", "ssss", method_notif_get_server_info, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Notify", "susssasa{sv}i", "u", method_notif_notify, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("CloseNotification", "u", "", method_notif_close, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_SIGNAL("NotificationClosed", "uu", 0),
    SD_BUS_SIGNAL("ActionInvoked", "us", 0),
    SD_BUS_VTABLE_END,
};

/* ---- Public C API ---- */

bool ziui_sni_init(void) {
    if (g_sni.initialized) return true;
    memset(&g_sni, 0, sizeof(g_sni));
    g_sni.menu_slot_idx = -1;

    if (sd_bus_open_user(&g_sni.bus) < 0 || !g_sni.bus) {
        return false;
    }

    int r = sd_bus_add_object_vtable(g_sni.bus, &g_sni.vtable_slot,
                                     "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                                     k_watcher_vtable, NULL);
    if (r >= 0 && sd_bus_request_name(g_sni.bus, "org.kde.StatusNotifierWatcher", 0) >= 0) {
        g_sni.is_watcher = true;
        sd_bus_match_signal(g_sni.bus, &g_sni.name_slot,
                            "org.freedesktop.DBus", "/org/freedesktop/DBus",
                            "org.freedesktop.DBus", "NameOwnerChanged",
                            on_name_owner_changed, NULL);
    } else {
        /* Fallback: act as StatusNotifierHost attached to existing desktop Watcher (nested mode) */
        g_sni.is_watcher = false;
        if (g_sni.vtable_slot) {
            sd_bus_slot_unref(g_sni.vtable_slot);
            g_sni.vtable_slot = NULL;
        }
        char host_name[64];
        snprintf(host_name, sizeof(host_name), "org.kde.StatusNotifierHost-%d-1", (int)getpid());
        sd_bus_request_name(g_sni.bus, host_name, 0);
        sd_bus_call_method(g_sni.bus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                           "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierHost",
                           NULL, NULL, "s", host_name);

        char **items = NULL;
        if (sd_bus_get_property_strv(g_sni.bus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                                     "org.kde.StatusNotifierWatcher", "RegisteredStatusNotifierItems",
                                     NULL, &items) >= 0 && items)
        {
            for (char **p = items; *p; ++p) {
                int32_t idx = add_item_from_spec(NULL, *p);
                if (idx >= 0) fetch_item_props_async(idx);
                free(*p);
            }
            free(items);
        }

        sd_bus_match_signal(g_sni.bus, &g_sni.reg_slot,
                            "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                            "org.kde.StatusNotifierWatcher", "StatusNotifierItemRegistered",
                            on_watcher_item_registered, NULL);
        sd_bus_match_signal(g_sni.bus, &g_sni.unreg_slot,
                            "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                            "org.kde.StatusNotifierWatcher", "StatusNotifierItemUnregistered",
                            on_watcher_item_unregistered, NULL);
    }

    /* Also register org.freedesktop.Notifications on the same session D-Bus (best-effort) */
    if (sd_bus_add_object_vtable(g_sni.bus, &g_sni.notif_vtable_slot,
                                 "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
                                 k_notif_vtable, NULL) >= 0)
    {
        if (sd_bus_request_name(g_sni.bus, "org.freedesktop.Notifications", 0) < 0) {
            sd_bus_slot_unref(g_sni.notif_vtable_slot);
            g_sni.notif_vtable_slot = NULL;
        }
    }

    /* Subscribe to dynamic SNI icon updates (e.g. IME layout/status switches) */
    sd_bus_match_signal(g_sni.bus, &g_sni.new_icon_slot,
                        NULL, NULL,
                        "org.kde.StatusNotifierItem", "NewIcon",
                        on_item_new_icon, NULL);

    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
    g_sni.initialized = true;
    return true;
}

void ziui_sni_shutdown(void) {
    if (!g_sni.initialized) return;
    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        free_item_icon(&g_sni.items[i]);
    }
    if (g_sni.menu_req_slot) sd_bus_slot_unref(g_sni.menu_req_slot);
    if (g_sni.new_icon_slot) sd_bus_slot_unref(g_sni.new_icon_slot);
    if (g_sni.reg_slot) sd_bus_slot_unref(g_sni.reg_slot);
    if (g_sni.unreg_slot) sd_bus_slot_unref(g_sni.unreg_slot);
    if (g_sni.name_slot) sd_bus_slot_unref(g_sni.name_slot);
    if (g_sni.notif_vtable_slot) sd_bus_slot_unref(g_sni.notif_vtable_slot);
    if (g_sni.vtable_slot) sd_bus_slot_unref(g_sni.vtable_slot);
    if (g_sni.bus) sd_bus_flush_close_unref(g_sni.bus);
    memset(&g_sni, 0, sizeof(g_sni));
}

int32_t ziui_sni_get_fd(void) {
    if (!g_sni.initialized || !g_sni.bus) return -1;
    return sd_bus_get_fd(g_sni.bus);
}

int32_t ziui_sni_timeout_ms(void) {
    if (!g_sni.initialized || !g_sni.bus) return -1;
    uint64_t usec = UINT64_MAX;
    if (sd_bus_get_timeout(g_sni.bus, &usec) < 0 || usec == UINT64_MAX) return -1;
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    uint64_t now_usec = (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)(ts.tv_nsec / 1000L);
    if (usec <= now_usec) return 0;
    uint64_t rem_ms = (usec - now_usec + 999ULL) / 1000ULL;
    if (rem_ms > (uint64_t)INT32_MAX) return INT32_MAX;
    return (int32_t)rem_ms;
}

bool ziui_sni_dispatch(void) {
    if (!g_sni.initialized || !g_sni.bus) return false;
    int r = 0;
    while ((r = sd_bus_process(g_sni.bus, NULL)) > 0) {}
    if (r < 0) {
        /* Session D-Bus disconnected: shut down cleanly so sni_get_fd() returns -1 */
        ziui_sni_shutdown();
        return true;
    }
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
    bool changed = g_sni.dirty;
    g_sni.dirty = false;
    return changed;
}

int32_t ziui_sni_count(void) {
    int32_t n = 0;
    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        if (g_sni.items[i].in_use) n++;
    }
    return n;
}

static SniItem *nth_item(int32_t idx) {
    int32_t cur = 0;
    for (int i = 0; i < SNI_MAX_ITEMS; ++i) {
        if (g_sni.items[i].in_use) {
            if (cur == idx) return &g_sni.items[i];
            cur++;
        }
    }
    return NULL;
}

bool ziui_sni_get_item(int32_t idx, ZiuiTrayItemView *out) {
    if (!out) return false;
    SniItem *it = nth_item(idx);
    if (!it) return false;
    memset(out, 0, sizeof(*out));
    const char *t = it->title[0] ? it->title : (it->id[0] ? it->id : it->service);
    copy_str(out->title, sizeof(out->title), t);
    out->title_len = (uint32_t)strlen(out->title);
    copy_str(out->id, sizeof(out->id), it->id[0] ? it->id : t);
    out->id_len = (uint32_t)strlen(out->id);
    return true;
}

bool ziui_sni_get_icon(int32_t idx, uint64_t *out_key, uint32_t *out_gen, int32_t *out_w, int32_t *out_h, const uint8_t **out_rgba) {
    if (out_key) *out_key = 0;
    if (out_gen) *out_gen = 0;
    if (out_w) *out_w = 0;
    if (out_h) *out_h = 0;
    if (out_rgba) *out_rgba = NULL;
    SniItem *it = nth_item(idx);
    if (!it || !it->icon_rgba || it->icon_w <= 0 || it->icon_h <= 0) return false;
    uint32_t slot_idx = (uint32_t)(it - g_sni.items);
    if (out_key) *out_key = ((((uint64_t)it->gen) << 32) | (uint64_t)slot_idx) ^ 0x5452415954524159ULL;
    if (out_gen) *out_gen = it->icon_gen;
    if (out_w) *out_w = it->icon_w;
    if (out_h) *out_h = it->icon_h;
    if (out_rgba) *out_rgba = it->icon_rgba;
    return true;
}

void ziui_sni_activate(int32_t idx, int32_t x, int32_t y) {
    if (!g_sni.initialized || !g_sni.bus) return;
    SniItem *it = nth_item(idx);
    if (!it) return;
    sd_bus_call_method_async(g_sni.bus, NULL, it->service, it->object_path,
                             "org.kde.StatusNotifierItem", "Activate",
                             NULL, NULL, "ii", x, y);
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
}

void ziui_sni_context_menu(int32_t idx, int32_t x, int32_t y) {
    if (!g_sni.initialized || !g_sni.bus) return;
    SniItem *it = nth_item(idx);
    if (!it) return;
    sd_bus_call_method_async(g_sni.bus, NULL, it->service, it->object_path,
                             "org.kde.StatusNotifierItem", "ContextMenu",
                             NULL, NULL, "ii", x, y);
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
}

static void strip_mnemonic_underscores(const char *src, char *dst, size_t cap) {
    size_t out = 0;
    for (size_t i = 0; src[i] != '\0' && out + 1 < cap; ++i) {
        if (src[i] == '_') {
            if (src[i + 1] == '_') {
                dst[out++] = '_';
                i++;
            }
            continue;
        }
        dst[out++] = src[i];
    }
    dst[out] = '\0';
}

static int32_t parse_dbusmenu_reply(sd_bus_message *reply, ZiuiTrayMenuItem *out, int32_t max_items) {
    if (!reply || !out || max_items <= 0) return 0;

    int32_t count = 0;
    uint32_t rev = 0;
    if (sd_bus_message_read(reply, "u", &rev) < 0) return 0;
    if (sd_bus_message_enter_container(reply, 'r', "ia{sv}av") < 0) return 0;

    int32_t root_id = 0;
    if (sd_bus_message_read(reply, "i", &root_id) < 0) return 0;
    if (sd_bus_message_skip(reply, "a{sv}") < 0) return 0;
    if (sd_bus_message_enter_container(reply, 'a', "v") < 0) return 0;

    while (count < max_items && sd_bus_message_enter_container(reply, 'v', "(ia{sv}av)") > 0) {
        if (sd_bus_message_enter_container(reply, 'r', "ia{sv}av") >= 0) {
            int32_t item_id = 0;
            bool enabled = true;
            bool visible = true;
            bool is_sep = false;
            bool checked = false;
            char label_raw[SNI_STR_MAX] = {0};

            if (sd_bus_message_read(reply, "i", &item_id) >= 0) {
                if (sd_bus_message_enter_container(reply, 'a', "{sv}") >= 0) {
                    while (sd_bus_message_enter_container(reply, 'e', "sv") > 0) {
                        const char *key = NULL;
                        if (sd_bus_message_read(reply, "s", &key) >= 0 && key) {
                            if (strcmp(key, "label") == 0) {
                                const char *v = NULL;
                                if (sd_bus_message_enter_container(reply, 'v', "s") >= 0) {
                                    if (sd_bus_message_read(reply, "s", &v) >= 0 && v) copy_str(label_raw, sizeof(label_raw), v);
                                    sd_bus_message_exit_container(reply);
                                } else sd_bus_message_skip(reply, "v");
                            } else if (strcmp(key, "type") == 0) {
                                const char *v = NULL;
                                if (sd_bus_message_enter_container(reply, 'v', "s") >= 0) {
                                    if (sd_bus_message_read(reply, "s", &v) >= 0 && v && strcmp(v, "separator") == 0) is_sep = true;
                                    sd_bus_message_exit_container(reply);
                                } else sd_bus_message_skip(reply, "v");
                            } else if (strcmp(key, "enabled") == 0) {
                                int v = 1;
                                if (sd_bus_message_enter_container(reply, 'v', "b") >= 0) {
                                    if (sd_bus_message_read(reply, "b", &v) >= 0) enabled = (v != 0);
                                    sd_bus_message_exit_container(reply);
                                } else sd_bus_message_skip(reply, "v");
                            } else if (strcmp(key, "visible") == 0) {
                                int v = 1;
                                if (sd_bus_message_enter_container(reply, 'v', "b") >= 0) {
                                    if (sd_bus_message_read(reply, "b", &v) >= 0) visible = (v != 0);
                                    sd_bus_message_exit_container(reply);
                                } else sd_bus_message_skip(reply, "v");
                            } else if (strcmp(key, "toggle-state") == 0) {
                                int32_t v = 0;
                                if (sd_bus_message_enter_container(reply, 'v', "i") >= 0) {
                                    if (sd_bus_message_read(reply, "i", &v) >= 0) checked = (v == 1);
                                    sd_bus_message_exit_container(reply);
                                } else sd_bus_message_skip(reply, "v");
                            } else {
                                sd_bus_message_skip(reply, "v");
                            }
                        }
                        sd_bus_message_exit_container(reply); /* dict entry */
                    }
                    sd_bus_message_exit_container(reply); /* a{sv} */
                }
                sd_bus_message_skip(reply, "av"); /* grandchildren */
            }
            sd_bus_message_exit_container(reply); /* struct */

            if (visible && (is_sep || label_raw[0] != '\0')) {
                /* Skip leading or consecutive separators left behind by hidden items */
                if (is_sep && (count == 0 || out[count - 1].is_separator)) {
                    /* drop redundant separator */
                } else {
                    ZiuiTrayMenuItem *dst = &out[count];
                    memset(dst, 0, sizeof(*dst));
                    dst->id = item_id;
                    dst->enabled = enabled;
                    dst->is_separator = is_sep;
                    dst->checked = checked;
                    strip_mnemonic_underscores(label_raw, dst->label, sizeof(dst->label));
                    dst->label_len = (uint32_t)strlen(dst->label);
                    count++;
                }
            }
        }
        sd_bus_message_exit_container(reply); /* variant */
    }

    while (count > 0 && out[count - 1].is_separator) {
        count--;
    }
    return count;
}

static void cancel_pending_menu_req(void) {
    g_sni.menu_req_gen++;
    if (g_sni.menu_req_slot) {
        sd_bus_slot_unref(g_sni.menu_req_slot);
        g_sni.menu_req_slot = NULL;
    }
    g_sni.menu_ready = false;
    g_sni.menu_fallback_context = false;
    g_sni.menu_ready_count = 0;
}

static int on_menu_reply(sd_bus_message *m, void *userdata, sd_bus_error *err) {
    (void)err;
    uint32_t req_gen = (uint32_t)(uintptr_t)userdata;
    if (!g_sni.initialized || req_gen != g_sni.menu_req_gen) return 0;

    if (g_sni.menu_req_slot) {
        sd_bus_slot_unref(g_sni.menu_req_slot);
        g_sni.menu_req_slot = NULL;
    }

    int32_t slot_idx = g_sni.menu_req_slot_idx;
    if (slot_idx < 0 || slot_idx >= SNI_MAX_ITEMS) return 0;
    SniItem *it = &g_sni.items[slot_idx];
    if (!it->in_use || it->gen != g_sni.menu_req_item_gen) return 0;

    int32_t live_tray_idx = 0;
    for (int32_t i = 0; i < slot_idx; ++i) {
        if (g_sni.items[i].in_use) live_tray_idx++;
    }

    int32_t count = 0;
    if (!sd_bus_message_is_method_error(m, NULL)) {
        count = parse_dbusmenu_reply(m, g_sni.menu_ready_items, SNI_MAX_MENU_ITEMS);
    }

    g_sni.menu_ready_tray_idx = live_tray_idx;
    g_sni.menu_ready_count = count;
    if (count > 0) {
        g_sni.menu_slot_idx = slot_idx;
        g_sni.menu_gen = it->gen;
        g_sni.menu_fallback_context = false;
    } else {
        g_sni.menu_fallback_context = true;
    }
    g_sni.menu_ready = true;
    return 0;
}

/* Starts an asynchronous com.canonical.dbusmenu GetLayout request for tray item `idx`.
 * Returns false if the item has no dbusmenu path (caller should fall back to ContextMenu). */
bool ziui_sni_request_menu_async(int32_t idx) {
    if (!g_sni.initialized || !g_sni.bus) return false;
    cancel_pending_menu_req();

    SniItem *it = nth_item(idx);
    if (!it || it->menu_path[0] == '\0') return false;

    int32_t slot_idx = (int32_t)(it - g_sni.items);
    g_sni.menu_req_slot_idx = slot_idx;
    g_sni.menu_req_item_gen = it->gen;
    uint32_t req_gen = g_sni.menu_req_gen;

    /* Fire AboutToShow(0) asynchronously ahead of GetLayout (same D-Bus connection preserves order) */
    sd_bus_call_method_async(g_sni.bus, NULL, it->service, it->menu_path,
                             "com.canonical.dbusmenu", "AboutToShow",
                             NULL, NULL, "i", 0);

    uint64_t prev_timeout = 0;
    sd_bus_get_method_call_timeout(g_sni.bus, &prev_timeout);
    sd_bus_set_method_call_timeout(g_sni.bus, 500000); /* 500ms async cap */

    int r = sd_bus_call_method_async(
        g_sni.bus, &g_sni.menu_req_slot, it->service, it->menu_path,
        "com.canonical.dbusmenu", "GetLayout",
        on_menu_reply, (void *)(uintptr_t)req_gen, "iias",
        0, 1, 5, "label", "enabled", "visible", "type", "toggle-state"
    );
    if (prev_timeout > 0) sd_bus_set_method_call_timeout(g_sni.bus, prev_timeout);
    if (r < 0) {
        g_sni.menu_req_slot = NULL;
        return false;
    }
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
    return true;
}

void ziui_sni_cancel_menu_request(void) {
    if (!g_sni.initialized) return;
    cancel_pending_menu_req();
}

/* Consumes a completed async menu response. Returns -1 if none is ready, or item count (>= 0). */
int32_t ziui_sni_take_menu_ready(ZiuiTrayMenuItem *out, int32_t max_items, int32_t *out_tray_idx, bool *out_fallback) {
    if (!g_sni.initialized || !g_sni.menu_ready) return -1;
    g_sni.menu_ready = false;
    if (out_tray_idx) *out_tray_idx = g_sni.menu_ready_tray_idx;
    if (out_fallback) *out_fallback = g_sni.menu_fallback_context;

    int32_t n = g_sni.menu_ready_count;
    if (n > max_items) n = max_items;
    if (n < 0) n = 0;
    if (out && n > 0) {
        memcpy(out, g_sni.menu_ready_items, (size_t)n * sizeof(ZiuiTrayMenuItem));
    }
    g_sni.menu_ready_count = 0;
    g_sni.menu_fallback_context = false;
    return n;
}

void ziui_sni_menu_click(int32_t item_id) {
    if (!g_sni.initialized || !g_sni.bus) return;
    if (g_sni.menu_slot_idx < 0 || g_sni.menu_slot_idx >= SNI_MAX_ITEMS) return;
    SniItem *it = &g_sni.items[g_sni.menu_slot_idx];
    if (!it->in_use || it->gen != g_sni.menu_gen || it->menu_path[0] == '\0') return;
    sd_bus_call_method_async(
        g_sni.bus, NULL, it->service, it->menu_path,
        "com.canonical.dbusmenu", "Event",
        NULL, NULL, "isvu",
        item_id, "clicked", "s", "", (uint32_t)time(NULL)
    );
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
}

bool ziui_notif_pop_event(ZiuiNotifEvent *out) {
    if (!out || g_sni.notif_q_count == 0) return false;
    *out = g_sni.notif_q[g_sni.notif_q_head];
    g_sni.notif_q_head = (g_sni.notif_q_head + 1) % NOTIF_QUEUE_CAP;
    g_sni.notif_q_count--;
    return true;
}

void ziui_notif_emit_closed(uint32_t id, uint32_t reason) {
    if (!g_sni.initialized || !g_sni.bus || !g_sni.notif_vtable_slot || id == 0) return;
    sd_bus_emit_signal(g_sni.bus,
                       "/org/freedesktop/Notifications",
                       "org.freedesktop.Notifications",
                       "NotificationClosed",
                       "uu", id, reason);
    while (sd_bus_process(g_sni.bus, NULL) > 0) {}
}
