const std = @import("std");
const ziui = @import("ziui");
const zids = @import("zids");

const wm_state = zids.wm_state;
const taskbar = zids.taskbar;
const app_registry = zids.app_registry;
const start_menu = zids.start_menu;
const window_switcher = zids.window_switcher;
const sys_status = zids.sys_status;
const status_panel = zids.status_panel;
const notifications = zids.notifications;
const wallpaper = zids.wallpaper;
const river_protocol = zids.river_protocol;
const icon_atlas = zids.icon_atlas;
const app_icons = @import("app_icons.zig");

pub const PopupKind = enum {
    none,
    start_menu,
    audio_panel,
    bluetooth_panel,
    wifi_panel,
    battery_panel,
    notif_panel,
    tray_menu,
    window_menu,
    window_switcher,
};

pub const PopupSideEffects = struct {
    save_wp_cfg: bool = false,
    wp_dirty: bool = false,
    theme_changed: bool = false,
    notif_dirty: bool = false,
};

pub const default_fade_out_duration: f64 = 0.24;

pub fn fadeOutOpacity(elapsed: f64, duration: f64) f32 {
    if (duration <= 0.001) return 0.0;
    const t = std.math.clamp(elapsed / duration, 0.0, 1.0);
    const smooth = t * t * (3.0 - 2.0 * t);
    return @floatCast(1.0 - smooth);
}

pub const PopupHost = struct {
    kind: PopupKind = .none,
    backdrop_surf: ?ziui.wayland_multi.SurfaceId = null,
    backdrop_shell: ?river_protocol.ShellId = null,
    surf_id: ?ziui.wayland_multi.SurfaceId = null,
    shell_id: ?river_protocol.ShellId = null,
    ctx: ziui.SurfaceContext = .{},
    ctx_init: bool = false,
    offset_synced: bool = false,
    dirty: bool = false,
    closing: bool = false,
    close_start_t: f64 = 0.0,
    fade_out_sec: f64 = default_fade_out_duration,
    bt_discovery_started: bool = false,
    last_t: f64 = 0.0,
    sm_state: start_menu.StartMenuState = .{},
    sm_icon_regions: [app_registry.max_apps]?icon_atlas.IconRegion = @splat(null),
    sm_icon_probed: [app_registry.max_apps]bool = @splat(false),
    sw_state: window_switcher.WindowSwitcherState = .{},
    sp_state: status_panel.StatusPanelState = .{},
    win_menu_id: wm_state.WinId = -1,
    win_menu_anchor_x: i32 = 0,
    anchor_output: wm_state.OutId = 0,
    backdrop_bounds: wm_state.RectI = .{},

    pub fn invalidateAppIcons(self: *PopupHost) void {
        self.sm_icon_regions = @splat(null);
        self.sm_icon_probed = @splat(false);
    }

    pub fn isOpen(self: *const PopupHost) bool {
        return self.kind != .none and !self.closing;
    }

    pub fn activeKind(self: *const PopupHost) PopupKind {
        return if (self.closing) .none else self.kind;
    }

    pub fn remainingFadeOutMs(self: *const PopupHost, now: f64) i32 {
        if (!self.closing) return 0;
        const rem_sec = self.fade_out_sec - (now - self.close_start_t);
        if (rem_sec <= 0.0) return 0;
        return @max(1, @as(i32, @intFromFloat(@ceil(rem_sec * 1000.0))));
    }

    /// Immediately destroys the popup surface, backdrop, and UI context without fade-out.
    pub fn closeImmediate(
        self: *PopupHost,
        wm: *wm_state.WmState,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.kind == .none and self.surf_id == null and self.backdrop_surf == null) return;
        if (self.bt_discovery_started) {
            sys_status.setBluetoothDiscovery(false);
            self.bt_discovery_started = false;
        }
        self.kind = .none;
        self.closing = false;
        self.close_start_t = 0.0;
        self.sm_state.closeMenu();
        if (self.ctx_init) {
            self.ctx.deinitSurface();
            self.ctx_init = false;
        }
        if (self.shell_id) |sh| river.destroyShellSurface(sh);
        if (self.surf_id) |sf| host.destroySurface(sf);
        if (self.backdrop_shell) |bsh| river.destroyShellSurface(bsh);
        if (self.backdrop_surf) |bsf| host.destroySurface(bsf);
        self.shell_id = null;
        self.surf_id = null;
        self.backdrop_shell = null;
        self.backdrop_surf = null;
        self.offset_synced = false;
        self.dirty = false;
        wm.focused_shell = null;
        wm.taskbar_dirty = true;
        wm.manage_dirty = true;
    }

    /// Releases focus and backdrop immediately, then smoothly fades out the popup surface.
    pub fn close(
        self: *PopupHost,
        wm: *wm_state.WmState,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.kind == .none or self.closing) return;
        if (self.bt_discovery_started) {
            sys_status.setBluetoothDiscovery(false);
            self.bt_discovery_started = false;
        }
        if (self.surf_id == null or !self.offset_synced or self.fade_out_sec <= 0.001) {
            self.closeImmediate(wm, host, river);
            return;
        }
        if (self.backdrop_shell) |bsh| river.destroyShellSurface(bsh);
        if (self.backdrop_surf) |bsf| host.destroySurface(bsf);
        self.backdrop_shell = null;
        self.backdrop_surf = null;
        self.ctx.focused_key = 0;
        if (self.surf_id) |sf| host.syncSurfaceIme(sf, &self.ctx);
        self.closing = true;
        self.close_start_t = host.monotonicSeconds();
        self.dirty = true;
        wm.focused_shell = null;
        wm.taskbar_dirty = true;
        wm.manage_dirty = true;
    }

    pub fn openPopup(
        self: *PopupHost,
        kind: PopupKind,
        out_id: wm_state.OutId,
        rect: wm_state.RectI,
        tree_cap: usize,
        wm: *wm_state.WmState,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) bool {
        self.closeImmediate(wm, host, river);
        if (kind == .none) return false;
        self.anchor_output = out_id;

        const bounds = wm.allOutputsBounds();
        self.backdrop_bounds = bounds;
        if (host.createBackdropSurface(bounds.w, bounds.h)) |bsid| {
            if (host.rawWlSurface(bsid)) |bwl| {
                if (river.attachShellSurface(bwl)) |bsh| {
                    self.backdrop_surf = bsid;
                    self.backdrop_shell = bsh;
                    host.commitBackdropSurface(bsid);
                } else |_| host.destroySurface(bsid);
            } else host.destroySurface(bsid);
        } else |_| {}

        const sid = host.createShellSurface(rect.w, rect.h, true) catch {
            self.closeImmediate(wm, host, river);
            return false;
        };
        const wl_s = host.rawWlSurface(sid) orelse {
            host.destroySurface(sid);
            self.closeImmediate(wm, host, river);
            return false;
        };
        const sh_id = river.attachShellSurface(wl_s) catch {
            host.destroySurface(sid);
            self.closeImmediate(wm, host, river);
            return false;
        };
        const ctx = ziui.SurfaceContext.initShared(shared, allocator, tree_cap) catch {
            river.destroyShellSurface(sh_id);
            host.destroySurface(sid);
            self.closeImmediate(wm, host, river);
            return false;
        };

        if (kind != .tray_menu) sys_status.cancelTrayMenuRequest();
        self.kind = kind;
        self.surf_id = sid;
        self.shell_id = sh_id;
        self.ctx = ctx;
        self.ctx_init = true;
        self.offset_synced = false;
        self.dirty = true;
        self.last_t = host.monotonicSeconds();
        wm.focused_shell = sh_id;
        wm.taskbar_dirty = true;
        wm.manage_dirty = true;
        return true;
    }

    pub fn openStartMenu(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const rect = wm.startMenuRectForOutput(oid, start_menu.menu_width, start_menu.menu_height);
        if (self.openPopup(.start_menu, oid, rect, 256, wm, shared, allocator, host, river)) {
            self.sm_state.openMenu(0.0);
        }
    }

    pub fn openAudioPanel(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        status: *const sys_status.SysStatus,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const rect = wm.statusPanelRectForOutput(oid, status_panel.audio_panel_w, status_panel.audio_panel_h);
        if (self.openPopup(.audio_panel, oid, rect, 48, wm, shared, allocator, host, river)) {
            self.sp_state.initAudio(0.0, status.audio_pct);
        }
    }

    pub fn openWifiPanel(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const rect = wm.statusPanelRectForOutput(oid, status_panel.wifi_panel_w, status_panel.wifi_panel_h);
        if (self.openPopup(.wifi_panel, oid, rect, 128, wm, shared, allocator, host, river)) {
            self.sp_state.initWifi(0.0);
        }
    }

    pub fn openBluetoothPanel(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const rect = wm.statusPanelRectForOutput(oid, status_panel.bt_panel_w, status_panel.bt_panel_h);
        if (self.openPopup(.bluetooth_panel, oid, rect, 128, wm, shared, allocator, host, river)) {
            self.sp_state.initBluetooth(0.0);
        }
    }

    pub fn openBatteryPanel(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const rect = wm.statusPanelRectForOutput(oid, status_panel.battery_panel_w, status_panel.battery_panel_h);
        if (self.openPopup(.battery_panel, oid, rect, 48, wm, shared, allocator, host, river)) {
            self.sp_state.initBattery(0.0);
        }
    }

    pub fn openNotifPanel(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const rect = wm.statusPanelRectForOutput(oid, status_panel.notif_panel_w, status_panel.notif_panel_h);
        if (self.openPopup(.notif_panel, oid, rect, 160, wm, shared, allocator, host, river)) {
            self.sp_state.initBattery(0.0);
        }
    }

    pub fn openTrayMenu(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        item_count: usize,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        const h = status_panel.trayMenuHeight(item_count);
        const rect = wm.statusPanelRectForOutput(oid, status_panel.tray_menu_w, h);
        if (self.openPopup(.tray_menu, oid, rect, 96, wm, shared, allocator, host, river)) {
            self.sp_state.initBattery(0.0);
        }
    }

    pub fn windowMenuRect(wm: *const wm_state.WmState, out_id: wm_state.OutId, anchor_x: i32) wm_state.RectI {
        const wa = wm.workAreaForOutput(out_id);
        const w = status_panel.window_menu_w;
        const h = status_panel.window_menu_h;
        const margin: i32 = 8;
        const max_x = @max(wa.x + margin, wa.x + wa.w - w - margin);
        const x = std.math.clamp(wa.x + anchor_x - @divTrunc(w, 2), wa.x + margin, max_x);
        const y = @max(wa.y + margin, wa.y + wa.h - h - 6);
        return .{ .x = x, .y = y, .w = w, .h = h };
    }

    pub fn openWindowMenu(
        self: *PopupHost,
        wm: *wm_state.WmState,
        out_id: ?wm_state.OutId,
        wid: wm_state.WinId,
        anchor_x: i32,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        const oid = out_id orelse wm.activeOutput();
        self.win_menu_id = wid;
        self.win_menu_anchor_x = anchor_x;
        const rect = windowMenuRect(wm, oid, anchor_x);
        if (self.openPopup(.window_menu, oid, rect, 64, wm, shared, allocator, host, river)) {
            self.sp_state.initBattery(0.0);
        }
    }

    /// Opens the centered Alt+Tab / Super+Tab window switcher overlay in MRU order,
    /// or steps selection when already open.
    pub fn openOrStepWindowSwitcher(
        self: *PopupHost,
        wm: *wm_state.WmState,
        hold_mod_mask: u8,
        reverse: bool,
        shared: *ziui.SharedUiResources,
        allocator: std.mem.Allocator,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.activeKind() == .window_switcher) {
            self.sw_state.step(reverse);
            self.dirty = true;
            return;
        }
        var next_sw: window_switcher.WindowSwitcherState = .{};
        if (!next_sw.openFromWm(wm, hold_mod_mask, reverse)) return;
        const oid = wm.activeOutput();
        const rect = wm.switcherRectForOutput(oid, window_switcher.switcher_width, next_sw.panelHeight());
        if (self.openPopup(.window_switcher, oid, rect, 256, wm, shared, allocator, host, river)) {
            self.sw_state = next_sw;
        }
    }

    /// Commits focus to the highlighted switcher window and closes the overlay smoothly.
    pub fn commitWindowSwitcher(
        self: *PopupHost,
        wm: *wm_state.WmState,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.activeKind() != .window_switcher) return;
        const target = self.sw_state.selectedWindow();
        self.close(wm, host, river);
        if (target) |wid| {
            wm.focusAndRestoreWindow(wid);
        }
    }

    pub fn currentRect(self: *const PopupHost, wm: *const wm_state.WmState, status: *const sys_status.SysStatus) ?wm_state.RectI {
        const oid = if (wm.getOutputConst(self.anchor_output) != null) self.anchor_output else wm.activeOutput();
        return switch (self.kind) {
            .none => null,
            .start_menu => wm.startMenuRectForOutput(oid, start_menu.menu_width, start_menu.menu_height),
            .audio_panel => wm.statusPanelRectForOutput(oid, status_panel.audio_panel_w, status_panel.audio_panel_h),
            .bluetooth_panel => wm.statusPanelRectForOutput(oid, status_panel.bt_panel_w, status_panel.bt_panel_h),
            .wifi_panel => wm.statusPanelRectForOutput(oid, status_panel.wifi_panel_w, status_panel.wifi_panel_h),
            .battery_panel => wm.statusPanelRectForOutput(oid, status_panel.battery_panel_w, status_panel.battery_panel_h),
            .notif_panel => wm.statusPanelRectForOutput(oid, status_panel.notif_panel_w, status_panel.notif_panel_h),
            .tray_menu => wm.statusPanelRectForOutput(oid, status_panel.tray_menu_w, status_panel.trayMenuHeight(status.tray_menu_count)),
            .window_menu => windowMenuRect(wm, oid, self.win_menu_anchor_x),
            .window_switcher => wm.switcherRectForOutput(oid, window_switcher.switcher_width, self.sw_state.panelHeight()),
        };
    }

    pub fn taskbarPopup(self: *const PopupHost) taskbar.TaskbarPopup {
        return switch (self.activeKind()) {
            .none, .tray_menu, .window_menu, .window_switcher => .none,
            .start_menu => .start_menu,
            .audio_panel => .audio,
            .bluetooth_panel => .bluetooth,
            .wifi_panel => .wifi,
            .battery_panel => .battery,
            .notif_panel => .notifications,
        };
    }

    /// Render the active popup surface (Start Menu, Audio, Wi-Fi, Battery, Wallpaper, Tray Menu,
    /// or Window Context Menu) with atomic frame-1 positioning and dispatch its actions.
    pub fn renderAndDispatch(
        self: *PopupHost,
        io: std.Io,
        allocator: std.mem.Allocator,
        wm: *wm_state.WmState,
        status: *sys_status.SysStatus,
        registry: *const app_registry.AppRegistry,
        icons: *icon_atlas.IconAtlas,
        icon_loader: *app_icons.AppIconLoader,
        wp_cfg: *wallpaper.WallpaperConfig,
        notif_center: *notifications.NotifCenter,
        shared: *ziui.SharedUiResources,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
        render_pending: bool,
    ) PopupSideEffects {
        var fx: PopupSideEffects = .{};
        const ms = self.surf_id orelse return fx;
        if (self.backdrop_surf) |bsid| {
            const cur_bounds = wm.allOutputsBounds();
            if (!std.meta.eql(cur_bounds, self.backdrop_bounds)) {
                self.backdrop_bounds = cur_bounds;
                host.setShmViewport(bsid, cur_bounds.w, cur_bounds.h);
            }
        }
        const mr = self.currentRect(wm, status) orelse return fx;

        const now = host.monotonicSeconds();
        if (self.closing) {
            const elapsed = now - self.close_start_t;
            if (elapsed >= self.fade_out_sec) {
                self.closeImmediate(wm, host, river);
                return fx;
            }
            if (!self.offset_synced or !host.canDraw(ms)) return fx;

            self.dirty = false;
            const dt = std.math.clamp(@as(f32, @floatCast(now - self.last_t)), 1.0 / 240.0, 0.05);
            self.last_t = now;

            const sz = host.surfaceSize(ms);
            var sm_slots: start_menu.StartMenuIconSlots = .{};
            var sw_slots: window_switcher.SwitcherIconSlots = .{};
            var sw_icons: [wm_state.max_windows]?icon_atlas.IconRegion = @splat(null);
            if (self.kind == .window_switcher) {
                const dpi = @max(1.0, @as(f32, @floatFromInt(sz.fb_w)) / @max(1.0, sz.logical_w));
                const icon_px: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(20.0 * dpi))), 16, 64);
                for (self.sw_state.win_ids[0..self.sw_state.count]) |wid| {
                    if (wid < 0 or wid >= @as(wm_state.WinId, @intCast(wm_state.max_windows))) continue;
                    const w = wm.getWindowConst(wid) orelse continue;
                    sw_icons[@intCast(wid)] = icon_loader.resolveWindowIcon(io, allocator, icons, registry, w.appIdSlice(), icon_px);
                }
            }
            self.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
            switch (self.kind) {
                .start_menu => _ = start_menu.renderStartMenuEx(
                    &self.ctx,
                    &self.sm_state,
                    registry,
                    self.sm_icon_regions[0..registry.count],
                    &sm_slots,
                ),
                .window_switcher => _ = window_switcher.renderWindowSwitcherEx(
                    &self.ctx,
                    &self.sw_state,
                    wm,
                    &sw_icons,
                    &sw_slots,
                ),
                .audio_panel => _ = status_panel.renderAudioPanel(&self.ctx, &self.sp_state, status),
                .bluetooth_panel => _ = status_panel.renderBluetoothPanel(&self.ctx, &self.sp_state, status),
                .wifi_panel => _ = status_panel.renderWifiPanel(&self.ctx, &self.sp_state, status),
                .battery_panel => _ = status_panel.renderBatteryPanel(&self.ctx, &self.sp_state, status),
                .notif_panel => _ = status_panel.renderNotifPanel(&self.ctx, &self.sp_state, notif_center),
                .tray_menu => _ = status_panel.renderTrayMenuPanel(&self.ctx, &self.sp_state, status),
                .window_menu => if (wm.getWindowConst(self.win_menu_id)) |w| {
                    _ = status_panel.renderWindowMenuPanel(&self.ctx, &self.sp_state, w);
                } else {
                    self.ctx.endFrame();
                    self.closeImmediate(wm, host, river);
                    return fx;
                },
                .none => {},
            }
            self.ctx.endFrame();
            if (self.kind == .start_menu) {
                if (icons.takeDirtyRows()) |dirty| {
                    host.uploadIconAtlasRows(ms, dirty.y0, dirty.y1 - dirty.y0, dirty.rgba_pixels);
                }
                start_menu.drawStartMenuIcons(&self.ctx, &sm_slots, host.iconAtlasTexId());
            } else if (self.kind == .window_switcher) {
                if (icons.takeDirtyRows()) |dirty| {
                    host.uploadIconAtlasRows(ms, dirty.y0, dirty.y1 - dirty.y0, dirty.rgba_pixels);
                }
                window_switcher.drawWindowSwitcherIcons(&self.ctx, &sw_slots, host.iconAtlasTexId());
            }
            host.renderSurfaceWithOpacity(
                ms,
                &self.ctx,
                .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 },
                fadeOutOpacity(elapsed, self.fade_out_sec),
            );
            return fx;
        }

        host.resizeSurface(ms, mr.w, mr.h);
        const can_commit = self.offset_synced or render_pending;
        const should_draw_pop = can_commit and host.canDraw(ms) and
            (self.dirty or host.needsRedraw(ms) or self.ctx.needsRedraw());
        if (!should_draw_pop) return fx;

        self.dirty = false;
        const dt = std.math.clamp(@as(f32, @floatCast(now - self.last_t)), 1.0 / 240.0, 0.05);
        self.last_t = now;

        const sz = host.surfaceSize(ms);
        self.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
        host.pollSurfaceIme(ms, &self.ctx);

        var closed_this_frame = false;
        var sm_slots: start_menu.StartMenuIconSlots = .{};
        switch (self.kind) {
            .start_menu => {
                const sm_act = start_menu.renderStartMenuEx(
                    &self.ctx,
                    &self.sm_state,
                    registry,
                    self.sm_icon_regions[0..registry.count],
                    &sm_slots,
                );
                self.ctx.endFrame();

                // Lazily resolve icons only for currently visible Start Menu rows
                const dpi = @max(1.0, @as(f32, @floatFromInt(sz.fb_w)) / @max(1.0, sz.logical_w));
                const icon_px: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(20.0 * dpi))), 16, 64);
                var resolved_any = false;
                for (sm_slots.items[0..sm_slots.count]) |slot| {
                    if (slot.region == null and slot.app_idx < registry.count and !self.sm_icon_probed[slot.app_idx]) {
                        self.sm_icon_probed[slot.app_idx] = true;
                        const app = &registry.apps[slot.app_idx];
                        if (icon_loader.resolveIcon(io, allocator, icons, app.iconSlice(), icon_px)) |reg| {
                            self.sm_icon_regions[slot.app_idx] = reg;
                            resolved_any = true;
                        }
                    }
                }
                if (resolved_any) self.dirty = true;
                if (icons.takeDirtyRows()) |dirty| {
                    host.uploadIconAtlasRows(ms, dirty.y0, dirty.y1 - dirty.y0, dirty.rgba_pixels);
                }
                start_menu.drawStartMenuIcons(&self.ctx, &sm_slots, host.iconAtlasTexId());
                switch (sm_act) {
                    .none => {},
                    .close => {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                    },
                    .launch => |app_idx| {
                        if (app_idx < registry.count) {
                            const app = &registry.apps[app_idx];
                            river_protocol.spawnCommandDetached(app.execSlice(), app.terminal);
                        }
                        self.close(wm, host, river);
                        closed_this_frame = true;
                    },
                    .open_settings => {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                        river_protocol.spawnSettingsDetached();
                    },
                    .lock => {
                        self.closeImmediate(wm, host, river);
                        closed_this_frame = true;
                        river_protocol.lockScreen();
                    },
                    .logout => {
                        self.closeImmediate(wm, host, river);
                        closed_this_frame = true;
                        wm.should_exit_session = true;
                        wm.manage_dirty = true;
                    },
                    .reboot => {
                        self.closeImmediate(wm, host, river);
                        closed_this_frame = true;
                        river_protocol.spawnCommandDetached("systemctl reboot", false);
                    },
                    .poweroff => {
                        self.closeImmediate(wm, host, river);
                        closed_this_frame = true;
                        river_protocol.spawnCommandDetached("systemctl poweroff", false);
                    },
                }
            },
            .window_switcher => {
                const dpi = @max(1.0, @as(f32, @floatFromInt(sz.fb_w)) / @max(1.0, sz.logical_w));
                const icon_px: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(20.0 * dpi))), 16, 64);
                var sw_icons: [wm_state.max_windows]?icon_atlas.IconRegion = @splat(null);
                for (self.sw_state.win_ids[0..self.sw_state.count]) |wid| {
                    if (wid < 0 or wid >= @as(wm_state.WinId, @intCast(wm_state.max_windows))) continue;
                    const w = wm.getWindowConst(wid) orelse continue;
                    sw_icons[@intCast(wid)] = icon_loader.resolveWindowIcon(io, allocator, icons, registry, w.appIdSlice(), icon_px);
                }
                var sw_slots: window_switcher.SwitcherIconSlots = .{};
                const sw_act = window_switcher.renderWindowSwitcherEx(
                    &self.ctx,
                    &self.sw_state,
                    wm,
                    &sw_icons,
                    &sw_slots,
                );
                self.ctx.endFrame();
                if (icons.takeDirtyRows()) |dirty| {
                    host.uploadIconAtlasRows(ms, dirty.y0, dirty.y1 - dirty.y0, dirty.rgba_pixels);
                }
                window_switcher.drawWindowSwitcherIcons(&self.ctx, &sw_slots, host.iconAtlasTexId());

                switch (sw_act) {
                    .none => {},
                    .cancel => {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                    },
                    .commit => |wid| {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                        wm.focusAndRestoreWindow(wid);
                    },
                }
            },
            .audio_panel, .bluetooth_panel, .wifi_panel, .battery_panel, .notif_panel, .tray_menu, .window_menu => {
                const sp_act = switch (self.kind) {
                    .audio_panel => status_panel.renderAudioPanel(&self.ctx, &self.sp_state, status),
                    .bluetooth_panel => status_panel.renderBluetoothPanel(&self.ctx, &self.sp_state, status),
                    .wifi_panel => status_panel.renderWifiPanel(&self.ctx, &self.sp_state, status),
                    .battery_panel => status_panel.renderBatteryPanel(&self.ctx, &self.sp_state, status),
                    .notif_panel => status_panel.renderNotifPanel(&self.ctx, &self.sp_state, notif_center),
                    .tray_menu => status_panel.renderTrayMenuPanel(&self.ctx, &self.sp_state, status),
                    .window_menu => if (wm.getWindowConst(self.win_menu_id)) |w|
                        status_panel.renderWindowMenuPanel(&self.ctx, &self.sp_state, w)
                    else
                        status_panel.StatusPanelAction.close,
                    else => status_panel.StatusPanelAction.none,
                };
                self.ctx.endFrame();
                switch (sp_act) {
                    .none => {},
                    .close => {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                    },
                    .set_volume => |pct| {
                        if (pct != status.audio_pct or status.audio_muted) {
                            sys_status.setVolume(pct);
                            status.audio_pct = pct;
                            status.audio_muted = false;
                            wm.taskbar_dirty = true;
                            self.dirty = true;
                        }
                    },
                    .toggle_mute => {
                        sys_status.toggleMute();
                        status.audio_muted = !status.audio_muted;
                        wm.taskbar_dirty = true;
                        self.dirty = true;
                    },
                    .set_wifi_enabled => |en| {
                        sys_status.setWifiEnabled(en);
                        status.wifi_enabled = en;
                        if (!en) status.wifi_count = 0;
                        self.sp_state.wifi_selected_idx = null;
                        self.sp_state.wifi_pwd_len = 0;
                        wm.taskbar_dirty = true;
                        self.dirty = true;
                    },
                    .rescan_wifi => {
                        sys_status.triggerWifiRescan();
                        status.refreshWifi();
                        self.sp_state.wifi_selected_idx = null;
                        self.sp_state.wifi_pwd_len = 0;
                        self.dirty = true;
                    },
                    .connect_wifi => |req| {
                        if (req.idx < status.wifi_count) {
                            const ssid = status.wifi_nets[req.idx].ssidSlice();
                            const pwd = if (req.use_password) self.sp_state.wifi_pwd_buf[0..self.sp_state.wifi_pwd_len] else "";
                            sys_status.connectWifi(ssid, pwd);
                            self.sp_state.wifi_selected_idx = null;
                            self.sp_state.wifi_pwd_len = 0;
                            wm.taskbar_dirty = true;
                            self.dirty = true;
                        }
                    },
                    .set_bt_powered => |en| {
                        sys_status.setBluetoothPowered(en);
                        status.bt_powered = en;
                        if (!en) {
                            status.bt_discovering = false;
                            status.bt_connected_count = 0;
                            self.bt_discovery_started = false;
                        }
                        self.sp_state.bt_selected_idx = null;
                        wm.taskbar_dirty = true;
                        self.dirty = true;
                    },
                    .set_bt_discovery => |en| {
                        sys_status.setBluetoothDiscovery(en);
                        status.bt_discovering = en;
                        self.bt_discovery_started = en;
                        self.dirty = true;
                    },
                    .bt_connect => |idx| {
                        if (idx < status.bt_count) {
                            sys_status.connectBluetoothDevice(status.bt_devices[idx].pathSlice());
                            status.bt_busy = true;
                            self.dirty = true;
                        }
                    },
                    .bt_disconnect => |idx| {
                        if (idx < status.bt_count) {
                            sys_status.disconnectBluetoothDevice(status.bt_devices[idx].pathSlice());
                            status.bt_busy = true;
                            self.dirty = true;
                        }
                    },
                    .bt_pair => |idx| {
                        if (idx < status.bt_count) {
                            sys_status.pairBluetoothDevice(status.bt_devices[idx].pathSlice());
                            status.bt_busy = true;
                            self.dirty = true;
                        }
                    },
                    .bt_remove => |idx| {
                        if (idx < status.bt_count) {
                            sys_status.removeBluetoothDevice(status.bt_devices[idx].pathSlice());
                            status.bt_busy = true;
                            self.sp_state.bt_selected_idx = null;
                            self.dirty = true;
                        }
                    },
                    .click_tray_menu => |item_id| {
                        sys_status.clickTrayMenuItem(item_id);
                        self.close(wm, host, river);
                        closed_this_frame = true;
                    },
                    .toggle_theme => {
                        wp_cfg.theme_mode = shared.toggleThemeMode();
                        fx.save_wp_cfg = true;
                        fx.theme_changed = true;
                        wm.taskbar_dirty = true;
                        wm.manage_dirty = true;
                        self.dirty = true;
                        const wp_shows_bg = (wp_cfg.mode == .solid or wp_cfg.fit == .contain or wp_cfg.fit == .center);
                        if (wp_cfg.use_theme_color and wp_shows_bg) fx.wp_dirty = true;
                        for (wm.z_order[0..wm.z_len]) |wid| {
                            if (wm.getWindow(wid)) |w| w.titlebar_dirty = true;
                        }
                    },
                    .open_settings => {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                        river_protocol.spawnSettingsDetached();
                    },
                    .window_minimize => |wid| {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                        if (wm.getWindowConst(wid)) |w| {
                            if (w.minimized) {
                                wm.onTaskbarToggleWindow(wid);
                            } else {
                                wm.onMinimizeRequested(wid);
                            }
                        }
                    },
                    .window_toggle_maximize => |wid| {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                        if (wm.getWindowConst(wid)) |w| {
                            if (w.minimized) wm.onTaskbarToggleWindow(wid);
                            wm.onToggleMaximize(wid);
                        }
                    },
                    .window_close => |wid| {
                        self.close(wm, host, river);
                        closed_this_frame = true;
                        if (wm.getWindowConst(wid) != null) {
                            wm.pending_close = wid;
                            wm.manage_dirty = true;
                        }
                    },
                    .dismiss_history_notif => |hist_idx| {
                        if (notif_center.removeHistoryAt(hist_idx)) |closed_id| {
                            sys_status.emitNotifClosed(closed_id, notifications.close_reason_dismissed);
                            fx.notif_dirty = true;
                        }
                        self.dirty = true;
                    },
                    .clear_all_notifs => {
                        var closed_ids: [notifications.max_visible]u32 = undefined;
                        const n = notif_center.clearHistory(&closed_ids);
                        for (closed_ids[0..n]) |cid| {
                            sys_status.emitNotifClosed(cid, notifications.close_reason_dismissed);
                        }
                        if (n > 0) fx.notif_dirty = true;
                        self.dirty = true;
                    },
                }
            },
            .none => self.ctx.endFrame(),
        }

        if (!closed_this_frame) {
            host.syncSurfaceIme(ms, &self.ctx);
            if (render_pending) {
                if (self.shell_id) |msh| river.syncShellNextCommit(msh);
                self.offset_synced = true;
            }
            host.renderSurface(ms, &self.ctx, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 });
        } else if (self.closing and self.surf_id != null) {
            // Render the final full-opacity frame immediately so wl_surface.frame arms for vsync fade-out
            host.renderSurface(ms, &self.ctx, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 });
        }

        return fx;
    }
};
