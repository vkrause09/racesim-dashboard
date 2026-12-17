const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const raylib_dep = b.dependency("raylib_zig", .{
        .target = target,
        .optimize = optimize,
    });
    const raylib = raylib_dep.module("raylib");
    const raylib_artifact = raylib_dep.artifact("raylib");

    // Dashboard (GUI subsystem: no console window)
    const dash = b.addExecutable(.{
        .name = "ACR dashboard",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "raylib", .module = raylib },
            },
        }),
    });
    dash.root_module.linkLibrary(raylib_artifact);
    dash.root_module.strip = true;
    if (target.result.os.tag == .windows) {
        dash.subsystem = .windows;
    }
    b.installArtifact(dash);

    const run_cmd = b.addRunArtifact(dash);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the ACR dashboard");
    run_step.dependOn(&run_cmd.step);

    // Probe (console subsystem: prints raw shared-memory fields)
    const probe = b.addExecutable(.{
        .name = "ACR probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probe.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    probe.root_module.strip = true;
    b.installArtifact(probe);

    const probe_cmd = b.addRunArtifact(probe);
    probe_cmd.step.dependOn(b.getInstallStep());
    const probe_step = b.step("probe", "Run the shared-memory probe (needs ACR running)");
    probe_step.dependOn(&probe_cmd.step);

    // Tests (struct layout asserts in ac.zig, gear encoding, etc.)
    const exe_tests = b.addTest(.{ .root_module = dash.root_module });
    const run_exe_tests = b.addRunArtifact(exe_tests);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);
}
