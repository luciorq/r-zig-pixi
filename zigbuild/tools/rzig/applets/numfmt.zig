//! C's printf number conversions, exact: %d %i %u %o %x %X for integers
//! and %e %E %f %F %g %G for doubles, with the flags `-+ 0#`, width and
//! precision. A double is expanded to its exact decimal digits first and
//! rounded half to even on those digits, as glibc does (std's own float
//! formatting rounds the shortest digits, which differs: 2.675 is
//! 2.67499999... and %.2f must give 2.67, 0.125 gives 0.12). Used by
//! printf and seq.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Spec = struct {
    minus: bool = false,
    plus: bool = false,
    space: bool = false,
    zero: bool = false,
    alt: bool = false,
    width: usize = 0,
    precision: ?usize = null,
    /// d i u o x X e E f F g G
    conv: u8 = 'd',
};

/// A decimal number as digits and a power of ten: value = digits * 10^exp10.
pub const Dec = struct { digits: []const u8, exp10: i32 };

fn mulSmall(limbs: *std.ArrayList(u32), arena: Allocator, k: u32) !void {
    var carry: u64 = 0;
    for (limbs.items) |*l| {
        const v = @as(u64, l.*) * k + carry;
        l.* = @intCast(v % 1_000_000_000);
        carry = v / 1_000_000_000;
    }
    while (carry > 0) {
        try limbs.append(arena, @intCast(carry % 1_000_000_000));
        carry /= 1_000_000_000;
    }
}

/// The exact decimal expansion of a finite, non-negative double.
fn exactDecimal(arena: Allocator, x: f64) !Dec {
    if (x == 0) return .{ .digits = "0", .exp10 = 0 };
    const bits: u64 = @bitCast(x);
    const be: i32 = @intCast((bits >> 52) & 0x7ff);
    var m: u64 = bits & ((1 << 52) - 1);
    var e: i32 = undefined;
    if (be == 0) {
        e = -1074;
    } else {
        m |= 1 << 52;
        e = be - 1075;
    }
    var limbs: std.ArrayList(u32) = .empty;
    try limbs.append(arena, @intCast(m % 1_000_000_000));
    if (m >= 1_000_000_000) try limbs.append(arena, @intCast((m / 1_000_000_000) % 1_000_000_000));
    if (m >= 1_000_000_000_000_000_000) try limbs.append(arena, @intCast(m / 1_000_000_000_000_000_000));
    var exp10: i32 = 0;
    if (e >= 0) {
        var left = e;
        while (left > 0) {
            const step: u5 = @intCast(@min(left, 29));
            try mulSmall(&limbs, arena, @as(u32, 1) << step);
            left -= step;
        }
    } else {
        var left = -e;
        exp10 = e;
        while (left > 0) {
            const step: u32 = @intCast(@min(left, 13));
            try mulSmall(&limbs, arena, std.math.pow(u32, 5, step));
            left -= @intCast(step);
        }
    }
    var out: std.ArrayList(u8) = .empty;
    var i = limbs.items.len;
    while (i > 0) {
        i -= 1;
        if (i == limbs.items.len - 1) {
            try out.print(arena, "{d}", .{limbs.items[i]});
        } else {
            try out.print(arena, "{d:0>9}", .{limbs.items[i]});
        }
    }
    // trailing zeros move into the exponent, which keeps the strings short
    var digits = out.items;
    while (digits.len > 1 and digits[digits.len - 1] == '0') {
        digits = digits[0 .. digits.len - 1];
        exp10 += 1;
    }
    return .{ .digits = digits, .exp10 = exp10 };
}

/// `digits` rounded to its first `keep` digits, half to even on the exact
/// rest; the result has `keep` digits, or `keep + 1` when a carry went out
/// (then it is "1" and zeros). `keep` beyond the length pads with zeros.
fn roundDigits(arena: Allocator, digits: []const u8, keep: usize) !struct { digits: []u8, carry: bool } {
    var out = try arena.alloc(u8, keep);
    const n = @min(keep, digits.len);
    @memcpy(out[0..n], digits[0..n]);
    @memset(out[n..], '0');
    if (keep >= digits.len) return .{ .digits = out, .carry = false };
    const rest = digits[keep..];
    var up = false;
    if (rest[0] > '5') {
        up = true;
    } else if (rest[0] == '5') {
        const more = std.mem.indexOfNone(u8, rest[1..], "0") != null;
        const odd = keep > 0 and (out[keep - 1] - '0') % 2 == 1;
        up = more or odd;
    }
    if (!up) return .{ .digits = out, .carry = false };
    var i = keep;
    while (i > 0) {
        i -= 1;
        if (out[i] == '9') {
            out[i] = '0';
        } else {
            out[i] += 1;
            return .{ .digits = out, .carry = false };
        }
    }
    const grown = try arena.alloc(u8, keep + 1);
    grown[0] = '1';
    @memset(grown[1..], '0');
    return .{ .digits = grown, .carry = true };
}

/// The digits of a fixed-point rendering: integer part and exactly
/// `prec` fraction digits.
fn fixedParts(arena: Allocator, d: Dec, prec: usize) !struct { int: []const u8, frac: []const u8 } {
    // spell the value out: all digits with the point after `int_len` of them
    var all: std.ArrayList(u8) = .empty;
    var int_len: usize = undefined;
    const len: i32 = @intCast(d.digits.len);
    if (d.exp10 >= 0) {
        try all.appendSlice(arena, d.digits);
        try all.appendNTimes(arena, '0', @intCast(d.exp10));
        int_len = all.items.len;
    } else if (len + d.exp10 > 0) {
        try all.appendSlice(arena, d.digits);
        int_len = @intCast(len + d.exp10);
    } else {
        try all.append(arena, '0');
        try all.appendNTimes(arena, '0', @intCast(-d.exp10 - len));
        try all.appendSlice(arena, d.digits);
        int_len = 1;
    }
    const keep = int_len + prec;
    const r = try roundDigits(arena, all.items, keep);
    const il = if (r.carry) int_len + 1 else int_len;
    return .{ .int = r.digits[0..il], .frac = r.digits[il..] };
}

/// `prec + 1` significant digits and the decimal exponent of the first.
fn sciParts(arena: Allocator, d: Dec, prec: usize) !struct { digits: []const u8, exp: i32 } {
    if (d.digits.len == 1 and d.digits[0] == '0') {
        const z = try arena.alloc(u8, prec + 1);
        @memset(z, '0');
        return .{ .digits = z, .exp = 0 };
    }
    var e: i32 = @as(i32, @intCast(d.digits.len)) - 1 + d.exp10;
    const r = try roundDigits(arena, d.digits, prec + 1);
    if (r.carry) e += 1;
    return .{ .digits = r.digits[0 .. prec + 1], .exp = e };
}

fn writeExp(out: *std.ArrayList(u8), arena: Allocator, upper: bool, e: i32) !void {
    try out.append(arena, if (upper) 'E' else 'e');
    try out.append(arena, if (e < 0) '-' else '+');
    const a: u32 = @intCast(@abs(e));
    try out.print(arena, "{d:0>2}", .{a});
}

fn trimZeros(s: []const u8) []const u8 {
    return std.mem.trimEnd(u8, s, "0");
}

/// Writes `x` as `spec` says (conv e E f F g G).
pub fn formatFloat(arena: Allocator, w: *Io.Writer, spec: Spec, x: f64) !void {
    const upper = spec.conv == 'E' or spec.conv == 'G' or spec.conv == 'F';
    const neg = std.math.signbit(x);
    if (std.math.isNan(x) or std.math.isInf(x)) {
        var body: std.ArrayList(u8) = .empty;
        const s = if (std.math.isNan(x)) "nan" else "inf";
        for (s) |c| try body.append(arena, if (upper) std.ascii.toUpper(c) else c);
        return pad(w, spec, signText(spec, neg), body.items, false);
    }
    return formatDec(arena, w, spec, neg, try exactDecimal(arena, @abs(x)));
}

fn signText(spec: Spec, neg: bool) []const u8 {
    return if (neg) "-" else if (spec.plus) "+" else if (spec.space) " " else "";
}

/// Writes the exact decimal value `d` (sign apart in `neg`) as `spec` says
/// (conv e E f F g G): no double in between, so a value like 0.05 that a
/// decimal tool computed rounds as the decimal number it is.
pub fn formatDec(arena: Allocator, w: *Io.Writer, spec: Spec, neg: bool, d: Dec) !void {
    const upper = spec.conv == 'E' or spec.conv == 'G' or spec.conv == 'F';
    var body: std.ArrayList(u8) = .empty;
    switch (spec.conv) {
        'f', 'F' => {
            const p = spec.precision orelse 6;
            const parts = try fixedParts(arena, d, p);
            try body.appendSlice(arena, parts.int);
            if (p > 0 or spec.alt) try body.append(arena, '.');
            try body.appendSlice(arena, parts.frac);
        },
        'e', 'E' => {
            const p = spec.precision orelse 6;
            const s = try sciParts(arena, d, p);
            try body.append(arena, s.digits[0]);
            if (p > 0 or spec.alt) try body.append(arena, '.');
            try body.appendSlice(arena, s.digits[1..]);
            try writeExp(&body, arena, upper, s.exp);
        },
        else => {
            var p = spec.precision orelse 6;
            if (p == 0) p = 1;
            const s = try sciParts(arena, d, p - 1);
            if (s.exp >= -4 and s.exp < @as(i32, @intCast(p))) {
                var int: []const u8 = undefined;
                var frac: []const u8 = undefined;
                if (s.exp >= 0) {
                    int = s.digits[0..@intCast(s.exp + 1)];
                    frac = s.digits[@intCast(s.exp + 1)..];
                } else {
                    int = "0";
                    const zeros = try arena.alloc(u8, @intCast(-s.exp - 1));
                    @memset(zeros, '0');
                    frac = try std.mem.concat(arena, u8, &.{ zeros, s.digits });
                }
                if (!spec.alt) frac = trimZeros(frac);
                try body.appendSlice(arena, int);
                if (frac.len > 0 or spec.alt) try body.append(arena, '.');
                try body.appendSlice(arena, frac);
            } else {
                var frac = s.digits[1..];
                if (!spec.alt) frac = trimZeros(frac);
                try body.append(arena, s.digits[0]);
                if (frac.len > 0 or spec.alt) try body.append(arena, '.');
                try body.appendSlice(arena, frac);
                try writeExp(&body, arena, upper, s.exp);
            }
        },
    }
    try pad(w, spec, signText(spec, neg), body.items, spec.zero and !spec.minus);
}

/// sign, then the body, padded to the width: with spaces (left or right)
/// or, `zeros`, with zeros between the sign and the body.
fn pad(w: *Io.Writer, spec: Spec, sign: []const u8, body: []const u8, zeros: bool) !void {
    const len = sign.len + body.len;
    const fill = if (spec.width > len) spec.width - len else 0;
    if (spec.minus) {
        try w.writeAll(sign);
        try w.writeAll(body);
        try w.splatByteAll(' ', fill);
    } else if (zeros) {
        try w.writeAll(sign);
        try w.splatByteAll('0', fill);
        try w.writeAll(body);
    } else {
        try w.splatByteAll(' ', fill);
        try w.writeAll(sign);
        try w.writeAll(body);
    }
}

/// Writes an integer: `neg` and the magnitude, as conv d i (signed), u o x X.
pub fn formatInt(arena: Allocator, w: *Io.Writer, spec: Spec, neg: bool, mag: u128) !void {
    const base: u8 = switch (spec.conv) {
        'o' => 8,
        'x', 'X' => 16,
        else => 10,
    };
    var digits: std.ArrayList(u8) = .empty;
    if (mag == 0 and spec.precision != null and spec.precision.? == 0) {
        // %.0d of 0 prints no digits
    } else {
        var buf: [130]u8 = undefined;
        const s = std.fmt.bufPrint(&buf, "{d}", .{mag}) catch unreachable;
        if (base == 10) {
            try digits.appendSlice(arena, s);
        } else {
            var v = mag;
            var tmp: [130]u8 = undefined;
            var n: usize = 0;
            if (v == 0) {
                tmp[0] = '0';
                n = 1;
            }
            while (v > 0) : (v /= base) {
                tmp[n] = std.fmt.digitToChar(@intCast(v % base), if (spec.conv == 'X') .upper else .lower);
                n += 1;
            }
            std.mem.reverse(u8, tmp[0..n]);
            try digits.appendSlice(arena, tmp[0..n]);
        }
    }
    var body: std.ArrayList(u8) = .empty;
    if (spec.precision) |p| if (digits.items.len < p) try body.appendNTimes(arena, '0', p - digits.items.len);
    try body.appendSlice(arena, digits.items);
    var prefix: []const u8 = "";
    if (spec.alt) {
        if (base == 8 and (body.items.len == 0 or body.items[0] != '0')) {
            try body.insert(arena, 0, '0');
        } else if (base == 16 and mag != 0) {
            prefix = if (spec.conv == 'X') "0X" else "0x";
        }
    }
    const signed = spec.conv == 'd' or spec.conv == 'i';
    const sign: []const u8 = if (!signed) "" else if (neg) "-" else if (spec.plus) "+" else if (spec.space) " " else "";
    const full = if (prefix.len > 0) try std.mem.concat(arena, u8, &.{ prefix, body.items }) else body.items;
    try pad(w, spec, sign, full, spec.zero and !spec.minus and spec.precision == null);
}

const testing = std.testing;

fn fmt1(arena: Allocator, spec: Spec, x: f64) ![]const u8 {
    var out: Io.Writer.Allocating = .init(arena);
    try formatFloat(arena, &out.writer, spec, x);
    return out.written();
}

/// One printf-style spec like "%+010.3f" into a Spec.
fn parseSpec(f: []const u8) Spec {
    var s: Spec = .{};
    var i: usize = 1;
    while (i < f.len) : (i += 1) switch (f[i]) {
        '-' => s.minus = true,
        '+' => s.plus = true,
        ' ' => s.space = true,
        '0' => s.zero = true,
        '#' => s.alt = true,
        else => break,
    };
    var w: usize = 0;
    while (i < f.len and f[i] >= '0' and f[i] <= '9') : (i += 1) w = w * 10 + (f[i] - '0');
    s.width = w;
    if (i < f.len and f[i] == '.') {
        i += 1;
        var p: usize = 0;
        while (i < f.len and f[i] >= '0' and f[i] <= '9') : (i += 1) p = p * 10 + (f[i] - '0');
        s.precision = p;
    }
    s.conv = f[i];
    return s;
}

test "doubles against glibc (vectors made with gawk's printf)" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var failed: usize = 0;
    var total: usize = 0;
    var lines = std.mem.splitScalar(u8, @embedFile("testdata/numfmt.vec"), '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var it = std.mem.splitScalar(u8, line, '\t');
        const v = it.next().?;
        const f = it.next().?;
        const want = it.rest();
        const x = try std.fmt.parseFloat(f64, v);
        // the format may end in a literal `|`
        var spec_text = f;
        var tail: []const u8 = "";
        if (std.mem.indexOfScalar(u8, f, '|')) |bar| {
            spec_text = f[0..bar];
            tail = f[bar..];
        }
        // a few formats of the list were split at their space: skip those
        if (spec_text.len < 2 or spec_text[0] != '%' or std.mem.indexOfScalar(u8, "eEfFgG", spec_text[spec_text.len - 1]) == null) continue;
        // glibc drops the zeros of %#g when rounding carries into a new digit
        // (999999.5 gives 1.e+06); the C standard says 1.00000e+06, as here
        if (std.mem.eql(u8, spec_text, "%#g") and std.mem.eql(u8, want, "1.e+06")) continue;
        const got = try std.mem.concat(arena, u8, &.{ try fmt1(arena, parseSpec(spec_text), x), tail });
        total += 1;
        if (!std.mem.eql(u8, got, want)) {
            failed += 1;
            if (failed < 12) std.debug.print("{s} {s}: want '{s}' got '{s}'\n", .{ v, f, want, got });
        }
    }
    try testing.expect(total > 1000);
    try testing.expectEqual(@as(usize, 0), failed);
}

test "infinities and NaN" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("inf", try fmt1(a, .{ .conv = 'f' }, std.math.inf(f64)));
    try testing.expectEqualStrings("-INF", try fmt1(a, .{ .conv = 'E' }, -std.math.inf(f64)));
    try testing.expectEqualStrings("nan", try fmt1(a, .{ .conv = 'g' }, std.math.nan(f64)));
    try testing.expectEqualStrings("   inf", try fmt1(a, .{ .conv = 'f', .width = 6, .zero = true }, std.math.inf(f64)));
    try testing.expectEqualStrings("+inf", try fmt1(a, .{ .conv = 'f', .plus = true }, std.math.inf(f64)));
}

fn int1(arena: Allocator, spec: Spec, neg: bool, mag: u128) ![]const u8 {
    var out: Io.Writer.Allocating = .init(arena);
    try formatInt(arena, &out.writer, spec, neg, mag);
    return out.written();
}

test "integers" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("42", try int1(a, .{}, false, 42));
    try testing.expectEqualStrings("-42", try int1(a, .{}, true, 42));
    try testing.expectEqualStrings("+42", try int1(a, .{ .plus = true }, false, 42));
    try testing.expectEqualStrings(" 42", try int1(a, .{ .space = true }, false, 42));
    try testing.expectEqualStrings("   42", try int1(a, .{ .width = 5 }, false, 42));
    try testing.expectEqualStrings("42   |", try std.mem.concat(a, u8, &.{ try int1(a, .{ .width = 5, .minus = true }, false, 42), "|" }));
    try testing.expectEqualStrings("00042", try int1(a, .{ .width = 5, .zero = true }, false, 42));
    try testing.expectEqualStrings("-0042", try int1(a, .{ .width = 5, .zero = true }, true, 42));
    try testing.expectEqualStrings("  042", try int1(a, .{ .width = 5, .precision = 3, .zero = true }, false, 42));
    try testing.expectEqualStrings("", try int1(a, .{ .precision = 0 }, false, 0));
    try testing.expectEqualStrings("ff", try int1(a, .{ .conv = 'x' }, false, 255));
    try testing.expectEqualStrings("0XFF", try int1(a, .{ .conv = 'X', .alt = true }, false, 255));
    try testing.expectEqualStrings("0", try int1(a, .{ .conv = 'x', .alt = true }, false, 0));
    try testing.expectEqualStrings("0377", try int1(a, .{ .conv = 'o', .alt = true }, false, 255));
    try testing.expectEqualStrings("377", try int1(a, .{ .conv = 'o' }, false, 255));
    try testing.expectEqualStrings("18446744073709551615", try int1(a, .{ .conv = 'u' }, false, std.math.maxInt(u64)));
    try testing.expectEqualStrings("0", try int1(a, .{ .conv = 'o' }, false, 0));
}
