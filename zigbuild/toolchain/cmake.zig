//! cmake for the extras group's cmake/ (feat-extras-group): libs-zig-pixi's
//! zig-cmake, a conda package on universe (wave 19 W19-CM d). It is
//! Kitware's CMake release source built with zig for all six platforms:
//! the cmake program alone (no ctest, cpack, ccmake or cmake-gui), static,
//! with zig's libc++ and the zig-* libraries linked in (curl with OpenSSL
//! on linux and macOS and Schannel on Windows, libarchive, libuv, expat,
//! zlib, zstd, xz, bzip2, nghttp2), so at run time it needs system
//! libraries only: on linux glibc's, at most GLIBC_2.17 on both arches, R's
//! own floor; on macOS libSystem, minos 13.0, no framework (its patch
//! leaves CoreFoundation out: `cmake --open` is unsupported); on Windows
//! system DLLs. The package installs it under <env>/zig-libs/<triple>/
//! (Windows <env>/Library/zig-libs/<triple>/): bin/cmake (cmake.exe) and
//! share/cmake-<major>.<minor>/{Modules,Templates}, which cmake finds at
//! ../share from its own place, licenses/cmake/ and provenance/. The
//! toolchain build (build.zig beside this file, cmakeDir) copies the
//! program and share/ to cmake/, as it copies flang/ from flang-zig, with
//! the packages' records.
//!
//! Until build 18 cmake/ was Kitware's own release archive per machine
//! (build.zig.zon's lazy dependencies). Its linux-aarch64 build needs
//! GLIBC_2.28, above R's floor since wave 19 (W19-F10), its macOS build
//! loads the system's libcurl and two frameworks. PyPI's cmake wheel was
//! the first choice and was dropped: its linux cmake needs the host's
//! libstdc++.so.6 and libgcc_s.so.1 (manylinux policy).
//!
//! The other channels keep their own cmake: conda has conda-forge's
//! (r-zig-extras' dependency), the wheels PyPI's (make-wheel.py).
//!
//! No I/O here: the pin's facts for build.zig, and `test` (pixi run
//! toolchain-test) holds them to pixi.toml.
const std = @import("std");
const mem = std.mem;

/// The conda package (pixi.toml's toolchain feature pins it).
pub const package = "zig-cmake";
/// Held below 4.5: cmake 4.5.0 rewrote source_group(TREE) to compare
/// path components, so Boost <= 1.92's libs/locale/CMakeLists.txt (its
/// TREE include/boost/locale with include/boost/locale.hpp in FILES)
/// fails to configure; Boost's fix (boostorg/locale#273, 2026-10-31) is
/// after 1.92.0, which arrow 26 fetches (chore-release-11 finding 33).
pub const version = "4.4.5";
/// The package's build: 0. Build 1 has no run dependencies (libs D310),
/// and build.zig's record of what bin/cmake links is zig-cmake's
/// dependency closure in the env, which is empty for it
/// (runtime-capabilities RC-I44, RC-I45). Moves when zig-cmake ships
/// its own list of linked packages and their licence texts.
pub const build = "0";
/// The directory that holds the modules: share/cmake-<major>.<minor>,
/// below the package's sub-prefix and below cmake/.
pub const data_dir = "share/cmake-4.4";

test "data_dir is the version's major.minor" {
    var it = mem.splitScalar(u8, version, '.');
    const major = it.next().?;
    const minor = it.next().?;
    const want = try std.fmt.allocPrint(std.testing.allocator, "share/cmake-{s}.{s}", .{ major, minor });
    defer std.testing.allocator.free(want);
    try std.testing.expectEqualStrings(want, data_dir);
}

test "pixi.toml pins the package at this version and build" {
    const paths = @import("paths");
    const io = std.testing.io;
    const toml = try std.Io.Dir.cwd().readFileAlloc(io, paths.pixi_toml, std.testing.allocator, .limited(4 * 1024 * 1024));
    defer std.testing.allocator.free(toml);
    const pin = package ++ " = { version = \"==" ++ version ++ "\", build = \"zig_*_" ++ build ++ "\" }";
    try std.testing.expect(mem.indexOf(u8, toml, "\n" ++ pin ++ "\n") != null);
}
