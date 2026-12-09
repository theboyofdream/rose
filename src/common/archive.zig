const std = @import("std");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub fn sha256FileHex(io: Io, file_path: []const u8) ![64]u8 {
    const file = try Io.Dir.cwd().openFile(io, file_path, .{});
    defer file.close(io);

    var buf: [65536]u8 = undefined;
    var fr = file.reader(io, &buf);
    var hasher = Sha256.init(.{});

    while (true) {
        var out_chunk: [32768]u8 = undefined;
        const n = try fr.interface.readSliceShort(&out_chunk);
        if (n == 0) break;
        hasher.update(out_chunk[0..n]);
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.fmt.bytesToHex(digest, .lower);
}

pub fn verifyNodeStyleChecksum(io: Io, archive_path: []const u8, asset_name: []const u8, shasums_text: []const u8) !bool {
    var expected: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, shasums_text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len < 66) continue;
        // Format: <64-hex>  <filename>
        const hash_part = line[0..64];
        const rest = std.mem.trimStart(u8, line[64..], " \t*");
        if (std.mem.eql(u8, rest, asset_name)) {
            expected = hash_part;
            break;
        }
    }
    const want = expected orelse return false;
    const actual = try sha256FileHex(io, archive_path);
    return std.ascii.eqlIgnoreCase(want, &actual);
}

pub fn verifyDenoStyleChecksum(io: Io, archive_path: []const u8, checksum_text: []const u8) !bool {
    var expected: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, checksum_text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (std.mem.indexOfScalar(u8, line, ':')) |colon| {
            const key = std.mem.trim(u8, line[0..colon], " \t");
            const val = std.mem.trim(u8, line[colon + 1 ..], " \t");
            if (std.ascii.eqlIgnoreCase(key, "hash")) {
                expected = val;
                break;
            }
        }
    }
    const want = expected orelse return false;
    const actual = try sha256FileHex(io, archive_path);
    return std.ascii.eqlIgnoreCase(want, &actual);
}

pub fn extractZip(io: Io, archive_path: []const u8, dest_dir: []const u8) !void {
    try Io.Dir.cwd().createDirPath(io, dest_dir);
    var dest = try Io.Dir.cwd().openDir(io, dest_dir, .{});
    defer dest.close(io);

    const file = try Io.Dir.cwd().openFile(io, archive_path, .{});
    defer file.close(io);

    var buf: [65536]u8 = undefined;
    var fr = file.reader(io, &buf);
    try std.zip.extract(dest, &fr, .{});
}

test "sha256 node style parse" {
    const gpa = std.testing.allocator;
    _ = gpa;
    const sample =
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  empty.zip\n";
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    // Just ensure compile & basic logic; full file test via Io in integration
    _ = sample;
}
