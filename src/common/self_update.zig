const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const constants = @import("../constants.zig");
const http_mod = @import("http.zig");
const archive_mod = @import("archive.zig");

const win = if (builtin.os.tag == .windows) struct {
    const MOVEFILE_REPLACE_EXISTING: u32 = 0x1;

    extern "kernel32" fn MoveFileExW(
        lpExistingFileName: [*:0]const u16,
        lpNewFileName: [*:0]const u16,
        dwFlags: u32,
    ) callconv(.winapi) i32;

    fn prefixedW(allocator: std.mem.Allocator, path: []const u8) ![:0]u16 {
        if (std.mem.startsWith(u8, path, "\\\\?\\")) {
            return std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
        }
        const prefixed = if (std.mem.startsWith(u8, path, "\\\\"))
            try std.fmt.allocPrint(allocator, "\\\\?\\UNC\\{s}", .{path[2..]})
        else
            try std.fmt.allocPrint(allocator, "\\\\?\\{s}", .{path});
        defer allocator.free(prefixed);
        return std.unicode.utf8ToUtf16LeAllocZ(allocator, prefixed);
    }

    /// MoveFileExW only needs DELETE access on the source, unlike std's
    /// rename which opens the source with WRITE access and therefore fails
    /// on a running executable.
    fn moveFileEx(allocator: std.mem.Allocator, src: []const u8, dst: []const u8) !void {
        const src_z = try prefixedW(allocator, src);
        defer allocator.free(src_z);
        const dst_z = try prefixedW(allocator, dst);
        defer allocator.free(dst_z);
        if (MoveFileExW(src_z.ptr, dst_z.ptr, MOVEFILE_REPLACE_EXISTING) == 0) {
            return error.RenameFailed;
        }
    }
} else struct {};

pub const Semver = struct {
    major: u32,
    minor: u32,
    patch: u32,
    pre: []const u8,
    has_pre: bool,
};

pub fn parseSemver(raw_in: []const u8) ?Semver {
    var s = std.mem.trim(u8, raw_in, " \t\r\n");
    if (s.len > 0 and (s[0] == 'v' or s[0] == 'V')) s = s[1..];
    if (s.len == 0) return null;

    if (std.mem.indexOfScalar(u8, s, '+')) |plus| s = s[0..plus];

    var pre: []const u8 = "";
    var has_pre = false;
    if (std.mem.indexOfScalar(u8, s, '-')) |dash| {
        pre = s[dash + 1 ..];
        s = s[0..dash];
        if (pre.len == 0) return null;
        has_pre = true;
        var pit = std.mem.splitScalar(u8, pre, '.');
        while (pit.next()) |id| {
            if (id.len == 0) return null;
            for (id) |c| {
                if (!(std.ascii.isAlphanumeric(c) or c == '-')) return null;
            }
        }
    }

    var nums: [3]u32 = .{ 0, 0, 0 };
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, s, '.');
    while (it.next()) |part| {
        if (count >= 3 or part.len == 0) return null;
        for (part) |c| {
            if (!std.ascii.isDigit(c)) return null;
        }
        nums[count] = std.fmt.parseInt(u32, part, 10) catch return null;
        count += 1;
    }
    if (count != 3) return null;
    return .{
        .major = nums[0],
        .minor = nums[1],
        .patch = nums[2],
        .pre = pre,
        .has_pre = has_pre,
    };
}

fn isNumericIdent(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

fn trimLeadingZeros(s: []const u8) []const u8 {
    var i: usize = 0;
    while (i + 1 < s.len and s[i] == '0') : (i += 1) {}
    return s[i..];
}

fn comparePrerelease(a: []const u8, b: []const u8) std.math.Order {
    var ia = std.mem.splitScalar(u8, a, '.');
    var ib = std.mem.splitScalar(u8, b, '.');
    while (true) {
        const na = ia.next();
        const nb = ib.next();
        if (na == null and nb == null) return .eq;
        if (na == null) return .lt;
        if (nb == null) return .gt;
        const a_num = isNumericIdent(na.?);
        const b_num = isNumericIdent(nb.?);
        var ord: std.math.Order = .eq;
        if (a_num and b_num) {
            const ta = trimLeadingZeros(na.?);
            const tb = trimLeadingZeros(nb.?);
            if (ta.len != tb.len) {
                ord = if (ta.len < tb.len) .lt else .gt;
            } else {
                ord = std.mem.order(u8, ta, tb);
            }
        } else if (a_num and !b_num) {
            ord = .lt;
        } else if (!a_num and b_num) {
            ord = .gt;
        } else {
            ord = std.mem.order(u8, na.?, nb.?);
        }
        if (ord != .eq) return ord;
    }
}

/// Semver precedence: core version first, then prerelease (release > prerelease,
/// numeric identifiers compare numerically, numeric < alphanumeric, build metadata ignored).
pub fn compareVersions(a: []const u8, b: []const u8) !std.math.Order {
    const va = parseSemver(a) orelse return error.InvalidVersion;
    const vb = parseSemver(b) orelse return error.InvalidVersion;
    if (va.major != vb.major) return if (va.major < vb.major) .lt else .gt;
    if (va.minor != vb.minor) return if (va.minor < vb.minor) .lt else .gt;
    if (va.patch != vb.patch) return if (va.patch < vb.patch) .lt else .gt;
    if (va.has_pre != vb.has_pre) return if (!va.has_pre) .gt else .lt;
    if (!va.has_pre) return .eq;
    return comparePrerelease(va.pre, vb.pre);
}

pub fn platformAssetName(allocator: std.mem.Allocator) ![]const u8 {
    const os = switch (builtin.os.tag) {
        .windows => "windows",
        .macos => "macos",
        .linux => "linux",
        else => return error.UnsupportedPlatform,
    };
    const arch = switch (builtin.cpu.arch) {
        .x86_64 => "x64",
        .aarch64 => "arm64",
        else => return error.UnsupportedPlatform,
    };
    const ext = if (builtin.os.tag == .windows) ".exe" else "";
    return std.fmt.allocPrint(allocator, "{s}-{s}-{s}{s}", .{ constants.app_name, os, arch, ext });
}

pub fn updateApiUrl(environ_map: *const std.process.Environ.Map) []const u8 {
    if (environ_map.get("ROSE_UPDATE_API")) |u| {
        if (u.len > 0) return u;
    }
    return constants.default_update_api;
}

fn isHttpUrl(u: []const u8) bool {
    return std.mem.startsWith(u8, u, "http://") or std.mem.startsWith(u8, u, "https://");
}

pub const ReleaseInfo = struct {
    version: []const u8,
    asset_name: []const u8,
    asset_url: []const u8,
    checksum_url: []const u8,

    pub fn deinit(self: ReleaseInfo, allocator: std.mem.Allocator) void {
        allocator.free(self.version);
        allocator.free(self.asset_name);
        allocator.free(self.asset_url);
        allocator.free(self.checksum_url);
    }
};

pub fn fetchLatestRelease(
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
) !ReleaseInfo {
    const api_url = updateApiUrl(environ_map);
    const body = try http_mod.fetchText(allocator, io, api_url);
    defer allocator.free(body);

    const asset_name = try platformAssetName(allocator);
    errdefer allocator.free(asset_name);

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, body, .{}) catch return error.InvalidReleaseMetadata;
    defer parsed.deinit();

    if (parsed.value != .object) return error.InvalidReleaseMetadata;
    const obj = parsed.value.object;
    const tag_val = obj.get("tag_name") orelse return error.InvalidReleaseMetadata;
    if (tag_val != .string) return error.InvalidReleaseMetadata;
    const raw_tag = tag_val.string;
    const version_str = if (raw_tag.len > 0 and (raw_tag[0] == 'v' or raw_tag[0] == 'V')) raw_tag[1..] else raw_tag;
    if (parseSemver(version_str) == null) return error.InvalidReleaseMetadata;

    const assets_val = obj.get("assets") orelse return error.InvalidReleaseMetadata;
    if (assets_val != .array) return error.InvalidReleaseMetadata;

    var asset_url: ?[]const u8 = null;
    var checksum_url: ?[]const u8 = null;
    for (assets_val.array.items) |asset| {
        if (asset != .object) continue;
        const name_val = asset.object.get("name") orelse continue;
        if (name_val != .string) continue;
        const url_val = asset.object.get("browser_download_url") orelse continue;
        if (url_val != .string) continue;
        if (std.mem.eql(u8, name_val.string, asset_name)) asset_url = url_val.string;
        if (std.mem.eql(u8, name_val.string, constants.update_checksums_asset)) checksum_url = url_val.string;
    }
    if (asset_url == null) return error.MissingAsset;
    if (checksum_url == null) return error.MissingChecksum;
    if (!isHttpUrl(asset_url.?) or !isHttpUrl(checksum_url.?)) return error.InvalidReleaseMetadata;

    const version = try allocator.dupe(u8, version_str);
    errdefer allocator.free(version);
    const aurl = try allocator.dupe(u8, asset_url.?);
    errdefer allocator.free(aurl);
    const curl = try allocator.dupe(u8, checksum_url.?);
    errdefer allocator.free(curl);

    return .{
        .version = version,
        .asset_name = asset_name,
        .asset_url = aurl,
        .checksum_url = curl,
    };
}

pub fn downloadAndVerify(
    allocator: std.mem.Allocator,
    io: Io,
    rel: ReleaseInfo,
    dest_path: []const u8,
) !void {
    try http_mod.downloadTo(allocator, io, rel.asset_url, dest_path);
    const chk_text = try http_mod.fetchText(allocator, io, rel.checksum_url);
    defer allocator.free(chk_text);
    const ok = try archive_mod.verifyNodeStyleChecksum(io, dest_path, rel.asset_name, chk_text);
    if (!ok) return error.ChecksumMismatch;
}

/// Replace the currently running rose executable with `verified_path`.
/// Copies next to the target first so the final rename is same-filesystem.
/// On Windows a running executable cannot be overwritten, so the old image is
/// renamed to `<exe>.old`, the new image is moved into place, and the old file
/// is deleted best-effort (a leftover `.old` is removed by the next update).
pub fn replaceExecutable(
    allocator: std.mem.Allocator,
    io: Io,
    verified_path: []const u8,
) !void {
    const self_exe = try std.process.executablePathAlloc(io, allocator);
    defer allocator.free(self_exe);

    const new_path = try std.fmt.allocPrint(allocator, "{s}.new", .{self_exe});
    defer allocator.free(new_path);
    const old_path = try std.fmt.allocPrint(allocator, "{s}.old", .{self_exe});
    defer allocator.free(old_path);

    Io.Dir.cwd().deleteFile(io, new_path) catch {};
    errdefer Io.Dir.cwd().deleteFile(io, new_path) catch {};

    try Io.Dir.cwd().copyFile(verified_path, Io.Dir.cwd(), new_path, io, .{});

    if (builtin.os.tag != .windows) {
        try Io.Dir.cwd().setFilePermissions(io, new_path, Io.File.Permissions.fromMode(0o755), .{});
        try Io.Dir.rename(Io.Dir.cwd(), new_path, Io.Dir.cwd(), self_exe, io);
    } else {
        Io.Dir.cwd().deleteFile(io, old_path) catch {};
        try win.moveFileEx(allocator, self_exe, old_path);
        win.moveFileEx(allocator, new_path, self_exe) catch |err| {
            win.moveFileEx(allocator, old_path, self_exe) catch {};
            return err;
        };
        Io.Dir.cwd().deleteFile(io, old_path) catch {};
    }
}
