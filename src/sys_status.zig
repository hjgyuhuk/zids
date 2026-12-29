const std = @import("std");
const ziui = @import("ziui");
const builtin = @import("builtin");
const style = ziui.style;
const icon_atlas = @import("icon_atlas.zig");

pub const max_tray_items: usize = 16;
pub const max_tray_menu_items: usize = 32;
pub const max_wifi_nets: usize = 32;
pub const max_bt_devices: usize = 32;

pub const BtDevice = struct {
    connected: bool = false,
    paired: bool = false,
    trusted: bool = false,
    rssi: i32 = 0,
    battery_pct: i32 = -1,
    path_buf: [96]u8 = undefined,
    path_len: u8 = 0,
    addr_buf: [24]u8 = undefined,
    addr_len: u8 = 0,
    name_buf: [64]u8 = undefined,
    name_len: u8 = 0,
    icon_buf: [32]u8 = undefined,
    icon_len: u8 = 0,

    pub fn pathSlice(self: *const BtDevice) []const u8 {
        return self.path_buf[0..self.path_len];
    }

    pub fn addrSlice(self: *const BtDevice) []const u8 {
        return self.addr_buf[0..self.addr_len];
    }

    pub fn nameSlice(self: *const BtDevice) []const u8 {
        if (self.name_len > 0) return self.name_buf[0..self.name_len];
        return self.addrSlice();
    }

    pub fn iconSlice(self: *const BtDevice) []const u8 {
        return self.icon_buf[0..self.icon_len];
    }
};

pub const TrayMenuItem = struct {
    id: i32 = 0,
    enabled: bool = true,
    is_separator: bool = false,
    checked: bool = false,
    label_buf: [96]u8 = undefined,
    label_len: u8 = 0,

    pub fn labelSlice(self: *const TrayMenuItem) []const u8 {
        return self.label_buf[0..self.label_len];
    }
};

pub const WifiNetwork = struct {
    in_use: bool = false,
    secured: bool = false,
    signal: i32 = 0,
    ssid_buf: [64]u8 = undefined,
    ssid_len: u8 = 0,

    pub fn ssidSlice(self: *const WifiNetwork) []const u8 {
        return self.ssid_buf[0..self.ssid_len];
    }
};

pub const NetKind = enum(i32) {
    offline = 0,
    wifi = 1,
    ethernet = 2,
};

pub const TrayItem = struct {
    title_buf: [96]u8 = undefined,
    title_len: u8 = 0,
    id_buf: [96]u8 = undefined,
    id_len: u8 = 0,
    icon_region: ?icon_atlas.IconRegion = null,

    pub fn titleSlice(self: *const TrayItem) []const u8 {
        return self.title_buf[0..self.title_len];
    }

    pub fn idSlice(self: *const TrayItem) []const u8 {
        return self.id_buf[0..self.id_len];
    }

    pub fn initialByte(self: *const TrayItem) u8 {
        const s = if (self.title_len > 0) self.titleSlice() else self.idSlice();
        if (s.len == 0) return '*';
        const ch = s[0];
        if (ch >= 'a' and ch <= 'z') return ch - 32;
        if (ch >= 33 and ch <= 126) return ch;
        return '*';
    }
};

const ZiuiSysStatus = extern struct {
    has_battery: bool,
    battery_charging: bool,
    battery_pct: i32,
    net_kind: i32,
    has_wifi_hw: bool,
    net_name_len: u32,
    net_name: [64]u8,
    has_audio: bool,
    audio_muted: bool,
    audio_pct: i32,
    has_bluetooth_hw: bool,
    bluetooth_powered: bool,
    bluetooth_connected_count: i32,
};

const ZiuiBtStatus = extern struct {
    service_active: bool,
    has_adapter: bool,
    powered: bool,
    discovering: bool,
    connected_count: i32,
    adapter_path_len: u32,
    adapter_path: [64]u8,
    adapter_name_len: u32,
    adapter_name: [64]u8,
};

const ZiuiBtDevice = extern struct {
    connected: bool,
    paired: bool,
    trusted: bool,
    rssi: i32,
    battery_pct: i32,
    path_len: u32,
    path: [96]u8,
    addr_len: u32,
    addr: [24]u8,
    name_len: u32,
    name: [64]u8,
    icon_len: u32,
    icon: [32]u8,
};

const ZiuiTrayItemView = extern struct {
    title_len: u32,
    title: [96]u8,
    id_len: u32,
    id: [96]u8,
};

const ZiuiTrayMenuItem = extern struct {
    id: i32,
    enabled: bool,
    is_separator: bool,
    checked: bool,
    label_len: u32,
    label: [96]u8,
};

const ZiuiWifiNet = extern struct {
    in_use: bool,
    secured: bool,
    signal: i32,
    ssid_len: u32,
    ssid: [64]u8,
};

pub const NotifEventRaw = extern struct {
    kind: u8 = 0, // 1 = notify, 2 = close
    urgency: u8 = 1, // 0 = low, 1 = normal, 2 = critical
    pad: u16 = 0,
    id: u32 = 0,
    expire_ms: i32 = -1,
    app_len: u32 = 0,
    summary_len: u32 = 0,
    body_len: u32 = 0,
    app: [64]u8 = @splat(0),
    summary: [96]u8 = @splat(0),
    body: [192]u8 = @splat(0),

    pub fn appSlice(self: *const NotifEventRaw) []const u8 {
        return self.app[0..@min(self.app_len, self.app.len)];
    }

    pub fn summarySlice(self: *const NotifEventRaw) []const u8 {
        return self.summary[0..@min(self.summary_len, self.summary.len)];
    }

    pub fn bodySlice(self: *const NotifEventRaw) []const u8 {
        return self.body[0..@min(self.body_len, self.body.len)];
    }
};

const linux_ffi = if (builtin.target.os.tag == .linux) struct {
    extern fn ziui_sys_poll_status(out: *ZiuiSysStatus, trigger_refresh: bool) void;
    extern fn ziui_sys_worker_gen() u32;
    extern fn ziui_sys_worker_fd() i32;
    extern fn ziui_sys_worker_drain() void;
    extern fn ziui_sys_set_volume(percent: i32) void;
    extern fn ziui_sys_toggle_mute() void;
    extern fn ziui_sys_adjust_brightness(delta_pct: i32, out_pct: *i32) bool;
    extern fn ziui_wifi_is_enabled(trigger_refresh: bool) bool;
    extern fn ziui_wifi_set_enabled(enabled: bool) void;
    extern fn ziui_wifi_trigger_rescan() void;
    extern fn ziui_wifi_list(out: [*]ZiuiWifiNet, max_count: i32, trigger_refresh: bool) i32;
    extern fn ziui_wifi_connect(ssid: [*]const u8, ssid_len: usize, pwd: [*]const u8, pwd_len: usize) void;

    extern fn ziui_bt_poll_status(out: *ZiuiBtStatus, trigger_refresh: bool) void;
    extern fn ziui_bt_list(out: [*]ZiuiBtDevice, max_count: i32, trigger_refresh: bool) i32;
    extern fn ziui_bt_set_powered(powered: bool) void;
    extern fn ziui_bt_set_discovery(enable: bool) void;
    extern fn ziui_bt_device_op(dev_path: [*]const u8, path_len: usize, op: i32) void;
    extern fn ziui_bt_is_busy() bool;
    extern fn ziui_bt_last_error(out_buf: [*]u8, cap: usize) u32;

    extern fn ziui_sni_init() bool;
    extern fn ziui_sni_shutdown() void;
    extern fn ziui_sni_get_fd() i32;
    extern fn ziui_sni_timeout_ms() i32;
    extern fn ziui_sni_dispatch() bool;
    extern fn ziui_sni_count() i32;
    extern fn ziui_sni_get_item(idx: i32, out: *ZiuiTrayItemView) bool;
    extern fn ziui_sni_get_icon(idx: i32, out_key: *u64, out_gen: *u32, out_w: *i32, out_h: *i32, out_rgba: *?[*]const u8) bool;
    extern fn ziui_sni_activate(idx: i32, x: i32, y: i32) void;
    extern fn ziui_sni_context_menu(idx: i32, x: i32, y: i32) void;
    extern fn ziui_sni_request_menu_async(idx: i32) bool;
    extern fn ziui_sni_cancel_menu_request() void;
    extern fn ziui_sni_take_menu_ready(out: [*]ZiuiTrayMenuItem, max_items: i32, out_tray_idx: *i32, out_fallback: *bool) i32;
    extern fn ziui_sni_menu_click(item_id: i32) void;
    extern fn ziui_notif_pop_event(out: *NotifEventRaw) bool;
    extern fn ziui_notif_emit_closed(id: u32, reason: u32) void;
} else struct {};

const TrayIconCacheEntry = struct {
    key: u64 = 0,
    gen: u32 = 0,
};

pub const SysStatus = struct {
    has_battery: bool = false,
    battery_charging: bool = false,
    battery_pct: i32 = 0,

    net_kind: NetKind = .offline,
    has_wifi_hw: bool = false,
    net_name_buf: [64]u8 = undefined,
    net_name_len: u8 = 0,

    has_audio: bool = false,
    audio_muted: bool = false,
    audio_pct: i32 = 50,

    tray_items: [max_tray_items]TrayItem = @splat(.{}),
    tray_count: usize = 0,
    tray_icon_cache: [max_tray_items]TrayIconCacheEntry = @splat(.{}),
    tray_icon_cache_len: usize = 0,

    tray_menu_title_buf: [96]u8 = undefined,
    tray_menu_title_len: u8 = 0,
    tray_menu_items: [max_tray_menu_items]TrayMenuItem = @splat(.{}),
    tray_menu_count: usize = 0,

    wifi_enabled: bool = true,
    wifi_nets: [max_wifi_nets]WifiNetwork = @splat(.{}),
    wifi_count: usize = 0,

    bt_service_active: bool = false,
    has_bluetooth_hw: bool = false,
    bt_powered: bool = false,
    bt_discovering: bool = false,
    bt_connected_count: i32 = 0,
    bt_busy: bool = false,
    bt_adapter_name_buf: [64]u8 = undefined,
    bt_adapter_name_len: u8 = 0,
    bt_last_err_buf: [96]u8 = undefined,
    bt_last_err_len: u8 = 0,
    bt_devices: [max_bt_devices]BtDevice = @splat(.{}),
    bt_count: usize = 0,

    pub fn btAdapterNameSlice(self: *const SysStatus) []const u8 {
        return self.bt_adapter_name_buf[0..self.bt_adapter_name_len];
    }

    pub fn btLastErrorSlice(self: *const SysStatus) []const u8 {
        return self.bt_last_err_buf[0..self.bt_last_err_len];
    }

    pub fn trayMenuTitleSlice(self: *const SysStatus) []const u8 {
        return self.tray_menu_title_buf[0..self.tray_menu_title_len];
    }

    pub fn netNameSlice(self: *const SysStatus) []const u8 {
        return self.net_name_buf[0..self.net_name_len];
    }

    pub fn formatAudioShort(self: *const SysStatus, buf: []u8) []const u8 {
        if (!self.has_audio) return "";
        if (self.audio_muted) return "Mute";
        return style.formatLabel(buf, "Vol {d}%", .{self.audio_pct}, "Vol");
    }

    pub fn formatNetShort(self: *const SysStatus) []const u8 {
        return switch (self.net_kind) {
            .offline => "Off",
            .wifi => "WiFi",
            .ethernet => "Eth",
        };
    }

    pub fn formatBatteryShort(self: *const SysStatus, buf: []u8) []const u8 {
        if (!self.has_battery) return "";
        if (self.battery_charging) {
            return style.formatLabel(buf, "Bat {d}%+", .{self.battery_pct}, "Bat+");
        }
        return style.formatLabel(buf, "Bat {d}%", .{self.battery_pct}, "Bat");
    }

    pub fn refreshSystem(self: *SysStatus) bool {
        return self.refreshSystemWith(true);
    }

    pub fn refreshSystemWith(self: *SysStatus, trigger_refresh: bool) bool {
        if (builtin.target.os.tag != .linux) return false;
        var raw: ZiuiSysStatus = undefined;
        linux_ffi.ziui_sys_poll_status(&raw, trigger_refresh);

        const next_net: NetKind = switch (raw.net_kind) {
            1 => .wifi,
            2 => .ethernet,
            else => .offline,
        };
        const n_net: usize = @min(raw.net_name_len, self.net_name_buf.len);
        const changed = (self.has_battery != raw.has_battery or
            self.battery_charging != raw.battery_charging or
            self.battery_pct != raw.battery_pct or
            self.net_kind != next_net or
            self.has_wifi_hw != raw.has_wifi_hw or
            self.net_name_len != n_net or
            !std.mem.eql(u8, self.net_name_buf[0..self.net_name_len], raw.net_name[0..n_net]) or
            self.has_audio != raw.has_audio or
            self.audio_muted != raw.audio_muted or
            self.audio_pct != raw.audio_pct or
            self.has_bluetooth_hw != raw.has_bluetooth_hw or
            self.bt_powered != raw.bluetooth_powered or
            self.bt_connected_count != raw.bluetooth_connected_count);

        self.has_battery = raw.has_battery;
        self.battery_charging = raw.battery_charging;
        self.battery_pct = raw.battery_pct;
        self.net_kind = next_net;
        self.has_wifi_hw = raw.has_wifi_hw;
        @memcpy(self.net_name_buf[0..n_net], raw.net_name[0..n_net]);
        self.net_name_len = @intCast(n_net);
        self.has_audio = raw.has_audio;
        self.audio_muted = raw.audio_muted;
        self.audio_pct = raw.audio_pct;
        self.has_bluetooth_hw = raw.has_bluetooth_hw;
        self.bt_powered = raw.bluetooth_powered;
        self.bt_connected_count = raw.bluetooth_connected_count;
        return changed;
    }

    pub fn refreshBluetooth(self: *SysStatus) void {
        self.refreshBluetoothWith(true);
    }

    pub fn refreshBluetoothWith(self: *SysStatus, trigger_refresh: bool) void {
        if (builtin.target.os.tag != .linux) return;
        var st: ZiuiBtStatus = undefined;
        linux_ffi.ziui_bt_poll_status(&st, trigger_refresh);
        self.bt_service_active = st.service_active;
        self.has_bluetooth_hw = st.has_adapter;
        self.bt_powered = st.powered;
        self.bt_discovering = st.discovering;
        self.bt_connected_count = st.connected_count;
        self.bt_busy = linux_ffi.ziui_bt_is_busy();
        const an: usize = @min(st.adapter_name_len, self.bt_adapter_name_buf.len);
        @memcpy(self.bt_adapter_name_buf[0..an], st.adapter_name[0..an]);
        self.bt_adapter_name_len = @intCast(an);
        const err_len = linux_ffi.ziui_bt_last_error(&self.bt_last_err_buf, self.bt_last_err_buf.len);
        self.bt_last_err_len = @intCast(@min(err_len, self.bt_last_err_buf.len));

        self.bt_count = 0;
        if (!self.has_bluetooth_hw) return;
        var raw: [max_bt_devices]ZiuiBtDevice = undefined;
        const n_i32 = linux_ffi.ziui_bt_list(&raw, @intCast(max_bt_devices), false);
        const n: usize = @min(@as(usize, @intCast(@max(0, n_i32))), max_bt_devices);
        for (0..n) |i| {
            var item: BtDevice = .{
                .connected = raw[i].connected,
                .paired = raw[i].paired,
                .trusted = raw[i].trusted,
                .rssi = raw[i].rssi,
                .battery_pct = raw[i].battery_pct,
            };
            const pl: usize = @min(raw[i].path_len, item.path_buf.len);
            @memcpy(item.path_buf[0..pl], raw[i].path[0..pl]);
            item.path_len = @intCast(pl);
            const al: usize = @min(raw[i].addr_len, item.addr_buf.len);
            @memcpy(item.addr_buf[0..al], raw[i].addr[0..al]);
            item.addr_len = @intCast(al);
            const nl: usize = @min(raw[i].name_len, item.name_buf.len);
            @memcpy(item.name_buf[0..nl], raw[i].name[0..nl]);
            item.name_len = @intCast(nl);
            const il: usize = @min(raw[i].icon_len, item.icon_buf.len);
            @memcpy(item.icon_buf[0..il], raw[i].icon[0..il]);
            item.icon_len = @intCast(il);
            self.bt_devices[self.bt_count] = item;
            self.bt_count += 1;
        }
    }

    pub fn refreshWifi(self: *SysStatus) void {
        self.refreshWifiWith(true);
    }

    pub fn refreshWifiWith(self: *SysStatus, trigger_refresh: bool) void {
        if (builtin.target.os.tag != .linux) return;
        self.wifi_enabled = linux_ffi.ziui_wifi_is_enabled(trigger_refresh);
        self.wifi_count = 0;
        if (!self.wifi_enabled) return;
        var raw: [max_wifi_nets]ZiuiWifiNet = undefined;
        const n_i32 = linux_ffi.ziui_wifi_list(&raw, @intCast(max_wifi_nets), trigger_refresh);
        const n: usize = @min(@as(usize, @intCast(@max(0, n_i32))), max_wifi_nets);
        for (0..n) |i| {
            var item: WifiNetwork = .{
                .in_use = raw[i].in_use,
                .secured = raw[i].secured,
                .signal = raw[i].signal,
            };
            const sl: usize = @min(raw[i].ssid_len, item.ssid_buf.len);
            @memcpy(item.ssid_buf[0..sl], raw[i].ssid[0..sl]);
            item.ssid_len = @intCast(sl);
            self.wifi_nets[self.wifi_count] = item;
            self.wifi_count += 1;
        }
    }

    pub fn refreshTray(self: *SysStatus) void {
        self.tray_count = 0;
        if (builtin.target.os.tag != .linux) return;
        const total = linux_ffi.ziui_sni_count();
        const n: usize = @min(@as(usize, @intCast(@max(0, total))), max_tray_items);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            var view: ZiuiTrayItemView = undefined;
            if (linux_ffi.ziui_sni_get_item(@intCast(i), &view)) {
                var item: TrayItem = .{};
                const tl: usize = @min(view.title_len, item.title_buf.len);
                const il: usize = @min(view.id_len, item.id_buf.len);
                @memcpy(item.title_buf[0..tl], view.title[0..tl]);
                item.title_len = @intCast(tl);
                @memcpy(item.id_buf[0..il], view.id[0..il]);
                item.id_len = @intCast(il);
                self.tray_items[self.tray_count] = item;
                self.tray_count += 1;
            }
        }
    }

    pub fn syncTrayIcons(self: *SysStatus, atlas: *icon_atlas.IconAtlas) void {
        if (builtin.target.os.tag != .linux) return;
        var next_cache: [max_tray_items]TrayIconCacheEntry = @splat(.{});
        var next_cache_len: usize = 0;

        for (0..self.tray_count) |i| {
            self.tray_items[i].icon_region = null;
            var key: u64 = 0;
            var gen: u32 = 0;
            var w: i32 = 0;
            var h: i32 = 0;
            var rgba_ptr: ?[*]const u8 = null;
            if (!linux_ffi.ziui_sni_get_icon(@intCast(i), &key, &gen, &w, &h, &rgba_ptr)) continue;

            var unchanged = false;
            for (self.tray_icon_cache[0..self.tray_icon_cache_len]) |entry| {
                if (entry.key == key and entry.gen == gen) {
                    unchanged = true;
                    break;
                }
            }

            if (unchanged) {
                if (atlas.lookup(key)) |existing| {
                    self.tray_items[i].icon_region = existing;
                    if (next_cache_len < max_tray_items) {
                        next_cache[next_cache_len] = .{ .key = key, .gen = gen };
                        next_cache_len += 1;
                    }
                    continue;
                }
            }

            const ptr = rgba_ptr orelse continue;
            if (w <= 0 or h <= 0 or w > 256 or h > 256) continue;
            const byte_len: usize = @intCast(w * h * 4);
            if (atlas.upsertRgba(key, w, h, ptr[0..byte_len])) |reg| {
                self.tray_items[i].icon_region = reg;
                if (next_cache_len < max_tray_items) {
                    next_cache[next_cache_len] = .{ .key = key, .gen = gen };
                    next_cache_len += 1;
                }
            }
        }

        self.tray_icon_cache = next_cache;
        self.tray_icon_cache_len = next_cache_len;
    }

    pub const TrayMenuReady = struct {
        tray_idx: usize,
        item_count: usize,
        fallback_context: bool,
    };

    pub fn requestTrayMenuAsync(self: *SysStatus, tray_idx: usize) bool {
        self.tray_menu_count = 0;
        self.tray_menu_title_len = 0;
        if (tray_idx < self.tray_count) {
            const title = self.tray_items[tray_idx].titleSlice();
            const n = @min(title.len, self.tray_menu_title_buf.len);
            @memcpy(self.tray_menu_title_buf[0..n], title[0..n]);
            self.tray_menu_title_len = @intCast(n);
        }
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_sni_request_menu_async(@intCast(tray_idx));
    }

    pub fn takeReadyTrayMenu(self: *SysStatus) ?TrayMenuReady {
        if (builtin.target.os.tag != .linux) return null;
        var raw: [max_tray_menu_items]ZiuiTrayMenuItem = undefined;
        var tray_idx_i32: i32 = 0;
        var fallback = false;
        const n_i32 = linux_ffi.ziui_sni_take_menu_ready(&raw, @intCast(max_tray_menu_items), &tray_idx_i32, &fallback);
        if (n_i32 < 0) return null;

        self.tray_menu_count = 0;
        const n: usize = @min(@as(usize, @intCast(n_i32)), max_tray_menu_items);
        for (0..n) |i| {
            var item: TrayMenuItem = .{
                .id = raw[i].id,
                .enabled = raw[i].enabled,
                .is_separator = raw[i].is_separator,
                .checked = raw[i].checked,
            };
            const ll: usize = @min(raw[i].label_len, item.label_buf.len);
            @memcpy(item.label_buf[0..ll], raw[i].label[0..ll]);
            item.label_len = @intCast(ll);
            self.tray_menu_items[self.tray_menu_count] = item;
            self.tray_menu_count += 1;
        }
        return .{
            .tray_idx = @intCast(@max(0, tray_idx_i32)),
            .item_count = self.tray_menu_count,
            .fallback_context = fallback,
        };
    }
};

pub fn sniInit() bool {
    if (builtin.target.os.tag != .linux) return false;
    return linux_ffi.ziui_sni_init();
}

pub fn sniShutdown() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sni_shutdown();
}

pub fn sniFd() i32 {
    if (builtin.target.os.tag != .linux) return -1;
    return linux_ffi.ziui_sni_get_fd();
}

pub fn sniTimeoutMs() ?i32 {
    if (builtin.target.os.tag != .linux) return null;
    const ms = linux_ffi.ziui_sni_timeout_ms();
    return if (ms >= 0) ms else null;
}

pub fn sniDispatch() bool {
    if (builtin.target.os.tag != .linux) return false;
    return linux_ffi.ziui_sni_dispatch();
}

pub fn setVolume(percent: i32) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sys_set_volume(percent);
}

pub fn workerGen() u32 {
    if (builtin.target.os.tag != .linux) return 0;
    return linux_ffi.ziui_sys_worker_gen();
}

pub fn workerFd() i32 {
    if (builtin.target.os.tag != .linux) return -1;
    return linux_ffi.ziui_sys_worker_fd();
}

pub fn workerDrain() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sys_worker_drain();
}

pub fn cancelTrayMenuRequest() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sni_cancel_menu_request();
}

pub fn toggleMute() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sys_toggle_mute();
}

pub fn adjustBrightness(delta_pct: i32) ?i32 {
    if (builtin.target.os.tag != .linux) return null;
    var pct: i32 = 0;
    if (linux_ffi.ziui_sys_adjust_brightness(delta_pct, &pct)) return pct;
    return null;
}

pub fn popNotifEvent() ?NotifEventRaw {
    if (builtin.target.os.tag != .linux) return null;
    var ev: NotifEventRaw = .{};
    if (linux_ffi.ziui_notif_pop_event(&ev)) return ev;
    return null;
}

pub fn emitNotifClosed(id: u32, reason: u32) void {
    if (builtin.target.os.tag == .linux and id != 0) {
        linux_ffi.ziui_notif_emit_closed(id, reason);
    }
}

pub fn setWifiEnabled(enabled: bool) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_wifi_set_enabled(enabled);
}

pub fn triggerWifiRescan() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_wifi_trigger_rescan();
}

pub fn connectWifi(ssid: []const u8, password: []const u8) void {
    if (builtin.target.os.tag == .linux and ssid.len > 0) {
        const empty: [1]u8 = .{0};
        const pwd_ptr: [*]const u8 = if (password.len > 0) password.ptr else &empty;
        linux_ffi.ziui_wifi_connect(ssid.ptr, ssid.len, pwd_ptr, password.len);
    }
}

pub fn setBluetoothPowered(powered: bool) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_bt_set_powered(powered);
}

pub fn setBluetoothDiscovery(enable: bool) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_bt_set_discovery(enable);
}

pub fn connectBluetoothDevice(dev_path: []const u8) void {
    if (builtin.target.os.tag == .linux and dev_path.len > 0) {
        linux_ffi.ziui_bt_device_op(dev_path.ptr, dev_path.len, 1);
    }
}

pub fn disconnectBluetoothDevice(dev_path: []const u8) void {
    if (builtin.target.os.tag == .linux and dev_path.len > 0) {
        linux_ffi.ziui_bt_device_op(dev_path.ptr, dev_path.len, 2);
    }
}

pub fn pairBluetoothDevice(dev_path: []const u8) void {
    if (builtin.target.os.tag == .linux and dev_path.len > 0) {
        linux_ffi.ziui_bt_device_op(dev_path.ptr, dev_path.len, 3);
    }
}

pub fn removeBluetoothDevice(dev_path: []const u8) void {
    if (builtin.target.os.tag == .linux and dev_path.len > 0) {
        linux_ffi.ziui_bt_device_op(dev_path.ptr, dev_path.len, 4);
    }
}

pub fn activateTray(idx: usize, x: i32, y: i32) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sni_activate(@intCast(idx), x, y);
}

pub fn contextMenuTray(idx: usize, x: i32, y: i32) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sni_context_menu(@intCast(idx), x, y);
}

pub fn clickTrayMenuItem(item_id: i32) void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_sni_menu_click(item_id);
}

test "SysStatus formats audio, network, and battery labels cleanly" {
    var st: SysStatus = .{
        .has_battery = true,
        .battery_charging = true,
        .battery_pct = 84,
        .net_kind = .wifi,
        .has_audio = true,
        .audio_muted = false,
        .audio_pct = 62,
    };
    var b1: [24]u8 = undefined;
    var b2: [24]u8 = undefined;
    try std.testing.expectEqualStrings("Vol 62%", st.formatAudioShort(&b1));
    try std.testing.expectEqualStrings("WiFi", st.formatNetShort());
    try std.testing.expectEqualStrings("Bat 84%+", st.formatBatteryShort(&b2));

    st.audio_muted = true;
    try std.testing.expectEqualStrings("Mute", st.formatAudioShort(&b1));
}
