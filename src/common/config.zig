const std = @import("std");
const Io = std.Io;
const paths_mod = @import("paths.zig");
const errors = @import("errors.zig");

pub const Config = struct {
    defaults: std.StringHashMapUnmanaged([]const u8) = .empty,
    aliases: std.StringHashMapUnmanaged([]const u8) = .empty,
    language: ?[]const u8 = null,

    pub fn deinit(self: *Config, allocator: std.mem.Allocator) void {
        var it = self.defaults.iterator();
        while (it.next()) |e| {
            allocator.free(e.key_ptr.*);
            allocator.free(e.value_ptr.*);
        }
        self.defaults.deinit(allocator);

        var ait = self.aliases.iterator();
        while (ait.next()) |e| {
            allocator.free(e.key_ptr.*);
            allocator.free(e.value_ptr.*);
        }
        self.aliases.deinit(allocator);

        if (self.language) |l| allocator.free(l);
    }

    pub fn load(allocator: std.mem.Allocator, io: Io, p: paths_mod.Paths) !Config {
        const cfg: Config = .{};
        const cfg_path = try p.configPath(allocator);
        defer allocator.free(cfg_path);

        const content = Io.Dir.cwd().readFileAlloc(io, cfg_path, allocator, .limited(1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => return cfg,
            else => return err,
        };
        defer allocator.free(content);

        return parseJson(allocator, content);
    }

    pub fn parseJson(allocator: std.mem.Allocator, content_in: []const u8) !Config {
        var cfg: Config = .{};
        errdefer cfg.deinit(allocator);

        // Tolerate a UTF-8 BOM (common from Windows editors).
        const content = if (std.mem.startsWith(u8, content_in, "\xef\xbb\xbf")) content_in[3..] else content_in;

        // Corrupt config must be loud: silently treating it as empty would
        // wipe defaults/aliases on the next save.
        var parsed = std.json.parseFromSlice(std.json.Value, allocator, content, .{}) catch return error.InvalidConfig;
        defer parsed.deinit();

        if (parsed.value != .object) return error.InvalidConfig;
        const root = parsed.value.object;

        if (root.get("language")) |lang_val| {
            if (lang_val == .string) {
                cfg.language = try allocator.dupe(u8, lang_val.string);
            }
        }

        if (root.get("defaults")) |defs_val| {
            if (defs_val == .object) {
                var it = defs_val.object.iterator();
                while (it.next()) |e| {
                    if (e.value_ptr.* == .string) {
                        try cfg.setDefault(allocator, e.key_ptr.*, e.value_ptr.string);
                    }
                }
            }
        }

        if (root.get("aliases")) |alias_val| {
            if (alias_val == .object) {
                var it = alias_val.object.iterator();
                while (it.next()) |e| {
                    if (e.value_ptr.* == .string) {
                        try cfg.setAlias(allocator, e.key_ptr.*, e.value_ptr.string);
                    }
                }
            }
        }

        return cfg;
    }

    pub fn save(self: *const Config, allocator: std.mem.Allocator, io: Io, p: paths_mod.Paths) !void {
        try paths_mod.ensureDir(io, p.root);
        const cfg_path = try p.configPath(allocator);
        defer allocator.free(cfg_path);

        var buf: Io.Writer.Allocating = .init(allocator);
        defer buf.deinit();

        try self.writeJson(&buf.writer);
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = cfg_path, .data = buf.written() });
    }

    pub fn writeJson(self: *const Config, w: *Io.Writer) !void {
        try w.writeAll("{\n  \"defaults\": {");
        var first = true;
        var it = self.defaults.iterator();
        while (it.next()) |e| {
            if (!first) try w.writeByte(',');
            first = false;
            try w.writeAll("\n    ");
            try errors.writeJsonString(w, e.key_ptr.*);
            try w.writeAll(": ");
            try errors.writeJsonString(w, e.value_ptr.*);
        }
        if (!first) try w.writeAll("\n  ");
        try w.writeAll("},\n  \"aliases\": {");

        first = true;
        var ait = self.aliases.iterator();
        while (ait.next()) |e| {
            if (!first) try w.writeByte(',');
            first = false;
            try w.writeAll("\n    ");
            try errors.writeJsonString(w, e.key_ptr.*);
            try w.writeAll(": ");
            try errors.writeJsonString(w, e.value_ptr.*);
        }
        if (!first) try w.writeAll("\n  ");
        try w.writeByte('}');

        if (self.language) |l| {
            try w.writeAll(",\n  \"language\": ");
            try errors.writeJsonString(w, l);
        }
        try w.writeAll("\n}\n");
    }

    pub fn setDefault(self: *Config, allocator: std.mem.Allocator, runtime: []const u8, version: []const u8) !void {
        if (self.defaults.fetchRemove(runtime)) |old| {
            allocator.free(old.key);
            allocator.free(old.value);
        }
        const k = try allocator.dupe(u8, runtime);
        errdefer allocator.free(k);
        const v = try allocator.dupe(u8, version);
        errdefer allocator.free(v);
        try self.defaults.put(allocator, k, v);
    }

    pub fn getDefault(self: *const Config, runtime: []const u8) ?[]const u8 {
        return self.defaults.get(runtime);
    }

    pub fn removeDefault(self: *Config, allocator: std.mem.Allocator, runtime: []const u8) bool {
        if (self.defaults.fetchRemove(runtime)) |old| {
            allocator.free(old.key);
            allocator.free(old.value);
            return true;
        }
        return false;
    }

    pub fn setAlias(self: *Config, allocator: std.mem.Allocator, name: []const u8, target: []const u8) !void {
        if (self.aliases.fetchRemove(name)) |old| {
            allocator.free(old.key);
            allocator.free(old.value);
        }
        const k = try allocator.dupe(u8, name);
        errdefer allocator.free(k);
        const v = try allocator.dupe(u8, target);
        errdefer allocator.free(v);
        try self.aliases.put(allocator, k, v);
    }

    pub fn removeAlias(self: *Config, allocator: std.mem.Allocator, name: []const u8) bool {
        if (self.aliases.fetchRemove(name)) |old| {
            allocator.free(old.key);
            allocator.free(old.value);
            return true;
        }
        return false;
    }
};

test "config json roundtrip" {
    const gpa = std.testing.allocator;
    var cfg: Config = .{};
    defer cfg.deinit(gpa);

    try cfg.setDefault(gpa, "node", "20.11.1");
    try cfg.setAlias(gpa, "prod", "node@20.11.1");

    var buf: Io.Writer.Allocating = .init(gpa);
    defer buf.deinit();
    try cfg.writeJson(&buf.writer);

    var loaded = try Config.parseJson(gpa, buf.written());
    defer loaded.deinit(gpa);

    try std.testing.expectEqualStrings("20.11.1", loaded.getDefault("node").?);
    try std.testing.expectEqualStrings("node@20.11.1", loaded.aliases.get("prod").?);
}
