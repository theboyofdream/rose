const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const constants = @import("../constants.zig");
const errors = @import("../common/errors.zig");
const paths_mod = @import("../common/paths.zig");
const user_path_mod = @import("../common/user_path.zig");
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

/// Follow alias -> alias chains (bounded, cycle-safe). Returns `raw` itself
/// when no alias matches; a cycle returns some name in the cycle, which then
/// fails spec parsing downstream as an invalid spec.
fn resolveAlias(cfg: *const config_mod.Config, raw: []const u8) []const u8 {
    var cur = raw;
    var depth: usize = 0;
    while (depth < 8) : (depth += 1) {
        const nxt = cfg.aliases.get(cur) orelse break;
        if (std.mem.eql(u8, nxt, cur)) break;
        cur = nxt;
        if (std.mem.eql(u8, cur, raw)) break;
    }
    return cur;
}

/// Reject unexpected positional arguments instead of silently ignoring them.
fn tooManyArgs(ctx: *const CliContext, args: []const []const u8, max: usize) ?u8 {
    if (args.len <= max) return null;
    return ctx.emitError(.{
        .code = .invalid_spec,
        .title = "unexpected extra argument",
        .detail = args[max],
    });
}

/// Build a one-line JSON object for error-free output, escaping every
/// interpolated string (Windows paths contain backslashes/quotes).
fn printJsonObject(ctx: *const CliContext, fields: []const struct { key: []const u8, value: []const u8 }) !void {
    try ctx.out.writeAll("{\"success\":true");
    for (fields) |f| {
        try ctx.out.writeAll(",");
        try errors.writeJsonString(ctx.out, f.key);
        try ctx.out.writeAll(":");
        try errors.writeJsonString(ctx.out, f.value);
    }
    try ctx.out.writeAll("}\n");
}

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
        \\  setup                      Create shims in bin/ and add them to your user PATH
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

const path_sep: u8 = if (builtin.os.tag == .windows) ';' else ':';
const path_case_insensitive = builtin.os.tag == .windows;

fn currentPathHas(ctx: *const CliContext, entry: []const u8) bool {
    const path_env = ctx.environ_map.get("PATH") orelse ctx.environ_map.get("Path") orelse "";
    return user_path_mod.pathListContains(path_env, path_sep, entry, path_case_insensitive);
}

/// Copy this executable into <data_dir>/bin under every managed tool name.
fn ensureShims(ctx: *const CliContext) !void {
    const bin_dir = try ctx.paths.binDir(ctx.allocator);
    defer ctx.allocator.free(bin_dir);
    const globals_bin = try ctx.paths.globalsBinDir(ctx.allocator);
    defer ctx.allocator.free(globals_bin);

    try paths_mod.ensureDir(ctx.io, bin_dir);
    try paths_mod.ensureDir(ctx.io, globals_bin);

    const self_exe = try std.process.executablePathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(self_exe);

    const ext = if (builtin.os.tag == .windows) ".exe" else "";
    for (model.Runtime.all) |rt| {
        for (rt.tools()) |t| {
            const fname = try std.fmt.allocPrint(ctx.allocator, "{s}{s}", .{ t, ext });
            defer ctx.allocator.free(fname);
            const target = try std.fs.path.join(ctx.allocator, &.{ bin_dir, fname });
            defer ctx.allocator.free(target);
            try Io.Dir.cwd().copyFile(self_exe, Io.Dir.cwd(), target, ctx.io, .{});
        }
    }
}

const WireResult = struct {
    added: bool = false,
    skipped: bool = false,
    failed: bool = false,
    shims_failed: bool = false,
    on_path_now: bool = false,
};

/// Create shims (best effort) and persist <data_dir>/bin + globals/bin on
/// the user PATH so tools like `bun` resolve in new terminals.
fn wireShims(ctx: *const CliContext) WireResult {
    var res: WireResult = .{};

    const bin_dir = ctx.paths.binDir(ctx.allocator) catch return .{ .failed = true };
    defer ctx.allocator.free(bin_dir);
    const globals_bin = ctx.paths.globalsBinDir(ctx.allocator) catch return .{ .failed = true };
    defer ctx.allocator.free(globals_bin);

    ensureShims(ctx) catch {
        res.shims_failed = true;
    };
    res.on_path_now = currentPathHas(ctx, bin_dir);

    const ur = user_path_mod.ensureUserPath(ctx.allocator, ctx.io, ctx.environ_map, &.{ bin_dir, globals_bin }) catch {
        res.failed = true;
        return res;
    };
    res.added = ur.added;
    res.skipped = ur.skipped;
    return res;
}

fn printWireNote(ctx: *const CliContext, res: WireResult) !void {
    if (ctx.json_mode) return;
    const bin_dir = try ctx.paths.binDir(ctx.allocator);
    defer ctx.allocator.free(bin_dir);
    const globals_bin = try ctx.paths.globalsBinDir(ctx.allocator);
    defer ctx.allocator.free(globals_bin);

    if (res.added) {
        try ctx.out.print("Added {s}{c}{s} to your user PATH. Restart your terminal to use node/bun/deno directly.\n", .{ bin_dir, path_sep, globals_bin });
    } else if (res.skipped) {
        try ctx.out.print("PATH setup skipped (ROSE_SKIP_PATH_SETUP is set). Add {s} and {s} to your PATH, then restart your terminal.\n", .{ bin_dir, globals_bin });
    } else if (res.failed) {
        try ctx.out.print("Could not update your user PATH automatically. Add {s} and {s} to your PATH, then restart your terminal (run `rose setup` for details).\n", .{ bin_dir, globals_bin });
    } else if (!res.on_path_now) {
        try ctx.out.print("Shims ready in {s}. Restart your terminal so the updated PATH applies.\n", .{bin_dir});
    }
    if (res.shims_failed) {
        try ctx.out.print("Could not create shims in {s}; run `rose setup` to repair.\n", .{bin_dir});
    }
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
    var needs_wire = false;
    for (args) |raw_arg| {
        const resolved_arg = resolveAlias(&cfg, raw_arg);
        const ts = spec_mod.TargetSpec.parse(resolved_arg) catch {
            _ = ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target spec", .detail = raw_arg });
            had_err = true;
            continue;
        };

        const plan = install_mod.planInstall(ctx.allocator, ctx.io, ctx.paths, ctx.environ_map, ts.runtime, ts.spec, !ctx.dry_run) catch |err| {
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
                try ctx.out.writeAll("{\"dry_run\":true,\"runtime\":");
                try errors.writeJsonString(ctx.out, plan.runtime.name());
                try ctx.out.writeAll(",\"version\":");
                try errors.writeJsonString(ctx.out, plan.version);
                try ctx.out.writeAll(",\"url\":");
                try errors.writeJsonString(ctx.out, plan.url);
                try ctx.out.writeAll(",\"dest\":");
                try errors.writeJsonString(ctx.out, plan.dest);
                try ctx.out.writeAll("}\n");
            } else {
                try ctx.out.print("[dry-run] install {s}@{s}\n  url:  {s}\n  dest: {s}\n", .{
                    plan.runtime.name(), plan.version, plan.url, plan.dest,
                });
            }
            continue;
        }

        if (plan.installed) {
            needs_wire = true;
            if (cfg.getDefault(plan.runtime.name()) == null) {
                try cfg.setDefault(ctx.allocator, plan.runtime.name(), plan.version);
                try cfg.save(ctx.allocator, ctx.io, ctx.paths);
            }
            if (ctx.json_mode) {
                try printJsonObject(ctx, &.{
                    .{ .key = "runtime", .value = plan.runtime.name() },
                    .{ .key = "version", .value = plan.version },
                    .{ .key = "path", .value = plan.dest },
                    .{ .key = "already_installed", .value = "true" },
                });
            } else {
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
        needs_wire = true;

        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{
                .{ .key = "runtime", .value = plan.runtime.name() },
                .{ .key = "version", .value = plan.version },
                .{ .key = "path", .value = plan.dest },
            });
        } else {
            try ctx.out.print("Installed {s}@{s} -> {s}\n", .{ plan.runtime.name(), plan.version, plan.dest });
        }
    }

    if (needs_wire and !ctx.dry_run) {
        const res = wireShims(ctx);
        printWireNote(ctx, res) catch {};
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

    const self_requested = blk: {
        for (args) |a| {
            if (std.ascii.eqlIgnoreCase(a, "self")) break :blk true;
        }
        break :blk false;
    };
    if (self_requested) {
        if (args.len != 1) {
            return ctx.emitError(.{
                .code = .invalid_spec,
                .title = "`self` must be the only uninstall target",
                .detail = args[1],
            });
        }
        if (ctx.dry_run) {
            if (ctx.json_mode) {
                try printJsonObject(ctx, &.{
                    .{ .key = "dry_run", .value = "true" },
                    .{ .key = "would_remove", .value = ctx.paths.root },
                });
            } else {
                try ctx.out.print("[dry-run] would remove {s}\n", .{ctx.paths.root});
            }
            return 0;
        }
        Io.Dir.cwd().deleteTree(ctx.io, ctx.paths.root) catch {
            return ctx.emitError(.{
                .code = .store_busy,
                .title = "failed to remove rose data directory (close running shims first)",
                .detail = ctx.paths.root,
            });
        };
        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{.{ .key = "removed", .value = ctx.paths.root }});
        } else {
            try ctx.out.print("Removed {s}\n", .{ctx.paths.root});
        }
        return 0;
    }

    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);
    var cfg_dirty = false;

    var had_err = false;
    for (args) |arg| {
        const resolved = resolveAlias(&cfg, arg);
        const ts = spec_mod.TargetSpec.parse(resolved) catch {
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

        // Don't leave a stale global default pointing at a deleted version.
        if (cfg.getDefault(ts.runtime.name())) |def| {
            if (std.mem.eql(u8, def, matched)) {
                if (cfg.removeDefault(ctx.allocator, ts.runtime.name())) cfg_dirty = true;
            }
        }

        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{
                .{ .key = "runtime", .value = ts.runtime.name() },
                .{ .key = "version", .value = matched },
            });
        } else {
            try ctx.out.print("Uninstalled {s}@{s}\n", .{ ts.runtime.name(), matched });
        }
    }
    if (cfg_dirty) try cfg.save(ctx.allocator, ctx.io, ctx.paths);
    return if (had_err) 1 else 0;
}

pub fn runUse(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "use requires a target (e.g. `rose use node@20`)" });
    }
    if (tooManyArgs(ctx, args, 1)) |code| return code;

    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    const raw = resolveAlias(&cfg, args[0]);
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
        try printJsonObject(ctx, &.{
            .{ .key = "runtime", .value = ts.runtime.name() },
            .{ .key = "version", .value = matched },
        });
    } else {
        try ctx.out.print("Now using {s}@{s} (global default)\n", .{ ts.runtime.name(), matched });
    }

    if (!ctx.dry_run) {
        const res = wireShims(ctx);
        printWireNote(ctx, res) catch {};
    }
    return 0;
}

pub fn runList(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 1)) |code| return code;
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    var filter_rt: ?model.Runtime = null;
    if (args.len > 0) {
        filter_rt = model.Runtime.fromStr(args[0]) orelse {
            return ctx.emitError(.{ .code = .invalid_spec, .title = "unknown runtime", .detail = args[0] });
        };
    }

    if (ctx.json_mode) {
        try ctx.out.writeAll("{\"success\":true,\"data\":{");
        var first_rt = true;
        for (model.Runtime.all) |rt| {
            if (filter_rt != null and filter_rt.? != rt) continue;
            const vers = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, rt);
            defer {
                for (vers) |v| ctx.allocator.free(v);
                ctx.allocator.free(vers);
            }
            if (!first_rt) try ctx.out.writeAll(",");
            first_rt = false;
            try errors.writeJsonString(ctx.out, rt.name());
            try ctx.out.writeAll(":{\"default\":");
            if (cfg.getDefault(rt.name())) |d| {
                try errors.writeJsonString(ctx.out, d);
            } else {
                try ctx.out.writeAll("null");
            }
            try ctx.out.writeAll(",\"installed\":[");
            for (vers, 0..) |v, vi| {
                if (vi > 0) try ctx.out.writeAll(",");
                try errors.writeJsonString(ctx.out, v);
            }
            try ctx.out.writeAll("]}");
        }
        try ctx.out.writeAll("}}\n");
        return 0;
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
    if (tooManyArgs(ctx, args, 1)) |code| return code;
    const raw = if (args.len > 0) args[0] else "node";
    const ts = spec_mod.TargetSpec.parse(raw) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target", .detail = raw });
    };

    const idx = index_cache.getIndex(ctx.allocator, ctx.io, ctx.paths, ctx.environ_map, ts.runtime, false) catch {
        return ctx.emitError(.{ .code = .index_unavailable, .title = "failed to fetch remote index" });
    };
    defer idx.deinit(ctx.allocator);

    const matches = struct {
        fn f(e: spec_mod.IndexEntry, t: spec_mod.TargetSpec) bool {
            if (t.bare_runtime) return true;
            const tup = model.parseSemverTuple(e.version);
            return switch (t.spec.kind) {
                .latest => true,
                .lts_latest => e.lts != null,
                .lts_codename => if (e.lts) |l| std.ascii.eqlIgnoreCase(l, t.spec.text) else false,
                .major => tup[0] == t.spec.major,
                .minor => tup[0] == t.spec.major and tup[1] == t.spec.minor,
                .patch => tup[0] == t.spec.major and tup[1] == t.spec.minor and tup[2] == t.spec.patch,
            };
        }
    }.f;

    if (ctx.json_mode) {
        try ctx.out.writeAll("{\"success\":true,\"data\":{\"runtime\":");
        try errors.writeJsonString(ctx.out, ts.runtime.name());
        try ctx.out.writeAll(",\"versions\":[");
        var shown: usize = 0;
        var first = true;
        for (idx.items) |e| {
            if (!matches(e, ts)) continue;
            if (!first) try ctx.out.writeAll(",");
            first = false;
            try ctx.out.writeAll("{\"version\":");
            try errors.writeJsonString(ctx.out, e.version);
            try ctx.out.writeAll(",\"lts\":");
            if (e.lts) |l| {
                try errors.writeJsonString(ctx.out, l);
            } else {
                try ctx.out.writeAll("null");
            }
            try ctx.out.writeAll("}");
            shown += 1;
            if (shown >= 25) break;
        }
        try ctx.out.writeAll("]}}\n");
        return 0;
    }

    var shown: usize = 0;
    for (idx.items) |e| {
        if (!matches(e, ts)) continue;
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

pub fn runCurrent(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 0)) |code| return code;
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    const cwd = try std.process.currentPathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(cwd);

    if (ctx.json_mode) {
        try ctx.out.writeAll("{\"success\":true,\"data\":{");
        for (model.Runtime.all, 0..) |rt, ri| {
            const active = try selection.resolveActiveInstalled(ctx.allocator, ctx.io, ctx.paths, &cfg, cwd, rt);
            defer if (active) |a| ctx.allocator.free(a);
            if (ri > 0) try ctx.out.writeAll(",");
            try errors.writeJsonString(ctx.out, rt.name());
            try ctx.out.writeAll(":");
            if (active) |a| {
                try errors.writeJsonString(ctx.out, a);
            } else {
                try ctx.out.writeAll("null");
            }
        }
        try ctx.out.writeAll("}}\n");
        return 0;
    }

    for (model.Runtime.all) |rt| {
        const active = try selection.resolveActiveInstalled(ctx.allocator, ctx.io, ctx.paths, &cfg, cwd, rt);
        defer if (active) |a| ctx.allocator.free(a);
        try ctx.out.print("{s}: {s}", .{ rt.name(), active orelse "(none)" });
        // Surface a project pin that failed to resolve instead of silently
        // showing the fallback version as if the pin were active.
        if (selection.findProjectPin(ctx.allocator, ctx.io, cwd, rt)) |pin| {
            defer pin.deinit(ctx.allocator);
            const installed = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, rt);
            defer {
                for (installed) |v| ctx.allocator.free(v);
                ctx.allocator.free(installed);
            }
            var entries = try ctx.allocator.alloc(spec_mod.IndexEntry, installed.len);
            defer ctx.allocator.free(entries);
            for (installed, 0..) |v, i| entries[i] = .{ .version = v };
            const pin_ok = if (spec_mod.Spec.parse(pin.version)) |sp|
                (selection.resolveSpec(ctx.allocator, ctx.io, ctx.paths, rt, entries, sp) != null)
            else |_|
                false;
            if (!pin_ok) {
                try ctx.out.print(" (pin {s}: {s} not installed)", .{ pin.source_file, pin.version });
            }
        }
        try ctx.out.writeAll("\n");
    }
    return 0;
}

pub fn runWhich(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "which requires a tool name (e.g. `rose which node`)" });
    }
    if (tooManyArgs(ctx, args, 1)) |code| return code;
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
    if (!model.pathExists(ctx.io, p)) {
        return ctx.emitError(.{ .code = .not_installed, .title = "tool executable not found", .detail = p });
    }
    if (ctx.json_mode) {
        try printJsonObject(ctx, &.{
            .{ .key = "tool", .value = tool },
            .{ .key = "path", .value = p },
        });
    } else {
        try ctx.out.print("{s}\n", .{p});
    }
    return 0;
}

pub fn runRun(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "run requires a target (e.g. `rose run node@20 -v`)" });
    }
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);
    const ts = spec_mod.TargetSpec.parse(resolveAlias(&cfg, args[0])) catch {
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
    if (!model.pathExists(ctx.io, exe)) {
        return ctx.emitError(.{ .code = .not_installed, .title = "runtime executable not found", .detail = exe });
    }

    var env = try model.buildRuntimeEnv(ctx.allocator, ctx.paths, ts.runtime, matched);
    defer env.deinit(ctx.allocator);

    return process_mod.spawnAndForward(ctx.allocator, ctx.io, ctx.environ_map, exe, args[1..], env.injection()) catch |err| switch (err) {
        error.FileNotFound => ctx.emitError(.{ .code = .not_installed, .title = "runtime executable not found", .detail = exe }),
        error.UnsafeBatchArg => ctx.emitError(.{ .code = .unsupported, .title = "argument cannot be passed safely to a .cmd/.bat script", .detail = exe }),
        else => return err,
    };
}

pub fn runExec(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len < 2) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "exec requires <target> [--] <command...>" });
    }
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);
    const ts = spec_mod.TargetSpec.parse(resolveAlias(&cfg, args[0])) catch {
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

    return process_mod.spawnAndForward(ctx.allocator, ctx.io, ctx.environ_map, args[cmd_idx], args[cmd_idx + 1 ..], env.injection()) catch |err| switch (err) {
        error.FileNotFound => ctx.emitError(.{ .code = .not_installed, .title = "command not found", .detail = args[cmd_idx] }),
        error.UnsafeBatchArg => ctx.emitError(.{ .code = .unsupported, .title = "argument cannot be passed safely to a .cmd/.bat script", .detail = args[cmd_idx] }),
        else => return err,
    };
}

pub fn runPin(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "pin requires a target (e.g. `rose pin node@20`)" });
    }
    if (tooManyArgs(ctx, args, 1)) |code| return code;
    const ts = spec_mod.TargetSpec.parse(args[0]) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid target", .detail = args[0] });
    };
    if (ts.bare_runtime) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "pin requires an explicit version (e.g. `rose pin node@20`)", .detail = args[0] });
    }
    if (ts.runtime != .node and (ts.spec.kind == .lts_latest or ts.spec.kind == .lts_codename)) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "lts specs are only supported for node", .detail = args[0] });
    }
    const filename = switch (ts.runtime) {
        .node => ".node-version",
        .bun => ".bun-version",
        .deno => ".deno-version",
    };
    if (ctx.dry_run) {
        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{
                .{ .key = "dry_run", .value = "true" },
                .{ .key = "file", .value = filename },
                .{ .key = "version", .value = ts.spec.text },
            });
        } else {
            try ctx.out.print("[dry-run] would write `{s}` to {s}\n", .{ ts.spec.text, filename });
        }
        return 0;
    }

    // Pinning a not-yet-installed version is allowed (like writing .nvmrc by
    // hand), but say so -- resolution silently falls back until it is installed.
    const installed = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, ts.runtime);
    defer {
        for (installed) |v| ctx.allocator.free(v);
        ctx.allocator.free(installed);
    }
    var entries = try ctx.allocator.alloc(spec_mod.IndexEntry, installed.len);
    defer ctx.allocator.free(entries);
    for (installed, 0..) |v, i| entries[i] = .{ .version = v };
    const is_installed = spec_mod.resolveVersion(ts.spec, entries) != null;

    const data = try std.fmt.allocPrint(ctx.allocator, "{s}\n", .{ts.spec.text});
    defer ctx.allocator.free(data);
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = filename, .data = data });
    if (ctx.json_mode) {
        try printJsonObject(ctx, &.{
            .{ .key = "runtime", .value = ts.runtime.name() },
            .{ .key = "version", .value = ts.spec.text },
            .{ .key = "file", .value = filename },
            .{ .key = "installed", .value = if (is_installed) "true" else "false" },
        });
    } else {
        try ctx.out.print("Pinned {s} -> {s} in {s}\n", .{ ts.runtime.name(), ts.spec.text, filename });
        if (!is_installed) {
            try ctx.out.print("warning: {s}@{s} is not installed locally yet; run `rose install {s}@{s}`\n", .{ ts.runtime.name(), ts.spec.text, ts.runtime.name(), ts.spec.text });
        }
    }
    return 0;
}

pub fn runUnpin(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 1)) |code| return code;
    const rt = if (args.len > 0) (model.Runtime.fromStr(args[0]) orelse {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "unknown runtime", .detail = args[0] });
    }) else model.Runtime.node;
    const filenames: []const []const u8 = switch (rt) {
        .node => &.{ ".node-version", ".nvmrc" },
        .bun => &.{".bun-version"},
        .deno => &.{".deno-version"},
    };

    var removed: [2]bool = .{ false, false };
    var any_removed = false;
    for (filenames, 0..) |filename, i| {
        if (model.pathExists(ctx.io, filename)) {
            if (!ctx.dry_run) {
                Io.Dir.cwd().deleteFile(ctx.io, filename) catch {
                    return ctx.emitError(.{ .code = .store, .title = "failed to remove pin file", .detail = filename });
                };
            }
            removed[i] = true;
            any_removed = true;
        }
    }
    if (!any_removed) {
        return ctx.emitError(.{ .code = .not_installed, .title = "no pin file found", .detail = filenames[0] });
    }
    if (ctx.json_mode) {
        try ctx.out.writeAll("{\"success\":true,\"removed\":[");
        var first = true;
        for (filenames, 0..) |filename, i| {
            if (!removed[i]) continue;
            if (!first) try ctx.out.writeAll(",");
            first = false;
            try errors.writeJsonString(ctx.out, filename);
        }
        try ctx.out.writeAll("]}\n");
    } else if (ctx.dry_run) {
        for (filenames, 0..) |filename, i| {
            if (removed[i]) try ctx.out.print("[dry-run] would remove {s}\n", .{filename});
        }
    } else {
        for (filenames, 0..) |filename, i| {
            if (removed[i]) try ctx.out.print("Removed {s}\n", .{filename});
        }
    }
    return 0;
}

pub fn runAlias(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 2)) |code| return code;
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    if (args.len == 0) {
        // Sorted keys for deterministic output (hash-map order otherwise).
        var keys: std.ArrayList([]const u8) = .empty;
        defer keys.deinit(ctx.allocator);
        var it = cfg.aliases.iterator();
        while (it.next()) |e| try keys.append(ctx.allocator, e.key_ptr.*);
        std.mem.sort([]const u8, keys.items, {}, struct {
            fn lessThan(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.order(u8, a, b) == .lt;
            }
        }.lessThan);
        if (ctx.json_mode) {
            try ctx.out.writeAll("{\"success\":true,\"data\":{");
            for (keys.items, 0..) |k, ki| {
                if (ki > 0) try ctx.out.writeAll(",");
                try errors.writeJsonString(ctx.out, k);
                try ctx.out.writeAll(":");
                try errors.writeJsonString(ctx.out, cfg.aliases.get(k).?);
            }
            try ctx.out.writeAll("}}\n");
        } else {
            for (keys.items) |k| {
                try ctx.out.print("{s} -> {s}\n", .{ k, cfg.aliases.get(k).? });
            }
        }
        return 0;
    }
    if (args.len < 2) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "alias requires <name> <target>" });
    }
    if (args[0].len == 0 or args[1].len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "alias name and target must be non-empty" });
    }
    // Validate now (target may itself be an existing alias) instead of
    // saving a value that only fails when later used.
    const target = resolveAlias(&cfg, args[1]);
    _ = spec_mod.TargetSpec.parse(target) catch {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "invalid alias target", .detail = args[1] });
    };
    try cfg.setAlias(ctx.allocator, args[0], args[1]);
    try cfg.save(ctx.allocator, ctx.io, ctx.paths);
    if (ctx.json_mode) {
        try printJsonObject(ctx, &.{
            .{ .key = "name", .value = args[0] },
            .{ .key = "target", .value = args[1] },
        });
    } else {
        try ctx.out.print("Alias `{s}` -> `{s}`\n", .{ args[0], args[1] });
    }
    return 0;
}

pub fn runUnalias(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (args.len == 0) {
        return ctx.emitError(.{ .code = .invalid_spec, .title = "unalias requires <name>" });
    }
    if (tooManyArgs(ctx, args, 1)) |code| return code;
    var cfg = try config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths);
    defer cfg.deinit(ctx.allocator);

    if (!cfg.removeAlias(ctx.allocator, args[0])) {
        return ctx.emitError(.{ .code = .not_installed, .title = "alias not found", .detail = args[0] });
    }
    try cfg.save(ctx.allocator, ctx.io, ctx.paths);
    if (ctx.json_mode) {
        try printJsonObject(ctx, &.{.{ .key = "removed", .value = args[0] }});
    } else {
        try ctx.out.print("Removed alias `{s}`\n", .{args[0]});
    }
    return 0;
}

pub fn runCache(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 1)) |code| return code;
    const cache_dir = try ctx.paths.cacheDir(ctx.allocator);
    defer ctx.allocator.free(cache_dir);

    if (args.len == 0 or std.mem.eql(u8, args[0], "dir")) {
        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{.{ .key = "cache_dir", .value = cache_dir }});
        } else {
            try ctx.out.print("{s}\n", .{cache_dir});
        }
        return 0;
    }
    if (std.mem.eql(u8, args[0], "clean")) {
        if (ctx.dry_run) {
            if (ctx.json_mode) {
                try printJsonObject(ctx, &.{
                    .{ .key = "dry_run", .value = "true" },
                    .{ .key = "would_clean", .value = cache_dir },
                });
            } else {
                try ctx.out.print("[dry-run] would clean {s}\n", .{cache_dir});
            }
            return 0;
        }
        if (!model.pathExists(ctx.io, cache_dir)) {
            return ctx.emitError(.{ .code = .store, .title = "nothing to clean: cache directory does not exist", .detail = cache_dir });
        }
        Io.Dir.cwd().deleteTree(ctx.io, cache_dir) catch {
            return ctx.emitError(.{ .code = .store_busy, .title = "failed to clean cache directory", .detail = cache_dir });
        };
        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{.{ .key = "cleaned", .value = cache_dir }});
        } else {
            try ctx.out.print("Cleaned cache: {s}\n", .{cache_dir});
        }
        return 0;
    }
    return ctx.emitError(.{ .code = .unsupported, .title = "unknown cache operation", .detail = args[0] });
}

pub fn runSetup(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 0)) |code| return code;
    const bin_dir = try ctx.paths.binDir(ctx.allocator);
    defer ctx.allocator.free(bin_dir);

    const globals_bin = try ctx.paths.globalsBinDir(ctx.allocator);
    defer ctx.allocator.free(globals_bin);

    if (ctx.dry_run) {
        if (ctx.json_mode) {
            try printJsonObject(ctx, &.{
                .{ .key = "dry_run", .value = "true" },
                .{ .key = "bin", .value = bin_dir },
                .{ .key = "globals_bin", .value = globals_bin },
            });
        } else {
            try ctx.out.print("[dry-run] would create shims in {s} and add {s}{c}{s} to your user PATH\n", .{ bin_dir, bin_dir, path_sep, globals_bin });
        }
        return 0;
    }

    const res = wireShims(ctx);
    if (res.shims_failed) {
        return ctx.emitError(.{
            .code = .store,
            .title = "failed to create shims",
            .detail = bin_dir,
        });
    }

    if (ctx.json_mode) {
        try ctx.out.writeAll("{\"success\":true,\"data\":{\"bin\":");
        try errors.writeJsonString(ctx.out, bin_dir);
        try ctx.out.writeAll(",\"globals_bin\":");
        try errors.writeJsonString(ctx.out, globals_bin);
        try ctx.out.print(",\"path_added\":{s},\"path_skipped\":{s},\"on_path_now\":{s}}}\n", .{
            if (res.added) "true" else "false",
            if (res.skipped) "true" else "false",
            if (res.on_path_now) "true" else "false",
        });
        return 0;
    }

    try ctx.out.print("Shims ready in: {s}\nGlobal packages bin: {s}\n", .{ bin_dir, globals_bin });

    if (res.skipped) {
        try ctx.out.print("PATH setup skipped (ROSE_SKIP_PATH_SETUP is set). Add both directories to your PATH manually:\n  {s}\n  {s}\n", .{ bin_dir, globals_bin });
    } else if (res.failed) {
        try ctx.out.print("Could not update your user PATH automatically. Add both directories to your PATH manually:\n  {s}\n  {s}\n", .{ bin_dir, globals_bin });
    } else if (res.added) {
        try ctx.out.writeAll("Added both directories to your user PATH.\n");
    } else {
        try ctx.out.writeAll("Both directories are already on your user PATH.\n");
    }

    if (!res.on_path_now) {
        if (builtin.os.tag == .windows) {
            try ctx.out.print("For this terminal only (PowerShell):\n  $env:PATH = \"{s};{s};\" + $env:PATH\n", .{ bin_dir, globals_bin });
        } else {
            try ctx.out.print("For this terminal only:\n  export PATH=\"{s}:{s}:$PATH\"\n", .{ bin_dir, globals_bin });
        }
        try ctx.out.writeAll("Restart your terminal for PATH changes to take effect.\n");
    }
    return 0;
}

pub fn runDoctor(ctx: *const CliContext, args: []const []const u8) !u8 {
    if (tooManyArgs(ctx, args, 0)) |code| return code;
    const bin_dir = try ctx.paths.binDir(ctx.allocator);
    defer ctx.allocator.free(bin_dir);

    const globals_bin = try ctx.paths.globalsBinDir(ctx.allocator);
    defer ctx.allocator.free(globals_bin);

    const on_bin = currentPathHas(ctx, bin_dir);
    const on_globals = currentPathHas(ctx, globals_bin);
    const persisted_bin = user_path_mod.persistedUserPathContains(ctx.allocator, ctx.io, ctx.environ_map, bin_dir);
    const persisted_globals = user_path_mod.persistedUserPathContains(ctx.allocator, ctx.io, ctx.environ_map, globals_bin);

    const ext = if (builtin.os.tag == .windows) ".exe" else "";
    var shims_ok = true;
    for (model.Runtime.all) |rt| {
        for (rt.tools()) |t| {
            const fname = try std.fmt.allocPrint(ctx.allocator, "{s}{s}", .{ t, ext });
            defer ctx.allocator.free(fname);
            const shim = try std.fs.path.join(ctx.allocator, &.{ bin_dir, fname });
            defer ctx.allocator.free(shim);
            if (!model.pathExists(ctx.io, shim)) shims_ok = false;
        }
    }

    var cfg_ok = true;
    if (config_mod.Config.load(ctx.allocator, ctx.io, ctx.paths)) |c| {
        var cc = c;
        cc.deinit(ctx.allocator);
    } else |_| {
        cfg_ok = false;
    }

    var counts: [model.Runtime.all.len]usize = @splat(0);
    for (model.Runtime.all, 0..) |rt, ri| {
        const vers = try model.listInstalledVersions(ctx.allocator, ctx.io, ctx.paths, rt);
        defer {
            for (vers) |v| ctx.allocator.free(v);
            ctx.allocator.free(vers);
        }
        counts[ri] = vers.len;
    }

    if (ctx.json_mode) {
        try ctx.out.writeAll("{\"success\":true,\"data\":{\"root\":");
        try errors.writeJsonString(ctx.out, ctx.paths.root);
        try ctx.out.writeAll(",\"config_ok\":");
        try ctx.out.writeAll(if (cfg_ok) "true" else "false");
        try ctx.out.print(",\"bin_on_path\":{s},\"globals_bin_on_path\":{s}", .{
            if (on_bin or persisted_bin) "true" else "false",
            if (on_globals or persisted_globals) "true" else "false",
        });
        try ctx.out.print(",\"shims_ok\":{s},\"installed\":{{", .{if (shims_ok) "true" else "false"});
        for (model.Runtime.all, 0..) |rt, ri| {
            if (ri > 0) try ctx.out.writeAll(",");
            try errors.writeJsonString(ctx.out, rt.name());
            try ctx.out.print(":{d}", .{counts[ri]});
        }
        try ctx.out.writeAll("}}}\n");
        return 0;
    }

    try ctx.out.print("Rose Environment Doctor:\n", .{});
    try ctx.out.print("  [OK] Data directory: {s}\n", .{ctx.paths.root});
    try ctx.out.print("  [{s}] Config: {s}\n", .{
        if (cfg_ok) "OK" else "WARN",
        if (cfg_ok) "readable" else "corrupt or unreadable - fix or remove config.json in the data directory",
    });
    try ctx.out.print("  [{s}] PATH shims (bin): {s}\n", .{
        if (on_bin or persisted_bin) "OK" else "WARN",
        if (on_bin) bin_dir else if (persisted_bin) "on user PATH (restart terminal to apply)" else "not found on PATH",
    });
    try ctx.out.print("  [{s}] PATH shims (globals/bin): {s}\n", .{
        if (on_globals or persisted_globals) "OK" else "WARN",
        if (on_globals) globals_bin else if (persisted_globals) "on user PATH (restart terminal to apply)" else "not found on PATH",
    });
    try ctx.out.print("  [{s}] Shim files: {s}\n", .{
        if (shims_ok) "OK" else "WARN",
        if (shims_ok) bin_dir else "missing - run `rose setup`",
    });
    if ((!on_bin and !persisted_bin) or (!on_globals and !persisted_globals) or !shims_ok) {
        try ctx.out.print("  Run `rose setup` to create shims and add them to your PATH, then restart your terminal.\n", .{});
    } else if (!on_bin or !on_globals) {
        try ctx.out.print("  Shims are on your user PATH; restart your terminal to apply.\n", .{});
    }

    for (model.Runtime.all, 0..) |rt, ri| {
        try ctx.out.print("  [OK] {s} versions: {d} installed\n", .{ rt.name(), counts[ri] });
    }
    return 0;
}
