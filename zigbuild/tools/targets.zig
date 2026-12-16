//! The targets R is built for: one record per conda subdir (T1 of the
//! feat-wasm review). build.zig reads the record of the platform it runs
//! on (`find`) and takes each fact that differs between targets from a
//! field here; platforms.zig checks every place that writes the platform
//! list out against this table.
//!
//! Logic that differs by system stays per-OS in build.zig: Windows' front
//! ends and the rest of R's gnuwin32 build, macOS's SDK lookup, and the
//! MinGW import libraries R's DLLs link each other through. A row selects
//! that logic through a field (`gnuwin32`, `sdk`, `import_libs`), so the
//! build asks the record, not the OS name.
const std = @import("std");
const floors = @import("rzig/floors.zig");

/// The system a target runs: the branch for logic that is a system's own
/// (Mach-O install names, a PE module definition, an ELF version script).
pub const Os = enum { linux, macos, windows };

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

const linux_query: std.Target.Query = .{ .abi = .gnu, .glibc_version = floors.glibc, .cpu_model = .baseline };
const macos_query: std.Target.Query = .{ .cpu_model = .baseline, .os_version_min = .{ .semver = floors.macos } };
const windows_query: std.Target.Query = .{ .abi = .gnu, .cpu_model = .baseline };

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
        .channel_os = "win",
        .channel_arch = "arm64",
        .runner = "windows-11-arm",
        .wheel = "win_arm64",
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
