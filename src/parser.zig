const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");

pub const Diagnostic = lexer.Diagnostic;

pub const Parser = struct {
    allocator: std.mem.Allocator,
    lexer: lexer.Lexer,
    peeked: ?lexer.Token = null,
    diagnostic: ?Diagnostic = null,

    pub fn init(allocator: std.mem.Allocator, source: []const u8) Parser {
        return .{ .allocator = allocator, .lexer = lexer.Lexer.init(source) };
    }

    fn fail(self: *Parser, line: u32, col: u32, message: []const u8) error{Syntax} {
        self.diagnostic = .{ .line = line, .col = col, .message = message };
        return error.Syntax;
    }

    fn nextToken(self: *Parser) error{ Syntax, OutOfMemory }!lexer.Token {
        if (self.peeked) |tok| {
            self.peeked = null;
            return tok;
        }
        while (true) {
            switch (self.lexer.next()) {
                .diagnostic => |d| {
                    self.diagnostic = d;
                    return error.Syntax;
                },
                .token => |tok| {
                    if (tok.kind == .line_comment) continue;
                    return tok;
                },
            }
        }
    }

    fn peek(self: *Parser) error{ Syntax, OutOfMemory }!lexer.Token {
        if (self.peeked) |tok| return tok;
        const tok = try self.nextToken();
        self.peeked = tok;
        return tok;
    }

    fn expect(self: *Parser, kind: lexer.TokenKind, message: []const u8) error{ Syntax, OutOfMemory }!lexer.Token {
        const tok = try self.nextToken();
        if (tok.kind != kind) {
            if (tok.kind == .semicolon) return self.fail(tok.line, tok.col, "semicolons are not allowed in klang");
            return self.fail(tok.line, tok.col, message);
        }
        return tok;
    }

    pub fn parse(self: *Parser) error{ Syntax, OutOfMemory }!ast.Program {
        var funcs: std.ArrayList(ast.Func) = .empty;
        errdefer funcs.deinit(self.allocator);
        while (true) {
            const tok = try self.peek();
            if (tok.kind == .eof) break;
            if (tok.kind != .keyword_fn) {
                if (tok.kind == .semicolon) return self.fail(tok.line, tok.col, "semicolons are not allowed in klang");
                return self.fail(tok.line, tok.col, "expected 'fn' at top level");
            }
            try funcs.append(self.allocator, try self.parseFunc());
        }
        return .{ .funcs = try funcs.toOwnedSlice(self.allocator) };
    }

    fn parseFunc(self: *Parser) error{ Syntax, OutOfMemory }!ast.Func {
        const fn_tok = try self.expect(.keyword_fn, "expected 'fn'");
        const name_tok = try self.expect(.identifier, "expected function name");
        _ = try self.expect(.l_paren, "expected '(' after function name");
        _ = try self.expect(.r_paren, "expected ')' (milestone 1 functions take no parameters)");
        const ret_tok = try self.expect(.identifier, "expected return type");
        _ = try self.expect(.l_brace, "expected '{' before function body");
        var body: std.ArrayList(ast.Stmt) = .empty;
        errdefer body.deinit(self.allocator);
        while (true) {
            const tok = try self.peek();
            if (tok.kind == .r_brace) {
                _ = try self.nextToken();
                break;
            }
            if (tok.kind == .eof) return self.fail(fn_tok.line, fn_tok.col, "unterminated function body: expected '}'");
            try body.append(self.allocator, try self.parseStmt());
        }
        return .{
            .name = name_tok.lexeme,
            .return_type = ret_tok.lexeme,
            .body = try body.toOwnedSlice(self.allocator),
            .loc = .{ .line = fn_tok.line, .col = fn_tok.col },
        };
    }

    fn parseStmt(self: *Parser) error{ Syntax, OutOfMemory }!ast.Stmt {
        const first = try self.nextToken();
        if (first.kind == .semicolon) return self.fail(first.line, first.col, "semicolons are not allowed in klang");
        if (first.kind != .identifier) return self.fail(first.line, first.col, "expected statement starting with an identifier");
        var path: std.ArrayList([]const u8) = .empty;
        errdefer path.deinit(self.allocator);
        try path.append(self.allocator, first.lexeme);
        while (true) {
            const tok = try self.peek();
            if (tok.kind != .dot) break;
            _ = try self.nextToken();
            const seg = try self.expect(.identifier, "expected identifier after '.'");
            try path.append(self.allocator, seg.lexeme);
        }
        _ = try self.expect(.l_paren, "expected '(' after call path");
        const arg_tok = try self.expect(.string_literal, "expected string literal argument");
        _ = try self.expect(.r_paren, "expected ')' after string literal");
        const after = try self.peek();
        if (after.kind == .semicolon) return self.fail(after.line, after.col, "semicolons are not allowed in klang");
        return .{ .call = .{
            .path = try path.toOwnedSlice(self.allocator),
            .arg_raw = arg_tok.lexeme,
            .loc = .{ .line = first.line, .col = first.col },
        } };
    }
};

test "parse hello world program" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = Parser.init(a, "fn main() void {\n    std.io.println(\"Hello, klang!\")\n}\n");
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 1), program.funcs.len);
    try std.testing.expectEqualStrings("main", program.funcs[0].name);
    try std.testing.expectEqualStrings("void", program.funcs[0].return_type);
    try std.testing.expectEqual(@as(usize, 1), program.funcs[0].body.len);
    const call = program.funcs[0].body[0].call;
    try std.testing.expectEqual(@as(usize, 3), call.path.len);
    try std.testing.expectEqualStrings("std", call.path[0]);
    try std.testing.expectEqualStrings("io", call.path[1]);
    try std.testing.expectEqualStrings("println", call.path[2]);
    try std.testing.expectEqualStrings("\"Hello, klang!\"", call.arg_raw);
    try std.testing.expectEqual(@as(u32, 2), call.loc.line);
    try std.testing.expectEqual(@as(u32, 5), call.loc.col);
}

test "parse rejects semicolon" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var p = Parser.init(arena.allocator(), "fn main() void {\n    std.io.println(\"x\");\n}\n");
    try std.testing.expectError(error.Syntax, p.parse());
    try std.testing.expectEqualStrings("semicolons are not allowed in klang", p.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 2), p.diagnostic.?.line);
    try std.testing.expectEqual(@as(u32, 24), p.diagnostic.?.col);
}

test "parse rejects unterminated body" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var p = Parser.init(arena.allocator(), "fn main() void {\n");
    try std.testing.expectError(error.Syntax, p.parse());
    try std.testing.expectEqualStrings("unterminated function body: expected '}'", p.diagnostic.?.message);
}
