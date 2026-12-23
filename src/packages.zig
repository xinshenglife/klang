const std = @import("std");
const ast = @import("ast.zig");
const mod = @import("mod.zig");

pub const SourceFile = struct {
    name: []const u8,
    source: []const u8,
    module_id: u32 = 0,
    rel_dir: ?[]const u8 = null,
};

pub const ModuleSpec = struct {
    path: []const u8,
    version: []const u8 = "",
    requires: []const mod.Require = &.{},
    aliases: []const mod.Alias = &.{},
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

const FileInfo = struct {
    name: []const u8,
    file_id: u32,
    pkg_id: u32,
    module_id: u32,
    stem: []const u8,
    dir: []const u8,
};

const Package = struct {
    id: u32,
    module_id: u32,
    dir: []const u8,
    full_path: []const u8,
    decls: std.StringHashMapUnmanaged(DeclInfo) = .empty,
    file_decls: std.StringHashMapUnmanaged(DeclInfo) = .empty,
};

const FileImports = struct {
    aliases: std.StringHashMapUnmanaged(u32) = .empty,
};

const AliasTarget = struct {
    module: []const u8,
    version: []const u8,
};

const ModuleInfo = struct {
    spec: ModuleSpec,
    alias_map: std.StringHashMapUnmanaged(AliasTarget) = .empty,
    default_versions: std.StringHashMapUnmanaged([]const u8) = .empty,
};

const ImportResolution = struct {
    module_id: u32,
    rel_dir: []const u8,
    namespace: []const u8,
    pkg_id: u32,
};

const ImportLookup = union(enum) {
    ok: ImportResolution,
    err: []const u8,
};

fn packageKey(arena: std.mem.Allocator, module_id: u32, dir: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{d}:{s}", .{ module_id, dir });
}

fn moduleKey(arena: std.mem.Allocator, path: []const u8, version: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}@{s}", .{ path, version });
}

fn lastSegment(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| return path[idx + 1 ..];
    return path;
}

fn packageLabel(pkg: *const Package) []const u8 {
    if (pkg.module_id == 0) return if (pkg.dir.len == 0) "." else pkg.dir;
    return pkg.full_path;
}

fn printDiag(stderr: anytype, files: []const SourceFile, file_id: u32, loc: ast.Loc, msg: []const u8) !void {
    const name = if (file_id < files.len) files[file_id].name else "module";
    try stderr.print("{s}:{d}:{d}: error: {s}\n", .{ name, loc.line, loc.col, msg });
}

fn dirOf(name: []const u8) []const u8 {
    const idx = std.mem.lastIndexOfScalar(u8, name, '/') orelse return "";
    return name[0..idx];
}

fn baseName(name: []const u8) []const u8 {
    const idx = std.mem.lastIndexOfScalar(u8, name, '/') orelse return name;
    return name[idx + 1 ..];
}

fn stemOf(name: []const u8) []const u8 {
    const base = baseName(name);
    if (std.mem.endsWith(u8, base, ".klang")) return base[0 .. base.len - ".klang".len];
    return base;
}

fn packageIdForDir(dir: []const u8) []const u8 {
    if (std.mem.eql(u8, dir, "test") or std.mem.startsWith(u8, dir, "test/")) return "";
    return dir;
}

fn declKey(arena: std.mem.Allocator, stem: []const u8, name: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}.{s}", .{ stem, name });
}

fn mangledName(arena: std.mem.Allocator, pkg_id: u32, name: []const u8) ![]const u8 {
    if (pkg_id == 0) return name;
    return std.fmt.allocPrint(arena, "__pkg{d}${s}", .{ pkg_id, name });
}

fn resolveImport(
    arena: std.mem.Allocator,
    modules: []const ModuleSpec,
    module_infos: []const ModuleInfo,
    module_lookup: *const std.StringHashMapUnmanaged(u32),
    pkg_lookup: *const std.StringHashMapUnmanaged(u32),
    from_module_id: u32,
    from_pkg_id: u32,
    import_path: []const u8,
) !ImportLookup {
    const from_mod = &module_infos[from_module_id];
    const slash_idx = std.mem.indexOfScalar(u8, import_path, '/');
    const first = if (slash_idx) |idx| import_path[0..idx] else import_path;
    const rest = if (slash_idx) |idx| import_path[idx + 1 ..] else "";

    if (from_mod.alias_map.get(first)) |target| {
        const key = try moduleKey(arena, target.module, target.version);
        const target_mod_id = module_lookup.get(key) orelse {
            return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
        };
        const rel = rest;
        const namespace = if (rel.len > 0) lastSegment(rel) else first;
        const pkg_id = pkg_lookup.get(try packageKey(arena, target_mod_id, rel)) orelse {
            return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
        };
        return .{ .ok = .{ .module_id = target_mod_id, .rel_dir = rel, .namespace = namespace, .pkg_id = pkg_id } };
    }

    const own_path = from_mod.spec.path;
    if (std.mem.eql(u8, import_path, own_path)) {
        if (from_pkg_id == 0) {
            return .{ .err = try std.fmt.allocPrint(arena, "cannot import module root package '{s}' from root", .{import_path}) };
        }
        const pkg_id = pkg_lookup.get(try packageKey(arena, from_module_id, "")) orelse {
            return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
        };
        return .{ .ok = .{ .module_id = from_module_id, .rel_dir = "", .namespace = lastSegment(own_path), .pkg_id = pkg_id } };
    }
    const own_prefix = try std.fmt.allocPrint(arena, "{s}/", .{own_path});
    if (std.mem.startsWith(u8, import_path, own_prefix) and import_path.len > own_prefix.len) {
        const rel = import_path[own_prefix.len..];
        const pkg_id = pkg_lookup.get(try packageKey(arena, from_module_id, rel)) orelse {
            return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
        };
        return .{ .ok = .{ .module_id = from_module_id, .rel_dir = rel, .namespace = lastSegment(rel), .pkg_id = pkg_id } };
    }

    var best: ?mod.Require = null;
    for (from_mod.spec.requires) |req| {
        const matches = std.mem.eql(u8, import_path, req.module) or
            (std.mem.startsWith(u8, import_path, req.module) and import_path.len > req.module.len and import_path[req.module.len] == '/');
        if (!matches) continue;
        if (best == null or req.module.len > best.?.module.len) best = req;
    }
    if (best) |req| {
        const version = from_mod.default_versions.get(req.module) orelse {
            const msg = try std.fmt.allocPrint(arena, "module '{s}' has no default version; import it via alias", .{req.module});
            return .{ .err = msg };
        };
        const key = try moduleKey(arena, req.module, version);
        const target_mod_id = module_lookup.get(key) orelse {
            return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
        };
        const rel = if (std.mem.eql(u8, import_path, req.module)) "" else import_path[req.module.len + 1 ..];
        const namespace = if (rel.len > 0) lastSegment(rel) else lastSegment(req.module);
        const pkg_id = pkg_lookup.get(try packageKey(arena, target_mod_id, rel)) orelse {
            return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
        };
        return .{ .ok = .{ .module_id = target_mod_id, .rel_dir = rel, .namespace = namespace, .pkg_id = pkg_id } };
    }
    _ = modules;
    return .{ .err = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{import_path}) };
}

pub fn prepare(
    arena: std.mem.Allocator,
    stderr: anytype,
    modules: []const ModuleSpec,
    files: []const SourceFile,
    programs: []ast.Program,
) !?ast.Program {
    if (files.len == 0) return ast.Program{};
    var pkg_lookup: std.StringHashMapUnmanaged(u32) = .empty;
    var pkg_dirs: std.ArrayList([]const u8) = .empty;
    var pkg_mods: std.ArrayList(u32) = .empty;
    try pkg_lookup.put(arena, try packageKey(arena, 0, ""), 0);
    try pkg_dirs.append(arena, "");
    try pkg_mods.append(arena, 0);

    var file_infos = try arena.alloc(FileInfo, files.len);
    for (files, 0..) |file, i| {
        const module_id: u32 = if (file.module_id < modules.len) file.module_id else 0;
        const raw_dir = if (file.rel_dir) |rd| rd else dirOf(file.name);
        const dir = if (module_id == 0) packageIdForDir(raw_dir) else raw_dir;
        const key = try packageKey(arena, module_id, dir);
        var pkg_id: u32 = 0;
        if (pkg_lookup.get(key)) |existing| {
            pkg_id = existing;
        } else {
            pkg_id = @intCast(pkg_dirs.items.len);
            try pkg_lookup.put(arena, key, pkg_id);
            try pkg_dirs.append(arena, dir);
            try pkg_mods.append(arena, module_id);
        }
        file_infos[i] = .{
            .name = file.name,
            .file_id = @intCast(i),
            .pkg_id = pkg_id,
            .module_id = module_id,
            .stem = stemOf(file.name),
            .dir = dir,
        };
    }

    var packages = try arena.alloc(Package, pkg_dirs.items.len);
    for (pkg_dirs.items, 0..) |dir, pi| {
        const mod_path = modules[pkg_mods.items[pi]].path;
        const full_path = if (dir.len == 0)
            mod_path
        else
            try std.fmt.allocPrint(arena, "{s}/{s}", .{ mod_path, dir });
        packages[pi] = .{
            .id = @intCast(pi),
            .module_id = pkg_mods.items[pi],
            .dir = dir,
            .full_path = full_path,
        };
    }

    var module_infos = try arena.alloc(ModuleInfo, modules.len);
    for (modules, 0..) |spec, mi| {
        var info: ModuleInfo = .{ .spec = spec };
        for (spec.requires) |req| {
            if (req.alias == null and !info.default_versions.contains(req.module)) {
                try info.default_versions.put(arena, req.module, req.version);
            }
        }
        for (spec.aliases) |al| {
            try info.alias_map.put(arena, al.name, .{ .module = al.module, .version = al.version });
        }
        module_infos[mi] = info;
    }
    var module_lookup: std.StringHashMapUnmanaged(u32) = .empty;
    for (modules, 0..) |spec, mi| {
        try module_lookup.put(arena, try moduleKey(arena, spec.path, spec.version), @intCast(mi));
    }

    for (programs, 0..) |*program, i| {
        const pkg = &packages[file_infos[i].pkg_id];
        const stem = file_infos[i].stem;
        const structs = @constCast(program.structs);
        for (structs) |*sd| {
            const orig = sd.name;
            const mangled = try mangledName(arena, pkg.id, orig);
            sd.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .struct_decl,
                .file_id = @intCast(i),
                .is_pub = sd.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
        const enums = @constCast(program.enums);
        for (enums) |*ed| {
            const orig = ed.name;
            const mangled = try mangledName(arena, pkg.id, orig);
            ed.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .enum_decl,
                .file_id = @intCast(i),
                .is_pub = ed.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
        const unions = @constCast(program.unions);
        for (unions) |*ud| {
            const orig = ud.name;
            const mangled = try mangledName(arena, pkg.id, orig);
            ud.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .union_decl,
                .file_id = @intCast(i),
                .is_pub = ud.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
        const error_sets = @constCast(program.error_sets);
        for (error_sets) |*es| {
            const orig = es.name;
            const mangled = try mangledName(arena, pkg.id, orig);
            es.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .error_set,
                .file_id = @intCast(i),
                .is_pub = es.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
        const interfaces = @constCast(program.interfaces);
        for (interfaces) |*id| {
            const orig = id.name;
            const mangled = try mangledName(arena, pkg.id, orig);
            id.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .interface,
                .file_id = @intCast(i),
                .is_pub = id.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
        const thread_locals = @constCast(program.thread_locals);
        for (thread_locals) |*tl| {
            const orig = tl.name;
            const mangled = try mangledName(arena, pkg.id, orig);
            tl.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .thread_local,
                .file_id = @intCast(i),
                .is_pub = tl.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
        const funcs = @constCast(program.funcs);
        for (funcs) |*func| {
            if (func.static_owner != null) continue;
            if (func.is_extern) continue;
            const method_like = func.is_method or (func.params.len > 0 and std.mem.eql(u8, func.params[0].name, "self"));
            if (method_like) continue;
            const orig = func.name;
            const mangled = if (std.mem.eql(u8, orig, "main")) orig else try mangledName(arena, pkg.id, orig);
            func.name = mangled;
            const info: DeclInfo = .{
                .name = orig,
                .mangled = mangled,
                .kind = .function,
                .file_id = @intCast(i),
                .is_pub = func.is_pub,
            };
            try pkg.decls.put(arena, orig, info);
            try pkg.file_decls.put(arena, try declKey(arena, stem, orig), info);
        }
    }

    var file_imports = try arena.alloc(FileImports, files.len);
    for (file_imports) |*fi| fi.* = .{};
    var edges: std.ArrayList(ImportEdge) = .empty;
    for (programs, 0..) |*program, i| {
        for (program.imports) |imp| {
            const lookup = try resolveImport(
                arena,
                modules,
                module_infos,
                &module_lookup,
                &pkg_lookup,
                file_infos[i].module_id,
                file_infos[i].pkg_id,
                imp.path,
            );
            const res = switch (lookup) {
                .ok => |r| r,
                .err => |msg| {
                    try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                    return null;
                },
            };
            if (file_imports[i].aliases.contains(res.namespace)) {
                const msg = try std.fmt.allocPrint(arena, "duplicate import alias '{s}'", .{res.namespace});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            try file_imports[i].aliases.put(arena, res.namespace, res.pkg_id);
            try edges.append(arena, .{
                .from = file_infos[i].pkg_id,
                .to = res.pkg_id,
                .file_id = @intCast(i),
                .loc = imp.loc,
            });
        }
    }

    const state = try arena.alloc(u8, packages.len);
    @memset(state, 0);
    var path: std.ArrayList(u32) = .empty;
    for (packages, 0..) |pkg, pi| {
        if (state[pi] == 0) {
            if (!try checkCycle(arena, stderr, files, packages, edges.items, state, &path, pkg.id)) return null;
        }
    }

    for (programs, 0..) |*program, i| {
        var rw = Rewriter{
            .arena = arena,
            .stderr = stderr,
            .files = files,
            .file_infos = file_infos,
            .packages = packages,
            .file_imports = file_imports,
            .file_idx = i,
            .pkg_id = file_infos[i].pkg_id,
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
    for (programs) |program| {
        try structs.appendSlice(arena, program.structs);
        try enums.appendSlice(arena, program.enums);
        try unions.appendSlice(arena, program.unions);
        try error_sets.appendSlice(arena, program.error_sets);
        try interfaces.appendSlice(arena, program.interfaces);
        try funcs.appendSlice(arena, program.funcs);
        try thread_locals.appendSlice(arena, program.thread_locals);
    }
    return .{
        .structs = try structs.toOwnedSlice(arena),
        .enums = try enums.toOwnedSlice(arena),
        .unions = try unions.toOwnedSlice(arena),
        .error_sets = try error_sets.toOwnedSlice(arena),
        .interfaces = try interfaces.toOwnedSlice(arena),
        .funcs = try funcs.toOwnedSlice(arena),
        .thread_locals = try thread_locals.toOwnedSlice(arena),
    };
}

fn checkCycle(
    arena: std.mem.Allocator,
    stderr: anytype,
    files: []const SourceFile,
    packages: []const Package,
    edges: []const ImportEdge,
    state: []u8,
    path: *std.ArrayList(u32),
    pkg_id: u32,
) !bool {
    state[pkg_id] = 1;
    try path.append(arena, pkg_id);
    for (edges) |edge| {
        if (edge.from != pkg_id) continue;
        if (edge.to == 0) continue;
        if (state[edge.to] == 0) {
            if (!try checkCycle(arena, stderr, files, packages, edges, state, path, edge.to)) return false;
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
                try buf.appendSlice(arena, packageLabel(&packages[p]));
            }
            try buf.appendSlice(arena, " -> ");
            try buf.appendSlice(arena, packageLabel(&packages[edge.to]));
            const msg = try std.fmt.allocPrint(arena, "circular module dependency: {s}", .{buf.items});
            try printDiag(stderr, files, edge.file_id, edge.loc, msg);
            return false;
        }
    }
    _ = path.pop();
    state[pkg_id] = 2;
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
    packages: []const Package,
    file_imports: []const FileImports,
    file_idx: usize,
    pkg_id: u32,
    scopes: ScopeStack = .{ .allocator = undefined },

    fn initScopes(self: *Rewriter) void {
        self.scopes = .{ .allocator = self.arena };
    }

    fn fail(self: *Rewriter, loc: ast.Loc, comptime fmt: []const u8, args: anytype) anyerror {
        const msg = std.fmt.allocPrint(self.arena, fmt, args) catch return error.OutOfMemory;
        printDiag(self.stderr, self.files, @intCast(self.file_idx), loc, msg) catch return error.OutOfMemory;
        return error.PackageError;
    }

    fn ownPkg(self: *const Rewriter) *const Package {
        return &self.packages[self.pkg_id];
    }

    fn imports(self: *const Rewriter) *const FileImports {
        return &self.file_imports[self.file_idx];
    }

    fn checkQualifiedVisible(self: *Rewriter, d: DeclInfo, loc: ast.Loc, kind_label: []const u8) anyerror!void {
        if (!d.is_pub and d.file_id != @as(u32, @intCast(self.file_idx))) {
            return self.fail(loc, "{s} '{s}' is private to its file", .{ kind_label, d.name });
        }
    }

    fn lookupQualified(self: *const Rewriter, segs: []const []const u8) ?DeclInfo {
        if (segs.len < 2) return null;
        const alias = segs[0];
        const pkg_id = self.imports().aliases.get(alias) orelse return null;
        const pkg = &self.packages[pkg_id];
        const rest = segs[1..];
        if (rest.len == 1) return pkg.decls.get(rest[0]);
        if (rest.len == 2) {
            const key = std.fmt.allocPrint(self.arena, "{s}.{s}", .{ rest[0], rest[1] }) catch return null;
            return pkg.file_decls.get(key);
        }
        return null;
    }

    fn resolveTypeNameString(self: *Rewriter, name: []const u8, loc: ast.Loc) anyerror![]const u8 {
        if (std.mem.indexOfScalar(u8, name, '.') == null) {
            if (self.ownPkg().decls.get(name)) |d| return d.mangled;
            return name;
        }
        const segs = try self.splitDotted(name);
        if (segs.len == 0) return name;
        if (!self.imports().aliases.contains(segs[0])) return name;
        const d = self.lookupQualified(segs) orelse return self.fail(loc, "unknown type '{s}'", .{name});
        try self.checkQualifiedVisible(d, loc, "type");
        return d.mangled;
    }

    fn resolveConstraint(self: *Rewriter, name: []const u8, loc: ast.Loc) anyerror![]const u8 {
        if (std.mem.indexOfScalar(u8, name, '.') == null) {
            if (self.ownPkg().decls.get(name)) |d| return d.mangled;
            return name;
        }
        const segs = try self.splitDotted(name);
        if (segs.len == 0) return name;
        if (!self.imports().aliases.contains(segs[0])) return name;
        const d = self.lookupQualified(segs) orelse return self.fail(loc, "unknown interface '{s}' in where constraint", .{name});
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
            .int_lit, .float_lit, .bool_lit, .string_lit, .enum_lit, .undefined_lit, .generic_type_value, .comptime_const => {},
            .comptime_expr => |e| try self.rewriteExpr(@constCast(e)),
            .type_expr => |te| try self.rewriteType(@constCast(te)),
            .ident => {
                const id = &expr.kind.ident;
                if (!self.scopes.isLocal(id.*)) {
                    if (self.ownPkg().decls.get(id.*)) |d| {
                        id.* = d.mangled;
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
            .generic_composite => {
                const gc = &expr.kind.generic_composite;
                for (gc.entries) |*entry| {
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
                if (self.ownPkg().decls.get(c.callee)) |d| {
                    if (d.kind == .function) c.callee = d.mangled;
                }
            },
            .method_call => {
                const mc = &expr.kind.method_call;
                if (try self.pathSegments(mc.receiver)) |segs| {
                    if (segs.len >= 1 and !self.scopes.isLocal(segs[0]) and self.imports().aliases.contains(segs[0])) {
                        try self.rewriteQualifiedMethodCall(expr, segs, mc.name, mc.args);
                        return;
                    }
                }
                try self.rewriteExpr(@constCast(mc.receiver));
                for (mc.args) |arg| try self.rewriteExpr(@constCast(arg));
            },
            .field => {
                const f = &expr.kind.field;
                if (try self.pathSegments(expr)) |segs| {
                    if (segs.len >= 2 and !self.scopes.isLocal(segs[0]) and self.imports().aliases.contains(segs[0])) {
                        if (self.lookupQualified(segs)) |d| {
                            const kind_label: []const u8 = switch (d.kind) {
                                .function => "function",
                                .thread_local => "thread_local",
                                else => "type",
                            };
                            try self.checkQualifiedVisible(d, expr.loc, kind_label);
                            expr.kind = .{ .ident = d.mangled };
                            return;
                        }
                        if (segs.len >= 3) {
                            const d = self.lookupQualified(segs[0 .. segs.len - 1]) orelse {
                                return self.fail(expr.loc, "unknown declaration '{s}'", .{try self.joinSegs(segs)});
                            };
                            try self.checkQualifiedVisible(d, expr.loc, "type");
                            const base_expr = try self.arena.create(ast.Expr);
                            base_expr.* = .{ .loc = expr.loc, .kind = .{ .ident = d.mangled } };
                            expr.kind = .{ .field = .{ .base = base_expr, .name = segs[segs.len - 1] } };
                            return;
                        }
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
        const pkg_id = self.imports().aliases.get(segs[0]).?;
        const pkg = &self.packages[pkg_id];
        const rest = segs[1..];
        if (rest.len == 0) {
            const d = pkg.decls.get(method_name) orelse {
                return self.fail(expr.loc, "unknown declaration '{s}' in package '{s}'", .{ method_name, pkg.full_path });
            };
            if (d.kind != .function) {
                return self.fail(expr.loc, "declaration '{s}' in package '{s}' is not callable", .{ method_name, pkg.full_path });
            }
            try self.checkQualifiedVisible(d, expr.loc, "function");
            for (args) |arg| try self.rewriteExpr(@constCast(arg));
            expr.kind = .{ .call = .{ .callee = d.mangled, .args = args } };
            return;
        }
        if (rest.len == 1) {
            const key = try declKey(self.arena, rest[0], method_name);
            if (pkg.file_decls.get(key)) |d| {
                if (d.kind != .function) {
                    return self.fail(expr.loc, "declaration '{s}' in package '{s}' is not callable", .{ method_name, pkg.full_path });
                }
                try self.checkQualifiedVisible(d, expr.loc, "function");
                for (args) |arg| try self.rewriteExpr(@constCast(arg));
                expr.kind = .{ .call = .{ .callee = d.mangled, .args = args } };
                return;
            }
            if (pkg.decls.get(rest[0])) |d| {
                if (d.kind == .struct_decl or d.kind == .enum_decl or d.kind == .union_decl or d.kind == .interface) {
                    try self.checkQualifiedVisible(d, expr.loc, "type");
                    expr.kind.method_call.receiver.kind = .{ .ident = d.mangled };
                    for (args) |arg| try self.rewriteExpr(@constCast(arg));
                    return;
                }
            }
            return self.fail(expr.loc, "unknown declaration '{s}' in package '{s}'", .{ try self.joinSegs(segs), pkg.full_path });
        }
        if (rest.len == 2) {
            const key = try declKey(self.arena, rest[0], rest[1]);
            if (pkg.file_decls.get(key)) |d| {
                if (d.kind == .struct_decl or d.kind == .enum_decl or d.kind == .union_decl or d.kind == .interface) {
                    try self.checkQualifiedVisible(d, expr.loc, "type");
                    expr.kind.method_call.receiver.kind = .{ .ident = d.mangled };
                    for (args) |arg| try self.rewriteExpr(@constCast(arg));
                    return;
                }
            }
            if (pkg.decls.get(rest[0])) |d| {
                if (d.kind == .struct_decl or d.kind == .enum_decl or d.kind == .union_decl or d.kind == .interface) {
                    try self.checkQualifiedVisible(d, expr.loc, "type");
                    const base_expr = try self.arena.create(ast.Expr);
                    base_expr.* = .{ .loc = expr.loc, .kind = .{ .ident = d.mangled } };
                    const recv_expr = try self.arena.create(ast.Expr);
                    recv_expr.* = .{ .loc = expr.loc, .kind = .{ .field = .{ .base = base_expr, .name = rest[1] } } };
                    expr.kind.method_call.receiver = recv_expr;
                    for (args) |arg| try self.rewriteExpr(@constCast(arg));
                    return;
                }
            }
            return self.fail(expr.loc, "unknown declaration '{s}' in package '{s}'", .{ try self.joinSegs(segs), pkg.full_path });
        }
        return self.fail(expr.loc, "unknown declaration '{s}' in package '{s}'", .{ try self.joinSegs(segs), pkg.full_path });
    }
};
