const std = @import("std");
const ziui = @import("ziui");
const style = ziui.style;

pub const max_path_len: usize = 512;
pub const max_wallpaper_files: usize = 32;
pub const max_output_configs: usize = 8;

pub const OutputDisplayConfig = struct {
    name_buf: [64]u8 = @splat(0),
    name_len: u8 = 0,
    enabled: bool = true,
    x: i32 = 0,
    y: i32 = 0,
    scale: f32 = 1.0,

    pub fn nameSlice(self: *const OutputDisplayConfig) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn setName(self: *OutputDisplayConfig, name: []const u8) void {
        const n = @min(name.len, self.name_buf.len - 1);
        @memcpy(self.name_buf[0..n], name[0..n]);
        self.name_buf[n] = 0;
        self.name_len = @intCast(n);
    }

    pub fn eql(a: OutputDisplayConfig, b: OutputDisplayConfig) bool {
        return std.mem.eql(u8, a.nameSlice(), b.nameSlice()) and
            a.enabled == b.enabled and
            a.x == b.x and
            a.y == b.y and
            @abs(a.scale - b.scale) <= 0.005;
    }
};

pub const WallpaperMode = enum {
    solid,
    image,
};

pub const WallpaperFit = enum {
    cover,
    contain,
    stretch,
    center,
};

pub const PresetColor = struct {
    name: []const u8,
    rgb: u32, // 0x00RRGGBB
};

pub const preset_colors = [_]PresetColor{
    .{ .name = "Slate", .rgb = 0x10141C },
    .{ .name = "Midnight", .rgb = 0x0B132B },
    .{ .name = "Forest", .rgb = 0x12221D },
    .{ .name = "Charcoal", .rgb = 0x1C1B1A },
    .{ .name = "Steel", .rgb = 0x1E293B },
    .{ .name = "Paper", .rgb = 0xE6EBF2 },
};

pub const preset_accents = [_]PresetColor{
    .{ .name = "Default", .rgb = 0x000000 },
    .{ .name = "Blue", .rgb = 0x2563EB },
    .{ .name = "Indigo", .rgb = 0x6366F1 },
    .{ .name = "Teal", .rgb = 0x0D9488 },
    .{ .name = "Green", .rgb = 0x16A34A },
    .{ .name = "Amber", .rgb = 0xD97706 },
    .{ .name = "Rose", .rgb = 0xE11D48 },
};

pub const WallpaperConfig = struct {
    theme_mode: style.ThemeMode = .dark,
    /// Custom theme accent color (`0` = default theme blue; otherwise `0x00RRGGBB`).
    accent_color: u32 = 0,
    mode: WallpaperMode = .solid,
    fit: WallpaperFit = .cover,
    /// Explicit solid/fallback color (`0x00RRGGBB`). When `use_theme_color` is true, follows active theme.
    color: u32 = 0x10141C,
    use_theme_color: bool = true,
    path_buf: [max_path_len]u8 = @splat(0),
    path_len: usize = 0,
    taskbar_height: i32 = 40,
    popup_fade_ms: i32 = 240,
    window_anim_ms: i32 = 180,
    /// Display scale (`0.0` = Auto / keep compositor default; otherwise clamped to `[1.0, 3.0]`).
    display_scale: f32 = 0.0,
    output_cfgs: [max_output_configs]OutputDisplayConfig = @splat(.{}),
    output_cfg_count: usize = 0,
    icon_theme_buf: [64]u8 = @splat(0),
    icon_theme_len: usize = 0,
    // Input device settings (applied via river-libinput-config-v1 & river-input-management-v1)
    input_tap_to_click: bool = true,
    input_natural_scroll: bool = true,
    input_dwt: bool = true,
    input_accel_flat: bool = false,
    input_pointer_accel: f32 = 0.0,
    input_kb_repeat_rate: i32 = 35,
    input_kb_repeat_delay: i32 = 300,
    // Power & idle settings (seconds; 0 = Never / disabled)
    power_lock_sec: i32 = 300,
    power_screen_off_sec: i32 = 600,
    power_lock_before_sleep: bool = true,

    pub fn pathSlice(self: *const WallpaperConfig) []const u8 {
        return self.path_buf[0..self.path_len];
    }

    pub fn setPath(self: *WallpaperConfig, path: []const u8) void {
        const n = @min(path.len, self.path_buf.len);
        @memcpy(self.path_buf[0..n], path[0..n]);
        self.path_len = n;
    }

    pub fn iconThemeSlice(self: *const WallpaperConfig) []const u8 {
        return self.icon_theme_buf[0..self.icon_theme_len];
    }

    pub fn setIconTheme(self: *WallpaperConfig, theme_name: []const u8) void {
        const trimmed = std.mem.trim(u8, theme_name, " \t");
        if (trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "auto")) {
            self.icon_theme_len = 0;
            return;
        }
        const n = @min(trimmed.len, self.icon_theme_buf.len);
        @memcpy(self.icon_theme_buf[0..n], trimmed[0..n]);
        self.icon_theme_len = n;
    }

    pub fn effectiveRgb(self: *const WallpaperConfig, theme_mode: style.ThemeMode) u32 {
        if (!self.use_theme_color) return self.color & 0x00FFFFFF;
        return switch (theme_mode) {
            .dark => 0x10141C,
            .light => 0xE6EBF2,
        };
    }

    pub fn upsertOutputConfig(self: *WallpaperConfig, name: []const u8, enabled: bool, x: i32, y: i32, scale: f32) void {
        const trimmed = std.mem.trim(u8, name, " \t");
        if (trimmed.len == 0) return;
        const clamped_sc = std.math.clamp(scale, 1.0, 3.0);
        for (self.output_cfgs[0..self.output_cfg_count]) |*oc| {
            if (std.mem.eql(u8, oc.nameSlice(), trimmed)) {
                oc.enabled = enabled;
                oc.x = x;
                oc.y = y;
                oc.scale = clamped_sc;
                return;
            }
        }
        if (self.output_cfg_count >= max_output_configs) return;
        var entry: OutputDisplayConfig = .{
            .enabled = enabled,
            .x = x,
            .y = y,
            .scale = clamped_sc,
        };
        entry.setName(trimmed);
        self.output_cfgs[self.output_cfg_count] = entry;
        self.output_cfg_count += 1;
    }

    pub fn outputConfigsEqual(self: *const WallpaperConfig, other: *const WallpaperConfig) bool {
        if (self.output_cfg_count != other.output_cfg_count) return false;
        for (0..self.output_cfg_count) |i| {
            if (!self.output_cfgs[i].eql(other.output_cfgs[i])) return false;
        }
        return true;
    }

    pub fn inputConfigsEqual(self: *const WallpaperConfig, other: *const WallpaperConfig) bool {
        return self.input_tap_to_click == other.input_tap_to_click and
            self.input_natural_scroll == other.input_natural_scroll and
            self.input_dwt == other.input_dwt and
            self.input_accel_flat == other.input_accel_flat and
            @abs(self.input_pointer_accel - other.input_pointer_accel) < 0.005 and
            self.input_kb_repeat_rate == other.input_kb_repeat_rate and
            self.input_kb_repeat_delay == other.input_kb_repeat_delay;
    }

    pub fn powerConfigsEqual(self: *const WallpaperConfig, other: *const WallpaperConfig) bool {
        return self.power_lock_sec == other.power_lock_sec and
            self.power_screen_off_sec == other.power_screen_off_sec and
            self.power_lock_before_sleep == other.power_lock_before_sleep;
    }
};

pub const WallpaperEntry = struct {
    name_buf: [96]u8 = @splat(0),
    name_len: u8 = 0,
    path_buf: [max_path_len]u8 = @splat(0),
    path_len: u16 = 0,

    pub fn nameSlice(self: *const WallpaperEntry) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn pathSlice(self: *const WallpaperEntry) []const u8 {
        return self.path_buf[0..self.path_len];
    }
};

pub const WallpaperCatalog = struct {
    items: [max_wallpaper_files]WallpaperEntry = @splat(.{}),
    count: usize = 0,

    pub fn slice(self: *const WallpaperCatalog) []const WallpaperEntry {
        return self.items[0..self.count];
    }

    pub fn clear(self: *WallpaperCatalog) void {
        self.count = 0;
    }

    pub fn addFile(self: *WallpaperCatalog, full_path: []const u8) void {
        if (self.count >= max_wallpaper_files) return;
        if (!isSupportedImageExt(full_path)) return;
        for (self.items[0..self.count]) |*existing| {
            if (std.mem.eql(u8, existing.pathSlice(), full_path)) return;
        }
        var e: WallpaperEntry = .{};
        const pl = @min(full_path.len, e.path_buf.len);
        @memcpy(e.path_buf[0..pl], full_path[0..pl]);
        e.path_len = @intCast(pl);

        const base = std.Io.Dir.path.basename(full_path);
        const nl = @min(base.len, e.name_buf.len);
        @memcpy(e.name_buf[0..nl], base[0..nl]);
        e.name_len = @intCast(nl);

        self.items[self.count] = e;
        self.count += 1;
    }

    pub fn sortByName(self: *WallpaperCatalog) void {
        const Less = struct {
            fn lessThan(_: void, a: WallpaperEntry, b: WallpaperEntry) bool {
                return std.ascii.orderIgnoreCase(a.nameSlice(), b.nameSlice()) == .lt;
            }
        };
        std.mem.sort(WallpaperEntry, self.items[0..self.count], {}, Less.lessThan);
    }
};

pub fn isSupportedImageExt(path: []const u8) bool {
    const ext = std.Io.Dir.path.extension(path);
    if (ext.len < 4 or ext.len > 5) return false;
    return std.ascii.eqlIgnoreCase(ext, ".png") or
        std.ascii.eqlIgnoreCase(ext, ".jpg") or
        std.ascii.eqlIgnoreCase(ext, ".jpeg") or
        std.ascii.eqlIgnoreCase(ext, ".bmp") or
        std.ascii.eqlIgnoreCase(ext, ".qoi");
}

pub fn parseConfig(text: []const u8) WallpaperConfig {
    var cfg: WallpaperConfig = .{};
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        const eq = std.mem.findScalar(u8, line, '=') orelse continue;
        const k = std.mem.trim(u8, line[0..eq], " \t");
        const v = std.mem.trim(u8, line[eq + 1 ..], " \t");

        if (std.mem.eql(u8, k, "theme.mode")) {
            if (std.mem.eql(u8, v, "light")) {
                cfg.theme_mode = .light;
            } else if (std.mem.eql(u8, v, "dark")) {
                cfg.theme_mode = .dark;
            }
        } else if (std.mem.eql(u8, k, "theme.accent")) {
            if (std.ascii.eqlIgnoreCase(v, "default") or std.ascii.eqlIgnoreCase(v, "auto")) {
                cfg.accent_color = 0;
            } else {
                const hex_str = if (v.len > 0 and v[0] == '#') v[1..] else v;
                if (std.fmt.parseInt(u32, hex_str, 16)) |parsed| {
                    cfg.accent_color = parsed & 0x00FFFFFF;
                } else |_| {}
            }
        } else if (std.mem.eql(u8, k, "wallpaper.mode")) {
            if (std.mem.eql(u8, v, "image")) {
                cfg.mode = .image;
            } else if (std.mem.eql(u8, v, "solid")) {
                cfg.mode = .solid;
            }
        } else if (std.mem.eql(u8, k, "wallpaper.fit")) {
            if (std.mem.eql(u8, v, "cover")) {
                cfg.fit = .cover;
            } else if (std.mem.eql(u8, v, "contain")) {
                cfg.fit = .contain;
            } else if (std.mem.eql(u8, v, "stretch")) {
                cfg.fit = .stretch;
            } else if (std.mem.eql(u8, v, "center")) {
                cfg.fit = .center;
            }
        } else if (std.mem.eql(u8, k, "wallpaper.path")) {
            cfg.setPath(v);
        } else if (std.mem.eql(u8, k, "wallpaper.color")) {
            if (std.mem.eql(u8, v, "theme")) {
                cfg.use_theme_color = true;
            } else {
                const hex_str = if (v.len > 0 and v[0] == '#') v[1..] else v;
                if (std.fmt.parseInt(u32, hex_str, 16)) |parsed| {
                    cfg.color = parsed & 0x00FFFFFF;
                    cfg.use_theme_color = false;
                } else |_| {}
            }
        } else if (std.mem.eql(u8, k, "desktop.taskbar_height")) {
            if (std.fmt.parseInt(i32, v, 10)) |h| {
                cfg.taskbar_height = std.math.clamp(h, 32, 52);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "desktop.popup_fade_ms")) {
            if (std.fmt.parseInt(i32, v, 10)) |ms| {
                cfg.popup_fade_ms = std.math.clamp(ms, 0, 500);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "desktop.window_anim_ms")) {
            if (std.fmt.parseInt(i32, v, 10)) |ms| {
                cfg.window_anim_ms = std.math.clamp(ms, 0, 350);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "desktop.icon_theme")) {
            cfg.setIconTheme(v);
        } else if (std.mem.eql(u8, k, "desktop.display_scale")) {
            if (std.ascii.eqlIgnoreCase(v, "auto")) {
                cfg.display_scale = 0.0;
            } else if (std.fmt.parseFloat(f32, v)) |sc| {
                cfg.display_scale = if (sc >= 1.0) std.math.clamp(sc, 1.0, 3.0) else 0.0;
            } else |_| {}
        } else if (std.mem.eql(u8, k, "input.tap_to_click")) {
            cfg.input_tap_to_click = !(std.ascii.eqlIgnoreCase(v, "false") or std.mem.eql(u8, v, "0"));
        } else if (std.mem.eql(u8, k, "input.natural_scroll")) {
            cfg.input_natural_scroll = !(std.ascii.eqlIgnoreCase(v, "false") or std.mem.eql(u8, v, "0"));
        } else if (std.mem.eql(u8, k, "input.disable_while_typing")) {
            cfg.input_dwt = !(std.ascii.eqlIgnoreCase(v, "false") or std.mem.eql(u8, v, "0"));
        } else if (std.mem.eql(u8, k, "input.accel_profile")) {
            cfg.input_accel_flat = std.ascii.eqlIgnoreCase(v, "flat");
        } else if (std.mem.eql(u8, k, "input.pointer_accel")) {
            if (std.fmt.parseFloat(f32, v)) |a| {
                cfg.input_pointer_accel = std.math.clamp(a, -1.0, 1.0);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "input.kb_repeat_rate")) {
            if (std.fmt.parseInt(i32, v, 10)) |r| {
                cfg.input_kb_repeat_rate = std.math.clamp(r, 10, 80);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "input.kb_repeat_delay")) {
            if (std.fmt.parseInt(i32, v, 10)) |d| {
                cfg.input_kb_repeat_delay = std.math.clamp(d, 150, 800);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "power.lock_sec")) {
            if (std.fmt.parseInt(i32, v, 10)) |s| {
                cfg.power_lock_sec = std.math.clamp(s, 0, 7200);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "power.screen_off_sec")) {
            if (std.fmt.parseInt(i32, v, 10)) |s| {
                cfg.power_screen_off_sec = std.math.clamp(s, 0, 7200);
            } else |_| {}
        } else if (std.mem.eql(u8, k, "power.lock_before_sleep")) {
            cfg.power_lock_before_sleep = !(std.ascii.eqlIgnoreCase(v, "false") or std.mem.eql(u8, v, "0"));
        } else if (std.mem.startsWith(u8, k, "display.")) {
            const out_name = k["display.".len..];
            var parts = std.mem.splitScalar(u8, v, ',');
            const p_en = std.mem.trim(u8, parts.next() orelse "", " \t");
            const p_x = std.mem.trim(u8, parts.next() orelse "", " \t");
            const p_y = std.mem.trim(u8, parts.next() orelse "", " \t");
            const p_sc = std.mem.trim(u8, parts.next() orelse "", " \t");
            if (out_name.len > 0 and p_en.len > 0 and p_x.len > 0 and p_y.len > 0 and p_sc.len > 0) {
                const enabled = !std.ascii.eqlIgnoreCase(p_en, "disabled") and !std.mem.eql(u8, p_en, "0");
                const ox = std.fmt.parseInt(i32, p_x, 10) catch 0;
                const oy = std.fmt.parseInt(i32, p_y, 10) catch 0;
                const osc = std.fmt.parseFloat(f32, p_sc) catch 1.0;
                cfg.upsertOutputConfig(out_name, enabled, ox, oy, osc);
            }
        }
    }
    return cfg;
}

pub fn formatConfig(cfg: *const WallpaperConfig, out_buf: []u8) []const u8 {
    var col_buf: [16]u8 = undefined;
    const col_txt = if (cfg.use_theme_color)
        "theme"
    else
        style.formatLabel(&col_buf, "#{x:0>6}", .{cfg.color & 0x00FFFFFF}, "#10141c");
    var acc_buf: [16]u8 = undefined;
    const acc_txt = if (cfg.accent_color == 0)
        "default"
    else
        style.formatLabel(&acc_buf, "#{x:0>6}", .{cfg.accent_color & 0x00FFFFFF}, "default");
    const icon_theme = if (cfg.icon_theme_len > 0) cfg.iconThemeSlice() else "auto";
    var scale_buf: [16]u8 = undefined;
    const scale_txt = if (cfg.display_scale >= 1.0)
        style.formatLabel(&scale_buf, "{d:.2}", .{std.math.clamp(cfg.display_scale, 1.0, 3.0)}, "1.00")
    else
        "auto";

    const head = style.formatLabel(
        out_buf,
        "theme.mode={s}\ntheme.accent={s}\nwallpaper.mode={s}\nwallpaper.fit={s}\nwallpaper.color={s}\nwallpaper.path={s}\ndesktop.taskbar_height={d}\ndesktop.popup_fade_ms={d}\ndesktop.window_anim_ms={d}\ndesktop.icon_theme={s}\ndesktop.display_scale={s}\ninput.tap_to_click={s}\ninput.natural_scroll={s}\ninput.disable_while_typing={s}\ninput.accel_profile={s}\ninput.pointer_accel={d:.2}\ninput.kb_repeat_rate={d}\ninput.kb_repeat_delay={d}\npower.lock_sec={d}\npower.screen_off_sec={d}\npower.lock_before_sleep={s}\n",
        .{
            @tagName(cfg.theme_mode),
            acc_txt,
            @tagName(cfg.mode),
            @tagName(cfg.fit),
            col_txt,
            cfg.pathSlice(),
            std.math.clamp(cfg.taskbar_height, 32, 52),
            std.math.clamp(cfg.popup_fade_ms, 0, 500),
            std.math.clamp(cfg.window_anim_ms, 0, 350),
            icon_theme,
            scale_txt,
            if (cfg.input_tap_to_click) "true" else "false",
            if (cfg.input_natural_scroll) "true" else "false",
            if (cfg.input_dwt) "true" else "false",
            if (cfg.input_accel_flat) "flat" else "adaptive",
            std.math.clamp(cfg.input_pointer_accel, -1.0, 1.0),
            std.math.clamp(cfg.input_kb_repeat_rate, 10, 80),
            std.math.clamp(cfg.input_kb_repeat_delay, 150, 800),
            std.math.clamp(cfg.power_lock_sec, 0, 7200),
            std.math.clamp(cfg.power_screen_off_sec, 0, 7200),
            if (cfg.power_lock_before_sleep) "true" else "false",
        },
        "",
    );
    var len: usize = head.len;
    for (cfg.output_cfgs[0..cfg.output_cfg_count]) |oc| {
        if (len >= out_buf.len) break;
        const line = style.formatLabel(
            out_buf[len..],
            "display.{s}={s},{d},{d},{d:.2}\n",
            .{
                oc.nameSlice(),
                if (oc.enabled) "enabled" else "disabled",
                oc.x,
                oc.y,
                std.math.clamp(oc.scale, 1.0, 3.0),
            },
            "",
        );
        len += line.len;
    }
    return out_buf[0..len];
}

pub fn expandUserPath(raw_path: []const u8, home_dir: []const u8, out_buf: []u8) []const u8 {
    if (raw_path.len >= 2 and raw_path[0] == '~' and raw_path[1] == '/' and home_dir.len > 0) {
        return style.formatLabel(out_buf, "{s}{s}", .{ home_dir, raw_path[1..] }, raw_path);
    }
    const n = @min(raw_path.len, out_buf.len);
    @memcpy(out_buf[0..n], raw_path[0..n]);
    return out_buf[0..n];
}

/// Scales/positions an RGBA8 source image into a destination little-endian XRGB8888 (`[B, G, R, 0xFF]`) buffer.
/// Supports `cover`, `contain`, `stretch`, and `center` modes with bilinear filtering.
pub fn renderRgbaToXrgb(
    src_rgba: []const u8,
    src_w: usize,
    src_h: usize,
    dst_w: usize,
    dst_h: usize,
    fit: WallpaperFit,
    bg_rgb: u32,
    out_xrgb: []u8,
) void {
    if (dst_w == 0 or dst_h == 0) return;
    const dst_bytes = dst_w * dst_h * 4;
    if (out_xrgb.len < dst_bytes) return;

    const bg_r: u8 = @intCast((bg_rgb >> 16) & 0xFF);
    const bg_g: u8 = @intCast((bg_rgb >> 8) & 0xFF);
    const bg_b: u8 = @intCast(bg_rgb & 0xFF);

    if (src_w == 0 or src_h == 0 or src_rgba.len < src_w * src_h * 4) {
        var i: usize = 0;
        while (i < dst_bytes) : (i += 4) {
            out_xrgb[i + 0] = bg_b;
            out_xrgb[i + 1] = bg_g;
            out_xrgb[i + 2] = bg_r;
            out_xrgb[i + 3] = 0xFF;
        }
        return;
    }

    const sw_f: f32 = @floatFromInt(src_w);
    const sh_f: f32 = @floatFromInt(src_h);
    const dw_f: f32 = @floatFromInt(dst_w);
    const dh_f: f32 = @floatFromInt(dst_h);

    var scale_x: f32 = 1.0;
    var scale_y: f32 = 1.0;
    var off_x: f32 = 0.0;
    var off_y: f32 = 0.0;

    switch (fit) {
        .cover => {
            const s = @max(dw_f / sw_f, dh_f / sh_f);
            scale_x = s;
            scale_y = s;
            off_x = (dw_f - sw_f * s) * 0.5;
            off_y = (dh_f - sh_f * s) * 0.5;
        },
        .contain => {
            const s = @min(dw_f / sw_f, dh_f / sh_f);
            scale_x = s;
            scale_y = s;
            off_x = (dw_f - sw_f * s) * 0.5;
            off_y = (dh_f - sh_f * s) * 0.5;
        },
        .stretch => {
            scale_x = dw_f / sw_f;
            scale_y = dh_f / sh_f;
        },
        .center => {
            scale_x = 1.0;
            scale_y = 1.0;
            off_x = (dw_f - sw_f) * 0.5;
            off_y = (dh_f - sh_f) * 0.5;
        },
    }

    const inv_sx = 1.0 / scale_x;
    const inv_sy = 1.0 / scale_y;
    const max_sx = src_w - 1;
    const max_sy = src_h - 1;

    for (0..dst_h) |y| {
        const sy_f = (@as(f32, @floatFromInt(y)) + 0.5 - off_y) * inv_sy - 0.5;
        const row_off = y * dst_w * 4;
        if (sy_f < -0.5 or sy_f > sh_f - 0.5) {
            var x: usize = 0;
            while (x < dst_w) : (x += 1) {
                const p = row_off + x * 4;
                out_xrgb[p + 0] = bg_b;
                out_xrgb[p + 1] = bg_g;
                out_xrgb[p + 2] = bg_r;
                out_xrgb[p + 3] = 0xFF;
            }
            continue;
        }

        const sy_clamped = std.math.clamp(sy_f, 0.0, @as(f32, @floatFromInt(max_sy)));
        const y0: usize = @intFromFloat(@floor(sy_clamped));
        const y1: usize = @min(y0 + 1, max_sy);
        const fy: f32 = sy_clamped - @as(f32, @floatFromInt(y0));
        const wy0: f32 = 1.0 - fy;

        for (0..dst_w) |x| {
            const sx_f = (@as(f32, @floatFromInt(x)) + 0.5 - off_x) * inv_sx - 0.5;
            const p = row_off + x * 4;
            if (sx_f < -0.5 or sx_f > sw_f - 0.5) {
                out_xrgb[p + 0] = bg_b;
                out_xrgb[p + 1] = bg_g;
                out_xrgb[p + 2] = bg_r;
                out_xrgb[p + 3] = 0xFF;
                continue;
            }

            const sx_clamped = std.math.clamp(sx_f, 0.0, @as(f32, @floatFromInt(max_sx)));
            const x0: usize = @intFromFloat(@floor(sx_clamped));
            const x1: usize = @min(x0 + 1, max_sx);
            const fx: f32 = sx_clamped - @as(f32, @floatFromInt(x0));
            const wx0: f32 = 1.0 - fx;

            const p00 = (y0 * src_w + x0) * 4;
            const p10 = (y0 * src_w + x1) * 4;
            const p01 = (y1 * src_w + x0) * 4;
            const p11 = (y1 * src_w + x1) * 4;

            const w00 = wx0 * wy0;
            const w10 = fx * wy0;
            const w01 = wx0 * fy;
            const w11 = fx * fy;

            const r_f = @as(f32, @floatFromInt(src_rgba[p00 + 0])) * w00 +
                @as(f32, @floatFromInt(src_rgba[p10 + 0])) * w10 +
                @as(f32, @floatFromInt(src_rgba[p01 + 0])) * w01 +
                @as(f32, @floatFromInt(src_rgba[p11 + 0])) * w11;
            const g_f = @as(f32, @floatFromInt(src_rgba[p00 + 1])) * w00 +
                @as(f32, @floatFromInt(src_rgba[p10 + 1])) * w10 +
                @as(f32, @floatFromInt(src_rgba[p01 + 1])) * w01 +
                @as(f32, @floatFromInt(src_rgba[p11 + 1])) * w11;
            const b_f = @as(f32, @floatFromInt(src_rgba[p00 + 2])) * w00 +
                @as(f32, @floatFromInt(src_rgba[p10 + 2])) * w10 +
                @as(f32, @floatFromInt(src_rgba[p01 + 2])) * w01 +
                @as(f32, @floatFromInt(src_rgba[p11 + 2])) * w11;
            const a_f = (@as(f32, @floatFromInt(src_rgba[p00 + 3])) * w00 +
                @as(f32, @floatFromInt(src_rgba[p10 + 3])) * w10 +
                @as(f32, @floatFromInt(src_rgba[p01 + 3])) * w01 +
                @as(f32, @floatFromInt(src_rgba[p11 + 3])) * w11) * (1.0 / 255.0);

            const inv_a = 1.0 - a_f;
            const out_r: u8 = @intFromFloat(std.math.clamp(r_f * a_f + @as(f32, @floatFromInt(bg_r)) * inv_a + 0.5, 0.0, 255.0));
            const out_g: u8 = @intFromFloat(std.math.clamp(g_f * a_f + @as(f32, @floatFromInt(bg_g)) * inv_a + 0.5, 0.0, 255.0));
            const out_b: u8 = @intFromFloat(std.math.clamp(b_f * a_f + @as(f32, @floatFromInt(bg_b)) * inv_a + 0.5, 0.0, 255.0));

            out_xrgb[p + 0] = out_b;
            out_xrgb[p + 1] = out_g;
            out_xrgb[p + 2] = out_r;
            out_xrgb[p + 3] = 0xFF;
        }
    }
}

test "parseConfig and formatConfig round-trip wallpaper settings" {
    const raw =
        \\# desktop config
        \\theme.mode = light
        \\wallpaper.mode = image
        \\wallpaper.fit = contain
        \\wallpaper.color = #1e293b
        \\wallpaper.path = ~/Pictures/Wallpapers/mountain.png
    ;
    const cfg = parseConfig(raw);
    try std.testing.expectEqual(style.ThemeMode.light, cfg.theme_mode);
    try std.testing.expectEqual(WallpaperMode.image, cfg.mode);
    try std.testing.expectEqual(WallpaperFit.contain, cfg.fit);
    try std.testing.expect(!cfg.use_theme_color);
    try std.testing.expectEqual(@as(u32, 0x1E293B), cfg.color);
    try std.testing.expectEqualStrings("~/Pictures/Wallpapers/mountain.png", cfg.pathSlice());

    var buf: [1024]u8 = undefined;
    const formatted = formatConfig(&cfg, &buf);
    const reparsed = parseConfig(formatted);
    try std.testing.expectEqual(cfg.theme_mode, reparsed.theme_mode);
    try std.testing.expectEqual(cfg.mode, reparsed.mode);
    try std.testing.expectEqual(cfg.fit, reparsed.fit);
    try std.testing.expectEqual(cfg.color, reparsed.color);
    try std.testing.expectEqualStrings(cfg.pathSlice(), reparsed.pathSlice());
}

test "renderRgbaToXrgb converts RGBA to little-endian BGRX and applies contain letterboxing" {
    // 2x1 opaque red pixel source
    const src = [_]u8{
        255, 0, 0, 255,
        255, 0, 0, 255,
    };
    var dst: [4 * 4 * 4]u8 = undefined;
    renderRgbaToXrgb(&src, 2, 1, 4, 4, .contain, 0x001122, &dst);

    // Top row is letterbox background (BGRX: 0x22, 0x11, 0x00, 0xFF)
    try std.testing.expectEqual(@as(u8, 0x22), dst[0]);
    try std.testing.expectEqual(@as(u8, 0x11), dst[1]);
    try std.testing.expectEqual(@as(u8, 0x00), dst[2]);
    try std.testing.expectEqual(@as(u8, 0xFF), dst[3]);

    // Middle row (y = 1) is red (BGRX: 0x00, 0x00, 0xFF, 0xFF)
    const mid = 1 * 4 * 4;
    try std.testing.expectEqual(@as(u8, 0x00), dst[mid + 0]);
    try std.testing.expectEqual(@as(u8, 0x00), dst[mid + 1]);
    try std.testing.expectEqual(@as(u8, 0xFF), dst[mid + 2]);
    try std.testing.expectEqual(@as(u8, 0xFF), dst[mid + 3]);
}

test "parseConfig and formatConfig roundtrip input.* settings with clamping" {
    const raw =
        \\input.tap_to_click=false
        \\input.natural_scroll=0
        \\input.disable_while_typing=true
        \\input.accel_profile=flat
        \\input.pointer_accel=-2.50
        \\input.kb_repeat_rate=999
        \\input.kb_repeat_delay=50
    ;
    const cfg = parseConfig(raw);
    try std.testing.expect(!cfg.input_tap_to_click);
    try std.testing.expect(!cfg.input_natural_scroll);
    try std.testing.expect(cfg.input_dwt);
    try std.testing.expect(cfg.input_accel_flat);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), cfg.input_pointer_accel, 0.001);
    try std.testing.expectEqual(@as(i32, 80), cfg.input_kb_repeat_rate);
    try std.testing.expectEqual(@as(i32, 150), cfg.input_kb_repeat_delay);

    var buf: [1024]u8 = undefined;
    const formatted = formatConfig(&cfg, &buf);
    const reparsed = parseConfig(formatted);
    try std.testing.expect(cfg.inputConfigsEqual(&reparsed));
}

test "parseConfig and formatConfig roundtrip power.* settings with clamping" {
    const raw =
        \\power.lock_sec=180
        \\power.screen_off_sec=99999
        \\power.lock_before_sleep=false
    ;
    const cfg = parseConfig(raw);
    try std.testing.expectEqual(@as(i32, 180), cfg.power_lock_sec);
    try std.testing.expectEqual(@as(i32, 7200), cfg.power_screen_off_sec);
    try std.testing.expect(!cfg.power_lock_before_sleep);

    var buf: [1024]u8 = undefined;
    const formatted = formatConfig(&cfg, &buf);
    const reparsed = parseConfig(formatted);
    try std.testing.expect(cfg.powerConfigsEqual(&reparsed));
}
