//! The text1 group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "head", .run = &@import("head.zig").run },
    .{ .name = "tail", .run = &@import("tail.zig").run },
    .{ .name = "wc", .run = &@import("wc.zig").run },
    .{ .name = "tee", .run = &@import("tee.zig").run },
    .{ .name = "cut", .run = &@import("cut.zig").run },
    .{ .name = "tr", .run = &@import("tr.zig").run },
    .{ .name = "tac", .run = &@import("tac.zig").run },
    .{ .name = "nl", .run = &@import("nl.zig").run },
    .{ .name = "paste", .run = &@import("paste.zig").run },
    .{ .name = "expand", .run = &@import("expand.zig").run },
    .{ .name = "unexpand", .run = &@import("unexpand.zig").run },
    .{ .name = "fold", .run = &@import("fold.zig").run },
};

test {
    _ = @import("t1io.zig");
    _ = @import("head.zig");
    _ = @import("tail.zig");
    _ = @import("wc.zig");
    _ = @import("tee.zig");
    _ = @import("cut.zig");
    _ = @import("tr.zig");
    _ = @import("tac.zig");
    _ = @import("nl.zig");
    _ = @import("paste.zig");
    _ = @import("expand.zig");
    _ = @import("unexpand.zig");
    _ = @import("fold.zig");
}
