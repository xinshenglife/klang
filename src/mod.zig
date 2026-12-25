const std = @import("std");
const stdlib = @import("stdlib.zig");

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
};

pub const Require = struct {
    module: []const u8,
    version: []const u8,
    alias: ?[]const u8 = null,
    git_url: ?[]const u8 = null,
    git_ref: ?[]const u8 = null,
    line: u32 = 0,
};

pub const Manifest = struct {
    module_path: []const u8,
    version: []const u8,
    requires: []const Require = &.{},
};

fn stripComment(line: []const u8) []const u8 {
    var i: usize = 0;
    while (i + 1 < line.len) : (i += 1) {
        if (line[i] == '/' and line[i + 1] == '/') {
            if (i == 0 or line[i - 1] == ' ' or line[i - 1] == '\t') return line[0..i];
        }
    }
    return line;
}

fn validModulePath(value: []const u8) bool {
    if (value.len == 0) return false;
    if (value[0] == '/' or value[value.len - 1] == '/') return false;
    if (std.mem.indexOf(u8, value, "//") != null) return false;
    var it = std.mem.splitScalar(u8, value, '/');
    while (it.next()) |seg| {
        if (std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return false;
    }
    return true;
}

fn validAliasName(value: []const u8) bool {
    if (value.len == 0) return false;
    if (!(std.ascii.isAlphabetic(value[0]) or value[0] == '_')) return false;
    for (value) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    }
    return true;
}

pub fn isKlangKeyword(value: []const u8) bool {
    const keywords = [_][]const u8{
        "fn",       "const",        "var",         "return", "if",       "else",
        "while",    "defer",        "true",        "false",  "struct",   "error",
        "switch",   "for",          "as",          "break",  "continue", "interface",
        "comptime", "where",        "pub",         "extern", "import",   "enum",
        "union",    "thread_local", "unreachable", "test",   "from",
    };
    for (keywords) |kw| {
        if (std.mem.eql(u8, value, kw)) return true;
    }
    return false;
}

pub fn artifactName(module_path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, module_path, '/')) |idx| {
        return module_path[idx + 1 ..];
    }
    return module_path;
}

pub const Parser = struct {
    allocator: std.mem.Allocator = std.heap.page_allocator,
    diagnostic: ?Diagnostic = null,

    fn fail(self: *Parser, line: u32, col: u32, message: []const u8) error{Invalid} {
        self.diagnostic = .{ .line = line, .col = col, .message = message };
        return error.Invalid;
    }

    const Block = enum { none, require };

    fn parseRequireLine(self: *Parser, it: anytype, line_no: u32, requires: *std.ArrayList(Require)) error{ Invalid, OutOfMemory }!void {
        const module = it.next() orelse return self.fail(line_no, 1, "require entry requires a module path");
        if (!validModulePath(module)) return self.fail(line_no, 1, "invalid module path in require");
        if (stdlib.isLockedModulePath(module)) {
            const msg = try std.fmt.allocPrint(self.allocator, "module '{s}' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH", .{module});
            return self.fail(line_no, 1, msg);
        }
        const version = it.next() orelse return self.fail(line_no, 1, "require entry requires a version");
        var alias: ?[]const u8 = null;
        var git_url: ?[]const u8 = null;
        var git_ref: ?[]const u8 = null;
        while (it.next()) |kw| {
            if (std.mem.eql(u8, kw, "as")) {
                if (alias != null) return self.fail(line_no, 1, "duplicate alias in require entry");
                const a = it.next() orelse return self.fail(line_no, 1, "'as' in require requires an alias name");
                if (!validAliasName(a)) return self.fail(line_no, 1, "invalid alias name in require");
                if (std.mem.eql(u8, a, "self")) return self.fail(line_no, 1, "module alias cannot be 'self'");
                if (isKlangKeyword(a)) return self.fail(line_no, 1, "module alias cannot be a keyword");
                alias = a;
            } else if (std.mem.eql(u8, kw, "git")) {
                if (git_url != null) return self.fail(line_no, 1, "duplicate git source in require entry");
                const url = it.next() orelse return self.fail(line_no, 1, "'git' in require requires a repository URL");
                git_url = url;
            } else if (std.mem.eql(u8, kw, "ref")) {
                if (git_url == null) return self.fail(line_no, 1, "'ref' in require requires a preceding 'git' source");
                if (git_ref != null) return self.fail(line_no, 1, "duplicate ref in require entry");
                const ref = it.next() orelse return self.fail(line_no, 1, "'ref' in require requires a git ref");
                git_ref = ref;
            } else {
                return self.fail(line_no, 1, "unexpected tokens in require entry");
            }
        }
        try requires.append(self.allocator, .{ .module = module, .version = version, .alias = alias, .git_url = git_url, .git_ref = git_ref, .line = line_no });
    }

    pub fn parse(self: *Parser, source: []const u8) error{ Invalid, OutOfMemory }!Manifest {
        var module_path: ?[]const u8 = null;
        var version: ?[]const u8 = null;
        var requires: std.ArrayList(Require) = .empty;
        var line_no: u32 = 0;
        var block: Block = .none;
        var lines = std.mem.splitScalar(u8, source, '\n');
        while (lines.next()) |raw_line| {
            line_no += 1;
            const no_cr = std.mem.trimEnd(u8, raw_line, "\r");
            const code = stripComment(no_cr);
            const line = std.mem.trim(u8, code, " \t");
            if (line.len == 0) continue;
            var it = std.mem.tokenizeAny(u8, line, " \t");
            if (block != .none) {
                const first = it.next() orelse continue;
                if (std.mem.eql(u8, first, ")")) {
                    if (it.next() != null) return self.fail(line_no, 1, "unexpected tokens after ')'");
                    block = .none;
                    continue;
                }
                var full = std.mem.tokenizeAny(u8, line, " \t");
                try self.parseRequireLine(&full, line_no, &requires);
                continue;
            }
            const keyword = it.next() orelse continue;
            if (std.mem.eql(u8, keyword, "module")) {
                const value = it.next() orelse return self.fail(line_no, 1, "module directive requires a module path");
                if (it.next() != null) return self.fail(line_no, 1, "unexpected tokens after module path");
                if (module_path != null) return self.fail(line_no, 1, "duplicate module directive");
                if (!validModulePath(value)) return self.fail(line_no, 1, "invalid module path");
                module_path = value;
            } else if (std.mem.eql(u8, keyword, "version")) {
                const value = it.next() orelse return self.fail(line_no, 1, "version directive requires a version");
                if (it.next() != null) return self.fail(line_no, 1, "unexpected tokens after version");
                if (version != null) return self.fail(line_no, 1, "duplicate version directive");
                version = value;
            } else if (std.mem.eql(u8, keyword, "require")) {
                const first = it.next() orelse return self.fail(line_no, 1, "require directive requires a module path");
                if (std.mem.eql(u8, first, "(")) {
                    if (it.next() != null) return self.fail(line_no, 1, "unexpected tokens after require '('");
                    block = .require;
                } else {
                    var full = std.mem.tokenizeAny(u8, line, " \t");
                    _ = full.next();
                    try self.parseRequireLine(&full, line_no, &requires);
                }
            } else if (std.mem.eql(u8, keyword, "alias")) {
                return self.fail(line_no, 1, "'alias' blocks are not supported in klang.mod; use 'require <module> <version> as <alias>'");
            } else {
                return self.fail(line_no, 1, "unsupported klang.mod directive (supported: module, version, require)");
            }
        }
        if (block != .none) return self.fail(line_no, 1, "unterminated dependency block: expected ')'");
        if (module_path == null) return self.fail(1, 1, "klang.mod must declare a module path");
        if (version == null) return self.fail(1, 1, "klang.mod must declare a version");

        // Validate requires: first entry for a module is the default version with no alias;
        // later entries must use 'as <alias>'. Aliases must be unique and not equal the module's last segment.
        var module_counts: std.StringHashMapUnmanaged(usize) = .empty;
        defer module_counts.deinit(self.allocator);
        for (requires.items, 0..) |req, ri| {
            const prev_count = module_counts.get(req.module) orelse 0;
            if (prev_count > 0 and req.alias == null) {
                return self.fail(req.line, 1, "second require for a module must use 'as alias'");
            }
            if (prev_count == 0 and req.alias != null) {
                return self.fail(req.line, 1, "first require for a module must not use 'as alias'");
            }
            try module_counts.put(self.allocator, req.module, prev_count + 1);
            for (requires.items[0..ri]) |prev| {
                if (std.mem.eql(u8, prev.module, req.module) and std.mem.eql(u8, prev.version, req.version)) {
                    return self.fail(req.line, 1, "duplicate require entry for module and version");
                }
            }
            if (req.alias) |a| {
                if (std.mem.eql(u8, a, artifactName(req.module))) {
                    return self.fail(req.line, 1, "alias must differ from module path last segment");
                }
                for (requires.items[0..ri]) |prev| {
                    if (prev.alias) |pa| {
                        if (std.mem.eql(u8, pa, a)) return self.fail(req.line, 1, "duplicate alias name");
                    }
                }
            }
        }

        return .{
            .module_path = module_path.?,
            .version = version.?,
            .requires = try requires.toOwnedSlice(self.allocator),
        };
    }
};

pub fn render(allocator: std.mem.Allocator, manifest: Manifest) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(allocator, "module {s}\nversion {s}\n", .{ manifest.module_path, manifest.version });
    if (manifest.requires.len > 0) {
        try out.appendSlice(allocator, "require (\n");
        for (manifest.requires) |req| {
            try out.print(allocator, "    {s} {s}", .{ req.module, req.version });
            if (req.alias) |a| try out.print(allocator, " as {s}", .{a});
            if (req.git_url) |url| try out.print(allocator, " git {s}", .{url});
            if (req.git_ref) |ref| try out.print(allocator, " ref {s}", .{ref});
            try out.append(allocator, '\n');
        }
        try out.appendSlice(allocator, ")\n");
    }
    return out.toOwnedSlice(allocator);
}

test "parse klang.mod" {
    var p = Parser{};
    const manifest = try p.parse("// manifest\nmodule github.com/user1/myapp\nversion v1.0.0 // current\n");
    try std.testing.expectEqualStrings("github.com/user1/myapp", manifest.module_path);
    try std.testing.expectEqualStrings("v1.0.0", manifest.version);
    try std.testing.expectEqualStrings("myapp", artifactName(manifest.module_path));
}

test "render klang.mod roundtrip" {
    var p = Parser{};
    const manifest = try p.parse(
        \\module github.com/user1/myapp
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/http v2.0.0 as http2
        \\)
        \\
    );
    const rendered = try render(std.testing.allocator, manifest);
    defer std.testing.allocator.free(rendered);
    var p2 = Parser{};
    const reparsed = try p2.parse(rendered);
    try std.testing.expectEqual(@as(usize, 2), reparsed.requires.len);
    try std.testing.expectEqualStrings("http2", reparsed.requires[1].alias.?);
}

test "parse klang.mod require module aliases" {
    var p = Parser{};
    const manifest = try p.parse(
        \\module github.com/user1/myapp
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/http v2.0.0 as http2
        \\)
        \\
    );
    try std.testing.expectEqual(@as(usize, 2), manifest.requires.len);
    try std.testing.expectEqualStrings("github.com/user1/http", manifest.requires[0].module);
    try std.testing.expectEqualStrings("v1.2.3", manifest.requires[0].version);
    try std.testing.expect(manifest.requires[0].alias == null);
    try std.testing.expectEqual(@as(u32, 4), manifest.requires[0].line);
    try std.testing.expectEqual(@as(u32, 5), manifest.requires[1].line);
    try std.testing.expectEqualStrings("http2", manifest.requires[1].alias.?);
}

test "reject invalid klang.mod dependency declarations" {
    var p = Parser{};
    try std.testing.expectError(error.Invalid, p.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0
        \\    github.com/x/y v2.0.0
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("second require for a module must use 'as alias'", p.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 5), p.diagnostic.?.line);

    var p_first = Parser{};
    try std.testing.expectError(error.Invalid, p_first.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0 as y1
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("first require for a module must not use 'as alias'", p_first.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 4), p_first.diagnostic.?.line);

    var p2 = Parser{};
    try std.testing.expectError(error.Invalid, p2.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0
        \\    github.com/x/y v2.0.0 as y
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("alias must differ from module path last segment", p2.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 5), p2.diagnostic.?.line);

    var p3 = Parser{};
    try std.testing.expectError(error.Invalid, p3.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0
        \\    github.com/x/y v2.0.0 as y2
        \\    github.com/x/y v3.0.0 as y2
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("duplicate alias name", p3.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 6), p3.diagnostic.?.line);

    var p4 = Parser{};
    try std.testing.expectError(error.Invalid, p4.parse(
        \\module a/b
        \\version v1.0.0
        \\alias (
        \\    net = github.com/x/y v1.0.0
        \\)
        \\
    ));
    try std.testing.expectEqualStrings(
        "'alias' blocks are not supported in klang.mod; use 'require <module> <version> as <alias>'",
        p4.diagnostic.?.message,
    );

    var p5 = Parser{};
    try std.testing.expectError(error.Invalid, p5.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0
        \\    github.com/x/y v2.0.0 as self
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("module alias cannot be 'self'", p5.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 5), p5.diagnostic.?.line);

    var p_from_alias = Parser{};
    try std.testing.expectError(error.Invalid, p_from_alias.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0
        \\    github.com/x/y v2.0.0 as from
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("module alias cannot be a keyword", p_from_alias.diagnostic.?.message);
    try std.testing.expectEqual(@as(u32, 5), p_from_alias.diagnostic.?.line);

    var p6 = Parser{};
    try std.testing.expectError(error.Invalid, p6.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0
        \\    github.com/x/y v2.0.0 as fn
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("module alias cannot be a keyword", p6.diagnostic.?.message);

    var p7 = Parser{};
    try std.testing.expectError(error.Invalid, p7.parse("module a/b\nversion v1.0.0\nunsupported x\n"));
    try std.testing.expectEqualStrings(
        "unsupported klang.mod directive (supported: module, version, require)",
        p7.diagnostic.?.message,
    );
}

test "reject missing module" {
    var p = Parser{};
    try std.testing.expectError(error.Invalid, p.parse("version v1.0.0\n"));
    try std.testing.expectEqualStrings("klang.mod must declare a module path", p.diagnostic.?.message);
}

test "git url scheme survives comment stripping" {
    var p = Parser{};
    const manifest = try p.parse(
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/user1/lib v1.0.0 git file:///tmp/lib ref abc123 // pinned
        \\)
        \\
    );
    try std.testing.expectEqualStrings("file:///tmp/lib", manifest.requires[0].git_url.?);
    try std.testing.expectEqualStrings("abc123", manifest.requires[0].git_ref.?);
}

test "compiler-locked std snapshot manifest and reserved require rejection" {
    var snapshot_parser = Parser{};
    const snapshot = try snapshot_parser.parse(stdlib.manifest_source);
    try std.testing.expectEqualStrings(stdlib.module_path, snapshot.module_path);
    try std.testing.expectEqualStrings(stdlib.version, snapshot.version);

    var p = Parser{};
    try std.testing.expectError(error.Invalid, p.parse(
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    github.com/xinshenglife/klang_std v1.0.0
        \\)
        \\
    ));
    try std.testing.expectEqualStrings(
        "module 'github.com/xinshenglife/klang_std' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH",
        p.diagnostic.?.message,
    );
    try std.testing.expectEqual(@as(u32, 4), p.diagnostic.?.line);

    var p_std = Parser{};
    try std.testing.expectError(error.Invalid, p_std.parse(
        \\module github.com/user1/app
        \\version v1.0.0
        \\require (
        \\    std v1.0.0
        \\)
        \\
    ));
    try std.testing.expectEqualStrings(
        "module 'std' is provided by the compiler-locked std snapshot and cannot be required from KLANG_PATH",
        p_std.diagnostic.?.message,
    );
}
