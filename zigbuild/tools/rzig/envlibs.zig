//! R_ZIG_ENV_LIBS (b16 T9, B16-D49, B16-X1): one on/off switch (onoff.zig)
//! for "compile against the environment's libraries, as through build
//! 15". On unix, on: no zig-libs anywhere (environment.zig item 4, the
//! iconv archive, etc/Rcmd_environ's pkg-config path, r-zig.cmake), and on
//! linux gcc's libstdc++ for C++ (libstdcxx.zig), so every command line is
//! build 15's. Off (the default): zig-libs first, and on linux the C++
//! runtime this rzig was built for (`linux_libcxx`, the build option
//! linux-libcxx: zig's libc++ by default since b16 T9, B16-D54; the
//! packages over conda-forge's C++ libraries, GDAL's, ImageMagick's,
//! protobuf's, V8's, need the switch on linux until libs ships them as
//! zig-* packages). One switch, not two (order, runtime):
//! of the four states two cannot work, libc++-built zig-* archives in a
//! libstdc++ package and conda-forge's gcc C++ API under libc++.
//! R_ZIG_SYSTEM_LIBS=1 (the distribution's libraries, libstdc++ builds)
//! implies it on linux (b16 T9 G a). Windows ignores it: there is no
//! conda C++ runtime to return to (RZIG_TRACE notes it).
//! It is a library-wide setting (etc/Renviron.site, ~/.Renviron), never a
//! package's: C++ objects of both runtimes must not meet in one process.
const Ctx = @import("Ctx.zig");
const system_libs = @import("system_libs.zig");

pub const variable = "R_ZIG_ENV_LIBS";

/// The switch is on, on unix (R_ZIG_SYSTEM_LIBS on linux implies it).
pub fn on(ctx: *Ctx) bool {
    return switch (ctx.os) {
        .linux => ctx.on(variable) or system_libs.enabled(ctx),
        .macos => ctx.on(variable),
        .windows, .other => false,
    };
}

/// linux C++ links zig's libc++ (statically, as on macOS and Windows),
/// not gcc's libstdc++: this rzig's linux default is libc++ and the
/// switch is off.
pub fn libcxx(ctx: *Ctx) bool {
    return ctx.os == .linux and ctx.linux_libcxx and !on(ctx);
}

const std = @import("std");
const testing = std.testing;
const testutil = @import("testutil.zig");

test "on: unix only, R_ZIG_SYSTEM_LIBS implies it on linux; libcxx: linux, the build's default, switch off" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        f.ctx.os = os;
        _ = f.env.swapRemove(variable);
        _ = f.env.swapRemove(system_libs.variable);
        try testing.expect(!on(&f.ctx));
        try f.env.put(variable, "yes");
        try testing.expectEqual(os != .windows, on(&f.ctx));
        try f.env.put(variable, "0");
        try f.env.put(system_libs.variable, "1");
        try testing.expectEqual(os == .linux, on(&f.ctx));
    }
    f.ctx.os = .linux;
    _ = f.env.swapRemove(system_libs.variable);
    _ = f.env.swapRemove(variable);
    // the fixture's default (Ctx's): libstdc++; rzig's build sets it
    try testing.expect(!libcxx(&f.ctx));
    f.ctx.linux_libcxx = true;
    try testing.expect(libcxx(&f.ctx));
    try f.env.put(variable, "TRUE");
    try testing.expect(!libcxx(&f.ctx));
    _ = f.env.swapRemove(variable);
    try f.env.put(system_libs.variable, "1");
    try testing.expect(!libcxx(&f.ctx));
    _ = f.env.swapRemove(system_libs.variable);
    f.ctx.os = .macos;
    try testing.expect(!libcxx(&f.ctx));
    // a value neither on nor off: off, with onoff's warning
    f.ctx.os = .linux;
    try f.env.put(variable, "on");
    try testing.expect(libcxx(&f.ctx));
    try testing.expectEqualStrings("rzig-test: R_ZIG_ENV_LIBS='on' is neither on (1, true, yes) nor off (0, false, no, empty): taken as off\n", f.takeWarnings());
}
