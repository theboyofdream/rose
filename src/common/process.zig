const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

pub const EnvInjection = struct {
    prepend_paths: []const []const u8 = &.{},
    npm_prefix: ?[]const u8 = null,
    pnpm_home: ?[]const u8 = null,
    bun_install: ?[]const u8 = null,
    deno_install_root: ?[]const u8 = null,
};

pub fn isWindowsBatchScript(path: []const u8) bool {
    if (builtin.os.tag != .windows) return false;
    return std.ascii.endsWithIgnoreCase(path, ".cmd") or
        std.ascii.endsWithIgnoreCase(path, ".bat");
}

/// cmd.exe re-parses its command line, so an argument containing a double
/// quote or a newline (or a %VAR%-style pair, which cmd expands before the
/// batch file ever runs) cannot be passed through safely via argv spawn.
/// Reject those instead of allowing quote-breakout command injection.
fn batchArgUnsafe(arg: []const u8) bool {
    if (std.mem.indexOfAny(u8, arg, "\"\r\n") != null) return true;
    if (std.mem.indexOfScalar(u8, arg, '%')) |first| {
        if (std.mem.indexOfScalar(u8, arg[first + 1 ..], '%') != null) return true;
    }
    return false;
}

fn isFile(io: Io, path: []const u8) bool {
    var f = Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    defer f.close(io);
    const st = f.stat(io) catch return false;
    return st.kind == .file;
}

/// Resolve a bare command name against `search_path` (the PATH we computed for
/// the child). Needed on Windows: CreateProcess searches the *parent's* PATH,
/// ignoring the environment block we pass, so rose-injected dirs would lose
/// to a previously installed host node. Returns owned path or null.
fn resolveInPath(allocator: std.mem.Allocator, io: Io, name: []const u8, search_path: []const u8, sep: u8) !?[]u8 {
    const exts: []const []const u8 = if (builtin.os.tag == .windows)
        &.{ "", ".exe", ".cmd", ".bat" }
    else
        &.{""};
    var it = std.mem.splitScalar(u8, search_path, sep);
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        for (exts) |ext| {
            const fname = if (ext.len == 0)
                try allocator.dupe(u8, name)
            else
                try std.fmt.allocPrint(allocator, "{s}{s}", .{ name, ext });
            defer allocator.free(fname);
            const cand = try std.fs.path.join(allocator, &.{ dir, fname });
            if (isFile(io, cand)) return cand;
            allocator.free(cand);
        }
    }
    return null;
}

fn hasPathSeparator(p: []const u8) bool {
    if (builtin.os.tag == .windows) {
        return std.mem.indexOfAny(u8, p, "/\\") != null;
    }
    return std.mem.indexOfScalar(u8, p, '/') != null;
}

pub fn spawnAndForward(
    allocator: std.mem.Allocator,
    io: Io,
    base_environ: *const std.process.Environ.Map,
    exe_path: []const u8,
    args: []const []const u8,
    env_inj: EnvInjection,
) !u8 {
    var env_map = try base_environ.clone(allocator);
    defer env_map.deinit();

    // Build updated PATH
    const path_key = if (builtin.os.tag == .windows) "Path" else "PATH";
    const sep: u8 = if (builtin.os.tag == .windows) ';' else ':';

    var new_path: std.ArrayList(u8) = .empty;
    defer new_path.deinit(allocator);

    for (env_inj.prepend_paths) |p| {
        if (p.len == 0) continue;
        if (new_path.items.len > 0) try new_path.append(allocator, sep);
        try new_path.appendSlice(allocator, p);
    }

    const existing_path = env_map.get("PATH") orelse env_map.get("Path");
    if (existing_path) |ep| {
        if (ep.len > 0) {
            if (new_path.items.len > 0) try new_path.append(allocator, sep);
            try new_path.appendSlice(allocator, ep);
        }
    }

    try env_map.put(path_key, new_path.items);
    if (builtin.os.tag == .windows) {
        _ = env_map.swapRemove("PATH");
        try env_map.put("PATH", new_path.items);
    }

    if (env_inj.npm_prefix) |v| try env_map.put("NPM_CONFIG_PREFIX", v);
    if (env_inj.pnpm_home) |v| try env_map.put("PNPM_HOME", v);
    if (env_inj.bun_install) |v| try env_map.put("BUN_INSTALL", v);
    if (env_inj.deno_install_root) |v| try env_map.put("DENO_INSTALL_ROOT", v);

    // Resolve bare command names against the child's (injected) PATH, not
    // the parent's -- see resolveInPath.
    var resolved_exe: ?[]u8 = null;
    defer if (resolved_exe) |r| allocator.free(r);
    var effective_exe: []const u8 = exe_path;
    if (!std.fs.path.isAbsolute(exe_path) and !hasPathSeparator(exe_path)) {
        if (try resolveInPath(allocator, io, exe_path, new_path.items, sep)) |r| {
            resolved_exe = r;
            effective_exe = r;
        }
    }

    if (isWindowsBatchScript(effective_exe)) {
        for (args) |a| {
            if (batchArgUnsafe(a)) return error.UnsafeBatchArg;
        }
    }

    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);

    if (isWindowsBatchScript(effective_exe)) {
        try argv.append(allocator, "cmd.exe");
        try argv.append(allocator, "/c");
        try argv.append(allocator, effective_exe);
    } else {
        try argv.append(allocator, effective_exe);
    }
    try argv.appendSlice(allocator, args);

    var child = try std.process.spawn(io, .{
        .argv = argv.items,
        .environ_map = &env_map,
        .stdin = .inherit,
        .stdout = .inherit,
        .stderr = .inherit,
    });

    const term = try child.wait(io);
    return switch (term) {
        .exited => |code| code,
        .signal => 1,
        .stopped => 1,
        .unknown => 1,
    };
}

test "windows batch detection" {
    if (builtin.os.tag == .windows) {
        try std.testing.expect(isWindowsBatchScript("C:\\node\\npm.cmd"));
        try std.testing.expect(isWindowsBatchScript("C:\\node\\YARN.BAT"));
        try std.testing.expect(!isWindowsBatchScript("C:\\node\\node.exe"));
    }
}
