//! expand: tabs to spaces (POSIX.1-2024 expand). `-` and no operand are
//! stdin. Options: -t LIST (the tab stops: N is every N columns, the
//! default 8; `A,B,C` those columns, blanks or commas between; a last item
//! `/N` means then every multiple of N, `+N` then every N columns after the
//! last stop; past the last stop of a plain list a tab is one space),
//! --tabs=LIST, -i and --initial (only the tabs before the first byte that
//! is not a blank), and the old form `-N` or `-A,B,C` for -t. A backspace
//! goes back a column, every other byte (a carriage return and bytes above
//! 127 too) is one column. A file that cannot be read gets a message, the
//! others are still done, and the exit status is 1.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "initial", .short = 'i' },
    .{ .name = "tabs", .arg = true, .short = 't' },
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const argv = try t1io.oldTabs(ctx.arena, args);
    var p: opts.Parser = .{ .args = argv, .shorts = "it:", .longs = &longs, .permute = true };
    var initial = false;
    var tabs: t1io.Tabs = .{};
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'i' => initial = true,
        't' => tabs = (try t1io.parseTabs(ctx, o.arg.?)) orelse return 1,
        else => unreachable,
    };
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
        expand(ctx, src.r, tabs, initial) catch |err| switch (err) {
            error.ReadFailed => status = ctx.fail("{s}: {s}", .{ t1io.displayName(name), applet.errText(src.readError()) }),
            else => |e| return e,
        };
    }
    return status;
}

fn expand(ctx: *applet.Ctx, r: *std.Io.Reader, tabs: t1io.Tabs, initial: bool) !void {
    var col: u64 = 0;
    var leading = true;
    while (try t1io.chunk(r)) |b| {
        var from: usize = 0;
        for (b, 0..) |c, i| switch (c) {
            '\t' => {
                try ctx.out.writeAll(b[from..i]);
                from = i + 1;
                const to = tabs.after(col);
                if (initial and !leading) {
                    try ctx.out.writeByte('\t');
                } else {
                    try ctx.out.splatByteAll(' ', @intCast(to - col));
                }
                col = to;
            },
            '\n' => {
                col = 0;
                leading = true;
            },
            0x08 => {
                if (col > 0) col -= 1;
                leading = false;
            },
            ' ' => col += 1,
            else => {
                col += 1;
                leading = false;
            },
        };
        try ctx.out.writeAll(b[from..]);
        r.toss(b.len);
    }
}

test "expand's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/expand.cases"), &run);
}

test "expand's -t 3,+2 and +N, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/expand_hand.cases"), &run);
}
