const std = @import("std");
const builtin = @import("builtin");
const ziui = @import("ziui");
const zids = @import("zids");
const zigimg = @import("zigimg");
const win = ziui.window;
const sg = ziui.sokol.gfx;
const slog = ziui.sokol.log;

const wallpaper = zids.wallpaper;
const sys_status = zids.sys_status;
const icon_atlas = zids.icon_atlas;
const river_protocol = zids.river_protocol;

const thumb_w: i32 = 96;
const thumb_h: i32 = 54;
const thumb_bytes: usize = @intCast(thumb_w * thumb_h * 4);

const ThumbResult = struct {
    gen: u32 = 0,
    idx: usize = 0,
    ok: bool = false,
    rgba: [thumb_bytes]u8 = undefined,
};

/// Persistent background thread that decodes & downscales wallpaper thumbnails off the UI thread.
const ThumbWorker = struct {
    io: ?std.Io = null,
    thread: ?std.Thread = null,
    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,
    shutdown: bool = false,

    job_pending: bool = false,
    job_gen: u32 = 0,
    job_idx: usize = 0,
    job_path_buf: [wallpaper.max_path_len]u8 = @splat(0),
    job_path_len: usize = 0,

    res_ready: bool = false,
    res_gen: u32 = 0,
    res_idx: usize = 0,
    res_ok: bool = false,
    res_rgba: [thumb_bytes]u8 = undefined,

    fn start(self: *ThumbWorker, io: std.Io) void {
        if (self.thread != null) return;
        self.io = io;
        self.shutdown = false;
        self.thread = std.Thread.spawn(.{}, workerMain, .{self}) catch null;
    }

    fn deinit(self: *ThumbWorker) void {
        if (self.thread) |t| {
            const io = self.io.?;
            self.mutex.lockUncancelable(io);
            self.shutdown = true;
            self.cond.signal(io);
            self.mutex.unlock(io);
            t.join();
            self.thread = null;
        }
        self.job_pending = false;
        self.res_ready = false;
    }

    fn submit(self: *ThumbWorker, gen: u32, idx: usize, path: []const u8) bool {
        const io = self.io orelse return false;
        if (self.thread == null) return false;
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        const n = @min(path.len, self.job_path_buf.len);
        @memcpy(self.job_path_buf[0..n], path[0..n]);
        self.job_path_len = n;
        self.job_gen = gen;
        self.job_idx = idx;
        self.job_pending = true;
        self.cond.signal(io);
        return true;
    }

    fn pollResult(self: *ThumbWorker, out: *ThumbResult) bool {
        const io = self.io orelse return false;
        if (self.thread == null) return false;
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        if (!self.res_ready) return false;
        out.gen = self.res_gen;
        out.idx = self.res_idx;
        out.ok = self.res_ok;
        if (self.res_ok) {
            @memcpy(&out.rgba, &self.res_rgba);
        }
        self.res_ready = false;
        return true;
    }

    fn workerMain(self: *ThumbWorker) void {
        const io = self.io.?;
        var local_path: [wallpaper.max_path_len]u8 = undefined;
        var local_rgba: [thumb_bytes]u8 = undefined;
        while (true) {
            self.mutex.lockUncancelable(io);
            while (!self.shutdown and !self.job_pending) {
                self.cond.waitUncancelable(io, &self.mutex);
            }
            if (self.shutdown) {
                self.mutex.unlock(io);
                return;
            }
            const gen = self.job_gen;
            const idx = self.job_idx;
            const path_len = self.job_path_len;
            @memcpy(local_path[0..path_len], self.job_path_buf[0..path_len]);
            self.job_pending = false;
            self.mutex.unlock(io);

            const ok = decodeThumbRgba(io, std.heap.c_allocator, local_path[0..path_len], &local_rgba);

            self.mutex.lockUncancelable(io);
            self.res_gen = gen;
            self.res_idx = idx;
            self.res_ok = ok;
            if (ok) {
                @memcpy(&self.res_rgba, &local_rgba);
            }
            self.res_ready = true;
            self.mutex.unlock(io);
        }
    }
};

const Page = enum(usize) {
    appearance = 0,
    wallpaper = 1,
    sound = 2,
    display = 3,
    input = 4,
    network = 5,
    bluetooth = 6,
    power = 7,
    shortcuts = 8,
};

const icon_theme_presets = [_][]const u8{ "Auto", "Papirus", "Adwaita", "breeze", "hicolor" };

const ShortcutEntry = struct {
    keys: []const u8,
    desc: []const u8,
};

const desktop_shortcuts = [_]ShortcutEntry{
    .{ .keys = "Super (Tap)", .desc = "Open / close Start Menu" },
    .{ .keys = "Alt+Tab / Super+Tab", .desc = "Open window switcher and cycle forward" },
    .{ .keys = "Alt+Shift+Tab / Super+Shift+Tab", .desc = "Open window switcher and cycle backward" },
    .{ .keys = "Print / Super+Shift+P", .desc = "Capture full-screen screenshot (grim + wl-copy)" },
    .{ .keys = "Shift+Print / Super+Shift+S", .desc = "Capture region screenshot (slurp + grim + wl-copy)" },
    .{ .keys = "Super+Return", .desc = "Launch default terminal" },
    .{ .keys = "Super+Q", .desc = "Close focused window" },
    .{ .keys = "Super+Left / Right", .desc = "Snap focused window to left / right half" },
    .{ .keys = "Super+Up / Down", .desc = "Maximize / restore or minimize focused window" },
    .{ .keys = "Super+F", .desc = "Toggle fullscreen for focused window" },
    .{ .keys = "Super+L", .desc = "Lock screen (waylock / swaylock / hyprlock)" },
    .{ .keys = "Super+Left Drag", .desc = "Move window (drag to edges for Aero Snap)" },
    .{ .keys = "Super+Right Drag", .desc = "Resize window" },
    .{ .keys = "XF86AudioRaise/Lower/Mute", .desc = "Adjust volume or toggle mute with OSD" },
    .{ .keys = "XF86MonBrightnessUp/Down", .desc = "Adjust display brightness with OSD" },
    .{ .keys = "Super+Shift+E", .desc = "Exit River desktop session" },
};

const SettingsApp = struct {
    io: ?std.Io = null,
    env_map: ?*const std.process.Environ.Map = null,
    ui_ctx: ziui.Context = .{},
    pass_action: sg.PassAction = .{},
    shell: ziui.NavShell = .{ .pane_width = 196.0 },
    cfg: wallpaper.WallpaperConfig = .{},
    catalog: wallpaper.WallpaperCatalog = .{},
    status: sys_status.SysStatus = .{},

    cfg_dir_buf: [512]u8 = @splat(0),
    cfg_dir_len: usize = 0,
    cfg_file_buf: [512]u8 = @splat(0),
    cfg_file_len: usize = 0,

    // Editable buffers
    icon_theme_input: [64]u8 = @splat(0),
    icon_theme_input_len: usize = 0,
    wp_path_input: [wallpaper.max_path_len]u8 = @splat(0),
    wp_path_input_len: usize = 0,

    // Sound & Display state
    vol_pct: i32 = 50,
    brightness_pct: ?i32 = null,
    display_scale_pct: i32 = 100,
    outputs: [wallpaper.max_output_configs]river_protocol.WlrOutputInfo = @splat(.{}),
    output_count: usize = 0,
    selected_output_idx: usize = 0,
    last_sys_poll: f32 = 0.0,

    // Network state
    wifi_selected_ssid_buf: [64]u8 = @splat(0),
    wifi_selected_ssid_len: usize = 0,
    wifi_pwd_buf: [128]u8 = @splat(0),
    wifi_pwd_len: usize = 0,

    // Bluetooth state
    bt_selected_path_buf: [128]u8 = @splat(0),
    bt_selected_path_len: usize = 0,
    bt_discovery_started: bool = false,

    // Debounced config write for continuous sliders
    pending_save_dirty: bool = false,
    pending_save_at: f32 = 0.0,

    // Wallpaper thumbnail preview atlas (512x512 RGBA8, persistent copy_dst texture + async decode worker)
    thumb_atlas: icon_atlas.IconAtlas = .{},
    thumb_img: sg.Image = .{},
    thumb_view: sg.View = .{},
    thumb_sampler: sg.Sampler = .{},
    thumb_staging: sg.Buffer = .{},
    thumb_worker: ThumbWorker = .{},
    thumb_gen: u32 = 0,
    thumb_in_flight: bool = false,
    thumb_regions: [wallpaper.max_wallpaper_files]?icon_atlas.IconRegion = @splat(null),
    thumb_probed: [wallpaper.max_wallpaper_files]bool = @splat(false),

    fn cfgDirSlice(self: *const SettingsApp) []const u8 {
        return self.cfg_dir_buf[0..self.cfg_dir_len];
    }

    fn cfgFileSlice(self: *const SettingsApp) []const u8 {
        return self.cfg_file_buf[0..self.cfg_file_len];
    }

    fn resolveConfigPaths(self: *SettingsApp) void {
        const env = self.env_map orelse return;
        if (env.get("XDG_CONFIG_HOME")) |xdg| {
            if (xdg.len > 0) {
                const d = ziui.formatLabel(&self.cfg_dir_buf, "{s}/ziui", .{xdg}, "");
                const f = ziui.formatLabel(&self.cfg_file_buf, "{s}/ziui/desktop.conf", .{xdg}, "");
                self.cfg_dir_len = d.len;
                self.cfg_file_len = f.len;
                return;
            }
        }
        if (env.get("HOME")) |home| {
            if (home.len > 0) {
                const d = ziui.formatLabel(&self.cfg_dir_buf, "{s}/.config/ziui", .{home}, "");
                const f = ziui.formatLabel(&self.cfg_file_buf, "{s}/.config/ziui/desktop.conf", .{home}, "");
                self.cfg_dir_len = d.len;
                self.cfg_file_len = f.len;
            }
        }
    }

    fn loadConfig(self: *SettingsApp) void {
        const io = self.io orelse return;
        const path = self.cfgFileSlice();
        if (path.len == 0) return;
        var read_buf: [4096]u8 = undefined;
        const data = std.Io.Dir.cwd().readFile(io, path, &read_buf) catch return;
        self.cfg = wallpaper.parseConfig(data);
        self.syncBuffersFromConfig();
    }

    fn syncBuffersFromConfig(self: *SettingsApp) void {
        const it = self.cfg.iconThemeSlice();
        @memcpy(self.icon_theme_input[0..it.len], it);
        self.icon_theme_input_len = it.len;

        const wp = self.cfg.pathSlice();
        @memcpy(self.wp_path_input[0..wp.len], wp);
        self.wp_path_input_len = wp.len;
    }

    fn scheduleDebouncedSave(self: *SettingsApp) void {
        self.pending_save_dirty = true;
        self.pending_save_at = self.ui_ctx.elapsed_time + 0.12;
    }

    fn hasWifiSelection(self: *const SettingsApp) bool {
        return self.wifi_selected_ssid_len > 0;
    }

    fn clearWifiPassword(self: *SettingsApp) void {
        std.crypto.secureZero(u8, &self.wifi_pwd_buf);
        self.wifi_pwd_len = 0;
    }

    fn clearWifiSelection(self: *SettingsApp) void {
        self.wifi_selected_ssid_len = 0;
        self.clearWifiPassword();
    }

    fn selectWifiSsid(self: *SettingsApp, ssid: []const u8) void {
        if (self.isWifiSelected(ssid)) return;
        const n = @min(ssid.len, self.wifi_selected_ssid_buf.len);
        @memcpy(self.wifi_selected_ssid_buf[0..n], ssid[0..n]);
        self.wifi_selected_ssid_len = n;
        self.clearWifiPassword();
    }

    fn isWifiSelected(self: *const SettingsApp, ssid: []const u8) bool {
        return self.wifi_selected_ssid_len > 0 and
            std.mem.eql(u8, self.wifi_selected_ssid_buf[0..self.wifi_selected_ssid_len], ssid);
    }

    fn findSelectedWifi(self: *SettingsApp) ?usize {
        if (self.wifi_selected_ssid_len == 0) return null;
        const sel = self.wifi_selected_ssid_buf[0..self.wifi_selected_ssid_len];
        for (0..self.status.wifi_count) |i| {
            if (std.mem.eql(u8, self.status.wifi_nets[i].ssidSlice(), sel)) return i;
        }
        self.clearWifiSelection();
        return null;
    }

    fn clearBtSelection(self: *SettingsApp) void {
        self.bt_selected_path_len = 0;
    }

    fn selectBtPath(self: *SettingsApp, path: []const u8) void {
        const n = @min(path.len, self.bt_selected_path_buf.len);
        @memcpy(self.bt_selected_path_buf[0..n], path[0..n]);
        self.bt_selected_path_len = n;
    }

    fn isBtSelected(self: *const SettingsApp, path: []const u8) bool {
        return self.bt_selected_path_len > 0 and
            std.mem.eql(u8, self.bt_selected_path_buf[0..self.bt_selected_path_len], path);
    }

    fn findSelectedBt(self: *SettingsApp) ?usize {
        if (self.bt_selected_path_len == 0) return null;
        const sel = self.bt_selected_path_buf[0..self.bt_selected_path_len];
        for (0..self.status.bt_count) |i| {
            if (std.mem.eql(u8, self.status.bt_devices[i].pathSlice(), sel)) return i;
        }
        self.clearBtSelection();
        return null;
    }

    fn saveConfig(self: *SettingsApp, show_toast: bool) void {
        self.pending_save_dirty = false;
        const io = self.io orelse return;
        const dir = self.cfgDirSlice();
        const file = self.cfgFileSlice();
        if (dir.len == 0 or file.len == 0) return;

        std.Io.Dir.cwd().createDirPath(io, dir) catch return;
        var out_buf: [4096]u8 = undefined;
        const text = wallpaper.formatConfig(&self.cfg, &out_buf);
        if (text.len == 0) return;

        const pid: i32 = if (builtin.target.os.tag == .linux) @intCast(std.os.linux.getpid()) else 0;
        var tmp_buf: [560]u8 = undefined;
        const tmp_path = ziui.formatLabel(&tmp_buf, "{s}.tmp.{d}", .{ file, pid }, "");
        if (tmp_path.len > 0) {
            std.Io.Dir.cwd().writeFile(io, .{ .sub_path = tmp_path, .data = text }) catch {
                std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = text }) catch return;
                if (show_toast) self.ui_ctx.showToast("Settings saved", .success, 1.5);
                return;
            };
            std.Io.Dir.cwd().rename(tmp_path, std.Io.Dir.cwd(), file, io) catch {
                std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};
                std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = text }) catch return;
            };
            if (show_toast) self.ui_ctx.showToast("Settings applied", .success, 1.5);
        }
    }

    fn refreshOutputs(self: *SettingsApp) void {
        self.output_count = river_protocol.listDisplayOutputs(&self.outputs);
        if (self.output_count == 0) {
            self.selected_output_idx = 0;
            if (self.cfg.display_scale >= 1.0) {
                self.display_scale_pct = std.math.clamp(@as(i32, @intFromFloat(@round(self.cfg.display_scale * 100.0))), 100, 300);
            }
            return;
        }
        if (self.selected_output_idx >= self.output_count) {
            self.selected_output_idx = 0;
        }
        const sel = &self.outputs[self.selected_output_idx];
        self.display_scale_pct = std.math.clamp(@as(i32, @intFromFloat(@round(sel.scale * 100.0))), 100, 300);
    }

    fn enabledOutputCount(self: *const SettingsApp) usize {
        var n: usize = 0;
        for (self.outputs[0..self.output_count]) |o| {
            if (o.enabled != 0) n += 1;
        }
        return n;
    }

    fn commitOutputsToConfig(self: *SettingsApp, immediate: bool) void {
        self.cfg.output_cfg_count = 0;
        var first_enabled_scale: f32 = 0.0;
        for (self.outputs[0..self.output_count]) |o| {
            const en = (o.enabled != 0);
            const sc = std.math.clamp(o.scale, 1.0, 3.0);
            self.cfg.upsertOutputConfig(o.nameSlice(), en, o.x, o.y, sc);
            if (en and first_enabled_scale < 1.0) first_enabled_scale = sc;
        }
        if (first_enabled_scale >= 1.0) {
            self.cfg.display_scale = first_enabled_scale;
        }
        if (immediate) {
            self.saveConfig(false);
        } else {
            self.scheduleDebouncedSave();
        }
    }

    fn arrangeSelectedOutput(self: *SettingsApp, mode: enum { origin, right, left, above, below }) void {
        if (self.output_count < 2 or self.selected_output_idx >= self.output_count) return;
        const sel = &self.outputs[self.selected_output_idx];
        // Pick first other enabled output as reference
        var ref_idx: ?usize = null;
        for (0..self.output_count) |i| {
            if (i != self.selected_output_idx and self.outputs[i].enabled != 0) {
                ref_idx = i;
                break;
            }
        }
        const ri = ref_idx orelse return;
        const ref = &self.outputs[ri];
        const ref_lw = ref.logicalWidth();
        const ref_lh = ref.logicalHeight();
        const sel_lw = sel.logicalWidth();
        const sel_lh = sel.logicalHeight();

        switch (mode) {
            .origin => {
                sel.x = 0;
                sel.y = 0;
                ref.x = sel_lw;
                ref.y = 0;
            },
            .right => {
                sel.x = ref.x + ref_lw;
                sel.y = ref.y;
            },
            .left => {
                sel.x = ref.x - sel_lw;
                sel.y = ref.y;
            },
            .above => {
                sel.x = ref.x;
                sel.y = ref.y - sel_lh;
            },
            .below => {
                sel.x = ref.x;
                sel.y = ref.y + ref_lh;
            },
        }
        self.commitOutputsToConfig(true);
    }

    fn scanWallpapers(self: *SettingsApp) void {
        const io = self.io orelse return;
        const env = self.env_map orelse return;
        self.catalog.clear();
        self.thumb_atlas.clear();
        self.thumb_gen +%= 1;
        self.thumb_in_flight = false;
        self.thumb_regions = @splat(null);
        self.thumb_probed = @splat(false);
        const home = env.get("HOME") orelse "";

        var home_wp: [512]u8 = undefined;
        var home_pic: [512]u8 = undefined;
        var home_local: [512]u8 = undefined;
        const dirs = [_][]const u8{
            if (home.len > 0) ziui.formatLabel(&home_wp, "{s}/Pictures/Wallpapers", .{home}, "") else "",
            if (home.len > 0) ziui.formatLabel(&home_pic, "{s}/Pictures", .{home}, "") else "",
            if (home.len > 0) ziui.formatLabel(&home_local, "{s}/.local/share/backgrounds", .{home}, "") else "",
            "/usr/share/backgrounds",
            "/usr/share/wallpapers",
        };
        for (dirs) |dir_path| {
            if (dir_path.len == 0) continue;
            var d = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch continue;
            defer d.close(io);
            var it = d.iterate();
            while (it.next(io) catch null) |entry| {
                if (entry.kind != .file and entry.kind != .sym_link) continue;
                var full_buf: [wallpaper.max_path_len]u8 = undefined;
                const full = ziui.formatLabel(&full_buf, "{s}/{s}", .{ dir_path, entry.name }, "");
                if (full.len > 0) self.catalog.addFile(full);
            }
        }
        self.catalog.sortByName();
    }

    fn hasPendingThumbs(self: *const SettingsApp) bool {
        if (self.thumb_in_flight or self.thumb_atlas.dirty) return true;
        if (self.shell.active_tab != @backingInt(Page.wallpaper)) return false;
        for (0..self.catalog.count) |i| {
            if (!self.thumb_probed[i]) return true;
        }
        return false;
    }

    fn stepThumbnailDecode(self: *SettingsApp) void {
        // 1. Harvest completed background thumbnail decode (if any)
        var res: ThumbResult = .{};
        if (self.thumb_worker.pollResult(&res)) {
            if (res.gen == self.thumb_gen) {
                self.thumb_in_flight = false;
                if (res.ok and res.idx < self.catalog.count) {
                    const key = thumbKey(self.catalog.items[res.idx].pathSlice());
                    if (self.thumb_atlas.insertRgba(key, thumb_w, thumb_h, &res.rgba)) |reg| {
                        self.thumb_regions[res.idx] = reg;
                    }
                }
            }
        }

        // 2. Dispatch next unprobed wallpaper thumbnail when on Wallpaper page
        if (self.shell.active_tab == @backingInt(Page.wallpaper) and !self.thumb_in_flight) {
            if (self.io) |io| {
                const entries = self.catalog.slice();
                for (entries, 0..) |*entry, i| {
                    if (self.thumb_probed[i]) continue;
                    self.thumb_probed[i] = true;
                    const key = thumbKey(entry.pathSlice());
                    if (self.thumb_atlas.lookup(key)) |existing| {
                        self.thumb_regions[i] = existing;
                        continue;
                    }
                    if (self.thumb_worker.submit(self.thumb_gen, i, entry.pathSlice())) {
                        self.thumb_in_flight = true;
                    } else {
                        // Fallback to synchronous decode if worker thread failed to spawn
                        var rgba: [thumb_bytes]u8 = undefined;
                        if (decodeThumbRgba(io, std.heap.c_allocator, entry.pathSlice(), &rgba)) {
                            if (self.thumb_atlas.insertRgba(key, thumb_w, thumb_h, &rgba)) |reg| {
                                self.thumb_regions[i] = reg;
                            }
                        }
                    }
                    break;
                }
            }
        }
    }

    fn stepThumbnailDecodeAndUpload(self: *SettingsApp) void {
        self.stepThumbnailDecode();

        // 3. Incrementally upload only dirty row bands into the persistent GPU atlas texture
        if (self.thumb_img.id != 0 and self.thumb_staging.id != 0) {
            if (self.thumb_atlas.takeDirtyRows()) |dirty| {
                const rows = dirty.y1 - dirty.y0;
                if (rows > 0) {
                    sg.writeBufferTransient(.{
                        .src = .{ .data = sg.asRange(dirty.rgba_pixels) },
                        .dst = .{ .buffer = self.thumb_staging },
                    });
                    sg.copyBufferToImage(.{
                        .src = .{
                            .buffer = self.thumb_staging,
                            .bytes_per_row = icon_atlas.atlas_dim * 4,
                        },
                        .dst = .{
                            .image = self.thumb_img,
                            .x = 0,
                            .y = dirty.y0,
                        },
                        .size = .{
                            .width = icon_atlas.atlas_dim,
                            .height = rows,
                        },
                    });
                }
            }
        }
    }
};

fn thumbKey(path: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (path) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h | 1;
}

fn decodeThumbRgba(io: std.Io, alloc: std.mem.Allocator, path: []const u8, out_rgba: *[thumb_bytes]u8) bool {
    var read_buf: [65536]u8 = undefined;
    var img = zigimg.Image.fromFilePath(alloc, io, path, &read_buf) catch return false;
    defer img.deinit(alloc);

    if (img.width == 0 or img.height == 0 or img.width > 8192 or img.height > 8192) return false;
    if (img.pixelFormat() != .rgba32) {
        img.convert(alloc, .rgba32) catch {
            var dst_img = zigimg.Image.create(alloc, img.width, img.height, .rgba32) catch return false;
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

    const dw: usize = @intCast(thumb_w);
    const dh: usize = @intCast(thumb_h);
    const sw_f: f32 = @floatFromInt(img.width);
    const sh_f: f32 = @floatFromInt(img.height);
    const dw_f: f32 = @floatFromInt(dw);
    const dh_f: f32 = @floatFromInt(dh);

    const scale = @max(dw_f / sw_f, dh_f / sh_f);
    const crop_w = dw_f / scale;
    const crop_h = dh_f / scale;
    const src_x0 = (sw_f - crop_w) * 0.5;
    const src_y0 = (sh_f - crop_h) * 0.5;

    const src = img.pixels.rgba32;
    for (0..dh) |dy| {
        const fy = std.math.clamp(src_y0 + (@as(f32, @floatFromInt(dy)) + 0.5) / dh_f * crop_h - 0.5, 0.0, sh_f - 1.0);
        const y0: usize = @intFromFloat(@floor(fy));
        const y1: usize = @min(img.height - 1, y0 + 1);
        const wy = fy - @as(f32, @floatFromInt(y0));
        for (0..dw) |dx| {
            const fx = std.math.clamp(src_x0 + (@as(f32, @floatFromInt(dx)) + 0.5) / dw_f * crop_w - 0.5, 0.0, sw_f - 1.0);
            const x0: usize = @intFromFloat(@floor(fx));
            const x1: usize = @min(img.width - 1, x0 + 1);
            const wx = fx - @as(f32, @floatFromInt(x0));

            const p00 = src[y0 * img.width + x0];
            const p10 = src[y0 * img.width + x1];
            const p01 = src[y1 * img.width + x0];
            const p11 = src[y1 * img.width + x1];

            const w00 = (1.0 - wx) * (1.0 - wy);
            const w10 = wx * (1.0 - wy);
            const w01 = (1.0 - wx) * wy;
            const w11 = wx * wy;

            const off = (dy * dw + dx) * 4;
            out_rgba[off + 0] = @intFromFloat(std.math.clamp(@round(@as(f32, @floatFromInt(p00.r)) * w00 + @as(f32, @floatFromInt(p10.r)) * w10 + @as(f32, @floatFromInt(p01.r)) * w01 + @as(f32, @floatFromInt(p11.r)) * w11), 0.0, 255.0));
            out_rgba[off + 1] = @intFromFloat(std.math.clamp(@round(@as(f32, @floatFromInt(p00.g)) * w00 + @as(f32, @floatFromInt(p10.g)) * w10 + @as(f32, @floatFromInt(p01.g)) * w01 + @as(f32, @floatFromInt(p11.g)) * w11), 0.0, 255.0));
            out_rgba[off + 2] = @intFromFloat(std.math.clamp(@round(@as(f32, @floatFromInt(p00.b)) * w00 + @as(f32, @floatFromInt(p10.b)) * w10 + @as(f32, @floatFromInt(p01.b)) * w01 + @as(f32, @floatFromInt(p11.b)) * w11), 0.0, 255.0));
            out_rgba[off + 3] = 255;
        }
    }
    return true;
}

var app: SettingsApp = .{};

fn init() void {
    sg.setup(.{
        .environment = win.environment(),
        .logger = .{ .func = slog.func },
    });

    app.pass_action.colors[0] = .{
        .load_action = .CLEAR,
        .clear_value = .{ .r = 0.055, .g = 0.067, .b = 0.086, .a = 1.0 },
    };

    app.ui_ctx.setupResources(win.dpiScale());
    app.thumb_atlas = icon_atlas.IconAtlas.init(std.heap.c_allocator) catch .{};
    if (app.thumb_atlas.pixels) |px| {
        app.thumb_img = sg.makeImage(.{
            .width = icon_atlas.atlas_dim,
            .height = icon_atlas.atlas_dim,
            .pixel_format = .RGBA8,
            .usage = .{ .copy_dst = true },
            .data = sg.asRange(px),
            .label = "settings-wp-thumbs",
        });
        app.thumb_view = sg.makeView(.{
            .texture = .{ .image = app.thumb_img },
            .label = "settings-wp-thumbs-view",
        });
        app.thumb_staging = sg.makeBuffer(.{
            .size = @intCast(icon_atlas.atlas_dim * icon_atlas.atlas_dim * 4),
            .usage = .{
                .staging_buffer = true,
                .write_transient = true,
                .copy_src = true,
            },
            .label = "settings-wp-thumbs-staging",
        });
    }
    app.thumb_sampler = sg.makeSampler(.{
        .min_filter = .LINEAR,
        .mag_filter = .LINEAR,
        .wrap_u = .CLAMP_TO_EDGE,
        .wrap_v = .CLAMP_TO_EDGE,
        .label = "settings-wp-thumbs-sampler",
    });
    if (app.io) |io| {
        app.thumb_worker.start(io);
    }
    app.resolveConfigPaths();
    app.loadConfig();
    app.ui_ctx.setThemeMode(app.cfg.theme_mode);
    app.ui_ctx.setAccentColor(app.cfg.accent_color);
    app.scanWallpapers();
    app.refreshOutputs();

    if (builtin.target.os.tag == .linux) {
        _ = app.status.refreshSystem();
        app.vol_pct = std.math.clamp(app.status.audio_pct, 0, 100);
        app.status.refreshWifi();
        app.status.refreshBluetooth();
    }
}

fn buildSidebar(ctx: *ziui.Context) void {
    ctx.label("set_brand", "Desktop Settings", .title, false);
    ctx.separator("set_sb_sep");

    const nav_items = [_]struct { id: []const u8, label: []const u8, tab: usize }{
        .{ .id = "nav_appearance", .label = "Appearance", .tab = @backingInt(Page.appearance) },
        .{ .id = "nav_wallpaper", .label = "Wallpaper", .tab = @backingInt(Page.wallpaper) },
        .{ .id = "nav_sound", .label = "Sound", .tab = @backingInt(Page.sound) },
        .{ .id = "nav_display", .label = "Display", .tab = @backingInt(Page.display) },
        .{ .id = "nav_input", .label = "Input", .tab = @backingInt(Page.input) },
        .{ .id = "nav_network", .label = "Network", .tab = @backingInt(Page.network) },
        .{ .id = "nav_bluetooth", .label = "Bluetooth", .tab = @backingInt(Page.bluetooth) },
        .{ .id = "nav_power", .label = "Power", .tab = @backingInt(Page.power) },
        .{ .id = "nav_shortcuts", .label = "Shortcuts", .tab = @backingInt(Page.shortcuts) },
    };

    for (nav_items) |item| {
        const res = ctx.selectableRow(item.id, item.label, app.shell.active_tab == item.tab);
        if (res.clicked) {
            if (app.shell.active_tab == @backingInt(Page.bluetooth) and item.tab != @backingInt(Page.bluetooth) and app.bt_discovery_started) {
                sys_status.setBluetoothDiscovery(false);
                app.bt_discovery_started = false;
            }
            app.shell.setActiveTab(item.tab, ctx);
            if (item.tab == @backingInt(Page.wallpaper) and app.catalog.count == 0) {
                app.scanWallpapers();
            } else if (item.tab == @backingInt(Page.sound) and builtin.target.os.tag == .linux) {
                _ = app.status.refreshSystem();
                app.vol_pct = std.math.clamp(app.status.audio_pct, 0, 100);
            } else if (item.tab == @backingInt(Page.display) and builtin.target.os.tag == .linux) {
                _ = app.status.refreshSystem();
                app.refreshOutputs();
            } else if (item.tab == @backingInt(Page.network) and builtin.target.os.tag == .linux) {
                app.clearWifiSelection();
                _ = app.status.refreshSystem();
                app.status.refreshWifi();
            } else if (item.tab == @backingInt(Page.bluetooth) and builtin.target.os.tag == .linux) {
                app.clearBtSelection();
                app.status.refreshBluetooth();
            } else if (item.tab == @backingInt(Page.power) and builtin.target.os.tag == .linux) {
                _ = app.status.refreshSystem();
            }
        }
    }
}

fn buildAppearancePage(ctx: *ziui.Context) void {
    ctx.label("ap_title", "Appearance", .title, false);
    ctx.label("ap_sub", "Changes are saved to desktop.conf and applied live by ziui-desktop.", .caption, true);
    ctx.separator("ap_sep1");

    // Theme Mode
    ctx.beginColumn("ap_theme_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("ap_theme_lbl", "Color Theme", .body, false);
    const theme_labels = [_][]const u8{ "Dark", "Light" };
    var theme_idx: usize = if (app.cfg.theme_mode == .light) 1 else 0;
    if (ctx.segmented("ap_theme_seg", &theme_labels, &theme_idx)) {
        app.cfg.theme_mode = if (theme_idx == 1) .light else .dark;
        ctx.setThemeMode(app.cfg.theme_mode);
        app.saveConfig(true);
    }
    ctx.endContainer();

    // Accent Color
    ctx.beginColumn("ap_accent_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("ap_accent_lbl", "Accent Color", .body, false);
    ctx.beginRow("ap_accent_row", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 30.0 },
        .gap = 6,
    });
    for (wallpaper.preset_accents) |preset| {
        const active = (app.cfg.accent_color == preset.rgb);
        var a_buf: [32]u8 = undefined;
        const a_lbl = ziui.formatLabel(&a_buf, "{s}##ap_acc_{s}", .{ preset.name, preset.name }, preset.name);
        if (ctx.button(a_lbl, active)) {
            app.cfg.accent_color = preset.rgb;
            ctx.setAccentColor(preset.rgb);
            app.saveConfig(true);
        }
    }
    ctx.endContainer();
    ctx.endContainer();

    // Taskbar & Popup Motion
    ctx.beginColumn("ap_layout_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 10,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("ap_layout_lbl", "Taskbar & Motion", .body, false);

    var tb_h_buf: [48]u8 = undefined;
    const tb_h_lbl = ziui.formatLabel(&tb_h_buf, "Taskbar Height: {d} px##ap_tb_h", .{app.cfg.taskbar_height}, "Taskbar Height##ap_tb_h");
    if (ctx.sliderInt(tb_h_lbl, &app.cfg.taskbar_height, 32, 52)) {
        app.scheduleDebouncedSave();
    }

    var fade_buf: [56]u8 = undefined;
    const fade_lbl = if (app.cfg.popup_fade_ms == 0)
        "Popup Fade-Out: Off (0 ms)##ap_fade"
    else
        ziui.formatLabel(&fade_buf, "Popup Fade-Out: {d} ms##ap_fade", .{app.cfg.popup_fade_ms}, "Popup Fade-Out##ap_fade");
    if (ctx.sliderInt(fade_lbl, &app.cfg.popup_fade_ms, 0, 500)) {
        app.scheduleDebouncedSave();
    }

    var wanim_buf: [56]u8 = undefined;
    const wanim_lbl = if (app.cfg.window_anim_ms == 0)
        "Window Animations: Off (0 ms)##ap_wanim"
    else
        ziui.formatLabel(&wanim_buf, "Window Animations: {d} ms##ap_wanim", .{app.cfg.window_anim_ms}, "Window Animations##ap_wanim");
    if (ctx.sliderInt(wanim_lbl, &app.cfg.window_anim_ms, 0, 350)) {
        app.scheduleDebouncedSave();
    }
    ctx.endContainer();

    // Icon Theme
    ctx.beginColumn("ap_icon_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("ap_icon_lbl", "Icon Theme", .body, false);

    var cur_preset: usize = 0;
    const cur_theme = app.cfg.iconThemeSlice();
    if (cur_theme.len > 0) {
        for (icon_theme_presets[1..], 1..) |preset, i| {
            if (std.ascii.eqlIgnoreCase(cur_theme, preset)) {
                cur_preset = i;
                break;
            }
        }
    }
    if (ctx.segmented("ap_icon_seg", &icon_theme_presets, &cur_preset)) {
        if (cur_preset == 0) {
            app.cfg.setIconTheme("auto");
        } else {
            app.cfg.setIconTheme(icon_theme_presets[cur_preset]);
        }
        app.syncBuffersFromConfig();
        app.saveConfig(true);
    }

    ctx.beginRow("ap_icon_custom_row", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    _ = ctx.searchInput("##ap_icon_in", "Custom icon theme name...", &app.icon_theme_input, &app.icon_theme_input_len);
    ctx.beginRow("ap_icon_apply_box", .{
        .size_x = .{ .pixels = 96.0 },
        .size_y = .{ .pixels = 28.0 },
    });
    if (ctx.button("Apply##ap_icon_apply", false)) {
        app.cfg.setIconTheme(app.icon_theme_input[0..app.icon_theme_input_len]);
        app.syncBuffersFromConfig();
        app.saveConfig(true);
    }
    ctx.endContainer();
    ctx.endContainer();
    ctx.endContainer();
}

fn buildWallpaperPage(ctx: *ziui.Context) void {
    ctx.label("wp_title", "Wallpaper", .title, false);
    ctx.separator("wp_sep1");

    // Mode & Fit
    ctx.beginColumn("wp_mode_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("wp_mode_lbl", "Display Mode", .body, false);
    const mode_labels = [_][]const u8{ "Solid Color", "Image" };
    var mode_idx: usize = if (app.cfg.mode == .image) 1 else 0;
    if (ctx.segmented("wp_mode_seg", &mode_labels, &mode_idx)) {
        app.cfg.mode = if (mode_idx == 1) .image else .solid;
        app.saveConfig(true);
    }

    if (app.cfg.mode == .image) {
        ctx.label("wp_fit_lbl", "Image Fit", .caption, true);
        const fit_labels = [_][]const u8{ "Cover", "Contain", "Stretch", "Center" };
        var fit_idx: usize = @backingInt(app.cfg.fit);
        if (ctx.segmented("wp_fit_seg", &fit_labels, &fit_idx)) {
            app.cfg.fit = @fromBackingInt(@intCast(fit_idx));
            app.saveConfig(true);
        }
    }
    ctx.endContainer();

    // Solid color presets
    ctx.beginColumn("wp_col_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("wp_col_lbl", "Background Color", .body, false);
    ctx.beginRow("wp_col_row1", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 6,
    });
    if (ctx.button("Theme##wp_col_theme", app.cfg.use_theme_color)) {
        app.cfg.use_theme_color = true;
        if (app.cfg.mode == .image and app.cfg.fit != .contain and app.cfg.fit != .center) {
            app.cfg.mode = .solid;
        }
        app.saveConfig(true);
    }
    for (wallpaper.preset_colors, 0..) |preset, i| {
        const active = !app.cfg.use_theme_color and (app.cfg.color & 0x00FFFFFF) == preset.rgb;
        var id_buf: [32]u8 = undefined;
        const lbl = ziui.formatLabel(&id_buf, "{s}##wp_c_{d}", .{ preset.name, i }, preset.name);
        if (ctx.button(lbl, active)) {
            app.cfg.color = preset.rgb;
            app.cfg.use_theme_color = false;
            if (app.cfg.mode == .image and app.cfg.fit != .contain and app.cfg.fit != .center) {
                app.cfg.mode = .solid;
            }
            app.saveConfig(true);
        }
    }
    ctx.endContainer();
    ctx.endContainer();

    // Image path + scanned library
    ctx.beginColumn("wp_img_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.beginRow("wp_img_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    ctx.label("wp_img_lbl", "Image Path & Library", .body, false);
    _ = ctx.tree.acquireNode("wp_img_sp", .{ .kind = .container, .size_x = .{ .grow = 1.0 }, .size_y = .{ .grow = 1.0 } });
    ctx.beginRow("wp_rescan_box", .{
        .size_x = .{ .pixels = 96.0 },
        .size_y = .{ .pixels = 28.0 },
    });
    if (ctx.button("Rescan##wp_rescan", false)) {
        app.scanWallpapers();
        ctx.showToast("Wallpaper list refreshed", .accent, 1.4);
    }
    ctx.endContainer();
    ctx.endContainer();

    ctx.beginRow("wp_path_row", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    _ = ctx.searchInput("##wp_path_in", "Image path (~/*.png, *.jpg)...", &app.wp_path_input, &app.wp_path_input_len);
    ctx.beginRow("wp_path_set_box", .{
        .size_x = .{ .pixels = 96.0 },
        .size_y = .{ .pixels = 28.0 },
    });
    if (ctx.button("Set Image##wp_path_set", false)) {
        const p = std.mem.trim(u8, app.wp_path_input[0..app.wp_path_input_len], " \t");
        app.cfg.setPath(p);
        if (p.len > 0) app.cfg.mode = .image;
        app.saveConfig(true);
    }
    ctx.endContainer();
    ctx.endContainer();

    if (app.catalog.count == 0) {
        ctx.label("wp_empty", "No images found in ~/Pictures/Wallpapers, ~/Pictures, or /usr/share/backgrounds.", .caption, true);
    } else {
        ctx.beginScrollArea("wp_list", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 8,
        });
        const scroll_idx = ctx.tree.currentParent();
        const scroll_rect = if (scroll_idx != ziui.ui_tree.null_node and scroll_idx < ctx.tree.nodes.len)
            ctx.tree.nodes[scroll_idx].rect
        else
            ziui.Rect{};

        const entries = app.catalog.slice();
        const cols: usize = 3;
        var row_start: usize = 0;
        while (row_start < entries.len) : (row_start += cols) {
            var gr_buf: [24]u8 = undefined;
            const gr_id = ziui.formatLabel(&gr_buf, "wp_gr_{d}", .{row_start}, "wp_gr");
            ctx.beginRow(gr_id, .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 132.0 },
                .gap = 8,
            });
            for (0..cols) |col| {
                const idx = row_start + col;
                if (idx >= entries.len) {
                    var sp_buf: [24]u8 = undefined;
                    const sp_id = ziui.formatLabel(&sp_buf, "wp_sp_{d}_{d}", .{ row_start, col }, "wp_sp");
                    _ = ctx.tree.acquireNode(sp_id, .{
                        .kind = .container,
                        .size_x = .{ .grow = 1.0 },
                        .size_y = .{ .grow = 1.0 },
                    });
                    continue;
                }

                const entry = &entries[idx];
                const selected = (app.cfg.mode == .image and std.mem.eql(u8, app.cfg.pathSlice(), entry.pathSlice()));
                const reg = app.thumb_regions[idx];

                var cd_buf: [24]u8 = undefined;
                const cd_id = ziui.formatLabel(&cd_buf, "wp_cd_{d}", .{idx}, "wp_cd");
                ctx.beginColumn(cd_id, .{
                    .size_x = .{ .grow = 1.0 },
                    .size_y = .{ .grow = 1.0 },
                    .padding = 4,
                    .gap = 4,
                    .draw_bg = true,
                    .draw_border = true,
                    .radius = 6.0,
                });

                var th_buf: [24]u8 = undefined;
                const th_id = ziui.formatLabel(&th_buf, "wp_th_{d}", .{idx}, "wp_th");
                const th_idx = ctx.tree.acquireNode(th_id, .{
                    .kind = .image_box,
                    .size_x = .{ .grow = 1.0 },
                    .size_y = .{ .pixels = 92.0 },
                    .draw_bg = false,
                    .draw_border = false,
                    .radius = 4.0,
                });
                if (th_idx != ziui.ui_tree.null_node and th_idx < ctx.tree.nodes.len) {
                    const tn = &ctx.tree.nodes[th_idx];
                    if (reg) |r_uv| {
                        tn.img_view_id = app.thumb_view.id;
                        tn.img_sampler_id = app.thumb_sampler.id;
                        tn.img_u0 = r_uv.u0;
                        tn.img_v0 = r_uv.v0;
                        tn.img_u1 = r_uv.u1;
                        tn.img_v1 = r_uv.v1;
                    } else {
                        tn.img_view_id = 0;
                        tn.img_sampler_id = 0;
                    }
                }
                var picked = false;
                if (ctx.input.mouse_pressed and !ctx.isPointerCaptured() and th_idx < ctx.tree.nodes.len) {
                    const tr = ctx.tree.nodes[th_idx].rect;
                    const mx = ctx.input.mouse_x;
                    const my = ctx.input.mouse_y;
                    const in_scroll = (scroll_rect.w <= 0.0) or
                        (mx >= scroll_rect.x and mx < scroll_rect.x + scroll_rect.w and my >= scroll_rect.y and my < scroll_rect.y + scroll_rect.h);
                    if (in_scroll and mx >= tr.x and mx < tr.x + tr.w and my >= tr.y and my < tr.y + tr.h) {
                        picked = true;
                    }
                }

                var id_buf: [24]u8 = undefined;
                const rid = ziui.formatLabel(&id_buf, "wp_item_{d}", .{idx}, "wp_item");
                if (ctx.selectableRow(rid, entry.nameSlice(), selected).clicked) {
                    picked = true;
                }
                if (picked) {
                    app.cfg.setPath(entry.pathSlice());
                    app.cfg.mode = .image;
                    app.syncBuffersFromConfig();
                    app.saveConfig(true);
                }

                ctx.endContainer(); // wp_cd
            }
            ctx.endContainer(); // wp_gr
        }
        ctx.endScrollArea();
    }
    ctx.endContainer();
}

fn buildSoundPage(ctx: *ziui.Context) void {
    ctx.label("snd_title", "Sound", .title, false);
    ctx.separator("snd_sep1");

    if (builtin.target.os.tag != .linux) {
        ctx.label("snd_nonlinux", "Hardware audio controls are active on Linux (PipeWire / wpctl).", .body, true);
        return;
    }

    // Audio Output
    ctx.beginColumn("sd_audio_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 10,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("sd_audio_lbl", "Output Volume", .body, false);
    var vol_buf: [40]u8 = undefined;
    const vol_lbl = ziui.formatLabel(&vol_buf, "Volume: {d}%##sd_vol", .{app.vol_pct}, "Volume##sd_vol");
    if (ctx.sliderInt(vol_lbl, &app.vol_pct, 0, 100)) {
        sys_status.setVolume(app.vol_pct);
        app.status.audio_pct = app.vol_pct;
        app.status.audio_muted = false;
    }
    var muted = app.status.audio_muted;
    if (ctx.toggle("Mute Output##sd_mute", &muted)) {
        sys_status.toggleMute();
        app.status.audio_muted = muted;
    }
    ctx.endContainer();
}

fn buildDisplayPage(ctx: *ziui.Context) void {
    ctx.label("disp_title", "Display", .title, false);
    ctx.separator("disp_sep1");

    if (builtin.target.os.tag != .linux) {
        ctx.label("disp_nonlinux", "Multi-display, scale, and backlight controls are active on Linux (Wayland / wlroots).", .body, true);
        return;
    }

    // Monitors list card
    ctx.beginColumn("disp_mon_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.beginRow("disp_mon_hdr", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8,
    });
    var mon_hdr_buf: [48]u8 = undefined;
    const mon_hdr_txt = ziui.formatLabel(&mon_hdr_buf, "Monitors ({d})", .{app.output_count}, "Monitors");
    ctx.label("disp_mon_lbl", mon_hdr_txt, .body, false);
    if (ctx.button("Refresh##disp_ref", false)) {
        app.refreshOutputs();
    }
    ctx.endContainer();

    if (app.output_count == 0) {
        ctx.label("disp_none", "No Wayland outputs reported by zwlr_output_manager_v1.", .caption, true);
    } else {
        for (0..app.output_count) |i| {
            const o = &app.outputs[i];
            var row_id_buf: [24]u8 = undefined;
            const row_id = ziui.formatLabel(&row_id_buf, "disp_m_{d}", .{i}, "disp_m");
            const hz: i32 = @divTrunc(o.refresh_mhz + 500, 1000);
            const pct: i32 = @intFromFloat(@round(@max(1.0, o.scale) * 100.0));
            var desc_buf: [128]u8 = undefined;
            const desc = if (o.enabled != 0)
                ziui.formatLabel(&desc_buf, "{s}  ·  {d}x{d}@{d}Hz  ·  {d}%  ·  ({d}, {d})", .{
                    o.nameSlice(), o.width, o.height, hz, pct, o.x, o.y,
                }, o.nameSlice())
            else
                ziui.formatLabel(&desc_buf, "{s}  ·  Disabled", .{o.nameSlice()}, o.nameSlice());
            const r = ctx.selectableRow(row_id, desc, app.selected_output_idx == i);
            if (r.clicked) {
                app.selected_output_idx = i;
                app.display_scale_pct = std.math.clamp(pct, 100, 300);
            }
        }
    }
    ctx.endContainer();

    // Selected monitor configuration card
    if (app.output_count > 0 and app.selected_output_idx < app.output_count) {
        const sel = &app.outputs[app.selected_output_idx];
        ctx.beginColumn("sd_scale_card", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .fit,
            .padding = 12,
            .gap = 10,
            .draw_bg = true,
            .draw_border = true,
            .radius = 8.0,
        });
        var sc_title_buf: [96]u8 = undefined;
        const sc_title = ziui.formatLabel(&sc_title_buf, "{s} Settings", .{sel.nameSlice()}, "Monitor Settings");
        ctx.label("sd_scale_lbl", sc_title, .body, false);

        if (app.output_count > 1) {
            var en = (sel.enabled != 0);
            const can_disable = !en or app.enabledOutputCount() > 1;
            if (ctx.toggle("Enable Monitor##disp_en", &en)) {
                if (en or can_disable) {
                    sel.enabled = if (en) 1 else 0;
                    app.commitOutputsToConfig(true);
                }
            }
        }

        if (sel.enabled != 0) {
            ctx.beginRow("sd_scale_presets", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 30.0 },
                .gap = 8,
            });
            const scale_presets = [_]i32{ 100, 125, 150, 175, 200 };
            for (scale_presets) |pct| {
                var b_buf: [24]u8 = undefined;
                const b_lbl = ziui.formatLabel(&b_buf, "{d}%##sd_sc_{d}", .{ pct, pct }, "100%##sd_sc");
                if (ctx.button(b_lbl, app.display_scale_pct == pct)) {
                    app.display_scale_pct = pct;
                    sel.scale = @as(f32, @floatFromInt(pct)) / 100.0;
                    app.commitOutputsToConfig(true);
                }
            }
            ctx.endContainer();

            var sc_s_buf: [40]u8 = undefined;
            const sc_s_lbl = ziui.formatLabel(&sc_s_buf, "Scale: {d}%##sd_sc_slider", .{app.display_scale_pct}, "Scale##sd_sc_slider");
            if (ctx.sliderInt(sc_s_lbl, &app.display_scale_pct, 100, 250)) {
                app.display_scale_pct = std.math.clamp(@divTrunc(app.display_scale_pct + 2, 5) * 5, 100, 250);
                sel.scale = @as(f32, @floatFromInt(app.display_scale_pct)) / 100.0;
                app.commitOutputsToConfig(false);
            }

            if (app.output_count > 1) {
                ctx.separator("disp_pos_sep");
                var pos_buf: [64]u8 = undefined;
                const pos_txt = ziui.formatLabel(&pos_buf, "Position: ({d}, {d})  ·  Logical {d}x{d}", .{
                    sel.x, sel.y, sel.logicalWidth(), sel.logicalHeight(),
                }, "Position");
                ctx.label("disp_pos_lbl", pos_txt, .caption, true);

                ctx.beginRow("disp_pos_row", .{
                    .size_x = .{ .grow = 1.0 },
                    .size_y = .{ .pixels = 30.0 },
                    .gap = 6,
                });
                if (ctx.button("Origin##dp_orig", sel.x == 0 and sel.y == 0)) app.arrangeSelectedOutput(.origin);
                if (ctx.button("Right##dp_r", false)) app.arrangeSelectedOutput(.right);
                if (ctx.button("Left##dp_l", false)) app.arrangeSelectedOutput(.left);
                if (ctx.button("Above##dp_u", false)) app.arrangeSelectedOutput(.above);
                if (ctx.button("Below##dp_d", false)) app.arrangeSelectedOutput(.below);
                ctx.endContainer();
            }
        }
        ctx.endContainer();
    }

    // Display Brightness
    ctx.beginColumn("sd_disp_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    var br_buf: [48]u8 = undefined;
    const br_txt = if (app.brightness_pct) |pct|
        ziui.formatLabel(&br_buf, "Backlight Brightness: {d}%", .{pct}, "Backlight Brightness")
    else
        "Backlight Brightness";
    ctx.label("sd_br_lbl", br_txt, .body, false);

    ctx.beginRow("sd_br_row", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 30.0 },
        .gap = 8,
    });
    if (ctx.button("-10%##sd_br_dn10", false)) {
        if (sys_status.adjustBrightness(-10)) |pct| app.brightness_pct = pct;
    }
    if (ctx.button("-5%##sd_br_dn5", false)) {
        if (sys_status.adjustBrightness(-5)) |pct| app.brightness_pct = pct;
    }
    if (ctx.button("+5%##sd_br_up5", false)) {
        if (sys_status.adjustBrightness(5)) |pct| app.brightness_pct = pct;
    }
    if (ctx.button("+10%##sd_br_up10", false)) {
        if (sys_status.adjustBrightness(10)) |pct| app.brightness_pct = pct;
    }
    ctx.endContainer();
    ctx.endContainer();

    // Battery info
    ctx.beginColumn("sd_bat_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 6,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("sd_bat_lbl", "Power", .body, false);
    var bat_buf: [48]u8 = undefined;
    const bat_txt = if (app.status.has_battery)
        ziui.formatLabel(&bat_buf, "Battery {d}% ({s})", .{
            app.status.battery_pct,
            if (app.status.battery_charging) "Charging" else "Discharging",
        }, "Battery")
    else
        "AC Power (no battery detected)";
    ctx.label("sd_bat_val", bat_txt, .caption, true);
    ctx.endContainer();
}

fn buildNetworkPage(ctx: *ziui.Context) void {
    ctx.label("net_title", "Network", .title, false);
    ctx.separator("net_sep1");

    if (builtin.target.os.tag != .linux) {
        ctx.label("net_nonlinux", "Wi-Fi management via NetworkManager (nmcli) is active on Linux.", .body, true);
        return;
    }

    ctx.beginColumn("net_top_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    var st_buf: [96]u8 = undefined;
    const st_txt = switch (app.status.net_kind) {
        .wifi => ziui.formatLabel(&st_buf, "Connected via Wi-Fi: {s}", .{app.status.netNameSlice()}, "Wi-Fi"),
        .ethernet => ziui.formatLabel(&st_buf, "Connected via Ethernet: {s}", .{app.status.netNameSlice()}, "Ethernet"),
        .offline => "Offline",
    };
    ctx.label("net_status", st_txt, .body, false);

    if (app.status.has_wifi_hw) {
        ctx.beginRow("net_ctrl_row", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 30.0 },
            .gap = 8,
        });
        var wifi_en = app.status.wifi_enabled;
        if (ctx.toggle("Wi-Fi Radio##net_wifi_en", &wifi_en)) {
            sys_status.setWifiEnabled(wifi_en);
            app.status.wifi_enabled = wifi_en;
            if (!wifi_en) app.status.wifi_count = 0;
            app.clearWifiSelection();
        }
        _ = ctx.tree.acquireNode("net_sp", .{ .kind = .container, .size_x = .{ .grow = 1.0 }, .size_y = .{ .grow = 1.0 } });
        if (ctx.button("Rescan##net_rescan", false)) {
            sys_status.triggerWifiRescan();
            app.status.refreshWifi();
            app.clearWifiSelection();
        }
        ctx.endContainer();
    } else {
        ctx.label("net_no_wifi", "No Wi-Fi adapter detected.", .caption, true);
    }
    ctx.endContainer();

    if (app.status.has_wifi_hw and app.status.wifi_enabled) {
        ctx.beginColumn("net_list_card", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .padding = 12,
            .gap = 8,
            .draw_bg = true,
            .draw_border = true,
            .radius = 8.0,
        });
        ctx.label("net_list_lbl", "Available Networks", .body, false);

        if (app.status.wifi_count == 0) {
            ctx.label("net_empty", "No networks found. Click Rescan to refresh.", .caption, true);
        } else {
            ctx.beginScrollArea("net_scroll", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .grow = 1.0 },
                .gap = 4,
            });
            for (0..app.status.wifi_count) |i| {
                const net = &app.status.wifi_nets[i];
                var row_lbl_buf: [96]u8 = undefined;
                const row_lbl = ziui.formatLabel(&row_lbl_buf, "{s}{s}  ({d}%{s})", .{
                    if (net.in_use) "* " else "",
                    net.ssidSlice(),
                    net.signal,
                    if (net.secured) ", Secured" else "",
                }, net.ssidSlice());
                var rid_buf: [24]u8 = undefined;
                const rid = ziui.formatLabel(&rid_buf, "net_r_{d}", .{i}, "net_r");
                const selected = app.isWifiSelected(net.ssidSlice());
                const res = ctx.selectableRow(rid, row_lbl, selected or net.in_use);
                if (res.clicked and !net.in_use) {
                    if (net.secured) {
                        app.selectWifiSsid(net.ssidSlice());
                    } else {
                        sys_status.connectWifi(net.ssidSlice(), "");
                        ctx.showToast("Connecting...", .accent, 1.8);
                    }
                }
            }
            ctx.endScrollArea();
        }

        if (app.findSelectedWifi()) |sel_i| {
            ctx.beginRow("net_pwd_row", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 28.0 },
                .gap = 8,
            });
            _ = ctx.searchInput("##net_pwd", "Wi-Fi password...", &app.wifi_pwd_buf, &app.wifi_pwd_len);
            ctx.beginRow("net_conn_box", .{
                .size_x = .{ .pixels = 96.0 },
                .size_y = .{ .pixels = 28.0 },
            });
            if (ctx.button("Connect##net_conn", true)) {
                sys_status.connectWifi(
                    app.status.wifi_nets[sel_i].ssidSlice(),
                    app.wifi_pwd_buf[0..app.wifi_pwd_len],
                );
                app.clearWifiSelection();
                ctx.showToast("Connecting...", .accent, 1.8);
            }
            ctx.endContainer();
            ctx.endContainer();
        }
        ctx.endContainer();
    }
}

fn buildBluetoothPage(ctx: *ziui.Context) void {
    ctx.label("bt_title", "Bluetooth", .title, false);
    ctx.label("bt_sub", "Manage BlueZ adapters, scan nearby devices, and connect or pair peripherals.", .caption, true);
    ctx.separator("bt_sep1");

    if (builtin.target.os.tag != .linux) {
        ctx.label("bt_non_linux", "Bluetooth management is available on Linux desktops via BlueZ.", .body, true);
        return;
    }

    ctx.beginColumn("bt_status_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });

    if (!app.status.has_bluetooth_hw) {
        const st_msg = if (app.status.bt_service_active)
            "No Bluetooth adapter detected."
        else
            "Bluetooth service (bluetoothd) is inactive or unavailable.";
        ctx.label("bt_no_hw", st_msg, .body, true);
        ctx.beginRow("bt_retry_row", .{
            .size_x = .{ .pixels = 120.0 },
            .size_y = .{ .pixels = 28.0 },
        });
        if (ctx.button("Refresh##bt_retry", false)) {
            app.status.refreshBluetooth();
        }
        ctx.endContainer();
        ctx.endContainer();
        return;
    }

    var ad_buf: [96]u8 = undefined;
    const ad_name = if (app.status.bt_adapter_name_len > 0) app.status.btAdapterNameSlice() else "Bluetooth Adapter";
    const ad_lbl = ziui.formatLabel(&ad_buf, "Adapter: {s} ({d} connected)", .{ ad_name, app.status.bt_connected_count }, "Bluetooth Adapter");
    ctx.label("bt_adapter_lbl", ad_lbl, .body, false);

    ctx.beginRow("bt_ctrl_row", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 30.0 },
        .gap = 8,
    });
    var bt_on = app.status.bt_powered;
    if (ctx.toggle("Bluetooth##bt_power_en", &bt_on)) {
        sys_status.setBluetoothPowered(bt_on);
        app.status.bt_powered = bt_on;
        if (!bt_on) {
            app.status.bt_discovering = false;
            app.status.bt_connected_count = 0;
            app.bt_discovery_started = false;
            app.clearBtSelection();
        }
    }
    _ = ctx.tree.acquireNode("bt_sp", .{ .kind = .container, .size_x = .{ .grow = 1.0 }, .size_y = .{ .grow = 1.0 } });
    if (app.status.bt_powered) {
        const scan_lbl = if (app.status.bt_discovering) "Stop Scan##bt_scan" else "Scan Devices##bt_scan";
        if (ctx.button(scan_lbl, app.status.bt_discovering)) {
            const next_disc = !app.status.bt_discovering;
            sys_status.setBluetoothDiscovery(next_disc);
            app.status.bt_discovering = next_disc;
            app.bt_discovery_started = next_disc;
        }
    }
    ctx.endContainer();

    if (app.status.bt_busy) {
        ctx.label("bt_busy_lbl", "Working...", .caption, true);
    } else if (app.status.bt_last_err_len > 0) {
        ctx.labelEllipsis("bt_err_lbl", app.status.btLastErrorSlice(), .caption, true);
    }
    ctx.endContainer(); // bt_status_card

    if (app.status.bt_powered) {
        ctx.beginColumn("bt_list_card", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .padding = 12,
            .gap = 8,
            .draw_bg = true,
            .draw_border = true,
            .radius = 8.0,
        });
        ctx.label("bt_list_lbl", "Devices", .body, false);

        if (app.status.bt_count == 0) {
            const empty_msg = if (app.status.bt_discovering)
                "Scanning for nearby Bluetooth devices..."
            else
                "No devices found. Click Scan Devices to discover nearby peripherals.";
            ctx.label("bt_empty", empty_msg, .caption, true);
        } else {
            ctx.beginScrollArea("bt_scroll", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .grow = 1.0 },
                .gap = 4,
            });
            for (0..app.status.bt_count) |i| {
                const dev = &app.status.bt_devices[i];
                var suffix_buf: [48]u8 = undefined;
                const suffix = if (dev.connected and dev.battery_pct >= 0)
                    ziui.formatLabel(&suffix_buf, "  (Connected, {d}%)", .{dev.battery_pct}, "  (Connected)")
                else if (dev.connected)
                    "  (Connected)"
                else if (dev.paired)
                    "  (Paired)"
                else
                    "  (Available)";
                var row_lbl_buf: [144]u8 = undefined;
                const row_lbl = ziui.formatLabel(&row_lbl_buf, "{s}{s}  [{s}]{s}", .{
                    if (dev.connected) "* " else "",
                    dev.nameSlice(),
                    dev.addrSlice(),
                    suffix,
                }, dev.nameSlice());
                var rid_buf: [24]u8 = undefined;
                const rid = ziui.formatLabel(&rid_buf, "bt_r_{d}", .{i}, "bt_r");
                const selected = app.isBtSelected(dev.pathSlice());
                if (ctx.selectableRow(rid, row_lbl, selected or dev.connected).clicked) {
                    if (selected) {
                        app.clearBtSelection();
                    } else {
                        app.selectBtPath(dev.pathSlice());
                    }
                }
            }
            ctx.endScrollArea();
        }

        if (app.findSelectedBt()) |sel_i| {
            const dev = &app.status.bt_devices[sel_i];
            ctx.beginRow("bt_act_row", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .pixels = 30.0 },
                .gap = 8,
            });
            if (dev.connected) {
                if (ctx.button("Disconnect##bt_disc", false)) {
                    sys_status.disconnectBluetoothDevice(dev.pathSlice());
                    app.status.bt_busy = true;
                    ctx.showToast("Disconnecting...", .neutral, 1.5);
                }
            } else if (dev.paired) {
                if (ctx.button("Connect##bt_conn", true)) {
                    sys_status.connectBluetoothDevice(dev.pathSlice());
                    app.status.bt_busy = true;
                    ctx.showToast("Connecting...", .accent, 1.8);
                }
            } else {
                if (ctx.button("Pair & Connect##bt_pair", true)) {
                    sys_status.pairBluetoothDevice(dev.pathSlice());
                    app.status.bt_busy = true;
                    ctx.showToast("Pairing...", .accent, 2.0);
                }
            }
            if (dev.paired) {
                if (ctx.button("Forget Device##bt_forget", false)) {
                    sys_status.removeBluetoothDevice(dev.pathSlice());
                    app.status.bt_busy = true;
                    app.clearBtSelection();
                    ctx.showToast("Removing device...", .neutral, 1.5);
                }
            }
            ctx.endContainer();
        }
        ctx.endContainer(); // bt_list_card
    }
}

fn buildInputPage(ctx: *ziui.Context) void {
    ctx.label("in_title", "Input Devices", .title, false);
    ctx.label("in_sub", "Configure touchpad, mouse pointer, and keyboard repeat via River input protocols.", .caption, true);
    ctx.separator("in_sep1");

    // Touchpad & Mouse card
    ctx.beginColumn("in_ptr_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("in_ptr_hdr", "Touchpad & Mouse", .body, false);

    ctx.beginRow("in_tap_row", .{ .size_x = .{ .grow = 1.0 }, .size_y = .{ .pixels = 28.0 }, .gap = 12 });
    if (ctx.toggle("Tap to Click##in_tap", &app.cfg.input_tap_to_click)) {
        app.saveConfig(false);
    }
    if (ctx.toggle("Natural Scrolling##in_nat", &app.cfg.input_natural_scroll)) {
        app.saveConfig(false);
    }
    if (ctx.toggle("Disable While Typing##in_dwt", &app.cfg.input_dwt)) {
        app.saveConfig(false);
    }
    ctx.endContainer();

    ctx.beginRow("in_prof_row", .{ .size_x = .{ .grow = 1.0 }, .size_y = .{ .pixels = 30.0 }, .gap = 8 });
    ctx.label("in_prof_lbl", "Acceleration Profile:", .caption, true);
    if (ctx.button("Adaptive##in_prof_adapt", !app.cfg.input_accel_flat)) {
        if (app.cfg.input_accel_flat) {
            app.cfg.input_accel_flat = false;
            app.saveConfig(false);
        }
    }
    if (ctx.button("Flat##in_prof_flat", app.cfg.input_accel_flat)) {
        if (!app.cfg.input_accel_flat) {
            app.cfg.input_accel_flat = true;
            app.saveConfig(false);
        }
    }
    ctx.endContainer();

    var spd_buf: [48]u8 = undefined;
    const spd_lbl = ziui.formatLabel(&spd_buf, "Pointer Speed ({d:.2})", .{app.cfg.input_pointer_accel}, "Pointer Speed");
    ctx.label("in_spd_lbl", spd_lbl, .caption, true);
    var spd_val: f32 = app.cfg.input_pointer_accel;
    if (ctx.slider("in_spd_sl", &spd_val, -1.0, 1.0)) {
        var snapped = @round(spd_val * 20.0) / 20.0;
        if (@abs(snapped) < 0.001) snapped = 0.0;
        if (@abs(snapped - app.cfg.input_pointer_accel) > 0.005) {
            app.cfg.input_pointer_accel = std.math.clamp(snapped, -1.0, 1.0);
            app.scheduleDebouncedSave();
        }
    }
    ctx.endContainer(); // in_ptr_card

    // Keyboard card
    ctx.beginColumn("in_kb_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("in_kb_hdr", "Keyboard", .body, false);

    var rate_buf: [48]u8 = undefined;
    const rate_lbl = ziui.formatLabel(&rate_buf, "Key Repeat Rate ({d} / sec)", .{app.cfg.input_kb_repeat_rate}, "Key Repeat Rate");
    ctx.label("in_rate_lbl", rate_lbl, .caption, true);
    var rate_f: f32 = @floatFromInt(app.cfg.input_kb_repeat_rate);
    if (ctx.slider("in_rate_sl", &rate_f, 10.0, 80.0)) {
        const next_r: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(rate_f))), 10, 80);
        if (next_r != app.cfg.input_kb_repeat_rate) {
            app.cfg.input_kb_repeat_rate = next_r;
            app.scheduleDebouncedSave();
        }
    }

    var delay_buf: [48]u8 = undefined;
    const delay_lbl = ziui.formatLabel(&delay_buf, "Key Repeat Delay ({d} ms)", .{app.cfg.input_kb_repeat_delay}, "Key Repeat Delay");
    ctx.label("in_delay_lbl", delay_lbl, .caption, true);
    var delay_f: f32 = @floatFromInt(app.cfg.input_kb_repeat_delay);
    if (ctx.slider("in_delay_sl", &delay_f, 150.0, 800.0)) {
        const next_d: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(delay_f / 10.0) * 10.0)), 150, 800);
        if (next_d != app.cfg.input_kb_repeat_delay) {
            app.cfg.input_kb_repeat_delay = next_d;
            app.scheduleDebouncedSave();
        }
    }
    ctx.endContainer(); // in_kb_card
}

fn formatPowerDuration(buf: []u8, sec: i32) []const u8 {
    if (sec <= 0) return "Never";
    const s: u32 = @intCast(sec);
    if (s < 60) return ziui.formatLabel(buf, "{d} sec", .{s}, "0 sec");
    const mins = s / 60;
    const rem_s = s % 60;
    if (mins >= 60 and mins % 60 == 0 and rem_s == 0) {
        return ziui.formatLabel(buf, "{d} hr", .{mins / 60}, "1 hr");
    }
    if (rem_s == 0) {
        return ziui.formatLabel(buf, "{d} min", .{mins}, "1 min");
    }
    return ziui.formatLabel(buf, "{d}m {d}s", .{ mins, rem_s }, "1m");
}

fn buildPowerPage(ctx: *ziui.Context) void {
    ctx.label("pw_title", "Power & Idle", .title, false);
    ctx.label("pw_sub", "Saved to desktop.conf and applied live to ziui-idle.", .caption, true);
    ctx.separator("pw_sep1");

    // Power / Battery status card
    ctx.beginColumn("pw_status_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 6,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("pw_status_lbl", "Power Source", .body, false);
    var bat_buf: [64]u8 = undefined;
    const bat_txt = if (app.status.has_battery)
        ziui.formatLabel(&bat_buf, "Battery {d}% ({s})", .{
            app.status.battery_pct,
            if (app.status.battery_charging) "Charging" else "Discharging",
        }, "Battery")
    else
        "AC Power (no battery detected)";
    ctx.label("pw_status_val", bat_txt, .caption, true);
    ctx.endContainer();

    // Auto Lock (Idle) card
    ctx.beginColumn("pw_lock_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    var lock_dur_buf: [32]u8 = undefined;
    var lock_hdr_buf: [64]u8 = undefined;
    const lock_hdr = ziui.formatLabel(&lock_hdr_buf, "Auto Lock Screen: {s}", .{
        formatPowerDuration(&lock_dur_buf, app.cfg.power_lock_sec),
    }, "Auto Lock Screen");
    ctx.label("pw_lock_lbl", lock_hdr, .body, false);

    const lock_presets = [_]struct { label: []const u8, id: []const u8, sec: i32 }{
        .{ .label = "Never", .id = "Never##pw_lk_0", .sec = 0 },
        .{ .label = "1m", .id = "1m##pw_lk_60", .sec = 60 },
        .{ .label = "3m", .id = "3m##pw_lk_180", .sec = 180 },
        .{ .label = "5m", .id = "5m##pw_lk_300", .sec = 300 },
        .{ .label = "10m", .id = "10m##pw_lk_600", .sec = 600 },
        .{ .label = "15m", .id = "15m##pw_lk_900", .sec = 900 },
        .{ .label = "30m", .id = "30m##pw_lk_1800", .sec = 1800 },
    };
    ctx.beginRow("pw_lock_presets", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 30.0 },
        .gap = 6,
    });
    for (lock_presets) |p| {
        if (ctx.button(p.id, app.cfg.power_lock_sec == p.sec)) {
            app.cfg.power_lock_sec = p.sec;
            app.saveConfig(true);
        }
    }
    ctx.endContainer();

    ctx.beginRow("pw_lock_step", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 6,
    });
    if (ctx.button("-30s##pw_lk_dn", false)) {
        app.cfg.power_lock_sec = std.math.clamp(app.cfg.power_lock_sec - 30, 0, 7200);
        app.saveConfig(true);
    }
    if (ctx.button("+30s##pw_lk_up", false)) {
        app.cfg.power_lock_sec = std.math.clamp(app.cfg.power_lock_sec + 30, 0, 7200);
        app.saveConfig(true);
    }
    ctx.endContainer();
    ctx.endContainer();

    // Screen Blank / Off card
    ctx.beginColumn("pw_off_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    var off_dur_buf: [32]u8 = undefined;
    var off_hdr_buf: [64]u8 = undefined;
    const off_hdr = ziui.formatLabel(&off_hdr_buf, "Turn Off Screen: {s}", .{
        formatPowerDuration(&off_dur_buf, app.cfg.power_screen_off_sec),
    }, "Turn Off Screen");
    ctx.label("pw_off_lbl", off_hdr, .body, false);

    const off_presets = [_]struct { label: []const u8, id: []const u8, sec: i32 }{
        .{ .label = "Never", .id = "Never##pw_off_0", .sec = 0 },
        .{ .label = "2m", .id = "2m##pw_off_120", .sec = 120 },
        .{ .label = "5m", .id = "5m##pw_off_300", .sec = 300 },
        .{ .label = "10m", .id = "10m##pw_off_600", .sec = 600 },
        .{ .label = "15m", .id = "15m##pw_off_900", .sec = 900 },
        .{ .label = "30m", .id = "30m##pw_off_1800", .sec = 1800 },
        .{ .label = "60m", .id = "60m##pw_off_3600", .sec = 3600 },
    };
    ctx.beginRow("pw_off_presets", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 30.0 },
        .gap = 6,
    });
    for (off_presets) |p| {
        if (ctx.button(p.id, app.cfg.power_screen_off_sec == p.sec)) {
            app.cfg.power_screen_off_sec = p.sec;
            app.saveConfig(true);
        }
    }
    ctx.endContainer();

    ctx.beginRow("pw_off_step", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 6,
    });
    if (ctx.button("-1m##pw_off_dn", false)) {
        app.cfg.power_screen_off_sec = std.math.clamp(app.cfg.power_screen_off_sec - 60, 0, 7200);
        app.saveConfig(true);
    }
    if (ctx.button("+1m##pw_off_up", false)) {
        app.cfg.power_screen_off_sec = std.math.clamp(app.cfg.power_screen_off_sec + 60, 0, 7200);
        app.saveConfig(true);
    }
    ctx.endContainer();
    ctx.endContainer();

    // Sleep behavior card
    ctx.beginColumn("pw_sleep_card", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 12,
        .gap = 8,
        .draw_bg = true,
        .draw_border = true,
        .radius = 8.0,
    });
    ctx.label("pw_sleep_lbl", "Suspend & Sleep", .body, false);
    var lock_sleep = app.cfg.power_lock_before_sleep;
    if (ctx.toggle("Lock screen before sleep##pw_lock_sleep", &lock_sleep)) {
        app.cfg.power_lock_before_sleep = lock_sleep;
        app.saveConfig(true);
    }
    ctx.endContainer();
}

fn buildShortcutsPage(ctx: *ziui.Context) void {
    ctx.label("sc_title", "Keyboard Shortcuts", .title, false);
    ctx.separator("sc_sep1");

    ctx.beginScrollArea("sc_list", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .gap = 6,
    });
    for (desktop_shortcuts, 0..) |sc, i| {
        var rid_buf: [24]u8 = undefined;
        const rid = ziui.formatLabel(&rid_buf, "sc_r_{d}", .{i}, "sc_r");
        ctx.beginRow(rid, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 30.0 },
            .padding = 6,
            .gap = 12,
            .draw_bg = true,
            .draw_border = true,
            .radius = 6.0,
        });
        var kid_buf: [24]u8 = undefined;
        const kid = ziui.formatLabel(&kid_buf, "sc_k_{d}", .{i}, "sc_k");
        const k_idx = ctx.tree.acquireNode(kid, .{
            .kind = .label,
            .size_x = .{ .pixels = 230.0 },
            .size_y = .{ .grow = 1.0 },
            .text_style = .body,
            .tone = .accent,
        });
        ctx.tree.syncTextCache(k_idx, sc.keys, .body, ctx, ziui.Context.measureStyleText);

        var did_buf: [24]u8 = undefined;
        const did = ziui.formatLabel(&did_buf, "sc_d_{d}", .{i}, "sc_d");
        ctx.label(did, sc.desc, .body, false);
        ctx.endContainer();
    }
    ctx.endScrollArea();

    ctx.separator("sc_sep2");
    var path_buf: [576]u8 = undefined;
    const path_lbl = if (app.cfgFileSlice().len > 0)
        ziui.formatLabel(&path_buf, "Config file: {s}", .{app.cfgFileSlice()}, "Config file")
    else
        "Config file: $XDG_CONFIG_HOME/ziui/desktop.conf";
    ctx.label("sc_cfg_path", path_lbl, .caption, true);
}

fn buildSettingsUi(fb_w: i32, fb_h: i32, logical_w: f32, logical_h: f32, dt: f32) void {
    if (app.pending_save_dirty and app.ui_ctx.elapsed_time >= app.pending_save_at) {
        app.saveConfig(false);
    }

    app.ui_ctx.beginFrame(fb_w, fb_h, logical_w, logical_h, dt);
    app.shell.begin(&app.ui_ctx);
    _ = app.ui_ctx.windowTitleBar("settings_csd", "ziui Settings");

    app.shell.beginBody(&app.ui_ctx);
    if (app.shell.beginPane(&app.ui_ctx)) {
        buildSidebar(&app.ui_ctx);
        app.shell.endPane(&app.ui_ctx);
    }
    app.shell.beginContent(&app.ui_ctx);
    switch (@as(Page, @fromBackingInt(@intCast(@min(app.shell.active_tab, 8))))) {
        .appearance => buildAppearancePage(&app.ui_ctx),
        .wallpaper => buildWallpaperPage(&app.ui_ctx),
        .sound => buildSoundPage(&app.ui_ctx),
        .display => buildDisplayPage(&app.ui_ctx),
        .input => buildInputPage(&app.ui_ctx),
        .network => buildNetworkPage(&app.ui_ctx),
        .bluetooth => buildBluetoothPage(&app.ui_ctx),
        .power => buildPowerPage(&app.ui_ctx),
        .shortcuts => buildShortcutsPage(&app.ui_ctx),
    }
    app.shell.endContent(&app.ui_ctx);
    app.shell.endBody(&app.ui_ctx);
    app.shell.end(&app.ui_ctx);
    app.ui_ctx.endFrame();
}

fn frame() void {
    if (ziui.isFileDialogOpen()) return;

    const dpi = @max(1.0, win.dpiScale());
    const fb_w = win.width();
    const fb_h = win.height();
    const logical_w = win.widthf() / dpi;
    const logical_h = win.heightf() / dpi;
    const dt: f32 = @floatCast(std.math.clamp(win.frameDuration(), 0.0, 0.1));

    const bg = app.ui_ctx.theme.canvas_bg;
    app.pass_action.colors[0].clear_value = .{ .r = bg.r, .g = bg.g, .b = bg.b, .a = 1.0 };

    // Harvest/dispatch background thumbnail decodes & upload dirty rows BEFORE recording draw calls
    app.stepThumbnailDecodeAndUpload();
    buildSettingsUi(fb_w, fb_h, logical_w, logical_h, dt);

    sg.beginPass(.{
        .action = app.pass_action,
        .swapchain = win.swapchain(),
    });
    app.ui_ctx.render();
    sg.endPass();
    sg.commit();
}

fn event(ev: *const ziui.Event) void {
    if (ziui.isFileDialogOpen()) return;
    app.ui_ctx.handleEvent(ev);
    if (ev.kind == .key_down and !ev.key_repeat and !app.ui_ctx.isKeyboardCaptured()) {
        if (ev.key_code == .escape) win.requestQuit();
    }
}

fn needsRedraw() bool {
    return app.ui_ctx.needsRedraw() or app.hasPendingThumbs() or app.pending_save_dirty;
}

fn cleanup() void {
    if (app.pending_save_dirty) {
        app.saveConfig(false);
    }
    app.thumb_worker.deinit();
    if (app.thumb_staging.id != 0) sg.destroyBuffer(app.thumb_staging);
    if (app.thumb_view.id != 0) sg.destroyView(app.thumb_view);
    if (app.thumb_img.id != 0) sg.destroyImage(app.thumb_img);
    if (app.thumb_sampler.id != 0) sg.destroySampler(app.thumb_sampler);
    app.thumb_atlas.deinit();
    app.ui_ctx.shutdownResources();
    sg.shutdown();
}

fn runLinuxMultiSurface() !void {
    const alloc = std.heap.c_allocator;
    var host = try ziui.wayland_multi.MultiSurfaceHost.init();
    defer host.deinit();

    const win_id = try host.createWindow("ziui Settings", 860, 580, false);
    defer host.destroySurface(win_id);

    var shared: ziui.SharedUiResources = .{};
    const init_sz = host.surfaceSize(win_id);
    if (!shared.setupCpuOnly(init_sz.dpi_scale)) return error.SharedResourcesInitFailed;
    defer shared.shutdown();

    app.ui_ctx = try ziui.SurfaceContext.initShared(&shared, alloc, 1024);
    defer app.ui_ctx.deinitSurface();

    app.thumb_atlas = icon_atlas.IconAtlas.init(alloc) catch .{};
    defer app.thumb_atlas.deinit();
    app.thumb_view = .{ .id = host.iconAtlasTexId() };
    app.thumb_sampler = .{ .id = 1 };

    if (app.io) |io| {
        app.thumb_worker.start(io);
    }
    defer app.thumb_worker.deinit();

    app.resolveConfigPaths();
    app.loadConfig();
    app.ui_ctx.setThemeMode(app.cfg.theme_mode);
    app.ui_ctx.setAccentColor(app.cfg.accent_color);
    app.scanWallpapers();
    app.refreshOutputs();

    _ = app.status.refreshSystem();
    app.vol_pct = std.math.clamp(app.status.audio_pct, 0, 100);
    app.status.refreshWifi();
    app.status.refreshBluetooth();
    defer if (app.bt_discovery_started) sys_status.setBluetoothDiscovery(false);

    var quit_requested = false;
    var last_t: f64 = host.monotonicSeconds();
    var last_worker_gen: u32 = sys_status.workerGen();
    var last_bg_poll_t: f64 = last_t;
    var bg_dirty = false;

    while (!quit_requested and !host.isClosed(win_id)) {
        const wants_draw = bg_dirty or host.needsRedraw(win_id) or needsRedraw();
        const ready = host.canDraw(win_id) and wants_draw;
        const timeout_ms: i32 = if (ready) 0 else if (app.hasPendingThumbs() or app.pending_save_dirty) 16 else 500;
        const extra_fds = [_]i32{sys_status.workerFd()};
        var extra_ready = [_]bool{false};
        if (!host.pollWithFds(timeout_ms, &extra_fds, &extra_ready)) break;
        if (extra_ready[0]) sys_status.workerDrain();

        const loop_now = host.monotonicSeconds();
        const cur_worker_gen = sys_status.workerGen();
        const bg_due = (loop_now - last_bg_poll_t >= 2.0);
        if (bg_due or cur_worker_gen != last_worker_gen) {
            if (bg_due) last_bg_poll_t = loop_now;
            if (cur_worker_gen != last_worker_gen) {
                last_worker_gen = cur_worker_gen;
                bg_dirty = true;
            }
            if (app.status.refreshSystemWith(bg_due)) {
                if (app.ui_ctx.active_key == 0) {
                    app.vol_pct = std.math.clamp(app.status.audio_pct, 0, 100);
                }
                bg_dirty = true;
            }
            if (app.shell.active_tab == @backingInt(Page.network) and !app.hasWifiSelection()) {
                app.status.refreshWifiWith(bg_due);
            } else if (app.shell.active_tab == @backingInt(Page.bluetooth)) {
                app.status.refreshBluetoothWith(bg_due);
                bg_dirty = true;
            }
        }

        while (host.nextEvent()) |sev| {
            if (sev.surface_id != win_id) continue;
            if (sev.event.kind == .quit_requested) {
                quit_requested = true;
                continue;
            }
            app.ui_ctx.handleEvent(&sev.event);
            if (sev.event.kind == .key_down and !sev.event.key_repeat and !app.ui_ctx.isKeyboardCaptured()) {
                if (sev.event.key_code == .escape) quit_requested = true;
            }
        }
        host.pollSurfaceIme(win_id, &app.ui_ctx);

        if (app.pending_save_dirty and app.ui_ctx.elapsed_time >= app.pending_save_at) {
            app.saveConfig(false);
        }

        if (host.canDraw(win_id) and (bg_dirty or host.needsRedraw(win_id) or needsRedraw())) {
            bg_dirty = false;
            const now = host.monotonicSeconds();
            const dt = std.math.clamp(@as(f32, @floatCast(now - last_t)), 1.0 / 240.0, 0.05);
            last_t = now;

            app.stepThumbnailDecode();
            if (app.thumb_atlas.takeDirtyRows()) |dirty| {
                const rows = dirty.y1 - dirty.y0;
                if (rows > 0) {
                    host.uploadIconAtlasRows(win_id, dirty.y0, rows, dirty.rgba_pixels);
                }
            }

            const sz = host.surfaceSize(win_id);
            buildSettingsUi(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
            host.syncSurfaceIme(win_id, &app.ui_ctx);
            host.renderSurface(win_id, &app.ui_ctx, app.ui_ctx.theme.canvas_bg);
        }
    }

    if (app.pending_save_dirty) {
        app.saveConfig(false);
    }
}

pub fn main(proc_init: std.process.Init) void {
    app.io = proc_init.io;
    app.env_map = proc_init.environ_map;
    if (builtin.target.os.tag == .linux) {
        runLinuxMultiSurface() catch |err| {
            std.debug.print("ziui-settings: failed to start Wayland host: {s}\n", .{@errorName(err)});
        };
        return;
    }
    win.run(.{
        .init_cb = init,
        .frame_cb = frame,
        .event_cb = event,
        .cleanup_cb = cleanup,
        .needs_redraw_cb = needsRedraw,
        .width = 860,
        .height = 580,
        .high_dpi = true,
        .enable_clipboard = true,
        .sample_count = 4,
        .window_title = "ziui Settings",
    });
}
