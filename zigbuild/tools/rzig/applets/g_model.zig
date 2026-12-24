//! The model group: the applets written with the framework itself, as the
//! pattern for every other group file. A group file lists its applets'
//! names; table.zig joins the groups.
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "cat", .run = &@import("cat.zig").run },
};

test {
    _ = @import("cat.zig");
}
