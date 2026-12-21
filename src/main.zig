const std = @import("std");
const driver = @import("driver.zig");

test {
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("sema.zig");
    _ = @import("codegen.zig");
    _ = @import("fmt.zig");
    _ = @import("mod.zig");
    _ = @import("lock.zig");
    _ = @import("packages.zig");
    _ = @import("driver.zig");
}

const Io = std.Io;

const usage =
    \\usage: klang <command> [args]
    \\commands:
    \\  version                 print klang version
    \\  build                   build current project
    \\  run                     build and run current project
    \\  test                    discover and run test files
    \\  get                     validate local cache and update klang.lock
    \\  fmt [-d|-w] <path>...   format klang source files
    \\
;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const klang_path = resolveKlangPath(arena, init.environ_map) catch |err| {
        std.debug.print("error: cannot resolve klang_path: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    var stderr_buffer: [4096]u8 = undefined;
    var stderr_file_writer: Io.File.Writer = .init(.stderr(), io, &stderr_buffer);
    const stderr = &stderr_file_writer.interface;

    const code = dispatch(arena, io, stdout, stderr, args, klang_path) catch |err| blk: {
        stderr.print("error: {s}\n", .{@errorName(err)}) catch {};
        break :blk @as(u8, 1);
    };

    stdout.flush() catch {};
    stderr.flush() catch {};
    std.process.exit(code);
}

fn resolveKlangPath(arena: std.mem.Allocator, environ_map: *std.process.Environ.Map) ![]const u8 {
    if (environ_map.get("KLANG_PATH")) |p| {
        if (p.len > 0) return p;
    }
    const home = environ_map.get("HOME") orelse environ_map.get("USERPROFILE") orelse ".";
    return std.fs.path.join(arena, &.{ home, ".klang" });
}

fn dispatch(
    arena: std.mem.Allocator,
    io: Io,
    stdout: *Io.Writer,
    stderr: *Io.Writer,
    args: []const []const u8,
    klang_path: []const u8,
) !u8 {
    if (args.len < 2) {
        try stderr.writeAll(usage);
        return 2;
    }
    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "version")) {
        try stdout.print("klang {s}\n", .{driver.version});
        return 0;
    }
    if (std.mem.eql(u8, cmd, "build")) {
        if (args.len > 2) {
            try stderr.writeAll("error: 'klang build' takes no arguments in milestone 1\n");
            return 2;
        }
        return driver.build(arena, io, stdout, stderr, klang_path);
    }
    if (std.mem.eql(u8, cmd, "run")) {
        if (args.len > 2) {
            try stderr.writeAll("error: 'klang run' takes no arguments in milestone 1\n");
            return 2;
        }
        return driver.run(arena, io, stdout, stderr, klang_path);
    }
    if (std.mem.eql(u8, cmd, "test")) {
        if (args.len > 2) {
            try stderr.writeAll("error: 'klang test' takes no arguments in milestone 1\n");
            return 2;
        }
        return driver.runTests(arena, io, stdout, stderr, klang_path);
    }
    if (std.mem.eql(u8, cmd, "get")) {
        if (args.len > 2) {
            try stderr.writeAll("error: 'klang get' takes no arguments\n");
            return 2;
        }
        return driver.get(arena, io, stdout, stderr, klang_path);
    }
    if (std.mem.eql(u8, cmd, "fmt")) {
        var mode: driver.FmtMode = .print;
        var mode_set = false;
        var paths: std.ArrayList([]const u8) = .empty;
        for (args[2..]) |arg| {
            if (std.mem.eql(u8, arg, "-d") or std.mem.eql(u8, arg, "-w")) {
                if (mode_set) {
                    try stderr.writeAll("error: only one of -d or -w may be given\n");
                    return 2;
                }
                mode = if (std.mem.eql(u8, arg, "-d")) .diff else .write;
                mode_set = true;
            } else if (arg.len > 0 and arg[0] == '-') {
                try stderr.print("error: unknown fmt flag '{s}'\n", .{arg});
                return 2;
            } else {
                try paths.append(arena, arg);
            }
        }
        if (paths.items.len == 0) {
            try stderr.writeAll("error: 'klang fmt' requires at least one path\n");
            return 2;
        }
        return driver.fmt(arena, io, stdout, stderr, mode, paths.items);
    }
    try stderr.print("error: unknown command '{s}'\n", .{cmd});
    try stderr.writeAll(usage);
    return 2;
}
