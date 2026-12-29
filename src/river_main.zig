const std = @import("std");
const builtin = @import("builtin");
const ziui = @import("ziui");
const zids = @import("zids");

const wm_state = zids.wm_state;
const wallpaper = zids.wallpaper;
const taskbar = zids.taskbar;
const app_registry = zids.app_registry;
const icon_atlas = zids.icon_atlas;
const sys_status = zids.sys_status;
const notifications = zids.notifications;
const river_protocol = zids.river_protocol;
const popup_host = @import("popup_host.zig");
const PopupHost = popup_host.PopupHost;
const titlebar_host = @import("titlebar_host.zig");
const TitlebarSlot = titlebar_host.TitlebarSlot;
const wallpaper_host = @import("wallpaper_host.zig");
const WallpaperHost = wallpaper_host.WallpaperHost;
const app_icons = @import("app_icons.zig");
const window_switcher = zids.window_switcher;

const OverlayHost = struct {
    surf_id: ?ziui.wayland_multi.SurfaceId = null,
    shell_id: ?river_protocol.ShellId = null,
    ctx: ziui.SurfaceContext = .{},
    ctx_init: bool = false,
    offset_synced: bool = false,
    dirty: bool = false,
    w: i32 = 0,
    h: i32 = 0,
    last_t: f64 = 0.0,

    fn destroy(
        self: *OverlayHost,
        wm: *wm_state.WmState,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.surf_id == null and self.shell_id == null and !self.ctx_init) return;
        if (self.shell_id) |sh| river.destroyShellSurface(sh);
        if (self.surf_id) |sf| host.destroySurface(sf);
        if (self.ctx_init) self.ctx.deinitSurface();
        self.* = .{};
        wm.manage_dirty = true;
    }

    fn syncRect(
        self: *OverlayHost,
        rect: ?wm_state.RectI,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        capacity: usize,
        wm: *wm_state.WmState,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const r = rect orelse {
            self.destroy(wm, host, river);
            return;
        };
        if (self.surf_id == null) {
            const sid = host.createShellSurface(r.w, r.h, true) catch return;
            const wl_s = host.rawWlSurface(sid) orelse {
                host.destroySurface(sid);
                return;
            };
            const sh = river.attachShellSurface(wl_s) catch {
                host.destroySurface(sid);
                return;
            };
            const ctx = ziui.SurfaceContext.initShared(shared, allocator, capacity) catch {
                river.destroyShellSurface(sh);
                host.destroySurface(sid);
                return;
            };
            self.surf_id = sid;
            self.shell_id = sh;
            self.ctx = ctx;
            self.ctx_init = true;
            self.offset_synced = false;
            self.dirty = true;
            self.w = r.w;
            self.h = r.h;
            self.last_t = host.monotonicSeconds();
            wm.manage_dirty = true;
        } else if (self.w != r.w or self.h != r.h) {
            host.resizeSurface(self.surf_id.?, r.w, r.h);
            self.w = r.w;
            self.h = r.h;
            self.offset_synced = false;
            self.dirty = true;
            wm.manage_dirty = true;
        }
    }
};

const SnapPreviewHost = struct {
    surf: ?ziui.wayland_multi.SurfaceId = null,
    shell: ?river_protocol.ShellId = null,
    ctx: ziui.SurfaceContext = .{},
    drawn_rect: ?wm_state.RectI = null,
    drawn_alpha: f32 = 0.0,
    target_rect: ?wm_state.RectI = null,
    from_rect: wm_state.RectI = .{},
    cur_rect: ?wm_state.RectI = null,
    anim_start_t: f64 = 0.0,
    anim_dur_s: f64 = 0.12,
    anim_active: bool = false,
    entering: bool = false,
    fade_out: bool = false,

    fn isAnimating(self: *const SnapPreviewHost) bool {
        return self.anim_active or self.fade_out;
    }

    fn destroy(
        self: *SnapPreviewHost,
        wm: *wm_state.WmState,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.shell) |ps| river.destroyShellSurface(ps);
        if (self.surf) |ps| host.destroySurface(ps);
        self.shell = null;
        self.surf = null;
        self.drawn_rect = null;
        self.drawn_alpha = 0.0;
        self.target_rect = null;
        self.cur_rect = null;
        self.anim_active = false;
        self.entering = false;
        self.fade_out = false;
        wm.snap_preview_visual_rect = null;
    }

    fn deinit(
        self: *SnapPreviewHost,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.shell) |ps| river.destroyShellSurface(ps);
        if (self.surf) |ps| host.destroySurface(ps);
        self.ctx.deinitSurface();
        self.shell = null;
        self.surf = null;
        self.drawn_rect = null;
        self.drawn_alpha = 0.0;
        self.target_rect = null;
        self.cur_rect = null;
        self.anim_active = false;
        self.entering = false;
        self.fade_out = false;
    }
};

fn insetRectI(r: wm_state.RectI, pad: i32) wm_state.RectI {
    const p = @max(0, pad);
    return .{
        .x = r.x + p,
        .y = r.y + p,
        .w = @max(16, r.w - p * 2),
        .h = @max(16, r.h - p * 2),
    };
}

fn lerpPreviewRectI(a: wm_state.RectI, b: wm_state.RectI, t: f32) wm_state.RectI {
    const tf: f64 = std.math.clamp(@as(f64, t), 0.0, 1.0);
    return .{
        .x = @intFromFloat(@round(@as(f64, @floatFromInt(a.x)) + @as(f64, @floatFromInt(b.x - a.x)) * tf)),
        .y = @intFromFloat(@round(@as(f64, @floatFromInt(a.y)) + @as(f64, @floatFromInt(b.y - a.y)) * tf)),
        .w = @max(16, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(a.w)) + @as(f64, @floatFromInt(b.w - a.w)) * tf)))),
        .h = @max(16, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(a.h)) + @as(f64, @floatFromInt(b.h - a.h)) * tf)))),
    };
}

fn applyDisplayConfigFromWallpaper(cfg: *const wallpaper.WallpaperConfig) void {
    if (cfg.output_cfg_count == 0 and cfg.display_scale < 1.0) return;
    var rules: [wallpaper.max_output_configs]river_protocol.WlrOutputRule = @splat(.{});
    for (cfg.output_cfgs[0..cfg.output_cfg_count], 0..) |oc, i| {
        rules[i].setName(oc.nameSlice());
        rules[i].enabled = if (oc.enabled) 1 else 0;
        rules[i].x = oc.x;
        rules[i].y = oc.y;
        rules[i].scale = std.math.clamp(oc.scale, 1.0, 3.0);
    }
    _ = river_protocol.applyDisplayOutputs(rules[0..cfg.output_cfg_count], cfg.display_scale);
}

fn applyInputConfigFromWallpaper(cfg: *const wallpaper.WallpaperConfig) void {
    const icfg: river_protocol.InputConfig = .{
        .tap_to_click = cfg.input_tap_to_click,
        .natural_scroll = cfg.input_natural_scroll,
        .disable_while_typing = cfg.input_dwt,
        .accel_flat = cfg.input_accel_flat,
        .pointer_accel = std.math.clamp(cfg.input_pointer_accel, -1.0, 1.0),
        .kb_repeat_rate = std.math.clamp(cfg.input_kb_repeat_rate, 10, 80),
        .kb_repeat_delay = std.math.clamp(cfg.input_kb_repeat_delay, 150, 800),
    };
    river_protocol.applyInputConfig(&icfg);
}

fn colorToRiverRgba32(col: ziui.Color) [4]u32 {
    const a = std.math.clamp(col.a, 0.0, 1.0);
    const scale: f64 = 4294967295.0;
    return .{
        @intFromFloat(@round(@as(f64, std.math.clamp(col.r * a, 0.0, 1.0)) * scale)),
        @intFromFloat(@round(@as(f64, std.math.clamp(col.g * a, 0.0, 1.0)) * scale)),
        @intFromFloat(@round(@as(f64, std.math.clamp(col.b * a, 0.0, 1.0)) * scale)),
        @intFromFloat(@round(@as(f64, a) * scale)),
    };
}

const TaskbarSlot = struct {
    active: bool = false,
    surf: ziui.wayland_multi.SurfaceId = -1,
    shell: river_protocol.ShellId = -1,
    ctx: ziui.SurfaceContext = .{},
    offset_synced: bool = false,
    dirty: bool = true,
    last_t: f64 = 0.0,

    fn destroy(self: *TaskbarSlot, host: *ziui.wayland_multi.MultiSurfaceHost, river: *river_protocol.RiverClient) void {
        if (!self.active) return;
        if (self.shell >= 0) river.destroyShellSurface(self.shell);
        if (self.surf >= 0) host.destroySurface(self.surf);
        self.ctx.deinitSurface();
        self.* = .{};
    }
};

fn commitRiverRender(
    wm: *wm_state.WmState,
    river: *river_protocol.RiverClient,
    shared: *const ziui.SharedUiResources,
    preview_shell: ?river_protocol.ShellId,
    popup: *const PopupHost,
    status: *const sys_status.SysStatus,
    notif_center: *const notifications.NotifCenter,
    notif_host: *const OverlayHost,
    osd_host: *const OverlayHost,
) void {
    const focused_col = colorToRiverRgba32(shared.theme.accent);
    const normal_col = colorToRiverRgba32(shared.theme.border);
    const out_r = wm.outputRect(wm.activeOutput());
    const ovs = [_]wm_state.OverlaySpec{
        .{ .shell_id = notif_host.shell_id, .rect = notif_center.notifRect(out_r) },
        .{ .shell_id = osd_host.shell_id, .rect = notif_center.osdRect(out_r, wm.taskbar_h) },
    };
    wm.applyRender(
        river,
        focused_col,
        normal_col,
        null,
        false,
        preview_shell,
        popup.backdrop_shell,
        popup.shell_id,
        popup.currentRect(wm, status),
        &ovs,
    );
}

fn computePollTimeoutMs(
    wm: *const wm_state.WmState,
    host: *const ziui.wayland_multi.MultiSurfaceHost,
    taskbars: *const [wm_state.max_outputs]TaskbarSlot,
    titlebars: *const [wm_state.max_windows]TitlebarSlot,
    preview: *const SnapPreviewHost,
    popup: *const PopupHost,
    notif_host: *const OverlayHost,
    osd_host: *const OverlayHost,
    notif_center: *const notifications.NotifCenter,
    clk_sec: i32,
    clk_msec: i32,
    loop_now: f64,
    now_ms: i64,
    status_poll_interval: f64,
    last_status_poll_t: f64,
    sni_timeout_ms: ?i32,
) i32 {
    var any_ready_now = false;
    for (taskbars) |*tb| {
        if (!tb.active) continue;
        if (tb.offset_synced and host.canDraw(tb.surf) and (wm.taskbar_dirty or tb.dirty or host.needsRedraw(tb.surf) or tb.ctx.needsRedraw())) {
            any_ready_now = true;
            break;
        }
    }
    for (wm.z_order[0..wm.z_len]) |wid| {
        const win = wm.getWindowConst(wid) orelse continue;
        if (!win.isVisibleForRender()) continue;
        const slot = &titlebars[@intCast(wid)];
        if (!slot.active) continue;
        const wants = win.titlebar_dirty or host.needsRedraw(slot.surf_id) or slot.ctx.needsRedraw();
        if (wants and slot.offset_synced and host.canDraw(slot.surf_id)) any_ready_now = true;
    }

    if (preview.surf) |ps| {
        if (preview.cur_rect orelse wm.snapPreviewRect()) |pr| {
            const rect_changed = !std.meta.eql(preview.drawn_rect, pr);
            const wants = rect_changed or preview.isAnimating() or host.needsRedraw(ps);
            // Same-rect redraws can draw immediately; geometry/first-frame changes wait for render_start
            if (wants and !rect_changed and host.canDraw(ps)) any_ready_now = true;
        }
    }

    if (popup.surf_id) |ms| {
        const wants = popup.dirty or popup.closing or host.needsRedraw(ms) or popup.ctx.needsRedraw();
        if (wants and popup.offset_synced and host.canDraw(ms)) any_ready_now = true;
        if (popup.closing and popup.remainingFadeOutMs(loop_now) == 0) any_ready_now = true;
    }
    if (notif_host.surf_id) |ns| {
        const wants = notif_host.dirty or host.needsRedraw(ns) or notif_host.ctx.needsRedraw();
        if (wants and notif_host.offset_synced and host.canDraw(ns)) any_ready_now = true;
    }
    if (osd_host.surf_id) |os| {
        const wants = osd_host.dirty or host.needsRedraw(os) or osd_host.ctx.needsRedraw();
        if (wants and osd_host.offset_synced and host.canDraw(os)) any_ready_now = true;
    }

    const ms_to_next_min: i32 = @max(50, (60 - clk_sec) * 1000 - clk_msec + 10);
    const rem_status_sec = @max(0.0, status_poll_interval - (loop_now - last_status_poll_t));
    const ms_to_next_status: i32 = @max(50, @as(i32, @intFromFloat(@ceil(rem_status_sec * 1000.0))));
    var idle_timeout_ms: i32 = @min(ms_to_next_status, ms_to_next_min);
    if (sni_timeout_ms) |st_ms| {
        idle_timeout_ms = @min(idle_timeout_ms, st_ms);
    }
    if (notif_center.nextTimeoutMs(now_ms)) |nt_ms| {
        idle_timeout_ms = @min(idle_timeout_ms, nt_ms);
    }
    if (popup.closing) {
        idle_timeout_ms = @min(idle_timeout_ms, popup.remainingFadeOutMs(loop_now));
    }
    if (wm.hasActiveWindowAnim() or preview.isAnimating()) {
        idle_timeout_ms = @min(idle_timeout_ms, 8);
    } else if (wm.nextClipHoldTimeoutMs(loop_now)) |ht_ms| {
        idle_timeout_ms = @min(idle_timeout_ms, ht_ms);
    }
    return if (any_ready_now) 0 else idle_timeout_ms;
}

fn drainRiverEvents(
    wm: *wm_state.WmState,
    river: *river_protocol.RiverClient,
    host: *ziui.wayland_multi.MultiSurfaceHost,
    shared: *ziui.SharedUiResources,
    allocator: std.mem.Allocator,
    titlebars: *[wm_state.max_windows]TitlebarSlot,
    popup: *PopupHost,
    status: *sys_status.SysStatus,
    notif_center: *notifications.NotifCenter,
    notif_host: *const OverlayHost,
    osd_host: *OverlayHost,
    preview_shell: ?river_protocol.ShellId,
) struct { running: bool, render_pending: bool, toggle_start_menu: bool } {
    var running = true;
    var render_pending = false;
    var toggle_start_menu = false;
    while (river.nextEvent()) |rev| {
        switch (rev) {
            .unavailable, .finished => {
                running = false;
                break;
            },
            .output_created => |id| wm.onOutputCreated(id),
            .output_removed => |id| wm.onOutputRemoved(id),
            .output_position => |p| wm.onOutputPosition(p.id, p.x, p.y),
            .output_dimensions => |d| wm.onOutputDimensions(d.id, d.w, d.h),
            .seat_created => |id| wm.onSeatCreated(id),
            .seat_removed => |id| wm.onSeatRemoved(id),
            .seat_pointer_enter => |p| wm.onPointerEnter(p.seat, p.win),
            .seat_pointer_leave => |sid| wm.onPointerLeave(sid),
            .seat_pointer_pos => |p| wm.onPointerPosition(p.seat, p.x, p.y),
            .seat_window_interaction => |wi| {
                sys_status.cancelTrayMenuRequest();
                if (popup.isOpen()) popup.close(wm, host, river);
                wm.onWindowInteraction(wi.win);
            },
            .seat_op_delta => |d| wm.onOpDelta(d.seat, d.dx, d.dy),
            .seat_op_release => |sid| wm.onOpRelease(sid),
            .window_created => |id| {
                sys_status.cancelTrayMenuRequest();
                if (popup.isOpen()) popup.close(wm, host, river);
                wm.onWindowCreated(id);
            },
            .window_closed => |id| {
                if (id >= 0 and id < @as(wm_state.WinId, @intCast(wm_state.max_windows))) {
                    titlebar_host.destroyTitlebarSlot(&titlebars[@intCast(id)], id, host, river);
                }
                if (popup.kind == .window_menu and popup.win_menu_id == id) {
                    popup.closeImmediate(wm, host, river);
                } else if (popup.activeKind() == .window_switcher) {
                    popup.sw_state.removeWindow(id);
                    if (popup.sw_state.count == 0) {
                        popup.closeImmediate(wm, host, river);
                    } else {
                        popup.dirty = true;
                    }
                }
                wm.onWindowClosed(id);
            },
            .window_dimensions => |d| wm.onWindowDimensions(d.id, d.w, d.h),
            .window_dimensions_hint => |h| wm.onWindowDimensionsHint(h.id, h.min_w, h.min_h, h.max_w, h.max_h),
            .window_deco_hint => |h| wm.onWindowDecorationHint(h.id, h.hint),
            .window_title => |t| wm.onWindowTitle(t.id, t.buf[0..t.len]),
            .window_app_id => |a| wm.onWindowAppId(a.id, a.buf[0..a.len]),
            .window_move_req => |r| wm.onPointerMoveStart(r.seat, r.id),
            .window_resize_req => |r| wm.onPointerResizeStart(r.seat, r.id, @intCast(@max(0, r.edges))),
            .window_minimize_req => |id| wm.onMinimizeRequested(id),
            .window_maximize_req => |id| wm.onSnapWindow(id, .maximized),
            .window_unmaximize_req => |id| wm.onSnapWindow(id, .none),
            .window_fullscreen_req => |fs| wm.onFullscreenRequested(fs.id, fs.output),
            .window_exit_fullscreen_req => |id| wm.onExitFullscreenRequested(id),
            .ptr_bind_pressed => |p| switch (p.action) {
                .move => wm.onPointerMoveStart(p.seat, null),
                .resize => wm.onPointerResizeStart(p.seat, null, 0),
            },
            .ptr_bind_released => |p| wm.onOpRelease(p.seat),
            .key_bind_pressed => |k| switch (k.action) {
                .close => wm.onCloseFocused(),
                .cycle_focus => {
                    sys_status.cancelTrayMenuRequest();
                    if (popup.isOpen()) popup.close(wm, host, river);
                    wm.onCycleFocus();
                },
                .spawn_term => {
                    sys_status.cancelTrayMenuRequest();
                    if (popup.isOpen()) popup.close(wm, host, river);
                    river_protocol.spawnTerminalDetached();
                },
                .exit_session => wm.should_exit_session = true,
                .vol_up => {
                    const next_pct = std.math.clamp(status.audio_pct + 5, 0, 100);
                    sys_status.setVolume(next_pct);
                    status.has_audio = true;
                    status.audio_muted = false;
                    status.audio_pct = next_pct;
                    notif_center.showOsd(@intFromFloat(host.monotonicSeconds() * 1000.0), .volume, next_pct);
                    osd_host.dirty = true;
                    wm.taskbar_dirty = true;
                },
                .vol_down => {
                    const next_pct = std.math.clamp(status.audio_pct - 5, 0, 100);
                    sys_status.setVolume(next_pct);
                    status.has_audio = true;
                    status.audio_muted = false;
                    status.audio_pct = next_pct;
                    notif_center.showOsd(@intFromFloat(host.monotonicSeconds() * 1000.0), .volume, next_pct);
                    osd_host.dirty = true;
                    wm.taskbar_dirty = true;
                },
                .vol_mute => {
                    const next_muted = !status.audio_muted;
                    sys_status.toggleMute();
                    status.has_audio = true;
                    status.audio_muted = next_muted;
                    const kind: notifications.OsdKind = if (next_muted) .muted else .volume;
                    notif_center.showOsd(@intFromFloat(host.monotonicSeconds() * 1000.0), kind, status.audio_pct);
                    osd_host.dirty = true;
                    wm.taskbar_dirty = true;
                },
                .bright_up => {
                    if (sys_status.adjustBrightness(5)) |pct| {
                        notif_center.showOsd(@intFromFloat(host.monotonicSeconds() * 1000.0), .brightness, pct);
                        osd_host.dirty = true;
                    }
                },
                .bright_down => {
                    if (sys_status.adjustBrightness(-5)) |pct| {
                        notif_center.showOsd(@intFromFloat(host.monotonicSeconds() * 1000.0), .brightness, pct);
                        osd_host.dirty = true;
                    }
                },
                .screenshot_full => {
                    sys_status.cancelTrayMenuRequest();
                    if (popup.isOpen() or popup.closing) popup.closeImmediate(wm, host, river);
                    river_protocol.spawnScreenshotDetached(false);
                },
                .screenshot_region => {
                    sys_status.cancelTrayMenuRequest();
                    if (popup.isOpen() or popup.closing) popup.closeImmediate(wm, host, river);
                    river_protocol.spawnScreenshotDetached(true);
                },
                .switcher_alt_next => {
                    sys_status.cancelTrayMenuRequest();
                    popup.openOrStepWindowSwitcher(wm, window_switcher.mod_bit_alt, false, shared, allocator, host, river);
                },
                .switcher_alt_prev => {
                    sys_status.cancelTrayMenuRequest();
                    popup.openOrStepWindowSwitcher(wm, window_switcher.mod_bit_alt, true, shared, allocator, host, river);
                },
                .switcher_super_next => {
                    sys_status.cancelTrayMenuRequest();
                    popup.openOrStepWindowSwitcher(wm, window_switcher.mod_bit_super, false, shared, allocator, host, river);
                },
                .switcher_super_prev => {
                    sys_status.cancelTrayMenuRequest();
                    popup.openOrStepWindowSwitcher(wm, window_switcher.mod_bit_super, true, shared, allocator, host, river);
                },
                .snap_left => {
                    if (wm.focused_win) |fid| wm.onSnapWindow(fid, .left_half);
                },
                .snap_right => {
                    if (wm.focused_win) |fid| wm.onSnapWindow(fid, .right_half);
                },
                .snap_up => {
                    if (wm.focused_win) |fid| wm.onSnapWindow(fid, .maximized);
                },
                .snap_down => {
                    if (wm.focused_win) |fid| {
                        if (wm.getWindow(fid)) |w| {
                            if (w.snap_state != .none) {
                                wm.onSnapWindow(fid, .none);
                            } else {
                                wm.onMinimizeRequested(fid);
                            }
                        }
                    }
                },
                .start_menu => {
                    toggle_start_menu = true;
                },
                .toggle_fullscreen => {
                    if (wm.focused_win) |fid| {
                        wm.onToggleFullscreen(fid);
                    }
                },
                .lock_screen => {
                    river_protocol.lockScreen();
                },
            },
            .manage_start => {
                if (render_pending) {
                    commitRiverRender(wm, river, shared, preview_shell, popup, status, notif_center, notif_host, osd_host);
                    render_pending = false;
                }
                wm.applyManage(river);
            },
            .render_start => {
                render_pending = true;
            },
        }
    }
    return .{ .running = running, .render_pending = render_pending, .toggle_start_menu = toggle_start_menu };
}

fn reconcileAndRenderTaskbars(
    io: std.Io,
    wm: *wm_state.WmState,
    status: *sys_status.SysStatus,
    registry: *app_registry.AppRegistry,
    icons: *icon_atlas.IconAtlas,
    icon_loader: *app_icons.AppIconLoader,
    popup: *PopupHost,
    shared: *ziui.SharedUiResources,
    allocator: std.mem.Allocator,
    host: *ziui.wayland_multi.MultiSurfaceHost,
    river: *river_protocol.RiverClient,
    taskbars: *[wm_state.max_outputs]TaskbarSlot,
    tray_menu_output: *wm_state.OutId,
    last_status_poll_t: *f64,
    loop_now: f64,
    clk_txt: []const u8,
    render_pending: bool,
) void {
    if (wm.taskbar_dirty) {
        wm.taskbar_dirty = false;
        for (taskbars) |*tb| {
            if (tb.active) tb.dirty = true;
        }
    }

    for (0..wm_state.max_outputs) |idx| {
        const tb = &taskbars[idx];
        if (!wm.outputs[idx].alive) {
            if (tb.active) {
                tb.destroy(host, river);
                wm.taskbar_shells[idx] = null;
            }
            continue;
        }

        const out_id: wm_state.OutId = @intCast(idx);
        const tb_rect = wm.taskbarRectForOutput(out_id);
        if (!tb.active) {
            const surf = host.createShellSurface(tb_rect.w, tb_rect.h, true) catch continue;
            const wl_s = host.rawWlSurface(surf) orelse {
                host.destroySurface(surf);
                continue;
            };
            const shell = river.attachShellSurface(wl_s) catch {
                host.destroySurface(surf);
                continue;
            };
            const ctx = ziui.SurfaceContext.initShared(shared, allocator, 128) catch {
                river.destroyShellSurface(shell);
                host.destroySurface(surf);
                continue;
            };
            tb.* = .{
                .active = true,
                .surf = surf,
                .shell = shell,
                .ctx = ctx,
                .offset_synced = false,
                .dirty = true,
                .last_t = host.monotonicSeconds(),
            };
            wm.taskbar_shells[idx] = shell;
        }

        host.resizeSurface(tb.surf, tb_rect.w, tb_rect.h);

        const can_commit_tb = tb.offset_synced or render_pending;
        const should_draw_tb = can_commit_tb and host.canDraw(tb.surf) and (tb.dirty or host.needsRedraw(tb.surf) or tb.ctx.needsRedraw());
        if (!should_draw_tb) continue;

        tb.dirty = false;

        const now = host.monotonicSeconds();
        const dt = std.math.clamp(@as(f32, @floatCast(now - tb.last_t)), 1.0 / 240.0, 0.05);
        tb.last_t = now;

        const sz = host.surfaceSize(tb.surf);
        const tb_dpi = @max(1.0, @as(f32, @floatFromInt(sz.fb_w)) / @max(1.0, sz.logical_w));
        const win_icon_px: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(16.0 * tb_dpi))), 16, 48);
        var win_icons: [wm_state.max_windows]?icon_atlas.IconRegion = @splat(null);
        for (wm.taskbar_order[0..wm.taskbar_len]) |wid| {
            if (wid < 0 or wid >= @as(wm_state.WinId, @intCast(wm_state.max_windows))) continue;
            const win = wm.getWindowConst(wid) orelse continue;
            win_icons[@intCast(wid)] = icon_loader.resolveWindowIcon(
                io,
                allocator,
                icons,
                registry,
                win.appIdSlice(),
                win_icon_px,
            );
        }

        if (icons.takeDirtyRows()) |dirty| {
            host.uploadIconAtlasRows(tb.surf, dirty.y0, dirty.y1 - dirty.y0, dirty.rgba_pixels);
        }

        const active_tb_popup = popup.taskbarPopup();
        var icon_nodes: taskbar.TaskbarIconNodes = .{};
        const tb_mouse_released = tb.ctx.input.mouse_released;
        tb.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
        const act = taskbar.renderTaskbarEx(&tb.ctx, wm, status, clk_txt, active_tb_popup, &win_icons, &icon_nodes);
        tb.ctx.endFrame();
        taskbar.drawTaskbarIcons(&tb.ctx, status, active_tb_popup, &icon_nodes, host.iconAtlasTexId());

        switch (act) {
            .none => {
                if (tb_mouse_released and popup.isOpen()) {
                    popup.close(wm, host, river);
                }
            },
            .toggle_start_menu => {
                if (popup.activeKind() == .start_menu) {
                    popup.close(wm, host, river);
                } else {
                    if (registry.refreshIfChanged()) {
                        popup.invalidateAppIcons();
                        icon_loader.clearNegativeCache();
                    }
                    popup.openStartMenu(wm, out_id, shared, allocator, host, river);
                }
            },
            .toggle_audio_panel => {
                sys_status.cancelTrayMenuRequest();
                if (popup.activeKind() == .audio_panel) {
                    popup.close(wm, host, river);
                } else {
                    last_status_poll_t.* = loop_now;
                    _ = status.refreshSystem();
                    popup.openAudioPanel(wm, out_id, status, shared, allocator, host, river);
                }
            },
            .toggle_bluetooth_panel => {
                sys_status.cancelTrayMenuRequest();
                if (popup.activeKind() == .bluetooth_panel) {
                    popup.close(wm, host, river);
                } else {
                    last_status_poll_t.* = loop_now;
                    status.refreshBluetooth();
                    popup.openBluetoothPanel(wm, out_id, shared, allocator, host, river);
                }
            },
            .toggle_wifi_panel => {
                sys_status.cancelTrayMenuRequest();
                if (popup.activeKind() == .wifi_panel) {
                    popup.close(wm, host, river);
                } else {
                    last_status_poll_t.* = loop_now;
                    status.refreshWifi();
                    popup.openWifiPanel(wm, out_id, shared, allocator, host, river);
                }
            },
            .toggle_battery_panel => {
                sys_status.cancelTrayMenuRequest();
                if (popup.activeKind() == .battery_panel) {
                    popup.close(wm, host, river);
                } else {
                    last_status_poll_t.* = loop_now;
                    _ = status.refreshSystem();
                    popup.openBatteryPanel(wm, out_id, shared, allocator, host, river);
                }
            },
            .toggle_notif_panel => {
                sys_status.cancelTrayMenuRequest();
                if (popup.activeKind() == .notif_panel) {
                    popup.close(wm, host, river);
                } else {
                    popup.openNotifPanel(wm, out_id, shared, allocator, host, river);
                }
            },
            .toggle_window => |wid| {
                sys_status.cancelTrayMenuRequest();
                if (popup.isOpen()) popup.close(wm, host, river);
                wm.onTaskbarToggleWindow(wid);
            },
            .context_window => |cw| {
                sys_status.cancelTrayMenuRequest();
                if (popup.activeKind() == .window_menu and popup.win_menu_id == cw.id) {
                    popup.close(wm, host, river);
                } else if (wm.getWindowConst(cw.id) != null) {
                    popup.openWindowMenu(wm, out_id, cw.id, cw.anchor_x, shared, allocator, host, river);
                }
            },
            .activate_tray => |ti| {
                sys_status.cancelTrayMenuRequest();
                if (popup.isOpen()) popup.close(wm, host, river);
                sys_status.activateTray(ti, tb_rect.x + tb_rect.w - 140, tb_rect.y);
            },
            .context_tray => |ti| {
                if (popup.isOpen()) popup.close(wm, host, river);
                tray_menu_output.* = out_id;
                if (!status.requestTrayMenuAsync(ti)) {
                    sys_status.contextMenuTray(ti, tb_rect.x + tb_rect.w - 140, tb_rect.y);
                }
            },
        }

        if (render_pending) {
            river.syncShellNextCommit(tb.shell);
            tb.offset_synced = true;
        }
        host.renderSurface(tb.surf, &tb.ctx, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 });
    }
}

fn reconcileSnapPreview(
    preview: *SnapPreviewHost,
    wm: *wm_state.WmState,
    shared: *const ziui.SharedUiResources,
    host: *ziui.wayland_multi.MultiSurfaceHost,
    river: *river_protocol.RiverClient,
    now_sec: f64,
    render_pending: bool,
) void {
    const anim_enabled = (wm.window_anim_ms > 0);
    const target_opt = wm.snapPreviewRect();
    var alpha: f32 = 1.0;

    if (target_opt) |target| {
        if (!std.meta.eql(preview.target_rect, target) or preview.fade_out) {
            const was_visible = (preview.cur_rect != null and !preview.fade_out);
            preview.from_rect = if (preview.cur_rect) |cr| cr else insetRectI(target, 16);
            preview.target_rect = target;
            preview.fade_out = false;
            preview.entering = !was_visible;
            if (anim_enabled) {
                preview.anim_start_t = now_sec;
                preview.anim_dur_s = @max(0.06, @min(0.14, @as(f64, @floatFromInt(wm.window_anim_ms)) / 1500.0));
                preview.anim_active = true;
                preview.cur_rect = preview.from_rect;
            } else {
                preview.anim_active = false;
                preview.cur_rect = target;
            }
            wm.manage_dirty = true;
        }
        if (preview.anim_active) {
            const raw_t: f32 = std.math.clamp(@as(f32, @floatCast((now_sec - preview.anim_start_t) / @max(0.001, preview.anim_dur_s))), 0.0, 1.0);
            const eased = ziui.motion.wp_impl.wpEaseOut(raw_t);
            preview.cur_rect = lerpPreviewRectI(preview.from_rect, target, eased);
            alpha = if (preview.entering) (0.30 + 0.70 * eased) else 1.0;
            if (raw_t >= 1.0) {
                preview.anim_active = false;
                preview.entering = false;
                preview.cur_rect = target;
                alpha = 1.0;
            } else {
                wm.manage_dirty = true;
            }
        } else {
            preview.cur_rect = target;
            alpha = 1.0;
        }
    } else if (preview.surf != null) {
        if (!anim_enabled) {
            preview.destroy(wm, host, river);
            wm.manage_dirty = true;
            return;
        }
        if (!preview.fade_out) {
            preview.fade_out = true;
            preview.anim_active = false;
            preview.target_rect = null;
            preview.from_rect = preview.cur_rect orelse preview.drawn_rect orelse wm_state.RectI{};
            preview.anim_start_t = now_sec;
            preview.anim_dur_s = 0.095;
        }
        const raw_t: f32 = std.math.clamp(@as(f32, @floatCast((now_sec - preview.anim_start_t) / @max(0.001, preview.anim_dur_s))), 0.0, 1.0);
        if (raw_t >= 1.0) {
            preview.destroy(wm, host, river);
            wm.manage_dirty = true;
            return;
        }
        const eased = ziui.motion.wp_impl.wpEaseOut(raw_t);
        preview.cur_rect = lerpPreviewRectI(preview.from_rect, insetRectI(preview.from_rect, 10), eased);
        alpha = 1.0 - eased;
        wm.manage_dirty = true;
    } else {
        wm.snap_preview_visual_rect = null;
        return;
    }

    const pr = preview.cur_rect orelse return;
    wm.snap_preview_visual_rect = pr;

    if (preview.surf == null) {
        if (host.createShellSurface(pr.w, pr.h, true)) |sid| {
            host.setInputRegion(sid, .{ .x = 0, .y = 0, .w = 0, .h = 0 });
            if (host.rawWlSurface(sid)) |wl_s| {
                if (river.attachShellSurface(wl_s)) |sh_id| {
                    preview.surf = sid;
                    preview.shell = sh_id;
                    preview.drawn_rect = null;
                    wm.manage_dirty = true;
                } else |_| {
                    host.destroySurface(sid);
                }
            } else {
                host.destroySurface(sid);
            }
        } else |_| {}
    }
    if (preview.surf) |ps| {
        host.resizeSurface(ps, pr.w, pr.h);
        const rect_changed = !std.meta.eql(preview.drawn_rect, pr);
        const alpha_changed = @abs(alpha - preview.drawn_alpha) > 0.01;
        const wants = rect_changed or alpha_changed or host.needsRedraw(ps);
        if (wants) {
            if (rect_changed and !render_pending) {
                // Wait for render_start so setShellPosition(pr.x, pr.y) lands atomically with the new buffer
                wm.manage_dirty = true;
            } else if (host.canDraw(ps)) {
                const sz = host.surfaceSize(ps);
                preview.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, 1.0 / 60.0);
                preview.ctx.endFrame();
                const rend = preview.ctx.renderer2dPtr();
                const acc = shared.theme.accent;
                const fill_col = ziui.renderer2d.packRgba(acc.r, acc.g, acc.b, 0.20 * alpha);
                const border_col = ziui.renderer2d.packRgba(acc.r, acc.g, acc.b, 0.85 * alpha);
                rend.pushRoundedRect(0, 0, sz.logical_w, sz.logical_h, 6.0, fill_col, 2.0, border_col);
                if (render_pending) {
                    if (preview.shell) |psh| river.syncShellNextCommit(psh);
                }
                host.renderSurface(ps, &preview.ctx, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 });
                preview.drawn_rect = pr;
                preview.drawn_alpha = alpha;
            }
        }
    }
}

fn reconcileNotificationsAndOsd(
    notif_center: *notifications.NotifCenter,
    notif_host: *OverlayHost,
    osd_host: *OverlayHost,
    wm: *wm_state.WmState,
    shared: *ziui.SharedUiResources,
    allocator: std.mem.Allocator,
    host: *ziui.wayland_multi.MultiSurfaceHost,
    river: *river_protocol.RiverClient,
    render_pending: bool,
) void {
    const out_r = wm.outputRect(wm.activeOutput());
    const cur_notif_rect = notif_center.notifRect(out_r);
    notif_host.syncRect(cur_notif_rect, shared, allocator, 64, wm, host, river);
    if (notif_host.surf_id) |ns| {
        const wants_draw = notif_host.dirty or host.needsRedraw(ns) or notif_host.ctx.needsRedraw();
        const can_draw = (render_pending or notif_host.offset_synced) and host.canDraw(ns);
        if (wants_draw and can_draw) {
            if (cur_notif_rect != null) {
                notif_host.dirty = false;
                const now = host.monotonicSeconds();
                const dt = std.math.clamp(@as(f32, @floatCast(now - notif_host.last_t)), 1.0 / 240.0, 0.05);
                notif_host.last_t = now;
                const sz = host.surfaceSize(ns);
                notif_host.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
                const dismissed = notifications.renderNotifications(&notif_host.ctx, notif_center);
                notif_host.ctx.endFrame();

                var dismissed_this_frame = false;
                if (dismissed) |did| {
                    if (notif_center.closeNotification(did)) {
                        sys_status.emitNotifClosed(did, notifications.close_reason_dismissed);
                        notif_host.dirty = true;
                        dismissed_this_frame = true;
                        if (notif_center.count == 0) {
                            notif_host.destroy(wm, host, river);
                        }
                    }
                }
                if (!dismissed_this_frame and notif_host.surf_id != null) {
                    if (render_pending) {
                        if (notif_host.shell_id) |nsh| river.syncShellNextCommit(nsh);
                        notif_host.offset_synced = true;
                    }
                    host.renderSurface(ns, &notif_host.ctx, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 });
                }
            }
        }
    }

    const cur_osd_rect = notif_center.osdRect(out_r, wm.taskbar_h);
    osd_host.syncRect(cur_osd_rect, shared, allocator, 32, wm, host, river);
    if (osd_host.surf_id) |os| {
        const wants_draw = osd_host.dirty or host.needsRedraw(os) or osd_host.ctx.needsRedraw();
        const can_draw = (render_pending or osd_host.offset_synced) and host.canDraw(os);
        if (wants_draw and can_draw) {
            if (cur_osd_rect != null) {
                osd_host.dirty = false;
                const now = host.monotonicSeconds();
                const dt = std.math.clamp(@as(f32, @floatCast(now - osd_host.last_t)), 1.0 / 240.0, 0.05);
                osd_host.last_t = now;
                const sz = host.surfaceSize(os);
                osd_host.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
                notifications.renderOsd(&osd_host.ctx, &notif_center.osd);
                osd_host.ctx.endFrame();

                if (render_pending) {
                    if (osd_host.shell_id) |osh| river.syncShellNextCommit(osh);
                    osd_host.offset_synced = true;
                }
                host.renderSurface(os, &osd_host.ctx, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 });
            }
        }
    }
}

pub fn main(init: std.process.Init) !void {
    if (builtin.target.os.tag != .linux) {
        std.debug.print("ziui-desktop is a Linux River Wayland window manager.\n", .{});
        return;
    }

    // Avoid zombie processes from spawned desktop apps and ensure standard desktop env vars
    river_protocol.ignoreSigchld();
    river_protocol.initSessionEnv();

    const io = init.io;
    const env_map = init.environ_map;
    const allocator = std.heap.c_allocator;

    var host = try ziui.wayland_multi.MultiSurfaceHost.init();
    defer host.deinit();

    const wl_display = host.rawDisplay() orelse return error.MissingWaylandDisplay;
    var river = try river_protocol.RiverClient.init(wl_display);
    defer river.deinit();
    _ = river_protocol.initInputConfig(wl_display);
    defer river_protocol.shutdownInputConfig();

    var shared: ziui.SharedUiResources = .{};
    if (!shared.setupCpuOnly(1.0)) return error.SharedResourcesInitFailed;
    defer shared.shutdown();

    var wm: wm_state.WmState = .{};

    // Scan installed .desktop applications & initialize SNI system tray + status
    var registry: app_registry.AppRegistry = .{};
    registry.scanSystem();

    var icons = try icon_atlas.IconAtlas.init(allocator);
    defer icons.deinit();

    var icon_loader = app_icons.AppIconLoader.init(io, env_map);

    const sni_ok = sys_status.sniInit();
    defer if (sni_ok) sys_status.sniShutdown();

    // Export Wayland session env to D-Bus / systemd --user and activate graphical-session.target
    // via a persistent transient session unit (graphical-session.target sets RefuseManualStart=yes
    // and StopWhenUnneeded=yes). Runs after SNI/Notifications registration so user services attach cleanly.
    river_protocol.spawnCommandDetached(
        "(dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE 2>/dev/null || " ++
            "systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE) && " ++
            "(systemctl --user stop ziui-session.service 2>/dev/null || true) && " ++
            "(systemctl --user reset-failed ziui-session.service 2>/dev/null || true) && " ++
            "systemd-run --user --collect -u ziui-session -p BindsTo=graphical-session.target " ++
            "-p After=graphical-session-pre.target -p RemainAfterExit=yes true",
        false,
    );
    defer river_protocol.spawnCommandDetached("systemctl --user stop ziui-session.service 2>/dev/null", false);

    var status: sys_status.SysStatus = .{};
    _ = status.refreshSystem();
    if (sni_ok) {
        _ = sys_status.sniDispatch();
        status.refreshTray();
        status.syncTrayIcons(&icons);
    }

    // Per-output taskbar slots (created/destroyed dynamically on monitor hot-plug)
    var taskbars: [wm_state.max_outputs]TaskbarSlot = @splat(.{});
    defer {
        for (&taskbars) |*tb| tb.destroy(&host, &river);
    }

    // Mount bottommost static wl_shm wallpaper surfaces (per-output hot-plug)
    var wp = WallpaperHost.init(io, allocator, env_map, &wm, &shared, &host, &river);
    defer wp.deinit(&host, &river);

    // Apply initial desktop appearance settings from desktop.conf and start inotify watch
    shared.setAccentColor(wp.cfg.accent_color);
    wm.taskbar_h = std.math.clamp(wp.cfg.taskbar_height, 32, 52);
    wm.window_anim_ms = std.math.clamp(wp.cfg.window_anim_ms, 0, 350);
    wm.setAnimTime(host.monotonicSeconds());
    applyDisplayConfigFromWallpaper(&wp.cfg);
    applyInputConfigFromWallpaper(&wp.cfg);
    river_protocol.applyIdleConfig(wp.cfg.power_lock_sec, wp.cfg.power_screen_off_sec, wp.cfg.power_lock_before_sleep);
    defer river_protocol.stopIdleDaemon();
    icon_loader.setThemeMode(wp.cfg.theme_mode);
    icon_loader.setPreferredTheme(io, wp.cfg.iconThemeSlice());
    var cfg_dir_buf: [512]u8 = undefined;
    var cfg_file_buf: [512]u8 = undefined;
    const cfg_watch_fd: i32 = if (wallpaper_host.resolveConfigPath(env_map, &cfg_dir_buf, &cfg_file_buf)) |cp| blk: {
        std.Io.Dir.cwd().createDirPath(io, cp.dir) catch {};
        break :blk river_protocol.initConfigWatch(cp.dir);
    } else -1;
    defer river_protocol.closeConfigWatch(cfg_watch_fd);

    var titlebars: [wm_state.max_windows]TitlebarSlot = @splat(.{});
    defer {
        for (0..wm_state.max_windows) |i| {
            titlebar_host.destroyTitlebarSlot(&titlebars[i], @intCast(i), &host, &river);
        }
    }

    // Lazily created translucent Aero Snap preview overlay (click-through, behind dragged window)
    var preview: SnapPreviewHost = .{
        .ctx = try ziui.SurfaceContext.initShared(&shared, allocator, 16),
    };
    defer preview.deinit(&host, &river);

    var popup: PopupHost = .{
        .fade_out_sec = @as(f64, @floatFromInt(std.math.clamp(wp.cfg.popup_fade_ms, 0, 500))) / 1000.0,
    };
    defer popup.closeImmediate(&wm, &host, &river);

    var notif_center: notifications.NotifCenter = .{};
    var notif_host: OverlayHost = .{};
    defer notif_host.destroy(&wm, &host, &river);
    var osd_host: OverlayHost = .{};
    defer osd_host.destroy(&wm, &host, &river);

    var running = true;
    var tray_menu_output: wm_state.OutId = 0;
    var last_status_poll_t: f64 = host.monotonicSeconds();
    var last_worker_gen: u32 = sys_status.workerGen();
    var last_clock_min: i64 = -1;

    while (running) {
        const loop_now = host.monotonicSeconds();
        const now_ms: i64 = @intFromFloat(loop_now * 1000.0);

        // Expire transient notifications and OSD overlay
        var expired_ids: [notifications.max_visible]u32 = undefined;
        const tick_res = notif_center.tickExpired(now_ms, &expired_ids);
        for (expired_ids[0..tick_res.closed_count]) |cid| {
            sys_status.emitNotifClosed(cid, notifications.close_reason_expired);
        }
        if (tick_res.notif_changed) notif_host.dirty = true;
        if (tick_res.osd_changed) osd_host.dirty = true;
        const status_poll_interval: f64 = switch (popup.activeKind()) {
            .audio_panel, .wifi_panel, .battery_panel => 3.0,
            .bluetooth_panel => if (status.bt_discovering) 2.0 else 3.0,
            else => 15.0,
        };
        const timer_due = (loop_now - last_status_poll_t >= status_poll_interval);
        const cur_worker_gen = sys_status.workerGen();
        if (timer_due or cur_worker_gen != last_worker_gen) {
            if (timer_due) last_status_poll_t = loop_now;
            last_worker_gen = cur_worker_gen;
            if (status.refreshSystemWith(timer_due)) {
                wm.taskbar_dirty = true;
                if (popup.activeKind() == .audio_panel) {
                    if (popup.ctx.active_key == 0) {
                        popup.sp_state.vol_pct = std.math.clamp(status.audio_pct, 0, 100);
                    }
                    popup.dirty = true;
                } else if (popup.activeKind() == .battery_panel) {
                    popup.dirty = true;
                }
            }
            // Keep open Wi-Fi list synced after async radio toggle, scan, or connect (skip while typing password)
            if (popup.activeKind() == .wifi_panel and !popup.sp_state.hasWifiSelection()) {
                status.refreshWifiWith(timer_due);
                popup.dirty = true;
            }
            if (popup.activeKind() == .bluetooth_panel) {
                status.refreshBluetoothWith(timer_due);
                popup.dirty = true;
            }
        }
        var clk_buf: [16]u8 = undefined;
        const clk = river_protocol.localClock();
        const clk_txt = ziui.formatLabel(&clk_buf, "{d:0>2}:{d:0>2}", .{
            @as(u32, @intCast(@max(0, clk.hour))),
            @as(u32, @intCast(@max(0, clk.min))),
        }, "00:00");
        if (clk.epoch_min != last_clock_min) {
            last_clock_min = clk.epoch_min;
            wm.taskbar_dirty = true;
        }

        const sni_timeout_ms = sys_status.sniTimeoutMs();
        const timeout_ms = computePollTimeoutMs(
            &wm,
            &host,
            &taskbars,
            &titlebars,
            &preview,
            &popup,
            &notif_host,
            &osd_host,
            &notif_center,
            clk.sec,
            clk.msec,
            loop_now,
            now_ms,
            status_poll_interval,
            last_status_poll_t,
            sni_timeout_ms,
        );

        const extra_fds = [_]i32{ sys_status.sniFd(), sys_status.workerFd(), cfg_watch_fd, wp.wakeFd() };
        var extra_ready = [_]bool{ false, false, false, false };
        if (!host.pollWithFds(timeout_ms, &extra_fds, &extra_ready)) break;
        const frame_now = host.monotonicSeconds();
        _ = wm.tickWindowAnims(frame_now);
        if (extra_ready[3]) {
            wp.drainWakeFd();
        }
        if (extra_ready[2] and river_protocol.drainConfigWatch(cfg_watch_fd)) {
            if (wallpaper_host.loadWallpaperConfigOpt(io, env_map)) |new_cfg| {
                const prev_cfg = wp.cfg;
                wp.cfg = new_cfg;
                var icons_reset_needed = false;
                if (new_cfg.theme_mode != prev_cfg.theme_mode or new_cfg.accent_color != prev_cfg.accent_color) {
                    if (new_cfg.theme_mode != prev_cfg.theme_mode) {
                        shared.setThemeMode(new_cfg.theme_mode);
                        icon_loader.setThemeMode(new_cfg.theme_mode);
                        icons_reset_needed = true;
                    }
                    if (new_cfg.accent_color != prev_cfg.accent_color) {
                        shared.setAccentColor(new_cfg.accent_color);
                    }
                    wm.taskbar_dirty = true;
                    wm.manage_dirty = true;
                    notif_host.dirty = true;
                    osd_host.dirty = true;
                    if (popup.isOpen()) popup.dirty = true;
                    for (wm.z_order[0..wm.z_len]) |wid| {
                        if (wm.getWindow(wid)) |w| w.titlebar_dirty = true;
                    }
                }
                const new_tb_h = std.math.clamp(new_cfg.taskbar_height, 32, 52);
                if (new_tb_h != wm.taskbar_h) {
                    wm.onTaskbarHeightChanged(new_tb_h);
                    if (popup.isOpen()) popup.dirty = true;
                }
                popup.fade_out_sec = @as(f64, @floatFromInt(std.math.clamp(new_cfg.popup_fade_ms, 0, 500))) / 1000.0;
                wm.window_anim_ms = std.math.clamp(new_cfg.window_anim_ms, 0, 350);
                const outputs_changed = !new_cfg.outputConfigsEqual(&prev_cfg);
                const scale_changed = new_cfg.display_scale >= 1.0 and @abs(new_cfg.display_scale - prev_cfg.display_scale) > 0.005;
                if (outputs_changed or scale_changed) {
                    applyDisplayConfigFromWallpaper(&new_cfg);
                }
                if (!new_cfg.inputConfigsEqual(&prev_cfg)) {
                    applyInputConfigFromWallpaper(&new_cfg);
                }
                if (!new_cfg.powerConfigsEqual(&prev_cfg)) {
                    river_protocol.applyIdleConfig(new_cfg.power_lock_sec, new_cfg.power_screen_off_sec, new_cfg.power_lock_before_sleep);
                }
                if (!std.mem.eql(u8, new_cfg.iconThemeSlice(), prev_cfg.iconThemeSlice())) {
                    icon_loader.setPreferredTheme(io, new_cfg.iconThemeSlice());
                    icons_reset_needed = true;
                }
                if (icons_reset_needed) {
                    icons.clear();
                    status.syncTrayIcons(&icons);
                    popup.invalidateAppIcons();
                    wm.taskbar_dirty = true;
                    if (popup.isOpen()) popup.dirty = true;
                }
                const wp_changed = new_cfg.mode != prev_cfg.mode or
                    new_cfg.fit != prev_cfg.fit or
                    new_cfg.color != prev_cfg.color or
                    new_cfg.use_theme_color != prev_cfg.use_theme_color or
                    !std.mem.eql(u8, new_cfg.pathSlice(), prev_cfg.pathSlice()) or
                    (new_cfg.theme_mode != prev_cfg.theme_mode and new_cfg.use_theme_color and
                        (new_cfg.mode == .solid or new_cfg.fit == .contain or new_cfg.fit == .center));
                if (wp_changed) wp.dirty = true;
            }
        }
        if (extra_ready[1]) {
            sys_status.workerDrain();
        }
        if ((extra_ready[0] or sni_timeout_ms != null) and sys_status.sniDispatch()) {
            status.refreshTray();
            status.syncTrayIcons(&icons);
            wm.taskbar_dirty = true;
        }
        if (status.takeReadyTrayMenu()) |ready| {
            const tm_out = if (wm.getOutputConst(tray_menu_output) != null) tray_menu_output else wm.activeOutput();
            if (ready.item_count > 0) {
                popup.openTrayMenu(&wm, tm_out, ready.item_count, &shared, allocator, &host, &river);
            } else if (ready.fallback_context) {
                const tr = wm.taskbarRectForOutput(tm_out);
                sys_status.contextMenuTray(ready.tray_idx, tr.x + tr.w - 140, tr.y);
            }
        }
        // Always drain queued D-Bus notifications in memory
        while (sys_status.popNotifEvent()) |nev| {
            const ev_now_ms: i64 = @intFromFloat(host.monotonicSeconds() * 1000.0);
            if (nev.kind == 1) {
                if (notif_center.pushNotificationWithTime(ev_now_ms, nev.id, nev.urgency, nev.expire_ms, nev.appSlice(), nev.summarySlice(), nev.bodySlice(), clk_txt)) |evicted_id| {
                    sys_status.emitNotifClosed(evicted_id, notifications.close_reason_expired);
                }
                notif_host.dirty = true;
                if (popup.activeKind() == .notif_panel) popup.dirty = true;
            } else if (nev.kind == 2) {
                if (notif_center.closeNotification(nev.id)) {
                    sys_status.emitNotifClosed(nev.id, notifications.close_reason_closed_by_call);
                    notif_host.dirty = true;
                }
            }
        }

        // 1. Drain Wayland pointer/keyboard events for taskbar, active popup, backdrop, and SSD titlebars
        while (host.nextEvent()) |sev| {
            if (popup.backdrop_surf != null and sev.surface_id == popup.backdrop_surf.?) {
                if (sev.event.kind == .mouse_down) {
                    popup.close(&wm, &host, &river);
                }
            } else if (popup.surf_id != null and sev.surface_id == popup.surf_id.?) {
                if (!popup.closing) {
                    popup.ctx.handleEvent(&sev.event);
                    popup.dirty = true;
                }
            } else if (notif_host.surf_id != null and sev.surface_id == notif_host.surf_id.?) {
                notif_host.ctx.handleEvent(&sev.event);
                notif_host.dirty = true;
            } else {
                var handled_tb = false;
                for (&taskbars) |*tb| {
                    if (tb.active and tb.surf == sev.surface_id) {
                        tb.ctx.handleEvent(&sev.event);
                        tb.dirty = true;
                        handled_tb = true;
                        break;
                    }
                }
                if (handled_tb) continue;
                for (0..wm_state.max_windows) |i| {
                    if (!titlebars[i].active) continue;
                    if (titlebars[i].surf_id == sev.surface_id) {
                        if (sev.event.kind == .mouse_down) sys_status.cancelTrayMenuRequest();
                        titlebars[i].ctx.handleEvent(&sev.event);
                        if (wm.getWindow(@intCast(i))) |w| w.titlebar_dirty = true;
                        break;
                    }
                    if (titlebars[i].resize_surf != null and titlebars[i].resize_surf.? == sev.surface_id) {
                        const edges = titlebar_host.hitTestResizeEdges(sev.event.mouse_x, sev.event.mouse_y, titlebars[i].resize_w, titlebars[i].resize_h);
                        if (sev.event.kind == .mouse_move) {
                            host.setCursorShape(titlebar_host.cursorShapeForResizeEdges(edges));
                        } else if (sev.event.kind == .mouse_down and sev.event.mouse_button == .left and edges != 0) {
                            sys_status.cancelTrayMenuRequest();
                            if (popup.isOpen()) popup.close(&wm, &host, &river);
                            if (wm.primarySeatId()) |seat_id| {
                                wm.onPointerResizeStart(seat_id, @intCast(i), edges);
                            }
                        }
                        break;
                    }
                }
            }
        }

        // Commit Alt+Tab / Super+Tab window switcher as soon as the held modifier is released
        if (popup.activeKind() == .window_switcher) {
            if (popup.surf_id) |sw_sid| {
                if (host.keyboardSurfaceId() == sw_sid) {
                    popup.sw_state.seen_kb_enter = true;
                }
                if (popup.sw_state.seen_kb_enter and
                    popup.sw_state.hold_mod_mask != 0 and
                    (host.currentModifiers() & popup.sw_state.hold_mod_mask) == 0)
                {
                    popup.commitWindowSwitcher(&wm, &host, &river);
                }
            }
        }

        // 2. Drain River WM events (including manage_start & render_start)
        const river_step = drainRiverEvents(&wm, &river, &host, &shared, allocator, &titlebars, &popup, &status, &notif_center, &notif_host, &osd_host, preview.shell);
        running = river_step.running;
        if (!running) break;
        const render_pending = river_step.render_pending;
        if (river_step.toggle_start_menu) {
            sys_status.cancelTrayMenuRequest();
            if (popup.activeKind() == .start_menu) {
                popup.close(&wm, &host, &river);
            } else {
                if (registry.refreshIfChanged()) {
                    popup.invalidateAppIcons();
                    icon_loader.clearNegativeCache();
                }
                popup.openStartMenu(&wm, null, &shared, allocator, &host, &river);
            }
        }

        // 2.5. Reconcile static wl_shm wallpaper (solid 4B or decoded XRGB8888) on output/config change
        wp.reconcile(io, allocator, env_map, &wm, &shared, &host, &river, render_pending);

        // 3. Reconcile & render SSD titlebar surfaces (32-node SurfaceContext per SSD window)
        titlebar_host.reconcileAndRender(&titlebars, &wm, &popup, &shared, allocator, &host, &river, render_pending);

        // 4. Reconcile & render per-output taskbars and dispatch actions
        reconcileAndRenderTaskbars(
            io,
            &wm,
            &status,
            &registry,
            &icons,
            &icon_loader,
            &popup,
            &shared,
            allocator,
            &host,
            &river,
            &taskbars,
            &tray_menu_output,
            &last_status_poll_t,
            loop_now,
            clk_txt,
            render_pending,
        );

        // 4.5. Reconcile translucent Aero Snap preview overlay
        reconcileSnapPreview(&preview, &wm, &shared, &host, &river, frame_now, render_pending);

        // 4.6. Render active popup (Start Menu, Audio, Wi-Fi, Battery, Notifications, Tray Menu, Window Menu, or Window Switcher)
        const popup_fx = popup.renderAndDispatch(io, allocator, &wm, &status, &registry, &icons, &icon_loader, &wp.cfg, &notif_center, &shared, &host, &river, render_pending);
        if (popup_fx.save_wp_cfg) wp.saveConfig(io, env_map);
        if (popup_fx.wp_dirty) wp.dirty = true;
        if (popup_fx.notif_dirty) notif_host.dirty = true;
        if (popup_fx.theme_changed) {
            notif_host.dirty = true;
            osd_host.dirty = true;
        }

        // 7. Reconcile & render desktop notifications + volume/brightness OSD overlays
        reconcileNotificationsAndOsd(&notif_center, &notif_host, &osd_host, &wm, &shared, allocator, &host, &river, render_pending);

        if (render_pending) {
            commitRiverRender(&wm, &river, &shared, preview.shell, &popup, &status, &notif_center, &notif_host, &osd_host);
        }

        if (wm.manage_dirty) {
            wm.manage_dirty = false;
            river.manageDirty();
        }
    }
}
