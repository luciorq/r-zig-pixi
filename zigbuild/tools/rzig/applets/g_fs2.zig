//! The fs2 group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "dd", .run = &@import("dd.zig").run },
    .{ .name = "du", .run = &@import("du.zig").run },
    .{ .name = "ls", .run = &@import("ls.zig").run },
    .{ .name = "mktemp", .run = &@import("mktemp.zig").run },
    .{ .name = "readlink", .run = &@import("readlink.zig").run },
    .{ .name = "realpath", .run = &@import("realpath.zig").run },
    .{ .name = "stat", .run = &@import("stat.zig").run },
    .{ .name = "truncate", .run = &@import("truncate.zig").run },
};

test {
    _ = @import("fsx.zig");
    _ = @import("dd.zig");
    _ = @import("du.zig");
    _ = @import("ls.zig");
    _ = @import("mktemp.zig");
    _ = @import("pathres.zig");
    _ = @import("readlink.zig");
    _ = @import("realpath.zig");
    _ = @import("stat.zig");
    _ = @import("truncate.zig");
}
