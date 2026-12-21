//! sleep: wait. Each operand is NUMBER[SUFFIX]: a non-negative decimal
//! (digits, a point, an exponent: `1`, `.5`, `5.`, `1e-1`; or 0x hex
//! digits with an optional point) and a suffix s (seconds, the default),
//! m, h or d; `inf` and `infinity` wait for ever. Several operands add up.
//! A bad operand is "invalid time interval" and status 1, before any
//! waiting. The time is kept in nanoseconds; a value too big for that is
//! the same as `inf`. No options; `--` is accepted, also after an operand (GNU).
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

/// More than any wait can be: the sum saturates here and means for ever.
const forever: u128 = 1 << 100;

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    var total: u128 = 0;
    for (operands) |a| {
        const ns = parseInterval(a) orelse return ctx.fail("invalid time interval '{s}'", .{a});
        total = @min(total +| ns, forever);
    }
    ctx.out.flush() catch {};
    const day: u128 = 86_400 * std.time.ns_per_s;
    while (total > 0) {
        const chunk: u128 = @min(total, day);
        // a timer may wake early (Windows' tick is 15 ms): sleep on until the clock says so
        const start = Io.Clock.awake.now(ctx.io);
        var left: u128 = chunk;
        while (left > 0) {
            try ctx.io.sleep(.fromNanoseconds(@intCast(left)), .awake);
            const done: i128 = start.durationTo(Io.Clock.awake.now(ctx.io)).toNanoseconds();
            left = if (done >= chunk) 0 else chunk - @as(u128, @intCast(@max(done, 0)));
        }
        if (total < forever) total -= chunk;
    }
    return 0;
}

/// An interval in nanoseconds (saturating at `forever`), or null.
pub fn parseInterval(text: []const u8) ?u128 {
    // strtod skips leading blanks
    const s = std.mem.trimStart(u8, text, " \t\n\r\x0b\x0c");
    if (s.len == 0) return null;
    var body = s;
    var unit: u128 = std.time.ns_per_s;
    switch (s[s.len - 1]) {
        's' => body = s[0 .. s.len - 1],
        'm' => {
            unit *= 60;
            body = s[0 .. s.len - 1];
        },
        'h' => {
            unit *= 3600;
            body = s[0 .. s.len - 1];
        },
        'd' => {
            unit *= 86400;
            body = s[0 .. s.len - 1];
        },
        else => {},
    }
    if (std.ascii.eqlIgnoreCase(body, "inf") or std.ascii.eqlIgnoreCase(body, "infinity")) return forever;
    if (body.len > 0 and body[0] == '+') body = body[1..];
    var base: u128 = 10;
    if (body.len > 2 and body[0] == '0' and (body[1] == 'x' or body[1] == 'X')) {
        base = 16;
        body = body[2..];
    }
    var mant: u128 = 0;
    var frac_digits: i32 = 0;
    var digits: usize = 0;
    var seen_point = false;
    var overflow = false;
    var i: usize = 0;
    while (i < body.len) : (i += 1) {
        const c = body[i];
        if (c == '.') {
            if (seen_point) return null;
            seen_point = true;
            continue;
        }
        if (base == 10 and (c == 'e' or c == 'E')) break;
        const d = std.fmt.charToDigit(c, @intCast(base)) catch return null;
        digits += 1;
        // beyond 30 significant digits only the size matters
        if (mant > (std.math.maxInt(u128) - 15) / base / 4) {
            overflow = true;
            if (!seen_point) frac_digits -= 1;
        } else {
            mant = mant * base + d;
            if (seen_point) frac_digits += 1;
        }
    }
    if (digits == 0) return null;
    var exp: i32 = 0;
    if (i < body.len) {
        i += 1; // the e
        var neg = false;
        if (i < body.len and (body[i] == '+' or body[i] == '-')) {
            neg = body[i] == '-';
            i += 1;
        }
        if (i == body.len) return null;
        var e: i32 = 0;
        while (i < body.len) : (i += 1) {
            if (body[i] < '0' or body[i] > '9') return null;
            e = @min(e * 10 + (body[i] - '0'), 100_000);
        }
        exp = if (neg) -e else e;
    }
    if (mant == 0) return 0;
    // value = mant * base^-frac_digits * 10^exp * unit; hex has no exponent
    var v = mant;
    var fd = frac_digits;
    if (base == 16) {
        // hex fraction: divide by 16^fd
        v = mulSat(v, unit);
        while (fd > 0) : (fd -= 1) v /= 16;
        return @min(v, forever);
    }
    var e10: i32 = exp - fd;
    v = mulSat(v, unit);
    if (overflow) v = forever;
    while (e10 > 0 and v < forever) : (e10 -= 1) v = mulSat(v, 10);
    while (e10 < 0 and v > 0) : (e10 += 1) v /= 10;
    return @min(v, forever);
}

fn mulSat(a: u128, b: u128) u128 {
    return @min(a *| b, forever);
}

const misctest = @import("misctest.zig");

test "intervals: units, fractions, exponents, hex, sums" {
    const t = std.testing;
    const ns = std.time.ns_per_s;
    try t.expectEqual(@as(?u128, 0), parseInterval("0"));
    try t.expectEqual(@as(?u128, ns), parseInterval("1"));
    try t.expectEqual(@as(?u128, ns), parseInterval("1s"));
    try t.expectEqual(@as(?u128, 60 * ns), parseInterval("1m"));
    try t.expectEqual(@as(?u128, 7200 * ns), parseInterval("2h"));
    try t.expectEqual(@as(?u128, 86400 * ns), parseInterval("1d"));
    try t.expectEqual(@as(?u128, ns / 2), parseInterval(".5"));
    try t.expectEqual(@as(?u128, 5 * ns), parseInterval("5."));
    try t.expectEqual(@as(?u128, ns / 10), parseInterval("1e-1"));
    try t.expectEqual(@as(?u128, 150 * ns), parseInterval("1.5e2"));
    try t.expectEqual(@as(?u128, 3 * ns / 10), parseInterval("0.005m"));
    try t.expectEqual(@as(?u128, 16 * ns), parseInterval("0x10"));
    try t.expectEqual(@as(?u128, ns / 2), parseInterval("0x0.8"));
    try t.expectEqual(@as(?u128, ns / 5), parseInterval("+0.2"));
    try t.expectEqual(@as(?u128, 1), parseInterval("0.000000001"));
    try t.expectEqual(@as(?u128, 0), parseInterval("0.0000000001"));
    try t.expectEqual(@as(?u128, forever), parseInterval("inf"));
    try t.expectEqual(@as(?u128, forever), parseInterval("INFINITY"));
    try t.expectEqual(@as(?u128, forever), parseInterval("1e999"));
    try t.expectEqual(@as(?u128, forever), parseInterval("99999999999999999999999999999999999999999999999"));
}

test "bad intervals" {
    const t = std.testing;
    for ([_][]const u8{ "", "abc", "1x", "-1", "1e", "1e+", "0.0.1", ".", "s", "1 s", "1ss", "0x", "nan", "1,5", "e5" }) |s| {
        try t.expect(parseInterval(s) == null);
    }
}

test "sleep waits at least the time asked" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    const start = Io.Clock.awake.now(io);
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "0.03", "0.03s" }));
    const took = start.durationTo(Io.Clock.awake.now(io)).toMilliseconds();
    try t.expect(took >= 55);
    try t.expect(took < 5000);
}

test "sleep's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sleep.cases"), &run);
}
