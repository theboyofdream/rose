const std = @import("std");
const Io = std.Io;
const constants = @import("../constants.zig");
const paths_mod = @import("../common/paths.zig");
const config_mod = @import("../common/config.zig");
const model = @import("../runtimes/model.zig");

/// Future TUI entry point. Currently renders a clean, zero-overhead summary
/// and points to CLI commands; can be expanded with raw VT100/Win32 TUI later.
pub fn runDashboard(
    allocator: std.mem.Allocator,
    io: Io,
    p: paths_mod.Paths,
    cfg: *const config_mod.Config,
    out: *Io.Writer,
) !u8 {
    try out.print("{s} {s} ({s})\n", .{ constants.app_name, constants.app_version, p.root });
    try out.writeAll("Installed runtimes:\n");
    for (model.Runtime.all) |rt| {
        const vers = try model.listInstalledVersions(allocator, io, p, rt);
        defer {
            for (vers) |v| allocator.free(v);
            allocator.free(vers);
        }
        const def = cfg.getDefault(rt.name()) orelse "(none)";
        try out.print("  {s:<5} default={s:<10} installed={d}\n", .{ rt.name(), def, vers.len });
    }
    try out.writeAll("\nRun `rose --help` for commands.\n");
    return 0;
}
