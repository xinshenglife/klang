const std = @import("std");
const ast = @import("ast.zig");

pub const SourceFile = struct {
    name: []const u8,
    source: []const u8,
};

const DeclKind = enum { struct_decl, error_set, interface, function };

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
    stem: []const u8,
    dir: []const u8,
};

const Package = struct {
    id: u32,
    dir: []const u8,
    full_path: []const u8,
    decls: std.StringHashMapUnmanaged(DeclInfo) = .empty,
    file_decls: std.StringHashMapUnmanaged(DeclInfo) = .empty,
};

const FileImports = struct {
    aliases: std.StringHashMapUnmanaged(u32) = .empty,
};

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

pub fn prepare(
    arena: std.mem.Allocator,
    stderr: anytype,
    module_path: []const u8,
    files: []const SourceFile,
    programs: []ast.Program,
) !?ast.Program {
    if (files.len == 0) return ast.Program{};
    var dir_to_pkg: std.StringHashMapUnmanaged(u32) = .empty;
    var dirs: std.ArrayList([]const u8) = .empty;
    try dir_to_pkg.put(arena, "", 0);
    try dirs.append(arena, "");

    var file_infos = try arena.alloc(FileInfo, files.len);
    for (files, 0..) |file, i| {
        const dir = packageIdForDir(dirOf(file.name));
        var pkg_id: u32 = 0;
        if (dir_to_pkg.get(dir)) |existing| {
            pkg_id = existing;
        } else {
            pkg_id = @intCast(dirs.items.len);
            try dir_to_pkg.put(arena, dir, pkg_id);
            try dirs.append(arena, dir);
        }
        file_infos[i] = .{
            .name = file.name,
            .file_id = @intCast(i),
            .pkg_id = pkg_id,
            .stem = stemOf(file.name),
            .dir = dir,
        };
    }

    var packages = try arena.alloc(Package, dirs.items.len);
    for (dirs.items, 0..) |dir, pi| {
        const full_path = if (dir.len == 0)
            module_path
        else
            try std.fmt.allocPrint(arena, "{s}/{s}", .{ module_path, dir });
        packages[pi] = .{ .id = @intCast(pi), .dir = dir, .full_path = full_path };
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
        const funcs = @constCast(program.funcs);
        for (funcs) |*func| {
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
            if (std.mem.eql(u8, imp.path, module_path)) {
                const msg = try std.fmt.allocPrint(arena, "cannot import module root package '{s}'", .{imp.path});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            const prefix = try std.fmt.allocPrint(arena, "{s}/", .{module_path});
            if (!std.mem.startsWith(u8, imp.path, prefix) or imp.path.len == prefix.len) {
                const msg = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{imp.path});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            const rel = imp.path[prefix.len..];
            const target = dir_to_pkg.get(rel) orelse {
                const msg = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{imp.path});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            };
            const alias = baseName(rel);
            if (alias.len == 0) {
                const msg = try std.fmt.allocPrint(arena, "unknown package '{s}'", .{imp.path});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            if (file_imports[i].aliases.contains(alias)) {
                const msg = try std.fmt.allocPrint(arena, "duplicate import alias '{s}'", .{alias});
                try printDiag(stderr, files, @intCast(i), imp.loc, msg);
                return null;
            }
            try file_imports[i].aliases.put(arena, alias, target);
            try edges.append(arena, .{
                .from = file_infos[i].pkg_id,
                .to = target,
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
    var error_sets: std.ArrayList(ast.ErrorSetDecl) = .empty;
    var interfaces: std.ArrayList(ast.InterfaceDecl) = .empty;
    var funcs: std.ArrayList(ast.Func) = .empty;
    for (programs) |program| {
        try structs.appendSlice(arena, program.structs);
        try error_sets.appendSlice(arena, program.error_sets);
        try interfaces.appendSlice(arena, program.interfaces);
        try funcs.appendSlice(arena, program.funcs);
    }
    return .{
        .structs = try structs.toOwnedSlice(arena),
        .error_sets = try error_sets.toOwnedSlice(arena),
        .interfaces = try interfaces.toOwnedSlice(arena),
        .funcs = try funcs.toOwnedSlice(arena),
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
                const d = packages[p].dir;
                try buf.appendSlice(arena, if (d.len == 0) "." else d);
            }
            try buf.appendSlice(arena, " -> ");
            const target_dir = packages[edge.to].dir;
            try buf.appendSlice(arena, if (target_dir.len == 0) "." else target_dir);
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
        const funcs = @constCast(program.funcs);
        for (funcs) |*func| {
            self.initScopes();
            try self.scopes.push();
            const params = @constCast(func.params);
            for (params) |*p| {
                try self.rewriteType(&p.ty);
                if (p.constraint) |c| {
                    p.constraint = try self.resolveConstraint(c, p.loc);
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
            .slice => |*s| try self.rewriteType(@constCast(s.elem)),
            .array => |*a| try self.rewriteType(@constCast(a.elem)),
            .pointer => |*p| try self.rewriteType(@constCast(p.elem)),
            .error_set => {},
            .error_union => |*eu| {
                try self.rewriteType(@constCast(eu.lhs));
                try self.rewriteType(@constCast(eu.rhs));
            },
            .generic => |*g| {
                for (g.args) |arg| try self.rewriteType(@constCast(arg));
            },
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
            .break_stmt, .continue_stmt => {},
        }
    }

    fn rewriteProngBody(self: *Rewriter, body: *ast.ProngBody) anyerror!void {
        switch (body.*) {
            .expr => |e| try self.rewriteExpr(@constCast(e)),
            .block => |b| try self.rewriteBlock(b),
            .return_stmt => |maybe| {
                if (maybe) |e| try self.rewriteExpr(@constCast(e));
            },
        }
    }

    fn rewriteExpr(self: *Rewriter, expr: *ast.Expr) anyerror!void {
        switch (expr.kind) {
            .int_lit, .bool_lit, .string_lit, .enum_lit => {},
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
                        const d = self.lookupQualified(segs) orelse {
                            return self.fail(expr.loc, "unknown declaration '{s}'", .{try self.joinSegs(segs)});
                        };
                        try self.checkQualifiedVisible(d, expr.loc, if (d.kind == .function) "function" else "type");
                        expr.kind = .{ .ident = d.mangled };
                        return;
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
            .if_expr => {
                const ie = &expr.kind.if_expr;
                try self.rewriteExpr(@constCast(ie.cond));
                try self.rewriteExpr(@constCast(ie.then_expr));
                try self.rewriteExpr(@constCast(ie.else_expr));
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
                if (d.kind == .struct_decl or d.kind == .interface) {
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
                if (d.kind == .struct_decl or d.kind == .interface) {
                    try self.checkQualifiedVisible(d, expr.loc, "type");
                    expr.kind.method_call.receiver.kind = .{ .ident = d.mangled };
                    for (args) |arg| try self.rewriteExpr(@constCast(arg));
                    return;
                }
            }
            return self.fail(expr.loc, "unknown declaration '{s}' in package '{s}'", .{ try self.joinSegs(segs), pkg.full_path });
        }
        return self.fail(expr.loc, "unknown declaration '{s}' in package '{s}'", .{ try self.joinSegs(segs), pkg.full_path });
    }
};
