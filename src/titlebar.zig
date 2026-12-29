const std = @import("std");
const ziui = @import("ziui");
const ui = ziui.ui;
const style = ziui.style;
const renderer2d = ziui.renderer2d;
const wm_state = @import("wm_state.zig");
const ui_icons = @import("ui_icons.zig");

pub const titlebar_height: i32 = wm_state.default_titlebar_h;

pub const TitlebarAction = enum {
    none,
    focus,
    start_move,
    toggle_maximize,
    minimize,
    close,
};

pub const TitlebarNodes = struct {
    min_node: u32 = ui.ui_tree.null_node,
    max_node: u32 = ui.ui_tree.null_node,
    close_node: u32 = ui.ui_tree.null_node,
};

fn titlebarIconButton(ctx: *ui.SurfaceContext, id_with_salt: []const u8, selected: bool, out_idx: *u32) bool {
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .button,
        .size_x = .{ .pixels = 28.0 },
        .size_y = .{ .grow = 1.0 },
        .text_style = .body,
        .selected = selected,
        .borderless = true,
    });
    out_idx.* = idx;
    ctx.tree.syncTextCache(idx, "", .body, ctx, ui.UiContext.measureStyleText);
    return ctx.interactWithNode(idx, null).clicked;
}

/// Draws a 30px server-side window titlebar (`river_decoration_v1`) with title + 3 window buttons.
/// Pure `ziui` UI logic (zero Wayland dependency) so it can be unit-tested on all platforms.
pub fn renderTitlebar(
    ctx: *ui.SurfaceContext,
    win: *const wm_state.WindowState,
    is_focused: bool,
) TitlebarAction {
    var unused_nodes: TitlebarNodes = .{};
    return renderTitlebarEx(ctx, win, is_focused, null, &unused_nodes);
}

pub fn renderTitlebarEx(
    ctx: *ui.SurfaceContext,
    win: *const wm_state.WindowState,
    is_focused: bool,
    visible_w_opt: ?f32,
    out_nodes: *TitlebarNodes,
) TitlebarAction {
    out_nodes.* = .{};
    var action: TitlebarAction = .none;

    // Draw square titlebar background + 2px top/left/right frame.
    // Extending height by `bw` clips the bottom stroke cleanly outside the surface so
    // it meets the client window's 2px River border seamlessly.
    const layout_w = if (visible_w_opt) |vw| @min(ctx.logical_w, @max(1.0, vw)) else ctx.logical_w;
    const bg_col = if (is_focused) ctx.theme.surface else ctx.theme.panel_bg;
    const border_col = if (is_focused) ctx.theme.accent else ctx.theme.border;
    const bw_f: f32 = @floatFromInt(wm_state.ssd_border_w);
    ctx.renderer2dPtr().pushRoundedRectEx(
        0.0,
        0.0,
        layout_w,
        ctx.logical_h + bw_f,
        .{ 0.0, 0.0, 0.0, 0.0 },
        renderer2d.packRgba(bg_col.r, bg_col.g, bg_col.b, bg_col.a),
        bw_f,
        renderer2d.packRgba(border_col.r, border_col.g, border_col.b, border_col.a),
        0.0,
    );

    ctx.beginRow("ssd_root", .{
        .size_x = .{ .pixels = layout_w },
        .size_y = .{ .grow = 1.0 },
        .padding = 5,
        .gap = 4,
        .draw_bg = false,
        .draw_surface_bg = false,
        .draw_border = false,
    });

    // Draggable title region
    const drag_idx = ctx.tree.acquireNode("ssd_drag", .{
        .kind = .container,
        .axis = .horizontal,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 2,
    });
    ctx.tree.pushParent(drag_idx);
    ctx.labelEllipsis("ssd_title", win.displayName(), .body, !is_focused);
    ctx.endContainer(); // ssd_drag

    // Right: Minimize / Maximize / Close borderless icon buttons (28px wide, vertically centered)
    if (titlebarIconButton(ctx, "##ssd_min", false, &out_nodes.min_node)) action = .minimize;
    if (titlebarIconButton(ctx, "##ssd_max", win.snap_state == .maximized, &out_nodes.max_node)) action = .toggle_maximize;
    if (titlebarIconButton(ctx, "##ssd_close", false, &out_nodes.close_node)) action = .close;

    ctx.endContainer(); // ssd_root

    // Check titlebar focus / double-click / drag-threshold move only if no window button was triggered
    if (action == .none and drag_idx != ui.ui_tree.null_node) {
        const drag_sig = ctx.interactWithNode(drag_idx, null);
        const drag_node = &ctx.tree.nodes[drag_idx];
        if (drag_sig.pressed) {
            if (ctx.last_click_key == drag_node.key and (ctx.elapsed_time - ctx.last_click_time) <= 0.35) {
                ctx.last_click_key = 0;
                ctx.active_key = 0;
                action = .toggle_maximize;
            } else {
                ctx.last_click_key = drag_node.key;
                ctx.last_click_time = ctx.elapsed_time;
                drag_node.scroll_x = ctx.input.mouse_x;
                drag_node.scroll_y = ctx.input.mouse_y;
                action = .focus;
            }
        } else if (drag_sig.dragging) {
            const dx = @abs(ctx.input.mouse_x - drag_node.scroll_x);
            const dy = @abs(ctx.input.mouse_y - drag_node.scroll_y);
            if (dx > 4.0 or dy > 4.0) {
                // Release local widget capture before River takes over pointer op
                ctx.active_key = 0;
                ctx.input.mouse_down = false;
                action = .start_move;
            }
        }
    }

    return action;
}

/// Draws crisp vector minimize / maximize(restore) / close glyphs centered in the titlebar buttons.
/// Call immediately after `slot.ctx.endFrame()` and before `host.renderSurface(...)`.
pub fn drawTitlebarIcons(
    ctx: *ui.SurfaceContext,
    nodes: *const TitlebarNodes,
    win: *const wm_state.WindowState,
    is_focused: bool,
) void {
    const rend = ctx.renderer2dPtr();
    const base_col = if (is_focused) ctx.theme.text_primary else ctx.theme.text_muted;
    const icon_sz: f32 = 11.0;

    if (nodes.min_node != ui.ui_tree.null_node and nodes.min_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.min_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            ui_icons.drawIcon(rend, .win_minimize, r.x + r.w * 0.5, r.y + r.h * 0.5, icon_sz, base_col);
        }
    }
    if (nodes.max_node != ui.ui_tree.null_node and nodes.max_node < ctx.tree.nodes.len) {
        const r = ctx.tree.nodes[nodes.max_node].rect;
        if (r.w > 0.0 and r.h > 0.0) {
            const is_max = (win.snap_state == .maximized);
            const kind: ui_icons.IconKind = if (is_max) .win_restore else .win_maximize;
            const max_col = if (is_max) ctx.theme.text_on_accent else base_col;
            ui_icons.drawIcon(rend, kind, r.x + r.w * 0.5, r.y + r.h * 0.5, icon_sz, max_col);
        }
    }
    if (nodes.close_node != ui.ui_tree.null_node and nodes.close_node < ctx.tree.nodes.len) {
        const node = &ctx.tree.nodes[nodes.close_node];
        const r = node.rect;
        if (r.w > 0.0 and r.h > 0.0) {
            const close_col = if (node.hover_t > 0.25) ctx.theme.danger else base_col;
            ui_icons.drawIcon(rend, .win_close, r.x + r.w * 0.5, r.y + r.h * 0.5, icon_sz, close_col);
        }
    }
}

test "renderTitlebar renders focused/unfocused SSD bars in 32-node SurfaceContext" {
    var shared: ui.SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var ctx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 32);
    defer ctx.deinitSurface();

    var win: wm_state.WindowState = .{ .alive = true, .id = 0 };
    const title = "Terminal — zsh";
    @memcpy(win.title_buf[0..title.len], title);
    win.title_len = title.len;

    var nodes: TitlebarNodes = .{};
    ctx.beginFrame(640, titlebar_height, 640.0, @floatFromInt(titlebar_height), 1.0 / 60.0);
    const act = renderTitlebarEx(&ctx, &win, true, null, &nodes);
    ctx.endFrame();
    drawTitlebarIcons(&ctx, &nodes, &win, true);

    try std.testing.expectEqual(TitlebarAction.none, act);
    try std.testing.expect(shared.renderer.vertexSlice().len > 0);
    try std.testing.expect(ctx.stats().active_nodes <= 32);
}
