//! The find group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "find", .run = &@import("find.zig").run },
    .{ .name = "xargs", .run = &@import("xargs.zig").run },
};

test {
    _ = @import("find_fmt.zig");
    _ = @import("find_expr.zig");
    _ = @import("find.zig");
    _ = @import("xargs.zig");
}
