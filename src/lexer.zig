const std = @import("std");

pub const TokenKind = enum {
    keyword_fn,
    keyword_const,
    keyword_var,
    keyword_return,
    keyword_if,
    keyword_else,
    keyword_while,
    keyword_defer,
    keyword_true,
    keyword_false,
    keyword_struct,
    keyword_error,
    keyword_switch,
    keyword_for,
    keyword_as,
    keyword_break,
    keyword_continue,
    keyword_interface,
    keyword_comptime,
    keyword_where,
    keyword_pub,
    keyword_import,
    keyword_extern,
    keyword_enum,
    keyword_union,
    keyword_thread_local,
    keyword_unreachable,
    keyword_test,
    identifier,
    int_literal,
    float_literal,
    string_literal,
    line_comment,
    l_paren,
    r_paren,
    l_brace,
    r_brace,
    l_bracket,
    r_bracket,
    dot,
    dot_dot,
    dot_dot_dot,
    comma,
    colon,
    semicolon,
    plus,
    minus,
    star,
    slash,
    percent,
    eq_eq,
    not_eq,
    lt,
    le,
    gt,
    ge,
    amp_amp,
    amp,
    amp_eq,
    pipe_pipe,
    pipe,
    pipe_eq,
    caret,
    caret_eq,
    tilde,
    shl,
    shl_eq,
    shr,
    shr_eq,
    bang,
    eq,
    fat_arrow,
    plus_eq,
    minus_eq,
    star_eq,
    slash_eq,
    percent_eq,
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

fn keywordKind(lexeme: []const u8) ?TokenKind {
    const table = .{
        .{ "fn", TokenKind.keyword_fn },
        .{ "const", TokenKind.keyword_const },
        .{ "var", TokenKind.keyword_var },
        .{ "return", TokenKind.keyword_return },
        .{ "if", TokenKind.keyword_if },
        .{ "else", TokenKind.keyword_else },
        .{ "while", TokenKind.keyword_while },
        .{ "defer", TokenKind.keyword_defer },
        .{ "true", TokenKind.keyword_true },
        .{ "false", TokenKind.keyword_false },
        .{ "struct", TokenKind.keyword_struct },
        .{ "error", TokenKind.keyword_error },
        .{ "switch", TokenKind.keyword_switch },
        .{ "for", TokenKind.keyword_for },
        .{ "as", TokenKind.keyword_as },
        .{ "break", TokenKind.keyword_break },
        .{ "continue", TokenKind.keyword_continue },
        .{ "interface", TokenKind.keyword_interface },
        .{ "comptime", TokenKind.keyword_comptime },
        .{ "where", TokenKind.keyword_where },
        .{ "pub", TokenKind.keyword_pub },
        .{ "extern", TokenKind.keyword_extern },
        .{ "import", TokenKind.keyword_import },
        .{ "enum", TokenKind.keyword_enum },
        .{ "union", TokenKind.keyword_union },
        .{ "thread_local", TokenKind.keyword_thread_local },
        .{ "unreachable", TokenKind.keyword_unreachable },
        .{ "test", TokenKind.keyword_test },
    };
    inline for (table) |entry| {
        if (std.mem.eql(u8, lexeme, entry[0])) return entry[1];
    }
    return null;
}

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

    fn isDigit(c: u8) bool {
        return c >= '0' and c <= '9';
    }

    fn isHexDigit(c: u8) bool {
        return isDigit(c) or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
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

    fn scanNumber(self: *Lexer, start_pos: usize, start_line: u32, start_col: u32) NextResult {
        var valid_digits: ?*const fn (u8) bool = isDigit;
        var is_float = false;
        if (self.source[self.pos] == '0' and self.pos + 1 < self.source.len) {
            const next_ch = self.source[self.pos + 1];
            if (next_ch == 'x' or next_ch == 'X') {
                valid_digits = isHexDigit;
                self.advance();
                self.advance();
            } else if (next_ch == 'b' or next_ch == 'B') {
                valid_digits = isBinaryDigit;
                self.advance();
                self.advance();
            }
        }
        var digits: usize = 0;
        while (self.pos < self.source.len) {
            const c = self.source[self.pos];
            if (c == '_') {
                self.advance();
                continue;
            }
            if (valid_digits.?(c)) {
                digits += 1;
                self.advance();
                continue;
            }
            if (valid_digits == isDigit and c == '.' and self.pos + 1 < self.source.len and isDigit(self.source[self.pos + 1])) {
                is_float = true;
                self.advance();
                var frac_digits: usize = 0;
                while (self.pos < self.source.len) {
                    const fc = self.source[self.pos];
                    if (fc == '_') {
                        self.advance();
                        continue;
                    }
                    if (isDigit(fc)) {
                        frac_digits += 1;
                        self.advance();
                        continue;
                    }
                    break;
                }
                if (frac_digits == 0) {
                    return .{ .diagnostic = .{
                        .line = start_line,
                        .col = start_col,
                        .message = "invalid float literal",
                    } };
                }
                continue;
            }
            if (valid_digits == isDigit and is_float and (c == 'e' or c == 'E')) {
                is_float = true;
                self.advance();
                if (self.pos < self.source.len and (self.source[self.pos] == '+' or self.source[self.pos] == '-')) {
                    self.advance();
                }
                var exp_digits: usize = 0;
                while (self.pos < self.source.len) {
                    const ec = self.source[self.pos];
                    if (ec == '_') {
                        self.advance();
                        continue;
                    }
                    if (isDigit(ec)) {
                        exp_digits += 1;
                        self.advance();
                        continue;
                    }
                    break;
                }
                if (exp_digits == 0) {
                    return .{ .diagnostic = .{
                        .line = start_line,
                        .col = start_col,
                        .message = "invalid float literal",
                    } };
                }
                continue;
            }
            if (valid_digits == isDigit and !is_float and (c == 'e' or c == 'E')) {
                return .{ .diagnostic = .{
                    .line = start_line,
                    .col = start_col,
                    .message = "invalid float literal",
                } };
            }
            if (isIdentStart(c) and valid_digits == isDigit and !is_float and digits > 0) {
                // Unquoted module and file paths may contain digit-prefixed segments
                // such as github.com/1user/for. Lex those as identifiers.
                while (self.pos < self.source.len and isIdentContinue(self.source[self.pos])) {
                    self.advance();
                }
                return self.single(.identifier, start_pos, start_line, start_col);
            }
            if (isIdentStart(c) or isDigit(c)) {
                return .{ .diagnostic = .{
                    .line = start_line,
                    .col = start_col,
                    .message = if (is_float) "invalid float literal" else "invalid integer literal",
                } };
            }
            break;
        }
        if (digits == 0) {
            return .{ .diagnostic = .{
                .line = start_line,
                .col = start_col,
                .message = if (is_float) "invalid float literal" else "invalid integer literal",
            } };
        }
        return self.single(if (is_float) .float_literal else .int_literal, start_pos, start_line, start_col);
    }

    fn isBinaryDigit(c: u8) bool {
        return c == '0' or c == '1';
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
        const next_c: u8 = if (self.pos + 1 < self.source.len) self.source[self.pos + 1] else 0;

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
            '[' => {
                self.advance();
                return self.single(.l_bracket, start_pos, start_line, start_col);
            },
            ']' => {
                self.advance();
                return self.single(.r_bracket, start_pos, start_line, start_col);
            },
            '.' => {
                self.advance();
                if (self.pos < self.source.len and self.source[self.pos] == '.') {
                    self.advance();
                    if (self.pos < self.source.len and self.source[self.pos] == '.') {
                        self.advance();
                        return self.single(.dot_dot_dot, start_pos, start_line, start_col);
                    }
                    return self.single(.dot_dot, start_pos, start_line, start_col);
                }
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
            '+' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.plus_eq, start_pos, start_line, start_col);
                }
                return self.single(.plus, start_pos, start_line, start_col);
            },
            '-' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.minus_eq, start_pos, start_line, start_col);
                }
                return self.single(.minus, start_pos, start_line, start_col);
            },
            '*' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.star_eq, start_pos, start_line, start_col);
                }
                return self.single(.star, start_pos, start_line, start_col);
            },
            '/' => {
                if (next_c == '/') {
                    while (self.pos < self.source.len and self.source[self.pos] != '\n') {
                        self.advance();
                    }
                    return self.single(.line_comment, start_pos, start_line, start_col);
                }
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.slash_eq, start_pos, start_line, start_col);
                }
                return self.single(.slash, start_pos, start_line, start_col);
            },
            '%' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.percent_eq, start_pos, start_line, start_col);
                }
                return self.single(.percent, start_pos, start_line, start_col);
            },
            '=' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.eq_eq, start_pos, start_line, start_col);
                }
                if (next_c == '>') {
                    self.advance();
                    return self.single(.fat_arrow, start_pos, start_line, start_col);
                }
                return self.single(.eq, start_pos, start_line, start_col);
            },
            '!' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.not_eq, start_pos, start_line, start_col);
                }
                return self.single(.bang, start_pos, start_line, start_col);
            },
            '<' => {
                self.advance();
                if (next_c == '<') {
                    self.advance();
                    if (self.pos < self.source.len and self.source[self.pos] == '=') {
                        self.advance();
                        return self.single(.shl_eq, start_pos, start_line, start_col);
                    }
                    return self.single(.shl, start_pos, start_line, start_col);
                }
                if (next_c == '=') {
                    self.advance();
                    return self.single(.le, start_pos, start_line, start_col);
                }
                return self.single(.lt, start_pos, start_line, start_col);
            },
            '>' => {
                self.advance();
                if (next_c == '>') {
                    self.advance();
                    if (self.pos < self.source.len and self.source[self.pos] == '=') {
                        self.advance();
                        return self.single(.shr_eq, start_pos, start_line, start_col);
                    }
                    return self.single(.shr, start_pos, start_line, start_col);
                }
                if (next_c == '=') {
                    self.advance();
                    return self.single(.ge, start_pos, start_line, start_col);
                }
                return self.single(.gt, start_pos, start_line, start_col);
            },
            '&' => {
                self.advance();
                if (next_c == '&') {
                    self.advance();
                    return self.single(.amp_amp, start_pos, start_line, start_col);
                }
                if (next_c == '=') {
                    self.advance();
                    return self.single(.amp_eq, start_pos, start_line, start_col);
                }
                return self.single(.amp, start_pos, start_line, start_col);
            },
            '|' => {
                self.advance();
                if (next_c == '|') {
                    self.advance();
                    return self.single(.pipe_pipe, start_pos, start_line, start_col);
                }
                if (next_c == '=') {
                    self.advance();
                    return self.single(.pipe_eq, start_pos, start_line, start_col);
                }
                return self.single(.pipe, start_pos, start_line, start_col);
            },
            '^' => {
                self.advance();
                if (next_c == '=') {
                    self.advance();
                    return self.single(.caret_eq, start_pos, start_line, start_col);
                }
                return self.single(.caret, start_pos, start_line, start_col);
            },
            '~' => {
                self.advance();
                return self.single(.tilde, start_pos, start_line, start_col);
            },
            '"' => return self.scanString(start_pos, start_line, start_col),
            else => {
                if (isDigit(c)) {
                    return self.scanNumber(start_pos, start_line, start_col);
                }
                if (isIdentStart(c)) {
                    while (self.pos < self.source.len and isIdentContinue(self.source[self.pos])) {
                        self.advance();
                    }
                    const lexeme = self.source[start_pos..self.pos];
                    const kind: TokenKind = keywordKind(lexeme) orelse .identifier;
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

pub fn parseIntLiteral(raw: []const u8) !u128 {
    var buf: [128]u8 = undefined;
    var n: usize = 0;
    var base: u8 = 10;
    var i: usize = 0;
    if (raw.len > 2 and raw[0] == '0' and (raw[1] == 'x' or raw[1] == 'X')) {
        base = 16;
        i = 2;
    } else if (raw.len > 2 and raw[0] == '0' and (raw[1] == 'b' or raw[1] == 'B')) {
        base = 2;
        i = 2;
    }
    while (i < raw.len) : (i += 1) {
        if (raw[i] == '_') continue;
        if (n >= buf.len) return error.Overflow;
        buf[n] = raw[i];
        n += 1;
    }
    if (n == 0) return error.InvalidCharacter;
    return std.fmt.parseInt(u128, buf[0..n], base);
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

test "lex operators keywords and numbers" {
    var lex = Lexer.init("var x: i32 = 0x1F + 0b101 - 3_000; if (x >= 2 && !false) x += 1");
    const expected = [_]TokenKind{
        .keyword_var,   .identifier,  .colon,      .identifier,  .eq,          .int_literal,
        .plus,          .int_literal, .minus,      .int_literal, .semicolon,   .keyword_if,
        .l_paren,       .identifier,  .ge,         .int_literal, .amp_amp,     .bang,
        .keyword_false, .r_paren,     .identifier, .plus_eq,     .int_literal,
    };
    for (expected) |kind| {
        switch (lex.next()) {
            .token => |tok| try std.testing.expectEqual(kind, tok.kind),
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
}

test "lex bitwise shift and compound operators" {
    var lex = Lexer.init("~ ^ << >> <<= >>= &= |= ^= & | < >");
    const expected = [_]TokenKind{
        .tilde,
        .caret,
        .shl,
        .shr,
        .shl_eq,
        .shr_eq,
        .amp_eq,
        .pipe_eq,
        .caret_eq,
        .amp,
        .pipe,
        .lt,
        .gt,
    };
    for (expected) |kind| {
        switch (lex.next()) {
            .token => |tok| try std.testing.expectEqual(kind, tok.kind),
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.eof, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "lex thread_local keyword" {
    var lex = Lexer.init("thread_local identifier");
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.keyword_thread_local, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.identifier, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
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

test "lex invalid integer literal" {
    var lex = Lexer.init("0xZZ");
    switch (lex.next()) {
        .token => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("invalid integer literal", d.message),
    }
}

test "lex float literals and range dots" {
    var lex = Lexer.init("1.5 1_000.25 1.0e3 2.5e-2 1..2");
    const expected = [_]struct { kind: TokenKind, lexeme: []const u8 }{
        .{ .kind = .float_literal, .lexeme = "1.5" },
        .{ .kind = .float_literal, .lexeme = "1_000.25" },
        .{ .kind = .float_literal, .lexeme = "1.0e3" },
        .{ .kind = .float_literal, .lexeme = "2.5e-2" },
        .{ .kind = .int_literal, .lexeme = "1" },
        .{ .kind = .dot_dot, .lexeme = ".." },
        .{ .kind = .int_literal, .lexeme = "2" },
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

test "lex invalid float literals" {
    var lex = Lexer.init("1e");
    switch (lex.next()) {
        .token => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("invalid float literal", d.message),
    }
    var bad = Lexer.init("1.5abc");
    switch (bad.next()) {
        .token => return error.TestUnexpectedResult,
        .diagnostic => |d| try std.testing.expectEqualStrings("invalid float literal", d.message),
    }
}

test "decode string escapes" {
    const allocator = std.testing.allocator;
    const decoded = try decodeString(allocator, "\"a\\nb\\t\\\"\\\\\\0\"");
    defer allocator.free(decoded);
    try std.testing.expectEqualSlices(u8, "a\nb\t\"\\\x00", decoded);
}

test "parse integer literals" {
    try std.testing.expectEqual(@as(u128, 42), try parseIntLiteral("42"));
    try std.testing.expectEqual(@as(u128, 31), try parseIntLiteral("0x1F"));
    try std.testing.expectEqual(@as(u128, 5), try parseIntLiteral("0b101"));
    try std.testing.expectEqual(@as(u128, 3000), try parseIntLiteral("3_000"));
    try std.testing.expectError(error.Overflow, parseIntLiteral("999999999999999999999999999999999999999999"));
}

test "lex milestone 3 tokens" {
    var lex = Lexer.init("struct error switch for as break continue => .. ... & | *");
    const expected = [_]TokenKind{
        .keyword_struct, .keyword_error, .keyword_switch,   .keyword_for,
        .keyword_as,     .keyword_break, .keyword_continue, .fat_arrow,
        .dot_dot,        .dot_dot_dot,   .amp,              .pipe,
        .star,
    };
    for (expected) |kind| {
        switch (lex.next()) {
            .token => |tok| try std.testing.expectEqual(kind, tok.kind),
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
}

test "lex interface keyword" {
    var lex = Lexer.init("interface Reader");
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.keyword_interface, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
    switch (lex.next()) {
        .token => |tok| try std.testing.expectEqual(TokenKind.identifier, tok.kind),
        .diagnostic => return error.TestUnexpectedResult,
    }
}

test "lex comptime and where keywords" {
    var lex = Lexer.init("comptime T: type where T: Ordered");
    const expected = [_]TokenKind{
        .keyword_comptime, .identifier, .colon,      .identifier, .keyword_where,
        .identifier,       .colon,      .identifier,
    };
    for (expected) |kind| {
        switch (lex.next()) {
            .token => |tok| try std.testing.expectEqual(kind, tok.kind),
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
}

test "lex pub keyword" {
    var lex = Lexer.init("pub fn helper() void {}");
    const expected = [_]TokenKind{ .keyword_pub, .keyword_fn, .identifier };
    for (expected) |kind| {
        switch (lex.next()) {
            .token => |tok| try std.testing.expectEqual(kind, tok.kind),
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
}

test "lex from-import tokens and digit-leading identifier" {
    var lex = Lexer.init("from self import for/1user as u");
    const expected = [_]TokenKind{ .identifier, .identifier, .keyword_import, .keyword_for, .slash, .identifier, .keyword_as, .identifier };
    for (expected) |kind| {
        switch (lex.next()) {
            .token => |tok| try std.testing.expectEqual(kind, tok.kind),
            .diagnostic => return error.TestUnexpectedResult,
        }
    }
}
