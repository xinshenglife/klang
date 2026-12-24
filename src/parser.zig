const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");

pub const Diagnostic = lexer.Diagnostic;

const PatNode = struct {
    loc: ast.Loc,
    kind: union(enum) {
        ident: []const u8,
        ignore,
        tuple: []const *PatNode,
    },
};

const DestructuredParam = struct {
    synthetic_name: []const u8,
    pattern: *PatNode,
};

pub const Parser = struct {
    allocator: std.mem.Allocator,
    source: []const u8,
    tokens: []const lexer.Token = &.{},
    pos: usize = 0,
    nesting: usize = 0,
    file_id: u32 = 0,
    diagnostic: ?Diagnostic = null,
    pending_stmts: std.ArrayList(*ast.Stmt) = .empty,
    destructured_params: std.ArrayList(DestructuredParam) = .empty,
    temp_counter: usize = 0,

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

    fn canContinue(self: *Parser) bool {
        if (self.nesting > 0) return true;
        if (self.pos == 0) return true;
        return self.peek().line == self.tokens[self.pos - 1].line;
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

    fn locOf(tok: lexer.Token) ast.Loc {
        return .{ .line = tok.line, .col = tok.col };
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

    fn allocType(self: *Parser, te: ast.TypeExpr) error{OutOfMemory}!*ast.TypeExpr {
        const p = try self.allocator.create(ast.TypeExpr);
        p.* = te;
        return p;
    }

    pub fn parse(self: *Parser) error{ Syntax, OutOfMemory }!ast.Program {
        try self.lexAll();
        var structs: std.ArrayList(ast.StructDecl) = .empty;
        var enums: std.ArrayList(ast.EnumDecl) = .empty;
        var unions: std.ArrayList(ast.UnionDecl) = .empty;
        var error_sets: std.ArrayList(ast.ErrorSetDecl) = .empty;
        var interfaces: std.ArrayList(ast.InterfaceDecl) = .empty;
        var funcs: std.ArrayList(ast.Func) = .empty;
        var thread_locals: std.ArrayList(ast.ThreadLocalDecl) = .empty;
        var imports: std.ArrayList(ast.ImportDecl) = .empty;
        var tests: std.ArrayList(ast.TestDecl) = .empty;
        errdefer {
            structs.deinit(self.allocator);
            enums.deinit(self.allocator);
            unions.deinit(self.allocator);
            error_sets.deinit(self.allocator);
            interfaces.deinit(self.allocator);
            funcs.deinit(self.allocator);
            thread_locals.deinit(self.allocator);
            imports.deinit(self.allocator);
            tests.deinit(self.allocator);
        }
        while (true) {
            const tok = self.peek();
            if (tok.kind == .eof) break;
            if (tok.kind == .semicolon) {
                return self.fail(locOf(tok), "semicolons are not allowed in klang");
            }
            if (tok.kind == .keyword_import) {
                return self.fail(locOf(tok), "'import' declarations were replaced by 'from <module> import <file> as <alias>'");
            }
            if (tok.kind == .identifier and std.mem.eql(u8, tok.lexeme, "from")) {
                const from_tok = self.nextToken();
                const mod_start = self.pos;
                while (true) {
                    const t = self.peek();
                    if (t.kind == .eof or t.kind == .semicolon or t.line != from_tok.line) break;
                    if (self.pos > mod_start and !tokensAdjacent(self.tokens[self.pos - 1], t)) break;
                    _ = self.nextToken();
                }
                if (self.pos == mod_start) {
                    return self.fail(locOf(self.peek()), "expected module name after 'from'");
                }
                const module_text = try self.joinTokenLexemes(mod_start, self.pos);
                if (self.peek().kind != .keyword_import) {
                    return self.fail(locOf(self.peek()), "expected 'import' in from-import declaration");
                }
                try validateModulePathSyntax(self.allocator, module_text, locOf(tok), &self.diagnostic);
                _ = self.nextToken();
                const file_start = self.pos;
                while (true) {
                    const t = self.peek();
                    if (t.kind == .eof or t.kind == .semicolon or t.line != from_tok.line) break;
                    if (self.pos > file_start and !tokensAdjacent(self.tokens[self.pos - 1], t)) break;
                    _ = self.nextToken();
                }
                if (self.pos == file_start) {
                    return self.fail(locOf(self.peek()), "expected file path after 'import'");
                }
                const file_text = try self.joinTokenLexemes(file_start, self.pos);
                if (self.peek().kind != .keyword_as) {
                    return self.fail(locOf(self.peek()), "expected 'as <alias>' in from-import declaration");
                }
                if (std.mem.endsWith(u8, file_text, ".klang")) {
                    return self.fail(locOf(tok), "import file path must not include the '.klang' extension");
                }
                try validateFilePathSyntax(self.allocator, file_text, locOf(tok), &self.diagnostic);
                _ = self.nextToken();
                const alias_tok = self.peek();
                if (alias_tok.kind != .identifier or alias_tok.line != from_tok.line) {
                    return self.fail(locOf(alias_tok), "expected import alias identifier after 'as'");
                }
                _ = self.nextToken();
                if (std.mem.eql(u8, alias_tok.lexeme, "self")) {
                    return self.fail(locOf(alias_tok), "import alias cannot be 'self'");
                }
                if (std.mem.eql(u8, alias_tok.lexeme, "from")) {
                    return self.fail(locOf(alias_tok), "import alias cannot be 'from'");
                }
                try imports.append(self.allocator, .{
                    .module = module_text,
                    .file = file_text,
                    .alias = alias_tok.lexeme,
                    .is_self = std.mem.eql(u8, module_text, "self"),
                    .loc = locOf(from_tok),
                    .file_id = self.file_id,
                });
                try self.checkNoSemicolon();
                const after = self.peek();
                if (after.kind != .eof and after.line == from_tok.line) {
                    return self.fail(locOf(after), "unexpected tokens after from-import declaration (one import per line)");
                }
                continue;
            }
            if (tok.kind == .keyword_test) {
                try tests.append(self.allocator, try self.parseTestDecl());
                continue;
            }
            var is_pub = false;
            if (tok.kind == .keyword_pub) {
                _ = self.nextToken();
                is_pub = true;
                const next = self.peek();
                if (next.kind != .keyword_fn and next.kind != .keyword_const and next.kind != .keyword_interface and next.kind != .keyword_comptime and next.kind != .keyword_extern) {
                    return self.fail(locOf(next), "'pub' must precede a top-level fn, const, or interface declaration");
                }
            }
            const decl_tok = self.peek();
            if (decl_tok.kind == .keyword_fn) {
                try funcs.append(self.allocator, try self.parseFunc(is_pub, false, false));
                continue;
            }
            if (decl_tok.kind == .keyword_comptime) {
                _ = self.nextToken();
                if (self.peek().kind != .keyword_fn) {
                    return self.fail(locOf(self.peek()), "'comptime' at top level must precede 'fn'");
                }
                try funcs.append(self.allocator, try self.parseFunc(is_pub, true, false));
                continue;
            }
            if (decl_tok.kind == .keyword_extern) {
                _ = self.nextToken();
                var extern_klang = false;
                if (self.peek().kind == .identifier and std.mem.eql(u8, self.peek().lexeme, "klang")) {
                    _ = self.nextToken();
                    extern_klang = true;
                }
                if (self.peek().kind != .keyword_fn) {
                    return self.fail(locOf(self.peek()), "'extern' at top level must precede 'fn'");
                }
                var f = try self.parseFunc(is_pub, false, true);
                f.is_extern_klang = extern_klang;
                try funcs.append(self.allocator, f);
                continue;
            }
            if (decl_tok.kind == .keyword_interface) {
                try interfaces.append(self.allocator, try self.parseInterfaceDecl(is_pub));
                continue;
            }
            if (decl_tok.kind == .keyword_thread_local) {
                try thread_locals.append(self.allocator, try self.parseThreadLocalDecl(is_pub));
                continue;
            }
            if (decl_tok.kind == .keyword_const) {
                _ = self.nextToken();
                const name_tok = try self.expect(.identifier, "expected type name");
                _ = try self.expect(.eq, "expected '=' in top-level declaration");
                const kind_tok = self.peek();
                if (kind_tok.kind == .keyword_struct) {
                    try structs.append(self.allocator, try self.parseStructDecl(name_tok, is_pub));
                } else if (kind_tok.kind == .keyword_enum) {
                    try enums.append(self.allocator, try self.parseEnumDecl(name_tok, is_pub));
                } else if (kind_tok.kind == .keyword_union) {
                    try unions.append(self.allocator, try self.parseUnionDecl(name_tok, is_pub));
                } else if (kind_tok.kind == .keyword_error) {
                    try error_sets.append(self.allocator, try self.parseErrorSetDecl(name_tok, is_pub));
                } else {
                    return self.fail(locOf(kind_tok), "top-level const must declare a struct, enum, union, or error set");
                }
                try self.checkNoSemicolon();
                continue;
            }
            return self.fail(locOf(decl_tok), "expected 'fn', top-level 'const', or 'test' declaration");
        }
        return .{
            .structs = try structs.toOwnedSlice(self.allocator),
            .enums = try enums.toOwnedSlice(self.allocator),
            .unions = try unions.toOwnedSlice(self.allocator),
            .error_sets = try error_sets.toOwnedSlice(self.allocator),
            .interfaces = try interfaces.toOwnedSlice(self.allocator),
            .funcs = try funcs.toOwnedSlice(self.allocator),
            .thread_locals = try thread_locals.toOwnedSlice(self.allocator),
            .imports = try imports.toOwnedSlice(self.allocator),
            .tests = try tests.toOwnedSlice(self.allocator),
        };
    }

    fn expectTestParamPart(self: *Parser, kind: lexer.TokenKind, expected_text: []const u8) error{ Syntax, OutOfMemory }!void {
        const t = self.peek();
        if (t.kind != kind or (kind == .identifier and !std.mem.eql(u8, t.lexeme, expected_text))) {
            return self.fail(locOf(t), "test block parameter must be 't: *std.testing.T'");
        }
        _ = self.nextToken();
    }

    fn parseTestDecl(self: *Parser) error{ Syntax, OutOfMemory }!ast.TestDecl {
        const test_tok = try self.expect(.keyword_test, "expected 'test'");
        const name_tok = self.peek();
        if (name_tok.kind != .string_literal) {
            return self.fail(locOf(name_tok), "expected test name string literal after 'test'");
        }
        _ = self.nextToken();
        const name = lexer.decodeString(self.allocator, name_tok.lexeme) catch {
            return self.fail(locOf(name_tok), "invalid string literal in test name");
        };
        if (name.len == 0) {
            return self.fail(locOf(name_tok), "test name must not be empty");
        }
        var has_t = false;
        if (self.peek().kind == .l_paren) {
            _ = self.nextToken();
            try self.expectTestParamPart(.identifier, "t");
            _ = try self.expect(.colon, "test block parameter must be 't: *std.testing.T'");
            try self.expectTestParamPart(.star, "");
            try self.expectTestParamPart(.identifier, "std");
            try self.expectTestParamPart(.dot, "");
            try self.expectTestParamPart(.identifier, "testing");
            try self.expectTestParamPart(.dot, "");
            try self.expectTestParamPart(.identifier, "T");
            _ = try self.expect(.r_paren, "expected ')' after test block parameter");
            has_t = true;
        }
        if (self.peek().kind != .l_brace) {
            return self.fail(locOf(self.peek()), "expected '{' to start test block");
        }
        const body = try self.parseBlock();
        try self.checkNoSemicolon();
        return .{
            .name = name,
            .has_t = has_t,
            .body = body,
            .loc = locOf(test_tok),
            .file_id = self.file_id,
        };
    }

    fn parseThreadLocalDecl(self: *Parser, is_pub: bool) error{ Syntax, OutOfMemory }!ast.ThreadLocalDecl {
        const loc = locOf(try self.expect(.keyword_thread_local, "expected 'thread_local'"));
        const next = self.peek();
        if (next.kind != .keyword_var) {
            return self.fail(locOf(next), "thread_local requires a var declaration");
        }
        _ = self.nextToken();
        const name_tok = try self.expect(.identifier, "expected variable name");
        _ = try self.expect(.colon, "expected ':' after thread_local variable name");
        const ty = try self.parseType();
        _ = try self.expect(.eq, "expected '=' in thread_local declaration");
        const init_expr = try self.parseExpr();
        try self.checkNoSemicolon();
        return .{
            .name = name_tok.lexeme,
            .ty = ty,
            .init = init_expr,
            .loc = loc,
            .is_pub = is_pub,
            .file_id = self.file_id,
        };
    }

    fn tokensAdjacent(a: lexer.Token, b: lexer.Token) bool {
        return a.line == b.line and b.col == a.col + @as(u32, @intCast(a.lexeme.len));
    }

    fn validPathChars(text: []const u8) bool {
        for (text) |c| {
            if (c >= 'a' and c <= 'z') continue;
            if (c >= 'A' and c <= 'Z') continue;
            if (c >= '0' and c <= '9') continue;
            if (c == '_' or c == '-' or c == '.' or c == '/') continue;
            return false;
        }
        return true;
    }

    fn validPathSegments(text: []const u8) bool {
        if (text.len == 0) return false;
        var it = std.mem.splitScalar(u8, text, '/');
        while (it.next()) |seg| {
            if (seg.len == 0) return false;
            if (std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return false;
        }
        return true;
    }

    fn validateModulePathSyntax(allocator: std.mem.Allocator, text: []const u8, loc: ast.Loc, diag: *?Diagnostic) error{ Syntax, OutOfMemory }!void {
        if (!validPathChars(text) or !validPathSegments(text)) {
            const msg = try std.fmt.allocPrint(allocator, "invalid module path '{s}' in from-import declaration", .{text});
            diag.* = .{ .line = loc.line, .col = loc.col, .message = msg };
            return error.Syntax;
        }
    }

    fn validateFilePathSyntax(allocator: std.mem.Allocator, text: []const u8, loc: ast.Loc, diag: *?Diagnostic) error{ Syntax, OutOfMemory }!void {
        if (!validPathChars(text) or !validPathSegments(text)) {
            const msg = try std.fmt.allocPrint(allocator, "invalid import file path '{s}'; use a clean relative path without '.', '..' or empty segments", .{text});
            diag.* = .{ .line = loc.line, .col = loc.col, .message = msg };
            return error.Syntax;
        }
    }

    fn joinTokenLexemes(self: *Parser, start: usize, end: usize) error{OutOfMemory}![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.allocator);
        var i = start;
        while (i < end) : (i += 1) {
            try buf.appendSlice(self.allocator, self.tokens[i].lexeme);
        }
        return buf.toOwnedSlice(self.allocator);
    }

    fn parseDottedName(self: *Parser, first: lexer.Token) error{ Syntax, OutOfMemory }![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.allocator);
        try buf.appendSlice(self.allocator, first.lexeme);
        while (self.peek().kind == .dot and self.peekAt(1).kind == .identifier) {
            _ = self.nextToken();
            const seg = self.nextToken();
            try buf.append(self.allocator, '.');
            try buf.appendSlice(self.allocator, seg.lexeme);
        }
        return buf.toOwnedSlice(self.allocator);
    }

    fn parseInterfaceDecl(self: *Parser, is_pub: bool) error{ Syntax, OutOfMemory }!ast.InterfaceDecl {
        const iface_tok = try self.expect(.keyword_interface, "expected 'interface'");
        const name_tok = try self.expect(.identifier, "expected interface name");
        var type_params: std.ArrayList(ast.Param) = .empty;
        if (self.peek().kind == .l_paren) {
            var unused_varargs = false;
            try self.parseParamList(&type_params, false, &unused_varargs, false);
        }
        _ = try self.expect(.l_brace, "expected '{' after interface name");
        var methods: std.ArrayList(ast.InterfaceMethod) = .empty;
        errdefer methods.deinit(self.allocator);
        var assoc_types: std.ArrayList([]const u8) = .empty;
        while (true) {
            const tok = self.peek();
            if (tok.kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (tok.kind == .eof) {
                return self.fail(locOf(name_tok), "unterminated interface declaration: expected '}'");
            }
            if (tok.kind == .semicolon) {
                return self.fail(locOf(tok), "semicolons are not allowed in klang");
            }
            if (tok.kind == .identifier and std.mem.eql(u8, tok.lexeme, "type")) {
                _ = self.nextToken();
                const assoc_tok = try self.expect(.identifier, "expected associated type name after 'type'");
                try assoc_types.append(self.allocator, assoc_tok.lexeme);
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                }
                continue;
            }
            const fn_tok = try self.expect(.keyword_fn, "expected 'fn' in interface declaration");
            var params: std.ArrayList(ast.Param) = .empty;
            errdefer params.deinit(self.allocator);
            var method_name: lexer.Token = undefined;
            if (self.peek().kind == .l_paren) {
                _ = self.nextToken();
                const recv_name = try self.expect(.identifier, "expected receiver name");
                _ = try self.expect(.colon, "expected ':' after receiver name");
                const recv_ty = try self.parseType();
                _ = try self.expect(.r_paren, "expected ')' after receiver");
                try params.append(self.allocator, .{
                    .name = recv_name.lexeme,
                    .ty = recv_ty,
                    .loc = locOf(recv_name),
                });
                method_name = try self.expect(.identifier, "expected method name");
                var unused_varargs = false;
                try self.parseParamList(&params, false, &unused_varargs, false);
            } else {
                method_name = try self.expect(.identifier, "expected method name");
                var unused_varargs = false;
                try self.parseParamList(&params, false, &unused_varargs, false);
            }
            const ret_ty = try self.parseOptionalReturnType(locOf(method_name));
            if (self.peek().kind == .l_brace) {
                const msg = try std.fmt.allocPrint(self.allocator, "interface method '{s}' must have a signature", .{method_name.lexeme});
                return self.fail(locOf(self.peek()), msg);
            }
            try methods.append(self.allocator, .{
                .name = method_name.lexeme,
                .params = try params.toOwnedSlice(self.allocator),
                .return_type = ret_ty,
                .loc = locOf(fn_tok),
            });
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
        }
        return .{
            .name = name_tok.lexeme,
            .methods = try methods.toOwnedSlice(self.allocator),
            .loc = locOf(iface_tok),
            .is_pub = is_pub,
            .file_id = self.file_id,
            .type_params = try type_params.toOwnedSlice(self.allocator),
            .assoc_types = try assoc_types.toOwnedSlice(self.allocator),
        };
    }

    fn parseStructDecl(self: *Parser, name_tok: lexer.Token, is_pub: bool) error{ Syntax, OutOfMemory }!ast.StructDecl {
        _ = try self.expect(.keyword_struct, "expected 'struct'");
        var type_params: std.ArrayList(ast.Param) = .empty;
        if (self.peek().kind == .l_paren) {
            var unused_varargs = false;
            try self.parseParamList(&type_params, false, &unused_varargs, false);
        }
        _ = try self.expect(.l_brace, "expected '{' after 'struct'");
        var fields: std.ArrayList(ast.FieldDecl) = .empty;
        errdefer fields.deinit(self.allocator);
        while (true) {
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (self.peek().kind == .eof) {
                return self.fail(locOf(name_tok), "unterminated struct declaration: expected '}'");
            }
            var field_pub = false;
            if (self.peek().kind == .keyword_pub) {
                _ = self.nextToken();
                field_pub = true;
            }
            const field_name = try self.expect(.identifier, "expected field name");
            _ = try self.expect(.colon, "expected ':' after field name");
            const field_ty = try self.parseType();
            try fields.append(self.allocator, .{
                .name = field_name.lexeme,
                .ty = field_ty,
                .loc = locOf(field_name),
                .is_pub = field_pub,
            });
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            return self.fail(locOf(self.peek()), "expected ',' or '}' after struct field");
        }
        return .{
            .name = name_tok.lexeme,
            .fields = try fields.toOwnedSlice(self.allocator),
            .loc = locOf(name_tok),
            .is_pub = is_pub,
            .file_id = self.file_id,
            .type_params = try type_params.toOwnedSlice(self.allocator),
        };
    }

    fn parseEnumDecl(self: *Parser, name_tok: lexer.Token, is_pub: bool) error{ Syntax, OutOfMemory }!ast.EnumDecl {
        _ = try self.expect(.keyword_enum, "expected 'enum'");
        var backing: ?[]const u8 = null;
        if (self.peek().kind == .l_paren) {
            _ = self.nextToken();
            const btok = try self.expect(.identifier, "expected integer type name in enum backing type");
            backing = btok.lexeme;
            _ = try self.expect(.r_paren, "expected ')' after enum backing type");
        }
        const fields = try self.parseEnumFields(locOf(name_tok));
        return .{
            .name = name_tok.lexeme,
            .backing = backing,
            .fields = fields,
            .loc = locOf(name_tok),
            .is_pub = is_pub,
            .file_id = self.file_id,
        };
    }

    fn parseEnumFields(self: *Parser, loc: ast.Loc) error{ Syntax, OutOfMemory }![]const ast.EnumFieldDecl {
        _ = try self.expect(.l_brace, "expected '{' after 'enum'");
        var fields: std.ArrayList(ast.EnumFieldDecl) = .empty;
        errdefer fields.deinit(self.allocator);
        while (true) {
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (self.peek().kind == .eof) {
                return self.fail(loc, "unterminated enum declaration: expected '}'");
            }
            if (self.peek().kind == .semicolon) {
                return self.fail(locOf(self.peek()), "semicolons are not allowed in klang");
            }
            const name_tok = try self.expect(.identifier, "expected enum field name");
            var value: ?[]const u8 = null;
            if (self.peek().kind == .eq) {
                _ = self.nextToken();
                const vtok = try self.expect(.int_literal, "expected integer value after '=' in enum field");
                value = vtok.lexeme;
            }
            try fields.append(self.allocator, .{ .name = name_tok.lexeme, .value = value, .loc = locOf(name_tok) });
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            return self.fail(locOf(self.peek()), "expected ',' or '}' after enum field");
        }
        return fields.toOwnedSlice(self.allocator);
    }

    fn parseUnionDecl(self: *Parser, name_tok: lexer.Token, is_pub: bool) error{ Syntax, OutOfMemory }!ast.UnionDecl {
        _ = try self.expect(.keyword_union, "expected 'union'");
        var is_tagged = false;
        var backing: ?[]const u8 = null;
        if (self.peek().kind == .l_paren) {
            _ = self.nextToken();
            _ = try self.expect(.keyword_enum, "expected 'enum' in union");
            if (self.peek().kind == .l_paren) {
                _ = self.nextToken();
                const btok = try self.expect(.identifier, "expected integer type name in union(enum) backing type");
                backing = btok.lexeme;
                _ = try self.expect(.r_paren, "expected ')' after union(enum) backing type");
            }
            _ = try self.expect(.r_paren, "expected ')' after 'union(enum)'");
            is_tagged = true;
        }
        const fields = try self.parseUnionFields(locOf(name_tok), is_tagged);
        return .{
            .name = name_tok.lexeme,
            .is_tagged = is_tagged,
            .backing = backing,
            .fields = fields,
            .loc = locOf(name_tok),
            .is_pub = is_pub,
            .file_id = self.file_id,
        };
    }

    fn parseUnionFields(self: *Parser, loc: ast.Loc, is_tagged: bool) error{ Syntax, OutOfMemory }![]const ast.UnionFieldDecl {
        _ = try self.expect(.l_brace, "expected '{' after 'union'");
        var fields: std.ArrayList(ast.UnionFieldDecl) = .empty;
        errdefer fields.deinit(self.allocator);
        while (true) {
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (self.peek().kind == .eof) {
                return self.fail(loc, "unterminated union declaration: expected '}'");
            }
            if (self.peek().kind == .semicolon) {
                return self.fail(locOf(self.peek()), "semicolons are not allowed in klang");
            }
            var field_pub = false;
            if (self.peek().kind == .keyword_pub) {
                _ = self.nextToken();
                field_pub = true;
            }
            const name_tok = try self.expect(.identifier, if (is_tagged) "expected union variant name" else "expected union field name");
            var ty: ?ast.TypeExpr = null;
            if (self.peek().kind == .colon) {
                _ = self.nextToken();
                ty = try self.parseType();
            } else if (!is_tagged) {
                return self.fail(locOf(self.peek()), "expected ':' after union field name");
            }
            var tag_value: ?[]const u8 = null;
            if (self.peek().kind == .eq) {
                _ = self.nextToken();
                if (!is_tagged) return self.fail(locOf(self.peek()), "untagged union field cannot have an explicit tag value");
                const vtok = try self.expect(.int_literal, "expected integer value after '=' in union variant");
                tag_value = vtok.lexeme;
            }
            try fields.append(self.allocator, .{
                .name = name_tok.lexeme,
                .ty = ty,
                .tag_value = tag_value,
                .loc = locOf(name_tok),
                .is_pub = field_pub,
            });
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            return self.fail(locOf(self.peek()), "expected ',' or '}' after union field");
        }
        return fields.toOwnedSlice(self.allocator);
    }

    fn parseErrorSetDecl(self: *Parser, name_tok: lexer.Token, is_pub: bool) error{ Syntax, OutOfMemory }!ast.ErrorSetDecl {
        _ = try self.expect(.keyword_error, "expected 'error'");
        _ = try self.expect(.l_brace, "expected '{' after 'error'");
        var tags: std.ArrayList([]const u8) = .empty;
        errdefer tags.deinit(self.allocator);
        if (self.peek().kind != .r_brace) {
            while (true) {
                const tag = try self.expect(.identifier, "expected error tag name");
                try tags.append(self.allocator, tag.lexeme);
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                    if (self.peek().kind == .r_brace) break;
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.r_brace, "expected '}' after error tags");
        return .{
            .name = name_tok.lexeme,
            .tags = try tags.toOwnedSlice(self.allocator),
            .loc = locOf(name_tok),
            .is_pub = is_pub,
            .file_id = self.file_id,
        };
    }

    fn parseParamList(self: *Parser, params: *std.ArrayList(ast.Param), allow_varargs: bool, is_varargs: *bool, allow_patterns: bool) error{ Syntax, OutOfMemory }!void {
        _ = try self.expect(.l_paren, "expected '(' before parameters");
        if (self.peek().kind != .r_paren) {
            while (true) {
                if (self.peek().kind == .dot_dot_dot) {
                    if (!allow_varargs) {
                        return self.fail(locOf(self.peek()), "'...' is only allowed in extern function parameters");
                    }
                    _ = self.nextToken();
                    is_varargs.* = true;
                    break;
                }
                var is_comptime = false;
                if (self.peek().kind == .keyword_comptime) {
                    _ = self.nextToken();
                    is_comptime = true;
                }
                if (self.peek().kind == .l_paren) {
                    if (!allow_patterns) {
                        return self.fail(locOf(self.peek()), "tuple destructuring is not allowed in this parameter list");
                    }
                    if (is_comptime) {
                        return self.fail(locOf(self.peek()), "comptime parameters cannot use tuple destructuring");
                    }
                    const pat = try self.parseTuplePattern();
                    _ = try self.expect(.colon, "expected ':' after tuple parameter pattern");
                    const pat_ty = try self.parseType();
                    const synthetic = try std.fmt.allocPrint(self.allocator, "__klang_pat_{d}", .{self.temp_counter});
                    self.temp_counter += 1;
                    try self.destructured_params.append(self.allocator, .{ .synthetic_name = synthetic, .pattern = pat });
                    try params.append(self.allocator, .{
                        .name = synthetic,
                        .ty = pat_ty,
                        .loc = pat.loc,
                    });
                    if (self.peek().kind == .comma) {
                        _ = self.nextToken();
                        if (self.peek().kind == .r_paren) break;
                        continue;
                    }
                    break;
                }
                const p_name = try self.expect(.identifier, "expected parameter name");
                _ = try self.expect(.colon, "expected ':' after parameter name");
                const p_ty = try self.parseType();
                var constraint: ?[]const u8 = null;
                var constraint_args: []const *ast.TypeExpr = &.{};
                if (self.peek().kind == .keyword_where) {
                    if (!is_comptime) {
                        return self.fail(locOf(self.peek()), "'where' constraints require a comptime parameter");
                    }
                    _ = self.nextToken();
                    const w_name = try self.expect(.identifier, "expected constrained parameter name after 'where'");
                    if (!std.mem.eql(u8, w_name.lexeme, p_name.lexeme)) {
                        return self.fail(locOf(w_name), "'where' constraint must refer to the preceding parameter");
                    }
                    _ = try self.expect(.colon, "expected ':' after 'where' parameter name");
                    const iface_tok = try self.expect(.identifier, "expected interface name in 'where' constraint");
                    constraint = try self.parseDottedName(iface_tok);
                    if (self.peek().kind == .l_paren) {
                        _ = self.nextToken();
                        var args: std.ArrayList(*ast.TypeExpr) = .empty;
                        if (self.peek().kind != .r_paren) {
                            while (true) {
                                const arg = try self.parseGenericTypeArg();
                                try args.append(self.allocator, arg);
                                if (self.peek().kind == .comma) {
                                    _ = self.nextToken();
                                    if (self.peek().kind == .r_paren) break;
                                    continue;
                                }
                                break;
                            }
                        }
                        _ = try self.expect(.r_paren, "expected ')' after constraint type arguments");
                        constraint_args = try args.toOwnedSlice(self.allocator);
                    }
                }
                try params.append(self.allocator, .{
                    .name = p_name.lexeme,
                    .ty = p_ty,
                    .loc = locOf(p_name),
                    .is_comptime = is_comptime,
                    .constraint = constraint,
                    .constraint_args = constraint_args,
                });
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                    if (self.peek().kind == .r_paren) break;
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.r_paren, "expected ')' after parameters");
    }

    fn parseFunc(self: *Parser, is_pub: bool, is_comptime: bool, is_extern: bool) error{ Syntax, OutOfMemory }!ast.Func {
        const fn_tok = try self.expect(.keyword_fn, "expected 'fn'");
        var params: std.ArrayList(ast.Param) = .empty;
        errdefer params.deinit(self.allocator);
        const destructured_start = self.destructured_params.items.len;

        var name_tok: lexer.Token = undefined;
        var is_method = false;
        var varargs = false;
        var static_owner: ?[]const u8 = null;
        if (self.peek().kind == .l_paren) {
            is_method = true;
            // Receiver syntax: fn (self: T) name(params) Ret { ... }
            _ = self.nextToken();
            const recv_name = try self.expect(.identifier, "expected receiver name");
            _ = try self.expect(.colon, "expected ':' after receiver name");
            const recv_ty = try self.parseType();
            _ = try self.expect(.r_paren, "expected ')' after receiver");
            try params.append(self.allocator, .{
                .name = recv_name.lexeme,
                .ty = recv_ty,
                .loc = locOf(recv_name),
            });
            name_tok = try self.expect(.identifier, "expected method name");
            var unused_varargs = false;
            try self.parseParamList(&params, false, &unused_varargs, !is_extern);
        } else {
            var parts: std.ArrayList([]const u8) = .empty;
            const first = try self.expect(.identifier, "expected function name");
            try parts.append(self.allocator, first.lexeme);
            while (self.peek().kind == .dot) {
                _ = self.nextToken();
                const seg = try self.expect(.identifier, "expected identifier after '.' in function name");
                try parts.append(self.allocator, seg.lexeme);
            }
            name_tok = first;
            name_tok.lexeme = parts.items[parts.items.len - 1];
            if (parts.items.len > 1) {
                var owner_buf: std.ArrayList(u8) = .empty;
                for (parts.items[0 .. parts.items.len - 1], 0..) |seg, i| {
                    if (i > 0) try owner_buf.append(self.allocator, '.');
                    try owner_buf.appendSlice(self.allocator, seg);
                }
                static_owner = try owner_buf.toOwnedSlice(self.allocator);
            }
            var is_varargs = false;
            try self.parseParamList(&params, is_extern, &is_varargs, !is_extern);
            if (is_varargs and params.items.len == 0) {
                return self.fail(locOf(fn_tok), "variadic extern function requires at least one fixed parameter");
            }
            varargs = is_varargs;
        }
        const ret_ty = try self.parseOptionalReturnType(locOf(name_tok));
        var body: *ast.Block = undefined;
        var extern_export = false;
        if (is_extern) {
            if (self.peek().kind == .l_brace) {
                body = try self.parseBlock();
                extern_export = true;
            } else {
                const empty_block = try self.allocator.create(ast.Block);
                empty_block.* = .{ .stmts = &.{}, .loc = locOf(fn_tok) };
                body = empty_block;
            }
        } else {
            body = try self.parseBlock();
            try self.prependDestructuredParams(body, destructured_start);
        }
        return .{
            .name = name_tok.lexeme,
            .params = try params.toOwnedSlice(self.allocator),
            .return_type = ret_ty,
            .body = body,
            .loc = locOf(fn_tok),
            .is_method = is_method,
            .is_pub = is_pub,
            .file_id = self.file_id,
            .is_comptime = is_comptime,
            .static_owner = static_owner,
            .is_extern = is_extern,
            .is_extern_export = extern_export,
            .is_varargs = varargs,
        };
    }

    fn parseOptionalReturnType(self: *Parser, default_loc: ast.Loc) error{ Syntax, OutOfMemory }!ast.TypeExpr {
        switch (self.peek().kind) {
            .keyword_struct, .keyword_error, .keyword_enum, .keyword_union, .keyword_fn, .identifier, .star, .l_bracket, .l_paren => return try self.parseType(),
            else => return .{ .empty_struct = .{ .loc = default_loc } },
        }
    }

    fn parsePrimaryType(self: *Parser) error{ Syntax, OutOfMemory }!ast.TypeExpr {
        const tok = self.peek();
        const loc = locOf(tok);
        switch (tok.kind) {
            .star => {
                _ = self.nextToken();
                var is_const = false;
                if (self.peek().kind == .keyword_const) {
                    _ = self.nextToken();
                    is_const = true;
                }
                const elem = try self.parsePrimaryType();
                return .{ .pointer = .{ .elem = try self.allocType(elem), .is_const = is_const, .loc = loc } };
            },
            .l_bracket => {
                _ = self.nextToken();
                if (self.peek().kind == .r_bracket) {
                    _ = self.nextToken();
                    var is_const = false;
                    if (self.peek().kind == .keyword_const) {
                        _ = self.nextToken();
                        is_const = true;
                    }
                    const elem = try self.parsePrimaryType();
                    return .{ .slice = .{ .elem = try self.allocType(elem), .is_const = is_const, .loc = loc } };
                }
                if (self.peek().kind == .r_bracket) {
                    return self.fail(locOf(self.peek()), "expected array length or ']' in type");
                }
                const len_expr = try self.parseExpr();
                _ = try self.expect(.r_bracket, "expected ']' in array type");
                const elem = try self.parsePrimaryType();
                return .{ .array = .{ .len_expr = len_expr, .elem = try self.allocType(elem), .loc = loc } };
            },
            .keyword_struct => {
                _ = self.nextToken();
                _ = try self.expect(.l_brace, "expected '{' after 'struct'");
                if (self.peek().kind != .r_brace) {
                    return self.fail(loc, "only empty 'struct {}' type is allowed here");
                }
                _ = self.nextToken();
                return .{ .empty_struct = .{ .loc = loc } };
            },
            .keyword_error => {
                _ = self.nextToken();
                _ = try self.expect(.l_brace, "expected '{' after 'error'");
                var tags: std.ArrayList([]const u8) = .empty;
                errdefer tags.deinit(self.allocator);
                if (self.peek().kind != .r_brace) {
                    while (true) {
                        const tag = try self.expect(.identifier, "expected error tag name");
                        try tags.append(self.allocator, tag.lexeme);
                        if (self.peek().kind == .comma) {
                            _ = self.nextToken();
                            if (self.peek().kind == .r_brace) break;
                            continue;
                        }
                        break;
                    }
                }
                _ = try self.expect(.r_brace, "expected '}' after error tags");
                return .{ .error_set = .{ .tags = try tags.toOwnedSlice(self.allocator), .loc = loc } };
            },
            .keyword_fn => {
                _ = self.nextToken();
                _ = try self.expect(.l_paren, "expected '(' after 'fn' in function type");
                var params: std.ArrayList(*ast.TypeExpr) = .empty;
                errdefer params.deinit(self.allocator);
                if (self.peek().kind != .r_paren) {
                    while (true) {
                        const pt = try self.parseType();
                        try params.append(self.allocator, try self.allocType(pt));
                        if (self.peek().kind == .comma) {
                            _ = self.nextToken();
                            if (self.peek().kind == .r_paren) break;
                            continue;
                        }
                        break;
                    }
                }
                _ = try self.expect(.r_paren, "expected ')' after function type parameters");
                const ret = try self.parseOptionalReturnType(loc);
                return .{ .fn_type = .{
                    .params = try params.toOwnedSlice(self.allocator),
                    .ret = try self.allocType(ret),
                    .loc = loc,
                } };
            },
            .l_paren => {
                _ = self.nextToken();
                var elems: std.ArrayList(*ast.TypeExpr) = .empty;
                errdefer elems.deinit(self.allocator);
                while (true) {
                    const et = try self.parseType();
                    try elems.append(self.allocator, try self.allocType(et));
                    if (self.peek().kind == .comma) {
                        _ = self.nextToken();
                        if (self.peek().kind == .r_paren) break;
                        continue;
                    }
                    break;
                }
                _ = try self.expect(.r_paren, "expected ')' after tuple type");
                if (elems.items.len == 1) return elems.items[0].*;
                if (elems.items.len == 0) return self.fail(loc, "empty tuple type is not allowed");
                return .{ .tuple = .{ .elems = try elems.toOwnedSlice(self.allocator), .loc = loc } };
            },
            .keyword_enum => {
                _ = self.nextToken();
                var backing: ?[]const u8 = null;
                if (self.peek().kind == .l_paren) {
                    _ = self.nextToken();
                    const btok = try self.expect(.identifier, "expected integer type name in enum backing type");
                    backing = btok.lexeme;
                    _ = try self.expect(.r_paren, "expected ')' after enum backing type");
                }
                const fields = try self.parseEnumFields(loc);
                return .{ .inline_enum = .{ .backing = backing, .fields = fields, .loc = loc } };
            },
            .keyword_union => {
                _ = self.nextToken();
                if (self.peek().kind == .l_paren) {
                    return try self.parseUnionEnumType(loc);
                }
                if (self.peek().kind != .l_brace) {
                    return self.fail(loc, "expected '{' or '(' after 'union' in type");
                }
                const fields = try self.parseUnionFields(loc, false);
                return .{ .inline_union = .{ .is_tagged = false, .fields = fields, .loc = loc } };
            },
            .identifier => {
                _ = self.nextToken();
                if (std.mem.eql(u8, tok.lexeme, "type") and self.peek().kind != .l_paren) {
                    return .{ .type_kw = .{ .loc = loc } };
                }
                const full_name = try self.parseDottedName(tok);
                if (self.peek().kind == .l_paren) {
                    _ = self.nextToken();
                    var args: std.ArrayList(*ast.TypeExpr) = .empty;
                    errdefer args.deinit(self.allocator);
                    if (self.peek().kind != .r_paren) {
                        while (true) {
                            const arg = try self.parseGenericTypeArg();
                            try args.append(self.allocator, arg);
                            if (self.peek().kind == .comma) {
                                _ = self.nextToken();
                                if (self.peek().kind == .r_paren) break;
                                continue;
                            }
                            break;
                        }
                    }
                    _ = try self.expect(.r_paren, "expected ')' after type arguments");
                    return .{ .generic = .{ .name = full_name, .args = try args.toOwnedSlice(self.allocator), .loc = loc } };
                }
                return .{ .named = .{ .name = full_name, .loc = loc } };
            },
            else => return self.fail(loc, "expected type"),
        }
    }

    fn parseUnionEnumType(self: *Parser, loc: ast.Loc) error{ Syntax, OutOfMemory }!ast.TypeExpr {
        _ = try self.expect(.l_paren, "expected '(' after 'union'");
        _ = try self.expect(.keyword_enum, "expected 'enum' in union");
        var backing: ?[]const u8 = null;
        if (self.peek().kind == .l_paren) {
            _ = self.nextToken();
            const btok = try self.expect(.identifier, "expected integer type name in union(enum) backing type");
            backing = btok.lexeme;
            _ = try self.expect(.r_paren, "expected ')' after union(enum) backing type");
        }
        _ = try self.expect(.r_paren, "expected ')' after 'union(enum)'");
        _ = try self.expect(.l_brace, "expected '{' after 'union(enum)'");
        var variants: std.ArrayList(ast.UnionVariant) = .empty;
        errdefer variants.deinit(self.allocator);
        while (true) {
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (self.peek().kind == .eof) {
                return self.fail(loc, "unterminated union(enum): expected '}'");
            }
            const name_tok = try self.expect(.identifier, "expected union variant name");
            var ty: ?*ast.TypeExpr = null;
            if (self.peek().kind == .colon) {
                _ = self.nextToken();
                const vt = try self.parseType();
                ty = try self.allocType(vt);
            }
            var tag_value: ?[]const u8 = null;
            if (self.peek().kind == .eq) {
                _ = self.nextToken();
                const vtok = try self.expect(.int_literal, "expected integer value after '=' in union variant");
                tag_value = vtok.lexeme;
            }
            try variants.append(self.allocator, .{ .name = name_tok.lexeme, .ty = ty, .loc = locOf(name_tok), .tag_value = tag_value });
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            return self.fail(locOf(self.peek()), "expected ',' or '}' after union variant");
        }
        return .{ .union_enum = .{ .variants = try variants.toOwnedSlice(self.allocator), .backing = backing, .loc = loc } };
    }

    fn parseGenericTypeArg(self: *Parser) error{ Syntax, OutOfMemory }!*ast.TypeExpr {
        const saved_pos = self.pos;
        const saved_diag = self.diagnostic;
        const t_opt: ?ast.TypeExpr = self.parseType() catch null;
        if (t_opt) |t| {
            if (self.peek().kind == .comma or self.peek().kind == .r_paren) {
                return try self.allocType(t);
            }
        }
        self.pos = saved_pos;
        self.diagnostic = saved_diag;
        const e = try self.parseExpr();
        return try self.allocType(.{ .comptime_expr = e });
    }

    fn parseType(self: *Parser) error{ Syntax, OutOfMemory }!ast.TypeExpr {
        var base = try self.parsePrimaryType();
        while (self.peek().kind == .pipe) {
            const op = self.nextToken();
            const rhs = try self.parsePrimaryType();
            const lhs_ptr = try self.allocType(base);
            const rhs_ptr = try self.allocType(rhs);
            base = .{ .error_union = .{
                .lhs = lhs_ptr,
                .rhs = rhs_ptr,
                .loc = locOf(op),
            } };
        }
        return base;
    }

    fn parseTuplePattern(self: *Parser) error{ Syntax, OutOfMemory }!*PatNode {
        const open = try self.expect(.l_paren, "expected '(' in tuple pattern");
        var elems: std.ArrayList(*PatNode) = .empty;
        while (self.peek().kind != .r_paren) {
            try elems.append(self.allocator, try self.parsePatternAtom());
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
            break;
        }
        _ = try self.expect(.r_paren, "expected ')' after tuple pattern");
        if (elems.items.len < 2) return self.fail(locOf(open), "tuple pattern requires at least 2 elements");
        const node = try self.allocator.create(PatNode);
        node.* = .{ .loc = locOf(open), .kind = .{ .tuple = try elems.toOwnedSlice(self.allocator) } };
        return node;
    }

    fn parsePatternAtom(self: *Parser) error{ Syntax, OutOfMemory }!*PatNode {
        if (self.peek().kind == .l_paren) return self.parseTuplePattern();
        const id = try self.expect(.identifier, "expected binding name in tuple pattern");
        const node = try self.allocator.create(PatNode);
        if (std.mem.eql(u8, id.lexeme, "_")) {
            node.* = .{ .loc = locOf(id), .kind = .ignore };
        } else {
            node.* = .{ .loc = locOf(id), .kind = .{ .ident = id.lexeme } };
        }
        return node;
    }

    fn emitPatternBindings(self: *Parser, pat: *const PatNode, base: *ast.Expr, is_const: bool) error{OutOfMemory}!void {
        switch (pat.kind) {
            .ignore => {},
            .ident => |name| {
                const stmt = try self.makeStmt(pat.loc, .{ .var_decl = .{
                    .is_const = is_const,
                    .name = name,
                    .ty = null,
                    .init = base,
                    .synthetic = true,
                } });
                try self.pending_stmts.append(self.allocator, stmt);
            },
            .tuple => |elems| {
                for (elems, 0..) |el, i| {
                    const seg = try std.fmt.allocPrint(self.allocator, "{d}", .{i});
                    const field_expr = try self.makeExpr(el.loc, .{ .field = .{ .base = base, .name = seg } });
                    try self.emitPatternBindings(el, field_expr, is_const);
                }
            },
        }
    }

    fn desugarTupleDecl(self: *Parser, loc: ast.Loc, is_const: bool, pat: *const PatNode, ty: ?ast.TypeExpr, init_expr: *ast.Expr) error{OutOfMemory}!*ast.Stmt {
        const temp_name = try std.fmt.allocPrint(self.allocator, "__klang_tup_{d}", .{self.temp_counter});
        self.temp_counter += 1;
        const temp_stmt = try self.makeStmt(loc, .{ .var_decl = .{
            .is_const = true,
            .name = temp_name,
            .ty = ty,
            .init = init_expr,
        } });
        const base = try self.makeExpr(loc, .{ .ident = temp_name });
        try self.emitPatternBindings(pat, base, is_const);
        return temp_stmt;
    }

    fn emitParamPatternBindings(self: *Parser, out: *std.ArrayList(ast.Stmt), pat: *const PatNode, base: *ast.Expr) error{OutOfMemory}!void {
        switch (pat.kind) {
            .ignore => {},
            .ident => |name| {
                const stmt = try self.makeStmt(pat.loc, .{ .var_decl = .{
                    .is_const = true,
                    .name = name,
                    .ty = null,
                    .init = base,
                    .synthetic = true,
                } });
                try out.append(self.allocator, stmt.*);
            },
            .tuple => |elems| {
                for (elems, 0..) |el, i| {
                    const seg = try std.fmt.allocPrint(self.allocator, "{d}", .{i});
                    const field_expr = try self.makeExpr(el.loc, .{ .field = .{ .base = base, .name = seg } });
                    try self.emitParamPatternBindings(out, el, field_expr);
                }
            },
        }
    }

    fn prependDestructuredParams(self: *Parser, body: *ast.Block, start_len: usize) error{OutOfMemory}!void {
        if (self.destructured_params.items.len <= start_len) return;
        const patterns = self.destructured_params.items[start_len..];
        var prefix: std.ArrayList(ast.Stmt) = .empty;
        for (patterns) |dp| {
            const base = try self.makeExpr(dp.pattern.loc, .{ .ident = dp.synthetic_name });
            try self.emitParamPatternBindings(&prefix, dp.pattern, base);
        }
        if (prefix.items.len > 0) {
            const stmts = try self.allocator.alloc(ast.Stmt, prefix.items.len + body.stmts.len);
            for (prefix.items, 0..) |s, i| stmts[i] = s;
            for (body.stmts, 0..) |s, i| stmts[prefix.items.len + i] = s;
            body.stmts = stmts;
        }
        self.destructured_params.shrinkRetainingCapacity(start_len);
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
                return self.fail(locOf(open), "unterminated block: expected '}'");
            }
            try stmts.append(self.allocator, (try self.parseStmt()).*);
            while (self.pending_stmts.items.len > 0) {
                const extra = self.pending_stmts.orderedRemove(0);
                try stmts.append(self.allocator, extra.*);
            }
        }
        const block = try self.allocator.create(ast.Block);
        block.* = .{
            .stmts = try stmts.toOwnedSlice(self.allocator),
            .loc = locOf(open),
        };
        return block;
    }

    fn parseForStmt(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Stmt {
        const for_tok = try self.expect(.keyword_for, "expected 'for'");
        const loc = locOf(for_tok);
        const iterable = try self.parseExpr();
        _ = try self.expect(.keyword_as, "expected 'as' in for loop");
        const item_tok = try self.expect(.identifier, "expected loop variable name");
        _ = try self.expect(.colon, "expected ':' after loop variable name");
        var item_ty: ?ast.TypeExpr = null;
        if (!(self.peek().kind == .identifier and std.mem.eql(u8, self.peek().lexeme, "_"))) {
            item_ty = try self.parseType();
        } else {
            _ = self.nextToken();
        }
        var index_name: ?[]const u8 = null;
        var index_ty: ?ast.TypeExpr = null;
        if (self.peek().kind == .comma) {
            _ = self.nextToken();
            const idx_tok = try self.expect(.identifier, "expected index variable name");
            index_name = idx_tok.lexeme;
            _ = try self.expect(.colon, "expected ':' after index variable name");
            if (self.peek().kind == .identifier and std.mem.eql(u8, self.peek().lexeme, "_")) {
                _ = self.nextToken();
            } else {
                index_ty = try self.parseType();
            }
        }
        const body = try self.parseBlock();
        return self.makeStmt(loc, .{ .for_stmt = .{
            .iterable = iterable,
            .item_name = item_tok.lexeme,
            .item_ty = item_ty,
            .index_name = index_name,
            .index_ty = index_ty,
            .body = body,
        } });
    }

    fn parseStmt(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Stmt {
        const tok = self.peek();
        const loc = locOf(tok);
        switch (tok.kind) {
            .semicolon => return self.fail(loc, "semicolons are not allowed in klang"),
            .keyword_thread_local => return self.fail(loc, "thread_local is only allowed at top level"),
            .keyword_var, .keyword_const => {
                const is_const = tok.kind == .keyword_const;
                _ = self.nextToken();
                if (self.peek().kind == .l_paren) {
                    const pat = try self.parseTuplePattern();
                    var ty: ?ast.TypeExpr = null;
                    if (self.peek().kind == .colon) {
                        _ = self.nextToken();
                        ty = try self.parseType();
                    }
                    if (ty == null) {
                        return self.fail(loc, "tuple destructuring requires an explicit type annotation");
                    }
                    _ = try self.expect(.eq, "expected '=' in declaration");
                    const init_expr = try self.parseExpr();
                    try self.checkNoSemicolon();
                    return try self.desugarTupleDecl(loc, is_const, pat, ty, init_expr);
                }
                const name_tok = try self.expect(.identifier, "expected variable name");
                var ty: ?ast.TypeExpr = null;
                if (self.peek().kind == .colon) {
                    _ = self.nextToken();
                    ty = try self.parseType();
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
                if (self.peek().kind != .r_brace and self.peek().kind != .eof and self.peek().kind != .comma) {
                    if (self.peek().kind == .keyword_union) {
                        const te = try self.parsePrimaryType();
                        const te_ptr = try self.allocType(te);
                        value = try self.makeExpr(loc, .{ .type_expr = te_ptr });
                    } else {
                        value = try self.parseExpr();
                    }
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
                self.nesting += 1;
                const cond = try self.parseExpr();
                self.nesting -= 1;
                _ = try self.expect(.r_paren, "expected ')' after while condition");
                const body = try self.parseBlock();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .while_stmt = .{ .cond = cond, .body = body } });
            },
            .keyword_for => {
                const stmt = try self.parseForStmt();
                try self.checkNoSemicolon();
                return stmt;
            },
            .keyword_break => {
                _ = self.nextToken();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .break_stmt);
            },
            .keyword_continue => {
                _ = self.nextToken();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .continue_stmt);
            },
            .keyword_unreachable => {
                _ = self.nextToken();
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .unreachable_stmt);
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
            else => {
                const expr = try self.parseExpr();
                if (isAssignOp(self.peek().kind)) {
                    const op_tok = self.nextToken();
                    const value = try self.parseExpr();
                    try self.checkNoSemicolon();
                    return self.makeStmt(loc, .{ .assign = .{
                        .target = expr,
                        .op = assignOpFromToken(op_tok.kind).?,
                        .value = value,
                    } });
                }
                try self.checkNoSemicolon();
                return self.makeStmt(loc, .{ .expr_stmt = expr });
            },
        }
    }

    fn parseIfStmt(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Stmt {
        const if_tok = try self.expect(.keyword_if, "expected 'if'");
        const loc = locOf(if_tok);
        _ = try self.expect(.l_paren, "expected '(' after 'if'");
        self.nesting += 1;
        const cond = try self.parseExpr();
        self.nesting -= 1;
        _ = try self.expect(.r_paren, "expected ')' after if condition");
        if (self.peek().kind != .l_brace) {
            return self.fail(locOf(self.peek()), "expected block after if condition");
        }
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
        return self.parseRange();
    }

    fn parseRange(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const lhs = try self.parseOr();
        if (self.peek().kind == .dot_dot and self.canContinue()) {
            const tok = self.nextToken();
            var end: ?*ast.Expr = null;
            switch (self.peek().kind) {
                .r_bracket, .keyword_as, .comma, .r_paren, .r_brace, .l_brace, .eof, .semicolon => {},
                else => end = try self.parseOr(),
            }
            return self.makeExpr(locOf(tok), .{ .range = .{ .start = lhs, .end = end } });
        }
        return lhs;
    }

    fn parseOr(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseAnd();
        while (self.peek().kind == .pipe_pipe and self.canContinue()) {
            const op_tok = self.nextToken();
            const rhs = try self.parseAnd();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = .or_op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseAnd(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseEquality();
        while (self.peek().kind == .amp_amp and self.canContinue()) {
            const op_tok = self.nextToken();
            const rhs = try self.parseEquality();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = .and_op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseEquality(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseComparison();
        while (self.canContinue()) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .eq_eq => .eq,
                .not_eq => .ne,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseComparison();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseComparison(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseBitOr();
        while (self.canContinue()) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .lt => .lt,
                .le => .le,
                .gt => .gt,
                .ge => .ge,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseBitOr();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseBitOr(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseBitXor();
        while (self.peek().kind == .pipe and self.canContinue()) {
            const op_tok = self.nextToken();
            const rhs = try self.parseBitXor();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = .bit_or, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseBitXor(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseBitAnd();
        while (self.peek().kind == .caret and self.canContinue()) {
            const op_tok = self.nextToken();
            const rhs = try self.parseBitAnd();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = .bit_xor, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseBitAnd(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseShift();
        while (self.peek().kind == .amp and self.canContinue()) {
            const op_tok = self.nextToken();
            const rhs = try self.parseShift();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = .bit_and, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseShift(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseAdd();
        while (self.canContinue()) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .shl => .shl,
                .shr => .shr,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseAdd();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseAdd(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseMul();
        while (self.canContinue()) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .plus => .add,
                .minus => .sub,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseMul();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseMul(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var lhs = try self.parseUnary();
        while (self.canContinue()) {
            const op: ast.BinaryOp = switch (self.peek().kind) {
                .star => .mul,
                .slash => .div,
                .percent => .mod,
                else => break,
            };
            const op_tok = self.nextToken();
            const rhs = try self.parseUnary();
            lhs = try self.makeExpr(locOf(op_tok), .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseUnary(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const tok = self.peek();
        if (tok.kind == .minus or tok.kind == .bang or tok.kind == .tilde or tok.kind == .amp or tok.kind == .star) {
            _ = self.nextToken();
            const operand = try self.parseUnary();
            const op: ast.UnaryOp = switch (tok.kind) {
                .minus => .neg,
                .bang => .not,
                .tilde => .bit_not,
                .amp => .addr_of,
                .star => .deref,
                else => unreachable,
            };
            return self.makeExpr(locOf(tok), .{ .unary = .{ .op = op, .operand = operand } });
        }
        return self.parsePostfix();
    }

    fn parseArgs(self: *Parser) error{ Syntax, OutOfMemory }![]const *ast.Expr {
        _ = try self.expect(.l_paren, "expected '('");
        self.nesting += 1;
        defer self.nesting -= 1;
        var args: std.ArrayList(*ast.Expr) = .empty;
        errdefer args.deinit(self.allocator);
        if (self.peek().kind != .r_paren) {
            while (true) {
                try args.append(self.allocator, try self.parseExpr());
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                    if (self.peek().kind == .r_paren) break;
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.r_paren, "expected ')' after arguments");
        return args.toOwnedSlice(self.allocator);
    }

    fn parseCompositeEntries(self: *Parser) error{ Syntax, OutOfMemory }![]const ast.CompositeEntry {
        _ = try self.expect(.l_brace, "expected '{'");
        self.nesting += 1;
        defer self.nesting -= 1;
        var entries: std.ArrayList(ast.CompositeEntry) = .empty;
        errdefer entries.deinit(self.allocator);
        if (self.peek().kind != .r_brace) {
            while (true) {
                const etok = self.peek();
                if (etok.kind == .dot and self.peekAt(1).kind == .identifier) {
                    _ = self.nextToken();
                    const name_tok = try self.expect(.identifier, "expected field name after '.'");
                    var value: ?*ast.Expr = null;
                    if (self.peek().kind == .eq) {
                        _ = self.nextToken();
                        value = try self.parseExpr();
                    }
                    try entries.append(self.allocator, .{
                        .name = name_tok.lexeme,
                        .value = value,
                        .loc = locOf(name_tok),
                    });
                } else {
                    const value = try self.parseExpr();
                    try entries.append(self.allocator, .{
                        .name = null,
                        .value = value,
                        .loc = value.loc,
                    });
                }
                if (self.peek().kind == .comma) {
                    _ = self.nextToken();
                    if (self.peek().kind == .r_brace) break;
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.r_brace, "expected '}' after composite literal");
        return entries.toOwnedSlice(self.allocator);
    }

    fn parseSwitch(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const switch_tok = try self.expect(.keyword_switch, "expected 'switch'");
        _ = try self.expect(.l_paren, "expected '(' after 'switch'");
        self.nesting += 1;
        const scrutinee = try self.parseExpr();
        self.nesting -= 1;
        _ = try self.expect(.r_paren, "expected ')' after switch scrutinee");
        _ = try self.expect(.l_brace, "expected '{' after switch");
        var prongs: std.ArrayList(ast.Prong) = .empty;
        errdefer prongs.deinit(self.allocator);
        while (true) {
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            if (self.peek().kind == .eof) {
                return self.fail(locOf(switch_tok), "unterminated switch: expected '}'");
            }
            const ptok = self.peek();
            const ploc = locOf(ptok);
            var pattern: ast.Pattern = undefined;
            switch (ptok.kind) {
                .dot => {
                    _ = self.nextToken();
                    const tag_tok = try self.expect(.identifier, "expected tag name after '.' in switch pattern");
                    pattern = .{ .tag = tag_tok.lexeme };
                },
                .identifier => {
                    _ = self.nextToken();
                    _ = try self.expect(.dot, "expected '.' after type name in switch pattern");
                    var last_tok = try self.expect(.identifier, "expected tag name after '.' in switch pattern");
                    while (self.peek().kind == .dot) {
                        _ = self.nextToken();
                        last_tok = try self.expect(.identifier, "expected tag name after '.' in switch pattern");
                    }
                    pattern = .{ .tag = last_tok.lexeme };
                },
                .int_literal => {
                    _ = self.nextToken();
                    if (self.peek().kind == .dot_dot_dot) {
                        _ = self.nextToken();
                        const end_tok = try self.expect(.int_literal, "expected integer after '...' in switch range");
                        pattern = .{ .int_range = .{ .start = ptok.lexeme, .end = end_tok.lexeme } };
                    } else {
                        pattern = .{ .int_lit = ptok.lexeme };
                    }
                },
                .keyword_else => {
                    _ = self.nextToken();
                    pattern = .else_pattern;
                },
                else => return self.fail(ploc, "expected switch pattern"),
            }
            var capture: ?[]const u8 = null;
            if (self.peek().kind == .keyword_as) {
                _ = self.nextToken();
                const cap_tok = try self.expect(.identifier, "expected capture name after 'as'");
                capture = cap_tok.lexeme;
            }
            _ = try self.expect(.fat_arrow, "expected '=>' in switch case");
            if (self.peek().kind == .pipe) {
                return self.fail(locOf(self.peek()), "switch payload capture uses 'as name =>' syntax, not '|name|'");
            }
            var body: ast.ProngBody = undefined;
            if (self.peek().kind == .keyword_return) {
                _ = self.nextToken();
                var value: ?*ast.Expr = null;
                if (self.peek().kind != .comma and self.peek().kind != .r_brace and self.peek().kind != .eof) {
                    value = try self.parseExpr();
                }
                body = .{ .return_stmt = value };
            } else if (self.peek().kind == .keyword_unreachable) {
                _ = self.nextToken();
                body = .unreachable_prong;
            } else if (self.peek().kind == .l_brace) {
                body = .{ .block = try self.parseBlock() };
            } else {
                body = .{ .expr = try self.parseExpr() };
            }
            try prongs.append(self.allocator, .{
                .pattern = pattern,
                .capture = capture,
                .body = body,
                .loc = ploc,
            });
            if (self.peek().kind == .comma) {
                _ = self.nextToken();
                continue;
            }
            if (self.peek().kind == .r_brace) {
                _ = self.nextToken();
                break;
            }
            return self.fail(locOf(self.peek()), "expected ',' or '}' after switch case");
        }
        return self.makeExpr(locOf(switch_tok), .{ .switch_expr = .{
            .scrutinee = scrutinee,
            .prongs = try prongs.toOwnedSlice(self.allocator),
        } });
    }

    fn parsePostfix(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        var expr = try self.parsePrimary();
        while (self.canContinue()) {
            const tok = self.peek();
            if (tok.kind == .l_paren) {
                const loc = expr.loc;
                if (try self.exprAsPath(expr)) |path| {
                    if (std.mem.eql(u8, path, "std.ArrayList") or std.mem.eql(u8, path, "ArrayList") or std.mem.eql(u8, path, "std.ArrayListUnmanaged") or std.mem.eql(u8, path, "ArrayListUnmanaged") or std.mem.eql(u8, path, "std.sync.Atomic") or std.mem.eql(u8, path, "std.sync.Channel")) {
                        _ = self.nextToken();
                        self.nesting += 1;
                        var targs: std.ArrayList(*ast.TypeExpr) = .empty;
                        if (self.peek().kind != .r_paren) {
                            while (true) {
                                const targ = try self.parseType();
                                try targs.append(self.allocator, try self.allocType(targ));
                                if (self.peek().kind == .comma) {
                                    _ = self.nextToken();
                                    continue;
                                }
                                break;
                            }
                        }
                        self.nesting -= 1;
                        _ = try self.expect(.r_paren, "expected ')' after type arguments");
                        expr = try self.makeExpr(loc, .{ .generic_type_value = .{
                            .name = path,
                            .args = try targs.toOwnedSlice(self.allocator),
                        } });
                        continue;
                    }
                    const saved_pos = self.pos;
                    const saved_nest = self.nesting;
                    const saved_diag = self.diagnostic;
                    _ = self.nextToken();
                    self.nesting += 1;
                    var targs: std.ArrayList(*ast.TypeExpr) = .empty;
                    var ok = true;
                    if (self.peek().kind != .r_paren) {
                        while (true) {
                            const targ = self.parseGenericTypeArg() catch {
                                ok = false;
                                break;
                            };
                            try targs.append(self.allocator, targ);
                            if (self.peek().kind == .comma) {
                                _ = self.nextToken();
                                continue;
                            }
                            break;
                        }
                    }
                    self.nesting -= 1;
                    if (ok and self.peek().kind == .r_paren) {
                        _ = self.nextToken();
                        const next_kind = self.peek().kind;
                        if (next_kind == .dot or next_kind == .l_brace) {
                            const args_slice = try targs.toOwnedSlice(self.allocator);
                            if (next_kind == .l_brace) {
                                const entries = try self.parseCompositeEntries();
                                expr = try self.makeExpr(loc, .{ .generic_composite = .{
                                    .name = path,
                                    .args = args_slice,
                                    .entries = entries,
                                } });
                            } else {
                                expr = try self.makeExpr(loc, .{ .generic_type_value = .{
                                    .name = path,
                                    .args = args_slice,
                                } });
                            }
                            continue;
                        }
                    }
                    self.pos = saved_pos;
                    self.nesting = saved_nest;
                    self.diagnostic = saved_diag;
                }
                const args = try self.parseArgs();
                switch (expr.kind) {
                    .ident => |name| {
                        expr = try self.makeExpr(loc, .{ .call = .{ .callee = name, .args = args } });
                    },
                    else => return self.fail(loc, "only named functions can be called"),
                }
            } else if (tok.kind == .l_bracket) {
                _ = self.nextToken();
                self.nesting += 1;
                var index: *ast.Expr = undefined;
                if (self.peek().kind == .dot_dot) {
                    const dot_tok = self.nextToken();
                    var end: ?*ast.Expr = null;
                    if (self.peek().kind != .r_bracket) end = try self.parseOr();
                    index = try self.makeExpr(locOf(dot_tok), .{ .range = .{ .start = null, .end = end } });
                } else {
                    index = try self.parseExpr();
                }
                self.nesting -= 1;
                _ = try self.expect(.r_bracket, "expected ']' after index");
                expr = try self.makeExpr(expr.loc, .{ .index = .{ .base = expr, .index = index } });
            } else if (tok.kind == .dot) {
                _ = self.nextToken();
                if (self.peek().kind == .float_literal) {
                    const ftok = self.nextToken();
                    var segs = std.mem.splitScalar(u8, ftok.lexeme, '.');
                    var any = false;
                    while (segs.next()) |seg| {
                        if (seg.len == 0) return self.fail(locOf(ftok), "expected identifier after '.'");
                        for (seg) |ch| {
                            if (!(ch >= '0' and ch <= '9')) return self.fail(locOf(ftok), "expected identifier after '.'");
                        }
                        expr = try self.makeExpr(expr.loc, .{ .field = .{ .base = expr, .name = seg } });
                        any = true;
                    }
                    if (!any) return self.fail(locOf(ftok), "expected identifier after '.'");
                    continue;
                }
                const name_tok = if (self.peek().kind == .int_literal)
                    self.nextToken()
                else
                    try self.expect(.identifier, "expected identifier after '.'");
                if (self.peek().kind == .l_paren) {
                    const base_path = try self.exprAsPath(expr);
                    if (base_path != null and std.mem.eql(u8, base_path.?, "std") and (std.mem.eql(u8, name_tok.lexeme, "ArrayList") or std.mem.eql(u8, name_tok.lexeme, "ArrayListUnmanaged"))) {
                        expr = try self.makeExpr(expr.loc, .{ .field = .{
                            .base = expr,
                            .name = name_tok.lexeme,
                        } });
                        continue;
                    }
                    if (base_path != null and std.mem.eql(u8, base_path.?, "std.sync") and (std.mem.eql(u8, name_tok.lexeme, "Atomic") or std.mem.eql(u8, name_tok.lexeme, "Channel"))) {
                        expr = try self.makeExpr(expr.loc, .{ .field = .{
                            .base = expr,
                            .name = name_tok.lexeme,
                        } });
                        continue;
                    }
                    const args = try self.parseArgs();
                    expr = try self.makeExpr(expr.loc, .{ .method_call = .{
                        .receiver = expr,
                        .name = name_tok.lexeme,
                        .args = args,
                    } });
                } else {
                    expr = try self.makeExpr(expr.loc, .{ .field = .{
                        .base = expr,
                        .name = name_tok.lexeme,
                    } });
                }
            } else if (tok.kind == .l_brace) {
                const path = try self.exprAsPath(expr) orelse break;
                const entries = try self.parseCompositeEntries();
                expr = try self.makeExpr(expr.loc, .{ .composite = .{
                    .type_name = path,
                    .entries = entries,
                } });
            } else break;
        }
        return expr;
    }

    fn exprAsPath(self: *Parser, expr: *const ast.Expr) error{OutOfMemory}!?[]const u8 {
        switch (expr.kind) {
            .ident => |name| return name,
            .field => |f| {
                const base = try self.exprAsPath(f.base) orelse return null;
                return try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ base, f.name });
            },
            else => return null,
        }
    }

    fn parsePrimary(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const tok = self.nextToken();
        const loc = locOf(tok);
        switch (tok.kind) {
            .int_literal, .float_literal => {
                const next_tok = self.peek();
                if (self.pos < self.tokens.len and tokensAdjacent(tok, next_tok) and next_tok.kind == .identifier) {
                    return self.fail(locOf(next_tok), "unexpected token");
                }
                if (tok.kind == .int_literal) return self.makeExpr(loc, .{ .int_lit = tok.lexeme });
                return self.makeExpr(loc, .{ .float_lit = tok.lexeme });
            },
            .string_literal => return self.makeExpr(loc, .{ .string_lit = tok.lexeme }),
            .keyword_true => return self.makeExpr(loc, .{ .bool_lit = true }),
            .keyword_false => return self.makeExpr(loc, .{ .bool_lit = false }),
            .identifier => {
                if (std.mem.eql(u8, tok.lexeme, "undefined")) {
                    return self.makeExpr(loc, .undefined_lit);
                }
                return self.makeExpr(loc, .{ .ident = tok.lexeme });
            },
            .keyword_switch => {
                self.pos -= 1;
                return self.parseSwitch();
            },
            .keyword_if => return self.fail(loc, "if is a statement and cannot be used as an expression"),
            .keyword_fn => {
                self.pos -= 1;
                return self.parseFuncLit();
            },
            .keyword_comptime => {
                const inner = try self.parseExpr();
                return self.makeExpr(loc, .{ .comptime_expr = inner });
            },
            .dot => {
                if (self.peek().kind == .l_brace) {
                    const entries = try self.parseCompositeEntries();
                    return self.makeExpr(loc, .{ .composite = .{ .type_name = null, .entries = entries } });
                }
                const name_tok = try self.expect(.identifier, "expected tag name or '{' after '.'");
                return self.makeExpr(loc, .{ .enum_lit = name_tok.lexeme });
            },
            .l_paren => {
                self.nesting += 1;
                const first = try self.parseExpr();
                if (self.peek().kind == .comma) {
                    var elems: std.ArrayList(*ast.Expr) = .empty;
                    errdefer elems.deinit(self.allocator);
                    try elems.append(self.allocator, first);
                    while (self.peek().kind == .comma) {
                        _ = self.nextToken();
                        if (self.peek().kind == .r_paren) break;
                        try elems.append(self.allocator, try self.parseExpr());
                    }
                    _ = try self.expect(.r_paren, "expected ')' after tuple literal");
                    self.nesting -= 1;
                    if (elems.items.len < 2) return self.fail(loc, "tuple literal requires at least 2 elements");
                    return self.makeExpr(loc, .{ .tuple_lit = .{ .elems = try elems.toOwnedSlice(self.allocator) } });
                }
                self.nesting -= 1;
                _ = try self.expect(.r_paren, "expected ')'");
                return first;
            },
            else => return self.fail(loc, "expected expression"),
        }
    }

    fn parseFuncLit(self: *Parser) error{ Syntax, OutOfMemory }!*ast.Expr {
        const fn_tok = try self.expect(.keyword_fn, "expected 'fn'");
        var params: std.ArrayList(ast.Param) = .empty;
        errdefer params.deinit(self.allocator);
        const destructured_start = self.destructured_params.items.len;
        var unused_varargs = false;
        try self.parseParamList(&params, false, &unused_varargs, true);
        const ret_ty = try self.parseOptionalReturnType(locOf(fn_tok));
        const body = try self.parseBlock();
        try self.prependDestructuredParams(body, destructured_start);
        return self.makeExpr(locOf(fn_tok), .{ .func_lit = .{
            .params = try params.toOwnedSlice(self.allocator),
            .return_type = ret_ty,
            .body = body,
        } });
    }
};

fn isAssignOp(kind: lexer.TokenKind) bool {
    return switch (kind) {
        .eq, .plus_eq, .minus_eq, .star_eq, .slash_eq, .percent_eq, .amp_eq, .pipe_eq, .caret_eq, .shl_eq, .shr_eq => true,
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
        .amp_eq => .bit_and,
        .pipe_eq => .bit_or,
        .caret_eq => .bit_xor,
        .shl_eq => .shl,
        .shr_eq => .shr,
        else => null,
    };
}

test "parse hello world program" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = Parser.init(a, "fn main() struct {} {\n    std.io.println(\"Hello, klang!\")\n}\n");
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 1), program.funcs.len);
    try std.testing.expectEqualStrings("main", program.funcs[0].name);
    try std.testing.expect(program.funcs[0].return_type == .empty_struct);
    try std.testing.expectEqual(@as(usize, 1), program.funcs[0].body.stmts.len);
    const expr_stmt = program.funcs[0].body.stmts[0].kind.expr_stmt;
    const mc = expr_stmt.kind.method_call;
    try std.testing.expectEqualStrings("println", mc.name);
    const recv = mc.receiver.kind.field;
    try std.testing.expectEqualStrings("io", recv.name);
    try std.testing.expectEqualStrings("std", recv.base.kind.ident);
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
        \\fn main() struct {} {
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

    var p = Parser.init(arena.allocator(), "fn main() struct {} {\n    std.io.println(\"x\");\n}\n");
    try std.testing.expectError(error.Syntax, p.parse());
    try std.testing.expectEqualStrings("semicolons are not allowed in klang", p.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 2), p.diagnostic.?.line);
    try std.testing.expectEqual(@as(u32, 24), p.diagnostic.?.col);
}

test "parse rejects unterminated block" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var p = Parser.init(arena.allocator(), "fn main() struct {} {\n");
    try std.testing.expectError(error.Syntax, p.parse());
    try std.testing.expectEqualStrings("unterminated block: expected '}'", p.diagnostic.?.message);
}

test "parse slice type" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = Parser.init(a, "fn main() struct {} {\n    const s: []const u8 = \"hi\"\n}\n");
    const program = try p.parse();
    const decl = program.funcs[0].body.stmts[0].kind.var_decl;
    const slice_ty = decl.ty.?.slice;
    try std.testing.expect(slice_ty.is_const);
    try std.testing.expectEqualStrings("u8", slice_ty.elem.named.name);
}

test "parse interface declaration and static method calls" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\interface Reader {
        \\    fn read(self: *Self, buf: []u8) Result(usize, ReadError)
        \\    fn close(self: *Self) struct {}
        \\}
        \\fn main() struct {} {
        \\    const v: i64 = i64.from(1)
        \\    const r: Reader = Reader.from(File, &f)
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 1), program.interfaces.len);
    const iface = program.interfaces[0];
    try std.testing.expectEqualStrings("Reader", iface.name);
    try std.testing.expectEqual(@as(usize, 2), iface.methods.len);
    try std.testing.expectEqualStrings("read", iface.methods[0].name);
    try std.testing.expectEqual(@as(usize, 2), iface.methods[0].params.len);
    try std.testing.expectEqualStrings("Self", iface.methods[0].params[0].ty.pointer.elem.named.name);
    try std.testing.expectEqualStrings("close", iface.methods[1].name);
    try std.testing.expect(iface.methods[1].return_type == .empty_struct);
    const stmt = program.funcs[0].body.stmts[1].kind.var_decl;
    const mc = stmt.init.kind.method_call;
    try std.testing.expectEqualStrings("from", mc.name);
    try std.testing.expectEqualStrings("Reader", mc.receiver.kind.ident);
}

test "parse generic function where constraint and if statement" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn main() struct {} {
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    const max_fn = program.funcs[0];
    try std.testing.expectEqualStrings("max", max_fn.name);
    try std.testing.expectEqual(@as(usize, 3), max_fn.params.len);
    try std.testing.expect(max_fn.params[0].is_comptime);
    try std.testing.expectEqualStrings("Ordered", max_fn.params[0].constraint.?);
    try std.testing.expect(max_fn.params[0].ty == .type_kw);
    try std.testing.expectEqualStrings("T", max_fn.return_type.named.name);
    const ifs = max_fn.body.stmts[0].kind.if_stmt;
    try std.testing.expectEqualStrings("gt", ifs.cond.kind.method_call.name);
    const then_ret = ifs.then_block.stmts[0].kind.return_stmt.?;
    try std.testing.expectEqualStrings("a", then_ret.kind.ident);
    const final_ret = max_fn.body.stmts[1].kind.return_stmt.?;
    try std.testing.expectEqualStrings("b", final_ret.kind.ident);

    const bad =
        \\fn f() i32 {
        \\    const x: i32 = if (true) 1 else 2
        \\    return x
        \\}
        \\
    ;
    var bp = Parser.init(a, bad);
    try std.testing.expectError(error.Syntax, bp.parse());
    try std.testing.expectEqualStrings("if is a statement and cannot be used as an expression", bp.diagnostic.?.message);
}

test "parse from-import statements and dotted types" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\from github.com/user1/app import net/http as http
        \\from self import tcp as tcp
        \\from http2 import client as client2
        \\fn main() struct {} {
        \\    var p: http.Point = http.Point{ .x = 1 }
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    p.file_id = 2;
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 3), program.imports.len);
    try std.testing.expectEqualStrings("github.com/user1/app", program.imports[0].module);
    try std.testing.expectEqualStrings("net/http", program.imports[0].file);
    try std.testing.expectEqualStrings("http", program.imports[0].alias);
    try std.testing.expect(!program.imports[0].is_self);
    try std.testing.expectEqualStrings("self", program.imports[1].module);
    try std.testing.expect(program.imports[1].is_self);
    try std.testing.expectEqualStrings("tcp", program.imports[1].file);
    try std.testing.expectEqualStrings("http2", program.imports[2].module);
    try std.testing.expectEqualStrings("client", program.imports[2].file);
    try std.testing.expectEqualStrings("client2", program.imports[2].alias);
    try std.testing.expectEqual(@as(u32, 2), program.imports[0].file_id);
    const main_fn = program.funcs[0];
    const var_decl = main_fn.body.stmts[0].kind.var_decl;
    try std.testing.expectEqualStrings("http.Point", var_decl.ty.?.named.name);
    try std.testing.expectEqualStrings("http.Point", var_decl.init.kind.composite.type_name.?);
}

test "parse import paths with keyword and digit segments" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\from github.com/1user/for import net/http as http
        \\from self import for as forfile
        \\
    ;
    var ok = Parser.init(a, src);
    const program = try ok.parse();
    try std.testing.expectEqual(@as(usize, 2), program.imports.len);
    try std.testing.expectEqualStrings("github.com/1user/for", program.imports[0].module);
    try std.testing.expectEqualStrings("net/http", program.imports[0].file);
    try std.testing.expectEqualStrings("http", program.imports[0].alias);
    try std.testing.expectEqualStrings("for", program.imports[1].file);
    try std.testing.expectEqualStrings("forfile", program.imports[1].alias);

    var old = Parser.init(a, "import \"github.com/user1/http\"\n");
    try std.testing.expectError(error.Syntax, old.parse());
    try std.testing.expectEqualStrings("'import' declarations were replaced by 'from <module> import <file> as <alias>'", old.diagnostic.?.message);

    var old_group = Parser.init(a, "import (\n    \"github.com/user1/http\"\n)\n");
    try std.testing.expectError(error.Syntax, old_group.parse());
    try std.testing.expectEqualStrings("'import' declarations were replaced by 'from <module> import <file> as <alias>'", old_group.diagnostic.?.message);

    var missing_as = Parser.init(a, "from self import util\n");
    try std.testing.expectError(error.Syntax, missing_as.parse());
    try std.testing.expectEqualStrings("expected 'as <alias>' in from-import declaration", missing_as.diagnostic.?.message);

    var with_ext = Parser.init(a, "from self import util.klang as util\n");
    try std.testing.expectError(error.Syntax, with_ext.parse());
    try std.testing.expectEqualStrings("import file path must not include the '.klang' extension", with_ext.diagnostic.?.message);

    var self_alias = Parser.init(a, "from self import util as self\n");
    try std.testing.expectError(error.Syntax, self_alias.parse());
    try std.testing.expectEqualStrings("import alias cannot be 'self'", self_alias.diagnostic.?.message);

    var keyword_file = Parser.init(a, "from self import as as as_mod\nfrom self import import as imp_mod\n");
    const keyword_prog = try keyword_file.parse();
    try std.testing.expectEqual(@as(usize, 2), keyword_prog.imports.len);
    try std.testing.expectEqualStrings("as", keyword_prog.imports[0].file);
    try std.testing.expectEqualStrings("as_mod", keyword_prog.imports[0].alias);
    try std.testing.expectEqualStrings("import", keyword_prog.imports[1].file);
    try std.testing.expectEqualStrings("imp_mod", keyword_prog.imports[1].alias);

    var keyword_module = Parser.init(a, "from github.com/user1/as/import import as as as_mod\n");
    const keyword_module_prog = try keyword_module.parse();
    try std.testing.expectEqual(@as(usize, 1), keyword_module_prog.imports.len);
    try std.testing.expectEqualStrings("github.com/user1/as/import", keyword_module_prog.imports[0].module);
    try std.testing.expectEqualStrings("as", keyword_module_prog.imports[0].file);
    try std.testing.expectEqualStrings("as_mod", keyword_module_prog.imports[0].alias);

    var from_alias = Parser.init(a, "from self import util as from\n");
    try std.testing.expectError(error.Syntax, from_alias.parse());
    try std.testing.expectEqualStrings("import alias cannot be 'from'", from_alias.diagnostic.?.message);

    var spaced_module = Parser.init(a, "from se lf import util as util\n");
    try std.testing.expectError(error.Syntax, spaced_module.parse());
    try std.testing.expectEqualStrings("expected 'import' in from-import declaration", spaced_module.diagnostic.?.message);

    var spaced_file = Parser.init(a, "from self import net /http as http\n");
    try std.testing.expectError(error.Syntax, spaced_file.parse());
    try std.testing.expectEqualStrings("expected 'as <alias>' in from-import declaration", spaced_file.diagnostic.?.message);

    var dot_path = Parser.init(a, "from self import ./util as util\n");
    try std.testing.expectError(error.Syntax, dot_path.parse());
    try std.testing.expectEqualStrings("invalid import file path './util'; use a clean relative path without '.', '..' or empty segments", dot_path.diagnostic.?.message);

    var dotdot_path = Parser.init(a, "from self import ../util as util\n");
    try std.testing.expectError(error.Syntax, dotdot_path.parse());
    try std.testing.expectEqualStrings("invalid import file path '../util'; use a clean relative path without '.', '..' or empty segments", dotdot_path.diagnostic.?.message);

    var leading_slash = Parser.init(a, "from self import /net/http as http\n");
    try std.testing.expectError(error.Syntax, leading_slash.parse());
    try std.testing.expectEqualStrings("invalid import file path '/net/http'; use a clean relative path without '.', '..' or empty segments", leading_slash.diagnostic.?.message);

    var double_slash = Parser.init(a, "from self import net//http as http\n");
    try std.testing.expectError(error.Syntax, double_slash.parse());
    try std.testing.expectEqualStrings("expected 'as <alias>' in from-import declaration", double_slash.diagnostic.?.message);

    var bad_module = Parser.init(a, "from ./self import util as util\n");
    try std.testing.expectError(error.Syntax, bad_module.parse());
    try std.testing.expectEqualStrings("invalid module path './self' in from-import declaration", bad_module.diagnostic.?.message);

    var extra_after = Parser.init(a, "from self import util as util extra\n");
    try std.testing.expectError(error.Syntax, extra_after.parse());
    try std.testing.expectEqualStrings("unexpected tokens after from-import declaration (one import per line)", extra_after.diagnostic.?.message);
}

test "parse pub declarations and file id" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\pub fn helper(x: i32) i32 {
        \\    return x
        \\}
        \\pub const Point = struct {
        \\    x: i32,
        \\}
        \\pub interface Reader {
        \\    fn read(self: *Self) i32
        \\}
        \\fn hidden() struct {} {
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    p.file_id = 7;
    const program = try p.parse();
    try std.testing.expect(program.funcs[0].is_pub);
    try std.testing.expectEqual(@as(u32, 7), program.funcs[0].file_id);
    try std.testing.expect(program.structs[0].is_pub);
    try std.testing.expectEqual(@as(u32, 7), program.structs[0].file_id);
    try std.testing.expect(program.interfaces[0].is_pub);
    try std.testing.expectEqual(@as(u32, 7), program.interfaces[0].file_id);
    try std.testing.expect(!program.funcs[1].is_pub);
}

test "parse struct error set switch for and pointers" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\const MyError = error{A, B}
        \\fn (self: *Point) shift(dx: i32) struct {} {
        \\    self.x += dx
        \\}
        \\fn main() struct {} {
        \\    var p: Point = .{ .x = 1, .y = 2 }
        \\    p.shift(3)
        \\    const q: Point = Point{ .x = 4, .y = 5 }
        \\    const arr: [3]i32 = .{ 1, 2, 3 }
        \\    var s: []i32 = arr[0..]
        \\    const v: i32 = s[1]
        \\    const ptr: *i32 = &v
        \\    const x: i32 = *ptr
        \\    for arr as item: i32, idx: usize {
        \\        if (item == 2) {
        \\            continue
        \\        }
        \\        break
        \\    }
        \\    const w: i32 = switch (x) {
        \\        0...3 => 1,
        \\        else => 2,
        \\    }
        \\    const r: Result(i32, MyError) = .{ .ok = w }
        \\    switch (r) {
        \\        .ok as okv => std.io.println(okv),
        \\        .err as e => std.io.println("err"),
        \\    }
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 1), program.structs.len);
    try std.testing.expectEqual(@as(usize, 2), program.structs[0].fields.len);
    try std.testing.expectEqual(@as(usize, 1), program.error_sets.len);
    try std.testing.expectEqual(@as(usize, 2), program.funcs.len);
    try std.testing.expectEqual(@as(usize, 2), program.funcs[0].params.len);
    try std.testing.expectEqualStrings("self", program.funcs[0].params[0].name);
    try std.testing.expectEqualStrings("dx", program.funcs[0].params[1].name);
}

test "parse function type and function literal" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn apply(x: i32, f: fn(i32) i32) i32 {
        \\    return f(x)
        \\}
        \\fn main() struct {} {
        \\    const g : fn(i32) i32 = fn(v: i32) i32 { return v + 1 }
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    try std.testing.expectEqual(@as(usize, 2), program.funcs.len);
    const apply_ty = program.funcs[0].params[1].ty;
    try std.testing.expect(apply_ty == .fn_type);
    try std.testing.expectEqual(@as(usize, 1), apply_ty.fn_type.params.len);
    try std.testing.expectEqualStrings("i32", apply_ty.fn_type.ret.named.name);
    const main = program.funcs[1];
    const decl = main.body.stmts[0].kind.var_decl;
    try std.testing.expect(decl.init.kind == .func_lit);
    try std.testing.expectEqual(@as(usize, 1), decl.init.kind.func_lit.params.len);
    try std.testing.expectEqualStrings("v", decl.init.kind.func_lit.params[0].name);
    try std.testing.expectEqual(@as(usize, 1), decl.init.kind.func_lit.body.stmts.len);
}

test "parse tuple type and numeric field access" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn first(p: (i32, []const u8)) i32 {
        \\    return p.0
        \\}
        \\fn main() struct {} {
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    const pty = program.funcs[0].params[0].ty;
    try std.testing.expect(pty == .tuple);
    try std.testing.expectEqual(@as(usize, 2), pty.tuple.elems.len);
    const ret = program.funcs[0].body.stmts[0].kind.return_stmt.?;
    try std.testing.expectEqualStrings("0", ret.kind.field.name);
}

test "parse chained numeric tuple field and tuple destructuring" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn main() struct {} {
        \\    const t: ((i32, i32), i32) = ((1, 2), 3)
        \\    const v: i32 = t.0.1
        \\    const (a, (b, c)): ((i32, i32), i32) = t
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    const stmts = program.funcs[0].body.stmts;
    const v_decl = stmts[1].kind.var_decl;
    const outer_field = v_decl.init.kind.field;
    try std.testing.expectEqualStrings("1", outer_field.name);
    const inner_field = outer_field.base.kind.field;
    try std.testing.expectEqualStrings("0", inner_field.name);
    try std.testing.expectEqualStrings("t", inner_field.base.kind.ident);
    try std.testing.expectEqual(@as(usize, 6), stmts.len);
    try std.testing.expectEqualStrings("__klang_tup_0", stmts[2].kind.var_decl.name);
    try std.testing.expectEqualStrings("a", stmts[3].kind.var_decl.name);
    try std.testing.expectEqualStrings("b", stmts[4].kind.var_decl.name);
    try std.testing.expectEqualStrings("c", stmts[5].kind.var_decl.name);
}

test "parse tuple literal" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn main() struct {} {
        \\    const p : (i64, []const u8) = (1, "a")
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    const init = program.funcs[0].body.stmts[0].kind.var_decl.init;
    try std.testing.expect(init.kind == .tuple_lit);
    try std.testing.expectEqual(@as(usize, 2), init.kind.tuple_lit.elems.len);
}

test "parse positional composite entries" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\fn main() struct {} {
        \\    const p: (i64, []const u8) = .{ 1, "a" }
        \\}
        \\
    ;
    var p = Parser.init(a, src);
    const program = try p.parse();
    const init = program.funcs[0].body.stmts[0].kind.var_decl.init;
    try std.testing.expect(init.kind == .composite);
    try std.testing.expectEqual(@as(usize, 2), init.kind.composite.entries.len);
    try std.testing.expect(init.kind.composite.entries[0].name == null);
    try std.testing.expect(init.kind.composite.entries[1].name == null);
}
