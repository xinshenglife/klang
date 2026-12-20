const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");

pub const Diagnostic = lexer.Diagnostic;

pub const Parser = struct {
    allocator: std.mem.Allocator,
    source: []const u8,
    tokens: []const lexer.Token = &.{},
    pos: usize = 0,
    diagnostic: ?Diagnostic = null,

    pub fn init(allocator: std.mem.Allocator, source: []const u8) Parser {
        return .{ .allocator = allocator, .source = source };
    }

    fn fail(self: *Parser, loc: ast.Loc, message: []const u8) error{Syntax} {
        self.diagnostic = .{ .line = loc.line, .col = loc.col, .message = message };
        return error.Syntax;
    }

    fn lexAll(self: *Parser) error{ Syntax, OutOfMemory }!void {
        var list: std.ArrayList(lexer.Token) = .empty;
        var lex = lexer.Lexer.init(self.source);
        while (true) {
            switch (lex.next()) {
                .diagnostic => |d| {
                    self.diagnostic = d;
                    return error.Syntax;
                },
                .token => |tok| {
                    if (tok.kind == .line_comment) continue;
                    try list.append(self.allocator, tok);
                    if (tok.kind == .eof) break;
                },
            }
        }
        self.tokens = try list.toOwnedSlice(self.allocator);
    }

    fn peek(self: *Parser) lexer.Token {
        return self.tokens[self.pos];
    }

    fn peekAt(self: *Parser, offset: usize) lexer.Token {
        const idx = @min(self.pos + offset, self.tokens.len - 1);
        return self.tokens[idx];
    }

    fn nextToken(self: *Parser) lexer.Token {
        const tok = self.tokens[self.pos];
        if (tok.kind != .eof) self.pos += 1;
        return tok;
    }

    fn expect(self: *Parser, kind: lexer.TokenKind, message: []const u8) error{Syntax}!lexer.Token {
        const tok = self.nextToken();
        if (tok.kind != kind) {
            if (tok.kind == .semicolon) return self.fail(.{ .line = tok.line, .col = tok.col }, "semicolons are not allowed in klang");
            return self.fail(.{ .line = tok.line, .col = tok.col }, message);
        }
        return tok;
    }

    fn checkNoSemicolon(self: *Parser) error{Syntax}!void {
        const tok = self.peek();
        if (tok.kind == .semicolon) {
            return self.fail(.{ .line = tok.line, .col = tok.col }, "semicolons are not allowed in klang");
        }
    }

    fn makeExpr(self: *Parser, loc: ast.Loc, kind: ast.Expr.Kind) error{OutOfMemory}!*ast.Expr {
        const e = try self.allocator.create(ast.Expr);
        e.* = .{ .loc = loc, .kind = kind };
        return e;
    }

    fn makeStmt(self: *Parser, loc: ast.Loc, kind: ast.Stmt.Kind) error{OutOfMemory}!*ast.Stmt {
        const s = try self.allocator.create(ast.Stmt);
        s.* = .{ .loc = loc, .kind = kind };
        return s;
    }

    pub fn parse(self: *Parser) error{ Syntax, OutOfMemory }!ast.Program {
        try self.lexAll();
        var funcs: std.ArrayList(ast.Func) = .empty;
        errdefer funcs.deinit(self.allocator);
        while (true) {
            const tok = self.peek();
            if (tok.kind == .eof) break;
            if (tok.kind == .semicolon) {
                return self.fail(.{ .line = tok.line, .col = tok.col }, "semicolons are not allowed in klang");
            }
            if (tok.kind != .keyword_fn) {
                return self.fail(.{ .line = tok.line, .col = tok.col }, "expected 'fn' at top level");
            }
            try funcs.append(self.allocator, try self.parseFunc());
        }
        return .{ .funcs = try funcs.toOwnedSlice(self.allocator) };
    }

    fn parseFunc(self: *Parser) error{ Syntax, OutOfMemory }!ast.Func {
        const fn_tok = try self.expect(.keyword_fn, "expected 'fn'");
        const name_tok = try self.expect(.identifier, "expected function name");
        _ = try self.expect(.l_paren, "expected '(' after function name");
        var params: std.ArrayList(ast.Param) = .empty;
        if (self.peek().kind != .r_paren) {
            while (true) {
                const p_name = try self.expect(.identifier, "expected parameter name");
                _ = try self.expect(.colon, "expected ':' after parameter name");
                const p_ty = try self.parseTypeOrSlice();
                try params.append(self.allocator, .{
                    .name = p_name.lexeme,
                    .ty = p_ty,
                    .loc = .{ .line = p_name.line, .col = p_name.col },
                });
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.r_paren, "expected ')' after parameters");
        const ret_ty = try self.parseTypeOrSlice();
        const body = try self.parseBlock();
        return .{
            .name = name_tok.lexeme,
            .params = try params.toOwnedSlice(self.allocator),
            .return_type = ret_ty,
            .body = body,
            .loc = .{ .line = fn_tok.line, .col = fn_tok.col },
        };
    }

    fn parseType(self: *Parser) error{ Syntax, OutOfMemory }!ast.TypeExpr {
        const tok = try self.expect(.identifier, "expected type name");
        return .{ .named = .{ .name = tok.lexeme, .loc = .{ .line = tok.line, .col = tok.col } } };
    }

    fn parseTypeOrSlice(self: *Parser) error{ Syntax, OutOfMemory }!ast.TypeExpr {
        const tok = self.peek();
        if (tok.kind == .l_bracket) {
            const loc: ast.Loc = .{ .line = tok.line, .col = tok.col };
            _ = self.nextToken();
            _ = try self.expect(.r_bracket, "expected ']' in slice type");
            _ = try self.expect(.keyword_const, "expected 'const' in slice type");
            const elem_tok = try self.expect(.identifier, "expected element type in slice type");
            if (!std.mem.eql(u8, elem_tok.lexeme, "u8")) {
                return self.fail(loc, "only []const u8 slice type is supported in milestone 2");
            }
            return .{ .const_slice = .{ .elem = "u8", .loc = loc } };
        }
        return self.parseType();
    }

    fn parseBlock(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Block {
        const open = try self.expect(.l_brace, "expected '{'");
        var stmts: std.ArrayList(ast.Stmt) = .empty;
        errdefer stmts.deinit(self.allocator);
        while (true) {
            const tok = self.peek();
            if (tok.kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (tok.kind == .eof) {
                return self.fail(.{ .line = open.line, .col = open.col }, "unterminated block: expected '}'");
            }
            try stmts.append(self.allocator, (try self.parseStmt()).*);
        }
        const block = try self.allocator.create(ast.Block);
        block.* = .{
            .stmts = try stmts.toOwnedSlice(self.allocator),
            .loc = .{ .line = open.line, .col = open.col },
        };
        return block;
    }

    fn parseStmt(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Stmt {
        const tok = self.peek();
        const loc: ast.Loc = .{ .line = tok.line, .col = tok.col };
        switch (tok.kind) {
            .semicolon => return self.fail(loc, "semicolons are not allowed in klang"),
            .keyword_var, .keyword_const => {
                const is_const = tok.kind == .keyword_const;
                _ = self.nextToken();
                const name_tok = try self.expect(.identifier, "expected variable name");
                var ty: ?ast.TypeExpr = null;
                if (self.peek().kind == .colon) {
                    _ = self.nextToken();
                    ty = try self.parseTypeOrSlice();
                }
                _ = try self.expect(.eq, "expected '=' in declaration");
                const init_expr = try self.parseExpr();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .var_decl = .{
                    .is_const = is_const,
                    .name = name_tok.lexeme,
                    .ty = ty,
                    .init = init_expr,
                } });
            },
            .keyword_return => {
                _ = self.nextToken();
                var value: ?*ast.Expr = null;
                if (self.peek().kind != .r_brace and self.peek().kind != .eof) {
                    value = try self.parseExpr();
                }
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .return_stmt = value });
            },
            .keyword_if => {
                const stmt = try self.parseIfStmt();
                try self.checkNoSemicolon();
                return stmt;
            },
            .keyword_while => {
                _ = self.nextToken();
                _ = try self.expect(.l_paren, "expected '(' after 'while'");
                const cond = try self.parseExpr();
                _ = try self.expect(.r_paren, "expected ')' after while condition");
                const body = try self.parseBlock();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .while_stmt = .{ .cond = cond, .body = body } });
            },
            .keyword_defer => {
                _ = self.nextToken();
                const expr = try self.parseExpr();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .defer_stmt = expr });
            },
            .l_brace => {
                const block = try self.parseBlock();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .block = block });
            },
            .identifier => {
                if (isAssignOp(self.peekAt(1).kind)) {
                    const target_tok = self.nextToken();
                    const op_tok = self.nextToken();
                    const value = try self.parseExpr();
                    try self.checkNoSemicolon();
                    return self.makeStmt(loc, .{ .assign = .{
                        .target = target_tok.lexeme,
                        .op = assignOpFromToken(op_tok.kind).?,
                        .value = value,
                    } });
                }
                const expr = try self.parseExpr();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .expr_stmt = expr });
            },
            else => return self.fail(loc, "expected statement"),
        }
    }

    fn parseIfStmt(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Stmt {
        const if_tok = try self.expect(.keyword_if, "expected 'if'");
        const loc: ast.Loc = .{ .line = if_tok.line, .col = if_tok.col };
        _ = try self.expect(.l_paren, "expected '(' after 'if'");
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren, "expected ')' after if condition");
        const then_block = try self.parseBlock();
        var else_branch: ?ast.ElseBranch = null;
        if (self.peek().kind == .keyword_else) {
            _ = self.nextToken();
            if (self.peek().kind == .keyword_if) {
                const nested = try self.parseIfStmt();
                else_branch = .{ .if_stmt = nested };
            } else {
                else_branch = .{ .block = try self.parseBlock() };
            }
        }
        return self.makeStmt(loc, .{ .if_stmt = .{
            .cond = cond,
            .then_block = then_block,
            .else_branch = else_branch,
        } });
    }

    fn parseExpr(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        return self.parseOr();
    }

    fn parseOr(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseAnd();
        while (self.peek().kind == .pipe_pipe) {
            const op_tok = self.nextToken();
            const rhs = try self.parseAnd();
            lhs = try self.makeExpr(.{ .line = op_tok.line, .col = op_tok.col }, .{ .binary = .{ .op = .or_op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseAnd(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseCmp();
        while (self.peek().kind == .amp_amp) {
            const op_tok = self.nextToken();
            const rhs = try self.parseCmp();
            lhs = try self.makeExpr(.{ .line = op_tok.line, .col = op_tok.col }, .{ .binary = .{ .op = .and_op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseCmp(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseAdd();
        while (true) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .eq_eq => .eq,
                .not_eq => .ne,
                .lt => .lt,
                .le => .le,
                .gt => .gt,
                .ge => .ge,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseAdd();
            lhs = try self.makeExpr(.{ .line = op_tok.line, .col = op_tok.col }, .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseAdd(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseMul();
        while (true) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .plus => .add,
                .minus => .sub,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseMul();
            lhs = try self.makeExpr(.{ .line = op_tok.line, .col = op_tok.col }, .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseMul(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseUnary();
        while (true) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .star => .mul,
                .slash => .div,
                .percent => .mod,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseUnary();
            lhs = try self.makeExpr(.{ .line = op_tok.line, .col = op_tok.col }, .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseUnary(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const tok = self.peek();
        if (tok.kind == .minus or tok.kind == .bang) {
            _ = self.nextToken();
            const operand = try self.parseUnary();
            const op: ast.UnaryOp = if (tok.kind == .minus) .neg else .not;
            return self.makeExpr(.{ .line = tok.line, .col = tok.col }, .{ .unary = .{ .op = op, .operand = operand } });
        }
        return self.parsePostfix();
    }

    fn parseArgs(self: *Parser) error{ Syntax, OutOfMemory }![]const *ast.Expr {
        _ = try self.expect(.l_paren, "expected '('");
        var args: std.ArrayList(*ast.Expr) = .empty;
        if (self.peek().kind != .r_paren) {
            while (true) {
                try args.append(self.allocator, try self.parseExpr());
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.r_paren, "expected ')' after arguments");
        return args.toOwnedSlice(self.allocator);
    }

    fn parsePostfix(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var expr = try self.parsePrimary();
        while (true) {
            const tok = self.peek();
            if (tok.kind == .l_paren) {
                const loc = expr.loc;
                const args = try self.parseArgs();
                switch (expr.kind) {
                    .ident => |name| {
                        const segs = try self.allocator.alloc([]const u8, 1);
                        segs[0] = name;
                        expr = try self.makeExpr(loc, .{ .call = .{ .callee = segs, .args = args } });
                    },
                    .path => |segs| {
                        expr = try self.makeExpr(loc, .{ .call = .{ .callee = segs, .args = args } });
                    },
                    else => return self.fail(loc, "only named functions can be called"),
                }
            } else if (tok.kind == .dot) {
                _ = self.nextToken();
                const name_tok = try self.expect(.identifier, "expected identifier after '.'");
                if (self.peek().kind == .l_paren) {
                    const args = try self.parseArgs();
                    expr = try self.makeExpr(expr.loc, .{ .method_call = .{
                        .receiver = expr,
                        .name = name_tok.lexeme,
                        .args = args,
                    } });
                } else {
                    switch (expr.kind) {
                        .ident => |name| {
                            var segs: std.ArrayList([]const u8) = .empty;
                            try segs.append(self.allocator, name);
                            try segs.append(self.allocator, name_tok.lexeme);
                            expr = try self.makeExpr(expr.loc, .{ .path = try segs.toOwnedSlice(self.allocator) });
                        },
                        .path => |old| {
                            var segs: std.ArrayList([]const u8) = .empty;
                            try segs.appendSlice(self.allocator, old);
                            try segs.append(self.allocator, name_tok.lexeme);
                            expr = try self.makeExpr(expr.loc, .{ .path = try segs.toOwnedSlice(self.allocator) });
                        },
                        else => return self.fail(expr.loc, "field access is not supported in milestone 2"),
                    }
                }
            } else break;
        }
        return expr;
    }

    fn parsePrimary(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const tok = self.nextToken();
        const loc: ast.Loc = .{ .line = tok.line, .col = tok.col };
        switch (tok.kind) {
            .int_literal => return self.makeExpr(loc, .{ .int_lit = tok.lexeme }),
            .string_literal => return self.makeExpr(loc, .{ .string_lit = tok.lexeme }),
            .keyword_true => return self.makeExpr(loc, .{ .bool_lit = true }),
            .keyword_false => return self.makeExpr(loc, .{ .bool_lit = false }),
            .identifier => return self.makeExpr(loc, .{ .ident = tok.lexeme }),
            .l_paren => {
                const inner = try self.parseExpr();
                _ = try self.expect(.r_paren, "expected ')'");
                return inner;
            },
            else => return self.fail(loc, "expected expression"),
        }
    }
};

fn isAssignOp(kind: lexer.TokenKind) bool {
    return switch (kind) {
        .eq, .plus_eq, .minus_eq, .star_eq, .slash_eq, .percent_eq => true,
        else => false,
    };
}

fn assignOpFromToken(kind: lexer.TokenKind) ?ast.AssignOp {
    return switch (kind) {
        .eq => .assign,
        .plus_eq => .add,
        .minus_eq => .sub,
        .star_eq => .mul,
        .slash_eq => .div,
        .percent_eq => .mod,
        else => null,
    };
}

test "parse hello world program" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = Parser.init(a, "fn main() void {\n    std.io.println(\"Hello, klang!\")\n}\n");
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 1), program.funcs.len);
    try std.testing.expectEqualStrings("main", program.funcs[0].name);
    try std.testing.expectEqualStrings("void", program.funcs[0].return_type.named.name);
    try std.testing.expectEqual(@as(usize, 1), program.funcs[0].body.stmts.len);
    const expr_stmt = program.funcs[0].body.stmts[0].kind.expr_stmt;
    const mc = expr_stmt.kind.method_call;
    try std.testing.expectEqualStrings("println", mc.name);
    try std.testing.expectEqual(@as(usize, 2), mc.receiver.kind.path.len);
    try std.testing.expectEqual(@as(u32, 2), expr_stmt.loc.line);
    try std.testing.expectEqual(@as(u32, 5), expr_stmt.loc.col);
}

test "parse function with params and expressions" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn add(a: i32, b: i32) i32 {
        \\    return a + b * 2
        \\}
        \\
        \\fn main() void {
        \\    var x: i32 = add(1, 2)
        \\    x += 3
        \\    if (x > 4 && !false) {
        \\        std.io.println("ok")
        \\    } else {
        \\        std.io.println("no")
        \\    }
        \\    while (x > 0) {
        \\        x -= 1
        \\    }
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 2), program.funcs.len);
    try std.testing.expectEqual(@as(usize, 2), program.funcs[0].params.len);
    try std.testing.expectEqualStrings("a", program.funcs[0].params[0].name);
    const main = program.funcs[1];
    try std.testing.expectEqual(@as(usize, 4), main.body.stmts.len);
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

test "parse rejects unterminated block" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var p = Parser.init(arena.allocator(), "fn main() void {\n");
    try std.testing.expectError(error.Syntax, p.parse());
    try std.testing.expectEqualStrings("unterminated block: expected '}'", p.diagnostic.?.message);
}

test "parse slice type" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = Parser.init(a, "fn main() void {\n    const s: []const u8 = \"hi\"\n}\n");
    const program = try p.parse();
    const decl = program.funcs[0].body.stmts[0].kind.var_decl;
    try std.testing.expectEqualStrings("u8", decl.ty.?.const_slice.elem);
}
