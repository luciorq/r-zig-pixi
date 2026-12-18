//! What rzig compiles for, named on every command it runs, on every OS:
//! R's own platform, which is the one rzig itself was built for (the
//! repo's build.zig builds rzig for R's target, beside R's binaries). Not
//! zig's or flang's own: those are the platform their binary was built
//! for, and on Windows on ARM pixi installed a win-64 environment beside
//! an arm64 R, whose x64 zig, first on PATH and given no target, compiled
//! every package for x64 (stress run 43773932212; chore-release-11
//! PLAN.md findings 26 and 29). With the target named, that zig compiles
//! for R's arm64 (zig cross-compiles to every target it knows), and a
//! library of the other arch fails the link loudly instead.
//!
//! The facts per platform are rows of targets.zig, the table build.zig
//! builds R from (S11-D15): a platform is one row there plus its rules in
//! an OS module here (darwin.zig, windows.zig, emscripten.zig).
const builtin = @import("builtin");
const Ctx = @import("Ctx.zig");
const targets = @import("targets.zig");

/// The CPU architectures rzig knows: x86_64 and aarch64 (linux, macOS,
/// Windows), wasm32 and wasm64 (emscripten; wasm64 has no row yet,
/// S11-D17). `own`: the arch of rzig's own binary, R's on the six.
pub const Arch = enum {
    x86_64,
    aarch64,
    wasm32,
    wasm64,

    pub const own: Arch = switch (builtin.cpu.arch) {
        .x86_64 => .x86_64,
        .aarch64 => .aarch64,
        else => @compileError("rzig runs on x86_64 and aarch64 only"),
    };
};

/// What rzig compiles for, the OS and the arch: Ctx.target. Not where it
/// runs (Ctx.host): the two are one on the six platforms, and every
/// function below reads only this side.
pub const Target = struct {
    os: Ctx.Os,
    arch: Arch,

    /// rzig's own target, given at its build: the platform its binary is
    /// built for, R's; or, for a cross rzig, the record build.zig names
    /// (build option own_target, a conda subdir: emscripten-wasm32 for the
    /// cross R of S11-D14, an rzig that runs on linux-64). Ctx.Os.host
    /// comes from the binary's platform, apart, so a cross target changes
    /// this alone. No environment variable chooses it (S11-D11).
    pub const own: Target = if (own_target.len == 0)
        .{ .os = .fromTag(builtin.os.tag), .arch = .own }
    else
        fromRecord(targets.findSubdir(own_target) orelse @compileError("own_target " ++ own_target ++ ": no record in targets.zig"));

    fn fromRecord(comptime t: *const targets.Target) Target {
        return .{
            .os = @field(Ctx.Os, @tagName(t.os)),
            .arch = @field(Arch, @tagName(t.cpu)),
        };
    }
};

const own_target: []const u8 = @import("build_options").own_target;

/// targets.all's index of the record for `os` on `arch`; null when there
/// is none (Ctx.Os.other, wasm64).
fn index(os: Ctx.Os, arch: Arch) ?usize {
    inline for (targets.all, 0..) |t, i| {
        if (std.mem.eql(u8, @tagName(t.os), @tagName(os)) and std.mem.eql(u8, @tagName(t.cpu), @tagName(arch))) return i;
    }
    return null;
}

/// `field` of the record for `os` on `arch`, or null
fn fact(comptime field: []const u8, os: Ctx.Os, arch: Arch) ?[]const u8 {
    const i = index(os, arch) orelse return null;
    return facts(field)[i];
}

fn facts(comptime field: []const u8) *const [targets.all.len][]const u8 {
    return comptime blk: {
        var a: [targets.all.len][]const u8 = undefined;
        for (targets.all, 0..) |t, i| a[i] = @field(t, field);
        const c = a;
        break :blk &c;
    };
}

/// R_ARCH with its slash, per record
const r_arch_dirs = blk: {
    var a: [targets.all.len][]const u8 = undefined;
    for (targets.all, 0..) |t, i| a[i] = if (t.r_arch.len == 0) "" else "/" ++ t.r_arch;
    break :blk a;
};

/// zig's -target for `os` on `arch`, the target build.zig builds R for:
/// linux, the glibc floor; macOS, the deployment floor as
/// "<arch>-native.<floor>" (darwin.zig says why that spelling); Windows,
/// the GNU (MinGW) ABI. null for another OS (zig's native target).
pub fn zig(os: Ctx.Os, arch: Arch) ?[]const u8 {
    return fact("zig_target", os, arch);
}

/// R's platform as a message names it (rust.zig's "R's packages are built
/// for R's platform (...)"): `<arch>-linux-gnu`, `<arch>-macos <floor>`,
/// `<arch>-windows-gnu`. Not zig's query, whose macOS form says "native"
/// and whose linux form ends in the glibc floor (final review RZ-4). null
/// for another OS.
pub fn name(os: Ctx.Os, arch: Arch) ?[]const u8 {
    return fact("name", os, arch);
}

/// The conda subdir of `os` on `arch` (linux-64, emscripten-wasm32), or
/// null.
pub fn subdir(os: Ctx.Os, arch: Arch) ?[]const u8 {
    return fact("subdir", os, arch);
}

/// Where a cross R for `os` on `arch` is installed below its
/// environment: lib/R-<subdir> (targets.crossRhome, S11-D21); null
/// without a record (wasm64).
pub fn crossRhome(os: Ctx.Os, arch: Arch) ?[]const u8 {
    const i = index(os, arch) orelse return null;
    return cross_rhomes[i];
}

const cross_rhomes = blk: {
    var a: [targets.all.len][]const u8 = undefined;
    for (targets.all, 0..) |t, i| a[i] = targets.crossRhome(t.subdir);
    break :blk a;
};

/// The directory below an environment's zig-libs that libs-zig-pixi's
/// zig-* packages install into (environment.zig item 4; build.zig's
/// zigLibsTriple calls this): `<arch>-linux-gnu`, `<arch>-macos`,
/// `<arch>-windows-gnu` (libs D181-D190). Not `zig`'s query: no glibc
/// floor, no "native". null for another OS.
pub fn zigLibs(os: Ctx.Os, arch: Arch) ?[]const u8 {
    return fact("zig_libs", os, arch);
}

/// flang's --target for `os` on `arch`: the default target triple of
/// flang-zig 23.1.5's flang for that platform (`flang --version` on
/// linux-64; the triple-named files and module directories of the other
/// five platforms' flang-zig and flang-rt-zig packages), so a flang built
/// for R's platform compiles exactly as without the flag, down to the
/// configuration file it reads (`<triple>-flang.cfg`, else flang.cfg;
/// linux-64's object byte-identical, 2026-11-15), and a flang built for
/// another platform compiles for R's (linux-64's flang-zig wrote an
/// aarch64 object for aarch64-conda-linux-gnu and aarch64-w64-windows-gnu).
/// macOS: the deployment floor comes from floors.macos_min_flag after it,
/// as before (`-triple arm64-apple-macosx13.0.0` either way). null for
/// another OS.
pub fn flang(os: Ctx.Os, arch: Arch) ?[]const u8 {
    return fact("flang", os, arch);
}

/// R's R_ARCH for `os` on `arch` when the environment has none (R CMD
/// sets it): "/x64" on x86_64 Windows (gnuwin32's WIN = 64), "" on
/// aarch64 Windows, whose R has no sub-architecture (R builds it with
/// WIN=, as CRAN's aarch64 R), and off Windows. etc$(R_ARCH)/Makeconf
/// and libs$(R_ARCH) follow it.
pub fn rArch(os: Ctx.Os, arch: Arch) []const u8 {
    return r_arch_dirs[index(os, arch) orelse return ""];
}

const std = @import("std");
const testing = std.testing;

test "zig's target: R's, every OS, each arch" {
    try testing.expectEqualStrings("x86_64-linux-gnu.2.17", zig(.linux, .x86_64).?);
    try testing.expectEqualStrings("aarch64-linux-gnu.2.17", zig(.linux, .aarch64).?);
    try testing.expectEqualStrings("x86_64-native.13.0", zig(.macos, .x86_64).?);
    try testing.expectEqualStrings("aarch64-native.13.0", zig(.macos, .aarch64).?);
    try testing.expectEqualStrings("x86_64-windows-gnu", zig(.windows, .x86_64).?);
    try testing.expectEqualStrings("aarch64-windows-gnu", zig(.windows, .aarch64).?);
    try testing.expect(zig(.other, .own) == null);
    try testing.expectEqualStrings(@tagName(builtin.cpu.arch), @tagName(Arch.own));
}

test "rzig's own target: its build's platform, on the six the host's too" {
    try testing.expectEqual(Arch.own, Target.own.arch);
    try testing.expectEqual(Ctx.Os.host, Target.own.os);
}

test "R's platform in a message: readable, every OS, each arch (final review RZ-4)" {
    try testing.expectEqualStrings("x86_64-linux-gnu", name(.linux, .x86_64).?);
    try testing.expectEqualStrings("aarch64-linux-gnu", name(.linux, .aarch64).?);
    try testing.expectEqualStrings("x86_64-macos 13.0", name(.macos, .x86_64).?);
    try testing.expectEqualStrings("aarch64-macos 13.0", name(.macos, .aarch64).?);
    try testing.expectEqualStrings("x86_64-windows-gnu", name(.windows, .x86_64).?);
    try testing.expectEqualStrings("aarch64-windows-gnu", name(.windows, .aarch64).?);
    try testing.expect(name(.other, .own) == null);
}

test "zig-libs' directory: libs' triples, every OS, each arch (b16 T9)" {
    try testing.expectEqualStrings("x86_64-linux-gnu", zigLibs(.linux, .x86_64).?);
    try testing.expectEqualStrings("aarch64-linux-gnu", zigLibs(.linux, .aarch64).?);
    try testing.expectEqualStrings("x86_64-macos", zigLibs(.macos, .x86_64).?);
    try testing.expectEqualStrings("aarch64-macos", zigLibs(.macos, .aarch64).?);
    try testing.expectEqualStrings("x86_64-windows-gnu", zigLibs(.windows, .x86_64).?);
    try testing.expectEqualStrings("aarch64-windows-gnu", zigLibs(.windows, .aarch64).?);
    try testing.expect(zigLibs(.other, .own) == null);
}

test "flang's target: flang-zig's default triple, every OS, each arch" {
    try testing.expectEqualStrings("x86_64-conda-linux-gnu", flang(.linux, .x86_64).?);
    try testing.expectEqualStrings("aarch64-conda-linux-gnu", flang(.linux, .aarch64).?);
    try testing.expectEqualStrings("x86_64-apple-darwin13.4.0", flang(.macos, .x86_64).?);
    try testing.expectEqualStrings("arm64-apple-darwin20.0.0", flang(.macos, .aarch64).?);
    try testing.expectEqualStrings("x86_64-w64-windows-gnu", flang(.windows, .x86_64).?);
    try testing.expectEqualStrings("aarch64-w64-windows-gnu", flang(.windows, .aarch64).?);
    try testing.expect(flang(.other, .own) == null);
}

test "R_ARCH: /x64 on x86_64 Windows only; aarch64 Windows has no sub-architecture" {
    try testing.expectEqualStrings("/x64", rArch(.windows, .x86_64));
    try testing.expectEqualStrings("", rArch(.windows, .aarch64));
    try testing.expectEqualStrings("", rArch(.linux, .x86_64));
    try testing.expectEqualStrings("", rArch(.linux, .aarch64));
    try testing.expectEqualStrings("", rArch(.macos, .x86_64));
    try testing.expectEqualStrings("", rArch(.macos, .aarch64));
    try testing.expectEqualStrings("", rArch(.other, .own));
}

test "emscripten-wasm32: its record's facts; wasm64 has none yet (S11-D17)" {
    try testing.expectEqualStrings("wasm32-emscripten", zig(.emscripten, .wasm32).?);
    try testing.expectEqualStrings("wasm32-emscripten", name(.emscripten, .wasm32).?);
    try testing.expectEqualStrings("wasm32-unknown-emscripten", flang(.emscripten, .wasm32).?);
    try testing.expectEqualStrings("", rArch(.emscripten, .wasm32));
    try testing.expect(zig(.emscripten, .wasm64) == null);
    try testing.expect(zig(.linux, .wasm32) == null);
}
