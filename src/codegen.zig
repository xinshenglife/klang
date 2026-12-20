const std = @import("std");
const ast = @import("ast.zig");
const sema = @import("sema.zig");
const lexer = @import("lexer.zig");

const Type = sema.Type;

fn llvmType(t: Type, buf: []u8) []const u8 {
    return switch (t) {
        .void => "void",
        .bool_t => "i1",
        .int => |it| std.fmt.bufPrint(buf, "i{d}", .{it.bits}) catch "i64",
        .str => "%klang.str",
    };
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

const VarSlot = struct {
    alloca: []const u8,
    ty: Type,
};

const Scope = struct {
    vars: std.StringHashMapUnmanaged(VarSlot) = .empty,
    defers: std.ArrayList(*const ast.Expr) = .empty,
};

const Gen = struct {
    allocator: std.mem.Allocator,
    checked: *const sema.Checked,
    globals: std.ArrayList(u8) = .empty,
    funcs: std.ArrayList(u8) = .empty,
    body: std.ArrayList(u8) = .empty,
    allocas: std.ArrayList(u8) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    val_counter: usize = 0,
    label_counter: usize = 0,
    var_counter: usize = 0,
    str_counter: usize = 0,
    current_label: []const u8 = "",
    is_main: bool = false,
    uses_fmt_i32: bool = false,
    uses_fmt_u32: bool = false,
    uses_fmt_i64: bool = false,
    uses_fmt_u64: bool = false,
    uses_fmt_str: bool = false,
    uses_bool_puts: bool = false,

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

    fn emit(self: *Gen, comptime fmt: []const u8, args: anytype) !void {
        try self.body.print(self.allocator, fmt, args);
    }

    fn emitGlobal(self: *Gen, comptime fmt: []const u8, args: anytype) !void {
        try self.globals.print(self.allocator, fmt, args);
    }

    fn startBlock(self: *Gen, label: []const u8) void {
        self.body.print(self.allocator, "{s}:\n", .{label}) catch unreachable;
        self.current_label = label;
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
        return null;
    }

    fn emitDeferExpr(self: *Gen, expr: *const ast.Expr) !void {
        _ = try self.genExpr(expr);
    }

    fn emitScopeDefers(self: *Gen) !void {
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        var i = scope.defers.items.len;
        while (i > 0) {
            i -= 1;
            try self.emitDeferExpr(scope.defers.items[i]);
        }
    }

    fn emitAllDefers(self: *Gen) !void {
        var s = self.scopes.items.len;
        while (s > 0) {
            s -= 1;
            const scope = &self.scopes.items[s];
            var i = scope.defers.items.len;
            while (i > 0) {
                i -= 1;
                try self.emitDeferExpr(scope.defers.items[i]);
            }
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

    fn genStmt(self: *Gen, stmt: *const ast.Stmt) anyerror!bool {
        switch (stmt.kind) {
            .var_decl => |d| {
                const val = try self.genExpr(d.init);
                const ty = self.checked.decl_types.get(stmt).?;
                const id = self.var_counter;
                self.var_counter += 1;
                const alloca_name = try std.fmt.allocPrint(self.allocator, "%var.{d}", .{id});
                var ty_buf: [16]u8 = undefined;
                const lt = llvmType(ty, &ty_buf);
                try self.allocas.print(self.allocator, "  {s} = alloca {s}\n", .{ alloca_name, lt });
                try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, alloca_name });
                try self.bindVar(d.name, .{ .alloca = alloca_name, .ty = ty });
                return false;
            },
            .assign => |a| {
                const slot = self.lookupVar(a.target).?;
                var ty_buf: [16]u8 = undefined;
                const lt = llvmType(slot.ty, &ty_buf);
                const val = try self.genExpr(a.value);
                if (a.op == .assign) {
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, val.repr, slot.alloca });
                } else {
                    const old = try self.newTemp();
                    try self.emit("  {s} = load {s}, ptr {s}\n", .{ old, lt, slot.alloca });
                    const res = try self.newTemp();
                    const opcode: []const u8 = switch (a.op) {
                        .add => "add",
                        .sub => "sub",
                        .mul => "mul",
                        .div => if (slot.ty.int.signed) "sdiv" else "udiv",
                        .mod => if (slot.ty.int.signed) "srem" else "urem",
                        .assign => unreachable,
                    };
                    try self.emit("  {s} = {s} {s} {s}, {s}\n", .{ res, opcode, lt, old, val.repr });
                    try self.emit("  store {s} {s}, ptr {s}\n", .{ lt, res, slot.alloca });
                }
                return false;
            },
            .return_stmt => |maybe| {
                if (maybe) |value| {
                    const val = try self.genExpr(value);
                    try self.emitAllDefers();
                    var ty_buf: [16]u8 = undefined;
                    const lt = llvmType(val.ty, &ty_buf);
                    if (self.is_main) {
                        try self.emit("  ret i32 0\n", .{});
                    } else {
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
                const body_term = try self.genBlock(w.body);
                if (!body_term) {
                    try self.emit("  br label %{s}\n", .{cond_lbl});
                }
                self.startBlock(exit_lbl);
                return false;
            },
            .defer_stmt => |expr| {
                const scope = &self.scopes.items[self.scopes.items.len - 1];
                try scope.defers.append(self.allocator, expr);
                return false;
            },
            .block => |b| return self.genBlock(b),
            .expr_stmt => |expr| {
                _ = try self.genExpr(expr);
                return false;
            },
        }
    }

    fn genExpr(self: *Gen, expr: *const ast.Expr) anyerror!Val {
        switch (expr.kind) {
            .int_lit => |raw| {
                const ty = self.checked.exprType(expr);
                const value = try lexer.parseIntLiteral(raw);
                const repr = try std.fmt.allocPrint(self.allocator, "{d}", .{value});
                return .{ .repr = repr, .ty = ty };
            },
            .bool_lit => |v| {
                return .{ .repr = if (v) "1" else "0", .ty = .bool_t };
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
                const slot = self.lookupVar(name).?;
                var ty_buf: [16]u8 = undefined;
                const lt = llvmType(slot.ty, &ty_buf);
                const t = try self.newTemp();
                try self.emit("  {s} = load {s}, ptr {s}\n", .{ t, lt, slot.alloca });
                return .{ .repr = t, .ty = slot.ty };
            },
            .path => unreachable,
            .unary => |u| return self.genUnary(expr, u.op, u.operand),
            .binary => |bin| return self.genBinary(expr, bin.op, bin.lhs, bin.rhs),
            .call => |c| return self.genCall(expr, c.callee, c.args),
            .method_call => |mc| return self.genMethodCall(expr, mc.receiver, mc.name, mc.args),
        }
    }

    fn genUnary(self: *Gen, expr: *const ast.Expr, op: ast.UnaryOp, operand: *const ast.Expr) anyerror!Val {
        switch (op) {
            .neg => {
                const ty = self.checked.exprType(expr);
                if (operand.kind == .int_lit) {
                    const value = try lexer.parseIntLiteral(operand.kind.int_lit);
                    const repr = try std.fmt.allocPrint(self.allocator, "-{d}", .{value});
                    return .{ .repr = repr, .ty = ty };
                }
                const val = try self.genExpr(operand);
                var ty_buf: [16]u8 = undefined;
                const lt = llvmType(ty, &ty_buf);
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
        }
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
                var ty_buf: [16]u8 = undefined;
                const lt = llvmType(ty, &ty_buf);
                const opcode: []const u8 = switch (op) {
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
            .eq, .ne, .lt, .le, .gt, .ge => {
                const ty = self.checked.exprType(lhs);
                const l = try self.genExpr(lhs);
                const r = try self.genExpr(rhs);
                var ty_buf: [16]u8 = undefined;
                const lt = llvmType(ty, &ty_buf);
                const pred: []const u8 = switch (op) {
                    .eq => "eq",
                    .ne => "ne",
                    .lt => if (ty.int.signed) "slt" else "ult",
                    .le => if (ty.int.signed) "sle" else "ule",
                    .gt => if (ty.int.signed) "sgt" else "ugt",
                    .ge => if (ty.int.signed) "sge" else "uge",
                    else => unreachable,
                };
                const t = try self.newTemp();
                try self.emit("  {s} = icmp {s} {s} {s}, {s}\n", .{ t, pred, lt, l.repr, r.repr });
                return .{ .repr = t, .ty = .bool_t };
            },
        }
    }

    fn genArgs(self: *Gen, f: *const sema.FuncInfo, args: []const *ast.Expr) ![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (args, 0..) |arg, i| {
            if (i > 0) try buf.appendSlice(self.allocator, ", ");
            const val = try self.genExpr(arg);
            var ty_buf: [16]u8 = undefined;
            const lt = llvmType(f.params[i], &ty_buf);
            try buf.print(self.allocator, "{s} {s}", .{ lt, val.repr });
        }
        return buf.toOwnedSlice(self.allocator);
    }

    fn genCall(self: *Gen, expr: *const ast.Expr, callee: []const []const u8, args: []const *ast.Expr) anyerror!Val {
        _ = expr;
        const name = callee[0];
        const f = self.checked.lookupFunc(name).?;
        const arg_str = try self.genArgs(f, args);
        return self.emitUserCall(f, arg_str);
    }

    fn emitUserCall(self: *Gen, f: *const sema.FuncInfo, arg_str: []const u8) !Val {
        if (f.ret == .void) {
            try self.emit("  call void @{s}({s})\n", .{ f.name, arg_str });
            return .{ .repr = "", .ty = .void };
        }
        var ty_buf: [16]u8 = undefined;
        const rt = llvmType(f.ret, &ty_buf);
        const t = try self.newTemp();
        try self.emit("  {s} = call {s} @{s}({s})\n", .{ t, rt, f.name, arg_str });
        return .{ .repr = t, .ty = f.ret };
    }

    fn genMethodCall(self: *Gen, expr: *const ast.Expr, receiver: *const ast.Expr, name: []const u8, args: []const *ast.Expr) anyerror!Val {
        _ = name;
        const target = self.checked.call_targets.get(expr).?;
        switch (target) {
            .builtin_println => {
                const arg = args[0];
                const val = try self.genExpr(arg);
                try self.emitPrintln(val, self.checked.exprType(arg));
                return .{ .repr = "", .ty = .void };
            },
            .user => |fname| {
                const f = self.checked.lookupFunc(fname).?;
                var buf: std.ArrayList(u8) = .empty;
                const recv_val = try self.genExpr(receiver);
                var ty0_buf: [16]u8 = undefined;
                const lt0 = llvmType(f.params[0], &ty0_buf);
                try buf.print(self.allocator, "{s} {s}", .{ lt0, recv_val.repr });
                for (args, 0..) |arg, i| {
                    const val = try self.genExpr(arg);
                    var ty_buf: [16]u8 = undefined;
                    const lt = llvmType(f.params[i + 1], &ty_buf);
                    try buf.print(self.allocator, ", {s} {s}", .{ lt, val.repr });
                }
                return self.emitUserCall(f, try buf.toOwnedSlice(self.allocator));
            },
        }
    }

    fn ensurePrintfGlobal(self: *Gen, kind: enum { i32, u32, i64, u64, str }) ![]const u8 {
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
        }
    }

    fn emitPrintln(self: *Gen, val: Val, ty: Type) !void {
        switch (ty) {
            .str => {
                const fmt_name = try self.ensurePrintfGlobal(.str);
                const ptr_t = try self.newTemp();
                const len_t = try self.newTemp();
                const len32_t = try self.newTemp();
                try self.emit("  {s} = extractvalue %klang.str {s}, 0\n", .{ ptr_t, val.repr });
                try self.emit("  {s} = extractvalue %klang.str {s}, 1\n", .{ len_t, val.repr });
                try self.emit("  {s} = trunc i64 {s} to i32\n", .{ len32_t, len_t });
                try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s}, ptr {s})\n", .{ fmt_name, len32_t, ptr_t });
            },
            .bool_t => {
                if (!self.uses_bool_puts) {
                    self.uses_bool_puts = true;
                    try self.emitGlobal("@.bool.true = private unnamed_addr constant [5 x i8] c\"true\\00\", align 1\n", .{});
                    try self.emitGlobal("@.bool.false = private unnamed_addr constant [6 x i8] c\"false\\00\", align 1\n", .{});
                }
                const p = try self.newTemp();
                try self.emit("  {s} = select i1 {s}, ptr @.bool.true, ptr @.bool.false\n", .{ p, val.repr });
                try self.emit("  call i32 @puts(ptr {s})\n", .{p});
            },
            .int => |it| {
                if (it.bits == 64) {
                    if (it.signed) {
                        const fmt_name = try self.ensurePrintfGlobal(.i64);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i64 {s})\n", .{ fmt_name, val.repr });
                    } else {
                        const fmt_name = try self.ensurePrintfGlobal(.u64);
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
                        const fmt_name = try self.ensurePrintfGlobal(.i32);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ fmt_name, ext });
                    } else {
                        if (it.bits < 32) {
                            try self.emit("  {s} = zext i{d} {s} to i32\n", .{ ext, it.bits, val.repr });
                        } else {
                            try self.emit("  {s} = add i32 {s}, 0\n", .{ ext, val.repr });
                        }
                        const fmt_name = try self.ensurePrintfGlobal(.u32);
                        try self.emit("  call i32 (ptr, ...) @printf(ptr {s}, i32 {s})\n", .{ fmt_name, ext });
                    }
                }
            },
            .void => unreachable,
        }
    }

    fn genFunc(self: *Gen, func: *const ast.Func) !void {
        self.body = .empty;
        self.allocas = .empty;
        self.scopes = .empty;
        self.val_counter = 0;
        self.label_counter = 0;
        self.current_label = "entry";
        self.is_main = std.mem.eql(u8, func.name, "main");

        try self.pushScope();
        const info = self.checked.lookupFunc(func.name).?;

        var sig: std.ArrayList(u8) = .empty;
        for (func.params, 0..) |_, i| {
            if (i > 0) try sig.appendSlice(self.allocator, ", ");
            var ty_buf: [16]u8 = undefined;
            const lt = llvmType(info.params[i], &ty_buf);
            try sig.print(self.allocator, "{s} %arg.{d}", .{ lt, i });
        }

        // Store parameters into allocas.
        for (func.params, 0..) |*param, i| {
            var ty_buf: [16]u8 = undefined;
            const lt = llvmType(info.params[i], &ty_buf);
            const id = self.var_counter;
            self.var_counter += 1;
            const alloca_name = try std.fmt.allocPrint(self.allocator, "%var.{d}", .{id});
            try self.allocas.print(self.allocator, "  {s} = alloca {s}\n", .{ alloca_name, lt });
            try self.allocas.print(self.allocator, "  store {s} %arg.{d}, ptr {s}\n", .{ lt, i, alloca_name });
            try self.bindVar(param.name, .{ .alloca = alloca_name, .ty = info.params[i] });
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
            if (self.is_main) {
                try self.emit("  ret i32 0\n", .{});
            } else if (info.ret == .void) {
                try self.emit("  ret void\n", .{});
            } else {
                try self.emit("  unreachable\n", .{});
            }
        }

        if (self.is_main) {
            try self.funcs.print(self.allocator, "define i32 @main() {{\nentry:\n", .{});
        } else {
            var ret_buf: [16]u8 = undefined;
            const rt = llvmType(info.ret, &ret_buf);
            try self.funcs.print(self.allocator, "define {s} @{s}({s}) {{\nentry:\n", .{ rt, func.name, sig.items });
        }
        try self.funcs.appendSlice(self.allocator, self.allocas.items);
        try self.funcs.appendSlice(self.allocator, self.body.items);
        try self.funcs.appendSlice(self.allocator, "}\n\n");
    }
};

pub fn emit(allocator: std.mem.Allocator, checked: *const sema.Checked, program: *const ast.Program, source_name: []const u8) ![]u8 {
    var gen = Gen{ .allocator = allocator, .checked = checked };
    for (program.funcs) |*func| {
        try gen.genFunc(func);
    }

    var out: std.ArrayList(u8) = .empty;
    try out.print(allocator, "; Generated by klang 0.1.0-dev\nsource_filename = \"{s}\"\n\n", .{source_name});
    try out.appendSlice(allocator, "%klang.str = type { ptr, i64 }\n\n");
    try out.appendSlice(allocator, gen.globals.items);
    try out.appendSlice(allocator, "\ndeclare i32 @printf(ptr, ...)\ndeclare i32 @puts(ptr)\n\n");
    try out.appendSlice(allocator, gen.funcs.items);
    return out.toOwnedSlice(allocator);
}
