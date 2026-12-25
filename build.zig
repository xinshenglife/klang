const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const builtin = @import("builtin");
    const is_windows = builtin.os.tag == .windows;
    const llvm_lib_dir = b.graph.environ_map.get("LLVM_LIB_DIR") orelse
        (if (is_windows) "C:\\Users\\hello\\scoop\\apps\\llvm\\current\\lib" else "/usr/lib/x86_64-linux-gnu");
    const llvm_root = std.fs.path.dirname(llvm_lib_dir) orelse llvm_lib_dir;
    const llvm_lib_name = b.graph.environ_map.get("LLVM_C_LIB") orelse
        (if (is_windows) "LLVM-C.lib" else if (builtin.os.tag == .macos) "libLLVM-C.dylib" else "libLLVM-C.so");
    const llvm_lib = if (std.fs.path.isAbsolute(llvm_lib_name))
        llvm_lib_name
    else
        std.fs.path.join(b.allocator, &.{ llvm_lib_dir, llvm_lib_name }) catch @panic("oom");
    const llvm_dll = std.fs.path.join(b.allocator, &.{ llvm_root, "bin", "LLVM-C.dll" }) catch @panic("oom");
    const llvm_bin = std.fs.path.join(b.allocator, &.{ llvm_root, "bin" }) catch @panic("oom");

    const exe = b.addExecutable(.{
        .name = "klang",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addAnonymousImport("std_snapshot", .{
        .root_source_file = b.path("std/embed.zig"),
    });
    exe.root_module.addObjectFile(b.graph.cwdRelativePath(llvm_lib));
    if (!is_windows) {
        exe.root_module.link_libc = true;
        exe.root_module.addRPath(b.graph.cwdRelativePath(llvm_lib_dir));
    }
    b.installArtifact(exe);

    if (is_windows) {
        const install_dll = b.addInstallFileWithDir(b.graph.cwdRelativePath(llvm_dll), .bin, "LLVM-C.dll");
        b.getInstallStep().dependOn(&install_dll.step);
    }

    const path_sep = if (is_windows) ";" else ":";
    const test_path = if (b.graph.environ_map.get("PATH")) |p|
        std.fmt.allocPrint(b.allocator, "{s}{s}{s}", .{ llvm_bin, path_sep, p }) catch @panic("oom")
    else
        llvm_bin;

    const unit_tests = b.addTest(.{
        .root_module = exe.root_module,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    run_unit_tests.setEnvironmentVariable("PATH", test_path);

    const e2e_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/e2e.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_e2e_tests = b.addRunArtifact(e2e_tests);
    run_e2e_tests.step.dependOn(b.getInstallStep());
    run_e2e_tests.setCwd(b.path("."));
    run_e2e_tests.setEnvironmentVariable("PATH", test_path);

    const package_tool = b.addExecutable(.{
        .name = "klang-package",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/package.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    const run_package_tool = b.addRunArtifact(package_tool);
    run_package_tool.setCwd(b.path("."));
    run_package_tool.addArg("zig-out/bin");
    run_package_tool.addArg("dist");
    run_package_tool.addArg("0.1.0-dev");
    run_package_tool.step.dependOn(b.getInstallStep());
    const package_step = b.step("package", "Create release tar archive and SHA-256 checksum");
    package_step.dependOn(&run_package_tool.step);

    const tool_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/package.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_tool_tests = b.addRunArtifact(tool_tests);
    run_tool_tests.setEnvironmentVariable("PATH", test_path);

    const test_step = b.step("test", "Run unit and end-to-end tests");
    test_step.dependOn(&run_unit_tests.step);
    test_step.dependOn(&run_e2e_tests.step);
    test_step.dependOn(&run_tool_tests.step);
}
