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

fn pathExists(io: Io, path: []const u8) bool {
    Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

const CapRes = struct { code: u8, out: []u8, err: []u8 };

fn runCapture(
    allocator: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    cwd: ?[]const u8,
    argv: []const []const u8,
) !CapRes {
    var child_env = try env.clone(allocator);
    defer child_env.deinit();
    const res = try std.process.run(allocator, io, .{
        .argv = argv,
        .environ_map = &child_env,
        .cwd = if (cwd) |c| .{ .path = c } else .inherit,
    });
    const code: u8 = switch (res.term) {
        .exited => |c| @intCast(c),
        else => 255,
    };
    return .{ .code = code, .out = res.stdout, .err = res.stderr };
}

fn check(cond: bool, name: []const u8) !void {
    if (!cond) {
        std.debug.print("REGRESSION FAIL: {s}\n", .{name});
        return error.UnexpectedOutput;
    }
}

fn writeBytes(io: Io, path: []const u8, data: []const u8) !void {
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
}

fn readBytes(allocator: std.mem.Allocator, io: Io, path: []const u8) ![]u8 {
    return Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(16 * 1024 * 1024));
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
    // Never modify the host user's PATH from tests.
    try env.put("ROSE_SKIP_PATH_SETUP", "1");

    std.debug.print("[1/8] --help, version, doctor...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--help" });
    const ver_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "version" });
    if (std.mem.indexOf(u8, ver_out, "rose ") == null) return error.UnexpectedOutput;
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "doctor" });

    std.debug.print("[2/8] --dry-run install node@20 bun@1.2 deno...\n", .{});
    const dry_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--dry-run", "install", "node@20", "bun@1.2", "deno" });
    if (std.mem.indexOf(u8, dry_out, "node@20.") == null) return error.UnexpectedOutput;
    if (std.mem.indexOf(u8, dry_out, "bun@1.2.") == null) return error.UnexpectedOutput;
    if (std.mem.indexOf(u8, dry_out, "deno@") == null) return error.UnexpectedOutput;

    const ext0 = if (builtin.os.tag == .windows) ".exe" else "";
    const dry_shim = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", try std.fmt.allocPrint(allocator, "bun{s}", .{ext0}) });
    if (pathExists(io, dry_shim)) return error.UnexpectedOutput; // dry-run must not create shims

    std.debug.print("[3/8] install node@20 + use + run...\n", .{});
    const inst_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "install", "node@20" });
    if (std.mem.indexOf(u8, inst_out, "PATH") == null) return error.UnexpectedOutput; // install must explain PATH wiring
    const node_shim_early = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", try std.fmt.allocPrint(allocator, "node{s}", .{ext0}) });
    if (!pathExists(io, node_shim_early)) return error.UnexpectedOutput; // install alone must create shims
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "use", "node@20" });
    const node_ver = try runChecked(allocator, io, &env, null, &.{ rose_exe, "run", "node@20", "-v" });
    if (!std.mem.startsWith(u8, node_ver, "v20.")) return error.UnexpectedOutput;

    std.debug.print("[4/8] install bun + shim dispatch via PATH...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "install", "bun@1.2" });
    const bun_shim_name = try std.fmt.allocPrint(allocator, "bun{s}", .{ext0});
    const bun_shim = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", bun_shim_name });
    if (!pathExists(io, bun_shim)) return error.UnexpectedOutput;
    const bun_ver = try runChecked(allocator, io, &env, null, &.{ bun_shim, "--version" });
    if (!std.mem.startsWith(u8, std.mem.trim(u8, bun_ver, " \r\n"), "1.2.")) return error.UnexpectedOutput;

    // `bun` must resolve by bare name once the shim dir is on PATH.
    var env_path = try env.clone(allocator);
    defer env_path.deinit();
    const bin_dir_path = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin" });
    const sep: u8 = if (builtin.os.tag == .windows) ';' else ':';
    const old_path = env_path.get("PATH") orelse env_path.get("Path") orelse "";
    const new_path = try std.fmt.allocPrint(allocator, "{s}{c}{s}", .{ bin_dir_path, sep, old_path });
    if (builtin.os.tag == .windows) try env_path.put("Path", new_path);
    try env_path.put("PATH", new_path);
    const bun_via_path = if (builtin.os.tag == .windows)
        try runChecked(allocator, io, &env_path, null, &.{ "cmd.exe", "/c", bun_shim_name, "--version" })
    else
        try runChecked(allocator, io, &env_path, null, &.{ "sh", "-c", "bun --version" });
    if (!std.mem.startsWith(u8, std.mem.trim(u8, bun_via_path, " \r\n"), "1.2.")) return error.UnexpectedOutput;

    std.debug.print("[5/8] setup shims & .cmd forwarding...\n", .{});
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

    std.debug.print("[6/8] pin / current / unpin...\n", .{});
    _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "pin", "node@20" });
    const cur_out = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "current" });
    if (std.mem.indexOf(u8, cur_out, "node: 20.") == null) return error.UnexpectedOutput;
    _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "unpin", "node" });

    std.debug.print("[7/8] uninstall node@20 + bun...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "uninstall", "node@20", "bun@1.2" });
    const ls_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list", "node" });
    if (std.mem.indexOf(u8, ls_out, "none installed") == null) return error.UnexpectedOutput;
    const ls_bun_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list", "bun" });
    if (std.mem.indexOf(u8, ls_bun_out, "none installed") == null) return error.UnexpectedOutput;

    // ------------------------------------------------------------------
    // [8/8] Adversarial regressions (offline; fake runtimes + seeded cache).
    // Every case here broke or lied in an earlier build. Runs last so the
    // fake fixtures cannot disturb the real-network steps above.
    // ------------------------------------------------------------------
    std.debug.print("[8/8] adversarial regressions (offline)...\n", .{});
    {
        const ext8 = ext;
        const rose_root = try std.fs.path.join(allocator, &.{ temp_abs, "rose" });

        // Fake runtime executable (prints argv, exits 7 on "exit7").
        const fake_src = try std.fs.path.join(allocator, &.{ temp_abs, "fake.c" });
        try writeBytes(io, fake_src,
            \\#include <stdio.h>
            \\#include <string.h>
            \\#include <stdlib.h>
            \\int main(int argc,char**argv){int code=0;printf("FAKEEXE");for(int i=0;i<argc;i++){printf(" [%s]",argv[i]);if(!strcmp(argv[i],"exit7"))code=7;}const char*p=getenv("NPM_CONFIG_PREFIX");printf("\nNPM_PREFIX=%s\n",p?p:"(null)");return code;}
            \\
        );
        const fake_exe = try std.fs.path.join(allocator, &.{ temp_abs, try std.fmt.allocPrint(allocator, "fake{s}", .{ext8}) });
        _ = try runChecked(allocator, io, &env, null, &.{ "zig", "cc", "-O2", "-o", fake_exe, fake_src });
        const fake_bytes = try readBytes(allocator, io, fake_exe);

        const node_exe_name = try std.fmt.allocPrint(allocator, "node{s}", .{ext8});
        for ([_][]const u8{ "20.11.1", "22.0.0" }) |ver| {
            const d = try std.fs.path.join(allocator, &.{ rose_root, "versions", "node", ver });
            try Io.Dir.cwd().createDirPath(io, d);
            try writeBytes(io, try std.fs.path.join(allocator, &.{ d, node_exe_name }), fake_bytes);
        }
        if (builtin.os.tag == .windows) {
            try writeBytes(io, try std.fs.path.join(allocator, &.{ rose_root, "versions", "node", "20.11.1", "npm.cmd" }), "@echo off\r\necho NPMCMD %*\r\n");
        }
        const bun_dir = try std.fs.path.join(allocator, &.{ rose_root, "versions", "bun", "1.2.3" });
        try Io.Dir.cwd().createDirPath(io, bun_dir);
        try writeBytes(io, try std.fs.path.join(allocator, &.{ bun_dir, try std.fmt.allocPrint(allocator, "bun{s}", .{ext8}) }), fake_bytes);

        const cfg_path = try std.fs.path.join(allocator, &.{ rose_root, "config.json" });
        const good_cfg =
            "{\"defaults\":{\"node\":\"20.11.1\",\"bun\":\"1.2.3\"},\"aliases\":{\"prod\":\"node@20.11.1\",\"a1\":\"node@20.11.1\"}}\n";
        try writeBytes(io, cfg_path, good_cfg);

        // sanity: fake runtime runs through rose
        const fake_run = try runChecked(allocator, io, &env, null, &.{ rose_exe, "run", "node@20.11.1", "-v" });
        try check(std.mem.indexOf(u8, fake_run, "FAKEEXE") != null, "fake node run");

        // --json output must be valid JSON (escaped Windows paths)
        const dry = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--json", "--dry-run", "install", "node@20.11.1" });
        try check(std.mem.indexOf(u8, dry, "\"dest\":\"") != null, "json dry-run shape");
        if (builtin.os.tag == .windows) {
            try check(std.mem.indexOf(u8, dry, "\\\\versions\\\\") != null, "json dry-run escapes backslashes");
        }
        const json_list = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--json", "list" });
        try check(std.mem.startsWith(u8, json_list, "{"), "--json list emits JSON");

        // flag parsing: no -v hijack after a command, `--` works, commands case-insensitive
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "list", "-v" })).code != 0, "list -v must fail");
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "LIST" });
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--dry-run", "install", "--", "node@20.11.1" });
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "use", "node@22.0.0", "extra" })).code != 0, "use extra arg rejected");
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "--dry-run", "install", "node@" })).code != 0, "node@ rejected");

        // pin / unpin honesty
        try check((try runCapture(allocator, io, &env, temp_abs, &.{ rose_exe, "pin", "node" })).code != 0, "bare pin rejected");
        const pin_bogus = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "pin", "node@999.999.999" });
        try check(std.mem.indexOf(u8, pin_bogus, "not installed") != null, "pin uninstalled warns");
        Io.Dir.cwd().deleteFile(io, try std.fs.path.join(allocator, &.{ temp_abs, ".node-version" })) catch {};
        try writeBytes(io, try std.fs.path.join(allocator, &.{ temp_abs, ".node-version" }), "\xef\xbb\xbf22.0.0\n");
        const cur_bom = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "current" });
        try check(std.mem.indexOf(u8, cur_bom, "node: 22.0.0") != null, "BOM pin file honored");
        try check((try runCapture(allocator, io, &env, temp_abs, &.{ rose_exe, "unpin", "bogus" })).code != 0, "unpin bogus rejected");
        Io.Dir.cwd().deleteFile(io, try std.fs.path.join(allocator, &.{ temp_abs, ".node-version" })) catch {};
        const nvmrc_path = try std.fs.path.join(allocator, &.{ temp_abs, ".nvmrc" });
        try writeBytes(io, nvmrc_path, "22.0.0\n");
        _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "unpin", "node" });
        try check(!pathExists(io, nvmrc_path), "unpin removes .nvmrc");
        try check((try runCapture(allocator, io, &env, temp_abs, &.{ rose_exe, "unpin", "node" })).code != 0, "unpin with no pin fails");

        // aliases: chains resolve everywhere, bad definitions rejected
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "alias", "a2", "a1" });
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "use", "a2" });
        const run_alias = try runChecked(allocator, io, &env, null, &.{ rose_exe, "run", "prod", "-v" });
        try check(std.mem.indexOf(u8, run_alias, "FAKEEXE") != null, "alias resolves in run");
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "alias", "bad", "garbage!!" })).code != 0, "bad alias target rejected");
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "unalias", "nosuchalias" })).code != 0, "unalias nonexistent fails");

        // corrupt config: mutating commands fail and leave the file untouched
        const corrupt_cfg = "{\"defaults\":{\"node\":\"22.0.0\"},";
        try writeBytes(io, cfg_path, corrupt_cfg);
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "use", "node@20.11.1" })).code != 0, "corrupt config blocks use");
        try check(std.mem.eql(u8, try readBytes(allocator, io, cfg_path), corrupt_cfg), "corrupt config not wiped");
        try writeBytes(io, cfg_path, good_cfg);

        // installed-dir truthiness: junk dirs ignored, empty dirs not runnable
        const junk_dir = try std.fs.path.join(allocator, &.{ rose_root, "versions", "node", "junkdir" });
        try Io.Dir.cwd().createDirPath(io, junk_dir);
        const lst = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list", "node" });
        try check(std.mem.indexOf(u8, lst, "junkdir") == null, "junk dir not listed");
        try Io.Dir.cwd().createDirPath(io, try std.fs.path.join(allocator, &.{ rose_root, "versions", "node", "19.0.0" }));
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "run", "node@19.0.0", "-v" })).code != 0, "run empty dir fails structured");

        // which must not print nonexistent paths (22.0.0 has no npm)
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "use", "node@22.0.0" });
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "which", "npm" })).code != 0, "which missing npm fails");
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "use", "node@20.11.1" });

        // seeded index cache: list-remote filters for minor/lts-codename,
        // poisoned entries filtered, bogus patch validated against cache
        const idx_path = try std.fs.path.join(allocator, &.{ rose_root, "cache", "index", "node.json" });
        try Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(idx_path).?);
        try writeBytes(io, idx_path, "[{\"version\":\"21.5.0\"},{\"version\":\"20.11.1\",\"lts\":\"Iron\"},{\"version\":\"20.9.0\"},{\"version\":\"../../evil\"}]");
        const lr_minor = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list-remote", "node@20.11" });
        try check(std.mem.indexOf(u8, lr_minor, "20.11.1") != null and std.mem.indexOf(u8, lr_minor, "21.5.0") == null, "list-remote minor filter");
        const lr_lts = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list-remote", "node@lts/iron" });
        try check(std.mem.indexOf(u8, lr_lts, "21.5.0") == null, "list-remote lts filter");
        try check(std.mem.indexOf(u8, lr_lts, "..") == null, "poisoned index entry filtered");
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "--dry-run", "install", "node@999.999.999" })).code != 0, "bogus patch rejected via cache");

        // exec resolves bare names against the injected PATH (fake, not host)
        const exec_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "exec", "node@20.11.1", "--", "node", "-v" });
        try check(std.mem.indexOf(u8, exec_out, "FAKEEXE") != null, "exec bare node resolves injected PATH");
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "exec", "node@20.11.1", "--", "definitelynotacmd12345" })).code != 0, "exec nonexistent fails");

        // unknown shim name must error, not print the dashboard
        const weird = try std.fs.path.join(allocator, &.{ temp_abs, try std.fmt.allocPrint(allocator, "whatever{s}", .{ext8}) });
        try writeBytes(io, weird, try readBytes(allocator, io, rose_exe));
        try check((try runCapture(allocator, io, &env, null, &.{weird})).code != 0, "unknown shim name fails");

        // Windows: cmd.exe quote-breakout through a .cmd shim must be rejected
        if (builtin.os.tag == .windows) {
            _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "setup" });
            try check(pathExists(io, try std.fs.path.join(allocator, &.{ rose_root, "bin", "rose.exe" })), "setup installs persistent rose copy in bin");
            // generic global-tool shim: fake npm-global tool gets a bin/ shim
            const gdir = try std.fs.path.join(allocator, &.{ rose_root, "globals", "node" });
            try Io.Dir.cwd().createDirPath(io, gdir);
            try writeBytes(io, try std.fs.path.join(allocator, &.{ gdir, "globaltool.cmd" }), "@echo off\r\necho GLOBALTOOL %*\r\n");
            _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "setup" });
            const gt_out = try runChecked(allocator, io, &env, null, &.{ try std.fs.path.join(allocator, &.{ rose_root, "bin", "globaltool.exe" }), "hello" });
            try check(std.mem.indexOf(u8, gt_out, "GLOBALTOOL") != null, "global tool shim forwards");
            const shim_npm8 = try std.fs.path.join(allocator, &.{ rose_root, "bin", "npm.exe" });
            const inj_marker = try std.fs.path.join(allocator, &.{ temp_abs, "injected.txt" });
            const inj = try runCapture(allocator, io, &env, temp_abs, &.{ shim_npm8, "a\" & echo INJ > injected.txt & \"b" });
            try check(inj.code != 0, "batch quote-breakout rejected");
            try check(!pathExists(io, inj_marker), "batch injection marker not created");
        }

        // uninstalling the default clears it from config.json
        _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "uninstall", "node@20.11.1" });
        const cfg_after = try readBytes(allocator, io, cfg_path);
        try check(std.mem.indexOf(u8, cfg_after, "\"node\": \"20.11.1\"") == null, "stale default cleared on uninstall");
        try check((try runCapture(allocator, io, &env, null, &.{ rose_exe, "uninstall", "self", "node@22.0.0" })).code != 0, "uninstall self+extra rejected");
    }

    std.debug.print("ALL E2E TESTS PASSED!\n", .{});
    return 0;
}
