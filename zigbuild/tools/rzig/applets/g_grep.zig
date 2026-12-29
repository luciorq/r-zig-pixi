//! The grep group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "grep", .run = &@import("grep.zig").run },
    .{ .name = "egrep", .run = &@import("grep.zig").run },
    .{ .name = "fgrep", .run = &@import("grep.zig").run },
    .{ .name = "expr", .run = &@import("expr.zig").run },
};

test {
    _ = @import("regex_lenient_test.zig");
    _ = @import("grep_match.zig");
    _ = @import("grep_perl.zig");
    _ = @import("grep.zig");
    _ = @import("expr.zig");
}
