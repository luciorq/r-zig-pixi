//! The text2 group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "sort", .run = &@import("sort.zig").run },
    .{ .name = "uniq", .run = &@import("uniq.zig").run },
    .{ .name = "comm", .run = &@import("comm.zig").run },
    .{ .name = "join", .run = &@import("join.zig").run },
    .{ .name = "split", .run = &@import("split.zig").run },
    .{ .name = "tsort", .run = &@import("tsort.zig").run },
    .{ .name = "od", .run = &@import("od.zig").run },
};

test {
    _ = @import("sort.zig");
    _ = @import("uniq.zig");
    _ = @import("comm.zig");
    _ = @import("join.zig");
    _ = @import("split.zig");
    _ = @import("tsort.zig");
    _ = @import("od.zig");
}
