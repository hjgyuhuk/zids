const std = @import("std");
const ziui = @import("ziui");
const ui = ziui.ui;
const style = ziui.style;
const sys_status = @import("sys_status.zig");
const wm_state = @import("wm_state.zig");
const notifications = @import("notifications.zig");

pub const audio_panel_w: i32 = 260;
pub const audio_panel_h: i32 = 132;
pub const bt_panel_w: i32 = 320;
pub const bt_panel_h: i32 = 380;
pub const wifi_panel_w: i32 = 320;
pub const wifi_panel_h: i32 = 380;
pub const battery_panel_w: i32 = 260;
pub const battery_panel_h: i32 = 116;
pub const notif_panel_w: i32 = 340;
pub const notif_panel_h: i32 = 400;
pub const tray_menu_w: i32 = 240;
pub const window_menu_w: i32 = 190;
pub const window_menu_h: i32 = 132;

pub fn trayMenuHeight(item_count: usize) i32 {
    const h: i32 = 52 + @as(i32, @intCast(item_count)) * 28;
    return std.math.clamp(h, 80, 380);
}

pub const StatusPanelState = struct {
    open_time: f32 = 0.0,
    vol_pct: i32 = 50,
    wifi_selected_ssid_buf: [64]u8 = @splat(0),
    wifi_selected_ssid_len: usize = 0,
    wifi_pwd_buf: [64]u8 = @splat(0),
    wifi_pwd_len: usize = 0,
    bt_selected_path_buf: [128]u8 = @splat(0),
    bt_selected_path_len: usize = 0,

    pub fn initAudio(self: *StatusPanelState, now_elapsed: f32, current_vol: i32) void {
        self.open_time = now_elapsed;
        self.vol_pct = std.math.clamp(current_vol, 0, 100);
    }

    pub fn initWifi(self: *StatusPanelState, now_elapsed: f32) void {
        self.open_time = now_elapsed;
        self.clearWifiSelection();
    }

    pub fn initBluetooth(self: *StatusPanelState, now_elapsed: f32) void {
        self.open_time = now_elapsed;
        self.clearBtSelection();
    }

    pub fn initBattery(self: *StatusPanelState, now_elapsed: f32) void {
        self.open_time = now_elapsed;
    }

    pub fn hasWifiSelection(self: *const StatusPanelState) bool {
        return self.wifi_selected_ssid_len > 0;
    }

    pub fn clearWifiPassword(self: *StatusPanelState) void {
        std.crypto.secureZero(u8, &self.wifi_pwd_buf);
        self.wifi_pwd_len = 0;
    }

    pub fn clearWifiSelection(self: *StatusPanelState) void {
        self.wifi_selected_ssid_len = 0;
        self.clearWifiPassword();
    }

    pub fn selectWifiSsid(self: *StatusPanelState, ssid: []const u8) void {
        if (self.isWifiSelected(ssid)) return;
        const n = @min(ssid.len, self.wifi_selected_ssid_buf.len);
        @memcpy(self.wifi_selected_ssid_buf[0..n], ssid[0..n]);
        self.wifi_selected_ssid_len = n;
        self.clearWifiPassword();
    }

    pub fn isWifiSelected(self: *const StatusPanelState, ssid: []const u8) bool {
        return self.wifi_selected_ssid_len > 0 and
            std.mem.eql(u8, self.wifi_selected_ssid_buf[0..self.wifi_selected_ssid_len], ssid);
    }

    pub fn findSelectedWifi(self: *StatusPanelState, status: *const sys_status.SysStatus) ?usize {
        if (self.wifi_selected_ssid_len == 0) return null;
        const sel = self.wifi_selected_ssid_buf[0..self.wifi_selected_ssid_len];
        for (0..status.wifi_count) |i| {
            if (std.mem.eql(u8, status.wifi_nets[i].ssidSlice(), sel)) return i;
        }
        self.clearWifiSelection();
        return null;
    }

    pub fn clearBtSelection(self: *StatusPanelState) void {
        self.bt_selected_path_len = 0;
    }

    pub fn selectBtPath(self: *StatusPanelState, path: []const u8) void {
        const n = @min(path.len, self.bt_selected_path_buf.len);
        @memcpy(self.bt_selected_path_buf[0..n], path[0..n]);
        self.bt_selected_path_len = n;
    }

    pub fn isBtSelected(self: *const StatusPanelState, path: []const u8) bool {
        return self.bt_selected_path_len > 0 and
            std.mem.eql(u8, self.bt_selected_path_buf[0..self.bt_selected_path_len], path);
    }

    pub fn findSelectedBt(self: *StatusPanelState, status: *const sys_status.SysStatus) ?usize {
        if (self.bt_selected_path_len == 0) return null;
        const sel = self.bt_selected_path_buf[0..self.bt_selected_path_len];
        for (0..status.bt_count) |i| {
            if (std.mem.eql(u8, status.bt_devices[i].pathSlice(), sel)) return i;
        }
        self.clearBtSelection();
        return null;
    }
};

pub const StatusPanelAction = union(enum) {
    none,
    set_volume: i32,
    toggle_mute,
    set_wifi_enabled: bool,
    rescan_wifi,
    connect_wifi: struct { idx: usize, use_password: bool },
    set_bt_powered: bool,
    set_bt_discovery: bool,
    bt_connect: usize,
    bt_disconnect: usize,
    bt_pair: usize,
    bt_remove: usize,
    click_tray_menu: i32,
    toggle_theme,
    open_settings,
    window_minimize: wm_state.WinId,
    window_toggle_maximize: wm_state.WinId,
    window_close: wm_state.WinId,
    dismiss_history_notif: usize,
    clear_all_notifs,
    close,
};

fn applyPopupSurfaceStyle(ctx: *ui.SurfaceContext) void {
    // Render popup surfaces at full opacity immediately to avoid background/foreground fade mismatch
    ctx.theme.panel_bg.a = 1.0;
    ctx.theme.surface.a = 1.0;
}

/// Independent Audio popup: volume slider + mute toggle.
pub fn renderAudioPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    status: *const sys_status.SysStatus,
) StatusPanelAction {
    applyPopupSurfaceStyle(ctx);
    var action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("ap_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 14,
        .gap = 10,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    ctx.label("ap_title", "Audio Output", .title, false);
    if (ctx.sliderInt("Volume (%)##ap_vol", &state.vol_pct, 0, 100)) {
        action = .{ .set_volume = state.vol_pct };
    }
    const mute_lbl = if (status.audio_muted) "Unmute##ap_mute" else "Mute##ap_mute";
    if (ctx.button(mute_lbl, status.audio_muted)) {
        action = .toggle_mute;
    }

    ctx.endContainer();
    return action;
}

/// Independent Wi-Fi popup: Wi-Fi toggle, rescan, selectable network list, and connect (with optional password).
pub fn renderWifiPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    status: *const sys_status.SysStatus,
) StatusPanelAction {
    applyPopupSurfaceStyle(ctx);
    var action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("wp_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    if (!status.has_wifi_hw) {
        ctx.label("wp_title", "Network", .title, false);
        ctx.separator("wp_sep");
        switch (status.net_kind) {
            .ethernet => ctx.metricRow("Connection", if (status.net_name_len > 0) status.netNameSlice() else "Ethernet"),
            .wifi => ctx.metricRow("Connection", if (status.net_name_len > 0) status.netNameSlice() else "Wi-Fi"),
            .offline => ctx.metricRow("Connection", "Offline"),
        }
        ctx.label("wp_no_hw", "No Wi-Fi adapter detected", .caption, true);
        ctx.endContainer();
        return action;
    }

    // Header: Wi-Fi toggle + Rescan button
    ctx.beginRow("wp_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    var wifi_on = status.wifi_enabled;
    if (ctx.toggle("Wi-Fi##wp_en", &wifi_on)) {
        action = .{ .set_wifi_enabled = wifi_on };
    }
    ctx.beginRow("wp_scan_wrap", .{ .size_x = .{ .pixels = 72.0 }, .size_y = .{ .grow = 1.0 } });
    if (ctx.button("Scan##wp_scan", false)) {
        action = .rescan_wifi;
    }
    ctx.endContainer();
    ctx.endContainer(); // wp_hdr

    ctx.separator("wp_sep");

    if (!status.wifi_enabled) {
        ctx.label("wp_off", "Wi-Fi is turned off", .body, true);
    } else if (status.wifi_count == 0) {
        ctx.label("wp_empty", "No Wi-Fi networks found (click Scan)", .body, true);
    } else {
        const row_h: f32 = 24.0;
        const range = ctx.beginVirtualList("wp_list", status.wifi_count, row_h, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 4,
        });
        var i = range.first;
        while (i < range.last) : (i += 1) {
            const net = &status.wifi_nets[i];
            const is_sel = state.isWifiSelected(net.ssidSlice());

            var id_buf: [24]u8 = undefined;
            const rid = style.formatLabel(&id_buf, "wp_n_{d}", .{i}, "wp_n");
            var txt_buf: [96]u8 = undefined;
            const prefix = if (net.in_use) "* " else "  ";
            const lock = if (net.secured) " [Lock]" else "";
            const row_txt = style.formatLabel(&txt_buf, "{s}{s} ({d}%){s}", .{
                prefix,
                net.ssidSlice(),
                net.signal,
                lock,
            }, "Wi-Fi");

            const res = ctx.selectableRow(rid, row_txt, is_sel or net.in_use);
            if (res.clicked) {
                if (net.in_use) {
                    state.clearWifiSelection();
                } else if (!net.secured) {
                    action = .{ .connect_wifi = .{ .idx = i, .use_password = false } };
                } else {
                    state.selectWifiSsid(net.ssidSlice());
                }
            }
        }
        ctx.endVirtualList(range);

        // Selected secured network connect bar (leave password blank to use saved NM profile)
        if (state.findSelectedWifi(status)) |sel_idx| {
            ctx.separator("wp_sep2");
            _ = ctx.textInputWithPlaceholder("Password##wp_pwd", "Password (blank if saved)", &state.wifi_pwd_buf, &state.wifi_pwd_len);
            if (ctx.button("Connect##wp_conn", true) or ctx.input.enter_pressed) {
                action = .{ .connect_wifi = .{ .idx = sel_idx, .use_password = state.wifi_pwd_len > 0 } };
            }
        }
    }

    ctx.endContainer(); // wp_root
    return action;
}

/// Independent Bluetooth popup: adapter power toggle, discovery scan, device list with battery & quick actions.
pub fn renderBluetoothPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    status: *const sys_status.SysStatus,
) StatusPanelAction {
    applyPopupSurfaceStyle(ctx);
    var action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("btp_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    if (!status.has_bluetooth_hw) {
        ctx.label("btp_title", "Bluetooth", .title, false);
        ctx.separator("btp_sep");
        const msg = if (status.bt_service_active)
            "No Bluetooth adapter detected"
        else
            "Bluetooth service inactive";
        ctx.label("btp_no_hw", msg, .body, true);
        ctx.endContainer();
        return action;
    }

    // Header: Bluetooth power toggle + Scan/Stop button
    ctx.beginRow("btp_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    var bt_on = status.bt_powered;
    if (ctx.toggle("Bluetooth##btp_en", &bt_on)) {
        action = .{ .set_bt_powered = bt_on };
    }
    if (status.bt_powered) {
        ctx.beginRow("btp_scan_wrap", .{ .size_x = .{ .pixels = 76.0 }, .size_y = .{ .grow = 1.0 } });
        const scan_lbl = if (status.bt_discovering) "Stop##btp_scan" else "Scan##btp_scan";
        if (ctx.button(scan_lbl, status.bt_discovering)) {
            action = .{ .set_bt_discovery = !status.bt_discovering };
        }
        ctx.endContainer();
    }
    ctx.endContainer(); // btp_hdr

    if (status.bt_busy) {
        ctx.label("btp_busy", "Working...", .caption, true);
    } else if (status.bt_last_err_len > 0) {
        ctx.labelEllipsis("btp_err", status.btLastErrorSlice(), .caption, true);
    }

    ctx.separator("btp_sep");

    if (!status.bt_powered) {
        ctx.label("btp_off", "Bluetooth is turned off", .body, true);
    } else if (status.bt_count == 0) {
        const empty_msg = if (status.bt_discovering)
            "Scanning for nearby devices..."
        else
            "No Bluetooth devices found (click Scan)";
        ctx.label("btp_empty", empty_msg, .body, true);
    } else {
        const row_h: f32 = 24.0;
        const range = ctx.beginVirtualList("btp_list", status.bt_count, row_h, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 4,
        });
        var i = range.first;
        while (i < range.last) : (i += 1) {
            const dev = &status.bt_devices[i];
            const is_sel = state.isBtSelected(dev.pathSlice());

            var id_buf: [24]u8 = undefined;
            const rid = style.formatLabel(&id_buf, "btp_d_{d}", .{i}, "btp_d");
            var txt_buf: [112]u8 = undefined;
            const prefix = if (dev.connected) "* " else "  ";
            var suffix_buf: [32]u8 = undefined;
            const suffix = if (dev.connected and dev.battery_pct >= 0)
                style.formatLabel(&suffix_buf, " ({d}%)", .{dev.battery_pct}, "")
            else if (dev.connected)
                " (Connected)"
            else if (dev.paired)
                " (Paired)"
            else
                "";
            const row_txt = style.formatLabel(&txt_buf, "{s}{s}{s}", .{
                prefix,
                dev.nameSlice(),
                suffix,
            }, "Device");

            const res = ctx.selectableRow(rid, row_txt, is_sel or dev.connected);
            if (res.clicked) {
                if (is_sel) {
                    state.clearBtSelection();
                } else {
                    state.selectBtPath(dev.pathSlice());
                }
            }
        }
        ctx.endVirtualList(range);

        if (state.findSelectedBt(status)) |sel_idx| {
            const dev = &status.bt_devices[sel_idx];
            ctx.separator("btp_sep2");
            ctx.beginRow("btp_acts", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 28.0 },
                .gap = 8,
            });
            if (dev.connected) {
                if (ctx.button("Disconnect##btp_disc", false)) {
                    action = .{ .bt_disconnect = sel_idx };
                }
            } else if (dev.paired) {
                if (ctx.button("Connect##btp_conn", true)) {
                    action = .{ .bt_connect = sel_idx };
                }
            } else {
                if (ctx.button("Pair & Connect##btp_pair", true)) {
                    action = .{ .bt_pair = sel_idx };
                }
            }
            if (dev.paired) {
                ctx.beginRow("btp_rm_wrap", .{ .size_x = .{ .pixels = 76.0 }, .size_y = .{ .grow = 1.0 } });
                if (ctx.button("Forget##btp_rm", false)) {
                    action = .{ .bt_remove = sel_idx };
                    state.clearBtSelection();
                }
                ctx.endContainer();
            }
            ctx.endContainer();
        }
    }

    ctx.endContainer(); // btp_root
    return action;
}

/// Independent Battery / Power popup: percentage, charging state, progress bar, and theme toggle.
pub fn renderBatteryPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    status: *const sys_status.SysStatus,
) StatusPanelAction {
    _ = state;
    applyPopupSurfaceStyle(ctx);
    const action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("bp_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 14,
        .gap = 10,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    ctx.label("bp_title", "Power & Battery", .title, false);
    if (status.has_battery) {
        var pct_buf: [16]u8 = undefined;
        const pct_txt = style.formatLabel(&pct_buf, "{d}%", .{status.battery_pct}, "0%");
        ctx.metricRow(if (status.battery_charging) "Battery (Charging)" else "Battery", pct_txt);
        ctx.progressBar("bp_bar", @as(f32, @floatFromInt(status.battery_pct)) / 100.0);
    } else {
        ctx.metricRow("Power", "AC Power");
    }

    ctx.endContainer();
    return action;
}

/// Native `ziui` popup rendering `com.canonical.dbusmenu` items for a right-clicked SNI tray app.
pub fn renderTrayMenuPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    status: *const sys_status.SysStatus,
) StatusPanelAction {
    _ = state;
    applyPopupSurfaceStyle(ctx);
    var action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("tm_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 10,
        .gap = 4,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    const header_txt = status.trayMenuTitleSlice();
    ctx.labelEllipsis("tm_hdr", if (header_txt.len > 0) header_txt else "Menu", .body, true);
    ctx.separator("tm_sep0");

    ctx.beginScrollArea("tm_scroll", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .gap = 4,
    });

    for (status.tray_menu_items[0..status.tray_menu_count], 0..) |*item, i| {
        var id_buf: [24]u8 = undefined;
        if (item.is_separator) {
            const sid = style.formatLabel(&id_buf, "tm_s_{d}", .{i}, "tm_s");
            ctx.separator(sid);
            continue;
        }
        const rid = style.formatLabel(&id_buf, "tm_i_{d}", .{i}, "tm_i");
        var lbl_buf: [104]u8 = undefined;
        const lbl = if (item.checked)
            style.formatLabel(&lbl_buf, "[*] {s}", .{item.labelSlice()}, item.labelSlice())
        else
            item.labelSlice();

        ctx.beginDisabled(!item.enabled);
        if (ctx.selectableRow(rid, lbl, false).clicked and item.enabled) {
            action = .{ .click_tray_menu = item.id };
        }
        ctx.endDisabled();
    }

    ctx.endScrollArea();
    ctx.endContainer();
    return action;
}

/// Right-click context menu for a taskbar window button (Minimize/Restore, Maximize/Unmaximize, Close).
pub fn renderWindowMenuPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    win: *const wm_state.WindowState,
) StatusPanelAction {
    _ = state;
    applyPopupSurfaceStyle(ctx);
    var action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("wm_ctx_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 10,
        .gap = 4,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    ctx.labelEllipsis("wm_ctx_hdr", win.displayName(), .caption, true);
    ctx.separator("wm_ctx_sep0");

    const min_lbl = if (win.minimized) "Restore" else "Minimize";
    if (ctx.selectableRow("wm_ctx_min", min_lbl, false).clicked) {
        action = .{ .window_minimize = win.id };
    }

    const max_lbl = if (win.snap_state == .maximized) "Unmaximize" else "Maximize";
    if (ctx.selectableRow("wm_ctx_max", max_lbl, false).clicked) {
        action = .{ .window_toggle_maximize = win.id };
    }

    ctx.separator("wm_ctx_sep1");

    if (ctx.selectableRow("wm_ctx_close", "Close", false).clicked) {
        action = .{ .window_close = win.id };
    }

    ctx.endContainer();
    return action;
}

/// Recent Notifications center popup toggled by clicking the taskbar clock.
pub fn renderNotifPanel(
    ctx: *ui.SurfaceContext,
    state: *StatusPanelState,
    center: *const notifications.NotifCenter,
) StatusPanelAction {
    _ = state;
    applyPopupSurfaceStyle(ctx);
    var action: StatusPanelAction = if (ctx.input.escape_pressed) .close else .none;

    ctx.beginColumn("np_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 14,
        .gap = 10,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    // Header row: title + optional Clear All button
    ctx.beginRow("np_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 26.0 },
        .gap = 8,
    });
    const title_idx = ctx.tree.acquireNode("np_title", .{
        .kind = .label,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .text_style = .title,
        .muted_text = false,
    });
    ctx.tree.syncTextCache(title_idx, "Notifications", .title, ctx, ui.UiContext.measureStyleText);

    if (center.history_count > 0) {
        const clr_idx = ctx.tree.acquireNode("Clear##np_clear", .{
            .kind = .button,
            .size_x = .fit,
            .size_y = .{ .grow = 1.0 },
            .padding = 6,
            .text_style = .caption,
            .borderless = true,
        });
        ctx.tree.syncTextCache(clr_idx, "Clear", .caption, ctx, ui.UiContext.measureStyleText);
        if (ctx.interactWithNode(clr_idx, null).clicked) {
            action = .clear_all_notifs;
        }
    }
    ctx.endContainer(); // np_hdr

    ctx.separator("np_sep");

    if (center.history_count == 0) {
        ctx.label("np_empty", "No recent notifications", .caption, true);
    } else {
        ctx.beginScrollArea("np_scroll", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 8,
        });

        var idx = center.history_count;
        while (idx > 0) {
            idx -= 1;
            const it = &center.history[idx];

            var card_buf: [32]u8 = undefined;
            const card_key = style.formatLabel(&card_buf, "np_card_{d}_{d}", .{ it.id, idx }, "np_card");
            ctx.beginColumn(card_key, .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .fit,
                .padding = 8,
                .gap = 3,
                .draw_bg = true,
                .draw_border = true,
                .radius = 8.0,
            });

            var meta_row_buf: [32]u8 = undefined;
            const meta_row_key = style.formatLabel(&meta_row_buf, "np_mr_{d}_{d}", .{ it.id, idx }, "np_mr");
            ctx.beginRow(meta_row_key, .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 20.0 },
                .gap = 6,
            });

            var meta_txt_buf: [96]u8 = undefined;
            const app_s = it.appSlice();
            const time_s = it.timeSlice();
            const meta_txt = if (app_s.len > 0 and time_s.len > 0)
                style.formatLabel(&meta_txt_buf, "{s} · {s}", .{ app_s, time_s }, app_s)
            else if (app_s.len > 0)
                app_s
            else if (time_s.len > 0)
                time_s
            else
                "Notification";

            var meta_key_buf: [32]u8 = undefined;
            const meta_key = style.formatLabel(&meta_key_buf, "np_meta_{d}_{d}", .{ it.id, idx }, "np_meta");
            ctx.labelEllipsis(meta_key, meta_txt, .caption, true);

            var x_key_buf: [32]u8 = undefined;
            const x_key = style.formatLabel(&x_key_buf, "x##np_rm_{d}_{d}", .{ it.id, idx }, "x##np_rm");
            const x_idx = ctx.tree.acquireNode(x_key, .{
                .kind = .button,
                .size_x = .{ .pixels = 20.0 },
                .size_y = .{ .pixels = 20.0 },
                .text_style = .caption,
                .borderless = true,
            });
            ctx.tree.syncTextCache(x_idx, "x", .caption, ctx, ui.UiContext.measureStyleText);
            if (ctx.interactWithNode(x_idx, null).clicked) {
                action = .{ .dismiss_history_notif = idx };
            }
            ctx.endContainer(); // meta_row

            var sum_key_buf: [32]u8 = undefined;
            const sum_key = style.formatLabel(&sum_key_buf, "np_sum_{d}_{d}", .{ it.id, idx }, "np_sum");
            ctx.labelEllipsis(sum_key, it.summarySlice(), .body, false);

            if (it.body_len > 0) {
                var body_key_buf: [32]u8 = undefined;
                const body_key = style.formatLabel(&body_key_buf, "np_body_{d}_{d}", .{ it.id, idx }, "np_body");
                ctx.labelEllipsis(body_key, it.bodySlice(), .caption, true);
            }

            ctx.endContainer(); // card
        }

        ctx.endScrollArea();
    }

    ctx.endContainer();
    return action;
}

test "Separate Audio, Wi-Fi, and Battery popups render cleanly" {
    var shared: ui.SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var ctx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 128);
    defer ctx.deinitSurface();

    var status: sys_status.SysStatus = .{
        .has_battery = true,
        .battery_pct = 72,
        .net_kind = .wifi,
        .has_wifi_hw = true,
        .has_audio = true,
        .audio_pct = 55,
        .wifi_enabled = true,
        .wifi_count = 1,
    };
    const ssid = "Office-5G";
    @memcpy(status.wifi_nets[0].ssid_buf[0..ssid.len], ssid);
    status.wifi_nets[0].ssid_len = ssid.len;
    status.wifi_nets[0].signal = 88;
    status.wifi_nets[0].secured = true;

    var sp: StatusPanelState = .{};

    sp.initAudio(0.0, 55);
    ctx.beginFrame(audio_panel_w, audio_panel_h, @floatFromInt(audio_panel_w), @floatFromInt(audio_panel_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderAudioPanel(&ctx, &sp, &status));
    ctx.endFrame();

    sp.initWifi(0.0);
    ctx.beginFrame(wifi_panel_w, wifi_panel_h, @floatFromInt(wifi_panel_w), @floatFromInt(wifi_panel_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderWifiPanel(&ctx, &sp, &status));
    ctx.endFrame();

    status.has_bluetooth_hw = true;
    status.bt_service_active = true;
    status.bt_powered = true;
    status.bt_count = 1;
    const bt_name = "WH-1000XM5";
    @memcpy(status.bt_devices[0].name_buf[0..bt_name.len], bt_name);
    status.bt_devices[0].name_len = bt_name.len;
    status.bt_devices[0].connected = true;
    status.bt_devices[0].paired = true;
    status.bt_devices[0].battery_pct = 85;
    sp.initBluetooth(0.0);
    ctx.beginFrame(bt_panel_w, bt_panel_h, @floatFromInt(bt_panel_w), @floatFromInt(bt_panel_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderBluetoothPanel(&ctx, &sp, &status));
    ctx.endFrame();

    sp.initBattery(0.0);
    ctx.beginFrame(battery_panel_w, battery_panel_h, @floatFromInt(battery_panel_w), @floatFromInt(battery_panel_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderBatteryPanel(&ctx, &sp, &status));
    ctx.endFrame();

    // Tray menu popup: normal item, checked item, separator, disabled item
    const mtitle = "TrayApp";
    @memcpy(status.tray_menu_title_buf[0..mtitle.len], mtitle);
    status.tray_menu_title_len = mtitle.len;
    status.tray_menu_count = 4;
    status.tray_menu_items[0] = .{ .id = 1, .enabled = true, .checked = true };
    @memcpy(status.tray_menu_items[0].label_buf[0..6], "Enable");
    status.tray_menu_items[0].label_len = 6;
    status.tray_menu_items[1] = .{ .id = 2, .is_separator = true };
    status.tray_menu_items[2] = .{ .id = 3, .enabled = false };
    @memcpy(status.tray_menu_items[2].label_buf[0..8], "Disabled");
    status.tray_menu_items[2].label_len = 8;
    status.tray_menu_items[3] = .{ .id = 4, .enabled = true };
    @memcpy(status.tray_menu_items[3].label_buf[0..4], "Quit");
    status.tray_menu_items[3].label_len = 4;

    const tm_h = trayMenuHeight(status.tray_menu_count);
    ctx.beginFrame(tray_menu_w, tm_h, @floatFromInt(tray_menu_w), @floatFromInt(tm_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderTrayMenuPanel(&ctx, &sp, &status));
    ctx.endFrame();

    // Recent notifications popup: empty state and populated state
    var nc: notifications.NotifCenter = .{};
    ctx.beginFrame(notif_panel_w, notif_panel_h, @floatFromInt(notif_panel_w), @floatFromInt(notif_panel_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderNotifPanel(&ctx, &sp, &nc));
    ctx.endFrame();

    _ = nc.pushNotificationWithTime(1000, 1, 1, 5000, "Mail", "New message", "See you at 10", "23:05");
    ctx.beginFrame(notif_panel_w, notif_panel_h, @floatFromInt(notif_panel_w), @floatFromInt(notif_panel_h), 1.0 / 60.0);
    try std.testing.expectEqual(StatusPanelAction.none, renderNotifPanel(&ctx, &sp, &nc));
    ctx.endFrame();
}
