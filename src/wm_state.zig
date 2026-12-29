const std = @import("std");
const ziui = @import("ziui");
const input = ziui.input;
const motion_wp = ziui.motion.wp_impl;

pub const WinId = i32;
pub const OutId = i32;
pub const SeatId = i32;
pub const ShellId = i32;

pub const max_windows: usize = 128;
pub const max_outputs: usize = 8;
pub const max_seats: usize = 4;
pub const max_text_bytes: usize = 96;
pub const default_taskbar_h: i32 = 40;
pub const default_titlebar_h: i32 = 30;
pub const ssd_border_w: i32 = 2;
pub const resize_border_px: i32 = 10;
pub const snap_edge_margin: i32 = 16;
pub const min_win_w: i32 = 160;
pub const min_win_h: i32 = 100;
pub const default_win_w: i32 = 800;
pub const default_win_h: i32 = 560;

pub const SnapState = enum {
    none,
    maximized,
    left_half,
    right_half,
};

pub const DecoMode = enum {
    undecided,
    csd,
    ssd,
};

pub const RectI = struct {
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 1280,
    h: i32 = 720,
};

pub const WindowAnimKind = enum {
    none,
    geometry,
    minimize,
    restore,
};

pub const WindowAnim = struct {
    kind: WindowAnimKind = .none,
    from: RectI = .{},
    to: RectI = .{},
    cur: RectI = .{},
    start_t: f64 = 0.0,
    duration_s: f64 = 0.18,
    defer_dims: bool = false,
    use_clip: bool = false,
    clip_dirty_clear: bool = false,
    hold_clip_until_shrink: bool = false,
    hold_clip_deadline: f64 = 0.0,
};

pub const WindowState = struct {
    alive: bool = false,
    closed_pending_destroy: bool = false,
    id: WinId = -1,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = default_win_w,
    h: i32 = default_win_h,
    actual_w: i32 = default_win_w,
    actual_h: i32 = default_win_h,
    min_w: i32 = min_win_w,
    min_h: i32 = min_win_h,
    max_w: i32 = 0,
    max_h: i32 = 0,
    has_real_dims: bool = false,
    user_moved: bool = false,
    cascade_slot: u32 = 0,
    dims_dirty: bool = true,
    minimized: bool = false,
    hidden_sent: bool = false,
    deco_mode: DecoMode = .undecided,
    deco_mode_sent: bool = false,
    caps_sent: bool = false,
    snap_state: SnapState = .none,
    max_informed: bool = false,
    tiled_edges_sent: u32 = 0,
    saved_rect: RectI = .{},
    fullscreen: bool = false,
    fullscreen_output: ?OutId = null,
    fullscreen_informed: bool = false,
    fullscreen_sent: bool = false,
    pre_fs_snap: SnapState = .none,
    pre_fs_rect: RectI = .{},
    titlebar_dirty: bool = true,
    anim: WindowAnim = .{},

    title_buf: [max_text_bytes]u8 = undefined,
    title_len: u8 = 0,
    app_id_buf: [max_text_bytes]u8 = undefined,
    app_id_len: u8 = 0,

    pub fn titleSlice(self: *const WindowState) []const u8 {
        return self.title_buf[0..self.title_len];
    }

    pub fn appIdSlice(self: *const WindowState) []const u8 {
        return self.app_id_buf[0..self.app_id_len];
    }

    pub fn displayName(self: *const WindowState) []const u8 {
        if (self.title_len > 0) return self.titleSlice();
        if (self.app_id_len > 0) return self.appIdSlice();
        return "Untitled";
    }

    pub fn topDecorationHeight(self: *const WindowState) i32 {
        return if (self.deco_mode == .ssd and !self.fullscreen) default_titlebar_h else 0;
    }

    /// True while the window should still be rendered (including during a minimize slide-out animation).
    pub fn isVisibleForRender(self: *const WindowState) bool {
        return !self.minimized or self.anim.kind == .minimize;
    }

    pub fn visualRect(self: *const WindowState) RectI {
        if (self.anim.kind != .none) return self.anim.cur;
        return .{ .x = self.x, .y = self.y, .w = self.w, .h = self.h };
    }
};

pub const OutputState = struct {
    alive: bool = false,
    removed_pending_destroy: bool = false,
    id: OutId = -1,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 1280,
    h: i32 = 720,
};

pub const SeatState = struct {
    alive: bool = false,
    removed_pending_destroy: bool = false,
    id: SeatId = -1,
    bindings_enabled: bool = false,
    hovered_win: ?WinId = null,
    pointer_x: i32 = 0,
    pointer_y: i32 = 0,
    has_pointer_pos: bool = false,
};

pub const PointerOp = union(enum) {
    none,
    moving: struct {
        seat: SeatId,
        win: WinId,
        start_x: i32,
        start_y: i32,
        moved: bool = false,
        unsnapped: bool = false,
    },
    resizing: struct {
        seat: SeatId,
        win: WinId,
        start_x: i32,
        start_y: i32,
        start_w: i32,
        start_h: i32,
        edges: u32,
        partner_win: ?WinId = null,
        partner_start_x: i32 = 0,
        partner_start_w: i32 = 0,
    },
};

pub const edge_top: u32 = 1;
pub const edge_bottom: u32 = 2;
pub const edge_left: u32 = 4;
pub const edge_right: u32 = 8;

/// Pure floating Window Manager state machine for River (`river-window-management-v1`).
/// Zero Wayland/C dependencies; strictly separates Manage-phase and Render-phase mutations.
pub const OverlaySpec = struct {
    shell_id: ?ShellId = null,
    rect: ?RectI = null,
};

pub const WmState = struct {
    windows: [max_windows]WindowState = @splat(.{}),
    outputs: [max_outputs]OutputState = @splat(.{}),
    seats: [max_seats]SeatState = @splat(.{}),

    z_order: [max_windows]WinId = @splat(-1),
    z_len: usize = 0,
    /// Stable creation order for taskbar display (unaffected by focus/z-order raises).
    taskbar_order: [max_windows]WinId = @splat(-1),
    taskbar_len: usize = 0,

    focused_win: ?WinId = null,
    focused_shell: ?ShellId = null,
    wallpaper_shell: ?ShellId = null,
    wallpaper_shells: [max_outputs]?ShellId = @splat(null),
    taskbar_shells: [max_outputs]?ShellId = @splat(null),
    primary_output: ?OutId = null,
    taskbar_h: i32 = default_taskbar_h,
    cascade_idx: u32 = 0,
    op: PointerOp = .none,

    pending_close: ?WinId = null,
    pending_op_start: ?SeatId = null,
    pending_op_end: ?SeatId = null,
    pending_resize_start: ?WinId = null,
    pending_resize_start_partner: ?WinId = null,
    pending_resize_end: ?WinId = null,
    pending_resize_end_partner: ?WinId = null,
    should_spawn_term: bool = false,
    should_exit_session: bool = false,
    snap_preview: SnapState = .none,
    snap_preview_output: ?OutId = null,
    snap_preview_visual_rect: ?RectI = null,
    window_anim_ms: i32 = 180,
    now_sec: f64 = 0.0,
    anim_clock_enabled: bool = false,
    taskbar_dirty: bool = true,
    manage_dirty: bool = false,

    pub fn setAnimTime(self: *WmState, now_sec: f64) void {
        self.now_sec = now_sec;
        self.anim_clock_enabled = true;
    }

    pub fn hasActiveWindowAnim(self: *const WmState) bool {
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindowConst(wid) orelse continue;
            if (win.anim.kind != .none) return true;
        }
        return false;
    }

    /// Returns milliseconds until the earliest post-shrink clip-hold timeout expires, or null if none pending.
    pub fn nextClipHoldTimeoutMs(self: *const WmState, now_sec: f64) ?i32 {
        var best_ms: ?i32 = null;
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindowConst(wid) orelse continue;
            if (!win.anim.hold_clip_until_shrink) continue;
            const rem_s = @max(0.0, win.anim.hold_clip_deadline - now_sec);
            const rem_ms: i32 = @max(1, @as(i32, @intFromFloat(@ceil(rem_s * 1000.0))));
            best_ms = if (best_ms) |b| @min(b, rem_ms) else rem_ms;
        }
        return best_ms;
    }

    /// Advances all active window animations to `now_sec`. Returns true when any window moved or completed.
    pub fn tickWindowAnims(self: *WmState, now_sec: f64) bool {
        self.now_sec = now_sec;
        self.anim_clock_enabled = true;
        var progressed = false;
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindow(wid) orelse continue;
            if (win.anim.kind == .none) {
                if (win.anim.hold_clip_until_shrink and now_sec >= win.anim.hold_clip_deadline) {
                    win.anim.hold_clip_until_shrink = false;
                    win.anim.clip_dirty_clear = true;
                    progressed = true;
                }
                continue;
            }
            progressed = true;
            const dur = @max(0.001, win.anim.duration_s);
            const raw_t: f32 = std.math.clamp(@as(f32, @floatCast((now_sec - win.anim.start_t) / dur)), 0.0, 1.0);
            const eased: f32 = switch (win.anim.kind) {
                .minimize => motion_wp.wpEaseIn(raw_t),
                .geometry, .restore => motion_wp.wpEaseOut(raw_t),
                .none => 1.0,
            };
            win.anim.cur = lerpRectI(win.anim.from, win.anim.to, eased);
            if (raw_t >= 1.0) {
                const need_hold_clip = win.anim.defer_dims and win.anim.use_clip and
                    win.has_real_dims and (win.actual_w > win.w or win.actual_h > win.h);
                if (win.anim.defer_dims) {
                    win.dims_dirty = true;
                    win.titlebar_dirty = true;
                }
                if (need_hold_clip) {
                    win.anim.hold_clip_until_shrink = true;
                    win.anim.hold_clip_deadline = now_sec + 0.25;
                } else if (win.anim.use_clip) {
                    win.anim.clip_dirty_clear = true;
                }
                if (win.anim.kind == .minimize) {
                    win.titlebar_dirty = true;
                }
                win.anim.kind = .none;
                win.anim.defer_dims = false;
                win.anim.use_clip = false;
            }
        }
        if (progressed) self.manage_dirty = true;
        return progressed;
    }

    pub fn primaryOutputRect(self: *const WmState) RectI {
        if (self.primary_output) |oid| {
            if (self.getOutputConst(oid)) |o| {
                return .{ .x = o.x, .y = o.y, .w = @max(1, o.w), .h = @max(1, o.h) };
            }
        }
        return .{ .x = 0, .y = 0, .w = 1280, .h = 720 };
    }

    pub fn outputRect(self: *const WmState, out_id: OutId) RectI {
        if (self.getOutputConst(out_id)) |o| {
            return .{ .x = o.x, .y = o.y, .w = @max(1, o.w), .h = @max(1, o.h) };
        }
        return self.primaryOutputRect();
    }

    pub fn workAreaForOutput(self: *const WmState, out_id: OutId) RectI {
        const out = self.outputRect(out_id);
        return .{
            .x = out.x,
            .y = out.y,
            .w = out.w,
            .h = @max(100, out.h - self.taskbar_h),
        };
    }

    pub fn taskbarRectForOutput(self: *const WmState, out_id: OutId) RectI {
        const out = self.outputRect(out_id);
        return .{
            .x = out.x,
            .y = out.y + @max(0, out.h - self.taskbar_h),
            .w = out.w,
            .h = self.taskbar_h,
        };
    }

    /// Returns the bounding box covering all alive outputs (for click-outside backdrop & cross-monitor drag bounds).
    pub fn allOutputsBounds(self: *const WmState) RectI {
        var found = false;
        var min_x: i32 = 0;
        var min_y: i32 = 0;
        var max_x: i32 = 0;
        var max_y: i32 = 0;
        for (self.outputs) |o| {
            if (!o.alive) continue;
            const ox1 = o.x + @max(1, o.w);
            const oy1 = o.y + @max(1, o.h);
            if (!found) {
                min_x = o.x;
                min_y = o.y;
                max_x = ox1;
                max_y = oy1;
                found = true;
            } else {
                min_x = @min(min_x, o.x);
                min_y = @min(min_y, o.y);
                max_x = @max(max_x, ox1);
                max_y = @max(max_y, oy1);
            }
        }
        if (!found) return self.primaryOutputRect();
        return .{ .x = min_x, .y = min_y, .w = @max(1, max_x - min_x), .h = @max(1, max_y - min_y) };
    }

    /// Finds the alive output containing `(px, py)`, or the nearest alive output if outside all rects.
    pub fn outputForPoint(self: *const WmState, px: i32, py: i32) OutId {
        for (self.outputs) |o| {
            if (!o.alive) continue;
            if (px >= o.x and px < o.x + @max(1, o.w) and py >= o.y and py < o.y + @max(1, o.h)) {
                return o.id;
            }
        }
        var best_id: OutId = self.primary_output orelse 0;
        var best_dist: i64 = std.math.maxInt(i64);
        for (self.outputs) |o| {
            if (!o.alive) continue;
            const cx: i64 = @as(i64, o.x) + @divTrunc(@max(1, o.w), 2);
            const cy: i64 = @as(i64, o.y) + @divTrunc(@max(1, o.h), 2);
            const dx = @as(i64, px) - cx;
            const dy = @as(i64, py) - cy;
            const d2 = dx * dx + dy * dy;
            if (d2 < best_dist) {
                best_dist = d2;
                best_id = o.id;
            }
        }
        return best_id;
    }

    pub fn outputForWindow(self: *const WmState, win: *const WindowState) OutId {
        const cx = win.x + @divTrunc(@max(1, win.w), 2);
        const cy = win.y + @divTrunc(@max(1, win.h), 2);
        return self.outputForPoint(cx, cy);
    }

    /// Active output: prefers the seat with a known pointer position, else the focused window's output, else primary.
    pub fn activeOutput(self: *const WmState) OutId {
        for (self.seats) |s| {
            if (s.alive and s.has_pointer_pos) {
                return self.outputForPoint(s.pointer_x, s.pointer_y);
            }
        }
        if (self.focused_win) |fid| {
            if (self.getWindowConst(fid)) |w| {
                return self.outputForWindow(w);
            }
        }
        return self.primary_output orelse 0;
    }

    pub fn activeWorkArea(self: *const WmState) RectI {
        return self.workAreaForOutput(self.activeOutput());
    }

    pub fn workArea(self: *const WmState) RectI {
        const out = self.primaryOutputRect();
        return .{
            .x = out.x,
            .y = out.y,
            .w = out.w,
            .h = @max(100, out.h - self.taskbar_h),
        };
    }

    pub fn taskbarRect(self: *const WmState) RectI {
        const out = self.primaryOutputRect();
        return .{
            .x = out.x,
            .y = out.y + @max(0, out.h - self.taskbar_h),
            .w = out.w,
            .h = self.taskbar_h,
        };
    }

    pub fn startMenuRect(self: *const WmState, w: i32, h: i32) RectI {
        return self.startMenuRectForOutput(self.activeOutput(), w, h);
    }

    pub fn startMenuRectForOutput(self: *const WmState, out_id: OutId, w: i32, h: i32) RectI {
        const wa = self.workAreaForOutput(out_id);
        const mw = @min(w, @max(240, wa.w - 16));
        const mh = @min(h, @max(240, wa.h - 16));
        return .{
            .x = wa.x + 8,
            .y = wa.y + @max(8, wa.h - mh - 8),
            .w = mw,
            .h = mh,
        };
    }

    pub fn switcherRect(self: *const WmState, w: i32, h: i32) RectI {
        return self.switcherRectForOutput(self.activeOutput(), w, h);
    }

    pub fn switcherRectForOutput(self: *const WmState, out_id: OutId, w: i32, h: i32) RectI {
        const wa = self.workAreaForOutput(out_id);
        const sw = @min(w, @max(260, wa.w - 32));
        const sh = @min(h, @max(112, wa.h - 32));
        return .{
            .x = wa.x + @divTrunc(wa.w - sw, 2),
            .y = wa.y + @divTrunc(wa.h - sh, 2),
            .w = sw,
            .h = sh,
        };
    }

    pub fn statusPanelRect(self: *const WmState, w: i32, h: i32) RectI {
        return self.statusPanelRectForOutput(self.activeOutput(), w, h);
    }

    pub fn statusPanelRectForOutput(self: *const WmState, out_id: OutId, w: i32, h: i32) RectI {
        const wa = self.workAreaForOutput(out_id);
        const pw = @min(w, @max(220, wa.w - 16));
        const ph = @min(h, @max(116, wa.h - 16));
        return .{
            .x = wa.x + @max(8, wa.w - pw - 8),
            .y = wa.y + @max(8, wa.h - ph - 8),
            .w = pw,
            .h = ph,
        };
    }

    pub fn snapPreviewRect(self: *const WmState) ?RectI {
        if (self.snap_preview == .none) return null;
        const oid = self.snap_preview_output orelse self.activeOutput();
        const wa = self.workAreaForOutput(oid);
        const pad: i32 = 8;
        const dragged: ?WinId = switch (self.op) {
            .moving => |m| m.win,
            else => null,
        };
        const split_x = self.computeSplitXForOutput(oid, dragged, self.snap_preview);
        const left_w = split_x - wa.x;
        return switch (self.snap_preview) {
            .none => null,
            .maximized => .{
                .x = wa.x + pad,
                .y = wa.y + pad,
                .w = @max(64, wa.w - pad * 2),
                .h = @max(64, wa.h - pad * 2),
            },
            .left_half => .{
                .x = wa.x + pad,
                .y = wa.y + pad,
                .w = @max(64, left_w - pad - @divTrunc(pad, 2)),
                .h = @max(64, wa.h - pad * 2),
            },
            .right_half => .{
                .x = split_x + @divTrunc(pad, 2),
                .y = wa.y + pad,
                .w = @max(64, (wa.x + wa.w - split_x) - pad - @divTrunc(pad, 2)),
                .h = @max(64, wa.h - pad * 2),
            },
        };
    }

    pub fn getWindow(self: *WmState, id: WinId) ?*WindowState {
        if (id < 0 or id >= @as(WinId, @intCast(max_windows))) return null;
        const w = &self.windows[@intCast(id)];
        return if (w.alive) w else null;
    }

    pub fn getWindowConst(self: *const WmState, id: WinId) ?*const WindowState {
        if (id < 0 or id >= @as(WinId, @intCast(max_windows))) return null;
        const w = &self.windows[@intCast(id)];
        return if (w.alive) w else null;
    }

    pub fn getOutputConst(self: *const WmState, id: OutId) ?*const OutputState {
        if (id < 0 or id >= @as(OutId, @intCast(max_outputs))) return null;
        const o = &self.outputs[@intCast(id)];
        return if (o.alive) o else null;
    }

    pub fn activeWindowCount(self: *const WmState) usize {
        return self.z_len;
    }

    // ---- Output events ----

    pub fn onOutputCreated(self: *WmState, id: OutId) void {
        if (id < 0 or id >= @as(OutId, @intCast(max_outputs))) return;
        self.outputs[@intCast(id)] = .{ .alive = true, .id = id };
        if (self.primary_output == null) self.primary_output = id;
        // Re-bind any fullscreen windows that lost all outputs during hot-unplug
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindow(wid) orelse continue;
            if (win.fullscreen and win.fullscreen_output == null) {
                win.fullscreen_output = id;
                win.fullscreen_sent = false;
                self.manage_dirty = true;
            }
        }
        self.taskbar_dirty = true;
    }

    pub fn onOutputPosition(self: *WmState, id: OutId, x: i32, y: i32) void {
        if (id < 0 or id >= @as(OutId, @intCast(max_outputs))) return;
        const o = &self.outputs[@intCast(id)];
        if (!o.alive) return;
        const dx = x - o.x;
        const dy = y - o.y;
        if (dx != 0 or dy != 0) {
            // Snapshot windows on this output before moving its origin
            for (self.z_order[0..self.z_len]) |wid| {
                const win = self.getWindow(wid) orelse continue;
                if (self.outputForWindow(win) == id) {
                    self.cancelWindowAnim(win);
                    win.x += dx;
                    win.y += dy;
                    if (win.saved_rect.w > 0 and win.saved_rect.h > 0) {
                        win.saved_rect.x += dx;
                        win.saved_rect.y += dy;
                    }
                    win.titlebar_dirty = true;
                }
            }
            self.manage_dirty = true;
        }
        o.x = x;
        o.y = y;
        self.taskbar_dirty = true;
    }

    pub fn onOutputDimensions(self: *WmState, id: OutId, w: i32, h: i32) void {
        if (id < 0 or id >= @as(OutId, @intCast(max_outputs))) return;
        const o = &self.outputs[@intCast(id)];
        if (!o.alive) return;
        const prev_wa_w = self.workAreaForOutput(id).w;
        o.w = @max(1, w);
        o.h = @max(1, h);
        self.relayoutWindowsForOutput(id, prev_wa_w);
        self.taskbar_dirty = true;
    }

    /// Updates taskbar height and immediately relayouts snapped windows and clamps floating windows across all outputs.
    pub fn onTaskbarHeightChanged(self: *WmState, new_h: i32) void {
        const clamped = std.math.clamp(new_h, 32, 52);
        if (clamped == self.taskbar_h) return;
        self.taskbar_h = clamped;
        self.relayoutAllOutputs();
        self.taskbar_dirty = true;
        self.manage_dirty = true;
    }

    fn relayoutAllOutputs(self: *WmState) void {
        for (self.outputs) |o| {
            if (o.alive) {
                self.relayoutWindowsForOutput(o.id, self.workAreaForOutput(o.id).w);
            }
        }
    }

    fn relayoutWindowsForOutput(self: *WmState, out_id: OutId, prev_wa_w: i32) void {
        const wa = self.workAreaForOutput(out_id);
        const width_changed = (prev_wa_w > 0 and prev_wa_w != wa.w);
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindow(wid) orelse continue;
            if (self.outputForWindow(win) != out_id) continue;
            const old_x = win.x;
            const old_y = win.y;
            const old_w = win.w;
            const old_h = win.h;
            if (win.fullscreen) {
                const fs_out = win.fullscreen_output orelse out_id;
                if (fs_out == out_id) {
                    const out_r = self.outputRect(out_id);
                    win.x = out_r.x;
                    win.y = out_r.y;
                    win.w = out_r.w;
                    win.h = out_r.h;
                }
            } else switch (win.snap_state) {
                .none => {
                    clampFloatingWindowToWorkArea(win, wa);
                },
                .maximized => {
                    const top_deco = win.topDecorationHeight();
                    const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                    win.x = wa.x + bw;
                    win.y = wa.y + top_deco;
                    win.w = @max(min_win_w, wa.w - bw * 2);
                    win.h = @max(min_win_h, wa.h - top_deco - bw);
                },
                .left_half => {
                    const top_deco = win.topDecorationHeight();
                    const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                    const max_w = @max(min_win_w, wa.w - min_win_w - bw * 2);
                    const target_w: i32 = if (width_changed) blk: {
                        const old_outer = @as(i64, win.w + bw * 2);
                        const scaled_outer: i32 = @intCast(@divTrunc(old_outer * wa.w + @divTrunc(prev_wa_w, 2), prev_wa_w));
                        break :blk scaled_outer - bw * 2;
                    } else win.w;
                    win.x = wa.x + bw;
                    win.y = wa.y + top_deco;
                    win.w = std.math.clamp(target_w, min_win_w, max_w);
                    win.h = @max(min_win_h, wa.h - top_deco - bw);
                },
                .right_half => {
                    const top_deco = win.topDecorationHeight();
                    const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                    const max_w = @max(min_win_w, wa.w - min_win_w - bw * 2);
                    const target_w: i32 = if (width_changed) blk: {
                        const old_outer = @as(i64, win.w + bw * 2);
                        const scaled_outer: i32 = @intCast(@divTrunc(old_outer * wa.w + @divTrunc(prev_wa_w, 2), prev_wa_w));
                        break :blk scaled_outer - bw * 2;
                    } else win.w;
                    const new_w = std.math.clamp(target_w, min_win_w, max_w);
                    win.x = (wa.x + wa.w) - bw - new_w;
                    win.y = wa.y + top_deco;
                    win.w = new_w;
                    win.h = @max(min_win_h, wa.h - top_deco - bw);
                },
            }
            if (win.x != old_x or win.y != old_y or win.w != old_w or win.h != old_h) {
                self.cancelWindowAnim(win);
                if (win.w != old_w or win.h != old_h) {
                    win.dims_dirty = true;
                    win.titlebar_dirty = true;
                }
                self.manage_dirty = true;
            }
        }
    }

    pub fn onOutputRemoved(self: *WmState, id: OutId) void {
        if (id < 0 or id >= @as(OutId, @intCast(max_outputs))) return;
        // Snapshot which windows lived on the removed output and its width before marking it dead
        var on_removed: [max_windows]bool = @splat(false);
        const removed_w: i32 = @max(1, self.outputs[@intCast(id)].w);
        for (self.z_order[0..self.z_len]) |wid| {
            if (self.getWindowConst(wid)) |w| {
                if (self.outputForWindow(w) == id) on_removed[@intCast(wid)] = true;
            }
        }

        const o = &self.outputs[@intCast(id)];
        o.alive = false;
        o.removed_pending_destroy = true;
        self.wallpaper_shells[@intCast(id)] = null;
        self.taskbar_shells[@intCast(id)] = null;
        if (self.primary_output == id) {
            self.primary_output = null;
            for (0..max_outputs) |i| {
                if (self.outputs[i].alive) {
                    self.primary_output = @intCast(i);
                    break;
                }
            }
        }
        if (self.snap_preview_output == id) {
            self.snap_preview = .none;
            self.snap_preview_output = null;
        }
        // Migrate windows that were on the removed output to the nearest surviving output,
        // scaling snapped widths proportionally from the removed output's width.
        for (self.z_order[0..self.z_len]) |wid| {
            if (!on_removed[@intCast(wid)]) continue;
            const win = self.getWindow(wid) orelse continue;
            self.cancelWindowAnim(win);
            const dst_out = self.outputForWindow(win);
            const wa = self.workAreaForOutput(dst_out);
            const old_w = win.w;
            const old_h = win.h;
            if (win.fullscreen) {
                if (self.primary_output != null) {
                    const out_r = self.outputRect(dst_out);
                    win.fullscreen_output = dst_out;
                    win.fullscreen_sent = false; // re-bind fullscreen to surviving output
                    win.x = out_r.x;
                    win.y = out_r.y;
                    win.w = out_r.w;
                    win.h = out_r.h;
                } else {
                    win.fullscreen_output = null;
                    win.fullscreen_sent = false;
                }
            } else switch (win.snap_state) {
                .none => clampFloatingWindowToWorkArea(win, wa),
                .maximized => {
                    const top_deco = win.topDecorationHeight();
                    const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                    win.x = wa.x + bw;
                    win.y = wa.y + top_deco;
                    win.w = @max(min_win_w, wa.w - bw * 2);
                    win.h = @max(min_win_h, wa.h - top_deco - bw);
                },
                .left_half => {
                    const top_deco = win.topDecorationHeight();
                    const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                    const max_w = @max(min_win_w, wa.w - min_win_w - bw * 2);
                    const old_outer = @as(i64, win.w + bw * 2);
                    const scaled_outer: i32 = @intCast(@divTrunc(old_outer * wa.w + @divTrunc(removed_w, 2), removed_w));
                    win.x = wa.x + bw;
                    win.y = wa.y + top_deco;
                    win.w = std.math.clamp(scaled_outer - bw * 2, min_win_w, max_w);
                    win.h = @max(min_win_h, wa.h - top_deco - bw);
                },
                .right_half => {
                    const top_deco = win.topDecorationHeight();
                    const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                    const max_w = @max(min_win_w, wa.w - min_win_w - bw * 2);
                    const old_outer = @as(i64, win.w + bw * 2);
                    const scaled_outer: i32 = @intCast(@divTrunc(old_outer * wa.w + @divTrunc(removed_w, 2), removed_w));
                    const new_w = std.math.clamp(scaled_outer - bw * 2, min_win_w, max_w);
                    win.x = (wa.x + wa.w) - bw - new_w;
                    win.y = wa.y + top_deco;
                    win.w = new_w;
                    win.h = @max(min_win_h, wa.h - top_deco - bw);
                },
            }
            if (win.w != old_w or win.h != old_h) {
                win.dims_dirty = true;
                win.titlebar_dirty = true;
            }
            self.manage_dirty = true;
        }
        self.taskbar_dirty = true;
    }

    // ---- Seat events ----

    pub fn onSeatCreated(self: *WmState, id: SeatId) void {
        if (id < 0 or id >= @as(SeatId, @intCast(max_seats))) return;
        self.seats[@intCast(id)] = .{ .alive = true, .id = id };
    }

    pub fn onSeatRemoved(self: *WmState, id: SeatId) void {
        if (id < 0 or id >= @as(SeatId, @intCast(max_seats))) return;
        self.cancelOpForSeat(id);
        self.seats[@intCast(id)].alive = false;
        self.seats[@intCast(id)].removed_pending_destroy = true;
    }

    fn cancelOpForSeat(self: *WmState, seat_id: SeatId) void {
        if (self.pending_op_start == seat_id) self.pending_op_start = null;
        if (self.pending_op_end == seat_id) self.pending_op_end = null;
        switch (self.op) {
            .moving => |m| {
                if (m.seat == seat_id) {
                    self.op = .none;
                    self.snap_preview = .none;
                    self.snap_preview_output = null;
                }
            },
            .resizing => |r| {
                if (r.seat == seat_id) {
                    self.pending_resize_end = r.win;
                    if (r.partner_win) |pid| self.pending_resize_end_partner = pid;
                    self.op = .none;
                }
            },
            .none => {},
        }
    }

    fn cancelOpForWindow(self: *WmState, win_id: WinId) void {
        switch (self.op) {
            .moving => |m| {
                if (m.win == win_id) {
                    self.pending_op_end = m.seat;
                    self.op = .none;
                    self.snap_preview = .none;
                    self.snap_preview_output = null;
                }
            },
            .resizing => |r| {
                if (r.win == win_id or r.partner_win == win_id) {
                    self.pending_op_end = r.seat;
                    self.pending_resize_end = r.win;
                    if (r.partner_win) |pid| self.pending_resize_end_partner = pid;
                    self.op = .none;
                }
            },
            .none => {},
        }
    }

    pub fn onPointerEnter(self: *WmState, seat_id: SeatId, win_id: WinId) void {
        if (seat_id < 0 or seat_id >= @as(SeatId, @intCast(max_seats))) return;
        self.seats[@intCast(seat_id)].hovered_win = if (self.getWindow(win_id) != null) win_id else null;
    }

    pub fn onPointerLeave(self: *WmState, seat_id: SeatId) void {
        if (seat_id < 0 or seat_id >= @as(SeatId, @intCast(max_seats))) return;
        self.seats[@intCast(seat_id)].hovered_win = null;
    }

    pub fn onPointerPosition(self: *WmState, seat_id: SeatId, x: i32, y: i32) void {
        if (seat_id < 0 or seat_id >= @as(SeatId, @intCast(max_seats))) return;
        self.seats[@intCast(seat_id)].pointer_x = x;
        self.seats[@intCast(seat_id)].pointer_y = y;
        self.seats[@intCast(seat_id)].has_pointer_pos = true;
        self.updateSnapPreview(seat_id);
    }

    pub fn primarySeatId(self: *const WmState) ?SeatId {
        for (0..max_seats) |i| {
            if (self.seats[i].alive) return @intCast(i);
        }
        return null;
    }

    // ---- Window events ----

    pub fn onWindowCreated(self: *WmState, id: WinId) void {
        if (id < 0 or id >= @as(WinId, @intCast(max_windows))) return;
        const win = &self.windows[@intCast(id)];
        win.* = .{
            .alive = true,
            .id = id,
            .cascade_slot = self.cascade_idx % 6,
        };
        self.cascade_idx +%= 1;
        self.placeWindowCentered(win);
        self.appendZ(id);
        self.appendTaskbar(id);
        self.setFocusedWindow(id);
    }

    pub fn onWindowDimensions(self: *WmState, id: WinId, w: i32, h: i32) void {
        const win = self.getWindow(id) orelse return;
        if (w > 0 and h > 0) {
            const prev_actual_w = win.actual_w;
            const prev_actual_h = win.actual_h;
            win.actual_w = w;
            win.actual_h = h;
            if (win.anim.kind == .geometry and win.anim.defer_dims) {
                // Keep target shrink dimensions intact while the client still reports its pre-shrink buffer size.
                win.has_real_dims = true;
                return;
            }
            if (win.anim.hold_clip_until_shrink and
                ((w <= win.w and h <= win.h) or (w < prev_actual_w or h < prev_actual_h)))
            {
                win.anim.hold_clip_until_shrink = false;
                win.anim.clip_dirty_clear = true;
                win.titlebar_dirty = true;
                self.manage_dirty = true;
            }
            // Anchor right/bottom edge to the client's actual committed size during top/left resize
            // so the opposite edge never jitters while waiting for async configure/grid-snapped commits.
            switch (self.op) {
                .resizing => |r| {
                    if (r.partner_win) |pid| {
                        const r_id = if (r.edges == edge_right) pid else r.win;
                        if (id == r_id) {
                            const r_start_x = if (r.edges == edge_right) r.partner_start_x else r.start_x;
                            const r_start_w = if (r.edges == edge_right) r.partner_start_w else r.start_w;
                            win.x = (r_start_x + r_start_w) - w;
                        }
                    } else if (id == r.win) {
                        if ((r.edges & edge_left) != 0) {
                            win.x = (r.start_x + r.start_w) - w;
                        }
                        if ((r.edges & edge_top) != 0) {
                            win.y = (r.start_y + r.start_h) - h;
                        }
                    }
                },
                else => {},
            }
            win.w = w;
            win.h = h;
            if (!win.has_real_dims and !win.user_moved) {
                win.has_real_dims = true;
                self.placeWindowCentered(win);
            } else {
                win.has_real_dims = true;
            }
        }
    }

    pub fn onWindowDimensionsHint(self: *WmState, id: WinId, min_w: i32, min_h: i32, max_w: i32, max_h: i32) void {
        const win = self.getWindow(id) orelse return;
        win.min_w = @max(min_win_w, min_w);
        win.min_h = @max(min_win_h, min_h);
        win.max_w = max_w;
        win.max_h = max_h;
    }

    pub fn onWindowDecorationHint(self: *WmState, id: WinId, hint: u32) void {
        const win = self.getWindow(id) orelse return;
        // 0 = ONLY_SUPPORTS_CSD, 1 = PREFERS_CSD, 2 = PREFERS_SSD, 3 = NO_PREFERENCE
        const next_mode: DecoMode = if (hint <= 1) .csd else .ssd;
        if (win.deco_mode != next_mode) {
            win.deco_mode = next_mode;
            win.deco_mode_sent = false;
            win.titlebar_dirty = true;
            if (!win.user_moved and win.snap_state == .none) {
                self.placeWindowCentered(win);
            }
        }
    }

    pub fn onWindowTitle(self: *WmState, id: WinId, title: []const u8) void {
        const win = self.getWindow(id) orelse return;
        const n = input.clampToUtf8Boundary(title, max_text_bytes);
        @memcpy(win.title_buf[0..n], title[0..n]);
        win.title_len = @intCast(n);
        win.titlebar_dirty = true;
        self.taskbar_dirty = true;
    }

    pub fn onWindowAppId(self: *WmState, id: WinId, app_id: []const u8) void {
        const win = self.getWindow(id) orelse return;
        const n = input.clampToUtf8Boundary(app_id, max_text_bytes);
        @memcpy(win.app_id_buf[0..n], app_id[0..n]);
        win.app_id_len = @intCast(n);
        win.titlebar_dirty = true;
        self.taskbar_dirty = true;
    }

    pub fn onWindowClosed(self: *WmState, id: WinId) void {
        if (id < 0 or id >= @as(WinId, @intCast(max_windows))) return;
        const win = &self.windows[@intCast(id)];
        win.anim = .{};
        win.alive = false;
        win.closed_pending_destroy = true;
        self.removeZ(id);
        self.removeTaskbar(id);

        switch (self.op) {
            .moving => |m| if (m.win == id) {
                self.pending_op_end = m.seat;
                self.op = .none;
                self.snap_preview = .none;
            },
            .resizing => |*r| {
                if (r.win == id) {
                    self.pending_op_end = r.seat;
                    if (r.partner_win) |pw| self.pending_resize_end_partner = pw;
                    self.op = .none;
                } else if (r.partner_win == id) {
                    r.partner_win = null;
                }
            },
            .none => {},
        }

        if (self.focused_win == id) {
            self.setFocusedWindow(self.topVisibleWindow());
        }
        for (&self.seats) |*s| {
            if (s.hovered_win == id) s.hovered_win = null;
        }
        self.taskbar_dirty = true;
    }

    // ---- Interactions & bindings ----

    pub fn onWindowInteraction(self: *WmState, id: WinId) void {
        if (self.getWindow(id) == null) return;
        self.focusAndRaise(id);
    }

    pub fn onMinimizeRequested(self: *WmState, id: WinId) void {
        if (self.getWindow(id)) |win| {
            if (win.fullscreen) self.onExitFullscreenRequested(id);
        }
        self.minimizeWindow(id);
    }

    pub fn onFullscreenRequested(self: *WmState, id: WinId, req_out: ?OutId) void {
        const win = self.getWindow(id) orelse return;
        const target_out = if (req_out) |ro|
            (if (self.getOutputConst(ro) != null) ro else self.outputForWindow(win))
        else
            self.outputForWindow(win);
        if (win.fullscreen and win.fullscreen_output == target_out) return;

        self.cancelWindowAnim(win);
        // Cancel any in-flight move/resize op targeting this window so deltas cannot corrupt fullscreen geometry
        switch (self.op) {
            .moving => |m| if (m.win == id) {
                self.pending_op_end = m.seat;
                self.op = .none;
                self.snap_preview = .none;
                self.snap_preview_output = null;
            },
            .resizing => |*r| {
                if (r.win == id) {
                    self.pending_op_end = r.seat;
                    self.pending_resize_end = id;
                    if (r.partner_win) |pw| self.pending_resize_end_partner = pw;
                    self.op = .none;
                } else if (r.partner_win == id) {
                    r.partner_win = null;
                }
            },
            .none => {},
        }
        if (!win.fullscreen) {
            win.pre_fs_snap = win.snap_state;
            win.pre_fs_rect = .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
        }
        const out_r = self.outputRect(target_out);
        win.fullscreen = true;
        win.fullscreen_output = target_out;
        win.fullscreen_sent = false;
        win.minimized = false;
        win.x = out_r.x;
        win.y = out_r.y;
        win.w = out_r.w;
        win.h = out_r.h;
        win.dims_dirty = true;
        win.titlebar_dirty = true;
        self.focusAndRaise(id);
        self.taskbar_dirty = true;
        self.manage_dirty = true;
    }

    pub fn onExitFullscreenRequested(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (!win.fullscreen) return;
        const oid = win.fullscreen_output orelse self.outputForWindow(win);
        win.fullscreen = false;
        win.fullscreen_output = null;
        win.snap_state = win.pre_fs_snap;
        const wa = self.workAreaForOutput(oid);
        const top_deco = win.topDecorationHeight();
        const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
        switch (win.snap_state) {
            .none => {
                if (win.pre_fs_rect.w >= min_win_w and win.pre_fs_rect.h >= min_win_h) {
                    win.x = win.pre_fs_rect.x;
                    win.y = win.pre_fs_rect.y;
                    win.w = win.pre_fs_rect.w;
                    win.h = win.pre_fs_rect.h;
                }
                clampFloatingWindowToWorkArea(win, wa);
            },
            .maximized => {
                win.x = wa.x + bw;
                win.y = wa.y + top_deco;
                win.w = @max(min_win_w, wa.w - bw * 2);
                win.h = @max(min_win_h, wa.h - top_deco - bw);
            },
            .left_half => {
                const max_w = @max(min_win_w, wa.w - min_win_w - bw * 2);
                const target_w: i32 = if (self.findTopSnappedPartnerOnOutput(oid, id, .right_half) != null)
                    self.computeSplitXForOutput(oid, id, .left_half) - wa.x - bw * 2
                else if (win.pre_fs_rect.w >= min_win_w)
                    win.pre_fs_rect.w
                else
                    @divTrunc(wa.w, 2) - bw * 2;
                win.x = wa.x + bw;
                win.y = wa.y + top_deco;
                win.w = std.math.clamp(target_w, min_win_w, max_w);
                win.h = @max(min_win_h, wa.h - top_deco - bw);
            },
            .right_half => {
                const max_w = @max(min_win_w, wa.w - min_win_w - bw * 2);
                const target_w: i32 = if (self.findTopSnappedPartnerOnOutput(oid, id, .left_half) != null)
                    (wa.x + wa.w) - self.computeSplitXForOutput(oid, id, .right_half) - bw * 2
                else if (win.pre_fs_rect.w >= min_win_w)
                    win.pre_fs_rect.w
                else
                    wa.w - @divTrunc(wa.w, 2) - bw * 2;
                const new_w = std.math.clamp(target_w, min_win_w, max_w);
                win.x = (wa.x + wa.w) - bw - new_w;
                win.y = wa.y + top_deco;
                win.w = new_w;
                win.h = @max(min_win_h, wa.h - top_deco - bw);
            },
        }
        win.dims_dirty = true;
        win.titlebar_dirty = true;
        self.taskbar_dirty = true;
        self.manage_dirty = true;
    }

    pub fn onToggleFullscreen(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (win.fullscreen) {
            self.onExitFullscreenRequested(id);
        } else {
            self.onFullscreenRequested(id, null);
        }
    }

    pub fn onSnapWindow(self: *WmState, id: WinId, target: SnapState) void {
        const win = self.getWindow(id) orelse return;
        if (win.fullscreen) {
            self.onExitFullscreenRequested(id);
            if (target == .none) return;
        }
        self.onSnapWindowOnOutput(id, self.outputForWindow(win), target);
    }

    pub fn onSnapWindowOnOutput(self: *WmState, id: WinId, out_id: OutId, target: SnapState) void {
        const win = self.getWindow(id) orelse return;
        if (win.minimized) return;
        self.cancelOpForWindow(id);
        const from = win.visualRect();
        if (target == .none) {
            if (win.snap_state != .none) {
                win.snap_state = .none;
                if (win.saved_rect.w >= min_win_w and win.saved_rect.h >= min_win_h) {
                    win.x = win.saved_rect.x;
                    win.y = win.saved_rect.y;
                    win.w = win.saved_rect.w;
                    win.h = win.saved_rect.h;
                }
                clampFloatingWindowToWorkArea(win, self.workAreaForOutput(self.outputForWindow(win)));
                const to: RectI = .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
                self.beginGeometryAnim(win, from, to, false);
                win.titlebar_dirty = true;
                self.manage_dirty = true;
            }
            return;
        }

        if (win.snap_state == .none) {
            win.saved_rect = .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
        }
        const wa = self.workAreaForOutput(out_id);
        const top_deco = win.topDecorationHeight();
        const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
        const avail_h = @max(min_win_h, wa.h - top_deco - bw);
        const split_x = self.computeSplitXForOutput(out_id, id, target);
        switch (target) {
            .maximized => {
                win.x = wa.x + bw;
                win.y = wa.y + top_deco;
                win.w = @max(min_win_w, wa.w - bw * 2);
                win.h = avail_h;
            },
            .left_half => {
                const left_w = split_x - wa.x;
                win.x = wa.x + bw;
                win.y = wa.y + top_deco;
                win.w = @max(min_win_w, left_w - bw * 2);
                win.h = avail_h;
            },
            .right_half => {
                const right_w = (wa.x + wa.w) - split_x;
                win.x = split_x + bw;
                win.y = wa.y + top_deco;
                win.w = @max(min_win_w, right_w - bw * 2);
                win.h = avail_h;
            },
            .none => unreachable,
        }
        win.snap_state = target;
        const to: RectI = .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
        self.beginGeometryAnim(win, from, to, target != .maximized);
        win.user_moved = true;
        win.titlebar_dirty = true;
        self.focusAndRaise(id);
        self.manage_dirty = true;
    }

    pub fn onToggleMaximize(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (win.snap_state == .maximized) {
            self.onSnapWindow(id, .none);
        } else {
            self.onSnapWindow(id, .maximized);
        }
    }

    pub fn onTaskbarToggleWindow(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (win.minimized) {
            self.restoreMinimizedWindow(id);
        } else if (self.focused_win == id) {
            self.minimizeWindow(id);
        } else {
            self.focusAndRaise(id);
            self.taskbar_dirty = true;
            self.manage_dirty = true;
        }
    }

    pub fn onPointerMoveStart(self: *WmState, seat_id: SeatId, target_win: ?WinId) void {
        if (self.op != .none) return;
        const wid = target_win orelse self.hoveredOrFocused(seat_id) orelse return;
        const win = self.getWindow(wid) orelse return;
        if (win.minimized or win.fullscreen) return;
        self.cancelWindowAnim(win);
        self.focusAndRaise(wid);
        self.op = .{ .moving = .{
            .seat = seat_id,
            .win = wid,
            .start_x = win.x,
            .start_y = win.y,
            .moved = false,
            .unsnapped = false,
        } };
        self.pending_op_start = seat_id;
        self.manage_dirty = true;
    }

    pub fn onPointerResizeStart(self: *WmState, seat_id: SeatId, target_win: ?WinId, edges: u32) void {
        if (self.op != .none) return;
        const wid = target_win orelse self.hoveredOrFocused(seat_id) orelse return;
        const win = self.getWindow(wid) orelse return;
        if (win.minimized or win.fullscreen) return;
        self.cancelWindowAnim(win);
        const eff_edges = if (edges != 0) edges else (edge_bottom | edge_right);

        // Linked split-divider resize: dragging the shared center edge between left_half and right_half
        var partner_win: ?WinId = null;
        var partner_start_x: i32 = 0;
        var partner_start_w: i32 = 0;
        const win_out = self.outputForWindow(win);
        if (win.snap_state == .left_half and eff_edges == edge_right) {
            if (self.findTopSnappedPartnerOnOutput(win_out, wid, .right_half)) |pid| {
                const pw = self.getWindow(pid).?;
                partner_win = pid;
                partner_start_x = pw.x;
                partner_start_w = if (pw.has_real_dims) pw.actual_w else pw.w;
            }
        } else if (win.snap_state == .right_half and eff_edges == edge_left) {
            if (self.findTopSnappedPartnerOnOutput(win_out, wid, .left_half)) |pid| {
                const pw = self.getWindow(pid).?;
                partner_win = pid;
                partner_start_x = pw.x;
                partner_start_w = if (pw.has_real_dims) pw.actual_w else pw.w;
            }
        }

        const keep_half_snap = (win.snap_state == .left_half and eff_edges == edge_right) or
            (win.snap_state == .right_half and eff_edges == edge_left);
        self.focusAndRaise(wid);
        if (!keep_half_snap and win.snap_state != .none) {
            win.snap_state = .none;
            win.titlebar_dirty = true;
        }
        const start_w = if (win.has_real_dims) win.actual_w else win.w;
        const start_h = if (win.has_real_dims) win.actual_h else win.h;
        self.op = .{ .resizing = .{
            .seat = seat_id,
            .win = wid,
            .start_x = win.x,
            .start_y = win.y,
            .start_w = start_w,
            .start_h = start_h,
            .edges = eff_edges,
            .partner_win = partner_win,
            .partner_start_x = partner_start_x,
            .partner_start_w = partner_start_w,
        } };
        self.pending_op_start = seat_id;
        self.pending_resize_start = wid;
        self.pending_resize_start_partner = partner_win;
        self.manage_dirty = true;
    }

    pub fn onOpDelta(self: *WmState, seat_id: SeatId, dx: i32, dy: i32) void {
        switch (self.op) {
            .moving => |*m| {
                if (m.seat != seat_id) return;
                if (@abs(dx) > 4 or @abs(dy) > 4) m.moved = true;
                if (self.getWindow(m.win)) |win| {
                    // Pulling a maximized/snapped window away (> 8px) restores its floating dimensions
                    if (win.snap_state != .none and !m.unsnapped and (@abs(dx) > 8 or @abs(dy) > 8)) {
                        win.snap_state = .none;
                        if (win.saved_rect.w >= min_win_w and win.saved_rect.h >= min_win_h) {
                            win.w = win.saved_rect.w;
                            win.h = win.saved_rect.h;
                        }
                        if (seat_id >= 0 and seat_id < @as(SeatId, @intCast(max_seats)) and self.seats[@intCast(seat_id)].has_pointer_pos) {
                            const s = self.seats[@intCast(seat_id)];
                            m.start_x = s.pointer_x - @divTrunc(win.w, 2) - dx;
                            m.start_y = s.pointer_y + @divTrunc(win.topDecorationHeight(), 2) - dy;
                        }
                        win.dims_dirty = true;
                        win.titlebar_dirty = true;
                        m.unsnapped = true;
                    }
                    win.x = m.start_x + dx;
                    win.y = m.start_y + dy;
                    // Allow free horizontal and vertical dragging across all monitors (stacked or side-by-side);
                    // final drop clamps cleanly to the destination output's work area in onOpRelease.
                    const bounds = self.allOutputsBounds();
                    clampFloatingWindowToWorkArea(win, bounds);
                    win.user_moved = true;
                }
                self.updateSnapPreview(seat_id);
            },
            .resizing => |r| {
                if (r.seat != seat_id) return;
                if (r.partner_win) |pid| {
                    const win = self.getWindow(r.win) orelse return;
                    const pwin = self.getWindow(pid) orelse return;
                    const win_is_left = (r.edges == edge_right);
                    const l_win = if (win_is_left) win else pwin;
                    const r_win = if (win_is_left) pwin else win;
                    const l_start_w = if (win_is_left) r.start_w else r.partner_start_w;
                    const r_start_x = if (win_is_left) r.partner_start_x else r.start_x;
                    const r_start_w = if (win_is_left) r.partner_start_w else r.start_w;

                    const min_dx_l = l_win.min_w - l_start_w;
                    const max_dx_l = if (l_win.max_w > 0) l_win.max_w - l_start_w else std.math.maxInt(i32);
                    const max_dx_r = r_start_w - r_win.min_w;
                    const min_dx_r = if (r_win.max_w > 0) r_start_w - r_win.max_w else std.math.minInt(i32);
                    const lo = @max(min_dx_l, min_dx_r);
                    const hi = @min(max_dx_l, max_dx_r);
                    const cdx = if (lo <= hi) std.math.clamp(dx, lo, hi) else 0;

                    l_win.w = l_start_w + cdx;
                    l_win.dims_dirty = true;
                    r_win.w = r_start_w - cdx;
                    r_win.x = if (r_win.has_real_dims) (r_start_x + r_start_w) - r_win.actual_w else r_start_x + cdx;
                    r_win.dims_dirty = true;
                    return;
                }
                if (self.getWindow(r.win)) |win| {
                    if ((r.edges & edge_right) != 0) {
                        var nw = @max(win.min_w, r.start_w + dx);
                        if (win.max_w > 0) nw = @min(nw, win.max_w);
                        win.w = nw;
                    } else if ((r.edges & edge_left) != 0) {
                        var nw = @max(win.min_w, r.start_w - dx);
                        if (win.max_w > 0) nw = @min(nw, win.max_w);
                        const right = r.start_x + r.start_w;
                        win.x = if (win.has_real_dims) right - win.actual_w else right - nw;
                        win.w = nw;
                        win.user_moved = true;
                    }

                    if ((r.edges & edge_bottom) != 0) {
                        var nh = @max(win.min_h, r.start_h + dy);
                        if (win.max_h > 0) nh = @min(nh, win.max_h);
                        win.h = nh;
                    } else if ((r.edges & edge_top) != 0) {
                        const wa = self.workAreaForOutput(self.outputForWindow(win));
                        const top_deco = win.topDecorationHeight();
                        const min_y = wa.y + top_deco;
                        const max_y = if (top_deco > 0) wa.y + wa.h else @max(min_y, wa.y + wa.h - 32);
                        const bottom = r.start_y + r.start_h;
                        var nh = @max(win.min_h, r.start_h - dy);
                        if (win.max_h > 0) nh = @min(nh, win.max_h);
                        var ny = bottom - nh;
                        if (ny < min_y) {
                            nh = @max(win.min_h, bottom - min_y);
                            if (win.max_h > 0) nh = @min(nh, win.max_h);
                            ny = bottom - nh;
                        } else if (ny > max_y) {
                            nh = @max(win.min_h, bottom - max_y);
                            if (win.max_h > 0) nh = @min(nh, win.max_h);
                            ny = bottom - nh;
                        }
                        win.y = if (win.has_real_dims) bottom - win.actual_h else ny;
                        win.h = nh;
                        win.user_moved = true;
                    }
                    win.dims_dirty = true;
                }
            },
            .none => {},
        }
    }

    pub fn onOpRelease(self: *WmState, seat_id: SeatId) void {
        switch (self.op) {
            .moving => |m| {
                if (m.seat != seat_id) return;
                self.pending_op_end = seat_id;
                self.op = .none;
                self.manage_dirty = true;

                // Commit the previewed Aero Snap target (only when actually dragged)
                const snap_out = self.snap_preview_output orelse self.activeOutput();
                const target = if (m.moved) self.computeEdgeSnap(seat_id) else SnapState.none;
                self.snap_preview = .none;
                self.snap_preview_output = null;
                if (target != .none) {
                    self.onSnapWindowOnOutput(m.win, snap_out, target);
                } else if (self.getWindow(m.win)) |win| {
                    if (win.snap_state == .none) {
                        const drop_out = self.outputForWindow(win);
                        clampFloatingWindowToWorkArea(win, self.workAreaForOutput(drop_out));
                    }
                }
            },
            .resizing => |r| {
                if (r.seat != seat_id) return;
                if (r.partner_win) |pid| {
                    // Re-propose exact tiled dimensions as RESIZING ends so grid-snapped terminals
                    // (e.g. foot) expand to fill the exact split width and work-area height with zero gap.
                    const wa = if (self.getWindow(r.win)) |w0| self.workAreaForOutput(self.outputForWindow(w0)) else self.workArea();
                    if (self.getWindow(r.win)) |win| {
                        const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                        win.h = @max(min_win_h, wa.h - win.topDecorationHeight() - bw);
                        win.dims_dirty = true;
                    }
                    if (self.getWindow(pid)) |pwin| {
                        const bw: i32 = if (pwin.deco_mode == .ssd) ssd_border_w else 0;
                        pwin.h = @max(min_win_h, wa.h - pwin.topDecorationHeight() - bw);
                        pwin.dims_dirty = true;
                    }
                } else if (self.getWindow(r.win)) |win| {
                    if (win.snap_state == .left_half or win.snap_state == .right_half) {
                        // Keep exact tiled work-area height after solo half-screen width adjustment
                        const wa = self.workAreaForOutput(self.outputForWindow(win));
                        const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else 0;
                        win.h = @max(min_win_h, wa.h - win.topDecorationHeight() - bw);
                        win.dims_dirty = true;
                    } else if (win.has_real_dims) {
                        win.w = win.actual_w;
                        win.h = win.actual_h;
                    }
                }
                self.pending_op_end = seat_id;
                self.pending_resize_end = r.win;
                self.pending_resize_end_partner = r.partner_win;
                self.op = .none;
                self.manage_dirty = true;
            },
            .none => {},
        }
    }

    pub fn onCloseFocused(self: *WmState) void {
        if (self.focused_win) |wid| {
            self.pending_close = wid;
            self.manage_dirty = true;
        }
    }

    /// Restores `id` if minimized, raises it to the top of z-order, and focuses it.
    pub fn focusAndRestoreWindow(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (win.minimized) {
            self.restoreMinimizedWindow(id);
            return;
        }
        self.focusAndRaise(id);
        self.taskbar_dirty = true;
        self.manage_dirty = true;
    }

    pub fn onCycleFocus(self: *WmState) void {
        if (self.z_len == 0) return;
        // Pick the bottom-most visible window and raise it to top (Alt/Super+Tab cycling)
        for (self.z_order[0..self.z_len]) |wid| {
            if (self.getWindow(wid)) |win| {
                if (!win.minimized and self.focused_win != wid) {
                    self.focusAndRaise(wid);
                    return;
                }
            }
        }
    }

    // ---- Manage & Render Transaction Emitters ----

    /// Emits all Manage-phase protocol commands and finishes with `manageFinish()`.
    pub fn applyManage(self: *WmState, sink: anytype) void {
        self.manage_dirty = false;

        // Clean up destroyed objects
        for (&self.windows) |*w| {
            if (w.closed_pending_destroy) {
                sink.destroyWindow(w.id);
                w.* = .{};
            }
        }
        for (&self.outputs) |*o| {
            if (o.removed_pending_destroy) {
                sink.destroyOutput(o.id);
                o.* = .{};
            }
        }
        for (&self.seats) |*s| {
            if (s.removed_pending_destroy) {
                sink.destroySeat(s.id);
                s.* = .{};
            }
        }

        // Enable pointer & XKB bindings on active seats (idempotent in C bridge; handles late xkb_bindings arrival)
        for (&self.seats) |*s| {
            if (s.alive) {
                sink.enableSeatBindings(s.id);
                s.bindings_enabled = true;
            }
        }

        // Pending window close & resize notifications
        if (self.pending_close) |wid| {
            if (self.getWindow(wid) != null) sink.closeWindow(wid);
            self.pending_close = null;
        }
        if (self.pending_resize_start) |wid| {
            if (self.getWindow(wid) != null) sink.informResizeStart(wid);
            self.pending_resize_start = null;
        }
        if (self.pending_resize_start_partner) |pid| {
            if (self.getWindow(pid) != null) sink.informResizeStart(pid);
            self.pending_resize_start_partner = null;
        }
        if (self.pending_resize_end) |wid| {
            if (self.getWindow(wid) != null) sink.informResizeEnd(wid);
            self.pending_resize_end = null;
        }
        if (self.pending_resize_end_partner) |pid| {
            if (self.getWindow(pid) != null) sink.informResizeEnd(pid);
            self.pending_resize_end_partner = null;
        }

        // Pending pointer op start/end
        if (self.pending_op_start) |sid| {
            if (sid >= 0 and sid < @as(SeatId, @intCast(max_seats)) and self.seats[@intCast(sid)].alive) {
                sink.opStartPointer(sid);
            }
            self.pending_op_start = null;
        }
        if (self.pending_op_end) |sid| {
            if (sid >= 0 and sid < @as(SeatId, @intCast(max_seats)) and self.seats[@intCast(sid)].alive) {
                sink.opEnd(sid);
            }
            self.pending_op_end = null;
        }

        // Window dimensions, capabilities, SSD/CSD mode, maximize state, and visibility
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindow(wid) orelse continue;
            if (!win.caps_sent) {
                sink.setWindowCapabilities(wid, 2 | 4 | 8); // MAXIMIZE | FULLSCREEN | MINIMIZE
                win.caps_sent = true;
            }
            if (!win.deco_mode_sent and win.deco_mode != .undecided) {
                if (win.deco_mode == .ssd) {
                    sink.useSsd(wid);
                } else {
                    sink.useCsd(wid);
                }
                win.deco_mode_sent = true;
            }
            const defer_shrink_cfg = (win.anim.kind == .geometry and win.anim.defer_dims);
            if (!defer_shrink_cfg) {
                if (win.fullscreen and !win.fullscreen_informed) {
                    sink.informFullscreen(wid);
                    win.fullscreen_informed = true;
                } else if (!win.fullscreen and win.fullscreen_informed) {
                    sink.informNotFullscreen(wid);
                    win.fullscreen_informed = false;
                }
                if (win.fullscreen and !win.fullscreen_sent) {
                    const oid = win.fullscreen_output orelse self.outputForWindow(win);
                    if (self.getOutputConst(oid) != null) {
                        sink.fullscreenWindow(wid, oid);
                        win.fullscreen_sent = true;
                    }
                } else if (!win.fullscreen and win.fullscreen_sent) {
                    sink.exitFullscreenWindow(wid);
                    win.fullscreen_sent = false;
                }
                const is_max = (!win.fullscreen and win.snap_state == .maximized);
                if (is_max and !win.max_informed) {
                    sink.informMaximized(wid);
                    win.max_informed = true;
                } else if (!is_max and win.max_informed) {
                    sink.informUnmaximized(wid);
                    win.max_informed = false;
                }
                const want_tiled: u32 = if (win.fullscreen)
                    edge_top | edge_bottom | edge_left | edge_right
                else switch (win.snap_state) {
                    .none => 0,
                    .maximized, .left_half, .right_half => edge_top | edge_bottom | edge_left | edge_right,
                };
                if (want_tiled != win.tiled_edges_sent) {
                    sink.setWindowTiled(wid, want_tiled);
                    win.tiled_edges_sent = want_tiled;
                }
                if (win.dims_dirty) {
                    sink.proposeDimensions(wid, win.w, win.h);
                    win.dims_dirty = false;
                }
            }
            const should_hide = win.minimized and win.anim.kind != .minimize;
            if (should_hide and !win.hidden_sent) {
                sink.hideWindow(wid);
                win.hidden_sent = true;
            } else if (!should_hide and win.hidden_sent) {
                sink.showWindow(wid);
                win.hidden_sent = false;
            }
        }

        // Keyboard focus across active seats (Start Menu shell surface takes priority while open)
        for (&self.seats) |*s| {
            if (!s.alive) continue;
            if (self.focused_shell) |sh_id| {
                sink.focusShellSurface(s.id, sh_id);
                continue;
            }
            if (self.focused_win) |wid| {
                if (self.getWindow(wid)) |w| {
                    if (!w.minimized) {
                        sink.focusWindow(s.id, wid);
                        continue;
                    }
                }
            }
            sink.clearFocus(s.id);
        }

        if (self.should_exit_session) {
            sink.exitSession();
            self.should_exit_session = false;
        }

        sink.manageFinish();
    }

    /// Emits all Render-phase protocol commands (positions, z-order, borders, snap preview, taskbar, start menu) and finishes with `renderFinish()`.
    pub fn applyRender(
        self: *WmState,
        sink: anytype,
        focused_border_rgba: [4]u32,
        normal_border_rgba: [4]u32,
        taskbar_shell_id: ?ShellId,
        sync_taskbar_commit: bool,
        preview_shell_id: ?ShellId,
        backdrop_shell_id: ?ShellId,
        menu_shell_id: ?ShellId,
        menu_rect: ?RectI,
        overlays: []const OverlaySpec,
    ) void {
        const all_edges: u32 = edge_top | edge_bottom | edge_left | edge_right;
        const ssd_edges: u32 = edge_bottom | edge_left | edge_right;
        var any_multi_wp = false;
        for (self.outputs, 0..) |o, idx| {
            if (!o.alive) continue;
            if (self.wallpaper_shells[idx]) |wp_id| {
                any_multi_wp = true;
                sink.setShellPosition(wp_id, o.x, o.y);
                sink.placeShellBottom(wp_id);
            }
        }
        if (!any_multi_wp) {
            if (self.wallpaper_shell) |wp_id| {
                const out = self.primaryOutputRect();
                sink.setShellPosition(wp_id, out.x, out.y);
                sink.placeShellBottom(wp_id);
            }
        }
        const dragged_win: ?WinId = switch (self.op) {
            .moving => |m| m.win,
            else => null,
        };

        for (self.z_order[0..self.z_len]) |wid| {
            if (dragged_win == wid and preview_shell_id != null) continue;
            const win = self.getWindow(wid) orelse continue;
            if (!win.isVisibleForRender()) continue;
            if (win.fullscreen) {
                const fs_out = win.fullscreen_output orelse self.outputForWindow(win);
                // Only elevate above the taskbar when no higher visible window sits on the same output.
                if (self.isTopVisibleWindowOnOutput(wid, fs_out)) continue;
                const out_r = self.outputRect(fs_out);
                sink.setWindowPosition(wid, out_r.x, out_r.y);
                sink.placeWindowTop(wid);
                sink.setWindowBorders(wid, 0, 0, 0, 0, 0, 0);
                if (win.anim.clip_dirty_clear) {
                    sink.setWindowClipBox(wid, 0, 0, 0, 0);
                    win.anim.clip_dirty_clear = false;
                }
                continue;
            }
            const vis = win.visualRect();
            sink.setWindowPosition(wid, vis.x, vis.y);
            sink.placeWindowTop(wid);
            const is_focused = (self.focused_win == wid);
            const col = if (is_focused) focused_border_rgba else normal_border_rgba;
            const bw: i32 = if (win.deco_mode == .ssd) ssd_border_w else (if (is_focused) 2 else 1);
            const edges = if (win.deco_mode == .ssd) ssd_edges else all_edges;
            sink.setWindowBorders(wid, edges, bw, col[0], col[1], col[2], col[3]);
            if (win.deco_mode == .ssd) {
                sink.setDecorationOffset(wid, -ssd_border_w, -default_titlebar_h);
                sink.setDecorationBelowOffset(wid, -resize_border_px, -(default_titlebar_h + resize_border_px));
            }
            if ((win.anim.kind != .none and win.anim.use_clip) or win.anim.hold_clip_until_shrink) {
                const top_deco = win.topDecorationHeight();
                const clip_x = -bw;
                const clip_y = -(top_deco + bw);
                const clip_w = @max(1, vis.w + bw * 2);
                const clip_h = @max(1, vis.h + top_deco + bw * 2);
                sink.setWindowClipBox(wid, clip_x, clip_y, clip_w, clip_h);
            } else if (win.anim.clip_dirty_clear) {
                sink.setWindowClipBox(wid, 0, 0, 0, 0);
                win.anim.clip_dirty_clear = false;
            }
        }

        // Place snap preview behind the actively dragged window (and above all other windows)
        if (preview_shell_id) |pid| {
            if (self.snap_preview_visual_rect orelse self.snapPreviewRect()) |pr| {
                sink.setShellPosition(pid, pr.x, pr.y);
                sink.placeShellTop(pid);
            }
        }

        if (dragged_win) |wid| {
            if (preview_shell_id != null) {
                if (self.getWindow(wid)) |win| {
                    if (!win.minimized) {
                        sink.setWindowPosition(wid, win.x, win.y);
                        sink.placeWindowTop(wid);
                        const edges = if (win.deco_mode == .ssd) ssd_edges else all_edges;
                        sink.setWindowBorders(wid, edges, 2, focused_border_rgba[0], focused_border_rgba[1], focused_border_rgba[2], focused_border_rgba[3]);
                        if (win.deco_mode == .ssd) {
                            sink.setDecorationOffset(wid, -ssd_border_w, -default_titlebar_h);
                            sink.setDecorationBelowOffset(wid, -resize_border_px, -(default_titlebar_h + resize_border_px));
                        }
                        if (win.anim.clip_dirty_clear) {
                            sink.setWindowClipBox(wid, 0, 0, 0, 0);
                            win.anim.clip_dirty_clear = false;
                        }
                    }
                }
            }
        }

        var any_multi_tb = false;
        for (self.outputs, 0..) |o, idx| {
            if (!o.alive) continue;
            if (self.taskbar_shells[idx]) |sid| {
                any_multi_tb = true;
                const tb = self.taskbarRectForOutput(o.id);
                sink.setShellPosition(sid, tb.x, tb.y);
                sink.placeShellTop(sid);
                if (sync_taskbar_commit) {
                    sink.syncShellNextCommit(sid);
                }
            }
        }
        if (!any_multi_tb) {
            if (taskbar_shell_id) |sid| {
                const tb = self.taskbarRect();
                sink.setShellPosition(sid, tb.x, tb.y);
                sink.placeShellTop(sid);
                if (sync_taskbar_commit) {
                    sink.syncShellNextCommit(sid);
                }
            }
        }

        // Fullscreen windows that are topmost on their output cover the taskbar (no borders or SSD titlebar),
        // while still allowing popups, backdrop, notifications, and OSD overlays to appear on top.
        for (self.z_order[0..self.z_len]) |wid| {
            const win = self.getWindow(wid) orelse continue;
            if (!win.isVisibleForRender() or !win.fullscreen) continue;
            const fs_out = win.fullscreen_output orelse self.outputForWindow(win);
            if (!self.isTopVisibleWindowOnOutput(wid, fs_out)) continue;
            const out_r = self.outputRect(fs_out);
            sink.setWindowPosition(wid, out_r.x, out_r.y);
            sink.placeWindowTop(wid);
            sink.setWindowBorders(wid, 0, 0, 0, 0, 0, 0);
            if (win.anim.clip_dirty_clear) {
                sink.setWindowClipBox(wid, 0, 0, 0, 0);
                win.anim.clip_dirty_clear = false;
            }
        }

        if (backdrop_shell_id) |bid| {
            const bounds = self.allOutputsBounds();
            sink.setShellPosition(bid, bounds.x, bounds.y);
            sink.placeShellTop(bid);
        }

        if (menu_shell_id) |mid| {
            if (menu_rect) |mr| {
                sink.setShellPosition(mid, mr.x, mr.y);
                sink.placeShellTop(mid);
            }
        }

        for (overlays) |ov| {
            if (ov.shell_id) |oid| {
                if (ov.rect) |or_rect| {
                    sink.setShellPosition(oid, or_rect.x, or_rect.y);
                    sink.placeShellTop(oid);
                }
            }
        }

        sink.renderFinish();
    }

    // ---- Internal helpers ----

    fn animDurationSec(self: *const WmState, scale: f64) f64 {
        const ms = std.math.clamp(self.window_anim_ms, 0, 350);
        if (ms <= 0 or !self.anim_clock_enabled) return 0.0;
        return (@as(f64, @floatFromInt(ms)) / 1000.0) * scale;
    }

    fn cancelWindowAnim(self: *WmState, win: *WindowState) void {
        if (win.anim.kind == .none and !win.anim.hold_clip_until_shrink) return;
        if (win.anim.defer_dims) {
            win.dims_dirty = true;
            win.titlebar_dirty = true;
        }
        if (win.anim.use_clip or win.anim.hold_clip_until_shrink) {
            win.anim.clip_dirty_clear = true;
        }
        win.anim.kind = .none;
        win.anim.defer_dims = false;
        win.anim.use_clip = false;
        win.anim.hold_clip_until_shrink = false;
        self.manage_dirty = true;
    }

    fn beginGeometryAnim(self: *WmState, win: *WindowState, from: RectI, to: RectI, is_half_snap: bool) void {
        const dur = self.animDurationSec(if (is_half_snap) 0.9 else 1.0);
        const same_pos = (from.x == to.x and from.y == to.y);
        const same_size = (from.w == to.w and from.h == to.h);
        const was_clipped = win.anim.use_clip or win.anim.hold_clip_until_shrink;
        if (dur <= 0.0 or (same_pos and same_size)) {
            if (was_clipped) win.anim.clip_dirty_clear = true;
            win.anim.kind = .none;
            win.anim.defer_dims = false;
            win.anim.use_clip = false;
            win.anim.hold_clip_until_shrink = false;
            win.dims_dirty = true;
            return;
        }
        const pure_shrink = !same_size and to.w <= from.w and to.h <= from.h;
        win.anim = .{
            .kind = .geometry,
            .from = from,
            .to = to,
            .cur = from,
            .start_t = self.now_sec,
            .duration_s = dur,
            .defer_dims = pure_shrink,
            .use_clip = !same_size,
            .clip_dirty_clear = was_clipped and same_size,
        };
        if (!same_size and !pure_shrink) {
            win.dims_dirty = true;
        } else if (pure_shrink) {
            // Defer proposeDimensions until the shrink animation finishes so the buffer stays full while clipping down.
            win.dims_dirty = false;
        }
    }

    fn taskbarAnchorRect(self: *const WmState, id: WinId, win: *const WindowState) RectI {
        const out_id = self.outputForWindow(win);
        const tb = self.taskbarRectForOutput(out_id);
        var idx: i32 = 0;
        for (self.taskbar_order[0..self.taskbar_len], 0..) |wid, i| {
            if (wid == id) {
                idx = @intCast(i);
                break;
            }
        }
        const btn_w: i32 = 136;
        const min_x = tb.x + 84;
        const max_x = @max(min_x, tb.x + tb.w - 220 - btn_w);
        const anchor_x = std.math.clamp(min_x + idx * (btn_w + 6), min_x, max_x);
        return .{
            .x = anchor_x,
            .y = tb.y + win.topDecorationHeight(),
            .w = @min(btn_w, @max(48, win.w)),
            .h = 1,
        };
    }

    fn minimizeWindow(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (win.minimized) return;
        self.cancelOpForWindow(id);
        const from = win.visualRect();
        const dur = self.animDurationSec(0.88);
        win.minimized = true;
        win.titlebar_dirty = true;
        if (dur > 0.0) {
            if (win.anim.defer_dims) {
                win.dims_dirty = true;
            }
            win.anim = .{
                .kind = .minimize,
                .from = from,
                .to = self.taskbarAnchorRect(id, win),
                .cur = from,
                .start_t = self.now_sec,
                .duration_s = dur,
                .defer_dims = false,
                .use_clip = true,
                .clip_dirty_clear = false,
            };
        } else {
            self.cancelWindowAnim(win);
        }
        if (self.focused_win == id) {
            self.setFocusedWindow(self.topVisibleWindow());
        }
        self.taskbar_dirty = true;
        self.manage_dirty = true;
    }

    fn restoreMinimizedWindow(self: *WmState, id: WinId) void {
        const win = self.getWindow(id) orelse return;
        if (!win.minimized) return;
        const from = if (win.anim.kind == .minimize) win.anim.cur else self.taskbarAnchorRect(id, win);
        const to: RectI = .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
        win.minimized = false;
        win.titlebar_dirty = true;
        const dur = self.animDurationSec(1.0);
        if (dur > 0.0) {
            win.anim = .{
                .kind = .restore,
                .from = from,
                .to = to,
                .cur = from,
                .start_t = self.now_sec,
                .duration_s = dur,
                .defer_dims = false,
                .use_clip = true,
                .clip_dirty_clear = false,
            };
        } else {
            self.cancelWindowAnim(win);
        }
        self.focusAndRaise(id);
        self.taskbar_dirty = true;
        self.manage_dirty = true;
    }

    fn computeEdgeSnap(self: *const WmState, seat_id: SeatId) SnapState {
        if (seat_id < 0 or seat_id >= @as(SeatId, @intCast(max_seats))) return .none;
        const s = self.seats[@intCast(seat_id)];
        if (!s.has_pointer_pos) return .none;
        const oid = self.outputForPoint(s.pointer_x, s.pointer_y);
        const wa = self.workAreaForOutput(oid);
        if (s.pointer_x <= wa.x + snap_edge_margin) return .left_half;
        if (s.pointer_x >= wa.x + wa.w - snap_edge_margin) return .right_half;
        if (s.pointer_y <= wa.y + snap_edge_margin) return .maximized;
        return .none;
    }

    fn updateSnapPreview(self: *WmState, seat_id: SeatId) void {
        const next: SnapState = switch (self.op) {
            .moving => |m| if (m.seat == seat_id and m.moved) self.computeEdgeSnap(seat_id) else .none,
            else => .none,
        };
        self.snap_preview = next;
        if (next != .none and seat_id >= 0 and seat_id < @as(SeatId, @intCast(max_seats)) and self.seats[@intCast(seat_id)].has_pointer_pos) {
            const s = self.seats[@intCast(seat_id)];
            self.snap_preview_output = self.outputForPoint(s.pointer_x, s.pointer_y);
        } else {
            self.snap_preview_output = null;
        }
    }

    fn placeWindowCentered(self: *WmState, win: *WindowState) void {
        const wa = self.activeWorkArea();
        const top_deco = win.topDecorationHeight();
        const w = @min(win.w, @max(min_win_w, wa.w - 32));
        const h = @min(win.h, @max(min_win_h, wa.h - top_deco - 32));
        win.w = w;
        win.h = h;
        const step: i32 = @intCast(win.cascade_slot * 24);
        var cx = wa.x + @divTrunc(wa.w - w, 2) + step - 48;
        var cy = wa.y + top_deco + @divTrunc(wa.h - top_deco - h, 2) + step - 48;
        cx = std.math.clamp(cx, wa.x + 8, @max(wa.x + 8, wa.x + wa.w - w - 8));
        cy = std.math.clamp(cy, wa.y + top_deco + 8, @max(wa.y + top_deco + 8, wa.y + wa.h - h - 8));
        win.x = cx;
        win.y = cy;
    }

    fn appendTaskbar(self: *WmState, id: WinId) void {
        if (self.taskbar_len < max_windows) {
            self.taskbar_order[self.taskbar_len] = id;
            self.taskbar_len += 1;
        }
    }

    fn removeTaskbar(self: *WmState, id: WinId) void {
        for (0..self.taskbar_len) |i| {
            if (self.taskbar_order[i] == id) {
                var j = i;
                while (j + 1 < self.taskbar_len) : (j += 1) {
                    self.taskbar_order[j] = self.taskbar_order[j + 1];
                }
                self.taskbar_len -= 1;
                self.taskbar_order[self.taskbar_len] = -1;
                return;
            }
        }
    }

    fn setFocusedWindow(self: *WmState, next: ?WinId) void {
        if (self.focused_win) |prev| {
            if (prev != next) {
                if (self.getWindow(prev)) |pw| pw.titlebar_dirty = true;
            }
        }
        if (next) |nid| {
            if (self.getWindow(nid)) |nw| nw.titlebar_dirty = true;
        }
        self.focused_win = next;
        self.taskbar_dirty = true;
    }

    fn focusAndRaise(self: *WmState, id: WinId) void {
        self.setFocusedWindow(id);
        self.removeZ(id);
        self.appendZ(id);
    }

    fn appendZ(self: *WmState, id: WinId) void {
        if (self.z_len < max_windows) {
            self.z_order[self.z_len] = id;
            self.z_len += 1;
        }
    }

    fn removeZ(self: *WmState, id: WinId) void {
        for (0..self.z_len) |i| {
            if (self.z_order[i] == id) {
                var j = i;
                while (j + 1 < self.z_len) : (j += 1) {
                    self.z_order[j] = self.z_order[j + 1];
                }
                self.z_len -= 1;
                self.z_order[self.z_len] = -1;
                return;
            }
        }
    }

    fn computeSplitXForOutput(self: *const WmState, out_id: OutId, exclude: ?WinId, target: SnapState) i32 {
        const wa = self.workAreaForOutput(out_id);
        const fallback = wa.x + @divTrunc(wa.w, 2);
        const lo = wa.x + min_win_w;
        const hi = wa.x + wa.w - min_win_w;
        if (lo > hi) return fallback;

        const excl: WinId = exclude orelse -1;
        switch (target) {
            .right_half => {
                if (self.findTopSnappedPartnerOnOutput(out_id, excl, .left_half)) |lid| {
                    if (self.getWindowConst(lid)) |lw| {
                        const lbw: i32 = if (lw.deco_mode == .ssd) ssd_border_w else 0;
                        const w_eff = if (lw.has_real_dims) lw.actual_w else lw.w;
                        return std.math.clamp(lw.x + w_eff + lbw, lo, hi);
                    }
                }
            },
            .left_half => {
                if (self.findTopSnappedPartnerOnOutput(out_id, excl, .right_half)) |rid| {
                    if (self.getWindowConst(rid)) |rw| {
                        const rbw: i32 = if (rw.deco_mode == .ssd) ssd_border_w else 0;
                        return std.math.clamp(rw.x - rbw, lo, hi);
                    }
                }
            },
            else => {},
        }
        return fallback;
    }

    fn findTopSnappedPartnerOnOutput(self: *const WmState, out_id: OutId, exclude: WinId, target: SnapState) ?WinId {
        var i = self.z_len;
        while (i > 0) {
            i -= 1;
            const wid = self.z_order[i];
            if (wid == exclude) continue;
            if (self.getWindowConst(wid)) |w| {
                if (!w.minimized and w.snap_state == target and self.outputForWindow(w) == out_id) return wid;
            }
        }
        return null;
    }

    fn topVisibleWindow(self: *const WmState) ?WinId {
        var i = self.z_len;
        while (i > 0) {
            i -= 1;
            const wid = self.z_order[i];
            if (self.getWindowConst(wid)) |w| {
                if (!w.minimized) return wid;
            }
        }
        return null;
    }

    fn isTopVisibleWindowOnOutput(self: *const WmState, target_wid: WinId, out_id: OutId) bool {
        var i = self.z_len;
        while (i > 0) {
            i -= 1;
            const wid = self.z_order[i];
            const w = self.getWindowConst(wid) orelse continue;
            if (!w.isVisibleForRender()) continue;
            const w_out = if (w.fullscreen) (w.fullscreen_output orelse self.outputForWindow(w)) else self.outputForWindow(w);
            if (w_out == out_id) return wid == target_wid;
        }
        return false;
    }

    fn hoveredOrFocused(self: *const WmState, seat_id: SeatId) ?WinId {
        if (seat_id >= 0 and seat_id < @as(SeatId, @intCast(max_seats))) {
            if (self.seats[@intCast(seat_id)].hovered_win) |hw| return hw;
        }
        return self.focused_win;
    }
};

fn lerpRectI(a: RectI, b: RectI, t: f32) RectI {
    const tf: f64 = std.math.clamp(@as(f64, t), 0.0, 1.0);
    return .{
        .x = @intFromFloat(@round(@as(f64, @floatFromInt(a.x)) + @as(f64, @floatFromInt(b.x - a.x)) * tf)),
        .y = @intFromFloat(@round(@as(f64, @floatFromInt(a.y)) + @as(f64, @floatFromInt(b.y - a.y)) * tf)),
        .w = @max(1, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(a.w)) + @as(f64, @floatFromInt(b.w - a.w)) * tf)))),
        .h = @max(1, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(a.h)) + @as(f64, @floatFromInt(b.h - a.h)) * tf)))),
    };
}

fn clampFloatingWindowToWorkArea(win: *WindowState, wa: RectI) void {
    const top_deco = win.topDecorationHeight();
    const min_y = wa.y + top_deco;
    const max_y = if (top_deco > 0) wa.y + wa.h else @max(min_y, wa.y + wa.h - 32);
    const keep_x = @min(win.w, 64);
    const min_x = wa.x - win.w + keep_x;
    const max_x = wa.x + wa.w - keep_x;
    win.x = std.math.clamp(win.x, min_x, @max(min_x, max_x));
    win.y = std.math.clamp(win.y, min_y, @max(min_y, max_y));
}

// ============================================================================
// Unit Tests (run cross-platform without River/Wayland)
// ============================================================================

const MockSink = struct {
    manage_finishes: u32 = 0,
    render_finishes: u32 = 0,
    focused_win: ?WinId = null,
    cleared_focus: u32 = 0,
    bindings_enabled: u32 = 0,
    hidden_count: u32 = 0,
    shown_count: u32 = 0,
    closed_win: ?WinId = null,
    op_starts: u32 = 0,
    op_ends: u32 = 0,
    last_top_win: ?WinId = null,
    last_shell_y: i32 = -1,
    destroyed_wins: u32 = 0,
    propose_count: u32 = 0,
    last_proposed_w: i32 = 0,
    last_proposed_h: i32 = 0,
    last_win_x: i32 = 0,
    last_win_y: i32 = 0,
    clip_calls: u32 = 0,
    last_clip: RectI = .{},
    fs_enter_count: u32 = 0,
    fs_exit_count: u32 = 0,
    last_fs_out: ?OutId = null,

    pub fn enableSeatBindings(self: *MockSink, _: SeatId) void {
        self.bindings_enabled += 1;
    }
    pub fn proposeDimensions(self: *MockSink, _: WinId, w: i32, h: i32) void {
        self.propose_count += 1;
        self.last_proposed_w = w;
        self.last_proposed_h = h;
    }
    pub fn hideWindow(self: *MockSink, _: WinId) void {
        self.hidden_count += 1;
    }
    pub fn showWindow(self: *MockSink, _: WinId) void {
        self.shown_count += 1;
    }
    pub fn focusWindow(self: *MockSink, _: SeatId, wid: WinId) void {
        self.focused_win = wid;
    }
    pub fn focusShellSurface(_: *MockSink, _: SeatId, _: ShellId) void {}
    pub fn clearFocus(self: *MockSink, _: SeatId) void {
        self.focused_win = null;
        self.cleared_focus += 1;
    }
    pub fn closeWindow(self: *MockSink, wid: WinId) void {
        self.closed_win = wid;
    }
    pub fn informResizeStart(_: *MockSink, _: WinId) void {}
    pub fn informResizeEnd(_: *MockSink, _: WinId) void {}
    pub fn opStartPointer(self: *MockSink, _: SeatId) void {
        self.op_starts += 1;
    }
    pub fn opEnd(self: *MockSink, _: SeatId) void {
        self.op_ends += 1;
    }
    pub fn destroyWindow(self: *MockSink, _: WinId) void {
        self.destroyed_wins += 1;
    }
    pub fn destroyOutput(_: *MockSink, _: OutId) void {}
    pub fn destroySeat(_: *MockSink, _: SeatId) void {}
    pub fn exitSession(_: *MockSink) void {}
    pub fn manageFinish(self: *MockSink) void {
        self.manage_finishes += 1;
    }
    pub fn setWindowPosition(self: *MockSink, _: WinId, x: i32, y: i32) void {
        self.last_win_x = x;
        self.last_win_y = y;
    }
    pub fn placeWindowTop(self: *MockSink, wid: WinId) void {
        self.last_top_win = wid;
    }
    pub fn setWindowBorders(_: *MockSink, _: WinId, _: u32, _: i32, _: u32, _: u32, _: u32, _: u32) void {}
    pub fn setWindowClipBox(self: *MockSink, _: WinId, x: i32, y: i32, w: i32, h: i32) void {
        self.clip_calls += 1;
        self.last_clip = .{ .x = x, .y = y, .w = w, .h = h };
    }
    pub fn useSsd(_: *MockSink, _: WinId) void {}
    pub fn useCsd(_: *MockSink, _: WinId) void {}
    pub fn setWindowCapabilities(_: *MockSink, _: WinId, _: u32) void {}
    pub fn informMaximized(_: *MockSink, _: WinId) void {}
    pub fn informUnmaximized(_: *MockSink, _: WinId) void {}
    pub fn informFullscreen(_: *MockSink, _: WinId) void {}
    pub fn informNotFullscreen(_: *MockSink, _: WinId) void {}
    pub fn fullscreenWindow(self: *MockSink, _: WinId, oid: OutId) void {
        self.fs_enter_count += 1;
        self.last_fs_out = oid;
    }
    pub fn exitFullscreenWindow(self: *MockSink, _: WinId) void {
        self.fs_exit_count += 1;
    }
    pub fn setWindowTiled(_: *MockSink, _: WinId, _: u32) void {}
    pub fn setDecorationOffset(_: *MockSink, _: WinId, _: i32, _: i32) void {}
    pub fn setDecorationBelowOffset(_: *MockSink, _: WinId, _: i32, _: i32) void {}
    pub fn setShellPosition(self: *MockSink, _: ShellId, _: i32, y: i32) void {
        self.last_shell_y = y;
    }
    pub fn placeShellTop(_: *MockSink, _: ShellId) void {}
    pub fn placeShellBottom(_: *MockSink, _: ShellId) void {}
    pub fn syncShellNextCommit(_: *MockSink, _: ShellId) void {}
    pub fn renderFinish(self: *MockSink) void {
        self.render_finishes += 1;
    }
};

test "WmState manages window creation, z-order raise, minimize/restore, and taskbar placement" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1920, 1080);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowTitle(0, "Foot Terminal");
    wm.onWindowCreated(1);
    wm.onWindowTitle(1, "Firefox");

    try std.testing.expectEqual(@as(?WinId, 1), wm.focused_win);
    try std.testing.expectEqual(@as(usize, 2), wm.activeWindowCount());

    wm.applyManage(&sink);
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, 0, true, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(u32, 1), sink.bindings_enabled);
    try std.testing.expectEqual(@as(?WinId, 1), sink.focused_win);
    try std.testing.expectEqual(@as(?WinId, 1), sink.last_top_win);
    try std.testing.expectEqual(@as(i32, 1040), sink.last_shell_y);

    // Click focused window on taskbar -> minimizes it and falls back focus to window 0
    wm.onTaskbarToggleWindow(1);
    try std.testing.expectEqual(@as(?WinId, 0), wm.focused_win);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.hidden_count);
    try std.testing.expectEqual(@as(?WinId, 0), sink.focused_win);

    // Click minimized window on taskbar -> restores and focuses it; taskbar_order stays stable [0, 1]
    wm.onTaskbarToggleWindow(1);
    try std.testing.expectEqual(@as(?WinId, 1), wm.focused_win);
    try std.testing.expectEqual(@as(WinId, 0), wm.taskbar_order[0]);
    try std.testing.expectEqual(@as(WinId, 1), wm.taskbar_order[1]);
    wm.onWindowInteraction(0);
    try std.testing.expectEqual(@as(WinId, 0), wm.z_order[1]); // z_order raised 0 to top
    try std.testing.expectEqual(@as(WinId, 0), wm.taskbar_order[0]); // taskbar_order unchanged
    try std.testing.expectEqual(@as(WinId, 1), wm.taskbar_order[1]);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.shown_count);
    try std.testing.expectEqual(@as(?WinId, 0), sink.focused_win);
}

test "WmState pointer move, resize clamping, close, and focus fallback" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowCreated(1);

    const orig_x = wm.getWindowConst(1).?.x;
    const orig_y = wm.getWindowConst(1).?.y;

    // Move window 1 by (+50, +30)
    wm.onPointerMoveStart(0, 1);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.op_starts);
    wm.onOpDelta(0, 50, 30);
    try std.testing.expectEqual(orig_x + 50, wm.getWindowConst(1).?.x);
    try std.testing.expectEqual(orig_y + 30, wm.getWindowConst(1).?.y);
    wm.onOpRelease(0);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.op_ends);

    // Resize window 1 from top-left edge: dragging (-40, -20) grows w/h and shifts x/y while anchoring bottom-right
    const pre_x = wm.getWindowConst(1).?.x;
    const pre_y = wm.getWindowConst(1).?.y;
    const pre_w = wm.getWindowConst(1).?.w;
    const pre_h = wm.getWindowConst(1).?.h;
    wm.onPointerResizeStart(0, 1, edge_top | edge_left);
    wm.onPointerMoveStart(0, 1); // must NOT clobber active resize
    wm.onOpDelta(0, -40, -20);
    try std.testing.expectEqual(pre_x - 40, wm.getWindowConst(1).?.x);
    try std.testing.expectEqual(pre_y - 20, wm.getWindowConst(1).?.y);
    try std.testing.expectEqual(pre_w + 40, wm.getWindowConst(1).?.w);
    try std.testing.expectEqual(pre_h + 20, wm.getWindowConst(1).?.h);
    // Dragging top edge past workArea top clamps y at 0 while keeping bottom edge anchored
    wm.onOpDelta(0, -40, -500);
    try std.testing.expectEqual(@as(i32, 0), wm.getWindowConst(1).?.y);
    try std.testing.expectEqual(pre_y + pre_h, wm.getWindowConst(1).?.h);
    // Clamping at min size keeps right/bottom edge anchored
    wm.onOpDelta(0, 2000, 2000);
    try std.testing.expectEqual(min_win_w, wm.getWindowConst(1).?.w);
    try std.testing.expectEqual(min_win_h, wm.getWindowConst(1).?.h);
    try std.testing.expectEqual(pre_x + pre_w - min_win_w, wm.getWindowConst(1).?.x);
    try std.testing.expectEqual(pre_y + pre_h - min_win_h, wm.getWindowConst(1).?.y);
    wm.onOpRelease(0);
    try std.testing.expectEqual(@as(?WinId, 1), wm.pending_resize_end);

    // Close window 1 -> focus falls back to window 0 and proxy is destroyed in manage
    wm.onCloseFocused();
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(?WinId, 1), sink.closed_win);
    wm.onWindowClosed(1);
    try std.testing.expectEqual(@as(?WinId, 0), wm.focused_win);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.destroyed_wins);
}

test "WmState SSD titlebar geometry, maximize/restore, and Aero Snap left/right/top" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1920, 1080); // workArea: 1920 x 1040
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 2); // PREFERS_SSD -> 30px top titlebar
    try std.testing.expectEqual(DecoMode.ssd, wm.getWindowConst(0).?.deco_mode);

    const orig_w = wm.getWindowConst(0).?.w;
    const orig_h = wm.getWindowConst(0).?.h;

    // In-place click near top edge must NOT trigger Aero Snap
    wm.onPointerMoveStart(0, 0);
    wm.onPointerPosition(0, 400, 4);
    wm.onOpRelease(0);
    try std.testing.expectEqual(SnapState.none, wm.getWindowConst(0).?.snap_state);

    // Drag to left edge -> preview activates while dragging, then commits left_half on release
    wm.onPointerMoveStart(0, 0);
    wm.onOpDelta(0, -100, 0);
    wm.onPointerPosition(0, 4, 300);
    try std.testing.expectEqual(SnapState.left_half, wm.snap_preview);
    try std.testing.expect(wm.snapPreviewRect() != null);
    wm.onOpRelease(0);
    try std.testing.expectEqual(SnapState.none, wm.snap_preview);
    try std.testing.expectEqual(SnapState.left_half, wm.getWindowConst(0).?.snap_state);
    try std.testing.expectEqual(@as(i32, ssd_border_w), wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(@as(i32, default_titlebar_h), wm.getWindowConst(0).?.y);
    try std.testing.expectEqual(@as(i32, 960 - ssd_border_w * 2), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 1040 - default_titlebar_h - ssd_border_w), wm.getWindowConst(0).?.h);

    // Pulling snapped window away restores original floating width/height
    wm.onPointerMoveStart(0, 0);
    wm.onPointerPosition(0, 500, 300);
    wm.onOpDelta(0, 40, 20);
    try std.testing.expectEqual(SnapState.none, wm.getWindowConst(0).?.snap_state);
    try std.testing.expectEqual(orig_w, wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(orig_h, wm.getWindowConst(0).?.h);

    // Releasing at top edge -> snap maximized
    wm.onPointerPosition(0, 600, 4);
    wm.onOpRelease(0);
    try std.testing.expectEqual(SnapState.maximized, wm.getWindowConst(0).?.snap_state);
    try std.testing.expectEqual(@as(i32, 1920 - ssd_border_w * 2), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 1040 - default_titlebar_h - ssd_border_w), wm.getWindowConst(0).?.h);
    wm.applyManage(&sink);
    try std.testing.expect(wm.getWindowConst(0).?.max_informed);
    try std.testing.expect(wm.getWindowConst(0).?.tiled_edges_sent != 0);

    // Resizing a maximized window clears snap_state
    wm.onPointerResizeStart(0, 0, edge_bottom | edge_right);
    try std.testing.expectEqual(SnapState.none, wm.getWindowConst(0).?.snap_state);
    wm.onOpRelease(0);

    // Toggle maximize -> maximizes again, then toggle restores floating rect
    wm.onToggleMaximize(0);
    try std.testing.expectEqual(SnapState.maximized, wm.getWindowConst(0).?.snap_state);
    wm.onToggleMaximize(0);
    try std.testing.expectEqual(SnapState.none, wm.getWindowConst(0).?.snap_state);

    // Linked split-divider resize: left_half (win 0) + right_half (win 1) move together along center seam
    wm.onWindowCreated(1);
    wm.onWindowDecorationHint(1, 2); // SSD
    wm.onSnapWindow(0, .left_half);
    wm.onSnapWindow(1, .right_half);
    const l0_w = wm.getWindowConst(0).?.w;
    const r0_x = wm.getWindowConst(1).?.x;
    const r0_w = wm.getWindowConst(1).?.w;

    wm.onPointerResizeStart(0, 0, edge_right);
    wm.onOpDelta(0, 120, 0);
    try std.testing.expectEqual(SnapState.left_half, wm.getWindowConst(0).?.snap_state);
    try std.testing.expectEqual(SnapState.right_half, wm.getWindowConst(1).?.snap_state);
    try std.testing.expectEqual(l0_w + 120, wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(r0_x + 120, wm.getWindowConst(1).?.x);
    try std.testing.expectEqual(r0_w - 120, wm.getWindowConst(1).?.w);
    wm.onOpRelease(0);

    // Solo left_half resized wider -> snapping a new window to right_half fills the remaining space
    wm.onSnapWindow(1, .none);
    wm.onPointerResizeStart(0, 0, edge_right);
    wm.onOpDelta(0, 80, 0);
    wm.onOpRelease(0);
    try std.testing.expectEqual(SnapState.left_half, wm.getWindowConst(0).?.snap_state);
    const left_outer_right = wm.getWindowConst(0).?.x + wm.getWindowConst(0).?.w + ssd_border_w;
    wm.onSnapWindow(1, .right_half);
    try std.testing.expectEqual(left_outer_right + ssd_border_w, wm.getWindowConst(1).?.x);
    try std.testing.expectEqual((1920 - left_outer_right) - ssd_border_w * 2, wm.getWindowConst(1).?.w);
}

test "WmState clamps dragged floating windows above taskbar and inside horizontal bounds" {
    var wm: WmState = .{};
    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720); // workArea: 1280 x 680
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 2); // SSD (30px titlebar)
    wm.onWindowCreated(1); // CSD (0px server titlebar)

    // Drag SSD window far down & right -> titlebar remains fully above taskbar (y == 680) and 64px stays visible on right
    wm.onPointerMoveStart(0, 0);
    wm.onOpDelta(0, 5000, 5000);
    wm.onOpRelease(0);
    try std.testing.expectEqual(@as(i32, 1280 - 64), wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(@as(i32, 680), wm.getWindowConst(0).?.y);

    // Drag CSD window far down & left -> top 32px remains above taskbar (y == 648) and 64px stays visible on left
    wm.onPointerMoveStart(0, 1);
    wm.onOpDelta(0, -5000, 5000);
    wm.onOpRelease(0);
    const w1 = wm.getWindowConst(1).?;
    try std.testing.expectEqual(@as(i32, -w1.w + 64), w1.x);
    try std.testing.expectEqual(@as(i32, 680 - 32), w1.y);
}

test "WmState relayouts snapped windows and clamps floating windows on taskbar height change" {
    var wm: WmState = .{};
    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720); // default taskbar_h = 40 -> workArea h = 680
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 1); // CSD
    wm.onWindowCreated(1);
    wm.onWindowDecorationHint(1, 2); // SSD (titlebar 30, border 1)
    wm.onWindowCreated(2);
    wm.onWindowDecorationHint(2, 1); // CSD floating

    wm.onSnapWindow(0, .maximized);
    wm.onSnapWindow(1, .left_half);
    wm.onPointerMoveStart(0, 2);
    wm.onOpDelta(0, 0, 5000);
    wm.onOpRelease(0);
    try std.testing.expectEqual(@as(i32, 680), wm.getWindowConst(0).?.h);
    try std.testing.expectEqual(@as(i32, 680 - default_titlebar_h - ssd_border_w), wm.getWindowConst(1).?.h);
    try std.testing.expectEqual(@as(i32, 680 - 32), wm.getWindowConst(2).?.y);

    // Clear dims_dirty as if already managed, then increase taskbar_h to 52 (workArea h = 668)
    wm.getWindow(0).?.dims_dirty = false;
    wm.getWindow(1).?.dims_dirty = false;
    wm.onTaskbarHeightChanged(52);

    try std.testing.expectEqual(@as(i32, 668), wm.getWindowConst(0).?.h);
    try std.testing.expect(wm.getWindowConst(0).?.dims_dirty);
    try std.testing.expectEqual(@as(i32, 668 - default_titlebar_h - ssd_border_w), wm.getWindowConst(1).?.h);
    try std.testing.expect(wm.getWindowConst(1).?.dims_dirty);
    try std.testing.expectEqual(@as(i32, 668 - 32), wm.getWindowConst(2).?.y);

    // Output width widens 1280 -> 1920: left_half scales proportionally from 640px outer to 960px outer
    wm.onOutputDimensions(0, 1920, 1080);
    try std.testing.expectEqual(@as(i32, 960 - ssd_border_w * 2), wm.getWindowConst(1).?.w);
}

test "WmState multi-output cross-monitor drag, per-output snap, and unplug recovery" {
    var wm: WmState = .{};
    wm.onOutputCreated(0);
    wm.onOutputPosition(0, 0, 0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onOutputCreated(1);
    wm.onOutputPosition(1, 1280, 0);
    wm.onOutputDimensions(1, 1920, 1080);
    wm.onSeatCreated(0);

    // Bounds span both monitors: 3200x1080
    const bounds = wm.allOutputsBounds();
    try std.testing.expectEqual(@as(i32, 0), bounds.x);
    try std.testing.expectEqual(@as(i32, 3200), bounds.w);
    try std.testing.expectEqual(@as(i32, 1080), bounds.h);

    // Create a CSD window on output 0, then drag it across to output 1
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 1);
    wm.onPointerPosition(0, 200, 200);
    wm.onPointerMoveStart(0, 0);
    wm.onPointerPosition(0, 1600, 200);
    wm.onOpDelta(0, 1400, 0);
    wm.onOpRelease(0);

    const w0 = wm.getWindowConst(0).?;
    try std.testing.expectEqual(@as(OutId, 1), wm.outputForWindow(w0));
    try std.testing.expect(w0.x >= 1280);

    // Super+Left snaps to left half of output 1 (x=1280, w=960, h=1040)
    wm.onSnapWindow(0, .left_half);
    try std.testing.expectEqual(@as(i32, 1280), wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(@as(i32, 960), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 1040), wm.getWindowConst(0).?.h);

    // Start Menu & Switcher follow active output (pointer at x=1600 -> output 1)
    const sm = wm.startMenuRect(340, 420);
    try std.testing.expectEqual(@as(i32, 1288), sm.x);

    // Unplug output 1 (1920px wide, half=960) -> window migrates back to output 0 (1280px wide, half=640)
    wm.onOutputRemoved(1);
    try std.testing.expectEqual(@as(OutId, 0), wm.outputForWindow(wm.getWindowConst(0).?));
    try std.testing.expectEqual(@as(i32, 0), wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(@as(i32, 640), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 680), wm.getWindowConst(0).?.h);

    // Vertically stacked monitors: drag downward from top output (y=0..720) to bottom output (y=720..1440)
    wm.onOutputCreated(2);
    wm.onOutputPosition(2, 0, 720);
    wm.onOutputDimensions(2, 1280, 720);
    wm.onSnapWindow(0, .none);
    wm.onPointerPosition(0, 300, 200);
    wm.onPointerMoveStart(0, 0);
    wm.onPointerPosition(0, 300, 950);
    wm.onOpDelta(0, 0, 800);
    wm.onOpRelease(0);
    try std.testing.expectEqual(@as(OutId, 2), wm.outputForWindow(wm.getWindowConst(0).?));
    try std.testing.expect(wm.getWindowConst(0).?.y >= 720);
}

test "WmState animates maximize grow immediately, restore shrink with deferred dimensions, and minimize/restore" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 1); // CSD
    wm.setAnimTime(10.0);
    wm.applyManage(&sink);
    const base_props = sink.propose_count;

    // 1. Maximize (grow): proposes target dimensions immediately, animates position + clip_box
    wm.onToggleMaximize(0);
    try std.testing.expect(wm.hasActiveWindowAnim());
    wm.applyManage(&sink);
    try std.testing.expectEqual(base_props + 1, sink.propose_count);
    try std.testing.expectEqual(@as(i32, 1280), sink.last_proposed_w);
    try std.testing.expectEqual(@as(i32, 680), sink.last_proposed_h);

    // Mid-flight at 50%: position and clip_box are between start and maximized
    try std.testing.expect(wm.tickWindowAnims(10.09));
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expect(sink.last_clip.w > 800 and sink.last_clip.w < 1284);

    // Complete maximize animation: next render clears clip_box (0,0,0,0)
    try std.testing.expect(wm.tickWindowAnims(10.25));
    try std.testing.expect(!wm.hasActiveWindowAnim());
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.w);
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.h);

    // 2. Restore from maximized (pure shrink): defers proposeDimensions until animation finishes
    const props_before_restore = sink.propose_count;
    wm.setAnimTime(11.0);
    wm.onToggleMaximize(0);
    try std.testing.expect(wm.hasActiveWindowAnim());
    wm.applyManage(&sink);
    try std.testing.expectEqual(props_before_restore, sink.propose_count);

    try std.testing.expect(wm.tickWindowAnims(11.09));
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expect(sink.last_clip.w < 1280 and sink.last_clip.w >= 800);

    try std.testing.expect(wm.tickWindowAnims(11.25));
    try std.testing.expect(!wm.hasActiveWindowAnim());
    wm.applyManage(&sink);
    try std.testing.expectEqual(props_before_restore + 1, sink.propose_count);
    try std.testing.expectEqual(@as(i32, default_win_w), sink.last_proposed_w);
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.w);

    // 3. Minimize: logically minimized immediately, defers hideWindow until slide-out ends
    const hidden_before = sink.hidden_count;
    wm.setAnimTime(12.0);
    wm.onMinimizeRequested(0);
    try std.testing.expect(wm.getWindowConst(0).?.minimized);
    try std.testing.expect(wm.getWindowConst(0).?.isVisibleForRender());
    wm.applyManage(&sink);
    try std.testing.expectEqual(hidden_before, sink.hidden_count);

    try std.testing.expect(wm.tickWindowAnims(12.08));
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expect(sink.last_win_y > wm.getWindowConst(0).?.y);

    try std.testing.expect(wm.tickWindowAnims(12.25));
    try std.testing.expect(!wm.getWindowConst(0).?.isVisibleForRender());
    wm.applyManage(&sink);
    try std.testing.expectEqual(hidden_before + 1, sink.hidden_count);

    // 4. Restore from taskbar: shows immediately and animates upward into place
    const shown_before = sink.shown_count;
    wm.setAnimTime(13.0);
    wm.onTaskbarToggleWindow(0);
    try std.testing.expect(!wm.getWindowConst(0).?.minimized);
    try std.testing.expect(wm.hasActiveWindowAnim());
    wm.applyManage(&sink);
    try std.testing.expectEqual(shown_before + 1, sink.shown_count);
    try std.testing.expect(wm.tickWindowAnims(13.25));
    try std.testing.expect(!wm.hasActiveWindowAnim());
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.w);
}

test "WmState left/right half snap swap animates pure slide without clipping or re-proposing" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 1); // CSD
    wm.onSnapWindow(0, .left_half);
    wm.applyManage(&sink);

    const props_before = sink.propose_count;
    wm.setAnimTime(20.0);
    wm.onSnapWindow(0, .right_half);
    try std.testing.expect(wm.hasActiveWindowAnim());
    wm.applyManage(&sink);
    try std.testing.expectEqual(props_before, sink.propose_count);

    try std.testing.expect(wm.tickWindowAnims(20.08));
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expect(sink.last_win_x > 0 and sink.last_win_x < 640);
    try std.testing.expectEqual(@as(u32, 0), sink.clip_calls);
}

test "WmState holds target clip_box after unmaximize shrink until client commits shrunk dimensions" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 1); // CSD
    wm.onWindowDimensions(0, 800, 600);
    wm.setAnimTime(30.0);
    wm.applyManage(&sink);

    // Maximize and simulate client committing maximized buffer
    wm.onToggleMaximize(0);
    wm.applyManage(&sink);
    wm.onWindowDimensions(0, 1280, 680);
    _ = wm.tickWindowAnims(30.25);
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});

    // Restore from maximized (pure shrink)
    wm.setAnimTime(31.0);
    wm.onToggleMaximize(0);
    // Late old-size report mid-animation must not overwrite target restore size
    wm.onWindowDimensions(0, 1280, 680);
    try std.testing.expectEqual(@as(i32, 800), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 600), wm.getWindowConst(0).?.h);

    // Animation finishes: proposeDimensions(800, 600) is sent, clip_box stays held at target size
    _ = wm.tickWindowAnims(31.25);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(i32, 800), sink.last_proposed_w);
    try std.testing.expectEqual(@as(i32, 600), sink.last_proposed_h);
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expect(sink.last_clip.w >= 800 and sink.last_clip.w <= 804);
    try std.testing.expect(sink.last_clip.h >= 600 and sink.last_clip.h <= 604);

    // Once client commits shrunk dimensions (even slightly larger than requested, e.g. cell-grid terminal),
    // next render immediately clears clip_box without waiting for timeout.
    try std.testing.expect(wm.nextClipHoldTimeoutMs(31.25) != null);
    wm.onWindowDimensions(0, 804, 602);
    try std.testing.expectEqual(@as(?i32, null), wm.nextClipHoldTimeoutMs(31.26));
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.w);
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.h);

    // Timeout fallback when a misbehaving client never shrinks
    wm.setAnimTime(32.0);
    wm.onToggleMaximize(0);
    wm.applyManage(&sink);
    wm.onWindowDimensions(0, 1280, 680);
    _ = wm.tickWindowAnims(32.25);

    wm.setAnimTime(33.0);
    wm.onToggleMaximize(0);
    _ = wm.tickWindowAnims(33.25);
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expect(sink.last_clip.w >= 800);

    try std.testing.expect(wm.tickWindowAnims(33.55));
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.w);
    try std.testing.expectEqual(@as(i32, 0), sink.last_clip.h);
}

test "WmState anchors opposite edge during top/left resize against async client dimensions" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 1); // CSD
    wm.onWindowDimensions(0, 500, 400);
    wm.applyManage(&sink);

    const w0 = wm.getWindowConst(0).?;
    const orig_right = w0.x + w0.actual_w;
    const orig_bottom = w0.y + w0.actual_h;

    // 1. Top-edge resize upward by 40px: before client commits new height, y stays anchored so bottom never moves
    wm.onPointerResizeStart(0, 0, edge_top);
    wm.onOpDelta(0, 0, -40);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(i32, 440), sink.last_proposed_h);
    try std.testing.expectEqual(orig_bottom, wm.getWindowConst(0).?.y + wm.getWindowConst(0).?.actual_h);

    // Client commits grid-snapped 432px height -> y updates atomically so bottom remains exact
    wm.onWindowDimensions(0, 500, 432);
    try std.testing.expectEqual(orig_bottom - 432, wm.getWindowConst(0).?.y);
    try std.testing.expectEqual(orig_bottom, wm.getWindowConst(0).?.y + wm.getWindowConst(0).?.actual_h);
    wm.onOpRelease(0);

    // 2. Left-edge resize leftward by 30px: right edge stays anchored across async/grid-snapped commit
    wm.onPointerResizeStart(0, 0, edge_left);
    wm.onOpDelta(0, -30, 0);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(i32, 530), sink.last_proposed_w);
    try std.testing.expectEqual(orig_right, wm.getWindowConst(0).?.x + wm.getWindowConst(0).?.actual_w);

    wm.onWindowDimensions(0, 524, 432);
    try std.testing.expectEqual(orig_right - 524, wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(orig_right, wm.getWindowConst(0).?.x + wm.getWindowConst(0).?.actual_w);
    wm.onOpRelease(0);
}

test "WmState fullscreen covers full output, hides SSD chrome, migrates on unplug, and restores prior geometry" {
    var wm: WmState = .{};
    var sink: MockSink = .{};

    wm.onOutputCreated(0);
    wm.onOutputPosition(0, 0, 0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onOutputCreated(1);
    wm.onOutputPosition(1, 1280, 0);
    wm.onOutputDimensions(1, 1920, 1080);
    wm.onSeatCreated(0);
    wm.onWindowCreated(0);
    wm.onWindowDecorationHint(0, 2); // SSD
    wm.onWindowDimensions(0, 640, 480);
    wm.applyManage(&sink);

    const orig_x = wm.getWindowConst(0).?.x;
    const orig_y = wm.getWindowConst(0).?.y;

    // Request fullscreen on output 1: fills full 1920x1080 (including taskbar area) and drops top decoration height
    wm.onFullscreenRequested(0, 1);
    try std.testing.expect(wm.getWindowConst(0).?.fullscreen);
    try std.testing.expectEqual(@as(i32, 0), wm.getWindowConst(0).?.topDecorationHeight());
    try std.testing.expectEqual(@as(i32, 1280), wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(@as(i32, 0), wm.getWindowConst(0).?.y);
    try std.testing.expectEqual(@as(i32, 1920), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 1080), wm.getWindowConst(0).?.h);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.fs_enter_count);
    try std.testing.expectEqual(@as(?OutId, 1), sink.last_fs_out);

    // Unplug output 1 while fullscreen: migrates fullscreen to output 0 (1280x720) and re-issues fullscreen
    wm.onOutputRemoved(1);
    try std.testing.expect(wm.getWindowConst(0).?.fullscreen);
    try std.testing.expectEqual(@as(i32, 0), wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(@as(i32, 1280), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 720), wm.getWindowConst(0).?.h);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 2), sink.fs_enter_count);
    try std.testing.expectEqual(@as(?OutId, 0), sink.last_fs_out);

    // Exit fullscreen: restores prior floating geometry and SSD decoration height
    wm.onToggleFullscreen(0);
    try std.testing.expect(!wm.getWindowConst(0).?.fullscreen);
    try std.testing.expectEqual(default_titlebar_h, wm.getWindowConst(0).?.topDecorationHeight());
    try std.testing.expectEqual(orig_x, wm.getWindowConst(0).?.x);
    try std.testing.expectEqual(orig_y, wm.getWindowConst(0).?.y);
    try std.testing.expectEqual(@as(i32, 640), wm.getWindowConst(0).?.w);
    try std.testing.expectEqual(@as(i32, 480), wm.getWindowConst(0).?.h);
    wm.applyManage(&sink);
    try std.testing.expectEqual(@as(u32, 1), sink.fs_exit_count);

    // Fullscreen Z-order: focusing a newer window on the same output places it above the fullscreen window
    wm.onFullscreenRequested(0, 0);
    wm.onWindowCreated(1);
    wm.onWindowDecorationHint(1, 1); // CSD
    wm.applyRender(&sink, .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }, null, false, null, null, null, null, &.{});
    try std.testing.expectEqual(@as(?WinId, 1), sink.last_top_win);

    // Entering fullscreen cancels an active move op on that window
    wm.onPointerMoveStart(0, 1);
    try std.testing.expect(wm.op != .none);
    wm.onFullscreenRequested(1, 0);
    try std.testing.expect(wm.op == .none);
}
