const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const Manifest = struct { version: []const u8 };
    const manifest = std.zon.parse.fromSliceAlloc(Manifest, b.allocator, @embedFile("build.zig.zon"), null, .{
        .ignore_unknown_fields = true,
    }) catch @panic("invalid package version");
    const build_options = b.addOptions();
    build_options.addOption([]const u8, "version", manifest.version);
    build_options.addOption(bool, "full_tests", b.option(bool, "full-tests", "Run synthetic filesystem tests") orelse false);

    const vaxis = b.dependency("vaxis", .{
        .target = target,
        .optimize = optimize,
    });

    const lib_module = b.createModule(.{
        .root_source_file = b.path("lib/zdu.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_module.addImport("zdu", lib_module);
    test_module.addOptions("build_options", build_options);
    test_module.addImport("vaxis", vaxis.module("vaxis"));

    const app_tests = b.addTest(.{
        .root_module = test_module,
    });
    const run_app_tests = b.addRunArtifact(app_tests);

    const lib_tests = b.addTest(.{
        .root_module = lib_module,
    });
    const run_lib_tests = b.addRunArtifact(lib_tests);

    const test_step = b.step("test", "Run all tests");
    test_step.dependOn(&run_app_tests.step);
    test_step.dependOn(&run_lib_tests.step);

    // Integration tests depend on the binary being built first
    const install_step = b.getInstallStep();
    run_app_tests.step.dependOn(install_step);

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    exe_mod.addImport("zdu", lib_module);
    exe_mod.addOptions("build_options", build_options);
    exe_mod.addImport("vaxis", vaxis.module("vaxis"));

    const exe = b.addExecutable(.{
        .name = "zdu",
        .root_module = exe_mod,
    });
    b.installArtifact(exe);

    const test_binaries = b.step("test-binaries", "Install the CLI and test executables for native execution");
    test_binaries.dependOn(install_step);
    for ([_]*std.Build.Step.Compile{ app_tests, lib_tests }, [_][]const u8{ "zdu-app-tests", "zdu-lib-tests" }) |artifact, name| {
        const filename = if (target.result.os.tag == .windows) b.fmt("{s}.exe", .{name}) else name;
        test_binaries.dependOn(&b.addInstallArtifact(artifact, .{
            .dest_dir = .{ .override = .bin },
            .dest_sub_path = filename,
        }).step);
    }

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run the zdu executable");
    run_step.dependOn(&run_cmd.step);

    // Coverage step: run tests under kcov
    const cover_step = b.step("cover", "Generate test coverage report with kcov");
    const run_cover = b.addSystemCommand(&.{
        "kcov",
        "--clean",
        "--include-pattern=src/,lib/",
    });
    run_cover.addArg(b.pathJoin(&.{ b.install_path, "cover" }));
    run_cover.addArtifactArg(app_tests);
    cover_step.dependOn(&run_cover.step);
}
