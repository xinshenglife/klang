const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");

const stdlib = @import("stdlib.zig");

pub const IntType = struct {
    signed: bool,
    bits: u16,
};

pub const FloatType = struct {
    bits: u16,
};

pub const StructField = struct {
    name: []const u8,
    ty: *const Type,
    is_pub: bool = true,
    file_id: u32 = 0,
};

pub const StructInfo = struct {
    name: []const u8,
    fields: []const StructField = &.{},
    loc: ast.Loc = .{ .line = 1, .col = 1 },
    file_id: u32 = 0,
    is_pub: bool = false,
    display_name: ?[]const u8 = null,
    generic_desc: ?[]const u8 = null,
    generic_origin: ?[]const u8 = null,
    generic_args: []const ComptimeArg = &.{},
};

pub const EnumEntry = struct {
    name: []const u8,
    value: i128,
};

pub const EnumInfo = struct {
    name: []const u8,
    backing: IntType = .{ .signed = false, .bits = 32 },
    fields: []const EnumEntry = &.{},
    loc: ast.Loc = .{ .line = 1, .col = 1 },
    file_id: u32 = 0,
    is_pub: bool = false,
    display_name: ?[]const u8 = null,
};

pub const UnionFieldInfo = struct {
    name: []const u8,
    ty: ?*const Type = null,
    is_pub: bool = true,
    file_id: u32 = 0,
};

pub const UnionInfo = struct {
    name: []const u8,
    is_tagged: bool = false,
    backing: IntType = .{ .signed = false, .bits = 32 },
    fields: []const UnionFieldInfo = &.{},
    loc: ast.Loc = .{ .line = 1, .col = 1 },
    file_id: u32 = 0,
    is_pub: bool = false,
    display_name: ?[]const u8 = null,
};

pub const ErrorSetInfo = struct {
    name: ?[]const u8,
    tags: []const []const u8,
    file_id: u32 = 0,
    is_pub: bool = false,
};

pub const ResultInfo = struct {
    ok: *const Type,
    err: *const Type,
};

pub const OptionalInfo = struct {
    payload: *const Type,
};

pub const FuncType = struct {
    params: []const Type,
    ret: Type,
};

pub const IterSourceKind = enum { slice, range, custom };

pub const IterRecvKind = enum { value, ptr, ptr_const, deref_value };

pub const IterSourceInfo = struct {
    kind: IterSourceKind,
    elem: *const Type,
    slice_ty: Type = .void,
    iter_ty: Type = .void,
    is_builtin_iter: bool = false,
    needs_iterate: bool = false,
    iterate_symbol: []const u8 = "",
    iterate_recv: IterRecvKind = .value,
    iterate_recv_ty: Type = .void,
    next_symbol: []const u8 = "",
    next_recv: IterRecvKind = .value,
    next_recv_ty: Type = .void,
    state_field: usize = 0,
    aux_field: usize = 0,
};

pub const IterInfo = struct {
    elem: *const Type,
    a: IterSourceInfo,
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

pub const InterfaceRecvKind = enum { ptr, ptr_const, value };

pub const InterfaceMethodInfo = struct {
    name: []const u8,
    recv_kind: InterfaceRecvKind,
    params: []const Type,
    ret: Type,
};

pub const AssocBinding = struct {
    name: []const u8,
    ty: Type,
};

pub const InterfaceInfo = struct {
    name: []const u8,
    methods: []const InterfaceMethodInfo = &.{},
    loc: ast.Loc = .{ .line = 1, .col = 1 },
    file_id: u32 = 0,
    is_pub: bool = false,
    display_name: ?[]const u8 = null,
    assoc_types: []const []const u8 = &.{},
    assoc_bindings: []const AssocBinding = &.{},
    base_iface: ?*const InterfaceInfo = null,
    generic_origin: ?[]const u8 = null,
    generic_args: []const ComptimeArg = &.{},
};

pub const AssocType = struct {
    iface: *const InterfaceInfo,
    name: []const u8,
};

pub const IfaceVtable = struct {
    iface: *const InterfaceInfo,
    concrete: Type,
    method_symbols: []const []const u8,
};

pub const IntConvOp = enum { from, truncate, bitcast, wrap };

pub const GenericParamKind = enum { type_param, value_param };

pub const GenericTypeParam = struct {
    name: []const u8,
    kind: GenericParamKind = .type_param,
    constraint: ?*const InterfaceInfo = null,
    constraint_generic: ?[]const u8 = null,
    constraint_args_ast: []const *ast.TypeExpr = &.{},
    value_ty: Type = .void,
    value_ty_expr: ?ast.TypeExpr = null,
};

pub const ComptimeArg = union(enum) {
    type_arg: Type,
    value_arg: ast.ComptimeConst,
};

pub const GenericFuncInfo = struct {
    name: []const u8,
    ast: *const ast.Func,
    type_params: []const GenericTypeParam,
    runtime_param_count: usize,
    loc: ast.Loc,
    file_id: u32 = 0,
    is_pub: bool = false,
    is_static: bool = false,
};

pub const Specialization = struct {
    generic_index: usize,
    comptime_args: []const ComptimeArg,
    func_index: usize,
};

pub const ComptimeFuncInfo = struct {
    ast: *const ast.Func,
    file_id: u32,
    is_pub: bool,
};

pub const Type = union(enum) {
    void,
    bool_t,
    int: IntType,
    float: FloatType,
    str,
    array: ArrayType,
    slice: SliceType,
    pointer: PtrType,
    struct_t: *const StructInfo,
    enum_t: *const EnumInfo,
    union_t: *const UnionInfo,
    error_set: *const ErrorSetInfo,
    result_t: *const ResultInfo,
    optional_t: *const OptionalInfo,
    interface_t: *const InterfaceInfo,
    func_t: *const FuncType,
    allocator,
    self_t,
    assoc_t: AssocType,

    pub fn eql(a: Type, b: Type) bool {
        return switch (a) {
            .void => b == .void,
            .bool_t => b == .bool_t,
            .str => b == .str,
            .int => |ai| switch (b) {
                .int => |bi| ai.signed == bi.signed and ai.bits == bi.bits,
                else => false,
            },
            .float => |af| switch (b) {
                .float => |bf| af.bits == bf.bits,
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
            .enum_t => |ae| switch (b) {
                .enum_t => |be| ae == be,
                else => false,
            },
            .union_t => |au| switch (b) {
                .union_t => |bu| au == bu,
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
            .interface_t => |ai| switch (b) {
                .interface_t => |bi| ai == bi,
                else => false,
            },
            .func_t => |af| switch (b) {
                .func_t => |bf| blk: {
                    if (af.params.len != bf.params.len or !af.ret.eql(bf.ret)) break :blk false;
                    for (af.params, bf.params) |ap, bp| {
                        if (!ap.eql(bp)) break :blk false;
                    }
                    break :blk true;
                },
                else => false,
            },
            .allocator => b == .allocator,
            .self_t => b == .self_t,
            .assoc_t => |aa| switch (b) {
                .assoc_t => |bb| aa.iface == bb.iface and std.mem.eql(u8, aa.name, bb.name),
                else => false,
            },
        };
    }

    pub fn isAssignableFrom(expected: Type, actual: Type) bool {
        if (expected.eql(actual)) return true;
        if (expected == .slice and actual == .slice) {
            return expected.slice.is_const and !actual.slice.is_const and expected.slice.elem.*.eql(actual.slice.elem.*);
        }
        if (expected == .slice and actual == .array) {
            return expected.slice.elem.*.eql(actual.array.elem.*);
        }
        if (expected == .str and actual == .array) {
            return isU8(actual.array.elem.*);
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
        if (expected == .interface_t and actual == .interface_t) {
            if (actual.interface_t.base_iface) |base| return base == expected.interface_t;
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

fn expectEqSupported(t: Type) bool {
    return switch (t) {
        .void, .int, .float, .bool_t, .enum_t, .error_set, .str => true,
        .slice => |sl| expectEqSupported(sl.elem.*),
        .array => |a| expectEqSupported(a.elem.*),
        .struct_t => |si| blk: {
            for (si.fields) |f| {
                if (!expectEqSupported(f.ty.*)) break :blk false;
            }
            break :blk true;
        },
        .union_t => |ui| blk: {
            if (!ui.is_tagged) break :blk false;
            for (ui.fields) |f| {
                if (f.ty) |ft| {
                    if (!expectEqSupported(ft.*)) break :blk false;
                }
            }
            break :blk true;
        },
        .result_t => |ri| expectEqSupported(ri.ok.*) and expectEqSupported(ri.err.*),
        .optional_t => |oi| expectEqSupported(oi.payload.*),
        else => false,
    };
}

fn isStrLike(t: Type) bool {
    return switch (t) {
        .str => true,
        .slice => |sl| isU8(sl.elem.*),
        else => false,
    };
}

fn isPrintableValue(t: Type) bool {
    return switch (t) {
        .void, .bool_t, .str, .int, .float, .error_set, .pointer, .interface_t, .func_t, .allocator => true,
        .slice => |sl| isPrintableValue(sl.elem.*),
        .array => |a| isPrintableValue(a.elem.*),
        .optional_t => |o| isPrintableValue(o.payload.*),
        .result_t => |r| isPrintableValue(r.ok.*) and isPrintableValue(r.err.*),
        .struct_t => |si| blk: {
            for (si.fields) |f| {
                if (!isPrintableValue(f.ty.*)) break :blk false;
            }
            break :blk true;
        },
        .union_t => |u| blk: {
            for (u.fields) |f| {
                if (f.ty) |ft| {
                    if (!isPrintableValue(ft.*)) break :blk false;
                }
            }
            break :blk true;
        },
        .enum_t => true,
        else => false,
    };
}

pub const TestingAssertKind = enum { eq, ne, true_, false_, ok, err, some, none };

pub const LooseTestRet = enum { unit_only, unit_or_result };

pub const TestInfo = struct {
    name: []const u8,
    symbol: []const u8,
    has_t: bool,
    file_id: u32,
    loc: ast.Loc,
};

pub const CallTarget = union(enum) {
    user: []const u8,
    user_skip: struct { symbol: []const u8, skip: usize },
    static_method: []const u8,
    generic_static: struct { symbol: []const u8, skip: usize },
    inline_asm: struct {
        template: []const u8,
        constraints: []const u8 = "\"\"",
        output_index: ?usize = null,
        output_ty: Type = .void,
    },
    builtin_println,
    builtin_print,
    builtin_panic,
    std_assert,
    testing_expect_eq,
    testing_expect_ne,
    testing_expect_true,
    testing_expect_false,
    testing_expect_ok,
    testing_expect_err,
    testing_expect_some,
    testing_expect_none,
    testing_all,
    testing_unwrap_ok,
    testing_t_expect: struct { kind: TestingAssertKind, loc: ast.Loc, file_id: u32 },
    interface_from: struct { vti: usize, by_value: bool },
    interface_method: struct { iface: *const InterfaceInfo, method_index: usize },
    int_conv: struct { op: IntConvOp, target: Type, source: Type },
    allocator_init,
    mem_alloc_bytes,
    mem_realloc_bytes,
    mem_free,
    mem_sizeof: Type,
    mem_slice_ptr: Type,
    mem_raw_to_slice: Type,
    array_list_init: Type,
    array_list_unmanaged_init: Type,
    array_list_unmanaged_ordered_remove: Type,
    array_list_unmanaged_swap_remove: Type,
    func_value: *const FuncType,
    func_ref: []const u8,
    build_standard_target,
    build_add_executable,
    build_install_artifact,
    build_link_lib,
    time_timestamp,
    time_sleep,
    time_nano_timestamp,
    time_millis,
    iter_self,
    iter_next: *const IterInfo,
    thread_spawn,
    thread_join,
    thread_detach,
    coroutine_spawn,
    coroutine_resume,
    coroutine_is_done,
    coroutine_yield,
    task_spawn,
    task_join,
    task_is_done,
    mutex_init,
    mutex_lock,
    mutex_unlock,
    mutex_deinit,
    mutex_try_lock,
    rwlock_init,
    rwlock_lock_read,
    rwlock_unlock_read,
    rwlock_lock_write,
    rwlock_unlock_write,
    rwlock_deinit,
    condvar_init,
    condvar_wait,
    condvar_signal,
    condvar_broadcast,
    condvar_deinit,
    atomic_init: Type,
    atomic_load: Type,
    atomic_store: Type,
    atomic_fetch_add: Type,
    atomic_fetch_sub: Type,
    atomic_swap: Type,
    atomic_cmpxchg: Type,
    atomic_fetch_and: Type,
    atomic_fetch_or: Type,
    atomic_fetch_xor: Type,
    async_start: Type,
    async_map: Type,
    async_run: Type,
    async_and_then: Type,
    async_join: Type,
    async_race: Type,
    channel_init: Type,
    channel_send: Type,
    channel_receive: Type,
    channel_close: Type,
    channel_try_send: Type,
    channel_try_receive: Type,
    channel_len,
    channel_is_empty,
    channel_is_closed,
    enum_to_int: *const EnumInfo,
    enum_from_int: *const EnumInfo,
};

pub const FuncInfo = struct {
    name: []const u8,
    params: []const Type,
    ret: Type,
    symbol: []const u8 = "",
    is_method: bool = false,
    file_id: u32 = 0,
    is_pub: bool = false,
    is_extern: bool = false,
    is_extern_export: bool = false,
    is_extern_klang: bool = false,
    is_varargs: bool = false,
};

pub const ThreadLocalInfo = struct {
    name: []const u8,
    ty: Type,
    init: *const ast.Expr,
    loc: ast.Loc,
    file_id: u32,
    is_pub: bool,
};

pub const Capture = struct {
    name: []const u8,
    ty: Type,
};

pub const Checked = struct {
    expr_types: std.AutoHashMapUnmanaged(*const ast.Expr, Type) = .empty,
    call_targets: std.AutoHashMapUnmanaged(*const ast.Expr, CallTarget) = .empty,
    func_lit_symbols: std.AutoHashMapUnmanaged(*const ast.Expr, []const u8) = .empty,
    func_captures: std.StringHashMapUnmanaged([]const Capture) = .empty,
    decl_types: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
    param_types: std.AutoHashMapUnmanaged(*const ast.Param, Type) = .empty,
    for_item_types: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
    switch_diverges: std.AutoHashMapUnmanaged(*const ast.Expr, bool) = .empty,
    error_tag_ids: std.StringHashMapUnmanaged(i32) = .empty,
    error_tag_id_names: std.AutoHashMapUnmanaged(i32, []const u8) = .empty,
    funcs: []const FuncInfo = &.{},
    func_asts: []const *const ast.Func = &.{},
    thread_locals: []const ThreadLocalInfo = &.{},
    build_script: bool = false,
    tests: []const TestInfo = &.{},
    structs: []const *StructInfo = &.{},
    enums: []const *EnumInfo = &.{},
    unions: []const *UnionInfo = &.{},
    interfaces: []const *InterfaceInfo = &.{},
    iface_vtables: []const IfaceVtable = &.{},
    iter_infos: std.AutoHashMapUnmanaged(*const StructInfo, *const IterInfo) = .empty,
    task_elems: std.AutoHashMapUnmanaged(*const StructInfo, Type) = .empty,
    comptime_values: std.AutoHashMapUnmanaged(*const ast.Expr, []const u8) = .empty,

    pub fn lookupFunc(self: *const Checked, name: []const u8) ?*const FuncInfo {
        for (self.funcs) |*f| {
            if (std.mem.eql(u8, f.name, name)) return f;
        }
        return null;
    }

    pub fn lookupFuncBySymbol(self: *const Checked, symbol: []const u8) ?*const FuncInfo {
        for (self.funcs) |*f| {
            if (std.mem.eql(u8, f.symbol, symbol)) return f;
        }
        return null;
    }

    pub fn lookupThreadLocal(self: *const Checked, name: []const u8) ?*const ThreadLocalInfo {
        for (self.thread_locals) |*tl| {
            if (std.mem.eql(u8, tl.name, name)) return tl;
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

pub const TaggedKind = enum { error_set, union_enum, result, optional };

pub const TaggedField = struct {
    name: []const u8,
    tag_value: i128,
    payload: ?*const Type,
    is_pub: bool,
    file_id: u32,
};

/// 错误集、Result、Optional 与 union(enum) 共享的带标签变体视图：语言层仍由
/// 各自独立类型承载，语义检查与代码生成只通过此视图读取变体与标签值。
pub const TaggedView = struct {
    kind: TaggedKind,
    error_set_info: ?*const ErrorSetInfo = null,
    union_info: ?*const UnionInfo = null,
    result_info: ?*const ResultInfo = null,
    optional_info: ?*const OptionalInfo = null,

    pub fn backing(self: TaggedView) IntType {
        return switch (self.kind) {
            .error_set => .{ .signed = false, .bits = 32 },
            .union_enum => self.union_info.?.backing,
            .result, .optional => .{ .signed = false, .bits = 8 },
        };
    }

    pub fn fieldCount(self: TaggedView) usize {
        return switch (self.kind) {
            .error_set => self.error_set_info.?.tags.len,
            .union_enum => self.union_info.?.fields.len,
            .result, .optional => 2,
        };
    }

    pub fn fieldName(self: TaggedView, idx: usize) []const u8 {
        return switch (self.kind) {
            .error_set => self.error_set_info.?.tags[idx],
            .union_enum => self.union_info.?.fields[idx].name,
            .result => if (idx == 0) "ok" else "err",
            .optional => if (idx == 0) "some" else "none",
        };
    }

    pub fn fieldPayload(self: TaggedView, idx: usize) ?*const Type {
        return switch (self.kind) {
            .error_set => null,
            .union_enum => self.union_info.?.fields[idx].ty,
            .result => if (idx == 0) self.result_info.?.ok else self.result_info.?.err,
            .optional => if (idx == 0) self.optional_info.?.payload else null,
        };
    }

    pub fn fieldIsPub(self: TaggedView, idx: usize) bool {
        return switch (self.kind) {
            .error_set => true,
            .union_enum => self.union_info.?.fields[idx].is_pub,
            .result, .optional => true,
        };
    }

    pub fn fieldFileId(self: TaggedView, idx: usize) u32 {
        return switch (self.kind) {
            .error_set => self.error_set_info.?.file_id,
            .union_enum => self.union_info.?.fields[idx].file_id,
            .result, .optional => 0,
        };
    }

    pub fn find(self: TaggedView, name: []const u8) ?usize {
        var i: usize = 0;
        while (i < self.fieldCount()) : (i += 1) {
            if (std.mem.eql(u8, self.fieldName(i), name)) return i;
        }
        return null;
    }

    pub fn displayName(self: TaggedView) []const u8 {
        return switch (self.kind) {
            .error_set => self.error_set_info.?.name orelse "error set",
            .union_enum => blk: {
                if (self.union_info.?.display_name) |d| break :blk d;
                const name = self.union_info.?.name;
                if (std.mem.lastIndexOfScalar(u8, name, '$')) |i| break :blk name[i + 1 ..];
                break :blk name;
            },
            .result => "Result",
            .optional => "Optional",
        };
    }

    pub fn fieldAt(self: TaggedView, checked: *const Checked, idx: usize) TaggedField {
        return switch (self.kind) {
            .error_set => .{
                .name = self.fieldName(idx),
                .tag_value = @intCast(checked.errorTagId(self.fieldName(idx)).?),
                .payload = null,
                .is_pub = true,
                .file_id = self.fieldFileId(idx),
            },
            .union_enum => .{
                .name = self.fieldName(idx),
                .tag_value = @intCast(idx),
                .payload = self.fieldPayload(idx),
                .is_pub = self.fieldIsPub(idx),
                .file_id = self.fieldFileId(idx),
            },
            .result => .{
                .name = self.fieldName(idx),
                .tag_value = @intCast(idx),
                .payload = self.fieldPayload(idx),
                .is_pub = true,
                .file_id = 0,
            },
            .optional => .{
                .name = self.fieldName(idx),
                .tag_value = if (idx == 0) 1 else 0,
                .payload = self.fieldPayload(idx),
                .is_pub = true,
                .file_id = 0,
            },
        };
    }
};

pub fn taggedView(t: Type) ?TaggedView {
    return switch (t) {
        .error_set => |es| .{ .kind = .error_set, .error_set_info = es },
        .union_t => |ui| if (ui.is_tagged) .{ .kind = .union_enum, .union_info = ui } else null,
        .result_t => |ri| .{ .kind = .result, .result_info = ri },
        .optional_t => |oi| .{ .kind = .optional, .optional_info = oi },
        else => null,
    };
}

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
    file_id: u32 = 0,
};

const TypeVis = struct {
    file_id: u32,
    is_pub: bool,
};

const VarInfo = struct {
    ty: Type,
    mutable: bool,
    captured: bool = false,
    escaped: bool = false,
    initialized: bool = true,
    const_val: ?ConstVal = null,
    thread_local: bool = false,
};

const Scope = struct {
    vars: std.StringHashMapUnmanaged(VarInfo) = .empty,
};

const CaptureFrame = struct {
    base_depth: usize,
    captures: std.ArrayList(Capture) = .empty,
};

const TypeSubstFrame = struct {
    map: std.StringHashMapUnmanaged(Type) = .empty,
    values: std.StringHashMapUnmanaged(ast.ComptimeConst) = .empty,
};

pub const StructConstField = struct { name: []const u8, value: ConstVal };

pub const ConstVal = union(enum) {
    void_val,
    int: i128,
    bool_t: bool,
    float: f64,
    str: []const u8,
    array: []const ConstVal,
    struct_val: []const StructConstField,
    enum_val: struct { info: *const EnumInfo, tag: []const u8, value: i128 },
    union_val: struct { info: *const UnionInfo, tag: []const u8, payload: ?*const ConstVal },
};

const EvalVar = struct {
    value: ConstVal,
    is_const: bool,
};

const EvalScope = struct {
    vars: std.StringHashMapUnmanaged(EvalVar) = .empty,
    defers: std.ArrayList(*const ast.Expr) = .empty,
};

const EvalCtx = struct {
    scopes: std.ArrayList(EvalScope) = .empty,
    depth: usize = 0,
};

const EvalFlow = union(enum) {
    normal: ConstVal,
    ret: ConstVal,
    brk,
    cont,
};

const GenericSelfCtx = struct {
    self_ty: Type,
    assoc: []const AssocBinding = &.{},
};

fn parseComptimeIntText(raw_in: []const u8) !i128 {
    if (raw_in.len == 0) return error.InvalidCharacter;
    if (raw_in[0] == '-') {
        const v = try parseComptimeIntText(raw_in[1..]);
        const neg = @subWithOverflow(@as(i128, 0), v);
        if (neg[1] != 0) return error.Overflow;
        return neg[0];
    }
    const v = try lexer.parseIntLiteral(raw_in);
    if (v > @as(u128, @intCast(std.math.maxInt(i128)))) return error.Overflow;
    return @intCast(v);
}

fn fnv1a32(name: []const u8) u32 {
    var hash: u32 = 2166136261;
    for (name) |b| {
        hash ^= b;
        hash *%= 16777619;
    }
    return hash;
}

fn binaryOpText(op: ast.BinaryOp) []const u8 {
    return switch (op) {
        .bit_and => "&",
        .bit_or => "|",
        .bit_xor => "^",
        .shl => "<<",
        .shr => ">>",
        else => unreachable,
    };
}

fn compoundAssignOpText(op: ast.AssignOp) []const u8 {
    return switch (op) {
        .bit_and => "&=",
        .bit_or => "|=",
        .bit_xor => "^=",
        .shl => "<<=",
        .shr => ">>=",
        else => unreachable,
    };
}

fn comptimeIntFits(v: i128, it: IntType) bool {
    if (it.signed) {
        if (it.bits >= 128) return true;
        const half: i128 = @as(i128, 1) << @intCast(it.bits - 1);
        return v >= -half and v <= half - 1;
    }
    if (v < 0) return false;
    if (it.bits >= 127) return true;
    const maxv: i128 = (@as(i128, 1) << @intCast(it.bits)) - 1;
    return v <= maxv;
}

fn comptimeTypeName(a: std.mem.Allocator, ty: Type) error{OutOfMemory}![]const u8 {
    return switch (ty) {
        .bool_t => "bool",
        .int => |it| try std.fmt.allocPrint(a, "{s}{d}", .{ if (it.signed) "i" else "u", it.bits }),
        .float => |ft| try std.fmt.allocPrint(a, "f{d}", .{ft.bits}),
        .str => "str",
        else => "struct {}",
    };
}

fn findEvalVar(ctx: *EvalCtx, name: []const u8) ?*EvalVar {
    var i = ctx.scopes.items.len;
    while (i > 0) {
        i -= 1;
        if (ctx.scopes.items[i].vars.getPtr(name)) |p| return p;
    }
    return null;
}

const LValueInfo = struct {
    ty: Type,
    mutable: bool,
    captured_const: bool = false,
};

pub const Sema = struct {
    allocator: std.mem.Allocator,
    diagnostic: ?Diagnostic = null,
    checked: Checked = .{},
    funcs: std.ArrayList(FuncInfo) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    capture_frames: std.ArrayList(CaptureFrame) = .empty,
    lit_bind_name: ?[]const u8 = null,
    lit_bind_mutable: bool = false,
    lit_bind_defined: bool = false,
    current_ret: Type = .void,
    types: std.StringHashMapUnmanaged(Type) = .empty,
    type_vis: std.StringHashMapUnmanaged(TypeVis) = .empty,
    current_file_id: u32 = 0,
    in_std_source: bool = false,
    struct_infos: std.ArrayList(*StructInfo) = .empty,
    enum_infos: std.ArrayList(*EnumInfo) = .empty,
    union_infos: std.ArrayList(*UnionInfo) = .empty,
    next_anon_type_id: usize = 0,
    iface_infos: std.ArrayList(*InterfaceInfo) = .empty,
    iface_vtables: std.ArrayList(IfaceVtable) = .empty,
    generic_funcs: std.ArrayList(GenericFuncInfo) = .empty,
    func_asts: std.ArrayList(*const ast.Func) = .empty,
    prelude_runtime_funcs: std.ArrayList(*const ast.Func) = .empty,
    pending_specs: std.ArrayList(usize) = .empty,
    specs: std.ArrayList(Specialization) = .empty,
    next_mono_id: usize = 0,
    allow_self_type: bool = false,
    require_main: bool = true,
    build_script: bool = false,
    test_mode: bool = false,
    loose_test_ret: ?LooseTestRet = null,
    testing_result_ty: ?Type = null,
    test_failure_ty: ?Type = null,
    testing_t_ty: ?Type = null,
    resolving_types: std.StringHashMapUnmanaged(void) = .empty,
    loop_depth: usize = 0,
    array_list_cache: std.StringHashMapUnmanaged(Type) = .empty,
    array_list_unmanaged_cache: std.StringHashMapUnmanaged(Type) = .empty,
    next_list_id: usize = 0,
    next_fnlit_id: usize = 0,
    tuple_cache: std.StringHashMapUnmanaged(Type) = .empty,
    next_tuple_id: usize = 0,
    next_iter_id: usize = 0,
    next_task_id: usize = 0,
    iter_types: std.AutoHashMapUnmanaged(*const StructInfo, *const IterInfo) = .empty,
    thread_type: ?Type = null,
    coroutine_type: ?Type = null,
    task_type: ?Type = null,
    mutex_type: ?Type = null,
    string_type: ?Type = null,
    text_type: ?Type = null,
    chars_iter_type: ?Type = null,
    rwlock_type: ?Type = null,
    condvar_type: ?Type = null,
    build_type: ?Type = null,
    build_target_type: ?Type = null,
    build_artifact_type: ?Type = null,
    build_options_type: ?Type = null,
    atomic_cache: std.StringHashMapUnmanaged(Type) = .empty,
    future_cache: std.StringHashMapUnmanaged(Type) = .empty,
    task_cache: std.StringHashMapUnmanaged(Type) = .empty,
    channel_cache: std.StringHashMapUnmanaged(Type) = .empty,
    next_future_id: usize = 0,
    next_channel_id: usize = 0,
    generic_structs: std.StringHashMapUnmanaged(*const ast.StructDecl) = .empty,
    generic_struct_instances: std.StringHashMapUnmanaged(Type) = .empty,
    generic_interfaces: std.StringHashMapUnmanaged(*const ast.InterfaceDecl) = .empty,
    generic_iface_instances: std.StringHashMapUnmanaged(Type) = .empty,
    type_funcs: std.StringHashMapUnmanaged(*const ast.Func) = .empty,
    type_subst_frames: std.ArrayList(TypeSubstFrame) = .empty,
    next_gstruct_id: usize = 0,
    next_infer_id: usize = 0,
    next_giface_id: usize = 0,
    next_biface_id: usize = 0,
    current_iface: ?*const InterfaceInfo = null,
    lvalue_mode: bool = false,
    comptime_funcs: std.StringHashMapUnmanaged(ComptimeFuncInfo) = .empty,
    static_methods: std.StringHashMapUnmanaged(usize) = .empty,
    generic_static_methods: std.StringHashMapUnmanaged(usize) = .empty,
    generic_self_ctxs: std.StringHashMapUnmanaged(GenericSelfCtx) = .empty,
    current_generic_self: ?GenericSelfCtx = null,
    next_static_id: usize = 0,

    fn fail(self: *Sema, loc: ast.Loc, comptime fmt: []const u8, args: anytype) error{ Semantic, OutOfMemory } {
        const msg = try std.fmt.allocPrint(self.allocator, fmt, args);
        self.diagnostic = .{ .line = loc.line, .col = loc.col, .message = msg, .file_id = self.current_file_id };
        return error.Semantic;
    }

    fn isVisible(self: *const Sema, file_id: u32, is_pub: bool) bool {
        return is_pub or file_id == self.current_file_id;
    }

    fn fieldVisible(self: *const Sema, f: StructField) bool {
        return f.is_pub or f.file_id == self.current_file_id;
    }

    fn structDisplayName(si: *const StructInfo) []const u8 {
        if (si.display_name) |d| return d;
        if (std.mem.lastIndexOfScalar(u8, si.name, '$')) |i| return si.name[i + 1 ..];
        return si.name;
    }

    fn typeVisible(self: *const Sema, name: []const u8) bool {
        if (self.type_vis.get(name)) |v| return v.is_pub or v.file_id == self.current_file_id;
        return true;
    }

    fn allocType(self: *Sema, t: Type) error{OutOfMemory}!*const Type {
        const p = try self.allocator.create(Type);
        p.* = t;
        return p;
    }

    fn typeDesc(self: *Sema, t: Type) error{OutOfMemory}![]const u8 {
        return switch (t) {
            .void => "struct {}",
            .bool_t => "bool",
            .str => "[]const u8",
            .int => |it| try std.fmt.allocPrint(self.allocator, "{s}{d}", .{ if (it.signed) "i" else "u", it.bits }),
            .float => |ft| try std.fmt.allocPrint(self.allocator, "f{d}", .{ft.bits}),
            .array => |a| try std.fmt.allocPrint(self.allocator, "[{d}]{s}", .{ a.len, try self.typeDesc(a.elem.*) }),
            .slice => |s| try std.fmt.allocPrint(self.allocator, "[]{s}{s}", .{ if (s.is_const) "const " else "", try self.typeDesc(s.elem.*) }),
            .pointer => |p| try std.fmt.allocPrint(self.allocator, "*{s}{s}", .{ if (p.is_const) "const " else "", try self.typeDesc(p.elem.*) }),
            .enum_t => |e| e.display_name orelse e.name,
            .union_t => |u| u.display_name orelse u.name,
            .struct_t => |s| blk: {
                if (s.generic_desc) |gd| break :blk gd;
                if (std.mem.startsWith(u8, s.name, "__klang.tuple.")) {
                    var out: std.ArrayList(u8) = .empty;
                    try out.appendSlice(self.allocator, "(");
                    for (s.fields, 0..) |f, i| {
                        if (i > 0) try out.appendSlice(self.allocator, ", ");
                        try out.appendSlice(self.allocator, try self.typeDesc(f.ty.*));
                    }
                    try out.appendSlice(self.allocator, ")");
                    break :blk try out.toOwnedSlice(self.allocator);
                }
                if (std.mem.startsWith(u8, s.name, "__klang.iter.")) {
                    break :blk "std.iter.iterator";
                }
                if (std.mem.eql(u8, s.name, "__klang.thread")) {
                    break :blk "std.thread.Thread";
                }
                if (std.mem.eql(u8, s.name, "__klang.coroutine")) {
                    break :blk "std.coroutine.Coroutine";
                }
                if (std.mem.startsWith(u8, s.name, "__klang.task")) {
                    break :blk "std.task.Task";
                }
                if (std.mem.eql(u8, s.name, "__klang.mutex")) {
                    break :blk "std.sync.Mutex";
                }
                if (std.mem.eql(u8, s.name, "__klang.string.String")) {
                    break :blk "std.string.String";
                }
                if (std.mem.eql(u8, s.name, "__klang.string.Text")) {
                    break :blk "std.string.Text";
                }
                if (std.mem.eql(u8, s.name, "__klang.string.CharsIterator")) {
                    break :blk "std.string.CharsIterator";
                }
                if (std.mem.eql(u8, s.name, "__klang.rwlock")) {
                    break :blk "std.sync.RwLock";
                }
                if (std.mem.eql(u8, s.name, "__klang.condvar")) {
                    break :blk "std.sync.Condvar";
                }
                if (std.mem.eql(u8, s.name, "__klang.build")) {
                    break :blk "std.Build";
                }
                if (std.mem.eql(u8, s.name, "__klang.build.target")) {
                    break :blk "std.Build.Target";
                }
                if (std.mem.eql(u8, s.name, "__klang.build.artifact")) {
                    break :blk "std.Build.Artifact";
                }
                if (std.mem.startsWith(u8, s.name, "__klang.atomic.")) {
                    const ed = try self.typeDesc(s.fields[0].ty.*);
                    break :blk try std.fmt.allocPrint(self.allocator, "std.sync.Atomic({s})", .{ed});
                }
                if (std.mem.startsWith(u8, s.name, "__klang.future.")) {
                    const ed = try self.typeDesc(s.fields[1].ty.*);
                    break :blk try std.fmt.allocPrint(self.allocator, "std.async.Future({s})", .{ed});
                }
                if (std.mem.startsWith(u8, s.name, "__klang.channel.")) {
                    const ed = try self.typeDesc(s.fields[1].ty.*);
                    break :blk try std.fmt.allocPrint(self.allocator, "std.sync.Channel({s})", .{ed});
                }
                break :blk s.name;
            },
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
            .interface_t => |i| i.display_name orelse i.name,
            .func_t => |ft| blk: {
                var out: std.ArrayList(u8) = .empty;
                try out.appendSlice(self.allocator, "fn(");
                for (ft.params, 0..) |pt, i| {
                    if (i > 0) try out.appendSlice(self.allocator, ", ");
                    try out.appendSlice(self.allocator, try self.typeDesc(pt));
                }
                try out.appendSlice(self.allocator, ") ");
                try out.appendSlice(self.allocator, try self.typeDesc(ft.ret));
                break :blk try out.toOwnedSlice(self.allocator);
            },
            .allocator => "std.mem.Allocator",
            .self_t => "Self",
            .assoc_t => |a| try std.fmt.allocPrint(self.allocator, "Self.{s}", .{a.name}),
        };
    }

    fn failWithType(self: *Sema, loc: ast.Loc, comptime prefix: []const u8, t: Type, comptime suffix: []const u8) error{ Semantic, OutOfMemory } {
        const d = try self.typeDesc(t);
        return self.fail(loc, prefix ++ "{s}" ++ suffix, .{d});
    }

    fn isBuiltinTypeName(name: []const u8) bool {
        const fixed = [_][]const u8{ "bool", "usize", "isize", "f16", "f32", "f64", "f128" };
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
        return self.types.contains(name) or self.generic_structs.contains(name) or self.generic_interfaces.contains(name) or self.type_funcs.contains(name) or isBuiltinTypeName(name);
    }

    fn makeErrorSet(self: *Sema, name: ?[]const u8, tags_in: []const []const u8, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        var tags: std.ArrayList([]const u8) = .empty;
        for (tags_in) |t| {
            if (containsString(tags.items, t)) {
                return self.fail(loc, "duplicate error tag '{s}'", .{t});
            }
            if (!self.checked.error_tag_ids.contains(t)) {
                const id: i32 = @bitCast(fnv1a32(t));
                if (self.checked.error_tag_id_names.get(id)) |existing| {
                    if (!std.mem.eql(u8, existing, t)) {
                        return self.fail(loc, "error tag id collision between '{s}' and '{s}'", .{ existing, t });
                    }
                }
                try self.checked.error_tag_ids.put(self.allocator, t, id);
                try self.checked.error_tag_id_names.put(self.allocator, id, t);
            }
            try tags.append(self.allocator, t);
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

    fn enumDisplayName(e: *const EnumInfo) []const u8 {
        if (e.display_name) |d| return d;
        if (std.mem.lastIndexOfScalar(u8, e.name, '$')) |i| return e.name[i + 1 ..];
        return e.name;
    }

    fn unionDisplayName(u: *const UnionInfo) []const u8 {
        if (u.display_name) |d| return d;
        if (std.mem.lastIndexOfScalar(u8, u.name, '$')) |i| return u.name[i + 1 ..];
        return u.name;
    }

    fn unionFieldIndex(u: *const UnionInfo, name: []const u8) ?usize {
        for (u.fields, 0..) |f, i| {
            if (std.mem.eql(u8, f.name, name)) return i;
        }
        return null;
    }

    fn enumFieldIndex(e: *const EnumInfo, name: []const u8) ?usize {
        for (e.fields, 0..) |f, i| {
            if (std.mem.eql(u8, f.name, name)) return i;
        }
        return null;
    }

    fn parseBackingType(self: *Sema, name: ?[]const u8, loc: ast.Loc, comptime msg: []const u8) error{ Semantic, OutOfMemory }!IntType {
        if (name) |bn| {
            return parseBuiltinIntTypeName(bn) orelse return self.fail(loc, msg, .{});
        }
        return .{ .signed = false, .bits = 32 };
    }

    fn fillEnumInfo(
        self: *Sema,
        info: *EnumInfo,
        name: []const u8,
        backing_name: ?[]const u8,
        fields: []const ast.EnumFieldDecl,
        loc: ast.Loc,
        file_id: u32,
        is_pub: bool,
    ) error{ Semantic, OutOfMemory }!void {
        const backing = try self.parseBackingType(backing_name, loc, "enum backing type must be an integer type");
        if (fields.len == 0) return self.fail(loc, "enum must have at least one field", .{});
        const entries = try self.allocator.alloc(EnumEntry, fields.len);
        var prev: i128 = -1;
        for (fields, 0..) |f, i| {
            for (entries[0..i]) |e| {
                if (std.mem.eql(u8, e.name, f.name)) {
                    return self.fail(f.loc, "duplicate enum field '{s}'", .{f.name});
                }
            }
            var v: i128 = 0;
            if (f.value) |raw| {
                const parsed = lexer.parseIntLiteral(raw) catch return self.fail(f.loc, "invalid enum value", .{});
                if (parsed > std.math.maxInt(i128)) {
                    return self.fail(f.loc, "enum value {d} is out of range for type '{s}'", .{ parsed, backing_name orelse "u32" });
                }
                v = @intCast(parsed);
            } else {
                if (prev == std.math.maxInt(i128)) {
                    return self.fail(f.loc, "enum value {d} is out of range for type '{s}'", .{ prev + 1, backing_name orelse "u32" });
                }
                v = prev + 1;
            }
            if (!comptimeIntFits(v, backing)) {
                return self.fail(f.loc, "enum value {d} is out of range for type '{s}'", .{ v, backing_name orelse "u32" });
            }
            for (entries[0..i]) |e| {
                if (e.value == v) {
                    return self.fail(f.loc, "duplicate enum value {d} for field '{s}'", .{ v, f.name });
                }
            }
            entries[i] = .{ .name = f.name, .value = v };
            prev = v;
        }
        info.* = .{
            .name = name,
            .backing = backing,
            .fields = entries,
            .loc = loc,
            .file_id = file_id,
            .is_pub = is_pub,
        };
    }

    fn createAnonEnum(self: *Sema, backing_name: ?[]const u8, fields: []const ast.EnumFieldDecl, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        const id = self.next_anon_type_id;
        self.next_anon_type_id += 1;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.enum.{d}", .{id});
        const info = try self.allocator.create(EnumInfo);
        info.* = .{ .name = name };
        try self.fillEnumInfo(info, name, backing_name, fields, loc, self.current_file_id, true);
        try self.enum_infos.append(self.allocator, info);
        return .{ .enum_t = info };
    }

    fn fillUnionInfoFromDecl(self: *Sema, info: *UnionInfo, ud: *const ast.UnionDecl) error{ Semantic, OutOfMemory }!void {
        if (ud.is_tagged) {
            const backing = try self.parseBackingType(ud.backing, ud.loc, "union(enum) backing type must be an integer type");
            if (ud.fields.len == 0) return self.fail(ud.loc, "union(enum) must have at least one variant", .{});
            const fields = try self.allocator.alloc(UnionFieldInfo, ud.fields.len);
            for (ud.fields, 0..) |fd, i| {
                for (fields[0..i]) |f| {
                    if (std.mem.eql(u8, f.name, fd.name)) {
                        return self.fail(fd.loc, "duplicate union variant '{s}'", .{fd.name});
                    }
                }
                if (fd.tag_value != null) {
                    return self.fail(fd.loc, "tagged union variant cannot have an explicit tag value", .{});
                }
                var ty: ?*const Type = null;
                if (fd.ty) |te| {
                    const rt = try self.resolveType(te);
                    if (rt == .void) return self.fail(fd.loc, "union payload cannot be struct {{}}", .{});
                    ty = try self.allocType(rt);
                }
                fields[i] = .{ .name = fd.name, .ty = ty, .is_pub = fd.is_pub, .file_id = ud.file_id };
            }
            info.* = .{
                .name = ud.name,
                .is_tagged = true,
                .backing = backing,
                .fields = fields,
                .loc = ud.loc,
                .file_id = ud.file_id,
                .is_pub = ud.is_pub,
            };
        } else {
            if (ud.fields.len == 0) return self.fail(ud.loc, "union must have at least one field", .{});
            const fields = try self.allocator.alloc(UnionFieldInfo, ud.fields.len);
            for (ud.fields, 0..) |fd, i| {
                for (fields[0..i]) |f| {
                    if (std.mem.eql(u8, f.name, fd.name)) {
                        return self.fail(fd.loc, "duplicate union field '{s}'", .{fd.name});
                    }
                }
                const te = fd.ty orelse return self.fail(fd.loc, "union field '{s}' requires a type", .{fd.name});
                const rt = try self.resolveType(te);
                if (rt == .void) return self.fail(fd.loc, "union field '{s}' cannot be struct {{}}", .{fd.name});
                fields[i] = .{ .name = fd.name, .ty = try self.allocType(rt), .is_pub = fd.is_pub, .file_id = ud.file_id };
            }
            info.* = .{
                .name = ud.name,
                .is_tagged = false,
                .fields = fields,
                .loc = ud.loc,
                .file_id = ud.file_id,
                .is_pub = ud.is_pub,
            };
        }
    }

    fn createInlineUnion(self: *Sema, is_tagged: bool, backing_name: ?[]const u8, fields: []const ast.UnionFieldDecl, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        const id = self.next_anon_type_id;
        self.next_anon_type_id += 1;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.union.{d}", .{id});
        const ud = ast.UnionDecl{
            .name = name,
            .is_tagged = is_tagged,
            .backing = backing_name,
            .fields = fields,
            .loc = loc,
            .is_pub = true,
            .file_id = self.current_file_id,
        };
        const info = try self.allocator.create(UnionInfo);
        info.* = .{ .name = name };
        try self.fillUnionInfoFromDecl(info, &ud);
        try self.union_infos.append(self.allocator, info);
        return .{ .union_t = info };
    }

    fn resolveType(self: *Sema, te: ast.TypeExpr) error{ Semantic, OutOfMemory }!Type {
        return self.resolveTypeCtx(te, false);
    }

    fn resolveUnionEnumType(self: *Sema, te: ast.TypeExpr, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        const variants = te.union_enum.variants;
        for (variants) |v| {
            if (v.tag_value != null) return self.fail(v.loc, "tagged union variant cannot have an explicit tag value", .{});
        }
        if (variants.len == 2 and
            std.mem.eql(u8, variants[0].name, "ok") and variants[0].ty != null and
            std.mem.eql(u8, variants[1].name, "err") and variants[1].ty != null)
        {
            const ok = try self.resolveType(variants[0].ty.?.*);
            const err = try self.resolveType(variants[1].ty.?.*);
            if (err == .void) return self.fail(loc, "Result error type cannot be 'struct {{}}'", .{});
            if (err == .struct_t) {
                var has_tag = false;
                for (err.struct_t.fields) |f| {
                    if (std.mem.eql(u8, f.name, "tag") and f.ty.* == .error_set) {
                        has_tag = true;
                        break;
                    }
                }
                if (!has_tag) return self.fail(loc, "error payload struct requires field 'tag' of error set type", .{});
            }
            const info = try self.allocator.create(ResultInfo);
            info.* = .{ .ok = try self.allocType(ok), .err = try self.allocType(err) };
            return .{ .result_t = info };
        }
        if (variants.len == 2 and
            std.mem.eql(u8, variants[0].name, "some") and variants[0].ty != null and
            std.mem.eql(u8, variants[1].name, "none") and variants[1].ty == null)
        {
            const payload = try self.resolveType(variants[0].ty.?.*);
            if (payload == .void) return self.fail(loc, "Optional payload type cannot be 'struct {{}}'", .{});
            const info = try self.allocator.create(OptionalInfo);
            info.* = .{ .payload = try self.allocType(payload) };
            return .{ .optional_t = info };
        }
        if (variants.len == 0) return self.fail(loc, "union(enum) must have at least one variant", .{});
        const id = self.next_anon_type_id;
        self.next_anon_type_id += 1;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.union.{d}", .{id});
        const info = try self.allocator.create(UnionInfo);
        info.* = .{ .name = name };
        const backing = try self.parseBackingType(te.union_enum.backing, loc, "union(enum) backing type must be an integer type");
        const fields = try self.allocator.alloc(UnionFieldInfo, variants.len);
        for (variants, 0..) |v, i| {
            for (fields[0..i]) |f| {
                if (std.mem.eql(u8, f.name, v.name)) {
                    return self.fail(v.loc, "duplicate union variant '{s}'", .{v.name});
                }
            }
            var ty: ?*const Type = null;
            if (v.ty) |vt| {
                const rt = try self.resolveType(vt.*);
                if (rt == .void) return self.fail(v.loc, "union payload cannot be struct {{}}", .{});
                ty = try self.allocType(rt);
            }
            fields[i] = .{ .name = v.name, .ty = ty, .is_pub = true, .file_id = self.current_file_id };
        }
        info.* = .{
            .name = name,
            .is_tagged = true,
            .backing = backing,
            .fields = fields,
            .loc = loc,
            .file_id = self.current_file_id,
            .is_pub = true,
        };
        try self.union_infos.append(self.allocator, info);
        return .{ .union_t = info };
    }

    fn registerTypeFunc(self: *Sema, func: *const ast.Func) error{ Semantic, OutOfMemory }!void {
        if (func.is_extern or func.is_method or func.static_owner != null) {
            return self.fail(func.loc, "function returning 'type' must be a top-level function", .{});
        }
        for (func.params) |p| {
            if (!p.is_comptime or p.ty != .type_kw) {
                return self.fail(p.loc, "type function parameters must be comptime type parameters", .{});
            }
        }
        if (self.type_funcs.contains(func.name) or self.generic_structs.contains(func.name) or self.generic_interfaces.contains(func.name) or self.typeNameTaken(func.name)) {
            return self.fail(func.loc, "duplicate type function '{s}'", .{func.name});
        }
        try self.type_funcs.put(self.allocator, func.name, func);
    }

    fn instantiateTypeFunc(self: *Sema, func: *const ast.Func, gargs: []const *ast.TypeExpr, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        if (gargs.len != func.params.len) {
            return self.fail(loc, "'{s}' expects {d} type argument(s), found {d}", .{ func.name, func.params.len, gargs.len });
        }
        const frame = TypeSubstFrame{};
        try self.type_subst_frames.append(self.allocator, frame);
        defer self.popTypeSubst();
        const args = try self.allocator.alloc(ComptimeArg, func.params.len);
        for (func.params, 0..) |p, i| {
            if (gargs[i].* == .comptime_expr) {
                return self.fail(typeExprLoc(gargs[i].*), "expected type argument, found comptime value", .{});
            }
            const ty = try self.resolveType(gargs[i].*);
            args[i] = .{ .type_arg = ty };
            try self.type_subst_frames.items[self.type_subst_frames.items.len - 1].map.put(self.allocator, p.name, ty);
        }
        try self.checkGenericConstraints(func.params, args);
        if (func.body.stmts.len != 1) {
            return self.fail(func.loc, "type function '{s}' must contain a single type return statement", .{func.name});
        }
        const stmt = func.body.stmts[0];
        if (stmt.kind != .return_stmt) {
            return self.fail(func.loc, "type function '{s}' must return a type", .{func.name});
        }
        const ret_expr = stmt.kind.return_stmt orelse {
            return self.fail(func.loc, "type function '{s}' must return a type", .{func.name});
        };
        if (ret_expr.kind != .type_expr) {
            return self.fail(ret_expr.loc, "type function '{s}' must return union(enum) type", .{func.name});
        }
        return try self.resolveType(ret_expr.kind.type_expr.*);
    }

    fn resolveTypeCtx(self: *Sema, te: ast.TypeExpr, behind: bool) error{ Semantic, OutOfMemory }!Type {
        switch (te) {
            .empty_struct => return .void,
            .union_enum => return try self.resolveUnionEnumType(te, te.union_enum.loc),
            .inline_enum => |e| return try self.createAnonEnum(e.backing, e.fields, e.loc),
            .inline_union => |u| return try self.createInlineUnion(u.is_tagged, u.backing, u.fields, u.loc),
            .named => |n| {
                const name = n.name;
                var si = self.type_subst_frames.items.len;
                while (si > 0) {
                    si -= 1;
                    if (self.type_subst_frames.items[si].map.get(name)) |t| return t;
                }
                if (std.mem.eql(u8, name, "Self")) {
                    if (self.allow_self_type) return .self_t;
                    if (self.current_generic_self) |ctx| return ctx.self_ty;
                    return self.fail(n.loc, "unknown type '{s}'", .{name});
                }
                if (std.mem.startsWith(u8, name, "Self.")) {
                    const assoc_name = name[5..];
                    if (self.allow_self_type) {
                        const iface = self.current_iface orelse return self.fail(n.loc, "unknown type '{s}'", .{name});
                        for (iface.assoc_types) |at| {
                            if (std.mem.eql(u8, at, assoc_name)) {
                                return .{ .assoc_t = .{ .iface = iface, .name = at } };
                            }
                        }
                        return self.fail(n.loc, "interface '{s}' has no associated type '{s}'", .{ iface.name, assoc_name });
                    }
                    if (self.current_generic_self) |ctx| {
                        for (ctx.assoc) |b| {
                            if (std.mem.eql(u8, b.name, assoc_name)) return b.ty;
                        }
                        return self.fail(n.loc, "associated type 'Self.{s}' is not determined by the interface methods", .{assoc_name});
                    }
                    return self.fail(n.loc, "unknown type '{s}'", .{name});
                }
                if (std.mem.eql(u8, name, "bool")) return .bool_t;
                if (std.mem.eql(u8, name, "str")) return .str;
                if (std.mem.eql(u8, name, "usize")) return .{ .int = .{ .signed = false, .bits = 64 } };
                if (std.mem.eql(u8, name, "isize")) return .{ .int = .{ .signed = true, .bits = 64 } };
                if (std.mem.eql(u8, name, "std.mem.Allocator")) return .allocator;
                if (std.mem.eql(u8, name, "std.string.String")) return self.getStringType();
                if (std.mem.eql(u8, name, "std.string.Text")) return self.getTextType();
                if (std.mem.eql(u8, name, "std.string.CharsIterator")) return self.getCharsIterType();
                if (std.mem.eql(u8, name, "std.string.Utf8Error")) return self.types.get("std.string.Utf8Error").?;
                if (std.mem.eql(u8, name, "std.testing.T")) return self.getTestingTType();
                if (std.mem.eql(u8, name, "std.testing.TestFailure")) return self.getTestFailureType();
                if (std.mem.eql(u8, name, "std.testing.TestError")) return self.types.get("std.testing.TestError").?;
                if (std.mem.eql(u8, name, "Thread") or std.mem.eql(u8, name, "std.thread.Thread")) return self.getThreadType();
                if (std.mem.eql(u8, name, "Task") or std.mem.eql(u8, name, "std.task.Task")) return self.getTaskType();
                if (std.mem.eql(u8, name, "Coroutine") or std.mem.eql(u8, name, "std.coroutine.Coroutine")) return self.getCoroutineType();
                if (std.mem.eql(u8, name, "std.Build")) return self.getBuildType();
                if (std.mem.eql(u8, name, "std.Build.Target")) return self.getBuildTargetType();
                if (std.mem.eql(u8, name, "std.Build.Artifact")) return self.getBuildArtifactType();
                if (std.mem.eql(u8, name, "std.sync.Mutex")) return self.getMutexType();
                if (std.mem.eql(u8, name, "std.sync.RwLock")) return self.getRwLockType();
                if (std.mem.eql(u8, name, "std.sync.Condvar")) return self.getCondvarType();
                if (parseBuiltinFloatTypeName(name)) |ft| {
                    return .{ .float = ft };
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
                    if (!self.typeVisible(name)) {
                        return self.fail(n.loc, "type '{s}' is private to its file", .{name});
                    }
                    if (t == .struct_t and !behind and self.resolving_types.contains(name)) {
                        return self.fail(n.loc, "recursive struct '{s}' must contain a pointer", .{name});
                    }
                    if (t == .union_t and !behind and self.resolving_types.contains(name)) {
                        return self.fail(n.loc, "recursive union '{s}' must be indirected through pointer or slice", .{name});
                    }
                    return t;
                }
                if (self.generic_structs.contains(name) or self.generic_interfaces.contains(name) or self.type_funcs.contains(name)) {
                    return self.fail(n.loc, "generic type '{s}' requires type arguments", .{name});
                }
                return self.fail(n.loc, "unknown type '{s}'", .{name});
            },
            .type_kw => return self.fail(te.type_kw.loc, "'type' is only allowed as a comptime parameter type", .{}),
            .slice => |s| {
                const elem = try self.resolveTypeCtx(s.elem.*, true);
                if (elem == .void) return self.fail(s.loc, "slice element type cannot be 'struct {{}}'", .{});
                if (s.is_const and isU8(elem)) return .str;
                return .{ .slice = .{ .elem = try self.allocType(elem), .is_const = s.is_const } };
            },
            .array => |a| {
                const lv = try self.evalComptimeExprWithSubst(a.len_expr);
                const len_i: i128 = switch (lv) {
                    .int => |x| x,
                    else => return self.fail(a.loc, "array length must be an integer comptime expression", .{}),
                };
                if (len_i < 0) return self.fail(a.loc, "array length must be non-negative", .{});
                if (len_i > std.math.maxInt(u32)) return self.fail(a.loc, "array length too large", .{});
                const len: u64 = @intCast(len_i);
                const elem = try self.resolveTypeCtx(a.elem.*, behind);
                if (elem == .void) return self.fail(a.loc, "array element type cannot be 'struct {{}}'", .{});
                return .{ .array = .{ .len = len, .elem = try self.allocType(elem) } };
            },
            .pointer => |p| {
                const elem = try self.resolveTypeCtx(p.elem.*, true);
                if (elem == .void) return self.fail(p.loc, "pointer element type cannot be 'struct {{}}'", .{});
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
            .fn_type => |ft| {
                var params = try self.allocator.alloc(Type, ft.params.len);
                for (ft.params, 0..) |param, i| {
                    const pty = try self.resolveType(param.*);
                    if (pty == .void) {
                        return self.fail(ft.loc, "function type parameter cannot be 'struct {{}}'", .{});
                    }
                    params[i] = pty;
                }
                const ret = try self.resolveType(ft.ret.*);
                const info = try self.allocator.create(FuncType);
                info.* = .{ .params = params, .ret = ret };
                return .{ .func_t = info };
            },
            .tuple => |tp| {
                var elems = try self.allocator.alloc(Type, tp.elems.len);
                for (tp.elems, 0..) |elem, i| {
                    const ety = try self.resolveType(elem.*);
                    if (ety == .void) {
                        return self.fail(tp.loc, "tuple element type cannot be 'struct {{}}'", .{});
                    }
                    elems[i] = ety;
                }
                return self.makeTupleType(elems);
            },
            .generic => |g| {
                if (self.type_funcs.get(g.name)) |tf| {
                    if (tf.file_id != 0 and !self.isVisible(tf.file_id, tf.is_pub)) {
                        return self.fail(g.loc, "type function '{s}' is private to its file", .{g.name});
                    }
                    return try self.instantiateTypeFunc(tf, g.args, g.loc);
                }
                if (std.mem.eql(u8, g.name, "std.ArrayList") or std.mem.eql(u8, g.name, "ArrayList")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'ArrayList' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const elem = try self.resolveType(g.args[0].*);
                    if (elem == .void) return self.fail(g.loc, "ArrayList payload cannot be struct {{}}", .{});
                    return self.makeArrayListType(elem);
                }
                if (std.mem.eql(u8, g.name, "std.ArrayListUnmanaged") or std.mem.eql(u8, g.name, "ArrayListUnmanaged")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'ArrayListUnmanaged' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const elem = try self.resolveType(g.args[0].*);
                    if (elem == .void) return self.fail(g.loc, "ArrayList payload cannot be struct {{}}", .{});
                    return self.makeArrayListUnmanagedType(elem);
                }
                if (std.mem.eql(u8, g.name, "std.sync.Atomic")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'std.sync.Atomic' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const elem = try self.resolveType(g.args[0].*);
                    return self.makeAtomicType(elem, g.loc);
                }
                if (std.mem.eql(u8, g.name, "std.async.Future") or std.mem.eql(u8, g.name, "Future")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'Future' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const elem = try self.resolveType(g.args[0].*);
                    return self.makeFutureType(elem, g.loc);
                }
                if (std.mem.eql(u8, g.name, "std.task.Task") or std.mem.eql(u8, g.name, "Task")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'Task' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const elem = try self.resolveType(g.args[0].*);
                    return self.makeTaskType(elem, g.loc);
                }
                if (std.mem.eql(u8, g.name, "std.sync.Channel")) {
                    if (g.args.len != 1) {
                        return self.fail(g.loc, "'std.sync.Channel' expects 1 type argument, found {d}", .{g.args.len});
                    }
                    const elem = try self.resolveType(g.args[0].*);
                    return self.makeChannelType(elem, g.loc);
                }
                if (self.generic_structs.get(g.name)) |decl| {
                    if (!self.typeVisible(g.name)) {
                        return self.fail(g.loc, "type '{s}' is private to its file", .{g.name});
                    }
                    if (g.args.len != decl.type_params.len) {
                        return self.fail(g.loc, "generic type '{s}' expects {d} type argument(s), found {d}", .{ g.name, decl.type_params.len, g.args.len });
                    }
                    const args = try self.resolveGenericTypeArgs(decl.type_params, g.args, g.loc);
                    return self.instantiateGenericStruct(g.name, args, g.loc);
                }
                if (self.generic_interfaces.get(g.name)) |decl| {
                    if (!self.typeVisible(g.name)) {
                        return self.fail(g.loc, "type '{s}' is private to its file", .{g.name});
                    }
                    if (g.args.len != decl.type_params.len) {
                        return self.fail(g.loc, "generic interface '{s}' expects {d} type argument(s), found {d}", .{ g.name, decl.type_params.len, g.args.len });
                    }
                    const args = try self.resolveGenericTypeArgs(decl.type_params, g.args, g.loc);
                    return self.instantiateGenericInterface(g.name, args, g.loc);
                }
                return self.fail(g.loc, "unknown generic type '{s}'", .{g.name});
            },
            .comptime_expr => |e| return self.fail(e.loc, "comptime value cannot be used as a type", .{}),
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

    fn visitUnionCycle(self: *Sema, info: *const UnionInfo, state: *std.StringHashMapUnmanaged(u8)) error{ Semantic, OutOfMemory }!void {
        if (state.get(info.name)) |s| {
            if (s == 1) return self.fail(info.loc, "recursive union '{s}' must be indirected through pointer or slice", .{info.name});
            if (s == 2) return;
        }
        try state.put(self.allocator, info.name, 1);
        for (info.fields) |f| {
            if (f.ty) |ft| try self.visitTypeEdges(ft.*, state);
        }
        try state.put(self.allocator, info.name, 2);
    }

    fn visitTypeEdges(self: *Sema, t: Type, state: *std.StringHashMapUnmanaged(u8)) error{ Semantic, OutOfMemory }!void {
        switch (t) {
            .struct_t => |si| try self.visitStructCycle(si, state),
            .union_t => |ui| try self.visitUnionCycle(ui, state),
            .array => |a| try self.visitTypeEdges(a.elem.*, state),
            .result_t => |r| {
                try self.visitTypeEdges(r.ok.*, state);
                try self.visitTypeEdges(r.err.*, state);
            },
            .func_t => |ft| {
                for (ft.params) |pt| try self.visitTypeEdges(pt, state);
                try self.visitTypeEdges(ft.ret, state);
            },
            .optional_t => |o| try self.visitTypeEdges(o.payload.*, state),
            else => {},
        }
    }

    fn popTypeSubst(self: *Sema) void {
        var f = self.type_subst_frames.pop().?;
        f.map.deinit(self.allocator);
        f.values.deinit(self.allocator);
    }

    fn pushTypeSubstForParams(self: *Sema, params: []const ast.Param, args: []const ComptimeArg) error{OutOfMemory}!void {
        var frame = TypeSubstFrame{};
        for (params, 0..) |p, i| {
            if (i >= args.len) break;
            switch (args[i]) {
                .type_arg => |t| try frame.map.put(self.allocator, p.name, t),
                .value_arg => |c| try frame.values.put(self.allocator, p.name, c),
            }
        }
        try self.type_subst_frames.append(self.allocator, frame);
    }

    fn genericInstanceKey(self: *Sema, name: []const u8, args: []const ComptimeArg) error{OutOfMemory}![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.print(self.allocator, "{s}(", .{name});
        for (args, 0..) |a, i| {
            if (i > 0) try out.appendSlice(self.allocator, ", ");
            switch (a) {
                .type_arg => |t| {
                    if (t == .struct_t and std.mem.startsWith(u8, t.struct_t.name, "__klang.")) {
                        try out.appendSlice(self.allocator, t.struct_t.name);
                    } else {
                        try out.appendSlice(self.allocator, try self.typeDesc(t));
                    }
                },
                .value_arg => |c| try out.appendSlice(self.allocator, c.text),
            }
        }
        try out.append(self.allocator, ')');
        return out.toOwnedSlice(self.allocator);
    }

    fn comptimeConstVal(self: *Sema, cc: ast.ComptimeConst, loc: ast.Loc) error{ Semantic, OutOfMemory }!ConstVal {
        if (std.mem.eql(u8, cc.ty, "bool")) {
            return .{ .bool_t = std.mem.eql(u8, cc.text, "true") };
        }
        if (std.mem.eql(u8, cc.ty, "str")) {
            return .{ .str = cc.text };
        }
        if (cc.ty.len > 0 and cc.ty[0] == 'f') {
            const f = std.fmt.parseFloat(f64, cc.text) catch return self.fail(loc, "invalid comptime float value", .{});
            return .{ .float = f };
        }
        if (self.lookupTypeByName(cc.ty)) |ty| {
            if (ty == .enum_t) {
                const e = ty.enum_t;
                const idx = enumFieldIndex(e, cc.text) orelse return self.fail(loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(e), cc.text });
                return .{ .enum_val = .{ .info = e, .tag = e.fields[idx].name, .value = e.fields[idx].value } };
            }
        }
        const v = parseComptimeIntText(cc.text) catch return self.fail(loc, "invalid comptime integer value", .{});
        return .{ .int = v };
    }

    fn populateEvalCtxFromSubst(self: *Sema, ctx: *EvalCtx) error{ Semantic, OutOfMemory }!void {
        for (self.type_subst_frames.items) |*frame| {
            var it = frame.values.iterator();
            while (it.next()) |e| {
                const val = try self.comptimeConstVal(e.value_ptr.*, .{ .line = 1, .col = 1 });
                try self.defineEvalVar(ctx, e.key_ptr.*, val, true);
            }
        }
    }

    fn evalComptimeExprWithSubst(self: *Sema, expr: *const ast.Expr) error{ Semantic, OutOfMemory }!ConstVal {
        var ctx = EvalCtx{};
        defer self.deinitEvalCtx(&ctx);
        try self.populateEvalCtxFromSubst(&ctx);
        return try self.evalComptimeExpr(&ctx, expr);
    }

    fn evalGenericValueArg(self: *Sema, arg: *const ast.TypeExpr, expected: Type, loc: ast.Loc) error{ Semantic, OutOfMemory }!ConstVal {
        switch (arg.*) {
            .comptime_expr => |e| return try self.evalComptimeExprWithSubst(e),
            .named => |n| {
                var i = self.type_subst_frames.items.len;
                while (i > 0) {
                    i -= 1;
                    if (self.type_subst_frames.items[i].values.get(n.name)) |cc| {
                        return try self.comptimeConstVal(cc, n.loc);
                    }
                }
                return self.fail(n.loc, "identifier '{s}' is not a compile-time constant", .{n.name});
            },
            else => {
                _ = expected;
                return self.fail(loc, "expected comptime value argument", .{});
            },
        }
    }

    fn typeExprLoc(te: ast.TypeExpr) ast.Loc {
        return switch (te) {
            .named => |n| n.loc,
            .type_kw => |k| k.loc,
            .union_enum => |u| u.loc,
            .inline_enum => |e| e.loc,
            .inline_union => |u| u.loc,
            .slice => |s| s.loc,
            .array => |a| a.loc,
            .pointer => |p| p.loc,
            .error_set => |e| e.loc,
            .empty_struct => |e| e.loc,
            .error_union => |u| u.loc,
            .generic => |g| g.loc,
            .fn_type => |f| f.loc,
            .tuple => |t| t.loc,
            .comptime_expr => |e| e.loc,
        };
    }

    fn resolveGenericTypeArgs(self: *Sema, params: []const ast.Param, gargs: []const *ast.TypeExpr, loc: ast.Loc) error{ Semantic, OutOfMemory }![]ComptimeArg {
        const frame = TypeSubstFrame{};
        try self.type_subst_frames.append(self.allocator, frame);
        defer self.popTypeSubst();
        const out = try self.allocator.alloc(ComptimeArg, params.len);
        for (params, 0..) |p, i| {
            if (i >= gargs.len) {
                return self.fail(loc, "missing generic argument for parameter '{s}'", .{p.name});
            }
            const arg = gargs[i];
            if (p.ty == .type_kw) {
                if (arg.* == .comptime_expr) {
                    return self.fail(typeExprLoc(arg.*), "expected type argument, found comptime value", .{});
                }
                const ty = try self.resolveType(arg.*);
                out[i] = .{ .type_arg = ty };
                try self.type_subst_frames.items[self.type_subst_frames.items.len - 1].map.put(self.allocator, p.name, ty);
            } else {
                const vt = try self.resolveType(p.ty);
                if (vt == .void) return self.fail(p.loc, "comptime value parameter '{s}' cannot have type 'struct {{}}'", .{p.name});
                const val = try self.evalGenericValueArg(arg, vt, typeExprLoc(arg.*));
                const cc = try self.coerceComptimeConst(val, vt, typeExprLoc(arg.*));
                out[i] = .{ .value_arg = cc };
                try self.type_subst_frames.items[self.type_subst_frames.items.len - 1].values.put(self.allocator, p.name, cc);
            }
        }
        return out;
    }

    fn checkGenericConstraints(self: *Sema, params: []const ast.Param, args: []const ComptimeArg) error{ Semantic, OutOfMemory }!void {
        var frame = TypeSubstFrame{};
        for (params, 0..) |p, i| {
            if (i >= args.len) break;
            switch (args[i]) {
                .type_arg => |t| try frame.map.put(self.allocator, p.name, t),
                .value_arg => |c| try frame.values.put(self.allocator, p.name, c),
            }
        }
        try self.type_subst_frames.append(self.allocator, frame);
        defer self.popTypeSubst();
        for (params, 0..) |p, i| {
            if (p.constraint) |cname| {
                const concrete = switch (args[i]) {
                    .type_arg => |t| t,
                    else => return self.fail(p.loc, "constraint on '{s}' requires a type argument", .{p.name}),
                };
                if (p.constraint_args.len > 0) {
                    const gdecl = self.generic_interfaces.get(cname) orelse return self.fail(p.loc, "unknown generic interface '{s}' in constraint", .{cname});
                    if (p.constraint_args.len != gdecl.type_params.len) {
                        return self.fail(p.loc, "generic interface '{s}' expects {d} type argument(s), found {d}", .{ cname, gdecl.type_params.len, p.constraint_args.len });
                    }
                    const targs = try self.resolveGenericTypeArgs(gdecl.type_params, p.constraint_args, p.loc);
                    const ity = try self.instantiateGenericInterface(cname, targs, p.loc);
                    const ad = try self.typeDesc(concrete);
                    try self.checkTypeSatisfiesInterface(concrete, ity.interface_t, p.loc, ad);
                } else {
                    const ct = self.types.get(cname) orelse return self.fail(p.loc, "unknown interface '{s}' in constraint", .{cname});
                    if (ct != .interface_t) return self.fail(p.loc, "constraint '{s}' is not an interface", .{cname});
                    const ad = try self.typeDesc(concrete);
                    try self.checkTypeSatisfiesInterface(concrete, ct.interface_t, p.loc, ad);
                }
            }
        }
    }

    fn resolveInterfaceMethods(self: *Sema, id: *const ast.InterfaceDecl, info: *InterfaceInfo) error{ Semantic, OutOfMemory }!void {
        info.assoc_types = id.assoc_types;
        const prev_iface = self.current_iface;
        self.current_iface = info;
        defer self.current_iface = prev_iface;
        const prev_allow = self.allow_self_type;
        self.allow_self_type = true;
        defer self.allow_self_type = prev_allow;
        var methods: std.ArrayList(InterfaceMethodInfo) = .empty;
        for (id.methods) |*m| {
            for (methods.items) |existing| {
                if (std.mem.eql(u8, existing.name, m.name)) {
                    return self.fail(m.loc, "duplicate interface method '{s}' in interface '{s}'", .{ m.name, id.name });
                }
            }
            if (m.params.len == 0) {
                return self.fail(m.loc, "interface method '{s}' requires a receiver parameter", .{m.name});
            }
            const recv_kind: InterfaceRecvKind = switch (m.params[0].ty) {
                .pointer => |p| blk: {
                    const is_self = switch (p.elem.*) {
                        .named => |n| std.mem.eql(u8, n.name, "Self"),
                        else => false,
                    };
                    if (!is_self) {
                        return self.fail(m.params[0].loc, "interface method '{s}' receiver must be *Self, *const Self, or Self", .{m.name});
                    }
                    break :blk if (p.is_const) .ptr_const else .ptr;
                },
                .named => |n| blk: {
                    if (!std.mem.eql(u8, n.name, "Self")) {
                        return self.fail(m.params[0].loc, "interface method '{s}' receiver must be *Self, *const Self, or Self", .{m.name});
                    }
                    break :blk .value;
                },
                else => return self.fail(m.params[0].loc, "interface method '{s}' receiver must be *Self, *const Self, or Self", .{m.name}),
            };
            const params = try self.allocator.alloc(Type, m.params.len - 1);
            for (m.params[1..], 0..) |*param, pi| {
                const pty = try self.resolveType(param.ty);
                if (pty == .void) {
                    return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                }
                params[pi] = pty;
                try self.checked.param_types.put(self.allocator, param, pty);
            }
            const ret = try self.resolveType(m.return_type);
            try methods.append(self.allocator, .{
                .name = m.name,
                .recv_kind = recv_kind,
                .params = params,
                .ret = ret,
            });
        }
        info.methods = try methods.toOwnedSlice(self.allocator);
    }

    fn instantiateGenericStruct(self: *Sema, name: []const u8, args: []const ComptimeArg, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        const decl = self.generic_structs.get(name) orelse return self.fail(loc, "unknown generic type '{s}'", .{name});
        if (args.len != decl.type_params.len) {
            return self.fail(loc, "generic type '{s}' expects {d} type argument(s), found {d}", .{ name, decl.type_params.len, args.len });
        }
        const key = try self.genericInstanceKey(name, args);
        if (self.generic_struct_instances.get(key)) |t| return t;
        try self.checkGenericConstraints(decl.type_params, args);
        const mangled = try std.fmt.allocPrint(self.allocator, "__klang.gstruct.{d}", .{self.next_gstruct_id});
        self.next_gstruct_id += 1;
        const info = try self.allocator.create(StructInfo);
        info.* = .{
            .name = mangled,
            .loc = loc,
            .file_id = decl.file_id,
            .is_pub = decl.is_pub,
            .display_name = name,
            .generic_desc = key,
            .generic_origin = name,
            .generic_args = args,
        };
        try self.struct_infos.append(self.allocator, info);
        const ty = Type{ .struct_t = info };
        try self.generic_struct_instances.put(self.allocator, key, ty);
        try self.pushTypeSubstForParams(decl.type_params, args);
        const prev_file = self.current_file_id;
        self.current_file_id = decl.file_id;
        var fields: std.ArrayList(StructField) = .empty;
        for (decl.fields) |*fd| {
            if (fieldIndexByName(fields.items, fd.name) != null) {
                return self.fail(fd.loc, "duplicate field '{s}' in struct '{s}'", .{ fd.name, name });
            }
            const fty = try self.resolveType(fd.ty);
            if (fty == .void) return self.fail(fd.loc, "struct field '{s}' cannot have type 'struct {{}}'", .{fd.name});
            try fields.append(self.allocator, .{ .name = fd.name, .ty = try self.allocType(fty), .is_pub = fd.is_pub, .file_id = decl.file_id });
        }
        self.current_file_id = prev_file;
        self.popTypeSubst();
        info.fields = try fields.toOwnedSlice(self.allocator);
        var cycle_state: std.StringHashMapUnmanaged(u8) = .empty;
        try self.visitStructCycle(info, &cycle_state);
        return ty;
    }

    fn instantiateGenericInterface(self: *Sema, name: []const u8, args: []const ComptimeArg, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        const decl = self.generic_interfaces.get(name) orelse return self.fail(loc, "unknown generic interface '{s}'", .{name});
        if (args.len != decl.type_params.len) {
            return self.fail(loc, "generic interface '{s}' expects {d} type argument(s), found {d}", .{ name, decl.type_params.len, args.len });
        }
        const key = try self.genericInstanceKey(name, args);
        if (self.generic_iface_instances.get(key)) |t| return t;
        try self.checkGenericConstraints(decl.type_params, args);
        const mangled = try std.fmt.allocPrint(self.allocator, "__klang.giface.{d}", .{self.next_giface_id});
        self.next_giface_id += 1;
        const info = try self.allocator.create(InterfaceInfo);
        info.* = .{
            .name = mangled,
            .loc = loc,
            .file_id = decl.file_id,
            .is_pub = decl.is_pub,
            .display_name = key,
            .assoc_types = decl.assoc_types,
            .generic_origin = name,
            .generic_args = args,
        };
        try self.iface_infos.append(self.allocator, info);
        const ty = Type{ .interface_t = info };
        try self.generic_iface_instances.put(self.allocator, key, ty);
        try self.pushTypeSubstForParams(decl.type_params, args);
        const prev_file = self.current_file_id;
        self.current_file_id = decl.file_id;
        try self.resolveInterfaceMethods(decl, info);
        self.current_file_id = prev_file;
        self.popTypeSubst();
        return ty;
    }

    fn buildGenericTypeParams(self: *Sema, func: *const ast.Func, comptime_count: usize) error{ Semantic, OutOfMemory }![]GenericTypeParam {
        var tps = try self.allocator.alloc(GenericTypeParam, comptime_count);
        for (func.params, 0..) |p, pi| {
            if (pi < comptime_count) {
                if (!p.is_comptime) {
                    return self.fail(p.loc, "comptime parameters must appear before runtime parameters", .{});
                }
                if (p.ty == .type_kw) {
                    var iface_ptr: ?*const InterfaceInfo = null;
                    var constraint_generic: ?[]const u8 = null;
                    if (p.constraint) |cname| {
                        if (!self.typeVisible(cname)) {
                            return self.fail(p.loc, "interface '{s}' is private to its file", .{cname});
                        }
                        if (p.constraint_args.len > 0) {
                            const gdecl = self.generic_interfaces.get(cname) orelse {
                                if (self.types.get(cname) != null) {
                                    return self.fail(p.loc, "where constraint '{s}' is not a generic interface", .{cname});
                                }
                                return self.fail(p.loc, "unknown generic interface '{s}' in where constraint", .{cname});
                            };
                            if (p.constraint_args.len != gdecl.type_params.len) {
                                return self.fail(p.loc, "generic interface '{s}' expects {d} type argument(s), found {d}", .{ cname, gdecl.type_params.len, p.constraint_args.len });
                            }
                            constraint_generic = cname;
                        } else {
                            const ct = self.types.get(cname) orelse {
                                return self.fail(p.loc, "unknown interface '{s}' in where constraint", .{cname});
                            };
                            if (ct != .interface_t) {
                                return self.fail(p.loc, "where constraint '{s}' is not an interface", .{cname});
                            }
                            iface_ptr = ct.interface_t;
                        }
                    }
                    tps[pi] = .{
                        .name = p.name,
                        .kind = .type_param,
                        .constraint = iface_ptr,
                        .constraint_generic = constraint_generic,
                        .constraint_args_ast = p.constraint_args,
                    };
                } else {
                    if (p.constraint != null) {
                        return self.fail(p.loc, "'where' constraint requires a type parameter", .{});
                    }
                    var refers_to_type_param = false;
                    if (p.ty == .named) {
                        for (tps[0..pi]) |prev| {
                            if (prev.kind == .type_param and std.mem.eql(u8, prev.name, p.ty.named.name)) {
                                refers_to_type_param = true;
                                break;
                            }
                        }
                    }
                    if (refers_to_type_param) {
                        tps[pi] = .{ .name = p.name, .kind = .value_param, .value_ty_expr = p.ty };
                    } else {
                        const vt = try self.resolveType(p.ty);
                        if (vt == .void) return self.fail(p.loc, "comptime parameter '{s}' cannot have type 'struct {{}}'", .{p.name});
                        tps[pi] = .{ .name = p.name, .kind = .value_param, .value_ty = vt };
                    }
                }
            } else if (p.is_comptime) {
                return self.fail(p.loc, "comptime parameters must appear before runtime parameters", .{});
            }
        }
        return tps;
    }

    pub fn check(self: *Sema, program: *const ast.Program) error{ Semantic, OutOfMemory }!void {
        // Built-in CastError for integer conversions.
        const cast_err = try self.makeErrorSet("CastError", &.{"Overflow"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "CastError", cast_err);
        const alloc_err = try self.makeErrorSet("AllocError", &.{"OutOfMemory"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "AllocError", alloc_err);
        try self.type_vis.put(self.allocator, "AllocError", .{ .file_id = 0, .is_pub = true });
        const utf8_err = try self.makeErrorSet("std.string.Utf8Error", &.{"InvalidUtf8"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "std.string.Utf8Error", utf8_err);
        try self.type_vis.put(self.allocator, "std.string.Utf8Error", .{ .file_id = 0, .is_pub = true });
        const thread_err = try self.makeErrorSet("ThreadError", &.{"SpawnFailed"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "ThreadError", thread_err);
        try self.type_vis.put(self.allocator, "ThreadError", .{ .file_id = 0, .is_pub = true });
        const task_err = try self.makeErrorSet("TaskError", &.{"SpawnFailed"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "TaskError", task_err);
        try self.type_vis.put(self.allocator, "TaskError", .{ .file_id = 0, .is_pub = true });
        const coroutine_err = try self.makeErrorSet("CoroutineError", &.{"CreateFailed"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "CoroutineError", coroutine_err);
        try self.type_vis.put(self.allocator, "CoroutineError", .{ .file_id = 0, .is_pub = true });
        const async_err = try self.makeErrorSet("AsyncError", &.{"AsyncFailed"}, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "AsyncError", async_err);
        try self.type_vis.put(self.allocator, "AsyncError", .{ .file_id = 0, .is_pub = true });
        const test_err = try self.makeErrorSet("TestError", &.{ "ExpectFailed", "UnexpectedError" }, .{ .line = 1, .col = 1 });
        try self.types.put(self.allocator, "TestError", test_err);
        try self.type_vis.put(self.allocator, "TestError", .{ .file_id = 0, .is_pub = true });
        try self.types.put(self.allocator, "std.testing.TestError", test_err);
        try self.type_vis.put(self.allocator, "std.testing.TestError", .{ .file_id = 0, .is_pub = true });
        const proc_err_set = try self.makeErrorSet(null, &.{ "Usage", "NotFound", "Io", "Failed" }, .{ .line = 1, .col = 1 });
        const proc_fields = try self.allocator.alloc(StructField, 3);
        proc_fields[0] = .{ .name = "tag", .ty = try self.allocType(proc_err_set), .is_pub = true, .file_id = 0 };
        proc_fields[1] = .{ .name = "code", .ty = try self.allocType(.{ .int = .{ .signed = false, .bits = 8 } }), .is_pub = true, .file_id = 0 };
        proc_fields[2] = .{ .name = "message", .ty = try self.allocType(.str), .is_pub = true, .file_id = 0 };
        const proc_info = try self.allocator.create(StructInfo);
        proc_info.* = .{ .name = "ProcessError", .fields = proc_fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.types.put(self.allocator, "ProcessError", .{ .struct_t = proc_info });
        try self.type_vis.put(self.allocator, "ProcessError", .{ .file_id = 0, .is_pub = true });

        // Standard library snapshot: type constructors and klang runtime helpers.
        const std_sources = [_][]const u8{ stdlib.prelude_source, stdlib.string_source, stdlib.iter_source, stdlib.array_list_source, stdlib.mem_source };
        for (std_sources) |source| {
            var prelude_parser = parser.Parser.init(self.allocator, source);
            const parsed_std = prelude_parser.parse() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Syntax => return self.fail(.{ .line = 1, .col = 1 }, "invalid embedded standard library source", .{}),
            };
            for (parsed_std.funcs) |*func| {
                const mutable_func = try self.allocator.create(ast.Func);
                mutable_func.* = func.*;
                mutable_func.file_id = 0;
                mutable_func.is_std = true;
                if (func.return_type == .type_kw) {
                    try self.registerTypeFunc(mutable_func);
                } else {
                    try self.prelude_runtime_funcs.append(self.allocator, mutable_func);
                }
            }
            for (parsed_std.structs) |*sd| {
                if (sd.type_params.len == 0) continue;
                try self.generic_structs.put(self.allocator, sd.name, sd);
                try self.type_vis.put(self.allocator, sd.name, .{ .file_id = 0, .is_pub = sd.is_pub });
            }
        }

        // Pass 1: register named error sets.
        for (program.error_sets) |*es| {
            self.current_file_id = es.file_id;
            if (self.typeNameTaken(es.name)) {
                return self.fail(es.loc, "duplicate type '{s}'", .{es.name});
            }
            const t = try self.makeErrorSet(es.name, es.tags, es.loc);
            if (t == .error_set) {
                const mutable_info = @constCast(t.error_set);
                mutable_info.file_id = es.file_id;
                mutable_info.is_pub = es.is_pub;
            }
            try self.types.put(self.allocator, es.name, t);
            try self.type_vis.put(self.allocator, es.name, .{ .file_id = es.file_id, .is_pub = es.is_pub });
        }

        // Pass 1.5: pre-register enum and union names, then resolve bodies.
        for (program.enums) |*ed| {
            self.current_file_id = ed.file_id;
            if (self.typeNameTaken(ed.name)) {
                return self.fail(ed.loc, "duplicate type '{s}'", .{ed.name});
            }
            const info = try self.allocator.create(EnumInfo);
            info.* = .{ .name = ed.name, .loc = ed.loc, .file_id = ed.file_id, .is_pub = ed.is_pub };
            try self.enum_infos.append(self.allocator, info);
            try self.types.put(self.allocator, ed.name, .{ .enum_t = info });
            try self.type_vis.put(self.allocator, ed.name, .{ .file_id = ed.file_id, .is_pub = ed.is_pub });
        }
        for (program.unions) |*ud| {
            self.current_file_id = ud.file_id;
            if (self.typeNameTaken(ud.name)) {
                return self.fail(ud.loc, "duplicate type '{s}'", .{ud.name});
            }
            const info = try self.allocator.create(UnionInfo);
            info.* = .{ .name = ud.name, .is_tagged = ud.is_tagged, .loc = ud.loc, .file_id = ud.file_id, .is_pub = ud.is_pub };
            try self.union_infos.append(self.allocator, info);
            try self.types.put(self.allocator, ud.name, .{ .union_t = info });
            try self.type_vis.put(self.allocator, ud.name, .{ .file_id = ud.file_id, .is_pub = ud.is_pub });
        }
        {
            var enum_idx: usize = 0;
            for (program.enums) |*ed| {
                self.current_file_id = ed.file_id;
                const info = self.enum_infos.items[enum_idx];
                enum_idx += 1;
                try self.fillEnumInfo(info, ed.name, ed.backing, ed.fields, ed.loc, ed.file_id, ed.is_pub);
            }
            var union_idx: usize = 0;
            for (program.unions) |*ud| {
                self.current_file_id = ud.file_id;
                const info = self.union_infos.items[union_idx];
                union_idx += 1;
                try self.resolving_types.put(self.allocator, ud.name, {});
                try self.fillUnionInfoFromDecl(info, ud);
                _ = self.resolving_types.remove(ud.name);
            }
        }

        // Pass 2: pre-register struct names, then resolve fields.
        for (program.structs) |*sd| {
            self.current_file_id = sd.file_id;
            if (self.typeNameTaken(sd.name)) {
                return self.fail(sd.loc, "duplicate type '{s}'", .{sd.name});
            }
            if (sd.type_params.len > 0) {
                try self.generic_structs.put(self.allocator, sd.name, sd);
                try self.type_vis.put(self.allocator, sd.name, .{ .file_id = sd.file_id, .is_pub = sd.is_pub });
                continue;
            }
            const info = try self.allocator.create(StructInfo);
            info.* = .{ .name = sd.name, .loc = sd.loc, .file_id = sd.file_id, .is_pub = sd.is_pub };
            try self.struct_infos.append(self.allocator, info);
            try self.types.put(self.allocator, sd.name, .{ .struct_t = info });
            try self.type_vis.put(self.allocator, sd.name, .{ .file_id = sd.file_id, .is_pub = sd.is_pub });
        }
        var struct_info_idx: usize = 0;
        for (program.structs) |*sd| {
            if (sd.type_params.len > 0) continue;
            self.current_file_id = sd.file_id;
            const info = self.struct_infos.items[struct_info_idx];
            struct_info_idx += 1;
            try self.resolving_types.put(self.allocator, sd.name, {});
            var fields: std.ArrayList(StructField) = .empty;
            for (sd.fields) |*fd| {
                if (fieldIndexByName(fields.items, fd.name) != null) {
                    return self.fail(fd.loc, "duplicate field '{s}' in struct '{s}'", .{ fd.name, sd.name });
                }
                const fty = try self.resolveType(fd.ty);
                if (fty == .void) return self.fail(fd.loc, "struct field '{s}' cannot have type 'struct {{}}'", .{fd.name});
                try fields.append(self.allocator, .{ .name = fd.name, .ty = try self.allocType(fty), .is_pub = fd.is_pub, .file_id = sd.file_id });
            }
            _ = self.resolving_types.remove(sd.name);
            info.fields = try fields.toOwnedSlice(self.allocator);
        }
        try self.struct_infos.append(self.allocator, proc_info);
        self.checked.structs = self.struct_infos.items;
        var cycle_state: std.StringHashMapUnmanaged(u8) = .empty;
        for (self.struct_infos.items) |info| {
            try self.visitStructCycle(info, &cycle_state);
        }
        for (self.union_infos.items) |info| {
            try self.visitUnionCycle(info, &cycle_state);
        }

        // Pass 2.5: register interfaces and resolve method signatures.
        for (program.interfaces) |*id| {
            self.current_file_id = id.file_id;
            if (self.typeNameTaken(id.name)) {
                return self.fail(id.loc, "duplicate type '{s}'", .{id.name});
            }
            if (id.type_params.len > 0) {
                try self.generic_interfaces.put(self.allocator, id.name, id);
                try self.type_vis.put(self.allocator, id.name, .{ .file_id = id.file_id, .is_pub = id.is_pub });
                continue;
            }
            const info = try self.allocator.create(InterfaceInfo);
            info.* = .{ .name = id.name, .loc = id.loc, .file_id = id.file_id, .is_pub = id.is_pub };
            try self.iface_infos.append(self.allocator, info);
            try self.types.put(self.allocator, id.name, .{ .interface_t = info });
            try self.type_vis.put(self.allocator, id.name, .{ .file_id = id.file_id, .is_pub = id.is_pub });
        }
        var iface_info_idx: usize = 0;
        for (program.interfaces) |*id| {
            if (id.type_params.len > 0) continue;
            self.current_file_id = id.file_id;
            const info = self.iface_infos.items[iface_info_idx];
            iface_info_idx += 1;
            try self.resolveInterfaceMethods(id, info);
        }
        self.checked.interfaces = self.iface_infos.items;

        // Pass 3: collect function signatures and generic templates.
        var all_func_sources: std.ArrayList(*const ast.Func) = .empty;
        for (program.funcs) |*func| try all_func_sources.append(self.allocator, func);
        for (self.prelude_runtime_funcs.items) |func| try all_func_sources.append(self.allocator, func);
        for (all_func_sources.items) |func| {
            self.current_file_id = func.file_id;
            if (self.test_mode and !func.is_method and func.static_owner == null and std.mem.eql(u8, func.name, "main")) continue;
            if (func.return_type == .type_kw) {
                try self.registerTypeFunc(func);
                continue;
            }
            if (self.type_funcs.contains(func.name)) {
                return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
            }
            if (func.is_extern) {
                if (func.is_comptime or func.static_owner != null) {
                    return self.fail(func.loc, "invalid extern function declaration '{s}'", .{func.name});
                }
                if (func.is_extern_klang) {
                    if (func.is_varargs) {
                        return self.fail(func.loc, "extern klang function '{s}' cannot be variadic", .{func.name});
                    }
                    if (func.is_extern_export) {
                        return self.fail(func.loc, "extern klang function '{s}' cannot have a body", .{func.name});
                    }
                } else if (func.is_varargs) {
                    if (func.is_extern_export) {
                        return self.fail(func.loc, "variadic extern function '{s}' cannot have a body", .{func.name});
                    }
                    if (func.params.len == 0) {
                        return self.fail(func.loc, "variadic extern function '{s}' requires at least one fixed parameter", .{func.name});
                    }
                }
                for (self.funcs.items) |existing| {
                    if (std.mem.eql(u8, existing.name, func.name)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                }
                for (self.generic_funcs.items) |existing| {
                    if (std.mem.eql(u8, existing.name, func.name)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                }
                if (self.comptime_funcs.contains(func.name)) {
                    return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                }
                const ret = try self.resolveType(func.return_type);
                var param_types = try self.allocator.alloc(Type, func.params.len);
                for (func.params, 0..) |*param, i| {
                    if (param.is_comptime) {
                        return self.fail(param.loc, "extern function parameters cannot be comptime", .{});
                    }
                    const pty = try self.resolveType(param.ty);
                    if (pty == .void) {
                        return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                    }
                    param_types[i] = pty;
                    try self.checked.param_types.put(self.allocator, param, pty);
                }
                const idx = self.funcs.items.len;
                try self.funcs.append(self.allocator, .{
                    .name = func.name,
                    .params = param_types,
                    .ret = ret,
                    .symbol = func.name,
                    .is_method = func.is_method,
                    .file_id = func.file_id,
                    .is_pub = func.is_pub,
                    .is_extern = true,
                    .is_extern_export = func.is_extern_export,
                    .is_extern_klang = func.is_extern_klang,
                    .is_varargs = func.is_varargs,
                });
                try self.func_asts.append(self.allocator, func);
                _ = idx;
                continue;
            }
            if (func.static_owner) |owner_name| {
                if (func.is_method) {
                    return self.fail(func.loc, "invalid static method declaration '{s}'", .{func.name});
                }
                const is_generic_owner = self.generic_structs.contains(owner_name);
                const owner_ty: ?Type = if (self.types.get(owner_name)) |t| blk: {
                    if (!self.typeVisible(owner_name)) {
                        return self.fail(func.loc, "type '{s}' is private to its file", .{owner_name});
                    }
                    switch (t) {
                        .struct_t, .enum_t, .union_t => {},
                        else => return self.fail(func.loc, "static method owner '{s}' is not a struct", .{owner_name}),
                    }
                    break :blk t;
                } else null;
                if (owner_ty == null and !is_generic_owner) {
                    return self.fail(func.loc, "unknown type '{s}' for static method '{s}'", .{ owner_name, func.name });
                }
                const key = if (owner_ty) |ot| blk: {
                    const oname = switch (ot) {
                        .struct_t => |s| s.name,
                        .enum_t => |e| e.name,
                        .union_t => |u| u.name,
                        else => unreachable,
                    };
                    break :blk try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ oname, func.name });
                } else try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ owner_name, func.name });
                if (func.is_comptime) {
                    if (self.comptime_funcs.contains(key)) {
                        return self.fail(func.loc, "duplicate static method '{s}'", .{func.name});
                    }
                    for (func.params) |*param| {
                        if (param.is_comptime) {
                            return self.fail(param.loc, "comptime function parameters cannot be comptime", .{});
                        }
                        const pty = try self.resolveType(param.ty);
                        if (pty == .void) return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                    }
                    _ = try self.resolveType(func.return_type);
                    try self.comptime_funcs.put(self.allocator, key, .{
                        .ast = func,
                        .file_id = func.file_id,
                        .is_pub = func.is_pub,
                    });
                    continue;
                }
                var comptime_count: usize = 0;
                for (func.params) |p| {
                    if (p.is_comptime) comptime_count += 1;
                }
                if (comptime_count > 0) {
                    if (self.generic_static_methods.contains(key)) {
                        return self.fail(func.loc, "duplicate static method '{s}'", .{func.name});
                    }
                    const tps = try self.buildGenericTypeParams(func, comptime_count);
                    const gi = self.generic_funcs.items.len;
                    try self.generic_funcs.append(self.allocator, .{
                        .name = key,
                        .ast = func,
                        .type_params = tps,
                        .runtime_param_count = func.params.len - comptime_count,
                        .loc = func.loc,
                        .file_id = func.file_id,
                        .is_pub = func.is_pub,
                        .is_static = true,
                    });
                    try self.generic_static_methods.put(self.allocator, key, gi);
                    continue;
                }
                const ot = owner_ty orelse {
                    return self.fail(func.loc, "static method '{s}' on generic struct '{s}' requires comptime parameters", .{ func.name, owner_name });
                };
                const owner_disp = switch (ot) {
                    .struct_t => |s| s.display_name orelse s.name,
                    .enum_t => |e| enumDisplayName(e),
                    .union_t => |u| unionDisplayName(u),
                    else => owner_name,
                };
                if (self.static_methods.contains(key)) {
                    return self.fail(func.loc, "duplicate static method '{s}' on struct '{s}'", .{ func.name, owner_disp });
                }
                const ret = try self.resolveType(func.return_type);
                var param_types = try self.allocator.alloc(Type, func.params.len);
                for (func.params, 0..) |*param, i| {
                    const pty = try self.resolveType(param.ty);
                    if (pty == .void) {
                        return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                    }
                    param_types[i] = pty;
                    try self.checked.param_types.put(self.allocator, param, pty);
                }
                const symbol = try std.fmt.allocPrint(self.allocator, "__klang.static.{d}", .{self.next_static_id});
                self.next_static_id += 1;
                const idx = self.funcs.items.len;
                try self.funcs.append(self.allocator, .{
                    .name = key,
                    .params = param_types,
                    .ret = ret,
                    .symbol = symbol,
                    .is_method = false,
                    .file_id = func.file_id,
                    .is_pub = func.is_pub,
                });
                try self.func_asts.append(self.allocator, func);
                try self.static_methods.put(self.allocator, key, idx);
                continue;
            }
            if (func.is_comptime) {
                if (func.is_method) {
                    return self.fail(func.loc, "comptime function '{s}' cannot be a method", .{func.name});
                }
                for (self.funcs.items) |existing| {
                    if (std.mem.eql(u8, existing.name, func.name)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                }
                for (self.generic_funcs.items) |existing| {
                    if (std.mem.eql(u8, existing.name, func.name)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                }
                if (self.comptime_funcs.contains(func.name)) {
                    return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                }
                for (func.params) |*param| {
                    if (param.is_comptime) {
                        return self.fail(param.loc, "comptime function parameters cannot be comptime", .{});
                    }
                    const pty = try self.resolveType(param.ty);
                    if (pty == .void) return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                }
                const cret = try self.resolveType(func.return_type);
                _ = cret;
                try self.comptime_funcs.put(self.allocator, func.name, .{
                    .ast = func,
                    .file_id = func.file_id,
                    .is_pub = func.is_pub,
                });
                continue;
            }
            var comptime_count: usize = 0;
            for (func.params) |p| {
                if (p.is_comptime) comptime_count += 1;
            }
            if (comptime_count > 0) {
                if (std.mem.eql(u8, func.name, "main")) {
                    return self.fail(func.loc, "main cannot be generic", .{});
                }
                for (self.funcs.items) |existing| {
                    if (std.mem.eql(u8, existing.name, func.name)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                }
                for (self.generic_funcs.items) |existing| {
                    if (std.mem.eql(u8, existing.name, func.name)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                }
                if (self.comptime_funcs.contains(func.name)) {
                    return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                }
                const tps = try self.buildGenericTypeParams(func, comptime_count);
                try self.generic_funcs.append(self.allocator, .{
                    .name = func.name,
                    .ast = func,
                    .type_params = tps,
                    .runtime_param_count = func.params.len - comptime_count,
                    .loc = func.loc,
                    .file_id = func.file_id,
                    .is_pub = func.is_pub,
                });
                continue;
            }
            const ret = try self.resolveType(func.return_type);
            var param_types = try self.allocator.alloc(Type, func.params.len);
            for (func.params, 0..) |*param, i| {
                const pty = try self.resolveType(param.ty);
                if (pty == .void) {
                    return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                }
                param_types[i] = pty;
                try self.checked.param_types.put(self.allocator, param, pty);
            }
            const method_like = func.is_method or (func.params.len > 0 and std.mem.eql(u8, func.params[0].name, "self"));
            if (!method_like and self.comptime_funcs.contains(func.name)) {
                return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
            }
            for (self.funcs.items) |existing| {
                if (std.mem.eql(u8, existing.name, func.name)) {
                    if (!(existing.is_method and method_like)) {
                        return self.fail(func.loc, "duplicate function '{s}'", .{func.name});
                    }
                    if (param_types.len > 0 and existing.params.len > 0 and param_types[0].eql(existing.params[0])) {
                        return self.fail(func.loc, "duplicate function '{s}' for the same receiver type", .{func.name});
                    }
                }
            }
            try self.funcs.append(self.allocator, .{
                .name = func.name,
                .params = param_types,
                .ret = ret,
                .is_method = method_like,
                .file_id = func.file_id,
                .is_pub = func.is_pub,
            });
            try self.func_asts.append(self.allocator, func);
        }
        for (self.funcs.items, 0..) |*f, i| {
            var count: usize = 0;
            for (self.funcs.items) |g| {
                if (std.mem.eql(u8, g.name, f.name)) count += 1;
            }
            f.symbol = if (count == 1) f.name else try std.fmt.allocPrint(self.allocator, "{s}__{d}", .{ f.name, i });
        }

        // Pass 3.4: register test blocks when compiling in test mode.
        if (self.test_mode) {
            var test_infos: std.ArrayList(TestInfo) = .empty;
            const res_ty = try self.getTestingResultType();
            const t_ptr_ty = Type{ .pointer = .{ .elem = try self.allocType(try self.getTestingTType()), .is_const = false } };
            for (program.tests, 0..) |*td, ti| {
                for (test_infos.items) |prev| {
                    if (std.mem.eql(u8, prev.name, td.name)) {
                        self.current_file_id = td.file_id;
                        return self.fail(td.loc, "duplicate test name '{s}'", .{td.name});
                    }
                }
                const symbol = try std.fmt.allocPrint(self.allocator, "__klang.test.{d}", .{ti});
                const func = try self.allocator.create(ast.Func);
                if (td.has_t) {
                    const params = try self.allocator.alloc(ast.Param, 1);
                    const te = try self.allocator.create(ast.TypeExpr);
                    te.* = .{ .named = .{ .name = "std.testing.T", .loc = td.loc } };
                    params[0] = .{
                        .name = "t",
                        .ty = .{ .pointer = .{ .elem = te, .is_const = false, .loc = td.loc } },
                        .loc = td.loc,
                    };
                    func.* = .{
                        .name = symbol,
                        .params = params,
                        .return_type = .{ .empty_struct = .{ .loc = td.loc } },
                        .body = td.body,
                        .loc = td.loc,
                        .file_id = td.file_id,
                    };
                } else {
                    func.* = .{
                        .name = symbol,
                        .params = &.{},
                        .return_type = .{ .empty_struct = .{ .loc = td.loc } },
                        .body = td.body,
                        .loc = td.loc,
                        .file_id = td.file_id,
                    };
                }
                const ptypes = try self.allocator.alloc(Type, func.params.len);
                if (td.has_t) {
                    ptypes[0] = t_ptr_ty;
                    try self.checked.param_types.put(self.allocator, &func.params[0], t_ptr_ty);
                }
                try self.funcs.append(self.allocator, .{
                    .name = symbol,
                    .params = ptypes,
                    .ret = res_ty,
                    .symbol = symbol,
                    .is_method = false,
                    .file_id = td.file_id,
                    .is_pub = false,
                });
                try self.func_asts.append(self.allocator, func);
                try test_infos.append(self.allocator, .{
                    .name = td.name,
                    .symbol = symbol,
                    .has_t = td.has_t,
                    .file_id = td.file_id,
                    .loc = td.loc,
                });
            }
            self.checked.tests = try test_infos.toOwnedSlice(self.allocator);
        }

        // Pass 3.5: register top-level thread_local variables and check initializers.
        var tls: std.ArrayList(ThreadLocalInfo) = .empty;
        for (program.thread_locals) |*tl| {
            self.current_file_id = tl.file_id;
            if (self.typeNameTaken(tl.name)) {
                return self.fail(tl.loc, "duplicate top-level declaration '{s}'", .{tl.name});
            }
            for (self.funcs.items) |f| {
                if (std.mem.eql(u8, f.name, tl.name)) {
                    return self.fail(tl.loc, "duplicate top-level declaration '{s}'", .{tl.name});
                }
            }
            for (tls.items) |existing| {
                if (std.mem.eql(u8, existing.name, tl.name)) {
                    return self.fail(tl.loc, "duplicate top-level declaration '{s}'", .{tl.name});
                }
            }
            const ty = try self.resolveType(tl.ty);
            if (ty == .void) {
                return self.fail(tl.loc, "thread_local variable cannot be struct {{}}", .{});
            }
            switch (ty) {
                .optional_t, .interface_t, .assoc_t, .self_t => {
                    return self.fail(tl.loc, "thread_local variable cannot have optional, abstract, or interface type", .{});
                },
                else => {},
            }
            try tls.append(self.allocator, .{
                .name = tl.name,
                .ty = ty,
                .init = tl.init,
                .loc = tl.loc,
                .file_id = tl.file_id,
                .is_pub = tl.is_pub,
            });
        }
        self.checked.thread_locals = try tls.toOwnedSlice(self.allocator);
        for (self.checked.thread_locals) |tl| {
            self.current_file_id = tl.file_id;
            _ = try self.checkExprWith(tl.init, tl.ty);
        }

        // Pass 4: validate main (or build entry for build.klang host scripts).
        self.checked.build_script = self.build_script;
        if (self.build_script) {
            var build_func: ?*const ast.Func = null;
            for (program.funcs) |*func| {
                if (std.mem.eql(u8, func.name, "build")) build_func = func;
            }
            var valid = false;
            if (build_func) |bf| {
                if (bf.is_pub and bf.params.len == 1) {
                    self.current_file_id = bf.file_id;
                    const first_ty = try self.resolveType(bf.params[0].ty);
                    const ret_ty = try self.resolveType(bf.return_type);
                    const is_build_ptr = first_ty == .pointer and first_ty.pointer.elem.* == .struct_t and
                        std.mem.eql(u8, first_ty.pointer.elem.struct_t.name, "__klang.build");
                    valid = is_build_ptr and ret_ty == .void;
                }
            }
            if (!valid) {
                const loc = if (build_func) |bf| bf.loc else ast.Loc{ .line = 1, .col = 1 };
                return self.fail(loc, "build.klang requires 'pub fn build(b: *std.Build) struct {{}}'", .{});
            }
        } else {
            var main_func: ?*const ast.Func = null;
            for (program.funcs) |*func| {
                if (std.mem.eql(u8, func.name, "main")) main_func = func;
            }
            if (main_func) |main| {
                if (main.params.len != 0) {
                    return self.fail(main.loc, "main must take no parameters", .{});
                }
                self.current_file_id = main.file_id;
                const main_ret = try self.resolveType(main.return_type);
                if (main_ret != .result_t) {
                    return self.fail(main.loc, "main must return 'Result(struct {{}}, ProcessError)'", .{});
                }
                if (main_ret.result_t.ok.* != .void) {
                    return self.fail(main.loc, "main 'Result' ok type must be 'struct {{}}'", .{});
                }
                const err_ty = main_ret.result_t.err.*;
                if (err_ty != .struct_t or !std.mem.eql(u8, err_ty.struct_t.name, "ProcessError")) {
                    return self.fail(main.loc, "main 'Result' error type must be 'ProcessError'", .{});
                }
            } else if (self.require_main) {
                return self.fail(.{ .line = 1, .col = 1 }, "missing main function", .{});
            }
        }

        // Pass 5: check function bodies and monomorphized specializations.
        const initial_func_count = self.func_asts.items.len;
        var fi: usize = 0;
        while (fi < initial_func_count) : (fi += 1) {
            if (self.funcs.items[fi].is_extern and !self.funcs.items[fi].is_extern_export) continue;
            try self.checkFuncBody(fi);
        }
        while (self.pending_specs.items.len > 0) {
            const idx = self.pending_specs.pop().?;
            try self.checkFuncBody(idx);
        }
        self.checked.funcs = self.funcs.items;
        self.checked.func_asts = self.func_asts.items;
        self.checked.structs = self.struct_infos.items;
        self.checked.enums = self.enum_infos.items;
        self.checked.unions = self.union_infos.items;
        self.checked.interfaces = self.iface_infos.items;
        self.checked.iface_vtables = try self.iface_vtables.toOwnedSlice(self.allocator);
    }

    fn checkFuncBody(self: *Sema, func_index: usize) error{ Semantic, OutOfMemory }!void {
        const func = self.func_asts.items[func_index];
        self.current_file_id = func.file_id;
        const prev_std_source = self.in_std_source;
        self.in_std_source = func.is_std;
        defer self.in_std_source = prev_std_source;
        const ret_ty = self.funcs.items[func_index].ret;
        self.current_ret = ret_ty;
        self.loop_depth = 0;
        const prev_ctx = self.current_generic_self;
        if (self.generic_self_ctxs.get(self.funcs.items[func_index].symbol)) |ctx| {
            self.current_generic_self = ctx;
        }
        defer self.current_generic_self = prev_ctx;
        const is_test = std.mem.startsWith(u8, self.funcs.items[func_index].symbol, "__klang.test.");
        const prev_loose = self.loose_test_ret;
        if (is_test) {
            var has_t = false;
            for (self.checked.tests) |ti| {
                if (std.mem.eql(u8, ti.symbol, self.funcs.items[func_index].symbol)) has_t = ti.has_t;
            }
            self.loose_test_ret = if (has_t) .unit_only else .unit_or_result;
        }
        defer self.loose_test_ret = prev_loose;
        try self.pushScope();
        for (func.params) |*param| {
            const pty = self.checked.param_types.get(param) orelse {
                return self.fail(param.loc, "internal error: missing parameter type", .{});
            };
            try self.defineVar(param.loc, param.name, .{ .ty = pty, .mutable = false });
        }
        const terminates = try self.checkStmts(func.body.stmts);
        self.popScope();
        if (!is_test and ret_ty != .void and !terminates) {
            return self.fail(func.loc, "missing return in function '{s}'", .{func.name});
        }
    }

    fn checkReturnValue(self: *Sema, loc: ast.Loc, maybe: ?*ast.Expr) error{ Semantic, OutOfMemory }!void {
        if (self.loose_test_ret) |mode| {
            const value = maybe orelse return;
            if (value.kind == .composite and value.kind.composite.entries.len == 0) {
                _ = try self.checkExprWith(value, .void);
                return;
            }
            switch (mode) {
                .unit_only => return self.fail(value.loc, "test block with 't' parameter must return 'struct {{}}'", .{}),
                .unit_or_result => {
                    const res_ty = try self.getTestingResultType();
                    _ = try self.checkExprWith(value, res_ty);
                },
            }
            return;
        }
        if (self.current_ret == .void) {
            if (maybe) |value| {
                _ = try self.checkExprWith(value, .void);
            }
        } else {
            const value = maybe orelse {
                const d = try self.typeDesc(self.current_ret);
                return self.fail(loc, "missing return value in function returning '{s}'", .{d});
            };
            _ = try self.checkExprWith(value, self.current_ret);
        }
    }

    fn pushScope(self: *Sema) error{OutOfMemory}!void {
        try self.scopes.append(self.allocator, .{});
    }

    fn popScope(self: *Sema) void {
        var scope = self.scopes.pop().?;
        scope.vars.deinit(self.allocator);
    }

    fn findVarPtr(self: *Sema, name: []const u8) ?*VarInfo {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].vars.getPtr(name)) |vp| return vp;
        }
        return null;
    }

    fn invalidateVarConst(self: *Sema, name: []const u8) void {
        if (self.findVarPtr(name)) |vp| vp.const_val = null;
    }

    fn markLValueInitialized(self: *Sema, expr: *const ast.Expr) void {
        switch (expr.kind) {
            .ident => |name| {
                if (self.findVarPtr(name)) |vp| vp.initialized = true;
            },
            .field => |f| self.markLValueInitialized(f.base),
            .index => |ix| self.markLValueInitialized(ix.base),
            .tuple_lit => |tl| {
                for (tl.elems) |el| self.markLValueInitialized(el);
            },
            else => {},
        }
    }

    fn requireLValueInitialized(self: *Sema, expr: *const ast.Expr, loc: ast.Loc) error{ Semantic, OutOfMemory }!void {
        switch (expr.kind) {
            .ident => |name| {
                if (self.findVarPtr(name)) |vp| {
                    if (!vp.initialized) {
                        return self.fail(loc, "use of uninitialized variable '{s}'", .{name});
                    }
                }
            },
            .field => |f| try self.requireLValueInitialized(f.base, loc),
            .index => |ix| try self.requireLValueInitialized(ix.base, loc),
            else => {},
        }
    }

    fn captureInit(self: *Sema) error{OutOfMemory}!std.StringHashMapUnmanaged(bool) {
        var snap: std.StringHashMapUnmanaged(bool) = .empty;
        for (self.scopes.items) |*scope| {
            var it = scope.vars.iterator();
            while (it.next()) |e| {
                try snap.put(self.allocator, e.key_ptr.*, e.value_ptr.initialized);
            }
        }
        return snap;
    }

    fn applyInit(self: *Sema, snap: std.StringHashMapUnmanaged(bool)) void {
        for (self.scopes.items) |*scope| {
            var it = scope.vars.iterator();
            while (it.next()) |e| {
                if (snap.get(e.key_ptr.*)) |v| e.value_ptr.initialized = v;
            }
        }
    }

    fn mergeInit(self: *Sema, a: std.StringHashMapUnmanaged(bool), b: std.StringHashMapUnmanaged(bool)) void {
        for (self.scopes.items) |*scope| {
            var it = scope.vars.iterator();
            while (it.next()) |e| {
                const av = a.get(e.key_ptr.*) orelse e.value_ptr.initialized;
                const bv = b.get(e.key_ptr.*) orelse e.value_ptr.initialized;
                e.value_ptr.initialized = av and bv;
            }
        }
    }

    fn invalidateLValueRoot(self: *Sema, expr: *const ast.Expr) void {
        switch (expr.kind) {
            .ident => |name| self.invalidateVarConst(name),
            .field => |f| self.invalidateLValueRoot(f.base),
            .index => |ix| self.invalidateLValueRoot(ix.base),
            .tuple_lit => |tl| {
                for (tl.elems) |el| self.invalidateLValueRoot(el);
            },
            else => {},
        }
    }

    fn invalidateAllEscaped(self: *Sema) void {
        for (self.scopes.items) |*scope| {
            var it = scope.vars.valueIterator();
            while (it.next()) |vp| {
                if (vp.escaped) vp.const_val = null;
            }
        }
    }

    fn escapeLValueRoot(self: *Sema, expr: *const ast.Expr) void {
        switch (expr.kind) {
            .ident => |name| {
                if (self.findVarPtr(name)) |vp| {
                    vp.escaped = true;
                }
            },
            .field => |f| self.escapeLValueRoot(f.base),
            .index => |ix| self.escapeLValueRoot(ix.base),
            else => {},
        }
    }

    const ConstPathStep = union(enum) {
        field: []const u8,
        index: usize,
    };

    fn collectConstPath(self: *Sema, expr: *const ast.Expr, steps: *std.ArrayList(ConstPathStep)) !?[]const u8 {
        switch (expr.kind) {
            .ident => |name| return name,
            .field => |f| {
                const root = (try self.collectConstPath(f.base, steps)) orelse return null;
                try steps.append(self.allocator, .{ .field = f.name });
                return root;
            },
            .index => |ix| {
                const root = (try self.collectConstPath(ix.base, steps)) orelse return null;
                var ectx = EvalCtx{};
                const iv_res = self.evalComptimeExpr(&ectx, ix.index);
                self.deinitEvalCtx(&ectx);
                const iv = try iv_res;
                const idx = switch (iv) {
                    .int => |x| x,
                    else => return error.Semantic,
                };
                if (idx < 0) return error.Semantic;
                try steps.append(self.allocator, .{ .index = @intCast(idx) });
                return root;
            },
            else => return null,
        }
    }

    fn replaceConstAt(self: *Sema, val: ConstVal, steps: []const ConstPathStep, new_val: ConstVal) !?ConstVal {
        if (steps.len == 0) return new_val;
        switch (steps[0]) {
            .field => |name| {
                if (val != .struct_val) return null;
                var field_idx: ?usize = null;
                for (val.struct_val, 0..) |field, i| {
                    if (std.mem.eql(u8, field.name, name)) {
                        field_idx = i;
                        break;
                    }
                }
                const fi = field_idx orelse return null;
                const child = (try self.replaceConstAt(val.struct_val[fi].value, steps[1..], new_val)) orelse return null;
                const new_fields = try self.allocator.dupe(StructConstField, val.struct_val);
                new_fields[fi].value = child;
                return .{ .struct_val = new_fields };
            },
            .index => |idx| {
                if (val != .array) return null;
                if (idx >= val.array.len) return null;
                const child = (try self.replaceConstAt(val.array[idx], steps[1..], new_val)) orelse return null;
                const new_arr = try self.allocator.dupe(ConstVal, val.array);
                new_arr[idx] = child;
                return .{ .array = new_arr };
            },
        }
    }

    fn applyConstTarget(self: *Sema, target: *const ast.Expr, new_val: ConstVal) !bool {
        var steps: std.ArrayList(ConstPathStep) = .empty;
        const root = (try self.collectConstPath(target, &steps)) orelse return false;
        const vp = self.findVarPtr(root) orelse return false;
        if (vp.captured) return false;
        const old_root = vp.const_val orelse return false;
        const updated = (try self.replaceConstAt(old_root, steps.items, new_val)) orelse return false;
        vp.const_val = updated;
        return true;
    }

    fn assignTupleConst(self: *Sema, target: *const ast.Expr, value_val: ConstVal) !bool {
        if (target.kind == .tuple_lit) {
            const elems = target.kind.tuple_lit.elems;
            if (value_val != .array or value_val.array.len != elems.len) return false;
            var all_ok = true;
            for (elems, 0..) |el, i| {
                if (el.kind == .ident and std.mem.eql(u8, el.kind.ident, "_")) continue;
                if (el.kind == .tuple_lit) {
                    if (!(try self.assignTupleConst(el, value_val.array[i]))) all_ok = false;
                } else if (!(try self.applyConstTarget(el, value_val.array[i]))) {
                    self.invalidateLValueRoot(el);
                    all_ok = false;
                }
            }
            return all_ok;
        }
        return self.applyConstTarget(target, value_val);
    }

    fn updateTupleAssignedConst(self: *Sema, target: *const ast.Expr, value: *const ast.Expr) void {
        const saved_diag = self.diagnostic;
        var ectx = EvalCtx{};
        const eval_res = self.evalComptimeExpr(&ectx, value);
        self.deinitEvalCtx(&ectx);
        if (eval_res) |v| {
            const ok = self.assignTupleConst(target, v) catch false;
            if (!ok) self.invalidateLValueRoot(target);
        } else |_| {
            self.invalidateLValueRoot(target);
        }
        self.diagnostic = saved_diag;
    }

    fn updateAssignedConst(self: *Sema, target: *const ast.Expr, value: *const ast.Expr) void {
        const saved_diag = self.diagnostic;
        var ectx = EvalCtx{};
        const eval_res = self.evalComptimeExpr(&ectx, value);
        self.deinitEvalCtx(&ectx);
        if (eval_res) |v| {
            const ok = self.applyConstTarget(target, v) catch false;
            if (!ok) {
                self.invalidateLValueRoot(target);
                self.invalidateAllEscaped();
            }
        } else |_| {
            self.invalidateLValueRoot(target);
            self.invalidateAllEscaped();
        }
        self.diagnostic = saved_diag;
    }

    fn updateCompoundAssignedConst(self: *Sema, target: *const ast.Expr, value: *const ast.Expr, op: ast.AssignOp, loc: ast.Loc) void {
        const bin_op: ast.BinaryOp = switch (op) {
            .add => .add,
            .sub => .sub,
            .mul => .mul,
            .div => .div,
            .mod => .mod,
            .bit_and => .bit_and,
            .bit_or => .bit_or,
            .bit_xor => .bit_xor,
            .shl => .shl,
            .shr => .shr,
            .assign => unreachable,
        };
        const saved_diag = self.diagnostic;
        var ectx = EvalCtx{};
        const old_res = self.evalComptimeExpr(&ectx, target);
        const rhs_res = self.evalComptimeExpr(&ectx, value);
        self.deinitEvalCtx(&ectx);
        if (old_res) |old| {
            if (rhs_res) |rv| {
                if (self.applyComptimeBinary(old, rv, bin_op, loc)) |combined| {
                    const ok = self.applyConstTarget(target, combined) catch false;
                    if (!ok) {
                        self.invalidateLValueRoot(target);
                        self.invalidateAllEscaped();
                    }
                } else |_| {
                    self.invalidateLValueRoot(target);
                    self.invalidateAllEscaped();
                }
            } else |_| {
                self.invalidateLValueRoot(target);
                self.invalidateAllEscaped();
            }
        } else |_| {
            self.invalidateLValueRoot(target);
            self.invalidateAllEscaped();
        }
        self.diagnostic = saved_diag;
    }

    fn defineVar(self: *Sema, loc: ast.Loc, name: []const u8, info: VarInfo) error{ Semantic, OutOfMemory }!void {
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        if (scope.vars.contains(name)) {
            return self.fail(loc, "redefinition of '{s}'", .{name});
        }
        if (!std.mem.startsWith(u8, name, "__klang")) {
            var i = self.scopes.items.len - 1;
            while (i > 0) {
                i -= 1;
                if (self.scopes.items[i].vars.contains(name)) {
                    return self.fail(loc, "redeclaration of '{s}' in inner scope is not allowed", .{name});
                }
            }
        }
        try scope.vars.put(self.allocator, name, info);
    }

    fn lookupVar(self: *Sema, name: []const u8) error{OutOfMemory}!?VarInfo {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].vars.get(name)) |v| {
                if (self.capture_frames.items.len > 0) {
                    var captured = false;
                    for (self.capture_frames.items) |*frame| {
                        if (i < frame.base_depth) {
                            captured = true;
                            var exists = false;
                            for (frame.captures.items) |c| {
                                if (std.mem.eql(u8, c.name, name)) {
                                    exists = true;
                                    break;
                                }
                            }
                            if (!exists) try frame.captures.append(self.allocator, .{ .name = name, .ty = v.ty });
                        }
                    }
                    if (captured) {
                        if (v.mutable) {
                            if (self.scopes.items[i].vars.getPtr(name)) |vp| {
                                vp.captured = true;
                            }
                            return .{ .ty = v.ty, .mutable = v.mutable, .captured = true, .initialized = v.initialized, .const_val = v.const_val };
                        }
                        return .{ .ty = v.ty, .mutable = v.mutable, .captured = true, .initialized = v.initialized, .const_val = v.const_val };
                    }
                }
                return v;
            }
        }
        if (self.checked.lookupThreadLocal(name)) |tl| {
            return .{ .ty = tl.ty, .mutable = true, .initialized = true, .thread_local = true };
        }
        return null;
    }

    fn isThreadLocalRoot(self: *const Sema, expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .ident => |name| self.checked.lookupThreadLocal(name) != null,
            .field => |f| self.isThreadLocalRoot(f.base),
            .index => |ix| self.isThreadLocalRoot(ix.base),
            else => false,
        };
    }

    fn lookupFuncInfo(self: *Sema, name: []const u8) ?*const FuncInfo {
        for (self.funcs.items) |*f| {
            if (!f.is_method and std.mem.eql(u8, f.name, name)) return f;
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

    fn checkStdAssert(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.assert' expects 2 arguments, found {d}", .{args.len});
        const cond_ty = try self.checkExpr(args[0], null);
        if (cond_ty != .bool_t) {
            const d = try self.typeDesc(cond_ty);
            return self.fail(args[0].loc, "'std.assert' condition must be bool, found '{s}'", .{d});
        }
        const msg_ty = try self.checkExpr(args[1], null);
        const is_msg = isStrLike(msg_ty) or switch (msg_ty) {
            .array => |a| isU8(a.elem.*),
            else => false,
        };
        if (!is_msg) {
            const d = try self.typeDesc(msg_ty);
            return self.fail(args[1].loc, "'std.assert' message must be a string, found '{s}'", .{d});
        }
        try self.checked.call_targets.put(self.allocator, expr, .std_assert);
        return .void;
    }

    fn checkTestingAssertArgs(self: *Sema, expr: *const ast.Expr, prefix: []const u8, kind: TestingAssertKind, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!void {
        switch (kind) {
            .eq, .ne => {
                const op_name = if (kind == .eq) "expectEq" else "expectNe";
                const prefix_real = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ prefix, op_name });
                if (args.len != 2) return self.fail(expr.loc, "'{s}' expects 2 arguments, found {d}", .{ prefix_real, args.len });
                const ta = try self.checkExpr(args[0], null);
                if (!expectEqSupported(ta)) {
                    const d = try self.typeDesc(ta);
                    return self.fail(args[0].loc, "'{s}' does not support type '{s}'", .{ prefix_real, d });
                }
                const tb = try self.checkExpr(args[1], ta);
                if (!ta.eql(tb) and !(isStrLike(ta) and isStrLike(tb))) {
                    const d1 = try self.typeDesc(ta);
                    const d2 = try self.typeDesc(tb);
                    return self.fail(args[1].loc, "'{s}' arguments must have the same type, found '{s}' and '{s}'", .{ prefix_real, d1, d2 });
                }
            },
            .true_, .false_ => {
                const op_name = if (kind == .true_) "expectTrue" else "expectFalse";
                const prefix_real = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ prefix, op_name });
                if (args.len != 1) return self.fail(expr.loc, "'{s}' expects 1 argument, found {d}", .{ prefix_real, args.len });
                const at = try self.checkExpr(args[0], null);
                if (at != .bool_t) {
                    const d = try self.typeDesc(at);
                    return self.fail(args[0].loc, "'{s}' expects a bool argument, found '{s}'", .{ prefix_real, d });
                }
            },
            .ok, .err => {
                const op_name = if (kind == .ok) "expectOk" else "expectErr";
                const prefix_real = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ prefix, op_name });
                if (args.len != 1) return self.fail(expr.loc, "'{s}' expects 1 argument, found {d}", .{ prefix_real, args.len });
                const at = try self.checkExpr(args[0], null);
                if (at != .result_t) {
                    const d = try self.typeDesc(at);
                    return self.fail(args[0].loc, "'{s}' expects a Result value, found '{s}'", .{ prefix_real, d });
                }
            },
            .some, .none => {
                const op_name = if (kind == .some) "expectSome" else "expectNone";
                const prefix_real = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ prefix, op_name });
                if (args.len != 1) return self.fail(expr.loc, "'{s}' expects 1 argument, found {d}", .{ prefix_real, args.len });
                const at = try self.checkExpr(args[0], null);
                if (at != .optional_t) {
                    const d = try self.typeDesc(at);
                    return self.fail(args[0].loc, "'{s}' expects an Optional value, found '{s}'", .{ prefix_real, d });
                }
            },
        }
    }

    fn checkTestingStatic(self: *Sema, expr: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const res_ty = try self.getTestingResultType();
        if (std.mem.eql(u8, name, "expectEq") or std.mem.eql(u8, name, "expectNe")) {
            const kind: TestingAssertKind = if (std.mem.eql(u8, name, "expectEq")) .eq else .ne;
            try self.checkTestingAssertArgs(expr, "std.testing.", kind, args);
            try self.checked.call_targets.put(self.allocator, expr, if (kind == .eq) .testing_expect_eq else .testing_expect_ne);
            return res_ty;
        }
        if (std.mem.eql(u8, name, "expectTrue") or std.mem.eql(u8, name, "expectFalse")) {
            const kind: TestingAssertKind = if (std.mem.eql(u8, name, "expectTrue")) .true_ else .false_;
            try self.checkTestingAssertArgs(expr, "std.testing.", kind, args);
            try self.checked.call_targets.put(self.allocator, expr, if (kind == .true_) .testing_expect_true else .testing_expect_false);
            return res_ty;
        }
        if (std.mem.eql(u8, name, "expectOk") or std.mem.eql(u8, name, "expectErr")) {
            const kind: TestingAssertKind = if (std.mem.eql(u8, name, "expectOk")) .ok else .err;
            try self.checkTestingAssertArgs(expr, "std.testing.", kind, args);
            try self.checked.call_targets.put(self.allocator, expr, if (kind == .ok) .testing_expect_ok else .testing_expect_err);
            return res_ty;
        }
        if (std.mem.eql(u8, name, "expectSome") or std.mem.eql(u8, name, "expectNone")) {
            const kind: TestingAssertKind = if (std.mem.eql(u8, name, "expectSome")) .some else .none;
            try self.checkTestingAssertArgs(expr, "std.testing.", kind, args);
            try self.checked.call_targets.put(self.allocator, expr, if (kind == .some) .testing_expect_some else .testing_expect_none);
            return res_ty;
        }
        if (std.mem.eql(u8, name, "all")) {
            if (args.len != 1) return self.fail(expr.loc, "'std.testing.all' expects 1 argument, found {d}", .{args.len});
            const arg = args[0];
            if (arg.kind != .composite or arg.kind.composite.type_name != null) {
                return self.fail(arg.loc, "'std.testing.all' expects a tuple of assertion results", .{});
            }
            const entries = arg.kind.composite.entries;
            for (entries) |entry| {
                if (entry.name != null) {
                    return self.fail(entry.loc, "'std.testing.all' expects a tuple of assertion results", .{});
                }
                const et = try self.checkExpr(entry.value.?, null);
                if (!et.eql(res_ty)) {
                    const d = try self.typeDesc(et);
                    return self.fail(entry.loc, "'std.testing.all' elements must be 'Result(struct {{}}, TestError)', found '{s}'", .{d});
                }
            }
            try self.checked.expr_types.put(self.allocator, arg, res_ty);
            try self.checked.call_targets.put(self.allocator, expr, .testing_all);
            return res_ty;
        }
        if (std.mem.eql(u8, name, "unwrapOk")) {
            if (args.len != 1) return self.fail(expr.loc, "'std.testing.unwrapOk' expects 1 argument, found {d}", .{args.len});
            const at = try self.checkExpr(args[0], null);
            if (at != .result_t) {
                const d = try self.typeDesc(at);
                return self.fail(args[0].loc, "'std.testing.unwrapOk' expects a Result value, found '{s}'", .{d});
            }
            try self.checked.call_targets.put(self.allocator, expr, .testing_unwrap_ok);
            return self.makeStringResult(at.result_t.ok.*, self.types.get("TestError").?);
        }
        return self.fail(expr.loc, "std.testing has no method '{s}' (supported: expectEq, expectNe, expectTrue, expectFalse, expectOk, expectErr, expectSome, expectNone, all, unwrapOk)", .{name});
    }

    fn checkTestingTMethod(self: *Sema, expr: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const kind: TestingAssertKind = if (std.mem.eql(u8, name, "expectEq")) .eq else if (std.mem.eql(u8, name, "expectNe")) .ne else if (std.mem.eql(u8, name, "expectTrue")) .true_ else if (std.mem.eql(u8, name, "expectFalse")) .false_ else if (std.mem.eql(u8, name, "expectOk")) .ok else if (std.mem.eql(u8, name, "expectErr")) .err else if (std.mem.eql(u8, name, "expectSome")) .some else if (std.mem.eql(u8, name, "expectNone")) .none else return self.fail(expr.loc, "std.testing.T has no method '{s}' (supported: expectEq, expectNe, expectTrue, expectFalse, expectOk, expectErr, expectSome, expectNone)", .{name});
        try self.checkTestingAssertArgs(expr, "std.testing.T.", kind, args);
        try self.checked.call_targets.put(self.allocator, expr, .{ .testing_t_expect = .{ .kind = kind, .loc = expr.loc, .file_id = self.current_file_id } });
        return .void;
    }

    fn checkStmt(self: *Sema, stmt: *const ast.Stmt) error{ Semantic, OutOfMemory }!bool {
        switch (stmt.kind) {
            .var_decl => |d| {
                const is_func_lit = d.init.kind == .func_lit;
                const prev_lit_name = self.lit_bind_name;
                const prev_lit_mutable = self.lit_bind_mutable;
                const prev_lit_defined = self.lit_bind_defined;
                if (is_func_lit) {
                    self.lit_bind_name = d.name;
                    self.lit_bind_mutable = !d.is_const;
                    self.lit_bind_defined = false;
                }
                var ty: Type = undefined;
                if (d.ty) |te| {
                    var abstract_iterator = false;
                    var abstract_iter_elem: ?Type = null;
                    var abstract_task = false;
                    var abstract_task_result = false;
                    var abstract_other: bool = false;
                    if (te == .named and (std.mem.eql(u8, te.named.name, "Coroutine") or std.mem.eql(u8, te.named.name, "std.coroutine.Coroutine"))) {
                        abstract_other = true;
                    } else if (te == .generic and (std.mem.eql(u8, te.generic.name, "std.async.Future") or std.mem.eql(u8, te.generic.name, "Future"))) {
                        abstract_other = true;
                    } else if (te == .named and std.mem.eql(u8, te.named.name, "std.iter.iterator")) {
                        abstract_iterator = true;
                    } else if (te == .generic and std.mem.eql(u8, te.generic.name, "std.iter.Iterator")) {
                        if (te.generic.args.len != 1) {
                            return self.fail(te.generic.loc, "'std.iter.Iterator' expects 1 type argument, found {d}", .{te.generic.args.len});
                        }
                        const elem = try self.resolveType(te.generic.args[0].*);
                        if (elem == .void) {
                            return self.fail(te.generic.loc, "std.iter.Iterator element type cannot be 'struct {{}}'", .{});
                        }
                        abstract_iterator = true;
                        abstract_iter_elem = elem;
                    } else if (te == .named and (std.mem.eql(u8, te.named.name, "Task") or std.mem.eql(u8, te.named.name, "std.task.Task"))) {
                        abstract_task = true;
                    } else if (te == .generic and std.mem.eql(u8, te.generic.name, "Result") and te.generic.args.len == 2) {
                        const ok_arg = te.generic.args[0].*;
                        if (ok_arg == .named and (std.mem.eql(u8, ok_arg.named.name, "Task") or std.mem.eql(u8, ok_arg.named.name, "std.task.Task"))) {
                            abstract_task_result = true;
                        }
                    }
                    if (d.init.kind == .undefined_lit) {
                        if (d.is_const) {
                            return self.fail(stmt.loc, "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration", .{});
                        }
                        if (abstract_iter_elem) |elem| {
                            const expected_desc = try std.fmt.allocPrint(self.allocator, "std.iter.Iterator({s})", .{try self.typeDesc(elem)});
                            return self.fail(stmt.loc, "undefined is not allowed for abstract type '{s}'", .{expected_desc});
                        }
                        if (abstract_other) {
                            const aty = try self.resolveType(te);
                            const desc = try self.typeDesc(aty);
                            return self.fail(stmt.loc, "undefined is not allowed for abstract type '{s}'", .{desc});
                        }
                        if (abstract_iterator or abstract_task or abstract_task_result) {
                            return self.fail(stmt.loc, "'undefined' cannot be used with abstract type annotation", .{});
                        }
                        ty = try self.resolveType(te);
                        try self.checked.expr_types.put(self.allocator, d.init, ty);
                    } else if (abstract_iterator) {
                        ty = try self.checkExpr(d.init, null);
                        if (abstract_iter_elem) |elem| {
                            const expected_desc = try std.fmt.allocPrint(self.allocator, "std.iter.Iterator({s})", .{try self.typeDesc(elem)});
                            var actual_elem: ?Type = null;
                            if (ty == .struct_t) {
                                if (std.mem.startsWith(u8, ty.struct_t.name, "__klang.iter.")) {
                                    if (self.iter_types.get(ty.struct_t)) |ii| actual_elem = ii.elem.*;
                                } else if (stdIterElem(ty.struct_t)) |iter_elem| {
                                    actual_elem = iter_elem;
                                }
                            }
                            if (actual_elem == null) {
                                const actual_desc = try self.typeDesc(ty);
                                return self.fail(stmt.loc, "abstract type '{s}' cannot be initialized with '{s}'", .{ expected_desc, actual_desc });
                            }
                            if (!actual_elem.?.eql(elem)) {
                                const actual_elem_desc = try self.typeDesc(actual_elem.?);
                                const actual_desc = try std.fmt.allocPrint(self.allocator, "std.iter.Iterator({s})", .{actual_elem_desc});
                                return self.fail(stmt.loc, "abstract type '{s}' cannot be initialized with '{s}'", .{ expected_desc, actual_desc });
                            }
                        } else {
                            const ok = ty == .struct_t and (std.mem.startsWith(u8, ty.struct_t.name, "__klang.iter.") or stdIterElem(ty.struct_t) != null);
                            if (!ok) return self.fail(stmt.loc, "expected type 'std.iter.iterator'", .{});
                        }
                    } else if (abstract_task) {
                        ty = try self.checkExpr(d.init, null);
                        if (ty != .struct_t or !std.mem.startsWith(u8, ty.struct_t.name, "__klang.task")) {
                            return self.fail(stmt.loc, "expected type 'Task'", .{});
                        }
                    } else if (abstract_task_result) {
                        ty = try self.checkExpr(d.init, null);
                        if (ty != .result_t or ty.result_t.ok.* != .struct_t or !std.mem.startsWith(u8, ty.result_t.ok.struct_t.name, "__klang.task")) {
                            return self.fail(stmt.loc, "expected type 'Result(Task, TaskError)'", .{});
                        }
                    } else {
                        ty = try self.resolveType(te);
                        const actual = try self.checkExprWith(d.init, ty);
                        if (ty == .interface_t and actual == .interface_t) {
                            if (actual.interface_t.base_iface) |base| {
                                if (base == ty.interface_t) ty = actual;
                            }
                        }
                    }
                } else {
                    if (d.synthetic and d.init.kind != .undefined_lit) {
                        ty = try self.checkExpr(d.init, null);
                    } else if (d.synthetic) {
                        return self.fail(stmt.loc, "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration", .{});
                    } else {
                        return self.fail(stmt.loc, "variable declaration '{s}' requires an explicit type annotation", .{d.name});
                    }
                }
                var const_val: ?ConstVal = null;
                if (!is_func_lit) {
                    const saved_diag = self.diagnostic;
                    var ectx = EvalCtx{};
                    const eval_res = self.evalComptimeExpr(&ectx, d.init);
                    self.deinitEvalCtx(&ectx);
                    self.diagnostic = saved_diag;
                    if (eval_res) |v| {
                        const_val = v;
                    } else |_| {}
                }
                if (is_func_lit) {
                    const was_defined = self.lit_bind_defined;
                    self.lit_bind_name = prev_lit_name;
                    self.lit_bind_mutable = prev_lit_mutable;
                    self.lit_bind_defined = prev_lit_defined;
                    if (!was_defined) try self.defineVar(stmt.loc, d.name, .{ .ty = ty, .mutable = !d.is_const });
                } else {
                    try self.defineVar(stmt.loc, d.name, .{
                        .ty = ty,
                        .mutable = !d.is_const,
                        .initialized = d.init.kind != .undefined_lit,
                        .const_val = const_val,
                    });
                }
                try self.checked.decl_types.put(self.allocator, stmt, ty);
                return false;
            },
            .return_stmt => |maybe| {
                try self.checkReturnValue(stmt.loc, maybe);
                return true;
            },
            .if_stmt => |if_s| {
                const pre_init = try self.captureInit();
                const cond_ty = try self.checkExpr(if_s.cond, null);
                if (cond_ty != .bool_t) {
                    return self.fail(if_s.cond.loc, "if condition must be bool", .{});
                }
                const then_term = try self.checkBlock(if_s.then_block);
                const then_init = try self.captureInit();
                self.applyInit(pre_init);
                var else_term = false;
                if (if_s.else_branch) |eb| {
                    switch (eb) {
                        .block => |b| else_term = try self.checkBlock(b),
                        .if_stmt => |s| else_term = try self.checkStmt(s),
                    }
                }
                const else_init = try self.captureInit();
                if (then_term and !else_term) {
                    self.applyInit(else_init);
                } else if (else_term and !then_term) {
                    self.applyInit(then_init);
                } else if (!then_term and !else_term) {
                    self.mergeInit(then_init, else_init);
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
                if (a.target.kind == .tuple_lit) {
                    if (a.op != .assign) return self.fail(stmt.loc, "tuple destructuring assignment requires '='", .{});
                    _ = try self.checkTupleAssignPair(a.target, a.value, null);
                    self.markLValueInitialized(a.target);
                    self.updateTupleAssignedConst(a.target, a.value);
                    return false;
                }
                const prev_lvalue = self.lvalue_mode;
                self.lvalue_mode = true;
                _ = try self.checkExpr(a.target, null);
                self.lvalue_mode = prev_lvalue;
                const lv = try self.lvalueInfo(a.target);
                if (!lv.mutable) {
                    if (lv.captured_const) {
                        switch (a.target.kind) {
                            .ident => |name| return self.fail(stmt.loc, "cannot assign to captured constant '{s}'", .{name}),
                            else => return self.fail(stmt.loc, "cannot assign to captured constant", .{}),
                        }
                    }
                    switch (a.target.kind) {
                        .ident => |name| return self.fail(stmt.loc, "cannot assign to immutable variable '{s}'", .{name}),
                        else => return self.fail(stmt.loc, "cannot assign to immutable target", .{}),
                    }
                }
                if (a.op != .assign) {
                    try self.requireLValueInitialized(a.target, stmt.loc);
                }
                if (a.op != .assign) {
                    const is_arith_op = a.op == .add or a.op == .sub or a.op == .mul or a.op == .div or a.op == .mod;
                    if (is_arith_op) {
                        if (lv.ty != .int and lv.ty != .float) {
                            const d = try self.typeDesc(lv.ty);
                            return self.fail(stmt.loc, "compound assignment requires a numeric target, found '{s}'", .{d});
                        }
                    } else if (lv.ty != .int) {
                        const d = try self.typeDesc(lv.ty);
                        return self.fail(stmt.loc, "compound assignment requires an integer target, found '{s}'", .{d});
                    }
                }
                if (a.op == .shl or a.op == .shr) {
                    const lit = try self.checkShiftLiteral(a.value, lv.ty.int.bits, stmt.loc);
                    if (lit) {
                        _ = try self.checkExprWith(a.value, lv.ty);
                    } else {
                        const rt = try self.checkExpr(a.value, null);
                        if (rt != .int) {
                            return self.fail(stmt.loc, "operator '{s}' requires integer operands", .{compoundAssignOpText(a.op)});
                        }
                    }
                } else if (a.op == .bit_and or a.op == .bit_or or a.op == .bit_xor) {
                    if (a.value.kind == .int_lit) {
                        _ = try self.checkExprWith(a.value, lv.ty);
                    } else {
                        const rt = try self.checkExpr(a.value, null);
                        if (rt != .int) {
                            return self.fail(stmt.loc, "operator '{s}' requires integer operands", .{compoundAssignOpText(a.op)});
                        }
                        if (!rt.eql(lv.ty)) {
                            return self.fail(stmt.loc, "bitwise operands must have the same integer type", .{});
                        }
                    }
                } else {
                    _ = try self.checkExprWith(a.value, lv.ty);
                }
                self.markLValueInitialized(a.target);
                if (a.op == .assign) {
                    self.updateAssignedConst(a.target, a.value);
                } else {
                    self.updateCompoundAssignedConst(a.target, a.value, a.op, stmt.loc);
                }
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
                if (expr.kind == .call) {
                    if (self.checked.call_targets.get(expr)) |ct| {
                        switch (ct) {
                            .builtin_panic => return true,
                            else => {},
                        }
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
            .unreachable_stmt => return true,
        }
    }

    fn checkForStmt(self: *Sema, stmt: *const ast.Stmt, f: anytype) error{ Semantic, OutOfMemory }!bool {
        if (f.item_ty == null) {
            return self.fail(stmt.loc, "for item binding '{s}' requires an explicit type", .{f.item_name});
        }
        if (f.index_name != null and f.index_ty == null) {
            return self.fail(stmt.loc, "for index binding '{s}' requires an explicit type", .{f.index_name.?});
        }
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
            const rt = self.checkNumPair(start, end, range_expected) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Semantic => {
                    const d = self.diagnostic.?;
                    if (std.mem.indexOf(u8, d.message, "out of range") != null) return err;
                    return self.fail(f.iterable.loc, "range bounds must have the same integer type", .{});
                },
            };
            if (rt != .int) {
                return self.fail(f.iterable.loc, "range bounds must have the same integer type", .{});
            }
            try self.checked.expr_types.put(self.allocator, f.iterable, rt);
            item_type = rt;
        } else {
            const it = try self.checkExpr(f.iterable, null);
            const iter_ty = if (it == .pointer) it.pointer.elem.* else it;
            switch (iter_ty) {
                .array => |a| item_type = a.elem.*,
                .slice => |s| item_type = s.elem.*,
                .str => item_type = .{ .int = .{ .signed = false, .bits = 8 } },
                else => {
                    const src_desc = try self.typeDesc(it);
                    return self.fail(f.iterable.loc, "type '{s}' is not a builtin iterable", .{src_desc});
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

    fn verifyTupleTargetPattern(self: *Sema, target: *const ast.Expr, expected: Type) error{ Semantic, OutOfMemory }!void {
        if (target.kind == .tuple_lit) {
            const tl = target.kind.tuple_lit;
            if (expected != .struct_t or !std.mem.startsWith(u8, expected.struct_t.name, "__klang.tuple.")) {
                const d = try self.typeDesc(expected);
                return self.fail(target.loc, "tuple destructuring requires a tuple value, found '{s}'", .{d});
            }
            if (expected.struct_t.fields.len != tl.elems.len) {
                return self.fail(target.loc, "tuple destructuring expects {d} element(s), found {d}", .{ tl.elems.len, expected.struct_t.fields.len });
            }
            for (tl.elems, 0..) |el, i| {
                try self.verifyTupleTargetPattern(el, expected.struct_t.fields[i].ty.*);
            }
            return;
        }
        if (target.kind == .ident) {
            if (std.mem.eql(u8, target.kind.ident, "_")) return;
        }
        _ = try self.checkExpr(target, null);
        const lv = try self.lvalueInfo(target);
        if (!lv.mutable) {
            if (lv.captured_const) {
                switch (target.kind) {
                    .ident => |name| return self.fail(target.loc, "cannot assign to captured constant '{s}'", .{name}),
                    else => return self.fail(target.loc, "cannot assign to captured constant", .{}),
                }
            }
            switch (target.kind) {
                .ident => |name| return self.fail(target.loc, "cannot assign to immutable variable '{s}'", .{name}),
                else => return self.fail(target.loc, "cannot assign to immutable target", .{}),
            }
        }
        if (!lv.ty.isAssignableFrom(expected)) {
            const d1 = try self.typeDesc(lv.ty);
            const d2 = try self.typeDesc(expected);
            return self.fail(target.loc, "expected type '{s}', found '{s}'", .{ d1, d2 });
        }
    }

    fn checkTupleAssignPair(self: *Sema, target: *const ast.Expr, value: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        if (target.kind == .tuple_lit) {
            const tl = target.kind.tuple_lit;
            if (expected) |exp| {
                const actual = try self.checkExprWith(value, exp);
                try self.verifyTupleTargetPattern(target, actual);
                return actual;
            }
            if (value.kind == .tuple_lit) {
                const vl = value.kind.tuple_lit;
                if (tl.elems.len != vl.elems.len) {
                    return self.fail(value.loc, "tuple destructuring expects {d} element(s), found {d}", .{ tl.elems.len, vl.elems.len });
                }
                const elems = try self.allocator.alloc(Type, tl.elems.len);
                for (tl.elems, vl.elems, 0..) |te, ve, i| {
                    elems[i] = try self.checkTupleAssignPair(te, ve, null);
                }
                const tuple_ty = try self.makeTupleType(elems);
                try self.checked.expr_types.put(self.allocator, value, tuple_ty);
                return tuple_ty;
            }
            const actual = try self.checkExpr(value, null);
            try self.verifyTupleTargetPattern(target, actual);
            return actual;
        }
        if (target.kind == .ident and std.mem.eql(u8, target.kind.ident, "_")) {
            return try self.checkExpr(value, null);
        }
        const prev_lvalue = self.lvalue_mode;
        self.lvalue_mode = true;
        _ = try self.checkExpr(target, null);
        self.lvalue_mode = prev_lvalue;
        const lv = try self.lvalueInfo(target);
        if (!lv.mutable) {
            if (lv.captured_const) {
                switch (target.kind) {
                    .ident => |name| return self.fail(target.loc, "cannot assign to captured constant '{s}'", .{name}),
                    else => return self.fail(target.loc, "cannot assign to captured constant", .{}),
                }
            }
            switch (target.kind) {
                .ident => |name| return self.fail(target.loc, "cannot assign to immutable variable '{s}'", .{name}),
                else => return self.fail(target.loc, "cannot assign to immutable target", .{}),
            }
        }
        if (expected) |exp| {
            const actual = try self.checkExprWith(value, exp);
            if (!lv.ty.isAssignableFrom(actual)) {
                const d1 = try self.typeDesc(lv.ty);
                const d2 = try self.typeDesc(actual);
                return self.fail(target.loc, "expected type '{s}', found '{s}'", .{ d1, d2 });
            }
            return actual;
        }
        return try self.checkExprWith(value, lv.ty);
    }

    fn lvalueInfo(self: *Sema, expr: *const ast.Expr) error{ Semantic, OutOfMemory }!LValueInfo {
        switch (expr.kind) {
            .ident => |name| {
                const v = (try self.lookupVar(name)) orelse {
                    return self.fail(expr.loc, "undefined identifier '{s}'", .{name});
                };
                return .{ .ty = v.ty, .mutable = v.mutable, .captured_const = v.captured and !v.mutable };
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
                var base_union: ?*const UnionInfo = null;
                if (base_ty == .union_t) base_union = base_ty.union_t else if (base_ty == .pointer and base_ty.pointer.elem.* == .union_t) base_union = base_ty.pointer.elem.union_t;
                if (base_union) |ui| {
                    const idx = unionFieldIndex(ui, f.name) orelse return self.fail(expr.loc, "expression is not assignable", .{});
                    const fi = ui.fields[idx];
                    if (!fi.is_pub and fi.file_id != self.current_file_id) {
                        return self.fail(expr.loc, "field '{s}' of union '{s}' is private to its file", .{ f.name, unionDisplayName(ui) });
                    }
                    if (fi.ty == null) return self.fail(expr.loc, "cannot assign to unit variant '{s}'", .{f.name});
                    if (base_ty == .pointer) return .{ .ty = self.checked.exprType(expr), .mutable = !base_ty.pointer.is_const };
                    const base_lv = try self.lvalueInfo(f.base);
                    return .{ .ty = self.checked.exprType(expr), .mutable = base_lv.mutable, .captured_const = base_lv.captured_const };
                }
                if (autoStructInfo(base_ty)) |si| {
                    const fidx = fieldIndexByName(si.fields, f.name) orelse {
                        return self.fail(expr.loc, "expression is not assignable", .{});
                    };
                    if (!self.fieldVisible(si.fields[fidx])) {
                        const sname = structDisplayName(si);
                        return self.fail(expr.loc, "field '{s}' of struct '{s}' is private to its file", .{ f.name, sname });
                    }
                    if (base_ty == .pointer) {
                        return .{ .ty = self.checked.exprType(expr), .mutable = !base_ty.pointer.is_const };
                    }
                    const base_lv = try self.lvalueInfo(f.base);
                    return .{ .ty = self.checked.exprType(expr), .mutable = base_lv.mutable, .captured_const = base_lv.captured_const };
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
                        return .{ .ty = ty, .mutable = base_lv.mutable, .captured_const = base_lv.captured_const };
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
        if (expr.kind == .tuple_lit) {
            if (expected) |exp| {
                if (exp == .struct_t and std.mem.startsWith(u8, exp.struct_t.name, "__klang.tuple.")) {
                    const elems = expr.kind.tuple_lit.elems;
                    if (exp.struct_t.fields.len != elems.len) {
                        return self.fail(expr.loc, "expected tuple type with {d} elements, found {d}", .{ exp.struct_t.fields.len, elems.len });
                    }
                    for (elems, 0..) |el, i| {
                        _ = try self.checkExprWith(el, exp.struct_t.fields[i].ty.*);
                    }
                    try self.checked.expr_types.put(self.allocator, expr, exp);
                    return exp;
                }
            }
        }
        const actual = try self.checkExpr(expr, expected);
        if (expected) |exp| {
            if (!exp.isAssignableFrom(actual)) {
                if (actual == .result_t and exp == .result_t and expr.kind == .method_call and
                    std.mem.eql(u8, expr.kind.method_call.name, "join"))
                {
                    if (self.types.get("TaskError")) |te| {
                        if (actual.result_t.err.*.eql(te) and exp.result_t.err.*.eql(te) and
                            !actual.result_t.ok.*.eql(exp.result_t.ok.*))
                        {
                            return self.fail(expr.loc, "Task.join result type mismatch", .{});
                        }
                    }
                }
                const d1 = try self.typeDesc(exp);
                const d2 = try self.typeDesc(actual);
                if (exp == .error_set and actual == .error_set) {
                    return self.fail(expr.loc, "error set '{s}' cannot be assigned to '{s}'", .{ d2, d1 });
                }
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
            .float_lit => |raw| blk: {
                if (expected) |exp| {
                    if (exp == .float) {
                        if (!try self.floatLiteralFits(raw, exp.float.bits)) {
                            const d = try self.typeDesc(exp);
                            return self.fail(expr.loc, "float literal is out of range for type '{s}'", .{d});
                        }
                        break :blk exp;
                    }
                    const d = try self.typeDesc(exp);
                    return self.fail(expr.loc, "float literal cannot be used as type '{s}'", .{d});
                }
                if (!try self.floatLiteralFits(raw, 64)) {
                    return self.fail(expr.loc, "float literal is out of range for type 'f64'", .{});
                }
                break :blk .{ .float = .{ .bits = 64 } };
            },
            .bool_lit => .bool_t,
            .comptime_const => |c| blk: {
                if (std.mem.eql(u8, c.ty, "str")) break :blk .str;
                const ty = self.lookupTypeByName(c.ty) orelse return self.fail(expr.loc, "unknown type '{s}'", .{c.ty});
                switch (ty) {
                    .int => |it| {
                        const v = parseComptimeIntText(c.text) catch return self.fail(expr.loc, "invalid comptime integer constant", .{});
                        if (!comptimeIntFits(v, it)) {
                            const d = try self.typeDesc(ty);
                            return self.fail(expr.loc, "comptime integer value {d} is out of range for type '{s}'", .{ v, d });
                        }
                    },
                    .bool_t => {
                        if (!std.mem.eql(u8, c.text, "true") and !std.mem.eql(u8, c.text, "false")) {
                            return self.fail(expr.loc, "invalid comptime bool constant", .{});
                        }
                    },
                    .float => {
                        _ = std.fmt.parseFloat(f64, c.text) catch return self.fail(expr.loc, "invalid comptime float constant", .{});
                    },
                    .enum_t => |e| {
                        if (enumFieldIndex(e, c.text) == null) {
                            return self.fail(expr.loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(e), c.text });
                        }
                    },
                    else => return self.fail(expr.loc, "type '{s}' cannot be used for a comptime value", .{c.ty}),
                }
                break :blk ty;
            },
            .comptime_expr => |inner| blk: {
                var ctx = EvalCtx{};
                defer self.deinitEvalCtx(&ctx);
                const val = try self.evalComptimeExpr(&ctx, inner);
                if (val == .void_val) return self.fail(expr.loc, "comptime expression cannot have type 'struct {{}}'", .{});
                const target: Type = if (expected) |exp| exp else switch (val) {
                    .int => Type{ .int = .{ .signed = true, .bits = 64 } },
                    .bool_t => .bool_t,
                    .float => Type{ .float = .{ .bits = 64 } },
                    .str => .str,
                    .void_val => .void,
                    .enum_val => |ev| Type{ .enum_t = ev.info },
                    .union_val => |uv| Type{ .union_t = uv.info },
                    .array, .struct_val => return self.fail(expr.loc, "comptime array/struct value must be reduced to a scalar before use", .{}),
                };
                const cc = try self.coerceComptimeConst(val, target, expr.loc);
                try self.checked.comptime_values.put(self.allocator, expr, cc.text);
                break :blk target;
            },
            .string_lit => |raw| blk: {
                if (hasNulLiteral(raw)) {
                    return self.fail(expr.loc, "string literal must not contain NUL byte", .{});
                }
                break :blk .str;
            },
            .ident => |name| blk: {
                if (try self.lookupVar(name)) |v| {
                    if (!v.initialized and !self.lvalue_mode) {
                        return self.fail(expr.loc, "use of uninitialized variable '{s}'", .{name});
                    }
                    break :blk v.ty;
                }
                if (self.lookupFuncInfo(name)) |fi| {
                    if (fi.is_varargs) return self.fail(expr.loc, "variadic extern function '{s}' cannot be used as a function value", .{name});
                    const info = try self.allocator.create(FuncType);
                    info.* = .{ .params = fi.params, .ret = fi.ret };
                    break :blk Type{ .func_t = info };
                }
                return self.fail(expr.loc, "undefined identifier '{s}'", .{name});
            },
            .generic_type_value => |g| blk: {
                if (self.type_funcs.get(g.name)) |tf| {
                    if (tf.file_id != 0 and !self.isVisible(tf.file_id, tf.is_pub)) {
                        return self.fail(expr.loc, "type function '{s}' is private to its file", .{g.name});
                    }
                    break :blk try self.instantiateTypeFunc(tf, g.args, expr.loc);
                }
                if (self.generic_structs.get(g.name)) |decl| {
                    if (g.args.len != decl.type_params.len) {
                        return self.fail(expr.loc, "generic type '{s}' expects {d} type argument(s), found {d}", .{ g.name, decl.type_params.len, g.args.len });
                    }
                    const args = try self.resolveGenericTypeArgs(decl.type_params, g.args, expr.loc);
                    break :blk try self.instantiateGenericStruct(g.name, args, expr.loc);
                }
                if (self.generic_interfaces.get(g.name)) |decl| {
                    if (g.args.len != decl.type_params.len) {
                        return self.fail(expr.loc, "generic interface '{s}' expects {d} type argument(s), found {d}", .{ g.name, decl.type_params.len, g.args.len });
                    }
                    const args = try self.resolveGenericTypeArgs(decl.type_params, g.args, expr.loc);
                    break :blk try self.instantiateGenericInterface(g.name, args, expr.loc);
                }
                if (g.args.len != 1) {
                    return self.fail(expr.loc, "'{s}' expects 1 type argument, found {d}", .{ g.name, g.args.len });
                }
                const elem = try self.resolveTypeCtx(g.args[0].*, false);
                if (std.mem.eql(u8, g.name, "std.ArrayListUnmanaged") or std.mem.eql(u8, g.name, "ArrayListUnmanaged")) {
                    break :blk try self.makeArrayListUnmanagedType(elem);
                }
                break :blk try self.makeArrayListType(elem);
            },
            .undefined_lit => {
                return self.fail(expr.loc, "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration", .{});
            },
            .type_expr => {
                return self.fail(expr.loc, "type expression is only allowed as return value of a function returning 'type'", .{});
            },
            .enum_lit => |tag| blk: {
                const exp = expected orelse return self.fail(expr.loc, "expected enum or error set type for '.{s}' literal", .{tag});
                switch (exp) {
                    .error_set => |es| {
                        if (!errorSetHas(es, tag)) {
                            return self.fail(expr.loc, "unknown error tag '{s}'", .{tag});
                        }
                    },
                    .enum_t => |e| {
                        if (enumFieldIndex(e, tag) == null) {
                            return self.fail(expr.loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(e), tag });
                        }
                    },
                    .union_t => |ui| {
                        if (!ui.is_tagged) {
                            return self.fail(expr.loc, "expected enum or error set type for '.{s}' literal", .{tag});
                        }
                        const idx = unionFieldIndex(ui, tag) orelse {
                            return self.fail(expr.loc, "tagged union literal has no variant '{s}'", .{tag});
                        };
                        if (ui.fields[idx].ty != null) {
                            return self.fail(expr.loc, "payload variant '{s}' requires a value", .{tag});
                        }
                    },
                    else => return self.fail(expr.loc, "expected enum or error set type for '.{s}' literal", .{tag}),
                }
                break :blk exp;
            },
            .composite => try self.checkComposite(expr, expected),
            .generic_composite => |gc| blk: {
                const decl = self.generic_structs.get(gc.name) orelse return self.fail(expr.loc, "unknown generic type '{s}'", .{gc.name});
                if (gc.args.len != decl.type_params.len) {
                    return self.fail(expr.loc, "generic type '{s}' expects {d} type argument(s), found {d}", .{ gc.name, decl.type_params.len, gc.args.len });
                }
                const args = try self.resolveGenericTypeArgs(decl.type_params, gc.args, expr.loc);
                const ty = try self.instantiateGenericStruct(gc.name, args, expr.loc);
                if (ty != .struct_t) {
                    const d = try self.typeDesc(ty);
                    return self.fail(expr.loc, "composite literal type '{s}' is not a struct", .{d});
                }
                try self.checkStructLiteral(expr.loc, ty.struct_t, gc.entries);
                break :blk ty;
            },
            .unary => |u| try self.checkUnary(expr.loc, u.op, u.operand, expected),
            .binary => |bin| try self.checkBinary(expr.loc, bin.op, bin.lhs, bin.rhs, expected),
            .call => |c| blk: {
                self.invalidateAllEscaped();
                break :blk try self.checkCall(expr, c.callee, c.args);
            },
            .method_call => |mc| blk: {
                self.invalidateAllEscaped();
                break :blk try self.checkMethodCall(expr, mc.receiver, mc.name, mc.args);
            },
            .field => |f| try self.checkField(expr, f.base, f.name),
            .index => |ix| try self.checkIndex(expr, ix.base, ix.index),
            .range => return self.fail(expr.loc, "range expression is only allowed in slicing or for loops", .{}),
            .switch_expr => |sw| try self.checkSwitch(expr, sw.scrutinee, sw.prongs, expected),
            .func_lit => |fl| blk: {
                if (self.checked.expr_types.get(expr)) |existing| break :blk existing;
                var param_types = try self.allocator.alloc(Type, fl.params.len);
                for (fl.params, 0..) |*param, i| {
                    if (param.is_comptime) {
                        return self.fail(param.loc, "function literal parameters cannot be comptime", .{});
                    }
                    const pty = try self.resolveType(param.ty);
                    if (pty == .void) {
                        return self.fail(param.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{param.name});
                    }
                    param_types[i] = pty;
                    try self.checked.param_types.put(self.allocator, param, pty);
                }
                const ret = try self.resolveType(fl.return_type);
                const ft_info = try self.allocator.create(FuncType);
                ft_info.* = .{ .params = param_types, .ret = ret };
                const symbol = try self.makeFnLitSymbol();
                const fn_ast = try self.allocator.create(ast.Func);
                fn_ast.* = .{
                    .name = symbol,
                    .params = fl.params,
                    .return_type = fl.return_type,
                    .body = fl.body,
                    .loc = expr.loc,
                    .is_method = false,
                    .is_pub = false,
                    .file_id = self.current_file_id,
                };
                const idx = self.funcs.items.len;
                try self.funcs.append(self.allocator, .{
                    .name = symbol,
                    .params = param_types,
                    .ret = ret,
                    .symbol = symbol,
                    .is_method = false,
                    .file_id = self.current_file_id,
                    .is_pub = false,
                });
                try self.func_asts.append(self.allocator, fn_ast);
                _ = idx;
                try self.checked.func_lit_symbols.put(self.allocator, expr, symbol);
                const ft = Type{ .func_t = ft_info };
                if (self.lit_bind_name) |nm| {
                    if (!self.lit_bind_defined) {
                        try self.defineVar(expr.loc, nm, .{ .ty = ft, .mutable = self.lit_bind_mutable });
                        self.lit_bind_defined = true;
                    }
                    self.lit_bind_name = null;
                }
                const prev_ret = self.current_ret;
                const prev_loop = self.loop_depth;
                const prev_file = self.current_file_id;
                const prev_loose = self.loose_test_ret;
                self.current_ret = ret;
                self.loose_test_ret = null;
                self.loop_depth = 0;
                self.current_file_id = fn_ast.file_id;
                const outer_depth = self.scopes.items.len;
                try self.pushScope();
                for (fl.params, 0..) |*param, pi| {
                    try self.defineVar(param.loc, param.name, .{ .ty = param_types[pi], .mutable = false });
                }
                try self.capture_frames.append(self.allocator, .{ .base_depth = outer_depth });
                const lit_terminates = try self.checkStmts(fl.body.stmts);
                var frame = self.capture_frames.pop().?;
                self.popScope();
                self.current_ret = prev_ret;
                self.loose_test_ret = prev_loose;
                self.loop_depth = prev_loop;
                self.current_file_id = prev_file;
                if (frame.captures.items.len > 0) {
                    const caps = try frame.captures.toOwnedSlice(self.allocator);
                    try self.checked.func_captures.put(self.allocator, symbol, caps);
                } else {
                    frame.captures.deinit(self.allocator);
                }
                if (ret != .void and !lit_terminates) {
                    return self.fail(fn_ast.loc, "missing return in function '{s}'", .{fn_ast.name});
                }
                break :blk ft;
            },
            .tuple_lit => |tl| blk: {
                var elems = try self.allocator.alloc(Type, tl.elems.len);
                for (tl.elems, 0..) |el, i| {
                    const ety = try self.checkExpr(el, null);
                    if (ety == .void) {
                        return self.fail(el.loc, "tuple element cannot have type 'struct {{}}'", .{});
                    }
                    elems[i] = ety;
                }
                break :blk try self.makeTupleType(elems);
            },
        };
        try self.checked.expr_types.put(self.allocator, expr, t);
        return t;
    }

    fn checkField(self: *Sema, expr: *const ast.Expr, base: *const ast.Expr, name: []const u8) error{ Semantic, OutOfMemory }!Type {
        if (std.mem.eql(u8, name, "page_allocator") and base.kind == .field) {
            const inner = base.kind.field;
            if (inner.base.kind == .ident and std.mem.eql(u8, inner.base.kind.ident, "std") and std.mem.eql(u8, inner.name, "heap")) {
                return .allocator;
            }
        }
        if (base.kind == .ident and (try self.lookupVar(base.kind.ident)) == null) {
            if (self.types.get(base.kind.ident)) |bt| {
                if (bt == .enum_t) {
                    const e = bt.enum_t;
                    if (enumFieldIndex(e, name) == null) {
                        return self.fail(expr.loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(e), name });
                    }
                    return bt;
                }
            }
        }
        const bt = try self.checkExpr(base, null);
        var cur = bt;
        if (cur == .pointer) cur = cur.pointer.elem.*;
        if (cur == .struct_t) {
            if (self.arrayListElem(cur) orelse self.arrayListUnmanagedElem(cur)) |elem| {
                if (std.mem.eql(u8, name, "items")) {
                    return .{ .slice = .{ .elem = try self.allocType(elem), .is_const = false } };
                }
            }
            const si = cur.struct_t;
            if (std.mem.startsWith(u8, si.name, "__klang.string.") and !self.in_std_source) {
                const d = try self.typeDesc(cur);
                return self.fail(expr.loc, "field access is not allowed on type '{s}'", .{d});
            }
            const idx = fieldIndexByName(si.fields, name) orelse {
                const d = try self.typeDesc(cur);
                return self.fail(expr.loc, "type '{s}' has no field '{s}'", .{ d, name });
            };
            if (!self.fieldVisible(si.fields[idx])) {
                const sname = structDisplayName(si);
                return self.fail(expr.loc, "field '{s}' of struct '{s}' is private to its file", .{ name, sname });
            }
            return si.fields[idx].ty.*;
        }
        if (cur == .union_t) {
            const ui = cur.union_t;
            const idx = unionFieldIndex(ui, name) orelse {
                const d = try self.typeDesc(cur);
                return self.fail(expr.loc, "type '{s}' has no field '{s}'", .{ d, name });
            };
            const fi = ui.fields[idx];
            if (!fi.is_pub and fi.file_id != self.current_file_id) {
                return self.fail(expr.loc, "field '{s}' of union '{s}' is private to its file", .{ name, unionDisplayName(ui) });
            }
            if (fi.ty) |fty| return fty.*;
            return .void;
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
                    if (isU8(a.elem.*)) {
                        const mutable = if (bt == .pointer)
                            !bt.pointer.is_const
                        else if (isLValueExpr(base))
                            (try self.lvalueInfo(base)).mutable
                        else
                            false;
                        if (mutable) return .{ .slice = .{ .elem = a.elem, .is_const = false } };
                        return .str;
                    }
                    return .{ .slice = .{ .elem = a.elem, .is_const = false } };
                },
                .slice => |s| {
                    if (isU8(s.elem.*)) {
                        const mutable = !s.is_const and !(bt == .pointer and bt.pointer.is_const);
                        if (mutable) return .{ .slice = .{ .elem = s.elem, .is_const = false } };
                        return .str;
                    }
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
            if (!self.fieldVisible(si.fields[idx])) {
                const sname = structDisplayName(si);
                return self.fail(entry.loc, "field '{s}' of struct '{s}' is private to its file", .{ nm, sname });
            }
            if (seen[idx]) return self.fail(entry.loc, "duplicate field '{s}' in struct literal", .{nm});
            seen[idx] = true;
            const v = entry.value orelse return self.fail(entry.loc, "struct field '{s}' requires a value", .{nm});
            _ = try self.checkExprWith(v, si.fields[idx].ty.*);
        }
        for (seen, 0..) |s, i| {
            if (!s) return self.fail(loc, "missing field '{s}' in struct literal", .{si.fields[i].name});
        }
    }

    fn checkUnionLiteral(self: *Sema, loc: ast.Loc, ui: *const UnionInfo, entries: []const ast.CompositeEntry) error{ Semantic, OutOfMemory }!void {
        if (!ui.is_tagged) {
            if (entries.len != 1) return self.fail(loc, "union literal must initialize exactly one field", .{});
            const entry = entries[0];
            const nm = entry.name orelse return self.fail(entry.loc, "union literal must initialize exactly one field", .{});
            const idx = unionFieldIndex(ui, nm) orelse return self.fail(entry.loc, "union literal has no field '{s}'", .{nm});
            const fi = ui.fields[idx];
            if (!fi.is_pub and fi.file_id != self.current_file_id) {
                return self.fail(entry.loc, "field '{s}' of union '{s}' is private to its file", .{ nm, unionDisplayName(ui) });
            }
            const v = entry.value orelse return self.fail(entry.loc, "union literal must initialize exactly one field", .{});
            _ = try self.checkExprWith(v, fi.ty.?.*);
            return;
        }
        if (entries.len != 1) return self.fail(loc, "tagged union literal must initialize exactly one variant", .{});
        const entry = entries[0];
        const nm = entry.name orelse return self.fail(entry.loc, "tagged union literal must initialize exactly one variant", .{});
        const idx = unionFieldIndex(ui, nm) orelse return self.fail(entry.loc, "tagged union literal has no variant '{s}'", .{nm});
        const fi = ui.fields[idx];
        if (!fi.is_pub and fi.file_id != self.current_file_id) {
            return self.fail(entry.loc, "variant '{s}' of union '{s}' is private to its file", .{ nm, unionDisplayName(ui) });
        }
        if (fi.ty) |fty| {
            const v = entry.value orelse return self.fail(entry.loc, "payload variant '{s}' requires a value", .{nm});
            _ = try self.checkExprWith(v, fty.*);
        } else if (entry.value != null) {
            return self.fail(entry.loc, "unit variant '{s}' does not accept a payload value", .{nm});
        }
    }

    fn checkComposite(self: *Sema, expr: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const comp = expr.kind.composite;
        if (comp.type_name) |tn| {
            if (self.generic_structs.get(tn)) |decl| {
                var bindings: std.StringHashMapUnmanaged(Type) = .empty;
                defer bindings.deinit(self.allocator);
                for (comp.entries) |entry| {
                    const fname = entry.name orelse return self.fail(entry.loc, "generic struct literal requires field names", .{});
                    var fdecl: ?*const ast.FieldDecl = null;
                    for (decl.fields) |*fd| {
                        if (std.mem.eql(u8, fd.name, fname)) {
                            fdecl = fd;
                            break;
                        }
                    }
                    const fd = fdecl orelse return self.fail(entry.loc, "struct '{s}' has no field '{s}'", .{ tn, fname });
                    const v = entry.value orelse return self.fail(entry.loc, "field '{s}' is missing a value", .{fname});
                    const actual = try self.checkExpr(v, null);
                    try self.inferGenericTypeFromExpr(fd.ty, actual, decl.type_params, &bindings, entry.loc);
                }
                var gargs = try self.allocator.alloc(ComptimeArg, decl.type_params.len);
                for (decl.type_params, 0..) |tp, pi| {
                    if (tp.ty == .type_kw) {
                        const ty = bindings.get(tp.name) orelse {
                            return self.fail(expr.loc, "cannot infer type argument for '{s}' in '{s}' literal", .{ tp.name, tn });
                        };
                        gargs[pi] = .{ .type_arg = ty };
                    } else {
                        return self.fail(expr.loc, "cannot infer comptime value argument for '{s}' in '{s}' literal", .{ tp.name, tn });
                    }
                }
                const named = try self.instantiateGenericStruct(tn, gargs, expr.loc);
                try self.checkStructLiteral(expr.loc, named.struct_t, comp.entries);
                return named;
            }
            const named = self.types.get(tn) orelse return self.fail(expr.loc, "unknown type '{s}'", .{tn});
            if (named == .union_t) {
                try self.checkUnionLiteral(expr.loc, named.union_t, comp.entries);
                return named;
            }
            if (named != .struct_t) {
                const d = try self.typeDesc(named);
                return self.fail(expr.loc, "composite literal type '{s}' is not a struct", .{d});
            }
            if (std.mem.startsWith(u8, named.struct_t.name, "__klang.string.") and !self.in_std_source) {
                const d = try self.typeDesc(named);
                return self.fail(expr.loc, "type '{s}' cannot be constructed with a struct literal", .{d});
            }
            try self.checkStructLiteral(expr.loc, named.struct_t, comp.entries);
            return named;
        }
        const exp = expected orelse {
            if (comp.entries.len == 0) return .void;
            return self.fail(expr.loc, "cannot infer type of composite literal", .{});
        };
        if (comp.entries.len == 0) {
            switch (exp) {
                .struct_t, .result_t, .optional_t, .union_t, .array, .error_set => {},
                else => return if (exp == .void) exp else .void,
            }
        }
        switch (exp) {
            .union_t => |ui| {
                try self.checkUnionLiteral(expr.loc, ui, comp.entries);
                return exp;
            },
            .struct_t => |si| {
                if (std.mem.startsWith(u8, si.name, "__klang.tuple.")) {
                    if (comp.entries.len != si.fields.len) {
                        return self.fail(expr.loc, "expected tuple type with {d} elements, found {d}", .{ si.fields.len, comp.entries.len });
                    }
                    for (comp.entries, 0..) |entry, i| {
                        if (entry.name != null) return self.fail(entry.loc, "tuple literal does not accept field names", .{});
                        const v = entry.value orelse return self.fail(entry.loc, "tuple literal element is missing a value", .{});
                        _ = try self.checkExprWith(v, si.fields[i].ty.*);
                    }
                    return exp;
                }
                if (std.mem.startsWith(u8, si.name, "__klang.string.") and !self.in_std_source) {
                    const d = try self.typeDesc(exp);
                    return self.fail(expr.loc, "type '{s}' cannot be constructed with a struct literal", .{d});
                }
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
                            return self.fail(entry.loc, "unknown error tag '{s}'", .{nm});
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
                    if (entry.value) |v| {
                        _ = try self.checkExprWith(v, .void);
                    }
                } else {
                    return self.fail(entry.loc, "Optional literal has no variant '{s}'", .{nm});
                }
                return exp;
            },
            .void => {
                if (comp.entries.len != 0) return self.fail(expr.loc, "'struct {{}}' literal cannot have fields", .{});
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
            .int, .error_set, .result_t, .optional_t, .enum_t => {},
            .union_t => |ui| {
                if (!ui.is_tagged) return self.fail(scrutinee.loc, "cannot switch on untagged union", .{});
            },
            else => {
                const d = try self.typeDesc(st);
                return self.fail(scrutinee.loc, "switch is not supported on type '{s}'", .{d});
            },
        }
        const tagged = taggedView(st);
        if (prongs.len == 0) return self.fail(expr.loc, "switch must have at least one case", .{});
        var has_else = false;
        var covered_tags: std.ArrayList([]const u8) = .empty;
        var seen_lits: std.ArrayList(u128) = .empty;
        var seen_ranges: std.ArrayList(RangePair) = .empty;
        var result_type: ?Type = expected;
        var saw_non_diverge = false;
        const pre_init = try self.captureInit();
        var merged_init: ?std.StringHashMapUnmanaged(bool) = null;

        for (prongs) |*prong| {
            self.applyInit(pre_init);
            var capture_ty: ?Type = null;
            if (prong.pattern == .else_pattern) {
                if (has_else) return self.fail(prong.loc, "duplicate 'else' in switch", .{});
                has_else = true;
                if (prong.capture != null) return self.fail(prong.loc, "'else' pattern cannot capture a value", .{});
            } else if (tagged) |view| {
                const tag = switch (prong.pattern) {
                    .tag => |t| t,
                    else => switch (view.kind) {
                        .error_set => return self.fail(prong.loc, "error set switch requires tag patterns", .{}),
                        .union_enum => return self.fail(prong.loc, "union(enum) switch requires tag patterns", .{}),
                        .result => return self.fail(prong.loc, "Result switch requires tag patterns", .{}),
                        .optional => return self.fail(prong.loc, "Optional switch requires tag patterns", .{}),
                    },
                };
                const idx = view.find(tag) orelse switch (view.kind) {
                    .error_set => return self.fail(prong.loc, "unknown error tag '{s}'", .{tag}),
                    .union_enum => return self.fail(prong.loc, "union(enum) '{s}' has no variant '{s}'", .{ view.displayName(), tag }),
                    .result => return self.fail(prong.loc, "Result has no variant '{s}'", .{tag}),
                    .optional => return self.fail(prong.loc, "Optional has no variant '{s}'", .{tag}),
                };
                if (containsString(covered_tags.items, tag)) return self.fail(prong.loc, "duplicate switch case '.{s}'", .{tag});
                try covered_tags.append(self.allocator, tag);
                if (view.kind == .union_enum and !view.fieldIsPub(idx) and view.fieldFileId(idx) != self.current_file_id) {
                    return self.fail(prong.loc, "variant '{s}' of union '{s}' is private to its file", .{ tag, view.displayName() });
                }
                if (prong.capture != null) {
                    switch (view.kind) {
                        .error_set => return self.fail(prong.loc, "error tag pattern cannot capture a value", .{}),
                        .union_enum => {
                            const payload = view.fieldPayload(idx) orelse return self.fail(prong.loc, "cannot capture payload of unit variant", .{});
                            capture_ty = payload.*;
                        },
                        .result => {
                            const payload = view.fieldPayload(idx) orelse unreachable;
                            if (payload.* == .void) return self.fail(prong.loc, "switch case '.{s}' has no payload to capture", .{tag});
                            capture_ty = payload.*;
                        },
                        .optional => {
                            const payload = view.fieldPayload(idx) orelse return self.fail(prong.loc, "switch case '.{s}' has no payload to capture", .{tag});
                            capture_ty = payload.*;
                        },
                    }
                }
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
                .enum_t => |e| {
                    switch (prong.pattern) {
                        .tag => |tag| {
                            if (enumFieldIndex(e, tag) == null) {
                                return self.fail(prong.loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(e), tag });
                            }
                            if (containsString(covered_tags.items, tag)) return self.fail(prong.loc, "duplicate switch case '.{s}'", .{tag});
                            try covered_tags.append(self.allocator, tag);
                            if (prong.capture != null) return self.fail(prong.loc, "enum switch pattern cannot capture a value", .{});
                        },
                        else => return self.fail(prong.loc, "enum switch requires tag patterns", .{}),
                    }
                },
                .error_set, .union_t, .result_t, .optional_t => unreachable,
                else => unreachable,
            }

            var pushed = false;
            if (prong.capture) |cap| {
                try self.pushScope();
                pushed = true;
                if (!std.mem.eql(u8, cap, "_")) {
                    try self.defineVar(prong.loc, cap, .{ .ty = capture_ty.?, .mutable = false });
                }
            }

            const body_expected: ?Type = expected orelse result_type;
            var body_diverges = false;
            var body_ty: Type = .void;
            switch (prong.body) {
                .return_stmt => |maybe| {
                    if (self.loose_test_ret != null) {
                        try self.checkReturnValue(prong.loc, maybe);
                    } else if (self.current_ret == .void) {
                        if (maybe != null) return self.fail(prong.loc, "cannot return a value from a 'struct {{}}' function", .{});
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
                .unreachable_prong => {
                    body_diverges = true;
                },
            }
            if (pushed) self.popScope();

            if (!body_diverges) {
                const post_init = try self.captureInit();
                if (merged_init) |*m| {
                    var sit = post_init.iterator();
                    while (sit.next()) |e| {
                        const prev = m.get(e.key_ptr.*) orelse e.value_ptr.*;
                        try m.put(self.allocator, e.key_ptr.*, prev and e.value_ptr.*);
                    }
                } else {
                    merged_init = post_init;
                }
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

        if (tagged) |view| {
            if (!has_else) {
                switch (view.kind) {
                    .error_set, .union_enum => {
                        var vi: usize = 0;
                        while (vi < view.fieldCount()) : (vi += 1) {
                            const name = view.fieldName(vi);
                            if (!containsString(covered_tags.items, name)) {
                                return self.fail(expr.loc, "non-exhaustive switch: missing '.{s}'", .{name});
                            }
                        }
                    },
                    .result => {
                        if (!containsString(covered_tags.items, "ok") or !containsString(covered_tags.items, "err")) {
                            return self.fail(expr.loc, "non-exhaustive switch: Result requires both '.ok' and '.err'", .{});
                        }
                    },
                    .optional => {
                        if (!containsString(covered_tags.items, "some") or !containsString(covered_tags.items, "none")) {
                            return self.fail(expr.loc, "non-exhaustive switch: Optional requires both '.some' and '.none'", .{});
                        }
                    },
                }
            }
        } else switch (st) {
            .int => {
                if (!has_else) return self.fail(expr.loc, "switch on integer requires an 'else' branch", .{});
            },
            .enum_t => |e| {
                if (!has_else) {
                    for (e.fields) |f| {
                        if (!containsString(covered_tags.items, f.name)) {
                            return self.fail(expr.loc, "non-exhaustive switch: missing '.{s}'", .{f.name});
                        }
                    }
                }
            },
            .error_set, .union_t, .result_t, .optional_t => unreachable,
            else => unreachable,
        }

        const all_diverge = !saw_non_diverge;
        if (all_diverge and expected != null and expected.? != .void) {
            return self.fail(expr.loc, "switch expression has no value-producing branch", .{});
        }
        if (merged_init) |m| {
            self.applyInit(m);
        } else {
            self.applyInit(pre_init);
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
                if (operand.kind == .float_lit) {
                    const exp = if (expected) |e| (if (e == .float) e else null) else null;
                    const target = exp orelse Type{ .float = .{ .bits = 64 } };
                    try self.checked.expr_types.put(self.allocator, operand, target);
                    return target;
                }
                const exp = if (expected) |e| (if (e == .int or e == .float) e else null) else null;
                const t = try self.checkExpr(operand, exp);
                if (t != .int and t != .float) {
                    const d = try self.typeDesc(t);
                    return self.fail(loc, "unary '-' requires an integer or float operand, found '{s}'", .{d});
                }
                return t;
            },
            .not => {
                _ = try self.checkExprWith(operand, .bool_t);
                return .bool_t;
            },
            .bit_not => {
                if (operand.kind == .int_lit) {
                    const target = if (expected) |e| (if (e == .int) e else Type{ .int = .{ .signed = true, .bits = 64 } }) else Type{ .int = .{ .signed = true, .bits = 64 } };
                    _ = try self.checkExprWith(operand, target);
                    return target;
                }
                const exp: ?Type = if (expected) |e| (if (e == .int) e else null) else null;
                const t = try self.checkExpr(operand, exp);
                if (t != .int) {
                    return self.fail(loc, "operator '~' requires integer operands", .{});
                }
                return t;
            },
            .addr_of => {
                if (!isLValueExpr(operand)) {
                    return self.fail(loc, "cannot take address of non-lvalue", .{});
                }
                const prev_lvalue = self.lvalue_mode;
                self.lvalue_mode = true;
                _ = try self.checkExpr(operand, null);
                self.lvalue_mode = prev_lvalue;
                const lv = try self.lvalueInfo(operand);
                if (self.isThreadLocalRoot(operand)) {
                    return self.fail(loc, "cannot take address of thread_local variable", .{});
                }
                if (lv.mutable) {
                    self.escapeLValueRoot(operand);
                    self.markLValueInitialized(operand);
                }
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

    fn floatLiteralFits(self: *Sema, raw: []const u8, bits: u16) error{ Semantic, OutOfMemory }!bool {
        var clean = std.ArrayList(u8).empty;
        defer clean.deinit(self.allocator);
        for (raw) |c| {
            if (c != '_') try clean.append(self.allocator, c);
        }
        switch (bits) {
            16 => {
                const v = std.fmt.parseFloat(f16, clean.items) catch return false;
                return std.math.isFinite(v);
            },
            32 => {
                const v = std.fmt.parseFloat(f32, clean.items) catch return false;
                return std.math.isFinite(v);
            },
            64 => {
                const v = std.fmt.parseFloat(f64, clean.items) catch return false;
                return std.math.isFinite(v);
            },
            128 => {
                const v = std.fmt.parseFloat(f128, clean.items) catch return false;
                return std.math.isFinite(v);
            },
            else => return true,
        }
    }

    fn checkNumPair(self: *Sema, lhs: *const ast.Expr, rhs: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const lhs_is_int_lit = lhs.kind == .int_lit;
        const rhs_is_int_lit = rhs.kind == .int_lit;
        const lhs_is_float_lit = lhs.kind == .float_lit;
        const rhs_is_float_lit = rhs.kind == .float_lit;
        if (lhs_is_int_lit and rhs_is_int_lit) {
            const t = if (expected) |e| (if (e == .int) e else Type{ .int = .{ .signed = true, .bits = 64 } }) else Type{ .int = .{ .signed = true, .bits = 64 } };
            _ = try self.checkExprWith(lhs, t);
            _ = try self.checkExprWith(rhs, t);
            return t;
        }
        if (lhs_is_float_lit and rhs_is_float_lit) {
            const t = if (expected) |e| (if (e == .float) e else Type{ .float = .{ .bits = 64 } }) else Type{ .float = .{ .bits = 64 } };
            _ = try self.checkExprWith(lhs, t);
            _ = try self.checkExprWith(rhs, t);
            return t;
        }
        if (lhs_is_int_lit or lhs_is_float_lit) {
            const rt = try self.checkExpr(rhs, expected);
            const compatible = (lhs_is_int_lit and rt == .int) or (lhs_is_float_lit and rt == .float);
            if (!compatible) {
                _ = try self.checkExprWith(lhs, null);
                if (rt == .enum_t or rt == .union_t) return rt;
                const lt = try self.checkExpr(lhs, null);
                const d1 = try self.typeDesc(lt);
                const d2 = try self.typeDesc(rt);
                return self.fail(lhs.loc, "mismatched operand types '{s}' and '{s}'", .{ d1, d2 });
            }
            _ = try self.checkExprWith(lhs, rt);
            return rt;
        }
        if (rhs_is_int_lit or rhs_is_float_lit) {
            const lt = try self.checkExpr(lhs, expected);
            const compatible = (rhs_is_int_lit and lt == .int) or (rhs_is_float_lit and lt == .float);
            if (!compatible) {
                _ = try self.checkExprWith(rhs, null);
                if (lt == .enum_t or lt == .union_t) return lt;
                const rt = try self.checkExpr(rhs, null);
                const d1 = try self.typeDesc(lt);
                const d2 = try self.typeDesc(rt);
                return self.fail(lhs.loc, "mismatched operand types '{s}' and '{s}'", .{ d1, d2 });
            }
            _ = try self.checkExprWith(rhs, lt);
            return lt;
        }
        const lt = try self.checkExpr(lhs, expected);
        const rt = try self.checkExpr(rhs, expected);
        if ((lt == .int or lt == .float) and (rt == .int or rt == .float) and !lt.eql(rt)) {
            const d1 = try self.typeDesc(lt);
            const d2 = try self.typeDesc(rt);
            return self.fail(lhs.loc, "mismatched operand types '{s}' and '{s}'", .{ d1, d2 });
        }
        return lt;
    }

    fn checkShiftLiteral(self: *Sema, rhs: *const ast.Expr, bits: u16, loc: ast.Loc) error{ Semantic, OutOfMemory }!bool {
        switch (rhs.kind) {
            .int_lit => |raw| {
                const v = lexer.parseIntLiteral(raw) catch return self.fail(rhs.loc, "invalid integer literal", .{});
                if (v >= bits) return self.fail(loc, "shift amount out of range", .{});
                return true;
            },
            .unary => |u| {
                if (u.op == .neg and u.operand.kind == .int_lit) {
                    return self.fail(loc, "shift amount out of range", .{});
                }
                return false;
            },
            else => return false,
        }
    }

    fn checkBitwisePair(self: *Sema, loc: ast.Loc, op: ast.BinaryOp, lhs: *const ast.Expr, rhs: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const op_text = binaryOpText(op);
        const exp: ?Type = if (expected) |e| (if (e == .int) e else null) else null;
        const default_ty = Type{ .int = .{ .signed = true, .bits = 64 } };
        const lhs_is_lit = lhs.kind == .int_lit;
        const rhs_is_lit = rhs.kind == .int_lit;
        if (lhs_is_lit and rhs_is_lit) {
            const t = exp orelse default_ty;
            _ = try self.checkExprWith(lhs, t);
            _ = try self.checkExprWith(rhs, t);
            return t;
        }
        if (lhs_is_lit) {
            const rt = try self.checkExpr(rhs, exp);
            if (rt != .int) return self.fail(loc, "operator '{s}' requires integer operands", .{op_text});
            _ = try self.checkExprWith(lhs, rt);
            return rt;
        }
        if (rhs_is_lit) {
            const lt = try self.checkExpr(lhs, exp);
            if (lt != .int) return self.fail(loc, "operator '{s}' requires integer operands", .{op_text});
            _ = try self.checkExprWith(rhs, lt);
            return lt;
        }
        const lt = try self.checkExpr(lhs, exp);
        if (lt != .int) return self.fail(loc, "operator '{s}' requires integer operands", .{op_text});
        const rt = try self.checkExpr(rhs, exp);
        if (rt != .int) return self.fail(loc, "operator '{s}' requires integer operands", .{op_text});
        if (!lt.eql(rt)) return self.fail(loc, "bitwise operands must have the same integer type", .{});
        return lt;
    }

    fn checkShiftPair(self: *Sema, loc: ast.Loc, op: ast.BinaryOp, lhs: *const ast.Expr, rhs: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        const op_text = binaryOpText(op);
        const exp: ?Type = if (expected) |e| (if (e == .int) e else null) else null;
        var target: Type = undefined;
        if (lhs.kind == .int_lit) {
            target = exp orelse Type{ .int = .{ .signed = true, .bits = 64 } };
            _ = try self.checkExprWith(lhs, target);
        } else {
            const lt = try self.checkExpr(lhs, exp);
            if (lt != .int) return self.fail(loc, "operator '{s}' requires integer operands", .{op_text});
            target = lt;
        }
        const lit = try self.checkShiftLiteral(rhs, target.int.bits, loc);
        if (lit) {
            _ = try self.checkExprWith(rhs, target);
        } else {
            const rt = try self.checkExpr(rhs, null);
            if (rt != .int) return self.fail(loc, "operator '{s}' requires integer operands", .{op_text});
        }
        return target;
    }

    fn checkBinary(self: *Sema, loc: ast.Loc, op: ast.BinaryOp, lhs: *const ast.Expr, rhs: *const ast.Expr, expected: ?Type) error{ Semantic, OutOfMemory }!Type {
        switch (op) {
            .and_op, .or_op => {
                _ = try self.checkExprWith(lhs, .bool_t);
                _ = try self.checkExprWith(rhs, .bool_t);
                return .bool_t;
            },
            .eq, .ne, .lt, .le, .gt, .ge => {
                var lt: Type = undefined;
                var rt: Type = undefined;
                if (lhs.kind == .enum_lit and rhs.kind != .enum_lit) {
                    rt = try self.checkExpr(rhs, null);
                    lt = try self.checkExprWith(lhs, rt);
                } else if (rhs.kind == .enum_lit and lhs.kind != .enum_lit) {
                    lt = try self.checkExpr(lhs, null);
                    rt = try self.checkExprWith(rhs, lt);
                } else if (lhs.kind == .enum_lit and rhs.kind == .enum_lit) {
                    _ = try self.checkExpr(lhs, null);
                    return .bool_t;
                } else {
                    const lhs_lit = lhs.kind == .int_lit or lhs.kind == .float_lit;
                    const rhs_lit = rhs.kind == .int_lit or rhs.kind == .float_lit;
                    if (lhs_lit and rhs_lit) {
                        _ = try self.checkNumPair(lhs, rhs, null);
                        lt = self.checked.exprType(lhs);
                        rt = self.checked.exprType(rhs);
                    } else if (lhs_lit) {
                        rt = try self.checkExpr(rhs, null);
                        lt = if (rt == .int or rt == .float) try self.checkExprWith(lhs, rt) else try self.checkExpr(lhs, null);
                    } else if (rhs_lit) {
                        lt = try self.checkExpr(lhs, null);
                        rt = if (lt == .int or lt == .float) try self.checkExprWith(rhs, lt) else try self.checkExpr(rhs, null);
                    } else {
                        lt = try self.checkExpr(lhs, null);
                        rt = try self.checkExpr(rhs, null);
                    }
                }
                if (lt == .enum_t and rt == .enum_t) {
                    if (!lt.eql(rt)) {
                        const d1 = try self.typeDesc(lt);
                        const d2 = try self.typeDesc(rt);
                        return self.fail(loc, "cannot compare enum '{s}' with '{s}'", .{ d1, d2 });
                    }
                    if (op != .eq and op != .ne) {
                        return self.fail(loc, "enum values do not support ordered comparison", .{});
                    }
                    return .bool_t;
                }
                if (lt == .enum_t or rt == .enum_t) {
                    const et = if (lt == .enum_t) lt else rt;
                    const ot = if (lt == .enum_t) rt else lt;
                    const d1 = try self.typeDesc(et);
                    const d2 = try self.typeDesc(ot);
                    return self.fail(loc, "cannot compare enum '{s}' with '{s}'", .{ d1, d2 });
                }
                if (lt == .union_t or rt == .union_t) {
                    if ((op == .eq or op == .ne) and lt == .union_t and rt == .union_t and lt.eql(rt)) {
                        if (lt.union_t.is_tagged) return self.fail(loc, "cannot compare tagged unions", .{});
                        return self.fail(loc, "cannot compare untagged unions", .{});
                    }
                    const ut = if (lt == .union_t) lt else rt;
                    const d = try self.typeDesc(ut);
                    return self.fail(loc, "comparison requires integer or float operands, found '{s}'", .{d});
                }
                if (!lt.eql(rt)) {
                    const d1 = try self.typeDesc(lt);
                    const d2 = try self.typeDesc(rt);
                    return self.fail(loc, "comparison requires operands of the same type, found '{s}' and '{s}'", .{ d1, d2 });
                }
                if (lt == .int or lt == .float) return .bool_t;
                if ((op == .eq or op == .ne) and (lt == .bool_t or lt == .str or lt == .pointer or (lt == .slice and isU8(lt.slice.elem.*)))) {
                    return .bool_t;
                }
                const d = try self.typeDesc(lt);
                return self.fail(loc, "comparison requires integer or float operands, found '{s}'", .{d});
            },
            .add, .sub, .mul, .div, .mod => {
                const exp: ?Type = if (expected) |e| (if (e == .int or e == .float) e else null) else null;
                const t = try self.checkNumPair(lhs, rhs, exp);
                if (t != .int and t != .float) {
                    const d = try self.typeDesc(t);
                    return self.fail(loc, "operator requires numeric operands, found '{s}'", .{d});
                }
                return t;
            },
            .bit_and, .bit_or, .bit_xor => return self.checkBitwisePair(loc, op, lhs, rhs, expected),
            .shl, .shr => return self.checkShiftPair(loc, op, lhs, rhs, expected),
        }
    }

    fn checkArgs(self: *Sema, loc: ast.Loc, f: *const FuncInfo, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!void {
        if (f.is_varargs) {
            if (args.len < f.params.len) {
                return self.fail(loc, "function '{s}' expects at least {d} argument(s), found {d}", .{ f.name, f.params.len, args.len });
            }
            for (args[0..f.params.len], f.params) |arg, pty| {
                _ = try self.checkExprWith(arg, pty);
            }
            for (args[f.params.len..]) |arg| {
                const at = try self.checkExpr(arg, null);
                switch (at) {
                    .int, .float, .bool_t, .pointer => {},
                    else => {
                        const d = try self.typeDesc(at);
                        return self.fail(arg.loc, "unsupported variadic argument type '{s}'", .{d});
                    },
                }
            }
            return;
        }
        if (args.len != f.params.len) {
            return self.fail(loc, "function '{s}' expects {d} argument(s), found {d}", .{ f.name, f.params.len, args.len });
        }
        for (args, f.params) |arg, pty| {
            if (self.checked.expr_types.get(arg)) |cached| {
                if (cached.eql(pty)) continue;
            }
            if (pty == .pointer) {
                const inner = pty.pointer.elem.*;
                if (self.arrayListElem(inner) != null or self.arrayListUnmanagedElem(inner) != null) {
                    _ = try self.checkExprWith(arg, inner);
                    if (!isLValueExpr(arg)) return self.fail(arg.loc, "method receiver must be an assignable value", .{});
                    continue;
                }
                if (inner == .struct_t and (self.iter_types.get(inner.struct_t) != null or stdIterNextHelperName(inner.struct_t) != null)) {
                    _ = try self.checkExprWith(arg, inner);
                    continue;
                }
                if (inner == .struct_t and (std.mem.eql(u8, inner.struct_t.name, "__klang.string.String") or std.mem.eql(u8, inner.struct_t.name, "__klang.string.Text") or std.mem.eql(u8, inner.struct_t.name, "__klang.string.CharsIterator"))) {
                    _ = try self.checkExprWith(arg, inner);
                    if (!isLValueExpr(arg)) return self.fail(arg.loc, "method receiver must be an assignable value", .{});
                    continue;
                }
            }
            if (pty == .struct_t) {
                if (self.iter_types.get(pty.struct_t)) |ii| {
                    const sa = (try self.resolveIterSource(arg)) orelse {
                        const d = try self.typeDesc(try self.checkExpr(arg, null));
                        return self.fail(arg.loc, "expected an iterable source, found '{s}'", .{d});
                    };
                    if (!sa.info.elem.*.eql(ii.elem.*)) {
                        const d = try self.typeDesc(sa.info.elem.*);
                        return self.fail(arg.loc, "iterator element type mismatch: found '{s}'", .{d});
                    }
                    continue;
                }
            }
            _ = try self.checkExprWith(arg, pty);
        }
    }

    fn checkAsmCall(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len == 0) {
            return self.fail(expr.loc, "'asm' expects a string literal argument", .{});
        }
        const template_raw = switch (args[0].kind) {
            .string_lit => |r| r,
            else => return self.fail(args[0].loc, "'asm' requires a string literal", .{}),
        };
        _ = try self.checkExpr(args[0], null);
        if (args.len == 1) {
            try self.checked.call_targets.put(self.allocator, expr, .{ .inline_asm = .{ .template = template_raw } });
            return .void;
        }
        const constraints_raw = switch (args[1].kind) {
            .string_lit => |r| r,
            else => return self.fail(args[1].loc, "'asm' constraints must be a string literal", .{}),
        };
        _ = try self.checkExpr(args[1], null);
        const decoded = lexer.decodeString(self.allocator, constraints_raw) catch {
            return self.fail(args[1].loc, "invalid asm constraint string", .{});
        };
        const operand_exprs = args[2..];
        var constraint_count: usize = 0;
        var output_index: ?usize = null;
        var output_ty: Type = .void;
        var seen_input = false;
        var it = std.mem.splitScalar(u8, decoded, ',');
        while (it.next()) |part| {
            const c = std.mem.trim(u8, part, " \t\r\n");
            if (c.len == 0) {
                return self.fail(args[1].loc, "invalid asm constraint: empty constraint", .{});
            }
            for (c) |ch| {
                const ok = (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or (ch >= '0' and ch <= '9') or
                    ch == '=' or ch == '+' or ch == '-' or ch == '&' or ch == '*' or ch == '^' or ch == '~' or
                    ch == '%' or ch == '{' or ch == '}' or ch == '|';
                if (!ok) {
                    return self.fail(args[1].loc, "invalid asm constraint '{s}'", .{c});
                }
            }
            if (constraint_count >= operand_exprs.len) {
                return self.fail(expr.loc, "asm operand count ({d}) does not match constraint count", .{operand_exprs.len});
            }
            const is_output = c[0] == '=' or c[0] == '+';
            if (c[0] == '+') {
                return self.fail(args[1].loc, "unsupported asm constraint '{s}'", .{c});
            }
            if (is_output) {
                if (seen_input) {
                    return self.fail(args[1].loc, "asm output constraints must precede input constraints", .{});
                }
                if (output_index != null) {
                    return self.fail(args[1].loc, "inline asm supports at most one output operand", .{});
                }
                if (c.len == 1) {
                    return self.fail(args[1].loc, "invalid asm constraint '{s}'", .{c});
                }
                const op = operand_exprs[constraint_count];
                _ = try self.checkExpr(op, null);
                const lv = try self.lvalueInfo(op);
                if (!lv.mutable) {
                    return self.fail(op.loc, "asm output operand must be a mutable lvalue", .{});
                }
                switch (lv.ty) {
                    .int, .float, .pointer => {},
                    else => return self.fail(op.loc, "unsupported asm output operand type", .{}),
                }
                output_index = constraint_count;
                output_ty = lv.ty;
            } else {
                seen_input = true;
                const op = operand_exprs[constraint_count];
                const ot = try self.checkExpr(op, null);
                switch (ot) {
                    .int, .float, .pointer => {},
                    else => return self.fail(op.loc, "unsupported asm input operand type", .{}),
                }
            }
            constraint_count += 1;
        }
        if (constraint_count != operand_exprs.len) {
            return self.fail(expr.loc, "asm operand count ({d}) does not match constraint count ({d})", .{ operand_exprs.len, constraint_count });
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .inline_asm = .{
            .template = template_raw,
            .constraints = constraints_raw,
            .output_index = output_index,
            .output_ty = output_ty,
        } });
        return if (output_index != null) output_ty else .void;
    }

    fn checkCall(self: *Sema, expr: *const ast.Expr, callee: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (try self.lookupVar(callee)) |v| {
            if (v.ty == .func_t) {
                const ft = v.ty.func_t;
                if (args.len != ft.params.len) {
                    return self.fail(expr.loc, "function value '{s}' expects {d} argument(s), found {d}", .{ callee, ft.params.len, args.len });
                }
                for (args, ft.params) |arg, pty| {
                    _ = try self.checkExprWith(arg, pty);
                }
                try self.checked.call_targets.put(self.allocator, expr, .{ .func_value = ft });
                return ft.ret;
            }
        }
        if (std.mem.eql(u8, callee, "asm")) {
            return self.checkAsmCall(expr, args);
        }
        if (std.mem.eql(u8, callee, "panic")) {
            if (args.len != 1) {
                return self.fail(expr.loc, "'panic' expects 1 argument, found {d}", .{args.len});
            }
            const at = try self.checkExpr(args[0], null);
            const is_str = switch (at) {
                .str => true,
                .slice => |sl| isU8(sl.elem.*),
                .array => |a| isU8(a.elem.*),
                else => false,
            };
            if (!is_str) {
                const d = try self.typeDesc(at);
                return self.fail(args[0].loc, "'panic' expects a string argument, found '{s}'", .{d});
            }
            try self.checked.call_targets.put(self.allocator, expr, .builtin_panic);
            return .void;
        }
        if (self.in_std_source and std.mem.startsWith(u8, callee, "__klang_prim_mem_")) {
            return self.checkMemPrimitive(expr, callee, args);
        }
        if (self.comptime_funcs.get(callee)) |cf| {
            if (!self.isVisible(cf.file_id, cf.is_pub)) {
                return self.fail(expr.loc, "function '{s}' is private to its file", .{callee});
            }
            return self.fail(expr.loc, "comptime function '{s}' can only be called in comptime context", .{callee});
        }
        var any_generic_named = false;
        for (self.generic_funcs.items, 0..) |g, gi| {
            if (std.mem.eql(u8, g.name, callee)) {
                if (self.isVisible(g.file_id, g.is_pub)) return self.checkGenericCall(expr, gi, args);
                any_generic_named = true;
            }
        }
        if (any_generic_named) return self.fail(expr.loc, "function '{s}' is private to its file", .{callee});
        var count: usize = 0;
        var any_named = false;
        var first: ?*const FuncInfo = null;
        for (self.funcs.items) |*f| {
            if (std.mem.eql(u8, f.name, callee)) {
                any_named = true;
                if (!self.isVisible(f.file_id, f.is_pub)) continue;
                count += 1;
                if (first == null) first = f;
            }
        }
        if (count == 0) {
            if (any_named) return self.fail(expr.loc, "function '{s}' is private to its file", .{callee});
            return self.fail(expr.loc, "undefined function '{s}'", .{callee});
        }
        var chosen: ?*const FuncInfo = null;
        if (count == 1) {
            chosen = first;
        } else {
            if (args.len > 0) {
                const arg0_ty = try self.checkExpr(args[0], null);
                for (self.funcs.items) |*f| {
                    if (!std.mem.eql(u8, f.name, callee)) continue;
                    if (!self.isVisible(f.file_id, f.is_pub)) continue;
                    if (f.params.len != args.len or f.params.len == 0) continue;
                    if (f.params[0].isAssignableFrom(arg0_ty) or
                        (f.params[0] == .pointer and arg0_ty.eql(f.params[0].pointer.elem.*)) or
                        (arg0_ty == .pointer and f.params[0].eql(arg0_ty.pointer.elem.*)))
                    {
                        chosen = f;
                        break;
                    }
                }
            }
            if (chosen == null) return self.fail(expr.loc, "ambiguous call to overloaded function '{s}'", .{callee});
        }
        const f = chosen.?.*;
        try self.checkArgs(expr.loc, &f, args);
        try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.symbol });
        return f.ret;
    }

    fn findGenericTypeParam(params: []const ast.Param, name: []const u8) ?usize {
        for (params, 0..) |p, i| {
            if (p.ty == .type_kw and std.mem.eql(u8, p.name, name)) return i;
        }
        return null;
    }

    fn bindInferredTypeArg(self: *Sema, params: []const ast.Param, bindings: *std.StringHashMapUnmanaged(Type), name: []const u8, actual: Type, loc: ast.Loc) error{ Semantic, OutOfMemory }!void {
        if (findGenericTypeParam(params, name) == null) return;
        if (bindings.get(name)) |existing| {
            if (!existing.eql(actual)) {
                const d1 = try self.typeDesc(existing);
                const d2 = try self.typeDesc(actual);
                return self.fail(loc, "conflicting inferred types for '{s}': '{s}' and '{s}'", .{ name, d1, d2 });
            }
            return;
        }
        try bindings.put(self.allocator, name, actual);
    }

    fn inferGenericTypeFromExpr(self: *Sema, te: ast.TypeExpr, actual: Type, params: []const ast.Param, bindings: *std.StringHashMapUnmanaged(Type), loc: ast.Loc) error{ Semantic, OutOfMemory }!void {
        switch (te) {
            .named => |n| try self.bindInferredTypeArg(params, bindings, n.name, actual, loc),
            .slice => |s| switch (actual) {
                .slice => |sl| try self.inferGenericTypeFromExpr(s.elem.*, sl.elem.*, params, bindings, loc),
                .str => try self.inferGenericTypeFromExpr(s.elem.*, .{ .int = .{ .signed = false, .bits = 8 } }, params, bindings, loc),
                else => {},
            },
            .array => |a| switch (actual) {
                .array => |ar| try self.inferGenericTypeFromExpr(a.elem.*, ar.elem.*, params, bindings, loc),
                else => {},
            },
            .pointer => |p| switch (actual) {
                .pointer => |pt| try self.inferGenericTypeFromExpr(p.elem.*, pt.elem.*, params, bindings, loc),
                else => {},
            },
            .generic => |g| {
                if (std.mem.eql(u8, g.name, "Optional")) {
                    if (actual == .optional_t and g.args.len == 1) {
                        try self.inferGenericTypeFromExpr(g.args[0].*, actual.optional_t.payload.*, params, bindings, loc);
                    }
                } else if (std.mem.eql(u8, g.name, "Result")) {
                    if (actual == .result_t and g.args.len == 2) {
                        try self.inferGenericTypeFromExpr(g.args[0].*, actual.result_t.ok.*, params, bindings, loc);
                        try self.inferGenericTypeFromExpr(g.args[1].*, actual.result_t.err.*, params, bindings, loc);
                    }
                } else if (actual == .struct_t) {
                    const si = actual.struct_t;
                    if (si.generic_origin) |origin| {
                        if (std.mem.eql(u8, origin, g.name) and si.generic_args.len == g.args.len) {
                            for (g.args, si.generic_args) |ga, inst| {
                                if (inst == .type_arg) try self.inferGenericTypeFromExpr(ga.*, inst.type_arg, params, bindings, loc);
                            }
                        }
                    }
                } else if (actual == .interface_t) {
                    const ii = actual.interface_t.base_iface orelse actual.interface_t;
                    if (ii.generic_origin) |origin| {
                        if (std.mem.eql(u8, origin, g.name) and ii.generic_args.len == g.args.len) {
                            for (g.args, ii.generic_args) |ga, inst| {
                                if (inst == .type_arg) try self.inferGenericTypeFromExpr(ga.*, inst.type_arg, params, bindings, loc);
                            }
                        }
                    }
                }
            },
            .tuple => |t| {
                if (actual == .struct_t and std.mem.startsWith(u8, actual.struct_t.name, "__klang.tuple.") and actual.struct_t.fields.len == t.elems.len) {
                    for (t.elems, actual.struct_t.fields) |te_elem, fld| {
                        try self.inferGenericTypeFromExpr(te_elem.*, fld.ty.*, params, bindings, loc);
                    }
                }
            },
            .fn_type => |ft| {
                if (actual == .func_t and actual.func_t.params.len == ft.params.len) {
                    for (ft.params, actual.func_t.params) |pt, at| {
                        try self.inferGenericTypeFromExpr(pt.*, at, params, bindings, loc);
                    }
                    try self.inferGenericTypeFromExpr(ft.ret.*, actual.func_t.ret, params, bindings, loc);
                }
            },
            else => {},
        }
    }

    fn registerInferredTypeName(self: *Sema, ty: Type) error{OutOfMemory}![]const u8 {
        const name = try std.fmt.allocPrint(self.allocator, "__klang.infer.{d}", .{self.next_infer_id});
        self.next_infer_id += 1;
        try self.types.put(self.allocator, name, ty);
        return name;
    }

    fn buildGenericSelfCtx(self: *Sema, g: GenericFuncInfo, comptime_args: []const ComptimeArg, loc: ast.Loc) error{ Semantic, OutOfMemory }!?GenericSelfCtx {
        var chosen_iface: ?*const InterfaceInfo = null;
        var chosen_ty: Type = .void;
        for (g.type_params, 0..) |tp, pi| {
            if (tp.kind != .type_param) continue;
            const concrete = switch (comptime_args[pi]) {
                .type_arg => |t| t,
                else => continue,
            };
            var iface: ?*const InterfaceInfo = tp.constraint;
            if (tp.constraint_generic) |gname| {
                var subst: ast.TypeSubst = .{};
                for (g.type_params, comptime_args) |ptp, ca| {
                    if (ptp.kind == .type_param) {
                        if (ca == .type_arg) {
                            const nm = try self.registerInferredTypeName(ca.type_arg);
                            try subst.types.put(self.allocator, ptp.name, nm);
                        }
                    }
                }
                const gdecl = self.generic_interfaces.get(gname) orelse continue;
                const cloned_args = try self.allocator.alloc(*ast.TypeExpr, tp.constraint_args_ast.len);
                for (tp.constraint_args_ast, 0..) |te, ai| {
                    const cloned_te = try self.allocator.create(ast.TypeExpr);
                    cloned_te.* = try ast.cloneTypeExpr(self.allocator, te.*, &subst);
                    cloned_args[ai] = cloned_te;
                }
                const targs = try self.resolveGenericTypeArgs(gdecl.type_params, cloned_args, loc);
                const ity = try self.instantiateGenericInterface(gname, targs, loc);
                iface = ity.interface_t;
            }
            if (iface) |ifc| {
                if (chosen_iface == null or ifc.assoc_types.len > 0) {
                    chosen_iface = ifc;
                    chosen_ty = concrete;
                }
                if (ifc.assoc_types.len > 0) break;
            }
        }
        const ifc = chosen_iface orelse return null;
        if (ifc.assoc_types.len == 0) return .{ .self_ty = chosen_ty, .assoc = &.{} };
        var bindings: std.StringHashMapUnmanaged(Type) = .empty;
        defer bindings.deinit(self.allocator);
        for (ifc.methods) |m| {
            _ = try self.findInterfaceMethodFunc(m, chosen_ty, &bindings);
        }
        var list: std.ArrayList(AssocBinding) = .empty;
        for (ifc.assoc_types) |at| {
            if (bindings.get(at)) |ty| {
                try list.append(self.allocator, .{ .name = at, .ty = ty });
            }
        }
        return .{ .self_ty = chosen_ty, .assoc = try list.toOwnedSlice(self.allocator) };
    }

    fn checkGenericCall(self: *Sema, expr: *const ast.Expr, generic_index: usize, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const g = self.generic_funcs.items[generic_index];
        if (!self.isVisible(g.file_id, g.is_pub)) {
            return self.fail(expr.loc, "function '{s}' is private to its file", .{g.name});
        }
        const comptime_count = g.type_params.len;
        var all_type_params = true;
        for (g.type_params) |tp| {
            if (tp.kind != .type_param) all_type_params = false;
        }
        var is_func_value = false;
        if (all_type_params and args.len == comptime_count and g.runtime_param_count > 0) {
            var all_named_types = true;
            for (args[0..comptime_count]) |arg| {
                switch (arg.kind) {
                    .ident => |n| {
                        if (self.lookupTypeByName(n) == null) all_named_types = false;
                    },
                    else => all_named_types = false,
                }
            }
            if (all_named_types) is_func_value = true;
        }
        var explicit_prefix = args.len >= comptime_count;
        if (explicit_prefix) {
            for (g.type_params, 0..) |tp, pi| {
                if (tp.kind != .type_param) continue;
                switch (args[pi].kind) {
                    .ident => |n| {
                        if (self.lookupTypeByName(n) == null) explicit_prefix = false;
                    },
                    else => explicit_prefix = false,
                }
            }
        }
        const explicit = args.len == comptime_count + g.runtime_param_count or is_func_value;
        const infer = !explicit and !explicit_prefix and all_type_params and g.runtime_param_count > 0 and args.len == g.runtime_param_count;
        if (!explicit and !infer) {
            if (args.len < comptime_count) {
                return self.fail(expr.loc, "generic function '{s}' expects {d} comptime argument(s), found {d}", .{ g.name, comptime_count, args.len });
            }
            return self.fail(expr.loc, "generic function '{s}' expects {d} argument(s), found {d}", .{ g.name, g.runtime_param_count, args.len - comptime_count });
        }
        var comptime_args = try self.allocator.alloc(ComptimeArg, comptime_count);
        var subst: ast.TypeSubst = .{};
        if (infer) {
            var bindings: std.StringHashMapUnmanaged(Type) = .empty;
            defer bindings.deinit(self.allocator);
            var actual_types = try self.allocator.alloc(Type, g.runtime_param_count);
            for (args, 0..) |arg, ai| {
                actual_types[ai] = try self.checkExpr(arg, null);
            }
            for (g.ast.params[comptime_count..], 0..) |p, pi| {
                try self.inferGenericTypeFromExpr(p.ty, actual_types[pi], g.ast.params[0..comptime_count], &bindings, args[pi].loc);
            }
            for (g.type_params, 0..) |tp, pi| {
                const ty = bindings.get(tp.name) orelse {
                    return self.fail(expr.loc, "cannot infer type argument for '{s}' in call to '{s}'", .{ tp.name, g.name });
                };
                comptime_args[pi] = .{ .type_arg = ty };
                const tname = try self.registerInferredTypeName(ty);
                try subst.types.put(self.allocator, tp.name, tname);
                if (tp.constraint) |iface| {
                    try self.checkTypeSatisfiesInterface(ty, iface, expr.loc, try self.typeDesc(ty));
                } else if (tp.constraint_generic) |gname| {
                    const gdecl = self.generic_interfaces.get(gname).?;
                    const cloned_args = try self.allocator.alloc(*ast.TypeExpr, tp.constraint_args_ast.len);
                    for (tp.constraint_args_ast, 0..) |te, ai| {
                        const cloned_te = try self.allocator.create(ast.TypeExpr);
                        cloned_te.* = try ast.cloneTypeExpr(self.allocator, te.*, &subst);
                        cloned_args[ai] = cloned_te;
                    }
                    const targs = try self.resolveGenericTypeArgs(gdecl.type_params, cloned_args, expr.loc);
                    const ity = try self.instantiateGenericInterface(gname, targs, expr.loc);
                    try self.checkTypeSatisfiesInterface(ty, ity.interface_t, expr.loc, try self.typeDesc(ty));
                }
            }
        } else for (g.type_params, 0..) |tp, pi| {
            const arg = args[pi];
            switch (tp.kind) {
                .type_param => {
                    const tname = switch (arg.kind) {
                        .ident => |n| n,
                        else => return self.fail(arg.loc, "type argument must be a named type", .{}),
                    };
                    const ty = self.lookupTypeByName(tname) orelse return self.fail(arg.loc, "unknown type '{s}'", .{tname});
                    if (!self.typeVisible(tname)) return self.fail(arg.loc, "type '{s}' is private to its file", .{tname});
                    comptime_args[pi] = .{ .type_arg = ty };
                    try subst.types.put(self.allocator, tp.name, tname);
                    if (tp.constraint) |iface| {
                        try self.checkTypeSatisfiesInterface(ty, iface, arg.loc, tname);
                    } else if (tp.constraint_generic) |gname| {
                        const gdecl = self.generic_interfaces.get(gname).?;
                        const cloned_args = try self.allocator.alloc(*ast.TypeExpr, tp.constraint_args_ast.len);
                        for (tp.constraint_args_ast, 0..) |te, ai| {
                            const cloned_te = try self.allocator.create(ast.TypeExpr);
                            cloned_te.* = try ast.cloneTypeExpr(self.allocator, te.*, &subst);
                            cloned_args[ai] = cloned_te;
                        }
                        const targs = try self.resolveGenericTypeArgs(gdecl.type_params, cloned_args, arg.loc);
                        const ity = try self.instantiateGenericInterface(gname, targs, arg.loc);
                        try self.checkTypeSatisfiesInterface(ty, ity.interface_t, arg.loc, tname);
                    }
                },
                .value_param => {
                    var ctx = EvalCtx{};
                    defer self.deinitEvalCtx(&ctx);
                    const val = try self.evalComptimeExpr(&ctx, arg);
                    const vt: Type = if (tp.value_ty_expr) |te| blk: {
                        const cloned_te = try ast.cloneTypeExpr(self.allocator, te, &subst);
                        break :blk try self.resolveType(cloned_te);
                    } else tp.value_ty;
                    const cc = try self.coerceComptimeConst(val, vt, arg.loc);
                    try subst.values.put(self.allocator, tp.name, cc);
                    comptime_args[pi] = .{ .value_arg = cc };
                },
            }
        }
        return self.instantiateGenericCall(expr, generic_index, comptime_args, &subst, args[if (infer) 0 else comptime_count..], is_func_value, if (infer) 0 else comptime_count, false, false);
    }

    fn instantiateGenericFunc(
        self: *Sema,
        generic_index: usize,
        comptime_args: []const ComptimeArg,
        subst: *const ast.TypeSubst,
        loc: ast.Loc,
    ) error{ Semantic, OutOfMemory }!usize {
        const g = self.generic_funcs.items[generic_index];
        for (self.specs.items) |sp| {
            if (sp.generic_index != generic_index or sp.comptime_args.len != comptime_args.len) continue;
            var same = true;
            for (sp.comptime_args, comptime_args) |a, b| {
                const eq = switch (a) {
                    .type_arg => |ta| switch (b) {
                        .type_arg => |tb| ta.eql(tb),
                        else => false,
                    },
                    .value_arg => |va| switch (b) {
                        .value_arg => |vb| std.mem.eql(u8, va.text, vb.text) and std.mem.eql(u8, va.ty, vb.ty),
                        else => false,
                    },
                };
                if (!eq) {
                    same = false;
                    break;
                }
            }
            if (same) return sp.func_index;
        }
        const symbol = try self.makeMonoSymbol(g.name);
        const cloned = try self.allocator.create(ast.Func);
        cloned.* = ast.cloneFunc(self.allocator, g.ast, subst, symbol) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        const gctx = try self.buildGenericSelfCtx(g, comptime_args, loc);
        const prev_ctx = self.current_generic_self;
        self.current_generic_self = gctx;
        var params = try self.allocator.alloc(Type, cloned.params.len);
        for (cloned.params, 0..) |*p, pi| {
            const pt = try self.resolveType(p.ty);
            if (pt == .void) return self.fail(p.loc, "parameter '{s}' cannot have type 'struct {{}}'", .{p.name});
            params[pi] = pt;
            try self.checked.param_types.put(self.allocator, p, pt);
        }
        const ret = try self.resolveType(cloned.return_type);
        self.current_generic_self = prev_ctx;
        if (gctx) |ctx| {
            try self.generic_self_ctxs.put(self.allocator, symbol, ctx);
        }
        const idx = self.funcs.items.len;
        try self.funcs.append(self.allocator, .{
            .name = g.name,
            .params = params,
            .ret = ret,
            .symbol = symbol,
            .is_method = cloned.is_method,
            .file_id = g.file_id,
            .is_pub = g.is_pub,
        });
        try self.func_asts.append(self.allocator, cloned);
        try self.pending_specs.append(self.allocator, idx);
        try self.specs.append(self.allocator, .{
            .generic_index = generic_index,
            .comptime_args = comptime_args,
            .func_index = idx,
        });
        return idx;
    }

    fn instantiateGenericCall(
        self: *Sema,
        expr: *const ast.Expr,
        generic_index: usize,
        comptime_args: []const ComptimeArg,
        subst: *const ast.TypeSubst,
        runtime_args: []const *ast.Expr,
        is_func_value: bool,
        skip_comptime: usize,
        static_call: bool,
        method_call: bool,
    ) error{ Semantic, OutOfMemory }!Type {
        const g = self.generic_funcs.items[generic_index];
        const func_index = try self.instantiateGenericFunc(generic_index, comptime_args, subst, expr.loc);
        const f = self.funcs.items[func_index];
        if (is_func_value) {
            const ft_info = try self.allocator.create(FuncType);
            ft_info.* = .{ .params = f.params, .ret = f.ret };
            try self.checked.call_targets.put(self.allocator, expr, .{ .func_ref = f.symbol });
            return .{ .func_t = ft_info };
        }
        try self.checkArgs(expr.loc, &f, runtime_args);
        if (method_call) {
            try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.symbol });
        } else if (static_call) {
            try self.checked.call_targets.put(self.allocator, expr, .{ .static_method = f.symbol });
        } else if (g.is_static) {
            try self.checked.call_targets.put(self.allocator, expr, .{ .generic_static = .{ .symbol = f.symbol, .skip = skip_comptime } });
        } else {
            try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.symbol });
        }
        return f.ret;
    }

    fn callPreludeGeneric(
        self: *Sema,
        expr: *const ast.Expr,
        name: []const u8,
        type_args: []const Type,
        runtime_args: []const *ast.Expr,
    ) error{ Semantic, OutOfMemory }!Type {
        var generic_index: ?usize = null;
        for (self.generic_funcs.items, 0..) |g, gi| {
            if (std.mem.eql(u8, g.name, name)) {
                generic_index = gi;
                break;
            }
        }
        const gi = generic_index orelse return self.fail(expr.loc, "missing embedded std function '{s}'", .{name});
        const g = self.generic_funcs.items[gi];
        if (type_args.len != g.type_params.len) {
            return self.fail(expr.loc, "embedded std function '{s}' expects {d} type argument(s), found {d}", .{ name, g.type_params.len, type_args.len });
        }
        const comptime_args = try self.allocator.alloc(ComptimeArg, type_args.len);
        var subst: ast.TypeSubst = .{};
        for (g.type_params, type_args, 0..) |tp, ty, i| {
            if (tp.kind != .type_param) {
                return self.fail(expr.loc, "embedded std function '{s}' requires type parameters", .{name});
            }
            const tname = try self.registerInferredTypeName(ty);
            comptime_args[i] = .{ .type_arg = ty };
            try subst.types.put(self.allocator, tp.name, tname);
        }
        return self.instantiateGenericCall(expr, gi, comptime_args, &subst, runtime_args, false, 0, true, false);
    }

    fn callPreludeGenericMethod(
        self: *Sema,
        expr: *const ast.Expr,
        name: []const u8,
        type_args: []const Type,
        receiver: *const ast.Expr,
        args: []const *ast.Expr,
    ) error{ Semantic, OutOfMemory }!Type {
        return self.callPreludeGenericMethodSkip(expr, name, type_args, receiver, args, 0);
    }

    fn callPreludeGenericMethodSkip(
        self: *Sema,
        expr: *const ast.Expr,
        name: []const u8,
        type_args: []const Type,
        receiver: *const ast.Expr,
        raw_args: []const *ast.Expr,
        skip: usize,
    ) error{ Semantic, OutOfMemory }!Type {
        var generic_index: ?usize = null;
        for (self.generic_funcs.items, 0..) |g, gi| {
            if (std.mem.eql(u8, g.name, name)) {
                generic_index = gi;
                break;
            }
        }
        const gi = generic_index orelse return self.fail(expr.loc, "missing embedded std function '{s}'", .{name});
        const g = self.generic_funcs.items[gi];
        if (type_args.len != g.type_params.len) {
            return self.fail(expr.loc, "embedded std function '{s}' expects {d} type argument(s), found {d}", .{ name, g.type_params.len, type_args.len });
        }
        const comptime_args = try self.allocator.alloc(ComptimeArg, type_args.len);
        var subst: ast.TypeSubst = .{};
        for (g.type_params, type_args, 0..) |tp, ty, i| {
            if (tp.kind != .type_param) {
                return self.fail(expr.loc, "embedded std function '{s}' requires type parameters", .{name});
            }
            const tname = try self.registerInferredTypeName(ty);
            comptime_args[i] = .{ .type_arg = ty };
            try subst.types.put(self.allocator, tp.name, tname);
        }
        const func_index = try self.instantiateGenericFunc(gi, comptime_args, &subst, expr.loc);
        const f = self.funcs.items[func_index];
        const runtime_args = try self.allocator.alloc(*ast.Expr, raw_args.len - skip + 1);
        runtime_args[0] = @constCast(receiver);
        for (raw_args[skip..], 0..) |arg, i| runtime_args[i + 1] = arg;
        try self.checkArgs(expr.loc, &f, runtime_args);
        if (skip == 0) {
            try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.symbol });
        } else {
            try self.checked.call_targets.put(self.allocator, expr, .{ .user_skip = .{ .symbol = f.symbol, .skip = skip } });
        }
        return f.ret;
    }

    fn callPreludeFunction(
        self: *Sema,
        expr: *const ast.Expr,
        name: []const u8,
        runtime_args: []const *ast.Expr,
    ) error{ Semantic, OutOfMemory }!Type {
        for (self.funcs.items) |*f| {
            if (std.mem.eql(u8, f.name, name)) {
                try self.checkArgs(expr.loc, f, runtime_args);
                try self.checked.call_targets.put(self.allocator, expr, .{ .static_method = f.symbol });
                return f.ret;
            }
        }
        return self.fail(expr.loc, "missing embedded std function '{s}'", .{name});
    }

    fn callPreludeMethod(
        self: *Sema,
        expr: *const ast.Expr,
        name: []const u8,
        receiver: *const ast.Expr,
        args: []const *ast.Expr,
    ) error{ Semantic, OutOfMemory }!Type {
        return self.callPreludeMethodSkip(expr, name, receiver, args, 0);
    }

    fn callPreludeMethodSkip(
        self: *Sema,
        expr: *const ast.Expr,
        name: []const u8,
        receiver: *const ast.Expr,
        raw_args: []const *ast.Expr,
        skip: usize,
    ) error{ Semantic, OutOfMemory }!Type {
        for (self.funcs.items) |*f| {
            if (std.mem.eql(u8, f.name, name)) {
                const runtime_args = try self.allocator.alloc(*ast.Expr, raw_args.len - skip + 1);
                runtime_args[0] = @constCast(receiver);
                for (raw_args[skip..], 0..) |arg, i| runtime_args[i + 1] = arg;
                try self.checkArgs(expr.loc, f, runtime_args);
                if (skip == 0) {
                    try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.symbol });
                } else {
                    try self.checked.call_targets.put(self.allocator, expr, .{ .user_skip = .{ .symbol = f.symbol, .skip = skip } });
                }
                return f.ret;
            }
        }
        return self.fail(expr.loc, "missing embedded std method '{s}'", .{name});
    }

    fn deinitEvalCtx(self: *Sema, ctx: *EvalCtx) void {
        for (ctx.scopes.items) |*s| {
            s.vars.deinit(self.allocator);
            s.defers.deinit(self.allocator);
        }
        ctx.scopes.deinit(self.allocator);
    }

    fn pushEvalScope(self: *Sema, ctx: *EvalCtx) error{OutOfMemory}!void {
        try ctx.scopes.append(self.allocator, .{});
    }

    fn popEvalScope(self: *Sema, ctx: *EvalCtx) void {
        var s = ctx.scopes.pop().?;
        s.vars.deinit(self.allocator);
        s.defers.deinit(self.allocator);
    }

    fn defineEvalVar(self: *Sema, ctx: *EvalCtx, name: []const u8, value: ConstVal, is_const: bool) error{OutOfMemory}!void {
        if (ctx.scopes.items.len == 0) try self.pushEvalScope(ctx);
        try ctx.scopes.items[ctx.scopes.items.len - 1].vars.put(self.allocator, name, .{ .value = value, .is_const = is_const });
    }

    fn coerceComptimeConst(self: *Sema, val: ConstVal, ty: Type, loc: ast.Loc) error{ Semantic, OutOfMemory }!ast.ComptimeConst {
        switch (ty) {
            .int => |it| {
                const v = switch (val) {
                    .int => |x| x,
                    else => return self.fail(loc, "comptime value is not an integer", .{}),
                };
                if (!comptimeIntFits(v, it)) {
                    const d = try self.typeDesc(ty);
                    return self.fail(loc, "comptime integer value {d} is out of range for type '{s}'", .{ v, d });
                }
                const text = try std.fmt.allocPrint(self.allocator, "{d}", .{v});
                return .{ .text = text, .ty = try comptimeTypeName(self.allocator, ty) };
            },
            .bool_t => {
                const b = switch (val) {
                    .bool_t => |x| x,
                    else => return self.fail(loc, "comptime value is not a bool", .{}),
                };
                return .{ .text = if (b) "true" else "false", .ty = "bool" };
            },
            .float => {
                const f: f64 = switch (val) {
                    .float => |x| x,
                    .int => |x| @floatFromInt(x),
                    else => return self.fail(loc, "comptime value is not a number", .{}),
                };
                const text = try std.fmt.allocPrint(self.allocator, "{d}", .{f});
                return .{ .text = text, .ty = try comptimeTypeName(self.allocator, ty) };
            },
            .str => {
                const s = switch (val) {
                    .str => |x| x,
                    else => return self.fail(loc, "comptime value is not a string", .{}),
                };
                return .{ .text = s, .ty = "str" };
            },
            .enum_t => |e| {
                const ev = switch (val) {
                    .enum_val => |x| x,
                    else => return self.fail(loc, "comptime value is not an enum", .{}),
                };
                if (ev.info != e) {
                    const d = try self.typeDesc(ty);
                    return self.fail(loc, "comptime enum value does not match type '{s}'", .{d});
                }
                return .{ .text = ev.tag, .ty = enumDisplayName(e) };
            },
            else => {
                const d = try self.typeDesc(ty);
                return self.fail(loc, "type '{s}' cannot be used for a comptime value", .{d});
            },
        }
    }

    fn evalComptimeExpr(self: *Sema, ctx: *EvalCtx, expr: *const ast.Expr) error{ Semantic, OutOfMemory }!ConstVal {
        switch (expr.kind) {
            .int_lit => |raw| {
                const v = parseComptimeIntText(raw) catch return self.fail(expr.loc, "invalid integer literal in comptime expression", .{});
                return .{ .int = v };
            },
            .float_lit => |raw| {
                var buf: std.ArrayList(u8) = .empty;
                for (raw) |c| {
                    if (c != '_') try buf.append(self.allocator, c);
                }
                const text = try buf.toOwnedSlice(self.allocator);
                const f = std.fmt.parseFloat(f64, text) catch return self.fail(expr.loc, "invalid float literal in comptime expression", .{});
                return .{ .float = f };
            },
            .bool_lit => |b| return .{ .bool_t = b },
            .string_lit => |raw| {
                const decoded = lexer.decodeString(self.allocator, raw) catch return self.fail(expr.loc, "invalid string literal in comptime expression", .{});
                return .{ .str = decoded };
            },
            .ident => |name| {
                if (findEvalVar(ctx, name)) |v| return v.value;
                if (try self.lookupVar(name)) |vi| {
                    if (vi.const_val) |cv| return cv;
                }
                return self.fail(expr.loc, "identifier '{s}' is not a compile-time constant", .{name});
            },
            .comptime_expr => |inner| return self.evalComptimeExpr(ctx, inner),
            .comptime_const => |c| {
                if (std.mem.eql(u8, c.ty, "str")) return .{ .str = c.text };
                const ty = self.lookupTypeByName(c.ty) orelse return self.fail(expr.loc, "unknown type '{s}'", .{c.ty});
                return switch (ty) {
                    .int => blk: {
                        const v = parseComptimeIntText(c.text) catch return self.fail(expr.loc, "invalid comptime integer constant", .{});
                        break :blk .{ .int = v };
                    },
                    .bool_t => .{ .bool_t = std.mem.eql(u8, c.text, "true") },
                    .float => blk: {
                        const f = std.fmt.parseFloat(f64, c.text) catch return self.fail(expr.loc, "invalid comptime float constant", .{});
                        break :blk .{ .float = f };
                    },
                    .enum_t => |e| blk: {
                        const idx = enumFieldIndex(e, c.text) orelse {
                            return self.fail(expr.loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(e), c.text });
                        };
                        break :blk .{ .enum_val = .{ .info = e, .tag = e.fields[idx].name, .value = e.fields[idx].value } };
                    },
                    else => return self.fail(expr.loc, "type '{s}' cannot be used in a comptime expression", .{c.ty}),
                };
            },
            .enum_lit => |tag| {
                var found_enum: ?*const EnumInfo = null;
                var found_count: usize = 0;
                for (self.enum_infos.items) |ei| {
                    if (enumFieldIndex(ei, tag) != null) {
                        found_enum = ei;
                        found_count += 1;
                    }
                }
                var found_union: ?*const UnionInfo = null;
                for (self.union_infos.items) |ui| {
                    if (!ui.is_tagged) continue;
                    if (unionFieldIndex(ui, tag)) |idx| {
                        if (ui.fields[idx].ty == null) {
                            found_union = ui;
                            found_count += 1;
                        }
                    }
                }
                if (found_count == 1) {
                    if (found_enum) |ei| {
                        const idx = enumFieldIndex(ei, tag).?;
                        return .{ .enum_val = .{ .info = ei, .tag = ei.fields[idx].name, .value = ei.fields[idx].value } };
                    }
                    if (found_union) |ui| {
                        return .{ .union_val = .{ .info = ui, .tag = tag, .payload = null } };
                    }
                }
                if (found_count > 1) return self.fail(expr.loc, "ambiguous enum or union tag '.{s}' in comptime expression", .{tag});
                return self.fail(expr.loc, "expected enum or error set type for '.{s}' literal", .{tag});
            },
            .unary => |u| {
                const v = try self.evalComptimeExpr(ctx, u.operand);
                switch (u.op) {
                    .neg => switch (v) {
                        .int => |x| {
                            const r = @subWithOverflow(@as(i128, 0), x);
                            if (r[1] != 0) return self.fail(expr.loc, "integer overflow in comptime expression", .{});
                            return .{ .int = r[0] };
                        },
                        .float => |x| return .{ .float = -x },
                        else => return self.fail(expr.loc, "comptime unary '-' requires a numeric operand", .{}),
                    },
                    .not => switch (v) {
                        .bool_t => |b| return .{ .bool_t = !b },
                        else => return self.fail(expr.loc, "comptime unary '!' requires a bool operand", .{}),
                    },
                    .bit_not => switch (v) {
                        .int => |x| return .{ .int = ~x },
                        else => return self.fail(expr.loc, "comptime unary '~' requires an integer operand", .{}),
                    },
                    else => return self.fail(expr.loc, "unsupported unary operator in comptime expression", .{}),
                }
            },
            .binary => |b| {
                if (b.op == .and_op or b.op == .or_op) {
                    const lv = try self.evalComptimeExpr(ctx, b.lhs);
                    const lb = switch (lv) {
                        .bool_t => |x| x,
                        else => return self.fail(expr.loc, "comptime logical operator requires bool operands", .{}),
                    };
                    if (b.op == .and_op and !lb) return .{ .bool_t = false };
                    if (b.op == .or_op and lb) return .{ .bool_t = true };
                    const rv = try self.evalComptimeExpr(ctx, b.rhs);
                    const rb = switch (rv) {
                        .bool_t => |x| x,
                        else => return self.fail(expr.loc, "comptime logical operator requires bool operands", .{}),
                    };
                    return .{ .bool_t = rb };
                }
                const lv = try self.evalComptimeExpr(ctx, b.lhs);
                const rv = try self.evalComptimeExpr(ctx, b.rhs);
                return self.applyComptimeBinary(lv, rv, b.op, expr.loc);
            },
            .composite => |comp| {
                if (comp.type_name) |tn| {
                    if (self.lookupTypeByName(tn) orelse self.types.get(tn)) |bt| {
                        if (bt == .union_t) {
                            const ui = bt.union_t;
                            if (comp.entries.len != 1) return self.fail(expr.loc, "union literal must initialize exactly one field", .{});
                            const entry = comp.entries[0];
                            const nm = entry.name orelse return self.fail(entry.loc, "union literal must initialize exactly one field", .{});
                            const idx = unionFieldIndex(ui, nm) orelse return self.fail(entry.loc, "union literal has no variant '{s}'", .{nm});
                            const fi = ui.fields[idx];
                            var payload: ?*const ConstVal = null;
                            if (fi.ty != null) {
                                const ve = entry.value orelse return self.fail(entry.loc, "payload variant '{s}' requires a value", .{nm});
                                const pv = try self.allocator.create(ConstVal);
                                pv.* = try self.evalComptimeExpr(ctx, ve);
                                payload = pv;
                            } else if (entry.value != null) {
                                return self.fail(entry.loc, "unit variant '{s}' does not accept a payload value", .{nm});
                            }
                            return .{ .union_val = .{ .info = ui, .tag = fi.name, .payload = payload } };
                        }
                    }
                }
                var vals: std.ArrayList(ConstVal) = .empty;
                for (comp.entries) |entry| {
                    const ve = entry.value orelse return self.fail(entry.loc, "comptime composite entry requires a value", .{});
                    try vals.append(self.allocator, try self.evalComptimeExpr(ctx, ve));
                }
                var has_named = false;
                var has_unnamed = false;
                for (comp.entries) |entry| {
                    if (entry.name == null) has_unnamed = true else has_named = true;
                }
                if (has_named and has_unnamed) {
                    return self.fail(expr.loc, "comptime composite literal cannot mix named and positional entries", .{});
                }
                if (has_named) {
                    var fields = try self.allocator.alloc(StructConstField, comp.entries.len);
                    for (comp.entries, 0..) |entry, i| {
                        fields[i] = .{ .name = entry.name.?, .value = vals.items[i] };
                    }
                    return .{ .struct_val = fields };
                }
                return .{ .array = try vals.toOwnedSlice(self.allocator) };
            },
            .tuple_lit => |tl| {
                var vals = try self.allocator.alloc(ConstVal, tl.elems.len);
                for (tl.elems, 0..) |e, i| {
                    vals[i] = try self.evalComptimeExpr(ctx, e);
                }
                return .{ .array = vals };
            },
            .field => |f| {
                if (f.base.kind == .ident) {
                    const bname = f.base.kind.ident;
                    if ((try self.lookupVar(bname)) == null) {
                        if (self.types.get(bname) orelse self.lookupTypeByName(bname)) |bt| {
                            if (bt == .enum_t) {
                                const ei = bt.enum_t;
                                const idx = enumFieldIndex(ei, f.name) orelse return self.fail(expr.loc, "enum '{s}' has no field '{s}'", .{ enumDisplayName(ei), f.name });
                                return .{ .enum_val = .{ .info = ei, .tag = ei.fields[idx].name, .value = ei.fields[idx].value } };
                            }
                        }
                    }
                }
                const base = try self.evalComptimeExpr(ctx, f.base);
                if (base == .str and std.mem.eql(u8, f.name, "len")) {
                    return .{ .int = @intCast(base.str.len) };
                }
                if (base == .array) {
                    if (std.mem.eql(u8, f.name, "len")) return .{ .int = @intCast(base.array.len) };
                    const idx = parseComptimeIntText(f.name) catch {
                        return self.fail(expr.loc, "unsupported array field '{s}' in comptime expression", .{f.name});
                    };
                    if (idx < 0 or idx >= @as(i128, @intCast(base.array.len))) {
                        return self.fail(expr.loc, "comptime array field index out of bounds", .{});
                    }
                    return base.array[@intCast(idx)];
                }
                if (base == .struct_val) {
                    for (base.struct_val) |field| {
                        if (std.mem.eql(u8, field.name, f.name)) return field.value;
                    }
                    return self.fail(expr.loc, "unknown field '{s}' in comptime struct", .{f.name});
                }
                return self.fail(expr.loc, "unsupported field access in comptime expression", .{});
            },
            .index => |ix| {
                const base = try self.evalComptimeExpr(ctx, ix.base);
                if (base == .str) {
                    const idx_val = try self.evalComptimeExpr(ctx, ix.index);
                    const idx = switch (idx_val) {
                        .int => |x| x,
                        else => return self.fail(ix.index.loc, "comptime string index must be an integer", .{}),
                    };
                    if (idx < 0 or idx >= @as(i128, @intCast(base.str.len))) {
                        return self.fail(expr.loc, "comptime string index out of bounds", .{});
                    }
                    return .{ .int = @intCast(base.str[@intCast(idx)]) };
                }
                if (base == .array) {
                    const idx_val = try self.evalComptimeExpr(ctx, ix.index);
                    const idx = switch (idx_val) {
                        .int => |x| x,
                        else => return self.fail(ix.index.loc, "comptime array index must be an integer", .{}),
                    };
                    if (idx < 0 or idx >= @as(i128, @intCast(base.array.len))) {
                        return self.fail(expr.loc, "comptime array index out of bounds", .{});
                    }
                    return base.array[@intCast(idx)];
                }
                return self.fail(expr.loc, "unsupported index expression in comptime context", .{});
            },
            .call => |c| return self.evalComptimeCall(ctx, c.callee, c.args, expr.loc),
            .method_call => |mc| {
                if (mc.receiver.kind == .ident) {
                    const key = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ mc.receiver.kind.ident, mc.name });
                    if (self.comptime_funcs.contains(key) or self.generic_static_methods.contains(key)) {
                        return self.evalComptimeCall(ctx, key, mc.args, expr.loc);
                    }
                }
                if (mc.receiver.kind == .field) {
                    const rf = mc.receiver.kind.field;
                    if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "string")) {
                        if (std.mem.eql(u8, mc.name, "trim")) {
                            if (mc.args.len != 1) return self.fail(expr.loc, "'std.string.trim' expects 1 argument, found {d}", .{mc.args.len});
                            const v = try self.evalComptimeExpr(ctx, mc.args[0]);
                            const s = switch (v) {
                                .str => |x| x,
                                else => return self.fail(mc.args[0].loc, "'std.string.trim' expects string arguments in comptime expression", .{}),
                            };
                            var start: usize = 0;
                            var end: usize = s.len;
                            while (start < end and (s[start] == ' ' or s[start] == '\t' or s[start] == '\n' or s[start] == '\r')) start += 1;
                            while (end > start and (s[end - 1] == ' ' or s[end - 1] == '\t' or s[end - 1] == '\n' or s[end - 1] == '\r')) end -= 1;
                            return .{ .str = s[start..end] };
                        }
                        if (std.mem.eql(u8, mc.name, "eql") or std.mem.eql(u8, mc.name, "startsWith") or std.mem.eql(u8, mc.name, "endsWith") or std.mem.eql(u8, mc.name, "contains")) {
                            if (mc.args.len != 2) return self.fail(expr.loc, "'std.string.{s}' expects 2 arguments, found {d}", .{ mc.name, mc.args.len });
                            const av = try self.evalComptimeExpr(ctx, mc.args[0]);
                            const bv = try self.evalComptimeExpr(ctx, mc.args[1]);
                            const a = switch (av) {
                                .str => |x| x,
                                else => return self.fail(mc.args[0].loc, "'std.string.{s}' expects string arguments in comptime expression", .{mc.name}),
                            };
                            const b = switch (bv) {
                                .str => |x| x,
                                else => return self.fail(mc.args[1].loc, "'std.string.{s}' expects string arguments in comptime expression", .{mc.name}),
                            };
                            if (std.mem.eql(u8, mc.name, "eql")) return .{ .bool_t = std.mem.eql(u8, a, b) };
                            if (std.mem.eql(u8, mc.name, "startsWith")) return .{ .bool_t = std.mem.startsWith(u8, a, b) };
                            if (std.mem.eql(u8, mc.name, "endsWith")) return .{ .bool_t = std.mem.endsWith(u8, a, b) };
                            return .{ .bool_t = std.mem.indexOf(u8, a, b) != null };
                        }
                    }
                    if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "iter")) {
                        if (std.mem.eql(u8, mc.name, "count")) {
                            if (mc.args.len != 1) return self.fail(expr.loc, "'std.iter.count' expects 1 argument, found {d}", .{mc.args.len});
                            if (mc.args[0].kind == .range) {
                                const r = mc.args[0].kind.range;
                                const se = r.start orelse return self.fail(mc.args[0].loc, "comptime range requires start", .{});
                                const ee = r.end orelse return self.fail(mc.args[0].loc, "comptime range requires end", .{});
                                const sv = try self.evalComptimeExpr(ctx, se);
                                const ev = try self.evalComptimeExpr(ctx, ee);
                                const s = switch (sv) {
                                    .int => |x| x,
                                    else => return self.fail(se.loc, "comptime range bounds must be integers", .{}),
                                };
                                const e = switch (ev) {
                                    .int => |x| x,
                                    else => return self.fail(ee.loc, "comptime range bounds must be integers", .{}),
                                };
                                const len: i128 = if (e > s) e - s else 0;
                                return .{ .int = len };
                            }
                            const v = try self.evalComptimeExpr(ctx, mc.args[0]);
                            const len: usize = switch (v) {
                                .str => |x| x.len,
                                .array => |x| x.len,
                                else => return self.fail(mc.args[0].loc, "'std.iter.count' expects string or array argument in comptime expression", .{}),
                            };
                            return .{ .int = @intCast(len) };
                        }
                        if (std.mem.eql(u8, mc.name, "any") or std.mem.eql(u8, mc.name, "all") or std.mem.eql(u8, mc.name, "fold")) {
                            const is_fold = std.mem.eql(u8, mc.name, "fold");
                            const need: usize = if (is_fold) 3 else 2;
                            if (mc.args.len != need) return self.fail(expr.loc, "'std.iter.{s}' expects {d} arguments, found {d}", .{ mc.name, need, mc.args.len });
                            var elems: []const ConstVal = &.{};
                            var str_elems: std.ArrayList(ConstVal) = .empty;
                            if (mc.args[0].kind == .range) {
                                const r = mc.args[0].kind.range;
                                const se = r.start orelse return self.fail(mc.args[0].loc, "comptime range requires start", .{});
                                const ee = r.end orelse return self.fail(mc.args[0].loc, "comptime range requires end", .{});
                                const sv = try self.evalComptimeExpr(ctx, se);
                                const ev = try self.evalComptimeExpr(ctx, ee);
                                const s = switch (sv) {
                                    .int => |x| x,
                                    else => return self.fail(se.loc, "comptime range bounds must be integers", .{}),
                                };
                                const e = switch (ev) {
                                    .int => |x| x,
                                    else => return self.fail(ee.loc, "comptime range bounds must be integers", .{}),
                                };
                                var i = s;
                                while (i < e) : (i += 1) {
                                    try str_elems.append(self.allocator, .{ .int = i });
                                }
                                elems = str_elems.items;
                            } else {
                                const srcv = try self.evalComptimeExpr(ctx, mc.args[0]);
                                switch (srcv) {
                                    .array => |x| elems = x,
                                    .str => |x| {
                                        for (x) |ch| try str_elems.append(self.allocator, .{ .int = ch });
                                        elems = str_elems.items;
                                    },
                                    else => return self.fail(mc.args[0].loc, "'std.iter.{s}' expects string or array argument in comptime expression", .{mc.name}),
                                }
                            }
                            var acc: ConstVal = .void_val;
                            if (is_fold) acc = try self.evalComptimeExpr(ctx, mc.args[1]);
                            const fn_expr = if (is_fold) mc.args[2] else mc.args[1];
                            const fn_name = switch (fn_expr.kind) {
                                .ident => |n| n,
                                else => return self.fail(fn_expr.loc, "'std.iter.{s}' requires a named function in comptime expression", .{mc.name}),
                            };
                            if (is_fold) {
                                for (elems) |el| {
                                    const vals = [_]ConstVal{ acc, el };
                                    acc = try self.evalComptimeNamedFunc(ctx, fn_name, &vals, expr.loc);
                                }
                                return acc;
                            }
                            const is_any = std.mem.eql(u8, mc.name, "any");
                            for (elems) |el| {
                                const vals = [_]ConstVal{el};
                                const r = try self.evalComptimeNamedFunc(ctx, fn_name, &vals, expr.loc);
                                const b = switch (r) {
                                    .bool_t => |x| x,
                                    else => return self.fail(expr.loc, "'std.iter.{s}' predicate must return bool in comptime expression", .{mc.name}),
                                };
                                if (is_any and b) return .{ .bool_t = true };
                                if (!is_any and !b) return .{ .bool_t = false };
                            }
                            return .{ .bool_t = !is_any };
                        }
                    }
                }
                return self.fail(expr.loc, "unsupported method call in comptime expression", .{});
            },
            .switch_expr => |sw| {
                const sv = try self.evalComptimeExpr(ctx, sw.scrutinee);
                if (sv != .int and sv != .enum_val and sv != .union_val) {
                    return self.fail(sw.scrutinee.loc, "comptime switch requires an integer, enum, or union scrutinee", .{});
                }
                for (sw.prongs) |p| {
                    var matched = false;
                    var capture_val: ConstVal = sv;
                    switch (p.pattern) {
                        .else_pattern => matched = true,
                        .int_lit => |raw| {
                            const v = parseComptimeIntText(raw) catch return self.fail(p.loc, "invalid integer pattern in comptime switch", .{});
                            if (sv != .int) return self.fail(p.loc, "comptime switch integer pattern requires an integer scrutinee", .{});
                            matched = sv.int == v;
                        },
                        .int_range => |r| {
                            const lo = parseComptimeIntText(r.start) catch return self.fail(p.loc, "invalid range pattern in comptime switch", .{});
                            const hi = parseComptimeIntText(r.end) catch return self.fail(p.loc, "invalid range pattern in comptime switch", .{});
                            if (sv != .int) return self.fail(p.loc, "comptime switch range pattern requires an integer scrutinee", .{});
                            matched = sv.int >= lo and sv.int <= hi;
                        },
                        .tag => |tag| switch (sv) {
                            .enum_val => |ev| {
                                matched = std.mem.eql(u8, ev.tag, tag);
                            },
                            .union_val => |uv| {
                                matched = std.mem.eql(u8, uv.tag, tag);
                                capture_val = if (uv.payload) |pl| pl.* else .void_val;
                            },
                            else => return self.fail(p.loc, "comptime switch tag pattern requires an enum or union scrutinee", .{}),
                        },
                    }
                    if (!matched) continue;
                    try self.pushEvalScope(ctx);
                    defer self.popEvalScope(ctx);
                    if (p.capture) |name| {
                        if (!std.mem.eql(u8, name, "_")) {
                            try self.defineEvalVar(ctx, name, capture_val, true);
                        }
                    }
                    return switch (p.body) {
                        .expr => |e| self.evalComptimeExpr(ctx, e),
                        .block => |b| blk: {
                            const flow = try self.evalComptimeBlock(ctx, b);
                            break :blk switch (flow) {
                                .normal => |v| v,
                                else => return self.fail(p.loc, "comptime switch block cannot return or branch", .{}),
                            };
                        },
                        .return_stmt => return self.fail(p.loc, "comptime switch return prongs are not supported", .{}),
                        .unreachable_prong => return self.fail(p.loc, "unreachable is not allowed in comptime context", .{}),
                    };
                }
                return self.fail(sw.scrutinee.loc, "comptime switch has no matching branch", .{});
            },
            else => return self.fail(expr.loc, "unsupported expression in comptime context", .{}),
        }
    }

    fn applyComptimeBinary(self: *Sema, lhs: ConstVal, rhs: ConstVal, op: ast.BinaryOp, loc: ast.Loc) error{ Semantic, OutOfMemory }!ConstVal {
        if (lhs == .str and rhs == .str) {
            switch (op) {
                .eq => return .{ .bool_t = std.mem.eql(u8, lhs.str, rhs.str) },
                .ne => return .{ .bool_t = !std.mem.eql(u8, lhs.str, rhs.str) },
                else => return self.fail(loc, "unsupported string operator in comptime expression", .{}),
            }
        }
        if (lhs == .enum_val and rhs == .enum_val) {
            if (lhs.enum_val.info != rhs.enum_val.info) {
                return self.fail(loc, "cannot compare enum values of different types", .{});
            }
            switch (op) {
                .eq => return .{ .bool_t = lhs.enum_val.value == rhs.enum_val.value },
                .ne => return .{ .bool_t = lhs.enum_val.value != rhs.enum_val.value },
                else => return self.fail(loc, "enum values do not support ordered comparison", .{}),
            }
        }
        if (lhs == .bool_t and rhs == .bool_t) {
            switch (op) {
                .eq => return .{ .bool_t = lhs.bool_t == rhs.bool_t },
                .ne => return .{ .bool_t = lhs.bool_t != rhs.bool_t },
                else => return self.fail(loc, "comptime operator requires numeric operands", .{}),
            }
        }
        if ((lhs == .int or lhs == .float) and (rhs == .int or rhs == .float)) {
            if (lhs == .int and rhs == .int) {
                const a = lhs.int;
                const b = rhs.int;
                switch (op) {
                    .add => {
                        const r = @addWithOverflow(a, b);
                        if (r[1] != 0) return self.fail(loc, "integer overflow in comptime expression", .{});
                        return .{ .int = r[0] };
                    },
                    .sub => {
                        const r = @subWithOverflow(a, b);
                        if (r[1] != 0) return self.fail(loc, "integer overflow in comptime expression", .{});
                        return .{ .int = r[0] };
                    },
                    .mul => {
                        const r = @mulWithOverflow(a, b);
                        if (r[1] != 0) return self.fail(loc, "integer overflow in comptime expression", .{});
                        return .{ .int = r[0] };
                    },
                    .div => {
                        if (b == 0) return self.fail(loc, "division by zero in comptime expression", .{});
                        if (a == std.math.minInt(i128) and b == -1) return self.fail(loc, "integer overflow in comptime expression", .{});
                        return .{ .int = @divTrunc(a, b) };
                    },
                    .mod => {
                        if (b == 0) return self.fail(loc, "division by zero in comptime expression", .{});
                        if (a == std.math.minInt(i128) and b == -1) return .{ .int = 0 };
                        return .{ .int = @rem(a, b) };
                    },
                    .eq => return .{ .bool_t = a == b },
                    .ne => return .{ .bool_t = a != b },
                    .lt => return .{ .bool_t = a < b },
                    .le => return .{ .bool_t = a <= b },
                    .gt => return .{ .bool_t = a > b },
                    .ge => return .{ .bool_t = a >= b },
                    .bit_and => return .{ .int = a & b },
                    .bit_or => return .{ .int = a | b },
                    .bit_xor => return .{ .int = a ^ b },
                    .shl => {
                        if (b < 0 or b >= 128) return self.fail(loc, "shift amount out of range", .{});
                        const sh: u7 = @intCast(b);
                        const ua: u128 = @bitCast(a);
                        return .{ .int = @bitCast(ua << sh) };
                    },
                    .shr => {
                        if (b < 0 or b >= 128) return self.fail(loc, "shift amount out of range", .{});
                        const sh: u7 = @intCast(b);
                        return .{ .int = a >> sh };
                    },
                    else => return self.fail(loc, "unsupported binary operator in comptime expression", .{}),
                }
            }
            const fa: f64 = if (lhs == .float) lhs.float else @floatFromInt(lhs.int);
            const fb: f64 = if (rhs == .float) rhs.float else @floatFromInt(rhs.int);
            switch (op) {
                .add => return .{ .float = fa + fb },
                .sub => return .{ .float = fa - fb },
                .mul => return .{ .float = fa * fb },
                .div => {
                    if (fb == 0) return self.fail(loc, "division by zero in comptime expression", .{});
                    return .{ .float = fa / fb };
                },
                .mod => return self.fail(loc, "'%' requires integer operands in comptime expression", .{}),
                .eq => return .{ .bool_t = fa == fb },
                .ne => return .{ .bool_t = fa != fb },
                .lt => return .{ .bool_t = fa < fb },
                .le => return .{ .bool_t = fa <= fb },
                .gt => return .{ .bool_t = fa > fb },
                .ge => return .{ .bool_t = fa >= fb },
                else => return self.fail(loc, "unsupported binary operator in comptime expression", .{}),
            }
        }
        return self.fail(loc, "comptime operator requires numeric operands", .{});
    }

    fn evalComptimeCall(self: *Sema, ctx: *EvalCtx, name: []const u8, arg_exprs: []const *ast.Expr, loc: ast.Loc) error{ Semantic, OutOfMemory }!ConstVal {
        if (self.comptime_funcs.get(name)) |cf| {
            if (!self.isVisible(cf.file_id, cf.is_pub)) {
                return self.fail(loc, "function '{s}' is private to its file", .{name});
            }
            var vals: std.ArrayList(ConstVal) = .empty;
            for (arg_exprs) |arg| {
                try vals.append(self.allocator, try self.evalComptimeExpr(ctx, arg));
            }
            return self.evalComptimeFunction(ctx, cf.ast, vals.items, loc);
        }
        for (self.funcs.items, 0..) |f, i| {
            if (i >= self.func_asts.items.len) break;
            if (!std.mem.eql(u8, f.name, name)) continue;
            if (f.is_method) continue;
            if (!self.isVisible(f.file_id, f.is_pub)) continue;
            var vals: std.ArrayList(ConstVal) = .empty;
            for (arg_exprs) |arg| {
                try vals.append(self.allocator, try self.evalComptimeExpr(ctx, arg));
            }
            return self.evalComptimeFunction(ctx, self.func_asts.items[i], vals.items, loc);
        }
        for (self.generic_funcs.items) |g| {
            if (!std.mem.eql(u8, g.name, name)) continue;
            if (!self.isVisible(g.file_id, g.is_pub)) {
                return self.fail(loc, "function '{s}' is private to its file", .{name});
            }
            if (arg_exprs.len != g.ast.params.len) {
                return self.fail(loc, "generic function '{s}' expects {d} argument(s), found {d}", .{ g.name, g.ast.params.len, arg_exprs.len });
            }
            var vals = try self.allocator.alloc(ConstVal, arg_exprs.len);
            for (arg_exprs, 0..) |arg, ai| {
                if (ai < g.type_params.len and g.type_params[ai].kind == .type_param) {
                    const tname = switch (arg.kind) {
                        .ident => |n| n,
                        else => return self.fail(arg.loc, "type argument must be a named type", .{}),
                    };
                    _ = self.lookupTypeByName(tname) orelse return self.fail(arg.loc, "unknown type '{s}'", .{tname});
                    if (!self.typeVisible(tname)) return self.fail(arg.loc, "type '{s}' is private to its file", .{tname});
                    vals[ai] = .void_val;
                } else {
                    vals[ai] = try self.evalComptimeExpr(ctx, arg);
                }
            }
            return self.evalComptimeFunction(ctx, g.ast, vals, loc);
        }
        return self.fail(loc, "undefined comptime function '{s}'", .{name});
    }

    fn evalComptimeNamedFunc(self: *Sema, ctx: *EvalCtx, name: []const u8, args: []const ConstVal, loc: ast.Loc) error{ Semantic, OutOfMemory }!ConstVal {
        if (self.comptime_funcs.get(name)) |cf| {
            return self.evalComptimeFunction(ctx, cf.ast, args, loc);
        }
        for (self.funcs.items, 0..) |f, i| {
            if (i >= self.func_asts.items.len) break;
            if (!std.mem.eql(u8, f.name, name)) continue;
            if (f.is_method) continue;
            if (!self.isVisible(f.file_id, f.is_pub)) continue;
            return self.evalComptimeFunction(ctx, self.func_asts.items[i], args, loc);
        }
        return self.fail(loc, "undefined comptime function '{s}'", .{name});
    }

    fn evalComptimeFunction(self: *Sema, ctx: *EvalCtx, func: *const ast.Func, args: []const ConstVal, loc: ast.Loc) error{ Semantic, OutOfMemory }!ConstVal {
        if (ctx.depth >= 128) return self.fail(loc, "comptime recursion limit exceeded", .{});
        if (args.len != func.params.len) {
            return self.fail(loc, "function '{s}' expects {d} argument(s), found {d}", .{ func.name, func.params.len, args.len });
        }
        try self.pushEvalScope(ctx);
        defer self.popEvalScope(ctx);
        for (func.params, 0..) |p, i| {
            try self.defineEvalVar(ctx, p.name, args[i], true);
        }
        ctx.depth += 1;
        defer ctx.depth -= 1;
        const flow = try self.evalComptimeBlock(ctx, func.body);
        return switch (flow) {
            .ret => |v| v,
            .normal => |v| v,
            .brk, .cont => return self.fail(loc, "break/continue outside loop in comptime function", .{}),
        };
    }

    fn evalComptimeSwitchFlow(self: *Sema, ctx: *EvalCtx, sw: anytype) error{ Semantic, OutOfMemory }!EvalFlow {
        const sv = try self.evalComptimeExpr(ctx, sw.scrutinee);
        if (sv != .int and sv != .enum_val and sv != .union_val) {
            return self.fail(sw.scrutinee.loc, "comptime switch requires an integer, enum, or union scrutinee", .{});
        }
        for (sw.prongs) |p| {
            var matched = false;
            var capture_val: ConstVal = sv;
            switch (p.pattern) {
                .else_pattern => matched = true,
                .int_lit => |raw| {
                    const v = parseComptimeIntText(raw) catch return self.fail(p.loc, "invalid integer pattern in comptime switch", .{});
                    if (sv != .int) return self.fail(p.loc, "comptime switch integer pattern requires an integer scrutinee", .{});
                    matched = sv.int == v;
                },
                .int_range => |r| {
                    const lo = parseComptimeIntText(r.start) catch return self.fail(p.loc, "invalid range pattern in comptime switch", .{});
                    const hi = parseComptimeIntText(r.end) catch return self.fail(p.loc, "invalid range pattern in comptime switch", .{});
                    if (sv != .int) return self.fail(p.loc, "comptime switch range pattern requires an integer scrutinee", .{});
                    matched = sv.int >= lo and sv.int <= hi;
                },
                .tag => |tag| switch (sv) {
                    .enum_val => |ev| matched = std.mem.eql(u8, ev.tag, tag),
                    .union_val => |uv| {
                        matched = std.mem.eql(u8, uv.tag, tag);
                        capture_val = if (uv.payload) |pl| pl.* else .void_val;
                    },
                    else => return self.fail(p.loc, "comptime switch tag pattern requires an enum or union scrutinee", .{}),
                },
            }
            if (!matched) continue;
            try self.pushEvalScope(ctx);
            defer self.popEvalScope(ctx);
            if (p.capture) |name| {
                if (!std.mem.eql(u8, name, "_")) try self.defineEvalVar(ctx, name, capture_val, true);
            }
            return switch (p.body) {
                .expr => |e| blk: {
                    const v = try self.evalComptimeExpr(ctx, e);
                    break :blk .{ .normal = v };
                },
                .block => |b| self.evalComptimeBlock(ctx, b),
                .return_stmt => |maybe| blk: {
                    const v: ConstVal = if (maybe) |e| try self.evalComptimeExpr(ctx, e) else .void_val;
                    break :blk .{ .ret = v };
                },
                .unreachable_prong => return self.fail(p.loc, "unreachable is not allowed in comptime context", .{}),
            };
        }
        return self.fail(sw.scrutinee.loc, "comptime switch has no matching branch", .{});
    }

    fn evalComptimeBlock(self: *Sema, ctx: *EvalCtx, block: *const ast.Block) error{ Semantic, OutOfMemory }!EvalFlow {
        try self.pushEvalScope(ctx);
        defer self.popEvalScope(ctx);
        var result: EvalFlow = .{ .normal = .void_val };
        for (block.stmts) |*stmt| {
            const flow = try self.evalComptimeStmt(ctx, stmt);
            switch (flow) {
                .normal => {},
                else => {
                    result = flow;
                    break;
                },
            }
        }
        const scope = &ctx.scopes.items[ctx.scopes.items.len - 1];
        var di = scope.defers.items.len;
        while (di > 0) {
            di -= 1;
            _ = try self.evalComptimeExpr(ctx, scope.defers.items[di]);
        }
        return result;
    }

    fn evalComptimeStmt(self: *Sema, ctx: *EvalCtx, stmt: *const ast.Stmt) error{ Semantic, OutOfMemory }!EvalFlow {
        switch (stmt.kind) {
            .var_decl => |d| {
                const val = try self.evalComptimeExpr(ctx, d.init);
                try self.defineEvalVar(ctx, d.name, val, d.is_const);
                return .{ .normal = .void_val };
            },
            .return_stmt => |maybe| {
                const val: ConstVal = if (maybe) |e| try self.evalComptimeExpr(ctx, e) else .void_val;
                return .{ .ret = val };
            },
            .if_stmt => |is| {
                const c = try self.evalComptimeExpr(ctx, is.cond);
                const cb = switch (c) {
                    .bool_t => |x| x,
                    else => return self.fail(is.cond.loc, "comptime if condition must be bool", .{}),
                };
                if (cb) return self.evalComptimeBlock(ctx, is.then_block);
                if (is.else_branch) |eb| {
                    return switch (eb) {
                        .block => |b| self.evalComptimeBlock(ctx, b),
                        .if_stmt => |nested| self.evalComptimeStmt(ctx, nested),
                    };
                }
                return .{ .normal = .void_val };
            },
            .while_stmt => |w| {
                var iterations: usize = 0;
                while (true) {
                    iterations += 1;
                    if (iterations > 100000) return self.fail(stmt.loc, "comptime loop iteration limit exceeded", .{});
                    const c = try self.evalComptimeExpr(ctx, w.cond);
                    const cb = switch (c) {
                        .bool_t => |x| x,
                        else => return self.fail(w.cond.loc, "comptime while condition must be bool", .{}),
                    };
                    if (!cb) break;
                    const flow = try self.evalComptimeBlock(ctx, w.body);
                    switch (flow) {
                        .normal => {},
                        .cont => continue,
                        .brk => break,
                        .ret => return flow,
                    }
                }
                return .{ .normal = .void_val };
            },
            .block => |b| return self.evalComptimeBlock(ctx, b),
            .assign => |as| {
                const name = switch (as.target.kind) {
                    .ident => |n| n,
                    else => return self.fail(as.target.loc, "unsupported assignment target in comptime expression", .{}),
                };
                const var_ptr = findEvalVar(ctx, name) orelse return self.fail(stmt.loc, "undefined variable '{s}' in comptime expression", .{name});
                if (var_ptr.is_const) return self.fail(stmt.loc, "cannot assign to immutable variable '{s}' in comptime expression", .{name});
                const rhs = try self.evalComptimeExpr(ctx, as.value);
                var new_val = rhs;
                if (as.op != .assign) {
                    const bop: ast.BinaryOp = switch (as.op) {
                        .add => .add,
                        .sub => .sub,
                        .mul => .mul,
                        .div => .div,
                        .mod => .mod,
                        .bit_and => .bit_and,
                        .bit_or => .bit_or,
                        .bit_xor => .bit_xor,
                        .shl => .shl,
                        .shr => .shr,
                        .assign => unreachable,
                    };
                    new_val = try self.applyComptimeBinary(var_ptr.value, rhs, bop, stmt.loc);
                }
                var_ptr.value = new_val;
                return .{ .normal = .void_val };
            },
            .expr_stmt => |e| {
                if (e.kind == .switch_expr) {
                    const sw = switch (e.kind) {
                        .switch_expr => |x| x,
                        else => unreachable,
                    };
                    return self.evalComptimeSwitchFlow(ctx, sw);
                }
                _ = try self.evalComptimeExpr(ctx, e);
                return .{ .normal = .void_val };
            },
            .break_stmt => return .brk,
            .continue_stmt => return .cont,
            .unreachable_stmt => return self.fail(stmt.loc, "unreachable is not allowed in comptime context", .{}),
            .for_stmt => |fs| {
                if (fs.iterable.kind == .range) {
                    const r = fs.iterable.kind.range;
                    const start_expr = r.start orelse return self.fail(stmt.loc, "comptime range requires a start", .{});
                    const end_expr = r.end orelse return self.fail(stmt.loc, "comptime range requires an end", .{});
                    const start_val = try self.evalComptimeExpr(ctx, start_expr);
                    const end_val = try self.evalComptimeExpr(ctx, end_expr);
                    const start = switch (start_val) {
                        .int => |x| x,
                        else => return self.fail(stmt.loc, "comptime range bounds must be integers", .{}),
                    };
                    const end = switch (end_val) {
                        .int => |x| x,
                        else => return self.fail(stmt.loc, "comptime range bounds must be integers", .{}),
                    };
                    var i = start;
                    var index: i128 = 0;
                    while (i < end) : ({
                        i += 1;
                        index += 1;
                    }) {
                        if (index >= 100000) return self.fail(stmt.loc, "comptime loop iteration limit exceeded", .{});
                        {
                            try self.pushEvalScope(ctx);
                            defer self.popEvalScope(ctx);
                            try self.defineEvalVar(ctx, fs.item_name, .{ .int = i }, true);
                            if (fs.index_name) |index_name| {
                                try self.defineEvalVar(ctx, index_name, .{ .int = index }, true);
                            }
                            const flow = try self.evalComptimeBlock(ctx, fs.body);
                            switch (flow) {
                                .normal => {},
                                .cont => continue,
                                .brk => break,
                                .ret => return flow,
                            }
                        }
                    }
                    return .{ .normal = .void_val };
                }
                const iter_val = try self.evalComptimeExpr(ctx, fs.iterable);
                if (iter_val == .array) {
                    var index: i128 = 0;
                    while (index < @as(i128, @intCast(iter_val.array.len))) : (index += 1) {
                        if (index >= 100000) return self.fail(stmt.loc, "comptime loop iteration limit exceeded", .{});
                        {
                            try self.pushEvalScope(ctx);
                            defer self.popEvalScope(ctx);
                            try self.defineEvalVar(ctx, fs.item_name, iter_val.array[@intCast(index)], true);
                            if (fs.index_name) |index_name| {
                                try self.defineEvalVar(ctx, index_name, .{ .int = index }, true);
                            }
                            const flow = try self.evalComptimeBlock(ctx, fs.body);
                            switch (flow) {
                                .normal => {},
                                .cont => continue,
                                .brk => break,
                                .ret => return flow,
                            }
                        }
                    }
                    return .{ .normal = .void_val };
                }
                if (iter_val == .str) {
                    var index: i128 = 0;
                    for (iter_val.str) |byte| {
                        if (index >= 100000) return self.fail(stmt.loc, "comptime loop iteration limit exceeded", .{});
                        {
                            try self.pushEvalScope(ctx);
                            defer self.popEvalScope(ctx);
                            try self.defineEvalVar(ctx, fs.item_name, .{ .int = @intCast(byte) }, true);
                            if (fs.index_name) |index_name| {
                                try self.defineEvalVar(ctx, index_name, .{ .int = index }, true);
                            }
                            const flow = try self.evalComptimeBlock(ctx, fs.body);
                            switch (flow) {
                                .normal => {},
                                .cont => {
                                    index += 1;
                                    continue;
                                },
                                .brk => break,
                                .ret => return flow,
                            }
                        }
                        index += 1;
                    }
                    return .{ .normal = .void_val };
                }
                return self.fail(stmt.loc, "comptime for supports integer ranges, strings, and arrays only", .{});
            },
            .defer_stmt => |expr| {
                if (ctx.scopes.items.len == 0) try self.pushEvalScope(ctx);
                try ctx.scopes.items[ctx.scopes.items.len - 1].defers.append(self.allocator, expr);
                return .{ .normal = .void_val };
            },
        }
    }

    fn makeMonoSymbol(self: *Sema, base: []const u8) error{OutOfMemory}![]const u8 {
        while (true) {
            const candidate = try std.fmt.allocPrint(self.allocator, "{s}__mono_{d}", .{ base, self.next_mono_id });
            self.next_mono_id += 1;
            var taken = false;
            for (self.funcs.items) |f| {
                if (std.mem.eql(u8, f.symbol, candidate)) {
                    taken = true;
                    break;
                }
            }
            if (!taken) return candidate;
        }
    }

    fn makeFnLitSymbol(self: *Sema) error{OutOfMemory}![]const u8 {
        while (true) {
            const candidate = try std.fmt.allocPrint(self.allocator, "__klang.fnlit.{d}", .{self.next_fnlit_id});
            self.next_fnlit_id += 1;
            var taken = false;
            for (self.funcs.items) |f| {
                if (std.mem.eql(u8, f.symbol, candidate)) {
                    taken = true;
                    break;
                }
            }
            if (!taken) return candidate;
        }
    }

    const IfaceMethodMatch = struct {
        func: ?*const FuncInfo = null,
        assoc_conflict: bool = false,
    };

    fn findInterfaceMethodFunc(self: *Sema, m: InterfaceMethodInfo, concrete: Type, bindings: *std.StringHashMapUnmanaged(Type)) error{OutOfMemory}!IfaceMethodMatch {
        var assoc_conflict = false;
        for (self.funcs.items) |*f| {
            if (!std.mem.eql(u8, f.name, m.name)) continue;
            if (!self.isVisible(f.file_id, f.is_pub)) continue;
            if (f.params.len != m.params.len + 1) continue;
            if (!concreteReceiverMatches(m.recv_kind, concrete, f.params[0])) continue;
            var temp: std.StringHashMapUnmanaged(Type) = .empty;
            defer temp.deinit(self.allocator);
            if (!try unifyInterfaceType(self, m.ret, f.ret, concrete, &temp)) continue;
            var ok = true;
            for (m.params, 0..) |pt, pi| {
                if (!try unifyInterfaceType(self, pt, f.params[pi + 1], concrete, &temp)) {
                    ok = false;
                    break;
                }
            }
            if (ok) {
                var it = temp.iterator();
                while (it.next()) |e| {
                    if (bindings.get(e.key_ptr.*)) |existing| {
                        if (!existing.eql(e.value_ptr.*)) {
                            ok = false;
                            assoc_conflict = true;
                            break;
                        }
                    }
                }
                if (!ok) continue;
                it = temp.iterator();
                while (it.next()) |e| {
                    try bindings.put(self.allocator, e.key_ptr.*, e.value_ptr.*);
                }
                return .{ .func = f };
            }
        }
        return .{ .func = null, .assoc_conflict = assoc_conflict };
    }

    fn checkTypeSatisfiesInterface(self: *Sema, concrete: Type, iface: *const InterfaceInfo, loc: ast.Loc, concrete_name: []const u8) error{ Semantic, OutOfMemory }!void {
        var bindings: std.StringHashMapUnmanaged(Type) = .empty;
        defer bindings.deinit(self.allocator);
        for (iface.methods) |m| {
            const match = try self.findInterfaceMethodFunc(m, concrete, &bindings);
            if (match.func == null) {
                if (match.assoc_conflict) {
                    return self.fail(loc, "type '{s}' does not satisfy interface '{s}': associated type mismatch in method '{s}'", .{ concrete_name, iface.display_name orelse iface.name, m.name });
                }
                return self.fail(loc, "type '{s}' does not satisfy interface '{s}': missing or mismatched method '{s}'", .{ concrete_name, iface.display_name orelse iface.name, m.name });
            }
        }
    }

    fn checkMethodCall(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (receiver.kind == .ident and std.mem.eql(u8, receiver.kind.ident, "std") and std.mem.eql(u8, name, "assert")) {
            return self.checkStdAssert(expr, args);
        }
        if (receiver.kind == .generic_type_value) {
            const g = receiver.kind.generic_type_value;
            if (self.generic_interfaces.get(g.name)) |decl| {
                if (g.args.len != decl.type_params.len) {
                    return self.fail(receiver.loc, "generic interface '{s}' expects {d} type argument(s), found {d}", .{ g.name, decl.type_params.len, g.args.len });
                }
                const targs = try self.resolveGenericTypeArgs(decl.type_params, g.args, receiver.loc);
                const ity = try self.instantiateGenericInterface(g.name, targs, receiver.loc);
                if (std.mem.eql(u8, name, "from")) return self.checkInterfaceFrom(expr, ity.interface_t, args);
                return self.fail(expr.loc, "generic interface '{s}' has no static method '{s}' (supported: from)", .{ g.name, name });
            }
            if (self.generic_structs.get(g.name) != null) {
                return self.fail(expr.loc, "generic struct '{s}' has no static method '{s}'", .{ g.name, name });
            }
            if (g.args.len != 1) {
                return self.fail(receiver.loc, "'{s}' expects 1 type argument, found {d}", .{ g.name, g.args.len });
            }
            const elem = try self.resolveTypeCtx(g.args[0].*, false);
            if (std.mem.eql(u8, g.name, "std.sync.Channel")) {
                const chan_ty = try self.makeChannelType(elem, receiver.loc);
                if (std.mem.eql(u8, name, "init")) {
                    if (args.len > 1) {
                        return self.fail(expr.loc, "'std.sync.Channel.init' expects 0 or 1 arguments, found {d}", .{args.len});
                    }
                    if (args.len == 1) {
                        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
                        _ = try self.checkExprWith(args[0], usize_ty);
                    }
                    try self.checked.call_targets.put(self.allocator, expr, .{ .channel_init = elem });
                    return chan_ty;
                }
                return self.fail(expr.loc, "'std.sync.Channel' has no static method '{s}' (supported: init)", .{name});
            }
            if (std.mem.eql(u8, g.name, "std.sync.Atomic")) {
                const atomic_ty = try self.makeAtomicType(elem, receiver.loc);
                if (std.mem.eql(u8, name, "init")) {
                    if (args.len != 1) {
                        return self.fail(expr.loc, "'std.sync.Atomic.init' expects 1 argument, found {d}", .{args.len});
                    }
                    _ = try self.checkExprWith(args[0], elem);
                    try self.checked.call_targets.put(self.allocator, expr, .{ .atomic_init = elem });
                    return atomic_ty;
                }
                return self.fail(expr.loc, "'std.sync.Atomic' has no static method '{s}' (supported: init)", .{name});
            }
            if (std.mem.eql(u8, g.name, "std.ArrayListUnmanaged") or std.mem.eql(u8, g.name, "ArrayListUnmanaged")) {
                const list_ty = try self.makeArrayListUnmanagedType(elem);
                if (std.mem.eql(u8, name, "init")) {
                    if (args.len != 0) {
                        return self.fail(expr.loc, "'ArrayListUnmanaged.init' expects 0 arguments, found {d}", .{args.len});
                    }
                    try self.checked.call_targets.put(self.allocator, expr, .{ .array_list_unmanaged_init = elem });
                    return list_ty;
                }
                return self.fail(expr.loc, "unknown ArrayList method '{s}'", .{name});
            }
            const list_ty = try self.makeArrayListType(elem);
            if (std.mem.eql(u8, name, "init")) {
                if (args.len != 1) {
                    return self.fail(expr.loc, "'ArrayList.init' expects 1 argument, found {d}", .{args.len});
                }
                _ = try self.checkExprWith(args[0], .allocator);
                try self.checked.call_targets.put(self.allocator, expr, .{ .array_list_init = elem });
                return list_ty;
            }
            return self.fail(expr.loc, "unknown ArrayList method '{s}'", .{name});
        }
        if (receiver.kind == .field) {
            const rf = receiver.kind.field;
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "thread")) {
                if (std.mem.eql(u8, name, "spawn")) return self.checkThreadSpawn(expr, args);
                return self.fail(expr.loc, "std.thread has no method '{s}' (supported: spawn)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "task")) {
                if (std.mem.eql(u8, name, "spawn")) return self.checkTaskSpawn(expr, args);
                return self.fail(expr.loc, "std.task has no method '{s}' (supported: spawn)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "coroutine")) {
                if (std.mem.eql(u8, name, "start")) return self.checkCoroutineSpawn(expr, args);
                if (std.mem.eql(u8, name, "yield")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.coroutine.yield' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .coroutine_yield);
                    return .void;
                }
                return self.fail(expr.loc, "std.coroutine has no method '{s}' (supported: start, yield)", .{name});
            }
            if (rf.base.kind == .field and rf.base.kind.field.base.kind == .ident and std.mem.eql(u8, rf.base.kind.field.base.kind.ident, "std") and std.mem.eql(u8, rf.base.kind.field.name, "sync") and std.mem.eql(u8, rf.name, "Mutex")) {
                if (std.mem.eql(u8, name, "init")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.sync.Mutex.init' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .mutex_init);
                    return self.getMutexType();
                }
                return self.fail(expr.loc, "std.sync.Mutex has no static method '{s}' (supported: init)", .{name});
            }
            if (rf.base.kind == .field and rf.base.kind.field.base.kind == .ident and std.mem.eql(u8, rf.base.kind.field.base.kind.ident, "std") and std.mem.eql(u8, rf.base.kind.field.name, "sync") and std.mem.eql(u8, rf.name, "RwLock")) {
                if (std.mem.eql(u8, name, "init")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.sync.RwLock.init' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .rwlock_init);
                    return self.getRwLockType();
                }
                return self.fail(expr.loc, "std.sync.RwLock has no static method '{s}' (supported: init)", .{name});
            }
            if (rf.base.kind == .field and rf.base.kind.field.base.kind == .ident and std.mem.eql(u8, rf.base.kind.field.base.kind.ident, "std") and std.mem.eql(u8, rf.base.kind.field.name, "sync") and std.mem.eql(u8, rf.name, "Condvar")) {
                if (std.mem.eql(u8, name, "init")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.sync.Condvar.init' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .condvar_init);
                    return self.getCondvarType();
                }
                return self.fail(expr.loc, "std.sync.Condvar has no static method '{s}' (supported: init)", .{name});
            }
            if (rf.base.kind == .field and rf.base.kind.field.base.kind == .ident and std.mem.eql(u8, rf.base.kind.field.base.kind.ident, "std") and std.mem.eql(u8, rf.base.kind.field.name, "mem") and std.mem.eql(u8, rf.name, "Allocator")) {
                if (std.mem.eql(u8, name, "init")) return self.checkAllocatorInit(expr, args);
                return self.fail(expr.loc, "std.mem.Allocator has no static method '{s}' (supported: init)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "async")) {
                if (std.mem.eql(u8, name, "start")) return self.checkAsyncStart(expr, args);
                if (std.mem.eql(u8, name, "map")) return self.checkAsyncMap(expr, args);
                if (std.mem.eql(u8, name, "run")) return self.checkAsyncRun(expr, args);
                if (std.mem.eql(u8, name, "andThen")) return self.checkAsyncAndThen(expr, args);
                if (std.mem.eql(u8, name, "join")) return self.checkAsyncJoin(expr, args);
                if (std.mem.eql(u8, name, "race")) return self.checkAsyncRace(expr, args);
                return self.fail(expr.loc, "std.async has no method '{s}' (supported: start, map, andThen, join, race, run)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "iter")) {
                if (std.mem.eql(u8, name, "zip")) return self.checkIterZip(expr, args);
                if (std.mem.eql(u8, name, "enumerate")) return self.checkIterEnumerate(expr, args);
                if (std.mem.eql(u8, name, "filter")) return self.checkIterFilter(expr, args);
                if (std.mem.eql(u8, name, "map")) return self.checkIterMap(expr, args);
                if (std.mem.eql(u8, name, "take")) return self.checkIterTake(expr, args);
                if (std.mem.eql(u8, name, "skip")) return self.checkIterSkip(expr, args);
                if (std.mem.eql(u8, name, "fold")) return self.checkIterFold(expr, args);
                if (std.mem.eql(u8, name, "any")) return self.checkIterAnyAll(expr, args, "any", true);
                if (std.mem.eql(u8, name, "all")) return self.checkIterAnyAll(expr, args, "all", false);
                if (std.mem.eql(u8, name, "count")) return self.checkIterCount(expr, args);
                if (std.mem.eql(u8, name, "find")) return self.checkIterFindPosition(expr, args, "find", true);
                if (std.mem.eql(u8, name, "position")) return self.checkIterFindPosition(expr, args, "position", false);
                if (std.mem.eql(u8, name, "last")) return self.checkIterLast(expr, args);
                if (std.mem.eql(u8, name, "nth")) return self.checkIterNth(expr, args);
                if (std.mem.eql(u8, name, "toSlice")) return self.checkIterToSlice(expr, args);
                return self.fail(expr.loc, "std.iter has no method '{s}' (supported: zip, enumerate, filter, map, take, skip, fold, any, all, count, find, position, last, nth, toSlice)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "testing")) {
                return self.checkTestingStatic(expr, name, args);
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "time")) {
                if (std.mem.eql(u8, name, "timestamp")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.time.timestamp' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .time_timestamp);
                    return .{ .int = .{ .signed = true, .bits = 64 } };
                }
                if (std.mem.eql(u8, name, "sleep")) {
                    if (args.len != 1) return self.fail(expr.loc, "'std.time.sleep' expects 1 argument, found {d}", .{args.len});
                    if (args[0].kind == .unary and args[0].kind.unary.op == .neg and args[0].kind.unary.operand.kind == .int_lit) {
                        const raw = args[0].kind.unary.operand.kind.int_lit;
                        var nonzero = false;
                        for (raw) |c| {
                            if ((c >= '1' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F')) {
                                nonzero = true;
                                break;
                            }
                        }
                        if (nonzero) return self.fail(expr.loc, "std.time.sleep duration must be non-negative", .{});
                    }
                    _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = true, .bits = 64 } });
                    try self.checked.call_targets.put(self.allocator, expr, .time_sleep);
                    return .void;
                }
                if (std.mem.eql(u8, name, "nanoTimestamp")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.time.nanoTimestamp' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .time_nano_timestamp);
                    return .{ .int = .{ .signed = true, .bits = 64 } };
                }
                if (std.mem.eql(u8, name, "millis")) {
                    if (args.len != 0) return self.fail(expr.loc, "'std.time.millis' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .time_millis);
                    return .{ .int = .{ .signed = true, .bits = 64 } };
                }
                return self.fail(expr.loc, "std.time has no method '{s}' (supported: timestamp, sleep, nanoTimestamp, millis)", .{name});
            }
            if (rf.base.kind == .field and rf.base.kind.field.base.kind == .ident and std.mem.eql(u8, rf.base.kind.field.base.kind.ident, "std") and std.mem.eql(u8, rf.base.kind.field.name, "string") and std.mem.eql(u8, rf.name, "String")) {
                if (std.mem.eql(u8, name, "init") or std.mem.eql(u8, name, "fromBytes")) {
                    if (args.len != 2) return self.fail(expr.loc, "'std.string.String.{s}' expects 2 arguments, found {d}", .{ name, args.len });
                    _ = try self.checkExprWith(args[0], .allocator);
                    _ = try self.checkExprWith(args[1], .str);
                    return self.callPreludeFunction(expr, "__klang_std_string_String_init", args);
                }
                return self.fail(expr.loc, "std.string.String has no static method '{s}' (supported: init, fromBytes)", .{name});
            }
            if (rf.base.kind == .field and rf.base.kind.field.base.kind == .ident and std.mem.eql(u8, rf.base.kind.field.base.kind.ident, "std") and std.mem.eql(u8, rf.base.kind.field.name, "string") and std.mem.eql(u8, rf.name, "Text")) {
                if (std.mem.eql(u8, name, "from")) {
                    if (args.len != 1) return self.fail(expr.loc, "'std.string.Text.from' expects 1 argument, found {d}", .{args.len});
                    _ = try self.checkExprWith(args[0], .str);
                    return self.callPreludeFunction(expr, "__klang_std_string_Text_from", args);
                }
                return self.fail(expr.loc, "std.string.Text has no static method '{s}' (supported: from)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "string")) {
                if (std.mem.eql(u8, name, "trim")) {
                    if (args.len != 1) return self.fail(expr.loc, "'std.string.trim' expects 1 argument, found {d}", .{args.len});
                    const at = try self.checkExpr(args[0], null);
                    const is_str = switch (at) {
                        .str => true,
                        .slice => |sl| isU8(sl.elem.*),
                        else => false,
                    };
                    if (!is_str) {
                        return self.fail(args[0].loc, "std.string function requires string or byte slice arguments", .{});
                    }
                    return self.callPreludeFunction(expr, "__klang_std_string_trim", args);
                }
                const fn_name: ?[]const u8 = if (std.mem.eql(u8, name, "eql"))
                    "__klang_std_string_eql"
                else if (std.mem.eql(u8, name, "startsWith"))
                    "__klang_std_string_starts_with"
                else if (std.mem.eql(u8, name, "endsWith"))
                    "__klang_std_string_ends_with"
                else if (std.mem.eql(u8, name, "indexOf"))
                    "__klang_std_string_index_of"
                else if (std.mem.eql(u8, name, "contains"))
                    "__klang_std_string_contains"
                else
                    null;
                if (fn_name) |prelude_fn| {
                    if (args.len != 2) return self.fail(expr.loc, "'std.string.{s}' expects 2 arguments, found {d}", .{ name, args.len });
                    for (args) |a| {
                        const at = try self.checkExpr(a, null);
                        const is_str = switch (at) {
                            .str => true,
                            .slice => |sl| isU8(sl.elem.*),
                            else => false,
                        };
                        if (!is_str) {
                            return self.fail(a.loc, "std.string function requires string or byte slice arguments", .{});
                        }
                    }
                    return self.callPreludeFunction(expr, prelude_fn, args);
                }
                return self.fail(expr.loc, "std.string has no method '{s}' (supported: eql, startsWith, endsWith, indexOf, contains, trim)", .{name});
            }
            if (rf.base.kind == .ident and std.mem.eql(u8, rf.base.kind.ident, "std") and std.mem.eql(u8, rf.name, "io")) {
                if (std.mem.eql(u8, name, "println") or std.mem.eql(u8, name, "print")) {
                    const api = if (std.mem.eql(u8, name, "println")) "std.io.println" else "std.io.print";
                    if (args.len != 1) {
                        return self.fail(expr.loc, "'{s}' expects 1 argument, found {d}", .{ api, args.len });
                    }
                    const t = try self.checkExpr(args[0], null);
                    switch (t) {
                        .str, .bool_t, .int, .error_set, .float, .pointer, .interface_t, .func_t, .allocator, .enum_t => {},
                        .slice, .array, .optional_t, .result_t, .struct_t, .union_t => {
                            if (!isPrintableValue(t)) {
                                const d = try self.typeDesc(t);
                                return self.fail(args[0].loc, "'{s}' does not support type '{s}'", .{ api, d });
                            }
                        },
                        .void => return self.fail(args[0].loc, "'{s}' cannot print a 'struct {{}}' value", .{api}),
                        else => {
                            const d = try self.typeDesc(t);
                            return self.fail(args[0].loc, "'{s}' does not support type '{s}'", .{ api, d });
                        },
                    }
                    try self.checked.call_targets.put(self.allocator, expr, if (std.mem.eql(u8, name, "println")) .builtin_println else .builtin_print);
                    return .void;
                }
                return self.fail(expr.loc, "unsupported call 'std.io.{s}' (supported: println, print)", .{name});
            }
        }

        if (receiver.kind == .ident and (try self.lookupVar(receiver.kind.ident)) == null) {
            const rname = receiver.kind.ident;
            const static_key = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ rname, name });
            if (self.generic_static_methods.get(static_key)) |gi| {
                return self.checkGenericCall(expr, gi, args);
            }
            if (self.comptime_funcs.get(static_key)) |cf| {
                if (!self.isVisible(cf.file_id, cf.is_pub)) {
                    return self.fail(expr.loc, "function '{s}' is private to its file", .{static_key});
                }
                return self.fail(expr.loc, "comptime function '{s}' can only be called in comptime context", .{static_key});
            }
            if (std.mem.eql(u8, rname, "Optional")) return self.checkOptionalStatic(expr, name, args);
            if (std.mem.eql(u8, rname, "Result")) return self.checkResultStatic(expr, name, args);
            if (self.types.get(rname)) |rt| {
                if (rt == .interface_t) {
                    if (std.mem.eql(u8, name, "from")) return self.checkInterfaceFrom(expr, rt.interface_t, args);
                    return self.fail(expr.loc, "interface '{s}' has no static method '{s}' (only 'from' is supported)", .{ rname, name });
                }
                if (rt == .struct_t) {
                    if (!self.typeVisible(rname)) {
                        return self.fail(receiver.loc, "type '{s}' is private to its file", .{rname});
                    }
                    const key = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ rt.struct_t.name, name });
                    if (self.static_methods.get(key)) |fidx| {
                        const sf = self.funcs.items[fidx];
                        if (!self.isVisible(sf.file_id, sf.is_pub)) {
                            return self.fail(expr.loc, "method '{s}' is private to its file", .{name});
                        }
                        try self.checkArgs(expr.loc, &sf, args);
                        try self.checked.call_targets.put(self.allocator, expr, .{ .static_method = sf.symbol });
                        return sf.ret;
                    }
                    const sname = structDisplayName(rt.struct_t);
                    return self.fail(expr.loc, "struct '{s}' has no static method '{s}'", .{ sname, name });
                }
                if (rt == .enum_t) {
                    if (!self.typeVisible(rname)) {
                        return self.fail(receiver.loc, "type '{s}' is private to its file", .{rname});
                    }
                    const e = rt.enum_t;
                    if (std.mem.eql(u8, name, "toInt")) {
                        if (args.len != 1) return self.fail(expr.loc, "'enum.toInt' expects 1 argument, found {d}", .{args.len});
                        _ = try self.checkExprWith(args[0], rt);
                        try self.checked.call_targets.put(self.allocator, expr, .{ .enum_to_int = e });
                        return .{ .int = e.backing };
                    }
                    if (std.mem.eql(u8, name, "fromInt")) {
                        if (args.len != 1) return self.fail(expr.loc, "'enum.fromInt' expects 1 argument, found {d}", .{args.len});
                        const at = try self.checkExpr(args[0], null);
                        if (at != .int) {
                            const d = try self.typeDesc(at);
                            return self.fail(args[0].loc, "'enum.fromInt' requires an integer argument, found '{s}'", .{d});
                        }
                        const cast_err = self.types.get("CastError").?;
                        const ri = try self.allocator.create(ResultInfo);
                        ri.* = .{ .ok = try self.allocType(rt), .err = try self.allocType(cast_err) };
                        try self.checked.call_targets.put(self.allocator, expr, .{ .enum_from_int = e });
                        return .{ .result_t = ri };
                    }
                    const key = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ e.name, name });
                    if (self.static_methods.get(key)) |fidx| {
                        const sf = self.funcs.items[fidx];
                        if (!self.isVisible(sf.file_id, sf.is_pub)) {
                            return self.fail(expr.loc, "method '{s}' is private to its file", .{name});
                        }
                        try self.checkArgs(expr.loc, &sf, args);
                        try self.checked.call_targets.put(self.allocator, expr, .{ .static_method = sf.symbol });
                        return sf.ret;
                    }
                    return self.fail(expr.loc, "enum '{s}' has no static method '{s}'", .{ enumDisplayName(e), name });
                }
                if (rt == .union_t) {
                    if (!self.typeVisible(rname)) {
                        return self.fail(receiver.loc, "type '{s}' is private to its file", .{rname});
                    }
                    const ui = rt.union_t;
                    const key = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ ui.name, name });
                    if (self.static_methods.get(key)) |fidx| {
                        const sf = self.funcs.items[fidx];
                        if (!self.isVisible(sf.file_id, sf.is_pub)) {
                            return self.fail(expr.loc, "method '{s}' is private to its file", .{name});
                        }
                        try self.checkArgs(expr.loc, &sf, args);
                        try self.checked.call_targets.put(self.allocator, expr, .{ .static_method = sf.symbol });
                        return sf.ret;
                    }
                    return self.fail(expr.loc, "union '{s}' has no static method '{s}'", .{ unionDisplayName(ui), name });
                }
            }
            if (parseBuiltinIntTypeName(rname)) |it| {
                if (std.mem.eql(u8, name, "from") or std.mem.eql(u8, name, "truncate") or
                    std.mem.eql(u8, name, "bitCast") or std.mem.eql(u8, name, "wrap"))
                {
                    return self.checkIntConv(expr, .{ .int = it }, name, args);
                }
                return self.fail(expr.loc, "type '{s}' has no static method '{s}' in milestone 4", .{ rname, name });
            }
            if (parseBuiltinFloatTypeName(rname)) |ft| {
                if (std.mem.eql(u8, name, "from") or std.mem.eql(u8, name, "truncate") or
                    std.mem.eql(u8, name, "bitCast") or std.mem.eql(u8, name, "wrap"))
                {
                    return self.checkIntConv(expr, .{ .float = ft }, name, args);
                }
                return self.fail(expr.loc, "type '{s}' has no static method '{s}' in milestone 4", .{ rname, name });
            }
        }

        const recv_ty = try self.checkExpr(receiver, null);
        if (recv_ty == .struct_t) {
            if (stdIterNextHelperName(recv_ty.struct_t)) |helper_name| {
                if (std.mem.eql(u8, name, "next")) {
                    if (args.len != 0) return self.fail(expr.loc, "'next' expects 0 arguments, found {d}", .{args.len});
                    if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'next' requires an assignable receiver", .{});
                    const targs = try self.stdIterTypeArgs(recv_ty.struct_t);
                    return self.callPreludeGenericMethod(expr, helper_name, targs, receiver, args);
                }
                return self.fail(expr.loc, "iterator type has no method '{s}'", .{name});
            }
        }
        if (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t) {
            const elem_ty = recv_ty.pointer.elem.*;
            if (stdIterNextHelperName(elem_ty.struct_t)) |helper_name| {
                if (std.mem.eql(u8, name, "next")) {
                    if (args.len != 0) return self.fail(expr.loc, "'next' expects 0 arguments, found {d}", .{args.len});
                    const targs = try self.stdIterTypeArgs(elem_ty.struct_t);
                    return self.callPreludeGenericMethod(expr, helper_name, targs, receiver, args);
                }
                return self.fail(expr.loc, "iterator type has no method '{s}'", .{name});
            }
        }
        const is_build_recv = (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.build")) or
            (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t and std.mem.eql(u8, recv_ty.pointer.elem.struct_t.name, "__klang.build"));
        if (is_build_recv) return self.checkBuildMethod(expr, name, args);
        if (recv_ty == .pointer and !recv_ty.pointer.is_const and recv_ty.pointer.elem.* == .struct_t and std.mem.eql(u8, recv_ty.pointer.elem.*.struct_t.name, "std.testing.T")) {
            return self.checkTestingTMethod(expr, name, args);
        }
        if (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.string.String")) {
            if (std.mem.eql(u8, name, "asSlice")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.asSlice' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_as_slice", receiver, args);
            }
            if (std.mem.eql(u8, name, "len")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.len' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_len", receiver, args);
            }
            if (std.mem.eql(u8, name, "capacity")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.capacity' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_capacity", receiver, args);
            }
            if (std.mem.eql(u8, name, "isEmpty")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.isEmpty' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_is_empty", receiver, args);
            }
            if (std.mem.eql(u8, name, "deinit")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.deinit' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'std.string.String.deinit' requires an assignable receiver", .{});
                return self.callPreludeMethod(expr, "__klang_std_string_String_deinit", receiver, args);
            }
            if (std.mem.eql(u8, name, "append")) {
                if (args.len != 1) return self.fail(expr.loc, "'std.string.String.append' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'std.string.String.append' requires an assignable receiver", .{});
                const at = try self.checkExpr(args[0], null);
                if (!isStrLike(at)) {
                    const d = try self.typeDesc(at);
                    return self.fail(args[0].loc, "'std.string.String.append' expects string arguments, found '{s}'", .{d});
                }
                return self.callPreludeMethod(expr, "__klang_std_string_String_append", receiver, args);
            }
            if (std.mem.eql(u8, name, "asText")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.asText' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_as_text", receiver, args);
            }
            if (std.mem.eql(u8, name, "charCount")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.charCount' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_char_count", receiver, args);
            }
            if (std.mem.eql(u8, name, "isValidUtf8")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.String.isValidUtf8' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_String_is_valid_utf8", receiver, args);
            }
            return self.fail(expr.loc, "'std.string.String' has no method '{s}' (supported: asSlice, len, capacity, isEmpty, deinit, append, asText, charCount, isValidUtf8)", .{name});
        }
        if (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.string.Text")) {
            const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
            if (std.mem.eql(u8, name, "asSlice")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.Text.asSlice' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_Text_as_slice", receiver, args);
            }
            if (std.mem.eql(u8, name, "byteLen")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.Text.byteLen' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_Text_byte_len", receiver, args);
            }
            if (std.mem.eql(u8, name, "charCount")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.Text.charCount' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_Text_char_count", receiver, args);
            }
            if (std.mem.eql(u8, name, "isEmpty")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.Text.isEmpty' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_Text_is_empty", receiver, args);
            }
            if (std.mem.eql(u8, name, "charAt")) {
                if (args.len != 1) return self.fail(expr.loc, "'std.string.Text.charAt' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], usize_ty);
                return self.callPreludeMethod(expr, "__klang_std_string_Text_char_at", receiver, args);
            }
            if (std.mem.eql(u8, name, "sliceChars")) {
                if (args.len != 2) return self.fail(expr.loc, "'std.string.Text.sliceChars' expects 2 arguments, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], usize_ty);
                _ = try self.checkExprWith(args[1], usize_ty);
                return self.callPreludeMethod(expr, "__klang_std_string_Text_slice_chars", receiver, args);
            }
            if (std.mem.eql(u8, name, "chars")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.Text.chars' expects 0 arguments, found {d}", .{args.len});
                return self.callPreludeMethod(expr, "__klang_std_string_Text_chars", receiver, args);
            }
            return self.fail(expr.loc, "'std.string.Text' has no method '{s}' (supported: asSlice, byteLen, charCount, isEmpty, charAt, sliceChars, chars)", .{name});
        }
        if (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.string.CharsIterator")) {
            if (std.mem.eql(u8, name, "next")) {
                if (args.len != 0) return self.fail(expr.loc, "'std.string.CharsIterator.next' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'std.string.CharsIterator.next' requires an assignable receiver", .{});
                return self.callPreludeMethod(expr, "__klang_std_string_CharsIterator_next", receiver, args);
            }
            return self.fail(expr.loc, "'std.string.CharsIterator' has no method '{s}' (supported: next)", .{name});
        }
        if (recv_ty == .enum_t and std.mem.eql(u8, name, "toInt")) {
            if (args.len != 0) return self.fail(expr.loc, "'enum.toInt' expects 0 arguments, found {d}", .{args.len});
            try self.checked.call_targets.put(self.allocator, expr, .{ .enum_to_int = recv_ty.enum_t });
            return .{ .int = recv_ty.enum_t.backing };
        }
        const mutex_recv = (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.mutex")) or
            (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t and std.mem.eql(u8, recv_ty.pointer.elem.struct_t.name, "__klang.mutex"));
        const condvar_recv = (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.condvar")) or
            (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t and std.mem.eql(u8, recv_ty.pointer.elem.struct_t.name, "__klang.condvar"));
        const atomic_recv_ty: ?Type = if (recv_ty == .struct_t and std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.atomic."))
            recv_ty
        else if (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t and std.mem.startsWith(u8, recv_ty.pointer.elem.struct_t.name, "__klang.atomic."))
            recv_ty.pointer.elem.*
        else
            null;
        const channel_recv_ty: ?Type = if (recv_ty == .struct_t and std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.channel."))
            recv_ty
        else if (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t and std.mem.startsWith(u8, recv_ty.pointer.elem.struct_t.name, "__klang.channel."))
            recv_ty.pointer.elem.*
        else
            null;
        if (channel_recv_ty) |cty| {
            const elem = cty.struct_t.fields[1].ty.*;
            if (recv_ty == .struct_t and !isLValueExpr(receiver)) {
                return self.fail(expr.loc, "'Channel.{s}' requires an assignable receiver", .{name});
            }
            if (std.mem.eql(u8, name, "send")) {
                if (args.len != 1) return self.fail(expr.loc, "'Channel.send' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], elem);
                try self.checked.call_targets.put(self.allocator, expr, .{ .channel_send = elem });
                return .void;
            }
            if (std.mem.eql(u8, name, "receive")) {
                if (args.len != 0) return self.fail(expr.loc, "'Channel.receive' expects 0 arguments, found {d}", .{args.len});
                const info = try self.allocator.create(OptionalInfo);
                info.* = .{ .payload = try self.allocType(elem) };
                try self.checked.call_targets.put(self.allocator, expr, .{ .channel_receive = elem });
                return .{ .optional_t = info };
            }
            if (std.mem.eql(u8, name, "close")) {
                if (args.len != 0) return self.fail(expr.loc, "'Channel.close' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .{ .channel_close = elem });
                return .void;
            }
            if (std.mem.eql(u8, name, "trySend")) {
                if (args.len != 1) return self.fail(expr.loc, "'Channel.trySend' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], elem);
                try self.checked.call_targets.put(self.allocator, expr, .{ .channel_try_send = elem });
                return .bool_t;
            }
            if (std.mem.eql(u8, name, "tryReceive")) {
                if (args.len != 0) return self.fail(expr.loc, "'Channel.tryReceive' expects 0 arguments, found {d}", .{args.len});
                const info = try self.allocator.create(OptionalInfo);
                info.* = .{ .payload = try self.allocType(elem) };
                try self.checked.call_targets.put(self.allocator, expr, .{ .channel_try_receive = elem });
                return .{ .optional_t = info };
            }
            if (std.mem.eql(u8, name, "len")) {
                if (args.len != 0) return self.fail(expr.loc, "'Channel.len' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .channel_len);
                return Type{ .int = .{ .signed = false, .bits = 64 } };
            }
            if (std.mem.eql(u8, name, "isEmpty")) {
                if (args.len != 0) return self.fail(expr.loc, "'Channel.isEmpty' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .channel_is_empty);
                return .bool_t;
            }
            if (std.mem.eql(u8, name, "isClosed")) {
                if (args.len != 0) return self.fail(expr.loc, "'Channel.isClosed' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .channel_is_closed);
                return .bool_t;
            }
            return self.fail(expr.loc, "Channel has no method '{s}' (supported: send, trySend, receive, tryReceive, close, len, isEmpty, isClosed)", .{name});
        }
        if (atomic_recv_ty) |aty| {
            const elem = aty.struct_t.fields[0].ty.*;
            if (recv_ty == .struct_t and !isLValueExpr(receiver)) {
                return self.fail(expr.loc, "'Atomic.{s}' requires an assignable receiver", .{name});
            }
            if (std.mem.eql(u8, name, "load")) {
                if (args.len != 0) return self.fail(expr.loc, "'Atomic.load' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .{ .atomic_load = elem });
                return elem;
            }
            if (std.mem.eql(u8, name, "store")) {
                if (args.len != 1) return self.fail(expr.loc, "'Atomic.store' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], elem);
                try self.checked.call_targets.put(self.allocator, expr, .{ .atomic_store = elem });
                return .void;
            }
            if (std.mem.eql(u8, name, "fetchAdd") or std.mem.eql(u8, name, "fetchSub") or std.mem.eql(u8, name, "swap") or
                std.mem.eql(u8, name, "fetchAnd") or std.mem.eql(u8, name, "fetchOr") or std.mem.eql(u8, name, "fetchXor"))
            {
                if (args.len != 1) return self.fail(expr.loc, "'Atomic.{s}' expects 1 argument, found {d}", .{ name, args.len });
                if (elem == .float and (std.mem.eql(u8, name, "fetchAnd") or std.mem.eql(u8, name, "fetchOr") or std.mem.eql(u8, name, "fetchXor"))) {
                    return self.fail(expr.loc, "'Atomic.{s}' requires an integer element type", .{name});
                }
                _ = try self.checkExprWith(args[0], elem);
                const target: CallTarget = if (std.mem.eql(u8, name, "fetchAdd"))
                    .{ .atomic_fetch_add = elem }
                else if (std.mem.eql(u8, name, "fetchSub"))
                    .{ .atomic_fetch_sub = elem }
                else if (std.mem.eql(u8, name, "fetchAnd"))
                    .{ .atomic_fetch_and = elem }
                else if (std.mem.eql(u8, name, "fetchOr"))
                    .{ .atomic_fetch_or = elem }
                else if (std.mem.eql(u8, name, "fetchXor"))
                    .{ .atomic_fetch_xor = elem }
                else
                    .{ .atomic_swap = elem };
                try self.checked.call_targets.put(self.allocator, expr, target);
                return elem;
            }
            if (std.mem.eql(u8, name, "cmpxchg")) {
                if (args.len != 2) return self.fail(expr.loc, "'Atomic.cmpxchg' expects 2 arguments, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], elem);
                _ = try self.checkExprWith(args[1], elem);
                const elems = [2]Type{ .bool_t, elem };
                const tuple_ty = try self.makeTupleType(&elems);
                try self.checked.call_targets.put(self.allocator, expr, .{ .atomic_cmpxchg = elem });
                return tuple_ty;
            }
            return self.fail(expr.loc, "Atomic has no method '{s}' (supported: load, store, fetchAdd, fetchSub, swap, fetchAnd, fetchOr, fetchXor, cmpxchg)", .{name});
        }
        const rwlock_recv = (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.rwlock")) or
            (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t and std.mem.eql(u8, recv_ty.pointer.elem.struct_t.name, "__klang.rwlock"));
        if (rwlock_recv) {
            if (recv_ty == .struct_t and !isLValueExpr(receiver)) {
                return self.fail(expr.loc, "'RwLock.{s}' requires an assignable receiver", .{name});
            }
            if (args.len != 0) return self.fail(expr.loc, "'{s}' expects 0 arguments, found {d}", .{ name, args.len });
            if (std.mem.eql(u8, name, "lockRead")) {
                try self.checked.call_targets.put(self.allocator, expr, .rwlock_lock_read);
                return .void;
            }
            if (std.mem.eql(u8, name, "unlockRead")) {
                try self.checked.call_targets.put(self.allocator, expr, .rwlock_unlock_read);
                return .void;
            }
            if (std.mem.eql(u8, name, "lockWrite")) {
                try self.checked.call_targets.put(self.allocator, expr, .rwlock_lock_write);
                return .void;
            }
            if (std.mem.eql(u8, name, "unlockWrite")) {
                try self.checked.call_targets.put(self.allocator, expr, .rwlock_unlock_write);
                return .void;
            }
            if (std.mem.eql(u8, name, "deinit")) {
                try self.checked.call_targets.put(self.allocator, expr, .rwlock_deinit);
                return .void;
            }
            return self.fail(expr.loc, "RwLock has no method '{s}' (supported: lockRead, unlockRead, lockWrite, unlockWrite, deinit)", .{name});
        }
        if (condvar_recv) {
            if (recv_ty == .struct_t and !isLValueExpr(receiver)) {
                return self.fail(expr.loc, "'Condvar.{s}' requires an assignable receiver", .{name});
            }
            if (std.mem.eql(u8, name, "wait")) {
                if (args.len != 1) return self.fail(expr.loc, "'Condvar.wait' expects 1 argument, found {d}", .{args.len});
                const mt = try self.checkExpr(args[0], null);
                const is_mutex = (mt == .struct_t and std.mem.eql(u8, mt.struct_t.name, "__klang.mutex")) or
                    (mt == .pointer and mt.pointer.elem.* == .struct_t and std.mem.eql(u8, mt.pointer.elem.struct_t.name, "__klang.mutex"));
                if (!is_mutex) {
                    const d = try self.typeDesc(mt);
                    return self.fail(args[0].loc, "'Condvar.wait' expects a Mutex, found '{s}'", .{d});
                }
                try self.checked.call_targets.put(self.allocator, expr, .condvar_wait);
                return .void;
            }
            if (args.len != 0) return self.fail(expr.loc, "'{s}' expects 0 arguments, found {d}", .{ name, args.len });
            if (std.mem.eql(u8, name, "signal")) {
                try self.checked.call_targets.put(self.allocator, expr, .condvar_signal);
                return .void;
            }
            if (std.mem.eql(u8, name, "broadcast")) {
                try self.checked.call_targets.put(self.allocator, expr, .condvar_broadcast);
                return .void;
            }
            if (std.mem.eql(u8, name, "deinit")) {
                try self.checked.call_targets.put(self.allocator, expr, .condvar_deinit);
                return .void;
            }
            return self.fail(expr.loc, "Condvar has no method '{s}' (supported: wait, signal, broadcast, deinit)", .{name});
        }
        if (mutex_recv) {
            if (recv_ty == .struct_t and !isLValueExpr(receiver)) {
                return self.fail(expr.loc, "'Mutex.{s}' requires an assignable receiver", .{name});
            }
            if (args.len != 0) return self.fail(expr.loc, "'{s}' expects 0 arguments, found {d}", .{ name, args.len });
            if (std.mem.eql(u8, name, "lock")) {
                try self.checked.call_targets.put(self.allocator, expr, .mutex_lock);
                return .void;
            }
            if (std.mem.eql(u8, name, "unlock")) {
                try self.checked.call_targets.put(self.allocator, expr, .mutex_unlock);
                return .void;
            }
            if (std.mem.eql(u8, name, "deinit")) {
                try self.checked.call_targets.put(self.allocator, expr, .mutex_deinit);
                return .void;
            }
            if (std.mem.eql(u8, name, "tryLock")) {
                try self.checked.call_targets.put(self.allocator, expr, .mutex_try_lock);
                return .bool_t;
            }
            return self.fail(expr.loc, "Mutex has no method '{s}' (supported: lock, unlock, tryLock, deinit)", .{name});
        }
        if (recv_ty == .struct_t and std.mem.eql(u8, recv_ty.struct_t.name, "__klang.coroutine")) {
            if (std.mem.eql(u8, name, "resume")) {
                if (args.len != 0) return self.fail(expr.loc, "'resume' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .coroutine_resume);
                return .void;
            }
            if (std.mem.eql(u8, name, "isDone")) {
                if (args.len != 0) return self.fail(expr.loc, "'isDone' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .coroutine_is_done);
                return .bool_t;
            }
            return self.fail(expr.loc, "Coroutine has no method '{s}' (supported: resume, isDone)", .{name});
        }
        if (recv_ty == .struct_t and (std.mem.eql(u8, recv_ty.struct_t.name, "__klang.thread") or std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.task"))) {
            const is_task = std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.task");
            if (std.mem.eql(u8, name, "join")) {
                if (args.len != 0) return self.fail(expr.loc, "'join' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, if (is_task) .task_join else .thread_join);
                const err_ty = self.types.get(if (is_task) "TaskError" else "ThreadError").?;
                const ok_ty = if (is_task) self.checked.task_elems.get(recv_ty.struct_t).? else Type.void;
                const info = try self.allocator.create(ResultInfo);
                info.* = .{ .ok = try self.allocType(ok_ty), .err = try self.allocType(err_ty) };
                return .{ .result_t = info };
            }
            if (!is_task and std.mem.eql(u8, name, "detach")) {
                if (args.len != 0) return self.fail(expr.loc, "'detach' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .thread_detach);
                return .void;
            }
            if (is_task and std.mem.eql(u8, name, "isDone")) {
                if (args.len != 0) return self.fail(expr.loc, "'isDone' expects 0 arguments, found {d}", .{args.len});
                try self.checked.call_targets.put(self.allocator, expr, .task_is_done);
                return .bool_t;
            }
            return self.fail(expr.loc, "{s} has no method '{s}'", .{ if (is_task) "Task" else "Thread", name });
        }
        if (recv_ty == .pointer and recv_ty.pointer.elem.* == .struct_t) {
            if (self.iter_types.get(recv_ty.pointer.elem.*.struct_t)) |ii| {
                if (std.mem.eql(u8, name, "next")) {
                    if (args.len != 0) return self.fail(expr.loc, "'next' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .{ .iter_next = ii });
                    const oi = try self.allocator.create(OptionalInfo);
                    oi.* = .{ .payload = ii.elem };
                    return .{ .optional_t = oi };
                }
                return self.fail(expr.loc, "iterator type has no method '{s}'", .{name});
            }
        }
        if (recv_ty == .struct_t) {
            if (self.iter_types.get(recv_ty.struct_t)) |ii| {
                if (std.mem.eql(u8, name, "iterate")) {
                    if (args.len != 0) return self.fail(expr.loc, "'iterate' expects 0 arguments, found {d}", .{args.len});
                    try self.checked.call_targets.put(self.allocator, expr, .iter_self);
                    return recv_ty;
                }
                if (std.mem.eql(u8, name, "next")) {
                    if (args.len != 0) return self.fail(expr.loc, "'next' expects 0 arguments, found {d}", .{args.len});
                    if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'next' requires an assignable receiver", .{});
                    try self.checked.call_targets.put(self.allocator, expr, .{ .iter_next = ii });
                    const oi = try self.allocator.create(OptionalInfo);
                    oi.* = .{ .payload = ii.elem };
                    return .{ .optional_t = oi };
                }
                return self.fail(expr.loc, "iterator type has no method '{s}'", .{name});
            }
        }
        if (self.arrayListUnmanagedElem(recv_ty)) |elem| {
            const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
            if (std.mem.eql(u8, name, "append")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.append' expects 2 arguments, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_append", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "appendSlice")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.appendSlice' expects 2 arguments, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], .allocator);
                const expected = if (isU8(elem)) Type.str else Type{ .slice = .{ .elem = try self.allocType(elem), .is_const = true } };
                _ = try self.checkExprWith(args[1], expected);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_append_slice", &.{ elem, expected }, receiver, args);
            }
            if (std.mem.eql(u8, name, "deinit")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayListUnmanaged.deinit' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.deinit' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_deinit", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "toOwnedSlice")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayListUnmanaged.toOwnedSlice' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.toOwnedSlice' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_to_owned", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "clearRetainingCapacity")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayListUnmanaged.clearRetainingCapacity' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.clearRetainingCapacity' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_clear", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "pop")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayListUnmanaged.pop' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.pop' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_pop", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "get")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayListUnmanaged.get' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], usize_ty);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_get", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "reverse")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayListUnmanaged.reverse' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.reverse' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_reverse", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "indexOf") or std.mem.eql(u8, name, "contains")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayListUnmanaged.{s}' expects 1 argument, found {d}", .{ name, args.len });
                const comparable = switch (elem) {
                    .int, .bool_t, .float, .pointer => true,
                    else => false,
                };
                if (!comparable) {
                    const d = try self.typeDesc(elem);
                    return self.fail(expr.loc, "'ArrayListUnmanaged.{s}' does not support element type '{s}'", .{ name, d });
                }
                _ = try self.checkExprWith(args[0], elem);
                const fn_name = if (std.mem.eql(u8, name, "indexOf")) "__klang_std_array_list_unmanaged_index_of" else "__klang_std_array_list_unmanaged_contains";
                return self.callPreludeGenericMethod(expr, fn_name, &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "set")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.set' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.set' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], usize_ty);
                _ = try self.checkExprWith(args[1], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_set", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "first") or std.mem.eql(u8, name, "last")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayListUnmanaged.{s}' expects 0 arguments, found {d}", .{ name, args.len });
                const fn_name = if (std.mem.eql(u8, name, "first")) "__klang_std_array_list_unmanaged_first" else "__klang_std_array_list_unmanaged_last";
                return self.callPreludeGenericMethod(expr, fn_name, &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "insert")) {
                if (args.len != 3) return self.fail(expr.loc, "'ArrayListUnmanaged.insert' expects 3 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.insert' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                _ = try self.checkExprWith(args[2], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_insert", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "orderedRemove")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.orderedRemove' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.orderedRemove' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_ordered_remove", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "swapRemove")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.swapRemove' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.swapRemove' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_swap_remove", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "ensureTotalCapacity")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.ensureTotalCapacity' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.ensureTotalCapacity' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_ensure_total_capacity", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "ensureUnusedCapacity")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.ensureUnusedCapacity' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.ensureUnusedCapacity' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_ensure_unused_capacity", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "resize")) {
                if (args.len != 3) return self.fail(expr.loc, "'ArrayListUnmanaged.resize' expects 3 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.resize' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                _ = try self.checkExprWith(args[2], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_resize", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "shrinkRetainingCapacity")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayListUnmanaged.shrinkRetainingCapacity' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayListUnmanaged.shrinkRetainingCapacity' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .allocator);
                _ = try self.checkExprWith(args[1], usize_ty);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_unmanaged_shrink_retaining_capacity", &.{elem}, receiver, args);
            }
            return self.fail(expr.loc, "unknown ArrayList method '{s}'", .{name});
        }
        if (self.arrayListElem(recv_ty)) |elem| {
            if (std.mem.eql(u8, name, "append")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.append' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_append", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "appendSlice")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.appendSlice' expects 1 argument, found {d}", .{args.len});
                const expected = if (isU8(elem)) Type.str else Type{ .slice = .{ .elem = try self.allocType(elem), .is_const = true } };
                _ = try self.checkExprWith(args[0], expected);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_append_slice", &.{ elem, expected }, receiver, args);
            }
            if (std.mem.eql(u8, name, "deinit")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayList.deinit' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.deinit' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_deinit", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "clearRetainingCapacity")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayList.clearRetainingCapacity' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.clearRetainingCapacity' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_clear", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "toOwnedSlice")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayList.toOwnedSlice' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.toOwnedSlice' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_to_owned", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "pop")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayList.pop' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.pop' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_pop", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "get")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.get' expects 1 argument, found {d}", .{args.len});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_get", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "reverse")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayList.reverse' expects 0 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.reverse' requires an assignable receiver", .{});
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_reverse", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "indexOf") or std.mem.eql(u8, name, "contains")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.{s}' expects 1 argument, found {d}", .{ name, args.len });
                const comparable = switch (elem) {
                    .int, .bool_t, .float, .pointer => true,
                    else => false,
                };
                if (!comparable) {
                    const d = try self.typeDesc(elem);
                    return self.fail(expr.loc, "'ArrayList.{s}' does not support element type '{s}'", .{ name, d });
                }
                _ = try self.checkExprWith(args[0], elem);
                const fn_name = if (std.mem.eql(u8, name, "indexOf")) "__klang_std_array_list_index_of" else "__klang_std_array_list_contains";
                return self.callPreludeGenericMethod(expr, fn_name, &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "set")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayList.set' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.set' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                _ = try self.checkExprWith(args[1], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_set", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "first") or std.mem.eql(u8, name, "last")) {
                if (args.len != 0) return self.fail(expr.loc, "'ArrayList.{s}' expects 0 arguments, found {d}", .{ name, args.len });
                const fn_name = if (std.mem.eql(u8, name, "first")) "__klang_std_array_list_first" else "__klang_std_array_list_last";
                return self.callPreludeGenericMethod(expr, fn_name, &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "insert")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayList.insert' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.insert' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                _ = try self.checkExprWith(args[1], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_insert", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "orderedRemove")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.orderedRemove' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.orderedRemove' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_ordered_remove", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "swapRemove")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.swapRemove' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.swapRemove' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_swap_remove", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "ensureTotalCapacity")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.ensureTotalCapacity' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.ensureTotalCapacity' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_ensure_total_capacity", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "ensureUnusedCapacity")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.ensureUnusedCapacity' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.ensureUnusedCapacity' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_ensure_unused_capacity", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "resize")) {
                if (args.len != 2) return self.fail(expr.loc, "'ArrayList.resize' expects 2 arguments, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.resize' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                _ = try self.checkExprWith(args[1], elem);
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_resize", &.{elem}, receiver, args);
            }
            if (std.mem.eql(u8, name, "shrinkRetainingCapacity")) {
                if (args.len != 1) return self.fail(expr.loc, "'ArrayList.shrinkRetainingCapacity' expects 1 argument, found {d}", .{args.len});
                if (!isLValueExpr(receiver)) return self.fail(expr.loc, "'ArrayList.shrinkRetainingCapacity' requires an assignable receiver", .{});
                _ = try self.checkExprWith(args[0], .{ .int = .{ .signed = false, .bits = 64 } });
                return self.callPreludeGenericMethod(expr, "__klang_std_array_list_shrink_retaining_capacity", &.{elem}, receiver, args);
            }
            return self.fail(expr.loc, "unknown ArrayList method '{s}'", .{name});
        }
        if (recv_ty == .allocator) {
            if (std.mem.eql(u8, name, "alloc")) return self.checkAllocatorAlloc(expr, receiver, args);
            if (std.mem.eql(u8, name, "dupe")) return self.checkAllocatorDupe(expr, receiver, args);
            if (std.mem.eql(u8, name, "realloc")) return self.checkAllocatorRealloc(expr, receiver, args);
            if (std.mem.eql(u8, name, "free")) return self.checkAllocatorFree(expr, receiver, args);
            return self.fail(expr.loc, "std.mem.Allocator has no method '{s}'", .{name});
        }
        if (recv_ty == .interface_t) {
            const iface = recv_ty.interface_t;
            var found: ?usize = null;
            for (iface.methods, 0..) |m, mi| {
                if (std.mem.eql(u8, m.name, name)) {
                    found = mi;
                    break;
                }
            }
            const mi = found orelse return self.fail(expr.loc, "interface '{s}' has no method '{s}'", .{ iface.name, name });
            const m = iface.methods[mi];
            const iface_ty: Type = .{ .interface_t = iface };
            if (args.len != m.params.len) {
                return self.fail(expr.loc, "method '{s}' expects {d} argument(s), found {d}", .{ name, m.params.len, args.len });
            }
            for (args, m.params) |arg, pty| {
                const expected = try replaceSelfType(self.allocator, pty, iface_ty);
                if (typeHasAssoc(expected)) {
                    return self.fail(expr.loc, "interface method '{s}' uses an associated type that is not bound by this interface value", .{name});
                }
                _ = try self.checkExprWith(arg, expected);
            }
            const resolved_ret = try replaceSelfType(self.allocator, m.ret, iface_ty);
            if (typeHasAssoc(resolved_ret)) {
                return self.fail(expr.loc, "interface method '{s}' uses an associated type that is not bound by this interface value", .{name});
            }
            try self.checked.call_targets.put(self.allocator, expr, .{ .interface_method = .{ .iface = iface, .method_index = mi } });
            return resolved_ret;
        }

        var first: ?*const FuncInfo = null;
        var receiver_match: ?*const FuncInfo = null;
        var receiver_match_count: usize = 0;
        var argcount_match: ?*const FuncInfo = null;
        var argcount_match_count: usize = 0;
        var any_named = false;
        for (self.funcs.items) |*f| {
            if (!std.mem.eql(u8, f.name, name)) continue;
            any_named = true;
            if (!self.isVisible(f.file_id, f.is_pub)) continue;
            if (first == null) first = f;
            if (f.params.len == 0) continue;
            if (!(try self.methodReceiverMatches(f.params[0], recv_ty, receiver))) continue;
            receiver_match_count += 1;
            if (receiver_match == null) receiver_match = f;
            if (args.len + 1 == f.params.len) {
                argcount_match_count += 1;
                if (argcount_match == null) argcount_match = f;
            }
        }
        if (argcount_match_count > 1 or (argcount_match_count == 0 and receiver_match_count > 1)) {
            return self.fail(expr.loc, "ambiguous method '{s}'", .{name});
        }
        const chosen = argcount_match orelse receiver_match;
        if (chosen == null and first == null) {
            if (any_named) return self.fail(expr.loc, "function '{s}' is private to its file", .{name});
            return self.fail(expr.loc, "undefined function '{s}'", .{name});
        }
        if (chosen == null) {
            // Check for a *T receiver on an immutable receiver to give the specific diagnostic.
            for (self.funcs.items) |*f| {
                if (!std.mem.eql(u8, f.name, name)) continue;
                if (!self.isVisible(f.file_id, f.is_pub)) continue;
                if (f.params.len == 0) continue;
                const rp = f.params[0];
                if (rp == .pointer and recv_ty.eql(rp.pointer.elem.*) and !rp.pointer.is_const) {
                    return self.fail(expr.loc, "cannot take address of immutable receiver", .{});
                }
            }
            const recv_desc = try self.typeDesc(recv_ty);
            return self.fail(expr.loc, "method '{s}' not found for type '{s}'", .{ name, recv_desc });
        }
        const f = chosen.?.*;
        if (args.len + 1 != f.params.len) {
            return self.fail(expr.loc, "function '{s}' expects {d} argument(s), found {d}", .{ name, f.params.len, args.len + 1 });
        }
        const recv_param = f.params[0];
        var matched = recv_param.isAssignableFrom(recv_ty);
        if (!matched) {
            if (recv_param == .pointer and recv_ty.eql(recv_param.pointer.elem.*)) {
                if (!isLValueExpr(receiver)) {
                    return self.fail(expr.loc, "cannot take address of immutable receiver", .{});
                }
                const lv = try self.lvalueInfo(receiver);
                if (!recv_param.pointer.is_const and !lv.mutable) {
                    return self.fail(expr.loc, "cannot take address of immutable receiver", .{});
                }
                matched = true;
            } else if (recv_ty == .pointer and recv_param.eql(recv_ty.pointer.elem.*)) {
                matched = true;
            }
        }
        if (!matched) {
            const d2 = try self.typeDesc(recv_ty);
            return self.fail(expr.loc, "method '{s}' not found for type '{s}'", .{ name, d2 });
        }
        for (args, f.params[1..]) |arg, pty| {
            _ = try self.checkExprWith(arg, pty);
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .user = f.symbol });
        return f.ret;
    }

    fn methodReceiverMatches(self: *Sema, recv_param: Type, recv_ty: Type, receiver: *const ast.Expr) error{ Semantic, OutOfMemory }!bool {
        if (recv_param.isAssignableFrom(recv_ty)) return true;
        if (recv_param == .pointer and recv_ty.eql(recv_param.pointer.elem.*)) {
            if (!isLValueExpr(receiver)) return false;
            const lv = try self.lvalueInfo(receiver);
            if (!recv_param.pointer.is_const and !lv.mutable) return false;
            return true;
        }
        if (recv_ty == .pointer and recv_param.eql(recv_ty.pointer.elem.*)) return true;
        return false;
    }

    fn lookupTypeByName(self: *Sema, name: []const u8) ?Type {
        if (self.types.get(name)) |t| return t;
        if (std.mem.eql(u8, name, "bool")) return .bool_t;
        if (std.mem.eql(u8, name, "str")) return .str;
        if (std.mem.eql(u8, name, "usize")) return .{ .int = .{ .signed = false, .bits = 64 } };
        if (std.mem.eql(u8, name, "isize")) return .{ .int = .{ .signed = true, .bits = 64 } };
        if (std.mem.eql(u8, name, "std.mem.Allocator")) return .allocator;
        if (parseBuiltinIntTypeName(name)) |it| return .{ .int = it };
        if (parseBuiltinFloatTypeName(name)) |ft| return .{ .float = ft };
        return null;
    }

    fn checkOptionalStatic(self: *Sema, expr: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (std.mem.eql(u8, name, "unwrapOr")) {
            if (args.len != 2) return self.fail(expr.loc, "'Optional.unwrapOr' expects 2 arguments, found {d}", .{args.len});
            const ot = try self.checkExpr(args[0], null);
            if (ot != .optional_t) {
                const d = try self.typeDesc(ot);
                return self.fail(args[0].loc, "'Optional.unwrapOr' requires an Optional value, found '{s}'", .{d});
            }
            const payload = ot.optional_t.payload.*;
            _ = try self.checkExprWith(args[1], payload);
            return self.callPreludeGeneric(expr, "__klang_std_optional_unwrap_or", &.{payload}, args);
        }
        if (std.mem.eql(u8, name, "isSome") or std.mem.eql(u8, name, "isNone")) {
            if (args.len != 1) return self.fail(expr.loc, "'Optional.{s}' expects 1 argument, found {d}", .{ name, args.len });
            const ot = try self.checkExpr(args[0], null);
            if (ot != .optional_t) {
                const d = try self.typeDesc(ot);
                return self.fail(args[0].loc, "'Optional.{s}' requires an Optional value, found '{s}'", .{ name, d });
            }
            const payload = ot.optional_t.payload.*;
            const fn_name = if (std.mem.eql(u8, name, "isSome")) "__klang_std_optional_is_some" else "__klang_std_optional_is_none";
            return self.callPreludeGeneric(expr, fn_name, &.{payload}, args);
        }
        if (std.mem.eql(u8, name, "mapOr")) {
            if (args.len != 3) return self.fail(expr.loc, "'Optional.mapOr' expects 3 arguments, found {d}", .{args.len});
            const ot = try self.checkExpr(args[0], null);
            if (ot != .optional_t) {
                const d = try self.typeDesc(ot);
                return self.fail(args[0].loc, "'Optional.mapOr' requires an Optional value, found '{s}'", .{d});
            }
            const payload = ot.optional_t.payload.*;
            const ft_val = try self.checkExpr(args[2], null);
            if (ft_val != .func_t) {
                const d = try self.typeDesc(ft_val);
                return self.fail(args[2].loc, "'Optional.mapOr' requires a function value, found '{s}'", .{d});
            }
            const ft = ft_val.func_t;
            if (ft.params.len != 1 or !ft.params[0].eql(payload)) {
                const d1 = try self.typeDesc(payload);
                return self.fail(args[2].loc, "'Optional.mapOr' function must take exactly one argument of type '{s}'", .{d1});
            }
            if (ft.ret == .void) {
                return self.fail(args[2].loc, "'Optional.mapOr' function cannot return 'struct {{}}'", .{});
            }
            _ = try self.checkExprWith(args[1], ft.ret);
            return self.callPreludeGeneric(expr, "__klang_std_optional_map_or", &.{ payload, ft.ret }, args);
        }
        if (std.mem.eql(u8, name, "map")) {
            if (args.len != 2) return self.fail(expr.loc, "'Optional.map' expects 2 arguments, found {d}", .{args.len});
            const ot = try self.checkExpr(args[0], null);
            if (ot != .optional_t) {
                const d = try self.typeDesc(ot);
                return self.fail(args[0].loc, "'Optional.map' requires an Optional value, found '{s}'", .{d});
            }
            const payload = ot.optional_t.payload.*;
            const ft_val = try self.checkExpr(args[1], null);
            if (ft_val != .func_t) {
                const d = try self.typeDesc(ft_val);
                return self.fail(args[1].loc, "'Optional.map' requires a function value, found '{s}'", .{d});
            }
            const ft = ft_val.func_t;
            if (ft.params.len != 1 or !ft.params[0].eql(payload)) {
                const d1 = try self.typeDesc(payload);
                return self.fail(args[1].loc, "'Optional.map' function must take exactly one argument of type '{s}'", .{d1});
            }
            if (ft.ret == .void) {
                return self.fail(args[1].loc, "Optional.map function must not return struct {{}}", .{});
            }
            return self.callPreludeGeneric(expr, "__klang_std_optional_map", &.{ payload, ft.ret }, args);
        }
        return self.fail(expr.loc, "'Optional' has no static method '{s}' (supported: unwrapOr, map, isSome, isNone, mapOr)", .{name});
    }

    fn checkResultStatic(self: *Sema, expr: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (std.mem.eql(u8, name, "isOk") or std.mem.eql(u8, name, "isErr")) {
            if (args.len != 1) return self.fail(expr.loc, "'Result.{s}' expects 1 argument, found {d}", .{ name, args.len });
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.{s}' requires a Result value, found '{s}'", .{ name, d });
            }
            const ok_ty = rt.result_t.ok.*;
            const err_ty = rt.result_t.err.*;
            const fn_name = if (std.mem.eql(u8, name, "isOk")) "__klang_std_result_is_ok" else "__klang_std_result_is_err";
            return self.callPreludeGeneric(expr, fn_name, &.{ ok_ty, err_ty }, args);
        }
        if (std.mem.eql(u8, name, "unwrapOr")) {
            if (args.len != 2) return self.fail(expr.loc, "'Result.unwrapOr' expects 2 arguments, found {d}", .{args.len});
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.unwrapOr' requires a Result value, found '{s}'", .{d});
            }
            const ok_ty = rt.result_t.ok.*;
            if (ok_ty == .void) {
                return self.fail(args[0].loc, "'Result.unwrapOr' requires a non-void ok type", .{});
            }
            _ = try self.checkExprWith(args[1], ok_ty);
            return self.callPreludeGeneric(expr, "__klang_std_result_unwrap_or", &.{ ok_ty, rt.result_t.err.* }, args);
        }
        if (std.mem.eql(u8, name, "toOptional")) {
            if (args.len != 1) return self.fail(expr.loc, "'Result.toOptional' expects 1 argument, found {d}", .{args.len});
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.toOptional' requires a Result value, found '{s}'", .{d});
            }
            const ok_ty = rt.result_t.ok.*;
            if (ok_ty == .void) {
                return self.fail(args[0].loc, "'Result.toOptional' requires a non-void ok type", .{});
            }
            return self.callPreludeGeneric(expr, "__klang_std_result_to_optional", &.{ ok_ty, rt.result_t.err.* }, args);
        }
        if (std.mem.eql(u8, name, "map")) {
            if (args.len != 2) return self.fail(expr.loc, "'Result.map' expects 2 arguments, found {d}", .{args.len});
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.map' requires a Result value, found '{s}'", .{d});
            }
            const ok_ty = rt.result_t.ok.*;
            const err_ty = rt.result_t.err.*;
            if (ok_ty == .void) {
                return self.fail(args[0].loc, "'Result.map' requires a non-void ok type", .{});
            }
            const ft_val = try self.checkExpr(args[1], null);
            if (ft_val != .func_t) {
                const d = try self.typeDesc(ft_val);
                return self.fail(args[1].loc, "'Result.map' requires a function value, found '{s}'", .{d});
            }
            const ft = ft_val.func_t;
            if (ft.params.len != 1 or !ft.params[0].eql(ok_ty)) {
                const d1 = try self.typeDesc(ok_ty);
                return self.fail(args[1].loc, "'Result.map' function must take exactly one argument of type '{s}'", .{d1});
            }
            if (ft.ret == .void) {
                return self.fail(args[1].loc, "Result.map function must not return struct {{}}", .{});
            }
            return self.callPreludeGeneric(expr, "__klang_std_result_map", &.{ ok_ty, err_ty, ft.ret }, args);
        }
        if (std.mem.eql(u8, name, "map_err")) {
            if (args.len != 2) return self.fail(expr.loc, "'Result.map_err' expects 2 arguments, found {d}", .{args.len});
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.map_err' requires a Result value, found '{s}'", .{d});
            }
            const ok_ty = rt.result_t.ok.*;
            const err_ty = rt.result_t.err.*;
            const ft_val = try self.checkExpr(args[1], null);
            if (ft_val != .func_t) {
                const d = try self.typeDesc(ft_val);
                return self.fail(args[1].loc, "'Result.map_err' requires a function value, found '{s}'", .{d});
            }
            const ft = ft_val.func_t;
            if (ft.params.len != 1 or !ft.params[0].eql(err_ty)) {
                const d1 = try self.typeDesc(err_ty);
                return self.fail(args[1].loc, "'Result.map_err' function must take exactly one argument of type '{s}'", .{d1});
            }
            if (ft.ret == .void) {
                return self.fail(args[1].loc, "Result.map_err function must not return struct {{}}", .{});
            }
            return self.callPreludeGeneric(expr, "__klang_std_result_map_err", &.{ ok_ty, err_ty, ft.ret }, args);
        }
        if (std.mem.eql(u8, name, "or_else")) {
            if (args.len != 2) return self.fail(expr.loc, "'Result.or_else' expects 2 arguments, found {d}", .{args.len});
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.or_else' requires a Result value, found '{s}'", .{d});
            }
            const ok_ty = rt.result_t.ok.*;
            const err_ty = rt.result_t.err.*;
            if (ok_ty == .void) {
                return self.fail(args[0].loc, "'Result.or_else' requires a non-void ok type", .{});
            }
            const ft_val = try self.checkExpr(args[1], null);
            if (ft_val != .func_t) {
                const d = try self.typeDesc(ft_val);
                return self.fail(args[1].loc, "'Result.or_else' requires a function value, found '{s}'", .{d});
            }
            const ft = ft_val.func_t;
            if (ft.params.len != 1 or !ft.params[0].eql(err_ty)) {
                const d1 = try self.typeDesc(err_ty);
                return self.fail(args[1].loc, "'Result.or_else' function must take exactly one argument of type '{s}'", .{d1});
            }
            if (ft.ret != .result_t or !ft.ret.result_t.ok.*.eql(ok_ty)) {
                const d1 = try self.typeDesc(ok_ty);
                const d2 = try self.typeDesc(ft.ret);
                return self.fail(args[1].loc, "'Result.or_else' function must return 'Result({s}, F)', found '{s}'", .{ d1, d2 });
            }
            return self.callPreludeGeneric(expr, "__klang_std_result_or_else", &.{ ok_ty, err_ty, ft.ret.result_t.err.* }, args);
        }
        if (std.mem.eql(u8, name, "context")) {
            if (args.len != 2) return self.fail(expr.loc, "'Result.context' expects 2 arguments, found {d}", .{args.len});
            const rt = try self.checkExpr(args[0], null);
            if (rt != .result_t) {
                const d = try self.typeDesc(rt);
                return self.fail(args[0].loc, "'Result.context' requires a Result value, found '{s}'", .{d});
            }
            const ok_ty = rt.result_t.ok.*;
            const ctx_ty = try self.checkExpr(args[1], null);
            const ctx_allowed = ctx_ty == .error_set or ctx_ty == .str or ctx_ty == .struct_t;
            if (!ctx_allowed) {
                const d = try self.typeDesc(ctx_ty);
                return self.fail(args[1].loc, "'Result.context' requires an error value, found '{s}'", .{d});
            }
            return self.callPreludeGeneric(expr, "__klang_std_result_context", &.{ ok_ty, rt.result_t.err.*, ctx_ty }, args);
        }
        return self.fail(expr.loc, "'Result' has no static method '{s}' (supported: map, map_err, or_else, context, isOk, isErr, unwrapOr, toOptional)", .{name});
    }

    fn makeOptionalOf(self: *Sema, payload: Type) error{OutOfMemory}!Type {
        const info = try self.allocator.create(OptionalInfo);
        info.* = .{ .payload = try self.allocType(payload) };
        return .{ .optional_t = info };
    }

    fn makeFuncTypeOf(self: *Sema, params: []const Type, ret: Type) error{OutOfMemory}!Type {
        const info = try self.allocator.create(FuncType);
        const ps = try self.allocator.alloc(Type, params.len);
        for (params, 0..) |p, i| ps[i] = p;
        info.* = .{ .params = ps, .ret = ret };
        return .{ .func_t = info };
    }

    fn checkMemPrimitive(self: *Sema, expr: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const u8_ptr = Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } };
        if (std.mem.eql(u8, name, "__klang_prim_mem_allocator_init")) {
            if (args.len != 4) return self.fail(expr.loc, "memory primitive expects 4 arguments, found {d}", .{args.len});
            const opt_ptr = try self.makeOptionalOf(u8_ptr);
            _ = try self.checkExprWith(args[0], u8_ptr);
            const alloc_ft = try self.makeFuncTypeOf(&.{ u8_ptr, usize_ty }, opt_ptr);
            _ = try self.checkExprWith(args[1], alloc_ft);
            const free_ft = try self.makeFuncTypeOf(&.{ u8_ptr, u8_ptr }, .void);
            _ = try self.checkExprWith(args[2], free_ft);
            const realloc_ft = try self.makeFuncTypeOf(&.{ u8_ptr, u8_ptr, usize_ty }, opt_ptr);
            _ = try self.checkExprWith(args[3], realloc_ft);
            try self.checked.call_targets.put(self.allocator, expr, .allocator_init);
            return .allocator;
        }
        if (std.mem.eql(u8, name, "__klang_prim_mem_sizeof")) {
            if (args.len != 1) return self.fail(expr.loc, "memory sizeof primitive expects 1 argument, found {d}", .{args.len});
            const tname = switch (args[0].kind) {
                .ident => |n| n,
                else => return self.fail(args[0].loc, "memory sizeof primitive expects a type name", .{}),
            };
            const elem = self.lookupTypeByName(tname) orelse return self.fail(args[0].loc, "unknown type '{s}'", .{tname});
            try self.checked.call_targets.put(self.allocator, expr, .{ .mem_sizeof = elem });
            return usize_ty;
        }
        if (std.mem.eql(u8, name, "__klang_prim_mem_slice_ptr")) {
            if (args.len != 2) return self.fail(expr.loc, "memory slice pointer primitive expects 2 arguments, found {d}", .{args.len});
            const tname = switch (args[0].kind) {
                .ident => |n| n,
                else => return self.fail(args[0].loc, "memory slice pointer primitive expects a type name", .{}),
            };
            const elem = self.lookupTypeByName(tname) orelse return self.fail(args[0].loc, "unknown type '{s}'", .{tname});
            const s_ty = try self.checkExpr(args[1], null);
            if (s_ty != .slice) return self.fail(args[1].loc, "memory slice pointer primitive expects a slice", .{});
            try self.checked.call_targets.put(self.allocator, expr, .{ .mem_slice_ptr = elem });
            return .{ .pointer = .{ .elem = try self.allocType(elem), .is_const = false } };
        }
        if (std.mem.eql(u8, name, "__klang_prim_mem_raw_to_slice")) {
            if (args.len != 3) return self.fail(expr.loc, "memory raw slice primitive expects 3 arguments, found {d}", .{args.len});
            const tname = switch (args[0].kind) {
                .ident => |n| n,
                else => return self.fail(args[0].loc, "memory raw slice primitive expects a type name", .{}),
            };
            const elem = self.lookupTypeByName(tname) orelse return self.fail(args[0].loc, "unknown type '{s}'", .{tname});
            _ = try self.checkExprWith(args[1], .{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } });
            _ = try self.checkExprWith(args[2], usize_ty);
            try self.checked.call_targets.put(self.allocator, expr, .{ .mem_raw_to_slice = elem });
            return .{ .slice = .{ .elem = try self.allocType(elem), .is_const = false } };
        }
        if (std.mem.eql(u8, name, "__klang_prim_mem_alloc_bytes")) {
            if (args.len != 2) return self.fail(expr.loc, "memory alloc primitive expects 2 arguments, found {d}", .{args.len});
            _ = try self.checkExprWith(args[0], .allocator);
            _ = try self.checkExprWith(args[1], usize_ty);
            try self.checked.call_targets.put(self.allocator, expr, .mem_alloc_bytes);
            return self.makeOptionalOf(u8_ptr);
        }
        if (std.mem.eql(u8, name, "__klang_prim_mem_realloc_bytes")) {
            if (args.len != 3) return self.fail(expr.loc, "memory realloc primitive expects 3 arguments, found {d}", .{args.len});
            _ = try self.checkExprWith(args[0], .allocator);
            const old_ty = try self.checkExpr(args[1], null);
            if (old_ty != .pointer) return self.fail(args[1].loc, "memory realloc primitive expects a pointer", .{});
            _ = try self.checkExprWith(args[2], usize_ty);
            try self.checked.call_targets.put(self.allocator, expr, .mem_realloc_bytes);
            return self.makeOptionalOf(u8_ptr);
        }
        if (std.mem.eql(u8, name, "__klang_prim_mem_free")) {
            if (args.len != 2) return self.fail(expr.loc, "memory free primitive expects 2 arguments, found {d}", .{args.len});
            _ = try self.checkExprWith(args[0], .allocator);
            const v_ty = try self.checkExpr(args[1], null);
            if (v_ty != .slice and v_ty != .pointer and v_ty != .str) {
                return self.fail(args[1].loc, "memory free primitive expects a slice or pointer", .{});
            }
            try self.checked.call_targets.put(self.allocator, expr, .mem_free);
            return .void;
        }
        return self.fail(expr.loc, "unknown memory primitive '{s}'", .{name});
    }

    fn checkAllocatorInit(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 4) {
            return self.fail(expr.loc, "'std.mem.Allocator.init' expects 4 arguments, found {d}", .{args.len});
        }
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const u8_ptr = Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } };
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const opt_ptr = try self.makeOptionalOf(u8_ptr);
        _ = try self.checkExprWith(args[0], u8_ptr);
        const alloc_ft = try self.makeFuncTypeOf(&.{ u8_ptr, usize_ty }, opt_ptr);
        _ = try self.checkExprWith(args[1], alloc_ft);
        const free_ft = try self.makeFuncTypeOf(&.{ u8_ptr, u8_ptr }, .void);
        _ = try self.checkExprWith(args[2], free_ft);
        const realloc_ft = try self.makeFuncTypeOf(&.{ u8_ptr, u8_ptr, usize_ty }, opt_ptr);
        _ = try self.checkExprWith(args[3], realloc_ft);
        return self.callPreludeFunction(expr, "__klang_std_mem_Allocator_init", args);
    }

    fn checkAllocatorAlloc(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) {
            return self.fail(expr.loc, "'Allocator.alloc' expects 2 arguments, found {d}", .{args.len});
        }
        const tname = switch (args[0].kind) {
            .ident => |n| n,
            else => return self.fail(args[0].loc, "'Allocator.alloc' expects a type name as first argument", .{}),
        };
        const elem = self.lookupTypeByName(tname) orelse return self.fail(args[0].loc, "unknown type '{s}'", .{tname});
        if (self.types.contains(tname) and !self.typeVisible(tname)) {
            return self.fail(args[0].loc, "type '{s}' is private to its file", .{tname});
        }
        if (elem == .void) {
            return self.fail(args[0].loc, "'Allocator.alloc' cannot allocate 'struct {{}}'", .{});
        }
        _ = try self.checkExprWith(args[1], .{ .int = .{ .signed = false, .bits = 64 } });
        return self.callPreludeGenericMethodSkip(expr, "__klang_std_mem_Allocator_alloc", &.{elem}, receiver, args, 1);
    }

    fn resolveAllocElemArg(self: *Sema, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const tname = switch (args[0].kind) {
            .ident => |n| n,
            else => return self.fail(args[0].loc, "'Allocator' method expects a type name as first argument", .{}),
        };
        const elem = self.lookupTypeByName(tname) orelse return self.fail(args[0].loc, "unknown type '{s}'", .{tname});
        if (self.types.contains(tname) and !self.typeVisible(tname)) {
            return self.fail(args[0].loc, "type '{s}' is private to its file", .{tname});
        }
        if (elem == .void) return self.fail(args[0].loc, "'Allocator' cannot allocate 'struct {{}}'", .{});
        return elem;
    }

    fn makeAllocVoidResult(self: *Sema) error{OutOfMemory}!Type {
        const err_ty = self.types.get("AllocError").?;
        const info = try self.allocator.create(ResultInfo);
        info.* = .{ .ok = try self.allocType(.void), .err = try self.allocType(err_ty) };
        return .{ .result_t = info };
    }

    fn arrayListElem(self: *const Sema, t: Type) ?Type {
        _ = self;
        if (t != .struct_t) return null;
        const si = t.struct_t;
        if (!std.mem.startsWith(u8, si.name, "__klang.ArrayList_")) return null;
        if (si.fields.len != 4) return null;
        const ptr_ty = si.fields[0].ty.*;
        if (ptr_ty != .pointer) return null;
        return ptr_ty.pointer.elem.*;
    }

    fn arrayListUnmanagedElem(self: *const Sema, t: Type) ?Type {
        _ = self;
        if (t != .struct_t) return null;
        const si = t.struct_t;
        if (!std.mem.startsWith(u8, si.name, "__klang.ArrayListUnmanaged_")) return null;
        if (si.fields.len != 3) return null;
        const ptr_ty = si.fields[0].ty.*;
        if (ptr_ty != .pointer) return null;
        return ptr_ty.pointer.elem.*;
    }

    fn makeArrayListUnmanagedType(self: *Sema, elem: Type) error{OutOfMemory}!Type {
        const key = try self.typeDesc(elem);
        if (self.array_list_unmanaged_cache.get(key)) |t| return t;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.ArrayListUnmanaged_{d}", .{self.next_list_id});
        self.next_list_id += 1;
        const ptr_ty = Type{ .pointer = .{ .elem = try self.allocType(elem), .is_const = false } };
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const fields = try self.allocator.alloc(StructField, 3);
        fields[0] = .{ .name = "ptr", .ty = try self.allocType(ptr_ty) };
        fields[1] = .{ .name = "len", .ty = try self.allocType(usize_ty) };
        fields[2] = .{ .name = "cap", .ty = try self.allocType(usize_ty) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = name, .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        try self.array_list_unmanaged_cache.put(self.allocator, key, t);
        return t;
    }

    fn makeArrayListType(self: *Sema, elem: Type) error{OutOfMemory}!Type {
        const key = try self.typeDesc(elem);
        if (self.array_list_cache.get(key)) |t| return t;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.ArrayList_{d}", .{self.next_list_id});
        self.next_list_id += 1;
        const ptr_ty = Type{ .pointer = .{ .elem = try self.allocType(elem), .is_const = false } };
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const fields = try self.allocator.alloc(StructField, 4);
        fields[0] = .{ .name = "ptr", .ty = try self.allocType(ptr_ty) };
        fields[1] = .{ .name = "len", .ty = try self.allocType(usize_ty) };
        fields[2] = .{ .name = "cap", .ty = try self.allocType(usize_ty) };
        fields[3] = .{ .name = "allocator", .ty = try self.allocType(.allocator) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = name, .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        try self.array_list_cache.put(self.allocator, key, t);
        return t;
    }

    fn makeAllocResult(self: *Sema, elem: Type) error{OutOfMemory}!Type {
        const slice_ty = Type{ .slice = .{ .elem = try self.allocType(elem), .is_const = false } };
        const err_ty = self.types.get("AllocError").?;
        const info = try self.allocator.create(ResultInfo);
        info.* = .{ .ok = try self.allocType(slice_ty), .err = try self.allocType(err_ty) };
        return .{ .result_t = info };
    }

    fn makeTupleType(self: *Sema, elems: []const Type) error{OutOfMemory}!Type {
        var key_buf: std.ArrayList(u8) = .empty;
        for (elems, 0..) |elem, i| {
            if (i > 0) try key_buf.append(self.allocator, ',');
            try key_buf.appendSlice(self.allocator, try self.typeDesc(elem));
        }
        const key = try key_buf.toOwnedSlice(self.allocator);
        if (self.tuple_cache.get(key)) |t| return t;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.tuple.{d}", .{self.next_tuple_id});
        self.next_tuple_id += 1;
        const fields = try self.allocator.alloc(StructField, elems.len);
        for (elems, 0..) |elem, i| {
            const fname = try std.fmt.allocPrint(self.allocator, "{d}", .{i});
            fields[i] = .{ .name = fname, .ty = try self.allocType(elem) };
        }
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = name, .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        try self.tuple_cache.put(self.allocator, key, t);
        return t;
    }

    const ResolvedIterSource = struct {
        info: IterSourceInfo,
        field_types: [2]Type = .{ .void, .void },
        field_count: usize = 1,
    };

    const IterMethod = struct {
        symbol: []const u8,
        recv: IterRecvKind,
        recv_ty: Type,
        ret: Type,
    };

    fn findIterMethod(self: *Sema, ty: Type, name: []const u8) error{OutOfMemory}!?IterMethod {
        for (self.funcs.items) |*f| {
            if (!std.mem.eql(u8, f.name, name)) continue;
            if (!self.isVisible(f.file_id, f.is_pub)) continue;
            if (f.params.len != 1) continue;
            const p0 = f.params[0];
            if (p0.eql(ty)) return .{ .symbol = f.symbol, .recv = .value, .recv_ty = p0, .ret = f.ret };
            if (p0 == .pointer and p0.pointer.elem.*.eql(ty)) {
                return .{ .symbol = f.symbol, .recv = if (p0.pointer.is_const) .ptr_const else .ptr, .recv_ty = p0, .ret = f.ret };
            }
            if (ty == .pointer and p0.eql(ty.pointer.elem.*)) {
                return .{ .symbol = f.symbol, .recv = .deref_value, .recv_ty = p0, .ret = f.ret };
            }
        }
        return null;
    }

    fn stdIterNextHelperName(si: *const StructInfo) ?[]const u8 {
        const origin = si.generic_origin orelse return null;
        if (std.mem.eql(u8, origin, "__klang_std_iter_Zip")) return "__klang_std_iter_Zip_next";
        if (std.mem.eql(u8, origin, "__klang_std_iter_Enumerate")) return "__klang_std_iter_Enumerate_next";
        if (std.mem.eql(u8, origin, "__klang_std_iter_Filter")) return "__klang_std_iter_Filter_next";
        if (std.mem.eql(u8, origin, "__klang_std_iter_Map")) return "__klang_std_iter_Map_next";
        if (std.mem.eql(u8, origin, "__klang_std_iter_Take")) return "__klang_std_iter_Take_next";
        if (std.mem.eql(u8, origin, "__klang_std_iter_Skip")) return "__klang_std_iter_Skip_next";
        return null;
    }

    fn stdIterElem(si: *const StructInfo) ?Type {
        if (stdIterNextHelperName(si) == null) return null;
        if (si.generic_args.len == 0) return null;
        return switch (si.generic_args[si.generic_args.len - 1]) {
            .type_arg => |t| t,
            else => null,
        };
    }

    fn stdIterTypeArgs(self: *Sema, si: *const StructInfo) error{OutOfMemory}![]const Type {
        const out = try self.allocator.alloc(Type, si.generic_args.len);
        for (si.generic_args, 0..) |arg, i| {
            out[i] = switch (arg) {
                .type_arg => |t| t,
                else => unreachable,
            };
        }
        return out;
    }

    fn instantiatePreludeGeneric(
        self: *Sema,
        name: []const u8,
        type_args: []const Type,
        loc: ast.Loc,
    ) error{ Semantic, OutOfMemory }!usize {
        var generic_index: ?usize = null;
        for (self.generic_funcs.items, 0..) |g, gi| {
            if (std.mem.eql(u8, g.name, name)) {
                generic_index = gi;
                break;
            }
        }
        const gi = generic_index orelse return self.fail(loc, "missing embedded std function '{s}'", .{name});
        const g = self.generic_funcs.items[gi];
        if (type_args.len != g.type_params.len) {
            return self.fail(loc, "embedded std function '{s}' expects {d} type argument(s), found {d}", .{ name, g.type_params.len, type_args.len });
        }
        const comptime_args = try self.allocator.alloc(ComptimeArg, type_args.len);
        var subst: ast.TypeSubst = .{};
        for (g.type_params, type_args, 0..) |tp, ty, i| {
            if (tp.kind != .type_param) {
                return self.fail(loc, "embedded std function '{s}' requires type parameters", .{name});
            }
            const tname = try self.registerInferredTypeName(ty);
            comptime_args[i] = .{ .type_arg = ty };
            try subst.types.put(self.allocator, tp.name, tname);
        }
        return self.instantiateGenericFunc(gi, comptime_args, &subst, loc);
    }

    fn resolveIterSource(self: *Sema, arg: *const ast.Expr) error{ Semantic, OutOfMemory }!?ResolvedIterSource {
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        if (arg.kind == .range) {
            const r = arg.kind.range;
            const start = r.start orelse return self.fail(arg.loc, "range requires a start value", .{});
            const end = r.end orelse return self.fail(arg.loc, "range requires an end value", .{});
            const rt = try self.checkNumPair(start, end, null);
            if (rt != .int) {
                const d = try self.typeDesc(rt);
                return self.fail(arg.loc, "range requires integer bounds, found '{s}'", .{d});
            }
            try self.checked.expr_types.put(self.allocator, arg, rt);
            const elem = try self.allocType(rt);
            return .{ .info = .{ .kind = .range, .elem = elem }, .field_types = .{ rt, rt }, .field_count = 2 };
        }
        const t = self.checked.expr_types.get(arg) orelse try self.checkExpr(arg, null);
        switch (t) {
            .array => |a| {
                const slice_ty = if (isU8(a.elem.*)) Type.str else Type{ .slice = .{ .elem = a.elem, .is_const = true } };
                return .{ .info = .{ .kind = .slice, .elem = a.elem, .slice_ty = slice_ty }, .field_types = .{ slice_ty, usize_ty }, .field_count = 2 };
            },
            .slice => {
                return .{ .info = .{ .kind = .slice, .elem = try self.allocType(t.slice.elem.*), .slice_ty = t }, .field_types = .{ t, usize_ty }, .field_count = 2 };
            },
            .str => {
                const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
                return .{ .info = .{ .kind = .slice, .elem = try self.allocType(u8_ty), .slice_ty = .str }, .field_types = .{ .str, usize_ty }, .field_count = 2 };
            },
            .struct_t => {
                if (stdIterNextHelperName(t.struct_t)) |helper_name| {
                    const targs = try self.stdIterTypeArgs(t.struct_t);
                    const fi = try self.instantiatePreludeGeneric(helper_name, targs, arg.loc);
                    const nf = self.funcs.items[fi];
                    if (nf.ret != .optional_t or nf.params.len != 1) {
                        return self.fail(arg.loc, "invalid embedded std iterator helper '{s}'", .{helper_name});
                    }
                    return .{ .info = .{
                        .kind = .custom,
                        .elem = try self.allocType(nf.ret.optional_t.payload.*),
                        .iter_ty = t,
                        .needs_iterate = false,
                        .next_symbol = nf.symbol,
                        .next_recv = .ptr,
                        .next_recv_ty = nf.params[0],
                    }, .field_types = .{ t, t }, .field_count = 1 };
                }
                if (self.iter_types.get(t.struct_t)) |ii| {
                    return .{ .info = .{ .kind = .custom, .elem = ii.elem, .iter_ty = t, .is_builtin_iter = true }, .field_types = .{ t, t }, .field_count = 1 };
                }
                if (try self.findIterMethod(t, "iterate")) |im| {
                    if (try self.findIterMethod(im.ret, "next")) |nm| {
                        if (nm.ret != .optional_t) {
                            const d = try self.typeDesc(nm.ret);
                            return self.fail(arg.loc, "iterator method 'next' must return Optional(T), found '{s}'", .{d});
                        }
                        return .{ .info = .{
                            .kind = .custom,
                            .elem = try self.allocType(nm.ret.optional_t.payload.*),
                            .iter_ty = im.ret,
                            .needs_iterate = true,
                            .iterate_symbol = im.symbol,
                            .iterate_recv = im.recv,
                            .iterate_recv_ty = im.recv_ty,
                            .next_symbol = nm.symbol,
                            .next_recv = nm.recv,
                            .next_recv_ty = nm.recv_ty,
                        }, .field_types = .{ im.ret, im.ret }, .field_count = 1 };
                    }
                    const id = try self.typeDesc(im.ret);
                    return self.fail(arg.loc, "iterator type '{s}' is missing method 'next'", .{id});
                }
                if (try self.findIterMethod(t, "next")) |nm| {
                    if (nm.ret != .optional_t) {
                        const d = try self.typeDesc(nm.ret);
                        return self.fail(arg.loc, "iterator method 'next' must return Optional(T), found '{s}'", .{d});
                    }
                    return .{ .info = .{
                        .kind = .custom,
                        .elem = try self.allocType(nm.ret.optional_t.payload.*),
                        .iter_ty = t,
                        .needs_iterate = false,
                        .next_symbol = nm.symbol,
                        .next_recv = nm.recv,
                        .next_recv_ty = nm.recv_ty,
                    }, .field_types = .{ t, t }, .field_count = 1 };
                }
            },
            else => {},
        }
        return null;
    }

    fn makeIterType(
        self: *Sema,
        a_res: ResolvedIterSource,
    ) error{OutOfMemory}!Type {
        const name = try std.fmt.allocPrint(self.allocator, "__klang.iter.source.{d}", .{self.next_iter_id});
        self.next_iter_id += 1;
        var fields: std.ArrayList(StructField) = .empty;
        var a_info = a_res.info;
        a_info.state_field = fields.items.len;
        try fields.append(self.allocator, .{ .name = "a_state", .ty = try self.allocType(a_res.field_types[0]) });
        if (a_res.field_count > 1) {
            a_info.aux_field = fields.items.len;
            try fields.append(self.allocator, .{ .name = "a_aux", .ty = try self.allocType(a_res.field_types[1]) });
        }
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = name, .fields = try fields.toOwnedSlice(self.allocator), .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const ii = try self.allocator.create(IterInfo);
        ii.* = .{
            .elem = a_res.info.elem,
            .a = a_info,
        };
        try self.iter_types.put(self.allocator, info, ii);
        try self.checked.iter_infos.put(self.allocator, info, ii);
        return .{ .struct_t = info };
    }

    fn makeSpawnType(self: *Sema, name: []const u8) error{OutOfMemory}!Type {
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const fields = try self.allocator.alloc(StructField, 2);
        fields[0] = .{ .name = "ctx", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        fields[1] = .{ .name = "tid", .ty = try self.allocType(usize_ty) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = name, .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        return Type{ .struct_t = info };
    }

    fn getThreadType(self: *Sema) error{OutOfMemory}!Type {
        if (self.thread_type) |t| return t;
        const t = try self.makeSpawnType("__klang.thread");
        self.thread_type = t;
        return t;
    }

    fn getCoroutineType(self: *Sema) error{OutOfMemory}!Type {
        if (self.coroutine_type) |t| return t;
        const t = try self.makeSpawnType("__klang.coroutine");
        self.coroutine_type = t;
        return t;
    }

    fn getTaskType(self: *Sema) error{OutOfMemory}!Type {
        if (self.task_type) |t| return t;
        const t = try self.makeSpawnType("__klang.task");
        self.task_type = t;
        return t;
    }

    fn makeTaskType(self: *Sema, elem: Type, loc: ast.Loc) error{OutOfMemory}!Type {
        _ = loc;
        const key = try self.typeDesc(elem);
        if (self.task_cache.get(key)) |t| return t;
        const name = try std.fmt.allocPrint(self.allocator, "__klang.task.{d}", .{self.next_task_id});
        self.next_task_id += 1;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const fields = try self.allocator.alloc(StructField, 3);
        fields[0] = .{ .name = "ctx", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        fields[1] = .{ .name = "tid", .ty = try self.allocType(Type{ .int = .{ .signed = false, .bits = 64 } }) };
        const stored_elem = if (elem == .void) u8_ty else elem;
        fields[2] = .{ .name = "elem", .ty = try self.allocType(stored_elem) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = name, .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        try self.checked.task_elems.put(self.allocator, info, elem);
        const t = Type{ .struct_t = info };
        try self.task_cache.put(self.allocator, key, t);
        return t;
    }

    fn makeChannelType(self: *Sema, elem: Type, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        if (elem == .void) return self.fail(loc, "'std.sync.Channel' element type cannot be 'struct {{}}'", .{});
        const key = try self.typeDesc(elem);
        if (self.channel_cache.get(key)) |t| return t;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const fields = try self.allocator.alloc(StructField, 2);
        fields[0] = .{ .name = "inner", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        fields[1] = .{ .name = "elem", .ty = try self.allocType(elem) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = try std.fmt.allocPrint(self.allocator, "__klang.channel.{d}", .{self.next_channel_id}), .fields = fields, .loc = loc, .file_id = 0, .is_pub = true };
        self.next_channel_id += 1;
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        try self.channel_cache.put(self.allocator, key, t);
        return t;
    }

    fn makeFutureType(self: *Sema, elem: Type, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        if (elem == .void) return self.fail(loc, "std.async.Future payload cannot be struct {{}}", .{});
        const key = try self.typeDesc(elem);
        if (self.future_cache.get(key)) |t| return t;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const fields = try self.allocator.alloc(StructField, 3);
        fields[0] = .{ .name = "cell", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        fields[1] = .{ .name = "elem", .ty = try self.allocType(elem) };
        fields[2] = .{ .name = "state", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = try std.fmt.allocPrint(self.allocator, "__klang.future.{d}", .{self.next_future_id}), .fields = fields, .loc = loc, .file_id = 0, .is_pub = true };
        self.next_future_id += 1;
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        try self.future_cache.put(self.allocator, key, t);
        return t;
    }

    fn makeAtomicType(self: *Sema, elem: Type, loc: ast.Loc) error{ Semantic, OutOfMemory }!Type {
        const ok_int = elem == .int and elem.int.bits <= 128;
        const ok_float = elem == .float and elem.float.bits <= 64;
        if (!ok_int and !ok_float) {
            const d = try self.typeDesc(elem);
            return self.fail(loc, "'std.sync.Atomic' requires an integer type up to 128 bits or a floating-point type up to 64 bits, found '{s}'", .{d});
        }
        const key = try self.typeDesc(elem);
        if (self.atomic_cache.get(key)) |t| return t;
        const fields = try self.allocator.alloc(StructField, 1);
        fields[0] = .{ .name = "value", .ty = try self.allocType(elem) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = try std.fmt.allocPrint(self.allocator, "__klang.atomic.{s}", .{key}), .fields = fields, .loc = loc, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        try self.atomic_cache.put(self.allocator, key, t);
        return t;
    }

    fn getBuildType(self: *Sema) error{OutOfMemory}!Type {
        if (self.build_type) |t| return t;
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.build", .fields = &.{}, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.build_type = t;
        return t;
    }

    fn getBuildTargetType(self: *Sema) error{OutOfMemory}!Type {
        if (self.build_target_type) |t| return t;
        const fields = try self.allocator.alloc(StructField, 1);
        fields[0] = .{ .name = "triple", .ty = try self.allocType(.str), .is_pub = true, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.build.target", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.build_target_type = t;
        return t;
    }

    fn getBuildArtifactType(self: *Sema) error{OutOfMemory}!Type {
        if (self.build_artifact_type) |t| return t;
        const target_ty = try self.getBuildTargetType();
        const fields = try self.allocator.alloc(StructField, 3);
        fields[0] = .{ .name = "name", .ty = try self.allocType(.str), .is_pub = true, .file_id = 0 };
        fields[1] = .{ .name = "root_source_file", .ty = try self.allocType(.str), .is_pub = true, .file_id = 0 };
        fields[2] = .{ .name = "target", .ty = try self.allocType(target_ty), .is_pub = true, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.build.artifact", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.build_artifact_type = t;
        return t;
    }

    fn getBuildOptionsType(self: *Sema) error{OutOfMemory}!Type {
        if (self.build_options_type) |t| return t;
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.build.options", .fields = &.{}, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.build_options_type = t;
        return t;
    }

    fn getTestFailureType(self: *Sema) error{OutOfMemory}!Type {
        if (self.test_failure_ty) |t| return t;
        const u32_ty = Type{ .int = .{ .signed = false, .bits = 32 } };
        const fields = try self.allocator.alloc(StructField, 4);
        fields[0] = .{ .name = "message", .ty = try self.allocType(.str), .is_pub = true, .file_id = 0 };
        fields[1] = .{ .name = "file", .ty = try self.allocType(.str), .is_pub = true, .file_id = 0 };
        fields[2] = .{ .name = "line", .ty = try self.allocType(u32_ty), .is_pub = true, .file_id = 0 };
        fields[3] = .{ .name = "col", .ty = try self.allocType(u32_ty), .is_pub = true, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "std.testing.TestFailure", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.test_failure_ty = t;
        return t;
    }

    fn getTestingTType(self: *Sema) error{OutOfMemory}!Type {
        if (self.testing_t_ty) |t| return t;
        const tf_ty = try self.getTestFailureType();
        const list_ty = try self.makeArrayListType(tf_ty);
        const fields = try self.allocator.alloc(StructField, 2);
        fields[0] = .{ .name = "failed", .ty = try self.allocType(.bool_t), .is_pub = true, .file_id = 0 };
        fields[1] = .{ .name = "failures", .ty = try self.allocType(list_ty), .is_pub = true, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "std.testing.T", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.testing_t_ty = t;
        return t;
    }

    fn getTestingResultType(self: *Sema) error{OutOfMemory}!Type {
        if (self.testing_result_ty) |t| return t;
        const t = try self.makeStringResult(.void, self.types.get("TestError").?);
        self.testing_result_ty = t;
        return t;
    }

    fn getStringType(self: *Sema) error{OutOfMemory}!Type {
        if (self.string_type) |t| return t;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const bytes_ty = Type{ .slice = .{ .elem = try self.allocType(u8_ty), .is_const = false } };
        const fields = try self.allocator.alloc(StructField, 3);
        fields[0] = .{ .name = "bytes", .ty = try self.allocType(bytes_ty), .is_pub = false, .file_id = 0 };
        fields[1] = .{ .name = "cap", .ty = try self.allocType(usize_ty), .is_pub = false, .file_id = 0 };
        fields[2] = .{ .name = "allocator", .ty = try self.allocType(.allocator), .is_pub = false, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.string.String", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true, .display_name = "std.string.String" };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.string_type = t;
        return t;
    }

    fn getTextType(self: *Sema) error{OutOfMemory}!Type {
        if (self.text_type) |t| return t;
        const fields = try self.allocator.alloc(StructField, 1);
        fields[0] = .{ .name = "bytes", .ty = try self.allocType(.str), .is_pub = false, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.string.Text", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true, .display_name = "std.string.Text" };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.text_type = t;
        return t;
    }

    fn getCharsIterType(self: *Sema) error{OutOfMemory}!Type {
        if (self.chars_iter_type) |t| return t;
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const fields = try self.allocator.alloc(StructField, 2);
        fields[0] = .{ .name = "bytes", .ty = try self.allocType(.str), .is_pub = false, .file_id = 0 };
        fields[1] = .{ .name = "pos", .ty = try self.allocType(usize_ty), .is_pub = false, .file_id = 0 };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.string.CharsIterator", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true, .display_name = "std.string.CharsIterator" };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.chars_iter_type = t;
        return t;
    }

    fn makeStringResult(self: *Sema, ok: Type, err: Type) error{OutOfMemory}!Type {
        const info = try self.allocator.create(ResultInfo);
        info.* = .{ .ok = try self.allocType(ok), .err = try self.allocType(err) };
        return .{ .result_t = info };
    }

    fn getMutexType(self: *Sema) error{OutOfMemory}!Type {
        if (self.mutex_type) |t| return t;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const fields = try self.allocator.alloc(StructField, 1);
        fields[0] = .{ .name = "inner", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.mutex", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.mutex_type = t;
        return t;
    }

    fn getCondvarType(self: *Sema) error{OutOfMemory}!Type {
        if (self.condvar_type) |t| return t;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const fields = try self.allocator.alloc(StructField, 1);
        fields[0] = .{ .name = "inner", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.condvar", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.condvar_type = t;
        return t;
    }

    fn getRwLockType(self: *Sema) error{OutOfMemory}!Type {
        if (self.rwlock_type) |t| return t;
        const u8_ty = Type{ .int = .{ .signed = false, .bits = 8 } };
        const fields = try self.allocator.alloc(StructField, 1);
        fields[0] = .{ .name = "inner", .ty = try self.allocType(Type{ .pointer = .{ .elem = try self.allocType(u8_ty), .is_const = false } }) };
        const info = try self.allocator.create(StructInfo);
        info.* = .{ .name = "__klang.rwlock", .fields = fields, .loc = .{ .line = 1, .col = 1 }, .file_id = 0, .is_pub = true };
        try self.struct_infos.append(self.allocator, info);
        self.checked.structs = self.struct_infos.items;
        const t = Type{ .struct_t = info };
        self.rwlock_type = t;
        return t;
    }

    fn checkThreadSpawn(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        return self.checkSpawn(expr, args, false);
    }

    fn checkTaskSpawn(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        return self.checkSpawn(expr, args, true);
    }

    fn checkAsyncStart(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.async.start' expects 2 arguments, found {d}", .{args.len});
        const fv = try self.checkExpr(args[0], null);
        if (fv != .func_t) {
            const d = try self.typeDesc(fv);
            return self.fail(args[0].loc, "'std.async.start' requires a function value as first argument, found '{s}'", .{d});
        }
        const ft = fv.func_t;
        if (ft.ret != .result_t) {
            const d = try self.typeDesc(ft.ret);
            return self.fail(args[0].loc, "'std.async.start' worker must return 'Result(T, E)', found '{s}'", .{d});
        }
        const ok_ty = ft.ret.result_t.ok.*;
        if (ok_ty == .void) {
            return self.fail(args[0].loc, "std.async.Future payload cannot be struct {{}}", .{});
        }
        const expected_args = try self.makeTupleType(ft.params);
        const av = try self.checkExprWith(args[1], expected_args);
        const tsi = av.struct_t;
        if (ft.params.len != tsi.fields.len) {
            return self.fail(args[1].loc, "'std.async.start' function expects {d} argument(s), found {d}", .{ ft.params.len, tsi.fields.len });
        }
        for (ft.params, tsi.fields) |p, f| {
            if (!p.eql(f.ty.*)) {
                const d1 = try self.typeDesc(p);
                const d2 = try self.typeDesc(f.ty.*);
                return self.fail(args[1].loc, "'std.async.start' argument type mismatch: expected '{s}', found '{s}'", .{ d1, d2 });
            }
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .async_start = ok_ty });
        return self.makeFutureType(ok_ty, expr.loc);
    }

    fn checkAsyncMap(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.async.map' expects 2 arguments, found {d}", .{args.len});
        const recv_ty = try self.checkExpr(args[0], null);
        if (recv_ty != .struct_t or !std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(recv_ty);
            return self.fail(args[0].loc, "'std.async.map' expects a Future as first argument, found '{s}'", .{d});
        }
        const in_ty = recv_ty.struct_t.fields[1].ty.*;
        const fv = try self.checkExpr(args[1], null);
        if (fv != .func_t) {
            const d = try self.typeDesc(fv);
            return self.fail(args[1].loc, "'std.async.map' requires a function value as second argument, found '{s}'", .{d});
        }
        const ft = fv.func_t;
        if (ft.params.len != 1) {
            return self.fail(args[1].loc, "'std.async.map' function expects 1 argument, found {d}", .{ft.params.len});
        }
        if (!ft.params[0].eql(in_ty)) {
            const d1 = try self.typeDesc(in_ty);
            const d2 = try self.typeDesc(ft.params[0]);
            return self.fail(args[1].loc, "'std.async.map' function parameter type mismatch: expected '{s}', found '{s}'", .{ d1, d2 });
        }
        const out_ty = ft.ret;
        if (out_ty == .void) {
            return self.fail(args[1].loc, "std.async.map function must not return struct {{}}", .{});
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .async_map = out_ty });
        return self.makeFutureType(out_ty, expr.loc);
    }

    fn checkAsyncAndThen(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.async.andThen' expects 2 arguments, found {d}", .{args.len});
        const recv_ty = try self.checkExpr(args[0], null);
        if (recv_ty != .struct_t or !std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(recv_ty);
            return self.fail(args[0].loc, "'std.async.andThen' expects a Future as first argument, found '{s}'", .{d});
        }
        const in_ty = recv_ty.struct_t.fields[1].ty.*;
        const fv = try self.checkExpr(args[1], null);
        if (fv != .func_t) {
            const d = try self.typeDesc(fv);
            return self.fail(args[1].loc, "'std.async.andThen' requires a function value as second argument, found '{s}'", .{d});
        }
        const ft = fv.func_t;
        if (ft.params.len != 1) {
            return self.fail(args[1].loc, "'std.async.andThen' function expects 1 argument, found {d}", .{ft.params.len});
        }
        if (!ft.params[0].eql(in_ty)) {
            const d1 = try self.typeDesc(in_ty);
            const d2 = try self.typeDesc(ft.params[0]);
            return self.fail(args[1].loc, "'std.async.andThen' function parameter type mismatch: expected '{s}', found '{s}'", .{ d1, d2 });
        }
        if (ft.ret != .struct_t or !std.mem.startsWith(u8, ft.ret.struct_t.name, "__klang.future.")) {
            return self.fail(args[1].loc, "std.async.andThen function must return Future(U)", .{});
        }
        const out_ty = ft.ret.struct_t.fields[1].ty.*;
        try self.checked.call_targets.put(self.allocator, expr, .{ .async_and_then = out_ty });
        return ft.ret;
    }

    fn checkAsyncJoin(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.async.join' expects 2 arguments, found {d}", .{args.len});
        const t1 = try self.checkExpr(args[0], null);
        if (t1 != .struct_t or !std.mem.startsWith(u8, t1.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(t1);
            return self.fail(args[0].loc, "'std.async.join' expects a Future as first argument, found '{s}'", .{d});
        }
        const t2 = try self.checkExpr(args[1], null);
        if (t2 != .struct_t or !std.mem.startsWith(u8, t2.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(t2);
            return self.fail(args[1].loc, "'std.async.join' expects a Future as second argument, found '{s}'", .{d});
        }
        const e1 = t1.struct_t.fields[1].ty.*;
        const e2 = t2.struct_t.fields[1].ty.*;
        const elems = try self.allocator.alloc(Type, 2);
        elems[0] = e1;
        elems[1] = e2;
        const tuple_ty = try self.makeTupleType(elems);
        try self.checked.call_targets.put(self.allocator, expr, .{ .async_join = tuple_ty });
        return self.makeFutureType(tuple_ty, expr.loc);
    }

    fn checkAsyncRace(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.async.race' expects 2 arguments, found {d}", .{args.len});
        const t1 = try self.checkExpr(args[0], null);
        if (t1 != .struct_t or !std.mem.startsWith(u8, t1.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(t1);
            return self.fail(args[0].loc, "'std.async.race' expects a Future as first argument, found '{s}'", .{d});
        }
        const t2 = try self.checkExpr(args[1], null);
        if (t2 != .struct_t or !std.mem.startsWith(u8, t2.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(t2);
            return self.fail(args[1].loc, "'std.async.race' expects a Future as second argument, found '{s}'", .{d});
        }
        const e1 = t1.struct_t.fields[1].ty.*;
        const e2 = t2.struct_t.fields[1].ty.*;
        if (!e1.eql(e2)) {
            return self.fail(expr.loc, "std.async.race futures must have the same element type", .{});
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .async_race = e1 });
        return self.makeFutureType(e1, expr.loc);
    }

    fn checkAsyncRun(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 1) return self.fail(expr.loc, "'std.async.run' expects 1 argument, found {d}", .{args.len});
        const recv_ty = try self.checkExpr(args[0], null);
        if (recv_ty != .struct_t or !std.mem.startsWith(u8, recv_ty.struct_t.name, "__klang.future.")) {
            const d = try self.typeDesc(recv_ty);
            return self.fail(args[0].loc, "'std.async.run' expects a Future as first argument, found '{s}'", .{d});
        }
        const ok_ty = recv_ty.struct_t.fields[1].ty.*;
        const err_ty = self.types.get("AsyncError").?;
        const info = try self.allocator.create(ResultInfo);
        info.* = .{ .ok = try self.allocType(ok_ty), .err = try self.allocType(err_ty) };
        try self.checked.call_targets.put(self.allocator, expr, .{ .async_run = ok_ty });
        return .{ .result_t = info };
    }

    fn checkCoroutineSpawn(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        const api = "std.coroutine.start";
        if (args.len != 2) return self.fail(expr.loc, "'{s}' expects 2 arguments, found {d}", .{ api, args.len });
        const fv = try self.checkExpr(args[0], null);
        if (fv != .func_t) {
            const d = try self.typeDesc(fv);
            return self.fail(args[0].loc, "'{s}' requires a function value as first argument, found '{s}'", .{ api, d });
        }
        const ft = fv.func_t;
        const expected_args = try self.makeTupleType(ft.params);
        const av = try self.checkExprWith(args[1], expected_args);
        const tsi = av.struct_t;
        if (ft.params.len != tsi.fields.len) {
            return self.fail(args[1].loc, "'{s}' function expects {d} argument(s), found {d}", .{ api, ft.params.len, tsi.fields.len });
        }
        for (ft.params, tsi.fields) |p, f| {
            if (!p.eql(f.ty.*)) {
                const d1 = try self.typeDesc(p);
                const d2 = try self.typeDesc(f.ty.*);
                return self.fail(args[1].loc, "'{s}' argument type mismatch: expected '{s}', found '{s}'", .{ api, d1, d2 });
            }
        }
        if (ft.ret != .result_t or ft.ret.result_t.ok.* != .void) {
            const d = try self.typeDesc(ft.ret);
            return self.fail(args[0].loc, "'{s}' worker must return 'Result(struct {{}}, E)', found '{s}'", .{ api, d });
        }
        const handle_ty = try self.getCoroutineType();
        const err_ty = self.types.get("CoroutineError").?;
        const info = try self.allocator.create(ResultInfo);
        info.* = .{ .ok = try self.allocType(handle_ty), .err = try self.allocType(err_ty) };
        try self.checked.call_targets.put(self.allocator, expr, .coroutine_spawn);
        return .{ .result_t = info };
    }

    fn checkSpawn(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr, is_task: bool) error{ Semantic, OutOfMemory }!Type {
        const api = if (is_task) "std.task.spawn" else "std.thread.spawn";
        if (args.len != 2) return self.fail(expr.loc, "'{s}' expects 2 arguments, found {d}", .{ api, args.len });
        const fv = try self.checkExpr(args[0], null);
        if (fv != .func_t) {
            const d = try self.typeDesc(fv);
            return self.fail(args[0].loc, "'{s}' requires a function value as first argument, found '{s}'", .{ api, d });
        }
        const ft = fv.func_t;
        const expected_args = try self.makeTupleType(ft.params);
        const av = self.checkExprWith(args[1], expected_args) catch |err| {
            if (is_task and err == error.Semantic) {
                return self.fail(args[1].loc, "std.task.spawn arguments must match worker parameters", .{});
            }
            return err;
        };
        const tsi = av.struct_t;
        if (ft.params.len != tsi.fields.len) {
            if (is_task) return self.fail(args[1].loc, "std.task.spawn arguments must match worker parameters", .{});
            return self.fail(args[1].loc, "'{s}' function expects {d} argument(s), found {d}", .{ api, ft.params.len, tsi.fields.len });
        }
        for (ft.params, tsi.fields) |p, f| {
            if (!p.eql(f.ty.*)) {
                if (is_task) return self.fail(args[1].loc, "std.task.spawn arguments must match worker parameters", .{});
                const d1 = try self.typeDesc(p);
                const d2 = try self.typeDesc(f.ty.*);
                return self.fail(args[1].loc, "'{s}' argument type mismatch: expected '{s}', found '{s}'", .{ api, d1, d2 });
            }
        }
        if (ft.ret != .result_t or (!is_task and ft.ret.result_t.ok.* != .void)) {
            if (is_task) {
                return self.fail(args[0].loc, "std.task.spawn worker must return Result(T, E)", .{});
            }
            const d = try self.typeDesc(ft.ret);
            return self.fail(args[0].loc, "'{s}' worker must return 'Result(struct {{}}, E)', found '{s}'", .{ api, d });
        }
        const handle_ty = if (is_task) try self.makeTaskType(ft.ret.result_t.ok.*, expr.loc) else try self.getThreadType();
        const err_ty = self.types.get(if (is_task) "TaskError" else "ThreadError").?;
        const info = try self.allocator.create(ResultInfo);
        info.* = .{ .ok = try self.allocType(handle_ty), .err = try self.allocType(err_ty) };
        try self.checked.call_targets.put(self.allocator, expr, if (is_task) .task_spawn else .thread_spawn);
        return .{ .result_t = info };
    }

    fn checkIterZip(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.zip' expects 2 arguments, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.zip' expects array, slice, or string arguments, found '{s}'", .{d});
        };
        const sb = (try self.resolveIterSource(args[1])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[1]));
            return self.fail(args[1].loc, "'std.iter.zip' expects array, slice, or string arguments, found '{s}'", .{d});
        };
        const elems = [2]Type{ sa.info.elem.*, sb.info.elem.* };
        const tuple_ty = try self.makeTupleType(&elems);
        const a_iter = try self.makeIterType(sa);
        const b_iter = try self.makeIterType(sb);
        return self.callPreludeGeneric(expr, "__klang_std_iter_zip", &.{ a_iter, b_iter, sa.info.elem.*, sb.info.elem.*, tuple_ty }, args);
    }

    fn checkIterEnumerate(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 1) return self.fail(expr.loc, "'std.iter.enumerate' expects 1 argument, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.enumerate' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        const elems = [2]Type{ usize_ty, sa.info.elem.* };
        const tuple_ty = try self.makeTupleType(&elems);
        const a_iter = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_enumerate", &.{ a_iter, sa.info.elem.*, tuple_ty }, args);
    }

    fn checkIterFilter(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.filter' expects 2 arguments, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.filter' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const ft_val = try self.checkExpr(args[1], null);
        if (ft_val != .func_t) {
            const d = try self.typeDesc(ft_val);
            return self.fail(args[1].loc, "'std.iter.filter' requires a function value as second argument, found '{s}'", .{d});
        }
        const ft = ft_val.func_t;
        if (ft.params.len != 1 or !ft.params[0].eql(sa.info.elem.*)) {
            const d1 = try self.typeDesc(sa.info.elem.*);
            return self.fail(args[1].loc, "'std.iter.filter' function must take exactly one argument of type '{s}'", .{d1});
        }
        if (ft.ret != .bool_t) {
            return self.fail(args[1].loc, "'std.iter.filter' function must return 'bool'", .{});
        }
        const a_iter = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_filter", &.{ a_iter, sa.info.elem.* }, args);
    }

    fn checkIterMap(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.map' expects 2 arguments, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.map' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const ft_val = try self.checkExpr(args[1], null);
        if (ft_val != .func_t) {
            const d = try self.typeDesc(ft_val);
            return self.fail(args[1].loc, "'std.iter.map' requires a function value as second argument, found '{s}'", .{d});
        }
        const ft = ft_val.func_t;
        if (ft.params.len != 1 or !ft.params[0].eql(sa.info.elem.*)) {
            const d1 = try self.typeDesc(sa.info.elem.*);
            return self.fail(args[1].loc, "'std.iter.map' function must take exactly one argument of type '{s}'", .{d1});
        }
        if (ft.ret == .void) {
            return self.fail(args[1].loc, "'std.iter.map' function must not return 'struct {{}}'", .{});
        }
        const a_iter = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_map", &.{ a_iter, sa.info.elem.*, ft.ret }, args);
    }

    fn checkIterCountOp(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr, name: []const u8, is_take: bool) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.{s}' expects 2 arguments, found {d}", .{ name, args.len });
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.{s}' expects an array, slice, or string argument, found '{s}'", .{ name, d });
        };
        const count_ty = try self.checkExpr(args[1], null);
        if (count_ty != .int) {
            const d = try self.typeDesc(count_ty);
            return self.fail(args[1].loc, "'std.iter.{s}' count must be an integer, found '{s}'", .{ name, d });
        }
        const a_iter = try self.makeIterType(sa);
        const helper_name = if (is_take) "__klang_std_iter_take" else "__klang_std_iter_skip";
        return self.callPreludeGeneric(expr, helper_name, &.{ a_iter, count_ty, sa.info.elem.* }, args);
    }

    fn checkIterTake(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        return self.checkIterCountOp(expr, args, "take", true);
    }

    fn checkIterSkip(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        return self.checkIterCountOp(expr, args, "skip", false);
    }

    fn checkIterFold(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 3) return self.fail(expr.loc, "'std.iter.fold' expects 3 arguments, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.fold' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const init_ty = try self.checkExpr(args[1], null);
        if (init_ty == .void) return self.fail(args[1].loc, "'std.iter.fold' initial value cannot be 'struct {{}}'", .{});
        const ft_val = try self.checkExpr(args[2], null);
        if (ft_val != .func_t) {
            const d = try self.typeDesc(ft_val);
            return self.fail(args[2].loc, "'std.iter.fold' requires a function value as third argument, found '{s}'", .{d});
        }
        const ft = ft_val.func_t;
        if (ft.params.len != 2 or !ft.params[0].eql(init_ty) or !ft.params[1].eql(sa.info.elem.*)) {
            const d1 = try self.typeDesc(init_ty);
            const d2 = try self.typeDesc(sa.info.elem.*);
            return self.fail(args[2].loc, "'std.iter.fold' function must take arguments of types '{s}' and '{s}'", .{ d1, d2 });
        }
        if (!ft.ret.eql(init_ty)) {
            const d1 = try self.typeDesc(init_ty);
            const d2 = try self.typeDesc(ft.ret);
            return self.fail(args[2].loc, "'std.iter.fold' function must return '{s}', found '{s}'", .{ d1, d2 });
        }
        const iter_ty = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_fold", &.{ iter_ty, sa.info.elem.*, init_ty }, args);
    }

    fn checkIterAnyAll(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr, name: []const u8, is_any: bool) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.{s}' expects 2 arguments, found {d}", .{ name, args.len });
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.{s}' expects an array, slice, or string argument, found '{s}'", .{ name, d });
        };
        const ft_val = try self.checkExpr(args[1], null);
        if (ft_val != .func_t) {
            const d = try self.typeDesc(ft_val);
            return self.fail(args[1].loc, "'std.iter.{s}' requires a function value as second argument, found '{s}'", .{ name, d });
        }
        const ft = ft_val.func_t;
        if (ft.params.len != 1 or !ft.params[0].eql(sa.info.elem.*)) {
            const d1 = try self.typeDesc(sa.info.elem.*);
            return self.fail(args[1].loc, "'std.iter.{s}' function must take exactly one argument of type '{s}'", .{ name, d1 });
        }
        if (ft.ret != .bool_t) {
            return self.fail(args[1].loc, "'std.iter.{s}' function must return 'bool'", .{name});
        }
        const iter_ty = try self.makeIterType(sa);
        const fn_name = if (is_any) "__klang_std_iter_any" else "__klang_std_iter_all";
        return self.callPreludeGeneric(expr, fn_name, &.{ iter_ty, sa.info.elem.* }, args);
    }

    fn checkIterCount(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 1) return self.fail(expr.loc, "'std.iter.count' expects 1 argument, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.count' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const iter_ty = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_count", &.{ iter_ty, sa.info.elem.* }, args);
    }

    fn checkIterFindPosition(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr, name: []const u8, is_find: bool) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.{s}' expects 2 arguments, found {d}", .{ name, args.len });
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.{s}' expects an array, slice, or string argument, found '{s}'", .{ name, d });
        };
        const ft_val = try self.checkExpr(args[1], null);
        if (ft_val != .func_t) {
            const d = try self.typeDesc(ft_val);
            return self.fail(args[1].loc, "'std.iter.{s}' requires a function value as second argument, found '{s}'", .{ name, d });
        }
        const ft = ft_val.func_t;
        if (ft.params.len != 1 or !ft.params[0].eql(sa.info.elem.*)) {
            const d1 = try self.typeDesc(sa.info.elem.*);
            return self.fail(args[1].loc, "'std.iter.{s}' function must take exactly one argument of type '{s}'", .{ name, d1 });
        }
        if (ft.ret != .bool_t) {
            return self.fail(args[1].loc, "'std.iter.{s}' function must return 'bool'", .{name});
        }
        const iter_ty = try self.makeIterType(sa);
        const fn_name = if (is_find) "__klang_std_iter_find" else "__klang_std_iter_position";
        return self.callPreludeGeneric(expr, fn_name, &.{ iter_ty, sa.info.elem.* }, args);
    }

    fn checkIterLast(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 1) return self.fail(expr.loc, "'std.iter.last' expects 1 argument, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.last' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const iter_ty = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_last", &.{ iter_ty, sa.info.elem.* }, args);
    }

    fn checkIterNth(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) return self.fail(expr.loc, "'std.iter.nth' expects 2 arguments, found {d}", .{args.len});
        const sa = (try self.resolveIterSource(args[0])) orelse {
            const d = try self.typeDesc(self.checked.exprType(args[0]));
            return self.fail(args[0].loc, "'std.iter.nth' expects an array, slice, or string argument, found '{s}'", .{d});
        };
        const n_ty = try self.checkExpr(args[1], null);
        if (n_ty != .int) {
            const d = try self.typeDesc(n_ty);
            return self.fail(args[1].loc, "'std.iter.nth' index must be an integer, found '{s}'", .{d});
        }
        const iter_ty = try self.makeIterType(sa);
        return self.callPreludeGeneric(expr, "__klang_std_iter_nth", &.{ iter_ty, sa.info.elem.*, n_ty }, args);
    }

    fn checkIterToSlice(self: *Sema, expr: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) {
            return self.fail(expr.loc, "std.iter.toSlice requires an allocator argument", .{});
        }
        const alloc_ty = try self.checkExpr(args[0], null);
        if (alloc_ty != .allocator) {
            return self.fail(args[0].loc, "std.iter.toSlice requires an allocator argument", .{});
        }
        const iter_ty = try self.checkExpr(args[1], null);
        var elem_ty: ?*const Type = null;
        if (iter_ty == .struct_t) {
            if (self.iter_types.get(iter_ty.struct_t)) |ii| {
                elem_ty = ii.elem;
            } else if (stdIterElem(iter_ty.struct_t)) |iter_elem| {
                elem_ty = try self.allocType(iter_elem);
            }
        }
        const elem = elem_ty orelse {
            return self.fail(args[1].loc, "'std.iter.toSlice' expects a std.iter.iterator as second argument", .{});
        };
        return self.callPreludeGeneric(expr, "__klang_std_iter_to_slice", &.{ iter_ty, elem.* }, args);
    }

    fn checkBuildMethod(self: *Sema, expr: *const ast.Expr, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (std.mem.eql(u8, name, "standardTargetOptions")) {
            if (args.len != 1) return self.fail(expr.loc, "'std.Build.standardTargetOptions' expects 1 argument, found {d}", .{args.len});
            const options_ty = try self.getBuildOptionsType();
            _ = try self.checkExprWith(args[0], options_ty);
            try self.checked.call_targets.put(self.allocator, expr, .build_standard_target);
            return try self.getBuildTargetType();
        }
        if (std.mem.eql(u8, name, "addExecutable")) {
            if (args.len != 1) return self.fail(expr.loc, "'std.Build.addExecutable' expects 1 argument, found {d}", .{args.len});
            const artifact_ty = try self.getBuildArtifactType();
            _ = try self.checkExprWith(args[0], artifact_ty);
            try self.checked.call_targets.put(self.allocator, expr, .build_add_executable);
            return artifact_ty;
        }
        if (std.mem.eql(u8, name, "installArtifact")) {
            if (args.len != 1) return self.fail(expr.loc, "'std.Build.installArtifact' expects 1 argument, found {d}", .{args.len});
            const artifact_ty = try self.getBuildArtifactType();
            _ = try self.checkExprWith(args[0], artifact_ty);
            try self.checked.call_targets.put(self.allocator, expr, .build_install_artifact);
            return .void;
        }
        if (std.mem.eql(u8, name, "linkLib")) {
            if (args.len != 1) return self.fail(expr.loc, "'std.Build.linkLib' expects 1 argument, found {d}", .{args.len});
            _ = try self.checkExprWith(args[0], .str);
            try self.checked.call_targets.put(self.allocator, expr, .build_link_lib);
            return .void;
        }
        return self.fail(expr.loc, "'std.Build' has no method '{s}' (supported: standardTargetOptions, addExecutable, installArtifact, linkLib)", .{name});
    }

    fn checkAllocatorDupe(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) {
            return self.fail(expr.loc, "'Allocator.dupe' expects 2 arguments, found {d}", .{args.len});
        }
        const elem = try self.resolveAllocElemArg(args);
        const arg_ty = try self.checkExpr(args[1], null);
        const ok = switch (arg_ty) {
            .slice => |s| s.elem.*.eql(elem),
            .str => isU8(elem),
            else => false,
        };
        if (!ok) {
            const d = try self.typeDesc(arg_ty);
            const e = try self.typeDesc(elem);
            return self.fail(args[1].loc, "'Allocator.dupe' expects a slice of '{s}', found '{s}'", .{ e, d });
        }
        if (arg_ty == .str) {
            return self.callPreludeMethodSkip(expr, "__klang_std_mem_Allocator_dupe_str", receiver, args, 1);
        }
        return self.callPreludeGenericMethodSkip(expr, "__klang_std_mem_Allocator_dupe", &.{elem}, receiver, args, 1);
    }

    fn checkAllocatorRealloc(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) {
            return self.fail(expr.loc, "'Allocator.realloc' expects 2 arguments, found {d}", .{args.len});
        }
        const arg_ty = try self.checkExpr(args[0], null);
        if (arg_ty != .slice or arg_ty.slice.is_const) {
            const d = try self.typeDesc(arg_ty);
            return self.fail(args[0].loc, "'Allocator.realloc' expects a mutable slice, found '{s}'", .{d});
        }
        _ = try self.checkExprWith(args[1], .{ .int = .{ .signed = false, .bits = 64 } });
        return self.callPreludeGenericMethod(expr, "__klang_std_mem_Allocator_realloc", &.{arg_ty.slice.elem.*}, receiver, args);
    }

    fn checkAllocatorFree(self: *Sema, expr: *const ast.Expr, receiver: *const ast.Expr, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 1) {
            return self.fail(expr.loc, "'Allocator.free' expects 1 argument, found {d}", .{args.len});
        }
        const arg_ty = try self.checkExpr(args[0], null);
        if (arg_ty != .slice and arg_ty != .pointer and arg_ty != .str) {
            const d = try self.typeDesc(arg_ty);
            return self.fail(args[0].loc, "'Allocator.free' expects a slice or pointer, found '{s}'", .{d});
        }
        if (arg_ty == .str) {
            return self.callPreludeMethod(expr, "__klang_std_mem_Allocator_free_str", receiver, args);
        }
        if (arg_ty == .slice) {
            return self.callPreludeGenericMethod(expr, "__klang_std_mem_Allocator_free_slice", &.{arg_ty.slice.elem.*}, receiver, args);
        }
        return self.callPreludeGenericMethod(expr, "__klang_std_mem_Allocator_free_ptr", &.{arg_ty.pointer.elem.*}, receiver, args);
    }

    fn checkInterfaceFrom(self: *Sema, expr: *const ast.Expr, iface: *const InterfaceInfo, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 2) {
            return self.fail(expr.loc, "'{s}.from' expects 2 arguments, found {d}", .{ iface.name, args.len });
        }
        const concrete_name = switch (args[0].kind) {
            .ident => |n| n,
            else => return self.fail(args[0].loc, "interface construction requires a type name as first argument", .{}),
        };
        const concrete = self.lookupTypeByName(concrete_name) orelse {
            return self.fail(args[0].loc, "unknown type '{s}'", .{concrete_name});
        };
        if (!self.typeVisible(concrete_name)) {
            return self.fail(args[0].loc, "type '{s}' is private to its file", .{concrete_name});
        }
        if (concrete == .interface_t or concrete == .void or concrete == .error_set) {
            return self.fail(args[0].loc, "type '{s}' cannot be used to construct interface '{s}'", .{ concrete_name, iface.name });
        }
        var needs_mutable = false;
        for (iface.methods) |m| {
            if (m.recv_kind == .ptr) needs_mutable = true;
        }
        const value_expected = switch (args[1].kind) {
            .int_lit, .float_lit, .bool_lit, .string_lit, .tuple_lit => true,
            .composite => |c| c.type_name == null,
            .unary => |u| u.op != .addr_of,
            else => false,
        };
        if (args[1].kind == .unary and args[1].kind.unary.op == .addr_of and !isLValueExpr(args[1].kind.unary.operand)) {
            return self.fail(args[1].loc, "cannot construct interface from temporary value by pointer", .{});
        }
        const arg_ty = if (value_expected) try self.checkExprWith(args[1], concrete) else try self.checkExpr(args[1], null);
        var by_value = false;
        if (arg_ty.eql(concrete)) {
            by_value = true;
        } else if (arg_ty == .pointer and arg_ty.pointer.elem.*.eql(concrete)) {
            if (needs_mutable and arg_ty.pointer.is_const) {
                return self.fail(args[1].loc, "interface '{s}' requires a mutable pointer to '{s}'", .{ iface.name, concrete_name });
            }
        } else {
            const d1 = try self.typeDesc(concrete);
            const d2 = try self.typeDesc(arg_ty);
            return self.fail(args[1].loc, "interface '{s}.from' expects pointer to or value of '{s}', found '{s}'", .{ iface.name, d1, d2 });
        }
        var symbols = try self.allocator.alloc([]const u8, iface.methods.len);
        var iface_bindings: std.StringHashMapUnmanaged(Type) = .empty;
        defer iface_bindings.deinit(self.allocator);
        for (iface.methods, 0..) |m, mi| {
            const match = try self.findInterfaceMethodFunc(m, concrete, &iface_bindings);
            if (match.func == null) {
                if (match.assoc_conflict) {
                    return self.fail(expr.loc, "type '{s}' does not satisfy interface '{s}': associated type mismatch in method '{s}'", .{ concrete_name, iface.display_name orelse iface.name, m.name });
                }
                return self.fail(expr.loc, "type '{s}' does not satisfy interface '{s}': missing or mismatched method '{s}'", .{ concrete_name, iface.display_name orelse iface.name, m.name });
            }
            symbols[mi] = match.func.?.symbol;
        }
        var target_iface = iface;
        if (iface.assoc_types.len > 0) {
            var assoc_bindings = try self.allocator.alloc(AssocBinding, iface.assoc_types.len);
            for (iface.assoc_types, 0..) |at, ai| {
                const bound = iface_bindings.get(at) orelse {
                    return self.fail(expr.loc, "interface '{s}' has associated type '{s}' that is not determined by its methods", .{ iface.display_name orelse iface.name, at });
                };
                assoc_bindings[ai] = .{ .name = at, .ty = bound };
            }
            var existing_derived: ?*const InterfaceInfo = null;
            for (self.iface_vtables.items) |vt| {
                if (vt.iface.base_iface == iface and vt.concrete.eql(concrete)) {
                    existing_derived = vt.iface;
                    break;
                }
            }
            if (existing_derived) |d| {
                target_iface = d;
            } else {
                const derived = try self.allocator.create(InterfaceInfo);
                derived.* = .{
                    .name = try std.fmt.allocPrint(self.allocator, "__klang.biface.{d}", .{self.next_biface_id}),
                    .methods = iface.methods,
                    .loc = iface.loc,
                    .file_id = iface.file_id,
                    .is_pub = iface.is_pub,
                    .display_name = iface.display_name,
                    .assoc_types = iface.assoc_types,
                    .assoc_bindings = assoc_bindings,
                    .base_iface = iface,
                };
                self.next_biface_id += 1;
                try self.iface_infos.append(self.allocator, derived);
                target_iface = derived;
            }
        }
        var vtable_index: ?usize = null;
        for (self.iface_vtables.items, 0..) |vt, i| {
            if (vt.iface == target_iface and vt.concrete.eql(concrete)) {
                vtable_index = i;
                break;
            }
        }
        const vti = vtable_index orelse blk: {
            const i = self.iface_vtables.items.len;
            try self.iface_vtables.append(self.allocator, .{
                .iface = target_iface,
                .concrete = concrete,
                .method_symbols = symbols,
            });
            break :blk i;
        };
        try self.checked.call_targets.put(self.allocator, expr, .{ .interface_from = .{ .vti = vti, .by_value = by_value } });
        return .{ .interface_t = target_iface };
    }

    fn checkIntConv(self: *Sema, expr: *const ast.Expr, target: Type, name: []const u8, args: []const *ast.Expr) error{ Semantic, OutOfMemory }!Type {
        if (args.len != 1) {
            return self.fail(expr.loc, "type conversion expects 1 argument, found {d}", .{args.len});
        }
        const src = try self.checkExpr(args[0], null);
        const src_is_int = src == .int;
        const src_is_float = src == .float;
        if (!src_is_int and !src_is_float) {
            const d = try self.typeDesc(src);
            return self.fail(args[0].loc, "type conversion requires an integer argument, found '{s}'", .{d});
        }
        const dst_is_int = target == .int;
        const src_bits: u16 = if (src_is_int) src.int.bits else src.float.bits;
        const dst_bits: u16 = if (dst_is_int) target.int.bits else target.float.bits;
        var op: IntConvOp = .from;
        if (std.mem.eql(u8, name, "from")) {
            op = .from;
        } else if (std.mem.eql(u8, name, "truncate")) {
            if (src_is_int != dst_is_int) {
                return self.fail(expr.loc, "'truncate' requires source and target of the same kind", .{});
            }
            if (dst_bits >= src_bits) {
                return self.fail(expr.loc, "truncate target type must be narrower than source", .{});
            }
            op = .truncate;
        } else if (std.mem.eql(u8, name, "bitCast")) {
            if (dst_bits != src_bits) {
                return self.fail(expr.loc, "bitCast requires same bit width", .{});
            }
            op = .bitcast;
        } else if (std.mem.eql(u8, name, "wrap")) {
            if (!src_is_int or !dst_is_int) {
                return self.fail(expr.loc, "'wrap' requires integer source and target", .{});
            }
            if (dst_bits > src_bits) {
                return self.fail(expr.loc, "wrap target type must not be wider than source", .{});
            }
            op = .wrap;
        } else {
            return self.fail(expr.loc, "unknown type conversion '{s}'", .{name});
        }
        try self.checked.call_targets.put(self.allocator, expr, .{ .int_conv = .{ .op = op, .target = target, .source = src } });
        if (op == .from) {
            const cast_err = self.types.get("CastError").?;
            const ri = try self.allocator.create(ResultInfo);
            ri.* = .{ .ok = try self.allocType(target), .err = try self.allocType(cast_err) };
            return .{ .result_t = ri };
        }
        return target;
    }
};

pub fn unionFieldPos(ui: *const UnionInfo, name: []const u8) ?usize {
    for (ui.fields, 0..) |f, i| {
        if (std.mem.eql(u8, f.name, name)) return i;
    }
    return null;
}

fn parseBuiltinFloatTypeName(name: []const u8) ?FloatType {
    if (std.mem.eql(u8, name, "f16")) return .{ .bits = 16 };
    if (std.mem.eql(u8, name, "f32")) return .{ .bits = 32 };
    if (std.mem.eql(u8, name, "f64")) return .{ .bits = 64 };
    if (std.mem.eql(u8, name, "f128")) return .{ .bits = 128 };
    return null;
}

fn parseBuiltinIntTypeName(name: []const u8) ?IntType {
    if (std.mem.eql(u8, name, "usize")) return .{ .signed = false, .bits = 64 };
    if (std.mem.eql(u8, name, "isize")) return .{ .signed = true, .bits = 64 };
    if (name.len >= 2 and (name[0] == 'i' or name[0] == 'u')) {
        const bits = std.fmt.parseInt(u16, name[1..], 10) catch return null;
        if (bits == 8 or bits == 16 or bits == 32 or bits == 64 or bits == 128) {
            return .{ .signed = name[0] == 'i', .bits = bits };
        }
    }
    return null;
}

fn typeHasAssoc(t: Type) bool {
    return switch (t) {
        .assoc_t => true,
        .slice => |s| typeHasAssoc(s.elem.*),
        .array => |a| typeHasAssoc(a.elem.*),
        .pointer => |p| typeHasAssoc(p.elem.*),
        .result_t => |r| typeHasAssoc(r.ok.*) or typeHasAssoc(r.err.*),
        .optional_t => |o| typeHasAssoc(o.payload.*),
        .func_t => |f| blk: {
            if (typeHasAssoc(f.ret)) break :blk true;
            for (f.params) |p| {
                if (typeHasAssoc(p)) break :blk true;
            }
            break :blk false;
        },
        else => false,
    };
}

fn hasAssocInSlice(ts: []const Type) bool {
    for (ts) |t| {
        if (typeHasAssoc(t)) return true;
    }
    return false;
}

fn typeHasUnsupportedSelf(t: Type) bool {
    return switch (t) {
        .self_t => false,
        .pointer => |p| switch (p.elem.*) {
            .self_t, .assoc_t => false,
            else => typeHasSelf(p.elem.*),
        },
        .assoc_t => false,
        .slice => |s| typeHasSelf(s.elem.*),
        .array => |a| typeHasSelf(a.elem.*),
        .result_t => |r| typeHasSelf(r.ok.*) or typeHasSelf(r.err.*),
        .optional_t => |o| typeHasSelf(o.payload.*),
        .func_t => |f| blk: {
            if (typeHasSelf(f.ret)) break :blk true;
            for (f.params) |p| {
                if (typeHasSelf(p)) break :blk true;
            }
            break :blk false;
        },
        else => false,
    };
}

fn hasUnsupportedSelfInSlice(ts: []const Type) bool {
    for (ts) |t| {
        if (typeHasUnsupportedSelf(t)) return true;
    }
    return false;
}

pub fn replaceSelfType(a: std.mem.Allocator, t: Type, iface_ty: Type) error{OutOfMemory}!Type {
    return switch (t) {
        .self_t => iface_ty,
        .assoc_t => |aa| blk: {
            if (iface_ty == .interface_t) {
                for (iface_ty.interface_t.assoc_bindings) |b| {
                    if (std.mem.eql(u8, b.name, aa.name)) break :blk b.ty;
                }
            }
            break :blk t;
        },
        .slice => |s| blk: {
            const elem = try a.create(Type);
            elem.* = try replaceSelfType(a, s.elem.*, iface_ty);
            break :blk .{ .slice = .{ .elem = elem, .is_const = s.is_const } };
        },
        .array => |ar| blk: {
            const elem = try a.create(Type);
            elem.* = try replaceSelfType(a, ar.elem.*, iface_ty);
            break :blk .{ .array = .{ .len = ar.len, .elem = elem } };
        },
        .pointer => |p| blk: {
            const elem = try a.create(Type);
            elem.* = try replaceSelfType(a, p.elem.*, iface_ty);
            break :blk .{ .pointer = .{ .elem = elem, .is_const = p.is_const or p.elem.* == .self_t } };
        },
        .result_t => |r| blk: {
            const ok = try a.create(Type);
            ok.* = try replaceSelfType(a, r.ok.*, iface_ty);
            const err = try a.create(Type);
            err.* = try replaceSelfType(a, r.err.*, iface_ty);
            const ri = try a.create(ResultInfo);
            ri.* = .{ .ok = ok, .err = err };
            break :blk .{ .result_t = ri };
        },
        .optional_t => |o| blk: {
            const payload = try a.create(Type);
            payload.* = try replaceSelfType(a, o.payload.*, iface_ty);
            const oi = try a.create(OptionalInfo);
            oi.* = .{ .payload = payload };
            break :blk .{ .optional_t = oi };
        },
        .func_t => |f| blk: {
            const params = try a.alloc(Type, f.params.len);
            for (f.params, 0..) |p, i| params[i] = try replaceSelfType(a, p, iface_ty);
            const ft = try a.create(FuncType);
            ft.* = .{ .params = params, .ret = try replaceSelfType(a, f.ret, iface_ty) };
            break :blk .{ .func_t = ft };
        },
        else => t,
    };
}

fn typeHasSelf(t: Type) bool {
    return switch (t) {
        .self_t => true,
        .assoc_t => false,
        .slice => |s| typeHasSelf(s.elem.*),
        .array => |a| typeHasSelf(a.elem.*),
        .pointer => |p| typeHasSelf(p.elem.*),
        .result_t => |r| typeHasSelf(r.ok.*) or typeHasSelf(r.err.*),
        .optional_t => |o| typeHasSelf(o.payload.*),
        .func_t => |ft| blk: {
            for (ft.params) |pt| {
                if (typeHasSelf(pt)) break :blk true;
            }
            break :blk typeHasSelf(ft.ret);
        },
        else => false,
    };
}

fn typeEqlWithSelf(a: Type, b: Type, self_ty: Type) bool {
    if (a == .self_t) return b.eql(self_ty);
    return switch (a) {
        .assoc_t => false,
        .slice => |sa| switch (b) {
            .slice => |sb| sa.is_const == sb.is_const and typeEqlWithSelf(sa.elem.*, sb.elem.*, self_ty),
            else => false,
        },
        .array => |aa| switch (b) {
            .array => |ab| aa.len == ab.len and typeEqlWithSelf(aa.elem.*, ab.elem.*, self_ty),
            else => false,
        },
        .pointer => |pa| switch (b) {
            .pointer => |pb| pa.is_const == pb.is_const and typeEqlWithSelf(pa.elem.*, pb.elem.*, self_ty),
            else => false,
        },
        .result_t => |ra| switch (b) {
            .result_t => |rb| typeEqlWithSelf(ra.ok.*, rb.ok.*, self_ty) and typeEqlWithSelf(ra.err.*, rb.err.*, self_ty),
            else => false,
        },
        .optional_t => |oa| switch (b) {
            .optional_t => |ob| typeEqlWithSelf(oa.payload.*, ob.payload.*, self_ty),
            else => false,
        },
        .func_t => |fa| switch (b) {
            .func_t => |fb| blk: {
                if (fa.params.len != fb.params.len or !typeEqlWithSelf(fa.ret, fb.ret, self_ty)) break :blk false;
                for (fa.params, fb.params) |ap, bp| {
                    if (!typeEqlWithSelf(ap, bp, self_ty)) break :blk false;
                }
                break :blk true;
            },
            else => false,
        },
        else => a.eql(b),
    };
}

fn unifyInterfaceType(self: *Sema, pattern: Type, concrete: Type, self_ty: Type, bindings: *std.StringHashMapUnmanaged(Type)) error{OutOfMemory}!bool {
    if (pattern == .self_t) return concrete.eql(self_ty);
    if (pattern == .assoc_t) {
        const name = pattern.assoc_t.name;
        if (bindings.get(name)) |existing| return existing.eql(concrete);
        try bindings.put(self.allocator, name, concrete);
        return true;
    }
    return switch (pattern) {
        .slice => |ps| switch (concrete) {
            .slice => |cs| ps.is_const == cs.is_const and try unifyInterfaceType(self, ps.elem.*, cs.elem.*, self_ty, bindings),
            else => false,
        },
        .array => |pa| switch (concrete) {
            .array => |ca| pa.len == ca.len and try unifyInterfaceType(self, pa.elem.*, ca.elem.*, self_ty, bindings),
            else => false,
        },
        .pointer => |pp| switch (concrete) {
            .pointer => |cp| pp.is_const == cp.is_const and try unifyInterfaceType(self, pp.elem.*, cp.elem.*, self_ty, bindings),
            else => false,
        },
        .result_t => |pr| switch (concrete) {
            .result_t => |cr| (try unifyInterfaceType(self, pr.ok.*, cr.ok.*, self_ty, bindings)) and (try unifyInterfaceType(self, pr.err.*, cr.err.*, self_ty, bindings)),
            else => false,
        },
        .optional_t => |po| switch (concrete) {
            .optional_t => |co| try unifyInterfaceType(self, po.payload.*, co.payload.*, self_ty, bindings),
            else => false,
        },
        .func_t => |pf| switch (concrete) {
            .func_t => |cf| blk: {
                if (pf.params.len != cf.params.len) break :blk false;
                if (!try unifyInterfaceType(self, pf.ret, cf.ret, self_ty, bindings)) break :blk false;
                for (pf.params, cf.params) |pp, cp| {
                    if (!try unifyInterfaceType(self, pp, cp, self_ty, bindings)) break :blk false;
                }
                break :blk true;
            },
            else => false,
        },
        else => pattern.eql(concrete),
    };
}

fn concreteReceiverMatches(kind: InterfaceRecvKind, concrete: Type, param: Type) bool {
    return switch (kind) {
        .ptr => param == .pointer and !param.pointer.is_const and param.pointer.elem.*.eql(concrete),
        .ptr_const => param == .pointer and param.pointer.elem.*.eql(concrete),
        .value => param.eql(concrete),
    };
}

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
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("hi")
        \\    return .{ .ok = .{} }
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
        \\fn main() Result(struct {}, ProcessError) {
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
        \\    return .{ .ok = .{} }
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
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = true
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found 'bool'");
}

test "sema rejects undefined identifier" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = y
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "undefined identifier 'y'");
}

test "sema rejects assign to const" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    x = 2
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot assign to immutable variable 'x'");
}

test "sema rejects missing return" {
    try expectSemaError(
        \\fn f() i32 {
        \\    const x: i32 = 1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "missing return in function 'f'");
}

test "sema rejects out of range literal" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: u8 = 300
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "integer literal 300 is out of range for type 'u8'");
}

test "sema accepts -128 for i8" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i8 = -128
        \\    return .{ .ok = .{} }
        \\}
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema supports float types" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: f64 = 1.5
        \\    const y: f32 = -2.25
        \\    const z : f64 = x + 0.5
        \\    std.io.println(z)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects integer literal as float" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: f64 = 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "integer literal cannot be used as type 'f64'");
}

test "sema rejects mixed float and integer operands" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i64 = 1
        \\    const y: f64 = 1.0
        \\    const z: f64 = x + y
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "mismatched operand types 'i64' and 'f64'");
}

test "sema rejects float literal as integer" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i64 = 1.5
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "float literal cannot be used as type 'i64'");
}

test "sema accepts println for f128" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: f128 = 1.5
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts allocator alloc and free" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn fill(allocator: std.mem.Allocator) struct {} {
        \\    const r : Result([]u8, AllocError) = allocator.alloc(u8, 4)
        \\    switch (r) {
        \\        .ok as buf => {
        \\            const d : Result([]u8, AllocError) = allocator.dupe(u8, buf)
        \\            switch (d) {
        \\                .ok as c => allocator.free(c),
        \\                .err as e => std.io.println(e),
        \\            }
        \\            const rr : Result([]u8, AllocError) = allocator.realloc(buf, 8)
        \\            switch (rr) {
        \\                .ok as nb => allocator.free(nb),
        \\                .err as e => allocator.free(buf),
        \\            }
        \\        },
        \\        .err as e => std.io.println(e),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    fill(a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts ArrayList methods and rejects invalid usage" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(u8) = std.ArrayList(u8).init(a)
        \\    defer list.deinit()
        \\    list.append(65)
        \\    list.appendSlice("BC")
        \\    list.insert(1, 90)
        \\    const removed : u8 = list.orderedRemove(1)
        \\    list.ensureTotalCapacity(8)
        \\    const swapped : u8 = list.swapRemove(0)
        \\    std.io.println(swapped)
        \\    list.resize(4, 66)
        \\    list.ensureUnusedCapacity(4)
        \\    list.shrinkRetainingCapacity(2)
        \\    const last : Optional(u8) = list.pop()
        \\    switch (last) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println("empty"),
        \\    }
        \\    std.io.println(removed)
        \\    std.io.println(list.items)
        \\    const owned : Result([]u8, AllocError) = list.toOwnedSlice()
        \\    switch (owned) {
        \\        .ok as s => std.io.println(s),
        \\        .err as e => std.io.println(e),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    var list : std.ArrayList(u8) = std.ArrayList(u8).init(a)
        \\    list.append(1.5)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "float literal cannot be used as type 'u8'");
}

test "sema accepts implicit array decay and rejects mismatched elements" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn total(xs: []const i32) i32 {
        \\    var s: i32 = 0
        \\    for xs as x: i32 {
        \\        s += x
        \\    }
        \\    return s
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]i32 = .{ 1, 2, 3 }
        \\    std.io.println(total(nums))
        \\    const msg: [3]u8 = .{ 65, 66, 67 }
        \\    std.io.println(msg)
        \\    var s: []const u8 = msg
        \\    std.io.println(s)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try expectSemaError(
        \\fn total(xs: []const i32) i32 {
        \\    return 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const nums: [3]u8 = .{ 1, 2, 3 }
        \\    std.io.println(total(nums))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type '[]const i32', found '[3]u8'");
}

test "sema accepts undefined with expected type and rejects inference" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var buf: [4]u8 = undefined
        \\    var x: i32 = undefined
        \\    x = 1
        \\    buf[0] = 65
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "variable declaration 'x' requires an explicit type annotation");
}

test "sema accepts empty struct value and rejects void type and value" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: struct {} = .{}
        \\    var w: struct {} = .{}
        \\    w = v
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: void = .{}
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown type 'void'");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const v: struct {} = void
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "undefined identifier 'void'");
}

test "sema rejects undefined outside var uninitialized placeholder" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1
        \\    x = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
    try expectSemaError(
        \\fn id(x: i32) i32 { return x }
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(id(undefined))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
    try expectSemaError(
        \\fn make() i32 {
        \\    return undefined
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(make())
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
    try expectSemaError(
        \\const S = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const s: S = .{ .x = undefined }
        \\    std.io.println(s.x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1 + undefined
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'undefined' is only allowed as uninitialized placeholder of a 'var' declaration");
}

test "sema enforces definite initialization for undefined variables" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn init(p: *i32) struct {} {
        \\    *p = 5
        \\    return .{}
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = undefined
        \\    x = 1
        \\    var y: i32 = undefined
        \\    if (true) {
        \\        y = 2
        \\    } else {
        \\        y = 3
        \\    }
        \\    var z: i32 = undefined
        \\    init(&z)
        \\    var buf: [4]u8 = undefined
        \\    buf[0] = 65
        \\    std.io.println(x + y + z)
        \\    std.io.println(buf[0])
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var w: i32 = undefined
        \\    w += 1
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "use of uninitialized variable 'w'");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = undefined
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "use of uninitialized variable 'x'");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = undefined
        \\    if (true) {
        \\        x = 1
        \\    }
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "use of uninitialized variable 'x'");
    try expectSemaError(
        \\const S = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var s: S = undefined
        \\    std.io.println(s.x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "use of uninitialized variable 's'");
}

test "sema accepts standard library type functions and union(enum)" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn Wrap(comptime T: type) type {
        \\    return union(enum) {
        \\        ok: T,
        \\        err: i32,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Wrap(i32) = .{ .ok = 7 }
        \\    std.io.println(switch (r) {
        \\        .ok as v => v,
        \\        .err as e => e,
        \\    })
        \\    const o: Optional(i32) = .{ .some = 3 }
        \\    std.io.println(Optional.isSome(o))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    var ts_generic = try TestSema.run(std.testing.allocator,
        \\fn Bad(comptime T: type) type {
        \\    return union(enum) {
        \\        a: T,
        \\        b: T,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: Bad(i32) = .{ .a = 1 }
        \\    std.io.println(x.a)
        \\    switch (x) {
        \\        .a as v => std.io.println(v),
        \\        .b as v => std.io.println(v),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts_generic.deinit();
    try std.testing.expect(ts_generic.sema.diagnostic == null);
}

test "sema rejects shadowing outer variables while allowing reassignment" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1
        \\    {
        \\        x = 2
        \\    }
        \\    if (true) {
        \\        x = 3
        \\    }
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1
        \\    if (true) {
        \\        const x: i32 = 2
        \\        std.io.println(x)
        \\    }
        \\    std.io.println(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "redeclaration of 'x' in inner scope is not allowed");
    try expectSemaError(
        \\fn f(x: i32) i32 {
        \\    if (true) {
        \\        var x: i32 = 2
        \\        return x
        \\    }
        \\    return x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println(f(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "redeclaration of 'x' in inner scope is not allowed");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const item: i32 = 0
        \\    const arr: [1]i32 = .{ 1 }
        \\    for arr as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "redeclaration of 'item' in inner scope is not allowed");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: i32 = 1
        \\    const x: i32 = 2
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "redefinition of 'x'");
}

test "sema rejects invalid allocator calls" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    const r: Result([]u8, AllocError) = a.alloc(Nope, 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown type 'Nope'");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    a.free(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Allocator.free' expects a slice or pointer, found 'i64'");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.mem.Allocator = std.heap.page_allocator
        \\    const r: Result([]u8, AllocError) = a.alloc(u8)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Allocator.alloc' expects 2 arguments, found 1");
}

test "sema accepts println for error sets" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const E = error{A, B}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const e: E = .A
        \\    std.io.println(e)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts println for 128-bit integers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: i128 = 1
        \\    const b: u128 = 2
        \\    std.io.println(a)
        \\    std.io.println(b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts float conversions" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Result(f64, CastError) = f64.from(42)
        \\    const b: Result(i32, CastError) = i32.from(3.5)
        \\    const c: f32 = f32.truncate(1.5)
        \\    const d: Result(f32, CastError) = f32.from(1.5)
        \\    const src_f32: f32 = 1.0
        \\    const e: u32 = u32.bitCast(src_f32)
        \\    const f: f32 = f32.bitCast(e)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects float truncate to wider type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: f32 = 1.5
        \\    const y: f64 = f64.truncate(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "truncate target type must be narrower than source");
}

test "sema rejects float truncate mixed kind" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    const y: f32 = f32.truncate(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'truncate' requires source and target of the same kind");
}

test "sema rejects float bitCast width mismatch" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i64 = 1
        \\    const y: f32 = f32.bitCast(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "bitCast requires same bit width");
}

test "sema rejects float wrap" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: f64 = 1.5
        \\    const y: f32 = f32.wrap(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'wrap' requires integer source and target");
}

test "sema rejects unsupported call" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.eprintln("hi")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unsupported call 'std.io.eprintln' (supported: println, print)");
}

test "sema rejects NUL literal" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("a\0b")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "string literal must not contain NUL byte");
}

test "sema rejects duplicate function" {
    try expectSemaError(
        \\fn f() struct {} {
        \\}
        \\fn f() struct {} {
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "duplicate function 'f'");
}

test "sema rejects main with params" {
    try expectSemaError(
        \\fn main(x: i32) struct {} {
        \\}
        \\
    , "main must take no parameters");
}

test "sema validates main Result return type" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .err = .{ .tag = .Io, .code = 3, .message = "disk full" } }
        \\}
        \\
    );
    defer ts.deinit();
    try expectSemaError(
        \\fn main() i32 {
        \\    return 0
        \\}
        \\
    , "main must return 'Result(struct {}, ProcessError)'");
    try expectSemaError(
        \\fn main() struct {} {
        \\}
        \\
    , "main must return 'Result(struct {}, ProcessError)'");
    try expectSemaError(
        \\fn main() Result(i32, ProcessError) {
        \\    return .{ .ok = 1 }
        \\}
        \\
    , "main 'Result' ok type must be 'struct {}'");
    try expectSemaError(
        \\const ErrorSet = error{Boom}
        \\fn main() Result(struct {}, ErrorSet) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main 'Result' error type must be 'ProcessError'");
    try expectSemaError(
        \\fn main() Result(struct {}, i32) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "main 'Result' error type must be 'ProcessError'");
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    std.io.println("missing")
        \\}
        \\
    , "missing return in function 'main'");
}

test "sema accepts structs arrays slices pointers switch result optional for" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\const MyError = error{A, B}
        \\fn (self: *Point) shift(dx: i32) struct {} {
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
        \\fn main() Result(struct {}, ProcessError) {
        \\    var p: Point = .{ .x = 1, .y = 2 }
        \\    p.shift(3)
        \\    const arr: [3]i32 = .{ 1, 2, 3 }
        \\    var s: []i32 = arr[0..]
        \\    s[1] = 9
        \\    const ptr: *i32 = &s[0]
        \\    *ptr = 5
        \\    const r: Result(i32, MyError) = parse(p.x)
        \\    const v: i32 = switch (r) {
        \\        .ok as okv => okv,
        \\        .err as e => switch (e) {
        \\            .A => 0,
        \\            .B => 1,
        \\        },
        \\    }
        \\    const o: Optional(i32) = find(v)
        \\    const x: i32 = switch (o) {
        \\        .some as somev => somev,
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
        \\    for "ab" as c: u8 {
        \\        total += 1
        \\    }
        \\    std.io.println(total)
        \\    return .{ .ok = .{} }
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
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1 }
        \\    const v: i32 = p.y
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Point' has no field 'y'");
}

test "sema rejects unknown error tag" {
    try expectSemaError(
        \\const E = error{A}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const e: E = .Nope
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown error tag 'Nope'");
}

test "sema rejects incompatible error set assignment" {
    try expectSemaError(
        \\const A = error{A}
        \\const B = error{B}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const b: B = .B
        \\    const a: A = b
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "error set 'B' cannot be assigned to 'A'");
}

test "sema rejects non-exhaustive switch" {
    try expectSemaError(
        \\const MyError = error{A, B}
        \\fn f(e: MyError) i32 {
        \\    return switch (e) {
        \\        .A => 1,
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "non-exhaustive switch: missing '.B'");
}

test "sema rejects break outside loop" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    break
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "break outside loop");
}

test "sema rejects write through const pointer" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    const p: *const i32 = &x
        \\    *p = 2
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot assign to immutable target");
}

test "sema rejects recursive struct by value" {
    try expectSemaError(
        \\const Node = struct {
        \\    next: Node,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "recursive struct 'Node' must contain a pointer");
}

test "sema rejects wrong for binding type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const arr: [2]i32 = .{ 1, 2 }
        \\    for arr as item: u8 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "for binding type 'u8' does not match element type 'i32'");
}

test "sema rejects duplicate else in switch" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = 1
        \\    switch (x) {
        \\        else => std.io.println("a"),
        \\        else => std.io.println("b"),
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "duplicate 'else' in switch");
}

test "sema accepts interfaces and integer conversions" {
    var ts = try TestSema.run(std.testing.allocator,
        \\interface Reader {
        \\    fn read(self: *Self, buf: []u8) Result(usize, ReadError)
        \\    fn close(self: *Self) struct {}
        \\}
        \\const ReadError = error{IoFailed}
        \\const File = struct {
        \\    closed: bool,
        \\}
        \\fn (self: *File) read(buf: []u8) Result(usize, ReadError) {
        \\    return .{ .ok = 1 }
        \\}
        \\fn (self: *File) close() struct {} {
        \\    self.closed = true
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var f: File = .{ .closed = false }
        \\    const r: Reader = Reader.from(File, &f)
        \\    var buf: [2]u8 = .{ 0, 0 }
        \\    const res: Result(usize, ReadError) = r.read(buf[0..])
        \\    r.close()
        \\    const a: Result(u8, CastError) = u8.from(1)
        \\    const b: u8 = u8.truncate(300)
        \\    const src32: i32 = 7
        \\    const c: u32 = u32.bitCast(src32)
        \\    const d: u8 = u8.wrap(300)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects interface not satisfied" {
    try expectSemaError(
        \\interface Reader {
        \\    fn read(self: *Self) i32
        \\}
        \\const NotAReader = struct {
        \\    x: i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var v: NotAReader = .{ .x = 1 }
        \\    const r: Reader = Reader.from(NotAReader, &v)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'NotAReader' does not satisfy interface 'Reader': missing or mismatched method 'read'");
}

test "sema accepts generic functions static dispatch and if statements" {
    var ts = try TestSema.run(std.testing.allocator,
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\fn (self: i32) gt(other: i32) bool {
        \\    return self > other
        \\}
        \\fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = max(i32, 3, 7)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects generic constraint not satisfied" {
    try expectSemaError(
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\const Plain = struct {
        \\    x: i32,
        \\}
        \\fn max(comptime T: type where T: Ordered, a: T, b: T) T {
        \\    if (a.gt(b)) {
        \\        return a
        \\    }
        \\    return b
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: Plain = .{ .x = 1 }
        \\    const m: Plain = max(Plain, a, a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'Plain' does not satisfy interface 'Ordered': missing or mismatched method 'gt'");
}

test "sema rejects unknown generic type argument" {
    try expectSemaError(
        \\fn identity(comptime T: type, a: T) T {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i32 = identity(Missing, 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "unknown type 'Missing'");
}

test "sema rejects non-bool if condition" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var n: i32 = 1
        \\    if (n) {
        \\        std.io.println("bad")
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "if condition must be bool");
}

test "sema rejects for over non-builtin iterable" {
    try expectSemaError(
        \\const X = struct {
        \\    a: i32,
        \\}
        \\fn (self: *X) iterate() i32 {
        \\    return 0
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var x: X = .{ .a = 1 }
        \\    for x as item: i32 {
        \\        std.io.println(item)
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type 'X' is not a builtin iterable");
}

test "sema accepts dynamic construction of Self-parameter interface" {
    var ts = try TestSema.run(std.testing.allocator,
        \\interface Ordered {
        \\    fn gt(self: Self, other: Self) bool
        \\}
        \\fn (self: i32) gt(other: i32) bool {
        \\    return self > other
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: i32 = 1
        \\    const o: Ordered = Ordered.from(i32, &a)
        \\    std.io.println(o.gt(o))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
    try std.testing.expectEqual(@as(usize, 1), ts.sema.checked.iface_vtables.len);
}

test "sema rejects unknown interface method" {
    try expectSemaError(
        \\interface Reader {
        \\    fn read(self: *Self) i32
        \\}
        \\fn use(r: Reader) struct {} {
        \\    r.write()
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "interface 'Reader' has no method 'write'");
}

test "sema rejects truncate to wider type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const x: i16 = 1
        \\    const y: i64 = i64.truncate(x)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "truncate target type must be narrower than source");
}

test "sema rejects duplicate method for same receiver" {
    try expectSemaError(
        \\const A = struct {
        \\    x: i32,
        \\}
        \\fn (self: *A) f() i32 {
        \\    return 1
        \\}
        \\fn (self: *A) f() i32 {
        \\    return 2
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "duplicate function 'f' for the same receiver type");
}

test "sema accepts function values and Optional Result combinators" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const MyError = error{Bad}
        \\const OtherError = error{Plain}
        \\fn apply(x: i32, f: fn(i32) i32) i32 {
        \\    return f(x)
        \\}
        \\fn makeAdder() fn(i32) i32 {
        \\    return fn(x: i32) i32 { return x + 1 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f : fn(i32) i32 = fn(x: i32) i32 { return x * 2 }
        \\    std.io.println(f(21))
        \\    std.io.println(apply(5, fn(v: i32) i32 { return v + 1 }))
        \\    const h : fn(i32) i32 = makeAdder()
        \\    std.io.println(h(4))
        \\    const o: Optional(i32) = .{ .some = 5 }
        \\    std.io.println(Optional.unwrapOr(o, 9))
        \\    const m : Optional(i32) = Optional.map(o, fn(v: i32) i32 { return v + 1 })
        \\    const r: Result(i32, MyError) = .{ .ok = 10 }
        \\    const rm : Result(i32, MyError) = Result.map(r, fn(v: i32) i32 { return v * 3 })
        \\    const re: Result(i32, MyError) = .{ .err = .Bad }
        \\    const re2 : Result(i32, OtherError) = Result.map_err(re, fn(e: MyError) OtherError { return .Plain })
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts function literal capturing outer local" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const delta: i32 = 1
        \\    const f : fn(i32) i32 = fn(x: i32) i32 { return x + delta }
        \\    std.io.println(f(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects function literal with undefined identifier" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f: fn(i32) i32 = fn(x: i32) i32 { return x + missing }
        \\    std.io.println(f(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "undefined identifier 'missing'");
}

test "sema rejects assigning to captured outer local" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const delta: i32 = 1
        \\    const f: fn(i32) i32 = fn(x: i32) i32 {
        \\        delta = x
        \\        return delta
        \\    }
        \\    std.io.println(f(1))
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "cannot assign to captured constant 'delta'");
}

test "sema rejects Optional.map function with wrong parameter type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const o: Optional(i32) = .{ .some = 1 }
        \\    const m: Optional(i64) = Optional.map(o, fn(v: i64) i64 { return v })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Optional.map' function must take exactly one argument of type 'i32'");
}

test "sema rejects Optional.map function returning void" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const o: Optional(i32) = .{ .some = 1 }
        \\    const m: Optional(i32) = Optional.map(o, fn(v: i32) struct {} { return })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Optional.map function must not return struct {}");
}

test "sema rejects calling function value with wrong arity" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const f : fn(i32) i32 = fn(x: i32) i32 { return x }
        \\    const y: i32 = f(1, 2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "function value 'f' expects 1 argument(s), found 2");
}

test "sema accepts tuple types and std.iter combinators" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ 1, 2 }
        \\    const b: [2]i32 = .{ 3, 4 }
        \\    var z : std.iter.iterator = std.iter.zip(a, b)
        \\    while (true) {
        \\        switch (z.next()) {
        \\            .some as p => std.io.println(p.0 + p.1),
        \\            .none => { break },
        \\        }
        \\    }
        \\    const s: []const u8 = "hi"
        \\    var en : std.iter.iterator = std.iter.enumerate(s)
        \\    while (true) {
        \\        switch (en.next()) {
        \\            .some as p => std.io.println(p.0),
        \\            .none => { break },
        \\        }
        \\    }
        \\    var f : std.iter.iterator = std.iter.filter(a, fn(x: i32) bool { return x > 1 })
        \\    while (true) {
        \\        switch (f.next()) {
        \\            .some as v => std.io.println(v),
        \\            .none => { break },
        \\        }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects std.iter.zip with non-iterable source" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const n: i32 = 1
        \\    const z: i32 = std.iter.zip(n, n)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.iter.zip' expects array, slice, or string arguments, found 'i32'");
}

test "sema rejects std.iter.filter predicate with wrong return type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ 1, 2 }
        \\    const f: bool = std.iter.filter(a, fn(x: i32) i32 { return x })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.iter.filter' function must return 'bool'");
}

test "sema rejects std.iter.filter predicate with wrong parameter type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ 1, 2 }
        \\    const f: bool = std.iter.filter(a, fn(x: i64) bool { return x > 0 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.iter.filter' function must take exactly one argument of type 'i32'");
}

test "sema rejects unknown method on iterator type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ 1, 2 }
        \\    const z : std.iter.iterator = std.iter.enumerate(a)
        \\    z.count()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "iterator type has no method 'count'");
}

test "sema rejects out-of-range tuple field" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a: [2]i32 = .{ 1, 2 }
        \\    const b: [2]i32 = .{ 3, 4 }
        \\    var z : std.iter.iterator = std.iter.zip(a, b)
        \\    while (true) {
        \\        switch (z.next()) {
        \\            .some as p => std.io.println(p.2),
        \\            .none => { break },
        \\        }
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "type '(i32, i32)' has no field '2'");
}

test "sema accepts tuple literals with expected tuple type" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn makePair(x: i32, y: i32) (i32, i32) {
        \\    return (x, y)
        \\}
        \\fn sum(p: (i32, i32)) i32 {
        \\    return p.0 + p.1
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p : (i32, i32) = makePair(3, 4)
        \\    std.io.println(sum(p))
        \\    const q: (i32, []const u8) = (7, "ok")
        \\    std.io.println(q.1)
        \\    const t : (i64, i64) = (1, 2)
        \\    std.io.println(t.0 + t.1)
        \\    const nested : ((i64, i64), i64) = ((1, 2), 3)
        \\    const inner : (i64, i64) = nested.0
        \\    std.io.println(inner.1 + nested.1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects tuple literal with wrong element count" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: (i32, i32) = (1, 2, 3)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected tuple type with 2 elements, found 3");
}

test "sema rejects tuple literal with wrong element type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: (i32, i32) = (1, "a")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema rejects tuple literal with void element" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: (i32, i32) = (.{}, 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found 'struct {}'");
}

test "sema accepts std.thread spawn and join" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const WorkerError = error{Failed}
        \\fn worker(id: usize, tag: i32) Result(struct {}, WorkerError) {
        \\    std.io.println(id)
        \\    std.io.println(tag)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 7, 42 })
        \\    const handle : std.thread.Thread = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(struct {}, ThreadError) = handle.join()
        \\    switch (r) {
        \\        .ok => std.io.println("joined"),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("spawn failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects std.thread.spawn with non-function worker" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.thread.Thread, ThreadError) = std.thread.spawn(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.thread.spawn' requires a function value as first argument, found 'i64'");
}

test "sema rejects std.thread.spawn with wrong argument count" {
    try expectSemaError(
        \\const WorkerError = error{Failed}
        \\fn worker(a: i32, b: i32) Result(struct {}, WorkerError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected tuple type with 2 elements, found 1");
}

test "sema rejects std.thread.spawn with wrong argument type" {
    try expectSemaError(
        \\const WorkerError = error{Failed}
        \\fn worker(a: i32) Result(struct {}, WorkerError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ "x" })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema rejects std.thread.spawn worker with invalid return type" {
    try expectSemaError(
        \\fn worker(a: i32) i32 {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.thread.spawn' worker must return 'Result(struct {}, E)', found 'i32'");
}

test "sema rejects unknown method on Thread" {
    try expectSemaError(
        \\const WorkerError = error{Failed}
        \\fn worker(a: i32) Result(struct {}, WorkerError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ 1 })
        \\    const handle : std.thread.Thread = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    handle.bogus()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Thread has no method 'bogus'");
}

test "sema accepts std.task spawn and join" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const WorkerError = error{Failed}
        \\fn worker(id: usize, tag: i32) Result(struct {}, WorkerError) {
        \\    std.io.println(id)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.task.Task, TaskError) = std.task.spawn(worker, .{ 5, 9 })
        \\    const handle : std.task.Task = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    const r : Result(struct {}, TaskError) = handle.join()
        \\    switch (r) {
        \\        .ok => std.io.println("done"),
        \\        .err as e => switch (e) {
        \\            .SpawnFailed => std.io.println("spawn failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects std.task.spawn with non-function worker" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.task.Task, TaskError) = std.task.spawn(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.task.spawn' requires a function value as first argument, found 'i64'");
}

test "sema rejects std.task.spawn with wrong argument type" {
    try expectSemaError(
        \\const WorkerError = error{Failed}
        \\fn worker(a: i32) Result(struct {}, WorkerError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.task.Task, TaskError) = std.task.spawn(worker, .{ "x" })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.task.spawn arguments must match worker parameters");
}

test "sema rejects std.task.spawn worker with invalid return type" {
    try expectSemaError(
        \\fn worker(a: i32) i32 {
        \\    return a
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t: Result(std.task.Task, TaskError) = std.task.spawn(worker, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.task.spawn worker must return Result(T, E)");
}

test "sema rejects unknown method on Task" {
    try expectSemaError(
        \\const WorkerError = error{Failed}
        \\fn worker(a: i32) Result(struct {}, WorkerError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const t : Result(std.task.Task, TaskError) = std.task.spawn(worker, .{ 1 })
        \\    const handle : std.task.Task = switch (t) {
        \\        .ok as h => h,
        \\        .err as e => return .{ .ok = .{} },
        \\    }
        \\    handle.detach()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Task has no method 'detach'");
}

test "sema accepts std.sync.Mutex with pointer and value receivers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const WorkerError = error{Failed}
        \\fn worker(m: *std.sync.Mutex, p: *i32) Result(struct {}, WorkerError) {
        \\    m.lock()
        \\    *p += 1
        \\    m.unlock()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var counter: i32 = 0
        \\    var m: std.sync.Mutex = std.sync.Mutex.init()
        \\    m.lock()
        \\    m.unlock()
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ &m, &counter })
        \\    m.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects unknown method on Mutex" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    m.destroy()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Mutex has no method 'destroy' (supported: lock, unlock, tryLock, deinit)");
}

test "sema rejects std.sync.Mutex.init with arguments" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m: std.sync.Mutex = std.sync.Mutex.init(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.sync.Mutex.init' expects 0 arguments, found 1");
}

test "sema accepts Mutex tryLock with pointer and value receivers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn probe(m: *std.sync.Mutex) struct {} {
        \\    std.io.println(m.tryLock())
        \\    m.unlock()
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    std.io.println(m.tryLock())
        \\    m.unlock()
        \\    probe(&m)
        \\    m.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Mutex.tryLock with arguments" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    const ok: bool = m.tryLock(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'tryLock' expects 0 arguments, found 1");
}

test "sema accepts std.sync.RwLock with pointer and value receivers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const WorkerError = error{Failed}
        \\fn writer(lock: *std.sync.RwLock, data: *i32) Result(struct {}, WorkerError) {
        \\    lock.lockWrite()
        \\    *data = 42
        \\    lock.unlockWrite()
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var lock: std.sync.RwLock = std.sync.RwLock.init()
        \\    var data: i32 = 0
        \\    lock.lockRead()
        \\    lock.unlockRead()
        \\    lock.lockWrite()
        \\    lock.unlockWrite()
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(writer, .{ &lock, &data })
        \\    lock.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects unknown method on RwLock" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var lock : std.sync.RwLock = std.sync.RwLock.init()
        \\    lock.tryLock()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "RwLock has no method 'tryLock' (supported: lockRead, unlockRead, lockWrite, unlockWrite, deinit)");
}

test "sema rejects std.sync.RwLock.init with arguments" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var lock: std.sync.RwLock = std.sync.RwLock.init(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.sync.RwLock.init' expects 0 arguments, found 1");
}

test "sema accepts std.sync.Atomic with pointer and value receivers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const WorkerError = error{Failed}
        \\fn worker(a: *std.sync.Atomic(i32)) Result(struct {}, WorkerError) {
        \\    a.fetchAdd(1)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: std.sync.Atomic(i32) = std.sync.Atomic(i32).init(10)
        \\    a.fetchAdd(1)
        \\    a.fetchSub(1)
        \\    const old : i32 = a.swap(20)
        \\    a.store(old)
        \\    std.io.println(a.load())
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(worker, .{ &a })
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects unknown method on Atomic" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(0)
        \\    a.compareAndSwap(1, 2)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Atomic has no method 'compareAndSwap' (supported: load, store, fetchAdd, fetchSub, swap, fetchAnd, fetchOr, fetchXor, cmpxchg)");
}

test "sema rejects unsupported Atomic element type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: std.sync.Atomic(f128) = std.sync.Atomic(f128).init(1.0)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.sync.Atomic' requires an integer type up to 128 bits or a floating-point type up to 64 bits, found 'f128'");
}

test "sema rejects Atomic.init with wrong argument type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a: std.sync.Atomic(i32) = std.sync.Atomic(i32).init("x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema accepts std.async start map run" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut: std.async.Future(i32) = std.async.start(compute, .{ 21 })
        \\    const doubled : std.async.Future(i32) = std.async.map(fut, fn(v: i32) i32 { return v + 1 })
        \\    const result : Result(i32, AsyncError) = std.async.run(doubled)
        \\    switch (result) {
        \\        .ok as val => std.io.println(val),
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects std.async.start with non-function worker" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut: std.async.Future(i32) = std.async.start(1, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.async.start' requires a function value as first argument, found 'i64'");
}

test "sema rejects std.async.start worker returning non-Result" {
    try expectSemaError(
        \\fn worker(x: i32) i32 {
        \\    return x
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut: std.async.Future(i32) = std.async.start(worker, .{ 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.async.start' worker must return 'Result(T, E)', found 'i32'");
}

test "sema rejects std.async.map function with wrong parameter type" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 1 })
        \\    const m: std.async.Future(i32) = std.async.map(fut, fn(v: i64) i32 { return 1 })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.async.map' function parameter type mismatch: expected 'i32', found 'i64'");
}

test "sema rejects std.async.map function returning void" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 1 })
        \\    const m: std.async.Future(i32) = std.async.map(fut, fn(v: i32) struct {} { return })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.async.map function must not return struct {}");
}

test "sema rejects std.async.run with non-Future argument" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, AsyncError) = std.async.run(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.async.run' expects a Future as first argument, found 'i64'");
}

test "sema rejects unknown std.async method" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 1 })
        \\    const j: bool = std.async.cancel(fut)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.async has no method 'cancel' (supported: start, map, andThen, join, race, run)");
}

test "sema rejects Future with void element type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var f: std.async.Future(struct {}) = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.async.Future payload cannot be struct {}");
}

test "sema accepts std.sync.Channel with pointer and value receivers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const WorkerError = error{Failed}
        \\fn producer(ch: *std.sync.Channel(i32)) Result(struct {}, WorkerError) {
        \\    ch.send(1)
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch: std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    ch.send(5)
        \\    const r : Optional(i32) = ch.receive()
        \\    switch (r) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(0),
        \\    }
        \\    ch.close()
        \\    const t : Result(std.thread.Thread, ThreadError) = std.thread.spawn(producer, .{ &ch })
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects unknown method on Channel" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    ch.tryPop(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Channel has no method 'tryPop' (supported: send, trySend, receive, tryReceive, close, len, isEmpty, isClosed)");
}

test "sema rejects Channel with void element type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch: std.sync.Channel(struct {}) = undefined
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.sync.Channel' element type cannot be 'struct {}'");
}

test "sema rejects Channel.send with wrong argument type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    ch.send("x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema accepts std.sync.Channel.init with capacity" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch: std.sync.Channel(i32) = std.sync.Channel(i32).init(4)
        \\    ch.send(1)
        \\    ch.close()
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects std.sync.Channel.init with wrong argument type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch: std.sync.Channel(i32) = std.sync.Channel(i32).init("x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'u64', found '[]const u8'");
}

test "sema rejects std.sync.Channel.init with too many arguments" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch: std.sync.Channel(i32) = std.sync.Channel(i32).init(4, 5)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.sync.Channel.init' expects 0 or 1 arguments, found 2");
}

test "sema accepts Channel trySend and tryReceive" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn probe(ch: *std.sync.Channel(i32)) struct {} {
        \\    const ok : bool = ch.trySend(1)
        \\    std.io.println(ok)
        \\    const r : Optional(i32) = ch.tryReceive()
        \\    switch (r) {
        \\        .some as v => std.io.println(v),
        \\        .none => std.io.println(0),
        \\    }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init(1)
        \\    probe(&ch)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Channel.trySend with wrong argument type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    const ok: bool = ch.trySend("x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema rejects Channel.tryReceive with arguments" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    const r: Optional(i32) = ch.tryReceive(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Channel.tryReceive' expects 0 arguments, found 1");
}

test "sema accepts Channel introspection methods" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn probe(ch: *std.sync.Channel(i32)) struct {} {
        \\    std.io.println(ch.len())
        \\    std.io.println(ch.isEmpty())
        \\    std.io.println(ch.isClosed())
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    std.io.println(ch.len())
        \\    std.io.println(ch.isEmpty())
        \\    std.io.println(ch.isClosed())
        \\    probe(&ch)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Channel.len with arguments" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var ch : std.sync.Channel(i32) = std.sync.Channel(i32).init()
        \\    const n: u64 = ch.len(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Channel.len' expects 0 arguments, found 1");
}

test "sema accepts std.async andThen join race" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x * 2 }
        \\}
        \\fn step(v: i32) std.async.Future(i32) {
        \\    return std.async.start(compute, .{ v + 1 })
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.async.Future(i32) = std.async.start(compute, .{ 3 })
        \\    const b : std.async.Future(i32) = std.async.start(compute, .{ 4 })
        \\    const chained : std.async.Future(i32) = std.async.andThen(a, step)
        \\    const r1 : Result(i32, AsyncError) = std.async.run(chained)
        \\    const joined : std.async.Future((i32, i32)) = std.async.join(a, b)
        \\    const r2 : Result((i32, i32), AsyncError) = std.async.run(joined)
        \\    switch (r2) {
        \\        .ok as pair => {
        \\            std.io.println(pair.0)
        \\            std.io.println(pair.1)
        \\        },
        \\        .err as e => switch (e) {
        \\            .AsyncFailed => std.io.println("failed"),
        \\        },
        \\    }
        \\    const raced : std.async.Future(i32) = std.async.race(a, b)
        \\    const r3 : Result(i32, AsyncError) = std.async.run(raced)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects std.async.andThen function returning non-Future" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 1 })
        \\    const chained: std.async.Future(i32) = std.async.andThen(fut, fn(v: i32) i32 { return v })
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.async.andThen function must return Future(U)");
}

test "sema rejects std.async.andThen function with wrong parameter type" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn step(v: i64) std.async.Future(i32) {
        \\    return std.async.start(compute, .{ 1 })
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 1 })
        \\    const chained: std.async.Future(i32) = std.async.andThen(fut, step)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.async.andThen' function parameter type mismatch: expected 'i32', found 'i64'");
}

test "sema rejects std.async.join with non-Future argument" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const fut : std.async.Future(i32) = std.async.start(compute, .{ 1 })
        \\    const j: std.async.Future((i32, i32)) = std.async.join(fut, 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'std.async.join' expects a Future as second argument, found 'i64'");
}

test "sema rejects std.async.race with mismatched element types" {
    try expectSemaError(
        \\const ComputeError = error{Invalid}
        \\fn compute32(x: i32) Result(i32, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn compute64(x: i64) Result(i64, ComputeError) {
        \\    return .{ .ok = x }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : std.async.Future(i32) = std.async.start(compute32, .{ 1 })
        \\    const b : std.async.Future(i64) = std.async.start(compute64, .{ 2 })
        \\    const r: std.async.Future(i32) = std.async.race(a, b)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "std.async.race futures must have the same element type");
}

test "sema accepts Result or_else and context" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const MyError = error{Bad}
        \\const OtherError = error{Recovered, ContextFailed}
        \\fn recover(e: MyError) Result(i32, OtherError) {
        \\    return .{ .ok = 99 }
        \\}
        \\fn makeOk() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const a : Result(i32, MyError) = makeOk()
        \\    const r1 : Result(i32, OtherError) = Result.or_else(a, recover)
        \\    switch (r1) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Recovered => std.io.println("recovered"),
        \\            .ContextFailed => std.io.println("ctx"),
        \\        },
        \\    }
        \\    const ctx: OtherError = .ContextFailed
        \\    const r2 : Result(i32, OtherError) = Result.context(a, ctx)
        \\    switch (r2) {
        \\        .ok as v => std.io.println(v),
        \\        .err as e => switch (e) {
        \\            .Recovered => std.io.println("recovered"),
        \\            .ContextFailed => std.io.println("ctx"),
        \\        },
        \\    }
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Result.or_else with non-function argument" {
    try expectSemaError(
        \\const MyError = error{Bad}
        \\fn makeOk() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, MyError) = Result.or_else(makeOk(), 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Result.or_else' requires a function value, found 'i64'");
}

test "sema rejects Result.or_else function returning non-Result" {
    try expectSemaError(
        \\const MyError = error{Bad}
        \\fn recover(e: MyError) i32 {
        \\    return 1
        \\}
        \\fn makeOk() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, MyError) = Result.or_else(makeOk(), recover)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Result.or_else' function must return 'Result(i32, F)', found 'i32'");
}

test "sema rejects Result.or_else function with wrong parameter type" {
    try expectSemaError(
        \\const MyError = error{Bad}
        \\const OtherError = error{Recovered}
        \\fn recover(e: i32) Result(i32, OtherError) {
        \\    return .{ .ok = 1 }
        \\}
        \\fn makeOk() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, MyError) = Result.or_else(makeOk(), recover)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Result.or_else' function must take exactly one argument of type 'MyError'");
}

test "sema rejects Result.or_else with void ok type" {
    try expectSemaError(
        \\const MyError = error{Bad}
        \\const OtherError = error{Recovered}
        \\fn recover(e: MyError) Result(struct {}, OtherError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn makeVoid() Result(struct {}, MyError) {
        \\    return .{ .ok = .{} }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, MyError) = Result.or_else(makeVoid(), recover)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Result.or_else' requires a non-void ok type");
}

test "sema rejects Result.context with non-error argument" {
    try expectSemaError(
        \\const MyError = error{Bad}
        \\fn makeOk() Result(i32, MyError) {
        \\    return .{ .ok = 7 }
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const r: Result(i32, MyError) = Result.context(makeOk(), 1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Result.context' requires an error value, found 'i64'");
}

test "sema accepts Atomic.cmpxchg with pointer and value receivers" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn bump(a: *std.sync.Atomic(i32)) struct {} {
        \\    const r : (bool, i32) = a.cmpxchg(1, 2)
        \\    std.io.println(r.0)
        \\    std.io.println(r.1)
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(1)
        \\    const r : (bool, i32) = a.cmpxchg(1, 2)
        \\    std.io.println(r.0)
        \\    std.io.println(r.1)
        \\    bump(&a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Atomic.cmpxchg with wrong argument count" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(1)
        \\    const r: (bool, i32) = a.cmpxchg(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Atomic.cmpxchg' expects 2 arguments, found 1");
}

test "sema rejects Atomic.cmpxchg with wrong argument type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(1)
        \\    const r: (bool, i32) = a.cmpxchg(1, "x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema accepts Atomic bitwise fetch operations" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn probe(a: *std.sync.Atomic(i32)) struct {} {
        \\    std.io.println(a.fetchAnd(7))
        \\    std.io.println(a.fetchOr(8))
        \\    std.io.println(a.fetchXor(3))
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(12)
        \\    std.io.println(a.fetchAnd(7))
        \\    std.io.println(a.fetchOr(8))
        \\    std.io.println(a.fetchXor(3))
        \\    probe(&a)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Atomic.fetchAnd with wrong argument type" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var a : std.sync.Atomic(i32) = std.sync.Atomic(i32).init(12)
        \\    const r: i32 = a.fetchAnd("x")
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "expected type 'i32', found '[]const u8'");
}

test "sema accepts println for struct, tuple, Optional and Result" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const Point = struct {
        \\    x: i32,
        \\    y: i32,
        \\}
        \\const Err = error{Empty}
        \\fn main() Result(struct {}, ProcessError) {
        \\    const p: Point = .{ .x = 1, .y = 2 }
        \\    std.io.println(p)
        \\    const t: (i32, bool) = (3, true)
        \\    std.io.println(t)
        \\    const o: Optional(i32) = .{ .some = 4 }
        \\    std.io.println(o)
        \\    const r: Result(i32, Err) = .{ .err = .Empty }
        \\    std.io.println(r)
        \\    const n: Optional(i32) = .{ .none }
        \\    std.io.println(n)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts println for struct containing pointer" {
    var ts = try TestSema.run(std.testing.allocator,
        \\const Holder = struct {
        \\    p: *i32,
        \\}
        \\fn main() Result(struct {}, ProcessError) {
        \\    var n: i32 = 1
        \\    var h: Holder = undefined
        \\    h.p = &n
        \\    std.io.println(h)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts println for Optional of non-u8 slice" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    const o: Optional([]i32) = .{ .none }
        \\    std.io.println(o)
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema accepts Condvar methods" {
    var ts = try TestSema.run(std.testing.allocator,
        \\fn main() Result(struct {}, ProcessError) {
        \\    var m : std.sync.Mutex = std.sync.Mutex.init()
        \\    var cv : std.sync.Condvar = std.sync.Condvar.init()
        \\    m.lock()
        \\    cv.wait(m)
        \\    cv.wait(&m)
        \\    cv.signal()
        \\    cv.broadcast()
        \\    m.unlock()
        \\    cv.deinit()
        \\    m.deinit()
        \\    return .{ .ok = .{} }
        \\}
        \\
    );
    defer ts.deinit();
    try std.testing.expect(ts.sema.diagnostic == null);
}

test "sema rejects Condvar.wait with non-Mutex argument" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var cv : std.sync.Condvar = std.sync.Condvar.init()
        \\    cv.wait(1)
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "'Condvar.wait' expects a Mutex, found 'i64'");
}

test "sema rejects unknown method on Condvar" {
    try expectSemaError(
        \\fn main() Result(struct {}, ProcessError) {
        \\    var cv : std.sync.Condvar = std.sync.Condvar.init()
        \\    cv.destroy()
        \\    return .{ .ok = .{} }
        \\}
        \\
    , "Condvar has no method 'destroy' (supported: wait, signal, broadcast, deinit)");
}
