//! printf: `printf FORMAT [ARGUMENT]...`, POSIX's printf utility with GNU's
//! reading of it. There are no options; a first `--` is skipped, a first
//! `--help` or `--version` is status 2 (there is no text), and any other
//! first word is the format (`printf -x` prints -x).
//!
//! The format's escapes: \a \b \e \f \n \r \t \v \\ \" \NNN (one to three
//! octal digits) \xHH (one or two hex digits) \uHHHH \UHHHHHHHH (written
//! as UTF-8) and \c (stop: nothing more is written); any other backslash
//! stays as it is. Conversions: %d %i %u %o %x %X (64-bit integers: a
//! negative argument to %u %o %x %X wraps), %e %E %f %F %g %G (doubles,
//! converted exactly as C does), %c (the first byte), %s, %b (the argument
//! with echo's escapes, \0NNN octal, \c stopping all output), %%. Flags
//! `-+ 0#'`, a width and a precision, each a number or `*` (an argument),
//! and the length letters h l ll L j z t (ignored) are taken. %a, %n,
//! %q and positional `%1$s` are invalid conversions.
//!
//! The format is used again while arguments remain, as long as a pass
//! used some; a missing argument is empty (%s %c %b) or 0. A number is
//! decimal, 0x hex, 0 octal (or floating point for %e %f %g), or 'X / "X
//! for the byte X; a bad one prints a message, counts as what was read
//! (0 if nothing), and makes the status 1 while the output continues, as
//! GNU printf does. An invalid conversion or escape is a message, status
//! 1, and the end of the output. An argument left over by a format with
//! no conversion is a warning.
//!
//! `runDash` is the shell's printf under the strict switch (sh.zig): dash's
//! status 2 for an invalid directive ("%q: invalid directive") and the length
//! letters (`%ld`) are invalid there.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const numfmt = @import("numfmt.zig");

const NumStatus = enum { ok, partial, nonnumeric, range };

const IntValue = struct { neg: bool = false, mag: u128 = 0, status: NumStatus = .ok, char_rest: bool = false };

fn isSpace(c: u8) bool {
    return c == ' ' or (c >= 9 and c <= 13);
}

/// A C integer in the strtoimax(…, 0) style, or 'X.
fn parseInt(text: []const u8) IntValue {
    var i: usize = 0;
    while (i < text.len and isSpace(text[i])) i += 1;
    if (i < text.len and (text[i] == '\'' or text[i] == '"')) {
        if (i + 1 >= text.len) return .{ .status = .nonnumeric };
        return .{ .mag = text[i + 1], .char_rest = text.len > i + 2 };
    }
    var v: IntValue = .{};
    if (i < text.len and (text[i] == '-' or text[i] == '+')) {
        v.neg = text[i] == '-';
        i += 1;
    }
    if (i >= text.len) return .{ .status = .nonnumeric };
    var base: u8 = 10;
    if (text[i] == '0' and i + 2 < text.len and (text[i + 1] == 'x' or text[i + 1] == 'X') and std.ascii.isHex(text[i + 2])) {
        base = 16;
        i += 2;
    } else if (text[i] == '0') {
        base = 8;
    }
    const start = i;
    var over = false;
    while (i < text.len) : (i += 1) {
        const d = std.fmt.charToDigit(text[i], base) catch break;
        const m = std.math.mul(u128, v.mag, base) catch {
            over = true;
            break;
        };
        v.mag = std.math.add(u128, m, d) catch {
            over = true;
            break;
        };
    }
    if (over) {
        v.mag = std.math.maxInt(u128);
        v.status = .range;
        return v;
    }
    if (i == start) return .{ .status = .nonnumeric };
    if (i < text.len) v.status = .partial;
    return v;
}

/// The longest prefix of `text` (after blanks) that strtod would read.
fn floatPrefix(text: []const u8) struct { start: usize, end: usize } {
    var i: usize = 0;
    while (i < text.len and isSpace(text[i])) i += 1;
    const start = i;
    if (i < text.len and (text[i] == '-' or text[i] == '+')) i += 1;
    const rest = text[i..];
    if (rest.len >= 3 and std.ascii.eqlIgnoreCase(rest[0..3], "nan")) return .{ .start = start, .end = i + 3 };
    if (rest.len >= 8 and std.ascii.eqlIgnoreCase(rest[0..8], "infinity")) return .{ .start = start, .end = i + 8 };
    if (rest.len >= 3 and std.ascii.eqlIgnoreCase(rest[0..3], "inf")) return .{ .start = start, .end = i + 3 };
    var hex = false;
    if (rest.len >= 3 and rest[0] == '0' and (rest[1] == 'x' or rest[1] == 'X') and (std.ascii.isHex(rest[2]) or (rest[2] == '.' and rest.len > 3 and std.ascii.isHex(rest[3])))) {
        hex = true;
        i += 2;
    }
    var digits: usize = 0;
    while (i < text.len and (if (hex) std.ascii.isHex(text[i]) else std.ascii.isDigit(text[i]))) : (i += 1) digits += 1;
    if (i < text.len and text[i] == '.') {
        i += 1;
        while (i < text.len and (if (hex) std.ascii.isHex(text[i]) else std.ascii.isDigit(text[i]))) : (i += 1) digits += 1;
    }
    if (digits == 0) return .{ .start = start, .end = start };
    const e1: u8 = if (hex) 'p' else 'e';
    if (i < text.len and std.ascii.toLower(text[i]) == e1) {
        var j = i + 1;
        if (j < text.len and (text[j] == '-' or text[j] == '+')) j += 1;
        if (j < text.len and std.ascii.isDigit(text[j])) {
            while (j < text.len and std.ascii.isDigit(text[j])) j += 1;
            i = j;
        }
    }
    return .{ .start = start, .end = i };
}

const FloatValue = struct { v: f64 = 0, status: NumStatus = .ok, char_rest: bool = false };

fn parseFloatArg(text: []const u8) FloatValue {
    var i: usize = 0;
    while (i < text.len and isSpace(text[i])) i += 1;
    if (i < text.len and (text[i] == '\'' or text[i] == '"')) {
        if (i + 1 >= text.len) return .{ .status = .nonnumeric };
        return .{ .v = @floatFromInt(text[i + 1]), .char_rest = text.len > i + 2 };
    }
    const p = floatPrefix(text);
    if (p.end == p.start) return .{ .status = .nonnumeric };
    var v = std.fmt.parseFloat(f64, text[p.start..p.end]) catch return .{ .status = .nonnumeric };
    // strtod keeps the sign of a NaN
    if (std.math.isNan(v) and text[p.start] == '-') v = std.math.copysign(v, -1.0);
    return .{ .v = v, .status = if (p.end < text.len) .partial else .ok };
}

const Printer = struct {
    ctx: *applet.Ctx,
    ops: []const []const u8,
    idx: usize = 0,
    status: u8 = 0,
    /// \c: no more output at all
    stop: bool = false,
    /// an error that ends the output
    fatal: bool = false,
    scratch: std.heap.ArenaAllocator,
    /// dash's reading of what is invalid (`runDash`).
    dash: bool = false,

    fn nextArg(p: *Printer) ?[]const u8 {
        if (p.idx >= p.ops.len) return null;
        p.idx += 1;
        return p.ops[p.idx - 1];
    }

    fn numberError(p: *Printer, status: NumStatus, arg: []const u8) void {
        switch (status) {
            .ok => {},
            .partial => p.ctx.warn("'{s}': value not completely converted", .{arg}),
            .nonnumeric => p.ctx.warn("'{s}': expected a numeric value", .{arg}),
            .range => p.ctx.warn("'{s}': Numerical result out of range", .{arg}),
        }
        if (status != .ok) p.status = 1;
    }

    fn charWarn(p: *Printer, arg: []const u8) void {
        p.ctx.warn("warning: {s}: character(s) following character constant have been ignored", .{arg[1..]});
    }

    /// The next argument as a signed 64-bit number (for `*`, %d %i).
    fn signedArg(p: *Printer) i64 {
        const arg = p.nextArg() orelse return 0;
        const v = parseInt(arg);
        if (v.char_rest) p.charWarn(arg);
        var st = v.status;
        var out: i64 = 0;
        if (v.neg) {
            if (v.mag > (@as(u128, 1) << 63)) {
                out = std.math.minInt(i64);
                st = .range;
            } else out = @intCast(-@as(i128, @intCast(v.mag)));
        } else {
            if (v.mag > std.math.maxInt(i64)) {
                out = std.math.maxInt(i64);
                st = .range;
            } else out = @intCast(v.mag);
        }
        p.numberError(st, arg);
        return out;
    }

    fn unsignedArg(p: *Printer) u64 {
        const arg = p.nextArg() orelse return 0;
        const v = parseInt(arg);
        if (v.char_rest) p.charWarn(arg);
        var st = v.status;
        var out: u64 = 0;
        if (v.mag > std.math.maxInt(u64)) {
            out = std.math.maxInt(u64);
            st = .range;
        } else {
            out = @intCast(v.mag);
            if (v.neg) out = 0 -% out;
        }
        p.numberError(st, arg);
        return out;
    }

    fn floatArg(p: *Printer) f64 {
        const arg = p.nextArg() orelse return 0;
        const v = parseFloatArg(arg);
        if (v.char_rest) p.charWarn(arg);
        p.numberError(v.status, arg);
        return v.v;
    }

    fn invalid(p: *Printer, text: []const u8) void {
        p.ctx.warn("{s}: invalid {s}", .{ text, if (p.dash) "directive" else "conversion specification" });
        p.status = if (p.dash) 2 else 1;
        p.fatal = true;
    }

    fn pad(p: *Printer, spec: numfmt.Spec, body: []const u8) !void {
        const w = spec.width;
        const fill = if (w > body.len) w - body.len else 0;
        if (!spec.minus) try p.ctx.out.splatByteAll(' ', fill);
        try p.ctx.out.writeAll(body);
        if (spec.minus) try p.ctx.out.splatByteAll(' ', fill);
    }

    /// One pass over the format.
    fn format(p: *Printer, fmt: []const u8) !void {
        var i: usize = 0;
        while (i < fmt.len and !p.stop and !p.fatal) {
            const c = fmt[i];
            if (c == '\\') {
                var buf: [8]u8 = undefined;
                const r = escape(fmt[i..], .format, &buf);
                switch (r.result) {
                    .bytes => |b| try p.ctx.out.writeAll(b),
                    .stop => p.stop = true,
                    .missing_hex => {
                        p.ctx.warn("missing hexadecimal number in escape", .{});
                        p.status = 1;
                        p.fatal = true;
                    },
                    .bad_unicode => {
                        p.ctx.warn("invalid universal character name {s}", .{fmt[i .. i + r.used]});
                        p.status = 1;
                        p.fatal = true;
                    },
                }
                i += r.used;
                continue;
            }
            if (c != '%') {
                try p.ctx.out.writeByte(c);
                i += 1;
                continue;
            }
            if (i + 1 < fmt.len and fmt[i + 1] == '%') {
                try p.ctx.out.writeByte('%');
                i += 2;
                continue;
            }
            i = try p.conversion(fmt, i);
        }
    }

    /// The conversion starting at fmt[at] == '%'; the index after it.
    fn conversion(p: *Printer, fmt: []const u8, at: usize) !usize {
        var i = at + 1;
        var spec: numfmt.Spec = .{};
        while (i < fmt.len) : (i += 1) switch (fmt[i]) {
            '-' => spec.minus = true,
            '+' => spec.plus = true,
            ' ' => spec.space = true,
            '0' => spec.zero = true,
            '#' => spec.alt = true,
            '\'' => {},
            else => break,
        };
        if (i < fmt.len and fmt[i] == '*') {
            i += 1;
            const w = p.signedArg();
            if (w < 0) spec.minus = true;
            spec.width = @intCast(@min(@abs(w), 1 << 30));
        } else while (i < fmt.len and std.ascii.isDigit(fmt[i])) : (i += 1) {
            spec.width = spec.width *| 10 +| (fmt[i] - '0');
        }
        if (i < fmt.len and fmt[i] == '.') {
            i += 1;
            spec.precision = 0;
            if (i < fmt.len and fmt[i] == '*') {
                i += 1;
                const n = p.signedArg();
                spec.precision = if (n < 0) null else @intCast(@min(n, 1 << 30));
            } else while (i < fmt.len and std.ascii.isDigit(fmt[i])) : (i += 1) {
                spec.precision = spec.precision.? *| 10 +| (fmt[i] - '0');
            }
        }
        while (i < fmt.len and std.mem.indexOfScalar(u8, "hlLjzt", fmt[i]) != null) {
            if (p.dash) {
                p.invalid(fmt[at .. i + 1]);
                return fmt.len;
            }
            i += 1;
        }
        if (i >= fmt.len) {
            p.invalid(fmt[at..]);
            return fmt.len;
        }
        const conv = fmt[i];
        i += 1;
        spec.conv = conv;
        _ = p.scratch.reset(.retain_capacity);
        const a = p.scratch.allocator();
        switch (conv) {
            'd', 'i' => {
                const v = p.signedArg();
                spec.conv = 'd';
                try numfmt.formatInt(a, p.ctx.out, spec, v < 0, @abs(v));
            },
            'u', 'o', 'x', 'X' => try numfmt.formatInt(a, p.ctx.out, spec, false, p.unsignedArg()),
            'e', 'E', 'f', 'F', 'g', 'G' => try numfmt.formatFloat(a, p.ctx.out, spec, p.floatArg()),
            's' => {
                var s = p.nextArg() orelse "";
                if (spec.precision) |n| s = s[0..@min(n, s.len)];
                try p.pad(spec, s);
            },
            'c' => {
                const s = p.nextArg() orelse "";
                const one: [1]u8 = .{if (s.len > 0) s[0] else 0};
                try p.pad(spec, &one);
            },
            'b' => {
                const s = p.nextArg() orelse "";
                var out: std.ArrayList(u8) = .empty;
                const stopped = try expandB(a, &out, s);
                var body: []const u8 = out.items;
                if (spec.precision) |n| body = body[0..@min(n, body.len)];
                try p.pad(spec, body);
                if (stopped) p.stop = true;
            },
            else => p.invalid(fmt[at..i]),
        }
        return i;
    }
};

const EscMode = enum { format, b };

const EscResult = union(enum) { bytes: []const u8, stop, missing_hex, bad_unicode };

/// The escape at text[0] == '\\': what it stands for (in `buf` when it is
/// made of bytes) and how many bytes of `text` it used.
fn escape(text: []const u8, mode: EscMode, buf: *[8]u8) struct { result: EscResult, used: usize } {
    if (text.len < 2) return .{ .result = .{ .bytes = text[0..1] }, .used = 1 };
    const c = text[1];
    const simple: ?u8 = switch (c) {
        'a' => 7,
        'b' => 8,
        'e' => 27,
        'f' => 12,
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        'v' => 11,
        '\\' => '\\',
        '"' => '"',
        else => null,
    };
    if (simple) |b| {
        buf[0] = b;
        return .{ .result = .{ .bytes = buf[0..1] }, .used = 2 };
    }
    switch (c) {
        'c' => return .{ .result = .stop, .used = 2 },
        '0'...'7' => {
            // format: up to three octal digits; %b: \0 and up to three more
            var i: usize = 2;
            var v: u32 = c - '0';
            const max_more: usize = if (mode == .b and c == '0') 3 else 2;
            var n: usize = 0;
            while (n < max_more and i < text.len and text[i] >= '0' and text[i] <= '7') : (n += 1) {
                v = v * 8 + (text[i] - '0');
                i += 1;
            }
            buf[0] = @truncate(v);
            return .{ .result = .{ .bytes = buf[0..1] }, .used = i };
        },
        'x' => {
            var i: usize = 2;
            var v: u32 = 0;
            var n: usize = 0;
            while (n < 2 and i < text.len and std.ascii.isHex(text[i])) : (n += 1) {
                v = v * 16 + (std.fmt.charToDigit(text[i], 16) catch unreachable);
                i += 1;
            }
            if (n == 0) {
                if (mode == .b) return .{ .result = .{ .bytes = text[0..2] }, .used = 2 };
                return .{ .result = .missing_hex, .used = 2 };
            }
            buf[0] = @truncate(v);
            return .{ .result = .{ .bytes = buf[0..1] }, .used = i };
        },
        'u', 'U' => {
            const want: usize = if (c == 'u') 4 else 8;
            var i: usize = 2;
            var v: u32 = 0;
            var n: usize = 0;
            while (n < want and i < text.len and std.ascii.isHex(text[i])) : (n += 1) {
                v = v *% 16 +% (std.fmt.charToDigit(text[i], 16) catch unreachable);
                i += 1;
            }
            if (n < want) return .{ .result = .missing_hex, .used = i };
            if (v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF)) return .{ .result = .bad_unicode, .used = i };
            const len = std.unicode.utf8Encode(@intCast(v), buf) catch return .{ .result = .bad_unicode, .used = i };
            return .{ .result = .{ .bytes = buf[0..len] }, .used = i };
        },
        else => return .{ .result = .{ .bytes = text[0..2] }, .used = 2 },
    }
}

/// %b's argument with its escapes undone, appended to `out`; true when \c
/// asked for no more output.
fn expandB(a: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !bool {
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] != '\\') {
            try out.append(a, s[i]);
            i += 1;
            continue;
        }
        var buf: [8]u8 = undefined;
        const r = escape(s[i..], .b, &buf);
        switch (r.result) {
            .bytes => |b| try out.appendSlice(a, b),
            .stop => return true,
            // a bad \u in %b stays as it is
            .missing_hex, .bad_unicode => try out.appendSlice(a, s[i .. i + r.used]),
        }
        i += r.used;
    }
    return false;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runMode(ctx, args, false);
}

/// The shell's printf under the strict switch: dash's reading of what is invalid.
pub fn runDash(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return runMode(ctx, args, true);
}

fn runMode(ctx: *applet.Ctx, args: []const []const u8, dash: bool) anyerror!u8 {
    var rest = args;
    if (rest.len > 0 and (std.mem.eql(u8, rest[0], "--help") or std.mem.eql(u8, rest[0], "--version"))) return ctx.usage("unknown option {s}", .{rest[0]});
    if (rest.len > 0 and std.mem.eql(u8, rest[0], "--")) rest = rest[1..];
    if (rest.len == 0) return ctx.usage("missing operand", .{});
    const fmt = rest[0];
    var p: Printer = .{ .ctx = ctx, .ops = rest[1..], .scratch = .init(ctx.arena), .dash = dash };
    while (true) {
        const before = p.idx;
        try p.format(fmt);
        if (p.stop or p.fatal or p.idx >= p.ops.len) break;
        if (p.idx == before) {
            ctx.warn("warning: ignoring excess arguments, starting with '{s}'", .{p.ops[p.idx]});
            break;
        }
    }
    return p.status;
}

const misctest = @import("misctest.zig");

fn runOut(args: []const []const u8) !struct { text: []const u8, status: u8, err: []const u8 } {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const st = try f.run(&run, args);
    return .{ .text = try std.testing.allocator.dupe(u8, f.stdout()), .status = st, .err = try std.testing.allocator.dupe(u8, f.stderr()) };
}

fn expectOut(args: []const []const u8, want: []const u8, status: u8) !void {
    const r = try runOut(args);
    defer std.testing.allocator.free(r.text);
    defer std.testing.allocator.free(r.err);
    try std.testing.expectEqualStrings(want, r.text);
    try std.testing.expectEqual(status, r.status);
}

test "bytes, not characters: %c, %s precision and 'X take bytes" {
    try expectOut(&.{ "%c|", "\xc3\xa9" }, "\xc3|", 0);
    try expectOut(&.{ "%.1s|", "\xc3\xa9" }, "\xc3|", 0);
    try expectOut(&.{ "%d\n", "'\xc3\xa9" }, "195\n", 0);
    try expectOut(&.{ "%3s|", "\xc3\xa9" }, " \xc3\xa9|", 0);
}

test "unicode escapes are UTF-8" {
    try expectOut(&.{"\\u00e9\\U0001F600"}, "\xc3\xa9\xf0\x9f\x98\x80", 0);
    try expectOut(&.{"\\ud800"}, "", 1);
    try expectOut(&.{ "%b", "\\u0041\\x4" }, "A\x04", 0);
}

test "integers: bases, characters, ranges" {
    try expectOut(&.{ "%d %d %d %d\n", "0x1f", "010", "-5", "+7" }, "31 8 -5 7\n", 0);
    try expectOut(&.{ "%d\n", "3x" }, "3\n", 1);
    try expectOut(&.{ "%d\n", "" }, "0\n", 1);
    try expectOut(&.{ "%d\n", "9223372036854775808" }, "9223372036854775807\n", 1);
    try expectOut(&.{ "%d\n", "-9223372036854775809" }, "-9223372036854775808\n", 1);
    try expectOut(&.{ "%u\n", "-1" }, "18446744073709551615\n", 0);
    try expectOut(&.{ "%u\n", "18446744073709551616" }, "18446744073709551615\n", 1);
    try expectOut(&.{ "%x %o %X\n", "-1", "-1", "255" }, "ffffffffffffffff 1777777777777777777777 FF\n", 0);
    try expectOut(&.{ "%d\n", "'A", "\"b" }, "65\n98\n", 0);
    try expectOut(&.{ "%d\n", "0x" }, "0\n", 1);
    try expectOut(&.{ "%d\n", "08" }, "0\n", 1);
    try expectOut(&.{ "%d\n", " 7" }, "7\n", 0);
    try expectOut(&.{ "%d\n", "7 " }, "7\n", 1);
}

test "floats: exact, hex, inf, nan, characters" {
    try expectOut(&.{ "%.2f %.2f %.0f %.0f\n", "2.675", "0.125", "0.5", "1.5" }, "2.67 0.12 0 2\n", 0);
    try expectOut(&.{ "%f %f %f\n", "0x10", "1e3", ".5" }, "16.000000 1000.000000 0.500000\n", 0);
    try expectOut(&.{ "%f %f %f %f\n", "inf", "-inf", "nan", "-nan" }, "inf -inf nan -nan\n", 0);
    try expectOut(&.{ "%f\n", "1e" }, "1.000000\n", 1);
    try expectOut(&.{ "%f\n", "abc" }, "0.000000\n", 1);
    try expectOut(&.{ "%g %G\n", "1e-10", "1e5" }, "1e-10 100000\n", 0);
    try expectOut(&.{ "%5.1f|%-8.2e|\n", "3.14159", "31415.9" }, "  3.1|3.14e+04|\n", 0);
}

test "star width and precision" {
    try expectOut(&.{ "%*d|%-*d|%.*f\n", "4", "5", "4", "5", "2", "3.14159" }, "   5|5   |3.14\n", 0);
    try expectOut(&.{ "[%*s]", "-4", "a" }, "[a   ]", 0);
    try expectOut(&.{ "%.*d|", "-1", "5" }, "5|", 0);
}

test "format reuse, missing arguments, excess arguments" {
    try expectOut(&.{ "%s=%s\n", "a", "b", "c" }, "a=b\nc=\n", 0);
    try expectOut(&.{ "%d %s|", "1" }, "1 |", 0);
    try expectOut(&.{"%d|%c|%s|%b|\n"}, "0|\x00|||\n", 0);
    try expectOut(&.{ "no conversion\n", "a", "b" }, "no conversion\n", 0);
    try expectOut(&.{ "%s\n", "1", "2", "3" }, "1\n2\n3\n", 0);
    try expectOut(&.{ "%%\n", "x" }, "%\n", 0);
}

test "\\c stops everything" {
    try expectOut(&.{ "a\\cb%s", "z" }, "a", 0);
    try expectOut(&.{ "%b|%b", "a\\cb", "z" }, "a", 0);
    try expectOut(&.{ "%s\\c%s", "x", "y" }, "x", 0);
}

test "errors end the output" {
    try expectOut(&.{ "ab%z", "1" }, "ab", 1);
    try expectOut(&.{"\\061\\x\\n"}, "1", 1);
    try expectOut(&.{"%"}, "", 1);
    try expectOut(&.{ "%5b|", "ab" }, "   ab|", 0);
}

test "printf's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/printf.cases"), &run);
}
