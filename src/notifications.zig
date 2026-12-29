const std = @import("std");
const ziui = @import("ziui");
const ui = ziui.ui;
const ui_tree = ziui.ui_tree;
const style = ziui.style;
const wm_state = @import("wm_state.zig");

pub const max_visible: usize = 4;
pub const max_history: usize = 16;
pub const card_w: i32 = 320;
pub const card_h_compact: i32 = 54;
pub const card_h_body: i32 = 74;
pub const card_gap: i32 = 8;
pub const edge_margin: i32 = 12;

pub const osd_w: i32 = 240;
pub const osd_h: i32 = 60;
pub const osd_bottom_gap: i32 = 24;

pub const default_expire_ms: i64 = 5000;
pub const critical_expire_ms: i64 = 10000;
pub const osd_expire_ms: i64 = 1800;

/// Desktop notification closed reasons per org.freedesktop.Notifications spec.
pub const close_reason_expired: u32 = 1;
pub const close_reason_dismissed: u32 = 2;
pub const close_reason_closed_by_call: u32 = 3;

pub const OsdKind = enum {
    volume,
    muted,
    brightness,
};

pub const OsdState = struct {
    active: bool = false,
    kind: OsdKind = .volume,
    percent: i32 = 0,
    expire_at_ms: i64 = 0,
};

pub const NotifItem = struct {
    id: u32 = 0,
    urgency: u8 = 1,
    expire_at_ms: i64 = 0,
    app_buf: [64]u8 = undefined,
    app_len: u8 = 0,
    summary_buf: [96]u8 = undefined,
    summary_len: u8 = 0,
    body_buf: [192]u8 = undefined,
    body_len: u8 = 0,
    time_buf: [8]u8 = undefined,
    time_len: u8 = 0,

    pub fn appSlice(self: *const NotifItem) []const u8 {
        return self.app_buf[0..self.app_len];
    }

    pub fn summarySlice(self: *const NotifItem) []const u8 {
        return self.summary_buf[0..self.summary_len];
    }

    pub fn bodySlice(self: *const NotifItem) []const u8 {
        return self.body_buf[0..self.body_len];
    }

    pub fn timeSlice(self: *const NotifItem) []const u8 {
        return self.time_buf[0..self.time_len];
    }

    pub fn cardHeight(self: *const NotifItem) i32 {
        return if (self.body_len > 0) card_h_body else card_h_compact;
    }
};

pub const TickResult = struct {
    closed_count: usize = 0,
    notif_changed: bool = false,
    osd_changed: bool = false,
};

pub const NotifCenter = struct {
    items: [max_visible]NotifItem = @splat(.{}),
    count: usize = 0,
    history: [max_history]NotifItem = @splat(.{}),
    history_count: usize = 0,
    osd: OsdState = .{},

    fn copyUtf8(dst: []u8, src: []const u8) u8 {
        const n = ui_tree.clampToUtf8Boundary(src, dst.len);
        @memcpy(dst[0..n], src[0..n]);
        return @intCast(n);
    }

    fn computeExpireAt(now_ms: i64, urgency: u8, expire_ms: i32) i64 {
        if (expire_ms == 0) return 0; // Spec: 0 means never auto-expire
        const dur: i64 = if (expire_ms > 0)
            @min(@as(i64, expire_ms), 60_000)
        else if (urgency >= 2)
            critical_expire_ms
        else
            default_expire_ms;
        return now_ms + dur;
    }

    /// Inserts or updates (by `id`) a notification. Returns an evicted active notification ID if full.
    pub fn pushNotification(
        self: *NotifCenter,
        now_ms: i64,
        id: u32,
        urgency: u8,
        expire_ms: i32,
        app: []const u8,
        summary: []const u8,
        body: []const u8,
    ) ?u32 {
        return self.pushNotificationWithTime(now_ms, id, urgency, expire_ms, app, summary, body, "");
    }

    /// Inserts or updates (by `id`) a notification with a formatted receipt timestamp (`HH:MM`).
    /// Also records/updates the entry in `history` so it remains viewable after the toast expires.
    pub fn pushNotificationWithTime(
        self: *NotifCenter,
        now_ms: i64,
        id: u32,
        urgency: u8,
        expire_ms: i32,
        app: []const u8,
        summary: []const u8,
        body: []const u8,
        time_text: []const u8,
    ) ?u32 {
        if (id == 0) return null;

        var item: NotifItem = .{
            .id = id,
            .urgency = @min(urgency, 2),
            .expire_at_ms = computeExpireAt(now_ms, urgency, expire_ms),
        };
        item.app_len = copyUtf8(&item.app_buf, app);
        item.summary_len = copyUtf8(&item.summary_buf, if (summary.len > 0) summary else app);
        item.body_len = copyUtf8(&item.body_buf, body);
        item.time_len = copyUtf8(&item.time_buf, time_text);

        // Record or refresh in history (newest at the end)
        var hist_existing: ?usize = null;
        for (0..self.history_count) |i| {
            if (self.history[i].id == id) {
                hist_existing = i;
                break;
            }
        }
        if (hist_existing) |hi| {
            var j = hi + 1;
            while (j < self.history_count) : (j += 1) {
                self.history[j - 1] = self.history[j];
            }
            self.history[self.history_count - 1] = item;
        } else {
            if (self.history_count >= max_history) {
                for (1..self.history_count) |i| {
                    self.history[i - 1] = self.history[i];
                }
                self.history_count -= 1;
            }
            self.history[self.history_count] = item;
            self.history_count += 1;
        }

        // Replace existing active notification with same ID in-place
        for (0..self.count) |i| {
            if (self.items[i].id == id) {
                self.items[i] = item;
                return null;
            }
        }

        // Evict oldest active notification when at capacity
        var evicted: ?u32 = null;
        if (self.count >= max_visible) {
            evicted = self.items[0].id;
            for (1..self.count) |i| {
                self.items[i - 1] = self.items[i];
            }
            self.count -= 1;
        }
        self.items[self.count] = item;
        self.count += 1;
        return evicted;
    }

    /// Removes a single notification from history by index. If it is still displayed as an active
    /// toast, also dismisses the toast and returns its ID so the caller can emit D-Bus Closed.
    pub fn removeHistoryAt(self: *NotifCenter, index: usize) ?u32 {
        if (index >= self.history_count) return null;
        const removed_id = self.history[index].id;
        var j = index + 1;
        while (j < self.history_count) : (j += 1) {
            self.history[j - 1] = self.history[j];
        }
        self.history_count -= 1;
        if (self.closeNotification(removed_id)) {
            return removed_id;
        }
        return null;
    }

    /// Clears all notification history and any active toasts. Writes dismissed active toast IDs
    /// into `closed_active_out` and returns the count written.
    pub fn clearHistory(self: *NotifCenter, closed_active_out: []u32) usize {
        var n: usize = 0;
        for (0..self.count) |i| {
            if (n < closed_active_out.len) {
                closed_active_out[n] = self.items[i].id;
                n += 1;
            }
        }
        self.count = 0;
        self.history_count = 0;
        return n;
    }

    pub fn closeNotification(self: *NotifCenter, id: u32) bool {
        if (id == 0) return false;
        for (0..self.count) |i| {
            if (self.items[i].id == id) {
                var j = i + 1;
                while (j < self.count) : (j += 1) {
                    self.items[j - 1] = self.items[j];
                }
                self.count -= 1;
                return true;
            }
        }
        return false;
    }

    pub fn showOsd(self: *NotifCenter, now_ms: i64, kind: OsdKind, percent: i32) void {
        self.osd = .{
            .active = true,
            .kind = kind,
            .percent = std.math.clamp(percent, 0, 100),
            .expire_at_ms = now_ms + osd_expire_ms,
        };
    }

    pub fn tickExpired(self: *NotifCenter, now_ms: i64, closed_out: []u32) TickResult {
        var res: TickResult = .{};

        var write_idx: usize = 0;
        for (0..self.count) |i| {
            const it = self.items[i];
            if (it.expire_at_ms > 0 and now_ms >= it.expire_at_ms) {
                if (res.closed_count < closed_out.len) {
                    closed_out[res.closed_count] = it.id;
                    res.closed_count += 1;
                }
                res.notif_changed = true;
            } else {
                if (write_idx != i) self.items[write_idx] = it;
                write_idx += 1;
            }
        }
        self.count = write_idx;

        if (self.osd.active and now_ms >= self.osd.expire_at_ms) {
            self.osd.active = false;
            res.osd_changed = true;
        }
        return res;
    }

    /// Returns milliseconds until the earliest notification or OSD expires, or null if idle.
    pub fn nextTimeoutMs(self: *const NotifCenter, now_ms: i64) ?i32 {
        var best: ?i64 = null;
        for (0..self.count) |i| {
            const exp = self.items[i].expire_at_ms;
            if (exp > 0) {
                const rem = @max(@as(i64, 1), exp - now_ms);
                best = if (best) |b| @min(b, rem) else rem;
            }
        }
        if (self.osd.active) {
            const rem = @max(@as(i64, 1), self.osd.expire_at_ms - now_ms);
            best = if (best) |b| @min(b, rem) else rem;
        }
        if (best) |b| return @intCast(@min(b, @as(i64, 60_000)));
        return null;
    }

    pub fn notifRect(self: *const NotifCenter, out: wm_state.RectI) ?wm_state.RectI {
        if (self.count == 0 or out.w <= 0 or out.h <= 0) return null;
        var total_h: i32 = 0;
        for (0..self.count) |i| {
            if (i > 0) total_h += card_gap;
            total_h += self.items[i].cardHeight();
        }
        const w = @min(card_w, @max(180, out.w - edge_margin * 2));
        return .{
            .x = out.x + @max(edge_margin, out.w - w - edge_margin),
            .y = out.y + edge_margin,
            .w = w,
            .h = total_h,
        };
    }

    pub fn osdRect(self: *const NotifCenter, out: wm_state.RectI, taskbar_h: i32) ?wm_state.RectI {
        if (!self.osd.active or out.w <= 0 or out.h <= 0) return null;
        const w = @min(osd_w, @max(160, out.w - edge_margin * 2));
        return .{
            .x = out.x + @divTrunc(@max(0, out.w - w), 2),
            .y = out.y + @max(edge_margin, out.h - taskbar_h - osd_h - osd_bottom_gap),
            .w = w,
            .h = osd_h,
        };
    }
};

fn closeIconButton(ctx: *ui.SurfaceContext, label_with_salt: []const u8) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .button,
        .size_x = .{ .pixels = 20.0 },
        .size_y = .{ .pixels = 20.0 },
        .text_style = .caption,
        .borderless = true,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .caption, ctx, ui.UiContext.measureStyleText);
    return ctx.interactWithNode(idx, null).clicked;
}

/// Renders stacked notification cards (newest at top). Returns the notification ID if dismissed by click.
pub fn renderNotifications(ctx: *ui.SurfaceContext, center: *const NotifCenter) ?u32 {
    var dismissed_id: ?u32 = null;

    ctx.beginColumn("notif_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .gap = @floatFromInt(card_gap),
    });

    var idx = center.count;
    while (idx > 0) {
        idx -= 1;
        const it = &center.items[idx];
        var key_buf: [32]u8 = undefined;
        const card_key = style.formatLabel(&key_buf, "ncard_{d}", .{it.id}, "ncard");

        const card_node = ctx.tree.acquireNode(card_key, .{
            .kind = .container,
            .axis = .horizontal,
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = @floatFromInt(it.cardHeight()) },
            .padding = 8,
            .gap = 8,
            .draw_bg = true,
            .draw_border = true,
            .radius = 12.0,
        });
        ctx.tree.pushParent(card_node);

        // Left urgency indicator strip
        var bar_buf: [32]u8 = undefined;
        const bar_key = style.formatLabel(&bar_buf, "nbar_{d}", .{it.id}, "nbar");
        const bar_tone: ui_tree.Tone = switch (it.urgency) {
            2 => .danger,
            0 => .neutral,
            else => .accent,
        };
        const bar_idx = ctx.tree.acquireNode(bar_key, .{
            .kind = .badge,
            .size_x = .{ .pixels = 3.0 },
            .size_y = .{ .grow = 1.0 },
            .tone = bar_tone,
        });
        ctx.tree.syncTextCache(bar_idx, "", .caption, ctx, ui.UiContext.measureStyleText);

        // Main text column
        var col_buf: [32]u8 = undefined;
        const col_key = style.formatLabel(&col_buf, "ncol_{d}", .{it.id}, "ncol");
        ctx.beginColumn(col_key, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 2,
        });

        var hdr_buf: [32]u8 = undefined;
        const hdr_key = style.formatLabel(&hdr_buf, "nhdr_{d}", .{it.id}, "nhdr");
        ctx.beginRow(hdr_key, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 20.0 },
            .gap = 4,
        });

        var sum_buf: [32]u8 = undefined;
        const sum_key = style.formatLabel(&sum_buf, "nsum_{d}", .{it.id}, "nsum");
        ctx.labelEllipsis(sum_key, it.summarySlice(), .body, false);

        var x_buf: [32]u8 = undefined;
        const x_key = style.formatLabel(&x_buf, "x##ncls_{d}", .{it.id}, "x##ncls");
        if (closeIconButton(ctx, x_key)) {
            dismissed_id = it.id;
        }
        ctx.endContainer(); // hdr

        if (it.body_len > 0) {
            var body_buf: [32]u8 = undefined;
            const body_key = style.formatLabel(&body_buf, "nbody_{d}", .{it.id}, "nbody");
            ctx.labelEllipsis(body_key, it.bodySlice(), .caption, true);
        }

        if (it.app_len > 0) {
            var app_buf: [32]u8 = undefined;
            const app_key = style.formatLabel(&app_buf, "napp_{d}", .{it.id}, "napp");
            ctx.labelEllipsis(app_key, it.appSlice(), .caption, true);
        }

        ctx.endContainer(); // col
        ctx.endContainer(); // card

        // Clicking anywhere on the card also dismisses it
        if (dismissed_id == null and card_node != ui_tree.null_node) {
            if (ctx.interactWithNode(card_node, null).clicked) {
                dismissed_id = it.id;
            }
        }
    }

    ctx.endContainer(); // notif_root
    return dismissed_id;
}

/// Renders the transient volume / brightness OSD overlay.
pub fn renderOsd(ctx: *ui.SurfaceContext, osd: *const OsdState) void {
    ctx.beginColumn("osd_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 10,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    const title = switch (osd.kind) {
        .volume => "Volume##osd_hdr",
        .muted => "Muted##osd_hdr",
        .brightness => "Brightness##osd_hdr",
    };
    var val_buf: [16]u8 = undefined;
    const val_txt = if (osd.kind == .muted)
        "0%"
    else
        style.formatLabel(&val_buf, "{d}%", .{osd.percent}, "0%");

    ctx.metricRow(title, val_txt);

    const frac: f32 = if (osd.kind == .muted)
        0.0
    else
        @as(f32, @floatFromInt(std.math.clamp(osd.percent, 0, 100))) / 100.0;
    ctx.progressBar("osd_bar", frac);

    ctx.endContainer();
}

test "NotifCenter manages push, replace, eviction, expiry, and OSD timeouts" {
    var nc: NotifCenter = .{};
    try std.testing.expectEqual(@as(?i32, null), nc.nextTimeoutMs(1000));

    try std.testing.expectEqual(@as(?u32, null), nc.pushNotification(1000, 1, 1, -1, "App", "Hello", "World"));
    try std.testing.expectEqual(@as(usize, 1), nc.count);
    try std.testing.expectEqual(@as(?i32, 5000), nc.nextTimeoutMs(1000));

    // Replace existing ID in-place
    try std.testing.expectEqual(@as(?u32, null), nc.pushNotification(2000, 1, 2, 3000, "App", "Updated", ""));
    try std.testing.expectEqual(@as(usize, 1), nc.count);
    try std.testing.expectEqualStrings("Updated", nc.items[0].summarySlice());
    try std.testing.expectEqual(@as(i32, card_h_compact), nc.items[0].cardHeight());

    // Push up to capacity + 1 -> evicts oldest (id=1)
    _ = nc.pushNotification(2100, 2, 1, 4000, "A", "N2", "B2");
    _ = nc.pushNotification(2200, 3, 1, 4000, "A", "N3", "B3");
    _ = nc.pushNotification(2300, 4, 1, 4000, "A", "N4", "B4");
    const evicted = nc.pushNotification(2400, 5, 1, 4000, "A", "N5", "B5");
    try std.testing.expectEqual(@as(?u32, 1), evicted);
    try std.testing.expectEqual(@as(usize, max_visible), nc.count);

    // OSD overrides nextTimeoutMs with shorter 1800ms window
    nc.showOsd(2400, .volume, 75);
    try std.testing.expect(nc.osd.active);
    try std.testing.expectEqual(@as(?i32, osd_expire_ms), nc.nextTimeoutMs(2400));

    // Expire OSD at 4200ms
    var closed: [max_visible]u32 = undefined;
    const t1 = nc.tickExpired(4200, &closed);
    try std.testing.expect(t1.osd_changed);
    try std.testing.expect(!nc.osd.active);
    try std.testing.expectEqual(@as(usize, 0), t1.closed_count);

    // Expire all remaining notifications at 10000ms (history stays intact)
    const t2 = nc.tickExpired(10000, &closed);
    try std.testing.expect(t2.notif_changed);
    try std.testing.expectEqual(@as(usize, 4), t2.closed_count);
    try std.testing.expectEqual(@as(usize, 0), nc.count);
    try std.testing.expectEqual(@as(usize, 5), nc.history_count);

    // Push a fresh notification with timestamp, then remove single history item and clear all
    _ = nc.pushNotificationWithTime(11000, 6, 1, 5000, "Mail", "New Msg", "Hello", "23:05");
    try std.testing.expectEqual(@as(usize, 1), nc.count);
    try std.testing.expectEqual(@as(usize, 6), nc.history_count);
    try std.testing.expectEqualStrings("23:05", nc.history[5].timeSlice());

    // Removing an active item from history also dismisses its active toast
    try std.testing.expectEqual(@as(?u32, 6), nc.removeHistoryAt(5));
    try std.testing.expectEqual(@as(usize, 0), nc.count);
    try std.testing.expectEqual(@as(usize, 5), nc.history_count);

    // Clear all history + any active toasts
    _ = nc.pushNotificationWithTime(12000, 7, 1, 5000, "Sys", "Done", "", "23:06");
    const cleared_active = nc.clearHistory(&closed);
    try std.testing.expectEqual(@as(usize, 1), cleared_active);
    try std.testing.expectEqual(@as(u32, 7), closed[0]);
    try std.testing.expectEqual(@as(usize, 0), nc.count);
    try std.testing.expectEqual(@as(usize, 0), nc.history_count);
}

test "renderNotifications and renderOsd render cleanly in SurfaceContexts" {
    var shared: ui.SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var nctx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 64);
    defer nctx.deinitSurface();
    var octx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 32);
    defer octx.deinitSurface();

    var nc: NotifCenter = .{};
    _ = nc.pushNotification(1000, 7, 2, 5000, "notify-send", "Build Done", "All tests passed.");
    nc.showOsd(1000, .brightness, 60);

    const out_r: wm_state.RectI = .{ .x = 1920, .y = 100, .w = 1280, .h = 720 };
    const nr = nc.notifRect(out_r).?;
    try std.testing.expect(nr.x >= out_r.x);
    try std.testing.expectEqual(out_r.y + edge_margin, nr.y);
    nctx.beginFrame(nr.w, nr.h, @floatFromInt(nr.w), @floatFromInt(nr.h), 1.0 / 60.0);
    const dismissed = renderNotifications(&nctx, &nc);
    nctx.endFrame();
    try std.testing.expectEqual(@as(?u32, null), dismissed);
    try std.testing.expect(shared.renderer.vertexSlice().len > 0);

    const or_rect = nc.osdRect(out_r, 40).?;
    try std.testing.expect(or_rect.x >= out_r.x);
    octx.beginFrame(or_rect.w, or_rect.h, @floatFromInt(or_rect.w), @floatFromInt(or_rect.h), 1.0 / 60.0);
    renderOsd(&octx, &nc.osd);
    octx.endFrame();
    try std.testing.expect(shared.renderer.vertexSlice().len > 0);
}
