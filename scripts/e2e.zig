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

const winsock = if (builtin.os.tag == .windows) struct {
    const WSADATA = extern struct {
        wVersion: u16,
        wHighVersion: u16,
        szDescription: [257]u8,
        szSystemStatus: [129]u8,
        iMaxSockets: u16,
        iMaxUdpDg: u16,
        lpVendorInfo: ?[*]u8,
    };
    const SOCKADDR_IN = extern struct {
        family: u16,
        port: u16,
        addr: u32,
        zero: [8]u8,
    };
    const AF_INET: i32 = 2;
    const SOCK_STREAM: i32 = 1;
    const IPPROTO_TCP: i32 = 6;
    const SOL_SOCKET: i32 = 0xffff;
    const SO_REUSEADDR: i32 = 4;
    const INVALID_SOCKET: usize = std.math.maxInt(usize);

    extern "ws2_32" fn WSAStartup(wVersionRequested: u16, lpWSAData: *WSADATA) callconv(.winapi) i32;
    extern "ws2_32" fn WSACleanup() callconv(.winapi) i32;
    extern "ws2_32" fn socket(af: i32, typ: i32, protocol: i32) callconv(.winapi) usize;
    extern "ws2_32" fn bind(s: usize, name: *const SOCKADDR_IN, namelen: i32) callconv(.winapi) i32;
    extern "ws2_32" fn connect(s: usize, name: *const SOCKADDR_IN, namelen: i32) callconv(.winapi) i32;
    extern "ws2_32" fn listen(s: usize, backlog: i32) callconv(.winapi) i32;
    extern "ws2_32" fn accept(s: usize, addr: ?*SOCKADDR_IN, addrlen: ?*i32) callconv(.winapi) usize;
    extern "ws2_32" fn recv(s: usize, buf: [*]u8, len: i32, flags: i32) callconv(.winapi) i32;
    extern "ws2_32" fn send(s: usize, buf: [*]const u8, len: i32, flags: i32) callconv(.winapi) i32;
    extern "ws2_32" fn closesocket(s: usize) callconv(.winapi) i32;
    extern "ws2_32" fn getsockname(s: usize, name: *SOCKADDR_IN, namelen: *i32) callconv(.winapi) i32;
    extern "ws2_32" fn setsockopt(s: usize, level: i32, optname: i32, optval: [*]const u8, optlen: i32) callconv(.winapi) i32;
} else struct {};

/// Minimal HTTP server for offline self-update tests. On Windows this uses
/// Winsock directly because std.Io.net's AFD server path does not deliver
/// writes from accepted sockets reliably; on POSIX it uses std.Io.net.
const Mirror = struct {
    io: Io,
    port: u16,
    release_json: []const u8,
    asset_bytes: []const u8,
    checksums: []const u8,
    stop: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,
    server: Io.net.Server = undefined,
    listen_sock: usize = 0,

    fn start(
        allocator: std.mem.Allocator,
        io: Io,
        release_tag: []const u8,
        metadata_asset_name: []const u8,
        asset_bytes: []const u8,
        checksums: []const u8,
    ) !*Mirror {
        var port: u16 = 0;
        var server: Io.net.Server = undefined;
        var listen_sock: usize = 0;
        if (builtin.os.tag == .windows) {
            var wsa: winsock.WSADATA = undefined;
            if (winsock.WSAStartup(0x0202, &wsa) != 0) return error.MirrorStartFailed;
            const ls = winsock.socket(winsock.AF_INET, winsock.SOCK_STREAM, winsock.IPPROTO_TCP);
            if (ls == winsock.INVALID_SOCKET) {
                _ = winsock.WSACleanup();
                return error.MirrorStartFailed;
            }
            errdefer {
                _ = winsock.closesocket(ls);
                _ = winsock.WSACleanup();
            }
            const yes: i32 = 1;
            _ = winsock.setsockopt(ls, winsock.SOL_SOCKET, winsock.SO_REUSEADDR, @ptrCast(&yes), @sizeOf(i32));
            const sa: winsock.SOCKADDR_IN = .{
                .family = winsock.AF_INET,
                .port = 0,
                .addr = @bitCast([4]u8{ 127, 0, 0, 1 }),
                .zero = .{ 0, 0, 0, 0, 0, 0, 0, 0 },
            };
            if (winsock.bind(ls, &sa, @sizeOf(winsock.SOCKADDR_IN)) != 0) return error.MirrorStartFailed;
            if (winsock.listen(ls, 16) != 0) return error.MirrorStartFailed;
            var bound: winsock.SOCKADDR_IN = undefined;
            var blen: i32 = @sizeOf(winsock.SOCKADDR_IN);
            if (winsock.getsockname(ls, &bound, &blen) != 0) return error.MirrorStartFailed;
            port = std.mem.bigToNative(u16, bound.port);
            listen_sock = ls;
        } else {
            const addr = try Io.net.IpAddress.parseIp4("127.0.0.1", 0);
            server = try addr.listen(io, .{ .reuse_address = true });
            port = server.socket.address.getPort();
        }
        const release_json = try std.fmt.allocPrint(
            allocator,
            "{{\"tag_name\":\"{s}\",\"assets\":[{{\"name\":\"{s}\",\"browser_download_url\":\"http://127.0.0.1:{d}/asset\"}},{{\"name\":\"SHASUMS256.txt\",\"browser_download_url\":\"http://127.0.0.1:{d}/checksums\"}}]}}",
            .{ release_tag, metadata_asset_name, port, port },
        );
        const m = try allocator.create(Mirror);
        m.* = .{
            .io = io,
            .port = port,
            .release_json = release_json,
            .asset_bytes = asset_bytes,
            .checksums = checksums,
            .server = server,
            .listen_sock = listen_sock,
        };
        m.thread = try std.Thread.spawn(.{}, Mirror.loop, .{m});
        return m;
    }

    fn loop(self: *Mirror) void {
        if (builtin.os.tag == .windows) {
            while (true) {
                const client = winsock.accept(self.listen_sock, null, null);
                if (client == winsock.INVALID_SOCKET) return;
                defer {
                    _ = winsock.closesocket(client);
                }
                if (self.stop.load(.acquire)) return;
                self.handleWin(client) catch |err| {
                    std.debug.print("mirror handle error: {s}\n", .{@errorName(err)});
                };
            }
        } else {
            while (true) {
                const stream = self.server.accept(self.io) catch |err| {
                    std.debug.print("mirror accept error: {s}\n", .{@errorName(err)});
                    return;
                };
                defer stream.close(self.io);
                if (self.stop.load(.acquire)) return;
                self.handleNet(stream) catch |err| {
                    std.debug.print("mirror handle error: {s}\n", .{@errorName(err)});
                };
            }
        }
    }

    fn route(self: *Mirror, path: []const u8, status: *[]const u8, ctype: *[]const u8) []const u8 {
        if (std.mem.eql(u8, path, "/latest")) {
            ctype.* = "application/json";
            return self.release_json;
        }
        if (std.mem.eql(u8, path, "/asset")) {
            ctype.* = "application/octet-stream";
            return self.asset_bytes;
        }
        if (std.mem.eql(u8, path, "/checksums")) return self.checksums;
        status.* = "404 Not Found";
        return "not found\n";
    }

    fn requestPath(req: []const u8) ?[]const u8 {
        const head_end = std.mem.indexOf(u8, req, "\r\n") orelse return null;
        var it = std.mem.splitScalar(u8, req[0..head_end], ' ');
        _ = it.next();
        return it.next();
    }

    fn handleWin(self: *Mirror, client: usize) !void {
        var req: [4096]u8 = undefined;
        var len: usize = 0;
        while (len < req.len) {
            const n = winsock.recv(client, req[len..].ptr, @intCast(req.len - len), 0);
            if (n <= 0) break;
            len += @intCast(n);
            if (std.mem.indexOf(u8, req[0..len], "\r\n\r\n") != null) break;
        }
        const path = requestPath(req[0..len]) orelse return;
        var status: []const u8 = "200 OK";
        var ctype: []const u8 = "text/plain";
        const body = self.route(path, &status, &ctype);
        var hdr_buf: [512]u8 = undefined;
        const hdr = try std.fmt.bufPrint(
            &hdr_buf,
            "HTTP/1.1 {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
            .{ status, ctype, body.len },
        );
        try sendAllWin(client, hdr);
        try sendAllWin(client, body);
    }

    fn sendAllWin(client: usize, data: []const u8) !void {
        var off: usize = 0;
        while (off < data.len) {
            const n = winsock.send(client, data[off..].ptr, @intCast(data.len - off), 0);
            if (n <= 0) return error.MirrorSendFailed;
            off += @intCast(n);
        }
    }

    fn handleNet(self: *Mirror, stream: Io.net.Stream) !void {
        var rbuf: [8192]u8 = undefined;
        var reader = stream.reader(self.io, &rbuf);
        var req: [4096]u8 = undefined;
        var len: usize = 0;
        while (len < req.len) {
            const n = reader.interface.readSliceShort(req[len..]) catch break;
            if (n == 0) break;
            len += n;
            if (std.mem.indexOf(u8, req[0..len], "\r\n\r\n") != null) break;
        }
        const path = requestPath(req[0..len]) orelse return;
        var status: []const u8 = "200 OK";
        var ctype: []const u8 = "text/plain";
        const body = self.route(path, &status, &ctype);
        var wbuf: [4096]u8 = undefined;
        var writer = stream.writer(self.io, &wbuf);
        try writer.interface.print(
            "HTTP/1.1 {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
            .{ status, ctype, body.len },
        );
        try writer.interface.writeAll(body);
        try writer.interface.flush();
    }

    fn deinit(self: *Mirror) void {
        self.stop.store(true, .release);
        if (builtin.os.tag == .windows) {
            const wake = winsock.socket(winsock.AF_INET, winsock.SOCK_STREAM, winsock.IPPROTO_TCP);
            if (wake != winsock.INVALID_SOCKET) {
                const sa: winsock.SOCKADDR_IN = .{
                    .family = winsock.AF_INET,
                    .port = std.mem.nativeToBig(u16, self.port),
                    .addr = @bitCast([4]u8{ 127, 0, 0, 1 }),
                    .zero = .{ 0, 0, 0, 0, 0, 0, 0, 0 },
                };
                _ = winsock.connect(wake, &sa, @sizeOf(winsock.SOCKADDR_IN));
                _ = winsock.closesocket(wake);
            }
            if (self.thread) |t| t.join();
            _ = winsock.closesocket(self.listen_sock);
            _ = winsock.WSACleanup();
        } else {
            const addr: Io.net.IpAddress = .{ .ip4 = .{ .bytes = .{ 127, 0, 0, 1 }, .port = self.port } };
            if (addr.connect(self.io, .{ .mode = .stream })) |s| {
                s.close(self.io);
            } else |_| {}
            if (self.thread) |t| t.join();
            self.server.deinit(self.io);
        }
    }
};

fn sha256Hex(data: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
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

    std.debug.print("[1/9] --help, version, doctor...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--help" });
    const ver_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "version" });
    try check(std.mem.eql(u8, std.mem.trim(u8, ver_out, " \r\n"), "rose 0.0.1-alpha"), "version prints app_version");
    const ver_json = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--json", "version" });
    try check(std.mem.indexOf(u8, ver_json, "\"version\":\"0.0.1-alpha\"") != null, "json version prints app_version");
    const ver_flag = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--version" });
    try check(std.mem.eql(u8, std.mem.trim(u8, ver_flag, " \r\n"), "rose 0.0.1-alpha"), "--version prints app_version");
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "doctor" });

    std.debug.print("[2/9] --dry-run install node@20 bun@1.2 deno...\n", .{});
    const dry_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--dry-run", "install", "node@20", "bun@1.2", "deno" });
    if (std.mem.indexOf(u8, dry_out, "node@20.") == null) return error.UnexpectedOutput;
    if (std.mem.indexOf(u8, dry_out, "bun@1.2.") == null) return error.UnexpectedOutput;
    if (std.mem.indexOf(u8, dry_out, "deno@") == null) return error.UnexpectedOutput;

    const ext0 = if (builtin.os.tag == .windows) ".exe" else "";
    const dry_shim = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", try std.fmt.allocPrint(allocator, "bun{s}", .{ext0}) });
    if (pathExists(io, dry_shim)) return error.UnexpectedOutput; // dry-run must not create shims

    std.debug.print("[3/9] install node@20 + use + run...\n", .{});
    const inst_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "install", "node@20" });
    if (std.mem.indexOf(u8, inst_out, "PATH") == null) return error.UnexpectedOutput; // install must explain PATH wiring
    const node_shim_early = try std.fs.path.join(allocator, &.{ temp_abs, "rose", "bin", try std.fmt.allocPrint(allocator, "node{s}", .{ext0}) });
    if (!pathExists(io, node_shim_early)) return error.UnexpectedOutput; // install alone must create shims
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "use", "node@20" });
    const node_ver = try runChecked(allocator, io, &env, null, &.{ rose_exe, "run", "node@20", "-v" });
    if (!std.mem.startsWith(u8, node_ver, "v20.")) return error.UnexpectedOutput;

    std.debug.print("[4/9] install bun + shim dispatch via PATH...\n", .{});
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

    std.debug.print("[5/9] setup shims & .cmd forwarding...\n", .{});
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

    std.debug.print("[6/9] pin / current / unpin...\n", .{});
    _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "pin", "node@20" });
    const cur_out = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "current" });
    if (std.mem.indexOf(u8, cur_out, "node: 20.") == null) return error.UnexpectedOutput;
    _ = try runChecked(allocator, io, &env, temp_abs, &.{ rose_exe, "unpin", "node" });

    std.debug.print("[7/9] uninstall node@20 + bun...\n", .{});
    _ = try runChecked(allocator, io, &env, null, &.{ rose_exe, "uninstall", "node@20", "bun@1.2" });
    const ls_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list", "node" });
    if (std.mem.indexOf(u8, ls_out, "none installed") == null) return error.UnexpectedOutput;
    const ls_bun_out = try runChecked(allocator, io, &env, null, &.{ rose_exe, "list", "bun" });
    if (std.mem.indexOf(u8, ls_bun_out, "none installed") == null) return error.UnexpectedOutput;

    // ------------------------------------------------------------------
    // [8/9] Adversarial regressions (offline; fake runtimes + seeded cache).
    // Every case here broke or lied in an earlier build. Runs last so the
    // fake fixtures cannot disturb the real-network steps above.
    // ------------------------------------------------------------------
    std.debug.print("[8/9] adversarial regressions (offline)...\n", .{});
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

    // ------------------------------------------------------------------
    // [9/9] Self-update against a localhost mirror (offline).
    // ------------------------------------------------------------------
    std.debug.print("[9/9] self-update (offline mirror)...\n", .{});
    {
        const ext9 = ext;
        const rose_root9 = try std.fs.path.join(allocator, &.{ temp_abs, "rose" });
        const help9 = try runChecked(allocator, io, &env, null, &.{ rose_exe, "--help" });
        try check(std.mem.indexOf(u8, help9, "update self") != null, "help lists update self");

        // Fake "new rose" binary that identifies itself.
        const new_src = try std.fs.path.join(allocator, &.{ temp_abs, "newrose.c" });
        try writeBytes(io, new_src,
            \\#include <stdio.h>
            \\int main(void){puts("NEWROSE");return 0;}
            \\
        );
        const new_exe = try std.fs.path.join(allocator, &.{ temp_abs, try std.fmt.allocPrint(allocator, "newrose{s}", .{ext9}) });
        _ = try runChecked(allocator, io, &env, null, &.{ "zig", "cc", "-O2", "-o", new_exe, new_src });
        const new_bytes = try readBytes(allocator, io, new_exe);

        const os_name = switch (builtin.os.tag) {
            .windows => "windows",
            .macos => "macos",
            .linux => "linux",
            else => return error.UnsupportedPlatform,
        };
        const arch_name = switch (builtin.cpu.arch) {
            .x86_64 => "x64",
            .aarch64 => "arm64",
            else => return error.UnsupportedPlatform,
        };
        const asset_name = try std.fmt.allocPrint(allocator, "rose-{s}-{s}{s}", .{ os_name, arch_name, ext9 });
        const new_hash = sha256Hex(new_bytes);
        const good_checksums = try std.fmt.allocPrint(allocator, "{s}  {s}\n", .{ new_hash[0..], asset_name });

        // Isolated copy of rose used for failure/dry-run cases.
        const upd_dir = try std.fs.path.join(allocator, &.{ temp_abs, "updater" });
        try Io.Dir.cwd().createDirPath(io, upd_dir);
        const upd_exe = try std.fs.path.join(allocator, &.{ upd_dir, try std.fmt.allocPrint(allocator, "rose{s}", .{ext9}) });
        try Io.Dir.cwd().copyFile(rose_exe, Io.Dir.cwd(), upd_exe, io, .{});
        const orig_bytes = try readBytes(allocator, io, upd_exe);

        // Argument validation.
        const u_noarg = try runCapture(allocator, io, &env, null, &.{ upd_exe, "update" });
        try check(u_noarg.code != 0 and std.mem.indexOf(u8, u_noarg.err, "ROSE-E2001") != null, "update without target rejected");
        const u_bad = try runCapture(allocator, io, &env, null, &.{ upd_exe, "update", "node" });
        try check(u_bad.code != 0 and std.mem.indexOf(u8, u_bad.err, "ROSE-E2002") != null, "unknown update target rejected");
        const u_extra = try runCapture(allocator, io, &env, null, &.{ upd_exe, "update", "self", "extra" });
        try check(u_extra.code != 0 and std.mem.indexOf(u8, u_extra.err, "ROSE-E2001") != null, "update extra arg rejected");

        var env_upd = try env.clone(allocator);
        defer env_upd.deinit();

        // Up to date: no download, binary untouched.
        {
            const m = try Mirror.start(allocator, io, "v0.0.1-alpha", asset_name, new_bytes, good_checksums);
            defer m.deinit();
            try env_upd.put("ROSE_UPDATE_API", try std.fmt.allocPrint(allocator, "http://127.0.0.1:{d}/latest", .{m.port}));
            const up = try runChecked(allocator, io, &env_upd, null, &.{ upd_exe, "update", "self" });
            try check(std.mem.indexOf(u8, up, "up to date") != null, "up-to-date message");
            const upj = try runChecked(allocator, io, &env_upd, null, &.{ upd_exe, "--json", "update", "self" });
            try check(std.mem.indexOf(u8, upj, "\"updated\":\"false\"") != null, "up-to-date json");
            try check(std.mem.eql(u8, try readBytes(allocator, io, upd_exe), orig_bytes), "up-to-date leaves binary");
        }

        // Dry-run newer release: reports plan, no replacement.
        {
            const m = try Mirror.start(allocator, io, "v9.9.9", asset_name, new_bytes, good_checksums);
            defer m.deinit();
            try env_upd.put("ROSE_UPDATE_API", try std.fmt.allocPrint(allocator, "http://127.0.0.1:{d}/latest", .{m.port}));
            const dry = try runChecked(allocator, io, &env_upd, null, &.{ upd_exe, "--dry-run", "update", "self" });
            try check(std.mem.indexOf(u8, dry, "[dry-run]") != null and std.mem.indexOf(u8, dry, "9.9.9") != null, "update dry-run output");
            try check(std.mem.eql(u8, try readBytes(allocator, io, upd_exe), orig_bytes), "dry-run leaves binary");
        }

        // Missing platform asset -> download_failed, binary untouched.
        {
            const m = try Mirror.start(allocator, io, "v9.9.9", "rose-unknown", new_bytes, good_checksums);
            defer m.deinit();
            try env_upd.put("ROSE_UPDATE_API", try std.fmt.allocPrint(allocator, "http://127.0.0.1:{d}/latest", .{m.port}));
            const miss = try runCapture(allocator, io, &env_upd, null, &.{ upd_exe, "update", "self" });
            try check(miss.code != 0 and std.mem.indexOf(u8, miss.err, "ROSE-E3003") != null, "missing asset rejected");
            try check(std.mem.eql(u8, try readBytes(allocator, io, upd_exe), orig_bytes), "missing asset leaves binary");
        }

        // Checksum mismatch -> E3002, binary untouched, staging cleaned.
        {
            const bad_sums = try std.fmt.allocPrint(allocator, "{s}  {s}\n", .{ "0000000000000000000000000000000000000000000000000000000000000000", asset_name });
            const m = try Mirror.start(allocator, io, "v9.9.9", asset_name, new_bytes, bad_sums);
            defer m.deinit();
            try env_upd.put("ROSE_UPDATE_API", try std.fmt.allocPrint(allocator, "http://127.0.0.1:{d}/latest", .{m.port}));
            const bad = try runCapture(allocator, io, &env_upd, null, &.{ upd_exe, "update", "self" });
            try check(bad.code != 0 and std.mem.indexOf(u8, bad.err, "ROSE-E3002") != null, "checksum mismatch rejected");
            try check(std.mem.eql(u8, try readBytes(allocator, io, upd_exe), orig_bytes), "checksum mismatch leaves binary");
            const stage = try std.fs.path.join(allocator, &.{ rose_root9, "tmp", "self-update" });
            try check(!pathExists(io, stage), "update staging cleaned");
        }

        // Successful update from the persistent bin/rose.exe copy: replaces
        // binary, refreshes managed shims, JSON reports the new version.
        {
            const m = try Mirror.start(allocator, io, "v9.9.9", asset_name, new_bytes, good_checksums);
            defer m.deinit();
            try env_upd.put("ROSE_UPDATE_API", try std.fmt.allocPrint(allocator, "http://127.0.0.1:{d}/latest", .{m.port}));
            const bin_rose = try std.fs.path.join(allocator, &.{ rose_root9, "bin", try std.fmt.allocPrint(allocator, "rose{s}", .{ext9}) });
            const okj = try runChecked(allocator, io, &env_upd, null, &.{ bin_rose, "--json", "update", "self" });
            try check(std.mem.indexOf(u8, okj, "\"updated\":\"true\"") != null, "update json updated true");
            try check(std.mem.indexOf(u8, okj, "\"latest\":\"9.9.9\"") != null, "update json latest");
            try check(std.mem.eql(u8, try readBytes(allocator, io, bin_rose), new_bytes), "update replaces running binary");
            const new_run = try runChecked(allocator, io, &env_upd, null, &.{bin_rose});
            try check(std.mem.indexOf(u8, new_run, "NEWROSE") != null, "updated binary runs");
            const shim_node9 = try std.fs.path.join(allocator, &.{ rose_root9, "bin", try std.fmt.allocPrint(allocator, "node{s}", .{ext9}) });
            try check(std.mem.eql(u8, try readBytes(allocator, io, shim_node9), new_bytes), "update refreshes shims");
        }
    }

    std.debug.print("ALL E2E TESTS PASSED!\n", .{});
    return 0;
}
