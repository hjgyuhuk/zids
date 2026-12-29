const std = @import("std");
const ziui = @import("ziui");
const builtin = @import("builtin");
const input = ziui.input;

pub const max_apps: usize = 512;
pub const max_name_bytes: usize = 64;
pub const max_exec_bytes: usize = 512;
pub const max_icon_bytes: usize = 256;
pub const max_wm_class_bytes: usize = 64;

pub const DesktopApp = struct {
    name_buf: [max_name_bytes]u8 = undefined,
    name_len: u8 = 0,
    exec_buf: [max_exec_bytes]u8 = undefined,
    exec_len: u16 = 0,
    icon_buf: [max_icon_bytes]u8 = undefined,
    icon_len: u16 = 0,
    wm_class_buf: [max_wm_class_bytes]u8 = undefined,
    wm_class_len: u8 = 0,
    terminal: bool = false,

    pub fn nameSlice(self: *const DesktopApp) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn execSlice(self: *const DesktopApp) []const u8 {
        return self.exec_buf[0..self.exec_len];
    }

    pub fn iconSlice(self: *const DesktopApp) []const u8 {
        return self.icon_buf[0..self.icon_len];
    }

    pub fn wmClassSlice(self: *const DesktopApp) []const u8 {
        return self.wm_class_buf[0..self.wm_class_len];
    }

    /// Returns the basename of the first token in `Exec` (e.g. `/usr/lib/firefox/firefox --new` -> `firefox`).
    pub fn execBasename(self: *const DesktopApp) []const u8 {
        const ex = std.mem.trim(u8, self.execSlice(), " \t\"'");
        if (ex.len == 0) return "";
        const sp = std.mem.findScalar(u8, ex, ' ') orelse ex.len;
        const first = std.mem.trim(u8, ex[0..sp], "\"'");
        if (std.mem.findScalarLast(u8, first, '/')) |slash| {
            return first[slash + 1 ..];
        }
        return first;
    }

    /// Returns an ASCII-safe 1-byte uppercase initial for placeholder icon badges.
    pub fn initialByte(self: *const DesktopApp) u8 {
        if (self.name_len == 0) return '?';
        const ch = self.name_buf[0];
        if (ch >= 'a' and ch <= 'z') return ch - 32;
        if (ch >= 33 and ch <= 126) return ch;
        return '*';
    }
};

/// Strips Freedesktop Exec field codes (`%u`, `%U`, `%f`, `%F`, `%i`, `%c`, `%k`, etc.)
/// and collapses redundant spaces. Returns `null` if the stripped command overflows `out_buf`.
pub fn stripExecFieldCodes(raw: []const u8, out_buf: []u8) ?usize {
    var out_len: usize = 0;
    var i: usize = 0;
    while (i < raw.len) {
        if (raw[i] == '%' and i + 1 < raw.len) {
            const next = raw[i + 1];
            if (next == '%') {
                if (out_len >= out_buf.len) return null;
                out_buf[out_len] = '%';
                out_len += 1;
            }
            // Skip `%x` field code
            i += 2;
            continue;
        }
        const ch = raw[i];
        if (ch == ' ' or ch == '\t') {
            if (out_len > 0 and out_buf[out_len - 1] != ' ') {
                if (out_len >= out_buf.len) return null;
                out_buf[out_len] = ' ';
                out_len += 1;
            }
            i += 1;
            continue;
        }
        if (out_len >= out_buf.len) return null;
        out_buf[out_len] = ch;
        out_len += 1;
        i += 1;
    }
    while (out_len > 0 and out_buf[out_len - 1] == ' ') {
        out_len -= 1;
    }
    return out_len;
}

/// Parses a single `.desktop` file's `[Desktop Entry]` section into a `DesktopApp`.
/// Returns `null` if the entry is hidden, `NoDisplay=true`, not `Type=Application`,
/// or missing required `Name` / `Exec` fields.
pub fn parseDesktopEntry(content: []const u8) ?DesktopApp {
    var in_desktop_entry = false;
    var is_app = false;
    var no_display = false;
    var hidden = false;
    var terminal = false;
    var name_slice: []const u8 = "";
    var exec_slice: []const u8 = "";
    var icon_slice: []const u8 = "";
    var wm_class_slice: []const u8 = "";

    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (line[0] == '[') {
            in_desktop_entry = std.mem.eql(u8, line, "[Desktop Entry]");
            continue;
        }
        if (!in_desktop_entry) continue;

        const eq = std.mem.findScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq], " \t");
        const val = std.mem.trim(u8, line[eq + 1 ..], " \t");

        if (std.mem.eql(u8, key, "Type")) {
            is_app = std.mem.eql(u8, val, "Application");
        } else if (std.mem.eql(u8, key, "NoDisplay")) {
            no_display = std.mem.eql(u8, val, "true");
        } else if (std.mem.eql(u8, key, "Hidden")) {
            hidden = std.mem.eql(u8, val, "true");
        } else if (std.mem.eql(u8, key, "Terminal")) {
            terminal = std.mem.eql(u8, val, "true");
        } else if (std.mem.eql(u8, key, "Name") and name_slice.len == 0) {
            name_slice = val;
        } else if (std.mem.eql(u8, key, "Exec") and exec_slice.len == 0) {
            exec_slice = val;
        } else if (std.mem.eql(u8, key, "Icon") and icon_slice.len == 0) {
            icon_slice = val;
        } else if (std.mem.eql(u8, key, "StartupWMClass") and wm_class_slice.len == 0) {
            wm_class_slice = val;
        }
    }

    if (!is_app or no_display or hidden or name_slice.len == 0 or exec_slice.len == 0) {
        return null;
    }

    var app: DesktopApp = .{ .terminal = terminal };
    const n_name = input.clampToUtf8Boundary(name_slice, max_name_bytes);
    @memcpy(app.name_buf[0..n_name], name_slice[0..n_name]);
    app.name_len = @intCast(n_name);

    const n_exec = stripExecFieldCodes(exec_slice, &app.exec_buf) orelse return null;
    if (n_exec == 0) return null;
    app.exec_len = @intCast(n_exec);

    const n_icon = input.clampToUtf8Boundary(icon_slice, max_icon_bytes);
    @memcpy(app.icon_buf[0..n_icon], icon_slice[0..n_icon]);
    app.icon_len = @intCast(n_icon);

    const n_wmc = input.clampToUtf8Boundary(wm_class_slice, max_wm_class_bytes);
    @memcpy(app.wm_class_buf[0..n_wmc], wm_class_slice[0..n_wmc]);
    app.wm_class_len = @intCast(n_wmc);
    return app;
}

pub fn containsCaseInsensitive(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var matched = true;
        for (0..needle.len) |j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(needle[j])) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}

pub fn appMatchesQuery(app: *const DesktopApp, query: []const u8) bool {
    const q = std.mem.trim(u8, query, " \t");
    if (q.len == 0) return true;
    return containsCaseInsensitive(app.nameSlice(), q) or
        containsCaseInsensitive(app.execSlice(), q);
}

fn appLessThan(_: void, a: DesktopApp, b: DesktopApp) bool {
    const an = a.nameSlice();
    const bn = b.nameSlice();
    const min_len = @min(an.len, bn.len);
    for (0..min_len) |i| {
        const ca = std.ascii.toLower(an[i]);
        const cb = std.ascii.toLower(bn[i]);
        if (ca != cb) return ca < cb;
    }
    return an.len < bn.len;
}

const linux_ffi = if (builtin.target.os.tag == .linux) struct {
    const DesktopFileCb = *const fn (?*anyopaque, [*]const u8, usize) callconv(.c) void;
    extern fn ziui_river_desktop_dirs_stamp() u64;
    extern fn ziui_river_scan_desktop_apps(cb: DesktopFileCb, user_data: ?*anyopaque) void;
} else struct {};

pub const AppRegistry = struct {
    apps: [max_apps]DesktopApp = @splat(.{}),
    count: usize = 0,
    last_dirs_stamp: u64 = 0,

    pub fn clear(self: *AppRegistry) void {
        self.count = 0;
    }

    pub fn slice(self: *const AppRegistry) []const DesktopApp {
        return self.apps[0..self.count];
    }

    pub fn addFromDesktopContent(self: *AppRegistry, content: []const u8) void {
        if (self.count >= max_apps) return;
        const app = parseDesktopEntry(content) orelse return;
        // Deduplicate by exact application name (user-local entries scanned first override system entries)
        for (self.apps[0..self.count]) |existing| {
            if (std.mem.eql(u8, existing.nameSlice(), app.nameSlice())) return;
        }
        self.apps[self.count] = app;
        self.count += 1;
    }

    pub fn sortByName(self: *AppRegistry) void {
        std.mem.sort(DesktopApp, self.apps[0..self.count], {}, appLessThan);
    }

    fn scanCallback(user_data: ?*anyopaque, data: [*]const u8, len: usize) callconv(.c) void {
        const self: *AppRegistry = @ptrCast(@alignCast(user_data orelse return));
        self.addFromDesktopContent(data[0..len]);
    }

    /// Scans user/system/Flatpak `.desktop` directories on Linux and records their mtime stamp.
    pub fn scanSystem(self: *AppRegistry) void {
        self.clear();
        if (builtin.target.os.tag == .linux) {
            self.last_dirs_stamp = linux_ffi.ziui_river_desktop_dirs_stamp();
            linux_ffi.ziui_river_scan_desktop_apps(scanCallback, self);
            self.sortByName();
        }
    }

    /// Resolves a Wayland `app_id` (e.g. `firefox`, `org.gnome.Nautilus`, `foot`) to the
    /// matching `.desktop` entry's `Icon=` value, if present.
    pub fn findIconForAppId(self: *const AppRegistry, app_id: []const u8) ?[]const u8 {
        const id = std.mem.trim(u8, app_id, " \t");
        if (id.len == 0) return null;

        // 1. Exact case-insensitive StartupWMClass match
        for (self.apps[0..self.count]) |*app| {
            if (app.icon_len == 0) continue;
            if (app.wm_class_len > 0 and std.ascii.eqlIgnoreCase(app.wmClassSlice(), id)) {
                return app.iconSlice();
            }
        }
        // 2. Exact case-insensitive Icon or Exec basename match
        for (self.apps[0..self.count]) |*app| {
            if (app.icon_len == 0) continue;
            if (std.ascii.eqlIgnoreCase(app.iconSlice(), id) or
                std.ascii.eqlIgnoreCase(app.execBasename(), id))
            {
                return app.iconSlice();
            }
        }
        // 3. Last dot segment of reverse-DNS app_id (e.g. `org.gnome.Nautilus` -> `Nautilus`)
        if (std.mem.findScalarLast(u8, id, '.')) |dot| {
            const tail = id[dot + 1 ..];
            if (tail.len > 0) {
                for (self.apps[0..self.count]) |*app| {
                    if (app.icon_len == 0) continue;
                    if (std.ascii.eqlIgnoreCase(app.execBasename(), tail) or
                        std.ascii.eqlIgnoreCase(app.iconSlice(), tail) or
                        std.ascii.eqlIgnoreCase(app.nameSlice(), tail))
                    {
                        return app.iconSlice();
                    }
                }
            }
        }
        return null;
    }

    /// Re-scans only if any watched `.desktop` directory's mtime changed since the last scan.
    pub fn refreshIfChanged(self: *AppRegistry) bool {
        if (builtin.target.os.tag != .linux) return false;
        const stamp = linux_ffi.ziui_river_desktop_dirs_stamp();
        if (stamp == self.last_dirs_stamp and self.count > 0) return false;
        self.scanSystem();
        return true;
    }
};

test "parseDesktopEntry parses standard application, strips Exec codes, and skips NoDisplay" {
    const firefox =
        \\[Desktop Entry]
        \\Type=Application
        \\Name=Firefox Web Browser
        \\Exec=/usr/lib/firefox/firefox %u
        \\Icon=firefox
        \\Terminal=false
        \\[Desktop Action new-window]
        \\Name=Open a New Window
        \\Exec=firefox --new-window
    ;
    const parsed = parseDesktopEntry(firefox) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Firefox Web Browser", parsed.nameSlice());
    try std.testing.expectEqualStrings("/usr/lib/firefox/firefox", parsed.execSlice());
    try std.testing.expectEqualStrings("firefox", parsed.iconSlice());
    try std.testing.expect(!parsed.terminal);

    const hidden_entry =
        \\[Desktop Entry]
        \\Type=Application
        \\Name=Hidden Helper
        \\Exec=/usr/bin/helper
        \\NoDisplay=true
    ;
    try std.testing.expectEqual(@as(?DesktopApp, null), parseDesktopEntry(hidden_entry));
}

test "AppRegistry deduplicates, sorts alphabetically, and matches case-insensitively" {
    var reg: AppRegistry = .{};
    reg.addFromDesktopContent("[Desktop Entry]\nType=Application\nName=Zed\nExec=zed %F\n");
    reg.addFromDesktopContent("[Desktop Entry]\nType=Application\nName=Alacritty\nExec=alacritty\n");
    reg.addFromDesktopContent("[Desktop Entry]\nType=Application\nName=Alacritty\nExec=alacritty-dup\n");
    reg.sortByName();

    try std.testing.expectEqual(@as(usize, 2), reg.count);
    try std.testing.expectEqualStrings("Alacritty", reg.apps[0].nameSlice());
    try std.testing.expectEqualStrings("alacritty", reg.apps[0].execSlice());
    try std.testing.expectEqualStrings("Zed", reg.apps[1].nameSlice());
    try std.testing.expect(appMatchesQuery(&reg.apps[0], "alac"));
    try std.testing.expect(!appMatchesQuery(&reg.apps[0], "firefox"));
}

test "AppRegistry matches Wayland app_id via StartupWMClass, Exec basename, and reverse-DNS tail" {
    var reg: AppRegistry = .{};
    reg.addFromDesktopContent(
        \\[Desktop Entry]
        \\Type=Application
        \\Name=Firefox
        \\Exec=/usr/lib/firefox/firefox %u
        \\Icon=firefox-nightly
        \\StartupWMClass=firefox-default
    );
    reg.addFromDesktopContent(
        \\[Desktop Entry]
        \\Type=Application
        \\Name=Files
        \\Exec=nautilus --new-window
        \\Icon=system-file-manager
    );

    try std.testing.expectEqualStrings("firefox-nightly", reg.findIconForAppId("firefox-default").?);
    try std.testing.expectEqualStrings("firefox-nightly", reg.findIconForAppId("firefox").?);
    try std.testing.expectEqualStrings("system-file-manager", reg.findIconForAppId("org.gnome.Nautilus").?);
    try std.testing.expectEqual(@as(?[]const u8, null), reg.findIconForAppId("unknown-app"));
}
