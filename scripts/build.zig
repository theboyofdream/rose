const std = @import("std");
const builtin = @import("builtin");

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const io = init.io;

    const res = try std.process.run(allocator, io, .{
        .argv = &.{ "zig", "build", "--release=small" },
        .environ_map = init.environ_map,
    });
    if (res.stderr.len > 0) std.debug.print("{s}", .{res.stderr});
    if (res.stdout.len > 0) std.debug.print("{s}", .{res.stdout});
    switch (res.term) {
        .exited => |c| if (c != 0) return c,
        else => return 1,
    }

    const bin_name = if (builtin.os.tag == .windows) "rose.exe" else "rose";
    const bin_path = try std.fs.path.join(allocator, &.{ "zig-out", "bin", bin_name });
    const file = try std.Io.Dir.cwd().openFile(io, bin_path, .{});
    defer file.close(io);
    const stat = try file.stat(io);

    const kb = stat.size / 1024;
    std.debug.print("Built {s} ({d} bytes / {d} KB)\n", .{ bin_path, stat.size, kb });
    if (stat.size > 1048576) {
        std.debug.print("ERROR: binary exceeds 1 MB limit (1048576 bytes)\n", .{});
        return 1;
    }
    return 0;
}
