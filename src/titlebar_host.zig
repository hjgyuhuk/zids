const std = @import("std");
const ziui = @import("ziui");
const zids = @import("zids");

const wm_state = zids.wm_state;
const titlebar = zids.titlebar;
const river_protocol = zids.river_protocol;
const popup_host = @import("popup_host.zig");

pub const TitlebarSlot = struct {
    active: bool = false,
    offset_synced: bool = false,
    surf_id: ziui.wayland_multi.SurfaceId = -1,
    drawn_w: i32 = 0,
    drawn_vis_w: i32 = 0,
    ctx: ziui.SurfaceContext = .{},
    last_t: f64 = 0.0,
    resize_surf: ?ziui.wayland_multi.SurfaceId = null,
    resize_w: i32 = 0,
    resize_h: i32 = 0,
    resize_committed: bool = false,
};

pub fn hitTestResizeEdges(mx: f32, my: f32, w: i32, h: i32) u32 {
    if (mx < -1000.0 or my < -1000.0 or w <= 0 or h <= 0) return 0;
    const corner: f32 = 20.0;
    const fw: f32 = @floatFromInt(w);
    const fh: f32 = @floatFromInt(h);
    const cx = std.math.clamp(mx, 0.0, fw);
    const cy = std.math.clamp(my, 0.0, fh);
    var edges: u32 = 0;
    if (cx < corner) edges |= wm_state.edge_left else if (cx >= fw - corner) edges |= wm_state.edge_right;
    if (cy < corner) edges |= wm_state.edge_top else if (cy >= fh - corner) edges |= wm_state.edge_bottom;
    return edges;
}

pub fn cursorShapeForResizeEdges(edges: u32) u32 {
    const top = (edges & wm_state.edge_top) != 0;
    const bot = (edges & wm_state.edge_bottom) != 0;
    const left = (edges & wm_state.edge_left) != 0;
    const right = (edges & wm_state.edge_right) != 0;
    if (top and left) return 21; // NW_RESIZE
    if (top and right) return 20; // NE_RESIZE
    if (bot and left) return 24; // SW_RESIZE
    if (bot and right) return 23; // SE_RESIZE
    if (top) return 19; // N_RESIZE
    if (bot) return 22; // S_RESIZE
    if (left) return 25; // W_RESIZE
    if (right) return 18; // E_RESIZE
    return 1; // DEFAULT
}

pub fn destroyTitlebarSlot(
    slot: *TitlebarSlot,
    wid: wm_state.WinId,
    host: *ziui.wayland_multi.MultiSurfaceHost,
    river: *river_protocol.RiverClient,
) void {
    if (!slot.active) return;
    slot.ctx.deinitSurface();
    if (slot.resize_surf) |rs| {
        river.destroyDecorationBelow(wid);
        host.destroySurface(rs);
    }
    river.destroyDecoration(wid);
    host.destroySurface(slot.surf_id);
    slot.* = .{};
}

/// Reconcile and render SSD titlebar surfaces (32-node SurfaceContext per SSD window)
/// and their 8-direction resize grips.
pub fn reconcileAndRender(
    titlebars: *[wm_state.max_windows]TitlebarSlot,
    wm: *wm_state.WmState,
    popup: *popup_host.PopupHost,
    shared: *ziui.SharedUiResources,
    allocator: std.mem.Allocator,
    host: *ziui.wayland_multi.MultiSurfaceHost,
    river: *river_protocol.RiverClient,
    render_pending: bool,
) void {
    for (wm.z_order[0..wm.z_len]) |wid| {
        const win = wm.getWindow(wid) orelse continue;
        const slot = &titlebars[@intCast(wid)];
        if (win.deco_mode == .ssd and !win.fullscreen and win.isVisibleForRender()) {
            if (!slot.active) {
                const init_tb_w = @max(1, win.w) + wm_state.ssd_border_w * 2;
                if (host.createShellSurface(init_tb_w, titlebar.titlebar_height, false)) |sid| {
                    if (host.rawWlSurface(sid)) |wl_s| {
                        if (river.attachDecoration(wid, wl_s)) {
                            if (ziui.SurfaceContext.initShared(shared, allocator, 32)) |ctx| {
                                slot.* = .{
                                    .active = true,
                                    .offset_synced = false,
                                    .surf_id = sid,
                                    .ctx = ctx,
                                    .last_t = host.monotonicSeconds(),
                                };
                                win.titlebar_dirty = true;
                                wm.manage_dirty = true;
                            } else |_| {
                                river.destroyDecoration(wid);
                                host.destroySurface(sid);
                            }
                        } else {
                            host.destroySurface(sid);
                        }
                    } else {
                        host.destroySurface(sid);
                    }
                } else |_| {}
            }
        } else if (slot.active and (win.deco_mode == .csd or win.fullscreen)) {
            destroyTitlebarSlot(slot, wid, host, river);
        }

        if (slot.active and win.isVisibleForRender()) {
            const eff_w = @max(1, if (win.has_real_dims) win.actual_w else win.w);
            const eff_h = @max(1, if (win.has_real_dims) win.actual_h else win.h);
            const grip_w = eff_w + wm_state.resize_border_px * 2;
            const grip_h = eff_h + titlebar.titlebar_height + wm_state.resize_border_px * 2;
            if (slot.resize_surf == null) {
                if (host.createBackdropSurface(grip_w, grip_h)) |rs| {
                    if (host.rawWlSurface(rs)) |rwl| {
                        if (river.attachDecorationBelow(wid, rwl)) {
                            slot.resize_surf = rs;
                            slot.resize_w = grip_w;
                            slot.resize_h = grip_h;
                            slot.resize_committed = false;
                            wm.manage_dirty = true;
                        } else {
                            host.destroySurface(rs);
                        }
                    } else {
                        host.destroySurface(rs);
                    }
                } else |_| {}
            }
            if (slot.resize_surf) |rs| {
                const size_changed = (slot.resize_w != grip_w or slot.resize_h != grip_h);
                if (render_pending and (!slot.resize_committed or size_changed)) {
                    host.resizeSurface(rs, grip_w, grip_h);
                    river.syncDecorationBelowCommit(wid);
                    host.commitBackdropSurface(rs);
                    slot.resize_w = grip_w;
                    slot.resize_h = grip_h;
                    slot.resize_committed = true;
                }
            }

            // Frame-perfect resize: when render_pending and width changed, bypass frame_pending
            // so the new titlebar buffer commits atomically with the window via sync_next_commit.
            const tb_w = eff_w + wm_state.ssd_border_w * 2;
            const is_clipped = (win.anim.kind != .none and win.anim.use_clip) or win.anim.hold_clip_until_shrink;
            const vis_tb_w: i32 = if (is_clipped)
                @min(tb_w, @max(1, win.visualRect().w + wm_state.ssd_border_w * 2))
            else
                tb_w;
            const tb_size_changed = (slot.drawn_w != tb_w);
            const vis_size_changed = (slot.drawn_vis_w != vis_tb_w);
            const force_sync_resize = render_pending and tb_size_changed;
            const can_commit_now = slot.offset_synced or render_pending;
            const should_draw = force_sync_resize or (can_commit_now and host.canDraw(slot.surf_id) and
                (win.titlebar_dirty or tb_size_changed or vis_size_changed or host.needsRedraw(slot.surf_id) or slot.ctx.needsRedraw()));
            if (should_draw) {
                host.resizeSurface(slot.surf_id, tb_w, titlebar.titlebar_height);
                slot.drawn_w = tb_w;
                slot.drawn_vis_w = vis_tb_w;
                win.titlebar_dirty = false;
                const now = host.monotonicSeconds();
                const dt = std.math.clamp(@as(f32, @floatCast(now - slot.last_t)), 1.0 / 240.0, 0.05);
                slot.last_t = now;

                const sz = host.surfaceSize(slot.surf_id);
                const is_focused = (wm.focused_win == wid);
                var tb_nodes: titlebar.TitlebarNodes = .{};
                slot.ctx.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
                const vis_w_opt: ?f32 = if (vis_tb_w < tb_w) @floatFromInt(vis_tb_w) else null;
                const act = titlebar.renderTitlebarEx(&slot.ctx, win, is_focused, vis_w_opt, &tb_nodes);
                slot.ctx.endFrame();
                titlebar.drawTitlebarIcons(&slot.ctx, &tb_nodes, win, is_focused);

                if (act != .none and popup.isOpen()) {
                    popup.close(wm, host, river);
                }
                switch (act) {
                    .none => {},
                    .focus => {
                        wm.onWindowInteraction(wid);
                        wm.manage_dirty = true;
                    },
                    .start_move => {
                        if (wm.primarySeatId()) |seat_id| {
                            wm.onPointerMoveStart(seat_id, wid);
                        }
                    },
                    .toggle_maximize => wm.onToggleMaximize(wid),
                    .minimize => wm.onMinimizeRequested(wid),
                    .close => {
                        wm.pending_close = wid;
                        wm.manage_dirty = true;
                    },
                }

                if (render_pending) {
                    river.syncDecorationCommit(wid);
                    slot.offset_synced = true;
                }
                host.renderSurface(slot.surf_id, &slot.ctx, shared.theme.panel_bg);
            }
        }
    }
}
