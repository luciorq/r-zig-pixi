//! The awk group's applets (see g_model.zig for the pattern): awk, and
//! gawk as a second name for the same applet.
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "awk", .run = &@import("awk.zig").run },
    .{ .name = "gawk", .run = &@import("awk.zig").run },
};

test {
    _ = @import("awk.zig");
}
