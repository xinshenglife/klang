const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

pub const PackageResult = struct {
    archive_path: []const u8,
    checksum_path: []const u8,
    digest_hex: []const u8,
};

const max_package_file_bytes: usize = 256 * 1024 * 1024;

fn normalizeSlash(alloc: std.mem.Allocator, path: []const u8) ![]const u8 {
    const out = try alloc.dupe(u8, path);
    for (out) |*c| {
        if (c.* == '\\') c.* = '/';
    }
    return out;
}

fn shouldSkipExamplePath(rel: []const u8) bool {
    var it = std.mem.splitScalar(u8, rel, '/');
    while (it.next()) |seg| {
        if (seg.len == 0) continue;
        if (seg[0] == '.') return true;
        if (std.mem.eql(u8, seg, "zig-out")) return true;
    }
    return false;
}

fn collectExampleFiles(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    root: []const u8,
    out: *std.ArrayList([]const u8),
) !void {
    var dir = cwd_dir.openDir(io, root, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);
    var walker = try dir.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const rel = try normalizeSlash(arena, entry.path);
        if (shouldSkipExamplePath(rel)) continue;
        try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ root, rel }));
    }
}

fn setOctal(field: []u8, value: u64) void {
    @memset(field, '0');
    field[field.len - 1] = 0;
    var v = value;
    var i = field.len - 1;
    while (i > 0) {
        i -= 1;
        field[i] = '0' + @as(u8, @intCast(v & 7));
        v >>= 3;
    }
}

const TarSink = struct {
    writer: *Io.Writer,
    sha: *std.crypto.hash.sha2.Sha256,

    fn write(self: *TarSink, data: []const u8) !void {
        try self.writer.writeAll(data);
        self.sha.update(data);
    }
};

fn writeTarEntry(sink: *TarSink, archive_name: []const u8, content: []const u8) !void {
    if (archive_name.len == 0 or archive_name.len > 100) return error.NameTooLong;
    var header: [512]u8 = undefined;
    @memset(&header, 0);
    @memcpy(header[0..archive_name.len], archive_name);
    setOctal(header[100..108], 0o644);
    setOctal(header[108..116], 0);
    setOctal(header[116..124], 0);
    setOctal(header[124..136], content.len);
    setOctal(header[136..148], 0);
    @memset(header[148..156], ' ');
    header[156] = '0';
    @memcpy(header[257..263], "ustar\x00");
    @memcpy(header[263..265], "00");
    var sum: u64 = 0;
    for (header) |b| sum += b;
    var v = sum;
    var i: usize = 6;
    while (i > 0) {
        i -= 1;
        header[148 + i] = '0' + @as(u8, @intCast(v & 7));
        v >>= 3;
    }
    header[154] = 0;
    header[155] = ' ';
    try sink.write(&header);
    try sink.write(content);
    const pad = (512 - (content.len % 512)) % 512;
    if (pad > 0) {
        var zeros: [512]u8 = undefined;
        @memset(&zeros, 0);
        try sink.write(zeros[0..pad]);
    }
}

fn addCwdFile(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    sink: *TarSink,
    prefix: []const u8,
    src_path: []const u8,
    archive_rel: []const u8,
) !void {
    const data = try cwd_dir.readFileAlloc(io, src_path, arena, .limited(max_package_file_bytes));
    const archive_name = try std.fmt.allocPrint(arena, "{s}/{s}", .{ prefix, archive_rel });
    try writeTarEntry(sink, archive_name, data);
}

fn hexLower(alloc: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const digits = "0123456789abcdef";
    const out = try alloc.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0f];
    }
    return out;
}

pub fn createPackage(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    version: []const u8,
    bin_dir: []const u8,
    out_dir: []const u8,
) !PackageResult {
    const prefix = try std.fmt.allocPrint(arena, "klang-{s}", .{version});
    const os_name = @tagName(builtin.os.tag);
    const arch_name = @tagName(builtin.cpu.arch);
    const archive_name = try std.fmt.allocPrint(arena, "klang-{s}-{s}-{s}.tar", .{ version, os_name, arch_name });
    const archive_path = try std.fs.path.join(arena, &.{ out_dir, archive_name });
    const checksum_path = try std.fmt.allocPrint(arena, "{s}.sha256", .{archive_path});

    cwd_dir.createDirPath(io, out_dir) catch |err| return err;
    var file = try cwd_dir.createFile(io, archive_path, .{});
    defer file.close(io);
    var write_buf: [64 * 1024]u8 = undefined;
    var file_writer = file.writer(io, &write_buf);
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    var sink = TarSink{ .writer = &file_writer.interface, .sha = &sha };

    const bin_name = if (builtin.os.tag == .windows) "klang.exe" else "klang";
    const bin_src = try std.fs.path.join(arena, &.{ bin_dir, bin_name });
    _ = cwd_dir.statFile(io, bin_src, .{}) catch return error.MissingBinary;
    try addCwdFile(arena, io, cwd_dir, &sink, prefix, bin_src, try std.fmt.allocPrint(arena, "bin/{s}", .{bin_name}));

    const dll_src = try std.fs.path.join(arena, &.{ bin_dir, "LLVM-C.dll" });
    if (cwd_dir.statFile(io, dll_src, .{})) |_| {
        try addCwdFile(arena, io, cwd_dir, &sink, prefix, dll_src, "bin/LLVM-C.dll");
    } else |_| {}

    try addCwdFile(arena, io, cwd_dir, &sink, prefix, "README.md", "README.md");
    try addCwdFile(arena, io, cwd_dir, &sink, prefix, "AGENTS.md", "AGENTS.md");
    try addCwdFile(arena, io, cwd_dir, &sink, prefix, "docs/spec-v1.1.md", "docs/spec-v1.1.md");

    var example_files: std.ArrayList([]const u8) = .empty;
    try collectExampleFiles(arena, io, cwd_dir, "examples", &example_files);
    std.mem.sort([]const u8, example_files.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    for (example_files.items) |path| {
        try addCwdFile(arena, io, cwd_dir, &sink, prefix, path, path);
    }

    const version_text = try std.fmt.allocPrint(arena, "klang {s}\n", .{version});
    try writeTarEntry(&sink, try std.fmt.allocPrint(arena, "{s}/VERSION", .{prefix}), version_text);
    var zeros: [1024]u8 = undefined;
    @memset(&zeros, 0);
    try sink.write(&zeros);
    try file_writer.interface.flush();

    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    sha.final(&digest);
    const digest_hex = try hexLower(arena, &digest);
    const checksum_text = try std.fmt.allocPrint(arena, "{s}  {s}\n", .{ digest_hex, archive_name });
    try cwd_dir.writeFile(io, .{ .sub_path = checksum_path, .data = checksum_text });
    return .{ .archive_path = archive_path, .checksum_path = checksum_path, .digest_hex = digest_hex };
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const bin_dir = if (args.len > 1) args[1] else "zig-out/bin";
    const out_dir = if (args.len > 2) args[2] else "dist";
    const version = if (args.len > 3) args[3] else "0.1.0-dev";
    const result = createPackage(arena, io, Io.Dir.cwd(), version, bin_dir, out_dir) catch |err| {
        std.debug.print("error: package failed: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
    std.debug.print("created {s}\nsha256 {s}\n", .{ result.archive_path, result.digest_hex });
}

fn testWriteFile(io: Io, dir: Io.Dir, path: []const u8, data: []const u8) !void {
    if (std.fs.path.dirname(path)) |parent| try dir.createDirPath(io, parent);
    try dir.writeFile(io, .{ .sub_path = path, .data = data });
}

test "package archive creation and checksum" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const bin_rel = if (builtin.os.tag == .windows) "zig-out/bin/klang.exe" else "zig-out/bin/klang";
    try testWriteFile(io, tmp.dir, bin_rel, "fake-klang-binary");
    try testWriteFile(io, tmp.dir, "zig-out/bin/LLVM-C.dll", "fake-dll");
    try testWriteFile(io, tmp.dir, "README.md", "# klang\n");
    try testWriteFile(io, tmp.dir, "AGENTS.md", "# agents\n");
    try testWriteFile(io, tmp.dir, "docs/spec-v1.1.md", "# spec\n");
    try testWriteFile(io, tmp.dir, "examples/hello/klang.mod", "module hello\nversion v1.0.0\n");
    try testWriteFile(io, tmp.dir, "examples/hello/main.klang", "fn main() void {}\n");

    const res = try createPackage(arena, io, tmp.dir, "0.1.0-dev", "zig-out/bin", "dist");
    const tar = try tmp.dir.readFileAlloc(io, res.archive_path, arena, .limited(1 << 20));
    try std.testing.expect(tar.len >= 1024);
    try std.testing.expect(tar.len % 512 == 0);

    var seen_version = false;
    var seen_binary = false;
    var seen_readme = false;
    var pos: usize = 0;
    while (pos + 512 <= tar.len) {
        const block = tar[pos .. pos + 512];
        var all_zero = true;
        for (block) |b| {
            if (b != 0) {
                all_zero = false;
                break;
            }
        }
        if (all_zero) break;
        const name = std.mem.sliceTo(block[0..100], 0);
        const size_text = std.mem.sliceTo(block[124..136], 0);
        const size = try std.fmt.parseInt(usize, size_text, 8);
        pos += 512;
        const content = tar[pos .. pos + size];
        if (std.mem.endsWith(u8, name, "/VERSION")) {
            seen_version = true;
            try std.testing.expectEqualStrings("klang 0.1.0-dev\n", content);
        }
        if (std.mem.endsWith(u8, name, "/README.md")) {
            seen_readme = true;
            try std.testing.expectEqualStrings("# klang\n", content);
        }
        if (std.mem.endsWith(u8, name, "/bin/klang.exe") or std.mem.endsWith(u8, name, "/bin/klang")) {
            seen_binary = true;
            try std.testing.expectEqualStrings("fake-klang-binary", content);
        }
        pos += ((size + 511) / 512) * 512;
    }
    try std.testing.expect(seen_version);
    try std.testing.expect(seen_binary);
    try std.testing.expect(seen_readme);

    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    sha.update(tar);
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    sha.final(&digest);
    const digest_hex = try hexLower(arena, &digest);
    try std.testing.expectEqualStrings(digest_hex, res.digest_hex);
    const checksum_text = try tmp.dir.readFileAlloc(io, res.checksum_path, arena, .limited(1 << 20));
    try std.testing.expect(std.mem.startsWith(u8, checksum_text, digest_hex));
}

test "package rejects missing binary" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try std.testing.expectError(error.MissingBinary, createPackage(arena, io, tmp.dir, "0.1.0-dev", "zig-out/bin", "dist"));
}
