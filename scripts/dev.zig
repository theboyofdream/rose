const std = @import("std");
const builtin = @import("builtin");

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(allocator);

    const build_res = try std.process.run(allocator, io, .{
        .argv = &.{ "zig", "build" },
        .environ_map = init.environ_map,
    });
    switch (build_res.term) {
        .exited => |c| if (c != 0) {
            std.debug.print("{s}\n", .{build_res.stderr});
            return c;
        },
        else => return 1,
    }

    var env_map = try init.environ_map.clone(allocator);
    defer env_map.deinit();

    const temp_dir = ".zig-cache/dev_home";
    std.Io.Dir.cwd().deleteTree(io, temp_dir) catch {};
    try std.Io.Dir.cwd().createDirPath(io, temp_dir);
    defer std.Io.Dir.cwd().deleteTree(io, temp_dir) catch {};

    const abs_temp = try std.Io.Dir.cwd().realPathFileAlloc(io, temp_dir, allocator);
    if (builtin.os.tag == .windows) {
        try env_map.put("LOCALAPPDATA", abs_temp);
    } else {
        try env_map.put("XDG_DATA_HOME", abs_temp);
    }
    // Never modify the host user's PATH from dev runs.
    try env_map.put("ROSE_SKIP_PATH_SETUP", "1");

    const bin_name = if (builtin.os.tag == .windows) "rose.exe" else "rose";
    const bin_path = try std.fs.path.join(allocator, &.{ "zig-out", "bin", bin_name });

    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(allocator, bin_path);
    if (args.len > 1) try argv.appendSlice(allocator, args[1..]);

    var child = try std.process.spawn(io, .{
        .argv = argv.items,
        .environ_map = &env_map,
        .stdin = .inherit,
        .stdout = .inherit,
        .stderr = .inherit,
    });
    const term = try child.wait(io);
    return switch (term) {
        .exited => |c| c,
        else => 1,
    };
}
