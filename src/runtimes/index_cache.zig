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
    const cache_path = try p.indexCachePath(allocator, rt.name());
    defer allocator.free(cache_path);

    if (!force_refresh) {
        if (readFreshCache(allocator, io, cache_path)) |cached| {
            return cached;
        }
    }

    const url = switch (rt) {
        .node => try std.fmt.allocPrint(allocator, "{s}/index.json", .{paths_mod.nodeMirror(environ_map)}),
        .bun => try std.fmt.allocPrint(allocator, "{s}/repos/{s}/releases?per_page=100", .{ constants.github_api, constants.bun_repo }),
        .deno => try std.fmt.allocPrint(allocator, "{s}/repos/{s}/releases?per_page=100", .{ constants.github_api, constants.deno_repo }),
    };
    defer allocator.free(url);

    const body = try http_mod.fetchText(allocator, io, url);
    defer allocator.free(body);

    const entries = switch (rt) {
        .node => try parseNodeIndex(allocator, body),
        .bun => try parseGithubReleases(allocator, body, constants.bun_tag_prefix),
        .deno => try parseGithubReleases(allocator, body, constants.deno_tag_prefix),
    };

    saveCache(allocator, io, cache_path, entries.items) catch {};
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

    if (parsed.value != .array) return .{ .items = try list.toOwnedSlice(allocator) };

    for (parsed.value.array.items) |item| {
        if (item != .object) continue;
        const ver_val = item.object.get("version") orelse continue;
        if (ver_val != .string) continue;

        const clean_ver = if (ver_val.string.len > 0 and ver_val.string[0] == 'v')
            ver_val.string[1..]
        else
            ver_val.string;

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

fn parseGithubReleases(allocator: std.mem.Allocator, body: []const u8, tag_prefix: []const u8) !IndexList {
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

    if (parsed.value != .array) return .{ .items = try list.toOwnedSlice(allocator) };

    for (parsed.value.array.items) |rel| {
        if (rel != .object) continue;
        const tag_val = rel.object.get("tag_name") orelse continue;
        if (tag_val != .string) continue;
        if (!std.mem.startsWith(u8, tag_val.string, tag_prefix)) continue;

        const ver = tag_val.string[tag_prefix.len..];
        var entry: spec_mod.IndexEntry = .{
            .version = try allocator.dupe(u8, ver),
        };
        if (rel.object.get("published_at")) |dv| {
            if (dv == .string) entry.date = try allocator.dupe(u8, dv.string);
        }
        try list.append(allocator, entry);
    }
    return .{ .items = try list.toOwnedSlice(allocator) };
}

fn readFreshCache(allocator: std.mem.Allocator, io: Io, cache_path: []const u8) ?IndexList {
    const file = Io.Dir.cwd().openFile(io, cache_path, .{}) catch return null;
    defer file.close(io);

    const stat = file.stat(io) catch return null;
    const now = Io.Clock.real.now(io);
    const mtime_secs: i64 = @intCast(@divTrunc(stat.mtime.nanoseconds, std.time.ns_per_s));
    const now_secs: i64 = @intCast(@divTrunc(now.nanoseconds, std.time.ns_per_s));
    if (now_secs - mtime_secs > constants.index_ttl_secs) return null;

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
