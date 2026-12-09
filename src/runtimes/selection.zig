const std = @import("std");
const Io = std.Io;
const paths_mod = @import("../common/paths.zig");
const config_mod = @import("../common/config.zig");
const model = @import("model.zig");
const spec_mod = @import("spec.zig");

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
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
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

fn readPackageJsonNodePin(allocator: std.mem.Allocator, io: Io, pkg_path: []const u8) ?[]const u8 {
    const raw = Io.Dir.cwd().readFileAlloc(io, pkg_path, allocator, .limited(1024 * 1024)) catch return null;
    defer allocator.free(raw);

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, raw, .{}) catch return null;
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
                    const clean = std.mem.trimStart(u8, nv.string, "^~>=< vV");
                    if (clean.len > 0) return allocator.dupe(u8, clean) catch null;
                }
            }
        }
    }
    return null;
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
            if (spec_mod.resolveVersion(sp, entries)) |matched| {
                return try allocator.dupe(u8, matched);
            }
        } else |_| {}
    }

    if (cfg.getDefault(rt.name())) |def| {
        if (spec_mod.Spec.parse(def)) |sp| {
            if (spec_mod.resolveVersion(sp, entries)) |matched| {
                return try allocator.dupe(u8, matched);
            }
        } else |_| {}
    }

    // installed is sorted ascending; last is highest semver
    return try allocator.dupe(u8, installed[installed.len - 1]);
}
