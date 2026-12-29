const std = @import("std");
const builtin = @import("builtin");
const ziui = @import("ziui");
const zids = @import("zids");
const zigimg = @import("zigimg");

const icon_atlas = zids.icon_atlas;
const app_registry = zids.app_registry;

const linux_svg_ffi = if (builtin.target.os.tag == .linux) struct {
    extern fn ziui_svg_rasterize_file(
        path: [*:0]const u8,
        target_w: i32,
        target_h: i32,
        current_color_rgba: u32,
        out_rgba: [*]u8,
    ) bool;
} else struct {};

const FailedCache = struct {
    const cap: usize = 512;
    const mask: usize = cap - 1;

    keys: [cap]u64 = @splat(0),
    occupied: [cap]bool = @splat(false),
    count: u32 = 0,

    fn contains(self: *const FailedCache, key: u64) bool {
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx]) return false;
            if (self.keys[idx] == key) return true;
            idx = (idx + 1) & mask;
        }
        return false;
    }

    fn insert(self: *FailedCache, key: u64) void {
        if (self.count >= (cap * 3) / 4) return;
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx] or self.keys[idx] == key) {
                if (!self.occupied[idx]) self.count += 1;
                self.keys[idx] = key;
                self.occupied[idx] = true;
                return;
            }
            idx = (idx + 1) & mask;
        }
    }

    fn clear(self: *FailedCache) void {
        self.occupied = @splat(false);
        self.count = 0;
    }
};

/// On-demand Freedesktop application icon resolver & rasterizer (SVG via PlutoSVG, PNG via zigimg).
/// Populates the shared `IconAtlas` with lazy caching and negative lookup caching.
pub const AppIconLoader = struct {
    user_theme_buf: [64]u8 = undefined,
    user_theme_len: usize = 0,
    home_buf: [256]u8 = undefined,
    home_len: usize = 0,
    symbolic_color_rgba: u32 = 0xF4F4F5FF,
    failed: FailedCache = .{},

    pub fn init(io: std.Io, env_map: *const std.process.Environ.Map) AppIconLoader {
        var self: AppIconLoader = .{};
        if (env_map.get("HOME")) |home| {
            const n = @min(home.len, self.home_buf.len);
            @memcpy(self.home_buf[0..n], home[0..n]);
            self.home_len = n;
        }
        self.detectUserIconTheme(io);
        return self;
    }

    pub fn clearNegativeCache(self: *AppIconLoader) void {
        self.failed.clear();
    }

    /// Updates SVG `currentColor` used for monochrome `-symbolic.svg` icons to match theme contrast.
    pub fn setThemeMode(self: *AppIconLoader, mode: ziui.ThemeMode) void {
        self.symbolic_color_rgba = switch (mode) {
            .dark => 0xF4F4F5FF,
            .light => 0x18181BFF,
        };
        self.failed.clear();
    }

    /// Overrides the preferred icon theme (empty or `"auto"` falls back to GTK/default auto-detection).
    pub fn setPreferredTheme(self: *AppIconLoader, io: std.Io, theme_name: []const u8) void {
        const trimmed = std.mem.trim(u8, theme_name, " \t");
        if (trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "auto")) {
            self.user_theme_len = 0;
            self.detectUserIconTheme(io);
        } else {
            const n = @min(trimmed.len, self.user_theme_buf.len);
            @memcpy(self.user_theme_buf[0..n], trimmed[0..n]);
            self.user_theme_len = n;
        }
        self.failed.clear();
    }

    fn homeSlice(self: *const AppIconLoader) []const u8 {
        return self.home_buf[0..self.home_len];
    }

    fn userThemeSlice(self: *const AppIconLoader) []const u8 {
        return self.user_theme_buf[0..self.user_theme_len];
    }

    fn detectUserIconTheme(self: *AppIconLoader, io: std.Io) void {
        const home = self.homeSlice();
        if (home.len == 0) return;

        const candidates = [_][]const u8{
            ".config/gtk-3.0/settings.ini",
            ".config/gtk-4.0/settings.ini",
        };
        var path_buf: [512]u8 = undefined;
        var file_buf: [4096]u8 = undefined;
        for (candidates) |rel| {
            const path = std.mem.print(&path_buf, "{s}/{s}", .{ home, rel }) catch continue;
            const file = std.Io.Dir.openFileAbsolute(io, path, .{}) catch continue;
            defer file.close(io);
            const n = file.readPositionalAll(io, &file_buf, 0) catch continue;
            var lines = std.mem.splitScalar(u8, file_buf[0..n], '\n');
            while (lines.next()) |raw| {
                const line = std.mem.trim(u8, raw, " \t\r");
                if (std.mem.startsWith(u8, line, "gtk-icon-theme-name")) {
                    const eq = std.mem.findScalar(u8, line, '=') orelse continue;
                    const val = std.mem.trim(u8, line[eq + 1 ..], " \t\"'");
                    if (val.len > 0) {
                        const copy_n = @min(val.len, self.user_theme_buf.len);
                        @memcpy(self.user_theme_buf[0..copy_n], val[0..copy_n]);
                        self.user_theme_len = copy_n;
                        return;
                    }
                }
            }
        }
    }

    /// Computes a stable cache key in the app-icon namespace (top bit set to avoid SNI slot collisions).
    pub fn cacheKey(icon_name: []const u8, px_size: i32) u64 {
        var h: u64 = 0xcbf29ce484222325;
        for (icon_name) |b| {
            h ^= b;
            h *%= 0x100000001b3;
        }
        const sz_u: u64 = @intCast(@max(0, px_size));
        h ^= sz_u;
        h *%= 0x100000001b3;
        return h | 0x8000_0000_0000_0000;
    }

    /// Resolves and rasterizes `icon_name` at `px_size x px_size` into `atlas`, returning its UV region.
    pub fn resolveIcon(
        self: *AppIconLoader,
        io: std.Io,
        allocator: std.mem.Allocator,
        atlas: *icon_atlas.IconAtlas,
        icon_name: []const u8,
        px_size: i32,
    ) ?icon_atlas.IconRegion {
        if (builtin.target.os.tag != .linux) return null;
        const name = std.mem.trim(u8, icon_name, " \t");
        if (name.len == 0 or px_size <= 0 or px_size > 128) return null;

        const key = cacheKey(name, px_size);
        if (atlas.lookup(key)) |reg| return reg;
        if (self.failed.contains(key)) return null;

        var path_buf: [512]u8 = undefined;
        const path_z = self.findIconFile(io, name, &path_buf) orelse {
            self.failed.insert(key);
            return null;
        };
        const path = path_z[0..path_z.len];

        var rgba_stack: [64 * 64 * 4]u8 = undefined;
        const need_bytes: usize = @intCast(px_size * px_size * 4);
        var heap_buf: ?[]u8 = null;
        defer if (heap_buf) |hb| allocator.free(hb);

        const rgba: []u8 = if (need_bytes <= rgba_stack.len)
            rgba_stack[0..need_bytes]
        else blk: {
            const hb = allocator.alloc(u8, need_bytes) catch {
                self.failed.insert(key);
                return null;
            };
            heap_buf = hb;
            break :blk hb;
        };

        const decoded = if (endsWithIgnoreCase(path, ".svg"))
            linux_svg_ffi.ziui_svg_rasterize_file(path_z.ptr, px_size, px_size, self.symbolic_color_rgba, rgba.ptr)
        else
            decodeAndScaleRaster(io, allocator, path, px_size, rgba);

        if (!decoded) {
            self.failed.insert(key);
            return null;
        }

        const reg = atlas.insertRgba(key, px_size, px_size, rgba) orelse {
            self.failed.insert(key);
            return null;
        };
        return reg;
    }

    /// Convenience helper for taskbar window buttons: maps `win_app_id` through `AppRegistry`
    /// and falls back to using `win_app_id` directly as a Freedesktop icon name.
    pub fn resolveWindowIcon(
        self: *AppIconLoader,
        io: std.Io,
        allocator: std.mem.Allocator,
        atlas: *icon_atlas.IconAtlas,
        registry: *const app_registry.AppRegistry,
        win_app_id: []const u8,
        px_size: i32,
    ) ?icon_atlas.IconRegion {
        if (win_app_id.len == 0) return null;
        if (registry.findIconForAppId(win_app_id)) |icon_name| {
            if (self.resolveIcon(io, allocator, atlas, icon_name, px_size)) |reg| return reg;
        }
        return self.resolveIcon(io, allocator, atlas, win_app_id, px_size);
    }

    fn fileExists(io: std.Io, path: []const u8) bool {
        std.Io.Dir.accessAbsolute(io, path, .{}) catch return false;
        return true;
    }

    fn findIconFile(self: *const AppIconLoader, io: std.Io, raw_name: []const u8, out_buf: *[512]u8) ?[:0]const u8 {
        // 1. Absolute path directly specified in `.desktop` `Icon=`
        if (raw_name[0] == '/') {
            if (raw_name.len < out_buf.len and fileExists(io, raw_name)) {
                @memcpy(out_buf[0..raw_name.len], raw_name);
                out_buf[raw_name.len] = 0;
                return out_buf[0..raw_name.len :0];
            }
            return null;
        }

        // Strip stray extension if a `.desktop` wrote `Icon=foo.png` without directory
        var stem = raw_name;
        if (endsWithIgnoreCase(stem, ".png") or endsWithIgnoreCase(stem, ".svg")) {
            stem = stem[0 .. stem.len - 4];
        }
        if (stem.len == 0) return null;

        // Build search base directories
        var user_local_buf: [300]u8 = undefined;
        var user_dot_buf: [300]u8 = undefined;
        var user_flatpak_buf: [320]u8 = undefined;
        var bases: [6][]const u8 = undefined;
        var base_count: usize = 0;

        const home = self.homeSlice();
        if (home.len > 0) {
            if (std.mem.print(&user_local_buf, "{s}/.local/share/icons", .{home})) |p| {
                bases[base_count] = p;
                base_count += 1;
            } else |_| {}
            if (std.mem.print(&user_dot_buf, "{s}/.icons", .{home})) |p| {
                bases[base_count] = p;
                base_count += 1;
            } else |_| {}
            if (std.mem.print(&user_flatpak_buf, "{s}/.local/share/flatpak/exports/share/icons", .{home})) |p| {
                bases[base_count] = p;
                base_count += 1;
            } else |_| {}
        }
        bases[base_count] = "/usr/local/share/icons";
        base_count += 1;
        bases[base_count] = "/usr/share/icons";
        base_count += 1;
        bases[base_count] = "/var/lib/flatpak/exports/share/icons";
        base_count += 1;

        // Theme priority order
        var themes: [6][]const u8 = undefined;
        var theme_count: usize = 0;
        if (self.userThemeSlice().len > 0) {
            themes[theme_count] = self.userThemeSlice();
            theme_count += 1;
        }
        const default_themes = [_][]const u8{ "Papirus", "Papirus-Dark", "Adwaita", "breeze", "hicolor" };
        for (default_themes) |t| {
            var dup = false;
            for (themes[0..theme_count]) |prev| {
                if (std.mem.eql(u8, prev, t)) {
                    dup = true;
                    break;
                }
            }
            if (!dup and theme_count < themes.len) {
                themes[theme_count] = t;
                theme_count += 1;
            }
        }

        const SubSpec = struct { dir: []const u8, ext: []const u8 };
        const subdirs = [_]SubSpec{
            .{ .dir = "scalable/apps", .ext = ".svg" },
            .{ .dir = "48x48/apps", .ext = ".png" },
            .{ .dir = "32x32/apps", .ext = ".png" },
            .{ .dir = "64x64/apps", .ext = ".png" },
            .{ .dir = "24x24/apps", .ext = ".png" },
            .{ .dir = "128x128/apps", .ext = ".png" },
            .{ .dir = "256x256/apps", .ext = ".png" },
            .{ .dir = "scalable/categories", .ext = ".svg" },
            .{ .dir = "scalable/devices", .ext = ".svg" },
            .{ .dir = "scalable/places", .ext = ".svg" },
            .{ .dir = "scalable/status", .ext = ".svg" },
            .{ .dir = "48x48/categories", .ext = ".png" },
            .{ .dir = "48x48/devices", .ext = ".png" },
            .{ .dir = "48x48/places", .ext = ".png" },
            .{ .dir = "48x48/status", .ext = ".png" },
        };

        for (themes[0..theme_count]) |theme| {
            for (bases[0..base_count]) |base| {
                // Quick skip if theme directory doesn't exist under this base
                var theme_dir_buf: [400]u8 = undefined;
                const theme_dir = std.mem.print(&theme_dir_buf, "{s}/{s}", .{ base, theme }) catch continue;
                if (!fileExists(io, theme_dir)) continue;

                for (subdirs) |sub| {
                    const p = std.mem.print(out_buf[0 .. out_buf.len - 1], "{s}/{s}/{s}{s}", .{
                        theme_dir,
                        sub.dir,
                        stem,
                        sub.ext,
                    }) catch continue;
                    if (fileExists(io, p)) {
                        out_buf[p.len] = 0;
                        return out_buf[0..p.len :0];
                    }
                }
            }
        }

        // Flat pixmaps fallback
        const pixmap_exts = [_][]const u8{ ".svg", ".png", "" };
        for (pixmap_exts) |ext| {
            const name_use = if (ext.len == 0) raw_name else stem;
            const p = std.mem.print(out_buf[0 .. out_buf.len - 1], "/usr/share/pixmaps/{s}{s}", .{
                name_use,
                ext,
            }) catch continue;
            if (fileExists(io, p)) {
                out_buf[p.len] = 0;
                return out_buf[0..p.len :0];
            }
        }

        return null;
    }
};

fn endsWithIgnoreCase(haystack: []const u8, suffix: []const u8) bool {
    if (haystack.len < suffix.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[haystack.len - suffix.len ..], suffix);
}

fn decodeAndScaleRaster(
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    target_px: i32,
    out_rgba: []u8,
) bool {
    var read_buf: [64 * 1024]u8 = undefined;
    var img = zigimg.Image.fromFilePath(allocator, io, path, &read_buf) catch return false;
    defer img.deinit(allocator);

    if (img.width == 0 or img.height == 0) return false;

    var rgba_img: ?zigimg.Image = null;
    defer if (rgba_img) |*ri| ri.deinit(allocator);

    const src_rgba: []const zigimg.color.Rgba32 = switch (img.pixels) {
        .rgba32 => |p| p,
        else => blk: {
            var conv = zigimg.Image.create(allocator, img.width, img.height, .rgba32) catch return false;
            var it = img.iterator();
            var idx: usize = 0;
            while (it.next()) |c| : (idx += 1) {
                if (idx < conv.pixels.rgba32.len) {
                    conv.pixels.rgba32[idx] = c.to.color(zigimg.color.Rgba32);
                }
            }
            rgba_img = conv;
            break :blk conv.pixels.rgba32;
        },
    };

    const dst_dim: usize = @intCast(target_px);
    @memset(out_rgba[0 .. dst_dim * dst_dim * 4], 0);

    // Aspect-preserving centered bilinear scale onto target_px x target_px canvas
    const sw: f32 = @floatFromInt(img.width);
    const sh: f32 = @floatFromInt(img.height);
    const dw: f32 = @floatFromInt(dst_dim);
    const scale = @min(dw / sw, dw / sh);
    const fit_w = @max(1.0, sw * scale);
    const fit_h = @max(1.0, sh * scale);
    const ox = (dw - fit_w) * 0.5;
    const oy = (dw - fit_h) * 0.5;

    for (0..dst_dim) |dy| {
        const fy = (@as(f32, @floatFromInt(dy)) + 0.5 - oy) / fit_h * sh - 0.5;
        if (fy < -0.5 or fy > sh - 0.5) continue;
        const fy_c = std.math.clamp(fy, 0.0, sh - 1.0);
        const y0: usize = @intFromFloat(@floor(fy_c));
        const y1: usize = @min(img.height - 1, y0 + 1);
        const wy = fy_c - @as(f32, @floatFromInt(y0));

        for (0..dst_dim) |dx| {
            const fx = (@as(f32, @floatFromInt(dx)) + 0.5 - ox) / fit_w * sw - 0.5;
            if (fx < -0.5 or fx > sw - 0.5) continue;
            const fx_c = std.math.clamp(fx, 0.0, sw - 1.0);
            const x0: usize = @intFromFloat(@floor(fx_c));
            const x1: usize = @min(img.width - 1, x0 + 1);
            const wx = fx_c - @as(f32, @floatFromInt(x0));

            const p00 = src_rgba[y0 * img.width + x0];
            const p10 = src_rgba[y0 * img.width + x1];
            const p01 = src_rgba[y1 * img.width + x0];
            const p11 = src_rgba[y1 * img.width + x1];

            const w00 = (1.0 - wx) * (1.0 - wy);
            const w10 = wx * (1.0 - wy);
            const w01 = (1.0 - wx) * wy;
            const w11 = wx * wy;

            const off = (dy * dst_dim + dx) * 4;
            out_rgba[off + 0] = blendChannel(p00.r, p10.r, p01.r, p11.r, w00, w10, w01, w11);
            out_rgba[off + 1] = blendChannel(p00.g, p10.g, p01.g, p11.g, w00, w10, w01, w11);
            out_rgba[off + 2] = blendChannel(p00.b, p10.b, p01.b, p11.b, w00, w10, w01, w11);
            out_rgba[off + 3] = blendChannel(p00.a, p10.a, p01.a, p11.a, w00, w10, w01, w11);
        }
    }
    return true;
}

inline fn blendChannel(c00: u8, c10: u8, c01: u8, c11: u8, w00: f32, w10: f32, w01: f32, w11: f32) u8 {
    const v = @as(f32, @floatFromInt(c00)) * w00 +
        @as(f32, @floatFromInt(c10)) * w10 +
        @as(f32, @floatFromInt(c01)) * w01 +
        @as(f32, @floatFromInt(c11)) * w11;
    return @intFromFloat(std.math.clamp(@round(v), 0.0, 255.0));
}
