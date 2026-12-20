const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");

pub const IntType = struct {
    signed: bool,
    bits: u16,
};

pub const StructField = struct {
    name: []const u8,
    ty: *const Type,
};

pub const StructInfo = struct {
    name: []const u8,
    fields: []const StructField = &.{},
    loc: ast.Loc = .{ .line = 1, .col = 1 },
};

pub const ErrorSetInfo = struct {
    name: ?[]const u8,
    tags: []const []const u8,
};

pub const ResultInfo = struct {
    ok: *const Type,
    err: *const Type,
};

pub const OptionalInfo = struct {
    payload: *const Type,
};

pub const ArrayType = struct {
    len: u64,
    elem: *const Type,
};

pub const SliceType = struct {
    elem: *const Type,
    is_const: bool,
};

pub const PtrType = struct {
    elem: *const Type,
    is_const: bool,
};

pub const Type = union(enum) {
    void,
    bool_t,
    int: IntType,
    str,
    array: ArrayType,
    slice: SliceType,
    pointer: PtrType,
    struct_t: *const StructInfo,
    error_set: *const ErrorSetInfo,
    result_t: *const ResultInfo,
    optional_t: *const OptionalInfo,

    pub fn eql(a: Type, b: Type) bool {
        return switch (a) {
            .void => b == .void,
            .bool_t => b == .bool_t,
            .str => b == .str,
            .int => |ai| switch (b) {
                .int => |bi| ai.signed == bi.signed and ai.bits == bi.bits,
                else => false,
            },
            .array => |aa| switch (b) {
                .array => |ba| aa.len == ba.len and aa.elem.*.eql(ba.elem.*),
                else => false,
            },
            .slice => |as| switch (b) {
                .slice => |bs| as.is_const == bs.is_const and as.elem.*.eql(bs.elem.*),
                else => false,
            },
            .pointer => |ap| switch (b) {
                .pointer => |bp| ap.is_const == bp.is_const and ap.elem.*.eql(bp.elem.*),
                else => false,
            },
            .struct_t => |as| switch (b) {
                .struct_t => |bs| as == bs,
                else => false,
            },
            .error_set => |ae| switch (b) {
                .error_set => |be| errorSetEql(ae, be),
                else => false,
            },
            .result_t => |ar| switch (b) {
                .result_t => |br| ar.ok.*.eql(br.ok.*) and ar.err.*.eql(br.err.*),
                else => false,
            },
            .optional_t => |ao| switch (b) {
                .optional_t => |bo| ao.payload.*.eql(bo.payload.*),
                else => false,
            },
        };
    }

    pub fn isAssignableFrom(expected: Type, actual: Type) bool {
        if (expected.eql(actual)) return true;
        if (expected == .slice and actual == .slice) {
            return expected.slice.is_const and !actual.slice.is_const and expected.slice.elem.*.eql(actual.slice.elem.*);
        }
        if (expected == .pointer and actual == .pointer) {
            return expected.pointer.is_const and !actual.pointer.is_const and expected.pointer.elem.*.eql(actual.pointer.elem.*);
        }
        if (expected == .str and actual == .slice) {
            return isU8(actual.slice.elem.*);
        }
        if (expected == .error_set and actual == .error_set) {
            for (actual.error_set.tags) |tag| {
                if (!errorSetHas(expected.error_set, tag)) return false;
            }
            return true;
        }
        return false;
    }
};

fn errorSetEql(a: *const ErrorSetInfo, b: *const ErrorSetInfo) bool {
    if (a == b) return true;
    if (a.tags.len != b.tags.len) return false;
    for (a.tags) |t| {
        if (!errorSetHas(b, t)) return false;
    }
    return true;
}

fn errorSetHas(es: *const ErrorSetInfo, tag: []const u8) bool {
    for (es.tags) |t| {
        if (std.mem.eql(u8, t, tag)) return true;
    }
    return false;
}

fn isU8(t: Type) bool {
    return switch (t) {
        .int => |it| it.signed == false and it.bits == 8,
        else => false,
    };
}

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
    for_item_types: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
    switch_diverges: std.AutoHashMapUnmanaged(*const ast.Expr, bool) = .empty,
    error_tag_ids: std.StringHashMapUnmanaged(i32) = .empty,
    funcs: []const FuncInfo = &.{},
    structs: []const *StructInfo = &.{},

    pub fn lookupFunc(self: *const Checked, name: []const u8) ?*const FuncInfo {
        for (self.funcs) |*f| {
            if (std.mem.eql(u8, f.name, name)) return f;
        }
        return null;
    }

    pub fn exprType(self: *const Checked, e: *const ast.Expr) Type {
        return self.expr_types.get(e).?;
    }

    pub fn errorTagId(self: *const Checked, name: []const u8) ?i32 {
        return self.error_tag_ids.get(name);
    }
};

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
};

const VarInfo = struct {
    ty: Type,
    mutable: bool,
};

const Scope = struct {
    vars: std.StringHashMapUnmanaged(VarInfo) = .empty,
};

const LValueInfo = struct {
    ty: Type,
    mutable: bool,
};

pub const Sema = struct {
    allocator: std.mem.Allocator,
    diagnostic: ?Diagnostic = null,
    checked: Checked = .{},
    funcs: std.ArrayList(FuncInfo) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    current_ret: Type = .void,
    types: std.StringHashMapUnmanaged(Type) = .empty,
    struct_infos: std.ArrayList(*StructInfo) = .empty,
    resolving_types: std.StringHashMapUnmanaged(void) = .empty,
    loop_depth: usize = 0,
    next_error_tag_id: i32 = 0,

    fn fail(self: *Sema, loc: ast.Loc, comptime fmt: []const u8, args: anytype) error{ Semantic, OutOfMemory } {
        const msg = try std.fmt.allocPrint(self.allocator, fmt, args);
        self.diagnostic = .{ .line = loc.line, .col = loc.col, .message = msg };
        return error.Semantic;
    }

    fn allocType(self: *Sema, t: Type) error{OutOfMemory}!*const Type {
        const p = try self.allocator.create(Type);
        p.* = t;
        return p;
    }

    fn typeDesc(self: *Sema, t: Type) error{OutOfMemory}![]const u8 {
        return switch (t) {
            .void => "void",
            .bool_t => "bool",
            .str => "[]const u8",
            .int => |it| try std.fmt.allocPrint(self.allocator, "{s}{d}", .{ if (it.signed) "i" else "u", it.bits }),
            .array => |a| try std.fmt.allocPrint(self.allocator, "[{d}]{s}", .{ a.len, try self.typeDesc(a.elem.*) }),
            .slice => |s| try std.fmt.allocPrint(self.allocator, "[]{s}{s}", .{ if (s.is_const) "const " else "", try self.typeDesc(s.elem.*) }),
            .pointer => |p| try std.fmt.allocPrint(self.allocator, "*{s}{s}", .{ if (p.is_const) "const " else "", try self.typeDesc(p.elem.*) }),
            .struct_t => |s| s.name,
            .error_set => |es| blk: {
                if (es.name) |n| break :blk n;
                var out: std.ArrayList(u8) = .empty;
                try out.appendSlice(self.allocator, "error{");
                for (es.tags, 0..) |tag, i| {
                    if (i > 0) try out.appendSlice(self.allocator, ", ");
                    try out.appendSlice(self.allocator, tag);
                }
                try out.append(self.allocator, '}');
                break :blk try out.toOwnedSlice(self.allocator);
            },
            .result_t => |r| try std.fmt.allocPrint(self.allocator, "Result({s}, {s})", .{ try self.typeDesc(r.ok.*), try self.typeDesc(r.err.*) }),
            .optional_t => |o| try std.fmt.allocPrint(self.allocator, "Optional({s})", .{try self.typeDesc(o.payload.*)}),
        };
    }

    fn failWithType(self: *Sema, loc: ast.Loc, comptime prefix: []const u8, t: Type, comptime suffix: []const u8) error{ Semantic, OutOfMemory } {
        const d = try self.typeDesc(t);
        return self.fail(loc, prefix ++ "{s}" ++ suffix, .{d});
    }

    fn isBuiltinTypeName(name: []const u8) bool {
        const fixed = [_][]const u8{ "void", "bool", "usize", "isize", "f16", "f32", "f64", "f128", "Result", "Optional" };
        for (fixed) |n| {
            if (std.mem.eql(u8, name, n)) return true;
        }
        if (name.len >= 2 and (name[0] == 'i' or name[0] == 'u')) {
            const bits = std.fmt.parseInt(u16, name[1..], 10) catch return false;
            return bits == 8 or bits == 16 or bits == 32 or bits == 64 or bits == 128;
        }
        return false;
    }

    fn typeNameTaken(self: *Sema, name: []const u8) bool {
        return self.types.contains(name) or isBuiltinTypeName(name);
    }

    fn makeErrorSet(self: *Sema, name: ?[]const u8, tags_in: []const []const u8, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        var tags: std.ArrayList([]const u8) = .empty;
        for (tags_in) |t| {
            if (containsString(tags.items, t)) {
                return self.fail(loc, "duplicate error tag '{s}'", .{t});
            }
            try tags.append(self.allocator, t);
            if (!self.checked.error_tag_ids.contains(t)) {
                try self.checked.error_tag_ids.put(self.allocator, t, self.next_error_tag_id);
                self.next_error_tag_id += 1;
            }
        }
        const info = try self.allocator.create(ErrorSetInfo);
        info.* = .{ .name = name, .tags = try tags.toOwnedSlice(self.allocator) };
        return .{ .error_set = info };
    }

    fn mergeErrorSets(self: *Sema, lhs: *const ErrorSetInfo, rhs: *const ErrorSetInfo) error{OutOfMemory}!*const ErrorSetInfo {
        var tags: std.ArrayList([]const u8) = .empty;
        for (lhs.tags) |t| try tags.append(self.allocator, t);
        for (rhs.tags) |t| {
            if (!containsString(tags.items, t)) try tags.append(self.allocator, t);
        }
        const info = try self.allocator.create(ErrorSetInfo);
        info.* = .{ .name = null, .tags = try tags.toOwnedSlice(self.allocator) };
        return info;
    }

    fn resolveType(self: *Sema, te: ast.TypeExpr) error{ Semantic, OutOfMemory }!Type {
        return self.resolveTypeCtx(te, false);
    }

    fn resolveTypeCtx(self: *Sema, te: ast.TypeExpr, behind: bool) error{ Semantic, OutOfMemory }!Type {
        switch (te) {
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
                if (self.types.get(name)) |t| {
                    if (t == .struct_t and !behind and self.resolving_types.contains(name)) {
                        return self.fail(n.loc, "recursive struct '{s}' must contain a pointer", .{name});
                    }
                    return t;
                }
                return self.fail(n.loc, "unknown type '{s}'", .{name});
            },
            .slice => |s| {
                const elem = try self.resolveTypeCtx(s.elem.*, true);
                if (elem == .void) return self.fail(s.loc, "slice element type cannot be 'void'", .{});
                if (s.is_const and isU8(elem)) return .str;
                return .{ .slice = .{ .elem = try self.allocType(elem), .is_const = s.is_const } };
            },
            .array => |a| {
                const len = lexer.parseIntLiteral(a.len) catch return self.fail(a.loc, "invalid array length", .{});
                if (len == 0) return self.fail(a.loc, "array length must be greater than zero", .{});
                if (len > std.math.maxInt(u32)) return self.fail(a.loc, "array length too large", .{});
                const elem = try self.resolveTypeCtx(a.elem.*, behind);
                if (elem == .void) return self.fail(a.loc, "array element type cannot be 'void'", .{});
                return .{ .array = .{ .len = @intCast(len), .elem = try self.allocType(elem) } };
            },
            .pointer => |p| {
                const elem = try self.resolveTypeCtx(p.elem.*, true);
                if (elem == .void) return self.fail(p.loc, "pointer element type cannot be 'void'", .{});
                return .{ .pointer = .{ .elem = try self.allocType(elem), .is_const = p.is_const } };
            },
            .error_set => |es| return self.makeErrorSet(null, es.tags, es.loc),
            .error_union => |u| {
                const lt = try self.resolveTypeCtx(u.lhs.*, behind);
                const rt = try self.resolveTypeCtx(u.rhs.*, behind);
                if (lt != .error_set or rt != .error_set) {
                    return self.fail(u.loc, "error union requires error set types", .{});
                }
                return .{ .error_set = try self.mergeErrorSets(lt.error_set, rt.error_set) };
            },
            .generic => |g| {
                if (std.mem.eql(u8, g.name, "Result")) {
                    if (g.args.len != 2) {
                        return self.fail(g.loc, "'Result' expects 2 type arguments, found {d}", .{g.args.len});
                    }
                    const ok = try self.resolveType(g.args[0].*);
                    const err = try self.resolveType(g.args[1].*);
                    if (err == .void) return self.fail(g.loc, "Result error type cannot be 'void'", .{});
                    const info = try self.allocator.create(ResultInfo);
                    info.* = .{ .ok = try self.allocType(ok), .err = try self.allocType(err) };
                    return .{ .result_t = info };
                }
                if (std.mem.eql(u8, g.name, "Optional")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'Optional' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const payload = try self.resolveType(g.args[0].*);
                    if (payload == .void) return self.fail(g.loc, "Optional payload type cannot be 'void'", .{});
                    const info = try self.allocator.create(OptionalInfo);
                    info.* = .{ .payload = try self.allocType(payload) };
                    return .{ .optional_t = info };
                }
                return self.fail(g.loc, "unknown generic type '{s}'", .{g.name});
            },
        }
    }

    fn visitStructCycle(self: *Sema, info: *const StructInfo, state: *std.StringHashMapUnmanaged(u8)) error{ Semantic, OutOfMemory }!void {
        if (state.get(info.name)) |s| {
            if (s == 1) return self.fail(info.loc, "recursive struct '{s}' must contain a pointer", .{info.name});
            if (s == 2) return;
        }
        try state.put(self.allocator, info.name, 1);
        for (info.fields) |f| {
            try self.visitTypeEdges(f.ty.*, state);
        }
        try state.put(self.allocator, info.name, 2);
    }

    fn visitTypeEdges(self: *Sema, t: Type, state: *std.StringHashMapUnmanaged(u8)) error{ Semantic, OutOfMemory }!void {
        switch (t) {
            .struct_t => |si| try self.visitStructCycle(si, state),
            .array => |a| try self.visitTypeEdges(a.elem.*, state),
            .result_t => |r| {
                try self.visitTypeEdges(r.ok.*, state);
                try self.visitTypeEdges(r.err.*, state);
            },
            .optional_t => |o| try self.visitTypeEdges(o.payload.*, state),
            else => {},
        }
    }

    pub fn check(self: *Sema, program: *const ast.Program) error{ Semantic, OutOfMemory }!void {
        // Pass 1: register named error sets.
        for (program.error_sets) |*es| {
            if (self.typeNameTaken(es.name)) {
                return self.fail(es.loc, "duplicate type '{s}'", .{es.name});
            }
            const t = try self.makeErrorSet(es.name, es.tags, es.loc);
            try self.types.put(self.allocator, es.name, t);
        }

        // Pass 2: pre-register struct names, then resolve fields.
        for (program.structs) |*sd| {
            if (self.typeNameTaken(sd.name)) {
                return self.fail(sd.loc, "duplicate type '{s}'", .{sd.name});
            }
            const info = try self.allocator.create(StructInfo);
            info.* = .{ .name = sd.name, .loc = sd.loc };
            try self.struct_infos.append(self.allocator, info);
            try self.types.put(self.allocator, sd.name, .{ .struct_t = info });
        }
        for (program.structs, 0..) |*sd, i| {
            const info = self.struct_infos.items[i];
            try self.resolving_types.put(self.allocator, sd.name, {});
            var fields: std.ArrayList(StructField) = .empty;
            for (sd.fields) |*fd| {
                if (fieldIndexByName(fields.items, fd.name) != null) {
                    return self.fail(fd.loc, "duplicate field '{s}' in struct '{s}'", .{ fd.name, sd.name });
                }
                const fty = try self.resolveType(fd.ty);
                if (fty == .void) return self.fail(fd.loc, "struct field '{s}' cannot have type 'void'", .{fd.name});
                try fields.append(self.allocator, .{ .name = fd.name, .ty = try self.allocType(fty) });
            }
            _ = self.resolving_types.remove(sd.name);
            info.fields = try fields.toOwnedSlice(self.allocator);
        }
        self.checked.structs = self.struct_infos.items;
        var cycle_state: std.StringHashMapUnmanaged(u8) = .empty;
        for (self.struct_infos.items) |info| {
            try self.visitStructCycle(info, &cycle_state);
        }

        // Pass 3: collect function signatures.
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

        // Pass 4: validate main.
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

        // Pass 5: check function bodies.
        for (program.funcs) |*func| {
            const info = self.lookupFuncInfo(func.name).?;
            self.current_ret = info.ret;
            self.loop_depth = 0;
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

    fn lookupFuncInfo(self: *Sema, name: []const u8) ?*const FuncInfo {
        for (self.funcs.items) |*f| {
            if (std.mem.eql(u8, f.name, name)) return f;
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
            const d = try self.typeDesc(.{ .int = it });
            return self.fail(loc, "integer literal {d} is out of range for type '{s}'", .{ value, d });
        }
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
                        const d = try self.typeDesc(self.current_ret);
                        return self.fail(stmt.loc, "missing return value in function returning '{s}'", .{d});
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
                self.loop_depth += 1;
                _ = try self.checkBlock(w.body);
                self.loop_depth -= 1;
                return false;
            },
            .for_stmt => |f| return self.checkForStmt(stmt, f),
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
                _ = try self.checkExpr(a.target, null);
                const lv = try self.lvalueInfo(a.target);
                if (!lv.mutable) {
                    switch (a.target.kind) {
                        .ident => |name| return self.fail(stmt.loc, "cannot assign to immutable variable '{s}'", .{name}),
                        else => return self.fail(stmt.loc, "cannot assign to immutable target", .{}),
                    }
                }
                if (a.op != .assign and lv.ty != .int) {
                    const d = try self.typeDesc(lv.ty);
                    return self.fail(stmt.loc, "compound assignment requires an integer target, found '{s}'", .{d});
                }
                _ = try self.checkExprWith(a.value, lv.ty);
                return false;
            },
            .expr_stmt => |expr| {
                switch (expr.kind) {
                    .call, .method_call, .switch_expr => {},
                    else => return self.fail(expr.loc, "expression statement must be a function call", .{}),
                }
                const t = try self.checkExpr(expr, null);
                if (expr.kind == .switch_expr) {
                    const diverges = self.checked.switch_diverges.get(expr) orelse false;
                    if (diverges) return true;
                    if (t != .void) {
                        const d = try self.typeDesc(t);
                        return self.fail(expr.loc, "switch statement must produce no value, found '{s}'", .{d});
                    }
                }
                return false;
            },
            .break_stmt => {
                if (self.loop_depth == 0) return self.fail(stmt.loc, "break outside loop", .{});
                return false;
            },
            .continue_stmt => {
                if (self.loop_depth == 0) return self.fail(stmt.loc, "continue outside loop", .{});
                return false;
            },
        }
    }

    fn checkForStmt(self: *Sema, stmt: *const ast.Stmt, f: anytype) error{ Semantic, OutOfMemory }!bool {
        var item_type: Type = undefined;
        if (f.iterable.kind == .range) {
            const r = f.iterable.kind.range;
            const start = r.start orelse return self.fail(f.iterable.loc, "for range requires a start value", .{});
            const end = r.end orelse return self.fail(f.iterable.loc, "for range requires an end value", .{});
            var range_expected: ?Type = null;
            if (f.item_ty) |te| {
                const bt = try self.resolveType(te);
                if (bt == .int) range_expected = bt;
            }
            const rt = try self.checkIntPair(start, end, range_expected);
            if (rt != .int) {
                const d = try self.typeDesc(rt);
                return self.fail(f.iterable.loc, "for range requires integer bounds, found '{s}'", .{d});
            }
            try self.checked.expr_types.put(self.allocator, f.iterable, rt);
            item_type = rt;
        } else {
            const it = try self.checkExpr(f.iterable, null);
            var base = it;
            if (base == .pointer) base = base.pointer.elem.*;
            switch (base) {
                .array => |a| item_type = a.elem.*,
                .slice => |s| item_type = s.elem.*,
                .str => item_type = .{ .int = .{ .signed = false, .bits = 8 } },
                else => {
                    const d = try self.typeDesc(it);
                    return self.fail(f.iterable.loc, "type '{s}' is not iterable", .{d});
                },
            }
        }
        var bound_item = item_type;
        if (f.item_ty) |te| {
            bound_item = try self.resolveType(te);
            if (!bound_item.eql(item_type)) {
                const d1 = try self.typeDesc(bound_item);
                const d2 = try self.typeDesc(item_type);
                return self.fail(stmt.loc, "for binding type '{s}' does not match element type '{s}'", .{ d1, d2 });
            }
        }
        if (f.index_ty) |te| {
            const ity = try self.resolveType(te);
            const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
            if (!ity.eql(usize_ty)) {
                const d = try self.typeDesc(ity);
                return self.fail(stmt.loc, "for index must have type 'usize', found '{s}'", .{d});
            }
        }
        try self.checked.for_item_types.put(self.allocator, stmt, bound_item);
        try self.pushScope();
        try self.defineVar(stmt.loc, f.item_name, .{ .ty = bound_item, .mutable = false });
        if (f.index_name) |idx_name| {
            try self.defineVar(stmt.loc, idx_name, .{ .ty = .{ .int = .{ .signed = false, .bits = 64 } }, .mutable = false });
        }
        self.loop_depth += 1;
        _ = try self.checkBlock(f.body);
        self.loop_depth -= 1;
        self.popScope();
        return false;
    }

    fn lvalueInfo(self: *Sema, expr: *const ast.Expr) error{ Semantic, OutOfMemory }!LValueInfo {
        switch (expr.kind) {
            .ident => |name| {
                const v = self.lookupVar(name) orelse {
                    return self.fail(expr.loc, "undefined identifier '{s}'", .{name});
                };
                return .{ .ty = v.ty, .mutable = v.mutable };
            },
            .unary => |u| {
                if (u.op == .deref) {
                    const pt = self.checked.exprType(u.operand);
                    if (pt == .pointer) {
                        return .{ .ty = pt.pointer.elem.*, .mutable = !pt.pointer.is_const };
                    }
                    return self.fail(expr.loc, "cannot dereference non-pointer value", .{});
                }
                return self.fail(expr.loc, "expression is not assignable", .{});
            },
            .field => |f| {
                const base_ty = self.checked.exprType(f.base);
                if (autoStructInfo(base_ty)) |si| {
                    if (fieldIndexByName(si.fields, f.name) == null) {
                        return self.fail(expr.loc, "expression is not assignable", .{});
                    }
                    if (base_ty == .pointer) {
                        return .{ .ty = self.checked.exprType(expr), .mutable = !base_ty.pointer.is_const };
                    }
                    const base_lv = try self.lvalueInfo(f.base);
                    return .{ .ty = self.checked.exprType(expr), .mutable = base_lv.mutable };
                }
                return self.fail(expr.loc, "expression is not assignable", .{});
            },
            .index => |ix| {
                if (ix.index.kind == .range) {
                    return self.fail(expr.loc, "expression is not assignable", .{});
                }
                const base_ty = self.checked.exprType(ix.base);
                const ty = self.checked.exprType(expr);
                switch (base_ty) {
                    .slice => |s| return .{ .ty = ty, .mutable = !s.is_const },
                    .pointer => |p| return .{ .ty = ty, .mutable = !p.is_const },
                    .array, .str => {
                        const base_lv = try self.lvalueInfo(ix.base);
                        return .{ .ty = ty, .mutable = base_lv.mutable };
                    },
                    else => return self.fail(expr.loc, "expression is not assignable", .{}),
                }
            },
            else => return self.fail(expr.loc, "expression is not assignable", .{}),
        }
    }

    fn isLValueExpr(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .ident => true,
            .unary => |u| u.op == .deref,
            .field => true,
            .index => |ix| ix.index.kind != .range,
            else => false,
        };
    }

    fn checkExprWith(self: *Sema, expr: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const actual = try self.checkExpr(expr, expected);
        if (expected) |exp| {
            if (!exp.isAssignableFrom(actual)) {
                const d1 = try self.typeDesc(exp);
                const d2 = try self.typeDesc(actual);
                return self.fail(expr.loc, "expected type '{s}', found '{s}'", .{ d1, d2 });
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
                            const d = try self.typeDesc(exp);
                            return self.fail(expr.loc, "integer literal cannot be used as type '{s}'", .{d});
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
                if (self.lookupVar(name)) |v| break :blk v.ty;
                if (std.mem.eql(u8, name, "void")) break :blk .void;
                return self.fail(expr.loc, "undefined identifier '{s}'", .{name});
            },
            .enum_lit => |tag| blk: {
                const exp = expected orelse return self.fail(expr.loc, "cannot infer error set for '.{s}'", .{tag});
                if (exp != .error_set) {
                    const d = try self.typeDesc(exp);
                    return self.fail(expr.loc, "'.{s}' requires an error set type, found '{s}'", .{ tag, d });
                }
                if (!errorSetHas(exp.error_set, tag)) {
                    return self.fail(expr.loc, "error set has no tag '{s}'", .{tag});
                }
                break :blk exp;
            },
            .composite => try self.checkComposite(expr, expected),
            .unary => |u| try self.checkUnary(expr.loc, u.op, u.operand, expected),
            .binary => |bin| try self.checkBinary(expr.loc, bin.op, bin.lhs, bin.rhs, expected),
            .call => |c| try self.checkCall(expr, c.callee, c.args),
            .method_call => |mc| try self.checkMethodCall(expr, mc.receiver, mc.name, mc.args),
            .field => |f| try self.checkField(expr, f.base, f.name),
            .index => |ix| try self.checkIndex(expr, ix.base, ix.index),
            .range => return self.fail(expr.loc, "range expression is only allowed in slicing or for loops", .{}),
            .switch_expr => |sw| try self.checkSwitch(expr, sw.scrutinee, sw.prongs, expected),
        };
        try self.checked.expr_types.put(self.allocator, expr, t);
        return t;
    }

    fn checkField(self: *Sema, expr: *const ast.Expr, base: *const ast.Expr, name: []const u8) error{ Semantic, OutOfMemory }!Type {
        const bt = try self.checkExpr(base, null);
        var cur = bt;
        if (cur == .pointer) cur = cur.pointer.elem.*;
        if (cur == .struct_t) {
            const si = cur.struct_t;
            const idx = fieldIndexByName(si.fields, name) orelse {
                const d = try self.typeDesc(cur);
                return self.fail(expr.loc, "type '{s}' has no field '{s}'", .{ d, name });
            };
            return si.fields[idx].ty.*;
        }
        if (std.mem.eql(u8, name, "len")) {
            switch (cur) {
                .array, .slice, .str => return .{ .int = .{ .signed = false, .bits = 64 } },
                else => {},
            }
        }
        const d = try self.typeDesc(bt);
        return self.fail(expr.loc, "type '{s}' has no field '{s}'", .{ d, name });
    }

    fn checkIndex(self: *Sema, expr: *const ast.Expr, base: *const ast.Expr, index: *const ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const bt = try self.checkExpr(base, null);
        var cur = bt;
        if (cur == .pointer) cur = cur.pointer.elem.*;
        if (index.kind == .range) {
            const r = index.kind.range;
            if (r.start) |s| {
                const st = try self.checkExpr(s, null);
                if (st != .int) {
                    const d = try self.typeDesc(st);
                    return self.fail(s.loc, "slice bound must be an integer, found '{s}'", .{d});
                }
            }
            if (r.end) |e| {
                const et = try self.checkExpr(e, null);
                if (et != .int) {
                    const d = try self.typeDesc(et);
                    return self.fail(e.loc, "slice bound must be an integer, found '{s}'", .{d});
                }
            }
            switch (cur) {
                .str => return .str,
                .array => |a| {
                    if (isU8(a.elem.*)) return .str;
                    return .{ .slice = .{ .elem = a.elem, .is_const = false } };
                },
                .slice => |s| {
                    if (isU8(s.elem.*)) return .str;
                    return .{ .slice = .{ .elem = s.elem, .is_const = s.is_const } };
                },
                else => {
                    const d = try self.typeDesc(bt);
                    return self.fail(expr.loc, "cannot slice value of type '{s}'", .{d});
                },
            }
        }
        const it = try self.checkExpr(index, null);
        if (it != .int) {
            const d = try self.typeDesc(it);
            return self.fail(index.loc, "index must be an integer, found '{s}'", .{d});
        }
        switch (cur) {
            .array => |a| return a.elem.*,
            .slice => |s| return s.elem.*,
            .str => return .{ .int = .{ .signed = false, .bits = 8 } },
            else => {
                const d = try self.typeDesc(bt);
                return self.fail(expr.loc, "cannot index value of type '{s}'", .{d});
            },
        }
    }

    fn checkStructLiteral(self: *Sema, loc: ast.Loc, si: *const StructInfo, entries: []const ast.CompositeEntry) error{ Semantic, OutOfMemory }!void {
        if (entries.len != si.fields.len) {
            return self.fail(loc, "struct '{s}' expects {d} field(s), found {d}", .{ si.name, si.fields.len, entries.len });
        }
        const seen = try self.allocator.alloc(bool, si.fields.len);
        @memset(seen, false);
        for (entries) |entry| {
            const nm = entry.name orelse return self.fail(entry.loc, "struct literal requires field names", .{});
            const idx = fieldIndexByName(si.fields, nm) orelse return self.fail(entry.loc, "struct '{s}' has no field '{s}'", .{ si.name, nm });
            if (seen[idx]) return self.fail(entry.loc, "duplicate field '{s}' in struct literal", .{nm});
            seen[idx] = true;
            const v = entry.value orelse return self.fail(entry.loc, "struct field '{s}' requires a value", .{nm});
            _ = try self.checkExprWith(v, si.fields[idx].ty.*);
        }
        for (seen, 0..) |s, i| {
            if (!s) return self.fail(loc, "missing field '{s}' in struct literal", .{si.fields[i].name});
        }
    }

    fn checkComposite(self: *Sema, expr: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const comp = expr.kind.composite;
        if (comp.type_name) |tn| {
            const named = self.types.get(tn) orelse return self.fail(expr.loc, "unknown type '{s}'", .{tn});
            if (named != .struct_t) {
                const d = try self.typeDesc(named);
                return self.fail(expr.loc, "composite literal type '{s}' is not a struct", .{d});
            }
            try self.checkStructLiteral(expr.loc, named.struct_t, comp.entries);
            return named;
        }
        const exp = expected orelse return self.fail(expr.loc, "cannot infer type of composite literal", .{});
        switch (exp) {
            .struct_t => |si| {
                try self.checkStructLiteral(expr.loc, si, comp.entries);
                return exp;
            },
            .array => |a| {
                if (comp.entries.len != a.len) {
                    return self.fail(expr.loc, "array literal expects {d} element(s), found {d}", .{ a.len, comp.entries.len });
                }
                for (comp.entries) |entry| {
                    if (entry.name) |nm| {
                        if (entry.value != null) {
                            return self.fail(entry.loc, "array literal does not accept field names", .{});
                        }
                        if (a.elem.* != .error_set) {
                            const d = try self.typeDesc(a.elem.*);
                            return self.fail(entry.loc, "array literal tag '.{s}' requires an error set element type, found '{s}'", .{ nm, d });
                        }
                        if (!errorSetHas(a.elem.error_set, nm)) {
                            return self.fail(entry.loc, "error set has no tag '{s}'", .{nm});
                        }
                    } else {
                        const v = entry.value orelse return self.fail(entry.loc, "array literal element is missing a value", .{});
                        _ = try self.checkExprWith(v, a.elem.*);
                    }
                }
                return exp;
            },
            .result_t => |ri| {
                if (comp.entries.len != 1) return self.fail(expr.loc, "Result literal expects exactly 1 entry", .{});
                const entry = comp.entries[0];
                const nm = entry.name orelse return self.fail(entry.loc, "Result literal entry requires a field name", .{});
                if (std.mem.eql(u8, nm, "ok")) {
                    if (ri.ok.* == .void) {
                        if (entry.value) |v| _ = try self.checkExprWith(v, .void);
                    } else {
                        const v = entry.value orelse return self.fail(entry.loc, "Result 'ok' entry requires a value", .{});
                        _ = try self.checkExprWith(v, ri.ok.*);
                    }
                } else if (std.mem.eql(u8, nm, "err")) {
                    const v = entry.value orelse return self.fail(entry.loc, "Result 'err' entry requires a value", .{});
                    _ = try self.checkExprWith(v, ri.err.*);
                } else {
                    return self.fail(entry.loc, "Result literal has no variant '{s}'", .{nm});
                }
                return exp;
            },
            .optional_t => |oi| {
                if (comp.entries.len != 1) return self.fail(expr.loc, "Optional literal expects exactly 1 entry", .{});
                const entry = comp.entries[0];
                const nm = entry.name orelse return self.fail(entry.loc, "Optional literal entry requires a field name", .{});
                if (std.mem.eql(u8, nm, "some")) {
                    const v = entry.value orelse return self.fail(entry.loc, "Optional 'some' entry requires a value", .{});
                    _ = try self.checkExprWith(v, oi.payload.*);
                } else if (std.mem.eql(u8, nm, "none")) {
                    if (entry.value != null) return self.fail(entry.loc, "Optional 'none' entry does not take a value", .{});
                } else {
                    return self.fail(entry.loc, "Optional literal has no variant '{s}'", .{nm});
                }
                return exp;
            },
            else => {
                const d = try self.typeDesc(exp);
                return self.fail(expr.loc, "cannot use composite literal for type '{s}'", .{d});
            },
        }
    }

    fn checkSwitch(self: *Sema, expr: *const ast.Expr, scrutinee: *const ast.Expr, prongs: []const ast.Prong, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const st = try self.checkExpr(scrutinee, null);
        switch (st) {
            .int, .error_set, .result_t, .optional_t => {},
            else => {
                const d = try self.typeDesc(st);
                return self.fail(scrutinee.loc, "switch is not supported on type '{s}'", .{d});
            },
        }
        if (prongs.len == 0) return self.fail(expr.loc, "switch must have at least one case", .{});
        var has_else = false;
        var covered_tags: std.ArrayList([]const u8) = .empty;
        var seen_lits: std.ArrayList(u128) = .empty;
        var seen_ranges: std.ArrayList(RangePair) = .empty;
        var result_type: ?Type = expected;
        var saw_non_diverge = false;

        for (prongs) |*prong| {
            var capture_ty: ?Type = null;
            if (prong.pattern == .else_pattern) {
                if (has_else) return self.fail(prong.loc, "duplicate 'else' in switch", .{});
                has_else = true;
                if (prong.capture != null) return self.fail(prong.loc, "'else' pattern cannot capture a value", .{});
            } else switch (st) {
                .int => {
                    switch (prong.pattern) {
                        .int_lit => |raw| {
                            const val = lexer.parseIntLiteral(raw) catch return self.fail(prong.loc, "invalid integer literal", .{});
                            try self.checkIntRange(prong.loc, val, st.int);
                            if (containsU128(seen_lits.items, val)) return self.fail(prong.loc, "duplicate switch case", .{});
                            for (seen_ranges.items) |rg| {
                                if (val >= rg.lo and val <= rg.hi) return self.fail(prong.loc, "overlapping switch case", .{});
                            }
                            try seen_lits.append(self.allocator, val);
                        },
                        .int_range => |r| {
                            const lo = lexer.parseIntLiteral(r.start) catch return self.fail(prong.loc, "invalid integer literal", .{});
                            const hi = lexer.parseIntLiteral(r.end) catch return self.fail(prong.loc, "invalid integer literal", .{});
                            try self.checkIntRange(prong.loc, lo, st.int);
                            try self.checkIntRange(prong.loc, hi, st.int);
                            if (lo > hi) return self.fail(prong.loc, "switch range start is greater than end", .{});
                            for (seen_ranges.items) |rg| {
                                if (!(hi < rg.lo or lo > rg.hi)) return self.fail(prong.loc, "overlapping switch case", .{});
                            }
                            for (seen_lits.items) |lit| {
                                if (lit >= lo and lit <= hi) return self.fail(prong.loc, "overlapping switch case", .{});
                            }
                            try seen_ranges.append(self.allocator, .{ .lo = lo, .hi = hi });
                        },
                        else => return self.fail(prong.loc, "integer switch requires integer or range patterns", .{}),
                    }
                    if (prong.capture != null) return self.fail(prong.loc, "integer switch pattern cannot capture a value", .{});
                },
                .error_set => |es| {
                    switch (prong.pattern) {
                        .tag => |tag| {
                            if (!errorSetHas(es, tag)) return self.fail(prong.loc, "error set has no tag '{s}'", .{tag});
                            if (containsString(covered_tags.items, tag)) return self.fail(prong.loc, "duplicate switch case '.{s}'", .{tag});
                            try covered_tags.append(self.allocator, tag);
                            if (prong.capture != null) return self.fail(prong.loc, "error tag pattern cannot capture a value", .{});
                        },
                        else => return self.fail(prong.loc, "error set switch requires tag patterns", .{}),
                    }
                },
                .result_t => |ri| {
                    switch (prong.pattern) {
                        .tag => |tag| {
                            if (!(std.mem.eql(u8, tag, "ok") or std.mem.eql(u8, tag, "err"))) {
                                return self.fail(prong.loc, "Result has no variant '{s}'", .{tag});
                            }
                            if (containsString(covered_tags.items, tag)) return self.fail(prong.loc, "duplicate switch case '.{s}'", .{tag});
                            try covered_tags.append(self.allocator, tag);
                            const payload = if (std.mem.eql(u8, tag, "ok")) ri.ok.* else ri.err.*;
                            if (prong.capture != null) {
                                if (payload == .void) return self.fail(prong.loc, "switch case '.{s}' has no payload to capture", .{tag});
                                capture_ty = payload;
                            }
                        },
                        else => return self.fail(prong.loc, "Result switch requires tag patterns", .{}),
                    }
                },
                .optional_t => |oi| {
                    switch (prong.pattern) {
                        .tag => |tag| {
                            if (!(std.mem.eql(u8, tag, "some") or std.mem.eql(u8, tag, "none"))) {
                                return self.fail(prong.loc, "Optional has no variant '{s}'", .{tag});
                            }
                            if (containsString(covered_tags.items, tag)) return self.fail(prong.loc, "duplicate switch case '.{s}'", .{tag});
                            try covered_tags.append(self.allocator, tag);
                            if (prong.capture != null) {
                                if (std.mem.eql(u8, tag, "none")) return self.fail(prong.loc, "switch case '.none' has no payload to capture", .{});
                                capture_ty = oi.payload.*;
                            }
                        },
                        else => return self.fail(prong.loc, "Optional switch requires tag patterns", .{}),
                    }
                },
                else => unreachable,
            }

            var pushed = false;
            if (prong.capture) |cap| {
                try self.pushScope();
                pushed = true;
                try self.defineVar(prong.loc, cap, .{ .ty = capture_ty.?, .mutable = false });
            }

            const body_expected: ?Type = expected orelse result_type;
            var body_diverges = false;
            var body_ty: Type = .void;
            switch (prong.body) {
                .return_stmt => |maybe| {
                    if (self.current_ret == .void) {
                        if (maybe != null) return self.fail(prong.loc, "cannot return a value from a void function", .{});
                    } else {
                        const value = maybe orelse {
                            const d = try self.typeDesc(self.current_ret);
                            return self.fail(prong.loc, "missing return value in function returning '{s}'", .{d});
                        };
                        _ = try self.checkExprWith(value, self.current_ret);
                    }
                    body_diverges = true;
                },
                .block => |b| {
                    body_diverges = try self.checkBlock(b);
                    body_ty = .void;
                },
                .expr => |e| {
                    body_ty = if (body_expected) |be| try self.checkExprWith(e, be) else try self.checkExpr(e, null);
                    body_diverges = e.kind == .switch_expr and (self.checked.switch_diverges.get(e) orelse false);
                },
            }
            if (pushed) self.popScope();

            if (!body_diverges) {
                saw_non_diverge = true;
                if (result_type) |cur| {
                    if (!cur.isAssignableFrom(body_ty)) {
                        const d1 = try self.typeDesc(cur);
                        const d2 = try self.typeDesc(body_ty);
                        return self.fail(prong.loc, "expected type '{s}', found '{s}'", .{ d1, d2 });
                    }
                } else {
                    result_type = body_ty;
                }
            }
        }

        switch (st) {
            .int => {
                if (!has_else) return self.fail(expr.loc, "switch on integer requires an 'else' branch", .{});
            },
            .error_set => |es| {
                if (!has_else) {
                    for (es.tags) |tag| {
                        if (!containsString(covered_tags.items, tag)) {
                            return self.fail(expr.loc, "non-exhaustive switch: missing '.{s}'", .{tag});
                        }
                    }
                }
            },
            .result_t => {
                if (!has_else) {
                    if (!containsString(covered_tags.items, "ok") or !containsString(covered_tags.items, "err")) {
                        return self.fail(expr.loc, "non-exhaustive switch: Result requires both '.ok' and '.err'", .{});
                    }
                }
            },
            .optional_t => {
                if (!has_else) {
                    if (!containsString(covered_tags.items, "some") or !containsString(covered_tags.items, "none")) {
                        return self.fail(expr.loc, "non-exhaustive switch: Optional requires both '.some' and '.none'", .{});
                    }
                }
            },
            else => unreachable,
        }

        const all_diverge = !saw_non_diverge;
        if (all_diverge and expected != null and expected.? != .void) {
            return self.fail(expr.loc, "switch expression has no value-producing branch", .{});
        }
        try self.checked.switch_diverges.put(self.allocator, expr, all_diverge);
        if (all_diverge) return expected orelse .void;
        return result_type.?;
    }

    fn checkUnary(self: *Sema, loc: ast.Loc, op: ast.UnaryOp, operand: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        switch (op) {
            .neg => {
                if (operand.kind == .int_lit) {
                    const exp = if (expected) |e| (if (e == .int) e else null) else null;
                    const target = exp orelse Type{ .int = .{ .signed = true, .bits = 64 } };
                    const it = target.int;
                    if (!it.signed) {
                        const d = try self.typeDesc(target);
                        return self.fail(loc, "unary '-' cannot produce unsigned type '{s}'", .{d});
                    }
                    const value = lexer.parseIntLiteral(operand.kind.int_lit) catch return self.fail(operand.loc, "invalid integer literal", .{});
                    const max_mag: u128 = if (it.bits == 128) (@as(u128, 1) << 127) else (@as(u128, 1) << @intCast(it.bits - 1));
                    if (value > max_mag) {
                        const d = try self.typeDesc(target);
                        return self.fail(loc, "integer literal -{d} is out of range for type '{s}'", .{ value, d });
                    }
                    try self.checked.expr_types.put(self.allocator, operand, target);
                    return target;
                }
                const exp = if (expected) |e| (if (e == .int) e else null) else null;
                const t = try self.checkExpr(operand, exp);
                if (t != .int) {
                    const d = try self.typeDesc(t);
                    return self.fail(loc, "unary '-' requires an integer operand, found '{s}'", .{d});
                }
                return t;
            },
            .not => {
                _ = try self.checkExprWith(operand, .bool_t);
                return .bool_t;
            },
            .addr_of => {
                if (!isLValueExpr(operand)) {
                    return self.fail(loc, "cannot take address of non-lvalue", .{});
                }
                _ = try self.checkExpr(operand, null);
                const lv = try self.lvalueInfo(operand);
                return .{ .pointer = .{ .elem = try self.allocType(lv.ty), .is_const = !lv.mutable } };
            },
            .deref => {
                const t = try self.checkExpr(operand, null);
                if (t != .pointer) {
                    const d = try self.typeDesc(t);
                    return self.fail(loc, "cannot dereference non-pointer type '{s}'", .{d});
                }
                return t.pointer.elem.*;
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
            const d1 = try self.typeDesc(lt);
            const d2 = try self.typeDesc(rt);
            return self.fail(lhs.loc, "mismatched operand types '{s}' and '{s}'", .{ d1, d2 });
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
                    const d = try self.typeDesc(t);
                    return self.fail(loc, "comparison requires integer operands, found '{s}'", .{d});
                }
                return .bool_t;
            },
            .add, .sub, .mul, .div, .mod => {
                const exp: ?Type = if (expected) |e| (if (e == .int) e else null) else null;
                const t = try self.checkIntPair(lhs, rhs, exp);
                if (t != .int) {
                    const d = try self.typeDesc(t);
                    return self.fail(loc, "operator requires integer operands, found '{s}'", .{d});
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

    fn checkCall(self: *Sema, expr: *const ast.Expr, callee: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const f = self.lookupFuncInfo(callee) orelse {
            return self.fail(expr.loc, "undefined function '{s}'", .{callee});
        };
        try self.checkArgs(expr.loc, f, args);
        try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.name });
        return f.ret;
    }

    fn checkMethodCall(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (receiver.kind == .field) {
            const rf = receiver.kind.field;
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "io")) {
                if (std.mem.eql(u8, name, "println")) {
                    if (args.len != 1) {
                        return self.fail(expr.loc, "'std.io.println' expects 1 argument, found {d}", .{args.len});
                    }
                    const t = try self.checkExpr(args[0], null);
                    switch (t) {
                        .str, .bool_t => {},
                        .int => |it| {
                            if (it.bits > 64) {
                                const d = try self.typeDesc(t);
                                return self.fail(args[0].loc, "'std.io.println' does not support type '{s}' in milestone 2", .{d});
                            }
                        },
                        .void => return self.fail(args[0].loc, "'std.io.println' cannot print a void value", .{}),
                        else => {
                            const d = try self.typeDesc(t);
                            return self.fail(args[0].loc, "'std.io.println' does not support type '{s}' in milestone 2", .{d});
                        },
                    }
                    try self.checked.call_targets.put(self.allocator, expr, .builtin_println);
                    return .void;
                }
                if (std.mem.eql(u8, name, "print")) {
                    return self.fail(expr.loc, "unsupported call 'std.io.print' (milestone 2 supports only std.io.println)", .{});
                }
                return self.fail(expr.loc, "unsupported call 'std.io.{s}' (milestone 2 supports only std.io.println)", .{name});
            }
        }
        const f = self.lookupFuncInfo(name) orelse {
            return self.fail(expr.loc, "undefined function '{s}'", .{name});
        };
        if (f.params.len == 0) {
            return self.fail(expr.loc, "function '{s}' has no receiver parameter", .{name});
        }
        if (args.len + 1 != f.params.len) {
            return self.fail(expr.loc, "function '{s}' expects {d} argument(s), found {d}", .{ name, f.params.len, args.len + 1 });
        }
        const recv_param = f.params[0];
        const recv_ty = try self.checkExpr(receiver, null);
        var matched = recv_param.isAssignableFrom(recv_ty);
        if (!matched) {
            if (recv_param == .pointer and recv_ty.eql(recv_param.pointer.elem.*)) {
                if (!isLValueExpr(receiver)) {
                    const d1 = try self.typeDesc(recv_param);
                    const d2 = try self.typeDesc(recv_ty);
                    return self.fail(expr.loc, "expected type '{s}', found '{s}'", .{ d1, d2 });
                }
                const lv = try self.lvalueInfo(receiver);
                if (!recv_param.pointer.is_const and !lv.mutable) {
                    const d1 = try self.typeDesc(recv_param);
                    return self.fail(expr.loc, "cannot take mutable reference to immutable value for receiver of type '{s}'", .{d1});
                }
                matched = true;
            } else if (recv_ty == .pointer and recv_param.eql(recv_ty.pointer.elem.*)) {
                matched = true;
            }
        }
        if (!matched) {
            const d1 = try self.typeDesc(recv_param);
            const d2 = try self.typeDesc(recv_ty);
            return self.fail(expr.loc, "expected type '{s}', found '{s}'", .{ d1, d2 });
        }
        for (args, f.params[1..]) |arg, pty| {
            _ = try self.checkExprWith(arg, pty);
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.name });
        return f.ret;
    }
};

fn containsString(items: []const []const u8, needle: []const u8) bool {
    for (items) |item| {
        if (std.mem.eql(u8, item, needle)) return true;
    }
    return false;
}

fn fieldIndexByName(fields: []const StructField, name: []const u8) ?usize {
    for (fields, 0..) |f, i| {
        if (std.mem.eql(u8, f.name, name)) return i;
    }
    return null;
}

fn autoStructInfo(t: Type) ?*const StructInfo {
    return switch (t) {
        .struct_t => |s| s,
        .pointer => |p| switch (p.elem.*) {
            .struct_t => |s| s,
            else => null,
        },
        else => null,
    };
}

const RangePair = struct {
    lo: u128,
    hi: u128,
};

fn containsU128(items: []const u128, needle: u128) bool {
    for (items) |item| {
        if (item == needle) return true;
    }
    return false;
}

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

fn expectSemaError(source: []const u8, expected_message: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = @import("parser.zig").Parser.init(a, source);
    const program = try p.parse();
    var s = Sema{ .allocator = a };
    try std.testing.expectError(error.Semantic, s.check(&program));
    try std.testing.expectEqualStrings(expected_message, s.diagnostic.?.message);
}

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
    try expectSemaError(
        \\fn main() void {
        \\    const x: i32 = true
        \\}
        \\
    , "expected type 'i32', found 'bool'");
}

test "sema rejects undefined identifier" {
    try expectSemaError(
        \\fn main() void {
        \\    const x = y
        \\}
        \\
    , "undefined identifier 'y'");
}

test "sema rejects assign to const" {
    try expectSemaError(
        \\fn main() void {
        \\    const x: i32 = 1
        \\    x = 2
        \\}
        \\
    , "cannot assign to immutable variable 'x'");
}

test "sema rejects missing return" {
    try expectSemaError(
        \\fn f() i32 {
        \\    const x: i32 = 1
        \\}
        \\fn main() void {
        \\}
        \\
    , "missing return in function 'f'");
}

test "sema rejects out of range literal" {
    try expectSemaError(
        \\fn main() void {
        \\    const x: u8 = 300
        \\}
        \\
    , "integer literal 300 is out of range for type 'u8'");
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
    try expectSemaError(
        \\fn main() void {
        \\    const x: f64 = 1
        \\}
        \\
    , "float types are not supported in milestone 2");
}

test "sema rejects unsupported call" {
    try expectSemaError(
        \\fn main() void {
        \\    std.io.print("hi")
        \\}
        \\
    , "unsupported call 'std.io.print' (milestone 2 supports only std.io.println)");
}

test "sema rejects NUL literal" {
    try expectSemaError(
        \\fn main() void {
        \\    std.io.println("a\0b")
        \\}
        \\
    , "string literal must not contain NUL byte");
}

test "sema rejects duplicate function" {
    try expectSemaError(
        \\fn f() void {
        \\}
        \\fn f() void {
        \\}
        \\fn main() void {
        \\}
        \\
    , "duplicate function 'f'");
}

test "sema rejects main with params" {
    try expectSemaError(
        \\fn main(x: i32) void {
        \\}
        \\
    , "main must take no parameters");
}

test "sema accepts structs arrays slices pointers switch result optional for" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\const MyError = error{A, B}
        \\fn (self: *Point) shift(dx: i32) void {
        \\    self.x += dx
        \\}
        \\fn parse(v: i32) Result(i32, MyError) {
        \\    if (v < 0) {
        \\        return .{ .err = .A }
        \\    }
        \\    return .{ .ok = v }
        \\}
        \\fn find(v: i32) Optional(i32) {
        \\    if (v == 0) {
        \\        return .{ .none }
        \\    }
        \\    return .{ .some = v }
        \\}
        \\fn main() void {
        \\    var p: Point = .{ .x = 1, .y = 2 }
        \\    p.shift(3)
        \\    const arr: [3]i32 = .{ 1, 2, 3 }
        \\    var s: []i32 = arr[0..]
        \\    s[1] = 9
        \\    const ptr: *i32 = &s[0]
        \\    *ptr = 5
        \\    const r: Result(i32, MyError) = parse(p.x)
        \\    const v: i32 = switch (r) {
        \\        .ok => |okv| okv,
        \\        .err => |e| switch (e) {
        \\            .A => 0,
        \\            .B => 1,
        \\        },
        \\    }
        \\    const o: Optional(i32) = find(v)
        \\    const x: i32 = switch (o) {
        \\        .some => |somev| somev,
        \\        .none => 0,
        \\    }
        \\    var total: i32 = 0
        \\    for arr as item: i32, idx: usize {
        \\        if (item == 2) {
        \\            continue
        \\        }
        \\        total += item
        \\    }
        \\    for 0..3 as i: usize {
        \\        total += 1
        \\    }
        \\    for "ab" as c: _ {
        \\        total += 1
        \\    }
        \\    std.io.println(total)
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects unknown field" {
    try expectSemaError(
        \\const Point = struct {
        \\    x: i32,
        \\}
        \\fn main() void {
        \\    const p: Point = .{ .x = 1 }
        \\    const v: i32 = p.y
        \\}
        \\
    , "type 'Point' has no field 'y'");
}

test "sema rejects non-exhaustive switch" {
    try expectSemaError(
        \\const MyError = error{A, B}
        \\fn f(e: MyError) i32 {
        \\    return switch (e) {
        \\        .A => 1,
        \\    }
        \\}
        \\fn main() void {
        \\}
        \\
    , "non-exhaustive switch: missing '.B'");
}

test "sema rejects break outside loop" {
    try expectSemaError(
        \\fn main() void {
        \\    break
        \\}
        \\
    , "break outside loop");
}

test "sema rejects write through const pointer" {
    try expectSemaError(
        \\fn main() void {
        \\    const x: i32 = 1
        \\    const p: *const i32 = &x
        \\    *p = 2
        \\}
        \\
    , "cannot assign to immutable target");
}

test "sema rejects recursive struct by value" {
    try expectSemaError(
        \\const Node = struct {
        \\    next: Node,
        \\}
        \\fn main() void {
        \\}
        \\
    , "recursive struct 'Node' must contain a pointer");
}

test "sema rejects wrong for binding type" {
    try expectSemaError(
        \\fn main() void {
        \\    const arr: [2]i32 = .{ 1, 2 }
        \\    for arr as item: u8 {
        \\        std.io.println(item)
        \\    }
        \\}
        \\
    , "for binding type 'u8' does not match element type 'i32'");
}

test "sema rejects duplicate else in switch" {
    try expectSemaError(
        \\fn main() void {
        \\    const x: i32 = 1
        \\    switch (x) {
        \\        else => std.io.println("a"),
        \\        else => std.io.println("b"),
        \\    }
        \\}
        \\
    , "duplicate 'else' in switch");
}
