const std = @import("std");
const lexer = @import("lexer.zig");

pub const FormatResult = union(enum) {
    formatted: []const u8,
    diagnostic: lexer.Diagnostic,
};

fn isUnaryContext(prev: ?lexer.TokenKind) bool {
    const p = prev orelse return true;
    return switch (p) {
        .l_paren, .l_bracket, .comma, .colon, .eq, .plus_eq, .minus_eq, .star_eq, .slash_eq, .percent_eq => true,
        .plus, .minus, .star, .slash, .percent, .eq_eq, .not_eq, .lt, .le, .gt, .ge, .amp_amp, .pipe_pipe, .bang => true,
        .keyword_return, .keyword_if, .keyword_while, .keyword_defer, .keyword_const, .keyword_var, .keyword_else => true,
        else => false,
    };
}

fn needsSpace(prev: ?lexer.TokenKind, cur: lexer.TokenKind, prev_unary: bool) bool {
    if (prev_unary) return false;
    const p = prev orelse return false;
    if (p == .dot or cur == .dot) return false;
    if (cur == .l_paren) {
        return p == .keyword_if or p == .keyword_while;
    }
    if (cur == .r_paren or cur == .r_bracket) return false;
    if (p == .l_paren or p == .l_bracket) return false;
    if (cur == .comma or cur == .colon) return false;
    if (p == .comma or p == .colon) return true;
    if (p == .r_bracket and cur == .keyword_const) return false;
    return true;
}

fn appendIndent(allocator: std.mem.Allocator, buf: *std.ArrayList(u8), depth: usize) !void {
    var i: usize = 0;
    while (i < depth * 4) : (i += 1) {
        try buf.append(allocator, ' ');
    }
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
    var prev_unary = false;
    var prev_line: u32 = 0;

    var i: usize = 0;
    while (i < tokens.items.len) : (i += 1) {
        const tok = tokens.items[i];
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
                prev_unary = false;
                prev_line = tok.line;
            },
            .r_brace => {
                if (!at_line_start) try buf.append(allocator, '\n');
                if (depth > 0) depth -= 1;
                try appendIndent(allocator, &buf, depth);
                try buf.append(allocator, '}');
                prev_line = tok.line;
                if (i + 1 < tokens.items.len and tokens.items[i + 1].kind == .keyword_else) {
                    i += 1;
                    try buf.appendSlice(allocator, " else");
                    prev_line = tokens.items[i].line;
                    if (i + 1 < tokens.items.len and tokens.items[i + 1].kind == .l_brace) {
                        i += 1;
                        try buf.appendSlice(allocator, " {\n");
                        depth += 1;
                        at_line_start = true;
                        prev = null;
                        prev_unary = false;
                    } else {
                        try buf.append(allocator, ' ');
                        at_line_start = false;
                        prev = null;
                        prev_unary = false;
                    }
                } else {
                    try buf.append(allocator, '\n');
                    at_line_start = true;
                    prev = .r_brace;
                    prev_unary = false;
                }
            },
            .l_brace => {
                if (at_line_start) {
                    try appendIndent(allocator, &buf, depth);
                } else if (needsSpace(prev, .l_brace, prev_unary)) {
                    try buf.append(allocator, ' ');
                }
                try buf.append(allocator, '{');
                try buf.append(allocator, '\n');
                depth += 1;
                at_line_start = true;
                prev = null;
                prev_unary = false;
                prev_line = tok.line;
            },
            else => {
                if (!at_line_start and tok.line > prev_line) {
                    try buf.append(allocator, '\n');
                    at_line_start = true;
                }
                if (at_line_start) {
                    if (prev_line != 0 and tok.line > prev_line + 1) {
                        try buf.append(allocator, '\n');
                    }
                    try appendIndent(allocator, &buf, depth);
                    at_line_start = false;
                } else if (needsSpace(prev, tok.kind, prev_unary)) {
                    try buf.append(allocator, ' ');
                }
                try buf.appendSlice(allocator, tok.lexeme);
                const unary = (tok.kind == .minus or tok.kind == .bang) and isUnaryContext(prev);
                prev = tok.kind;
                prev_unary = unary;
                prev_line = tok.line;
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

test "format expressions control flow and else" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source =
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
    const res = try format(a, source);
    switch (res) {
        .formatted => |out| {
            try std.testing.expectEqualStrings(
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
            , out);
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
