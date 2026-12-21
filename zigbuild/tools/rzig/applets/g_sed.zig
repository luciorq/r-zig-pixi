//! The sed group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "sed", .run = &@import("sed.zig").run },
};

test {
    _ = @import("sed.zig");
    _ = @import("sed_re.zig");
    _ = @import("sed_parse.zig");
    _ = @import("sed_exec.zig");
}
