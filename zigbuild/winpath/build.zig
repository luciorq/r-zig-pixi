//! longpath.zig, the `\\?\` form of a path past MAX_PATH for Windows
//! builds, as a package of its own (as zigbuild/patcher): zigbuild/make and
//! zigbuild/zip name this directory as the path dependency `r_zig_winpath`
//! and add its module `longpath` to their Windows exe, whose patches call
//! its exported functions (longpath.zig says which).
const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = b.addModule("longpath", .{ .root_source_file = b.path("longpath.zig") });
}
