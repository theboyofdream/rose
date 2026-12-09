const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const constants = @import("../constants.zig");
const paths_mod = @import("../common/paths.zig");
const http_mod = @import("../common/http.zig");
const archive_mod = @import("../common/archive.zig");
const model = @import("model.zig");
const spec_mod = @import("spec.zig");
const index_cache = @import("index_cache.zig");

pub const InstallPlan = struct {
    runtime: model.Runtime,
    version: []const u8,
    asset: []const u8,
    url: []const u8,
    checksum_url: []const u8,
    dest: []const u8,
    dist_file: []const u8,
    installed: bool,
    cached: bool,

    pub fn deinit(self: InstallPlan, allocator: std.mem.Allocator) void {
        allocator.free(self.version);
        allocator.free(self.asset);
        allocator.free(self.url);
        allocator.free(self.checksum_url);
        allocator.free(self.dest);
        allocator.free(self.dist_file);
    }
};

fn getAssetName(allocator: std.mem.Allocator, rt: model.Runtime, version: []const u8) ![]const u8 {
    // Currently Windows x64 zip; POSIX can be expanded with .tar.gz/.zip
    return switch (rt) {
        .node => if (builtin.os.tag == .windows)
            std.fmt.allocPrint(allocator, "node-v{s}-win-x64.zip", .{version})
        else if (builtin.os.tag == .macos)
            std.fmt.allocPrint(allocator, "node-v{s}-darwin-x64.tar.gz", .{version})
        else
            std.fmt.allocPrint(allocator, "node-v{s}-linux-x64.tar.gz", .{version}),
        .bun => if (builtin.os.tag == .windows)
            allocator.dupe(u8, "bun-windows-x64.zip")
        else if (builtin.os.tag == .macos)
            allocator.dupe(u8, "bun-darwin-x64.zip")
        else
            allocator.dupe(u8, "bun-linux-x64.zip"),
        .deno => if (builtin.os.tag == .windows)
            allocator.dupe(u8, "deno-x86_64-pc-windows-msvc.zip")
        else if (builtin.os.tag == .macos)
            allocator.dupe(u8, "deno-x86_64-apple-darwin.zip")
        else
            allocator.dupe(u8, "deno-x86_64-unknown-linux-gnu.zip"),
    };
}

fn getAssetUrl(
    allocator: std.mem.Allocator,
    environ_map: *const std.process.Environ.Map,
    rt: model.Runtime,
    version: []const u8,
    asset: []const u8,
) ![]const u8 {
    return switch (rt) {
        .node => std.fmt.allocPrint(allocator, "{s}/v{s}/{s}", .{ paths_mod.nodeMirror(environ_map), version, asset }),
        .bun => std.fmt.allocPrint(allocator, "https://github.com/{s}/releases/download/{s}{s}/{s}", .{ constants.bun_repo, constants.bun_tag_prefix, version, asset }),
        .deno => std.fmt.allocPrint(allocator, "https://github.com/{s}/releases/download/{s}{s}/{s}", .{ constants.deno_repo, constants.deno_tag_prefix, version, asset }),
    };
}

fn getChecksumUrl(
    allocator: std.mem.Allocator,
    environ_map: *const std.process.Environ.Map,
    rt: model.Runtime,
    version: []const u8,
    asset: []const u8,
) ![]const u8 {
    return switch (rt) {
        .node => std.fmt.allocPrint(allocator, "{s}/v{s}/SHASUMS256.txt", .{ paths_mod.nodeMirror(environ_map), version }),
        .bun => std.fmt.allocPrint(allocator, "https://github.com/{s}/releases/download/{s}{s}/SHASUMS256.txt", .{ constants.bun_repo, constants.bun_tag_prefix, version }),
        .deno => std.fmt.allocPrint(allocator, "https://github.com/{s}/releases/download/{s}{s}/{s}.sha256sum", .{ constants.deno_repo, constants.deno_tag_prefix, version, asset }),
    };
}

pub fn planInstall(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    environ_map: *const std.process.Environ.Map,
    rt: model.Runtime,
    spec: spec_mod.Spec,
) !InstallPlan {
    const version = blk: {
        if (spec.kind == .patch) {
            break :blk try allocator.dupe(u8, spec.text);
        }
        const idx = try index_cache.getIndex(allocator, io, p, environ_map, rt, false);
        defer idx.deinit(allocator);

        const resolved = spec_mod.resolveVersion(spec, idx.items) orelse return error.VersionNotFound;
        break :blk try allocator.dupe(u8, resolved);
    };
    errdefer allocator.free(version);

    const asset = try getAssetName(allocator, rt, version);
    errdefer allocator.free(asset);

    const url = try getAssetUrl(allocator, environ_map, rt, version, asset);
    errdefer allocator.free(url);

    const chk_url = try getChecksumUrl(allocator, environ_map, rt, version, asset);
    errdefer allocator.free(chk_url);

    const dest = try p.versionDir(allocator, rt.name(), version);
    errdefer allocator.free(dest);

    const dist_dir = try p.distDir(allocator);
    defer allocator.free(dist_dir);

    const dist_name = try std.fmt.allocPrint(allocator, "{s}-v{s}-{s}", .{ rt.name(), version, asset });
    defer allocator.free(dist_name);

    const dist_file = try std.fs.path.join(allocator, &.{ dist_dir, dist_name });
    errdefer allocator.free(dist_file);

    return .{
        .runtime = rt,
        .version = version,
        .asset = asset,
        .url = url,
        .checksum_url = chk_url,
        .dest = dest,
        .dist_file = dist_file,
        .installed = model.pathExists(io, dest),
        .cached = model.pathExists(io, dist_file),
    };
}

fn verifyArchive(allocator: std.mem.Allocator, io: Io, rt: model.Runtime, archive_file: []const u8, asset: []const u8, checksum_url: []const u8) !bool {
    const chk_text = try http_mod.fetchText(allocator, io, checksum_url);
    defer allocator.free(chk_text);

    return switch (rt) {
        .node, .bun => archive_mod.verifyNodeStyleChecksum(io, archive_file, asset, chk_text),
        .deno => archive_mod.verifyDenoStyleChecksum(io, archive_file, chk_text),
    };
}

pub fn installFromPlan(allocator: std.mem.Allocator, io: Io, p: paths_mod.Paths, plan: InstallPlan) !void {
    if (plan.installed) return;

    var need_download = true;
    if (plan.cached) {
        if (verifyArchive(allocator, io, plan.runtime, plan.dist_file, plan.asset, plan.checksum_url) catch false) {
            need_download = false;
        } else {
            Io.Dir.cwd().deleteFile(io, plan.dist_file) catch {};
        }
    }

    if (need_download) {
        try http_mod.downloadTo(allocator, io, plan.url, plan.dist_file);
        const ok = try verifyArchive(allocator, io, plan.runtime, plan.dist_file, plan.asset, plan.checksum_url);
        if (!ok) {
            Io.Dir.cwd().deleteFile(io, plan.dist_file) catch {};
            return error.ChecksumMismatch;
        }
    }

    const tmp_root = try p.tmpDir(allocator);
    defer allocator.free(tmp_root);
    const stage_name = try std.fmt.allocPrint(allocator, "{s}-v{s}", .{ plan.runtime.name(), plan.version });
    defer allocator.free(stage_name);
    const staging_dir = try std.fs.path.join(allocator, &.{ tmp_root, stage_name });
    defer allocator.free(staging_dir);

    Io.Dir.cwd().deleteTree(io, staging_dir) catch {};
    defer Io.Dir.cwd().deleteTree(io, staging_dir) catch {};

    try archive_mod.extractZip(io, plan.dist_file, staging_dir);

    // Find inner root directory for Node/Bun zip archives
    var src_dir: []const u8 = staging_dir;
    var owned_src: ?[]const u8 = null;
    defer if (owned_src) |s| allocator.free(s);

    if (plan.runtime == .node or plan.runtime == .bun) {
        var dir = try Io.Dir.cwd().openDir(io, staging_dir, .{ .iterate = true });
        defer dir.close(io);
        var it = dir.iterate();
        var subdir_count: usize = 0;
        var only_subdir: ?[]const u8 = null;
        defer if (only_subdir) |o| allocator.free(o);

        while (try it.next(io)) |entry| {
            if (entry.kind == .directory) {
                subdir_count += 1;
                if (only_subdir == null) {
                    only_subdir = try allocator.dupe(u8, entry.name);
                }
            }
        }
        if (subdir_count == 1 and only_subdir != null) {
            owned_src = try std.fs.path.join(allocator, &.{ staging_dir, only_subdir.? });
            src_dir = owned_src.?;
        }
    }

    const rt_versions_dir = try p.versionsDir(allocator, plan.runtime.name());
    defer allocator.free(rt_versions_dir);
    try paths_mod.ensureDir(io, rt_versions_dir);

    Io.Dir.cwd().deleteTree(io, plan.dest) catch {};
    try Io.Dir.rename(Io.Dir.cwd(), src_dir, Io.Dir.cwd(), plan.dest, io);
}
