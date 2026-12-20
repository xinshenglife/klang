const std = @import("std");

pub const TokenKind = enum {
    keyword_fn,
    identifier,
    string_literal,
    line_comment,
    l_paren,
    r_paren,
    l_brace,
    r_brace,
    dot,
    comma,
    colon,
    semicolon,
    eof,
};

pub const Token = struct {
    kind: TokenKind,
    lexeme: []const u8,
    line: u32,
    col: u32,
};

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
};

pub const NextResult = union(enum) {
    token: Token,
    diagnostic: Diagnostic,
};

pub const Lexer = struct {
    source: []const u8,
    pos: usize = 0,
    line: u32 = 1,
    col: u32 = 1,

    pub fn init(source: []const u8) Lexer {
        return .{ .source = source };
    }

    fn advance(self: *Lexer) void {
        const c = self.source[self.pos];
        self.pos += 1;
        if (c == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
    }

    fn skipWhitespace(self: *Lexer) void {
        while (self.pos < self.source.len) {
            switch (self.source[self.pos]) {
                ' ', '\t', '\r', '\n' => self.advance(),
                else => return,
            }
        }
    }

    fn isIdentStart(c: u8) bool {
        return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
    }

    fn isIdentContinue(c: u8) bool {
        return isIdentStart(c) or (c >= '0' and c <= '9');
    }

    fn single(self: *Lexer, kind: TokenKind, start_pos: usize, line: u32, col: u32) NextResult {
        return .{ .token = .{
            .kind = kind,
            .lexeme = self.source[start_pos..self.pos],
            .line = line,
            .col = col,
        } };
    }

    fn scanString(self: *Lexer, start_pos: usize, start_line: u32, start_col: u32) NextResult {
        self.advance();
        while (self.pos < self.source.len) {
            const c = self.source[self.pos];
            if (c == '"') {
                self.advance();
                return .{ .token = .{
                    .kind = .string_literal,
                    .lexeme = self.source[start_pos..self.pos],
                    .line = start_line,
                    .col = start_col,
                } };
            }
            if (c == '\n') {
                return .{ .diagnostic = .{
                    .line = start_line,
                    .col = start_col,
                    .message = "unterminated string literal",
                } };
            }
            if (c == '\\') {
                const esc_line = self.line;
                const esc_col = self.col;
                self.advance();
                if (self.pos >= self.source.len) break;
                const e = self.source[self.pos];
                switch (e) {
                    'n', 'r', 't', '\\', '"', '0' => self.advance(),
                    else => return .{ .diagnostic = .{
                        .line = esc_line,
                        .col = esc_col,
                        .message = "invalid escape sequence in string literal",
                    } },
                }
            } else {
                self.advance();
            }
        }
        return .{ .diagnostic = .{
            .line = start_line,
            .col = start_col,
            .message = "unterminated string literal",
        } };
    }

    pub fn next(self: *Lexer) NextResult {
        self.skipWhitespace();
        if (self.pos >= self.source.len) {
            return .{ .token = .{ .kind = .eof, .lexeme = "", .line = self.line, .col = self.col } };
        }
        const start_pos = self.pos;
        const start_line = self.line;
        const start_col = self.col;
        const c = self.source[self.pos];
        switch (c) {
            '(' => {
                self.advance();
                return self.single(.l_paren, start_pos, start_line, start_col);
            },
            ')' => {
                self.advance();
                return self.single(.r_paren, start_pos, start_line, start_col);
            },
            '{' => {
                self.advance();
                return self.single(.l_brace, start_pos, start_line, start_col);
            },
            '}' => {
                self.advance();
                return self.single(.r_brace, start_pos, start_line, start_col);
            },
            '.' => {
                self.advance();
                return self.single(.dot, start_pos, start_line, start_col);
            },
            ',' => {
                self.advance();
                return self.single(.comma, start_pos, start_line, start_col);
            },
            ':' => {
                self.advance();
                return self.single(.colon, start_pos, start_line, start_col);
            },
            ';' => {
                self.advance();
                return self.single(.semicolon, start_pos, start_line, start_col);
            },
            '"' => return self.scanString(start_pos, start_line, start_col),
            '/' => {
                if (self.pos + 1 < self.source.len and self.source[self.pos + 1] == '/') {
                    while (self.pos < self.source.len and self.source[self.pos] != '\n') {
                        self.advance();
                    }
                    return self.single(.line_comment, start_pos, start_line, start_col);
                }
                self.advance();
                return .{ .diagnostic = .{
                    .line = start_line,
                    .col = start_col,
                    .message = "unexpected character '/'",
                } };
            },
            else => {
                if (isIdentStart(c)) {
                    while (self.pos < self.source.len and isIdentContinue(self.source[self.pos])) {
                        self.advance();
                    }
                    const lexeme = self.source[start_pos..self.pos];
                    const kind: TokenKind = if (std.mem.eql(u8, lexeme, "fn")) .keyword_fn else .identifier;
                    return .{ .token = .{ .kind = kind, .lexeme = lexeme, .line = start_line, .col = start_col } };
                }
                self.advance();
                return .{ .diagnostic = .{
                    .line = start_line,
                    .col = start_col,
                    .message = "unexpected character",
                } };
            },
        }
    }
};

pub fn decodeString(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    std.debug.assert(raw.len >= 2 and raw[0] == '"' and raw[raw.len - 1] == '"');
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 1;
    while (i < raw.len - 1) : (i += 1) {
        if (raw[i] == '\\') {
            i += 1;
            const b: u8 = switch (raw[i]) {
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                '\\' => '\\',
                '"' => '"',
                '0' => 0,
                else => return error.InvalidEscape,
            };
            try out.append(allocator, b);
        } else {
            try out.append(allocator, raw[i]);
        }
    }
    return out.toOwnedSlice(allocator);
}

test "lex hello world program" {
    const source =
        \\fn main() void {
        \\    std.io.println("Hello, klang!")
        \\}
        \\
    ;
    var lex = Lexer.init(source);
    const expected = [_]struct { kind: TokenKind, lexeme: []const u8 }{
        .{ .kind = .keyword_fn, .lexeme = "fn" },
        .{ .kind = .identifier, .lexeme = "main" },
        .{ .kind = .l_paren, .lexeme = "(" },
        .{ .kind = .r_paren, .lexeme = ")" },
        .{ .kind = .identifier, .lexeme = "void" },
        .{ .kind = .l_brace, .lexeme = "{" },
        .{ .kind = .identifier, .lexeme = "std" },
        .{ .kind = .dot, .lexeme = "." },
        .{ .kind = .identifier, .lexeme = "io" },
        .{ .kind = .dot, .lexeme = "." },
        .{ .kind = .identifier, .lexeme = "println" },
        .{ .kind = .l_paren, .lexeme = "(" },
        .{ .kind = .string_literal, .lexeme = "\"Hello, klang!\"" },
        .{ .kind = .r_paren, .lexeme = ")" },
        .{ .kind = .r_brace, .lexeme = "}" },
        .{ .kind = .eof, .lexeme = "" },
    };
    for (expected) |exp| {
        switch (lex.next()) {
            .token => |tok| {
                try std.testing.expectEqual(exp.kind, tok.kind);
                try std.testing.expectEqualStrings(exp.lexeme, tok.lexeme);
            },
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
}

test "lex comments and semicolon" {
    var lex = Lexer.init("// note\n; fn");
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.line_comment, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.semicolon, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.keyword_fn, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "lex string escape diagnostics" {
    var lex = Lexer.init("\"bad \\q escape\"");
    switch (lex.next()) {
        .token => return error.TestUnexpectedResult,
        .diagnostic => |d| {
            try std.testing.expectEqualStrings("invalid escape sequence in string literal", d.message);
            try std.testing.expectEqual(@as(u32, 1), d.line);
            try std.testing.expectEqual(@as(u32, 6), d.col);
        },
    }

    var unterminated = Lexer.init("\"abc");
    switch (unterminated.next()) {
        .token => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("unterminated string literal", d.message),
    }
}

test "decode string escapes" {
    const allocator = std.testing.allocator;
    const decoded = try decodeString(allocator, "\"a\\nb\\t\\\"\\\\\\0\"");
    defer allocator.free(decoded);
    try std.testing.expectEqualSlices(u8, "a\nb\t\"\\\x00", decoded);
}
