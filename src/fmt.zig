const std = @import("std");
const lexer = @import("lexer.zig");

pub const FormatResult = union(enum) {
    formatted: []const u8,
    diagnostic: lexer.Diagnostic,
};

fn needsSpace(prev: ?lexer.TokenKind, cur: lexer.TokenKind) bool {
    const p = prev orelse return false;
    if (p == .dot or cur == .dot) return false;
    if (cur == .l_paren or cur == .r_paren) return false;
    if (p == .l_paren) return false;
    if (cur == .comma) return false;
    if (p == .comma) return true;
    return true;
}

pub fn format(allocator: std.mem.Allocator, source: []const u8) error{OutOfMemory}!FormatResult {
    var tokens: std.ArrayList(lexer.Token) = .empty;
    defer tokens.deinit(allocator);

    var lex = lexer.Lexer.init(source);
    while (true) {
        switch (lex.next()) {
            .diagnostic => |d| return .{ .diagnostic = d },
            .token => |tok| {
                if (tok.kind == .eof) break;
                try tokens.append(allocator, tok);
            },
        }
    }

    if (tokens.items.len == 0) return .{ .formatted = try allocator.dupe(u8, "") };

    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);

    var depth: usize = 0;
    var at_line_start = true;
    var prev: ?lexer.TokenKind = null;
    var prev_line: u32 = 0;

    for (tokens.items) |tok| {
        switch (tok.kind) {
            .semicolon => continue,
            .line_comment => {
                if (at_line_start) {
                    try appendIndent(allocator, &buf, depth);
                } else if (tok.line != prev_line) {
                    try buf.append(allocator, '\n');
                    try appendIndent(allocator, &buf, depth);
                } else {
                    try buf.append(allocator, ' ');
                }
                try buf.appendSlice(allocator, tok.lexeme);
                try buf.append(allocator, '\n');
                at_line_start = true;
                prev = null;
                prev_line = tok.line;
            },
            .r_brace => {
                if (!at_line_start) try buf.append(allocator, '\n');
                if (depth > 0) depth -= 1;
                try appendIndent(allocator, &buf, depth);
                try buf.append(allocator, '}');
                try buf.append(allocator, '\n');
                at_line_start = true;
                prev = .r_brace;
                prev_line = tok.line;
            },
            else => {
                if (!at_line_start and depth > 0 and prev == .r_paren and tok.kind == .identifier) {
                    try buf.append(allocator, '\n');
                    at_line_start = true;
                }
                if (at_line_start) {
                    try appendIndent(allocator, &buf, depth);
                    at_line_start = false;
                } else if (needsSpace(prev, tok.kind)) {
                    try buf.append(allocator, ' ');
                }
                try buf.appendSlice(allocator, tok.lexeme);
                prev_line = tok.line;
                if (tok.kind == .l_brace) {
                    try buf.append(allocator, '\n');
                    depth += 1;
                    at_line_start = true;
                    prev = null;
                } else {
                    prev = tok.kind;
                }
            },
        }
    }

    while (buf.items.len > 0) {
        const last = buf.items[buf.items.len - 1];
        if (last == '\n' or last == ' ' or last == '\t') {
            _ = buf.pop();
        } else break;
    }
    try buf.append(allocator, '\n');

    return .{ .formatted = try buf.toOwnedSlice(allocator) };
}

fn appendIndent(allocator: std.mem.Allocator, buf: *std.ArrayList(u8), depth: usize) !void {
    var i: usize = 0;
    while (i < depth * 4) : (i += 1) {
        try buf.append(allocator, ' ');
    }
}

fn splitLines(allocator: std.mem.Allocator, source: []const u8, out: *std.ArrayList([]const u8)) !void {
    if (source.len == 0) return;
    var it = std.mem.splitScalar(u8, source, '\n');
    while (it.next()) |line| {
        try out.append(allocator, line);
    }
    if (out.items.len > 0 and out.items[out.items.len - 1].len == 0 and source[source.len - 1] == '\n') {
        _ = out.pop();
    }
}

pub fn writeDiff(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    display_path: []const u8,
    old: []const u8,
    new: []const u8,
) !void {
    try out.print("--- a/{s}\n+++ b/{s}\n", .{ display_path, display_path });

    var old_lines: std.ArrayList([]const u8) = .empty;
    defer old_lines.deinit(allocator);
    var new_lines: std.ArrayList([]const u8) = .empty;
    defer new_lines.deinit(allocator);
    try splitLines(allocator, old, &old_lines);
    try splitLines(allocator, new, &new_lines);

    const n = old_lines.items.len;
    const m = new_lines.items.len;
    const stride = m + 1;
    const dp = try allocator.alloc(u32, (n + 1) * stride);
    defer allocator.free(dp);
    @memset(dp, 0);

    var i: usize = n;
    while (i > 0) {
        i -= 1;
        var j: usize = m;
        while (j > 0) {
            j -= 1;
            if (std.mem.eql(u8, old_lines.items[i], new_lines.items[j])) {
                dp[i * stride + j] = dp[(i + 1) * stride + (j + 1)] + 1;
            } else {
                dp[i * stride + j] = @max(dp[(i + 1) * stride + j], dp[i * stride + (j + 1)]);
            }
        }
    }

    var oi: usize = 0;
    var ni: usize = 0;
    while (oi < n and ni < m) {
        if (std.mem.eql(u8, old_lines.items[oi], new_lines.items[ni])) {
            try out.print(" {s}\n", .{old_lines.items[oi]});
            oi += 1;
            ni += 1;
        } else if (dp[(oi + 1) * stride + ni] >= dp[oi * stride + (ni + 1)]) {
            try out.print("-{s}\n", .{old_lines.items[oi]});
            oi += 1;
        } else {
            try out.print("+{s}\n", .{new_lines.items[ni]});
            ni += 1;
        }
    }
    while (oi < n) : (oi += 1) try out.print("-{s}\n", .{old_lines.items[oi]});
    while (ni < m) : (ni += 1) try out.print("+{s}\n", .{new_lines.items[ni]});
}

test "format canonical hello world" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = "fn   main(  )  void{\nstd.io.println( \"Hello, klang!\" );\n}";
    const res = try format(a, source);
    switch (res) {
        .formatted => |out| {
            try std.testing.expectEqualStrings(
                "fn main() void {\n    std.io.println(\"Hello, klang!\")\n}\n",
                out,
            );
        },
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format is idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const canonical = "fn main() void {\n    std.io.println(\"Hello, klang!\")\n}\n";
    const res = try format(a, canonical);
    switch (res) {
        .formatted => |out| try std.testing.expectEqualStrings(canonical, out),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format keeps comments and removes semicolons" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = "// top\nfn main() void { // trailing\nstd.io.println(\"a\");\n// inner\nstd.io.println(\"b\");\n}\n";
    const res = try format(a, source);
    switch (res) {
        .formatted => |out| {
            try std.testing.expectEqualStrings(
                "// top\nfn main() void {\n    // trailing\n    std.io.println(\"a\")\n    // inner\n    std.io.println(\"b\")\n}\n",
                out,
            );
        },
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format empty source" {
    const allocator = std.testing.allocator;
    const res = try format(allocator, "   \n\n");
    switch (res) {
        .formatted => |out| {
            defer allocator.free(out);
            try std.testing.expectEqualStrings("", out);
        },
        .diagnostic => return error.TestUnexpectedResult,
    }
}
