const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const log = std.log;
const mem = std.mem;
const posix = std.posix;
const linux = std.os.linux;
const process = std.process;

const build_options = @import("build_options");
const wayland = @import("wayland");
const wl = wayland.client.wl;
const ext = wayland.client.ext;
const zwlr = wayland.client.zwlr;

const config_mod = @import("config.zig");
const IdleConfig = config_mod.IdleConfig;
const TimeoutRule = config_mod.TimeoutRule;
const logind_mod = @import("logind.zig");
const LogindBridge = logind_mod.LogindBridge;

const usage =
    \\usage: ziui-idle [options] [events...]
    \\
    \\  -h                         Print this help message and exit.
    \\  -version                   Print the version number and exit.
    \\  -C <path>                  Path to config file.
    \\  -d                         Enable debug logging.
    \\  -w                         Wait for command to finish before continuing.
    \\  -S <seat>                  Pick the Wayland seat to monitor.
    \\
    \\Events:
    \\  timeout <sec> <cmd> [resume <cmd>]
    \\  before-sleep <cmd>
    \\  after-resume <cmd>
    \\  lock <cmd>
    \\  unlock <cmd>
    \\  idlehint <sec>
    \\
    \\Built-in commands:
    \\  @screen-off                Turn off all outputs via zwlr_output_power_manager_v1.
    \\  @screen-on                 Turn on all outputs via zwlr_output_power_manager_v1.
    \\
;

var runtime_log_level: log.Level = .info;

pub const std_options: std.Options = .{
    .log_level = .debug,
    .logFn = logFn,
};

fn logFn(
    comptime level: log.Level,
    comptime scope: @TypeOf(.EnumLiteral),
    comptime format: []const u8,
    args: anytype,
) void {
    if (@backingInt(level) > @backingInt(runtime_log_level)) return;
    log.defaultLog(level, scope, format, args);
}

const SeatEntry = struct {
    proxy: *wl.Seat,
    name: ?[]u8 = null,
    allocator: mem.Allocator,

    fn deinit(self: *SeatEntry) void {
        if (self.name) |n| self.allocator.free(n);
        self.proxy.destroy();
    }
};

const PowerClient = struct {
    allocator: mem.Allocator,
    mgr: ?*zwlr.OutputPowerManagerV1 = null,
    outputs: std.ArrayList(*wl.Output) = .empty,

    fn deinit(self: *PowerClient) void {
        for (self.outputs.items) |o| o.destroy();
        self.outputs.deinit(self.allocator);
        if (self.mgr) |m| m.destroy();
    }
};

const PowerWaitItem = struct {
    proxy: *zwlr.OutputPowerV1,
    target_mode: zwlr.OutputPowerV1.Mode,
    done: bool = false,
};

const TimeoutState = struct {
    daemon: *IdleDaemon,
    rule: TimeoutRule,
    registered_timeout_ms: i32 = -1,
    notification: ?*ext.IdleNotificationV1 = null,
    resume_pending: bool = false,

    fn destroyTimer(self: *TimeoutState) void {
        if (self.notification) |n| {
            n.destroy();
            self.notification = null;
        }
    }
};

const IdleDaemon = struct {
    allocator: mem.Allocator,
    cfg: *IdleConfig,
    display: *wl.Display,
    idle_notifier: ?*ext.IdleNotifierV1 = null,
    idle_notifier_version: u32 = 1,
    seats: std.ArrayList(*SeatEntry) = .empty,
    selected_seat: ?*wl.Seat = null,
    timers: std.ArrayList(*TimeoutState) = .empty,
    timeouts_enabled: bool = false,
    logind: LogindBridge = undefined,
    logind_connected: bool = false,
    running: bool = true,

    fn init(target: *IdleDaemon, allocator: mem.Allocator, cfg: *IdleConfig, display: *wl.Display) void {
        target.* = .{
            .allocator = allocator,
            .cfg = cfg,
            .display = display,
        };
        LogindBridge.init(&target.logind, allocator, .{
            .ctx = target,
            .on_before_sleep = onBeforeSleep,
            .on_after_resume = onAfterResume,
            .on_lock = onLock,
            .on_unlock = onUnlock,
            .on_idle_inhibit_changed = onIdleInhibitChanged,
        });
    }

    fn deinit(self: *IdleDaemon) void {
        for (self.timers.items) |t| {
            t.destroyTimer();
            self.allocator.destroy(t);
        }
        self.timers.deinit(self.allocator);

        if (self.idle_notifier) |n| {
            n.destroy();
            self.idle_notifier = null;
        }
        for (self.seats.items) |s| {
            s.deinit();
            self.allocator.destroy(s);
        }
        self.seats.deinit(self.allocator);

        self.logind.deinit();
        self.display.disconnect();
    }

    fn registerTimeout(self: *IdleDaemon, t: *TimeoutState, timeout_ms: i32, obey_inhibitors: bool) void {
        t.destroyTimer();
        if (timeout_ms < 0) return;

        const notifier = self.idle_notifier orelse return;
        const seat = self.selected_seat orelse return;

        const timeout_u32: u32 = @intCast(timeout_ms);
        const notif = if (obey_inhibitors or self.idle_notifier_version < 2)
            notifier.getIdleNotification(timeout_u32, seat)
        else
            notifier.getInputIdleNotification(timeout_u32, seat);

        t.notification = notif catch |err| {
            log.err("failed to create idle notification: {s}", .{@errorName(err)});
            return;
        };
        t.notification.?.setListener(*TimeoutState, onIdleNotification, t);
        t.registered_timeout_ms = timeout_ms;
        log.debug("registered idle notification timeout={d}ms obey_inhibitors={}", .{ timeout_ms, obey_inhibitors });
    }

    fn enableTimeouts(self: *IdleDaemon) void {
        if (self.timeouts_enabled) return;
        if (self.logind_connected and self.logind.isIdleInhibited()) {
            log.info("not enabling timeouts: logind idle inhibitor active", .{});
            return;
        }
        log.debug("enabling idle timeouts", .{});
        self.timeouts_enabled = true;
        for (self.timers.items) |t| {
            self.registerTimeout(t, t.rule.timeout_ms, true);
        }
    }

    fn disableTimeouts(self: *IdleDaemon) void {
        if (!self.timeouts_enabled) return;
        log.debug("disabling idle timeouts", .{});
        self.timeouts_enabled = false;
        for (self.timers.items) |t| {
            t.destroyTimer();
            t.resume_pending = false;
        }
        if (self.cfg.has_idlehint and self.logind_connected) {
            self.logind.setIdleHint(false);
        }
    }

    fn triggerImmediateIdle(self: *IdleDaemon) void {
        log.debug("SIGUSR1 received: triggering immediate idle", .{});
        for (self.timers.items) |t| {
            if (t.rule.timeout_ms < 0) continue;
            self.registerTimeout(t, 0, false);
        }
    }

    fn setOutputsPower(self: *IdleDaemon, power_on: bool) void {
        setAllOutputsPower(self.allocator, power_on);
    }

    fn runAction(self: *IdleDaemon, cmd: []const u8) void {
        if (mem.eql(u8, cmd, "@screen-off")) {
            self.setOutputsPower(false);
            return;
        }
        if (mem.eql(u8, cmd, "@screen-on")) {
            self.setOutputsPower(true);
            return;
        }
        execShellCommand(cmd, self.cfg.wait_for_cmd);
    }

    fn runPendingResumes(self: *IdleDaemon) void {
        for (self.timers.items) |t| {
            if (t.resume_pending) {
                t.resume_pending = false;
                if (t.rule.is_idlehint) {
                    if (self.logind_connected) self.logind.setIdleHint(false);
                } else if (t.rule.resume_cmd) |cmd| {
                    self.runAction(cmd);
                }
            }
        }
    }

    fn onIdleNotification(
        _: *ext.IdleNotificationV1,
        event: ext.IdleNotificationV1.Event,
        t: *TimeoutState,
    ) void {
        const daemon = t.daemon;
        switch (event) {
            .idled => {
                t.resume_pending = true;
                log.debug("idle event fired", .{});
                if (t.rule.is_idlehint) {
                    if (daemon.logind_connected) daemon.logind.setIdleHint(true);
                } else if (t.rule.idle_cmd) |cmd| {
                    daemon.runAction(cmd);
                }
            },
            .resumed => {
                t.resume_pending = false;
                log.debug("resume event fired", .{});
                if (t.registered_timeout_ms != t.rule.timeout_ms) {
                    if (daemon.timeouts_enabled) {
                        daemon.registerTimeout(t, t.rule.timeout_ms, true);
                    } else {
                        t.destroyTimer();
                    }
                }
                if (t.rule.is_idlehint) {
                    if (daemon.logind_connected) daemon.logind.setIdleHint(false);
                } else if (t.rule.resume_cmd) |cmd| {
                    daemon.runAction(cmd);
                }
            },
        }
    }

    fn onBeforeSleep(ctx: *anyopaque) void {
        const self: *IdleDaemon = @ptrCast(@alignCast(ctx));
        if (self.cfg.before_sleep_cmd) |cmd| {
            self.runAction(cmd);
        }
    }

    fn onAfterResume(ctx: *anyopaque) void {
        const self: *IdleDaemon = @ptrCast(@alignCast(ctx));
        if (self.cfg.after_resume_cmd) |cmd| {
            self.runAction(cmd);
        }
        if (self.cfg.has_idlehint and self.logind_connected) {
            self.logind.setIdleHint(false);
        }
    }

    fn onLock(ctx: *anyopaque) void {
        const self: *IdleDaemon = @ptrCast(@alignCast(ctx));
        if (self.cfg.lock_cmd) |cmd| {
            self.runAction(cmd);
        }
    }

    fn onUnlock(ctx: *anyopaque) void {
        const self: *IdleDaemon = @ptrCast(@alignCast(ctx));
        if (self.cfg.has_idlehint and self.logind_connected) {
            self.logind.setIdleHint(false);
        }
        if (self.cfg.unlock_cmd) |cmd| {
            self.runAction(cmd);
        }
    }

    fn onIdleInhibitChanged(ctx: *anyopaque, inhibited: bool) void {
        const self: *IdleDaemon = @ptrCast(@alignCast(ctx));
        if (inhibited) {
            self.disableTimeouts();
        } else {
            self.enableTimeouts();
        }
    }
};

fn registryListener(registry: *wl.Registry, event: wl.Registry.Event, self: *IdleDaemon) void {
    switch (event) {
        .global => |g| {
            if (mem.orderZ(u8, g.interface, ext.IdleNotifierV1.interface.name) == .eq) {
                if (self.idle_notifier != null) return;
                const ver: u32 = if (g.version >= 2) 2 else 1;
                self.idle_notifier = registry.bind(g.name, ext.IdleNotifierV1, ver) catch |err| {
                    log.err("failed to bind ext_idle_notifier_v1: {s}", .{@errorName(err)});
                    return;
                };
                self.idle_notifier_version = ver;
            } else if (mem.orderZ(u8, g.interface, wl.Seat.interface.name) == .eq) {
                const ver: u32 = @min(g.version, 2);
                const proxy = registry.bind(g.name, wl.Seat, ver) catch return;
                const entry = self.allocator.create(SeatEntry) catch {
                    proxy.destroy();
                    return;
                };
                entry.* = .{
                    .proxy = proxy,
                    .allocator = self.allocator,
                };
                proxy.setListener(*SeatEntry, seatListener, entry);
                self.seats.append(self.allocator, entry) catch {
                    entry.deinit();
                    self.allocator.destroy(entry);
                };
            }
        },
        .global_remove => {},
    }
}

fn powerRegistryListener(registry: *wl.Registry, event: wl.Registry.Event, pc: *PowerClient) void {
    switch (event) {
        .global => |g| {
            if (mem.orderZ(u8, g.interface, zwlr.OutputPowerManagerV1.interface.name) == .eq) {
                if (pc.mgr != null) return;
                pc.mgr = registry.bind(g.name, zwlr.OutputPowerManagerV1, 1) catch null;
            } else if (mem.orderZ(u8, g.interface, wl.Output.interface.name) == .eq) {
                const out = registry.bind(g.name, wl.Output, 1) catch return;
                pc.outputs.append(pc.allocator, out) catch {
                    out.destroy();
                };
            }
        },
        .global_remove => {},
    }
}

fn outputPowerListener(_: *zwlr.OutputPowerV1, event: zwlr.OutputPowerV1.Event, item: *PowerWaitItem) void {
    switch (event) {
        .mode => |m| {
            log.debug("output power mode confirmed: {s}", .{@tagName(m.mode)});
            if (m.mode == item.target_mode) {
                item.done = true;
            }
        },
        .failed => {
            log.warn("output power control failed", .{});
            item.done = true;
        },
    }
}

fn setAllOutputsPower(allocator: mem.Allocator, power_on: bool) void {
    const mode: zwlr.OutputPowerV1.Mode = if (power_on) .on else .off;
    const dpy = wl.Display.connect(null) catch |err| {
        log.err("DPMS: failed to connect to Wayland: {s}", .{@errorName(err)});
        return;
    };
    defer dpy.disconnect();

    var pc: PowerClient = .{ .allocator = allocator };
    defer pc.deinit();

    const reg = dpy.getRegistry() catch return;
    defer reg.destroy();
    reg.setListener(*PowerClient, powerRegistryListener, &pc);

    if (dpy.roundtrip() != .SUCCESS) return;
    const mgr = pc.mgr orelse {
        log.warn("compositor does not advertise zwlr_output_power_manager_v1", .{});
        return;
    };
    if (pc.outputs.items.len == 0) return;

    log.debug("setting {d} output(s) power mode={s}", .{ pc.outputs.items.len, @tagName(mode) });

    var items: std.ArrayList(*PowerWaitItem) = .empty;
    defer {
        for (items.items) |it| {
            it.proxy.destroy();
            allocator.destroy(it);
        }
        items.deinit(allocator);
        _ = dpy.flush();
    }

    for (pc.outputs.items) |out| {
        const p = mgr.getOutputPower(out) catch continue;
        const item = allocator.create(PowerWaitItem) catch {
            p.destroy();
            continue;
        };
        item.* = .{
            .proxy = p,
            .target_mode = mode,
        };
        p.setListener(*PowerWaitItem, outputPowerListener, item);
        p.setMode(mode);
        items.append(allocator, item) catch {
            p.destroy();
            allocator.destroy(item);
        };
    }

    var attempt: usize = 0;
    while (attempt < 3) : (attempt += 1) {
        if (attempt > 0) {
            log.debug("retrying output power mode={s} (attempt {d})", .{ @tagName(mode), attempt + 1 });
            for (items.items) |it| {
                if (!it.done) it.proxy.setMode(mode);
            }
        }

        var polls: usize = 6; // 6 * 50ms = 300ms per attempt
        while (polls > 0) : (polls -= 1) {
            var all_done = true;
            for (items.items) |it| {
                if (!it.done) {
                    all_done = false;
                    break;
                }
            }
            if (all_done) return;

            if (!flushWaylandAndPrepareRead(dpy)) return;
            var fds = [_]posix.pollfd{.{
                .fd = dpy.getFd(),
                .events = posix.POLL.IN,
                .revents = 0,
            }};
            const n = posix.poll(&fds, 50) catch |err| {
                dpy.cancelRead();
                if (err == error.Interrupted) continue;
                return;
            };
            if (n > 0 and (fds[0].revents & posix.POLL.IN != 0)) {
                if (dpy.readEvents() != .SUCCESS) return;
                if (dpy.dispatchPending() != .SUCCESS) return;
            } else {
                dpy.cancelRead();
            }
        }
    }
}

fn seatListener(_: *wl.Seat, event: wl.Seat.Event, entry: *SeatEntry) void {
    switch (event) {
        .name => |n| {
            if (entry.name) |old| entry.allocator.free(old);
            entry.name = entry.allocator.dupe(u8, mem.span(n.name)) catch null;
        },
        .capabilities => {},
    }
}

fn flushWaylandAndPrepareRead(display: *wl.Display) bool {
    while (!display.prepareRead()) {
        if (display.dispatchPending() != .SUCCESS) {
            log.err("failed to dispatch pending Wayland events", .{});
            return false;
        }
    }

    while (true) {
        switch (display.flush()) {
            .SUCCESS => return true,
            .PIPE => {
                _ = display.readEvents();
                log.err("Wayland compositor closed connection", .{});
                return false;
            },
            .AGAIN => {
                var fds = [_]posix.pollfd{.{
                    .fd = display.getFd(),
                    .events = posix.POLL.OUT,
                    .revents = 0,
                }};
                _ = posix.poll(&fds, -1) catch |err| {
                    if (err == error.Interrupted) continue;
                    display.cancelRead();
                    return false;
                };
            },
            else => |errno| {
                display.cancelRead();
                log.err("Wayland flush failed: {s}", .{@tagName(errno)});
                return false;
            },
        }
    }
}

fn setupSignalFd() ?i32 {
    var mask: linux.sigset_t = linux.sigemptyset();
    linux.sigaddset(&mask, linux.SIG.INT);
    linux.sigaddset(&mask, linux.SIG.TERM);
    linux.sigaddset(&mask, linux.SIG.USR1);

    const rc = linux.sigprocmask(linux.SIG.BLOCK, &mask, null);
    if (linux.errno(rc) != .SUCCESS) {
        log.err("sigprocmask failed", .{});
        return null;
    }

    const sfd_rc = linux.signalfd(-1, &mask, linux.SFD.NONBLOCK | linux.SFD.CLOEXEC);
    if (linux.errno(sfd_rc) != .SUCCESS) {
        log.err("signalfd failed", .{});
        return null;
    }
    return @intCast(sfd_rc);
}

extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;

fn execShellCommand(cmd: []const u8, wait_for_cmd: bool) void {
    log.debug("exec: {s} (wait={})", .{ cmd, wait_for_cmd });

    var cmd_buf: [4096]u8 = undefined;
    if (cmd.len >= cmd_buf.len) {
        log.err("command too long ({d} bytes)", .{cmd.len});
        return;
    }
    @memcpy(cmd_buf[0..cmd.len], cmd);
    cmd_buf[cmd.len] = 0;

    const fork_rc = linux.fork();
    if (linux.errno(fork_rc) != .SUCCESS) {
        log.err("fork failed", .{});
        return;
    }
    const pid: linux.pid_t = @intCast(fork_rc);

    if (pid == 0) {
        if (!wait_for_cmd) {
            const grand_rc = linux.fork();
            if (linux.errno(grand_rc) != .SUCCESS) {
                linux.exit_group(1);
            }
            if (@as(linux.pid_t, @intCast(grand_rc)) > 0) {
                linux.exit_group(0);
            }
        }

        // Unblock signals for child process
        const empty_mask: linux.sigset_t = linux.sigemptyset();
        _ = linux.sigprocmask(linux.SIG.SETMASK, &empty_mask, null);

        const sh: [*:0]const u8 = "/bin/sh";
        const flag: [*:0]const u8 = "-c";
        const arg: [*:0]const u8 = cmd_buf[0..cmd.len :0];
        const argv = [_:null]?[*:0]const u8{ sh, flag, arg };
        _ = execvp(sh, &argv);
        linux.exit_group(127);
    }

    var status: i32 = 0;
    while (true) {
        const wrc = linux.waitpid(pid, &status, 0);
        if (linux.errno(wrc) == .INTR) continue;
        break;
    }
}

fn loadDefaultOrSpecifiedConfig(io: Io, init_env: *const std.process.Environ.Map, cfg: *IdleConfig) !void {
    if (cfg.config_path) |path| {
        const data = Io.Dir.cwd().readFileAlloc(io, path, cfg.allocator, .limited(256 * 1024)) catch |err| {
            log.err("failed to read config '{s}': {s}", .{ path, @errorName(err) });
            return err;
        };
        defer cfg.allocator.free(data);
        try config_mod.parseConfigText(cfg, data);
        log.debug("loaded config: {s}", .{path});
        return;
    }

    // Only fall back to default config files when no CLI events/hooks were supplied
    if (cfg.hasAnyAction()) return;

    // Try standard config locations if no -C was given
    var path_buf: [1024]u8 = undefined;
    const candidates = [_]struct { env: []const u8, suffix: []const u8 }{
        .{ .env = "XDG_CONFIG_HOME", .suffix = "/ziui-idle/config" },
        .{ .env = "HOME", .suffix = "/.config/ziui-idle/config" },
        .{ .env = "XDG_CONFIG_HOME", .suffix = "/swayidle/config" },
        .{ .env = "HOME", .suffix = "/.config/swayidle/config" },
    };

    for (candidates) |c| {
        const base = init_env.get(c.env) orelse continue;
        if (base.len == 0) continue;
        const full = std.mem.print(&path_buf, "{s}{s}", .{ base, c.suffix }) catch continue;
        const data = Io.Dir.cwd().readFileAlloc(io, full, cfg.allocator, .limited(256 * 1024)) catch continue;
        defer cfg.allocator.free(data);
        try config_mod.parseConfigText(cfg, data);
        log.debug("loaded config: {s}", .{full});
        return;
    }
}

pub fn main(init: process.Init) !void {
    if (builtin.target.os.tag != .linux) {
        @compileError("ziui-idle is Linux-only");
    }

    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();

    var stdout_buf: [512]u8 = undefined;
    var stdout_writer = Io.File.stdout().writer(io, &stdout_buf);
    const stdout = &stdout_writer.interface;

    var stderr_buf: [512]u8 = undefined;
    var stderr_writer = Io.File.stderr().writer(io, &stderr_buf);
    const stderr = &stderr_writer.interface;

    var cfg = IdleConfig.init(gpa);
    defer cfg.deinit();

    const args = try init.minimal.args.toSlice(arena);
    config_mod.parseCliArgs(&cfg, args[1..]) catch |err| {
        stderr.print("ziui-idle: argument error ({s})\n{s}", .{ @errorName(err), usage }) catch {};
        stderr.flush() catch {};
        process.exit(1);
    };

    if (cfg.show_help) {
        stdout.writeAll(usage) catch process.exit(1);
        stdout.flush() catch process.exit(1);
        return;
    }
    if (cfg.show_version) {
        stdout.print("ziui-idle {s}\n", .{build_options.version}) catch process.exit(1);
        stdout.flush() catch process.exit(1);
        return;
    }
    if (cfg.debug) {
        runtime_log_level = .debug;
    }

    loadDefaultOrSpecifiedConfig(io, init.environ_map, &cfg) catch {
        process.exit(1);
    };

    if (!cfg.hasAnyAction()) {
        log.info("no idle events or hooks configured; exiting", .{});
        return;
    }

    const sig_fd = setupSignalFd() orelse process.exit(1);
    defer _ = linux.close(sig_fd);

    const display = wl.Display.connect(null) catch |err| {
        log.err("unable to connect to Wayland compositor: {s}", .{@errorName(err)});
        process.exit(1);
    };

    var daemon: IdleDaemon = undefined;
    IdleDaemon.init(&daemon, gpa, &cfg, display);
    defer daemon.deinit();

    const registry = display.getRegistry() catch {
        log.err("failed to get Wayland registry", .{});
        process.exit(1);
    };
    defer registry.destroy();
    registry.setListener(*IdleDaemon, registryListener, &daemon);

    if (display.roundtrip() != .SUCCESS or display.roundtrip() != .SUCCESS) {
        log.err("initial Wayland roundtrip failed", .{});
        process.exit(1);
    }

    if (daemon.idle_notifier == null) {
        log.err("compositor does not advertise ext_idle_notifier_v1", .{});
        process.exit(1);
    }

    for (daemon.seats.items) |s| {
        if (cfg.seat_name) |wanted| {
            if (s.name) |n| {
                if (mem.eql(u8, n, wanted)) {
                    daemon.selected_seat = s.proxy;
                    break;
                }
            }
        } else {
            daemon.selected_seat = s.proxy;
            break;
        }
    }
    if (daemon.selected_seat == null) {
        log.err("no matching Wayland seat found", .{});
        process.exit(1);
    }

    for (cfg.timeouts.items) |rule| {
        const ts = try gpa.create(TimeoutState);
        ts.* = .{
            .daemon = &daemon,
            .rule = rule,
        };
        try daemon.timers.append(gpa, ts);
    }

    // Connect to systemd-logind when logind hooks or idle timeouts are present
    if (cfg.needsLogind() or cfg.timeouts.items.len > 0) {
        if (daemon.logind.connect()) {
            daemon.logind_connected = true;
            daemon.logind.setupPropertyChangedListener();
            if (cfg.before_sleep_cmd != null or cfg.after_resume_cmd != null) {
                daemon.logind.setupSleepListener();
            }
            if (cfg.lock_cmd != null) {
                daemon.logind.setupLockListener();
            }
            if (cfg.unlock_cmd != null) {
                daemon.logind.setupUnlockListener();
            }
            if (cfg.has_idlehint) {
                daemon.logind.setIdleHint(false);
            }
        } else if (cfg.needsLogind()) {
            log.warn("continuing without logind hooks (system D-Bus unavailable)", .{});
        }
    }

    daemon.enableTimeouts();
    if (display.roundtrip() != .SUCCESS) {
        log.err("Wayland roundtrip failed after registering timeouts", .{});
        process.exit(1);
    }

    // Drain any D-Bus signals buffered during startup synchronous calls before entering poll()
    if (daemon.logind_connected and !daemon.logind.processPending()) {
        daemon.logind.deinit();
        daemon.logind_connected = false;
    }

    while (daemon.running) {
        if (!flushWaylandAndPrepareRead(display)) break;

        var fds: [3]posix.pollfd = undefined;
        fds[0] = .{
            .fd = display.getFd(),
            .events = posix.POLL.IN,
            .revents = 0,
        };
        fds[1] = .{
            .fd = sig_fd,
            .events = posix.POLL.IN,
            .revents = 0,
        };
        var nfds: usize = 2;
        if (daemon.logind.pollFd()) |dbus_fd| {
            fds[2] = .{
                .fd = dbus_fd,
                .events = daemon.logind.pollEvents(),
                .revents = 0,
            };
            nfds = 3;
        }

        _ = posix.poll(fds[0..nfds], -1) catch |err| {
            display.cancelRead();
            if (err == error.Interrupted) continue;
            log.err("poll failed: {s}", .{@errorName(err)});
            break;
        };

        if (fds[0].revents & (posix.POLL.ERR | posix.POLL.HUP) != 0) {
            display.cancelRead();
            break;
        }
        if (fds[0].revents & posix.POLL.IN != 0) {
            if (display.readEvents() != .SUCCESS) break;
            if (display.dispatchPending() != .SUCCESS) break;
        } else {
            display.cancelRead();
        }

        if (fds[1].revents & posix.POLL.IN != 0) {
            var siginfo: linux.signalfd_siginfo = undefined;
            const n = linux.read(sig_fd, mem.asBytes(&siginfo), @sizeOf(linux.signalfd_siginfo));
            if (linux.errno(n) == .SUCCESS and n == @sizeOf(linux.signalfd_siginfo)) {
                switch (siginfo.signo) {
                    @backingInt(linux.SIG.INT), @backingInt(linux.SIG.TERM) => {
                        daemon.runPendingResumes();
                        daemon.running = false;
                    },
                    @backingInt(linux.SIG.USR1) => {
                        daemon.triggerImmediateIdle();
                    },
                    else => {},
                }
            }
        }

        if (nfds == 3 and fds[2].revents != 0) {
            if (fds[2].revents & (posix.POLL.ERR | posix.POLL.HUP) != 0) {
                log.warn("system D-Bus disconnected", .{});
                daemon.logind.deinit();
                daemon.logind_connected = false;
            } else if (!daemon.logind.processPending()) {
                daemon.logind.deinit();
                daemon.logind_connected = false;
            }
        }
    }
}
