//! The diff group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "cmp", .run = &@import("cmp.zig").run },
    .{ .name = "diff", .run = &@import("diff.zig").run },
};

test {
    _ = @import("cmp.zig");
    _ = @import("diff.zig");
}
