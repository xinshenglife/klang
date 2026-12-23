const std = @import("std");
const lexer = @import("lexer.zig");

pub const FormatResult = union(enum) {
    formatted: []const u8,
    diagnostic: lexer.Diagnostic,
};

fn isUnaryContext(prev: ?lexer.TokenKind) bool {
    const p = prev orelse return true;
    return switch (p) {
        .l_paren, .l_bracket, .l_brace, .comma, .colon, .eq, .fat_arrow, .plus_eq, .minus_eq, .star_eq, .slash_eq, .percent_eq, .amp_eq, .pipe_eq, .caret_eq, .shl_eq, .shr_eq => true,
        .plus, .minus, .star, .slash, .percent, .eq_eq, .not_eq, .lt, .le, .gt, .ge, .amp_amp, .pipe_pipe, .bang, .amp, .pipe, .caret, .tilde, .shl, .shr => true,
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
        return p == .keyword_if or p == .keyword_while or p == .keyword_switch or p == .keyword_for or p == .keyword_fn or p == .string_literal;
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

fn validImportPathChars(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (c >= 'a' and c <= 'z') continue;
        if (c >= 'A' and c <= 'Z') continue;
        if (c >= '0' and c <= '9') continue;
        if (c == '_' or c == '-' or c == '.' or c == '/') continue;
        return false;
    }
    return true;
}

fn validImportPathSegments(text: []const u8) bool {
    if (text.len == 0) return false;
    var it = std.mem.splitScalar(u8, text, '/');
    while (it.next()) |seg| {
        if (seg.len == 0) return false;
        if (std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return false;
    }
    return true;
}

fn tokensAdjacent(a: lexer.Token, b: lexer.Token) bool {
    return a.line == b.line and b.col == a.col + @as(u32, @intCast(a.lexeme.len));
}

fn validImportTokenRun(tokens: []const lexer.Token, start: usize, end: usize) bool {
    if (start >= end) return false;
    var j = start + 1;
    while (j < end) : (j += 1) {
        if (!tokensAdjacent(tokens[j - 1], tokens[j])) return false;
    }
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
    var prev_unary = false;
    var prev_line: u32 = 0;
    var fn_header = false;

    var i: usize = 0;
    while (i < tokens.items.len) : (i += 1) {
        const tok = tokens.items[i];
        if (tok.kind == .identifier and std.mem.eql(u8, tok.lexeme, "from") and (at_line_start or tok.line > prev_line)) {
            var code_end: usize = i;
            var has_import = false;
            var has_as = false;
            var j = i + 1;
            while (j < tokens.items.len and tokens.items[j].line == tok.line) : (j += 1) {
                const inner = tokens.items[j];
                if (inner.kind == .line_comment) break;
                if (inner.kind == .keyword_import) has_import = true;
                if (inner.kind == .keyword_as) has_as = true;
                code_end = j;
            }
            if (has_import or has_as) {
                var valid = i + 1 <= code_end;
                var mod_end: usize = i + 1;
                if (valid) {
                    mod_end = i + 2;
                    while (mod_end <= code_end and tokensAdjacent(tokens.items[mod_end - 1], tokens.items[mod_end])) : (mod_end += 1) {}
                }
                const mi = mod_end;
                valid = valid and mi <= code_end and tokens.items[mi].kind == .keyword_import;
                var file_start: usize = 0;
                var ai: usize = 0;
                if (valid) {
                    file_start = mi + 1;
                    valid = file_start <= code_end;
                }
                if (valid) {
                    ai = file_start + 1;
                    while (ai <= code_end and tokensAdjacent(tokens.items[ai - 1], tokens.items[ai])) : (ai += 1) {}
                    valid = ai <= code_end and tokens.items[ai].kind == .keyword_as and ai + 1 == code_end;
                }
                if (valid) {
                    const alias_tok = tokens.items[ai + 1];
                    valid = alias_tok.kind == .identifier and
                        !std.mem.eql(u8, alias_tok.lexeme, "self") and
                        !std.mem.eql(u8, alias_tok.lexeme, "from");
                }
                if (valid) {
                    var module_buf: std.ArrayList(u8) = .empty;
                    var file_buf: std.ArrayList(u8) = .empty;
                    for (tokens.items[i + 1 .. mi]) |t| try module_buf.appendSlice(allocator, t.lexeme);
                    for (tokens.items[file_start..ai]) |t| try file_buf.appendSlice(allocator, t.lexeme);
                    valid = validImportPathChars(module_buf.items) and validImportPathSegments(module_buf.items) and
                        validImportPathChars(file_buf.items) and validImportPathSegments(file_buf.items) and
                        !std.mem.endsWith(u8, file_buf.items, ".klang");
                }
                if (!valid) {
                    return .{ .diagnostic = .{
                        .line = tok.line,
                        .col = tok.col,
                        .message = "invalid from-import declaration; expected 'from <module> import <file> as <alias>'",
                    } };
                }
                if (!at_line_start) try buf.append(allocator, '\n');
                if (prev_line != 0 and tok.line > prev_line + 1) try buf.append(allocator, '\n');
                try appendIndent(allocator, &buf, depth);
                try buf.appendSlice(allocator, "from ");
                for (tokens.items[i + 1 .. mi]) |mt| try buf.appendSlice(allocator, mt.lexeme);
                try buf.appendSlice(allocator, " import ");
                for (tokens.items[file_start..ai]) |ft| try buf.appendSlice(allocator, ft.lexeme);
                try buf.appendSlice(allocator, " as ");
                try buf.appendSlice(allocator, tokens.items[ai + 1].lexeme);
                prev = .identifier;
                prev_unary = false;
                prev_line = tok.line;
                at_line_start = false;
                i = code_end;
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
                    var indent_level = depth;
                    if (prev) |pk| {
                        if (tok.line > prev_line and isWrapBreakToken(pk)) {
                            const source_level: usize = (tok.col - 1) / 4;
                            if (source_level > indent_level) indent_level = source_level;
                        }
                    }
                    try appendIndent(allocator, &buf, indent_level);
                    at_line_start = false;
                } else if (needsSpace(prev, tok.kind, prev_unary)) {
                    try buf.append(allocator, ' ');
                }
                try buf.appendSlice(allocator, tok.lexeme);
                const unary = (tok.kind == .minus or tok.kind == .bang or tok.kind == .tilde or tok.kind == .star or tok.kind == .amp) and (started_line or isUnaryContext(prev));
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

    const wrapped = try wrapLongLines(allocator, buf.items);
    return .{ .formatted = wrapped };
}

fn isWrapBreakToken(kind: lexer.TokenKind) bool {
    return switch (kind) {
        .comma, .plus, .minus, .star, .slash, .percent, .eq_eq, .not_eq, .lt, .le, .gt, .ge, .amp_amp, .pipe_pipe, .amp, .pipe, .shl, .shr => true,
        else => false,
    };
}

const WrapCandidate = struct {
    pos: usize,
    top_level: bool,
};

fn scanWrapCandidates(allocator: std.mem.Allocator, line: []const u8) ![]WrapCandidate {
    var list: std.ArrayList(WrapCandidate) = .empty;
    if (std.mem.indexOf(u8, line, "//") != null) return list.toOwnedSlice(allocator);
    var depth: i32 = 0;
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) {
        const c = line[i];
        if (in_string) {
            if (c == '\\') {
                i += 2;
                continue;
            }
            if (c == '"') in_string = false;
            i += 1;
            continue;
        }
        if (c == '"') {
            in_string = true;
            i += 1;
            continue;
        }
        if (c == '(' or c == '[' or c == '{') {
            depth += 1;
            i += 1;
            continue;
        }
        if (c == ')' or c == ']' or c == '}') {
            if (depth > 0) depth -= 1;
            i += 1;
            continue;
        }
        if (c == ',') {
            const pos = i + 1;
            if (pos < line.len and std.mem.trim(u8, line[pos..], " \t").len > 0) {
                try list.append(allocator, .{ .pos = pos, .top_level = depth == 0 });
            }
            i += 1;
            continue;
        }
        var op_len: usize = 0;
        const rest = line[i..];
        if (std.mem.startsWith(u8, rest, "==") or std.mem.startsWith(u8, rest, "!=") or
            std.mem.startsWith(u8, rest, "<=") or std.mem.startsWith(u8, rest, ">=") or
            std.mem.startsWith(u8, rest, "&&") or std.mem.startsWith(u8, rest, "||") or
            std.mem.startsWith(u8, rest, "<<") or std.mem.startsWith(u8, rest, ">>"))
        {
            op_len = 2;
        } else if (c == '+' or c == '-' or c == '*' or c == '/' or c == '%' or c == '<' or c == '>' or c == '&' or c == '|') {
            op_len = 1;
        }
        if (op_len > 0) {
            const left_space = i > 0 and line[i - 1] == ' ';
            const after_idx = i + op_len;
            const right_space = after_idx < line.len and line[after_idx] == ' ';
            if (left_space and right_space and after_idx < line.len) {
                const pos = after_idx;
                if (std.mem.trim(u8, line[pos..], " \t").len > 0) {
                    try list.append(allocator, .{ .pos = pos, .top_level = depth == 0 });
                }
            }
            i += op_len;
            continue;
        }
        i += 1;
    }
    return list.toOwnedSlice(allocator);
}

fn chooseWrapCandidate(candidates: []const WrapCandidate, line_len: usize) ?usize {
    var best_top_under: ?usize = null;
    var best_any_under: ?usize = null;
    var first_over_top: ?usize = null;
    var first_over_any: ?usize = null;
    for (candidates) |cand| {
        if (cand.pos >= line_len) continue;
        if (cand.pos <= 100) {
            if (cand.top_level) {
                if (best_top_under == null or cand.pos > best_top_under.?) best_top_under = cand.pos;
            }
            if (best_any_under == null or cand.pos > best_any_under.?) best_any_under = cand.pos;
        } else if (cand.pos > 100) {
            if (cand.top_level) {
                if (first_over_top == null or cand.pos < first_over_top.?) first_over_top = cand.pos;
            }
            if (first_over_any == null or cand.pos < first_over_any.?) first_over_any = cand.pos;
        }
    }
    if (best_top_under) |p| return p;
    if (best_any_under) |p| return p;
    if (first_over_top) |p| return p;
    return first_over_any;
}

fn wrapLongLines(allocator: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var start: usize = 0;
    while (start < text.len) {
        const nl = std.mem.indexOfScalarPos(u8, text, start, '\n');
        const raw_line = if (nl) |idx| text[start..idx] else text[start..];
        const line_end = if (nl) |idx| idx + 1 else text.len;
        if (raw_line.len > 0) {
            const trimmed = std.mem.trimStart(u8, raw_line, " ");
            if (!std.mem.startsWith(u8, trimmed, "from ") and raw_line.len > 100) {
                const lead = raw_line.len - trimmed.len;
                const cont_indent = lead + 4;
                var current: []const u8 = raw_line;
                while (current.len > 100) {
                    const candidates = try scanWrapCandidates(allocator, current);
                    const pos = chooseWrapCandidate(candidates, current.len) orelse break;
                    const left = std.mem.trimEnd(u8, current[0..pos], " \t");
                    const rest = std.mem.trimStart(u8, current[pos..], " \t");
                    if (rest.len == 0 or left.len == 0) break;
                    try out.appendSlice(allocator, left);
                    try out.append(allocator, '\n');
                    const next = try allocator.alloc(u8, cont_indent + rest.len);
                    @memset(next[0..cont_indent], ' ');
                    @memcpy(next[cont_indent..], rest);
                    current = next;
                }
                try out.appendSlice(allocator, current);
            } else {
                try out.appendSlice(allocator, raw_line);
            }
        }
        if (line_end > raw_line.len + start) try out.append(allocator, '\n');
        start = line_end;
    }
    return out.toOwnedSlice(allocator);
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

test "format generic function where constraint and if statement idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = "fn max(comptime T:type where T:Ordered,a:T,b:T)T{if(a.gt(b)){return a} return b}";
    const first = try format(a, source);
    const text = switch (first) {
        .formatted => |out| out,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expect(std.mem.indexOf(u8, text, "fn max(comptime T: type where T: Ordered, a: T, b: T) T {") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "if (a.gt(b)) {") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "return a") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "return b") != null);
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

test "format from-import lines idempotent" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source =
        \\from self   import  net/http   as http
        \\from   github.com/user1/http import client as client1 // trailing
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
        \\from self import net/http as http
        \\from github.com/user1/http import client as client1 // trailing
        \\fn main() void {
        \\}
        \\
    , text);
    const second = try format(a, text);
    switch (second) {
        .formatted => |out| try std.testing.expectEqualStrings(text, out),
        .diagnostic => return error.TestUnexpectedResult,
    }

    const keyword_paths =
        \\from   self   import   as   as   as_mod
        \\from self import import as imp_mod
        \\from self import for/1net as f
        \\from github.com/user1/as/import import as as as_mod
        \\
    ;
    const keyword_first = try format(a, keyword_paths);
    const keyword_text = switch (keyword_first) {
        .formatted => |out| out,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings(
        \\from self import as as as_mod
        \\from self import import as imp_mod
        \\from self import for/1net as f
        \\from github.com/user1/as/import import as as as_mod
        \\
    , keyword_text);
    const keyword_second = try format(a, keyword_text);
    switch (keyword_second) {
        .formatted => |out| try std.testing.expectEqualStrings(keyword_text, out),
        .diagnostic => return error.TestUnexpectedResult,
    }

    const malformed = try format(a, "from self import util\n");
    switch (malformed) {
        .formatted => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("invalid from-import declaration; expected 'from <module> import <file> as <alias>'", d.message),
    }
    const malformed_as = try format(a, "from self import util as\n");
    switch (malformed_as) {
        .formatted => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("invalid from-import declaration; expected 'from <module> import <file> as <alias>'", d.message),
    }
    const spaced_path = try format(a, "from self import net /http as http\n");
    switch (spaced_path) {
        .formatted => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("invalid from-import declaration; expected 'from <module> import <file> as <alias>'", d.message),
    }
    const normal_from_ident = try format(a, "fn main() void {\n    from = 1\n}\n");
    switch (normal_from_ident) {
        .formatted => |out| try std.testing.expectEqualStrings("fn main() void {\n    from = 1\n}\n", out),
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
        \\const v:i32=switch(r){.ok as x => x,.err as e => 0}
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
        \\        .ok as x => x, .err as e => 0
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

test "format wraps lines to 100 columns idempotently" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const long_line =
        \\fn main() void {
        \\    std.io.println(compute(alpha, beta, gamma, delta, epsilon, zeta, eta, theta, iota, kappa, lambda, mu))
        \\}
        \\
    ;
    const res = try format(a, long_line);
    const out = switch (res) {
        .formatted => |o| o,
        .diagnostic => return error.TestUnexpectedResult,
    };
    try std.testing.expect(out.len > long_line.len);
    try std.testing.expect(std.mem.indexOf(u8, out, "\n        ") != null);
    var lines = std.mem.splitScalar(u8, out, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " "), "std.io.println")) {
            try std.testing.expect(line.len <= 100);
        }
    }
    const again = try format(a, out);
    switch (again) {
        .formatted => |o| try std.testing.expectEqualStrings(out, o),
        .diagnostic => return error.TestUnexpectedResult,
    }
}
