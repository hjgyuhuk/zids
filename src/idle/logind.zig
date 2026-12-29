const std = @import("std");
const log = std.log;
const mem = std.mem;
const linux = std.os.linux;

const DBUS_LOGIND_SERVICE: [*:0]const u8 = "org.freedesktop.login1";
const DBUS_LOGIND_PATH: [*:0]const u8 = "/org/freedesktop/login1";
const DBUS_LOGIND_MANAGER_INTERFACE: [*:0]const u8 = "org.freedesktop.login1.Manager";
const DBUS_LOGIND_SESSION_INTERFACE: [*:0]const u8 = "org.freedesktop.login1.Session";
const DBUS_PROPERTIES_INTERFACE: [*:0]const u8 = "org.freedesktop.DBus.Properties";

const SdBus = opaque {};
const SdBusMessage = opaque {};
const SdBusSlot = opaque {};

const SdBusError = extern struct {
    name: ?[*:0]const u8 = null,
    message: ?[*:0]const u8 = null,
    _need_free: c_int = 0,
};

const SdBusMessageHandler = *const fn (
    msg: ?*SdBusMessage,
    userdata: ?*anyopaque,
    ret_error: ?*SdBusError,
) callconv(.c) c_int;

extern fn sd_bus_default_system(ret: *?*SdBus) c_int;
extern fn sd_bus_unref(bus: ?*SdBus) ?*SdBus;
extern fn sd_bus_get_fd(bus: *SdBus) c_int;
extern fn sd_bus_get_events(bus: *SdBus) c_int;
extern fn sd_bus_process(bus: *SdBus, ret: ?*?*SdBusMessage) c_int;
extern fn sd_bus_flush(bus: *SdBus) c_int;
extern fn sd_bus_call_method(
    bus: *SdBus,
    destination: [*:0]const u8,
    path: [*:0]const u8,
    interface: [*:0]const u8,
    member: [*:0]const u8,
    ret_error: ?*SdBusError,
    reply: ?*?*SdBusMessage,
    types: [*:0]const u8,
    ...,
) c_int;
extern fn sd_bus_get_property(
    bus: *SdBus,
    destination: [*:0]const u8,
    path: [*:0]const u8,
    interface: [*:0]const u8,
    member: [*:0]const u8,
    ret_error: ?*SdBusError,
    reply: ?*?*SdBusMessage,
    type_str: [*:0]const u8,
) c_int;
extern fn sd_bus_match_signal(
    bus: *SdBus,
    ret: ?*?*SdBusSlot,
    sender: ?[*:0]const u8,
    path: ?[*:0]const u8,
    interface: ?[*:0]const u8,
    member: ?[*:0]const u8,
    callback: SdBusMessageHandler,
    userdata: ?*anyopaque,
) c_int;
extern fn sd_bus_message_read(m: *SdBusMessage, types: [*:0]const u8, ...) c_int;
extern fn sd_bus_message_read_basic(m: *SdBusMessage, type_char: u8, p: *anyopaque) c_int;
extern fn sd_bus_message_enter_container(m: *SdBusMessage, type_char: u8, contents: [*:0]const u8) c_int;
extern fn sd_bus_message_exit_container(m: *SdBusMessage) c_int;
extern fn sd_bus_message_skip(m: *SdBusMessage, types: [*:0]const u8) c_int;
extern fn sd_bus_message_unref(m: ?*SdBusMessage) ?*SdBusMessage;
extern fn sd_bus_error_free(e: *SdBusError) void;

pub const Callbacks = struct {
    ctx: *anyopaque,
    on_before_sleep: *const fn (ctx: *anyopaque) void,
    on_after_resume: *const fn (ctx: *anyopaque) void,
    on_lock: *const fn (ctx: *anyopaque) void,
    on_unlock: *const fn (ctx: *anyopaque) void,
    on_idle_inhibit_changed: *const fn (ctx: *anyopaque, inhibited: bool) void,
};

pub const LogindBridge = struct {
    allocator: mem.Allocator,
    bus: ?*SdBus = null,
    session_path: ?[:0]u8 = null,
    sleep_lock_fd: i32 = -1,
    callbacks: Callbacks,

    pub fn init(target: *LogindBridge, allocator: mem.Allocator, callbacks: Callbacks) void {
        target.* = .{
            .allocator = allocator,
            .callbacks = callbacks,
        };
    }

    pub fn connect(self: *LogindBridge) bool {
        var bus_ptr: ?*SdBus = null;
        const ret = sd_bus_default_system(&bus_ptr);
        if (ret < 0 or bus_ptr == null) {
            log.err("failed to connect to system D-Bus (err={d})", .{-ret});
            return false;
        }
        self.bus = bus_ptr;
        self.resolveSession();
        return true;
    }

    pub fn deinit(self: *LogindBridge) void {
        self.releaseSleepLock();
        if (self.session_path) |p| {
            self.allocator.free(p);
            self.session_path = null;
        }
        if (self.bus) |b| {
            _ = sd_bus_unref(b);
            self.bus = null;
        }
    }

    pub fn pollFd(self: *const LogindBridge) ?i32 {
        const b = self.bus orelse return null;
        const fd = sd_bus_get_fd(b);
        return if (fd >= 0) fd else null;
    }

    pub fn pollEvents(self: *const LogindBridge) i16 {
        const b = self.bus orelse return 0;
        const ev = sd_bus_get_events(b);
        return if (ev > 0) @intCast(ev) else @intCast(std.posix.POLL.IN);
    }

    /// Processes all pending D-Bus messages and flushes outgoing writes.
    /// Returns false if the bus connection experienced a fatal error.
    pub fn processPending(self: *LogindBridge) bool {
        const b = self.bus orelse return true;
        while (true) {
            const rc = sd_bus_process(b, null);
            if (rc < 0) {
                log.err("sd_bus_process failed (err={d})", .{-rc});
                return false;
            }
            if (rc == 0) break;
        }
        _ = sd_bus_flush(b);
        return true;
    }

    pub fn setupPropertyChangedListener(self: *LogindBridge) void {
        const b = self.bus orelse return;
        const rc = sd_bus_match_signal(
            b,
            null,
            DBUS_LOGIND_SERVICE,
            DBUS_LOGIND_PATH,
            DBUS_PROPERTIES_INTERFACE,
            "PropertiesChanged",
            onPropertiesChanged,
            self,
        );
        if (rc < 0) {
            log.err("failed to subscribe to PropertiesChanged (err={d})", .{-rc});
        }
    }

    pub fn setupSleepListener(self: *LogindBridge) void {
        const b = self.bus orelse return;
        const rc = sd_bus_match_signal(
            b,
            null,
            DBUS_LOGIND_SERVICE,
            DBUS_LOGIND_PATH,
            DBUS_LOGIND_MANAGER_INTERFACE,
            "PrepareForSleep",
            onPrepareForSleep,
            self,
        );
        if (rc < 0) {
            log.err("failed to subscribe to PrepareForSleep (err={d})", .{-rc});
            return;
        }
        self.acquireSleepLock();
    }

    pub fn setupLockListener(self: *LogindBridge) void {
        const b = self.bus orelse return;
        const sp = self.session_path orelse {
            log.err("cannot subscribe to Lock: logind session not found", .{});
            return;
        };
        const rc = sd_bus_match_signal(
            b,
            null,
            DBUS_LOGIND_SERVICE,
            sp.ptr,
            DBUS_LOGIND_SESSION_INTERFACE,
            "Lock",
            onLock,
            self,
        );
        if (rc < 0) {
            log.err("failed to subscribe to Lock (err={d})", .{-rc});
        }
    }

    pub fn setupUnlockListener(self: *LogindBridge) void {
        const b = self.bus orelse return;
        const sp = self.session_path orelse {
            log.err("cannot subscribe to Unlock: logind session not found", .{});
            return;
        };
        const rc = sd_bus_match_signal(
            b,
            null,
            DBUS_LOGIND_SERVICE,
            sp.ptr,
            DBUS_LOGIND_SESSION_INTERFACE,
            "Unlock",
            onUnlock,
            self,
        );
        if (rc < 0) {
            log.err("failed to subscribe to Unlock (err={d})", .{-rc});
        }
    }

    pub fn setIdleHint(self: *LogindBridge, hint: bool) void {
        const b = self.bus orelse return;
        const sp = self.session_path orelse return;

        log.debug("logind SetIdleHint({})", .{hint});
        var err: SdBusError = .{};
        defer sd_bus_error_free(&err);
        var reply: ?*SdBusMessage = null;
        defer _ = sd_bus_message_unref(reply);

        const rc = sd_bus_call_method(
            b,
            DBUS_LOGIND_SERVICE,
            sp.ptr,
            DBUS_LOGIND_SESSION_INTERFACE,
            "SetIdleHint",
            &err,
            &reply,
            "b",
            @as(c_int, @intFromBool(hint)),
        );
        if (rc < 0) {
            log.err("SetIdleHint failed: {s}", .{errMsg(&err)});
        }
    }

    pub fn isIdleInhibited(self: *LogindBridge) bool {
        const b = self.bus orelse return false;
        var reply: ?*SdBusMessage = null;
        defer _ = sd_bus_message_unref(reply);

        const rc = sd_bus_get_property(
            b,
            DBUS_LOGIND_SERVICE,
            DBUS_LOGIND_PATH,
            DBUS_LOGIND_MANAGER_INTERFACE,
            "BlockInhibited",
            null,
            &reply,
            "s",
        );
        if (rc < 0 or reply == null) return false;

        var locks_ptr: ?[*:0]const u8 = null;
        const rd = sd_bus_message_read_basic(reply.?, 's', @ptrCast(&locks_ptr));
        if (rd < 0 or locks_ptr == null) return false;

        const locks = mem.span(locks_ptr.?);
        return containsIdleLock(locks);
    }

    fn resolveSession(self: *LogindBridge) void {
        const b = self.bus orelse return;
        var err: SdBusError = .{};
        defer sd_bus_error_free(&err);
        var reply: ?*SdBusMessage = null;
        defer _ = sd_bus_message_unref(reply);

        var rc = sd_bus_call_method(
            b,
            DBUS_LOGIND_SERVICE,
            DBUS_LOGIND_PATH,
            DBUS_LOGIND_MANAGER_INTERFACE,
            "GetSession",
            &err,
            &reply,
            "s",
            @as([*:0]const u8, "auto"),
        );
        if (rc < 0) {
            log.debug("GetSession('auto') failed: {s}, falling back to GetSessionByPID", .{errMsg(&err)});
            sd_bus_error_free(&err);
            err = .{};
            _ = sd_bus_message_unref(reply);
            reply = null;

            const pid: u32 = @intCast(linux.getpid());
            rc = sd_bus_call_method(
                b,
                DBUS_LOGIND_SERVICE,
                DBUS_LOGIND_PATH,
                DBUS_LOGIND_MANAGER_INTERFACE,
                "GetSessionByPID",
                &err,
                &reply,
                "u",
                pid,
            );
            if (rc < 0) {
                log.err("failed to resolve logind session: {s}", .{errMsg(&err)});
                return;
            }
        }

        if (reply == null) return;
        var path_ptr: ?[*:0]const u8 = null;
        if (sd_bus_message_read(reply.?, "o", &path_ptr) < 0 or path_ptr == null) {
            log.err("failed to read logind session object path", .{});
            return;
        }
        const path_slice = mem.span(path_ptr.?);
        self.session_path = self.allocator.dupeSentinel(u8, path_slice, 0) catch return;
        log.debug("using logind session: {s}", .{self.session_path.?});
    }

    fn acquireSleepLock(self: *LogindBridge) void {
        const b = self.bus orelse return;
        self.releaseSleepLock();

        var err: SdBusError = .{};
        defer sd_bus_error_free(&err);
        var reply: ?*SdBusMessage = null;
        defer _ = sd_bus_message_unref(reply);

        const rc = sd_bus_call_method(
            b,
            DBUS_LOGIND_SERVICE,
            DBUS_LOGIND_PATH,
            DBUS_LOGIND_MANAGER_INTERFACE,
            "Inhibit",
            &err,
            &reply,
            "ssss",
            @as([*:0]const u8, "sleep"),
            @as([*:0]const u8, "ziui-idle"),
            @as([*:0]const u8, "ziui-idle is preventing sleep"),
            @as([*:0]const u8, "delay"),
        );
        if (rc < 0 or reply == null) {
            log.err("failed to acquire sleep delay inhibitor: {s}", .{errMsg(&err)});
            return;
        }

        var raw_fd: c_int = -1;
        if (sd_bus_message_read(reply.?, "h", &raw_fd) < 0 or raw_fd < 0) {
            log.err("failed to read inhibitor fd from D-Bus reply", .{});
            return;
        }

        const dup_rc = linux.fcntl(raw_fd, linux.F.DUPFD_CLOEXEC, 3);
        if (linux.errno(dup_rc) != .SUCCESS) {
            log.err("failed to duplicate sleep inhibitor fd", .{});
            return;
        }
        self.sleep_lock_fd = @intCast(dup_rc);
        log.debug("acquired sleep delay inhibitor fd={d}", .{self.sleep_lock_fd});
    }

    fn releaseSleepLock(self: *LogindBridge) void {
        if (self.sleep_lock_fd >= 0) {
            log.debug("releasing sleep delay inhibitor fd={d}", .{self.sleep_lock_fd});
            _ = linux.close(self.sleep_lock_fd);
            self.sleep_lock_fd = -1;
        }
    }

    fn onPrepareForSleep(
        msg: ?*SdBusMessage,
        userdata: ?*anyopaque,
        _: ?*SdBusError,
    ) callconv(.c) c_int {
        const self: *LogindBridge = @ptrCast(@alignCast(userdata orelse return 0));
        const m = msg orelse return 0;

        var going_down: c_int = 1;
        if (sd_bus_message_read(m, "b", &going_down) < 0) {
            log.err("failed to parse PrepareForSleep argument", .{});
            return 0;
        }
        log.debug("PrepareForSleep({})", .{going_down != 0});

        if (going_down == 0) {
            self.acquireSleepLock();
            self.callbacks.on_after_resume(self.callbacks.ctx);
            return 0;
        }

        self.callbacks.on_before_sleep(self.callbacks.ctx);
        self.releaseSleepLock();
        return 0;
    }

    fn onLock(
        _: ?*SdBusMessage,
        userdata: ?*anyopaque,
        _: ?*SdBusError,
    ) callconv(.c) c_int {
        const self: *LogindBridge = @ptrCast(@alignCast(userdata orelse return 0));
        log.debug("logind Lock signal received", .{});
        self.callbacks.on_lock(self.callbacks.ctx);
        return 0;
    }

    fn onUnlock(
        _: ?*SdBusMessage,
        userdata: ?*anyopaque,
        _: ?*SdBusError,
    ) callconv(.c) c_int {
        const self: *LogindBridge = @ptrCast(@alignCast(userdata orelse return 0));
        log.debug("logind Unlock signal received", .{});
        self.callbacks.on_unlock(self.callbacks.ctx);
        return 0;
    }

    fn onPropertiesChanged(
        msg: ?*SdBusMessage,
        userdata: ?*anyopaque,
        _: ?*SdBusError,
    ) callconv(.c) c_int {
        const self: *LogindBridge = @ptrCast(@alignCast(userdata orelse return 0));
        const m = msg orelse return 0;

        var iface_ptr: ?[*:0]const u8 = null;
        if (sd_bus_message_read_basic(m, 's', @ptrCast(&iface_ptr)) < 0 or iface_ptr == null) {
            return 0;
        }
        if (!mem.eql(u8, mem.span(iface_ptr.?), mem.span(DBUS_LOGIND_MANAGER_INTERFACE))) {
            return 0;
        }
        if (sd_bus_message_enter_container(m, 'a', "{sv}") < 0) return 0;

        while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
            var prop_ptr: ?[*:0]const u8 = null;
            if (sd_bus_message_read_basic(m, 's', @ptrCast(&prop_ptr)) < 0 or prop_ptr == null) {
                return 0;
            }
            if (mem.eql(u8, mem.span(prop_ptr.?), "BlockInhibited")) {
                if (sd_bus_message_enter_container(m, 'v', "s") < 0) return 0;
                var locks_ptr: ?[*:0]const u8 = null;
                if (sd_bus_message_read_basic(m, 's', @ptrCast(&locks_ptr)) < 0 or locks_ptr == null) {
                    _ = sd_bus_message_exit_container(m);
                    return 0;
                }
                const inhibited = containsIdleLock(mem.span(locks_ptr.?));
                _ = sd_bus_message_exit_container(m);
                _ = sd_bus_message_exit_container(m);
                log.debug("logind BlockInhibited changed: idle_inhibited={}", .{inhibited});
                self.callbacks.on_idle_inhibit_changed(self.callbacks.ctx, inhibited);
                return 0;
            }
            if (sd_bus_message_skip(m, "v") < 0) return 0;
            if (sd_bus_message_exit_container(m) < 0) return 0;
        }
        return 0;
    }
};

fn containsIdleLock(locks: []const u8) bool {
    var it = mem.splitScalar(u8, locks, ':');
    while (it.next()) |token| {
        if (mem.eql(u8, token, "idle")) return true;
    }
    return false;
}

fn errMsg(err: *const SdBusError) []const u8 {
    if (err.message) |m| return mem.span(m);
    if (err.name) |n| return mem.span(n);
    return "unknown D-Bus error";
}
