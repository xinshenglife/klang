const std = @import("std");

pub const Loc = struct {
    line: u32,
    col: u32,
};

pub const UnionVariant = struct {
    name: []const u8,
    ty: ?*TypeExpr,
    loc: Loc,
    tag_value: ?[]const u8 = null,
};

pub const EnumFieldDecl = struct {
    name: []const u8,
    value: ?[]const u8 = null,
    loc: Loc,
};

pub const EnumDecl = struct {
    name: []const u8,
    backing: ?[]const u8 = null,
    fields: []const EnumFieldDecl,
    loc: Loc,
    is_pub: bool = false,
    file_id: u32 = 0,
};

pub const UnionFieldDecl = struct {
    name: []const u8,
    ty: ?TypeExpr = null,
    tag_value: ?[]const u8 = null,
    loc: Loc,
    is_pub: bool = false,
};

pub const UnionDecl = struct {
    name: []const u8,
    is_tagged: bool = false,
    backing: ?[]const u8 = null,
    fields: []const UnionFieldDecl,
    loc: Loc,
    is_pub: bool = false,
    file_id: u32 = 0,
};

pub const TypeExpr = union(enum) {
    named: struct { name: []const u8, loc: Loc },
    type_kw: struct { loc: Loc },
    union_enum: struct { variants: []const UnionVariant, backing: ?[]const u8 = null, loc: Loc },
    inline_enum: struct { backing: ?[]const u8 = null, fields: []const EnumFieldDecl, loc: Loc },
    inline_union: struct { is_tagged: bool, backing: ?[]const u8 = null, fields: []const UnionFieldDecl, loc: Loc },
    slice: struct { elem: *TypeExpr, is_const: bool, loc: Loc },
    array: struct { len_expr: *Expr, elem: *TypeExpr, loc: Loc },
    pointer: struct { elem: *TypeExpr, is_const: bool, loc: Loc },
    error_set: struct { tags: []const []const u8, loc: Loc },
    empty_struct: struct { loc: Loc },
    error_union: struct { lhs: *TypeExpr, rhs: *TypeExpr, loc: Loc },
    generic: struct { name: []const u8, args: []const *TypeExpr, loc: Loc },
    fn_type: struct { params: []const *TypeExpr, ret: *TypeExpr, loc: Loc },
    tuple: struct { elems: []const *TypeExpr, loc: Loc },
    comptime_expr: *Expr,
};

pub const Param = struct {
    name: []const u8,
    ty: TypeExpr,
    loc: Loc,
    is_comptime: bool = false,
    constraint: ?[]const u8 = null,
    constraint_args: []const *TypeExpr = &.{},
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    mod,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    and_op,
    or_op,
    bit_and,
    bit_or,
    bit_xor,
    shl,
    shr,
};

pub const UnaryOp = enum { neg, not, bit_not, addr_of, deref };

pub const AssignOp = enum { assign, add, sub, mul, div, mod, bit_and, bit_or, bit_xor, shl, shr };

pub const CompositeEntry = struct {
    name: ?[]const u8,
    value: ?*Expr,
    loc: Loc,
};

pub const Pattern = union(enum) {
    tag: []const u8,
    int_lit: []const u8,
    int_range: struct { start: []const u8, end: []const u8 },
    else_pattern,
};

pub const ProngBody = union(enum) {
    expr: *Expr,
    block: *Block,
    return_stmt: ?*Expr,
    unreachable_prong,
};

pub const Prong = struct {
    pattern: Pattern,
    capture: ?[]const u8,
    body: ProngBody,
    loc: Loc,
};

pub const Expr = struct {
    loc: Loc,
    kind: Kind,

    pub const Kind = union(enum) {
        int_lit: []const u8,
        float_lit: []const u8,
        bool_lit: bool,
        string_lit: []const u8,
        ident: []const u8,
        generic_type_value: struct { name: []const u8, args: []const *TypeExpr },
        undefined_lit,
        enum_lit: []const u8,
        composite: struct { type_name: ?[]const u8, entries: []const CompositeEntry },
        generic_composite: struct { name: []const u8, args: []const *TypeExpr, entries: []const CompositeEntry },
        unary: struct { op: UnaryOp, operand: *Expr },
        binary: struct { op: BinaryOp, lhs: *Expr, rhs: *Expr },
        call: struct { callee: []const u8, args: []const *Expr },
        method_call: struct { receiver: *Expr, name: []const u8, args: []const *Expr },
        field: struct { base: *Expr, name: []const u8 },
        index: struct { base: *Expr, index: *Expr },
        range: struct { start: ?*Expr, end: ?*Expr },
        switch_expr: struct { scrutinee: *Expr, prongs: []const Prong },
        func_lit: struct { params: []const Param, return_type: TypeExpr, body: *Block },
        tuple_lit: struct { elems: []const *Expr },
        comptime_expr: *Expr,
        comptime_const: struct { text: []const u8, ty: []const u8 },
        type_expr: *TypeExpr,
    };
};

pub const Block = struct {
    stmts: []const Stmt,
    loc: Loc,
};

pub const ElseBranch = union(enum) {
    block: *Block,
    if_stmt: *Stmt,
};

pub const Stmt = struct {
    loc: Loc,
    kind: Kind,

    pub const Kind = union(enum) {
        var_decl: struct { is_const: bool, name: []const u8, ty: ?TypeExpr, init: *Expr, synthetic: bool = false },
        return_stmt: ?*Expr,
        if_stmt: struct { cond: *Expr, then_block: *Block, else_branch: ?ElseBranch },
        while_stmt: struct { cond: *Expr, body: *Block },
        for_stmt: struct {
            iterable: *Expr,
            item_name: []const u8,
            item_ty: ?TypeExpr,
            index_name: ?[]const u8,
            index_ty: ?TypeExpr,
            body: *Block,
        },
        defer_stmt: *Expr,
        block: *Block,
        assign: struct { target: *Expr, op: AssignOp, value: *Expr },
        expr_stmt: *Expr,
        break_stmt,
        continue_stmt,
        unreachable_stmt,
    };
};

pub const Func = struct {
    name: []const u8,
    params: []const Param,
    return_type: TypeExpr,
    body: *Block,
    loc: Loc,
    is_method: bool = false,
    is_pub: bool = false,
    file_id: u32 = 0,
    is_comptime: bool = false,
    static_owner: ?[]const u8 = null,
    is_extern: bool = false,
    is_extern_export: bool = false,
    is_extern_klang: bool = false,
    is_varargs: bool = false,
    is_std: bool = false,
};

pub const FieldDecl = struct {
    name: []const u8,
    ty: TypeExpr,
    loc: Loc,
    is_pub: bool = false,
};

pub const StructDecl = struct {
    name: []const u8,
    fields: []const FieldDecl,
    loc: Loc,
    is_pub: bool = false,
    file_id: u32 = 0,
    type_params: []const Param = &.{},
};

pub const ErrorSetDecl = struct {
    name: []const u8,
    tags: []const []const u8,
    loc: Loc,
    is_pub: bool = false,
    file_id: u32 = 0,
};

pub const InterfaceMethod = struct {
    name: []const u8,
    params: []const Param,
    return_type: TypeExpr,
    loc: Loc,
};

pub const InterfaceDecl = struct {
    name: []const u8,
    methods: []const InterfaceMethod,
    loc: Loc,
    is_pub: bool = false,
    file_id: u32 = 0,
    type_params: []const Param = &.{},
    assoc_types: []const []const u8 = &.{},
};

pub const ImportDecl = struct {
    module: []const u8,
    file: []const u8,
    alias: []const u8,
    is_self: bool = false,
    loc: Loc,
    file_id: u32 = 0,
};

pub const ThreadLocalDecl = struct {
    name: []const u8,
    ty: TypeExpr,
    init: *Expr,
    loc: Loc,
    is_pub: bool = false,
    file_id: u32 = 0,
};

pub const TestDecl = struct {
    name: []const u8,
    has_t: bool = false,
    body: *Block,
    loc: Loc,
    file_id: u32 = 0,
};

pub const Program = struct {
    structs: []const StructDecl = &.{},
    enums: []const EnumDecl = &.{},
    unions: []const UnionDecl = &.{},
    error_sets: []const ErrorSetDecl = &.{},
    interfaces: []const InterfaceDecl = &.{},
    funcs: []const Func = &.{},
    thread_locals: []const ThreadLocalDecl = &.{},
    imports: []const ImportDecl = &.{},
    tests: []const TestDecl = &.{},
};

pub const ComptimeConst = struct {
    text: []const u8,
    ty: []const u8,
};

pub const TypeSubst = struct {
    types: std.StringHashMapUnmanaged([]const u8) = .empty,
    values: std.StringHashMapUnmanaged(ComptimeConst) = .empty,
};

pub fn cloneTypeExpr(a: std.mem.Allocator, te: TypeExpr, subst: *const TypeSubst) error{OutOfMemory}!TypeExpr {
    return switch (te) {
        .named => |n| blk: {
            if (subst.values.get(n.name)) |c| {
                const e = try a.create(Expr);
                e.* = .{ .loc = n.loc, .kind = .{ .comptime_const = .{ .text = c.text, .ty = c.ty } } };
                break :blk .{ .comptime_expr = e };
            }
            if (subst.types.get(n.name)) |rep| break :blk .{ .named = .{ .name = rep, .loc = n.loc } };
            break :blk te;
        },
        .type_kw => te,
        .union_enum => |u| blk: {
            const variants = try a.alloc(UnionVariant, u.variants.len);
            for (u.variants, 0..) |v, i| {
                var nty: ?*TypeExpr = null;
                if (v.ty) |vt| {
                    const nt = try a.create(TypeExpr);
                    nt.* = try cloneTypeExpr(a, vt.*, subst);
                    nty = nt;
                }
                variants[i] = .{ .name = v.name, .ty = nty, .loc = v.loc, .tag_value = v.tag_value };
            }
            break :blk .{ .union_enum = .{ .variants = variants, .backing = u.backing, .loc = u.loc } };
        },
        .inline_enum => |e| .{ .inline_enum = .{ .backing = e.backing, .fields = e.fields, .loc = e.loc } },
        .inline_union => |u| blk: {
            const fields = try a.alloc(UnionFieldDecl, u.fields.len);
            for (u.fields, 0..) |f, i| {
                var nty: ?TypeExpr = null;
                if (f.ty) |ft| nty = try cloneTypeExpr(a, ft, subst);
                fields[i] = .{ .name = f.name, .ty = nty, .tag_value = f.tag_value, .loc = f.loc, .is_pub = f.is_pub };
            }
            break :blk .{ .inline_union = .{ .is_tagged = u.is_tagged, .backing = u.backing, .fields = fields, .loc = u.loc } };
        },
        .slice => |s| blk: {
            const elem = try a.create(TypeExpr);
            elem.* = try cloneTypeExpr(a, s.elem.*, subst);
            break :blk .{ .slice = .{ .elem = elem, .is_const = s.is_const, .loc = s.loc } };
        },
        .array => |ar| blk: {
            const elem = try a.create(TypeExpr);
            elem.* = try cloneTypeExpr(a, ar.elem.*, subst);
            const len_expr = try cloneExpr(a, ar.len_expr, subst);
            break :blk .{ .array = .{ .len_expr = len_expr, .elem = elem, .loc = ar.loc } };
        },
        .pointer => |p| blk: {
            const elem = try a.create(TypeExpr);
            elem.* = try cloneTypeExpr(a, p.elem.*, subst);
            break :blk .{ .pointer = .{ .elem = elem, .is_const = p.is_const, .loc = p.loc } };
        },
        .error_set => te,
        .empty_struct => te,
        .error_union => |u| blk: {
            const lhs = try a.create(TypeExpr);
            lhs.* = try cloneTypeExpr(a, u.lhs.*, subst);
            const rhs = try a.create(TypeExpr);
            rhs.* = try cloneTypeExpr(a, u.rhs.*, subst);
            break :blk .{ .error_union = .{ .lhs = lhs, .rhs = rhs, .loc = u.loc } };
        },
        .generic => |g| blk: {
            const args = try a.alloc(*TypeExpr, g.args.len);
            for (g.args, 0..) |arg, i| {
                const na = try a.create(TypeExpr);
                na.* = try cloneTypeExpr(a, arg.*, subst);
                args[i] = na;
            }
            break :blk .{ .generic = .{ .name = g.name, .args = args, .loc = g.loc } };
        },
        .fn_type => |ft| blk: {
            const params = try a.alloc(*TypeExpr, ft.params.len);
            for (ft.params, 0..) |param, i| {
                const np = try a.create(TypeExpr);
                np.* = try cloneTypeExpr(a, param.*, subst);
                params[i] = np;
            }
            const ret = try a.create(TypeExpr);
            ret.* = try cloneTypeExpr(a, ft.ret.*, subst);
            break :blk .{ .fn_type = .{ .params = params, .ret = ret, .loc = ft.loc } };
        },
        .tuple => |tp| blk: {
            const elems = try a.alloc(*TypeExpr, tp.elems.len);
            for (tp.elems, 0..) |elem, i| {
                const ne = try a.create(TypeExpr);
                ne.* = try cloneTypeExpr(a, elem.*, subst);
                elems[i] = ne;
            }
            break :blk .{ .tuple = .{ .elems = elems, .loc = tp.loc } };
        },
        .comptime_expr => |e| .{ .comptime_expr = try cloneExpr(a, e, subst) },
    };
}

pub fn cloneExpr(a: std.mem.Allocator, expr: *const Expr, subst: *const TypeSubst) error{OutOfMemory}!*Expr {
    const out = try a.create(Expr);
    out.* = .{ .loc = expr.loc, .kind = undefined };
    out.kind = switch (expr.kind) {
        .int_lit => |v| .{ .int_lit = v },
        .float_lit => |v| .{ .float_lit = v },
        .bool_lit => |v| .{ .bool_lit = v },
        .string_lit => |v| .{ .string_lit = v },
        .ident => |name| if (subst.values.get(name)) |c|
            .{ .comptime_const = .{ .text = c.text, .ty = c.ty } }
        else
            .{ .ident = subst.types.get(name) orelse name },
        .generic_type_value => |g| blk: {
            const args = try a.alloc(*TypeExpr, g.args.len);
            for (g.args, 0..) |arg, i| {
                const na = try a.create(TypeExpr);
                na.* = try cloneTypeExpr(a, arg.*, subst);
                args[i] = na;
            }
            break :blk .{ .generic_type_value = .{ .name = g.name, .args = args } };
        },
        .type_expr => |te| blk: {
            const nt = try a.create(TypeExpr);
            nt.* = try cloneTypeExpr(a, te.*, subst);
            break :blk .{ .type_expr = nt };
        },
        .undefined_lit => .undefined_lit,
        .enum_lit => |tag| .{ .enum_lit = tag },
        .composite => |c| blk: {
            const entries = try a.alloc(CompositeEntry, c.entries.len);
            for (c.entries, 0..) |entry, i| {
                entries[i] = .{
                    .name = entry.name,
                    .value = if (entry.value) |v| try cloneExpr(a, v, subst) else null,
                    .loc = entry.loc,
                };
            }
            break :blk .{ .composite = .{ .type_name = c.type_name, .entries = entries } };
        },
        .generic_composite => |c| blk: {
            const args = try a.alloc(*TypeExpr, c.args.len);
            for (c.args, 0..) |arg, i| {
                const na = try a.create(TypeExpr);
                na.* = try cloneTypeExpr(a, arg.*, subst);
                args[i] = na;
            }
            const entries = try a.alloc(CompositeEntry, c.entries.len);
            for (c.entries, 0..) |entry, i| {
                entries[i] = .{
                    .name = entry.name,
                    .value = if (entry.value) |v| try cloneExpr(a, v, subst) else null,
                    .loc = entry.loc,
                };
            }
            break :blk .{ .generic_composite = .{ .name = c.name, .args = args, .entries = entries } };
        },
        .unary => |u| .{ .unary = .{ .op = u.op, .operand = try cloneExpr(a, u.operand, subst) } },
        .binary => |b| .{ .binary = .{
            .op = b.op,
            .lhs = try cloneExpr(a, b.lhs, subst),
            .rhs = try cloneExpr(a, b.rhs, subst),
        } },
        .call => |c| blk: {
            const args = try a.alloc(*Expr, c.args.len);
            for (c.args, 0..) |arg, i| args[i] = try cloneExpr(a, arg, subst);
            break :blk .{ .call = .{ .callee = c.callee, .args = args } };
        },
        .method_call => |m| blk: {
            const args = try a.alloc(*Expr, m.args.len);
            for (m.args, 0..) |arg, i| args[i] = try cloneExpr(a, arg, subst);
            break :blk .{ .method_call = .{
                .receiver = try cloneExpr(a, m.receiver, subst),
                .name = m.name,
                .args = args,
            } };
        },
        .field => |f| .{ .field = .{ .base = try cloneExpr(a, f.base, subst), .name = f.name } },
        .index => |ix| .{ .index = .{
            .base = try cloneExpr(a, ix.base, subst),
            .index = try cloneExpr(a, ix.index, subst),
        } },
        .range => |r| .{ .range = .{
            .start = if (r.start) |s| try cloneExpr(a, s, subst) else null,
            .end = if (r.end) |e| try cloneExpr(a, e, subst) else null,
        } },
        .switch_expr => |sw| blk: {
            const prongs = try a.alloc(Prong, sw.prongs.len);
            for (sw.prongs, 0..) |p, i| {
                prongs[i] = .{
                    .pattern = p.pattern,
                    .capture = p.capture,
                    .loc = p.loc,
                    .body = switch (p.body) {
                        .expr => |e| .{ .expr = try cloneExpr(a, e, subst) },
                        .block => |b| .{ .block = try cloneBlock(a, b, subst) },
                        .return_stmt => |r| .{ .return_stmt = if (r) |e| try cloneExpr(a, e, subst) else null },
                        .unreachable_prong => .unreachable_prong,
                    },
                };
            }
            break :blk .{ .switch_expr = .{
                .scrutinee = try cloneExpr(a, sw.scrutinee, subst),
                .prongs = prongs,
            } };
        },
        .func_lit => |fl| blk: {
            const params = try a.alloc(Param, fl.params.len);
            for (fl.params, 0..) |p, i| {
                params[i] = p;
                params[i].ty = try cloneTypeExpr(a, p.ty, subst);
            }
            break :blk .{ .func_lit = .{
                .params = params,
                .return_type = try cloneTypeExpr(a, fl.return_type, subst),
                .body = try cloneBlock(a, fl.body, subst),
            } };
        },
        .tuple_lit => |tl| blk: {
            const elems = try a.alloc(*Expr, tl.elems.len);
            for (tl.elems, 0..) |el, i| elems[i] = try cloneExpr(a, el, subst);
            break :blk .{ .tuple_lit = .{ .elems = elems } };
        },
        .comptime_expr => |e| .{ .comptime_expr = try cloneExpr(a, e, subst) },
        .comptime_const => |c| .{ .comptime_const = .{ .text = c.text, .ty = c.ty } },
    };
    return out;
}

pub fn cloneBlock(a: std.mem.Allocator, block: *const Block, subst: *const TypeSubst) error{OutOfMemory}!*Block {
    const out = try a.create(Block);
    const stmts = try a.alloc(Stmt, block.stmts.len);
    for (block.stmts, 0..) |stmt, i| {
        stmts[i] = .{ .loc = stmt.loc, .kind = undefined };
        stmts[i].kind = switch (stmt.kind) {
            .var_decl => |d| .{ .var_decl = .{
                .is_const = d.is_const,
                .name = d.name,
                .ty = if (d.ty) |te| try cloneTypeExpr(a, te, subst) else null,
                .init = try cloneExpr(a, d.init, subst),
                .synthetic = d.synthetic,
            } },
            .return_stmt => |maybe| .{ .return_stmt = if (maybe) |e| try cloneExpr(a, e, subst) else null },
            .if_stmt => |is| .{ .if_stmt = .{
                .cond = try cloneExpr(a, is.cond, subst),
                .then_block = try cloneBlock(a, is.then_block, subst),
                .else_branch = if (is.else_branch) |eb| switch (eb) {
                    .block => |b| .{ .block = try cloneBlock(a, b, subst) },
                    .if_stmt => |s| .{ .if_stmt = try cloneStmt(a, s, subst) },
                } else null,
            } },
            .while_stmt => |w| .{ .while_stmt = .{
                .cond = try cloneExpr(a, w.cond, subst),
                .body = try cloneBlock(a, w.body, subst),
            } },
            .for_stmt => |f| .{ .for_stmt = .{
                .iterable = try cloneExpr(a, f.iterable, subst),
                .item_name = f.item_name,
                .item_ty = if (f.item_ty) |te| try cloneTypeExpr(a, te, subst) else null,
                .index_name = f.index_name,
                .index_ty = if (f.index_ty) |te| try cloneTypeExpr(a, te, subst) else null,
                .body = try cloneBlock(a, f.body, subst),
            } },
            .defer_stmt => |e| .{ .defer_stmt = try cloneExpr(a, e, subst) },
            .block => |b| .{ .block = try cloneBlock(a, b, subst) },
            .assign => |as| .{ .assign = .{
                .target = try cloneExpr(a, as.target, subst),
                .op = as.op,
                .value = try cloneExpr(a, as.value, subst),
            } },
            .expr_stmt => |e| .{ .expr_stmt = try cloneExpr(a, e, subst) },
            .break_stmt => .break_stmt,
            .continue_stmt => .continue_stmt,
            .unreachable_stmt => .unreachable_stmt,
        };
    }
    out.* = .{ .stmts = stmts, .loc = block.loc };
    return out;
}

fn cloneStmt(a: std.mem.Allocator, stmt: *const Stmt, subst: *const TypeSubst) error{OutOfMemory}!*Stmt {
    const one = try a.alloc(Stmt, 1);
    one[0] = .{ .loc = stmt.loc, .kind = undefined };
    one[0].kind = switch (stmt.kind) {
        .if_stmt => |is| .{ .if_stmt = .{
            .cond = try cloneExpr(a, is.cond, subst),
            .then_block = try cloneBlock(a, is.then_block, subst),
            .else_branch = if (is.else_branch) |eb| switch (eb) {
                .block => |b| .{ .block = try cloneBlock(a, b, subst) },
                .if_stmt => |s| .{ .if_stmt = try cloneStmt(a, s, subst) },
            } else null,
        } },
        else => stmt.kind,
    };
    return &one[0];
}

pub fn cloneFunc(a: std.mem.Allocator, func: *const Func, subst: *const TypeSubst, new_name: []const u8) anyerror!Func {
    var params: std.ArrayList(Param) = .empty;
    for (func.params) |p| {
        if (p.is_comptime) continue;
        var np = p;
        np.ty = try cloneTypeExpr(a, p.ty, subst);
        try params.append(a, np);
    }
    return .{
        .name = new_name,
        .params = try params.toOwnedSlice(a),
        .return_type = try cloneTypeExpr(a, func.return_type, subst),
        .body = try cloneBlock(a, func.body, subst),
        .loc = func.loc,
        .is_method = func.is_method,
        .is_pub = func.is_pub,
        .file_id = func.file_id,
        .is_comptime = func.is_comptime,
        .static_owner = func.static_owner,
        .is_extern = func.is_extern,
        .is_extern_export = func.is_extern_export,
        .is_varargs = func.is_varargs,
        .is_std = func.is_std,
    };
}
