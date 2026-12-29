//! Shared ground of the text1 group's applets (head, tail, wc, tee, tac,
//! nl, paste, ...): an input that is a file or `ctx.in`, the next chunk
//! of an input, and the counts of head and tail (`10`, `1K`, `2MB`).
//! std only.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");

/// The size of the buffer the group's applets give a file reader. Small
/// enough that the tests' long lines go past it.
pub const buf_size = 16384;

/// An input: the file `name` names, or `ctx.in` for `-`. Declare it with
/// `.{}`, `open` it where it stays (the reader points into it), `close`
/// it when done.
pub const Source = struct {
    file: ?Io.File = null,
    fr: Io.File.Reader = undefined,
    lim: Io.Reader.Limited = undefined,
    r: *Io.Reader = undefined,

    /// `buf` (not empty) is the file's buffer, and stdin's too when
    /// `ctx.in` has none: the applets look at what is buffered.
    pub fn open(s: *Source, ctx: *applet.Ctx, name: []const u8, buf: []u8) !void {
        if (std.mem.eql(u8, name, "-")) {
            s.file = null;
            if (ctx.in.buffer.len == 0) {
                s.lim = ctx.in.limited(.unlimited, buf);
                s.r = &s.lim.interface;
            } else s.r = ctx.in;
            return;
        }
        const f = try ctx.cwd.openFile(ctx.io, ctx.operand(name), .{});
        s.file = f;
        s.fr = f.readerStreaming(ctx.io, buf);
        s.r = &s.fr.interface;
    }

    pub fn close(s: *Source, ctx: *applet.Ctx) void {
        if (s.file) |f| f.close(ctx.io);
        s.file = null;
    }

    /// Why a read failed (after `error.ReadFailed` from the reader).
    pub fn readError(s: *const Source) anyerror {
        if (s.file != null) return s.fr.err orelse error.InputOutput;
        return error.InputOutput;
    }
};

/// The next buffered bytes of `r` (at least one), taken as they come;
/// null at the end of the input. The caller says how many it used with
/// `r.toss`.
pub fn chunk(r: *Io.Reader) error{ReadFailed}!?[]u8 {
    return r.peekGreedy(1) catch |e| switch (e) {
        error.EndOfStream => null,
        error.ReadFailed => error.ReadFailed,
    };
}

/// The name of an operand for a header or a message: `-` is the
/// standard input.
pub fn displayName(name: []const u8) []const u8 {
    return if (std.mem.eql(u8, name, "-")) "standard input" else name;
}

/// Bytes kept from an input that is read once: a tail-sized window. Data
/// goes in at the end and comes off the front; the front is reclaimed
/// lazily, so a long run of small drops costs no copying.
pub const Window = struct {
    buf: std.ArrayList(u8) = .empty,
    start: usize = 0,

    pub fn items(w: *const Window) []const u8 {
        return w.buf.items[w.start..];
    }

    pub fn append(w: *Window, gpa: std.mem.Allocator, bytes: []const u8) !void {
        if (w.start >= 65536 and w.start * 2 >= w.buf.items.len) {
            const live = w.buf.items[w.start..];
            @memmove(w.buf.items[0..live.len], live);
            w.buf.shrinkRetainingCapacity(live.len);
            w.start = 0;
        }
        try w.buf.appendSlice(gpa, bytes);
    }

    /// Takes `n` bytes off the front.
    pub fn drop(w: *Window, n: usize) void {
        w.start += n;
        if (w.start == w.buf.items.len) {
            w.buf.clearRetainingCapacity();
            w.start = 0;
        }
    }
};

/// An input read a line at a time, whatever the lines' length: a line
/// that fits what is buffered is a slice of it, a longer one is gathered.
pub const Lines = struct {
    r: *Io.Reader,
    delim: u8 = '\n',
    pending: std.ArrayList(u8) = .empty,
    used: usize = 0,

    pub const Line = struct {
        /// Without its terminator; valid until the next call.
        text: []const u8,
        /// Whether the terminator was there (the last line may lack it).
        terminated: bool,
    };

    pub fn next(l: *Lines, gpa: std.mem.Allocator) !?Line {
        if (l.used != 0) {
            l.r.toss(l.used);
            l.used = 0;
        }
        l.pending.clearRetainingCapacity();
        while (true) {
            const b = (try chunk(l.r)) orelse {
                if (l.pending.items.len != 0) return .{ .text = l.pending.items, .terminated = false };
                return null;
            };
            if (std.mem.indexOfScalar(u8, b, l.delim)) |i| {
                if (l.pending.items.len == 0) {
                    l.used = i + 1;
                    return .{ .text = b[0..i], .terminated = true };
                }
                try l.pending.appendSlice(gpa, b[0..i]);
                l.r.toss(i + 1);
                return .{ .text = l.pending.items, .terminated = true };
            }
            try l.pending.appendSlice(gpa, b);
            l.r.toss(b.len);
        }
    }
};

pub const Sign = enum { none, plus, minus };

pub const Count = struct { sign: Sign, n: u64 };

/// `[+-]DIGITS[SUFFIX]` as head and tail read a count: the suffixes b
/// (512), kB (1000), K, k, KiB (1024), MB, M, m, MiB, GB, G, g, GiB, and
/// T, P, E, Z, Y the same way; a number that does not fit is the largest
/// one. Null: not a count.
pub fn parseCount(s: []const u8) ?Count {
    var i: usize = 0;
    var sign: Sign = .none;
    if (i < s.len and (s[i] == '+' or s[i] == '-')) {
        sign = if (s[i] == '+') .plus else .minus;
        i += 1;
    }
    const d0 = i;
    var n: u64 = 0;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {
        const m = std.math.mul(u64, n, 10) catch std.math.maxInt(u64);
        n = std.math.add(u64, m, s[i] - '0') catch std.math.maxInt(u64);
    }
    if (i == d0) return null;
    const suf = s[i..];
    var mult: u64 = 1;
    if (suf.len != 0) {
        if (std.mem.eql(u8, suf, "b")) {
            mult = 512;
        } else {
            const letters = "KMGTPEZY";
            const up = std.ascii.toUpper(suf[0]);
            const at = std.mem.indexOfScalar(u8, letters, up) orelse return null;
            // k is the only lower-case letter GNU's K takes besides m and g..y
            const rest = suf[1..];
            var base: u64 = 1024;
            if (rest.len == 0) {} else if (std.mem.eql(u8, rest, "iB")) {
                if (suf[0] != up) return null;
            } else if (std.mem.eql(u8, rest, "B")) {
                // kB, MB, ... : powers of 1000 (K must be k: "KB" is 1000 too)
                base = 1000;
            } else return null;
            var k: usize = 0;
            mult = 1;
            while (k <= at) : (k += 1) mult = std.math.mul(u64, mult, base) catch std.math.maxInt(u64);
        }
    }
    return .{ .sign = sign, .n = std.math.mul(u64, n, mult) catch std.math.maxInt(u64) };
}

test "parseCount" {
    const t = std.testing;
    try t.expectEqual(@as(u64, 10), parseCount("10").?.n);
    try t.expectEqual(Sign.minus, parseCount("-3").?.sign);
    try t.expectEqual(Sign.plus, parseCount("+3").?.sign);
    try t.expectEqual(@as(u64, 512), parseCount("1b").?.n);
    try t.expectEqual(@as(u64, 1024), parseCount("1K").?.n);
    try t.expectEqual(@as(u64, 1024), parseCount("1k").?.n);
    try t.expectEqual(@as(u64, 1000), parseCount("1kB").?.n);
    try t.expectEqual(@as(u64, 2 * 1024 * 1024), parseCount("2M").?.n);
    try t.expectEqual(@as(u64, 2000000), parseCount("2MB").?.n);
    try t.expectEqual(@as(u64, 1024 * 1024 * 1024), parseCount("1GiB").?.n);
    try t.expectEqual(std.math.maxInt(u64), parseCount("99999999999999999999999").?.n);
    try t.expectEqual(std.math.maxInt(u64), parseCount("1Y").?.n);
    try t.expect(parseCount("") == null);
    try t.expect(parseCount("x") == null);
    try t.expect(parseCount("-") == null);
    try t.expect(parseCount("3x") == null);
    try t.expect(parseCount("3kiB") == null);
}

/// The tab stops of expand and unexpand (`-t LIST`): `N` is every N
/// columns; `A,B,C` are those columns; the last item may be `/N` (then
/// every multiple of N) or `+N` (then every N columns after the last
/// stop). Past the last stop of a plain list a tab is one blank.
pub const Tabs = struct {
    stops: []const u64 = &.{},
    step: u64 = 8,
    rel: u64 = 0,

    /// The first stop after column `col` (0-based), null when a tab is one blank.
    pub fn next(t: Tabs, col: u64) ?u64 {
        for (t.stops) |s| if (s > col) return s;
        if (t.step != 0) return (col / t.step + 1) * t.step;
        if (t.rel != 0) {
            const last = if (t.stops.len != 0) t.stops[t.stops.len - 1] else 0;
            return last + ((col - last) / t.rel + 1) * t.rel;
        }
        return null;
    }

    /// Where a tab at column `col` ends: the next stop, or one blank on.
    pub fn after(t: Tabs, col: u64) u64 {
        return t.next(col) orelse col + 1;
    }
};

/// The largest tab stop or step taken: more than any line has columns.
const max_tab: u64 = 1 << 40;

/// A `-t` list; null (and a message, exit status 1 is the caller's) when
/// it is not one.
pub fn parseTabs(ctx: *applet.Ctx, s: []const u8) !?Tabs {
    var stops: std.ArrayList(u64) = .empty;
    var tabs: Tabs = .{ .step = 0 };
    var it = std.mem.tokenizeAny(u8, s, ", \t");
    var any = false;
    while (it.next()) |item| {
        any = true;
        var digits = item;
        var kind: u8 = 0;
        if (item[0] == '/' or item[0] == '+') {
            kind = item[0];
            digits = item[1..];
            if (it.peek() != null) {
                _ = ctx.fail("'{c}' specifier only allowed with the last value", .{kind});
                return null;
            }
        }
        var n: u64 = 0;
        if (digits.len == 0) {
            _ = ctx.fail("tab size contains invalid character(s): '{s}'", .{item});
            return null;
        }
        for (digits) |c| {
            if (c < '0' or c > '9') {
                _ = ctx.fail("tab size contains invalid character(s): '{s}'", .{digits});
                return null;
            }
            const m = std.math.mul(u64, n, 10) catch std.math.maxInt(u64);
            n = std.math.add(u64, m, c - '0') catch std.math.maxInt(u64);
        }
        // a stop no output could reach (and sums of it would overflow)
        if (n > max_tab) {
            _ = ctx.fail("tab stop is too large '{s}'", .{digits});
            return null;
        }
        if (n == 0) {
            _ = ctx.fail("tab size cannot be 0", .{});
            return null;
        }
        switch (kind) {
            '/' => tabs.step = n,
            '+' => tabs.rel = n,
            else => {
                if (stops.items.len != 0 and n <= stops.items[stops.items.len - 1]) {
                    _ = ctx.fail("tab sizes must be ascending", .{});
                    return null;
                }
                try stops.append(ctx.arena, n);
            },
        }
    }
    // an empty list is the default: every 8 columns
    if (!any) return .{};
    tabs.stops = stops.items;
    // a lone number is a step: every N columns
    if (stops.items.len == 1 and tabs.step == 0 and tabs.rel == 0) {
        tabs.step = stops.items[0];
        tabs.stops = &.{};
    }
    return tabs;
}

/// `-4` and `-2,6` become `-t 4` and `-t 2,6`.
pub fn oldTabs(arena: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var ends = false;
    for (args) |a| {
        if (!ends and std.mem.eql(u8, a, "--")) ends = true;
        if (!ends and a.len > 1 and a[0] == '-' and a[1] >= '0' and a[1] <= '9' and
            std.mem.indexOfNone(u8, a[1..], "0123456789,") == null)
        {
            try out.append(arena, "-t");
            try out.append(arena, a[1..]);
        } else try out.append(arena, a);
    }
    return out.items;
}
