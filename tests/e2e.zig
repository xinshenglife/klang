const std = @import("std");
const builtin = @import("builtin");

const Io = std.Io;
const gpa = std.testing.allocator;
const io = std.testing.io;

const hello_mod = "module github.com/klang-lang/examples/myapp\nversion v1.0.0\n";
const hello_src = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"Hello, klang!\")\n    return .{ .ok = .{} }\n}\n";
const canonical_hello = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"Hello, klang!\")\n    return .{\n        .ok = .{\n        }\n    }\n}\n";

fn klangPath(arena: std.mem.Allocator) ![]const u8 {
    const cwd_path = try std.process.currentPathAlloc(io, arena);
    const rel = if (builtin.os.tag == .windows) "zig-out/bin/klang.exe" else "zig-out/bin/klang";
    return std.fs.path.join(arena, &.{ cwd_path, rel });
}

fn runKlang(arena: std.mem.Allocator, dir: Io.Dir, args: []const []const u8) !std.process.RunResult {
    return runKlangEnv(arena, dir, args, null);
}

fn runKlangEnv(arena: std.mem.Allocator, dir: Io.Dir, args: []const []const u8, klang_path: ?[]const u8) !std.process.RunResult {
    return runKlangEnvRegistry(arena, dir, args, klang_path, null, null);
}

fn runKlangEnvRegistry(
    arena: std.mem.Allocator,
    dir: Io.Dir,
    args: []const []const u8,
    klang_path: ?[]const u8,
    registry_url: ?[]const u8,
    registry_pubkey: ?[]const u8,
) !std.process.RunResult {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, try klangPath(arena));
    try argv.appendSlice(arena, args);
    var env_map: ?std.process.Environ.Map = null;
    if (klang_path != null or registry_url != null or registry_pubkey != null) {
        env_map = try std.testing.environ.createMap(gpa);
        if (klang_path) |kp| try env_map.?.put("KLANG_PATH", kp);
        if (registry_url) |r| try env_map.?.put("KLANG_REGISTRY", r);
        if (registry_pubkey) |p| try env_map.?.put("KLANG_REGISTRY_PUBKEY", p);
    }
    defer if (env_map) |*m| m.deinit();
    return std.process.run(gpa, io, .{
        .argv = argv.items,
        .cwd = .{ .dir = dir },
        .environ_map = if (env_map) |*m| m else null,
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    });
}

fn writeNested(dir: Io.Dir, sub_path: []const u8, data: []const u8) !void {
    if (std.fs.path.dirname(sub_path)) |d| {
        if (d.len > 0) try dir.createDirPath(io, d);
    }
    try dir.writeFile(io, .{ .sub_path = sub_path, .data = data });
}

fn expectExit(res: std.process.RunResult, code: u8) !void {
    switch (res.term) {
        .exited => |actual| try std.testing.expectEqual(code, actual),
        else => return error.TestUnexpectedResult,
    }
}

fn expectRuntimePanic(res: std.process.RunResult, arena: std.mem.Allocator, needle: []const u8) !void {
    const failed = switch (res.term) {
        .exited => |code| code != 0,
        .signal, .stopped, .unknown => true,
    };
    try std.testing.expect(failed);
    try expectContains(try normalizeNewlines(arena, res.stderr), needle);
}

fn expectContains(haystack: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, haystack, needle) == null) {
        std.debug.print("expected to find:\n{s}\nin:\n{s}\n", .{ needle, haystack });
        return error.TestUnexpectedResult;
    }
}

// Compiled klang programs use the platform C runtime, which emits CRLF on
// Windows when stdout is a pipe. Normalize line endings before comparing.
fn normalizeNewlines(arena: std.mem.Allocator, input: []const u8) ![]const u8 {
    if (std.mem.indexOf(u8, input, "\r\n") == null) return input;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < input.len) : (i += 1) {
        if (input[i] == '\r' and i + 1 < input.len and input[i + 1] == '\n') continue;
        try out.append(arena, input[i]);
    }
    return out.toOwnedSlice(arena);
}

fn exeRel(arena: std.mem.Allocator) ![]const u8 {
    const suffix = if (builtin.os.tag == .windows) ".exe" else "";
    return std.fmt.allocPrint(arena, ".klang/out/myapp{s}", .{suffix});
}

fn exeRelNamed(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    const suffix = if (builtin.os.tag == .windows) ".exe" else "";
    return std.fmt.allocPrint(arena, ".klang/out/{s}{s}", .{ name, suffix });
}

fn writeProject(tmp: *std.testing.TmpDir, source: []const u8) !void {
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = source });
}

fn expectRunOutput(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, source: []const u8, expected_stdout: []const u8) !void {
    try writeProject(tmp, source);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(expected_stdout, try normalizeNewlines(arena, res.stdout));
}

fn expectBuildError(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, source: []const u8, needle: []const u8) !void {
    try writeProject(tmp, source);
    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings("", res.stdout);
    try expectContains(res.stderr, needle);
}

fn expectProjectBuildError(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, needle: []const u8) !void {
    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings("", res.stdout);
    try expectContains(res.stderr, needle);
}

const TestRoute = struct {
    path: []const u8,
    body: []const u8,
    delay_ms: u32 = 0,
};

const TestServerContext = struct {
    io: Io,
    routes: []const TestRoute,
    expected_requests: usize,
    mutex: std.Io.Mutex = .init,
    active: usize = 0,
    max_active: usize = 0,
};

fn testServerConn(ctx: *TestServerContext, stream: std.Io.net.Stream) void {
    defer stream.close(ctx.io);
    var read_buf: [8192]u8 = undefined;
    var reader = stream.reader(ctx.io, &read_buf);
    var write_buf: [8192]u8 = undefined;
    var writer = stream.writer(ctx.io, &write_buf);
    var srv = std.http.Server.init(&reader.interface, &writer.interface);
    var req = srv.receiveHead() catch return;
    var body: []const u8 = "not found";
    var status: std.http.Status = .not_found;
    var delay_ms: u32 = 0;
    for (ctx.routes) |route| {
        if (std.mem.eql(u8, route.path, req.head.target)) {
            body = route.body;
            status = .ok;
            delay_ms = route.delay_ms;
            break;
        }
    }
    ctx.mutex.lockUncancelable(ctx.io);
    ctx.active += 1;
    if (ctx.active > ctx.max_active) ctx.max_active = ctx.active;
    ctx.mutex.unlock(ctx.io);
    if (delay_ms > 0) std.Io.sleep(ctx.io, std.Io.Duration.fromMilliseconds(delay_ms), .awake) catch {};
    req.respond(body, .{ .status = status, .keep_alive = false }) catch {};
    ctx.mutex.lockUncancelable(ctx.io);
    ctx.active -= 1;
    ctx.mutex.unlock(ctx.io);
}

fn testServerLoop(server: *std.Io.net.Server, ctx: *TestServerContext) void {
    var threads: [16]std.Thread = undefined;
    var count: usize = 0;
    while (count < ctx.expected_requests) {
        const stream = server.accept(ctx.io) catch break;
        if (count >= threads.len) {
            stream.close(ctx.io);
            continue;
        }
        threads[count] = std.Thread.spawn(.{}, testServerConn, .{ ctx, stream }) catch {
            stream.close(ctx.io);
            continue;
        };
        count += 1;
    }
    for (threads[0..count]) |th| th.join();
}

fn hexLower(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const digits = "0123456789abcdef";
    const out = try arena.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0f];
    }
    return out;
}

const TestPkgFile = struct {
    path: []const u8,
    content: []const u8,
};

fn makeBundle(arena: std.mem.Allocator, files: []const TestPkgFile) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "KLANGPKG1\n");
    try out.print(arena, "{d}\n", .{files.len});
    for (files) |f| {
        try out.print(arena, "{d} {d}\n", .{ f.path.len, f.content.len });
        try out.appendSlice(arena, f.path);
        try out.appendSlice(arena, f.content);
    }
    return out.toOwnedSlice(arena);
}

fn runTool(arena: std.mem.Allocator, dir: Io.Dir, argv: []const []const u8) !std.process.RunResult {
    return std.process.run(arena, io, .{
        .argv = argv,
        .cwd = .{ .dir = dir },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    });
}

fn testSigningKey() !std.crypto.sign.Ed25519.KeyPair {
    var seed: [32]u8 = undefined;
    for (&seed, 0..) |*b, i| b.* = @intCast(i + 1);
    return std.crypto.sign.Ed25519.KeyPair.generateDeterministic(seed);
}

fn startTestServer(
    arena: std.mem.Allocator,
    base_port: u16,
    routes: []const TestRoute,
    expected_requests: usize,
) !struct { server: *std.Io.net.Server, ctx: *TestServerContext, thread: std.Thread, port: u16 } {
    var port = base_port;
    var attempts: usize = 0;
    var server_opt: ?*std.Io.net.Server = null;
    var last_err: anyerror = error.AddressInUse;
    while (attempts < 20) : ({
        attempts += 1;
        port += 1;
    }) {
        const candidate = try arena.create(std.Io.net.Server);
        const addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(port) };
        candidate.* = addr.listen(io, .{ .reuse_address = true }) catch |err| {
            last_err = err;
            continue;
        };
        server_opt = candidate;
        break;
    }
    const server = server_opt orelse return last_err;
    const ctx = try arena.create(TestServerContext);
    ctx.* = .{ .io = io, .routes = routes, .expected_requests = expected_requests };
    const thread = try std.Thread.spawn(.{}, testServerLoop, .{ server, ctx });
    return .{ .server = server, .ctx = ctx, .thread = thread, .port = port };
}

test "e2e: version" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const res = try runKlang(arena, tmp.dir, &.{"version"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("klang 0.1.0-dev\n", res.stdout);
    try std.testing.expectEqualStrings("", res.stderr);
}

test "e2e: compiler-locked std snapshot and KLANG_PATH isolation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const std_info = try runKlang(arena, tmp.dir, &.{"std"});
    defer gpa.free(std_info.stdout);
    defer gpa.free(std_info.stderr);
    try expectExit(std_info, 0);
    try std.testing.expectEqualStrings("", std_info.stderr);
    try expectContains(std_info.stdout, "module github.com/xinshenglife/klang_std\n");
    try expectContains(std_info.stdout, "version v1.0.0\n");
    try expectContains(std_info.stdout, "hash h1:");

    const std_info_again = try runKlang(arena, tmp.dir, &.{"std"});
    defer gpa.free(std_info_again.stdout);
    defer gpa.free(std_info_again.stderr);
    try expectExit(std_info_again, 0);
    try std.testing.expectEqualStrings(std_info.stdout, std_info_again.stdout);

    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    try writeNested(cache.dir, "pkg/mod/github.com/xinshenglife/klang_std/v1.0.0/klang.mod", "module github.com/xinshenglife/klang_std\nversion v1.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/xinshenglife/klang_std/v1.0.0/prelude.klang", "this file must never be read from KLANG_PATH\n");
    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    var app_tmp = std.testing.tmpDir(.{});
    defer app_tmp.cleanup();
    try writeProject(&app_tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(42)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const run_res = try runKlangEnv(arena, app_tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("42\n", try normalizeNewlines(arena, run_res.stdout));

    const reserved_mod =
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/xinshenglife/klang_std v1.0.0
        \\)
        \\
    ;
    try app_tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = reserved_mod });
    const bad = try runKlangEnv(arena, app_tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(bad.stdout);
    defer gpa.free(bad.stderr);
    try expectExit(bad, 1);
    try expectContains(bad.stderr, "module 'github.com/xinshenglife/klang_std' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH");

    try app_tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = "module github.com/user1/app\nversion v1.0.0\n" });
    const fetched = try runKlangEnv(arena, app_tmp.dir, &.{ "get", "github.com/xinshenglife/klang_std@v1.0.0" }, cache_path);
    defer gpa.free(fetched.stdout);
    defer gpa.free(fetched.stderr);
    try expectExit(fetched, 1);
    try expectContains(fetched.stderr, "module 'github.com/xinshenglife/klang_std' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH");
}

test "e2e: unknown command" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const res = try runKlang(arena, tmp.dir, &.{"nope"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 2);
    try expectContains(res.stderr, "error: unknown command 'nope'");
    try expectContains(res.stderr, "usage: klang <command> [args]");
}

test "e2e: build hello emits ir and artifact" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = hello_src });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stdout);
    try std.testing.expectEqualStrings("", res.stderr);

    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "c\"Hello, klang!\\00\"");
    try expectContains(ir, "insertvalue %klang.str");
    try expectContains(ir, "call i32 (ptr, ...) @printf(ptr @.fmt.str");
    try expectContains(ir, "ret i32 0");
    try tmp.dir.access(io, ".klang/out/myapp.obj", .{});
    try tmp.dir.access(io, try exeRel(arena), .{});
}

test "e2e: run hello" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = hello_src });

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("Hello, klang!\n", try normalizeNewlines(arena, res.stdout));
    try std.testing.expectEqualStrings("", res.stderr);
}

test "e2e: run multiple println in order" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"first\")\n    std.io.println(\"second\")\n    std.io.println(\"third\")\n    return .{ .ok = .{} }\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("first\nsecond\nthird\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: run string escapes" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"a\\nb\\t\\\"q\\\"\\\\\")\n    return .{ .ok = .{} }\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("a\nb\t\"q\"\\\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: build missing klang.mod" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = hello_src });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings("", res.stdout);
    try expectContains(res.stderr, "error: klang.mod not found in current directory");
}

test "e2e: build missing main.klang" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings("", res.stdout);
    try expectContains(res.stderr, "error: main.klang not found in current directory");
}

test "e2e: semicolon rejected" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"x\");\n    return .{ .ok = .{} }\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "main.klang:2:24: error: semicolons are not allowed in klang");
}

test "e2e: unsupported call rejected" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data = "fn main() Result(struct {}, ProcessError) {\n    std.io.eprintln(\"x\")\n    return .{ .ok = .{} }\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "main.klang:2:5: error: unsupported call 'std.io.eprintln' (supported: println, print)");
}

test "e2e: missing main rejected" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = "// empty\n" });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "main.klang:1:1: error: missing main function");
}

const unformatted = "fn   main(  )  Result(struct {}, ProcessError) {\nstd.io.println( \"Hello, klang!\" );\n    return .{ .ok = .{} }\n}";

test "e2e: fmt diff mode" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.klang", .data = unformatted });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "hello.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stdout, "--- a/hello.klang");
    try expectContains(res.stdout, "+++ b/hello.klang");
    try expectContains(res.stdout, "-fn   main(  )  Result(struct {}, ProcessError) {");
    try expectContains(res.stdout, "+fn main() Result(struct {}, ProcessError) {");
    try expectContains(res.stdout, "+    std.io.println(\"Hello, klang!\")");
    try std.testing.expectEqualStrings("", res.stderr);

    const after = try tmp.dir.readFileAlloc(io, "hello.klang", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(unformatted, after);
}

test "e2e: fmt write mode idempotent" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.klang", .data = unformatted });

    const write_res = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "hello.klang" });
    defer gpa.free(write_res.stdout);
    defer gpa.free(write_res.stderr);
    try expectExit(write_res, 0);
    try std.testing.expectEqualStrings("", write_res.stdout);
    try std.testing.expectEqualStrings("", write_res.stderr);

    const after = try tmp.dir.readFileAlloc(io, "hello.klang", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(canonical_hello, after);

    const diff_res = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "hello.klang" });
    defer gpa.free(diff_res.stdout);
    defer gpa.free(diff_res.stderr);
    try expectExit(diff_res, 0);
    try std.testing.expectEqualStrings("", diff_res.stdout);
}

test "e2e: fmt prints to stdout" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.klang", .data = unformatted });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "hello.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings(canonical_hello, res.stdout);
    try std.testing.expectEqualStrings("", res.stderr);

    const after = try tmp.dir.readFileAlloc(io, "hello.klang", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(unformatted, after);
}

test "e2e: fmt removes semicolons" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "semi.klang",
        .data = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"a\");\n    return .{ .ok = .{} }\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "semi.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"a\")\n    return .{\n        .ok = .{\n        }\n    }\n}\n", res.stdout);
}

test "e2e: fmt directory recursion" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "src/sub");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/a.klang", .data = unformatted });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/sub/b.klang", .data = unformatted });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/note.txt", .data = "keep me\n" });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "src" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stdout);
    try std.testing.expectEqualStrings("", res.stderr);

    const a = try tmp.dir.readFileAlloc(io, "src/a.klang", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(canonical_hello, a);
    const b = try tmp.dir.readFileAlloc(io, "src/sub/b.klang", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(canonical_hello, b);
    const note = try tmp.dir.readFileAlloc(io, "src/note.txt", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings("keep me\n", note);
}

test "e2e: test discovery and pass" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data =
        \\test "embedded" {
        \\    std.io.println("from main")
        \\    return std.testing.expectTrue(true)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("main ignored")
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "a_test.klang",
        .data =
        \\test "a" {
        \\    std.io.println("from a")
        \\    return std.testing.expectEq(1, 1)
        \\}
        \\
        ,
    });
    try tmp.dir.createDirPath(io, "test");
    try tmp.dir.writeFile(io, .{
        .sub_path = "test/b.klang",
        .data =
        \\test "b" {
        \\    std.io.println("from b")
        \\    return .{}
        \\}
        \\
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "ignored.klang",
        .data = "fn main() Result(struct {}, ProcessError) {\n    std.io.println(\"ignored\")\n    return .{ .ok = .{} }\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings(
        "running 3 tests\nfrom a\ntest \"a\" ... ok\nfrom main\ntest \"embedded\" ... ok\nfrom b\ntest \"b\" ... ok\n3 passed, 0 failed\n",
        try normalizeNewlines(arena, res.stdout),
    );
    try std.testing.expectEqualStrings("", res.stderr);
}

test "e2e: test no files" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = hello_src });

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("no tests found\n", res.stdout);
    try std.testing.expectEqualStrings("", res.stderr);
}

test "e2e: test failure" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{ .sub_path = "bad_test.klang", .data =
        \\test "bad" {
        \\    return std.testing.expectEq(1, 2)
        \\}
        \\
    });

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings(
        "running 1 tests\ntest \"bad\" ... FAILED\n  error: ExpectFailed\n0 passed, 1 failed\n",
        try normalizeNewlines(arena, res.stdout),
    );
    try std.testing.expectEqualStrings("error: Failed\n", res.stderr);
}

test "e2e: fmt missing path" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "missing.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings("", res.stdout);
    try expectContains(res.stderr, "error: cannot read 'missing.klang': file not found");
}

test "e2e: run arithmetic and println" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i32 = 6
        \\    const b: i32 = 7
        \\    std.io.println(a * b)
        \\    std.io.println(a + b)
        \\    std.io.println(b - a)
        \\    std.io.println(b / a)
        \\    std.io.println(b % a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "42\n13\n1\n1\n1\n");
}

test "e2e: run unsigned and small ints" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: u8 = 200
        \\    const b: i8 = -5
        \\    const c: u64 = 1234567890123
        \\    const d: usize = 42
        \\    const e: u32 = 4000000000
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    std.io.println(d)
        \\    std.io.println(e)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "200\n-5\n1234567890123\n42\n4000000000\n");
}

test "e2e: run bitwise and shift operators with compound assignments" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: u32 = 0b1010
        \\    const b: u32 = 0b0110
        \\    std.io.println(a & b)
        \\    std.io.println(a | b)
        \\    std.io.println(a ^ b)
        \\    std.io.println(~a)
        \\    const c: i32 = 0b1010
        \\    const d: i32 = 0b0110
        \\    std.io.println(c & 6)
        \\    std.io.println(c | d)
        \\    std.io.println(c ^ d)
        \\    std.io.println(~d)
        \\    std.io.println(c << 2)
        \\    std.io.println(c >> 1)
        \\    const neg: i32 = -16
        \\    std.io.println(neg >> 2)
        \\    const u: u32 = 32
        \\    std.io.println(u >> 2)
        \\    var x: i32 = 0b1010
        \\    x &= 0b0110
        \\    std.io.println(x)
        \\    x |= 0b1000
        \\    std.io.println(x)
        \\    x ^= 0b0011
        \\    std.io.println(x)
        \\    x <<= 2
        \\    std.io.println(x)
        \\    x >>= 1
        \\    std.io.println(x)
        \\    var w: u8 = 5
        \\    w &= 3
        \\    std.io.println(w)
        \\    w |= 6
        \\    std.io.println(w)
        \\    w ^= 2
        \\    std.io.println(w)
        \\    w <<= 2
        \\    std.io.println(w)
        \\    w >>= 1
        \\    std.io.println(w)
        \\    std.io.println(a << 2 | 1)
        \\    std.io.println(1 << 2 + 1)
        \\    std.io.println(c & d == 2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "2\n14\n12\n4294967285\n2\n14\n12\n-7\n40\n5\n-4\n8\n2\n10\n9\n36\n18\n1\n7\n5\n20\n10\n41\n8\ntrue\n");
}

test "e2e: reject bitwise shift on float bool and out of range shift" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const compile_cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: f64 = 1.5
            \\    const b: i32 = 1
            \\    const c: i32 = b & a
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "operator '&' requires integer operands",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const b: i32 = 1
            \\    const a: f64 = 1.5
            \\    const c: f64 = a << b
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "operator '<<' requires integer operands",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const b: bool = true
            \\    const a: i32 = 1
            \\    const c: i32 = a >> b
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "operator '>>' requires integer operands",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    var a: i32 = 1
            \\    const p: *i32 = &a
            \\    const c: i32 = p & p
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "operator '&' requires integer operands",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 1
            \\    const b: bool = false
            \\    const c: bool = ~b
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "operator '~' requires integer operands",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 1
            \\    const b: i64 = 2
            \\    const c: i32 = a & b
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "bitwise operands must have the same integer type",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 1
            \\    const c: i32 = a << 32
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "shift amount out of range",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 1
            \\    const c: i32 = a >> -1
            \\    std.io.println(c)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "shift amount out of range",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 1
            \\    a &= 1
            \\    std.io.println(a)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot assign to immutable variable 'a'",
        },
    };
    for (compile_cases) |c| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, c.src, c.needle);
    }

    const runtime_cases = [_][]const u8{
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i32 = 1
        \\    const n: i32 = 32
        \\    std.io.println(a << n)
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i32 = 1
        \\    const n: i32 = -1
        \\    std.io.println(a >> n)
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: u8 = 1
        \\    const n: u8 = 8
        \\    a <<= n
        \\    std.io.println(a)
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
    };
    for (runtime_cases) |src| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, src);
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: shift amount out of range");
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: run bool and short circuit logic" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn boom() bool {
        \\    std.io.println("boom")
        \\    return true
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 5
        \\    std.io.println(x > 3)
        \\    std.io.println(x < 3)
        \\    std.io.println(false && boom())
        \\    std.io.println(true || boom())
        \\    std.io.println(!(x == 5))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "true\nfalse\nfalse\ntrue\nfalse\n");
}

test "e2e: run functions recursion" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn fact(n: i64) i64 {
        \\    if (n <= 1) {
        \\        return 1
        \\    }
        \\    return n * fact(n - 1)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(fact(10))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "3628800\n");
}

test "e2e: run while loop sum" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var i: i32 = 1
        \\    var sum: i32 = 0
        \\    while (i <= 100) {
        \\        sum += i
        \\        i += 1
        \\    }
        \\    std.io.println(sum)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "5050\n");
}

test "e2e: run if else chain" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn classify(x: i32) i32 {
        \\    if (x < 0) {
        \\        return -1
        \\    } else if (x == 0) {
        \\        return 0
        \\    } else {
        \\        return 1
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(classify(-5))
        \\    std.io.println(classify(0))
        \\    std.io.println(classify(9))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "-1\n0\n1\n");
}

test "e2e: run method sugar" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn add(a: i32, b: i32) i32 {
        \\    return a + b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 40
        \\    std.io.println(x.add(2))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "42\n");
}

test "e2e: run defer order on return" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn log(s: []const u8) struct {} {
        \\    std.io.println(s)
        \\}
        \\fn work() i32 {
        \\    defer log("first")
        \\    defer log("second")
        \\    return 7
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: i32 = work()
        \\    std.io.println(v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "second\nfirst\n7\n");
}

test "e2e: run defer in nested block and while" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectRunOutput(arena, &tmp,
        \\fn tick(s: []const u8) struct {} {
        \\    std.io.println(s)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var i: i32 = 0
        \\    while (i < 2) {
        \\        defer tick("body")
        \\        if (i == 0) {
        \\            defer tick("inner")
        \\        }
        \\        i += 1
        \\    }
        \\    defer tick("end")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "inner\nbody\nbody\nend\n");
}

test "e2e: type error reports location" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = true
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main.klang:2:20: error: expected type 'i32', found 'bool'");
}

test "e2e: undefined identifier error" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = y
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main.klang:2:20: error: undefined identifier 'y'");
}

test "e2e: out of range literal error" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: u8 = 300
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main.klang:2:19: error: integer literal 300 is out of range for type 'u8'");
}

test "e2e: missing return error" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn f() i32 {
        \\    const x: i32 = 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main.klang:1:1: error: missing return in function 'f'");
}

test "e2e: assign to const error" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    x = 2
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main.klang:3:5: error: cannot assign to immutable variable 'x'");
}

test "e2e: fmt formats expressions and control flow" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\var x:i32=1+2*3
        \\if(x>4){
        \\std.io.println(-x)
        \\}else if(!false){
        \\x+=1
        \\}else{
        \\std.io.println("no")
        \\}
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "fmt.klang", .data = src });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "fmt.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    const expected =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1 + 2 * 3
        \\    if (x > 4) {
        \\        std.io.println(-x)
        \\    } else if (!false) {
        \\        x += 1
        \\    } else {
        \\        std.io.println("no")
        \\    }
        \\    return .{
        \\        .ok = .{
        \\        }
        \\    }
        \\}
        \\
    ;
    try std.testing.expectEqualStrings(expected, res.stdout);
}

test "e2e: run struct fields methods and value semantics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\fn (self: *Point) shift(dx: i32, dy: i32) struct {} {
        \\    self.x += dx
        \\    self.y += dy
        \\}
        \\fn (self: Point) sum() i32 {
        \\    return self.x + self.y
        \\}
        \\fn bump(v: Point) Point {
        \\    var w: Point = v
        \\    w.x += 10
        \\    return w
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var p: Point = .{ .x = 1, .y = 2 }
        \\    p.shift(3, 4)
        \\    const q: Point = bump(p)
        \\    std.io.println(p.x)
        \\    std.io.println(p.sum())
        \\    std.io.println(q.x)
        \\    std.io.println(q.sum())
        \\    var ptr: *Point = &p
        \\    ptr.x = 100
        \\    std.io.println(p.x)
        \\    std.io.println(ptr.sum())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\4
        \\10
        \\14
        \\20
        \\100
        \\106
        \\
    );
}

test "e2e: run arrays slices indexing and slicing" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [4]i32 = .{ 1, 2, 3, 4 }
        \\    var s: []i32 = arr[1..]
        \\    std.io.println(arr.len)
        \\    std.io.println(s.len)
        \\    std.io.println(s[0])
        \\    s[0] = 20
        \\    std.io.println(arr[1])
        \\    const sub: []i32 = s[0..2]
        \\    std.io.println(sub.len)
        \\    std.io.println(sub[1])
        \\    const str: []const u8 = "hello"
        \\    const part: []const u8 = str[1..4]
        \\    std.io.println(part)
        \\    const matrix: [2][2]i32 = .{ .{ 1, 2 }, .{ 3, 4 } }
        \\    std.io.println(matrix[1][0])
        \\    const bytes: [3]u8 = .{ 65, 66, 67 }
        \\    const bstr: []const u8 = bytes[0..]
        \\    std.io.println(bstr)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\4
        \\3
        \\2
        \\20
        \\2
        \\3
        \\ell
        \\3
        \\ABC
        \\
    );
}

test "e2e: run pointers and auto deref fields" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Box = struct {
        \\    value: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 5
        \\    var p: *i32 = &x
        \\    *p = 7
        \\    std.io.println(x)
        \\    std.io.println(*p)
        \\    var arr: [3]i32 = .{ 1, 2, 3 }
        \\    var ep: *i32 = &arr[1]
        \\    *ep += 10
        \\    std.io.println(arr[1])
        \\    var b: Box = .{ .value = 9 }
        \\    var bp: *Box = &b
        \\    bp.value = 11
        \\    std.io.println(b.value)
        \\    std.io.println(bp.value)
        \\    var pa: *[3]i32 = &arr
        \\    pa[2] = 30
        \\    std.io.println(arr[2])
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\7
        \\7
        \\12
        \\11
        \\11
        \\30
        \\
    );
}

test "e2e: run switch integers ranges and expression" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn classify(v: i32) i32 {
        \\    return switch (v) {
        \\        0 => 100,
        \\        1...3 => 200,
        \\        else => 300,
        \\    }
        \\}
        \\fn early(v: i32) i32 {
        \\    switch (v) {
        \\        0 => return 10,
        \\        else => return 20,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(classify(0))
        \\    std.io.println(classify(2))
        \\    std.io.println(classify(9))
        \\    std.io.println(early(0))
        \\    std.io.println(early(5))
        \\    const x: i32 = 3
        \\    switch (x) {
        \\        1 => std.io.println("one"),
        \\        2...4 => std.io.println("range"),
        \\        else => std.io.println("other"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\100
        \\200
        \\300
        \\10
        \\20
        \\range
        \\
    );
}

test "e2e: run error sets result optional propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const ParseError = error{Empty, InvalidChar}
        \\const IoError = error{Closed, Timeout}
        \\fn may_fail(v: i32) Result(i32, ParseError) {
        \\    if (v == 0) {
        \\        return .{ .err = .Empty }
        \\    }
        \\    if (v < 0) {
        \\        return .{ .err = .InvalidChar }
        \\    }
        \\    return .{ .ok = v }
        \\}
        \\fn forward(v: i32) Result(i32, ParseError | IoError) {
        \\    const r: Result(i32, ParseError) = may_fail(v)
        \\    const val: i32 = switch (r) {
        \\        .ok as okv => okv,
        \\        .err as e => return .{ .err = e },
        \\    }
        \\    return .{ .ok = val + 1 }
        \\}
        \\fn check(v: i32) Result(struct {}, ParseError) {
        \\    if (v == 0) {
        \\        return .{ .err = .Empty }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\fn find(v: i32) Optional(i32) {
        \\    if (v == 0) {
        \\        return .{ .none }
        \\    }
        \\    return .{ .some = v + 100 }
        \\}
        \\const Info = struct {
        \\    tag: ParseError,
        \\    pos: usize,
        \\}
        \\fn make_info(v: i32) Info {
        \\    if (v == 0) {
        \\        return .{ .tag = .Empty, .pos = 0 }
        \\    }
        \\    return .{ .tag = .InvalidChar, .pos = 3 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Result(i32, ParseError | IoError) = forward(4)
        \\    switch (a) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Empty => std.io.println("empty"),
        \\            .InvalidChar => std.io.println("invalid"),
        \\            .Closed => std.io.println("closed"),
        \\            .Timeout => std.io.println("timeout"),
        \\        },
        \\    }
        \\    const b: Result(i32, ParseError | IoError) = forward(0)
        \\    switch (b) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Empty => std.io.println("empty"),
        \\            .InvalidChar => std.io.println("invalid"),
        \\            .Closed => std.io.println("closed"),
        \\            .Timeout => std.io.println("timeout"),
        \\        },
        \\    }
        \\    const c: Result(struct {}, ParseError) = check(1)
        \\    switch (c) {
        \\        .ok => std.io.println("ok struct {}"),
        \\        .err as e => std.io.println("bad"),
        \\    }
        \\    const info: Info = make_info(0)
        \\    const desc: []const u8 = switch (info.tag) {
        \\        .Empty => "e",
        \\        .InvalidChar => "i",
        \\    }
        \\    std.io.println(desc)
        \\    std.io.println(info.pos)
        \\    const o: Optional(i32) = find(5)
        \\    std.io.println(switch (o) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    })
        \\    const n: Optional(i32) = find(0)
        \\    switch (n) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\5
        \\empty
        \\ok struct {}
        \\e
        \\0
        \\105
        \\none
        \\
    );
}

test "e2e: switch payload capture uses as binding" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const ParseError = error{Empty}
        \\fn parse(text: []const u8) Result(i32, ParseError) {
        \\    if (text.len == 0) {
        \\        return .{ .err = .Empty }
        \\    }
        \\    return .{ .ok = 42 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const good: Result(i32, ParseError) = parse("ok")
        \\    const v: i32 = switch (good) {
        \\        .ok as value => value,
        \\        .err as _ => 0,
        \\    }
        \\    std.io.println(v)
        \\    const bad: Result(i32, ParseError) = parse("")
        \\    const z: i32 = switch (bad) {
        \\        .ok as _ => 0,
        \\        .err as _ => 9,
        \\    }
        \\    std.io.println(z)
        \\    const o: Optional(i32) = .{ .some = 7 }
        \\    const x: i32 = switch (o) {
        \\        .some as inner => inner,
        \\        .none => 0,
        \\    }
        \\    std.io.println(x)
        \\    switch (o) {
        \\        .some as ignored => std.io.println(ignored),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\9
        \\7
        \\7
        \\
    );

    const messy =
        \\const E = error{A}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, E) = .{ .ok = 1 }
        \\    const v: i32 = switch (r) { .ok as v=>v, .err as _=>0 }
        \\    std.io.println(v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, messy);
    const f = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "main.klang" });
    defer gpa.free(f.stdout);
    defer gpa.free(f.stderr);
    try expectExit(f, 0);
    try std.testing.expectEqualStrings("", f.stderr);
    const formatted = try tmp.dir.readFileAlloc(io, "main.klang", arena, .limited(1 << 20));
    try expectContains(formatted, ".ok as v => v");
    try expectContains(formatted, ".err as _ => 0");
    try std.testing.expect(std.mem.indexOf(u8, formatted, "|") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, error{A}) = .{ .ok = 1 }
        \\    const v: i32 = switch (r) {
        \\        .ok => |v| v,
        \\        .err => |e| 0,
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "switch payload capture uses 'as name =>' syntax, not '|name|'");
}

test "e2e: run for loops over array slice string range" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [4]i32 = .{ 10, 20, 30, 40 }
        \\    var total: i32 = 0
        \\    for arr as item: i32, idx: usize {
        \\        if (idx == 1) {
        \\            continue
        \\        }
        \\        if (idx == 3) {
        \\            break
        \\        }
        \\        total += item
        \\    }
        \\    std.io.println(total)
        \\    var s: []i32 = arr[0..]
        \\    var sum: i32 = 0
        \\    for s as v: i32 {
        \\        sum += v
        \\    }
        \\    std.io.println(sum)
        \\    var n: usize = 0
        \\    for 0..5 as i: usize {
        \\        if (i == 2) {
        \\            continue
        \\        }
        \\        if (i == 4) {
        \\            break
        \\        }
        \\        n += 1
        \\    }
        \\    std.io.println(n)
        \\    const str: []const u8 = "abc"
        \\    var cnt: i32 = 0
        \\    for str as c: u8, idx: usize {
        \\        if (c == 98) {
        \\            cnt += 10
        \\        }
        \\        cnt += 1
        \\    }
        \\    std.io.println(cnt)
        \\    var grid: i32 = 0
        \\    for 0..2 as i: usize {
        \\        for 0..2 as j: usize {
        \\            grid += 1
        \\        }
        \\    }
        \\    std.io.println(grid)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\40
        \\100
        \\3
        \\13
        \\4
        \\
    );
}

test "e2e: for over array slice string and integer range" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [3]i32 = .{ 4, 5, 6 }
        \\    for arr as item: i32, idx: usize {
        \\        std.io.println(item)
        \\        std.io.println(idx)
        \\    }
        \\    var sl: []i32 = arr[0..]
        \\    for sl as v: i32 {
        \\        std.io.println(v)
        \\    }
        \\    const text: []const u8 = "hi"
        \\    for text as b: u8, idx: usize {
        \\        std.io.println(b)
        \\        std.io.println(idx)
        \\    }
        \\    for "ab" as b: u8 {
        \\        std.io.println(b)
        \\    }
        \\    for 2..5 as n: i32 {
        \\        std.io.println(n)
        \\    }
        \\    for 0..3 as n: usize, idx: usize {
        \\        std.io.println(n)
        \\        std.io.println(idx)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\4
        \\0
        \\5
        \\1
        \\6
        \\2
        \\4
        \\5
        \\6
        \\104
        \\0
        \\105
        \\1
        \\97
        \\98
        \\2
        \\3
        \\4
        \\0
        \\0
        \\1
        \\1
        \\2
        \\2
        \\
    );
}

test "e2e: reject for over custom type interface and std.iter iterator" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\const Counter = struct {
        \\    limit: i32,
        \\}
        \\const CounterIter = struct {
        \\    cur: i32,
        \\    limit: i32,
        \\}
        \\fn (self: *Counter) iterate() CounterIter {
        \\    return .{ .cur = 0, .limit = self.limit }
        \\}
        \\fn (self: *CounterIter) next() Optional(i32) {
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var c: Counter = .{ .limit = 3 }
        \\    for c as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Counter' is not a builtin iterable");

    try expectBuildError(arena, &tmp,
        \\interface Iterable(comptime Tag: type) {
        \\    type Iter
        \\    fn iterate(self: *const Self) Self.Iter
        \\}
        \\const RangeIter = struct {
        \\    n: i32,
        \\}
        \\const Range = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Range) iterate() RangeIter {
        \\    return RangeIter{ .n = 0 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var r: Range = Range{ .n = 0 }
        \\    const it: Iterable(i32) = Iterable(i32).from(Range, &r)
        \\    for it as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "is not a builtin iterable");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i32 = .{ 1, 2, 3 }
        \\    var it : std.iter.iterator = std.iter.filter(nums, fn(x: i32) bool { return x > 1 })
        \\    for it as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "is not a builtin iterable");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i32 = 0
        \\    const b: i64 = 5
        \\    for a..b as item: i64 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "range bounds must have the same integer type");
}

test "e2e: if else and else if statements" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn log(v: i32) struct {} {
        \\    std.io.println(v)
        \\}
        \\fn classify(n: i32) struct {} {
        \\    if (n < 0) {
        \\        defer log(100)
        \\        log(-1)
        \\    } else if (n == 0) {
        \\        log(0)
        \\    } else {
        \\        log(1)
        \\    }
        \\}
        \\fn pick(n: i32) i32 {
        \\    if (n > 0) {
        \\        return 10
        \\    }
        \\    return 20
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    classify(-5)
        \\    classify(0)
        \\    classify(7)
        \\    std.io.println(pick(3))
        \\    std.io.println(pick(0))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "-1\n100\n0\n1\n10\n20\n");
}

test "e2e: reject if expression in value position" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = if (true) 1 else 2
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn pick() i32 {
        \\    return if (true) 1 else 2
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(pick())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn id(x: i32) i32 {
        \\    return x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const y: i32 = id(if (true) 1 else 2)
        \\    std.io.println(y)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const y: i32 = 1 + if (true) 2 else 3
        \\    std.io.println(y)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ if (true) 1 else 2, 3 }
        \\    std.io.println(a[0])
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 0
        \\    x = if (true) 1 else 2
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = if (true) { 1 } else { 2 }
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    if (true) return .{ .ok = .{} }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected block after if condition");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    if (1) {
        \\        std.io.println("bad")
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if condition must be bool");
}

test "e2e: run defer with switch return and loop break" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const E = error{Fail}
        \\fn log(x: i32) struct {} {
        \\    std.io.println(x)
        \\}
        \\fn fail(v: i32) Result(i32, E) {
        \\    if (v == 0) {
        \\        return .{ .err = .Fail }
        \\    }
        \\    return .{ .ok = v }
        \\}
        \\fn run(v: i32) i32 {
        \\    defer log(1)
        \\    const r: Result(i32, E) = fail(v)
        \\    const x: i32 = switch (r) {
        \\        .ok as okv => okv,
        \\        .err as e => return 9,
        \\    }
        \\    defer log(2)
        \\    return x + 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(run(5))
        \\    std.io.println(run(0))
        \\    for 0..3 as i: usize {
        \\        defer log(10)
        \\        if (i == 1) {
        \\            break
        \\        }
        \\        std.io.println(i)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\2
        \\1
        \\6
        \\1
        \\9
        \\0
        \\10
        \\10
        \\
    );
}

test "e2e: build errors for milestone 3 semantics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1 }
        \\    const v: i32 = p.y
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Point' has no field 'y'");

    try expectBuildError(arena, &tmp,
        \\const E = error{A, B}
        \\fn f(e: E) i32 {
        \\    return switch (e) {
        \\        .A => 1,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "non-exhaustive switch: missing '.B'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    break
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "break outside loop");

    try expectBuildError(arena, &tmp,
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1 }
        \\    p.x = 2
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot assign to immutable target");

    try expectBuildError(arena, &tmp,
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn (self: *Point) bump() struct {} {
        \\    self.x += 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1 }
        \\    p.bump()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot take address of immutable receiver");

    try expectBuildError(arena, &tmp,
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1 }
        \\    const arr: [2]i32 = .{ 1, 2 }
        \\    for arr as item: u8 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "for binding type 'u8' does not match element type 'i32'");
}

test "e2e: build errors for milestone 3 types and switch" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\const Node = struct {
        \\    next: Node,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "recursive struct 'Node' must contain a pointer");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [2]i32 = .{ 1, 2, 3 }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "array literal expects 2 element(s), found 3");

    try expectBuildError(arena, &tmp,
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1 }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "struct 'Point' expects 2 field(s), found 1");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b: bool = true
        \\    switch (b) {
        \\        else => std.io.println("x"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "switch is not supported on type 'bool'");

    try expectBuildError(arena, &tmp,
        \\const E = error{A}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const e: E = .Nope
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown error tag 'Nope'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    const p: *const i32 = &x
        \\    *p = 2
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot assign to immutable target");
}

test "e2e: fmt milestone 3 syntax idempotent and runnable" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point=struct{x:i32,y:i32}
        \\const E=error{A,B}
        \\fn(self:*Point)shift(dx:i32)struct {}{self.x+=dx}
        \\fn main()Result(struct {}, ProcessError) {
        \\var p:Point=.{.x=1,.y=2}
        \\p.shift(3)
        \\const arr:[2]i32=.{1,2}
        \\var s:[]i32=arr[0..]
        \\const ptr:*i32=&s[0]
        \\*ptr=5
        \\const r:Result(i32,E)=.{.ok=1}
        \\const v:i32=switch(r){.ok as x => x,.err as e => switch(e){.A=>0,.B=>1}}
        \\for arr as item:i32,idx:usize{if(item==1){continue}}
        \\for 0..3 as i:usize{std.io.println(i)}
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);

    const w = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "main.klang" });
    defer gpa.free(w.stdout);
    defer gpa.free(w.stderr);
    try expectExit(w, 0);
    try std.testing.expectEqualStrings("", w.stderr);

    const d = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "main.klang" });
    defer gpa.free(d.stdout);
    defer gpa.free(d.stderr);
    try expectExit(d, 0);
    try std.testing.expectEqualStrings("", d.stdout);
    try std.testing.expectEqualStrings("", d.stderr);

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("0\n1\n2\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: build emits struct slice and result IR" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\const E = error{Bad}
        \\fn make() Result(Point, E) {
        \\    return .{ .ok = .{ .x = 1, .y = 2 } }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1, .y = 2 }
        \\    const arr: [2]i32 = .{ p.x, p.y }
        \\    const s: []i32 = arr[0..]
        \\    const r: Result(Point, E) = make()
        \\    std.io.println(s.len)
        \\    switch (r) {
        \\        .ok as pt => std.io.println(pt.x),
        \\        .err as e => std.io.println("bad"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);

    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "%struct.Point = type { i32, i32 }");
    try expectContains(ir, "%klang.slice = type { ptr, i64 }");
    try expectContains(ir, "getelementptr %struct.Point");
    try expectContains(ir, "icmp eq i8");
}

test "e2e: run struct with slice field optional pointer and struct payload" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\const Node = struct {
        \\    value: i32,
        \\    next: Optional(*Node),
        \\}
        \\const Holder = struct {
        \\    items: []i32,
        \\    count: usize,
        \\}
        \\const E = error{Bad}
        \\fn make(v: i32) Result(Point, E) {
        \\    if (v == 0) {
        \\        return .{ .err = .Bad }
        \\    }
        \\    return .{ .ok = .{ .x = v, .y = v + 1 } }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var tail: Node = .{ .value = 2, .next = .{ .none } }
        \\    var head: Node = .{ .value = 1, .next = .{ .some = &tail } }
        \\    const nv: i32 = switch (head.next) {
        \\        .some as p => p.value,
        \\        .none => 0,
        \\    }
        \\    std.io.println(nv)
        \\    var arr: [2]i32 = .{ 7, 8 }
        \\    const h: Holder = .{ .items = arr[0..], .count = 2 }
        \\    std.io.println(h.items[0])
        \\    std.io.println(h.count)
        \\    const r: Result(Point, E) = make(9)
        \\    const px: i32 = switch (r) {
        \\        .ok as p => p.x,
        \\        .err as e => 0,
        \\    }
        \\    std.io.println(px)
        \\    const r2: Result(Point, E) = make(0)
        \\    switch (r2) {
        \\        .ok as p => std.io.println(p.x),
        \\        .err as e => switch (e) {
        \\            .Bad => std.io.println("bad"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\2
        \\7
        \\2
        \\9
        \\bad
        \\
    );
}

test "e2e: run interfaces vtable and dynamic dispatch" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Reader {
        \\    fn read(self: *Self, buf: []u8) Result(usize, ReadError)
        \\    fn close(self: *Self) struct {}
        \\}
        \\interface Value {
        \\    fn get(self: Self) i32
        \\}
        \\interface ConstReader {
        \\    fn peek(self: *const Self) i32
        \\}
        \\const ReadError = error{IoFailed}
        \\const File = struct {
        \\    fd: i32,
        \\    closed: bool,
        \\}
        \\fn (self: *File) read(buf: []u8) Result(usize, ReadError) {
        \\    if (self.closed) {
        \\        return .{ .err = .IoFailed }
        \\    }
        \\    buf[0] = 65
        \\    return .{ .ok = 1 }
        \\}
        \\fn (self: *File) close() struct {} {
        \\    self.closed = true
        \\}
        \\const MemoryReader = struct {
        \\    data: []const u8,
        \\    pos: usize,
        \\}
        \\fn (self: *MemoryReader) read(buf: []u8) Result(usize, ReadError) {
        \\    if (self.pos >= self.data.len) {
        \\        return .{ .ok = 0 }
        \\    }
        \\    buf[0] = self.data[self.pos]
        \\    self.pos += 1
        \\    return .{ .ok = 1 }
        \\}
        \\fn (self: *MemoryReader) close() struct {} {
        \\    self.pos = 0
        \\}
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn (self: Point) get() i32 {
        \\    return self.x
        \\}
        \\const Box = struct {
        \\    x: i32,
        \\}
        \\fn (self: *const Box) peek() i32 {
        \\    return self.x
        \\}
        \\fn readOne(r: Reader) i32 {
        \\    var buf: [1]u8 = .{ 0 }
        \\    const res: Result(usize, ReadError) = r.read(buf[0..])
        \\    const n: usize = switch (res) {
        \\        .ok as v => v,
        \\        .err as e => 0,
        \\    }
        \\    if (n == 1) {
        \\        return 1
        \\    }
        \\    return 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var f: File = .{ .fd = 3, .closed = false }
        \\    const r1: Reader = Reader.from(File, &f)
        \\    std.io.println(readOne(r1))
        \\    r1.close()
        \\    std.io.println(readOne(r1))
        \\    var m: MemoryReader = .{ .data = "hi", .pos = 0 }
        \\    const r2: Reader = Reader.from(MemoryReader, &m)
        \\    std.io.println(readOne(r2))
        \\    std.io.println(readOne(r2))
        \\    std.io.println(readOne(r2))
        \\    var p: Point = .{ .x = 7 }
        \\    const v: Value = Value.from(Point, &p)
        \\    std.io.println(v.get())
        \\    const b: Box = .{ .x = 9 }
        \\    const cr: ConstReader = ConstReader.from(Box, &b)
        \\    std.io.println(cr.peek())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("1\n0\n1\n1\n0\n7\n9\n", try normalizeNewlines(arena, res.stdout));

    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "%klang.iface.Reader = type { ptr, ptr }");
    try expectContains(ir, "%klang.vtable.Reader = type { ptr, ptr }");
    try expectContains(ir, "@klang_vtable_Reader_0");
    try expectContains(ir, "getelementptr %klang.vtable.Reader");
    try expectContains(ir, "load ptr, ptr");
}

test "e2e: run integer conversions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Result(i64, CastError) = i64.from(42)
        \\    const av: i64 = switch (a) {
        \\        .ok as v => v,
        \\        .err as e => -1,
        \\    }
        \\    std.io.println(av)
        \\    const b: Result(u8, CastError) = u8.from(300)
        \\    const bv: u8 = switch (b) {
        \\        .ok as v => v,
        \\        .err as e => 99,
        \\    }
        \\    std.io.println(bv)
        \\    const c: Result(u8, CastError) = u8.from(200)
        \\    const cv: u8 = switch (c) {
        \\        .ok as v => v,
        \\        .err as e => 99,
        \\    }
        \\    std.io.println(cv)
        \\    const d: Result(i8, CastError) = i8.from(-129)
        \\    const dv: i8 = switch (d) {
        \\        .ok as v => v,
        \\        .err as e => -99,
        \\    }
        \\    std.io.println(dv)
        \\    const e: Result(u8, CastError) = u8.from(-1)
        \\    const ev: u8 = switch (e) {
        \\        .ok as v => v,
        \\        .err as e2 => 77,
        \\    }
        \\    std.io.println(ev)
        \\    const tr: u8 = u8.truncate(300)
        \\    std.io.println(tr)
        \\    const w: u8 = u8.wrap(-1)
        \\    std.io.println(w)
        \\    const src32: i32 = 7
        \\    const bc: u32 = u32.bitCast(src32)
        \\    std.io.println(bc)
        \\    const neg: i64 = -5
        \\    const s: Result(u64, CastError) = u64.from(neg)
        \\    const sv: u64 = switch (s) {
        \\        .ok as v => v,
        \\        .err as e3 => 555,
        \\    }
        \\    std.io.println(sv)
        \\    const small: i8 = -5
        \\    const wide: Result(i64, CastError) = i64.from(small)
        \\    const widev: i64 = switch (wide) {
        \\        .ok as v => v,
        \\        .err as e4 => 0,
        \\    }
        \\    std.io.println(widev)
        \\    const u: u8 = 200
        \\    const s8: Result(i8, CastError) = i8.from(u)
        \\    const s8v: i8 = switch (s8) {
        \\        .ok as v => v,
        \\        .err as e5 => -7,
        \\    }
        \\    std.io.println(s8v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\99
        \\200
        \\-99
        \\77
        \\44
        \\255
        \\7
        \\555
        \\-5
        \\-7
        \\
    );
}

test "e2e: build errors for milestone 4 interfaces and conversions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\interface Reader {
        \\    fn read(self: *Self) i32
        \\}
        \\const NotAReader = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var v: NotAReader = .{ .x = 1 }
        \\    const r: Reader = Reader.from(NotAReader, &v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "does not satisfy interface 'Reader'");

    try expectBuildError(arena, &tmp,
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\fn (self: i32) gt(other: i64) bool {
        \\    return true
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: i32 = 1
        \\    const o: Ordered = Ordered.from(i32, &a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "does not satisfy interface 'Ordered'");

    try expectBuildError(arena, &tmp,
        \\interface Reader {
        \\    fn read(self: *Self) i32
        \\}
        \\const File = struct {
        \\    x: i32,
        \\}
        \\fn (self: *File) read() i32 {
        \\    return self.x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f: File = .{ .x = 1 }
        \\    const r: Reader = Reader.from(File, &f)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "requires a mutable pointer to 'File'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i16 = 1
        \\    const y: i64 = i64.truncate(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "truncate target type must be narrower than source");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    const y: i64 = i64.bitCast(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "bitCast requires same bit width");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const y: i64 = i64.truncate(true)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type conversion requires an integer argument, found 'bool'");

    try expectBuildError(arena, &tmp,
        \\const A = struct {
        \\    x: i32,
        \\}
        \\fn (self: *A) f() i32 {
        \\    return 1
        \\}
        \\fn (self: *A) f() i32 {
        \\    return 2
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "duplicate function 'f' for the same receiver type");
}

test "e2e: fmt milestone 4 interface and conversions idempotent and runnable" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Getter{fn get(self:Self)i32}
        \\const Point=struct{x:i32}
        \\fn(self:Point)get()i32{return self.x}
        \\fn main()Result(struct {}, ProcessError) {
        \\var p:Point=.{.x=7}
        \\const g:Getter=Getter.from(Point,&p)
        \\const r:Result(u8,CastError)=u8.from(300)
        \\const v:u8=switch(r){.ok as x => x,.err as e => u8.wrap(9)}
        \\std.io.println(g.get())
        \\std.io.println(v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);

    const w = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "main.klang" });
    defer gpa.free(w.stdout);
    defer gpa.free(w.stderr);
    try expectExit(w, 0);
    try std.testing.expectEqualStrings("", w.stderr);

    const d = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "main.klang" });
    defer gpa.free(d.stdout);
    defer gpa.free(d.stderr);
    try expectExit(d, 0);
    try std.testing.expectEqualStrings("", d.stdout);
    try std.testing.expectEqualStrings("", d.stderr);

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("7\n9\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: run generic functions static dispatch and if statements" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\fn (self: i32) gt(other: i32) bool {
        \\    return self > other
        \\}
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn (self: Point) gt(other: Point) bool {
        \\    return self.x > other.x
        \\}
        \\fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn max3(comptime T: type where T: Ordered, a: T, b: T, c: T) T {
        \\    return max(T, max(T, a, b), c)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(max(i32, 3, 7))
        \\    std.io.println(max(i32, 9, 2))
        \\    const p1: Point = .{ .x = 1 }
        \\    const p2: Point = .{ .x = 5 }
        \\    const m: Point = max(Point, p1, p2)
        \\    std.io.println(m.x)
        \\    std.io.println(max3(i32, 4, 8, 2))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("7\n9\n5\n8\n", try normalizeNewlines(arena, res.stdout));

    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "@max__mono_");
    try expectContains(ir, "@gt__");
}

test "e2e: build errors for milestone 5 generics and if statements" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\const Plain = struct {
        \\    x: i32,
        \\}
        \\fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Plain = .{ .x = 1 }
        \\    const m: Plain = max(Plain, a, a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Plain' does not satisfy interface 'Ordered': missing or mismatched method 'gt'");

    try expectBuildError(arena, &tmp,
        \\fn identity(comptime T: type, a: T) T {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = identity(Missing, 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown type 'Missing'");

    try expectBuildError(arena, &tmp,
        \\fn max(comptime T: type, a: T, b: T) T {
        \\    if (a > b) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = max(i32, 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "generic function 'max' expects 2 argument(s), found 1");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = if (true) 1 else "no"
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if is a statement and cannot be used as an expression");

    try expectBuildError(arena, &tmp,
        \\fn main(comptime T: type) struct {} {
        \\}
        \\
    , "main cannot be generic");
}

test "e2e: fmt milestone 5 generics and if statement idempotent and runnable" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Ordered{fn gt(self:Self,other:Self)bool}
        \\fn(self:i32)gt(other:i32)bool{return self>other}
        \\fn max(comptime T:type where T:Ordered,a:T,b:T)T{if(a.gt(b)){return a} return b}
        \\fn main()Result(struct {}, ProcessError) {
        \\std.io.println(max(i32,3,7))
        \\std.io.println(max(i32,9,2))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);

    const w = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "main.klang" });
    defer gpa.free(w.stdout);
    defer gpa.free(w.stderr);
    try expectExit(w, 0);
    try std.testing.expectEqualStrings("", w.stderr);

    const d = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "main.klang" });
    defer gpa.free(d.stdout);
    defer gpa.free(d.stderr);
    try expectExit(d, 0);
    try std.testing.expectEqualStrings("", d.stdout);
    try std.testing.expectEqualStrings("", d.stderr);

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("7\n9\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: run multi-file module with pub visibility" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const util_src =
        \\pub fn helper(x: i32) i32 {
        \\    return x * 2
        \\}
        \\fn privateHelper(x: i32) i32 {
        \\    return x + 1
        \\}
        \\pub fn callPrivate(x: i32) i32 {
        \\    return privateHelper(x)
        \\}
        \\pub const Point = struct {
        \\    pub x: i32,
        \\}
        \\pub fn (self: *Point) bump(dx: i32) struct {} {
        \\    self.x += dx
        \\}
        \\pub interface Adder {
        \\    fn add(self: *Self, v: i32) i32
        \\}
        \\pub fn (self: *Point) add(v: i32) i32 {
        \\    self.x += v
        \\    return self.x
        \\}
        \\pub interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\pub fn (self: i32) gt(other: i32) bool {
        \\    return self > other
        \\}
        \\pub fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\
    ;
    const main_src =
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(util.helper(21))
        \\    std.io.println(util.callPrivate(41))
        \\    var p: util.Point = .{ .x = 1 }
        \\    p.bump(4)
        \\    std.io.println(p.x)
        \\    const a: util.Adder = util.Adder.from(util.Point, &p)
        \\    std.io.println(a.add(5))
        \\    std.io.println(util.max(i32, 3, 7))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "util.klang", .data = util_src });
    try writeProject(&tmp, main_src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("42\n42\n5\n10\n7\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: build errors for private cross-file declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const util_src =
        \\fn secret() i32 {
        \\    return 1
        \\}
        \\const Secret = struct {
        \\    x: i32,
        \\}
        \\pub const Box = struct {
        \\    pub x: i32,
        \\}
        \\fn (self: *Box) hidden() i32 {
        \\    return self.x
        \\}
        \\pub fn helper() i32 {
        \\    return 1
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "util.klang", .data = util_src });

    try expectBuildError(arena, &tmp,
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(util.secret())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "function 'secret' is private to its file");

    try expectBuildError(arena, &tmp,
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    const s: util.Secret = .{ .x = 1 }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Secret' is private to its file");

    try expectBuildError(arena, &tmp,
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    var b: util.Box = .{ .x = 1 }
        \\    std.io.println(b.hidden())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "function 'hidden' is private to its file");

    try expectBuildError(arena, &tmp,
        \\fn helper() i32 {
        \\    return 2
        \\}
        \\fn helper() i32 {
        \\    return 3
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(helper())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "duplicate function 'helper'");
}

test "e2e: test command includes module pub declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const util_src =
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    ;
    const main_src =
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(util.twice(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    const test_src =
        \\from self import util as util
        \\test "twice" {
        \\    std.io.println(util.twice(21))
        \\    return .{}
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "util.klang", .data = util_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "util_test.klang", .data = test_src });
    try writeProject(&tmp, main_src);

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("running 1 tests\n42\ntest \"twice\" ... ok\n1 passed, 0 failed\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: run custom iterator methods with while and reject for" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Counter = struct {
        \\    limit: i32,
        \\}
        \\const CounterIter = struct {
        \\    cur: i32,
        \\    limit: i32,
        \\}
        \\fn (self: *Counter) iterate() CounterIter {
        \\    return .{ .cur = 0, .limit = self.limit }
        \\}
        \\fn (self: *CounterIter) next() Optional(i32) {
        \\    if (self.cur >= self.limit) {
        \\        return .{ .none }
        \\    }
        \\    const v: i32 = self.cur
        \\    self.cur += 1
        \\    return .{ .some = v }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var c: Counter = .{ .limit = 3 }
        \\    var it: CounterIter = c.iterate()
        \\    var idx: usize = 0
        \\    while (true) {
        \\        switch (it.next()) {
        \\            .some as item => {
        \\                std.io.println(item)
        \\                std.io.println(idx)
        \\                idx += 1
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    var it2: CounterIter = c.iterate()
        \\    while (true) {
        \\        switch (it2.next()) {
        \\            .some as item => {
        \\                if (item == 1) {
        \\                    continue
        \\                }
        \\                if (item == 2) {
        \\                    break
        \\                }
        \\                std.io.println(item)
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "0\n0\n1\n1\n2\n2\n0\n");

    try expectBuildError(arena, &tmp,
        \\const Counter = struct {
        \\    limit: i32,
        \\}
        \\const CounterIter = struct {
        \\    cur: i32,
        \\    limit: i32,
        \\}
        \\fn (self: *Counter) iterate() CounterIter {
        \\    return .{ .cur = 0, .limit = self.limit }
        \\}
        \\fn (self: *CounterIter) next() Optional(i32) {
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var c: Counter = .{ .limit = 3 }
        \\    for c as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Counter' is not a builtin iterable");
}

test "e2e: build errors for for over custom iterator types" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\const X = struct {
        \\    a: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: X = .{ .a = 1 }
        \\    for x as item: i32 {
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'X' is not a builtin iterable");

    try expectBuildError(arena, &tmp,
        \\const X = struct {
        \\    a: i32,
        \\}
        \\const I = struct {
        \\    b: i32,
        \\}
        \\fn (self: *X) iterate() I {
        \\    return .{ .b = 0 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: X = .{ .a = 1 }
        \\    for x as item: i32 {
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'X' is not a builtin iterable");

    try expectBuildError(arena, &tmp,
        \\const X = struct {
        \\    a: i32,
        \\}
        \\const I = struct {
        \\    b: i32,
        \\}
        \\fn (self: *X) iterate() I {
        \\    return .{ .b = 0 }
        \\}
        \\fn (self: *I) next() i32 {
        \\    return 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: X = .{ .a = 1 }
        \\    for x as item: i32 {
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'X' is not a builtin iterable");

    try expectBuildError(arena, &tmp,
        \\const X = struct {
        \\    a: i32,
        \\}
        \\const I = struct {
        \\    b: i32,
        \\}
        \\fn (self: *X) iterate() I {
        \\    return .{ .b = 0 }
        \\}
        \\fn (self: *I) next() Optional(i32) {
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: X = .{ .a = 1 }
        \\    for x as item: u8 {
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'X' is not a builtin iterable");
}

test "e2e: run subpackage imports and pub declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");
    try tmp.dir.createDirPath(io, "tcp");

    const mod_src = "module github.com/user1/pkgrun\nversion v1.0.0\n";
    const util_src =
        \\pub fn double(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    ;
    const http_src =
        \\from self import net/util as util
        \\from self import tcp/calc as calc
        \\pub fn helper(x: i32) i32 {
        \\    return util.double(x)
        \\}
        \\pub fn combined(x: i32) i32 {
        \\    return util.double(x) + calc.triple(x)
        \\}
        \\pub const Point = struct {
        \\    pub x: i32,
        \\}
        \\pub fn (self: *Point) bump(dx: i32) struct {} {
        \\    self.x += dx
        \\}
        \\pub interface Adder {
        \\    fn add(self: *Self, v: i32) i32
        \\}
        \\pub fn (self: *Point) add(v: i32) i32 {
        \\    self.x += v
        \\    return self.x
        \\}
        \\pub interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\pub fn (self: i32) gt(other: i32) bool {
        \\    return self > other
        \\}
        \\pub fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\
    ;
    const calc_src =
        \\pub fn triple(x: i32) i32 {
        \\    return x * 3
        \\}
        \\
    ;
    const main_src =
        \\from self import net/http as http
        \\from self import tcp/calc as tcp
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.helper(21))
        \\    std.io.println(http.combined(4))
        \\    std.io.println(tcp.triple(3))
        \\    var p: http.Point = http.Point{ .x = 1 }
        \\    p.bump(4)
        \\    std.io.println(p.x)
        \\    const g: http.Adder = http.Adder.from(http.Point, &p)
        \\    std.io.println(g.add(5))
        \\    std.io.println(http.max(i32, 3, 7))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = mod_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "net/util.klang", .data = util_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = http_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "tcp/calc.klang", .data = calc_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = main_src });

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("42\n20\n9\n5\n10\n7\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: import paths allow keyword and digit segments" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");
    try tmp.dir.createDirPath(io, "for");

    const mod_src = "module github.com/1user/for\nversion v1.0.0\n";
    const http_src =
        \\pub fn answer() i32 {
        \\    return 42
        \\}
        \\
    ;
    const extra_src =
        \\pub fn extra() i32 {
        \\    return 1
        \\}
        \\
    ;
    const main_src =
        \\from self import net/http as http
        \\from self import for/1net as f
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.answer())
        \\    std.io.println(f.extra())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = mod_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = http_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "for/1net.klang", .data = extra_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = main_src });

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("42\n1\n", try normalizeNewlines(arena, res.stdout));

    var neg_tmp = std.testing.tmpDir(.{});
    defer neg_tmp.cleanup();
    try expectBuildError(arena, &neg_tmp,
        \\import "github.com/user1/http"
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'import' declarations were replaced by 'from <module> import <file> as <alias>'");
}

test "e2e: build errors for subpackage private declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");

    const mod_src = hello_mod;
    const http_src =
        \\fn secret() i32 {
        \\    return 1
        \\}
        \\const Hidden = struct {
        \\    x: i32,
        \\}
        \\pub const Box = struct {
        \\    pub x: i32,
        \\}
        \\fn (self: *Box) hidden() i32 {
        \\    return self.x
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = mod_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = http_src });

    try expectBuildError(arena, &tmp,
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.secret())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "function 'secret' is private to its file");

    try expectBuildError(arena, &tmp,
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    const h: http.Hidden = .{ .x = 1 }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Hidden' is private to its file");

    try expectBuildError(arena, &tmp,
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    var b: http.Box = .{ .x = 1 }
        \\    std.io.println(b.hidden())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "function 'hidden' is private to its file");

    try expectBuildError(arena, &tmp,
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = http.missing
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown declaration 'http.missing'");
}

test "e2e: build errors for subpackage import resolution" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\from self import missing as missing
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"build"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, "file 'missing.klang' not found in module 'github.com/klang-lang/examples/myapp'");
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, "net");
        try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = "pub fn a() i32 {\n    return 1\n}\n" });
        try writeProject(&tmp,
            \\from self import net/http as http
            \\from self import net/http as http
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"build"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, "import alias 'http' is already used");
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\from github.com/klang-lang/examples/myapp import util as util
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"build"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, "unknown module 'github.com/klang-lang/examples/myapp'");
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, "net");
        try tmp.dir.createDirPath(io, "tcp");
        try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = "module github.com/user1/cyclepkg\nversion v1.0.0\n" });
        try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = "from self import tcp/tcp as tcp\npub fn a() i32 {\n    return 1\n}\n" });
        try tmp.dir.writeFile(io, .{ .sub_path = "tcp/tcp.klang", .data = "from self import net/http as http\npub fn b() i32 {\n    return 2\n}\n" });
        try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n" });
        const res = try runKlang(arena, tmp.dir, &.{"build"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, "circular import dependency: net/http.klang -> tcp/tcp.klang -> net/http.klang");
    }
}

test "e2e: same-module explicit from-import and alias constraints" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "util.klang",
        \\pub fn helper(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    );
    try writeNested(tmp.dir, "other.klang",
        \\pub fn x() i32 {
        \\    return 1
        \\}
        \\
    );

    try writeNested(tmp.dir, "main.klang",
        \\from self import util as u
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(u.helper(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("42\n", try normalizeNewlines(arena, res.stdout));

    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(util.helper(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "undefined identifier 'util'");

    try writeNested(tmp.dir, "main.klang",
        \\from self import main as m
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "file 'main.klang' cannot import itself");

    try writeNested(tmp.dir, "main.klang",
        \\from self import other as helper
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(helper.x())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "import alias 'helper' conflicts with pub declaration in util.klang");

    var mod_tmp = std.testing.tmpDir(.{});
    defer mod_tmp.cleanup();
    try writeNested(mod_tmp.dir, "klang.mod",
        \\module github.com/klang-lang/examples/myapp
        \\version v1.0.0
        \\alias (
        \\    h1 = github.com/user1/http v1.2.3
        \\)
        \\
    );
    try writeNested(mod_tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n");
    const mod_res = try runKlang(arena, mod_tmp.dir, &.{"build"});
    defer gpa.free(mod_res.stdout);
    defer gpa.free(mod_res.stderr);
    try expectExit(mod_res, 1);
    try expectContains(mod_res.stderr, "'alias' blocks are not supported in klang.mod; use 'require <module> <version> as <alias>'");
}

test "e2e: multi-version imports isolate types at compile time" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/point/v1.0.0/klang.mod",
        \\module github.com/user1/point
        \\version v1.0.0
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/point/v1.0.0/point.klang",
        \\pub const Point = struct {
        \\    pub x: i32,
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/point/v2.0.0/klang.mod",
        \\module github.com/user1/point
        \\version v2.0.0
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/point/v2.0.0/point.klang",
        \\pub const Point = struct {
        \\    pub x: i32,
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/point v1.0.0
        \\    github.com/user1/point v2.0.0 as point2
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/point import point as p1
        \\from point2 import point as p2
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: p1.Point = p1.Point{ .x = 1 }
        \\    const b: p2.Point = p2.Point{ .x = 2 }
        \\    std.io.println(a.x + b.x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("3\n", try normalizeNewlines(arena, res.stdout));

    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/point import point as p1
        \\from point2 import point as p2
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: p1.Point = p1.Point{ .x = 1 }
        \\    const b: p2.Point = a
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const bad = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(bad.stdout);
    defer gpa.free(bad.stderr);
    try expectExit(bad, 1);
    try expectContains(bad.stderr, "expected type");
}

test "e2e: cross-module circular dependency diagnostic" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/a/v1.0.0/klang.mod",
        \\module github.com/user1/a
        \\version v1.0.0
        \\require (
        \\    github.com/user1/b v1.0.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/a/v1.0.0/a.klang",
        \\from github.com/user1/b import b as b
        \\pub fn fa() i32 {
        \\    return 1
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/klang.mod",
        \\module github.com/user1/b
        \\version v1.0.0
        \\require (
        \\    github.com/user1/a v1.0.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/b.klang",
        \\from github.com/user1/a import a as a
        \\pub fn fb() i32 {
        \\    return 2
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/a v1.0.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/a import a as a
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(a.fa())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "circular module dependency: github.com/user1/a -> github.com/user1/b -> github.com/user1/a");
}

test "e2e: test command includes subpackage pub declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");

    const mod_src = "module github.com/user1/testpkg\nversion v1.0.0\n";
    const http_src =
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    ;
    const main_src =
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.twice(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    const test_src =
        \\from self import net/http as http
        \\test "twice" {
        \\    std.io.println(http.twice(21))
        \\    return .{}
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = mod_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = http_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = main_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "util_test.klang", .data = test_src });

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("running 1 tests\n42\ntest \"twice\" ... ok\n1 passed, 0 failed\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: fmt subpackage imports idempotent and runnable" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");
    try tmp.dir.createDirPath(io, "tcp");

    const mod_src = "module github.com/user1/fmtpkg\nversion v1.0.0\n";
    const http_src =
        \\pub fn answer() i32 {
        \\    return 42
        \\}
        \\
    ;
    const tcp_src =
        \\pub fn two() i32 {
        \\    return 2
        \\}
        \\
    ;
    const main_src =
        \\from self import tcp/t as tcp
        \\from   self import net/http as http
        \\fn main()Result(struct {}, ProcessError) {
        \\std.io.println(http.answer()+tcp.two())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = mod_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "net/http.klang", .data = http_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "tcp/t.klang", .data = tcp_src });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = main_src });

    const w = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "main.klang" });
    defer gpa.free(w.stdout);
    defer gpa.free(w.stderr);
    try expectExit(w, 0);
    try std.testing.expectEqualStrings("", w.stderr);

    const formatted = try tmp.dir.readFileAlloc(io, "main.klang", arena, .limited(1 << 20));
    try expectContains(formatted, "from self import tcp/t as tcp\nfrom self import net/http as http\n");

    const d = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "main.klang" });
    defer gpa.free(d.stdout);
    defer gpa.free(d.stderr);
    try expectExit(d, 0);
    try std.testing.expectEqualStrings("", d.stdout);
    try std.testing.expectEqualStrings("", d.stderr);

    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("44\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: external dependency cache import and lock" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod",
        \\module github.com/user1/http
        \\version v1.2.3
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\pub fn get() i32 {
        \\    return 7
        \\}
        \\pub const Client = struct {
        \\    pub id: i32,
        \\}
        \\pub fn (self: *Client) inc() i32 {
        \\    self.id += 1
        \\    return self.id
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/net/inner.klang",
        \\pub fn nested() i32 {
        \\    return 3
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/http import client as http
        \\from github.com/user1/http import net/inner as inner
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.get())
        \\    var c: http.Client = http.Client{ .id = 10 }
        \\    std.io.println(c.inc())
        \\    std.io.println(inner.nested())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );

    const res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("7\n11\n3\n", try normalizeNewlines(arena, res.stdout));

    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "version 1\n");
    try expectContains(lock_text, "module github.com/user1/app v1.0.0\n");
    try expectContains(lock_text, "github.com/user1/http v1.2.3 h1:");

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\pub fn get() i32 {
        \\    return 7
        \\}
        \\pub const Client = struct {
        \\    pub id: i32,
        \\}
        \\pub fn (self: *Client) inc() i32 {
        \\    self.id += 1
        \\    return self.id
        \\}
        \\// changed
        \\
    );
    const bad = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(bad.stdout);
    defer gpa.free(bad.stderr);
    try expectExit(bad, 1);
    try expectContains(bad.stderr, "hash mismatch for package 'github.com/user1/http@v1.2.3' in klang.lock");
    try expectContains(bad.stderr, "run 'klang get' to refresh klang.lock and the cache (legacy 'src/' cache layout must be refetched)");

    const got = try runKlangEnv(arena, tmp.dir, &.{"get"}, cache_path);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    try expectExit(got, 0);
    try std.testing.expectEqualStrings("", got.stderr);

    const rebuilt = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(rebuilt.stdout);
    defer gpa.free(rebuilt.stderr);
    try expectExit(rebuilt, 0);
    try std.testing.expectEqualStrings("", rebuilt.stderr);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/README.txt", "extra\n");
    const tampered = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(tampered.stdout);
    defer gpa.free(tampered.stderr);
    try expectExit(tampered, 1);
    try expectContains(tampered.stderr, "hash mismatch for package 'github.com/user1/http@v1.2.3' in klang.lock");
}

test "e2e: external dependency aliases multi-version and transitive" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/core/v0.1.0/klang.mod",
        \\module github.com/user1/core
        \\version v0.1.0
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/core/v0.1.0/core.klang",
        \\pub fn base() i32 {
        \\    return 5
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod",
        \\module github.com/user1/http
        \\version v1.2.3
        \\require (
        \\    github.com/user1/core v0.1.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\from github.com/user1/core import core as core
        \\pub fn get() i32 {
        \\    return core.base() + 2
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v2.0.0/klang.mod",
        \\module github.com/user1/http
        \\version v2.0.0
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v2.0.0/client.klang",
        \\pub fn get() i32 {
        \\    return 8
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/http v2.0.0 as http2
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/http import client as h1
        \\from http2 import client as h2
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(h1.get())
        \\    std.io.println(h2.get())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("7\n8\n", try normalizeNewlines(arena, res.stdout));

    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/core v0.1.0 h1:");
    try expectContains(lock_text, "github.com/user1/http v1.2.3 h1:");
    try expectContains(lock_text, "github.com/user1/http v2.0.0 h1:");
    try std.testing.expect(std.mem.indexOf(u8, lock_text, "github.com/user1/core v0.1.0").? <
        std.mem.indexOf(u8, lock_text, "github.com/user1/http v1.2.3").?);
    try std.testing.expect(std.mem.indexOf(u8, lock_text, "github.com/user1/http v1.2.3").? <
        std.mem.indexOf(u8, lock_text, "github.com/user1/http v2.0.0").?);
}

test "e2e: external dependency errors and test command" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        var cache = std.testing.tmpDir(.{});
        defer cache.cleanup();
        var path_buf: [4096]u8 = undefined;
        const cache_len = try cache.dir.realPath(io, &path_buf);
        const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);
        try writeNested(tmp.dir, "klang.mod",
            \\module github.com/user1/app
            \\version v1.0.0
            \\require (
            \\    github.com/user1/missing v1.0.0
            \\)
            \\
        );
        try writeNested(tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n");
        const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, "missing package 'github.com/user1/missing@v1.0.0' in klang_path");
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeNested(tmp.dir, "klang.mod",
            \\module github.com/user1/app
            \\version v1.0.0
            \\require (
            \\    github.com/user1/http v1.2.3
            \\    github.com/user1/http v2.0.0
            \\)
            \\
        );
        try writeNested(tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n");
        const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, ".");
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, "second require for a module must use 'as alias'");
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        var cache = std.testing.tmpDir(.{});
        defer cache.cleanup();
        var path_buf: [4096]u8 = undefined;
        const cache_len = try cache.dir.realPath(io, &path_buf);
        const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);
        try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod",
            \\module github.com/user1/http
            \\version v1.2.3
            \\
        );
        try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
            \\pub fn twice(x: i32) i32 {
            \\    return x * 2
            \\}
            \\
        );
        try writeNested(tmp.dir, "klang.mod",
            \\module github.com/user1/app
            \\version v1.0.0
            \\require (
            \\    github.com/user1/http v1.2.3
            \\)
            \\
        );
        try writeNested(tmp.dir, "main.klang",
            \\from github.com/user1/http import client as http
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.io.println(http.twice(21))
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        try writeNested(tmp.dir, "app_test.klang",
            \\from github.com/user1/http import client as http
            \\test "twice" {
            \\    std.io.println(http.twice(21))
            \\    return .{}
            \\}
            \\
        );
        const tested = try runKlangEnv(arena, tmp.dir, &.{"test"}, cache_path);
        defer gpa.free(tested.stdout);
        defer gpa.free(tested.stderr);
        try expectExit(tested, 0);
        try std.testing.expectEqualStrings("", tested.stderr);
        try std.testing.expectEqualStrings("running 1 tests\n42\ntest \"twice\" ... ok\n1 passed, 0 failed\n", try normalizeNewlines(arena, tested.stdout));

        try writeNested(tmp.dir, "klang.mod",
            \\module github.com/user1/app
            \\version v1.0.1
            \\require (
            \\    github.com/user1/http v1.2.3
            \\)
            \\
        );
        const stale = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
        defer gpa.free(stale.stdout);
        defer gpa.free(stale.stderr);
        try expectExit(stale, 1);
        try expectContains(stale.stderr, "klang.lock does not match klang.mod; run 'klang get'");
    }
}

test "e2e: run float arithmetic comparisons and println" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Vec = struct {
        \\    x: f64,
        \\    y: f64,
        \\}
        \\fn add(a: f64, b: f64) f64 {
        \\    return a + b
        \\}
        \\fn dot(a: Vec, b: Vec) f64 {
        \\    return a.x * b.x + a.y * b.y
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: f64 = 1.5
        \\    const b: f64 = -2.25
        \\    const c: f32 = 3.5
        \\    const d : f64 = a + b
        \\    std.io.println(d)
        \\    std.io.println(a * 2.0)
        \\    std.io.println(c)
        \\    std.io.println(-0.5)
        \\    std.io.println(add(1.25, 2.5))
        \\    std.io.println(1.0e2)
        \\    std.io.println(7.5 % 2.0)
        \\    std.io.println(dot(.{ .x = 1.5, .y = 2.0 }, .{ .x = 2.0, .y = -1.0 }))
        \\    std.io.println(a > b)
        \\    std.io.println(a == 1.5)
        \\    std.io.println(a != b)
        \\    if (b < 0.0) {
        \\        std.io.println(true)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\-0.750000
        \\3.000000
        \\3.500000
        \\-0.500000
        \\3.750000
        \\100.000000
        \\1.500000
        \\1.000000
        \\true
        \\true
        \\true
        \\true
        \\
    );
}

test "e2e: run float conversions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Result(f64, CastError) = f64.from(42)
        \\    std.io.println(switch (a) {
        \\        .ok as v => v,
        \\        .err as e => 0.0,
        \\    })
        \\    const b: Result(i32, CastError) = i32.from(3.9)
        \\    std.io.println(switch (b) {
        \\        .ok as v => v,
        \\        .err as e => -1,
        \\    })
        \\    const b2: Result(i32, CastError) = i32.from(-3.9)
        \\    std.io.println(switch (b2) {
        \\        .ok as v => v,
        \\        .err as e => -1,
        \\    })
        \\    const c: Result(u8, CastError) = u8.from(300.0)
        \\    std.io.println(switch (c) {
        \\        .ok as v => v,
        \\        .err as e => 99,
        \\    })
        \\    const d: Result(i8, CastError) = i8.from(-129.0)
        \\    std.io.println(switch (d) {
        \\        .ok as v => v,
        \\        .err as e => -99,
        \\    })
        \\    const e: Result(u8, CastError) = u8.from(-1.0)
        \\    std.io.println(switch (e) {
        \\        .ok as v => v,
        \\        .err as e2 => 77,
        \\    })
        \\    const wide: f64 = 1.5
        \\    const tr: f32 = f32.truncate(wide)
        \\    std.io.println(tr)
        \\    const f: f32 = 1.0
        \\    const bc: u32 = u32.bitCast(f)
        \\    std.io.println(bc)
        \\    const back: f32 = f32.bitCast(bc)
        \\    std.io.println(back)
        \\    const big: f64 = 1.0e300
        \\    const narrow: Result(f32, CastError) = f32.from(big)
        \\    std.io.println(switch (narrow) {
        \\        .ok as v => v,
        \\        .err as e3 => 0.0,
        \\    })
        \\    const h: Result(f16, CastError) = f16.from(100)
        \\    std.io.println(switch (h) {
        \\        .ok as v => v,
        \\        .err as e4 => 0.0,
        \\    })
        \\    const hbad: Result(f16, CastError) = f16.from(70000)
        \\    std.io.println(switch (hbad) {
        \\        .ok as v => 0,
        \\        .err as e5 => 1,
        \\    })
        \\    const bigi: Result(i64, CastError) = i64.from(big)
        \\    std.io.println(switch (bigi) {
        \\        .ok as v => v,
        \\        .err as e6 => -1,
        \\    })
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42.000000
        \\3
        \\-3
        \\99
        \\-99
        \\77
        \\1.500000
        \\1065353216
        \\1.000000
        \\0.000000
        \\100.000000
        \\1
        \\-1
        \\
    );
}

test "e2e: build optimize modes and cross target" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const modes = [_][]const u8{ "Debug", "ReleaseSafe", "ReleaseFast", "ReleaseSmall" };
    for (modes) |mode| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, "fn main() Result(struct {}, ProcessError) {\n    std.io.println(42)\n    return .{ .ok = .{} }\n}\n");
        const flag = try std.fmt.allocPrint(arena, "-Doptimize={s}", .{mode});
        const res = try runKlang(arena, tmp.dir, &.{ "run", flag });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("", res.stderr);
        try std.testing.expectEqualStrings("42\n", try normalizeNewlines(arena, res.stdout));
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, "fn main() Result(struct {}, ProcessError) {\n    std.io.println(42)\n    return .{ .ok = .{} }\n}\n");
        const res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=aarch64-linux" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("", res.stderr);
        const suffix = if (builtin.os.tag == .windows) ".exe" else "";
        const exe_path = try std.fmt.allocPrint(arena, ".klang/out/myapp{s}", .{suffix});
        const bytes = try tmp.dir.readFileAlloc(io, exe_path, arena, .limited(1 << 24));
        try std.testing.expect(bytes.len >= 4);
        try std.testing.expectEqualSlices(u8, &.{ 0x7f, 'E', 'L', 'F' }, bytes[0..4]);
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, "fn main() Result(struct {}, ProcessError) {\n    std.io.println(42)\n    return .{ .ok = .{} }\n}\n");
        const bad_opt = try runKlang(arena, tmp.dir, &.{ "build", "-Doptimize=Nope" });
        defer gpa.free(bad_opt.stdout);
        defer gpa.free(bad_opt.stderr);
        try expectExit(bad_opt, 2);
        try expectContains(bad_opt.stderr, "invalid optimize mode 'Nope'");

        const bad_target = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=sparc-linux" });
        defer gpa.free(bad_target.stdout);
        defer gpa.free(bad_target.stderr);
        try expectExit(bad_target, 1);
        try expectContains(bad_target.stderr, "unknown target 'sparc-linux'");

        const bad_flag = try runKlang(arena, tmp.dir, &.{ "build", "-Dfoo=bar" });
        defer gpa.free(bad_flag.stdout);
        defer gpa.free(bad_flag.stderr);
        try expectExit(bad_flag, 2);
        try expectContains(bad_flag.stderr, "unknown build flag '-Dfoo=bar'");

        const empty_target = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=" });
        defer gpa.free(empty_target.stdout);
        defer gpa.free(empty_target.stderr);
        try expectExit(empty_target, 2);
        try expectContains(empty_target.stderr, "-Dtarget requires a value");
    }
}

test "e2e: build library from lib.klang" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "lib.klang",
        .data = "pub fn add(a: i32, b: i32) i32 {\n    return a + b\n}\n",
    });
    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);

    const ll = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ll, "define i32 @add(ptr %env, i32 %arg.0, i32 %arg.1)");
    const lib_suffix = if (builtin.os.tag == .windows) ".lib" else ".a";
    const lib_path = try std.fmt.allocPrint(arena, ".klang/out/myapp{s}", .{lib_suffix});
    const archive = try tmp.dir.readFileAlloc(io, lib_path, arena, .limited(1 << 20));
    try std.testing.expect(archive.len >= 8);
    try std.testing.expectEqualStrings("!<arch>\n", archive[0..8]);

    const run_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 1);
    try expectContains(run_res.stderr, "main.klang not found in current directory");
}

test "e2e: run 128-bit integer println" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i128 = 123456789012345678901234567890
        \\    std.io.println(a)
        \\    const b: i128 = -123456789012345678901234567890
        \\    std.io.println(b)
        \\    const c: u128 = 340282366920938463463374607431768211455
        \\    std.io.println(c)
        \\    const d: i128 = -170141183460469231731687303715884105728
        \\    std.io.println(d)
        \\    const z: u128 = 0
        \\    std.io.println(z)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\123456789012345678901234567890
        \\-123456789012345678901234567890
        \\340282366920938463463374607431768211455
        \\-170141183460469231731687303715884105728
        \\0
        \\
    );
}

test "e2e: list vet and mod download commands" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod",
        \\module github.com/user1/http
        \\version v1.2.3
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/http import client as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.twice(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );

    const listed = try runKlang(arena, tmp.dir, &.{"list"});
    defer gpa.free(listed.stdout);
    defer gpa.free(listed.stderr);
    try expectExit(listed, 0);
    try std.testing.expectEqualStrings("", listed.stderr);
    try std.testing.expectEqualStrings(
        "module github.com/user1/app v1.0.0\nrequire github.com/user1/http v1.2.3\n",
        try normalizeNewlines(arena, listed.stdout),
    );

    const vetted = try runKlangEnv(arena, tmp.dir, &.{"vet"}, cache_path);
    defer gpa.free(vetted.stdout);
    defer gpa.free(vetted.stderr);
    try expectExit(vetted, 0);
    try std.testing.expectEqualStrings("", vetted.stdout);
    try std.testing.expectEqualStrings("", vetted.stderr);

    const downloaded = try runKlangEnv(arena, tmp.dir, &.{ "mod", "download" }, cache_path);
    defer gpa.free(downloaded.stdout);
    defer gpa.free(downloaded.stderr);
    try expectExit(downloaded, 0);
    try std.testing.expectEqualStrings("", downloaded.stderr);
    const lock = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock, "github.com/user1/http v1.2.3 h1:");

    try writeNested(tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    const x: i32 = true\n    return .{ .ok = .{} }\n}\n");
    const bad_vet = try runKlangEnv(arena, tmp.dir, &.{"vet"}, cache_path);
    defer gpa.free(bad_vet.stdout);
    defer gpa.free(bad_vet.stderr);
    try expectExit(bad_vet, 1);
    try expectContains(bad_vet.stderr, "expected type 'i32', found 'bool'");

    const bad_mod = try runKlang(arena, tmp.dir, &.{ "mod", "bogus" });
    defer gpa.free(bad_mod.stdout);
    defer gpa.free(bad_mod.stderr);
    try expectExit(bad_mod, 2);
    try expectContains(bad_mod.stderr, "unknown mod subcommand 'bogus'");

    const bad_vet_args = try runKlang(arena, tmp.dir, &.{ "vet", "extra" });
    defer gpa.free(bad_vet_args.stdout);
    defer gpa.free(bad_vet_args.stderr);
    try expectExit(bad_vet_args, 2);
    try expectContains(bad_vet_args.stderr, "'klang vet' takes no arguments");
}

test "e2e: run error set println" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const E = error{FileNotFound, BadInput}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const e: E = .FileNotFound
        \\    std.io.println(e)
        \\    const r: Result(i32, E) = .{ .err = .BadInput }
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as err => std.io.println(err),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\FileNotFound
        \\BadInput
        \\
    );
}

test "e2e: run error set union and switch exhaustiveness" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const A = error{Alpha, Beta}
        \\const B = error{Gamma, Delta}
        \\fn fail(kind: i32) Result(i32, A | B) {
        \\    if (kind == 0) {
        \\        return .{ .err = .Alpha }
        \\    }
        \\    if (kind == 1) {
        \\        return .{ .err = .Gamma }
        \\    }
        \\    if (kind == 2) {
        \\        return .{ .err = .Beta }
        \\    }
        \\    return .{ .err = .Delta }
        \\}
        \\fn describe(e: A | B) []const u8 {
        \\    return switch (e) {
        \\        .Alpha => "alpha",
        \\        .Beta => "beta",
        \\        .Gamma => "gamma",
        \\        .Delta => "delta",
        \\    }
        \\}
        \\fn report(r: Result(i32, A | B)) struct {} {
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println(describe(e)),
        \\    }
        \\    return .{}
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const narrow: A = .Beta
        \\    const wide: A | B = narrow
        \\    std.io.println(wide)
        \\    std.io.println(describe(wide))
        \\    report(fail(0))
        \\    report(fail(1))
        \\    report(fail(2))
        \\    report(fail(3))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "Beta\nbeta\nalpha\ngamma\nbeta\ndelta\n");
}

test "e2e: reject error tag id collision" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\const Bad = error{TE9393D0C, TEA20F30A}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const e: Bad = .TE9393D0C
        \\    std.io.println(e)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "error tag id collision between 'TE9393D0C' and 'TEA20F30A'");
}

test "e2e: error set and union(enum) share tagged switch mechanics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Warn = error{A, B}
        \\const OnlyA = error{A}
        \\const U = union(enum) {
        \\    none,
        \\    some: i32,
        \\}
        \\fn fail_a() Result(i32, Warn) {
        \\    return .{ .err = .A }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    switch (fail_a()) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => {
        \\            switch (e) {
        \\                .A => std.io.println("err-A"),
        \\                .B => std.io.println("err-B"),
        \\            }
        \\        },
        \\    }
        \\    const a: OnlyA = .A
        \\    const w: Warn = a
        \\    std.io.println(w)
        \\    const u1: U = U{ .none }
        \\    const u2: U = U{ .some = 7 }
        \\    switch (u1) {
        \\        .none => std.io.println("u-none"),
        \\        .some as v => std.io.println(v),
        \\    }
        \\    switch (u2) {
        \\        .none => std.io.println("u-none"),
        \\        .some as v => std.io.println(v),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "err-A\nA\nu-none\n7\n");
}

test "e2e: result and optional share tagged switch mechanics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const DecodeError = error{Bad}
        \\fn parse(ok: bool) Result(i32, DecodeError) {
        \\    if (ok) {
        \\        return .{ .ok = 9 }
        \\    }
        \\    return .{ .err = .Bad }
        \\}
        \\fn maybe(flag: bool) Optional(i32) {
        \\    if (flag) {
        \\        return .{ .some = 4 }
        \\    }
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    switch (parse(true)) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (parse(false)) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (maybe(true)) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    switch (maybe(false)) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "9\nBad\n4\nnone\n");
}

test "e2e: runtime array and slice bounds checks" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_][]const u8{
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ 1, 2 }
        \\    const i: usize = 2
        \\    std.io.println(a[i])
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: [3]i32 = .{ 1, 2, 3 }
        \\    const s : []i32 = a[0..2]
        \\    const i: usize = 2
        \\    std.io.println(s[i])
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: [3]i32 = .{ 1, 2, 3 }
        \\    const s : []i32 = a[0..4]
        \\    std.io.println(s.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: [3]i32 = .{ 1, 2, 3 }
        \\    const s : []i32 = a[2..1]
        \\    std.io.println(s.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
        ,
    };
    for (cases) |src| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, src);
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: index out of bounds");
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: run allocator alloc and free" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\fn fill(allocator: std.mem.Allocator) struct {} {
        \\    const r : Result([]u8, AllocError) = allocator.alloc(u8, 4)
        \\    switch (r) {
        \\        .ok as buf => {
        \\            buf[0] = 65
        \\            buf[1] = 66
        \\            std.io.println(buf[0..2])
        \\            allocator.free(buf)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const allocator : std.mem.Allocator = std.heap.page_allocator
        \\    fill(allocator)
        \\    const r : Result([]Point, AllocError) = allocator.alloc(Point, 2)
        \\    switch (r) {
        \\        .ok as ps => {
        \\            ps[0].x = 7
        \\            ps[0].y = 8
        \\            ps[1].x = 9
        \\            ps[1].y = 10
        \\            std.io.println(ps[0].x + ps[1].y)
        \\            allocator.free(ps)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const z : Result([]u8, AllocError) = allocator.alloc(u8, 0)
        \\    switch (z) {
        \\        .ok as zs => {
        \\            std.io.println(zs.len)
        \\            allocator.free(zs)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\AB
        \\17
        \\0
        \\
    );
}

test "e2e: custom allocator callbacks" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn trackAlloc(ctx: *u8, n: usize) Optional(*u8) {
        \\    *ctx += 1
        \\    const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn trackFree(ctx: *u8, p: *u8) struct {} {
        \\    *ctx += 10
        \\    std.heap.page_allocator.free(p)
        \\}
        \\fn trackRealloc(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\    *ctx += 100
        \\    const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var counter: u8 = 0
        \\    const a : std.mem.Allocator = std.mem.Allocator.init(&counter, trackAlloc, trackFree, trackRealloc)
        \\    const r : Result([]u8, AllocError) = a.alloc(u8, 4)
        \\    switch (r) {
        \\        .ok as buf => {
        \\            buf[0] = 65
        \\            buf[1] = 66
        \\            std.io.println(buf[0..2])
        \\            const d : Result([]u8, AllocError) = a.dupe(u8, buf[0..2])
        \\            switch (d) {
        \\                .ok as copy => {
        \\                    std.io.println(copy[0..2])
        \\                    a.free(copy)
        \\                },
        \\                .err as e => std.io.println(e),
        \\            }
        \\            const rr : Result([]u8, AllocError) = a.realloc(buf, 2)
        \\            switch (rr) {
        \\                .ok as nb => {
        \\                    std.io.println(nb.len)
        \\                    a.free(nb)
        \\                },
        \\                .err as e => std.io.println(e),
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(counter)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\AB
        \\AB
        \\2
        \\122
        \\
    );
}

test "e2e: custom allocator with ArrayList" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn trackAlloc(ctx: *u8, n: usize) Optional(*u8) {
        \\    *ctx += 1
        \\    const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn trackFree(ctx: *u8, p: *u8) struct {} {
        \\    *ctx += 10
        \\    std.heap.page_allocator.free(p)
        \\}
        \\fn trackRealloc(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\    *ctx += 100
        \\    const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var counter: u8 = 0
        \\    const a : std.mem.Allocator = std.mem.Allocator.init(&counter, trackAlloc, trackFree, trackRealloc)
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(a)
        \\    const r : Result(struct {}, AllocError) = list.append(7)
        \\    switch (r) {
        \\        .ok => std.io.println("ok"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.get(0))
        \\    list.deinit()
        \\    var ul : std.ArrayListUnmanaged(i32) = std.ArrayListUnmanaged(i32).init()
        \\    const ru : Result(struct {}, AllocError) = ul.append(a, 9)
        \\    switch (ru) {
        \\        .ok => std.io.println("uok"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(ul.get(0))
        \\    ul.deinit(a)
        \\    std.io.println(counter)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\ok
        \\7
        \\uok
        \\9
        \\220
        \\
    );
}

test "e2e: build errors for Allocator.init" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn trackAlloc(ctx: *u8, n: usize) Optional(*u8) {
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var counter: u8 = 0
        \\    const a: std.mem.Allocator = std.mem.Allocator.init(&counter, trackAlloc)
        \\    std.io.println(a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, src, "'std.mem.Allocator.init' expects 4 arguments, found 2");
}

test "e2e: run undefined initializer" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var buf: [4]u8 = undefined
        \\    buf[0] = 65
        \\    buf[1] = 66
        \\    std.io.println(buf[0..2])
        \\    var x: i32 = undefined
        \\    x = 7
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\AB
        \\7
        \\
    );
}

test "e2e: reading uninitialized variable is rejected" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        const src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    var x: i32 = undefined
            \\    if (true) {
            \\        x = 3
            \\    } else {
            \\        x = 4
            \\    }
            \\    std.io.println(x)
            \\    return .{ .ok = .{} }
            \\}
            \\
        ;
        try expectRunOutput(arena, &tmp, src, "3\n");
    }
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        const src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    var x: i32 = undefined
            \\    std.io.println(x)
            \\    return .{ .ok = .{} }
            \\}
            \\
        ;
        try expectBuildError(arena, &tmp, src, "use of uninitialized variable 'x'");
    }
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        const src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    var x: i32 = undefined
            \\    if (true) {
            \\        x = 1
            \\    }
            \\    std.io.println(x)
            \\    return .{ .ok = .{} }
            \\}
            \\
        ;
        try expectBuildError(arena, &tmp, src, "use of uninitialized variable 'x'");
    }
}

test "e2e: run user type function and standard library Result/Optional" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        \\fn Wrap(comptime T: type) type {
        \\    return union(enum) {
        \\        ok: T,
        \\        err: i32,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Wrap(i32) = .{ .ok = 7 }
        \\    const v: i32 = switch (r) {
        \\        .ok as okv => okv,
        \\        .err as e => e,
        \\    }
        \\    std.io.println(v)
        \\    const o: Optional(i32) = .{ .some = 3 }
        \\    std.io.println(Optional.isSome(o))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "7\ntrue\n");
}

test "e2e: reassignment is allowed but inner redeclaration rejected" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1
        \\    if (true) {
        \\        x = 2
        \\    }
        \\    {
        \\        x = x + 1
        \\    }
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "3\n");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1
        \\    {
        \\        const x: i32 = 2
        \\        std.io.println(x)
        \\    }
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "redeclaration of 'x' in inner scope is not allowed");
}

test "e2e: run empty struct value and reject void and undefined misuse" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: struct {} = .{}
        \\    var w: struct {} = .{}
        \\    w = v
        \\    std.io.println("ok")
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "ok\n");
    try expectBuildError(arena, &tmp,
        \\fn main() void {
        \\}
        \\
    , "unknown type 'void'");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
}

test "e2e: mod tidy removes unused dependencies" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod",
        \\module github.com/user1/http
        \\version v1.2.3
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/unused v0.1.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/http import client as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.twice(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );

    const res = try runKlangEnv(arena, tmp.dir, &.{ "mod", "tidy" }, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    const expected_manifest =
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\)
        \\
    ;
    const manifest_text = try tmp.dir.readFileAlloc(io, "klang.mod", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(expected_manifest, try normalizeNewlines(arena, manifest_text));
    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/http v1.2.3 h1:");
    try std.testing.expect(std.mem.indexOf(u8, lock_text, "unused") == null);

    const res2 = try runKlangEnv(arena, tmp.dir, &.{ "mod", "tidy" }, cache_path);
    defer gpa.free(res2.stdout);
    defer gpa.free(res2.stderr);
    try expectExit(res2, 0);
    const manifest_text2 = try tmp.dir.readFileAlloc(io, "klang.mod", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(expected_manifest, try normalizeNewlines(arena, manifest_text2));
}

test "e2e: run f128 println" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: f128 = 1.5
        \\    std.io.println(a)
        \\    const b: f128 = -2.25
        \\    std.io.println(b)
        \\    const c: f128 = 0.0
        \\    std.io.println(c)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\1.50000000000000000000
        \\-2.25000000000000000000
        \\0.00000000000000000000
        \\
    );
}

test "e2e: run f128 println precision beyond double" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const d: f128 = 1.0000000000000000001
        \\    std.io.println(d)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\1.00000000000000000010
        \\
    );
}

test "e2e: run allocator dupe and realloc" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    const r : Result([]u8, AllocError) = a.alloc(u8, 3)
        \\    switch (r) {
        \\        .ok as b => {
        \\            b[0] = 65
        \\            b[1] = 66
        \\            b[2] = 67
        \\            const d : Result([]u8, AllocError) = a.dupe(u8, b)
        \\            switch (d) {
        \\                .ok as c => {
        \\                    c[1] = 90
        \\                    std.io.println(b[0..3])
        \\                    std.io.println(c[0..3])
        \\                    a.free(c)
        \\                },
        \\                .err as e => std.io.println(e),
        \\            }
        \\            const rr : Result([]u8, AllocError) = a.realloc(b, 5)
        \\            switch (rr) {
        \\                .ok as nb => {
        \\                    nb[3] = 68
        \\                    nb[4] = 69
        \\                    std.io.println(nb[0..5])
        \\                    a.free(nb)
        \\                },
        \\                .err as e => {
        \\                    a.free(b)
        \\                    std.io.println(e)
        \\                },
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\ABC
        \\AZC
        \\ABCDE
        \\
    );
}

test "e2e: allocator typed realloc scales by element size" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Pair = struct {
        \\    a: i32,
        \\    b: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    const r : Result([]i32, AllocError) = a.alloc(i32, 2)
        \\    switch (r) {
        \\        .ok as nums => {
        \\            nums[0] = 10
        \\            nums[1] = 20
        \\            const rr : Result([]i32, AllocError) = a.realloc(nums, 5)
        \\            switch (rr) {
        \\                .ok as grown => {
        \\                    std.io.println(grown.len)
        \\                    std.io.println(grown[0])
        \\                    std.io.println(grown[1])
        \\                    grown[2] = 30
        \\                    grown[4] = 50
        \\                    std.io.println(grown[2])
        \\                    std.io.println(grown[4])
        \\                    a.free(grown)
        \\                },
        \\                .err as e => {
        \\                    a.free(nums)
        \\                    std.io.println(e)
        \\                },
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const pr : Result([]Pair, AllocError) = a.alloc(Pair, 1)
        \\    switch (pr) {
        \\        .ok as pairs => {
        \\            pairs[0] = Pair{ .a = 7, .b = 9 }
        \\            const rp : Result([]Pair, AllocError) = a.realloc(pairs, 3)
        \\            switch (rp) {
        \\                .ok as more => {
        \\                    const first : Pair = more[0]
        \\                    std.io.println(more.len)
        \\                    std.io.println(first.a)
        \\                    std.io.println(first.b)
        \\                    more[1] = Pair{ .a = 11, .b = 13 }
        \\                    const second : Pair = more[1]
        \\                    std.io.println(second.a + second.b)
        \\                    a.free(more)
        \\                },
        \\                .err as e => {
        \\                    a.free(pairs)
        \\                    std.io.println(e)
        \\                },
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\5
        \\10
        \\20
        \\30
        \\50
        \\3
        \\7
        \\9
        \\24
        \\
    );
}

test "e2e: allocator typed realloc failure keeps original slice" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn allocBytes(ctx: *u8, n: usize) Optional(*u8) {
        \\    const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn freeBytes(ctx: *u8, p: *u8) struct {} {
        \\    std.heap.page_allocator.free(p)
        \\}
        \\fn denyRealloc(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\    *ctx = u8.truncate(n)
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var requested : u8 = 0
        \\    const a : std.mem.Allocator = std.mem.Allocator.init(&requested, allocBytes, freeBytes, denyRealloc)
        \\    const r : Result([]i32, AllocError) = a.alloc(i32, 2)
        \\    switch (r) {
        \\        .ok as buf => {
        \\            buf[0] = 11
        \\            buf[1] = 22
        \\            const rr : Result([]i32, AllocError) = a.realloc(buf, 6)
        \\            switch (rr) {
        \\                .ok => std.io.println("unexpected"),
        \\                .err as e => {
        \\                    std.io.println(e)
        \\                    std.io.println(requested)
        \\                    std.io.println(buf.len)
        \\                    std.io.println(buf[0])
        \\                    std.io.println(buf[1])
        \\                    a.free(buf)
        \\                },
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\OutOfMemory
        \\24
        \\2
        \\11
        \\22
        \\
    );
}

test "e2e: std.mem Allocator dupe free pointer and failure paths" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Pair = struct {
        \\    a: i32,
        \\    b: i32,
        \\}
        \\fn denyAlloc(ctx: *u8, n: usize) Optional(*u8) {
        \\    return .{ .none }
        \\}
        \\fn noopFree(ctx: *u8, p: *u8) struct {} {
        \\    return .{}
        \\}
        \\fn denyRealloc(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: std.mem.Allocator = std.heap.page_allocator
        \\    const ds: Result([]u8, AllocError) = a.dupe(u8, "hello")
        \\    switch (ds) {
        \\        .ok as bytes => {
        \\            std.io.println(bytes.len)
        \\            std.io.println(bytes)
        \\            bytes[0] = 72
        \\            std.io.println(bytes)
        \\            a.free(bytes)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const orig: Result([]i32, AllocError) = a.alloc(i32, 2)
        \\    switch (orig) {
        \\        .ok as values => {
        \\            values[0] = 10
        \\            values[1] = 20
        \\            const copied: Result([]i32, AllocError) = a.dupe(i32, values)
        \\            switch (copied) {
        \\                .ok as cp => {
        \\                    std.io.println(cp.len)
        \\                    cp[0] = 99
        \\                    std.io.println(values[0])
        \\                    std.io.println(cp[0])
        \\                    a.free(cp)
        \\                    const first: *i32 = &values[0]
        \\                    a.free(first)
        \\                },
        \\                .err as e => {
        \\                    a.free(values)
        \\                    std.io.println(e)
        \\                },
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const zeroed: Result([]Pair, AllocError) = a.alloc(Pair, 0)
        \\    switch (zeroed) {
        \\        .ok as empty => {
        \\            std.io.println(empty.len)
        \\            a.free(empty)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    var marker: u8 = 0
        \\    const denied: std.mem.Allocator = std.mem.Allocator.init(&marker, denyAlloc, noopFree, denyRealloc)
        \\    const da: Result([]i32, AllocError) = denied.alloc(i32, 3)
        \\    switch (da) {
        \\        .ok as bad => {
        \\            std.io.println("unexpected")
        \\            denied.free(bad)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const dd: Result([]u8, AllocError) = denied.dupe(u8, "hi")
        \\    switch (dd) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\5
        \\hello
        \\Hello
        \\2
        \\10
        \\99
        \\0
        \\OutOfMemory
        \\OutOfMemory
        \\
    );
}

test "e2e: doc command prints declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "main.klang",
        \\pub const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\pub const MyError = error{A, B}
        \\pub interface Shape {
        \\    fn area(self: *Self) i32
        \\}
        \\pub fn add(a: i32, b: i32) i32 {
        \\    return a + b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(add(1, 2))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try writeNested(tmp.dir, "lib/math.klang",
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"doc"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try expectContains(res.stdout, "package myapp");
    try expectContains(res.stdout, "file main.klang");
    try expectContains(res.stdout, "file lib/math.klang");
    try expectContains(res.stdout, "pub fn add(a: i32, b: i32) i32");
    try expectContains(res.stdout, "pub const Point = struct {");
    try expectContains(res.stdout, "    x: i32");
    try expectContains(res.stdout, "pub const MyError = error{A, B}");
    try expectContains(res.stdout, "pub interface Shape {");
    try expectContains(res.stdout, "    fn area(self: *Self) i32");

    const sub = try runKlang(arena, tmp.dir, &.{ "doc", "lib/math" });
    defer gpa.free(sub.stdout);
    defer gpa.free(sub.stderr);
    try expectExit(sub, 0);
    try expectContains(sub.stdout, "file lib/math.klang");
    try expectContains(sub.stdout, "pub fn twice(x: i32) i32");
    try std.testing.expect(std.mem.indexOf(u8, sub.stdout, "fn add") == null);

    const missing = try runKlang(arena, tmp.dir, &.{ "doc", "nope" });
    defer gpa.free(missing.stdout);
    defer gpa.free(missing.stderr);
    try expectExit(missing, 1);
    try expectContains(missing.stderr, "package or file 'nope' not found");

    const extra = try runKlang(arena, tmp.dir, &.{ "doc", "a", "b" });
    defer gpa.free(extra.stdout);
    defer gpa.free(extra.stderr);
    try expectExit(extra, 2);
}

test "e2e: run implicit array decay" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn total(xs: []const i32) i32 {
        \\    var s: i32 = 0
        \\    for xs as x: i32 {
        \\        s += x
        \\    }
        \\    return s
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i32 = .{ 1, 2, 3 }
        \\    std.io.println(total(nums))
        \\    const msg: [3]u8 = .{ 65, 66, 67 }
        \\    std.io.println(msg)
        \\    var s: []const u8 = msg
        \\    std.io.println(s)
        \\    const two: [2]i32 = .{ 4, 5 }
        \\    const sl: []const i32 = two
        \\    std.io.println(sl.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\6
        \\ABC
        \\ABC
        \\2
        \\
    );
}

test "e2e: run ArrayList append and toOwnedSlice" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(u8) = std.ArrayList(u8).init(a)
        \\    defer list.deinit()
        \\    list.append(65)
        \\    list.appendSlice("BC")
        \\    std.io.println(list.items)
        \\    list.clearRetainingCapacity()
        \\    std.io.println(list.items.len)
        \\    list.append(88)
        \\    const owned : Result([]u8, AllocError) = list.toOwnedSlice()
        \\    switch (owned) {
        \\        .ok as s => {
        \\            std.io.println(s)
        \\            a.free(s)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\ABC
        \\0
        \\X
        \\
    );
}

test "e2e: run ArrayList insert remove and pop" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(u8) = std.ArrayList(u8).init(a)
        \\    defer list.deinit()
        \\    list.append(65)
        \\    list.append(67)
        \\    list.insert(1, 66)
        \\    const removed : u8 = list.orderedRemove(1)
        \\    std.io.println(removed)
        \\    const p1 : Optional(u8) = list.pop()
        \\    switch (p1) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    std.io.println(list.items)
        \\    const p2 : Optional(u8) = list.pop()
        \\    switch (p2) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const p3 : Optional(u8) = list.pop()
        \\    switch (p3) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\66
        \\67
        \\A
        \\65
        \\none
        \\
    );
}

test "e2e: run ArrayList swapRemove and ensureTotalCapacity" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(u8) = std.ArrayList(u8).init(a)
        \\    defer list.deinit()
        \\    list.append(65)
        \\    list.append(66)
        \\    list.append(67)
        \\    const removed : u8 = list.swapRemove(1)
        \\    std.io.println(removed)
        \\    std.io.println(list.items)
        \\    const cap_res : Result(struct {}, AllocError) = list.ensureTotalCapacity(8)
        \\    switch (cap_res) {
        \\        .ok => std.io.println("cap-ok"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    list.append(68)
        \\    std.io.println(list.items)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\66
        \\AC
        \\cap-ok
        \\ACD
        \\
    );
}

test "e2e: run ArrayList resize and capacity helpers" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(u8) = std.ArrayList(u8).init(a)
        \\    defer list.deinit()
        \\    list.append(65)
        \\    const r : Result(struct {}, AllocError) = list.resize(4, 66)
        \\    switch (r) {
        \\        .ok => std.io.println(list.items),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const u : Result(struct {}, AllocError) = list.ensureUnusedCapacity(8)
        \\    switch (u) {
        \\        .ok => std.io.println("cap-ok"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    list.shrinkRetainingCapacity(2)
        \\    std.io.println(list.items)
        \\    list.append(67)
        \\    std.io.println(list.items)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\ABBB
        \\cap-ok
        \\AB
        \\ABC
        \\
    );
}

test "e2e: ArrayList capacity growth doubling and resize shrink" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(a)
        \\    defer list.deinit()
        \\    list.append(1)
        \\    std.io.println(list.cap)
        \\    list.append(2)
        \\    list.append(3)
        \\    list.append(4)
        \\    std.io.println(list.cap)
        \\    list.append(5)
        \\    std.io.println(list.cap)
        \\    const u1 : Result(struct {}, AllocError) = list.ensureUnusedCapacity(2)
        \\    switch (u1) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const u2 : Result(struct {}, AllocError) = list.ensureUnusedCapacity(4)
        \\    switch (u2) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const t1 : Result(struct {}, AllocError) = list.ensureTotalCapacity(20)
        \\    switch (t1) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const t2 : Result(struct {}, AllocError) = list.ensureTotalCapacity(15)
        \\    switch (t2) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const r : Result(struct {}, AllocError) = list.resize(25, 9)
        \\    switch (r) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.len)
        \\    std.io.println(list.cap)
        \\    std.io.println(list.items[24])
        \\    list.shrinkRetainingCapacity(3)
        \\    std.io.println(list.len)
        \\    std.io.println(list.cap)
        \\    std.io.println(list.items[0])
        \\    std.io.println(list.items[1])
        \\    std.io.println(list.items[2])
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\4
        \\4
        \\8
        \\8
        \\16
        \\20
        \\20
        \\25
        \\40
        \\9
        \\3
        \\40
        \\1
        \\2
        \\3
        \\
    );
}

test "e2e: ArrayList growth failure preserves existing elements" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn denyAlloc(ctx: *u8, n: usize) Optional(*u8) {
        \\    return .{ .none }
        \\}
        \\fn freeBytes(ctx: *u8, p: *u8) struct {} {
        \\    std.heap.page_allocator.free(p)
        \\}
        \\fn growOnce(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\    *ctx += 1
        \\    if (*ctx > 1) {
        \\        return .{ .none }
        \\    }
        \\    const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var calls : u8 = 0
        \\    const a : std.mem.Allocator = std.mem.Allocator.init(&calls, denyAlloc, freeBytes, growOnce)
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(a)
        \\    defer list.deinit()
        \\    var i : i32 = 1
        \\    while (i <= 4) {
        \\        const appended : Result(struct {}, AllocError) = list.append(i)
        \\        switch (appended) {
        \\            .ok => {},
        \\            .err as e => std.io.println(e),
        \\        }
        \\        i += 1
        \\    }
        \\    std.io.println(calls)
        \\    std.io.println(list.cap)
        \\    std.io.println(list.len)
        \\    const fifth : Result(struct {}, AllocError) = list.append(5)
        \\    switch (fifth) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => {
        \\            std.io.println(e)
        \\            std.io.println(calls)
        \\            std.io.println(list.cap)
        \\            std.io.println(list.len)
        \\            std.io.println(list.items[0])
        \\            std.io.println(list.items[3])
        \\        },
        \\    }
        \\    const resized : Result(struct {}, AllocError) = list.resize(6, 9)
        \\    switch (resized) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => {
        \\            std.io.println(e)
        \\            std.io.println(calls)
        \\            std.io.println(list.len)
        \\        },
        \\    }
        \\    const ensured : Result(struct {}, AllocError) = list.ensureTotalCapacity(10)
        \\    switch (ensured) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => {
        \\            std.io.println(e)
        \\            std.io.println(calls)
        \\            std.io.println(list.cap)
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\1
        \\4
        \\4
        \\OutOfMemory
        \\2
        \\4
        \\4
        \\1
        \\4
        \\OutOfMemory
        \\3
        \\4
        \\OutOfMemory
        \\4
        \\4
        \\
    );
}

test "e2e: ArrayList shrinkRetainingCapacity rejects new_len above len" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeProject(&tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(std.heap.page_allocator)
        \\    defer list.deinit()
        \\    list.append(1)
        \\    list.shrinkRetainingCapacity(2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectRuntimePanic(res, arena, "ArrayList index out of bounds");

    var unmanaged_tmp = std.testing.tmpDir(.{});
    defer unmanaged_tmp.cleanup();
    try writeProject(&unmanaged_tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var list : std.ArrayListUnmanaged(i32) = std.ArrayListUnmanaged(i32).init()
        \\    defer list.deinit(std.heap.page_allocator)
        \\    list.append(std.heap.page_allocator, 1)
        \\    list.shrinkRetainingCapacity(std.heap.page_allocator, 2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res2 = try runKlang(arena, unmanaged_tmp.dir, &.{"run"});
    defer gpa.free(res2.stdout);
    defer gpa.free(res2.stderr);
    try expectRuntimePanic(res2, arena, "ArrayList index out of bounds");
}

test "e2e: capturing closures recursion and generic function values" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn id(comptime T: type, x: T) T {
        \\    return x
        \\}
        \\fn apply(f: fn(i32) i32, v: i32) i32 {
        \\    return f(v)
        \\}
        \\fn makeAdder(base: i32) fn(i32) i32 {
        \\    return fn(x: i32) i32 {
        \\        return base + x
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 10
        \\    const f : fn(i32) i32 = fn(y: i32) i32 {
        \\        return x + y
        \\    }
        \\    std.io.println(f(5))
        \\    std.io.println(apply(f, 7))
        \\    var n: i32 = 3
        \\    const g : fn() i32 = fn() i32 {
        \\        return n * 2
        \\    }
        \\    n = 100
        \\    std.io.println(g())
        \\    const add5 : fn(i32) i32 = makeAdder(5)
        \\    std.io.println(add5(3))
        \\    const a: i32 = 2
        \\    const nested : fn(i32) i32 = fn(b: i32) i32 {
        \\        const inner : fn(i32) i32 = fn(c: i32) i32 {
        \\            return a + b + c
        \\        }
        \\        return inner(1)
        \\    }
        \\    std.io.println(nested(3))
        \\    const fact : fn(i32) i32 = fn(k: i32) i32 {
        \\        if (k <= 1) {
        \\            return 1
        \\        }
        \\        return k * fact(k - 1)
        \\    }
        \\    std.io.println(fact(5))
        \\    const gid: fn(i32) i32 = id(i32)
        \\    std.io.println(gid(9))
        \\    const opt: Optional(i32) = .{ .some = 4 }
        \\    const mapped : Optional(i32) = Optional.map(opt, id(i32))
        \\    std.io.println(mapped)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\15
        \\17
        \\200
        \\8
        \\6
        \\120
        \\9
        \\some(4)
        \\
    );
}

test "e2e: run function values and Optional Result combinators" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const MyError = error{Bad, Worse}
        \\const OtherError = error{Plain}
        \\fn apply(x: i32, f: fn(i32) i32) i32 {
        \\    return f(x)
        \\}
        \\fn makeAdder() fn(i32) i32 {
        \\    return fn(x: i32) i32 { return x + 1 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f : fn(i32) i32 = fn(x: i32) i32 { return x * 2 }
        \\    std.io.println(f(21))
        \\    std.io.println(apply(5, fn(v: i32) i32 { return v + 1 }))
        \\    const h : fn(i32) i32 = makeAdder()
        \\    std.io.println(h(4))
        \\    const opt: Optional(i32) = .{ .some = 5 }
        \\    const none: Optional(i32) = .{ .none }
        \\    std.io.println(Optional.unwrapOr(opt, 9))
        \\    std.io.println(Optional.unwrapOr(none, 9))
        \\    const mapped : Optional(i32) = Optional.map(opt, fn(v: i32) i32 { return v + 1 })
        \\    std.io.println(switch (mapped) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    })
        \\    const mapped_none : Optional(i32) = Optional.map(none, fn(v: i32) i32 { return v + 1 })
        \\    std.io.println(switch (mapped_none) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    })
        \\    const r: Result(i32, MyError) = .{ .ok = 10 }
        \\    const rm : Result(i32, MyError) = Result.map(r, fn(v: i32) i32 { return v * 3 })
        \\    std.io.println(switch (rm) {
        \\        .ok as v => v,
        \\        .err as e => 0,
        \\    })
        \\    const re: Result(i32, MyError) = .{ .err = .Bad }
        \\    const re2 : Result(i32, OtherError) = Result.map_err(re, fn(e: MyError) OtherError {
        \\        return switch (e) {
        \\            .Bad => .Plain,
        \\            .Worse => .Plain,
        \\        }
        \\    })
        \\    switch (re2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Plain => std.io.println("plain"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\6
        \\5
        \\5
        \\9
        \\6
        \\0
        \\30
        \\plain
        \\
    );
}

test "e2e: run std.iter zip enumerate and filter" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [3]i32 = .{ 1, 2, 3 }
        \\    const b: [2]i32 = .{ 10, 20 }
        \\    var zipped : std.iter.iterator = std.iter.zip(a, b)
        \\    while (true) {
        \\        switch (zipped.next()) {
        \\            .some as pair => std.io.println(pair.0 + pair.1),
        \\            .none => { break },
        \\        }
        \\    }
        \\    const names: [2][]const u8 = .{ "alpha", "beta" }
        \\    var names_it : std.iter.iterator = std.iter.enumerate(names)
        \\    while (true) {
        \\        switch (names_it.next()) {
        \\            .some as pair => {
        \\                std.io.println(pair.0)
        \\                std.io.println(pair.1)
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    const nums: [4]i32 = .{ 1, 2, 3, 4 }
        \\    var evens : std.iter.iterator = std.iter.filter(nums, fn(x: i32) bool { return x % 2 == 0 })
        \\    while (true) {
        \\        switch (evens.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var gt2 : std.iter.iterator = std.iter.filter(nums, fn(x: i32) bool { return x > 2 })
        \\    while (true) {
        \\        switch (gt2.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\11
        \\22
        \\0
        \\alpha
        \\1
        \\beta
        \\2
        \\4
        \\3
        \\4
        \\
    );
}

test "e2e: run std.iter with range and custom iterator sources" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Countdown = struct {
        \\    n: i32,
        \\}
        \\const CountIter = struct {
        \\    cur: i32,
        \\}
        \\fn (self: Countdown) iterate() CountIter {
        \\    return .{ .cur = self.n }
        \\}
        \\fn (self: *CountIter) next() Optional(i32) {
        \\    if (self.cur <= 0) {
        \\        return .{ .none }
        \\    }
        \\    const v : i32 = self.cur
        \\    self.cur -= 1
        \\    return .{ .some = v }
        \\}
        \\fn isEven(v: i64) bool {
        \\    return v % 2 == 0
        \\}
        \\fn isOdd(v: i32) bool {
        \\    return v % 2 != 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const lo: i32 = 1
        \\    const hi: i32 = 5
        \\    var p1 : std.iter.iterator = std.iter.enumerate(lo..hi)
        \\    while (true) {
        \\        switch (p1.next()) {
        \\            .some as pair => std.io.println(pair),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var p2 : std.iter.iterator = std.iter.zip(0..3, 10..20)
        \\    while (true) {
        \\        switch (p2.next()) {
        \\            .some as pair => std.io.println(pair),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var p3 : std.iter.iterator = std.iter.filter(0..6, isEven)
        \\    while (true) {
        \\        switch (p3.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    const c: Countdown = .{ .n = 4 }
        \\    var p4 : std.iter.iterator = std.iter.enumerate(c)
        \\    while (true) {
        \\        switch (p4.next()) {
        \\            .some as pair => std.io.println(pair),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var p5 : std.iter.iterator = std.iter.filter(c, isOdd)
        \\    while (true) {
        \\        switch (p5.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var p6 : std.iter.iterator = std.iter.zip(c, 10..13)
        \\    while (true) {
        \\        switch (p6.next()) {
        \\            .some as pair => std.io.println(pair),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var p7 : std.iter.iterator = std.iter.enumerate(std.iter.filter(c, isOdd))
        \\    while (true) {
        \\        switch (p7.next()) {
        \\            .some as pair => std.io.println(pair),
        \\            .none => { break },
        \\        }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\(0, 1)
        \\(1, 2)
        \\(2, 3)
        \\(3, 4)
        \\(0, 10)
        \\(1, 11)
        \\(2, 12)
        \\0
        \\2
        \\4
        \\(0, 4)
        \\(1, 3)
        \\(2, 2)
        \\(3, 1)
        \\3
        \\1
        \\(4, 10)
        \\(3, 11)
        \\(2, 12)
        \\(0, 3)
        \\(1, 1)
        \\
    );
}

test "e2e: run tuple literals" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn makePair(x: i32, y: i32) (i32, i32) {
        \\    return (x, y)
        \\}
        \\fn sum(p: (i32, i32)) i32 {
        \\    return p.0 + p.1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p : (i32, i32) = makePair(3, 4)
        \\    std.io.println(p.0)
        \\    std.io.println(p.1)
        \\    std.io.println(sum(p))
        \\    const q: (i32, []const u8) = (7, "ok")
        \\    std.io.println(q.0)
        \\    std.io.println(q.1)
        \\    const t : (i64, i64) = (1, 2)
        \\    std.io.println(t.0 + t.1)
        \\    const arr: [2]i32 = .{ 10, 20 }
        \\    const r: ([]const i32, i32) = (arr, 5)
        \\    std.io.println(r.0[1] + r.1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\3
        \\4
        \\7
        \\7
        \\ok
        \\3
        \\25
        \\
    );
}

test "e2e: tuple destructuring and chained field access" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn pair() (i32, i32) {
        \\    return (7, 9)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: ((i32, i32), i32) = ((1, 2), 3)
        \\    std.io.println(t.0.1)
        \\    std.io.println(t.1)
        \\    const u: (i32, (i32, i32)) = .{ 4, .{ 5, 6 } }
        \\    std.io.println(u.1.0)
        \\    const (a, b): (i32, i32) = pair()
        \\    std.io.println(a + b)
        \\    const ((x, y), z): ((i32, i32), i32) = t
        \\    std.io.println(x)
        \\    std.io.println(y)
        \\    std.io.println(z)
        \\    var (m, n): (i32, i32) = (10, 20)
        \\    m = m + 1
        \\    std.io.println(m)
        \\    std.io.println(n)
        \\    const (_, keep): (i32, i32) = pair()
        \\    std.io.println(keep)
        \\    const (p, q): (i32, i32) = .{ 11, 12 }
        \\    std.io.println(p * q)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\2
        \\3
        \\5
        \\16
        \\1
        \\2
        \\3
        \\11
        \\20
        \\9
        \\132
        \\
    );
}

test "e2e: build errors for tuple destructuring" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const (a, b) = 5
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, src, "tuple destructuring requires an explicit type annotation");
}

test "e2e: generic structs, generic interfaces, and associated types" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Box = struct(comptime T: type) {
        \\    value: T,
        \\}
        \\fn (self: Box(i32)) get() i32 {
        \\    return self.value
        \\}
        \\const Pair = struct(comptime A: type, comptime B: type) {
        \\    first: A,
        \\    second: B,
        \\}
        \\const Node = struct(comptime T: type) {
        \\    value: T,
        \\    next: Optional(*Node(T)),
        \\}
        \\interface Mapper(comptime T: type) {
        \\    fn map(self: *Self, x: T) T
        \\}
        \\const AddOne = struct {
        \\    n: i32,
        \\}
        \\fn (self: *AddOne) map(x: i32) i32 {
        \\    return x + self.n
        \\}
        \\interface Source {
        \\    type Item
        \\    fn next(self: *Self) Optional(Self.Item)
        \\}
        \\const Counter = struct {
        \\    n: i32,
        \\}
        \\fn (self: *Counter) next() Optional(i32) {
        \\    self.n += 1
        \\    if (self.n > 2) {
        \\        return .{ .none }
        \\    }
        \\    return .{ .some = self.n }
        \\}
        \\fn take(comptime S: type where S: Source, s: *S) i32 {
        \\    var sum: i32 = 0
        \\    while (true) {
        \\        const v : Optional(i32) = s.next()
        \\        switch (v) {
        \\            .some as x => {
        \\                sum += x
        \\            },
        \\            .none => {
        \\                break
        \\            },
        \\        }
        \\    }
        \\    return sum
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b: Box(i32) = .{ .value = 5 }
        \\    std.io.println(b.value)
        \\    std.io.println(b.get())
        \\    const b2 : Box(i32) = Box(i32){ .value = 7 }
        \\    std.io.println(b2.value)
        \\    const p: Pair(i32, []const u8) = .{ .first = 3, .second = "hi" }
        \\    std.io.println(p.first)
        \\    std.io.println(p.second)
        \\    const bb: Box(Box(i32)) = .{ .value = .{ .value = 9 } }
        \\    std.io.println(bb.value.value)
        \\    var add : AddOne = AddOne{ .n = 10 }
        \\    const mi: Mapper(i32) = Mapper(i32).from(AddOne, &add)
        \\    std.io.println(mi.map(5))
        \\    var c : Counter = Counter{ .n = 0 }
        \\    std.io.println(take(Counter, &c))
        \\    const nd : Node(i32) = Node(i32){ .value = 1, .next = .{ .none } }
        \\    std.io.println(nd.value)
        \\    std.io.println(b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\5
        \\5
        \\7
        \\3
        \\hi
        \\9
        \\15
        \\3
        \\1
        \\Box{ .value = 5 }
        \\
    );
}

test "e2e: build errors for generic types and associated types" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const missing_args =
        \\const Box = struct(comptime T: type) {
        \\    value: T,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b: Box = .{ .value = 1 }
        \\    std.io.println(b.value)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, missing_args, "generic type 'Box' requires type arguments");

    const wrong_arity =
        \\const Pair = struct(comptime A: type, comptime B: type) {
        \\    first: A,
        \\    second: B,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Pair(i32) = .{ .first = 1, .second = 2 }
        \\    std.io.println(p.first)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, wrong_arity, "generic type 'Pair' expects 2 type argument(s), found 1");

    const constraint_fail =
        \\interface Show {
        \\    fn show(self: *Self) i32
        \\}
        \\const Wrap = struct(comptime T: type where T: Show) {
        \\    value: T,
        \\}
        \\const Plain = struct {
        \\    n: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const w: Wrap(Plain) = .{ .value = .{ .n = 1 } }
        \\    std.io.println(w.value.n)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, constraint_fail, "does not satisfy interface 'Show'");

    const dynamic_assoc =
        \\interface Source {
        \\    type Item
        \\    fn next(self: *Self) i32
        \\}
        \\const Counter = struct {
        \\    n: i32,
        \\}
        \\fn (self: *Counter) next() i32 {
        \\    return self.n
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var c : Counter = Counter{ .n = 1 }
        \\    const s: Source = Source.from(Counter, &c)
        \\    std.io.println(s.next())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, dynamic_assoc, "associated type");

    const assoc_mismatch =
        \\interface Source {
        \\    type Item
        \\    fn first(self: *Self) Optional(Self.Item)
        \\    fn second(self: *Self) Optional(Self.Item)
        \\}
        \\const Bad = struct {
        \\    n: i32,
        \\}
        \\fn (self: *Bad) first() Optional(i32) {
        \\    return .{ .some = 1 }
        \\}
        \\fn (self: *Bad) second() Optional(i64) {
        \\    return .{ .some = 2 }
        \\}
        \\fn take(comptime S: type where S: Source, s: *S) struct {} {
        \\    std.io.println(s.n)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var b : Bad = Bad{ .n = 0 }
        \\    take(Bad, &b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, assoc_mismatch, "does not satisfy interface 'Source'");
}

test "e2e: comptime functions, value parameters, and compile-time evaluation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\comptime fn fact(n: i64) i64 {
        \\    if (n <= 1) {
        \\        return 1
        \\    }
        \\    return n * fact(n - 1)
        \\}
        \\comptime fn add(a: i32, b: i32) i32 {
        \\    return a + b
        \\}
        \\fn square(x: i64) i64 {
        \\    return x * x
        \\}
        \\comptime fn sumSquares(n: i64) i64 {
        \\    var s: i64 = 0
        \\    var i: i64 = 0
        \\    while (i < n) {
        \\        s += square(i)
        \\        i += 1
        \\    }
        \\    return s
        \\}
        \\fn addN(comptime n: i32, x: i32) i32 {
        \\    return x + n
        \\}
        \\fn wrap(comptime T: type, comptime n: T, x: T) T {
        \\    return x + n
        \\}
        \\fn pick(comptime flag: bool, a: i32, b: i32) i32 {
        \\    if (flag) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn repeatSum(comptime n: usize, x: i32) i32 {
        \\    var sum: i32 = 0
        \\    var i: usize = 0
        \\    while (i < n) {
        \\        sum += x
        \\        i += 1
        \\    }
        \\    return sum
        \\}
        \\fn zeros(comptime n: usize) [n]i32 {
        \\    var a: [n]i32 = undefined
        \\    var i: usize = 0
        \\    while (i < n) {
        \\        a[i] = 0
        \\        i += 1
        \\    }
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f : i64 = comptime fact(5)
        \\    std.io.println(f)
        \\    const a: i32 = comptime add(2, 3)
        \\    std.io.println(a)
        \\    std.io.println(comptime sumSquares(4))
        \\    std.io.println(addN(4, 10))
        \\    std.io.println(addN(-2, 10))
        \\    std.io.println(wrap(i32, 7, 5))
        \\    std.io.println(pick(true, 1, 2))
        \\    std.io.println(pick(false, 1, 2))
        \\    std.io.println(repeatSum(4, 3))
        \\    const z : [3]i32 = zeros(3)
        \\    std.io.println(z.len)
        \\    std.io.println(z[0])
        \\    const mixed : i64 = 4 + comptime add(1, 3)
        \\    std.io.println(mixed)
        \\    const fl: f64 = comptime 1.5 + 2.25
        \\    std.io.println(fl)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\120
        \\5
        \\14
        \\14
        \\8
        \\12
        \\1
        \\2
        \\12
        \\3
        \\0
        \\8
        \\3.750000
        \\
    );
}

test "e2e: build errors for comptime evaluation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const runtime_call =
        \\comptime fn add(a: i32, b: i32) i32 {
        \\    return a + b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(add(1, 2))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, runtime_call, "comptime function 'add' can only be called in comptime context");

    const non_const_arg =
        \\fn addN(comptime n: i32, x: i32) i32 {
        \\    return x + n
        \\}
        \\fn show(k: i32) struct {} {
        \\    std.io.println(addN(k, 1))
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    show(2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, non_const_arg, "identifier 'k' is not a compile-time constant");

    const div_zero =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i64 = comptime 1 / 0
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, div_zero, "division by zero in comptime expression");

    const type_mismatch =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: bool = comptime 1 + 2
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, type_mismatch, "comptime value is not a bool");

    const const_assign =
        \\comptime fn bad(n: i64) i64 {
        \\    const x: i64 = n
        \\    x = 3
        \\    return x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(comptime bad(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, const_assign, "cannot assign to immutable variable 'x' in comptime expression");

    const range_fail =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i8 = comptime 200
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, range_fail, "comptime integer value 200 is out of range for type 'i8'");
}

test "e2e: pub struct fields and private field enforcement" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "util.klang",
        \\pub const Point = struct {
        \\    pub x: i32,
        \\    y: i32,
        \\}
        \\pub fn makePoint(x: i32) Point {
        \\    return Point{ .x = x, .y = x + 1 }
        \\}
        \\pub fn sumPoint(p: Point) i32 {
        \\    return p.x + p.y
        \\}
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: util.Point = util.makePoint(3)
        \\    std.io.println(p.x)
        \\    std.io.println(util.sumPoint(p))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("3\n7\n", try normalizeNewlines(arena, res.stdout));

    try writeNested(tmp.dir, "main.klang",
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: util.Point = util.makePoint(3)
        \\    std.io.println(p.y)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "field 'y' of struct 'Point' is private to its file");

    try writeNested(tmp.dir, "main.klang",
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: util.Point = .{ .x = 1, .y = 2 }
        \\    std.io.println(p.x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "field 'y' of struct 'Point' is private to its file");

    try writeNested(tmp.dir, "main.klang",
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    var p: util.Point = util.makePoint(3)
        \\    p.y = 9
        \\    std.io.println(p.x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "field 'y' of struct 'Point' is private to its file");
}

test "e2e: cross-package static struct methods" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");
    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/staticpkg\nversion v1.0.0\n");
    try writeNested(tmp.dir, "net/http.klang",
        \\pub const Point = struct {
        \\    pub x: i32,
        \\    y: i32,
        \\}
        \\pub fn Point.origin() Point {
        \\    return Point{ .x = 0, .y = 0 }
        \\}
        \\pub fn Point.withX(x: i32) Point {
        \\    return Point{ .x = x, .y = x + 1 }
        \\}
        \\fn Point.secret() Point {
        \\    return Point{ .x = 1, .y = 1 }
        \\}
        \\pub fn (self: *Point) bump(dx: i32) struct {} {
        \\    self.x += dx
        \\}
        \\pub fn sumPoint(p: Point) i32 {
        \\    return p.x + p.y
        \\}
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: http.Point = http.Point.origin()
        \\    std.io.println(p.x)
        \\    var q: http.Point = http.Point.withX(5)
        \\    q.bump(2)
        \\    std.io.println(q.x)
        \\    std.io.println(http.sumPoint(q))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("0\n7\n13\n", try normalizeNewlines(arena, res.stdout));

    try writeNested(tmp.dir, "main.klang",
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: http.Point = http.Point.secret()
        \\    std.io.println(p.x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "method 'secret' is private to its file");

    try writeNested(tmp.dir, "main.klang",
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: http.Point = http.Point.origin()
        \\    std.io.println(p.y)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "field 'y' of struct 'Point' is private to its file");
}

test "e2e: subpackage imports root package" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "net");
    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/rootimp\nversion v1.0.0\n");
    try writeNested(tmp.dir, "util.klang",
        \\pub fn base() i32 {
        \\    return 40
        \\}
        \\fn hidden() i32 {
        \\    return 1
        \\}
        \\
    );
    try writeNested(tmp.dir, "net/http.klang",
        \\from self import util as util
        \\pub fn value() i32 {
        \\    return util.base() + 2
        \\}
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from self import net/http as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("42\n", try normalizeNewlines(arena, res.stdout));

    try writeNested(tmp.dir, "net/http.klang",
        \\from self import util as util
        \\pub fn value() i32 {
        \\    return util.hidden()
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "function 'hidden' is private to its file");
}

test "e2e: interface value construction and dynamic Self dispatch" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Val {
        \\    fn add(self: Self, other: Self) Self
        \\    fn get(self: Self) i32
        \\}
        \\const Box = struct {
        \\    pub v: i32,
        \\}
        \\fn (self: Box) add(other: Box) Box {
        \\    return Box{ .v = self.v + other.v }
        \\}
        \\fn (self: Box) get() i32 {
        \\    return self.v
        \\}
        \\interface Counter {
        \\    fn inc(self: *Self) i32
        \\}
        \\const C = struct {
        \\    pub n: i32,
        \\}
        \\fn (self: *C) inc() i32 {
        \\    self.n += 1
        \\    return self.n
        \\}
        \\interface PtrVal {
        \\    fn sumPtr(self: *Self, other: *Self) i32
        \\}
        \\fn (self: *Box) sumPtr(other: *Box) i32 {
        \\    return self.v + other.v
        \\}
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\fn (self: i32) gt(other: i32) bool {
        \\    return self > other
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Val = Val.from(Box, Box{ .v = 3 })
        \\    const b: Val = Val.from(Box, .{ .v = 4 })
        \\    const c: Val = a.add(b)
        \\    std.io.println(c.get())
        \\    std.io.println(a.get())
        \\    const ctr: Counter = Counter.from(C, C{ .n = 0 })
        \\    std.io.println(ctr.inc())
        \\    std.io.println(ctr.inc())
        \\    const x: PtrVal = PtrVal.from(Box, Box{ .v = 10 })
        \\    const y: PtrVal = PtrVal.from(Box, Box{ .v = 20 })
        \\    std.io.println(x.sumPtr(&y))
        \\    const p: Ordered = Ordered.from(i32, 5)
        \\    const q: Ordered = Ordered.from(i32, 8)
        \\    std.io.println(p.gt(q))
        \\    std.io.println(q.gt(p))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\7
        \\3
        \\1
        \\2
        \\30
        \\false
        \\true
        \\
    );

    const nested_self =
        \\interface Nested {
        \\    fn list(self: Self) []Self
        \\}
        \\const X = struct {
        \\    v: i32,
        \\}
        \\fn (self: X) list() []X {
        \\    var items: [1]X = .{ X{ .v = 1 } }
        \\    return items[0..1]
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const n: Nested = Nested.from(X, X{ .v = 1 })
        \\    std.io.println(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, nested_self, "1\n");
}

test "e2e: build.klang directives and extra executables" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/build65\nversion v1.0.0\n");
    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("main")
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try writeNested(tmp.dir, "tool.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("tool")
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    const target: std.Build.Target = b.standardTargetOptions(.{})
        \\    const app: std.Build.Artifact = b.addExecutable(.{ .name = "custom", .root_source_file = "main.klang", .target = target })
        \\    const tool: std.Build.Artifact = b.addExecutable(.{ .name = "tool", .root_source_file = "tool.klang", .target = target })
        \\    b.installArtifact(app)
        \\    b.installArtifact(tool)
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try tmp.dir.access(io, ".klang/out/custom.ll", .{});
    try tmp.dir.access(io, ".klang/out/custom.obj", .{});
    try tmp.dir.access(io, try exeRelNamed(arena, "custom"), .{});
    try tmp.dir.access(io, ".klang/out/tool.ll", .{});
    try tmp.dir.access(io, ".klang/out/tool.obj", .{});
    try tmp.dir.access(io, try exeRelNamed(arena, "tool"), .{});
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, try exeRelNamed(arena, "build65"), .{}));

    const run_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("main\n", try normalizeNewlines(arena, run_res.stdout));

    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    b.nope()
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "'std.Build' has no method 'nope' (supported: standardTargetOptions, addExecutable, installArtifact, linkLib)");

    try writeNested(tmp.dir, "build.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "build.klang requires 'pub fn build(b: *std.Build) struct {}'");

    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    const target: std.Build.Target = b.standardTargetOptions(.{})
        \\    const tool: std.Build.Artifact = b.addExecutable(.{ .name = "tool", .root_source_file = "missing.klang", .target = target })
        \\    b.installArtifact(tool)
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "executable 'tool' root source file 'missing.klang' not found");

    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    const target: std.Build.Target = b.standardTargetOptions(.{})
        \\    const app: std.Build.Artifact = b.addExecutable(.{ .name = "bad/name", .root_source_file = "main.klang", .target = target })
        \\    b.installArtifact(app)
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "invalid artifact name 'bad/name'");

    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    const x: i64 = nope
        \\    std.io.println(x)
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "undefined identifier 'nope'");
}

test "e2e: build.klang uses std.Build api" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/build126\nversion v1.0.0\n");
    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("app")
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    std.io.println("debug output")
        \\    const target: std.Build.Target = b.standardTargetOptions(.{})
        \\    const app: std.Build.Artifact = b.addExecutable(.{ .name = "hello", .root_source_file = "main.klang", .target = target })
        \\    b.installArtifact(app)
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try tmp.dir.access(io, ".klang/out/hello.ll", .{});
    try tmp.dir.access(io, try exeRelNamed(arena, "hello"), .{});

    const run_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("app\n", try normalizeNewlines(arena, run_res.stdout));
}

test "e2e: reject invalid build.klang signature" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/badbuild\nversion v1.0.0\n");
    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try writeNested(tmp.dir, "build.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "build.klang requires 'pub fn build(b: *std.Build) struct {}'");
}

test "e2e: reject duplicate and uninstalled build artifacts" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/badartifact\nversion v1.0.0\n");
    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    const target: std.Build.Target = b.standardTargetOptions(.{})
        \\    const a: std.Build.Artifact = b.addExecutable(.{ .name = "dup", .root_source_file = "main.klang", .target = target })
        \\    const c: std.Build.Artifact = b.addExecutable(.{ .name = "dup", .root_source_file = "main.klang", .target = target })
        \\    b.installArtifact(a)
        \\    b.installArtifact(c)
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "duplicate artifact name 'dup'");

    try writeNested(tmp.dir, "build.klang",
        \\pub fn build(b: *std.Build) struct {} {
        \\    const target: std.Build.Target = b.standardTargetOptions(.{})
        \\    const app: std.Build.Artifact = b.addExecutable(.{ .name = "tool", .root_source_file = "main.klang", .target = target })
        \\    std.io.println(app.name)
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "build.klang registered executables but did not call b.installArtifact");
}

test "e2e: extern functions, inline asm, and static library consumption" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/ext66\nversion v1.0.0\n");
    try writeNested(tmp.dir, "main.klang",
        \\extern fn abs(x: i32) i32
        \\extern fn puts(s: *const u8) i32
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(abs(-5))
        \\    const s: []const u8 = "hello"
        \\    const p: *const u8 = &s[0]
        \\    puts(p)
        \\    asm("nop")
        \\    std.io.println("done")
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("5\nhello\ndone\n", try normalizeNewlines(arena, res.stdout));
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/ext66.ll", arena, .limited(1 << 20));
    try expectContains(ir, "call void asm sideeffect \"nop\"");
    try expectContains(ir, "declare i32 @abs(i32)");

    try tmp.dir.deleteFile(io, "main.klang");
    tmp.dir.deleteFile(io, "klang.lock") catch {};
    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/liba\nversion v1.0.0\n");
    try writeNested(tmp.dir, "lib.klang",
        \\pub extern fn lib_add(a: i32, b: i32) i32 {
        \\    return a + b
        \\}
        \\pub extern fn lib_mul(a: i32, b: i32) i32 {
        \\    return a * b
        \\}
        \\
    );
    const lib_res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(lib_res.stdout);
    defer gpa.free(lib_res.stderr);
    try expectExit(lib_res, 0);
    const lib_suffix = if (builtin.os.tag == .windows) ".lib" else ".a";
    try tmp.dir.access(io, try std.fmt.allocPrint(arena, ".klang/out/liba{s}", .{lib_suffix}), .{});
    const lib_ir = try tmp.dir.readFileAlloc(io, ".klang/out/liba.ll", arena, .limited(1 << 20));
    try expectContains(lib_ir, "define i32 @lib_add(i32 %arg.0, i32 %arg.1)");

    try tmp.dir.deleteFile(io, "lib.klang");
    tmp.dir.deleteFile(io, "klang.lock") catch {};
    try writeNested(tmp.dir, "klang.mod", "module github.com/user1/app66\nversion v1.0.0\n");
    try writeNested(tmp.dir, "build.klang", try std.fmt.allocPrint(arena,
        \\pub fn build(b: *std.Build) struct {{}} {{
        \\    b.linkLib(".klang/out/liba{s}")
        \\}}
        \\
    , .{lib_suffix}));
    try writeNested(tmp.dir, "main.klang",
        \\extern fn lib_add(a: i32, b: i32) i32
        \\extern fn lib_mul(a: i32, b: i32) i32
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(lib_add(3, 4))
        \\    std.io.println(lib_mul(6, 7))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const app_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(app_res.stdout);
    defer gpa.free(app_res.stderr);
    try expectExit(app_res, 0);
    try std.testing.expectEqualStrings("7\n42\n", try normalizeNewlines(arena, app_res.stdout));

    try writeNested(tmp.dir, "main.klang",
        \\extern fn abs(x: i32) i32
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f : fn(i32) i32 = abs
        \\    std.io.println(f(-1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const fv_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(fv_res.stdout);
    defer gpa.free(fv_res.stderr);
    try expectExit(fv_res, 0);
    try std.testing.expectEqualStrings("1\n", try normalizeNewlines(arena, fv_res.stdout));

    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    asm(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "'asm' requires a string literal");
}

test "e2e: DWARF debug info generation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeProject(&tmp,
        \\fn add(a: i32, b: i32) i32 {
        \\    const sum: i32 = a + b
        \\    return sum
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const result: i32 = add(2, 3)
        \\    std.io.println(result)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "!llvm.dbg.cu = !{!1}");
    try expectContains(ir, "!llvm.module.flags = !{!3, !4}");
    try expectContains(ir, "Dwarf Version\", i32 4");
    try expectContains(ir, "Debug Info Version\", i32 3");
    try expectContains(ir, "DICompileUnit(language: DW_LANG_C99");
    try expectContains(ir, "DISubprogram(name: \"main\"");
    try expectContains(ir, "define i32 @main() !dbg !");
    try expectContains(ir, "!DILocalVariable(name: \"a\"");
    try expectContains(ir, "!DILocalVariable(name: \"sum\"");
    try expectContains(ir, "!DILocalVariable(name: \"result\"");
    try expectContains(ir, "llvm.dbg.declare(metadata ptr");
    try expectContains(ir, "!DILocation(line: 2, column:");
    try expectContains(ir, "!DILocation(line: 6, column:");
    try expectContains(ir, "DIBasicType(name: \"i32\"");

    const linux_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86_64-linux" });
    defer gpa.free(linux_res.stdout);
    defer gpa.free(linux_res.stderr);
    try expectExit(linux_res, 0);
    const obj = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.obj", arena, .limited(1 << 22));
    try expectContains(obj, ".debug_info");
}

test "e2e: incremental compilation and LTO" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const source_a =
        \\fn dead_helper() i32 {
        \\    return 99
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, source_a);
    const first = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(first.stdout);
    defer gpa.free(first.stderr);
    try expectExit(first, 0);
    const ll_rel = ".klang/out/myapp.ll";
    const cache_rel = ".klang/out/myapp.cache";
    const ll_a = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(ll_a, "dead_helper");
    _ = try tmp.dir.statFile(io, cache_rel, .{});

    try tmp.dir.writeFile(io, .{ .sub_path = ll_rel, .data = "SENTINEL" });
    const second = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(second.stdout);
    defer gpa.free(second.stderr);
    try expectExit(second, 0);
    const ll_cached = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try std.testing.expectEqualStrings("SENTINEL", ll_cached);

    const source_b =
        \\fn dead_helper() i32 {
        \\    return 99
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, source_b);
    const third = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(third.stdout);
    defer gpa.free(third.stderr);
    try expectExit(third, 0);
    const ll_b = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(ll_b, "Generated by klang");
    try expectContains(ll_b, "dead_helper");

    const exe_rel = try exeRel(arena);
    try tmp.dir.deleteFile(io, exe_rel);
    const relink = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(relink.stdout);
    defer gpa.free(relink.stderr);
    try expectExit(relink, 0);
    _ = try tmp.dir.statFile(io, exe_rel, .{});

    try tmp.dir.writeFile(io, .{ .sub_path = ll_rel, .data = "SENTINEL" });
    const opt_change = try runKlang(arena, tmp.dir, &.{ "build", "-Doptimize=ReleaseFast" });
    defer gpa.free(opt_change.stdout);
    defer gpa.free(opt_change.stderr);
    try expectExit(opt_change, 0);
    const ll_opt = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(ll_opt, "Generated by klang");

    const lto_build = try runKlang(arena, tmp.dir, &.{ "build", "-Dlto" });
    defer gpa.free(lto_build.stdout);
    defer gpa.free(lto_build.stderr);
    try expectExit(lto_build, 0);
    const ll_lto = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(ll_lto, "define internal i32 @dead_helper");
    const obj_lto = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.obj", arena, .limited(1 << 22));
    if (std.mem.indexOf(u8, obj_lto, "dead_helper") != null) {
        return error.TestUnexpectedResult;
    }
    const bc_lto = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.bc", arena, .limited(1 << 22));
    try std.testing.expect(bc_lto.len >= 2);
    try std.testing.expectEqual(@as(u8, 'B'), bc_lto[0]);
    try std.testing.expectEqual(@as(u8, 'C'), bc_lto[1]);

    const lto_run = try runKlang(arena, tmp.dir, &.{ "run", "-Dlto" });
    defer gpa.free(lto_run.stdout);
    defer gpa.free(lto_run.stderr);
    try expectExit(lto_run, 0);
    try std.testing.expectEqualStrings("", lto_run.stderr);
    try std.testing.expectEqualStrings("2\n", try normalizeNewlines(arena, lto_run.stdout));

    const bad_lto = try runKlang(arena, tmp.dir, &.{ "build", "-Dlto=maybe" });
    defer gpa.free(bad_lto.stdout);
    defer gpa.free(bad_lto.stderr);
    try expectExit(bad_lto, 2);
    try expectContains(bad_lto.stderr, "invalid lto value");
}

test "e2e: registry downloads with semver ranges, signatures, and concurrency" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    const kp = try testSigningKey();
    const pk_bytes = kp.public_key.toBytes();
    const pubkey_hex = try hexLower(arena, &pk_bytes);

    const alpha_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/alpha\nversion v1.3.0\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 13\n}\n" },
    });
    const alpha_sig = try hexLower(arena, &(try kp.sign(alpha_bundle, null)).toBytes());
    const beta_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/beta\nversion v1.2.5\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 25\n}\n" },
    });
    const beta_sig = try hexLower(arena, &(try kp.sign(beta_bundle, null)).toBytes());

    const alpha_versions = "v1.0.0\nv1.3.0\nv2.0.0\n";
    const beta_versions = "v1.2.0\nv1.2.5\nv1.3.0\n";
    const alpha_versions_sig = try hexLower(arena, &(try kp.sign(alpha_versions, null)).toBytes());
    const beta_versions_sig = try hexLower(arena, &(try kp.sign(beta_versions, null)).toBytes());
    const routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/alpha/versions", .body = alpha_versions },
        .{ .path = "/mod/github.com/user1/alpha/versions.sig", .body = alpha_versions_sig },
        .{ .path = "/mod/github.com/user1/beta/versions", .body = beta_versions },
        .{ .path = "/mod/github.com/user1/beta/versions.sig", .body = beta_versions_sig },
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.3.0.klpkg", .body = alpha_bundle, .delay_ms = 120 },
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.3.0.sig", .body = alpha_sig, .delay_ms = 120 },
        .{ .path = "/mod/github.com/user1/beta/@v/v1.2.5.klpkg", .body = beta_bundle, .delay_ms = 120 },
        .{ .path = "/mod/github.com/user1/beta/@v/v1.2.5.sig", .body = beta_sig, .delay_ms = 120 },
    };
    var srv = try startTestServer(arena, 39171, &routes, 8);
    const registry_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{srv.port});
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app69
        \\version v1.0.0
        \\require (
        \\    github.com/user1/alpha ^1.0.0
        \\    github.com/user1/beta ~1.2.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/alpha import lib as alpha
        \\from github.com/user1/beta import lib as beta
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(alpha.value())
        \\    std.io.println(beta.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const got = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, registry_url, pubkey_hex);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    srv.thread.join();
    srv.server.deinit(io);
    try expectExit(got, 0);
    try std.testing.expectEqualStrings("", got.stderr);
    const manifest_text = try tmp.dir.readFileAlloc(io, "klang.mod", arena, .limited(1 << 20));
    try expectContains(manifest_text, "github.com/user1/alpha v1.3.0");
    try expectContains(manifest_text, "github.com/user1/beta v1.2.5");
    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/alpha v1.3.0 h1:");
    try expectContains(lock_text, "github.com/user1/beta v1.2.5 h1:");
    try std.testing.expect(srv.ctx.max_active >= 2);

    const run_res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("13\n25\n", try normalizeNewlines(arena, run_res.stdout));

    const gamma_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/gamma\nversion v1.0.0\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 1\n}\n" },
    });
    const bad_sig = try hexLower(arena, &(try kp.sign("tampered", null)).toBytes());
    const bad_routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/gamma/@v/v1.0.0.klpkg", .body = gamma_bundle },
        .{ .path = "/mod/github.com/user1/gamma/@v/v1.0.0.sig", .body = bad_sig },
    };
    var bad_srv = try startTestServer(arena, 39172, &bad_routes, 2);
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app69
        \\version v1.0.0
        \\require (
        \\    github.com/user1/gamma v1.0.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/gamma import lib as gamma
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(gamma.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const bad_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{bad_srv.port});
    const bad = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, bad_url, pubkey_hex);
    defer gpa.free(bad.stdout);
    defer gpa.free(bad.stderr);
    bad_srv.thread.join();
    bad_srv.server.deinit(io);
    try expectExit(bad, 1);
    try expectContains(bad.stderr, "package signature verification failed for 'github.com/user1/gamma@v1.0.0'");
    if (cache.dir.openDir(io, "pkg/mod/github.com/user1/gamma/v1.0.0", .{})) |d| {
        var dir = d;
        dir.close(io);
        return error.TestUnexpectedResult;
    } else |_| {}

    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app69
        \\version v1.0.0
        \\require (
        \\    github.com/user1/gamma v1.0.0
        \\)
        \\
    );
    const no_key = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, "http://127.0.0.1:39173", null);
    defer gpa.free(no_key.stdout);
    defer gpa.free(no_key.stderr);
    try expectExit(no_key, 1);
    try expectContains(no_key.stderr, "KLANG_REGISTRY_PUBKEY must be set");

    const range_versions = "v1.0.0\nv1.3.0\nv2.0.0\n";
    const range_versions_sig = try hexLower(arena, &(try kp.sign(range_versions, null)).toBytes());
    const range_routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/alpha/versions", .body = range_versions },
        .{ .path = "/mod/github.com/user1/alpha/versions.sig", .body = range_versions_sig },
    };
    var range_srv = try startTestServer(arena, 39174, &range_routes, 2);
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app69
        \\version v1.0.0
        \\require (
        \\    github.com/user1/alpha ^9.0.0
        \\)
        \\
    );
    const range_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{range_srv.port});
    const no_match = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, range_url, pubkey_hex);
    defer gpa.free(no_match.stdout);
    defer gpa.free(no_match.stderr);
    range_srv.thread.join();
    range_srv.server.deinit(io);
    try expectExit(no_match, 1);
    try expectContains(no_match.stderr, "no version of 'github.com/user1/alpha' satisfies '^9.0.0'");

    const bad_versions_sig = try hexLower(arena, &(try kp.sign("tampered", null)).toBytes());
    const bad_version_routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/alpha/versions", .body = range_versions },
        .{ .path = "/mod/github.com/user1/alpha/versions.sig", .body = bad_versions_sig },
    };
    var bad_version_srv = try startTestServer(arena, 39176, &bad_version_routes, 2);
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app69
        \\version v1.0.0
        \\require (
        \\    github.com/user1/alpha ^1.0.0
        \\)
        \\
    );
    const bad_version_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{bad_version_srv.port});
    const bad_versions = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, bad_version_url, pubkey_hex);
    defer gpa.free(bad_versions.stdout);
    defer gpa.free(bad_versions.stderr);
    bad_version_srv.thread.join();
    bad_version_srv.server.deinit(io);
    try expectExit(bad_versions, 1);
    try expectContains(bad_versions.stderr, "signature verification failed for versions list of 'github.com/user1/alpha'");
}

test "e2e: transitive dependency version ranges" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    const kp = try testSigningKey();
    const pk_bytes = kp.public_key.toBytes();
    const pubkey_hex = try hexLower(arena, &pk_bytes);

    const alpha_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/alpha\nversion v1.0.0\nrequire (\n    github.com/user1/beta ^1.0.0\n)\n" },
        .{ .path = "lib.klang", .content = "from github.com/user1/beta import lib as beta\npub fn value() i32 {\n    return beta.value() + 1\n}\n" },
    });
    const alpha_sig = try hexLower(arena, &(try kp.sign(alpha_bundle, null)).toBytes());
    const beta_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/beta\nversion v1.2.5\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 25\n}\n" },
    });
    const beta_sig = try hexLower(arena, &(try kp.sign(beta_bundle, null)).toBytes());
    const beta_versions = "v1.0.0\nv1.2.5\nv2.0.0\n";
    const beta_versions_sig = try hexLower(arena, &(try kp.sign(beta_versions, null)).toBytes());
    const routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.0.0.klpkg", .body = alpha_bundle },
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.0.0.sig", .body = alpha_sig },
        .{ .path = "/mod/github.com/user1/beta/versions", .body = beta_versions },
        .{ .path = "/mod/github.com/user1/beta/versions.sig", .body = beta_versions_sig },
        .{ .path = "/mod/github.com/user1/beta/@v/v1.2.5.klpkg", .body = beta_bundle },
        .{ .path = "/mod/github.com/user1/beta/@v/v1.2.5.sig", .body = beta_sig },
    };
    var srv = try startTestServer(arena, 39175, &routes, 6);
    const registry_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{srv.port});
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app86
        \\version v1.0.0
        \\require (
        \\    github.com/user1/alpha v1.0.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/alpha import lib as alpha
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(alpha.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const got = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, registry_url, pubkey_hex);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    srv.thread.join();
    srv.server.deinit(io);
    try expectExit(got, 0);
    try std.testing.expectEqualStrings("", got.stderr);
    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/alpha v1.0.0 h1:");
    try expectContains(lock_text, "github.com/user1/beta v1.2.5 h1:");
    const run_res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("26\n", try normalizeNewlines(arena, run_res.stdout));
}

test "e2e: transitive dependency version conflict" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    const kp = try testSigningKey();
    const pk_bytes = kp.public_key.toBytes();
    const pubkey_hex = try hexLower(arena, &pk_bytes);

    const alpha_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/alpha\nversion v1.0.0\nrequire (\n    github.com/user1/beta v1.2.5\n)\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 1\n}\n" },
    });
    const alpha_sig = try hexLower(arena, &(try kp.sign(alpha_bundle, null)).toBytes());
    const gamma_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/gamma\nversion v1.0.0\nrequire (\n    github.com/user1/beta v1.3.0\n)\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 2\n}\n" },
    });
    const gamma_sig = try hexLower(arena, &(try kp.sign(gamma_bundle, null)).toBytes());
    const routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.0.0.klpkg", .body = alpha_bundle },
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.0.0.sig", .body = alpha_sig },
        .{ .path = "/mod/github.com/user1/gamma/@v/v1.0.0.klpkg", .body = gamma_bundle },
        .{ .path = "/mod/github.com/user1/gamma/@v/v1.0.0.sig", .body = gamma_sig },
    };
    var srv = try startTestServer(arena, 39177, &routes, 4);
    const registry_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{srv.port});
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app89
        \\version v1.0.0
        \\require (
        \\    github.com/user1/alpha v1.0.0
        \\    github.com/user1/gamma v1.0.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/alpha import lib as alpha
        \\from github.com/user1/gamma import lib as gamma
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(alpha.value() + gamma.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const got = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, registry_url, pubkey_hex);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    srv.thread.join();
    srv.server.deinit(io);
    try expectExit(got, 1);
    try expectContains(got.stderr, "dependency conflict for 'github.com/user1/beta': 'v1.2.5' and 'v1.3.0'");
}

test "e2e: dependency conflict resolution minimal version" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    const kp = try testSigningKey();
    const pk_bytes = kp.public_key.toBytes();
    const pubkey_hex = try hexLower(arena, &pk_bytes);

    const alpha_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/alpha\nversion v1.0.0\nrequire (\n    github.com/user1/beta ^1.0.0\n)\n" },
        .{ .path = "lib.klang", .content = "from github.com/user1/beta import lib as beta\npub fn value() i32 {\n    return beta.value() + 1\n}\n" },
    });
    const alpha_sig = try hexLower(arena, &(try kp.sign(alpha_bundle, null)).toBytes());
    const gamma_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/gamma\nversion v1.0.0\nrequire (\n    github.com/user1/beta >=1.1.0\n)\n" },
        .{ .path = "lib.klang", .content = "from github.com/user1/beta import lib as beta\npub fn value() i32 {\n    return beta.value() + 2\n}\n" },
    });
    const gamma_sig = try hexLower(arena, &(try kp.sign(gamma_bundle, null)).toBytes());
    const beta_versions = "v1.1.0\nv1.2.5\nv1.3.0\n";
    const beta_versions_sig = try hexLower(arena, &(try kp.sign(beta_versions, null)).toBytes());
    const beta_bundle = try makeBundle(arena, &.{
        .{ .path = "klang.mod", .content = "module github.com/user1/beta\nversion v1.1.0\n" },
        .{ .path = "lib.klang", .content = "pub fn value() i32 {\n    return 10\n}\n" },
    });
    const beta_sig = try hexLower(arena, &(try kp.sign(beta_bundle, null)).toBytes());
    const routes = [_]TestRoute{
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.0.0.klpkg", .body = alpha_bundle },
        .{ .path = "/mod/github.com/user1/alpha/@v/v1.0.0.sig", .body = alpha_sig },
        .{ .path = "/mod/github.com/user1/gamma/@v/v1.0.0.klpkg", .body = gamma_bundle },
        .{ .path = "/mod/github.com/user1/gamma/@v/v1.0.0.sig", .body = gamma_sig },
        .{ .path = "/mod/github.com/user1/beta/versions", .body = beta_versions },
        .{ .path = "/mod/github.com/user1/beta/versions.sig", .body = beta_versions_sig },
        .{ .path = "/mod/github.com/user1/beta/@v/v1.1.0.klpkg", .body = beta_bundle },
        .{ .path = "/mod/github.com/user1/beta/@v/v1.1.0.sig", .body = beta_sig },
    };
    var srv = try startTestServer(arena, 39178, &routes, 8);
    const registry_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{srv.port});
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app90
        \\version v1.0.0
        \\require (
        \\    github.com/user1/alpha v1.0.0
        \\    github.com/user1/gamma v1.0.0
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/alpha import lib as alpha
        \\from github.com/user1/gamma import lib as gamma
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(alpha.value() + gamma.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const got = try runKlangEnvRegistry(arena, tmp.dir, &.{"get"}, cache_path, registry_url, pubkey_hex);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    srv.thread.join();
    srv.server.deinit(io);
    try expectExit(got, 0);
    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/beta v1.1.0 h1:");
    const run_res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("23\n", try normalizeNewlines(arena, run_res.stdout));
}

test "e2e: git dependency fetch via klang get" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var repo = std.testing.tmpDir(.{});
    defer repo.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);
    var repo_buf: [4096]u8 = undefined;
    const repo_len = try repo.dir.realPath(io, &repo_buf);
    const repo_path = try arena.dupe(u8, repo_buf[0..repo_len]);

    try writeNested(repo.dir, "klang.mod",
        \\module github.com/user1/gitlib
        \\version v1.0.0
        \\
    );
    try writeNested(repo.dir, "lib.klang",
        \\pub fn answer() i32 {
        \\    return 42
        \\}
        \\
    );
    const init_res = try runTool(arena, repo.dir, &.{ "git", "init" });
    try expectExit(init_res, 0);
    const add_res = try runTool(arena, repo.dir, &.{ "git", "add", "." });
    try expectExit(add_res, 0);
    const commit_res = try runTool(arena, repo.dir, &.{ "git", "-c", "user.name=klang", "-c", "user.email=klang@example.com", "commit", "-m", "init" });
    try expectExit(commit_res, 0);
    const rev_res = try runTool(arena, repo.dir, &.{ "git", "rev-parse", "HEAD" });
    try expectExit(rev_res, 0);
    const commit = std.mem.trim(u8, rev_res.stdout, " \t\r\n");

    const manifest = try std.fmt.allocPrint(arena,
        \\module github.com/user1/app69git
        \\version v1.0.0
        \\require (
        \\    github.com/user1/gitlib v1.0.0 git {s} ref {s}
        \\)
        \\
    , .{ repo_path, commit });
    try writeNested(tmp.dir, "klang.mod", manifest);
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/gitlib import lib as gitlib
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(gitlib.answer())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const got = try runKlangEnv(arena, tmp.dir, &.{"get"}, cache_path);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    try expectExit(got, 0);
    try std.testing.expectEqualStrings("", got.stderr);
    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/gitlib v1.0.0 h1:");
    const cached_lib = try cache.dir.readFileAlloc(io, "pkg/mod/github.com/user1/gitlib/v1.0.0/lib.klang", arena, .limited(1 << 20));
    try expectContains(cached_lib, "answer");
    const run_res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("42\n", try normalizeNewlines(arena, run_res.stdout));
}

test "e2e: git shallow clone with submodules" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var repo = std.testing.tmpDir(.{});
    defer repo.cleanup();
    var sub = std.testing.tmpDir(.{});
    defer sub.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);
    var repo_buf: [4096]u8 = undefined;
    const repo_len = try repo.dir.realPath(io, &repo_buf);
    const repo_path = try arena.dupe(u8, repo_buf[0..repo_len]);
    var sub_buf: [4096]u8 = undefined;
    const sub_len = try sub.dir.realPath(io, &sub_buf);
    const sub_path = try arena.dupe(u8, sub_buf[0..sub_len]);

    const sub_url_raw = try arena.dupe(u8, sub_path);
    for (sub_url_raw) |*c| {
        if (c.* == '\\') c.* = '/';
    }
    const sub_url = if (sub_url_raw[0] == '/') try std.fmt.allocPrint(arena, "file://{s}", .{sub_url_raw}) else try std.fmt.allocPrint(arena, "file:///{s}", .{sub_url_raw});
    const repo_url_raw = try arena.dupe(u8, repo_path);
    for (repo_url_raw) |*c| {
        if (c.* == '\\') c.* = '/';
    }
    const repo_url = if (repo_url_raw[0] == '/') try std.fmt.allocPrint(arena, "file://{s}", .{repo_url_raw}) else try std.fmt.allocPrint(arena, "file:///{s}", .{repo_url_raw});

    try writeNested(sub.dir, "note.txt", "submodule-data");
    try expectExit(try runTool(arena, sub.dir, &.{ "git", "init" }), 0);
    try expectExit(try runTool(arena, sub.dir, &.{ "git", "add", "." }), 0);
    try expectExit(try runTool(arena, sub.dir, &.{ "git", "-c", "user.name=klang", "-c", "user.email=klang@example.com", "commit", "-m", "sub" }), 0);

    try writeNested(repo.dir, "klang.mod", "module github.com/user1/gitsub\nversion v1.0.0\n");
    try writeNested(repo.dir, "lib.klang", "pub fn answer() i32 {\n    return 42\n}\n");
    try expectExit(try runTool(arena, repo.dir, &.{ "git", "init" }), 0);
    try expectExit(try runTool(arena, repo.dir, &.{ "git", "-c", "protocol.file.allow=always", "submodule", "add", sub_url, "vendor/sub" }), 0);
    try expectExit(try runTool(arena, repo.dir, &.{ "git", "add", "." }), 0);
    try expectExit(try runTool(arena, repo.dir, &.{ "git", "-c", "user.name=klang", "-c", "user.email=klang@example.com", "commit", "-m", "first" }), 0);
    const rev1 = try runTool(arena, repo.dir, &.{ "git", "rev-parse", "HEAD" });
    try expectExit(rev1, 0);
    const first_commit = try arena.dupe(u8, std.mem.trim(u8, rev1.stdout, " \t\r\n"));

    try writeNested(repo.dir, "lib.klang", "pub fn answer() i32 {\n    return 99\n}\n");
    try expectExit(try runTool(arena, repo.dir, &.{ "git", "add", "." }), 0);
    try expectExit(try runTool(arena, repo.dir, &.{ "git", "-c", "user.name=klang", "-c", "user.email=klang@example.com", "commit", "-m", "second" }), 0);

    const manifest = try std.fmt.allocPrint(arena,
        \\module github.com/user1/app85git
        \\version v1.0.0
        \\require (
        \\    github.com/user1/gitsub v1.0.0 git {s} ref {s}
        \\)
        \\
    , .{ repo_url, first_commit });
    try writeNested(tmp.dir, "klang.mod", manifest);
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/gitsub import lib as gitsub
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(gitsub.answer())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const got = try runKlangEnv(arena, tmp.dir, &.{"get"}, cache_path);
    defer gpa.free(got.stdout);
    defer gpa.free(got.stderr);
    try expectExit(got, 0);
    const cached_lib = try cache.dir.readFileAlloc(io, "pkg/mod/github.com/user1/gitsub/v1.0.0/lib.klang", arena, .limited(1 << 20));
    try expectContains(cached_lib, "return 42");
    const cached_sub = try cache.dir.readFileAlloc(io, "pkg/mod/github.com/user1/gitsub/v1.0.0/vendor/sub/note.txt", arena, .limited(1 << 20));
    try std.testing.expectEqualStrings("submodule-data", cached_sub);
    if (cache.dir.openDir(io, "pkg/mod/github.com/user1/gitsub/v1.0.0/vendor/sub/.git", .{})) |d| {
        var dir = d;
        dir.close(io);
        return error.TestUnexpectedResult;
    } else |_| {}
    const run_res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("42\n", try normalizeNewlines(arena, run_res.stdout));
}

test "e2e: cross-target threads/tasks and Windows newline normalization" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn worker(x: i32) Result(struct {}, WorkerError) {
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\fn compute(x: i32) Result(i32, WorkerError) {
        \\    return .{ .ok = x + 1 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 7 })
        \\    switch (t) {
        \\        .ok as h => {
        \\            const jr : Result(struct {}, ThreadError) = h.join()
        \\            switch (jr) {
        \\                .ok => std.io.println(7),
        \\                .err => return .{ .ok = .{} },
        \\            }
        \\        },
        \\        .err => return .{ .ok = .{} },
        \\    }
        \\    const task : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 41 })
        \\    switch (task) {
        \\        .ok as h => {
        \\            switch (h.join()) {
        \\                .ok as v => std.io.println(v),
        \\                .err => return .{ .ok = .{} },
        \\            }
        \\        },
        \\        .err => return .{ .ok = .{} },
        \\    }
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 99 })
        \\    switch (std.async.run(fut)) {
        \\        .ok as v => std.io.println(v),
        \\        .err => return .{ .ok = .{} },
        \\    }
        \\    const m : std.sync.Mutex = std.sync.Mutex.init()
        \\    m.lock()
        \\    m.unlock()
        \\    m.deinit()
        \\    std.io.println("done")
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const run_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("", run_res.stderr);
    try std.testing.expectEqualStrings("7\n7\n42\n100\ndone\n", run_res.stdout);

    const ll_rel = ".klang/out/myapp.ll";
    const win_build = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86_64-windows" });
    defer gpa.free(win_build.stdout);
    defer gpa.free(win_build.stderr);
    try expectExit(win_build, 0);
    const win_ir = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(win_ir, "declare i32 @_setmode(i32, i32)");
    try expectContains(win_ir, "call i32 @_setmode(i32 1, i32 32768)");

    const linux_build = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86_64-linux" });
    defer gpa.free(linux_build.stdout);
    defer gpa.free(linux_build.stderr);
    try expectExit(linux_build, 0);
    const linux_ir = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(linux_ir, "declare i32 @pthread_join(i64, ptr)");
    try expectContains(linux_ir, "@klang.runtime.submit");
    if (std.mem.indexOf(u8, linux_ir, "_setmode") != null) return error.TestUnexpectedResult;

    const x86_build = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86-linux" });
    defer gpa.free(x86_build.stdout);
    defer gpa.free(x86_build.stderr);
    try expectExit(x86_build, 0);
    const x86_ir = try tmp.dir.readFileAlloc(io, ll_rel, arena, .limited(1 << 20));
    try expectContains(x86_ir, "declare i32 @pthread_join(i32, ptr)");
    try expectContains(x86_ir, "@pthread_join(i32");
}

test "e2e: run repository examples" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const repo_dir = Io.Dir.cwd();
    const examples = [_]struct { name: []const u8, expected: []const u8 }{
        .{ .name = "generics", .expected = "5\n14\n" },
        .{ .name = "errors", .expected = "42\nEmpty\n5\n0\n" },
        .{ .name = "concurrency", .expected = "42\n10\nok\n" },
    };
    for (examples) |ex| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        const manifest_path = try std.fmt.allocPrint(arena, "examples/{s}/klang.mod", .{ex.name});
        const main_path = try std.fmt.allocPrint(arena, "examples/{s}/main.klang", .{ex.name});
        const manifest = try repo_dir.readFileAlloc(io, manifest_path, arena, .limited(1 << 20));
        const main_src = try repo_dir.readFileAlloc(io, main_path, arena, .limited(1 << 20));
        try writeNested(tmp.dir, "klang.mod", manifest);
        try writeNested(tmp.dir, "main.klang", main_src);
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("", res.stderr);
        try std.testing.expectEqualStrings(ex.expected, try normalizeNewlines(arena, res.stdout));

        const lto_res = try runKlang(arena, tmp.dir, &.{ "run", "-Dlto" });
        defer gpa.free(lto_res.stdout);
        defer gpa.free(lto_res.stderr);
        try expectExit(lto_res, 0);
        try std.testing.expectEqualStrings("", lto_res.stderr);
        try std.testing.expectEqualStrings(ex.expected, try normalizeNewlines(arena, lto_res.stdout));

        const opt_res = try runKlang(arena, tmp.dir, &.{ "run", "-Doptimize=ReleaseFast" });
        defer gpa.free(opt_res.stdout);
        defer gpa.free(opt_res.stderr);
        try expectExit(opt_res, 0);
        try std.testing.expectEqualStrings("", opt_res.stderr);
        try std.testing.expectEqualStrings(ex.expected, try normalizeNewlines(arena, opt_res.stdout));
    }
}

test "e2e: cross-target feature matrix" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Box = struct(comptime T: type) {
        \\    value: T,
        \\}
        \\fn add(comptime T: type, a: T, b: T) T {
        \\    return a + b
        \\}
        \\const CalcError = error{TooSmall}
        \\fn calc(n: i32) Result(i32, CalcError) {
        \\    if (n < 0) {
        \\        return .{ .err = .TooSmall }
        \\    }
        \\    return .{ .ok = n * 2 }
        \\}
        \\interface Value {
        \\    fn get(self: *Self) i32
        \\}
        \\fn (self: *i32) get() i32 {
        \\    return *self
        \\}
        \\fn isEven(n: i64) bool {
        \\    return n % 2 == 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b : Box(i32) = Box(i32){ .value = add(i32, 2, 3) }
        \\    std.io.println(b.value)
        \\    switch (calc(b.value)) {
        \\        .ok as v => std.io.println(v),
        \\        .err => std.io.println("small"),
        \\    }
        \\    var x: i32 = 9
        \\    const v : Value = Value.from(i32, &x)
        \\    std.io.println(v.get())
        \\    var total: i64 = 0
        \\    var evens_it : std.iter.iterator = std.iter.filter(0..5, isEven)
        \\    while (true) {
        \\        switch (evens_it.next()) {
        \\            .some as n => {
        \\                total += n
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    std.io.println(total)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const native = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(native.stdout);
    defer gpa.free(native.stderr);
    try expectExit(native, 0);
    try std.testing.expectEqualStrings("", native.stderr);
    try std.testing.expectEqualStrings("5\n10\n9\n6\n", try normalizeNewlines(arena, native.stdout));

    const targets = [_]struct { name: []const u8, magic: []const u8 }{
        .{ .name = "x86_64-linux", .magic = "\x7fELF" },
        .{ .name = "aarch64-linux", .magic = "\x7fELF" },
        .{ .name = "x86-linux", .magic = "\x7fELF" },
        .{ .name = "x86_64-windows", .magic = "\x64\x86" },
    };
    for (targets) |target| {
        const res = try runKlang(arena, tmp.dir, &.{ "build", try std.fmt.allocPrint(arena, "-Dtarget={s}", .{target.name}) });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("", res.stderr);
        const obj = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.obj", arena, .limited(1 << 22));
        try std.testing.expect(obj.len >= target.magic.len);
        try std.testing.expectEqualSlices(u8, target.magic, obj[0..target.magic.len]);
        _ = try tmp.dir.statFile(io, ".klang/out/myapp.ll", .{});
        _ = try tmp.dir.statFile(io, ".klang/out/myapp.cache", .{});
    }
}

test "e2e: thread_local values are per thread" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn init_value() i32 {
        \\    return 7
        \\}
        \\thread_local var counter: i32 = 10
        \\thread_local var base: i32 = init_value()
        \\fn worker(id: i32) Result(struct {}, ThreadError) {
        \\    std.io.println(id)
        \\    std.io.println(counter)
        \\    counter = counter + 1
        \\    std.io.println(counter)
        \\    std.io.println(base)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    counter = 20
        \\    std.io.println(counter)
        \\    std.io.println(base)
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 9 })
        \\    const handle : std.thread.Thread = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(struct {}, ThreadError) = handle.join()
        \\    switch (r) {
        \\        .ok => std.io.println("joined"),
        \\        .err as e => std.io.println("failed"),
        \\    }
        \\    std.io.println(counter)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "20\n7\n9\n10\n11\n7\njoined\n20\n");
}

test "e2e: reject thread_local in function scope" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    thread_local var x: i32 = 0
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "thread_local is only allowed at top level");
}

test "e2e: reject invalid thread_local declarations" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp,
            \\thread_local const x: i32 = 0
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
        , "thread_local requires a var declaration");
    }
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp,
            \\thread_local var x: struct {} = .{}
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
        , "thread_local variable cannot be struct {}");
    }
}

test "e2e: run std.thread spawn and join" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn worker(id: usize, tag: i32) Result(struct {}, WorkerError) {
        \\    std.io.println(id)
        \\    std.io.println(tag)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 7, 42 })
        \\    const handle : std.thread.Thread = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(struct {}, ThreadError) = handle.join()
        \\    switch (r) {
        \\        .ok => std.io.println("joined"),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("spawn failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\7
        \\42
        \\joined
        \\
    );
}

test "e2e: run std.task spawn and join" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn worker(id: usize, tag: i32) Result(struct {}, WorkerError) {
        \\    std.io.println(id)
        \\    std.io.println(tag)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.task.Task, TaskError) = std.task.spawn(worker, .{ 5, 9 })
        \\    const handle : std.task.Task = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(struct {}, TaskError) = handle.join()
        \\    switch (r) {
        \\        .ok => std.io.println("done"),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("spawn failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\5
        \\9
        \\done
        \\
    );
}

test "e2e: task join propagates worker result" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn compute(x: i32) Result(i32, WorkerError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn fail(x: i32) Result(i32, WorkerError) {
        \\    return .{ .err = .Failed }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 21 })
        \\    const h : std.task.Task = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(i32, TaskError) = h.join()
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("spawn failed"),
        \\        },
        \\    }
        \\    const t2 : Result(std.task.Task, TaskError) = std.task.spawn(fail, .{ 1 })
        \\    const h2 : std.task.Task = switch (t2) {
        \\        .ok as h2v => h2v,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r2 : Result(i32, TaskError) = h2.join()
        \\    switch (r2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("worker failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\worker failed
        \\
    );
}

test "e2e: task thread pool runs queued tasks" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn compute(x: i32) Result(i32, WorkerError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t1 : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 1 })
        \\    const t2 : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 2 })
        \\    const t3 : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 3 })
        \\    const t4 : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 4 })
        \\    const t5 : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 5 })
        \\    const t6 : Result(std.task.Task, TaskError) = std.task.spawn(compute, .{ 6 })
        \\    const h1 : std.task.Task = switch (t1) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    const h2 : std.task.Task = switch (t2) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    const h3 : std.task.Task = switch (t3) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    const h4 : std.task.Task = switch (t4) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    const h5 : std.task.Task = switch (t5) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    const h6 : std.task.Task = switch (t6) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    var sum: i32 = 0
        \\    switch (h1.join()) {
        \\        .ok as v => {
        \\        sum += v
        \\    },
        \\        .err as e => {
        \\        std.io.println("err1")
        \\    },
        \\    }
        \\    switch (h2.join()) {
        \\        .ok as v => {
        \\        sum += v
        \\    },
        \\        .err as e => {
        \\        std.io.println("err2")
        \\    },
        \\    }
        \\    switch (h3.join()) {
        \\        .ok as v => {
        \\        sum += v
        \\    },
        \\        .err as e => {
        \\        std.io.println("err3")
        \\    },
        \\    }
        \\    switch (h4.join()) {
        \\        .ok as v => {
        \\        sum += v
        \\    },
        \\        .err as e => {
        \\        std.io.println("err4")
        \\    },
        \\    }
        \\    switch (h5.join()) {
        \\        .ok as v => {
        \\        sum += v
        \\    },
        \\        .err as e => {
        \\        std.io.println("err5")
        \\    },
        \\    }
        \\    switch (h6.join()) {
        \\        .ok as v => {
        \\        sum += v
        \\    },
        \\        .err as e => {
        \\        std.io.println("err6")
        \\    },
        \\    }
        \\    std.io.println(sum)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\
    );
}

test "e2e: print composites with strings arrays and allocator" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Holder = struct {
        \\    name: []const u8,
        \\    nums: [3]i32,
        \\    alloc: std.mem.Allocator,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [3]i32 = .{ 1, 2, 3 }
        \\    const s: []i32 = arr
        \\    const h: Holder = .{ .name = "a\nb", .nums = arr, .alloc = std.heap.page_allocator }
        \\    std.io.println(h)
        \\    std.io.println(s)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\Holder{ .name = "a\nb", .nums = [1, 2, 3], .alloc = Allocator }
        \\[1, 2, 3]
        \\
    );
}

test "e2e: print interface value" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data = "interface Value {\n    fn get(self: Self) i32\n}\nconst Point = struct {\n    x: i32,\n}\nfn (self: Point) get() i32 {\n    return self.x\n}\nfn main() Result(struct {}, ProcessError) {\n    const p: Point = .{ .x = 5 }\n    const v: Value = Value.from(Point, &p)\n    std.io.println(v)\n    return .{ .ok = .{} }\n}\n",
    });
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try expectContains(res.stdout, "Value@0x");
}

test "e2e: print pointer and function value" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data = "fn f() i32 {\n    return 1\n}\nfn main() Result(struct {}, ProcessError) {\n    var x: i32 = 3\n    const p: *i32 = &x\n    std.io.println(f)\n    std.io.println(p)\n    return .{ .ok = .{} }\n}\n",
    });
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try expectContains(res.stdout, "fn@0x");
    try expectContains(res.stdout, "\n0x");
}

test "e2e: ArrayListUnmanaged init append pop toOwnedSlice" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayListUnmanaged(i32) = std.ArrayListUnmanaged(i32).init()
        \\    list.append(a, 7)
        \\    list.append(a, 8)
        \\    const more: [2]i32 = .{ 9, 10 }
        \\    list.appendSlice(a, more)
        \\    std.io.println(list.get(2))
        \\    list.set(0, 70)
        \\    switch (list.first()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    switch (list.last()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    switch (list.pop()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    const owned : Result([]i32, AllocError) = list.toOwnedSlice(a)
        \\    switch (owned) {
        \\        .ok as s => {
        \\            std.io.println(s[0])
        \\            std.io.println(s.len)
        \\            a.free(s)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    list.deinit(a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\9
        \\70
        \\10
        \\10
        \\70
        \\3
        \\
    );
}

test "e2e: ArrayListUnmanaged insert remove ensure resize shrink" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayListUnmanaged(i32) = std.ArrayListUnmanaged(i32).init()
        \\    list.ensureTotalCapacity(a, 4)
        \\    list.ensureUnusedCapacity(a, 2)
        \\    list.append(a, 1)
        \\    list.append(a, 2)
        \\    list.append(a, 3)
        \\    list.insert(a, 1, 9)
        \\    std.io.println(list.get(1))
        \\    std.io.println(list.orderedRemove(a, 1))
        \\    std.io.println(list.swapRemove(a, 0))
        \\    std.io.println(list.get(0))
        \\    list.resize(a, 4, 7)
        \\    list.shrinkRetainingCapacity(a, 2)
        \\    std.io.println(list.len)
        \\    std.io.println(list.get(1))
        \\    list.deinit(a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\9
        \\9
        \\1
        \\3
        \\2
        \\2
        \\
    );
}

test "e2e: ArrayListUnmanaged capacity growth doubling and resize shrink" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayListUnmanaged(i32) = std.ArrayListUnmanaged(i32).init()
        \\    defer list.deinit(a)
        \\    const ap1 : Result(struct {}, AllocError) = list.append(a, 1)
        \\    switch (ap1) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const ap2 : Result(struct {}, AllocError) = list.append(a, 2)
        \\    const ap3 : Result(struct {}, AllocError) = list.append(a, 3)
        \\    const ap4 : Result(struct {}, AllocError) = list.append(a, 4)
        \\    const ap5 : Result(struct {}, AllocError) = list.append(a, 5)
        \\    std.io.println(list.cap)
        \\    const u : Result(struct {}, AllocError) = list.ensureUnusedCapacity(a, 4)
        \\    switch (u) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const t : Result(struct {}, AllocError) = list.ensureTotalCapacity(a, 20)
        \\    switch (t) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.cap)
        \\    const r : Result(struct {}, AllocError) = list.resize(a, 25, 7)
        \\    switch (r) {
        \\        .ok => {},
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(list.len)
        \\    std.io.println(list.cap)
        \\    std.io.println(list.items[24])
        \\    list.shrinkRetainingCapacity(a, 3)
        \\    std.io.println(list.len)
        \\    std.io.println(list.cap)
        \\    std.io.println(list.items[0])
        \\    std.io.println(list.items[1])
        \\    std.io.println(list.items[2])
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\4
        \\8
        \\16
        \\20
        \\25
        \\40
        \\7
        \\3
        \\40
        \\1
        \\2
        \\3
        \\
    );
}

test "e2e: ArrayList get set first last" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(a)
        \\    defer list.deinit()
        \\    list.append(10)
        \\    list.append(20)
        \\    list.append(30)
        \\    std.io.println(list.get(1))
        \\    list.set(1, 99)
        \\    std.io.println(list.get(1))
        \\    switch (list.first()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    switch (list.last()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\20
        \\99
        \\10
        \\30
        \\
    );
}

test "e2e: Atomic float load store fetch swap cmpxchg" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(f64) = std.sync.Atomic(f64).init(1.5)
        \\    std.io.println(a.load())
        \\    a.store(2.5)
        \\    std.io.println(a.load())
        \\    std.io.println(a.fetchAdd(1.0))
        \\    std.io.println(a.load())
        \\    std.io.println(a.swap(4.0))
        \\    const c : (bool, f64) = a.cmpxchg(4.0, 5.0)
        \\    std.io.println(c.0)
        \\    std.io.println(c.1)
        \\    std.io.println(a.load())
        \\    var f : std.sync.Atomic(f32) = std.sync.Atomic(f32).init(1.0)
        \\    f.store(2.0)
        \\    std.io.println(f.load())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\1.500000
        \\2.500000
        \\2.500000
        \\3.500000
        \\3.500000
        \\true
        \\4.000000
        \\5.000000
        \\2.000000
        \\
    );
}

test "e2e: std.io.print writes without newline" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.print("a=")
        \\    std.io.print(42)
        \\    std.io.print(" ok=")
        \\    std.io.print(true)
        \\    std.io.println("")
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\a=42 ok=true
        \\
    );
}

test "e2e: Atomic 128-bit load store fetch swap cmpxchg" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i128) = std.sync.Atomic(i128).init(10)
        \\    std.io.println(a.load())
        \\    a.store(20)
        \\    std.io.println(a.fetchAdd(5))
        \\    std.io.println(a.load())
        \\    std.io.println(a.swap(7))
        \\    const c : (bool, i128) = a.cmpxchg(7, 9)
        \\    std.io.println(c.0)
        \\    std.io.println(c.1)
        \\    std.io.println(a.load())
        \\    var u : std.sync.Atomic(u128) = std.sync.Atomic(u128).init(3)
        \\    u.store(4)
        \\    std.io.println(u.fetchSub(1))
        \\    std.io.println(u.load())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\10
        \\20
        \\25
        \\25
        \\true
        \\7
        \\9
        \\4
        \\3
        \\
    );
}

test "e2e: run std.sync Mutex with threads" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn worker(m: *std.sync.Mutex, p: *i32) Result(struct {}, WorkerError) {
        \\    m.lock()
        \\    *p += 1
        \\    m.unlock()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var counter: i32 = 0
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    const t1 : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ &m, &counter })
        \\    const h1 : std.thread.Thread = switch (t1) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const t2 : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ &m, &counter })
        \\    const h2 : std.thread.Thread = switch (t2) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r1 : Result(struct {}, ThreadError) = h1.join()
        \\    const r2 : Result(struct {}, ThreadError) = h2.join()
        \\    std.io.println(counter)
        \\    m.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\2
        \\
    );
}

test "e2e: run std.sync Atomic with threads" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn worker(a: *std.sync.Atomic(i32)) Result(struct {}, WorkerError) {
        \\    a.fetchAdd(1)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(10)
        \\    const t1 : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ &a })
        \\    const h1 : std.thread.Thread = switch (t1) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const t2 : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ &a })
        \\    const h2 : std.thread.Thread = switch (t2) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r1 : Result(struct {}, ThreadError) = h1.join()
        \\    const r2 : Result(struct {}, ThreadError) = h2.join()
        \\    std.io.println(a.load())
        \\    const old : i32 = a.swap(20)
        \\    std.io.println(old)
        \\    a.store(7)
        \\    std.io.println(a.load())
        \\    std.io.println(a.fetchSub(2))
        \\    std.io.println(a.load())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\12
        \\12
        \\7
        \\7
        \\5
        \\
    );
}

test "e2e: run std.async start map run" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn failer(x: i32) Result(i32, ComputeError) {
        \\    return .{ .err = .Invalid }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut: std.async.Future(i32) = std.async.start(compute, .{ 21 })
        \\    const doubled : std.async.Future(i32) = std.async.map(fut, fn(v: i32) i32 { return v + 1 })
        \\    const result : Result(i32, AsyncError) = std.async.run(doubled)
        \\    const v : i32 = switch (result) {
        \\        .ok as val => val,
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => 0,
        \\        },
        \\    }
        \\    std.io.println(v)
        \\    const bad : std.async.Future(i32) = std.async.start(failer, .{ 0 })
        \\    const r2 : Result(i32, AsyncError) = std.async.run(bad)
        \\    switch (r2) {
        \\        .ok => std.io.println("ok"),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    const fut2 : std.async.Future(i32) = std.async.start(compute, .{ 5 })
        \\    const mapped2 : std.async.Future(i32) = std.async.map(fut2, fn(w: i32) i32 { return w * 10 })
        \\    const r3 : Result(i32, AsyncError) = std.async.run(mapped2)
        \\    switch (r3) {
        \\        .ok as x => std.io.println(x),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\43
        \\failed
        \\100
        \\
    );
}

test "e2e: std.async.start runs worker concurrently" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn waiter(flag: *std.sync.Atomic(i32)) Result(i32, WorkerError) {
        \\    var i: i64 = 0
        \\    while (i < 200000000) {
        \\        if (flag.load() != 0) {
        \\            return .{ .ok = 7 }
        \\        }
        \\        i += 1
        \\    }
        \\    return .{ .ok = 99 }
        \\}
        \\fn failer(x: i32) Result(i32, WorkerError) {
        \\    return .{ .err = .Failed }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var flag : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    const fut : std.async.Future(i32) = std.async.start(waiter, .{ &flag })
        \\    flag.store(1)
        \\    const r : Result(i32, AsyncError) = std.async.run(fut)
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    const bad : std.async.Future(i32) = std.async.start(failer, .{ 1 })
        \\    const rb : Result(i32, AsyncError) = std.async.run(bad)
        \\    switch (rb) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("worker-failed"),
        \\        },
        \\    }
        \\    const fut2 : std.async.Future(i32) = std.async.start(waiter, .{ &flag })
        \\    const mapped : std.async.Future(i32) = std.async.map(fut2, fn(v: i32) i32 { return v + 1 })
        \\    const rm : Result(i32, AsyncError) = std.async.run(mapped)
        \\    switch (rm) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("map-failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\7
        \\worker-failed
        \\8
        \\
    );
}

test "e2e: std.async combinators run without blocking caller" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn waiter(flag: *std.sync.Atomic(i32)) Result(i32, WorkerError) {
        \\    var i: i64 = 0
        \\    while (i < 200000000) {
        \\        if (flag.load() != 0) {
        \\            return .{ .ok = 7 }
        \\        }
        \\        i += 1
        \\    }
        \\    return .{ .ok = 99 }
        \\}
        \\fn addOne(v: i32) i32 {
        \\    return v + 1
        \\}
        \\fn identity(v: i32) Result(i32, WorkerError) {
        \\    return .{ .ok = v }
        \\}
        \\fn makeFut(v: i32) std.async.Future(i32) {
        \\    return std.async.start(identity, .{ v })
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var f1 : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    const s1 : std.async.Future(i32) = std.async.start(waiter, .{ &f1 })
        \\    const m1 : std.async.Future(i32) = std.async.map(s1, addOne)
        \\    f1.store(1)
        \\    const r1 : Result(i32, AsyncError) = std.async.run(m1)
        \\    switch (r1) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("m-failed"),
        \\        },
        \\    }
        \\    var f2 : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    const s2 : std.async.Future(i32) = std.async.start(waiter, .{ &f2 })
        \\    const a2 : std.async.Future(i32) = std.async.andThen(s2, makeFut)
        \\    f2.store(1)
        \\    const r2 : Result(i32, AsyncError) = std.async.run(a2)
        \\    switch (r2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("a-failed"),
        \\        },
        \\    }
        \\    var f3 : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    var f4 : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    const s3 : std.async.Future(i32) = std.async.start(waiter, .{ &f3 })
        \\    const s4 : std.async.Future(i32) = std.async.start(waiter, .{ &f4 })
        \\    const j : std.async.Future((i32, i32)) = std.async.join(s3, s4)
        \\    f3.store(1)
        \\    f4.store(1)
        \\    const rj : Result((i32, i32), AsyncError) = std.async.run(j)
        \\    switch (rj) {
        \\        .ok as p => std.io.println(p.0 + p.1),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("j-failed"),
        \\        },
        \\    }
        \\    var f5 : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    var f6 : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    const s5 : std.async.Future(i32) = std.async.start(waiter, .{ &f5 })
        \\    const s6 : std.async.Future(i32) = std.async.start(waiter, .{ &f6 })
        \\    const rc : std.async.Future(i32) = std.async.race(s5, s6)
        \\    f5.store(1)
        \\    f6.store(1)
        \\    const rr : Result(i32, AsyncError) = std.async.run(rc)
        \\    switch (rr) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("r-failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\8
        \\7
        \\14
        \\7
        \\
    );
}

test "e2e: run std.sync Condvar wait signal and broadcast" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn waiter(m: *std.sync.Mutex, cv: *std.sync.Condvar, ready: *std.sync.Atomic(i32)) Result(struct {}, WorkerError) {
        \\    m.lock()
        \\    ready.fetchAdd(1)
        \\    cv.wait(m)
        \\    m.unlock()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    var cv : std.sync.Condvar = std.sync.Condvar.init()
        \\    var ready : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    const t1 : Result(std.thread.Thread, ThreadError) = std.thread.spawn(waiter, .{ &m, &cv, &ready })
        \\    const t2 : Result(std.thread.Thread, ThreadError) = std.thread.spawn(waiter, .{ &m, &cv, &ready })
        \\    const h1 : std.thread.Thread = switch (t1) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const h2 : std.thread.Thread = switch (t2) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    while (ready.load() < 2) {
        \\    }
        \\    m.lock()
        \\    cv.broadcast()
        \\    m.unlock()
        \\    const r1 : Result(struct {}, ThreadError) = h1.join()
        \\    const r2 : Result(struct {}, ThreadError) = h2.join()
        \\    switch (r1) {
        \\        .ok => std.io.println("joined1"),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("err1"),
        \\        },
        \\    }
        \\    switch (r2) {
        \\        .ok => std.io.println("joined2"),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("err2"),
        \\        },
        \\    }
        \\    m.deinit()
        \\    cv.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\joined1
        \\joined2
        \\
    );
}

test "e2e: run std.sync Channel with threads" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn producer(ch: *std.sync.Channel(i32)) Result(struct {}, WorkerError) {
        \\    ch.send(1)
        \\    ch.send(2)
        \\    ch.send(3)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(producer, .{ &ch })
        \\    const h : std.thread.Thread = switch (t) {
        \\        .ok as x => x,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r1 : Optional(i32) = ch.receive()
        \\    const a : i32 = switch (r1) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(a)
        \\    const r2 : Optional(i32) = ch.receive()
        \\    const b : i32 = switch (r2) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(b)
        \\    const r3 : Optional(i32) = ch.receive()
        \\    const c : i32 = switch (r3) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(c)
        \\    const jr : Result(struct {}, ThreadError) = h.join()
        \\    ch.close()
        \\    const r4 : Optional(i32) = ch.receive()
        \\    switch (r4) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\1
        \\2
        \\3
        \\none
        \\
    );
}

test "e2e: run std.async andThen join race" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn failer(x: i32) Result(i32, ComputeError) {
        \\    return .{ .err = .Invalid }
        \\}
        \\fn step(v: i32) std.async.Future(i32) {
        \\    return std.async.start(compute, .{ v + 1 })
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 10 })
        \\    const chained : std.async.Future(i32) = std.async.andThen(fut, step)
        \\    const r : Result(i32, AsyncError) = std.async.run(chained)
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    const bad : std.async.Future(i32) = std.async.start(failer, .{ 0 })
        \\    const chained_bad : std.async.Future(i32) = std.async.andThen(bad, step)
        \\    const rb : Result(i32, AsyncError) = std.async.run(chained_bad)
        \\    switch (rb) {
        \\        .ok => std.io.println("ok"),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    const a : std.async.Future(i32) = std.async.start(compute, .{ 3 })
        \\    const b : std.async.Future(i32) = std.async.start(compute, .{ 4 })
        \\    const j : std.async.Future((i32, i32)) = std.async.join(a, b)
        \\    const rj : Result((i32, i32), AsyncError) = std.async.run(j)
        \\    switch (rj) {
        \\        .ok as pair => {
        \\            std.io.println(pair.0)
        \\            std.io.println(pair.1)
        \\        },
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("join-failed"),
        \\        },
        \\    }
        \\    const jbad : std.async.Future((i32, i32)) = std.async.join(a, std.async.start(failer, .{ 0 }))
        \\    const rjb : Result((i32, i32), AsyncError) = std.async.run(jbad)
        \\    switch (rjb) {
        \\        .ok as pair => std.io.println("ok"),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("join-failed"),
        \\        },
        \\    }
        \\    const c1 : std.async.Future(i32) = std.async.start(failer, .{ 0 })
        \\    const c2 : std.async.Future(i32) = std.async.start(compute, .{ 9 })
        \\    const race : std.async.Future(i32) = std.async.race(c1, c2)
        \\    const rr : Result(i32, AsyncError) = std.async.run(race)
        \\    switch (rr) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("race-failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\failed
        \\6
        \\8
        \\join-failed
        \\18
        \\
    );
}

test "e2e: run Result or_else and context" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const MyError = error{Bad, Missing}
        \\const OtherError = error{Recovered, ContextFailed}
        \\fn recover(e: MyError) Result(i32, OtherError) {
        \\    return .{ .ok = 99 }
        \\}
        \\fn makeOk() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn makeErr() Result(i32, MyError) {
        \\    return .{ .err = .Bad }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : Result(i32, MyError) = makeOk()
        \\    const r1 : Result(i32, OtherError) = Result.or_else(a, recover)
        \\    switch (r1) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Recovered => std.io.println("recovered"),
        \\            .ContextFailed => std.io.println("ctx"),
        \\        },
        \\    }
        \\    const b : Result(i32, MyError) = makeErr()
        \\    const r2 : Result(i32, OtherError) = Result.or_else(b, recover)
        \\    switch (r2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Recovered => std.io.println("recovered"),
        \\            .ContextFailed => std.io.println("ctx"),
        \\        },
        \\    }
        \\    const ctx: OtherError = .ContextFailed
        \\    const r3 : Result(i32, OtherError) = Result.context(a, ctx)
        \\    switch (r3) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Recovered => std.io.println("recovered"),
        \\            .ContextFailed => std.io.println("ctx"),
        \\        },
        \\    }
        \\    const r4 : Result(i32, OtherError) = Result.context(b, ctx)
        \\    switch (r4) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Recovered => std.io.println("recovered"),
        \\            .ContextFailed => std.io.println("ctx"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\7
        \\99
        \\7
        \\ctx
        \\
    );
}

test "e2e: payload error struct printing and semantics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const MyError = error{Bad}
        \\const ParseError = struct {
        \\    tag: error{Empty, InvalidChar},
        \\    pos: usize,
        \\}
        \\fn fail() Result(i32, MyError) {
        \\    return .{ .err = .Bad }
        \\}
        \\fn ok() Result(i32, MyError) {
        \\    return .{ .ok = 5 }
        \\}
        \\fn toPayload(e: MyError) ParseError {
        \\    return ParseError{ .tag = .Empty, .pos = 9 }
        \\}
        \\fn parse(src: []const u8) Result(i32, ParseError) {
        \\    if (src.len == 0) {
        \\        return .{ .err = ParseError{ .tag = .Empty, .pos = 0 } }
        \\    }
        \\    return .{ .ok = 42 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(i32, ParseError) = parse("")
        \\    std.io.println(r)
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e.tag) {
        \\            .Empty => std.io.println("empty"),
        \\            .InvalidChar => std.io.println(e.pos),
        \\        },
        \\    }
        \\    const r2 : Result(i32, ParseError) = parse("x")
        \\    std.io.println(r2)
        \\    const mapped : Result(i32, ParseError) = Result.map_err(fail(), toPayload)
        \\    std.io.println(mapped)
        \\    const ctx : ParseError = ParseError{ .tag = .InvalidChar, .pos = 3 }
        \\    std.io.println(Result.context(fail(), ctx))
        \\    std.io.println(Result.context(ok(), ctx))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\err(ParseError{ .tag = Empty, .pos = 0 })
        \\empty
        \\ok(42)
        \\err(ParseError{ .tag = Empty, .pos = 9 })
        \\err(ParseError{ .tag = InvalidChar, .pos = 3 })
        \\ok(5)
        \\
    );
}

test "e2e: Result.context with string context" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const MyError = error{Bad}
        \\fn fail() Result(i32, MyError) {
        \\    return .{ .err = .Bad }
        \\}
        \\fn ok() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r1 : Result(i32, []const u8) = Result.context(fail(), "read config")
        \\    switch (r1) {
        \\        .ok as v => std.io.println(v),
        \\        .err as msg => std.io.println(msg),
        \\    }
        \\    const r2 : Result(i32, []const u8) = Result.context(ok(), "read config")
        \\    switch (r2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as msg => std.io.println(msg),
        \\    }
        \\    std.io.println(r1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\read config
        \\7
        \\err("read config")
        \\
    );
}

test "e2e: build errors for Result.context context types" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn ok() Result(i32, error{Bad}) {
        \\    return .{ .ok = 1 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, error{Bad}) = Result.context(ok(), .{})
        \\    std.io.println(r)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, src, "'Result.context' requires an error value, found 'struct {}'");
}

test "e2e: run Atomic cmpxchg" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(5)
        \\    const r1 : (bool, i32) = a.cmpxchg(5, 9)
        \\    std.io.println(r1.0)
        \\    std.io.println(r1.1)
        \\    std.io.println(a.load())
        \\    const r2 : (bool, i32) = a.cmpxchg(5, 7)
        \\    std.io.println(r2.0)
        \\    std.io.println(r2.1)
        \\    std.io.println(a.load())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\true
        \\5
        \\9
        \\false
        \\9
        \\9
        \\
    );
}

test "e2e: run std.sync Channel bounded" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn producer(ch: *std.sync.Channel(i32)) Result(struct {}, WorkerError) {
        \\    ch.send(1)
        \\    ch.send(2)
        \\    ch.send(3)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init(2)
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(producer, .{ &ch })
        \\    const h : std.thread.Thread = switch (t) {
        \\        .ok as x => x,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r1 : Optional(i32) = ch.receive()
        \\    const a : i32 = switch (r1) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(a)
        \\    const r2 : Optional(i32) = ch.receive()
        \\    const b : i32 = switch (r2) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(b)
        \\    const r3 : Optional(i32) = ch.receive()
        \\    const c : i32 = switch (r3) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(c)
        \\    const jr : Result(struct {}, ThreadError) = h.join()
        \\    ch.close()
        \\    const r4 : Optional(i32) = ch.receive()
        \\    switch (r4) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\1
        \\2
        \\3
        \\none
        \\
    );
}

test "e2e: run Channel trySend and tryReceive" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init(1)
        \\    const s1 : bool = ch.trySend(1)
        \\    std.io.println(s1)
        \\    const s2 : bool = ch.trySend(2)
        \\    std.io.println(s2)
        \\    const r1 : Optional(i32) = ch.tryReceive()
        \\    const a : i32 = switch (r1) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(a)
        \\    const r2 : Optional(i32) = ch.tryReceive()
        \\    switch (r2) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const s3 : bool = ch.trySend(3)
        \\    std.io.println(s3)
        \\    ch.close()
        \\    const s4 : bool = ch.trySend(4)
        \\    std.io.println(s4)
        \\    const r3 : Optional(i32) = ch.tryReceive()
        \\    const b : i32 = switch (r3) {
        \\        .some as v => v,
        \\        .none => 0,
        \\    }
        \\    std.io.println(b)
        \\    const r4 : Optional(i32) = ch.tryReceive()
        \\    switch (r4) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\true
        \\false
        \\1
        \\none
        \\true
        \\false
        \\3
        \\none
        \\
    );
}

test "e2e: run Atomic bitwise fetch ops" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(12)
        \\    std.io.println(a.fetchOr(1))
        \\    std.io.println(a.load())
        \\    std.io.println(a.fetchAnd(7))
        \\    std.io.println(a.load())
        \\    std.io.println(a.fetchXor(3))
        \\    std.io.println(a.load())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\12
        \\13
        \\13
        \\5
        \\5
        \\6
        \\
    );
}

test "e2e: run Mutex tryLock" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    const a : bool = m.tryLock()
        \\    std.io.println(a)
        \\    const b : bool = m.tryLock()
        \\    std.io.println(b)
        \\    m.unlock()
        \\    const c : bool = m.tryLock()
        \\    std.io.println(c)
        \\    m.unlock()
        \\    m.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\true
        \\false
        \\true
        \\
    );
}

test "e2e: run Channel introspection" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init(2)
        \\    std.io.println(ch.len())
        \\    std.io.println(ch.isEmpty())
        \\    std.io.println(ch.isClosed())
        \\    ch.send(1)
        \\    ch.send(2)
        \\    std.io.println(ch.len())
        \\    std.io.println(ch.isEmpty())
        \\    const r : Optional(i32) = ch.receive()
        \\    std.io.println(ch.len())
        \\    ch.close()
        \\    std.io.println(ch.isClosed())
        \\    const r2 : Optional(i32) = ch.receive()
        \\    std.io.println(ch.len())
        \\    std.io.println(ch.isEmpty())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\0
        \\true
        \\false
        \\2
        \\false
        \\1
        \\true
        \\0
        \\true
        \\
    );
}

test "e2e: run RwLock with threads" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn writer(lock: *std.sync.RwLock, data: *i32) Result(struct {}, WorkerError) {
        \\    lock.lockWrite()
        \\    *data = 42
        \\    lock.unlockWrite()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var lock : std.sync.RwLock = std.sync.RwLock.init()
        \\    var data: i32 = 0
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(writer, .{ &lock, &data })
        \\    const h : std.thread.Thread = switch (t) {
        \\        .ok as x => x,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const jr : Result(struct {}, ThreadError) = h.join()
        \\    lock.lockRead()
        \\    std.io.println(data)
        \\    lock.unlockRead()
        \\    lock.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\
    );
}

test "e2e: println composites" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point = struct {
        \\    x: i32,
        \\    y: bool,
        \\}
        \\const Outer = struct {
        \\    inner: Point,
        \\    name: []const u8,
        \\    bytes: [2]u8,
        \\}
        \\const Big = struct {
        \\    n: u128,
        \\    f: f64,
        \\}
        \\const Empty = struct {
        \\}
        \\const Err = error{Empty, Bad}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1, .y = true }
        \\    std.io.println(p)
        \\    const o: Outer = .{ .inner = .{ .x = 2, .y = false }, .name = "hi", .bytes = .{ 104, 105 } }
        \\    std.io.println(o)
        \\    const e: Empty = .{}
        \\    std.io.println(e)
        \\    const big: Big = .{ .n = 123456789012345678901234567890, .f = 1.5 }
        \\    std.io.println(big)
        \\    const some: Optional(Point) = .{ .some = p }
        \\    std.io.println(some)
        \\    const none: Optional(i32) = .{ .none }
        \\    std.io.println(none)
        \\    const ok: Result(i32, Err) = .{ .ok = 7 }
        \\    std.io.println(ok)
        \\    const err: Result(i32, Err) = .{ .err = .Bad }
        \\    std.io.println(err)
        \\    const rv: Result(struct {}, Err) = .{ .ok = .{} }
        \\    std.io.println(rv)
        \\    const t: (i32, []const u8) = (3, "hi")
        \\    std.io.println(t)
        \\    const nested: ((i32, i32), bool) = ((1, 2), true)
        \\    std.io.println(nested)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\Point{ .x = 1, .y = true }
        \\Outer{ .inner = Point{ .x = 2, .y = false }, .name = "hi", .bytes = "hi" }
        \\Empty{}
        \\Big{ .n = 123456789012345678901234567890, .f = 1.500000 }
        \\some(Point{ .x = 1, .y = true })
        \\none
        \\ok(7)
        \\err(Bad)
        \\ok(struct {})
        \\(3, "hi")
        \\((1, 2), true)
        \\
    );
}

test "e2e: println rejects empty struct composite" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(.{})
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, src, "'std.io.println' cannot print a 'struct {}' value");
}

test "e2e: get adds cached dependencies with alias" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod",
        \\module github.com/user1/http
        \\version v1.2.3
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/net/v0.9.0/klang.mod",
        \\module github.com/user1/net
        \\version v0.9.0
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/net/v0.9.0/net.klang",
        \\pub fn port() i32 {
        \\    return 70
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/net/v1.0.0/klang.mod",
        \\module github.com/user1/net
        \\version v1.0.0
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/net/v1.0.0/net.klang",
        \\pub fn port() i32 {
        \\    return 80
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/http import client as http
        \\from net2 import net as net2
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.twice(21))
        \\    std.io.println(net2.port())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );

    const res0 = try runKlangEnv(arena, tmp.dir, &.{ "get", "github.com/user1/net@v0.9.0" }, cache_path);
    defer gpa.free(res0.stdout);
    defer gpa.free(res0.stderr);
    try expectExit(res0, 0);
    const res1 = try runKlangEnv(arena, tmp.dir, &.{ "get", "github.com/user1/http@v1.2.3" }, cache_path);
    defer gpa.free(res1.stdout);
    defer gpa.free(res1.stderr);
    try expectExit(res1, 0);
    const res2 = try runKlangEnv(arena, tmp.dir, &.{ "get", "github.com/user1/net@v1.0.0", "as", "net2" }, cache_path);
    defer gpa.free(res2.stdout);
    defer gpa.free(res2.stderr);
    try expectExit(res2, 0);
    const manifest_text = try tmp.dir.readFileAlloc(io, "klang.mod", arena, .limited(1 << 20));
    try expectContains(manifest_text, "github.com/user1/http v1.2.3");
    try expectContains(manifest_text, "github.com/user1/net v0.9.0");
    try expectContains(manifest_text, "github.com/user1/net v1.0.0 as net2");
    const lock_text = try tmp.dir.readFileAlloc(io, "klang.lock", arena, .limited(1 << 20));
    try expectContains(lock_text, "github.com/user1/http v1.2.3 h1:");
    try expectContains(lock_text, "github.com/user1/net v0.9.0 h1:");
    try expectContains(lock_text, "github.com/user1/net v1.0.0 h1:");

    const run_res = try runKlangEnv(arena, tmp.dir, &.{"run"}, cache_path);
    defer gpa.free(run_res.stdout);
    defer gpa.free(run_res.stderr);
    try expectExit(run_res, 0);
    try std.testing.expectEqualStrings("42\n80\n", try normalizeNewlines(arena, run_res.stdout));

    const missing = try runKlangEnv(arena, tmp.dir, &.{ "get", "github.com/user1/nope@v1.0.0" }, cache_path);
    defer gpa.free(missing.stdout);
    defer gpa.free(missing.stderr);
    try expectExit(missing, 1);
    try expectContains(missing.stderr, "missing package 'github.com/user1/nope@v1.0.0' in klang_path");

    const bad = try runKlangEnv(arena, tmp.dir, &.{ "get", "bad-spec" }, cache_path);
    defer gpa.free(bad.stdout);
    defer gpa.free(bad.stderr);
    try expectExit(bad, 2);
}

test "e2e: comptime control flow and generic calls" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn sum(comptime n: i32) i32 {
        \\    var total: i32 = 0
        \\    for 0..n as v: i32 {
        \\        total += v
        \\    }
        \\    return total
        \\}
        \\fn sum_index(comptime n: i32) i32 {
        \\    var total: i32 = 0
        \\    for 0..n as v: i32, idx: usize {
        \\        total += v * 2
        \\        if (idx == 1) {
        \\            continue
        \\        }
        \\        if (idx > 3) {
        \\            break
        \\        }
        \\    }
        \\    return total
        \\}
        \\fn pick(comptime n: i32) i32 {
        \\    return switch (n) {
        \\        0 => 10,
        \\        1...3 => 20,
        \\        else => 30,
        \\    }
        \\}
        \\fn add(comptime T: type, a: T, b: T) T {
        \\    return a + b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const S: i32 = comptime sum(5)
        \\    const SI: i32 = comptime sum_index(5)
        \\    const P: i32 = comptime pick(2)
        \\    const Q: i32 = comptime pick(9)
        \\    const A: i32 = comptime add(i32, 4, 6)
        \\    std.io.println(S)
        \\    std.io.println(SI)
        \\    std.io.println(P)
        \\    std.io.println(Q)
        \\    std.io.println(A)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("10\n20\n20\n30\n10\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: std.iter map take and skip" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn double(n: i32) i32 {
        \\    return n * 2
        \\}
        \\fn even(n: i32) bool {
        \\    return n % 2 == 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [5]i32 = .{ 1, 2, 3, 4, 5 }
        \\    var total: i32 = 0
        \\    var mapped : std.iter.iterator = std.iter.map(arr, double)
        \\    while (true) {
        \\        switch (mapped.next()) {
        \\            .some as v => {
        \\                total += v
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    std.io.println(total)
        \\    var taken : std.iter.iterator = std.iter.take(arr, 3)
        \\    while (true) {
        \\        switch (taken.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var skipped : std.iter.iterator = std.iter.skip(arr, 3)
        \\    while (true) {
        \\        switch (skipped.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var filtered_mapped : std.iter.iterator = std.iter.map(std.iter.filter(arr, even), double)
        \\    while (true) {
        \\        switch (filtered_mapped.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var sliced : std.iter.iterator = std.iter.take(std.iter.skip(arr, 1), 2)
        \\    while (true) {
        \\        switch (sliced.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("30\n1\n2\n3\n4\n5\n4\n8\n2\n3\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: std.iter combinator edge cases and laziness" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn biggerThanTen(x: i32) bool {
        \\    return x > 10
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i32 = .{ 1, 2, 3 }
        \\    const zero: i32 = 0
        \\    const neg: i32 = -2
        \\    const ten: usize = 10
        \\    var take0 : std.iter.iterator = std.iter.take(nums, zero)
        \\    switch (take0.next()) {
        \\        .some => std.io.println("take-some"),
        \\        .none => std.io.println("take-none"),
        \\    }
        \\    var take_neg : std.iter.iterator = std.iter.take(nums, neg)
        \\    switch (take_neg.next()) {
        \\        .some => std.io.println("takeneg-some"),
        \\        .none => std.io.println("takeneg-none"),
        \\    }
        \\    var skip_neg : std.iter.iterator = std.iter.skip(nums, neg)
        \\    while (true) {
        \\        switch (skip_neg.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var skip_far : std.iter.iterator = std.iter.skip(nums, ten)
        \\    switch (skip_far.next()) {
        \\        .some => std.io.println("skipfar-some"),
        \\        .none => std.io.println("skipfar-none"),
        \\    }
        \\    var empty_filter : std.iter.iterator = std.iter.filter(nums, biggerThanTen)
        \\    switch (empty_filter.next()) {
        \\        .some => std.io.println("filter-some"),
        \\        .none => std.io.println("filter-none"),
        \\    }
        \\    switch (empty_filter.next()) {
        \\        .some => std.io.println("filter-some2"),
        \\        .none => std.io.println("filter-none2"),
        \\    }
        \\    var zipped : std.iter.iterator = std.iter.zip(nums, nums)
        \\    var sum: i32 = 0
        \\    while (true) {
        \\        switch (zipped.next()) {
        \\            .some as pair => {
        \\                sum += pair.0 + pair.1
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    std.io.println(sum)
        \\    var calls: i32 = 0
        \\    var mapped : std.iter.iterator = std.iter.map(nums, fn(x: i32) i32 {
        \\        calls += 1
        \\        return x * 10
        \\    })
        \\    std.io.println(calls)
        \\    switch (mapped.next()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("map-none"),
        \\    }
        \\    std.io.println(calls)
        \\    switch (mapped.next()) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("map-none"),
        \\    }
        \\    std.io.println(calls)
        \\    var enumerated : std.iter.iterator = std.iter.enumerate(nums)
        \\    switch (enumerated.next()) {
        \\        .some as pair => std.io.println(pair),
        \\        .none => std.io.println("enum-none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\take-none
        \\takeneg-none
        \\1
        \\2
        \\3
        \\skipfar-none
        \\filter-none
        \\filter-none2
        \\12
        \\0
        \\10
        \\1
        \\20
        \\2
        \\(0, 1)
        \\
    );
}

test "e2e: std.iter.toSlice collects values and exhausts iterator" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const allocator: std.mem.Allocator = std.heap.page_allocator
        \\    var it: std.iter.iterator = std.iter.map(0..6, fn(x: i64) i64 { return x * 2 })
        \\    const r: Result([]i64, AllocError) = std.iter.toSlice(allocator, it)
        \\    switch (r) {
        \\        .ok as arr => {
        \\            std.io.println(arr.len)
        \\            std.io.println(arr[0])
        \\            std.io.println(arr[5])
        \\            allocator.free(arr)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (it.next()) {
        \\        .some => std.io.println("unexpected"),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("6\n0\n10\nnone\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: reject invalid std.iter.toSlice arguments" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var it: std.iter.iterator = std.iter.filter(0..3, fn(x: i64) bool { return true })
        \\    const r: Result([]i64, AllocError) = std.iter.toSlice(it)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.iter.toSlice requires an allocator argument");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var it: std.iter.iterator = std.iter.filter(0..3, fn(x: i64) bool { return true })
        \\    const r: Result([]i64, AllocError) = std.iter.toSlice(42, it)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.iter.toSlice requires an allocator argument");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result([]i64, AllocError) = std.iter.toSlice(std.heap.page_allocator, 42)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.iter.toSlice' expects a std.iter.iterator as second argument");
}

test "e2e: std.iter.Iterator annotation and toSlice materialization" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn double(x: i32) i32 {
        \\    return x * 2
        \\}
        \\fn isEven(x: i32) bool {
        \\    return x % 2 == 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const allocator: std.mem.Allocator = std.heap.page_allocator
        \\    const nums: [5]i32 = .{ 1, 2, 3, 4, 5 }
        \\    var it: std.iter.Iterator(i32) = std.iter.filter(nums, isEven)
        \\    var total: i32 = 0
        \\    while (true) {
        \\        switch (it.next()) {
        \\            .some as v => {
        \\                total += v
        \\            },
        \\            .none => { break },
        \\        }
        \\    }
        \\    std.io.println(total)
        \\    var vals: std.iter.Iterator(i32) = std.iter.map(nums, double)
        \\    const r: Result([]i32, AllocError) = std.iter.toSlice(allocator, vals)
        \\    switch (r) {
        \\        .ok as xs => {
        \\            std.io.println(xs.len)
        \\            std.io.println(xs[4])
        \\            allocator.free(xs)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (vals.next()) {
        \\        .some => std.io.println("unexpected"),
        \\        .none => std.io.println("none"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("6\n5\n10\nnone\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: reject mismatched abstract type initializer" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i64 = .{ 1, 2, 3 }
        \\    var it: std.iter.Iterator(i32) = std.iter.filter(nums, fn(x: i64) bool { return true })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "abstract type 'std.iter.Iterator(i32)' cannot be initialized with 'std.iter.Iterator(i64)'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var it: std.iter.Iterator(i32) = 42
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "abstract type 'std.iter.Iterator(i32)' cannot be initialized with 'i64'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var it: std.iter.Iterator(i32) = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "undefined is not allowed for abstract type 'std.iter.Iterator(i32)'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i32 = .{ 1, 2, 3 }
        \\    var it: std.iter.Iterator(i32, i64) = std.iter.filter(nums, fn(x: i32) bool { return true })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.iter.Iterator' expects 1 type argument, found 2");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i32 = .{ 1, 2, 3 }
        \\    var it: std.iter.Iterator(i32) = std.iter.filter(nums, fn(x: i32) bool { return true })
        \\    for it as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "is not a builtin iterable");
}

test "e2e: reject unsupported language constructs" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1 /* c */
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected expression");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    errdefer std.io.println("x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expression statement must be a function call");

    try expectBuildError(arena, &tmp,
        \\interface I {
        \\    fn f(self: *Self) i32 { return 1 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "interface method 'f' must have a signature");

    try expectBuildError(arena, &tmp,
        \\fn f(comptime T: type where 42: I) i32 {
        \\    return 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected constrained parameter name after 'where'");
}

test "e2e: reject negative sleep duration" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.time.sleep(-5)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.time.sleep duration must be non-negative");

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ms: i64 = -5
        \\    std.time.sleep(ms)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectRuntimePanic(res, arena, "std.time.sleep duration must be non-negative");
}

test "e2e: reject interface construction from temporary address" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\interface I {
        \\    fn f(self: *Self) i32
        \\}
        \\const A = struct { x: i32 }
        \\fn (a: *A) f() i32 { return a.x }
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: I = I.from(A, &A{ .x = 1 })
        \\    std.io.println(v.f())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot construct interface from temporary value by pointer");
}

test "e2e: reject invalid error payload struct" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\const E = struct { msg: i32 }
        \\fn f() Result(i32, E) {
        \\    return .{ .err = E{ .msg = 7 } }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    switch (f()) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "error payload struct requires field 'tag' of error set type");

    try expectBuildError(arena, &tmp,
        \\const E = struct { tag: i32, msg: i32 }
        \\fn f() Result(i32, E) {
        \\    return .{ .err = E{ .tag = 1, .msg = 7 } }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "error payload struct requires field 'tag' of error set type");
}

test "e2e: println prints enum and union" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Color = enum { red, green = 5 }
        \\const Num = union { i: i32, f: f64 }
        \\const Shape = union(enum) { none, circle: f64, rect: i32 }
        \\fn main() Result(struct {}, ProcessError) {
        \\    const c: Color = Color.green
        \\    std.io.println(c)
        \\    const n: Num = Num{ .i = 7 }
        \\    std.io.println(n)
        \\    const s1: Shape = Shape{ .none }
        \\    const s2: Shape = Shape{ .circle = 1.5 }
        \\    const s3: Shape = Shape{ .rect = 3 }
        \\    std.io.println(s1)
        \\    std.io.println(s2)
        \\    std.io.println(s3)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "Color.green\nNum{ .i = 7 }\nShape{ .none }\nShape{ .circle = 1.500000 }\nShape{ .rect = 3 }\n",
        try normalizeNewlines(arena, res.stdout),
    );
}

test "e2e: fmt wraps long lines to 100 columns idempotently" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "main.klang",
        \\fn compute(a: i64, b: i64, c: i64, d: i64, e: i64) i64 {
        \\    return a + b + c + d + e
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(compute(1111111111111111, 2222222222222222, 3333333333333333, 4444444444444444, 5555555555555555))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const w = try runKlang(arena, tmp.dir, &.{ "fmt", "-w", "main.klang" });
    defer gpa.free(w.stdout);
    defer gpa.free(w.stderr);
    try expectExit(w, 0);
    const formatted = try tmp.dir.readFileAlloc(io, "main.klang", arena, .limited(1 << 20));
    try std.testing.expect(std.mem.indexOf(u8, formatted, "\n        ") != null);
    var lines = std.mem.splitScalar(u8, formatted, '\n');
    while (lines.next()) |line| {
        try std.testing.expect(line.len <= 100);
    }
    const d = try runKlang(arena, tmp.dir, &.{ "fmt", "-d", "main.klang" });
    defer gpa.free(d.stdout);
    defer gpa.free(d.stderr);
    try expectExit(d, 0);
    try std.testing.expectEqualStrings("", d.stdout);
}

test "e2e: comptime strings and value params" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn greeting(comptime who: []const u8) []const u8 {
        \\    return who
        \\}
        \\fn len_of(comptime s: []const u8) i64 {
        \\    return s.len
        \\}
        \\fn count_chars(comptime s: []const u8) i64 {
        \\    var n: i64 = 0
        \\    for s as ch: i64, idx: usize {
        \\        n += 1
        \\        if (idx == 0) {
        \\            continue
        \\        }
        \\    }
        \\    return n
        \\}
        \\fn show(comptime s: []const u8) struct {} {
        \\    std.io.println(s)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const g: []const u8 = comptime greeting("hello")
        \\    std.io.println(g)
        \\    const ok: bool = comptime greeting("abc") == "abc"
        \\    std.io.println(ok)
        \\    const n: i64 = comptime count_chars("klang")
        \\    std.io.println(n)
        \\    const l: i64 = comptime len_of("abcd")
        \\    std.io.println(l)
        \\    show("generic-string")
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("hello\ntrue\n5\n4\ngeneric-string\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: extern variadic functions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\extern fn printf(fmt: *const u8, ...) i32
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f1: []const u8 = "value=%d\n"
        \\    const p1: *const u8 = &f1[0]
        \\    printf(p1, 42)
        \\    const f2: []const u8 = "pi=%.1f\n"
        \\    const p2: *const u8 = &f2[0]
        \\    printf(p2, 2.5)
        \\    const f3: []const u8 = "pair=%d,%d\n"
        \\    const p3: *const u8 = &f3[0]
        \\    printf(p3, 3, 4)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("value=42\npi=2.5\npair=3,4\n", try normalizeNewlines(arena, res.stdout));
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "declare i32 @printf(ptr, ...)");
    try expectContains(ir, "call i32 (ptr, ...) @printf");
}

test "e2e: comptime arrays and structs" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Point = struct { x: i32, y: i32 }
        \\fn arr_sum(comptime n: i32) i32 {
        \\    var total: i32 = 0
        \\    const a: [5]i32 = .{ 1, 2, 3, 4, 5 }
        \\    for a as v: i32 {
        \\        total += v
        \\    }
        \\    return total + a.len + a[0] + a[4] + n
        \\}
        \\fn point_sum() i32 {
        \\    const p : Point = Point{ .x = 7, .y = 8 }
        \\    const q: Point = .{ .x = 3, .y = 4 }
        \\    return p.x + p.y + q.x + q.y
        \\}
        \\fn tuple_sum() i32 {
        \\    const t: (i32, i32) = (10, 20)
        \\    return t.0 + t.1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i32 = comptime arr_sum(1)
        \\    const b: i32 = comptime point_sum()
        \\    const c: i32 = comptime tuple_sum()
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("27\n22\n30\n", try normalizeNewlines(arena, res.stdout));
}

test "e2e: generic interface constraints and associated type dispatch" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Seq(comptime T: type) {
        \\    type Item
        \\    fn first(self: *const Self) T
        \\    fn second(self: *const Self) T
        \\    fn item(self: *const Self) Self.Item
        \\}
        \\const Pair = struct {
        \\    a: i32,
        \\    b: i32,
        \\    item: i32,
        \\}
        \\fn (self: *const Pair) first() i32 {
        \\    return self.a
        \\}
        \\fn (self: *const Pair) second() i32 {
        \\    return self.b
        \\}
        \\fn (self: *const Pair) item() i32 {
        \\    return self.item
        \\}
        \\fn combine(comptime T: type where T: Seq(i32), v: *const T) i32 {
        \\    return v.first() + v.second()
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p : Pair = Pair{ .a = 2, .b = 4, .item = 42 }
        \\    std.io.println(combine(Pair, &p))
        \\    const s : Seq(i32) = Seq(i32).from(Pair, &p)
        \\    std.io.println(s.item())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "6\n42\n");
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "@klang.iface_fail");
    try expectContains(ir, "icmp eq ptr");

    const missing_method =
        \\interface Seq(comptime T: type) {
        \\    fn first(self: *const Self) T
        \\    fn second(self: *const Self) T
        \\}
        \\const Plain = struct {
        \\    n: i32,
        \\}
        \\fn combine(comptime T: type where T: Seq(i32), v: *const T) i32 {
        \\    return v.first() + v.second()
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p : Plain = Plain{ .n = 1 }
        \\    std.io.println(combine(Plain, &p))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, missing_method, "does not satisfy interface");

    const assoc_mismatch =
        \\interface Source {
        \\    type Item
        \\    fn first(self: *const Self) Optional(Self.Item)
        \\    fn second(self: *const Self) Optional(Self.Item)
        \\}
        \\const Bad = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Bad) first() Optional(i32) {
        \\    return .{ .some = 1 }
        \\}
        \\fn (self: *const Bad) second() Optional(i64) {
        \\    return .{ .some = 2 }
        \\}
        \\fn take(comptime S: type where S: Source, s: *const S) struct {} {
        \\    std.io.println(1)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b : Bad = Bad{ .n = 0 }
        \\    take(Bad, &b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, assoc_mismatch, "associated type");
}

test "e2e: generic interface with associated type and tuple destructuring" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\interface Iterable(comptime Tag: type) {
        \\    type Iter
        \\    fn iterate(self: *const Self) Self.Iter
        \\}
        \\const RangeIter = struct {
        \\    n: i32,
        \\}
        \\fn (self: *RangeIter) next() Optional(i32) {
        \\    self.n += 1
        \\    if (self.n > 3) {
        \\        return .{ .none }
        \\    }
        \\    return .{ .some = self.n }
        \\}
        \\const Range = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Range) iterate() RangeIter {
        \\    return RangeIter{ .n = 0 }
        \\}
        \\fn sum((x, y): (i32, i32)) i32 {
        \\    return x + y
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var r : Range = Range{ .n = 0 }
        \\    const it: Iterable(i32) = Iterable(i32).from(Range, &r)
        \\    var iter: RangeIter = r.iterate()
        \\    while (true) {
        \\        switch (iter.next()) {
        \\            .some as x => std.io.println(x),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var a: i32 = 0
        \\    var b: i32 = 0
        \\    var c: i32 = 0
        \\    ((a, b), c) = ((4, 5), 0)
        \\    (a, _) = (4, 9)
        \\    std.io.println(sum((a, b)))
        \\    (a, b) = (4, 6)
        \\    std.io.println(a + b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "1\n2\n3\n9\n10\n");

    const missing_iterate =
        \\interface Empty(comptime T: type) {
        \\    fn ping(self: *const Self) T
        \\}
        \\const E = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const E) ping() i32 {
        \\    return self.n
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const e : E = E{ .n = 1 }
        \\    const it : Empty(i32) = Empty(i32).from(E, &e)
        \\    for it as x: i32 {
        \\        std.io.println(x)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, missing_iterate, "is not a builtin iterable");

    const missing_next =
        \\interface Iterable(comptime Iter: type) {
        \\    fn iterate(self: *const Self) Iter
        \\}
        \\const BadIter = struct {
        \\    n: i32,
        \\}
        \\const Range = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Range) iterate() BadIter {
        \\    return BadIter{ .n = 0 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Range = Range{ .n = 0 }
        \\    const it: Iterable(BadIter) = Iterable(BadIter).from(Range, &r)
        \\    for it as x: i32 {
        \\        std.io.println(x)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, missing_next, "is not a builtin iterable");

    const item_mismatch =
        \\interface Iterable(comptime Iter: type) {
        \\    fn iterate(self: *const Self) Iter
        \\}
        \\const RangeIter = struct {
        \\    n: i32,
        \\}
        \\fn (self: *RangeIter) next() Optional(i32) {
        \\    return .{ .some = self.n }
        \\}
        \\const Range = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Range) iterate() RangeIter {
        \\    return RangeIter{ .n = 0 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Range = Range{ .n = 0 }
        \\    const it: Iterable(RangeIter) = Iterable(RangeIter).from(Range, &r)
        \\    for it as x: i64 {
        \\        std.io.println(x)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, item_mismatch, "is not a builtin iterable");

    const tuple_count =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: i32 = 0
        \\    var b: i32 = 0
        \\    (a, b) = (1, 2, 3)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, tuple_count, "tuple destructuring expects");
}

test "e2e: closures by reference and mutable capture" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn makeCounter(start: i32) fn() i32 {
        \\    var n: i32 = start
        \\    return fn() i32 {
        \\        n += 1
        \\        return n
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const c : fn() i32 = makeCounter(0)
        \\    std.io.println(c())
        \\    std.io.println(c())
        \\    var x: i32 = 0
        \\    const inc : fn() i32 = fn() i32 {
        \\        x += 1
        \\        return x
        \\    }
        \\    std.io.println(inc())
        \\    std.io.println(inc())
        \\    std.io.println(x)
        \\    var counter: u8 = 0
        \\    const alloc : fn(*u8, u64) Optional(*u8) = fn(ctx: *u8, n: usize) Optional(*u8) {
        \\        counter += 1
        \\        const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\        switch (r) {
        \\            .ok as s => return .{ .some = &s[0] },
        \\            .err => return .{ .none },
        \\        }
        \\    }
        \\    const free : fn(*u8, *u8) struct {} = fn(ctx: *u8, p: *u8) struct {} {
        \\        counter += 10
        \\        std.heap.page_allocator.free(p)
        \\    }
        \\    const realloc : fn(*u8, *u8, u64) Optional(*u8) = fn(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\        counter += 100
        \\        const r : Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\        switch (r) {
        \\            .ok as s => return .{ .some = &s[0] },
        \\            .err => return .{ .none },
        \\        }
        \\    }
        \\    const a : std.mem.Allocator = std.mem.Allocator.init(&counter, alloc, free, realloc)
        \\    const r : Result([]u8, AllocError) = a.alloc(u8, 4)
        \\    switch (r) {
        \\        .ok as buf => {
        \\            std.io.println(buf.len)
        \\            a.free(buf)
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println(counter)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "1\n2\n1\n2\n2\n4\n11\n");

    const captured_const =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const limit: i32 = 3
        \\    const f: fn() i32 = fn() i32 {
        \\        limit += 1
        \\        return limit
        \\    }
        \\    std.io.println(f())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, captured_const, "cannot assign to captured constant");

    const bad_callback =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var counter: u8 = 0
        \\    const bad : fn(*u8, u64) i32 = fn(ctx: *u8, n: usize) i32 {
        \\        counter += 1
        \\        return 1
        \\    }
        \\    const free : fn(*u8, *u8) struct {} = fn(ctx: *u8, p: *u8) struct {} {
        \\    }
        \\    const realloc : fn(*u8, *u8, u64) Optional(*u8) = fn(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\        return .{ .none }
        \\    }
        \\    const a: std.mem.Allocator = std.mem.Allocator.init(&counter, bad, free, realloc)
        \\    const r: Result([]u8, AllocError) = a.alloc(u8, 4)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, bad_callback, "expected type");
}

test "e2e: C ABI structs extern function values and asm operands" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module example.com/ptlib\nversion v1.0.0\n");
    try writeNested(tmp.dir, "lib.klang",
        \\pub const Point = struct {
        \\    x: i32,
        \\    y: i64,
        \\}
        \\pub extern fn point_sum(p: Point) i32 {
        \\    return p.x
        \\}
        \\pub extern fn point_make(x: i32, y: i64) Point {
        \\    return Point{ .x = x, .y = y }
        \\}
        \\pub extern fn point_scale(p: Point, k: i32) Point {
        \\    return Point{ .x = p.x * k, .y = p.y + p.y }
        \\}
        \\pub extern fn (self: Point) point_total() i32 {
        \\    return self.x
        \\}
        \\
    );
    const lib_res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(lib_res.stdout);
    defer gpa.free(lib_res.stderr);
    try expectExit(lib_res, 0);
    const lib_ir = try tmp.dir.readFileAlloc(io, ".klang/out/ptlib.ll", arena, .limited(1 << 20));
    try expectContains(lib_ir, "%struct.Point = type { i32, i64 }");
    try expectContains(lib_ir, "define i32 @point_sum(%struct.Point %arg.0)");
    try expectContains(lib_ir, "define %struct.Point @point_make(i32 %arg.0, i64 %arg.1)");
    try expectContains(lib_ir, "define i32 @point_total(%struct.Point %arg.0)");

    const lib_suffix = if (builtin.os.tag == .windows) ".lib" else ".a";
    try tmp.dir.deleteFile(io, "lib.klang");
    tmp.dir.deleteFile(io, "klang.lock") catch {};
    try writeNested(tmp.dir, "klang.mod", "module example.com/ptapp\nversion v1.0.0\n");
    try writeNested(tmp.dir, "build.klang", try std.fmt.allocPrint(arena,
        \\pub fn build(b: *std.Build) struct {{}} {{
        \\    b.linkLib(".klang/out/ptlib{s}")
        \\}}
        \\
    , .{lib_suffix}));
    try writeNested(tmp.dir, "main.klang",
        \\const Point = struct {
        \\    x: i32,
        \\    y: i64,
        \\}
        \\extern fn point_sum(p: Point) i32
        \\extern fn point_make(x: i32, y: i64) Point
        \\extern fn point_scale(p: Point, k: i32) Point
        \\extern fn point_total(self: Point) i32
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p : Point = point_make(3, 4)
        \\    std.io.println(point_sum(p))
        \\    std.io.println(p.x)
        \\    std.io.println(p.y)
        \\    const f: fn(Point, i32) Point = point_scale
        \\    const q : Point = f(p, 2)
        \\    std.io.println(q.x)
        \\    std.io.println(q.y)
        \\    std.io.println(p.point_total())
        \\    var out: i32 = 0
        \\    const a: i32 = 5
        \\    asm("movl $1, $0", "=r,r", out, a)
        \\    std.io.println(out)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const app_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(app_res.stdout);
    defer gpa.free(app_res.stderr);
    try expectExit(app_res, 0);
    try std.testing.expectEqualStrings("3\n3\n4\n6\n8\n3\n5\n", try normalizeNewlines(arena, app_res.stdout));
    const app_ir = try tmp.dir.readFileAlloc(io, ".klang/out/ptapp.ll", arena, .limited(1 << 20));
    try expectContains(app_ir, "asm sideeffect \"movl $1, $0\", \"=r,r\"");
    try expectContains(app_ir, "define internal i32 @klang.extern_wrap.point_total(ptr %env, %struct.Point %arg.0)");
    try expectContains(app_ir, "call i32 @point_sum(%struct.Point");

    try writeNested(tmp.dir, "main.klang",
        \\fn f(a: i32, ...) i32 {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(f(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "'...' is only allowed in extern function parameters");

    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    var out: i32 = 0
        \\    asm("nop", "=?", out)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "invalid asm constraint");

    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    var out: i32 = 0
        \\    asm("nop", "=r,r", out)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "asm operand count");

    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    asm("nop", "=r", 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "not assignable");
}

test "e2e: comptime value params in generic types and array lengths" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Box = struct(comptime T: type, comptime N: i32) {
        \\    items: [N]T,
        \\    value: T,
        \\}
        \\interface Fixed(comptime N: i32) {
        \\    fn size(self: *const Self) i32
        \\    fn first(self: *const Self, data: [N]i32) i32
        \\}
        \\const Pair = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Pair) size() i32 {
        \\    return 3
        \\}
        \\fn (self: *const Pair) first(data: [3]i32) i32 {
        \\    return data[0]
        \\}
        \\fn make(comptime N: i32) [N * 2]i32 {
        \\    var arr: [N * 2]i32 = undefined
        \\    for 0..N * 2 as i: i32 {
        \\        arr[i] = i + 1
        \\    }
        \\    return arr
        \\}
        \\fn use(comptime T: type where T: Fixed(3), v: *const T) i32 {
        \\    return v.size()
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b: Box(i32, 3) = .{ .items = .{ 1, 2, 3 }, .value = 7 }
        \\    std.io.println(b.value)
        \\    std.io.println(b.items.len)
        \\    std.io.println(b.items[1])
        \\    const b2 : Box(i32, 2) = Box(i32, 2){ .items = .{ 4, 5 }, .value = 6 }
        \\    std.io.println(b2.value)
        \\    std.io.println(b2.items[1])
        \\    const a : [4]i32 = make(2)
        \\    std.io.println(a.len)
        \\    std.io.println(a[3])
        \\    const p : Pair = Pair{ .n = 0 }
        \\    const f : Fixed(3) = Fixed(3).from(Pair, &p)
        \\    std.io.println(f.size())
        \\    std.io.println(f.first(.{ 9, 8, 7 }))
        \\    std.io.println(use(Pair, &p))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "7\n3\n2\n6\n5\n4\n4\n3\n9\n3\n");

    const runtime_len =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var n: i64 = 3
        \\    n = std.time.timestamp()
        \\    var arr: [n]i32 = undefined
        \\    arr[0] = 1
        \\    std.io.println(arr[0])
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, runtime_len, "not a compile-time constant");

    const bad_value =
        \\const Box = struct(comptime T: type, comptime N: i32) {
        \\    items: [N]T,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b: Box(i32, true) = .{ .items = .{ 1, 2, 3 } }
        \\    std.io.println(b.items[0])
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, bad_value, "comptime value is not an integer");
}

test "e2e: comptime defer cleanup" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\comptime fn helper() struct {} {
        \\}
        \\comptime fn value() i32 {
        \\    defer helper()
        \\    return 42
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(comptime value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "42\n");

    const boom =
        \\comptime fn boom() struct {} {
        \\    const x: i32 = 1 / 0
        \\}
        \\comptime fn value() i32 {
        \\    defer boom()
        \\    return 42
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(comptime value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, boom, "division by zero in comptime expression");
}

test "e2e: generic inference static methods and nested Self dispatch" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const MyErr = error{Bad}
        \\interface Nested {
        \\    fn get(self: Self) i32
        \\    fn opt(self: Self) Optional(Self)
        \\    fn arr(self: Self) [2]Self
        \\    fn res(self: Self) Result(Self, MyErr)
        \\    fn map(self: Self, f: fn(Self) Self) Self
        \\    fn reverse(self: Self, items: []Self) []Self
        \\}
        \\interface Source {
        \\    type Item
        \\    fn next(self: *const Self) Optional(Self.Item)
        \\}
        \\const X = struct {
        \\    pub v: i32,
        \\}
        \\fn (self: X) get() i32 {
        \\    return self.v
        \\}
        \\fn (self: X) opt() Optional(X) {
        \\    return .{ .some = X{ .v = self.v + 1 } }
        \\}
        \\fn (self: X) arr() [2]X {
        \\    return .{ X{ .v = self.v }, X{ .v = self.v + 2 } }
        \\}
        \\fn (self: X) res() Result(X, MyErr) {
        \\    return .{ .ok = X{ .v = self.v + 5 } }
        \\}
        \\fn (self: X) map(f: fn(X) X) X {
        \\    return f(self)
        \\}
        \\fn (self: X) reverse(items: []X) []X {
        \\    return items
        \\}
        \\fn (self: *const X) next() Optional(i32) {
        \\    return .{ .some = self.v }
        \\}
        \\fn first(comptime S: type where S: Source, s: *const S) Self.Item {
        \\    const v : Optional(i32) = s.next()
        \\    switch (v) {
        \\        .some as x => {
        \\            return x
        \\        },
        \\        .none => {
        \\            return 0
        \\        },
        \\    }
        \\}
        \\const Box = struct(comptime T: type) {
        \\    value: T,
        \\}
        \\fn Box.single(comptime T: type, v: T) Box(T) {
        \\    return Box(T){ .value = v }
        \\}
        \\const Math = struct {
        \\    n: i32,
        \\}
        \\fn Math.twice(comptime T: type, v: T) T {
        \\    return v + v
        \\}
        \\comptime fn Math.double(v: i32) i32 {
        \\    return v * 2
        \\}
        \\fn add(comptime T: type, a: T, b: T) T {
        \\    return a + b
        \\}
        \\fn bump(x: Nested) Nested {
        \\    const v : i32 = x.get()
        \\    return Nested.from(X, X{ .v = v + 10 })
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const n: Nested = Nested.from(X, X{ .v = 3 })
        \\    const o : Optional(Nested) = n.opt()
        \\    switch (o) {
        \\        .some as v => {
        \\            std.io.println(v.get())
        \\        },
        \\        .none => {
        \\            std.io.println(0)
        \\        },
        \\    }
        \\    const a : [2]Nested = n.arr()
        \\    std.io.println(a[0].get())
        \\    std.io.println(a[1].get())
        \\    const r : Result(Nested, MyErr) = n.res()
        \\    switch (r) {
        \\        .ok as v => {
        \\            std.io.println(v.get())
        \\        },
        \\        .err as e => {
        \\            std.io.println(e)
        \\        },
        \\    }
        \\    const m : Nested = n.map(bump)
        \\    std.io.println(m.get())
        \\    const items: [2]Nested = .{ Nested.from(X, X{ .v = 7 }), Nested.from(X, X{ .v = 8 }) }
        \\    const rev : []Nested = n.reverse(items)
        \\    for rev as it: Nested {
        \\        std.io.println(it.get())
        \\    }
        \\    const x : X = X{ .v = 42 }
        \\    std.io.println(first(X, &x))
        \\    const b : Box(i32) = Box.single(i32, 5)
        \\    std.io.println(b.value)
        \\    const b2 : Box(i64) = Box{ .value = 9 }
        \\    std.io.println(b2.value)
        \\    std.io.println(Math.twice(21))
        \\    std.io.println(comptime Math.double(21))
        \\    std.io.println(add(2, 3))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "4\n3\n5\n8\n13\n7\n8\n42\n5\n9\n42\n42\n5\n");

    const conflict =
        \\fn same(comptime T: type, a: T, b: T) T {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(same(1, "x"))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, conflict, "conflicting inferred types for 'T'");

    const no_infer =
        \\fn make(comptime T: type, n: i32) T {
        \\    return undefined
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: i32 = make(1)
        \\    std.io.println(v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, no_infer, "cannot infer type argument for 'T'");

    const generic_static_needs_comptime =
        \\const Box = struct(comptime T: type) {
        \\    value: T,
        \\}
        \\fn Box.bad(v: i32) i32 {
        \\    return v
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(Box.bad(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, generic_static_needs_comptime, "requires comptime parameters");

    const runtime_comptime_static =
        \\const Math = struct {
        \\    n: i32,
        \\}
        \\comptime fn Math.double(v: i32) i32 {
        \\    return v * 2
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(Math.double(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, runtime_comptime_static, "can only be called in comptime context");

    const unbound_assoc =
        \\interface Source {
        \\    type Item
        \\    fn next(self: *const Self) i32
        \\}
        \\const Counter = struct {
        \\    n: i32,
        \\}
        \\fn (self: *const Counter) next() i32 {
        \\    return self.n
        \\}
        \\fn first(comptime S: type where S: Source, s: *const S) Self.Item {
        \\    return s.next()
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const c : Counter = Counter{ .n = 1 }
        \\    std.io.println(first(Counter, &c))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, unbound_assoc, "associated type 'Self.Item' is not determined");
}

test "e2e: internal klang function ABI across modules" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try writeNested(tmp.dir, "klang.mod", "module example.com/klib74\nversion v1.0.0\n");
    try writeNested(tmp.dir, "lib.klang",
        \\pub fn klang_add(a: i32, b: i32) i32 {
        \\    return a + b
        \\}
        \\
    );
    const lib_res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(lib_res.stdout);
    defer gpa.free(lib_res.stderr);
    try expectExit(lib_res, 0);
    const lib_ir = try tmp.dir.readFileAlloc(io, ".klang/out/klib74.ll", arena, .limited(1 << 20));
    try expectContains(lib_ir, "define i32 @klang_add(ptr %env, i32 %arg.0, i32 %arg.1)");

    const lib_suffix = if (builtin.os.tag == .windows) ".lib" else ".a";
    try tmp.dir.deleteFile(io, "lib.klang");
    tmp.dir.deleteFile(io, "klang.lock") catch {};
    try writeNested(tmp.dir, "klang.mod", "module example.com/kapp74\nversion v1.0.0\n");
    try writeNested(tmp.dir, "build.klang", try std.fmt.allocPrint(arena,
        \\pub fn build(b: *std.Build) struct {{}} {{
        \\    b.linkLib(".klang/out/klib74{s}")
        \\}}
        \\
    , .{lib_suffix}));
    try writeNested(tmp.dir, "main.klang",
        \\extern klang fn klang_add(a: i32, b: i32) i32
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(klang_add(3, 4))
        \\    const f : fn(i32, i32) i32 = klang_add
        \\    std.io.println(f(5, 6))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const app_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(app_res.stdout);
    defer gpa.free(app_res.stderr);
    try expectExit(app_res, 0);
    try std.testing.expectEqualStrings("7\n11\n", try normalizeNewlines(arena, app_res.stdout));
    const app_ir = try tmp.dir.readFileAlloc(io, ".klang/out/kapp74.ll", arena, .limited(1 << 20));
    try expectContains(app_ir, "declare i32 @klang_add(ptr, i32, i32)");
    try expectContains(app_ir, "call i32 @klang_add(ptr null, i32 3, i32 4)");

    try writeNested(tmp.dir, "main.klang",
        \\extern klang fn bad(a: i32) i32 {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(bad(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const bad_res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(bad_res.stdout);
    defer gpa.free(bad_res.stderr);
    try expectExit(bad_res, 1);
    try expectContains(bad_res.stderr, "cannot have a body");
}

test "e2e: std.iter reductions string time containers and target restrictions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const E = error{Bad}
        \\fn add(acc: i64, x: i64) i64 {
        \\    return acc + x
        \\}
        \\fn is_even(x: i64) bool {
        \\    return x % 2 == 0
        \\}
        \\fn worker(x: i32) Result(struct {}, E) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [4]i64 = .{ 1, 2, 3, 4 }
        \\    std.io.println(std.iter.fold(a, 0, add))
        \\    std.io.println(std.iter.any(a, is_even))
        \\    std.io.println(std.iter.all(a, is_even))
        \\    std.io.println(std.iter.count(a))
        \\    const m : std.iter.iterator = std.iter.map(a, fn(x: i64) i64 { return x * 2 })
        \\    std.io.println(std.iter.fold(m, 0, add))
        \\    std.io.println(std.iter.any(1..3, is_even))
        \\    std.io.println(std.string.eql("abc", "abc"))
        \\    std.io.println(std.string.eql("abc", "abd"))
        \\    std.io.println(std.string.startsWith("hello", "he"))
        \\    std.io.println(std.string.endsWith("hello", "lo"))
        \\    std.io.println(std.string.eql("", ""))
        \\    std.time.sleep(1)
        \\    std.io.println(std.time.timestamp() > 0)
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(std.heap.page_allocator)
        \\    const r1 : Result(struct {}, AllocError) = list.append(3)
        \\    const r2 : Result(struct {}, AllocError) = list.append(7)
        \\    const idx : Optional(u64) = list.indexOf(7)
        \\    switch (idx) {
        \\        .some as i => {
        \\            std.io.println(i)
        \\        },
        \\        .none => {
        \\            std.io.println(-1)
        \\        },
        \\    }
        \\    std.io.println(list.contains(3))
        \\    std.io.println(list.contains(9))
        \\    list.deinit()
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 1 })
        \\    switch (t) {
        \\        .ok as h => {
        \\            h.detach()
        \\        },
        \\        .err => {
        \\            std.io.println("spawn failed")
        \\        },
        \\    }
        \\    std.time.sleep(5)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\10
        \\true
        \\false
        \\4
        \\20
        \\true
        \\true
        \\false
        \\true
        \\true
        \\true
        \\true
        \\1
        \\true
        \\false
        \\
    );

    const bad_string =
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(std.string.eql("a", 1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectBuildError(arena, &tmp, bad_string, "std.string function requires string or byte slice arguments");

    const restricted_thread =
        \\const E = error{Bad}
        \\fn worker(x: i32) Result(struct {}, E) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 1 })
        \\    switch (t) {
        \\        .ok as h => {
        \\            const r : Result(struct {}, ThreadError) = h.join()
        \\            switch (r) {
        \\                .ok => std.io.println("ok"),
        \\                .err => std.io.println("err"),
        \\            }
        \\        },
        \\        .err => std.io.println("spawn err"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeNested(tmp.dir, "main.klang", restricted_thread);
    const res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=wasm32-freestanding" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "not supported on wasm32/freestanding targets");
}

test "e2e: string search trim and list reverse" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn showIdx(o: Optional(usize)) struct {} {
        \\    switch (o) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    showIdx(std.string.indexOf("hello", "ll"))
        \\    showIdx(std.string.indexOf("hello", "xyz"))
        \\    showIdx(std.string.indexOf("abc", ""))
        \\    std.io.println(std.string.contains("hello", "ell"))
        \\    std.io.println(std.string.contains("hello", "xyz"))
        \\    std.io.println(std.string.eql(std.string.trim("  \t hi \n"), "hi"))
        \\    std.io.println(std.string.eql(std.string.trim("   "), ""))
        \\    var list : std.ArrayList(i32) = std.ArrayList(i32).init(std.heap.page_allocator)
        \\    const r1 : Result(struct {}, AllocError) = list.append(1)
        \\    const r2 : Result(struct {}, AllocError) = list.append(2)
        \\    const r3 : Result(struct {}, AllocError) = list.append(3)
        \\    list.reverse()
        \\    std.io.println(list.items)
        \\    list.deinit()
        \\    var ul : std.ArrayListUnmanaged(i32) = std.ArrayListUnmanaged(i32).init()
        \\    const u1 : Result(struct {}, AllocError) = ul.append(std.heap.page_allocator, 4)
        \\    const u2 : Result(struct {}, AllocError) = ul.append(std.heap.page_allocator, 5)
        \\    ul.reverse()
        \\    std.io.println(ul.items)
        \\    ul.deinit(std.heap.page_allocator)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\2
        \\-1
        \\0
        \\true
        \\false
        \\true
        \\true
        \\[3, 2, 1]
        \\[5, 4]
        \\
    );

    try expectBuildError(arena, &tmp, "fn main() Result(struct {}, ProcessError) {\n    std.io.println(std.string.indexOf(\"a\", 1))\n    return .{ .ok = .{} }\n}\n", "std.string function requires string or byte slice arguments");
}

test "e2e: std.string.String owned buffer utf8 basics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var alloc: std.mem.Allocator = std.heap.page_allocator
        \\    const r: Result(std.string.String, AllocError) = std.string.String.init(alloc, "héllo")
        \\    var s: std.string.String = switch (r) {
        \\        .ok as v => v,
        \\        .err as _ => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "oom" } },
        \\    }
        \\    std.io.println(s.len())
        \\    std.io.println(s.capacity())
        \\    std.io.println(s.isEmpty())
        \\    std.io.println(s)
        \\    const app: Result(struct {}, AllocError) = s.append(" 世界")
        \\    switch (app) {
        \\        .ok => {},
        \\        .err as _ => return .{ .err = .{ .tag = .Failed, .code = 3, .message = "append" } },
        \\    }
        \\    std.io.println(s.len())
        \\    std.io.println(s.capacity())
        \\    std.io.println(s)
        \\    const sl: []u8 = s.asSlice()
        \\    sl[0] = 88
        \\    std.io.println(s)
        \\    const cc: Result(usize, std.string.Utf8Error) = s.charCount()
        \\    switch (cc) {
        \\        .ok as n => std.io.println(n),
        \\        .err => std.io.println("cc-err"),
        \\    }
        \\    std.io.println(s.isValidUtf8())
        \\    const tr: Result(std.string.Text, std.string.Utf8Error) = s.asText()
        \\    switch (tr) {
        \\        .ok as t => std.io.println(t.byteLen()),
        \\        .err => std.io.println("t-err"),
        \\    }
        \\    s.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\6
        \\6
        \\false
        \\héllo
        \\13
        \\13
        \\héllo 世界
        \\Xéllo 世界
        \\8
        \\true
        \\13
        \\
    );
}

test "e2e: std.string.Text utf8 validation and traversal" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn chk(b: []const u8) struct {} {
        \\    const r: Result(std.string.Text, std.string.Utf8Error) = std.string.Text.from(b)
        \\    switch (r) {
        \\        .ok => std.io.println(0),
        \\        .err => std.io.println(1),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.string.Text, std.string.Utf8Error) = std.string.Text.from("héllo 世界")
        \\    const t: std.string.Text = switch (r) {
        \\        .ok as v => v,
        \\        .err as _ => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "utf8" } },
        \\    }
        \\    std.io.println(t.byteLen())
        \\    std.io.println(t.charCount())
        \\    std.io.println(t.isEmpty())
        \\    const c0: Optional(u32) = t.charAt(0)
        \\    switch (c0) { .some as cp => std.io.println(cp), .none => std.io.println(-1) }
        \\    const c1: Optional(u32) = t.charAt(1)
        \\    switch (c1) { .some as cp => std.io.println(cp), .none => std.io.println(-1) }
        \\    const sl: Optional(std.string.Text) = t.sliceChars(1, 4)
        \\    switch (sl) { .some as st => std.io.println(st), .none => std.io.println("none") }
        \\    const oob: Optional(u32) = t.charAt(99)
        \\    switch (oob) { .some as cp => std.io.println(cp), .none => std.io.println(-1) }
        \\    std.io.println(t)
        \\    var it: std.string.CharsIterator = t.chars()
        \\    while (true) {
        \\        const n: Optional(u32) = it.next()
        \\        switch (n) {
        \\            .some as cp => std.io.println(cp),
        \\            .none => { break },
        \\        }
        \\    }
        \\    const bad_cont: [2]u8 = .{ 0xC3, 0x28 }
        \\    const overlong: [2]u8 = .{ 0xC0, 0x80 }
        \\    const surrogate: [3]u8 = .{ 0xED, 0xA0, 0x80 }
        \\    const too_big: [4]u8 = .{ 0xF4, 0x90, 0x80, 0x80 }
        \\    const truncated: [1]u8 = .{ 0xE0 }
        \\    const valid_a: [1]u8 = .{ 0x41 }
        \\    chk(bad_cont)
        \\    chk(overlong)
        \\    chk(surrogate)
        \\    chk(too_big)
        \\    chk(truncated)
        \\    chk(valid_a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\13
        \\8
        \\false
        \\104
        \\233
        \\éll
        \\-1
        \\héllo 世界
        \\104
        \\233
        \\108
        \\108
        \\111
        \\32
        \\19990
        \\30028
        \\1
        \\1
        \\1
        \\1
        \\1
        \\0
        \\
    );
}

test "e2e: reject invalid std.string struct usage" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    const r: Result(std.string.String, AllocError) = std.string.String.init(x, "a")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'std.mem.Allocator', found 'i32'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    const r: Result(std.string.Text, std.string.Utf8Error) = std.string.Text.from(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type '[]const u8', found 'i32'");

    try expectBuildError(arena, &tmp,
        \\fn use(s: std.string.String) struct {} {
        \\    s.nope()
        \\    return .{}
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.string.String' has no method 'nope'");

    try expectBuildError(arena, &tmp,
        \\fn use(t: std.string.Text) struct {} {
        \\    t.nope()
        \\    return .{}
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.string.Text' has no method 'nope'");

    try expectBuildError(arena, &tmp,
        \\fn use(t: std.string.Text) struct {} {
        \\    const n: Optional(u32) = t.chars().next()
        \\    return .{}
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.string.CharsIterator.next' requires an assignable receiver");

    try expectBuildError(arena, &tmp,
        \\fn use(s: std.string.String) struct {} {
        \\    const b: []u8 = s.bytes
        \\    return .{}
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "field access is not allowed on type 'std.string.String'");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: std.string.String = .{}
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'std.string.String' cannot be constructed with a struct literal");
}

test "e2e: std.string.String allocation failure and invalid utf8" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn allocBytes(ctx: *u8, n: usize) Optional(*u8) {
        \\    const r: Result([]u8, AllocError) = std.heap.page_allocator.alloc(u8, n)
        \\    switch (r) {
        \\        .ok as s => return .{ .some = &s[0] },
        \\        .err => return .{ .none },
        \\    }
        \\}
        \\fn freeBytes(ctx: *u8, p: *u8) struct {} {
        \\    std.heap.page_allocator.free(p)
        \\}
        \\fn denyRealloc(ctx: *u8, p: *u8, n: usize) Optional(*u8) {
        \\    *ctx = u8.truncate(n)
        \\    return .{ .none }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var requested: u8 = 0
        \\    const a: std.mem.Allocator = std.mem.Allocator.init(&requested, allocBytes, freeBytes, denyRealloc)
        \\    const r: Result(std.string.String, AllocError) = std.string.String.init(a, "hi")
        \\    var s: std.string.String = switch (r) {
        \\        .ok as v => v,
        \\        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "init" } },
        \\    }
        \\    const ap: Result(struct {}, AllocError) = s.append("世界")
        \\    switch (ap) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => {
        \\            std.io.println(e)
        \\            std.io.println(requested)
        \\            std.io.println(s.len())
        \\            std.io.println(s.capacity())
        \\            std.io.println(s)
        \\        },
        \\    }
        \\    s.deinit()
        \\    std.io.println(s.len())
        \\    std.io.println(s.capacity())
        \\    const r2: Result(std.string.String, AllocError) = std.string.String.fromBytes(a, "abc")
        \\    switch (r2) {
        \\        .ok as v => {
        \\            std.io.println(v)
        \\            v.deinit()
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const bad: [2]u8 = .{ 0xC3, 0x28 }
        \\    const rb: Result(std.string.String, AllocError) = std.string.String.init(a, bad)
        \\    switch (rb) {
        \\        .ok as v => {
        \\            std.io.println(v.isValidUtf8())
        \\            const tx: Result(std.string.Text, std.string.Utf8Error) = v.asText()
        \\            switch (tx) {
        \\                .ok => std.io.println("unexpected"),
        \\                .err as e => std.io.println(e),
        \\            }
        \\            const cc: Result(usize, std.string.Utf8Error) = v.charCount()
        \\            switch (cc) {
        \\                .ok => std.io.println("unexpected"),
        \\                .err as e => std.io.println(e),
        \\            }
        \\            v.deinit()
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\OutOfMemory
        \\8
        \\2
        \\2
        \\hi
        \\0
        \\0
        \\abc
        \\false
        \\InvalidUtf8
        \\InvalidUtf8
        \\
    );
}

test "e2e: std.string.Text sliceChars boundaries and empty text" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.string.Text, std.string.Utf8Error) = std.string.Text.from("abc世界")
        \\    const t: std.string.Text = switch (r) {
        \\        .ok as v => v,
        \\        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "utf8" } },
        \\    }
        \\    std.io.println(t.byteLen())
        \\    std.io.println(t.charCount())
        \\    const sl: Optional(std.string.Text) = t.sliceChars(3, 5)
        \\    switch (sl) {
        \\        .some as s => std.io.println(s),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const empty_tail: Optional(std.string.Text) = t.sliceChars(5, 5)
        \\    switch (empty_tail) {
        \\        .some as s => std.io.println(s.byteLen()),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const empty_head: Optional(std.string.Text) = t.sliceChars(0, 0)
        \\    switch (empty_head) {
        \\        .some as s => std.io.println(s.byteLen()),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const beyond_end: Optional(std.string.Text) = t.sliceChars(0, 6)
        \\    switch (beyond_end) {
        \\        .some as s => std.io.println(s.byteLen()),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const beyond_both: Optional(std.string.Text) = t.sliceChars(7, 7)
        \\    switch (beyond_both) {
        \\        .some as s => std.io.println(s.byteLen()),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const reversed: Optional(std.string.Text) = t.sliceChars(4, 2)
        \\    switch (reversed) {
        \\        .some as s => std.io.println(s.byteLen()),
        \\        .none => std.io.println("none"),
        \\    }
        \\    const cp: Optional(u32) = t.charAt(4)
        \\    switch (cp) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    const oob: Optional(u32) = t.charAt(5)
        \\    switch (oob) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\    const er: Result(std.string.Text, std.string.Utf8Error) = std.string.Text.from("")
        \\    switch (er) {
        \\        .ok as et => {
        \\            std.io.println(et.isEmpty())
        \\            std.io.println(et.charCount())
        \\        },
        \\        .err => std.io.println("unexpected"),
        \\    }
        \\    const asl: []const u8 = t.asSlice()
        \\    std.io.println(asl.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\9
        \\5
        \\世界
        \\0
        \\0
        \\none
        \\none
        \\none
        \\30028
        \\-1
        \\true
        \\0
        \\9
        \\
    );
}

test "e2e: optional and result combinators" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const E = error{Bad}
        \\fn add1(x: i64) i64 {
        \\    return x + 1
        \\}
        \\fn showOpt(o: Optional(i64)) struct {} {
        \\    switch (o) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Optional(i64) = .{ .some = 5 }
        \\    const b: Optional(i64) = .{ .none }
        \\    std.io.println(Optional.isSome(a))
        \\    std.io.println(Optional.isNone(b))
        \\    std.io.println(Optional.isSome(b))
        \\    std.io.println(Optional.mapOr(a, 0, add1))
        \\    std.io.println(Optional.mapOr(b, 99, add1))
        \\    const okr: Result(i64, E) = .{ .ok = 7 }
        \\    const errr: Result(i64, E) = .{ .err = .Bad }
        \\    std.io.println(Result.isOk(okr))
        \\    std.io.println(Result.isErr(errr))
        \\    std.io.println(Result.isOk(errr))
        \\    std.io.println(Result.unwrapOr(okr, 0))
        \\    std.io.println(Result.unwrapOr(errr, 42))
        \\    showOpt(Result.toOptional(okr))
        \\    showOpt(Result.toOptional(errr))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\true
        \\true
        \\false
        \\6
        \\99
        \\true
        \\true
        \\false
        \\7
        \\42
        \\7
        \\-1
        \\
    );

    try expectBuildError(arena, &tmp,
        \\fn bad(x: i64) struct {} {
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Optional(i64) = .{ .some = 1 }
        \\    std.io.println(Optional.mapOr(a, 0, bad))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot return 'struct {}'");
}

test "e2e: std.iter find position last and nth" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn even(x: i64) bool {
        \\    return x % 2 == 0
        \\}
        \\fn isB(c: u8) bool {
        \\    return c == 98
        \\}
        \\fn showOptI64(o: Optional(i64)) struct {} {
        \\    switch (o) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\}
        \\fn showOptUsize(o: Optional(usize)) struct {} {
        \\    switch (o) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\}
        \\fn showOptU8(o: Optional(u8)) struct {} {
        \\    switch (o) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(-1),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [5]i64 = .{ 1, 2, 3, 4, 5 }
        \\    showOptI64(std.iter.find(arr, even))
        \\    showOptUsize(std.iter.position(arr, even))
        \\    showOptI64(std.iter.last(arr))
        \\    showOptI64(std.iter.nth(arr, 2))
        \\    showOptI64(std.iter.nth(arr, 9))
        \\    showOptI64(std.iter.nth(arr, -1))
        \\    const mapped : std.iter.iterator = std.iter.map(arr, fn(x: i64) i64 { return x * 2 })
        \\    showOptI64(std.iter.find(mapped, even))
        \\    const taken : std.iter.iterator = std.iter.take(arr, 2)
        \\    showOptI64(std.iter.last(taken))
        \\    showOptU8(std.iter.find("abc", isB))
        \\    const z: [1]i64 = .{ 0 }
        \\    const empty : []i64 = z[0..0]
        \\    showOptI64(std.iter.last(empty))
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\2
        \\1
        \\5
        \\3
        \\-1
        \\-1
        \\2
        \\2
        \\98
        \\-1
        \\
    );

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i64 = .{ 1, 2 }
        \\    std.io.println(std.iter.nth(a, "x"))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "index must be an integer");
}

test "e2e: time nanosecond timestamps and task completion" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const E = error{Bad}
        \\fn worker(x: i32) Result(i32, E) {
        \\    std.time.sleep(300)
        \\    return .{ .ok = x + 1 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nano : i64 = std.time.nanoTimestamp()
        \\    const ms : i64 = std.time.millis()
        \\    const ts : i64 = std.time.timestamp()
        \\    std.io.println(nano > 0)
        \\    std.io.println(ms > 0)
        \\    std.io.println(ms / 1000 >= ts - 1)
        \\    const t : Result(std.task.Task, TaskError) = std.task.spawn(worker, .{ 4 })
        \\    switch (t) {
        \\        .ok as h => {
        \\            std.io.println(h.isDone())
        \\            std.time.sleep(500)
        \\            std.io.println(h.isDone())
        \\            const r : Result(i32, TaskError) = h.join()
        \\            switch (r) {
        \\                .ok as v => std.io.println(v),
        \\                .err => std.io.println(-1),
        \\            }
        \\        },
        \\        .err => std.io.println(-1),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\true
        \\true
        \\true
        \\false
        \\true
        \\5
        \\
    );

    try expectBuildError(arena, &tmp, "fn main() Result(struct {}, ProcessError) {\n    const x: i64 = std.time.millis(1)\n    return .{ .ok = .{} }\n}\n", "expects 0 arguments");
}

test "e2e: comptime local const evaluation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const n : i64 = 4
        \\    const doubled : i64 = comptime n * 2
        \\    const label : []const u8 = "ok"
        \\    const same : []const u8 = comptime label
        \\    const arr: [n]i32 = .{ 1, 2, 3, 4 }
        \\    const elem : i64 = comptime arr[2]
        \\    std.io.println(doubled)
        \\    std.io.println(same)
        \\    std.io.println(arr.len)
        \\    std.io.println(elem)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\8
        \\ok
        \\4
        \\3
        \\
    );

    const mutable_src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : i64 = 5
        \\    const before : i64 = comptime m * 2
        \\    const arr: [m]i32 = .{ 1, 2, 3, 4, 5 }
        \\    m = 6
        \\    const after : i64 = comptime m * 2
        \\    m = m + 1
        \\    const after2 : i64 = comptime m * 2
        \\    std.io.println(before)
        \\    std.io.println(arr.len)
        \\    std.io.println(after)
        \\    std.io.println(after2)
        \\    std.io.println(m)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, mutable_src, "10\n5\n12\n14\n7\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i64 = 3
        \\    x = std.time.timestamp()
        \\    const y: i64 = comptime x + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: posix coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86_64-linux-gnu" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "declare i32 @swapcontext(ptr, ptr)");
    try expectContains(ir, "call void (ptr, ptr, i32, ...) @makecontext");
}

test "e2e: musl coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86_64-linux-musl" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl klang_ctx_switch");
    try expectContains(ir, "module asm \"klang_ctx_switch:");
    try expectContains(ir, "module asm \"klang_ctx_entry:");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: aarch64 musl coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=aarch64-linux-musl" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl klang_ctx_switch");
    try expectContains(ir, "module asm \"klang_ctx_switch:");
    try expectContains(ir, "module asm \"stp x19, x20, [x0, #0]");
    try expectContains(ir, "module asm \"ldp x29, x30, [x1, #80]");
    try expectContains(ir, "module asm \"blr x20");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try expectContains(ir, "call ptr @calloc(i64 1, i64 256)");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: riscv64 musl coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=riscv64-linux-musl" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl klang_ctx_switch");
    try expectContains(ir, "module asm \"klang_ctx_switch:");
    try expectContains(ir, "module asm \"sd s0, 0(a0)");
    try expectContains(ir, "module asm \"ld ra, 96(a1)");
    try expectContains(ir, "module asm \"jalr ra, 0(s1)");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try expectContains(ir, "call ptr @calloc(i64 1, i64 256)");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: x86 musl coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86-linux-musl" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl klang_ctx_switch");
    try expectContains(ir, "module asm \"klang_ctx_switch:");
    try expectContains(ir, "module asm \"mov 4(%esp), %eax");
    try expectContains(ir, "module asm \"lea 4(%esp), %ecx");
    try expectContains(ir, "module asm \"call *%edi");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try expectContains(ir, "call ptr @calloc(i32 1, i32 64)");
    try expectContains(ir, "declare ptr @calloc(i32, i32)");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: arm musl coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=arm-linux-musl" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl klang_ctx_switch");
    try expectContains(ir, "module asm \"klang_ctx_switch:");
    try expectContains(ir, "module asm \"str r4, [r0, #0]");
    try expectContains(ir, "module asm \"vstm r12, {d8-d15}");
    try expectContains(ir, "module asm \"blx r5");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try expectContains(ir, "call ptr @calloc(i32 1, i32 256)");
    try expectContains(ir, "declare ptr @calloc(i32, i32)");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: x86_64 macos coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=x86_64-macos" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl _klang_ctx_switch");
    try expectContains(ir, "module asm \"_klang_ctx_switch:");
    try expectContains(ir, "module asm \"_klang_ctx_entry:");
    try expectContains(ir, "module asm \"movq %r12, 16(%rdi)");
    try expectContains(ir, "module asm \"call *%r13");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try expectContains(ir, "call ptr @calloc(i64 1, i64 64)");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);
    try std.testing.expect(std.mem.indexOf(u8, ir, "@getcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: aarch64 macos coroutine backend cross build" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    c.resume()
        \\    c.resume()
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const build_res = try runKlang(arena, tmp.dir, &.{ "build", "-Dtarget=aarch64-macos" });
    defer gpa.free(build_res.stdout);
    defer gpa.free(build_res.stderr);
    try expectExit(build_res, 0);
    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "module asm \".globl _klang_ctx_switch");
    try expectContains(ir, "module asm \"_klang_ctx_switch:");
    try expectContains(ir, "module asm \"_klang_ctx_entry:");
    try expectContains(ir, "module asm \"stp x19, x20, [x0, #0]");
    try expectContains(ir, "module asm \"ldp x29, x30, [x1, #80]");
    try expectContains(ir, "module asm \"blr x20");
    try expectContains(ir, "call void @klang_ctx_switch");
    try expectContains(ir, "ptrtoint ptr @klang_ctx_entry to i64");
    try expectContains(ir, "ptrtoint ptr @__klang.coro.tramp.0 to i64");
    try expectContains(ir, "call ptr @calloc(i64 1, i64 256)");
    try std.testing.expect(std.mem.indexOf(u8, ir, "@swapcontext") == null);
    try std.testing.expect(std.mem.indexOf(u8, ir, "@getcontext") == null);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: coroutine multi-instance and nested resume" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn a() Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    std.io.println(2)
        \\    return .{ .ok = .{} }
        \\}
        \\fn b() Result(struct {}, WorkerError) {
        \\    std.io.println(3)
        \\    std.coroutine.yield()
        \\    std.io.println(4)
        \\    return .{ .ok = .{} }
        \\}
        \\fn inner() Result(struct {}, WorkerError) {
        \\    std.io.println(20)
        \\    std.coroutine.yield()
        \\    std.io.println(21)
        \\    return .{ .ok = .{} }
        \\}
        \\fn outer() Result(struct {}, WorkerError) {
        \\    std.io.println(10)
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(inner, .{})
        \\    const c : std.coroutine.Coroutine = switch (r) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    c.resume()
        \\    std.io.println(11)
        \\    std.coroutine.yield()
        \\    c.resume()
        \\    std.io.println(12)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const ra : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(a, .{})
        \\    const ca : std.coroutine.Coroutine = switch (ra) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    const rb : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(b, .{})
        \\    const cb : std.coroutine.Coroutine = switch (rb) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    ca.resume()
        \\    cb.resume()
        \\    ca.resume()
        \\    cb.resume()
        \\    std.io.println(ca.isDone())
        \\    std.io.println(cb.isDone())
        \\    const ro : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(outer, .{})
        \\    const co : std.coroutine.Coroutine = switch (ro) { .ok as h => h, .err as e => return .{ .ok = .{} } }
        \\    co.resume()
        \\    co.resume()
        \\    std.io.println(co.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "1\n3\n2\n4\ntrue\ntrue\n10\n20\n11\n21\n12\ntrue\n");
}

test "e2e: user-space stackful coroutine" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Boom}
        \\fn worker(n: i32) Result(struct {}, WorkerError) {
        \\    std.io.println(1)
        \\    std.coroutine.yield()
        \\    std.io.println(2)
        \\    std.coroutine.yield()
        \\    std.io.println(3)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(worker, .{ 5 })
        \\    const c : std.coroutine.Coroutine = switch (r) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    std.io.println(0)
        \\    c.resume()
        \\    std.io.println(4)
        \\    c.resume()
        \\    std.io.println(5)
        \\    c.resume()
        \\    std.io.println(6)
        \\    std.io.println(c.isDone())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "0\n1\n4\n2\n5\n3\n6\ntrue\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(std.coroutine.Coroutine, CoroutineError) = std.coroutine.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.coroutine.start' requires a function value as first argument, found 'i64'");
}

test "e2e: comptime immutable capture evaluation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const base : i64 = 4
        \\    const f : fn() struct {} = fn() struct {} {
        \\        const doubled : i64 = comptime base * 2
        \\        const arr: [base]i32 = .{ 1, 2, 3, 4 }
        \\        std.io.println(doubled)
        \\        std.io.println(arr.len)
        \\    }
        \\    f()
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "8\n4\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    const f: fn() struct {} = fn() struct {} {
        \\        x = 4
        \\        const y: i64 = comptime x + 1
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: comptime std iter range source" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn isEven(x: i64) bool {
        \\    return x % 2 == 0
        \\}
        \\fn add(acc: i64, x: i64) i64 {
        \\    return acc + x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const n : i64 = comptime std.iter.count(1..5)
        \\    const a : bool = comptime std.iter.any(1..5, isEven)
        \\    const b : bool = comptime std.iter.all(2..5, isEven)
        \\    const c : i64 = comptime std.iter.fold(1..4, 0, add)
        \\    const buf: [n]i32 = .{ 1, 2, 3, 4 }
        \\    std.io.println(n)
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    std.io.println(buf.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "4\ntrue\nfalse\n6\n4\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i64 = comptime std.iter.count(1..true)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "range bounds must be integers");
}

test "e2e: comptime std iter reductions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn isEven(x: i64) bool {
        \\    return x % 2 == 0
        \\}
        \\fn add(acc: i64, x: i64) i64 {
        \\    return acc + x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [4]i32 = .{ 1, 2, 3, 4 }
        \\    const a : bool = comptime std.iter.any(arr, isEven)
        \\    const b : bool = comptime std.iter.all(arr, isEven)
        \\    const c : i64 = comptime std.iter.fold(arr, 0, add)
        \\    const d : bool = comptime std.iter.any("abc", isEven)
        \\    const buf: [c]i32 = .{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    std.io.println(d)
        \\    std.io.println(buf.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "true\nfalse\n10\ntrue\n10\n");

    try expectBuildError(arena, &tmp,
        \\fn bad(x: i64) i64 {
        \\    return x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [2]i32 = .{ 1, 2 }
        \\    const x: bool = comptime std.iter.any(arr, bad)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "predicate must return bool");
}

test "e2e: comptime std iter count" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [3]i32 = .{ 1, 2, 3 }
        \\    const n : i64 = comptime std.iter.count(arr)
        \\    const m : i64 = comptime std.iter.count("hello")
        \\    const buf: [n]i32 = .{ 4, 5, 6 }
        \\    std.io.println(n)
        \\    std.io.println(m)
        \\    std.io.println(buf.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "3\n5\n3\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i64 = comptime std.iter.count(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "string or array argument");
}

test "e2e: comptime std string functions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : bool = comptime std.string.eql("abc", "abc")
        \\    const b : bool = comptime std.string.startsWith("hello", "he")
        \\    const c : bool = comptime std.string.endsWith("hello", "lo")
        \\    const d : bool = comptime std.string.contains("hello", "ell")
        \\    const t : []const u8 = comptime std.string.trim("  hi \t")
        \\    const e : bool = comptime std.string.eql(t, "hi")
        \\    const arr: [t.len]i32 = .{ 1, 2 }
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    std.io.println(d)
        \\    std.io.println(e)
        \\    std.io.println(arr.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "true\ntrue\ntrue\ntrue\ntrue\n2\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: bool = comptime std.string.eql("a", 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "string arguments");
}

test "e2e: comptime address-taken assignment propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    const p : *i64 = &x
        \\    const a : i64 = comptime x + 1
        \\    x = 4
        \\    const b : i64 = comptime x + 1
        \\    x += 2
        \\    const c : i64 = comptime x + 1
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "4\n5\n7\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    const p : *i64 = &x
        \\    x = 4
        \\    *p = 5
        \\    const y: i64 = comptime x + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: comptime address-taken read propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    const p : *i64 = &x
        \\    const a : i64 = comptime x + 1
        \\    const arr: [x]i32 = .{ 1, 2, 3 }
        \\    std.io.println(a)
        \\    std.io.println(arr.len)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "4\n3\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    const p : *i64 = &x
        \\    const a : i64 = comptime x + 1
        \\    *p = 5
        \\    const b: i64 = comptime x + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: comptime captured mutable read propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 5
        \\    const f : fn() i64 = fn() i64 {
        \\        const z : i64 = comptime x + 1
        \\        return z
        \\    }
        \\    const y : i64 = comptime x * 2
        \\    std.io.println(y)
        \\    std.io.println(f())
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "10\n6\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 5
        \\    const f : fn() struct {} = fn() struct {} {
        \\        x = 6
        \\    }
        \\    const y: i64 = comptime x + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: comptime aggregate field index propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Pair = struct { x: i32, y: i32 }
        \\const Inner = struct { v: i32 }
        \\const Outer = struct { inner: Inner, arr: [2]i32 }
        \\fn main() Result(struct {}, ProcessError) {
        \\    var p : Pair = Pair{ .x = 1, .y = 2 }
        \\    p.x = 5
        \\    p.x += 3
        \\    const a : i64 = comptime p.x * 2
        \\    var arr: [3]i32 = .{ 1, 2, 3 }
        \\    arr[1] = 9
        \\    arr[1] *= 2
        \\    const b : i64 = comptime arr[1] + 1
        \\    const big: [p.x]i32 = .{ 1, 2, 3, 4, 5, 6, 7, 8 }
        \\    var o : Outer = Outer{ .inner = Inner{ .v = 1 }, .arr = .{ 2, 3 } }
        \\    o.inner.v = 5
        \\    o.inner.v += 1
        \\    o.arr[1] = 9
        \\    const n : i64 = comptime o.inner.v + o.arr[1]
        \\    var (x, y): (i32, i32) = (1, 2)
        \\    (x, y) = (7, 8)
        \\    const t : i64 = comptime x + y
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(p.y)
        \\    std.io.println(arr[0])
        \\    std.io.println(big.len)
        \\    std.io.println(n)
        \\    std.io.println(t)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "16\n19\n2\n1\n8\n15\n15\n");

    try expectBuildError(arena, &tmp,
        \\const Box = struct { v: i64 }
        \\fn main() Result(struct {}, ProcessError) {
        \\    var b : Box = Box{ .v = 1 }
        \\    b.v = std.time.timestamp()
        \\    const y: i64 = comptime b.v + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: comptime compound assignment propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    x += 2
        \\    const a : i64 = comptime x * 2
        \\    x *= 3
        \\    const b : i64 = comptime x + 1
        \\    x -= 4
        \\    const c : i64 = comptime x
        \\    x /= 2
        \\    const d : i64 = comptime x
        \\    x %= 3
        \\    const e : i64 = comptime x
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    std.io.println(d)
        \\    std.io.println(e)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "10\n16\n11\n5\n2\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i64 = 3
        \\    x += std.time.timestamp()
        \\    const y: i64 = comptime x + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: comptime assignment propagation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    x = 4
        \\    const a : i64 = comptime x * 2
        \\    x = x + 1
        \\    const b : i64 = comptime x + 1
        \\    const arr: [x]i32 = .{ 1, 2, 3, 4, 5 }
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(arr.len)
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "8\n6\n5\n5\n");

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x : i64 = 3
        \\    const p : *i64 = &x
        \\    *p = 4
        \\    const y: i64 = comptime x + 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "not a compile-time constant");
}

test "e2e: main Result ok exits zero" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("go")
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("go\n", try normalizeNewlines(arena, res.stdout));
    try std.testing.expectEqualStrings("", res.stderr);

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("missing")
        \\}
        \\
    , "missing return in function 'main'");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    return
        \\}
        \\
    , "missing return value in function returning 'Result(struct {}, ProcessError)'");
}

test "e2e: main ProcessError prints stderr and maps exit code" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const io_src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("start")
        \\    defer std.io.println("cleanup")
        \\    return .{ .err = .{ .tag = .Io, .code = 3, .message = "disk full" } }
        \\}
        \\
    ;
    try writeProject(&tmp, io_src);
    const io_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(io_res.stdout);
    defer gpa.free(io_res.stderr);
    try expectExit(io_res, 3);
    try std.testing.expectEqualStrings("start\ncleanup\n", try normalizeNewlines(arena, io_res.stdout));
    try std.testing.expectEqualStrings("error: Io: disk full\n", try normalizeNewlines(arena, io_res.stderr));

    const usage_src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .err = .{ .tag = .Usage, .code = 0, .message = "" } }
        \\}
        \\
    ;
    try writeProject(&tmp, usage_src);
    const usage_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(usage_res.stdout);
    defer gpa.free(usage_res.stderr);
    try expectExit(usage_res, 1);
    try std.testing.expectEqualStrings("", usage_res.stdout);
    try std.testing.expectEqualStrings("error: Usage\n", try normalizeNewlines(arena, usage_res.stderr));

    const notfound_src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .err = .{ .tag = .NotFound, .code = 255, .message = "missing" } }
        \\}
        \\
    ;
    try writeProject(&tmp, notfound_src);
    const notfound_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(notfound_res.stdout);
    defer gpa.free(notfound_res.stderr);
    try expectExit(notfound_res, 255);
    try std.testing.expectEqualStrings("", notfound_res.stdout);
    try std.testing.expectEqualStrings("error: NotFound: missing\n", try normalizeNewlines(arena, notfound_res.stderr));

    const failed_src =
        \\const PosixError = struct {
        \\    tag: error{Boom},
        \\    pos: usize,
        \\}
        \\fn run() Result(struct {}, PosixError) {
        \\    return .{ .err = .{ .tag = .Boom, .pos = 9 } }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r : Result(struct {}, PosixError) = run()
        \\    switch (r) {
        \\        .ok => {},
        \\        .err as e => return .{ .err = .{ .tag = .Failed, .code = 2, .message = "domain failed" } },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, failed_src);
    const failed_res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(failed_res.stdout);
    defer gpa.free(failed_res.stderr);
    try expectExit(failed_res, 2);
    try std.testing.expectEqualStrings("", failed_res.stdout);
    try std.testing.expectEqualStrings("error: Failed: domain failed\n", try normalizeNewlines(arena, failed_res.stderr));

    try expectBuildError(arena, &tmp,
        \\fn main() i32 {
        \\    return 0
        \\}
        \\
    , "main must return 'Result(struct {}, ProcessError)'");
    try expectBuildError(arena, &tmp,
        \\fn main() struct {} {
        \\}
        \\
    , "main must return 'Result(struct {}, ProcessError)'");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(i32, ProcessError) {
        \\    return .{ .ok = 1 }
        \\}
        \\
    , "main 'Result' ok type must be 'struct {}'");
    try expectBuildError(arena, &tmp,
        \\const WorkerError = error{Boom}
        \\fn main() Result(struct {}, WorkerError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main 'Result' error type must be 'ProcessError'");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, i32) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main 'Result' error type must be 'ProcessError'");
    try expectBuildError(arena, &tmp,
        \\fn helper() Result(struct {}, ProcessError) {
        \\    std.io.println("missing")
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "missing return in function 'helper'");
}

test "e2e: declarations and for bindings require explicit types" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x = 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "variable declaration 'x' requires an explicit type annotation");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var y = 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "variable declaration 'y' requires an explicit type annotation");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const xs: [2]i32 = .{ 1, 2 }
        \\    for xs as item: _ {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "for item binding 'item' requires an explicit type");
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const xs: [2]i32 = .{ 1, 2 }
        \\    for xs as item: i32, idx: _ {
        \\        std.io.println(idx)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "for index binding 'idx' requires an explicit type");
}

const spec_required_fields = [_][]const u8{
    "- **级别**：",
    "- **语法**：",
    "- **静态语义**：",
    "- **动态语义**：",
    "- **ABI/降级**：",
    "- **诊断**：",
    "- **验收**：",
    "- **实现**：",
    "- **状态**：",
};

const spec_required_ids = [_][]const u8{
    "R-LEX-001",
    "R-SYN-001",
    "R-TYPE-001",
    "R-DECL-001",
    "R-CTRL-001",
    "R-FN-001",
    "R-ERR-001",
    "R-OPT-001",
    "R-IFACE-001",
    "R-GEN-001",
    "R-CT-001",
    "R-MEM-001",
    "R-CAST-001",
    "R-THREAD-001",
    "R-TASK-001",
    "R-MOD-001",
    "R-PKG-001",
    "R-BUILD-001",
    "R-CLI-001",
    "R-FMT-001",
    "R-ABI-001",
    "R-LOWER-001",
    "R-STD-001",
    "R-DIAG-001",
};

const SpecRuleError = error{
    MissingSpecField,
    InvalidRuleId,
    DuplicateRuleId,
    InvalidLevel,
    InvalidStatus,
    MissingRequiredRule,
};

const SpecRuleCheck = struct {
    found: [spec_required_fields.len]bool = @splat(false),
    level: []const u8 = "",
    status: []const u8 = "",

    fn reset(self: *SpecRuleCheck) void {
        self.found = @splat(false);
        self.level = "";
        self.status = "";
    }

    fn observe(self: *SpecRuleCheck, line: []const u8) void {
        for (spec_required_fields, 0..) |marker, i| {
            if (std.mem.startsWith(u8, line, marker)) {
                self.found[i] = true;
                if (i == 0) self.level = std.mem.trim(u8, line[marker.len..], " \t\r");
                if (i == 8) self.status = std.mem.trim(u8, line[marker.len..], " \t\r");
            }
        }
    }

    fn finish(self: *const SpecRuleCheck) SpecRuleError!void {
        for (self.found) |ok| {
            if (!ok) return error.MissingSpecField;
        }
        const levels = [_][]const u8{ "必须", "禁止", "未定义", "诊断" };
        var level_ok = false;
        for (levels) |level| {
            if (std.mem.eql(u8, self.level, level)) level_ok = true;
        }
        if (!level_ok) return error.InvalidLevel;
        const statuses = [_][]const u8{ "冻结", "实现中", "非目标" };
        var status_ok = false;
        for (statuses) |status| {
            if (std.mem.eql(u8, self.status, status)) status_ok = true;
        }
        if (!status_ok) return error.InvalidStatus;
    }
};

fn validateSpecText(allocator: std.mem.Allocator, text: []const u8) !usize {
    var ids: std.ArrayList([]const u8) = .empty;
    defer ids.deinit(allocator);

    var active = false;
    var current: SpecRuleCheck = .{};
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (std.mem.startsWith(u8, line, "### R-")) {
            if (active) {
                try current.finish();
                count += 1;
            }
            const rest = line[4..];
            const end = std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len;
            const id = rest[0..end];
            if (id.len < 7) return error.InvalidRuleId;
            for (id) |c| {
                const valid = (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '-';
                if (!valid) return error.InvalidRuleId;
            }
            for (ids.items) |seen| {
                if (std.mem.eql(u8, seen, id)) return error.DuplicateRuleId;
            }
            try ids.append(allocator, id);
            current.reset();
            active = true;
        } else if (std.mem.startsWith(u8, line, "## ") or std.mem.startsWith(u8, line, "### ")) {
            if (active) {
                try current.finish();
                count += 1;
                active = false;
            }
        } else if (active) {
            current.observe(line);
        }
    }
    if (active) {
        try current.finish();
        count += 1;
    }
    for (spec_required_ids) |required| {
        var present = false;
        for (ids.items) |seen| {
            if (std.mem.eql(u8, seen, required)) present = true;
        }
        if (!present) return error.MissingRequiredRule;
    }
    return count;
}

test "e2e: explicit panic prints stderr and aborts" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn inner() struct {} {
            \\    panic("boom")
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.io.println("before")
            \\    defer std.io.println("defer")
            \\    inner()
            \\    std.io.println("after")
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: boom");
        try std.testing.expectEqualStrings("before\n", try normalizeNewlines(arena, res.stdout));
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn fail(msg: []const u8) struct {} {
            \\    panic(msg)
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    fail("dynamic message")
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: dynamic message");
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: runtime panic on overflow division and bounds" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: u8 = 255
            \\    const b: u8 = 1
            \\    std.io.println(a + b)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: integer overflow",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i8 = -128
            \\    const b: i8 = 1
            \\    std.io.println(a - b)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: integer overflow",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 2147483647
            \\    const b: i32 = 2
            \\    std.io.println(a * b)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: integer overflow",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i8 = -128
            \\    const b: i8 = -1
            \\    std.io.println(a / b)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: integer overflow",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 10
            \\    const b: i32 = 0
            \\    std.io.println(a / b)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: division by zero",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 10
            \\    const b: i32 = 0
            \\    std.io.println(a % b)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: division by zero",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    var x: i32 = 2147483647
            \\    x += 1
            \\    std.io.println(x)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: integer overflow",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: [2]i32 = .{ 1, 2 }
            \\    const i: usize = 2
            \\    std.io.println(a[i])
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: index out of bounds",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const a: i32 = 1
            \\    const n: i32 = 32
            \\    std.io.println(a << n)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "panic: shift amount out of range",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, case.src);
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, case.needle);
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: reject invalid panic calls" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    panic()
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'panic' expects 1 argument, found 0",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    panic("a", "b")
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'panic' expects 1 argument, found 2",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    panic(42)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'panic' expects a string argument, found 'i64'",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    panic(true)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'panic' expects a string argument, found 'bool'",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp, case.src);
        const res = try runKlang(arena, tmp.dir, &.{"build"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try expectContains(res.stderr, case.needle);
    }
}

test "spec rule format is machine checkable" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const spec = try Io.Dir.cwd().readFileAlloc(io, "docs/spec-v1.1.md", arena, .limited(1 << 20));
    const rule_count = try validateSpecText(arena, spec);
    try std.testing.expect(rule_count >= 60);
    try std.testing.expect(std.mem.startsWith(u8, spec, "# klang 语言规范 v0.1"));
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-CTRL-002 `for` 与内建迭代源") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "仅支持内建迭代源") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "std.iter.Iterator(T)") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "std.iter.toSlice(allocator, it)") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "std.iter.iterator") == null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-CTRL-002 `for` 与迭代器协议") == null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "支持位运算 `& | ^ ~`、移位 `<< >>`") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "bit_or      = bit_xor { \"|\" bit_xor }") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "shift       = additive { ( \"<<\" | \">>\" ) additive }") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "&= |= ^= <<= >>=") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "v0.1 不提供位运算与移位运算符") == null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "bitwise operators are not supported") == null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-CTRL-004 `if` 只能作语句") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "if is a statement and cannot be used as an expression") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-CTRL-005 `unreachable` 不可达断言") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "panic: reached unreachable") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-STD-008 `std.assert(cond, msg)` 运行时断言") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-STD-009 `std.testing` 测试断言与收集器") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "TestError = error{ExpectFailed, UnexpectedError}") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-TEST-001 `test` 块与测试运行器") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "| \"enum\" | \"union\" | \"unreachable\" ;") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-TYPE-009 `enum` 枚举") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-TYPE-010 `union` 无标签联合") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-TYPE-011 `union(enum)` 带标签联合") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "union(enum(u8))") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "EnumName.fromInt(x)") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "### R-ERR-004 `panic` 与三层错误模型") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "panic: invalid union field access") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "panic: integer overflow") != null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "parse generic function where constraint and if expression") == null);
    try std.testing.expect(std.mem.indexOf(u8, spec, "`if`/`while`/`switch` 表达式按控制流合并生成值") == null);

    try std.testing.expectError(
        error.MissingSpecField,
        validateSpecText(arena, "### R-BAD-001 incomplete\n- **级别**：必须\n"),
    );

    const complete_rule =
        "### R-BAD-001 complete\n" ++
        "- **级别**：必须\n" ++
        "- **语法**：无\n" ++
        "- **静态语义**：无\n" ++
        "- **动态语义**：无\n" ++
        "- **ABI/降级**：无\n" ++
        "- **诊断**：无\n" ++
        "- **验收**：无\n" ++
        "- **实现**：无\n" ++
        "- **状态**：冻结\n";
    try std.testing.expectError(
        error.InvalidLevel,
        validateSpecText(arena, "### R-BAD-001 bad\n- **级别**：错误\n- **语法**：无\n- **静态语义**：无\n- **动态语义**：无\n- **ABI/降级**：无\n- **诊断**：无\n- **验收**：无\n- **实现**：无\n- **状态**：冻结\n"),
    );
    try std.testing.expectError(
        error.DuplicateRuleId,
        validateSpecText(arena, complete_rule ++ complete_rule),
    );
}

test "tutorial document covers runoob-style klang chapters" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const tutorial = try Io.Dir.cwd().readFileAlloc(io, "docs/klang-tutorial.md", arena, .limited(1 << 20));
    try std.testing.expect(std.mem.startsWith(u8, tutorial, "# klang 教程"));
    try std.testing.expect(tutorial.len > 20000);
    try std.testing.expect(std.mem.indexOf(u8, tutorial, "### panic 与不可恢复错误") != null);
    try std.testing.expect(std.mem.indexOf(u8, tutorial, "panic: integer overflow") != null);
    try std.testing.expect(std.mem.indexOf(u8, tutorial, "<!-- APPEND -->") == null);

    const headings = [_][]const u8{
        "## 1. klang 简介",
        "## 2. 安装与第一个程序",
        "## 3. klang 基础语法",
        "## 4. klang 变量与常量",
        "## 5. klang 数据类型",
        "## 6. klang 运算符",
        "## 7. klang 条件语句",
        "## 8. klang 循环",
        "## 9. klang 函数",
        "## 10. klang 结构体",
        "## 11. klang 数组、切片与字符串",
        "## 12. klang 指针",
        "## 13. klang 错误处理",
        "## 14. 泛型和接口",
        "## 15. klang comptime 编译期计算",
        "## 16. klang 内存与分配器",
        "## 17. klang 类型转换",
        "## 18. klang 标准库常用模块",
        "## 19. klang 并发",
        "## 20. klang 模块与 import",
        "## 21. klang 构建与工具链",
        "## 22. 新手常见错误清单",
        "## 23. klang 与 Go 的对比",
        "## 24. 练习与下一步",
        "## 25. 附录：规范与实现状态",
    };
    for (headings) |heading| {
        try std.testing.expect(std.mem.indexOf(u8, tutorial, heading) != null);
    }

    const nav_links = [_][]const u8{
        "[klang 简介](#1-klang-简介)",
        "[安装与第一个程序](#2-安装与第一个程序)",
        "[klang 基础语法](#3-klang-基础语法)",
        "[klang 变量与常量](#4-klang-变量与常量)",
        "[klang 数据类型](#5-klang-数据类型)",
        "[klang 运算符](#6-klang-运算符)",
        "[klang 条件语句](#7-klang-条件语句)",
        "[klang 循环](#8-klang-循环)",
        "[klang 函数](#9-klang-函数)",
        "[klang 结构体](#10-klang-结构体)",
        "[klang 数组、切片与字符串](#11-klang-数组切片与字符串)",
        "[klang 指针](#12-klang-指针)",
        "[klang 错误处理](#13-klang-错误处理)",
        "[泛型和接口](#14-泛型和接口)",
        "[klang comptime 编译期计算](#15-klang-comptime-编译期计算)",
        "[klang 内存与分配器](#16-klang-内存与分配器)",
        "[klang 类型转换](#17-klang-类型转换)",
        "[klang 标准库常用模块](#18-klang-标准库常用模块)",
        "[klang 并发](#19-klang-并发)",
        "[klang 模块与 import](#20-klang-模块与-import)",
        "[klang 构建与工具链](#21-klang-构建与工具链)",
        "[新手常见错误清单](#22-新手常见错误清单)",
        "[klang 与 Go 的对比](#23-klang-与-go-的对比)",
        "[练习与下一步](#24-练习与下一步)",
        "[附录：规范与实现状态](#25-附录规范与实现状态)",
    };
    for (nav_links) |link| {
        try std.testing.expect(std.mem.indexOf(u8, tutorial, link) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, tutorial, "<a id=") == null);
    try std.testing.expect(std.mem.indexOf(u8, tutorial, "klang-beginner-guide.md") == null);
    try std.testing.expect(std.mem.indexOf(u8, tutorial, "=> |") == null);

    const struct_sections = [_][]const u8{
        "### 定义结构体",
        "### 访问结构体成员",
        "### 结构体作为函数参数",
        "### 结构体指针",
        "### 结构体方法",
        "### 结构体是值语义",
        "### 嵌套结构体",
        "### 结构体数组",
        "### 泛型结构体",
    };
    for (struct_sections) |section| {
        try std.testing.expect(std.mem.indexOf(u8, tutorial, section) != null);
    }

    const snippets = [_][]const u8{
        "fn main() Result(struct {}, ProcessError)",
        "return .{ .ok = .{} }",
        "输出结果为：",
        "const Book = struct {",
        "const book1: Book = Book{",
        "const ptr: *Book = &book1",
        "fn rename(book: *Book, title: []const u8) struct {}",
        "fn (self: *Counter) inc() struct {}",
        "struct(comptime T: type)",
        "for xs as x: i32",
        "Interface.from(T, value)",
        "T.from(x)",
        ".ok as v => v",
        "as _",
        "std.iter.filter",
        "std.coroutine.start",
        "std.testing.expectEq",
        "panic: reached unreachable",
        "（实现中）",
    };
    for (snippets) |snippet| {
        try std.testing.expect(std.mem.indexOf(u8, tutorial, snippet) != null);
    }
}

test "e2e: lex keywords and identifiers" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectRunOutput(arena, &tmp,
            \\fn main() Result(struct {}, ProcessError) {
            \\    const unify: i32 = 1
            \\    const enumerate: i32 = 2
            \\    const enum1: i32 = 3
            \\    const union2: i32 = 4
            \\    std.io.println(unify + enumerate + enum1 + union2)
            \\    return .{ .ok = .{} }
            \\}
            \\
        , "10\n");
    }
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp,
            \\fn main() Result(struct {}, ProcessError) {
            \\    const enum: i32 = 1
            \\    std.io.println(enum)
            \\    return .{ .ok = .{} }
            \\}
            \\
        , "expected variable name");
    }
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp,
            \\fn main() Result(struct {}, ProcessError) {
            \\    const union: i32 = 1
            \\    std.io.println(union)
            \\    return .{ .ok = .{} }
            \\}
            \\
        , "expected variable name");
    }
}

test "e2e: lex rejects invalid character" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try expectBuildError(arena, &tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1 # 2
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unexpected character");
}

test "e2e: run enum declaration switch and conversions" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Color = enum { red, green, blue }
        \\const Small = enum(u8) { a = 1, b = 5, c = 9 }
        \\fn (self: Color) code() u32 {
        \\    return self.toInt()
        \\}
        \\fn Color.first() Color {
        \\    return .red
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const c: Color = Color.green
        \\    const d: Color = .blue
        \\    std.io.println(c)
        \\    std.io.println(d)
        \\    std.io.println(c == .green)
        \\    std.io.println(c != d)
        \\    std.io.println(c.toInt())
        \\    std.io.println(Color.toInt(d))
        \\    std.io.println(c.code())
        \\    std.io.println(Color.first())
        \\    std.io.println(Small.toInt(Small.c))
        \\    switch (Color.fromInt(2)) {
        \\        .ok as got => std.io.println(got),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (Small.fromInt(5)) {
        \\        .ok as got => std.io.println(got),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (Small.fromInt(6)) {
        \\        .ok as got => std.io.println(got),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    switch (c) {
        \\        Color.red => std.io.println("R"),
        \\        Color.green => std.io.println("G"),
        \\        Color.blue => std.io.println("B"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "Color.green\nColor.blue\ntrue\ntrue\n1\n2\n1\nColor.red\n9\nColor.blue\nSmall.b\nOverflow\nG\n",
        try normalizeNewlines(arena, res.stdout),
    );
}

test "e2e: reject duplicate or out of range enum values" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\const E = enum { }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "enum must have at least one field",
        },
        .{
            .src =
            \\const E = enum(str) { a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "enum backing type must be an integer type",
        },
        .{
            .src =
            \\const E = enum { a, a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "duplicate enum field 'a'",
        },
        .{
            .src =
            \\const E = enum { a = 1, b = 1 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "duplicate enum value 1 for field 'b'",
        },
        .{
            .src =
            \\const E = enum(u8) { a = 256 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "enum value 256 is out of range for type 'u8'",
        },
        .{
            .src =
            \\const E = enum { a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: E = E.b
            \\    std.io.println(x)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "enum 'E' has no field 'b'",
        },
        .{
            .src =
            \\const E = enum { a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: i32 = .a
            \\    std.io.println(x)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "expected enum or error set type for '.a' literal",
        },
        .{
            .src =
            \\const E = enum { a }
            \\const F = enum { a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: E = .a
            \\    const y: F = .a
            \\    std.io.println(x == y)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot compare enum 'E' with 'F'",
        },
        .{
            .src =
            \\const E = enum { a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: E = .a
            \\    std.io.println(x == 0)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot compare enum 'E' with 'i64'",
        },
        .{
            .src =
            \\const E = enum { a, b }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: E = .a
            \\    switch (x) {
            \\        .a => std.io.println("a"),
            \\    }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "non-exhaustive switch: missing '.b'",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, case.src, case.needle);
    }
}

test "e2e: run untagged union literal field access and layout" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const U = union {
        \\    i: i32,
        \\    f: f64,
        \\    bytes: [3]u8,
        \\}
        \\const Mixed = union {
        \\    bytes: [3]u8,
        \\    half: i16,
        \\}
        \\fn (self: U) asInt() i32 {
        \\    return self.i
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var u: U = U{ .i = 42 }
        \\    std.io.println(u.i)
        \\    std.io.println(u.asInt())
        \\    u.i += 1
        \\    std.io.println(u.i)
        \\    u.f = 1.5
        \\    std.io.println(u.f)
        \\    const v: U = .{ .i = 7 }
        \\    std.io.println(v.i)
        \\    var m: Mixed = Mixed{ .half = 258 }
        \\    std.io.println(m.half)
        \\    m.bytes = .{ 1, 2, 3 }
        \\    std.io.println(m.bytes[2])
        \\    u.i = 44
        \\    const copy: U = u
        \\    std.io.println(copy.i)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "42\n42\n43\n1.500000\n7\n258\n3\n44\n",
        try normalizeNewlines(arena, res.stdout),
    );

    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "%union.U = type { i64 }");
    try expectContains(ir, "%union.Mixed = type { { i16, [2 x i8] } }");
}

test "e2e: reject invalid union literal and switch on untagged union" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\const U = union { }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union must have at least one field",
        },
        .{
            .src =
            \\const U = union { a: i32, a: i64 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "duplicate union field 'a'",
        },
        .{
            .src =
            \\const U = union { empty: struct {} }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union field 'empty' cannot be struct {}",
        },
        .{
            .src =
            \\const U = union { bad: U }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "recursive union 'U' must be indirected through pointer or slice",
        },
        .{
            .src =
            \\const U = union { a: i32, b: i64 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const u: U = U{}
            \\    std.io.println(u.a)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union literal must initialize exactly one field",
        },
        .{
            .src =
            \\const U = union { a: i32, b: i64 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const u: U = U{ .a = 1, .b = 2 }
            \\    std.io.println(u.a)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union literal must initialize exactly one field",
        },
        .{
            .src =
            \\const U = union { a: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const u: U = U{ .c = 1 }
            \\    std.io.println(u.a)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union literal has no field 'c'",
        },
        .{
            .src =
            \\const U = union { a: i32, b: i64 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const u: U = U{ .a = 1 }
            \\    switch (u) {
            \\        else => std.io.println("x"),
            \\    }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot switch on untagged union",
        },
        .{
            .src =
            \\const U = union { a: i32, b: i64 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const u: U = U{ .a = 1 }
            \\    const v: U = U{ .b = 2 }
            \\    std.io.println(u == v)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot compare untagged unions",
        },
        .{
            .src =
            \\const U = union { a: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const u: U = .{}
            \\    std.io.println(u.a)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union literal must initialize exactly one field",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, case.src, case.needle);
    }
}

test "e2e: run tagged union construction switch field access and layout" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const Shape = union(enum) {
        \\    none,
        \\    circle: f64,
        \\    count: i32,
        \\}
        \\const Code = union(enum(u8)) {
        \\    empty,
        \\    full: i32,
        \\}
        \\fn (self: Shape) describe() i32 {
        \\    switch (self) {
        \\        .none => return 0,
        \\        .circle as r => return 1,
        \\        .count as n => return n,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Shape = Shape{ .none }
        \\    const b: Shape = Shape{ .circle = 2.5 }
        \\    const c: Shape = .{ .count = 9 }
        \\    std.io.println(a.describe())
        \\    std.io.println(b.describe())
        \\    std.io.println(c.describe())
        \\    switch (b) {
        \\        .none => std.io.println("none"),
        \\        .circle as r => std.io.println(r),
        \\        .count as n => std.io.println(n),
        \\    }
        \\    switch (c) {
        \\        .none => std.io.println("none"),
        \\        .circle as _ => std.io.println("circle"),
        \\        .count as n => std.io.println(n),
        \\    }
        \\    std.io.println(b.circle)
        \\    var d: Shape = Shape{ .count = 1 }
        \\    d.circle = 3.5
        \\    std.io.println(d.circle)
        \\    std.io.println(d.describe())
        \\    const unit: struct {} = a.none
        \\    const copy: Shape = d
        \\    std.io.println(copy.circle)
        \\    const short: Shape = .none
        \\    std.io.println(short.describe())
        \\    const cs: Code = Code{ .empty }
        \\    switch (cs) {
        \\        .empty => std.io.println("empty"),
        \\        .full as v => std.io.println(v),
        \\    }
        \\    const cf: Code = Code{ .full = 7 }
        \\    switch (cf) {
        \\        .empty => std.io.println("empty"),
        \\        .full as v => std.io.println(v),
        \\    }
        \\    switch (b) {
        \\        Shape.none => std.io.println("x"),
        \\        Shape.circle as r => std.io.println(r),
        \\        Shape.count as n => std.io.println(n),
        \\    }
        \\    return .{ .ok = unit }
        \\}
        \\
    ;
    try writeProject(&tmp, src);
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "0\n1\n9\n2.500000\n9\n2.500000\n3.500000\n1\n3.500000\n0\nempty\n7\n2.500000\n",
        try normalizeNewlines(arena, res.stdout),
    );

    const ir = try tmp.dir.readFileAlloc(io, ".klang/out/myapp.ll", arena, .limited(1 << 20));
    try expectContains(ir, "%union.Shape = type { i32, i64 }");
    try expectContains(ir, "%union.Code = type { i8, i32 }");
}

test "e2e: reject invalid tagged union literals captures and field access" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\const U = union(enum) { }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union(enum) must have at least one variant",
        },
        .{
            .src =
            \\const U = union(enum) { a, a: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "duplicate union variant 'a'",
        },
        .{
            .src =
            \\const U = union(enum) { a: struct {} }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union payload cannot be struct {}",
        },
        .{
            .src =
            \\const U = union(enum) { a = 1 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "tagged union variant cannot have an explicit tag value",
        },
        .{
            .src =
            \\const U = union(enum(str)) { a }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "union(enum) backing type must be an integer type",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{}
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "tagged union literal must initialize exactly one variant",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .a, .b = 1 }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "tagged union literal must initialize exactly one variant",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .c }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "tagged union literal has no variant 'c'",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .b }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "payload variant 'b' requires a value",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = .b
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "payload variant 'b' requires a value",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .a = 1 }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "unit variant 'a' does not accept a payload value",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .a }
            \\    switch (x) {
            \\        .a as v => std.io.println(v),
            \\        .b as v => std.io.println(v),
            \\    }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot capture payload of unit variant",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .a }
            \\    switch (x) {
            \\        .a => std.io.println("a"),
            \\    }
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "non-exhaustive switch: missing '.b'",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: U = U{ .a }
            \\    const y: U = U{ .b = 1 }
            \\    std.io.println(x == y)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot compare tagged unions",
        },
        .{
            .src =
            \\const U = union(enum) { next: U }
            \\fn main() Result(struct {}, ProcessError) {
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "recursive union 'U' must be indirected through pointer or slice",
        },
        .{
            .src =
            \\const U = union(enum) { a, b: i32 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    var x: U = U{ .a }
            \\    x.a = .{}
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "cannot assign to unit variant 'a'",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, case.src, case.needle);
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\const Shape = union(enum) { none, circle: f64 }
            \\fn main() Result(struct {}, ProcessError) {
            \\    const s: Shape = Shape{ .none }
            \\    std.io.println(s.circle)
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: invalid union field access");
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: unified runtime task spawn join and isDone" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn compute(x: i32) Result(i32, WorkerError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn fail(x: i32) Result(i32, WorkerError) {
        \\    return .{ .err = .Failed }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(Task(i32), TaskError) = std.task.spawn(compute, .{ 21 })
        \\    const h : Task(i32) = switch (t) {
        \\        .ok as hv => hv,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(i32, TaskError) = h.join()
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("join failed"),
        \\    }
        \\    std.io.println(h.isDone())
        \\    const t2 : Result(Task(i32), TaskError) = std.task.spawn(fail, .{ 1 })
        \\    const h2 : Task(i32) = switch (t2) {
        \\        .ok as hv2 => hv2,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r2 : Result(i32, TaskError) = h2.join()
        \\    switch (r2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("worker failed"),
        \\    }
        \\    std.io.println(h2.isDone())
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 20 })
        \\    const rr : Result(i32, AsyncError) = std.async.run(fut)
        \\    switch (rr) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("async failed"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\42
        \\true
        \\worker failed
        \\true
        \\40
        \\
    );
}

test "e2e: reject invalid task worker signature" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\fn worker(a: i32) i32 {
            \\    return a
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const t: Result(Task(i32), TaskError) = std.task.spawn(worker, .{ 1 })
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.task.spawn worker must return Result(T, E)",
        },
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn worker(a: i32) Result(i32, WorkerError) {
            \\    return .{ .ok = a }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const t: Result(Task(i32), TaskError) = std.task.spawn(worker, .{ "x" })
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.task.spawn arguments must match worker parameters",
        },
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn worker(a: i32) Result(i32, WorkerError) {
            \\    return .{ .ok = a }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const t: Result(Task(i32), TaskError) = std.task.spawn(worker, .{ 1, 2 })
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.task.spawn arguments must match worker parameters",
        },
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn worker(a: i32) Result(i32, WorkerError) {
            \\    return .{ .ok = a }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const t: Result(Task(i32), TaskError) = std.task.spawn(worker, .{ 1 })
            \\    const h: Task(i32) = switch (t) {
            \\        .ok as h => h,
            \\        .err as e => return .{ .ok = .{} },
            \\    }
            \\    const r: Result(i64, TaskError) = h.join()
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "Task.join result type mismatch",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, case.src, case.needle);
    }
}

test "e2e: std.async start map andThen join race run" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const src =
        \\const WorkerError = error{Failed}
        \\fn compute(x: i32) Result(i32, WorkerError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn failer(x: i32) Result(i32, WorkerError) {
        \\    return .{ .err = .Failed }
        \\}
        \\fn addOne(v: i32) i32 {
        \\    return v + 1
        \\}
        \\fn step(v: i32) std.async.Future(i32) {
        \\    return std.async.start(compute, .{ v + 1 })
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const direct : std.async.Future(i32) = std.async.start(compute, .{ 10 })
        \\    const rd : Result(i32, AsyncError) = std.async.run(direct)
        \\    switch (rd) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("direct failed"),
        \\    }
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 21 })
        \\    const mapped : std.async.Future(i32) = std.async.map(fut, addOne)
        \\    const rm : Result(i32, AsyncError) = std.async.run(mapped)
        \\    switch (rm) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("map failed"),
        \\    }
        \\    const chained : std.async.Future(i32) = std.async.andThen(fut, step)
        \\    const rc : Result(i32, AsyncError) = std.async.run(chained)
        \\    switch (rc) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("andThen failed"),
        \\    }
        \\    const a : std.async.Future(i32) = std.async.start(compute, .{ 3 })
        \\    const b : std.async.Future(i32) = std.async.start(compute, .{ 4 })
        \\    const j : std.async.Future((i32, i32)) = std.async.join(a, b)
        \\    const rj : Result((i32, i32), AsyncError) = std.async.run(j)
        \\    switch (rj) {
        \\        .ok as pair => {
        \\            std.io.println(pair.0)
        \\            std.io.println(pair.1)
        \\        },
        \\        .err as e => std.io.println("join failed"),
        \\    }
        \\    const bad : std.async.Future(i32) = std.async.start(failer, .{ 0 })
        \\    const good : std.async.Future(i32) = std.async.start(compute, .{ 9 })
        \\    const raced : std.async.Future(i32) = std.async.race(bad, good)
        \\    const rr : Result(i32, AsyncError) = std.async.run(raced)
        \\    switch (rr) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("race failed"),
        \\    }
        \\    const fm : std.async.Future(i32) = std.async.map(bad, addOne)
        \\    const rfm : Result(i32, AsyncError) = std.async.run(fm)
        \\    switch (rfm) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => std.io.println("failed"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\20
        \\43
        \\86
        \\6
        \\8
        \\18
        \\failed
        \\
    );
}

test "e2e: reject invalid async combinator signatures" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn empty() Result(struct {}, WorkerError) {
            \\    return .{ .ok = .{} }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const f: std.async.Future(struct {}) = std.async.start(empty, .{})
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.async.Future payload cannot be struct {}",
        },
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn compute() Result(i32, WorkerError) {
            \\    return .{ .ok = 1 }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const f: std.async.Future(i32) = std.async.start(compute, .{})
            \\    const m: std.async.Future(i32) = std.async.map(f, fn(v: i32) struct {} { return })
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.async.map function must not return struct {}",
        },
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn compute() Result(i32, WorkerError) {
            \\    return .{ .ok = 1 }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const f: std.async.Future(i32) = std.async.start(compute, .{})
            \\    const c: std.async.Future(i32) = std.async.andThen(f, fn(v: i32) i32 { return v })
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.async.andThen function must return Future(U)",
        },
        .{
            .src =
            \\const WorkerError = error{Failed}
            \\fn a() Result(i32, WorkerError) {
            \\    return .{ .ok = 1 }
            \\}
            \\fn b() Result(i64, WorkerError) {
            \\    return .{ .ok = 2 }
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    const f1: std.async.Future(i32) = std.async.start(a, .{})
            \\    const f2: std.async.Future(i64) = std.async.start(b, .{})
            \\    const r: std.async.Future(i32) = std.async.race(f1, f2)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.async.race futures must have the same element type",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, case.src, case.needle);
    }
}

test "e2e: unreachable panics at runtime" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn pick(n: i32) i32 {
            \\    if (n == 0) {
            \\        return 1
            \\    }
            \\    unreachable
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.io.println(pick(0))
            \\    std.io.println("before")
            \\    unreachable
            \\    std.io.println("after")
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: reached unreachable");
        try std.testing.expectEqualStrings("1\nbefore\n", try normalizeNewlines(arena, res.stdout));
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn main() Result(struct {}, ProcessError) {
            \\    const n: i32 = 9
            \\    const v: i32 = switch (n) {
            \\        0 => 10,
            \\        else => unreachable,
            \\    }
            \\    std.io.println(v)
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: reached unreachable");
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: std.assert panics on false condition" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.assert(true, "should not fire")
            \\    const s: []const u8 = "runtime message"
            \\    std.assert(s.len == 15, s)
            \\    std.io.println("ok")
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("", res.stderr);
        try std.testing.expectEqualStrings("ok\n", try normalizeNewlines(arena, res.stdout));
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn check(msg: []const u8) struct {} {
            \\    std.assert(false, msg)
            \\}
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.io.println("before")
            \\    check("dynamic assert message")
            \\    std.io.println("after")
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: dynamic assert message");
        try std.testing.expectEqualStrings("before\n", try normalizeNewlines(arena, res.stdout));
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeProject(&tmp,
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.assert(false, "static assert message")
            \\    return .{ .ok = .{} }
            \\}
            \\
        );
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectRuntimePanic(res, arena, "panic: static assert message");
        try std.testing.expectEqualStrings("", try normalizeNewlines(arena, res.stdout));
    }
}

test "e2e: std.testing.expectEq reports mismatch without panic" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp,
        \\const Color = enum { red, green }
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r1: Result(struct {}, TestError) = std.testing.expectEq(7, 7)
        \\    switch (r1) {
        \\        .ok => std.io.println("int-eq"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const r2: Result(struct {}, TestError) = std.testing.expectEq(1, 2)
        \\    switch (r2) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const s1: []const u8 = "kl"
        \\    const s2: []const u8 = "klang"
        \\    const r3: Result(struct {}, TestError) = std.testing.expectEq(s1, s2)
        \\    switch (r3) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const r4: Result(struct {}, TestError) = std.testing.expectEq(s1, "kl")
        \\    switch (r4) {
        \\        .ok => std.io.println("mixed-ok"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const r5: Result(struct {}, TestError) = std.testing.expectEq(true, false)
        \\    switch (r5) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const r6: Result(struct {}, TestError) = std.testing.expectEq(1.5, 1.5)
        \\    switch (r6) {
        \\        .ok => std.io.println("float-eq"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const r7: Result(struct {}, TestError) = std.testing.expectEq(1.5, 2.5)
        \\    switch (r7) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const c: Color = .red
        \\    const r8: Result(struct {}, TestError) = std.testing.expectEq(c, .green)
        \\    switch (r8) {
        \\        .ok => std.io.println("unexpected"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const r9: Result(struct {}, TestError) = std.testing.expectEq(c, .red)
        \\    switch (r9) {
        \\        .ok => std.io.println("enum-eq"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    const n: i32 = 42
        \\    const r10: Result(struct {}, TestError) = std.testing.expectEq(n, 42)
        \\    switch (r10) {
        \\        .ok => std.io.println("typed-int-eq"),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    std.io.println("done")
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "int-eq\nExpectFailed\nExpectFailed\nmixed-ok\nExpectFailed\nfloat-eq\nExpectFailed\nExpectFailed\nenum-eq\ntyped-int-eq\ndone\n",
        try normalizeNewlines(arena, res.stdout),
    );
}

test "e2e: reject invalid assert calls" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.assert(1, "x")
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'std.assert' condition must be bool, found 'i64'",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.assert(true, 1)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'std.assert' message must be a string, found 'i64'",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.assert(true)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'std.assert' expects 2 arguments, found 1",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const r: Result(struct {}, TestError) = std.testing.expectEq(1)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'std.testing.expectEq' expects 2 arguments, found 1",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const r: Result(struct {}, TestError) = std.testing.expectEq(1, "a")
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'std.testing.expectEq' arguments must have the same type, found 'i64' and '[]const u8'",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const n: i32 = 1
            \\    const p: *const i32 = &n
            \\    const r: Result(struct {}, TestError) = std.testing.expectEq(p, p)
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "'std.testing.expectEq' does not support type '*const i32'",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    std.testing.nope()
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "std.testing has no method 'nope' (supported: expectEq, expectNe, expectTrue, expectFalse, expectOk, expectErr, expectSome, expectNone, all, unwrapOk)",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const unreachable: i32 = 1
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "expected variable name",
        },
        .{
            .src =
            \\fn main() Result(struct {}, ProcessError) {
            \\    const x: i32 = unreachable
            \\    return .{ .ok = .{} }
            \\}
            \\
            ,
            .needle = "expected expression",
        },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try expectBuildError(arena, &tmp, case.src, case.needle);
    }
}

test "e2e: fmt formats unreachable and assert calls" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data =
        \\fn pick(n: i32) i32 {
        \\const v: i32 = switch (n) {
        \\0 => 10,
        \\else => unreachable,
        \\}
        \\if (n<0) { unreachable }
        \\return v
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\std.assert(true,"ok")
        \\const r: Result(struct {}, TestError) = std.testing.expectEq(1,2)
        \\return .{ .ok = .{} }
        \\}
        \\
        ,
    });
    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "main.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "fn pick(n: i32) i32 {\n" ++
            "    const v: i32 = switch (n) {\n" ++
            "        0 => 10,\n" ++
            "        else => unreachable,\n" ++
            "    }\n" ++
            "    if (n < 0) {\n" ++
            "        unreachable\n" ++
            "    }\n" ++
            "    return v\n" ++
            "}\n" ++
            "fn main() Result(struct {}, ProcessError) {\n" ++
            "    std.assert(true, \"ok\")\n" ++
            "    const r: Result(struct {}, TestError) = std.testing.expectEq(1, 2)\n" ++
            "    return .{\n" ++
            "        .ok = .{\n" ++
            "        }\n" ++
            "    }\n" ++
            "}\n",
        try normalizeNewlines(arena, res.stdout),
    );
}

test "e2e: test blocks collect failures with t" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp,
        \\fn fail_result() Result(i32, TestError) {
        \\    return .{ .err = .ExpectFailed }
        \\}
        \\
        \\fn none_val() Optional(i32) {
        \\    return .{ .none = .{} }
        \\}
        \\
        \\test "collect" (t: *std.testing.T) {
        \\    t.expectEq(1, 2)
        \\    t.expectTrue(false)
        \\    t.expectOk(fail_result())
        \\    t.expectSome(none_val())
        \\    t.expectEq(5, 5)
        \\}
        \\
        \\test "collect ok" (t: *std.testing.T) {
        \\    t.expectEq(5, 5)
        \\    return
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings(
        "running 2 tests\n" ++
            "test \"collect\" ... FAILED\n" ++
            "  at main.klang:10:5\n" ++
            "    values are not equal\n" ++
            "  at main.klang:11:5\n" ++
            "    expected true, found false\n" ++
            "  at main.klang:12:5\n" ++
            "    expected ok, found err\n" ++
            "  at main.klang:13:5\n" ++
            "    expected some, found none\n" ++
            "test \"collect ok\" ... ok\n" ++
            "1 passed, 1 failed\n",
        try normalizeNewlines(arena, res.stdout),
    );
    try std.testing.expectEqualStrings("error: Failed\n", try normalizeNewlines(arena, res.stderr));
}

test "e2e: test builtins all and unwrapOk" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp,
        \\fn fail_result() Result(i32, TestError) {
        \\    return .{ .err = .ExpectFailed }
        \\}
        \\
        \\fn ok_result() Result(i32, TestError) {
        \\    return .{ .ok = 42 }
        \\}
        \\
        \\fn some_val() Optional(i32) {
        \\    return .{ .some = 7 }
        \\}
        \\
        \\fn none_val() Optional(i32) {
        \\    return .{ .none = .{} }
        \\}
        \\
        \\fn print_and_false() bool {
        \\    std.io.println("second evaluated")
        \\    return false
        \\}
        \\
        \\test "builtins" {
        \\    return std.testing.all(.{
        \\        std.testing.expectNe(1, 2),
        \\        std.testing.expectTrue(true),
        \\        std.testing.expectFalse(false),
        \\        std.testing.expectOk(ok_result()),
        \\        std.testing.expectErr(fail_result()),
        \\        std.testing.expectSome(some_val()),
        \\        std.testing.expectNone(none_val()),
        \\    })
        \\}
        \\
        \\test "unwrap ok" {
        \\    const r: Result(i32, TestError) = std.testing.unwrapOk(ok_result())
        \\    const v: i32 = switch (r) {
        \\        .ok as val => val,
        \\        .err as e => return .{ .err = e },
        \\    }
        \\    return std.testing.expectEq(v, 42)
        \\}
        \\
        \\test "unwrap err" {
        \\    const r: Result(i32, TestError) = std.testing.unwrapOk(fail_result())
        \\    const v: i32 = switch (r) {
        \\        .ok as val => val,
        \\        .err as e => return .{ .err = e },
        \\    }
        \\    return std.testing.expectEq(v, 0)
        \\}
        \\
        \\test "all stops" {
        \\    return std.testing.all(.{
        \\        std.testing.expectEq(1, 2),
        \\        std.testing.expectTrue(print_and_false()),
        \\    })
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    const out = try normalizeNewlines(arena, res.stdout);
    try expectContains(out, "test \"builtins\" ... ok");
    try expectContains(out, "test \"unwrap ok\" ... ok");
    try expectContains(out, "test \"unwrap err\" ... FAILED\n  error: UnexpectedError");
    try expectContains(out, "test \"all stops\" ... FAILED\n  error: ExpectFailed");
    try expectContains(out, "2 passed, 2 failed\n");
    try std.testing.expect(std.mem.indexOf(u8, out, "second evaluated") == null);
    try std.testing.expectEqualStrings("error: Failed\n", try normalizeNewlines(arena, res.stderr));
}

test "e2e: test structural equality" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp,
        \\const Point = struct {
        \\    pub x: i32,
        \\    pub y: i32,
        \\}
        \\const Nested = struct {
        \\    pub p: Point,
        \\    pub name: []const u8,
        \\    pub tags: [2]u8,
        \\}
        \\const Shape = union(enum) {
        \\    pub dot,
        \\    pub circle: i32,
        \\}
        \\const Color = enum { red, green }
        \\
        \\test "structural pass" {
        \\    const a: Nested = .{ .p = .{ .x = 1, .y = 2 }, .name = "klang", .tags = .{ 65, 66 } }
        \\    const b: Nested = .{ .p = .{ .x = 1, .y = 2 }, .name = "klang", .tags = .{ 65, 66 } }
        \\    const xs1: []const u8 = "abc"
        \\    const xs2: []const u8 = "abc"
        \\    const sh1: Shape = .{ .circle = 3 }
        \\    const sh2: Shape = .{ .circle = 3 }
        \\    const sh3: Shape = .{ .dot }
        \\    const c1: Color = .red
        \\    const r1: Result(i32, TestError) = .{ .ok = 5 }
        \\    const r2: Result(i32, TestError) = .{ .ok = 5 }
        \\    const o1: Optional(i32) = .{ .some = 9 }
        \\    const o2: Optional(i32) = .{ .some = 9 }
        \\    const o3: Optional(i32) = .{ .none = .{} }
        \\    const e1: TestError = .ExpectFailed
        \\    const e2: TestError = .UnexpectedError
        \\    return std.testing.all(.{
        \\        std.testing.expectEq(a, b),
        \\        std.testing.expectEq(xs1, xs2),
        \\        std.testing.expectEq(sh1, sh2),
        \\        std.testing.expectNe(sh1, sh3),
        \\        std.testing.expectEq(c1, c1),
        \\        std.testing.expectEq(r1, r2),
        \\        std.testing.expectEq(o1, o2),
        \\        std.testing.expectNe(o1, o3),
        \\        std.testing.expectEq(o3, o3),
        \\        std.testing.expectEq(e1, e1),
        \\        std.testing.expectNe(e1, e2),
        \\    })
        \\}
        \\
        \\test "structural fail" {
        \\    const a: Point = .{ .x = 1, .y = 2 }
        \\    const b: Point = .{ .x = 1, .y = 3 }
        \\    return std.testing.expectEq(a, b)
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings(
        "running 2 tests\n" ++
            "test \"structural pass\" ... ok\n" ++
            "test \"structural fail\" ... FAILED\n" ++
            "  error: ExpectFailed\n" ++
            "1 passed, 1 failed\n",
        try normalizeNewlines(arena, res.stdout),
    );
    try std.testing.expectEqualStrings("error: Failed\n", try normalizeNewlines(arena, res.stderr));
}

test "e2e: test cli flags" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data =
        \\test "parse valid" {
        \\    return std.testing.expectEq(1, 1)
        \\}
        \\test "parse invalid" {
        \\    return std.testing.expectTrue(true)
        \\}
        \\test "other" {
        \\    return .{}
        \\}
        \\
        ,
    });
    try tmp.dir.createDirPath(io, "test");
    try tmp.dir.writeFile(io, .{
        .sub_path = "test/extra.klang",
        .data =
        \\test "extra parse" {
        \\    return .{}
        \\}
        \\
        ,
    });

    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--list" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings(
            "test \"parse valid\"\ntest \"parse invalid\"\ntest \"other\"\ntest \"extra parse\"\n",
            try normalizeNewlines(arena, res.stdout),
        );
        try std.testing.expectEqualStrings("", res.stderr);
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--filter", "parse" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings(
            "running 3 tests\ntest \"parse valid\" ... ok\ntest \"parse invalid\" ... ok\ntest \"extra parse\" ... ok\n3 passed, 0 failed\n",
            try normalizeNewlines(arena, res.stdout),
        );
        try std.testing.expectEqualStrings("", res.stderr);
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--run", "parse invalid" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings(
            "running 1 tests\ntest \"parse invalid\" ... ok\n1 passed, 0 failed\n",
            try normalizeNewlines(arena, res.stdout),
        );
        try std.testing.expectEqualStrings("", res.stderr);
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--verbose", "--run", "other" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings(
            "running 1 tests\nstarting test \"other\"\ntest \"other\" ... ok\n1 passed, 0 failed\n",
            try normalizeNewlines(arena, res.stdout),
        );
        try std.testing.expectEqualStrings("", res.stderr);
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--run", "missing" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try std.testing.expectEqualStrings("", res.stdout);
        try std.testing.expectEqualStrings("error: test 'missing' not found\n", try normalizeNewlines(arena, res.stderr));
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--filter", "zzz" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("no tests found\n", try normalizeNewlines(arena, res.stdout));
        try std.testing.expectEqualStrings("", res.stderr);
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--filter" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 2);
        try std.testing.expectEqualStrings("", res.stdout);
        try std.testing.expectEqualStrings("error: --filter requires a value\n", try normalizeNewlines(arena, res.stderr));
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--filter", "a", "--run", "b" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 2);
        try std.testing.expectEqualStrings("", res.stdout);
        try std.testing.expectEqualStrings("error: --filter and --run cannot be used together\n", try normalizeNewlines(arena, res.stderr));
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{ "test", "--parallel" });
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 2);
        try std.testing.expectEqualStrings("", res.stdout);
        try std.testing.expectEqualStrings("error: unknown test flag '--parallel'\n", try normalizeNewlines(arena, res.stderr));
    }
}

test "e2e: test visibility rules" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "util.klang",
        .data =
        \\pub fn yes() i32 { return 1 }
        \\fn secret() i32 { return 2 }
        \\test "embedded" {
        \\    return std.testing.expectEq(secret(), 2)
        \\}
        \\
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "util_test.klang",
        .data =
        \\from self import util as util
        \\test "standalone" {
        \\    return std.testing.expectEq(util.yes(), 1)
        \\}
        \\
        ,
    });
    {
        const res = try runKlang(arena, tmp.dir, &.{"test"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings(
            "running 2 tests\ntest \"embedded\" ... ok\ntest \"standalone\" ... ok\n2 passed, 0 failed\n",
            try normalizeNewlines(arena, res.stdout),
        );
        try std.testing.expectEqualStrings("", res.stderr);
    }
    try tmp.dir.writeFile(io, .{
        .sub_path = "util_test.klang",
        .data =
        \\from self import util as util
        \\test "bad" {
        \\    return std.testing.expectEq(util.secret(), 2)
        \\}
        \\
        ,
    });
    {
        const res = try runKlang(arena, tmp.dir, &.{"test"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try std.testing.expectEqualStrings("", res.stdout);
        try expectContains(try normalizeNewlines(arena, res.stderr), "function 'secret' is private to its file");
    }
}

test "e2e: test build ignores test blocks" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("hi")
        \\    return .{ .ok = .{} }
        \\}
        \\test "broken" {
        \\    return no_such_fn()
        \\}
        \\
    );
    {
        const res = try runKlang(arena, tmp.dir, &.{"run"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 0);
        try std.testing.expectEqualStrings("hi\n", try normalizeNewlines(arena, res.stdout));
        try std.testing.expectEqualStrings("", res.stderr);
    }
    {
        const res = try runKlang(arena, tmp.dir, &.{"test"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try std.testing.expectEqualStrings("", res.stdout);
        try expectContains(try normalizeNewlines(arena, res.stderr), "undefined function 'no_such_fn'");
    }
}

test "e2e: test syntax and semantic diagnostics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parse_cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{ .src = "test add {}\n", .needle = "expected test name string literal after 'test'" },
        .{ .src = "test \"\" {}\n", .needle = "test name must not be empty" },
        .{ .src = "test \"a\" (x: i32) {}\n", .needle = "test block parameter must be 't: *std.testing.T'" },
        .{ .src = "test \"a\"\n", .needle = "expected '{' to start test block" },
        .{ .src = "const test: i32 = 1\n", .needle = "expected type name" },
    };
    for (parse_cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
        try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = case.src });
        const res = try runKlang(arena, tmp.dir, &.{"test"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try std.testing.expectEqualStrings("", res.stdout);
        try expectContains(try normalizeNewlines(arena, res.stderr), case.needle);
    }

    const sema_cases = [_]struct { src: []const u8, needle: []const u8 }{
        .{
            .src =
            \\test "bad" (t: *std.testing.T) {
            \\    return std.testing.expectEq(1, 2)
            \\}
            \\
            ,
            .needle = "test block with 't' parameter must return 'struct {}'",
        },
        .{
            .src =
            \\test "bad" (t: *std.testing.T) {
            \\    t.nope()
            \\}
            \\
            ,
            .needle = "std.testing.T has no method 'nope'",
        },
        .{
            .src =
            \\test "bad" {
            \\    return 1
            \\}
            \\
            ,
            .needle = "integer literal cannot be used as type 'Result(struct {}, TestError)'",
        },
        .{
            .src =
            \\test "bad" {
            \\    return std.testing.all(1)
            \\}
            \\
            ,
            .needle = "'std.testing.all' expects a tuple of assertion results",
        },
        .{
            .src =
            \\test "bad" {
            \\    return std.testing.all(.{ 1 })
            \\}
            \\
            ,
            .needle = "'std.testing.all' elements must be 'Result(struct {}, TestError)', found 'i64'",
        },
        .{
            .src =
            \\test "bad" {
            \\    return std.testing.expectTrue(1)
            \\}
            \\
            ,
            .needle = "'std.testing.expectTrue' expects a bool argument, found 'i64'",
        },
        .{
            .src =
            \\test "bad" {
            \\    return std.testing.expectOk(1)
            \\}
            \\
            ,
            .needle = "'std.testing.expectOk' expects a Result value, found 'i64'",
        },
        .{
            .src =
            \\test "bad" {
            \\    return std.testing.expectSome(1)
            \\}
            \\
            ,
            .needle = "'std.testing.expectSome' expects an Optional value, found 'i64'",
        },
        .{
            .src =
            \\test "bad" {
            \\    return std.testing.unwrapOk(1)
            \\}
            \\
            ,
            .needle = "'std.testing.unwrapOk' expects a Result value, found 'i64'",
        },
    };
    for (sema_cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
        try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = case.src });
        const res = try runKlang(arena, tmp.dir, &.{"test"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try std.testing.expectEqualStrings("", res.stdout);
        try expectContains(try normalizeNewlines(arena, res.stderr), case.needle);
    }

    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
        try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = "test \"dup\" {\n    return .{}\n}\n" });
        try tmp.dir.writeFile(io, .{ .sub_path = "a_test.klang", .data = "test \"dup\" {\n    return .{}\n}\n" });
        const res = try runKlang(arena, tmp.dir, &.{"test"});
        defer gpa.free(res.stdout);
        defer gpa.free(res.stderr);
        try expectExit(res, 1);
        try std.testing.expectEqualStrings("", res.stdout);
        try expectContains(try normalizeNewlines(arena, res.stderr), "duplicate test name 'dup'");
    }
}

test "e2e: test panic is not captured" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp,
        \\test "panic test" {
        \\    std.assert(false, "boom")
        \\    return .{}
        \\}
        \\test "after" {
        \\    return .{}
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectRuntimePanic(res, arena, "boom");
    try std.testing.expect(std.mem.indexOf(u8, res.stdout, "test \"after\" ... ok") == null);
    try std.testing.expect(std.mem.indexOf(u8, res.stdout, "passed, 0 failed") == null);
}

test "e2e: fmt formats test blocks" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "main.klang",
        .data =
        \\test   "add works"{
        \\return std.testing.expectEq(1,2)
        \\}
        \\test "collect"(t:*std.testing.T){
        \\t.expectEq(1,2)
        \\}
        \\
        ,
    });
    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "main.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings(
        "test \"add works\" {\n" ++
            "    return std.testing.expectEq(1, 2)\n" ++
            "}\n" ++
            "test \"collect\" (t: *std.testing.T) {\n" ++
            "    t.expectEq(1, 2)\n" ++
            "}\n",
        try normalizeNewlines(arena, res.stdout),
    );
}

test "e2e: from-import path and alias validation" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "as.klang", "pub fn value() i32 {\n    return 10\n}\n");
    try writeNested(tmp.dir, "import.klang", "pub fn value() i32 {\n    return 20\n}\n");
    try writeNested(tmp.dir, "net/http.klang", "pub fn answer() i32 {\n    return 42\n}\n");
    try writeNested(tmp.dir, "main.klang",
        \\from self import as as as_mod
        \\from self import import as imp_mod
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(as_mod.value() + imp_mod.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("30\n", try normalizeNewlines(arena, res.stdout));

    const bad_cases = [_]struct { src: []const u8, msg: []const u8 }{
        .{ .src = "from se lf import net/http as http\n", .msg = "expected 'import' in from-import declaration" },
        .{ .src = "from self import net /http as http\n", .msg = "expected 'as <alias>' in from-import declaration" },
        .{ .src = "from self import util as from\n", .msg = "import alias cannot be 'from'" },
        .{ .src = "from self import ./net/http as http\n", .msg = "invalid import file path" },
        .{ .src = "from self import ../net/http as http\n", .msg = "invalid import file path" },
        .{ .src = "from self import /net/http as http\n", .msg = "invalid import file path" },
        .{ .src = "from self import net/http/ as http\n", .msg = "invalid import file path" },
        .{ .src = "from self import net//http as http\n", .msg = "expected 'as <alias>' in from-import declaration" },
        .{ .src = "from self import net/http as http extra\n", .msg = "unexpected tokens after from-import declaration" },
    };
    for (bad_cases) |case| {
        try expectBuildError(arena, &tmp, case.src, case.msg);
    }
}

test "e2e: same-module files may share pub declaration names" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "a.klang", "pub fn value() i32 {\n    return 1\n}\n");
    try writeNested(tmp.dir, "b.klang", "pub fn value() i32 {\n    return 2\n}\n");
    try writeNested(tmp.dir, "main.klang",
        \\from self import a as a1
        \\from self import b as b1
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(a1.value() + b1.value())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("", res.stderr);
    try std.testing.expectEqualStrings("3\n", try normalizeNewlines(arena, res.stdout));

    try writeNested(tmp.dir, "a.klang",
        \\pub fn value() i32 {
        \\    return 1
        \\}
        \\pub fn value() i32 {
        \\    return 2
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "duplicate function 'value'");
}

test "e2e: pub extern fn participates in module pub declaration conflicts" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "ext.klang",
        \\pub extern fn ext_fn(x: i32) i32 {
        \\    return x
        \\}
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from self import main as ext_fn
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectProjectBuildError(arena, &tmp, "import alias 'ext_fn' conflicts with pub declaration in ext.klang");
}

test "e2e: module alias cannot access members directly" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod", "module github.com/user1/http\nversion v1.2.3\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang", "pub fn twice(x: i32) i32 {\n    return x * 2\n}\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v2.0.0/klang.mod", "module github.com/user1/http\nversion v2.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v2.0.0/client.klang", "pub fn twice(x: i32) i32 {\n    return x * 2\n}\n");
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/http v2.0.0 as http2
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http2.twice(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "module alias 'http2' cannot access members directly; import a file with 'from http2 import <file> as <alias>'");
}

test "e2e: dependency modules cannot see root module aliases" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/klang.mod", "module github.com/user1/b\nversion v1.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/b.klang",
        \\from c2 import c as c
        \\pub fn b() i32 {
        \\    return c.c()
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/c/v1.0.0/klang.mod", "module github.com/user1/c\nversion v1.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/c/v1.0.0/c.klang", "pub fn c() i32 {\n    return 1\n}\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/c/v2.0.0/klang.mod", "module github.com/user1/c\nversion v2.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/c/v2.0.0/c.klang", "pub fn c() i32 {\n    return 2\n}\n");
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/b v1.0.0
        \\    github.com/user1/c v1.0.0
        \\    github.com/user1/c v2.0.0 as c2
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n");
    const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "unknown module 'c2'");
}

test "e2e: versioned module cycle diagnostic" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/a/v1.0.0/klang.mod",
        \\module github.com/user1/a
        \\version v1.0.0
        \\require (
        \\    github.com/user1/b v1.0.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/a/v1.0.0/a.klang",
        \\from github.com/user1/b import b as b
        \\pub fn a() i32 {
        \\    return b.b()
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/a/v2.0.0/klang.mod",
        \\module github.com/user1/a
        \\version v2.0.0
        \\require (
        \\    github.com/user1/b v1.0.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/a/v2.0.0/a.klang",
        \\from github.com/user1/b import b as b
        \\pub fn a() i32 {
        \\    return b.b()
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/klang.mod",
        \\module github.com/user1/b
        \\version v1.0.0
        \\require (
        \\    github.com/user1/a v1.0.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/b.klang",
        \\from github.com/user1/a import a as a
        \\pub fn b() i32 {
        \\    return a.a()
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/a v1.0.0
        \\    github.com/user1/a v2.0.0 as a2
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n");
    const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "circular module dependency: github.com/user1/a@v1.0.0 -> github.com/user1/b -> github.com/user1/a@v1.0.0");
}

test "e2e: legacy src cache layout migration hint" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod", "module github.com/user1/http\nversion v1.2.3\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/src/client.klang", "pub fn twice(x: i32) i32 {\n    return x * 2\n}\n");
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\from github.com/user1/http import client as http
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(http.twice(21))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlangEnv(arena, tmp.dir, &.{"build"}, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "removed 'src/' layout, re-fetch it with 'klang get'");
}

test "e2e: get first require alias hint" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod", "module github.com/user1/http\nversion v1.2.3\n");
    try writeNested(tmp.dir, "klang.mod", hello_mod);
    try writeNested(tmp.dir, "main.klang", "fn main() Result(struct {}, ProcessError) {\n    return .{ .ok = .{} }\n}\n");
    const res = try runKlangEnv(arena, tmp.dir, &.{ "get", "github.com/user1/http@v1.2.3", "as", "h" }, cache_path);
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "first require for module 'github.com/user1/http' must not use 'as alias'; add the first version without 'as', then add additional versions with 'as <alias>'");
}

test "e2e: doc lists files and resolves dependencies only by full name or alias" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/klang.mod", "module github.com/user1/http\nversion v1.2.3\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v1.2.3/client.klang",
        \\pub fn twice(x: i32) i32 {
        \\    return x * 2
        \\}
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v2.0.0/klang.mod", "module github.com/user1/http\nversion v2.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/http/v2.0.0/client.klang",
        \\pub fn tripled(x: i32) i32 {
        \\    return x * 3
        \\}
        \\
    );
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/http v2.0.0 as h2
        \\)
        \\
    );
    try writeNested(tmp.dir, "main.klang",
        \\pub fn local() i32 {
        \\    return 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );

    const by_alias = try runKlangEnv(arena, tmp.dir, &.{ "doc", "h2" }, cache_path);
    defer gpa.free(by_alias.stdout);
    defer gpa.free(by_alias.stderr);
    try expectExit(by_alias, 0);
    try expectContains(by_alias.stdout, "package h2");
    try expectContains(by_alias.stdout, "file client.klang");
    try expectContains(by_alias.stdout, "pub fn tripled(x: i32) i32");
    try std.testing.expect(std.mem.indexOf(u8, by_alias.stdout, "fn twice") == null);

    const by_full = try runKlangEnv(arena, tmp.dir, &.{ "doc", "github.com/user1/http" }, cache_path);
    defer gpa.free(by_full.stdout);
    defer gpa.free(by_full.stderr);
    try expectExit(by_full, 0);
    try expectContains(by_full.stdout, "package github.com/user1/http");
    try expectContains(by_full.stdout, "pub fn twice(x: i32) i32");
    try std.testing.expect(std.mem.indexOf(u8, by_full.stdout, "fn tripled") == null);

    const shorthand = try runKlangEnv(arena, tmp.dir, &.{ "doc", "http" }, cache_path);
    defer gpa.free(shorthand.stdout);
    defer gpa.free(shorthand.stderr);
    try expectExit(shorthand, 1);
    try expectContains(shorthand.stderr, "package or file 'http' not found");

    const local_file = try runKlangEnv(arena, tmp.dir, &.{ "doc", "main" }, cache_path);
    defer gpa.free(local_file.stdout);
    defer gpa.free(local_file.stderr);
    try expectExit(local_file, 0);
    try expectContains(local_file.stdout, "file main.klang");
    try expectContains(local_file.stdout, "pub fn local() i32");
}

test "e2e: list expands dependency tree with aliases and deduplicates cycles" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cache = std.testing.tmpDir(.{});
    defer cache.cleanup();
    var path_buf: [4096]u8 = undefined;
    const cache_len = try cache.dir.realPath(io, &path_buf);
    const cache_path = try arena.dupe(u8, path_buf[0..cache_len]);

    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v1.0.0/klang.mod",
        \\module github.com/user1/b
        \\version v1.0.0
        \\require (
        \\    github.com/user1/c v1.0.0
        \\    github.com/user1/d v1.0.0
        \\    github.com/user1/d v2.0.0 as d2
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/b/v2.0.0/klang.mod", "module github.com/user1/b\nversion v2.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/c/v1.0.0/klang.mod", "module github.com/user1/c\nversion v1.0.0\n");
    try writeNested(cache.dir, "pkg/mod/github.com/user1/d/v1.0.0/klang.mod",
        \\module github.com/user1/d
        \\version v1.0.0
        \\require (
        \\    github.com/user1/b v1.0.0
        \\    github.com/user1/e v1.0.0
        \\)
        \\
    );
    try writeNested(cache.dir, "pkg/mod/github.com/user1/d/v2.0.0/klang.mod", "module github.com/user1/d\nversion v2.0.0\n");
    try writeNested(tmp.dir, "klang.mod",
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/b v1.0.0
        \\    github.com/user1/b v2.0.0 as b2
        \\)
        \\
    );

    const listed = try runKlangEnv(arena, tmp.dir, &.{"list"}, cache_path);
    defer gpa.free(listed.stdout);
    defer gpa.free(listed.stderr);
    try expectExit(listed, 0);
    try std.testing.expectEqualStrings("", listed.stderr);
    try std.testing.expectEqualStrings(
        "module github.com/user1/app v1.0.0\n" ++
            "require github.com/user1/b v1.0.0\n" ++
            "  require github.com/user1/c v1.0.0\n" ++
            "  require github.com/user1/d v1.0.0\n" ++
            "    require github.com/user1/b v1.0.0\n" ++
            "    require github.com/user1/e v1.0.0\n" ++
            "  require github.com/user1/d v2.0.0 as d2\n" ++
            "require github.com/user1/b v2.0.0 as b2\n",
        try normalizeNewlines(arena, listed.stdout),
    );
}

test "e2e: fmt diagnoses malformed from-import lines" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "main.klang",
        \\from self import util
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "main.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try std.testing.expectEqualStrings("", res.stdout);
    try expectContains(res.stderr, "invalid from-import declaration; expected 'from <module> import <file> as <alias>'");
}

test "e2e: spec alignment numeric comparisons strings and pointer for" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var f: f64 = 1.5
        \\    f += 0.5
        \\    f *= 2.0
        \\    f /= 4.0
        \\    f -= 0.25
        \\    std.io.println(f)
        \\    const t: bool = true
        \\    const g: bool = false
        \\    std.io.println(t == true)
        \\    std.io.println(t != g)
        \\    const sa: str = "abc"
        \\    const sb: str = "abd"
        \\    std.io.println(sa == "abc")
        \\    std.io.println(sa != sb)
        \\    const arr: [2]i32 = .{ 1, 2 }
        \\    const pa: *const [2]i32 = &arr
        \\    for pa as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    const arr2: [2]i32 = .{ 3, 4 }
        \\    const sl: []const i32 = arr2
        \\    const psl: *const []const i32 = &sl
        \\    for psl as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    const s: str = "hi"
        \\    const ps: *const str = &s
        \\    for ps as c: u8 {
        \\        std.io.println(c)
        \\    }
        \\    const r1: Result(i8, CastError) = i8.from(-128.9)
        \\    std.io.println(switch (r1) {
        \\        .ok as v => v,
        \\        .err as e => -1,
        \\    })
        \\    const r2: Result(i8, CastError) = i8.from(-129.0)
        \\    std.io.println(switch (r2) {
        \\        .ok as v => v,
        \\        .err as e => -1,
        \\    })
        \\    const r3: Result(u8, CastError) = u8.from(-0.5)
        \\    std.io.println(switch (r3) {
        \\        .ok as v => v,
        \\        .err as e => 99,
        \\    })
        \\    const r4: Result(f32, CastError) = f32.from(1.0e300)
        \\    std.io.println(switch (r4) {
        \\        .ok as v => v,
        \\        .err as e => 0.0,
        \\    })
        \\    const r5: Result(f32, CastError) = f32.from(1.5)
        \\    std.io.println(switch (r5) {
        \\        .ok as v => v,
        \\        .err as e => 0.0,
        \\    })
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\0.750000
        \\true
        \\true
        \\true
        \\true
        \\1
        \\2
        \\3
        \\4
        \\104
        \\105
        \\-128
        \\-1
        \\0
        \\0.000000
        \\1.500000
        \\
    );
}

test "e2e: spec alignment diagnostics" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const cases = [_]struct { src: []const u8, msg: []const u8 }{
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    const x: f32 = 1.0e40\n    return .{ .ok = .{} }\n}\n",
            .msg = "float literal is out of range for type 'f32'",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    const x: f64 = 1.0e400\n    return .{ .ok = .{} }\n}\n",
            .msg = "float literal is out of range for type 'f64'",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    const x: i32 = 1\n    const y: i32 = i32.truncate(x)\n    return .{ .ok = .{} }\n}\n",
            .msg = "truncate target type must be narrower than source",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    const x: i32 = 1\n    const y: i64 = i64.wrap(x)\n    return .{ .ok = .{} }\n}\n",
            .msg = "wrap target type must not be wider than source",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    var c: Coroutine = undefined\n    return .{ .ok = .{} }\n}\n",
            .msg = "undefined is not allowed for abstract type 'std.coroutine.Coroutine'",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    var f: std.async.Future(i32) = undefined\n    return .{ .ok = .{} }\n}\n",
            .msg = "undefined is not allowed for abstract type 'std.async.Future(i32)'",
        },
        .{
            .src = "const A = struct {\n    x: i32,\n}\nfn (self: A) f() i32 {\n    return 1\n}\nfn (self: *A) f() i32 {\n    return 2\n}\nfn main() Result(struct {}, ProcessError) {\n    var a: A = .{ .x = 1 }\n    std.io.println(a.f())\n    return .{ .ok = .{} }\n}\n",
            .msg = "ambiguous method 'f'",
        },
        .{
            .src = "const A = struct {\n    x: i32,\n}\nconst B = struct {\n    y: i32,\n}\nfn (self: B) g() i32 {\n    return 1\n}\nfn main() Result(struct {}, ProcessError) {\n    const a: A = .{ .x = 1 }\n    std.io.println(a.g())\n    return .{ .ok = .{} }\n}\n",
            .msg = "method 'g' not found for type 'A'",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    const x: std.ArrayList(struct {}) = std.ArrayList(struct {}).init(std.heap.page_allocator)\n    return .{ .ok = .{} }\n}\n",
            .msg = "ArrayList payload cannot be struct {}",
        },
        .{
            .src = "fn main() Result(struct {}, ProcessError) {\n    var list: std.ArrayList(i32) = std.ArrayList(i32).init(std.heap.page_allocator)\n    list.bogus()\n    return .{ .ok = .{} }\n}\n",
            .msg = "unknown ArrayList method 'bogus'",
        },
    };
    for (cases) |case| {
        try expectBuildError(arena, &tmp, case.src, case.msg);
    }
}

test "e2e: spec alignment channel closed send and ArrayList bounds" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch: std.sync.Channel(i32) = std.sync.Channel(i32).init(2)
        \\    ch.close()
        \\    ch.send(1)
        \\    std.io.println(ch.len())
        \\    const r: Optional(i32) = ch.receive()
        \\    switch (r) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(0),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\0
        \\0
        \\
    );

    var bounds_tmp = std.testing.tmpDir(.{});
    defer bounds_tmp.cleanup();
    try writeProject(&bounds_tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var list: std.ArrayList(i32) = std.ArrayList(i32).init(std.heap.page_allocator)
        \\    std.io.println(list.get(2))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const res = try runKlang(arena, bounds_tmp.dir, &.{"run"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectRuntimePanic(res, arena, "ArrayList index out of bounds");
}

test "e2e: spec alignment release vet and pub extern" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeProject(&tmp, "fn main() Result(struct {}, ProcessError) {\n    std.io.println(42)\n    return .{ .ok = .{} }\n}\n");
    const release = try runKlang(arena, tmp.dir, &.{ "build", "--release" });
    defer gpa.free(release.stdout);
    defer gpa.free(release.stderr);
    try expectExit(release, 0);
    try std.testing.expectEqualStrings("", release.stderr);

    var vet_tmp = std.testing.tmpDir(.{});
    defer vet_tmp.cleanup();
    try writeProject(&vet_tmp, "fn main() Result(struct {}, ProcessError) {\n    std.io.println(42)\n    return .{ .ok = .{} }\n}\n");
    const vet = try runKlang(arena, vet_tmp.dir, &.{"vet"});
    defer gpa.free(vet.stdout);
    defer gpa.free(vet.stderr);
    try expectExit(vet, 0);
    if (vet_tmp.dir.openDir(io, ".klang", .{})) |d| {
        var dir = d;
        dir.close(io);
        return error.TestUnexpectedResult;
    } else |_| {}
    if (vet_tmp.dir.openFile(io, "klang.lock", .{})) |f| {
        var file = f;
        file.close(io);
        return error.TestUnexpectedResult;
    } else |_| {}

    var ext_tmp = std.testing.tmpDir(.{});
    defer ext_tmp.cleanup();
    try writeNested(ext_tmp.dir, "klang.mod", hello_mod);
    try writeNested(ext_tmp.dir, "util.klang", "pub extern fn abs(x: i32) i32\n");
    try writeNested(ext_tmp.dir, "main.klang",
        \\from self import util as util
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(util.abs(-5))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    const ext = try runKlang(arena, ext_tmp.dir, &.{"run"});
    defer gpa.free(ext.stdout);
    defer gpa.free(ext.stderr);
    try expectExit(ext, 0);
    try std.testing.expectEqualStrings("5\n", try normalizeNewlines(arena, ext.stdout));
}

test "e2e: spec alignment comptime enum union mismatch and switch" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        \\const Kind = enum {
        \\    A,
        \\    B,
        \\}
        \\comptime fn kindScore(k: Kind) i32 {
        \\    switch (k) {
        \\        .A => return 10,
        \\        .B => return 20,
        \\    }
        \\}
        \\const Payload = union(enum) {
        \\    Num: i32,
        \\    None,
        \\}
        \\comptime fn payloadScore(u: Payload) i32 {
        \\    return switch (u) {
        \\        .Num as v => v,
        \\        .None as _ => 0,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i32 = comptime kindScore(Kind.A)
        \\    const b: i32 = comptime kindScore(Kind.B)
        \\    const c: i32 = comptime payloadScore(Payload{ .Num = 7 })
        \\    const d: i32 = comptime payloadScore(Payload{ .None })
        \\    const k: Kind = comptime Kind.B
        \\    const eq: bool = comptime Kind.A == Kind.B
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    std.io.println(c)
        \\    std.io.println(d)
        \\    std.io.println(switch (k) {
        \\        .A => 1,
        \\        .B => 2,
        \\    })
        \\    std.io.println(eq)
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src,
        \\10
        \\20
        \\7
        \\0
        \\2
        \\false
        \\
    );
}

test "e2e: spec alignment identifier digit rule and digit path segments" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeNested(tmp.dir, "for/1net.klang",
        \\pub fn extra() i32 {
        \\    return 1
        \\}
        \\
    );
    try writeProject(&tmp,
        \\from self import for/1net as f
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(f.extra())
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    try expectRunOutput(arena, &tmp,
        \\from self import for/1net as f
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(f.extra())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "1\n");

    var bad_tmp = std.testing.tmpDir(.{});
    defer bad_tmp.cleanup();
    try expectBuildError(arena, &bad_tmp,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1abc
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unexpected token");
}

test "e2e: spec alignment async race both branches fail" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        \\const WorkerError = error{Failed}
        \\fn failer(x: i32) Result(i32, WorkerError) {
        \\    return .{ .err = .Failed }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: std.async.Future(i32) = std.async.start(failer, .{ 1 })
        \\    const b: std.async.Future(i32) = std.async.start(failer, .{ 2 })
        \\    const rc: std.async.Future(i32) = std.async.race(a, b)
        \\    const r: Result(i32, AsyncError) = std.async.run(rc)
        \\    switch (r) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("race-failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    ;
    try expectRunOutput(arena, &tmp, src, "race-failed\n");
}
