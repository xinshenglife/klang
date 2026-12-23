const std = @import("std");
const lexer = @import("lexer.zig");

pub const FormatResult = union(enum) {
    formatted: []const u8,
    diagnostic: lexer.Diagnostic,
};

fn isUnaryContext(prev: ?lexer.TokenKind) bool {
    const p = prev orelse return true;
    return switch (p) {
        .l_paren, .l_bracket, .l_brace, .comma, .colon, .eq, .fat_arrow, .plus_eq, .minus_eq, .star_eq, .slash_eq, .percent_eq => true,
        .plus, .minus, .star, .slash, .percent, .eq_eq, .not_eq, .lt, .le, .gt, .ge, .amp_amp, .pipe_pipe, .bang, .amp => true,
        .keyword_return, .keyword_if, .keyword_while, .keyword_for, .keyword_defer, .keyword_const, .keyword_var, .keyword_else, .keyword_as => true,
        else => false,
    };
}

fn needsSpace(prev: ?lexer.TokenKind, cur: lexer.TokenKind, prev_unary: bool) bool {
    if (prev_unary) return false;
    const p = prev orelse return false;
    if (p == .dot or p == .dot_dot or p == .dot_dot_dot or cur == .dot_dot or cur == .dot_dot_dot) return false;
    if (cur == .dot) {
        return !(p == .identifier or p == .r_paren or p == .r_bracket or p == .r_brace);
    }
    if (cur == .l_paren) {
        return p == .keyword_if or p == .keyword_while or p == .keyword_switch or p == .keyword_for or p == .keyword_fn;
    }
    if (cur == .r_paren or cur == .r_bracket) return false;
    if (p == .l_paren or p == .l_bracket) return false;
    if (cur == .l_bracket) return p == .colon;
    if (cur == .comma or cur == .colon) return false;
    if (p == .comma or p == .colon) return true;
    if (p == .r_bracket and (cur == .keyword_const or cur == .identifier)) return false;
    if (p == .keyword_error and cur == .l_brace) return false;
    return true;
}

fn appendIndent(allocator: std.mem.Allocator, buf: *std.ArrayList(u8), depth: usize) !void {
    var i: usize = 0;
    while (i < depth * 4) : (i += 1) {
        try buf.append(allocator, ' ');
    }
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
    var fn_header = false;
    var capture_open = false;
    const ImportMode = enum { none, pending, single_path, group };
    var import_mode: ImportMode = .none;

    var i: usize = 0;
    while (i < tokens.items.len) : (i += 1) {
        const tok = tokens.items[i];
        if (tok.kind == .keyword_import) {
            if (!at_line_start and tok.line > prev_line) {
                try buf.append(allocator, '\n');
                at_line_start = true;
            }
            if (at_line_start) {
                if (prev_line != 0 and tok.line > prev_line + 1) try buf.append(allocator, '\n');
                try appendIndent(allocator, &buf, depth);
                at_line_start = false;
            } else if (needsSpace(prev, tok.kind, prev_unary)) {
                try buf.append(allocator, ' ');
            }
            try buf.appendSlice(allocator, tok.lexeme);
            prev = tok.kind;
            prev_unary = false;
            prev_line = tok.line;
            import_mode = .pending;
            continue;
        }
        if (import_mode == .pending) {
            if (tok.kind == .l_paren) {
                var entries: std.ArrayList([]const u8) = .empty;
                var j = i + 1;
                var current_line: u32 = 0;
                var current_buf: std.ArrayList(u8) = .empty;
                var sortable = true;
                var found_close = false;
                while (j < tokens.items.len) : (j += 1) {
                    const inner = tokens.items[j];
                    if (inner.kind == .r_paren) {
                        found_close = true;
                        break;
                    }
                    if (inner.kind == .line_comment or inner.kind == .keyword_import or inner.kind == .eof) {
                        sortable = false;
                        break;
                    }
                    if (current_line == 0) current_line = inner.line;
                    if (inner.line != current_line) {
                        if (current_buf.items.len > 0) {
                            try entries.append(allocator, try allocator.dupe(u8, current_buf.items));
                            current_buf.clearRetainingCapacity();
                        }
                        current_line = inner.line;
                    }
                    try current_buf.appendSlice(allocator, inner.lexeme);
                }
                if (found_close and current_buf.items.len > 0) {
                    try entries.append(allocator, try allocator.dupe(u8, current_buf.items));
                }
                if (sortable and found_close) {
                    sortStrings(entries.items);
                    try buf.appendSlice(allocator, " (\n");
                    depth += 1;
                    for (entries.items) |entry| {
                        try appendIndent(allocator, &buf, depth);
                        try buf.appendSlice(allocator, entry);
                        try buf.append(allocator, '\n');
                    }
                    depth -= 1;
                    try appendIndent(allocator, &buf, depth);
                    try buf.appendSlice(allocator, ")\n");
                    at_line_start = true;
                    prev = null;
                    prev_unary = false;
                    prev_line = tokens.items[j].line;
                    import_mode = .none;
                    i = j;
                    continue;
                }
                try buf.appendSlice(allocator, " (\n");
                depth += 1;
                at_line_start = true;
                prev = null;
                prev_unary = false;
                prev_line = tok.line;
                import_mode = .group;
                continue;
            }
            import_mode = .single_path;
        }
        if (import_mode == .single_path or import_mode == .group) {
            if (import_mode == .group and tok.kind == .r_paren) {
                if (!at_line_start) try buf.append(allocator, '\n');
                if (depth > 0) depth -= 1;
                try appendIndent(allocator, &buf, depth);
                try buf.appendSlice(allocator, ")\n");
                at_line_start = true;
                prev = null;
                prev_unary = false;
                prev_line = tok.line;
                import_mode = .none;
                continue;
            }
            if (import_mode == .single_path and tok.line != prev_line) {
                import_mode = .none;
            } else {
                if (import_mode == .group and tok.line > prev_line) {
                    if (!at_line_start) try buf.append(allocator, '\n');
                    at_line_start = true;
                }
                if (import_mode == .single_path and prev != null and prev.? == .keyword_import) {
                    try buf.append(allocator, ' ');
                }
                if (at_line_start) {
                    try appendIndent(allocator, &buf, depth);
                    at_line_start = false;
                }
                try buf.appendSlice(allocator, tok.lexeme);
                prev = tok.kind;
                prev_unary = false;
                prev_line = tok.line;
                continue;
            }
        }
        if (tok.kind == .pipe) {
            if (!capture_open and prev != null and prev.? == .fat_arrow) {
                if (!at_line_start and needsSpace(prev, tok.kind, prev_unary)) {
                    try buf.append(allocator, ' ');
                }
                try buf.append(allocator, '|');
                capture_open = true;
                prev = .pipe;
                prev_unary = true;
                prev_line = tok.line;
                at_line_start = false;
                continue;
            }
            if (capture_open) {
                try buf.append(allocator, '|');
                capture_open = false;
                prev = .pipe;
                prev_unary = false;
                prev_line = tok.line;
                at_line_start = false;
                continue;
            }
        }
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
                    if (i + 1 < tokens.items.len and tokens.items[i + 1].kind == .comma) {
                        i += 1;
                        try buf.append(allocator, ',');
                        prev_line = tokens.items[i].line;
                    }
                    try buf.append(allocator, '\n');
                    at_line_start = true;
                    prev = .r_brace;
                    prev_unary = false;
                }
            },
            .l_brace => {
                if (prev != null and prev.? == .keyword_struct and i + 1 < tokens.items.len and tokens.items[i + 1].kind == .r_brace) {
                    if (at_line_start) {
                        try appendIndent(allocator, &buf, depth);
                    } else if (needsSpace(prev, .l_brace, prev_unary)) {
                        try buf.append(allocator, ' ');
                    }
                    try buf.appendSlice(allocator, "{}");
                    i += 1;
                    at_line_start = false;
                    prev = .r_brace;
                    prev_unary = false;
                    prev_line = tokens.items[i].line;
                    fn_header = false;
                    continue;
                }
                if (at_line_start) {
                    try appendIndent(allocator, &buf, depth);
                } else if (prev != null and prev.? == .identifier and !fn_header) {
                    // struct literal: Name{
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
                fn_header = false;
            },
            else => {
                if (!at_line_start and tok.line > prev_line) {
                    try buf.append(allocator, '\n');
                    at_line_start = true;
                }
                const started_line = at_line_start;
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
                const unary = (tok.kind == .minus or tok.kind == .bang or tok.kind == .star or tok.kind == .amp) and (started_line or isUnaryContext(prev));
                if (tok.kind == .keyword_fn or tok.kind == .keyword_for or tok.kind == .keyword_interface) fn_header = true;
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

test "format interface declaration and conversions idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = "interface Reader{fn read(self:*Self,buf:[]u8)Result(usize,ReadError)}";
    const first = try format(a, source);
    const text = switch (first) {
        .formatted => |out| out,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expect(std.mem.indexOf(u8, text, "interface Reader {") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "fn read(self: *Self, buf: []u8) Result(usize, ReadError)") != null);
    const second = try format(a, text);
    switch (second) {
        .formatted => |out| try std.testing.expectEqualStrings(text, out),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format generic function where constraint and if expression idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = "fn max(comptime T:type where T:Ordered,a:T,b:T)T{return if(a.gt(b))a else b}";
    const first = try format(a, source);
    const text = switch (first) {
        .formatted => |out| out,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expect(std.mem.indexOf(u8, text, "fn max(comptime T: type where T: Ordered, a: T, b: T) T {") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "return if (a.gt(b)) a else b") != null);
    const second = try format(a, text);
    switch (second) {
        .formatted => |out| try std.testing.expectEqualStrings(text, out),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format pub declarations idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = "pub fn helper(x:i32)i32{return x}";
    const first = try format(a, source);
    const text = switch (first) {
        .formatted => |out| out,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expect(std.mem.indexOf(u8, text, "pub fn helper(x: i32) i32 {") != null);
    const second = try format(a, text);
    switch (second) {
        .formatted => |out| try std.testing.expectEqualStrings(text, out),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format sorts grouped imports idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source =
        \\import (
        \\    "github.com/user1/pkg/tcp"
        \\    "github.com/user1/pkg/http"
        \\    "github.com/user1/pkg/net"
        \\)
        \\fn main() void {
        \\}
        \\
    ;
    const first = try format(a, source);
    const text = switch (first) {
        .formatted => |out| out,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings(
        \\import (
        \\    "github.com/user1/pkg/http"
        \\    "github.com/user1/pkg/net"
        \\    "github.com/user1/pkg/tcp"
        \\)
        \\fn main() void {
        \\}
        \\
    , text);
    const second = try format(a, text);
    switch (second) {
        .formatted => |out| try std.testing.expectEqualStrings(text, out),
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

test "format milestone 3 syntax and idempotence" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source =
        \\const E=error{A,B}
        \\fn main()void{
        \\const r:Result(i32,E)=.{.ok=1}
        \\const v:i32=switch(r){.ok=>|x|x,.err=>|e|0}
        \\for 0..3 as i:usize{std.io.println(i)}
        \\}
        \\
    ;
    const expected =
        \\const E = error{
        \\    A, B
        \\}
        \\fn main() void {
        \\    const r: Result(i32, E) = .{
        \\        .ok = 1
        \\    }
        \\    const v: i32 = switch (r) {
        \\        .ok => |x| x, .err => |e| 0
        \\    }
        \\    for 0..3 as i: usize {
        \\        std.io.println(i)
        \\    }
        \\}
        \\
    ;
    const res = try format(a, source);
    switch (res) {
        .formatted => |out| {
            try std.testing.expectEqualStrings(expected, out);
            const again = try format(a, out);
            switch (again) {
                .formatted => |out2| try std.testing.expectEqualStrings(expected, out2),
                .diagnostic => return error.TestUnexpectedResult,
            }
        },
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "format float literals idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source =
        \\fn main()void{
        \\const x:f64=1_000.25
        \\const y:f32=-2.5e-2
        \\std.io.println(x+y)
        \\}
        \\
    ;
    const expected =
        \\fn main() void {
        \\    const x: f64 = 1_000.25
        \\    const y: f32 = -2.5e-2
        \\    std.io.println(x + y)
        \\}
        \\
    ;
    const res = try format(a, source);
    switch (res) {
        .formatted => |out| {
            try std.testing.expectEqualStrings(expected, out);
            const again = try format(a, out);
            switch (again) {
                .formatted => |out2| try std.testing.expectEqualStrings(expected, out2),
                .diagnostic => return error.TestUnexpectedResult,
            }
        },
        .diagnostic => return error.TestUnexpectedResult,
    }
}
