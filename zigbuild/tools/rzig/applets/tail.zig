//! tail: the last lines or bytes of each operand (POSIX.1-2024 tail, with
//! GNU's extensions). `-` and no operand are stdin. Options: -n N (the last
//! N lines, default 10), -n +N (from line N on), -c N, -c +N (the same for
//! bytes), -q (no headers), -v (always headers), -z (lines end at NUL),
//! the long forms --lines, --bytes, --quiet, --silent, --verbose,
//! --zero-terminated, counts with the suffixes b, K, M, G ... (1024s) and
//! kB, MB, GB ... (1000s), and the old forms as the first argument: `-N`
//! (`tail -5 f`, `tail -2q f g`, `tail -5c f`) and `+N` (`tail +5 f`). With several
//! operands, or with -v, each gets a `==> name <==` header, stdin as
//! `standard input`. A file that cannot be read gets a message, the
//! others are still written, and the exit status is 1.
//!
//! -f, -F and --follow are not supported (exit status 2): rzig's tools
//! have no use for a command that never ends.
//!
//! The last N lines or bytes are kept as the input goes by, so memory is
//! what the output takes, not what the input is. `-n +N` and `-c +N`
//! stream.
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
    .{ .name = "follow", .short = 'f' },
};

/// `-5`, `-5q`, `+5`, `-5c`, `+2k` as the first argument: the old forms of
/// `-n 5 -q`, `-n +5`, `-c 5`, `-n +2k`. After the digits come letters in
/// any order: b, k or m (a multiplier of the count), c (bytes, not
/// lines), and the flags q, v, z.
fn oldForm(arena: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    if (args.len == 0) return args;
    const a = args[0];
    if (a.len < 2 or (a[0] != '-' and a[0] != '+')) return args;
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
    const digits = if (a[0] == '+') a[0..i] else a[1..i];
    try out.append(arena, if (mult) |m| try std.fmt.allocPrint(arena, "{s}{c}", .{ digits, m }) else digits);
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
    var p: opts.Parser = .{ .args = argv, .shorts = "n:c:qvzfF", .longs = &longs, .permute = true };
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
        'f', 'F' => return ctx.usage("following a file (-f, -F, --follow) is not supported", .{}),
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
        const done = if (count.sign == .plus)
            (if (bytes) fromByte(ctx, src.r, count.n) else fromLine(ctx, src.r, count.n, delim))
        else if (bytes) lastBytes(ctx, src.r, count.n) else lastLines(ctx, src.r, count.n, delim);
        done catch |err| switch (err) {
            error.ReadFailed => status = ctx.fail("error reading '{s}': {s}", .{ t1io.displayName(name), applet.errText(src.readError()) }),
            else => |e| return e,
        };
    }
    return status;
}

/// Takes the first line off the window; `ends` counts the delimiters in it.
fn dropLine(w: *t1io.Window, delim: u8, ends: *u64) void {
    const items = w.items();
    const at = std.mem.indexOfScalar(u8, items, delim) orelse items.len - 1;
    w.drop(at + 1);
    if (ends.* > 0) ends.* -= 1;
}

fn lastLines(ctx: *applet.Ctx, r: *Io.Reader, n: u64, delim: u8) !void {
    if (n == 0) return;
    var w: t1io.Window = .{};
    var ends: u64 = 0;
    while (try t1io.chunk(r)) |b| {
        const len = b.len;
        try w.append(ctx.arena, b);
        ends += std.mem.count(u8, b, &.{delim});
        r.toss(len);
        while (ends > n) dropLine(&w, delim, &ends);
    }
    // a last line without its terminator is a line too
    const rest = w.items();
    if (rest.len != 0 and rest[rest.len - 1] != delim and ends == n) dropLine(&w, delim, &ends);
    try ctx.out.writeAll(w.items());
}

fn lastBytes(ctx: *applet.Ctx, r: *Io.Reader, n: u64) !void {
    if (n == 0) return;
    var w: t1io.Window = .{};
    while (try t1io.chunk(r)) |b| {
        const len = b.len;
        try w.append(ctx.arena, b);
        r.toss(len);
        const have = w.items().len;
        if (have > n) w.drop(@intCast(have - n));
    }
    try ctx.out.writeAll(w.items());
}

fn fromLine(ctx: *applet.Ctx, r: *Io.Reader, n: u64, delim: u8) !void {
    var skip: u64 = if (n == 0) 0 else n - 1;
    while (skip > 0) {
        const b = (try t1io.chunk(r)) orelse return;
        var cut = b.len;
        var from: usize = 0;
        while (std.mem.indexOfScalarPos(u8, b, from, delim)) |at| {
            skip -= 1;
            from = at + 1;
            if (skip == 0) {
                cut = from;
                break;
            }
        }
        r.toss(cut);
    }
    _ = try r.streamRemaining(ctx.out);
}

fn fromByte(ctx: *applet.Ctx, r: *Io.Reader, n: u64) !void {
    const skip: u64 = if (n == 0) 0 else n - 1;
    r.discardAll64(skip) catch |e| switch (e) {
        error.EndOfStream => return,
        error.ReadFailed => return error.ReadFailed,
    };
    _ = try r.streamRemaining(ctx.out);
}

test "tail's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/tail.cases"), &run);
}

test "tail's old forms, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/tail_hand.cases"), &run);
}
