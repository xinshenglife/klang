const std = @import("std");
const ast = @import("ast.zig");
const sema = @import("sema.zig");
const lexer = @import("lexer.zig");

const Type = sema.Type;

fn isU8Type(t: Type) bool {
    return switch (t) {
        .int => |it| it.signed == false and it.bits == 8,
        else => false,
    };
}

fn isStrLikeType(t: Type) bool {
    return t == .str or (t == .slice and isU8Type(t.slice.elem.*));
}

fn appendIrBytes(allocator: std.mem.Allocator, buf: *std.ArrayList(u8), bytes: []const u8) !void {
    const hex = "0123456789ABCDEF";
    for (bytes) |b| {
        if (b >= 0x20 and b <= 0x7e and b != '"' and b != '\\') {
            try buf.append(allocator, b);
        } else {
            try buf.append(allocator, '\\');
            try buf.append(allocator, hex[b >> 4]);
            try buf.append(allocator, hex[b & 0x0f]);
        }
    }
}

const Val = struct {
    repr: []const u8,
    ty: Type,
};

pub const TestConfig = struct {
    enabled: bool = false,
    filter: ?[]const u8 = null,
    run_name: ?[]const u8 = null,
    verbose: bool = false,
};

const LVal = struct {
    ptr: []const u8,
    ty: Type,
};

const VarSlot = struct {
    alloca: []const u8,
    ty: Type,
    init_fn: ?[]const u8 = null,
};

const Scope = struct {
    vars: std.StringHashMapUnmanaged(VarSlot) = .empty,
    defers: std.ArrayList(*const ast.Expr) = .empty,
};

const LoopCtx = struct {
    break_label: []const u8,
    continue_label: []const u8,
    scope_depth: usize,
};

const Gen = struct {
    allocator: std.mem.Allocator,
    checked: *const sema.Checked,
    globals: std.ArrayList(u8) = .empty,
    funcs: std.ArrayList(u8) = .empty,
    body: std.ArrayList(u8) = .empty,
    allocas: std.ArrayList(u8) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    tls_slots: std.StringHashMapUnmanaged(VarSlot) = .empty,
    loops: std.ArrayList(LoopCtx) = .empty,
    val_counter: usize = 0,
    label_counter: usize = 0,
    var_counter: usize = 0,
    str_counter: usize = 0,
    current_label: []const u8 = "",
    is_main: bool = false,
    current_ret: Type = .void,
    is_test_fn: bool = false,
    test_mode: bool = false,
    test_verbose: bool = false,
    uses_fmt_i32: bool = false,
    uses_fmt_u32: bool = false,
    uses_fmt_i64: bool = false,
    uses_fmt_u64: bool = false,
    uses_fmt_str: bool = false,
    uses_fmt_float: bool = false,
    uses_fmt_i32_nonl: bool = false,
    uses_fmt_u32_nonl: bool = false,
    uses_fmt_i64_nonl: bool = false,
    uses_fmt_u64_nonl: bool = false,
    uses_fmt_str_nonl: bool = false,
    uses_fmt_float_nonl: bool = false,
    uses_fmt_s: bool = false,
    uses_fmt_ptr: bool = false,
    uses_fmt_ptr_nonl: bool = false,
    uses_async: bool = false,
    uses_task_pool: bool = false,
    uses_atomic128: bool = false,
    lit_counter: usize = 0,
    uses_print_u128: bool = false,
    uses_print_i128: bool = false,
    uses_print_f128: bool = false,
    uses_bool_puts: bool = false,
    uses_bounds_check: bool = false,
    uses_arraylist_bounds_check: bool = false,
    uses_iface_check: bool = false,
    uses_union_check: bool = false,
    uses_shift_check: bool = false,
    uses_panic: bool = false,
    uses_overflow_check: bool = false,
    uses_div_zero_check: bool = false,
    extra_decls: std.ArrayList(u8) = .empty,
    declared_intrinsics: std.StringHashMapUnmanaged(void) = .empty,
    uses_allocator_init: bool = false,
    emitted_err_tags: std.AutoHashMapUnmanaged(i32, void) = .empty,
    last_switch_diverged: bool = false,
    trampolines: std.ArrayList([]const u8) = .empty,
    next_tramp_id: usize = 0,
    iface_tramp_counter: usize = 0,
    dbg_id: usize = 0,
    file_names: []const []const u8 = &.{},
    cur_file_id: u32 = 0,
    dbg_locs: std.ArrayList(DbgLoc) = .empty,
    dbg_loc_map: std.AutoHashMapUnmanaged(u64, usize) = .empty,
    dbg_vars: std.ArrayList(DbgVar) = .empty,
    dbg_types: std.ArrayList(DbgType) = .empty,
    dbg_declares: std.ArrayList(u8) = .empty,
    lto: bool = false,
    windows: bool = false,
    ptr_bits: u8 = @bitSizeOf(usize),
    restricted: bool = false,
    coro_asm: u8 = 0,
    runtime_asm: u8 = 0,

    fn newTemp(self: *Gen) ![]const u8 {
        const id = self.val_counter;
        self.val_counter += 1;
        return std.fmt.allocPrint(self.allocator, "%t{d}", .{id});
    }

    fn newLabel(self: *Gen) ![]const u8 {
        const id = self.label_counter;
        self.label_counter += 1;
        return std.fmt.allocPrint(self.allocator, "bb{d}", .{id});
    }

    fn callocIntType(self: *const Gen) []const u8 {
        return if (self.ptr_bits == 32) "i32" else "i64";
    }

    fn emitCalloc(self: *Gen, dst: []const u8, count: usize, size: usize) !void {
        const it = self.callocIntType();
        try self.emit("  {s} = call ptr @calloc({s} {d}, {s} {d})\n", .{ dst, it, count, it, size });
    }

    fn emit(self: *Gen, comptime fmt: []const u8, args: anytype) !void {
        try self.body.print(self.allocator, fmt, args);
    }

    const DbgLoc = struct { line: u32, col: u32, file_id: u32, scope_id: usize };
    const DbgVar = struct { name: []const u8, scope_id: usize, file_id: u32, line: u32, col: u32, type_id: usize, id: usize };
    const DbgType = struct { name: []const u8, bits: u32, encoding: u32, id: usize };

    fn getDebugLocId(self: *Gen, scope_id: usize, file_id: u32, loc: ast.Loc) !usize {
        const key: u64 = (@as(u64, @intCast(scope_id)) << 40) | (@as(u64, file_id & 0xff) << 32) | (@as(u64, loc.line & 0xffff) << 16) | @as(u64, loc.col & 0xffff);
        if (self.dbg_loc_map.get(key)) |idx| return 5000 + idx;
        const idx = self.dbg_locs.items.len;
        try self.dbg_locs.append(self.allocator, .{ .line = loc.line, .col = loc.col, .file_id = file_id, .scope_id = scope_id });
        try self.dbg_loc_map.put(self.allocator, key, idx);
        return 5000 + idx;
    }

    fn markDebugLoc(self: *Gen, loc: ast.Loc) !void {
        if (self.dbg_id == 0) return;
        const id = try self.getDebugLocId(self.dbg_id, self.cur_file_id, loc);
        try self.body.print(self.allocator, "; __klang_dbg {d}\n", .{id});
    }

    fn getDebugTypeId(self: *Gen, ty: Type) !usize {
        const lt = try self.llvmTypeAlloc(ty);
        const bits: u32 = switch (ty) {
            .int => |it| it.bits,
            .bool_t => 1,
            .float => |ft| ft.bits,
            .slice, .str => @as(u32, self.ptr_bits) + 64,
            .pointer, .func_t, .interface_t => self.ptr_bits,
            else => 64,
        };
        const enc: u32 = switch (ty) {
            .int => |it| if (it.signed) 5 else 7,
            .bool_t => 2,
            .float => 4,
            else => 7,
        };
        const id = 4000 + self.dbg_types.items.len;
        try self.dbg_types.append(self.allocator, .{ .name = lt, .bits = bits, .encoding = enc, .id = id });
        return id;
    }

    fn addDebugVar(self: *Gen, name: []const u8, ty: Type, alloca_name: []const u8, loc: ast.Loc) !void {
        if (self.dbg_id == 0) return;
        const type_id = try self.getDebugTypeId(ty);
        const id = 6000 + self.dbg_vars.items.len;
        try self.dbg_vars.append(self.allocator, .{
            .name = name,
            .scope_id = self.dbg_id,
            .file_id = self.cur_file_id,
            .line = loc.line,
            .col = loc.col,
            .type_id = type_id,
            .id = id,
        });
        const loc_id = try self.getDebugLocId(self.dbg_id, self.cur_file_id, loc);
        try self.dbg_declares.print(self.allocator, "  call void @llvm.dbg.declare(metadata ptr {s}, metadata !{d}, metadata !DIExpression()), !dbg !{d}\n", .{ alloca_name, id, loc_id });
    }

    fn emitGlobal(self: *Gen, comptime fmt: []const u8, args: anytype) !void {
        try self.globals.print(self.allocator, fmt, args);
    }

    fn startBlock(self: *Gen, label: []const u8) void {
        self.body.print(self.allocator, "{s}:\n", .{label}) catch unreachable;
        self.current_label = label;
    }

    fn payloadType(self: *Gen, t: Type) ![]const u8 {
        if (t == .void) return "i8";
        return self.llvmTypeAlloc(t);
    }

    fn llvmTypeAlloc(self: *Gen, t: Type) anyerror![]const u8 {
        return switch (t) {
            .void => "void",
            .bool_t => "i1",
            .int => |it| try std.fmt.allocPrint(self.allocator, "i{d}", .{it.bits}),
            .float => |ft| switch (ft.bits) {
                16 => "half",
                32 => "float",
                64 => "double",
                128 => "fp128",
                else => unreachable,
            },
            .str => "%klang.str",
            .array => |a| try std.fmt.allocPrint(self.allocator, "[{d} x {s}]", .{ a.len, try self.llvmTypeAlloc(a.elem.*) }),
            .slice => "%klang.slice",
            .pointer => "ptr",
            .struct_t => |s| try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{s.name}),
            .enum_t => |e| try std.fmt.allocPrint(self.allocator, "i{d}", .{e.backing.bits}),
            .union_t => |u| try std.fmt.allocPrint(self.allocator, "%union.{s}", .{u.name}),
            .error_set => "i32",
            .result_t => |r| try std.fmt.allocPrint(self.allocator, "{{ i8, {s}, {s} }}", .{ try self.payloadType(r.ok.*), try self.payloadType(r.err.*) }),
            .optional_t => |o| try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{try self.payloadType(o.payload.*)}),
            .interface_t => |i| try std.fmt.allocPrint(self.allocator, "%klang.iface.{s}", .{i.name}),
            .func_t => "%klang.fn",
            .allocator => "%klang.allocator",
            .self_t => unreachable,
            .assoc_t => unreachable,
        };
    }

    fn emitStructDefs(self: *Gen) !void {
        try self.globals.appendSlice(self.allocator, "%klang.allocator = type { ptr, ptr, ptr, ptr }\n");
        try self.globals.appendSlice(self.allocator, "%klang.alloc_ctx = type { ptr, %klang.fn, %klang.fn, %klang.fn }\n");
        try self.globals.appendSlice(self.allocator, "%klang.fn = type { ptr, ptr }\n");
        for (self.checked.funcs) |fi| {
            if (self.checked.func_captures.get(fi.symbol)) |caps| {
                if (caps.len > 0) {
                    try self.globals.print(self.allocator, "%klang.env.{s} = type {{ ", .{fi.symbol});
                    for (caps, 0..) |_, ci| {
                        if (ci > 0) try self.globals.appendSlice(self.allocator, ", ");
                        try self.globals.appendSlice(self.allocator, "ptr");
                    }
                    try self.globals.appendSlice(self.allocator, " }\n");
                }
            }
        }
        for (self.checked.structs) |si| {
            if (si.fields.len == 0) {
                try self.globals.print(self.allocator, "%struct.{s} = type {{}}\n", .{si.name});
                continue;
            }
            try self.globals.print(self.allocator, "%struct.{s} = type {{ ", .{si.name});
            for (si.fields, 0..) |f, i| {
                if (i > 0) try self.globals.appendSlice(self.allocator, ", ");
                try self.globals.appendSlice(self.allocator, try self.llvmTypeAlloc(f.ty.*));
            }
            try self.globals.appendSlice(self.allocator, " }\n");
        }
        for (self.checked.unions) |ui| {
            const lay = try self.unionLayout(ui);
            if (!ui.is_tagged) {
                const storage = try self.unionStorageType(lay.alignment, lay.size);
                try self.globals.print(self.allocator, "%union.{s} = type {{ {s} }}\n", .{ ui.name, storage });
            } else if (!lay.has_payload) {
                const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                try self.globals.print(self.allocator, "%union.{s} = type {{ {s} }}\n", .{ ui.name, tag_lt });
            } else {
                const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                const storage = try self.unionStorageType(lay.payload_align, lay.payload_size);
                try self.globals.print(self.allocator, "%union.{s} = type {{ {s}, {s} }}\n", .{ ui.name, tag_lt, storage });
            }
        }
        for (self.checked.interfaces) |iface| {
            try self.globals.print(self.allocator, "%klang.iface.{s} = type {{ ptr, ptr }}\n", .{iface.name});
            try self.globals.print(self.allocator, "%klang.vtable.{s} = type {{", .{iface.name});
            for (iface.methods, 0..) |_, i| {
                if (i > 0) try self.globals.appendSlice(self.allocator, ",");
                try self.globals.appendSlice(self.allocator, " ptr");
            }
            try self.globals.appendSlice(self.allocator, " }\n");
        }
    }

    fn emitInterfaceSupport(self: *Gen) !void {
        for (self.checked.iface_vtables, 0..) |vt, vti| {
            const iface = vt.iface;
            try self.emitGlobal("@klang_vtable_{s}_{d} = private constant %klang.vtable.{s} ", .{ iface.name, vti, iface.name });
            if (iface.methods.len == 0) {
                try self.globals.appendSlice(self.allocator, "zeroinitializer\n");
            } else {
                try self.globals.appendSlice(self.allocator, "{ ");
                for (iface.methods, 0..) |_, mi| {
                    if (mi > 0) try self.globals.appendSlice(self.allocator, ", ");
                    try self.globals.print(self.allocator, "ptr @klang_iface_{s}_{d}_{d}", .{ iface.name, vti, mi });
                }
                try self.globals.appendSlice(self.allocator, " }\n");
            }
            for (iface.methods, 0..) |m, mi| {
                const f = self.checked.lookupFuncBySymbol(vt.method_symbols[mi]).?;
                try self.genIfaceThunk(vt, vti, mi, f, m);
            }
        }
    }

    fn hasSelfPattern(t: Type) bool {
        return switch (t) {
            .self_t => true,
            .slice => |s| hasSelfPattern(s.elem.*),
            .array => |a| hasSelfPattern(a.elem.*),
            .pointer => |p| hasSelfPattern(p.elem.*),
            .optional_t => |o| hasSelfPattern(o.payload.*),
            .result_t => |r| hasSelfPattern(r.ok.*) or hasSelfPattern(r.err.*),
            .func_t => |f| blk: {
                for (f.params) |pt| {
                    if (hasSelfPattern(pt)) break :blk true;
                }
                break :blk hasSelfPattern(f.ret);
            },
            else => false,
        };
    }

    fn genIfaceThunk(self: *Gen, vt: sema.IfaceVtable, vti: usize, mi: usize, f: *const sema.FuncInfo, m: sema.InterfaceMethodInfo) !void {
        const iface = vt.iface;
        const iface_ty: Type = .{ .interface_t = iface };
        const ret_iface_ty = try sema.replaceSelfType(self.allocator, m.ret, iface_ty);
        const ret_lt = try self.llvmTypeAlloc(ret_iface_ty);
        const param_iface_tys = try self.allocator.alloc(Type, m.params.len);
        for (m.params, 0..) |pt, pi| {
            param_iface_tys[pi] = try sema.replaceSelfType(self.allocator, pt, iface_ty);
        }
        var header: std.ArrayList(u8) = .empty;
        try header.print(self.allocator, "define {s} @klang_iface_{s}_{d}_{d}(ptr %data", .{ ret_lt, iface.name, vti, mi });
        for (param_iface_tys, 0..) |pt, pi| {
            const plt = try self.llvmTypeAlloc(pt);
            try header.print(self.allocator, ", {s} %arg.{d}", .{ plt, pi });
        }
        try header.appendSlice(self.allocator, ") {\nentry:\n");

        const saved_body = self.body;
        self.body = .empty;
        var call_args: std.ArrayList(u8) = .empty;
        try call_args.appendSlice(self.allocator, "ptr null");
        switch (m.recv_kind) {
            .ptr, .ptr_const => try call_args.appendSlice(self.allocator, ", ptr %data"),
            .value => {
                const clt = try self.llvmTypeAlloc(vt.concrete);
                try self.emit("  %self = load {s}, ptr %data\n", .{clt});
                try call_args.print(self.allocator, ", {s} %self", .{clt});
            },
        }
        for (m.params, 0..) |pt, pi| {
            const concrete_pt = f.params[pi + 1];
            const arg_name = try std.fmt.allocPrint(self.allocator, "%arg.{d}", .{pi});
            const conv = try self.convertIfaceValue(pt, concrete_pt, arg_name, iface_ty, vti, false);
            const clt = try self.llvmTypeAlloc(concrete_pt);
            try call_args.print(self.allocator, ", {s} {s}", .{ clt, conv });
        }
        if (ret_iface_ty == .void) {
            try self.emit("  call void @{s}({s})\n  ret void\n", .{ f.symbol, call_args.items });
        } else {
            const concrete_ret = f.ret;
            const crlt = try self.llvmTypeAlloc(concrete_ret);
            try self.emit("  %callres = call {s} @{s}({s})\n", .{ crlt, f.symbol, call_args.items });
            const out = try self.convertIfaceValue(m.ret, concrete_ret, "%callres", iface_ty, vti, true);
            try self.emit("  ret {s} {s}\n", .{ ret_lt, out });
        }
        const body_bytes = try self.allocator.dupe(u8, self.body.items);
        self.body = saved_body;
        try self.funcs.appendSlice(self.allocator, header.items);
        try self.funcs.appendSlice(self.allocator, body_bytes);
        try self.funcs.appendSlice(self.allocator, "}\n\n");
    }

    fn genFuncTrampoline(self: *Gen, pattern: Type, concrete: Type, iface_ty: Type, vti: usize, to_iface: bool) ![]const u8 {
        const iface_ft = try sema.replaceSelfType(self.allocator, pattern, iface_ty);
        const pat_ft = pattern.func_t;
        const con_ft = concrete.func_t;
        const iface_params = iface_ft.func_t.params;
        const iface_ret = iface_ft.func_t.ret;
        const dst_params = if (to_iface) iface_params else con_ft.params;
        const dst_ret = if (to_iface) iface_ret else con_ft.ret;
        const dst_ret_lt = try self.llvmTypeAlloc(dst_ret);
        const tramp_name = try std.fmt.allocPrint(self.allocator, "klang_iface_tramp_{d}", .{self.iface_tramp_counter});
        self.iface_tramp_counter += 1;

        const saved_body = self.body;
        self.body = .empty;
        try self.emit("  %orig = load %klang.fn, ptr %env\n", .{});
        try self.emit("  %code = extractvalue %klang.fn %orig, 0\n", .{});
        try self.emit("  %oenv = extractvalue %klang.fn %orig, 1\n", .{});
        var call_buf: std.ArrayList(u8) = .empty;
        try call_buf.appendSlice(self.allocator, "ptr %oenv");
        for (dst_params, 0..) |_, pi| {
            const incoming = try std.fmt.allocPrint(self.allocator, "%a{d}", .{pi});
            const conv = try self.convertIfaceValue(pat_ft.params[pi], con_ft.params[pi], incoming, iface_ty, vti, !to_iface);
            const orig_pt = if (to_iface) con_ft.params[pi] else iface_params[pi];
            const orig_lt = try self.llvmTypeAlloc(orig_pt);
            try call_buf.print(self.allocator, ", {s} {s}", .{ orig_lt, conv });
        }
        const orig_ret = if (to_iface) con_ft.ret else iface_ret;
        if (orig_ret == .void) {
            try self.emit("  call void %code({s})\n", .{call_buf.items});
            if (dst_ret == .void) {
                try self.emit("  ret void\n", .{});
            } else {
                try self.emit("  unreachable\n", .{});
            }
        } else {
            const orig_lt = try self.llvmTypeAlloc(orig_ret);
            try self.emit("  %origres = call {s} %code({s})\n", .{ orig_lt, call_buf.items });
            const out = try self.convertIfaceValue(pat_ft.ret, con_ft.ret, "%origres", iface_ty, vti, to_iface);
            if (dst_ret == .void) {
                try self.emit("  ret void\n", .{});
            } else {
                try self.emit("  ret {s} {s}\n", .{ dst_ret_lt, out });
            }
        }
        const body_bytes = try self.allocator.dupe(u8, self.body.items);
        self.body = saved_body;

        var header: std.ArrayList(u8) = .empty;
        try header.print(self.allocator, "define internal {s} @{s}(ptr %env", .{ dst_ret_lt, tramp_name });
        for (dst_params, 0..) |pt, pi| {
            const plt = try self.llvmTypeAlloc(pt);
            try header.print(self.allocator, ", {s} %a{d}", .{ plt, pi });
        }
        try header.appendSlice(self.allocator, ") {\nentry:\n");
        try self.funcs.appendSlice(self.allocator, header.items);
        try self.funcs.appendSlice(self.allocator, body_bytes);
        try self.funcs.appendSlice(self.allocator, "}\n\n");
        return tramp_name;
    }

    fn convertIfaceValue(self: *Gen, pattern: Type, concrete: Type, src: []const u8, iface_ty: Type, vti: usize, to_iface: bool) anyerror![]const u8 {
        if (!hasSelfPattern(pattern)) return src;
        const iface = iface_ty.interface_t;
        const iface_lt = try self.llvmTypeAlloc(iface_ty);
        switch (pattern) {
            .self_t => {
                const clt = try self.llvmTypeAlloc(concrete);
                if (to_iface) {
                    const szp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr null, i32 1\n", .{ szp, clt });
                    const sz = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ sz, szp });
                    const mem = try self.newTemp();
                    try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ mem, sz });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ clt, src, mem });
                    const t0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n", .{ t0, iface_lt, mem });
                    const t1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, ptr @klang_vtable_{s}_{d}, 1\n", .{ t1, iface_lt, t0, iface.name, vti });
                    return t1;
                }
                const data = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, iface_lt, src });
                const res = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ res, clt, data });
                return res;
            },
            .pointer => |p| {
                if (p.elem.* == .self_t) {
                    if (to_iface) {
                        const cell = try self.newTemp();
                        try self.emit("  {s} = call ptr @malloc(i64 16)\n", .{cell});
                        const t0 = try self.newTemp();
                        try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n", .{ t0, iface_lt, src });
                        const t1 = try self.newTemp();
                        try self.emit("  {s} = insertvalue {s} {s}, ptr @klang_vtable_{s}_{d}, 1\n", .{ t1, iface_lt, t0, iface.name, vti });
                        try self.emit("  store {s} {s}, ptr {s}\n", .{ iface_lt, t1, cell });
                        return cell;
                    }
                    const iv = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ iv, iface_lt, src });
                    const data = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, iface_lt, iv });
                    return data;
                }
                const iface_ptr = try sema.replaceSelfType(self.allocator, pattern, iface_ty);
                const con_elem = if (concrete == .pointer) concrete.pointer.elem.* else concrete;
                const iface_elem = iface_ptr.pointer.elem.*;
                const src_elem_ty = if (to_iface) con_elem else iface_elem;
                const dst_elem_ty = if (to_iface) iface_elem else con_elem;
                const src_elem_lt = try self.llvmTypeAlloc(src_elem_ty);
                const dst_elem_lt = try self.llvmTypeAlloc(dst_elem_ty);
                const loaded = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ loaded, src_elem_lt, src });
                const conv = try self.convertIfaceValue(p.elem.*, con_elem, loaded, iface_ty, vti, to_iface);
                const cell = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 16)\n", .{cell});
                try self.emit("  store {s} {s}, ptr {s}\n", .{ dst_elem_lt, conv, cell });
                return cell;
            },
            .optional_t => |o| {
                if (concrete != .optional_t) return src;
                const iface_opt = try sema.replaceSelfType(self.allocator, pattern, iface_ty);
                const con_payload = concrete.optional_t.payload.*;
                const iface_payload = iface_opt.optional_t.payload.*;
                const src_ty = if (to_iface) concrete else iface_opt;
                const dst_ty = if (to_iface) iface_opt else concrete;
                const src_lt = try self.llvmTypeAlloc(src_ty);
                const dst_lt = try self.llvmTypeAlloc(dst_ty);
                const src_payload_ty = if (to_iface) con_payload else iface_payload;
                const dst_payload_ty = if (to_iface) iface_payload else con_payload;
                _ = src_payload_ty;
                const dst_payload_lt = try self.payloadType(dst_payload_ty);
                const out = try self.newTemp();
                try self.emit("  {s} = alloca {s}\n  store {s} zeroinitializer, ptr {s}\n", .{ out, dst_lt, dst_lt, out });
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, src_lt, src });
                const active = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n", .{ active, tag });
                const active_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ active, active_l, done_l });
                self.startBlock(active_l);
                const payload = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ payload, src_lt, src });
                const conv = try self.convertIfaceValue(o.payload.*, con_payload, payload, iface_ty, vti, to_iface);
                const d0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ d0, dst_lt });
                const d1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ d1, dst_lt, d0, dst_payload_lt, conv });
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ dst_lt, d1, out, done_l });
                self.startBlock(done_l);
                const res = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ res, dst_lt, out });
                return res;
            },
            .result_t => |r| {
                if (concrete != .result_t) return src;
                const iface_res = try sema.replaceSelfType(self.allocator, pattern, iface_ty);
                const con_ok = concrete.result_t.ok.*;
                const con_err = concrete.result_t.err.*;
                const iface_ok = iface_res.result_t.ok.*;
                const iface_err = iface_res.result_t.err.*;
                const src_ty = if (to_iface) concrete else iface_res;
                const dst_ty = if (to_iface) iface_res else concrete;
                const src_lt = try self.llvmTypeAlloc(src_ty);
                const dst_lt = try self.llvmTypeAlloc(dst_ty);
                const dst_ok_lt = try self.payloadType(if (to_iface) iface_ok else con_ok);
                const dst_err_lt = try self.payloadType(if (to_iface) iface_err else con_err);
                const out = try self.newTemp();
                try self.emit("  {s} = alloca {s}\n  store {s} zeroinitializer, ptr {s}\n", .{ out, dst_lt, dst_lt, out });
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, src_lt, src });
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_l = try self.newLabel();
                const err_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_l, err_l });
                self.startBlock(ok_l);
                const okv = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ okv, src_lt, src });
                const conv_ok = try self.convertIfaceValue(r.ok.*, con_ok, okv, iface_ty, vti, to_iface);
                const ok0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ ok0, dst_lt });
                const ok1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ ok1, dst_lt, ok0, dst_ok_lt, conv_ok });
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ dst_lt, ok1, out, done_l });
                self.startBlock(err_l);
                const errv = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ errv, src_lt, src });
                const conv_err = try self.convertIfaceValue(r.err.*, con_err, errv, iface_ty, vti, to_iface);
                const e0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, dst_lt });
                const e1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 2\n", .{ e1, dst_lt, e0, dst_err_lt, conv_err });
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ dst_lt, e1, out, done_l });
                self.startBlock(done_l);
                const res = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ res, dst_lt, out });
                return res;
            },
            .slice => |s| {
                if (concrete != .slice and concrete != .str) return src;
                const iface_slice = try sema.replaceSelfType(self.allocator, pattern, iface_ty);
                const con_elem: Type = if (concrete == .slice) concrete.slice.elem.* else Type{ .int = .{ .signed = false, .bits = 8 } };
                const iface_elem = iface_slice.slice.elem.*;
                const src_elem_ty = if (to_iface) con_elem else iface_elem;
                const dst_elem_ty = if (to_iface) iface_elem else con_elem;
                const src_elem_lt = try self.llvmTypeAlloc(src_elem_ty);
                const dst_elem_lt = try self.llvmTypeAlloc(dst_elem_ty);
                const src_ty = if (to_iface) concrete else iface_slice;
                const dst_ty = if (to_iface) iface_slice else concrete;
                const src_lt = try self.llvmTypeAlloc(src_ty);
                const dst_lt = try self.llvmTypeAlloc(dst_ty);
                const srcptr = try self.newTemp();
                const len = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ srcptr, src_lt, src, len, src_lt, src });
                const szp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ szp, dst_elem_lt, len });
                const sz = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ sz, szp });
                const dstptr = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ dstptr, sz });
                const idxp = try self.newTemp();
                try self.emit("  {s} = alloca i64\n  store i64 0, ptr {s}\n", .{ idxp, idxp });
                const loop_l = try self.newLabel();
                const body_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{loop_l});
                self.startBlock(loop_l);
                const idx = try self.newTemp();
                const cond = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n  {s} = icmp slt i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ idx, idxp, cond, idx, len, cond, body_l, done_l });
                self.startBlock(body_l);
                const se_p = try self.newTemp();
                const se_v = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  {s} = load {s}, ptr {s}\n", .{ se_p, src_elem_lt, srcptr, idx, se_v, src_elem_lt, se_p });
                const conv = try self.convertIfaceValue(s.elem.*, con_elem, se_v, iface_ty, vti, to_iface);
                const de_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  store {s} {s}, ptr {s}\n", .{ de_p, dst_elem_lt, dstptr, idx, dst_elem_lt, conv, de_p });
                const next = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ next, idx, next, idxp, loop_l });
                self.startBlock(done_l);
                const r0 = try self.newTemp();
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n  {s} = insertvalue {s} {s}, i64 {s}, 1\n", .{ r0, dst_lt, dstptr, r1, dst_lt, r0, len });
                return r1;
            },
            .array => |a| {
                if (concrete != .array) return src;
                const iface_arr = try sema.replaceSelfType(self.allocator, pattern, iface_ty);
                const con_elem = concrete.array.elem.*;
                const iface_elem = iface_arr.array.elem.*;
                const src_elem_ty = if (to_iface) con_elem else iface_elem;
                const dst_elem_ty = if (to_iface) iface_elem else con_elem;
                const src_elem_lt = try self.llvmTypeAlloc(src_elem_ty);
                const dst_elem_lt = try self.llvmTypeAlloc(dst_elem_ty);
                const src_ty = if (to_iface) concrete else iface_arr;
                const dst_ty = if (to_iface) iface_arr else concrete;
                const src_lt = try self.llvmTypeAlloc(src_ty);
                const dst_lt = try self.llvmTypeAlloc(dst_ty);
                const srcp = try self.newTemp();
                const dstp = try self.newTemp();
                try self.emit("  {s} = alloca {s}\n  store {s} {s}, ptr {s}\n  {s} = alloca {s}\n", .{ srcp, src_lt, src_lt, src, srcp, dstp, dst_lt });
                const idxp = try self.newTemp();
                try self.emit("  {s} = alloca i64\n  store i64 0, ptr {s}\n", .{ idxp, idxp });
                const loop_l = try self.newLabel();
                const body_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{loop_l});
                self.startBlock(loop_l);
                const idx = try self.newTemp();
                const cond = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n  {s} = icmp slt i64 {s}, {d}\n  br i1 {s}, label %{s}, label %{s}\n", .{ idx, idxp, cond, idx, a.len, cond, body_l, done_l });
                self.startBlock(body_l);
                const se_p = try self.newTemp();
                const se_v = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  {s} = load {s}, ptr {s}\n", .{ se_p, src_elem_lt, srcp, idx, se_v, src_elem_lt, se_p });
                const conv = try self.convertIfaceValue(a.elem.*, con_elem, se_v, iface_ty, vti, to_iface);
                const de_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  store {s} {s}, ptr {s}\n", .{ de_p, dst_elem_lt, dstp, idx, dst_elem_lt, conv, de_p });
                const next = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ next, idx, next, idxp, loop_l });
                self.startBlock(done_l);
                const res = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ res, dst_lt, dstp });
                return res;
            },
            .func_t => |ft| {
                if (concrete != .func_t) return src;
                const tramp = try self.genFuncTrampoline(pattern, concrete, iface_ty, vti, to_iface);
                const cell = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 16)\n  store %klang.fn {s}, ptr {s}\n", .{ cell, src, cell });
                const f0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.fn zeroinitializer, ptr @{s}, 0\n", .{ f0, tramp });
                const f1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.fn {s}, ptr {s}, 1\n", .{ f1, f0, cell });
                _ = ft;
                return f1;
            },
            else => return src,
        }
    }

    fn pushScope(self: *Gen) !void {
        try self.scopes.append(self.allocator, .{});
    }

    fn popScope(self: *Gen) void {
        var scope = self.scopes.pop().?;
        scope.vars.deinit(self.allocator);
        scope.defers.deinit(self.allocator);
    }

    fn bindVar(self: *Gen, name: []const u8, slot: VarSlot) !void {
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        try scope.vars.put(self.allocator, name, slot);
    }

    fn lookupVar(self: *Gen, name: []const u8) ?VarSlot {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].vars.get(name)) |slot| return slot;
        }
        return self.tls_slots.get(name);
    }

    fn emitThreadLocals(self: *Gen) !void {
        for (self.checked.thread_locals) |tl| {
            const sym = try std.fmt.allocPrint(self.allocator, "__klang.tls.{s}", .{tl.name});
            const data_ptr = try std.fmt.allocPrint(self.allocator, "@{s}", .{sym});
            const ready_ptr = try std.fmt.allocPrint(self.allocator, "@{s}.ready", .{sym});
            const init_fn = try std.fmt.allocPrint(self.allocator, "@{s}.init", .{sym});
            const lt = try self.llvmTypeAlloc(tl.ty);
            try self.emitGlobal("{s} = thread_local global {s} zeroinitializer\n", .{ data_ptr, lt });
            try self.emitGlobal("{s} = thread_local global i8 0\n", .{ready_ptr});
            try self.tls_slots.put(self.allocator, tl.name, .{ .alloca = data_ptr, .ty = tl.ty, .init_fn = init_fn });
        }
    }

    fn genThreadLocalInits(self: *Gen) !void {
        for (self.checked.thread_locals) |tl| {
            const sym = try std.fmt.allocPrint(self.allocator, "__klang.tls.{s}", .{tl.name});
            const data_ptr = try std.fmt.allocPrint(self.allocator, "@{s}", .{sym});
            const ready_ptr = try std.fmt.allocPrint(self.allocator, "@{s}.ready", .{sym});
            self.body = .empty;
            self.allocas = .empty;
            self.scopes.clearRetainingCapacity();
            self.loops.clearRetainingCapacity();
            self.val_counter = 0;
            self.label_counter = 0;
            self.current_label = "entry";
            self.dbg_id = 0;
            self.is_main = false;
            self.current_ret = .void;
            self.last_switch_diverged = false;
            self.cur_file_id = tl.file_id;
            self.dbg_declares.clearRetainingCapacity();
            try self.pushScope();
            const ready = try self.newTemp();
            try self.emit("  {s} = load i8, ptr {s}\n", .{ ready, ready_ptr });
            const cond = try self.newTemp();
            try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ cond, ready });
            const init_l = try self.newLabel();
            const done_l = try self.newLabel();
            try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, done_l, init_l });
            self.startBlock(init_l);
            if (tl.init.kind == .composite and !(tl.ty == .slice or tl.ty == .str)) {
                try self.genCompositeInto(tl.init, data_ptr);
            } else {
                const val = try self.genArgVal(tl.init, tl.ty);
                const lt = try self.llvmTypeAlloc(tl.ty);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, data_ptr });
            }
            try self.emit("  store i8 1, ptr {s}\n  br label %{s}\n", .{ ready_ptr, done_l });
            self.startBlock(done_l);
            try self.emit("  ret void\n", .{});
            self.popScope();
            try self.funcs.print(self.allocator, "define internal void @{s}.init() {{\nentry:\n", .{sym});
            try self.funcs.appendSlice(self.allocator, self.allocas.items);
            try self.funcs.appendSlice(self.allocator, self.body.items);
            try self.funcs.appendSlice(self.allocator, "}\n\n");
        }
    }

    fn emitDefersFrom(self: *Gen, depth: usize) anyerror!void {
        var s = self.scopes.items.len;
        while (s > depth) {
            s -= 1;
            const scope = &self.scopes.items[s];
            var i = scope.defers.items.len;
            while (i > 0) {
                i -= 1;
                _ = try self.genExpr(scope.defers.items[i]);
            }
        }
    }

    fn emitScopeDefers(self: *Gen) anyerror!void {
        try self.emitDefersFrom(self.scopes.items.len - 1);
    }

    fn emitAllDefers(self: *Gen) anyerror!void {
        try self.emitDefersFrom(0);
    }

    fn newAlloca(self: *Gen, lt: []const u8) ![]const u8 {
        const id = self.var_counter;
        self.var_counter += 1;
        const name = try std.fmt.allocPrint(self.allocator, "%var.{d}", .{id});
        try self.allocas.print(self.allocator, "  {s} = alloca {s}\n", .{ name, lt });
        return name;
    }

    fn isCapturedName(self: *Gen, name: []const u8) bool {
        var it = self.checked.func_captures.valueIterator();
        while (it.next()) |caps| {
            for (caps.*) |cap| {
                if (std.mem.eql(u8, cap.name, name)) return true;
            }
        }
        return false;
    }

    fn allocHeapCell(self: *Gen, lt: []const u8) ![]const u8 {
        const size_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i32 1\n", .{ size_ptr, lt });
        const bytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
        const mem = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ mem, bytes });
        return mem;
    }

    fn loadVal(self: *Gen, lv: LVal) !Val {
        const lt = try self.llvmTypeAlloc(lv.ty);
        const t = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, lt, lv.ptr });
        return .{ .repr = t, .ty = lv.ty };
    }

    fn materialize(self: *Gen, val: Val) ![]const u8 {
        const lt = try self.llvmTypeAlloc(val.ty);
        const ptr = try self.newAlloca(lt);
        try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, ptr });
        return ptr;
    }

    fn toI64(self: *Gen, val: Val) ![]const u8 {
        if (val.ty != .int) unreachable;
        const it = val.ty.int;
        if (it.bits == 64) return val.repr;
        const t = try self.newTemp();
        if (it.bits < 64) {
            try self.emit("  {s} = {s} i{d} {s} to i64\n", .{ t, if (it.signed) "sext" else "zext", it.bits, val.repr });
        } else {
            try self.emit("  {s} = trunc i{d} {s} to i64\n", .{ t, it.bits, val.repr });
        }
        return t;
    }

    const SizeAlign = struct { size: u64, alignment: u64 };
    const UnionLayout = struct {
        size: u64,
        alignment: u64,
        payload_offset: u64,
        payload_size: u64,
        payload_align: u64,
        has_payload: bool,
    };

    fn roundUpTo(v: u64, a: u64) u64 {
        if (a <= 1) return v;
        return (v + a - 1) / a * a;
    }

    fn intSizeAlign(it: sema.IntType) SizeAlign {
        const bytes: u64 = (@as(u64, it.bits) + 7) / 8;
        const al: u64 = if (bytes <= 1) 1 else if (bytes <= 2) 2 else if (bytes <= 4) 4 else if (bytes <= 8) 8 else 16;
        return .{ .size = bytes, .alignment = al };
    }

    fn typeSizeAlign(self: *Gen, t: Type) anyerror!SizeAlign {
        switch (t) {
            .void => return .{ .size = 0, .alignment = 1 },
            .bool_t => return .{ .size = 1, .alignment = 1 },
            .int => |it| return intSizeAlign(it),
            .float => |ft| return .{ .size = ft.bits / 8, .alignment = ft.bits / 8 },
            .str, .slice => {
                const p: u64 = self.ptr_bits / 8;
                return .{ .size = p + 8, .alignment = p };
            },
            .pointer, .func_t, .interface_t => {
                const p: u64 = self.ptr_bits / 8;
                return .{ .size = p, .alignment = p };
            },
            .allocator => {
                const p: u64 = self.ptr_bits / 8;
                return .{ .size = p * 4, .alignment = p };
            },
            .error_set => return .{ .size = 4, .alignment = 4 },
            .array => |a| {
                const el = try self.typeSizeAlign(a.elem.*);
                return .{ .size = el.size * a.len, .alignment = el.alignment };
            },
            .struct_t => |si| {
                var off: u64 = 0;
                var ma: u64 = 1;
                for (si.fields) |f| {
                    const fl = try self.typeSizeAlign(f.ty.*);
                    off = roundUpTo(off, fl.alignment) + fl.size;
                    if (fl.alignment > ma) ma = fl.alignment;
                }
                return .{ .size = roundUpTo(off, ma), .alignment = ma };
            },
            .enum_t => |e| return intSizeAlign(e.backing),
            .union_t => |ui| {
                const lay = try self.unionLayout(ui);
                return .{ .size = lay.size, .alignment = lay.alignment };
            },
            .result_t => |r| {
                var off: u64 = 0;
                var ma: u64 = 1;
                off = roundUpTo(off, 1) + 1;
                const ok_sa = if (r.ok.* == .void) SizeAlign{ .size = 1, .alignment = 1 } else try self.typeSizeAlign(r.ok.*);
                off = roundUpTo(off, ok_sa.alignment) + ok_sa.size;
                if (ok_sa.alignment > ma) ma = ok_sa.alignment;
                const err_sa = try self.typeSizeAlign(r.err.*);
                off = roundUpTo(off, err_sa.alignment) + err_sa.size;
                if (err_sa.alignment > ma) ma = err_sa.alignment;
                return .{ .size = roundUpTo(off, ma), .alignment = ma };
            },
            .optional_t => |o| {
                var off: u64 = 1;
                var ma: u64 = 1;
                const pay_sa = if (o.payload.* == .void) SizeAlign{ .size = 1, .alignment = 1 } else try self.typeSizeAlign(o.payload.*);
                off = roundUpTo(off, pay_sa.alignment) + pay_sa.size;
                if (pay_sa.alignment > ma) ma = pay_sa.alignment;
                return .{ .size = roundUpTo(off, ma), .alignment = ma };
            },
            .self_t, .assoc_t => unreachable,
        }
    }

    fn unionLayout(self: *Gen, ui: *const sema.UnionInfo) anyerror!UnionLayout {
        if (!ui.is_tagged) {
            var max_size: u64 = 0;
            var max_align: u64 = 1;
            for (ui.fields) |f| {
                if (f.ty) |ft| {
                    const sa = try self.typeSizeAlign(ft.*);
                    if (sa.size > max_size) max_size = sa.size;
                    if (sa.alignment > max_align) max_align = sa.alignment;
                }
            }
            return .{
                .size = roundUpTo(max_size, max_align),
                .alignment = max_align,
                .payload_offset = 0,
                .payload_size = max_size,
                .payload_align = max_align,
                .has_payload = true,
            };
        }
        const tag = intSizeAlign(ui.backing);
        var max_size: u64 = 0;
        var max_align: u64 = 1;
        var has_payload = false;
        for (ui.fields) |f| {
            if (f.ty) |ft| {
                has_payload = true;
                const sa = try self.typeSizeAlign(ft.*);
                if (sa.size > max_size) max_size = sa.size;
                if (sa.alignment > max_align) max_align = sa.alignment;
            }
        }
        if (!has_payload) {
            return .{
                .size = tag.size,
                .alignment = tag.alignment,
                .payload_offset = 0,
                .payload_size = 0,
                .payload_align = 1,
                .has_payload = false,
            };
        }
        const poff = roundUpTo(tag.size, max_align);
        const psize = roundUpTo(max_size, max_align);
        const oalign = @max(tag.alignment, max_align);
        return .{
            .size = roundUpTo(poff + psize, oalign),
            .alignment = oalign,
            .payload_offset = poff,
            .payload_size = psize,
            .payload_align = max_align,
            .has_payload = true,
        };
    }

    fn unionStorageType(self: *Gen, al: u64, size: u64) ![]const u8 {
        // stored as an LLVM struct with explicit alignment carrier and byte padding
        const carrier: []const u8 = switch (al) {
            1 => "i8",
            2 => "i16",
            4 => "i32",
            8 => "i64",
            16 => "<2 x i64>",
            else => "i8",
        };
        const carrier_size: u64 = if (al <= 16) al else 1;
        if (size <= carrier_size) return carrier;
        return std.fmt.allocPrint(self.allocator, "{{ {s}, [{d} x i8] }}", .{ carrier, size - carrier_size });
    }

    fn enumDisplayName(e: *const sema.EnumInfo) []const u8 {
        if (e.display_name) |d| return d;
        if (std.mem.lastIndexOfScalar(u8, e.name, '$')) |i| return e.name[i + 1 ..];
        return e.name;
    }

    fn emitUnionTagCheck(self: *Gen, ui: *const sema.UnionInfo, base_ptr: []const u8, field_name: []const u8) !void {
        self.uses_union_check = true;
        const union_lt = try self.llvmTypeAlloc(.{ .union_t = ui });
        const tag_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, union_lt, base_ptr });
        const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
        const tag = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ tag, tag_lt, tag_ptr });
        const idx = sema.unionFieldPos(ui, field_name).?;
        const ok = try self.newTemp();
        try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ ok, tag_lt, tag, idx });
        const ok_lbl = try self.newLabel();
        const fail_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ok, ok_lbl, fail_lbl });
        self.startBlock(fail_lbl);
        try self.emit("  call void @klang.union_fail()\n  unreachable\n", .{});
        self.startBlock(ok_lbl);
    }

    fn emitBoundsFailIf(self: *Gen, cond: []const u8) !void {
        self.uses_bounds_check = true;
        const fail_lbl = try self.newLabel();
        const ok_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, fail_lbl, ok_lbl });
        self.startBlock(fail_lbl);
        try self.emit("  call void @klang.bounds_fail()\n  unreachable\n", .{});
        self.startBlock(ok_lbl);
    }

    fn emitBranchToFail(self: *Gen, cond: []const u8, fail_fn: []const u8) !void {
        const fail_lbl = try self.newLabel();
        const ok_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, fail_lbl, ok_lbl });
        self.startBlock(fail_lbl);
        try self.emit("  call void {s}()\n  unreachable\n", .{fail_fn});
        self.startBlock(ok_lbl);
    }

    fn ensureOverflowIntrinsic(self: *Gen, kind: []const u8, bits: u16) ![]const u8 {
        const name = try std.fmt.allocPrint(self.allocator, "@llvm.{s}.with.overflow.i{d}", .{ kind, bits });
        if (!self.declared_intrinsics.contains(name)) {
            try self.declared_intrinsics.put(self.allocator, name, {});
            try self.extra_decls.print(self.allocator, "declare {{ i{d}, i1 }} {s}(i{d}, i{d})\n", .{ bits, name, bits, bits });
        }
        return name;
    }

    fn emitIntArithmetic(self: *Gen, op: ast.BinaryOp, ty: Type, lhs: []const u8, rhs: []const u8) ![]const u8 {
        const lt = try self.llvmTypeAlloc(ty);
        const it = ty.int;
        const bits = it.bits;
        const signed = it.signed;
        switch (op) {
            .add, .sub, .mul => {
                const kind: []const u8 = if (op == .add)
                    (if (signed) "sadd" else "uadd")
                else if (op == .sub)
                    (if (signed) "ssub" else "usub")
                else
                    (if (signed) "smul" else "umul");
                const intr = try self.ensureOverflowIntrinsic(kind, bits);
                self.uses_overflow_check = true;
                const pair_ty = try std.fmt.allocPrint(self.allocator, "{{ {s}, i1 }}", .{lt});
                const pair = try self.newTemp();
                const res = try self.newTemp();
                const ov = try self.newTemp();
                try self.emit("  {s} = call {s} {s}({s} {s}, {s} {s})\n", .{ pair, pair_ty, intr, lt, lhs, lt, rhs });
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ res, pair_ty, pair });
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ov, pair_ty, pair });
                try self.emitBranchToFail(ov, "@klang.overflow_fail");
                return res;
            },
            .div, .mod => {
                self.uses_div_zero_check = true;
                const zero_cmp = try self.newTemp();
                try self.emit("  {s} = icmp eq {s} {s}, 0\n", .{ zero_cmp, lt, rhs });
                try self.emitBranchToFail(zero_cmp, "@klang.div_zero_fail");
                if (signed) {
                    self.uses_overflow_check = true;
                    const min_val: i128 = if (bits == 128) std.math.minInt(i128) else -(@as(i128, 1) << @intCast(bits - 1));
                    const min_cmp = try self.newTemp();
                    try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ min_cmp, lt, lhs, min_val });
                    const neg1_cmp = try self.newTemp();
                    try self.emit("  {s} = icmp eq {s} {s}, -1\n", .{ neg1_cmp, lt, rhs });
                    const both = try self.newTemp();
                    try self.emit("  {s} = and i1 {s}, {s}\n", .{ both, min_cmp, neg1_cmp });
                    try self.emitBranchToFail(both, "@klang.overflow_fail");
                }
                const opcode: []const u8 = if (op == .div)
                    (if (signed) "sdiv" else "udiv")
                else
                    (if (signed) "srem" else "urem");
                const res = try self.newTemp();
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ res, opcode, lt, lhs, rhs });
                return res;
            },
            else => unreachable,
        }
    }

    fn emitPanicValue(self: *Gen, val: Val, ty: Type) !void {
        self.uses_panic = true;
        const lt = if (ty == .str) "%klang.str" else "%klang.slice";
        const ptr_val = try self.newTemp();
        const len_val = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ptr_val, lt, val.repr });
        try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len_val, lt, val.repr });
        try self.emit("  call void @klang.panic(ptr {s}, i64 {s})\n", .{ ptr_val, len_val });
    }

    fn emitUnreachablePanic(self: *Gen) !void {
        self.uses_panic = true;
        try self.emit("  call void @klang.panic(ptr @.unreachable.msg, i64 19)\n  unreachable\n", .{});
    }

    fn emitStrEqual(self: *Gen, a: Val, ta: Type, b: Val, tb: Type) ![]const u8 {
        const lta = try self.llvmTypeAlloc(ta);
        const ltb = try self.llvmTypeAlloc(tb);
        const p0 = try self.newTemp();
        const l0 = try self.newTemp();
        const p1 = try self.newTemp();
        const l1 = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p0, lta, a.repr, l0, lta, a.repr });
        try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p1, ltb, b.repr, l1, ltb, b.repr });
        const res_ptr = try self.newAlloca("i1");
        try self.emit("  store i1 0, ptr {s}\n", .{res_ptr});
        const len_eq = try self.newTemp();
        try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ len_eq, l0, l1 });
        const check_l = try self.newLabel();
        const exit_l = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ len_eq, check_l, exit_l });
        self.startBlock(check_l);
        const is_empty = try self.newTemp();
        const true_l = try self.newLabel();
        const cmp_l = try self.newLabel();
        try self.emit("  {s} = icmp eq i64 {s}, 0\n  br i1 {s}, label %{s}, label %{s}\n", .{ is_empty, l0, is_empty, true_l, cmp_l });
        self.startBlock(cmp_l);
        const c = try self.newTemp();
        try self.emit("  {s} = call i32 @memcmp(ptr {s}, ptr {s}, i64 {s})\n", .{ c, p0, p1, l0 });
        const eq = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 0\n  br i1 {s}, label %{s}, label %{s}\n", .{ eq, c, eq, true_l, exit_l });
        self.startBlock(true_l);
        try self.emit("  store i1 1, ptr {s}\n  br label %{s}\n", .{ res_ptr, exit_l });
        self.startBlock(exit_l);
        const out = try self.newTemp();
        try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_ptr });
        return out;
    }

    fn emitCStrGlobal(self: *Gen, decoded: []const u8) ![]const u8 {
        const id = self.str_counter;
        self.str_counter += 1;
        const gname = try std.fmt.allocPrint(self.allocator, "@.str.{d}", .{id});
        try self.emitGlobal("{s} = private unnamed_addr constant [{d} x i8] c\"", .{ gname, decoded.len + 1 });
        try appendIrBytes(self.allocator, &self.globals, decoded);
        try self.globals.appendSlice(self.allocator, "\\00\", align 1\n");
        return gname;
    }

    fn emitStrVal(self: *Gen, decoded: []const u8) !Val {
        const gname = try self.emitCStrGlobal(decoded);
        const t1 = try self.newTemp();
        try self.emit("  {s} = insertvalue %klang.str {{ ptr null, i64 0 }}, ptr {s}, 0\n", .{ t1, gname });
        const t2 = try self.newTemp();
        try self.emit("  {s} = insertvalue %klang.str {s}, i64 {d}, 1\n", .{ t2, t1, decoded.len });
        return .{ .repr = t2, .ty = .str };
    }

    fn emitValEq(self: *Gen, a: Val, b: Val, ty: Type) anyerror![]const u8 {
        switch (ty) {
            .void => return "1",
            .bool_t => {
                const t = try self.newTemp();
                try self.emit("  {s} = icmp eq i1 {s}, {s}\n", .{ t, a.repr, b.repr });
                return t;
            },
            .int, .enum_t, .error_set => {
                const lt = try self.llvmTypeAlloc(ty);
                const t = try self.newTemp();
                try self.emit("  {s} = icmp eq {s} {s}, {s}\n", .{ t, lt, a.repr, b.repr });
                return t;
            },
            .float => {
                const lt = try self.llvmTypeAlloc(ty);
                const t = try self.newTemp();
                try self.emit("  {s} = fcmp oeq {s} {s}, {s}\n", .{ t, lt, a.repr, b.repr });
                return t;
            },
            .str => return try self.emitStrEqual(a, ty, b, ty),
            .slice => |sl| {
                if (isU8Type(sl.elem.*)) return try self.emitStrEqual(a, ty, b, ty);
                const lt = try self.llvmTypeAlloc(ty);
                const p0 = try self.newTemp();
                const l0 = try self.newTemp();
                const p1 = try self.newTemp();
                const l1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p0, lt, a.repr, l0, lt, a.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p1, lt, b.repr, l1, lt, b.repr });
                const res_slot = try self.newAlloca("i1");
                try self.emit("  store i1 0, ptr {s}\n", .{res_slot});
                const len_eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ len_eq, l0, l1 });
                const idx_slot = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{idx_slot});
                const cond_lbl = try self.newLabel();
                const body_lbl = try self.newLabel();
                const next_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                const exit_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ len_eq, cond_lbl, exit_lbl });
                self.startBlock(cond_lbl);
                const idx_v = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ idx_v, idx_slot });
                const more = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ more, idx_v, l0 });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_lbl, done_lbl });
                self.startBlock(body_lbl);
                const elem_lt = try self.llvmTypeAlloc(sl.elem.*);
                const pa = try self.newTemp();
                const pb = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ pa, elem_lt, p0, idx_v });
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ pb, elem_lt, p1, idx_v });
                const ea = try self.newTemp();
                const eb = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ ea, elem_lt, pa });
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ eb, elem_lt, pb });
                const peq = try self.emitValEq(.{ .repr = ea, .ty = sl.elem.* }, .{ .repr = eb, .ty = sl.elem.* }, sl.elem.*);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ peq, next_lbl, exit_lbl });
                self.startBlock(next_lbl);
                const idx_n = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ idx_n, idx_v });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ idx_n, idx_slot });
                try self.emit("  br label %{s}\n", .{cond_lbl});
                self.startBlock(done_lbl);
                try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                try self.emit("  br label %{s}\n", .{exit_lbl});
                self.startBlock(exit_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_slot });
                return out;
            },
            .array => |arr| {
                const lt = try self.llvmTypeAlloc(ty);
                var acc: []const u8 = "1";
                var i: u64 = 0;
                while (i < arr.len) : (i += 1) {
                    const ea = try self.newTemp();
                    const eb = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, {d}\n", .{ ea, lt, a.repr, i });
                    try self.emit("  {s} = extractvalue {s} {s}, {d}\n", .{ eb, lt, b.repr, i });
                    const e = try self.emitValEq(.{ .repr = ea, .ty = arr.elem.* }, .{ .repr = eb, .ty = arr.elem.* }, arr.elem.*);
                    const n = try self.newTemp();
                    try self.emit("  {s} = and i1 {s}, {s}\n", .{ n, acc, e });
                    acc = n;
                }
                return acc;
            },
            .struct_t => |si| {
                if (si.fields.len == 0) return "1";
                const lt = try self.llvmTypeAlloc(ty);
                var acc: []const u8 = "1";
                for (si.fields, 0..) |f, i| {
                    const ea = try self.newTemp();
                    const eb = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, {d}\n", .{ ea, lt, a.repr, i });
                    try self.emit("  {s} = extractvalue {s} {s}, {d}\n", .{ eb, lt, b.repr, i });
                    const e = try self.emitValEq(.{ .repr = ea, .ty = f.ty.* }, .{ .repr = eb, .ty = f.ty.* }, f.ty.*);
                    const n = try self.newTemp();
                    try self.emit("  {s} = and i1 {s}, {s}\n", .{ n, acc, e });
                    acc = n;
                }
                return acc;
            },
            .result_t => |ri| {
                const lt = try self.llvmTypeAlloc(ty);
                const t0 = try self.newTemp();
                const t1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ t0, lt, a.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ t1, lt, b.repr });
                const tag_eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, {s}\n", .{ tag_eq, t0, t1 });
                const res_slot = try self.newAlloca("i1");
                try self.emit("  store i1 0, ptr {s}\n", .{res_slot});
                const same_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ tag_eq, same_lbl, done_lbl });
                self.startBlock(same_lbl);
                const ok_ty = ri.ok.*;
                const err_ty = ri.err.*;
                const is_ok = try self.newTemp();
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, t0 });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                if (ok_ty == .void) {
                    try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                } else {
                    const p0 = try self.newTemp();
                    const p1 = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ p0, lt, a.repr });
                    try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ p1, lt, b.repr });
                    const pe = try self.emitValEq(.{ .repr = p0, .ty = ok_ty }, .{ .repr = p1, .ty = ok_ty }, ok_ty);
                    try self.emit("  store i1 {s}, ptr {s}\n", .{ pe, res_slot });
                }
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(err_lbl);
                if (err_ty == .void) {
                    try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                } else {
                    const e0 = try self.newTemp();
                    const e1 = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ e0, lt, a.repr });
                    try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ e1, lt, b.repr });
                    const ee = try self.emitValEq(.{ .repr = e0, .ty = err_ty }, .{ .repr = e1, .ty = err_ty }, err_ty);
                    try self.emit("  store i1 {s}, ptr {s}\n", .{ ee, res_slot });
                }
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_slot });
                return out;
            },
            .optional_t => |oi| {
                const lt = try self.llvmTypeAlloc(ty);
                const t0 = try self.newTemp();
                const t1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ t0, lt, a.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ t1, lt, b.repr });
                const tag_eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, {s}\n", .{ tag_eq, t0, t1 });
                const res_slot = try self.newAlloca("i1");
                try self.emit("  store i1 0, ptr {s}\n", .{res_slot});
                const same_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const true_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ tag_eq, same_lbl, done_lbl });
                self.startBlock(same_lbl);
                const is_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ is_some, t0 });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_some, some_lbl, true_lbl });
                self.startBlock(some_lbl);
                const pay_ty = oi.payload.*;
                const p0 = try self.newTemp();
                const p1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ p0, lt, a.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ p1, lt, b.repr });
                const pe = try self.emitValEq(.{ .repr = p0, .ty = pay_ty }, .{ .repr = p1, .ty = pay_ty }, pay_ty);
                try self.emit("  store i1 {s}, ptr {s}\n", .{ pe, res_slot });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(true_lbl);
                try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_slot });
                return out;
            },
            .union_t => |ui| {
                const lt = try self.llvmTypeAlloc(ty);
                const lay = try self.unionLayout(ui);
                const sa = try self.newAlloca(lt);
                const sb = try self.newAlloca(lt);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, a.repr, sa });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, b.repr, sb });
                const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                const tpa = try self.newTemp();
                const ta_v = try self.newTemp();
                const tpb = try self.newTemp();
                const tb_v = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tpa, lt, sa });
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ ta_v, tag_lt, tpa });
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tpb, lt, sb });
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ tb_v, tag_lt, tpb });
                const tag_eq = try self.newTemp();
                try self.emit("  {s} = icmp eq {s} {s}, {s}\n", .{ tag_eq, tag_lt, ta_v, tb_v });
                const res_slot = try self.newAlloca("i1");
                try self.emit("  store i1 0, ptr {s}\n", .{res_slot});
                const same_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ tag_eq, same_lbl, done_lbl });
                self.startBlock(same_lbl);
                if (!lay.has_payload) {
                    try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                    try self.emit("  br label %{s}\n", .{done_lbl});
                } else {
                    for (ui.fields, 0..) |f, idx| {
                        const fty_opt = f.ty;
                        if (fty_opt == null) continue;
                        const fty = fty_opt.?.*;
                        if (fty == .void) continue;
                        const hit_lbl = try self.newLabel();
                        const miss_lbl = try self.newLabel();
                        const cmp = try self.newTemp();
                        try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ cmp, tag_lt, ta_v, idx });
                        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, hit_lbl, miss_lbl });
                        self.startBlock(hit_lbl);
                        const f_lt = try self.llvmTypeAlloc(fty);
                        const pa = try self.newTemp();
                        const pb = try self.newTemp();
                        const va = try self.newTemp();
                        const vb = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pa, lt, sa });
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ va, f_lt, pa });
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pb, lt, sb });
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ vb, f_lt, pb });
                        const pe = try self.emitValEq(.{ .repr = va, .ty = fty }, .{ .repr = vb, .ty = fty }, fty);
                        try self.emit("  store i1 {s}, ptr {s}\n", .{ pe, res_slot });
                        try self.emit("  br label %{s}\n", .{done_lbl});
                        self.startBlock(miss_lbl);
                    }
                    try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                    try self.emit("  br label %{s}\n", .{done_lbl});
                }
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_slot });
                return out;
            },
            else => unreachable,
        }
    }

    fn emitTestingResult(self: *Gen, result_ty: Type, ok: []const u8, err_tag_name: []const u8) !Val {
        const rlt = try self.llvmTypeAlloc(result_ty);
        const err_id = self.checked.errorTagId(err_tag_name) orelse 0;
        const tag = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i8 0, i8 1\n", .{ tag, ok });
        const errv = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 0, i32 {d}\n", .{ errv, ok, err_id });
        const r0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ r0, rlt, tag });
        const r1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i8 0, 1\n", .{ r1, rlt, r0 });
        const r2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {s}, 2\n", .{ r2, rlt, r1, errv });
        return .{ .repr = r2, .ty = result_ty };
    }

    fn evalTestingArg(self: *Gen, arg: *const ast.Expr) !Val {
        const t = self.checked.exprType(arg);
        if (t == .array) {
            if (isU8Type(t.array.elem.*)) return try self.genArrayDecay(arg, .str);
            const sl = Type{ .slice = .{ .elem = t.array.elem, .is_const = true } };
            return try self.genArrayDecay(arg, sl);
        }
        return try self.genExpr(arg);
    }

    fn evalTestingPairEq(self: *Gen, args: []const *ast.Expr) ![]const u8 {
        const v0 = try self.evalTestingArg(args[0]);
        const v1 = try self.evalTestingArg(args[1]);
        if (isStrLikeType(v0.ty) and isStrLikeType(v1.ty)) {
            return try self.emitStrEqual(v0, v0.ty, v1, v1.ty);
        }
        return try self.emitValEq(v0, v1, v0.ty);
    }

    fn computeTestingOk(self: *Gen, kind: sema.TestingAssertKind, args: []const *ast.Expr) ![]const u8 {
        switch (kind) {
            .eq, .ne => {
                const eq = try self.evalTestingPairEq(args);
                if (kind == .ne) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = icmp eq i1 {s}, 0\n", .{ t, eq });
                    return t;
                }
                return eq;
            },
            .true_, .false_ => {
                const cv = try self.genExpr(args[0]);
                if (kind == .true_) return cv.repr;
                const t = try self.newTemp();
                try self.emit("  {s} = icmp eq i1 {s}, 0\n", .{ t, cv.repr });
                return t;
            },
            .ok, .err => {
                const v = try self.genExpr(args[0]);
                const at = self.checked.exprType(args[0]);
                const lt = try self.llvmTypeAlloc(at);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, lt, v.repr });
                const t = try self.newTemp();
                if (kind == .ok) {
                    try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ t, tag });
                } else {
                    try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ t, tag });
                }
                return t;
            },
            .some, .none => {
                const v = try self.genExpr(args[0]);
                const at = self.checked.exprType(args[0]);
                const lt = try self.llvmTypeAlloc(at);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, lt, v.repr });
                const t = try self.newTemp();
                if (kind == .some) {
                    try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ t, tag });
                } else {
                    try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ t, tag });
                }
                return t;
            },
        }
    }

    fn emitTestingAssert(self: *Gen, expr: *const ast.Expr, kind: sema.TestingAssertKind, args: []const *ast.Expr) !Val {
        const result_ty = self.checked.exprType(expr);
        const ok = try self.computeTestingOk(kind, args);
        return try self.emitTestingResult(result_ty, ok, "ExpectFailed");
    }

    fn testingFailureMessage(kind: sema.TestingAssertKind) []const u8 {
        return switch (kind) {
            .eq => "values are not equal",
            .ne => "values are equal",
            .true_ => "expected true, found false",
            .false_ => "expected false, found true",
            .ok => "expected ok, found err",
            .err => "expected err, found ok",
            .some => "expected some, found none",
            .none => "expected none, found some",
        };
    }

    fn lookupStructInfo(self: *Gen, name: []const u8) ?*const sema.StructInfo {
        for (self.checked.structs) |si| {
            if (std.mem.eql(u8, si.name, name)) return si;
        }
        return null;
    }

    fn emitTestingTRecord(self: *Gen, t_ptr: []const u8, msg_text: []const u8, file_text: []const u8, line: u32, col: u32) !void {
        const t_ty: Type = .{ .struct_t = self.lookupStructInfo("std.testing.T").? };
        const t_lt = try self.llvmTypeAlloc(t_ty);
        const fail_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fail_ptr, t_lt, t_ptr });
        try self.emit("  store i1 1, ptr {s}\n", .{fail_ptr});
        const list_ty = t_ty.struct_t.fields[1].ty.*;
        const list_lt = try self.llvmTypeAlloc(list_ty);
        const list_base = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ list_base, t_lt, t_ptr });
        const fail_ty: Type = .{ .struct_t = self.lookupStructInfo("std.testing.TestFailure").? };
        const fail_lt = try self.llvmTypeAlloc(fail_ty);
        const msg = try self.emitStrVal(msg_text);
        const file = try self.emitStrVal(file_text);
        const f0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, %klang.str {s}, 0\n", .{ f0, fail_lt, msg.repr });
        const f1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, %klang.str {s}, 1\n", .{ f1, fail_lt, f0, file.repr });
        const f2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ f2, fail_lt, f1, line });
        const f3 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 3\n", .{ f3, fail_lt, f2, col });
        const ptr_field = try self.listFieldPtr(list_lt, list_base, 0);
        const len_field = try self.listFieldPtr(list_lt, list_base, 1);
        const cap_field = try self.listFieldPtr(list_lt, list_base, 2);
        const old_ptr = try self.newTemp();
        const old_len = try self.newTemp();
        const old_cap = try self.newTemp();
        try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
        try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
        try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
        const new_len = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ new_len, old_len });
        const need_grow = try self.newTemp();
        try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ need_grow, old_cap, new_len });
        const grow_lbl = try self.newLabel();
        const nogrow_lbl = try self.newLabel();
        const merge_lbl = try self.newLabel();
        const slot_ptr = try self.newAlloca("ptr");
        try self.emit("  store ptr {s}, ptr {s}\n", .{ old_ptr, slot_ptr });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ need_grow, grow_lbl, nogrow_lbl });
        self.startBlock(grow_lbl);
        const doubled = try self.newTemp();
        try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
        const gt4 = try self.icmpGtI64(doubled, "4");
        const final_cap = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ final_cap, gt4, doubled });
        const allocator = try self.loadListAllocator(list_lt, list_base);
        const size_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, fail_lt, final_cap });
        const bytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
        const new_ptr = try self.emitReallocBytes(allocator, old_ptr, bytes);
        try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, slot_ptr });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ final_cap, cap_field });
        try self.emit("  br label %{s}\n", .{merge_lbl});
        self.startBlock(nogrow_lbl);
        try self.emit("  br label %{s}\n", .{merge_lbl});
        self.startBlock(merge_lbl);
        const final_ptr = try self.newTemp();
        try self.emit("  {s} = load ptr, ptr {s}\n", .{ final_ptr, slot_ptr });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ final_ptr, ptr_field });
        const elem_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ elem_ptr, fail_lt, final_ptr, old_len });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ fail_lt, f3, elem_ptr });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ new_len, len_field });
    }

    fn emitTestingTAssert(self: *Gen, expr: *const ast.Expr, target: anytype, receiver: *const ast.Expr, args: []const *ast.Expr) !Val {
        _ = expr;
        const tv = try self.genExpr(receiver);
        const ok = try self.computeTestingOk(target.kind, args);
        const pass_lbl = try self.newLabel();
        const fail_lbl = try self.newLabel();
        const done_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ok, pass_lbl, fail_lbl });
        self.startBlock(pass_lbl);
        try self.emit("  br label %{s}\n", .{done_lbl});
        self.startBlock(fail_lbl);
        const fname: []const u8 = if (target.file_id < self.file_names.len) self.file_names[target.file_id] else "module";
        try self.emitTestingTRecord(tv.repr, testingFailureMessage(target.kind), fname, target.loc.line, target.loc.col);
        try self.emit("  br label %{s}\n", .{done_lbl});
        self.startBlock(done_lbl);
        return .{ .repr = "", .ty = .void };
    }

    fn genTestingUnwrapOk(self: *Gen, expr: *const ast.Expr, args: []const *ast.Expr) !Val {
        const arg = args[0];
        const arg_ty = self.checked.exprType(arg);
        const av = try self.genExpr(arg);
        const arg_lt = try self.llvmTypeAlloc(arg_ty);
        const result_ty = self.checked.exprType(expr);
        const rlt = try self.llvmTypeAlloc(result_ty);
        const ok_ty = arg_ty.result_t.ok.*;
        const tag = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, arg_lt, av.repr });
        const is_ok = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
        const slot = try self.newAlloca(rlt);
        const ok_lbl = try self.newLabel();
        const err_lbl = try self.newLabel();
        const merge_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
        self.startBlock(ok_lbl);
        const o0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, rlt });
        var oval = o0;
        if (ok_ty != .void) {
            const pay = try self.newTemp();
            try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ pay, arg_lt, av.repr });
            const o1 = try self.newTemp();
            try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o1, rlt, oval, try self.payloadType(ok_ty), pay });
            oval = o1;
        }
        try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, oval, slot });
        try self.emit("  br label %{s}\n", .{merge_lbl});
        self.startBlock(err_lbl);
        const err_id = self.checked.errorTagId("UnexpectedError") orelse 0;
        const e0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
        const e1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, {s} zeroinitializer, 1\n", .{ e1, rlt, e0, try self.payloadType(ok_ty) });
        const e2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ e2, rlt, e1, err_id });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, e2, slot });
        try self.emit("  br label %{s}\n", .{merge_lbl});
        self.startBlock(merge_lbl);
        const out = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, slot });
        return .{ .repr = out, .ty = result_ty };
    }

    fn genTestingAll(self: *Gen, expr: *const ast.Expr, args: []const *ast.Expr) !Val {
        const result_ty = self.checked.exprType(expr);
        const rlt = try self.llvmTypeAlloc(result_ty);
        const slot = try self.newAlloca(rlt);
        const done_lbl = try self.newLabel();
        const entries = args[0].kind.composite.entries;
        for (entries, 0..) |entry, i| {
            const v = try self.genExpr(entry.value.?);
            try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, v.repr, slot });
            const tag = try self.newTemp();
            try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, rlt, v.repr });
            const is_err = try self.newTemp();
            try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ is_err, tag });
            if (i + 1 == entries.len) {
                const ok_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_err, done_lbl, ok_lbl });
                self.startBlock(ok_lbl);
            } else {
                const next_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_err, done_lbl, next_lbl });
                self.startBlock(next_lbl);
            }
        }
        const ok0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ ok0, rlt });
        const ok1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i8 0, 1\n", .{ ok1, rlt, ok0 });
        const ok2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 0, 2\n", .{ ok2, rlt, ok1 });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, ok2, slot });
        try self.emit("  br label %{s}\n", .{done_lbl});
        self.startBlock(done_lbl);
        const out = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, slot });
        return .{ .repr = out, .ty = result_ty };
    }

    fn emitInterfaceValueCheck(self: *Gen, iface: *const sema.InterfaceInfo, data: []const u8, vt: []const u8) !void {
        self.uses_iface_check = true;
        const data_ok = try self.newTemp();
        try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ data_ok, data });
        var matched: []const u8 = "false";
        for (self.checked.iface_vtables, 0..) |cand, ci| {
            var matches = false;
            var cur: ?*const sema.InterfaceInfo = cand.iface;
            while (cur) |c| {
                if (c == iface) {
                    matches = true;
                    break;
                }
                cur = c.base_iface;
            }
            if (!matches) continue;
            const cmp = try self.newTemp();
            try self.emit("  {s} = icmp eq ptr {s}, @klang_vtable_{s}_{d}\n", .{ cmp, vt, cand.iface.name, ci });
            if (std.mem.eql(u8, matched, "false")) {
                matched = cmp;
            } else {
                const next = try self.newTemp();
                try self.emit("  {s} = or i1 {s}, {s}\n", .{ next, matched, cmp });
                matched = next;
            }
        }
        const valid = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ valid, data_ok, matched });
        const fail_lbl = try self.newLabel();
        const ok_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ valid, ok_lbl, fail_lbl });
        self.startBlock(fail_lbl);
        try self.emit("  call void @klang.iface_fail()\n  unreachable\n", .{});
        self.startBlock(ok_lbl);
    }

    fn emitIndexBoundsCheck(self: *Gen, idx: []const u8, len: []const u8) !void {
        const cond = try self.newTemp();
        try self.emit("  {s} = icmp uge i64 {s}, {s}\n", .{ cond, idx, len });
        try self.emitBoundsFailIf(cond);
    }

    fn emitArrayListBoundsFailIf(self: *Gen, cond: []const u8) !void {
        self.uses_arraylist_bounds_check = true;
        const fail_lbl = try self.newLabel();
        const ok_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, fail_lbl, ok_lbl });
        self.startBlock(fail_lbl);
        try self.emit("  call void @klang.arraylist_bounds_fail()\n  unreachable\n", .{});
        self.startBlock(ok_lbl);
    }

    fn emitArrayListIndexBoundsCheck(self: *Gen, idx: []const u8, len: []const u8) !void {
        const cond = try self.newTemp();
        try self.emit("  {s} = icmp uge i64 {s}, {s}\n", .{ cond, idx, len });
        try self.emitArrayListBoundsFailIf(cond);
    }

    fn genIndexI64(self: *Gen, expr: *const ast.Expr) ![]const u8 {
        const v = try self.genExpr(expr);
        return self.toI64(v);
    }

    fn fieldIndex(si: *const sema.StructInfo, name: []const u8) ?usize {
        for (si.fields, 0..) |f, i| {
            if (std.mem.eql(u8, f.name, name)) return i;
        }
        return null;
    }

    fn genAddr(self: *Gen, expr: *const ast.Expr) anyerror!LVal {
        switch (expr.kind) {
            .ident, .unary, .field, .index => {
                if (expr.kind == .index and expr.kind.index.index.kind == .range) {
                    const v = try self.genExpr(expr);
                    const ptr = try self.materialize(v);
                    return .{ .ptr = ptr, .ty = v.ty };
                }
                if (expr.kind == .field) {
                    const f = expr.kind.field;
                    const bt = self.checked.exprType(f.base);
                    var cur = bt;
                    if (cur == .pointer) cur = cur.pointer.elem.*;
                    if (cur == .union_t) return self.genLVal(expr);
                    if (cur != .struct_t or fieldIndex(cur.struct_t, f.name) == null) {
                        const v = try self.genExpr(expr);
                        const ptr = try self.materialize(v);
                        return .{ .ptr = ptr, .ty = v.ty };
                    }
                }
                return self.genLVal(expr);
            },
            else => {
                const v = try self.genExpr(expr);
                const ptr = try self.materialize(v);
                return .{ .ptr = ptr, .ty = v.ty };
            },
        }
    }

    fn genLVal(self: *Gen, expr: *const ast.Expr) anyerror!LVal {
        switch (expr.kind) {
            .ident => |name| {
                const slot = self.lookupVar(name).?;
                if (slot.init_fn) |init_fn| {
                    try self.emit("  call void {s}()\n", .{init_fn});
                }
                return .{ .ptr = slot.alloca, .ty = slot.ty };
            },
            .unary => |u| {
                if (u.op != .deref) unreachable;
                const pv = try self.genExpr(u.operand);
                return .{ .ptr = pv.repr, .ty = pv.ty.pointer.elem.* };
            },
            .field => |f| {
                const base_ty = self.checked.exprType(f.base);
                var cur = base_ty;
                if (cur == .pointer) cur = cur.pointer.elem.*;
                if (cur == .union_t) {
                    const ui = cur.union_t;
                    const base_ptr = if (base_ty == .pointer) (try self.genExpr(f.base)).repr else (try self.genAddr(f.base)).ptr;
                    const idx = sema.unionFieldPos(ui, f.name).?;
                    const fi = ui.fields[idx];
                    if (!ui.is_tagged or fi.ty != null) {
                        if (ui.is_tagged) {
                            const union_lt = try self.llvmTypeAlloc(cur);
                            const p = try self.newTemp();
                            try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ p, union_lt, base_ptr });
                            return .{ .ptr = p, .ty = fi.ty.?.* };
                        }
                        return .{ .ptr = base_ptr, .ty = fi.ty.?.* };
                    }
                    const union_lt = try self.llvmTypeAlloc(cur);
                    const p = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ p, union_lt, base_ptr });
                    return .{ .ptr = p, .ty = .void };
                }
                var si: *const sema.StructInfo = undefined;
                var base_ptr: []const u8 = undefined;
                if (base_ty == .pointer and base_ty.pointer.elem.* == .struct_t) {
                    const pv = try self.genExpr(f.base);
                    base_ptr = pv.repr;
                    si = base_ty.pointer.elem.struct_t;
                } else if (base_ty == .struct_t) {
                    si = base_ty.struct_t;
                    const base_lv = try self.genAddr(f.base);
                    base_ptr = base_lv.ptr;
                } else unreachable;
                const idx = fieldIndex(si, f.name) orelse unreachable;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const t = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ t, struct_lt, base_ptr, idx });
                return .{ .ptr = t, .ty = si.fields[idx].ty.* };
            },
            .index => |ix| {
                const base_ty = self.checked.exprType(ix.base);
                var cur = base_ty;
                if (cur == .pointer) cur = cur.pointer.elem.*;
                switch (cur) {
                    .array => |a| {
                        const base_ptr = if (base_ty == .pointer) (try self.genExpr(ix.base)).repr else (try self.genAddr(ix.base)).ptr;
                        const idx = try self.genIndexI64(ix.index);
                        const len_repr = try std.fmt.allocPrint(self.allocator, "{d}", .{a.len});
                        try self.emitIndexBoundsCheck(idx, len_repr);
                        const arr_lt = try self.llvmTypeAlloc(cur);
                        const t = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i64 {s}\n", .{ t, arr_lt, base_ptr, idx });
                        return .{ .ptr = t, .ty = a.elem.* };
                    },
                    .slice, .str => {
                        const st_lt = try self.llvmTypeAlloc(cur);
                        var slice_val: Val = undefined;
                        if (base_ty == .pointer) {
                            const pv = try self.genExpr(ix.base);
                            const tmp = try self.newTemp();
                            try self.emit("  {s} = load {s}, ptr {s}\n", .{ tmp, st_lt, pv.repr });
                            slice_val = .{ .repr = tmp, .ty = cur };
                        } else {
                            slice_val = try self.genExpr(ix.base);
                        }
                        const elem_ty: Type = switch (cur) {
                            .slice => |s| s.elem.*,
                            .str => .{ .int = .{ .signed = false, .bits = 8 } },
                            else => unreachable,
                        };
                        const data = try self.newTemp();
                        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, st_lt, slice_val.repr });
                        const len_repr = try self.newTemp();
                        try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len_repr, st_lt, slice_val.repr });
                        const idx = try self.genIndexI64(ix.index);
                        try self.emitIndexBoundsCheck(idx, len_repr);
                        const elem_lt = try self.llvmTypeAlloc(elem_ty);
                        const t = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ t, elem_lt, data, idx });
                        return .{ .ptr = t, .ty = elem_ty };
                    },
                    else => unreachable,
                }
            },
            else => unreachable,
        }
    }

    fn genBlock(self: *Gen, block: *const ast.Block) anyerror!bool {
        try self.pushScope();
        var terminated = false;
        for (block.stmts) |*stmt| {
            if (terminated) break;
            terminated = try self.genStmt(stmt);
        }
        if (!terminated) {
            try self.emitScopeDefers();
        }
        self.popScope();
        return terminated;
    }

    fn emitTestOkReturn(self: *Gen) !void {
        const rlt = try self.llvmTypeAlloc(self.current_ret);
        const r0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ r0, rlt });
        const r1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i8 0, 1\n", .{ r1, rlt, r0 });
        const r2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 0, 2\n", .{ r2, rlt, r1 });
        try self.emit("  ret {s} {s}\n", .{ rlt, r2 });
    }

    fn emitReturn(self: *Gen, maybe: ?*const ast.Expr) anyerror!void {
        if (self.is_test_fn) {
            if (maybe) |value| {
                const vt = self.checked.exprType(value);
                if (vt == .result_t) {
                    const val = try self.genExpr(value);
                    try self.emitAllDefers();
                    const lt = try self.llvmTypeAlloc(val.ty);
                    try self.emit("  ret {s} {s}\n", .{ lt, val.repr });
                    return;
                }
                if (value.kind != .composite) {
                    _ = try self.genExpr(value);
                }
            }
            try self.emitAllDefers();
            try self.emitTestOkReturn();
            return;
        }
        if (maybe) |value| {
            if (self.current_ret == .void) {
                _ = try self.genExpr(value);
                try self.emitAllDefers();
                if (self.is_main) {
                    try self.emit("  ret i32 0\n", .{});
                } else {
                    try self.emit("  ret void\n", .{});
                }
                return;
            }
            const val = if (self.current_ret == .slice or self.current_ret == .str)
                try self.genArgVal(value, self.current_ret)
            else
                try self.genExpr(value);
            try self.emitAllDefers();
            if (self.is_main) {
                if (self.current_ret == .result_t) {
                    try self.emitMainResultReturn(val);
                } else {
                    try self.emit("  ret i32 0\n", .{});
                }
            } else {
                const lt = try self.llvmTypeAlloc(val.ty);
                try self.emit("  ret {s} {s}\n", .{ lt, val.repr });
            }
        } else {
            try self.emitAllDefers();
            if (self.is_main) {
                try self.emit("  ret i32 0\n", .{});
            } else {
                try self.emit("  ret void\n", .{});
            }
        }
    }

    fn emitMainResultReturn(self: *Gen, val: Val) !void {
        const rt = self.current_ret;
        const lt = try self.llvmTypeAlloc(rt);
        const tag = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, lt, val.repr });
        const is_ok = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
        const ok_lbl = try self.newLabel();
        const err_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
        self.startBlock(ok_lbl);
        try self.emit("  ret i32 0\n", .{});
        self.startBlock(err_lbl);
        try self.emit("  call i32 @fflush(ptr null)\n", .{});
        if (self.windows) {
            try self.emit("  call i32 @_dup2(i32 2, i32 1)\n", .{});
        } else {
            try self.emit("  call i32 @dup2(i32 2, i32 1)\n", .{});
        }
        const err_ty = rt.result_t.err.*;
        const err_lt = try self.llvmTypeAlloc(err_ty);
        const payload = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ payload, lt, val.repr });
        const tag_val = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag_val, err_lt, payload });
        const code_val = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ code_val, err_lt, payload });
        const msg_val = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ msg_val, err_lt, payload });
        try self.emitPrintLiteral("error: ");
        const tag_ty = err_ty.struct_t.fields[0].ty.*;
        try self.emitPrintScalar(.{ .repr = tag_val, .ty = tag_ty }, tag_ty, false);
        const msg_len = try self.newTemp();
        try self.emit("  {s} = extractvalue %klang.str {s}, 1\n", .{ msg_len, msg_val });
        const has_msg = try self.newTemp();
        try self.emit("  {s} = icmp ne i64 {s}, 0\n", .{ has_msg, msg_len });
        const msg_lbl = try self.newLabel();
        const after_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ has_msg, msg_lbl, after_lbl });
        self.startBlock(msg_lbl);
        try self.emitPrintLiteral(": ");
        try self.emitPrintScalar(.{ .repr = msg_val, .ty = .str }, .str, false);
        try self.emit("  br label %{s}\n", .{after_lbl});
        self.startBlock(after_lbl);
        try self.emit("  call i32 @putchar(i32 10)\n", .{});
        const code32 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ code32, code_val });
        const is_zero = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ is_zero, code32 });
        const exit_code = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 1, i32 {s}\n", .{ exit_code, is_zero, code32 });
        try self.emit("  call i32 @fflush(ptr null)\n", .{});
        try self.emit("  ret i32 {s}\n", .{exit_code});
    }

    fn genTupleAssignFrom(self: *Gen, target: *const ast.Expr, base_ptr: []const u8, base_ty: Type) anyerror!void {
        const tl = target.kind.tuple_lit;
        const si = base_ty.struct_t;
        const base_lt = try self.llvmTypeAlloc(base_ty);
        for (tl.elems, 0..) |el, i| {
            const fty = si.fields[i].ty.*;
            const fptr = try self.newTemp();
            try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fptr, base_lt, base_ptr, i });
            if (el.kind == .tuple_lit) {
                try self.genTupleAssignFrom(el, fptr, fty);
                continue;
            }
            if (el.kind == .ident and std.mem.eql(u8, el.kind.ident, "_")) continue;
            const lv = try self.genLVal(el);
            const flt = try self.llvmTypeAlloc(fty);
            const v = try self.newTemp();
            try self.emit("  {s} = load {s}, ptr {s}\n", .{ v, flt, fptr });
            try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, v, lv.ptr });
        }
    }

    fn genStmt(self: *Gen, stmt: *const ast.Stmt) anyerror!bool {
        try self.markDebugLoc(stmt.loc);
        switch (stmt.kind) {
            .var_decl => |d| {
                const ty = self.checked.decl_types.get(stmt).?;
                if (ty == .void) {
                    if (d.init.kind != .composite and d.init.kind != .undefined_lit) {
                        _ = try self.genExpr(d.init);
                    }
                    try self.bindVar(d.name, .{ .alloca = "", .ty = .void });
                    return false;
                }
                const lt = try self.llvmTypeAlloc(ty);
                const alloca_name = if (self.isCapturedName(d.name)) try self.allocHeapCell(lt) else try self.newAlloca(lt);
                const is_func_lit = d.init.kind == .func_lit;
                if (is_func_lit) try self.bindVar(d.name, .{ .alloca = alloca_name, .ty = ty });
                if (d.init.kind == .composite and !(ty == .slice or ty == .str)) {
                    try self.genCompositeInto(d.init, alloca_name);
                } else {
                    const val = try self.genArgVal(d.init, ty);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, alloca_name });
                }
                if (!is_func_lit) try self.bindVar(d.name, .{ .alloca = alloca_name, .ty = ty });
                if (!self.isCapturedName(d.name)) try self.addDebugVar(d.name, ty, alloca_name, stmt.loc);
                return false;
            },
            .assign => |a| {
                if (a.target.kind == .tuple_lit) {
                    const val = try self.genExpr(a.value);
                    const vt = self.checked.exprType(a.value);
                    const lt = try self.llvmTypeAlloc(vt);
                    const tmp = try self.newAlloca(lt);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, tmp });
                    try self.genTupleAssignFrom(a.target, tmp, vt);
                    return false;
                }
                if (a.target.kind == .field) {
                    const tf = a.target.kind.field;
                    const base_ty = self.checked.exprType(tf.base);
                    var cur = base_ty;
                    if (cur == .pointer) cur = cur.pointer.elem.*;
                    if (cur == .union_t and cur.union_t.is_tagged) {
                        const ui = cur.union_t;
                        const base_ptr = if (base_ty == .pointer) (try self.genExpr(tf.base)).repr else (try self.genAddr(tf.base)).ptr;
                        const idx = sema.unionFieldPos(ui, tf.name).?;
                        const fi = ui.fields[idx];
                        if (fi.ty != null) {
                            const fty = fi.ty.?.*;
                            const union_lt = try self.llvmTypeAlloc(cur);
                            const pptr = try self.newTemp();
                            try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pptr, union_lt, base_ptr });
                            const flt = try self.llvmTypeAlloc(fty);
                            const val = if (a.op == .assign) try self.genArgVal(a.value, fty) else try self.genExpr(a.value);
                            if (a.op == .assign) {
                                try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, val.repr, pptr });
                            } else {
                                const old = try self.newTemp();
                                try self.emit("  {s} = load {s}, ptr {s}\n", .{ old, flt, pptr });
                                const res = try self.emitCompoundResult(a.op, fty, old, val);
                                try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, res.repr, pptr });
                            }
                            const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                            const tag_ptr = try self.newTemp();
                            try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, union_lt, base_ptr });
                            try self.emit("  store {s} {d}, ptr {s}\n", .{ tag_lt, idx, tag_ptr });
                            return false;
                        }
                    }
                }
                const lv = try self.genLVal(a.target);
                if (lv.ty == .void) {
                    _ = try self.genExpr(a.value);
                    return false;
                }
                const lt = try self.llvmTypeAlloc(lv.ty);
                const val = if (a.op == .assign) try self.genArgVal(a.value, lv.ty) else try self.genExpr(a.value);
                if (a.op == .assign) {
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, lv.ptr });
                } else {
                    const old = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ old, lt, lv.ptr });
                    const res = try self.emitCompoundResult(a.op, lv.ty, old, val);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, res.repr, lv.ptr });
                }
                return false;
            },
            .return_stmt => |maybe| {
                try self.emitReturn(maybe);
                return true;
            },
            .if_stmt => |if_s| {
                const cond = try self.genExpr(if_s.cond);
                const then_lbl = try self.newLabel();
                const else_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond.repr, then_lbl, else_lbl });
                self.startBlock(then_lbl);
                const then_term = try self.genBlock(if_s.then_block);
                if (!then_term) {
                    try self.emit("  br label %{s}\n", .{merge_lbl});
                }
                self.startBlock(else_lbl);
                var else_term = false;
                if (if_s.else_branch) |eb| {
                    switch (eb) {
                        .block => |b| else_term = try self.genBlock(b),
                        .if_stmt => |s| else_term = try self.genStmt(s),
                    }
                }
                if (!else_term) {
                    try self.emit("  br label %{s}\n", .{merge_lbl});
                }
                if (then_term and else_term) {
                    return true;
                }
                self.startBlock(merge_lbl);
                return false;
            },
            .while_stmt => |w| {
                const cond_lbl = try self.newLabel();
                const body_lbl = try self.newLabel();
                const exit_lbl = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_lbl});
                self.startBlock(cond_lbl);
                const cond = try self.genExpr(w.cond);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond.repr, body_lbl, exit_lbl });
                self.startBlock(body_lbl);
                try self.loops.append(self.allocator, .{
                    .break_label = exit_lbl,
                    .continue_label = cond_lbl,
                    .scope_depth = self.scopes.items.len,
                });
                const body_term = try self.genBlock(w.body);
                _ = self.loops.pop();
                if (!body_term) {
                    try self.emit("  br label %{s}\n", .{cond_lbl});
                }
                self.startBlock(exit_lbl);
                return false;
            },
            .for_stmt => {
                try self.genFor(stmt);
                return false;
            },
            .defer_stmt => |expr| {
                const scope = &self.scopes.items[self.scopes.items.len - 1];
                try scope.defers.append(self.allocator, expr);
                return false;
            },
            .block => |b| return self.genBlock(b),
            .expr_stmt => |expr| {
                const is_switch = expr.kind == .switch_expr;
                self.last_switch_diverged = false;
                _ = try self.genExpr(expr);
                if (is_switch and self.last_switch_diverged) return true;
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
                const ctx = self.loops.items[self.loops.items.len - 1];
                try self.emitDefersFrom(ctx.scope_depth);
                try self.emit("  br label %{s}\n", .{ctx.break_label});
                return true;
            },
            .continue_stmt => {
                const ctx = self.loops.items[self.loops.items.len - 1];
                try self.emitDefersFrom(ctx.scope_depth);
                try self.emit("  br label %{s}\n", .{ctx.continue_label});
                return true;
            },
            .unreachable_stmt => {
                try self.emitUnreachablePanic();
                return true;
            },
        }
    }

    fn genFor(self: *Gen, stmt: *const ast.Stmt) anyerror!void {
        const f = stmt.kind.for_stmt;
        const item_ty = self.checked.for_item_types.get(stmt).?;
        const item_lt = try self.llvmTypeAlloc(item_ty);
        const item_alloca = try self.newAlloca(item_lt);
        var idx_alloca: ?[]const u8 = null;
        if (f.index_name != null) {
            idx_alloca = try self.newAlloca("i64");
        }

        const IterKind = enum { range, array, slice };
        var kind: IterKind = .slice;
        var data_ptr: []const u8 = "";
        var len_repr: []const u8 = "";
        var range_end: []const u8 = "";
        var range_signed: bool = true;
        var array_lt: []const u8 = "";
        var pos_alloca: ?[]const u8 = null;

        if (f.iterable.kind == .range) {
            kind = .range;
            const r = f.iterable.kind.range;
            const start_v = try self.genExpr(r.start.?);
            range_signed = item_ty.int.signed;
            try self.emit("  store {s} {s}, ptr {s}\n", .{ item_lt, start_v.repr, item_alloca });
            const end_v = try self.genExpr(r.end.?);
            range_end = end_v.repr;
            if (idx_alloca) |ia| {
                try self.emit("  store i64 0, ptr {s}\n", .{ia});
            }
        } else {
            const base = self.checked.exprType(f.iterable);
            const iter_base = if (base == .pointer) base.pointer.elem.* else base;
            const through_ptr = base == .pointer;
            switch (iter_base) {
                .array => |a| {
                    kind = .array;
                    array_lt = try self.llvmTypeAlloc(iter_base);
                    if (through_ptr) {
                        const pv = try self.genExpr(f.iterable);
                        data_ptr = pv.repr;
                    } else {
                        const lv = try self.genAddr(f.iterable);
                        data_ptr = lv.ptr;
                    }
                    len_repr = try std.fmt.allocPrint(self.allocator, "{d}", .{a.len});
                },
                .slice => {
                    kind = .slice;
                    const st_lt = try self.llvmTypeAlloc(iter_base);
                    var sv = try self.genExpr(f.iterable);
                    if (through_ptr) {
                        const loaded = try self.newTemp();
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ loaded, st_lt, sv.repr });
                        sv = .{ .repr = loaded, .ty = iter_base };
                    }
                    data_ptr = try self.newTemp();
                    len_repr = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data_ptr, st_lt, sv.repr });
                    try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len_repr, st_lt, sv.repr });
                },
                .str => {
                    kind = .slice;
                    var sv = try self.genExpr(f.iterable);
                    if (through_ptr) {
                        const loaded = try self.newTemp();
                        try self.emit("  {s} = load %klang.str, ptr {s}\n", .{ loaded, sv.repr });
                        sv = .{ .repr = loaded, .ty = iter_base };
                    }
                    data_ptr = try self.newTemp();
                    len_repr = try self.newTemp();
                    try self.emit("  {s} = extractvalue %klang.str {s}, 0\n", .{ data_ptr, sv.repr });
                    try self.emit("  {s} = extractvalue %klang.str {s}, 1\n", .{ len_repr, sv.repr });
                },
                else => unreachable,
            }
            pos_alloca = try self.newAlloca("i64");
            try self.emit("  store i64 0, ptr {s}\n", .{pos_alloca.?});
        }

        const cond_lbl = try self.newLabel();
        const body_lbl = try self.newLabel();
        const inc_lbl = try self.newLabel();
        const exit_lbl = try self.newLabel();
        try self.emit("  br label %{s}\n", .{cond_lbl});
        self.startBlock(cond_lbl);
        if (kind == .range) {
            const cur = try self.newTemp();
            try self.emit("  {s} = load {s}, ptr {s}\n", .{ cur, item_lt, item_alloca });
            const cmp = try self.newTemp();
            const pred: []const u8 = if (range_signed) "slt" else "ult";
            try self.emit("  {s} = icmp {s} {s} {s}, {s}\n", .{ cmp, pred, item_lt, cur, range_end });
            try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, body_lbl, exit_lbl });
        } else {
            const pos = try self.newTemp();
            try self.emit("  {s} = load i64, ptr {s}\n", .{ pos, pos_alloca.? });
            const cmp = try self.newTemp();
            try self.emit("  {s} = icmp slt i64 {s}, {s}\n", .{ cmp, pos, len_repr });
            try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, body_lbl, exit_lbl });
        }
        self.startBlock(body_lbl);
        if (kind != .range) {
            const pos = try self.newTemp();
            try self.emit("  {s} = load i64, ptr {s}\n", .{ pos, pos_alloca.? });
            const elem_ptr = try self.newTemp();
            if (kind == .array) {
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i64 {s}\n", .{ elem_ptr, array_lt, data_ptr, pos });
            } else {
                const elem_lt = try self.llvmTypeAlloc(item_ty);
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ elem_ptr, elem_lt, data_ptr, pos });
            }
            const elem_val = try self.newTemp();
            try self.emit("  {s} = load {s}, ptr {s}\n", .{ elem_val, item_lt, elem_ptr });
            try self.emit("  store {s} {s}, ptr {s}\n", .{ item_lt, elem_val, item_alloca });
        }

        try self.loops.append(self.allocator, .{
            .break_label = exit_lbl,
            .continue_label = inc_lbl,
            .scope_depth = self.scopes.items.len,
        });
        try self.pushScope();
        try self.bindVar(f.item_name, .{ .alloca = item_alloca, .ty = item_ty });
        if (f.index_name) |iname| {
            const ia = if (kind == .range) idx_alloca.? else pos_alloca.?;
            try self.bindVar(iname, .{ .alloca = ia, .ty = .{ .int = .{ .signed = false, .bits = 64 } } });
        }
        const body_term = try self.genBlock(f.body);
        self.popScope();
        _ = self.loops.pop();
        if (!body_term) {
            try self.emit("  br label %{s}\n", .{inc_lbl});
        }
        self.startBlock(inc_lbl);
        if (kind == .range) {
            const cur = try self.newTemp();
            try self.emit("  {s} = load {s}, ptr {s}\n", .{ cur, item_lt, item_alloca });
            const nxt = try self.newTemp();
            try self.emit("  {s} = add {s} {s}, 1\n", .{ nxt, item_lt, cur });
            try self.emit("  store {s} {s}, ptr {s}\n", .{ item_lt, nxt, item_alloca });
            if (idx_alloca) |ia| {
                const ic = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ ic, ia });
                const inxt = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ inxt, ic });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ inxt, ia });
            }
        } else {
            const pos = try self.newTemp();
            try self.emit("  {s} = load i64, ptr {s}\n", .{ pos, pos_alloca.? });
            const nxt = try self.newTemp();
            try self.emit("  {s} = add i64 {s}, 1\n", .{ nxt, pos });
            try self.emit("  store i64 {s}, ptr {s}\n", .{ nxt, pos_alloca.? });
        }
        try self.emit("  br label %{s}\n", .{cond_lbl});
        self.startBlock(exit_lbl);
    }

    fn makeOptionalType(self: *Gen, payload: *const Type) !Type {
        const oi = try self.allocator.create(sema.OptionalInfo);
        oi.* = .{ .payload = payload };
        return Type{ .optional_t = oi };
    }

    fn isAddressableExpr(self: *Gen, expr: *const ast.Expr) bool {
        _ = self;
        return switch (expr.kind) {
            .ident, .field => true,
            .unary => |u| u.op == .deref,
            .index => |ix| ix.index.kind != .range,
            else => false,
        };
    }

    fn emitInitIterSource(self: *Gen, struct_ptr: []const u8, struct_lt: []const u8, src: sema.IterSourceInfo, arg: *const ast.Expr) anyerror!void {
        const state_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ state_ptr, struct_lt, struct_ptr, src.state_field });
        switch (src.kind) {
            .slice => {
                const st_lt = try self.llvmTypeAlloc(src.slice_ty);
                const v = try self.genArgVal(arg, src.slice_ty);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ st_lt, v.repr, state_ptr });
                const posp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ posp, struct_lt, struct_ptr, src.aux_field });
                try self.emit("  store i64 0, ptr {s}\n", .{posp});
            },
            .range => {
                const r = arg.kind.range;
                const elem_lt = try self.llvmTypeAlloc(src.elem.*);
                const sv = try self.genExpr(r.start.?);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, sv.repr, state_ptr });
                const endp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ endp, struct_lt, struct_ptr, src.aux_field });
                const ev = try self.genExpr(r.end.?);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, ev.repr, endp });
            },
            .custom => {
                var it_val: Val = undefined;
                if (src.needs_iterate) {
                    const param_lt = try self.llvmTypeAlloc(src.iterate_recv_ty);
                    var recv_repr: []const u8 = undefined;
                    if (src.iterate_recv == .ptr or src.iterate_recv == .ptr_const) {
                        if (self.isAddressableExpr(arg)) {
                            const lv = try self.genLVal(arg);
                            recv_repr = lv.ptr;
                        } else {
                            const v = try self.genExpr(arg);
                            recv_repr = try self.materialize(v);
                        }
                    } else if (src.iterate_recv == .deref_value) {
                        const v = try self.genExpr(arg);
                        const t = try self.newTemp();
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, param_lt, v.repr });
                        recv_repr = t;
                    } else {
                        const v = try self.genExpr(arg);
                        recv_repr = v.repr;
                    }
                    const ret_lt = try self.llvmTypeAlloc(src.iter_ty);
                    const t = try self.newTemp();
                    try self.emit("  {s} = call {s} @{s}(ptr null, {s} {s})\n", .{ t, ret_lt, src.iterate_symbol, param_lt, recv_repr });
                    it_val = .{ .repr = t, .ty = src.iter_ty };
                } else {
                    it_val = try self.genExpr(arg);
                }
                const it_lt = try self.llvmTypeAlloc(src.iter_ty);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ it_lt, it_val.repr, state_ptr });
            },
        }
    }

    fn emitIterSourceNext(self: *Gen, base_ptr: []const u8, struct_lt: []const u8, src: sema.IterSourceInfo) anyerror!Val {
        const opt_ty = try self.makeOptionalType(src.elem);
        const opt_lt = try self.llvmTypeAlloc(opt_ty);
        const elem_lt = try self.payloadType(src.elem.*);
        const res_ptr = try self.newAlloca(opt_lt);
        switch (src.kind) {
            .custom => {
                const fp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fp, struct_lt, base_ptr, src.state_field });
                if (src.is_builtin_iter) {
                    const inner_ii = self.checked.iter_infos.get(src.iter_ty.struct_t).?;
                    return try self.emitIterNextAt(fp, src.iter_ty, inner_ii);
                }
                const param_lt = try self.llvmTypeAlloc(src.next_recv_ty);
                var recv_repr: []const u8 = undefined;
                switch (src.next_recv) {
                    .value => {
                        const it_lt = try self.llvmTypeAlloc(src.iter_ty);
                        const t = try self.newTemp();
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, it_lt, fp });
                        recv_repr = t;
                    },
                    .ptr, .ptr_const => recv_repr = fp,
                    .deref_value => {
                        const it_lt = try self.llvmTypeAlloc(src.iter_ty);
                        const ptrv = try self.newTemp();
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ ptrv, it_lt, fp });
                        const t = try self.newTemp();
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, param_lt, ptrv });
                        recv_repr = t;
                    },
                }
                const res = try self.newTemp();
                try self.emit("  {s} = call {s} @{s}(ptr null, {s} {s})\n", .{ res, opt_lt, src.next_symbol, param_lt, recv_repr });
                return .{ .repr = res, .ty = opt_ty };
            },
            .slice => {
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ opt_lt, res_ptr });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const sfp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ sfp, struct_lt, base_ptr, src.state_field });
                const slt = try self.llvmTypeAlloc(src.slice_ty);
                const sv = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ sv, slt, sfp });
                const data = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, slt, sv });
                const len = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len, slt, sv });
                const posp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ posp, struct_lt, base_ptr, src.aux_field });
                const pos = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ pos, posp });
                const cond = try self.newTemp();
                try self.emit("  {s} = icmp slt i64 {s}, {s}\n", .{ cond, pos, len });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const ep = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ ep, elem_lt, data, pos });
                const ev = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ ev, elem_lt, ep });
                const npos = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ npos, pos });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ npos, posp });
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, opt_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, opt_lt, r0, elem_lt, ev });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
            .range => {
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ opt_lt, res_ptr });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const curp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ curp, struct_lt, base_ptr, src.state_field });
                const endp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ endp, struct_lt, base_ptr, src.aux_field });
                const cur = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ cur, elem_lt, curp });
                const endv = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ endv, elem_lt, endp });
                const pred = switch (src.elem.*) {
                    .int => |it| if (it.signed) "slt" else "ult",
                    else => "slt",
                };
                const cond = try self.newTemp();
                try self.emit("  {s} = icmp {s} {s} {s}, {s}\n", .{ cond, pred, elem_lt, cur, endv });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const ncur = try self.newTemp();
                try self.emit("  {s} = add {s} {s}, 1\n", .{ ncur, elem_lt, cur });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, ncur, curp });
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, opt_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, opt_lt, r0, elem_lt, cur });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
        }
        const out = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, opt_lt, res_ptr });
        return .{ .repr = out, .ty = opt_ty };
    }

    fn emitIterNextAt(self: *Gen, base_ptr: []const u8, iter_ty: Type, ii: *const sema.IterInfo) anyerror!Val {
        const si = iter_ty.struct_t;
        const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
        if (ii.kind == .source) return try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
        const out_ty = try self.makeOptionalType(ii.elem);
        const out_lt = try self.llvmTypeAlloc(out_ty);
        const out_payload_lt = try self.payloadType(ii.elem.*);
        const res_ptr = try self.newAlloca(out_lt);
        try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, res_ptr });
        switch (ii.kind) {
            .source => unreachable,
            .zip => {
                const a_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const a_lt = try self.llvmTypeAlloc(a_opt.ty);
                const a_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ a_tag, a_lt, a_opt.repr });
                const a_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ a_val, a_lt, a_opt.repr });
                const a_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ a_some, a_tag });
                const b_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ a_some, b_lbl, none_lbl });
                self.startBlock(b_lbl);
                const b_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.b.?);
                const b_lt = try self.llvmTypeAlloc(b_opt.ty);
                const b_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ b_tag, b_lt, b_opt.repr });
                const b_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ b_val, b_lt, b_opt.repr });
                const b_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ b_some, b_tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ b_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const tuple_ty = ii.elem.*;
                const tuple_si = tuple_ty.struct_t;
                const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
                const tuple_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{tuple_si.name});
                const tuple_ptr = try self.newAlloca(tuple_lt);
                const a_elem_lt = try self.payloadType(ii.a.elem.*);
                const b_elem_lt = try self.payloadType(ii.b.?.elem.*);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, tuple_struct_lt, tuple_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ a_elem_lt, a_val, f0 });
                const f1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ f1, tuple_struct_lt, tuple_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ b_elem_lt, b_val, f1 });
                const tv = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ tv, tuple_lt, tuple_ptr });
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, out_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, out_lt, r0, out_payload_lt, tv });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
            .enumerate => {
                const a_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const a_lt = try self.llvmTypeAlloc(a_opt.ty);
                const a_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ a_tag, a_lt, a_opt.repr });
                const a_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ a_val, a_lt, a_opt.repr });
                const a_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ a_some, a_tag });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ a_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const posp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ posp, struct_lt, base_ptr, ii.extra_field });
                const pos = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ pos, posp });
                const npos = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ npos, pos });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ npos, posp });
                const tuple_ty = ii.elem.*;
                const tuple_si = tuple_ty.struct_t;
                const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
                const tuple_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{tuple_si.name});
                const tuple_ptr = try self.newAlloca(tuple_lt);
                const a_elem_lt = try self.payloadType(ii.a.elem.*);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, tuple_struct_lt, tuple_ptr });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ pos, f0 });
                const f1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ f1, tuple_struct_lt, tuple_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ a_elem_lt, a_val, f1 });
                const tv = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ tv, tuple_lt, tuple_ptr });
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, out_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, out_lt, r0, out_payload_lt, tv });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
            .filter => {
                const loop_lbl = try self.newLabel();
                const test_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br label %{s}\n", .{loop_lbl});
                self.startBlock(loop_lbl);
                const a_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const a_lt = try self.llvmTypeAlloc(a_opt.ty);
                const a_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ a_tag, a_lt, a_opt.repr });
                const a_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ a_val, a_lt, a_opt.repr });
                const a_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ a_some, a_tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ a_some, test_lbl, none_lbl });
                self.startBlock(test_lbl);
                const predp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ predp, struct_lt, base_ptr, ii.extra_field });
                const pred = try self.newTemp();
                try self.emit("  {s} = load %klang.fn, ptr {s}\n", .{ pred, predp });
                const a_elem_lt = try self.payloadType(ii.a.elem.*);
                const keep_val = try self.invokeFnValue(pred, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ a_elem_lt, a_val }), .bool_t);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ keep_val.repr, some_lbl, loop_lbl });
                self.startBlock(some_lbl);
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, out_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, out_lt, r0, out_payload_lt, a_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
            .map => {
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const a_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const a_lt = try self.llvmTypeAlloc(a_opt.ty);
                const a_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ a_tag, a_lt, a_opt.repr });
                const a_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ a_val, a_lt, a_opt.repr });
                const a_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ a_some, a_tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ a_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const fnp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fnp, struct_lt, base_ptr, ii.extra_field });
                const map_fn = try self.newTemp();
                try self.emit("  {s} = load %klang.fn, ptr {s}\n", .{ map_fn, fnp });
                const a_elem_lt = try self.payloadType(ii.a.elem.*);
                const mapped = try self.invokeFnValue(map_fn, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ a_elem_lt, a_val }), ii.elem.*);
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, out_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, out_lt, r0, out_payload_lt, mapped.repr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
            .take => {
                const fetch_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const remp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ remp, struct_lt, base_ptr, ii.extra_field });
                const rem = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ rem, remp });
                const has_rem = try self.newTemp();
                try self.emit("  {s} = icmp sgt i64 {s}, 0\n", .{ has_rem, rem });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ has_rem, fetch_lbl, none_lbl });
                self.startBlock(fetch_lbl);
                const a_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const a_lt = try self.llvmTypeAlloc(a_opt.ty);
                const a_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ a_tag, a_lt, a_opt.repr });
                const a_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ a_val, a_lt, a_opt.repr });
                const a_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ a_some, a_tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ a_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const rem2 = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, -1\n", .{ rem2, rem });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ rem2, remp });
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, out_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, out_lt, r0, out_payload_lt, a_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
            .skip => {
                const loop_lbl = try self.newLabel();
                const skip_lbl = try self.newLabel();
                const fetch_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br label %{s}\n", .{loop_lbl});
                self.startBlock(loop_lbl);
                const remp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ remp, struct_lt, base_ptr, ii.extra_field });
                const rem = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ rem, remp });
                const need_skip = try self.newTemp();
                try self.emit("  {s} = icmp sgt i64 {s}, 0\n", .{ need_skip, rem });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ need_skip, skip_lbl, fetch_lbl });
                self.startBlock(skip_lbl);
                const rem2 = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, -1\n", .{ rem2, rem });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ rem2, remp });
                const skip_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const skip_lt = try self.llvmTypeAlloc(skip_opt.ty);
                const skip_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ skip_tag, skip_lt, skip_opt.repr });
                const skip_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ skip_some, skip_tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ skip_some, loop_lbl, none_lbl });
                self.startBlock(fetch_lbl);
                const a_opt = try self.emitIterSourceNext(base_ptr, struct_lt, ii.a);
                const a_lt = try self.llvmTypeAlloc(a_opt.ty);
                const a_tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ a_tag, a_lt, a_opt.repr });
                const a_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ a_val, a_lt, a_opt.repr });
                const a_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ a_some, a_tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ a_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, out_lt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, out_lt, r0, out_payload_lt, a_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
            },
        }
        const out = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, out_lt, res_ptr });
        return .{ .repr = out, .ty = out_ty };
    }

    fn emitRuntimeSupport(self: *Gen) !void {
        const alloc = self.allocator;
        try self.globals.appendSlice(alloc,
            \\%klang.runtime.job = type { ptr, ptr, ptr, ptr, ptr }
            \\@klang.runtime.lock = global [64 x i8] zeroinitializer, align 8
            \\@klang.runtime.cond = global [80 x i8] zeroinitializer, align 8
            \\@klang.runtime.init = global i32 0, align 4
            \\@klang.runtime.head = global ptr null, align 8
            \\@klang.runtime.tail = global ptr null, align 8
            \\@klang.runtime.wait_head = global ptr null, align 8
            \\@klang.runtime.current = thread_local global ptr null, align 8
            \\@klang.runtime.sched_ctx = global ptr null, align 8
            \\
            \\
        );
        const ci: []const u8 = if (self.ptr_bits == 32) "i32" else "i64";
        const job_bytes: usize = if (self.ptr_bits == 32) 32 else 48;
        const ctx_bytes: usize = if (self.runtime_asm == 2 or self.runtime_asm == 3 or self.runtime_asm == 5 or self.runtime_asm == 7) 256 else 64;
        const sched_bytes: usize = ctx_bytes;

        var f: std.ArrayList(u8) = .empty;
        try f.appendSlice(alloc,
            \\define void @klang.runtime.enqueue_locked(ptr %job) {
            \\entry:
            \\  %np = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 3
            \\  store ptr null, ptr %np
            \\  %h = load ptr, ptr @klang.runtime.head
            \\  %empty = icmp eq ptr %h, null
            \\  br i1 %empty, label %first, label %append
            \\first:
            \\  store ptr %job, ptr @klang.runtime.head
            \\  store ptr %job, ptr @klang.runtime.tail
            \\  br label %done
            \\append:
            \\  %t = load ptr, ptr @klang.runtime.tail
            \\  %tp = getelementptr %klang.runtime.job, ptr %t, i32 0, i32 3
            \\  store ptr %job, ptr %tp
            \\  store ptr %job, ptr @klang.runtime.tail
            \\  br label %done
            \\done:
            \\  ret void
            \\}
            \\
            \\define void @klang.runtime.add_waiter(ptr %job) {
            \\entry:
            \\  %lr = call i32 @pthread_mutex_lock(ptr @klang.runtime.lock)
            \\  %head = load ptr, ptr @klang.runtime.wait_head
            \\  %nextp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 3
            \\  store ptr %head, ptr %nextp
            \\  store ptr %job, ptr @klang.runtime.wait_head
            \\  %ur = call i32 @pthread_mutex_unlock(ptr @klang.runtime.lock)
            \\  ret void
            \\}
            \\
            \\define void @klang.runtime.scan_waiters() {
            \\entry:
            \\  %lr = call i32 @pthread_mutex_lock(ptr @klang.runtime.lock)
            \\  %head = load ptr, ptr @klang.runtime.wait_head
            \\  %newp = alloca ptr
            \\  store ptr null, ptr %newp
            \\  br label %loop
            \\loop:
            \\  %cur = phi ptr [ %head, %entry ], [ %next, %advance ]
            \\  %isnull = icmp eq ptr %cur, null
            \\  br i1 %isnull, label %finish, label %check
            \\check:
            \\  %nextp = getelementptr %klang.runtime.job, ptr %cur, i32 0, i32 3
            \\  %next = load ptr, ptr %nextp
            \\  store ptr null, ptr %nextp
            \\  %wsp = getelementptr %klang.runtime.job, ptr %cur, i32 0, i32 4
            \\  %ws = load ptr, ptr %wsp
            \\  %donep = getelementptr i8, ptr %ws, i64 144
            \\  %done = load i32, ptr %donep
            \\  %isdone = icmp ne i32 %done, 0
            \\  br i1 %isdone, label %ready, label %still
            \\ready:
            \\  call void @klang.runtime.enqueue_locked(ptr %cur)
            \\  br label %advance
            \\still:
            \\  %nh = load ptr, ptr %newp
            \\  store ptr %nh, ptr %nextp
            \\  store ptr %cur, ptr %newp
            \\  br label %advance
            \\advance:
            \\  br label %loop
            \\finish:
            \\  %nh2 = load ptr, ptr %newp
            \\  store ptr %nh2, ptr @klang.runtime.wait_head
            \\  %ur = call i32 @pthread_mutex_unlock(ptr @klang.runtime.lock)
            \\  ret void
            \\}
            \\
            \\define void @klang.runtime.yield_wait(ptr %job, ptr %state) {
            \\entry:
            \\  %wp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 4
            \\  store ptr %state, ptr %wp
            \\  call void @klang.runtime.add_waiter(ptr %job)
            \\  %cp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 0
            \\  %ctx = load ptr, ptr %cp
            \\  call void @klang.runtime.switch_to_sched(ptr %ctx)
            \\  %wp2 = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 4
            \\  store ptr null, ptr %wp2
            \\  ret void
            \\}
            \\
            \\define void @klang.runtime.await_state(ptr %state) {
            \\entry:
            \\  %isnull = icmp eq ptr %state, null
            \\  br i1 %isnull, label %done0, label %checkctx
            \\done0:
            \\  ret void
            \\checkctx:
            \\  %cur = load ptr, ptr @klang.runtime.current
            \\  %iscur = icmp ne ptr %cur, null
            \\  br i1 %iscur, label %park, label %block
            \\park:
            \\  call void @klang.runtime.yield_wait(ptr %cur, ptr %state)
            \\  ret void
            \\block:
            \\  %mptr = getelementptr i8, ptr %state, i64 0
            \\  %lr = call i32 @pthread_mutex_lock(ptr %mptr)
            \\  br label %wait_loop
            \\wait_loop:
            \\  %donep = getelementptr i8, ptr %state, i64 144
            \\  %done = load i32, ptr %donep
            \\  %isdone = icmp ne i32 %done, 0
            \\  br i1 %isdone, label %ready, label %wait
            \\wait:
            \\  %condp = getelementptr i8, ptr %state, i64 64
            \\  %w = call i32 @pthread_cond_wait(ptr %condp, ptr %mptr)
            \\  br label %wait_loop
            \\ready:
            \\  %ur = call i32 @pthread_mutex_unlock(ptr %mptr)
            \\  ret void
            \\}
            \\
            \\
        );

        // switch_to_sched / switch_to_job
        if (self.windows) {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.switch_to_sched(ptr %jctx) {
                \\entry:
                \\  %s = load ptr, ptr @klang.runtime.sched_ctx
                \\  call void @SwitchToFiber(ptr %s)
                \\  ret void
                \\}
                \\define void @klang.runtime.switch_to_job(ptr %ctx) {
                \\entry:
                \\  call void @SwitchToFiber(ptr %ctx)
                \\  ret void
                \\}
                \\
                \\
            );
        } else if (self.runtime_asm != 0) {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.switch_to_sched(ptr %jctx) {
                \\entry:
                \\  %s = load ptr, ptr @klang.runtime.sched_ctx
                \\  call void @klang_ctx_switch(ptr %jctx, ptr %s)
                \\  ret void
                \\}
                \\define void @klang.runtime.switch_to_job(ptr %ctx) {
                \\entry:
                \\  %s = load ptr, ptr @klang.runtime.sched_ctx
                \\  call void @klang_ctx_switch(ptr %s, ptr %ctx)
                \\  ret void
                \\}
                \\
                \\
            );
        } else {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.switch_to_sched(ptr %jctx) {
                \\entry:
                \\  %s = load ptr, ptr @klang.runtime.sched_ctx
                \\  %r = call i32 @swapcontext(ptr %jctx, ptr %s)
                \\  ret void
                \\}
                \\define void @klang.runtime.switch_to_job(ptr %ctx) {
                \\entry:
                \\  %s = load ptr, ptr @klang.runtime.sched_ctx
                \\  %r = call i32 @swapcontext(ptr %s, ptr %ctx)
                \\  ret void
                \\}
                \\
                \\
            );
        }

        // job_entry
        if (self.windows or self.runtime_asm != 0) {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.job_entry(ptr %job) {
                \\entry:
                \\  %tp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 1
                \\  %tramp = load ptr, ptr %tp
                \\  %ap = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 2
                \\  %arg = load ptr, ptr %ap
                \\  %r = call ptr %tramp(ptr %arg)
                \\  %cp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 0
                \\  %ctx = load ptr, ptr %cp
                \\  call void @klang.runtime.switch_to_sched(ptr %ctx)
                \\  unreachable
                \\}
                \\
                \\
            );
        } else {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.job_entry(i32 %lo, i32 %hi) {
                \\entry:
                \\  %lo64 = zext i32 %lo to i64
                \\  %hi64 = zext i32 %hi to i64
                \\  %hs = shl i64 %hi64, 32
                \\  %raw = or i64 %lo64, %hs
                \\  %job = inttoptr i64 %raw to ptr
                \\  %tp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 1
                \\  %tramp = load ptr, ptr %tp
                \\  %ap = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 2
                \\  %arg = load ptr, ptr %ap
                \\  %r = call ptr %tramp(ptr %arg)
                \\  %cp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 0
                \\  %ctx = load ptr, ptr %cp
                \\  call void @klang.runtime.switch_to_sched(ptr %ctx)
                \\  unreachable
                \\}
                \\
                \\
            );
        }

        // worker
        if (self.windows) {
            try f.appendSlice(alloc,
                \\define ptr @klang.runtime.worker(ptr %arg) {
                \\entry:
                \\  %sched = call ptr @ConvertThreadToFiber(ptr null)
                \\  store ptr %sched, ptr @klang.runtime.sched_ctx
                \\  br label %loop
                \\
                \\
            );
        } else if (self.runtime_asm != 0) {
            try f.print(alloc,
                \\define ptr @klang.runtime.worker(ptr %arg) {{
                \\entry:
                \\  %sched = call ptr @calloc({s} 1, {s} {d})
                \\  store ptr %sched, ptr @klang.runtime.sched_ctx
                \\  br label %loop
                \\
                \\
            , .{ ci, ci, sched_bytes });
        } else {
            try f.appendSlice(alloc,
                \\define ptr @klang.runtime.worker(ptr %arg) {
                \\entry:
                \\  %sched = call ptr @calloc(i64 1, i64 1024)
                \\  %grc = call i32 @getcontext(ptr %sched)
                \\  store ptr %sched, ptr @klang.runtime.sched_ctx
                \\  br label %loop
                \\
                \\
            );
        }
        try f.appendSlice(alloc,
            \\loop:
            \\  call void @klang.runtime.scan_waiters()
            \\  %lr = call i32 @pthread_mutex_lock(ptr @klang.runtime.lock)
            \\  %head = load ptr, ptr @klang.runtime.head
            \\  %empty = icmp eq ptr %head, null
            \\  br i1 %empty, label %wait, label %pop
            \\wait:
            \\  %w = call i32 @pthread_cond_wait(ptr @klang.runtime.cond, ptr @klang.runtime.lock)
            \\  %urw = call i32 @pthread_mutex_unlock(ptr @klang.runtime.lock)
            \\  br label %loop
            \\pop:
            \\  %nextp = getelementptr %klang.runtime.job, ptr %head, i32 0, i32 3
            \\  %next = load ptr, ptr %nextp
            \\  store ptr %next, ptr @klang.runtime.head
            \\  %tail = load ptr, ptr @klang.runtime.tail
            \\  %is_same = icmp eq ptr %head, %tail
            \\  %newtail = select i1 %is_same, ptr null, ptr %tail
            \\  store ptr %newtail, ptr @klang.runtime.tail
            \\  %ur = call i32 @pthread_mutex_unlock(ptr @klang.runtime.lock)
            \\  store ptr %head, ptr @klang.runtime.current
            \\  %cp = getelementptr %klang.runtime.job, ptr %head, i32 0, i32 0
            \\  %ctx0 = load ptr, ptr %cp
            \\  %hasctx = icmp ne ptr %ctx0, null
            \\  br i1 %hasctx, label %runjob, label %preparejob
            \\preparejob:
            \\  call void @klang.runtime.job_prepare(ptr %head)
            \\  br label %runjob
            \\runjob:
            \\  %ctx = load ptr, ptr %cp
            \\  call void @klang.runtime.switch_to_job(ptr %ctx)
            \\  store ptr null, ptr @klang.runtime.current
            \\  br label %loop
            \\}
            \\
            \\define i32 @klang.runtime.submit(ptr %tramp, ptr %arg) {
            \\entry:
            \\  %cur0 = load i32, ptr @klang.runtime.init
            \\  %already = icmp eq i32 %cur0, 2
            \\  br i1 %already, label %alloc, label %try_init
            \\try_init:
            \\  %old = atomicrmw xchg ptr @klang.runtime.init, i32 1 seq_cst
            \\  %isinit = icmp eq i32 %old, 0
            \\  br i1 %isinit, label %do_init, label %wait_init
            \\do_init:
            \\  %mr = call i32 @pthread_mutex_init(ptr @klang.runtime.lock, ptr null)
            \\  %cr = call i32 @pthread_cond_init(ptr @klang.runtime.cond, ptr null)
            \\
            \\
        );
        try f.print(alloc, "  %ts = alloca {s}\n", .{self.pthreadType()});
        try f.appendSlice(alloc,
            \\  %wr = call i32 @pthread_create(ptr %ts, ptr null, ptr @klang.runtime.worker, ptr null)
            \\  store i32 2, ptr @klang.runtime.init
            \\  br label %alloc
            \\wait_init:
            \\  %cur1 = load i32, ptr @klang.runtime.init
            \\  %ready = icmp eq i32 %cur1, 2
            \\  br i1 %ready, label %alloc, label %wait_init
            \\alloc:
            \\
            \\
        );
        try f.print(alloc, "  %job = call ptr @calloc({s} 1, {s} {d})\n", .{ ci, ci, job_bytes });
        try f.appendSlice(alloc,
            \\  %jnull = icmp eq ptr %job, null
            \\  br i1 %jnull, label %fail, label %enqueue
            \\fail:
            \\  ret i32 1
            \\enqueue:
            \\  %tp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 1
            \\  store ptr %tramp, ptr %tp
            \\  %ap = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 2
            \\  store ptr %arg, ptr %ap
            \\  %lr = call i32 @pthread_mutex_lock(ptr @klang.runtime.lock)
            \\  call void @klang.runtime.enqueue_locked(ptr %job)
            \\  %sig = call i32 @pthread_cond_signal(ptr @klang.runtime.cond)
            \\  %ur = call i32 @pthread_mutex_unlock(ptr @klang.runtime.lock)
            \\  ret i32 0
            \\}
            \\
            \\
        );
        if (self.windows) {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.job_prepare(ptr %job) {
                \\entry:
                \\  %f = call ptr @CreateFiber(i64 65536, ptr @klang.runtime.job_entry, ptr %job)
                \\  %cp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 0
                \\  store ptr %f, ptr %cp
                \\  ret void
                \\}
                \\
                \\
            );
        } else if (self.runtime_asm != 0) {
            try f.print(alloc,
                \\define void @klang.runtime.job_prepare(ptr %job) {{
                \\entry:
                \\  %ctx = call ptr @calloc({s} 1, {s} {d})
                \\  %stack = call ptr @malloc(i64 65536)
                \\  %top0 = getelementptr i8, ptr %stack, i64 65536
                \\  %topi = ptrtoint ptr %top0 to i64
                \\  %entryi = ptrtoint ptr @klang_ctx_entry to i64
                \\  %jobi = ptrtoint ptr %job to i64
                \\  %trampi = ptrtoint ptr @klang.runtime.job_entry to i64
                \\
                \\
            , .{ ci, ci, ctx_bytes });
            try self.appendCtxInitIR(&f);
            try f.appendSlice(alloc,
                \\  %cp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 0
                \\  store ptr %ctx, ptr %cp
                \\  ret void
                \\}
                \\
                \\
            );
        } else {
            try f.appendSlice(alloc,
                \\define void @klang.runtime.job_prepare(ptr %job) {
                \\entry:
                \\  %ctx = call ptr @calloc(i64 1, i64 1024)
                \\  %stack = call ptr @malloc(i64 65536)
                \\  %ssp = getelementptr i8, ptr %ctx, i64 16
                \\  store ptr %stack, ptr %ssp
                \\  %sflags = getelementptr i8, ptr %ctx, i64 24
                \\  store i32 0, ptr %sflags
                \\  %ssize = getelementptr i8, ptr %ctx, i64 32
                \\  store i64 65536, ptr %ssize
                \\  %grc2 = call i32 @getcontext(ptr %ctx)
                \\  %jobi = ptrtoint ptr %job to i64
                \\  %lo = trunc i64 %jobi to i32
                \\  %hi64 = lshr i64 %jobi, 32
                \\  %hi = trunc i64 %hi64 to i32
                \\  call void (ptr, ptr, i32, ...) @makecontext(ptr %ctx, ptr @klang.runtime.job_entry, i32 2, i32 %lo, i32 %hi)
                \\  %cp = getelementptr %klang.runtime.job, ptr %job, i32 0, i32 0
                \\  store ptr %ctx, ptr %cp
                \\  ret void
                \\}
                \\
                \\
            );
        }
        try self.funcs.appendSlice(alloc, f.items);
    }

    fn appendCtxInitIR(self: *Gen, f: *std.ArrayList(u8)) !void {
        const alloc = self.allocator;
        if (self.runtime_asm == 2 or self.runtime_asm == 7) {
            try f.appendSlice(alloc,
                \\  %sp_ptr = getelementptr i8, ptr %ctx, i64 96
                \\  store i64 %topi, ptr %sp_ptr
                \\  %x30_ptr = getelementptr i8, ptr %ctx, i64 88
                \\  store i64 %entryi, ptr %x30_ptr
                \\  %x19_ptr = getelementptr i8, ptr %ctx, i64 0
                \\  store i64 %jobi, ptr %x19_ptr
                \\  %x20_ptr = getelementptr i8, ptr %ctx, i64 8
                \\  store i64 %trampi, ptr %x20_ptr
                \\
                \\
            );
        } else if (self.runtime_asm == 3) {
            try f.appendSlice(alloc,
                \\  %sp_ptr = getelementptr i8, ptr %ctx, i64 104
                \\  store i64 %topi, ptr %sp_ptr
                \\  %ra_ptr = getelementptr i8, ptr %ctx, i64 96
                \\  store i64 %entryi, ptr %ra_ptr
                \\  %s0_ptr = getelementptr i8, ptr %ctx, i64 0
                \\  store i64 %jobi, ptr %s0_ptr
                \\  %s1_ptr = getelementptr i8, ptr %ctx, i64 8
                \\  store i64 %trampi, ptr %s1_ptr
                \\
                \\
            );
        } else if (self.runtime_asm == 4) {
            try f.appendSlice(alloc,
                \\  %spi = and i64 %topi, -16
                \\  %esp_ptr = getelementptr i8, ptr %ctx, i64 32
                \\  store i64 %spi, ptr %esp_ptr
                \\  %eip_ptr = getelementptr i8, ptr %ctx, i64 40
                \\  store i64 %entryi, ptr %eip_ptr
                \\  %esi_ptr = getelementptr i8, ptr %ctx, i64 8
                \\  store i64 %jobi, ptr %esi_ptr
                \\  %edi_ptr = getelementptr i8, ptr %ctx, i64 16
                \\  store i64 %trampi, ptr %edi_ptr
                \\
                \\
            );
        } else if (self.runtime_asm == 5) {
            try f.appendSlice(alloc,
                \\  %spi = and i64 %topi, -8
                \\  %sp_ptr = getelementptr i8, ptr %ctx, i64 64
                \\  store i64 %spi, ptr %sp_ptr
                \\  %lr_ptr = getelementptr i8, ptr %ctx, i64 72
                \\  store i64 %entryi, ptr %lr_ptr
                \\  %r4_ptr = getelementptr i8, ptr %ctx, i64 0
                \\  store i64 %jobi, ptr %r4_ptr
                \\  %r5_ptr = getelementptr i8, ptr %ctx, i64 8
                \\  store i64 %trampi, ptr %r5_ptr
                \\
                \\
            );
        } else {
            try f.appendSlice(alloc,
                \\  %rsp_ptr = getelementptr i8, ptr %ctx, i64 48
                \\  store i64 %topi, ptr %rsp_ptr
                \\  %rip_ptr = getelementptr i8, ptr %ctx, i64 56
                \\  store i64 %entryi, ptr %rip_ptr
                \\  %r12_ptr = getelementptr i8, ptr %ctx, i64 16
                \\  store i64 %jobi, ptr %r12_ptr
                \\  %r13_ptr = getelementptr i8, ptr %ctx, i64 24
                \\  store i64 %trampi, ptr %r13_ptr
                \\
                \\
            );
        }
    }

    fn emitAsyncTrampCellSuffix(self: *Gen, tr: *std.ArrayList(u8), cell_reg: []const u8, state_reg: []const u8) !void {
        try tr.print(self.allocator,
            \\  %mptr = getelementptr i8, ptr {s}, i64 0
            \\  %lrc = call i32 @pthread_mutex_lock(ptr %mptr)
            \\  %cellp = getelementptr i8, ptr {s}, i64 160
            \\  store ptr {s}, ptr %cellp
            \\  %donep = getelementptr i8, ptr {s}, i64 144
            \\  store i32 1, ptr %donep
            \\  %condp = getelementptr i8, ptr {s}, i64 64
            \\  %src = call i32 @pthread_cond_signal(ptr %condp)
            \\  %urc = call i32 @pthread_mutex_unlock(ptr %mptr)
            \\  ret ptr null
            \\}}
            \\
            \\
        , .{ state_reg, state_reg, cell_reg, state_reg, state_reg });
    }

    fn pthreadType(self: *Gen) []const u8 {
        return if (self.ptr_bits == 32) "i32" else "i64";
    }

    fn tidFromPthread(self: *Gen, val: []const u8) ![]const u8 {
        if (self.ptr_bits == 32) {
            const z = try self.newTemp();
            try self.emit("  {s} = zext i32 {s} to i64\n", .{ z, val });
            return z;
        }
        return val;
    }

    fn tidToPthread(self: *Gen, val: []const u8) ![]const u8 {
        if (self.ptr_bits == 32) {
            const t = try self.newTemp();
            try self.emit("  {s} = trunc i64 {s} to i32\n", .{ t, val });
            return t;
        }
        return val;
    }

    fn emitAsyncStateInit(self: *Gen) ![]const u8 {
        const state = try self.newTemp();
        try self.emitCalloc(state, 1, 256);
        const mptr = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, state });
        const mrc = try self.newTemp();
        try self.emit("  {s} = call i32 @pthread_mutex_init(ptr {s}, ptr null)\n", .{ mrc, mptr });
        const condp = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, state });
        const crc = try self.newTemp();
        try self.emit("  {s} = call i32 @pthread_cond_init(ptr {s}, ptr null)\n", .{ crc, condp });
        return state;
    }

    fn emitAsyncSpawn(self: *Gen, state: []const u8, tramp_name: []const u8, ctx: []const u8, elem_lt: []const u8) !void {
        const rc = try self.newTemp();
        try self.emit("  {s} = call i32 @klang.runtime.submit(ptr @{s}, ptr {s})\n", .{ rc, tramp_name, ctx });
        const spawned = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ spawned, rc });
        const ok_lbl = try self.newLabel();
        const fail_lbl = try self.newLabel();
        const merge_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ spawned, ok_lbl, fail_lbl });
        self.startBlock(ok_lbl);
        try self.emit("  br label %{s}\n", .{merge_lbl});
        self.startBlock(fail_lbl);
        try self.emit("  call void @free(ptr {s})\n", .{ctx});
        const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
        const fsize = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ fsize, cell_lt });
        const fbytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ fbytes, fsize });
        const fcell = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ fcell, fbytes });
        const fc0 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fc0, cell_lt, fcell });
        try self.emit("  store i8 1, ptr {s}\n", .{fc0});
        const fc1 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ fc1, cell_lt, fcell });
        try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, fc1 });
        const fcellp = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ fcellp, state });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ fcell, fcellp });
        const fdonep = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ fdonep, state });
        try self.emit("  store i32 1, ptr {s}\n", .{fdonep});
        try self.emit("  br label %{s}\n", .{merge_lbl});
        self.startBlock(merge_lbl);
    }

    fn emitAsyncFutureFromState(self: *Gen, result_ty: Type, elem_lt: []const u8, state: []const u8) !Val {
        const future_lt = try self.llvmTypeAlloc(result_ty);
        const future_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
        const fptr = try self.newAlloca(future_lt);
        const ff0 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ff0, future_struct_lt, fptr });
        try self.emit("  store ptr null, ptr {s}\n", .{ff0});
        const ff1 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ff1, future_struct_lt, fptr });
        try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, ff1 });
        const ff2 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ ff2, future_struct_lt, fptr });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ state, ff2 });
        const out = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, future_lt, fptr });
        return .{ .repr = out, .ty = result_ty };
    }

    fn genAsyncMap(self: *Gen, expr: *const ast.Expr, args: []const *ast.Expr, out_elem: Type) anyerror!Val {
        self.uses_async = true;
        const recv_val = try self.genExpr(args[0]);
        const recv_ty = self.checked.exprType(args[0]);
        const recv_lt = try self.llvmTypeAlloc(recv_ty);
        const in_elem = recv_ty.struct_t.fields[1].ty.*;
        const in_lt = try self.llvmTypeAlloc(in_elem);
        const out_lt = try self.llvmTypeAlloc(out_elem);
        const fv = try self.genExpr(args[1]);
        const state = try self.emitAsyncStateInit();
        const ctx_lt = try std.fmt.allocPrint(self.allocator, "{{ %klang.fn, {s}, ptr }}", .{recv_lt});
        const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.async.tramp.{d}", .{self.next_tramp_id});
        self.next_tramp_id += 1;
        var tr: std.ArrayList(u8) = .empty;
        try tr.print(self.allocator, "define ptr @{s}(ptr %ctx) {{\nentry:\n", .{tramp_name});
        try tr.print(self.allocator, "  %fnp = getelementptr {s}, ptr %ctx, i32 0, i32 0\n", .{ctx_lt});
        try tr.appendSlice(self.allocator, "  %fnv = load %klang.fn, ptr %fnp\n");
        try tr.appendSlice(self.allocator, "  %fn = extractvalue %klang.fn %fnv, 0\n");
        try tr.appendSlice(self.allocator, "  %env = extractvalue %klang.fn %fnv, 1\n");
        try tr.print(self.allocator, "  %futp = getelementptr {s}, ptr %ctx, i32 0, i32 1\n", .{ctx_lt});
        try tr.print(self.allocator, "  %fut = load {s}, ptr %futp\n", .{recv_lt});
        try tr.print(self.allocator, "  %stp = getelementptr {s}, ptr %ctx, i32 0, i32 2\n", .{ctx_lt});
        try tr.appendSlice(self.allocator, "  %state = load ptr, ptr %stp\n");
        try tr.appendSlice(self.allocator, "  call void @free(ptr %ctx)\n");
        try tr.print(self.allocator, "  %cf = extractvalue {s} %fut, 0\n", .{recv_lt});
        try tr.print(self.allocator, "  %sf = extractvalue {s} %fut, 2\n", .{recv_lt});
        try tr.appendSlice(self.allocator, "  %cell = call ptr @klang.async.resolve(ptr %cf, ptr %sf)\n");
        const in_cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{in_lt});
        try tr.print(self.allocator, "  %c0 = getelementptr {s}, ptr %cell, i32 0, i32 0\n", .{in_cell_lt});
        try tr.appendSlice(self.allocator, "  %tag = load i8, ptr %c0\n");
        try tr.print(self.allocator, "  %c1 = getelementptr {s}, ptr %cell, i32 0, i32 1\n", .{in_cell_lt});
        try tr.print(self.allocator, "  %val = load {s}, ptr %c1\n", .{in_lt});
        const out_cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{out_lt});
        try tr.print(self.allocator, "  %sizep = getelementptr {s}, ptr null, i64 1\n", .{out_cell_lt});
        try tr.appendSlice(self.allocator, "  %bytes = ptrtoint ptr %sizep to i64\n");
        try tr.appendSlice(self.allocator, "  %newcell = call ptr @malloc(i64 %bytes)\n");
        try tr.appendSlice(self.allocator, "  %isok = icmp eq i8 %tag, 0\n");
        try tr.appendSlice(self.allocator, "  br i1 %isok, label %ok, label %err\nok:\n");
        try tr.print(self.allocator, "  %mapped = call {s} %fn(ptr %env, {s} %val)\n", .{ out_lt, in_lt });
        try tr.print(self.allocator, "  %nf0 = getelementptr {s}, ptr %newcell, i32 0, i32 0\n", .{out_cell_lt});
        try tr.appendSlice(self.allocator, "  store i8 0, ptr %nf0\n");
        try tr.print(self.allocator, "  %nf1 = getelementptr {s}, ptr %newcell, i32 0, i32 1\n", .{out_cell_lt});
        try tr.print(self.allocator, "  store {s} %mapped, ptr %nf1\n", .{out_lt});
        try tr.appendSlice(self.allocator, "  br label %done\nerr:\n");
        try tr.print(self.allocator, "  %ef0 = getelementptr {s}, ptr %newcell, i32 0, i32 0\n", .{out_cell_lt});
        try tr.appendSlice(self.allocator, "  store i8 1, ptr %ef0\n");
        try tr.print(self.allocator, "  %ef1 = getelementptr {s}, ptr %newcell, i32 0, i32 1\n", .{out_cell_lt});
        try tr.print(self.allocator, "  store {s} zeroinitializer, ptr %ef1\n", .{out_lt});
        try tr.appendSlice(self.allocator, "  br label %done\ndone:\n");
        try self.emitAsyncTrampCellSuffix(&tr, "%newcell", "%state");
        try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));
        const size_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, ctx_lt });
        const bytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
        const ctx = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ ctx, bytes });
        const fp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fp, ctx_lt, ctx });
        try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fv.repr, fp });
        const futp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ futp, ctx_lt, ctx });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ recv_lt, recv_val.repr, futp });
        const stp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ stp, ctx_lt, ctx });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ state, stp });
        try self.emitAsyncSpawn(state, tramp_name, ctx, out_lt);
        const result_ty = self.checked.exprType(expr);
        return try self.emitAsyncFutureFromState(result_ty, out_lt, state);
    }

    fn genAsyncAndThen(self: *Gen, expr: *const ast.Expr, args: []const *ast.Expr, out_elem: Type) anyerror!Val {
        self.uses_async = true;
        const recv_val = try self.genExpr(args[0]);
        const recv_ty = self.checked.exprType(args[0]);
        const recv_lt = try self.llvmTypeAlloc(recv_ty);
        const in_elem = recv_ty.struct_t.fields[1].ty.*;
        const in_lt = try self.llvmTypeAlloc(in_elem);
        const out_lt = try self.llvmTypeAlloc(out_elem);
        const fv = try self.genExpr(args[1]);
        const f_ret_lt = try self.llvmTypeAlloc(self.checked.exprType(args[1]).func_t.ret);
        const state = try self.emitAsyncStateInit();
        const ctx_lt = try std.fmt.allocPrint(self.allocator, "{{ %klang.fn, {s}, ptr }}", .{recv_lt});
        const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.async.tramp.{d}", .{self.next_tramp_id});
        self.next_tramp_id += 1;
        var tr: std.ArrayList(u8) = .empty;
        try tr.print(self.allocator, "define ptr @{s}(ptr %ctx) {{\nentry:\n", .{tramp_name});
        try tr.print(self.allocator, "  %fnp = getelementptr {s}, ptr %ctx, i32 0, i32 0\n", .{ctx_lt});
        try tr.appendSlice(self.allocator, "  %fnv = load %klang.fn, ptr %fnp\n");
        try tr.appendSlice(self.allocator, "  %fn = extractvalue %klang.fn %fnv, 0\n");
        try tr.appendSlice(self.allocator, "  %env = extractvalue %klang.fn %fnv, 1\n");
        try tr.print(self.allocator, "  %futp = getelementptr {s}, ptr %ctx, i32 0, i32 1\n", .{ctx_lt});
        try tr.print(self.allocator, "  %fut = load {s}, ptr %futp\n", .{recv_lt});
        try tr.print(self.allocator, "  %stp = getelementptr {s}, ptr %ctx, i32 0, i32 2\n", .{ctx_lt});
        try tr.appendSlice(self.allocator, "  %state = load ptr, ptr %stp\n");
        try tr.appendSlice(self.allocator, "  call void @free(ptr %ctx)\n");
        try tr.appendSlice(self.allocator, "  %cell_slot = alloca ptr\n");
        try tr.print(self.allocator, "  %cf = extractvalue {s} %fut, 0\n", .{recv_lt});
        try tr.print(self.allocator, "  %sf = extractvalue {s} %fut, 2\n", .{recv_lt});
        try tr.appendSlice(self.allocator, "  %cell = call ptr @klang.async.resolve(ptr %cf, ptr %sf)\n");
        const in_cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{in_lt});
        try tr.print(self.allocator, "  %c0 = getelementptr {s}, ptr %cell, i32 0, i32 0\n", .{in_cell_lt});
        try tr.appendSlice(self.allocator, "  %tag = load i8, ptr %c0\n");
        try tr.print(self.allocator, "  %c1 = getelementptr {s}, ptr %cell, i32 0, i32 1\n", .{in_cell_lt});
        try tr.print(self.allocator, "  %val = load {s}, ptr %c1\n", .{in_lt});
        try tr.appendSlice(self.allocator, "  %isok = icmp eq i8 %tag, 0\n");
        try tr.appendSlice(self.allocator, "  br i1 %isok, label %ok, label %err\nok:\n");
        try tr.print(self.allocator, "  %inner = call {s} %fn(ptr %env, {s} %val)\n", .{ f_ret_lt, in_lt });
        try tr.print(self.allocator, "  %ic = extractvalue {s} %inner, 0\n", .{f_ret_lt});
        try tr.print(self.allocator, "  %is2 = extractvalue {s} %inner, 2\n", .{f_ret_lt});
        try tr.appendSlice(self.allocator, "  %icell = call ptr @klang.async.resolve(ptr %ic, ptr %is2)\n");
        try tr.appendSlice(self.allocator, "  store ptr %icell, ptr %cell_slot\n  br label %done\nerr:\n");
        const out_cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{out_lt});
        try tr.print(self.allocator, "  %sizep = getelementptr {s}, ptr null, i64 1\n", .{out_cell_lt});
        try tr.appendSlice(self.allocator, "  %bytes = ptrtoint ptr %sizep to i64\n");
        try tr.appendSlice(self.allocator, "  %ecell = call ptr @malloc(i64 %bytes)\n");
        try tr.print(self.allocator, "  %ef0 = getelementptr {s}, ptr %ecell, i32 0, i32 0\n", .{out_cell_lt});
        try tr.appendSlice(self.allocator, "  store i8 1, ptr %ef0\n");
        try tr.print(self.allocator, "  %ef1 = getelementptr {s}, ptr %ecell, i32 0, i32 1\n", .{out_cell_lt});
        try tr.print(self.allocator, "  store {s} zeroinitializer, ptr %ef1\n", .{out_lt});
        try tr.appendSlice(self.allocator, "  store ptr %ecell, ptr %cell_slot\n  br label %done\ndone:\n");
        try tr.appendSlice(self.allocator, "  %outcell = load ptr, ptr %cell_slot\n");
        try self.emitAsyncTrampCellSuffix(&tr, "%outcell", "%state");
        try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));
        const size_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, ctx_lt });
        const bytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
        const ctx = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ ctx, bytes });
        const fp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fp, ctx_lt, ctx });
        try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fv.repr, fp });
        const futp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ futp, ctx_lt, ctx });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ recv_lt, recv_val.repr, futp });
        const stp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ stp, ctx_lt, ctx });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ state, stp });
        try self.emitAsyncSpawn(state, tramp_name, ctx, out_lt);
        const result_ty = self.checked.exprType(expr);
        return try self.emitAsyncFutureFromState(result_ty, out_lt, state);
    }

    fn genAsyncJoin(self: *Gen, expr: *const ast.Expr, args: []const *ast.Expr, tuple_ty: Type) anyerror!Val {
        self.uses_async = true;
        const e1 = self.checked.exprType(args[0]).struct_t.fields[1].ty.*;
        const e2 = self.checked.exprType(args[1]).struct_t.fields[1].ty.*;
        const e1lt = try self.llvmTypeAlloc(e1);
        const e2lt = try self.llvmTypeAlloc(e2);
        const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
        const recv1 = try self.genExpr(args[0]);
        const recv1_lt = try self.llvmTypeAlloc(self.checked.exprType(args[0]));
        const recv2 = try self.genExpr(args[1]);
        const recv2_lt = try self.llvmTypeAlloc(self.checked.exprType(args[1]));
        const state = try self.emitAsyncStateInit();
        const ctx_lt = try std.fmt.allocPrint(self.allocator, "{{ {s}, {s}, ptr }}", .{ recv1_lt, recv2_lt });
        const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.async.tramp.{d}", .{self.next_tramp_id});
        self.next_tramp_id += 1;
        var tr: std.ArrayList(u8) = .empty;
        try tr.print(self.allocator, "define ptr @{s}(ptr %ctx) {{\nentry:\n", .{tramp_name});
        try tr.print(self.allocator, "  %f1p = getelementptr {s}, ptr %ctx, i32 0, i32 0\n", .{ctx_lt});
        try tr.print(self.allocator, "  %f1 = load {s}, ptr %f1p\n", .{recv1_lt});
        try tr.print(self.allocator, "  %f2p = getelementptr {s}, ptr %ctx, i32 0, i32 1\n", .{ctx_lt});
        try tr.print(self.allocator, "  %f2 = load {s}, ptr %f2p\n", .{recv2_lt});
        try tr.print(self.allocator, "  %stp = getelementptr {s}, ptr %ctx, i32 0, i32 2\n", .{ctx_lt});
        try tr.appendSlice(self.allocator, "  %state = load ptr, ptr %stp\n");
        try tr.appendSlice(self.allocator, "  call void @free(ptr %ctx)\n");
        const c1lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{e1lt});
        const c2lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{e2lt});
        try tr.print(self.allocator, "  %c1f = extractvalue {s} %f1, 0\n", .{recv1_lt});
        try tr.print(self.allocator, "  %s1f = extractvalue {s} %f1, 2\n", .{recv1_lt});
        try tr.appendSlice(self.allocator, "  %cell1 = call ptr @klang.async.resolve(ptr %c1f, ptr %s1f)\n");
        try tr.print(self.allocator, "  %c1t = getelementptr {s}, ptr %cell1, i32 0, i32 0\n", .{c1lt});
        try tr.appendSlice(self.allocator, "  %tag1 = load i8, ptr %c1t\n");
        try tr.print(self.allocator, "  %c1v = getelementptr {s}, ptr %cell1, i32 0, i32 1\n", .{c1lt});
        try tr.print(self.allocator, "  %val1 = load {s}, ptr %c1v\n", .{e1lt});
        try tr.print(self.allocator, "  %c2f = extractvalue {s} %f2, 0\n", .{recv2_lt});
        try tr.print(self.allocator, "  %s2f = extractvalue {s} %f2, 2\n", .{recv2_lt});
        try tr.appendSlice(self.allocator, "  %cell2 = call ptr @klang.async.resolve(ptr %c2f, ptr %s2f)\n");
        try tr.print(self.allocator, "  %c2t = getelementptr {s}, ptr %cell2, i32 0, i32 0\n", .{c2lt});
        try tr.appendSlice(self.allocator, "  %tag2 = load i8, ptr %c2t\n");
        try tr.print(self.allocator, "  %c2v = getelementptr {s}, ptr %cell2, i32 0, i32 1\n", .{c2lt});
        try tr.print(self.allocator, "  %val2 = load {s}, ptr %c2v\n", .{e2lt});
        try tr.appendSlice(self.allocator, "  %ok1 = icmp eq i8 %tag1, 0\n  %ok2 = icmp eq i8 %tag2, 0\n  %both = and i1 %ok1, %ok2\n");
        try tr.appendSlice(self.allocator, "  %res_slot = alloca ptr\n  br i1 %both, label %ok, label %err\nok:\n");
        const tcell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{tuple_lt});
        try tr.print(self.allocator, "  %sizep = getelementptr {s}, ptr null, i64 1\n", .{tcell_lt});
        try tr.appendSlice(self.allocator, "  %bytes = ptrtoint ptr %sizep to i64\n  %tcell = call ptr @malloc(i64 %bytes)\n");
        try tr.print(self.allocator, "  %tf0 = getelementptr {s}, ptr %tcell, i32 0, i32 0\n", .{tcell_lt});
        try tr.appendSlice(self.allocator, "  store i8 0, ptr %tf0\n");
        try tr.print(self.allocator, "  %tup0 = insertvalue {s} zeroinitializer, {s} %val1, 0\n", .{ tuple_lt, e1lt });
        try tr.print(self.allocator, "  %tup1 = insertvalue {s} %tup0, {s} %val2, 1\n", .{ tuple_lt, e2lt });
        try tr.print(self.allocator, "  %tf1 = getelementptr {s}, ptr %tcell, i32 0, i32 1\n", .{tcell_lt});
        try tr.print(self.allocator, "  store {s} %tup1, ptr %tf1\n", .{tuple_lt});
        try tr.appendSlice(self.allocator, "  store ptr %tcell, ptr %res_slot\n  br label %done\nerr:\n");
        try tr.print(self.allocator, "  %sizep2 = getelementptr {s}, ptr null, i64 1\n", .{tcell_lt});
        try tr.appendSlice(self.allocator, "  %bytes2 = ptrtoint ptr %sizep2 to i64\n  %ecell = call ptr @malloc(i64 %bytes2)\n");
        try tr.print(self.allocator, "  %ef0 = getelementptr {s}, ptr %ecell, i32 0, i32 0\n", .{tcell_lt});
        try tr.appendSlice(self.allocator, "  store i8 1, ptr %ef0\n");
        try tr.print(self.allocator, "  %ef1 = getelementptr {s}, ptr %ecell, i32 0, i32 1\n", .{tcell_lt});
        try tr.print(self.allocator, "  store {s} zeroinitializer, ptr %ef1\n", .{tuple_lt});
        try tr.appendSlice(self.allocator, "  store ptr %ecell, ptr %res_slot\n  br label %done\ndone:\n");
        try tr.appendSlice(self.allocator, "  %cell = load ptr, ptr %res_slot\n");
        try self.emitAsyncTrampCellSuffix(&tr, "%cell", "%state");
        try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));
        const size_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, ctx_lt });
        const bytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
        const ctx = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ ctx, bytes });
        const p1 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ p1, ctx_lt, ctx });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ recv1_lt, recv1.repr, p1 });
        const p2 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ p2, ctx_lt, ctx });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ recv2_lt, recv2.repr, p2 });
        const stp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ stp, ctx_lt, ctx });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ state, stp });
        try self.emitAsyncSpawn(state, tramp_name, ctx, tuple_lt);
        const result_ty = self.checked.exprType(expr);
        return try self.emitAsyncFutureFromState(result_ty, tuple_lt, state);
    }

    fn genAsyncRace(self: *Gen, expr: *const ast.Expr, args: []const *ast.Expr, elem: Type) anyerror!Val {
        self.uses_async = true;
        const elem_lt = try self.llvmTypeAlloc(elem);
        const recv1 = try self.genExpr(args[0]);
        const recv1_lt = try self.llvmTypeAlloc(self.checked.exprType(args[0]));
        const recv2 = try self.genExpr(args[1]);
        const recv2_lt = try self.llvmTypeAlloc(self.checked.exprType(args[1]));
        const state = try self.emitAsyncStateInit();
        const ctx_lt = try std.fmt.allocPrint(self.allocator, "{{ {s}, {s}, ptr }}", .{ recv1_lt, recv2_lt });
        const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.async.tramp.{d}", .{self.next_tramp_id});
        self.next_tramp_id += 1;
        var tr: std.ArrayList(u8) = .empty;
        try tr.print(self.allocator, "define ptr @{s}(ptr %ctx) {{\nentry:\n", .{tramp_name});
        try tr.print(self.allocator, "  %f1p = getelementptr {s}, ptr %ctx, i32 0, i32 0\n", .{ctx_lt});
        try tr.print(self.allocator, "  %f1 = load {s}, ptr %f1p\n", .{recv1_lt});
        try tr.print(self.allocator, "  %f2p = getelementptr {s}, ptr %ctx, i32 0, i32 1\n", .{ctx_lt});
        try tr.print(self.allocator, "  %f2 = load {s}, ptr %f2p\n", .{recv2_lt});
        try tr.print(self.allocator, "  %stp = getelementptr {s}, ptr %ctx, i32 0, i32 2\n", .{ctx_lt});
        try tr.appendSlice(self.allocator, "  %state = load ptr, ptr %stp\n");
        try tr.appendSlice(self.allocator, "  call void @free(ptr %ctx)\n");
        const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
        try tr.print(self.allocator, "  %c1f = extractvalue {s} %f1, 0\n", .{recv1_lt});
        try tr.print(self.allocator, "  %s1f = extractvalue {s} %f1, 2\n", .{recv1_lt});
        try tr.appendSlice(self.allocator, "  %cell1 = call ptr @klang.async.resolve(ptr %c1f, ptr %s1f)\n");
        try tr.print(self.allocator, "  %c1t = getelementptr {s}, ptr %cell1, i32 0, i32 0\n", .{cell_lt});
        try tr.appendSlice(self.allocator, "  %tag1 = load i8, ptr %c1t\n");
        try tr.print(self.allocator, "  %c1v = getelementptr {s}, ptr %cell1, i32 0, i32 1\n", .{cell_lt});
        try tr.print(self.allocator, "  %val1 = load {s}, ptr %c1v\n", .{elem_lt});
        try tr.print(self.allocator, "  %c2f = extractvalue {s} %f2, 0\n", .{recv2_lt});
        try tr.print(self.allocator, "  %s2f = extractvalue {s} %f2, 2\n", .{recv2_lt});
        try tr.appendSlice(self.allocator, "  %cell2 = call ptr @klang.async.resolve(ptr %c2f, ptr %s2f)\n");
        try tr.print(self.allocator, "  %c2t = getelementptr {s}, ptr %cell2, i32 0, i32 0\n", .{cell_lt});
        try tr.appendSlice(self.allocator, "  %tag2 = load i8, ptr %c2t\n");
        try tr.print(self.allocator, "  %c2v = getelementptr {s}, ptr %cell2, i32 0, i32 1\n", .{cell_lt});
        try tr.print(self.allocator, "  %val2 = load {s}, ptr %c2v\n", .{elem_lt});
        try tr.appendSlice(self.allocator, "  %ok1 = icmp eq i8 %tag1, 0\n  %ok2 = icmp eq i8 %tag2, 0\n");
        try tr.appendSlice(self.allocator, "  %tag_b = select i1 %ok2, i8 0, i8 1\n  %tag_f = select i1 %ok1, i8 0, i8 %tag_b\n");
        try tr.print(self.allocator, "  %pay_f = select i1 %ok1, {s} %val1, {s} %val2\n", .{ elem_lt, elem_lt });
        try tr.print(self.allocator, "  %sizep = getelementptr {s}, ptr null, i64 1\n", .{cell_lt});
        try tr.appendSlice(self.allocator, "  %bytes = ptrtoint ptr %sizep to i64\n  %cell = call ptr @malloc(i64 %bytes)\n");
        try tr.print(self.allocator, "  %f0 = getelementptr {s}, ptr %cell, i32 0, i32 0\n", .{cell_lt});
        try tr.appendSlice(self.allocator, "  store i8 %tag_f, ptr %f0\n");
        try tr.print(self.allocator, "  %f1v = getelementptr {s}, ptr %cell, i32 0, i32 1\n", .{cell_lt});
        try tr.print(self.allocator, "  store {s} %pay_f, ptr %f1v\n", .{elem_lt});
        try self.emitAsyncTrampCellSuffix(&tr, "%cell", "%state");
        try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));
        const size_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, ctx_lt });
        const bytes = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
        const ctx = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ ctx, bytes });
        const p1 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ p1, ctx_lt, ctx });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ recv1_lt, recv1.repr, p1 });
        const p2 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ p2, ctx_lt, ctx });
        try self.emit("  store {s} {s}, ptr {s}\n", .{ recv2_lt, recv2.repr, p2 });
        const stp = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ stp, ctx_lt, ctx });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ state, stp });
        try self.emitAsyncSpawn(state, tramp_name, ctx, elem_lt);
        const result_ty = self.checked.exprType(expr);
        return try self.emitAsyncFutureFromState(result_ty, elem_lt, state);
    }

    fn genExpr(self: *Gen, expr: *const ast.Expr) anyerror!Val {
        try self.markDebugLoc(expr.loc);
        switch (expr.kind) {
            .int_lit => |raw| {
                const ty = self.checked.exprType(expr);
                const value = try lexer.parseIntLiteral(raw);
                const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{value});
                return .{ .repr = repr, .ty = ty };
            },
            .float_lit => |raw| {
                const ty = self.checked.exprType(expr);
                var repr = try self.floatConstRepr(raw);
                if (ty == .float and ty.float.bits == 128) {
                    var buf: std.ArrayList(u8) = .empty;
                    for (raw) |c| {
                        if (c != '_') try buf.append(self.allocator, c);
                    }
                    const stripped = try buf.toOwnedSlice(self.allocator);
                    const v = try std.fmt.parseFloat(f128, stripped);
                    const bits: u128 = @bitCast(v);
                    const lo: u64 = @truncate(bits);
                    const hi: u64 = @truncate(bits >> 64);
                    repr = try std.fmt.allocPrint(self.allocator, "0xL{x:0>16}{x:0>16}", .{ lo, hi });
                }
                return .{ .repr = repr, .ty = ty };
            },
            .bool_lit => |v| {
                return .{ .repr = if (v) "1" else "0", .ty = .bool_t };
            },
            .comptime_const => |c| {
                const ty = self.checked.exprType(expr);
                return self.comptimeConstVal(c.text, ty);
            },
            .comptime_expr => {
                const ty = self.checked.exprType(expr);
                const text = self.checked.comptime_values.get(expr) orelse unreachable;
                return self.comptimeConstVal(text, ty);
            },
            .string_lit => |raw| {
                const decoded = try lexer.decodeString(self.allocator, raw);
                const id = self.str_counter;
                self.str_counter += 1;
                const gname = try std.fmt.allocPrint(self.allocator, "@.str.{d}", .{id});
                try self.emitGlobal("{s} = private unnamed_addr constant [{d} x i8] c\"", .{ gname, decoded.len + 1 });
                try appendIrBytes(self.allocator, &self.globals, decoded);
                try self.globals.appendSlice(self.allocator, "\\00\", align 1\n");
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {{ ptr null, i64 0 }}, ptr {s}, 0\n", .{ t1, gname });
                const t2 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {s}, i64 {d}, 1\n", .{ t2, t1, decoded.len });
                return .{ .repr = t2, .ty = .str };
            },
            .ident => |name| {
                if (self.lookupVar(name)) |slot| {
                    if (slot.init_fn) |init_fn| {
                        try self.emit("  call void {s}()\n", .{init_fn});
                    }
                    if (slot.ty == .void) return .{ .repr = "", .ty = .void };
                    const lt = try self.llvmTypeAlloc(slot.ty);
                    const t = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, lt, slot.alloca });
                    return .{ .repr = t, .ty = slot.ty };
                }
                if (self.checked.lookupFunc(name)) |f| {
                    if (!f.is_method) {
                        const target = if (f.is_extern)
                            try std.fmt.allocPrint(self.allocator, "klang.extern_wrap.{s}", .{f.symbol})
                        else
                            f.symbol;
                        const t0 = try self.newTemp();
                        try self.emit("  {s} = insertvalue %klang.fn zeroinitializer, ptr @{s}, 0\n", .{ t0, target });
                        const t1 = try self.newTemp();
                        try self.emit("  {s} = insertvalue %klang.fn {s}, ptr null, 1\n", .{ t1, t0 });
                        return .{ .repr = t1, .ty = self.checked.exprType(expr) };
                    }
                }
                unreachable;
            },
            .undefined_lit => {
                return .{ .repr = "undef", .ty = self.checked.exprType(expr) };
            },
            .generic_type_value, .type_expr => unreachable,
            .enum_lit => |tag| {
                const et = self.checked.exprType(expr);
                if (et == .enum_t) {
                    for (et.enum_t.fields) |ef| {
                        if (std.mem.eql(u8, ef.name, tag)) {
                            const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{ef.value});
                            return .{ .repr = repr, .ty = et };
                        }
                    }
                    unreachable;
                }
                if (et == .union_t) {
                    const ui = et.union_t;
                    const idx = sema.unionFieldPos(ui, tag).?;
                    const union_lt = try self.llvmTypeAlloc(et);
                    const slot = try self.newAlloca(union_lt);
                    const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                    const tag_ptr = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, union_lt, slot });
                    try self.emit("  store {s} {d}, ptr {s}\n", .{ tag_lt, idx, tag_ptr });
                    const lay = try self.unionLayout(ui);
                    if (lay.has_payload) {
                        const storage = try self.unionStorageType(lay.payload_align, lay.payload_size);
                        const pptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pptr, union_lt, slot });
                        try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ storage, pptr });
                    }
                    const out = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, union_lt, slot });
                    return .{ .repr = out, .ty = et };
                }
                const id = self.checked.errorTagId(tag).?;
                const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{id});
                return .{ .repr = repr, .ty = et };
            },
            .composite => return self.genComposite(expr),
            .generic_composite => return self.genComposite(expr),
            .unary => |u| {
                switch (u.op) {
                    .addr_of => {
                        const lv = try self.genLVal(u.operand);
                        return .{ .repr = lv.ptr, .ty = self.checked.exprType(expr) };
                    },
                    .deref => {
                        const lv = try self.genLVal(expr);
                        return self.loadVal(lv);
                    },
                    .neg, .not, .bit_not => return self.genUnary(expr, u.op, u.operand),
                }
            },
            .binary => |bin| return self.genBinary(expr, bin.op, bin.lhs, bin.rhs),
            .call => |c| return self.genCall(expr, c.callee, c.args),
            .method_call => |mc| return self.genMethodCall(expr, mc.receiver, mc.name, mc.args),
            .field => |f| {
                if (std.mem.eql(u8, f.name, "page_allocator") and f.base.kind == .field) {
                    const inner = f.base.kind.field;
                    if (inner.base.kind == .ident and std.mem.eql(u8, inner.base.kind.ident, "std") and std.mem.eql(u8, inner.name, "heap")) {
                        const t0 = try self.newTemp();
                        try self.emit("  {s} = insertvalue %klang.allocator zeroinitializer, ptr null, 0\n", .{t0});
                        return .{ .repr = t0, .ty = .allocator };
                    }
                }
                if (f.base.kind == .ident and self.lookupVar(f.base.kind.ident) == null) {
                    const et = self.checked.exprType(expr);
                    if (et == .enum_t) {
                        for (et.enum_t.fields) |ef| {
                            if (std.mem.eql(u8, ef.name, f.name)) {
                                const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{ef.value});
                                return .{ .repr = repr, .ty = et };
                            }
                        }
                        unreachable;
                    }
                }
                const bt = self.checked.exprType(f.base);
                var cur = bt;
                if (cur == .pointer) cur = cur.pointer.elem.*;
                if (cur == .union_t) {
                    const ui = cur.union_t;
                    const base_ptr = if (bt == .pointer) (try self.genExpr(f.base)).repr else (try self.genAddr(f.base)).ptr;
                    const idx = sema.unionFieldPos(ui, f.name).?;
                    const fi = ui.fields[idx];
                    if (ui.is_tagged) {
                        try self.emitUnionTagCheck(ui, base_ptr, f.name);
                        if (fi.ty == null) return .{ .repr = "", .ty = .void };
                    }
                    const fty = fi.ty.?.*;
                    const flt = try self.llvmTypeAlloc(fty);
                    const fptr = if (ui.is_tagged) blk: {
                        const union_lt = try self.llvmTypeAlloc(cur);
                        const p = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ p, union_lt, base_ptr });
                        break :blk p;
                    } else base_ptr;
                    const fval = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ fval, flt, fptr });
                    return .{ .repr = fval, .ty = fty };
                }
                if (cur == .struct_t and (std.mem.startsWith(u8, cur.struct_t.name, "__klang.ArrayList_") or std.mem.startsWith(u8, cur.struct_t.name, "__klang.ArrayListUnmanaged_")) and std.mem.eql(u8, f.name, "items")) {
                    const base_ptr = if (bt == .pointer) (try self.genExpr(f.base)).repr else (try self.genAddr(f.base)).ptr;
                    const list_lt = try self.llvmTypeAlloc(cur);
                    const ptr_field = try self.listFieldPtr(list_lt, base_ptr, 0);
                    const data = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr {s}\n", .{ data, ptr_field });
                    const len_field = try self.listFieldPtr(list_lt, base_ptr, 1);
                    const len = try self.newTemp();
                    try self.emit("  {s} = load i64, ptr {s}\n", .{ len, len_field });
                    const s0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ s0, data });
                    const s1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ s1, s0, len });
                    return .{ .repr = s1, .ty = self.checked.exprType(expr) };
                }
                if (cur == .struct_t and fieldIndex(cur.struct_t, f.name) != null) {
                    const lv = try self.genLVal(expr);
                    return self.loadVal(lv);
                }
                if (std.mem.eql(u8, f.name, "len")) return self.genLen(f.base, bt);
                unreachable;
            },
            .index => |ix| {
                if (ix.index.kind == .range) return self.genSlice(expr);
                const lv = try self.genLVal(expr);
                return self.loadVal(lv);
            },
            .range => unreachable,
            .switch_expr => return self.genSwitch(expr),
            .func_lit => {
                const symbol = self.checked.func_lit_symbols.get(expr).?;
                const result_ty = self.checked.exprType(expr);
                const caps = self.checked.func_captures.get(symbol) orelse &[_]sema.Capture{};
                var env_repr: []const u8 = "null";
                var env_ty: []const u8 = "";
                if (caps.len > 0) {
                    env_ty = try std.fmt.allocPrint(self.allocator, "%klang.env.{s}", .{symbol});
                    const size_ptr = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr null, i32 1\n", .{ size_ptr, env_ty });
                    const bytes = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                    env_repr = try self.newTemp();
                    try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ env_repr, bytes });
                    for (caps, 0..) |cap, ci| {
                        const fp = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fp, env_ty, env_repr, ci });
                        const slot = self.lookupVar(cap.name).?;
                        try self.emit("  store ptr {s}, ptr {s}\n", .{ slot.alloca, fp });
                    }
                }
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.fn zeroinitializer, ptr @{s}, 0\n", .{ t0, symbol });
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.fn {s}, ptr {s}, 1\n", .{ t1, t0, env_repr });
                return .{ .repr = t1, .ty = result_ty };
            },
            .tuple_lit => {
                const ty = self.checked.exprType(expr);
                const si = ty.struct_t;
                const lt = try self.llvmTypeAlloc(ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const ptr = try self.newAlloca(lt);
                for (expr.kind.tuple_lit.elems, 0..) |el, i| {
                    const fty = si.fields[i].ty.*;
                    const val = try self.genArgVal(el, fty);
                    const flt = try self.llvmTypeAlloc(fty);
                    const fptr = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fptr, struct_lt, ptr, i });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, val.repr, fptr });
                }
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = ty };
            },
        }
    }

    fn comptimeConstVal(self: *Gen, text: []const u8, ty: Type) !Val {
        switch (ty) {
            .int => {
                if (text.len > 0 and text[0] == '-') return .{ .repr = text, .ty = ty };
                const value = try lexer.parseIntLiteral(text);
                const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{value});
                return .{ .repr = repr, .ty = ty };
            },
            .bool_t => {
                const truth = std.mem.eql(u8, text, "true") or std.mem.eql(u8, text, "1");
                return .{ .repr = if (truth) "1" else "0", .ty = ty };
            },
            .float => |ft| {
                var repr = try self.floatConstRepr(text);
                if (ft.bits == 128) {
                    const v = try std.fmt.parseFloat(f128, text);
                    const bits: u128 = @bitCast(v);
                    const lo: u64 = @truncate(bits);
                    const hi: u64 = @truncate(bits >> 64);
                    repr = try std.fmt.allocPrint(self.allocator, "0xL{x:0>16}{x:0>16}", .{ lo, hi });
                }
                return .{ .repr = repr, .ty = ty };
            },
            .str => {
                const decoded = text;
                const id = self.str_counter;
                self.str_counter += 1;
                const gname = try std.fmt.allocPrint(self.allocator, "@.str.{d}", .{id});
                try self.emitGlobal("{s} = private unnamed_addr constant [{d} x i8] c\"", .{ gname, decoded.len + 1 });
                try appendIrBytes(self.allocator, &self.globals, decoded);
                try self.globals.appendSlice(self.allocator, "\\00\", align 1\n");
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {{ ptr null, i64 0 }}, ptr {s}, 0\n", .{ t1, gname });
                const t2 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {s}, i64 {d}, 1\n", .{ t2, t1, decoded.len });
                return .{ .repr = t2, .ty = .str };
            },
            else => unreachable,
        }
    }

    fn floatConstRepr(self: *Gen, raw: []const u8) ![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (raw) |c| {
            if (c != '_') try buf.append(self.allocator, c);
        }
        const stripped = try buf.toOwnedSlice(self.allocator);
        if (std.mem.indexOfScalar(u8, stripped, '.') != null) return stripped;
        if (std.mem.indexOfAny(u8, stripped, "eE")) |ei| {
            var out: std.ArrayList(u8) = .empty;
            try out.appendSlice(self.allocator, stripped[0..ei]);
            try out.appendSlice(self.allocator, ".0");
            try out.appendSlice(self.allocator, stripped[ei..]);
            return out.toOwnedSlice(self.allocator);
        }
        return std.fmt.allocPrint(self.allocator, "{s}.0", .{stripped});
    }

    fn genLen(self: *Gen, base: *const ast.Expr, bt: Type) anyerror!Val {
        var cur = bt;
        if (cur == .pointer) cur = cur.pointer.elem.*;
        const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
        switch (cur) {
            .array => |a| {
                const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{a.len});
                return .{ .repr = repr, .ty = usize_ty };
            },
            .slice, .str => {
                const st_lt = try self.llvmTypeAlloc(cur);
                var sv: Val = undefined;
                if (bt == .pointer) {
                    const pv = try self.genExpr(base);
                    const tmp = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ tmp, st_lt, pv.repr });
                    sv = .{ .repr = tmp, .ty = cur };
                } else {
                    sv = try self.genExpr(base);
                }
                const len_t = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len_t, st_lt, sv.repr });
                return .{ .repr = len_t, .ty = usize_ty };
            },
            else => unreachable,
        }
    }

    fn genSlice(self: *Gen, expr: *const ast.Expr) anyerror!Val {
        const ix = expr.kind.index;
        const r = ix.index.kind.range;
        const result_ty = self.checked.exprType(expr);
        const bt = self.checked.exprType(ix.base);
        var cur = bt;
        if (cur == .pointer) cur = cur.pointer.elem.*;

        var data: []const u8 = undefined;
        var len_repr: []const u8 = undefined;
        var elem_ty: Type = undefined;

        switch (cur) {
            .array => |a| {
                elem_ty = a.elem.*;
                const base_ptr = if (bt == .pointer) (try self.genExpr(ix.base)).repr else (try self.genAddr(ix.base)).ptr;
                const arr_lt = try self.llvmTypeAlloc(cur);
                data = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ data, arr_lt, base_ptr });
                len_repr = try std.fmt.allocPrint(self.allocator, "{d}", .{a.len});
            },
            .slice, .str => {
                elem_ty = switch (cur) {
                    .slice => |s| s.elem.*,
                    .str => .{ .int = .{ .signed = false, .bits = 8 } },
                    else => unreachable,
                };
                const st_lt = try self.llvmTypeAlloc(cur);
                var sv: Val = undefined;
                if (bt == .pointer) {
                    const pv = try self.genExpr(ix.base);
                    const tmp = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ tmp, st_lt, pv.repr });
                    sv = .{ .repr = tmp, .ty = cur };
                } else {
                    sv = try self.genExpr(ix.base);
                }
                data = try self.newTemp();
                len_repr = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, st_lt, sv.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len_repr, st_lt, sv.repr });
            },
            else => unreachable,
        }

        const start_repr: []const u8 = if (r.start) |s| try self.genIndexI64(s) else "0";
        const end_repr: []const u8 = if (r.end) |e| try self.genIndexI64(e) else len_repr;
        const start_oob = try self.newTemp();
        try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ start_oob, start_repr, len_repr });
        try self.emitBoundsFailIf(start_oob);
        const end_oob = try self.newTemp();
        try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ end_oob, end_repr, len_repr });
        try self.emitBoundsFailIf(end_oob);
        const reversed = try self.newTemp();
        try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ reversed, start_repr, end_repr });
        try self.emitBoundsFailIf(reversed);
        const new_len = try self.newTemp();
        try self.emit("  {s} = sub i64 {s}, {s}\n", .{ new_len, end_repr, start_repr });
        const elem_lt = try self.llvmTypeAlloc(elem_ty);
        const new_ptr = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ new_ptr, elem_lt, data, start_repr });
        const res_lt = try self.llvmTypeAlloc(result_ty);
        const t1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n", .{ t1, res_lt, new_ptr });
        const t2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i64 {s}, 1\n", .{ t2, res_lt, t1, new_len });
        return .{ .repr = t2, .ty = result_ty };
    }

    fn genComposite(self: *Gen, expr: *const ast.Expr) anyerror!Val {
        const ty = self.checked.exprType(expr);
        if (ty == .void) return .{ .repr = "", .ty = .void };
        const lt = try self.llvmTypeAlloc(ty);
        const ptr = try self.newAlloca(lt);
        try self.genCompositeInto(expr, ptr);
        const t = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, lt, ptr });
        return .{ .repr = t, .ty = ty };
    }

    fn genCompositeInto(self: *Gen, expr: *const ast.Expr, ptr: []const u8) anyerror!void {
        const ty = self.checked.exprType(expr);
        const entries = switch (expr.kind) {
            .composite => |c| c.entries,
            .generic_composite => |g| g.entries,
            else => unreachable,
        };
        const lt = try self.llvmTypeAlloc(ty);
        switch (ty) {
            .void => {},
            .struct_t => |si| {
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const is_tuple = std.mem.startsWith(u8, si.name, "__klang.tuple.");
                for (entries, 0..) |entry, i| {
                    const idx = if (is_tuple and entry.name == null) i else fieldIndex(si, entry.name.?).?;
                    const fty = si.fields[idx].ty.*;
                    const val = try self.genArgVal(entry.value.?, fty);
                    const flt = try self.llvmTypeAlloc(fty);
                    const fptr = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fptr, struct_lt, ptr, idx });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, val.repr, fptr });
                }
            },
            .array => |a| {
                for (entries, 0..) |entry, i| {
                    const val: Val = if (entry.value) |ev| try self.genExpr(ev) else blk: {
                        const nm = entry.name.?;
                        const id = self.checked.errorTagId(nm).?;
                        const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{id});
                        break :blk .{ .repr = repr, .ty = a.elem.* };
                    };
                    const elem_lt = try self.llvmTypeAlloc(a.elem.*);
                    const eptr = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i64 {d}\n", .{ eptr, lt, ptr, i });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, val.repr, eptr });
                }
            },
            .result_t => |ri| {
                const entry = entries[0];
                const is_ok = std.mem.eql(u8, entry.name.?, "ok");
                const tag_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, lt, ptr });
                try self.emit("  store i8 {s}, ptr {s}\n", .{ if (is_ok) "0" else "1", tag_ptr });
                const payload_ty = if (is_ok) ri.ok.* else ri.err.*;
                const field_idx: usize = if (is_ok) 1 else 2;
                const plt = try self.payloadType(payload_ty);
                const pptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ pptr, lt, ptr, field_idx });
                if (payload_ty == .void) {
                    try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ plt, pptr });
                } else {
                    const val = try self.genExpr(entry.value.?);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ plt, val.repr, pptr });
                }
            },
            .union_t => |ui| {
                const entry = entries[0];
                const nm = entry.name.?;
                const idx = sema.unionFieldPos(ui, nm).?;
                const fi = ui.fields[idx];
                if (ui.is_tagged) {
                    const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                    const tag_ptr = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, lt, ptr });
                    try self.emit("  store {s} {d}, ptr {s}\n", .{ tag_lt, idx, tag_ptr });
                    if (fi.ty) |fty| {
                        const val = try self.genArgVal(entry.value.?, fty.*);
                        const flt = try self.llvmTypeAlloc(fty.*);
                        const pptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pptr, lt, ptr });
                        try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, val.repr, pptr });
                    } else {
                        const lay = try self.unionLayout(ui);
                        if (lay.has_payload) {
                            const storage = try self.unionStorageType(lay.payload_align, lay.payload_size);
                            const pptr = try self.newTemp();
                            try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pptr, lt, ptr });
                            try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ storage, pptr });
                        }
                    }
                } else {
                    const fty = fi.ty.?.*;
                    const val = try self.genArgVal(entry.value.?, fty);
                    const flt = try self.llvmTypeAlloc(fty);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ flt, val.repr, ptr });
                }
            },
            .optional_t => |oi| {
                const entry = entries[0];
                const is_some = std.mem.eql(u8, entry.name.?, "some");
                const tag_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, lt, ptr });
                try self.emit("  store i8 {s}, ptr {s}\n", .{ if (is_some) "1" else "0", tag_ptr });
                const plt = try self.payloadType(oi.payload.*);
                const pptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pptr, lt, ptr });
                if (is_some) {
                    const val = try self.genExpr(entry.value.?);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ plt, val.repr, pptr });
                } else {
                    try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ plt, pptr });
                }
            },
            else => unreachable,
        }
    }

    fn genProngCond(self: *Gen, st: Type, scrut_repr: []const u8, scrut_ptr: ?[]const u8, scrut_ty_str: []const u8, pattern: ast.Pattern) anyerror![]const u8 {
        if (sema.taggedView(st)) |view| {
            const tag = switch (pattern) {
                .tag => |t| t,
                else => unreachable,
            };
            const idx = view.find(tag).?;
            const field = view.fieldAt(self.checked, idx);
            const tag_lt = try self.llvmTypeAlloc(.{ .int = view.backing() });
            var tag_repr: []const u8 = undefined;
            if (view.kind == .error_set) {
                tag_repr = scrut_repr;
            } else {
                const tag_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, scrut_ty_str, scrut_ptr.? });
                tag_repr = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ tag_repr, tag_lt, tag_ptr });
            }
            const t = try self.newTemp();
            try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ t, tag_lt, tag_repr, field.tag_value });
            return t;
        }
        switch (st) {
            .int => {
                const lt = try self.llvmTypeAlloc(st);
                const signed = st.int.signed;
                switch (pattern) {
                    .int_lit => |raw| {
                        const v = lexer.parseIntLiteral(raw) catch unreachable;
                        const t = try self.newTemp();
                        try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ t, lt, scrut_repr, v });
                        return t;
                    },
                    .int_range => |r| {
                        const lo = lexer.parseIntLiteral(r.start) catch unreachable;
                        const hi = lexer.parseIntLiteral(r.end) catch unreachable;
                        const t1 = try self.newTemp();
                        const p1: []const u8 = if (signed) "sge" else "uge";
                        try self.emit("  {s} = icmp {s} {s} {s}, {d}\n", .{ t1, p1, lt, scrut_repr, lo });
                        const t2 = try self.newTemp();
                        const p2: []const u8 = if (signed) "sle" else "ule";
                        try self.emit("  {s} = icmp {s} {s} {s}, {d}\n", .{ t2, p2, lt, scrut_repr, hi });
                        const t3 = try self.newTemp();
                        try self.emit("  {s} = and i1 {s}, {s}\n", .{ t3, t1, t2 });
                        return t3;
                    },
                    else => unreachable,
                }
            },
            .enum_t => |e| {
                const lt = try self.llvmTypeAlloc(st);
                var value: i128 = 0;
                for (e.fields) |ef| {
                    if (std.mem.eql(u8, ef.name, pattern.tag)) {
                        value = ef.value;
                        break;
                    }
                }
                const t = try self.newTemp();
                try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ t, lt, scrut_repr, value });
                return t;
            },
            .error_set, .union_t, .result_t, .optional_t => unreachable,
            else => unreachable,
        }
    }

    fn prongCaptureType(self: *Gen, st: Type, pattern: ast.Pattern) Type {
        const view = sema.taggedView(st).?;
        const idx = view.find(pattern.tag).?;
        return view.fieldAt(self.checked, idx).payload.?.*;
    }

    fn genSwitch(self: *Gen, expr: *const ast.Expr) anyerror!Val {
        const sw = expr.kind.switch_expr;
        const st = self.checked.exprType(sw.scrutinee);
        const result_ty = self.checked.exprType(expr);
        self.last_switch_diverged = false;
        const merge_lbl = try self.newLabel();

        var scrut_repr: []const u8 = "";
        var scrut_ptr: ?[]const u8 = null;
        var scrut_ty_str: []const u8 = "";

        const tagged = sema.taggedView(st);
        const tagged_is_aggregate = if (tagged) |tv| tv.kind != .error_set else false;
        if (tagged_is_aggregate) {
            const sv = try self.genExpr(sw.scrutinee);
            scrut_ty_str = try self.llvmTypeAlloc(st);
            const p = try self.newAlloca(scrut_ty_str);
            try self.emit("  store {s} {s}, ptr {s}\n", .{ scrut_ty_str, sv.repr, p });
            scrut_ptr = p;
        } else if (tagged != null or st == .int or st == .enum_t) {
            const sv = try self.genExpr(sw.scrutinee);
            scrut_repr = sv.repr;
            scrut_ty_str = try self.llvmTypeAlloc(st);
        }

        var result_alloca: ?[]const u8 = null;
        if (result_ty != .void) {
            const rlt = try self.llvmTypeAlloc(result_ty);
            result_alloca = try self.newAlloca(rlt);
        }

        var all_diverged = true;
        var last_was_else = false;
        for (sw.prongs) |*prong| {
            last_was_else = prong.pattern == .else_pattern;
            var case_lbl: []const u8 = undefined;
            var next_lbl: ?[]const u8 = null;
            if (prong.pattern == .else_pattern) {
                case_lbl = try self.newLabel();
                try self.emit("  br label %{s}\n", .{case_lbl});
            } else {
                case_lbl = try self.newLabel();
                next_lbl = try self.newLabel();
                const cond = try self.genProngCond(st, scrut_repr, scrut_ptr, scrut_ty_str, prong.pattern);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond, case_lbl, next_lbl.? });
            }
            self.startBlock(case_lbl);
            var pushed = false;
            if (prong.capture) |cap| {
                const cap_ty = self.prongCaptureType(st, prong.pattern);
                const clt = try self.llvmTypeAlloc(cap_ty);
                const cptr = try self.newAlloca(clt);
                const pptr = if (st == .union_t) blk: {
                    const p = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ p, scrut_ty_str, scrut_ptr.? });
                    break :blk p;
                } else blk: {
                    const field_idx: usize = switch (st) {
                        .result_t => if (std.mem.eql(u8, prong.pattern.tag, "ok")) 1 else 2,
                        .optional_t => 1,
                        else => unreachable,
                    };
                    const p = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ p, scrut_ty_str, scrut_ptr.?, field_idx });
                    break :blk p;
                };
                const pval = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ pval, clt, pptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ clt, pval, cptr });
                try self.pushScope();
                pushed = true;
                try self.bindVar(cap, .{ .alloca = cptr, .ty = cap_ty });
            }
            var body_diverged = false;
            switch (prong.body) {
                .return_stmt => |maybe| {
                    try self.emitReturn(maybe);
                    body_diverged = true;
                },
                .expr => |e| {
                    const v = try self.genExpr(e);
                    const nested_div = e.kind == .switch_expr and self.last_switch_diverged;
                    if (nested_div) {
                        body_diverged = true;
                    } else {
                        if (result_ty != .void) {
                            const rlt = try self.llvmTypeAlloc(result_ty);
                            try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, v.repr, result_alloca.? });
                        }
                        try self.emit("  br label %{s}\n", .{merge_lbl});
                    }
                },
                .unreachable_prong => {
                    try self.emitUnreachablePanic();
                    body_diverged = true;
                },
                .block => |b| {
                    body_diverged = try self.genBlock(b);
                    if (!body_diverged) {
                        if (result_ty != .void) {
                            const rlt = try self.llvmTypeAlloc(result_ty);
                            try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, result_alloca.? });
                        }
                        try self.emit("  br label %{s}\n", .{merge_lbl});
                    }
                },
            }
            if (pushed) self.popScope();
            if (!body_diverged) all_diverged = false;
            if (next_lbl) |nl| self.startBlock(nl);
        }
        if (!last_was_else) {
            try self.emit("  unreachable\n", .{});
        }
        self.startBlock(merge_lbl);
        if (all_diverged) {
            try self.emit("  unreachable\n", .{});
            self.last_switch_diverged = true;
            return .{ .repr = "", .ty = result_ty };
        }
        if (result_ty == .void) return .{ .repr = "", .ty = .void };
        const rlt = try self.llvmTypeAlloc(result_ty);
        const t = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, rlt, result_alloca.? });
        return .{ .repr = t, .ty = result_ty };
    }

    fn genUnary(self: *Gen, expr: *const ast.Expr, op: ast.UnaryOp, operand: *const ast.Expr) anyerror!Val {
        switch (op) {
            .neg => {
                const ty = self.checked.exprType(expr);
                if (ty == .float) {
                    const val = try self.genExpr(operand);
                    const lt = try self.llvmTypeAlloc(ty);
                    const t = try self.newTemp();
                    try self.emit("  {s} = fneg {s} {s}\n", .{ t, lt, val.repr });
                    return .{ .repr = t, .ty = ty };
                }
                if (operand.kind == .int_lit) {
                    const value = try lexer.parseIntLiteral(operand.kind.int_lit);
                    const repr = try std.fmt.allocPrint(self.allocator, "-{d}", .{value});
                    return .{ .repr = repr, .ty = ty };
                }
                const val = try self.genExpr(operand);
                const lt = try self.llvmTypeAlloc(ty);
                if (ty == .int) {
                    self.uses_overflow_check = true;
                    const it = ty.int;
                    const ov = try self.newTemp();
                    if (it.signed) {
                        const min_val: i128 = if (it.bits == 128) std.math.minInt(i128) else -(@as(i128, 1) << @intCast(it.bits - 1));
                        try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ ov, lt, val.repr, min_val });
                    } else {
                        try self.emit("  {s} = icmp ne {s} {s}, 0\n", .{ ov, lt, val.repr });
                    }
                    try self.emitBranchToFail(ov, "@klang.overflow_fail");
                }
                const t = try self.newTemp();
                try self.emit("  {s} = sub {s} 0, {s}\n", .{ t, lt, val.repr });
                return .{ .repr = t, .ty = ty };
            },
            .not => {
                const val = try self.genExpr(operand);
                const t = try self.newTemp();
                try self.emit("  {s} = xor i1 {s}, true\n", .{ t, val.repr });
                return .{ .repr = t, .ty = .bool_t };
            },
            .bit_not => {
                const ty = self.checked.exprType(expr);
                const val = try self.genExpr(operand);
                const lt = try self.llvmTypeAlloc(ty);
                const t = try self.newTemp();
                try self.emit("  {s} = xor {s} {s}, -1\n", .{ t, lt, val.repr });
                return .{ .repr = t, .ty = ty };
            },
            .addr_of, .deref => unreachable,
        }
    }

    fn emitShiftAmountCheck(self: *Gen, lhs_ty: Type, amount: Val) ![]const u8 {
        self.uses_shift_check = true;
        const amount_bits = amount.ty.int.bits;
        var wide = amount.repr;
        if (amount_bits < 128) {
            const t = try self.newTemp();
            try self.emit("  {s} = zext i{d} {s} to i128\n", .{ t, amount_bits, wide });
            wide = t;
        }
        const ok = try self.newTemp();
        try self.emit("  {s} = icmp ult i128 {s}, {d}\n", .{ ok, wide, lhs_ty.int.bits });
        const fail_lbl = try self.newLabel();
        const ok_lbl = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ok, ok_lbl, fail_lbl });
        self.startBlock(fail_lbl);
        try self.emit("  call void @klang.shift_fail()\n  unreachable\n", .{});
        self.startBlock(ok_lbl);
        if (lhs_ty.int.bits < 128) {
            const t = try self.newTemp();
            try self.emit("  {s} = trunc i128 {s} to i{d}\n", .{ t, wide, lhs_ty.int.bits });
            return t;
        }
        return wide;
    }

    fn emitCompoundResult(self: *Gen, op: ast.AssignOp, ty: Type, old: []const u8, rhs: Val) !Val {
        const lt = try self.llvmTypeAlloc(ty);
        const res = try self.newTemp();
        switch (op) {
            .add, .sub, .mul, .div, .mod => {
                if (ty == .int) {
                    const bop: ast.BinaryOp = switch (op) {
                        .add => .add,
                        .sub => .sub,
                        .mul => .mul,
                        .div => .div,
                        .mod => .mod,
                        else => unreachable,
                    };
                    const checked = try self.emitIntArithmetic(bop, ty, old, rhs.repr);
                    return .{ .repr = checked, .ty = ty };
                }
                if (ty == .float) {
                    const fop: []const u8 = switch (op) {
                        .add => "fadd",
                        .sub => "fsub",
                        .mul => "fmul",
                        .div => "fdiv",
                        .mod => "frem",
                        else => unreachable,
                    };
                    try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ res, fop, lt, old, rhs.repr });
                    return .{ .repr = res, .ty = ty };
                }
                const opcode: []const u8 = switch (op) {
                    .add => "add",
                    .sub => "sub",
                    .mul => "mul",
                    .div => if (ty.int.signed) "sdiv" else "udiv",
                    .mod => if (ty.int.signed) "srem" else "urem",
                    else => unreachable,
                };
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ res, opcode, lt, old, rhs.repr });
            },
            .bit_and, .bit_or, .bit_xor => {
                const opcode: []const u8 = switch (op) {
                    .bit_and => "and",
                    .bit_or => "or",
                    .bit_xor => "xor",
                    else => unreachable,
                };
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ res, opcode, lt, old, rhs.repr });
            },
            .shl, .shr => {
                const amount = try self.emitShiftAmountCheck(ty, rhs);
                const opcode: []const u8 = if (op == .shl) "shl" else if (ty.int.signed) "ashr" else "lshr";
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ res, opcode, lt, old, amount });
            },
            .assign => unreachable,
        }
        return .{ .repr = res, .ty = ty };
    }

    fn genBinary(self: *Gen, expr: *const ast.Expr, op: ast.BinaryOp, lhs: *const ast.Expr, rhs: *const ast.Expr) anyerror!Val {
        switch (op) {
            .and_op, .or_op => {
                const lhs_val = try self.genExpr(lhs);
                const rhs_lbl = try self.newLabel();
                const short_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                if (op == .and_op) {
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ lhs_val.repr, rhs_lbl, short_lbl });
                } else {
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ lhs_val.repr, short_lbl, rhs_lbl });
                }
                self.startBlock(short_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(rhs_lbl);
                const rhs_val = try self.genExpr(rhs);
                const rhs_end = self.current_label;
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const t = try self.newTemp();
                const short_const: []const u8 = if (op == .and_op) "false" else "true";
                try self.emit("  {s} = phi i1 [ {s}, %{s} ], [ {s}, %{s} ]\n", .{ t, short_const, short_lbl, rhs_val.repr, rhs_end });
                return .{ .repr = t, .ty = .bool_t };
            },
            .add, .sub, .mul, .div, .mod => {
                const ty = self.checked.exprType(expr);
                const l = try self.genExpr(lhs);
                const r = try self.genExpr(rhs);
                if (ty == .int) {
                    const res = try self.emitIntArithmetic(op, ty, l.repr, r.repr);
                    return .{ .repr = res, .ty = ty };
                }
                const lt = try self.llvmTypeAlloc(ty);
                const opcode: []const u8 = if (ty == .float) switch (op) {
                    .add => "fadd",
                    .sub => "fsub",
                    .mul => "fmul",
                    .div => "fdiv",
                    .mod => "frem",
                    else => unreachable,
                } else switch (op) {
                    .add => "add",
                    .sub => "sub",
                    .mul => "mul",
                    .div => if (ty.int.signed) "sdiv" else "udiv",
                    .mod => if (ty.int.signed) "srem" else "urem",
                    else => unreachable,
                };
                const t = try self.newTemp();
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, opcode, lt, l.repr, r.repr });
                return .{ .repr = t, .ty = ty };
            },
            .bit_and, .bit_or, .bit_xor => {
                const ty = self.checked.exprType(expr);
                const l = try self.genExpr(lhs);
                const r = try self.genExpr(rhs);
                const lt = try self.llvmTypeAlloc(ty);
                const opcode: []const u8 = switch (op) {
                    .bit_and => "and",
                    .bit_or => "or",
                    .bit_xor => "xor",
                    else => unreachable,
                };
                const t = try self.newTemp();
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, opcode, lt, l.repr, r.repr });
                return .{ .repr = t, .ty = ty };
            },
            .shl, .shr => {
                const ty = self.checked.exprType(expr);
                const l = try self.genExpr(lhs);
                const r = try self.genExpr(rhs);
                const amount = try self.emitShiftAmountCheck(ty, r);
                const lt = try self.llvmTypeAlloc(ty);
                const opcode: []const u8 = if (op == .shl) "shl" else if (ty.int.signed) "ashr" else "lshr";
                const t = try self.newTemp();
                try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ t, opcode, lt, l.repr, amount });
                return .{ .repr = t, .ty = ty };
            },
            .eq, .ne, .lt, .le, .gt, .ge => {
                const ty = self.checked.exprType(lhs);
                const l = try self.genExpr(lhs);
                const r = try self.genExpr(rhs);
                const lt = try self.llvmTypeAlloc(ty);
                const t = try self.newTemp();
                if ((op == .eq or op == .ne) and ty == .bool_t) {
                    const pred: []const u8 = if (op == .eq) "eq" else "ne";
                    try self.emit("  {s} = icmp {s} i1 {s}, {s}\n", .{ t, pred, l.repr, r.repr });
                } else if ((op == .eq or op == .ne) and isStrLikeType(ty)) {
                    const eq = try self.emitStrEqual(l, ty, r, ty);
                    if (op == .eq) {
                        return .{ .repr = eq, .ty = .bool_t };
                    }
                    try self.emit("  {s} = xor i1 {s}, true\n", .{ t, eq });
                } else if ((op == .eq or op == .ne) and ty == .pointer) {
                    const pred: []const u8 = if (op == .eq) "eq" else "ne";
                    try self.emit("  {s} = icmp {s} ptr {s}, {s}\n", .{ t, pred, l.repr, r.repr });
                } else if (ty == .float) {
                    const pred: []const u8 = switch (op) {
                        .eq => "oeq",
                        .ne => "une",
                        .lt => "olt",
                        .le => "ole",
                        .gt => "ogt",
                        .ge => "oge",
                        else => unreachable,
                    };
                    try self.emit("  {s} = fcmp {s} {s} {s}, {s}\n", .{ t, pred, lt, l.repr, r.repr });
                } else {
                    const signed: bool = switch (ty) {
                        .int => |it| it.signed,
                        .enum_t => |e| e.backing.signed,
                        else => false,
                    };
                    const pred: []const u8 = switch (op) {
                        .eq => "eq",
                        .ne => "ne",
                        .lt => if (signed) "slt" else "ult",
                        .le => if (signed) "sle" else "ule",
                        .gt => if (signed) "sgt" else "ugt",
                        .ge => if (signed) "sge" else "uge",
                        else => unreachable,
                    };
                    try self.emit("  {s} = icmp {s} {s} {s}, {s}\n", .{ t, pred, lt, l.repr, r.repr });
                }
                return .{ .repr = t, .ty = .bool_t };
            },
        }
    }

    fn icmpGtI64(self: *Gen, lhs: []const u8, rhs: []const u8) ![]const u8 {
        const t = try self.newTemp();
        try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ t, lhs, rhs });
        return t;
    }

    fn isSpaceByte(self: *Gen, ch: []const u8) ![]const u8 {
        const e32 = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 32\n", .{ e32, ch });
        const e9 = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 9\n", .{ e9, ch });
        const o1 = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ o1, e32, e9 });
        const e10 = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 10\n", .{ e10, ch });
        const o2 = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ o2, o1, e10 });
        const e13 = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 13\n", .{ e13, ch });
        const o3 = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ o3, o2, e13 });
        return o3;
    }

    fn listFieldPtr(self: *Gen, list_lt: []const u8, base_ptr: []const u8, idx: u32) ![]const u8 {
        const p = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ p, list_lt, base_ptr, idx });
        return p;
    }

    fn loadListAllocator(self: *Gen, list_lt: []const u8, base_ptr: []const u8) ![]const u8 {
        const field_ptr = try self.listFieldPtr(list_lt, base_ptr, 3);
        const t = try self.newTemp();
        try self.emit("  {s} = load %klang.allocator, ptr {s}\n", .{ t, field_ptr });
        return t;
    }

    fn allocatorField(self: *Gen, alloc_repr: []const u8, idx: u32) ![]const u8 {
        const t = try self.newTemp();
        try self.emit("  {s} = extractvalue %klang.allocator {s}, {d}\n", .{ t, alloc_repr, idx });
        return t;
    }

    fn emitAllocBytes(self: *Gen, alloc_repr: []const u8, bytes: []const u8) ![]const u8 {
        const fn_ptr = try self.allocatorField(alloc_repr, 1);
        const is_null = try self.newTemp();
        try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_null, fn_ptr });
        const fb = try self.newLabel();
        const cu = try self.newLabel();
        const done = try self.newLabel();
        const slot = try self.newAlloca("ptr");
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_null, fb, cu });
        self.startBlock(fb);
        const m = try self.newTemp();
        try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ m, bytes });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ m, slot });
        try self.emit("  br label %{s}\n", .{done});
        self.startBlock(cu);
        const ctx = try self.allocatorField(alloc_repr, 0);
        const r = try self.newTemp();
        try self.emit("  {s} = call {{ i8, ptr }} {s}(ptr null, ptr {s}, i64 {s})\n", .{ r, fn_ptr, ctx, bytes });
        const tag = try self.newTemp();
        try self.emit("  {s} = extractvalue {{ i8, ptr }} {s}, 0\n", .{ tag, r });
        const pay = try self.newTemp();
        try self.emit("  {s} = extractvalue {{ i8, ptr }} {s}, 1\n", .{ pay, r });
        const some = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 1\n", .{ some, tag });
        const p = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, ptr {s}, ptr null\n", .{ p, some, pay });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ p, slot });
        try self.emit("  br label %{s}\n", .{done});
        self.startBlock(done);
        const out = try self.newTemp();
        try self.emit("  {s} = load ptr, ptr {s}\n", .{ out, slot });
        return out;
    }

    fn emitReallocBytes(self: *Gen, alloc_repr: []const u8, old_ptr: []const u8, bytes: []const u8) ![]const u8 {
        const fn_ptr = try self.allocatorField(alloc_repr, 3);
        const is_null = try self.newTemp();
        try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_null, fn_ptr });
        const fb = try self.newLabel();
        const cu = try self.newLabel();
        const done = try self.newLabel();
        const slot = try self.newAlloca("ptr");
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_null, fb, cu });
        self.startBlock(fb);
        const m = try self.newTemp();
        try self.emit("  {s} = call ptr @realloc(ptr {s}, i64 {s})\n", .{ m, old_ptr, bytes });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ m, slot });
        try self.emit("  br label %{s}\n", .{done});
        self.startBlock(cu);
        const ctx = try self.allocatorField(alloc_repr, 0);
        const r = try self.newTemp();
        try self.emit("  {s} = call {{ i8, ptr }} {s}(ptr null, ptr {s}, ptr {s}, i64 {s})\n", .{ r, fn_ptr, ctx, old_ptr, bytes });
        const tag = try self.newTemp();
        try self.emit("  {s} = extractvalue {{ i8, ptr }} {s}, 0\n", .{ tag, r });
        const pay = try self.newTemp();
        try self.emit("  {s} = extractvalue {{ i8, ptr }} {s}, 1\n", .{ pay, r });
        const some = try self.newTemp();
        try self.emit("  {s} = icmp eq i8 {s}, 1\n", .{ some, tag });
        const p = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, ptr {s}, ptr null\n", .{ p, some, pay });
        try self.emit("  store ptr {s}, ptr {s}\n", .{ p, slot });
        try self.emit("  br label %{s}\n", .{done});
        self.startBlock(done);
        const out = try self.newTemp();
        try self.emit("  {s} = load ptr, ptr {s}\n", .{ out, slot });
        return out;
    }

    fn emitFreePtr(self: *Gen, alloc_repr: []const u8, ptr: []const u8) !void {
        const fn_ptr = try self.allocatorField(alloc_repr, 2);
        const is_null = try self.newTemp();
        try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_null, fn_ptr });
        const fb = try self.newLabel();
        const cu = try self.newLabel();
        const done = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_null, fb, cu });
        self.startBlock(fb);
        try self.emit("  call void @free(ptr {s})\n", .{ptr});
        try self.emit("  br label %{s}\n", .{done});
        self.startBlock(cu);
        const ctx = try self.allocatorField(alloc_repr, 0);
        try self.emit("  call void {s}(ptr null, ptr {s}, ptr {s})\n", .{ fn_ptr, ctx, ptr });
        try self.emit("  br label %{s}\n", .{done});
        self.startBlock(done);
    }

    const Utf8Dec = struct { cp: []const u8, width: []const u8 };

    fn emitUtf8Decode(self: *Gen, ptr: []const u8, pos: []const u8, len: []const u8) !Utf8Dec {
        const p0 = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ p0, ptr, pos });
        const b0_8 = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ b0_8, p0 });
        const b0 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b0, b0_8 });
        var bs: [4][]const u8 = .{ b0, "", "", "" };
        for (1..4) |k| {
            const off = try self.newTemp();
            try self.emit("  {s} = add i64 {s}, {d}\n", .{ off, pos, k });
            const inb = try self.newTemp();
            try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ inb, off, len });
            const idx = try self.newTemp();
            try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ idx, inb, off, pos });
            const pk = try self.newTemp();
            try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ pk, ptr, idx });
            const bk_8 = try self.newTemp();
            try self.emit("  {s} = load i8, ptr {s}\n", .{ bk_8, pk });
            const bk = try self.newTemp();
            try self.emit("  {s} = zext i8 {s} to i32\n", .{ bk, bk_8 });
            bs[k] = bk;
        }
        const m0 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 15\n", .{ m0, b0 });
        const m0s = try self.newTemp();
        try self.emit("  {s} = shl i32 {s}, 12\n", .{ m0s, m0 });
        const m1 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 63\n", .{ m1, bs[1] });
        const m1s = try self.newTemp();
        try self.emit("  {s} = shl i32 {s}, 6\n", .{ m1s, m1 });
        const cp3a = try self.newTemp();
        try self.emit("  {s} = or i32 {s}, {s}\n", .{ cp3a, m0s, m1s });
        const m2 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 63\n", .{ m2, bs[2] });
        const cp3 = try self.newTemp();
        try self.emit("  {s} = or i32 {s}, {s}\n", .{ cp3, cp3a, m2 });
        const a0 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 31\n", .{ a0, b0 });
        const a0s = try self.newTemp();
        try self.emit("  {s} = shl i32 {s}, 6\n", .{ a0s, a0 });
        const a1 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 63\n", .{ a1, bs[1] });
        const cp2 = try self.newTemp();
        try self.emit("  {s} = or i32 {s}, {s}\n", .{ cp2, a0s, a1 });
        const w0 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 7\n", .{ w0, b0 });
        const w0s = try self.newTemp();
        try self.emit("  {s} = shl i32 {s}, 18\n", .{ w0s, w0 });
        const w1 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 63\n", .{ w1, bs[1] });
        const w1s = try self.newTemp();
        try self.emit("  {s} = shl i32 {s}, 12\n", .{ w1s, w1 });
        const w2 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 63\n", .{ w2, bs[2] });
        const w2s = try self.newTemp();
        try self.emit("  {s} = shl i32 {s}, 6\n", .{ w2s, w2 });
        const w3 = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 63\n", .{ w3, bs[3] });
        const cp4a = try self.newTemp();
        try self.emit("  {s} = or i32 {s}, {s}\n", .{ cp4a, w0s, w1s });
        const cp4b = try self.newTemp();
        try self.emit("  {s} = or i32 {s}, {s}\n", .{ cp4b, cp4a, w2s });
        const cp4 = try self.newTemp();
        try self.emit("  {s} = or i32 {s}, {s}\n", .{ cp4, cp4b, w3 });
        const is_ascii = try self.newTemp();
        try self.emit("  {s} = icmp ult i32 {s}, 128\n", .{ is_ascii, b0 });
        const is2 = try self.newTemp();
        try self.emit("  {s} = icmp ult i32 {s}, 224\n", .{ is2, b0 });
        const is3 = try self.newTemp();
        try self.emit("  {s} = icmp ult i32 {s}, 240\n", .{ is3, b0 });
        const sel34 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 {s}, i32 {s}\n", .{ sel34, is3, cp3, cp4 });
        const sel234 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 {s}, i32 {s}\n", .{ sel234, is2, cp2, sel34 });
        const cp = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 {s}, i32 {s}\n", .{ cp, is_ascii, b0, sel234 });
        const w34 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 3, i64 4\n", .{ w34, is3 });
        const w234 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 2, i64 {s}\n", .{ w234, is2, w34 });
        const width = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ width, is_ascii, w234 });
        return .{ .cp = cp, .width = width };
    }

    fn emitUtf8Validate(self: *Gen, ptr: []const u8, len: []const u8) ![]const u8 {
        const i_slot = try self.newAlloca("i64");
        const res_slot = try self.newAlloca("i1");
        try self.emit("  store i64 0, ptr {s}\n", .{i_slot});
        const cond_l = try self.newLabel();
        const body_l = try self.newLabel();
        const non_ascii_l = try self.newLabel();
        const ascii_l = try self.newLabel();
        const bad_l = try self.newLabel();
        const ok_l = try self.newLabel();
        const done_l = try self.newLabel();
        try self.emit("  br label %{s}\n", .{cond_l});
        self.startBlock(cond_l);
        const idx0 = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ idx0, i_slot });
        const more = try self.newTemp();
        try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ more, idx0, len });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_l, ok_l });
        self.startBlock(body_l);
        const p0 = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ p0, ptr, idx0 });
        const b0_8 = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ b0_8, p0 });
        const b0 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b0, b0_8 });
        const ascii = try self.newTemp();
        try self.emit("  {s} = icmp ult i32 {s}, 128\n", .{ ascii, b0 });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ascii, ascii_l, non_ascii_l });
        self.startBlock(ascii_l);
        const ai = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ ai, idx0 });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ ai, i_slot });
        try self.emit("  br label %{s}\n", .{cond_l});
        self.startBlock(non_ascii_l);
        const ge_c2 = try self.newTemp();
        try self.emit("  {s} = icmp uge i32 {s}, 194\n", .{ ge_c2, b0 });
        const le_df = try self.newTemp();
        try self.emit("  {s} = icmp ule i32 {s}, 223\n", .{ le_df, b0 });
        const is2 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ is2, ge_c2, le_df });
        const ge_e0 = try self.newTemp();
        try self.emit("  {s} = icmp uge i32 {s}, 224\n", .{ ge_e0, b0 });
        const le_ef = try self.newTemp();
        try self.emit("  {s} = icmp ule i32 {s}, 239\n", .{ le_ef, b0 });
        const is3 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ is3, ge_e0, le_ef });
        const ge_f0 = try self.newTemp();
        try self.emit("  {s} = icmp uge i32 {s}, 240\n", .{ ge_f0, b0 });
        const le_f4 = try self.newTemp();
        try self.emit("  {s} = icmp ule i32 {s}, 244\n", .{ le_f4, b0 });
        const is4 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ is4, ge_f0, le_f4 });
        const or34 = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ or34, is3, is4 });
        const lead_ok = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ lead_ok, is2, or34 });
        const lead_l = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ lead_ok, lead_l, bad_l });
        self.startBlock(lead_l);
        const w34 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 3, i64 4\n", .{ w34, is3 });
        const w = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 2, i64 {s}\n", .{ w, is2, w34 });
        const eq_e0 = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 224\n", .{ eq_e0, b0 });
        const eq_f0 = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 240\n", .{ eq_f0, b0 });
        const lo0 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 160, i32 128\n", .{ lo0, eq_e0 });
        const lo = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 144, i32 {s}\n", .{ lo, eq_f0, lo0 });
        const eq_ed = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 237\n", .{ eq_ed, b0 });
        const eq_f4 = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 244\n", .{ eq_f4, b0 });
        const hi0 = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 159, i32 191\n", .{ hi0, eq_ed });
        const hi = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i32 143, i32 {s}\n", .{ hi, eq_f4, hi0 });
        const inext = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, {s}\n", .{ inext, idx0, w });
        const enough = try self.newTemp();
        try self.emit("  {s} = icmp ule i64 {s}, {s}\n", .{ enough, inext, len });
        const chk1_l = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ enough, chk1_l, bad_l });
        self.startBlock(chk1_l);
        const i1p = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ i1p, idx0 });
        const p1 = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ p1, ptr, i1p });
        const b1_8 = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ b1_8, p1 });
        const b1 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b1, b1_8 });
        const c1a = try self.newTemp();
        try self.emit("  {s} = icmp sge i32 {s}, {s}\n", .{ c1a, b1, lo });
        const c1b = try self.newTemp();
        try self.emit("  {s} = icmp sle i32 {s}, {s}\n", .{ c1b, b1, hi });
        const ok1 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ ok1, c1a, c1b });
        const chk23_l = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ok1, chk23_l, bad_l });
        self.startBlock(chk23_l);
        const i2raw = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 2\n", .{ i2raw, idx0 });
        const i2in = try self.newTemp();
        try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ i2in, i2raw, len });
        const idx2v = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ idx2v, i2in, i2raw, idx0 });
        const p2 = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ p2, ptr, idx2v });
        const b2_8 = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ b2_8, p2 });
        const b2 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b2, b2_8 });
        const need2 = try self.newTemp();
        try self.emit("  {s} = icmp uge i64 {s}, 3\n", .{ need2, w });
        const n2ge = try self.newTemp();
        try self.emit("  {s} = icmp uge i32 {s}, 128\n", .{ n2ge, b2 });
        const n2le = try self.newTemp();
        try self.emit("  {s} = icmp ule i32 {s}, 191\n", .{ n2le, b2 });
        const c2 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ c2, n2ge, n2le });
        const c2not = try self.newTemp();
        try self.emit("  {s} = xor i1 {s}, true\n", .{ c2not, need2 });
        const ok2 = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ ok2, c2not, c2 });
        const i3raw = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 3\n", .{ i3raw, idx0 });
        const i3in = try self.newTemp();
        try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ i3in, i3raw, len });
        const idx3v = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ idx3v, i3in, i3raw, idx0 });
        const p3 = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ p3, ptr, idx3v });
        const b3_8 = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ b3_8, p3 });
        const b3 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b3, b3_8 });
        const need3 = try self.newTemp();
        try self.emit("  {s} = icmp uge i64 {s}, 4\n", .{ need3, w });
        const n3ge = try self.newTemp();
        try self.emit("  {s} = icmp uge i32 {s}, 128\n", .{ n3ge, b3 });
        const n3le = try self.newTemp();
        try self.emit("  {s} = icmp ule i32 {s}, 191\n", .{ n3le, b3 });
        const c3 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ c3, n3ge, n3le });
        const c3not = try self.newTemp();
        try self.emit("  {s} = xor i1 {s}, true\n", .{ c3not, need3 });
        const ok3 = try self.newTemp();
        try self.emit("  {s} = or i1 {s}, {s}\n", .{ ok3, c3not, c3 });
        const ok23 = try self.newTemp();
        try self.emit("  {s} = and i1 {s}, {s}\n", .{ ok23, ok2, ok3 });
        const adv_l = try self.newLabel();
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ok23, adv_l, bad_l });
        self.startBlock(adv_l);
        try self.emit("  store i64 {s}, ptr {s}\n", .{ inext, i_slot });
        try self.emit("  br label %{s}\n", .{cond_l});
        self.startBlock(ok_l);
        try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
        try self.emit("  br label %{s}\n", .{done_l});
        self.startBlock(bad_l);
        try self.emit("  store i1 0, ptr {s}\n", .{res_slot});
        try self.emit("  br label %{s}\n", .{done_l});
        self.startBlock(done_l);
        const out = try self.newTemp();
        try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_slot });
        return out;
    }

    fn emitUtf8CharCount(self: *Gen, ptr: []const u8, len: []const u8) ![]const u8 {
        const i_slot = try self.newAlloca("i64");
        const cnt_slot = try self.newAlloca("i64");
        try self.emit("  store i64 0, ptr {s}\n  store i64 0, ptr {s}\n", .{ i_slot, cnt_slot });
        const cond_l = try self.newLabel();
        const body_l = try self.newLabel();
        const done_l = try self.newLabel();
        try self.emit("  br label %{s}\n", .{cond_l});
        self.startBlock(cond_l);
        const idxc = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ idxc, i_slot });
        const more = try self.newTemp();
        try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ more, idxc, len });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_l, done_l });
        self.startBlock(body_l);
        const p0 = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ p0, ptr, idxc });
        const b8 = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ b8, p0 });
        const b = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b, b8 });
        const mask = try self.newTemp();
        try self.emit("  {s} = and i32 {s}, 192\n", .{ mask, b });
        const cont = try self.newTemp();
        try self.emit("  {s} = icmp eq i32 {s}, 128\n", .{ cont, mask });
        const cnt = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ cnt, cnt_slot });
        const inc = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ inc, cnt });
        const ncnt = try self.newTemp();
        try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ ncnt, cont, cnt, inc });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ ncnt, cnt_slot });
        const ni = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ ni, idxc });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ ni, i_slot });
        try self.emit("  br label %{s}\n", .{cond_l});
        self.startBlock(done_l);
        const out = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ out, cnt_slot });
        return out;
    }

    const StrParts = struct { ptr: []const u8, len: []const u8 };

    fn genStrParts(self: *Gen, arg: *const ast.Expr) !StrParts {
        const at = self.checked.exprType(arg);
        const val = if (at == .array) try self.genArrayDecay(arg, .str) else try self.genExpr(arg);
        const lt = if (at == .array) "%klang.str" else try self.llvmTypeAlloc(at);
        const p = try self.newTemp();
        const l = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p, lt, val.repr, l, lt, val.repr });
        return .{ .ptr = p, .len = l };
    }

    fn genReceiverStrParts(self: *Gen, receiver: *const ast.Expr) !StrParts {
        // std.string.String / std.string.Text receivers store their byte buffer
        // in field 0 as a {ptr, len} slice; unwrap that, then split ptr/len.
        const rt = self.checked.exprType(receiver);
        const rv = try self.genExpr(receiver);
        const rlt = try self.llvmTypeAlloc(rt);
        const f0 = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ f0, rlt, rv.repr });
        const inner_lt = try self.llvmTypeAlloc(rt.struct_t.fields[0].ty.*);
        const p = try self.newTemp();
        const l = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p, inner_lt, f0, l, inner_lt, f0 });
        return .{ .ptr = p, .len = l };
    }

    fn emitResultValue(self: *Gen, expr: *const ast.Expr, ok_valid: ?[]const u8, ok_repr: []const u8, ok_ty: Type, err_name: []const u8) !Val {
        const result_ty = self.checked.exprType(expr);
        const rlt = try self.llvmTypeAlloc(result_ty);
        const tag = try self.newTemp();
        if (ok_valid) |v| {
            try self.emit("  {s} = select i1 {s}, i8 0, i8 1\n", .{ tag, v });
        } else {
            try self.emit("  {s} = add i8 0, 0\n", .{tag});
        }
        const r0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ r0, rlt, tag });
        var r1 = r0;
        if (ok_ty != .void) {
            const olt = try self.llvmTypeAlloc(ok_ty);
            r1 = try self.newTemp();
            try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, rlt, r0, olt, ok_repr });
        }
        const err_id = self.checked.errorTagId(err_name) orelse 0;
        const r2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ r2, rlt, r1, err_id });
        return .{ .repr = r2, .ty = result_ty };
    }

    fn emitAllocResult(self: *Gen, expr: *const ast.Expr, tag: []const u8, ok_repr: []const u8, ok_ty: Type) !Val {
        const result_ty = self.checked.exprType(expr);
        const rlt = try self.llvmTypeAlloc(result_ty);
        const r0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ r0, rlt, tag });
        var r1 = r0;
        if (ok_ty != .void) {
            const olt = try self.llvmTypeAlloc(ok_ty);
            r1 = try self.newTemp();
            try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, rlt, r0, olt, ok_repr });
        }
        const err_id = self.checked.errorTagId("OutOfMemory") orelse 0;
        const r2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ r2, rlt, r1, err_id });
        return .{ .repr = r2, .ty = result_ty };
    }

    fn genArrayDecay(self: *Gen, expr: *const ast.Expr, target: Type) !Val {
        const arr_ty = self.checked.exprType(expr);
        var ptr: []const u8 = undefined;
        const is_lv = switch (expr.kind) {
            .ident, .field => true,
            .unary => |u| u.op == .deref,
            .index => |ix| ix.index.kind != .range,
            else => false,
        };
        if (is_lv) {
            const lv = try self.genAddr(expr);
            ptr = lv.ptr;
        } else {
            const v = try self.genExpr(expr);
            ptr = try self.materialize(v);
        }
        const target_lt = if (target == .str) "%klang.str" else "%klang.slice";
        const s0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n", .{ s0, target_lt, ptr });
        const s1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i64 {d}, 1\n", .{ s1, target_lt, s0, arr_ty.array.len });
        return .{ .repr = s1, .ty = target };
    }

    fn genArgVal(self: *Gen, expr: *const ast.Expr, target: Type) !Val {
        const actual = self.checked.exprType(expr);
        if (actual == .array and (target == .slice or target == .str)) {
            return self.genArrayDecay(expr, target);
        }
        return self.genExpr(expr);
    }

    fn genArgs(self: *Gen, f: *const sema.FuncInfo, args: []const *ast.Expr) ![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (args, 0..) |arg, i| {
            if (i > 0) try buf.appendSlice(self.allocator, ", ");
            const val = try self.genArgVal(arg, f.params[i]);
            const lt = try self.llvmTypeAlloc(f.params[i]);
            try buf.print(self.allocator, "{s} {s}", .{ lt, val.repr });
        }
        return buf.toOwnedSlice(self.allocator);
    }

    fn genCall(self: *Gen, expr: *const ast.Expr, callee: []const u8, args: []const *ast.Expr) anyerror!Val {
        const target = self.checked.call_targets.get(expr).?;
        switch (target) {
            .async_map => |out_elem| return try self.genAsyncMap(expr, args, out_elem),
            .async_and_then => |out_elem| return try self.genAsyncAndThen(expr, args, out_elem),
            .async_join => |tuple_ty| return try self.genAsyncJoin(expr, args, tuple_ty),
            .async_race => |elem| return try self.genAsyncRace(expr, args, elem),
            else => {},
        }
        switch (target) {
            .user => |symbol| {
                const f = self.checked.lookupFuncBySymbol(symbol).?;
                if (f.is_varargs) {
                    const fixed_str = try self.genArgs(f, args[0..f.params.len]);
                    var buf: std.ArrayList(u8) = .empty;
                    if (fixed_str.len > 0) try buf.appendSlice(self.allocator, fixed_str);
                    for (args[f.params.len..]) |arg| {
                        if (buf.items.len > 0) try buf.appendSlice(self.allocator, ", ");
                        const v = try self.genExpr(arg);
                        const at = self.checked.exprType(arg);
                        switch (at) {
                            .int => |it| {
                                if (it.bits < 32) {
                                    const t = try self.newTemp();
                                    try self.emit("  {s} = {s} i{d} {s} to i32\n", .{ t, if (it.signed) "sext" else "zext", it.bits, v.repr });
                                    try buf.print(self.allocator, "i32 {s}", .{t});
                                } else {
                                    const lt = try self.llvmTypeAlloc(at);
                                    try buf.print(self.allocator, "{s} {s}", .{ lt, v.repr });
                                }
                            },
                            .bool_t => {
                                const blt = try self.llvmTypeAlloc(.bool_t);
                                const t = try self.newTemp();
                                try self.emit("  {s} = zext {s} {s} to i32\n", .{ t, blt, v.repr });
                                try buf.print(self.allocator, "i32 {s}", .{t});
                            },
                            .float => |ft| {
                                if (ft.bits < 64) {
                                    const flt = try self.llvmTypeAlloc(at);
                                    const t = try self.newTemp();
                                    try self.emit("  {s} = fpext {s} {s} to double\n", .{ t, flt, v.repr });
                                    try buf.print(self.allocator, "double {s}", .{t});
                                } else {
                                    const lt = try self.llvmTypeAlloc(at);
                                    try buf.print(self.allocator, "{s} {s}", .{ lt, v.repr });
                                }
                            },
                            else => {
                                const lt = try self.llvmTypeAlloc(at);
                                try buf.print(self.allocator, "{s} {s}", .{ lt, v.repr });
                            },
                        }
                    }
                    return self.emitUserCall(f, buf.items);
                }
                const skip = args.len - f.params.len;
                const arg_str = try self.genArgs(f, args[skip..]);
                return self.emitUserCall(f, arg_str);
            },
            .func_value => |ft| {
                const slot = self.lookupVar(callee).?;
                const fv = try self.newTemp();
                try self.emit("  {s} = load %klang.fn, ptr {s}\n", .{ fv, slot.alloca });
                var buf: std.ArrayList(u8) = .empty;
                for (args, 0..) |arg, i| {
                    if (i > 0) try buf.appendSlice(self.allocator, ", ");
                    const val = try self.genArgVal(arg, ft.params[i]);
                    const lt = try self.llvmTypeAlloc(ft.params[i]);
                    try buf.print(self.allocator, "{s} {s}", .{ lt, val.repr });
                }
                return try self.invokeFnValue(fv, buf.items, ft.ret);
            },
            .func_ref => |symbol| {
                const result_ty = self.checked.exprType(expr);
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.fn zeroinitializer, ptr @{s}, 0\n", .{ t0, symbol });
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.fn {s}, ptr null, 1\n", .{ t1, t0 });
                return .{ .repr = t1, .ty = result_ty };
            },
            .builtin_panic => {
                const arg = args[0];
                const arg_ty = self.checked.exprType(arg);
                const is_u8_array = arg_ty == .array and isU8Type(arg_ty.array.elem.*);
                const val = if (is_u8_array) try self.genArrayDecay(arg, .str) else try self.genExpr(arg);
                const ty = if (is_u8_array) Type.str else arg_ty;
                try self.emitPanicValue(val, ty);
                try self.emit("  unreachable\n", .{});
                return .{ .repr = "", .ty = .void };
            },
            .inline_asm => |ia| {
                const operand_exprs = if (args.len >= 2) args[2..] else args[0..0];
                var call_args: std.ArrayList(u8) = .empty;
                var first_arg = true;
                for (operand_exprs, 0..) |op, oi| {
                    if (ia.output_index != null and oi == ia.output_index.?) continue;
                    const v = try self.genExpr(op);
                    const ot = self.checked.exprType(op);
                    const olt = try self.llvmTypeAlloc(ot);
                    if (!first_arg) try call_args.appendSlice(self.allocator, ", ");
                    first_arg = false;
                    try call_args.print(self.allocator, "{s} {s}", .{ olt, v.repr });
                }
                if (ia.output_index) |oi| {
                    const oty = ia.output_ty;
                    const olt = try self.llvmTypeAlloc(oty);
                    const res = try self.newTemp();
                    try self.emit("  {s} = call {s} asm sideeffect {s}, {s}({s})\n", .{ res, olt, ia.template, ia.constraints, call_args.items });
                    const lv = try self.genLVal(operand_exprs[oi]);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ olt, res, lv.ptr });
                    return .{ .repr = res, .ty = oty };
                }
                try self.emit("  call void asm sideeffect {s}, {s}({s})\n", .{ ia.template, ia.constraints, call_args.items });
                return .{ .repr = "", .ty = .void };
            },
            else => unreachable,
        }
    }

    fn emitUserCall(self: *Gen, f: *const sema.FuncInfo, arg_str: []const u8) !Val {
        const full = if ((f.is_extern and !f.is_extern_klang) or std.mem.eql(u8, f.name, "main"))
            arg_str
        else if (arg_str.len == 0)
            "ptr null"
        else
            try std.fmt.allocPrint(self.allocator, "ptr null, {s}", .{arg_str});
        if (f.is_varargs) {
            var ft: std.ArrayList(u8) = .empty;
            try ft.appendSlice(self.allocator, "(");
            for (f.params, 0..) |pt, pi| {
                if (pi > 0) try ft.appendSlice(self.allocator, ", ");
                const plt = try self.llvmTypeAlloc(pt);
                try ft.appendSlice(self.allocator, plt);
            }
            if (f.params.len > 0) try ft.appendSlice(self.allocator, ", ");
            try ft.appendSlice(self.allocator, "...)");
            if (f.ret == .void) {
                try self.emit("  call void {s} @{s}({s})\n", .{ ft.items, f.symbol, full });
                return .{ .repr = "", .ty = .void };
            }
            const rt = try self.llvmTypeAlloc(f.ret);
            const t = try self.newTemp();
            try self.emit("  {s} = call {s} {s} @{s}({s})\n", .{ t, rt, ft.items, f.symbol, full });
            return .{ .repr = t, .ty = f.ret };
        }
        if (f.ret == .void) {
            try self.emit("  call void @{s}({s})\n", .{ f.symbol, full });
            return .{ .repr = "", .ty = .void };
        }
        const rt = try self.llvmTypeAlloc(f.ret);
        const t = try self.newTemp();
        try self.emit("  {s} = call {s} @{s}({s})\n", .{ t, rt, f.symbol, full });
        return .{ .repr = t, .ty = f.ret };
    }

    fn invokeFnValue(self: *Gen, fv_repr: []const u8, args_str: []const u8, ret_ty: Type) !Val {
        const code = try self.newTemp();
        try self.emit("  {s} = extractvalue %klang.fn {s}, 0\n", .{ code, fv_repr });
        const env = try self.newTemp();
        try self.emit("  {s} = extractvalue %klang.fn {s}, 1\n", .{ env, fv_repr });
        const full = if (args_str.len == 0)
            try std.fmt.allocPrint(self.allocator, "ptr {s}", .{env})
        else
            try std.fmt.allocPrint(self.allocator, "ptr {s}, {s}", .{ env, args_str });
        if (ret_ty == .void) {
            try self.emit("  call void {s}({s})\n", .{ code, full });
            return .{ .repr = "", .ty = .void };
        }
        const rt = try self.llvmTypeAlloc(ret_ty);
        const t = try self.newTemp();
        try self.emit("  {s} = call {s} {s}({s})\n", .{ t, rt, code, full });
        return .{ .repr = t, .ty = ret_ty };
    }

    fn genChannelInner(self: *Gen, receiver: *const ast.Expr) anyerror![]const u8 {
        const rty = self.checked.exprType(receiver);
        const si = if (rty == .pointer) rty.pointer.elem.struct_t else rty.struct_t;
        const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
        var base_ptr: []const u8 = undefined;
        if (rty == .pointer) {
            const rv = try self.genExpr(receiver);
            base_ptr = rv.repr;
        } else {
            const lv = try self.genLVal(receiver);
            base_ptr = lv.ptr;
        }
        const f0 = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, struct_lt, base_ptr });
        const inner = try self.newTemp();
        try self.emit("  {s} = load ptr, ptr {s}\n", .{ inner, f0 });
        return inner;
    }

    fn genMethodCall(self: *Gen, expr: *const ast.Expr, receiver: *const ast.Expr, name: []const u8, raw_args: []const *ast.Expr) anyerror!Val {
        _ = name;
        var target = self.checked.call_targets.get(expr).?;
        var args = raw_args;
        var unmanaged_alloc: ?[]const u8 = null;
        switch (target) {
            .array_list_unmanaged_init => |elem| {
                _ = elem;
                const list_ty = self.checked.exprType(expr);
                const lt = try self.llvmTypeAlloc(list_ty);
                const slot = try self.newAlloca(lt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ lt, slot });
                const t = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, lt, slot });
                return .{ .repr = t, .ty = list_ty };
            },
            .array_list_unmanaged_append => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_append = elem };
                args = args[1..];
            },
            .array_list_unmanaged_append_slice => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_append_slice = elem };
                args = args[1..];
            },
            .array_list_unmanaged_deinit => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_deinit = elem };
            },
            .array_list_unmanaged_to_owned => |elem| target = .{ .array_list_to_owned = elem },
            .array_list_unmanaged_insert => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_insert = elem };
                args = args[1..];
            },
            .array_list_unmanaged_ordered_remove => |elem| {
                target = .{ .array_list_ordered_remove = elem };
                args = args[1..];
            },
            .array_list_unmanaged_swap_remove => |elem| {
                target = .{ .array_list_swap_remove = elem };
                args = args[1..];
            },
            .array_list_unmanaged_ensure_total => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_ensure_total_capacity = elem };
                args = args[1..];
            },
            .array_list_unmanaged_ensure_unused => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_ensure_unused_capacity = elem };
                args = args[1..];
            },
            .array_list_unmanaged_resize => |elem| {
                unmanaged_alloc = (try self.genExpr(args[0])).repr;
                target = .{ .array_list_resize = elem };
                args = args[1..];
            },
            .array_list_unmanaged_shrink => |elem| {
                target = .{ .array_list_shrink = elem };
                args = args[1..];
            },
            else => {},
        }
        switch (target) {
            .async_map => |out_elem| return try self.genAsyncMap(expr, args, out_elem),
            .async_and_then => |out_elem| return try self.genAsyncAndThen(expr, args, out_elem),
            .async_join => |tuple_ty| return try self.genAsyncJoin(expr, args, tuple_ty),
            .async_race => |elem| return try self.genAsyncRace(expr, args, elem),
            else => {},
        }
        switch (target) {
            .enum_to_int => {
                const arg = if (receiver.kind == .ident and self.lookupVar(receiver.kind.ident) == null) args[0] else receiver;
                const rv = try self.genExpr(arg);
                return .{ .repr = rv.repr, .ty = self.checked.exprType(expr) };
            },
            .enum_from_int => |e| {
                const arg = args[0];
                const av = try self.genExpr(arg);
                const at = self.checked.exprType(arg);
                var int_repr = av.repr;
                if (at == .int and at.int.bits != e.backing.bits) {
                    const t = try self.newTemp();
                    if (at.int.bits < e.backing.bits) {
                        try self.emit("  {s} = {s} i{d} {s} to i{d}\n", .{ t, if (at.int.signed) "sext" else "zext", at.int.bits, int_repr, e.backing.bits });
                    } else {
                        try self.emit("  {s} = trunc i{d} {s} to i{d}\n", .{ t, at.int.bits, int_repr, e.backing.bits });
                    }
                    int_repr = t;
                }
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const slot = try self.newAlloca(rlt);
                const tag_lt = try self.llvmTypeAlloc(.{ .int = e.backing });
                const done_lbl = try self.newLabel();
                for (e.fields) |ef| {
                    const cmp = try self.newTemp();
                    try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ cmp, tag_lt, int_repr, ef.value });
                    const hit_lbl = try self.newLabel();
                    const miss_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, hit_lbl, miss_lbl });
                    self.startBlock(hit_lbl);
                    const r0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ r0, rlt });
                    const r1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, {s} {d}, 1\n", .{ r1, rlt, r0, tag_lt, ef.value });
                    try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ rlt, r1, slot, done_lbl });
                    self.startBlock(miss_lbl);
                }
                const e0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
                const err_id = self.checked.errorTagId("Overflow") orelse 0;
                const e1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ e1, rlt, e0, err_id });
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ rlt, e1, slot, done_lbl });
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, slot });
                return .{ .repr = out, .ty = result_ty };
            },
            .inline_asm => return self.genCall(expr, "", args),
            .build_standard_target, .build_add_executable, .build_install_artifact, .build_link_lib => return self.genBuildCall(expr, target, args),
            .array_list_unmanaged_init, .array_list_unmanaged_append, .array_list_unmanaged_append_slice, .array_list_unmanaged_deinit, .array_list_unmanaged_to_owned, .array_list_unmanaged_insert, .array_list_unmanaged_ordered_remove, .array_list_unmanaged_swap_remove, .array_list_unmanaged_ensure_total, .array_list_unmanaged_ensure_unused, .array_list_unmanaged_resize, .array_list_unmanaged_shrink => unreachable,
            .optional_is_some, .optional_is_none => {
                const opt_val = try self.genExpr(args[0]);
                const ot = self.checked.exprType(args[0]);
                const opt_lt = try self.llvmTypeAlloc(ot);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt_val.repr });
                const res = try self.newTemp();
                if (target == .optional_is_some) {
                    try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ res, tag });
                } else {
                    try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ res, tag });
                }
                return .{ .repr = res, .ty = .bool_t };
            },
            .optional_map_or => {
                const opt_val = try self.genExpr(args[0]);
                const ot = self.checked.exprType(args[0]);
                const payload = ot.optional_t.payload.*;
                const opt_lt = try self.llvmTypeAlloc(ot);
                const plt = try self.payloadType(payload);
                const out_ty = self.checked.exprType(expr);
                const out_lt = try self.llvmTypeAlloc(out_ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt_val.repr });
                const some_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ some_val, opt_lt, opt_val.repr });
                const def_val = try self.genArgVal(args[1], out_ty);
                const fv = try self.genExpr(args[2]);
                const res_ptr = try self.newAlloca(out_lt);
                const is_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ is_some, tag });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const mapped = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ plt, some_val }), out_ty);
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ out_lt, mapped.repr, res_ptr, merge_lbl });
                self.startBlock(none_lbl);
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ out_lt, def_val.repr, res_ptr, merge_lbl });
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, out_lt, res_ptr });
                return .{ .repr = out, .ty = out_ty };
            },
            .optional_unwrap_or => {
                const opt_val = try self.genExpr(args[0]);
                const ot = self.checked.exprType(args[0]);
                const payload = ot.optional_t.payload.*;
                const opt_lt = try self.llvmTypeAlloc(ot);
                const plt = try self.payloadType(payload);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt_val.repr });
                const some_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ some_val, opt_lt, opt_val.repr });
                const def_val = try self.genArgVal(args[1], payload);
                const res_ptr = try self.newAlloca(plt);
                const is_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ is_some, tag });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ plt, some_val, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ plt, def_val.repr, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, plt, res_ptr });
                return .{ .repr = out, .ty = payload };
            },
            .optional_map => {
                const opt_val = try self.genExpr(args[0]);
                const ot = self.checked.exprType(args[0]);
                const payload = ot.optional_t.payload.*;
                const opt_lt = try self.llvmTypeAlloc(ot);
                const plt = try self.payloadType(payload);
                const fv = try self.genExpr(args[1]);
                const result_ty = self.checked.exprType(expr);
                const ret_ty = result_ty.optional_t.payload.*;
                const ret_lt = try self.payloadType(ret_ty);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt_val.repr });
                const some_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ some_val, opt_lt, opt_val.repr });
                const is_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ is_some, tag });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                const mapped_val = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ plt, some_val }), ret_ty);
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ r0, rlt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, rlt, r0, ret_lt, mapped_val.repr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .result_is_ok, .result_is_err => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const in_lt = try self.llvmTypeAlloc(rt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const res = try self.newTemp();
                if (target == .result_is_ok) {
                    try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ res, tag });
                } else {
                    try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ res, tag });
                }
                return .{ .repr = res, .ty = .bool_t };
            },
            .result_unwrap_or => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const ok_ty = rt.result_t.ok.*;
                const in_lt = try self.llvmTypeAlloc(rt);
                const ok_lt = try self.payloadType(ok_ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const ok_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_val, in_lt, r_val.repr });
                const def_val = try self.genArgVal(args[1], ok_ty);
                const res_ptr = try self.newAlloca(ok_lt);
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ ok_lt, ok_val, res_ptr, merge_lbl });
                self.startBlock(err_lbl);
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ ok_lt, def_val.repr, res_ptr, merge_lbl });
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, ok_lt, res_ptr });
                return .{ .repr = out, .ty = ok_ty };
            },
            .result_to_optional => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const ok_ty = rt.result_t.ok.*;
                const in_lt = try self.llvmTypeAlloc(rt);
                const ok_lt = try self.payloadType(ok_ty);
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const ok_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_val, in_lt, r_val.repr });
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, none_lbl });
                self.startBlock(ok_lbl);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ o1, rlt, o0, ok_lt, ok_val, rlt, o1, res_ptr, merge_lbl });
                self.startBlock(none_lbl);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n  br label %{s}\n", .{ rlt, res_ptr, merge_lbl });
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .result_map => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const ok_ty = rt.result_t.ok.*;
                const err_ty = rt.result_t.err.*;
                const in_lt = try self.llvmTypeAlloc(rt);
                const ok_lt = try self.payloadType(ok_ty);
                const err_lt = try self.payloadType(err_ty);
                const fv = try self.genExpr(args[1]);
                const result_ty = self.checked.exprType(expr);
                const ret_ty = result_ty.result_t.ok.*;
                const ret_lt = try self.payloadType(ret_ty);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const ok_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_val, in_lt, r_val.repr });
                const err_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ err_val, in_lt, r_val.repr });
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const mapped_val = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ ok_lt, ok_val }), ret_ty);
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ r0, rlt });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, rlt, r0, ret_lt, mapped_val.repr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, r1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const e0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
                const e1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 2\n", .{ e1, rlt, e0, err_lt, err_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, e1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .result_map_err => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const ok_ty = rt.result_t.ok.*;
                const err_ty = rt.result_t.err.*;
                const in_lt = try self.llvmTypeAlloc(rt);
                const ok_lt = try self.payloadType(ok_ty);
                const err_lt = try self.payloadType(err_ty);
                const fv = try self.genExpr(args[1]);
                const result_ty = self.checked.exprType(expr);
                const ret_ty = result_ty.result_t.err.*;
                const ret_lt = try self.payloadType(ret_ty);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const ok_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_val, in_lt, r_val.repr });
                const err_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ err_val, in_lt, r_val.repr });
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o1, rlt, o0, ok_lt, ok_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, o1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const mapped_val = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ err_lt, err_val }), ret_ty);
                const e0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
                const e1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 2\n", .{ e1, rlt, e0, ret_lt, mapped_val.repr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, e1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .result_or_else => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const ok_ty = rt.result_t.ok.*;
                const err_ty = rt.result_t.err.*;
                const in_lt = try self.llvmTypeAlloc(rt);
                const ok_lt = try self.payloadType(ok_ty);
                const err_lt = try self.payloadType(err_ty);
                const fv = try self.genExpr(args[1]);
                const f_ret_ty = self.checked.exprType(args[1]).func_t.ret;
                const f_ret_lt = try self.llvmTypeAlloc(f_ret_ty);
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const out_err_lt = try self.payloadType(result_ty.result_t.err.*);
                const res_ptr = try self.newAlloca(rlt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const ok_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_val, in_lt, r_val.repr });
                const err_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ err_val, in_lt, r_val.repr });
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o1, rlt, o0, ok_lt, ok_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, o1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const fv_ret = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ err_lt, err_val }), f_ret_ty);
                const ftag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ftag, f_ret_lt, fv_ret.repr });
                const fok = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ fok, f_ret_lt, fv_ret.repr });
                const ferr = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ ferr, f_ret_lt, fv_ret.repr });
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ t0, rlt, ftag });
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ t1, rlt, t0, ok_lt, fok });
                const t2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 2\n", .{ t2, rlt, t1, out_err_lt, ferr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, t2, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .result_context => {
                const r_val = try self.genExpr(args[0]);
                const rt = self.checked.exprType(args[0]);
                const ok_ty = rt.result_t.ok.*;
                const in_lt = try self.llvmTypeAlloc(rt);
                const ok_lt = try self.payloadType(ok_ty);
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const ctx_ty = result_ty.result_t.err.*;
                const ctx_lt = try self.payloadType(ctx_ty);
                const ctx_val = try self.genArgVal(args[1], ctx_ty);
                const res_ptr = try self.newAlloca(rlt);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, in_lt, r_val.repr });
                const ok_val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_val, in_lt, r_val.repr });
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o1, rlt, o0, ok_lt, ok_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, o1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const e0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
                const e1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 2\n", .{ e1, rlt, e0, ctx_lt, ctx_val.repr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, e1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_zip => {
                const result_ty = self.checked.exprType(expr);
                const si = result_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const lt = try self.llvmTypeAlloc(result_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const ptr = try self.newAlloca(lt);
                try self.emitInitIterSource(ptr, struct_lt, info.a, args[0]);
                try self.emitInitIterSource(ptr, struct_lt, info.b.?, args[1]);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_enumerate => {
                const result_ty = self.checked.exprType(expr);
                const si = result_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const lt = try self.llvmTypeAlloc(result_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const ptr = try self.newAlloca(lt);
                try self.emitInitIterSource(ptr, struct_lt, info.a, args[0]);
                const pos_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ pos_ptr, struct_lt, ptr, info.extra_field });
                try self.emit("  store i64 0, ptr {s}\n", .{pos_ptr});
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_filter, .iter_map => {
                const result_ty = self.checked.exprType(expr);
                const si = result_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const lt = try self.llvmTypeAlloc(result_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const ptr = try self.newAlloca(lt);
                try self.emitInitIterSource(ptr, struct_lt, info.a, args[0]);
                const fn_val = try self.genExpr(args[1]);
                const fn_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ fn_ptr, struct_lt, ptr, info.extra_field });
                try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fn_val.repr, fn_ptr });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_take, .iter_skip => {
                const result_ty = self.checked.exprType(expr);
                const si = result_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const lt = try self.llvmTypeAlloc(result_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const ptr = try self.newAlloca(lt);
                try self.emitInitIterSource(ptr, struct_lt, info.a, args[0]);
                const count_val = try self.genExpr(args[1]);
                const count64 = try self.toI64(count_val);
                const count_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 {d}\n", .{ count_ptr, struct_lt, ptr, info.extra_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ count64, count_ptr });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_fold => |rf| {
                const si = rf.iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const iter_lt = try self.llvmTypeAlloc(rf.iter_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const state_ptr = try self.newAlloca(iter_lt);
                try self.emitInitIterSource(state_ptr, struct_lt, info.a, args[0]);
                const acc_lt = try self.llvmTypeAlloc(rf.acc_ty);
                const acc_ptr = try self.newAlloca(acc_lt);
                const init_val = try self.genExpr(args[1]);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ acc_lt, init_val.repr, acc_ptr });
                const fn_val = try self.genExpr(args[2]);
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, rf.iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const elem_lt = try self.payloadType(info.elem.*);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ val, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, body_l, exit_l });
                self.startBlock(body_l);
                const acc = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ acc, acc_lt, acc_ptr });
                const next_acc = try self.invokeFnValue(fn_val.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}, {s} {s}", .{ acc_lt, acc, elem_lt, val }), rf.acc_ty);
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ acc_lt, next_acc.repr, acc_ptr, cond_l });
                self.startBlock(exit_l);
                const res = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ res, acc_lt, acc_ptr });
                return .{ .repr = res, .ty = rf.acc_ty };
            },
            .iter_any, .iter_all => {
                const is_any = target == .iter_any;
                const iter_ty = if (is_any) target.iter_any.iter_ty else target.iter_all.iter_ty;
                const si = iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const iter_lt = try self.llvmTypeAlloc(iter_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const state_ptr = try self.newAlloca(iter_lt);
                try self.emitInitIterSource(state_ptr, struct_lt, info.a, args[0]);
                const res_ptr = try self.newAlloca("i1");
                try self.emit("  store i1 {s}, ptr {s}\n", .{ if (is_any) "0" else "1", res_ptr });
                const fn_val = try self.genExpr(args[1]);
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const hit_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const elem_lt = try self.payloadType(info.elem.*);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ val, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, body_l, exit_l });
                self.startBlock(body_l);
                const pred = try self.invokeFnValue(fn_val.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ elem_lt, val }), .bool_t);
                if (is_any) {
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ pred.repr, hit_l, cond_l });
                } else {
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ pred.repr, cond_l, hit_l });
                }
                self.startBlock(hit_l);
                try self.emit("  store i1 {s}, ptr {s}\n  br label %{s}\n", .{ if (is_any) "1" else "0", res_ptr, exit_l });
                self.startBlock(exit_l);
                const res = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ res, res_ptr });
                return .{ .repr = res, .ty = .bool_t };
            },
            .iter_count => |rc| {
                const si = rc.iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const iter_lt = try self.llvmTypeAlloc(rc.iter_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const state_ptr = try self.newAlloca(iter_lt);
                try self.emitInitIterSource(state_ptr, struct_lt, info.a, args[0]);
                const cnt_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{cnt_ptr});
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, rc.iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, body_l, exit_l });
                self.startBlock(body_l);
                const c = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ c, cnt_ptr });
                const nc = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ nc, c, nc, cnt_ptr, cond_l });
                self.startBlock(exit_l);
                const res = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ res, cnt_ptr });
                return .{ .repr = res, .ty = .{ .int = .{ .signed = false, .bits = 64 } } };
            },
            .iter_find, .iter_position => {
                const is_find = target == .iter_find;
                const iter_ty = if (is_find) target.iter_find.iter_ty else target.iter_position.iter_ty;
                const si = iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const iter_lt = try self.llvmTypeAlloc(iter_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const state_ptr = try self.newAlloca(iter_lt);
                try self.emitInitIterSource(state_ptr, struct_lt, info.a, args[0]);
                const elem_lt = try self.payloadType(info.elem.*);
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, res_ptr });
                const fn_val = try self.genExpr(args[1]);
                const idx_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{idx_ptr});
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const next_l = try self.newLabel();
                const found_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ val, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, body_l, exit_l });
                self.startBlock(body_l);
                const pred = try self.invokeFnValue(fn_val.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ elem_lt, val }), .bool_t);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ pred.repr, found_l, next_l });
                self.startBlock(next_l);
                const idx = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ idx, idx_ptr });
                const nidx = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ nidx, idx, nidx, idx_ptr, cond_l });
                self.startBlock(found_l);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                if (is_find) {
                    try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o1, rlt, o0, elem_lt, val });
                } else {
                    const fidx = try self.newTemp();
                    try self.emit("  {s} = load i64, ptr {s}\n", .{ fidx, idx_ptr });
                    try self.emit("  {s} = insertvalue {s} {s}, i64 {s}, 1\n", .{ o1, rlt, o0, fidx });
                }
                try self.emit("  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ rlt, o1, res_ptr, exit_l });
                self.startBlock(exit_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_last => {
                const iter_ty = target.iter_last.iter_ty;
                const si = iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const iter_lt = try self.llvmTypeAlloc(iter_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const state_ptr = try self.newAlloca(iter_lt);
                try self.emitInitIterSource(state_ptr, struct_lt, info.a, args[0]);
                const elem_lt = try self.payloadType(info.elem.*);
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, res_ptr });
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ val, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, body_l, exit_l });
                self.startBlock(body_l);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ o1, rlt, o0, elem_lt, val, rlt, o1, res_ptr, cond_l });
                self.startBlock(exit_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_nth => {
                const iter_ty = target.iter_nth.iter_ty;
                const si = iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const iter_lt = try self.llvmTypeAlloc(iter_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const state_ptr = try self.newAlloca(iter_lt);
                try self.emitInitIterSource(state_ptr, struct_lt, info.a, args[0]);
                const elem_lt = try self.payloadType(info.elem.*);
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, res_ptr });
                const n_val = try self.genExpr(args[1]);
                const n64 = try self.toI64(n_val);
                const idx_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{idx_ptr});
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const next_l = try self.newLabel();
                const found_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ val, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, body_l, exit_l });
                self.startBlock(body_l);
                const idx = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ idx, idx_ptr });
                const eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ eq, idx, n64, eq, found_l, next_l });
                self.startBlock(next_l);
                const nidx = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ nidx, idx, nidx, idx_ptr, cond_l });
                self.startBlock(found_l);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, rlt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ o1, rlt, o0, elem_lt, val, rlt, o1, res_ptr, exit_l });
                self.startBlock(exit_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .iter_to_slice => {
                const iter_ty = self.checked.exprType(args[1]);
                const si = iter_ty.struct_t;
                const info = self.checked.iter_infos.get(si).?;
                const elem_lt = try self.payloadType(info.elem.*);
                const size_align = try self.typeSizeAlign(info.elem.*);
                const elem_size: i64 = if (size_align.size == 0) 1 else @intCast(size_align.size);
                const alloc_val = try self.genExpr(args[0]);
                const iter_lt = try self.llvmTypeAlloc(iter_ty);
                const state_ptr = switch (args[1].kind) {
                    .ident, .field, .index => (try self.genAddr(args[1])).ptr,
                    else => blk: {
                        const v = try self.genExpr(args[1]);
                        const slot = try self.newAlloca(iter_lt);
                        try self.emit("  store {s} {s}, ptr {s}\n", .{ iter_lt, v.repr, slot });
                        break :blk slot;
                    },
                };
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res_ptr = try self.newAlloca(rlt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, res_ptr });
                const buf_ptr = try self.newAlloca("ptr");
                const old_ptr = try self.newAlloca("ptr");
                const raw_ptr = try self.newAlloca("ptr");
                const len_ptr = try self.newAlloca("i64");
                const cap_ptr = try self.newAlloca("i64");
                try self.emit("  store ptr null, ptr {s}\n  store i64 0, ptr {s}\n  store i64 0, ptr {s}\n", .{ buf_ptr, len_ptr, cap_ptr });
                const cond_l = try self.newLabel();
                const have_l = try self.newLabel();
                const none_l = try self.newLabel();
                const grow_l = try self.newLabel();
                const alloc_l = try self.newLabel();
                const realloc_l = try self.newLabel();
                const realloc_ok_l = try self.newLabel();
                const grow_merge_l = try self.newLabel();
                const grow_ok_l = try self.newLabel();
                const store_l = try self.newLabel();
                const fail_l = try self.newLabel();
                const free_l = try self.newLabel();
                const fail_done_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const opt = try self.emitIterNextAt(state_ptr, iter_ty, info);
                const opt_lt = try self.llvmTypeAlloc(opt.ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, opt_lt, opt.repr });
                const val = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ val, opt_lt, opt.repr });
                const some = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 1\n  br i1 {s}, label %{s}, label %{s}\n", .{ some, tag, some, have_l, none_l });
                self.startBlock(have_l);
                const len_v = try self.newTemp();
                const cap_v = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n  {s} = load i64, ptr {s}\n", .{ len_v, len_ptr, cap_v, cap_ptr });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ need_grow, len_v, cap_v, need_grow, grow_l, store_l });
                self.startBlock(grow_l);
                const cap_cur = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cap_cur, cap_ptr });
                const zero_cap = try self.newTemp();
                const dbl_cap = try self.newTemp();
                const new_cap = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n  {s} = mul i64 {s}, 2\n  {s} = select i1 {s}, i64 4, i64 {s}\n", .{ zero_cap, cap_cur, dbl_cap, cap_cur, new_cap, zero_cap, dbl_cap });
                const end_gep = try self.newTemp();
                const bytes = try self.newTemp();
                const zero_bytes = try self.newTemp();
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n  {s} = ptrtoint ptr {s} to i64\n  {s} = icmp eq i64 {s}, 0\n  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ end_gep, elem_lt, new_cap, bytes, end_gep, zero_bytes, bytes, alloc_bytes, zero_bytes, bytes });
                const buf_v = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n  store ptr {s}, ptr {s}\n", .{ buf_v, buf_ptr, buf_v, old_ptr });
                const buf_null = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n  br i1 {s}, label %{s}, label %{s}\n", .{ buf_null, buf_v, buf_null, alloc_l, realloc_l });
                self.startBlock(alloc_l);
                const raw_a = try self.emitAllocBytes(alloc_val.repr, alloc_bytes);
                try self.emit("  store ptr {s}, ptr {s}\n  br label %{s}\n", .{ raw_a, raw_ptr, grow_merge_l });
                self.startBlock(realloc_l);
                const raw_r = try self.emitReallocBytes(alloc_val.repr, buf_v, alloc_bytes);
                try self.emit("  store ptr {s}, ptr {s}\n", .{ raw_r, raw_ptr });
                const re_ok = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n  br i1 {s}, label %{s}, label %{s}\n", .{ re_ok, raw_r, re_ok, realloc_ok_l, grow_merge_l });
                self.startBlock(realloc_ok_l);
                try self.emit("  store ptr {s}, ptr {s}\n  br label %{s}\n", .{ raw_r, buf_ptr, grow_merge_l });
                self.startBlock(grow_merge_l);
                const raw_v = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw_v, raw_ptr });
                const raw_null = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n  br i1 {s}, label %{s}, label %{s}\n", .{ raw_null, raw_v, raw_null, fail_l, grow_ok_l });
                self.startBlock(grow_ok_l);
                try self.emit("  store ptr {s}, ptr {s}\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ raw_v, buf_ptr, new_cap, cap_ptr, store_l });
                self.startBlock(fail_l);
                const old_v = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_v, old_ptr });
                const old_null = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n  br i1 {s}, label %{s}, label %{s}\n", .{ old_null, old_v, old_null, fail_done_l, free_l });
                self.startBlock(free_l);
                try self.emitFreePtr(alloc_val.repr, old_v);
                try self.emit("  br label %{s}\n", .{fail_done_l});
                self.startBlock(fail_done_l);
                const e0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
                const err_id = self.checked.errorTagId("OutOfMemory") orelse 0;
                const e1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ e1, rlt, e0, err_id, rlt, e1, res_ptr, done_l });
                self.startBlock(store_l);
                const buf_s = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ buf_s, buf_ptr });
                const cur_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cur_len, len_ptr });
                const elem_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ elem_ptr, elem_lt, buf_s, cur_len });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, val, elem_ptr });
                const next_len = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ next_len, cur_len, next_len, len_ptr, cond_l });
                self.startBlock(none_l);
                const final_buf = try self.newTemp();
                const final_len = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n  {s} = load i64, ptr {s}\n", .{ final_buf, buf_ptr, final_len, len_ptr });
                const sl0 = try self.newTemp();
                const sl1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ sl0, final_buf, sl1, sl0, final_len });
                const ok0 = try self.newTemp();
                const ok1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n  {s} = insertvalue {s} {s}, %klang.slice {s}, 1\n  store {s} {s}, ptr {s}\n  br label %{s}\n", .{ ok0, rlt, ok1, rlt, ok0, sl1, rlt, ok1, res_ptr, done_l });
                self.startBlock(done_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                _ = elem_size;
                return .{ .repr = out, .ty = result_ty };
            },
            .time_timestamp => {
                const t = try self.newTemp();
                try self.emit("  {s} = call i64 @time(ptr null)\n", .{t});
                return .{ .repr = t, .ty = .{ .int = .{ .signed = true, .bits = 64 } } };
            },
            .time_nano_timestamp, .time_millis => {
                const ts_ptr = try self.newAlloca("[2 x i64]");
                try self.emit("  store [2 x i64] zeroinitializer, ptr {s}\n", .{ts_ptr});
                const rc = try self.newTemp();
                try self.emit("  {s} = call i32 @timespec_get(ptr {s}, i32 1)\n", .{ rc, ts_ptr });
                const secp = try self.newTemp();
                try self.emit("  {s} = getelementptr [2 x i64], ptr {s}, i32 0, i32 0\n", .{ secp, ts_ptr });
                const sec = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ sec, secp });
                const nsecp = try self.newTemp();
                try self.emit("  {s} = getelementptr [2 x i64], ptr {s}, i32 0, i32 1\n", .{ nsecp, ts_ptr });
                const nsec32 = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ nsec32, nsecp });
                const nsec = try self.newTemp();
                try self.emit("  {s} = sext i32 {s} to i64\n", .{ nsec, nsec32 });
                const secns = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 1000000000\n", .{ secns, sec });
                const total = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ total, secns, nsec });
                if (target == .time_nano_timestamp) {
                    return .{ .repr = total, .ty = .{ .int = .{ .signed = true, .bits = 64 } } };
                }
                const ms = try self.newTemp();
                try self.emit("  {s} = sdiv i64 {s}, 1000000\n", .{ ms, total });
                return .{ .repr = ms, .ty = .{ .int = .{ .signed = true, .bits = 64 } } };
            },
            .time_sleep => {
                const ms = try self.genExpr(args[0]);
                const ms64 = try self.toI64(ms);
                const negative = try self.newTemp();
                try self.emit("  {s} = icmp slt i64 {s}, 0\n", .{ negative, ms64 });
                const fail_l = try self.newLabel();
                const ok_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ negative, fail_l, ok_l });
                self.startBlock(fail_l);
                const sleep_msg = try self.emitStrVal("std.time.sleep duration must be non-negative");
                try self.emitPanicValue(sleep_msg, .str);
                try self.emit("  unreachable\n", .{});
                self.startBlock(ok_l);
                if (self.windows) {
                    const ms32 = try self.newTemp();
                    try self.emit("  {s} = trunc i64 {s} to i32\n  call void @Sleep(i32 {s})\n", .{ ms32, ms64, ms32 });
                } else {
                    const usec = try self.newTemp();
                    try self.emit("  {s} = mul i64 {s}, 1000\n", .{ usec, ms64 });
                    const usec32 = try self.newTemp();
                    try self.emit("  {s} = trunc i64 {s} to i32\n  call i32 @usleep(i32 {s})\n", .{ usec32, usec, usec32 });
                }
                return .{ .repr = "", .ty = .void };
            },
            .string_index_of, .string_contains => {
                const is_index = target == .string_index_of;
                const v0 = try self.genExpr(args[0]);
                const v1 = try self.genExpr(args[1]);
                const t0 = self.checked.exprType(args[0]);
                const t1 = self.checked.exprType(args[1]);
                const lt0 = try self.llvmTypeAlloc(t0);
                const lt1 = try self.llvmTypeAlloc(t1);
                const p0 = try self.newTemp();
                const l0 = try self.newTemp();
                const p1 = try self.newTemp();
                const l1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p0, lt0, v0.repr, l0, lt0, v0.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p1, lt1, v1.repr, l1, lt1, v1.repr });
                const result_ty = self.checked.exprType(expr);
                const rlt: []const u8 = if (is_index) try self.llvmTypeAlloc(result_ty) else "i1";
                const res_ptr = try self.newAlloca(rlt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ rlt, res_ptr });
                const too_long = try self.newTemp();
                try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ too_long, l1, l0 });
                const scan_l = try self.newLabel();
                const body_l = try self.newLabel();
                const found_l = try self.newLabel();
                const next_l = try self.newLabel();
                const exit_l = try self.newLabel();
                const idx_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{idx_ptr});
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ too_long, exit_l, scan_l });
                self.startBlock(scan_l);
                const idx = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ idx, idx_ptr });
                const end = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ end, idx, l1 });
                const in_range = try self.newTemp();
                try self.emit("  {s} = icmp ule i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ in_range, end, l0, in_range, body_l, exit_l });
                self.startBlock(body_l);
                const ep = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ ep, p0, idx });
                const c = try self.newTemp();
                try self.emit("  {s} = call i32 @memcmp(ptr {s}, ptr {s}, i64 {s})\n", .{ c, ep, p1, l1 });
                const eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i32 {s}, 0\n  br i1 {s}, label %{s}, label %{s}\n", .{ eq, c, eq, found_l, next_l });
                self.startBlock(next_l);
                const nidx = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ nidx, idx, nidx, idx_ptr, scan_l });
                self.startBlock(found_l);
                if (is_index) {
                    const fidx = try self.newTemp();
                    try self.emit("  {s} = load i64, ptr {s}\n", .{ fidx, idx_ptr });
                    const o0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, rlt });
                    const o1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, i64 {s}, 1\n  store {s} {s}, ptr {s}\n", .{ o1, rlt, o0, fidx, rlt, o1, res_ptr });
                } else {
                    try self.emit("  store i1 1, ptr {s}\n", .{res_ptr});
                }
                try self.emit("  br label %{s}\n", .{exit_l});
                self.startBlock(exit_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .string_trim => {
                const v0 = try self.genExpr(args[0]);
                const t0 = self.checked.exprType(args[0]);
                const lt0 = try self.llvmTypeAlloc(t0);
                const p0 = try self.newTemp();
                const l0 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p0, lt0, v0.repr, l0, lt0, v0.repr });
                const start_ptr = try self.newAlloca("i64");
                const end_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n  store i64 {s}, ptr {s}\n", .{ start_ptr, l0, end_ptr });
                const scond_l = try self.newLabel();
                const sbody_l = try self.newLabel();
                const sincr_l = try self.newLabel();
                const sdone_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{scond_l});
                self.startBlock(scond_l);
                const s = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ s, start_ptr });
                const scmp = try self.newTemp();
                try self.emit("  {s} = icmp slt i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ scmp, s, l0, scmp, sbody_l, sdone_l });
                self.startBlock(sbody_l);
                const sep = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ sep, p0, s });
                const sch = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ sch, sep });
                const sws = try self.isSpaceByte(sch);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ sws, sincr_l, sdone_l });
                self.startBlock(sincr_l);
                const ns = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ ns, s, ns, start_ptr, scond_l });
                self.startBlock(sdone_l);
                const econd_l = try self.newLabel();
                const ebody_l = try self.newLabel();
                const edecr_l = try self.newLabel();
                const edone_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{econd_l});
                self.startBlock(econd_l);
                const e = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ e, end_ptr });
                const cs = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cs, start_ptr });
                const ecmp = try self.newTemp();
                try self.emit("  {s} = icmp sgt i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ ecmp, e, cs, ecmp, ebody_l, edone_l });
                self.startBlock(ebody_l);
                const eidx = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n", .{ eidx, e });
                const eep = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ eep, p0, eidx });
                const ech = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ ech, eep });
                const ews = try self.isSpaceByte(ech);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ews, edecr_l, edone_l });
                self.startBlock(edecr_l);
                const ne = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ ne, e, ne, end_ptr, econd_l });
                self.startBlock(edone_l);
                const fs = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ fs, start_ptr });
                const fe = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ fe, end_ptr });
                const flen = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, {s}\n", .{ flen, fe, fs });
                const fptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ fptr, p0, fs });
                const str_lt = try self.llvmTypeAlloc(.str);
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n", .{ r0, str_lt, fptr });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i64 {s}, 1\n", .{ r1, str_lt, r0, flen });
                return .{ .repr = r1, .ty = .str };
            },
            .string_eql, .string_starts_with, .string_ends_with => {
                const mode: u8 = if (target == .string_eql) 0 else if (target == .string_starts_with) 1 else 2;
                const v0 = try self.genExpr(args[0]);
                const v1 = try self.genExpr(args[1]);
                const t0 = self.checked.exprType(args[0]);
                const t1 = self.checked.exprType(args[1]);
                const lt0 = try self.llvmTypeAlloc(t0);
                const lt1 = try self.llvmTypeAlloc(t1);
                const p0 = try self.newTemp();
                const l0 = try self.newTemp();
                const p1 = try self.newTemp();
                const l1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p0, lt0, v0.repr, l0, lt0, v0.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ p1, lt1, v1.repr, l1, lt1, v1.repr });
                const res_ptr = try self.newAlloca("i1");
                try self.emit("  store i1 0, ptr {s}\n", .{res_ptr});
                const len_ok = try self.newTemp();
                if (mode == 0) {
                    try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ len_ok, l0, l1 });
                } else {
                    try self.emit("  {s} = icmp uge i64 {s}, {s}\n", .{ len_ok, l0, l1 });
                }
                const check_l = try self.newLabel();
                const cmp_l = try self.newLabel();
                const true_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ len_ok, check_l, exit_l });
                self.startBlock(check_l);
                const is_empty = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n  br i1 {s}, label %{s}, label %{s}\n", .{ is_empty, l1, is_empty, true_l, cmp_l });
                self.startBlock(cmp_l);
                var cmp_ptr = p0;
                if (mode == 2) {
                    const diff = try self.newTemp();
                    try self.emit("  {s} = sub i64 {s}, {s}\n", .{ diff, l0, l1 });
                    const ep = try self.newTemp();
                    try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ ep, p0, diff });
                    cmp_ptr = ep;
                }
                const c = try self.newTemp();
                try self.emit("  {s} = call i32 @memcmp(ptr {s}, ptr {s}, i64 {s})\n", .{ c, cmp_ptr, p1, l1 });
                const eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i32 {s}, 0\n  br i1 {s}, label %{s}, label %{s}\n", .{ eq, c, eq, true_l, exit_l });
                self.startBlock(true_l);
                try self.emit("  store i1 1, ptr {s}\n  br label %{s}\n", .{ res_ptr, exit_l });
                self.startBlock(exit_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_ptr });
                return .{ .repr = out, .ty = .bool_t };
            },
            .string_init => {
                const alloc_val = try self.genExpr(args[0]);
                const sp = try self.genStrParts(args[1]);
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, sp.len });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, sp.len });
                const raw = try self.emitAllocBytes(alloc_val.repr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const okc = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ okc, raw });
                const copy_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_l, copy_l });
                self.startBlock(copy_l);
                try self.emit("  call void @llvm.memcpy.p0.p0.i64(ptr {s}, ptr {s}, i64 {s}, i1 false)\n", .{ raw, sp.ptr, sp.len });
                try self.emit("  br label %{s}\n", .{done_l});
                self.startBlock(done_l);
                const sl0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ sl0, raw });
                const sl1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ sl1, sl0, sp.len });
                const cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 0, i64 {s}\n", .{ cap, failed, sp.len });
                const st0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.String zeroinitializer, %klang.slice {s}, 0\n", .{ st0, sl1 });
                const st1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.String {s}, i64 {s}, 1\n", .{ st1, st0, cap });
                const st2 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.String {s}, %klang.allocator {s}, 2\n", .{ st2, st1, alloc_val.repr });
                const ok_ty = self.checked.exprType(expr).result_t.ok.*;
                return self.emitResultValue(expr, okc, st2, ok_ty, "OutOfMemory");
            },
            .string_as_slice => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const fv = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ fv, rlt, rv.repr });
                return .{ .repr = fv, .ty = self.checked.exprType(expr) };
            },
            .string_byte_len, .string_is_empty => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ f0, rlt, rv.repr });
                const f0lt = try self.llvmTypeAlloc(rt.struct_t.fields[0].ty.*);
                const lenv = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ lenv, f0lt, f0 });
                if (target == .string_byte_len) return .{ .repr = lenv, .ty = self.checked.exprType(expr) };
                const empty = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ empty, lenv });
                return .{ .repr = empty, .ty = .bool_t };
            },
            .string_capacity => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const f1 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ f1, rlt, rv.repr });
                return .{ .repr = f1, .ty = self.checked.exprType(expr) };
            },
            .string_deinit => {
                const lv = try self.genLVal(receiver);
                const slt = try self.llvmTypeAlloc(lv.ty);
                const bytes_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ bytes_p, slt, lv.ptr });
                const alloc_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ alloc_p, slt, lv.ptr });
                const cap_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ cap_p, slt, lv.ptr });
                const slv = try self.newTemp();
                try self.emit("  {s} = load %klang.slice, ptr {s}\n", .{ slv, bytes_p });
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.slice {s}, 0\n", .{ old_ptr, slv });
                const allocv = try self.newTemp();
                try self.emit("  {s} = load %klang.allocator, ptr {s}\n", .{ allocv, alloc_p });
                try self.emitFreePtr(allocv, old_ptr);
                try self.emit("  store %klang.slice zeroinitializer, ptr {s}\n", .{bytes_p});
                try self.emit("  store i64 0, ptr {s}\n", .{cap_p});
                return .{ .repr = "", .ty = .void };
            },
            .string_append => {
                const lv = try self.genLVal(receiver);
                const slt = try self.llvmTypeAlloc(lv.ty);
                const sp = try self.genStrParts(args[0]);
                const bytes_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ bytes_p, slt, lv.ptr });
                const cap_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ cap_p, slt, lv.ptr });
                const alloc_p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ alloc_p, slt, lv.ptr });
                const old_sl = try self.newTemp();
                try self.emit("  {s} = load %klang.slice, ptr {s}\n", .{ old_sl, bytes_p });
                const old_ptr = try self.newTemp();
                const old_len = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.slice {s}, 0\n  {s} = extractvalue %klang.slice {s}, 1\n", .{ old_ptr, old_sl, old_len, old_sl });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_p });
                const allocv = try self.newTemp();
                try self.emit("  {s} = load %klang.allocator, ptr {s}\n", .{ allocv, alloc_p });
                const new_len = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ new_len, old_len, sp.len });
                const doubled = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
                const cand1 = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ cand1, try self.icmpGtI64(doubled, "4"), doubled });
                const cand2 = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ cand2, try self.icmpGtI64(cand1, new_len), cand1, new_len });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ need_grow, old_cap, new_len });
                const final_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ final_cap, need_grow, cand2, old_cap });
                const cap_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ cap_zero, final_cap });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, cap_zero, final_cap });
                const raw = try self.emitReallocBytes(allocv, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const okc = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ okc, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_len = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_len, failed, old_len, new_len });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, final_cap });
                const ns0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ ns0, new_ptr });
                const ns1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ ns1, ns0, stored_len });
                try self.emit("  store %klang.slice {s}, ptr {s}\n", .{ ns1, bytes_p });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_p });
                const copy_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_l, copy_l });
                self.startBlock(copy_l);
                const dst = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ dst, raw, old_len });
                try self.emit("  call void @llvm.memcpy.p0.p0.i64(ptr {s}, ptr {s}, i64 {s}, i1 false)\n", .{ dst, sp.ptr, sp.len });
                try self.emit("  br label %{s}\n", .{done_l});
                self.startBlock(done_l);
                return self.emitResultValue(expr, okc, "", .void, "OutOfMemory");
            },
            .string_as_text => {
                const sp = try self.genReceiverStrParts(receiver);
                const valid = try self.emitUtf8Validate(sp.ptr, sp.len);
                const s0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str zeroinitializer, ptr {s}, 0\n", .{ s0, sp.ptr });
                const s1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {s}, i64 {s}, 1\n", .{ s1, s0, sp.len });
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.Text zeroinitializer, %klang.str {s}, 0\n", .{ t0, s1 });
                const ok_ty = self.checked.exprType(expr).result_t.ok.*;
                return self.emitResultValue(expr, valid, t0, ok_ty, "InvalidUtf8");
            },
            .string_char_count => {
                const sp = try self.genReceiverStrParts(receiver);
                const valid = try self.emitUtf8Validate(sp.ptr, sp.len);
                const cnt = try self.emitUtf8CharCount(sp.ptr, sp.len);
                const ok_ty = self.checked.exprType(expr).result_t.ok.*;
                return self.emitResultValue(expr, valid, cnt, ok_ty, "InvalidUtf8");
            },
            .string_is_valid_utf8 => {
                const sp = try self.genReceiverStrParts(receiver);
                const valid = try self.emitUtf8Validate(sp.ptr, sp.len);
                return .{ .repr = valid, .ty = .bool_t };
            },
            .text_from => {
                const sp = try self.genStrParts(args[0]);
                const valid = try self.emitUtf8Validate(sp.ptr, sp.len);
                const s0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str zeroinitializer, ptr {s}, 0\n", .{ s0, sp.ptr });
                const s1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {s}, i64 {s}, 1\n", .{ s1, s0, sp.len });
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.Text zeroinitializer, %klang.str {s}, 0\n", .{ t0, s1 });
                const ok_ty = self.checked.exprType(expr).result_t.ok.*;
                return self.emitResultValue(expr, valid, t0, ok_ty, "InvalidUtf8");
            },
            .text_char_count => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ f0, rlt, rv.repr });
                const ptrv = try self.newTemp();
                const lenv = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ ptrv, f0, lenv, f0 });
                const cnt = try self.emitUtf8CharCount(ptrv, lenv);
                return .{ .repr = cnt, .ty = self.checked.exprType(expr) };
            },
            .text_char_at => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ f0, rlt, rv.repr });
                const ptrv = try self.newTemp();
                const lenv = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ ptrv, f0, lenv, f0 });
                const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
                const idxv = try self.toI64(try self.genArgVal(args[0], usize_ty));
                const out_ty = self.checked.exprType(expr);
                const out_lt = try self.llvmTypeAlloc(out_ty);
                const res_slot = try self.newAlloca(out_lt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, res_slot });
                const pos_slot = try self.newAlloca("i64");
                const cnt_slot = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n  store i64 0, ptr {s}\n", .{ pos_slot, cnt_slot });
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const found_l = try self.newLabel();
                const next_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const posv = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ posv, pos_slot });
                const more = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ more, posv, lenv });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_l, done_l });
                self.startBlock(body_l);
                const dec = try self.emitUtf8Decode(ptrv, posv, lenv);
                const cntv = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cntv, cnt_slot });
                const is_target = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ is_target, cntv, idxv });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_target, found_l, next_l });
                self.startBlock(found_l);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, out_lt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {s}, 1\n", .{ o1, out_lt, o0, dec.cp });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, o1, res_slot });
                try self.emit("  br label %{s}\n", .{done_l});
                self.startBlock(next_l);
                const npos = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ npos, posv, dec.width });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ npos, pos_slot });
                const ncnt = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n", .{ ncnt, cntv, ncnt, cnt_slot });
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(done_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, out_lt, res_slot });
                return .{ .repr = out, .ty = out_ty };
            },
            .text_slice_chars => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ f0, rlt, rv.repr });
                const ptrv = try self.newTemp();
                const lenv = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ ptrv, f0, lenv, f0 });
                const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
                const s64 = try self.toI64(try self.genArgVal(args[0], usize_ty));
                const e64 = try self.toI64(try self.genArgVal(args[1], usize_ty));
                const out_ty = self.checked.exprType(expr);
                const out_lt = try self.llvmTypeAlloc(out_ty);
                const res_slot = try self.newAlloca(out_lt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, res_slot });
                const sb_slot = try self.newAlloca("i64");
                const eb_slot = try self.newAlloca("i64");
                try self.emit("  store i64 -1, ptr {s}\n  store i64 -1, ptr {s}\n", .{ sb_slot, eb_slot });
                const pos_slot = try self.newAlloca("i64");
                const cnt_slot = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n  store i64 0, ptr {s}\n", .{ pos_slot, cnt_slot });
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const chk_end_l = try self.newLabel();
                const set_end_l = try self.newLabel();
                const next_l = try self.newLabel();
                const after_l = try self.newLabel();
                const some_l = try self.newLabel();
                const done_l = try self.newLabel();
                const bound_ok = try self.newTemp();
                try self.emit("  {s} = icmp ule i64 {s}, {s}\n", .{ bound_ok, s64, e64 });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ bound_ok, cond_l, done_l });
                self.startBlock(cond_l);
                const posv = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ posv, pos_slot });
                const more = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ more, posv, lenv });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_l, after_l });
                self.startBlock(body_l);
                const dec = try self.emitUtf8Decode(ptrv, posv, lenv);
                const cntv = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cntv, cnt_slot });
                const is_start = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ is_start, cntv, s64 });
                const set_start_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_start, set_start_l, chk_end_l });
                self.startBlock(set_start_l);
                try self.emit("  store i64 {s}, ptr {s}\n", .{ posv, sb_slot });
                try self.emit("  br label %{s}\n", .{chk_end_l});
                self.startBlock(chk_end_l);
                const is_end = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ is_end, cntv, e64 });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_end, set_end_l, next_l });
                self.startBlock(set_end_l);
                try self.emit("  store i64 {s}, ptr {s}\n", .{ posv, eb_slot });
                try self.emit("  br label %{s}\n", .{after_l});
                self.startBlock(next_l);
                const npos = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ npos, posv, dec.width });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ npos, pos_slot });
                const ncnt = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n", .{ ncnt, cntv, ncnt, cnt_slot });
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(after_l);
                const sb0 = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ sb0, sb_slot });
                const eb0 = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ eb0, eb_slot });
                const posf = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ posf, pos_slot });
                const cntf = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cntf, cnt_slot });
                const sb_neg = try self.newTemp();
                try self.emit("  {s} = icmp slt i64 {s}, 0\n", .{ sb_neg, sb0 });
                const s_eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ s_eq, cntf, s64 });
                const fix_s = try self.newTemp();
                try self.emit("  {s} = and i1 {s}, {s}\n", .{ fix_s, sb_neg, s_eq });
                const sb = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ sb, fix_s, posf, sb0 });
                const eb_neg = try self.newTemp();
                try self.emit("  {s} = icmp slt i64 {s}, 0\n", .{ eb_neg, eb0 });
                const e_eq = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, {s}\n", .{ e_eq, cntf, e64 });
                const fix_e = try self.newTemp();
                try self.emit("  {s} = and i1 {s}, {s}\n", .{ fix_e, eb_neg, e_eq });
                const eb = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ eb, fix_e, posf, eb0 });
                const sb_ok = try self.newTemp();
                try self.emit("  {s} = icmp sge i64 {s}, 0\n", .{ sb_ok, sb });
                const eb_ok = try self.newTemp();
                try self.emit("  {s} = icmp sge i64 {s}, 0\n", .{ eb_ok, eb });
                const both = try self.newTemp();
                try self.emit("  {s} = and i1 {s}, {s}\n", .{ both, sb_ok, eb_ok });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ both, some_l, done_l });
                self.startBlock(some_l);
                const newptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ newptr, ptrv, sb });
                const newlen = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, {s}\n", .{ newlen, eb, sb });
                const ps0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str zeroinitializer, ptr {s}, 0\n", .{ ps0, newptr });
                const ps1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str {s}, i64 {s}, 1\n", .{ ps1, ps0, newlen });
                const pt0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.Text zeroinitializer, %klang.str {s}, 0\n", .{ pt0, ps1 });
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, out_lt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, %struct.__klang.string.Text {s}, 1\n", .{ o1, out_lt, o0, pt0 });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, o1, res_slot });
                try self.emit("  br label %{s}\n", .{done_l});
                self.startBlock(done_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, out_lt, res_slot });
                return .{ .repr = out, .ty = out_ty };
            },
            .text_chars => {
                const rt = self.checked.exprType(receiver);
                const rv = try self.genExpr(receiver);
                const rlt = try self.llvmTypeAlloc(rt);
                const bytesv = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ bytesv, rlt, rv.repr });
                const it0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.CharsIterator zeroinitializer, %klang.str {s}, 0\n", .{ it0, bytesv });
                const it1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %struct.__klang.string.CharsIterator {s}, i64 0, 1\n", .{ it1, it0 });
                return .{ .repr = it1, .ty = self.checked.exprType(expr) };
            },
            .chars_next => {
                const lv = try self.genLVal(receiver);
                const slt = try self.llvmTypeAlloc(lv.ty);
                const bp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ bp, slt, lv.ptr });
                const bytesv = try self.newTemp();
                try self.emit("  {s} = load %klang.str, ptr {s}\n", .{ bytesv, bp });
                const ptrv = try self.newTemp();
                const lenv = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ ptrv, bytesv, lenv, bytesv });
                const pp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ pp, slt, lv.ptr });
                const posv = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ posv, pp });
                const out_ty = self.checked.exprType(expr);
                const out_lt = try self.llvmTypeAlloc(out_ty);
                const res_slot = try self.newAlloca(out_lt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, res_slot });
                const has = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ has, posv, lenv });
                const body_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ has, body_l, done_l });
                self.startBlock(body_l);
                const dec = try self.emitUtf8Decode(ptrv, posv, lenv);
                const npos = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n  store i64 {s}, ptr {s}\n", .{ npos, posv, dec.width, npos, pp });
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, out_lt });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {s}, 1\n", .{ o1, out_lt, o0, dec.cp });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, o1, res_slot });
                try self.emit("  br label %{s}\n", .{done_l});
                self.startBlock(done_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, out_lt, res_slot });
                return .{ .repr = out, .ty = out_ty };
            },
            .iter_self => {
                return try self.genExpr(receiver);
            },
            .iter_next => |ii| {
                const lv = try self.genLVal(receiver);
                return try self.emitIterNextAt(lv.ptr, lv.ty, ii);
            },
            .thread_spawn, .task_spawn => {
                const is_task = target == .task_spawn;
                const result_ty = self.checked.exprType(expr);
                const thread_ty = result_ty.result_t.ok.*;
                const thread_si = thread_ty.struct_t;
                const thread_lt = try self.llvmTypeAlloc(thread_ty);
                const thread_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{thread_si.name});
                const ctx_field_lt = try self.llvmTypeAlloc(thread_si.fields[0].ty.*);
                const tid_field_lt = try self.llvmTypeAlloc(thread_si.fields[1].ty.*);
                const task_elem = if (is_task) self.checked.task_elems.get(thread_si).? else Type.void;
                const elem_lt: []const u8 = if (is_task) try self.payloadType(task_elem) else "";
                const fv = try self.genExpr(args[0]);
                const ft = self.checked.exprType(args[0]).func_t;
                const tuple_ty = self.checked.exprType(args[1]);
                const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
                const args_val = try self.genExpr(args[1]);
                const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.thread.tramp.{d}", .{self.next_tramp_id});
                self.next_tramp_id += 1;
                var tr: std.ArrayList(u8) = .empty;
                try tr.print(self.allocator, "define ptr @{s}(ptr %ctx) {{\nentry:\n", .{tramp_name});
                if (is_task) {
                    try tr.appendSlice(self.allocator, "  %fnp = getelementptr { ptr, %klang.fn, ptr, ptr }, ptr %ctx, i32 0, i32 1\n");
                    try tr.appendSlice(self.allocator, "  %fnv = load %klang.fn, ptr %fnp\n");
                    try tr.appendSlice(self.allocator, "  %fn = extractvalue %klang.fn %fnv, 0\n");
                    try tr.appendSlice(self.allocator, "  %env = extractvalue %klang.fn %fnv, 1\n");
                    try tr.appendSlice(self.allocator, "  %app = getelementptr { ptr, %klang.fn, ptr, ptr }, ptr %ctx, i32 0, i32 2\n");
                    try tr.appendSlice(self.allocator, "  %aptr = load ptr, ptr %app\n");
                    try tr.print(self.allocator, "  %args = load {s}, ptr %aptr\n", .{tuple_lt});
                    try tr.appendSlice(self.allocator, "  call void @free(ptr %aptr)\n");
                } else {
                    try tr.print(self.allocator, "  %fnp = getelementptr {{ %klang.fn, {s} }}, ptr %ctx, i32 0, i32 0\n", .{tuple_lt});
                    try tr.appendSlice(self.allocator, "  %fnv = load %klang.fn, ptr %fnp\n");
                    try tr.appendSlice(self.allocator, "  %fn = extractvalue %klang.fn %fnv, 0\n");
                    try tr.appendSlice(self.allocator, "  %env = extractvalue %klang.fn %fnv, 1\n");
                    try tr.print(self.allocator, "  %argp = getelementptr {{ %klang.fn, {s} }}, ptr %ctx, i32 0, i32 1\n", .{tuple_lt});
                    try tr.print(self.allocator, "  %args = load {s}, ptr %argp\n", .{tuple_lt});
                }
                for (0..ft.params.len) |i| {
                    try tr.print(self.allocator, "  %a{d} = extractvalue {s} %args, {d}\n", .{ i, tuple_lt, i });
                }
                var arg_buf: std.ArrayList(u8) = .empty;
                try arg_buf.appendSlice(self.allocator, "ptr %env");
                for (ft.params, 0..) |pty, i| {
                    const plt = try self.llvmTypeAlloc(pty);
                    try arg_buf.print(self.allocator, ", {s} %a{d}", .{ plt, i });
                }
                if (ft.ret == .void) {
                    try tr.print(self.allocator, "  call void %fn({s})\n", .{arg_buf.items});
                } else {
                    const rlt = try self.llvmTypeAlloc(ft.ret);
                    try tr.print(self.allocator, "  %r = call {s} %fn({s})\n", .{ rlt, arg_buf.items });
                    if (is_task) {
                        try tr.print(self.allocator, "  %rtag = extractvalue {s} %r, 0\n", .{rlt});
                        try tr.print(self.allocator, "  %rpay = extractvalue {s} %r, 1\n", .{rlt});
                        const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
                        try tr.print(self.allocator, "  %sizep = getelementptr {s}, ptr null, i64 1\n", .{cell_lt});
                        try tr.appendSlice(self.allocator, "  %bytes = ptrtoint ptr %sizep to i64\n");
                        try tr.appendSlice(self.allocator, "  %cell = call ptr @malloc(i64 %bytes)\n");
                        try tr.print(self.allocator, "  %c0 = getelementptr {s}, ptr %cell, i32 0, i32 0\n", .{cell_lt});
                        try tr.appendSlice(self.allocator, "  store i8 %rtag, ptr %c0\n");
                        try tr.print(self.allocator, "  %c1 = getelementptr {s}, ptr %cell, i32 0, i32 1\n", .{cell_lt});
                        try tr.print(self.allocator, "  store {s} %rpay, ptr %c1\n", .{elem_lt});
                        try tr.appendSlice(self.allocator, "  %stp = getelementptr { ptr, %klang.fn, ptr, ptr }, ptr %ctx, i32 0, i32 3\n");
                        try tr.appendSlice(self.allocator, "  %state = load ptr, ptr %stp\n");
                        try tr.appendSlice(self.allocator, "  %mptr = getelementptr i8, ptr %state, i64 0\n");
                        try tr.appendSlice(self.allocator, "  %lrc = call i32 @pthread_mutex_lock(ptr %mptr)\n");
                        try tr.appendSlice(self.allocator, "  %cellp = getelementptr i8, ptr %state, i64 160\n");
                        try tr.appendSlice(self.allocator, "  store ptr %cell, ptr %cellp\n");
                        try tr.appendSlice(self.allocator, "  %donep = getelementptr i8, ptr %state, i64 144\n");
                        try tr.appendSlice(self.allocator, "  store i32 1, ptr %donep\n");
                        try tr.appendSlice(self.allocator, "  %condp = getelementptr i8, ptr %state, i64 64\n");
                        try tr.appendSlice(self.allocator, "  %csig = call i32 @pthread_cond_signal(ptr %condp)\n");
                        try tr.appendSlice(self.allocator, "  %urc = call i32 @pthread_mutex_unlock(ptr %mptr)\n");
                    }
                }
                try tr.appendSlice(self.allocator, "  ret ptr null\n}\n\n");
                try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));

                if (is_task) self.uses_task_pool = true;
                const ctx_lt = if (is_task) "{ ptr, %klang.fn, ptr, ptr }" else try std.fmt.allocPrint(self.allocator, "{{ %klang.fn, {s} }}", .{tuple_lt});
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, ctx_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const ctx = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ ctx, bytes });
                const res_ptr = try self.newAlloca(try self.llvmTypeAlloc(result_ty));
                const rlt = try self.llvmTypeAlloc(result_ty);
                const alloc_ok = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ alloc_ok, ctx });
                const alloc_lbl = try self.newLabel();
                const alloc_err_lbl = try self.newLabel();
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ alloc_ok, alloc_lbl, alloc_err_lbl });
                self.startBlock(alloc_lbl);
                var tid_slot: []const u8 = "";
                if (is_task) {
                    const tp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tp, ctx_lt, ctx });
                    try self.emit("  store ptr @{s}, ptr {s}\n", .{ tramp_name, tp });
                    const fnp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ fnp, ctx_lt, ctx });
                    try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fv.repr, fnp });
                    const asize = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ asize, tuple_lt });
                    const abytes = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ abytes, asize });
                    const aptr = try self.newTemp();
                    try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ aptr, abytes });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ tuple_lt, args_val.repr, aptr });
                    const argp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ argp, ctx_lt, ctx });
                    try self.emit("  store ptr {s}, ptr {s}\n", .{ aptr, argp });
                    const state = try self.emitAsyncStateInit();
                    const hp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 3\n", .{ hp, ctx_lt, ctx });
                    try self.emit("  store ptr {s}, ptr {s}\n", .{ state, hp });
                    const sub_rc = try self.newTemp();
                    try self.emit("  {s} = call i32 @klang.runtime.submit(ptr @{s}, ptr {s})\n", .{ sub_rc, tramp_name, ctx });
                    const spawned = try self.newTemp();
                    try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ spawned, sub_rc });
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ spawned, ok_lbl, err_lbl });
                } else {
                    const fnp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fnp, ctx_lt, ctx });
                    try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fv.repr, fnp });
                    const argp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ argp, ctx_lt, ctx });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ tuple_lt, args_val.repr, argp });
                    tid_slot = try self.newAlloca(self.pthreadType());
                    const rc = try self.newTemp();
                    try self.emit("  {s} = call i32 @pthread_create(ptr {s}, ptr null, ptr @{s}, ptr {s})\n", .{ rc, tid_slot, tramp_name, ctx });
                    const spawned = try self.newTemp();
                    try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ spawned, rc });
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ spawned, ok_lbl, err_lbl });
                }
                self.startBlock(alloc_err_lbl);
                try self.emit("  br label %{s}\n", .{err_lbl});
                self.startBlock(ok_lbl);
                var tid: []const u8 = "0";
                if (!is_task) {
                    const t_raw = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ t_raw, self.pthreadType(), tid_slot });
                    tid = try self.tidFromPthread(t_raw);
                }
                const thread_ptr = try self.newAlloca(thread_lt);
                const tf0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tf0, thread_struct_lt, thread_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ ctx_field_lt, ctx, tf0 });
                const tf1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ tf1, thread_struct_lt, thread_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ tid_field_lt, tid, tf1 });
                if (is_task) {
                    const tf2 = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ tf2, thread_struct_lt, thread_ptr });
                    try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, tf2 });
                }
                const thread_val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ thread_val, thread_lt, thread_ptr });
                const ok0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ ok0, rlt });
                const ok1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ ok1, rlt, ok0, thread_lt, thread_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, ok1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                try self.emit("  call void @free(ptr {s})\n", .{ctx});
                const err_id = self.checked.errorTagId("SpawnFailed") orelse 0;
                const er0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ er0, rlt });
                const er1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ er1, rlt, er0, err_id });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, er1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .channel_init => |elem| {
                const result_ty = self.checked.exprType(expr);
                const chan_lt = try self.llvmTypeAlloc(result_ty);
                const chan_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const elem_lt = try self.llvmTypeAlloc(elem);
                const inner = try self.newTemp();
                try self.emitCalloc(inner, 1, 256);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const mrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_init(ptr {s}, ptr null)\n", .{ mrc, mptr });
                const cptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ cptr, inner });
                const crc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_init(ptr {s}, ptr null)\n", .{ crc, cptr });
                const sptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ sptr, inner });
                const src0 = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_init(ptr {s}, ptr null)\n", .{ src0, sptr });
                const capp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 152\n", .{ capp, inner });
                if (args.len == 1) {
                    const usize_ty = Type{ .int = .{ .signed = false, .bits = 64 } };
                    const capv = try self.genArgVal(args[0], usize_ty);
                    try self.emit("  store i64 {s}, ptr {s}\n", .{ capv.repr, capp });
                } else {
                    try self.emit("  store i64 0, ptr {s}\n", .{capp});
                }
                const ptr = try self.newAlloca(chan_lt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, chan_struct_lt, ptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ inner, f0 });
                const f1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ f1, chan_struct_lt, ptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, f1 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, chan_lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .channel_send => |elem| {
                const elem_lt = try self.llvmTypeAlloc(elem);
                const inner = try self.genChannelInner(receiver);
                const val = try self.genArgVal(args[0], elem);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const closed_now_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ closed_now_ptr, inner });
                const closed_now = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ closed_now, closed_now_ptr });
                const is_closed_now = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ is_closed_now, closed_now });
                const closed_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                const proceed_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_closed_now, closed_lbl, proceed_lbl });
                self.startBlock(proceed_lbl);
                const cap_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 152\n", .{ cap_ptr, inner });
                const cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cap, cap_ptr });
                const countp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 148\n", .{ countp, inner });
                const is_bounded = try self.newTemp();
                try self.emit("  {s} = icmp ne i64 {s}, 0\n", .{ is_bounded, cap });
                const check_lbl = try self.newLabel();
                const bounded_lbl = try self.newLabel();
                const wait_lbl = try self.newLabel();
                const ready_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_bounded, bounded_lbl, ready_lbl });
                self.startBlock(bounded_lbl);
                const cnt = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt, countp });
                const cnt64 = try self.newTemp();
                try self.emit("  {s} = sext i32 {s} to i64\n", .{ cnt64, cnt });
                const full = try self.newTemp();
                try self.emit("  {s} = icmp sge i64 {s}, {s}\n", .{ full, cnt64, cap });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ full, wait_lbl, ready_lbl });
                self.startBlock(wait_lbl);
                const send_cond = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ send_cond, inner });
                const wrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_wait(ptr {s}, ptr {s})\n", .{ wrc, send_cond, mptr });
                const closedp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ closedp, inner });
                const closed = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ closed, closedp });
                const is_closed = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ is_closed, closed });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_closed, closed_lbl, check_lbl });
                self.startBlock(closed_lbl);
                const crc2 = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ crc2, mptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(check_lbl);
                const cnt_again = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt_again, countp });
                const cnt_again64 = try self.newTemp();
                try self.emit("  {s} = sext i32 {s} to i64\n", .{ cnt_again64, cnt_again });
                const full_again = try self.newTemp();
                try self.emit("  {s} = icmp sge i64 {s}, {s}\n", .{ full_again, cnt_again64, cap });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ full_again, wait_lbl, ready_lbl });
                self.startBlock(ready_lbl);
                const node_lt = try std.fmt.allocPrint(self.allocator, "{{ ptr, {s} }}", .{elem_lt});
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, node_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const node = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ node, bytes });
                const nf0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ nf0, node_lt, node });
                try self.emit("  store ptr null, ptr {s}\n", .{nf0});
                const nf1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ nf1, node_lt, node });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, val.repr, nf1 });
                const headp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ headp, inner });
                const tailp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 136\n", .{ tailp, inner });
                const tail = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ tail, tailp });
                const is_empty = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_empty, tail });
                const empty_lbl = try self.newLabel();
                const append_lbl = try self.newLabel();
                const after_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_empty, empty_lbl, append_lbl });
                self.startBlock(empty_lbl);
                try self.emit("  store ptr {s}, ptr {s}\n", .{ node, headp });
                try self.emit("  br label %{s}\n", .{after_lbl});
                self.startBlock(append_lbl);
                const tnext = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tnext, node_lt, tail });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ node, tnext });
                try self.emit("  br label %{s}\n", .{after_lbl});
                self.startBlock(after_lbl);
                try self.emit("  store ptr {s}, ptr {s}\n", .{ node, tailp });
                const cnt_now = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt_now, countp });
                const cnt_new = try self.newTemp();
                try self.emit("  {s} = add i32 {s}, 1\n", .{ cnt_new, cnt_now });
                try self.emit("  store i32 {s}, ptr {s}\n", .{ cnt_new, countp });
                const condp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, inner });
                const src = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_signal(ptr {s})\n", .{ src, condp });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                return .{ .repr = "", .ty = .void };
            },
            .channel_receive => |elem| {
                const elem_lt = try self.llvmTypeAlloc(elem);
                const inner = try self.genChannelInner(receiver);
                const opt_ty = self.checked.exprType(expr);
                const opt_lt = try self.llvmTypeAlloc(opt_ty);
                const plt = try self.payloadType(elem);
                const res_ptr = try self.newAlloca(opt_lt);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const headp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ headp, inner });
                const tailp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 136\n", .{ tailp, inner });
                const closedp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ closedp, inner });
                const condp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, inner });
                const node_lt = try std.fmt.allocPrint(self.allocator, "{{ ptr, {s} }}", .{elem_lt});
                const loop_lbl = try self.newLabel();
                const wait_check_lbl = try self.newLabel();
                const wait_lbl = try self.newLabel();
                const got_lbl = try self.newLabel();
                const clear_tail_lbl = try self.newLabel();
                const after_pop_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br label %{s}\n", .{loop_lbl});
                self.startBlock(loop_lbl);
                const head = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ head, headp });
                const is_empty = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_empty, head });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_empty, wait_check_lbl, got_lbl });
                self.startBlock(wait_check_lbl);
                const closed = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ closed, closedp });
                const is_closed = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ is_closed, closed });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_closed, none_lbl, wait_lbl });
                self.startBlock(wait_lbl);
                const wrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_wait(ptr {s}, ptr {s})\n", .{ wrc, condp, mptr });
                try self.emit("  br label %{s}\n", .{loop_lbl});
                self.startBlock(got_lbl);
                const nextp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ nextp, node_lt, head });
                const next = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ next, nextp });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ next, headp });
                const is_last = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_last, next });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_last, clear_tail_lbl, after_pop_lbl });
                self.startBlock(clear_tail_lbl);
                try self.emit("  store ptr null, ptr {s}\n", .{tailp});
                try self.emit("  br label %{s}\n", .{after_pop_lbl});
                self.startBlock(after_pop_lbl);
                const valp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ valp, node_lt, head });
                const val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val, elem_lt, valp });
                const cntp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 148\n", .{ cntp, inner });
                const cnt = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt, cntp });
                const cnt_dec = try self.newTemp();
                try self.emit("  {s} = sub i32 {s}, 1\n", .{ cnt_dec, cnt });
                try self.emit("  store i32 {s}, ptr {s}\n", .{ cnt_dec, cntp });
                const send_cond = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ send_cond, inner });
                const ssrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_signal(ptr {s})\n", .{ ssrc, send_cond });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                try self.emit("  call void @free(ptr {s})\n", .{head});
                const some0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ some0, opt_lt });
                const some1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ some1, opt_lt, some0, plt, val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, some1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(none_lbl);
                const urc2 = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc2, mptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ opt_lt, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, opt_lt, res_ptr });
                return .{ .repr = out, .ty = opt_ty };
            },
            .channel_close => {
                const inner = try self.genChannelInner(receiver);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const closedp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ closedp, inner });
                try self.emit("  store i32 1, ptr {s}\n", .{closedp});
                const condp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, inner });
                const brc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_broadcast(ptr {s})\n", .{ brc, condp });
                const send_cond = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ send_cond, inner });
                const sbrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_broadcast(ptr {s})\n", .{ sbrc, send_cond });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                return .{ .repr = "", .ty = .void };
            },
            .channel_try_send => |elem| {
                const elem_lt = try self.llvmTypeAlloc(elem);
                const inner = try self.genChannelInner(receiver);
                const val = try self.genArgVal(args[0], elem);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const res_slot = try self.newAlloca("i1");
                const closedp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ closedp, inner });
                const closed = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ closed, closedp });
                const is_closed = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ is_closed, closed });
                const cap_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 152\n", .{ cap_ptr, inner });
                const cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cap, cap_ptr });
                const countp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 148\n", .{ countp, inner });
                const is_bounded = try self.newTemp();
                try self.emit("  {s} = icmp ne i64 {s}, 0\n", .{ is_bounded, cap });
                const fail_lbl = try self.newLabel();
                const cap_check_lbl = try self.newLabel();
                const bounded_lbl = try self.newLabel();
                const append_lbl = try self.newLabel();
                const empty_lbl = try self.newLabel();
                const append_node_lbl = try self.newLabel();
                const after_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_closed, fail_lbl, cap_check_lbl });
                self.startBlock(cap_check_lbl);
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_bounded, bounded_lbl, append_lbl });
                self.startBlock(bounded_lbl);
                const cnt = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt, countp });
                const cnt64 = try self.newTemp();
                try self.emit("  {s} = sext i32 {s} to i64\n", .{ cnt64, cnt });
                const full = try self.newTemp();
                try self.emit("  {s} = icmp sge i64 {s}, {s}\n", .{ full, cnt64, cap });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ full, fail_lbl, append_lbl });
                self.startBlock(fail_lbl);
                const frc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ frc, mptr });
                try self.emit("  store i1 0, ptr {s}\n", .{res_slot});
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(append_lbl);
                const node_lt = try std.fmt.allocPrint(self.allocator, "{{ ptr, {s} }}", .{elem_lt});
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, node_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const node = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ node, bytes });
                const nf0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ nf0, node_lt, node });
                try self.emit("  store ptr null, ptr {s}\n", .{nf0});
                const nf1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ nf1, node_lt, node });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, val.repr, nf1 });
                const headp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ headp, inner });
                const tailp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 136\n", .{ tailp, inner });
                const tail = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ tail, tailp });
                const is_empty = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_empty, tail });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_empty, empty_lbl, append_node_lbl });
                self.startBlock(empty_lbl);
                try self.emit("  store ptr {s}, ptr {s}\n", .{ node, headp });
                try self.emit("  br label %{s}\n", .{after_lbl});
                self.startBlock(append_node_lbl);
                const tnext = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tnext, node_lt, tail });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ node, tnext });
                try self.emit("  br label %{s}\n", .{after_lbl});
                self.startBlock(after_lbl);
                try self.emit("  store ptr {s}, ptr {s}\n", .{ node, tailp });
                const cnt_now = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt_now, countp });
                const cnt_new = try self.newTemp();
                try self.emit("  {s} = add i32 {s}, 1\n", .{ cnt_new, cnt_now });
                try self.emit("  store i32 {s}, ptr {s}\n", .{ cnt_new, countp });
                const condp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, inner });
                const src = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_signal(ptr {s})\n", .{ src, condp });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                try self.emit("  store i1 1, ptr {s}\n", .{res_slot});
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ out, res_slot });
                return .{ .repr = out, .ty = .bool_t };
            },
            .channel_try_receive => |elem| {
                const elem_lt = try self.llvmTypeAlloc(elem);
                const inner = try self.genChannelInner(receiver);
                const opt_ty = self.checked.exprType(expr);
                const opt_lt = try self.llvmTypeAlloc(opt_ty);
                const plt = try self.payloadType(elem);
                const res_ptr = try self.newAlloca(opt_lt);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const headp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ headp, inner });
                const tailp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 136\n", .{ tailp, inner });
                const countp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 148\n", .{ countp, inner });
                const send_cond = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ send_cond, inner });
                const node_lt = try std.fmt.allocPrint(self.allocator, "{{ ptr, {s} }}", .{elem_lt});
                const empty_lbl = try self.newLabel();
                const got_lbl = try self.newLabel();
                const clear_tail_lbl = try self.newLabel();
                const after_pop_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const head = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ head, headp });
                const is_empty = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_empty, head });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_empty, empty_lbl, got_lbl });
                self.startBlock(empty_lbl);
                const erc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ erc, mptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ opt_lt, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(got_lbl);
                const nextp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ nextp, node_lt, head });
                const next = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ next, nextp });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ next, headp });
                const is_last = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ is_last, next });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_last, clear_tail_lbl, after_pop_lbl });
                self.startBlock(clear_tail_lbl);
                try self.emit("  store ptr null, ptr {s}\n", .{tailp});
                try self.emit("  br label %{s}\n", .{after_pop_lbl});
                self.startBlock(after_pop_lbl);
                const valp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ valp, node_lt, head });
                const val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val, elem_lt, valp });
                const cnt = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt, countp });
                const cnt_dec = try self.newTemp();
                try self.emit("  {s} = sub i32 {s}, 1\n", .{ cnt_dec, cnt });
                try self.emit("  store i32 {s}, ptr {s}\n", .{ cnt_dec, countp });
                const ssrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_signal(ptr {s})\n", .{ ssrc, send_cond });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                try self.emit("  call void @free(ptr {s})\n", .{head});
                const some0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ some0, opt_lt });
                const some1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ some1, opt_lt, some0, plt, val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, some1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, opt_lt, res_ptr });
                return .{ .repr = out, .ty = opt_ty };
            },
            .channel_len => {
                const inner = try self.genChannelInner(receiver);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const countp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 148\n", .{ countp, inner });
                const cnt = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt, countp });
                const cnt64 = try self.newTemp();
                try self.emit("  {s} = sext i32 {s} to i64\n", .{ cnt64, cnt });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                return .{ .repr = cnt64, .ty = Type{ .int = .{ .signed = false, .bits = 64 } } };
            },
            .channel_is_empty => {
                const inner = try self.genChannelInner(receiver);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const countp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 148\n", .{ countp, inner });
                const cnt = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ cnt, countp });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ is_zero, cnt });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                return .{ .repr = is_zero, .ty = .bool_t };
            },
            .channel_is_closed => {
                const inner = try self.genChannelInner(receiver);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const closedp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ closedp, inner });
                const closed = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ closed, closedp });
                const is_nz = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ is_nz, closed });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                return .{ .repr = is_nz, .ty = .bool_t };
            },
            .async_start => |elem| {
                self.uses_async = true;
                const result_ty = self.checked.exprType(expr);
                const future_lt = try self.llvmTypeAlloc(result_ty);
                const future_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const elem_lt = try self.llvmTypeAlloc(elem);
                const ft = self.checked.exprType(args[0]).func_t;
                const fv = try self.genExpr(args[0]);
                const tuple_ty = self.checked.exprType(args[1]);
                const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
                const args_val = try self.genExpr(args[1]);
                const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
                const ret_lt = try self.llvmTypeAlloc(ft.ret);
                const ctx_lt = try std.fmt.allocPrint(self.allocator, "{{ %klang.fn, {s}, ptr }}", .{tuple_lt});
                const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.async.tramp.{d}", .{self.next_tramp_id});
                self.next_tramp_id += 1;
                var tr: std.ArrayList(u8) = .empty;
                try tr.print(self.allocator, "define ptr @{s}(ptr %ctx) {{\nentry:\n", .{tramp_name});
                try tr.print(self.allocator, "  %fnp = getelementptr {s}, ptr %ctx, i32 0, i32 0\n", .{ctx_lt});
                try tr.appendSlice(self.allocator, "  %fnv = load %klang.fn, ptr %fnp\n");
                try tr.appendSlice(self.allocator, "  %fn = extractvalue %klang.fn %fnv, 0\n");
                try tr.appendSlice(self.allocator, "  %env = extractvalue %klang.fn %fnv, 1\n");
                try tr.print(self.allocator, "  %argp = getelementptr {s}, ptr %ctx, i32 0, i32 1\n", .{ctx_lt});
                try tr.print(self.allocator, "  %args = load {s}, ptr %argp\n", .{tuple_lt});
                try tr.print(self.allocator, "  %stp = getelementptr {s}, ptr %ctx, i32 0, i32 2\n", .{ctx_lt});
                try tr.appendSlice(self.allocator, "  %state = load ptr, ptr %stp\n");
                try tr.appendSlice(self.allocator, "  call void @free(ptr %ctx)\n");
                for (0..ft.params.len) |i| {
                    try tr.print(self.allocator, "  %a{d} = extractvalue {s} %args, {d}\n", .{ i, tuple_lt, i });
                }
                var arg_buf: std.ArrayList(u8) = .empty;
                try arg_buf.appendSlice(self.allocator, "ptr %env");
                for (ft.params, 0..) |pty, i| {
                    const plt = try self.llvmTypeAlloc(pty);
                    try arg_buf.print(self.allocator, ", {s} %a{d}", .{ plt, i });
                }
                try tr.print(self.allocator, "  %res = call {s} %fn({s})\n", .{ ret_lt, arg_buf.items });
                try tr.print(self.allocator, "  %tag = extractvalue {s} %res, 0\n", .{ret_lt});
                try tr.print(self.allocator, "  %payload = extractvalue {s} %res, 1\n", .{ret_lt});
                try tr.print(self.allocator, "  %sizep = getelementptr {s}, ptr null, i64 1\n", .{cell_lt});
                try tr.appendSlice(self.allocator, "  %bytes = ptrtoint ptr %sizep to i64\n");
                try tr.appendSlice(self.allocator, "  %cell = call ptr @malloc(i64 %bytes)\n");
                try tr.print(self.allocator, "  %c0 = getelementptr {s}, ptr %cell, i32 0, i32 0\n", .{cell_lt});
                try tr.appendSlice(self.allocator, "  store i8 %tag, ptr %c0\n");
                try tr.print(self.allocator, "  %c1 = getelementptr {s}, ptr %cell, i32 0, i32 1\n", .{cell_lt});
                try tr.print(self.allocator, "  store {s} %payload, ptr %c1\n", .{elem_lt});
                try tr.appendSlice(self.allocator, "  %mptr = getelementptr i8, ptr %state, i64 0\n");
                try tr.appendSlice(self.allocator, "  %lrc = call i32 @pthread_mutex_lock(ptr %mptr)\n");
                try tr.appendSlice(self.allocator, "  %cellp = getelementptr i8, ptr %state, i64 160\n");
                try tr.appendSlice(self.allocator, "  store ptr %cell, ptr %cellp\n");
                try tr.appendSlice(self.allocator, "  %donep = getelementptr i8, ptr %state, i64 144\n");
                try tr.appendSlice(self.allocator, "  store i32 1, ptr %donep\n");
                try tr.appendSlice(self.allocator, "  %condp = getelementptr i8, ptr %state, i64 64\n");
                try tr.appendSlice(self.allocator, "  %src = call i32 @pthread_cond_signal(ptr %condp)\n");
                try tr.appendSlice(self.allocator, "  %urc = call i32 @pthread_mutex_unlock(ptr %mptr)\n");
                try tr.appendSlice(self.allocator, "  ret ptr null\n}\n\n");
                try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));

                const state = try self.newTemp();
                try self.emitCalloc(state, 1, 256);
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, state });
                const mrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_init(ptr {s}, ptr null)\n", .{ mrc, mptr });
                const condp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, state });
                const crc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_init(ptr {s}, ptr null)\n", .{ crc, condp });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, ctx_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const ctx = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ ctx, bytes });
                const fnp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fnp, ctx_lt, ctx });
                try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fv.repr, fnp });
                const argp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ argp, ctx_lt, ctx });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ tuple_lt, args_val.repr, argp });
                const stp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ stp, ctx_lt, ctx });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ state, stp });
                const rc = try self.newTemp();
                try self.emit("  {s} = call i32 @klang.runtime.submit(ptr @{s}, ptr {s})\n", .{ rc, tramp_name, ctx });
                const spawned = try self.newTemp();
                try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ spawned, rc });
                const ok_lbl = try self.newLabel();
                const fail_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ spawned, ok_lbl, fail_lbl });
                self.startBlock(ok_lbl);
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(fail_lbl);
                try self.emit("  call void @free(ptr {s})\n", .{ctx});
                const fsize = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ fsize, cell_lt });
                const fbytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ fbytes, fsize });
                const fcell = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ fcell, fbytes });
                const fc0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fc0, cell_lt, fcell });
                try self.emit("  store i8 1, ptr {s}\n", .{fc0});
                const fc1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ fc1, cell_lt, fcell });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, fc1 });
                const fcellp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ fcellp, state });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ fcell, fcellp });
                const fdonep = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ fdonep, state });
                try self.emit("  store i32 1, ptr {s}\n", .{fdonep});
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const fptr = try self.newAlloca(future_lt);
                const ff0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ff0, future_struct_lt, fptr });
                try self.emit("  store ptr null, ptr {s}\n", .{ff0});
                const ff1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ff1, future_struct_lt, fptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, ff1 });
                const ff2 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ ff2, future_struct_lt, fptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ state, ff2 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, future_lt, fptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .async_map => |out_elem| {
                self.uses_async = true;
                const recv_val = try self.genExpr(args[0]);
                const recv_ty = self.checked.exprType(args[0]);
                const recv_lt = try self.llvmTypeAlloc(recv_ty);
                const in_elem = recv_ty.struct_t.fields[1].ty.*;
                const in_lt = try self.llvmTypeAlloc(in_elem);
                const out_lt = try self.llvmTypeAlloc(out_elem);
                const cell_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell_field, recv_lt, recv_val.repr });
                const state_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state_field, recv_lt, recv_val.repr });
                const cell = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell, cell_field, state_field });
                const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{in_lt});
                const c0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c0, cell_lt, cell });
                const tag = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ tag, c0 });
                const c1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ c1, cell_lt, cell });
                const val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val, in_lt, c1 });
                const new_cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{out_lt});
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, new_cell_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const new_cell = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ new_cell, bytes });
                const fv = try self.genExpr(args[1]);
                const ft = self.checked.exprType(args[1]).func_t;
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const mapped_val = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ in_lt, val }), ft.ret);
                const nf0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ nf0, new_cell_lt, new_cell });
                try self.emit("  store i8 0, ptr {s}\n", .{nf0});
                const nf1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ nf1, new_cell_lt, new_cell });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ out_lt, mapped_val.repr, nf1 });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const ef0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ef0, new_cell_lt, new_cell });
                try self.emit("  store i8 1, ptr {s}\n", .{ef0});
                const ef1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ef1, new_cell_lt, new_cell });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, ef1 });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const result_ty = self.checked.exprType(expr);
                const future_lt = try self.llvmTypeAlloc(result_ty);
                const future_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const fptr = try self.newAlloca(future_lt);
                const ff0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ff0, future_struct_lt, fptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_cell, ff0 });
                const ff1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ff1, future_struct_lt, fptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, ff1 });
                const ff2 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ ff2, future_struct_lt, fptr });
                try self.emit("  store ptr null, ptr {s}\n", .{ff2});
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, future_lt, fptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .async_run => |elem| {
                self.uses_async = true;
                const recv_val = try self.genExpr(args[0]);
                const recv_ty = self.checked.exprType(args[0]);
                const recv_lt = try self.llvmTypeAlloc(recv_ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const cell_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell_field, recv_lt, recv_val.repr });
                const state_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state_field, recv_lt, recv_val.repr });
                const cell = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell, cell_field, state_field });
                const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
                const c0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c0, cell_lt, cell });
                const tag = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ tag, c0 });
                const c1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ c1, cell_lt, cell });
                const val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val, elem_lt, c1 });
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const err_id = self.checked.errorTagId("AsyncFailed") orelse 0;
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ r0, rlt, tag });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, rlt, r0, elem_lt, val });
                const r2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ r2, rlt, r1, err_id });
                return .{ .repr = r2, .ty = result_ty };
            },
            .async_and_then => |out_elem| {
                self.uses_async = true;
                const recv_val = try self.genExpr(args[0]);
                const recv_ty = self.checked.exprType(args[0]);
                const recv_lt = try self.llvmTypeAlloc(recv_ty);
                const in_elem = recv_ty.struct_t.fields[1].ty.*;
                const in_lt = try self.llvmTypeAlloc(in_elem);
                const out_lt = try self.llvmTypeAlloc(out_elem);
                const cell_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell_field, recv_lt, recv_val.repr });
                const state_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state_field, recv_lt, recv_val.repr });
                const cell = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell, cell_field, state_field });
                const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{in_lt});
                const c0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c0, cell_lt, cell });
                const tag = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ tag, c0 });
                const c1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ c1, cell_lt, cell });
                const val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val, in_lt, c1 });
                const fv = try self.genExpr(args[1]);
                const f_ret_ty = self.checked.exprType(args[1]).func_t.ret;
                const f_ret_lt = try self.llvmTypeAlloc(f_ret_ty);
                const cell_slot = try self.newAlloca("ptr");
                const state_slot = try self.newAlloca("ptr");
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const fv_ret = try self.invokeFnValue(fv.repr, try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ in_lt, val }), f_ret_ty);
                const fcell = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ fcell, f_ret_lt, fv_ret.repr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ fcell, cell_slot });
                const fstate = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ fstate, f_ret_lt, fv_ret.repr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ fstate, state_slot });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const new_cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{out_lt});
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, new_cell_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const new_cell = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ new_cell, bytes });
                const ef0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ef0, new_cell_lt, new_cell });
                try self.emit("  store i8 1, ptr {s}\n", .{ef0});
                const ef1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ef1, new_cell_lt, new_cell });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, ef1 });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_cell, cell_slot });
                try self.emit("  store ptr null, ptr {s}\n", .{state_slot});
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const chosen = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ chosen, cell_slot });
                const chosen_state = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ chosen_state, state_slot });
                const result_ty = self.checked.exprType(expr);
                const future_lt = try self.llvmTypeAlloc(result_ty);
                const future_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const fptr = try self.newAlloca(future_lt);
                const ff0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ff0, future_struct_lt, fptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ chosen, ff0 });
                const ff1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ff1, future_struct_lt, fptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ out_lt, ff1 });
                const ff2 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ ff2, future_struct_lt, fptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ chosen_state, ff2 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, future_lt, fptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .async_join => |tuple_ty| {
                self.uses_async = true;
                const e1 = self.checked.exprType(args[0]).struct_t.fields[1].ty.*;
                const e2 = self.checked.exprType(args[1]).struct_t.fields[1].ty.*;
                const e1lt = try self.llvmTypeAlloc(e1);
                const e2lt = try self.llvmTypeAlloc(e2);
                const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
                const recv1 = try self.genExpr(args[0]);
                const recv1_lt = try self.llvmTypeAlloc(self.checked.exprType(args[0]));
                const cell1_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell1_field, recv1_lt, recv1.repr });
                const state1_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state1_field, recv1_lt, recv1.repr });
                const cell1 = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell1, cell1_field, state1_field });
                const c1lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{e1lt});
                const c1f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c1f0, c1lt, cell1 });
                const tag1 = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ tag1, c1f0 });
                const c1f1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ c1f1, c1lt, cell1 });
                const val1 = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val1, e1lt, c1f1 });
                const recv2 = try self.genExpr(args[1]);
                const recv2_lt = try self.llvmTypeAlloc(self.checked.exprType(args[1]));
                const cell2_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell2_field, recv2_lt, recv2.repr });
                const state2_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state2_field, recv2_lt, recv2.repr });
                const cell2 = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell2, cell2_field, state2_field });
                const c2lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{e2lt});
                const c2f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c2f0, c2lt, cell2 });
                const tag2 = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ tag2, c2f0 });
                const c2f1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ c2f1, c2lt, cell2 });
                const val2 = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ val2, e2lt, c2f1 });
                const ok1 = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ ok1, tag1 });
                const ok2 = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ ok2, tag2 });
                const both = try self.newTemp();
                try self.emit("  {s} = and i1 {s}, {s}\n", .{ both, ok1, ok2 });
                const res_cell = try self.newAlloca("ptr");
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ both, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const tcell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{tuple_lt});
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, tcell_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const tcell = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ tcell, bytes });
                const tf0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tf0, tcell_lt, tcell });
                try self.emit("  store i8 0, ptr {s}\n", .{tf0});
                const tup0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, {s} {s}, 0\n", .{ tup0, tuple_lt, e1lt, val1 });
                const tup1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ tup1, tuple_lt, tup0, e2lt, val2 });
                const tf1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ tf1, tcell_lt, tcell });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ tuple_lt, tup1, tf1 });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ tcell, res_cell });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(err_lbl);
                const tcell2_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{tuple_lt});
                const size_ptr2 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr2, tcell2_lt });
                const bytes2 = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes2, size_ptr2 });
                const tcell2 = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ tcell2, bytes2 });
                const ef0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ef0, tcell2_lt, tcell2 });
                try self.emit("  store i8 1, ptr {s}\n", .{ef0});
                const ef1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ef1, tcell2_lt, tcell2 });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ tuple_lt, ef1 });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ tcell2, res_cell });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const chosen = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ chosen, res_cell });
                const result_ty = self.checked.exprType(expr);
                const future_lt = try self.llvmTypeAlloc(result_ty);
                const future_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const fptr = try self.newAlloca(future_lt);
                const ff0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ff0, future_struct_lt, fptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ chosen, ff0 });
                const ff1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ff1, future_struct_lt, fptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ tuple_lt, ff1 });
                const ff2 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ ff2, future_struct_lt, fptr });
                try self.emit("  store ptr null, ptr {s}\n", .{ff2});
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, future_lt, fptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .async_race => |elem| {
                self.uses_async = true;
                const elem_lt = try self.llvmTypeAlloc(elem);
                const recv1 = try self.genExpr(args[0]);
                const recv1_lt = try self.llvmTypeAlloc(self.checked.exprType(args[0]));
                const cell1_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell1_field, recv1_lt, recv1.repr });
                const state1_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state1_field, recv1_lt, recv1.repr });
                const cell1 = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell1, cell1_field, state1_field });
                const recv2 = try self.genExpr(args[1]);
                const recv2_lt = try self.llvmTypeAlloc(self.checked.exprType(args[1]));
                const cell2_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ cell2_field, recv2_lt, recv2.repr });
                const state2_field = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ state2_field, recv2_lt, recv2.repr });
                const cell2 = try self.newTemp();
                try self.emit("  {s} = call ptr @klang.async.resolve(ptr {s}, ptr {s})\n", .{ cell2, cell2_field, state2_field });
                const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
                const c1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c1, cell_lt, cell1 });
                const tag1 = try self.newTemp();
                try self.emit("  {s} = load i8, ptr {s}\n", .{ tag1, c1 });
                const is_ok1 = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok1, tag1 });
                const chosen = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ chosen, is_ok1, cell1, cell2 });
                const result_ty = self.checked.exprType(expr);
                const future_lt = try self.llvmTypeAlloc(result_ty);
                const future_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const fptr = try self.newAlloca(future_lt);
                const ff0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ff0, future_struct_lt, fptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ chosen, ff0 });
                const ff1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ ff1, future_struct_lt, fptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ elem_lt, ff1 });
                const ff2 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ ff2, future_struct_lt, fptr });
                try self.emit("  store ptr null, ptr {s}\n", .{ff2});
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, future_lt, fptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .atomic_init => |elem| {
                const result_ty = self.checked.exprType(expr);
                const lt = try self.llvmTypeAlloc(result_ty);
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{result_ty.struct_t.name});
                const val = try self.genArgVal(args[0], elem);
                const elt = try self.llvmTypeAlloc(elem);
                const ptr = try self.newAlloca(lt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, struct_lt, ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elt, val.repr, f0 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .atomic_cmpxchg => |elem| {
                const elem_lt = try self.llvmTypeAlloc(elem);
                const rty = self.checked.exprType(receiver);
                const si = if (rty == .pointer) rty.pointer.elem.struct_t else rty.struct_t;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                var base_ptr: []const u8 = undefined;
                if (rty == .pointer) {
                    const rv = try self.genExpr(receiver);
                    base_ptr = rv.repr;
                } else {
                    const lv = try self.genLVal(receiver);
                    base_ptr = lv.ptr;
                }
                const p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ p, struct_lt, base_ptr });
                if (elem == .int and elem.int.bits == 128) {
                    self.uses_atomic128 = true;
                    const expected = try self.genArgVal(args[0], elem);
                    const desired = try self.genArgVal(args[1], elem);
                    try self.emit("  call void @klang.atomic128.lock()\n", .{});
                    const old = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ old, elem_lt, p });
                    const eq = try self.newTemp();
                    try self.emit("  {s} = icmp eq {s} {s}, {s}\n", .{ eq, elem_lt, old, expected.repr });
                    const do_lbl = try self.newLabel();
                    const merge_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ eq, do_lbl, merge_lbl });
                    self.startBlock(do_lbl);
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, desired.repr, p });
                    try self.emit("  br label %{s}\n", .{merge_lbl});
                    self.startBlock(merge_lbl);
                    try self.emit("  call void @klang.atomic128.unlock()\n", .{});
                    const result_ty = self.checked.exprType(expr);
                    const rlt = try self.llvmTypeAlloc(result_ty);
                    const t0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, i1 {s}, 0\n", .{ t0, rlt, eq });
                    const t1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ t1, rlt, t0, elem_lt, old });
                    return .{ .repr = t1, .ty = result_ty };
                }
                const is_float = elem == .float;
                const op_lt = if (is_float) try std.fmt.allocPrint(self.allocator, "i{d}", .{elem.float.bits}) else elem_lt;
                const expected = try self.genArgVal(args[0], elem);
                const desired = try self.genArgVal(args[1], elem);
                var exp_op = expected.repr;
                if (is_float) {
                    const b = try self.newTemp();
                    try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ b, elem_lt, expected.repr, op_lt });
                    exp_op = b;
                }
                var des_op = desired.repr;
                if (is_float) {
                    const b = try self.newTemp();
                    try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ b, elem_lt, desired.repr, op_lt });
                    des_op = b;
                }
                const pair = try self.newTemp();
                try self.emit("  {s} = cmpxchg ptr {s}, {s} {s}, {s} {s} seq_cst seq_cst\n", .{ pair, p, op_lt, exp_op, op_lt, des_op });
                const old_op = try self.newTemp();
                try self.emit("  {s} = extractvalue {{ {s}, i1 }} {s}, 0\n", .{ old_op, op_lt, pair });
                var old = old_op;
                if (is_float) {
                    const b = try self.newTemp();
                    try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ b, op_lt, old_op, elem_lt });
                    old = b;
                }
                const ok = try self.newTemp();
                try self.emit("  {s} = extractvalue {{ {s}, i1 }} {s}, 1\n", .{ ok, op_lt, pair });
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i1 {s}, 0\n", .{ t0, rlt, ok });
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ t1, rlt, t0, elem_lt, old });
                return .{ .repr = t1, .ty = result_ty };
            },
            .atomic_load, .atomic_store, .atomic_fetch_add, .atomic_fetch_sub, .atomic_swap, .atomic_fetch_and, .atomic_fetch_or, .atomic_fetch_xor => {
                const elem: Type = switch (target) {
                    .atomic_load => |t| t,
                    .atomic_store => |t| t,
                    .atomic_fetch_add => |t| t,
                    .atomic_fetch_sub => |t| t,
                    .atomic_swap => |t| t,
                    .atomic_fetch_and => |t| t,
                    .atomic_fetch_or => |t| t,
                    .atomic_fetch_xor => |t| t,
                    else => unreachable,
                };
                const rty = self.checked.exprType(receiver);
                const si = if (rty == .pointer) rty.pointer.elem.struct_t else rty.struct_t;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                var base_ptr: []const u8 = undefined;
                if (rty == .pointer) {
                    const rv = try self.genExpr(receiver);
                    base_ptr = rv.repr;
                } else {
                    const lv = try self.genLVal(receiver);
                    base_ptr = lv.ptr;
                }
                const p = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ p, struct_lt, base_ptr });
                const elt = try self.llvmTypeAlloc(elem);
                if (elem == .int and elem.int.bits == 128) {
                    self.uses_atomic128 = true;
                    switch (target) {
                        .atomic_load => {
                            try self.emit("  call void @klang.atomic128.lock()\n", .{});
                            const out = try self.newTemp();
                            try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, elt, p });
                            try self.emit("  call void @klang.atomic128.unlock()\n", .{});
                            return .{ .repr = out, .ty = elem };
                        },
                        .atomic_store => {
                            const val = try self.genArgVal(args[0], elem);
                            try self.emit("  call void @klang.atomic128.lock()\n", .{});
                            try self.emit("  store {s} {s}, ptr {s}\n", .{ elt, val.repr, p });
                            try self.emit("  call void @klang.atomic128.unlock()\n", .{});
                            return .{ .repr = "", .ty = .void };
                        },
                        .atomic_fetch_add, .atomic_fetch_sub, .atomic_swap, .atomic_fetch_and, .atomic_fetch_or, .atomic_fetch_xor => {
                            const val = try self.genArgVal(args[0], elem);
                            try self.emit("  call void @klang.atomic128.lock()\n", .{});
                            const old = try self.newTemp();
                            try self.emit("  {s} = load {s}, ptr {s}\n", .{ old, elt, p });
                            const nv = try self.newTemp();
                            switch (target) {
                                .atomic_swap => try self.emit("  {s} = add {s} {s}, 0\n", .{ nv, elt, val.repr }),
                                .atomic_fetch_add => try self.emit("  {s} = add {s} {s}, {s}\n", .{ nv, elt, old, val.repr }),
                                .atomic_fetch_sub => try self.emit("  {s} = sub {s} {s}, {s}\n", .{ nv, elt, old, val.repr }),
                                .atomic_fetch_and => try self.emit("  {s} = and {s} {s}, {s}\n", .{ nv, elt, old, val.repr }),
                                .atomic_fetch_or => try self.emit("  {s} = or {s} {s}, {s}\n", .{ nv, elt, old, val.repr }),
                                .atomic_fetch_xor => try self.emit("  {s} = xor {s} {s}, {s}\n", .{ nv, elt, old, val.repr }),
                                else => unreachable,
                            }
                            try self.emit("  store {s} {s}, ptr {s}\n", .{ elt, nv, p });
                            try self.emit("  call void @klang.atomic128.unlock()\n", .{});
                            return .{ .repr = old, .ty = elem };
                        },
                        else => unreachable,
                    }
                }
                const is_float = elem == .float;
                const bits: u32 = if (is_float) elem.float.bits else elem.int.bits;
                const align_bytes = @max(@as(u32, 1), bits / 8);
                const op_elt = if (is_float) try std.fmt.allocPrint(self.allocator, "i{d}", .{bits}) else elt;
                switch (target) {
                    .atomic_load => {
                        const raw = try self.newTemp();
                        try self.emit("  {s} = load atomic {s}, ptr {s} seq_cst, align {d}\n", .{ raw, op_elt, p, align_bytes });
                        if (is_float) {
                            const out = try self.newTemp();
                            try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ out, op_elt, raw, elt });
                            return .{ .repr = out, .ty = elem };
                        }
                        return .{ .repr = raw, .ty = elem };
                    },
                    .atomic_store => {
                        const val = try self.genArgVal(args[0], elem);
                        var v = val.repr;
                        if (is_float) {
                            const b = try self.newTemp();
                            try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ b, elt, val.repr, op_elt });
                            v = b;
                        }
                        try self.emit("  store atomic {s} {s}, ptr {s} seq_cst, align {d}\n", .{ op_elt, v, p, align_bytes });
                        return .{ .repr = "", .ty = .void };
                    },
                    .atomic_fetch_add, .atomic_fetch_sub, .atomic_swap, .atomic_fetch_and, .atomic_fetch_or, .atomic_fetch_xor => {
                        const val = try self.genArgVal(args[0], elem);
                        const op = switch (target) {
                            .atomic_fetch_add => if (is_float) "fadd" else "add",
                            .atomic_fetch_sub => if (is_float) "fsub" else "sub",
                            .atomic_fetch_and => "and",
                            .atomic_fetch_or => "or",
                            .atomic_fetch_xor => "xor",
                            else => "xchg",
                        };
                        var v = val.repr;
                        var rmw_elt = elt;
                        if (is_float and target == .atomic_swap) {
                            const b = try self.newTemp();
                            try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ b, elt, val.repr, op_elt });
                            v = b;
                            rmw_elt = op_elt;
                        }
                        const old_raw = try self.newTemp();
                        try self.emit("  {s} = atomicrmw {s} ptr {s}, {s} {s} seq_cst\n", .{ old_raw, op, p, rmw_elt, v });
                        if (is_float and target == .atomic_swap) {
                            const old = try self.newTemp();
                            try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ old, op_elt, old_raw, elt });
                            return .{ .repr = old, .ty = elem };
                        }
                        return .{ .repr = old_raw, .ty = elem };
                    },
                    else => unreachable,
                }
            },
            .allocator_init => {
                const result_ty = self.checked.exprType(expr);
                const ctx_val = try self.genExpr(args[0]);
                const alloc_val = try self.genExpr(args[1]);
                const free_val = try self.genExpr(args[2]);
                const realloc_val = try self.genExpr(args[3]);
                self.uses_allocator_init = true;
                const state = try self.allocHeapCell("%klang.alloc_ctx");
                const p0 = try self.newTemp();
                try self.emit("  {s} = getelementptr %klang.alloc_ctx, ptr {s}, i32 0, i32 0\n", .{ p0, state });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ ctx_val.repr, p0 });
                const p1 = try self.newTemp();
                try self.emit("  {s} = getelementptr %klang.alloc_ctx, ptr {s}, i32 0, i32 1\n", .{ p1, state });
                try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ alloc_val.repr, p1 });
                const p2 = try self.newTemp();
                try self.emit("  {s} = getelementptr %klang.alloc_ctx, ptr {s}, i32 0, i32 2\n", .{ p2, state });
                try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ free_val.repr, p2 });
                const p3 = try self.newTemp();
                try self.emit("  {s} = getelementptr %klang.alloc_ctx, ptr {s}, i32 0, i32 3\n", .{ p3, state });
                try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ realloc_val.repr, p3 });
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.allocator zeroinitializer, ptr {s}, 0\n", .{ t0, state });
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.allocator {s}, ptr @klang.alloc_adapt, 1\n", .{ t1, t0 });
                const t2 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.allocator {s}, ptr @klang.free_adapt, 2\n", .{ t2, t1 });
                const t3 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.allocator {s}, ptr @klang.realloc_adapt, 3\n", .{ t3, t2 });
                return .{ .repr = t3, .ty = result_ty };
            },
            .mutex_init => {
                const result_ty = self.checked.exprType(expr);
                const lt = try self.llvmTypeAlloc(result_ty);
                const si = result_ty.struct_t;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const mem = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 64)\n", .{mem});
                const init_rc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_init(ptr {s}, ptr null)\n", .{ init_rc, mem });
                const ptr = try self.newAlloca(lt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, struct_lt, ptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ mem, f0 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .rwlock_init => {
                const result_ty = self.checked.exprType(expr);
                const lt = try self.llvmTypeAlloc(result_ty);
                const si = result_ty.struct_t;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const mem = try self.newTemp();
                try self.emitCalloc(mem, 1, 256);
                const mrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_init(ptr {s}, ptr null)\n", .{ mrc, mem });
                const cptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ cptr, mem });
                const crc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_init(ptr {s}, ptr null)\n", .{ crc, cptr });
                const ptr = try self.newAlloca(lt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, struct_lt, ptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ mem, f0 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .condvar_init => {
                const result_ty = self.checked.exprType(expr);
                const lt = try self.llvmTypeAlloc(result_ty);
                const si = result_ty.struct_t;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                const mem = try self.newTemp();
                try self.emitCalloc(mem, 1, 80);
                const crc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_cond_init(ptr {s}, ptr null)\n", .{ crc, mem });
                const ptr = try self.newAlloca(lt);
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, struct_lt, ptr });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ mem, f0 });
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, lt, ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .rwlock_lock_read, .rwlock_unlock_read, .rwlock_lock_write, .rwlock_unlock_write, .rwlock_deinit => {
                const rty = self.checked.exprType(receiver);
                const si = if (rty == .pointer) rty.pointer.elem.struct_t else rty.struct_t;
                const struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{si.name});
                var base_ptr: []const u8 = undefined;
                if (rty == .pointer) {
                    const rv = try self.genExpr(receiver);
                    base_ptr = rv.repr;
                } else {
                    const lv = try self.genLVal(receiver);
                    base_ptr = lv.ptr;
                }
                const f0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, struct_lt, base_ptr });
                const inner = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ inner, f0 });
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, inner });
                const condp = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ condp, inner });
                switch (target) {
                    .rwlock_lock_read => {
                        const lrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                        const readerp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ readerp, inner });
                        const writerp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 132\n", .{ writerp, inner });
                        const wwp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 136\n", .{ wwp, inner });
                        const loop_lbl = try self.newLabel();
                        const wait_lbl = try self.newLabel();
                        const acquire_lbl = try self.newLabel();
                        try self.emit("  br label %{s}\n", .{loop_lbl});
                        self.startBlock(loop_lbl);
                        const wr = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ wr, writerp });
                        const has_wr = try self.newTemp();
                        try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ has_wr, wr });
                        const ww = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ ww, wwp });
                        const has_ww = try self.newTemp();
                        try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ has_ww, ww });
                        const busy = try self.newTemp();
                        try self.emit("  {s} = or i1 {s}, {s}\n", .{ busy, has_wr, has_ww });
                        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ busy, wait_lbl, acquire_lbl });
                        self.startBlock(wait_lbl);
                        const wrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_wait(ptr {s}, ptr {s})\n", .{ wrc, condp, mptr });
                        try self.emit("  br label %{s}\n", .{loop_lbl});
                        self.startBlock(acquire_lbl);
                        const rd = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ rd, readerp });
                        const rd1 = try self.newTemp();
                        try self.emit("  {s} = add i32 {s}, 1\n", .{ rd1, rd });
                        try self.emit("  store i32 {s}, ptr {s}\n", .{ rd1, readerp });
                        const urc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                    },
                    .rwlock_unlock_read => {
                        const lrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                        const readerp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ readerp, inner });
                        const rd = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ rd, readerp });
                        const rd1 = try self.newTemp();
                        try self.emit("  {s} = sub i32 {s}, 1\n", .{ rd1, rd });
                        try self.emit("  store i32 {s}, ptr {s}\n", .{ rd1, readerp });
                        const is_zero = try self.newTemp();
                        try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ is_zero, rd1 });
                        const bcast_lbl = try self.newLabel();
                        const unlock_lbl = try self.newLabel();
                        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_zero, bcast_lbl, unlock_lbl });
                        self.startBlock(bcast_lbl);
                        const brc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_broadcast(ptr {s})\n", .{ brc, condp });
                        try self.emit("  br label %{s}\n", .{unlock_lbl});
                        self.startBlock(unlock_lbl);
                        const urc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                    },
                    .rwlock_lock_write => {
                        const lrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                        const readerp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 128\n", .{ readerp, inner });
                        const writerp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 132\n", .{ writerp, inner });
                        const wwp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 136\n", .{ wwp, inner });
                        const ww = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ ww, wwp });
                        const ww1 = try self.newTemp();
                        try self.emit("  {s} = add i32 {s}, 1\n", .{ ww1, ww });
                        try self.emit("  store i32 {s}, ptr {s}\n", .{ ww1, wwp });
                        const loop_lbl = try self.newLabel();
                        const wait_lbl = try self.newLabel();
                        const acquire_lbl = try self.newLabel();
                        try self.emit("  br label %{s}\n", .{loop_lbl});
                        self.startBlock(loop_lbl);
                        const wr = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ wr, writerp });
                        const has_wr = try self.newTemp();
                        try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ has_wr, wr });
                        const rd = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ rd, readerp });
                        const has_rd = try self.newTemp();
                        try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ has_rd, rd });
                        const busy = try self.newTemp();
                        try self.emit("  {s} = or i1 {s}, {s}\n", .{ busy, has_wr, has_rd });
                        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ busy, wait_lbl, acquire_lbl });
                        self.startBlock(wait_lbl);
                        const wrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_wait(ptr {s}, ptr {s})\n", .{ wrc, condp, mptr });
                        try self.emit("  br label %{s}\n", .{loop_lbl});
                        self.startBlock(acquire_lbl);
                        const ww2 = try self.newTemp();
                        try self.emit("  {s} = load i32, ptr {s}\n", .{ ww2, wwp });
                        const ww3 = try self.newTemp();
                        try self.emit("  {s} = sub i32 {s}, 1\n", .{ ww3, ww2 });
                        try self.emit("  store i32 {s}, ptr {s}\n", .{ ww3, wwp });
                        try self.emit("  store i32 1, ptr {s}\n", .{writerp});
                        const urc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                    },
                    .rwlock_unlock_write => {
                        const lrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                        const writerp = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 132\n", .{ writerp, inner });
                        try self.emit("  store i32 0, ptr {s}\n", .{writerp});
                        const brc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_broadcast(ptr {s})\n", .{ brc, condp });
                        const urc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                    },
                    .rwlock_deinit => {
                        const crc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_destroy(ptr {s})\n", .{ crc, condp });
                        const mrc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_destroy(ptr {s})\n", .{ mrc, mptr });
                        try self.emit("  call void @free(ptr {s})\n", .{inner});
                    },
                    else => unreachable,
                }
                return .{ .repr = "", .ty = .void };
            },
            .mutex_lock, .mutex_unlock, .mutex_deinit, .mutex_try_lock => {
                const rv = try self.genExpr(receiver);
                const rty = self.checked.exprType(receiver);
                var inner: []const u8 = undefined;
                if (rty == .pointer) {
                    const mutex_lt = try self.llvmTypeAlloc(rty.pointer.elem.*);
                    const mutex_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{rty.pointer.elem.struct_t.name});
                    const f0 = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, mutex_struct_lt, rv.repr });
                    inner = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr {s}\n", .{ inner, f0 });
                    _ = mutex_lt;
                } else {
                    const rlt = try self.llvmTypeAlloc(rty);
                    inner = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ inner, rlt, rv.repr });
                }
                switch (target) {
                    .mutex_lock => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ rc, inner });
                    },
                    .mutex_unlock => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ rc, inner });
                    },
                    .mutex_deinit => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_destroy(ptr {s})\n", .{ rc, inner });
                        try self.emit("  call void @free(ptr {s})\n", .{inner});
                    },
                    .mutex_try_lock => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_mutex_trylock(ptr {s})\n", .{ rc, inner });
                        const ok = try self.newTemp();
                        try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ ok, rc });
                        return .{ .repr = ok, .ty = .bool_t };
                    },
                    else => unreachable,
                }
                return .{ .repr = "", .ty = .void };
            },
            .condvar_wait, .condvar_signal, .condvar_broadcast, .condvar_deinit => {
                const rv = try self.genExpr(receiver);
                const rty = self.checked.exprType(receiver);
                var inner: []const u8 = undefined;
                if (rty == .pointer) {
                    const cond_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{rty.pointer.elem.struct_t.name});
                    const f0 = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ f0, cond_struct_lt, rv.repr });
                    inner = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr {s}\n", .{ inner, f0 });
                } else {
                    const rlt = try self.llvmTypeAlloc(rty);
                    inner = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ inner, rlt, rv.repr });
                }
                switch (target) {
                    .condvar_wait => {
                        const av = try self.genExpr(args[0]);
                        const aty = self.checked.exprType(args[0]);
                        var mptr: []const u8 = undefined;
                        if (aty == .pointer) {
                            const m_si = aty.pointer.elem.struct_t;
                            const m_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{m_si.name});
                            const mf0 = try self.newTemp();
                            try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ mf0, m_struct_lt, av.repr });
                            mptr = try self.newTemp();
                            try self.emit("  {s} = load ptr, ptr {s}\n", .{ mptr, mf0 });
                        } else {
                            const mlt = try self.llvmTypeAlloc(aty);
                            mptr = try self.newTemp();
                            try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ mptr, mlt, av.repr });
                        }
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_wait(ptr {s}, ptr {s})\n", .{ rc, inner, mptr });
                    },
                    .condvar_signal => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_signal(ptr {s})\n", .{ rc, inner });
                    },
                    .condvar_broadcast => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_broadcast(ptr {s})\n", .{ rc, inner });
                    },
                    .condvar_deinit => {
                        const rc = try self.newTemp();
                        try self.emit("  {s} = call i32 @pthread_cond_destroy(ptr {s})\n", .{ rc, inner });
                        try self.emit("  call void @free(ptr {s})\n", .{inner});
                    },
                    else => unreachable,
                }
                return .{ .repr = "", .ty = .void };
            },
            .coroutine_yield => {
                const target_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr @klang.coro.yield_target\n", .{target_ptr});
                if (self.windows) {
                    try self.emit("  call void @SwitchToFiber(ptr {s})\n", .{target_ptr});
                } else if (self.coro_asm != 0) {
                    const cur_ctx = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr @klang.coro.cur\n", .{cur_ctx});
                    try self.emit("  call void @klang_ctx_switch(ptr {s}, ptr {s})\n", .{ cur_ctx, target_ptr });
                } else {
                    const cur_ctx = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr @klang.coro.cur\n", .{cur_ctx});
                    try self.emit("  call i32 @swapcontext(ptr {s}, ptr {s})\n", .{ cur_ctx, target_ptr });
                }
                return .{ .repr = "", .ty = .void };
            },
            .coroutine_is_done => {
                const recv_val = try self.genExpr(receiver);
                const recv_ty = self.checked.exprType(receiver);
                const handle_lt = try self.llvmTypeAlloc(recv_ty);
                const state = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ state, handle_lt, recv_val.repr });
                const donep = try self.newTemp();
                try self.emit("  {s} = getelementptr {{ %klang.fn, ptr, ptr, i32, ptr }}, ptr {s}, i32 0, i32 3\n", .{ donep, state });
                const done = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ done, donep });
                const res = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ res, done });
                return .{ .repr = res, .ty = .bool_t };
            },
            .coroutine_resume => {
                const recv_val = try self.genExpr(receiver);
                const recv_ty = self.checked.exprType(receiver);
                const handle_lt = try self.llvmTypeAlloc(recv_ty);
                const state = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ state, handle_lt, recv_val.repr });
                const donep = try self.newTemp();
                try self.emit("  {s} = getelementptr {{ %klang.fn, ptr, ptr, i32, ptr }}, ptr {s}, i32 0, i32 3\n", .{ donep, state });
                const done = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ done, donep });
                const is_done = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ is_done, done });
                const do_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_done, merge_lbl, do_lbl });
                self.startBlock(do_lbl);
                const cur = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr @klang.coro.cur\n", .{cur});
                const cur_null = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ cur_null, cur });
                const main_fiber = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr @klang.coro.main\n", .{main_fiber});
                const parent = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ parent, cur_null, main_fiber, cur });
                const parentp = try self.newTemp();
                try self.emit("  {s} = getelementptr {{ %klang.fn, ptr, ptr, i32, ptr }}, ptr {s}, i32 0, i32 4\n", .{ parentp, state });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ parent, parentp });
                const old_slot = try self.newAlloca("ptr");
                const old_target = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr @klang.coro.yield_target\n", .{old_target});
                try self.emit("  store ptr {s}, ptr {s}\n", .{ old_target, old_slot });
                try self.emit("  store ptr {s}, ptr @klang.coro.yield_target\n", .{parent});
                const fiberp = try self.newTemp();
                try self.emit("  {s} = getelementptr {{ %klang.fn, ptr, ptr, i32, ptr }}, ptr {s}, i32 0, i32 2\n", .{ fiberp, state });
                const fiber = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ fiber, fiberp });
                try self.emit("  store ptr {s}, ptr @klang.coro.cur\n", .{fiber});
                if (self.windows) {
                    try self.emit("  call void @SwitchToFiber(ptr {s})\n", .{fiber});
                } else if (self.coro_asm != 0) {
                    try self.emit("  call void @klang_ctx_switch(ptr {s}, ptr {s})\n", .{ parent, fiber });
                } else {
                    try self.emit("  call i32 @swapcontext(ptr {s}, ptr {s})\n", .{ parent, fiber });
                }
                try self.emit("  store ptr {s}, ptr @klang.coro.cur\n", .{parent});
                const old_restore = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_restore, old_slot });
                try self.emit("  store ptr {s}, ptr @klang.coro.yield_target\n", .{old_restore});
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                return .{ .repr = "", .ty = .void };
            },
            .coroutine_spawn => {
                const result_ty = self.checked.exprType(expr);
                const handle_ty = result_ty.result_t.ok.*;
                const handle_si = handle_ty.struct_t;
                const handle_lt = try self.llvmTypeAlloc(handle_ty);
                const handle_struct_lt = try std.fmt.allocPrint(self.allocator, "%struct.{s}", .{handle_si.name});
                const ctx_field_lt = try self.llvmTypeAlloc(handle_si.fields[0].ty.*);
                const tid_field_lt = try self.llvmTypeAlloc(handle_si.fields[1].ty.*);
                const fv = try self.genExpr(args[0]);
                const ft = self.checked.exprType(args[0]).func_t;
                const tuple_ty = self.checked.exprType(args[1]);
                const tuple_lt = try self.llvmTypeAlloc(tuple_ty);
                const args_val = try self.genExpr(args[1]);
                const state_lt = "{ %klang.fn, ptr, ptr, i32, ptr }";
                const tramp_name = try std.fmt.allocPrint(self.allocator, "__klang.coro.tramp.{d}", .{self.next_tramp_id});
                self.next_tramp_id += 1;
                var tr: std.ArrayList(u8) = .empty;
                if (self.windows or self.coro_asm != 0) {
                    try tr.print(self.allocator, "define void @{s}(ptr %state) {{\nentry:\n", .{tramp_name});
                } else {
                    try tr.print(self.allocator, "define void @{s}(i32 %lo, i32 %hi) {{\nentry:\n", .{tramp_name});
                    try tr.appendSlice(self.allocator, "  %lo64 = zext i32 %lo to i64\n  %hi64 = zext i32 %hi to i64\n  %hish = shl i64 %hi64, 32\n  %st64 = or i64 %lo64, %hish\n  %state = inttoptr i64 %st64 to ptr\n");
                }
                try tr.print(self.allocator, "  %fnp = getelementptr {s}, ptr %state, i32 0, i32 0\n", .{state_lt});
                try tr.appendSlice(self.allocator, "  %fnv = load %klang.fn, ptr %fnp\n");
                try tr.appendSlice(self.allocator, "  %fn = extractvalue %klang.fn %fnv, 0\n");
                try tr.appendSlice(self.allocator, "  %env = extractvalue %klang.fn %fnv, 1\n");
                try tr.print(self.allocator, "  %argp = getelementptr {s}, ptr %state, i32 0, i32 1\n", .{state_lt});
                try tr.appendSlice(self.allocator, "  %aptr = load ptr, ptr %argp\n");
                try tr.print(self.allocator, "  %args = load {s}, ptr %aptr\n", .{tuple_lt});
                try tr.appendSlice(self.allocator, "  call void @free(ptr %aptr)\n");
                for (0..ft.params.len) |i| {
                    try tr.print(self.allocator, "  %a{d} = extractvalue {s} %args, {d}\n", .{ i, tuple_lt, i });
                }
                var arg_buf: std.ArrayList(u8) = .empty;
                try arg_buf.appendSlice(self.allocator, "ptr %env");
                for (ft.params, 0..) |pty, i| {
                    const plt = try self.llvmTypeAlloc(pty);
                    try arg_buf.print(self.allocator, ", {s} %a{d}", .{ plt, i });
                }
                if (ft.ret == .void) {
                    try tr.print(self.allocator, "  call void %fn({s})\n", .{arg_buf.items});
                } else {
                    const rlt = try self.llvmTypeAlloc(ft.ret);
                    try tr.print(self.allocator, "  %r = call {s} %fn({s})\n", .{ rlt, arg_buf.items });
                }
                try tr.print(self.allocator, "  %donep = getelementptr {s}, ptr %state, i32 0, i32 3\n", .{state_lt});
                try tr.appendSlice(self.allocator, "  store i32 1, ptr %donep\n");
                try tr.print(self.allocator, "  %parp = getelementptr {s}, ptr %state, i32 0, i32 4\n", .{state_lt});
                try tr.appendSlice(self.allocator, "  %par = load ptr, ptr %parp\n");
                if (self.windows) {
                    try tr.appendSlice(self.allocator, "  call void @SwitchToFiber(ptr %par)\n");
                } else if (self.coro_asm != 0) {
                    try tr.print(self.allocator, "  %cctxp = getelementptr {s}, ptr %state, i32 0, i32 2\n", .{state_lt});
                    try tr.appendSlice(self.allocator, "  %cctx = load ptr, ptr %cctxp\n  call void @klang_ctx_switch(ptr %cctx, ptr %par)\n");
                } else {
                    try tr.print(self.allocator, "  %cctxp = getelementptr {s}, ptr %state, i32 0, i32 2\n", .{state_lt});
                    try tr.appendSlice(self.allocator, "  %cctx = load ptr, ptr %cctxp\n  call i32 @swapcontext(ptr %cctx, ptr %par)\n");
                }
                try tr.appendSlice(self.allocator, "  ret void\n}\n\n");
                try self.trampolines.append(self.allocator, try tr.toOwnedSlice(self.allocator));

                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ size_ptr, state_lt });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const state = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ state, bytes });
                const alloc_ok = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ alloc_ok, state });
                const alloc_lbl = try self.newLabel();
                const alloc_err_lbl = try self.newLabel();
                const conv_lbl = try self.newLabel();
                const have_lbl = try self.newLabel();
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const merge_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ alloc_ok, alloc_lbl, alloc_err_lbl });
                self.startBlock(alloc_lbl);
                const fnp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fnp, state_lt, state });
                try self.emit("  store %klang.fn {s}, ptr {s}\n", .{ fv.repr, fnp });
                const asize = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 1\n", .{ asize, tuple_lt });
                const abytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ abytes, asize });
                const aptr = try self.newTemp();
                try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ aptr, abytes });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ tuple_lt, args_val.repr, aptr });
                const argp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ argp, state_lt, state });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ aptr, argp });
                const donep = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 3\n", .{ donep, state_lt, state });
                try self.emit("  store i32 0, ptr {s}\n", .{donep});
                const parp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 4\n", .{ parp, state_lt, state });
                try self.emit("  store ptr null, ptr {s}\n", .{parp});
                const mainp = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr @klang.coro.main\n", .{mainp});
                const has_main = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ has_main, mainp });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ has_main, have_lbl, conv_lbl });
                self.startBlock(conv_lbl);
                if (self.windows) {
                    const new_main = try self.newTemp();
                    try self.emit("  {s} = call ptr @ConvertThreadToFiber(ptr null)\n", .{new_main});
                    try self.emit("  store ptr {s}, ptr @klang.coro.main\n", .{new_main});
                    try self.emit("  br label %{s}\n", .{have_lbl});
                } else if (self.coro_asm != 0) {
                    const new_main = try self.newTemp();
                    const main_bytes: i64 = if (self.coro_asm == 2 or self.coro_asm == 3 or self.coro_asm == 5 or self.coro_asm == 7) 256 else 64;
                    try self.emitCalloc(new_main, 1, @intCast(main_bytes));
                    const main_ok = try self.newTemp();
                    try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ main_ok, new_main });
                    const main_err_lbl = try self.newLabel();
                    const main_init_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ main_ok, main_init_lbl, main_err_lbl });
                    self.startBlock(main_err_lbl);
                    try self.emit("  br label %{s}\n", .{err_lbl});
                    self.startBlock(main_init_lbl);
                    try self.emit("  store ptr {s}, ptr @klang.coro.main\n", .{new_main});
                    try self.emit("  br label %{s}\n", .{have_lbl});
                } else {
                    const new_main = try self.newTemp();
                    try self.emitCalloc(new_main, 1, 1024);
                    const main_ok = try self.newTemp();
                    try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ main_ok, new_main });
                    const main_err_lbl = try self.newLabel();
                    const main_init_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ main_ok, main_init_lbl, main_err_lbl });
                    self.startBlock(main_err_lbl);
                    try self.emit("  br label %{s}\n", .{err_lbl});
                    self.startBlock(main_init_lbl);
                    try self.emit("  call i32 @getcontext(ptr {s})\n", .{new_main});
                    try self.emit("  store ptr {s}, ptr @klang.coro.main\n", .{new_main});
                    try self.emit("  br label %{s}\n", .{have_lbl});
                }
                self.startBlock(have_lbl);
                const fiber = try self.newTemp();
                if (self.windows) {
                    try self.emit("  {s} = call ptr @CreateFiber(i64 65536, ptr @{s}, ptr {s})\n", .{ fiber, tramp_name, state });
                } else if (self.coro_asm != 0) {
                    const ctx_bytes: i64 = if (self.coro_asm == 2 or self.coro_asm == 3 or self.coro_asm == 5 or self.coro_asm == 7) 256 else 64;
                    try self.emitCalloc(fiber, 1, @intCast(ctx_bytes));
                    const ctx_ok = try self.newTemp();
                    try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ ctx_ok, fiber });
                    const ctx_err_lbl = try self.newLabel();
                    const ctx_ok_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ctx_ok, ctx_ok_lbl, ctx_err_lbl });
                    self.startBlock(ctx_err_lbl);
                    try self.emit("  br label %{s}\n", .{err_lbl});
                    self.startBlock(ctx_ok_lbl);
                    const stack = try self.newTemp();
                    try self.emit("  {s} = call ptr @malloc(i64 65536)\n", .{stack});
                    const stack_ok = try self.newTemp();
                    try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ stack_ok, stack });
                    const stack_err_lbl = try self.newLabel();
                    const stack_ok_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ stack_ok, stack_ok_lbl, stack_err_lbl });
                    self.startBlock(stack_err_lbl);
                    try self.emit("  br label %{s}\n", .{err_lbl});
                    self.startBlock(stack_ok_lbl);
                    const top = try self.newTemp();
                    try self.emit("  {s} = getelementptr i8, ptr {s}, i64 65536\n", .{ top, stack });
                    const top_i = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ top_i, top });
                    const entry_i = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr @klang_ctx_entry to i64\n", .{entry_i});
                    const st_i = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ st_i, state });
                    const tr_i = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr @{s} to i64\n", .{ tr_i, tramp_name });
                    if (self.coro_asm == 2 or self.coro_asm == 7) {
                        const sp_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 96\n", .{ sp_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ top_i, sp_ptr });
                        const x30_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 88\n", .{ x30_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ entry_i, x30_ptr });
                        const x19_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ x19_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ st_i, x19_ptr });
                        const x20_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 8\n", .{ x20_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ tr_i, x20_ptr });
                    } else if (self.coro_asm == 3) {
                        const sp_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 104\n", .{ sp_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ top_i, sp_ptr });
                        const ra_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 96\n", .{ ra_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ entry_i, ra_ptr });
                        const s0_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ s0_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ st_i, s0_ptr });
                        const s1_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 8\n", .{ s1_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ tr_i, s1_ptr });
                    } else if (self.coro_asm == 4) {
                        const sp_i = try self.newTemp();
                        try self.emit("  {s} = and i64 {s}, -16\n", .{ sp_i, top_i });
                        const esp_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 32\n", .{ esp_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ sp_i, esp_ptr });
                        const eip_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 40\n", .{ eip_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ entry_i, eip_ptr });
                        const esi_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 8\n", .{ esi_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ st_i, esi_ptr });
                        const edi_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 16\n", .{ edi_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ tr_i, edi_ptr });
                    } else if (self.coro_asm == 5) {
                        const sp_i = try self.newTemp();
                        try self.emit("  {s} = and i64 {s}, -8\n", .{ sp_i, top_i });
                        const sp_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 64\n", .{ sp_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ sp_i, sp_ptr });
                        const lr_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 72\n", .{ lr_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ entry_i, lr_ptr });
                        const r4_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ r4_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ st_i, r4_ptr });
                        const r5_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 8\n", .{ r5_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ tr_i, r5_ptr });
                    } else {
                        const rsp_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 48\n", .{ rsp_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ top_i, rsp_ptr });
                        const rip_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 56\n", .{ rip_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ entry_i, rip_ptr });
                        const r12_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 16\n", .{ r12_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ st_i, r12_ptr });
                        const r13_ptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 24\n", .{ r13_ptr, fiber });
                        try self.emit("  store i64 {s}, ptr {s}\n", .{ tr_i, r13_ptr });
                    }
                } else {
                    try self.emitCalloc(fiber, 1, 1024);
                    const ctx_ok = try self.newTemp();
                    try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ ctx_ok, fiber });
                    const ctx_err_lbl = try self.newLabel();
                    const ctx_ok_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ ctx_ok, ctx_ok_lbl, ctx_err_lbl });
                    self.startBlock(ctx_err_lbl);
                    try self.emit("  br label %{s}\n", .{err_lbl});
                    self.startBlock(ctx_ok_lbl);
                    const stack = try self.newTemp();
                    try self.emit("  {s} = call ptr @malloc(i64 65536)\n", .{stack});
                    const stack_ok = try self.newTemp();
                    try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ stack_ok, stack });
                    const stack_err_lbl = try self.newLabel();
                    const stack_ok_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ stack_ok, stack_ok_lbl, stack_err_lbl });
                    self.startBlock(stack_err_lbl);
                    try self.emit("  br label %{s}\n", .{err_lbl});
                    self.startBlock(stack_ok_lbl);
                    const ssp = try self.newTemp();
                    try self.emit("  {s} = getelementptr i8, ptr {s}, i64 16\n", .{ ssp, fiber });
                    try self.emit("  store ptr {s}, ptr {s}\n", .{ stack, ssp });
                    const sflags = try self.newTemp();
                    try self.emit("  {s} = getelementptr i8, ptr {s}, i64 24\n", .{ sflags, fiber });
                    try self.emit("  store i32 0, ptr {s}\n", .{sflags});
                    const ssize = try self.newTemp();
                    try self.emit("  {s} = getelementptr i8, ptr {s}, i64 32\n", .{ ssize, fiber });
                    try self.emit("  store i64 65536, ptr {s}\n", .{ssize});
                    try self.emit("  call i32 @getcontext(ptr {s})\n", .{fiber});
                    const st_int = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ st_int, state });
                    const lo = try self.newTemp();
                    try self.emit("  {s} = trunc i64 {s} to i32\n", .{ lo, st_int });
                    const hi64 = try self.newTemp();
                    try self.emit("  {s} = lshr i64 {s}, 32\n", .{ hi64, st_int });
                    const hi = try self.newTemp();
                    try self.emit("  {s} = trunc i64 {s} to i32\n", .{ hi, hi64 });
                    try self.emit("  call void (ptr, ptr, i32, ...) @makecontext(ptr {s}, ptr @{s}, i32 2, i32 {s}, i32 {s})\n", .{ fiber, tramp_name, lo, hi });
                }
                const fiber_ok = try self.newTemp();
                try self.emit("  {s} = icmp ne ptr {s}, null\n", .{ fiber_ok, fiber });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ fiber_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                const fiberp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 2\n", .{ fiberp, state_lt, state });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ fiber, fiberp });
                const handle_ptr = try self.newAlloca(handle_lt);
                const hf0 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ hf0, handle_struct_lt, handle_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ ctx_field_lt, state, hf0 });
                const hf1 = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ hf1, handle_struct_lt, handle_ptr });
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ tid_field_lt, hf1 });
                const handle_val = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ handle_val, handle_lt, handle_ptr });
                const res_ptr = try self.newAlloca(try self.llvmTypeAlloc(result_ty));
                const rlt = try self.llvmTypeAlloc(result_ty);
                const ok0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ ok0, rlt });
                const ok1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ ok1, rlt, ok0, handle_lt, handle_val });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, ok1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(alloc_err_lbl);
                try self.emit("  br label %{s}\n", .{err_lbl});
                self.startBlock(err_lbl);
                try self.emit("  call void @free(ptr {s})\n", .{state});
                const err_id = self.checked.errorTagId("CreateFailed") orelse 0;
                const er0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ er0, rlt });
                const er1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ er1, rlt, er0, err_id });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, er1, res_ptr });
                try self.emit("  br label %{s}\n", .{merge_lbl});
                self.startBlock(merge_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                return .{ .repr = out, .ty = result_ty };
            },
            .thread_detach => {
                const recv_val = try self.genExpr(receiver);
                const recv_ty = self.checked.exprType(receiver);
                const thread_lt = try self.llvmTypeAlloc(recv_ty);
                const tid_i64 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ tid_i64, thread_lt, recv_val.repr });
                const tid = try self.tidToPthread(tid_i64);
                const rc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_detach({s} {s})\n", .{ rc, self.pthreadType(), tid });
                return .{ .repr = "", .ty = .void };
            },
            .task_is_done => {
                const recv_val = try self.genExpr(receiver);
                const recv_ty = self.checked.exprType(receiver);
                const thread_lt = try self.llvmTypeAlloc(recv_ty);
                const ctx = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ctx, thread_lt, recv_val.repr });
                const sp = try self.newTemp();
                try self.emit("  {s} = getelementptr {{ ptr, %klang.fn, ptr, ptr }}, ptr {s}, i32 0, i32 3\n", .{ sp, ctx });
                const state = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ state, sp });
                const mptr = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 0\n", .{ mptr, state });
                const lrc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_lock(ptr {s})\n", .{ lrc, mptr });
                const donep = try self.newTemp();
                try self.emit("  {s} = getelementptr i8, ptr {s}, i64 144\n", .{ donep, state });
                const done = try self.newTemp();
                try self.emit("  {s} = load i32, ptr {s}\n", .{ done, donep });
                const urc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_mutex_unlock(ptr {s})\n", .{ urc, mptr });
                const res = try self.newTemp();
                try self.emit("  {s} = icmp ne i32 {s}, 0\n", .{ res, done });
                return .{ .repr = res, .ty = .bool_t };
            },
            .thread_join, .task_join => {
                const is_task = target == .task_join;
                const recv_val = try self.genExpr(receiver);
                const thread_ty = self.checked.exprType(receiver);
                const thread_lt = try self.llvmTypeAlloc(thread_ty);
                const ctx = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ctx, thread_lt, recv_val.repr });
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                if (is_task) {
                    const sp = try self.newTemp();
                    try self.emit("  {s} = getelementptr {{ ptr, %klang.fn, ptr, ptr }}, ptr {s}, i32 0, i32 3\n", .{ sp, ctx });
                    const state = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr {s}\n", .{ state, sp });
                    try self.emit("  call void @klang.runtime.await_state(ptr {s})\n", .{state});
                    const cellp = try self.newTemp();
                    try self.emit("  {s} = getelementptr i8, ptr {s}, i64 160\n", .{ cellp, state });
                    const cell = try self.newTemp();
                    try self.emit("  {s} = load ptr, ptr {s}\n", .{ cell, cellp });
                    const elem_ty = self.checked.task_elems.get(thread_ty.struct_t).?;
                    const elem_lt = try self.payloadType(elem_ty);
                    const cell_lt = try std.fmt.allocPrint(self.allocator, "{{ i8, {s} }}", .{elem_lt});
                    const c0 = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ c0, cell_lt, cell });
                    const ctag = try self.newTemp();
                    try self.emit("  {s} = load i8, ptr {s}\n", .{ ctag, c0 });
                    const c1 = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ c1, cell_lt, cell });
                    const cpay = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ cpay, elem_lt, c1 });
                    try self.emit("  call void @free(ptr {s})\n", .{cell});
                    const res_ptr = try self.newAlloca(rlt);
                    const wok = try self.newTemp();
                    try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ wok, ctag });
                    const good = wok;
                    const ok_lbl = try self.newLabel();
                    const err_lbl = try self.newLabel();
                    const merge_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ good, ok_lbl, err_lbl });
                    self.startBlock(ok_lbl);
                    const o0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, rlt });
                    const o1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o1, rlt, o0, elem_lt, cpay });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, o1, res_ptr });
                    try self.emit("  br label %{s}\n", .{merge_lbl});
                    self.startBlock(err_lbl);
                    const err_id = self.checked.errorTagId("SpawnFailed") orelse 0;
                    const e0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ e0, rlt });
                    const e1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, {s} zeroinitializer, 1\n", .{ e1, rlt, e0, elem_lt });
                    const e2 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ e2, rlt, e1, err_id });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ rlt, e2, res_ptr });
                    try self.emit("  br label %{s}\n", .{merge_lbl});
                    self.startBlock(merge_lbl);
                    const out = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, rlt, res_ptr });
                    return .{ .repr = out, .ty = result_ty };
                }
                const tid_i64 = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ tid_i64, thread_lt, recv_val.repr });
                const tid = try self.tidToPthread(tid_i64);
                const rc = try self.newTemp();
                try self.emit("  {s} = call i32 @pthread_join({s} {s}, ptr null)\n", .{ rc, self.pthreadType(), tid });
                try self.emit("  call void @free(ptr {s})\n", .{ctx});
                const ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i32 {s}, 0\n", .{ ok, rc });
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 0, i8 1\n", .{ tag, ok });
                const err_id = self.checked.errorTagId("SpawnFailed") orelse 0;
                const r0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ r0, rlt, tag });
                const r1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ r1, rlt, r0, err_id });
                return .{ .repr = r1, .ty = result_ty };
            },
            .func_value => unreachable,
            .func_ref => unreachable,
            .std_assert => {
                const cond = try self.genExpr(args[0]);
                const mt = self.checked.exprType(args[1]);
                const is_u8_array = mt == .array and isU8Type(mt.array.elem.*);
                const mval = if (is_u8_array) try self.genArrayDecay(args[1], .str) else try self.genExpr(args[1]);
                const mty = if (is_u8_array) Type.str else mt;
                const ok_lbl = try self.newLabel();
                const fail_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cond.repr, ok_lbl, fail_lbl });
                self.startBlock(fail_lbl);
                try self.emitPanicValue(mval, mty);
                try self.emit("  unreachable\n", .{});
                self.startBlock(ok_lbl);
                return .{ .repr = "", .ty = .void };
            },
            .testing_expect_eq => return try self.emitTestingAssert(expr, .eq, args),
            .testing_expect_ne => return try self.emitTestingAssert(expr, .ne, args),
            .testing_expect_true => return try self.emitTestingAssert(expr, .true_, args),
            .testing_expect_false => return try self.emitTestingAssert(expr, .false_, args),
            .testing_expect_ok => return try self.emitTestingAssert(expr, .ok, args),
            .testing_expect_err => return try self.emitTestingAssert(expr, .err, args),
            .testing_expect_some => return try self.emitTestingAssert(expr, .some, args),
            .testing_expect_none => return try self.emitTestingAssert(expr, .none, args),
            .testing_all => return try self.genTestingAll(expr, args),
            .testing_unwrap_ok => return try self.genTestingUnwrapOk(expr, args),
            .testing_t_expect => |tinfo| return try self.emitTestingTAssert(expr, tinfo, receiver, args),
            .builtin_panic => {
                const arg = args[0];
                const arg_ty = self.checked.exprType(arg);
                const is_u8_array = arg_ty == .array and isU8Type(arg_ty.array.elem.*);
                const val = if (is_u8_array) try self.genArrayDecay(arg, .str) else try self.genExpr(arg);
                const ty = if (is_u8_array) Type.str else arg_ty;
                try self.emitPanicValue(val, ty);
                return .{ .repr = "", .ty = .void };
            },
            .builtin_println, .builtin_print => {
                const arg = args[0];
                const arg_ty = self.checked.exprType(arg);
                const is_u8_array = arg_ty == .array and isU8Type(arg_ty.array.elem.*);
                const val = if (is_u8_array) try self.genArrayDecay(arg, .str) else try self.genExpr(arg);
                const ty = if (is_u8_array) Type.str else arg_ty;
                if (target == .builtin_println) {
                    try self.emitPrintln(val, ty);
                } else switch (ty) {
                    .optional_t, .result_t, .struct_t, .union_t, .array, .pointer, .interface_t, .func_t, .allocator, .enum_t => try self.emitPrintValue(val, ty),
                    .slice => |sl| if (isU8Type(sl.elem.*)) try self.emitPrintScalar(val, ty, false) else try self.emitPrintValue(val, ty),
                    else => try self.emitPrintScalar(val, ty, false),
                }
                return .{ .repr = "", .ty = .void };
            },
            .array_list_init => |elem| {
                const alloc_val = try self.genExpr(args[0]);
                const list_ty = self.checked.exprType(expr);
                const lt = try self.llvmTypeAlloc(list_ty);
                const t = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, %klang.allocator {s}, 3\n", .{ t, lt, alloc_val.repr });
                _ = elem;
                return .{ .repr = t, .ty = list_ty };
            },
            .array_list_append => |elem| {
                const lv = try self.genLVal(receiver);
                const base = lv.ptr;
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_val = try self.genExpr(args[0]);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const ptr_field = try self.listFieldPtr(list_lt, base, 0);
                const len_field = try self.listFieldPtr(list_lt, base, 1);
                const cap_field = try self.listFieldPtr(list_lt, base, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
                const new_len = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ new_len, old_len });
                const doubled = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
                const cap_cand = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ cap_cand, try self.icmpGtI64(doubled, "4"), doubled });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ need_grow, old_cap, new_len });
                const final_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ final_cap, need_grow, cap_cand, old_cap });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, final_cap });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, base);
                const raw = try self.emitReallocBytes(alloc_val, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_len = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_len, failed, old_len, new_len });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, final_cap });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, ptr_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_len, len_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_field });
                const store_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_lbl, store_lbl });
                self.startBlock(store_lbl);
                const dst = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ dst, elem_lt, raw, old_len });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, elem_val.repr, dst });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                return self.emitAllocResult(expr, tag, "", .void);
            },
            .array_list_append_slice => |elem| {
                const lv = try self.genLVal(receiver);
                const base = lv.ptr;
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const arg_actual = self.checked.exprType(args[0]);
                const is_u8 = elem == .int and elem.int.signed == false and elem.int.bits == 8;
                const slice_elem = try self.allocator.create(Type);
                slice_elem.* = elem;
                const arg_val = if (arg_actual == .array)
                    try self.genArrayDecay(args[0], if (is_u8) .str else Type{ .slice = .{ .elem = slice_elem, .is_const = true } })
                else
                    try self.genExpr(args[0]);
                const arg_lt = try self.llvmTypeAlloc(arg_val.ty);
                const src_ptr = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ src_ptr, arg_lt, arg_val.repr });
                const src_len = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ src_len, arg_lt, arg_val.repr });
                const elem_lt = try self.llvmTypeAlloc(elem);
                const copy_size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ copy_size_ptr, elem_lt, src_len });
                const copy_bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ copy_bytes, copy_size_ptr });
                const ptr_field = try self.listFieldPtr(list_lt, base, 0);
                const len_field = try self.listFieldPtr(list_lt, base, 1);
                const cap_field = try self.listFieldPtr(list_lt, base, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
                const new_len = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ new_len, old_len, src_len });
                const doubled = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
                const cap_cand = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ cap_cand, try self.icmpGtI64(doubled, "4"), doubled });
                const cap_cand2 = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ cap_cand2, try self.icmpGtI64(cap_cand, new_len), cap_cand, new_len });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ need_grow, old_cap, new_len });
                const final_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ final_cap, need_grow, cap_cand2, old_cap });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, final_cap });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, base);
                const raw = try self.emitReallocBytes(alloc_val, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_len = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_len, failed, old_len, new_len });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, final_cap });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, ptr_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_len, len_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_field });
                const copy_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_lbl, copy_lbl });
                self.startBlock(copy_lbl);
                const dst = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ dst, elem_lt, raw, old_len });
                try self.emit("  call void @llvm.memcpy.p0.p0.i64(ptr {s}, ptr {s}, i64 {s}, i1 false)\n", .{ dst, src_ptr, copy_bytes });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                return self.emitAllocResult(expr, tag, "", .void);
            },
            .array_list_clear => {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                try self.emit("  store i64 0, ptr {s}\n", .{len_field});
                return .{ .repr = "", .ty = .void };
            },
            .array_list_deinit => {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const cap_field = try self.listFieldPtr(list_lt, lv.ptr, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, lv.ptr);
                try self.emitFreePtr(alloc_val, old_ptr);
                try self.emit("  store ptr null, ptr {s}\n", .{ptr_field});
                try self.emit("  store i64 0, ptr {s}\n", .{len_field});
                try self.emit("  store i64 0, ptr {s}\n", .{cap_field});
                return .{ .repr = "", .ty = .void };
            },
            .array_list_to_owned => {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const cap_field = try self.listFieldPtr(list_lt, lv.ptr, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                try self.emit("  store ptr null, ptr {s}\n", .{ptr_field});
                try self.emit("  store i64 0, ptr {s}\n", .{len_field});
                try self.emit("  store i64 0, ptr {s}\n", .{cap_field});
                const s0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ s0, old_ptr });
                const s1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ s1, s0, old_len });
                const result_ty = self.checked.exprType(expr);
                return self.emitAllocResult(expr, "0", s1, result_ty.result_t.ok.*);
            },
            .array_list_pop => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const opt_ty = self.checked.exprType(expr);
                const opt_lt = try self.llvmTypeAlloc(opt_ty);
                const res_ptr = try self.newAlloca(opt_lt);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ len, len_field });
                const empty = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ empty, len });
                const none_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ empty, none_lbl, some_lbl });
                self.startBlock(none_lbl);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, opt_lt });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, o0, res_ptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(some_lbl);
                const new_len = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n", .{ new_len, len });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ new_len, len_field });
                const ep = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ ep, elem_lt, raw, new_len });
                const ev = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ ev, elem_lt, ep });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o1, opt_lt });
                const o2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o2, opt_lt, o1, elem_lt, ev });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, o2, res_ptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, opt_lt, res_ptr });
                return .{ .repr = out, .ty = opt_ty };
            },
            .array_list_get => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const idx = try self.genIndexI64(args[0]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ len, len_field });
                try self.emitArrayListIndexBoundsCheck(idx, len);
                const ep = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ ep, elem_lt, raw, idx });
                const ev = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ ev, elem_lt, ep });
                return .{ .repr = ev, .ty = elem };
            },
            .array_list_reverse => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const rawp = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, rawp });
                const lenp = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ len, lenp });
                const i_ptr = try self.newAlloca("i64");
                const j_ptr = try self.newAlloca("i64");
                const j0 = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n  store i64 0, ptr {s}\n  store i64 {s}, ptr {s}\n", .{ j0, len, i_ptr, j0, j_ptr });
                const cond_l = try self.newLabel();
                const body_l = try self.newLabel();
                const exit_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_l});
                self.startBlock(cond_l);
                const i = try self.newTemp();
                const j = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n  {s} = load i64, ptr {s}\n", .{ i, i_ptr, j, j_ptr });
                const cmp = try self.newTemp();
                try self.emit("  {s} = icmp slt i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, i, j, cmp, body_l, exit_l });
                self.startBlock(body_l);
                const pi = try self.newTemp();
                const pj = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ pi, elem_lt, raw, i, pj, elem_lt, raw, j });
                const vi = try self.newTemp();
                const vj = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n  {s} = load {s}, ptr {s}\n", .{ vi, elem_lt, pi, vj, elem_lt, pj });
                try self.emit("  store {s} {s}, ptr {s}\n  store {s} {s}, ptr {s}\n", .{ elem_lt, vj, pi, elem_lt, vi, pj });
                const ni = try self.newTemp();
                const nj = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  {s} = sub i64 {s}, 1\n  store i64 {s}, ptr {s}\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ ni, i, nj, j, ni, i_ptr, nj, j_ptr, cond_l });
                self.startBlock(exit_l);
                return .{ .repr = "", .ty = .void };
            },
            .array_list_index_of, .array_list_contains => |elem| {
                const is_index = target == .array_list_index_of;
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ len, len_field });
                const needle = try self.genArgVal(args[0], elem);
                const res_ty = self.checked.exprType(expr);
                const res_lt = try self.llvmTypeAlloc(res_ty);
                const res_ptr = try self.newAlloca(res_lt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ res_lt, res_ptr });
                const idx_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{idx_ptr});
                const loop_l = try self.newLabel();
                const body_l = try self.newLabel();
                const found_l = try self.newLabel();
                const done_l = try self.newLabel();
                try self.emit("  br label %{s}\n", .{loop_l});
                self.startBlock(loop_l);
                const idx = try self.newTemp();
                const cond = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n  {s} = icmp slt i64 {s}, {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ idx, idx_ptr, cond, idx, len, cond, body_l, done_l });
                self.startBlock(body_l);
                const ep = try self.newTemp();
                const ev = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  {s} = load {s}, ptr {s}\n", .{ ep, elem_lt, raw, idx, ev, elem_lt, ep });
                const cmp = try self.newTemp();
                switch (elem) {
                    .float => try self.emit("  {s} = fcmp oeq {s} {s}, {s}\n", .{ cmp, elem_lt, ev, needle.repr }),
                    else => try self.emit("  {s} = icmp eq {s} {s}, {s}\n", .{ cmp, elem_lt, ev, needle.repr }),
                }
                const next_idx = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br i1 {s}, label %{s}, label %{s}\n", .{ next_idx, idx, next_idx, idx_ptr, cmp, found_l, loop_l });
                self.startBlock(found_l);
                if (is_index) {
                    const o0 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o0, res_lt });
                    const o1 = try self.newTemp();
                    try self.emit("  {s} = insertvalue {s} {s}, i64 {s}, 1\n  store {s} {s}, ptr {s}\n", .{ o1, res_lt, o0, idx, res_lt, o1, res_ptr });
                } else {
                    try self.emit("  store {s} 1, ptr {s}\n", .{ res_lt, res_ptr });
                }
                try self.emit("  br label %{s}\n", .{done_l});
                self.startBlock(done_l);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, res_lt, res_ptr });
                return .{ .repr = out, .ty = res_ty };
            },
            .array_list_set => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const idx = try self.genIndexI64(args[0]);
                const val = try self.genExpr(args[1]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ len, len_field });
                try self.emitArrayListIndexBoundsCheck(idx, len);
                const ep = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ ep, elem_lt, raw, idx });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, val.repr, ep });
                return .{ .repr = "", .ty = .void };
            },
            .array_list_first, .array_list_last => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const opt_ty = self.checked.exprType(expr);
                const opt_lt = try self.llvmTypeAlloc(opt_ty);
                const res_ptr = try self.newAlloca(opt_lt);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ len, len_field });
                const empty = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ empty, len });
                const none_lbl = try self.newLabel();
                const some_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ empty, none_lbl, some_lbl });
                self.startBlock(none_lbl);
                const o0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 0, 0\n", .{ o0, opt_lt });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, o0, res_ptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(some_lbl);
                var pick: []const u8 = "0";
                if (target == .array_list_last) {
                    const lm1 = try self.newTemp();
                    try self.emit("  {s} = sub i64 {s}, 1\n", .{ lm1, len });
                    pick = lm1;
                }
                const ep = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ ep, elem_lt, raw, pick });
                const ev = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ ev, elem_lt, ep });
                const o1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 1, 0\n", .{ o1, opt_lt });
                const o2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ o2, opt_lt, o1, elem_lt, ev });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ opt_lt, o2, res_ptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const out = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ out, opt_lt, res_ptr });
                return .{ .repr = out, .ty = opt_ty };
            },
            .array_list_insert => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const idx = try self.genIndexI64(args[0]);
                const item = try self.genExpr(args[1]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const cap_field = try self.listFieldPtr(list_lt, lv.ptr, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
                const idx_oob = try self.newTemp();
                try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ idx_oob, idx, old_len });
                try self.emitArrayListBoundsFailIf(idx_oob);
                const new_len = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ new_len, old_len });
                const doubled = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
                const cap_cand = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ cap_cand, try self.icmpGtI64(doubled, "4"), doubled });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ need_grow, old_cap, new_len });
                const final_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ final_cap, need_grow, cap_cand, old_cap });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, final_cap });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, lv.ptr);
                const raw = try self.emitReallocBytes(alloc_val, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_len = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_len, failed, old_len, new_len });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, final_cap });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, ptr_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_len, len_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_field });
                const work_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_lbl, work_lbl });
                self.startBlock(work_lbl);
                const count = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, {s}\n", .{ count, old_len, idx });
                const move_size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ move_size_ptr, elem_lt, count });
                const move_bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ move_bytes, move_size_ptr });
                const src = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ src, elem_lt, raw, idx });
                const idx1 = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ idx1, idx });
                const dst = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ dst, elem_lt, raw, idx1 });
                try self.emit("  call void @llvm.memmove.p0.p0.i64(ptr {s}, ptr {s}, i64 {s}, i1 false)\n", .{ dst, src, move_bytes });
                const item_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ item_ptr, elem_lt, raw, idx });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, item.repr, item_ptr });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                return self.emitAllocResult(expr, tag, "", .void);
            },
            .array_list_ordered_remove => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const idx = try self.genIndexI64(args[0]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                try self.emitArrayListIndexBoundsCheck(idx, old_len);
                const item_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ item_ptr, elem_lt, raw, idx });
                const removed = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ removed, elem_lt, item_ptr });
                const count = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, {s}\n", .{ count, old_len, idx });
                const count2 = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n", .{ count2, count });
                const move_size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ move_size_ptr, elem_lt, count2 });
                const move_bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ move_bytes, move_size_ptr });
                const idx1 = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ idx1, idx });
                const src = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ src, elem_lt, raw, idx1 });
                try self.emit("  call void @llvm.memmove.p0.p0.i64(ptr {s}, ptr {s}, i64 {s}, i1 false)\n", .{ item_ptr, src, move_bytes });
                const new_len = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n", .{ new_len, old_len });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ new_len, len_field });
                return .{ .repr = removed, .ty = elem };
            },
            .array_list_swap_remove => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const idx = try self.genIndexI64(args[0]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const raw = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ raw, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                try self.emitArrayListIndexBoundsCheck(idx, old_len);
                const item_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ item_ptr, elem_lt, raw, idx });
                const removed = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ removed, elem_lt, item_ptr });
                const last_idx = try self.newTemp();
                try self.emit("  {s} = sub i64 {s}, 1\n", .{ last_idx, old_len });
                const last_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ last_ptr, elem_lt, raw, last_idx });
                const last = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ last, elem_lt, last_ptr });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, last, item_ptr });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ last_idx, len_field });
                return .{ .repr = removed, .ty = elem };
            },
            .array_list_ensure_total_capacity => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const new_cap = try self.genIndexI64(args[0]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const cap_field = try self.listFieldPtr(list_lt, lv.ptr, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, new_cap });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, lv.ptr);
                const raw = try self.emitReallocBytes(alloc_val, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, new_cap });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, ptr_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_field });
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                return self.emitAllocResult(expr, tag, "", .void);
            },
            .array_list_ensure_unused_capacity => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const additional = try self.genIndexI64(args[0]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const cap_field = try self.listFieldPtr(list_lt, lv.ptr, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
                const needed_len = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, {s}\n", .{ needed_len, old_len, additional });
                const doubled = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
                const cap_cand = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ cap_cand, try self.icmpGtI64(doubled, "4"), doubled });
                const cap_cand2 = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ cap_cand2, try self.icmpGtI64(cap_cand, needed_len), cap_cand, needed_len });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ need_grow, old_cap, needed_len });
                const final_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ final_cap, need_grow, cap_cand2, old_cap });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, final_cap });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, lv.ptr);
                const raw = try self.emitReallocBytes(alloc_val, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, final_cap });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, ptr_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_field });
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                return self.emitAllocResult(expr, tag, "", .void);
            },
            .array_list_shrink => {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const new_len = try self.genIndexI64(args[0]);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                const oob = try self.newTemp();
                try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ oob, new_len, old_len });
                try self.emitArrayListBoundsFailIf(oob);
                try self.emit("  store i64 {s}, ptr {s}\n", .{ new_len, len_field });
                return .{ .repr = "", .ty = .void };
            },
            .array_list_resize => |elem| {
                const lv = try self.genLVal(receiver);
                const list_lt = try self.llvmTypeAlloc(lv.ty);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const new_len = try self.genIndexI64(args[0]);
                const fill_val = try self.genExpr(args[1]);
                const ptr_field = try self.listFieldPtr(list_lt, lv.ptr, 0);
                const len_field = try self.listFieldPtr(list_lt, lv.ptr, 1);
                const cap_field = try self.listFieldPtr(list_lt, lv.ptr, 2);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ old_ptr, ptr_field });
                const old_len = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_len, len_field });
                const old_cap = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ old_cap, cap_field });
                const need_grow = try self.newTemp();
                try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ need_grow, new_len, old_cap });
                const doubled = try self.newTemp();
                try self.emit("  {s} = mul i64 {s}, 2\n", .{ doubled, old_cap });
                const cap_cand = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 4\n", .{ cap_cand, try self.icmpGtI64(doubled, "4"), doubled });
                const cap_cand2 = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ cap_cand2, try self.icmpGtI64(cap_cand, new_len), cap_cand, new_len });
                const final_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ final_cap, need_grow, cap_cand2, old_cap });
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, final_cap });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const alloc_val = unmanaged_alloc orelse try self.loadListAllocator(list_lt, lv.ptr);
                const raw = try self.emitReallocBytes(alloc_val, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const new_ptr = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ new_ptr, failed, old_ptr, raw });
                const stored_cap = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 {s}, i64 {s}\n", .{ stored_cap, failed, old_cap, final_cap });
                try self.emit("  store ptr {s}, ptr {s}\n", .{ new_ptr, ptr_field });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ stored_cap, cap_field });
                const after_grow = try self.newLabel();
                const fill_pre = try self.newLabel();
                const fill_cond = try self.newLabel();
                const fill_body = try self.newLabel();
                const fill_done = try self.newLabel();
                const shrink_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_lbl, after_grow });
                self.startBlock(after_grow);
                const grow_fill = try self.newTemp();
                try self.emit("  {s} = icmp ugt i64 {s}, {s}\n", .{ grow_fill, new_len, old_len });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ grow_fill, fill_pre, shrink_lbl });
                self.startBlock(fill_pre);
                const i_ptr = try self.newAlloca("i64");
                try self.emit("  store i64 {s}, ptr {s}\n", .{ old_len, i_ptr });
                try self.emit("  br label %{s}\n", .{fill_cond});
                self.startBlock(fill_cond);
                const cur = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ cur, i_ptr });
                const keep = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ keep, cur, new_len });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ keep, fill_body, fill_done });
                self.startBlock(fill_body);
                const dst = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ dst, elem_lt, raw, cur });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ elem_lt, fill_val.repr, dst });
                const next = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n", .{ next, cur });
                try self.emit("  store i64 {s}, ptr {s}\n", .{ next, i_ptr });
                try self.emit("  br label %{s}\n", .{fill_cond});
                self.startBlock(fill_done);
                try self.emit("  store i64 {s}, ptr {s}\n", .{ new_len, len_field });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(shrink_lbl);
                try self.emit("  store i64 {s}, ptr {s}\n", .{ new_len, len_field });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                return self.emitAllocResult(expr, tag, "", .void);
            },
            .allocator_alloc => |elem| {
                const alloc_val = try self.genExpr(receiver);
                const len_val = try self.genExpr(args[1]);
                const len_i64 = try self.toI64(len_val);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, len_i64 });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const raw = try self.emitAllocBytes(alloc_val.repr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                const slice0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ slice0, raw });
                const len_out = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 0, i64 {s}\n", .{ len_out, failed, len_i64 });
                const slice1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ slice1, slice0, len_out });
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ res0, rlt, tag });
                const res1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, %klang.slice {s}, 1\n", .{ res1, rlt, res0, slice1 });
                const err_id = self.checked.errorTagId("OutOfMemory") orelse 0;
                const res2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ res2, rlt, res1, err_id });
                return .{ .repr = res2, .ty = result_ty };
            },
            .allocator_dupe => |elem| {
                const alloc_val = try self.genExpr(receiver);
                const src_val = try self.genExpr(args[1]);
                const src_lt = try self.llvmTypeAlloc(src_val.ty);
                const src_ptr = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ src_ptr, src_lt, src_val.repr });
                const src_len = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ src_len, src_lt, src_val.repr });
                const elem_lt = try self.llvmTypeAlloc(elem);
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, src_len });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const raw = try self.emitAllocBytes(alloc_val.repr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const copy_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, done_lbl, copy_lbl });
                self.startBlock(copy_lbl);
                try self.emit("  call void @llvm.memcpy.p0.p0.i64(ptr {s}, ptr {s}, i64 {s}, i1 false)\n", .{ raw, src_ptr, bytes });
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                const slice0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ slice0, raw });
                const len_out = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 0, i64 {s}\n", .{ len_out, failed, src_len });
                const slice1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ slice1, slice0, len_out });
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ res0, rlt, tag });
                const res1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, %klang.slice {s}, 1\n", .{ res1, rlt, res0, slice1 });
                const err_id = self.checked.errorTagId("OutOfMemory") orelse 0;
                const res2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ res2, rlt, res1, err_id });
                return .{ .repr = res2, .ty = result_ty };
            },
            .allocator_realloc => |elem| {
                const alloc_val = try self.genExpr(receiver);
                const old_val = try self.genExpr(args[0]);
                const old_lt = try self.llvmTypeAlloc(old_val.ty);
                const old_ptr = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ old_ptr, old_lt, old_val.repr });
                const len_val = try self.genExpr(args[1]);
                const len_i64 = try self.toI64(len_val);
                const elem_lt = try self.llvmTypeAlloc(elem);
                const size_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr null, i64 {s}\n", .{ size_ptr, elem_lt, len_i64 });
                const bytes = try self.newTemp();
                try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ bytes, size_ptr });
                const is_zero = try self.newTemp();
                try self.emit("  {s} = icmp eq i64 {s}, 0\n", .{ is_zero, bytes });
                const alloc_bytes = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 1, i64 {s}\n", .{ alloc_bytes, is_zero, bytes });
                const raw = try self.emitReallocBytes(alloc_val.repr, old_ptr, alloc_bytes);
                const failed = try self.newTemp();
                try self.emit("  {s} = icmp eq ptr {s}, null\n", .{ failed, raw });
                const tag = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i8 1, i8 0\n", .{ tag, failed });
                const slice0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ slice0, raw });
                const len_out = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, i64 0, i64 {s}\n", .{ len_out, failed, len_i64 });
                const slice1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {s}, 1\n", .{ slice1, slice0, len_out });
                const result_ty = self.checked.exprType(expr);
                const rlt = try self.llvmTypeAlloc(result_ty);
                const res0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ res0, rlt, tag });
                const res1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, %klang.slice {s}, 1\n", .{ res1, rlt, res0, slice1 });
                const err_id = self.checked.errorTagId("OutOfMemory") orelse 0;
                const res2 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ res2, rlt, res1, err_id });
                return .{ .repr = res2, .ty = result_ty };
            },
            .allocator_free => {
                const alloc_val = try self.genExpr(receiver);
                const v = try self.genExpr(args[0]);
                var ptr_repr = v.repr;
                if (v.ty == .slice or v.ty == .str) {
                    const lt = try self.llvmTypeAlloc(v.ty);
                    const p = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ p, lt, v.repr });
                    ptr_repr = p;
                }
                try self.emitFreePtr(alloc_val.repr, ptr_repr);
                return .{ .repr = "", .ty = .void };
            },
            .static_method => |symbol| {
                const f = self.checked.lookupFuncBySymbol(symbol).?;
                var buf: std.ArrayList(u8) = .empty;
                for (args, 0..) |arg, i| {
                    if (i > 0) try buf.appendSlice(self.allocator, ", ");
                    const val = try self.genArgVal(arg, f.params[i]);
                    const lt = try self.llvmTypeAlloc(f.params[i]);
                    try buf.print(self.allocator, "{s} {s}", .{ lt, val.repr });
                }
                return self.emitUserCall(f, try buf.toOwnedSlice(self.allocator));
            },
            .generic_static => |gs| {
                const f = self.checked.lookupFuncBySymbol(gs.symbol).?;
                var buf: std.ArrayList(u8) = .empty;
                const rargs = args[gs.skip..];
                for (rargs, 0..) |arg, i| {
                    if (i > 0) try buf.appendSlice(self.allocator, ", ");
                    const val = try self.genArgVal(arg, f.params[i]);
                    const lt = try self.llvmTypeAlloc(f.params[i]);
                    try buf.print(self.allocator, "{s} {s}", .{ lt, val.repr });
                }
                return self.emitUserCall(f, try buf.toOwnedSlice(self.allocator));
            },
            .user => |symbol| {
                const f = self.checked.lookupFuncBySymbol(symbol).?;
                var buf: std.ArrayList(u8) = .empty;
                const recv_param = f.params[0];
                const recv_ty = self.checked.exprType(receiver);
                var recv_val: Val = undefined;
                if (recv_param == .pointer and recv_ty.eql(recv_param.pointer.elem.*)) {
                    const lv = try self.genLVal(receiver);
                    recv_val = .{ .repr = lv.ptr, .ty = recv_param };
                } else if (recv_ty == .pointer and recv_param.eql(recv_ty.pointer.elem.*)) {
                    const pv = try self.genExpr(receiver);
                    const elem_ty = recv_ty.pointer.elem.*;
                    const elem_lt = try self.llvmTypeAlloc(elem_ty);
                    const t = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, elem_lt, pv.repr });
                    recv_val = .{ .repr = t, .ty = elem_ty };
                } else {
                    recv_val = try self.genExpr(receiver);
                }
                const lt0 = try self.llvmTypeAlloc(f.params[0]);
                try buf.print(self.allocator, "{s} {s}", .{ lt0, recv_val.repr });
                for (args, 0..) |arg, i| {
                    const val = try self.genArgVal(arg, f.params[i + 1]);
                    const lt = try self.llvmTypeAlloc(f.params[i + 1]);
                    try buf.print(self.allocator, ", {s} {s}", .{ lt, val.repr });
                }
                return self.emitUserCall(f, try buf.toOwnedSlice(self.allocator));
            },
            .interface_from => |info| {
                const vt = self.checked.iface_vtables[info.vti];
                const iface_lt = try self.llvmTypeAlloc(.{ .interface_t = vt.iface });
                var data_repr: []const u8 = undefined;
                if (info.by_value) {
                    const v = try self.genExpr(args[1]);
                    const clt = try self.llvmTypeAlloc(vt.concrete);
                    const sizep = try self.newTemp();
                    try self.emit("  {s} = getelementptr {s}, ptr null, i32 1\n", .{ sizep, clt });
                    const sz = try self.newTemp();
                    try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ sz, sizep });
                    const mem = try self.newTemp();
                    try self.emit("  {s} = call ptr @malloc(i64 {s})\n", .{ mem, sz });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ clt, v.repr, mem });
                    data_repr = mem;
                } else {
                    const v = try self.genExpr(args[1]);
                    data_repr = v.repr;
                }
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, ptr {s}, 0\n", .{ t0, iface_lt, data_repr });
                const t1 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} {s}, ptr @klang_vtable_{s}_{d}, 1\n", .{ t1, iface_lt, t0, vt.iface.name, info.vti });
                return .{ .repr = t1, .ty = self.checked.exprType(expr) };
            },
            .interface_method => |im| {
                const recv_val = try self.genExpr(receiver);
                const iface_ty: Type = .{ .interface_t = im.iface };
                const iface_lt = try self.llvmTypeAlloc(iface_ty);
                const data = try self.newTemp();
                const vt = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, iface_lt, recv_val.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ vt, iface_lt, recv_val.repr });
                try self.emitInterfaceValueCheck(im.iface, data, vt);
                const slot = try self.newTemp();
                try self.emit("  {s} = getelementptr %klang.vtable.{s}, ptr {s}, i32 0, i32 {d}\n", .{ slot, im.iface.name, vt, im.method_index });
                const fnptr = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n", .{ fnptr, slot });
                const m = im.iface.methods[im.method_index];
                const ret_ty = try sema.replaceSelfType(self.allocator, m.ret, iface_ty);
                var buf: std.ArrayList(u8) = .empty;
                try buf.print(self.allocator, "ptr {s}", .{data});
                for (args, 0..) |arg, i| {
                    const pty = try sema.replaceSelfType(self.allocator, m.params[i], iface_ty);
                    const val = try self.genArgVal(arg, pty);
                    const lt = try self.llvmTypeAlloc(pty);
                    try buf.print(self.allocator, ", {s} {s}", .{ lt, val.repr });
                }
                if (ret_ty == .void) {
                    try self.emit("  call void {s}({s})\n", .{ fnptr, buf.items });
                    return .{ .repr = "", .ty = .void };
                }
                const rt = try self.llvmTypeAlloc(ret_ty);
                const res = try self.newTemp();
                try self.emit("  {s} = call {s} {s}({s})\n", .{ res, rt, fnptr, buf.items });
                return .{ .repr = res, .ty = ret_ty };
            },
            .int_conv => |conv| return self.genIntConv(expr, conv, args[0]),
        }
    }

    fn doubleConst(self: *Gen, v: f64) ![]const u8 {
        if (v == 0) return "0.0";
        const raw = try std.fmt.allocPrint(self.allocator, "{e}", .{v});
        if (std.mem.indexOfScalar(u8, raw, '.') != null) return raw;
        if (std.mem.indexOfAny(u8, raw, "eE")) |ei| {
            var out: std.ArrayList(u8) = .empty;
            try out.appendSlice(self.allocator, raw[0..ei]);
            try out.appendSlice(self.allocator, ".0");
            try out.appendSlice(self.allocator, raw[ei..]);
            return out.toOwnedSlice(self.allocator);
        }
        return std.fmt.allocPrint(self.allocator, "{s}.0", .{raw});
    }

    fn pow2Double(exp: i32) f64 {
        const e: u64 = @intCast(exp + 1023);
        return @bitCast(e << 52);
    }

    fn genFromResult(self: *Gen, expr: *const ast.Expr, dst_ty: Type, cond: ?[]const u8, payload: []const u8) !Val {
        const res_ty = self.checked.exprType(expr);
        const res_lt = try self.llvmTypeAlloc(res_ty);
        const dst_lt = try self.llvmTypeAlloc(dst_ty);
        const tag = try self.newTemp();
        if (cond) |c| {
            try self.emit("  {s} = select i1 {s}, i8 0, i8 1\n", .{ tag, c });
        } else {
            try self.emit("  {s} = add i8 0, 0\n", .{tag});
        }
        const overflow_id = self.checked.errorTagId("Overflow") orelse 0;
        const r0 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} zeroinitializer, i8 {s}, 0\n", .{ r0, res_lt, tag });
        const r1 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, {s} {s}, 1\n", .{ r1, res_lt, r0, dst_lt, payload });
        const r2 = try self.newTemp();
        try self.emit("  {s} = insertvalue {s} {s}, i32 {d}, 2\n", .{ r2, res_lt, r1, overflow_id });
        return .{ .repr = r2, .ty = res_ty };
    }

    fn genIntConv(self: *Gen, expr: *const ast.Expr, conv: anytype, arg: *const ast.Expr) anyerror!Val {
        const val = try self.genExpr(arg);
        const src_ty = conv.source;
        const dst_ty = conv.target;
        const src_lt = try self.llvmTypeAlloc(src_ty);
        const dst_lt = try self.llvmTypeAlloc(dst_ty);
        switch (conv.op) {
            .bitcast => {
                if ((src_ty == .int and dst_ty == .int) or (src_ty == .float and dst_ty == .float)) {
                    return .{ .repr = val.repr, .ty = dst_ty };
                }
                const t = try self.newTemp();
                try self.emit("  {s} = bitcast {s} {s} to {s}\n", .{ t, src_lt, val.repr, dst_lt });
                return .{ .repr = t, .ty = dst_ty };
            },
            .truncate, .wrap => {
                if (src_ty == .float) {
                    if (dst_ty.float.bits < src_ty.float.bits) {
                        const t = try self.newTemp();
                        try self.emit("  {s} = fptrunc {s} {s} to {s}\n", .{ t, src_lt, val.repr, dst_lt });
                        return .{ .repr = t, .ty = dst_ty };
                    }
                    return .{ .repr = val.repr, .ty = dst_ty };
                }
                const src = src_ty.int;
                const dst = dst_ty.int;
                if (dst.bits < src.bits) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = trunc {s} {s} to {s}\n", .{ t, src_lt, val.repr, dst_lt });
                    return .{ .repr = t, .ty = dst_ty };
                }
                return .{ .repr = val.repr, .ty = dst_ty };
            },
            .from => {
                if (src_ty == .int and dst_ty == .int) {
                    const src = src_ty.int;
                    const dst = dst_ty.int;
                    var cond: ?[]const u8 = null;
                    if (src.signed) {
                        const lower_needed = !(dst.signed and dst.bits >= src.bits);
                        if (lower_needed) {
                            const lower_val: i128 = if (dst.signed) -(@as(i128, 1) << @intCast(dst.bits - 1)) else 0;
                            const c = try self.newTemp();
                            try self.emit("  {s} = icmp sge {s} {s}, {d}\n", .{ c, src_lt, val.repr, lower_val });
                            cond = c;
                        }
                        if (dst.bits < src.bits) {
                            const upper_val: i128 = if (dst.signed)
                                (@as(i128, 1) << @intCast(dst.bits - 1)) - 1
                            else
                                (@as(i128, 1) << @intCast(dst.bits)) - 1;
                            const c = try self.newTemp();
                            try self.emit("  {s} = icmp sle {s} {s}, {d}\n", .{ c, src_lt, val.repr, upper_val });
                            if (cond) |prev| {
                                const both = try self.newTemp();
                                try self.emit("  {s} = and i1 {s}, {s}\n", .{ both, prev, c });
                                cond = both;
                            } else cond = c;
                        }
                    } else {
                        const upper_needed = dst.bits < src.bits or (dst.signed and dst.bits == src.bits);
                        if (upper_needed) {
                            const upper_val: i128 = if (dst.signed)
                                (@as(i128, 1) << @intCast(dst.bits - 1)) - 1
                            else
                                (@as(i128, 1) << @intCast(dst.bits)) - 1;
                            const c = try self.newTemp();
                            try self.emit("  {s} = icmp ule {s} {s}, {d}\n", .{ c, src_lt, val.repr, upper_val });
                            cond = c;
                        }
                    }
                    var conv_repr: []const u8 = val.repr;
                    if (dst.bits < src.bits) {
                        const t = try self.newTemp();
                        try self.emit("  {s} = trunc {s} {s} to {s}\n", .{ t, src_lt, val.repr, dst_lt });
                        conv_repr = t;
                    } else if (dst.bits > src.bits) {
                        const t = try self.newTemp();
                        const op = if (src.signed) "sext" else "zext";
                        try self.emit("  {s} = {s} {s} {s} to {s}\n", .{ t, op, src_lt, val.repr, dst_lt });
                        conv_repr = t;
                    }
                    return self.genFromResult(expr, dst_ty, cond, conv_repr);
                }
                if (src_ty == .int and dst_ty == .float) {
                    const src = src_ty.int;
                    const dst = dst_ty.float;
                    var cond: ?[]const u8 = null;
                    if (dst.bits == 16) {
                        if (src.signed) {
                            if (src.bits > 16) {
                                const c1 = try self.newTemp();
                                try self.emit("  {s} = icmp sge {s} {s}, -65504\n", .{ c1, src_lt, val.repr });
                                const c2 = try self.newTemp();
                                try self.emit("  {s} = icmp sle {s} {s}, 65504\n", .{ c2, src_lt, val.repr });
                                const both = try self.newTemp();
                                try self.emit("  {s} = and i1 {s}, {s}\n", .{ both, c1, c2 });
                                cond = both;
                            }
                        } else if (src.bits >= 16) {
                            const c = try self.newTemp();
                            try self.emit("  {s} = icmp ule {s} {s}, 65504\n", .{ c, src_lt, val.repr });
                            cond = c;
                        }
                    }
                    const t = try self.newTemp();
                    const op = if (src.signed) "sitofp" else "uitofp";
                    try self.emit("  {s} = {s} {s} {s} to {s}\n", .{ t, op, src_lt, val.repr, dst_lt });
                    return self.genFromResult(expr, dst_ty, cond, t);
                }
                if (src_ty == .float and dst_ty == .int) {
                    const src = src_ty.float;
                    const dst = dst_ty.int;
                    var d: []const u8 = val.repr;
                    if (src.bits < 64) {
                        const t = try self.newTemp();
                        try self.emit("  {s} = fpext {s} {s} to double\n", .{ t, src_lt, val.repr });
                        d = t;
                    } else if (src.bits > 64) {
                        const t = try self.newTemp();
                        try self.emit("  {s} = fptrunc {s} {s} to double\n", .{ t, src_lt, val.repr });
                        d = t;
                    }
                    if (!self.declared_intrinsics.contains("@llvm.trunc.f64")) {
                        try self.declared_intrinsics.put(self.allocator, "@llvm.trunc.f64", {});
                        try self.extra_decls.appendSlice(self.allocator, "declare double @llvm.trunc.f64(double)\n");
                    }
                    const trunc_v = try self.newTemp();
                    try self.emit("  {s} = call double @llvm.trunc.f64(double {s})\n", .{ trunc_v, d });
                    var lower_str: []const u8 = "0.0";
                    var upper_str: []const u8 = undefined;
                    if (dst.signed) {
                        const exp: i32 = @as(i32, dst.bits) - 1;
                        lower_str = try self.doubleConst(-pow2Double(exp));
                        upper_str = try self.doubleConst(pow2Double(exp));
                    } else {
                        upper_str = try self.doubleConst(pow2Double(@as(i32, dst.bits)));
                    }
                    const c1 = try self.newTemp();
                    try self.emit("  {s} = fcmp oge double {s}, {s}\n", .{ c1, trunc_v, lower_str });
                    const c2 = try self.newTemp();
                    try self.emit("  {s} = fcmp olt double {s}, {s}\n", .{ c2, trunc_v, upper_str });
                    const cond = try self.newTemp();
                    try self.emit("  {s} = and i1 {s}, {s}\n", .{ cond, c1, c2 });
                    const safe = try self.newTemp();
                    try self.emit("  {s} = select i1 {s}, double {s}, double 0.0\n", .{ safe, cond, trunc_v });
                    const t = try self.newTemp();
                    const op = if (dst.signed) "fptosi" else "fptoui";
                    try self.emit("  {s} = {s} double {s} to {s}\n", .{ t, op, safe, dst_lt });
                    return self.genFromResult(expr, dst_ty, cond, t);
                }
                const src = src_ty.float;
                const dst = dst_ty.float;
                if (dst.bits == src.bits) {
                    return self.genFromResult(expr, dst_ty, null, val.repr);
                }
                if (dst.bits > src.bits) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = fpext {s} {s} to {s}\n", .{ t, src_lt, val.repr, dst_lt });
                    return self.genFromResult(expr, dst_ty, null, t);
                }
                var d: []const u8 = val.repr;
                if (src.bits < 64) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = fpext {s} {s} to double\n", .{ t, src_lt, val.repr });
                    d = t;
                } else if (src.bits > 64) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = fptrunc {s} {s} to double\n", .{ t, src_lt, val.repr });
                    d = t;
                }
                const max_val: f64 = switch (dst.bits) {
                    16 => 65504.0,
                    32 => 3.4028234663852886e38,
                    64 => 1.7976931348623157e308,
                    else => unreachable,
                };
                const max_str = try self.doubleConst(max_val);
                const neg_max_str = try self.doubleConst(-max_val);
                const c1 = try self.newTemp();
                try self.emit("  {s} = fcmp ogt double {s}, {s}\n", .{ c1, d, max_str });
                const c2 = try self.newTemp();
                try self.emit("  {s} = fcmp olt double {s}, {s}\n", .{ c2, d, neg_max_str });
                const cmp_over = try self.newTemp();
                try self.emit("  {s} = or i1 {s}, {s}\n", .{ cmp_over, c1, c2 });
                const inf = try self.newTemp();
                try self.emit("  {s} = bitcast i64 9218868437227405312 to double\n", .{inf});
                const neg_inf = try self.newTemp();
                try self.emit("  {s} = fneg double {s}\n", .{ neg_inf, inf });
                const lt_inf = try self.newTemp();
                try self.emit("  {s} = fcmp olt double {s}, {s}\n", .{ lt_inf, d, inf });
                const gt_ninf = try self.newTemp();
                try self.emit("  {s} = fcmp ogt double {s}, {s}\n", .{ gt_ninf, d, neg_inf });
                const is_finite = try self.newTemp();
                try self.emit("  {s} = and i1 {s}, {s}\n", .{ is_finite, lt_inf, gt_ninf });
                const bad = try self.newTemp();
                try self.emit("  {s} = and i1 {s}, {s}\n", .{ bad, is_finite, cmp_over });
                const cond = try self.newTemp();
                try self.emit("  {s} = xor i1 {s}, true\n", .{ cond, bad });
                const safe = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, double {s}, double 0.0\n", .{ safe, cond, d });
                const t = try self.newTemp();
                try self.emit("  {s} = fptrunc double {s} to {s}\n", .{ t, safe, dst_lt });
                return self.genFromResult(expr, dst_ty, cond, t);
            },
        }
    }

    fn ensurePrintfGlobal(self: *Gen, kind: enum { i32, u32, i64, u64, str, float }) ![]const u8 {
        switch (kind) {
            .i32 => {
                if (!self.uses_fmt_i32) {
                    self.uses_fmt_i32 = true;
                    try self.emitGlobal("@.fmt.i32 = private unnamed_addr constant [4 x i8] c\"%d\\0A\\00\", align 1\n", .{});
                }
                return "@.fmt.i32";
            },
            .u32 => {
                if (!self.uses_fmt_u32) {
                    self.uses_fmt_u32 = true;
                    try self.emitGlobal("@.fmt.u32 = private unnamed_addr constant [4 x i8] c\"%u\\0A\\00\", align 1\n", .{});
                }
                return "@.fmt.u32";
            },
            .i64 => {
                if (!self.uses_fmt_i64) {
                    self.uses_fmt_i64 = true;
                    try self.emitGlobal("@.fmt.i64 = private unnamed_addr constant [6 x i8] c\"%lld\\0A\\00\", align 1\n", .{});
                }
                return "@.fmt.i64";
            },
            .u64 => {
                if (!self.uses_fmt_u64) {
                    self.uses_fmt_u64 = true;
                    try self.emitGlobal("@.fmt.u64 = private unnamed_addr constant [6 x i8] c\"%llu\\0A\\00\", align 1\n", .{});
                }
                return "@.fmt.u64";
            },
            .str => {
                if (!self.uses_fmt_str) {
                    self.uses_fmt_str = true;
                    try self.emitGlobal("@.fmt.str = private unnamed_addr constant [6 x i8] c\"%.*s\\0A\\00\", align 1\n", .{});
                }
                return "@.fmt.str";
            },
            .float => {
                if (!self.uses_fmt_float) {
                    self.uses_fmt_float = true;
                    try self.emitGlobal("@.fmt.float = private unnamed_addr constant [6 x i8] c\"%.6f\\0A\\00\", align 1\n", .{});
                }
                return "@.fmt.float";
            },
        }
    }

    fn ensureErrorTagGlobal(self: *Gen, tag: []const u8, id: i32) ![]const u8 {
        const name = try std.fmt.allocPrint(self.allocator, "@.err.{d}", .{id});
        if (!self.emitted_err_tags.contains(id)) {
            try self.emitted_err_tags.put(self.allocator, id, {});
            try self.emitGlobal("{s} = private unnamed_addr constant [{d} x i8] c\"{s}\\00\", align 1\n", .{ name, tag.len + 1, tag });
        }
        return name;
    }

    fn ensurePrintfGlobalNoNl(self: *Gen, kind: enum { i32, u32, i64, u64, str, float }) ![]const u8 {
        switch (kind) {
            .i32 => {
                if (!self.uses_fmt_i32_nonl) {
                    self.uses_fmt_i32_nonl = true;
                    try self.emitGlobal("@.fmt.i32.nonl = private unnamed_addr constant [3 x i8] c\"%d\\00\", align 1\n", .{});
                }
                return "@.fmt.i32.nonl";
            },
            .u32 => {
                if (!self.uses_fmt_u32_nonl) {
                    self.uses_fmt_u32_nonl = true;
                    try self.emitGlobal("@.fmt.u32.nonl = private unnamed_addr constant [3 x i8] c\"%u\\00\", align 1\n", .{});
                }
                return "@.fmt.u32.nonl";
            },
            .i64 => {
                if (!self.uses_fmt_i64_nonl) {
                    self.uses_fmt_i64_nonl = true;
                    try self.emitGlobal("@.fmt.i64.nonl = private unnamed_addr constant [5 x i8] c\"%lld\\00\", align 1\n", .{});
                }
                return "@.fmt.i64.nonl";
            },
            .u64 => {
                if (!self.uses_fmt_u64_nonl) {
                    self.uses_fmt_u64_nonl = true;
                    try self.emitGlobal("@.fmt.u64.nonl = private unnamed_addr constant [5 x i8] c\"%llu\\00\", align 1\n", .{});
                }
                return "@.fmt.u64.nonl";
            },
            .str => {
                if (!self.uses_fmt_str_nonl) {
                    self.uses_fmt_str_nonl = true;
                    try self.emitGlobal("@.fmt.str.nonl = private unnamed_addr constant [5 x i8] c\"%.*s\\00\", align 1\n", .{});
                }
                return "@.fmt.str.nonl";
            },
            .float => {
                if (!self.uses_fmt_float_nonl) {
                    self.uses_fmt_float_nonl = true;
                    try self.emitGlobal("@.fmt.float.nonl = private unnamed_addr constant [5 x i8] c\"%.6f\\00\", align 1\n", .{});
                }
                return "@.fmt.float.nonl";
            },
        }
    }

    fn ensurePtrFmt(self: *Gen, newline: bool) ![]const u8 {
        if (newline) {
            if (!self.uses_fmt_ptr) {
                self.uses_fmt_ptr = true;
                try self.emitGlobal("@.fmt.ptr = private unnamed_addr constant [8 x i8] c\"0x%llx\\0A\\00\", align 1\n", .{});
            }
            return "@.fmt.ptr";
        }
        if (!self.uses_fmt_ptr_nonl) {
            self.uses_fmt_ptr_nonl = true;
            try self.emitGlobal("@.fmt.ptr.nonl = private unnamed_addr constant [7 x i8] c\"0x%llx\\00\", align 1\n", .{});
        }
        return "@.fmt.ptr.nonl";
    }

    fn ensurePrintfS(self: *Gen) ![]const u8 {
        if (!self.uses_fmt_s) {
            self.uses_fmt_s = true;
            try self.emitGlobal("@.fmt.s = private unnamed_addr constant [3 x i8] c\"%s\\00\", align 1\n", .{});
        }
        return "@.fmt.s";
    }

    fn ensurePrintLiteral(self: *Gen, s: []const u8) ![]const u8 {
        const id = self.lit_counter;
        self.lit_counter += 1;
        const name = try std.fmt.allocPrint(self.allocator, "@.lit.{d}", .{id});
        var escaped: std.ArrayList(u8) = .empty;
        try appendIrBytes(self.allocator, &escaped, s);
        try self.emitGlobal("{s} = private unnamed_addr constant [{d} x i8] c\"{s}\\00\", align 1\n", .{ name, s.len + 1, escaped.items });
        return name;
    }

    fn emitPrintLiteral(self: *Gen, s: []const u8) !void {
        const name = try self.ensurePrintLiteral(s);
        try self.emit("  call i32 (ptr, ...) @printf(ptr {s})\n", .{name});
    }

    fn emitPrintln(self: *Gen, val: Val, ty: Type) !void {
        switch (ty) {
            .optional_t, .result_t, .struct_t, .union_t, .array, .pointer, .interface_t, .func_t, .allocator, .enum_t => {
                try self.emitPrintValue(val, ty);
                try self.emit("  call i32 @putchar(i32 10)\n", .{});
            },
            .slice => |sl| {
                if (isU8Type(sl.elem.*)) {
                    try self.emitPrintScalar(val, ty, true);
                } else {
                    try self.emitPrintValue(val, ty);
                    try self.emit("  call i32 @putchar(i32 10)\n", .{});
                }
            },
            else => try self.emitPrintScalar(val, ty, true),
        }
    }

    fn emitPrintValue(self: *Gen, val: Val, ty: Type) anyerror!void {
        switch (ty) {
            .void => try self.emitPrintLiteral("struct {}"),
            .str => try self.emitPrintQuotedString(val, ty),
            .slice => |sl| {
                if (isU8Type(sl.elem.*)) {
                    try self.emitPrintQuotedString(val, ty);
                } else {
                    try self.emitPrintSlice(val, ty);
                }
            },
            .pointer, .interface_t, .func_t, .allocator => try self.emitPrintSpecial(val, ty, false),
            .optional_t => |o| {
                const lt = try self.llvmTypeAlloc(ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, lt, val.repr });
                const payload = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ payload, lt, val.repr });
                const some_lbl = try self.newLabel();
                const none_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                const is_some = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ is_some, tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_some, some_lbl, none_lbl });
                self.startBlock(some_lbl);
                try self.emitPrintLiteral("some(");
                try self.emitPrintValue(.{ .repr = payload, .ty = o.payload.* }, o.payload.*);
                try self.emitPrintLiteral(")");
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(none_lbl);
                try self.emitPrintLiteral("none");
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
            },
            .enum_t => |e| {
                const lt = try self.llvmTypeAlloc(ty);
                const done_lbl = try self.newLabel();
                for (e.fields) |ef| {
                    const cmp = try self.newTemp();
                    try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ cmp, lt, val.repr, ef.value });
                    const hit_lbl = try self.newLabel();
                    const miss_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, hit_lbl, miss_lbl });
                    self.startBlock(hit_lbl);
                    const text = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ enumDisplayName(e), ef.name });
                    try self.emitPrintLiteral(text);
                    try self.emit("  br label %{s}\n", .{done_lbl});
                    self.startBlock(miss_lbl);
                }
                try self.emitPrintLiteral(enumDisplayName(e));
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
            },
            .result_t => |r| {
                const lt = try self.llvmTypeAlloc(ty);
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, lt, val.repr });
                const ok_payload = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ ok_payload, lt, val.repr });
                const err_payload = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ err_payload, lt, val.repr });
                const ok_lbl = try self.newLabel();
                const err_lbl = try self.newLabel();
                const done_lbl = try self.newLabel();
                const is_ok = try self.newTemp();
                try self.emit("  {s} = icmp eq i8 {s}, 0\n", .{ is_ok, tag });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ is_ok, ok_lbl, err_lbl });
                self.startBlock(ok_lbl);
                try self.emitPrintLiteral("ok(");
                try self.emitPrintValue(.{ .repr = ok_payload, .ty = r.ok.* }, r.ok.*);
                try self.emitPrintLiteral(")");
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(err_lbl);
                try self.emitPrintLiteral("err(");
                try self.emitPrintValue(.{ .repr = err_payload, .ty = r.err.* }, r.err.*);
                try self.emitPrintLiteral(")");
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
            },
            .struct_t => |si| {
                const lt = try self.llvmTypeAlloc(ty);
                if (std.mem.eql(u8, si.name, "__klang.string.String") or std.mem.eql(u8, si.name, "__klang.string.Text")) {
                    const fv = try self.newTemp();
                    try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ fv, lt, val.repr });
                    const fty = si.fields[0].ty.*;
                    try self.emitPrintScalar(.{ .repr = fv, .ty = fty }, fty, false);
                    return;
                }
                if (std.mem.startsWith(u8, si.name, "__klang.tuple.")) {
                    try self.emitPrintLiteral("(");
                    for (si.fields, 0..) |f, i| {
                        if (i > 0) try self.emitPrintLiteral(", ");
                        const fv = try self.newTemp();
                        try self.emit("  {s} = extractvalue {s} {s}, {d}\n", .{ fv, lt, val.repr, i });
                        try self.emitPrintValue(.{ .repr = fv, .ty = f.ty.* }, f.ty.*);
                    }
                    try self.emitPrintLiteral(")");
                } else if (si.fields.len == 0) {
                    const sname = si.display_name orelse si.name;
                    const text = try std.fmt.allocPrint(self.allocator, "{s}{{}}", .{sname});
                    try self.emitPrintLiteral(text);
                } else {
                    const sname = si.display_name orelse si.name;
                    const open = try std.fmt.allocPrint(self.allocator, "{s}{{ ", .{sname});
                    try self.emitPrintLiteral(open);
                    for (si.fields, 0..) |f, i| {
                        if (i > 0) try self.emitPrintLiteral(", ");
                        const prefix = try std.fmt.allocPrint(self.allocator, ".{s} = ", .{f.name});
                        try self.emitPrintLiteral(prefix);
                        const fv = try self.newTemp();
                        try self.emit("  {s} = extractvalue {s} {s}, {d}\n", .{ fv, lt, val.repr, i });
                        try self.emitPrintValue(.{ .repr = fv, .ty = f.ty.* }, f.ty.*);
                    }
                    try self.emitPrintLiteral(" }");
                }
            },
            .union_t => |ui| {
                const lt = try self.llvmTypeAlloc(ty);
                const slot = try self.newAlloca(lt);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, slot });
                const uname = ui.display_name orelse ui.name;
                if (!ui.is_tagged) {
                    if (ui.fields.len == 0) {
                        const text = try std.fmt.allocPrint(self.allocator, "{s}{{}}", .{uname});
                        try self.emitPrintLiteral(text);
                        return;
                    }
                    const f = ui.fields[0];
                    const fty = f.ty orelse return;
                    const flt = try self.llvmTypeAlloc(fty.*);
                    const fv = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ fv, flt, slot });
                    const prefix = try std.fmt.allocPrint(self.allocator, "{s}{{ .{s} = ", .{ uname, f.name });
                    try self.emitPrintLiteral(prefix);
                    try self.emitPrintValue(.{ .repr = fv, .ty = fty.* }, fty.*);
                    try self.emitPrintLiteral(" }");
                    return;
                }
                const tag_lt = try self.llvmTypeAlloc(.{ .int = ui.backing });
                const tag_ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ tag_ptr, lt, slot });
                const tag = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ tag, tag_lt, tag_ptr });
                const done_lbl = try self.newLabel();
                for (ui.fields, 0..) |f, idx| {
                    const cmp = try self.newTemp();
                    try self.emit("  {s} = icmp eq {s} {s}, {d}\n", .{ cmp, tag_lt, tag, idx });
                    const hit_lbl = try self.newLabel();
                    const miss_lbl = try self.newLabel();
                    try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ cmp, hit_lbl, miss_lbl });
                    self.startBlock(hit_lbl);
                    if (f.ty) |fty| {
                        const flt = try self.llvmTypeAlloc(fty.*);
                        const fptr = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ fptr, lt, slot });
                        const fv = try self.newTemp();
                        try self.emit("  {s} = load {s}, ptr {s}\n", .{ fv, flt, fptr });
                        const prefix = try std.fmt.allocPrint(self.allocator, "{s}{{ .{s} = ", .{ uname, f.name });
                        try self.emitPrintLiteral(prefix);
                        try self.emitPrintValue(.{ .repr = fv, .ty = fty.* }, fty.*);
                        try self.emitPrintLiteral(" }");
                    } else {
                        const text = try std.fmt.allocPrint(self.allocator, "{s}{{ .{s} }}", .{ uname, f.name });
                        try self.emitPrintLiteral(text);
                    }
                    try self.emit("  br label %{s}\n", .{done_lbl});
                    self.startBlock(miss_lbl);
                }
                const fallback = try std.fmt.allocPrint(self.allocator, "{s}{{}}", .{uname});
                try self.emitPrintLiteral(fallback);
                try self.emit("  br label %{s}\n", .{done_lbl});
                self.startBlock(done_lbl);
            },
            .array => |a| {
                const lt = try self.llvmTypeAlloc(ty);
                const slot = try self.newAlloca(lt);
                try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, slot });
                const ptr = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ ptr, lt, slot });
                const s0 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice zeroinitializer, ptr {s}, 0\n", .{ s0, ptr });
                const s1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.slice {s}, i64 {d}, 1\n", .{ s1, s0, a.len });
                const slice_ty = Type{ .slice = .{ .elem = a.elem, .is_const = true } };
                if (isU8Type(a.elem.*)) {
                    try self.emitPrintQuotedString(.{ .repr = s1, .ty = slice_ty }, slice_ty);
                } else {
                    try self.emitPrintSlice(.{ .repr = s1, .ty = slice_ty }, slice_ty);
                }
            },
            else => try self.emitPrintScalar(val, ty, false),
        }
    }

    fn emitPrintF128(self: *Gen, val: Val, newline: bool) !void {
        self.uses_print_f128 = true;
        const slot = try self.newAlloca("fp128");
        try self.emit("  store fp128 {s}, ptr {s}, align 16\n", .{ val.repr, slot });
        const lo = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ lo, slot });
        const hip = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 8\n", .{ hip, slot });
        const hi = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ hi, hip });
        try self.emit("  call void @klang.print.f128(i64 {s}, i64 {s}, i1 {d})\n", .{ lo, hi, @intFromBool(newline) });
    }
    fn emitPrintSpecial(self: *Gen, val: Val, ty: Type, newline: bool) !void {
        switch (ty) {
            .pointer => try self.emitPrintPtr("", val.repr, newline),
            .func_t => {
                const code = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.fn {s}, 0\n", .{ code, val.repr });
                try self.emitPrintPtr("fn@", code, newline);
            },
            .interface_t => |iface| {
                const lt = try self.llvmTypeAlloc(ty);
                const data = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ data, lt, val.repr });
                const prefix = try std.fmt.allocPrint(self.allocator, "{s}@", .{iface.display_name orelse iface.name});
                try self.emitPrintPtr(prefix, data, newline);
            },
            .allocator => {
                try self.emitPrintLiteral("Allocator");
                if (newline) try self.emit("  call i32 @putchar(i32 10)\n", .{});
            },
            else => unreachable,
        }
    }

    fn emitPrintPtr(self: *Gen, prefix: []const u8, ptr: []const u8, newline: bool) !void {
        if (prefix.len > 0) try self.emitPrintLiteral(prefix);
        const p64 = try self.newTemp();
        try self.emit("  {s} = ptrtoint ptr {s} to i64\n", .{ p64, ptr });
        const fmt = try self.ensurePtrFmt(newline);
        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i64 {s})\n", .{ fmt, p64 });
    }

    fn emitPrintQuotedString(self: *Gen, val: Val, ty: Type) !void {
        const lt = if (ty == .str) "%klang.str" else "%klang.slice";
        const ptr = try self.newTemp();
        const len = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ptr, lt, val.repr });
        try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len, lt, val.repr });
        try self.emitPrintLiteral("\"");
        const idx_slot = try self.newAlloca("i64");
        try self.emit("  store i64 0, ptr {s}\n", .{idx_slot});
        const cond_lbl = try self.newLabel();
        const body_lbl = try self.newLabel();
        const done_lbl = try self.newLabel();
        try self.emit("  br label %{s}\n", .{cond_lbl});
        self.startBlock(cond_lbl);
        const idx = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ idx, idx_slot });
        const more = try self.newTemp();
        try self.emit("  {s} = icmp slt i64 {s}, {s}\n", .{ more, idx, len });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_lbl, done_lbl });
        self.startBlock(body_lbl);
        const bp = try self.newTemp();
        try self.emit("  {s} = getelementptr i8, ptr {s}, i64 {s}\n", .{ bp, ptr, idx });
        const byte = try self.newTemp();
        try self.emit("  {s} = load i8, ptr {s}\n", .{ byte, bp });
        const b32 = try self.newTemp();
        try self.emit("  {s} = zext i8 {s} to i32\n", .{ b32, byte });
        const next_lbl = try self.newLabel();
        const escapes = [_]struct { code: u8, ch: u8 }{
            .{ .code = 10, .ch = 'n' },
            .{ .code = 9, .ch = 't' },
            .{ .code = 13, .ch = 'r' },
            .{ .code = 34, .ch = '"' },
            .{ .code = 92, .ch = '\\' },
        };
        const cur = b32;
        var cur_lbl = try self.newLabel();
        try self.emit("  br label %{s}\n", .{cur_lbl});
        for (escapes) |e| {
            self.startBlock(cur_lbl);
            const eq = try self.newTemp();
            try self.emit("  {s} = icmp eq i32 {s}, {d}\n", .{ eq, cur, e.code });
            const hit_lbl = try self.newLabel();
            cur_lbl = try self.newLabel();
            try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ eq, hit_lbl, cur_lbl });
            self.startBlock(hit_lbl);
            try self.emit("  call i32 @putchar(i32 92)\n", .{});
            const ch = try self.newTemp();
            try self.emit("  {s} = call i32 @putchar(i32 {d})\n", .{ ch, e.ch });
            try self.emit("  br label %{s}\n", .{next_lbl});
        }
        self.startBlock(cur_lbl);
        const dflt = try self.newTemp();
        try self.emit("  {s} = call i32 @putchar(i32 {s})\n", .{ dflt, cur });
        try self.emit("  br label %{s}\n", .{next_lbl});
        self.startBlock(next_lbl);
        const nidx = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ nidx, idx });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ nidx, idx_slot });
        try self.emit("  br label %{s}\n", .{cond_lbl});
        self.startBlock(done_lbl);
        try self.emitPrintLiteral("\"");
    }

    fn emitPrintSlice(self: *Gen, val: Val, ty: Type) anyerror!void {
        const lt = if (ty == .str) "%klang.str" else "%klang.slice";
        const ptr = try self.newTemp();
        const len = try self.newTemp();
        try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ptr, lt, val.repr });
        try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len, lt, val.repr });
        const elem_ty = ty.slice.elem.*;
        const elem_lt = try self.llvmTypeAlloc(elem_ty);
        try self.emitPrintLiteral("[");
        const idx_slot = try self.newAlloca("i64");
        try self.emit("  store i64 0, ptr {s}\n", .{idx_slot});
        const cond_lbl = try self.newLabel();
        const body_lbl = try self.newLabel();
        const sep_lbl = try self.newLabel();
        const nosep_lbl = try self.newLabel();
        const done_lbl = try self.newLabel();
        try self.emit("  br label %{s}\n", .{cond_lbl});
        self.startBlock(cond_lbl);
        const idx = try self.newTemp();
        try self.emit("  {s} = load i64, ptr {s}\n", .{ idx, idx_slot });
        const more = try self.newTemp();
        try self.emit("  {s} = icmp slt i64 {s}, {s}\n", .{ more, idx, len });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_lbl, done_lbl });
        self.startBlock(body_lbl);
        const nz = try self.newTemp();
        try self.emit("  {s} = icmp ne i64 {s}, 0\n", .{ nz, idx });
        try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ nz, sep_lbl, nosep_lbl });
        self.startBlock(sep_lbl);
        try self.emitPrintLiteral(", ");
        try self.emit("  br label %{s}\n", .{nosep_lbl});
        self.startBlock(nosep_lbl);
        const ep = try self.newTemp();
        try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n", .{ ep, elem_lt, ptr, idx });
        const ev = try self.newTemp();
        try self.emit("  {s} = load {s}, ptr {s}\n", .{ ev, elem_lt, ep });
        try self.emitPrintValue(.{ .repr = ev, .ty = elem_ty }, elem_ty);
        const nidx = try self.newTemp();
        try self.emit("  {s} = add i64 {s}, 1\n", .{ nidx, idx });
        try self.emit("  store i64 {s}, ptr {s}\n", .{ nidx, idx_slot });
        try self.emit("  br label %{s}\n", .{cond_lbl});
        self.startBlock(done_lbl);
        try self.emitPrintLiteral("]");
    }

    fn emitPrintScalar(self: *Gen, val: Val, ty: Type, newline: bool) !void {
        switch (ty) {
            .str, .slice => {
                const lt = if (ty == .str) "%klang.str" else "%klang.slice";
                const fmt_name = if (newline) try self.ensurePrintfGlobal(.str) else try self.ensurePrintfGlobalNoNl(.str);
                const ptr_t = try self.newTemp();
                const len_t = try self.newTemp();
                const len32_t = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ ptr_t, lt, val.repr });
                try self.emit("  {s} = extractvalue {s} {s}, 1\n", .{ len_t, lt, val.repr });
                try self.emit("  {s} = trunc i64 {s} to i32\n", .{ len32_t, len_t });
                try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s}, ptr {s})\n", .{ fmt_name, len32_t, ptr_t });
            },
            .error_set => |es| {
                const view = sema.taggedView(ty).?;
                var ptr_name: []const u8 = undefined;
                if (es.tags.len == 0) {
                    ptr_name = try self.ensureErrorTagGlobal("error", -1);
                } else {
                    const last_idx = view.fieldCount() - 1;
                    const last = view.fieldAt(self.checked, last_idx);
                    ptr_name = try self.ensureErrorTagGlobal(last.name, @intCast(last.tag_value));
                    var i = last_idx;
                    while (i > 0) {
                        i -= 1;
                        const f = view.fieldAt(self.checked, i);
                        const id: i32 = @intCast(f.tag_value);
                        const tag_ptr = try self.ensureErrorTagGlobal(f.name, id);
                        const cmp = try self.newTemp();
                        const sel = try self.newTemp();
                        try self.emit("  {s} = icmp eq i32 {s}, {d}\n", .{ cmp, val.repr, id });
                        try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ sel, cmp, tag_ptr, ptr_name });
                        ptr_name = sel;
                    }
                }
                if (newline) {
                    try self.emit("  call i32 @puts(ptr {s})\n", .{ptr_name});
                } else {
                    const fmt = try self.ensurePrintfS();
                    try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ fmt, ptr_name });
                }
            },
            .bool_t => {
                if (!self.uses_bool_puts) {
                    self.uses_bool_puts = true;
                    try self.emitGlobal("@.bool.true = private unnamed_addr constant [5 x i8] c\"true\\00\", align 1\n", .{});
                    try self.emitGlobal("@.bool.false = private unnamed_addr constant [6 x i8] c\"false\\00\", align 1\n", .{});
                }
                const p = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr @.bool.true, ptr @.bool.false\n", .{ p, val.repr });
                if (newline) {
                    try self.emit("  call i32 @puts(ptr {s})\n", .{p});
                } else {
                    const fmt = try self.ensurePrintfS();
                    try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ fmt, p });
                }
            },
            .float => |ft| {
                if (ft.bits == 128) {
                    self.uses_print_u128 = true;
                    try self.emitPrintF128(val, newline);
                    return;
                }
                const fmt_name = if (newline) try self.ensurePrintfGlobal(.float) else try self.ensurePrintfGlobalNoNl(.float);
                var dbl = val.repr;
                if (ft.bits == 16) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = fpext half {s} to double\n", .{ t, val.repr });
                    dbl = t;
                } else if (ft.bits == 32) {
                    const t = try self.newTemp();
                    try self.emit("  {s} = fpext float {s} to double\n", .{ t, val.repr });
                    dbl = t;
                }
                try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, double {s})\n", .{ fmt_name, dbl });
            },
            .int => |it| {
                if (it.bits == 128) {
                    if (it.signed) {
                        self.uses_print_i128 = true;
                        try self.emit("  call void @klang.print.i128(i128 {s})\n", .{val.repr});
                    } else {
                        self.uses_print_u128 = true;
                        try self.emit("  call void @klang.print.u128(i128 {s})\n", .{val.repr});
                    }
                    if (newline) try self.emit("  call i32 @putchar(i32 10)\n", .{});
                } else if (it.bits == 64) {
                    if (it.signed) {
                        const fmt_name = if (newline) try self.ensurePrintfGlobal(.i64) else try self.ensurePrintfGlobalNoNl(.i64);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i64 {s})\n", .{ fmt_name, val.repr });
                    } else {
                        const fmt_name = if (newline) try self.ensurePrintfGlobal(.u64) else try self.ensurePrintfGlobalNoNl(.u64);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i64 {s})\n", .{ fmt_name, val.repr });
                    }
                } else {
                    const ext = try self.newTemp();
                    if (it.signed) {
                        if (it.bits < 32) {
                            try self.emit("  {s} = sext i{d} {s} to i32\n", .{ ext, it.bits, val.repr });
                        } else {
                            try self.emit("  {s} = add i32 {s}, 0\n", .{ ext, val.repr });
                        }
                        const fmt_name = if (newline) try self.ensurePrintfGlobal(.i32) else try self.ensurePrintfGlobalNoNl(.i32);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ fmt_name, ext });
                    } else {
                        if (it.bits < 32) {
                            try self.emit("  {s} = zext i{d} {s} to i32\n", .{ ext, it.bits, val.repr });
                        } else {
                            try self.emit("  {s} = add i32 {s}, 0\n", .{ ext, val.repr });
                        }
                        const fmt_name = if (newline) try self.ensurePrintfGlobal(.u32) else try self.ensurePrintfGlobalNoNl(.u32);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ fmt_name, ext });
                    }
                }
            },
            .pointer, .interface_t, .func_t, .allocator => try self.emitPrintSpecial(val, ty, newline),
            else => unreachable,
        }
    }

    fn emitBuildLiteral(self: *Gen, text: []const u8) !void {
        const gname = try self.emitCStrGlobal(text);
        try self.emit("  call i32 (ptr, ...) @printf(ptr {s})\n", .{gname});
    }

    fn emitBuildStr(self: *Gen, str_repr: []const u8) !void {
        const ptr = try self.newTemp();
        const len = try self.newTemp();
        try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ ptr, str_repr, len, str_repr });
        const len32 = try self.newTemp();
        try self.emit("  {s} = trunc i64 {s} to i32\n", .{ len32, len });
        const fmt = try self.ensurePrintfGlobalNoNl(.str);
        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s}, ptr {s})\n", .{ fmt, len32, ptr });
    }

    fn genBuildCall(self: *Gen, expr: *const ast.Expr, target: sema.CallTarget, args: []const *ast.Expr) !Val {
        switch (target) {
            .build_standard_target => {
                const result_ty = self.checked.exprType(expr);
                const target_lt = try self.llvmTypeAlloc(result_ty);
                const p = try self.newTemp();
                const len = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr @klang.build.target.ptr\n  {s} = load i64, ptr @klang.build.target.len\n", .{ p, len });
                const s0 = try self.newTemp();
                const s1 = try self.newTemp();
                try self.emit("  {s} = insertvalue %klang.str zeroinitializer, ptr {s}, 0\n  {s} = insertvalue %klang.str {s}, i64 {s}, 1\n", .{ s0, p, s1, s0, len });
                const t0 = try self.newTemp();
                try self.emit("  {s} = insertvalue {s} zeroinitializer, %klang.str {s}, 0\n", .{ t0, target_lt, s1 });
                return .{ .repr = t0, .ty = result_ty };
            },
            .build_add_executable => {
                const opt_val = try self.genExpr(args[0]);
                const opt_ty = self.checked.exprType(args[0]);
                const opt_lt = try self.llvmTypeAlloc(opt_ty);
                const name = try self.newTemp();
                const root = try self.newTemp();
                const target_v = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n  {s} = extractvalue {s} {s}, 2\n", .{ name, opt_lt, opt_val.repr, root, opt_lt, opt_val.repr, target_v, opt_lt, opt_val.repr });
                const triple = try self.newTemp();
                try self.emit("  {s} = extractvalue %struct.__klang.build.target {s}, 0\n", .{ triple, target_v });
                try self.emitBuildLiteral("@klang-build exe ");
                try self.emitBuildStr(name);
                try self.emitBuildLiteral(" ");
                try self.emitBuildStr(root);
                try self.emitBuildLiteral(" ");
                try self.emitBuildStr(triple);
                try self.emitBuildLiteral("\n");
                return opt_val;
            },
            .build_install_artifact => {
                const art_val = try self.genExpr(args[0]);
                const art_ty = self.checked.exprType(args[0]);
                const art_lt = try self.llvmTypeAlloc(art_ty);
                const name = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ name, art_lt, art_val.repr });
                try self.emitBuildLiteral("@klang-build install ");
                try self.emitBuildStr(name);
                try self.emitBuildLiteral("\n");
                return .{ .repr = "", .ty = .void };
            },
            .build_link_lib => {
                const path_val = try self.genExpr(args[0]);
                try self.emitBuildLiteral("@klang-build link-lib ");
                try self.emitBuildStr(path_val.repr);
                try self.emitBuildLiteral("\n");
                return .{ .repr = "", .ty = .void };
            },
            else => unreachable,
        }
    }

    fn genFunc(self: *Gen, func: *const ast.Func, info: *const sema.FuncInfo) !void {
        self.body = .empty;
        self.allocas = .empty;
        self.scopes = .empty;
        self.loops = .empty;
        self.val_counter = 0;
        self.label_counter = 0;
        self.current_label = "entry";
        self.cur_file_id = func.file_id;
        self.dbg_declares.clearRetainingCapacity();
        try self.markDebugLoc(func.loc);
        self.is_main = std.mem.eql(u8, func.name, "main");
        self.is_test_fn = std.mem.startsWith(u8, info.symbol, "__klang.test.");
        self.current_ret = info.ret;
        self.last_switch_diverged = false;

        try self.pushScope();

        var sig: std.ArrayList(u8) = .empty;
        if (!self.is_main and !info.is_extern) try sig.appendSlice(self.allocator, "ptr %env");
        for (func.params, 0..) |_, i| {
            if (sig.items.len > 0) try sig.appendSlice(self.allocator, ", ");
            const lt = try self.llvmTypeAlloc(info.params[i]);
            try sig.print(self.allocator, "{s} %arg.{d}", .{ lt, i });
        }

        for (func.params, 0..) |*param, i| {
            const lt = try self.llvmTypeAlloc(info.params[i]);
            if (self.isCapturedName(param.name)) {
                const cell = try self.allocHeapCell(lt);
                try self.emit("  store {s} %arg.{d}, ptr {s}\n", .{ lt, i, cell });
                try self.bindVar(param.name, .{ .alloca = cell, .ty = info.params[i] });
            } else {
                const alloca_name = try self.newAlloca(lt);
                try self.allocas.print(self.allocator, "  store {s} %arg.{d}, ptr {s}\n", .{ lt, i, alloca_name });
                try self.bindVar(param.name, .{ .alloca = alloca_name, .ty = info.params[i] });
                try self.addDebugVar(param.name, info.params[i], alloca_name, param.loc);
            }
        }

        if (!self.is_main and !info.is_extern) {
            if (self.checked.func_captures.get(info.symbol)) |caps| {
                if (caps.len > 0) {
                    const env_ty = try std.fmt.allocPrint(self.allocator, "%klang.env.{s}", .{info.symbol});
                    for (caps, 0..) |cap, ci| {
                        const fp = try self.newTemp();
                        try self.emit("  {s} = getelementptr {s}, ptr %env, i32 0, i32 {d}\n", .{ fp, env_ty, ci });
                        const v = try self.newTemp();
                        try self.emit("  {s} = load ptr, ptr {s}\n", .{ v, fp });
                        try self.bindVar(cap.name, .{ .alloca = v, .ty = cap.ty });
                    }
                }
            }
        }
        if (self.is_main and self.windows) {
            try self.emit("  %klang.setmode.out = call i32 @_setmode(i32 1, i32 32768)\n", .{});
            try self.emit("  %klang.setmode.err = call i32 @_setmode(i32 2, i32 32768)\n", .{});
        }

        var terminated = false;
        for (func.body.stmts) |*stmt| {
            if (terminated) break;
            terminated = try self.genStmt(stmt);
        }
        if (!terminated) {
            try self.emitScopeDefers();
        }
        self.popScope();

        if (!terminated) {
            if (self.is_test_fn) {
                try self.emitTestOkReturn();
            } else if (self.is_main and self.current_ret == .result_t) {
                try self.emit("  unreachable\n", .{});
            } else if (self.is_main) {
                try self.emit("  ret i32 0\n", .{});
            } else if (info.ret == .void) {
                try self.emit("  ret void\n", .{});
            } else {
                try self.emit("  unreachable\n", .{});
            }
        }

        if (self.is_main) {
            try self.funcs.print(self.allocator, "define i32 @main() !dbg !{d} {{\nentry:\n", .{self.dbg_id});
        } else {
            const rt = try self.llvmTypeAlloc(info.ret);
            const linkage: []const u8 = if (self.lto and !info.is_pub and !info.is_extern) "internal " else "";
            try self.funcs.print(self.allocator, "define {s}{s} @{s}({s}) !dbg !{d} {{\nentry:\n", .{ linkage, rt, info.symbol, sig.items, self.dbg_id });
        }
        try self.funcs.appendSlice(self.allocator, self.allocas.items);
        if (self.dbg_id != 0) {
            try self.funcs.appendSlice(self.allocator, self.dbg_declares.items);
            var patched: std.ArrayList(u8) = .empty;
            const text = self.body.items;
            var start: usize = 0;
            var cur_loc_id: usize = 5000;
            while (start < text.len) {
                const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
                const line = text[start..end];
                if (std.mem.startsWith(u8, line, "; __klang_dbg ")) {
                    cur_loc_id = std.fmt.parseInt(usize, line[14..], 10) catch cur_loc_id;
                    start = end + 1;
                    continue;
                }
                const is_inst = std.mem.startsWith(u8, line, "  ") and
                    line.len > 0 and
                    !std.mem.endsWith(u8, line, ":") and
                    std.mem.indexOf(u8, line, "!dbg") == null and
                    !std.mem.startsWith(u8, line, ";");
                if (is_inst) {
                    try patched.print(self.allocator, "{s}, !dbg !{d}", .{ line, cur_loc_id });
                } else if (!std.mem.startsWith(u8, line, ";")) {
                    try patched.appendSlice(self.allocator, line);
                }
                if (end < text.len) try patched.append(self.allocator, '\n');
                start = end + 1;
            }
            try self.funcs.appendSlice(self.allocator, patched.items);
        } else {
            try self.funcs.appendSlice(self.allocator, self.body.items);
        }
        try self.funcs.appendSlice(self.allocator, "}\n\n");
    }

    fn genTestRunner(self: *Gen, cfg: TestConfig) !void {
        var selected: std.ArrayList(usize) = .empty;
        defer selected.deinit(self.allocator);
        for (self.checked.tests, 0..) |ti, i| {
            if (cfg.run_name) |rn| {
                if (!std.mem.eql(u8, ti.name, rn)) continue;
            } else if (cfg.filter) |f| {
                if (std.mem.indexOf(u8, ti.name, f) == null) continue;
            }
            try selected.append(self.allocator, i);
        }
        self.body = .empty;
        self.allocas = .empty;
        self.scopes = .empty;
        self.loops = .empty;
        self.val_counter = 0;
        self.label_counter = 0;
        self.current_label = "entry";
        self.dbg_id = 0;
        self.dbg_declares.clearRetainingCapacity();
        self.is_main = false;
        self.is_test_fn = false;
        self.current_ret = .void;
        self.cur_file_id = 0;
        try self.pushScope();

        if (self.windows) {
            try self.emit("  %klang.setmode.out = call i32 @_setmode(i32 1, i32 32768)\n  %klang.setmode.err = call i32 @_setmode(i32 2, i32 32768)\n", .{});
        }
        const run_fmt = try self.emitCStrGlobal("running %d tests\n");
        const nres = try self.newTemp();
        try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, i32 {d})\n", .{ nres, run_fmt, selected.items.len });
        const passed_slot = try self.newAlloca("i32");
        const failed_slot = try self.newAlloca("i32");
        try self.emit("  store i32 0, ptr {s}\n  store i32 0, ptr {s}\n", .{ passed_slot, failed_slot });

        for (selected.items) |ti_index| {
            const ti = self.checked.tests[ti_index];
            const info = self.checked.lookupFuncBySymbol(ti.symbol).?;
            const rlt = try self.llvmTypeAlloc(info.ret);
            const name_g = try self.emitCStrGlobal(ti.name);
            if (cfg.verbose) {
                const start_fmt = try self.emitCStrGlobal("starting test \"%s\"\n");
                const sr = try self.newTemp();
                try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ sr, start_fmt, name_g });
            }
            var call_res: []const u8 = undefined;
            var t_slot: []const u8 = "";
            if (ti.has_t) {
                const t_ty: Type = .{ .struct_t = self.lookupStructInfo("std.testing.T").? };
                const t_lt = try self.llvmTypeAlloc(t_ty);
                t_slot = try self.newAlloca(t_lt);
                try self.emit("  store {s} zeroinitializer, ptr {s}\n", .{ t_lt, t_slot });
                call_res = try self.newTemp();
                try self.emit("  {s} = call {s} @{s}(ptr null, ptr {s})\n", .{ call_res, rlt, ti.symbol, t_slot });
            } else {
                call_res = try self.newTemp();
                try self.emit("  {s} = call {s} @{s}(ptr null)\n", .{ call_res, rlt, ti.symbol });
            }
            var failed: []const u8 = undefined;
            if (ti.has_t) {
                const t_ty: Type = .{ .struct_t = self.lookupStructInfo("std.testing.T").? };
                const t_lt = try self.llvmTypeAlloc(t_ty);
                const fp = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 0\n", .{ fp, t_lt, t_slot });
                failed = try self.newTemp();
                try self.emit("  {s} = load i1, ptr {s}\n", .{ failed, fp });
            } else {
                const tag = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n", .{ tag, rlt, call_res });
                failed = try self.newTemp();
                try self.emit("  {s} = icmp ne i8 {s}, 0\n", .{ failed, tag });
            }
            const ok_lbl = try self.newLabel();
            const fail_lbl = try self.newLabel();
            const done_lbl = try self.newLabel();
            try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ failed, fail_lbl, ok_lbl });
            self.startBlock(ok_lbl);
            const ok_fmt = try self.emitCStrGlobal("test \"%s\" ... ok\n");
            const r_ok = try self.newTemp();
            try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ r_ok, ok_fmt, name_g });
            const p0 = try self.newTemp();
            const p1 = try self.newTemp();
            try self.emit("  {s} = load i32, ptr {s}\n  {s} = add i32 {s}, 1\n  store i32 {s}, ptr {s}\n", .{ p0, passed_slot, p1, p0, p1, passed_slot });
            try self.emit("  br label %{s}\n", .{done_lbl});
            self.startBlock(fail_lbl);
            const fail_fmt = try self.emitCStrGlobal("test \"%s\" ... FAILED\n");
            const r_f = try self.newTemp();
            try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ r_f, fail_fmt, name_g });
            if (ti.has_t) {
                const t_ty: Type = .{ .struct_t = self.lookupStructInfo("std.testing.T").? };
                const t_lt = try self.llvmTypeAlloc(t_ty);
                const list_ty = t_ty.struct_t.fields[1].ty.*;
                const list_lt = try self.llvmTypeAlloc(list_ty);
                const list_base = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i32 0, i32 1\n", .{ list_base, t_lt, t_slot });
                const fptr_field = try self.listFieldPtr(list_lt, list_base, 0);
                const flen_field = try self.listFieldPtr(list_lt, list_base, 1);
                const fbase = try self.newTemp();
                const flen = try self.newTemp();
                try self.emit("  {s} = load ptr, ptr {s}\n  {s} = load i64, ptr {s}\n", .{ fbase, fptr_field, flen, flen_field });
                const fail_ty: Type = .{ .struct_t = self.lookupStructInfo("std.testing.TestFailure").? };
                const fail_lt = try self.llvmTypeAlloc(fail_ty);
                const at_fmt = try self.emitCStrGlobal("  at %.*s:%u:%u\n");
                const msg_fmt = try self.emitCStrGlobal("    %.*s\n");
                const idx_slot = try self.newAlloca("i64");
                try self.emit("  store i64 0, ptr {s}\n", .{idx_slot});
                const cond_lbl = try self.newLabel();
                const body_lbl = try self.newLabel();
                const loop_done_lbl = try self.newLabel();
                try self.emit("  br label %{s}\n", .{cond_lbl});
                self.startBlock(cond_lbl);
                const idx = try self.newTemp();
                try self.emit("  {s} = load i64, ptr {s}\n", .{ idx, idx_slot });
                const more = try self.newTemp();
                try self.emit("  {s} = icmp ult i64 {s}, {s}\n", .{ more, idx, flen });
                try self.emit("  br i1 {s}, label %{s}, label %{s}\n", .{ more, body_lbl, loop_done_lbl });
                self.startBlock(body_lbl);
                const ep = try self.newTemp();
                const fv = try self.newTemp();
                try self.emit("  {s} = getelementptr {s}, ptr {s}, i64 {s}\n  {s} = load {s}, ptr {s}\n", .{ ep, fail_lt, fbase, idx, fv, fail_lt, ep });
                const m0 = try self.newTemp();
                const message_v = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 0\n  {s} = extractvalue {s} {s}, 1\n", .{ m0, fail_lt, fv, message_v, fail_lt, fv });
                const mptr = try self.newTemp();
                const mlen = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ mptr, m0, mlen, m0 });
                const fptr_v = try self.newTemp();
                const flen_v = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n  {s} = extractvalue %klang.str {s}, 1\n", .{ fptr_v, message_v, flen_v, message_v });
                const line_v = try self.newTemp();
                const col_v = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n  {s} = extractvalue {s} {s}, 3\n", .{ line_v, fail_lt, fv, col_v, fail_lt, fv });
                const flen32 = try self.newTemp();
                const mlen32 = try self.newTemp();
                try self.emit("  {s} = trunc i64 {s} to i32\n  {s} = trunc i64 {s} to i32\n", .{ flen32, flen_v, mlen32, mlen });
                const pr1 = try self.newTemp();
                try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s}, ptr {s}, i32 {s}, i32 {s})\n", .{ pr1, at_fmt, flen32, fptr_v, line_v, col_v });
                const pr2 = try self.newTemp();
                try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s}, ptr {s})\n", .{ pr2, msg_fmt, mlen32, mptr });
                const idx2 = try self.newTemp();
                try self.emit("  {s} = add i64 {s}, 1\n  store i64 {s}, ptr {s}\n  br label %{s}\n", .{ idx2, idx, idx2, idx_slot, cond_lbl });
                self.startBlock(loop_done_lbl);
                const not_null = try self.newTemp();
                const free_lbl = try self.newLabel();
                const after_free_lbl = try self.newLabel();
                try self.emit("  {s} = icmp ne ptr {s}, null\n  br i1 {s}, label %{s}, label %{s}\n", .{ not_null, fbase, not_null, free_lbl, after_free_lbl });
                self.startBlock(free_lbl);
                try self.emit("  call void @free(ptr {s})\n  br label %{s}\n", .{ fbase, after_free_lbl });
                self.startBlock(after_free_lbl);
            } else {
                const errv = try self.newTemp();
                try self.emit("  {s} = extractvalue {s} {s}, 2\n", .{ errv, rlt, call_res });
                const ef_id = self.checked.errorTagId("ExpectFailed") orelse 0;
                const ue_id = self.checked.errorTagId("UnexpectedError") orelse 0;
                const g_ef = try self.emitCStrGlobal("ExpectFailed");
                const g_ue = try self.emitCStrGlobal("UnexpectedError");
                const g_te = try self.emitCStrGlobal("TestError");
                const is_ef = try self.newTemp();
                const is_ue = try self.newTemp();
                try self.emit("  {s} = icmp eq i32 {s}, {d}\n  {s} = icmp eq i32 {s}, {d}\n", .{ is_ef, errv, ef_id, is_ue, errv, ue_id });
                const sel1 = try self.newTemp();
                const sel2 = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr {s}, ptr {s}\n  {s} = select i1 {s}, ptr {s}, ptr {s}\n", .{ sel1, is_ue, g_ue, g_te, sel2, is_ef, g_ef, sel1 });
                const efmt = try self.emitCStrGlobal("  error: %s\n");
                const er = try self.newTemp();
                try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, ptr {s})\n", .{ er, efmt, sel2 });
            }
            const f0 = try self.newTemp();
            const f1 = try self.newTemp();
            try self.emit("  {s} = load i32, ptr {s}\n  {s} = add i32 {s}, 1\n  store i32 {s}, ptr {s}\n", .{ f0, failed_slot, f1, f0, f1, failed_slot });
            try self.emit("  br label %{s}\n", .{done_lbl});
            self.startBlock(done_lbl);
        }

        const pv = try self.newTemp();
        const fv = try self.newTemp();
        try self.emit("  {s} = load i32, ptr {s}\n  {s} = load i32, ptr {s}\n", .{ pv, passed_slot, fv, failed_slot });
        const sum_fmt = try self.emitCStrGlobal("%d passed, %d failed\n");
        const sr = try self.newTemp();
        try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s}, i32 {s}, i32 {s})\n", .{ sr, sum_fmt, pv, fv });
        const any_fail = try self.newTemp();
        const exit_err_lbl = try self.newLabel();
        const exit_ok_lbl = try self.newLabel();
        try self.emit("  {s} = icmp ne i32 {s}, 0\n  br i1 {s}, label %{s}, label %{s}\n", .{ any_fail, fv, any_fail, exit_err_lbl, exit_ok_lbl });
        self.startBlock(exit_ok_lbl);
        try self.emit("  ret i32 0\n", .{});
        self.startBlock(exit_err_lbl);
        try self.emit("  call i32 @fflush(ptr null)\n", .{});
        if (self.windows) {
            try self.emit("  call i32 @_dup2(i32 2, i32 1)\n", .{});
        } else {
            try self.emit("  call i32 @dup2(i32 2, i32 1)\n", .{});
        }
        const err_fmt = try self.emitCStrGlobal("error: Failed\n");
        const er = try self.newTemp();
        try self.emit("  {s} = call i32 (ptr, ...) @printf(ptr {s})\n", .{ er, err_fmt });
        try self.emit("  call i32 @fflush(ptr null)\n  ret i32 1\n", .{});
        self.popScope();

        try self.funcs.appendSlice(self.allocator, "define i32 @main() {\nentry:\n");
        try self.funcs.appendSlice(self.allocator, self.allocas.items);
        try self.funcs.appendSlice(self.allocator, self.body.items);
        try self.funcs.appendSlice(self.allocator, "}\n\n");
    }

    fn emitExternWrapper(self: *Gen, f: *const sema.FuncInfo) !void {
        const rt = try self.llvmTypeAlloc(f.ret);
        try self.funcs.print(self.allocator, "define internal {s} @klang.extern_wrap.{s}(ptr %env", .{ rt, f.symbol });
        for (f.params, 0..) |pt, pi| {
            const plt = try self.llvmTypeAlloc(pt);
            try self.funcs.print(self.allocator, ", {s} %arg.{d}", .{ plt, pi });
        }
        try self.funcs.appendSlice(self.allocator, ") {\nentry:\n");
        var call_args: std.ArrayList(u8) = .empty;
        if (f.is_extern_klang) try call_args.appendSlice(self.allocator, "ptr %env");
        for (f.params, 0..) |_, pi| {
            if (call_args.items.len > 0) try call_args.appendSlice(self.allocator, ", ");
            const plt = try self.llvmTypeAlloc(f.params[pi]);
            try call_args.print(self.allocator, "{s} %arg.{d}", .{ plt, pi });
        }
        if (f.ret == .void) {
            try self.funcs.print(self.allocator, "  call void @{s}({s})\n  ret void\n}}\n\n", .{ f.symbol, call_args.items });
        } else {
            try self.funcs.print(self.allocator, "  %r = call {s} @{s}({s})\n  ret {s} %r\n}}\n\n", .{ rt, f.symbol, call_args.items, rt });
        }
    }
};

fn isBuiltinRuntimeSymbol(name: []const u8) bool {
    const builtins = [_][]const u8{ "puts", "printf", "putchar", "exit", "malloc", "free", "realloc", "memcpy", "memmove" };
    for (builtins) |b| {
        if (std.mem.eql(u8, b, name)) return true;
    }
    return false;
}

pub fn emit(allocator: std.mem.Allocator, checked: *const sema.Checked, program: *const ast.Program, source_name: []const u8, lto: bool, windows: bool, ptr_bits: u8, file_names: []const []const u8, restricted: bool, coro_asm: u8, runtime_asm: u8, test_cfg: TestConfig) ![]u8 {
    _ = program;
    if (restricted) {
        var it = checked.call_targets.valueIterator();
        while (it.next()) |t| {
            switch (t.*) {
                .thread_spawn, .thread_join, .thread_detach, .coroutine_spawn, .coroutine_resume, .coroutine_is_done, .coroutine_yield, .task_spawn, .task_join, .async_start, .async_map, .async_run, .async_and_then, .async_join, .async_race, .mutex_init, .mutex_lock, .mutex_unlock, .mutex_deinit, .mutex_try_lock, .rwlock_init, .rwlock_lock_read, .rwlock_unlock_read, .rwlock_lock_write, .rwlock_unlock_write, .rwlock_deinit, .condvar_init, .condvar_wait, .condvar_signal, .condvar_broadcast, .condvar_deinit, .channel_init, .channel_send, .channel_receive, .channel_close, .channel_try_send, .channel_try_receive, .channel_len, .channel_is_empty, .channel_is_closed => return error.UnsupportedTarget,
                else => {},
            }
        }
    }
    var gen = Gen{ .allocator = allocator, .checked = checked, .lto = lto, .windows = windows, .ptr_bits = ptr_bits, .file_names = file_names, .restricted = restricted, .coro_asm = coro_asm, .runtime_asm = runtime_asm, .test_mode = test_cfg.enabled, .test_verbose = test_cfg.verbose };
    try gen.emitStructDefs();
    try gen.emitThreadLocals();
    try gen.emitInterfaceSupport();
    for (checked.funcs) |f| {
        if (f.is_extern and !f.is_extern_export and !isBuiltinRuntimeSymbol(f.symbol)) {
            const rt = try gen.llvmTypeAlloc(f.ret);
            try gen.funcs.print(allocator, "declare {s} @{s}(", .{ rt, f.symbol });
            var first_param = true;
            if (f.is_extern_klang) {
                try gen.funcs.appendSlice(allocator, "ptr");
                first_param = false;
            }
            for (f.params, 0..) |pt, pi| {
                if (!first_param or pi > 0) try gen.funcs.appendSlice(allocator, ", ");
                const plt = try gen.llvmTypeAlloc(pt);
                try gen.funcs.print(allocator, "{s}", .{plt});
            }
            if (f.is_varargs) {
                if (f.params.len > 0) try gen.funcs.appendSlice(allocator, ", ");
                try gen.funcs.appendSlice(allocator, "...");
            }
            try gen.funcs.appendSlice(allocator, ")\n\n");
        }
    }
    for (checked.funcs) |f| {
        if (f.is_extern and !f.is_varargs) {
            try gen.emitExternWrapper(&f);
        }
    }
    for (checked.func_asts, 0..) |func, i| {
        if (checked.funcs[i].is_extern and !checked.funcs[i].is_extern_export) continue;
        if (test_cfg.enabled and std.mem.eql(u8, checked.funcs[i].symbol, "main")) continue;
        gen.dbg_id = 10 + i;
        try gen.genFunc(func, &checked.funcs[i]);
    }
    if (test_cfg.enabled) {
        try gen.genTestRunner(test_cfg);
    }
    if (checked.build_script and !test_cfg.enabled) {
        try gen.funcs.appendSlice(allocator,
            \\define i32 @main(i32 %argc, ptr %argv) {
            \\entry:
            \\  %argp = getelementptr ptr, ptr %argv, i64 1
            \\  %arg = load ptr, ptr %argp
            \\  %arglen = call i64 @strlen(ptr %arg)
            \\  store ptr %arg, ptr @klang.build.target.ptr
            \\  store i64 %arglen, ptr @klang.build.target.len
            \\  %kb = alloca i8, align 1
            \\  call void @build(ptr null, ptr %kb)
            \\  ret i32 0
            \\}
            \\
            \\
        );
    }
    try gen.genThreadLocalInits();

    if (gen.uses_print_i128) {
        try gen.funcs.appendSlice(allocator,
            \\define void @klang.print.i128(i128 %v) {
            \\entry:
            \\  %neg = icmp slt i128 %v, 0
            \\  br i1 %neg, label %minus, label %plain
            \\minus:
            \\  %c = call i32 @putchar(i32 45)
            \\  %mag = sub i128 0, %v
            \\  call void @klang.print.u128(i128 %mag)
            \\  br label %done
            \\plain:
            \\  call void @klang.print.u128(i128 %v)
            \\  br label %done
            \\done:
            \\  ret void
            \\}
            \\
            \\
        );
    }
    if (gen.uses_print_u128 or gen.uses_print_i128) {
        try gen.funcs.appendSlice(allocator,
            \\define void @klang.print.u128(i128 %v) {
            \\entry:
            \\  %buf = alloca [40 x i8], align 1
            \\  %end = getelementptr [40 x i8], ptr %buf, i32 0, i32 40
            \\  %cursor = alloca ptr, align 8
            \\  store ptr %end, ptr %cursor, align 8
            \\  %vslot = alloca i128, align 16
            \\  store i128 %v, ptr %vslot, align 16
            \\  br label %loop
            \\loop:
            \\  %cur = load ptr, ptr %cursor, align 8
            \\  %val = load i128, ptr %vslot, align 16
            \\  %rem = urem i128 %val, 10
            \\  %digit = trunc i128 %rem to i8
            \\  %ch = add i8 %digit, 48
            \\  %next = getelementptr i8, ptr %cur, i32 -1
            \\  store i8 %ch, ptr %next, align 1
            \\  store ptr %next, ptr %cursor, align 8
            \\  %q = udiv i128 %val, 10
            \\  store i128 %q, ptr %vslot, align 16
            \\  %done = icmp eq i128 %q, 0
            \\  br i1 %done, label %print, label %loop
            \\print:
            \\  br label %print_loop
            \\print_loop:
            \\  %pp = load ptr, ptr %cursor, align 8
            \\  %pc = load i8, ptr %pp, align 1
            \\  %pci = zext i8 %pc to i32
            \\  %pr = call i32 @putchar(i32 %pci)
            \\  %pn = getelementptr i8, ptr %pp, i32 1
            \\  store ptr %pn, ptr %cursor, align 8
            \\  %at_end = icmp eq ptr %pn, %end
            \\  br i1 %at_end, label %finish, label %print_loop
            \\finish:
            \\  ret void
            \\}
            \\
            \\
        );
    }

    if (gen.uses_print_f128) {
        try gen.globals.appendSlice(allocator,
            \\@.fmt.f20 = private unnamed_addr constant [6 x i8] c"%.20f\00", align 1
            \\@.fmt.f20nl = private unnamed_addr constant [7 x i8] c"%.20f\0A\00", align 1
            \\
        );
        try gen.funcs.appendSlice(allocator,
            \\define void @klang.print.f128(i64 %lo, i64 %hi, i1 %nl) {
            \\entry:
            \\  %hiu = zext i64 %hi to i128
            \\  %lou = zext i64 %lo to i128
            \\  %sh = shl i128 %hiu, 64
            \\  %bits = or i128 %sh, %lou
            \\  %sign = icmp slt i128 %bits, 0
            \\  %one = add i128 0, 1
            \\  %expsh = lshr i128 %bits, 112
            \\  %expmask = and i128 %expsh, 32767
            \\  %exp64 = trunc i128 %expmask to i64
            \\  %isexp = icmp eq i64 %exp64, 32767
            \\  br i1 %isexp, label %fallback, label %chk_e
            \\chk_e:
            \\  %e = sub i64 %exp64, 16495
            \\  %ge0 = icmp sge i64 %e, 0
            \\  br i1 %ge0, label %chk_big, label %chk_neg
            \\chk_big:
            \\  %small = icmp slt i64 %e, 16
            \\  br i1 %small, label %int_path, label %fallback
            \\chk_neg:
            \\  %d = sub i64 0, %e
            \\  %okd = icmp sle i64 %d, 123
            \\  br i1 %okd, label %frac_path, label %fallback
            \\int_path:
            \\  %implicit = shl i128 %one, 112
            \\  %mantmask = sub i128 %implicit, %one
            \\  %mant = and i128 %bits, %mantmask
            \\  %sig = or i128 %mant, %implicit
            \\  br i1 %sign, label %ip_minus, label %ip_print
            \\ip_minus:
            \\  %mc = call i32 @putchar(i32 45)
            \\  br label %ip_print
            \\ip_print:
            \\  %e128 = zext i64 %e to i128
            \\  %ip = shl i128 %sig, %e128
            \\  call void @klang.print.u128(i128 %ip)
            \\  %dot1 = call i32 @putchar(i32 46)
            \\  %fslot1 = alloca i128, align 16
            \\  %dslot1 = alloca i128, align 16
            \\  %cslot1 = alloca i32, align 4
            \\  store i128 0, ptr %fslot1, align 16
            \\  store i128 0, ptr %dslot1, align 16
            \\  store i32 0, ptr %cslot1, align 4
            \\  br label %dloop1
            \\frac_path:
            \\  %implicit2 = shl i128 %one, 112
            \\  %mantmask2 = sub i128 %implicit2, %one
            \\  %mant2 = and i128 %bits, %mantmask2
            \\  %sig2 = or i128 %mant2, %implicit2
            \\  br i1 %sign, label %fp_minus, label %fp_print
            \\fp_minus:
            \\  %mc2 = call i32 @putchar(i32 45)
            \\  br label %fp_print
            \\fp_print:
            \\  %d128 = zext i64 %d to i128
            \\  %ip2 = lshr i128 %sig2, %d128
            \\  call void @klang.print.u128(i128 %ip2)
            \\  %dot2 = call i32 @putchar(i32 46)
            \\  %pow = shl i128 %one, %d128
            \\  %mask = sub i128 %pow, %one
            \\  %F0 = and i128 %sig2, %mask
            \\  %fslot2 = alloca i128, align 16
            \\  %dslot2 = alloca i128, align 16
            \\  %cslot2 = alloca i32, align 4
            \\  store i128 %F0, ptr %fslot2, align 16
            \\  store i128 %d128, ptr %dslot2, align 16
            \\  store i32 0, ptr %cslot2, align 4
            \\  br label %dloop2
            \\dloop1:
            \\  %cnt1 = load i32, ptr %cslot1, align 4
            \\  %more1 = icmp slt i32 %cnt1, 20
            \\  br i1 %more1, label %dbody1, label %done1
            \\dbody1:
            \\  %F1 = load i128, ptr %fslot1, align 16
            \\  %scaled1 = mul i128 %F1, 10
            \\  %dsh1 = load i128, ptr %dslot1, align 16
            \\  %dig128_1 = lshr i128 %scaled1, %dsh1
            \\  %dig1 = trunc i128 %dig128_1 to i32
            \\  %ch1 = add i32 %dig1, 48
            \\  %pc1 = call i32 @putchar(i32 %ch1)
            \\  %pow1 = shl i128 %one, %dsh1
            \\  %mask1 = sub i128 %pow1, %one
            \\  %nf1 = and i128 %scaled1, %mask1
            \\  store i128 %nf1, ptr %fslot1, align 16
            \\  %nc1 = add i32 %cnt1, 1
            \\  store i32 %nc1, ptr %cslot1, align 4
            \\  br label %dloop1
            \\done1:
            \\  br label %finish
            \\dloop2:
            \\  %cnt2 = load i32, ptr %cslot2, align 4
            \\  %more2 = icmp slt i32 %cnt2, 20
            \\  br i1 %more2, label %dbody2, label %done2
            \\dbody2:
            \\  %F2 = load i128, ptr %fslot2, align 16
            \\  %scaled2 = mul i128 %F2, 10
            \\  %dsh2 = load i128, ptr %dslot2, align 16
            \\  %dig128_2 = lshr i128 %scaled2, %dsh2
            \\  %dig2 = trunc i128 %dig128_2 to i32
            \\  %ch2 = add i32 %dig2, 48
            \\  %pc2 = call i32 @putchar(i32 %ch2)
            \\  %pow2 = shl i128 %one, %dsh2
            \\  %mask2 = sub i128 %pow2, %one
            \\  %nf2 = and i128 %scaled2, %mask2
            \\  store i128 %nf2, ptr %fslot2, align 16
            \\  %nc2 = add i32 %cnt2, 1
            \\  store i32 %nc2, ptr %cslot2, align 4
            \\  br label %dloop2
            \\done2:
            \\  br label %finish
            \\fallback:
            \\  %fv = bitcast i128 %bits to fp128
            \\  %dbl = fptrunc fp128 %fv to double
            \\  %fmt = select i1 %nl, ptr @.fmt.f20nl, ptr @.fmt.f20
            \\  %pf = call i32 (ptr, ...) @printf(ptr %fmt, double %dbl)
            \\  ret void
            \\finish:
            \\  br i1 %nl, label %newline, label %end
            \\newline:
            \\  %nlc = call i32 @putchar(i32 10)
            \\  br label %end
            \\end:
            \\  ret void
            \\}
            \\
            \\
        );
    }

    const panic_failures = [_]struct {
        gname: []const u8,
        fname: []const u8,
        enabled: bool,
        msg: []const u8,
    }{
        .{ .gname = "@.bounds.msg", .fname = "klang.bounds_fail", .enabled = gen.uses_bounds_check, .msg = "index out of bounds" },
        .{ .gname = "@.arraylist.bounds.msg", .fname = "klang.arraylist_bounds_fail", .enabled = gen.uses_arraylist_bounds_check, .msg = "ArrayList index out of bounds" },
        .{ .gname = "@.iface.msg", .fname = "klang.iface_fail", .enabled = gen.uses_iface_check, .msg = "invalid interface value" },
        .{ .gname = "@.union.msg", .fname = "klang.union_fail", .enabled = gen.uses_union_check, .msg = "invalid union field access" },
        .{ .gname = "@.shift.msg", .fname = "klang.shift_fail", .enabled = gen.uses_shift_check, .msg = "shift amount out of range" },
        .{ .gname = "@.overflow.msg", .fname = "klang.overflow_fail", .enabled = gen.uses_overflow_check, .msg = "integer overflow" },
        .{ .gname = "@.divzero.msg", .fname = "klang.div_zero_fail", .enabled = gen.uses_div_zero_check, .msg = "division by zero" },
    };
    var needs_panic_runtime = gen.uses_panic;
    for (panic_failures) |pf| {
        if (!pf.enabled) continue;
        needs_panic_runtime = true;
        try gen.globals.print(allocator, "{s} = private unnamed_addr constant [{d} x i8] c\"{s}\\00\", align 1\n", .{ pf.gname, pf.msg.len + 1, pf.msg });
        try gen.funcs.print(allocator, "define void @{s}() {{\nentry:\n  %p = getelementptr [{d} x i8], ptr {s}, i64 0, i64 0\n  call void @klang.panic(ptr %p, i64 {d})\n  unreachable\n}}\n\n", .{ pf.fname, pf.msg.len + 1, pf.gname, pf.msg.len });
    }
    if (needs_panic_runtime) {
        try gen.globals.appendSlice(allocator, "@.panic.prefix = private unnamed_addr constant [8 x i8] c\"panic: \\00\", align 1\n");
        try gen.globals.appendSlice(allocator, "@.panic.fmt = private unnamed_addr constant [6 x i8] c\"%.*s\\0A\\00\", align 1\n");
        try gen.globals.appendSlice(allocator, "@.unreachable.msg = private unnamed_addr constant [20 x i8] c\"reached unreachable\\00\", align 1\n");
        try gen.funcs.appendSlice(allocator, "define void @klang.panic(ptr %msg, i64 %len) {\nentry:\n  call i32 @fflush(ptr null)\n  call i32 @");
        try gen.funcs.appendSlice(allocator, if (gen.windows) "_dup2" else "dup2");
        try gen.funcs.appendSlice(allocator, "(i32 2, i32 1)\n  %r0 = call i32 (ptr, ...) @printf(ptr @.panic.prefix)\n  %len32 = trunc i64 %len to i32\n  %r1 = call i32 (ptr, ...) @printf(ptr @.panic.fmt, i32 %len32, ptr %msg)\n  call i32 @putchar(i32 10)\n  call i32 @fflush(ptr null)\n  call void @abort()\n  unreachable\n}\n\n");
    }

    if (gen.uses_allocator_init) {
        try gen.funcs.appendSlice(allocator,
            \\define { i8, ptr } @klang.alloc_adapt(ptr %unused, ptr %state, i64 %bytes) {
            \\entry:
            \\  %userp = getelementptr %klang.alloc_ctx, ptr %state, i32 0, i32 0
            \\  %user = load ptr, ptr %userp
            \\  %fnp = getelementptr %klang.alloc_ctx, ptr %state, i32 0, i32 1
            \\  %fn = load %klang.fn, ptr %fnp
            \\  %code = extractvalue %klang.fn %fn, 0
            \\  %env = extractvalue %klang.fn %fn, 1
            \\  %r = call { i8, ptr } %code(ptr %env, ptr %user, i64 %bytes)
            \\  ret { i8, ptr } %r
            \\}
            \\define void @klang.free_adapt(ptr %unused, ptr %state, ptr %p) {
            \\entry:
            \\  %userp = getelementptr %klang.alloc_ctx, ptr %state, i32 0, i32 0
            \\  %user = load ptr, ptr %userp
            \\  %fnp = getelementptr %klang.alloc_ctx, ptr %state, i32 0, i32 2
            \\  %fn = load %klang.fn, ptr %fnp
            \\  %code = extractvalue %klang.fn %fn, 0
            \\  %env = extractvalue %klang.fn %fn, 1
            \\  call void %code(ptr %env, ptr %user, ptr %p)
            \\  ret void
            \\}
            \\define { i8, ptr } @klang.realloc_adapt(ptr %unused, ptr %state, ptr %old, i64 %bytes) {
            \\entry:
            \\  %userp = getelementptr %klang.alloc_ctx, ptr %state, i32 0, i32 0
            \\  %user = load ptr, ptr %userp
            \\  %fnp = getelementptr %klang.alloc_ctx, ptr %state, i32 0, i32 3
            \\  %fn = load %klang.fn, ptr %fnp
            \\  %code = extractvalue %klang.fn %fn, 0
            \\  %env = extractvalue %klang.fn %fn, 1
            \\  %r = call { i8, ptr } %code(ptr %env, ptr %user, ptr %old, i64 %bytes)
            \\  ret { i8, ptr } %r
            \\}
            \\
            \\
        );
    }

    if (gen.uses_async) {
        try gen.funcs.appendSlice(allocator,
            \\define ptr @klang.async.resolve(ptr %cell, ptr %state) {
            \\entry:
            \\  %isnull = icmp eq ptr %state, null
            \\  br i1 %isnull, label %sync, label %wait
            \\sync:
            \\  ret ptr %cell
            \\wait:
            \\  call void @klang.runtime.await_state(ptr %state)
            \\  %cellp = getelementptr i8, ptr %state, i64 160
            \\  %res = load ptr, ptr %cellp
            \\  ret ptr %res
            \\}
            \\
            \\
        );
    }

    if (gen.uses_atomic128) {
        try gen.globals.appendSlice(allocator,
            \\@klang.atomic128.state = global i32 0, align 4
            \\
            \\
        );
        try gen.funcs.appendSlice(allocator,
            \\define void @klang.atomic128.lock() {
            \\entry:
            \\  br label %spin
            \\spin:
            \\  %old = atomicrmw xchg ptr @klang.atomic128.state, i32 1 seq_cst
            \\  %ok = icmp eq i32 %old, 0
            \\  br i1 %ok, label %done, label %spin
            \\done:
            \\  ret void
            \\}
            \\
            \\define void @klang.atomic128.unlock() {
            \\entry:
            \\  store atomic i32 0, ptr @klang.atomic128.state seq_cst, align 4
            \\  ret void
            \\}
            \\
            \\
        );
    }

    if (gen.uses_task_pool or gen.uses_async) {
        try gen.emitRuntimeSupport();
    }

    var out: std.ArrayList(u8) = .empty;
    try out.print(allocator, "; Generated by klang 0.1.0-dev\nsource_filename = \"{s}\"\n\n", .{source_name});
    try out.appendSlice(allocator, "%klang.str = type { ptr, i64 }\n%klang.slice = type { ptr, i64 }\n\n");
    try out.appendSlice(allocator, gen.globals.items);
    try out.appendSlice(allocator, "\ndeclare i32 @printf(ptr, ...)\ndeclare i64 @strlen(ptr)\ndeclare i32 @puts(ptr)\ndeclare i32 @putchar(i32)\ndeclare void @exit(i32)\ndeclare ptr @malloc(i64)\ndeclare ptr @realloc(ptr, i64)\ndeclare void @free(ptr)\ndeclare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)\ndeclare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1)\ndeclare void @llvm.dbg.declare(metadata, metadata, metadata)\ndeclare i64 @time(ptr)\ndeclare i32 @timespec_get(ptr, i32)\ndeclare i32 @memcmp(ptr, ptr, i64)\ndeclare i32 @fflush(ptr)\ndeclare void @abort()\n");
    try out.appendSlice(allocator, gen.extra_decls.items);
    if (gen.windows) {
        try out.appendSlice(allocator, "declare void @Sleep(i32)\ndeclare i32 @_dup2(i32, i32)\n");
    } else {
        try out.appendSlice(allocator, "declare i32 @usleep(i32)\ndeclare i32 @dup2(i32, i32)\n");
    }
    try out.appendSlice(allocator, "@klang.coro.main = internal global ptr null\n@klang.coro.cur = internal global ptr null\n@klang.coro.yield_target = internal global ptr null\n@klang.build.target.ptr = internal global ptr null\n@klang.build.target.len = internal global i64 0\n");
    const uses_runtime = gen.uses_task_pool or gen.uses_async;
    const asm_backend: u8 = if (gen.coro_asm != 0) gen.coro_asm else if (uses_runtime) gen.runtime_asm else 0;
    if (!gen.windows and gen.coro_asm == 0) {
        try out.appendSlice(allocator, "declare i32 @getcontext(ptr)\ndeclare void @makecontext(ptr, ptr, i32, ...)\ndeclare i32 @swapcontext(ptr, ptr)\n");
    }
    if (gen.windows) {
        try out.appendSlice(allocator, "declare ptr @ConvertThreadToFiber(ptr)\ndeclare ptr @CreateFiber(i64, ptr, ptr)\ndeclare void @SwitchToFiber(ptr)\n");
    } else if (asm_backend != 0) {
        try out.appendSlice(allocator, "declare void @klang_ctx_switch(ptr, ptr)\ndeclare void @klang_ctx_entry()\n");
        if (asm_backend == 2) {
            try out.appendSlice(allocator,
                \\module asm ".text\0A"
                \\module asm ".globl klang_ctx_switch\0A"
                \\module asm "klang_ctx_switch:\0A"
                \\module asm "stp x19, x20, [x0, #0]\0A"
                \\module asm "stp x21, x22, [x0, #16]\0A"
                \\module asm "stp x23, x24, [x0, #32]\0A"
                \\module asm "stp x25, x26, [x0, #48]\0A"
                \\module asm "stp x27, x28, [x0, #64]\0A"
                \\module asm "stp x29, x30, [x0, #80]\0A"
                \\module asm "mov x9, sp\0A"
                \\module asm "str x9, [x0, #96]\0A"
                \\module asm "stp d8, d9, [x0, #112]\0A"
                \\module asm "stp d10, d11, [x0, #128]\0A"
                \\module asm "stp d12, d13, [x0, #144]\0A"
                \\module asm "stp d14, d15, [x0, #160]\0A"
                \\module asm "ldp x19, x20, [x1, #0]\0A"
                \\module asm "ldp x21, x22, [x1, #16]\0A"
                \\module asm "ldp x23, x24, [x1, #32]\0A"
                \\module asm "ldp x25, x26, [x1, #48]\0A"
                \\module asm "ldp x27, x28, [x1, #64]\0A"
                \\module asm "ldp x29, x30, [x1, #80]\0A"
                \\module asm "ldr x9, [x1, #96]\0A"
                \\module asm "mov sp, x9\0A"
                \\module asm "ldp d8, d9, [x1, #112]\0A"
                \\module asm "ldp d10, d11, [x1, #128]\0A"
                \\module asm "ldp d12, d13, [x1, #144]\0A"
                \\module asm "ldp d14, d15, [x1, #160]\0A"
                \\module asm "ret\0A"
                \\module asm ".globl klang_ctx_entry\0A"
                \\module asm "klang_ctx_entry:\0A"
                \\module asm "mov x0, x19\0A"
                \\module asm "blr x20\0A"
                \\module asm "brk #0\0A"
                \\
            );
        } else if (asm_backend == 3) {
            try out.appendSlice(allocator,
                \\module asm ".text\0A"
                \\module asm ".globl klang_ctx_switch\0A"
                \\module asm "klang_ctx_switch:\0A"
                \\module asm "sd s0, 0(a0)\0A"
                \\module asm "sd s1, 8(a0)\0A"
                \\module asm "sd s2, 16(a0)\0A"
                \\module asm "sd s3, 24(a0)\0A"
                \\module asm "sd s4, 32(a0)\0A"
                \\module asm "sd s5, 40(a0)\0A"
                \\module asm "sd s6, 48(a0)\0A"
                \\module asm "sd s7, 56(a0)\0A"
                \\module asm "sd s8, 64(a0)\0A"
                \\module asm "sd s9, 72(a0)\0A"
                \\module asm "sd s10, 80(a0)\0A"
                \\module asm "sd s11, 88(a0)\0A"
                \\module asm "sd ra, 96(a0)\0A"
                \\module asm "sd sp, 104(a0)\0A"
                \\module asm "fsd fs0, 112(a0)\0A"
                \\module asm "fsd fs1, 120(a0)\0A"
                \\module asm "fsd fs2, 128(a0)\0A"
                \\module asm "fsd fs3, 136(a0)\0A"
                \\module asm "fsd fs4, 144(a0)\0A"
                \\module asm "fsd fs5, 152(a0)\0A"
                \\module asm "fsd fs6, 160(a0)\0A"
                \\module asm "fsd fs7, 168(a0)\0A"
                \\module asm "fsd fs8, 176(a0)\0A"
                \\module asm "fsd fs9, 184(a0)\0A"
                \\module asm "fsd fs10, 192(a0)\0A"
                \\module asm "fsd fs11, 200(a0)\0A"
                \\module asm "ld s0, 0(a1)\0A"
                \\module asm "ld s1, 8(a1)\0A"
                \\module asm "ld s2, 16(a1)\0A"
                \\module asm "ld s3, 24(a1)\0A"
                \\module asm "ld s4, 32(a1)\0A"
                \\module asm "ld s5, 40(a1)\0A"
                \\module asm "ld s6, 48(a1)\0A"
                \\module asm "ld s7, 56(a1)\0A"
                \\module asm "ld s8, 64(a1)\0A"
                \\module asm "ld s9, 72(a1)\0A"
                \\module asm "ld s10, 80(a1)\0A"
                \\module asm "ld s11, 88(a1)\0A"
                \\module asm "ld ra, 96(a1)\0A"
                \\module asm "ld sp, 104(a1)\0A"
                \\module asm "fld fs0, 112(a1)\0A"
                \\module asm "fld fs1, 120(a1)\0A"
                \\module asm "fld fs2, 128(a1)\0A"
                \\module asm "fld fs3, 136(a1)\0A"
                \\module asm "fld fs4, 144(a1)\0A"
                \\module asm "fld fs5, 152(a1)\0A"
                \\module asm "fld fs6, 160(a1)\0A"
                \\module asm "fld fs7, 168(a1)\0A"
                \\module asm "fld fs8, 176(a1)\0A"
                \\module asm "fld fs9, 184(a1)\0A"
                \\module asm "fld fs10, 192(a1)\0A"
                \\module asm "fld fs11, 200(a1)\0A"
                \\module asm "ret\0A"
                \\module asm ".globl klang_ctx_entry\0A"
                \\module asm "klang_ctx_entry:\0A"
                \\module asm "mv a0, s0\0A"
                \\module asm "jalr ra, 0(s1)\0A"
                \\module asm "ebreak\0A"
                \\
            );
        } else if (asm_backend == 4) {
            try out.appendSlice(allocator,
                \\module asm ".text\0A"
                \\module asm ".globl klang_ctx_switch\0A"
                \\module asm "klang_ctx_switch:\0A"
                \\module asm "mov 4(%esp), %eax\0A"
                \\module asm "mov %ebx, 0(%eax)\0A"
                \\module asm "mov %esi, 8(%eax)\0A"
                \\module asm "mov %edi, 16(%eax)\0A"
                \\module asm "mov %ebp, 24(%eax)\0A"
                \\module asm "lea 4(%esp), %ecx\0A"
                \\module asm "mov %ecx, 32(%eax)\0A"
                \\module asm "mov (%esp), %ecx\0A"
                \\module asm "mov %ecx, 40(%eax)\0A"
                \\module asm "mov 8(%esp), %eax\0A"
                \\module asm "mov 0(%eax), %ebx\0A"
                \\module asm "mov 8(%eax), %esi\0A"
                \\module asm "mov 16(%eax), %edi\0A"
                \\module asm "mov 24(%eax), %ebp\0A"
                \\module asm "mov 40(%eax), %ecx\0A"
                \\module asm "mov 32(%eax), %esp\0A"
                \\module asm "jmp *%ecx\0A"
                \\module asm ".globl klang_ctx_entry\0A"
                \\module asm "klang_ctx_entry:\0A"
                \\module asm "sub $12, %esp\0A"
                \\module asm "push %esi\0A"
                \\module asm "call *%edi\0A"
                \\module asm "ud2\0A"
                \\
            );
        } else if (asm_backend == 5) {
            try out.appendSlice(allocator,
                \\module asm ".arm\0A"
                \\module asm ".text\0A"
                \\module asm ".globl klang_ctx_switch\0A"
                \\module asm "klang_ctx_switch:\0A"
                \\module asm "str r4, [r0, #0]\0A"
                \\module asm "str r5, [r0, #8]\0A"
                \\module asm "str r6, [r0, #16]\0A"
                \\module asm "str r7, [r0, #24]\0A"
                \\module asm "str r8, [r0, #32]\0A"
                \\module asm "str r9, [r0, #40]\0A"
                \\module asm "str r10, [r0, #48]\0A"
                \\module asm "str r11, [r0, #56]\0A"
                \\module asm "str sp, [r0, #64]\0A"
                \\module asm "str lr, [r0, #72]\0A"
                \\module asm "add r12, r0, #80\0A"
                \\module asm "vstm r12, {d8-d15}\0A"
                \\module asm "ldr r4, [r1, #0]\0A"
                \\module asm "ldr r5, [r1, #8]\0A"
                \\module asm "ldr r6, [r1, #16]\0A"
                \\module asm "ldr r7, [r1, #24]\0A"
                \\module asm "ldr r8, [r1, #32]\0A"
                \\module asm "ldr r9, [r1, #40]\0A"
                \\module asm "ldr r10, [r1, #48]\0A"
                \\module asm "ldr r11, [r1, #56]\0A"
                \\module asm "add r12, r1, #80\0A"
                \\module asm "vldm r12, {d8-d15}\0A"
                \\module asm "ldr r12, [r1, #64]\0A"
                \\module asm "mov sp, r12\0A"
                \\module asm "ldr lr, [r1, #72]\0A"
                \\module asm "bx lr\0A"
                \\module asm ".globl klang_ctx_entry\0A"
                \\module asm "klang_ctx_entry:\0A"
                \\module asm "mov r0, r4\0A"
                \\module asm "blx r5\0A"
                \\module asm "udf #0\0A"
                \\
            );
        } else if (asm_backend == 6) {
            try out.appendSlice(allocator,
                \\module asm ".text\0A"
                \\module asm ".p2align 4\0A"
                \\module asm ".globl _klang_ctx_switch\0A"
                \\module asm "_klang_ctx_switch:\0A"
                \\module asm "movq %rbx, 0(%rdi)\0A"
                \\module asm "movq %rbp, 8(%rdi)\0A"
                \\module asm "movq %r12, 16(%rdi)\0A"
                \\module asm "movq %r13, 24(%rdi)\0A"
                \\module asm "movq %r14, 32(%rdi)\0A"
                \\module asm "movq %r15, 40(%rdi)\0A"
                \\module asm "leaq 8(%rsp), %rax\0A"
                \\module asm "movq %rax, 48(%rdi)\0A"
                \\module asm "movq (%rsp), %rax\0A"
                \\module asm "movq %rax, 56(%rdi)\0A"
                \\module asm "movq 0(%rsi), %rbx\0A"
                \\module asm "movq 8(%rsi), %rbp\0A"
                \\module asm "movq 16(%rsi), %r12\0A"
                \\module asm "movq 24(%rsi), %r13\0A"
                \\module asm "movq 32(%rsi), %r14\0A"
                \\module asm "movq 40(%rsi), %r15\0A"
                \\module asm "movq 48(%rsi), %rsp\0A"
                \\module asm "movq 56(%rsi), %rax\0A"
                \\module asm "jmp *%rax\0A"
                \\module asm ".p2align 4\0A"
                \\module asm ".globl _klang_ctx_entry\0A"
                \\module asm "_klang_ctx_entry:\0A"
                \\module asm "movq %r12, %rdi\0A"
                \\module asm "call *%r13\0A"
                \\module asm "ud2\0A"
                \\
            );
        } else if (asm_backend == 7) {
            try out.appendSlice(allocator,
                \\module asm ".text\0A"
                \\module asm ".p2align 2\0A"
                \\module asm ".globl _klang_ctx_switch\0A"
                \\module asm "_klang_ctx_switch:\0A"
                \\module asm "stp x19, x20, [x0, #0]\0A"
                \\module asm "stp x21, x22, [x0, #16]\0A"
                \\module asm "stp x23, x24, [x0, #32]\0A"
                \\module asm "stp x25, x26, [x0, #48]\0A"
                \\module asm "stp x27, x28, [x0, #64]\0A"
                \\module asm "stp x29, x30, [x0, #80]\0A"
                \\module asm "mov x9, sp\0A"
                \\module asm "str x9, [x0, #96]\0A"
                \\module asm "stp d8, d9, [x0, #112]\0A"
                \\module asm "stp d10, d11, [x0, #128]\0A"
                \\module asm "stp d12, d13, [x0, #144]\0A"
                \\module asm "stp d14, d15, [x0, #160]\0A"
                \\module asm "ldp x19, x20, [x1, #0]\0A"
                \\module asm "ldp x21, x22, [x1, #16]\0A"
                \\module asm "ldp x23, x24, [x1, #32]\0A"
                \\module asm "ldp x25, x26, [x1, #48]\0A"
                \\module asm "ldp x27, x28, [x1, #64]\0A"
                \\module asm "ldp x29, x30, [x1, #80]\0A"
                \\module asm "ldr x9, [x1, #96]\0A"
                \\module asm "mov sp, x9\0A"
                \\module asm "ldp d8, d9, [x1, #112]\0A"
                \\module asm "ldp d10, d11, [x1, #128]\0A"
                \\module asm "ldp d12, d13, [x1, #144]\0A"
                \\module asm "ldp d14, d15, [x1, #160]\0A"
                \\module asm "ret\0A"
                \\module asm ".p2align 2\0A"
                \\module asm ".globl _klang_ctx_entry\0A"
                \\module asm "_klang_ctx_entry:\0A"
                \\module asm "mov x0, x19\0A"
                \\module asm "blr x20\0A"
                \\module asm "brk #0\0A"
                \\
            );
        } else {
            try out.appendSlice(allocator,
                \\module asm ".text\0A"
                \\module asm ".globl klang_ctx_switch\0A"
                \\module asm "klang_ctx_switch:\0A"
                \\module asm "movq %rbx, 0(%rdi)\0A"
                \\module asm "movq %rbp, 8(%rdi)\0A"
                \\module asm "movq %r12, 16(%rdi)\0A"
                \\module asm "movq %r13, 24(%rdi)\0A"
                \\module asm "movq %r14, 32(%rdi)\0A"
                \\module asm "movq %r15, 40(%rdi)\0A"
                \\module asm "leaq 8(%rsp), %rax\0A"
                \\module asm "movq %rax, 48(%rdi)\0A"
                \\module asm "movq (%rsp), %rax\0A"
                \\module asm "movq %rax, 56(%rdi)\0A"
                \\module asm "movq 0(%rsi), %rbx\0A"
                \\module asm "movq 8(%rsi), %rbp\0A"
                \\module asm "movq 16(%rsi), %r12\0A"
                \\module asm "movq 24(%rsi), %r13\0A"
                \\module asm "movq 32(%rsi), %r14\0A"
                \\module asm "movq 40(%rsi), %r15\0A"
                \\module asm "movq 48(%rsi), %rsp\0A"
                \\module asm "movq 56(%rsi), %rax\0A"
                \\module asm "jmp *%rax\0A"
                \\module asm ".globl klang_ctx_entry\0A"
                \\module asm "klang_ctx_entry:\0A"
                \\module asm "movq %r12, %rdi\0A"
                \\module asm "call *%r13\0A"
                \\module asm "ud2\0A"
                \\
            );
        }
    }
    try out.appendSlice(allocator, "declare i32 @pthread_create(ptr, ptr, ptr, ptr)\n");
    try out.print(allocator, "declare i32 @pthread_join({s}, ptr)\n", .{gen.pthreadType()});
    try out.print(allocator, "declare i32 @pthread_detach({s})\n", .{gen.pthreadType()});
    try out.appendSlice(allocator, "declare i32 @pthread_mutex_init(ptr, ptr)\ndeclare i32 @pthread_mutex_lock(ptr)\ndeclare i32 @pthread_mutex_unlock(ptr)\ndeclare i32 @pthread_mutex_destroy(ptr)\ndeclare i32 @pthread_mutex_trylock(ptr)\ndeclare i32 @pthread_cond_init(ptr, ptr)\ndeclare i32 @pthread_cond_wait(ptr, ptr)\ndeclare i32 @pthread_cond_signal(ptr)\ndeclare i32 @pthread_cond_broadcast(ptr)\ndeclare i32 @pthread_cond_destroy(ptr)\n");
    try out.print(allocator, "declare ptr @calloc({s}, {s})\n", .{ gen.callocIntType(), gen.callocIntType() });
    if (gen.windows) {
        try out.appendSlice(allocator, "declare i32 @_setmode(i32, i32)\n");
    }
    try out.appendSlice(allocator, "\n");
    try out.appendSlice(allocator, gen.funcs.items);
    for (gen.trampolines.items) |tr| try out.appendSlice(allocator, tr);
    try out.appendSlice(allocator, "!llvm.dbg.cu = !{!1}\n!llvm.module.flags = !{!3, !4}\n!0 = !DIFile(filename: \"");
    try out.appendSlice(allocator, source_name);
    try out.appendSlice(allocator,
        \\", directory: ".")
        \\!1 = distinct !DICompileUnit(language: DW_LANG_C99, file: !0, producer: "klang", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug, enums: !{}, retainedTypes: !{}, globals: !{}, imports: !{})
        \\!2 = !DISubroutineType(types: !{})
        \\!3 = !{i32 7, !"Dwarf Version", i32 4}
        \\!4 = !{i32 2, !"Debug Info Version", i32 3}
        \\
    );
    for (gen.file_names, 0..) |fname, fi| {
        if (fi == 0) continue;
        try out.print(allocator, "!{d} = !DIFile(filename: \"{s}\", directory: \".\")\n", .{ 20000 + fi, fname });
    }
    for (checked.func_asts, 0..) |func, i| {
        if (checked.funcs[i].is_extern and !checked.funcs[i].is_extern_export) continue;
        const fid: usize = if (func.file_id == 0) 0 else 20000 + func.file_id;
        const line: u32 = if (func.loc.line > 0) func.loc.line else 1;
        try out.print(allocator, "!{d} = distinct !DISubprogram(name: \"{s}\", scope: !1, file: !{d}, line: {d}, type: !2, scopeLine: {d}, spFlags: DISPFlagDefinition, unit: !1, retainedNodes: !{{}})\n", .{ 10 + i, func.name, fid, line, line });
    }
    for (gen.dbg_types.items) |dt| {
        try out.print(allocator, "!{d} = !DIBasicType(name: \"{s}\", size: {d}, encoding: {d})\n", .{ dt.id, dt.name, dt.bits, dt.encoding });
    }
    for (gen.dbg_locs.items, 0..) |dl, di| {
        try out.print(allocator, "!{d} = !DILocation(line: {d}, column: {d}, scope: !{d})\n", .{ 5000 + di, dl.line, dl.col, dl.scope_id });
    }
    for (gen.dbg_vars.items) |dv| {
        const fid: usize = if (dv.file_id == 0) 0 else 20000 + dv.file_id;
        try out.print(allocator, "!{d} = !DILocalVariable(name: \"{s}\", scope: !{d}, file: !{d}, line: {d}, type: !{d})\n", .{ dv.id, dv.name, dv.scope_id, fid, dv.line, dv.type_id });
    }
    return out.toOwnedSlice(allocator);
}
