const std = @import("std");
const Io = std.Io;
const mod = @import("mod.zig");

pub const max_bundle_bytes: usize = 64 * 1024 * 1024;

pub const BundleFile = struct {
    path: []const u8,
    content: []const u8,
};

fn trimUrl(url: []const u8) []const u8 {
    return std.mem.trimEnd(u8, url, "/");
}

pub fn packageUrl(alloc: std.mem.Allocator, base: []const u8, module: []const u8, version: []const u8, suffix: []const u8) ![]const u8 {
    return std.fmt.allocPrint(alloc, "{s}/mod/{s}/@v/{s}{s}", .{ trimUrl(base), module, version, suffix });
}

pub fn versionsUrl(alloc: std.mem.Allocator, base: []const u8, module: []const u8) ![]const u8 {
    return std.fmt.allocPrint(alloc, "{s}/mod/{s}/versions", .{ trimUrl(base), module });
}

pub fn versionsSigUrl(alloc: std.mem.Allocator, base: []const u8, module: []const u8) ![]const u8 {
    return std.fmt.allocPrint(alloc, "{s}/mod/{s}/versions.sig", .{ trimUrl(base), module });
}

pub fn httpGet(alloc: std.mem.Allocator, io: Io, url: []const u8, err_out: *[]const u8) ?[]u8 {
    var client = std.http.Client{ .allocator = alloc, .io = io };
    defer client.deinit();
    var aw: std.Io.Writer.Allocating = .init(alloc);
    defer aw.deinit();
    const res = client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &aw.writer,
        .keep_alive = false,
    }) catch |err| {
        err_out.* = std.fmt.allocPrint(alloc, "HTTP request failed for '{s}': {s}", .{ url, @errorName(err) }) catch "HTTP request failed";
        return null;
    };
    if (res.status != .ok) {
        err_out.* = std.fmt.allocPrint(alloc, "HTTP status {s} for '{s}'", .{ @tagName(res.status), url }) catch "HTTP request failed";
        return null;
    }
    const written = aw.written();
    if (written.len > max_bundle_bytes) {
        err_out.* = "package response too large";
        return null;
    }
    return alloc.dupe(u8, written) catch {
        err_out.* = "out of memory";
        return null;
    };
}

fn hexVal(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    if (c >= 'A' and c <= 'F') return c - 'A' + 10;
    return null;
}

fn hexDecodeFixed(comptime N: usize, text: []const u8) ?[N]u8 {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (trimmed.len != N * 2) return null;
    var out: [N]u8 = undefined;
    var i: usize = 0;
    while (i < N) : (i += 1) {
        const hi = hexVal(trimmed[i * 2]) orelse return null;
        const lo = hexVal(trimmed[i * 2 + 1]) orelse return null;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

pub fn verifySignature(bundle: []const u8, sig_hex: []const u8, pubkey_hex: []const u8) bool {
    const pk_bytes = hexDecodeFixed(32, pubkey_hex) orelse return false;
    const sig_bytes = hexDecodeFixed(64, sig_hex) orelse return false;
    const pk = std.crypto.sign.Ed25519.PublicKey.fromBytes(pk_bytes) catch return false;
    const sig = std.crypto.sign.Ed25519.Signature.fromBytes(sig_bytes);
    sig.verify(bundle, pk) catch return false;
    return true;
}

fn validBundlePath(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or path[path.len - 1] == '/') return false;
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        for (part) |c| {
            if (c == '\\' or c < 0x20) return false;
        }
    }
    return true;
}

fn readLine(data: []const u8, pos: *usize) ?[]const u8 {
    if (pos.* >= data.len) return null;
    const start = pos.*;
    const end = std.mem.indexOfScalarPos(u8, data, start, '\n') orelse return null;
    pos.* = end + 1;
    const line = data[start..end];
    return std.mem.trimEnd(u8, line, "\r");
}

pub fn parseBundle(alloc: std.mem.Allocator, data: []const u8, err_out: *[]const u8) ?[]BundleFile {
    var pos: usize = 0;
    const header = readLine(data, &pos) orelse {
        err_out.* = "invalid package bundle: missing header";
        return null;
    };
    if (!std.mem.eql(u8, header, "KLANGPKG1")) {
        err_out.* = "invalid package bundle: unsupported header";
        return null;
    }
    const count_line = readLine(data, &pos) orelse {
        err_out.* = "invalid package bundle: missing file count";
        return null;
    };
    const count = std.fmt.parseInt(usize, std.mem.trim(u8, count_line, " \t"), 10) catch {
        err_out.* = "invalid package bundle: bad file count";
        return null;
    };
    var files: std.ArrayList(BundleFile) = .empty;
    var fi: usize = 0;
    while (fi < count) : (fi += 1) {
        const size_line = readLine(data, &pos) orelse {
            err_out.* = "invalid package bundle: missing entry header";
            return null;
        };
        var sizes = std.mem.tokenizeAny(u8, size_line, " \t");
        const path_len_s = sizes.next() orelse {
            err_out.* = "invalid package bundle: missing path length";
            return null;
        };
        const content_len_s = sizes.next() orelse {
            err_out.* = "invalid package bundle: missing content length";
            return null;
        };
        if (sizes.next() != null) {
            err_out.* = "invalid package bundle: extra entry header tokens";
            return null;
        }
        const path_len = std.fmt.parseInt(usize, path_len_s, 10) catch {
            err_out.* = "invalid package bundle: bad path length";
            return null;
        };
        const content_len = std.fmt.parseInt(usize, content_len_s, 10) catch {
            err_out.* = "invalid package bundle: bad content length";
            return null;
        };
        if (pos + path_len + content_len > data.len) {
            err_out.* = "invalid package bundle: truncated entry";
            return null;
        }
        const path = data[pos .. pos + path_len];
        pos += path_len;
        const content = data[pos .. pos + content_len];
        pos += content_len;
        if (!validBundlePath(path)) {
            err_out.* = "invalid package bundle: unsafe file path";
            return null;
        }
        for (files.items) |existing| {
            if (std.mem.eql(u8, existing.path, path)) {
                err_out.* = "invalid package bundle: duplicate file path";
                return null;
            }
        }
        files.append(alloc, .{ .path = path, .content = content }) catch {
            err_out.* = "out of memory";
            return null;
        };
    }
    if (pos != data.len) {
        err_out.* = "invalid package bundle: trailing bytes";
        return null;
    }
    return files.toOwnedSlice(alloc) catch {
        err_out.* = "out of memory";
        return null;
    };
}

pub fn findBundleFile(files: []const BundleFile, path: []const u8) ?[]const u8 {
    for (files) |f| {
        if (std.mem.eql(u8, f.path, path)) return f.content;
    }
    return null;
}

pub fn validateAndExtract(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    klang_path: []const u8,
    module: []const u8,
    version: []const u8,
    bundle: []const u8,
    sig_hex: []const u8,
    pubkey_hex: []const u8,
) !bool {
    if (!verifySignature(bundle, sig_hex, pubkey_hex)) {
        try stderr.print("error: package signature verification failed for '{s}@{s}'\n", .{ module, version });
        return false;
    }
    var bundle_err: []const u8 = "";
    const files = parseBundle(arena, bundle, &bundle_err) orelse {
        try stderr.print("error: {s} for '{s}@{s}'\n", .{ bundle_err, module, version });
        return false;
    };
    const manifest_source = findBundleFile(files, "klang.mod") orelse {
        try stderr.print("error: missing klang.mod in package '{s}@{s}'\n", .{ module, version });
        return false;
    };
    var mp = mod.Parser{ .allocator = arena };
    const manifest = mp.parse(manifest_source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => {
            const d = mp.diagnostic.?;
            try stderr.print("package '{s}@{s}' klang.mod:{d}:{d}: error: {s}\n", .{ module, version, d.line, d.col, d.message });
            return false;
        },
    };
    if (!std.mem.eql(u8, manifest.module_path, module) or !std.mem.eql(u8, manifest.version, version)) {
        try stderr.print("error: package manifest mismatch for '{s}@{s}'\n", .{ module, version });
        return false;
    }
    const version_dir = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", module, version });
    cwd_dir.createDirPath(io, version_dir) catch |err| {
        try stderr.print("error: cannot create package cache directory for '{s}@{s}': {s}\n", .{ module, version, @errorName(err) });
        return false;
    };
    for (files) |f| {
        const dest = try std.fs.path.join(arena, &.{ version_dir, f.path });
        if (std.fs.path.dirname(dest)) |parent| {
            cwd_dir.createDirPath(io, parent) catch |err| {
                try stderr.print("error: cannot create package cache directory for '{s}@{s}': {s}\n", .{ module, version, @errorName(err) });
                return false;
            };
        }
        cwd_dir.writeFile(io, .{ .sub_path = dest, .data = f.content }) catch |err| {
            try stderr.print("error: cannot write package cache file for '{s}@{s}': {s}\n", .{ module, version, @errorName(err) });
            return false;
        };
    }
    return true;
}

pub fn downloadPackageBytes(
    alloc: std.mem.Allocator,
    io: Io,
    base_url: []const u8,
    module: []const u8,
    version: []const u8,
    out_bundle: *?[]u8,
    out_sig: *?[]u8,
    err_out: *[]const u8,
) bool {
    const bundle_url = packageUrl(alloc, base_url, module, version, ".klpkg") catch {
        err_out.* = "out of memory";
        return false;
    };
    defer alloc.free(bundle_url);
    const sig_url = packageUrl(alloc, base_url, module, version, ".sig") catch {
        err_out.* = "out of memory";
        return false;
    };
    defer alloc.free(sig_url);
    var local_err: []const u8 = "";
    const bundle = httpGet(alloc, io, bundle_url, &local_err) orelse {
        err_out.* = local_err;
        return false;
    };
    out_bundle.* = bundle;
    const sig = httpGet(alloc, io, sig_url, &local_err) orelse {
        err_out.* = local_err;
        return false;
    };
    out_sig.* = sig;
    return true;
}

pub fn fetchPackageToCache(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    klang_path: []const u8,
    module: []const u8,
    version: []const u8,
    base_url: []const u8,
    pubkey_hex: ?[]const u8,
) !bool {
    if (pubkey_hex == null or pubkey_hex.?.len == 0) {
        try stderr.writeAll("error: KLANG_REGISTRY_PUBKEY must be set to verify registry downloads\n");
        return false;
    }
    var bundle: ?[]u8 = null;
    var sig: ?[]u8 = null;
    var err_text: []const u8 = "";
    if (!downloadPackageBytes(arena, io, base_url, module, version, &bundle, &sig, &err_text)) {
        try stderr.print("error: download failed for '{s}@{s}': {s}\n", .{ module, version, err_text });
        return false;
    }
    return validateAndExtract(arena, io, cwd_dir, stderr, klang_path, module, version, bundle.?, sig.?, pubkey_hex.?);
}

fn runGit(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, argv: []const []const u8) !?[]const u8 {
    const result = std.process.run(arena, io, .{
        .argv = argv,
        .cwd = .{ .dir = cwd_dir },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    }) catch return null;
    if (!result.term.success()) {
        if (result.stderr.len > 0) return result.stderr;
        return "git command failed";
    }
    return "";
}

fn removeGitMetadata(arena: std.mem.Allocator, io: Io, cwd_dir: Io.Dir, version_dir: []const u8) !void {
    const git_dir = try std.fs.path.join(arena, &.{ version_dir, ".git" });
    cwd_dir.deleteTree(io, git_dir) catch {};
    var dir = cwd_dir.openDir(io, version_dir, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var walker = dir.walk(arena) catch return;
    defer walker.deinit();
    var to_delete: std.ArrayList([]const u8) = .empty;
    while (walker.next(io) catch null) |entry| {
        if (std.mem.eql(u8, std.fs.path.basename(entry.path), ".git")) {
            try to_delete.append(arena, try arena.dupe(u8, entry.path));
        }
    }
    for (to_delete.items) |rel| {
        const full = try std.fs.path.join(arena, &.{ version_dir, rel });
        cwd_dir.deleteFile(io, full) catch {
            cwd_dir.deleteTree(io, full) catch {};
        };
    }
}

pub fn fetchGitPackage(
    arena: std.mem.Allocator,
    io: Io,
    cwd_dir: Io.Dir,
    stderr: *Io.Writer,
    klang_path: []const u8,
    module: []const u8,
    version: []const u8,
    git_url: []const u8,
    git_ref: ?[]const u8,
) !bool {
    const version_dir = try std.fs.path.join(arena, &.{ klang_path, "pkg", "mod", module, version });
    if (std.fs.path.dirname(version_dir)) |parent| {
        cwd_dir.createDirPath(io, parent) catch |err| {
            try stderr.print("error: cannot create package cache directory for '{s}@{s}': {s}\n", .{ module, version, @errorName(err) });
            return false;
        };
    }
    cwd_dir.deleteTree(io, version_dir) catch {};
    const clone_msg = (try runGit(arena, io, cwd_dir, &.{
        "git", "-c", "protocol.file.allow=always", "clone", "--quiet", "--depth", "1", "--recurse-submodules", "--shallow-submodules", git_url, version_dir,
    })) orelse {
        try stderr.print("error: failed to invoke 'git clone' for '{s}@{s}'\n", .{ module, version });
        return false;
    };
    if (clone_msg.len > 0) {
        try stderr.print("error: git clone failed for '{s}@{s}'\n{s}", .{ module, version, clone_msg });
        cwd_dir.deleteTree(io, version_dir) catch {};
        return false;
    }
    if (git_ref) |ref| {
        var checkout_msg = (try runGit(arena, io, cwd_dir, &.{ "git", "-C", version_dir, "checkout", "--quiet", ref })) orelse {
            try stderr.print("error: failed to invoke 'git checkout' for '{s}@{s}'\n", .{ module, version });
            cwd_dir.deleteTree(io, version_dir) catch {};
            return false;
        };
        if (checkout_msg.len > 0) {
            const fetch_msg = (try runGit(arena, io, cwd_dir, &.{ "git", "-C", version_dir, "fetch", "--quiet", "--depth", "1", "origin", ref })) orelse "";
            if (fetch_msg.len == 0) {
                checkout_msg = (try runGit(arena, io, cwd_dir, &.{ "git", "-C", version_dir, "checkout", "--quiet", ref })) orelse "";
            }
        }
        if (checkout_msg.len > 0) {
            try stderr.print("error: git checkout '{s}' failed for '{s}@{s}'\n{s}", .{ ref, module, version, checkout_msg });
            cwd_dir.deleteTree(io, version_dir) catch {};
            return false;
        }
    }
    try removeGitMetadata(arena, io, cwd_dir, version_dir);
    const manifest_path = try std.fs.path.join(arena, &.{ version_dir, "klang.mod" });
    const manifest_source = cwd_dir.readFileAlloc(io, manifest_path, arena, .limited(max_bundle_bytes)) catch {
        try stderr.print("error: missing klang.mod in package '{s}@{s}'\n", .{ module, version });
        cwd_dir.deleteTree(io, version_dir) catch {};
        return false;
    };
    var mp = mod.Parser{ .allocator = arena };
    const manifest = mp.parse(manifest_source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => {
            const d = mp.diagnostic.?;
            try stderr.print("package '{s}@{s}' klang.mod:{d}:{d}: error: {s}\n", .{ module, version, d.line, d.col, d.message });
            cwd_dir.deleteTree(io, version_dir) catch {};
            return false;
        },
    };
    if (!std.mem.eql(u8, manifest.module_path, module) or !std.mem.eql(u8, manifest.version, version)) {
        try stderr.print("error: package manifest mismatch for '{s}@{s}'\n", .{ module, version });
        cwd_dir.deleteTree(io, version_dir) catch {};
        return false;
    }
    return true;
}
