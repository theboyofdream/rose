const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const constants = @import("../constants.zig");
const errors = @import("../common/errors.zig");
const paths_mod = @import("../common/paths.zig");
const config_mod = @import("../common/config.zig");
const process_mod = @import("../common/process.zig");
const model = @import("../runtimes/model.zig");
const spec_mod = @import("../runtimes/spec.zig");
const index_cache = @import("../runtimes/index_cache.zig");
const install_mod = @import("../runtimes/install.zig");
const selection = @import("../runtimes/selection.zig");

pub const CliContext = struct {
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    paths: paths_mod.Paths,
    out: *Io.Writer,
    err_out: *Io.Writer,
    bin_name: []const u8,
    json_mode: bool = false,
    yes_mode: bool = false,
    dry_run: bool = false,

    pub fn emitError(self: *const CliContext, err: errors.AppError) u8 {
        if (self.json_mode) {
            err.writeJson(self.out) catch {};
        } else {
            err.writeText(self.err_out) catch {};
        }
        return 1;
    }
};

pub fn runHelp(ctx: *const CliContext) !u8 {
    try ctx.out.print(
        \\{s} {s} - JS runtime & package manager version manager (node, bun, deno)
        \\
        \\Usage: rose [OPTIONS] <COMMAND> [ARGS...]
        \\
        \\Commands:
        \\  install, i <target...>     Install runtime versions (e.g. node@20 bun@1.2 deno)
        \\  uninstall, rm <target...>  Uninstall runtime versions (or `self`)
        \\  use, default <target>      Set global default version (e.g. `rose use node@20`)
        \\  list, ls [runtime]         List installed versions
        \\  list-remote, lsr <rt>      List available remote versions
        \\  current                    Show active version per runtime
        \\  which <tool>               Show resolved executable path for a tool
        \\  run <target> [args...]     Run a runtime binary ad hoc
        \\  exec <target> -- <cmd...>  Run any command with runtime + globals on PATH
        \\  pin <target>               Write project pin file (.node-version / .bun-version / .deno-version)
        \\  unpin <runtime>            Remove project pin file
        \\  alias <name> <target>      Save a version alias
        \\  unalias <name>             Remove a saved alias
        \\  cache <dir|clean>          Inspect or clear download/index cache
        \\  setup                      Create shims in bin/ and print PATH instructions
        \\  doctor                     Check environment, shims, and foreign managers
        \\  version, -v                Print version
        \\  help, -h                   Print this help
        \\
        \\Options:
        \\  --json                     Structured JSON output
        \\  -y, --yes                  Skip confirmation prompts
        \\  -n, --dry-run              Preview changes without modifying disk
        \\
    , .{ constants.app_name, constants.app_version });
    return 0;
}

pub fn runVersion(ctx: *const CliContext) !u8 {
    if (ctx.json_mode) {
        try ctx.out.print("{{\"success\":true,\"data\":{{\"name\":\"{s}\",\"version\":\"{s}\"}}}}\n", .{ constants.app_name, constants.app_version });
    } else {
        try ctx.out.print("{s} {s}\n", .{ constants.app_name, constants.app_version });
    }
    return 0;
}

pub fn runInstall(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{
            .code = .invalid_spec,
            .title = "install requires at least one target (e.g. `rose install node@20`)",
        });
    }

    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    var had_err = false;
    for (args) |raw_arg| {
        const resolved_arg = cfg.aliases.get(raw_arg) orelse raw_arg;
        const ts = spec_mod.TargetSpec.parse(resolved_arg) catch {
            _ = ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target spec" });
            had_err = true;
            continue;
        };

        const plan = install_mod.planInstall(ctx.allocator, ctx.io, ctx.paths, ctx.environ_map, ts.runtime, ts.spec) catch |err| {
            _ = ctx.emitError(.{
                .code = switch (err) {
                    error.VersionNotFound => .version_not_found,
                    error.NetworkError, error.HttpStatusError => .network,
                    else => .index_unavailable,
                },
                .title = "failed to resolve install plan",
                .detail = raw_arg,
            });
            had_err = true;
            continue;
        };
        defer plan.deinit(ctx.allocator);

        if (ctx.dry_run) {
            if (ctx.json_mode) {
                try ctx.out.print("{{\"dry_run\":true,\"runtime\":\"{s}\",\"version\":\"{s}\",\"url\":\"{s}\",\"dest\":\"{s}\"}}\n", .{
                    plan.runtime.name(), plan.version, plan.url, plan.dest,
                });
            } else {
                try ctx.out.print("[dry-run] install {s}@{s}\n  url:  {s}\n  dest: {s}\n", .{
                    plan.runtime.name(), plan.version, plan.url, plan.dest,
                });
            }
            continue;
        }

        if (plan.installed) {
            if (!ctx.json_mode) {
                try ctx.out.print("{s}@{s} is already installed\n", .{ plan.runtime.name(), plan.version });
            }
            continue;
        }

        if (!ctx.json_mode) {
            try ctx.out.print("Installing {s}@{s}...\n", .{ plan.runtime.name(), plan.version });
        }

        install_mod.installFromPlan(ctx.allocator, ctx.io, ctx.paths, plan) catch |err| {
            _ = ctx.emitError(.{
                .code = switch (err) {
                    error.ChecksumMismatch => .checksum_mismatch,
                    error.NetworkError, error.HttpStatusError => .download_failed,
                    else => .store,
                },
                .title = "installation failed",
                .detail = raw_arg,
            });
            had_err = true;
            continue;
        };

        // If no global default is set yet for this runtime, set it automatically
        if (cfg.getDefault(plan.runtime.name()) == null) {
            try cfg.setDefault(ctx.allocator, plan.runtime.name(), plan.version);
            try cfg.save(ctx.allocator, ctx.io, ctx.paths);
        }

        if (ctx.json_mode) {
            try ctx.out.print("{{\"success\":true,\"runtime\":\"{s}\",\"version\":\"{s}\",\"path\":\"{s}\"}}\n", .{
                plan.runtime.name(), plan.version, plan.dest,
            });
        } else {
            try ctx.out.print("Installed {s}@{s} -> {s}\n", .{ plan.runtime.name(), plan.version, plan.dest });
        }
    }

    return if (had_err) 1 else 0;
}

pub fn runUninstall(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{
            .code = .invalid_spec,
            .title = "uninstall requires target(s) or `self`",
        });
    }

    if (std.mem.eql(u8, args[0], "self")) {
        if (ctx.dry_run) {
            try ctx.out.print("[dry-run] would remove {s}\n", .{ctx.paths.root});
            return 0;
        }
        Io.Dir.cwd().deleteTree(ctx.io, ctx.paths.root) catch {
            return ctx.emitError(.{
                .code = .store_busy,
                .title = "failed to remove rose data directory (close running shims first)",
                .detail = ctx.paths.root,
            });
        };
        try ctx.out.print("Removed {s}\n", .{ctx.paths.root});
        return 0;
    }

    var had_err = false;
    for (args) |arg| {
        const ts = spec_mod.TargetSpec.parse(arg) catch {
            _ = ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target spec", .detail = arg });
            had_err = true;
            continue;
        };

        const installed = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, ts.runtime);
        defer {
            for (installed) |v| ctx.allocator.free(v);
            ctx.allocator.free(installed);
        }

        var entries = try ctx.allocator.alloc(spec_mod.IndexEntry, installed.len);
        defer ctx.allocator.free(entries);
        for (installed, 0..) |v, i| entries[i] = .{ .version = v };

        const matched = spec_mod.resolveVersion(ts.spec, entries) orelse {
            _ = ctx.emitError(.{ .code = .not_installed, .title = "version not installed", .detail = arg });
            had_err = true;
            continue;
        };

        const vdir = try ctx.paths.versionDir(ctx.allocator, ts.runtime.name(), matched);
        defer ctx.allocator.free(vdir);

        if (ctx.dry_run) {
            try ctx.out.print("[dry-run] would remove {s}@{s} ({s})\n", .{ ts.runtime.name(), matched, vdir });
            continue;
        }

        try Io.Dir.cwd().deleteTree(ctx.io, vdir);
        if (!ctx.json_mode) {
            try ctx.out.print("Uninstalled {s}@{s}\n", .{ ts.runtime.name(), matched });
        }
    }
    return if (had_err) 1 else 0;
}

pub fn runUse(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "use requires a target (e.g. `rose use node@20`)" });
    }

    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    const raw = cfg.aliases.get(args[0]) orelse args[0];
    const ts = spec_mod.TargetSpec.parse(raw) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target spec", .detail = raw });
    };

    const installed = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, ts.runtime);
    defer {
        for (installed) |v| ctx.allocator.free(v);
        ctx.allocator.free(installed);
    }

    var entries = try ctx.allocator.alloc(spec_mod.IndexEntry, installed.len);
    defer ctx.allocator.free(entries);
    for (installed, 0..) |v, i| entries[i] = .{ .version = v };

    const matched = spec_mod.resolveVersion(ts.spec, entries) orelse {
        return ctx.emitError(.{
            .code = .not_installed,
            .title = "matching version is not installed",
            .detail = raw,
            .help = "run `rose install <target>` first",
        });
    };

    if (ctx.dry_run) {
        try ctx.out.print("[dry-run] would set global default {s} -> {s}\n", .{ ts.runtime.name(), matched });
        return 0;
    }

    try cfg.setDefault(ctx.allocator, ts.runtime.name(), matched);
    try cfg.save(ctx.allocator, ctx.io, ctx.paths);

    if (ctx.json_mode) {
        try ctx.out.print("{{\"success\":true,\"runtime\":\"{s}\",\"version\":\"{s}\"}}\n", .{ ts.runtime.name(), matched });
    } else {
        try ctx.out.print("Now using {s}@{s} (global default)\n", .{ ts.runtime.name(), matched });
    }
    return 0;
}

pub fn runList(ctx: *const CliContext, args: []const []const u8) !u8 {
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    var filter_rt: ?model.Runtime = null;
    if (args.len > 0) {
        filter_rt = model.Runtime.fromStr(args[0]) orelse {
            return ctx.emitError(.{ .code = .invalid_spec, .title = "unknown runtime", .detail = args[0] });
        };
    }

    for (model.Runtime.all) |rt| {
        if (filter_rt != null and filter_rt.? != rt) continue;
        const vers = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, rt);
        defer {
            for (vers) |v| ctx.allocator.free(v);
            ctx.allocator.free(vers);
        }
        const def = cfg.getDefault(rt.name());
        try ctx.out.print("{s}:\n", .{rt.name()});
        if (vers.len == 0) {
            try ctx.out.writeAll("  (none installed)\n");
        } else {
            for (vers) |v| {
                const is_def = if (def) |d| std.mem.eql(u8, d, v) else false;
                try ctx.out.print("  {s} {s}\n", .{ if (is_def) "*" else " ", v });
            }
        }
    }
    return 0;
}

pub fn runListRemote(ctx: *const CliContext, args: []const []const u8) !u8 {
    const raw = if (args.len > 0) args[0] else "node";
    const ts = spec_mod.TargetSpec.parse(raw) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target", .detail = raw });
    };

    const idx = index_cache.getIndex(ctx.allocator, ctx.io, ctx.paths, ctx.environ_map, ts.runtime, false) catch {
        return ctx.emitError(.{ .code = .index_unavailable, .title = "failed to fetch remote index" });
    };
    defer idx.deinit(ctx.allocator);

    var shown: usize = 0;
    for (idx.items) |e| {
        if (!ts.bare_runtime and ts.spec.kind == .major) {
            const t = model.parseSemverTuple(e.version);
            if (t[0] != ts.spec.major) continue;
        } else if (!ts.bare_runtime and ts.spec.kind == .lts_latest) {
            if (e.lts == null) continue;
        }
        if (e.lts) |l| {
            try ctx.out.print("{s} (LTS: {s})\n", .{ e.version, l });
        } else {
            try ctx.out.print("{s}\n", .{e.version});
        }
        shown += 1;
        if (shown >= 25) break;
    }
    return 0;
}

pub fn runCurrent(ctx: *const CliContext) !u8 {
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    const cwd = try std.process.currentPathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(cwd);

    for (model.Runtime.all) |rt| {
        const active = try selection.resolveActiveInstalled(ctx.allocator, ctx.io, ctx.paths, &cfg, cwd, rt);
        defer if (active) |a| ctx.allocator.free(a);
        try ctx.out.print("{s}: {s}\n", .{ rt.name(), active orelse "(none)" });
    }
    return 0;
}

pub fn runWhich(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "which requires a tool name (e.g. `rose which node`)" });
    }
    const tool = args[0];
    const rt = model.runtimeForTool(tool) orelse {
        return ctx.emitError(.{ .code = .unsupported, .title = "unknown managed tool", .detail = tool });
    };

    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    const cwd = try std.process.currentPathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(cwd);

    const active = (try selection.resolveActiveInstalled(ctx.allocator, ctx.io, ctx.paths, &cfg, cwd, rt)) orelse {
        return ctx.emitError(.{ .code = .not_installed, .title = "no installed version for tool", .detail = tool });
    };
    defer ctx.allocator.free(active);

    const p = try model.runtimeToolPath(ctx.allocator, ctx.io, ctx.paths, rt, active, tool);
    defer ctx.allocator.free(p);
    try ctx.out.print("{s}\n", .{p});
    return 0;
}

pub fn runRun(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "run requires a target (e.g. `rose run node@20 -v`)" });
    }
    const ts = spec_mod.TargetSpec.parse(args[0]) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target", .detail = args[0] });
    };

    const installed = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, ts.runtime);
    defer {
        for (installed) |v| ctx.allocator.free(v);
        ctx.allocator.free(installed);
    }
    var entries = try ctx.allocator.alloc(spec_mod.IndexEntry, installed.len);
    defer ctx.allocator.free(entries);
    for (installed, 0..) |v, i| entries[i] = .{ .version = v };

    const matched = spec_mod.resolveVersion(ts.spec, entries) orelse {
        return ctx.emitError(.{ .code = .not_installed, .title = "version not installed", .detail = args[0] });
    };

    const exe = try model.runtimeToolPath(ctx.allocator, ctx.io, ctx.paths, ts.runtime, matched, ts.runtime.primaryTool());
    defer ctx.allocator.free(exe);

    var env = try model.buildRuntimeEnv(ctx.allocator, ctx.paths, ts.runtime, matched);
    defer env.deinit(ctx.allocator);

    return process_mod.spawnAndForward(ctx.allocator, ctx.io, ctx.environ_map, exe, args[1..], env.injection());
}

pub fn runExec(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len < 2) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "exec requires <target> [--] <command...>" });
    }
    const ts = spec_mod.TargetSpec.parse(args[0]) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target", .detail = args[0] });
    };

    const installed = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, ts.runtime);
    defer {
        for (installed) |v| ctx.allocator.free(v);
        ctx.allocator.free(installed);
    }
    var entries = try ctx.allocator.alloc(spec_mod.IndexEntry, installed.len);
    defer ctx.allocator.free(entries);
    for (installed, 0..) |v, i| entries[i] = .{ .version = v };

    const matched = spec_mod.resolveVersion(ts.spec, entries) orelse {
        return ctx.emitError(.{ .code = .not_installed, .title = "version not installed", .detail = args[0] });
    };

    var cmd_idx: usize = 1;
    if (std.mem.eql(u8, args[1], "--")) cmd_idx = 2;
    if (cmd_idx >= args.len) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "exec requires a command after target" });
    }

    var env = try model.buildRuntimeEnv(ctx.allocator, ctx.paths, ts.runtime, matched);
    defer env.deinit(ctx.allocator);

    return process_mod.spawnAndForward(ctx.allocator, ctx.io, ctx.environ_map, args[cmd_idx], args[cmd_idx + 1 ..], env.injection());
}

pub fn runPin(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "pin requires a target (e.g. `rose pin node@20`)" });
    }
    const ts = spec_mod.TargetSpec.parse(args[0]) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target", .detail = args[0] });
    };
    const filename = switch (ts.runtime) {
        .node => ".node-version",
        .bun => ".bun-version",
        .deno => ".deno-version",
    };
    if (ctx.dry_run) {
        try ctx.out.print("[dry-run] would write `{s}` to {s}\n", .{ ts.spec.text, filename });
        return 0;
    }
    const data = try std.fmt.allocPrint(ctx.allocator, "{s}\n", .{ts.spec.text});
    defer ctx.allocator.free(data);
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = filename, .data = data });
    try ctx.out.print("Pinned {s} -> {s} in {s}\n", .{ ts.runtime.name(), ts.spec.text, filename });
    return 0;
}

pub fn runUnpin(ctx: *const CliContext, args: []const []const u8) !u8 {
    const rt = if (args.len > 0) (model.Runtime.fromStr(args[0]) orelse .node) else model.Runtime.node;
    const filename = switch (rt) {
        .node => ".node-version",
        .bun => ".bun-version",
        .deno => ".deno-version",
    };
    if (ctx.dry_run) {
        try ctx.out.print("[dry-run] would remove {s}\n", .{filename});
        return 0;
    }
    Io.Dir.cwd().deleteFile(ctx.io, filename) catch {};
    try ctx.out.print("Removed {s}\n", .{filename});
    return 0;
}

pub fn runAlias(ctx: *const CliContext, args: []const []const u8) !u8 {
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    if (args.len == 0) {
        var it = cfg.aliases.iterator();
        while (it.next()) |e| {
            try ctx.out.print("{s} -> {s}\n", .{ e.key_ptr.*, e.value_ptr.* });
        }
        return 0;
    }
    if (args.len < 2) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "alias requires <name> <target>" });
    }
    try cfg.setAlias(ctx.allocator, args[0], args[1]);
    try cfg.save(ctx.allocator, ctx.io, ctx.paths);
    try ctx.out.print("Alias `{s}` -> `{s}`\n", .{ args[0], args[1] });
    return 0;
}

pub fn runUnalias(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "unalias requires <name>" });
    }
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    _ = cfg.removeAlias(ctx.allocator, args[0]);
    try cfg.save(ctx.allocator, ctx.io, ctx.paths);
    try ctx.out.print("Removed alias `{s}`\n", .{args[0]});
    return 0;
}

pub fn runCache(ctx: *const CliContext, args: []const []const u8) !u8 {
    const cache_dir = try ctx.paths.cacheDir(ctx.allocator);
    defer ctx.allocator.free(cache_dir);

    if (args.len == 0 or std.mem.eql(u8, args[0], "dir")) {
        try ctx.out.print("{s}\n", .{cache_dir});
        return 0;
    }
    if (std.mem.eql(u8, args[0], "clean")) {
        if (ctx.dry_run) {
            try ctx.out.print("[dry-run] would clean {s}\n", .{cache_dir});
            return 0;
        }
        Io.Dir.cwd().deleteTree(ctx.io, cache_dir) catch {};
        try ctx.out.print("Cleaned cache: {s}\n", .{cache_dir});
        return 0;
    }
    return ctx.emitError(.{ .code = .unsupported, .title = "unknown cache operation", .detail = args[0] });
}

pub fn runSetup(ctx: *const CliContext) !u8 {
    const bin_dir = try ctx.paths.binDir(ctx.allocator);
    defer ctx.allocator.free(bin_dir);

    const globals_bin = try ctx.paths.globalsBinDir(ctx.allocator);
    defer ctx.allocator.free(globals_bin);

    if (!ctx.dry_run) {
        try paths_mod.ensureDir(ctx.io, bin_dir);
        try paths_mod.ensureDir(ctx.io, globals_bin);
    }

    const self_exe = try std.process.executablePathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(self_exe);

    const ext = if (builtin.os.tag == .windows) ".exe" else "";
    for (model.Runtime.all) |rt| {
        for (rt.tools()) |t| {
            const fname = try std.fmt.allocPrint(ctx.allocator, "{s}{s}", .{ t, ext });
            defer ctx.allocator.free(fname);
            const target = try std.fs.path.join(ctx.allocator, &.{ bin_dir, fname });
            defer ctx.allocator.free(target);

            if (!ctx.dry_run) {
                try Io.Dir.cwd().copyFile(self_exe, Io.Dir.cwd(), target, ctx.io, .{});
            }
        }
    }

    try ctx.out.print(
        \\Shims ready in: {s}
        \\Global packages bin: {s}
        \\
        \\Add both directories to your PATH (ahead of other node managers) to use shims:
        \\  {s}
        \\  {s}
        \\
    , .{ bin_dir, globals_bin, bin_dir, globals_bin });
    return 0;
}

pub fn runDoctor(ctx: *const CliContext) !u8 {
    const bin_dir = try ctx.paths.binDir(ctx.allocator);
    defer ctx.allocator.free(bin_dir);

    const path_env = ctx.environ_map.get("PATH") orelse ctx.environ_map.get("Path") orelse "";
    const on_path = std.mem.indexOf(u8, path_env, bin_dir) != null;

    try ctx.out.print("Rose Environment Doctor:\n", .{});
    try ctx.out.print("  [OK] Data directory: {s}\n", .{ctx.paths.root});
    try ctx.out.print("  [{s}] PATH shims: {s}\n", .{
        if (on_path) "OK" else "WARN",
        if (on_path) bin_dir else "not found on PATH",
    });

    for (model.Runtime.all) |rt| {
        const vers = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, rt);
        defer {
            for (vers) |v| ctx.allocator.free(v);
            ctx.allocator.free(vers);
        }
        try ctx.out.print("  [OK] {s} versions: {d} installed\n", .{ rt.name(), vers.len });
    }
    return 0;
}
