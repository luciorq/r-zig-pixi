//! cut: selected parts of each line (POSIX.1-2024 cut, with GNU's
//! extensions). Options: -b LIST (bytes), -c LIST (characters: bytes, as in
//! the C locale), -f LIST (fields), -d DELIM (the field delimiter, one
//! byte, TAB by default; an empty argument is NUL), -s (skip lines without
//! the delimiter), --complement, --output-delimiter=STR, -n (accepted, as
//! POSIX has it), -z (lines end at NUL), and the long forms --bytes,
//! --characters, --fields, --delimiter, --only-delimited,
//! --zero-terminated. An empty --output-delimiter is NUL. A LIST is ranges N, N-, N-M, -M separated by commas
//! or blanks; numbers count from 1; the parts come out in the order of the
//! line, each once. Without -s a line that has no delimiter is passed
//! through whole. With --output-delimiter, the byte and character parts
//! that are not next to each other are joined by it (parts next to each
//! other in the list but not overlapping count as separate), and so are
//! the fields. Every output line ends with the terminator, even the last
//! one when the input's did not.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "bytes", .arg = true, .short = 'b' },
    .{ .name = "characters", .arg = true, .short = 'c' },
    .{ .name = "fields", .arg = true, .short = 'f' },
    .{ .name = "delimiter", .arg = true, .short = 'd' },
    .{ .name = "only-delimited", .short = 's' },
    .{ .name = "complement" },
    .{ .name = "output-delimiter", .arg = true },
    .{ .name = "zero-terminated", .short = 'z' },
};

const Range = struct { lo: u64, hi: u64 };

const max = std.math.maxInt(u64);

/// A number of digits only; one too long is the largest.
fn number(s: []const u8) ?u64 {
    if (s.len == 0) return null;
    var n: u64 = 0;
    for (s) |c| {
        if (c < '0' or c > '9') return null;
        const m = std.math.mul(u64, n, 10) catch max;
        n = std.math.add(u64, m, c - '0') catch max;
    }
    return n;
}

fn lessLo(_: void, a: Range, b: Range) bool {
    return a.lo < b.lo;
}

/// The ranges of a LIST, sorted, those that overlap made one; null (and a
/// message) when it is not a list.
fn parseList(ctx: *applet.Ctx, s: []const u8, what: []const u8) ?[]Range {
    var list: std.ArrayList(Range) = .empty;
    if (s.len == 0) {
        _ = ctx.fail("invalid {s} range: the list is empty", .{what});
        return null;
    }
    var i: usize = 0;
    while (true) {
        var j = i;
        while (j < s.len and s[j] != ',' and s[j] != ' ' and s[j] != '\t') j += 1;
        const item = s[i..j];
        if (item.len == 0) {
            _ = ctx.fail("invalid {s} range: an empty item in '{s}'", .{ what, s });
            return null;
        }
        var r: Range = undefined;
        if (std.mem.eql(u8, item, "-")) {
            _ = ctx.fail("invalid range with no endpoint: -", .{});
            return null;
        } else if (std.mem.indexOfScalar(u8, item, '-')) |d| {
            const left = item[0..d];
            const right = item[d + 1 ..];
            const lo: ?u64 = if (left.len == 0) 1 else number(left);
            const hi: ?u64 = if (right.len == 0) max else number(right);
            if (lo == null or hi == null) {
                _ = ctx.fail("invalid {s} range: '{s}'", .{ what, item });
                return null;
            }
            r = .{ .lo = lo.?, .hi = hi.? };
            if (r.lo > r.hi) {
                _ = ctx.fail("invalid decreasing range: '{s}'", .{item});
                return null;
            }
        } else {
            const n = number(item) orelse {
                _ = ctx.fail("invalid {s} range: '{s}'", .{ what, item });
                return null;
            };
            r = .{ .lo = n, .hi = n };
        }
        if (r.lo == 0 or r.hi == 0) {
            _ = ctx.fail("{s}s are numbered from 1", .{what});
            return null;
        }
        list.append(ctx.arena, r) catch return null;
        if (j >= s.len) break;
        i = j + 1;
    }
    std.mem.sort(Range, list.items, {}, lessLo);
    var n: usize = 0;
    for (list.items) |r| {
        if (n > 0 and r.lo <= list.items[n - 1].hi) {
            list.items[n - 1].hi = @max(list.items[n - 1].hi, r.hi);
        } else {
            list.items[n] = r;
            n += 1;
        }
    }
    return list.items[0..n];
}

/// The ranges that are not in `rs` (sorted, not overlapping).
fn complement(arena: std.mem.Allocator, rs: []const Range) ![]Range {
    var out: std.ArrayList(Range) = .empty;
    var next: u64 = 1;
    for (rs) |r| {
        if (r.lo > next) try out.append(arena, .{ .lo = next, .hi = r.lo - 1 });
        if (r.hi == max) return out.items;
        next = r.hi + 1;
    }
    try out.append(arena, .{ .lo = next, .hi = max });
    return out.items;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "b:c:f:d:snz", .longs = &longs, .permute = true };
    var mode: u8 = 0;
    var list_arg: []const u8 = "";
    var delim: ?u8 = null;
    var only_delimited = false;
    var compl = false;
    var odelim: ?[]const u8 = null;
    var term: u8 = '\n';
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'b', 'c', 'f' => {
            if (mode != 0) return ctx.fail("only one list may be specified", .{});
            mode = o.short;
            list_arg = o.arg.?;
        },
        'd' => {
            const d = o.arg.?;
            if (d.len > 1) return ctx.fail("the delimiter must be a single character", .{});
            delim = if (d.len == 0) 0 else d[0];
        },
        's' => only_delimited = true,
        'n' => {},
        'z' => term = 0,
        0 => if (std.mem.eql(u8, o.long, "complement")) {
            compl = true;
        } else {
            odelim = o.arg.?;
        },
        else => unreachable,
    };
    if (mode == 0) return ctx.fail("you must specify a list of bytes, characters, or fields", .{});
    if (mode != 'f') {
        if (delim != null) return ctx.fail("an input delimiter may be specified only when operating on fields", .{});
        if (only_delimited) return ctx.fail("suppressing non-delimited lines makes sense only when operating on fields", .{});
    }
    const what = if (mode == 'f') "field" else "byte or character";
    const ranges = parseList(ctx, list_arg, what) orelse return 1;
    const sep_in: u8 = delim orelse '\t';
    // an empty --output-delimiter is NUL, as an empty -d is
    const in_byte = [1]u8{sep_in};
    const nul = [1]u8{0};
    const sep_out: []const u8 = if (odelim) |s| (if (s.len == 0) &nul else s) else if (mode == 'f') &in_byte else "";
    const byte_ranges = if (mode != 'f' and compl) try complement(ctx.arena, ranges) else ranges;

    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    const buf = try ctx.arena.alloc(u8, t1io.buf_size);
    var status: u8 = 0;
    for (operands) |name| {
        var src: t1io.Source = .{};
        src.open(ctx, name, buf) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        defer src.close(ctx);
        var lines: t1io.Lines = .{ .r = src.r, .delim = term };
        while (lines.next(ctx.arena) catch |err| switch (err) {
            error.ReadFailed => {
                status = ctx.fail("{s}: {s}", .{ t1io.displayName(name), applet.errText(src.readError()) });
                break;
            },
            else => |e| return e,
        }) |line| {
            if (mode == 'f') {
                try cutFields(ctx, line.text, sep_in, sep_out, ranges, compl, only_delimited);
            } else {
                try cutBytes(ctx, line.text, sep_out, byte_ranges);
            }
            if (mode != 'f' or !only_delimited or std.mem.indexOfScalar(u8, line.text, sep_in) != null) try ctx.out.writeByte(term);
        }
    }
    return status;
}

/// Writes the selected bytes of `line`, no terminator.
fn cutBytes(ctx: *applet.Ctx, line: []const u8, sep: []const u8, ranges: []const Range) !void {
    var first = true;
    for (ranges) |r| {
        if (r.lo > line.len) break;
        const hi: usize = @intCast(@min(r.hi, line.len));
        if (!first) try ctx.out.writeAll(sep);
        try ctx.out.writeAll(line[@intCast(r.lo - 1)..hi]);
        first = false;
    }
}

/// Writes the selected fields of `line` (the line itself when it has no
/// delimiter and -s is off, nothing when -s is on), no terminator.
fn cutFields(ctx: *applet.Ctx, line: []const u8, delim: u8, sep: []const u8, ranges: []const Range, compl: bool, only: bool) !void {
    if (std.mem.indexOfScalar(u8, line, delim) == null) {
        if (!only) try ctx.out.writeAll(line);
        return;
    }
    var it = std.mem.splitScalar(u8, line, delim);
    var k: u64 = 0;
    var ri: usize = 0;
    var first = true;
    while (it.next()) |field| {
        k += 1;
        while (ri < ranges.len and ranges[ri].hi < k) ri += 1;
        const inside = ri < ranges.len and ranges[ri].lo <= k;
        if (inside != compl) {
            if (!first) try ctx.out.writeAll(sep);
            try ctx.out.writeAll(field);
            first = false;
        }
    }
}

test "cut's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/cut.cases"), &run);
}

test "ranges: sorted, overlapping ones joined, the complement" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var err: std.Io.Writer.Allocating = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var env: std.process.Environ.Map = .init(arena);
    var ctx: applet.Ctx = .{ .io = std.testing.io, .arena = arena, .env = &env, .name = "cut", .in = &in, .out = &err.writer, .err = &err.writer, .cwd = tmp.dir };
    const rs = parseList(&ctx, "5,1-3,2-4,9-", "field").?;
    // 1-3 and 2-4 overlap and are one; 5 is next to it but stays a range of its own
    try std.testing.expectEqual(@as(usize, 3), rs.len);
    try std.testing.expectEqual(Range{ .lo = 1, .hi = 4 }, rs[0]);
    try std.testing.expectEqual(Range{ .lo = 5, .hi = 5 }, rs[1]);
    try std.testing.expectEqual(Range{ .lo = 9, .hi = max }, rs[2]);
    const cs = try complement(arena, rs);
    try std.testing.expectEqual(@as(usize, 1), cs.len);
    try std.testing.expectEqual(Range{ .lo = 6, .hi = 8 }, cs[0]);
    try std.testing.expect(parseList(&ctx, "0", "field") == null);
    try std.testing.expect(parseList(&ctx, "3-1", "field") == null);
    try std.testing.expect(parseList(&ctx, "1,,2", "field") == null);
}

test "cut where the reference tool differs, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/cut_hand.cases"), &run);
}
