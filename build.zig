const std = @import("std");
const Scanner = @import("wayland").Scanner;

fn attachLinuxDesktopBridges(b: *std.Build, mod: *std.Build.Module, target: std.Build.ResolvedTarget, use_vulkan: bool) void {
    if (target.result.os.tag != .linux) return;
    mod.link_libc = true;
    mod.addCSourceFile(.{
        .file = b.path("src/platform/river_protocols.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/river_input_mgr_protocol.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/river_libinput_protocol.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/river_input_config.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/river_bridge.c"),
        .flags = if (use_vulkan) &.{ "-std=c11", "-DZIUI_USE_VULKAN=1" } else &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/wlr_output_protocols.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/wlr_output_scale.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/sys_status.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/bt_status.c"),
        .flags = &.{"-std=c11"},
    });
    mod.addCSourceFile(.{
        .file = b.path("src/platform/sni_tray.c"),
        .flags = &.{"-std=c11"},
    });
    mod.linkSystemLibrary("wayland-client", .{});
    mod.linkSystemLibrary("xkbcommon", .{});
    mod.linkSystemLibrary("libsystemd", .{});
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const use_vulkan = b.option(bool, "vulkan", "Use Vulkan 2D backend for Linux Wayland multi-surface & ziui-settings (default: true)") orelse true;
    const build_waylock = b.option(bool, "waylock", "Build bundled waylock screen locker on Linux (default: true)") orelse true;
    const build_idle = b.option(bool, "idle", "Build bundled ziui-idle daemon on Linux (default: true)") orelse true;

    const build_opts = b.addOptions();
    build_opts.addOption(bool, "use_vulkan", use_vulkan);
    build_opts.addOption([]const u8, "pkg_name", "zids");

    const dep_ziui = b.dependency("ziui", .{
        .target = target,
        .optimize = optimize,
        .vulkan = use_vulkan,
    });
    const ziui_mod = dep_ziui.module("ziui");

    const dep_zigimg = b.dependency("zigimg", .{
        .target = target,
        .optimize = optimize,
    });
    const zigimg_mod = dep_zigimg.module("zigimg");

    // Reusable desktop core module (WM state, panels, wallpaper, protocols, system status)
    const zids_mod = b.addModule("zids", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ziui", .module = ziui_mod },
        },
    });
    zids_mod.addOptions("build_options", build_opts);
    attachLinuxDesktopBridges(b, zids_mod, target, use_vulkan);

    // Standalone ziui Desktop Settings app (cross-platform UI preview + live Linux River desktop sync)
    const settings_mod = b.createModule(.{
        .root_source_file = b.path("src/settings_app.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ziui", .module = ziui_mod },
            .{ .name = "zids", .module = zids_mod },
            .{ .name = "zigimg", .module = zigimg_mod },
        },
    });
    settings_mod.addOptions("build_options", build_opts);
    const settings_exe = b.addExecutable(.{
        .name = "ziui-settings",
        .root_module = settings_mod,
    });
    if (target.result.os.tag == .linux) settings_exe.linker_allow_shlib_undefined = true;
    b.installArtifact(settings_exe);

    const run_settings_cmd = b.addRunArtifact(settings_exe);
    run_settings_cmd.step.dependOn(b.getInstallStep());
    const run_settings_step = b.step("run-settings", "Run the ziui Desktop Settings app");
    run_settings_step.dependOn(&run_settings_cmd.step);

    // Linux River Window Manager + Desktop Shell (ziui-desktop)
    if (target.result.os.tag == .linux) {
        const desktop_mod = b.createModule(.{
            .root_source_file = b.path("src/river_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ziui", .module = ziui_mod },
                .{ .name = "zids", .module = zids_mod },
                .{ .name = "zigimg", .module = zigimg_mod },
            },
        });
        desktop_mod.addOptions("build_options", build_opts);
        desktop_mod.addIncludePath(b.path("vendor/plutovg/include"));
        desktop_mod.addIncludePath(b.path("vendor/plutovg/source"));
        desktop_mod.addIncludePath(b.path("vendor/plutosvg/source"));
        desktop_mod.addCSourceFiles(.{
            .files = &.{
                "vendor/plutovg/source/plutovg-blend.c",
                "vendor/plutovg/source/plutovg-canvas.c",
                "vendor/plutovg/source/plutovg-font.c",
                "vendor/plutovg/source/plutovg-ft-math.c",
                "vendor/plutovg/source/plutovg-ft-raster.c",
                "vendor/plutovg/source/plutovg-ft-stroker.c",
                "vendor/plutovg/source/plutovg-matrix.c",
                "vendor/plutovg/source/plutovg-paint.c",
                "vendor/plutovg/source/plutovg-path.c",
                "vendor/plutovg/source/plutovg-rasterize.c",
                "vendor/plutovg/source/plutovg-surface.c",
                "vendor/plutosvg/source/plutosvg.c",
                "src/svg_raster.c",
            },
            .flags = &.{
                "-std=c11",
                "-DPLUTOVG_BUILD_STATIC",
                "-DPLUTOSVG_BUILD_STATIC",
                "-DPLUTOVG_BUILD",
                "-DPLUTOSVG_BUILD",
            },
        });
        desktop_mod.linkSystemLibrary("m", .{});

        const desktop_exe = b.addExecutable(.{
            .name = "ziui-desktop",
            .root_module = desktop_mod,
        });
        desktop_exe.linker_allow_shlib_undefined = true;
        b.installArtifact(desktop_exe);

        const run_desktop_cmd = b.addRunArtifact(desktop_exe);
        run_desktop_cmd.step.dependOn(b.getInstallStep());
        const run_desktop_step = b.step("run-desktop", "Run the ziui-desktop River WM & desktop shell");
        run_desktop_step.dependOn(&run_desktop_cmd.step);

        // Bundled modified waylock screen locker (ext-session-lock-v1 + PAM)
        if (build_waylock) {
            if (b.lazyDependency("xkbcommon", .{})) |dep_xkbcommon| {
                const waylock_opts = b.addOptions();
                waylock_opts.addOption([]const u8, "version", "1.8.0-zids");

                const scanner = Scanner.create(b, .{});
                scanner.addSystemProtocol("staging/ext-session-lock/ext-session-lock-v1.xml");
                scanner.generate("wl_compositor", 4);
                scanner.generate("wl_shm", 1);
                scanner.generate("wl_output", 3);
                scanner.generate("wl_seat", 5);
                scanner.generate("ext_session_lock_manager_v1", 1);

                const wayland_mod = b.createModule(.{ .root_source_file = scanner.result });
                const xkbcommon_mod = dep_xkbcommon.module("xkbcommon");

                const waylock_mod = b.createModule(.{
                    .root_source_file = b.path("vendor/waylock/src/main.zig"),
                    .target = target,
                    .optimize = optimize,
                    .link_libc = true,
                });
                waylock_mod.addOptions("build_options", waylock_opts);
                waylock_mod.addImport("wayland", wayland_mod);
                waylock_mod.addImport("xkbcommon", xkbcommon_mod);
                waylock_mod.linkSystemLibrary("pam", .{});
                waylock_mod.linkSystemLibrary("wayland-client", .{});
                waylock_mod.linkSystemLibrary("xkbcommon", .{});

                const waylock_exe = b.addExecutable(.{
                    .name = "waylock",
                    .root_module = waylock_mod,
                });
                waylock_exe.linker_allow_shlib_undefined = true;
                b.installArtifact(waylock_exe);
                b.installLibFile("vendor/waylock/pam.d/waylock", "pam.d/waylock");
            }
        }

        // Bundled Zig idle daemon (ext-idle-notify-v1 + systemd-logind)
        if (build_idle) {
            const idle_opts = b.addOptions();
            idle_opts.addOption([]const u8, "version", "0.1.0");

            const idle_scanner = Scanner.create(b, .{});
            idle_scanner.addSystemProtocol("staging/ext-idle-notify/ext-idle-notify-v1.xml");
            idle_scanner.addCustomProtocol(b.path("src/idle/wlr-output-power-management-unstable-v1.xml"));
            idle_scanner.generate("wl_seat", 2);
            idle_scanner.generate("wl_output", 1);
            idle_scanner.generate("ext_idle_notifier_v1", 2);
            idle_scanner.generate("zwlr_output_power_manager_v1", 1);

            const idle_wayland_mod = b.createModule(.{ .root_source_file = idle_scanner.result });
            const idle_mod = b.createModule(.{
                .root_source_file = b.path("src/idle/main.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
            });
            idle_mod.addOptions("build_options", idle_opts);
            idle_mod.addImport("wayland", idle_wayland_mod);
            idle_mod.linkSystemLibrary("wayland-client", .{});
            idle_mod.linkSystemLibrary("libsystemd", .{});

            const idle_exe = b.addExecutable(.{
                .name = "ziui-idle",
                .root_module = idle_mod,
            });
            idle_exe.linker_allow_shlib_undefined = true;
            b.installArtifact(idle_exe);
        }
    }

    // Unit tests for pure-Zig desktop modules (cross-platform)
    const zids_tests = b.addTest(.{
        .root_module = zids_mod,
    });
    if (target.result.os.tag == .linux) zids_tests.linker_allow_shlib_undefined = true;
    const run_tests = b.addRunArtifact(zids_tests);
    const test_step = b.step("test", "Run zids desktop unit tests");
    test_step.dependOn(&run_tests.step);
}
