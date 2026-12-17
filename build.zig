const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const raylib_dep = b.dependency("raylib_zig", .{
        .target = target,
        .optimize = optimize,
    });
    const raylib = raylib_dep.module("raylib");
    const raygui = raylib_dep.module("raygui");
    const raylib_artifact = raylib_dep.artifact("raylib");

    const mod = b.addModule("simdash", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "raylib", .module = raylib },
            .{ .name = "raygui", .module = raygui },
        },
    });
    mod.linkLibrary(raylib_artifact);

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "simdash", .module = mod },
        },
    });

    // GUI build: launcher, dashboard, and editor windows.
    const gui = b.addExecutable(.{
        .name = "simdash",
        .root_module = exe_mod,
    });
    gui.root_module.strip = optimize != .debug;
    if (target.result.os.tag == .windows) gui.subsystem = .windows;
    b.installArtifact(gui);

    // Console build: `probe` mode with visible stdout.
    const console = b.addExecutable(.{
        .name = "simdash-console",
        .root_module = exe_mod,
    });
    console.root_module.strip = optimize != .debug;
    if (target.result.os.tag == .windows) console.subsystem = .console;
    b.installArtifact(console);

    const run_cmd = b.addRunArtifact(gui);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run simdash");
    run_step.dependOn(&run_cmd.step);

    const run_console = b.addRunArtifact(console);
    run_console.step.dependOn(b.getInstallStep());
    run_console.addPassthruArgs();
    const probe_step = b.step("probe", "Run simdash-console (telemetry probe)");
    probe_step.dependOn(&run_console.step);

    // Distributable folder: `zig build dist` installs both executables; the
    // runtime creates/writes `data/` next to them on first launch.
    const dist_step = b.step("dist", "Build distributable executables");
    dist_step.dependOn(b.getInstallStep());

    const tests = b.addTest(.{ .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_tests.step);
}
