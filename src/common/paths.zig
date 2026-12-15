const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const constants = @import("../constants.zig");

pub const Paths = struct {
    root: []const u8,

    /// Resolve standard OS user-level app directory without any custom env vars.
    /// Windows: %LOCALAPPDATA%\rose (fallback %USERPROFILE%\AppData\Local\rose)
    /// POSIX:   $XDG_DATA_HOME/rose (fallback $HOME/.local/share/rose)
    pub fn initDefault(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) !Paths {
        if (builtin.os.tag == .windows) {
            if (environ_map.get("LOCALAPPDATA")) |local_app_data| {
                if (local_app_data.len > 0) {
                    return .{ .root = try std.fs.path.join(allocator, &.{ local_app_data, constants.app_name }) };
                }
            }
            if (environ_map.get("USERPROFILE")) |user_profile| {
                if (user_profile.len > 0) {
                    return .{ .root = try std.fs.path.join(allocator, &.{ user_profile, "AppData", "Local", constants.app_name }) };
                }
            }
        } else {
            if (environ_map.get("XDG_DATA_HOME")) |xdg| {
                if (xdg.len > 0) {
                    return .{ .root = try std.fs.path.join(allocator, &.{ xdg, constants.app_name }) };
                }
            }
            if (environ_map.get("HOME")) |home| {
                if (home.len > 0) {
                    return .{ .root = try std.fs.path.join(allocator, &.{ home, ".local", "share", constants.app_name }) };
                }
            }
        }
        // No usable home/data env vars: fail loudly instead of silently
        // creating a per-working-directory ./.rose root whose contents
        // "vanish" whenever rose runs from a different directory.
        return error.NoHomeDirectory;
    }

    pub fn join(self: Paths, allocator: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
        var list: std.ArrayList([]const u8) = .empty;
        defer list.deinit(allocator);
        try list.append(allocator, self.root);
        try list.appendSlice(allocator, parts);
        return std.fs.path.join(allocator, list.items);
    }

    pub fn versionsDir(self: Paths, allocator: std.mem.Allocator, runtime: []const u8) ![]const u8 {
        return self.join(allocator, &.{ "versions", runtime });
    }

    pub fn versionDir(self: Paths, allocator: std.mem.Allocator, runtime: []const u8, version: []const u8) ![]const u8 {
        return self.join(allocator, &.{ "versions", runtime, version });
    }

    pub fn globalsDir(self: Paths, allocator: std.mem.Allocator, runtime: []const u8) ![]const u8 {
        return self.join(allocator, &.{ "globals", runtime });
    }

    pub fn globalsBinDir(self: Paths, allocator: std.mem.Allocator) ![]const u8 {
        return self.join(allocator, &.{ "globals", "bin" });
    }

    pub fn binDir(self: Paths, allocator: std.mem.Allocator) ![]const u8 {
        return self.join(allocator, &.{"bin"});
    }

    pub fn cacheDir(self: Paths, allocator: std.mem.Allocator) ![]const u8 {
        return self.join(allocator, &.{"cache"});
    }

    pub fn indexCachePath(self: Paths, allocator: std.mem.Allocator, runtime: []const u8) ![]const u8 {
        const name = try std.fmt.allocPrint(allocator, "{s}.json", .{runtime});
        defer allocator.free(name);
        return self.join(allocator, &.{ "cache", "index", name });
    }

    pub fn distDir(self: Paths, allocator: std.mem.Allocator) ![]const u8 {
        return self.join(allocator, &.{ "cache", "dist" });
    }

    pub fn tmpDir(self: Paths, allocator: std.mem.Allocator) ![]const u8 {
        return self.join(allocator, &.{"tmp"});
    }

    pub fn configPath(self: Paths, allocator: std.mem.Allocator) ![]const u8 {
        return self.join(allocator, &.{"config.json"});
    }
};

pub fn ensureDir(io: Io, path: []const u8) !void {
    try Io.Dir.cwd().createDirPath(io, path);
}

pub fn nodeMirror(environ_map: *const std.process.Environ.Map) []const u8 {
    if (environ_map.get("ROSE_NODE_MIRROR")) |m| {
        if (m.len > 0) return m;
    }
    return constants.default_node_mirror;
}

test "paths layout" {
    const gpa = std.testing.allocator;
    const p: Paths = .{ .root = "C:\\Users\\test\\AppData\\Local\\rose" };
    const v = try p.versionDir(gpa, "node", "20.11.1");
    defer gpa.free(v);
    try std.testing.expect(std.mem.endsWith(u8, v, "20.11.1"));

    const gb = try p.globalsBinDir(gpa);
    defer gpa.free(gb);
    try std.testing.expect(std.mem.endsWith(u8, gb, "bin"));
}
