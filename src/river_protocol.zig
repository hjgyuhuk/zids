const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const wm_state = @import("wm_state.zig");

pub const WinId = wm_state.WinId;
pub const OutId = wm_state.OutId;
pub const SeatId = wm_state.SeatId;
pub const ShellId = wm_state.ShellId;

pub const PointerAction = enum(i32) {
    move = 1,
    resize = 2,
};

pub const KeyAction = enum(i32) {
    close = 1,
    cycle_focus = 2,
    spawn_term = 3,
    exit_session = 4,
    vol_up = 5,
    vol_down = 6,
    vol_mute = 7,
    bright_up = 8,
    bright_down = 9,
    screenshot_full = 10,
    screenshot_region = 11,
    switcher_alt_next = 12,
    switcher_alt_prev = 13,
    switcher_super_next = 14,
    switcher_super_prev = 15,
    snap_left = 16,
    snap_right = 17,
    snap_up = 18,
    snap_down = 19,
    start_menu = 20,
    toggle_fullscreen = 21,
    lock_screen = 22,
};

pub const RiverEvent = union(enum) {
    unavailable,
    finished,
    manage_start,
    render_start,

    window_created: WinId,
    window_closed: WinId,
    window_dimensions: struct { id: WinId, w: i32, h: i32 },
    window_dimensions_hint: struct { id: WinId, min_w: i32, min_h: i32, max_w: i32, max_h: i32 },
    window_title: struct { id: WinId, len: u32, buf: [96]u8 },
    window_app_id: struct { id: WinId, len: u32, buf: [96]u8 },
    window_move_req: struct { id: WinId, seat: SeatId },
    window_resize_req: struct { id: WinId, seat: SeatId, edges: i32 },
    window_minimize_req: WinId,
    window_maximize_req: WinId,
    window_unmaximize_req: WinId,
    window_deco_hint: struct { id: WinId, hint: u32 },
    window_fullscreen_req: struct { id: WinId, output: ?OutId },
    window_exit_fullscreen_req: WinId,

    output_created: OutId,
    output_removed: OutId,
    output_position: struct { id: OutId, x: i32, y: i32 },
    output_dimensions: struct { id: OutId, w: i32, h: i32 },

    seat_created: SeatId,
    seat_removed: SeatId,
    seat_window_interaction: struct { seat: SeatId, win: WinId },
    seat_pointer_enter: struct { seat: SeatId, win: WinId },
    seat_pointer_leave: SeatId,
    seat_op_delta: struct { seat: SeatId, dx: i32, dy: i32 },
    seat_op_release: SeatId,
    seat_pointer_pos: struct { seat: SeatId, x: i32, y: i32 },

    ptr_bind_pressed: struct { seat: SeatId, action: PointerAction },
    ptr_bind_released: struct { seat: SeatId, action: PointerAction },
    key_bind_pressed: struct { seat: SeatId, action: KeyAction },
};

pub const InputConfig = extern struct {
    tap_to_click: bool = true,
    natural_scroll: bool = true,
    disable_while_typing: bool = true,
    accel_flat: bool = false,
    pointer_accel: f32 = 0.0,
    kb_repeat_rate: i32 = 35,
    kb_repeat_delay: i32 = 300,
};

const ZiuiRiverEvent = extern struct {
    kind: i32,
    id: i32,
    aux_id: i32,
    a: i32,
    b: i32,
    c: i32,
    d: i32,
    text_len: u32,
    text: [96]u8,
};

const linux_ffi = if (builtin.target.os.tag == .linux) struct {
    extern fn ziui_river_init(wl_display_ptr: *anyopaque) bool;
    extern fn ziui_river_shutdown() void;
    extern fn ziui_river_input_init(wl_display_ptr: *anyopaque) bool;
    extern fn ziui_river_input_apply(cfg: *const InputConfig) void;
    extern fn ziui_river_input_shutdown() void;
    extern fn ziui_river_pop_event(out_ev: *ZiuiRiverEvent) bool;

    extern fn ziui_river_manage_finish() void;
    extern fn ziui_river_manage_dirty() void;
    extern fn ziui_river_render_finish() void;
    extern fn ziui_river_exit_session() void;

    extern fn ziui_river_seat_enable_bindings(seat_id: i32) void;
    extern fn ziui_river_seat_focus_window(seat_id: i32, win_id: i32) void;
    extern fn ziui_river_seat_focus_shell_surface(seat_id: i32, shell_id: i32) void;
    extern fn ziui_river_seat_clear_focus(seat_id: i32) void;
    extern fn ziui_river_seat_op_start_pointer(seat_id: i32) void;
    extern fn ziui_river_seat_op_end(seat_id: i32) void;

    extern fn ziui_river_window_propose_dimensions(win_id: i32, w: i32, h: i32) void;
    extern fn ziui_river_window_hide(win_id: i32) void;
    extern fn ziui_river_window_show(win_id: i32) void;
    extern fn ziui_river_window_close(win_id: i32) void;
    extern fn ziui_river_window_inform_resize_start(win_id: i32) void;
    extern fn ziui_river_window_inform_resize_end(win_id: i32) void;
    extern fn ziui_river_window_set_position(win_id: i32, x: i32, y: i32) void;
    extern fn ziui_river_window_place_top(win_id: i32) void;
    extern fn ziui_river_window_set_borders(win_id: i32, edges: u32, width: i32, r: u32, g: u32, b: u32, a: u32) void;
    extern fn ziui_river_window_set_clip_box(win_id: i32, x: i32, y: i32, w: i32, h: i32) void;
    extern fn ziui_river_window_use_ssd(win_id: i32) void;
    extern fn ziui_river_window_use_csd(win_id: i32) void;
    extern fn ziui_river_window_set_capabilities(win_id: i32, caps: u32) void;
    extern fn ziui_river_window_inform_maximized(win_id: i32) void;
    extern fn ziui_river_window_inform_unmaximized(win_id: i32) void;
    extern fn ziui_river_window_inform_fullscreen(win_id: i32) void;
    extern fn ziui_river_window_inform_not_fullscreen(win_id: i32) void;
    extern fn ziui_river_window_fullscreen(win_id: i32, out_id: i32) void;
    extern fn ziui_river_window_exit_fullscreen(win_id: i32) void;
    extern fn ziui_river_window_set_tiled(win_id: i32, edges: u32) void;
    extern fn ziui_river_window_attach_decoration(win_id: i32, wl_surface_ptr: *anyopaque) bool;
    extern fn ziui_river_window_destroy_decoration(win_id: i32) void;
    extern fn ziui_river_window_set_decoration_offset(win_id: i32, x: i32, y: i32) void;
    extern fn ziui_river_window_sync_decoration_commit(win_id: i32) void;
    extern fn ziui_river_window_attach_decoration_below(win_id: i32, wl_surface_ptr: *anyopaque) bool;
    extern fn ziui_river_window_destroy_decoration_below(win_id: i32) void;
    extern fn ziui_river_window_set_decoration_below_offset(win_id: i32, x: i32, y: i32) void;
    extern fn ziui_river_window_sync_decoration_below_commit(win_id: i32) void;
    extern fn ziui_river_window_destroy(win_id: i32) void;
    extern fn ziui_river_output_destroy(out_id: i32) void;
    extern fn ziui_river_seat_destroy(seat_id: i32) void;

    extern fn ziui_river_attach_shell_surface(wl_surface_ptr: *anyopaque) i32;
    extern fn ziui_river_shell_set_position(shell_id: i32, x: i32, y: i32) void;
    extern fn ziui_river_shell_place_top(shell_id: i32) void;
    extern fn ziui_river_shell_place_bottom(shell_id: i32) void;
    extern fn ziui_river_shell_sync_next_commit(shell_id: i32) void;
    extern fn ziui_river_shell_destroy(shell_id: i32) void;
    extern fn ziui_river_ignore_sigchld() void;
    extern fn ziui_river_init_session_env() void;
    extern fn ziui_river_spawn_terminal() void;
    extern fn ziui_river_spawn_command(cmd: [*]const u8, len: usize, in_terminal: bool) void;
    extern fn ziui_river_local_clock(out_hour: *i32, out_min: *i32, out_sec: *i32, out_msec: *i32, out_epoch_min: *i64) void;
    extern fn ziui_river_config_watch_init(dir_path: [*]const u8, len: usize) i32;
    extern fn ziui_river_config_watch_drain(fd: i32) bool;
    extern fn ziui_river_config_watch_close(fd: i32) void;
    extern fn ziui_wlr_apply_output_scale(scale: f32) bool;
    extern fn ziui_wlr_apply_outputs(rules: ?[*]const WlrOutputRule, rule_count: i32, fallback_scale: f32) bool;
    extern fn ziui_wlr_list_outputs(out_buf: [*]WlrOutputInfo, max_count: i32) i32;
    extern fn ziui_wlr_query_primary_output(out_scale: *f32, out_name: [*]u8, name_cap: usize) bool;
} else struct {};

pub const LocalClock = struct {
    hour: i32 = 0,
    min: i32 = 0,
    sec: i32 = 0,
    msec: i32 = 0,
    epoch_min: i64 = 0,
};

pub const WlrOutputInfo = extern struct {
    name: [64]u8 = @splat(0),
    enabled: i32 = 1,
    width: i32 = 0,
    height: i32 = 0,
    refresh_mhz: i32 = 0,
    x: i32 = 0,
    y: i32 = 0,
    scale: f32 = 1.0,

    pub fn nameSlice(self: *const WlrOutputInfo) []const u8 {
        const end = std.mem.indexOfScalar(u8, &self.name, 0) orelse self.name.len;
        return self.name[0..end];
    }

    pub fn logicalWidth(self: *const WlrOutputInfo) i32 {
        const sc = @max(1.0, self.scale);
        return @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(@max(1, self.width))) / sc))));
    }

    pub fn logicalHeight(self: *const WlrOutputInfo) i32 {
        const sc = @max(1.0, self.scale);
        return @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(@max(1, self.height))) / sc))));
    }
};

pub const WlrOutputRule = extern struct {
    name: [64]u8 = @splat(0),
    enabled: i32 = 1,
    x: i32 = 0,
    y: i32 = 0,
    scale: f32 = 1.0,

    pub fn setName(self: *WlrOutputRule, n: []const u8) void {
        self.name = @splat(0);
        const len = @min(n.len, self.name.len - 1);
        @memcpy(self.name[0..len], n[0..len]);
    }
};

pub const PrimaryDisplayInfo = struct {
    scale: f32 = 1.0,
    name: []const u8 = "Output",
};

pub fn applyDisplayScale(scale: f32) bool {
    if (builtin.target.os.tag != .linux) return false;
    return linux_ffi.ziui_wlr_apply_output_scale(scale);
}

pub fn applyDisplayOutputs(rules: []const WlrOutputRule, fallback_scale: f32) bool {
    if (builtin.target.os.tag != .linux) return false;
    const ptr: ?[*]const WlrOutputRule = if (rules.len > 0) rules.ptr else null;
    return linux_ffi.ziui_wlr_apply_outputs(ptr, @intCast(rules.len), fallback_scale);
}

pub fn listDisplayOutputs(out_buf: []WlrOutputInfo) usize {
    if (builtin.target.os.tag != .linux or out_buf.len == 0) return 0;
    const n = linux_ffi.ziui_wlr_list_outputs(out_buf.ptr, @intCast(out_buf.len));
    return if (n > 0) @intCast(n) else 0;
}

pub fn queryPrimaryDisplay(name_buf: []u8) ?PrimaryDisplayInfo {
    if (builtin.target.os.tag != .linux or name_buf.len == 0) return null;
    var sc: f32 = 1.0;
    name_buf[0] = 0;
    if (!linux_ffi.ziui_wlr_query_primary_output(&sc, name_buf.ptr, name_buf.len)) return null;
    const end = std.mem.indexOfScalar(u8, name_buf, 0) orelse name_buf.len;
    return .{
        .scale = sc,
        .name = if (end > 0) name_buf[0..end] else "Output",
    };
}

pub fn ignoreSigchld() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_ignore_sigchld();
}

pub fn initSessionEnv() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_init_session_env();
}

pub fn spawnTerminalDetached() void {
    if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_spawn_terminal();
}

pub fn spawnCommandDetached(cmd: []const u8, in_terminal: bool) void {
    if (builtin.target.os.tag == .linux and cmd.len > 0) {
        linux_ffi.ziui_river_spawn_command(cmd.ptr, cmd.len, in_terminal);
    }
}

/// Launches `ziui-settings`, preferring the sibling binary next to the running `ziui-desktop` executable.
pub fn spawnSettingsDetached() void {
    if (builtin.target.os.tag != .linux) return;
    var exe_buf: [512]u8 = undefined;
    const rc = std.os.linux.readlink("/proc/self/exe", &exe_buf, exe_buf.len);
    const err = std.os.linux.errno(rc);
    if (err == .SUCCESS and rc > 0 and rc <= exe_buf.len) {
        const exe_path = exe_buf[0..rc];
        if (std.mem.findScalarLast(u8, exe_path, '/')) |slash| {
            const self_dir = exe_path[0..slash];
            var cmd_buf: [1024]u8 = undefined;
            if (std.mem.print(&cmd_buf, "if [ -x '{s}/ziui-settings' ]; then exec '{s}/ziui-settings'; elif command -v ziui-settings >/dev/null 2>&1; then exec ziui-settings; fi", .{ self_dir, self_dir })) |cmd| {
                spawnCommandDetached(cmd, false);
                return;
            } else |_| {}
        }
    }
    spawnCommandDetached("ziui-settings", false);
}

pub fn initInputConfig(wl_display_ptr: *anyopaque) bool {
    if (builtin.target.os.tag != .linux) return false;
    return linux_ffi.ziui_river_input_init(wl_display_ptr);
}

pub fn applyInputConfig(cfg: *const InputConfig) void {
    if (builtin.target.os.tag != .linux) return;
    linux_ffi.ziui_river_input_apply(cfg);
}

pub fn shutdownInputConfig() void {
    if (builtin.target.os.tag != .linux) return;
    linux_ffi.ziui_river_input_shutdown();
}

pub fn initConfigWatch(dir_path: []const u8) i32 {
    if (builtin.target.os.tag != .linux or dir_path.len == 0) return -1;
    return linux_ffi.ziui_river_config_watch_init(dir_path.ptr, dir_path.len);
}

pub fn drainConfigWatch(fd: i32) bool {
    if (builtin.target.os.tag != .linux or fd < 0) return false;
    return linux_ffi.ziui_river_config_watch_drain(fd);
}

pub fn closeConfigWatch(fd: i32) void {
    if (builtin.target.os.tag != .linux or fd < 0) return;
    linux_ffi.ziui_river_config_watch_close(fd);
}

/// Locks the Wayland session, preferring the sibling `waylock` binary next to `ziui-desktop`.
pub fn lockScreen() void {
    if (builtin.target.os.tag != .linux) return;
    var exe_buf: [512]u8 = undefined;
    const rc = std.os.linux.readlink("/proc/self/exe", &exe_buf, exe_buf.len);
    const err = std.os.linux.errno(rc);
    if (err == .SUCCESS and rc > 0 and rc <= exe_buf.len) {
        const exe_path = exe_buf[0..rc];
        if (std.mem.findScalarLast(u8, exe_path, '/')) |slash| {
            const self_dir = exe_path[0..slash];
            var cmd_buf: [1024]u8 = undefined;
            if (std.mem.print(&cmd_buf, "if [ -x '{s}/waylock' ]; then exec '{s}/waylock' -ignore-empty-password; " ++
                "elif command -v waylock >/dev/null 2>&1; then exec waylock -ignore-empty-password; " ++
                "elif command -v swaylock >/dev/null 2>&1; then exec swaylock -f; " ++
                "elif command -v hyprlock >/dev/null 2>&1; then exec hyprlock; " ++
                "fi", .{ self_dir, self_dir })) |cmd|
            {
                spawnCommandDetached(cmd, false);
                return;
            } else |_| {}
        }
    }
    spawnCommandDetached(
        "if command -v waylock >/dev/null 2>&1; then exec waylock -ignore-empty-password; " ++
            "elif command -v swaylock >/dev/null 2>&1; then exec swaylock -f; " ++
            "elif command -v hyprlock >/dev/null 2>&1; then exec hyprlock; " ++
            "fi",
        false,
    );
}

/// Restarts `ziui-idle` (or fallback `swayidle`) with the active lock & screen-off timeouts from `desktop.conf`.
pub fn applyIdleConfig(lock_sec: i32, screen_off_sec: i32, lock_before_sleep: bool) void {
    if (builtin.target.os.tag != .linux) return;

    const clamped_lock = std.math.clamp(lock_sec, 0, 7200);
    const clamped_off = std.math.clamp(screen_off_sec, 0, 7200);
    if (clamped_lock == 0 and clamped_off == 0 and !lock_before_sleep) {
        spawnCommandDetached("pkill -u \"$(id -u)\" -x ziui-idle 2>/dev/null || true; pkill -u \"$(id -u)\" -x swayidle 2>/dev/null || true", false);
        return;
    }

    var exe_buf: [512]u8 = undefined;
    var self_dir: []const u8 = "";
    const rc = std.os.linux.readlink("/proc/self/exe", &exe_buf, exe_buf.len);
    if (std.os.linux.errno(rc) == .SUCCESS and rc > 0 and rc <= exe_buf.len) {
        const exe_path = exe_buf[0..rc];
        if (std.mem.findScalarLast(u8, exe_path, '/')) |slash| {
            self_dir = exe_path[0..slash];
        }
    }

    var cmd_buf: [2048]u8 = undefined;
    var len: usize = 0;

    const p1 = std.mem.print(cmd_buf[len..], "pkill -u \"$(id -u)\" -x ziui-idle 2>/dev/null || true; " ++
        "pkill -u \"$(id -u)\" -x swayidle 2>/dev/null || true; " ++
        "IDLE_BIN=''; USE_BUILTIN_DPMS=0; " ++
        "if [ -n '{s}' ] && [ -x '{s}/ziui-idle' ]; then IDLE_BIN='{s}/ziui-idle'; USE_BUILTIN_DPMS=1; " ++
        "elif command -v ziui-idle >/dev/null 2>&1; then IDLE_BIN=\"$(command -v ziui-idle)\"; USE_BUILTIN_DPMS=1; " ++
        "elif command -v swayidle >/dev/null 2>&1; then IDLE_BIN=\"$(command -v swayidle)\"; fi; " ++
        "[ -n \"$IDLE_BIN\" ] || exit 0; " ++
        "LOCK_CMD=''; " ++
        "if [ -n '{s}' ] && [ -x '{s}/waylock' ]; then LOCK_CMD=\"'{s}/waylock' -fork-on-lock -ignore-empty-password\"; " ++
        "elif command -v waylock >/dev/null 2>&1; then LOCK_CMD='waylock -fork-on-lock -ignore-empty-password'; " ++
        "elif command -v swaylock >/dev/null 2>&1; then LOCK_CMD='swaylock -f'; " ++
        "elif command -v hyprlock >/dev/null 2>&1; then LOCK_CMD='hyprlock'; fi; " ++
        "set -- \"$IDLE_BIN\" -w", .{ self_dir, self_dir, self_dir, self_dir, self_dir, self_dir }) catch return;
    len += p1.len;

    if (clamped_lock > 0) {
        const p2 = std.mem.print(cmd_buf[len..], "; [ -n \"$LOCK_CMD\" ] && set -- \"$@\" timeout {d} \"$LOCK_CMD\"", .{clamped_lock}) catch return;
        len += p2.len;
    }
    if (clamped_off > 0) {
        const p3 = std.mem.print(cmd_buf[len..], "; if [ \"$USE_BUILTIN_DPMS\" = 1 ]; then set -- \"$@\" timeout {d} '@screen-off' resume '@screen-on'; else set -- \"$@\" timeout {d} 'wlopm --off \"*\" 2>/dev/null || true' resume 'wlopm --on \"*\" 2>/dev/null || true'; fi", .{ clamped_off, clamped_off }) catch return;
        len += p3.len;
    }
    if (lock_before_sleep) {
        const p4 = std.mem.print(cmd_buf[len..], "; [ -n \"$LOCK_CMD\" ] && set -- \"$@\" before-sleep \"$LOCK_CMD\"", .{}) catch return;
        len += p4.len;
    }
    const p5 = std.mem.print(cmd_buf[len..], "; [ $# -gt 2 ] && exec \"$@\"", .{}) catch return;
    len += p5.len;

    spawnCommandDetached(cmd_buf[0..len], false);
}

/// Stops any running idle daemon owned by the current user on desktop exit.
pub fn stopIdleDaemon() void {
    if (builtin.target.os.tag != .linux) return;
    spawnCommandDetached("pkill -u \"$(id -u)\" -x ziui-idle 2>/dev/null || true", false);
}

/// Captures a full-screen or slurp-selected region screenshot via `grim`, saves it to
/// `${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots/`, copies PNG to Wayland clipboard via
/// `wl-copy` (when installed), and posts a desktop notification via `notify-send` (when installed).
pub fn spawnScreenshotDetached(region: bool) void {
    const cmd = if (region)
        "if ! command -v grim >/dev/null 2>&1 || ! command -v slurp >/dev/null 2>&1; then " ++
            "command -v notify-send >/dev/null 2>&1 && notify-send 'Screenshot' 'Missing grim or slurp'; exit 1; fi; " ++
            "dir=\"${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots\"; mkdir -p \"$dir\"; " ++
            "base=\"$dir/screenshot-$(date +%Y%m%d-%H%M%S)\"; " ++
            "file=\"${base}.png\"; if [ -e \"$file\" ]; then n=1; while [ -e \"${base}-${n}.png\" ]; do n=$((n+1)); done; file=\"${base}-${n}.png\"; fi; " ++
            "geom=\"$(slurp)\" || exit 0; [ -n \"$geom\" ] || exit 0; " ++
            "if grim -g \"$geom\" \"$file\"; then " ++
            "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$file\"; " ++
            "command -v notify-send >/dev/null 2>&1 && notify-send 'Screenshot Saved' \"$file\"; fi"
    else
        "if ! command -v grim >/dev/null 2>&1; then " ++
            "command -v notify-send >/dev/null 2>&1 && notify-send 'Screenshot' 'Missing grim'; exit 1; fi; " ++
            "dir=\"${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots\"; mkdir -p \"$dir\"; " ++
            "base=\"$dir/screenshot-$(date +%Y%m%d-%H%M%S)\"; " ++
            "file=\"${base}.png\"; if [ -e \"$file\" ]; then n=1; while [ -e \"${base}-${n}.png\" ]; do n=$((n+1)); done; file=\"${base}-${n}.png\"; fi; " ++
            "if grim \"$file\"; then " ++
            "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$file\"; " ++
            "command -v notify-send >/dev/null 2>&1 && notify-send 'Screenshot Saved' \"$file\"; fi";
    spawnCommandDetached(cmd, false);
}

pub fn localClock() LocalClock {
    var clk: LocalClock = .{};
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_river_local_clock(&clk.hour, &clk.min, &clk.sec, &clk.msec, &clk.epoch_min);
    }
    return clk;
}

/// Strongly-typed River WM protocol client (implements the `WmState` transaction sink).
pub const RiverClient = struct {
    pub fn init(wl_display: *anyopaque) !RiverClient {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        if (!linux_ffi.ziui_river_init(wl_display)) return error.RiverProtocolUnavailable;
        return .{};
    }

    pub fn deinit(_: *RiverClient) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_river_shutdown();
    }

    pub fn attachShellSurface(_: *RiverClient, wl_surface: *anyopaque) !ShellId {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        const id = linux_ffi.ziui_river_attach_shell_surface(wl_surface);
        if (id < 0) return error.ShellSurfaceAttachFailed;
        return id;
    }

    pub fn destroyShellSurface(_: *RiverClient, id: ShellId) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_river_shell_destroy(id);
    }

    pub fn manageDirty(_: *RiverClient) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_river_manage_dirty();
    }

    pub fn nextEvent(_: *RiverClient) ?RiverEvent {
        if (builtin.target.os.tag != .linux) return null;
        var raw: ZiuiRiverEvent = undefined;
        while (linux_ffi.ziui_river_pop_event(&raw)) {
            switch (raw.kind) {
                1 => return .unavailable,
                2 => return .finished,
                3 => return .manage_start,
                4 => return .render_start,
                10 => return .{ .window_created = raw.id },
                11 => return .{ .window_closed = raw.id },
                12 => return .{ .window_dimensions = .{ .id = raw.id, .w = raw.a, .h = raw.b } },
                13 => return .{ .window_dimensions_hint = .{ .id = raw.id, .min_w = raw.a, .min_h = raw.b, .max_w = raw.c, .max_h = raw.d } },
                14 => return .{ .window_title = .{ .id = raw.id, .len = raw.text_len, .buf = raw.text } },
                15 => return .{ .window_app_id = .{ .id = raw.id, .len = raw.text_len, .buf = raw.text } },
                16 => return .{ .window_move_req = .{ .id = raw.id, .seat = raw.aux_id } },
                17 => return .{ .window_resize_req = .{ .id = raw.id, .seat = raw.aux_id, .edges = raw.a } },
                18 => return .{ .window_minimize_req = raw.id },
                19 => return .{ .window_maximize_req = raw.id },
                20 => return .{ .window_unmaximize_req = raw.id },
                21 => return .{ .window_deco_hint = .{ .id = raw.id, .hint = @intCast(@max(0, raw.a)) } },
                22 => return .{ .window_fullscreen_req = .{ .id = raw.id, .output = if (raw.aux_id >= 0) raw.aux_id else null } },
                23 => return .{ .window_exit_fullscreen_req = raw.id },
                30 => return .{ .output_created = raw.id },
                31 => return .{ .output_removed = raw.id },
                32 => return .{ .output_position = .{ .id = raw.id, .x = raw.a, .y = raw.b } },
                33 => return .{ .output_dimensions = .{ .id = raw.id, .w = raw.a, .h = raw.b } },
                40 => return .{ .seat_created = raw.id },
                41 => return .{ .seat_removed = raw.id },
                42 => return .{ .seat_window_interaction = .{ .seat = raw.id, .win = raw.aux_id } },
                43 => return .{ .seat_pointer_enter = .{ .seat = raw.id, .win = raw.aux_id } },
                44 => return .{ .seat_pointer_leave = raw.id },
                45 => return .{ .seat_op_delta = .{ .seat = raw.id, .dx = raw.a, .dy = raw.b } },
                46 => return .{ .seat_op_release = raw.id },
                47 => return .{ .seat_pointer_pos = .{ .seat = raw.id, .x = raw.a, .y = raw.b } },
                50 => return .{ .ptr_bind_pressed = .{ .seat = raw.id, .action = if (raw.a == 2) .resize else .move } },
                51 => return .{ .ptr_bind_released = .{ .seat = raw.id, .action = if (raw.a == 2) .resize else .move } },
                52 => {
                    const act: KeyAction = switch (raw.a) {
                        1 => .close,
                        2 => .cycle_focus,
                        3 => .spawn_term,
                        4 => .exit_session,
                        5 => .vol_up,
                        6 => .vol_down,
                        7 => .vol_mute,
                        8 => .bright_up,
                        9 => .bright_down,
                        10 => .screenshot_full,
                        11 => .screenshot_region,
                        12 => .switcher_alt_next,
                        13 => .switcher_alt_prev,
                        14 => .switcher_super_next,
                        15 => .switcher_super_prev,
                        16 => .snap_left,
                        17 => .snap_right,
                        18 => .snap_up,
                        19 => .snap_down,
                        20 => .start_menu,
                        21 => .toggle_fullscreen,
                        22 => .lock_screen,
                        else => continue,
                    };
                    return .{ .key_bind_pressed = .{ .seat = raw.id, .action = act } };
                },
                else => continue,
            }
        }
        return null;
    }

    // ---- WmState Manage/Render Sink Implementation ----

    pub fn enableSeatBindings(_: *RiverClient, seat_id: SeatId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_enable_bindings(seat_id);
    }
    pub fn proposeDimensions(_: *RiverClient, win_id: WinId, w: i32, h: i32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_propose_dimensions(win_id, w, h);
    }
    pub fn hideWindow(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_hide(win_id);
    }
    pub fn showWindow(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_show(win_id);
    }
    pub fn focusWindow(_: *RiverClient, seat_id: SeatId, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_focus_window(seat_id, win_id);
    }
    pub fn focusShellSurface(_: *RiverClient, seat_id: SeatId, shell_id: ShellId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_focus_shell_surface(seat_id, shell_id);
    }
    pub fn clearFocus(_: *RiverClient, seat_id: SeatId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_clear_focus(seat_id);
    }
    pub fn closeWindow(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_close(win_id);
    }
    pub fn informResizeStart(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_inform_resize_start(win_id);
    }
    pub fn informResizeEnd(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_inform_resize_end(win_id);
    }
    pub fn opStartPointer(_: *RiverClient, seat_id: SeatId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_op_start_pointer(seat_id);
    }
    pub fn opEnd(_: *RiverClient, seat_id: SeatId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_op_end(seat_id);
    }
    pub fn destroyWindow(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_destroy(win_id);
    }
    pub fn destroyOutput(_: *RiverClient, out_id: OutId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_output_destroy(out_id);
    }
    pub fn destroySeat(_: *RiverClient, seat_id: SeatId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_seat_destroy(seat_id);
    }
    pub fn exitSession(_: *RiverClient) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_exit_session();
    }
    pub fn manageFinish(_: *RiverClient) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_manage_finish();
    }
    pub fn setWindowPosition(_: *RiverClient, win_id: WinId, x: i32, y: i32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_position(win_id, x, y);
    }
    pub fn placeWindowTop(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_place_top(win_id);
    }
    pub fn setWindowBorders(_: *RiverClient, win_id: WinId, edges: u32, width: i32, r: u32, g: u32, b: u32, a: u32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_borders(win_id, edges, width, r, g, b, a);
    }
    pub fn setWindowClipBox(_: *RiverClient, win_id: WinId, x: i32, y: i32, w: i32, h: i32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_clip_box(win_id, x, y, w, h);
    }
    pub fn useSsd(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_use_ssd(win_id);
    }
    pub fn useCsd(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_use_csd(win_id);
    }
    pub fn setWindowCapabilities(_: *RiverClient, win_id: WinId, caps: u32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_capabilities(win_id, caps);
    }
    pub fn informMaximized(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_inform_maximized(win_id);
    }
    pub fn informUnmaximized(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_inform_unmaximized(win_id);
    }
    pub fn informFullscreen(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_inform_fullscreen(win_id);
    }
    pub fn informNotFullscreen(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_inform_not_fullscreen(win_id);
    }
    pub fn fullscreenWindow(_: *RiverClient, win_id: WinId, out_id: OutId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_fullscreen(win_id, out_id);
    }
    pub fn exitFullscreenWindow(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_exit_fullscreen(win_id);
    }
    pub fn setWindowTiled(_: *RiverClient, win_id: WinId, edges: u32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_tiled(win_id, edges);
    }
    pub fn attachDecoration(_: *RiverClient, win_id: WinId, wl_surface: *anyopaque) bool {
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_river_window_attach_decoration(win_id, wl_surface);
    }
    pub fn destroyDecoration(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_destroy_decoration(win_id);
    }
    pub fn setDecorationOffset(_: *RiverClient, win_id: WinId, x: i32, y: i32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_decoration_offset(win_id, x, y);
    }
    pub fn syncDecorationCommit(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_sync_decoration_commit(win_id);
    }
    pub fn attachDecorationBelow(_: *RiverClient, win_id: WinId, wl_surface: *anyopaque) bool {
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_river_window_attach_decoration_below(win_id, wl_surface);
    }
    pub fn destroyDecorationBelow(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_destroy_decoration_below(win_id);
    }
    pub fn setDecorationBelowOffset(_: *RiverClient, win_id: WinId, x: i32, y: i32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_set_decoration_below_offset(win_id, x, y);
    }
    pub fn syncDecorationBelowCommit(_: *RiverClient, win_id: WinId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_window_sync_decoration_below_commit(win_id);
    }
    pub fn setShellPosition(_: *RiverClient, shell_id: ShellId, x: i32, y: i32) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_shell_set_position(shell_id, x, y);
    }
    pub fn placeShellTop(_: *RiverClient, shell_id: ShellId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_shell_place_top(shell_id);
    }

    pub fn placeShellBottom(_: *RiverClient, shell_id: ShellId) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_shell_place_bottom(shell_id);
    }
    pub fn syncShellNextCommit(_: *RiverClient, shell_id: ShellId) void {
        if (builtin.target.os.tag == .linux and !build_options.use_vulkan) {
            linux_ffi.ziui_river_shell_sync_next_commit(shell_id);
        }
    }
    /// Unconditional sync_next_commit for synchronous wl_shm shell surfaces (e.g. wallpaper)
    /// that commit directly on the main thread even when Vulkan is active for GPU surfaces.
    pub fn syncShmShellNextCommit(_: *RiverClient, shell_id: ShellId) void {
        if (builtin.target.os.tag == .linux) {
            linux_ffi.ziui_river_shell_sync_next_commit(shell_id);
        }
    }
    pub fn renderFinish(_: *RiverClient) void {
        if (builtin.target.os.tag == .linux) linux_ffi.ziui_river_render_finish();
    }
};
