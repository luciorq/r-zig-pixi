//! The targets R is built for: one record per conda subdir (T1 of the
//! feat-wasm review), the one table of them (S11-D15). build.zig reads the
//! record of the platform it runs on (`find`), or the one
//! -Dtarget-platform names (`findCross`), and takes each fact that
//! differs between targets from a field here; rzig, whose directory this
//! file is in, answers its target questions from the same rows
//! (target.zig); platforms.zig checks every place that writes the platform
//! list out against `table`.
//!
//! `cross` holds the targets R is only cross-built for, from linux-64:
//! emscripten-wasm32 (wave 19 stage 11, S11-D2). They stay out of `table`,
//! and so out of every platform list, until a channel serves their subdir.
//!
//! The facts every repository shares (the zig-libs directory, libs-zig-pixi's
//! contract, and flang's triple) are zig-toolchain-core's table
//! (src/targets.zig, S11-D20), read per subdir by `shared`; this file adds
//! R's own. `@import("zig_toolchain_core")` is the vendored core in both
//! places this file is compiled: in build.zig's build script, the core's
//! build.zig (build.zig.zon names it), in rzig, its root.zig (rzig's
//! build.zig addCore); each exports `targets`.
//!
//! Logic that differs by system stays per-OS in build.zig: Windows' front
//! ends and the rest of R's gnuwin32 build, macOS's SDK lookup, and the
//! MinGW import libraries R's DLLs link each other through. A row selects
//! that logic through a field (`gnuwin32`, `sdk`, `import_libs`), so the
//! build asks the record, not the OS name.
const std = @import("std");
const floors = @import("floors.zig");
const core = @import("zig_toolchain_core").targets;

/// zig-toolchain-core's record of `subdir`: the facts the repositories
/// share
fn shared(comptime subdir: []const u8) core.Target {
    return (core.find(subdir) orelse @compileError(subdir ++ ": no record in zig-toolchain-core's targets.zig")).*;
}

/// The system a target runs: the branch for logic that is a system's own
/// (Mach-O install names, a PE module definition, an ELF version script).
/// emscripten: wasm modules that Emscripten's JavaScript loads
/// (zigbuild/emscripten.zig builds R for it).
pub const Os = enum { linux, macos, windows, emscripten };

pub const Target = struct {
    /// conda's name for the platform
    subdir: []const u8,
    os: Os,
    cpu: std.Target.Cpu.Arch,
    /// zig's query for R's build: CPU and OS are the native ones (build.zig
    /// takes no -Dtarget; see the target comment in its build()), with the
    /// baseline CPU model and the floors of floors.zig. Linux: the glibc
    /// floor, GNU ABI. macOS: the deployment target as os_version_min
    /// with no OS tag, so the SDK is still found. Windows: the GNU (MinGW)
    /// ABI, not the MSVC one native resolution would pick.
    query: std.Target.Query,
    /// zigbuild/config's platform part: zigbuild/config/<config>-<variant>
    /// (Windows: one set for both arches)
    config: []const u8,
    /// R_DYLIB_EXT: libR's, libRblas' and libRlapack's suffix
    dylib_ext: []const u8,
    /// conda's directory of non-Python content below a prefix: Library/
    /// on Windows, the prefix itself elsewhere
    lib_prefix: []const u8,
    /// R_HOME below the prefix. Windows: Library/lib/R, never lib/R,
    /// which NTFS folds into a conda env's Lib (Python's stdlib)
    rhome: []const u8,
    /// R_ARCH without its slash: x64 on x86_64 Windows (gnuwin32's WIN =
    /// 64), "" on aarch64 Windows (WIN=) and off Windows
    r_arch: []const u8,
    /// The rpath word for an image's own directory; null where images
    /// have no rpaths (PE finds DLLs through PATH and its directory)
    origin: ?[]const u8,
    /// Rust's names for the platform, the host triples of a rustc that
    /// builds R's packages (build.zig's rustEnv). Windows:
    /// x86_64-pc-windows-gnu and x86_64-pc-windows-gnullvm, rustup's two
    /// MinGW hosts and the two a package asks for with --target
    /// (rextendr's template and gifski: gnullvm when R_COMPILED_BY says
    /// clang, as r-zig's does; savvy's template, tok and string2path: gnu;
    /// b15-langs F21); aarch64-pc-windows-gnullvm, Rust's only MinGW
    /// target on ARM64 (F26). Never *-pc-windows-msvc, conda-forge's
    /// Windows rustc: rzig is no MSVC-flavor linker and zig ships no MSVC
    /// libraries, so an MSVC host keeps its own linker (F15).
    rust: []const []const u8,
    /// R's own Windows build (gnuwin32: its front ends, Rgraphapp, R_ARCH
    /// directories): build.zig's buildWindows
    gnuwin32: bool,
    /// links search the installed macOS SDK, found with xcrun
    sdk: bool,
    /// R's libraries link each other through MinGW import libraries
    /// (Ctx.linkSibling), not by file
    import_libs: bool,
    /// rzig's -target for zig (target.zig's `zig`, every compile and link):
    /// linux, the glibc floor; macOS, the deployment floor as
    /// "<arch>-native.<floor>" (darwin.zig says why that spelling);
    /// Windows, the GNU (MinGW) ABI; emscripten, zig's wasm32-emscripten
    zig_target: []const u8,
    /// R's platform as rzig's messages name it (target.zig's `name`; final
    /// review RZ-4): not zig's query, whose macOS form says "native" and
    /// whose linux form ends in the glibc floor
    name: []const u8,
    /// The directory below an environment's zig-libs that libs-zig-pixi's
    /// zig-* packages install into (environment.zig item 4; libs
    /// D181-D190): no glibc floor, no "native"
    zig_libs: []const u8,
    /// flang's --target: flang-zig 23.1.5's default triple for the
    /// platform, so a flang built for R's platform compiles exactly as
    /// without the flag (target.zig's `flang` says how this was checked)
    flang: []const u8,
    /// compat/channel.py's OS and arch (platforms.zig)
    channel_os: []const u8,
    channel_arch: []const u8,
    /// the GitHub-hosted runner CI builds it on (platforms.zig)
    runner: []const u8,
    /// release-assets.py's wheel tag (platforms.zig)
    wheel: []const u8,

    /// R_HOME is under Library/ (compat/channel.py's PREFIX)
    pub fn library(t: *const Target) bool {
        return t.lib_prefix.len > 0;
    }
};

const glibc = floors.majorMinor(floors.glibc);
const macos = floors.majorMinor(floors.macos);

const linux_query: std.Target.Query = .{ .abi = .gnu, .glibc_version = floors.glibc, .cpu_model = .baseline };
const macos_query: std.Target.Query = .{ .cpu_model = .baseline, .os_version_min = .{ .semver = floors.macos } };
const windows_query: std.Target.Query = .{ .abi = .gnu, .cpu_model = .baseline };
/// emcc's own target: generic wasm32 with the features Emscripten 6.0.8
/// enables by default (S11-F1: `emcc -v` with emscripten-forge's 6x
/// pin). extended_const is off: emcc's -mcpu list leaves it out, and its
/// libraries are built without it. tail_call is off too, so dispatch.zig
/// makes plain calls on wasm (S11-F6).
const emscripten_query: std.Target.Query = .{
    .cpu_arch = .wasm32,
    .os_tag = .emscripten,
    .cpu_model = .{ .explicit = &std.Target.wasm.cpu.generic },
    .cpu_features_add = std.Target.wasm.featureSet(&[_]std.Target.wasm.Feature{
        .bulk_memory,     .exception_handling, .multivalue, .mutable_globals,
        .reference_types, .simd128,            .sign_ext,   .nontrapping_fptoint,
    }),
    .cpu_features_sub = std.Target.wasm.featureSet(&[_]std.Target.wasm.Feature{.extended_const}),
};

pub const table = [_]Target{
    .{
        .subdir = "linux-64",
        .os = .linux,
        .cpu = .x86_64,
        .query = linux_query,
        .config = "linux-x86_64",
        .dylib_ext = ".so",
        .lib_prefix = "",
        .rhome = "lib/R",
        .r_arch = "",
        .origin = "$ORIGIN",
        .rust = &.{"x86_64-unknown-linux-gnu"},
        .gnuwin32 = false,
        .sdk = false,
        .import_libs = false,
        .zig_target = "x86_64-linux-gnu." ++ glibc,
        .name = "x86_64-linux-gnu",
        .zig_libs = shared("linux-64").zig_libs,
        .flang = shared("linux-64").flang,
        .channel_os = "linux",
        .channel_arch = "x86_64",
        .runner = "ubuntu-26.04",
        .wheel = "manylinux_2_17_x86_64.manylinux2014_x86_64",
    },
    .{
        .subdir = "linux-aarch64",
        .os = .linux,
        .cpu = .aarch64,
        .query = linux_query,
        .config = "linux-arm64",
        .dylib_ext = ".so",
        .lib_prefix = "",
        .rhome = "lib/R",
        .r_arch = "",
        .origin = "$ORIGIN",
        .rust = &.{"aarch64-unknown-linux-gnu"},
        .gnuwin32 = false,
        .sdk = false,
        .import_libs = false,
        .zig_target = "aarch64-linux-gnu." ++ glibc,
        .name = "aarch64-linux-gnu",
        .zig_libs = shared("linux-aarch64").zig_libs,
        .flang = shared("linux-aarch64").flang,
        .channel_os = "linux",
        .channel_arch = "aarch64",
        .runner = "ubuntu-26.04-arm",
        .wheel = "manylinux_2_17_aarch64.manylinux2014_aarch64",
    },
    .{
        .subdir = "osx-64",
        .os = .macos,
        .cpu = .x86_64,
        .query = macos_query,
        .config = "osx-x86_64",
        .dylib_ext = ".dylib",
        .lib_prefix = "",
        .rhome = "lib/R",
        .r_arch = "",
        .origin = "@loader_path",
        .rust = &.{"x86_64-apple-darwin"},
        .gnuwin32 = false,
        .sdk = true,
        .import_libs = false,
        .zig_target = "x86_64-native." ++ macos,
        .name = "x86_64-macos " ++ macos,
        .zig_libs = shared("osx-64").zig_libs,
        .flang = shared("osx-64").flang,
        .channel_os = "osx",
        .channel_arch = "x86_64",
        .runner = "macos-26-intel",
        .wheel = "macosx_13_0_x86_64",
    },
    .{
        .subdir = "osx-arm64",
        .os = .macos,
        .cpu = .aarch64,
        .query = macos_query,
        .config = "osx-arm64",
        .dylib_ext = ".dylib",
        .lib_prefix = "",
        .rhome = "lib/R",
        .r_arch = "",
        .origin = "@loader_path",
        .rust = &.{"aarch64-apple-darwin"},
        .gnuwin32 = false,
        .sdk = true,
        .import_libs = false,
        .zig_target = "aarch64-native." ++ macos,
        .name = "aarch64-macos " ++ macos,
        .zig_libs = shared("osx-arm64").zig_libs,
        .flang = shared("osx-arm64").flang,
        .channel_os = "osx",
        .channel_arch = "arm64",
        .runner = "macos-26",
        .wheel = "macosx_13_0_arm64",
    },
    .{
        .subdir = "win-64",
        .os = .windows,
        .cpu = .x86_64,
        .query = windows_query,
        .config = "win",
        .dylib_ext = ".dll",
        .lib_prefix = "Library/",
        .rhome = "Library/lib/R",
        .r_arch = "x64",
        .origin = null,
        .rust = &.{ "x86_64-pc-windows-gnu", "x86_64-pc-windows-gnullvm" },
        .gnuwin32 = true,
        .sdk = false,
        .import_libs = true,
        .zig_target = "x86_64-windows-gnu",
        .name = "x86_64-windows-gnu",
        .zig_libs = shared("win-64").zig_libs,
        .flang = shared("win-64").flang,
        .channel_os = "win",
        .channel_arch = "x86_64",
        .runner = "windows-latest",
        .wheel = "win_amd64",
    },
    .{
        .subdir = "win-arm64",
        .os = .windows,
        .cpu = .aarch64,
        .query = windows_query,
        .config = "win",
        .dylib_ext = ".dll",
        .lib_prefix = "Library/",
        .rhome = "Library/lib/R",
        .r_arch = "",
        .origin = null,
        .rust = &.{"aarch64-pc-windows-gnullvm"},
        .gnuwin32 = true,
        .sdk = false,
        .import_libs = true,
        .zig_target = "aarch64-windows-gnu",
        .name = "aarch64-windows-gnu",
        .zig_libs = shared("win-arm64").zig_libs,
        .flang = shared("win-arm64").flang,
        .channel_os = "win",
        .channel_arch = "arm64",
        .runner = "windows-11-arm",
        .wheel = "win_arm64",
    },
};

/// Targets R is cross-built for from linux-64 only (S11-D2). config has
/// no variant part: the target's abilities decide its one set (S11-D8).
pub const cross = [_]Target{
    .{
        .subdir = "emscripten-wasm32",
        .os = .emscripten,
        .cpu = .wasm32,
        .query = emscripten_query,
        .config = "emscripten-wasm32",
        .dylib_ext = ".so",
        .lib_prefix = "",
        .rhome = "lib/R",
        .r_arch = "",
        .origin = null,
        .rust = &.{"wasm32-unknown-emscripten"},
        .gnuwin32 = false,
        .sdk = false,
        .import_libs = false,
        .zig_target = "wasm32-emscripten",
        .name = "wasm32-emscripten",
        .zig_libs = shared("emscripten-wasm32").zig_libs,
        .flang = shared("emscripten-wasm32").flang,
        .channel_os = "emscripten",
        .channel_arch = "wasm32",
        .runner = "ubuntu-26.04",
        .wheel = "",
    },
};

/// The record of the platform with OS `os` and CPU `cpu`; null when the
/// table has none.
pub fn find(os: std.Target.Os.Tag, cpu: std.Target.Cpu.Arch) ?*const Target {
    for (&table) |*t| {
        if (t.cpu == cpu and std.mem.eql(u8, @tagName(t.os), @tagName(os))) return t;
    }
    return null;
}

/// The cross target of conda subdir `subdir`; null when `cross` has none
/// (a row of `table` is built on its own platform, never named).
pub fn findCross(subdir: []const u8) ?*const Target {
    for (&cross) |*t| if (std.mem.eql(u8, t.subdir, subdir)) return t;
    return null;
}

/// Every record, the table's and the cross ones: what rzig can be built
/// to compile for (target.zig)
pub const all = table ++ cross;

/// The record of the target whose OS and CPU have these names (rzig's
/// Ctx.Os and Arch tags); null when there is none.
pub fn findNamed(os: []const u8, cpu: []const u8) ?*const Target {
    for (&all) |*t| {
        if (std.mem.eql(u8, @tagName(t.os), os) and std.mem.eql(u8, @tagName(t.cpu), cpu)) return t;
    }
    return null;
}

/// The record of conda subdir `subdir`, a table row or a cross target
pub fn findSubdir(subdir: []const u8) ?*const Target {
    for (&all) |*t| if (std.mem.eql(u8, t.subdir, subdir)) return t;
    return null;
}

/// The platform cross targets are built on (S11-D2)
pub const cross_host = "linux-64";

/// Where the cross R for target `subdir` is installed, below the
/// environment of cross_host's R: lib/R-<subdir>, beside that R's lib/R,
/// so one environment has both R's a package build runs (S11-D21). Its
/// launchers are bin/R-<subdir> and bin/Rscript-<subdir>.
pub fn crossRhome(comptime subdir: []const u8) []const u8 {
    return cross_rhome_prefix ++ subdir;
}

/// crossRhome's part before the subdir
pub const cross_rhome_prefix = "lib/R-";

test "findCross: every cross target by its subdir, no row of the table" {
    for (&cross) |*t| try std.testing.expectEqual(t, findCross(t.subdir).?);
    for (&table) |*t| try std.testing.expectEqual(null, findCross(t.subdir));
    try std.testing.expectEqual(null, findCross("emscripten-wasm64"));
}

test "find: a cross target is never the native one" {
    try std.testing.expectEqual(null, find(.emscripten, .wasm32));
}

test "find: each row by its OS and CPU, nothing else" {
    for (&table) |*t| {
        const tag: std.Target.Os.Tag = switch (t.os) {
            inline else => |o| @field(std.Target.Os.Tag, @tagName(o)),
        };
        try std.testing.expectEqual(t, find(tag, t.cpu).?);
    }
    try std.testing.expectEqual(null, find(.freebsd, .x86_64));
    try std.testing.expectEqual(null, find(.linux, .riscv64));
}

test "findNamed and findSubdir: every record, by its names" {
    for (&all) |*t| {
        try std.testing.expectEqual(t, findNamed(@tagName(t.os), @tagName(t.cpu)).?);
        try std.testing.expectEqual(t, findSubdir(t.subdir).?);
    }
    try std.testing.expectEqual(null, findNamed("emscripten", "wasm64"));
    try std.testing.expectEqual(null, findSubdir("emscripten-wasm64"));
}
