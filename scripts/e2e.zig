const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

fn runChecked(
    allocator: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    cwd: ?[]const u8,
    argv: []const []const u8,
) ![]u8 {
    var child_env = try env.clone(allocator);
    defer child_env.deinit();

    const res = try std.process.run(allocator, io, .{
        .argv = argv,
        .environ_map = &child_env,
        .cwd = if (cwd) |c| .{ .path = c } else .inherit,
    });
    switch (res.term) {
        .exited => |code| {
            if (code != 0) {
                std.debug.print("FAILED ({d}): {s}\nstdout:\n{s}\nstderr:\n{s}\n", .{ code, argv[0], res.stdout, res.stderr });
                return error.CommandFailed;
            }
        },
        else => return error.CommandFailed,
    }
    return res.stdout;
}

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const io = init.io;

    // 1. Build ReleaseSmall and verify <= 1 MB
    _ = try runChecked(allocator, io, init.environ_map, null, &.{ "zig", "run", "scripts/build.zig" });

    const bin_name = if (builtin.os.tag == .windows) "rose.exe" else "rose";
    const rose_rel = try std.fs.path.join(allocator, &.{ "zig-out", "bin", bin_name });
    const rose_exe = try Io.Dir.cwd().realPathFileAlloc(io, rose_rel, allocator);

    // 2. Isolated temp user data directory (never touches host system)
    const temp_rel = ".zig-cache/e2e_home";
    Io.Dir.cwd().deleteTree(io, temp_rel) catch {};
    try Io.Dir.cwd().createDirPath(io, temp_rel);
    defer Io.Dir.cwd().deleteTree(io, temp_rel) catch {};

    const temp_abs = try Io.Dir.cwd().realPathFileAlloc(io, temp_rel, allocator);
    var env = try init.environ_map.clone(allocator);
    defer env.deinit();
    if (builtin.os.tag == .windows) {
        try env.put("LOCALAPPDATA", temp_abs);
    } else {
        try env.put("XDG_DATA_HOME", temp_abs);
    }

    std.debug.print("[1/6] --help, version, doctor...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--help" });
    const ver_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "version" });
    if (std.mem.indexOf(u8, ver_out, "rose ") == null) return error.UnexpectedOutput;
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "doctor" });

    std.debug.print("[2/6] --dry-run install node@20 bun@1.2 deno...\n", .{});
    const dry_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--dry-run", "install", "node@20", "bun@1.2", "deno" });
    if (std.mem.indexOf(u8, dry_out, "node@20.") == null) return error.UnexpectedOutput;
    if (std.mem.indexOf(u8, dry_out, "bun@1.2.") == null) return error.UnexpectedOutput;
    if (std.mem.indexOf(u8, dry_out, "deno@") == null) return error.UnexpectedOutput;

    std.debug.print("[3/6] install node@20 + use + run...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "install", "node@20" });
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "use", "node@20" });
    const node_ver = try runChecked(allocator, io, &env, null, &.{ rose_exe, "run", "node@20", "-v" });
    if (!std.mem.startsWith(u8, node_ver, "v20.")) return error.UnexpectedOutput;

    std.debug.print("[4/6] setup shims & .cmd forwarding...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "setup" });
    const ext = if (builtin.os.tag == .windows) ".exe" else "";
    const shim_node = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", try std.fmt.allocPrint(allocator, "node{s}", .{ext}) });
    const shim_npm = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", try std.fmt.allocPrint(allocator, "npm{s}", .{ext}) });

    const s_node_ver = try runChecked(allocator, io, &env, null, &.{ shim_node, "-v" });
    if (!std.mem.eql(u8, std.mem.trim(u8, s_node_ver, " \r\n"), std.mem.trim(u8, node_ver, " \r\n"))) {
        return error.UnexpectedOutput;
    }
    const s_npm_ver = try runChecked(allocator, io, &env, null, &.{ shim_npm, "-v" });
    std.debug.print("  npm -v via shim: {s}", .{s_npm_ver});

    std.debug.print("[5/6] pin / current / unpin...\n", .{});
    _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "pin", "node@20" });
    const cur_out = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "current" });
    if (std.mem.indexOf(u8, cur_out, "node: 20.") == null) return error.UnexpectedOutput;
    _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "unpin", "node" });

    std.debug.print("[6/6] uninstall node@20...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "uninstall", "node@20" });
    const ls_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list", "node" });
    if (std.mem.indexOf(u8, ls_out, "none installed") == null) return error.UnexpectedOutput;

    std.debug.print("ALL E2E TESTS PASSED!\n", .{});
    return 0;
}
