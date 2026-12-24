//! od: dump files in octal and other formats (POSIX.1-2024 od, with GNU's
//! long options and size letters).
//!
//! `od [OPTION]... [FILE]...`; no FILE or `-` is stdin; the files are one
//! stream of bytes. Default: -t o2 (octal, two-byte words).
//!
//! Options: -A d|o|x|n (address radix: decimal, octal, hex, none),
//! -j SKIP and -N COUNT (bytes; decimal, 0x hex or 0 octal, with the
//! suffixes b, k/K, m/M, ... and kB, MB, ... for powers of 1000),
//! -t TYPE (repeatable; several in one argument), -v (do not replace equal
//! rows with `*`), -w[N] (bytes per row, 32 without N; it must be a
//! multiple of the largest size, else a warning and that size), and the
//! old forms -a (-t a), -b (-t o1), -c (-t c), -d (-t u2), -h (-t x2),
//! -i (-t d4), -l (-t d8), -o (-t o2), -s (-t d2), -x (-t x2). Long names:
//! --address-radix --skip-bytes --read-bytes --format --output-duplicates
//! --width[=N].
//!
//! TYPE: a (named ASCII, high bit ignored), c (character or C escape or
//! octal), d u o x (signed, unsigned, octal, hex) with a size of 1 2 4 8
//! or the letters C S I L (default 4), each optionally followed by z (the
//! row's bytes as `>text<` after it). Words are little endian, as on every
//! host this runs on; a last short word is padded with zero bytes. With
//! several types, row by row each gets a line, aligned so the bytes of one
//! column of the widest type line up.
//!
//! A file that cannot be read is a message, status 1, and no address line
//! at the end (the other files are dumped, as the reference does).
//!
//! The operand `+OFFSET` (octal; `.` after it for decimal; `b` for 512
//! bytes; 0x for hex) as the last of one or two operands is the old way
//! of -j, as the reference, when no option but the old letters is used.
//! Not implemented, exit status 2: floating point types (f, -f), -I and
//! other uppercase old forms, --endian, --traditional.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Kind = enum { a, c, d, u, o, x };

const Spec = struct {
    kind: Kind,
    size: u8,
    width: u8,
    z: bool = false,
};

fn widthOf(kind: Kind, size: u8) u8 {
    return switch (kind) {
        .a, .c => 3,
        .d => switch (size) {
            1 => 4,
            2 => 6,
            4 => 11,
            else => 20,
        },
        .u => switch (size) {
            1 => 3,
            2 => 5,
            4 => 10,
            else => 20,
        },
        .o => switch (size) {
            1 => 3,
            2 => 6,
            4 => 11,
            else => 22,
        },
        .x => size * 2,
    };
}

const names = [_][]const u8{
    "nul", "soh", "stx", "etx", "eot", "enq", "ack", "bel", "bs",  "ht", "nl",  "vt",  "ff", "cr", "so", "si",
    "dle", "dc1", "dc2", "dc3", "dc4", "nak", "syn", "etb", "can", "em", "sub", "esc", "fs", "gs", "rs", "us",
    "sp",
};

fn charText(buf: *[8]u8, b: u8) []const u8 {
    const esc: ?[]const u8 = switch (b) {
        0 => "\\0",
        7 => "\\a",
        8 => "\\b",
        9 => "\\t",
        10 => "\\n",
        11 => "\\v",
        12 => "\\f",
        13 => "\\r",
        else => null,
    };
    if (esc) |e| return e;
    if (b >= 0x20 and b < 0x7f) {
        buf[0] = b;
        return buf[0..1];
    }
    return std.fmt.bufPrint(buf, "{o:0>3}", .{b}) catch unreachable;
}

/// The text of one word of `spec`, without padding to the column.
fn wordText(buf: *[32]u8, spec: Spec, bytes: []const u8) []const u8 {
    var v: u64 = 0;
    for (bytes, 0..) |b, i| v |= @as(u64, b) << @intCast(8 * i);
    switch (spec.kind) {
        .a => {
            const b: u8 = @intCast(v & 0x7f);
            if (b <= 32) return names[b];
            if (b == 127) return "del";
            buf[0] = b;
            return buf[0..1];
        },
        .c => {
            var small: [8]u8 = undefined;
            const t = charText(&small, @intCast(v & 0xff));
            @memcpy(buf[0..t.len], t);
            return buf[0..t.len];
        },
        .u => return std.fmt.bufPrint(buf, "{d}", .{v}) catch unreachable,
        .d => {
            const bits: u7 = @intCast(spec.size * 8);
            const shift: u6 = @intCast(64 - @as(u8, bits));
            const s: i64 = @as(i64, @bitCast(v << shift)) >> shift;
            return std.fmt.bufPrint(buf, "{d}", .{s}) catch unreachable;
        },
        .o => return std.fmt.bufPrint(buf, "{o:0>[1]}", .{ v, spec.width }) catch unreachable,
        .x => return std.fmt.bufPrint(buf, "{x:0>[1]}", .{ v, spec.width }) catch unreachable,
    }
}

const ParseTypeError = error{ Unexpected, BadSize, Float };

/// The specs of one -t argument.
fn parseTypes(arena: mem.Allocator, text: []const u8, specs: *std.ArrayList(Spec), bad: *[]const u8) !void {
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        i += 1;
        const kind: Kind = switch (c) {
            'a' => .a,
            'c' => .c,
            'd' => .d,
            'u' => .u,
            'o' => .o,
            'x' => .x,
            'f' => return error.Float,
            else => {
                bad.* = text[i - 1 .. i];
                return error.Unexpected;
            },
        };
        var size: u8 = 1;
        if (kind != .a and kind != .c) {
            size = 4;
            if (i < text.len and text[i] >= '0' and text[i] <= '9') {
                const start = i;
                while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
                bad.* = text[start..i];
                const n = std.fmt.parseInt(u32, text[start..i], 10) catch return error.BadSize;
                size = switch (n) {
                    1, 2, 4, 8 => @intCast(n),
                    else => return error.BadSize,
                };
            } else if (i < text.len) {
                const l: ?u8 = switch (text[i]) {
                    'C' => 1,
                    'S' => 2,
                    'I' => 4,
                    'L' => 8,
                    else => null,
                };
                if (l) |s| {
                    size = s;
                    i += 1;
                }
            }
        }
        var spec: Spec = .{ .kind = kind, .size = size, .width = widthOf(kind, size) };
        if (i < text.len and text[i] == 'z') {
            spec.z = true;
            i += 1;
        }
        try specs.append(arena, spec);
    }
}

/// A byte count as -j and -N take it: 0x hex, a leading 0 octal, else
/// decimal; then an optional unit. Null when it is not one.
fn parseCount(text: []const u8) ?u64 {
    var base: u8 = 10;
    var rest = text;
    if (rest.len > 2 and rest[0] == '0' and (rest[1] == 'x' or rest[1] == 'X')) {
        base = 16;
        rest = rest[2..];
    } else if (rest.len > 1 and rest[0] == '0') {
        base = 8;
    }
    var d: usize = 0;
    var v: u64 = 0;
    var over = false;
    while (d < rest.len) : (d += 1) {
        const dv = std.fmt.charToDigit(rest[d], base) catch break;
        v = std.math.mul(u64, v, base) catch blk: {
            over = true;
            break :blk v;
        };
        v = std.math.add(u64, v, dv) catch blk: {
            over = true;
            break :blk v;
        };
    }
    if (d == 0) return null;
    const unit = rest[d..];
    var mult: u128 = 1;
    if (unit.len == 0) {} else if (mem.eql(u8, unit, "b")) {
        mult = 512;
    } else {
        const idx = mem.indexOfScalar(u8, "kmgtpezy", std.ascii.toLower(unit[0])) orelse return null;
        const tail = unit[1..];
        var b: u128 = 1024;
        if (tail.len == 0 or mem.eql(u8, tail, "iB")) {
            b = 1024;
        } else if (mem.eql(u8, tail, "B")) {
            b = 1000;
        } else return null;
        mult = 1;
        for (0..idx + 1) |_| mult *= b;
    }
    if (over) return std.math.maxInt(u64);
    const total = @as(u128, v) * mult;
    return if (total > std.math.maxInt(u64)) std.math.maxInt(u64) else @intCast(total);
}

/// The old operand `[+]OFFSET[.][b]`, as a byte count.
fn parseOffset(text: []const u8) ?u64 {
    var t = text;
    if (t.len > 0 and t[0] == '+') t = t[1..];
    if (t.len == 0) return null;
    var mult: u64 = 1;
    if (t[t.len - 1] == 'b' and !(t.len > 2 and (t[1] == 'x' or t[1] == 'X'))) {
        mult = 512;
        t = t[0 .. t.len - 1];
    }
    var base: u8 = 8;
    if (t.len > 0 and t[t.len - 1] == '.') {
        base = 10;
        t = t[0 .. t.len - 1];
    } else if (t.len > 2 and t[0] == '0' and (t[1] == 'x' or t[1] == 'X')) {
        base = 16;
        t = t[2..];
    }
    if (t.len == 0) return null;
    const v = std.fmt.parseInt(u64, t, base) catch |e| switch (e) {
        error.Overflow => return std.math.maxInt(u64),
        else => return null,
    };
    return std.math.mul(u64, v, mult) catch std.math.maxInt(u64);
}

fn lcmSize(specs: []const Spec) usize {
    var m: usize = 1;
    for (specs) |s| m = @max(m, s.size);
    return m;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    // -w and --width take an optional argument, which the option parser
    // has no form for: a bare one is 32.
    var rewritten: std.ArrayList([]const u8) = .empty;
    for (args) |a| {
        if (mem.eql(u8, a, "-w")) {
            try rewritten.append(ctx.arena, "-w32");
        } else if (mem.eql(u8, a, "--width")) {
            try rewritten.append(ctx.arena, "--width=32");
        } else try rewritten.append(ctx.arena, a);
    }
    const longs = [_]opts.Long{
        .{ .name = "address-radix", .arg = true, .short = 'A' },
        .{ .name = "skip-bytes", .arg = true, .short = 'j' },
        .{ .name = "read-bytes", .arg = true, .short = 'N' },
        .{ .name = "format", .arg = true, .short = 't' },
        .{ .name = "output-duplicates", .short = 'v' },
        .{ .name = "width", .arg = true, .short = 'w' },
    };
    var p: opts.Parser = .{ .args = rewritten.items, .shorts = "A:j:N:t:w:vabcdfhilosx", .longs = &longs, .permute = true };
    var specs: std.ArrayList(Spec) = .empty;
    var radix: u8 = 'o';
    var skip: u64 = 0;
    var limit: ?u64 = null;
    var dups = false;
    var width: ?usize = null;
    var plain = true;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        switch (o.short) {
            'A', 'j', 'N', 't', 'w', 'v' => plain = false,
            else => {},
        }
        switch (o.short) {
            'A' => {
                const a = o.arg.?;
                if (a.len != 1 or mem.indexOfScalar(u8, "doxn", a[0]) == null)
                    return ctx.fail("invalid address radix '{s}'; it must be one character from [doxn]", .{a});
                radix = a[0];
            },
            'j' => skip = parseCount(o.arg.?) orelse return ctx.fail("invalid -j argument '{s}'", .{o.arg.?}),
            'N' => limit = parseCount(o.arg.?) orelse return ctx.fail("invalid -N argument '{s}'", .{o.arg.?}),
            'w' => {
                const v = parseCount(o.arg.?) orelse 0;
                if (v == 0 or v > 1 << 20) return ctx.fail("invalid -w argument '{s}'", .{o.arg.?});
                width = @intCast(v);
            },
            'v' => dups = true,
            't' => {
                var bad: []const u8 = "";
                parseTypes(ctx.arena, o.arg.?, &specs, &bad) catch |e| switch (e) {
                    error.Float => return ctx.usage("floating point types are not implemented", .{}),
                    error.Unexpected => return ctx.fail("unexpected char '{s}' in format specification '{s}'", .{ bad, o.arg.? }),
                    error.BadSize => return ctx.fail("invalid size '{s}' in format specification '{s}'", .{ bad, o.arg.? }),
                    else => |x| return x,
                };
            },
            'f' => return ctx.usage("floating point types are not implemented", .{}),
            else => {
                const t: []const u8 = switch (o.short) {
                    'a' => "a",
                    'b' => "o1",
                    'c' => "c",
                    'd' => "u2",
                    'h', 'x' => "x2",
                    'i' => "d4",
                    'l' => "d8",
                    'o' => "o2",
                    's' => "d2",
                    else => unreachable,
                };
                var bad: []const u8 = "";
                try parseTypes(ctx.arena, t, &specs, &bad);
            },
        }
    }
    var operands = p.rest();
    if (specs.items.len == 0) try specs.append(ctx.arena, .{ .kind = .o, .size = 2, .width = 6 });

    // The old operand for -j.
    if (plain and operands.len >= 1 and operands.len <= 2) {
        const last = operands[operands.len - 1];
        const looks = last[0] == '+' or (operands.len == 2 and last[0] >= '0' and last[0] <= '9');
        if (looks) if (parseOffset(last)) |off| {
            skip = off;
            operands = operands[0 .. operands.len - 1];
        };
    }
    const files: []const []const u8 = if (operands.len == 0) &.{"-"} else operands;

    // The row width.
    const lcm = lcmSize(specs.items);
    var line_bytes: usize = width orelse 16;
    if (line_bytes % lcm != 0) {
        ctx.warn("warning: invalid width {d}; using {d} instead", .{ line_bytes, lcm });
        line_bytes = lcm;
    }

    // The input: the files as one stream.
    var all: std.ArrayList(u8) = .empty;
    var status: u8 = 0;
    var any_ok = false;
    for (files) |name| {
        const data = ctx.readAll(name) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        any_ok = true;
        try all.appendSlice(ctx.arena, data);
    }
    if (!any_ok) return status;
    if (skip > all.items.len) {
        ctx.warn("tried to skip past end of input", .{});
        return 1;
    }
    var data = all.items[@intCast(skip)..];
    if (limit) |l| data = data[0..@intCast(@min(l, data.len))];

    // Column layout: the widest bytes-to-text ratio of the types sets the
    // text width of every byte; a word ends at the rounded-up position.
    var num: usize = 0;
    var den: usize = 1;
    for (specs.items) |s| {
        const n: usize = s.width + 1;
        if (n * den > num * s.size) {
            num = n;
            den = s.size;
        }
    }
    const addr_width: usize = switch (radix) {
        'n' => 0,
        'x' => 6,
        else => 7,
    };

    var pos: usize = 0;
    var prev: ?[]const u8 = null;
    var starred = false;
    while (pos < data.len) {
        const n = @min(line_bytes, data.len - pos);
        const row = data[pos .. pos + n];
        defer pos += n;
        if (!dups and n == line_bytes) {
            if (prev) |pv| if (mem.eql(u8, pv, row)) {
                if (!starred) try ctx.out.writeAll("*\n");
                starred = true;
                continue;
            };
        }
        starred = false;
        prev = if (n == line_bytes) row else null;
        for (specs.items, 0..) |s, si| {
            if (si == 0) try address(ctx.out, radix, skip + pos) else try ctx.out.splatByteAll(' ', addr_width);
            const words = (n + s.size - 1) / s.size;
            var w: usize = 0;
            while (w < words) : (w += 1) {
                const slot = ceilDiv((w + 1) * s.size * num, den) - ceilDiv(w * s.size * num, den);
                const lo = w * s.size;
                const hi = @min(lo + s.size, n);
                var buf: [32]u8 = undefined;
                const text = wordText(&buf, s, row[lo..hi]);
                try ctx.out.splatByteAll(' ', slot -| text.len);
                try ctx.out.writeAll(text);
            }
            if (s.z) {
                const here = ceilDiv(words * s.size * num, den);
                const target = ceilDiv(line_bytes * num, den) + 2;
                try ctx.out.splatByteAll(' ', target -| here);
                try ctx.out.writeByte('>');
                for (row) |b| try ctx.out.writeByte(if (b >= 0x20 and b < 0x7f) b else '.');
                try ctx.out.writeByte('<');
            }
            try ctx.out.writeByte('\n');
        }
    }
    // A file that could not be read also ends the dump without its last address.
    if (radix != 'n' and status == 0) {
        try address(ctx.out, radix, skip + data.len);
        try ctx.out.writeByte('\n');
    }
    return status;
}

fn ceilDiv(a: usize, b: usize) usize {
    return (a + b - 1) / b;
}

fn address(w: *Io.Writer, radix: u8, v: u64) !void {
    switch (radix) {
        'o' => try w.print("{o:0>7}", .{v}),
        'd' => try w.print("{d:0>7}", .{v}),
        'x' => try w.print("{x:0>6}", .{v}),
        else => {},
    }
}

test "counts and offsets" {
    const t = std.testing;
    try t.expectEqual(@as(?u64, 5), parseCount("5"));
    try t.expectEqual(@as(?u64, 8), parseCount("010"));
    try t.expectEqual(@as(?u64, 27), parseCount("0x1b"));
    try t.expectEqual(@as(?u64, 1024), parseCount("1k"));
    try t.expectEqual(@as(?u64, 1000), parseCount("1kB"));
    try t.expectEqual(@as(?u64, 512), parseCount("1b"));
    try t.expectEqual(@as(?u64, null), parseCount("x"));
    try t.expectEqual(@as(?u64, null), parseCount("1x"));
    try t.expectEqual(@as(?u64, 8), parseOffset("+10"));
    try t.expectEqual(@as(?u64, 10), parseOffset("+10."));
    try t.expectEqual(@as(?u64, 16), parseOffset("+0x10"));
    try t.expectEqual(@as(?u64, 512), parseOffset("+1b"));
    try t.expectEqual(@as(?u64, null), parseOffset("+x"));
    try t.expectEqual(@as(?u64, null), parseOffset("+"));
}

test "od's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/od.cases"), &run);
}
