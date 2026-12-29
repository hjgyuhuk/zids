const Output = @This();

const std = @import("std");
const heap = std.heap;
const log = std.log;
const math = std.math;
const posix = std.posix;
const linux = std.os.linux;

const wayland = @import("wayland");
const wl = wayland.client.wl;
const ext = wayland.client.ext;

const Lock = @import("Lock.zig");
const Renderer = @import("Renderer.zig");

const ShmSlot = struct {
    output: *Output = undefined,
    buffer: ?*wl.Buffer = null,
    data: ?[]align(heap.page_size_min) u8 = null,
    width: u31 = 0,
    height: u31 = 0,
    scale: u31 = 0,
    busy: bool = false,
    initialized: bool = false,

    fn deinit(slot: *ShmSlot) void {
        if (slot.buffer) |buffer| {
            buffer.destroy();
            slot.buffer = null;
        }
        if (slot.data) |data| {
            posix.munmap(data);
            slot.data = null;
        }
        slot.width = 0;
        slot.height = 0;
        slot.scale = 0;
        slot.busy = false;
        slot.initialized = false;
    }

    fn ensure(
        slot: *ShmSlot,
        shm: *wl.Shm,
        width: u31,
        height: u31,
        scale: u31,
        bg_rgb: u24,
        user: []const u8,
    ) bool {
        if (slot.buffer != null and slot.width == width and slot.height == height and slot.scale == scale) {
            return true;
        }

        slot.deinit();

        const pixel_count = math.mul(usize, width, height) catch return false;
        const size = math.mul(usize, pixel_count, 4) catch return false;
        if (size == 0 or size > math.maxInt(i32)) return false;

        const fd_rc = linux.memfd_create("waylock-shm", linux.MFD.CLOEXEC);
        if (posix.errno(fd_rc) != .SUCCESS) {
            log.err("memfd_create failed: E{s}", .{@tagName(posix.errno(fd_rc))});
            return false;
        }
        const fd: posix.fd_t = @intCast(fd_rc);
        defer _ = posix.system.close(fd);

        const trunc_rc = posix.system.ftruncate(fd, @intCast(size));
        if (posix.errno(trunc_rc) != .SUCCESS) {
            log.err("ftruncate failed: E{s}", .{@tagName(posix.errno(trunc_rc))});
            return false;
        }

        const data = posix.mmap(
            null,
            size,
            .{ .READ = true, .WRITE = true },
            .{ .TYPE = .SHARED },
            fd,
            0,
        ) catch |err| {
            log.err("mmap failed: {s}", .{@errorName(err)});
            return false;
        };

        const pool = shm.createPool(fd, @intCast(size)) catch |err| {
            log.err("wl_shm.createPool failed: {s}", .{@errorName(err)});
            posix.munmap(data);
            return false;
        };
        defer pool.destroy();

        const stride: i32 = @intCast(@as(usize, width) * 4);
        const buffer = pool.createBuffer(
            0,
            @intCast(width),
            @intCast(height),
            stride,
            .xrgb8888,
        ) catch |err| {
            log.err("wl_shm_pool.createBuffer failed: {s}", .{@errorName(err)});
            posix.munmap(data);
            return false;
        };

        buffer.setListener(*ShmSlot, buffer_listener, slot);

        slot.buffer = buffer;
        slot.data = data;
        slot.width = width;
        slot.height = height;
        slot.scale = scale;
        slot.busy = false;
        slot.initialized = false;

        Renderer.fillBackground(slot.pixels(), bg_rgb);
        Renderer.renderUsername(slot.pixels(), width, height, scale, user, bg_rgb);
        return true;
    }

    fn pixels(slot: *ShmSlot) []u32 {
        const bytes = slot.data.?;
        const ptr: [*]u32 = @ptrCast(@alignCast(bytes.ptr));
        return ptr[0 .. @as(usize, slot.width) * @as(usize, slot.height)];
    }

    fn buffer_listener(_: *wl.Buffer, event: wl.Buffer.Event, slot: *ShmSlot) void {
        switch (event) {
            .release => {
                slot.busy = false;
                if (slot.output.needs_redraw) {
                    slot.output.render();
                }
            },
        }
    }
};

lock: *Lock,
name: u32,
wl_output: *wl.Output,
surface: ?*wl.Surface = null,
lock_surface: ?*ext.SessionLockSurfaceV1 = null,

configured: bool = false,
needs_redraw: bool = false,
// These fields are not used before the first configure is received.
width: u31 = undefined,
height: u31 = undefined,
scale: u31 = 1,
pending_scale: u31 = 1,

slots: [2]ShmSlot = .{ .{}, .{} },

link: wl.list.Link,

pub fn init_listener(output: *Output) void {
    for (&output.slots) |*slot| {
        slot.output = output;
    }
    output.wl_output.setListener(*Output, output_listener, output);
}

pub fn create_surface(output: *Output) !void {
    const surface = try output.lock.compositor.?.createSurface();
    output.surface = surface;

    const lock_surface = try output.lock.session_lock.?.getLockSurface(surface, output.wl_output);
    lock_surface.setListener(*Output, lock_surface_listener, output);
    output.lock_surface = lock_surface;
}

pub fn destroy(output: *Output) void {
    for (&output.slots) |*slot| {
        slot.deinit();
    }
    output.wl_output.release();
    if (output.lock_surface) |lock_surface| lock_surface.destroy();
    if (output.surface) |surface| surface.destroy();

    output.link.remove();
    output.lock.gpa.destroy(output);
}

fn output_listener(_: *wl.Output, event: wl.Output.Event, output: *Output) void {
    switch (event) {
        .scale => |ev| {
            output.pending_scale = @intCast(@max(1, ev.factor));
        },
        .done => {
            if (output.pending_scale != output.scale) {
                output.scale = output.pending_scale;
                if (output.configured) {
                    output.render();
                }
            }
        },
        else => {},
    }
}

fn lock_surface_listener(
    _: *ext.SessionLockSurfaceV1,
    event: ext.SessionLockSurfaceV1.Event,
    output: *Output,
) void {
    switch (event) {
        .configure => |ev| {
            output.configured = true;
            output.width = @min(math.maxInt(u31), ev.width);
            output.height = @min(math.maxInt(u31), ev.height);
            output.lock_surface.?.ackConfigure(ev.serial);
            output.render();
        },
    }
}

pub fn render(output: *Output) void {
    if (!output.configured) return;
    const surface = output.surface orelse return;
    const shm = output.lock.shm orelse return;
    if (output.width == 0 or output.height == 0) return;

    var eff_scale: u31 = @max(1, output.scale);
    var phys_w = math.mul(u31, output.width, eff_scale) catch 0;
    var phys_h = math.mul(u31, output.height, eff_scale) catch 0;
    if (phys_w == 0 or phys_h == 0) {
        eff_scale = 1;
        phys_w = output.width;
        phys_h = output.height;
    }

    var chosen: ?*ShmSlot = null;
    for (&output.slots) |*slot| {
        if (!slot.busy) {
            chosen = slot;
            break;
        }
    }
    const slot = chosen orelse {
        // Both buffers are currently held by the compositor; redraw as soon as one is released.
        output.needs_redraw = true;
        return;
    };

    if (!slot.ensure(shm, phys_w, phys_h, eff_scale, output.lock.palette.bg, output.lock.username())) {
        return;
    }

    const bounds = Renderer.renderInputBox(slot.pixels(), .{
        .width = phys_w,
        .height = phys_h,
        .scale = eff_scale,
        .state = output.lock.ui_state,
        .dot_count = output.lock.visible_dot_count(),
        .palette = output.lock.palette,
    });

    slot.busy = true;
    output.needs_redraw = false;

    surface.setBufferScale(@intCast(eff_scale));
    surface.attach(slot.buffer, 0, 0);
    if (!slot.initialized) {
        slot.initialized = true;
        surface.damageBuffer(0, 0, @intCast(phys_w), @intCast(phys_h));
    } else {
        surface.damageBuffer(bounds.x, bounds.y, bounds.width, bounds.height);
    }
    surface.commit();
}
