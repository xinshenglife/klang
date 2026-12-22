const std = @import("std");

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
};

pub const Alias = struct {
    name: []const u8,
    module: []const u8,
    version: []const u8,
};

pub const Manifest = struct {
    module_path: []const u8,
    version: []const u8,
    requires: []const Require = &.{},
    aliases: []const Alias = &.{},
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
    return true;
}

fn validAliasName(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    }
    return true;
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

    const Block = enum { none, require, alias };

    fn parseRequireLine(self: *Parser, it: anytype, line_no: u32, requires: *std.ArrayList(Require), aliases: *std.ArrayList(Alias)) error{ Invalid, OutOfMemory }!void {
        const module = it.next() orelse return self.fail(line_no, 1, "require entry requires a module path");
        if (!validModulePath(module)) return self.fail(line_no, 1, "invalid module path in require");
        const version = it.next() orelse return self.fail(line_no, 1, "require entry requires a version");
        var alias: ?[]const u8 = null;
        var git_url: ?[]const u8 = null;
        var git_ref: ?[]const u8 = null;
        while (it.next()) |kw| {
            if (std.mem.eql(u8, kw, "as")) {
                if (alias != null) return self.fail(line_no, 1, "duplicate alias in require entry");
                const a = it.next() orelse return self.fail(line_no, 1, "'as' in require requires an alias name");
                if (!validAliasName(a)) return self.fail(line_no, 1, "invalid alias name in require");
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
        try requires.append(self.allocator, .{ .module = module, .version = version, .alias = alias, .git_url = git_url, .git_ref = git_ref });
        if (alias) |a| {
            try aliases.append(self.allocator, .{ .name = a, .module = module, .version = version });
        }
    }

    fn parseAliasLine(self: *Parser, it: anytype, line_no: u32, aliases: *std.ArrayList(Alias)) error{ Invalid, OutOfMemory }!void {
        const name = it.next() orelse return self.fail(line_no, 1, "alias entry requires a name");
        if (!validAliasName(name)) return self.fail(line_no, 1, "invalid alias name");
        const eq = it.next() orelse return self.fail(line_no, 1, "alias entry requires '='");
        if (!std.mem.eql(u8, eq, "=")) return self.fail(line_no, 1, "alias entry requires '='");
        const module = it.next() orelse return self.fail(line_no, 1, "alias entry requires a module path");
        if (!validModulePath(module)) return self.fail(line_no, 1, "invalid module path in alias");
        const version = it.next() orelse return self.fail(line_no, 1, "alias entry requires a version");
        if (it.next() != null) return self.fail(line_no, 1, "unexpected tokens after alias entry");
        try aliases.append(self.allocator, .{ .name = name, .module = module, .version = version });
    }

    pub fn parse(self: *Parser, source: []const u8) error{ Invalid, OutOfMemory }!Manifest {
        var module_path: ?[]const u8 = null;
        var version: ?[]const u8 = null;
        var requires: std.ArrayList(Require) = .empty;
        var explicit_aliases: std.ArrayList(Alias) = .empty;
        var all_aliases: std.ArrayList(Alias) = .empty;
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
                if (block == .require) {
                    // Rebuild an iterator starting at the first token.
                    var full = std.mem.tokenizeAny(u8, line, " \t");
                    try self.parseRequireLine(&full, line_no, &requires, &all_aliases);
                } else {
                    var full = std.mem.tokenizeAny(u8, line, " \t");
                    try self.parseAliasLine(&full, line_no, &explicit_aliases);
                }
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
                    try self.parseRequireLine(&full, line_no, &requires, &all_aliases);
                }
            } else if (std.mem.eql(u8, keyword, "alias")) {
                const first = it.next() orelse return self.fail(line_no, 1, "alias directive requires a name");
                if (std.mem.eql(u8, first, "(")) {
                    if (it.next() != null) return self.fail(line_no, 1, "unexpected tokens after alias '('");
                    block = .alias;
                } else {
                    var full = std.mem.tokenizeAny(u8, line, " \t");
                    _ = full.next();
                    try self.parseAliasLine(&full, line_no, &explicit_aliases);
                }
            } else {
                return self.fail(line_no, 1, "unsupported klang.mod directive (supported: module, version, require, alias)");
            }
        }
        if (block != .none) return self.fail(line_no, 1, "unterminated dependency block: expected ')'");
        if (module_path == null) return self.fail(1, 1, "klang.mod must declare a module path");
        if (version == null) return self.fail(1, 1, "klang.mod must declare a version");

        // Validate requires: second require for same module must use alias; no duplicate module+version.
        var module_counts: std.StringHashMapUnmanaged(usize) = .empty;
        defer module_counts.deinit(self.allocator);
        for (requires.items, 0..) |req, ri| {
            const prev_count = module_counts.get(req.module) orelse 0;
            if (prev_count > 0 and req.alias == null) {
                return self.fail(1, 1, "second require for a module must use 'as alias'");
            }
            try module_counts.put(self.allocator, req.module, prev_count + 1);
            for (requires.items[0..ri]) |prev| {
                if (std.mem.eql(u8, prev.module, req.module) and std.mem.eql(u8, prev.version, req.version)) {
                    return self.fail(1, 1, "duplicate require entry for module and version");
                }
            }
            if (req.alias) |a| {
                if (std.mem.eql(u8, a, artifactName(req.module))) {
                    return self.fail(1, 1, "alias must differ from module path last segment");
                }
            }
        }

        // Validate explicit aliases refer to a required module+version and do not collide.
        for (explicit_aliases.items) |al| {
            var found = false;
            for (requires.items) |req| {
                if (std.mem.eql(u8, req.module, al.module) and std.mem.eql(u8, req.version, al.version)) {
                    found = true;
                    break;
                }
            }
            if (!found) return self.fail(1, 1, "alias refers to a module version that is not required");
            if (std.mem.eql(u8, al.name, artifactName(al.module))) {
                return self.fail(1, 1, "alias must differ from module path last segment");
            }
            for (all_aliases.items) |existing| {
                if (std.mem.eql(u8, existing.name, al.name)) {
                    return self.fail(1, 1, "duplicate alias name");
                }
            }
            try all_aliases.append(self.allocator, al);
        }
        for (all_aliases.items, 0..) |al, ai| {
            for (all_aliases.items[0..ai]) |prev| {
                if (std.mem.eql(u8, prev.name, al.name)) return self.fail(1, 1, "duplicate alias name");
            }
        }

        return .{
            .module_path = module_path.?,
            .version = version.?,
            .requires = try requires.toOwnedSlice(self.allocator),
            .aliases = try all_aliases.toOwnedSlice(self.allocator),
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
    var explicit_count: usize = 0;
    for (manifest.aliases) |al| {
        var is_req_alias = false;
        for (manifest.requires) |req| {
            if (req.alias) |ra| {
                if (std.mem.eql(u8, ra, al.name)) {
                    is_req_alias = true;
                    break;
                }
            }
        }
        if (!is_req_alias) explicit_count += 1;
    }
    if (explicit_count > 0) {
        try out.appendSlice(allocator, "alias (\n");
        for (manifest.aliases) |al| {
            var is_req_alias = false;
            for (manifest.requires) |req| {
                if (req.alias) |ra| {
                    if (std.mem.eql(u8, ra, al.name)) {
                        is_req_alias = true;
                        break;
                    }
                }
            }
            if (!is_req_alias) {
                try out.print(allocator, "    {s} = {s} {s}\n", .{ al.name, al.module, al.version });
            }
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
        \\alias (
        \\    net = github.com/user1/http v1.2.3
        \\)
        \\
    );
    const rendered = try render(std.testing.allocator, manifest);
    defer std.testing.allocator.free(rendered);
    var p2 = Parser{};
    const reparsed = try p2.parse(rendered);
    try std.testing.expectEqual(@as(usize, 2), reparsed.requires.len);
    try std.testing.expectEqual(@as(usize, 2), reparsed.aliases.len);
    try std.testing.expectEqualStrings("net", reparsed.aliases[1].name);
}

test "parse klang.mod require and alias" {
    var p = Parser{};
    const manifest = try p.parse(
        \\module github.com/user1/myapp
        \\version v1.0.0
        \\require (
        \\    github.com/user1/http v1.2.3
        \\    github.com/user1/http v2.0.0 as http2
        \\)
        \\alias (
        \\    net = github.com/user1/http v1.2.3
        \\)
        \\
    );
    try std.testing.expectEqual(@as(usize, 2), manifest.requires.len);
    try std.testing.expectEqualStrings("github.com/user1/http", manifest.requires[0].module);
    try std.testing.expectEqualStrings("v1.2.3", manifest.requires[0].version);
    try std.testing.expect(manifest.requires[0].alias == null);
    try std.testing.expectEqualStrings("http2", manifest.requires[1].alias.?);
    try std.testing.expectEqual(@as(usize, 2), manifest.aliases.len);
    try std.testing.expectEqualStrings("http2", manifest.aliases[0].name);
    try std.testing.expectEqualStrings("net", manifest.aliases[1].name);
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

    var p2 = Parser{};
    try std.testing.expectError(error.Invalid, p2.parse(
        \\module a/b
        \\version v1.0.0
        \\require (
        \\    github.com/x/y v1.0.0 as y
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("alias must differ from module path last segment", p2.diagnostic.?.message);

    var p3 = Parser{};
    try std.testing.expectError(error.Invalid, p3.parse(
        \\module a/b
        \\version v1.0.0
        \\alias (
        \\    net = github.com/x/y v1.0.0
        \\)
        \\
    ));
    try std.testing.expectEqualStrings("alias refers to a module version that is not required", p3.diagnostic.?.message);

    var p4 = Parser{};
    try std.testing.expectError(error.Invalid, p4.parse("module a/b\nversion v1.0.0\nunsupported x\n"));
    try std.testing.expectEqualStrings(
        "unsupported klang.mod directive (supported: module, version, require, alias)",
        p4.diagnostic.?.message,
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
