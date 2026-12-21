//! cmp: compare two files byte by byte (POSIX.1-2024 cmp, GNU's extensions).
//! `cmp [-b|-c] [-l|-s] [-i SKIP[:SKIP2]] [-n LIMIT] FILE1 [FILE2 [SKIP1 [SKIP2]]]`;
//! a file `-` is stdin, and so is a missing FILE2. Exit status 0: the
//! compared bytes are the same, 1: they differ (or one file ends first),
//! 2: trouble (a file that cannot be read, a bad command line).
//!
//! Output: the first difference as `FILE1 FILE2 differ: byte N, line M` on
//! stdout; with -l (--verbose) every differing byte as `N OCT1 OCT2` (N
//! padded to the width of the largest possible offset, the octal values to
//! 3 columns); with -b (-c, --print-bytes, --print-chars) the bytes too,
//! as GNU shows them (`^A`, `M-^@`); with -s (--quiet, --silent) nothing.
//! When one file is a prefix of the other, `cmp: EOF on FILE ...` goes to
//! stderr and the status is 1. -i skips bytes at the start of the files,
//! -n compares at most LIMIT bytes. A SKIP1 or SKIP2 operand and -i give the
//! larger of the two values (GNU's rule). A number is as strtol with base 0 reads
//! it (decimal, 0x hex, 0 octal) with the suffixes k K M G T P E Z Y (powers
//! of 1024), each also as kB, MB, ... (powers of 1000) or KiB, ...; a number
//! too large for 63 bits counts as the largest. --help and -v/--version
//! print a line each. GNU's message says `char` where POSIX says `byte`;
//! this applet says `byte` (POSIX.1-2024) in every message.
//!
//! The offset width of -l follows GNU: the digits of the smallest of the
//! limit and of the sizes of the regular files named (less their skips);
//! stdin counts as no regular file.
//! With both operands `-` the files are one stream: status 0 (as GNU, skips
//! or not). The same file named twice with equal skips is equal unread.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const chunk = 65536;
const unlimited = std.math.maxInt(i64);

const longs = [_]opts.Long{
    .{ .name = "print-bytes", .short = 'b' },
    .{ .name = "print-chars", .short = 'b' },
    .{ .name = "ignore-initial", .arg = true, .short = 'i' },
    .{ .name = "verbose", .short = 'l' },
    .{ .name = "bytes", .arg = true, .short = 'n' },
    .{ .name = "quiet", .short = 's' },
    .{ .name = "silent", .short = 's' },
    .{ .name = "help" },
    .{ .name = "version", .short = 'v' },
};

/// A count as GNU's option parser reads it, or null when it is not one.
/// Values beyond 63 bits are the largest value (GNU's overflow rule).
pub fn parseCount(text: []const u8) ?u64 {
    var i: usize = 0;
    while (i < text.len and std.mem.indexOfScalar(u8, " \t\n\x0b\x0c\r", text[i]) != null) i += 1;
    var neg = false;
    if (i < text.len and (text[i] == '+' or text[i] == '-')) {
        neg = text[i] == '-';
        i += 1;
    }
    var base: u64 = 10;
    if (i + 2 < text.len and text[i] == '0' and (text[i + 1] == 'x' or text[i + 1] == 'X') and std.ascii.isHex(text[i + 2])) {
        base = 16;
        i += 2;
    } else if (i < text.len and text[i] == '0') {
        base = 8;
    }
    const start = i;
    var v: u64 = 0;
    while (i < text.len) : (i += 1) {
        const d: u64 = switch (text[i]) {
            '0'...'9' => text[i] - '0',
            'a'...'f' => text[i] - 'a' + 10,
            'A'...'F' => text[i] - 'A' + 10,
            else => break,
        };
        if (d >= base) break;
        v = std.math.add(u64, std.math.mul(u64, v, base) catch unlimited, d) catch unlimited;
        if (v > unlimited) v = unlimited;
    }
    if (i == start) return null;
    const suffix = text[i..];
    if (suffix.len != 0) {
        const power: u64 = switch (suffix[0]) {
            'k', 'K' => 1,
            'm', 'M' => 2,
            'G' => 3,
            'T' => 4,
            'P' => 5,
            'E' => 6,
            'Z' => 7,
            'Y' => 8,
            else => return null,
        };
        const rest = suffix[1..];
        var unit: u64 = 1024;
        if (std.mem.eql(u8, rest, "B")) {
            unit = 1000;
        } else if (!(rest.len == 0 or std.mem.eql(u8, rest, "iB"))) return null;
        var p: u64 = 0;
        while (p < power) : (p += 1) v = std.math.mul(u64, v, unit) catch unlimited;
        if (v > unlimited) v = unlimited;
    }
    if (neg and v != 0) return null;
    return v;
}

/// How GNU shows a byte: ^A for controls, ^? for 127, M- before one with
/// the high bit.
fn showByte(c: u8, buf: *[8]u8) []const u8 {
    var n: usize = 0;
    var d = c;
    if (d >= 128) {
        buf[0] = 'M';
        buf[1] = '-';
        n = 2;
        d -= 128;
    }
    if (d < 32) {
        buf[n] = '^';
        buf[n + 1] = d + 64;
        n += 2;
    } else if (d == 127) {
        buf[n] = '^';
        buf[n + 1] = '?';
        n += 2;
    } else {
        buf[n] = d;
        n += 1;
    }
    return buf[0..n];
}

fn digits(n: u64) usize {
    var k: usize = 1;
    var v = n;
    while (v >= 10) : (v /= 10) k += 1;
    return k;
}

const Source = struct {
    name: []const u8,
    reader: *Io.Reader,
    /// Where a read error's reason is kept, for a file.
    file_reader: ?*Io.File.Reader = null,
    file: ?Io.File = null,
    /// The size of a regular file.
    size: ?u64 = null,
    /// What names the file itself (inode, size, times) and whether it is a directory.
    stat: ?Io.File.Stat = null,
};

fn badUsage(ctx: *applet.Ctx, comptime fmt: []const u8, args: anytype) u8 {
    ctx.warn(fmt, args);
    ctx.warn("Try 'cmp --help' for more information.", .{});
    return 2;
}

/// A file, or stdin for `-`; a message (unless `quiet`) and null when it
/// cannot be opened. A directory is returned too (`stat.kind`): whether
/// it is an error is up to the caller, after the same-file test.
fn open(ctx: *applet.Ctx, name: []const u8, quiet: bool) !?Source {
    if (std.mem.eql(u8, name, "-")) return .{ .name = name, .reader = ctx.in };
    const file = ctx.cwd.openFile(ctx.io, ctx.operand(name), .{}) catch |err| {
        if (!quiet) ctx.warn("{s}: {s}", .{ name, applet.errText(err) });
        return null;
    };
    var src: Source = .{ .name = name, .reader = undefined, .file = file };
    if (file.stat(ctx.io)) |st| {
        src.stat = st;
        if (st.kind == .file) src.size = st.size;
    } else |_| {}
    const fr = try ctx.arena.create(Io.File.Reader);
    fr.* = file.readerStreaming(ctx.io, try ctx.arena.alloc(u8, chunk));
    src.file_reader = fr;
    src.reader = &fr.interface;
    return src;
}

fn readFailed(ctx: *applet.Ctx, s: Source) u8 {
    const why = if (s.file_reader) |fr| (fr.err orelse error.InputOutput) else error.InputOutput;
    ctx.warn("{s}: {s}", .{ s.name, applet.errText(why) });
    return 2;
}

/// Discards `n` bytes; the stream ending early is not an error here.
fn skip(r: *Io.Reader, n: u64) !void {
    var left = n;
    while (left > 0) {
        const step: usize = @intCast(@min(left, 1 << 30));
        const got = try r.discardShort(step);
        if (got < step) return;
        left -= got;
    }
}

fn printPadded(w: *Io.Writer, n: u64, width: usize) !void {
    const d = digits(n);
    if (width > d) try w.splatByteAll(' ', width - d);
    try w.print("{d}", .{n});
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "bci:ln:sv", .longs = &longs, .permute = true };
    var print_bytes = false;
    var list = false;
    var silent = false;
    var limit: u64 = unlimited;
    var skip1: u64 = 0;
    var skip2: u64 = 0;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'b', 'c' => print_bytes = true,
        'l' => list = true,
        's' => silent = true,
        'v' => {
            try ctx.out.writeAll("cmp (rzig applets)\n");
            return 0;
        },
        0 => {
            try ctx.out.writeAll("Usage: cmp [OPTION]... FILE1 [FILE2 [SKIP1 [SKIP2]]]\nCompare two files byte by byte.\n" ++
                "  -b, --print-bytes  print differing bytes\n" ++
                "  -i, --ignore-initial=SKIP[:SKIP2]  skip the first bytes of the files\n" ++
                "  -l, --verbose  output byte numbers and differing byte values\n" ++
                "  -n, --bytes=LIMIT  compare at most LIMIT bytes\n" ++
                "  -s, --quiet, --silent  suppress all normal output\n" ++
                "  -v, --version  output version information and exit\n");
            return 0;
        },
        'n' => limit = parseCount(o.arg.?) orelse return badUsage(ctx, "invalid --bytes value '{s}'", .{o.arg.?}),
        'i' => {
            const v = o.arg.?;
            const bad = "invalid --ignore-initial value '{s}'";
            if (std.mem.indexOfScalar(u8, v, ':')) |c| {
                skip1 = parseCount(v[0..c]) orelse return badUsage(ctx, bad, .{v});
                skip2 = parseCount(v[c + 1 ..]) orelse return badUsage(ctx, bad, .{v});
            } else {
                skip1 = parseCount(v) orelse return badUsage(ctx, bad, .{v});
                skip2 = skip1;
            }
        },
        else => unreachable,
    };
    const operands = p.rest();
    if (list and silent) return badUsage(ctx, "options -l and -s are incompatible", .{});
    if (operands.len == 0) return badUsage(ctx, "missing operand after 'cmp'", .{});
    if (operands.len > 4) return badUsage(ctx, "extra operand '{s}'", .{operands[4]});
    const name1 = operands[0];
    const name2 = if (operands.len > 1) operands[1] else "-";
    if (operands.len > 2) skip1 = @max(skip1, parseCount(operands[2]) orelse return badUsage(ctx, "invalid --ignore-initial value '{s}'", .{operands[2]}));
    if (operands.len > 3) skip2 = @max(skip2, parseCount(operands[3]) orelse return badUsage(ctx, "invalid --ignore-initial value '{s}'", .{operands[3]}));

    var a: Source = undefined;
    var b: Source = undefined;
    if (std.mem.eql(u8, name1, "-") and std.mem.eql(u8, name2, "-")) {
        // GNU: the two operands are one file descriptor, so they are the
        // same whatever the skips (found by experiment); stdin is not read
        return 0;
    } else {
        a = (try open(ctx, name1, silent)) orelse return 2;
        b = (try open(ctx, name2, silent)) orelse {
            if (a.file) |f| f.close(ctx.io);
            return 2;
        };
    }
    defer {
        if (a.file) |f| f.close(ctx.io);
        if (b.file) |f| f.close(ctx.io);
    }
    // the same file twice with the same skips is equal without reading
    // (GNU does so for directories too); both `-` are the same stream
    if (a.stat != null and b.stat != null and skip1 == skip2) {
        const x = a.stat.?;
        const y = b.stat.?;
        if (x.inode != 0 and x.inode == y.inode and x.kind == y.kind and x.size == y.size and
            x.mtime.nanoseconds == y.mtime.nanoseconds and x.ctime.nanoseconds == y.ctime.nanoseconds) return 0;
    }
    inline for (.{ a, b }) |s| if (s.stat) |st| if (st.kind == .directory) {
        // opened (a directory can be on unix) but not readable: GNU
        // reports it even under -s
        ctx.warn("{s}: {s}", .{ s.name, applet.errText(error.IsDir) });
        return 2;
    };

    skip(a.reader, skip1) catch return readFailed(ctx, a);
    skip(b.reader, skip2) catch return readFailed(ctx, b);

    // the widest offset -l can print
    var width: usize = 1;
    if (list) {
        var most: u64 = limit;
        if (a.size) |s| most = @min(most, s -| skip1);
        if (b.size) |s| most = @min(most, s -| skip2);
        width = digits(most);
    }

    const abuf = try ctx.arena.alloc(u8, chunk);
    const bbuf = try ctx.arena.alloc(u8, chunk);
    var pos: u64 = 0; // bytes compared
    var newlines: u64 = 0; // in the compared part of FILE1
    var differ = false;
    while (pos < limit) {
        const want: usize = @intCast(@min(limit - pos, chunk));
        const la = a.reader.readSliceShort(abuf[0..want]) catch return readFailed(ctx, a);
        const lb = b.reader.readSliceShort(bbuf[0..want]) catch return readFailed(ctx, b);
        const m = @min(la, lb);
        var i: usize = 0;
        while (i < m) : (i += 1) {
            if (abuf[i] == bbuf[i]) continue;
            differ = true;
            if (silent) return 1;
            const at = pos + i + 1;
            var sa: [8]u8 = undefined;
            var sb: [8]u8 = undefined;
            if (list) {
                try printPadded(ctx.out, at, width);
                if (print_bytes) {
                    // GNU pads the first shown byte to 4 columns
                    const ta = showByte(abuf[i], &sa);
                    try ctx.out.print(" {o:>3} {s}", .{ abuf[i], ta });
                    try ctx.out.splatByteAll(' ', 4 -| ta.len);
                    try ctx.out.print(" {o:>3} {s}\n", .{ bbuf[i], showByte(bbuf[i], &sb) });
                } else try ctx.out.print(" {o:>3} {o:>3}\n", .{ abuf[i], bbuf[i] });
                continue;
            }
            const line = newlines + std.mem.countScalar(u8, abuf[0..i], '\n') + 1;
            try ctx.out.print("{s} {s} differ: byte {d}, line {d}", .{ a.name, b.name, at, line });
            if (print_bytes) try ctx.out.print(" is {o:>3} {s} {o:>3} {s}", .{ abuf[i], showByte(abuf[i], &sa), bbuf[i], showByte(bbuf[i], &sb) });
            try ctx.out.writeByte('\n');
            return 1;
        }
        newlines += std.mem.countScalar(u8, abuf[0..m], '\n');
        pos += m;
        if (la != lb) {
            if (!silent) {
                const short = if (la < lb) a else b;
                if (pos == 0) {
                    ctx.warn("EOF on '{s}' which is empty", .{short.name});
                } else if (list) {
                    ctx.warn("EOF on '{s}' after byte {d}", .{ short.name, pos });
                } else ctx.warn("EOF on '{s}' after byte {d}, line {d}", .{ short.name, pos, newlines });
            }
            return 1;
        }
        if (la < want) break;
    }
    return @intFromBool(differ);
}

test "parseCount" {
    const t = std.testing;
    try t.expectEqual(@as(?u64, 0), parseCount("0"));
    try t.expectEqual(@as(?u64, 12), parseCount("12"));
    try t.expectEqual(@as(?u64, 8), parseCount("010"));
    try t.expectEqual(@as(?u64, 16), parseCount("0x10"));
    try t.expectEqual(@as(?u64, 1024), parseCount("1k"));
    try t.expectEqual(@as(?u64, 1000), parseCount("1kB"));
    try t.expectEqual(@as(?u64, 1048576), parseCount("1M"));
    try t.expectEqual(@as(?u64, 1000000), parseCount("1MB"));
    try t.expectEqual(@as(?u64, 2048), parseCount("2KiB"));
    try t.expectEqual(@as(?u64, 3), parseCount(" +3"));
    try t.expectEqual(@as(?u64, 0), parseCount("-0"));
    try t.expectEqual(@as(?u64, unlimited), parseCount("99999999999999999999999"));
    try t.expectEqual(@as(?u64, unlimited), parseCount("1Y"));
    try t.expectEqual(@as(?u64, null), parseCount(""));
    try t.expectEqual(@as(?u64, null), parseCount("-1"));
    try t.expectEqual(@as(?u64, null), parseCount("1b"));
    try t.expectEqual(@as(?u64, null), parseCount("0x"));
    try t.expectEqual(@as(?u64, null), parseCount("3x"));
    try t.expectEqual(@as(?u64, null), parseCount("08"));
}

test "showByte" {
    var buf: [8]u8 = undefined;
    try std.testing.expectEqualStrings("^A", showByte(1, &buf));
    try std.testing.expectEqualStrings("^?", showByte(127, &buf));
    try std.testing.expectEqualStrings("M-^@", showByte(128, &buf));
    try std.testing.expectEqualStrings("M-^?", showByte(255, &buf));
    try std.testing.expectEqualStrings("M-A", showByte(0xc1, &buf));
    try std.testing.expectEqualStrings(" ", showByte(' ', &buf));
}

test "cmp's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/cmp.cases"), &run);
}
