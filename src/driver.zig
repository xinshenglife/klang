const std = @import("std");
const builtin = @import("builtin");
const parser = @import("parser.zig");
const sema = @import("sema.zig");
const codegen = @import("codegen.zig");
const llvm_c = @import("llvm_c.zig");
const fmt_mod = @import("fmt.zig");
const mod = @import("mod.zig");

const Io = std.Io;

pub const version = "0.1.0-dev";
pub const out_dir = ".klang/out";
const max_file_bytes: usize = 64 * 1024 * 1024;

pub const FmtMode = enum { print, diff, write };

const Artifacts = struct {
    exe_abs: []const u8,
};

fn readFile(io: Io, dir: Io.Dir, path: []const u8, allocator: std.mem.Allocator) !?[]u8 {
    return dir.readFileAlloc(io, path, allocator, .limited(max_file_bytes)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
}

fn compileToIr(arena: std.mem.Allocator, stderr: *Io.Writer, source_name: []const u8, source: []const u8) ![]const u8 {
    var p = parser.Parser.init(arena, source);
    const program = p.parse() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Syntax => {
            const d = p.diagnostic.?;
            try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ source_name, d.line, d.col, d.message });
            return error.Reported;
        },
    };
    var s = sema.Sema{ .allocator = arena };
    s.check(&program) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Semantic => {
            const d = s.diagnostic.?;
            try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ source_name, d.line, d.col, d.message });
            return error.Reported;
        },
    };
    return codegen.emit(arena, &s.checked, &program, source_name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try stderr.print("{s}: error: internal codegen failure: {s}\n", .{ source_name, @errorName(err) });
            return error.Reported;
        },
    };
}

fn loadManifest(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer) !mod.Manifest {
    const source = (try readFile(io, cwd_dir, "klang.mod", arena)) orelse {
        try stderr.writeAll("error: klang.mod not found in current directory\n");
        return error.Reported;
    };
    var mp = mod.Parser{};
    return mp.parse(source) catch |err| switch (err) {
        error.Invalid => {
            const d = mp.diagnostic.?;
            try stderr.print("klang.mod:{d}:{d}: error: {s}\n", .{ d.line, d.col, d.message });
            return error.Reported;
        },
    };
}

fn compileAndLink(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    source_name: []const u8,
    source: []const u8,
    base_name: []const u8,
) !Artifacts {
    const ir = try compileToIr(arena, stderr, source_name, source);

    cwd_dir.createDirPath(io, out_dir) catch |err| {
        try stderr.print("error: cannot create output directory '{s}': {s}\n", .{ out_dir, @errorName(err) });
        return error.Reported;
    };

    const ir_rel = try std.fmt.allocPrint(arena, "{s}/{s}.ll", .{ out_dir, base_name });
    const obj_rel = try std.fmt.allocPrint(arena, "{s}/{s}.obj", .{ out_dir, base_name });
    const exe_suffix = if (builtin.os.tag == .windows) ".exe" else "";
    const exe_rel = try std.fmt.allocPrint(arena, "{s}/{s}{s}", .{ out_dir, base_name, exe_suffix });

    cwd_dir.writeFile(io, .{ .sub_path = ir_rel, .data = ir }) catch |err| {
        try stderr.print("error: cannot write '{s}': {s}\n", .{ ir_rel, @errorName(err) });
        return error.Reported;
    };

    var llvm_err: []const u8 = "";
    if (!llvm_c.emitObject(arena, ir, obj_rel, &llvm_err)) {
        try stderr.print("error: {s}\n", .{llvm_err});
        return error.Reported;
    }

    const result = std.process.run(arena, io, .{
        .argv = &.{ "zig", "cc", obj_rel, "-o", exe_rel },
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

    const cwd_path = try std.process.currentPathAlloc(io, arena);
    const exe_abs = try std.fs.path.join(arena, &.{ cwd_path, exe_rel });
    return .{ .exe_abs = exe_abs };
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

fn loadMainSource(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, stderr: *Io.Writer) !?[]const u8 {
    return (try readFile(io, cwd_dir, "main.klang", arena)) orelse {
        try stderr.writeAll("error: main.klang not found in current directory\n");
        return null;
    };
}

pub fn build(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const source = (try loadMainSource(arena, io, cwd_dir, stderr)) orelse return 1;
    _ = compileAndLink(arena, io, cwd_dir, stderr, "main.klang", source, mod.artifactName(manifest.module_path)) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    return 0;
}

pub fn run(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer) !u8 {
    _ = stdout;
    const cwd_dir = Io.Dir.cwd();
    const manifest = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const source = (try loadMainSource(arena, io, cwd_dir, stderr)) orelse return 1;
    const artifacts = compileAndLink(arena, io, cwd_dir, stderr, "main.klang", source, mod.artifactName(manifest.module_path)) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };
    const code = (try runExecutable(io, cwd_dir, artifacts.exe_abs)) orelse {
        try stderr.writeAll("error: failed to run built executable\n");
        return 1;
    };
    return code;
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

pub fn runTests(arena: std.mem.Allocator, io: Io, stdout: *Io.Writer, stderr: *Io.Writer) !u8 {
    const cwd_dir = Io.Dir.cwd();
    _ = loadManifest(arena, io, cwd_dir, stderr) catch |err| switch (err) {
        error.Reported => return 1,
        else => return err,
    };

    var walk_dir = cwd_dir.openDir(io, ".", .{ .iterate = true }) catch |err| {
        try stderr.print("error: cannot open current directory: {s}\n", .{@errorName(err)});
        return 1;
    };
    defer walk_dir.close(io);

    var test_files: std.ArrayList([]const u8) = .empty;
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
        const base = std.fs.path.basename(path);
        if (!std.mem.endsWith(u8, base, ".klang")) continue;
        const is_test_name = std.mem.endsWith(u8, base, "_test.klang");
        const is_test_dir = pathStartsWithDir(path, "test");
        if (!is_test_name and !is_test_dir) continue;
        try test_files.append(arena, try arena.dupe(u8, path));
    }
    sortStrings(test_files.items);

    if (test_files.items.len == 0) {
        try stdout.writeAll("no test files found\n");
        return 0;
    }

    var failed = false;
    for (test_files.items, 0..) |path, idx| {
        const display = try normalizeSlashes(arena, path);
        const source = (try readFile(io, cwd_dir, path, arena)) orelse {
            try stdout.print("FAIL {s}\n", .{display});
            failed = true;
            continue;
        };
        const base_name = try std.fmt.allocPrint(arena, "test_{d}", .{idx});
        const artifacts = compileAndLink(arena, io, cwd_dir, stderr, display, source, base_name) catch |err| switch (err) {
            error.Reported => {
                try stdout.print("FAIL {s}\n", .{display});
                failed = true;
                continue;
            },
            else => return err,
        };
        const maybe_code = try runExecutable(io, cwd_dir, artifacts.exe_abs);
        const ok = if (maybe_code) |code| code == 0 else false;
        if (ok) {
            try stdout.print("ok {s}\n", .{display});
        } else {
            try stdout.print("FAIL {s}\n", .{display});
            failed = true;
        }
    }
    return if (failed) 1 else 0;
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
