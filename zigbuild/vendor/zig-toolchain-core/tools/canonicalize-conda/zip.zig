//! The outer .conda zip: reading its entries (Python's zipfile:
//! _EndRecData, _RealGetContents, ZipFile.open, the CRC check at the end
//! of an entry), and writing the canonical one as the reference's
//! zipfile.ZipFile(..., "w", ZIP_STORED, allowZip64=True) writes it to a
//! seekable file: per entry a local header with a ZIP64 extra field
//! (open(..., force_zip64=True)), rewritten with the CRC once the data is
//! written; then the central directory and the end record, with ZIP64
//! records only where zipfile needs them (ZIP64_LIMIT = 2**31 - 1).
//!
//! Supported input: stored entries (rattler-build writes no others), no
//! encryption, names that are ASCII or flagged UTF-8; other zips are
//! refused with a message.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;

pub const zip64_limit: u64 = (1 << 31) - 1;

pub const Entry = struct {
    header_offset: u64,
    name: []const u8,
    data_offset: u64,
    size: u64,
    crc: u32,
};

pub const Error = error{BadZip} || Io.File.ReadPositionalError || Allocator.Error;

fn le16(b: []const u8) u16 {
    return mem.readInt(u16, b[0..2], .little);
}
fn le32(b: []const u8) u32 {
    return mem.readInt(u32, b[0..4], .little);
}
fn le64(b: []const u8) u64 {
    return mem.readInt(u64, b[0..8], .little);
}

fn bad(what: []const u8) error{BadZip} {
    std.debug.print("canonicalize-conda: zip: {s}\n", .{what});
    return error.BadZip;
}

fn readAt(io: Io, f: Io.File, buf: []u8, off: u64) !void {
    var n: usize = 0;
    while (n < buf.len) {
        const k = try f.readPositional(io, &.{buf[n..]}, off + n);
        if (k == 0) return bad("truncated file");
        n += k;
    }
}

/// The entries in central-directory order (zipfile's infolist()).
pub fn entries(a: Allocator, io: Io, f: Io.File) ![]Entry {
    const flen = try f.length(io);
    if (flen < 22) return bad("not a zip file");
    // _EndRecData: the end record with no comment, else the last
    // signature within the last 64 KiB + 22 bytes
    const tail_len: usize = @intCast(@min(flen, 65535 + 22));
    const tail = try a.alloc(u8, tail_len);
    try readAt(io, f, tail, flen - tail_len);
    var eocd: usize = undefined;
    if (mem.eql(u8, tail[tail_len - 22 ..][0..4], "PK\x05\x06") and le16(tail[tail_len - 2 ..]) == 0) {
        eocd = tail_len - 22;
    } else {
        eocd = mem.lastIndexOf(u8, tail, "PK\x05\x06") orelse return bad("not a zip file");
        if (eocd + 22 > tail_len) return bad("not a zip file");
        const clen = le16(tail[eocd + 20 ..]);
        if (eocd + 22 + clen > tail_len) return bad("truncated end record");
    }
    const eocd_pos = flen - tail_len + eocd;
    var count: u64 = le16(tail[eocd + 10 ..]);
    var cd_size: u64 = le32(tail[eocd + 12 ..]);
    var cd_off: u64 = le32(tail[eocd + 16 ..]);
    var cd_end_pos = eocd_pos; // where the central directory must end
    // _EndRecData64: a ZIP64 locator just before the end record
    if (eocd_pos >= 20) {
        var loc: [20]u8 = undefined;
        try readAt(io, f, &loc, eocd_pos - 20);
        if (mem.eql(u8, loc[0..4], "PK\x06\x07")) {
            if (le32(loc[4..]) != 0 or le32(loc[16..]) != 1) return bad("zipfiles that span multiple disks are not supported");
            if (eocd_pos < 20 + 56) return bad("truncated ZIP64 end record");
            var rec: [56]u8 = undefined;
            try readAt(io, f, &rec, eocd_pos - 20 - 56);
            if (mem.eql(u8, rec[0..4], "PK\x06\x06")) {
                count = le64(rec[32..]);
                cd_size = le64(rec[40..]);
                cd_off = le64(rec[48..]);
                cd_end_pos = eocd_pos - 20 - 56;
            }
        }
    }
    // _handle_prepended_data: bytes before the archive shift every offset
    if (cd_end_pos < cd_size + cd_off) return bad("bad offset for central directory");
    const concat = cd_end_pos - cd_size - cd_off;
    const cd = try a.alloc(u8, @intCast(cd_size));
    try readAt(io, f, cd, cd_off + concat);

    var out: std.ArrayList(Entry) = .empty;
    var p: usize = 0;
    while (p < cd.len) {
        if (p + 46 > cd.len) return bad("truncated central directory");
        const h = cd[p..][0..46];
        if (!mem.eql(u8, h[0..4], "PK\x01\x02")) return bad("bad magic number for central directory");
        const extract_version = le16(h[6..]);
        const flags = le16(h[8..]);
        const method = le16(h[10..]);
        var crc = le32(h[16..]);
        _ = &crc;
        var csize: u64 = le32(h[20..]);
        var usize_: u64 = le32(h[24..]);
        const nlen = le16(h[28..]);
        const xlen = le16(h[30..]);
        const clen = le16(h[32..]);
        var hoff: u64 = le32(h[42..]);
        if (p + 46 + nlen + xlen + clen > cd.len) return bad("truncated central directory");
        const name = cd[p + 46 ..][0..nlen];
        const extra = cd[p + 46 + nlen ..][0..xlen];
        if (extract_version > 63) return bad("zip file version not supported");
        // _decodeExtra: the ZIP64 field gives the values set to 0xffffffff
        var x: usize = 0;
        while (x + 4 <= extra.len) {
            const id = le16(extra[x..]);
            const ln = le16(extra[x + 2 ..]);
            if (x + 4 + ln > extra.len) return bad("corrupt extra field");
            if (id == 0x7075) return bad("an Info-ZIP Unicode Path extra field (0x7075) is not supported");
            if (id == 1) {
                var q = extra[x + 4 ..][0..ln];
                if (usize_ == 0xffffffff) {
                    if (q.len < 8) return bad("corrupt extra field (file size)");
                    usize_ = le64(q);
                    q = q[8..];
                }
                if (csize == 0xffffffff) {
                    if (q.len < 8) return bad("corrupt extra field (compress size)");
                    csize = le64(q);
                    q = q[8..];
                }
                if (hoff == 0xffffffff) {
                    if (q.len < 8) return bad("corrupt extra field (header offset)");
                    hoff = le64(q);
                }
            }
            x += 4 + ln;
        }
        if (flags & 0x800 == 0) {
            for (name) |c| if (c >= 0x80) return bad("a non-ASCII entry name without the UTF-8 flag (cp437) is not supported");
        } else if (!std.unicode.utf8ValidateSlice(name)) return bad("an entry name is not UTF-8");
        if (mem.indexOfScalar(u8, name, 0) != null or mem.indexOfScalar(u8, name, '\\') != null) return bad("an entry name with a NUL or '\\' is not supported");
        if (flags & 0x1 != 0) return bad("encrypted entries are not supported");
        if (flags & 0x20 != 0) return bad("compressed patched data (flag 0x20) is not supported");
        if (method != 0) return bad("compressed entries are not supported (rattler-build stores them)");
        if (csize != usize_) return bad("a stored entry whose sizes differ");
        hoff += concat;
        // ZipFile.open: the local header, its name must match
        var lh: [30]u8 = undefined;
        try readAt(io, f, &lh, hoff);
        if (!mem.eql(u8, lh[0..4], "PK\x03\x04")) return bad("bad magic number for file header");
        // zipfile decodes each name with its own flag, and checks the method
        if (le16(lh[6..]) & 0x800 != flags & 0x800) {
            for (name) |c| if (c >= 0x80) return bad("file name in directory and header differ");
        }
        if (le16(lh[8..]) != method) return bad("compression method in directory and header differ");
        const lnlen = le16(lh[26..]);
        const lxlen = le16(lh[28..]);
        const lname = try a.alloc(u8, lnlen);
        try readAt(io, f, lname, hoff + 30);
        if (!mem.eql(u8, lname, name)) return bad("file name in directory and header differ");
        try out.append(a, .{
            .name = try a.dupe(u8, name),
            .data_offset = hoff + 30 + lnlen + lxlen,
            .size = usize_,
            .crc = crc,
            .header_offset = hoff,
        });
        p += 46 + nlen + xlen + clen;
    }
    // zipfile reads the directory by its size, not its count. ZipFile.open
    // refuses an entry whose data runs past the next local header (or the
    // central directory): "Overlapped entries"
    const starts = try a.alloc(u64, out.items.len);
    for (out.items, starts) |e, *st| st.* = e.header_offset;
    std.mem.sort(u64, starts, {}, std.sort.asc(u64));
    // two entries at one local header: zipfile gives one an end at its own
    // header, which no data fits
    for (starts[0..starts.len -| 1], starts[@min(1, starts.len)..]) |x, y| if (x == y) return bad("overlapped entries");
    for (out.items) |e| {
        var end: u64 = cd_off + concat;
        for (starts) |st| if (st > e.header_offset) {
            end = st;
            break;
        };
        if (e.data_offset + e.size > end) return bad("overlapped entries");
    }
    return out.items;
}

/// An entry's bytes, in order, with its CRC checked at the end.
pub const EntryReader = struct {
    io: Io,
    f: Io.File,
    e: Entry,
    done: u64 = 0,
    crc: std.hash.Crc32 = .init(),

    pub fn read(r: *EntryReader, buf: []u8) !usize {
        const left = r.e.size - r.done;
        if (left == 0) return 0;
        const want: usize = @intCast(@min(left, buf.len));
        const k = try r.f.readPositional(r.io, &.{buf[0..want]}, r.e.data_offset + r.done);
        if (k == 0) return bad("truncated entry");
        r.crc.update(buf[0..k]);
        r.done += k;
        if (r.done == r.e.size and r.crc.final() != r.e.crc) {
            std.debug.print("canonicalize-conda: zip: bad CRC-32 for file '{s}'\n", .{r.e.name});
            return error.BadZip;
        }
        return k;
    }
};

// ---- writing

const Written = struct { name: []const u8, header_offset: u64, size: u64, crc: u32 };

pub const ZipWriter = struct {
    a: Allocator,
    io: Io,
    f: Io.File,
    fw: Io.File.Writer,
    pos: u64 = 0,
    written: std.ArrayList(Written) = .empty,
    // the entry being written
    cur_header: u64 = 0,
    cur_size: u64 = 0,
    cur_crc: std.hash.Crc32 = .init(),
    cur_name: []const u8 = "",

    pub fn init(a: Allocator, io: Io, f: Io.File, buf: []u8) ZipWriter {
        return .{ .a = a, .io = io, .f = f, .fw = f.writer(io, buf) };
    }

    fn put(z: *ZipWriter, bytes: []const u8) !void {
        try z.fw.interface.writeAll(bytes);
        z.pos += bytes.len;
    }

    /// FileHeader(zip64=True): sizes 0xffffffff in the header, the real
    /// ones in the ZIP64 extra field, version 45, 1980-01-01 00:00:00
    fn localHeader(name: []const u8, crc: u32, size: u64) [50]u8 {
        var h: [50]u8 = undefined;
        @memcpy(h[0..4], "PK\x03\x04");
        mem.writeInt(u16, h[4..6], 45, .little);
        mem.writeInt(u16, h[6..8], flagBits(name), .little);
        mem.writeInt(u16, h[8..10], 0, .little); // stored
        mem.writeInt(u16, h[10..12], 0, .little); // 00:00:00
        mem.writeInt(u16, h[12..14], (0 << 9) | (1 << 5) | 1, .little); // 1980-01-01
        mem.writeInt(u32, h[14..18], crc, .little);
        mem.writeInt(u32, h[18..22], 0xffffffff, .little);
        mem.writeInt(u32, h[22..26], 0xffffffff, .little);
        mem.writeInt(u16, h[26..28], @intCast(name.len), .little);
        mem.writeInt(u16, h[28..30], 20, .little);
        mem.writeInt(u16, h[30..32], 1, .little);
        mem.writeInt(u16, h[32..34], 16, .little);
        mem.writeInt(u64, h[34..42], size, .little);
        mem.writeInt(u64, h[42..50], size, .little);
        return h;
    }

    fn flagBits(name: []const u8) u16 {
        for (name) |c| if (c >= 0x80) return 0x800;
        return 0;
    }

    pub fn begin(z: *ZipWriter, name: []const u8) !void {
        z.cur_header = z.pos;
        z.cur_size = 0;
        z.cur_crc = .init();
        z.cur_name = name;
        const h = localHeader(name, 0, 0);
        try z.put(h[0..30]);
        try z.put(name);
        try z.put(h[30..50]);
    }

    pub fn write(z: *ZipWriter, bytes: []const u8) !void {
        z.cur_crc.update(bytes);
        z.cur_size += bytes.len;
        try z.put(bytes);
    }

    /// rewrites the local header with the CRC and sizes
    pub fn end(z: *ZipWriter) !void {
        const crc = z.cur_crc.final();
        try z.fw.interface.flush();
        const h = localHeader(z.cur_name, crc, z.cur_size);
        try writeAt(z.io, z.f, h[0..30], z.cur_header);
        try writeAt(z.io, z.f, h[30..50], z.cur_header + 30 + z.cur_name.len);
        try z.written.append(z.a, .{ .name = z.cur_name, .header_offset = z.cur_header, .size = z.cur_size, .crc = crc });
    }

    /// _write_end_record
    pub fn finish(z: *ZipWriter) !void {
        const start_dir = z.pos;
        for (z.written.items) |w| {
            var extra: [3]u64 = undefined;
            var nx: usize = 0;
            var size32: u32 = @intCast(@min(w.size, 0xffffffff));
            var off32: u32 = undefined;
            if (w.size > zip64_limit) {
                extra[nx] = w.size; // file_size, then compress_size
                extra[nx + 1] = w.size;
                nx += 2;
                size32 = 0xffffffff;
            }
            if (w.header_offset > zip64_limit) {
                extra[nx] = w.header_offset;
                nx += 1;
                off32 = 0xffffffff;
            } else off32 = @intCast(w.header_offset);
            var h: [46]u8 = undefined;
            @memcpy(h[0..4], "PK\x01\x02");
            mem.writeInt(u16, h[4..6], (3 << 8) | 45, .little); // create_system 3, version 45
            mem.writeInt(u16, h[6..8], 45, .little);
            mem.writeInt(u16, h[8..10], flagBits(w.name), .little);
            mem.writeInt(u16, h[10..12], 0, .little);
            mem.writeInt(u16, h[12..14], 0, .little);
            mem.writeInt(u16, h[14..16], (1 << 5) | 1, .little);
            mem.writeInt(u32, h[16..20], w.crc, .little);
            mem.writeInt(u32, h[20..24], size32, .little);
            mem.writeInt(u32, h[24..28], size32, .little);
            mem.writeInt(u16, h[28..30], @intCast(w.name.len), .little);
            mem.writeInt(u16, h[30..32], @intCast(if (nx > 0) 4 + 8 * nx else 0), .little);
            mem.writeInt(u16, h[32..34], 0, .little); // comment
            mem.writeInt(u16, h[34..36], 0, .little); // disk
            mem.writeInt(u16, h[36..38], 0, .little); // internal attributes
            mem.writeInt(u32, h[38..42], 0o100644 << 16, .little);
            mem.writeInt(u32, h[42..46], off32, .little);
            try z.put(&h);
            try z.put(w.name);
            if (nx > 0) {
                var x: [28]u8 = undefined;
                mem.writeInt(u16, x[0..2], 1, .little);
                mem.writeInt(u16, x[2..4], @intCast(8 * nx), .little);
                for (extra[0..nx], 0..) |v, i| mem.writeInt(u64, x[4 + 8 * i ..][0..8], v, .little);
                try z.put(x[0 .. 4 + 8 * nx]);
            }
        }
        const pos2 = z.pos;
        var count: u64 = z.written.items.len;
        var cd_size: u64 = pos2 - start_dir;
        var cd_off: u64 = start_dir;
        if (count > 0xffff or cd_off > zip64_limit or cd_size > zip64_limit) {
            var r: [56]u8 = undefined;
            @memcpy(r[0..4], "PK\x06\x06");
            mem.writeInt(u64, r[4..12], 44, .little);
            mem.writeInt(u16, r[12..14], 45, .little);
            mem.writeInt(u16, r[14..16], 45, .little);
            mem.writeInt(u32, r[16..20], 0, .little);
            mem.writeInt(u32, r[20..24], 0, .little);
            mem.writeInt(u64, r[24..32], count, .little);
            mem.writeInt(u64, r[32..40], count, .little);
            mem.writeInt(u64, r[40..48], cd_size, .little);
            mem.writeInt(u64, r[48..56], cd_off, .little);
            try z.put(&r);
            var l: [20]u8 = undefined;
            @memcpy(l[0..4], "PK\x06\x07");
            mem.writeInt(u32, l[4..8], 0, .little);
            mem.writeInt(u64, l[8..16], pos2, .little);
            mem.writeInt(u32, l[16..20], 1, .little);
            try z.put(&l);
            count = @min(count, 0xffff);
            cd_size = @min(cd_size, 0xffffffff);
            cd_off = @min(cd_off, 0xffffffff);
        }
        var e: [22]u8 = undefined;
        @memcpy(e[0..4], "PK\x05\x06");
        mem.writeInt(u16, e[4..6], 0, .little);
        mem.writeInt(u16, e[6..8], 0, .little);
        mem.writeInt(u16, e[8..10], @intCast(count), .little);
        mem.writeInt(u16, e[10..12], @intCast(count), .little);
        mem.writeInt(u32, e[12..16], @intCast(cd_size), .little);
        mem.writeInt(u32, e[16..20], @intCast(cd_off), .little);
        mem.writeInt(u16, e[20..22], 0, .little);
        try z.put(&e);
        try z.fw.interface.flush();
    }
};

fn writeAt(io: Io, f: Io.File, bytes: []const u8, off: u64) !void {
    var n: usize = 0;
    while (n < bytes.len) n += try f.writePositional(io, &.{bytes[n..]}, off + n);
}
