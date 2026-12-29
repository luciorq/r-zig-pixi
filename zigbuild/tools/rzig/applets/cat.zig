//! cat: its operands' bytes, in order, on stdout; `-` and no operand are
//! stdin (POSIX.1-2024 cat). Options: -u (accepted: output is not held
//! back anyway). A file that cannot be read gets a message, the others
//! are still written, and the exit status is 1.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "u" };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    var status: u8 = 0;
    for (operands) |name| {
        if (std.mem.eql(u8, name, "-")) {
            _ = try ctx.in.streamRemaining(ctx.out);
            continue;
        }
        const file = ctx.cwd.openFile(ctx.io, ctx.operand(name), .{}) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        defer file.close(ctx.io);
        var buf: [65536]u8 = undefined;
        var r = file.readerStreaming(ctx.io, &buf);
        _ = r.interface.streamRemaining(ctx.out) catch |err| switch (err) {
            error.ReadFailed => {
                status = ctx.fail("{s}: {s}", .{ name, applet.errText(r.err orelse error.InputOutput) });
                continue;
            },
            else => |e| return e,
        };
    }
    return status;
}

test "cat's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/cat.cases"), &run);
}
