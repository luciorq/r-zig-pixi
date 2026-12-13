//! The reference's tar handling: Python 3.14's tarfile reading a stream
//! ("r|") and writing one in PAX_FORMAT ("w|"), for the members the
//! reference writes back.
//!
//! Reading follows TarInfo._frombuf / _proc_member: GNU long names and
//! links ('L', 'K'), pax extended and global headers ('x', 'g', 'X'),
//! ustar prefixes, base-256 numbers, the signed and unsigned checksum.
//! As in tarfile's stream iteration, a zero, truncated or invalid header
//! after the first one ends the archive (a warning is printed here).
//! GNU sparse members are refused (tarfile would rewrite them). Names
//! are bytes: tarfile decodes them as UTF-8 with surrogateescape and
//! encodes them back the same way, which is the identity.
//!
//! Writing follows TarInfo.create_pax_header and TarFile.addfile/close.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

pub const block = 512;
pub const record = 20 * block;

const REGTYPE = '0';
const AREGTYPE = 0;
const LNKTYPE = '1';
const SYMTYPE = '2';
const CHRTYPE = '3';
const BLKTYPE = '4';
const DIRTYPE = '5';
const FIFOTYPE = '6';
const CONTTYPE = '7';
const GNUTYPE_LONGNAME = 'L';
const GNUTYPE_LONGLINK = 'K';
const GNUTYPE_SPARSE = 'S';
const XHDTYPE = 'x';
const XGLTYPE = 'g';
const SOLARIS_XHDTYPE = 'X';

fn isReg(t: u8) bool {
    return t == REGTYPE or t == AREGTYPE or t == CONTTYPE or t == GNUTYPE_SPARSE;
}

fn isSupported(t: u8) bool {
    return switch (t) {
        REGTYPE, AREGTYPE, LNKTYPE, SYMTYPE, DIRTYPE, FIFOTYPE, CONTTYPE, CHRTYPE, BLKTYPE, GNUTYPE_LONGNAME, GNUTYPE_LONGLINK, GNUTYPE_SPARSE => true,
        else => false,
    };
}

fn isGnu(t: u8) bool {
    return t == GNUTYPE_LONGNAME or t == GNUTYPE_LONGLINK or t == GNUTYPE_SPARSE;
}

fn blockUp(n: u64) u64 {
    return (n + block - 1) / block * block;
}

/// One pax record, keyword and value as bytes.
pub const Pax = struct { key: []const u8, value: []const u8 };

pub const Member = struct {
    name: []const u8,
    mode: i128,
    uid: i128,
    gid: i128,
    size: i128,
    type: u8,
    linkname: []const u8,
    uname: []const u8,
    gname: []const u8,
    devmajor: i128,
    devminor: i128,
    /// in insertion order, each keyword once (a later record replaces the
    /// value in place, as a Python dict)
    pax: []const Pax,
};

pub const ReadError = error{ BadTar, Unsupported, OutOfMemory };

/// Bytes from the decompressed stream.
pub const Source = struct {
    ctx: *anyopaque,
    readFn: *const fn (ctx: *anyopaque, buf: []u8) anyerror!usize,
};

pub const Reader = struct {
    a: Allocator,
    src: Source,
    /// bytes read from the stream so far
    pos: u64 = 0,
    /// where the next header starts (tarfile.offset)
    next_off: u64 = 0,
    /// data left of the current member (regular files only)
    data_left: u64 = 0,
    global: std.ArrayList(Pax) = .empty,
    first: bool = true,

    fn readFull(r: *Reader, buf: []u8) !usize {
        var n: usize = 0;
        while (n < buf.len) {
            const k = try r.src.readFn(r.src.ctx, buf[n..]);
            if (k == 0) break;
            n += k;
        }
        r.pos += n;
        return n;
    }

    fn discard(r: *Reader, n0: u64) !u64 {
        var n = n0;
        var buf: [8192]u8 = undefined;
        while (n > 0) {
            const k = try r.readFull(buf[0..@intCast(@min(n, buf.len))]);
            if (k == 0) break;
            n -= k;
        }
        return n0 - n;
    }

    fn readAlloc(r: *Reader, n: u64) ![]u8 {
        const buf = try r.a.alloc(u8, @intCast(n));
        const k = try r.readFull(buf);
        return buf[0..k];
    }

    /// The next member, or null at the end. Its data (a regular file)
    /// is read with readData before the next call.
    pub fn next(r: *Reader) !?Member {
        // tarfile.next(): skip to the next header; the byte before it
        // must exist
        if (r.next_off != r.pos) {
            if (r.next_off < r.pos) return error.BadTar;
            const skip = r.next_off - r.pos;
            if (try r.discard(skip) != skip) {
                std.debug.print("canonicalize-conda: tar: unexpected end of data\n", .{});
                return error.BadTar;
            }
        }
        const at = r.pos;
        const m = r.member(true) catch |err| switch (err) {
            error.EndOfArchive => return null,
            error.HeaderEnd, error.InvalidHeader => {
                if (at == 0 or r.first) return error.BadTar;
                std.debug.print("canonicalize-conda: tar: archive ends at an invalid or truncated header (offset {d}), as tarfile reads it\n", .{at});
                return null;
            },
            error.SubsequentHeader => return error.BadTar,
            else => |e| return e,
        };
        r.first = false;
        return m;
    }

    const HdrErr = error{ EndOfArchive, HeaderEnd, InvalidHeader, SubsequentHeader };

    const Raw = struct { m: Member, prefix: []const u8, chksum: i128 };

    /// _frombuf: one header block
    fn frombuf(r: *Reader, buf: *const [block]u8, dircheck: bool) !Raw {
        if (mem.allEqual(u8, buf, 0)) return error.EndOfArchive;
        const chksum = try nti(buf[148..156]);
        var unsigned: i128 = 256;
        var signed: i128 = 256;
        for (buf, 0..) |c, i| {
            if (i >= 148 and i < 156) continue;
            unsigned += c;
            signed += @as(i8, @bitCast(c));
        }
        if (chksum != unsigned and chksum != signed) return error.InvalidHeader;
        var m: Member = .{
            .name = try r.a.dupe(u8, nts(buf[0..100])),
            .mode = try nti(buf[100..108]),
            .uid = try nti(buf[108..116]),
            .gid = try nti(buf[116..124]),
            .size = try nti(buf[124..136]),
            .type = buf[156],
            .linkname = try r.a.dupe(u8, nts(buf[157..257])),
            .uname = try r.a.dupe(u8, nts(buf[265..297])),
            .gname = try r.a.dupe(u8, nts(buf[297..329])),
            .devmajor = try nti(buf[329..337]),
            .devminor = try nti(buf[337..345]),
            .pax = &.{},
        };
        _ = try nti(buf[136..148]); // mtime: checked, replaced later
        const prefix = try r.a.dupe(u8, nts(buf[345..500]));
        if (dircheck and m.type == AREGTYPE and mem.endsWith(u8, m.name, "/")) m.type = DIRTYPE;
        if (m.type == GNUTYPE_SPARSE) {
            std.debug.print("canonicalize-conda: tar: GNU sparse members are not supported\n", .{});
            return error.Unsupported;
        }
        if (m.type == DIRTYPE) m.name = mem.trimEnd(u8, m.name, "/");
        if (prefix.len > 0 and !isGnu(m.type)) m.name = try mem.concat(r.a, u8, &.{ prefix, "/", m.name });
        return .{ .m = m, .prefix = prefix, .chksum = chksum };
    }

    /// _fromtarfile + _proc_member
    fn member(r: *Reader, dircheck: bool) (HdrErr || ReadError || anyerror)!Member {
        var buf: [block]u8 = undefined;
        const n = try r.readFull(&buf);
        if (n == 0) return error.HeaderEnd; // EmptyHeaderError
        if (n != block) return error.HeaderEnd; // TruncatedHeaderError
        const raw = try r.frombuf(&buf, dircheck);
        var m = raw.m;
        switch (m.type) {
            GNUTYPE_LONGNAME, GNUTYPE_LONGLINK => {
                const data = try r.readAlloc(blockUp(try nonNeg(m.size)));
                var nx = r.member(false) catch |err| switch (err) {
                    error.EndOfArchive, error.HeaderEnd, error.InvalidHeader => return error.SubsequentHeader,
                    else => |e| return e,
                };
                if (m.type == GNUTYPE_LONGNAME) nx.name = nts(data) else nx.linkname = nts(data);
                if (nx.type == DIRTYPE and mem.endsWith(u8, nx.name, "/")) nx.name = nx.name[0 .. nx.name.len - 1];
                return nx;
            },
            XHDTYPE, XGLTYPE, SOLARIS_XHDTYPE => {
                const data = try r.readAlloc(blockUp(try nonNeg(m.size)));
                // a malformed record is tarfile's InvalidHeaderError
                const recs = parsePax(r.a, data) catch |err| switch (err) {
                    error.BadTar => return error.InvalidHeader,
                    else => |e| return e,
                };
                for (recs) |p| if (!std.unicode.utf8ValidateSlice(p.key)) {
                    // tarfile cannot write such a keyword back (UnicodeEncodeError)
                    std.debug.print("canonicalize-conda: tar: a pax keyword is not UTF-8\n", .{});
                    return error.Unsupported;
                };
                // a global header updates the archive's set; an extended
                // one applies to a copy, for the next member only
                var set: std.ArrayList(Pax) = .empty;
                if (m.type == XGLTYPE) {
                    for (recs) |p| try putPax(r.a, &r.global, p);
                } else {
                    try set.appendSlice(r.a, r.global.items);
                    for (recs) |p| try putPax(r.a, &set, p);
                }
                for (recs) |p| if (mem.startsWith(u8, p.key, "GNU.sparse.")) {
                    std.debug.print("canonicalize-conda: tar: GNU sparse members are not supported\n", .{});
                    return error.Unsupported;
                };
                const hdr_pos = r.pos;
                var nx = r.member(false) catch |err| switch (err) {
                    error.EndOfArchive, error.HeaderEnd, error.InvalidHeader => return error.SubsequentHeader,
                    else => |e| return e,
                };
                if (m.type != XGLTYPE) {
                    applyPax(&nx, set.items);
                    nx.pax = set.items;
                    if (paxGet(set.items, "size")) |sz| {
                        // the next header's position follows the pax size
                        // (int(), ValueError -> 0; a negative one is
                        // _block's InvalidHeaderError)
                        var off = hdr_pos + block;
                        if (isReg(nx.type) or !isSupported(nx.type)) off += blockUp(try nonNeg(pyInt(sz) orelse 0));
                        r.next_off = off;
                    }
                    r.data_left = if (isReg(nx.type)) try nonNeg(nx.size) else 0;
                }
                return nx;
            },
            else => {
                // _proc_builtin
                var off = r.pos;
                if (isReg(m.type) or !isSupported(m.type)) off += blockUp(try nonNeg(m.size));
                r.next_off = off;
                applyPax(&m, r.global.items);
                // the data read is the size after the global pax set
                // (tarfile's extractfile reads TarInfo.size)
                r.data_left = if (isReg(m.type)) try nonNeg(m.size) else 0;
                m.pax = try r.a.dupe(Pax, r.global.items);
                if (m.type == DIRTYPE) m.name = mem.trimEnd(u8, m.name, "/");
                return m;
            },
        }
    }

    /// The current regular file's data (all of it), for the rewrite.
    pub fn readAllData(r: *Reader) ![]u8 {
        const want = r.data_left;
        const d = try r.readAlloc(want);
        if (d.len != want) {
            std.debug.print("canonicalize-conda: tar: unexpected end of data\n", .{});
            return error.BadTar;
        }
        r.data_left = 0;
        return d;
    }

    /// Up to buf.len bytes of the current regular file's data; 0 at its end.
    pub fn readData(r: *Reader, buf: []u8) !usize {
        if (r.data_left == 0) return 0;
        const k = try r.readFull(buf[0..@intCast(@min(buf.len, r.data_left))]);
        if (k == 0) {
            std.debug.print("canonicalize-conda: tar: unexpected end of data\n", .{});
            return error.BadTar;
        }
        r.data_left -= k;
        return k;
    }
};

/// a size as a byte count: negative is _block's InvalidHeaderError; one
/// that does not fit 64 bits cannot be in the stream (tarfile: "unexpected
/// end of data")
fn nonNeg(n: i128) !u64 {
    if (n < 0) return error.InvalidHeader;
    return std.math.cast(u64, n) orelse {
        std.debug.print("canonicalize-conda: tar: unexpected end of data\n", .{});
        return error.BadTar;
    };
}

/// nts: up to the first NUL
fn nts(s: []const u8) []const u8 {
    return s[0 .. mem.indexOfScalar(u8, s, 0) orelse s.len];
}

/// nti: base-256 (0o200 / 0o377 lead byte) or octal text
fn nti(s: []const u8) error{InvalidHeader}!i128 {
    if (s[0] == 0o200 or s[0] == 0o377) {
        var n: i128 = 0;
        for (s[1..]) |c| n = (n << 8) + c;
        if (s[0] == 0o377) n = -((@as(i128, 1) << @intCast(8 * (s.len - 1))) - n);
        return n;
    }
    const t = nts(s);
    // ascii strict, then int(t.strip() or "0", 8)
    for (t) |c| if (c >= 0x80) return error.InvalidHeader;
    const v = mem.trim(u8, t, " \t\n\r\x0b\x0c\x1c\x1d\x1e\x1f");
    if (v.len == 0) return 0;
    return pyIntBase(v, 8) orelse error.InvalidHeader;
}

/// Python's int(s, base) for s already stripped: optional sign,
/// digits with single '_' between them
fn pyIntBase(s: []const u8, base: u8) ?i128 {
    var i: usize = 0;
    var neg = false;
    if (i < s.len and (s[i] == '+' or s[i] == '-')) {
        neg = s[i] == '-';
        i += 1;
    }
    if (i >= s.len) return null;
    var prev_digit = false;
    // int(x, 8) also takes a 0o prefix (and a '_' right after it)
    if (base == 8 and i + 1 < s.len and s[i] == '0' and (s[i + 1] == 'o' or s[i + 1] == 'O')) {
        i += 2;
        prev_digit = true;
        if (i >= s.len) return null;
    }
    var n: i128 = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '_') {
            if (!prev_digit or i + 1 >= s.len) return null;
            prev_digit = false;
            continue;
        }
        const d = std.fmt.charToDigit(c, base) catch return null;
        n = std.math.mul(i128, n, base) catch return null;
        n = std.math.add(i128, n, d) catch return null;
        prev_digit = true;
    }
    return if (neg) -n else n;
}

/// int() of a pax value (surrounding whitespace allowed), or null
fn pyInt(s: []const u8) ?i128 {
    return pyIntBase(mem.trim(u8, s, " \t\n\r\x0b\x0c"), 10);
}

fn paxGet(set: []const Pax, key: []const u8) ?[]const u8 {
    for (set) |p| if (mem.eql(u8, p.key, key)) return p.value;
    return null;
}

/// dict assignment: replace in place or append
fn putPax(a: Allocator, set: *std.ArrayList(Pax), p: Pax) !void {
    for (set.items) |*q| if (mem.eql(u8, q.key, p.key)) {
        q.value = p.value;
        return;
    };
    try set.append(a, p);
}

/// _proc_pax's record parser: "%d %s=%s\n" records up to a NUL
fn parsePax(a: Allocator, buf: []const u8) ![]Pax {
    var out: std.ArrayList(Pax) = .empty;
    var pos: usize = 0;
    while (pos < buf.len and buf[pos] != 0) {
        // ([0-9]{1,20}) followed by a space
        var e = pos;
        while (e < buf.len and e - pos < 20 and buf[e] >= '0' and buf[e] <= '9') e += 1;
        if (e == pos or e >= buf.len or buf[e] != ' ') return error.BadTar;
        const length = std.fmt.parseInt(u64, buf[pos..e], 10) catch return error.BadTar;
        if (length < 5 or pos + length > buf.len) return error.BadTar;
        const last = pos + length - 1;
        if (last < e + 1) return error.BadTar;
        const kv = buf[e + 1 .. last];
        const eq = mem.indexOfScalar(u8, kv, '=') orelse return error.BadTar;
        if (eq == 0 or buf[last] != '\n') return error.BadTar;
        try out.append(a, .{ .key = kv[0..eq], .value = kv[eq + 1 ..] });
        pos += @intCast(length);
    }
    return out.items;
}

/// _apply_pax_info, for the fields the rewrite keeps (mtime is replaced
/// anyway; atime and ctime are not fields)
fn applyPax(m: *Member, set: []const Pax) void {
    for (set) |p| {
        if (mem.eql(u8, p.key, "path")) {
            m.name = mem.trimEnd(u8, p.value, "/");
        } else if (mem.eql(u8, p.key, "linkpath")) {
            m.linkname = p.value;
        } else if (mem.eql(u8, p.key, "uname")) {
            m.uname = p.value;
        } else if (mem.eql(u8, p.key, "gname")) {
            m.gname = p.value;
        } else if (mem.eql(u8, p.key, "size")) {
            m.size = pyInt(p.value) orelse 0;
        } else if (mem.eql(u8, p.key, "uid")) {
            m.uid = pyInt(p.value) orelse 0;
        } else if (mem.eql(u8, p.key, "gid")) {
            m.gid = pyInt(p.value) orelse 0;
        }
    }
}

// ---- writing

pub const Writer = struct {
    a: Allocator,
    ctx: *anyopaque,
    writeFn: *const fn (ctx: *anyopaque, bytes: []const u8) anyerror!void,
    offset: u64 = 0,

    fn put(w: *Writer, bytes: []const u8) !void {
        try w.writeFn(w.ctx, bytes);
        w.offset += bytes.len;
    }

    /// the header blocks of m (create_pax_header), with mtime `mtime`,
    /// uid/gid 0, no user or group names, and pax mtime/atime/ctime gone
    pub fn header(w: *Writer, m: Member, mtime: u64) !void {
        const a = w.a;
        var pax: std.ArrayList(Pax) = .empty;
        for (m.pax) |p| {
            if (mem.eql(u8, p.key, "mtime") or mem.eql(u8, p.key, "atime") or mem.eql(u8, p.key, "ctime")) continue;
            try pax.append(a, p);
        }
        var name = m.name;
        if (m.type == DIRTYPE and !mem.endsWith(u8, name, "/")) name = try mem.concat(a, u8, &.{ name, "/" });
        const strs = [_]struct { v: []const u8, key: []const u8, len: usize }{
            .{ .v = name, .key = "path", .len = 100 },
            .{ .v = m.linkname, .key = "linkpath", .len = 100 },
            .{ .v = "", .key = "uname", .len = 32 },
            .{ .v = "", .key = "gname", .len = 32 },
        };
        for (strs) |f| {
            if (paxGet(pax.items, f.key) != null) continue;
            if (!isAscii(f.v) or f.v.len > f.len) try pax.append(a, .{ .key = f.key, .value = f.v });
        }
        var uid: i128 = 0;
        var gid: i128 = 0;
        var size: i128 = m.size;
        var mt: i128 = mtime;
        const nums = [_]struct { v: *i128, key: []const u8, digits: u7 }{
            .{ .v = &uid, .key = "uid", .digits = 8 },
            .{ .v = &gid, .key = "gid", .digits = 8 },
            .{ .v = &size, .key = "size", .digits = 12 },
            .{ .v = &mt, .key = "mtime", .digits = 12 },
        };
        for (nums) |f| {
            const lim = @as(i128, 1) << (3 * (f.digits - 1));
            if (f.v.* < 0 or f.v.* >= lim) {
                const s = try std.fmt.allocPrint(a, "{d}", .{f.v.*});
                f.v.* = 0;
                if (paxGet(pax.items, f.key) == null) try pax.append(a, .{ .key = f.key, .value = s });
            }
        }
        if (pax.items.len > 0) {
            const recs = try paxRecords(a, pax.items);
            const h = makeHeader(.{ .name = "././@PaxHeader", .size = recs.len, .type = XHDTYPE });
            try w.put(&h);
            try w.put(recs);
            try w.pad(recs.len);
        }
        if (m.type == CHRTYPE or m.type == BLKTYPE) {
            for ([_]i128{ m.devmajor, m.devminor }) |d| if (d < 0 or d >= 1 << 21) {
                // tarfile: "overflow in number field"
                std.debug.print("canonicalize-conda: tar: a device number does not fit its field\n", .{});
                return error.Unsupported;
            };
        }
        const h = makeHeader(.{
            .name = name,
            .mode = m.mode & 0o7777,
            .uid = uid,
            .gid = gid,
            .size = size,
            .mtime = mt,
            .type = m.type,
            .linkname = m.linkname,
            .dev = if (m.type == CHRTYPE or m.type == BLKTYPE) .{ m.devmajor, m.devminor } else null,
        });
        try w.put(&h);
    }

    pub fn data(w: *Writer, bytes: []const u8) !void {
        try w.put(bytes);
    }

    /// NULs up to the next block after n data bytes
    pub fn pad(w: *Writer, n: u64) !void {
        const r: usize = @intCast(n % block);
        if (r > 0) try w.put(zeros[0 .. block - r]);
    }

    /// close(): two zero blocks, then zeros up to a record
    pub fn finish(w: *Writer) !void {
        try w.put(zeros[0 .. 2 * block]);
        const r: usize = @intCast(w.offset % record);
        if (r > 0) {
            var left = record - r;
            while (left > 0) {
                const k = @min(left, zeros.len);
                try w.put(zeros[0..k]);
                left -= k;
            }
        }
    }
};

const zeros: [2 * block]u8 = @splat(0);

fn isAscii(s: []const u8) bool {
    for (s) |c| if (c >= 0x80) return false;
    return true;
}

/// _create_pax_generic_header's records; hdrcharset=BINARY first when a
/// value is not valid UTF-8 (tarfile's surrogateescape strings)
fn paxRecords(a: Allocator, pax: []const Pax) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var binary = false;
    for (pax) |p| binary = binary or !std.unicode.utf8ValidateSlice(p.value);
    if (binary) try out.appendSlice(a, "21 hdrcharset=BINARY\n");
    for (pax) |p| {
        const l = p.key.len + p.value.len + 3;
        var n: usize = 0;
        var q: usize = 0;
        while (true) {
            n = l + decLen(q);
            if (n == q) break;
            q = n;
        }
        try out.print(a, "{d} {s}={s}\n", .{ q, p.key, p.value });
    }
    return out.items;
}

fn decLen(n: usize) usize {
    var k: usize = 1;
    var v = n;
    while (v >= 10) : (v /= 10) k += 1;
    return k;
}

const Hdr = struct {
    name: []const u8,
    mode: i128 = 0,
    uid: i128 = 0,
    gid: i128 = 0,
    size: i128 = 0,
    mtime: i128 = 0,
    type: u8,
    linkname: []const u8 = "",
    dev: ?[2]i128 = null,
};

/// _create_header(info, USTAR_FORMAT, "ascii", "replace") with the posix
/// magic and empty uname, gname and prefix
fn makeHeader(h: Hdr) [block]u8 {
    var b: [block]u8 = @splat(0);
    stnReplace(b[0..100], h.name);
    itn(b[100..108], h.mode);
    itn(b[108..116], h.uid);
    itn(b[116..124], h.gid);
    itn(b[124..136], h.size);
    itn(b[136..148], h.mtime);
    @memcpy(b[148..156], "        ");
    b[156] = h.type;
    stnReplace(b[157..257], h.linkname);
    @memcpy(b[257..265], "ustar\x0000");
    if (h.dev) |d| {
        itn(b[329..337], d[0]);
        itn(b[337..345], d[1]);
    }
    // (header() checked that the device numbers fit)
    var sum: u32 = 0;
    for (b) |c| sum += c;
    _ = std.fmt.bufPrint(b[148..155], "{o:0>6}\x00", .{sum}) catch unreachable;
    return b;
}

/// itn for values that fit (the caller moved the others to pax): octal,
/// digits-1 wide, NUL
fn itn(field: []u8, v: i128) void {
    const w = field.len - 1;
    var x: u128 = @intCast(v);
    var i = w;
    while (i > 0) {
        i -= 1;
        field[i] = '0' + @as(u8, @intCast(x & 7));
        x >>= 3;
    }
    field[w] = 0;
}

/// stn(s.encode("ascii", "replace")): every non-ASCII code point (or
/// undecodable byte, a surrogate in tarfile's string) is one '?'
fn stnReplace(field: []u8, s: []const u8) void {
    var i: usize = 0;
    var o: usize = 0;
    while (i < s.len and o < field.len) {
        if (s[i] < 0x80) {
            field[o] = s[i];
            i += 1;
        } else {
            const n = std.unicode.utf8ByteSequenceLength(s[i]) catch 1;
            const ok = i + n <= s.len and (std.unicode.utf8Decode(s[i..][0..n]) catch null) != null;
            field[o] = '?';
            i += if (ok) n else 1;
        }
        o += 1;
    }
}

const testing = std.testing;

test "pax record length" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    // tarfile: "%d %s=%s\n" with the length counting itself
    try testing.expectEqualStrings("11 path=ab\n", try paxRecords(arena.allocator(), &.{.{ .key = "path", .value = "ab" }}));
    const long: [90]u8 = @splat('x');
    try testing.expectEqualStrings("99 path=" ++ long ++ "\n", try paxRecords(arena.allocator(), &.{.{ .key = "path", .value = &long }}));
}

test nti {
    try testing.expectEqual(@as(i128, 0o644), try nti("0000644\x00"));
    try testing.expectEqual(@as(i128, 0), try nti("\x00\x00\x00\x00\x00\x00\x00\x00"));
    try testing.expectEqual(@as(i128, 7), try nti("  7 \x00   "));
    try testing.expectEqual(@as(i128, 258), try nti("\x80\x00\x00\x00\x00\x00\x01\x02"));
    try testing.expectError(error.InvalidHeader, nti("00009\x00\x00\x00"));
}
