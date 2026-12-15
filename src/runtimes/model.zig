const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const paths_mod = @import("../common/paths.zig");
const process_mod = @import("../common/process.zig");

pub const Runtime = enum {
    node,
    bun,
    deno,

    pub const all = [_]Runtime{ .node, .bun, .deno };

    pub fn name(self: Runtime) []const u8 {
        return switch (self) {
            .node => "node",
            .bun => "bun",
            .deno => "deno",
        };
    }

    pub fn fromStr(s: []const u8) ?Runtime {
        if (std.ascii.eqlIgnoreCase(s, "node")) return .node;
        if (std.ascii.eqlIgnoreCase(s, "bun")) return .bun;
        if (std.ascii.eqlIgnoreCase(s, "deno")) return .deno;
        return null;
    }

    pub fn supportsLts(self: Runtime) bool {
        return self == .node;
    }

    pub fn primaryTool(self: Runtime) []const u8 {
        return switch (self) {
            .node => "node",
            .bun => "bun",
            .deno => "deno",
        };
    }

    pub fn tools(self: Runtime) []const []const u8 {
        return switch (self) {
            .node => &.{ "node", "npm", "npx", "corepack", "pnpm", "yarn" },
            .bun => &.{ "bun", "bunx" },
            .deno => &.{"deno"},
        };
    }
};

pub fn runtimeForTool(tool: []const u8) ?Runtime {
    for (Runtime.all) |rt| {
        for (rt.tools()) |t| {
            if (std.ascii.eqlIgnoreCase(t, tool)) return rt;
        }
    }
    return null;
}

pub fn runtimeToolPath(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    rt: Runtime,
    version: []const u8,
    tool: []const u8,
) ![]const u8 {
    const vdir = try p.versionDir(allocator, rt.name(), version);
    defer allocator.free(vdir);

    const is_win = builtin.os.tag == .windows;
    const exe_ext = if (is_win) ".exe" else "";

    switch (rt) {
        .node => {
            if (std.ascii.eqlIgnoreCase(tool, "node")) {
                const fname = try std.fmt.allocPrint(allocator, "node{s}", .{exe_ext});
                defer allocator.free(fname);
                return if (is_win)
                    std.fs.path.join(allocator, &.{ vdir, fname })
                else
                    std.fs.path.join(allocator, &.{ vdir, "bin", fname });
            }
            // npm, npx, corepack, pnpm, yarn
            const script_name = if (is_win)
                try std.fmt.allocPrint(allocator, "{s}.cmd", .{tool})
            else
                try allocator.dupe(u8, tool);
            defer allocator.free(script_name);

            const direct = if (is_win)
                try std.fs.path.join(allocator, &.{ vdir, script_name })
            else
                try std.fs.path.join(allocator, &.{ vdir, "bin", script_name });

            if (pathExists(io, direct)) return direct;

            // Check globals/node/<tool>.cmd or globals/bin/<tool>.cmd
            const gnode = try p.globalsDir(allocator, "node");
            defer allocator.free(gnode);
            const g_direct = if (is_win)
                try std.fs.path.join(allocator, &.{ gnode, script_name })
            else
                try std.fs.path.join(allocator, &.{ gnode, "bin", script_name });
            if (pathExists(io, g_direct)) {
                allocator.free(direct);
                return g_direct;
            }
            allocator.free(g_direct);
            return direct;
        },
        .bun => {
            if (std.ascii.eqlIgnoreCase(tool, "bunx")) {
                const bx_name = try std.fmt.allocPrint(allocator, "bunx{s}", .{exe_ext});
                defer allocator.free(bx_name);
                const bx_path = try std.fs.path.join(allocator, &.{ vdir, bx_name });
                if (pathExists(io, bx_path)) return bx_path;
                allocator.free(bx_path);
                const b_name = try std.fmt.allocPrint(allocator, "bun{s}", .{exe_ext});
                defer allocator.free(b_name);
                return std.fs.path.join(allocator, &.{ vdir, b_name });
            }
            const fname = try std.fmt.allocPrint(allocator, "{s}{s}", .{ tool, exe_ext });
            defer allocator.free(fname);
            return std.fs.path.join(allocator, &.{ vdir, fname });
        },
        .deno => {
            const fname = try std.fmt.allocPrint(allocator, "{s}{s}", .{ tool, exe_ext });
            defer allocator.free(fname);
            return std.fs.path.join(allocator, &.{ vdir, fname });
        },
    }
}

pub fn pathExists(io: Io, path: []const u8) bool {
    Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

pub fn pathIsDir(io: Io, path: []const u8) bool {
    var d = Io.Dir.cwd().openDir(io, path, .{}) catch return false;
    defer d.close(io);
    const st = d.stat(io) catch return false;
    return st.kind == .directory;
}

/// True when `name` looks like a version directory ("20", "20.11", "20.11.1",
/// "v20.11.1", optionally with a "-prerelease"/"+build" suffix on the last part).
/// Anything else found under versions/<runtime>/ (junk dirs, files-as-dirs,
/// traversal names like "../../evil") is not an installed version.
pub fn isVersionName(name_in: []const u8) bool {
    var name = name_in;
    if (name.len > 0 and (name[0] == 'v' or name[0] == 'V')) name = name[1..];
    if (name.len == 0) return false;
    var parts = std.mem.splitScalar(u8, name, '.');
    var count: usize = 0;
    while (parts.next()) |part| {
        count += 1;
        if (count > 3) return false;
        var core = part;
        if (count == 3 or parts.peek() == null) {
            if (std.mem.indexOfAny(u8, core, "-+")) |idx| core = core[0..idx];
        }
        if (core.len == 0) return false;
        for (core) |c| {
            if (c < '0' or c > '9') return false;
        }
        if (parts.peek() == null and count < 3) {
            // Last part may carry a suffix only on a full triplet is handled
            // above; "20.11-beta" style is accepted as-is.
        }
    }
    return count >= 1;
}

pub fn listInstalledVersions(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    rt: Runtime,
) ![][]const u8 {
    const vdir = try p.versionsDir(allocator, rt.name());
    defer allocator.free(vdir);

    var list: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (list.items) |item| allocator.free(item);
        list.deinit(allocator);
    }

    var dir = Io.Dir.cwd().openDir(io, vdir, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => return try list.toOwnedSlice(allocator),
        else => return err,
    };
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind == .directory and isVersionName(entry.name)) {
            try list.append(allocator, try allocator.dupe(u8, entry.name));
        }
    }

    std.mem.sort([]const u8, list.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return compareSemver(a, b) == .lt;
        }
    }.lessThan);

    return try list.toOwnedSlice(allocator);
}

pub fn parseSemverTuple(v: []const u8) [3]u32 {
    var clean = v;
    if (clean.len > 0 and (clean[0] == 'v' or clean[0] == 'V')) clean = clean[1..];
    if (std.mem.indexOfAny(u8, clean, "-+")) |idx| clean = clean[0..idx];

    var out: [3]u32 = .{ 0, 0, 0 };
    var parts = std.mem.splitScalar(u8, clean, '.');
    var i: usize = 0;
    while (parts.next()) |part| : (i += 1) {
        if (i >= 3) break;
        out[i] = std.fmt.parseInt(u32, part, 10) catch 0;
    }
    return out;
}

pub fn compareSemver(a: []const u8, b: []const u8) std.math.Order {
    const ta = parseSemverTuple(a);
    const tb = parseSemverTuple(b);
    for (0..3) |i| {
        if (ta[i] < tb[i]) return .lt;
        if (ta[i] > tb[i]) return .gt;
    }
    return std.mem.order(u8, a, b);
}

pub const RuntimeEnv = struct {
    prepend: [5][]const u8,
    npm_prefix: []const u8,
    pnpm_home: []const u8,
    bun_install: []const u8,
    deno_install: []const u8,

    pub fn deinit(self: *RuntimeEnv, alloc: std.mem.Allocator) void {
        for (self.prepend) |s| alloc.free(s);
        alloc.free(self.npm_prefix);
        alloc.free(self.pnpm_home);
        alloc.free(self.bun_install);
        alloc.free(self.deno_install);
    }

    pub fn injection(self: *const RuntimeEnv) process_mod.EnvInjection {
        return .{
            .prepend_paths = &self.prepend,
            .npm_prefix = self.npm_prefix,
            .pnpm_home = self.pnpm_home,
            .bun_install = self.bun_install,
            .deno_install_root = self.deno_install,
        };
    }
};

pub fn buildRuntimeEnv(
    allocator: std.mem.Allocator,
    p: paths_mod.Paths,
    rt: Runtime,
    version: []const u8,
) !RuntimeEnv {
    const vdir = try p.versionDir(allocator, rt.name(), version);
    const rt_bin = if (builtin.os.tag != .windows and rt == .node) blk: {
        const b = try std.fs.path.join(allocator, &.{ vdir, "bin" });
        allocator.free(vdir);
        break :blk b;
    } else vdir;

    const npm_prefix = try p.globalsDir(allocator, "node");
    const pnpm_home = try p.globalsBinDir(allocator);
    const bun_install = try p.globalsDir(allocator, "bun");
    const deno_install = try p.globalsDir(allocator, "deno");

    const globals_bin = try p.globalsBinDir(allocator);
    const bun_bin = try std.fs.path.join(allocator, &.{ bun_install, "bin" });
    // npm global bins: prefix root on Windows, $prefix/bin on POSIX.
    // deno global bins: $DENO_INSTALL_ROOT/bin. Both must be injected or
    // globally installed tools cannot be found by name.
    const npm_bin = if (builtin.os.tag == .windows)
        try p.globalsDir(allocator, "node")
    else
        try std.fs.path.join(allocator, &.{ npm_prefix, "bin" });
    const deno_bin = try std.fs.path.join(allocator, &.{ deno_install, "bin" });

    return .{
        .prepend = .{ rt_bin, globals_bin, bun_bin, npm_bin, deno_bin },
        .npm_prefix = npm_prefix,
        .pnpm_home = pnpm_home,
        .bun_install = bun_install,
        .deno_install = deno_install,
    };
}

pub const GlobalBinDir = struct { dir: []const u8, runtime: Runtime };

/// Directories where globally installed executable tools land, paired with
/// the runtime that manages them (for env injection when forwarding).
/// Caller owns the slice and every `dir` string.
pub fn globalBinDirs(allocator: std.mem.Allocator, p: paths_mod.Paths) ![]GlobalBinDir {
    const node_prefix = try p.globalsDir(allocator, "node");
    errdefer allocator.free(node_prefix);
    const node_bin_owned: []const u8 = if (builtin.os.tag == .windows) node_prefix else blk: {
        const b = try std.fs.path.join(allocator, &.{ node_prefix, "bin" });
        allocator.free(node_prefix);
        break :blk b;
    };
    errdefer allocator.free(node_bin_owned);

    const globals_bin = try p.globalsBinDir(allocator);
    errdefer allocator.free(globals_bin);

    const bun_root = try p.globalsDir(allocator, "bun");
    errdefer allocator.free(bun_root);
    const bun_bin = try std.fs.path.join(allocator, &.{ bun_root, "bin" });
    errdefer allocator.free(bun_bin);

    const deno_root = try p.globalsDir(allocator, "deno");
    errdefer allocator.free(deno_root);
    const deno_bin = try std.fs.path.join(allocator, &.{ deno_root, "bin" });
    errdefer allocator.free(deno_bin);

    const out = try allocator.alloc(GlobalBinDir, 4);
    out[0] = .{ .dir = node_bin_owned, .runtime = .node };
    out[1] = .{ .dir = globals_bin, .runtime = .node };
    out[2] = .{ .dir = bun_bin, .runtime = .bun };
    out[3] = .{ .dir = deno_bin, .runtime = .deno };
    return out;
}

pub const GlobalTool = struct { path: []const u8, runtime: Runtime };

/// Find a globally installed tool by bare name (e.g. a `prettier` installed
/// with `npm i -g`) across all global prefixes. Caller owns `path`.
pub fn findGlobalTool(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    stem: []const u8,
) !?GlobalTool {
    const dirs = try globalBinDirs(allocator, p);
    defer {
        for (dirs) |d| allocator.free(d.dir);
        allocator.free(dirs);
    }
    const exts: []const []const u8 = if (builtin.os.tag == .windows)
        &.{ ".exe", ".cmd", ".bat", "" }
    else
        &.{""};
    for (dirs) |d| {
        for (exts) |ext| {
            const fname = try std.fmt.allocPrint(allocator, "{s}{s}", .{ stem, ext });
            defer allocator.free(fname);
            const cand = try std.fs.path.join(allocator, &.{ d.dir, fname });
            if (pathExists(io, cand) and !pathIsDir(io, cand)) {
                return .{ .path = cand, .runtime = d.runtime };
            }
            allocator.free(cand);
        }
    }
    return null;
}

test "semver compare" {
    try std.testing.expectEqual(std.math.Order.lt, compareSemver("20.9.0", "20.11.1"));
    try std.testing.expectEqual(std.math.Order.gt, compareSemver("v22.0.0", "20.19.0"));
}
