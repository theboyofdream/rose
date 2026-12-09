const std = @import("std");
const Io = std.Io;

pub const Code = enum {
    path_collision,
    foreign_nvm,
    invalid_locale,
    invalid_spec,
    version_not_found,
    unsupported,
    index_unavailable,
    checksum_mismatch,
    download_failed,
    network,
    net_generic,
    not_installed,
    store_busy,
    store,

    pub fn id(self: Code) []const u8 {
        return switch (self) {
            .path_collision => "ROSE-E1001",
            .foreign_nvm => "ROSE-E1002",
            .invalid_locale => "ROSE-E1004",
            .invalid_spec => "ROSE-E2001",
            .version_not_found => "ROSE-E2003",
            .unsupported => "ROSE-E2002",
            .index_unavailable => "ROSE-E3001",
            .checksum_mismatch => "ROSE-E3002",
            .download_failed => "ROSE-E3003",
            .network => "ROSE-E3004",
            .net_generic => "ROSE-E3005",
            .not_installed => "ROSE-E4001",
            .store_busy => "ROSE-E4002",
            .store => "ROSE-E4003",
        };
    }
};

pub const AppError = struct {
    code: Code,
    title: []const u8,
    detail: ?[]const u8 = null,
    help: ?[]const u8 = null,

    pub fn writeText(self: AppError, w: *Io.Writer) !void {
        try w.print("error[{s}]: {s}\n", .{ self.code.id(), self.title });
        if (self.detail) |d| {
            try w.print("  |  {s}\n", .{d});
        }
        if (self.help) |h| {
            try w.print("  help: {s}\n", .{h});
        }
    }

    pub fn writeJson(self: AppError, w: *Io.Writer) !void {
        try w.writeAll("{\"success\":false,\"error\":{\"code\":");
        try writeJsonString(w, self.code.id());
        try w.writeAll(",\"message\":");
        try writeJsonString(w, self.title);
        if (self.detail) |d| {
            try w.writeAll(",\"detail\":");
            try writeJsonString(w, d);
        }
        if (self.help) |h| {
            try w.writeAll(",\"help\":");
            try writeJsonString(w, h);
        }
        try w.writeAll("}}\n");
    }
};

pub fn writeJsonString(w: *Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| {
        switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => {
                if (c < 0x20) {
                    try w.print("\\u{x:0>4}", .{c});
                } else {
                    try w.writeByte(c);
                }
            },
        }
    }
    try w.writeByte('"');
}

test "error code ids" {
    try std.testing.expectEqualStrings("ROSE-E2001", Code.invalid_spec.id());
    try std.testing.expectEqualStrings("ROSE-E3002", Code.checksum_mismatch.id());
}
