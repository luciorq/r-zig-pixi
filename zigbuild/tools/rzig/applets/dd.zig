//! dd: copy a file, converting and formatting as asked (POSIX dd, with the
//! GNU operands that scripts use). Operands, in any order:
//!
//!     if=FILE      read FILE, not standard input
//!     of=FILE      write FILE, not standard output
//!     ibs=N obs=N  read and write blocks of N bytes (default 512)
//!     bs=N         both at once (blocks are then copied as they are)
//!     count=N      copy only N input blocks (reads, a short one included)
//!     skip=N       skip N input blocks first (also iseek=N)
//!     seek=N       skip N output blocks first (also oseek=N); unless
//!                  conv=notrunc the file is cut off there before writing
//!     conv=LIST    comma-separated: notrunc, sync (pad each short input
//!                  block with NULs to ibs), noerror (go on after a read
//!                  error), fsync, fdatasync (sync the file at the end),
//!                  excl (fail when the output exists), nocreat (fail when it
//!                  does not), lcase, ucase (not both), swab (swap each pair of bytes of
//!                  the stream: an odd byte at the end of a block pairs with the
//!                  first of the next, and the last odd byte stays as it is)
//!     iflag=LIST   fullblock (always so here: a block is read until it is
//!                  full or the input ends), count_bytes (count= is bytes),
//!                  skip_bytes (skip= is bytes); noatime, nocache, noctty,
//!                  nonblock, direct, binary, text, sync, dsync are accepted
//!                  and change nothing
//!     oflag=LIST   seek_bytes (seek= is bytes), append, and the accepted
//!                  ones as for iflag; sync and dsync flush the file at the end
//!     status=LEVEL none (no report), noxfer (the record counts only),
//!                  progress (as the default: no running report here)
//!
//! N is digits and a suffix, or several such joined by `x` and multiplied:
//! c (1), w (2), b (512), K or k or KiB (1024), KB (1000), M MiB, MB, G GiB
//! GB, T P E (the same series); `bs=0` is an error, `count=0` copies
//! nothing. The report goes to standard error: `N+M records in`, `N+M
//! records out` (whole blocks, then a short last one) and a line of bytes,
//! seconds and rate, unless status=none. Blocks are always read to the full
//! (GNU reads what a pipe gives: `N+M` counts differ there, the bytes do
//! not). Not here, exit status 2: conv=block, unblock, ascii, ebcdic, ibm,
//! sparse, cbs=, the other flags, and the options --help and --version. A
//! file that cannot be opened, read or written is a message and status 1.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `if=prog` and `of=prog`
//!   are `prog.exe` when nothing is called `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");

const Conv = struct {
    notrunc: bool = false,
    sync: bool = false,
    noerror: bool = false,
    fsync: bool = false,
    fdatasync: bool = false,
    excl: bool = false,
    nocreat: bool = false,
    lcase: bool = false,
    ucase: bool = false,
    swab: bool = false,
};

const Status = enum { default, none, noxfer, progress };

/// A number with suffixes, or `AxB` products of them; null when it is not one.
fn parseSize(text: []const u8) ?u64 {
    var total: u64 = 1;
    var it = std.mem.splitScalar(u8, text, 'x');
    var any = false;
    while (it.next()) |part| {
        any = true;
        total = std.math.mul(u64, total, parseFactor(part) orelse return null) catch return null;
    }
    return if (any) total else null;
}

fn parseFactor(part: []const u8) ?u64 {
    var i: usize = 0;
    while (i < part.len and part[i] >= '0' and part[i] <= '9') i += 1;
    if (i == 0) return null;
    var n = std.fmt.parseInt(u64, part[0..i], 10) catch return null;
    const s = part[i..];
    if (s.len == 0) return n;
    var mult: u64 = 1;
    if (std.mem.eql(u8, s, "c")) {
        mult = 1;
    } else if (std.mem.eql(u8, s, "w")) {
        mult = 2;
    } else if (std.mem.eql(u8, s, "b")) {
        mult = 512;
    } else {
        const power = std.mem.indexOfScalar(u8, "KMGTPEZY", std.ascii.toUpper(s[0])) orelse return null;
        if (s[0] != std.ascii.toUpper(s[0]) and s[0] != 'k') return null;
        var base: u64 = 1024;
        const rest = s[1..];
        if (rest.len == 0 or std.mem.eql(u8, rest, "iB")) {} else if (std.mem.eql(u8, rest, "B")) {
            base = 1000;
        } else return null;
        var k: usize = 0;
        while (k <= power) : (k += 1) mult = std.math.mul(u64, mult, base) catch return null;
    }
    n = std.math.mul(u64, n, mult) catch return null;
    return n;
}

/// `n` bytes as 8.2 kB or 8.0 KiB: one decimal below 10, none above; the plain
/// number below 1000 (or 1024).
fn scaled(buf: []u8, n: u64, base: u64, units: []const []const u8) []const u8 {
    var v: f64 = @floatFromInt(n);
    var k: usize = 0;
    const b: f64 = @floatFromInt(base);
    while (v >= b and k + 1 < units.len) : (k += 1) v /= b;
    if (k == 0) return std.fmt.bufPrint(buf, "{d} B", .{n}) catch unreachable;
    if (v < 10) return std.fmt.bufPrint(buf, "{d:.1} {s}", .{ v, units[k] }) catch unreachable;
    return std.fmt.bufPrint(buf, "{d:.0} {s}", .{ v, units[k] }) catch unreachable;
}

const si_units = [_][]const u8{ "B", "kB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB" };
const iec_units = [_][]const u8{ "B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB", "ZiB", "YiB" };

fn report(ctx: *applet.Ctx, st: Status, in_full: u64, in_part: u64, out_full: u64, out_part: u64, bytes: u64, ns: i96) void {
    if (st == .none) return;
    const w = ctx.err;
    w.print("{d}+{d} records in\n{d}+{d} records out\n", .{ in_full, in_part, out_full, out_part }) catch return;
    if (st == .noxfer) return;
    var b1: [48]u8 = undefined;
    var b2: [48]u8 = undefined;
    var b3: [48]u8 = undefined;
    const secs: f64 = @as(f64, @floatFromInt(ns)) / 1e9;
    if (bytes >= 1000) {
        w.print("{d} bytes ({s}, {s}) copied, ", .{ bytes, scaled(&b1, bytes, 1000, &si_units), scaled(&b2, bytes, 1024, &iec_units) }) catch return;
    } else w.print("{d} {s} copied, ", .{ bytes, if (bytes == 1) "byte" else "bytes" }) catch return;
    if (secs > 0) {
        const rate: u64 = @intFromFloat(@as(f64, @floatFromInt(bytes)) / secs);
        w.print("{d:.6} s, {s}/s\n", .{ secs, scaled(&b3, rate, 1000, &si_units) }) catch return;
    } else w.print("{d:.6} s, 0 B/s\n", .{secs}) catch return;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var if_name: ?[]const u8 = null;
    var of_name: ?[]const u8 = null;
    var ibs: u64 = 512;
    var obs: u64 = 512;
    var count: ?u64 = null;
    var skip: u64 = 0;
    var seek: u64 = 0;
    var conv: Conv = .{};
    var count_bytes = false;
    var skip_bytes = false;
    var seek_bytes = false;
    var append = false;
    var out_sync = false;
    var status: Status = .default;
    var bs_given = false;

    for (args) |a| {
        const eq = std.mem.indexOfScalar(u8, a, '=') orelse return ctx.usage("unrecognized operand '{s}'", .{a});
        const key = a[0..eq];
        const val = a[eq + 1 ..];
        if (std.mem.eql(u8, key, "if")) {
            if_name = val;
        } else if (std.mem.eql(u8, key, "of")) {
            of_name = val;
        } else if (std.mem.eql(u8, key, "ibs") or std.mem.eql(u8, key, "obs") or std.mem.eql(u8, key, "bs")) {
            const n = parseSize(val) orelse return ctx.fail("invalid number: '{s}'", .{val});
            if (n == 0) return ctx.fail("invalid number: '{s}'", .{val});
            if (key[0] == 'b') {
                ibs = n;
                obs = n;
                bs_given = true;
            } else if (key[0] == 'i') {
                if (!bs_given) ibs = n;
            } else if (!bs_given) obs = n;
        } else if (std.mem.eql(u8, key, "count")) {
            count = parseSize(val) orelse return ctx.fail("invalid number: '{s}'", .{val});
        } else if (std.mem.eql(u8, key, "skip") or std.mem.eql(u8, key, "iseek")) {
            skip = parseSize(val) orelse return ctx.fail("invalid number: '{s}'", .{val});
        } else if (std.mem.eql(u8, key, "seek") or std.mem.eql(u8, key, "oseek")) {
            seek = parseSize(val) orelse return ctx.fail("invalid number: '{s}'", .{val});
        } else if (std.mem.eql(u8, key, "status")) {
            status = std.meta.stringToEnum(Status, val) orelse return ctx.fail("status={s} not recognized", .{val});
        } else if (std.mem.eql(u8, key, "conv")) {
            var it = std.mem.splitScalar(u8, val, ',');
            while (it.next()) |c| {
                if (c.len == 0) return ctx.fail("invalid conversion: ''", .{});
                inline for (comptime std.meta.fieldNames(Conv)) |name| {
                    if (std.mem.eql(u8, c, name)) {
                        @field(conv, name) = true;
                        break;
                    }
                } else {
                    const known = [_][]const u8{ "block", "unblock", "ascii", "ebcdic", "ibm", "sparse" };
                    for (known) |k| if (std.mem.eql(u8, c, k)) return ctx.usage("conv={s} is not supported", .{c});
                    return ctx.fail("unrecognized conv={s}", .{c});
                }
            }
        } else if (std.mem.eql(u8, key, "iflag") or std.mem.eql(u8, key, "oflag")) {
            const is_in = key[0] == 'i';
            var it = std.mem.splitScalar(u8, val, ',');
            while (it.next()) |f| {
                if (f.len == 0) continue;
                if (std.mem.eql(u8, f, "fullblock")) {
                    if (!is_in) return ctx.usage("oflag={s} is not supported", .{f});
                } else if (std.mem.eql(u8, f, "count_bytes") and is_in) {
                    count_bytes = true;
                } else if (std.mem.eql(u8, f, "skip_bytes") and is_in) {
                    skip_bytes = true;
                } else if (std.mem.eql(u8, f, "seek_bytes") and !is_in) {
                    seek_bytes = true;
                } else if (std.mem.eql(u8, f, "append") and !is_in) {
                    append = true;
                } else if ((std.mem.eql(u8, f, "sync") or std.mem.eql(u8, f, "dsync")) and !is_in) {
                    out_sync = true;
                } else {
                    const hints = [_][]const u8{ "noatime", "nocache", "noctty", "nonblock", "direct", "binary", "text", "sync", "dsync" };
                    var ok = false;
                    for (hints) |h| if (std.mem.eql(u8, f, h)) {
                        ok = true;
                    };
                    if (!ok) return ctx.usage("{s}={s} is not supported", .{ key, f });
                }
            }
        } else {
            return ctx.usage("unrecognized operand '{s}'", .{a});
        }
    }

    if (conv.lcase and conv.ucase) return ctx.fail("conv=lcase and conv=ucase are mutually exclusive", .{});
    const io = ctx.io;
    const arena = ctx.arena;
    const t0 = Io.Timestamp.now(io, .awake);

    // input
    var in_buf: [4096]u8 = undefined;
    var in_file: ?Io.File = null;
    var in_reader: Io.File.Reader = undefined;
    var src: *Io.Reader = ctx.in;
    if (if_name) |n| {
        const f = ctx.cwd.openFile(io, ctx.operand(n), .{}) catch |err| return ctx.fail("failed to open '{s}': {s}", .{ n, applet.errText(err) });
        in_file = f;
        in_reader = f.reader(io, &in_buf);
        src = &in_reader.interface;
    }
    defer if (in_file) |f| f.close(io);

    // output
    var out_buf: [65536]u8 = undefined;
    var out_file: ?Io.File = null;
    var out_writer: Io.File.Writer = undefined;
    var dst: *Io.Writer = ctx.out;
    const seek_off = std.math.mul(u64, seek, if (seek_bytes) 1 else obs) catch return ctx.fail("invalid number: seek too large", .{});
    if (of_name) |n| {
        const f = (if (conv.nocreat)
            ctx.cwd.openFile(io, ctx.operand(n), .{ .mode = .write_only })
        else
            ctx.cwd.createFile(io, ctx.operand(n), .{ .truncate = false, .exclusive = conv.excl })) catch |err| return ctx.fail("failed to open '{s}': {s}", .{ n, applet.errText(err) });
        out_file = f;
        // with oflag=append too: the file is cut before the appending, unless conv=notrunc
        if (!conv.notrunc) f.setLength(io, seek_off) catch {};
        out_writer = f.writer(io, &out_buf);
        if (append) {
            const len = f.length(io) catch 0;
            out_writer.seekTo(len) catch {};
        } else if (seek_off > 0) {
            out_writer.seekTo(seek_off) catch |err| return ctx.fail("cannot seek in '{s}': {s}", .{ n, applet.errText(err) });
        }
        dst = &out_writer.interface;
    } else if (seek_off > 0) return ctx.fail("cannot seek in standard output", .{});
    defer if (out_file) |f| f.close(io);

    // skip
    const skip_n = std.math.mul(u64, skip, if (skip_bytes) 1 else ibs) catch return ctx.fail("invalid number: skip too large", .{});
    if (skip_n > 0) {
        if (in_file != null) {
            in_reader.seekTo(skip_n) catch |err| return ctx.fail("cannot skip in '{s}': {s}", .{ if_name.?, applet.errText(err) });
        } else {
            src.discardAll64(skip_n) catch |err| switch (err) {
                error.EndOfStream => {},
                else => return ctx.fail("error reading standard input", .{}),
            };
        }
    }

    const ibs_n = std.math.cast(usize, ibs) orelse return ctx.fail("memory exhausted", .{});
    const obs_n = std.math.cast(usize, obs) orelse return ctx.fail("memory exhausted", .{});
    const blk = arena.alloc(u8, ibs_n) catch return ctx.fail("memory exhausted", .{});
    const obuf = arena.alloc(u8, obs_n) catch return ctx.fail("memory exhausted", .{});
    var ofill: usize = 0;
    const swbuf = arena.alloc(u8, ibs_n + 1) catch return ctx.fail("memory exhausted", .{});
    var held: ?u8 = null;

    var in_full: u64 = 0;
    var in_part: u64 = 0;
    var out_full: u64 = 0;
    var out_part: u64 = 0;
    var bytes: u64 = 0;
    var reads: u64 = 0;
    var budget: u64 = if (count_bytes) (count orelse std.math.maxInt(u64)) else 0;
    var rc: u8 = 0;
    var errors_in_row: u32 = 0;

    copy: while (true) {
        var want: usize = ibs_n;
        if (count_bytes) {
            if (budget == 0) break;
            want = @intCast(@min(budget, ibs));
        } else if (count) |c| {
            if (reads >= c) break;
        }
        reads += 1;
        const n = src.readSliceShort(blk[0..want]) catch {
            const msg = if (in_file != null and in_reader.err != null) applet.errText(in_reader.err.?) else "Input/output error";
            _ = ctx.fail("error reading '{s}': {s}", .{ if_name orelse "standard input", msg });
            rc = 1;
            if (!conv.noerror) break :copy;
            errors_in_row += 1;
            if (errors_in_row > 1000) break :copy;
            // go on with the next block; a block that could not be read is nothing (zeros with sync)
            if (in_file != null) {
                in_reader.err = null;
                if (in_reader.mode == .failure) in_reader.mode = .streaming;
                in_reader.seekBy(@intCast(@min(ibs, std.math.maxInt(i64)))) catch break :copy;
            }
            if (conv.sync) {
                @memset(blk, 0);
                in_part += 1;
                try emit(ctx, dst, obuf, &ofill, blk[0..ibs_n], &out_full, &bytes, obs_n);
            }
            continue :copy;
        };
        errors_in_row = 0;
        if (n == 0) break;
        if (count_bytes) budget -= n;
        if (n == ibs_n) in_full += 1 else in_part += 1;
        var data = blk[0..n];
        if (conv.sync and n < ibs_n) {
            @memset(blk[n..], 0);
            data = blk[0..ibs_n];
        }
        if (conv.ucase) for (data) |*c| {
            c.* = std.ascii.toUpper(c.*);
        };
        if (conv.lcase) for (data) |*c| {
            c.* = std.ascii.toLower(c.*);
        };
        if (conv.swab) {
            // the pairs are the stream's, not the block's: an odd last byte waits for the next block
            var total: usize = data.len;
            if (held) |h| {
                @memcpy(swbuf[1..][0..data.len], data);
                swbuf[0] = h;
                total += 1;
                held = null;
            } else @memcpy(swbuf[0..data.len], data);
            var k: usize = 0;
            while (k + 1 < total) : (k += 2) std.mem.swap(u8, &swbuf[k], &swbuf[k + 1]);
            if (total % 2 == 1) {
                held = swbuf[total - 1];
                total -= 1;
            }
            data = swbuf[0..total];
        }
        try emit(ctx, dst, obuf, &ofill, data, &out_full, &bytes, obs_n);
        if (n < want) break; // the input ended inside this block
    }
    // the odd byte swab was holding goes out as it is
    if (held) |h| try emit(ctx, dst, obuf, &ofill, &.{h}, &out_full, &bytes, obs_n);
    if (ofill > 0) {
        try dst.writeAll(obuf[0..ofill]);
        out_part += 1;
        bytes += ofill;
        ofill = 0;
    }
    dst.flush() catch {
        const msg = if (of_name != null and out_writer.err != null) applet.errText(out_writer.err.?) else "write error";
        _ = ctx.fail("error writing '{s}': {s}", .{ of_name orelse "standard output", msg });
        rc = 1;
    };
    if (out_file) |f| {
        if (conv.fsync or out_sync) f.sync(io) catch {};
        if (conv.fdatasync) f.sync(io) catch {};
    }
    const t1 = Io.Timestamp.now(io, .awake);
    report(ctx, status, in_full, in_part, out_full, out_part, bytes, t0.durationTo(t1).nanoseconds);
    return rc;
}

/// Data into the output blocks: whenever `obs` bytes are together they are written.
fn emit(ctx: *applet.Ctx, dst: *Io.Writer, obuf: []u8, ofill: *usize, data: []const u8, out_full: *u64, bytes: *u64, obs: usize) !void {
    _ = ctx;
    var off: usize = 0;
    // a whole block straight from the input when nothing waits
    while (off < data.len) {
        if (ofill.* == 0 and data.len - off >= obs) {
            try dst.writeAll(data[off..][0..obs]);
            off += obs;
            out_full.* += 1;
            bytes.* += obs;
            continue;
        }
        const take = @min(obs - ofill.*, data.len - off);
        @memcpy(obuf[ofill.*..][0..take], data[off..][0..take]);
        ofill.* += take;
        off += take;
        if (ofill.* == obs) {
            try dst.writeAll(obuf[0..obs]);
            out_full.* += 1;
            bytes.* += obs;
            ofill.* = 0;
        }
    }
}

const testing = std.testing;

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    in: Io.Reader,
    out: Io.Writer.Allocating,
    err: Io.Writer.Allocating,
    ctx: applet.Ctx,

    fn init(f: *Fixture, stdin: []const u8) !void {
        f.arena_state = .init(testing.allocator);
        const arena = f.arena_state.allocator();
        f.tmp = testing.tmpDir(.{ .iterate = true });
        f.env = .init(arena);
        f.in = .fixed(stdin);
        f.out = .init(arena);
        f.err = .init(arena);
        f.ctx = .{ .io = testing.io, .arena = arena, .env = &f.env, .name = "dd", .in = &f.in, .out = &f.out.writer, .err = &f.err.writer, .cwd = f.tmp.dir };
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    fn go(f: *Fixture, status: u8, args: []const []const u8) !void {
        f.out.writer.end = 0;
        f.err.writer.end = 0;
        try testing.expectEqual(status, try run(&f.ctx, args));
    }

    fn read(f: *Fixture, path: []const u8) ![]u8 {
        return f.tmp.dir.readFileAlloc(testing.io, path, f.ctx.arena, .unlimited);
    }

    fn put(f: *Fixture, path: []const u8, data: []const u8) !void {
        try f.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }
};

test "sizes" {
    try testing.expectEqual(@as(?u64, 5), parseSize("5"));
    try testing.expectEqual(@as(?u64, 5), parseSize("5c"));
    try testing.expectEqual(@as(?u64, 10), parseSize("5w"));
    try testing.expectEqual(@as(?u64, 512), parseSize("1b"));
    try testing.expectEqual(@as(?u64, 1024), parseSize("1K"));
    try testing.expectEqual(@as(?u64, 1024), parseSize("1k"));
    try testing.expectEqual(@as(?u64, 1024), parseSize("1KiB"));
    try testing.expectEqual(@as(?u64, 1000), parseSize("1KB"));
    try testing.expectEqual(@as(?u64, 1 << 20), parseSize("1M"));
    try testing.expectEqual(@as(?u64, 1000000), parseSize("1MB"));
    try testing.expectEqual(@as(?u64, 2 << 30), parseSize("2G"));
    try testing.expectEqual(@as(?u64, 6), parseSize("2x3"));
    try testing.expectEqual(@as(?u64, 2 * 1024 * 3), parseSize("2Kx3"));
    try testing.expectEqual(@as(?u64, 24), parseSize("2x3x4"));
    try testing.expectEqual(@as(?u64, null), parseSize("1x"));
    try testing.expectEqual(@as(?u64, null), parseSize("x1"));
    try testing.expectEqual(@as(?u64, null), parseSize(""));
    try testing.expectEqual(@as(?u64, null), parseSize("abc"));
    try testing.expectEqual(@as(?u64, null), parseSize("-1"));
    try testing.expectEqual(@as(?u64, null), parseSize("1Q"));
    try testing.expectEqual(@as(?u64, null), parseSize("1KX"));
    try testing.expectEqual(@as(?u64, null), parseSize("99999999999999999999"));
    try testing.expectEqual(@as(?u64, null), parseSize("1Z"));
}

test "blocks, skip, seek, count, truncation" {
    var f: Fixture = undefined;
    try f.init("");
    defer f.deinit();
    try f.put("in", "0123456789abcdefghij");
    try f.go(0, &.{ "if=in", "of=o1" });
    try testing.expectEqualStrings("0123456789abcdefghij", try f.read("o1"));
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "0+1 records in\n0+1 records out\n20 bytes copied, "));
    try f.go(0, &.{ "if=in", "of=o2", "bs=7" });
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "2+1 records in\n2+1 records out\n20 bytes copied, "));
    try f.go(0, &.{ "if=in", "of=o3", "bs=1", "count=3" });
    try testing.expectEqualStrings("012", try f.read("o3"));
    try f.go(0, &.{ "if=in", "of=o4", "bs=4", "count=2", "skip=1" });
    try testing.expectEqualStrings("456789ab", try f.read("o4"));
    try f.go(0, &.{ "if=in", "of=o5", "ibs=4", "obs=8", "count=3" });
    try testing.expectEqualStrings("0123456789ab", try f.read("o5"));
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "3+0 records in\n1+1 records out\n12 bytes copied"));
    // seek: zeros in the gap, truncation after the copy unless notrunc
    try f.go(0, &.{ "if=in", "of=o6", "bs=5", "skip=1", "seek=2" });
    try testing.expectEqualStrings("\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0056789abcdefghij", try f.read("o6"));
    try f.put("o7", "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
    try f.go(0, &.{ "if=in", "of=o7", "bs=10", "count=1" });
    try testing.expectEqualStrings("0123456789", try f.read("o7"));
    try f.put("o8", "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
    try f.go(0, &.{ "if=in", "of=o8", "bs=10", "count=1", "conv=notrunc" });
    try testing.expectEqualStrings("0123456789xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", try f.read("o8"));
    try f.put("o9", "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
    try f.go(0, &.{ "if=in", "of=o9", "bs=5", "seek=2", "count=1" });
    try testing.expectEqualStrings("xxxxxxxxxx01234", try f.read("o9"));
    try f.put("o10", "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
    try f.go(0, &.{ "if=in", "of=o10", "bs=5", "seek=2", "count=1", "conv=notrunc" });
    try testing.expectEqualStrings("xxxxxxxxxx01234xxxxxxxxxxxxxxxxxxxxxxxxx", try f.read("o10"));
    // skip beyond the end: nothing
    try f.go(0, &.{ "if=in", "of=o11", "skip=100", "bs=1" });
    try testing.expectEqualStrings("", try f.read("o11"));
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "0+0 records in\n0+0 records out\n0 bytes copied"));
    try f.go(0, &.{ "if=in", "of=o12", "count=0" });
    try testing.expectEqualStrings("", try f.read("o12"));
    // bs wins over ibs and obs, whichever comes first
    try f.go(0, &.{ "ibs=3", "if=in", "bs=10", "of=o13", "obs=2" });
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "2+0 records in\n2+0 records out\n"));
}

test "swab pairs the stream, not the block; lcase and ucase exclude each other; append cuts first" {
    var f: Fixture = undefined;
    try f.init("");
    defer f.deinit();
    try f.put("in", "abcdefghij");
    try f.go(0, &.{ "if=in", "of=a", "conv=swab", "ibs=3" });
    try testing.expectEqualStrings("badcfehgji", try f.read("a"));
    try f.go(0, &.{ "if=in", "of=b", "conv=swab", "ibs=1", "obs=4" });
    try testing.expectEqualStrings("badcfehgji", try f.read("b"));
    try f.go(0, &.{ "if=in", "of=c", "conv=swab,sync", "ibs=3" });
    try testing.expectEqualStrings("badcfehgji\x00\x00", try f.read("c"));
    try f.go(0, &.{ "if=in", "of=d", "conv=swab", "bs=100" });
    try testing.expectEqualStrings("badcfehgji", try f.read("d"));
    try f.put("one", "x");
    try f.go(0, &.{ "if=one", "of=e", "conv=swab" });
    try testing.expectEqualStrings("x", try f.read("e"));
    try f.go(1, &.{ "if=in", "of=g", "conv=lcase,ucase" });
    try f.go(1, &.{ "if=in", "of=g", "conv=sync,,swab" });
    try f.go(1, &.{ "if=in", "of=g", "conv=" });
    try f.put("out", "OUTPUTEXISTING");
    try f.go(0, &.{ "if=in", "of=out", "oflag=append" });
    try testing.expectEqualStrings("abcdefghij", try f.read("out"));
    try f.put("out2", "OUTPUT");
    try f.go(0, &.{ "if=in", "of=out2", "oflag=append", "conv=notrunc" });
    try testing.expectEqualStrings("OUTPUTabcdefghij", try f.read("out2"));
}

test "byte flags and sync" {
    var f: Fixture = undefined;
    try f.init("");
    defer f.deinit();
    try f.put("in", "0123456789abcdefghij");
    try f.go(0, &.{ "if=in", "of=a", "skip=3", "iflag=skip_bytes", "bs=100" });
    try testing.expectEqualStrings("3456789abcdefghij", try f.read("a"));
    try f.go(0, &.{ "if=in", "of=b", "count=5", "iflag=count_bytes", "bs=2" });
    try testing.expectEqualStrings("01234", try f.read("b"));
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "2+1 records in\n2+1 records out\n5 bytes copied"));
    try f.go(0, &.{ "if=in", "of=c", "seek=3", "oflag=seek_bytes", "bs=100" });
    try testing.expectEqualStrings("\x00\x00\x000123456789abcdefghij", try f.read("c"));
    try f.go(0, &.{ "if=in", "of=d", "conv=sync", "bs=7" });
    try testing.expectEqualStrings("0123456789abcdefghij\x00", try f.read("d"));
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "2+1 records in\n3+0 records out\n21 bytes copied"));
    try f.go(0, &.{ "if=in", "of=e", "conv=sync,notrunc", "ibs=5", "obs=2", "count=2" });
    try testing.expectEqualStrings("0123456789", try f.read("e"));
    try f.go(0, &.{ "if=in", "of=g", "conv=ucase", "bs=100" });
    try testing.expectEqualStrings("0123456789ABCDEFGHIJ", try f.read("g"));
    try f.go(0, &.{ "if=g", "of=h", "conv=lcase", "bs=100" });
    try testing.expectEqualStrings("0123456789abcdefghij", try f.read("h"));
    try f.go(0, &.{ "if=in", "of=i", "conv=swab", "bs=100" });
    try testing.expectEqualStrings("1032547698badcfehgji", try f.read("i"));
    try f.put("odd", "abc");
    try f.go(0, &.{ "if=odd", "of=j", "conv=swab" });
    try testing.expectEqualStrings("bac", try f.read("j"));
    try f.go(0, &.{ "if=in", "of=k", "conv=fsync", "oflag=append,dsync", "iflag=noatime,nonblock", "conv=fdatasync" });
    try f.go(0, &.{ "if=in", "of=l", "seek=1", "bs=1", "oflag=append" });
}

test "standard input and output" {
    var f: Fixture = undefined;
    try f.init("abcdefgh");
    defer f.deinit();
    try f.go(0, &.{"bs=3"});
    try testing.expectEqualStrings("abcdefgh", f.out.written());
    try testing.expect(std.mem.startsWith(u8, f.err.written(), "2+1 records in\n2+1 records out\n8 bytes copied"));
    f.in = .fixed("aaaabbbbcccc");
    try f.go(0, &.{ "ibs=4", "obs=6", "status=none" });
    try testing.expectEqualStrings("aaaabbbbcccc", f.out.written());
    try testing.expectEqualStrings("", f.err.written());
    f.in = .fixed("aaaabbbbcccc");
    try f.go(0, &.{ "ibs=3", "skip=1", "count=2", "status=noxfer" });
    try testing.expectEqualStrings("abbbbc", f.out.written());
    try testing.expectEqualStrings("2+0 records in\n0+1 records out\n", f.err.written());
    f.in = .fixed("abc\n");
    try f.go(0, &.{});
    try testing.expectEqualStrings("abc\n", f.out.written());
    // seeking on standard output is not possible
    f.in = .fixed("abc\n");
    try f.go(1, &.{"seek=1"});
    // of= with stdin, and if= with stdout
    f.in = .fixed("from stdin");
    try f.go(0, &.{ "of=out", "status=none" });
    try testing.expectEqualStrings("from stdin", try f.read("out"));
    try f.put("in", "from file");
    try f.go(0, &.{ "if=in", "status=none" });
    try testing.expectEqualStrings("from file", f.out.written());
    // counts with status
    f.in = .fixed("0123456789");
    try f.go(0, &.{ "bs=5", "count=1", "status=noxfer" });
    try testing.expectEqualStrings("01234", f.out.written());
    try testing.expectEqualStrings("1+0 records in\n1+0 records out\n", f.err.written());
}

test "errors" {
    var f: Fixture = undefined;
    try f.init("");
    defer f.deinit();
    try f.put("in", "x");
    try f.go(1, &.{"if=nope"});
    try f.go(1, &.{ "if=in", "of=nodir/x" });
    try f.go(1, &.{ "if=in", "bs=0" });
    try f.go(1, &.{ "if=in", "bs=-1" });
    try f.go(1, &.{ "if=in", "count=abc" });
    try f.go(1, &.{ "if=in", "bs=1x" });
    try f.go(1, &.{ "if=in", "status=bogus" });
    try f.go(1, &.{ "if=in", "conv=bogus" });
    try f.go(2, &.{ "if=in", "bogus=1" });
    try f.go(2, &.{"bogus"});
    try f.go(2, &.{"--help"});
    try f.go(2, &.{"-x"});
    try f.go(2, &.{ "if=in", "conv=block" });
    try f.go(2, &.{ "if=in", "conv=sparse" });
    try f.go(2, &.{ "if=in", "iflag=directory" });
    try f.go(2, &.{ "if=in", "oflag=fullblock" });
    try f.go(2, &.{ "if=in", "iflag=append" });
    // excl and nocreat
    try f.go(0, &.{ "if=in", "of=new", "conv=excl" });
    try f.go(1, &.{ "if=in", "of=new", "conv=excl" });
    try f.go(1, &.{ "if=in", "of=nothere", "conv=nocreat" });
    try testing.expectError(error.FileNotFound, f.tmp.dir.statFile(testing.io, "nothere", .{}));
    try f.go(0, &.{ "if=in", "of=new", "conv=nocreat" });
    // a directory cannot be read
    try f.tmp.dir.createDirPath(testing.io, "d");
    try f.go(1, &.{ "if=d", "of=x" });
}

test "dd's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/dd.cases"), &run);
}
