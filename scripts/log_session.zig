const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(allocator);

    if (args.len < 3) {
        std.debug.print("Usage: zig run scripts/log_session.zig -- <title> <body_line...>\n", .{});
        return 1;
    }

    const title = args[1];
    const now = Io.Clock.real.now(io);
    const secs_i64: i64 = @intCast(@divTrunc(now.nanoseconds, std.time.ns_per_s));
    const epoch_secs: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(0, secs_i64)) };
    const day_secs = epoch_secs.getDaySeconds();
    const year_day = epoch_secs.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();

    const ts = try std.fmt.allocPrint(allocator, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        day_secs.getHoursIntoDay(),
        day_secs.getMinutesIntoHour(),
        day_secs.getSecondsIntoMinute(),
    });

    var buf: Io.Writer.Allocating = .init(allocator);
    defer buf.deinit();
    const w = &buf.writer;

    // Read existing sessions.log if present so we cleanly append
    const existing = Io.Dir.cwd().readFileAlloc(io, "docs/sessions.log", allocator, .limited(8 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => try allocator.dupe(u8, ""),
        else => return err,
    };
    try w.writeAll(existing);
    if (existing.len > 0 and existing[existing.len - 1] != '\n') {
        try w.writeByte('\n');
    }
    if (existing.len > 0) {
        try w.writeByte('\n');
    }

    try w.print("{s}\n{s}\n\n", .{ ts, title });
    for (args[2..]) |line| {
        try w.print("{s}\n", .{line});
    }

    try Io.Dir.cwd().writeFile(io, .{ .sub_path = "docs/sessions.log", .data = buf.written() });
    std.debug.print("Logged session at {s}: {s}\n", .{ ts, title });
    return 0;
}
