const std = @import("std");
const ziui = @import("ziui");
const sg = ziui.sokol.gfx;
const ui = ziui.ui;
const style = ziui.style;
const input = ziui.input;
const wm_state = @import("wm_state.zig");
const sys_status = @import("sys_status.zig");
const ui_icons = @import("ui_icons.zig");
const icon_atlas = @import("icon_atlas.zig");

pub const max_visible_tray_icons: usize = 6;

pub const TaskbarPopup = enum {
    none,
    start_menu,
    audio,
    bluetooth,
    wifi,
    battery,
    notifications,
};

pub const TaskbarAction = union(enum) {
    none,
    toggle_start_menu,
    toggle_audio_panel,
    toggle_bluetooth_panel,
    toggle_wifi_panel,
    toggle_battery_panel,
    toggle_notif_panel,
    toggle_window: wm_state.WinId,
    context_window: struct { id: wm_state.WinId, anchor_x: i32 },
    activate_tray: usize,
    context_tray: usize,
};

pub const TaskbarIconNodes = struct {
    brand_node: u32 = ui.ui_tree.null_node,
    audio_icon_node: u32 = ui.ui_tree.null_node,
    bt_node: u32 = ui.ui_tree.null_node,
    net_node: u32 = ui.ui_tree.null_node,
    bat_icon_node: u32 = ui.ui_tree.null_node,
    tray_nodes: [max_visible_tray_icons]u32 = @splat(ui.ui_tree.null_node),
    win_nodes: [wm_state.max_windows]u32 = @splat(ui.ui_tree.null_node),
    win_regions: [wm_state.max_windows]icon_atlas.IconRegion = @splat(.{}),
    win_count: usize = 0,
};

fn bluetoothTone(status: *const sys_status.SysStatus, active_popup: TaskbarPopup) ui.Tone {
    if (active_popup == .bluetooth) return .accent;
    if (!status.bt_powered) return .warning;
    if (status.bt_connected_count > 0) return .success;
    return .neutral;
}

/// Draws the bottom desktop taskbar using `ziui.SurfaceContext` and returns any clicked action.
/// Pure UI logic (zero Wayland/River dependency) so it can be unit-tested on all platforms.
pub fn renderTaskbar(
    ctx: *ui.SurfaceContext,
    wm: *const wm_state.WmState,
    status: *const sys_status.SysStatus,
    clock_text: []const u8,
    active_popup: TaskbarPopup,
) TaskbarAction {
    var unused_nodes: TaskbarIconNodes = .{};
    return renderTaskbarEx(ctx, wm, status, clock_text, active_popup, null, &unused_nodes);
}

/// Same as `renderTaskbar`, additionally populating `out_nodes` so `drawTaskbarIcons` can render
/// vector system UI icons, window app icons, and RGBA8 SNI tray icons immediately after `endFrame()`.
pub fn renderTaskbarEx(
    ctx: *ui.SurfaceContext,
    wm: *const wm_state.WmState,
    status: *const sys_status.SysStatus,
    clock_text: []const u8,
    active_popup: TaskbarPopup,
    win_icons: ?*const [wm_state.max_windows]?icon_atlas.IconRegion,
    out_nodes: *TaskbarIconNodes,
) TaskbarAction {
    out_nodes.* = .{};
    var action: TaskbarAction = .none;

    // Slight translucency over the rgba(0,0,0,0) clear for a clean floating desktop bar
    ctx.theme.panel_bg.a = 0.94;

    ctx.beginRow("taskbar_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 6,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
    });

    // Left: Clickable Start Menu icon pill (2x2 grid vector icon drawn in drawTaskbarIcons)
    const brand_idx = ctx.tree.acquireNode("tb_brand", .{
        .kind = .badge,
        .size_x = .{ .pixels = 32.0 },
        .size_y = .{ .grow = 1.0 },
        .text_style = .caption,
        .tone = if (active_popup == .start_menu) .success else .accent,
        .radius = 14.0,
    });
    out_nodes.brand_node = brand_idx;
    ctx.tree.syncTextCache(brand_idx, "", .caption, ctx, ui.UiContext.measureStyleText);
    if (ctx.interactWithNode(brand_idx, null).clicked) {
        action = .toggle_start_menu;
    }

    // Middle: Growing task strip (pushes clock flush to the right edge)
    ctx.beginRow("tb_tasks", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .gap = 6,
    });

    const n_wins = wm.taskbar_len;
    const gap: f32 = 6.0;
    const min_slot_w: f32 = 56.0;
    const overflow_badge_w: f32 = 46.0;
    const tray_vis: usize = @min(status.tray_count, 6);
    const right_chrome_w: f32 = 176.0 + @as(f32, @floatFromInt(tray_vis)) * 34.0 +
        (if (status.has_audio) @as(f32, 40.0) else 0.0) +
        (if (status.has_battery) @as(f32, 64.0) else 0.0);
    const avail_w: f32 = @max(48.0, ctx.logical_w - right_chrome_w);
    // Reserve 34 nodes for fixed taskbar chrome (root, brand, tasks, overflow, tray, audio/net/bat + icon placeholders, clock)
    const max_by_nodes: usize = if (ctx.tree.capacity() > 34) (ctx.tree.capacity() - 34) / 2 else 1;
    const max_by_width: usize = @intFromFloat(@floor((avail_w + gap) / (min_slot_w + gap)));
    const max_fit: usize = @min(max_by_nodes, max_by_width);
    const has_overflow = n_wins > max_fit;
    const usable_w: f32 = if (has_overflow) @max(0.0, avail_w - overflow_badge_w) else avail_w;
    const fit_with_overflow: usize = @min(max_by_nodes, @as(usize, @intFromFloat(@floor((usable_w + gap) / (min_slot_w + gap)))));
    const visible_n: usize = if (has_overflow) @min(n_wins, fit_with_overflow) else n_wins;
    const overflow_n: usize = n_wins - visible_n;

    const slot_w: f32 = if (visible_n > 0)
        @min(@as(f32, 180.0), @max(min_slot_w, (usable_w - @as(f32, @floatFromInt(visible_n - 1)) * gap) / @as(f32, @floatFromInt(visible_n))))
    else
        180.0;

    // If focused_win is beyond visible_n, swap it into the last visible slot so focus stays visible
    var visible_ids: [wm_state.max_windows]wm_state.WinId = undefined;
    for (0..visible_n) |i| {
        visible_ids[i] = wm.taskbar_order[i];
    }
    if (has_overflow and visible_n > 0) {
        if (wm.focused_win) |fwid| {
            var in_visible = false;
            for (visible_ids[0..visible_n]) |id| {
                if (id == fwid) {
                    in_visible = true;
                    break;
                }
            }
            if (!in_visible) {
                visible_ids[visible_n - 1] = fwid;
            }
        }
    }

    for (visible_ids[0..visible_n]) |wid| {
        const win = wm.getWindowConst(wid) orelse continue;
        const is_focused = (wm.focused_win == wid and !win.minimized);

        var slot_id_buf: [24]u8 = undefined;
        const slot_id = style.formatLabel(&slot_id_buf, "tb_slot_{d}", .{wid}, "tb_slot");
        ctx.beginRow(slot_id, .{
            .size_x = .{ .pixels = slot_w },
            .size_y = .{ .grow = 1.0 },
        });

        const win_icon_reg: ?icon_atlas.IconRegion = if (win_icons) |wi|
            (if (wid >= 0 and wid < @as(wm_state.WinId, @intCast(wm_state.max_windows))) wi[@intCast(wid)] else null)
        else
            null;

        const raw_name = win.displayName();
        var clean_buf: [48]u8 = undefined;
        const trunc_len = input.clampToUtf8Boundary(raw_name, 40);
        var clean_len: usize = 0;
        for (raw_name[0..trunc_len]) |ch| {
            // Avoid embedded "##" being parsed by ziui as an ID separator
            if (ch == '#' and clean_len > 0 and clean_buf[clean_len - 1] == '#') {
                clean_buf[clean_len] = ' ';
            } else {
                clean_buf[clean_len] = ch;
            }
            clean_len += 1;
        }
        var lbl_buf: [72]u8 = undefined;
        const icon_pad = if (win_icon_reg != null) "     " else "";
        const prefix = if (win.minimized) "[-] " else "";
        const lbl = style.formatLabel(&lbl_buf, "{s}{s}{s}##tb_win_{d}", .{
            icon_pad,
            prefix,
            clean_buf[0..clean_len],
            wid,
        }, "Window");

        const btn_clicked = ctx.button(lbl, is_focused);
        const btn_idx = ctx.tree.last_acquired;
        if (win_icon_reg) |reg| {
            if (btn_idx != ui.ui_tree.null_node and out_nodes.win_count < wm_state.max_windows) {
                out_nodes.win_nodes[out_nodes.win_count] = btn_idx;
                out_nodes.win_regions[out_nodes.win_count] = reg;
                out_nodes.win_count += 1;
            }
        }
        if (btn_clicked) {
            action = .{ .toggle_window = wid };
        } else if (ctx.input.right_mouse_pressed) {
            if (btn_idx != ui.ui_tree.null_node and btn_idx < ctx.tree.nodes.len) {
                const br = ctx.tree.nodes[btn_idx].rect;
                const mx = ctx.input.mouse_x;
                const my = ctx.input.mouse_y;
                if (mx >= br.x and mx < br.x + br.w and my >= br.y and my < br.y + br.h) {
                    action = .{ .context_window = .{
                        .id = wid,
                        .anchor_x = @intFromFloat(@round(br.x + br.w * 0.5)),
                    } };
                }
            }
        }

        ctx.endContainer(); // tb_slot
    }

    if (overflow_n > 0) {
        var ov_buf: [16]u8 = undefined;
        const ov_txt = style.formatLabel(&ov_buf, "+{d}", .{overflow_n}, "+");
        const ov_idx = ctx.tree.acquireNode("tb_overflow", .{
            .kind = .badge,
            .size_x = .fit,
            .size_y = .{ .grow = 1.0 },
            .text_style = .caption,
            .tone = .neutral,
        });
        ctx.tree.syncTextCache(ov_idx, ov_txt, .caption, ctx, ui.UiContext.measureStyleText);
    }

    ctx.endContainer(); // tb_tasks

    // Right: SNI System Tray icons (left-click Activate, right-click ContextMenu)
    for (0..tray_vis) |ti| {
        const item = &status.tray_items[ti];
        var ch = [_]u8{item.initialByte()};
        var tid_buf: [24]u8 = undefined;
        const tid = style.formatLabel(&tid_buf, "tb_tray_{d}", .{ti}, "tb_tray");
        const t_idx = ctx.tree.acquireNode(tid, .{
            .kind = .badge,
            .size_x = .{ .pixels = 28.0 },
            .size_y = .{ .grow = 1.0 },
            .text_style = .caption,
            .tone = .neutral,
            .radius = 14.0,
        });
        out_nodes.tray_nodes[ti] = t_idx;
        const badge_txt: []const u8 = if (item.icon_region != null) "" else &ch;
        ctx.tree.syncTextCache(t_idx, badge_txt, .caption, ctx, ui.UiContext.measureStyleText);
        const sig = ctx.interactWithNode(t_idx, null);
        if (sig.clicked) {
            action = .{ .activate_tray = ti };
        } else if (sig.hovered and ctx.input.right_mouse_pressed) {
            action = .{ .context_tray = ti };
        }
    }

    // Right: Audio pure icon pill (muted + 3-level wave arcs)
    if (status.has_audio) {
        const audio_tone: ui.Tone = if (active_popup == .audio) .accent else if (status.audio_muted) .warning else .neutral;
        const a_idx = ctx.tree.acquireNode("tb_audio", .{
            .kind = .badge,
            .size_x = .{ .pixels = 32.0 },
            .size_y = .{ .grow = 1.0 },
            .text_style = .caption,
            .tone = audio_tone,
            .radius = 14.0,
        });
        out_nodes.audio_icon_node = a_idx;
        ctx.tree.syncTextCache(a_idx, "", .caption, ctx, ui.UiContext.measureStyleText);
        if (ctx.interactWithNode(a_idx, null).clicked) {
            action = .toggle_audio_panel;
        }
    }

    // Right: Bluetooth pure icon pill (hidden when no Bluetooth adapter is present)
    if (status.has_bluetooth_hw) {
        const bt_idx = ctx.tree.acquireNode("tb_bt", .{
            .kind = .badge,
            .size_x = .{ .pixels = 32.0 },
            .size_y = .{ .grow = 1.0 },
            .text_style = .caption,
            .tone = bluetoothTone(status, active_popup),
            .radius = 14.0,
        });
        out_nodes.bt_node = bt_idx;
        ctx.tree.syncTextCache(bt_idx, "", .caption, ctx, ui.UiContext.measureStyleText);
        if (ctx.interactWithNode(bt_idx, null).clicked) {
            action = .toggle_bluetooth_panel;
        }
    }

    // Right: Network/Wi-Fi icon pill
    {
        const net_tone: ui.Tone = if (active_popup == .wifi) .accent else if (status.net_kind == .offline) .warning else .neutral;
        const n_idx = ctx.tree.acquireNode("tb_net", .{
            .kind = .badge,
            .size_x = .{ .pixels = 32.0 },
            .size_y = .{ .grow = 1.0 },
            .text_style = .caption,
            .tone = net_tone,
            .radius = 14.0,
        });
        out_nodes.net_node = n_idx;
        ctx.tree.syncTextCache(n_idx, "", .caption, ctx, ui.UiContext.measureStyleText);
        if (ctx.interactWithNode(n_idx, null).clicked) {
            action = .toggle_wifi_panel;
        }
    }

    // Right: Battery pill (dynamic battery level icon + percentage) or AC pure icon pill
    {
        const bat_low = status.has_battery and !status.battery_charging and status.battery_pct <= 20;
        const bat_tone: ui.Tone = if (active_popup == .battery)
            .accent
        else if (bat_low)
            .danger
        else if (status.has_battery and status.battery_charging)
            .success
        else
            .neutral;

        if (!status.has_battery) {
            const b_idx = ctx.tree.acquireNode("tb_bat", .{
                .kind = .badge,
                .size_x = .{ .pixels = 32.0 },
                .size_y = .{ .grow = 1.0 },
                .text_style = .caption,
                .tone = bat_tone,
                .radius = 14.0,
            });
            out_nodes.bat_icon_node = b_idx;
            ctx.tree.syncTextCache(b_idx, "", .caption, ctx, ui.UiContext.measureStyleText);
            if (ctx.interactWithNode(b_idx, null).clicked) {
                action = .toggle_battery_panel;
            }
        } else {
            var bat_buf: [20]u8 = undefined;
            const bat_str = style.formatLabel(&bat_buf, "{d}%", .{status.battery_pct}, "0%");
            const b_idx = ctx.tree.acquireNode("tb_bat", .{
                .kind = .badge,
                .axis = .horizontal,
                .size_x = .fit,
                .size_y = .{ .grow = 1.0 },
                .padding = 7,
                .gap = 5,
                .text_style = .caption,
                .tone = bat_tone,
                .radius = 14.0,
            });
            ctx.tree.syncTextCache(b_idx, "", .caption, ctx, ui.UiContext.measureStyleText);
            ctx.tree.pushParent(b_idx);

            out_nodes.bat_icon_node = ctx.tree.acquireNode("tb_bat_ic", .{
                .kind = .container,
                .size_x = .{ .pixels = 16.0 },
                .size_y = .{ .grow = 1.0 },
            });
            const lbl_idx = ctx.tree.acquireNode("tb_bat_lbl", .{
                .kind = .label,
                .size_x = .fit,
                .size_y = .{ .grow = 1.0 },
                .text_style = .caption,
                .muted_text = false,
            });
            ctx.tree.syncTextCache(lbl_idx, bat_str, .caption, ctx, ui.UiContext.measureStyleText);
            ctx.endContainer(); // tb_bat

            if (ctx.interactWithNode(b_idx, null).clicked) {
                action = .toggle_battery_panel;
            }
        }
    }

    // Right: Clickable flush-right clock (toggles Notifications panel)
    if (clock_text.len > 0) {
        const clk_tone: ui.Tone = if (active_popup == .notifications) .accent else .neutral;
        const clk_idx = ctx.tree.acquireNode("tb_clock", .{
            .kind = .badge,
            .size_x = .fit,
            .size_y = .{ .grow = 1.0 },
            .padding = 8,
            .text_style = .body,
            .tone = clk_tone,
            .radius = 14.0,
        });
        ctx.tree.syncTextCache(clk_idx, clock_text, .body, ctx, ui.UiContext.measureStyleText);
        if (ctx.interactWithNode(clk_idx, null).clicked) {
            action = .toggle_notif_panel;
        }
    }

    ctx.endContainer(); // taskbar_root
    return action;
}

/// Draws vector system UI icons (Start grid, Audio, Network, Battery/AC) and RGBA8 SNI tray icons.
/// Call immediately after `tb_ctx.endFrame()` and before `host.renderSurface(...)`.
pub fn drawTaskbarIcons(
    ctx: *ui.SurfaceContext,
    status: *const sys_status.SysStatus,
    active_popup: TaskbarPopup,
    nodes: *const TaskbarIconNodes,
    icon_tex_id: u32,
) void {
    const rend = ctx.renderer2dPtr();

    // 1. Start Menu 2x2 grid icon
    if (nodes.brand_node != ui.ui_tree.null_node and nodes.brand_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.brand_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            const tone: ui.Tone = if (active_popup == .start_menu) .success else .accent;
            ui_icons.drawIcon(rend, .start_grid, r.x + r.w * 0.5, r.y + r.h * 0.5, 13.0, ctx.theme.toneColor(tone));
        }
    }

    // 2. Audio speaker icon
    if (status.has_audio and nodes.audio_icon_node != ui.ui_tree.null_node and nodes.audio_icon_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.audio_icon_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            const tone: ui.Tone = if (active_popup == .audio) .accent else if (status.audio_muted) .warning else .neutral;
            const kind: ui_icons.IconKind = if (status.audio_muted or status.audio_pct == 0)
                .volume_muted
            else if (status.audio_pct <= 33)
                .volume_low
            else if (status.audio_pct <= 66)
                .volume_mid
            else
                .volume_high;
            ui_icons.drawIcon(rend, kind, r.x + r.w * 0.5, r.y + r.h * 0.5, 15.0, ctx.theme.toneColor(tone));
        }
    }

    // 2.5. Bluetooth icon
    if (status.has_bluetooth_hw and nodes.bt_node != ui.ui_tree.null_node and nodes.bt_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.bt_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            ui_icons.drawIcon(rend, .bluetooth, r.x + r.w * 0.5, r.y + r.h * 0.5, 14.0, ctx.theme.toneColor(bluetoothTone(status, active_popup)));
        }
    }

    // 3. Network / Wi-Fi icon
    if (nodes.net_node != ui.ui_tree.null_node and nodes.net_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.net_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            const tone: ui.Tone = if (active_popup == .wifi) .accent else if (status.net_kind == .offline) .warning else .neutral;
            const kind: ui_icons.IconKind = switch (status.net_kind) {
                .wifi => .wifi_on,
                .ethernet => .ethernet,
                .offline => .wifi_off,
            };
            ui_icons.drawIcon(rend, kind, r.x + r.w * 0.5, r.y + r.h * 0.5, 14.0, ctx.theme.toneColor(tone));
        }
    }

    // 4. Battery / AC icon
    if (nodes.bat_icon_node != ui.ui_tree.null_node and nodes.bat_icon_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.bat_icon_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            const bat_low = status.has_battery and !status.battery_charging and status.battery_pct <= 20;
            const tone: ui.Tone = if (active_popup == .battery)
                .accent
            else if (bat_low)
                .danger
            else if (status.has_battery and status.battery_charging)
                .success
            else
                .neutral;
            const col = ctx.theme.toneColor(tone);
            if (status.has_battery) {
                ui_icons.drawBatteryIcon(rend, r.x + r.w * 0.5, r.y + r.h * 0.5, 16.0, status.battery_pct, status.battery_charging, col);
            } else {
                ui_icons.drawIcon(rend, .ac_plug, r.x + r.w * 0.5, r.y + r.h * 0.5, 14.0, col);
            }
        }
    }

    // 5. Window app icons & SNI RGBA8 tray icons (single shared IconAtlas batch)
    if (icon_tex_id == 0) return;
    const view = sg.View{ .id = icon_tex_id };
    const sampler = sg.Sampler{ .id = 1 };

    const win_icon_sz: f32 = 16.0;
    for (0..nodes.win_count) |wi| {
        const nidx = nodes.win_nodes[wi];
        if (nidx == ui.ui_tree.null_node or nidx >= ctx.tree.nodes.len) continue;
        const r = ctx.tree.nodes[nidx].rect;
        if (r.w < win_icon_sz + 12.0 or r.h <= 0.0) continue;
        const reg = nodes.win_regions[wi];
        const ix = @floor(r.x + 8.0);
        const iy = @floor(r.y + (r.h - win_icon_sz) * 0.5);
        rend.pushImageRegion(ix, iy, win_icon_sz, win_icon_sz, reg.u0, reg.v0, reg.u1, reg.v1, view, sampler);
    }

    const tray_vis: usize = @min(status.tray_count, max_visible_tray_icons);
    const icon_sz: f32 = 18.0;

    for (0..tray_vis) |ti| {
        const reg = status.tray_items[ti].icon_region orelse continue;
        const nidx = nodes.tray_nodes[ti];
        if (nidx == ui.ui_tree.null_node or nidx >= ctx.tree.nodes.len) continue;
        const r = ctx.tree.nodes[nidx].rect;
        if (r.w <= 0.0 or r.h <= 0.0) continue;
        const ix = @floor(r.x + (r.w - icon_sz) * 0.5);
        const iy = @floor(r.y + (r.h - icon_sz) * 0.5);
        rend.pushImageRegion(ix, iy, icon_sz, icon_sz, reg.u0, reg.v0, reg.u1, reg.v1, view, sampler);
    }
}

test "renderTaskbar builds valid draw batches in CPU-only mode with shared resources" {
    var shared: ui.SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var ctx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 128);
    defer ctx.deinitSurface();

    var wm: wm_state.WmState = .{};
    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onWindowCreated(0);
    wm.onWindowTitle(0, "Alacritty");
    wm.onWindowCreated(1);
    wm.onWindowTitle(1, "Chromium — Very Long Window Title That Gets Truncated");

    const st: sys_status.SysStatus = .{ .has_audio = true, .audio_pct = 50, .net_kind = .wifi };
    var nodes: TaskbarIconNodes = .{};
    ctx.beginFrame(1280, 40, 1280.0, 40.0, 1.0 / 60.0);
    const act = renderTaskbarEx(&ctx, &wm, &st, "12:34", .none, null, &nodes);
    ctx.endFrame();
    drawTaskbarIcons(&ctx, &st, .none, &nodes, 0);

    try std.testing.expectEqual(TaskbarAction.none, act);
    try std.testing.expect(shared.renderer.vertexSlice().len > 0);
    try std.testing.expect(shared.renderer.batchSlice().len > 0);
    try std.testing.expect(ctx.stats().active_nodes > 4);
}
