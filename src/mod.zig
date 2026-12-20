const std = @import("std");

pub const Diagnostic = struct {
    line: u32,
    col: u32,
    message: []const u8,
};

pub const Manifest = struct {
    module_path: []const u8,
    version: []const u8,
};

fn stripComment(line: []const u8) []const u8 {
    if (std.mem.indexOf(u8, line, "//")) |idx| return line[0..idx];
    return line;
}

fn validModulePath(value: []const u8) bool {
    if (value.len == 0) return false;
    if (value[0] == '/' or value[value.len - 1] == '/') return false;
    if (std.mem.indexOf(u8, value, "//") != null) return false;
    return true;
}

pub fn artifactName(module_path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, module_path, '/')) |idx| {
        return module_path[idx + 1 ..];
    }
    return module_path;
}

pub const Parser = struct {
    diagnostic: ?Diagnostic = null,

    fn fail(self: *Parser, line: u32, col: u32, message: []const u8) error{Invalid} {
        self.diagnostic = .{ .line = line, .col = col, .message = message };
        return error.Invalid;
    }

    pub fn parse(self: *Parser, source: []const u8) error{Invalid}!Manifest {
        var module_path: ?[]const u8 = null;
        var version: ?[]const u8 = null;
        var line_no: u32 = 0;
        var lines = std.mem.splitScalar(u8, source, '\n');
        while (lines.next()) |raw_line| {
            line_no += 1;
            const no_cr = std.mem.trimEnd(u8, raw_line, "\r");
            const code = stripComment(no_cr);
            const line = std.mem.trim(u8, code, " \t");
            if (line.len == 0) continue;
            var it = std.mem.tokenizeAny(u8, line, " \t");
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
            } else {
                return self.fail(line_no, 1, "unsupported klang.mod directive in milestone 1 (supported: module, version)");
            }
        }
        if (module_path == null) return self.fail(1, 1, "klang.mod must declare a module path");
        if (version == null) return self.fail(1, 1, "klang.mod must declare a version");
        return .{ .module_path = module_path.?, .version = version.? };
    }
};

test "parse klang.mod" {
    var p = Parser{};
    const manifest = try p.parse("// manifest\nmodule github.com/user1/myapp\nversion v1.0.0 // current\n");
    try std.testing.expectEqualStrings("github.com/user1/myapp", manifest.module_path);
    try std.testing.expectEqualStrings("v1.0.0", manifest.version);
    try std.testing.expectEqualStrings("myapp", artifactName(manifest.module_path));
}

test "reject unsupported klang.mod directive" {
    var p = Parser{};
    try std.testing.expectError(error.Invalid, p.parse("module a/b\nversion v1.0.0\nrequire (x)\n"));
    try std.testing.expectEqualStrings(
        "unsupported klang.mod directive in milestone 1 (supported: module, version)",
        p.diagnostic.?.message,
    );
    try std.testing.expectEqual(@as(u32, 3), p.diagnostic.?.line);
}

test "reject missing module" {
    var p = Parser{};
    try std.testing.expectError(error.Invalid, p.parse("version v1.0.0\n"));
    try std.testing.expectEqualStrings("klang.mod must declare a module path", p.diagnostic.?.message);
}
