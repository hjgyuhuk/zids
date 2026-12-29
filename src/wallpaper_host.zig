const std = @import("std");
const builtin = @import("builtin");
const ziui = @import("ziui");
const zids = @import("zids");
const zigimg = @import("zigimg");

const wm_state = zids.wm_state;
const wallpaper = zids.wallpaper;
const river_protocol = zids.river_protocol;

const FullDecodeReq = struct {
    out_idx: usize = 0,
    path_buf: [wallpaper.max_path_len]u8 = @splat(0),
    path_len: usize = 0,
    logical_w: i32 = 0,
    logical_h: i32 = 0,
    phys_w: usize = 0,
    phys_h: usize = 0,
    fit: wallpaper.WallpaperFit = .cover,
    eff_rgb: u32 = 0x10141C,
    seq: u32 = 0,
};

const FullDecodeResult = struct {
    out_idx: usize = 0,
    seq: u32 = 0,
    logical_w: i32 = 0,
    logical_h: i32 = 0,
    phys_w: i32 = 0,
    phys_h: i32 = 0,
    eff_rgb: u32 = 0x10141C,
    xrgb: ?[]u8 = null,
};

const WallpaperWorker = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,
    wake_fd: i32 = -1,
    thread: ?std.Thread = null,
    shutdown: bool = false,

    req_seq: u32 = 0,
    has_req: bool = false,
    req: FullDecodeReq = .{},
    ready: ?FullDecodeResult = null,

    fn create(io: std.Io, allocator: std.mem.Allocator) ?*WallpaperWorker {
        if (builtin.target.os.tag != .linux) return null;
        const w = allocator.create(WallpaperWorker) catch return null;
        w.* = .{
            .io = io,
            .allocator = allocator,
        };
        const efd_rc = std.os.linux.eventfd(0, std.os.linux.EFD.NONBLOCK | std.os.linux.EFD.CLOEXEC);
        if (std.os.linux.errno(efd_rc) == .SUCCESS) {
            w.wake_fd = @intCast(efd_rc);
        }
        w.thread = std.Thread.spawn(.{}, workerMain, .{w}) catch null;
        if (w.thread == null) {
            if (w.wake_fd >= 0) _ = std.os.linux.close(w.wake_fd);
            allocator.destroy(w);
            return null;
        }
        return w;
    }

    fn destroy(self: *WallpaperWorker) void {
        self.mutex.lockUncancelable(self.io);
        self.shutdown = true;
        self.cond.signal(self.io);
        self.mutex.unlock(self.io);

        if (self.thread) |t| t.join();
        if (self.ready) |res| {
            if (res.xrgb) |buf| self.allocator.free(buf);
        }
        if (self.wake_fd >= 0) {
            _ = std.os.linux.close(self.wake_fd);
        }
        const alloc = self.allocator;
        alloc.destroy(self);
    }

    fn signalWake(self: *const WallpaperWorker) void {
        if (builtin.target.os.tag != .linux or self.wake_fd < 0) return;
        const one: u64 = 1;
        _ = std.os.linux.write(self.wake_fd, std.mem.asBytes(&one).ptr, @sizeOf(u64));
    }

    fn drainWake(self: *const WallpaperWorker) void {
        if (builtin.target.os.tag != .linux or self.wake_fd < 0) return;
        var val: u64 = 0;
        while (true) {
            const rc = std.os.linux.read(self.wake_fd, std.mem.asBytes(&val).ptr, @sizeOf(u64));
            if (std.os.linux.errno(rc) != .SUCCESS or rc == 0) break;
        }
    }

    fn cancelPendingFull(self: *WallpaperWorker) void {
        self.mutex.lockUncancelable(self.io);
        self.req_seq +%= 1;
        self.has_req = false;
        if (self.ready) |res| {
            if (res.xrgb) |buf| self.allocator.free(buf);
            self.ready = null;
        }
        self.mutex.unlock(self.io);
    }

    fn enqueueFull(
        self: *WallpaperWorker,
        out_idx: usize,
        resolved_path: []const u8,
        logical_w: i32,
        logical_h: i32,
        phys_w: usize,
        phys_h: usize,
        fit: wallpaper.WallpaperFit,
        eff_rgb: u32,
    ) void {
        self.mutex.lockUncancelable(self.io);
        self.req_seq +%= 1;
        var r: FullDecodeReq = .{
            .out_idx = out_idx,
            .logical_w = logical_w,
            .logical_h = logical_h,
            .phys_w = phys_w,
            .phys_h = phys_h,
            .fit = fit,
            .eff_rgb = eff_rgb,
            .seq = self.req_seq,
        };
        const n = @min(resolved_path.len, r.path_buf.len);
        @memcpy(r.path_buf[0..n], resolved_path[0..n]);
        r.path_len = n;
        self.req = r;
        self.has_req = true;
        if (self.ready) |res| {
            if (res.xrgb) |buf| self.allocator.free(buf);
            self.ready = null;
        }
        self.cond.signal(self.io);
        self.mutex.unlock(self.io);
    }

    fn takeReadyFull(self: *WallpaperWorker) ?FullDecodeResult {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const res = self.ready orelse return null;
        self.ready = null;
        if (res.seq != self.req_seq) {
            if (res.xrgb) |buf| self.allocator.free(buf);
            return null;
        }
        return res;
    }

    fn workerMain(self: *WallpaperWorker) void {
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (!self.shutdown and !self.has_req) {
                self.cond.waitUncancelable(self.io, &self.mutex);
            }
            if (self.shutdown) {
                self.mutex.unlock(self.io);
                return;
            }
            const job = self.req;
            self.has_req = false;
            self.mutex.unlock(self.io);

            const xrgb = decodeWallpaperToXrgb(
                self.io,
                self.allocator,
                job.path_buf[0..job.path_len],
                job.phys_w,
                job.phys_h,
                job.fit,
                job.eff_rgb,
            );
            self.mutex.lockUncancelable(self.io);
            if (job.seq == self.req_seq and !self.shutdown) {
                if (self.ready) |prev| {
                    if (prev.xrgb) |b| self.allocator.free(b);
                }
                self.ready = .{
                    .out_idx = job.out_idx,
                    .seq = job.seq,
                    .logical_w = job.logical_w,
                    .logical_h = job.logical_h,
                    .phys_w = @intCast(job.phys_w),
                    .phys_h = @intCast(job.phys_h),
                    .eff_rgb = job.eff_rgb,
                    .xrgb = xrgb,
                };
                self.mutex.unlock(self.io);
                self.signalWake();
            } else {
                self.mutex.unlock(self.io);
                if (xrgb) |b| self.allocator.free(b);
            }
        }
    }
};

const WallpaperSlot = struct {
    surf: ?ziui.wayland_multi.SurfaceId = null,
    shell: ?river_protocol.ShellId = null,
    dirty: bool = true,
    drawn_w: i32 = 0,
    drawn_h: i32 = 0,
    drawn_phys_w: usize = 0,
    drawn_phys_h: usize = 0,
    drawn_scale: f32 = 0.0,
};

pub const WallpaperHost = struct {
    cfg: wallpaper.WallpaperConfig = .{},
    slots: [wm_state.max_outputs]WallpaperSlot = @splat(.{}),
    dirty: bool = true,
    worker_busy: bool = false,
    worker: ?*WallpaperWorker = null,

    pub fn init(
        io: std.Io,
        allocator: std.mem.Allocator,
        env_map: *const std.process.Environ.Map,
        wm: *wm_state.WmState,
        shared: *ziui.SharedUiResources,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) WallpaperHost {
        _ = wm;
        _ = host;
        _ = river;
        var self: WallpaperHost = .{};
        self.cfg = loadWallpaperConfig(io, env_map);
        shared.setThemeMode(self.cfg.theme_mode);
        self.worker = WallpaperWorker.create(io, allocator);
        return self;
    }

    pub fn deinit(
        self: *WallpaperHost,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
    ) void {
        if (self.worker) |w| {
            w.destroy();
            self.worker = null;
        }
        for (&self.slots) |*slot| {
            if (slot.shell) |wsh| river.destroyShellSurface(wsh);
            if (slot.surf) |ws| host.destroySurface(ws);
            slot.* = .{};
        }
    }

    pub fn wakeFd(self: *const WallpaperHost) i32 {
        return if (self.worker) |w| w.wake_fd else -1;
    }

    pub fn drainWakeFd(self: *const WallpaperHost) void {
        if (self.worker) |w| w.drainWake();
    }

    pub fn saveConfig(self: *const WallpaperHost, io: std.Io, env_map: *const std.process.Environ.Map) void {
        saveWallpaperConfig(io, env_map, &self.cfg);
    }

    /// Reconcile per-output static wl_shm wallpapers (hot-plug create/destroy + solid/async image commit).
    pub fn reconcile(
        self: *WallpaperHost,
        io: std.Io,
        allocator: std.mem.Allocator,
        env_map: *const std.process.Environ.Map,
        wm: *wm_state.WmState,
        shared: *const ziui.SharedUiResources,
        host: *ziui.wayland_multi.MultiSurfaceHost,
        river: *river_protocol.RiverClient,
        render_pending: bool,
    ) void {
        if (self.dirty) {
            self.dirty = false;
            if (self.worker) |w| w.cancelPendingFull();
            self.worker_busy = false;
            for (&self.slots) |*slot| slot.dirty = true;
        }

        // 1. Harvest completed background image decode if ready
        if (self.worker) |w| {
            if (w.takeReadyFull()) |res| {
                defer if (res.xrgb) |buf| allocator.free(buf);
                self.worker_busy = false;
                if (self.cfg.mode == .image and self.cfg.path_len > 0 and
                    res.out_idx < wm_state.max_outputs and wm.outputs[res.out_idx].alive)
                {
                    const slot = &self.slots[res.out_idx];
                    if (slot.surf) |ws| {
                        const out_r = wm.outputRect(@intCast(res.out_idx));
                        if (render_pending) {
                            if (slot.shell) |wsh| river.syncShmShellNextCommit(wsh);
                        }
                        if (res.xrgb) |buf| {
                            if (host.commitShmXrgb(ws, out_r.w, out_r.h, res.phys_w, res.phys_h, buf)) {
                                slot.drawn_phys_w = @intCast(@max(0, res.phys_w));
                                slot.drawn_phys_h = @intCast(@max(0, res.phys_h));
                            } else {
                                _ = host.commitShmSolid(ws, out_r.w, out_r.h, res.eff_rgb);
                                slot.drawn_phys_w = 0;
                                slot.drawn_phys_h = 0;
                            }
                        } else {
                            _ = host.commitShmSolid(ws, out_r.w, out_r.h, res.eff_rgb);
                            slot.drawn_phys_w = 0;
                            slot.drawn_phys_h = 0;
                        }
                    }
                }
            }
        }

        // 2. Reconcile each output slot (create on plug, destroy on unplug, render on geometry/config change)
        const eff_rgb = self.cfg.effectiveRgb(shared.theme_mode);
        for (0..wm_state.max_outputs) |idx| {
            const slot = &self.slots[idx];
            if (!wm.outputs[idx].alive) {
                if (slot.shell) |wsh| river.destroyShellSurface(wsh);
                if (slot.surf) |ws| host.destroySurface(ws);
                wm.wallpaper_shells[idx] = null;
                slot.* = .{};
                continue;
            }

            const out_id: wm_state.OutId = @intCast(idx);
            const out_r = wm.outputRect(out_id);
            if (slot.surf == null) {
                if (host.createShmSurface(out_r.w, out_r.h)) |ws| {
                    if (host.rawWlSurface(ws)) |wwl| {
                        if (river.attachShellSurface(wwl)) |wsh| {
                            slot.surf = ws;
                            slot.shell = wsh;
                            slot.dirty = true;
                            wm.wallpaper_shells[idx] = wsh;
                        } else |_| {
                            host.destroySurface(ws);
                        }
                    } else {
                        host.destroySurface(ws);
                    }
                } else |_| {}
            }

            const ws = slot.surf orelse continue;
            const wsz = host.surfaceSize(ws);
            const wp_need = slot.dirty or slot.drawn_w != out_r.w or slot.drawn_h != out_r.h or
                @abs(wsz.dpi_scale - slot.drawn_scale) > 0.01;
            if (!wp_need or !(render_pending or slot.drawn_w > 0)) continue;

            const was_dirty = slot.dirty;
            const is_first_frame = (slot.drawn_w == 0);
            const logical_changed = (slot.drawn_w != out_r.w or slot.drawn_h != out_r.h);

            if (self.cfg.mode == .image and self.cfg.path_len > 0) {
                const scale = @max(1.0, wsz.dpi_scale);
                const phys_w: usize = @intCast(@max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(@max(1, out_r.w))) * scale)))));
                const phys_h: usize = @intCast(@max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(@max(1, out_r.h))) * scale)))));

                if (!is_first_frame and logical_changed) {
                    if (render_pending) {
                        if (slot.shell) |wsh| river.syncShmShellNextCommit(wsh);
                    }
                    host.setShmViewport(ws, out_r.w, out_r.h);
                }
                if (!was_dirty and slot.drawn_phys_w > 0 and slot.drawn_phys_h > 0) {
                    const dw = @abs(@as(i64, @intCast(phys_w)) - @as(i64, @intCast(slot.drawn_phys_w)));
                    const dh = @abs(@as(i64, @intCast(phys_h)) - @as(i64, @intCast(slot.drawn_phys_h)));
                    if (dw <= 2 and dh <= 2) {
                        slot.dirty = false;
                        slot.drawn_w = out_r.w;
                        slot.drawn_h = out_r.h;
                        slot.drawn_scale = wsz.dpi_scale;
                        continue;
                    }
                }

                if (is_first_frame) {
                    if (render_pending) {
                        if (slot.shell) |wsh| river.syncShmShellNextCommit(wsh);
                    }
                    _ = host.commitShmSolid(ws, out_r.w, out_r.h, eff_rgb);
                }

                const home = env_map.get("HOME") orelse "";
                var path_buf: [wallpaper.max_path_len]u8 = undefined;
                const resolved = wallpaper.expandUserPath(self.cfg.pathSlice(), home, &path_buf);

                if (self.worker) |w| {
                    if (self.worker_busy) {
                        slot.dirty = true;
                        slot.drawn_w = out_r.w;
                        slot.drawn_h = out_r.h;
                        continue;
                    }
                    slot.dirty = false;
                    slot.drawn_w = out_r.w;
                    slot.drawn_h = out_r.h;
                    slot.drawn_scale = wsz.dpi_scale;
                    self.worker_busy = true;
                    w.enqueueFull(idx, resolved, out_r.w, out_r.h, phys_w, phys_h, self.cfg.fit, eff_rgb);
                    continue;
                }
                slot.dirty = false;
                slot.drawn_w = out_r.w;
                slot.drawn_h = out_r.h;
                slot.drawn_scale = wsz.dpi_scale;
                if (decodeWallpaperToXrgb(io, allocator, resolved, phys_w, phys_h, self.cfg.fit, eff_rgb)) |xrgb| {
                    defer allocator.free(xrgb);
                    if (host.commitShmXrgb(ws, out_r.w, out_r.h, @intCast(phys_w), @intCast(phys_h), xrgb)) {
                        slot.drawn_phys_w = phys_w;
                        slot.drawn_phys_h = phys_h;
                        continue;
                    }
                }
            }

            slot.dirty = false;
            slot.drawn_w = out_r.w;
            slot.drawn_h = out_r.h;
            slot.drawn_scale = wsz.dpi_scale;
            if (!was_dirty and !is_first_frame and slot.drawn_phys_w == 0 and logical_changed) {
                if (render_pending) {
                    if (slot.shell) |wsh| river.syncShmShellNextCommit(wsh);
                }
                host.setShmViewport(ws, out_r.w, out_r.h);
                continue;
            }
            if (render_pending) {
                if (slot.shell) |wsh| river.syncShmShellNextCommit(wsh);
            }
            _ = host.commitShmSolid(ws, out_r.w, out_r.h, eff_rgb);
            slot.drawn_phys_w = 0;
            slot.drawn_phys_h = 0;
        }
    }
};

pub const ConfigPaths = struct {
    dir: []const u8,
    file: []const u8,
};

pub fn resolveConfigPath(env_map: *const std.process.Environ.Map, dir_buf: []u8, file_buf: []u8) ?ConfigPaths {
    return configDirAndFile(env_map, dir_buf, file_buf);
}

fn configDirAndFile(env_map: *const std.process.Environ.Map, dir_buf: []u8, file_buf: []u8) ?ConfigPaths {
    if (env_map.get("XDG_CONFIG_HOME")) |xdg| {
        if (xdg.len > 0) {
            const dir = ziui.formatLabel(dir_buf, "{s}/ziui", .{xdg}, "");
            const file = ziui.formatLabel(file_buf, "{s}/ziui/desktop.conf", .{xdg}, "");
            if (dir.len > 0 and file.len > 0) return .{ .dir = dir, .file = file };
        }
    }
    if (env_map.get("HOME")) |home| {
        if (home.len > 0) {
            const dir = ziui.formatLabel(dir_buf, "{s}/.config/ziui", .{home}, "");
            const file = ziui.formatLabel(file_buf, "{s}/.config/ziui/desktop.conf", .{home}, "");
            if (dir.len > 0 and file.len > 0) return .{ .dir = dir, .file = file };
        }
    }
    return null;
}

pub fn loadWallpaperConfigOpt(io: std.Io, env_map: *const std.process.Environ.Map) ?wallpaper.WallpaperConfig {
    var dir_buf: [512]u8 = undefined;
    var file_buf: [512]u8 = undefined;
    const paths = configDirAndFile(env_map, &dir_buf, &file_buf) orelse return null;
    var read_buf: [8192]u8 = undefined;
    const data = std.Io.Dir.cwd().readFile(io, paths.file, &read_buf) catch return null;
    if (std.mem.trim(u8, data, " \t\r\n").len == 0) return null;
    return wallpaper.parseConfig(data);
}

pub fn loadWallpaperConfig(io: std.Io, env_map: *const std.process.Environ.Map) wallpaper.WallpaperConfig {
    return loadWallpaperConfigOpt(io, env_map) orelse .{};
}

pub fn saveWallpaperConfig(io: std.Io, env_map: *const std.process.Environ.Map, cfg: *const wallpaper.WallpaperConfig) void {
    var dir_buf: [512]u8 = undefined;
    var file_buf: [512]u8 = undefined;
    const paths = configDirAndFile(env_map, &dir_buf, &file_buf) orelse return;
    std.Io.Dir.cwd().createDirPath(io, paths.dir) catch return;
    var out_buf: [4096]u8 = undefined;
    const text = wallpaper.formatConfig(cfg, &out_buf);
    if (text.len == 0) return;

    const pid: i32 = if (builtin.target.os.tag == .linux) @intCast(std.os.linux.getpid()) else 0;
    var tmp_buf: [560]u8 = undefined;
    const tmp_path = ziui.formatLabel(&tmp_buf, "{s}.tmp.{d}", .{ paths.file, pid }, "");
    if (tmp_path.len > 0) {
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = tmp_path, .data = text }) catch return;
        std.Io.Dir.rename(std.Io.Dir.cwd(), tmp_path, std.Io.Dir.cwd(), paths.file, io) catch {
            std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};
        };
    } else {
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = paths.file, .data = text }) catch {};
    }
}

fn decodeWallpaperToXrgb(
    io: std.Io,
    alloc: std.mem.Allocator,
    resolved: []const u8,
    phys_w: usize,
    phys_h: usize,
    fit: wallpaper.WallpaperFit,
    eff_rgb: u32,
) ?[]u8 {
    var read_buf: [65536]u8 = undefined;
    var img = zigimg.Image.fromFilePath(alloc, io, resolved, &read_buf) catch return null;
    defer img.deinit(alloc);

    const max_wp_dim: usize = 8192;
    const max_wp_pixels: usize = 64_000_000;
    const dims_ok = img.width > 0 and img.height > 0 and
        img.width <= max_wp_dim and img.height <= max_wp_dim and
        @as(u64, img.width) * @as(u64, img.height) <= max_wp_pixels;
    if (!dims_ok) return null;

    if (img.pixelFormat() != .rgba32) {
        img.convert(alloc, .rgba32) catch {
            var dst_img = zigimg.Image.create(alloc, img.width, img.height, .rgba32) catch return null;
            var it = img.iterator();
            var idx: usize = 0;
            while (it.next()) |c| : (idx += 1) {
                if (idx < dst_img.pixels.rgba32.len) {
                    dst_img.pixels.rgba32[idx] = c.to.color(zigimg.color.Rgba32);
                }
            }
            img.deinit(alloc);
            img = dst_img;
        };
    }

    const xrgb = alloc.alloc(u8, phys_w * phys_h * 4) catch return null;
    const rgba_bytes = std.mem.sliceAsBytes(img.pixels.rgba32);
    wallpaper.renderRgbaToXrgb(rgba_bytes, img.width, img.height, phys_w, phys_h, fit, eff_rgb, xrgb);
    return xrgb;
}
