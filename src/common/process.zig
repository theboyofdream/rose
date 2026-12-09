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
    const sep = if (builtin.os.tag == .windows) ";" else ":";

    var new_path: std.ArrayList(u8) = .empty;
    defer new_path.deinit(allocator);

    for (env_inj.prepend_paths) |p| {
        if (p.len == 0) continue;
        if (new_path.items.len > 0) try new_path.appendSlice(allocator, sep);
        try new_path.appendSlice(allocator, p);
    }

    const existing_path = env_map.get("PATH") orelse env_map.get("Path");
    if (existing_path) |ep| {
        if (ep.len > 0) {
            if (new_path.items.len > 0) try new_path.appendSlice(allocator, sep);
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

    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);

    if (isWindowsBatchScript(exe_path)) {
        try argv.append(allocator, "cmd.exe");
        try argv.append(allocator, "/c");
        try argv.append(allocator, exe_path);
    } else {
        try argv.append(allocator, exe_path);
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
