const std = @import("std");
const ziui = @import("ziui");
const sg = ziui.sokol.gfx;
const ui = ziui.ui;
const style = ziui.style;
const app_registry = @import("app_registry.zig");
const icon_atlas = @import("icon_atlas.zig");

pub const menu_width: i32 = 400;
pub const menu_height: i32 = 500;
pub const max_visible_icon_slots: usize = 32;

pub const StartMenuIconSlot = struct {
    node_idx: u32 = ui.ui_tree.null_node,
    app_idx: usize = 0,
    region: ?icon_atlas.IconRegion = null,
};

pub const StartMenuIconSlots = struct {
    items: [max_visible_icon_slots]StartMenuIconSlot = @splat(.{}),
    count: usize = 0,
    list_node_idx: u32 = ui.ui_tree.null_node,
};

pub const StartMenuState = struct {
    open: bool = false,
    open_time: f32 = 0.0,
    query_buf: [64]u8 = undefined,
    query_len: usize = 0,
    selected_idx: usize = 0,
    auto_focus_search: bool = false,

    pub fn openMenu(self: *StartMenuState, now_elapsed: f32) void {
        self.open = true;
        self.open_time = now_elapsed;
        self.query_len = 0;
        self.selected_idx = 0;
        self.auto_focus_search = true;
    }

    pub fn closeMenu(self: *StartMenuState) void {
        self.open = false;
        self.auto_focus_search = false;
    }

    pub fn querySlice(self: *const StartMenuState) []const u8 {
        return self.query_buf[0..self.query_len];
    }
};

pub const StartMenuAction = union(enum) {
    none,
    launch: usize,
    open_settings,
    lock,
    logout,
    reboot,
    poweroff,
    close,
};

fn toneForApp(name: []const u8) ui.Tone {
    if (name.len == 0) return .accent;
    const tones = [_]ui.Tone{ .accent, .success, .warning, .neutral };
    var h: usize = 0;
    for (name) |b| h = h *% 31 +% b;
    return tones[h % tones.len];
}

/// Renders the Start Menu application launcher using `ziui.SurfaceContext`.
/// Pure UI logic (zero Wayland/River dependency) so it can be unit-tested on all platforms.
pub fn renderStartMenu(
    ctx: *ui.SurfaceContext,
    state: *StartMenuState,
    registry: *const app_registry.AppRegistry,
) StartMenuAction {
    return renderStartMenuEx(ctx, state, registry, null, null);
}

/// Same as `renderStartMenu`, optionally replacing initial badges with `IconAtlas` icon slots
/// drawn in a single batch by `drawStartMenuIcons` immediately after `endFrame()`.
pub fn renderStartMenuEx(
    ctx: *ui.SurfaceContext,
    state: *StartMenuState,
    registry: *const app_registry.AppRegistry,
    app_icon_regions: ?[]const ?icon_atlas.IconRegion,
    out_slots: ?*StartMenuIconSlots,
) StartMenuAction {
    if (out_slots) |slots| slots.* = .{};
    const popup_active = (ctx.open_popup_key != 0);
    var action: StartMenuAction = .none;
    if (ctx.input.escape_pressed and ctx.input.preedit_len == 0 and !popup_active) {
        action = .close;
    }

    // Render popup surfaces at full opacity immediately to avoid background/foreground fade mismatch
    ctx.theme.panel_bg.a = 1.0;
    ctx.theme.surface.a = 1.0;

    // Filter applications matching the current search query
    var filtered: [app_registry.max_apps]usize = undefined;
    var filtered_count: usize = 0;
    const q = state.querySlice();
    for (registry.slice(), 0..) |*app, idx| {
        if (app_registry.appMatchesQuery(app, q)) {
            filtered[filtered_count] = idx;
            filtered_count += 1;
        }
    }

    if (filtered_count == 0) {
        state.selected_idx = 0;
    } else if (state.selected_idx >= filtered_count) {
        state.selected_idx = filtered_count - 1;
    }

    // Keyboard Up/Down/Enter navigation works even while searchInput has focus (skipped during IME preedit or open submenu)
    var nav_moved = false;
    if (filtered_count > 0 and ctx.input.preedit_len == 0 and !popup_active) {
        if (ctx.input.up_pressed and state.selected_idx > 0) {
            state.selected_idx -= 1;
            nav_moved = true;
        } else if (ctx.input.down_pressed and state.selected_idx + 1 < filtered_count) {
            state.selected_idx += 1;
            nav_moved = true;
        } else if (ctx.input.enter_pressed and action == .none) {
            action = .{ .launch = filtered[state.selected_idx] };
        }
    }

    ctx.beginColumn("sm_root", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 12.0,
    });

    // Header: Title + count
    ctx.beginRow("sm_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .gap = 8,
    });
    ctx.label("sm_title", "Applications", .title, false);
    var cnt_buf: [24]u8 = undefined;
    const cnt_str = style.formatLabel(&cnt_buf, "{d}", .{filtered_count}, "0");
    const cnt_idx = ctx.tree.acquireNode("sm_cnt", .{
        .kind = .label,
        .size_x = .fit,
        .size_y = .{ .grow = 1.0 },
        .text_style = .caption,
        .muted_text = true,
    });
    ctx.tree.syncTextCache(cnt_idx, cnt_str, .caption, ctx, ui.UiContext.measureStyleText);
    ctx.endContainer(); // sm_hdr

    // Pre-focus search input BEFORE calling searchInput so frame-1 keystrokes are never dropped
    if (state.auto_focus_search) {
        const parent_idx = ctx.tree.currentParent();
        if (parent_idx != ui.ui_tree.null_node) {
            ctx.focused_key = ui.ui_tree.hashBytes(ctx.tree.nodes[parent_idx].key, "sm_search");
            ctx.has_active_anim = true;
        }
        state.auto_focus_search = false;
    }

    const search_changed = ctx.searchInput("sm_search", "Search apps...", &state.query_buf, &state.query_len);
    if (search_changed) {
        state.selected_idx = 0;
    }

    ctx.separator("sm_sep");

    // Virtualized application list (row_h matches exact 28px child row height)
    if (filtered_count == 0) {
        ctx.label("sm_empty", "No matching applications", .body, true);
    } else {
        const row_h: f32 = 28.0;
        const row_gap: f32 = 4.0;
        const range = ctx.beginVirtualList("sm_list", filtered_count, row_h, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = row_gap,
        });

        // Keep scroll_y synced on query reset or Up/Down keyboard navigation
        const list_idx = ctx.tree.currentParent();
        if (out_slots) |slots| slots.list_node_idx = list_idx;
        if (list_idx != ui.ui_tree.null_node) {
            const list_node = &ctx.tree.nodes[list_idx];
            if (search_changed) {
                if (list_node.scroll_y != 0.0) {
                    list_node.scroll_y = 0.0;
                    ctx.has_active_anim = true;
                }
            } else if (nav_moved) {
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
        }
        var row_i = range.first;
        while (row_i < range.last) : (row_i += 1) {
            const app_idx = filtered[row_i];
            const app = &registry.apps[app_idx];
            const selected = (row_i == state.selected_idx);

            var row_id_buf: [24]u8 = undefined;
            const row_id = style.formatLabel(&row_id_buf, "sm_r_{d}", .{app_idx}, "sm_r");
            ctx.beginRow(row_id, .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 28.0 },
                .gap = 8,
            });

            const icon_reg: ?icon_atlas.IconRegion = if (app_icon_regions) |regs|
                (if (app_idx < regs.len) regs[app_idx] else null)
            else
                null;

            var badge_id_buf: [24]u8 = undefined;
            const badge_id = style.formatLabel(&badge_id_buf, "sm_ic_{d}", .{app_idx}, "sm_ic");
            const b_idx = if (icon_reg != null)
                ctx.tree.acquireNode(badge_id, .{
                    .kind = .container,
                    .size_x = .{ .pixels = 26.0 },
                    .size_y = .{ .grow = 1.0 },
                    .draw_bg = false,
                    .draw_border = false,
                })
            else blk: {
                var init_ch = [_]u8{app.initialByte()};
                const idx_node = ctx.tree.acquireNode(badge_id, .{
                    .kind = .badge,
                    .size_x = .{ .pixels = 26.0 },
                    .size_y = .{ .grow = 1.0 },
                    .text_style = .body,
                    .tone = toneForApp(app.nameSlice()),
                });
                ctx.tree.syncTextCache(idx_node, &init_ch, .body, ctx, ui.UiContext.measureStyleText);
                break :blk idx_node;
            };

            if (out_slots) |slots| {
                if (slots.count < max_visible_icon_slots) {
                    slots.items[slots.count] = .{
                        .node_idx = b_idx,
                        .app_idx = app_idx,
                        .region = icon_reg,
                    };
                    slots.count += 1;
                }
            }

            var item_id_buf: [24]u8 = undefined;
            const item_id = style.formatLabel(&item_id_buf, "sm_it_{d}", .{app_idx}, "sm_it");
            const res = ctx.selectableRow(item_id, app.nameSlice(), selected);
            if (res.clicked) {
                state.selected_idx = row_i;
                action = .{ .launch = app_idx };
            }

            ctx.endContainer(); // sm_r
        }
        ctx.endVirtualList(range);
    }

    // Bottom footer: Settings button + Power menu button (Lock / Log Out / Reboot / Power Off)
    ctx.separator("sm_foot_sep");
    ctx.beginRow("sm_footer", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    if (ctx.button("Settings##sm_settings", false)) {
        action = .open_settings;
    }
    _ = ctx.tree.acquireNode("sm_foot_sp", .{
        .kind = .container,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
    });
    const power_items = [_]ui.widgets.select.MenuItem{
        .{ .label = "Lock" },
        .{ .label = "Log Out" },
        .{ .label = "Reboot" },
        .{ .label = "Power Off" },
    };
    if (ctx.menuButton("Power##sm_power", &power_items)) |picked| {
        switch (picked) {
            0 => action = .lock,
            1 => action = .logout,
            2 => action = .reboot,
            3 => action = .poweroff,
            else => {},
        }
    }
    ctx.endContainer(); // sm_footer

    ctx.endContainer(); // sm_root
    return action;
}

/// Draws resolved Start Menu application icons from the shared `IconAtlas` in a single batch.
/// Call immediately after `ctx.endFrame()` before `host.renderSurface*()`.
pub fn drawStartMenuIcons(
    ctx: *ui.SurfaceContext,
    slots: *const StartMenuIconSlots,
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
        const reg = slot.region orelse continue;
        if (slot.node_idx == ui.ui_tree.null_node or slot.node_idx >= ctx.tree.nodes.len) continue;
        const r = ctx.tree.nodes[slot.node_idx].rect;
        if (r.w <= 0.0 or r.h <= 0.0) continue;
        const ix = @floor(r.x + (r.w - icon_sz) * 0.5);
        const iy = @floor(r.y + (r.h - icon_sz) * 0.5);
        rend.pushImageRegion(ix, iy, icon_sz, icon_sz, reg.u0, reg.v0, reg.u1, reg.v1, view, sampler);
    }
}

test "renderStartMenu filters apps, handles keyboard navigation, and returns launch action on Enter" {
    var shared: ui.SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var ctx = try ui.SurfaceContext.initShared(&shared, std.testing.allocator, 256);
    defer ctx.deinitSurface();

    var reg: app_registry.AppRegistry = .{};
    reg.addFromDesktopContent("[Desktop Entry]\nType=Application\nName=Alacritty\nExec=alacritty\n");
    reg.addFromDesktopContent("[Desktop Entry]\nType=Application\nName=Firefox\nExec=firefox %u\n");
    reg.sortByName();

    var sm: StartMenuState = .{};
    sm.openMenu(0.0);

    // Frame 1: renders both apps & auto-focuses search box
    ctx.beginFrame(menu_width, menu_height, @floatFromInt(menu_width), @floatFromInt(menu_height), 1.0 / 60.0);
    const act1 = renderStartMenu(&ctx, &sm, &reg);
    ctx.endFrame();
    try std.testing.expectEqual(StartMenuAction.none, act1);
    try std.testing.expect(ctx.focused_key != 0);
    try std.testing.expect(shared.renderer.vertexSlice().len > 0);

    // Down arrow selects Firefox (index 1), then Enter launches index 1
    ctx.input.down_pressed = true;
    ctx.beginFrame(menu_width, menu_height, @floatFromInt(menu_width), @floatFromInt(menu_height), 1.0 / 60.0);
    _ = renderStartMenu(&ctx, &sm, &reg);
    ctx.endFrame();
    try std.testing.expectEqual(@as(usize, 1), sm.selected_idx);

    ctx.input.enter_pressed = true;
    ctx.beginFrame(menu_width, menu_height, @floatFromInt(menu_width), @floatFromInt(menu_height), 1.0 / 60.0);
    const act2 = renderStartMenu(&ctx, &sm, &reg);
    ctx.endFrame();
    try std.testing.expectEqual(StartMenuAction{ .launch = 1 }, act2);
}
