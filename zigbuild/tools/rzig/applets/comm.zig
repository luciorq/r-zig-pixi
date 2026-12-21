//! comm: compare two sorted files line by line (POSIX.1-2024 comm, with
//! GNU's long options).
//!
//! Options: -1 -2 -3 (suppress the column of lines only in FILE1, only in
//! FILE2, in both), --check-order (check that both inputs are sorted and
//! stop at the first line out of order), --nocheck-order (never check),
//! --output-delimiter=STR (the column separator instead of a tab; an empty
//! STR is not implemented, exit status 2), --total (a last line with the
//! three counts and `total`), -z / --zero-terminated (lines end in NUL).
//! Options may follow the operands. Lines compare as bytes.
//!
//! Without --check-order or --nocheck-order, a line out of order is
//! reported (message on stderr, exit status 1) when some line of the
//! inputs has no partner in the other file, as the reference does; the
//! output is the same either way. FILE1 or FILE2 may be `-` (stdin).
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

fn lines(ctx: *applet.Ctx, data: []const u8, term: u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var rest = data;
    while (rest.len > 0) {
        if (mem.indexOfScalar(u8, rest, term)) |i| {
            try out.append(ctx.arena, rest[0..i]);
            rest = rest[i + 1 ..];
        } else {
            try out.append(ctx.arena, rest);
            break;
        }
    }
    return out.items;
}

/// True when some line is greater than the one after it.
fn unsorted(ls: []const []const u8) bool {
    var i: usize = 1;
    while (i < ls.len) : (i += 1) if (mem.order(u8, ls[i - 1], ls[i]) == .gt) return true;
    return false;
}

const Order = enum { default, check, nocheck };

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var show = [3]bool{ true, true, true };
    var order: Order = .default;
    var delim: []const u8 = "\t";
    var total = false;
    var term: u8 = '\n';
    const longs = [_]opts.Long{
        .{ .name = "check-order", .short = 'C' },
        .{ .name = "nocheck-order", .short = 'N' },
        .{ .name = "output-delimiter", .arg = true, .short = 'D' },
        .{ .name = "total", .short = 'T' },
        .{ .name = "zero-terminated", .short = 'z' },
    };
    var p: opts.Parser = .{ .args = args, .shorts = "123z", .longs = &longs, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        '1' => show[0] = false,
        '2' => show[1] = false,
        '3' => show[2] = false,
        'z' => term = 0,
        'C' => order = .check,
        'N' => order = .nocheck,
        'T' => total = true,
        'D' => {
            if (o.arg.?.len == 0) return ctx.usage("an empty --output-delimiter is not implemented", .{});
            delim = o.arg.?;
        },
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len < 2) return ctx.usage("missing operand{s}", .{if (operands.len == 1) " after the first file" else ""});
    if (operands.len > 2) return ctx.usage("extra operand '{s}'", .{operands[2]});

    var files: [2][]const []const u8 = undefined;
    for (operands, 0..) |name, k| {
        const data = ctx.readAll(name) catch |err| return ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
        files[k] = try lines(ctx, data, term);
    }

    var count = [3]usize{ 0, 0, 0 };
    var pos = [2]usize{ 0, 0 };
    var unpaired = false;
    var status: u8 = 0;
    while (pos[0] < files[0].len or pos[1] < files[1].len) {
        const col: usize = blk: {
            if (pos[0] >= files[0].len) break :blk 1;
            if (pos[1] >= files[1].len) break :blk 0;
            break :blk switch (mem.order(u8, files[0][pos[0]], files[1][pos[1]])) {
                .lt => 0,
                .gt => 1,
                .eq => 2,
            };
        };
        if (col != 2) unpaired = true;
        const line = files[if (col == 1) 1 else 0][pos[if (col == 1) 1 else 0]];
        count[col] += 1;
        if (show[col]) {
            var k: usize = 0;
            while (k < col) : (k += 1) if (show[k]) try ctx.out.writeAll(delim);
            try ctx.out.writeAll(line);
            try ctx.out.writeByte(term);
        }
        if (col != 1) pos[0] += 1;
        if (col != 0) pos[1] += 1;
        if (order == .check) {
            for ([2]usize{ 0, 1 }) |f| {
                const advanced = (f == 0 and col != 1) or (f == 1 and col != 0);
                if (advanced and pos[f] < files[f].len and mem.order(u8, files[f][pos[f] - 1], files[f][pos[f]]) == .gt) {
                    ctx.warn("file {d} is not in sorted order", .{f + 1});
                    return 1;
                }
            }
        }
    }
    if (order == .default and unpaired) {
        for (files, 0..) |f, k| if (unsorted(f)) {
            ctx.warn("file {d} is not in sorted order", .{k + 1});
            status = 1;
        };
        if (status != 0) ctx.warn("input is not in sorted order", .{});
    }
    if (total) try ctx.out.print("{d}{s}{d}{s}{d}{s}total{c}", .{ count[0], delim, count[1], delim, count[2], delim, term });
    return status;
}

test "comm's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/comm.cases"), &run);
}
