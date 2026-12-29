//! The misc group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "echo", .run = &@import("echo.zig").run },
    .{ .name = "true", .run = &@import("true.zig").run },
    .{ .name = "false", .run = &@import("true.zig").runFalse },
    .{ .name = "basename", .run = &@import("basename.zig").run },
    .{ .name = "dirname", .run = &@import("dirname.zig").run },
    .{ .name = "env", .run = &@import("env.zig").run },
    .{ .name = "printenv", .run = &@import("printenv.zig").run },
    .{ .name = "pwd", .run = &@import("pwd.zig").run },
    .{ .name = "uname", .run = &@import("uname.zig").run },
    .{ .name = "sleep", .run = &@import("sleep.zig").run },
    .{ .name = "seq", .run = &@import("seq.zig").run },
    .{ .name = "printf", .run = &@import("printf.zig").run },
    .{ .name = "which", .run = &@import("which.zig").run },
    .{ .name = "nproc", .run = &@import("nproc.zig").run },
    .{ .name = "getconf", .run = &@import("getconf.zig").run },
    .{ .name = "yes", .run = &@import("yes.zig").run },
    .{ .name = "id", .run = &@import("id.zig").run },
    .{ .name = "whoami", .run = &@import("id.zig").runWhoami },
    .{ .name = "date", .run = &@import("date.zig").run },
    .{ .name = "timeout", .run = &@import("timeout.zig").run },
    .{ .name = "test", .run = &@import("test.zig").run },
    .{ .name = "[", .run = &@import("test.zig").runBracket },
};

test {
    _ = @import("numfmt.zig");
    _ = @import("tzinfo.zig");
    _ = @import("echo.zig");
    _ = @import("true.zig");
    _ = @import("basename.zig");
    _ = @import("dirname.zig");
    _ = @import("test.zig");
    _ = @import("timeout.zig");
    _ = @import("date.zig");
    _ = @import("id.zig");
    _ = @import("yes.zig");
    _ = @import("nproc.zig");
    _ = @import("getconf.zig");
    _ = @import("which.zig");
    _ = @import("printf.zig");
    _ = @import("seq.zig");
    _ = @import("sleep.zig");
    _ = @import("uname.zig");
    _ = @import("pwd.zig");
    _ = @import("printenv.zig");
    _ = @import("env.zig");
}
