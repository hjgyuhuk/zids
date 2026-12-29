const std = @import("std");
const math = std.math;

pub const UiState = enum {
    init,
    input,
    verifying,
    fail,
};

pub const Palette = struct {
    bg: u24,
    input_border: u24,
    fail_border: u24,
};

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
};

pub const DrawParams = struct {
    width: u31,
    height: u31,
    scale: u31,
    state: UiState,
    dot_count: usize,
    palette: Palette,
};

const box_logical_w: u31 = 320;
const box_logical_h: u31 = 48;
const box_logical_radius: f32 = 12.0;
const box_logical_border: f32 = 2.0;
const box_logical_pad_x: f32 = 16.0;
const dot_logical_radius: f32 = 4.0;
const dot_logical_step: f32 = 12.0;
const cursor_logical_w: f32 = 2.0;
const cursor_logical_h: f32 = 20.0;
const username_gap_logical: i32 = 16;
const glyph_w: i32 = 5;
const glyph_h: i32 = 7;
const glyph_advance: i32 = 6;

pub fn fillBackground(pixels: []u32, bg: u24) void {
    @memset(pixels, packXrgb(bg));
}

/// Renders the username centered above the input box using a built-in 5x7 ASCII bitmap font.
pub fn renderUsername(
    pixels: []u32,
    width: u31,
    height: u31,
    scale: u31,
    username: []const u8,
    bg_rgb: u24,
) void {
    if (username.len == 0) return;

    const s: i32 = @intCast(@max(1, scale));
    const w_i: i32 = @intCast(width);
    const h_i: i32 = @intCast(height);
    const box_h = @min(@as(i32, @intCast(box_logical_h)) * s, @max(1, h_i - 8 * s));
    const box_top = @divFloor(h_i - box_h, 2);

    const px_scale: i32 = 2 * s;
    const text_h = glyph_h * px_scale;
    const base_y = box_top - username_gap_logical * s - text_h;
    if (base_y < 0) return;

    const max_chars_i = @divFloor(@max(0, w_i - 32 * s), glyph_advance * px_scale);
    if (max_chars_i <= 0) return;
    const draw_len: usize = @min(username.len, @as(usize, @intCast(max_chars_i)));
    const text_w: i32 = @as(i32, @intCast(draw_len)) * glyph_advance * px_scale - px_scale;
    const start_x = @divFloor(w_i - text_w, 2);

    const dark_bg = isDark(bg_rgb);
    const fg_rgb: u24 = if (dark_bg) 0xe8ecf2 else 0x1a1d24;
    const text_rgb = blendRgb(bg_rgb, fg_rgb, 0.85);

    for (username[0..draw_len], 0..) |ch, idx| {
        const glyph = glyphFor(ch);
        const gx = start_x + @as(i32, @intCast(idx)) * glyph_advance * px_scale;
        for (0..@as(usize, @intCast(glyph_h))) |row_idx| {
            const bits = glyph[row_idx];
            if (bits == 0) continue;
            for (0..@as(usize, @intCast(glyph_w))) |col_idx| {
                const mask: u5 = @as(u5, 1) << @intCast(4 - col_idx);
                if ((bits & mask) != 0) {
                    fillRect(
                        pixels,
                        width,
                        height,
                        gx + @as(i32, @intCast(col_idx)) * px_scale,
                        base_y + @as(i32, @intCast(row_idx)) * px_scale,
                        px_scale,
                        px_scale,
                        text_rgb,
                    );
                }
            }
        }
    }
}

/// Computes the physical pixel bounding rect of the centered input box (with AA margin).
pub fn inputBoxBounds(width: u31, height: u31, scale: u31) Rect {
    const s = @max(1, scale);
    const w_i: i32 = @intCast(width);
    const h_i: i32 = @intCast(height);
    const margin_x: i32 = @intCast(@min(width, 32 * s));
    const max_w = @max(1, w_i - margin_x);
    const box_w = @min(@as(i32, @intCast(box_logical_w * s)), max_w);
    const box_h = @min(@as(i32, @intCast(box_logical_h * s)), @max(1, h_i - @as(i32, @intCast(8 * s))));

    const pad: i32 = @intCast(4 * s);
    const x0 = @max(0, @divFloor(w_i - box_w, 2) - pad);
    const y0 = @max(0, @divFloor(h_i - box_h, 2) - pad);
    const x1 = @min(w_i, x0 + box_w + pad * 2);
    const y1 = @min(h_i, y0 + box_h + pad * 2);
    return .{
        .x = x0,
        .y = y0,
        .width = @max(0, x1 - x0),
        .height = @max(0, y1 - y0),
    };
}

/// Renders the centered rounded password input box, dots, and cursor into `pixels`.
/// Only modifies pixels inside `inputBoxBounds(params.width, params.height, params.scale)`.
pub fn renderInputBox(pixels: []u32, params: DrawParams) Rect {
    const bounds = inputBoxBounds(params.width, params.height, params.scale);
    if (bounds.width <= 0 or bounds.height <= 0) return bounds;

    const s_f: f32 = @floatFromInt(@max(1, params.scale));
    const w_f: f32 = @floatFromInt(params.width);
    const h_f: f32 = @floatFromInt(params.height);

    const max_w_f = @max(1.0, w_f - 32.0 * s_f);
    const box_w_f = @min(@as(f32, @floatFromInt(box_logical_w)) * s_f, max_w_f);
    const box_h_f = @min(@as(f32, @floatFromInt(box_logical_h)) * s_f, @max(1.0, h_f - 8.0 * s_f));

    const cx = w_f * 0.5;
    const cy = h_f * 0.5;
    const half_w = box_w_f * 0.5;
    const half_h = box_h_f * 0.5;
    const radius = @min(box_logical_radius * s_f, @min(half_w, half_h));
    const border_w = box_logical_border * s_f;

    const bg_rgb = params.palette.bg;
    const dark_bg = isDark(bg_rgb);
    const fill_rgb = if (dark_bg) adjustBrightness(bg_rgb, 18) else adjustBrightness(bg_rgb, -18);
    const idle_border_rgb: u24 = if (dark_bg) 0x3a404c else 0xb6bcc7;
    const fg_rgb: u24 = if (dark_bg) 0xe8ecf2 else 0x1a1d24;

    const border_rgb: u24 = switch (params.state) {
        .init => idle_border_rgb,
        .input => params.palette.input_border,
        .verifying => blendRgb(bg_rgb, params.palette.input_border, 0.55),
        .fail => params.palette.fail_border,
    };

    const dot_rgb: u24 = if (params.state == .verifying)
        blendRgb(fill_rgb, fg_rgb, 0.45)
    else
        fg_rgb;

    const cursor_rgb: u24 = switch (params.state) {
        .init => blendRgb(fill_rgb, fg_rgb, 0.55),
        .input => fg_rgb,
        .verifying => fill_rgb,
        .fail => params.palette.fail_border,
    };

    const stride: usize = params.width;
    const y_start: usize = @intCast(bounds.y);
    const y_end: usize = @intCast(bounds.y + bounds.height);
    const x_start: usize = @intCast(bounds.x);
    const x_end: usize = @intCast(bounds.x + bounds.width);

    // 1. Draw rounded box background + antialiased border.
    for (y_start..y_end) |py| {
        const fy = @as(f32, @floatFromInt(py)) + 0.5 - cy;
        const row = pixels[py * stride ..][0..stride];
        for (x_start..x_end) |px| {
            const fx = @as(f32, @floatFromInt(px)) + 0.5 - cx;
            const d_outer = sdRoundedBox(fx, fy, half_w, half_h, radius);

            if (d_outer >= 0.5) {
                row[px] = packXrgb(bg_rgb);
                continue;
            }

            const outer_cov = clamp01(0.5 - d_outer);
            const d_inner = d_outer + border_w;
            const inner_cov = clamp01(0.5 - d_inner);

            // Composite fill over border, then composite result over bg.
            const box_rgb = blendRgb(border_rgb, fill_rgb, inner_cov);
            const final_rgb = blendRgb(bg_rgb, box_rgb, outer_cov);
            row[px] = packXrgb(final_rgb);
        }
    }

    // 2. Compute dot layout inside the input box.
    const box_left = cx - half_w;
    const pad_x = box_logical_pad_x * s_f;
    const dot_r = dot_logical_radius * s_f;
    const dot_step = dot_logical_step * s_f;
    const cursor_w = cursor_logical_w * s_f;
    const cursor_h = cursor_logical_h * s_f;

    const inner_usable_w = @max(0.0, box_w_f - pad_x * 2.0 - cursor_w - 6.0 * s_f);
    const max_dots: usize = if (inner_usable_w >= dot_r * 2.0)
        @intFromFloat(@floor((inner_usable_w - dot_r * 2.0) / dot_step) + 1.0)
    else
        0;
    const overflowed = params.dot_count > max_dots and max_dots > 0;
    const shown_dots = @min(params.dot_count, max_dots);

    // 3. Draw antialiased password dots.
    // When overflowed, dim the leftmost dot to indicate scrolled content.
    const first_dot_x = box_left + pad_x + dot_r;
    for (0..shown_dots) |i| {
        const dcx = first_dot_x + @as(f32, @floatFromInt(i)) * dot_step;
        const c = if (overflowed and i == 0) blendRgb(fill_rgb, dot_rgb, 0.35) else dot_rgb;
        drawAntialiasedCircle(pixels, params.width, params.height, dcx, cy, dot_r, fill_rgb, c);
    }

    // 4. Draw static vertical cursor (hidden during verification).
    // When overflowed, alternate cursor accent on each keystroke so typing/backspace stays visible.
    if (params.state != .verifying) {
        const cursor_x_f = if (shown_dots == 0)
            box_left + pad_x
        else
            first_dot_x + @as(f32, @floatFromInt(shown_dots - 1)) * dot_step + dot_r + 6.0 * s_f;

        const cx0: i32 = @intFromFloat(@round(cursor_x_f));
        const cw_i: i32 = @max(1, @as(i32, @intFromFloat(@round(cursor_w))));
        const cy0: i32 = @intFromFloat(@round(cy - cursor_h * 0.5));
        const ch_i: i32 = @max(1, @as(i32, @intFromFloat(@round(cursor_h))));

        const effective_cursor_rgb = if (overflowed and params.state == .input and (params.dot_count & 1) == 1)
            params.palette.input_border
        else
            cursor_rgb;

        fillRect(pixels, params.width, params.height, cx0, cy0, cw_i, ch_i, effective_cursor_rgb);
    }

    return bounds;
}

fn drawAntialiasedCircle(
    pixels: []u32,
    width: u31,
    height: u31,
    cx: f32,
    cy: f32,
    radius: f32,
    bg_rgb: u24,
    fg_rgb: u24,
) void {
    const x0_i = @max(0, @as(i32, @intFromFloat(@floor(cx - radius - 1.0))));
    const y0_i = @max(0, @as(i32, @intFromFloat(@floor(cy - radius - 1.0))));
    const x1_i = @min(@as(i32, @intCast(width)), @as(i32, @intFromFloat(@ceil(cx + radius + 1.0))));
    const y1_i = @min(@as(i32, @intCast(height)), @as(i32, @intFromFloat(@ceil(cy + radius + 1.0))));
    if (x0_i >= x1_i or y0_i >= y1_i) return;

    const stride: usize = width;
    const x0: usize = @intCast(x0_i);
    const x1: usize = @intCast(x1_i);
    const y0: usize = @intCast(y0_i);
    const y1: usize = @intCast(y1_i);

    for (y0..y1) |py| {
        const dy = @as(f32, @floatFromInt(py)) + 0.5 - cy;
        const row = pixels[py * stride ..][0..stride];
        for (x0..x1) |px| {
            const dx = @as(f32, @floatFromInt(px)) + 0.5 - cx;
            const dist = @sqrt(dx * dx + dy * dy) - radius;
            if (dist >= 0.5) continue;
            const cov = clamp01(0.5 - dist);
            row[px] = packXrgb(blendRgb(bg_rgb, fg_rgb, cov));
        }
    }
}

fn fillRect(
    pixels: []u32,
    width: u31,
    height: u31,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    rgb: u24,
) void {
    const x0_i = @max(0, x);
    const y0_i = @max(0, y);
    const x1_i = @min(@as(i32, @intCast(width)), x + w);
    const y1_i = @min(@as(i32, @intCast(height)), y + h);
    if (x0_i >= x1_i or y0_i >= y1_i) return;

    const stride: usize = width;
    const x0: usize = @intCast(x0_i);
    const x1: usize = @intCast(x1_i);
    const y0: usize = @intCast(y0_i);
    const y1: usize = @intCast(y1_i);
    const packed_color = packXrgb(rgb);

    for (y0..y1) |py| {
        @memset(pixels[py * stride + x0 .. py * stride + x1], packed_color);
    }
}

fn sdRoundedBox(px: f32, py: f32, half_w: f32, half_h: f32, radius: f32) f32 {
    const qx = @abs(px) - (half_w - radius);
    const qy = @abs(py) - (half_h - radius);
    const ox = @max(qx, 0.0);
    const oy = @max(qy, 0.0);
    return @sqrt(ox * ox + oy * oy) + @min(@max(qx, qy), 0.0) - radius;
}

fn clamp01(v: f32) f32 {
    return math.clamp(v, 0.0, 1.0);
}

fn packXrgb(rgb: u24) u32 {
    return 0xff00_0000 | @as(u32, rgb);
}

fn isDark(rgb: u24) bool {
    const r: u32 = (rgb >> 16) & 0xff;
    const g: u32 = (rgb >> 8) & 0xff;
    const b: u32 = rgb & 0xff;
    // Perceived luminance threshold (~128)
    return (r * 299 + g * 587 + b * 114) < 128_000;
}

fn adjustBrightness(rgb: u24, delta: i16) u24 {
    const r: u24 = @intCast(math.clamp(@as(i16, @intCast((rgb >> 16) & 0xff)) + delta, 0, 255));
    const g: u24 = @intCast(math.clamp(@as(i16, @intCast((rgb >> 8) & 0xff)) + delta, 0, 255));
    const b: u24 = @intCast(math.clamp(@as(i16, @intCast(rgb & 0xff)) + delta, 0, 255));
    return (r << 16) | (g << 8) | b;
}

fn blendRgb(dst: u24, src: u24, alpha: f32) u24 {
    if (alpha <= 0.0) return dst;
    if (alpha >= 1.0) return src;
    const inv = 1.0 - alpha;

    const dr: f32 = @floatFromInt((dst >> 16) & 0xff);
    const dg: f32 = @floatFromInt((dst >> 8) & 0xff);
    const db: f32 = @floatFromInt(dst & 0xff);

    const sr: f32 = @floatFromInt((src >> 16) & 0xff);
    const sg: f32 = @floatFromInt((src >> 8) & 0xff);
    const sb: f32 = @floatFromInt(src & 0xff);

    const r: u24 = @intFromFloat(@round(dr * inv + sr * alpha));
    const g: u24 = @intFromFloat(@round(dg * inv + sg * alpha));
    const b: u24 = @intFromFloat(@round(db * inv + sb * alpha));
    return (r << 16) | (g << 8) | b;
}

fn glyphFor(ch: u8) [7]u5 {
    if (ch < 0x20 or ch > 0x7e) return font_5x7['?' - 0x20];
    return font_5x7[ch - 0x20];
}

// Compact 5x7 ASCII bitmap font (0x20..0x7E), MSB = leftmost pixel.
const font_5x7 = [95][7]u5{
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 }, // ' '
    .{ 0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04 }, // '!'
    .{ 0x0a, 0x0a, 0x00, 0x00, 0x00, 0x00, 0x00 }, // '"'
    .{ 0x0a, 0x1f, 0x0a, 0x0a, 0x1f, 0x0a, 0x00 }, // '#'
    .{ 0x04, 0x0f, 0x14, 0x0e, 0x05, 0x1e, 0x04 }, // '$'
    .{ 0x19, 0x19, 0x02, 0x04, 0x08, 0x13, 0x13 }, // '%'
    .{ 0x0c, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0d }, // '&'
    .{ 0x04, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00 }, // '\''
    .{ 0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02 }, // '('
    .{ 0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08 }, // ')'
    .{ 0x00, 0x04, 0x15, 0x0e, 0x15, 0x04, 0x00 }, // '*'
    .{ 0x00, 0x04, 0x04, 0x1f, 0x04, 0x04, 0x00 }, // '+'
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x08 }, // ','
    .{ 0x00, 0x00, 0x00, 0x1f, 0x00, 0x00, 0x00 }, // '-'
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x0c, 0x0c }, // '.'
    .{ 0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10 }, // '/'
    .{ 0x0e, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0e }, // '0'
    .{ 0x04, 0x0c, 0x04, 0x04, 0x04, 0x04, 0x0e }, // '1'
    .{ 0x0e, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1f }, // '2'
    .{ 0x0e, 0x11, 0x01, 0x06, 0x01, 0x11, 0x0e }, // '3'
    .{ 0x02, 0x06, 0x0a, 0x12, 0x1f, 0x02, 0x02 }, // '4'
    .{ 0x1f, 0x10, 0x1e, 0x01, 0x01, 0x11, 0x0e }, // '5'
    .{ 0x06, 0x08, 0x10, 0x1e, 0x11, 0x11, 0x0e }, // '6'
    .{ 0x1f, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08 }, // '7'
    .{ 0x0e, 0x11, 0x11, 0x0e, 0x11, 0x11, 0x0e }, // '8'
    .{ 0x0e, 0x11, 0x11, 0x0f, 0x01, 0x02, 0x0c }, // '9'
    .{ 0x00, 0x0c, 0x0c, 0x00, 0x0c, 0x0c, 0x00 }, // ':'
    .{ 0x00, 0x0c, 0x0c, 0x00, 0x0c, 0x04, 0x08 }, // ';'
    .{ 0x02, 0x04, 0x08, 0x10, 0x08, 0x04, 0x02 }, // '<'
    .{ 0x00, 0x00, 0x1f, 0x00, 0x1f, 0x00, 0x00 }, // '='
    .{ 0x08, 0x04, 0x02, 0x01, 0x02, 0x04, 0x08 }, // '>'
    .{ 0x0e, 0x11, 0x01, 0x06, 0x04, 0x00, 0x04 }, // '?'
    .{ 0x0e, 0x11, 0x17, 0x15, 0x17, 0x10, 0x0e }, // '@'
    .{ 0x0e, 0x11, 0x11, 0x1f, 0x11, 0x11, 0x11 }, // 'A'
    .{ 0x1e, 0x11, 0x11, 0x1e, 0x11, 0x11, 0x1e }, // 'B'
    .{ 0x0e, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0e }, // 'C'
    .{ 0x1c, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1c }, // 'D'
    .{ 0x1f, 0x10, 0x10, 0x1e, 0x10, 0x10, 0x1f }, // 'E'
    .{ 0x1f, 0x10, 0x10, 0x1e, 0x10, 0x10, 0x10 }, // 'F'
    .{ 0x0e, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0f }, // 'G'
    .{ 0x11, 0x11, 0x11, 0x1f, 0x11, 0x11, 0x11 }, // 'H'
    .{ 0x0e, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0e }, // 'I'
    .{ 0x07, 0x02, 0x02, 0x02, 0x12, 0x12, 0x0c }, // 'J'
    .{ 0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11 }, // 'K'
    .{ 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1f }, // 'L'
    .{ 0x11, 0x1b, 0x15, 0x15, 0x11, 0x11, 0x11 }, // 'M'
    .{ 0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11 }, // 'N'
    .{ 0x0e, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0e }, // 'O'
    .{ 0x1e, 0x11, 0x11, 0x1e, 0x10, 0x10, 0x10 }, // 'P'
    .{ 0x0e, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0d }, // 'Q'
    .{ 0x1e, 0x11, 0x11, 0x1e, 0x14, 0x12, 0x11 }, // 'R'
    .{ 0x0f, 0x10, 0x10, 0x0e, 0x01, 0x01, 0x1e }, // 'S'
    .{ 0x1f, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04 }, // 'T'
    .{ 0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0e }, // 'U'
    .{ 0x11, 0x11, 0x11, 0x11, 0x11, 0x0a, 0x04 }, // 'V'
    .{ 0x11, 0x11, 0x11, 0x15, 0x15, 0x1b, 0x11 }, // 'W'
    .{ 0x11, 0x11, 0x0a, 0x04, 0x0a, 0x11, 0x11 }, // 'X'
    .{ 0x11, 0x11, 0x0a, 0x04, 0x04, 0x04, 0x04 }, // 'Y'
    .{ 0x1f, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1f }, // 'Z'
    .{ 0x0e, 0x08, 0x08, 0x08, 0x08, 0x08, 0x0e }, // '['
    .{ 0x10, 0x08, 0x08, 0x04, 0x02, 0x02, 0x01 }, // '\\'
    .{ 0x0e, 0x02, 0x02, 0x02, 0x02, 0x02, 0x0e }, // ']'
    .{ 0x04, 0x0a, 0x11, 0x00, 0x00, 0x00, 0x00 }, // '^'
    .{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1f }, // '_'
    .{ 0x08, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00 }, // '`'
    .{ 0x00, 0x00, 0x0e, 0x01, 0x0f, 0x11, 0x0f }, // 'a'
    .{ 0x10, 0x10, 0x1e, 0x11, 0x11, 0x11, 0x1e }, // 'b'
    .{ 0x00, 0x00, 0x0e, 0x11, 0x10, 0x11, 0x0e }, // 'c'
    .{ 0x01, 0x01, 0x0f, 0x11, 0x11, 0x11, 0x0f }, // 'd'
    .{ 0x00, 0x00, 0x0e, 0x11, 0x1f, 0x10, 0x0e }, // 'e'
    .{ 0x06, 0x08, 0x1e, 0x08, 0x08, 0x08, 0x08 }, // 'f'
    .{ 0x00, 0x00, 0x0f, 0x11, 0x0f, 0x01, 0x0e }, // 'g'
    .{ 0x10, 0x10, 0x1e, 0x11, 0x11, 0x11, 0x11 }, // 'h'
    .{ 0x04, 0x00, 0x0c, 0x04, 0x04, 0x04, 0x0e }, // 'i'
    .{ 0x02, 0x00, 0x06, 0x02, 0x02, 0x12, 0x0c }, // 'j'
    .{ 0x10, 0x10, 0x12, 0x14, 0x18, 0x14, 0x12 }, // 'k'
    .{ 0x0c, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0e }, // 'l'
    .{ 0x00, 0x00, 0x1a, 0x15, 0x15, 0x15, 0x15 }, // 'm'
    .{ 0x00, 0x00, 0x1e, 0x11, 0x11, 0x11, 0x11 }, // 'n'
    .{ 0x00, 0x00, 0x0e, 0x11, 0x11, 0x11, 0x0e }, // 'o'
    .{ 0x00, 0x00, 0x1e, 0x11, 0x1e, 0x10, 0x10 }, // 'p'
    .{ 0x00, 0x00, 0x0f, 0x11, 0x0f, 0x01, 0x01 }, // 'q'
    .{ 0x00, 0x00, 0x16, 0x19, 0x10, 0x10, 0x10 }, // 'r'
    .{ 0x00, 0x00, 0x0f, 0x10, 0x0e, 0x01, 0x1e }, // 's'
    .{ 0x08, 0x08, 0x1e, 0x08, 0x08, 0x09, 0x06 }, // 't'
    .{ 0x00, 0x00, 0x11, 0x11, 0x11, 0x11, 0x0f }, // 'u'
    .{ 0x00, 0x00, 0x11, 0x11, 0x11, 0x0a, 0x04 }, // 'v'
    .{ 0x00, 0x00, 0x11, 0x11, 0x15, 0x15, 0x0a }, // 'w'
    .{ 0x00, 0x00, 0x11, 0x0a, 0x04, 0x0a, 0x11 }, // 'x'
    .{ 0x00, 0x00, 0x11, 0x11, 0x0f, 0x01, 0x0e }, // 'y'
    .{ 0x00, 0x00, 0x1f, 0x02, 0x04, 0x08, 0x1f }, // 'z'
    .{ 0x02, 0x04, 0x04, 0x08, 0x04, 0x04, 0x02 }, // '{'
    .{ 0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04 }, // '|'
    .{ 0x08, 0x04, 0x04, 0x02, 0x04, 0x04, 0x08 }, // '}'
    .{ 0x00, 0x00, 0x08, 0x15, 0x02, 0x00, 0x00 }, // '~'
};
