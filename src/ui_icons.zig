const std = @import("std");
const ziui = @import("ziui");
const renderer2d = ziui.renderer2d;
const style = ziui.style;

pub const IconKind = enum {
    start_grid,
    win_minimize,
    win_maximize,
    win_restore,
    win_close,
    volume_high,
    volume_mid,
    volume_low,
    volume_muted,
    wifi_on,
    wifi_off,
    ethernet,
    bluetooth,
    ac_plug,
};

/// Draws a crisp monochrome geometric icon centered at `(cx, cy)` within a `size x size` box.
/// Zero textures, zero disk I/O, theme-colored, HiDPI-sharp.
pub fn drawIcon(
    rend: *renderer2d.Renderer2D,
    kind: IconKind,
    cx: f32,
    cy: f32,
    size: f32,
    color: style.Color,
) void {
    const r = color.r;
    const g = color.g;
    const b = color.b;
    const a = color.a;
    const col_u32 = renderer2d.packRgba(r, g, b, a);
    const s = size;
    const half = s * 0.5;
    const stroke = @max(1.25, s * 0.11);

    switch (kind) {
        .start_grid => {
            // 2x2 rounded tiles
            const gap = @max(1.5, @round(s * 0.14));
            const cell = @floor((s - gap) * 0.5);
            const total = cell * 2.0 + gap;
            const x0 = @floor(cx - total * 0.5);
            const y0 = @floor(cy - total * 0.5);
            const rad = @max(1.0, cell * 0.25);
            rend.pushRoundedRect(x0, y0, cell, cell, rad, col_u32, 0.0, 0);
            rend.pushRoundedRect(x0 + cell + gap, y0, cell, cell, rad, col_u32, 0.0, 0);
            rend.pushRoundedRect(x0, y0 + cell + gap, cell, cell, rad, col_u32, 0.0, 0);
            rend.pushRoundedRect(x0 + cell + gap, y0 + cell + gap, cell, cell, rad, col_u32, 0.0, 0);
        },
        .win_minimize => {
            const w = @floor(s * 0.72);
            const h = @max(1.5, @round(s * 0.12));
            rend.pushFilledRect(@floor(cx - w * 0.5), @floor(cy + s * 0.12), w, h, r, g, b, a);
        },
        .win_maximize => {
            const side = @floor(s * 0.68);
            const x0 = @floor(cx - side * 0.5);
            const y0 = @floor(cy - side * 0.5);
            rend.pushRoundedRectEx(x0, y0, side, side, .{ 1.5, 1.5, 1.5, 1.5 }, 0, stroke, col_u32, 0.0);
        },
        .win_restore => {
            const side = @floor(s * 0.54);
            const off = @max(2.0, @round(s * 0.18));
            const fx = @floor(cx - (side + off) * 0.5);
            const fy = @floor(cy - (side + off) * 0.5) + off;
            // Front square
            rend.pushRoundedRectEx(fx, fy, side, side, .{ 1.2, 1.2, 1.2, 1.2 }, 0, stroke, col_u32, 0.0);
            // Back square top + right L-bracket
            const bx = fx + off;
            const by = fy - off;
            rend.pushLine(bx, by + stroke * 0.5, bx + side, by + stroke * 0.5, stroke, r, g, b, a);
            rend.pushLine(bx + side - stroke * 0.5, by, bx + side - stroke * 0.5, by + side, stroke, r, g, b, a);
        },
        .win_close => {
            const d = s * 0.30;
            rend.pushLine(cx - d, cy - d, cx + d, cy + d, stroke, r, g, b, a);
            rend.pushLine(cx + d, cy - d, cx - d, cy + d, stroke, r, g, b, a);
        },
        .volume_high, .volume_mid, .volume_low, .volume_muted => {
            // Speaker body shifted slightly left so up to 3 wave arcs fit cleanly balanced
            const x_left = cx - half * 0.88;
            const body_w = s * 0.19;
            const body_h = s * 0.32;
            rend.pushFilledRect(x_left, cy - body_h * 0.5, body_w, body_h, r, g, b, a);

            const cone_x0 = x_left + body_w * 0.7;
            const cone_x1 = cx - half * 0.14;
            const cone_h = s * 0.68;
            rend.pushTriangle(
                cone_x0,
                cy - body_h * 0.5,
                cone_x1,
                cy - cone_h * 0.5,
                cone_x1,
                cy + cone_h * 0.5,
                r,
                g,
                b,
                a,
            );
            rend.pushTriangle(
                cone_x0,
                cy - body_h * 0.5,
                cone_x1,
                cy + cone_h * 0.5,
                cone_x0,
                cy + body_h * 0.5,
                r,
                g,
                b,
                a,
            );

            if (kind == .volume_muted) {
                const mx = cx + half * 0.42;
                const md = s * 0.19;
                rend.pushLine(mx - md, cy - md, mx + md, cy + md, stroke, r, g, b, a);
                rend.pushLine(mx + md, cy - md, mx - md, cy + md, stroke, r, g, b, a);
            } else {
                const arc_cx = cone_x1 + s * 0.04;
                drawArc(rend, arc_cx, cy, s * 0.20, -0.72, 0.72, stroke, r, g, b, a);
                if (kind == .volume_mid or kind == .volume_high) {
                    drawArc(rend, arc_cx, cy, s * 0.36, -0.78, 0.78, stroke, r, g, b, a);
                }
                if (kind == .volume_high) {
                    drawArc(rend, arc_cx, cy, s * 0.52, -0.84, 0.84, stroke, r, g, b, a);
                }
            }
        },
        .wifi_on, .wifi_off => {
            const base_y = cy + s * 0.28;
            const dot_r = @max(1.2, s * 0.095);
            rend.pushRoundedRect(cx - dot_r, base_y - dot_r, dot_r * 2.0, dot_r * 2.0, dot_r, col_u32, 0.0, 0);
            // Two concentric upward arcs (-3pi/4 .. -pi/4)
            const a0: f32 = -2.356; // -135 deg
            const a1: f32 = -0.785; // -45 deg
            drawArc(rend, cx, base_y, s * 0.30, a0, a1, stroke, r, g, b, a);
            drawArc(rend, cx, base_y, s * 0.54, a0, a1, stroke, r, g, b, a);
            if (kind == .wifi_off) {
                const d = s * 0.36;
                rend.pushLine(cx - d, cy - d, cx + d, cy + d, stroke * 1.05, r, g, b, a);
            }
        },
        .ethernet => {
            // Minimal LAN symbol: top node connected down to a bus with two bottom nodes
            const nw = @max(3.0, @round(s * 0.24));
            const nh = @max(2.5, @round(s * 0.20));
            const top_y = cy - half * 0.72;
            const bot_y = cy + half * 0.72 - nh;
            const mid_y = cy + s * 0.04;
            const left_x = cx - s * 0.30;
            const right_x = cx + s * 0.30;

            rend.pushFilledRect(cx - nw * 0.5, top_y, nw, nh, r, g, b, a);
            rend.pushFilledRect(left_x - nw * 0.5, bot_y, nw, nh, r, g, b, a);
            rend.pushFilledRect(right_x - nw * 0.5, bot_y, nw, nh, r, g, b, a);

            rend.pushLine(cx, top_y + nh, cx, mid_y, stroke, r, g, b, a);
            rend.pushLine(left_x, mid_y, right_x, mid_y, stroke, r, g, b, a);
            rend.pushLine(left_x, mid_y, left_x, bot_y, stroke, r, g, b, a);
            rend.pushLine(right_x, mid_y, right_x, bot_y, stroke, r, g, b, a);
        },
        .bluetooth => {
            // Crisp Nordic Bluetooth rune (5 line strokes)
            const top_y = cy - half * 0.74;
            const bot_y = cy + half * 0.74;
            const upper_y = cy - half * 0.34;
            const lower_y = cy + half * 0.34;
            const rx = cx + half * 0.44;
            const lx = cx - half * 0.38;
            rend.pushLine(cx, top_y, cx, bot_y, stroke, r, g, b, a);
            rend.pushLine(cx, top_y, rx, upper_y, stroke, r, g, b, a);
            rend.pushLine(rx, upper_y, lx, lower_y, stroke, r, g, b, a);
            rend.pushLine(cx, bot_y, rx, lower_y, stroke, r, g, b, a);
            rend.pushLine(rx, lower_y, lx, upper_y, stroke, r, g, b, a);
        },
        .ac_plug => {
            // Minimal power plug: two prongs + plug body + cord
            const bw = s * 0.50;
            const bh = s * 0.34;
            const bx = cx - bw * 0.5;
            const by = cy - bh * 0.25;
            const prong_h = s * 0.24;
            const p_off = bw * 0.26;
            rend.pushLine(cx - p_off, by - prong_h, cx - p_off, by, stroke, r, g, b, a);
            rend.pushLine(cx + p_off, by - prong_h, cx + p_off, by, stroke, r, g, b, a);
            rend.pushRoundedRectEx(bx, by, bw, bh, .{ 1.0, 1.0, 3.0, 3.0 }, col_u32, 0.0, 0, 0.0);
            rend.pushLine(cx, by + bh, cx, cy + half * 0.76, stroke, r, g, b, a);
        },
    }
}

/// Draws a battery icon with proportional charge fill (0..100) and optional charging bolt.
pub fn drawBatteryIcon(
    rend: *renderer2d.Renderer2D,
    cx: f32,
    cy: f32,
    size: f32,
    pct: i32,
    charging: bool,
    color: style.Color,
) void {
    const col_u32 = renderer2d.packRgba(color.r, color.g, color.b, color.a);
    const stroke = @max(1.2, size * 0.10);
    const body_w = @floor(size * 0.78);
    const body_h = @floor(size * 0.52);
    const cap_w = @max(1.8, @round(size * 0.11));
    const cap_h = @max(3.0, @floor(body_h * 0.45));
    const total_w = body_w + cap_w + 1.0;

    const bx = @floor(cx - total_w * 0.5);
    const by = @floor(cy - body_h * 0.5);

    // Outer battery shell
    rend.pushRoundedRectEx(bx, by, body_w, body_h, .{ 2.0, 2.0, 2.0, 2.0 }, 0, stroke, col_u32, 0.0);
    // Positive terminal nub on right
    rend.pushRoundedRect(bx + body_w + 0.8, @floor(cy - cap_h * 0.5), cap_w, cap_h, 1.0, col_u32, 0.0, 0);

    // Charge level fill bar
    const pad = stroke + 1.0;
    const inner_w = @max(0.0, body_w - pad * 2.0);
    const inner_h = @max(1.0, body_h - pad * 2.0);
    const clamped: f32 = @floatFromInt(std.math.clamp(pct, 0, 100));
    const fill_w = inner_w * (clamped / 100.0);
    if (fill_w >= 1.0) {
        const fill_a: f32 = if (charging) color.a * 0.55 else color.a;
        rend.pushFilledRect(bx + pad, by + pad, fill_w, inner_h, color.r, color.g, color.b, fill_a);
    }

    if (charging) {
        // Minimal lightning bolt across center
        const lx = bx + body_w * 0.5;
        const dx = size * 0.14;
        const dy = body_h * 0.42;
        rend.pushLine(lx + dx * 0.4, cy - dy, lx - dx * 0.5, cy, stroke, color.r, color.g, color.b, color.a);
        rend.pushLine(lx - dx * 0.5, cy, lx + dx * 0.5, cy, stroke, color.r, color.g, color.b, color.a);
        rend.pushLine(lx + dx * 0.5, cy, lx - dx * 0.4, cy + dy, stroke, color.r, color.g, color.b, color.a);
    }
}

fn drawArc(
    rend: *renderer2d.Renderer2D,
    cx: f32,
    cy: f32,
    radius: f32,
    start_rad: f32,
    end_rad: f32,
    thickness: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) void {
    const segs: usize = 6;
    const step = (end_rad - start_rad) / @as(f32, @floatFromInt(segs));
    var i: usize = 0;
    while (i < segs) : (i += 1) {
        const t0 = start_rad + step * @as(f32, @floatFromInt(i));
        const t1 = t0 + step;
        rend.pushLine(
            cx + @cos(t0) * radius,
            cy + @sin(t0) * radius,
            cx + @cos(t1) * radius,
            cy + @sin(t1) * radius,
            thickness,
            r,
            g,
            b,
            a,
        );
    }
}

test "ui_icons emits valid geometry for all icon variants" {
    var rend: renderer2d.Renderer2D = .{};
    try std.testing.expect(rend.setupCpuOnly());
    defer rend.shutdown();

    rend.beginFrame(256, 64, 256.0, 64.0);
    const col = style.Color{ .r = 0.9, .g = 0.9, .b = 0.95, .a = 1.0 };
    for (std.enums.values(IconKind)) |kind| {
        drawIcon(&rend, kind, 32.0, 32.0, 14.0, col);
    }
    drawBatteryIcon(&rend, 64.0, 32.0, 16.0, 75, true, col);

    try std.testing.expect(rend.vertexSlice().len > 0 or rend.sdfRectSlice().len > 0);
}
