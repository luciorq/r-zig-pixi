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
//! No I/O here: the pin's facts and LINKED's reader for build.zig, and
//! `test` (pixi run toolchain-test) holds them to pixi.toml and the
//! reader to LINKED's format.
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
/// The package's build: 2 (libs D317), the first that ships, under its
/// sub-prefix, licenses/cmake/LINKED, the zig-* packages whose archives
/// are on bin/cmake's link line (`Linked`, parseLinked), and
/// licenses/cmake/linked-licenses/<package>/, each one's licence texts.
/// Build 0's record of what bin/cmake links was zig-cmake's dependency
/// closure in the env; build 1 dropped the run dependencies (libs D310),
/// so that closure is empty (runtime-capabilities RC-I44, RC-I45), and
/// build 2 keeps none: build.zig reads LINKED instead (Dir.linked).
/// Build 3 is the same package linked against libs' slice12
/// (2026-12-31).
pub const build = "3";
/// The directory that holds the modules: share/cmake-<major>.<minor>,
/// below the package's sub-prefix and below cmake/.
pub const data_dir = "share/cmake-4.4";

/// The package's list of what bin/cmake links, below its sub-prefix.
pub const linked_list = "licenses/cmake/LINKED";
/// The licence texts of each package of that list, in <package>/ below
/// this, below the sub-prefix.
pub const linked_licenses = "licenses/cmake/linked-licenses/";

/// One line of LINKED: a zig-* package whose archive is on bin/cmake's
/// link line (its whole pkg-config closure), its version and its full
/// build string (zig_<hash>_<number>).
pub const Linked = struct {
    name: []const u8,
    version: []const u8,
    build: []const u8,
};

pub const LinkedError = error{
    /// No line.
    Empty,
    /// The last line has no newline: a cut file.
    NoTrailingNewline,
    /// A line with other than three tab-separated fields.
    FieldCount,
    /// A field that is empty or has a blank (SOURCES' lines are
    /// space-separated) or, for the name, a `/` (it names a directory).
    BadField,
    /// A name before the line above's, by byte order.
    Unsorted,
    /// A name twice.
    Duplicate,
};

/// LINKED's lines, in its order: UTF-8, one "name<TAB>version<TAB>build"
/// line per package, sorted by name (byte order), no header, a newline
/// after the last line (a CR before it is allowed). On an error `line`
/// is the 1-based line it is about (0: the whole file).
pub fn parseLinked(gpa: mem.Allocator, text: []const u8, line: *usize) (LinkedError || mem.Allocator.Error)![]Linked {
    line.* = 0;
    if (text.len == 0) return error.Empty;
    if (text[text.len - 1] != '\n') {
        line.* = mem.count(u8, text, "\n") + 1;
        return error.NoTrailingNewline;
    }
    var out: std.ArrayList(Linked) = .empty;
    errdefer out.deinit(gpa);
    var lines = mem.splitScalar(u8, text[0 .. text.len - 1], '\n');
    var n: usize = 0;
    while (lines.next()) |raw| {
        n += 1;
        line.* = n;
        const l = mem.trimEnd(u8, raw, "\r");
        var fields: [3][]const u8 = undefined;
        var count: usize = 0;
        var it = mem.splitScalar(u8, l, '\t');
        while (it.next()) |f| : (count += 1) {
            if (count < 3) fields[count] = f;
        }
        if (count != 3) return error.FieldCount;
        for (fields, 0..) |f, i| {
            if (f.len == 0 or mem.indexOfAny(u8, f, " \t\r\n") != null) return error.BadField;
            if (i == 0 and mem.indexOfAny(u8, f, "/\\") != null) return error.BadField;
        }
        if (out.items.len > 0) switch (mem.order(u8, out.items[out.items.len - 1].name, fields[0])) {
            .lt => {},
            .eq => return error.Duplicate,
            .gt => return error.Unsorted,
        };
        try out.append(gpa, .{ .name = fields[0], .version = fields[1], .build = fields[2] });
    }
    line.* = 0;
    return out.toOwnedSlice(gpa);
}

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

test "LINKED: a good file, in its order" {
    const gpa = std.testing.allocator;
    var line: usize = undefined;
    const got = try parseLinked(gpa, "zig-bzip2\t1.0.8\tzig_abc1234_2\nzig-curl\t8.17.0\tzig_def5678_3\r\nzig-zstd\t1.5.7\tzig_0123abc_1\n", &line);
    defer gpa.free(got);
    try std.testing.expectEqual(@as(usize, 3), got.len);
    try std.testing.expectEqualStrings("zig-bzip2", got[0].name);
    try std.testing.expectEqualStrings("1.0.8", got[0].version);
    try std.testing.expectEqualStrings("zig_abc1234_2", got[0].build);
    try std.testing.expectEqualStrings("zig-curl", got[1].name);
    try std.testing.expectEqualStrings("zig_def5678_3", got[1].build);
    try std.testing.expectEqualStrings("zig-zstd", got[2].name);
    try std.testing.expectEqual(@as(usize, 0), line);
}

fn expectLinkedError(want: LinkedError, want_line: usize, text: []const u8) !void {
    var line: usize = undefined;
    try std.testing.expectError(want, parseLinked(std.testing.allocator, text, &line));
    try std.testing.expectEqual(want_line, line);
}

test "LINKED: empty, or cut" {
    try expectLinkedError(error.Empty, 0, "");
    try expectLinkedError(error.NoTrailingNewline, 2, "zig-bzip2\t1.0.8\tzig_abc1234_2\nzig-curl\t8.17.0\tzig_def5678_3");
    // a newline alone: one empty line
    try expectLinkedError(error.FieldCount, 1, "\n");
}

test "LINKED: unsorted, or a name twice" {
    try expectLinkedError(error.Unsorted, 2, "zig-curl\t8.17.0\tzig_def5678_3\nzig-bzip2\t1.0.8\tzig_abc1234_2\n");
    try expectLinkedError(error.Duplicate, 3, "zig-bzip2\t1.0.8\tzig_abc1234_2\nzig-curl\t8.17.0\tzig_def5678_3\nzig-curl\t8.17.0\tzig_def5678_3\n");
}

test "LINKED: a field count other than 3, or a bad field" {
    try expectLinkedError(error.FieldCount, 1, "zig-bzip2\t1.0.8\n");
    try expectLinkedError(error.FieldCount, 2, "zig-bzip2\t1.0.8\tzig_abc1234_2\nzig-curl\t8.17.0\tzig_def5678_3\textra\n");
    // spaces in place of tabs: one field
    try expectLinkedError(error.FieldCount, 1, "zig-bzip2 1.0.8 zig_abc1234_2\n");
    // a blank line between lines
    try expectLinkedError(error.FieldCount, 2, "zig-bzip2\t1.0.8\tzig_abc1234_2\n\nzig-curl\t8.17.0\tzig_def5678_3\n");
    try expectLinkedError(error.BadField, 1, "zig-bzip2\t\tzig_abc1234_2\n");
    try expectLinkedError(error.BadField, 1, "zig-bzip2\t1.0.8 \tzig_abc1234_2\n");
    try expectLinkedError(error.BadField, 1, "../zig-bzip2\t1.0.8\tzig_abc1234_2\n");
}
