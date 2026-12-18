const std = @import("std");
const Io = std.Io;

pub const constants = @import("constants.zig");
pub const errors = @import("common/errors.zig");
pub const paths = @import("common/paths.zig");
pub const config = @import("common/config.zig");
pub const http = @import("common/http.zig");
pub const archive = @import("common/archive.zig");
pub const process = @import("common/process.zig");
pub const user_path = @import("common/user_path.zig");
pub const model = @import("runtimes/model.zig");
pub const spec = @import("runtimes/spec.zig");
pub const index_cache = @import("runtimes/index_cache.zig");
pub const install = @import("runtimes/install.zig");
pub const selection = @import("runtimes/selection.zig");
pub const commands = @import("commands/commands.zig");
pub const tui = @import("tui/tui.zig");

fn getBinStem(argv0: []const u8) []const u8 {
    const base = std.fs.path.basename(argv0);
    const stem = std.fs.path.stem(base);
    return if (stem.len == 0) "rose" else stem;
}

fn cmdEq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.arena.allocator();
    const io = init.io;

    var stdout_buf: [4096]u8 = undefined;
    var stderr_buf: [4096]u8 = undefined;
    var stdout_w: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    var stderr_w: Io.File.Writer = .init(.stderr(), io, &stderr_buf);
    const out = &stdout_w.interface;
    const err_out = &stderr_w.interface;
    defer out.flush() catch {};
    defer err_out.flush() catch {};

    var json_mode = false;
    return runMain(init, allocator, out, err_out, &json_mode) catch |err| {
        // Last-resort structured error: never leak a raw Zig error trace.
        const app_err: errors.AppError = switch (err) {
            error.UnsafeBatchArg => .{
                .code = .unsupported,
                .title = "argument cannot be passed safely to a .cmd/.bat script",
                .help = "remove embedded quotes, newlines, or %VAR% patterns from the argument",
            },
            error.FileNotFound => .{
                .code = .not_installed,
                .title = "file not found",
                .detail = @errorName(err),
            },
            error.InvalidConfig => .{
                .code = .store,
                .title = "config.json is corrupt or unreadable",
                .help = "fix or delete the config.json in the rose data directory",
            },
            else => .{
                .code = .store,
                .title = "operation failed",
                .detail = @errorName(err),
            },
        };
        if (json_mode) {
            app_err.writeJson(out) catch {};
        } else {
            app_err.writeText(err_out) catch {};
        }
        return 1;
    };
}

fn runMain(
    init: std.process.Init,
    allocator: std.mem.Allocator,
    out: *Io.Writer,
    err_out: *Io.Writer,
    json_flag: *bool,
) !u8 {
    const io = init.io;
    const args = try init.minimal.args.toSlice(allocator);

    const p = try paths.Paths.initDefault(allocator, init.environ_map);
    const bin_name = if (args.len > 0) getBinStem(args[0]) else "rose";

    // 1. Shim dispatch: if invoked as node, npm, npx, corepack, pnpm, yarn, bun, bunx, deno
    if (!std.ascii.eqlIgnoreCase(bin_name, "rose")) {
        const rt = model.runtimeForTool(bin_name) orelse {
            // Generic global-tool shim (created by setup for tools installed
            // via npm/pnpm/bun/deno -g): forward to the real global binary
            // with the owning runtime's environment injected.
            if (try model.findGlobalTool(allocator, io, p, bin_name)) |gt| {
                defer allocator.free(gt.path);
                var cfg = try config.Config.load(allocator, io, p);
                defer cfg.deinit(allocator);
                const cwd = try std.process.currentPathAlloc(io, allocator);
                defer allocator.free(cwd);
                const fwd: []const []const u8 = if (args.len > 1) args[1..] else &.{};
                if (try selection.resolveActiveInstalled(allocator, io, p, &cfg, cwd, gt.runtime)) |active| {
                    defer allocator.free(active);
                    var env = try model.buildRuntimeEnv(allocator, p, gt.runtime, active);
                    defer env.deinit(allocator);
                    return process.spawnAndForward(allocator, io, init.environ_map, gt.path, fwd, env.injection());
                }
                return process.spawnAndForward(allocator, io, init.environ_map, gt.path, fwd, .{});
            }
            const e: errors.AppError = .{
                .code = .unsupported,
                .title = "unknown tool name (not a rose shim)",
                .detail = bin_name,
                .help = "rename the executable to a managed tool (node, bun, deno, ...) or `rose`",
            };
            try e.writeText(err_out);
            return 1;
        };
        {
            var cfg = try config.Config.load(allocator, io, p);
            defer cfg.deinit(allocator);

            const cwd = try std.process.currentPathAlloc(io, allocator);
            defer allocator.free(cwd);

            const active = (try selection.resolveActiveInstalled(allocator, io, p, &cfg, cwd, rt)) orelse {
                const e: errors.AppError = .{
                    .code = .not_installed,
                    .title = "no installed version for shimmed tool",
                    .detail = bin_name,
                    .help = "run `rose install node` (or bun/deno) first",
                };
                try e.writeText(err_out);
                return 1;
            };
            defer allocator.free(active);

            var target = try model.runtimeToolPath(allocator, io, p, rt, active, bin_name);
            defer allocator.free(target);

            var fwd_args: std.ArrayList([]const u8) = .empty;
            defer fwd_args.deinit(allocator);

            // Fallback: if pnpm/yarn isn't directly installed, route via corepack <tool>
            if (!model.pathExists(io, target) and
                (std.ascii.eqlIgnoreCase(bin_name, "pnpm") or std.ascii.eqlIgnoreCase(bin_name, "yarn")))
            {
                const cp = try model.runtimeToolPath(allocator, io, p, .node, active, "corepack");
                if (model.pathExists(io, cp)) {
                    allocator.free(target);
                    target = cp;
                    try fwd_args.append(allocator, bin_name);
                } else {
                    allocator.free(cp);
                }
            }

            if (!model.pathExists(io, target)) {
                const e: errors.AppError = .{
                    .code = .not_installed,
                    .title = "target tool executable not found",
                    .detail = target,
                };
                try e.writeText(err_out);
                return 1;
            }

            if (args.len > 1) try fwd_args.appendSlice(allocator, args[1..]);

            var env = try model.buildRuntimeEnv(allocator, p, rt, active);
            defer env.deinit(allocator);

            return process.spawnAndForward(allocator, io, init.environ_map, target, fwd_args.items, env.injection());
        }
    }

    // 2. CLI flag & subcommand parsing
    var ctx: commands.CliContext = .{
        .allocator = allocator,
        .io = io,
        .environ_map = init.environ_map,
        .paths = p,
        .out = out,
        .err_out = err_out,
        .bin_name = bin_name,
    };

    var cmd: ?[]const u8 = null;
    var sub_args: std.ArrayList([]const u8) = .empty;
    defer sub_args.deinit(allocator);

    var seen_dashdash = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        // `run`/`exec` payloads are forwarded verbatim (flags belong to the child).
        if (cmd != null and (cmdEq(cmd.?, "run") or cmdEq(cmd.?, "exec"))) {
            try sub_args.append(allocator, arg);
            continue;
        }
        if (seen_dashdash) {
            if (cmd == null) {
                cmd = arg;
            } else {
                try sub_args.append(allocator, arg);
            }
            continue;
        }
        if (std.mem.eql(u8, arg, "--")) {
            seen_dashdash = true;
        } else if (std.mem.eql(u8, arg, "--json")) {
            ctx.json_mode = true;
            json_flag.* = true;
        } else if (std.mem.eql(u8, arg, "--yes") or std.mem.eql(u8, arg, "-y")) {
            ctx.yes_mode = true;
        } else if (std.mem.eql(u8, arg, "--dry-run") or std.mem.eql(u8, arg, "-n")) {
            ctx.dry_run = true;
        } else if ((std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-v")) and cmd == null) {
            return commands.runVersion(&ctx);
        } else if ((std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) and cmd == null) {
            return commands.runHelp(&ctx);
        } else if (arg.len > 0 and arg[0] == '-' and cmd == null) {
            return ctx.emitError(.{ .code = .unsupported, .title = "unknown flag", .detail = arg });
        } else if (cmd == null) {
            cmd = arg;
        } else {
            try sub_args.append(allocator, arg);
        }
    }

    const command = cmd orelse {
        var cfg = try config.Config.load(allocator, io, p);
        defer cfg.deinit(allocator);
        return tui.runDashboard(allocator, io, p, &cfg, out);
    };

    if (cmdEq(command, "help")) return commands.runHelp(&ctx);
    if (cmdEq(command, "version")) return commands.runVersion(&ctx);
    if (cmdEq(command, "install") or cmdEq(command, "i")) return commands.runInstall(&ctx, sub_args.items);
    if (cmdEq(command, "uninstall") or cmdEq(command, "rm") or cmdEq(command, "un")) return commands.runUninstall(&ctx, sub_args.items);
    if (cmdEq(command, "use") or cmdEq(command, "default")) return commands.runUse(&ctx, sub_args.items);
    if (cmdEq(command, "list") or cmdEq(command, "ls")) return commands.runList(&ctx, sub_args.items);
    if (cmdEq(command, "list-remote") or cmdEq(command, "lsr")) return commands.runListRemote(&ctx, sub_args.items);
    if (cmdEq(command, "current")) return commands.runCurrent(&ctx, sub_args.items);
    if (cmdEq(command, "which")) return commands.runWhich(&ctx, sub_args.items);
    if (cmdEq(command, "run")) return commands.runRun(&ctx, sub_args.items);
    if (cmdEq(command, "exec")) return commands.runExec(&ctx, sub_args.items);
    if (cmdEq(command, "pin")) return commands.runPin(&ctx, sub_args.items);
    if (cmdEq(command, "unpin")) return commands.runUnpin(&ctx, sub_args.items);
    if (cmdEq(command, "alias")) return commands.runAlias(&ctx, sub_args.items);
    if (cmdEq(command, "unalias")) return commands.runUnalias(&ctx, sub_args.items);
    if (cmdEq(command, "cache")) return commands.runCache(&ctx, sub_args.items);
    if (cmdEq(command, "setup")) return commands.runSetup(&ctx, sub_args.items);
    if (cmdEq(command, "update")) return commands.runUpdate(&ctx, sub_args.items);
    if (cmdEq(command, "doctor")) return commands.runDoctor(&ctx, sub_args.items);

    return ctx.emitError(.{ .code = .unsupported, .title = "unknown command", .detail = command });
}

test {
    std.testing.refAllDecls(@This());
}
