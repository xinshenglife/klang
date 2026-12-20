const std = @import("std");
const builtin = @import("builtin");

const Io = std.Io;
const gpa = std.testing.allocator;
const io = std.testing.io;

const hello_mod = "module github.com/klang-lang/examples/myapp\nversion v1.0.0\n";
const hello_src = "fn main() void {\n    std.io.println(\"Hello, klang!\")\n}\n";
const canonical_hello = "fn main() void {\n    std.io.println(\"Hello, klang!\")\n}\n";

fn klangPath(arena: std.mem.Allocator) ![]const u8 {
    const cwd_path = try std.process.currentPathAlloc(io, arena);
    const rel = if (builtin.os.tag == .windows) "zig-out/bin/klang.exe" else "zig-out/bin/klang";
    return std.fs.path.join(arena, &.{ cwd_path, rel });
}

fn runKlang(arena: std.mem.Allocator, dir: Io.Dir, args: []const []const u8) !std.process.RunResult {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, try klangPath(arena));
    try argv.appendSlice(arena, args);
    return std.process.run(gpa, io, .{
        .argv = argv.items,
        .cwd = .{ .dir = dir },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    });
}

fn expectExit(res: std.process.RunResult, code: u8) !void {
    switch (res.term) {
        .exited => |actual| try std.testing.expectEqual(code, actual),
        else => return error.TestUnexpectedResult,
    }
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
        .data = "fn main() void {\n    std.io.println(\"first\")\n    std.io.println(\"second\")\n    std.io.println(\"third\")\n}\n",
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
        .data = "fn main() void {\n    std.io.println(\"a\\nb\\t\\\"q\\\"\\\\\")\n}\n",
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
        .data = "fn main() void {\n    std.io.println(\"x\");\n}\n",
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
        .data = "fn main() void {\n    std.io.print(\"x\")\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"build"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stderr, "main.klang:2:5: error: unsupported call 'std.io.print' (milestone 2 supports only std.io.println)");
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

const unformatted = "fn   main(  )  void{\nstd.io.println( \"Hello, klang!\" );\n}";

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
    try expectContains(res.stdout, "-fn   main(  )  void{");
    try expectContains(res.stdout, "+fn main() void {");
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
        .data = "fn main() void {\n    std.io.println(\"a\");\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "semi.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("fn main() void {\n    std.io.println(\"a\")\n}\n", res.stdout);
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
    try tmp.dir.writeFile(io, .{ .sub_path = "main.klang", .data = hello_src });
    try tmp.dir.writeFile(io, .{
        .sub_path = "a_test.klang",
        .data = "fn main() void {\n    std.io.println(\"from a\")\n}\n",
    });
    try tmp.dir.createDirPath(io, "test");
    try tmp.dir.writeFile(io, .{
        .sub_path = "test/b.klang",
        .data = "fn main() void {\n    std.io.println(\"from b\")\n}\n",
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "ignored.klang",
        .data = "fn main() void {\n    std.io.println(\"ignored\")\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    try std.testing.expectEqualStrings("from a\nfrom b\nok a_test.klang\nok test/b.klang\n", try normalizeNewlines(arena, res.stdout));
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
    try std.testing.expectEqualStrings("no test files found\n", res.stdout);
    try std.testing.expectEqualStrings("", res.stderr);
}

test "e2e: test failure" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "klang.mod", .data = hello_mod });
    try tmp.dir.writeFile(io, .{
        .sub_path = "bad_test.klang",
        .data = "fn main() void {\n    std.io.print(\"x\")\n}\n",
    });

    const res = try runKlang(arena, tmp.dir, &.{"test"});
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 1);
    try expectContains(res.stdout, "FAIL bad_test.klang");
    try expectContains(res.stderr, "unsupported call 'std.io.print'");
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
        \\fn main() void {
        \\    const a: i32 = 6
        \\    const b: i32 = 7
        \\    std.io.println(a * b)
        \\    std.io.println(a + b)
        \\    std.io.println(b - a)
        \\    std.io.println(b / a)
        \\    std.io.println(b % a)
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
        \\fn main() void {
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
        \\}
        \\
    , "200\n-5\n1234567890123\n42\n4000000000\n");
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
        \\fn main() void {
        \\    const x: i32 = 5
        \\    std.io.println(x > 3)
        \\    std.io.println(x < 3)
        \\    std.io.println(false && boom())
        \\    std.io.println(true || boom())
        \\    std.io.println(!(x == 5))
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
        \\fn main() void {
        \\    std.io.println(fact(10))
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
        \\fn main() void {
        \\    var i: i32 = 1
        \\    var sum: i32 = 0
        \\    while (i <= 100) {
        \\        sum += i
        \\        i += 1
        \\    }
        \\    std.io.println(sum)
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
        \\fn main() void {
        \\    std.io.println(classify(-5))
        \\    std.io.println(classify(0))
        \\    std.io.println(classify(9))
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
        \\fn main() void {
        \\    const x: i32 = 40
        \\    std.io.println(x.add(2))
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
        \\fn log(s: []const u8) void {
        \\    std.io.println(s)
        \\}
        \\fn work() i32 {
        \\    defer log("first")
        \\    defer log("second")
        \\    return 7
        \\}
        \\fn main() void {
        \\    const v: i32 = work()
        \\    std.io.println(v)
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
        \\fn tick(s: []const u8) void {
        \\    std.io.println(s)
        \\}
        \\fn main() void {
        \\    var i: i32 = 0
        \\    while (i < 2) {
        \\        defer tick("body")
        \\        if (i == 0) {
        \\            defer tick("inner")
        \\        }
        \\        i += 1
        \\    }
        \\    defer tick("end")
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
        \\fn main() void {
        \\    const x: i32 = true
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
        \\fn main() void {
        \\    const x = y
        \\}
        \\
    , "main.klang:2:15: error: undefined identifier 'y'");
}

test "e2e: out of range literal error" {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try expectBuildError(arena, &tmp,
        \\fn main() void {
        \\    const x: u8 = 300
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
        \\fn main() void {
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
        \\fn main() void {
        \\    const x: i32 = 1
        \\    x = 2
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
        \\fn main() void {
        \\var x:i32=1+2*3
        \\if(x>4){
        \\std.io.println(-x)
        \\}else if(!false){
        \\x+=1
        \\}else{
        \\std.io.println("no")
        \\}
        \\}
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "fmt.klang", .data = src });

    const res = try runKlang(arena, tmp.dir, &.{ "fmt", "fmt.klang" });
    defer gpa.free(res.stdout);
    defer gpa.free(res.stderr);
    try expectExit(res, 0);
    const expected =
        \\fn main() void {
        \\    var x: i32 = 1 + 2 * 3
        \\    if (x > 4) {
        \\        std.io.println(-x)
        \\    } else if (!false) {
        \\        x += 1
        \\    } else {
        \\        std.io.println("no")
        \\    }
        \\}
        \\
    ;
    try std.testing.expectEqualStrings(expected, res.stdout);
}
