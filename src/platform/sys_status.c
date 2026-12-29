/*
 * ziui lightweight Linux system status collector (Battery via sysfs, Network via sysfs/nmcli,
 * Audio volume/mute via PipeWire wpctl). All slow popen() probes run on a single background
 * worker thread so the River WM main event loop never blocks.
 */
#define _POSIX_C_SOURCE 200809L

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

typedef struct {
    bool has_battery;
    bool battery_charging;
    int32_t battery_pct; /* 0..100 */

    int32_t net_kind; /* 0 = offline, 1 = wifi, 2 = ethernet */
    bool has_wifi_hw;
    uint32_t net_name_len;
    char net_name[64];

    bool has_audio;
    bool audio_muted;
    int32_t audio_pct; /* 0..150 */

    bool has_bluetooth_hw;
    bool bluetooth_powered;
    int32_t bluetooth_connected_count;
} ZiuiSysStatus;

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
    int32_t rssi;
    int32_t battery_pct;
    uint32_t path_len;
    char path[96];
    uint32_t addr_len;
    char addr[24];
    uint32_t name_len;
    char name[64];
    uint32_t icon_len;
    char icon[32];
} ZiuiBtDevice;

extern void ziui_bt_probe_sync(ZiuiBtStatus *out_st, ZiuiBtDevice *out_devs, int32_t max_devs, int32_t *out_count);

typedef struct {
    bool in_use;
    bool secured;
    int32_t signal; /* 0..100 */
    uint32_t ssid_len;
    char ssid[64];
} ZiuiWifiNet;

#define ZIUI_WIFI_CACHE_CAP 32
#define ZIUI_BT_CACHE_CAP 32

static pthread_mutex_t g_sys_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_sys_cv = PTHREAD_COND_INITIALIZER;
static bool g_worker_started = false;
static bool g_want_status = true;
static bool g_want_wifi = true;
static bool g_want_bt = true;
static int32_t g_pending_vol = -1;
static int8_t g_pending_mute = -1; /* -1: none, 0: unmute, 1: mute */
static uint32_t g_audio_cmd_seq = 0;
static _Atomic int g_worker_efd = -1;
static uint32_t g_worker_gen = 0;
static ZiuiSysStatus g_cached_status = {0};
static bool g_cached_wifi_enabled = false;
static ZiuiWifiNet g_cached_wifi_nets[ZIUI_WIFI_CACHE_CAP];
static int32_t g_cached_wifi_count = 0;
static ZiuiBtStatus g_cached_bt_status = {0};
static ZiuiBtDevice g_cached_bt_devs[ZIUI_BT_CACHE_CAP];
static int32_t g_cached_bt_count = 0;

static void close_inherited_fds(int keep_fd) {
    for (int fd = 3; fd < 256; ++fd) {
        if (fd != keep_fd) close(fd);
    }
}

static size_t unescape_nmcli_field(const char *src, char *dst, size_t cap) {
    size_t out = 0;
    for (size_t i = 0; src[i] != '\0' && out + 1 < cap; ++i) {
        if (src[i] == '\\' && src[i + 1] != '\0') {
            i++;
        }
        dst[out++] = src[i];
    }
    dst[out] = '\0';
    return out;
}

static bool read_small_file(const char *path, char *buf, size_t cap) {
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    size_t n = fread(buf, 1, cap - 1, fp);
    fclose(fp);
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' ')) {
        buf[--n] = '\0';
    }
    return n > 0;
}

static void poll_battery(ZiuiSysStatus *out) {
    out->has_battery = false;
    out->battery_charging = false;
    out->battery_pct = 0;

    DIR *dir = opendir("/sys/class/power_supply");
    if (!dir) return;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        if (strncmp(ent->d_name, "BAT", 3) != 0) continue;
        char path[256];
        char val[64];
        snprintf(path, sizeof(path), "/sys/class/power_supply/%s/capacity", ent->d_name);
        if (!read_small_file(path, val, sizeof(val))) continue;
        int pct = atoi(val);
        if (pct < 0) pct = 0;
        if (pct > 100) pct = 100;
        out->has_battery = true;
        out->battery_pct = pct;

        snprintf(path, sizeof(path), "/sys/class/power_supply/%s/status", ent->d_name);
        if (read_small_file(path, val, sizeof(val))) {
            out->battery_charging = (strcmp(val, "Charging") == 0 || strcmp(val, "Full") == 0);
        }
        break;
    }
    closedir(dir);
}

static bool detect_wifi_hardware(void) {
    DIR *dir = opendir("/sys/class/net");
    if (!dir) return false;
    bool found = false;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        if (ent->d_name[0] == '.') continue;
        char path[256];
        struct stat st;
        snprintf(path, sizeof(path), "/sys/class/net/%s/device", ent->d_name);
        if (stat(path, &st) != 0) continue;
        snprintf(path, sizeof(path), "/sys/class/net/%s/wireless", ent->d_name);
        if (stat(path, &st) == 0) {
            found = true;
            break;
        }
    }
    closedir(dir);
    return found;
}

static void poll_network(ZiuiSysStatus *out) {
    out->net_kind = 0;
    out->has_wifi_hw = detect_wifi_hardware();
    out->net_name_len = 0;
    out->net_name[0] = '\0';

    DIR *dir = opendir("/sys/class/net");
    if (!dir) return;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        const char *name = ent->d_name;
        if (name[0] == '.' || strcmp(name, "lo") == 0) continue;
        /* Skip common virtual/container/VPN interfaces for primary link detection */
        if (strncmp(name, "docker", 6) == 0 || strncmp(name, "veth", 4) == 0 ||
            strncmp(name, "virbr", 5) == 0 || strncmp(name, "br-", 3) == 0 ||
            strncmp(name, "tun", 3) == 0 || strncmp(name, "wg", 2) == 0)
        {
            continue;
        }
        char path[256];
        char state[32];
        snprintf(path, sizeof(path), "/sys/class/net/%s/operstate", name);
        if (!read_small_file(path, state, sizeof(state))) continue;
        if (strcmp(state, "up") != 0) continue;

        /* Only treat interfaces with a physical /device symlink as primary Wi-Fi / Ethernet */
        snprintf(path, sizeof(path), "/sys/class/net/%s/device", name);
        struct stat st;
        if (stat(path, &st) != 0) continue;

        snprintf(path, sizeof(path), "/sys/class/net/%s/wireless", name);
        bool is_wifi = (stat(path, &st) == 0);
        out->net_kind = is_wifi ? 1 : 2;

        size_t n = strlen(name);
        if (n >= sizeof(out->net_name)) n = sizeof(out->net_name) - 1;
        memcpy(out->net_name, name, n);
        out->net_name[n] = '\0';
        out->net_name_len = (uint32_t)n;

        if (!is_wifi) break; /* Prefer Ethernet if both Ethernet & Wi-Fi are up */
    }
    closedir(dir);

    /* If Wi-Fi is active, read cached connection name without triggering an RF scan */
    if (out->net_kind == 1) {
        FILE *fp = popen("nmcli -t -f TYPE,STATE,CONNECTION dev 2>/dev/null | grep '^wifi:connected:' | head -n 1 | cut -d: -f3-", "r");
        if (fp) {
            char raw_ssid[128];
            if (fgets(raw_ssid, sizeof(raw_ssid), fp)) {
                size_t n = strlen(raw_ssid);
                while (n > 0 && (raw_ssid[n - 1] == '\n' || raw_ssid[n - 1] == '\r')) raw_ssid[--n] = '\0';
                if (n > 0) {
                    size_t un = unescape_nmcli_field(raw_ssid, out->net_name, sizeof(out->net_name));
                    out->net_name_len = (uint32_t)un;
                }
            }
            pclose(fp);
        }
    }
}

static void poll_audio(ZiuiSysStatus *out) {
    out->has_audio = false;
    out->audio_muted = false;
    out->audio_pct = 0;

    FILE *fp = popen("wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null", "r");
    if (!fp) return;
    char line[128];
    if (fgets(line, sizeof(line), fp)) {
        float vol = 0.0f;
        if (sscanf(line, "Volume: %f", &vol) == 1) {
            int pct = (int)(vol * 100.0f + 0.5f);
            if (pct < 0) pct = 0;
            if (pct > 150) pct = 150;
            out->has_audio = true;
            out->audio_pct = pct;
            out->audio_muted = (strstr(line, "[MUTED]") != NULL);
        }
    }
    pclose(fp);
}

static bool poll_wifi_enabled_sync(void) {
    if (!detect_wifi_hardware()) return false;
    FILE *fp = popen("nmcli -t radio wifi 2>/dev/null", "r");
    if (!fp) return false;
    char buf[32] = {0};
    bool enabled = false;
    if (fgets(buf, sizeof(buf), fp)) {
        enabled = (strncmp(buf, "enabled", 7) == 0);
    }
    pclose(fp);
    return enabled;
}

/* Lists visible Wi-Fi networks via nmcli (instant --rescan no, unescaped, deduplicated keeping strongest signal). */
static int32_t poll_wifi_list_sync(ZiuiWifiNet *out, int32_t max_count) {
    if (!out || max_count <= 0) return 0;
    FILE *fp = popen("nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID dev wifi list --rescan no 2>/dev/null", "r");
    if (!fp) return 0;

    int32_t count = 0;
    char line[256];
    while (count < max_count && fgets(line, sizeof(line), fp)) {
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = '\0';
        if (len == 0) continue;

        /* Format: IN-USE:SIGNAL:SECURITY:SSID (colons in SSID are escaped as \:) */
        char *c1 = strchr(line, ':');
        if (!c1) continue;
        *c1 = '\0';
        char *c2 = strchr(c1 + 1, ':');
        if (!c2) continue;
        *c2 = '\0';
        char *c3 = strchr(c2 + 1, ':');
        if (!c3) continue;
        *c3 = '\0';

        const char *f_use = line;
        const char *f_sig = c1 + 1;
        const char *f_sec = c2 + 1;
        const char *f_ssid = c3 + 1;
        if (f_ssid[0] == '\0') continue; /* Skip hidden/empty SSIDs */

        char ssid_unesc[64];
        size_t slen = unescape_nmcli_field(f_ssid, ssid_unesc, sizeof(ssid_unesc));
        if (slen == 0) continue;

        bool in_use = (f_use[0] == '*');
        int sig = atoi(f_sig);
        if (sig < 0) sig = 0;
        if (sig > 100) sig = 100;
        bool secured = (f_sec[0] != '\0' && strcmp(f_sec, "--") != 0);

        /* Deduplicate identical SSIDs (2.4/5GHz BSSIDs), preserving active status and strongest signal */
        bool dup = false;
        for (int32_t i = 0; i < count; ++i) {
            if (out[i].ssid_len == (uint32_t)slen && memcmp(out[i].ssid, ssid_unesc, slen) == 0) {
                if (in_use) {
                    out[i].in_use = true;
                    out[i].signal = sig;
                } else if (!out[i].in_use && sig > out[i].signal) {
                    out[i].signal = sig;
                }
                if (secured) out[i].secured = true;
                dup = true;
                break;
            }
        }
        if (dup) continue;

        ZiuiWifiNet *dst = &out[count];
        memset(dst, 0, sizeof(*dst));
        dst->in_use = in_use;
        dst->signal = sig;
        dst->secured = secured;
        memcpy(dst->ssid, ssid_unesc, slen + 1);
        dst->ssid_len = (uint32_t)slen;
        count++;
    }
    pclose(fp);
    return count;
}

static void run_cmd_sync(const char *prog, char *const argv[]) {
    pid_t pid = fork();
    if (pid == 0) {
        signal(SIGCHLD, SIG_DFL);
        signal(SIGPIPE, SIG_DFL);
        int devnull = open("/dev/null", O_RDWR);
        if (devnull >= 0) {
            dup2(devnull, STDIN_FILENO);
            dup2(devnull, STDOUT_FILENO);
            dup2(devnull, STDERR_FILENO);
            if (devnull > 2) close(devnull);
        }
        close_inherited_fds(-1);
        execvp(prog, argv);
        _exit(127);
    } else if (pid > 0) {
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
}

static void notify_worker_done(int efd) {
    if (efd < 0) return;
    uint64_t one = 1;
    (void)write(efd, &one, sizeof(one));
}

static void *status_worker_main(void *arg) {
    (void)arg;
    for (;;) {
        pthread_mutex_lock(&g_sys_mu);
        while (!g_want_status && !g_want_wifi && !g_want_bt && g_pending_vol < 0 && g_pending_mute < 0) {
            pthread_cond_wait(&g_sys_cv, &g_sys_mu);
        }
        int32_t pending_vol = g_pending_vol;
        int8_t pending_mute = g_pending_mute;
        g_pending_vol = -1;
        g_pending_mute = -1;

        bool do_status = false;
        bool do_wifi = false;
        bool do_bt = false;
        uint32_t seq_before = g_audio_cmd_seq;
        if (pending_vol < 0 && pending_mute < 0) {
            do_status = g_want_status;
            do_wifi = g_want_wifi;
            do_bt = g_want_bt;
            g_want_status = false;
            g_want_wifi = false;
            g_want_bt = false;
        }
        int efd = atomic_load(&g_worker_efd);
        pthread_mutex_unlock(&g_sys_mu);

        if (pending_vol >= 0) {
            char arg_vol[16];
            snprintf(arg_vol, sizeof(arg_vol), "%d%%", pending_vol);
            char *const argv[] = { "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", arg_vol, NULL };
            run_cmd_sync("wpctl", argv);
        }
        if (pending_mute >= 0) {
            char *const argv[] = { "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", pending_mute ? "1" : "0", NULL };
            run_cmd_sync("wpctl", argv);
        }
        if (pending_vol >= 0 || pending_mute >= 0) {
            // Re-check queue immediately so rapid slider drags coalesce before any status read.
            continue;
        }

        if (do_status) {
            ZiuiSysStatus st = {0};
            poll_battery(&st);
            poll_network(&st);
            poll_audio(&st);
            ZiuiBtStatus bt_st = {0};
            ZiuiBtDevice bt_devs[ZIUI_BT_CACHE_CAP];
            int32_t bt_cnt = 0;
            ziui_bt_probe_sync(&bt_st, bt_devs, ZIUI_BT_CACHE_CAP, &bt_cnt);
            st.has_bluetooth_hw = bt_st.has_adapter;
            st.bluetooth_powered = bt_st.powered;
            st.bluetooth_connected_count = bt_st.connected_count;
            pthread_mutex_lock(&g_sys_mu);
            if (g_audio_cmd_seq != seq_before) {
                // Keep optimistic audio state when a newer audio command arrived mid-poll.
                st.has_audio = g_cached_status.has_audio;
                st.audio_muted = g_cached_status.audio_muted;
                st.audio_pct = g_cached_status.audio_pct;
            }
            g_cached_status = st;
            g_cached_bt_status = bt_st;
            g_cached_bt_count = bt_cnt;
            if (bt_cnt > 0) memcpy(g_cached_bt_devs, bt_devs, (size_t)bt_cnt * sizeof(ZiuiBtDevice));
            g_worker_gen++;
            pthread_mutex_unlock(&g_sys_mu);
            notify_worker_done(efd);
            do_bt = false;
        }

        if (do_bt) {
            ZiuiBtStatus bt_st = {0};
            ZiuiBtDevice bt_devs[ZIUI_BT_CACHE_CAP];
            int32_t bt_cnt = 0;
            ziui_bt_probe_sync(&bt_st, bt_devs, ZIUI_BT_CACHE_CAP, &bt_cnt);
            pthread_mutex_lock(&g_sys_mu);
            g_cached_bt_status = bt_st;
            g_cached_bt_count = bt_cnt;
            if (bt_cnt > 0) memcpy(g_cached_bt_devs, bt_devs, (size_t)bt_cnt * sizeof(ZiuiBtDevice));
            g_cached_status.has_bluetooth_hw = bt_st.has_adapter;
            g_cached_status.bluetooth_powered = bt_st.powered;
            g_cached_status.bluetooth_connected_count = bt_st.connected_count;
            g_worker_gen++;
            pthread_mutex_unlock(&g_sys_mu);
            notify_worker_done(efd);
        }

        if (do_wifi) {
            bool en = poll_wifi_enabled_sync();
            ZiuiWifiNet nets[ZIUI_WIFI_CACHE_CAP];
            int32_t cnt = en ? poll_wifi_list_sync(nets, ZIUI_WIFI_CACHE_CAP) : 0;
            pthread_mutex_lock(&g_sys_mu);
            g_cached_wifi_enabled = en;
            g_cached_wifi_count = cnt;
            if (cnt > 0) memcpy(g_cached_wifi_nets, nets, (size_t)cnt * sizeof(ZiuiWifiNet));
            g_worker_gen++;
            pthread_mutex_unlock(&g_sys_mu);
            notify_worker_done(efd);
        }
    }
    return NULL;
}

static void ensure_worker_started_locked(void) {
    if (g_worker_started) return;
    signal(SIGPIPE, SIG_IGN);
    if (atomic_load(&g_worker_efd) < 0) {
        int efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
        if (efd >= 0) atomic_store(&g_worker_efd, efd);
    }
    pthread_t tid;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&tid, &attr, status_worker_main, NULL) == 0) {
        g_worker_started = true;
    }
    pthread_attr_destroy(&attr);
}

/* Non-blocking: copies latest cached snapshot; when trigger_refresh is true, wakes background worker. */
void ziui_sys_poll_status(ZiuiSysStatus *out, bool trigger_refresh) {
    if (!out) return;
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    *out = g_cached_status;
    if (trigger_refresh) {
        g_want_status = true;
        pthread_cond_signal(&g_sys_cv);
    }
    pthread_mutex_unlock(&g_sys_mu);
}

uint32_t ziui_sys_worker_gen(void) {
    pthread_mutex_lock(&g_sys_mu);
    uint32_t gen = g_worker_gen;
    pthread_mutex_unlock(&g_sys_mu);
    return gen;
}

int32_t ziui_sys_worker_fd(void) {
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    int32_t fd = atomic_load(&g_worker_efd);
    pthread_mutex_unlock(&g_sys_mu);
    return fd;
}

void ziui_sys_worker_drain(void) {
    int fd = atomic_load(&g_worker_efd);
    if (fd < 0) return;
    uint64_t val = 0;
    while (read(fd, &val, sizeof(val)) > 0) {}
}

static void secure_zero_mem(void *p, size_t n) {
    volatile unsigned char *v = (volatile unsigned char *)p;
    while (n--) *v++ = 0;
}

static void spawn_detached_exec(const char *prog, char *const argv[]) {
    pid_t pid = fork();
    if (pid == 0) {
        pid_t grand = fork();
        if (grand == 0) {
            setsid();
            signal(SIGCHLD, SIG_DFL);
            signal(SIGPIPE, SIG_DFL);
            close_inherited_fds(-1);
            execvp(prog, argv);
            _exit(127);
        }
        _exit(grand < 0 ? 1 : 0);
    } else if (pid > 0) {
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
}

void ziui_sys_set_volume(int32_t percent) {
    if (percent < 0) percent = 0;
    if (percent > 150) percent = 150;
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    g_cached_status.has_audio = true;
    g_cached_status.audio_muted = false;
    g_cached_status.audio_pct = percent;
    g_pending_vol = percent;
    g_pending_mute = 0;
    g_audio_cmd_seq++;
    g_want_status = true;
    pthread_cond_signal(&g_sys_cv);
    pthread_mutex_unlock(&g_sys_mu);
}

void ziui_sys_toggle_mute(void) {
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    g_cached_status.has_audio = true;
    g_cached_status.audio_muted = !g_cached_status.audio_muted;
    g_pending_mute = g_cached_status.audio_muted ? 1 : 0;
    g_audio_cmd_seq++;
    g_want_status = true;
    pthread_cond_signal(&g_sys_cv);
    pthread_mutex_unlock(&g_sys_mu);
}

static bool read_long_file(const char *path, long *out_val) {
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    long v = 0;
    bool ok = (fscanf(fp, "%ld", &v) == 1);
    fclose(fp);
    if (ok && out_val) *out_val = v;
    return ok;
}

bool ziui_sys_adjust_brightness(int32_t delta_pct, int32_t *out_pct) {
    DIR *d = opendir("/sys/class/backlight");
    if (!d) return false;
    char dev_name[128] = {0};
    char fallback_name[128] = {0};
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.') continue;
        if (fallback_name[0] == '\0') {
            snprintf(fallback_name, sizeof(fallback_name), "%s", ent->d_name);
        }
        char type_path[256];
        snprintf(type_path, sizeof(type_path), "/sys/class/backlight/%s/type", ent->d_name);
        FILE *tf = fopen(type_path, "r");
        if (tf) {
            char tbuf[32] = {0};
            if (fgets(tbuf, sizeof(tbuf), tf) && strncmp(tbuf, "raw", 3) == 0) {
                snprintf(dev_name, sizeof(dev_name), "%s", ent->d_name);
                fclose(tf);
                break;
            }
            fclose(tf);
        }
    }
    closedir(d);
    if (dev_name[0] == '\0') {
        snprintf(dev_name, sizeof(dev_name), "%s", fallback_name);
    }
    if (dev_name[0] == '\0') return false;

    char cur_path[256];
    char max_path[256];
    snprintf(cur_path, sizeof(cur_path), "/sys/class/backlight/%s/brightness", dev_name);
    snprintf(max_path, sizeof(max_path), "/sys/class/backlight/%s/max_brightness", dev_name);

    long cur = 0, max_v = 0;
    if (!read_long_file(cur_path, &cur) || !read_long_file(max_path, &max_v) || max_v <= 0) {
        return false;
    }

    int32_t cur_pct = (int32_t)((cur * 100 + max_v / 2) / max_v);
    int32_t next_pct = cur_pct + delta_pct;
    if (next_pct < 5) next_pct = 5;
    if (next_pct > 100) next_pct = 100;

    long target = (max_v * (long)next_pct + 50) / 100;
    if (target < 1) target = 1;
    if (target > max_v) target = max_v;

    FILE *fp = fopen(cur_path, "w");
    if (fp) {
        fprintf(fp, "%ld\n", target);
        fclose(fp);
    } else {
        char arg[16];
        snprintf(arg, sizeof(arg), "%d%%", next_pct);
        char *const argv[] = { "brightnessctl", "-q", "set", arg, NULL };
        spawn_detached_exec("brightnessctl", argv);
    }

    if (out_pct) *out_pct = next_pct;
    return true;
}

bool ziui_wifi_is_enabled(bool trigger_refresh) {
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    bool en = g_cached_wifi_enabled;
    if (trigger_refresh) {
        g_want_wifi = true;
        pthread_cond_signal(&g_sys_cv);
    }
    pthread_mutex_unlock(&g_sys_mu);
    return en;
}

void ziui_wifi_set_enabled(bool enabled) {
    char *const argv[] = { "nmcli", "radio", "wifi", enabled ? "on" : "off", NULL };
    spawn_detached_exec("nmcli", argv);
    pthread_mutex_lock(&g_sys_mu);
    g_cached_wifi_enabled = enabled;
    if (!enabled) g_cached_wifi_count = 0;
    g_want_wifi = true;
    pthread_cond_signal(&g_sys_cv);
    pthread_mutex_unlock(&g_sys_mu);
}

void ziui_wifi_trigger_rescan(void) {
    char *const argv[] = { "nmcli", "dev", "wifi", "rescan", NULL };
    spawn_detached_exec("nmcli", argv);
    pthread_mutex_lock(&g_sys_mu);
    g_want_wifi = true;
    pthread_cond_signal(&g_sys_cv);
    pthread_mutex_unlock(&g_sys_mu);
}

int32_t ziui_wifi_list(ZiuiWifiNet *out, int32_t max_count, bool trigger_refresh) {
    if (!out || max_count <= 0) return 0;
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    int32_t n = g_cached_wifi_count;
    if (n > max_count) n = max_count;
    if (n > 0) memcpy(out, g_cached_wifi_nets, (size_t)n * sizeof(ZiuiWifiNet));
    if (trigger_refresh) {
        g_want_wifi = true;
        pthread_cond_signal(&g_sys_cv);
    }
    pthread_mutex_unlock(&g_sys_mu);
    return n;
}

void ziui_wifi_connect(const char *ssid, size_t ssid_len, const char *password, size_t pwd_len) {
    if (!ssid || ssid_len == 0) return;
    /* Reject option-like SSIDs and control characters to prevent nmcli CLI flag injection */
    if (ssid[0] == '-') return;
    size_t sl = ssid_len < 64 ? ssid_len : 64;
    char ssid_buf[65];
    for (size_t i = 0; i < sl; ++i) {
        if ((unsigned char)ssid[i] < 0x20) return;
        ssid_buf[i] = ssid[i];
    }
    ssid_buf[sl] = '\0';

    size_t pl = (password && pwd_len > 0) ? (pwd_len < 128 ? pwd_len : 128) : 0;
    char pwd_buf[130];
    if (pl > 0) {
        for (size_t i = 0; i < pl; ++i) {
            if (password[i] == '\n' || password[i] == '\r' || password[i] == '\0') return;
            pwd_buf[i] = password[i];
        }
        pwd_buf[pl] = '\n';
        pwd_buf[pl + 1] = '\0';
    }

    if (pl > 0) {
        /* Feed password over stdin pipe via `nmcli --ask` so plaintext never appears in /proc/<pid>/cmdline */
        int pipefd[2];
        if (pipe(pipefd) != 0) {
            memset(pwd_buf, 0, sizeof(pwd_buf));
            return;
        }
        pid_t pid = fork();
        if (pid == 0) {
            pid_t grand = fork();
            if (grand == 0) {
                setsid();
                signal(SIGCHLD, SIG_DFL);
                signal(SIGPIPE, SIG_DFL);
                close(pipefd[1]);
                dup2(pipefd[0], STDIN_FILENO);
                if (pipefd[0] != STDIN_FILENO) close(pipefd[0]);
                close_inherited_fds(-1);
                execlp("nmcli", "nmcli", "--ask", "dev", "wifi", "connect", ssid_buf, (char *)NULL);
                _exit(127);
            }
            _exit(grand < 0 ? 1 : 0);
        }
        close(pipefd[0]);
        if (pid > 0) {
            (void)write(pipefd[1], pwd_buf, pl + 1);
        }
        close(pipefd[1]);
        if (pid > 0) {
            int status = 0;
            while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        }
        secure_zero_mem(pwd_buf, sizeof(pwd_buf));
    } else {
        char *const argv[] = { "nmcli", "dev", "wifi", "connect", ssid_buf, NULL };
        spawn_detached_exec("nmcli", argv);
    }
}

void ziui_sys_request_bt_refresh(void) {
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    g_want_bt = true;
    pthread_cond_signal(&g_sys_cv);
    pthread_mutex_unlock(&g_sys_mu);
}

void ziui_bt_poll_status(ZiuiBtStatus *out, bool trigger_refresh) {
    if (!out) return;
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    *out = g_cached_bt_status;
    if (trigger_refresh) {
        g_want_bt = true;
        pthread_cond_signal(&g_sys_cv);
    }
    pthread_mutex_unlock(&g_sys_mu);
}

int32_t ziui_bt_list(ZiuiBtDevice *out, int32_t max_count, bool trigger_refresh) {
    if (!out || max_count <= 0) return 0;
    pthread_mutex_lock(&g_sys_mu);
    ensure_worker_started_locked();
    int32_t n = g_cached_bt_count;
    if (n > max_count) n = max_count;
    if (n > 0) memcpy(out, g_cached_bt_devs, (size_t)n * sizeof(ZiuiBtDevice));
    if (trigger_refresh) {
        g_want_bt = true;
        pthread_cond_signal(&g_sys_cv);
    }
    pthread_mutex_unlock(&g_sys_mu);
    return n;
}
