//! tac: the records of each operand in reverse order (GNU tac; not in
//! POSIX.1-2024, but R's scripts and configure scripts use it). `-` and no
//! operand are stdin; each operand is reversed on its own, in turn.
//! Options: -s STRING (the separator, a newline by default; it is a string
//! of bytes, found from the end of the input backwards, so overlapping
//! matches are taken from the right; an empty one is NUL), -b (the
//! separator is attached to the start of its record, not to the end),
//! --separator=STRING, --before. -r and --regex (a regular expression as
//! separator) are not supported: exit status 2. The last record of an input
//! that lacks the separator is written as it is, so `x\ny` gives `yx\n`.
//! A file that cannot be read gets a message, the others are still
//! written, and the exit status is 1. Each operand is read whole.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const longs = [_]opts.Long{
    .{ .name = "separator", .arg = true, .short = 's' },
    .{ .name = "before", .short = 'b' },
    .{ .name = "regex", .short = 'r' },
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "s:br", .longs = &longs, .permute = true };
    var sep: []const u8 = "\n";
    var before = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        's' => sep = if (o.arg.?.len == 0) "\x00" else o.arg.?,
        'b' => before = true,
        'r' => return ctx.usage("a regular expression as separator (-r) is not supported", .{}),
        else => unreachable,
    };
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    var status: u8 = 0;
    for (operands) |name| {
        const data = ctx.readAll(name) catch |err| {
            status = ctx.fail("{s}: {s}", .{ if (std.mem.eql(u8, name, "-")) "standard input" else name, applet.errText(err) });
            continue;
        };
        if (before) try reverseBefore(ctx.out, data, sep) else try reverseAfter(ctx.out, data, sep);
    }
    return status;
}

/// Records end with the separator; the part after the last one comes first.
fn reverseAfter(w: *std.Io.Writer, data: []const u8, sep: []const u8) !void {
    const m = std.mem.lastIndexOf(u8, data, sep) orelse return w.writeAll(data);
    try w.writeAll(data[m + sep.len ..]);
    var rec_end = m + sep.len;
    var limit = m;
    while (true) {
        const m2 = std.mem.lastIndexOf(u8, data[0..limit], sep);
        const start = if (m2) |x| x + sep.len else 0;
        try w.writeAll(data[start..rec_end]);
        if (m2 == null) break;
        rec_end = start;
        limit = m2.?;
    }
}

/// Records start with the separator; the part before the first one is a
/// record of its own.
fn reverseBefore(w: *std.Io.Writer, data: []const u8, sep: []const u8) !void {
    var hi = data.len;
    while (std.mem.lastIndexOf(u8, data[0..hi], sep)) |m| {
        try w.writeAll(data[m..hi]);
        hi = m;
    }
    try w.writeAll(data[0..hi]);
}

test "tac's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/tac.cases"), &run);
}

test "tac's unsupported options, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/tac_hand.cases"), &run);
}
