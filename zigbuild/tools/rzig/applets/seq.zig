//! seq: a sequence of numbers. `seq [OPTION]... LAST`, `FIRST LAST`,
//! `FIRST INCREMENT LAST`; FIRST and INCREMENT default to 1. Options:
//! -s STR (separator, default newline; a newline always ends the last
//! line), -w (equal width: pad with zeros to the width of the widest of
//! FIRST and LAST), -f FORMAT (one printf conversion e E f F g G, with
//! flags, width, precision and an `l` or `L`; `%%` is a percent sign; a
//! format with none or more than one is an error; -w with -f is an
//! error); long names --separator, --equal-width, --format. An operand
//! that looks like a negative number is an operand, not an option.
//!
//! The numbers are decimal arithmetic, exact: an operand is digits with an
//! optional point and exponent (or 0x hex digits, with a point), the sum
//! of FIRST and k times INCREMENT is never rounded, and the digits after
//! the point that are printed are those of FIRST and INCREMENT (the more),
//! as `seq 1 0.5 2` gives 1.0 1.5 2.0 and `seq 1 3.0` gives 1 2 3. -f
//! rounds the exact decimal value, half to even. LAST may be `inf`, for an
//! endless sequence (ended by the reader's closing). Limits: 38 digits in
//! all after scaling, else "number too large"; nan, an infinite FIRST or
//! INCREMENT, and %a are errors. A zero INCREMENT is an error.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const numfmt = @import("numfmt.zig");

/// Marks an operand that looks like a negative number, so the option
/// parser leaves it among the operands.
const marker = "\x01";

const Num = struct {
    neg: bool,
    /// The digits as an integer; the value is mant / 10^scale.
    mant: u128,
    scale: u32,
    inf: bool = false,
};

const max_scale = 36;

fn pow10(n: u32) ?u128 {
    if (n > 38) return null;
    return std.math.pow(u128, 10, n);
}

/// A number operand, or null when it is none.
fn parseNum(text: []const u8) ?Num {
    var s = std.mem.trimStart(u8, text, " \t\n\r\x0b\x0c");
    var neg = false;
    if (s.len > 0 and (s[0] == '+' or s[0] == '-')) {
        neg = s[0] == '-';
        s = s[1..];
    }
    if (std.ascii.eqlIgnoreCase(s, "inf") or std.ascii.eqlIgnoreCase(s, "infinity")) return .{ .neg = neg, .mant = 0, .scale = 0, .inf = true };
    var base: u128 = 10;
    if (s.len > 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) {
        base = 16;
        s = s[2..];
    }
    var mant: u128 = 0;
    var frac: u32 = 0;
    var digits: usize = 0;
    var point = false;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '.') {
            if (point) return null;
            point = true;
            continue;
        }
        if (base == 10 and (c == 'e' or c == 'E')) break;
        const d = std.fmt.charToDigit(c, @intCast(base)) catch return null;
        digits += 1;
        mant = std.math.mul(u128, mant, base) catch return null;
        mant = std.math.add(u128, mant, d) catch return null;
        if (point) frac += 1;
    }
    if (digits == 0) return null;
    var exp: i64 = 0;
    if (i < s.len) {
        i += 1;
        var eneg = false;
        if (i < s.len and (s[i] == '+' or s[i] == '-')) {
            eneg = s[i] == '-';
            i += 1;
        }
        if (i == s.len) return null;
        while (i < s.len) : (i += 1) {
            if (s[i] < '0' or s[i] > '9') return null;
            exp = @min(exp * 10 + (s[i] - '0'), 100_000);
        }
        if (eneg) exp = -exp;
    }
    var scale: i64 = frac;
    if (base == 16) {
        // mant / 16^frac = mant * 5^(4 frac) / 10^(4 frac): exact in decimal
        var k: u32 = 0;
        while (k < frac * 4) : (k += 1) mant = std.math.mul(u128, mant, 5) catch return null;
        scale = @as(i64, frac) * 4;
        while (scale > 0 and mant % 10 == 0) {
            mant /= 10;
            scale -= 1;
        }
    }
    scale -= exp;
    if (scale < 0) {
        const p = pow10(@intCast(-scale)) orelse return if (mant == 0) .{ .neg = neg, .mant = 0, .scale = 0 } else null;
        mant = std.math.mul(u128, mant, p) catch return null;
        scale = 0;
    }
    if (scale > max_scale) {
        if (mant == 0) scale = 0 else return null;
    }
    return .{ .neg = neg, .mant = mant, .scale = @intCast(scale) };
}

/// `n` as an integer scaled to `to` decimals.
fn scaled(n: Num, to: u32) ?i128 {
    const p = pow10(to - n.scale) orelse return null;
    const m = std.math.mul(u128, n.mant, p) catch return null;
    if (m > std.math.maxInt(i128)) return null;
    const v: i128 = @intCast(m);
    return if (n.neg) -v else v;
}

const Format = struct { prefix: []const u8, spec: numfmt.Spec, suffix: []const u8 };

/// FORMAT's literal text and its one conversion; the error text when it is
/// not usable.
fn parseFormat(arena: std.mem.Allocator, f: []const u8) !union(enum) { ok: Format, err: []const u8 } {
    var prefix: std.ArrayList(u8) = .empty;
    var suffix: std.ArrayList(u8) = .empty;
    var spec: ?numfmt.Spec = null;
    var i: usize = 0;
    while (i < f.len) : (i += 1) {
        const c = f[i];
        const into = if (spec == null) &prefix else &suffix;
        if (c != '%') {
            try into.append(arena, c);
            continue;
        }
        i += 1;
        if (i == f.len) return .{ .err = try std.fmt.allocPrint(arena, "format '{s}' ends in %", .{f}) };
        if (f[i] == '%') {
            try into.append(arena, '%');
            continue;
        }
        if (spec != null) return .{ .err = try std.fmt.allocPrint(arena, "format '{s}' has too many % directives", .{f}) };
        var sp: numfmt.Spec = .{};
        while (i < f.len) : (i += 1) switch (f[i]) {
            '-' => sp.minus = true,
            '+' => sp.plus = true,
            ' ' => sp.space = true,
            '0' => sp.zero = true,
            '#' => sp.alt = true,
            else => break,
        };
        while (i < f.len and std.ascii.isDigit(f[i])) : (i += 1) sp.width = sp.width * 10 + (f[i] - '0');
        if (i < f.len and f[i] == '.') {
            i += 1;
            var p: usize = 0;
            while (i < f.len and std.ascii.isDigit(f[i])) : (i += 1) p = p * 10 + (f[i] - '0');
            sp.precision = p;
        }
        while (i < f.len and (f[i] == 'l' or f[i] == 'L')) i += 1;
        if (i == f.len) return .{ .err = try std.fmt.allocPrint(arena, "{s}: invalid conversion specification", .{f}) };
        if (std.mem.indexOfScalar(u8, "eEfFgG", f[i]) == null) return .{ .err = try std.fmt.allocPrint(arena, "wrong % directive type '{c}' was given in '{s}'", .{ f[i], f }) };
        sp.conv = f[i];
        spec = sp;
    }
    const sp = spec orelse return .{ .err = try std.fmt.allocPrint(arena, "format '{s}' has no % directive", .{f}) };
    return .{ .ok = .{ .prefix = prefix.items, .spec = sp, .suffix = suffix.items } };
}

pub fn run(ctx: *applet.Ctx, args_in: []const []const u8) anyerror!u8 {
    const args = try ctx.arena.alloc([]const u8, args_in.len);
    var after_dashes = false;
    for (args_in, 0..) |a, k| {
        if (std.mem.eql(u8, a, "--")) after_dashes = true;
        const numeric = !after_dashes and a.len > 1 and a[0] == '-' and (std.ascii.isDigit(a[1]) or a[1] == '.');
        args[k] = if (numeric) try std.mem.concat(ctx.arena, u8, &.{ marker, a }) else a;
    }
    var p: opts.Parser = .{
        .args = args,
        .shorts = "s:f:w",
        .permute = true,
        .longs = &.{
            .{ .name = "separator", .short = 's', .arg = true },
            .{ .name = "format", .short = 'f', .arg = true },
            .{ .name = "equal-width", .short = 'w' },
        },
    };
    var sep: []const u8 = "\n";
    var format: ?[]const u8 = null;
    var equal = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        's' => sep = std.mem.trimStart(u8, o.arg.?, marker),
        'f' => format = std.mem.trimStart(u8, o.arg.?, marker),
        else => equal = true,
    };
    const ops_raw = p.rest();
    if (ops_raw.len == 0) return ctx.usage("missing operand", .{});
    if (ops_raw.len > 3) return ctx.fail("extra operand '{s}'", .{std.mem.trimStart(u8, ops_raw[3], marker)});
    var texts: [3][]const u8 = undefined;
    for (ops_raw, 0..) |o, k| texts[k] = std.mem.trimStart(u8, o, marker);
    const texts_used = texts[0..ops_raw.len];
    var nums: [3]Num = undefined;
    for (texts_used, 0..) |t, k| {
        nums[k] = parseNum(t) orelse {
            if (std.ascii.eqlIgnoreCase(std.mem.trimStart(u8, t, "+-"), "nan")) return ctx.fail("invalid 'not-a-number' argument: '{s}'", .{t});
            return ctx.fail("invalid floating point argument: '{s}'", .{t});
        };
    }
    const one: Num = .{ .neg = false, .mant = 1, .scale = 0 };
    var first = one;
    var inc = one;
    var last: Num = undefined;
    switch (texts_used.len) {
        1 => {
            last = nums[0];
        },
        2 => {
            first = nums[0];
            last = nums[1];
        },
        else => {
            first = nums[0];
            inc = nums[1];
            last = nums[2];
        },
    }
    if (first.inf or inc.inf) return ctx.fail("invalid floating point argument: '{s}'", .{if (first.inf) texts_used[0] else texts_used[1]});
    if (inc.mant == 0) return ctx.fail("invalid Zero increment value: '{s}'", .{texts_used[texts_used.len - 2]});
    var fmt: ?Format = null;
    if (format) |f| {
        if (equal) return ctx.fail("format string may not be specified when printing equal width strings", .{});
        switch (try parseFormat(ctx.arena, f)) {
            .ok => |ok| fmt = ok,
            .err => |msg| return ctx.fail("{s}", .{msg}),
        }
    }
    const S = @max(first.scale, inc.scale, if (last.inf) 0 else last.scale);
    const P = @max(first.scale, inc.scale);
    const too_large = "number too large";
    var cur = scaled(first, S) orelse return ctx.fail(too_large, .{});
    const step = scaled(inc, S) orelse return ctx.fail(too_large, .{});
    const lim: i128 = if (last.inf) 0 else scaled(last, S) orelse return ctx.fail(too_large, .{});
    var width: usize = 0;
    if (equal) {
        var buf: [96]u8 = undefined;
        width = @max(fixedLen(&buf, scaled(first, S).?, S, P, first.neg), if (last.inf) 0 else fixedLen(&buf, lim, S, P, last.neg));
    }
    const up = step > 0;
    var scratch: std.heap.ArenaAllocator = .init(ctx.arena);
    var started = false;
    var neg_zero = first.neg and first.mant == 0;
    while (true) {
        if (!last.inf) {
            if (up) {
                if (cur > lim) break;
            } else if (cur < lim) break;
        } else if (up == last.neg) break;
        if (started) try ctx.out.writeAll(sep);
        started = true;
        if (fmt) |f| {
            _ = scratch.reset(.retain_capacity);
            const a = scratch.allocator();
            try ctx.out.writeAll(f.prefix);
            try numfmt.formatDec(a, ctx.out, f.spec, cur < 0 or neg_zero, try decimalOf(a, cur, S));
            try ctx.out.writeAll(f.suffix);
        } else {
            var buf: [96]u8 = undefined;
            const text = fixedText(&buf, cur, S, P, neg_zero);
            if (equal and text.len < width) {
                const neg = text[0] == '-';
                if (neg) try ctx.out.writeByte('-');
                try ctx.out.splatByteAll('0', width - text.len);
                try ctx.out.writeAll(if (neg) text[1..] else text);
            } else try ctx.out.writeAll(text);
        }
        neg_zero = false;
        cur = std.math.add(i128, cur, step) catch break;
    }
    if (started) try ctx.out.writeByte('\n');
    return 0;
}

/// `v / 10^S` as the digits of its magnitude and the power of ten.
fn decimalOf(a: std.mem.Allocator, v: i128, S: u32) !numfmt.Dec {
    const mag: u128 = @abs(v);
    return .{ .digits = try std.fmt.allocPrint(a, "{d}", .{mag}), .exp10 = -@as(i32, @intCast(S)) };
}

/// The text of `v / 10^S` with exactly `P` decimals (P <= S, and the digits
/// beyond P are zeros), in `buf`.
fn fixedText(buf: []u8, v: i128, S: u32, P: u32, neg_zero: bool) []const u8 {
    var tmp: [64]u8 = undefined;
    const mag: u128 = @abs(v) / (pow10(S - P) orelse 1);
    const digits = std.fmt.bufPrint(&tmp, "{d}", .{mag}) catch unreachable;
    var n: usize = 0;
    if (v < 0 or neg_zero) {
        buf[0] = '-';
        n = 1;
    }
    var int_len: usize = 0;
    if (digits.len > P) {
        int_len = digits.len - P;
        @memcpy(buf[n..][0..int_len], digits[0..int_len]);
        n += int_len;
    } else {
        buf[n] = '0';
        n += 1;
    }
    if (P > 0) {
        buf[n] = '.';
        n += 1;
        if (digits.len < P) {
            @memset(buf[n..][0 .. P - digits.len], '0');
            n += P - digits.len;
            @memcpy(buf[n..][0..digits.len], digits);
            n += digits.len;
        } else {
            @memcpy(buf[n..][0..P], digits[int_len..]);
            n += P;
        }
    }
    return buf[0..n];
}

fn fixedLen(buf: []u8, v: i128, S: u32, P: u32, neg_zero: bool) usize {
    return fixedText(buf, v, S, P, neg_zero and v == 0).len;
}

const misctest = @import("misctest.zig");

fn seqOut(args: []const []const u8) ![]const u8 {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    _ = try f.run(&run, args);
    return std.testing.allocator.dupe(u8, f.stdout());
}

test "exact decimal sums and the printed precision" {
    const t = std.testing;
    const cases = [_]struct { args: []const []const u8, want: []const u8 }{
        .{ .args = &.{ "0.1", "0.1", "0.5" }, .want = "0.1\n0.2\n0.3\n0.4\n0.5\n" },
        .{ .args = &.{ "1", "0.5", "3" }, .want = "1.0\n1.5\n2.0\n2.5\n3.0\n" },
        .{ .args = &.{ "0", "0.001", "0.003" }, .want = "0.000\n0.001\n0.002\n0.003\n" },
        .{ .args = &.{ "-w", "1", "5", "10" }, .want = "01\n06\n" },
        .{ .args = &.{ "-w", "-5", "2" }, .want = "-5\n-4\n-3\n-2\n-1\n00\n01\n02\n" },
        .{ .args = &.{ "-f", "%.1f", "0.05", "0.05", "0.2" }, .want = "0.0\n0.1\n0.2\n0.2\n" },
        .{ .args = &.{ "0x1.8", "3" }, .want = "1.5\n2.5\n" },
        .{ .args = &.{ "1e2", "1e2", "3e2" }, .want = "100\n200\n300\n" },
        .{ .args = &.{ "1e-7", "3e-7", "8e-7" }, .want = "0.0000001\n0.0000004\n0.0000007\n" },
        .{ .args = &.{ "-s", "", "3" }, .want = "123\n" },
        .{ .args = &.{ "18446744073709551615", "18446744073709551616" }, .want = "18446744073709551615\n18446744073709551616\n" },
    };
    for (cases) |c| {
        const got = try seqOut(c.args);
        defer t.allocator.free(got);
        try t.expectEqualStrings(c.want, got);
    }
}

test "an endless sequence stops when the reader closes" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    var small: [20]u8 = undefined;
    var w: Io.Writer = .fixed(&small);
    f.ctx.out = &w;
    try t.expectError(error.WriteFailed, f.run(&run, &.{ "1", "inf" }));
    try t.expect(std.mem.startsWith(u8, w.buffered(), "1\n2\n3\n"));
}

test "seq's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/seq.cases"), &run);
}
