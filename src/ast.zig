pub const Loc = struct {
    line: u32,
    col: u32,
};

pub const TypeExpr = union(enum) {
    named: struct { name: []const u8, loc: Loc },
    const_slice: struct { elem: []const u8, loc: Loc },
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

pub const UnaryOp = enum { neg, not };

pub const AssignOp = enum { assign, add, sub, mul, div, mod };

pub const Expr = struct {
    loc: Loc,
    kind: Kind,

    pub const Kind = union(enum) {
        int_lit: []const u8,
        bool_lit: bool,
        string_lit: []const u8,
        ident: []const u8,
        path: []const []const u8,
        unary: struct { op: UnaryOp, operand: *Expr },
        binary: struct { op: BinaryOp, lhs: *Expr, rhs: *Expr },
        call: struct { callee: []const []const u8, args: []const *Expr },
        method_call: struct { receiver: *Expr, name: []const u8, args: []const *Expr },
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
        defer_stmt: *Expr,
        block: *Block,
        assign: struct { target: []const u8, op: AssignOp, value: *Expr },
        expr_stmt: *Expr,
    };
};

pub const Func = struct {
    name: []const u8,
    params: []const Param,
    return_type: TypeExpr,
    body: *Block,
    loc: Loc,
};

pub const Program = struct {
    funcs: []const Func,
};
