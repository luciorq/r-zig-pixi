//! fold: wrap long lines (POSIX.1-2024 fold). `-` and no operand are
//! stdin. Options: -w N and --width=N (the width, default 80; `-N` is the
//! old form), -b and --bytes (count bytes: a tab, a backspace and a
//! carriage return are one column each; else a tab goes to the next
//! multiple of 8, a backspace goes back a column, a carriage return to
//! column 0, and every other byte, bytes above 127 too, is one column),
//! -s and --spaces (break after the last blank, a space or a tab, that
//! fits in the width, when the line has one). The break comes before the
//! byte that would make the line wider than the width; a line without a
//! blank to break at, or without -s, is cut there. A newline ends the line
//! and the column count. The last line keeps its missing newline, and each
//! operand starts with a new line. A file that cannot be read gets a
//! message, the others are still done, and the exit status is 1.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "bytes", .short = 'b' },
    .{ .name = "spaces", .short = 's' },
    .{ .name = "width", .arg = true, .short = 'w' },
};

/// `-5` becomes `-w 5`.
fn oldWidth(arena: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var ends = false;
    for (args) |a| {
        if (!ends and std.mem.eql(u8, a, "--")) ends = true;
        if (!ends and a.len > 1 and a[0] == '-' and std.mem.indexOfNone(u8, a[1..], "0123456789") == null) {
            try out.append(arena, "-w");
            try out.append(arena, a[1..]);
        } else try out.append(arena, a);
    }
    return out.items;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const argv = try oldWidth(ctx.arena, args);
    var p: opts.Parser = .{ .args = argv, .shorts = "bsw:", .longs = &longs, .permute = true };
    var bytes = false;
    var spaces = false;
    var width: u64 = 80;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'b' => bytes = true,
        's' => spaces = true,
        'w' => {
            width = std.fmt.parseInt(u64, o.arg.?, 10) catch 0;
            if (width == 0) return ctx.fail("invalid number of columns: '{s}'", .{o.arg.?});
        },
        else => unreachable,
    };
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    const buf = try ctx.arena.alloc(u8, t1io.buf_size);
    var status: u8 = 0;
    var line: std.ArrayList(u8) = .empty;
    for (operands) |name| {
        var src: t1io.Source = .{};
        src.open(ctx, name, buf) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        defer src.close(ctx);
        line.clearRetainingCapacity();
        fold(ctx, src.r, &line, width, bytes, spaces) catch |err| switch (err) {
            error.ReadFailed => status = ctx.fail("{s}: {s}", .{ t1io.displayName(name), applet.errText(src.readError()) }),
            else => |e| return e,
        };
        try ctx.out.writeAll(line.items);
    }
    return status;
}

/// The column after byte `c` at column `col`.
fn advance(col: u64, c: u8, bytes: bool) u64 {
    if (bytes) return col + 1;
    return switch (c) {
        0x08 => if (col > 0) col - 1 else 0,
        '\r' => 0,
        '\t' => (col | 7) + 1,
        else => col + 1,
    };
}

fn fold(ctx: *applet.Ctx, r: *std.Io.Reader, line: *std.ArrayList(u8), width: u64, bytes: bool, spaces: bool) !void {
    var col: u64 = 0;
    while (try t1io.chunk(r)) |b| {
        for (b) |c| {
            if (c == '\n') {
                try ctx.out.writeAll(line.items);
                try ctx.out.writeByte('\n');
                line.clearRetainingCapacity();
                col = 0;
                continue;
            }
            while (true) {
                const next = advance(col, c, bytes);
                if (next <= width) {
                    try line.append(ctx.arena, c);
                    col = next;
                    break;
                }
                if (spaces) {
                    if (std.mem.lastIndexOfAny(u8, line.items, " \t")) |at| {
                        try ctx.out.writeAll(line.items[0 .. at + 1]);
                        try ctx.out.writeByte('\n');
                        const rest = line.items[at + 1 ..];
                        @memmove(line.items[0..rest.len], rest);
                        line.shrinkRetainingCapacity(rest.len);
                        col = 0;
                        for (line.items) |k| col = advance(col, k, bytes);
                        continue;
                    }
                }
                if (line.items.len == 0) {
                    // not even this byte alone fits (a tab at width 4): it goes on a line of its own
                    try line.append(ctx.arena, c);
                    col = next;
                    break;
                }
                try ctx.out.writeAll(line.items);
                try ctx.out.writeByte('\n');
                line.clearRetainingCapacity();
                col = 0;
            }
        }
        r.toss(b.len);
    }
}

test "fold's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/fold.cases"), &run);
}

test "fold in the C locale, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/fold_hand.cases"), &run);
}
