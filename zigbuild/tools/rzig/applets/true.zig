//! true and false: exit status 0 and 1, whatever the arguments are (an
//! option is not an error here, as in POSIX), nothing read or written.
//! One file for both: `run` is true, `runFalse` is false.
const applet = @import("applet.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    _ = ctx;
    _ = args;
    return 0;
}

pub fn runFalse(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    _ = ctx;
    _ = args;
    return 1;
}

test "true's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/true.cases"), &run);
}

test "false's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/false.cases"), &runFalse);
}
