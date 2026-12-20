const std = @import("std");
const ast = @import("ast.zig");

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
};

pub const Checker = struct {
    allocator: std.mem.Allocator,
    diagnostic: ?Diagnostic = null,

    fn fail(self: *Checker, loc: ast.Loc, comptime fmt: []const u8, args: anytype) error{ Semantic, OutOfMemory } {
        const msg = try std.fmt.allocPrint(self.allocator, fmt, args);
        self.diagnostic = .{ .line = loc.line, .col = loc.col, .message = msg };
        return error.Semantic;
    }

    fn joinPath(self: *Checker, path: []const []const u8) error{OutOfMemory}![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (path, 0..) |seg, i| {
            if (i > 0) try buf.append(self.allocator, '.');
            try buf.appendSlice(self.allocator, seg);
        }
        return buf.toOwnedSlice(self.allocator);
    }

    fn hasNulLiteral(raw: []const u8) bool {
        var i: usize = 1;
        while (i < raw.len - 1) : (i += 1) {
            if (raw[i] == 0) return true;
            if (raw[i] == '\\') {
                i += 1;
                if (i < raw.len - 1 and raw[i] == '0') return true;
            }
        }
        return false;
    }

    pub fn check(self: *Checker, program: *const ast.Program) error{ Semantic, OutOfMemory }!void {
        var main_func: ?*const ast.Func = null;
        for (program.funcs) |*func| {
            if (!std.mem.eql(u8, func.name, "main")) {
                return self.fail(func.loc, "unsupported function '{s}' (milestone 1 supports only fn main() void)", .{func.name});
            }
            if (main_func != null) {
                return self.fail(func.loc, "duplicate function 'main'", .{});
            }
            main_func = func;
        }
        const main = main_func orelse {
            return self.fail(.{ .line = 1, .col = 1 }, "missing main function", .{});
        };
        if (!std.mem.eql(u8, main.return_type, "void")) {
            return self.fail(main.loc, "main must return void", .{});
        }
        for (main.body) |stmt| {
            switch (stmt) {
                .call => |call| {
                    const is_println = call.path.len == 3 and
                        std.mem.eql(u8, call.path[0], "std") and
                        std.mem.eql(u8, call.path[1], "io") and
                        std.mem.eql(u8, call.path[2], "println");
                    if (!is_println) {
                        const joined = try self.joinPath(call.path);
                        return self.fail(call.loc, "unsupported call '{s}' (milestone 1 supports only std.io.println)", .{joined});
                    }
                    if (hasNulLiteral(call.arg_raw)) {
                        return self.fail(call.loc, "string literal must not contain NUL byte", .{});
                    }
                },
            }
        }
    }
};

test "sema accepts hello world" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = @import("parser.zig").Parser.init(a, "fn main() void {\n    std.io.println(\"hi\")\n}\n");
    const program = try p.parse();
    var c = Checker{ .allocator = a };
    try c.check(&program);
    try std.testing.expect(c.diagnostic == null);
}

test "sema rejects missing main" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const program = ast.Program{ .funcs = &.{} };
    var c = Checker{ .allocator = a };
    try std.testing.expectError(error.Semantic, c.check(&program));
    try std.testing.expectEqualStrings("missing main function", c.diagnostic.?.message);
}

test "sema rejects unsupported call" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = @import("parser.zig").Parser.init(a, "fn main() void {\n    std.io.print(\"hi\")\n}\n");
    const program = try p.parse();
    var c = Checker{ .allocator = a };
    try std.testing.expectError(error.Semantic, c.check(&program));
    try std.testing.expectEqualStrings("unsupported call 'std.io.print' (milestone 1 supports only std.io.println)", c.diagnostic.?.message);
}

test "sema rejects NUL literal" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = @import("parser.zig").Parser.init(a, "fn main() void {\n    std.io.println(\"a\\0b\")\n}\n");
    const program = try p.parse();
    var c = Checker{ .allocator = a };
    try std.testing.expectError(error.Semantic, c.check(&program));
    try std.testing.expectEqualStrings("string literal must not contain NUL byte", c.diagnostic.?.message);
}
