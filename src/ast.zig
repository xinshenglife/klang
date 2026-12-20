pub const Loc = struct {
    line: u32,
    col: u32,
};

pub const TypeExpr = union(enum) {
    named: struct { name: []const u8, loc: Loc },
    slice: struct { elem: *TypeExpr, is_const: bool, loc: Loc },
    array: struct { len: []const u8, elem: *TypeExpr, loc: Loc },
    pointer: struct { elem: *TypeExpr, is_const: bool, loc: Loc },
    error_set: struct { tags: []const []const u8, loc: Loc },
    error_union: struct { lhs: *TypeExpr, rhs: *TypeExpr, loc: Loc },
    generic: struct { name: []const u8, args: []const *TypeExpr, loc: Loc },
};

pub const Param = struct {
    name: []const u8,
    ty: TypeExpr,
    loc: Loc,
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
};

pub const UnaryOp = enum { neg, not, addr_of, deref };

pub const AssignOp = enum { assign, add, sub, mul, div, mod };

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
        bool_lit: bool,
        string_lit: []const u8,
        ident: []const u8,
        enum_lit: []const u8,
        composite: struct { type_name: ?[]const u8, entries: []const CompositeEntry },
        unary: struct { op: UnaryOp, operand: *Expr },
        binary: struct { op: BinaryOp, lhs: *Expr, rhs: *Expr },
        call: struct { callee: []const u8, args: []const *Expr },
        method_call: struct { receiver: *Expr, name: []const u8, args: []const *Expr },
        field: struct { base: *Expr, name: []const u8 },
        index: struct { base: *Expr, index: *Expr },
        range: struct { start: ?*Expr, end: ?*Expr },
        switch_expr: struct { scrutinee: *Expr, prongs: []const Prong },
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
        var_decl: struct { is_const: bool, name: []const u8, ty: ?TypeExpr, init: *Expr },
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
    };
};

pub const Func = struct {
    name: []const u8,
    params: []const Param,
    return_type: TypeExpr,
    body: *Block,
    loc: Loc,
    is_method: bool = false,
};

pub const FieldDecl = struct {
    name: []const u8,
    ty: TypeExpr,
    loc: Loc,
};

pub const StructDecl = struct {
    name: []const u8,
    fields: []const FieldDecl,
    loc: Loc,
};

pub const ErrorSetDecl = struct {
    name: []const u8,
    tags: []const []const u8,
    loc: Loc,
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
};

pub const Program = struct {
    structs: []const StructDecl = &.{},
    error_sets: []const ErrorSetDecl = &.{},
    interfaces: []const InterfaceDecl = &.{},
    funcs: []const Func = &.{},
};
