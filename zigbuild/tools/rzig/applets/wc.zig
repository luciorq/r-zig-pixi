//! wc: lines, words and bytes of each operand (POSIX.1-2024 wc, with GNU's
//! extensions). `-` and no operand are stdin. Options: -l (newlines), -w
//! (words: runs of bytes that are not blank, tab, newline, vertical tab,
//! form feed or carriage return), -c (bytes), -m (characters: bytes, as in
//! the C locale), -L (the length of the longest line: a printable ASCII
//! byte is one column, a tab goes to the next multiple of 8, newline, CR
//! and form feed end the line, every other byte has no width),
//! --total=auto|always|only|never, --files0-from=FILE (names separated by
//! NUL, `-` for stdin), and the long forms --lines, --words, --bytes,
//! --chars, --max-line-length. Without a count option: -lwc. The columns
//! always come in the order lines, words, characters, bytes, longest line.
//!
//! Each number is right-aligned in a column of the width GNU wc uses:
//! none (1) for a single count of a single input, and for --total=only;
//! else the digits of the sum of the sizes of the regular files, and at
//! least 7 when stdin or anything that is not a regular file is among the
//! inputs. A file that
//! cannot be opened gets a message and no line; a directory gets a
//! message and a line of zeros; the exit status is 1 then. A `total` line
//! follows when there are several inputs.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");
const Io = std.Io;

const longs = [_]opts.Long{
    .{ .name = "lines", .short = 'l' },
    .{ .name = "words", .short = 'w' },
    .{ .name = "bytes", .short = 'c' },
    .{ .name = "chars", .short = 'm' },
    .{ .name = "max-line-length", .short = 'L' },
    .{ .name = "total", .arg = true },
    .{ .name = "files0-from", .arg = true },
};

const Sel = struct { l: bool = false, w: bool = false, m: bool = false, c: bool = false, max: bool = false };

const Counts = struct {
    lines: u64 = 0,
    words: u64 = 0,
    bytes: u64 = 0,
    max: u64 = 0,

    fn add(t: *Counts, o: Counts) void {
        t.lines += o.lines;
        t.words += o.words;
        t.bytes += o.bytes;
        t.max = @max(t.max, o.max);
    }
};

const Total = enum { auto, always, only, never };

/// One input: the path to open (`-` for stdin), the name to print (none
/// when stdin was implied), and whether the list that gave it was wrong.
const Input = struct { path: []const u8, name: ?[]const u8, bad: ?[]const u8 = null };

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "lwcmL", .longs = &longs, .permute = true };
    var sel: Sel = .{};
    var total_mode: Total = .auto;
    var list_from: ?[]const u8 = null;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'l' => sel.l = true,
        'w' => sel.w = true,
        'c' => sel.c = true,
        'm' => sel.m = true,
        'L' => sel.max = true,
        0 => if (std.mem.eql(u8, o.long, "total")) {
            total_mode = std.meta.stringToEnum(Total, o.arg.?) orelse
                return ctx.fail("invalid argument '{s}' for '--total'", .{o.arg.?});
        } else {
            list_from = o.arg.?;
        },
        else => unreachable,
    };
    if (!(sel.l or sel.w or sel.m or sel.c or sel.max)) sel = .{ .l = true, .w = true, .c = true };

    var status: u8 = 0;
    var inputs: std.ArrayList(Input) = .empty;
    if (list_from) |from| {
        if (p.rest().len != 0) {
            return ctx.fail("extra operand '{s}': file operands cannot be combined with --files0-from", .{p.rest()[0]});
        }
        const data = ctx.readAll(from) catch |err| return ctx.fail("cannot open '{s}' for reading: {s}", .{ from, applet.errText(err) });
        const from_stdin = std.mem.eql(u8, from, "-");
        var it = std.mem.splitScalar(u8, data, 0);
        var nth: usize = 0;
        while (it.next()) |name| {
            nth += 1;
            if (name.len == 0 and it.peek() == null) break;
            if (name.len == 0) {
                try inputs.append(ctx.arena, .{ .path = "", .name = "", .bad = try std.fmt.allocPrint(ctx.arena, "{s}:{d}: invalid zero-length file name", .{ if (from_stdin) "-" else from, nth }) });
            } else if (from_stdin and std.mem.eql(u8, name, "-")) {
                try inputs.append(ctx.arena, .{ .path = name, .name = name, .bad = "when reading file names from standard input, no file name of '-' allowed" });
            } else try inputs.append(ctx.arena, .{ .path = name, .name = name });
        }
    } else if (p.rest().len == 0) {
        try inputs.append(ctx.arena, .{ .path = "-", .name = null });
    } else for (p.rest()) |name| try inputs.append(ctx.arena, .{ .path = name, .name = name });

    const width = columnWidth(ctx, inputs.items, sel, total_mode == .only);
    const buf = try ctx.arena.alloc(u8, t1io.buf_size);
    var total: Counts = .{};
    for (inputs.items) |in| {
        if (in.bad) |msg| {
            status = ctx.fail("{s}", .{msg});
            continue;
        }
        var src: t1io.Source = .{};
        src.open(ctx, in.path, buf) catch |err| {
            status = ctx.fail("{s}: {s}", .{ in.path, applet.errText(err) });
            continue;
        };
        defer src.close(ctx);
        var st: State = .{};
        count(ctx, src.r, sel, &st) catch |err| switch (err) {
            error.ReadFailed => status = ctx.fail("{s}: {s}", .{ t1io.displayName(in.path), applet.errText(src.readError()) }),
            else => |e| return e,
        };
        st.cnt.max = @max(st.cnt.max, st.pos);
        total.add(st.cnt);
        if (total_mode != .only) try printLine(ctx, sel, width, st.cnt, in.name);
    }
    switch (total_mode) {
        .always, .only => try printLine(ctx, sel, width, total, if (total_mode == .only) null else "total"),
        .auto => if (inputs.items.len > 1) try printLine(ctx, sel, width, total, "total"),
        .never => {},
    }
    return status;
}

/// How wide GNU wc makes the number columns (1 for a lone total line).
fn columnWidth(ctx: *applet.Ctx, inputs: []const Input, sel: Sel, total_only: bool) usize {
    var cols: usize = 0;
    inline for (.{ sel.l, sel.w, sel.m, sel.c, sel.max }) |on| cols += @intFromBool(on);
    if ((cols == 1 and inputs.len <= 1) or total_only) return 1;
    var sum: u64 = 0;
    var least: usize = 1;
    for (inputs) |in| {
        if (in.bad != null) continue;
        if (std.mem.eql(u8, in.path, "-")) {
            least = 7;
            continue;
        }
        const st = ctx.cwd.statFile(ctx.io, ctx.exe(in.path), .{}) catch continue;
        if (st.kind == .file) sum += st.size else least = 7;
    }
    return @max(least, digits(sum));
}

fn digits(n: u64) usize {
    var d: usize = 1;
    var v = n;
    while (v >= 10) : (v /= 10) d += 1;
    return d;
}

const State = struct { cnt: Counts = .{}, in_word: bool = false, pos: u64 = 0 };

fn count(ctx: *applet.Ctx, r: *Io.Reader, sel: Sel, st: *State) !void {
    _ = ctx;
    while (try t1io.chunk(r)) |b| {
        st.cnt.bytes += b.len;
        if (sel.l) st.cnt.lines += std.mem.count(u8, b, "\n");
        if (sel.w or sel.max) for (b) |c| {
            if (sel.w) {
                const space = c == ' ' or (c >= 9 and c <= 13);
                if (!space and !st.in_word) st.cnt.words += 1;
                st.in_word = !space;
            }
            if (sel.max) switch (c) {
                '\n', '\r', 0x0c => {
                    st.cnt.max = @max(st.cnt.max, st.pos);
                    st.pos = 0;
                },
                '\t' => st.pos = (st.pos | 7) + 1,
                0x20...0x7e => st.pos += 1,
                else => {},
            };
        };
        r.toss(b.len);
    }
}

fn pad(ctx: *applet.Ctx, n: u64, width: usize) !void {
    var tmp: [24]u8 = undefined;
    const s = std.fmt.bufPrint(&tmp, "{d}", .{n}) catch unreachable;
    if (s.len < width) try ctx.out.splatByteAll(' ', width - s.len);
    try ctx.out.writeAll(s);
}

fn printLine(ctx: *applet.Ctx, sel: Sel, width: usize, c: Counts, name: ?[]const u8) !void {
    var first = true;
    const cols = [_]struct { on: bool, v: u64 }{
        .{ .on = sel.l, .v = c.lines },
        .{ .on = sel.w, .v = c.words },
        .{ .on = sel.m, .v = c.bytes },
        .{ .on = sel.c, .v = c.bytes },
        .{ .on = sel.max, .v = c.max },
    };
    for (cols) |col| {
        if (!col.on) continue;
        if (!first) try ctx.out.writeAll(" ");
        first = false;
        try pad(ctx, col.v, width);
    }
    if (name) |n| {
        try ctx.out.writeAll(" ");
        try ctx.out.writeAll(n);
    }
    try ctx.out.writeAll("\n");
}

test "wc's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/wc.cases"), &run);
}

test "wc in the C locale, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/wc_hand.cases"), &run);
}

test "digits" {
    try std.testing.expectEqual(@as(usize, 1), digits(0));
    try std.testing.expectEqual(@as(usize, 1), digits(9));
    try std.testing.expectEqual(@as(usize, 2), digits(10));
    try std.testing.expectEqual(@as(usize, 20), digits(std.math.maxInt(u64)));
}
