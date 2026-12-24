const std = @import("std");
const ast = @import("ast.zig");
const mod = @import("mod.zig");

pub const SourceFile = struct {
    name: []const u8,
    source: []const u8,
    module_id: u32 = 0,
    rel_path: ?[]const u8 = null,
};

pub const ModuleSpec = struct {
    path: []const u8,
    version: []const u8 = "",
    requires: []const mod.Require = &.{},
};

const DeclKind = enum { struct_decl, enum_decl, union_decl, error_set, interface, function, thread_local };

const DeclInfo = struct {
    name: []const u8,
    mangled: []const u8,
    kind: DeclKind,
    file_id: u32,
    is_pub: bool,
};

const ImportEdge = struct {
    from: u32,
    to: u32,
    file_id: u32,
    loc: ast.Loc,
};

const ModuleEdge = struct {
    from: u32,
    to: u32,
    file_id: u32,
    loc: ast.Loc,
};

const FileInfo = struct {
    name: []const u8,
    file_id: u32,
    module_id: u32,
    rel_path: []const u8,
    import_key: []const u8,
};

const AliasTarget = struct {
    module: []const u8,
    version: []const u8,
};

const PubDecl = struct {
    file_rel: []const u8,
};

const ModuleInfo = struct {
    spec: ModuleSpec,
    alias_map: std.StringHashMapUnmanaged(AliasTarget) = .empty,
    default_versions: std.StringHashMapUnmanaged([]const u8) = .empty,
    pub_decls: std.StringHashMapUnmanaged(PubDecl) = .empty,
};

const FileImports = struct {
    aliases: std.StringHashMapUnmanaged(u32) = .empty,
};

const ImportResolution = struct {
    target_file_id: u32,
    target_module_id: u32,
};

const ImportLookup = union(enum) {
    ok: ImportResolution,
    err: []const u8,
};

fn moduleKey(arena: std.mem.Allocator, path: []const u8, version: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}@{s}", .{ path, version });
}

fn fileKey(arena: std.mem.Allocator, module_id: u32, import_path: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{d}:{s}", .{ module_id, import_path });
}

fn importKeyOf(rel_path: []const u8) []const u8 {
    if (std.mem.endsWith(u8, rel_path, ".klang")) return rel_path[0 .. rel_path.len - ".klang".len];
    return rel_path;
}

fn printDiag(stderr: anytype, files: []const SourceFile, file_id: u32, loc: ast.Loc, msg: []const u8) !void {
    const name = if (file_id < files.len) files[file_id].name else "module";
    try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ name, loc.line, loc.col, msg });
}

fn resolveImport(
    arena: std.mem.Allocator,
    module_infos: []const ModuleInfo,
    module_lookup: *const std.StringHashMapUnmanaged(u32),
    file_lookup: *const std.StringHashMapUnmanaged(u32),
    file_infos: []const FileInfo,
    from_info: FileInfo,
    imp: ast.ImportDecl,
) !ImportLookup {
    const from_mod = &module_infos[from_info.module_id];
    var target_mod_id = from_info.module_id;
    if (!imp.is_self) {
        if (from_mod.alias_map.get(imp.module)) |target| {
            const key = try moduleKey(arena, target.module, target.version);
            target_mod_id = module_lookup.get(key) orelse {
                return .{ .err = try std.fmt.allocPrint(arena, "module '{s}@{s}' is not available", .{ target.module, target.version }) };
            };
        } else if (from_mod.default_versions.get(imp.module)) |ver| {
            const key = try moduleKey(arena, imp.module, ver);
            target_mod_id = module_lookup.get(key) orelse {
                return .{ .err = try std.fmt.allocPrint(arena, "module '{s}@{s}' is not available", .{ imp.module, ver }) };
            };
        } else {
            var required = false;
            for (from_mod.spec.requires) |req| {
                if (std.mem.eql(u8, req.module, imp.module)) required = true;
            }
            if (required) {
                return .{ .err = try std.fmt.allocPrint(arena, "module '{s}' has no default version; import it via its alias", .{imp.module}) };
            }
            return .{ .err = try std.fmt.allocPrint(arena, "unknown module '{s}'", .{imp.module}) };
        }
    }
    const key = try fileKey(arena, target_mod_id, imp.file);
    const target_file_id = file_lookup.get(key) orelse {
        const target_path = module_infos[target_mod_id].spec.path;
        if (target_mod_id != from_info.module_id) {
            const legacy_key = try std.fmt.allocPrint(arena, "src/{s}", .{imp.file});
            for (file_infos) |fi| {
                if (fi.module_id == target_mod_id and std.mem.eql(u8, fi.import_key, legacy_key)) {
                    return .{ .err = try std.fmt.allocPrint(arena, "file '{s}.klang' not found in module '{s}'; dependency cache uses the removed 'src/' layout, re-fetch it with 'klang get' or move files to the version root", .{ imp.file, target_path }) };
                }
            }
        }
        return .{ .err = try std.fmt.allocPrint(arena, "file '{s}.klang' not found in module '{s}'", .{ imp.file, target_path }) };
    };
    if (target_file_id == from_info.file_id) {
        return .{ .err = try std.fmt.allocPrint(arena, "file '{s}' cannot import itself", .{from_info.rel_path}) };
    }
    return .{ .ok = .{ .target_file_id = target_file_id, .target_module_id = target_mod_id } };
}

fn registerDecl(
    arena: std.mem.Allocator,
    stderr: anytype,
    files: []const SourceFile,
    file_decls: []std.StringHashMapUnmanaged(DeclInfo),
    module_infos: []ModuleInfo,
    file_infos: []const FileInfo,
    keep_raw: bool,
    file_id: u32,
    orig: []const u8,
    loc: ast.Loc,
    kind: DeclKind,
    is_pub: bool,
) !?[]const u8 {
    if (file_decls[file_id].contains(orig)) {
        const label: []const u8 = switch (kind) {
            .function => "function",
            .thread_local => "thread_local",
            else => "type",
        };
        const msg = try std.fmt.allocPrint(arena, "duplicate {s} '{s}'", .{ label, orig });
        try printDiag(stderr, files, file_id, loc, msg);
        return null;
    }
    const mangled: []const u8 = if (keep_raw)
        orig
    else if (std.mem.eql(u8, orig, "main"))
        orig
    else
        try std.fmt.allocPrint(arena, "__f{d}${s}", .{ file_id, orig });
    const info: DeclInfo = .{
        .name = orig,
        .mangled = mangled,
        .kind = kind,
        .file_id = file_id,
        .is_pub = is_pub,
    };
    try file_decls[file_id].put(arena, orig, info);
    if (is_pub) {
        const mod_info = &module_infos[file_infos[file_id].module_id];
        if (!mod_info.pub_decls.contains(orig)) {
            try mod_info.pub_decls.put(arena, orig, .{ .file_rel = file_infos[file_id].rel_path });
        }
    }
    return mangled;
}

pub fn prepare(
    arena: std.mem.Allocator,
    stderr: anytype,
    modules: []const ModuleSpec,
    files: []const SourceFile,
    programs: []ast.Program,
) !?ast.Program {
    if (files.len == 0) return ast.Program{};
    var file_lookup: std.StringHashMapUnmanaged(u32) = .empty;
    var file_infos = try arena.alloc(FileInfo, files.len);
    for (files, 0..) |file, i| {
        const module_id: u32 = if (file.module_id < modules.len) file.module_id else 0;
        const rel_path = file.rel_path orelse file.name;
        const import_key = importKeyOf(rel_path);
        file_infos[i] = .{
            .name = file.name,
            .file_id = @intCast(i),
            .module_id = module_id,
            .rel_path = rel_path,
            .import_key = import_key,
        };
        try file_lookup.put(arena, try fileKey(arena, module_id, import_key), @intCast(i));
    }

    const module_infos = try arena.alloc(ModuleInfo, modules.len);
    for (modules, 0..) |spec, mi| {
        var info: ModuleInfo = .{ .spec = spec };
        for (spec.requires) |req| {
            if (req.alias) |a| {
                try info.alias_map.put(arena, a, .{ .module = req.module, .version = req.version });
            } else if (!info.default_versions.contains(req.module)) {
                try info.default_versions.put(arena, req.module, req.version);
            }
        }
        module_infos[mi] = info;
    }
    var module_lookup: std.StringHashMapUnmanaged(u32) = .empty;
    for (modules, 0..) |spec, mi| {
        try module_lookup.put(arena, try moduleKey(arena, spec.path, spec.version), @intCast(mi));
    }

    const keep_raw = files.len == 1;
    const file_decls = try arena.alloc(std.StringHashMapUnmanaged(DeclInfo), files.len);
    for (file_decls) |*fd| fd.* = .empty;

    for (programs, 0..) |*program, i| {
        const fid: u32 = @intCast(i);
        const structs = @constCast(program.structs);
        for (structs) |*sd| {
            const orig = sd.name;
            sd.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, sd.loc, .struct_decl, sd.is_pub)) orelse return null;
        }
        const enums = @constCast(program.enums);
        for (enums) |*ed| {
            const orig = ed.name;
            ed.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, ed.loc, .enum_decl, ed.is_pub)) orelse return null;
        }
        const unions = @constCast(program.unions);
        for (unions) |*ud| {
            const orig = ud.name;
            ud.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, ud.loc, .union_decl, ud.is_pub)) orelse return null;
        }
        const error_sets = @constCast(program.error_sets);
        for (error_sets) |*es| {
            const orig = es.name;
            es.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, es.loc, .error_set, es.is_pub)) orelse return null;
        }
        const interfaces = @constCast(program.interfaces);
        for (interfaces) |*id| {
            const orig = id.name;
            id.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, id.loc, .interface, id.is_pub)) orelse return null;
        }
        const thread_locals = @constCast(program.thread_locals);
        for (thread_locals) |*tl| {
            const orig = tl.name;
            tl.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, tl.loc, .thread_local, tl.is_pub)) orelse return null;
        }
        const funcs = @constCast(program.funcs);
        for (funcs) |*func| {
            if (func.static_owner != null) continue;
            if (func.is_extern) {
                const extern_method_like = func.is_method or (func.params.len > 0 and std.mem.eql(u8, func.params[0].name, "self"));
                if (func.is_pub and !extern_method_like) {
                    if (file_decls[fid].contains(func.name)) {
                        const msg = try std.fmt.allocPrint(arena, "duplicate function '{s}'", .{func.name});
                        try printDiag(stderr, files, fid, func.loc, msg);
                        return null;
                    }
                    const info: DeclInfo = .{
                        .name = func.name,
                        .mangled = func.name,
                        .kind = .function,
                        .file_id = fid,
                        .is_pub = true,
                    };
                    try file_decls[fid].put(arena, func.name, info);
                    const mod_info = &module_infos[file_infos[fid].module_id];
                    if (!mod_info.pub_decls.contains(func.name)) {
                        try mod_info.pub_decls.put(arena, func.name, .{ .file_rel = file_infos[fid].rel_path });
                    }
                }
                continue;
            }
            const method_like = func.is_method or (func.params.len > 0 and std.mem.eql(u8, func.params[0].name, "self"));
            if (method_like) continue;
            const orig = func.name;
            func.name = (try registerDecl(arena, stderr, files, file_decls, module_infos, file_infos, keep_raw, fid, orig, func.loc, .function, func.is_pub)) orelse return null;
        }
    }

    var file_imports = try arena.alloc(FileImports, files.len);
    for (file_imports) |*fi| fi.* = .{};
    var edges: std.ArrayList(ImportEdge) = .empty;
    var mod_edges: std.ArrayList(ModuleEdge) = .empty;
    for (programs, 0..) |program, i| {
        const fi = file_infos[i];
        for (program.imports) |imp| {
            if (file_imports[i].aliases.contains(imp.alias)) {
                const msg = try std.fmt.allocPrint(arena, "import alias '{s}' is already used", .{imp.alias});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            if (module_infos[fi.module_id].pub_decls.get(imp.alias)) |pd| {
                const msg = try std.fmt.allocPrint(arena, "import alias '{s}' conflicts with pub declaration in {s}", .{ imp.alias, pd.file_rel });
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            const lookup = try resolveImport(arena, module_infos, &module_lookup, &file_lookup, file_infos, fi, imp);
            const res = switch (lookup) {
                .ok => |r| r,
                .err => |msg| {
                    try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                    return null;
                },
            };
            try file_imports[i].aliases.put(arena, imp.alias, res.target_file_id);
            if (res.target_module_id == fi.module_id) {
                try edges.append(arena, .{
                    .from = @intCast(i),
                    .to = res.target_file_id,
                    .file_id = @intCast(i),
                    .loc = imp.loc,
                });
            } else {
                try mod_edges.append(arena, .{
                    .from = fi.module_id,
                    .to = res.target_module_id,
                    .file_id = @intCast(i),
                    .loc = imp.loc,
                });
            }
        }
    }

    const state = try arena.alloc(u8, files.len);
    @memset(state, 0);
    var path: std.ArrayList(u32) = .empty;
    for (files, 0..) |_, fi| {
        if (state[fi] == 0) {
            if (!try checkFileCycle(arena, stderr, files, file_infos, edges.items, state, &path, @intCast(fi))) return null;
        }
    }

    const mstate = try arena.alloc(u8, modules.len);
    @memset(mstate, 0);
    var mpath: std.ArrayList(u32) = .empty;
    for (modules, 0..) |_, mi| {
        if (mstate[mi] == 0) {
            if (!try checkModuleCycle(arena, stderr, files, module_infos, mod_edges.items, mstate, &mpath, @intCast(mi))) return null;
        }
    }

    for (programs, 0..) |*program, i| {
        var rw = Rewriter{
            .arena = arena,
            .stderr = stderr,
            .files = files,
            .file_infos = file_infos,
            .file_decls = file_decls,
            .file_imports = file_imports,
            .module_aliases = &module_infos[file_infos[i].module_id].alias_map,
            .file_idx = i,
        };
        rw.rewriteProgram(program) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }

    var structs: std.ArrayList(ast.StructDecl) = .empty;
    var enums: std.ArrayList(ast.EnumDecl) = .empty;
    var unions: std.ArrayList(ast.UnionDecl) = .empty;
    var error_sets: std.ArrayList(ast.ErrorSetDecl) = .empty;
    var interfaces: std.ArrayList(ast.InterfaceDecl) = .empty;
    var funcs: std.ArrayList(ast.Func) = .empty;
    var thread_locals: std.ArrayList(ast.ThreadLocalDecl) = .empty;
    var tests: std.ArrayList(ast.TestDecl) = .empty;
    for (programs) |program| {
        try structs.appendSlice(arena, program.structs);
        try enums.appendSlice(arena, program.enums);
        try unions.appendSlice(arena, program.unions);
        try error_sets.appendSlice(arena, program.error_sets);
        try interfaces.appendSlice(arena, program.interfaces);
        try funcs.appendSlice(arena, program.funcs);
        try thread_locals.appendSlice(arena, program.thread_locals);
        try tests.appendSlice(arena, program.tests);
    }
    return .{
        .structs = try structs.toOwnedSlice(arena),
        .enums = try enums.toOwnedSlice(arena),
        .unions = try unions.toOwnedSlice(arena),
        .error_sets = try error_sets.toOwnedSlice(arena),
        .interfaces = try interfaces.toOwnedSlice(arena),
        .funcs = try funcs.toOwnedSlice(arena),
        .thread_locals = try thread_locals.toOwnedSlice(arena),
        .tests = try tests.toOwnedSlice(arena),
    };
}

fn checkFileCycle(
    arena: std.mem.Allocator,
    stderr: anytype,
    files: []const SourceFile,
    file_infos: []const FileInfo,
    edges: []const ImportEdge,
    state: []u8,
    path: *std.ArrayList(u32),
    file_id: u32,
) !bool {
    state[file_id] = 1;
    try path.append(arena, file_id);
    for (edges) |edge| {
        if (edge.from != file_id) continue;
        if (state[edge.to] == 0) {
            if (!try checkFileCycle(arena, stderr, files, file_infos, edges, state, path, edge.to)) return false;
        } else if (state[edge.to] == 1) {
            var buf: std.ArrayList(u8) = .empty;
            var start_idx: usize = 0;
            for (path.items, 0..) |p, idx| {
                if (p == edge.to) {
                    start_idx = idx;
                    break;
                }
            }
            for (path.items[start_idx..], 0..) |p, idx| {
                if (idx > 0) try buf.appendSlice(arena, " -> ");
                try buf.appendSlice(arena, file_infos[p].rel_path);
            }
            try buf.appendSlice(arena, " -> ");
            try buf.appendSlice(arena, file_infos[edge.to].rel_path);
            const msg = try std.fmt.allocPrint(arena, "circular import dependency: {s}", .{buf.items});
            try printDiag(stderr, files, edge.file_id, edge.loc, msg);
            return false;
        }
    }
    _ = path.pop();
    state[file_id] = 2;
    return true;
}

fn moduleCycleLabel(arena: std.mem.Allocator, module_infos: []const ModuleInfo, module_id: u32) ![]const u8 {
    const path = module_infos[module_id].spec.path;
    var same_path: usize = 0;
    for (module_infos) |mi| {
        if (std.mem.eql(u8, mi.spec.path, path)) same_path += 1;
    }
    if (same_path > 1) {
        return std.fmt.allocPrint(arena, "{s}@{s}", .{ path, module_infos[module_id].spec.version });
    }
    return path;
}

fn checkModuleCycle(
    arena: std.mem.Allocator,
    stderr: anytype,
    files: []const SourceFile,
    module_infos: []const ModuleInfo,
    edges: []const ModuleEdge,
    state: []u8,
    path: *std.ArrayList(u32),
    module_id: u32,
) !bool {
    state[module_id] = 1;
    try path.append(arena, module_id);
    for (edges) |edge| {
        if (edge.from != module_id) continue;
        if (state[edge.to] == 0) {
            if (!try checkModuleCycle(arena, stderr, files, module_infos, edges, state, path, edge.to)) return false;
        } else if (state[edge.to] == 1) {
            var buf: std.ArrayList(u8) = .empty;
            var start_idx: usize = 0;
            for (path.items, 0..) |p, idx| {
                if (p == edge.to) {
                    start_idx = idx;
                    break;
                }
            }
            for (path.items[start_idx..], 0..) |p, idx| {
                if (idx > 0) try buf.appendSlice(arena, " -> ");
                try buf.appendSlice(arena, try moduleCycleLabel(arena, module_infos, p));
            }
            try buf.appendSlice(arena, " -> ");
            try buf.appendSlice(arena, try moduleCycleLabel(arena, module_infos, edge.to));
            const msg = try std.fmt.allocPrint(arena, "circular module dependency: {s}", .{buf.items});
            try printDiag(stderr, files, edge.file_id, edge.loc, msg);
            return false;
        }
    }
    _ = path.pop();
    state[module_id] = 2;
    return true;
}

const ScopeStack = struct {
    allocator: std.mem.Allocator,
    scopes: std.ArrayList(std.StringHashMapUnmanaged(void)) = .empty,

    fn push(self: *ScopeStack) !void {
        try self.scopes.append(self.allocator, .empty);
    }

    fn pop(self: *ScopeStack) void {
        var scope = self.scopes.pop().?;
        scope.deinit(self.allocator);
    }

    fn define(self: *ScopeStack, name: []const u8) !void {
        const last = &self.scopes.items[self.scopes.items.len - 1];
        try last.put(self.allocator, name, {});
    }

    fn isLocal(self: *const ScopeStack, name: []const u8) bool {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].contains(name)) return true;
        }
        return false;
    }
};

const Rewriter = struct {
    arena: std.mem.Allocator,
    stderr: *std.Io.Writer,
    files: []const SourceFile,
    file_infos: []const FileInfo,
    file_decls: []const std.StringHashMapUnmanaged(DeclInfo),
    file_imports: []const FileImports,
    module_aliases: *const std.StringHashMapUnmanaged(AliasTarget),
    file_idx: usize,
    scopes: ScopeStack = .{ .allocator = undefined },

    fn initScopes(self: *Rewriter) void {
        self.scopes = .{ .allocator = self.arena };
    }

    fn fail(self: *Rewriter, loc: ast.Loc, comptime fmt: []const u8, args: anytype) anyerror {
        const msg = std.fmt.allocPrint(self.arena, fmt, args) catch return error.OutOfMemory;
        printDiag(self.stderr, self.files, @intCast(self.file_idx), loc, msg) catch return error.OutOfMemory;
        return error.PackageError;
    }

    fn ownDecl(self: *const Rewriter, name: []const u8) ?DeclInfo {
        return self.file_decls[self.file_idx].get(name);
    }

    fn imports(self: *const Rewriter) *const FileImports {
        return &self.file_imports[self.file_idx];
    }

    fn checkQualifiedVisible(self: *Rewriter, d: DeclInfo, loc: ast.Loc, kind_label: []const u8) anyerror!void {
        if (!d.is_pub and d.file_id != @as(u32, @intCast(self.file_idx))) {
            return self.fail(loc, "{s} '{s}' is private to its file", .{ kind_label, d.name });
        }
    }

    fn lookupImportDecl(self: *const Rewriter, alias: []const u8, name: []const u8) ?DeclInfo {
        const target_file_id = self.imports().aliases.get(alias) orelse return null;
        return self.file_decls[target_file_id].get(name);
    }

    fn moduleAliasMemberError(self: *Rewriter, alias: []const u8, loc: ast.Loc) anyerror {
        return self.fail(loc, "module alias '{s}' cannot access members directly; import a file with 'from {s} import <file> as <alias>'", .{ alias, alias });
    }

    fn resolveTypeNameString(self: *Rewriter, name: []const u8, loc: ast.Loc) anyerror![]const u8 {
        if (std.mem.indexOfScalar(u8, name, '.') == null) {
            if (self.ownDecl(name)) |d| return d.mangled;
            return name;
        }
        const segs = try self.splitDotted(name);
        if (segs.len == 0) return name;
        if (!self.imports().aliases.contains(segs[0])) {
            if (self.ownDecl(segs[0]) == null and self.module_aliases.contains(segs[0])) {
                return self.moduleAliasMemberError(segs[0], loc);
            }
            return name;
        }
        if (segs.len != 2) return self.fail(loc, "unknown type '{s}'", .{name});
        const d = self.lookupImportDecl(segs[0], segs[1]) orelse return self.fail(loc, "unknown type '{s}'", .{name});
        try self.checkQualifiedVisible(d, loc, "type");
        return d.mangled;
    }

    fn resolveConstraint(self: *Rewriter, name: []const u8, loc: ast.Loc) anyerror![]const u8 {
        if (std.mem.indexOfScalar(u8, name, '.') == null) {
            if (self.ownDecl(name)) |d| return d.mangled;
            return name;
        }
        const segs = try self.splitDotted(name);
        if (segs.len == 0) return name;
        if (!self.imports().aliases.contains(segs[0])) {
            if (self.ownDecl(segs[0]) == null and self.module_aliases.contains(segs[0])) {
                return self.moduleAliasMemberError(segs[0], loc);
            }
            return name;
        }
        if (segs.len != 2) return self.fail(loc, "unknown interface '{s}' in where constraint", .{name});
        const d = self.lookupImportDecl(segs[0], segs[1]) orelse return self.fail(loc, "unknown interface '{s}' in where constraint", .{name});
        try self.checkQualifiedVisible(d, loc, "interface");
        return d.mangled;
    }

    fn splitDotted(self: *Rewriter, name: []const u8) ![]const []const u8 {
        var list: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, name, '.');
        while (it.next()) |seg| {
            if (seg.len == 0) continue;
            try list.append(self.arena, seg);
        }
        return list.toOwnedSlice(self.arena);
    }

    fn pathSegments(self: *Rewriter, expr: *const ast.Expr) anyerror!?[]const []const u8 {
        switch (expr.kind) {
            .ident => |name| {
                const arr = try self.arena.alloc([]const u8, 1);
                arr[0] = name;
                return arr;
            },
            .field => |f| {
                const base = try self.pathSegments(f.base) orelse return null;
                const arr = try self.arena.alloc([]const u8, base.len + 1);
                @memcpy(arr[0..base.len], base);
                arr[base.len] = f.name;
                return arr;
            },
            else => return null,
        }
    }

    fn rewriteProgram(self: *Rewriter, program: *ast.Program) anyerror!void {
        const structs = @constCast(program.structs);
        for (structs) |*sd| {
            const fields = @constCast(sd.fields);
            for (fields) |*fd| {
                try self.rewriteType(&fd.ty);
            }
        }
        const unions = @constCast(program.unions);
        for (unions) |*ud| {
            const fields = @constCast(ud.fields);
            for (fields) |*fd| {
                if (fd.ty) |*ft| try self.rewriteType(ft);
            }
        }
        const interfaces = @constCast(program.interfaces);
        for (interfaces) |*id| {
            const methods = @constCast(id.methods);
            for (methods) |*m| {
                const params = @constCast(m.params);
                for (params) |*p| {
                    try self.rewriteType(&p.ty);
                }
                try self.rewriteType(&m.return_type);
            }
        }
        const thread_locals = @constCast(program.thread_locals);
        for (thread_locals) |*tl| {
            self.initScopes();
            try self.rewriteType(&tl.ty);
            try self.rewriteExpr(tl.init);
        }
        const funcs = @constCast(program.funcs);
        for (funcs) |*func| {
            if (func.static_owner) |owner| {
                func.static_owner = try self.resolveTypeNameString(owner, func.loc);
            }
            self.initScopes();
            try self.scopes.push();
            const params = @constCast(func.params);
            for (params) |*p| {
                try self.rewriteType(&p.ty);
                if (p.constraint) |c| {
                    p.constraint = try self.resolveConstraint(c, p.loc);
                }
                for (p.constraint_args) |arg| {
                    try self.rewriteType(@constCast(arg));
                }
                try self.scopes.define(p.name);
            }
            try self.rewriteType(&func.return_type);
            try self.rewriteBlock(func.body);
            self.scopes.pop();
        }
        const tests = @constCast(program.tests);
        for (tests) |*td| {
            self.initScopes();
            try self.scopes.push();
            if (td.has_t) {
                try self.scopes.define("t");
            }
            try self.rewriteBlock(td.body);
            self.scopes.pop();
        }
    }

    fn rewriteType(self: *Rewriter, te: *ast.TypeExpr) anyerror!void {
        switch (te.*) {
            .named => |*n| {
                n.name = try self.resolveTypeNameString(n.name, n.loc);
            },
            .type_kw => {},
            .union_enum => |*u| {
                for (u.variants) |*v| {
                    if (v.ty) |vt| try self.rewriteType(@constCast(vt));
                }
            },
            .inline_enum => {},
            .inline_union => |*u| {
                const fields = @constCast(u.fields);
                for (fields) |*f| {
                    if (f.ty) |*ft| try self.rewriteType(ft);
                }
            },
            .empty_struct => {},
            .slice => |*s| try self.rewriteType(@constCast(s.elem)),
            .array => |*a| {
                try self.rewriteExpr(@constCast(a.len_expr));
                try self.rewriteType(@constCast(a.elem));
            },
            .pointer => |*p| try self.rewriteType(@constCast(p.elem)),
            .error_set => {},
            .error_union => |*eu| {
                try self.rewriteType(@constCast(eu.lhs));
                try self.rewriteType(@constCast(eu.rhs));
            },
            .generic => |*g| {
                g.name = try self.resolveTypeNameString(g.name, g.loc);
                for (g.args) |arg| try self.rewriteType(@constCast(arg));
            },
            .fn_type => |*ft| {
                for (ft.params) |param| try self.rewriteType(@constCast(param));
                try self.rewriteType(@constCast(ft.ret));
            },
            .tuple => |*tp| {
                for (tp.elems) |elem| try self.rewriteType(@constCast(elem));
            },
            .comptime_expr => |e| try self.rewriteExpr(@constCast(e)),
        }
    }

    fn rewriteBlock(self: *Rewriter, block: *const ast.Block) anyerror!void {
        try self.scopes.push();
        defer self.scopes.pop();
        const stmts = @constCast(block.stmts);
        for (stmts) |*st| {
            try self.rewriteStmt(st);
        }
    }

    fn rewriteStmt(self: *Rewriter, st: *ast.Stmt) anyerror!void {
        switch (st.kind) {
            .var_decl => {
                const vd = &st.kind.var_decl;
                try self.rewriteExpr(@constCast(vd.init));
                if (vd.ty) |*te| try self.rewriteType(te);
                try self.scopes.define(vd.name);
            },
            .return_stmt => {
                const maybe = &st.kind.return_stmt;
                if (maybe.*) |e| try self.rewriteExpr(@constCast(e));
            },
            .if_stmt => {
                const is = &st.kind.if_stmt;
                try self.rewriteExpr(@constCast(is.cond));
                try self.rewriteBlock(is.then_block);
                if (is.else_branch) |*eb| {
                    switch (eb.*) {
                        .block => |b| try self.rewriteBlock(b),
                        .if_stmt => |nested| try self.rewriteStmt(@constCast(nested)),
                    }
                }
            },
            .while_stmt => {
                const ws = &st.kind.while_stmt;
                try self.rewriteExpr(@constCast(ws.cond));
                try self.rewriteBlock(ws.body);
            },
            .for_stmt => {
                const fs = &st.kind.for_stmt;
                try self.rewriteExpr(@constCast(fs.iterable));
                if (fs.item_ty) |*te| try self.rewriteType(te);
                if (fs.index_ty) |*te| try self.rewriteType(te);
                try self.scopes.push();
                defer self.scopes.pop();
                try self.scopes.define(fs.item_name);
                if (fs.index_name) |idx_name| try self.scopes.define(idx_name);
                try self.rewriteBlock(fs.body);
            },
            .defer_stmt => try self.rewriteExpr(@constCast(st.kind.defer_stmt)),
            .block => try self.rewriteBlock(st.kind.block),
            .assign => {
                const as = &st.kind.assign;
                try self.rewriteExpr(@constCast(as.target));
                try self.rewriteExpr(@constCast(as.value));
            },
            .expr_stmt => try self.rewriteExpr(@constCast(st.kind.expr_stmt)),
            .break_stmt, .continue_stmt, .unreachable_stmt => {},
        }
    }

    fn rewriteProngBody(self: *Rewriter, body: *ast.ProngBody) anyerror!void {
        switch (body.*) {
            .expr => |e| try self.rewriteExpr(@constCast(e)),
            .block => |b| try self.rewriteBlock(b),
            .return_stmt => |maybe| {
                if (maybe) |e| try self.rewriteExpr(@constCast(e));
            },
            .unreachable_prong => {},
        }
    }

    fn rewriteExpr(self: *Rewriter, expr: *ast.Expr) anyerror!void {
        switch (expr.kind) {
            .int_lit, .float_lit, .bool_lit, .string_lit, .enum_lit, .undefined_lit, .comptime_const => {},
            .comptime_expr => |e| try self.rewriteExpr(@constCast(e)),
            .type_expr => |te| try self.rewriteType(@constCast(te)),
            .generic_type_value => {
                const g = &expr.kind.generic_type_value;
                g.name = try self.resolveTypeNameString(g.name, expr.loc);
            },
            .generic_composite => {
                const gc = &expr.kind.generic_composite;
                gc.name = try self.resolveTypeNameString(gc.name, expr.loc);
                for (gc.entries) |*entry| {
                    if (entry.value) |v| try self.rewriteExpr(@constCast(v));
                }
            },
            .ident => {
                const id = &expr.kind.ident;
                if (!self.scopes.isLocal(id.*)) {
                    if (self.ownDecl(id.*)) |d| {
                        id.* = d.mangled;
                    } else if (self.module_aliases.contains(id.*)) {
                        return self.moduleAliasMemberError(id.*, expr.loc);
                    }
                }
            },
            .composite => {
                const comp = &expr.kind.composite;
                if (comp.type_name) |tn| {
                    comp.type_name = try self.resolveTypeNameString(tn, expr.loc);
                }
                for (comp.entries) |*entry| {
                    if (entry.value) |v| try self.rewriteExpr(@constCast(v));
                }
            },
            .unary => try self.rewriteExpr(@constCast(expr.kind.unary.operand)),
            .binary => {
                const b = &expr.kind.binary;
                try self.rewriteExpr(@constCast(b.lhs));
                try self.rewriteExpr(@constCast(b.rhs));
            },
            .call => {
                const c = &expr.kind.call;
                for (c.args) |arg| try self.rewriteExpr(@constCast(arg));
                if (self.ownDecl(c.callee)) |d| {
                    if (d.kind == .function) c.callee = d.mangled;
                }
            },
            .method_call => {
                const mc = &expr.kind.method_call;
                if (try self.pathSegments(mc.receiver)) |segs| {
                    if (segs.len >= 1 and !self.scopes.isLocal(segs[0])) {
                        if (self.imports().aliases.contains(segs[0])) {
                            try self.rewriteQualifiedMethodCall(expr, segs, mc.name, mc.args);
                            return;
                        }
                        if (self.ownDecl(segs[0]) == null and self.module_aliases.contains(segs[0])) {
                            return self.moduleAliasMemberError(segs[0], expr.loc);
                        }
                    }
                }
                try self.rewriteExpr(@constCast(mc.receiver));
                for (mc.args) |arg| try self.rewriteExpr(@constCast(arg));
            },
            .field => {
                const f = &expr.kind.field;
                if (try self.pathSegments(expr)) |segs| {
                    if (segs.len >= 2 and !self.scopes.isLocal(segs[0]) and !self.imports().aliases.contains(segs[0])) {
                        if (self.ownDecl(segs[0]) == null and self.module_aliases.contains(segs[0])) {
                            return self.moduleAliasMemberError(segs[0], expr.loc);
                        }
                    }
                    if (segs.len >= 2 and !self.scopes.isLocal(segs[0]) and self.imports().aliases.contains(segs[0])) {
                        const target_file_id = self.imports().aliases.get(segs[0]).?;
                        if (segs.len == 2) {
                            const d = self.lookupImportDecl(segs[0], segs[1]) orelse {
                                return self.fail(expr.loc, "unknown declaration '{s}'", .{try self.joinSegs(segs)});
                            };
                            const kind_label: []const u8 = switch (d.kind) {
                                .function => "function",
                                .thread_local => "thread_local",
                                else => "type",
                            };
                            try self.checkQualifiedVisible(d, expr.loc, kind_label);
                            expr.kind = .{ .ident = d.mangled };
                            return;
                        }
                        if (segs.len == 3) {
                            const d = self.lookupImportDecl(segs[0], segs[1]) orelse {
                                return self.fail(expr.loc, "unknown declaration '{s}'", .{try self.joinSegs(segs[0..2])});
                            };
                            try self.checkQualifiedVisible(d, expr.loc, "type");
                            const base_expr = try self.arena.create(ast.Expr);
                            base_expr.* = .{ .loc = expr.loc, .kind = .{ .ident = d.mangled } };
                            expr.kind = .{ .field = .{ .base = base_expr, .name = segs[2] } };
                            return;
                        }
                        _ = target_file_id;
                        return self.fail(expr.loc, "unknown declaration '{s}'", .{try self.joinSegs(segs)});
                    }
                }
                try self.rewriteExpr(@constCast(f.base));
            },
            .index => {
                const ix = &expr.kind.index;
                try self.rewriteExpr(@constCast(ix.base));
                try self.rewriteExpr(@constCast(ix.index));
            },
            .range => {
                const r = &expr.kind.range;
                if (r.start) |s| try self.rewriteExpr(@constCast(s));
                if (r.end) |e| try self.rewriteExpr(@constCast(e));
            },
            .switch_expr => {
                const sw = &expr.kind.switch_expr;
                try self.rewriteExpr(@constCast(sw.scrutinee));
                const prongs = @constCast(sw.prongs);
                for (prongs) |*prong| {
                    try self.scopes.push();
                    if (prong.capture) |cap| try self.scopes.define(cap);
                    try self.rewriteProngBody(&prong.body);
                    self.scopes.pop();
                }
            },
            .func_lit => {
                const fl = &expr.kind.func_lit;
                for (@constCast(fl.params)) |*p| {
                    try self.rewriteType(&p.ty);
                }
                try self.rewriteType(&fl.return_type);
                try self.scopes.push();
                for (fl.params) |p| try self.scopes.define(p.name);
                try self.rewriteBlock(fl.body);
                self.scopes.pop();
            },
            .tuple_lit => {
                const tl = &expr.kind.tuple_lit;
                for (tl.elems) |el| try self.rewriteExpr(@constCast(el));
            },
        }
    }

    fn joinSegs(self: *Rewriter, segs: []const []const u8) ![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (segs, 0..) |seg, i| {
            if (i > 0) try buf.append(self.arena, '.');
            try buf.appendSlice(self.arena, seg);
        }
        return buf.toOwnedSlice(self.arena);
    }

    fn rewriteQualifiedMethodCall(
        self: *Rewriter,
        expr: *ast.Expr,
        segs: []const []const u8,
        method_name: []const u8,
        args: []const *ast.Expr,
    ) anyerror!void {
        if (segs.len == 1) {
            const d = self.lookupImportDecl(segs[0], method_name) orelse {
                const joined = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ segs[0], method_name });
                return self.fail(expr.loc, "unknown declaration '{s}'", .{joined});
            };
            if (d.kind != .function) {
                const joined = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ segs[0], method_name });
                return self.fail(expr.loc, "declaration '{s}' is not callable", .{joined});
            }
            try self.checkQualifiedVisible(d, expr.loc, "function");
            for (args) |arg| try self.rewriteExpr(@constCast(arg));
            expr.kind = .{ .call = .{ .callee = d.mangled, .args = args } };
            return;
        }
        if (segs.len == 2) {
            const d = self.lookupImportDecl(segs[0], segs[1]) orelse {
                const joined = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ segs[0], segs[1] });
                return self.fail(expr.loc, "unknown declaration '{s}'", .{joined});
            };
            if (d.kind == .struct_decl or d.kind == .enum_decl or d.kind == .union_decl or d.kind == .interface) {
                try self.checkQualifiedVisible(d, expr.loc, "type");
                expr.kind.method_call.receiver.kind = .{ .ident = d.mangled };
                for (args) |arg| try self.rewriteExpr(@constCast(arg));
                return;
            }
            return self.fail(expr.loc, "unknown declaration '{s}.{s}'", .{ try self.joinSegs(segs), method_name });
        }
        return self.fail(expr.loc, "unknown declaration '{s}.{s}'", .{ try self.joinSegs(segs), method_name });
    }
};
