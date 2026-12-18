//! R_ZIG_ENV_LIBS (b16 T9, B16-D49, B16-X1; ENV-1 E1, E2): one on/off
//! switch (onoff.zig) for "compile against the environment's libraries,
//! as through build 15". On unix, on: no zig-libs anywhere
//! (environment.zig item 4, the iconv archive, etc/Rcmd_environ's
//! pkg-config path, r-zig.cmake), and on linux gcc's libstdc++ for C++
//! (libstdcxx.zig), so every command line is build 15's. Off (the
//! default): zig-libs first, and on linux zig's libc++, statically, as on
//! macOS and Windows (B16-D54; since build 18 the only linux build, ENV-1
//! E6). The packages over conda-forge's or the distribution's libstdc++
//! C++ libraries (ImageMagick's, V8's, any without a zig-* package) need
//! the switch on linux. One switch, not two (order, runtime): of the four
//! states two cannot work, libc++-built zig-* archives in a libstdc++
//! package and conda-forge's gcc C++ API under libc++. Windows ignores
//! it: there is no conda C++ runtime to return to (RZIG_TRACE notes it).
//! It is a library-wide setting (etc/Renviron.site, ~/.Renviron), never a
//! package's: C++ objects of both runtimes must not meet in one process.
//!
//! R_ZIG_SYSTEM_LIBS (the distribution's libraries in /usr, linux) is
//! gone since build 18 (ENV-1 E3): rzig ignores it and says so once per
//! command (`removedSwitches`).
const Ctx = @import("Ctx.zig");

pub const variable = "R_ZIG_ENV_LIBS";

/// The switch is on, on unix.
pub fn on(ctx: *Ctx) bool {
    return switch (ctx.target.os) {
        .linux, .macos => ctx.on(variable),
        // emscripten: its libraries are the target environment's
        // (emscripten.zig), there are no zig-libs to switch from
        .windows, .emscripten, .other => false,
    };
}

/// linux C++ links zig's libc++ (statically, as on macOS and Windows),
/// not gcc's libstdc++: the switch is off.
pub fn libcxx(ctx: *Ctx) bool {
    return ctx.target.os == .linux and !on(ctx);
}

/// The variables rzig no longer reads, with what replaces each.
pub const removed = [_]struct { name: []const u8, text: []const u8 }{
    .{ .name = "R_ZIG_SYSTEM_LIBS", .text = "R_ZIG_SYSTEM_LIBS is gone since r-zig build 18 and has no effect: rzig no longer compiles against the distribution's libraries in /usr. Install the library from conda-forge in R's environment, or in a conda environment named by R_ZIG_EXTRA_ENV; for a C++ library built with gcc's libstdc++ on linux, also set R_ZIG_ENV_LIBS=1" },
};

/// A warning for each removed variable that is set (not empty), once per
/// command.
pub fn removedSwitches(ctx: *Ctx) void {
    for (removed) |r| if (ctx.getenv(r.name) != null) ctx.warn("warning: {s}", .{r.text});
}

const std = @import("std");
const testing = std.testing;
const testutil = @import("testutil.zig");

test "on: unix only; libcxx: linux with the switch off" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        f.ctx.native(os);
        _ = f.env.swapRemove(variable);
        try testing.expect(!on(&f.ctx));
        try testing.expectEqual(os == .linux, libcxx(&f.ctx));
        try f.env.put(variable, "yes");
        try testing.expectEqual(os != .windows, on(&f.ctx));
        try testing.expect(!libcxx(&f.ctx));
        try f.env.put(variable, "0");
        try testing.expect(!on(&f.ctx));
    }
    // R_ZIG_SYSTEM_LIBS implies nothing any more (ENV-1 E3)
    f.ctx.native(.linux);
    _ = f.env.swapRemove(variable);
    try f.env.put("R_ZIG_SYSTEM_LIBS", "1");
    try testing.expect(!on(&f.ctx));
    try testing.expect(libcxx(&f.ctx));
    _ = f.env.swapRemove("R_ZIG_SYSTEM_LIBS");
    // a value neither on nor off: off, with onoff's warning
    try f.env.put(variable, "on");
    try testing.expect(libcxx(&f.ctx));
    try testing.expectEqualStrings("rzig-test: R_ZIG_ENV_LIBS='on' is neither on (1, true, yes) nor off (0, false, no, empty): taken as off\n", f.takeWarnings());
}

test "removedSwitches: R_ZIG_SYSTEM_LIBS set warns once, naming R_ZIG_ENV_LIBS and R_ZIG_EXTRA_ENV; unset or empty, nothing" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    removedSwitches(&f.ctx);
    try f.env.put("R_ZIG_SYSTEM_LIBS", "");
    removedSwitches(&f.ctx);
    try testing.expectEqualStrings("", f.takeWarnings());
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        f.ctx.native(os);
        try f.env.put("R_ZIG_SYSTEM_LIBS", "1");
        removedSwitches(&f.ctx);
        const w = f.takeWarnings();
        try testing.expectEqual(1, std.mem.count(u8, w, "\n"));
        try testing.expect(std.mem.startsWith(u8, w, "rzig-test: warning: R_ZIG_SYSTEM_LIBS is gone since r-zig build 18"));
        try testing.expect(std.mem.find(u8, w, "R_ZIG_ENV_LIBS=1") != null);
        try testing.expect(std.mem.find(u8, w, "R_ZIG_EXTRA_ENV") != null);
    }
}
