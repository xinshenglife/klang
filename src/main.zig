const std = @import("std");
const driver = @import("driver.zig");
const stdlib = @import("stdlib.zig");

test {
    _ = @import("stdlib.zig");
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("sema.zig");
    _ = @import("codegen.zig");
    _ = @import("fmt.zig");
    _ = @import("mod.zig");
    _ = @import("lock.zig");
    _ = @import("packages.zig");
    _ = @import("semver.zig");
    _ = @import("registry.zig");
    _ = @import("driver.zig");
}

const Io = std.Io;

const usage =
    \\usage: klang <command> [args]
    \\commands:
    \\  version                 print klang version
    \\  std                     show compiler-locked std snapshot version and hash
    \\  build [-Dtarget=...] [-Doptimize=...] [-Dlto]
    \\                          build current project
    \\  run [-Dtarget=...] [-Doptimize=...] [-Dlto]
    \\                          build and run current project
    \\  test [--filter <text>] [--run <name>] [--list] [--verbose]
    \\       [-Dtarget=...] [-Doptimize=...] [-Dlto]
    \\                          discover and run test blocks
    \\  get [<module>@<version> [as <alias>]]
    \\                          validate local cache and update klang.lock or add dependency
    \\  doc [package]           show declarations of the project or package
    \\  vet                     type-check current project without emitting artifacts
    \\  list                    list module dependencies and alias mappings
    \\  mod download            download missing dependencies into cache and update klang.lock
    \\  mod tidy                remove unused requires/aliases and refresh klang.lock
    \\  fmt [-d|-w] <path>...   format klang source files
    \\
;

fn parseBuildOptionArg(opts: *driver.BuildOptions, arg: []const u8, stderr: *Io.Writer) !?bool {
    if (std.mem.eql(u8, arg, "--release")) {
        opts.optimize = .release_fast;
        opts.optimize_explicit = true;
        return true;
    }
    if (std.mem.startsWith(u8, arg, "-Dtarget=")) {
        const val = arg["-Dtarget=".len..];
        if (val.len == 0) {
            try stderr.writeAll("error: -Dtarget requires a value\n");
            return null;
        }
        opts.target = val;
        return true;
    }
    if (std.mem.eql(u8, arg, "-Dlto") or std.mem.startsWith(u8, arg, "-Dlto=")) {
        if (std.mem.eql(u8, arg, "-Dlto")) {
            opts.lto = true;
        } else {
            const val = arg["-Dlto=".len..];
            if (std.mem.eql(u8, val, "true")) {
                opts.lto = true;
            } else if (std.mem.eql(u8, val, "false")) {
                opts.lto = false;
            } else {
                try stderr.print("error: invalid lto value '{s}' (expected true or false)\n", .{val});
                return null;
            }
        }
        return true;
    }
    if (std.mem.startsWith(u8, arg, "-Doptimize=")) {
        const val = arg["-Doptimize=".len..];
        if (std.mem.eql(u8, val, "Debug")) {
            opts.optimize = .debug;
        } else if (std.mem.eql(u8, val, "ReleaseSafe")) {
            opts.optimize = .release_safe;
        } else if (std.mem.eql(u8, val, "ReleaseFast")) {
            opts.optimize = .release_fast;
        } else if (std.mem.eql(u8, val, "ReleaseSmall")) {
            opts.optimize = .release_small;
        } else {
            try stderr.print("error: invalid optimize mode '{s}' (expected Debug, ReleaseSafe, ReleaseFast, ReleaseSmall)\n", .{val});
            return null;
        }
        opts.optimize_explicit = true;
        return true;
    }
    return false;
}

fn parseBuildOptions(args: []const []const u8, stderr: *Io.Writer) !?driver.BuildOptions {
    var opts = driver.BuildOptions{};
    for (args) |arg| {
        const handled = (try parseBuildOptionArg(&opts, arg, stderr)) orelse return null;
        if (!handled) {
            try stderr.print("error: unknown build flag '{s}'\n", .{arg});
            return null;
        }
    }
    return opts;
}

fn parseTestOptions(args: []const []const u8, stderr: *Io.Writer) !?driver.BuildOptions {
    var opts = driver.BuildOptions{};
    opts.test_opts.enabled = true;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--list")) {
            opts.test_opts.list = true;
        } else if (std.mem.eql(u8, arg, "--verbose")) {
            opts.test_opts.verbose = true;
        } else if (std.mem.eql(u8, arg, "--filter") or std.mem.eql(u8, arg, "--run")) {
            const is_filter = std.mem.eql(u8, arg, "--filter");
            if (i + 1 >= args.len) {
                try stderr.print("error: {s} requires a value\n", .{arg});
                return null;
            }
            if (is_filter and opts.test_opts.filter != null) {
                try stderr.writeAll("error: duplicate flag '--filter'\n");
                return null;
            }
            if (!is_filter and opts.test_opts.run_name != null) {
                try stderr.writeAll("error: duplicate flag '--run'\n");
                return null;
            }
            i += 1;
            if (is_filter) {
                opts.test_opts.filter = args[i];
            } else {
                opts.test_opts.run_name = args[i];
            }
        } else {
            const handled = (try parseBuildOptionArg(&opts, arg, stderr)) orelse return null;
            if (!handled) {
                try stderr.print("error: unknown test flag '{s}'\n", .{arg});
                return null;
            }
        }
    }
    if (opts.test_opts.filter != null and opts.test_opts.run_name != null) {
        try stderr.writeAll("error: --filter and --run cannot be used together\n");
        return null;
    }
    return opts;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const klang_path = resolveKlangPath(arena, init.environ_map) catch |err| {
        std.debug.print("error: cannot resolve klang_path: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
    if (init.environ_map.get("KLANG_REGISTRY")) |v| {
        if (v.len > 0) driver.registry_url = v;
    }
    if (init.environ_map.get("KLANG_REGISTRY_PUBKEY")) |v| {
        if (v.len > 0) driver.registry_pubkey = v;
    }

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
    if (std.mem.eql(u8, cmd, "std")) {
        const hash = try stdlib.snapshotHash(arena);
        try stdout.print("module {s}\nversion {s}\nhash {s}\n", .{ stdlib.module_path, stdlib.version, hash });
        return 0;
    }
    if (std.mem.eql(u8, cmd, "build")) {
        const opts = (try parseBuildOptions(args[2..], stderr)) orelse return 2;
        return driver.build(arena, io, stdout, stderr, klang_path, opts);
    }
    if (std.mem.eql(u8, cmd, "run")) {
        const opts = (try parseBuildOptions(args[2..], stderr)) orelse return 2;
        return driver.run(arena, io, stdout, stderr, klang_path, opts);
    }
    if (std.mem.eql(u8, cmd, "test")) {
        const opts = (try parseTestOptions(args[2..], stderr)) orelse return 2;
        return driver.runTests(arena, io, stdout, stderr, klang_path, opts);
    }
    if (std.mem.eql(u8, cmd, "get")) {
        if (args.len == 2) {
            return driver.get(arena, io, stdout, stderr, klang_path);
        }
        if (args.len == 3) {
            return driver.getPackage(arena, io, stdout, stderr, klang_path, args[2], null);
        }
        if (args.len == 5 and std.mem.eql(u8, args[3], "as")) {
            return driver.getPackage(arena, io, stdout, stderr, klang_path, args[2], args[4]);
        }
        try stderr.writeAll("error: usage: klang get [<module>@<version> [as <alias>]]\n");
        return 2;
    }
    if (std.mem.eql(u8, cmd, "doc")) {
        if (args.len > 3) {
            try stderr.writeAll("error: 'klang doc' accepts at most one package\n");
            return 2;
        }
        return driver.doc(arena, io, stdout, stderr, klang_path, if (args.len == 3) args[2] else null);
    }
    if (std.mem.eql(u8, cmd, "vet")) {
        if (args.len > 2) {
            try stderr.writeAll("error: 'klang vet' takes no arguments\n");
            return 2;
        }
        return driver.vet(arena, io, stdout, stderr, klang_path);
    }
    if (std.mem.eql(u8, cmd, "list")) {
        if (args.len > 2) {
            try stderr.writeAll("error: 'klang list' takes no arguments\n");
            return 2;
        }
        return driver.listDependencies(arena, io, stdout, stderr, klang_path);
    }
    if (std.mem.eql(u8, cmd, "mod")) {
        if (args.len != 3) {
            try stderr.writeAll("error: 'klang mod' requires a subcommand\n");
            return 2;
        }
        if (std.mem.eql(u8, args[2], "download")) {
            return driver.modDownload(arena, io, stdout, stderr, klang_path);
        }
        if (std.mem.eql(u8, args[2], "tidy")) {
            return driver.modTidy(arena, io, stdout, stderr, klang_path);
        }
        try stderr.print("error: unknown mod subcommand '{s}'\n", .{args[2]});
        return 2;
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
