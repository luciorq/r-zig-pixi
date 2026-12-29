//! printenv: the environment (`ctx.env`) as NAME=VALUE lines, or with
//! names the value of each one, a line apiece. Status 1 when a name is
//! not set (the others are still printed); a name with `=` in it is
//! never set. Options: -0 (NUL ends each line, not a newline); long name
//! --null. Options may follow names (GNU).
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "0",
        .permute = true,
        .longs = &.{.{ .name = "null", .short = '0' }},
    };
    var end: u8 = '\n';
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| end = 0;
    const names = p.rest();
    if (names.len == 0) {
        var it = ctx.env.iterator();
        while (it.next()) |kv| {
            try ctx.out.writeAll(kv.key_ptr.*);
            try ctx.out.writeByte('=');
            try ctx.out.writeAll(kv.value_ptr.*);
            try ctx.out.writeByte(end);
        }
        return 0;
    }
    var status: u8 = 0;
    for (names) |name| {
        const v = if (std.mem.indexOfScalar(u8, name, '=') != null) null else ctx.env.get(name);
        if (v) |value| {
            try ctx.out.writeAll(value);
            try ctx.out.writeByte(end);
        } else status = 1;
    }
    return status;
}

test "printenv's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/printenv.cases"), &run);
}
