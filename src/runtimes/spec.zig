const std = @import("std");
const model = @import("model.zig");

pub const SpecKind = enum {
    latest,
    lts_latest,
    lts_codename,
    major,
    minor,
    patch,
};

pub const Spec = struct {
    kind: SpecKind,
    text: []const u8,
    major: u32 = 0,
    minor: u32 = 0,
    patch: u32 = 0,

    pub fn parse(raw_in: []const u8) !Spec {
        var s = std.mem.trim(u8, raw_in, " \t\r\n");
        if (s.len == 0) return error.InvalidSpec;
        if (std.ascii.eqlIgnoreCase(s, "latest")) {
            return .{ .kind = .latest, .text = "latest" };
        }
        if (std.ascii.eqlIgnoreCase(s, "lts") or std.ascii.eqlIgnoreCase(s, "lts/*")) {
            return .{ .kind = .lts_latest, .text = "lts" };
        }
        if (s.len > 4 and std.ascii.eqlIgnoreCase(s[0..4], "lts/")) {
            return .{ .kind = .lts_codename, .text = s[4..] };
        }

        if (s[0] == 'v' or s[0] == 'V') s = s[1..];
        if (s.len == 0) return error.InvalidSpec;

        var parts = std.mem.splitScalar(u8, s, '.');
        var nums: [3]u32 = .{ 0, 0, 0 };
        var count: usize = 0;
        while (parts.next()) |p| {
            if (count >= 3) return error.InvalidSpec;
            nums[count] = std.fmt.parseInt(u32, p, 10) catch return error.InvalidSpec;
            count += 1;
        }

        return switch (count) {
            1 => .{ .kind = .major, .text = s, .major = nums[0] },
            2 => .{ .kind = .minor, .text = s, .major = nums[0], .minor = nums[1] },
            3 => .{ .kind = .patch, .text = s, .major = nums[0], .minor = nums[1], .patch = nums[2] },
            else => error.InvalidSpec,
        };
    }
};

pub const TargetSpec = struct {
    runtime: model.Runtime,
    bare_runtime: bool,
    spec: Spec,

    pub fn parse(raw: []const u8) !TargetSpec {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (s.len == 0) return error.InvalidSpec;

        if (std.mem.indexOfScalar(u8, s, '@')) |at| {
            const rt_str = s[0..at];
            const ver_str = s[at + 1 ..];
            const rt = model.Runtime.fromStr(rt_str) orelse return error.InvalidSpec;
            return .{
                .runtime = rt,
                .bare_runtime = false,
                .spec = try Spec.parse(ver_str),
            };
        }

        if (model.Runtime.fromStr(s)) |rt| {
            return .{
                .runtime = rt,
                .bare_runtime = true,
                .spec = .{ .kind = .latest, .text = "latest" },
            };
        }

        // Bare version or lts defaults to node (nvm compatibility)
        return .{
            .runtime = .node,
            .bare_runtime = false,
            .spec = try Spec.parse(s),
        };
    }
};

pub const IndexEntry = struct {
    version: []const u8,
    date: ?[]const u8 = null,
    lts: ?[]const u8 = null,
};

pub fn resolveVersion(spec: Spec, entries: []const IndexEntry) ?[]const u8 {
    var best: ?[]const u8 = null;
    for (entries) |e| {
        const clean = if (e.version.len > 0 and (e.version[0] == 'v' or e.version[0] == 'V'))
            e.version[1..]
        else
            e.version;

        const t = model.parseSemverTuple(clean);
        const matches = switch (spec.kind) {
            .latest => true,
            .lts_latest => e.lts != null,
            .lts_codename => if (e.lts) |l| std.ascii.eqlIgnoreCase(l, spec.text) else false,
            .major => t[0] == spec.major,
            .minor => t[0] == spec.major and t[1] == spec.minor,
            .patch => t[0] == spec.major and t[1] == spec.minor and t[2] == spec.patch,
        };

        if (matches) {
            if (best == null or model.compareSemver(clean, best.?) == .gt) {
                best = clean;
            }
        }
    }
    return best;
}

test "target spec parse" {
    const t1 = try TargetSpec.parse("node@20");
    try std.testing.expectEqual(model.Runtime.node, t1.runtime);
    try std.testing.expectEqual(SpecKind.major, t1.spec.kind);
    try std.testing.expectEqual(@as(u32, 20), t1.spec.major);

    const t2 = try TargetSpec.parse("bun@1.2");
    try std.testing.expectEqual(model.Runtime.bun, t2.runtime);
    try std.testing.expectEqual(SpecKind.minor, t2.spec.kind);

    const t3 = try TargetSpec.parse("lts");
    try std.testing.expectEqual(model.Runtime.node, t3.runtime);
    try std.testing.expectEqual(SpecKind.lts_latest, t3.spec.kind);
}
