pub const Loc = struct {
    line: u32,
    col: u32,
};

pub const Call = struct {
    path: []const []const u8,
    arg_raw: []const u8,
    loc: Loc,
};

pub const Stmt = union(enum) {
    call: Call,
};

pub const Func = struct {
    name: []const u8,
    return_type: []const u8,
    body: []const Stmt,
    loc: Loc,
};

pub const Program = struct {
    funcs: []const Func,
};
