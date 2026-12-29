const std = @import("std");
const ziui = @import("ziui");
const sg = ziui.sokol.gfx;
const ui = ziui.ui;
const style = ziui.style;
const input = ziui.input;
const wm_state = @import("wm_state.zig");
const icon_atlas = @import("icon_atlas.zig");

pub const switcher_width: i32 = 420;
pub const switcher_max_height: i32 = 420;
pub const mod_bit_alt: u8 = 1 << 2;
pub const mod_bit_super: u8 = 1 << 3;

pub const WindowSwitcherAction = union(enum) {
    none,
    commit: wm_state.WinId,
    cancel,
};

pub const SwitcherIconSlot = struct {
    node_idx: u32 = ui.ui_tree.null_node,
    region: icon_atlas.IconRegion = .{},
};

pub const SwitcherIconSlots = struct {
    items: [wm_state.max_windows]SwitcherIconSlot = @splat(.{}),
    count: usize = 0,
    list_node_idx: u32 = ui.ui_tree.null_node,
};

pub const WindowSwitcherState = struct {
    win_ids: [wm_state.max_windows]wm_state.WinId = @splat(-1),
    count: usize = 0,
    selected_idx: usize = 0,
    hold_mod_mask: u8 = 0,
    seen_kb_enter: bool = false,

    /// Snapshots all live windows in MRU order (visible top-to-bottom first, then minimized).
    /// Returns `false` if there are no windows to switch.
    pub fn openFromWm(self: *WindowSwitcherState, wm: *const wm_state.WmState, hold_mod_mask: u8, reverse: bool) bool {
        self.* = .{
            .hold_mod_mask = hold_mod_mask,
        };

        // Pass 1: Non-minimized windows in reverse z_order (most recently focused first)
        var i: usize = wm.z_len;
        while (i > 0) {
            i -= 1;
            const wid = wm.z_order[i];
            const win = wm.getWindowConst(wid) orelse continue;
            if (!win.minimized and self.count < wm_state.max_windows) {
                self.win_ids[self.count] = wid;
                self.count += 1;
            }
        }
        // Pass 2: Minimized windows in reverse z_order (still reachable via Alt+Tab)
        i = wm.z_len;
        while (i > 0) {
            i -= 1;
            const wid = wm.z_order[i];
            const win = wm.getWindowConst(wid) orelse continue;
            if (win.minimized and self.count < wm_state.max_windows) {
                self.win_ids[self.count] = wid;
                self.count += 1;
            }
        }

        if (self.count == 0) return false;
        if (self.count == 1) {
            self.selected_idx = 0;
        } else if (reverse) {
            self.selected_idx = self.count - 1;
        } else {
            self.selected_idx = 1;
        }
        return true;
    }

    pub fn step(self: *WindowSwitcherState, reverse: bool) void {
        if (self.count <= 1) return;
        if (reverse) {
            self.selected_idx = if (self.selected_idx == 0) self.count - 1 else self.selected_idx - 1;
        } else {
            self.selected_idx = (self.selected_idx + 1) % self.count;
        }
    }

    pub fn removeWindow(self: *WindowSwitcherState, id: wm_state.WinId) void {
        var out: usize = 0;
        for (0..self.count) |i| {
            if (self.win_ids[i] != id) {
                self.win_ids[out] = self.win_ids[i];
                out += 1;
            } else if (i < self.selected_idx and self.selected_idx > 0) {
                self.selected_idx -= 1;
            }
        }
        self.count = out;
        if (self.count == 0) {
            self.selected_idx = 0;
        } else if (self.selected_idx >= self.count) {
            self.selected_idx = self.count - 1;
        }
    }

    pub fn selectedWindow(self: *const WindowSwitcherState) ?wm_state.WinId {
        if (self.count == 0 or self.selected_idx >= self.count) return null;
        return self.win_ids[self.selected_idx];
    }

    pub fn panelHeight(self: *const WindowSwitcherState) i32 {
        const rows: i32 = @intCast(@max(@as(usize, 1), self.count));
        // 24 (root padding) + 24 (3 gaps) + 22 (header) + 9 (separator) + 18 (footer) + 5 (margin) = 102
        const desired = 102 + rows * 36;
        return std.math.clamp(desired, 138, switcher_max_height);
    }
};

fn initialByteForName(name: []const u8) u8 {
    if (name.len == 0) return '?';
    const ch = name[0];
    if (ch >= 'a' and ch <= 'z') return ch - 32;
    if (ch >= 33 and ch <= 126) return ch;
    return '*';
}

fn toneForWindow(name: []const u8) ui.Tone {
    if (name.len == 0) return .accent;
    const tones = [_]ui.Tone{ .accent, .success, .warning, .neutral };
    var h: usize = 0;
    for (name) |b| h = h *% 31 +% b;
    return tones[h % tones.len];
}

pub fn renderWindowSwitcher(
    ctx: *ui.SurfaceContext,
    state: *WindowSwitcherState,
    wm: *const wm_state.WmState,
) WindowSwitcherAction {
    return renderWindowSwitcherEx(ctx, state, wm, null, null);
}

pub fn renderWindowSwitcherEx(
    ctx: *ui.SurfaceContext,
    state: *WindowSwitcherState,
    wm: *const wm_state.WmState,
    win_icons: ?*const [wm_state.max_windows]?icon_atlas.IconRegion,
    out_slots: ?*SwitcherIconSlots,
) WindowSwitcherAction {
    if (out_slots) |s| s.* = .{};
    if (state.count == 0) return .cancel;

    var action: WindowSwitcherAction = .none;
    if (ctx.input.escape_pressed) {
        action = .cancel;
    } else if (ctx.input.enter_pressed) {
        action = if (state.selectedWindow()) |wid| .{ .commit = wid } else .cancel;
    }

    var nav_moved = false;
    if (ctx.input.up_pressed or ctx.input.left_pressed) {
        state.step(true);
        nav_moved = true;
    } else if (ctx.input.down_pressed or ctx.input.right_pressed) {
        state.step(false);
        nav_moved = true;
    }

    ctx.theme.panel_bg.a = 1.0;
    ctx.theme.surface.a = 1.0;

    ctx.beginColumn("sw_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    // Header
    ctx.beginRow("sw_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 22.0 },
        .gap = 8,
    });
    ctx.label("sw_title", "Switch Window", .title, false);
    var cnt_buf: [24]u8 = undefined;
    const cnt_str = style.formatLabel(&cnt_buf, "{d} / {d}", .{ state.selected_idx + 1, state.count }, "1");
    const cnt_idx = ctx.tree.acquireNode("sw_cnt", .{
        .kind = .label,
        .size_x = .fit,
        .size_y = .{ .grow = 1.0 },
        .text_style = .caption,
        .muted_text = true,
    });
    ctx.tree.syncTextCache(cnt_idx, cnt_str, .caption, ctx, ui.UiContext.measureStyleText);
    ctx.endContainer(); // sw_hdr

    ctx.separator("sw_sep");

    // Window list (scrollable if > 9 windows)
    const row_h: f32 = 32.0;
    const row_gap: f32 = 4.0;
    ctx.beginScrollArea("sw_list", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .gap = row_gap,
    });
    const list_idx = ctx.tree.currentParent();
    if (out_slots) |s| s.list_node_idx = list_idx;

    if (list_idx != ui.ui_tree.null_node and nav_moved) {
        const list_node = &ctx.tree.nodes[list_idx];
        const stride = row_h + row_gap;
        const row_top = @as(f32, @floatFromInt(state.selected_idx)) * stride;
        const row_bot = row_top + row_h;
        const view_h = @max(row_h, list_node.rect.h - list_node.spec.padding * 2.0);
        if (row_top < list_node.scroll_y) {
            list_node.scroll_y = row_top;
            ctx.has_active_anim = true;
        } else if (row_bot > list_node.scroll_y + view_h) {
            list_node.scroll_y = row_bot - view_h;
            ctx.has_active_anim = true;
        }
    }

    for (0..state.count) |idx| {
        const wid = state.win_ids[idx];
        const win = wm.getWindowConst(wid) orelse continue;
        const selected = (idx == state.selected_idx);

        var row_id_buf: [24]u8 = undefined;
        const row_id = style.formatLabel(&row_id_buf, "sw_r_{d}", .{wid}, "sw_r");
        ctx.beginRow(row_id, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = row_h },
            .gap = 8,
        });

        const icon_reg: ?icon_atlas.IconRegion = if (win_icons) |wi|
            (if (wid >= 0 and wid < @as(wm_state.WinId, @intCast(wm_state.max_windows))) wi[@intCast(wid)] else null)
        else
            null;

        var ic_id_buf: [24]u8 = undefined;
        const ic_id = style.formatLabel(&ic_id_buf, "sw_ic_{d}", .{wid}, "sw_ic");
        const raw_name = win.displayName();
        if (icon_reg) |reg| {
            const ic_idx = ctx.tree.acquireNode(ic_id, .{
                .kind = .container,
                .size_x = .{ .pixels = 28.0 },
                .size_y = .{ .grow = 1.0 },
                .draw_bg = false,
                .draw_border = false,
            });
            if (out_slots) |s| {
                if (s.count < wm_state.max_windows) {
                    s.items[s.count] = .{ .node_idx = ic_idx, .region = reg };
                    s.count += 1;
                }
            }
        } else {
            var init_ch = [_]u8{initialByteForName(raw_name)};
            const ic_idx = ctx.tree.acquireNode(ic_id, .{
                .kind = .badge,
                .size_x = .{ .pixels = 28.0 },
                .size_y = .{ .grow = 1.0 },
                .text_style = .body,
                .tone = toneForWindow(raw_name),
            });
            ctx.tree.syncTextCache(ic_idx, &init_ch, .body, ctx, ui.UiContext.measureStyleText);
        }

        var lbl_buf: [96]u8 = undefined;
        const trunc_len = input.clampToUtf8Boundary(raw_name, 56);
        const prefix = if (win.minimized) "[-] " else "";
        const lbl = style.formatLabel(&lbl_buf, "{s}{s}", .{ prefix, raw_name[0..trunc_len] }, "Window");

        var item_id_buf: [24]u8 = undefined;
        const item_id = style.formatLabel(&item_id_buf, "sw_it_{d}", .{wid}, "sw_it");
        const it_idx = ctx.tree.acquireNode(item_id, .{
            .kind = .selectable_row,
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .text_style = .body,
            .selected = selected,
        });
        ctx.tree.syncTextCache(it_idx, lbl, .body, ctx, ui.UiContext.measureStyleText);
        if (ctx.interactWithNode(it_idx, null).clicked) {
            state.selected_idx = idx;
            action = .{ .commit = wid };
        }

        ctx.endContainer(); // sw_r
    }

    ctx.endScrollArea(); // sw_list

    // Footer hint
    ctx.label("sw_hint", "Tab / Shift+Tab to cycle  ·  Release Alt/Super to focus  ·  Esc cancel", .caption, true);

    ctx.endContainer(); // sw_root
    return action;
}

/// Draws resolved window icons from the shared `IconAtlas` in a single batch.
pub fn drawWindowSwitcherIcons(
    ctx: *ui.SurfaceContext,
    slots: *const SwitcherIconSlots,
    icon_tex_id: u32,
) void {
    if (icon_tex_id == 0 or slots.count == 0) return;
    const rend = ctx.renderer2dPtr();
    const view = sg.View{ .id = icon_tex_id };
    const sampler = sg.Sampler{ .id = 1 };
    const icon_sz: f32 = 20.0;

    var clipped = false;
    if (slots.list_node_idx != ui.ui_tree.null_node and slots.list_node_idx < ctx.tree.nodes.len) {
        const lr = ctx.tree.nodes[slots.list_node_idx].rect;
        if (lr.w > 0.0 and lr.h > 0.0) {
            rend.pushScissorLogical(lr.x, lr.y, lr.w, lr.h);
            clipped = true;
        }
    }
    defer if (clipped) rend.popScissor();

    for (slots.items[0..slots.count]) |slot| {
        if (slot.node_idx == ui.ui_tree.null_node or slot.node_idx >= ctx.tree.nodes.len) continue;
        const r = ctx.tree.nodes[slot.node_idx].rect;
        if (r.w <= 0.0 or r.h <= 0.0) continue;
        const ix = @floor(r.x + (r.w - icon_sz) * 0.5);
        const iy = @floor(r.y + (r.h - icon_sz) * 0.5);
        rend.pushImageRegion(ix, iy, icon_sz, icon_sz, slot.region.u0, slot.region.v0, slot.region.u1, slot.region.v1, view, sampler);
    }
}

test "WindowSwitcherState snapshots MRU order, steps forward/backward, and renders cleanly" {
    var wm: wm_state.WmState = .{};
    wm.onOutputCreated(0);
    wm.onOutputDimensions(0, 1280, 720);
    wm.onWindowCreated(0);
    wm.onWindowTitle(0, "Terminal");
    wm.onWindowCreated(1);
    wm.onWindowTitle(1, "Browser");
    wm.onWindowCreated(2);
    wm.onWindowTitle(2, "Editor");
    // z_order is [0, 1, 2] so MRU is [2, 1, 0]

    var st: WindowSwitcherState = .{};
    try std.testing.expect(st.openFromWm(&wm, mod_bit_alt, false));
    try std.testing.expectEqual(@as(usize, 3), st.count);
    try std.testing.expectEqual(@as(wm_state.WinId, 2), st.win_ids[0]);
    try std.testing.expectEqual(@as(wm_state.WinId, 1), st.selectedWindow().?);

    st.step(false);
    try std.testing.expectEqual(@as(wm_state.WinId, 0), st.selectedWindow().?);
    st.step(true);
    try std.testing.expectEqual(@as(wm_state.WinId, 1), st.selectedWindow().?);

    var shared: ui.SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var ctx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 64);
    defer ctx.deinitSurface();

    ctx.beginFrame(switcher_width, st.panelHeight(), @floatFromInt(switcher_width), @floatFromInt(st.panelHeight()), 1.0 / 60.0);
    const act = renderWindowSwitcher(&ctx, &st, &wm);
    ctx.endFrame();
    try std.testing.expectEqual(WindowSwitcherAction.none, act);
    try std.testing.expect(ctx.renderer2dConst().batchSlice().len > 0);
}
