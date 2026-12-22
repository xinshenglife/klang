const std = @import("std");

pub const Version = struct {
    major: u64,
    minor: u64,
    patch: u64,
    pre: []const u8 = "",
    raw: []const u8,
};

pub fn parseVersion(text: []const u8) ?Version {
    if (text.len == 0) return null;
    var t = text;
    if (t[0] == 'v' or t[0] == 'V') t = t[1..];
    if (t.len == 0) return null;
    var core = t;
    if (std.mem.indexOfScalar(u8, core, '+')) |idx| core = core[0..idx];
    var pre: []const u8 = "";
    if (std.mem.indexOfScalar(u8, core, '-')) |idx| {
        pre = core[idx + 1 ..];
        core = core[0..idx];
        if (pre.len == 0) return null;
    }
    var it = std.mem.splitScalar(u8, core, '.');
    const major_s = it.next() orelse return null;
    const minor_s = it.next() orelse return null;
    const patch_s = it.next() orelse return null;
    if (it.next() != null) return null;
    if (major_s.len == 0 or minor_s.len == 0 or patch_s.len == 0) return null;
    const major = std.fmt.parseInt(u64, major_s, 10) catch return null;
    const minor = std.fmt.parseInt(u64, minor_s, 10) catch return null;
    const patch = std.fmt.parseInt(u64, patch_s, 10) catch return null;
    return .{ .major = major, .minor = minor, .patch = patch, .pre = pre, .raw = text };
}

pub fn compare(a: Version, b: Version) std.math.Order {
    if (a.major != b.major) return std.math.order(a.major, b.major);
    if (a.minor != b.minor) return std.math.order(a.minor, b.minor);
    if (a.patch != b.patch) return std.math.order(a.patch, b.patch);
    if (a.pre.len == 0 and b.pre.len == 0) return .eq;
    if (a.pre.len == 0) return .gt;
    if (b.pre.len == 0) return .lt;
    return std.mem.order(u8, a.pre, b.pre);
}

pub fn isExact(text: []const u8) bool {
    return parseVersion(text) != null;
}

fn isWildcardPart(part: []const u8) bool {
    return std.mem.eql(u8, part, "x") or std.mem.eql(u8, part, "X") or std.mem.eql(u8, part, "*");
}

fn matchesWildcard(spec: []const u8, ver: Version) bool {
    var it = std.mem.splitScalar(u8, spec, '.');
    var parts: [3][]const u8 = .{ "", "", "" };
    var count: usize = 0;
    while (it.next()) |part| {
        if (count >= 3) return false;
        parts[count] = part;
        count += 1;
    }
    if (count == 0) return false;
    if (isWildcardPart(parts[0])) return true;
    const major = std.fmt.parseInt(u64, parts[0], 10) catch return false;
    if (major != ver.major) return false;
    if (count == 1) return true;
    if (isWildcardPart(parts[1])) return true;
    const minor = std.fmt.parseInt(u64, parts[1], 10) catch return false;
    if (minor != ver.minor) return false;
    if (count == 2) return true;
    if (isWildcardPart(parts[2])) return true;
    const patch = std.fmt.parseInt(u64, parts[2], 10) catch return false;
    return patch == ver.patch;
}

fn matchesToken(token: []const u8, ver: Version) bool {
    var op: enum { none, eq, gt, ge, lt, le, caret, tilde } = .none;
    var rest = token;
    if (std.mem.startsWith(u8, token, ">=")) {
        op = .ge;
        rest = token[2..];
    } else if (std.mem.startsWith(u8, token, "<=")) {
        op = .le;
        rest = token[2..];
    } else if (std.mem.startsWith(u8, token, ">")) {
        op = .gt;
        rest = token[1..];
    } else if (std.mem.startsWith(u8, token, "<")) {
        op = .lt;
        rest = token[1..];
    } else if (std.mem.startsWith(u8, token, "^")) {
        op = .caret;
        rest = token[1..];
    } else if (std.mem.startsWith(u8, token, "~")) {
        op = .tilde;
        rest = token[1..];
    } else if (std.mem.startsWith(u8, token, "=")) {
        op = .eq;
        rest = token[1..];
    }
    if (rest.len == 0) return false;
    if (std.mem.indexOfAny(u8, rest, "xX*") != null) {
        if (op != .none and op != .eq) return false;
        return matchesWildcard(rest, ver);
    }
    const target = parseVersion(rest) orelse return false;
    const ord = compare(ver, target);
    return switch (op) {
        .none, .eq => ord == .eq,
        .gt => ord == .gt,
        .ge => ord != .lt,
        .lt => ord == .lt,
        .le => ord != .gt,
        .caret => blk: {
            if (ord == .lt) break :blk false;
            if (target.major > 0) {
                break :blk ver.major == target.major;
            } else if (target.minor > 0) {
                break :blk ver.major == 0 and ver.minor == target.minor;
            } else {
                break :blk ver.major == 0 and ver.minor == 0 and ver.patch == target.patch;
            }
        },
        .tilde => blk: {
            if (ord == .lt) break :blk false;
            break :blk ver.major == target.major and ver.minor == target.minor;
        },
    };
}

pub fn matchesRange(range: []const u8, ver: Version) bool {
    var it = std.mem.tokenizeAny(u8, range, " \t,");
    var count: usize = 0;
    while (it.next()) |token| {
        count += 1;
        if (!matchesToken(token, ver)) return false;
    }
    return count > 0;
}

pub fn selectBestVersion(range: []const u8, versions: []const []const u8) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_ver: Version = undefined;
    for (versions) |text| {
        const ver = parseVersion(text) orelse continue;
        if (!matchesRange(range, ver)) continue;
        if (best == null or compare(ver, best_ver) == .gt) {
            best = text;
            best_ver = ver;
        }
    }
    return best;
}

test "semver parse compare and ranges" {
    const a = parseVersion("v1.2.3").?;
    const b = parseVersion("v1.3.0").?;
    try std.testing.expect(compare(a, b) == .lt);
    try std.testing.expect(matchesRange("^1.0.0", a));
    try std.testing.expect(!matchesRange("^2.0.0", a));
    try std.testing.expect(matchesRange("~1.2.0", a));
    try std.testing.expect(!matchesRange("~1.3.0", a));
    try std.testing.expect(matchesRange(">=1.0.0 <2.0.0", b));
    try std.testing.expect(matchesRange("1.x", a));
    try std.testing.expect(matchesRange("1.2.x", a));
    try std.testing.expect(!matchesRange("1.2.x", b));
    const versions = [_][]const u8{ "v1.0.0", "v1.2.3", "v1.3.0", "v2.0.0" };
    try std.testing.expectEqualStrings("v1.3.0", selectBestVersion("^1.0.0", &versions).?);
    try std.testing.expectEqualStrings("v1.2.3", selectBestVersion("~1.2.0", &versions).?);
    try std.testing.expectEqualStrings("v2.0.0", selectBestVersion(">=2.0.0", &versions).?);
    try std.testing.expect(selectBestVersion("^3.0.0", &versions) == null);
}
