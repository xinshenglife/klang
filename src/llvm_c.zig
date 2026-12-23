const std = @import("std");
const builtin = @import("builtin");

const ContextRef = *opaque {};
const ModuleRef = *opaque {};
const MemoryBufferRef = *opaque {};
const TargetRef = *opaque {};
const TargetMachineRef = *opaque {};
const TargetDataRef = *opaque {};
const PassBuilderOptionsRef = *opaque {};
const ErrorRef = *opaque {};

extern fn LLVMContextCreate() ContextRef;
extern fn LLVMContextDispose(C: ContextRef) void;
extern fn LLVMCreateMemoryBufferWithMemoryRangeCopy(input_data: [*]const u8, input_data_length: usize, buffer_name: [*:0]const u8) MemoryBufferRef;
extern fn LLVMParseIRInContext2(context: ContextRef, mem_buf: MemoryBufferRef, out_m: *ModuleRef, out_message: *?[*:0]u8) c_int;
extern fn LLVMGetErrorMessage(err: ErrorRef) [*:0]u8;
extern fn LLVMDisposeErrorMessage(err_msg: [*:0]u8) void;
extern fn LLVMDisposeMessage(message: ?[*:0]u8) void;
extern fn LLVMDisposeModule(m: ModuleRef) void;
extern fn LLVMSetTarget(m: ModuleRef, triple: [*:0]const u8) void;
extern fn LLVMGetTargetFromTriple(triple: [*:0]const u8, t: *TargetRef, error_message: *?[*:0]u8) c_int;
extern fn LLVMCreateTargetMachine(t: TargetRef, triple: [*:0]const u8, cpu: [*:0]const u8, features: [*:0]const u8, level: c_int, reloc: c_int, code_model: c_int) ?TargetMachineRef;
extern fn LLVMDisposeTargetMachine(t: TargetMachineRef) void;
extern fn LLVMCreateTargetDataLayout(tm: TargetMachineRef) ?TargetDataRef;
extern fn LLVMCopyStringRepOfTargetData(td: TargetDataRef) [*:0]u8;
extern fn LLVMDisposeTargetData(td: TargetDataRef) void;
extern fn LLVMSetDataLayout(m: ModuleRef, data_layout_str: [*:0]const u8) void;
extern fn LLVMVerifyModule(m: ModuleRef, action: c_int, out_message: *?[*:0]u8) c_int;
extern fn LLVMCreatePassBuilderOptions() PassBuilderOptionsRef;
extern fn LLVMDisposePassBuilderOptions(options: PassBuilderOptionsRef) void;
extern fn LLVMRunPasses(m: ModuleRef, passes: [*:0]const u8, tm: TargetMachineRef, options: PassBuilderOptionsRef) ?ErrorRef;
extern fn LLVMTargetMachineEmitToFile(t: TargetMachineRef, m: ModuleRef, filename: [*:0]const u8, codegen: c_int, error_message: *?[*:0]u8) c_int;
extern fn LLVMWriteBitcodeToFile(m: ModuleRef, filename: [*:0]const u8) c_int;

extern fn LLVMInitializeX86Target() void;
extern fn LLVMInitializeX86TargetInfo() void;
extern fn LLVMInitializeX86TargetMC() void;
extern fn LLVMInitializeX86AsmPrinter() void;
extern fn LLVMInitializeX86AsmParser() void;
extern fn LLVMInitializeAArch64Target() void;
extern fn LLVMInitializeAArch64TargetInfo() void;
extern fn LLVMInitializeAArch64TargetMC() void;
extern fn LLVMInitializeAArch64AsmPrinter() void;
extern fn LLVMInitializeAArch64AsmParser() void;
extern fn LLVMInitializeARMTarget() void;
extern fn LLVMInitializeARMTargetInfo() void;
extern fn LLVMInitializeARMTargetMC() void;
extern fn LLVMInitializeARMAsmPrinter() void;
extern fn LLVMInitializeARMAsmParser() void;
extern fn LLVMInitializeRISCVTarget() void;
extern fn LLVMInitializeRISCVTargetInfo() void;
extern fn LLVMInitializeRISCVTargetMC() void;
extern fn LLVMInitializeRISCVAsmPrinter() void;
extern fn LLVMInitializeRISCVAsmParser() void;
extern fn LLVMInitializeWebAssemblyTarget() void;
extern fn LLVMInitializeWebAssemblyTargetInfo() void;
extern fn LLVMInitializeWebAssemblyTargetMC() void;
extern fn LLVMInitializeWebAssemblyAsmPrinter() void;
extern fn LLVMInitializeWebAssemblyAsmParser() void;

fn setErr(allocator: std.mem.Allocator, err_out: *[]const u8, comptime fmt: []const u8, args: anytype) bool {
    err_out.* = std.fmt.allocPrint(allocator, fmt, args) catch "out of memory while formatting LLVM error";
    return false;
}

const EmitKind = enum { object, bitcode };

pub fn emitObject(
    allocator: std.mem.Allocator,
    ir: []const u8,
    obj_path: []const u8,
    target_triple: ?[]const u8,
    opt_level: c_int,
    passes: []const u8,
    err_out: *[]const u8,
) bool {
    return emitWithKind(allocator, ir, obj_path, target_triple, opt_level, passes, .object, err_out);
}

pub fn emitBitcode(
    allocator: std.mem.Allocator,
    ir: []const u8,
    bc_path: []const u8,
    target_triple: ?[]const u8,
    opt_level: c_int,
    passes: []const u8,
    err_out: *[]const u8,
) bool {
    return emitWithKind(allocator, ir, bc_path, target_triple, opt_level, passes, .bitcode, err_out);
}

fn emitWithKind(
    allocator: std.mem.Allocator,
    ir: []const u8,
    out_path: []const u8,
    target_triple: ?[]const u8,
    opt_level: c_int,
    passes: []const u8,
    kind: EmitKind,
    err_out: *[]const u8,
) bool {
    const default_triple: [*:0]const u8 = switch (builtin.os.tag) {
        .windows => "x86_64-pc-windows-gnu",
        .linux => "x86_64-unknown-linux-gnu",
        else => "x86_64-pc-windows-gnu",
    };
    var triple_owned: ?[:0]u8 = null;
    defer if (triple_owned) |t| allocator.free(t);
    const triple: [*:0]const u8 = if (target_triple) |tt| blk: {
        triple_owned = allocator.allocSentinel(u8, tt.len, 0) catch {
            err_out.* = "out of memory";
            return false;
        };
        @memcpy(triple_owned.?[0..tt.len], tt);
        break :blk triple_owned.?.ptr;
    } else default_triple;
    const passes_owned = allocator.allocSentinel(u8, passes.len, 0) catch {
        err_out.* = "out of memory";
        return false;
    };
    defer allocator.free(passes_owned);
    @memcpy(passes_owned[0..passes.len], passes);

    LLVMInitializeX86Target();
    LLVMInitializeX86TargetInfo();
    LLVMInitializeX86TargetMC();
    LLVMInitializeX86AsmPrinter();
    LLVMInitializeX86AsmParser();
    LLVMInitializeAArch64Target();
    LLVMInitializeAArch64TargetInfo();
    LLVMInitializeAArch64TargetMC();
    LLVMInitializeAArch64AsmPrinter();
    LLVMInitializeAArch64AsmParser();
    LLVMInitializeARMTarget();
    LLVMInitializeARMTargetInfo();
    LLVMInitializeARMTargetMC();
    LLVMInitializeARMAsmPrinter();
    LLVMInitializeARMAsmParser();
    LLVMInitializeRISCVTarget();
    LLVMInitializeRISCVTargetInfo();
    LLVMInitializeRISCVTargetMC();
    LLVMInitializeRISCVAsmPrinter();
    LLVMInitializeRISCVAsmParser();
    LLVMInitializeWebAssemblyTarget();
    LLVMInitializeWebAssemblyTargetInfo();
    LLVMInitializeWebAssemblyTargetMC();
    LLVMInitializeWebAssemblyAsmPrinter();
    LLVMInitializeWebAssemblyAsmParser();

    const ctx = LLVMContextCreate();
    defer LLVMContextDispose(ctx);

    var target: TargetRef = undefined;
    var target_err: ?[*:0]u8 = null;
    if (LLVMGetTargetFromTriple(triple, &target, &target_err) != 0) {
        const text: []const u8 = if (target_err) |m| std.mem.span(m) else "unknown target error";
        const ok = setErr(allocator, err_out, "LLVM target error: {s}", .{text});
        LLVMDisposeMessage(target_err);
        return ok;
    }

    const triple_slice = std.mem.span(triple);
    const is_riscv = std.mem.startsWith(u8, triple_slice, "riscv64");
    const is_arm = std.mem.startsWith(u8, triple_slice, "arm-");
    const cpu: [*:0]const u8 = if (is_riscv) "generic-rv64" else if (is_arm) "generic" else "";
    const features: [*:0]const u8 = if (is_riscv) "+m,+a,+f,+d,+c" else if (is_arm) "+vfp3,+d16,+thumb2,+neon" else "";
    const tm = LLVMCreateTargetMachine(target, triple, cpu, features, opt_level, 0, 0) orelse {
        return setErr(allocator, err_out, "failed to create LLVM target machine", .{});
    };
    defer LLVMDisposeTargetMachine(tm);

    const mem = LLVMCreateMemoryBufferWithMemoryRangeCopy(ir.ptr, ir.len, "klang");
    var mod: ModuleRef = undefined;
    var parse_msg: ?[*:0]u8 = null;
    if (LLVMParseIRInContext2(ctx, mem, &mod, &parse_msg) != 0) {
        const text: []const u8 = if (parse_msg) |m| std.mem.span(m) else "unknown parse error";
        const ok = setErr(allocator, err_out, "LLVM IR parse error: {s}", .{text});
        LLVMDisposeMessage(parse_msg);
        return ok;
    }
    defer LLVMDisposeModule(mod);

    LLVMSetTarget(mod, triple);
    if (LLVMCreateTargetDataLayout(tm)) |td| {
        const dl = LLVMCopyStringRepOfTargetData(td);
        LLVMSetDataLayout(mod, dl);
        LLVMDisposeMessage(dl);
        LLVMDisposeTargetData(td);
    }

    var verify_msg: ?[*:0]u8 = null;
    if (LLVMVerifyModule(mod, 1, &verify_msg) != 0) {
        const text: []const u8 = if (verify_msg) |m| std.mem.span(m) else "unknown verification error";
        const ok = setErr(allocator, err_out, "LLVM verification failed: {s}", .{text});
        LLVMDisposeMessage(verify_msg);
        return ok;
    }
    LLVMDisposeMessage(verify_msg);

    const opts = LLVMCreatePassBuilderOptions();
    defer LLVMDisposePassBuilderOptions(opts);
    if (LLVMRunPasses(mod, passes_owned.ptr, tm, opts)) |pass_err| {
        const em = LLVMGetErrorMessage(pass_err);
        const text = std.mem.span(em);
        const ok = setErr(allocator, err_out, "LLVM optimization failed: {s}", .{text});
        LLVMDisposeErrorMessage(em);
        return ok;
    }

    const out_z = allocator.allocSentinel(u8, out_path.len, 0) catch {
        err_out.* = "out of memory";
        return false;
    };
    defer allocator.free(out_z);
    @memcpy(out_z[0..out_path.len], out_path);

    if (kind == .bitcode) {
        if (LLVMWriteBitcodeToFile(mod, out_z.ptr) != 0) {
            return setErr(allocator, err_out, "LLVM bitcode write failed", .{});
        }
        return true;
    }

    var emit_msg: ?[*:0]u8 = null;
    if (LLVMTargetMachineEmitToFile(tm, mod, out_z.ptr, 1, &emit_msg) != 0) {
        const text: []const u8 = if (emit_msg) |m| std.mem.span(m) else "unknown codegen error";
        const ok = setErr(allocator, err_out, "LLVM codegen failed: {s}", .{text});
        LLVMDisposeMessage(emit_msg);
        return ok;
    }
    LLVMDisposeMessage(emit_msg);
    return true;
}
