//! ziptime: one DOS date and time for every entry of a zip, in its local
//! header and in the central directory (b15 decision CX-F5 d; b15-release
//! SR11). package-standalone.sh zips a Windows tree as it is (`zip -X`,
//! the members in name order), then runs
//!
//!   zig run zigbuild/tools/ziptime.zig -- <zip> <unix-time>
//!
//! with SOURCE_DATE_EPOCH, as strip-nondeterminism does to a zip: the
//! archive's bytes then follow the tree's names, contents and modes, never
//! its mtimes, and the tree is never touched (touching it to the epoch, the
//! first form of SR11, changed the mtimes bootgate keyed on until
//! b15-release F69, so the next `zig build` ran R's bootstrap again; it
//! keys on the bytes now). The time is in UTC, at least
//! 1980-01-01, where DOS dates start, and an odd second is rounded up, as
//! Info-ZIP's zip rounds a file's time (unix2dostime): the bytes equal those
//! `TZ=UTC0 zip -qX` writes for a tree whose every mtime is that time.
//!
//! Only a zip as `zip -X` writes one is changed: one disk, no ZIP64, no
//! encryption, no data descriptor, no extra field (an extra field can hold
//! other times), each local header as its central header says, the entries
//! one after another from the first byte, then the central directory, then
//! the end record (a comment may follow it). Anything else stops with the
//! reason, and the file stays as it was. The new bytes replace the file by
//! a rename. Exit 0; 1 with the reason on stderr; 2 for a usage error. std
//! only; its tests run in the toolchain build's `test` step (`pixi run
//! toolchain-test`), or alone: `zig test zigbuild/tools/ziptime.zig`.
const std = @import("std");
const Io = std.Io;
const epoch = std.time.epoch;

const usage =
    \\usage: ziptime <zip> <unix-time>
    \\  every entry's DOS date and time (local and central headers) set to
    \\  <unix-time> in UTC, at least 1980-01-01, an odd second rounded up
    \\
;

/// A DOS time and date, as a zip's headers hold them.
pub const DosTime = struct { time: u16, date: u16 };

/// 2108-01-01 00:00:00 UTC: the first time after the last DOS date.
const dos_end: u64 = 4354819200;

/// `secs`, a unix time, as a DOS time and date in UTC: 1980-01-01 for an
/// earlier time, an odd second rounded up (Info-ZIP's unix2dostime); null
/// from 2108 on, which a DOS date cannot hold.
pub fn dosTime(secs: u64) ?DosTime {
    if (secs >= dos_end - 1) return null;
    const t = (@max(secs, epoch.dos) + 1) & ~@as(u64, 1);
    const es: epoch.EpochSeconds = .{ .secs = t };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return .{
        .time = (@as(u16, ds.getHoursIntoDay()) << 11) | (@as(u16, ds.getMinutesIntoHour()) << 5) | (ds.getSecondsIntoMinute() >> 1),
        .date = ((yd.year - 1980) << 9) | (@as(u16, md.month.numeric()) << 5) | (@as(u16, md.day_index) + 1),
    };
}

/// Why a zip was not changed.
pub const Diag = struct {
    buf: [512]u8 = undefined,
    msg: []const u8 = "",

    fn fail(d: *Diag, comptime fmt: []const u8, args: anytype) error{BadZip} {
        d.msg = std.fmt.bufPrint(&d.buf, fmt, args) catch "(the reason does not fit)";
        return error.BadZip;
    }
};

/// A name for a message: at most 200 bytes of it.
fn short(name: []const u8) []const u8 {
    return name[0..@min(name.len, 200)];
}

const local_sig = "PK\x03\x04";
const central_sig = "PK\x01\x02";
const end_sig = "PK\x05\x06";
const end_locator64_sig = "PK\x06\x07";
/// The general purpose flags this tool does not guess past: encrypted
/// (bit 0; a header's check byte can be its time), a data descriptor after
/// the data (3), strong encryption (6), an encrypted central directory (13).
const refused_flags: u16 = 1 << 0 | 1 << 3 | 1 << 6 | 1 << 13;

fn le16(b: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, b[at..][0..2], .little);
}

fn le32(b: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, b[at..][0..4], .little);
}

fn put(b: []u8, at: usize, t: DosTime) void {
    std.mem.writeInt(u16, b[at..][0..2], t.time, .little);
    std.mem.writeInt(u16, b[at + 2 ..][0..2], t.date, .little);
}

/// The end record's offset: the last 22 bytes, or before a comment that
/// runs to the end of the file; null when there is none.
fn findEnd(zip: []const u8) ?usize {
    var c: usize = 0;
    while (c <= 0xffff and c + 22 <= zip.len) : (c += 1) {
        const at = zip.len - 22 - c;
        if (std.mem.eql(u8, zip[at..][0..4], end_sig) and le16(zip, at + 20) == c) return at;
    }
    return null;
}

/// Sets every entry's DOS time and date in `zip`, a whole archive, to `t`,
/// in its local header and in its central directory header, and returns
/// the number of entries. On error.BadZip `d.msg` says why; `zip` may then
/// be half changed (rewriteFile writes nothing).
pub fn rewrite(zip: []u8, t: DosTime, d: *Diag) error{BadZip}!usize {
    const end = findEnd(zip) orelse
        return d.fail("no end of central directory record at its end: not a zip, or bytes after one", .{});
    if (end >= 20 and std.mem.eql(u8, zip[end - 20 ..][0..4], end_locator64_sig))
        return d.fail("a ZIP64 archive (a ZIP64 end locator before the end record)", .{});
    const n = le16(zip, end + 10);
    const cd_size = le32(zip, end + 12);
    const cd_off: usize = le32(zip, end + 16);
    if (n == 0xffff or cd_size == 0xffff_ffff or cd_off == 0xffff_ffff)
        return d.fail("ZIP64 values in the end record", .{});
    if (le16(zip, end + 4) != 0 or le16(zip, end + 6) != 0 or le16(zip, end + 8) != n)
        return d.fail("an archive on several disks", .{});
    if (cd_off + cd_size != end)
        return d.fail("the central directory ({d} bytes at {d}) does not end where the end record starts ({d})", .{ cd_size, cd_off, end });
    var p: usize = cd_off; // the next central header
    var next: usize = 0; // where the next local header must start
    for (0..n) |i| {
        if (p + 46 > end)
            return d.fail("entry {d} of {d}: the central directory ends inside its header", .{ i + 1, n });
        if (!std.mem.eql(u8, zip[p..][0..4], central_sig))
            return d.fail("entry {d} of {d}: no central header signature at {d}", .{ i + 1, n, p });
        const name_len = le16(zip, p + 28);
        const extra_len = le16(zip, p + 30);
        const p_next = p + 46 + name_len + extra_len + le16(zip, p + 32);
        if (p_next > end)
            return d.fail("entry {d} of {d}: its central header runs into the end record", .{ i + 1, n });
        const name = zip[p + 46 ..][0..name_len];
        const flags = le16(zip, p + 8);
        const csize = le32(zip, p + 20);
        const off: usize = le32(zip, p + 42);
        if (csize == 0xffff_ffff or le32(zip, p + 24) == 0xffff_ffff or off == 0xffff_ffff or le16(zip, p + 34) == 0xffff)
            return d.fail("{s}: ZIP64 values in its central header", .{short(name)});
        if (le16(zip, p + 34) != 0)
            return d.fail("{s}: on disk {d}", .{ short(name), le16(zip, p + 34) });
        if (flags & refused_flags != 0)
            return d.fail("{s}: general purpose flags 0x{x:0>4} (encrypted, or a data descriptor after its data)", .{ short(name), flags });
        if (extra_len != 0)
            return d.fail("{s}: an extra field of {d} bytes in its central header, which can hold other times (zip -X writes none)", .{ short(name), extra_len });
        if (off != next)
            return d.fail("{s}: its local header is at {d}, not at {d}, where the entry before it ends", .{ short(name), off, next });
        if (off + 30 + name_len > cd_off)
            return d.fail("{s}: its local header runs into the central directory", .{short(name)});
        if (!std.mem.eql(u8, zip[off..][0..4], local_sig))
            return d.fail("{s}: no local header signature at {d}", .{ short(name), off });
        // version needed, flags and method; CRC-32 and both sizes; the name
        if (!std.mem.eql(u8, zip[off + 4 ..][0..6], zip[p + 6 ..][0..6]) or
            !std.mem.eql(u8, zip[off + 14 ..][0..12], zip[p + 16 ..][0..12]) or
            le16(zip, off + 26) != name_len or
            !std.mem.eql(u8, zip[off + 30 ..][0..name_len], name))
            return d.fail("{s}: its local header at {d} differs from its central header", .{ short(name), off });
        if (le16(zip, off + 28) != 0)
            return d.fail("{s}: an extra field of {d} bytes in its local header, which can hold other times (zip -X writes none)", .{ short(name), le16(zip, off + 28) });
        next = off + 30 + name_len + csize;
        if (next > cd_off)
            return d.fail("{s}: its data runs into the central directory", .{short(name)});
        put(zip, off + 10, t);
        put(zip, p + 12, t);
        p = p_next;
    }
    if (next != cd_off)
        return d.fail("{d} bytes between the last entry's data and the central directory", .{cd_off - next});
    if (p != end)
        return d.fail("{d} bytes between the last central header and the end record", .{end - p});
    return n;
}

/// rewrite on the file `path`: its new bytes replace it by a rename, or,
/// when rewrite fails, it stays as it was.
pub fn rewriteFile(arena: std.mem.Allocator, io: Io, dir: Io.Dir, path: []const u8, t: DosTime, d: *Diag) !usize {
    // a zip without ZIP64 is under 4 GiB, plus its central directory
    const zip = try dir.readFileAlloc(io, path, arena, .limited(5 << 30));
    const n = try rewrite(zip, t, d);
    const tmp = try std.fmt.allocPrint(arena, "{s}.ziptime", .{path});
    try dir.writeFile(io, .{ .sub_path = tmp, .data = zip });
    try dir.rename(tmp, dir, path, io);
    return n;
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    const path = args[1];
    const secs = std.fmt.parseInt(u64, std.mem.trim(u8, args[2], " \t\r\n"), 10) catch {
        std.debug.print("ziptime: the time must be a unix time in seconds, not '{s}'\n{s}", .{ args[2], usage });
        return 2;
    };
    const t = dosTime(secs) orelse {
        std.debug.print("ziptime: {d} is after 2107, the last year of a DOS date\n", .{secs});
        return 2;
    };
    var d: Diag = .{};
    const n = rewriteFile(arena, io, Io.Dir.cwd(), path, t, &d) catch |err| {
        if (err == error.BadZip) {
            std.debug.print("ziptime: {s}: not changed: {s}\n", .{ path, d.msg });
        } else {
            std.debug.print("ziptime: {s}: {t}\n", .{ path, err });
        }
        return 1;
    };
    std.debug.print("ziptime: {s}: {d} entries at {d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} (DOS time, UTC)\n", .{
        path,                 n,
        1980 + (t.date >> 9), (t.date >> 5) & 0xf,
        t.date & 0x1f,        t.time >> 11,
        (t.time >> 5) & 0x3f, (t.time & 0x1f) * 2,
    });
    return 0;
}

// ---------------------------------------------------------------------------
// Tests. The fixtures are Info-ZIP zip 3.0's (conda-forge's, 2026-12-01),
// base64, of this tree (umask 022):
//   t/ t/d/ (mtime 1000000000), t/d/s.txt "small\n" (1700000001, stored),
//   t/f.txt "R zig " 64 times (1234567890, deflated)
// each made by `find t | LC_ALL=C sort | <TZ> zip -qX <zip> -@`:
//   a: the tree as it is, under TZ=Asia/Tokyo
//   b: after `find t -exec touch -h -d @1764000001 {} +`, under TZ=UTC0
//      (SR11's first form)
//   c: the same after touch -h -d @315532800 (1980-01-01)
//   d: `zip -q d.zip t/f.txt`, zip's default: UT and ux extra fields

const testing = std.testing;

const fixture_a =
    \\UEsDBAoAAAAAANRVKSsAAAAAAAAAAAAAAAACAAAAdC9QSwMECgAAAAAA1FUpKwAAAAAAAAAAAAAA
    \\AAQAAAB0L2QvUEsDBAoAAAAAAKs5b1enAhy2BgAAAAYAAAAJAAAAdC9kL3MudHh0c21hbGwKUEsD
    \\BBQAAAAIAO9DTjrBKlBYDQAAAIABAAAHAAAAdC9mLnR4dAtSqMpMVwgaJQeIBABQSwECHgMKAAAA
    \\AADUVSkrAAAAAAAAAAAAAAAAAgAAAAAAAAAAABAA7UEAAAAAdC9QSwECHgMKAAAAAADUVSkrAAAA
    \\AAAAAAAAAAAABAAAAAAAAAAAABAA7UEgAAAAdC9kL1BLAQIeAwoAAAAAAKs5b1enAhy2BgAAAAYA
    \\AAAJAAAAAAAAAAEAAACkgUIAAAB0L2Qvcy50eHRQSwECHgMUAAAACADvQ046wSpQWA0AAACAAQAA
    \\BwAAAAAAAAABAAAApIFvAAAAdC9mLnR4dFBLBQYAAAAABAAEAM4AAAChAAAAAAA=
;
const fixture_b =
    \\UEsDBAoAAAAAAAGAeFsAAAAAAAAAAAAAAAACAAAAdC9QSwMECgAAAAAAAYB4WwAAAAAAAAAAAAAA
    \\AAQAAAB0L2QvUEsDBAoAAAAAAAGAeFunAhy2BgAAAAYAAAAJAAAAdC9kL3MudHh0c21hbGwKUEsD
    \\BBQAAAAIAAGAeFvBKlBYDQAAAIABAAAHAAAAdC9mLnR4dAtSqMpMVwgaJQeIBABQSwECHgMKAAAA
    \\AAABgHhbAAAAAAAAAAAAAAAAAgAAAAAAAAAAABAA7UEAAAAAdC9QSwECHgMKAAAAAAABgHhbAAAA
    \\AAAAAAAAAAAABAAAAAAAAAAAABAA7UEgAAAAdC9kL1BLAQIeAwoAAAAAAAGAeFunAhy2BgAAAAYA
    \\AAAJAAAAAAAAAAEAAACkgUIAAAB0L2Qvcy50eHRQSwECHgMUAAAACAABgHhbwSpQWA0AAACAAQAA
    \\BwAAAAAAAAABAAAApIFvAAAAdC9mLnR4dFBLBQYAAAAABAAEAM4AAAChAAAAAAA=
;
const fixture_c =
    \\UEsDBAoAAAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAdC9QSwMECgAAAAAAAAAhAAAAAAAAAAAAAAAA
    \\AAQAAAB0L2QvUEsDBAoAAAAAAAAAIQCnAhy2BgAAAAYAAAAJAAAAdC9kL3MudHh0c21hbGwKUEsD
    \\BBQAAAAIAAAAIQDBKlBYDQAAAIABAAAHAAAAdC9mLnR4dAtSqMpMVwgaJQeIBABQSwECHgMKAAAA
    \\AAAAACEAAAAAAAAAAAAAAAAAAgAAAAAAAAAAABAA7UEAAAAAdC9QSwECHgMKAAAAAAAAACEAAAAA
    \\AAAAAAAAAAAABAAAAAAAAAAAABAA7UEgAAAAdC9kL1BLAQIeAwoAAAAAAAAAIQCnAhy2BgAAAAYA
    \\AAAJAAAAAAAAAAEAAACkgUIAAAB0L2Qvcy50eHRQSwECHgMUAAAACAAAACEAwSpQWA0AAACAAQAA
    \\BwAAAAAAAAABAAAApIFvAAAAdC9mLnR4dFBLBQYAAAAABAAEAM4AAAChAAAAAAA=
;
const fixture_d =
    \\UEsDBBQAAAAIAAAAIQDBKlBYDQAAAIABAAAHABwAdC9mLnR4dFVUCQADAKbOEnMGD2t1eAsAAQTb
    \\BwAABNsHAAALUqjKTFcIGiUHiAQAUEsBAh4DFAAAAAgAAAAhAMEqUFgNAAAAgAEAAAcAGAAAAAAA
    \\AQAAAKSBAAAAAHQvZi50eHRVVAUAAwCmzhJ1eAsAAQTbBwAABNsHAABQSwUGAAAAAAEAAQBNAAAA
    \\TgAAAAAA
;

/// A fixture's bytes: its base64 without the line breaks, decoded.
fn fixture(ar: std.mem.Allocator, b64: []const u8) ![]u8 {
    const text = try std.mem.replaceOwned(u8, ar, b64, "\n", "");
    const dec = std.base64.standard.Decoder;
    const out = try ar.alloc(u8, try dec.calcSizeForSlice(text));
    try dec.decode(out, text);
    return out;
}

test "dosTime: UTC, 1980 at least, an odd second rounded up, nothing after 2107" {
    try testing.expectEqual(DosTime{ .time = 0, .date = 0x21 }, dosTime(0).?);
    try testing.expectEqual(DosTime{ .time = 0, .date = 0x21 }, dosTime(epoch.dos).?);
    try testing.expectEqual(DosTime{ .time = 1, .date = 0x21 }, dosTime(epoch.dos + 1).?);
    // 2025-11-24 16:00:01 -> :02
    try testing.expectEqual(DosTime{ .time = 0x8001, .date = 0x5b78 }, dosTime(1764000001).?);
    try testing.expectEqual(DosTime{ .time = 0x8001, .date = 0x5b78 }, dosTime(1764000002).?);
    // 2024-02-29 12:34:56
    try testing.expectEqual(DosTime{ .time = 0x645c, .date = 0x585d }, dosTime(1709210096).?);
    // 2107-12-31 23:59:58, the last; :59 would round into 2108
    try testing.expectEqual(DosTime{ .time = 0xbf7d, .date = 0xff9f }, dosTime(4354819198).?);
    try testing.expectEqual(@as(?DosTime, null), dosTime(4354819199));
    try testing.expectEqual(@as(?DosTime, null), dosTime(std.math.maxInt(u64)));
}

test "rewrite: Info-ZIP's zip of a tree as it is, in any TZ, gives the bytes of the zip of the tree touched to the time" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    var d: Diag = .{};
    const b = try fixture(ar, fixture_b);
    const c = try fixture(ar, fixture_c);
    // an odd time: zip rounded the touched files' time up
    var a = try fixture(ar, fixture_a);
    try testing.expectEqual(@as(usize, 4), try rewrite(a, dosTime(1764000001).?, &d));
    try testing.expectEqualSlices(u8, b, a);
    // again: nothing else changes
    try testing.expectEqual(@as(usize, 4), try rewrite(a, dosTime(1764000001).?, &d));
    try testing.expectEqualSlices(u8, b, a);
    // before 1980: 1980-01-01
    a = try fixture(ar, fixture_a);
    _ = try rewrite(a, dosTime(0).?, &d);
    try testing.expectEqualSlices(u8, c, a);
    // c to b's time is b
    const c2 = try fixture(ar, fixture_c);
    _ = try rewrite(c2, dosTime(1764000002).?, &d);
    try testing.expectEqualSlices(u8, b, c2);
}

test "rewrite: what zip -X does not write is refused, with the reason" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const t = dosTime(1764000001).?;
    const Case = struct { why: []const u8, zip: []u8 };
    var cases: std.ArrayList(Case) = .empty;
    // zip's default: UT and ux extra fields
    try cases.append(ar, .{ .why = "an extra field of 24 bytes in its central header", .zip = try fixture(ar, fixture_d) });
    const a = try fixture(ar, fixture_a);
    // offsets in a: local headers at 0, 32, 66, 111; central directory at
    // 161 (t/ 161, t/d/ 209, t/d/s.txt 259, t/f.txt 314); end record at 367
    {
        // a data descriptor (flag bit 3) on t/f.txt, in both headers
        const z = try ar.dupe(u8, a);
        z[111 + 6] |= 8;
        z[314 + 8] |= 8;
        try cases.append(ar, .{ .why = "t/f.txt: general purpose flags 0x0008", .zip = z });
    }
    {
        // encrypted, in the central header only
        const z = try ar.dupe(u8, a);
        z[259 + 8] |= 1;
        try cases.append(ar, .{ .why = "t/d/s.txt: general purpose flags 0x0001", .zip = z });
    }
    {
        // the local header's CRC-32 differs from the central one's
        const z = try ar.dupe(u8, a);
        z[66 + 14] ^= 1;
        try cases.append(ar, .{ .why = "t/d/s.txt: its local header at 66 differs", .zip = z });
    }
    {
        // ZIP64: the end record's entry counts
        const z = try ar.dupe(u8, a);
        @memset(z[367 + 8 ..][0..4], 0xff);
        try cases.append(ar, .{ .why = "ZIP64 values in the end record", .zip = z });
    }
    {
        // ZIP64: a central header's sizes
        const z = try ar.dupe(u8, a);
        @memset(z[314 + 20 ..][0..4], 0xff);
        try cases.append(ar, .{ .why = "t/f.txt: ZIP64 values in its central header", .zip = z });
    }
    {
        // a ZIP64 end locator before the end record
        const z = try ar.alloc(u8, a.len + 20);
        @memcpy(z[0..367], a[0..367]);
        @memcpy(z[367..][0..4], end_locator64_sig);
        @memset(z[371..][0..16], 0);
        @memcpy(z[387..], a[367..]);
        try cases.append(ar, .{ .why = "a ZIP64 archive", .zip = z });
    }
    {
        // a byte after the end record
        const z = try ar.alloc(u8, a.len + 1);
        @memcpy(z[0..a.len], a);
        z[a.len] = 0;
        try cases.append(ar, .{ .why = "no end of central directory record", .zip = z });
    }
    {
        // a byte before the first entry (as a self-extractor's stub)
        const z = try ar.alloc(u8, a.len + 1);
        z[0] = 0;
        @memcpy(z[1..], a);
        try cases.append(ar, .{ .why = "does not end where the end record starts", .zip = z });
    }
    {
        // a central header's signature
        const z = try ar.dupe(u8, a);
        z[209 + 3] = 9;
        try cases.append(ar, .{ .why = "entry 2 of 4: no central header signature at 209", .zip = z });
    }
    {
        // t/d/s.txt's compressed size 0 in both its headers: its 6 bytes
        // of data then lie between it and the next entry
        const z = try ar.dupe(u8, a);
        std.mem.writeInt(u32, z[66 + 18 ..][0..4], 0, .little);
        std.mem.writeInt(u32, z[259 + 20 ..][0..4], 0, .little);
        try cases.append(ar, .{ .why = "t/f.txt: its local header is at 111, not at 105", .zip = z });
    }
    try cases.append(ar, .{ .why = "no end of central directory record", .zip = try ar.dupe(u8, a[0..21]) });
    try cases.append(ar, .{ .why = "no end of central directory record", .zip = try ar.dupe(u8, a[0 .. a.len - 1]) });
    for (cases.items) |c| {
        var d: Diag = .{};
        try testing.expectError(error.BadZip, rewrite(c.zip, t, &d));
        if (std.mem.indexOf(u8, d.msg, c.why) == null) {
            std.debug.print("expected '{s}' in '{s}'\n", .{ c.why, d.msg });
            return error.TestUnexpectedDiag;
        }
    }
    // an empty zip (no entries) is fine
    var empty: [22]u8 = @splat(0);
    @memcpy(empty[0..4], end_sig);
    var d: Diag = .{};
    try testing.expectEqual(@as(usize, 0), try rewrite(&empty, t, &d));
}

test "rewriteFile: the new bytes replace the file; a refused zip stays as it was" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var d: Diag = .{};
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zip", .data = try fixture(ar, fixture_a) });
    try testing.expectEqual(@as(usize, 4), try rewriteFile(ar, io, tmp.dir, "a.zip", dosTime(1764000001).?, &d));
    try testing.expectEqualSlices(u8, try fixture(ar, fixture_b), try tmp.dir.readFileAlloc(io, "a.zip", ar, .limited(4096)));
    const zd = try fixture(ar, fixture_d);
    try tmp.dir.writeFile(io, .{ .sub_path = "d.zip", .data = zd });
    try testing.expectError(error.BadZip, rewriteFile(ar, io, tmp.dir, "d.zip", dosTime(1764000001).?, &d));
    try testing.expectEqualSlices(u8, zd, try tmp.dir.readFileAlloc(io, "d.zip", ar, .limited(4096)));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "d.zip.ziptime", .{}));
}
