//! awk's sprintf and printf: the formats %c %d %i %o %x %X %u %e %E %f
//! %F %g %G %s and %% with the flags `-+ #0`, a width and a precision
//! (each a number or `*`, which takes the next argument) and one of the
//! length letters h l L q j z t (ignored). Numbers are written by
//! numfmt.zig, which is exact as C is. An unknown conversion is written
//! as it stands (up to and including the offending character) and uses
//! no argument; too few arguments is `error.NotEnoughArgs`. A number
//! that is infinite or not a number is written as "+inf" "-inf" "+nan"
//! "-nan", with the width, whatever the conversion, as gawk does.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const numfmt = @import("numfmt.zig");
const val = @import("awk_val.zig");
const Val = val.Val;

pub const Error = error{NotEnoughArgs} || Allocator.Error || Io.Writer.Error;

fn padText(w: *Io.Writer, spec: numfmt.Spec, text: []const u8) !void {
    const fill = if (spec.width > text.len) spec.width - text.len else 0;
    if (spec.minus) {
        try w.writeAll(text);
        try w.splatByteAll(' ', fill);
    } else {
        try w.splatByteAll(' ', fill);
        try w.writeAll(text);
    }
}

fn nonFinite(w: *Io.Writer, spec: numfmt.Spec, n: f64) !void {
    var buf: [4]u8 = undefined;
    const body = if (std.math.isNan(n)) "nan" else "inf";
    const upper = spec.conv == 'E' or spec.conv == 'G' or spec.conv == 'F';
    buf[0] = if (std.math.signbit(n)) '-' else '+';
    for (body, 0..) |c, i| buf[1 + i] = if (upper) std.ascii.toUpper(c) else c;
    try padText(w, spec, &buf);
}

/// Writes `fmt` with `args` into `w`. `gpa` is for strings made on the
/// way, `scratch` for numfmt's working space (it may be an arena that
/// is reset after the call).
pub fn sprintf(w: *Io.Writer, gpa: Allocator, scratch: Allocator, convfmt: []const u8, fmt: []const u8, args: []const Val) Error!void {
    var next_arg: usize = 0;
    var i: usize = 0;
    while (i < fmt.len) {
        const pct = std.mem.indexOfScalarPos(u8, fmt, i, '%') orelse {
            try w.writeAll(fmt[i..]);
            return;
        };
        try w.writeAll(fmt[i..pct]);
        var j = pct + 1;
        var spec: numfmt.Spec = .{};
        var positional: ?usize = null;
        {
            // %N$ takes argument N
            var k = j;
            var n: usize = 0;
            while (k < fmt.len and fmt[k] >= '0' and fmt[k] <= '9') : (k += 1) n = n *| 10 +| (fmt[k] - '0');
            if (k > j and k < fmt.len and fmt[k] == '$' and n > 0) {
                positional = n - 1;
                j = k + 1;
            }
        }
        flags: while (j < fmt.len) : (j += 1) {
            switch (fmt[j]) {
                '-' => spec.minus = true,
                '+' => spec.plus = true,
                ' ' => spec.space = true,
                '#' => spec.alt = true,
                '0' => spec.zero = true,
                '\'' => {},
                else => break :flags,
            }
        }
        if (j < fmt.len and fmt[j] == '*') {
            if (next_arg >= args.len) return error.NotEnoughArgs;
            const x = val.toNum(args[next_arg]);
            next_arg += 1;
            const k: i64 = if (std.math.isNan(x)) 0 else @intFromFloat(std.math.clamp(@trunc(x), -1e9, 1e9));
            if (k < 0) {
                spec.minus = true;
                spec.width = @intCast(-k);
            } else spec.width = @intCast(k);
            j += 1;
        } else {
            var wd: usize = 0;
            while (j < fmt.len and fmt[j] >= '0' and fmt[j] <= '9') : (j += 1) wd = wd *| 10 +| (fmt[j] - '0');
            spec.width = @min(wd, 1 << 24);
        }
        if (j < fmt.len and fmt[j] == '.') {
            j += 1;
            if (j < fmt.len and fmt[j] == '*') {
                if (next_arg >= args.len) return error.NotEnoughArgs;
                const x = val.toNum(args[next_arg]);
                next_arg += 1;
                const k: i64 = if (std.math.isNan(x)) 0 else @intFromFloat(std.math.clamp(@trunc(x), -1e9, 1e9));
                spec.precision = if (k < 0) null else @intCast(k);
                j += 1;
            } else {
                var pr: usize = 0;
                while (j < fmt.len and fmt[j] >= '0' and fmt[j] <= '9') : (j += 1) pr = pr *| 10 +| (fmt[j] - '0');
                spec.precision = @min(pr, 1 << 24);
            }
        }
        if (j < fmt.len and std.mem.indexOfScalar(u8, "hlLqjzt", fmt[j]) != null) j += 1;
        if (j >= fmt.len) {
            try w.writeAll(fmt[pct..]);
            return;
        }
        const conv = fmt[j];
        i = j + 1;
        switch (conv) {
            '%' => try w.writeByte('%'),
            'c', 's', 'd', 'i', 'o', 'x', 'X', 'u', 'e', 'E', 'f', 'F', 'g', 'G', 'a', 'A' => {
                var a: Val = undefined;
                if (positional) |pi| {
                    if (pi >= args.len) return error.NotEnoughArgs;
                    a = args[pi];
                } else {
                    if (next_arg >= args.len) return error.NotEnoughArgs;
                    a = args[next_arg];
                    next_arg += 1;
                }
                spec.conv = conv;
                try one(w, gpa, scratch, convfmt, spec, a);
            },
            else => try w.writeAll(fmt[pct .. j + 1]),
        }
    }
}

fn one(w: *Io.Writer, gpa: Allocator, scratch: Allocator, convfmt: []const u8, spec_in: numfmt.Spec, a: Val) Error!void {
    var spec = spec_in;
    switch (spec.conv) {
        'c' => {
            var ch: [1]u8 = undefined;
            if (a.tag == .num or a.tag == .strnum or a.tag == .uninit) {
                const x = val.toNum(a);
                const k: i64 = if (std.math.isNan(x) or std.math.isInf(x)) 0 else @intFromFloat(std.math.clamp(@trunc(x), -9e18, 9e18));
                ch[0] = @truncate(@as(u64, @bitCast(k)));
            } else {
                const t = a.s.bytes();
                ch[0] = if (t.len == 0) 0 else t[0];
            }
            try padText(w, spec, &ch);
        },
        's' => {
            const s = try val.toStr(gpa, scratch, convfmt, a);
            defer val.release(gpa, s);
            var t = s.bytes();
            if (spec.precision) |p| t = t[0..@min(p, t.len)];
            try padText(w, spec, t);
        },
        'd', 'i', 'o', 'x', 'X', 'u' => {
            const x = val.toNum(a);
            if (std.math.isNan(x) or std.math.isInf(x)) return nonFinite(w, spec, x);
            const t = @trunc(x);
            const signed = spec.conv == 'd' or spec.conv == 'i';
            if (spec.conv == 'i') spec.conv = 'd';
            if (signed and @abs(t) < 9.2e18) {
                const k: i64 = @intFromFloat(t);
                return numfmt.formatInt(scratch, w, spec, k < 0, @abs(k));
            }
            if (!signed and t < 0 and t >= -9.2e18) {
                const k: i64 = @intFromFloat(t);
                return numfmt.formatInt(scratch, w, spec, false, @as(u64, @bitCast(k)));
            }
            if (!signed and t >= 0 and t < 1.8e19) {
                const k: u64 = @intFromFloat(t);
                return numfmt.formatInt(scratch, w, spec, false, k);
            }
            // beyond 64 bits: all the digits of the value, as %.0f
            var f = spec;
            f.conv = 'f';
            f.precision = 0;
            f.alt = false;
            return numfmt.formatFloat(scratch, w, f, t);
        },
        'a', 'A' => {
            const x = val.toNum(a);
            if (std.math.isNan(x) or std.math.isInf(x)) return nonFinite(w, spec, x);
            var aw: Io.Writer.Allocating = .init(scratch);
            if (!std.math.signbit(x)) {
                if (spec.plus) try aw.writer.writeByte('+') else if (spec.space) try aw.writer.writeByte(' ');
            }
            try aw.writer.printFloatHex(x, if (spec.conv == 'A') .upper else .lower, spec.precision);
            // C writes the exponent's sign always
            const hex = aw.written();
            if (std.mem.indexOfAny(u8, hex, "pP")) |pi| {
                if (pi + 1 < hex.len and hex[pi + 1] >= '0' and hex[pi + 1] <= '9') {
                    var fixed: std.ArrayList(u8) = .empty;
                    try fixed.appendSlice(scratch, hex[0 .. pi + 1]);
                    try fixed.append(scratch, '+');
                    try fixed.appendSlice(scratch, hex[pi + 1 ..]);
                    if (spec.conv == 'A') for (fixed.items) |*ch| {
                        ch.* = std.ascii.toUpper(ch.*);
                    };
                    return padText(w, spec, fixed.items);
                }
            }
            if (spec.conv == 'A') for (hex) |*ch| {
                ch.* = std.ascii.toUpper(ch.*);
            };
            try padText(w, spec, hex);
        },
        else => {
            const x = val.toNum(a);
            if (std.math.isNan(x) or std.math.isInf(x)) return nonFinite(w, spec, x);
            try numfmt.formatFloat(scratch, w, spec, x);
        },
    }
}

/// `fmt` with one number as its argument (CONVFMT and OFMT).
pub fn sprintfNum(w: *Io.Writer, scratch: Allocator, fmt: []const u8, n: f64) !void {
    const args = [1]Val{Val.num(n)};
    sprintf(w, scratch, scratch, "%.6g", fmt, &args) catch |e| switch (e) {
        error.NotEnoughArgs => try w.writeAll(fmt),
        else => |x| return x,
    };
}

const testing = std.testing;

fn fmtTest(fmt: []const u8, args: []const Val, want: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var aw: Io.Writer.Allocating = .init(arena.allocator());
    try sprintf(&aw.writer, arena.allocator(), arena.allocator(), "%.6g", fmt, args);
    try testing.expectEqualStrings(want, aw.written());
}

test "sprintf conversions" {
    const n = Val.num;
    try fmtTest("%5.1f|%-8s|%3d%%", &.{ n(3.14159), n(12.5), n(50) }, "  3.1|12.5    | 50%");
    try fmtTest("%d %d", &.{ n(1e30), n(-2.7) }, "1000000000000000019884624838656 -2");
    try fmtTest("%x %u", &.{ n(-1), n(-1) }, "ffffffffffffffff 18446744073709551615");
    try fmtTest("%*d|%-*d|%.*f", &.{ n(5), n(42), n(4), n(7), n(2), n(3.14159) }, "   42|7   |3.14");
    try fmtTest("%c%c", &.{ n(72), n(256) }, "H\x00");
    try fmtTest("%z %5%|", &.{}, "%z %|");
    try fmtTest("%f %d", &.{ n(std.math.inf(f64)), n(-std.math.inf(f64)) }, "+inf -inf");
    try testing.expectError(error.NotEnoughArgs, fmtTest("%s %s", &.{n(1)}, ""));
}
