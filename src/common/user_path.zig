const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// True when the user opts out of automatic user-PATH changes (`rose setup`,
/// and the wiring done by `install`/`use`). Used by tests/CI so running rose
/// never modifies the host user's PATH.
pub fn pathSetupSkipped(environ_map: *const std.process.Environ.Map) bool {
    const v = environ_map.get("ROSE_SKIP_PATH_SETUP") orelse return false;
    if (v.len == 0) return false;
    if (std.ascii.eqlIgnoreCase(v, "0") or std.ascii.eqlIgnoreCase(v, "false")) return false;
    return true;
}

fn normalizeEntry(entry: []const u8, case_insensitive: bool) []const u8 {
    var e = std.mem.trim(u8, entry, " \t\r\n");
    if (e.len >= 2 and e[0] == '"' and e[e.len - 1] == '"') e = e[1 .. e.len - 1];
    if (case_insensitive) {
        while (e.len > 1 and (e[e.len - 1] == '\\' or e[e.len - 1] == '/')) e = e[0 .. e.len - 1];
    }
    return e;
}

fn entryEquals(a: []const u8, b: []const u8, case_insensitive: bool) bool {
    const na = normalizeEntry(a, case_insensitive);
    const nb = normalizeEntry(b, case_insensitive);
    if (case_insensitive) return std.ascii.eqlIgnoreCase(na, nb);
    return std.mem.eql(u8, na, nb);
}

/// True when `entry` appears as a whole segment of the `sep`-separated
/// `list` (substring matches inside a longer path do not count).
pub fn pathListContains(list: []const u8, sep: u8, entry: []const u8, case_insensitive: bool) bool {
    var it = std.mem.splitScalar(u8, list, sep);
    while (it.next()) |seg| {
        if (seg.len == 0) continue;
        if (entryEquals(seg, entry, case_insensitive)) return true;
    }
    return false;
}

pub const MergeResult = struct {
    value: []u8,
    changed: bool,
};

/// Append any of `to_add` missing from the `sep`-separated `existing` list,
/// preserving existing segments verbatim.
pub fn mergePathList(
    allocator: std.mem.Allocator,
    existing: []const u8,
    sep: u8,
    to_add: []const []const u8,
    case_insensitive: bool,
) !MergeResult {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, existing);

    var changed = false;
    for (to_add) |entry| {
        if (entry.len == 0) continue;
        if (pathListContains(out.items, sep, entry, case_insensitive)) continue;
        if (out.items.len > 0 and out.items[out.items.len - 1] != sep) try out.append(allocator, sep);
        try out.appendSlice(allocator, entry);
        changed = true;
    }
    return .{ .value = try out.toOwnedSlice(allocator), .changed = changed };
}

pub const EnsureResult = struct {
    /// True when the persisted user PATH was actually modified.
    added: bool = false,
    /// True when skipped via ROSE_SKIP_PATH_SETUP.
    skipped: bool = false,
};

/// Persist `dirs` on the user PATH for future shells:
/// Windows: HKCU\Environment\Path (REG_SZ/REG_EXPAND_SZ preserved) plus a
/// WM_SETTINGCHANGE broadcast. POSIX: a marker-guarded export line appended
/// to ~/.profile (and ~/.zshrc when it exists).
pub fn ensureUserPath(
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    dirs: []const []const u8,
) !EnsureResult {
    if (pathSetupSkipped(environ_map)) return .{ .skipped = true };
    if (builtin.os.tag == .windows) return ensureUserPathWindows(allocator, dirs);
    return ensureUserPathPosix(allocator, io, environ_map, dirs);
}

fn ensureUserPathPosix(
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    dirs: []const []const u8,
) !EnsureResult {
    const home = environ_map.get("HOME") orelse return error.UserPathFailed;
    if (home.len == 0) return error.UserPathFailed;

    var joined: std.ArrayList(u8) = .empty;
    defer joined.deinit(allocator);
    for (dirs, 0..) |d, i| {
        if (i > 0) try joined.append(allocator, ':');
        try joined.appendSlice(allocator, d);
    }
    const block = try std.fmt.allocPrint(allocator, "# rose setup: shim PATH\nexport PATH=\"{s}:$PATH\"\n", .{joined.items});
    defer allocator.free(block);

    const marker = "# rose setup: shim PATH";
    var added = false;

    const candidates = [_][]const u8{ ".profile", ".zshrc" };
    for (candidates, 0..) |name, idx| {
        const file_path = try std.fs.path.join(allocator, &.{ home, name });
        defer allocator.free(file_path);

        const existing = Io.Dir.cwd().readFileAlloc(io, file_path, allocator, .limited(1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => blk: {
                if (idx == 1) continue; // only touch .zshrc when it already exists
                break :blk try allocator.alloc(u8, 0);
            },
            else => return err,
        };
        defer allocator.free(existing);

        if (std.mem.indexOf(u8, existing, marker) != null) continue;

        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(allocator);
        try buf.appendSlice(allocator, existing);
        if (buf.items.len > 0 and buf.items[buf.items.len - 1] != '\n') try buf.append(allocator, '\n');
        try buf.appendSlice(allocator, block);
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = file_path, .data = buf.items });
        added = true;
    }
    return .{ .added = added };
}

const win = struct {
    const HKEY = *anyopaque;
    const hkcu: HKEY = @ptrFromInt(0x80000001);
    const hwnd_broadcast: HKEY = @ptrFromInt(0xFFFF);
    const key_query_value: u32 = 0x0001;
    const key_set_value: u32 = 0x0002;
    const reg_sz: u32 = 1;
    const reg_expand_sz: u32 = 2;
    const error_success: i32 = 0;
    const error_file_not_found: i32 = 2;
    const wm_settingchange: u32 = 0x001A;
    const smto_abortifhung: u32 = 0x0002;

    extern "advapi32" fn RegOpenKeyExW(
        hkey: ?HKEY,
        sub_key: [*:0]const u16,
        options: u32,
        sam: u32,
        result: *?HKEY,
    ) callconv(.winapi) i32;
    extern "advapi32" fn RegQueryValueExW(
        hkey: ?HKEY,
        name: [*:0]const u16,
        reserved: ?*anyopaque,
        value_type: ?*u32,
        data: ?[*]u8,
        size: *u32,
    ) callconv(.winapi) i32;
    extern "advapi32" fn RegSetValueExW(
        hkey: ?HKEY,
        name: [*:0]const u16,
        reserved: u32,
        value_type: u32,
        data: [*]const u8,
        size: u32,
    ) callconv(.winapi) i32;
    extern "advapi32" fn RegCloseKey(hkey: ?HKEY) callconv(.winapi) i32;
    extern "user32" fn SendMessageTimeoutW(
        hwnd: ?HKEY,
        msg: u32,
        wparam: usize,
        lparam: isize,
        flags: u32,
        timeout: u32,
        result: ?*usize,
    ) callconv(.winapi) isize;
};

const PathValue = struct { value: []u8, value_type: u32 };

fn queryPathValue(allocator: std.mem.Allocator, hkey: ?win.HKEY, name: [*:0]const u16) !PathValue {
    var value_type: u32 = win.reg_expand_sz;
    var cb: u32 = 0;
    const rc_query = win.RegQueryValueExW(hkey, name, null, &value_type, null, &cb);
    if (rc_query == win.error_file_not_found) return .{ .value = try allocator.alloc(u8, 0), .value_type = value_type };
    if (rc_query != win.error_success) return error.UserPathFailed;
    if (cb == 0) return .{ .value = try allocator.alloc(u8, 0), .value_type = value_type };

    const words = try allocator.alloc(u16, cb / 2 + 1);
    defer allocator.free(words);
    var cb2: u32 = cb;
    const rc2 = win.RegQueryValueExW(hkey, name, null, &value_type, @ptrCast(words.ptr), &cb2);
    if (rc2 != win.error_success) return error.UserPathFailed;

    var word_len = cb2 / 2;
    while (word_len > 0 and words[word_len - 1] == 0) word_len -= 1;
    return .{ .value = try std.unicode.utf16LeToUtf8Alloc(allocator, words[0..word_len]), .value_type = value_type };
}

fn ensureUserPathWindows(allocator: std.mem.Allocator, dirs: []const []const u8) !EnsureResult {
    const sub_key = try std.unicode.utf8ToUtf16LeAllocZ(allocator, "Environment");
    defer allocator.free(sub_key);

    var hkey: ?win.HKEY = null;
    const rc_open = win.RegOpenKeyExW(win.hkcu, sub_key.ptr, 0, win.key_query_value | win.key_set_value, &hkey);
    if (rc_open != win.error_success or hkey == null) return error.UserPathFailed;
    defer _ = win.RegCloseKey(hkey);

    const name = try std.unicode.utf8ToUtf16LeAllocZ(allocator, "Path");
    defer allocator.free(name);

    const existing_pv = try queryPathValue(allocator, hkey, name.ptr);
    defer allocator.free(existing_pv.value);
    const existing = existing_pv.value;
    var value_type = existing_pv.value_type;

    if (value_type != win.reg_sz and value_type != win.reg_expand_sz) value_type = win.reg_expand_sz;

    const merged = try mergePathList(allocator, existing, ';', dirs, true);
    defer allocator.free(merged.value);
    if (!merged.changed) return .{};

    const data = try std.unicode.utf8ToUtf16LeAllocZ(allocator, merged.value);
    defer allocator.free(data);
    // REG_SZ/REG_EXPAND_SZ are NUL-terminated: include the sentinel in cbData.
    const rc_set = win.RegSetValueExW(hkey, name.ptr, 0, value_type, @ptrCast(data.ptr), @intCast((data.len + 1) * 2));
    if (rc_set != win.error_success) return error.UserPathFailed;

    const env_name = try std.unicode.utf8ToUtf16LeAllocZ(allocator, "Environment");
    defer allocator.free(env_name);
    _ = win.SendMessageTimeoutW(win.hwnd_broadcast, win.wm_settingchange, 0, @intCast(@intFromPtr(env_name.ptr)), win.smto_abortifhung, 5000, null);

    return .{ .added = true };
}

/// Read-only check of the persisted user PATH (registry on Windows, shell
/// profiles on POSIX). A running terminal may still hold an older PATH than
/// the persisted one; current shells are detected separately by callers.
/// Returns false on any failure.
pub fn persistedUserPathContains(
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    entry: []const u8,
) bool {
    if (builtin.os.tag == .windows) {
        const sub_key = std.unicode.utf8ToUtf16LeAllocZ(allocator, "Environment") catch return false;
        defer allocator.free(sub_key);
        const name = std.unicode.utf8ToUtf16LeAllocZ(allocator, "Path") catch return false;
        defer allocator.free(name);

        var hkey: ?win.HKEY = null;
        if (win.RegOpenKeyExW(win.hkcu, sub_key.ptr, 0, win.key_query_value, &hkey) != win.error_success or hkey == null) return false;
        defer _ = win.RegCloseKey(hkey);

        const pv = queryPathValue(allocator, hkey, name.ptr) catch return false;
        defer allocator.free(pv.value);
        return pathListContains(pv.value, ';', entry, true);
    }

    const home = environ_map.get("HOME") orelse return false;
    for ([_][]const u8{ ".profile", ".zshrc" }) |fname| {
        const file_path = std.fs.path.join(allocator, &.{ home, fname }) catch continue;
        defer allocator.free(file_path);
        const content = Io.Dir.cwd().readFileAlloc(io, file_path, allocator, .limited(1024 * 1024)) catch continue;
        defer allocator.free(content);
        if (std.mem.indexOf(u8, content, entry) != null) return true;
    }
    return false;
}
