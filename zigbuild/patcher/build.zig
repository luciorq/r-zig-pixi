//! patch.zig, the unified-diff applier, as a package of its own: build
//! roots cannot import a file outside their directory, so zigbuild/busybox
//! and zigbuild/make, which patch their release tarballs at configure
//! time, name this directory as the path dependency `r_zig_patcher` and
//! import its build.zig (`@import("r_zig_patcher").patch`). The root
//! build.zig (`zig build fetch`, R's series), zigbuild/tools/rzig/test.sh
//! and zigbuild/toolchain's test step take patch.zig by its path.
const std = @import("std");

pub const patch = @import("patch.zig");

/// Nothing to build: its users import `patch` above.
pub fn build(b: *std.Build) void {
    _ = b;
}
