//! The sh group's applets (see g_model.zig for the pattern): the shell,
//! under its two names.
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "sh", .run = &@import("sh.zig").run },
    .{ .name = "bash", .run = &@import("sh.zig").run },
};

test {
    _ = @import("sh.zig");
}
