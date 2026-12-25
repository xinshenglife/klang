const std = @import("std");
const builtin = @import("builtin");
const ast = @import("ast.zig");
const parser = @import("parser.zig");
const packages = @import("packages.zig");
const lock_mod = @import("lock.zig");
const sema = @import("sema.zig");
const codegen = @import("codegen.zig");
const llvm_c = @import("llvm_c.zig");
const fmt_mod = @import("fmt.zig");
const mod = @import("mod.zig");
const semver = @import("semver.zig");
const registry = @import("registry.zig");
const stdlib = @import("stdlib.zig");

const Io = std.Io;

pub const version = "0.1.0-dev";
pub var registry_url: ?[]const u8 = null;
pub var registry_pubkey: ?[]const u8 = null;
pub const out_dir = ".klang/out";
const max_file_bytes: usize = 64 * 1024 * 1024;

pub const FmtMode = enum { print, diff, write };

pub const OptimizeMode = enum { debug, release_safe, release_fast, release_small };

pub const TestOptions = struct {
    enabled: bool = false,
    list: bool = false,
    filter: ?[]const u8 = null,
    run_name: ?[]const u8 = null,
    verbose: bool = false,
};

pub const BuildOptions = struct {
    target: ?[]const u8 = null,
    build_script: bool = false,
    optimize: OptimizeMode = .debug,
    optimize_explicit: bool = false,
    lto: bool = false,
    link_libs: []const []const u8 = &.{},
    test_opts: TestOptions = .{},
};

const ResolvedTarget = struct {
    zig_target: []const u8,
    llvm_triple: []const u8,
};

const OptimizeConfig = struct {
    level: c_int,
    passes: []const u8,
};

fn optimizeConfig(mode: OptimizeMode) OptimizeConfig {
    return switch (mode) {
        .debug => .{ .level = 0, .passes = "mem2reg,instcombine<no-verify-fixpoint>,simplifycfg" },
        .release_safe => .{ .level = 2, .passes = "default<O2>" },
        .release_fast => .{ .level = 3, .passes = "default<O3>" },
        .release_small => .{ .level = 2, .passes = "default<O2>" },
    };
}

fn ltoConfig(mode: OptimizeMode) OptimizeConfig {
    return switch (mode) {
        .debug, .release_safe, .release_small => .{ .level = 2, .passes = "default<O2>,globaldce" },
        .release_fast => .{ .level = 3, .passes = "default<O3>,globaldce" },
    };
}

fn resolveTarget(arena: std.mem.Allocator, stderr: *Io.Writer, target: []const u8) !?ResolvedTarget {
    var parts: [4][]const u8 = undefined;
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, target, '-');
    while (it.next()) |part| {
        if (part.len == 0 or count >= parts.len) {
            try stderr.print("error: unknown target '{s}'\n", .{target});
            return null;
        }
        parts[count] = part;
        count += 1;
    }
    if (count < 2) {
        try stderr.print("error: unknown target '{s}'\n", .{target});
        return null;
    }
    const arch = parts[0];
    const os_name = parts[1];
    const abi = if (count >= 3) parts[2] else null;
    const llvm_arch: []const u8 = if (std.mem.eql(u8, arch, "x86_64"))
        "x86_64"
    else if (std.mem.eql(u8, arch, "x86"))
        "i386"
    else if (std.mem.eql(u8, arch, "aarch64"))
        "aarch64"
    else if (std.mem.eql(u8, arch, "arm"))
        "arm"
    else if (std.mem.eql(u8, arch, "riscv64"))
        "riscv64"
    else if (std.mem.eql(u8, arch, "wasm32"))
        "wasm32"
    else {
        try stderr.print("error: unknown target '{s}'\n", .{target});
        return null;
    };
    const arm_musl = std.mem.eql(u8, arch, "arm") and std.mem.eql(u8, os_name, "linux") and abi != null and std.mem.eql(u8, abi.?, "musl");
    const llvm_triple = if (std.mem.eql(u8, os_name, "linux")) blk: {
        const env = abi orelse "gnu";
        if (!std.mem.eql(u8, env, "gnu") and !std.mem.eql(u8, env, "musl") and !std.mem.eql(u8, env, "none")) {
            try stderr.print("error: unknown target '{s}'\n", .{target});
            return null;
        }
        const llvm_env = if (arm_musl) "musleabihf" else if (std.mem.eql(u8, env, "none")) "gnu" else env;
        break :blk try std.fmt.allocPrint(arena, "{s}-unknown-linux-{s}", .{ llvm_arch, llvm_env });
    } else if (std.mem.eql(u8, os_name, "windows")) blk: {
        const env = abi orelse "gnu";
        if (!std.mem.eql(u8, env, "gnu") and !std.mem.eql(u8, env, "msvc")) {
            try stderr.print("error: unknown target '{s}'\n", .{target});
            return null;
        }
        break :blk try std.fmt.allocPrint(arena, "{s}-pc-windows-{s}", .{ llvm_arch, env });
    } else if (std.mem.eql(u8, os_name, "macos")) blk: {
        break :blk try std.fmt.allocPrint(arena, "{s}-apple-macosx", .{llvm_arch});
    } else if (std.mem.eql(u8, os_name, "freestanding")) blk: {
        break :blk try std.fmt.allocPrint(arena, "{s}-unknown-unknown", .{llvm_arch});
    } else {
        try stderr.print("error: unknown target '{s}'\n", .{target});
        return null;
    };
    return .{ .zig_target = if (arm_musl) "arm-linux-musleabihf" else target, .llvm_triple = llvm_triple };
}

const Artifacts = struct {
    exe_abs: []const u8,
};

fn readFile(io: Io, dir: Io.Dir, path: []const u8, allocator: std.mem.Allocator) !?[]u8 {
    return dir.readFileAlloc(io, path, allocator, .limited(max_file_bytes)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
}

const SourceFile = struct {
    name: []const u8,
    source: []const u8,
    module_id: u32 = 0,
    rel_path: ?[]const u8 = null,
};

const ParsedModule = struct {
    program: ast.Program,
    file_names: []const []const u8,
};

fn parseModule(
    arena: std.mem.Allocator,
    stderr: *Io.Writer,
    files: []const SourceFile,
    modules: []const packages.ModuleSpec,
) !?ParsedModule {
    var names = try arena.alloc([]const u8, files.len);
    var programs = try arena.alloc(ast.Program, files.len);
    for (files, 0..) |file, i| {
        names[i] = file.name;
        var p = parser.Parser.init(arena, file.source);
        p.file_id = @intCast(i);
        programs[i] = p.parse() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Syntax => {
                const d = p.diagnostic.?;
                try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ file.name, d.line, d.col, d.message });
                return null;
            },
        };
    }
    const pkg_files = try arena.alloc(packages.SourceFile, files.len);
    for (files, 0..) |file, i| {
        pkg_files[i] = .{
            .name = file.name,
            .source = file.source,
            .module_id = file.module_id,
            .rel_path = file.rel_path,
        };
    }
    const merged = (try packages.prepare(arena, stderr, modules, pkg_files, programs)) orelse return null;
    return .{
        .program = merged,
        .file_names = names,
    };
}

fn targetIsWindows(resolved: ?ResolvedTarget) bool {
    if (resolved) |rt| return std.mem.indexOf(u8, rt.llvm_triple, "windows") != null;
    return builtin.os.tag == .windows;
}

fn targetRestricted(resolved: ?ResolvedTarget) bool {
    if (resolved) |rt| return std.mem.indexOf(u8, rt.llvm_triple, "wasm32") != null or std.mem.indexOf(u8, rt.llvm_triple, "freestanding") != null;
    return false;
}

fn targetRuntimeAsm(resolved: ?ResolvedTarget) u8 {
    if (resolved) |rt| {
        if (std.mem.indexOf(u8, rt.llvm_triple, "windows") != null) return 0;
        if (std.mem.indexOf(u8, rt.llvm_triple, "macos") != null) {
            if (std.mem.startsWith(u8, rt.llvm_triple, "x86_64-")) return 6;
            if (std.mem.startsWith(u8, rt.llvm_triple, "aarch64-")) return 7;
            return 0;
        }
        if (std.mem.indexOf(u8, rt.llvm_triple, "linux") != null) {
            if (std.mem.startsWith(u8, rt.llvm_triple, "x86_64-")) return 1;
            if (std.mem.startsWith(u8, rt.llvm_triple, "aarch64-")) return 2;
            if (std.mem.startsWith(u8, rt.llvm_triple, "riscv64-")) return 3;
            if (std.mem.startsWith(u8, rt.llvm_triple, "i386-")) return 4;
            if (std.mem.startsWith(u8, rt.llvm_triple, "arm-")) return 5;
        }
        return 0;
    }
    if (builtin.os.tag == .windows) return 0;
    if (builtin.os.tag == .macos) {
        if (builtin.cpu.arch == .x86_64) return 6;
        if (builtin.cpu.arch == .aarch64) return 7;
        return 0;
    }
    if (builtin.os.tag == .linux) {
        if (builtin.cpu.arch == .x86_64) return 1;
        if (builtin.cpu.arch == .aarch64) return 2;
        if (builtin.cpu.arch == .riscv64) return 3;
        if (builtin.cpu.arch == .x86) return 4;
        if (builtin.cpu.arch == .arm) return 5;
    }
    return 0;
}

fn targetCoroAsm(resolved: ?ResolvedTarget) u8 {
    if (resolved) |rt| {
        if (std.mem.indexOf(u8, rt.llvm_triple, "macos") != null) {
            if (std.mem.startsWith(u8, rt.llvm_triple, "x86_64-")) return 6;
            if (std.mem.startsWith(u8, rt.llvm_triple, "aarch64-")) return 7;
            return 0;
        }
        if (std.mem.indexOf(u8, rt.llvm_triple, "musl") == null) return 0;
        if (std.mem.startsWith(u8, rt.llvm_triple, "x86_64-")) return 1;
        if (std.mem.startsWith(u8, rt.llvm_triple, "aarch64-")) return 2;
        if (std.mem.startsWith(u8, rt.llvm_triple, "riscv64-")) return 3;
        if (std.mem.startsWith(u8, rt.llvm_triple, "i386-")) return 4;
        if (std.mem.startsWith(u8, rt.llvm_triple, "arm-")) return 5;
        return 0;
    }
    if (builtin.os.tag == .macos) {
        if (builtin.cpu.arch == .x86_64) return 6;
        if (builtin.cpu.arch == .aarch64) return 7;
        return 0;
    }
    if (builtin.abi == .musl) {
        if (builtin.cpu.arch == .x86_64) return 1;
        if (builtin.cpu.arch == .aarch64) return 2;
        if (builtin.cpu.arch == .riscv64) return 3;
        if (builtin.cpu.arch == .x86) return 4;
        if (builtin.cpu.arch == .arm) return 5;
    }
    return 0;
}

fn targetPtrBits(resolved: ?ResolvedTarget) u8 {
    if (resolved) |rt| {
        if (std.mem.startsWith(u8, rt.llvm_triple, "i386-") or
            std.mem.startsWith(u8, rt.llvm_triple, "arm-") or
            std.mem.startsWith(u8, rt.llvm_triple, "wasm32-")) return 32;
        return 64;
    }
    return @bitSizeOf(usize);
}

fn compileParsed(arena: std.mem.Allocator, stderr: *Io.Writer, parsed: *const ParsedModule, require_main: bool, lto: bool, windows: bool, ptr_bits: u8, restricted: bool, coro_asm: u8, runtime_asm: u8, test_opts: TestOptions, build_script: bool) !?[]const u8 {
    var s = sema.Sema{ .allocator = arena, .require_main = require_main, .test_mode = test_opts.enabled, .build_script = build_script };
    s.check(&parsed.program) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Semantic => {
            const d = s.diagnostic.?;
            const name = if (d.file_id < parsed.file_names.len) parsed.file_names[d.file_id] else "module";
            try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ name, d.line, d.col, d.message });
            return null;
        },
    };
    return codegen.emit(arena, &s.checked, &parsed.program, parsed.file_names[0], lto, windows, ptr_bits, parsed.file_names, restricted, coro_asm, runtime_asm, .{ .enabled = test_opts.enabled, .filter = test_opts.filter, .run_name = test_opts.run_name, .verbose = test_opts.verbose }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.UnsupportedTarget => {
            try stderr.print("module: error: threading/async/sync features are not supported on wasm32/freestanding targets\n", .{});
            return null;
        },
        else => {
            try stderr.print("module: error: internal codegen failure: {s}\n", .{@errorName(err)});
            return null;
        },
    };
}

fn collectRootModuleFiles(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer) !?std.ArrayList([]const u8) {
    var list: std.ArrayList([]const u8) = .empty;
    var dir = cwd_dir.openDir(io, ".", .{ .iterate = true }) catch |err| {
        try stderr.print("error: cannot open current directory: {s}\n", .{@errorName(err)});
        return null;
    };
    defer dir.close(io);
    var walker = dir.walk(arena) catch |err| {
        try stderr.print("error: cannot walk project directory: {s}\n", .{@errorName(err)});
        return null;
    };
    defer walker.deinit();
    while (true) {
        const maybe_entry = walker.next(io) catch |err| {
            try stderr.print("error: cannot walk project directory: {s}\n", .{@errorName(err)});
            return null;
        };
        const entry = maybe_entry orelse break;
        if (entry.kind != .file) continue;
        if (isBuildOutputDir(entry.path)) continue;
        if (pathStartsWithDir(entry.path, "test")) continue;
        if (!std.mem.endsWith(u8, entry.path, ".klang")) continue;
        if (std.mem.endsWith(u8, entry.path, "_test.klang")) continue;
        const rel = try normalizeSlashes(arena, entry.path);
        if (std.mem.eql(u8, rel, "build.klang")) continue;
        try list.append(arena, rel);
    }
    sortStrings(list.items);
    return list;
}

fn loadSourceFiles(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    paths: []const []const u8,
) !?[]SourceFile {
    var files = try arena.alloc(SourceFile, paths.len);
    for (paths, 0..) |path, i| {
        const source = (try readFile(io, cwd_dir, path, arena)) orelse {
            try stderr.print("error: cannot read '{s}': file not found\n", .{path});
            return null;
        };
        const rel = try normalizeSlashes(arena, path);
        files[i] = .{ .name = rel, .source = source, .rel_path = rel };
    }
    return files;
}

fn dirOf(name: []const u8) []const u8 {
    const idx = std.mem.lastIndexOfScalar(u8, name, '/') orelse return "";
    return name[0..idx];
}

fn loadManifest(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer) !mod.Manifest {
    const source = (try readFile(io, cwd_dir, "klang.mod", arena)) orelse {
        try stderr.writeAll("error: klang.mod not found in current directory\n");
        return error.Reported;
    };
    var mp = mod.Parser{ .allocator = arena };
    return mp.parse(source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => {
            const d = mp.diagnostic.?;
            try stderr.print("klang.mod:{d}:{d}: error: {s}\n", .{ d.line, d.col, d.message });
            return error.Reported;
        },
    };
}

fn optimizeName(mode: OptimizeMode) []const u8 {
    return switch (mode) {
        .debug => "Debug",
        .release_safe => "ReleaseSafe",
        .release_fast => "ReleaseFast",
        .release_small => "ReleaseSmall",
    };
}

fn fileExists(io: Io, cwd_dir: Io.Dir, path: []const u8) bool {
    _ = cwd_dir.statFile(io, path, .{}) catch return false;
    return true;
}

fn computeBuildFingerprint(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    files: []const SourceFile,
    modules: []const packages.ModuleSpec,
    base_name: []const u8,
    options: BuildOptions,
    resolved_target: ?ResolvedTarget,
    is_library: bool,
) ![]const u8 {
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    sha.update("klang-cache-v1\n");
    sha.update(if (is_library) "lib\n" else "exe\n");
    sha.update(base_name);
    sha.update("\n");
    sha.update(optimizeName(options.optimize));
    sha.update("\n");
    sha.update(if (options.lto) "lto=1\n" else "lto=0\n");
    sha.update(if (options.test_opts.enabled) "test=1\n" else "test=0\n");
    if (options.test_opts.filter) |f| {
        sha.update("test-filter:");
        sha.update(f);
        sha.update("\n");
    }
    if (options.test_opts.run_name) |r| {
        sha.update("test-run:");
        sha.update(r);
        sha.update("\n");
    }
    sha.update(if (options.test_opts.verbose) "test-verbose=1\n" else "test-verbose=0\n");
    if (resolved_target) |rt| {
        sha.update("target=");
        sha.update(rt.zig_target);
        sha.update("\n");
        sha.update(rt.llvm_triple);
        sha.update("\n");
    } else {
        sha.update("target=default\n");
    }
    for (options.link_libs) |lib_path| {
        sha.update("link-lib:");
        sha.update(lib_path);
        sha.update("\n");
        if (try readFile(io, cwd_dir, lib_path, arena)) |data| {
            sha.update(data);
        }
        sha.update("\n");
    }
    for (modules) |m| {
        sha.update("module:");
        sha.update(m.path);
        sha.update("\n");
        sha.update(m.version);
        sha.update("\n");
    }
    for (files) |f| {
        sha.update("file:");
        sha.update(f.name);
        sha.update("\n");
        var len_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &len_bytes, f.source.len, .little);
        sha.update(&len_bytes);
        sha.update(f.source);
        sha.update("\n");
    }
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    sha.final(&digest);
    return try std.fmt.allocPrint(arena, "{s}", .{std.fmt.bytesToHex(digest, .lower)});
}

fn cacheHit(io: Io, cwd_dir: Io.Dir, arena: std.mem.Allocator, cache_rel: []const u8, fingerprint: []const u8, artifacts: []const []const u8) !bool {
    const cached = (try readFile(io, cwd_dir, cache_rel, arena)) orelse return false;
    const trimmed = std.mem.trim(u8, cached, " \t\r\n");
    if (!std.mem.eql(u8, trimmed, fingerprint)) return false;
    for (artifacts) |path| {
        if (!fileExists(io, cwd_dir, path)) return false;
    }
    return true;
}

fn writeCacheFile(io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer, cache_rel: []const u8, fingerprint: []const u8) !void {
    cwd_dir.writeFile(io, .{ .sub_path = cache_rel, .data = fingerprint }) catch |err| {
        try stderr.print("error: cannot write '{s}': {s}\n", .{ cache_rel, @errorName(err) });
        return error.Reported;
    };
}

fn compileAndLink(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    files: []const SourceFile,
    modules: []const packages.ModuleSpec,
    base_name: []const u8,
    options: BuildOptions,
) !Artifacts {
    const resolved_target: ?ResolvedTarget = if (options.target) |t| ((try resolveTarget(arena, stderr, t)) orelse return error.Reported) else null;
    const opt_cfg = if (options.lto) ltoConfig(options.optimize) else optimizeConfig(options.optimize);

    const ir_rel = try std.fmt.allocPrint(arena, "{s}/{s}.ll", .{ out_dir, base_name });
    const obj_rel = try std.fmt.allocPrint(arena, "{s}/{s}.obj", .{ out_dir, base_name });
    const bc_rel = try std.fmt.allocPrint(arena, "{s}/{s}.bc", .{ out_dir, base_name });
    const cache_rel = try std.fmt.allocPrint(arena, "{s}/{s}.cache", .{ out_dir, base_name });
    const exe_suffix = if (builtin.os.tag == .windows) ".exe" else "";
    const exe_rel = try std.fmt.allocPrint(arena, "{s}/{s}{s}", .{ out_dir, base_name, exe_suffix });
    const cwd_path = try std.process.currentPathAlloc(io, arena);
    const exe_abs = try std.fs.path.join(arena, &.{ cwd_path, exe_rel });

    const fingerprint = try computeBuildFingerprint(arena, io, cwd_dir, files, modules, base_name, options, resolved_target, false);
    const artifacts: []const []const u8 = if (options.lto) &.{ ir_rel, obj_rel, bc_rel, exe_rel } else &.{ ir_rel, obj_rel, exe_rel };
    if (try cacheHit(io, cwd_dir, arena, cache_rel, fingerprint, artifacts)) {
        return .{ .exe_abs = exe_abs };
    }

    const parsed = (try parseModule(arena, stderr, files, modules)) orelse return error.Reported;
    const ir = (try compileParsed(arena, stderr, &parsed, !options.test_opts.enabled, options.lto, targetIsWindows(resolved_target), targetPtrBits(resolved_target), targetRestricted(resolved_target), targetCoroAsm(resolved_target), targetRuntimeAsm(resolved_target), options.test_opts, options.build_script)) orelse return error.Reported;

    cwd_dir.createDirPath(io, out_dir) catch |err| {
        try stderr.print("error: cannot create output directory '{s}': {s}\n", .{ out_dir, @errorName(err) });
        return error.Reported;
    };

    cwd_dir.writeFile(io, .{ .sub_path = ir_rel, .data = ir }) catch |err| {
        try stderr.print("error: cannot write '{s}': {s}\n", .{ ir_rel, @errorName(err) });
        return error.Reported;
    };

    var llvm_err: []const u8 = "";
    const llvm_triple: ?[]const u8 = if (resolved_target) |rt| rt.llvm_triple else null;
    if (!llvm_c.emitObject(arena, ir, obj_rel, llvm_triple, opt_cfg.level, opt_cfg.passes, &llvm_err)) {
        try stderr.print("error: {s}\n", .{llvm_err});
        return error.Reported;
    }
    if (options.lto) {
        if (!llvm_c.emitBitcode(arena, ir, bc_rel, llvm_triple, opt_cfg.level, opt_cfg.passes, &llvm_err)) {
            try stderr.print("error: {s}\n", .{llvm_err});
            return error.Reported;
        }
    }

    var cc_argv: std.ArrayList([]const u8) = .empty;
    try cc_argv.appendSlice(arena, &.{ "zig", "cc" });
    if (resolved_target) |rt| {
        try cc_argv.appendSlice(arena, &.{ "-target", rt.zig_target });
    }
    try cc_argv.append(arena, obj_rel);
    for (options.link_libs) |lib_path| {
        try cc_argv.append(arena, lib_path);
    }
    try cc_argv.appendSlice(arena, &.{ "-o", exe_rel });

    const result = std.process.run(arena, io, .{
        .argv = cc_argv.items,
        .cwd = .{ .dir = cwd_dir },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    }) catch |err| {
        try stderr.print("error: failed to invoke 'zig cc': {s}\n", .{@errorName(err)});
        return error.Reported;
    };
    if (!result.term.success()) {
        try stderr.print("error: 'zig cc' failed\n{s}", .{result.stderr});
        return error.Reported;
    }

    try writeCacheFile(io, cwd_dir, stderr, cache_rel, fingerprint);
    return .{ .exe_abs = exe_abs };
}

fn compileLibrary(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    files: []const SourceFile,
    modules: []const packages.ModuleSpec,
    base_name: []const u8,
    options: BuildOptions,
) !void {
    const resolved_target: ?ResolvedTarget = if (options.target) |t| ((try resolveTarget(arena, stderr, t)) orelse return error.Reported) else null;
    const opt_cfg = if (options.lto) ltoConfig(options.optimize) else optimizeConfig(options.optimize);

    const ir_rel = try std.fmt.allocPrint(arena, "{s}/{s}.ll", .{ out_dir, base_name });
    const obj_rel = try std.fmt.allocPrint(arena, "{s}/{s}.obj", .{ out_dir, base_name });
    const bc_rel = try std.fmt.allocPrint(arena, "{s}/{s}.bc", .{ out_dir, base_name });
    const cache_rel = try std.fmt.allocPrint(arena, "{s}/{s}.cache", .{ out_dir, base_name });
    const lib_suffix = if (builtin.os.tag == .windows) ".lib" else ".a";
    const lib_rel = try std.fmt.allocPrint(arena, "{s}/{s}{s}", .{ out_dir, base_name, lib_suffix });

    const fingerprint = try computeBuildFingerprint(arena, io, cwd_dir, files, modules, base_name, options, resolved_target, true);
    const artifacts: []const []const u8 = if (options.lto) &.{ ir_rel, obj_rel, bc_rel, lib_rel } else &.{ ir_rel, obj_rel, lib_rel };
    if (try cacheHit(io, cwd_dir, arena, cache_rel, fingerprint, artifacts)) return;

    const parsed = (try parseModule(arena, stderr, files, modules)) orelse return error.Reported;
    const ir = (try compileParsed(arena, stderr, &parsed, false, options.lto, targetIsWindows(resolved_target), targetPtrBits(resolved_target), targetRestricted(resolved_target), targetCoroAsm(resolved_target), targetRuntimeAsm(resolved_target), .{}, false)) orelse return error.Reported;

    cwd_dir.createDirPath(io, out_dir) catch |err| {
        try stderr.print("error: cannot create output directory '{s}': {s}\n", .{ out_dir, @errorName(err) });
        return error.Reported;
    };

    cwd_dir.writeFile(io, .{ .sub_path = ir_rel, .data = ir }) catch |err| {
        try stderr.print("error: cannot write '{s}': {s}\n", .{ ir_rel, @errorName(err) });
        return error.Reported;
    };
    var llvm_err: []const u8 = "";
    const llvm_triple: ?[]const u8 = if (resolved_target) |rt| rt.llvm_triple else null;
    if (!llvm_c.emitObject(arena, ir, obj_rel, llvm_triple, opt_cfg.level, opt_cfg.passes, &llvm_err)) {
        try stderr.print("error: {s}\n", .{llvm_err});
        return error.Reported;
    }
    if (options.lto) {
        if (!llvm_c.emitBitcode(arena, ir, bc_rel, llvm_triple, opt_cfg.level, opt_cfg.passes, &llvm_err)) {
            try stderr.print("error: {s}\n", .{llvm_err});
            return error.Reported;
        }
    }

    const result = std.process.run(arena, io, .{
        .argv = &.{ "zig", "ar", "rcs", lib_rel, obj_rel },
        .cwd = .{ .dir = cwd_dir },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    }) catch |err| {
        try stderr.print("error: failed to invoke 'zig ar': {s}\n", .{@errorName(err)});
        return error.Reported;
    };
    if (!result.term.success()) {
        try stderr.print("error: 'zig ar' failed\n{s}", .{result.stderr});
        return error.Reported;
    }
    try writeCacheFile(io, cwd_dir, stderr, cache_rel, fingerprint);
}

fn runExecutable(io: Io, cwd_dir: Io.Dir, exe_abs: []const u8) !?u8 {
    var child = std.process.spawn(io, .{
        .argv = &.{exe_abs},
        .cwd = .{ .dir = cwd_dir },
        .stdin = .inherit,
        .stdout = .inherit,
        .stderr = .inherit,
    }) catch return null;
    const term = child.wait(io) catch return null;
    return switch (term) {
        .exited => |code| code,
        else => null,
    };
}

const ExternalDeps = struct {
    modules: []packages.ModuleSpec,
    files: []SourceFile,
    lock: lock_mod.Lock,
};

fn sortLockRequires(items: []lock_mod.LockRequire) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key = items[i];
        var j = i;
        while (j > 0) : (j -= 1) {
            const prev = items[j - 1];
            const ord = std.mem.order(u8, prev.module, key.module);
            if (ord == .lt or (ord == .eq and std.mem.order(u8, prev.version, key.version) != .gt)) break;
            items[j] = prev;
        }
        items[j] = key;
    }
}

fn sortFileEntries(items: []lock_mod.FileEntry) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key = items[i];
        var j = i;
        while (j > 0 and std.mem.order(u8, items[j - 1].rel_path, key.rel_path) == .gt) : (j -= 1) {
            items[j] = items[j - 1];
        }
        items[j] = key;
    }
}

const LoadedRequire = struct {
    module: []const u8,
    version: []const u8,
    git_url: ?[]const u8 = null,
    git_ref: ?[]const u8 = null,
};

fn packageDirExists(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, klang_path: []const u8, module: []const u8, pkg_version: []const u8) !bool {
    const version_dir = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", module, pkg_version });
    var dir = cwd_dir.openDir(io, version_dir, .{}) catch return false;
    dir.close(io);
    return true;
}

const DownloadJob = struct {
    module: []const u8,
    version: []const u8,
    base_url: []const u8,
    bundle: ?[]u8 = null,
    sig: ?[]u8 = null,
    err: ?[]u8 = null,
    ok: bool = false,
};

fn downloadJobFn(job: *DownloadJob, io: Io) void {
    var err_text: []const u8 = "";
    job.ok = registry.downloadPackageBytes(std.heap.page_allocator, io, job.base_url, job.module, job.version, &job.bundle, &job.sig, &err_text);
    if (!job.ok) {
        job.err = std.heap.page_allocator.dupe(u8, err_text) catch null;
    }
}

fn prefetchMissingRequires(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    klang_path: []const u8,
    requires: []const mod.Require,
) !bool {
    var jobs: std.ArrayList(DownloadJob) = .empty;
    for (requires) |req| {
        if (try packageDirExists(arena, io, cwd_dir, klang_path, req.module, req.version)) continue;
        if (req.git_url) |url| {
            if (!try registry.fetchGitPackage(arena, io, cwd_dir, stderr, klang_path, req.module, req.version, url, req.git_ref)) return false;
            continue;
        }
        if (registry_url) |base| {
            if (registry_pubkey == null or registry_pubkey.?.len == 0) {
                try stderr.writeAll("error: KLANG_REGISTRY_PUBKEY must be set to verify registry downloads\n");
                return false;
            }
            try jobs.append(arena, .{ .module = req.module, .version = req.version, .base_url = base });
        }
    }
    if (jobs.items.len == 0) return true;
    var threads: std.ArrayList(std.Thread) = .empty;
    for (jobs.items) |*job| {
        const th = std.Thread.spawn(.{}, downloadJobFn, .{ job, io }) catch {
            try stderr.writeAll("error: failed to spawn download worker\n");
            return false;
        };
        try threads.append(arena, th);
    }
    for (threads.items) |th| th.join();
    var all_ok = true;
    for (jobs.items) |*job| {
        defer {
            if (job.bundle) |b| std.heap.page_allocator.free(b);
            if (job.sig) |s| std.heap.page_allocator.free(s);
            if (job.err) |e| std.heap.page_allocator.free(e);
        }
        if (!job.ok) {
            try stderr.print("error: download failed for '{s}@{s}': {s}\n", .{ job.module, job.version, job.err orelse "unknown error" });
            all_ok = false;
            continue;
        }
        if (!try registry.validateAndExtract(arena, io, cwd_dir, stderr, klang_path, job.module, job.version, job.bundle.?, job.sig.?, registry_pubkey.?)) {
            all_ok = false;
        }
    }
    return all_ok;
}

fn ensurePackageAvailable(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    klang_path: []const u8,
    item: LoadedRequire,
    dry_run: bool,
) !bool {
    if (try packageDirExists(arena, io, cwd_dir, klang_path, item.module, item.version)) return true;
    if (dry_run) {
        try stderr.print("error: missing package '{s}@{s}' in klang_path\n", .{ item.module, item.version });
        return false;
    }
    if (item.git_url) |url| {
        return registry.fetchGitPackage(arena, io, cwd_dir, stderr, klang_path, item.module, item.version, url, item.git_ref);
    }
    if (registry_url) |base| {
        if (registry_pubkey == null or registry_pubkey.?.len == 0) {
            try stderr.writeAll("error: KLANG_REGISTRY_PUBKEY must be set to verify registry downloads\n");
            return false;
        }
        return registry.fetchPackageToCache(arena, io, cwd_dir, stderr, klang_path, item.module, item.version, base, registry_pubkey);
    }
    try stderr.print("error: missing package '{s}@{s}' in klang_path\n", .{ item.module, item.version });
    return false;
}

fn fetchRegistryVersions(
    arena: std.mem.Allocator,
    io: Io,
    stderr: *Io.Writer,
    base: []const u8,
    module: []const u8,
) !?[]const []const u8 {
    const url = try registry.versionsUrl(arena, base, module);
    var err_text: []const u8 = "";
    const text = registry.httpGet(arena, io, url, &err_text) orelse {
        try stderr.print("error: cannot fetch versions for '{s}': {s}\n", .{ module, err_text });
        return null;
    };
    const pubkey = registry_pubkey orelse {
        try stderr.writeAll("error: KLANG_REGISTRY_PUBKEY must be set to verify registry downloads\n");
        return null;
    };
    if (pubkey.len == 0) {
        try stderr.writeAll("error: KLANG_REGISTRY_PUBKEY must be set to verify registry downloads\n");
        return null;
    }
    const sig_url = try registry.versionsSigUrl(arena, base, module);
    const sig_text = registry.httpGet(arena, io, sig_url, &err_text) orelse {
        try stderr.print("error: cannot fetch versions signature for '{s}': {s}\n", .{ module, err_text });
        return null;
    };
    if (!registry.verifySignature(text, sig_text, pubkey)) {
        try stderr.print("error: signature verification failed for versions list of '{s}'\n", .{module});
        return null;
    }
    var versions: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) continue;
        try versions.append(arena, try arena.dupe(u8, line));
    }
    return try versions.toOwnedSlice(arena);
}

fn resolveVersionRange(
    arena: std.mem.Allocator,
    io: Io,
    stderr: *Io.Writer,
    module: []const u8,
    range: []const u8,
) !?[]const u8 {
    if (semver.isExact(range)) return range;
    const base = registry_url orelse {
        try stderr.print("error: version range '{s}' for '{s}' requires KLANG_REGISTRY\n", .{ range, module });
        return null;
    };
    const versions = (try fetchRegistryVersions(arena, io, stderr, base, module)) orelse return null;
    const best = semver.selectBestVersion(range, versions) orelse {
        try stderr.print("error: no version of '{s}' satisfies '{s}'\n", .{ module, range });
        return null;
    };
    return best;
}

const ConstraintState = struct {
    specs: std.ArrayList([]const u8) = .empty,
    selected: []const u8 = "",
};

const ResolutionState = struct {
    constraints: std.StringHashMapUnmanaged(ConstraintState) = .empty,
    versions_cache: std.StringHashMapUnmanaged([]const []const u8) = .empty,
};

fn versionSatisfiesSpec(spec: []const u8, version_str: []const u8) bool {
    if (semver.isExact(spec)) return std.mem.eql(u8, spec, version_str);
    const ver = semver.parseVersion(version_str) orelse return false;
    return semver.matchesRange(spec, ver);
}

fn findLockedVersionForSpecs(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    module: []const u8,
    specs: []const []const u8,
) !?[]const u8 {
    if (try readFile(io, cwd_dir, "klang.lock", arena)) |lock_text| {
        if (try lock_mod.parse(arena, lock_text)) |parsed| {
            for (parsed.requires) |lr| {
                if (!std.mem.eql(u8, lr.module, module)) continue;
                var ok = true;
                for (specs) |sp| {
                    if (!versionSatisfiesSpec(sp, lr.version)) {
                        ok = false;
                        break;
                    }
                }
                if (ok) return lr.version;
            }
        }
    }
    return null;
}

fn fetchVersionsCached(
    arena: std.mem.Allocator,
    io: Io,
    stderr: *Io.Writer,
    res: *ResolutionState,
    module: []const u8,
) !?[]const []const u8 {
    if (res.versions_cache.get(module)) |cached| return cached;
    const base = registry_url orelse {
        try stderr.print("error: version range for '{s}' requires KLANG_REGISTRY\n", .{module});
        return null;
    };
    const versions = (try fetchRegistryVersions(arena, io, stderr, base, module)) orelse return null;
    try res.versions_cache.put(arena, try arena.dupe(u8, module), versions);
    return versions;
}

fn resolveTransitiveConstraint(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    res: *ResolutionState,
    module: []const u8,
    spec: []const u8,
    update_lock: bool,
) !?struct { version: []const u8, changed: bool } {
    var state = res.constraints.get(module) orelse ConstraintState{};
    var already = false;
    for (state.specs.items) |existing| {
        if (std.mem.eql(u8, existing, spec)) {
            already = true;
            break;
        }
    }
    if (already) return .{ .version = state.selected, .changed = false };
    try state.specs.append(arena, spec);

    var exact_version: ?[]const u8 = null;
    for (state.specs.items) |sp| {
        if (semver.isExact(sp)) {
            if (exact_version) |ev| {
                if (!std.mem.eql(u8, ev, sp)) {
                    try stderr.print("error: dependency conflict for '{s}': '{s}' and '{s}'\n", .{ module, ev, sp });
                    return null;
                }
            } else {
                exact_version = sp;
            }
        }
    }

    var selected: []const u8 = "";
    if (exact_version) |ev| {
        for (state.specs.items) |sp| {
            if (!versionSatisfiesSpec(sp, ev)) {
                try stderr.print("error: dependency conflict for '{s}': '{s}' and '{s}'\n", .{ module, ev, sp });
                return null;
            }
        }
        selected = ev;
    } else if (state.specs.items.len == 1) {
        const only = state.specs.items[0];
        if (!update_lock) {
            if (try findLockedVersionForSpecs(arena, io, cwd_dir, module, state.specs.items)) |lv| selected = lv;
        }
        if (selected.len == 0) {
            const versions = (try fetchVersionsCached(arena, io, stderr, res, module)) orelse return null;
            selected = semver.selectBestVersion(only, versions) orelse {
                try stderr.print("error: no version of '{s}' satisfies '{s}'\n", .{ module, only });
                return null;
            };
        }
    } else {
        if (!update_lock) {
            if (try findLockedVersionForSpecs(arena, io, cwd_dir, module, state.specs.items)) |lv| selected = lv;
        }
        if (selected.len == 0) {
            const versions = (try fetchVersionsCached(arena, io, stderr, res, module)) orelse return null;
            var best: ?[]const u8 = null;
            var best_ver: ?semver.Version = null;
            for (versions) |v| {
                const ver = semver.parseVersion(v) orelse continue;
                var ok = true;
                for (state.specs.items) |sp| {
                    if (!semver.matchesRange(sp, ver)) {
                        ok = false;
                        break;
                    }
                }
                if (!ok) continue;
                if (best_ver == null or semver.compare(ver, best_ver.?) == .lt) {
                    best = v;
                    best_ver = ver;
                }
            }
            if (best) |b| {
                selected = b;
            } else {
                try stderr.print("error: dependency conflict for '{s}': no version satisfies", .{module});
                for (state.specs.items) |sp| try stderr.print(" '{s}'", .{sp});
                try stderr.writeAll("\n");
                return null;
            }
        }
    }
    const prev = state.selected;
    state.selected = selected;
    try res.constraints.put(arena, module, state);
    return .{ .version = selected, .changed = prev.len > 0 and !std.mem.eql(u8, prev, selected) };
}

fn resolveTransitiveVersion(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    module: []const u8,
    version_spec: []const u8,
    update_lock: bool,
) !?[]const u8 {
    if (semver.isExact(version_spec)) return version_spec;
    if (!update_lock) {
        if (try readFile(io, cwd_dir, "klang.lock", arena)) |lock_text| {
            if (try lock_mod.parse(arena, lock_text)) |parsed| {
                for (parsed.requires) |lr| {
                    if (!std.mem.eql(u8, lr.module, module)) continue;
                    const ver = semver.parseVersion(lr.version) orelse continue;
                    if (semver.matchesRange(version_spec, ver)) return lr.version;
                }
            }
        }
    }
    return resolveVersionRange(arena, io, stderr, module, version_spec);
}

fn resolveManifestRanges(
    arena: std.mem.Allocator,
    io: Io,
    stderr: *Io.Writer,
    manifest: mod.Manifest,
) !?mod.Manifest {
    var requires: std.ArrayList(mod.Require) = .empty;
    var changed = false;
    for (manifest.requires) |req| {
        const resolved = (try resolveVersionRange(arena, io, stderr, req.module, req.version)) orelse return null;
        if (!std.mem.eql(u8, resolved, req.version)) changed = true;
        try requires.append(arena, .{
            .module = req.module,
            .version = resolved,
            .alias = req.alias,
            .git_url = req.git_url,
            .git_ref = req.git_ref,
            .line = req.line,
        });
    }
    if (!changed) return manifest;
    return .{
        .module_path = manifest.module_path,
        .version = manifest.version,
        .requires = try requires.toOwnedSlice(arena),
    };
}

fn prepareDependencies(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    manifest: mod.Manifest,
    klang_path: []const u8,
    update_lock: bool,
    dry_run: bool,
) !?ExternalDeps {
    var res = ResolutionState{};
    var attempts: usize = 0;
    while (attempts < 16) : (attempts += 1) {
        const result = prepareDependenciesInner(arena, io, cwd_dir, stderr, manifest, klang_path, update_lock, dry_run, &res) catch |err| switch (err) {
            error.RestartResolution => continue,
            else => return err,
        };
        return result;
    }
    try stderr.writeAll("error: dependency resolution did not converge\n");
    return null;
}

fn prepareDependenciesInner(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    manifest: mod.Manifest,
    klang_path: []const u8,
    update_lock: bool,
    dry_run: bool,
    res: *ResolutionState,
) !?ExternalDeps {
    var modules_list: std.ArrayList(packages.ModuleSpec) = .empty;
    try modules_list.append(arena, .{
        .path = manifest.module_path,
        .version = manifest.version,
        .requires = manifest.requires,
    });
    var module_map: std.StringHashMapUnmanaged(u32) = .empty;
    try module_map.put(arena, try std.fmt.allocPrint(arena, "{s}@{s}", .{ manifest.module_path, manifest.version }), 0);
    var external_files: std.ArrayList(SourceFile) = .empty;
    var lock_requires: std.ArrayList(lock_mod.LockRequire) = .empty;
    if (!dry_run and !try prefetchMissingRequires(arena, io, cwd_dir, stderr, klang_path, manifest.requires)) return null;
    var queue: std.ArrayList(LoadedRequire) = .empty;
    for (manifest.requires) |req| {
        try queue.append(arena, .{ .module = req.module, .version = req.version, .git_url = req.git_url, .git_ref = req.git_ref });
    }
    var qi: usize = 0;
    while (qi < queue.items.len) : (qi += 1) {
        var item = queue.items[qi];
        if (!semver.isExact(item.version)) {
            item.version = (try resolveTransitiveVersion(arena, io, cwd_dir, stderr, item.module, item.version, update_lock)) orelse return null;
        }
        const mod_key = try std.fmt.allocPrint(arena, "{s}@{s}", .{ item.module, item.version });
        if (module_map.contains(mod_key)) continue;
        if (!try ensurePackageAvailable(arena, io, cwd_dir, stderr, klang_path, item, dry_run)) return null;
        const version_dir = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", item.module, item.version });
        var dir = cwd_dir.openDir(io, version_dir, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => {
                try stderr.print("error: missing package '{s}@{s}' in klang_path\n", .{ item.module, item.version });
                return null;
            },
            else => {
                try stderr.print("error: cannot open package '{s}@{s}': {s}\n", .{ item.module, item.version, @errorName(err) });
                return null;
            },
        };
        defer dir.close(io);

        const dep_manifest_source = dir.readFileAlloc(io, "klang.mod", arena, .limited(max_file_bytes)) catch {
            try stderr.print("error: missing klang.mod in package '{s}@{s}'\n", .{ item.module, item.version });
            return null;
        };
        var mp = mod.Parser{ .allocator = arena };
        const dep_manifest = mp.parse(dep_manifest_source) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid => {
                const d = mp.diagnostic.?;
                try stderr.print("package '{s}@{s}' klang.mod:{d}:{d}: error: {s}\n", .{ item.module, item.version, d.line, d.col, d.message });
                return null;
            },
        };
        if (!std.mem.eql(u8, dep_manifest.module_path, item.module) or !std.mem.eql(u8, dep_manifest.version, item.version)) {
            try stderr.print("error: package manifest mismatch for '{s}@{s}'\n", .{ item.module, item.version });
            return null;
        }
        var dep_resolved_requires: std.ArrayList(mod.Require) = .empty;
        for (dep_manifest.requires) |req| {
            var resolved_req = req;
            const outcome = (try resolveTransitiveConstraint(arena, io, cwd_dir, stderr, res, resolved_req.module, resolved_req.version, update_lock)) orelse return null;
            if (outcome.changed) return error.RestartResolution;
            resolved_req.version = outcome.version;
            try dep_resolved_requires.append(arena, resolved_req);
        }
        const resolved_dep_requires = try dep_resolved_requires.toOwnedSlice(arena);
        const mod_id: u32 = @intCast(modules_list.items.len);
        try module_map.put(arena, mod_key, mod_id);
        try modules_list.append(arena, .{
            .path = dep_manifest.module_path,
            .version = dep_manifest.version,
            .requires = resolved_dep_requires,
        });
        for (resolved_dep_requires) |req| {
            try queue.append(arena, .{ .module = req.module, .version = req.version, .git_url = req.git_url, .git_ref = req.git_ref });
        }

        var hash_entries: std.ArrayList(lock_mod.FileEntry) = .empty;
        try hash_entries.append(arena, .{ .rel_path = "klang.mod", .content = dep_manifest_source });

        var walker = try dir.walk(arena);
        defer walker.deinit();
        while (true) {
            const maybe_entry = walker.next(io) catch |err| {
                try stderr.print("error: cannot walk package '{s}@{s}': {s}\n", .{ item.module, item.version, @errorName(err) });
                return null;
            };
            const entry = maybe_entry orelse break;
            if (entry.kind != .file) continue;
            if (isBuildOutputDir(entry.path)) continue;
            const rel = try normalizeSlashes(arena, entry.path);
            if (std.mem.eql(u8, rel, "klang.mod")) continue;
            const source = dir.readFileAlloc(io, entry.path, arena, .limited(max_file_bytes)) catch |err| {
                try stderr.print("error: cannot read package '{s}@{s}' file '{s}': {s}\n", .{ item.module, item.version, rel, @errorName(err) });
                return null;
            };
            const is_klang_source = std.mem.endsWith(u8, rel, ".klang") and !std.mem.endsWith(u8, rel, "_test.klang") and !pathStartsWithDir(rel, "test");
            if (is_klang_source) {
                const display = try std.fmt.allocPrint(arena, "ext/{s}/{s}/{s}", .{ item.module, item.version, rel });
                try external_files.append(arena, .{
                    .name = display,
                    .source = source,
                    .module_id = mod_id,
                    .rel_path = rel,
                });
            }
            try hash_entries.append(arena, .{ .rel_path = rel, .content = source });
        }
        sortFileEntries(hash_entries.items);
        const hash = try lock_mod.hashFiles(arena, hash_entries.items);
        try lock_requires.append(arena, .{ .module = item.module, .version = item.version, .hash = hash });
    }

    sortLockRequires(lock_requires.items);
    const computed_lock: lock_mod.Lock = .{
        .module_path = manifest.module_path,
        .module_version = manifest.version,
        .requires = try lock_requires.toOwnedSlice(arena),
    };
    const rendered_lock = try lock_mod.render(arena, computed_lock);
    const existing_lock = try readFile(io, cwd_dir, "klang.lock", arena);
    if (!dry_run and (update_lock or existing_lock == null)) {
        cwd_dir.writeFile(io, .{ .sub_path = "klang.lock", .data = rendered_lock }) catch |err| {
            try stderr.print("error: cannot write 'klang.lock': {s}\n", .{@errorName(err)});
            return null;
        };
    } else if (existing_lock) |text| {
        const parsed_lock = (try lock_mod.parse(arena, text)) orelse {
            try stderr.writeAll("error: invalid klang.lock\n");
            return null;
        };
        if (!std.mem.eql(u8, parsed_lock.module_path, manifest.module_path) or
            !std.mem.eql(u8, parsed_lock.module_version, manifest.version))
        {
            try stderr.writeAll("error: klang.lock does not match klang.mod; run 'klang get'\n");
            return null;
        }
        if (parsed_lock.requires.len != computed_lock.requires.len) {
            try stderr.writeAll("error: klang.lock is out of date; run 'klang get'\n");
            return null;
        }
        for (computed_lock.requires, 0..) |req, idx| {
            const lr = parsed_lock.requires[idx];
            if (!std.mem.eql(u8, lr.module, req.module) or !std.mem.eql(u8, lr.version, req.version)) {
                try stderr.writeAll("error: klang.lock is out of date; run 'klang get'\n");
                return null;
            }
            if (!std.mem.eql(u8, lr.hash, req.hash)) {
                try stderr.print("error: hash mismatch for package '{s}@{s}' in klang.lock; run 'klang get' to refresh klang.lock and the cache (legacy 'src/' cache layout must be refetched)\n", .{ req.module, req.version });
                return null;
            }
        }
    }
    return .{
        .modules = try modules_list.toOwnedSlice(arena),
        .files = try external_files.toOwnedSlice(arena),
        .lock = computed_lock,
    };
}

fn loadModuleSources(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    require_main: bool,
) !?[]SourceFile {
    const paths = (try collectRootModuleFiles(arena, io, cwd_dir, stderr)) orelse return null;
    var has_main = false;
    for (paths.items) |path| {
        if (std.mem.eql(u8, path, "main.klang")) has_main = true;
    }
    if (require_main and !has_main) {
        try stderr.writeAll("error: main.klang not found in current directory\n");
        return null;
    }
    return loadSourceFiles(arena, io, cwd_dir, stderr, paths.items);
}

fn appendExternalFiles(
    arena: std.mem.Allocator,
    root_files: []const SourceFile,
    ext_files: []const SourceFile,
) ![]SourceFile {
    var list: std.ArrayList(SourceFile) = .empty;
    try list.appendSlice(arena, root_files);
    try list.appendSlice(arena, ext_files);
    return list.toOwnedSlice(arena);
}

const BuildSourceSet = struct {
    files: []SourceFile,
    is_library: bool,
};

fn loadBuildSources(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer) !?BuildSourceSet {
    const paths = (try collectRootModuleFiles(arena, io, cwd_dir, stderr)) orelse return null;
    var has_main = false;
    var has_lib = false;
    for (paths.items) |path| {
        if (std.mem.eql(u8, path, "main.klang")) has_main = true;
        if (std.mem.eql(u8, path, "lib.klang")) has_lib = true;
    }
    if (!has_main and !has_lib) {
        try stderr.writeAll("error: main.klang not found in current directory\n");
        return null;
    }
    const files = (try loadSourceFiles(arena, io, cwd_dir, stderr, paths.items)) orelse return null;
    return .{ .files = files, .is_library = !has_main and has_lib };
}

const BuildExe = struct {
    name: []const u8,
    root_source_file: []const u8,
    target: []const u8,
};

const BuildScriptConfig = struct {
    installed_exes: []const BuildExe = &.{},
    link_libs: []const []const u8 = &.{},
};

fn validArtifactName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '-';
        if (!ok) return false;
    }
    return true;
}

fn hostTargetTriple(arena: std.mem.Allocator) ![]const u8 {
    const arch = switch (builtin.cpu.arch) {
        .x86_64 => "x86_64",
        .x86 => "x86",
        .aarch64 => "aarch64",
        .arm => "arm",
        .riscv64 => "riscv64",
        .wasm32 => "wasm32",
        else => @tagName(builtin.cpu.arch),
    };
    const os_name = switch (builtin.os.tag) {
        .windows => "windows",
        .linux => "linux",
        .macos => "macos",
        .freestanding => "freestanding",
        else => @tagName(builtin.os.tag),
    };
    return std.fmt.allocPrint(arena, "{s}-{s}", .{ arch, os_name });
}

fn loadBuildScriptConfig(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer, target_override: ?[]const u8) !BuildScriptConfig {
    const source = (try readFile(io, cwd_dir, "build.klang", arena)) orelse return .{};
    const script_files = try arena.alloc(SourceFile, 1);
    script_files[0] = .{ .name = "build.klang", .source = source };
    const script_modules = [_]packages.ModuleSpec{.{ .path = "build" }};
    const artifacts = compileAndLink(arena, io, cwd_dir, stderr, script_files, &script_modules, "build_script", .{ .build_script = true }) catch |err| switch (err) {
        error.Reported => return error.Reported,
        else => return err,
    };
    const target_triple = target_override orelse try hostTargetTriple(arena);
    const result = std.process.run(arena, io, .{
        .argv = &.{ artifacts.exe_abs, target_triple },
        .cwd = .{ .dir = cwd_dir },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    }) catch |err| {
        try stderr.print("error: failed to run build.klang: {s}\n", .{@errorName(err)});
        return error.Reported;
    };
    if (!result.term.success()) {
        if (result.stderr.len > 0) try stderr.writeAll(result.stderr);
        const code: u8 = switch (result.term) {
            .exited => |c| @intCast(@min(c, 255)),
            else => 1,
        };
        try stderr.print("error: build.klang failed with exit code {d}\n", .{code});
        return error.Reported;
    }
    var added: std.ArrayList(BuildExe) = .empty;
    var install_names: std.ArrayList([]const u8) = .empty;
    var link_libs: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, result.stdout, '\n');
    var line_no: usize = 0;
    while (lines.next()) |raw| {
        line_no += 1;
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!std.mem.startsWith(u8, line, "@klang-build ")) continue;
        var toks = std.mem.tokenizeAny(u8, line, " \t");
        _ = toks.next();
        const cmd = toks.next() orelse continue;
        if (std.mem.eql(u8, cmd, "exe")) {
            const name = toks.next() orelse {
                try stderr.print("error: build.klang line {d}: malformed embedded build directive\n", .{line_no});
                return error.Reported;
            };
            const root = toks.next() orelse {
                try stderr.print("error: build.klang line {d}: malformed embedded build directive\n", .{line_no});
                return error.Reported;
            };
            const triple = toks.next() orelse {
                try stderr.print("error: build.klang line {d}: malformed embedded build directive\n", .{line_no});
                return error.Reported;
            };
            if (toks.next() != null) {
                try stderr.print("error: build.klang line {d}: malformed embedded build directive\n", .{line_no});
                return error.Reported;
            }
            if (!validArtifactName(name)) {
                try stderr.print("error: build.klang: invalid artifact name '{s}'\n", .{name});
                return error.Reported;
            }
            for (added.items) |prev| {
                if (std.mem.eql(u8, prev.name, name)) {
                    try stderr.print("error: build.klang: duplicate artifact name '{s}'\n", .{name});
                    return error.Reported;
                }
            }
            try added.append(arena, .{ .name = name, .root_source_file = root, .target = triple });
        } else if (std.mem.eql(u8, cmd, "install")) {
            const name = toks.next() orelse {
                try stderr.print("error: build.klang line {d}: malformed embedded build directive\n", .{line_no});
                return error.Reported;
            };
            try install_names.append(arena, name);
        } else if (std.mem.eql(u8, cmd, "link-lib")) {
            const path = toks.next() orelse {
                try stderr.print("error: build.klang line {d}: malformed embedded build directive\n", .{line_no});
                return error.Reported;
            };
            if (toks.next() != null) {
                try stderr.print("error: build.klang line {d}: 'linkLib' path must not contain spaces\n", .{line_no});
                return error.Reported;
            }
            try link_libs.append(arena, path);
        } else {
            try stderr.print("error: build.klang line {d}: unknown build directive '{s}'\n", .{ line_no, cmd });
            return error.Reported;
        }
    }
    var installed: std.ArrayList(BuildExe) = .empty;
    for (install_names.items) |iname| {
        var found: ?BuildExe = null;
        for (added.items) |ex| {
            if (std.mem.eql(u8, ex.name, iname)) {
                found = ex;
                break;
            }
        }
        const ex = found orelse {
            try stderr.print("error: build.klang: installArtifact called for unknown artifact '{s}'\n", .{iname});
            return error.Reported;
        };
        var exists = false;
        for (installed.items) |prev| {
            if (std.mem.eql(u8, prev.name, iname)) {
                exists = true;
                break;
            }
        }
        if (!exists) try installed.append(arena, ex);
    }
    if (added.items.len > 0 and installed.items.len == 0) {
        try stderr.print("error: build.klang registered executables but did not call b.installArtifact\n", .{});
        return error.Reported;
    }
    return .{
        .installed_exes = try installed.toOwnedSlice(arena),
        .link_libs = try link_libs.toOwnedSlice(arena),
    };
}

fn applyBuildScriptOptions(options: BuildOptions, cfg: BuildScriptConfig) BuildOptions {
    var out = options;
    if (cfg.link_libs.len > 0) out.link_libs = cfg.link_libs;
    return out;
}

fn filterRootSources(arena: std.mem.Allocator, files: []const SourceFile, skip: []const []const u8) ![]SourceFile {
    var list: std.ArrayList(SourceFile) = .empty;
    for (files) |f| {
        var skipped = false;
        for (skip) |s| {
            if (std.mem.eql(u8, f.name, s)) {
                skipped = true;
                break;
            }
        }
        if (!skipped) try list.append(arena, f);
    }
    return list.toOwnedSlice(arena);
}

fn validateInstalledExes(stderr: *Io.Writer, root_files: []const SourceFile, cfg: BuildScriptConfig) !void {
    for (cfg.installed_exes) |ex| {
        var found = false;
        for (root_files) |f| {
            if (std.mem.eql(u8, f.name, ex.root_source_file)) {
                found = true;
                break;
            }
        }
        if (!found) {
            try stderr.print("error: build.klang: executable '{s}' root source file '{s}' not found\n", .{ ex.name, ex.root_source_file });
            return error.Reported;
        }
    }
}

fn exeSkipList(arena: std.mem.Allocator, installed: []const BuildExe, selected: BuildExe) ![]const []const u8 {
    var skip: std.ArrayList([]const u8) = .empty;
    for (installed) |other| {
        if (!std.mem.eql(u8, other.root_source_file, selected.root_source_file)) {
            try skip.append(arena, other.root_source_file);
        }
    }
    if (!std.mem.eql(u8, selected.root_source_file, "main.klang")) {
        var has_main = false;
        for (skip.items) |s| {
            if (std.mem.eql(u8, s, "main.klang")) has_main = true;
        }
        if (!has_main) try skip.append(arena, "main.klang");
    }
    return try skip.toOwnedSlice(arena);
}

pub fn build(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8, options: BuildOptions) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const deps = (try prepareDependencies(arena, io, cwd_dir, stderr, manifest, klang_path, false, false)) orelse return 1;
    const sources = (try loadBuildSources(arena, io, cwd_dir, stderr)) orelse return 1;
    const script_cfg = loadBuildScriptConfig(arena, io, cwd_dir, stderr, options.target) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const effective_options = applyBuildScriptOptions(options, script_cfg);
    if (script_cfg.installed_exes.len > 0) {
        validateInstalledExes(stderr, sources.files, script_cfg) catch return 1;
        const host_triple = try hostTargetTriple(arena);
        for (script_cfg.installed_exes) |ex| {
            const skip = try exeSkipList(arena, script_cfg.installed_exes, ex);
            const exe_sources = try filterRootSources(arena, sources.files, skip);
            const files = try appendExternalFiles(arena, exe_sources, deps.files);
            var exe_options = effective_options;
            if (options.target == null and ex.target.len > 0 and !std.mem.eql(u8, ex.target, host_triple)) {
                exe_options.target = ex.target;
            }
            _ = compileAndLink(arena, io, cwd_dir, stderr, files, deps.modules, ex.name, exe_options) catch |err| switch (err) {
                error.Reported => return 1,
                else => return err,
            };
        }
        return 0;
    }
    const base_name = mod.artifactName(manifest.module_path);
    const files = try appendExternalFiles(arena, sources.files, deps.files);
    if (sources.is_library) {
        compileLibrary(arena, io, cwd_dir, stderr, files, deps.modules, base_name, effective_options) catch |err| switch (err) {
            error.Reported => return 1,
            else => return err,
        };
    } else {
        _ = compileAndLink(arena, io, cwd_dir, stderr, files, deps.modules, base_name, effective_options) catch |err| switch (err) {
            error.Reported => return 1,
            else => return err,
        };
    }
    return 0;
}

pub fn run(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8, options: BuildOptions) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const deps = (try prepareDependencies(arena, io, cwd_dir, stderr, manifest, klang_path, false, false)) orelse return 1;
    const root_files = (try loadModuleSources(arena, io, cwd_dir, stderr, true)) orelse return 1;
    const script_cfg = loadBuildScriptConfig(arena, io, cwd_dir, stderr, options.target) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const effective_options = applyBuildScriptOptions(options, script_cfg);
    if (script_cfg.installed_exes.len > 0) {
        validateInstalledExes(stderr, root_files, script_cfg) catch return 1;
        var selected = script_cfg.installed_exes[0];
        for (script_cfg.installed_exes) |ex| {
            if (std.mem.eql(u8, ex.root_source_file, "main.klang")) {
                selected = ex;
                break;
            }
        }
        const skip = try exeSkipList(arena, script_cfg.installed_exes, selected);
        const exe_sources = try filterRootSources(arena, root_files, skip);
        const files = try appendExternalFiles(arena, exe_sources, deps.files);
        var exe_options = effective_options;
        const host_triple = try hostTargetTriple(arena);
        if (options.target == null and selected.target.len > 0 and !std.mem.eql(u8, selected.target, host_triple)) {
            exe_options.target = selected.target;
        }
        const artifacts = compileAndLink(arena, io, cwd_dir, stderr, files, deps.modules, selected.name, exe_options) catch |err| switch (err) {
            error.Reported => return 1,
            else => return err,
        };
        const code = (try runExecutable(io, cwd_dir, artifacts.exe_abs)) orelse {
            try stderr.writeAll("error: failed to run built executable\n");
            return 1;
        };
        return code;
    }
    const base_name = mod.artifactName(manifest.module_path);
    const files = try appendExternalFiles(arena, root_files, deps.files);
    const artifacts = compileAndLink(arena, io, cwd_dir, stderr, files, deps.modules, base_name, effective_options) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const code = (try runExecutable(io, cwd_dir, artifacts.exe_abs)) orelse {
        try stderr.writeAll("error: failed to run built executable\n");
        return 1;
    };
    return code;
}

pub fn vet(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const deps = (try prepareDependencies(arena, io, cwd_dir, stderr, manifest, klang_path, false, true)) orelse return 1;
    const sources = (try loadBuildSources(arena, io, cwd_dir, stderr)) orelse return 1;
    const files = try appendExternalFiles(arena, sources.files, deps.files);
    const parsed = (try parseModule(arena, stderr, files, deps.modules)) orelse return 1;
    _ = (try compileParsed(arena, stderr, &parsed, !sources.is_library, false, builtin.os.tag == .windows, @bitSizeOf(usize), false, targetCoroAsm(null), targetRuntimeAsm(null), .{}, false)) orelse return 1;
    return 0;
}

fn printDependencyTree(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stdout: *Io.Writer,
    klang_path: []const u8,
    requires: []const mod.Require,
    depth: usize,
    seen: *std.StringHashMapUnmanaged(void),
) !void {
    for (requires) |req| {
        for (0..depth) |_| try stdout.writeAll("  ");
        if (req.alias) |a| {
            try stdout.print("require {s} {s} as {s}\n", .{ req.module, req.version, a });
        } else {
            try stdout.print("require {s} {s}\n", .{ req.module, req.version });
        }
        const key = try std.fmt.allocPrint(arena, "{s}@{s}", .{ req.module, req.version });
        if (seen.contains(key)) continue;
        try seen.put(arena, key, {});
        const manifest_path = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", req.module, req.version, "klang.mod" });
        const source = readFile(io, cwd_dir, manifest_path, arena) catch continue;
        const text = source orelse continue;
        var p = mod.Parser{ .allocator = arena };
        const dep_manifest = p.parse(text) catch continue;
        if (dep_manifest.requires.len > 0) {
            try printDependencyTree(arena, io, cwd_dir, stdout, klang_path, dep_manifest.requires, depth + 1, seen);
        }
    }
}

pub fn listDependencies(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8) !u8 {
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    try stdout.print("module {s} {s}\n", .{ manifest.module_path, manifest.version });
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    const root_key = try std.fmt.allocPrint(arena, "{s}@{s}", .{ manifest.module_path, manifest.version });
    try seen.put(arena, root_key, {});
    try printDependencyTree(arena, io, cwd_dir, stdout, klang_path, manifest.requires, 0, &seen);
    return 0;
}

pub fn modDownload(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8) !u8 {
    return get(arena, io, stdout, stderr, klang_path);
}

fn appendDocType(out: *std.ArrayList(u8), arena: std.mem.Allocator, te: ast.TypeExpr) !void {
    switch (te) {
        .named => |n| try out.appendSlice(arena, n.name),
        .type_kw => try out.appendSlice(arena, "type"),
        .union_enum => |u| {
            try out.appendSlice(arena, "union(enum) { ");
            for (u.variants, 0..) |v, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try out.appendSlice(arena, v.name);
                if (v.ty) |vt| {
                    try out.appendSlice(arena, ": ");
                    try appendDocType(out, arena, vt.*);
                }
            }
            try out.appendSlice(arena, " }");
        },
        .inline_enum => |e| {
            try out.appendSlice(arena, "enum { ");
            for (e.fields, 0..) |f, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try out.appendSlice(arena, f.name);
                if (f.value) |v| {
                    try out.appendSlice(arena, " = ");
                    try out.appendSlice(arena, v);
                }
            }
            try out.appendSlice(arena, " }");
        },
        .inline_union => |u| {
            try out.appendSlice(arena, if (u.is_tagged) "union(enum) { " else "union { ");
            for (u.fields, 0..) |f, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try out.appendSlice(arena, f.name);
                if (f.ty) |ft| {
                    try out.appendSlice(arena, ": ");
                    try appendDocType(out, arena, ft);
                }
            }
            try out.appendSlice(arena, " }");
        },
        .empty_struct => try out.appendSlice(arena, "struct {}"),
        .slice => |s| {
            try out.appendSlice(arena, "[]");
            if (s.is_const) try out.appendSlice(arena, "const ");
            try appendDocType(out, arena, s.elem.*);
        },
        .array => |a| {
            try out.appendSlice(arena, "[");
            try appendDocExpr(out, arena, a.len_expr.*);
            try out.appendSlice(arena, "]");
            try appendDocType(out, arena, a.elem.*);
        },
        .pointer => |p| {
            try out.appendSlice(arena, "*");
            if (p.is_const) try out.appendSlice(arena, "const ");
            try appendDocType(out, arena, p.elem.*);
        },
        .error_set => |es| {
            try out.appendSlice(arena, "error{");
            for (es.tags, 0..) |tag, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try out.appendSlice(arena, tag);
            }
            try out.appendSlice(arena, "}");
        },
        .error_union => |u| {
            try appendDocType(out, arena, u.lhs.*);
            try out.appendSlice(arena, " | ");
            try appendDocType(out, arena, u.rhs.*);
        },
        .generic => |g| {
            try out.appendSlice(arena, g.name);
            try out.appendSlice(arena, "(");
            for (g.args, 0..) |arg, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try appendDocType(out, arena, arg.*);
            }
            try out.appendSlice(arena, ")");
        },
        .fn_type => |ft| {
            try out.appendSlice(arena, "fn(");
            for (ft.params, 0..) |param, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try appendDocType(out, arena, param.*);
            }
            try out.appendSlice(arena, ") ");
            try appendDocType(out, arena, ft.ret.*);
        },
        .tuple => |tp| {
            try out.appendSlice(arena, "(");
            for (tp.elems, 0..) |elem, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try appendDocType(out, arena, elem.*);
            }
            try out.appendSlice(arena, ")");
        },
        .comptime_expr => |e| try appendDocExpr(out, arena, e.*),
    }
}

fn appendDocExpr(out: *std.ArrayList(u8), arena: std.mem.Allocator, e: ast.Expr) !void {
    switch (e.kind) {
        .int_lit => |s| try out.appendSlice(arena, s),
        .ident => |s| try out.appendSlice(arena, s),
        .bool_lit => |b| try out.appendSlice(arena, if (b) "true" else "false"),
        .string_lit => |s| try out.appendSlice(arena, s),
        .comptime_const => |c| try out.appendSlice(arena, c.text),
        .unary => |u| {
            const unary_text: []const u8 = switch (u.op) {
                .neg => "-",
                .not => "!",
                .bit_not => "~",
                .addr_of => "&",
                .deref => "*",
            };
            try out.appendSlice(arena, unary_text);
            try appendDocExpr(out, arena, u.operand.*);
        },
        .binary => |b| {
            try out.appendSlice(arena, "(");
            try appendDocExpr(out, arena, b.lhs.*);
            try out.appendSlice(arena, " ");
            const op_text = switch (b.op) {
                .add => "+",
                .sub => "-",
                .mul => "*",
                .div => "/",
                .mod => "%",
                .eq => "==",
                .ne => "!=",
                .lt => "<",
                .le => "<=",
                .gt => ">",
                .ge => ">=",
                .and_op => "&&",
                .or_op => "||",
                .bit_and => "&",
                .bit_or => "|",
                .bit_xor => "^",
                .shl => "<<",
                .shr => ">>",
            };
            try out.appendSlice(arena, op_text);
            try out.appendSlice(arena, " ");
            try appendDocExpr(out, arena, b.rhs.*);
            try out.appendSlice(arena, ")");
        },
        .call => |c| {
            try out.appendSlice(arena, c.callee);
            try out.appendSlice(arena, "(");
            for (c.args, 0..) |arg, i| {
                if (i > 0) try out.appendSlice(arena, ", ");
                try appendDocExpr(out, arena, arg.*);
            }
            try out.appendSlice(arena, ")");
        },
        else => try out.appendSlice(arena, "_"),
    }
}

fn docTypeString(arena: std.mem.Allocator, te: ast.TypeExpr) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try appendDocType(&out, arena, te);
    return out.toOwnedSlice(arena);
}

fn writeDocProgram(arena: std.mem.Allocator, stdout: *Io.Writer, program: ast.Program) !void {
    for (program.funcs) |f| {
        if (f.is_pub) try stdout.writeAll("pub ");
        if (f.is_comptime) try stdout.writeAll("comptime ");
        if (f.static_owner) |owner| {
            try stdout.print("fn {s}.{s}(", .{ owner, f.name });
        } else {
            try stdout.print("fn {s}(", .{f.name});
        }
        for (f.params, 0..) |p, i| {
            if (i > 0) try stdout.writeAll(", ");
            if (p.is_comptime) try stdout.writeAll("comptime ");
            try stdout.print("{s}: {s}", .{ p.name, try docTypeString(arena, p.ty) });
            if (p.constraint) |c| {
                try stdout.print(" where {s}: {s}", .{ p.name, c });
                if (p.constraint_args.len > 0) {
                    try stdout.writeAll("(");
                    for (p.constraint_args, 0..) |arg, ai| {
                        if (ai > 0) try stdout.writeAll(", ");
                        try stdout.writeAll(try docTypeString(arena, arg.*));
                    }
                    try stdout.writeAll(")");
                }
            }
        }
        try stdout.print(") {s}\n", .{try docTypeString(arena, f.return_type)});
    }
    for (program.structs) |s| {
        if (s.is_pub) try stdout.writeAll("pub ");
        try stdout.print("const {s} = struct {{\n", .{s.name});
        for (s.fields) |field| {
            if (field.is_pub) {
                try stdout.print("    pub {s}: {s}\n", .{ field.name, try docTypeString(arena, field.ty) });
            } else {
                try stdout.print("    {s}: {s}\n", .{ field.name, try docTypeString(arena, field.ty) });
            }
        }
        try stdout.writeAll("}\n");
    }
    for (program.enums) |e| {
        if (e.is_pub) try stdout.writeAll("pub ");
        try stdout.print("const {s} = enum", .{e.name});
        if (e.backing) |b| try stdout.print("({s})", .{b});
        try stdout.writeAll(" {\n");
        for (e.fields) |field| {
            if (field.value) |v| {
                try stdout.print("    {s} = {s}\n", .{ field.name, v });
            } else {
                try stdout.print("    {s}\n", .{field.name});
            }
        }
        try stdout.writeAll("}\n");
    }
    for (program.unions) |u| {
        if (u.is_pub) try stdout.writeAll("pub ");
        try stdout.print("const {s} = union", .{u.name});
        if (u.is_tagged) {
            try stdout.writeAll("(enum");
            if (u.backing) |b| try stdout.print("({s})", .{b});
            try stdout.writeAll(")");
        }
        try stdout.writeAll(" {\n");
        for (u.fields) |field| {
            if (field.is_pub) try stdout.writeAll("    pub ");
            if (field.ty) |ft| {
                try stdout.print("{s}: {s}\n", .{ field.name, try docTypeString(arena, ft) });
            } else {
                try stdout.print("{s}\n", .{field.name});
            }
        }
        try stdout.writeAll("}\n");
    }
    for (program.error_sets) |es| {
        if (es.is_pub) try stdout.writeAll("pub ");
        try stdout.print("const {s} = error{{", .{es.name});
        for (es.tags, 0..) |tag, i| {
            if (i > 0) try stdout.writeAll(", ");
            try stdout.writeAll(tag);
        }
        try stdout.writeAll("}\n");
    }
    for (program.interfaces) |iface| {
        if (iface.is_pub) try stdout.writeAll("pub ");
        try stdout.print("interface {s} {{\n", .{iface.name});
        for (iface.methods) |m| {
            try stdout.print("    fn {s}(", .{m.name});
            for (m.params, 0..) |p, i| {
                if (i > 0) try stdout.writeAll(", ");
                try stdout.print("{s}: {s}", .{ p.name, try docTypeString(arena, p.ty) });
            }
            try stdout.print(") {s}\n", .{try docTypeString(arena, m.return_type)});
        }
        try stdout.writeAll("}\n");
    }
}

fn parseDocSource(arena: std.mem.Allocator, display: []const u8, source: []const u8, stderr: *Io.Writer) !?ast.Program {
    var p = parser.Parser.init(arena, source);
    return p.parse() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Syntax => {
            const d = p.diagnostic.?;
            try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ display, d.line, d.col, d.message });
            return null;
        },
    };
}

pub fn doc(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8, pkg: ?[]const u8) !u8 {
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    if (pkg) |name| {
        var matched_req: ?mod.Require = null;
        for (manifest.requires) |req| {
            if (req.alias) |a| {
                if (std.mem.eql(u8, a, name)) {
                    matched_req = req;
                    break;
                }
            }
            if (std.mem.eql(u8, req.module, name)) {
                matched_req = req;
                break;
            }
        }
        if (matched_req) |req| {
            const version_dir = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", req.module, req.version });
            var dir = cwd_dir.openDir(io, version_dir, .{ .iterate = true }) catch {
                try stderr.print("error: missing package '{s}@{s}' in klang_path\n", .{ req.module, req.version });
                return 1;
            };
            defer dir.close(io);
            var files: std.ArrayList([]const u8) = .empty;
            var walker = dir.walk(arena) catch |err| {
                try stderr.print("error: cannot walk package '{s}@{s}': {s}\n", .{ req.module, req.version, @errorName(err) });
                return 1;
            };
            defer walker.deinit();
            while (true) {
                const maybe_entry = walker.next(io) catch |err| {
                    try stderr.print("error: cannot walk package '{s}@{s}': {s}\n", .{ req.module, req.version, @errorName(err) });
                    return 1;
                };
                const entry = maybe_entry orelse break;
                if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".klang")) continue;
                try files.append(arena, try arena.dupe(u8, entry.path));
            }
            sortStrings(files.items);
            try stdout.print("package {s}\n", .{name});
            for (files.items) |rel| {
                const source = dir.readFileAlloc(io, rel, arena, .limited(max_file_bytes)) catch |err| {
                    try stderr.print("error: cannot read package '{s}@{s}' file '{s}': {s}\n", .{ req.module, req.version, rel, @errorName(err) });
                    return 1;
                };
                try stdout.print("\nfile {s}\n", .{rel});
                const program = (try parseDocSource(arena, rel, source, stderr)) orelse return 1;
                try writeDocProgram(arena, stdout, program);
            }
            return 0;
        }
        const all_paths = (try collectRootModuleFiles(arena, io, cwd_dir, stderr)) orelse return 1;
        var matched_path: ?[]const u8 = null;
        for (all_paths.items) |path| {
            const key = if (std.mem.endsWith(u8, path, ".klang")) path[0 .. path.len - ".klang".len] else path;
            if (std.mem.eql(u8, path, name) or std.mem.eql(u8, key, name)) {
                matched_path = path;
                break;
            }
        }
        if (matched_path == null) {
            try stderr.print("error: package or file '{s}' not found\n", .{name});
            return 1;
        }
        const path = matched_path.?;
        const source = (try readFile(io, cwd_dir, path, arena)) orelse {
            try stderr.print("error: cannot read '{s}': file not found\n", .{path});
            return 1;
        };
        try stdout.print("file {s}\n", .{path});
        const program = (try parseDocSource(arena, path, source, stderr)) orelse return 1;
        try writeDocProgram(arena, stdout, program);
        return 0;
    }
    const paths = (try collectRootModuleFiles(arena, io, cwd_dir, stderr)) orelse return 1;
    try stdout.print("package {s}\n", .{mod.artifactName(manifest.module_path)});
    for (paths.items) |path| {
        const source = (try readFile(io, cwd_dir, path, arena)) orelse {
            try stderr.print("error: cannot read '{s}': file not found\n", .{path});
            return 1;
        };
        try stdout.print("\nfile {s}\n", .{path});
        const program = (try parseDocSource(arena, path, source, stderr)) orelse return 1;
        try writeDocProgram(arena, stdout, program);
    }
    return 0;
}

fn collectTidySourceFiles(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer) !?std.ArrayList([]const u8) {
    var list: std.ArrayList([]const u8) = .empty;
    var dir = cwd_dir.openDir(io, ".", .{ .iterate = true }) catch |err| {
        try stderr.print("error: cannot open current directory: {s}\n", .{@errorName(err)});
        return null;
    };
    defer dir.close(io);
    var walker = dir.walk(arena) catch |err| {
        try stderr.print("error: cannot walk project directory: {s}\n", .{@errorName(err)});
        return null;
    };
    defer walker.deinit();
    while (true) {
        const maybe_entry = walker.next(io) catch |err| {
            try stderr.print("error: cannot walk project directory: {s}\n", .{@errorName(err)});
            return null;
        };
        const entry = maybe_entry orelse break;
        if (entry.kind != .file) continue;
        if (isBuildOutputDir(entry.path)) continue;
        if (!std.mem.endsWith(u8, entry.path, ".klang")) continue;
        try list.append(arena, try normalizeSlashes(arena, entry.path));
    }
    sortStrings(list.items);
    return list;
}

fn importUsesRequire(imp: ast.ImportDecl, req: mod.Require) bool {
    if (imp.is_self) return false;
    if (req.alias) |a| return std.mem.eql(u8, imp.module, a);
    return std.mem.eql(u8, imp.module, req.module);
}

pub fn modTidy(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const paths = (try collectTidySourceFiles(arena, io, cwd_dir, stderr)) orelse return 1;
    const used_reqs = try arena.alloc(bool, manifest.requires.len);
    @memset(used_reqs, false);
    for (paths.items) |path| {
        const source = (try readFile(io, cwd_dir, path, arena)) orelse {
            try stderr.print("error: cannot read '{s}': file not found\n", .{path});
            return 1;
        };
        var p = parser.Parser.init(arena, source);
        const program = p.parse() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Syntax => {
                const d = p.diagnostic.?;
                try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ path, d.line, d.col, d.message });
                return 1;
            },
        };
        for (program.imports) |imp| {
            for (manifest.requires, 0..) |req, ri| {
                if (importUsesRequire(imp, req)) used_reqs[ri] = true;
            }
        }
    }
    var kept_requires: std.ArrayList(mod.Require) = .empty;
    for (manifest.requires, 0..) |req, ri| {
        if (used_reqs[ri]) try kept_requires.append(arena, req);
    }
    const new_manifest = mod.Manifest{
        .module_path = manifest.module_path,
        .version = manifest.version,
        .requires = kept_requires.items,
    };
    const resolved_manifest = (try resolveManifestRanges(arena, io, stderr, new_manifest)) orelse return 1;
    const rendered = try mod.render(arena, resolved_manifest);
    const old_source = (try readFile(io, cwd_dir, "klang.mod", arena)) orelse "";
    if (!std.mem.eql(u8, old_source, rendered)) {
        cwd_dir.writeFile(io, .{ .sub_path = "klang.mod", .data = rendered }) catch |err| {
            try stderr.print("error: cannot write 'klang.mod': {s}\n", .{@errorName(err)});
            return 1;
        };
    }
    const deps = (try prepareDependencies(arena, io, cwd_dir, stderr, resolved_manifest, klang_path, true, false)) orelse return 1;
    _ = deps;
    return 0;
}

pub fn get(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const resolved_manifest = (try resolveManifestRanges(arena, io, stderr, manifest)) orelse return 1;
    const rendered = try mod.render(arena, resolved_manifest);
    const old_source = (try readFile(io, cwd_dir, "klang.mod", arena)) orelse "";
    if (!std.mem.eql(u8, old_source, rendered)) {
        cwd_dir.writeFile(io, .{ .sub_path = "klang.mod", .data = rendered }) catch |err| {
            try stderr.print("error: cannot write 'klang.mod': {s}\n", .{@errorName(err)});
            return 1;
        };
    }
    _ = (try prepareDependencies(arena, io, cwd_dir, stderr, resolved_manifest, klang_path, true, false)) orelse return 1;
    return 0;
}

pub fn getPackage(
    arena: std.mem.Allocator,
    io: Io,
    stdout: *Io.Writer,
    stderr: *Io.Writer,
    klang_path: []const u8,
    spec: []const u8,
    alias: ?[]const u8,
) !u8 {
    _ = stdout;
    const at = std.mem.lastIndexOfScalar(u8, spec, '@') orelse {
        try stderr.print("error: invalid package spec '{s}' (expected <module>@<version>)\n", .{spec});
        return 2;
    };
    const module = spec[0..at];
    const requested_version = spec[at + 1 ..];
    if (module.len == 0 or requested_version.len == 0) {
        try stderr.print("error: invalid package spec '{s}' (expected <module>@<version>)\n", .{spec});
        return 2;
    }
    if (stdlib.isLockedModulePath(module)) {
        try stderr.print("error: module '{s}' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH\n", .{module});
        return 1;
    }
    const pkg_version = (try resolveVersionRange(arena, io, stderr, module, requested_version)) orelse return 1;
    const cwd_dir = Io.Dir.cwd();
    const version_dir = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", module, pkg_version });
    const pkg_exists = blk: {
        var d = cwd_dir.openDir(io, version_dir, .{ .iterate = true }) catch break :blk false;
        d.close(io);
        break :blk true;
    };
    if (!pkg_exists) {
        if (registry_url) |base| {
            if (registry_pubkey == null or registry_pubkey.?.len == 0) {
                try stderr.writeAll("error: KLANG_REGISTRY_PUBKEY must be set to verify registry downloads\n");
                return 1;
            }
            if (!try registry.fetchPackageToCache(arena, io, cwd_dir, stderr, klang_path, module, pkg_version, base, registry_pubkey)) return 1;
        } else {
            try stderr.print("error: missing package '{s}@{s}' in klang_path\n", .{ module, pkg_version });
            return 1;
        }
    }
    const pkg_manifest_source = cwd_dir.readFileAlloc(io, try std.fs.path.join(arena, &.{ version_dir, "klang.mod" }), arena, .limited(max_file_bytes)) catch {
        try stderr.print("error: missing klang.mod in package '{s}@{s}'\n", .{ module, pkg_version });
        return 1;
    };
    var pkg_mp = mod.Parser{ .allocator = arena };
    const pkg_manifest = pkg_mp.parse(pkg_manifest_source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => {
            const d = pkg_mp.diagnostic.?;
            try stderr.print("package '{s}@{s}' klang.mod:{d}:{d}: error: {s}\n", .{ module, pkg_version, d.line, d.col, d.message });
            return 1;
        },
    };
    if (!std.mem.eql(u8, pkg_manifest.module_path, module) or !std.mem.eql(u8, pkg_manifest.version, pkg_version)) {
        try stderr.print("error: package manifest mismatch for '{s}@{s}'\n", .{ module, pkg_version });
        return 1;
    }
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    if (alias) |a| {
        if (std.mem.eql(u8, a, mod.artifactName(module))) {
            try stderr.print("error: alias '{s}' must differ from module path last segment\n", .{a});
            return 1;
        }
        if (std.mem.eql(u8, a, "self")) {
            try stderr.writeAll("error: module alias cannot be 'self'\n");
            return 1;
        }
        if (mod.isKlangKeyword(a)) {
            try stderr.writeAll("error: module alias cannot be a keyword\n");
            return 1;
        }
    }
    var requires: std.ArrayList(mod.Require) = .empty;
    try requires.appendSlice(arena, manifest.requires);
    var found_same = false;
    for (manifest.requires) |req| {
        if (std.mem.eql(u8, req.module, module) and std.mem.eql(u8, req.version, pkg_version)) {
            found_same = true;
            const existing_alias: ?[]const u8 = req.alias;
            if (alias) |a| {
                if (existing_alias == null or !std.mem.eql(u8, existing_alias.?, a)) {
                    try stderr.print("error: module '{s}@{s}' is already required with a different alias\n", .{ module, pkg_version });
                    return 1;
                }
            } else if (existing_alias != null) {
                try stderr.print("error: module '{s}@{s}' is already required with alias '{s}'\n", .{ module, pkg_version, existing_alias.? });
                return 1;
            }
            break;
        }
    }
    if (!found_same) {
        var module_seen = false;
        for (manifest.requires) |req| {
            if (std.mem.eql(u8, req.module, module)) module_seen = true;
        }
        if (alias) |a| {
            if (!module_seen) {
                try stderr.print("error: first require for module '{s}' must not use 'as alias'; add the first version without 'as', then add additional versions with 'as <alias>'\n", .{module});
                return 1;
            }
            for (manifest.requires) |req| {
                if (req.alias) |existing| {
                    if (std.mem.eql(u8, existing, a)) {
                        try stderr.print("error: duplicate alias name '{s}'\n", .{a});
                        return 1;
                    }
                }
            }
            try requires.append(arena, .{ .module = module, .version = pkg_version, .alias = a });
        } else {
            if (module_seen) {
                try stderr.print("error: second require for module '{s}' must use 'as alias'\n", .{module});
                return 1;
            }
            try requires.append(arena, .{ .module = module, .version = pkg_version, .alias = null });
        }
    }
    const new_manifest = mod.Manifest{
        .module_path = manifest.module_path,
        .version = manifest.version,
        .requires = requires.items,
    };
    const rendered = try mod.render(arena, new_manifest);
    var check_mp = mod.Parser{ .allocator = arena };
    const reparsed = check_mp.parse(rendered) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => {
            const d = check_mp.diagnostic.?;
            try stderr.print("error: invalid klang.mod after get: {s}\n", .{d.message});
            return 1;
        },
    };
    const old_source = (try readFile(io, cwd_dir, "klang.mod", arena)) orelse "";
    if (!std.mem.eql(u8, old_source, rendered)) {
        cwd_dir.writeFile(io, .{ .sub_path = "klang.mod", .data = rendered }) catch |err| {
            try stderr.print("error: cannot write 'klang.mod': {s}\n", .{@errorName(err)});
            return 1;
        };
    }
    _ = (try prepareDependencies(arena, io, cwd_dir, stderr, reparsed, klang_path, true, false)) orelse return 1;
    return 0;
}

fn pathStartsWithDir(path: []const u8, dir_name: []const u8) bool {
    if (!std.mem.startsWith(u8, path, dir_name)) return false;
    if (path.len <= dir_name.len) return false;
    return path[dir_name.len] == std.fs.path.sep;
}

fn isBuildOutputDir(path: []const u8) bool {
    return pathStartsWithDir(path, ".klang") or
        pathStartsWithDir(path, "zig-out") or
        pathStartsWithDir(path, ".zig-cache");
}

fn sortStrings(items: [][]const u8) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key = items[i];
        var j = i;
        while (j > 0 and std.mem.order(u8, items[j - 1], key) == .gt) : (j -= 1) {
            items[j] = items[j - 1];
        }
        items[j] = key;
    }
}

fn normalizeSlashes(arena: std.mem.Allocator, path: []const u8) ![]u8 {
    const out = try arena.dupe(u8, path);
    for (out) |*c| {
        if (c.* == std.fs.path.sep) c.* = '/';
    }
    return out;
}

fn sourceHasMain(arena: std.mem.Allocator, source: []const u8) bool {
    var p = parser.Parser.init(arena, source);
    const program = p.parse() catch return false;
    for (program.funcs) |f| {
        if (std.mem.eql(u8, f.name, "main")) return true;
    }
    return false;
}

const DiscoveredTest = struct {
    name: []const u8,
    file: []const u8,
    loc: ast.Loc,
};

fn testMatchesOptions(name: []const u8, opts: TestOptions) bool {
    if (opts.run_name) |rn| return std.mem.eql(u8, name, rn);
    if (opts.filter) |f| return std.mem.indexOf(u8, name, f) != null;
    return true;
}

pub fn runTests(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer, klang_path: []const u8, options: BuildOptions) !u8 {
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const deps = (try prepareDependencies(arena, io, cwd_dir, stderr, manifest, klang_path, false, false)) orelse return 1;

    var walk_dir = cwd_dir.openDir(io, ".", .{ .iterate = true }) catch |err| {
        try stderr.print("error: cannot open current directory: {s}\n", .{@errorName(err)});
        return 1;
    };
    defer walk_dir.close(io);

    var project_files: std.ArrayList([]const u8) = .empty;
    var walker = walk_dir.walk(arena) catch |err| {
        try stderr.print("error: cannot walk project directory: {s}\n", .{@errorName(err)});
        return 1;
    };
    defer walker.deinit();
    while (true) {
        const maybe_entry = walker.next(io) catch |err| {
            try stderr.print("error: cannot walk project directory: {s}\n", .{@errorName(err)});
            return 1;
        };
        const entry = maybe_entry orelse break;
        if (entry.kind != .file) continue;
        const path = entry.path;
        if (isBuildOutputDir(path)) continue;
        if (!std.mem.endsWith(u8, path, ".klang")) continue;
        const rel = try normalizeSlashes(arena, path);
        if (std.mem.eql(u8, rel, "build.klang")) continue;
        try project_files.append(arena, rel);
    }
    sortStrings(project_files.items);

    var discovered: std.ArrayList(DiscoveredTest) = .empty;
    for (project_files.items) |rel| {
        const source = (try readFile(io, cwd_dir, rel, arena)) orelse {
            try stderr.print("error: cannot read '{s}': file not found\n", .{rel});
            return 1;
        };
        var p = parser.Parser.init(arena, source);
        const program = p.parse() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Syntax => {
                const d = p.diagnostic.?;
                try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ rel, d.line, d.col, d.message });
                return 1;
            },
        };
        for (program.tests) |td| {
            for (discovered.items) |prev| {
                if (std.mem.eql(u8, prev.name, td.name)) {
                    try stderr.print("{s}:{d}:{d}: error: duplicate test name '{s}'\n", .{ rel, td.loc.line, td.loc.col, td.name });
                    return 1;
                }
            }
            try discovered.append(arena, .{ .name = td.name, .file = rel, .loc = td.loc });
        }
    }

    var selected: std.ArrayList(DiscoveredTest) = .empty;
    for (discovered.items) |dt| {
        if (testMatchesOptions(dt.name, options.test_opts)) try selected.append(arena, dt);
    }
    if (options.test_opts.list) {
        for (selected.items) |dt| try stdout.print("test \"{s}\"\n", .{dt.name});
        return 0;
    }
    if (options.test_opts.run_name != null and selected.items.len == 0) {
        try stderr.print("error: test '{s}' not found\n", .{options.test_opts.run_name.?});
        return 1;
    }
    if (selected.items.len == 0) {
        try stdout.writeAll("no tests found\n");
        return 0;
    }

    const root_files = (try loadSourceFiles(arena, io, cwd_dir, stderr, project_files.items)) orelse return 1;
    const files = try appendExternalFiles(arena, root_files, deps.files);
    var test_options = options;
    test_options.test_opts = .{
        .enabled = true,
        .list = options.test_opts.list,
        .filter = options.test_opts.filter,
        .run_name = options.test_opts.run_name,
        .verbose = options.test_opts.verbose,
    };
    const artifacts = compileAndLink(arena, io, cwd_dir, stderr, files, deps.modules, "test_runner", test_options) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const maybe_code = try runExecutable(io, cwd_dir, artifacts.exe_abs);
    return if (maybe_code) |code| (if (code == 0) @as(u8, 0) else @as(u8, 1)) else 1;
}

fn collectKlangFiles(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    path: []const u8,
    files: *std.ArrayList([]const u8),
) !void {
    var dir = cwd_dir.openDir(io, path, .{ .iterate = true }) catch {
        try files.append(arena, try arena.dupe(u8, path));
        return;
    };
    defer dir.close(io);

    const start = files.items.len;
    var walker = try dir.walk(arena);
    defer walker.deinit();
    while (true) {
        const maybe_entry = try walker.next(io);
        const entry = maybe_entry orelse break;
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.path, ".klang")) continue;
        const full = try std.fs.path.join(arena, &.{ path, entry.path });
        try files.append(arena, full);
    }
    sortStrings(files.items[start..]);
}

pub fn fmt(
    arena: std.mem.Allocator,
    io: Io,
    stdout: *Io.Writer,
    stderr: *Io.Writer,
    mode: FmtMode,
    paths: []const []const u8,
) !u8 {
    const cwd_dir = Io.Dir.cwd();
    var files: std.ArrayList([]const u8) = .empty;
    for (paths) |path| {
        try collectKlangFiles(arena, io, cwd_dir, path, &files);
    }

    var failed = false;
    var changed = false;
    for (files.items) |file| {
        const source = (try readFile(io, cwd_dir, file, arena)) orelse {
            try stderr.print("error: cannot read '{s}': file not found\n", .{file});
            failed = true;
            continue;
        };
        const res = try fmt_mod.format(arena, source);
        switch (res) {
            .diagnostic => |d| {
                try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ file, d.line, d.col, d.message });
                failed = true;
            },
            .formatted => |formatted| {
                const same = std.mem.eql(u8, source, formatted);
                switch (mode) {
                    .print => try stdout.writeAll(formatted),
                    .diff => {
                        if (!same) {
                            changed = true;
                            try fmt_mod.writeDiff(arena, stdout, file, source, formatted);
                        }
                    },
                    .write => {
                        if (!same) {
                            cwd_dir.writeFile(io, .{ .sub_path = file, .data = formatted }) catch |err| {
                                try stderr.print("error: cannot write '{s}': {s}\n", .{ file, @errorName(err) });
                                failed = true;
                                continue;
                            };
                        }
                    },
                }
            },
        }
    }
    if (failed) return 1;
    if (mode == .diff and changed) return 1;
    return 0;
}
