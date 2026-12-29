//! The sum group's applets (see g_model.zig for the pattern): the
//! checksum tools and base64.
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "md5sum", .run = &@import("hashsum.zig").md5sum },
    .{ .name = "sha1sum", .run = &@import("hashsum.zig").sha1sum },
    .{ .name = "sha256sum", .run = &@import("hashsum.zig").sha256sum },
    .{ .name = "sha384sum", .run = &@import("hashsum.zig").sha384sum },
    .{ .name = "sha512sum", .run = &@import("hashsum.zig").sha512sum },
    .{ .name = "cksum", .run = &@import("cksum.zig").run },
    .{ .name = "sum", .run = &@import("sum.zig").run },
    .{ .name = "base64", .run = &@import("base64.zig").run },
};

test {
    _ = @import("hashsum.zig");
    _ = @import("cksum.zig");
    _ = @import("sum.zig");
    _ = @import("base64.zig");
}
