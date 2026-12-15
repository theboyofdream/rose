const std = @import("std");
const Io = std.Io;
const paths_mod = @import("../common/paths.zig");
const config_mod = @import("../common/config.zig");
const model = @import("model.zig");
const spec_mod = @import("spec.zig");
const index_cache = @import("index_cache.zig");

fn stripBom(s: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, s, "\xef\xbb\xbf")) s[3..] else s;
}

pub const PinSource = struct {
    version: []const u8,
    source_file: []const u8,

    pub fn deinit(self: PinSource, allocator: std.mem.Allocator) void {
        allocator.free(self.version);
        allocator.free(self.source_file);
    }
};

/// Walk up from `start_dir` looking for project pin files (.nvmrc, .node-version, .bun-version, .deno-version, package.json).
pub fn findProjectPin(allocator: std.mem.Allocator, io: Io, start_dir: []const u8, rt: model.Runtime) ?PinSource {
    var cur = allocator.dupe(u8, start_dir) catch return null;
    defer allocator.free(cur);

    const pin_files: []const []const u8 = switch (rt) {
        .node => &.{ ".node-version", ".nvmrc" },
        .bun => &.{".bun-version"},
        .deno => &.{".deno-version"},
    };

    var depth: usize = 0;
    while (depth < 64) : (depth += 1) {
        for (pin_files) |pf| {
            const full = std.fs.path.join(allocator, &.{ cur, pf }) catch continue;
            defer allocator.free(full);

            if (Io.Dir.cwd().readFileAlloc(io, full, allocator, .limited(4096))) |raw| {
                defer allocator.free(raw);
                const trimmed = std.mem.trim(u8, stripBom(raw), " \t\r\n");
                if (trimmed.len > 0) {
                    const clean = if (trimmed[0] == 'v' or trimmed[0] == 'V') trimmed[1..] else trimmed;
                    return .{
                        .version = allocator.dupe(u8, clean) catch return null,
                        .source_file = allocator.dupe(u8, full) catch return null,
                    };
                }
            } else |_| {}
        }

        if (rt == .node) {
            const pkg_path = std.fs.path.join(allocator, &.{ cur, "package.json" }) catch null;
            if (pkg_path) |pp| {
                defer allocator.free(pp);
                if (readPackageJsonNodePin(allocator, io, pp)) |ver| {
                    return .{
                        .version = ver,
                        .source_file = allocator.dupe(u8, pp) catch return null,
                    };
                }
            }
        }

        const parent = std.fs.path.dirname(cur) orelse break;
        if (std.mem.eql(u8, parent, cur)) break;
        const next_cur = allocator.dupe(u8, parent) catch break;
        allocator.free(cur);
        cur = next_cur;
    }

    return null;
}

/// Extract the first version-looking token ("20.11.1" out of ">=20.0.0 <23",
/// "18" out of "18.x", "20.0.0" out of "^20.0.0" or "v20").
fn firstVersionToken(s: []const u8) ?[]const u8 {
    var start: usize = 0;
    while (start < s.len and (s[start] < '0' or s[start] > '9')) start += 1;
    if (start >= s.len) return null;
    var end = start;
    while (end < s.len and ((s[end] >= '0' and s[end] <= '9') or s[end] == '.')) end += 1;
    while (end > start and s[end - 1] == '.') end -= 1;
    const tok = s[start..end];
    return if (tok.len == 0) null else tok;
}

fn readPackageJsonNodePin(allocator: std.mem.Allocator, io: Io, pkg_path: []const u8) ?[]const u8 {
    const raw = Io.Dir.cwd().readFileAlloc(io, pkg_path, allocator, .limited(1024 * 1024)) catch return null;
    defer allocator.free(raw);
    const content = stripBom(raw);

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, content, .{}) catch return null;
    defer parsed.deinit();

    if (parsed.value != .object) return null;
    if (parsed.value.object.get("volta")) |volta| {
        if (volta == .object) {
            if (volta.object.get("node")) |nv| {
                if (nv == .string and nv.string.len > 0) {
                    return allocator.dupe(u8, nv.string) catch null;
                }
            }
        }
    }
    if (parsed.value.object.get("engines")) |eng| {
        if (eng == .object) {
            if (eng.object.get("node")) |nv| {
                if (nv == .string and nv.string.len > 0) {
                    if (firstVersionToken(nv.string)) |tok| {
                        // engines is a range, not an exact pin. Heuristic:
                        // use its first version token as a major-version hint
                        // (">=20.0.0 <23" -> "20" -> newest installed 20.x).
                        const t = if (std.mem.indexOfScalar(u8, tok, '.')) |dot| tok[0..dot] else tok;
                        return allocator.dupe(u8, t) catch null;
                    }
                }
            }
        }
    }
    return null;
}

/// Resolve `sp` against installed entries. For LTS specs (whose metadata
/// installed directory names don't carry), enrich entries with LTS info from
/// the fresh remote-index cache when available -- never touches the network.
pub fn resolveSpec(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    rt: model.Runtime,
    entries: []const spec_mod.IndexEntry,
    sp: spec_mod.Spec,
) ?[]const u8 {
    if (sp.kind != .lts_latest and sp.kind != .lts_codename) {
        return spec_mod.resolveVersion(sp, entries);
    }
    const cache_path = p.indexCachePath(allocator, rt.name()) catch return null;
    defer allocator.free(cache_path);
    const cached = index_cache.readFreshCache(allocator, io, cache_path) orelse
        return spec_mod.resolveVersion(sp, entries);
    defer cached.deinit(allocator);

    var enriched = allocator.alloc(spec_mod.IndexEntry, entries.len) catch return null;
    defer allocator.free(enriched);
    for (entries, 0..) |e, i| {
        var lts: ?[]const u8 = null;
        const clean = if (e.version.len > 0 and (e.version[0] == 'v' or e.version[0] == 'V')) e.version[1..] else e.version;
        for (cached.items) |c| {
            if (std.ascii.eqlIgnoreCase(c.version, clean)) {
                lts = c.lts;
                break;
            }
        }
        enriched[i] = .{ .version = e.version, .lts = lts };
    }
    return spec_mod.resolveVersion(sp, enriched);
}

/// Resolve active installed version for a runtime:
/// 1. Project pin (matching installed version)
/// 2. Global default in config.json (if installed)
/// 3. Latest installed version
pub fn resolveActiveInstalled(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    cfg: *const config_mod.Config,
    cwd: []const u8,
    rt: model.Runtime,
) !?[]const u8 {
    const installed = try model.listInstalledVersions(allocator, io, p, rt);
    defer {
        for (installed) |v| allocator.free(v);
        allocator.free(installed);
    }
    if (installed.len == 0) return null;

    // Build IndexEntry slice from installed versions for spec matching
    var entries = try allocator.alloc(spec_mod.IndexEntry, installed.len);
    defer allocator.free(entries);
    for (installed, 0..) |v, i| {
        entries[i] = .{ .version = v };
    }

    if (findProjectPin(allocator, io, cwd, rt)) |pin| {
        defer pin.deinit(allocator);
        if (spec_mod.Spec.parse(pin.version)) |sp| {
            if (resolveSpec(allocator, io, p, rt, entries, sp)) |matched| {
                return try allocator.dupe(u8, matched);
            }
        } else |_| {}
    }

    if (cfg.getDefault(rt.name())) |def| {
        if (spec_mod.Spec.parse(def)) |sp| {
            if (resolveSpec(allocator, io, p, rt, entries, sp)) |matched| {
                return try allocator.dupe(u8, matched);
            }
        } else |_| {}
    }

    // installed is sorted ascending; last is highest semver
    return try allocator.dupe(u8, installed[installed.len - 1]);
}
