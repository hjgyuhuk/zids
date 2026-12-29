/*
 * ziui native BlueZ Bluetooth backend via libsystemd sd-bus (org.bluez on system bus).
 * Zero external CLI dependencies (no bluetoothctl parsing).
 * - ziui_bt_probe_sync() runs on the shared sys_status background worker thread.
 * - Control operations (power, discovery, connect/disconnect/pair/remove) execute on
 *   serialized detached threads so multi-second BlueZ RPCs never stall audio/battery/Wi-Fi.
 */
#define _POSIX_C_SOURCE 200809L

#include <ctype.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

typedef struct {
    bool service_active;
    bool has_adapter;
    bool powered;
    bool discovering;
    int32_t connected_count;
    uint32_t adapter_path_len;
    char adapter_path[64];
    uint32_t adapter_name_len;
    char adapter_name[64];
} ZiuiBtStatus;

typedef struct {
    bool connected;
    bool paired;
    bool trusted;
    int32_t rssi;        /* -127..0, or 0 if unknown */
    int32_t battery_pct; /* 0..100, or -1 if unavailable */
    uint32_t path_len;
    char path[96];
    uint32_t addr_len;
    char addr[24];
    uint32_t name_len;
    char name[64];
    uint32_t icon_len;
    char icon[32];
} ZiuiBtDevice;

extern void ziui_sys_request_bt_refresh(void);

static pthread_mutex_t g_bt_cmd_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_bt_ui_mu = PTHREAD_MUTEX_INITIALIZER;
static sd_bus *g_bt_cmd_bus = NULL; /* persistent bus so BlueZ StartDiscovery stays alive until StopDiscovery/exit */
static bool g_bt_busy = false;
static char g_bt_adapter_path[64] = {0};
static char g_bt_last_err[96] = {0};

static void bt_set_last_err(const char *msg) {
    pthread_mutex_lock(&g_bt_ui_mu);
    if (msg && msg[0] != '\0') {
        snprintf(g_bt_last_err, sizeof(g_bt_last_err), "%s", msg);
    } else {
        g_bt_last_err[0] = '\0';
    }
    pthread_mutex_unlock(&g_bt_ui_mu);
}

static bool alias_matches_mac(const char *alias, const char *addr) {
    if (!alias || !addr || alias[0] == '\0' || addr[0] == '\0') return false;
    size_t ia = 0, ib = 0;
    while (alias[ia] != '\0' && addr[ib] != '\0') {
        char ca = alias[ia];
        char cb = addr[ib];
        if (ca == '-' || ca == ':') ca = ':';
        if (cb == '-' || cb == ':') cb = ':';
        if (tolower((unsigned char)ca) != tolower((unsigned char)cb)) return false;
        ia++;
        ib++;
    }
    return alias[ia] == '\0' && addr[ib] == '\0';
}

static int cmp_bt_device(const void *pa, const void *pb) {
    const ZiuiBtDevice *a = (const ZiuiBtDevice *)pa;
    const ZiuiBtDevice *b = (const ZiuiBtDevice *)pb;
    if (a->connected != b->connected) return a->connected ? -1 : 1;
    if (a->paired != b->paired) return a->paired ? -1 : 1;
    int ra = (a->rssi < 0) ? a->rssi : -999;
    int rb = (b->rssi < 0) ? b->rssi : -999;
    if (ra != rb) return (ra > rb) ? -1 : 1;
    return strcasecmp(a->name, b->name);
}

static size_t copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0) return 0;
    if (!src) {
        dst[0] = '\0';
        return 0;
    }
    int n = snprintf(dst, cap, "%s", src);
    if (n < 0) {
        dst[0] = '\0';
        return 0;
    }
    return ((size_t)n < cap) ? (size_t)n : (cap - 1);
}

static void parse_adapter_props(sd_bus_message *m, ZiuiBtStatus *st, const char *obj_path) {
    bool powered = false;
    bool discovering = false;
    char alias[64] = {0};
    char name[64] = {0};

    if (sd_bus_message_enter_container(m, 'a', "{sv}") < 0) return;
    while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
        const char *key = NULL;
        if (sd_bus_message_read_basic(m, 's', &key) >= 0 && key) {
            if (strcmp(key, "Powered") == 0) {
                int bval = 0;
                if (sd_bus_message_enter_container(m, 'v', "b") >= 0) {
                    if (sd_bus_message_read_basic(m, 'b', &bval) >= 0) powered = (bval != 0);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Discovering") == 0) {
                int bval = 0;
                if (sd_bus_message_enter_container(m, 'v', "b") >= 0) {
                    if (sd_bus_message_read_basic(m, 'b', &bval) >= 0) discovering = (bval != 0);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Alias") == 0) {
                const char *sval = NULL;
                if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
                    if (sd_bus_message_read_basic(m, 's', &sval) >= 0 && sval) copy_str(alias, sizeof(alias), sval);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Name") == 0) {
                const char *sval = NULL;
                if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
                    if (sd_bus_message_read_basic(m, 's', &sval) >= 0 && sval) copy_str(name, sizeof(name), sval);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else {
                sd_bus_message_skip(m, "v");
            }
        }
        sd_bus_message_exit_container(m);
    }
    sd_bus_message_exit_container(m);

    if (!st->has_adapter) {
        st->has_adapter = true;
        st->powered = powered;
        st->discovering = discovering;
        st->adapter_path_len = (uint32_t)copy_str(st->adapter_path, sizeof(st->adapter_path), obj_path);
        const char *best_name = alias[0] != '\0' ? alias : (name[0] != '\0' ? name : "Bluetooth");
        st->adapter_name_len = (uint32_t)copy_str(st->adapter_name, sizeof(st->adapter_name), best_name);
    }
}

static void parse_device_props(sd_bus_message *m, ZiuiBtDevice *dev, bool *out_has_explicit_name) {
    char alias[64] = {0};
    char name[64] = {0};

    if (sd_bus_message_enter_container(m, 'a', "{sv}") < 0) return;
    while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
        const char *key = NULL;
        if (sd_bus_message_read_basic(m, 's', &key) >= 0 && key) {
            if (strcmp(key, "Connected") == 0) {
                int bval = 0;
                if (sd_bus_message_enter_container(m, 'v', "b") >= 0) {
                    if (sd_bus_message_read_basic(m, 'b', &bval) >= 0) dev->connected = (bval != 0);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Paired") == 0) {
                int bval = 0;
                if (sd_bus_message_enter_container(m, 'v', "b") >= 0) {
                    if (sd_bus_message_read_basic(m, 'b', &bval) >= 0) dev->paired = (bval != 0);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Trusted") == 0) {
                int bval = 0;
                if (sd_bus_message_enter_container(m, 'v', "b") >= 0) {
                    if (sd_bus_message_read_basic(m, 'b', &bval) >= 0) dev->trusted = (bval != 0);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "RSSI") == 0) {
                int16_t rssi = 0;
                if (sd_bus_message_enter_container(m, 'v', "n") >= 0) {
                    if (sd_bus_message_read_basic(m, 'n', &rssi) >= 0) dev->rssi = (int32_t)rssi;
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Address") == 0) {
                const char *sval = NULL;
                if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
                    if (sd_bus_message_read_basic(m, 's', &sval) >= 0 && sval) {
                        dev->addr_len = (uint32_t)copy_str(dev->addr, sizeof(dev->addr), sval);
                    }
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Alias") == 0) {
                const char *sval = NULL;
                if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
                    if (sd_bus_message_read_basic(m, 's', &sval) >= 0 && sval) copy_str(alias, sizeof(alias), sval);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Name") == 0) {
                const char *sval = NULL;
                if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
                    if (sd_bus_message_read_basic(m, 's', &sval) >= 0 && sval) copy_str(name, sizeof(name), sval);
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else if (strcmp(key, "Icon") == 0) {
                const char *sval = NULL;
                if (sd_bus_message_enter_container(m, 'v', "s") >= 0) {
                    if (sd_bus_message_read_basic(m, 's', &sval) >= 0 && sval) {
                        dev->icon_len = (uint32_t)copy_str(dev->icon, sizeof(dev->icon), sval);
                    }
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else {
                sd_bus_message_skip(m, "v");
            }
        }
        sd_bus_message_exit_container(m);
    }
    sd_bus_message_exit_container(m);

    bool explicit_name = (name[0] != '\0') || (alias[0] != '\0' && !alias_matches_mac(alias, dev->addr));
    if (out_has_explicit_name) *out_has_explicit_name = explicit_name;
    const char *best = alias[0] != '\0' ? alias : (name[0] != '\0' ? name : dev->addr);
    dev->name_len = (uint32_t)copy_str(dev->name, sizeof(dev->name), best);
}

static void parse_battery_props(sd_bus_message *m, int32_t *out_pct) {
    if (sd_bus_message_enter_container(m, 'a', "{sv}") < 0) return;
    while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
        const char *key = NULL;
        if (sd_bus_message_read_basic(m, 's', &key) >= 0 && key) {
            if (strcmp(key, "Percentage") == 0) {
                uint8_t pct = 0;
                if (sd_bus_message_enter_container(m, 'v', "y") >= 0) {
                    if (sd_bus_message_read_basic(m, 'y', &pct) >= 0) {
                        *out_pct = (int32_t)pct;
                    }
                    sd_bus_message_exit_container(m);
                } else {
                    sd_bus_message_skip(m, "v");
                }
            } else {
                sd_bus_message_skip(m, "v");
            }
        }
        sd_bus_message_exit_container(m);
    }
    sd_bus_message_exit_container(m);
}

void ziui_bt_probe_sync(ZiuiBtStatus *out_st, ZiuiBtDevice *out_devs, int32_t max_devs, int32_t *out_count) {
    if (out_st) memset(out_st, 0, sizeof(*out_st));
    if (out_count) *out_count = 0;
    if (!out_st) return;

    static sd_bus *s_probe_bus = NULL;
    if (!s_probe_bus) {
        if (sd_bus_open_system(&s_probe_bus) < 0) {
            s_probe_bus = NULL;
            return;
        }
    }

    sd_bus_error err = SD_BUS_ERROR_NULL;
    sd_bus_message *reply = NULL;
    int r = sd_bus_call_method(
        s_probe_bus,
        "org.bluez",
        "/",
        "org.freedesktop.DBus.ObjectManager",
        "GetManagedObjects",
        &err,
        &reply,
        ""
    );
    if (r < 0) {
        /* Re-open once if system bus connection dropped; service inactive is normal on hosts without bluetoothd */
        if (!sd_bus_is_open(s_probe_bus)) {
            sd_bus_unref(s_probe_bus);
            s_probe_bus = NULL;
        }
        sd_bus_error_free(&err);
        if (reply) sd_bus_message_unref(reply);
        return;
    }

    out_st->service_active = true;
    ZiuiBtDevice tmp_devs[64];
    int32_t tmp_count = 0;

    if (sd_bus_message_enter_container(reply, 'a', "{oa{sa{sv}}}") >= 0) {
        while (sd_bus_message_enter_container(reply, 'e', "oa{sa{sv}}") > 0) {
            const char *obj_path = NULL;
            if (sd_bus_message_read_basic(reply, 'o', &obj_path) >= 0 && obj_path) {
                bool is_device = false;
                bool has_explicit_name = false;
                ZiuiBtDevice dev;
                memset(&dev, 0, sizeof(dev));
                dev.battery_pct = -1;
                dev.path_len = (uint32_t)copy_str(dev.path, sizeof(dev.path), obj_path);

                if (sd_bus_message_enter_container(reply, 'a', "{sa{sv}}") >= 0) {
                    while (sd_bus_message_enter_container(reply, 'e', "sa{sv}") > 0) {
                        const char *iface = NULL;
                        if (sd_bus_message_read_basic(reply, 's', &iface) >= 0 && iface) {
                            if (strcmp(iface, "org.bluez.Adapter1") == 0) {
                                parse_adapter_props(reply, out_st, obj_path);
                            } else if (strcmp(iface, "org.bluez.Device1") == 0) {
                                is_device = true;
                                parse_device_props(reply, &dev, &has_explicit_name);
                            } else if (strcmp(iface, "org.bluez.Battery1") == 0) {
                                parse_battery_props(reply, &dev.battery_pct);
                            } else {
                                sd_bus_message_skip(reply, "a{sv}");
                            }
                        }
                        sd_bus_message_exit_container(reply);
                    }
                    sd_bus_message_exit_container(reply);
                }

                if (is_device && dev.addr_len > 0) {
                    if (dev.connected) out_st->connected_count++;
                    if (dev.connected || dev.paired || has_explicit_name) {
                        if (tmp_count < 64) {
                            tmp_devs[tmp_count++] = dev;
                        } else if (dev.connected || dev.paired) {
                            /* Never drop a connected/paired device when crowded with nearby BLE devices */
                            for (int32_t j = 63; j >= 0; --j) {
                                if (!tmp_devs[j].connected && !tmp_devs[j].paired) {
                                    tmp_devs[j] = dev;
                                    break;
                                }
                            }
                        }
                    }
                }
            }
            sd_bus_message_exit_container(reply);
        }
        sd_bus_message_exit_container(reply);
    }

    sd_bus_error_free(&err);
    sd_bus_message_unref(reply);

    if (tmp_count > 1) {
        qsort(tmp_devs, (size_t)tmp_count, sizeof(ZiuiBtDevice), cmp_bt_device);
    }
    int32_t out_n = (tmp_count > max_devs) ? max_devs : tmp_count;
    if (out_devs && out_n > 0) {
        memcpy(out_devs, tmp_devs, (size_t)out_n * sizeof(ZiuiBtDevice));
    }
    if (out_count) *out_count = out_n;

    pthread_mutex_lock(&g_bt_ui_mu);
    if (out_st->has_adapter) {
        copy_str(g_bt_adapter_path, sizeof(g_bt_adapter_path), out_st->adapter_path);
    } else {
        g_bt_adapter_path[0] = '\0';
    }
    pthread_mutex_unlock(&g_bt_ui_mu);
}

typedef enum {
    BT_CMD_POWER = 1,
    BT_CMD_DISCOVERY = 2,
    BT_CMD_DEV_CONNECT = 3,
    BT_CMD_DEV_DISCONNECT = 4,
    BT_CMD_DEV_PAIR = 5,
    BT_CMD_DEV_REMOVE = 6,
} BtCmdKind;

typedef struct {
    BtCmdKind kind;
    bool flag;
    char dev_path[96];
} BtCmdArgs;

static void *bt_cmd_thread_main(void *arg) {
    BtCmdArgs *cmd = (BtCmdArgs *)arg;
    pthread_mutex_lock(&g_bt_cmd_mu);

    char adapter[64] = {0};
    pthread_mutex_lock(&g_bt_ui_mu);
    copy_str(adapter, sizeof(adapter), g_bt_adapter_path);
    g_bt_busy = true;
    pthread_mutex_unlock(&g_bt_ui_mu);

    if (g_bt_cmd_bus && !sd_bus_is_open(g_bt_cmd_bus)) {
        sd_bus_unref(g_bt_cmd_bus);
        g_bt_cmd_bus = NULL;
    }
    if (!g_bt_cmd_bus) {
        if (sd_bus_open_system(&g_bt_cmd_bus) < 0 || !g_bt_cmd_bus) {
            g_bt_cmd_bus = NULL;
            bt_set_last_err("System D-Bus unavailable");
            goto done;
        }
    }
    sd_bus *bus = g_bt_cmd_bus;

    sd_bus_error err = SD_BUS_ERROR_NULL;
    int r = 0;

    switch (cmd->kind) {
        case BT_CMD_POWER: {
            if (adapter[0] == '\0') break;
            r = sd_bus_set_property(bus, "org.bluez", adapter, "org.bluez.Adapter1", "Powered", &err, "b", cmd->flag ? 1 : 0);
            if (r < 0) {
                bt_set_last_err(err.message ? err.message : "Failed to toggle Bluetooth power");
            } else {
                bt_set_last_err(NULL);
            }
            break;
        }
        case BT_CMD_DISCOVERY: {
            if (adapter[0] == '\0') break;
            const char *method = cmd->flag ? "StartDiscovery" : "StopDiscovery";
            r = sd_bus_call_method(bus, "org.bluez", adapter, "org.bluez.Adapter1", method, &err, NULL, "");
            if (r < 0 && (!err.name || strcmp(err.name, "org.bluez.Error.InProgress") != 0)) {
                if (cmd->flag) {
                    bt_set_last_err(err.message ? err.message : "Discovery failed");
                }
            } else {
                bt_set_last_err(NULL);
            }
            break;
        }
        case BT_CMD_DEV_CONNECT: {
            sd_bus_message *m = NULL;
            if (sd_bus_message_new_method_call(bus, &m, "org.bluez", cmd->dev_path, "org.bluez.Device1", "Connect") >= 0) {
                r = sd_bus_call(bus, m, 15000000ULL, &err, NULL);
                sd_bus_message_unref(m);
                if (r < 0) {
                    bt_set_last_err(err.message ? err.message : "Connection failed");
                } else {
                    bt_set_last_err(NULL);
                }
            }
            break;
        }
        case BT_CMD_DEV_DISCONNECT: {
            sd_bus_message *m = NULL;
            if (sd_bus_message_new_method_call(bus, &m, "org.bluez", cmd->dev_path, "org.bluez.Device1", "Disconnect") >= 0) {
                r = sd_bus_call(bus, m, 8000000ULL, &err, NULL);
                sd_bus_message_unref(m);
                if (r < 0) {
                    bt_set_last_err(err.message ? err.message : "Disconnect failed");
                } else {
                    bt_set_last_err(NULL);
                }
            }
            break;
        }
        case BT_CMD_DEV_PAIR: {
            sd_bus_message *m = NULL;
            if (sd_bus_message_new_method_call(bus, &m, "org.bluez", cmd->dev_path, "org.bluez.Device1", "Pair") >= 0) {
                r = sd_bus_call(bus, m, 20000000ULL, &err, NULL);
                sd_bus_message_unref(m);
                m = NULL;
                if (r < 0 && (!err.name || strcmp(err.name, "org.bluez.Error.AlreadyExists") != 0)) {
                    bt_set_last_err(err.message ? err.message : "Pairing failed");
                    break;
                }
            }
            sd_bus_error_free(&err);
            (void)sd_bus_set_property(bus, "org.bluez", cmd->dev_path, "org.bluez.Device1", "Trusted", NULL, "b", 1);
            if (sd_bus_message_new_method_call(bus, &m, "org.bluez", cmd->dev_path, "org.bluez.Device1", "Connect") >= 0) {
                r = sd_bus_call(bus, m, 15000000ULL, &err, NULL);
                sd_bus_message_unref(m);
                if (r < 0) {
                    bt_set_last_err(err.message ? err.message : "Paired, connect failed");
                } else {
                    bt_set_last_err(NULL);
                }
            }
            break;
        }
        case BT_CMD_DEV_REMOVE: {
            if (adapter[0] == '\0') break;
            sd_bus_message *m = NULL;
            if (sd_bus_message_new_method_call(bus, &m, "org.bluez", adapter, "org.bluez.Adapter1", "RemoveDevice") >= 0) {
                sd_bus_message_append(m, "o", cmd->dev_path);
                r = sd_bus_call(bus, m, 8000000ULL, &err, NULL);
                sd_bus_message_unref(m);
                if (r < 0) {
                    bt_set_last_err(err.message ? err.message : "Remove failed");
                } else {
                    bt_set_last_err(NULL);
                }
            }
            break;
        }
    }

    sd_bus_error_free(&err);
    if (g_bt_cmd_bus && !sd_bus_is_open(g_bt_cmd_bus)) {
        sd_bus_unref(g_bt_cmd_bus);
        g_bt_cmd_bus = NULL;
    }

done:
    pthread_mutex_lock(&g_bt_ui_mu);
    g_bt_busy = false;
    pthread_mutex_unlock(&g_bt_ui_mu);
    pthread_mutex_unlock(&g_bt_cmd_mu);
    free(cmd);
    ziui_sys_request_bt_refresh();
    return NULL;
}

static void spawn_bt_cmd(BtCmdKind kind, bool flag, const char *dev_path, size_t path_len) {
    BtCmdArgs *args = (BtCmdArgs *)calloc(1, sizeof(BtCmdArgs));
    if (!args) return;
    args->kind = kind;
    args->flag = flag;
    if (kind >= BT_CMD_DEV_CONNECT) {
        if (!dev_path || path_len == 0) {
            free(args);
            return;
        }
        size_t n = path_len < sizeof(args->dev_path) - 1 ? path_len : sizeof(args->dev_path) - 1;
        memcpy(args->dev_path, dev_path, n);
        args->dev_path[n] = '\0';
        if (strncmp(args->dev_path, "/org/bluez/", 11) != 0) {
            free(args);
            return;
        }
    }
    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&tid, &attr, bt_cmd_thread_main, args) != 0) {
        free(args);
    }
    pthread_attr_destroy(&attr);
}

void ziui_bt_set_powered(bool powered) {
    spawn_bt_cmd(BT_CMD_POWER, powered, NULL, 0);
}

void ziui_bt_set_discovery(bool enable) {
    spawn_bt_cmd(BT_CMD_DISCOVERY, enable, NULL, 0);
}

void ziui_bt_device_op(const char *dev_path, size_t path_len, int32_t op) {
    BtCmdKind kind;
    switch (op) {
        case 1: kind = BT_CMD_DEV_CONNECT; break;
        case 2: kind = BT_CMD_DEV_DISCONNECT; break;
        case 3: kind = BT_CMD_DEV_PAIR; break;
        case 4: kind = BT_CMD_DEV_REMOVE; break;
        default: return;
    }
    spawn_bt_cmd(kind, false, dev_path, path_len);
}

bool ziui_bt_is_busy(void) {
    pthread_mutex_lock(&g_bt_ui_mu);
    bool b = g_bt_busy;
    pthread_mutex_unlock(&g_bt_ui_mu);
    return b;
}

uint32_t ziui_bt_last_error(char *out_buf, size_t cap) {
    if (!out_buf || cap == 0) return 0;
    pthread_mutex_lock(&g_bt_ui_mu);
    uint32_t len = (uint32_t)copy_str(out_buf, cap, g_bt_last_err);
    pthread_mutex_unlock(&g_bt_ui_mu);
    return len;
}
