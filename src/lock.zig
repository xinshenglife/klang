const std = @import("std");

pub const LockRequire = struct {
    module: []const u8,
    version: []const u8,
    hash: []const u8,
};

pub const Lock = struct {
    version: u32 = 1,
    module_path: []const u8,
    module_version: []const u8,
    requires: []const LockRequire = &.{},
};

pub const FileEntry = struct {
    rel_path: []const u8,
    content: []const u8,
};

pub fn hashFiles(arena: std.mem.Allocator, files: []const FileEntry) ![]const u8 {
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    for (files) |f| {
        sha.update(f.rel_path);
        sha.update(&[_]u8{0});
        sha.update(f.content);
        sha.update(&[_]u8{0});
    }
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    sha.final(&digest);
    const hex = std.fmt.bytesToHex(digest, .lower);
    return try std.fmt.allocPrint(arena, "h1:{s}", .{hex});
}

pub fn render(arena: std.mem.Allocator, lock: Lock) ![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    try buf.appendSlice(arena, "version 1\n\n");
    try buf.print(arena, "module {s} {s}\n\n", .{ lock.module_path, lock.module_version });
    try buf.appendSlice(arena, "require (\n");
    for (lock.requires) |req| {
        try buf.print(arena, "    {s} {s} {s}\n", .{ req.module, req.version, req.hash });
    }
    try buf.appendSlice(arena, ")\n");
    return buf.toOwnedSlice(arena);
}

pub fn parse(arena: std.mem.Allocator, source: []const u8) !?Lock {
    var version: ?u32 = null;
    var module_path: ?[]const u8 = null;
    var module_version: ?[]const u8 = null;
    var requires: std.ArrayList(LockRequire) = .empty;
    var in_require = false;
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw_line| {
        const no_cr = std.mem.trimEnd(u8, raw_line, "\r");
        const line = std.mem.trim(u8, no_cr, " \t");
        if (line.len == 0) continue;
        var it = std.mem.tokenizeAny(u8, line, " \t");
        const first = it.next() orelse continue;
        if (in_require) {
            if (std.mem.eql(u8, first, ")")) {
                if (it.next() != null) return null;
                in_require = false;
                continue;
            }
            const module = first;
            const ver = it.next() orelse return null;
            const hash = it.next() orelse return null;
            if (it.next() != null) return null;
            try requires.append(arena, .{ .module = module, .version = ver, .hash = hash });
            continue;
        }
        if (std.mem.eql(u8, first, "version")) {
            const v = it.next() orelse return null;
            if (it.next() != null) return null;
            if (version != null) return null;
            version = std.fmt.parseInt(u32, v, 10) catch return null;
        } else if (std.mem.eql(u8, first, "module")) {
            const mod = it.next() orelse return null;
            const ver = it.next() orelse return null;
            if (it.next() != null) return null;
            if (module_path != null) return null;
            module_path = mod;
            module_version = ver;
        } else if (std.mem.eql(u8, first, "require")) {
            const open = it.next() orelse return null;
            if (!std.mem.eql(u8, open, "(")) return null;
            if (it.next() != null) return null;
            in_require = true;
        } else {
            return null;
        }
    }
    if (in_require) return null;
    if (version == null or version.? != 1) return null;
    if (module_path == null or module_version == null) return null;
    return .{
        .version = 1,
        .module_path = module_path.?,
        .module_version = module_version.?,
        .requires = try requires.toOwnedSlice(arena),
    };
}

test "render and parse klang.lock" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = try render(arena, .{
        .module_path = "github.com/user1/app",
        .module_version = "v1.0.0",
        .requires = &.{
            .{ .module = "github.com/user1/http", .version = "v1.2.3", .hash = "h1:abc" },
        },
    });
    const lock = (try parse(arena, text)).?;
    try std.testing.expectEqualStrings("github.com/user1/app", lock.module_path);
    try std.testing.expectEqualStrings("v1.0.0", lock.module_version);
    try std.testing.expectEqual(@as(usize, 1), lock.requires.len);
    try std.testing.expectEqualStrings("h1:abc", lock.requires[0].hash);
}
