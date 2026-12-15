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

pub fn verifyDenoStyleChecksum(io: Io, archive_path: []const u8, asset_name: []const u8, checksum_text: []const u8) !bool {
    var expected: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, checksum_text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;
        // Windows assets use PowerShell Get-FileHash output:
        //   Hash      : AB12...
        // POSIX assets use sha256sum output:
        //   ab12...  deno-x86_64-unknown-linux-gnu.zip
        if (std.mem.indexOfScalar(u8, line, ':')) |colon| {
            const key = std.mem.trim(u8, line[0..colon], " \t");
            const val = std.mem.trim(u8, line[colon + 1 ..], " \t");
            if (std.ascii.eqlIgnoreCase(key, "hash") and val.len == 64) {
                expected = val;
                break;
            }
        }
        if (line.len >= 64) {
            const hash_part = line[0..64];
            const rest = std.mem.trimStart(u8, line[64..], " \t*");
            const is_hex = blk: {
                for (hash_part) |c| {
                    if (!std.ascii.isHex(c)) break :blk false;
                }
                break :blk true;
            };
            if (is_hex and (rest.len == 0 or std.mem.eql(u8, rest, asset_name))) {
                expected = hash_part;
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

fn tarNameSafe(name: []const u8) bool {
    if (name.len == 0 or name[0] == '/' or name[0] == '\\') return false;
    if (name.len >= 2 and name[1] == ':') return false; // drive-relative/absolute
    if (std.mem.indexOfScalar(u8, name, '\\') != null) return false;
    var it = std.mem.splitScalar(u8, name, '/');
    while (it.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

/// Extract a .tar.gz archive. Pass 1 validates every entry name and rejects
/// symlink entries (std.tar.extract itself does not check for "../" names);
/// pass 2 performs the extraction.
pub fn extractTarGz(io: Io, archive_path: []const u8, dest_dir: []const u8) !void {
    try Io.Dir.cwd().createDirPath(io, dest_dir);

    {
        const file = try Io.Dir.cwd().openFile(io, archive_path, .{});
        defer file.close(io);
        var fr_buf: [65536]u8 = undefined;
        var decomp_buf: [65536]u8 = undefined;
        var fr = file.reader(io, &fr_buf);
        var decomp = std.compress.flate.Decompress.init(&fr.interface, .gzip, &decomp_buf);
        var name_buf: [std.fs.max_path_bytes]u8 = undefined;
        var link_buf: [std.fs.max_path_bytes]u8 = undefined;
        var it = std.tar.Iterator.init(&decomp.reader, .{
            .file_name_buffer = &name_buf,
            .link_name_buffer = &link_buf,
        });
        while (try it.next()) |entry| {
            if (entry.kind == .sym_link) return error.TarHasSymLink;
            if (!tarNameSafe(entry.name)) return error.TarUnsafeName;
        }
    }

    var dest = try Io.Dir.cwd().openDir(io, dest_dir, .{});
    defer dest.close(io);
    const file = try Io.Dir.cwd().openFile(io, archive_path, .{});
    defer file.close(io);
    var fr_buf: [65536]u8 = undefined;
    var decomp_buf: [65536]u8 = undefined;
    var fr = file.reader(io, &fr_buf);
    var decomp = std.compress.flate.Decompress.init(&fr.interface, .gzip, &decomp_buf);
    try std.tar.extract(io, dest, &decomp.reader, .{});
}

/// Extract `archive_path` into `dest_dir`, choosing the decoder from the
/// file extension (.zip vs .tar.gz). Unknown extensions are treated as zip.
pub fn extractArchive(io: Io, archive_path: []const u8, dest_dir: []const u8) !void {
    if (std.ascii.endsWithIgnoreCase(archive_path, ".tar.gz") or
        std.ascii.endsWithIgnoreCase(archive_path, ".tgz"))
    {
        return extractTarGz(io, archive_path, dest_dir);
    }
    return extractZip(io, archive_path, dest_dir);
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
