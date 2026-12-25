const std = @import("std");
const lock = @import("lock.zig");
const snapshot = @import("std_snapshot");

pub const module_path = "github.com/xinshenglife/klang_std";
pub const version = "v1.0.0";

pub const manifest_source = snapshot.manifest_source;
pub const prelude_source = snapshot.prelude_source;
pub const string_source = snapshot.string_source;
pub const iter_source = snapshot.iter_source;
pub const array_list_source = snapshot.array_list_source;
pub const mem_source = snapshot.mem_source;

pub const SnapshotFile = struct {
    rel_path: []const u8,
    source: []const u8,
};

pub const files = [_]SnapshotFile{
    .{ .rel_path = "array_list.klang", .source = array_list_source },
    .{ .rel_path = "iter.klang", .source = iter_source },
    .{ .rel_path = "klang.mod", .source = manifest_source },
    .{ .rel_path = "mem.klang", .source = mem_source },
    .{ .rel_path = "prelude.klang", .source = prelude_source },
    .{ .rel_path = "string.klang", .source = string_source },
};

pub fn isLockedModulePath(path: []const u8) bool {
    return std.mem.eql(u8, path, module_path) or std.mem.eql(u8, path, "std") or std.mem.eql(u8, path, "klang_std");
}

pub fn snapshotHash(allocator: std.mem.Allocator) ![]const u8 {
    var entries: [files.len]lock.FileEntry = undefined;
    for (files, 0..) |f, i| {
        entries[i] = .{ .rel_path = f.rel_path, .content = f.source };
    }
    return lock.hashFiles(allocator, &entries);
}

test "stdlib snapshot metadata and isolation guard" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqualStrings("module github.com/xinshenglife/klang_std\nversion v1.0.0\n", manifest_source);
    try std.testing.expect(std.mem.indexOf(u8, prelude_source, "pub fn Result") != null);
    try std.testing.expect(std.mem.indexOf(u8, prelude_source, "pub fn __klang_std_optional_map(") != null);
    try std.testing.expect(std.mem.indexOf(u8, prelude_source, "pub fn __klang_std_result_context(") != null);
    try std.testing.expect(std.mem.indexOf(u8, string_source, "pub fn __klang_std_string_trim(") != null);
    try std.testing.expect(std.mem.indexOf(u8, string_source, "pub fn __klang_std_string_index_of(") != null);
    try std.testing.expect(std.mem.indexOf(u8, iter_source, "pub fn __klang_std_iter_fold(") != null);
    try std.testing.expect(std.mem.indexOf(u8, iter_source, "pub fn __klang_std_iter_nth(") != null);
    try std.testing.expect(std.mem.indexOf(u8, iter_source, "pub fn __klang_std_iter_to_slice(") != null);
    try std.testing.expect(std.mem.indexOf(u8, array_list_source, "pub fn __klang_std_array_list_pop(") != null);
    try std.testing.expect(std.mem.indexOf(u8, array_list_source, "pub fn __klang_std_array_list_unmanaged_pop(") != null);
    try std.testing.expect(std.mem.indexOf(u8, mem_source, "pub fn __klang_std_mem_Allocator_alloc(") != null);
    try std.testing.expect(std.mem.indexOf(u8, mem_source, "pub fn __klang_std_mem_Allocator_realloc(") != null);
    const h1 = try snapshotHash(arena);
    const h2 = try snapshotHash(arena);
    try std.testing.expect(std.mem.startsWith(u8, h1, "h1:"));
    try std.testing.expectEqualStrings(h1, h2);
    try std.testing.expect(isLockedModulePath("github.com/xinshenglife/klang_std"));
    try std.testing.expect(isLockedModulePath("std"));
    try std.testing.expect(isLockedModulePath("klang_std"));
    try std.testing.expect(!isLockedModulePath("github.com/user1/http"));
}
