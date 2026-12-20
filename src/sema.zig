const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");

pub const IntType = struct {
    signed: bool,
    bits: u16,
};

pub const Type = union(enum) {
    void,
    bool_t,
    int: IntType,
    str,

    pub fn eql(a: Type, b: Type) bool {
        return switch (a) {
            .void => b == .void,
            .bool_t => b == .bool_t,
            .str => b == .str,
            .int => |ai| switch (b) {
                .int => |bi| ai.signed == bi.signed and ai.bits == bi.bits,
                else => false,
            },
        };
    }
};

pub const CallTarget = union(enum) {
    user: []const u8,
    builtin_println,
};

pub const FuncInfo = struct {
    name: []const u8,
    params: []const Type,
    ret: Type,
};

pub const Checked = struct {
    expr_types: std.AutoHashMapUnmanaged(*const ast.Expr, Type) = .empty,
    call_targets: std.AutoHashMapUnmanaged(*const ast.Expr, CallTarget) = .empty,
    decl_types: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
    param_types: std.AutoHashMapUnmanaged(*const ast.Param, Type) = .empty,
    funcs: []const FuncInfo = &.{},

    pub fn lookupFunc(self: *const Checked, name: []const u8) ?*const FuncInfo {
        for (self.funcs) |*f| {
            if (std.mem.eql(u8, f.name, name)) return f;
        }
        return null;
    }

    pub fn exprType(self: *const Checked, e: *const ast.Expr) Type {
        return self.expr_types.get(e).?;
    }
};

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
};

fn typeDesc(t: Type, buf: []u8) []const u8 {
    return switch (t) {
        .void => "void",
        .bool_t => "bool",
        .str => "[]const u8",
        .int => |it| std.fmt.bufPrint(buf, "{s}{d}", .{ if (it.signed) "i" else "u", it.bits }) catch "int",
    };
}

const VarInfo = struct {
    ty: Type,
    mutable: bool,
};

const Scope = struct {
    vars: std.StringHashMapUnmanaged(VarInfo) = .empty,
};

pub const Sema = struct {
    allocator: std.mem.Allocator,
    diagnostic: ?Diagnostic = null,
    checked: Checked = .{},
    funcs: std.ArrayList(FuncInfo) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    current_ret: Type = .void,

    fn fail(self: *Sema, loc: ast.Loc, comptime fmt: []const u8, args: anytype) error{ Semantic, OutOfMemory } {
        const msg = try std.fmt.allocPrint(self.allocator, fmt, args);
        self.diagnostic = .{ .line = loc.line, .col = loc.col, .message = msg };
        return error.Semantic;
    }

    fn resolveType(self: *Sema, te: ast.TypeExpr) error{ Semantic, OutOfMemory }!Type {
        switch (te) {
            .const_slice => |s| {
                if (!std.mem.eql(u8, s.elem, "u8")) {
                    return self.fail(s.loc, "only []const u8 slice type is supported in milestone 2", .{});
                }
                return .str;
            },
            .named => |n| {
                const name = n.name;
                if (std.mem.eql(u8, name, "void")) return .void;
                if (std.mem.eql(u8, name, "bool")) return .bool_t;
                if (std.mem.eql(u8, name, "usize")) return .{ .int = .{ .signed = false, .bits = 64 } };
                if (std.mem.eql(u8, name, "isize")) return .{ .int = .{ .signed = true, .bits = 64 } };
                if (std.mem.eql(u8, name, "f16") or std.mem.eql(u8, name, "f32") or
                    std.mem.eql(u8, name, "f64") or std.mem.eql(u8, name, "f128"))
                {
                    return self.fail(n.loc, "float types are not supported in milestone 2", .{});
                }
                if (name.len >= 2 and (name[0] == 'i' or name[0] == 'u')) {
                    const bits = std.fmt.parseInt(u16, name[1..], 10) catch {
                        return self.fail(n.loc, "unknown type '{s}'", .{name});
                    };
                    if (bits == 8 or bits == 16 or bits == 32 or bits == 64 or bits == 128) {
                        return .{ .int = .{ .signed = name[0] == 'i', .bits = bits } };
                    }
                }
                return self.fail(n.loc, "unknown type '{s}'", .{name});
            },
        }
    }

    fn pushScope(self: *Sema) error{OutOfMemory}!void {
        try self.scopes.append(self.allocator, .{});
    }

    fn popScope(self: *Sema) void {
        var scope = self.scopes.pop().?;
        scope.vars.deinit(self.allocator);
    }

    fn defineVar(self: *Sema, loc: ast.Loc, name: []const u8, info: VarInfo) error{ Semantic, OutOfMemory }!void {
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        if (scope.vars.contains(name)) {
            return self.fail(loc, "redefinition of '{s}'", .{name});
        }
        try scope.vars.put(self.allocator, name, info);
    }

    fn lookupVar(self: *Sema, name: []const u8) ?VarInfo {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].vars.get(name)) |v| return v;
        }
        return null;
    }

    fn checkIntRange(self: *Sema, loc: ast.Loc, value: u128, it: IntType) error{ Semantic, OutOfMemory }!void {
        const ok = if (it.signed) blk: {
            const max: u128 = if (it.bits == 128) (@as(u128, 1) << 127) - 1 else (@as(u128, 1) << @intCast(it.bits - 1)) - 1;
            break :blk value <= max;
        } else blk: {
            const max: u128 = if (it.bits == 128) std.math.maxInt(u128) else (@as(u128, 1) << @intCast(it.bits)) - 1;
            break :blk value <= max;
        };
        if (!ok) {
            var b: [32]u8 = undefined;
            return self.fail(loc, "integer literal {d} is out of range for type '{s}'", .{ value, typeDesc(.{ .int = it }, &b) });
        }
    }

    pub fn check(self: *Sema, program: *const ast.Program) error{ Semantic, OutOfMemory }!void {
        // Pass 1: collect function signatures.
        for (program.funcs) |*func| {
            for (self.funcs.items) |existing| {
                if (std.mem.eql(u8, existing.name, func.name)) {
                    return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                }
            }
            const ret = try self.resolveType(func.return_type);
            var param_types = try self.allocator.alloc(Type, func.params.len);
            for (func.params, 0..) |*param, i| {
                const pty = try self.resolveType(param.ty);
                if (pty == .void) {
                    return self.fail(param.loc, "parameter '{s}' cannot have type 'void'", .{param.name});
                }
                param_types[i] = pty;
                try self.checked.param_types.put(self.allocator, param, pty);
            }
            try self.funcs.append(self.allocator, .{
                .name = func.name,
                .params = param_types,
                .ret = ret,
            });
        }
        self.checked.funcs = self.funcs.items;

        // Pass 2: validate main.
        var main_func: ?*const ast.Func = null;
        for (program.funcs) |*func| {
            if (std.mem.eql(u8, func.name, "main")) main_func = func;
        }
        const main = main_func orelse {
            return self.fail(.{ .line = 1, .col = 1 }, "missing main function", .{});
        };
        if (main.params.len != 0) {
            return self.fail(main.loc, "main must take no parameters", .{});
        }
        const main_ret = try self.resolveType(main.return_type);
        if (main_ret != .void) {
            return self.fail(main.loc, "main must return void", .{});
        }

        // Pass 3: check bodies.
        for (program.funcs) |*func| {
            const info = self.lookupFuncInfo(func.name).?;
            self.current_ret = info.ret;
            try self.pushScope();
            for (func.params) |*param| {
                const pty = self.checked.param_types.get(param).?;
                try self.defineVar(param.loc, param.name, .{ .ty = pty, .mutable = false });
            }
            const terminates = try self.checkStmts(func.body.stmts);
            self.popScope();
            if (info.ret != .void and !terminates) {
                return self.fail(func.loc, "missing return in function '{s}'", .{func.name});
            }
        }
    }

    fn lookupFuncInfo(self: *Sema, name: []const u8) ?*const FuncInfo {
        for (self.funcs.items) |*f| {
            if (std.mem.eql(u8, f.name, name)) return f;
        }
        return null;
    }

    fn checkBlock(self: *Sema, block: *const ast.Block) error{ Semantic, OutOfMemory }!bool {
        try self.pushScope();
        defer self.popScope();
        return self.checkStmts(block.stmts);
    }

    fn checkStmts(self: *Sema, stmts: []const ast.Stmt) error{ Semantic, OutOfMemory }!bool {
        var terminates = false;
        for (stmts) |*stmt| {
            if (try self.checkStmt(stmt)) terminates = true;
        }
        return terminates;
    }

    fn checkStmt(self: *Sema, stmt: *const ast.Stmt) error{ Semantic, OutOfMemory }!bool {
        switch (stmt.kind) {
            .var_decl => |d| {
                var ty: Type = undefined;
                if (d.ty) |te| {
                    ty = try self.resolveType(te);
                    if (ty == .void) return self.fail(stmt.loc, "variable cannot have type 'void'", .{});
                    _ = try self.checkExprWith(d.init, ty);
                } else {
                    ty = try self.checkExpr(d.init, null);
                    if (ty == .void) return self.fail(stmt.loc, "variable initializer cannot be void", .{});
                }
                try self.defineVar(stmt.loc, d.name, .{ .ty = ty, .mutable = !d.is_const });
                try self.checked.decl_types.put(self.allocator, stmt, ty);
                return false;
            },
            .return_stmt => |maybe| {
                if (self.current_ret == .void) {
                    if (maybe != null) {
                        return self.fail(stmt.loc, "cannot return a value from a void function", .{});
                    }
                } else {
                    const value = maybe orelse {
                        var b: [32]u8 = undefined;
                        return self.fail(stmt.loc, "missing return value in function returning '{s}'", .{typeDesc(self.current_ret, &b)});
                    };
                    _ = try self.checkExprWith(value, self.current_ret);
                }
                return true;
            },
            .if_stmt => |if_s| {
                _ = try self.checkExprWith(if_s.cond, .bool_t);
                const then_term = try self.checkBlock(if_s.then_block);
                var else_term = false;
                if (if_s.else_branch) |eb| {
                    switch (eb) {
                        .block => |b| else_term = try self.checkBlock(b),
                        .if_stmt => |s| else_term = try self.checkStmt(s),
                    }
                }
                return then_term and else_term;
            },
            .while_stmt => |w| {
                _ = try self.checkExprWith(w.cond, .bool_t);
                _ = try self.checkBlock(w.body);
                return false;
            },
            .defer_stmt => |expr| {
                switch (expr.kind) {
                    .call, .method_call => {},
                    else => return self.fail(expr.loc, "defer requires a function call", .{}),
                }
                _ = try self.checkExpr(expr, null);
                return false;
            },
            .block => |b| return self.checkBlock(b),
            .assign => |a| {
                const v = self.lookupVar(a.target) orelse {
                    return self.fail(stmt.loc, "undefined identifier '{s}'", .{a.target});
                };
                if (!v.mutable) {
                    return self.fail(stmt.loc, "cannot assign to immutable variable '{s}'", .{a.target});
                }
                if (a.op != .assign and v.ty != .int) {
                    var b: [32]u8 = undefined;
                    return self.fail(stmt.loc, "compound assignment requires an integer target, found '{s}'", .{typeDesc(v.ty, &b)});
                }
                _ = try self.checkExprWith(a.value, v.ty);
                return false;
            },
            .expr_stmt => |expr| {
                switch (expr.kind) {
                    .call, .method_call => {},
                    else => return self.fail(expr.loc, "expression statement must be a function call", .{}),
                }
                _ = try self.checkExpr(expr, null);
                return false;
            },
        }
    }

    fn checkExprWith(self: *Sema, expr: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const actual = try self.checkExpr(expr, expected);
        if (expected) |exp| {
            if (!actual.eql(exp)) {
                var b1: [32]u8 = undefined;
                var b2: [32]u8 = undefined;
                return self.fail(expr.loc, "expected type '{s}', found '{s}'", .{ typeDesc(exp, &b1), typeDesc(actual, &b2) });
            }
        }
        return actual;
    }

    fn checkExpr(self: *Sema, expr: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const t: Type = switch (expr.kind) {
            .int_lit => |raw| blk: {
                const value = lexer.parseIntLiteral(raw) catch return self.fail(expr.loc, "invalid integer literal", .{});
                if (expected) |exp| {
                    switch (exp) {
                        .int => |it| {
                            try self.checkIntRange(expr.loc, value, it);
                            break :blk exp;
                        },
                        else => {
                            var b: [32]u8 = undefined;
                            return self.fail(expr.loc, "integer literal cannot be used as type '{s}'", .{typeDesc(exp, &b)});
                        },
                    }
                }
                const it = IntType{ .signed = true, .bits = 64 };
                try self.checkIntRange(expr.loc, value, it);
                break :blk .{ .int = it };
            },
            .bool_lit => .bool_t,
            .string_lit => |raw| blk: {
                if (hasNulLiteral(raw)) {
                    return self.fail(expr.loc, "string literal must not contain NUL byte", .{});
                }
                break :blk .str;
            },
            .ident => |name| blk: {
                const v = self.lookupVar(name) orelse {
                    return self.fail(expr.loc, "undefined identifier '{s}'", .{name});
                };
                break :blk v.ty;
            },
            .path => return self.fail(expr.loc, "module path cannot be used as a value in milestone 2", .{}),
            .unary => |u| try self.checkUnary(expr.loc, u.op, u.operand, expected),
            .binary => |bin| try self.checkBinary(expr.loc, bin.op, bin.lhs, bin.rhs, expected),
            .call => |c| try self.checkCall(expr, c.callee, c.args),
            .method_call => |mc| try self.checkMethodCall(expr, mc.receiver, mc.name, mc.args),
        };
        try self.checked.expr_types.put(self.allocator, expr, t);
        return t;
    }

    fn checkUnary(self: *Sema, loc: ast.Loc, op: ast.UnaryOp, operand: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        switch (op) {
            .neg => {
                if (operand.kind == .int_lit) {
                    const exp = if (expected) |e| (if (e == .int) e else null) else null;
                    const target = exp orelse Type{ .int = .{ .signed = true, .bits = 64 } };
                    const it = target.int;
                    if (!it.signed) {
                        var b: [32]u8 = undefined;
                        return self.fail(loc, "unary '-' cannot produce unsigned type '{s}'", .{typeDesc(target, &b)});
                    }
                    const value = lexer.parseIntLiteral(operand.kind.int_lit) catch return self.fail(operand.loc, "invalid integer literal", .{});
                    const max_mag: u128 = if (it.bits == 128) (@as(u128, 1) << 127) else (@as(u128, 1) << @intCast(it.bits - 1));
                    if (value > max_mag) {
                        var b: [32]u8 = undefined;
                        return self.fail(loc, "integer literal -{d} is out of range for type '{s}'", .{ value, typeDesc(target, &b) });
                    }
                    try self.checked.expr_types.put(self.allocator, operand, target);
                    return target;
                }
                const exp = if (expected) |e| (if (e == .int) e else null) else null;
                const t = try self.checkExpr(operand, exp);
                if (t != .int) {
                    var b: [32]u8 = undefined;
                    return self.fail(loc, "unary '-' requires an integer operand, found '{s}'", .{typeDesc(t, &b)});
                }
                return t;
            },
            .not => {
                _ = try self.checkExprWith(operand, .bool_t);
                return .bool_t;
            },
        }
    }

    fn checkIntPair(self: *Sema, lhs: *const ast.Expr, rhs: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const lhs_is_lit = lhs.kind == .int_lit;
        const rhs_is_lit = rhs.kind == .int_lit;
        if (lhs_is_lit and rhs_is_lit) {
            const t = expected orelse Type{ .int = .{ .signed = true, .bits = 64 } };
            _ = try self.checkExprWith(lhs, t);
            _ = try self.checkExprWith(rhs, t);
            return t;
        }
        if (lhs_is_lit) {
            const rt = try self.checkExpr(rhs, expected);
            if (rt != .int) {
                _ = try self.checkExprWith(lhs, null);
                return rt;
            }
            _ = try self.checkExprWith(lhs, rt);
            return rt;
        }
        if (rhs_is_lit) {
            const lt = try self.checkExpr(lhs, expected);
            if (lt != .int) {
                _ = try self.checkExprWith(rhs, null);
                return lt;
            }
            _ = try self.checkExprWith(rhs, lt);
            return lt;
        }
        const lt = try self.checkExpr(lhs, expected);
        const rt = try self.checkExpr(rhs, expected);
        if (lt == .int and rt == .int and !lt.eql(rt)) {
            var b1: [32]u8 = undefined;
            var b2: [32]u8 = undefined;
            return self.fail(lhs.loc, "mismatched operand types '{s}' and '{s}'", .{ typeDesc(lt, &b1), typeDesc(rt, &b2) });
        }
        return lt;
    }

    fn checkBinary(self: *Sema, loc: ast.Loc, op: ast.BinaryOp, lhs: *const ast.Expr, rhs: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        switch (op) {
            .and_op, .or_op => {
                _ = try self.checkExprWith(lhs, .bool_t);
                _ = try self.checkExprWith(rhs, .bool_t);
                return .bool_t;
            },
            .eq, .ne, .lt, .le, .gt, .ge => {
                const t = try self.checkIntPair(lhs, rhs, null);
                if (t != .int) {
                    var b: [32]u8 = undefined;
                    return self.fail(loc, "comparison requires integer operands, found '{s}'", .{typeDesc(t, &b)});
                }
                return .bool_t;
            },
            .add, .sub, .mul, .div, .mod => {
                const exp: ?Type = if (expected) |e| (if (e == .int) e else null) else null;
                const t = try self.checkIntPair(lhs, rhs, exp);
                if (t != .int) {
                    var b: [32]u8 = undefined;
                    return self.fail(loc, "operator requires integer operands, found '{s}'", .{typeDesc(t, &b)});
                }
                return t;
            },
        }
    }

    fn checkArgs(self: *Sema, loc: ast.Loc, f: *const FuncInfo, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!void {
        if (args.len != f.params.len) {
            return self.fail(loc, "function '{s}' expects {d} argument(s), found {d}", .{ f.name, f.params.len, args.len });
        }
        for (args, f.params) |arg, pty| {
            _ = try self.checkExprWith(arg, pty);
        }
    }

    fn checkCall(self: *Sema, expr: *const ast.Expr, callee: []const []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (callee.len != 1) {
            return self.fail(expr.loc, "unsupported call path in milestone 2", .{});
        }
        const name = callee[0];
        const f = self.lookupFuncInfo(name) orelse {
            return self.fail(expr.loc, "undefined function '{s}'", .{name});
        };
        try self.checkArgs(expr.loc, f, args);
        try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.name });
        return f.ret;
    }

    fn checkMethodCall(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (receiver.kind == .path) {
            const segs = receiver.kind.path;
            if (segs.len == 2 and std.mem.eql(u8, segs[0], "std") and std.mem.eql(u8, segs[1], "io")) {
                if (std.mem.eql(u8, name, "println")) {
                    if (args.len != 1) {
                        return self.fail(expr.loc, "'std.io.println' expects 1 argument, found {d}", .{args.len});
                    }
                    const t = try self.checkExpr(args[0], null);
                    switch (t) {
                        .str, .bool_t => {},
                        .int => |it| {
                            if (it.bits > 64) {
                                var b: [32]u8 = undefined;
                                return self.fail(args[0].loc, "'std.io.println' does not support type '{s}' in milestone 2", .{typeDesc(t, &b)});
                            }
                        },
                        .void => return self.fail(args[0].loc, "'std.io.println' cannot print a void value", .{}),
                    }
                    try self.checked.call_targets.put(self.allocator, expr, .builtin_println);
                    return .void;
                }
                if (std.mem.eql(u8, name, "print")) {
                    return self.fail(expr.loc, "unsupported call 'std.io.print' (milestone 2 supports only std.io.println)", .{});
                }
                return self.fail(expr.loc, "unsupported call 'std.io.{s}' (milestone 2 supports only std.io.println)", .{name});
            }
            return self.fail(receiver.loc, "module path cannot be used as a value in milestone 2", .{});
        }
        const f = self.lookupFuncInfo(name) orelse {
            return self.fail(expr.loc, "undefined function '{s}'", .{name});
        };
        if (args.len + 1 != f.params.len) {
            return self.fail(expr.loc, "function '{s}' expects {d} argument(s), found {d}", .{ name, f.params.len, args.len + 1 });
        }
        _ = try self.checkExprWith(receiver, f.params[0]);
        for (args, f.params[1..]) |arg, pty| {
            _ = try self.checkExprWith(arg, pty);
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.name });
        return f.ret;
    }
};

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

const TestSema = struct {
    arena: std.heap.ArenaAllocator,
    sema: Sema,
    program: ast.Program,

    fn run(parent: std.mem.Allocator, source: []const u8) !TestSema {
        var arena = std.heap.ArenaAllocator.init(parent);
        errdefer arena.deinit();
        const a = arena.allocator();
        var p = @import("parser.zig").Parser.init(a, source);
        const program = try p.parse();
        var s = Sema{ .allocator = a };
        try s.check(&program);
        return .{ .arena = arena, .sema = s, .program = program };
    }

    fn deinit(self: *TestSema) void {
        self.arena.deinit();
    }
};

test "sema accepts hello world" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() void {
        \\    std.io.println("hi")
        \\}
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts functions control flow and arithmetic" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn add(a: i32, b: i32) i32 {
        \\    return a + b * 2
        \\}
        \\
        \\fn main() void {
        \\    var x: i32 = add(1, 2)
        \\    x += 3
        \\    if (x > 4 && !false) {
        \\        std.io.println(x)
        \\    } else {
        \\        std.io.println("no")
        \\    }
        \\    while (x > 0) {
        \\        x -= 1
        \\    }
        \\    const s: []const u8 = "ok"
        \\    std.io.println(s)
        \\}
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects missing main" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var s = Sema{ .allocator = arena.allocator() };
    try std.testing.expectError(error.Semantic, s.check(&.{ .funcs = &.{} }));
    try std.testing.expectEqualStrings("missing main function", s.diagnostic.?.message);
}

test "sema rejects type mismatch" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    const x: i32 = true
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("expected type 'i32', found 'bool'", s.diagnostic.?.message);
}

test "sema rejects undefined identifier" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    const x = y
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("undefined identifier 'y'", s.diagnostic.?.message);
}

test "sema rejects assign to const" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    const x: i32 = 1
        \\    x = 2
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("cannot assign to immutable variable 'x'", s.diagnostic.?.message);
}

test "sema rejects missing return" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn f() i32 {
        \\    const x: i32 = 1
        \\}
        \\fn main() void {
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("missing return in function 'f'", s.diagnostic.?.message);
}

test "sema rejects out of range literal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    const x: u8 = 300
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("integer literal 300 is out of range for type 'u8'", s.diagnostic.?.message);
}

test "sema accepts -128 for i8" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() void {
        \\    const x: i8 = -128
        \\}
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects float types" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    const x: f64 = 1
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("float types are not supported in milestone 2", s.diagnostic.?.message);
}

test "sema rejects unsupported call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    std.io.print("hi")
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("unsupported call 'std.io.print' (milestone 2 supports only std.io.println)", s.diagnostic.?.message);
}

test "sema rejects NUL literal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main() void {
        \\    std.io.println("a\0b")
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("string literal must not contain NUL byte", s.diagnostic.?.message);
}

test "sema rejects duplicate function" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn f() void {
        \\}
        \\fn f() void {
        \\}
        \\fn main() void {
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("duplicate function 'f'", s.diagnostic.?.message);
}

test "sema rejects main with params" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a,
        \\fn main(x: i32) void {
        \\}
    );
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings("main must take no parameters", s.diagnostic.?.message);
}
