const std = @import("std");

pub const atlas_dim: i32 = 512;
pub const max_icon_dim: i32 = atlas_dim - 4;
const atlas_bytes: usize = @intCast(atlas_dim * atlas_dim * 4);

pub const IconRegion = struct {
    u0: f32 = 0.0,
    v0: f32 = 0.0,
    u1: f32 = 0.0,
    v1: f32 = 0.0,
    w: i32 = 0,
    h: i32 = 0,
};

pub const DirtyIconRows = struct {
    y0: i32,
    y1: i32,
    rgba_pixels: []const u8,
};

const IconCache = struct {
    const cap: usize = 1024;
    const mask: usize = cap - 1;

    keys: [cap]u64 = @splat(0),
    vals: [cap]IconRegion = @splat(.{}),
    occupied: [cap]bool = @splat(false),
    count: u32 = 0,

    fn get(self: *const IconCache, key: u64) ?IconRegion {
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx]) return null;
            if (self.keys[idx] == key) return self.vals[idx];
            idx = (idx + 1) & mask;
        }
        return null;
    }

    fn put(self: *IconCache, key: u64, val: IconRegion) void {
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx] or self.keys[idx] == key) {
                if (!self.occupied[idx]) self.count += 1;
                self.keys[idx] = key;
                self.vals[idx] = val;
                self.occupied[idx] = true;
                return;
            }
            idx = (idx + 1) & mask;
        }
    }

    fn clear(self: *IconCache) void {
        self.occupied = @splat(false);
        self.count = 0;
    }
};

/// Shared 512x512 RGBA8 icon atlas using shelf packing and dirty-row incremental uploads.
/// Supports PNG (zigimg), SVG (PlutoSVG), and SNI tray RGBA8 bitmaps in a single draw call.
pub const IconAtlas = struct {
    pixels: ?[]u8 = null,
    allocator: ?std.mem.Allocator = null,
    pack_x: i32 = 2,
    pack_y: i32 = 2,
    pack_row_h: i32 = 0,
    cache: IconCache = .{},
    dirty: bool = false,
    dirty_y0: i32 = atlas_dim,
    dirty_y1: i32 = 0,

    pub fn init(allocator: std.mem.Allocator) !IconAtlas {
        const buf = try allocator.alloc(u8, atlas_bytes);
        @memset(buf, 0);
        return .{
            .pixels = buf,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *IconAtlas) void {
        if (self.allocator) |alloc| {
            if (self.pixels) |buf| alloc.free(buf);
        }
        self.* = .{};
    }

    /// Clears all cached icon entries and resets shelf packing so the atlas can be repopulated
    /// (e.g. after switching icon themes or light/dark mode).
    pub fn clear(self: *IconAtlas) void {
        self.pack_x = 2;
        self.pack_y = 2;
        self.pack_row_h = 0;
        self.cache.clear();
        if (self.pixels) |buf| {
            @memset(buf, 0);
            self.dirty = true;
            self.dirty_y0 = 0;
            self.dirty_y1 = atlas_dim;
        } else {
            self.dirty = false;
            self.dirty_y0 = atlas_dim;
            self.dirty_y1 = 0;
        }
    }

    pub fn lookup(self: *const IconAtlas, key: u64) ?IconRegion {
        return self.cache.get(key);
    }

    /// Packs an RGBA8 icon bitmap (`w * h * 4` bytes) into the shared atlas and caches its UV region.
    pub fn insertRgba(self: *IconAtlas, key: u64, w: i32, h: i32, rgba: []const u8) ?IconRegion {
        if (self.cache.get(key)) |existing| return existing;
        // Keep open-addressed cache <= 75% load factor so entries are never silently dropped & repacked
        if (self.cache.count >= (IconCache.cap * 3) / 4) return null;
        const dst = self.pixels orelse return null;
        if (w <= 0 or h <= 0 or w > max_icon_dim or h > max_icon_dim) return null;
        const expected_len: usize = @intCast(w * h * 4);
        if (rgba.len < expected_len) return null;

        const pad: i32 = 2;
        if (self.pack_x + w + pad > atlas_dim) {
            self.pack_x = pad;
            self.pack_y += self.pack_row_h + pad;
            self.pack_row_h = 0;
        }
        if (self.pack_y + h + pad > atlas_dim) return null;

        const w_u: usize = @intCast(w);
        const h_u: usize = @intCast(h);
        const stride_u: usize = @intCast(atlas_dim * 4);
        const px_u: usize = @intCast(self.pack_x);
        const py_u: usize = @intCast(self.pack_y);

        for (0..h_u) |row| {
            const src_off = row * w_u * 4;
            const dst_off = (py_u + row) * stride_u + px_u * 4;
            @memcpy(dst[dst_off .. dst_off + w_u * 4], rgba[src_off .. src_off + w_u * 4]);
        }

        const inv_dim = 1.0 / @as(f32, @floatFromInt(atlas_dim));
        const region = IconRegion{
            .u0 = @as(f32, @floatFromInt(self.pack_x)) * inv_dim,
            .v0 = @as(f32, @floatFromInt(self.pack_y)) * inv_dim,
            .u1 = @as(f32, @floatFromInt(self.pack_x + w)) * inv_dim,
            .v1 = @as(f32, @floatFromInt(self.pack_y + h)) * inv_dim,
            .w = w,
            .h = h,
        };

        self.dirty = true;
        self.dirty_y0 = @min(self.dirty_y0, self.pack_y);
        self.dirty_y1 = @max(self.dirty_y1, self.pack_y + h);
        self.pack_x += w + pad;
        if (h > self.pack_row_h) self.pack_row_h = h;

        self.cache.put(key, region);
        return region;
    }

    /// Inserts a new RGBA8 icon or overwrites an existing entry in-place when dimensions match
    /// (prevents atlas exhaustion for dynamic tray icons that toggle frequently, e.g. IME status).
    pub fn upsertRgba(self: *IconAtlas, key: u64, w: i32, h: i32, rgba: []const u8) ?IconRegion {
        if (w <= 0 or h <= 0 or w > max_icon_dim or h > max_icon_dim) return null;
        const expected_len: usize = @intCast(w * h * 4);
        if (rgba.len < expected_len) return null;

        if (self.cache.get(key)) |existing| {
            if (existing.w == w and existing.h == h) {
                const dst = self.pixels orelse return null;
                const px: i32 = @intFromFloat(@round(existing.u0 * @as(f32, @floatFromInt(atlas_dim))));
                const py: i32 = @intFromFloat(@round(existing.v0 * @as(f32, @floatFromInt(atlas_dim))));
                if (px >= 0 and py >= 0 and px + w <= atlas_dim and py + h <= atlas_dim) {
                    const w_u: usize = @intCast(w);
                    const h_u: usize = @intCast(h);
                    const stride_u: usize = @intCast(atlas_dim * 4);
                    const px_u: usize = @intCast(px);
                    const py_u: usize = @intCast(py);
                    for (0..h_u) |row| {
                        const src_off = row * w_u * 4;
                        const dst_off = (py_u + row) * stride_u + px_u * 4;
                        @memcpy(dst[dst_off .. dst_off + w_u * 4], rgba[src_off .. src_off + w_u * 4]);
                    }
                    self.dirty = true;
                    self.dirty_y0 = @min(self.dirty_y0, py);
                    self.dirty_y1 = @max(self.dirty_y1, py + h);
                    return existing;
                }
            }
            // Dimensions changed: allocate a fresh slot and overwrite cache mapping
            const dst = self.pixels orelse return null;
            const pad: i32 = 2;
            if (self.pack_x + w + pad > atlas_dim) {
                self.pack_x = pad;
                self.pack_y += self.pack_row_h + pad;
                self.pack_row_h = 0;
            }
            if (self.pack_y + h + pad > atlas_dim) return null;
            const w_u: usize = @intCast(w);
            const h_u: usize = @intCast(h);
            const stride_u: usize = @intCast(atlas_dim * 4);
            const px_u: usize = @intCast(self.pack_x);
            const py_u: usize = @intCast(self.pack_y);
            for (0..h_u) |row| {
                const src_off = row * w_u * 4;
                const dst_off = (py_u + row) * stride_u + px_u * 4;
                @memcpy(dst[dst_off .. dst_off + w_u * 4], rgba[src_off .. src_off + w_u * 4]);
            }
            const inv_dim = 1.0 / @as(f32, @floatFromInt(atlas_dim));
            const region = IconRegion{
                .u0 = @as(f32, @floatFromInt(self.pack_x)) * inv_dim,
                .v0 = @as(f32, @floatFromInt(self.pack_y)) * inv_dim,
                .u1 = @as(f32, @floatFromInt(self.pack_x + w)) * inv_dim,
                .v1 = @as(f32, @floatFromInt(self.pack_y + h)) * inv_dim,
                .w = w,
                .h = h,
            };
            self.dirty = true;
            self.dirty_y0 = @min(self.dirty_y0, self.pack_y);
            self.dirty_y1 = @max(self.dirty_y1, self.pack_y + h);
            self.pack_x += w + pad;
            if (h > self.pack_row_h) self.pack_row_h = h;
            self.cache.put(key, region);
            return region;
        }
        return self.insertRgba(key, w, h, rgba);
    }

    pub fn takeDirtyRows(self: *IconAtlas) ?DirtyIconRows {
        if (!self.dirty) return null;
        const buf = self.pixels orelse return null;
        const y0 = std.math.clamp(self.dirty_y0, 0, atlas_dim);
        const y1 = std.math.clamp(self.dirty_y1, y0, atlas_dim);
        self.dirty = false;
        self.dirty_y0 = atlas_dim;
        self.dirty_y1 = 0;
        if (y1 <= y0) return null;
        const stride_u: usize = @intCast(atlas_dim * 4);
        const start = @as(usize, @intCast(y0)) * stride_u;
        const end = @as(usize, @intCast(y1)) * stride_u;
        return .{
            .y0 = y0,
            .y1 = y1,
            .rgba_pixels = buf[start..end],
        };
    }
};

test "IconAtlas packs RGBA8 icons, caches UVs, and emits dirty row bands" {
    var atlas = try IconAtlas.init(std.testing.allocator);
    defer atlas.deinit();

    var icon_px: [24 * 24 * 4]u8 = @splat(0xFF);
    const r1 = atlas.insertRgba(0x1234, 24, 24, &icon_px) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(i32, 24), r1.w);
    try std.testing.expect(r1.u1 > r1.u0 and r1.v1 > r1.v0);

    // Cached lookup returns identical region
    const r1_cached = atlas.lookup(0x1234) orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(r1.u0, r1_cached.u0, 1e-6);

    const dirty = atlas.takeDirtyRows() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(i32, 2), dirty.y0);
    try std.testing.expectEqual(@as(i32, 26), dirty.y1);
    try std.testing.expect(atlas.takeDirtyRows() == null);

    // Same-size upsert overwrites in-place without consuming extra atlas space
    var icon_px2: [24 * 24 * 4]u8 = @splat(0x7F);
    const r1_upd = atlas.upsertRgba(0x1234, 24, 24, &icon_px2) orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(r1.u0, r1_upd.u0, 1e-6);
    try std.testing.expectApproxEqAbs(r1.v0, r1_upd.v0, 1e-6);
    const dirty2 = atlas.takeDirtyRows() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(i32, 2), dirty2.y0);
    try std.testing.expectEqual(@as(i32, 26), dirty2.y1);

    // clear() resets cache, packing cursor, and marks full atlas dirty
    atlas.clear();
    try std.testing.expect(atlas.lookup(0x1234) == null);
    const dirty3 = atlas.takeDirtyRows() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(i32, 0), dirty3.y0);
    try std.testing.expectEqual(atlas_dim, dirty3.y1);
    const r2 = atlas.insertRgba(0x5678, 24, 24, &icon_px) orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(r1.u0, r2.u0, 1e-6);
    try std.testing.expectApproxEqAbs(r1.v0, r2.v0, 1e-6);
}
