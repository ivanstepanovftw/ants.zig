const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const clap = b.dependency("clap", .{ .target = target, .optimize = optimize });

    const mod = b.addModule("ants_zig", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
    });

    // No prototype executable
    const ui_exe = b.addExecutable(.{
        .name = "main.ui",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.ui.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "engine", .module = b.createModule(.{ .root_source_file = b.path("src/engine.zig") }) },
                .{ .name = "maps", .module = b.createModule(.{ .root_source_file = b.path("src/maps.zig") }) },
                .{ .name = "asm", .module = b.createModule(.{ .root_source_file = b.path("src/asm.zig") }) },
                .{ .name = "clap", .module = clap.module("clap") },
            },
        }),
    });
    b.installArtifact(ui_exe);

    const gym_random_exe = b.addExecutable(.{
        .name = "main.gym.random",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.gym.random.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "engine", .module = b.createModule(.{ .root_source_file = b.path("src/engine.zig") }) },
                .{ .name = "maps", .module = b.createModule(.{ .root_source_file = b.path("src/maps.zig") }) },
                .{ .name = "clap", .module = clap.module("clap") },
            },
        }),
    });
    b.installArtifact(gym_random_exe);

    const run_ui_step = b.step("run-ui", "Run the UI visualizer");
    const run_ui_cmd = b.addRunArtifact(ui_exe);
    run_ui_cmd.step.dependOn(b.getInstallStep());
    run_ui_step.dependOn(&run_ui_cmd.step);
    if (b.args) |args| {
        run_ui_cmd.addArgs(args);
    }

    const run_gym_step = b.step("run-gym-random", "Run the random search gym");
    const run_gym_cmd = b.addRunArtifact(gym_random_exe);
    run_gym_cmd.step.dependOn(b.getInstallStep());
    run_gym_step.dependOn(&run_gym_cmd.step);
    if (b.args) |args| {
        run_gym_cmd.addArgs(args);
    }


    // No default run step
    const mod_tests = b.addTest(.{
        .root_module = mod,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    // No exe tests
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
}
