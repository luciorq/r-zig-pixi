//! head: the first lines or bytes of each operand (POSIX.1-2024 head, with
//! GNU's extensions). `-` and no operand are stdin. Options: -n N (lines,
//! default 10), -n -N (all but the last N lines), -c N, -c -N (all but the
//! last N bytes), -q (no headers), -v (always headers), -z (lines end at
//! NUL), the long forms --lines, --bytes, --quiet, --silent, --verbose,
//! --zero-terminated, counts with the suffixes b, K, M, G ... (1024s) and
//! kB, MB, GB ... (1000s), and the old form `-N` as the first argument
//! (`head -5 f`, `head -2q f g`, `head -5c f`, `head -2k f`). With several operands, or with -v, each
//! gets a `==> name <==` header, stdin as `standard input`. A file that
//! cannot be read gets a message, the others are still written, and the
//! exit status is 1.
//!
//! A count of the first N lines or bytes is read as far as it needs and
//! no further, so an endless input is fine. The "all but the last" forms
//! hold only the last N lines or bytes at a time.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");
const Io = std.Io;

const longs = [_]opts.Long{
    .{ .name = "lines", .arg = true, .short = 'n' },
    .{ .name = "bytes", .arg = true, .short = 'c' },
    .{ .name = "quiet", .short = 'q' },
    .{ .name = "silent", .short = 'q' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "zero-terminated", .short = 'z' },
};

/// `-5`, `-5q`, `-2vz`, `-5c`, `-2k` as the first argument: the old form
/// of `-n 5 -q`, `-c 5`, `-n 2k`. After the digits come letters in any
/// order: b, k or m (a multiplier of the count), c (bytes, not lines),
/// and the flags q, v, z.
fn oldForm(arena: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    if (args.len == 0) return args;
    const a = args[0];
    if (a.len < 2 or a[0] != '-') return args;
    var i: usize = 1;
    while (i < a.len and a[i] >= '0' and a[i] <= '9') i += 1;
    if (i == 1) return args;
    var mult: ?u8 = null;
    var bytes = false;
    for (a[i..]) |c| switch (c) {
        'b', 'k', 'm' => mult = c,
        'c' => bytes = true,
        'q', 'v', 'z' => {},
        else => return args,
    };
    var out: std.ArrayList([]const u8) = .empty;
    try out.append(arena, if (bytes) "-c" else "-n");
    try out.append(arena, if (mult) |m| try std.fmt.allocPrint(arena, "{s}{c}", .{ a[1..i], m }) else a[1..i]);
    for (a[i..]) |c| switch (c) {
        'q' => try out.append(arena, "-q"),
        'v' => try out.append(arena, "-v"),
        'z' => try out.append(arena, "-z"),
        else => {},
    };
    try out.appendSlice(arena, args[1..]);
    return out.items;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const argv = try oldForm(ctx.arena, args);
    var p: opts.Parser = .{ .args = argv, .shorts = "n:c:qvz", .longs = &longs, .permute = true };
    var bytes = false;
    var count: t1io.Count = .{ .sign = .none, .n = 10 };
    var headers: ?bool = null;
    var delim: u8 = '\n';
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'n', 'c' => {
            count = t1io.parseCount(o.arg.?) orelse
                return ctx.fail("invalid number of {s}: '{s}'", .{ if (o.short == 'n') "lines" else "bytes", o.arg.? });
            bytes = o.short == 'c';
        },
        'q' => headers = false,
        'v' => headers = true,
        'z' => delim = 0,
        else => unreachable,
    };
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    const show = headers orelse (operands.len > 1);
    const buf = try ctx.arena.alloc(u8, t1io.buf_size);
    var status: u8 = 0;
    var printed = false;
    for (operands) |name| {
        var src: t1io.Source = .{};
        src.open(ctx, name, buf) catch |err| {
            status = ctx.fail("cannot open '{s}' for reading: {s}", .{ name, applet.errText(err) });
            continue;
        };
        defer src.close(ctx);
        if (show) {
            if (printed) try ctx.out.writeAll("\n");
            try ctx.out.print("==> {s} <==\n", .{t1io.displayName(name)});
        }
        printed = true;
        const done = if (count.sign == .minus)
            (if (bytes) allButBytes(ctx, src.r, count.n) else allButLines(ctx, src.r, count.n, delim))
        else if (bytes) firstBytes(ctx, src.r, count.n) else firstLines(ctx, src.r, count.n, delim);
        done catch |err| switch (err) {
            error.ReadFailed => status = ctx.fail("error reading '{s}': {s}", .{ t1io.displayName(name), applet.errText(src.readError()) }),
            else => |e| return e,
        };
    }
    return status;
}

fn firstLines(ctx: *applet.Ctx, r: *Io.Reader, n: u64, delim: u8) !void {
    var left = n;
    while (left > 0) {
        const b = (try t1io.chunk(r)) orelse return;
        var end = b.len;
        var from: usize = 0;
        while (std.mem.indexOfScalarPos(u8, b, from, delim)) |at| {
            left -= 1;
            from = at + 1;
            if (left == 0) {
                end = from;
                break;
            }
        }
        try ctx.out.writeAll(b[0..end]);
        r.toss(end);
    }
}

fn firstBytes(ctx: *applet.Ctx, r: *Io.Reader, n: u64) !void {
    var left = n;
    while (left > 0) {
        const b = (try t1io.chunk(r)) orelse return;
        const k: usize = @intCast(@min(@as(u64, b.len), left));
        try ctx.out.writeAll(b[0..k]);
        r.toss(k);
        left -= k;
    }
}

/// Everything but the last `n` bytes: a byte leaves the window once `n`
/// more have come after it.
fn allButBytes(ctx: *applet.Ctx, r: *Io.Reader, n: u64) !void {
    var w: t1io.Window = .{};
    while (try t1io.chunk(r)) |b| {
        const len = b.len;
        if (w.items().len == 0 and n == 0) {
            try ctx.out.writeAll(b);
        } else {
            try w.append(ctx.arena, b);
            const have = w.items().len;
            if (have > n) {
                const emit: usize = @intCast(have - n);
                try ctx.out.writeAll(w.items()[0..emit]);
                w.drop(emit);
            }
        }
        r.toss(len);
    }
}

/// Everything but the last `n` lines: a line leaves the window once `n`
/// more lines have ended after it (a last line without its terminator
/// counts as a line).
fn allButLines(ctx: *applet.Ctx, r: *Io.Reader, n: u64, delim: u8) !void {
    var w: t1io.Window = .{};
    var ends: u64 = 0;
    while (try t1io.chunk(r)) |b| {
        const len = b.len;
        try w.append(ctx.arena, b);
        ends += std.mem.count(u8, b, &.{delim});
        r.toss(len);
        while (ends > n) try emitLine(ctx, &w, delim, &ends);
    }
    const rest = w.items();
    if (rest.len != 0 and rest[rest.len - 1] != delim and ends == n) try emitLine(ctx, &w, delim, &ends);
}

fn emitLine(ctx: *applet.Ctx, w: *t1io.Window, delim: u8, ends: *u64) !void {
    const items = w.items();
    const at = std.mem.indexOfScalar(u8, items, delim) orelse items.len - 1;
    try ctx.out.writeAll(items[0 .. at + 1]);
    w.drop(at + 1);
    if (ends.* > 0) ends.* -= 1;
}

test "head's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/head.cases"), &run);
}

/// An input that never ends and notes how much was asked of it.
const Endless = struct {
    reader: Io.Reader,
    served: usize = 0,

    fn stream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        _ = r;
        _ = w;
        _ = limit;
        return error.EndOfStream;
    }

    fn readVec(r: *Io.Reader, data: [][]u8) Io.Reader.Error!usize {
        _ = data;
        const self: *Endless = @fieldParentPtr("reader", r);
        const room = r.buffer[r.end..];
        for (room, 0..) |*c, i| c.* = if (i % 8 == 7) '\n' else 'x';
        r.end += room.len;
        self.served += room.len;
        return 0;
    }
};

test "head stops reading an endless input" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var env: std.process.Environ.Map = .init(arena);
    const buffer = try arena.alloc(u8, 256);
    var endless: Endless = .{ .reader = .{
        .vtable = &.{ .stream = Endless.stream, .readVec = Endless.readVec },
        .buffer = buffer,
        .seek = 0,
        .end = 0,
    } };
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{
        .io = std.testing.io,
        .arena = arena,
        .env = &env,
        .name = "head",
        .in = &endless.reader,
        .out = &out.writer,
        .err = &err.writer,
        .cwd = tmp.dir,
    };
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-n", "3" }));
    try std.testing.expectEqualStrings("xxxxxxx\nxxxxxxx\nxxxxxxx\n", out.written());
    try std.testing.expect(endless.served <= 256);
    out.clearRetainingCapacity();
    endless.served = 0;
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-c", "5" }));
    try std.testing.expectEqualStrings("xxxxx", out.written());
}

/// A reader with no buffer at all, that gives its text in one piece.
const Bare = struct {
    reader: Io.Reader,
    given: bool = false,

    fn stream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Bare = @fieldParentPtr("reader", r);
        if (self.given) return error.EndOfStream;
        self.given = true;
        const text = "one\ntwo\nthree\n";
        const n = limit.minInt(text.len);
        try w.writeAll(text[0..n]);
        return n;
    }
};

test "head on a reader without a buffer" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var env: std.process.Environ.Map = .init(arena);
    var bare: Bare = .{ .reader = .{ .vtable = &.{ .stream = Bare.stream }, .buffer = &.{}, .seek = 0, .end = 0 } };
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = std.testing.io, .arena = arena, .env = &env, .name = "head", .in = &bare.reader, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-n", "2" }));
    try std.testing.expectEqualStrings("one\ntwo\n", out.written());
}

test "head where the reference tool differs, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/head_hand.cases"), &run);
}
