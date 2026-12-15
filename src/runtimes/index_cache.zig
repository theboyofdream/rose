const std = @import("std");
const Io = std.Io;
const constants = @import("../constants.zig");
const paths_mod = @import("../common/paths.zig");
const http_mod = @import("../common/http.zig");
const model = @import("model.zig");
const spec_mod = @import("spec.zig");

pub const IndexList = struct {
    items: []spec_mod.IndexEntry,

    pub fn deinit(self: IndexList, allocator: std.mem.Allocator) void {
        for (self.items) |item| {
            allocator.free(item.version);
            if (item.date) |d| allocator.free(d);
            if (item.lts) |l| allocator.free(l);
        }
        allocator.free(self.items);
    }
};

pub fn getIndex(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    environ_map: *const std.process.Environ.Map,
    rt: model.Runtime,
    force_refresh: bool,
) !IndexList {
    return getIndexEx(allocator, io, p, environ_map, rt, force_refresh, true);
}

/// `write_cache=false` (dry-run) fetches without persisting anything to disk.
pub fn getIndexEx(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    environ_map: *const std.process.Environ.Map,
    rt: model.Runtime,
    force_refresh: bool,
    write_cache: bool,
) !IndexList {
    const cache_path = try p.indexCachePath(allocator, rt.name());
    defer allocator.free(cache_path);

    if (!force_refresh) {
        if (readFreshCache(allocator, io, cache_path)) |cached| {
            return cached;
        }
    }

    const entries = switch (rt) {
        .node => blk: {
            const url = try std.fmt.allocPrint(allocator, "{s}/index.json", .{paths_mod.nodeMirror(environ_map)});
            defer allocator.free(url);
            const body = try http_mod.fetchText(allocator, io, url);
            defer allocator.free(body);
            break :blk try parseNodeIndex(allocator, body);
        },
        .bun, .deno => blk: {
            const repo = if (rt == .bun) constants.bun_repo else constants.deno_repo;
            const prefix = if (rt == .bun) constants.bun_tag_prefix else constants.deno_tag_prefix;
            // GitHub returns newest-first, 100/page. Old releases (e.g.
            // deno@1.x) live beyond page 1, so walk pages until a short one.
            var list: std.ArrayList(spec_mod.IndexEntry) = .empty;
            errdefer {
                for (list.items) |it| {
                    allocator.free(it.version);
                    if (it.date) |d| allocator.free(d);
                    if (it.lts) |l| allocator.free(l);
                }
                list.deinit(allocator);
            }
            var page: usize = 1;
            while (page <= 10) : (page += 1) {
                const url = try std.fmt.allocPrint(allocator, "{s}/repos/{s}/releases?per_page=100&page={d}", .{ constants.github_api, repo, page });
                defer allocator.free(url);
                const body = try http_mod.fetchText(allocator, io, url);
                defer allocator.free(body);
                const raw_count = try parseGithubReleasesInto(allocator, body, prefix, &list);
                if (raw_count < 100) break;
            }
            break :blk IndexList{ .items = try list.toOwnedSlice(allocator) };
        },
    };

    if (write_cache) saveCache(allocator, io, cache_path, entries.items) catch {};
    return entries;
}

fn parseNodeIndex(allocator: std.mem.Allocator, body: []const u8) !IndexList {
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, body, .{});
    defer parsed.deinit();

    var list: std.ArrayList(spec_mod.IndexEntry) = .empty;
    errdefer {
        for (list.items) |it| {
            allocator.free(it.version);
            if (it.date) |d| allocator.free(d);
            if (it.lts) |l| allocator.free(l);
        }
        list.deinit(allocator);
    }

    if (parsed.value != .array) return error.InvalidIndex;

    for (parsed.value.array.items) |item| {
        if (item != .object) continue;
        const ver_val = item.object.get("version") orelse continue;
        if (ver_val != .string) continue;

        const clean_ver = if (ver_val.string.len > 0 and (ver_val.string[0] == 'v' or ver_val.string[0] == 'V'))
            ver_val.string[1..]
        else
            ver_val.string;
        if (!model.isVersionName(clean_ver)) continue;

        var entry: spec_mod.IndexEntry = .{
            .version = try allocator.dupe(u8, clean_ver),
        };
        if (item.object.get("date")) |dv| {
            if (dv == .string) entry.date = try allocator.dupe(u8, dv.string);
        }
        if (item.object.get("lts")) |lv| {
            if (lv == .string) entry.lts = try allocator.dupe(u8, lv.string);
        }
        try list.append(allocator, entry);
    }
    return .{ .items = try list.toOwnedSlice(allocator) };
}

/// Parse one GitHub releases page, appending matching entries to `list`
/// (ownership transferred). Returns the raw number of releases on the page.
/// A non-array body (e.g. a rate-limit error object) is an error, never an
/// empty index -- otherwise it would be cached as "no versions exist".
fn parseGithubReleasesInto(allocator: std.mem.Allocator, body: []const u8, tag_prefix: []const u8, list: *std.ArrayList(spec_mod.IndexEntry)) !usize {
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, body, .{});
    defer parsed.deinit();

    if (parsed.value != .array) return error.InvalidIndex;

    for (parsed.value.array.items) |rel| {
        if (rel != .object) continue;
        const tag_val = rel.object.get("tag_name") orelse continue;
        if (tag_val != .string) continue;
        if (!std.mem.startsWith(u8, tag_val.string, tag_prefix)) continue;

        const ver = tag_val.string[tag_prefix.len..];
        if (!model.isVersionName(ver)) continue;
        var entry: spec_mod.IndexEntry = .{
            .version = try allocator.dupe(u8, ver),
        };
        errdefer allocator.free(entry.version);
        if (rel.object.get("published_at")) |dv| {
            if (dv == .string) entry.date = try allocator.dupe(u8, dv.string);
        }
        try list.append(allocator, entry);
    }
    return parsed.value.array.items.len;
}

pub fn readFreshCache(allocator: std.mem.Allocator, io: Io, cache_path: []const u8) ?IndexList {
    const file = Io.Dir.cwd().openFile(io, cache_path, .{}) catch return null;
    defer file.close(io);

    const stat = file.stat(io) catch return null;
    const now = Io.Clock.real.now(io);
    const mtime_secs: i64 = @intCast(@divTrunc(stat.mtime.nanoseconds, std.time.ns_per_s));
    const now_secs: i64 = @intCast(@divTrunc(now.nanoseconds, std.time.ns_per_s));
    // Future mtime (clock skew, restored backups) must not make the cache
    // fresh forever; treat it as stale like an expired one.
    if (mtime_secs > now_secs or now_secs - mtime_secs > constants.index_ttl_secs) return null;

    const data = Io.Dir.cwd().readFileAlloc(io, cache_path, allocator, .limited(16 * 1024 * 1024)) catch return null;
    defer allocator.free(data);

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, data, .{}) catch return null;
    defer parsed.deinit();

    if (parsed.value != .array) return null;
    var list: std.ArrayList(spec_mod.IndexEntry) = .empty;
    for (parsed.value.array.items) |item| {
        if (item != .object) continue;
        const vv = item.object.get("version") orelse continue;
        if (vv != .string) continue;
        if (!model.isVersionName(vv.string)) continue;
        var entry: spec_mod.IndexEntry = .{
            .version = allocator.dupe(u8, vv.string) catch return null,
        };
        if (item.object.get("date")) |dv| {
            if (dv == .string) entry.date = allocator.dupe(u8, dv.string) catch null;
        }
        if (item.object.get("lts")) |lv| {
            if (lv == .string) entry.lts = allocator.dupe(u8, lv.string) catch null;
        }
        list.append(allocator, entry) catch return null;
    }
    return .{ .items = list.toOwnedSlice(allocator) catch return null };
}

fn saveCache(allocator: std.mem.Allocator, io: Io, cache_path: []const u8, items: []const spec_mod.IndexEntry) !void {
    if (std.fs.path.dirname(cache_path)) |parent| {
        try paths_mod.ensureDir(io, parent);
    }
    var buf: Io.Writer.Allocating = .init(allocator);
    defer buf.deinit();
    const w = &buf.writer;
    try w.writeByte('[');
    for (items, 0..) |it, i| {
        if (i > 0) try w.writeByte(',');
        try w.writeAll("{\"version\":");
        try @import("../common/errors.zig").writeJsonString(w, it.version);
        if (it.date) |d| {
            try w.writeAll(",\"date\":");
            try @import("../common/errors.zig").writeJsonString(w, d);
        }
        if (it.lts) |l| {
            try w.writeAll(",\"lts\":");
            try @import("../common/errors.zig").writeJsonString(w, l);
        }
        try w.writeByte('}');
    }
    try w.writeByte(']');
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = cache_path, .data = buf.written() });
}
