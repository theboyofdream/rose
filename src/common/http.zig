const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const constants = @import("../constants.zig");

pub const HttpError = error{
    NetworkError,
    HttpStatusError,
    InvalidUrl,
    OutOfMemory,
    FileError,
};

/// Fetch URL body into allocated slice. Caller owns returned memory.
pub fn fetchText(allocator: std.mem.Allocator, io: Io, url: []const u8) ![]u8 {
    if (builtin.os.tag == .windows) {
        return winhttpFetch(allocator, url, null, io);
    } else {
        return stdHttpFetch(allocator, io, url, null);
    }
}

/// Download URL directly to `dest_path` on disk.
pub fn downloadTo(allocator: std.mem.Allocator, io: Io, url: []const u8, dest_path: []const u8) !void {
    if (std.fs.path.dirname(dest_path)) |parent| {
        try Io.Dir.cwd().createDirPath(io, parent);
    }
    if (builtin.os.tag == .windows) {
        _ = try winhttpFetch(allocator, url, dest_path, io);
    } else {
        _ = try stdHttpFetch(allocator, io, url, dest_path);
    }
}

fn stdHttpFetch(allocator: std.mem.Allocator, io: Io, url: []const u8, dest_path: ?[]const u8) ![]u8 {
    var client: std.http.Client = .{ .allocator = allocator, .io = io };
    defer client.deinit();

    var allocating: Io.Writer.Allocating = .init(allocator);
    defer allocating.deinit();

    const res = client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &allocating.writer,
        .extra_headers = &.{
            .{ .name = "User-Agent", .value = constants.user_agent },
        },
    }) catch return error.NetworkError;

    if (@intFromEnum(res.status) < 200 or @intFromEnum(res.status) >= 300) {
        return error.HttpStatusError;
    }

    if (dest_path) |dp| {
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = dp, .data = allocating.written() });
        return &.{};
    }

    return try allocator.dupe(u8, allocating.written());
}

// Windows WinHTTP FFI (zero extra DLLs, native Schannel TLS + OS cert store, keeps binary <1 MB)
const win = if (builtin.os.tag == .windows) struct {
    const HINTERNET = ?*anyopaque;
    const DWORD = u32;
    const BOOL = i32;
    const WORD = u16;
    const LPCWSTR = [*:0]const u16;
    const LPWSTR = [*:0]u16;
    const LPVOID = ?*anyopaque;

    const WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY: DWORD = 4;
    const WINHTTP_FLAG_SECURE: DWORD = 0x00800000;
    const WINHTTP_QUERY_STATUS_CODE: DWORD = 19;
    const WINHTTP_QUERY_FLAG_NUMBER: DWORD = 0x20000000;
    const WINHTTP_OPTION_REDIRECT_POLICY: DWORD = 88;
    const WINHTTP_OPTION_REDIRECT_POLICY_ALWAYS: DWORD = 2;

    const URL_COMPONENTS = extern struct {
        dwStructSize: DWORD = @sizeOf(URL_COMPONENTS),
        lpszScheme: ?[*]u16 = null,
        dwSchemeLength: DWORD = 0,
        nScheme: i32 = 0,
        lpszHostName: ?[*]u16 = null,
        dwHostNameLength: DWORD = 0,
        nPort: WORD = 0,
        lpszUserName: ?[*]u16 = null,
        dwUserNameLength: DWORD = 0,
        lpszPassword: ?[*]u16 = null,
        dwPasswordLength: DWORD = 0,
        lpszUrlPath: ?[*]u16 = null,
        dwUrlPathLength: DWORD = 0,
        lpszExtraInfo: ?[*]u16 = null,
        dwExtraInfoLength: DWORD = 0,
    };

    extern "winhttp" fn WinHttpOpen(
        pszAgentW: ?LPCWSTR,
        dwAccessType: DWORD,
        pszProxyW: ?LPCWSTR,
        pszProxyBypassW: ?LPCWSTR,
        dwFlags: DWORD,
    ) callconv(.winapi) HINTERNET;

    extern "winhttp" fn WinHttpConnect(
        hSession: HINTERNET,
        pswzServerName: LPCWSTR,
        nServerPort: WORD,
        dwReserved: DWORD,
    ) callconv(.winapi) HINTERNET;

    extern "winhttp" fn WinHttpOpenRequest(
        hConnect: HINTERNET,
        pwszVerb: ?LPCWSTR,
        pwszObjectName: ?LPCWSTR,
        pwszVersion: ?LPCWSTR,
        pwszReferrer: ?LPCWSTR,
        ppwszAcceptTypes: ?*const ?LPCWSTR,
        dwFlags: DWORD,
    ) callconv(.winapi) HINTERNET;

    extern "winhttp" fn WinHttpSetOption(
        hInternet: HINTERNET,
        dwOption: DWORD,
        lpBuffer: ?*const anyopaque,
        dwBufferLength: DWORD,
    ) callconv(.winapi) BOOL;

    extern "winhttp" fn WinHttpSendRequest(
        hRequest: HINTERNET,
        lpszHeaders: ?LPCWSTR,
        dwHeadersLength: DWORD,
        lpOptional: LPVOID,
        dwOptionalLength: DWORD,
        dwTotalLength: DWORD,
        dwContext: usize,
    ) callconv(.winapi) BOOL;

    extern "winhttp" fn WinHttpReceiveResponse(
        hRequest: HINTERNET,
        lpReserved: LPVOID,
    ) callconv(.winapi) BOOL;

    extern "winhttp" fn WinHttpQueryHeaders(
        hRequest: HINTERNET,
        dwInfoLevel: DWORD,
        pwszName: ?LPCWSTR,
        lpBuffer: LPVOID,
        lpdwBufferLength: *DWORD,
        lpdwIndex: ?*DWORD,
    ) callconv(.winapi) BOOL;

    extern "winhttp" fn WinHttpReadData(
        hRequest: HINTERNET,
        lpBuffer: [*]u8,
        dwNumberOfBytesToRead: DWORD,
        lpdwNumberOfBytesRead: *DWORD,
    ) callconv(.winapi) BOOL;

    extern "winhttp" fn WinHttpCrackUrl(
        pwszUrl: LPCWSTR,
        dwUrlLength: DWORD,
        dwFlags: DWORD,
        lpUrlComponents: *URL_COMPONENTS,
    ) callconv(.winapi) BOOL;

    extern "winhttp" fn WinHttpCloseHandle(hInternet: HINTERNET) callconv(.winapi) BOOL;
} else struct {};

fn winhttpFetch(allocator: std.mem.Allocator, url: []const u8, dest_path: ?[]const u8, io: Io) ![]u8 {
    if (builtin.os.tag != .windows) unreachable;

    const wurl = try std.unicode.utf8ToUtf16LeAllocZ(allocator, url);
    defer allocator.free(wurl);

    var comps: win.URL_COMPONENTS = .{};
    var host_buf: [256]u16 = undefined;
    var path_buf: [2048]u16 = undefined;
    var extra_buf: [1024]u16 = undefined;
    comps.lpszHostName = &host_buf;
    comps.dwHostNameLength = host_buf.len;
    comps.lpszUrlPath = &path_buf;
    comps.dwUrlPathLength = path_buf.len;
    comps.lpszExtraInfo = &extra_buf;
    comps.dwExtraInfoLength = extra_buf.len;

    if (win.WinHttpCrackUrl(wurl.ptr, @intCast(wurl.len), 0, &comps) == 0) {
        return error.InvalidUrl;
    }

    const host_z = try allocator.allocSentinel(u16, comps.dwHostNameLength, 0);
    defer allocator.free(host_z);
    @memcpy(host_z[0..comps.dwHostNameLength], host_buf[0..comps.dwHostNameLength]);

    const total_path_len = comps.dwUrlPathLength + comps.dwExtraInfoLength;
    const path_z = try allocator.allocSentinel(u16, if (total_path_len == 0) 1 else total_path_len, 0);
    defer allocator.free(path_z);
    if (total_path_len == 0) {
        path_z[0] = '/';
    } else {
        @memcpy(path_z[0..comps.dwUrlPathLength], path_buf[0..comps.dwUrlPathLength]);
        if (comps.dwExtraInfoLength > 0) {
            @memcpy(path_z[comps.dwUrlPathLength..total_path_len], extra_buf[0..comps.dwExtraInfoLength]);
        }
    }

    const wagent = try std.unicode.utf8ToUtf16LeAllocZ(allocator, constants.user_agent);
    defer allocator.free(wagent);

    const hSession = win.WinHttpOpen(wagent.ptr, win.WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, null, null, 0) orelse return error.NetworkError;
    defer _ = win.WinHttpCloseHandle(hSession);

    const hConnect = win.WinHttpConnect(hSession, host_z.ptr, comps.nPort, 0) orelse return error.NetworkError;
    defer _ = win.WinHttpCloseHandle(hConnect);

    const is_https = comps.nScheme == 2; // INTERNET_SCHEME_HTTPS
    const flags: win.DWORD = if (is_https) win.WINHTTP_FLAG_SECURE else 0;
    const wmethod = std.unicode.utf8ToUtf16LeStringLiteral("GET");

    const hRequest = win.WinHttpOpenRequest(hConnect, wmethod, path_z.ptr, null, null, null, flags) orelse return error.NetworkError;
    defer _ = win.WinHttpCloseHandle(hRequest);

    var redir_policy: win.DWORD = win.WINHTTP_OPTION_REDIRECT_POLICY_ALWAYS;
    _ = win.WinHttpSetOption(hRequest, win.WINHTTP_OPTION_REDIRECT_POLICY, &redir_policy, @sizeOf(win.DWORD));

    if (win.WinHttpSendRequest(hRequest, null, 0, null, 0, 0, 0) == 0) {
        return error.NetworkError;
    }
    if (win.WinHttpReceiveResponse(hRequest, null) == 0) {
        return error.NetworkError;
    }

    var status_code: win.DWORD = 0;
    var status_size: win.DWORD = @sizeOf(win.DWORD);
    if (win.WinHttpQueryHeaders(
        hRequest,
        win.WINHTTP_QUERY_STATUS_CODE | win.WINHTTP_QUERY_FLAG_NUMBER,
        null,
        &status_code,
        &status_size,
        null,
    ) == 0) {
        return error.NetworkError;
    }
    if (status_code < 200 or status_code >= 300) {
        return error.HttpStatusError;
    }

    var out_file: ?Io.File = null;
    defer if (out_file) |f| f.close(io);

    var file_buf: [32768]u8 = undefined;
    var file_writer: Io.File.Writer = undefined;

    var mem_buf: std.ArrayList(u8) = .empty;
    errdefer mem_buf.deinit(allocator);

    if (dest_path) |dp| {
        out_file = try Io.Dir.cwd().createFile(io, dp, .{ .truncate = true });
        file_writer = .init(out_file.?, io, &file_buf);
    }

    var chunk: [32768]u8 = undefined;
    while (true) {
        var bytes_read: win.DWORD = 0;
        if (win.WinHttpReadData(hRequest, &chunk, chunk.len, &bytes_read) == 0) {
            return error.NetworkError;
        }
        if (bytes_read == 0) break;
        if (dest_path != null) {
            try file_writer.interface.writeAll(chunk[0..bytes_read]);
        } else {
            try mem_buf.appendSlice(allocator, chunk[0..bytes_read]);
        }
    }

    if (dest_path != null) {
        try file_writer.interface.flush();
        return &.{};
    }

    return try mem_buf.toOwnedSlice(allocator);
}
