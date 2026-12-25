//! A .conda archive read in memory, std only (G36, libraries on demand;
//! the reader of feat-just-works F22 and the ondemand prototype's
//! rzlibs.zig). A .conda is a zip of stored members: metadata.json,
//! info-<name>.tar.zst (conda's metadata, info/paths.json among it) and
//! pkg-<name>.tar.zst (the files installed into the prefix). Two users:
//! libs.zig unpacks a fetched zig-* package's pkg member (`extractPkg`),
//! and zigbuild/tools/zig_libs_tables.zig reads info/paths.json
//! (`infoFile`) when it writes the manifest.
//!
//! The zip reader takes what rattler-build writes and nothing more: a
//! plain end record (no zip64 end record), stored members, each size as
//! a zip64 extra field when its 32-bit field is all ones. zstd through
//! std.compress.zstd, with the window the frame header asks for.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const zip = std.zip;
const zstd = std.compress.zstd;

pub const Error = error{
    ZipNoEndRecord,
    ZipTruncated,
    Zip64,
    ZipBadDirectory,
    ZipMemberCompressed,
    ZipBadExtra,
    ZipBadLocalHeader,
    NoSuchMember,
    BadMagic,
    EndOfStream,
    WindowOversize,
};

/// The stored member whose name starts with `prefix`, from the central
/// directory (std.zip.EndRecord.findBuffer does not compile in zig
/// 0.17.1).
pub fn member(bytes: []const u8, prefix: []const u8) Error![]const u8 {
    const es = @sizeOf(zip.EndRecord);
    const pos = mem.findLast(u8, bytes, &zip.end_record_sig) orelse return error.ZipNoEndRecord;
    if (pos + es > bytes.len) return error.ZipTruncated;
    const end: *align(1) const zip.EndRecord = @ptrCast(bytes[pos..][0..es]);
    if (end.need_zip64()) return error.Zip64;
    var off: usize = end.central_directory_offset;
    var n: usize = 0;
    while (n < end.record_count_total) : (n += 1) {
        const hs = @sizeOf(zip.CentralDirectoryFileHeader);
        if (off > bytes.len or hs > bytes.len - off) return error.ZipTruncated;
        const h: *align(1) const zip.CentralDirectoryFileHeader = @ptrCast(bytes[off..][0..hs]);
        if (!mem.eql(u8, &h.signature, &zip.central_file_header_sig)) return error.ZipBadDirectory;
        if (@as(usize, h.filename_len) + h.extra_len > bytes.len - off - hs) return error.ZipTruncated;
        const name = bytes[off + hs ..][0..h.filename_len];
        if (mem.startsWith(u8, name, prefix)) {
            if (h.compression_method != .store) return error.ZipMemberCompressed;
            var size: u64 = h.compressed_size;
            var lo: u64 = h.local_file_header_offset;
            const max = std.math.maxInt(u32);
            if (size == max or lo == max or h.uncompressed_size == max) {
                var x = bytes[off + hs + h.filename_len ..][0..h.extra_len];
                while (x.len >= 4) {
                    const id = mem.readInt(u16, x[0..2], .little);
                    const len = mem.readInt(u16, x[2..4], .little);
                    if (4 + @as(usize, len) > x.len) return error.ZipBadExtra;
                    if (id == 1) {
                        var f = x[4..][0..len];
                        // the zip64 field's order: uncompressed, compressed, offset
                        for ([_]struct { bool, ?*u64 }{ .{ h.uncompressed_size == max, null }, .{ size == max, &size }, .{ lo == max, &lo } }) |want| {
                            if (!want[0]) continue;
                            if (f.len < 8) return error.ZipBadExtra;
                            if (want[1]) |ptr| ptr.* = mem.readInt(u64, f[0..8], .little);
                            f = f[8..];
                        }
                    }
                    x = x[4 + len ..];
                }
                if (size == max or lo == max) return error.ZipBadExtra;
            }
            const ls = @sizeOf(zip.LocalFileHeader);
            if (lo > bytes.len or ls > bytes.len - lo) return error.ZipTruncated;
            const l: *align(1) const zip.LocalFileHeader = @ptrCast(bytes[@intCast(lo)..][0..ls]);
            if (!mem.eql(u8, &l.signature, &zip.local_file_header_sig)) return error.ZipBadLocalHeader;
            const start: usize = @as(usize, @intCast(lo)) + ls + l.filename_len + l.extra_len;
            if (start > bytes.len or size > bytes.len - start) return error.ZipTruncated;
            return bytes[start..][0..@intCast(size)];
        }
        off += hs + h.filename_len + h.extra_len + h.comment_len;
    }
    return error.NoSuchMember;
}

/// The window a zstd frame needs, from its header (RFC 8878, 3.1.1.1), at
/// least 1 MiB and at most 2^27. The decompressor's buffer is twice that
/// (`decompressor`): std's moves a whole window down each time its
/// buffer fills.
pub fn zstdWindow(z: []const u8) Error!u32 {
    if (z.len < 6 or mem.readInt(u32, z[0..4], .little) != 0xFD2FB528) return error.BadMagic;
    const d = z[4];
    var w: u64 = undefined;
    if (d & 0x20 != 0) { // single segment: the window is the content
        const n: usize = switch (@as(u2, @truncate(d >> 6))) {
            0 => 1,
            1 => 2,
            2 => 4,
            3 => 8,
        };
        if (z.len < 5 + n) return error.EndOfStream;
        w = switch (n) {
            1 => z[5],
            2 => @as(u64, mem.readInt(u16, z[5..7], .little)) + 256,
            4 => mem.readInt(u32, z[5..9], .little),
            else => mem.readInt(u64, z[5..13], .little),
        };
    } else {
        const base = @as(u64, 1) << @intCast(10 + (z[5] >> 3));
        w = base + (base / 8) * (z[5] & 7);
    }
    if (w > 1 << 27) return error.WindowOversize;
    return @intCast(@max(w, 1 << 20));
}

/// A zstd reader over the member `z`, its buffer from `gpa`.
const Unzstd = struct {
    in: Io.Reader,
    zs: zstd.Decompress,

    fn init(u: *Unzstd, gpa: mem.Allocator, z: []const u8) !void {
        const window_len = try zstdWindow(z);
        const buf = try gpa.alloc(u8, 2 * @as(usize, window_len) + zstd.block_size_max);
        u.in = .fixed(z);
        u.zs = .init(&u.in, buf, .{ .window_len = window_len });
    }
};

/// The pkg member's files into `dir`: what conda installs into the
/// prefix. error.BadEntries (after a line on stderr unless `quiet`) when
/// an entry could not be made: a link outside `dir`, a file type tar
/// does not know.
pub fn extractPkg(gpa: mem.Allocator, io: Io, dir: Io.Dir, conda: []const u8) !void {
    const pkg = try member(conda, "pkg-");
    var u: Unzstd = undefined;
    try u.init(gpa, pkg);
    var diagnostics: std.tar.Diagnostics = .{ .allocator = gpa };
    try std.tar.extract(io, dir, &u.zs.reader, .{ .diagnostics = &diagnostics });
    if (diagnostics.errors.items.len > 0) return error.BadEntries;
}

/// The file `name` (info/paths.json) of the info member, in `gpa`'s
/// memory; error.NoSuchFile when the member has none.
pub fn infoFile(gpa: mem.Allocator, conda: []const u8, name: []const u8) ![]u8 {
    const info = try member(conda, "info-");
    var u: Unzstd = undefined;
    try u.init(gpa, info);
    var name_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var link_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var it: std.tar.Iterator = .init(&u.zs.reader, .{ .file_name_buffer = &name_buf, .link_name_buffer = &link_buf });
    while (try it.next()) |f| {
        if (f.kind != .file or !mem.eql(u8, f.name, name)) continue;
        const out = try gpa.alloc(u8, @intCast(f.size));
        try it.reader.readSliceAll(out);
        it.unread_file_bytes = 0;
        return out;
    }
    return error.NoSuchFile;
}

// ---------------------------------------------------------------------------
// test archives: what rattler-build writes, small

pub const TestFile = struct { path: []const u8, data: []const u8, mode: u32 = 0o644 };

/// A zstd frame of raw blocks holding `data` (no compression: std has no
/// zstd writer), single segment, the content size in the header.
pub fn testZstd(a: mem.Allocator, data: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, &.{ 0x28, 0xB5, 0x2F, 0xFD, 0xE0 });
    var size: [8]u8 = undefined;
    mem.writeInt(u64, &size, data.len, .little);
    try out.appendSlice(a, &size);
    var rest = data;
    while (true) {
        const n = @min(rest.len, zstd.block_size_max);
        const last: u24 = if (n == rest.len) 1 else 0;
        const header: u24 = last | (@as(u24, @intCast(n)) << 3); // type 0: raw
        var h: [3]u8 = undefined;
        mem.writeInt(u24, &h, header, .little);
        try out.appendSlice(a, &h);
        try out.appendSlice(a, rest[0..n]);
        rest = rest[n..];
        if (last == 1) break;
    }
    return out.items;
}

fn testTar(a: mem.Allocator, files: []const TestFile) ![]u8 {
    var buf: Io.Writer.Allocating = .init(a);
    var w: std.tar.Writer = .{ .underlying_writer = &buf.writer };
    for (files) |f| try w.writeFileBytes(f.path, f.data, .{ .mode = f.mode });
    try w.finishPedantically();
    return buf.written();
}

/// A .conda with `info` in its info member and `pkg` in its pkg member,
/// the 32-bit size fields as zip64 extra fields when `zip64` (as
/// rattler-build writes every member).
pub fn testConda(a: mem.Allocator, info: []const TestFile, pkg: []const TestFile, zip64: bool) ![]u8 {
    const members = [_]struct { []const u8, []const u8 }{
        .{ "metadata.json", "{\"conda_pkg_format_version\": 2}" },
        .{ "info-t-1-0.tar.zst", try testZstd(a, try testTar(a, info)) },
        .{ "pkg-t-1-0.tar.zst", try testZstd(a, try testTar(a, pkg)) },
    };
    var out: std.ArrayList(u8) = .empty;
    var offsets: [members.len]u32 = undefined;
    const max = std.math.maxInt(u32);
    for (members, 0..) |m, i| {
        offsets[i] = @intCast(out.items.len);
        const l: zip.LocalFileHeader = .{
            .signature = zip.local_file_header_sig,
            .version_needed_to_extract = 45,
            .flags = @bitCast(@as(u16, 0)),
            .compression_method = .store,
            .last_modification_time = 0,
            .last_modification_date = 0,
            .crc32 = std.hash.Crc32.hash(m[1]),
            .compressed_size = @intCast(m[1].len),
            .uncompressed_size = @intCast(m[1].len),
            .filename_len = @intCast(m[0].len),
            .extra_len = 0,
        };
        try out.appendSlice(a, mem.asBytes(&l));
        try out.appendSlice(a, m[0]);
        try out.appendSlice(a, m[1]);
    }
    const cd_start = out.items.len;
    for (members, 0..) |m, i| {
        var extra: std.ArrayList(u8) = .empty;
        if (zip64) {
            var x: [28]u8 = undefined;
            mem.writeInt(u16, x[0..2], 1, .little);
            mem.writeInt(u16, x[2..4], 24, .little);
            mem.writeInt(u64, x[4..12], m[1].len, .little);
            mem.writeInt(u64, x[12..20], m[1].len, .little);
            mem.writeInt(u64, x[20..28], offsets[i], .little);
            try extra.appendSlice(a, &x);
        }
        const h: zip.CentralDirectoryFileHeader = .{
            .signature = zip.central_file_header_sig,
            .version_made_by = 45,
            .version_needed_to_extract = 45,
            .flags = @bitCast(@as(u16, 0)),
            .compression_method = .store,
            .last_modification_time = 0,
            .last_modification_date = 0,
            .crc32 = std.hash.Crc32.hash(m[1]),
            .compressed_size = if (zip64) max else @intCast(m[1].len),
            .uncompressed_size = if (zip64) max else @intCast(m[1].len),
            .filename_len = @intCast(m[0].len),
            .extra_len = @intCast(extra.items.len),
            .comment_len = 0,
            .disk_number = 0,
            .internal_file_attributes = 0,
            .external_file_attributes = 0,
            .local_file_header_offset = if (zip64) max else offsets[i],
        };
        try out.appendSlice(a, mem.asBytes(&h));
        try out.appendSlice(a, m[0]);
        try out.appendSlice(a, extra.items);
    }
    const end: zip.EndRecord = .{
        .signature = zip.end_record_sig,
        .disk_number = 0,
        .central_directory_disk_number = 0,
        .record_count_disk = members.len,
        .record_count_total = members.len,
        .central_directory_size = @intCast(out.items.len - cd_start),
        .central_directory_offset = @intCast(cd_start),
        .comment_len = 0,
    };
    try out.appendSlice(a, mem.asBytes(&end));
    return out.items;
}

const testing = std.testing;

test "member: stored members by prefix, zip64 sizes or plain; errors" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]bool{ true, false }) |z64| {
        const c = try testConda(a, &.{}, &.{.{ .path = "x", .data = "y" }}, z64);
        try testing.expectEqualStrings("{\"conda_pkg_format_version\": 2}", try member(c, "metadata"));
        const p = try member(c, "pkg-");
        try testing.expectEqual(@as(u32, 0xFD2FB528), mem.readInt(u32, p[0..4], .little));
        try testing.expectError(error.NoSuchMember, member(c, "nothing-"));
        // a cut archive: no end record, or a directory past the end
        try testing.expectError(error.ZipNoEndRecord, member(c[0 .. c.len - 22], "pkg-"));
    }
    try testing.expectError(error.ZipNoEndRecord, member("not a zip", "pkg-"));
}

test "zstdWindow: the frame header's window, 1 MiB at least, 2^27 at most" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(@as(u32, 1 << 20), try zstdWindow(try testZstd(arena.allocator(), "abc")));
    // a window descriptor (no single segment): exponent 17 -> 2^27
    try testing.expectEqual(@as(u32, 1 << 27), try zstdWindow(&.{ 0x28, 0xB5, 0x2F, 0xFD, 0x00, 17 << 3 }));
    try testing.expectError(error.WindowOversize, zstdWindow(&.{ 0x28, 0xB5, 0x2F, 0xFD, 0x00, 18 << 3 }));
    try testing.expectError(error.BadMagic, zstdWindow("PK\x03\x04xx"));
}

test "extractPkg and infoFile: the pkg member's files, one info file; several zstd blocks" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const big = try a.alloc(u8, 3 * zstd.block_size_max + 5);
    for (big, 0..) |*b, i| b.* = @truncate(i *% 7);
    const c = try testConda(a, &.{
        .{ .path = "info/index.json", .data = "{}" },
        .{ .path = "info/paths.json", .data = "{\"paths\": []}" },
    }, &.{
        .{ .path = "zig-libs/x86_64-linux-gnu/lib/libbig.a", .data = big },
        .{ .path = "zig-libs/x86_64-linux-gnu/bin/tool", .data = "#!/bin/sh\n", .mode = 0o755 },
    }, true);
    try testing.expectEqualStrings("{\"paths\": []}", try infoFile(a, c, "info/paths.json"));
    try testing.expectError(error.NoSuchFile, infoFile(a, c, "info/none.json"));
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try extractPkg(a, testing.io, tmp.dir, c);
    const got = try tmp.dir.readFileAlloc(testing.io, "zig-libs/x86_64-linux-gnu/lib/libbig.a", a, .unlimited);
    try testing.expectEqualSlices(u8, big, got);
    if (Io.File.Permissions.has_executable_bit) {
        const st = try tmp.dir.statFile(testing.io, "zig-libs/x86_64-linux-gnu/bin/tool", .{});
        try testing.expect(st.permissions.toMode() & 0o100 != 0);
    }
}
