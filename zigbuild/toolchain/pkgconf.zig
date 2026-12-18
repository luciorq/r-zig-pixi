//! pkgconf for the build-tools group, on every OS (feat-standalone-toolchain,
//! after phase 9; PHASE7 user decision D0 a, PHASE4 open point F a; linux
//! and macOS since wave 19, W18-MS-D5 a): built from upstream's source
//! tarball with zig, without meson, one exe under two names, pkgconf and
//! pkg-config. Named either, it takes the default personality: cli/main.c
//! reads one from argv[0] only when the name has `-pkg`. On Windows it is
//! usr/bin's pkgconf.exe and pkg-config.exe, on the session's PATH
//! (W18-D2W a); it replaced conda-forge's pkg-config 0.29.2 (MSVC, with
//! glib), which printed Libs.private without --static (ncdf4, RPostgres).
//! On linux and macOS it is R CMD's own tool, R_HOME/bin/toolchain/rcmd's
//! pkgconf and pkg-config, on R CMD's PATH only (W18-MS-D2 b; build.zig's
//! rcmd_tools_dir), ahead of any pkg-config of the host or the env.
//!
//! The sources are libpkgconf's and the cli's (meson.build's lists, less
//! bomtool, spdxtool and pccritic), compiled into one exe, with
//! meson.build's project arguments and c_std, -DPKGCONFIG_IS_STATIC, and
//! a config.h with what meson's probes give (a link and a header check
//! per function, with the project's feature-test macros), probed with zig
//! cc for each target at R's floors:
//!   *-windows-gnu (zig 0.16, x86_64 and aarch64; the same from 3.0.7 to
//!   3.0.11): strdup, strcasecmp and strncasecmp only;
//!   *-linux-gnu, glibc 2.17 (zig 0.17.1, x86_64 and aarch64):
//!   getc_unlocked, strndup, strdup, strncasecmp, strcasecmp, readlinkat,
//!   mkdtemp and nl_langinfo_l; no reallocarray (glibc 2.26), pledge or
//!   unveil (OpenBSD's);
//!   *-macos 13.0 (zig 0.17.1, aarch64 and x86_64): as linux less
//!   mkdtemp, which macOS declares in unistd.h, not the stdlib.h
//!   meson.build names (no source of the exe calls it).
//! No path of the build machine. On _WIN32 the search path is <exe
//! dir>/../lib/pkgconfig and <exe dir>/../share/pkgconfig
//! (libpkgconf/personality.c) and PKG_DEFAULT_PATH only its fallback;
//! elsewhere PKG_DEFAULT_PATH is the whole default. It, SYSTEM_LIBDIR,
//! SYSTEM_INCLUDEDIR and PERSONALITY_PATH are empty on every OS: no
//! default directory, and nothing filtered from --cflags or --libs. A
//! host's /usr/lib/pkgconfig, /usr/share/pkgconfig or
//! /usr/lib/<triple>/pkgconfig is never searched unless PKG_CONFIG_PATH
//! or PKG_CONFIG_LIBDIR names it. R's etc/Rcmd_environ sets the search
//! path: on Windows PKG_CONFIG_PATH and PKG_CONFIG_LIBDIR, zig-libs' .pc
//! files and its env's Library/lib/pkgconfig and Library/share/pkgconfig
//! (R's build.zig, rcmdEnviron); on linux and macOS zig-libs' .pc files
//! first on PKG_CONFIG_PATH and a PKG_CONFIG_LIBDIR of zig-libs', R's own
//! prefix's lib/pkgconfig and share/pkgconfig and R_ZIG_EXTRA_ENV's
//! (unixRcmdEnvironText; w18 M3 a), unless the user set one. Every
//! compile maps the source directory away (-ffile-prefix-map), so
//! __FILE__ is the path in the tarball.
//!
//! The tarball: `url` and `sha256` below, which SOURCES records. The
//! standalone build fetches it as build.zig.zon's lazy `pkgconf`
//! dependency (zig checks its own hash of the tree); the conda build
//! takes it as a source of recipe/recipe.yaml (rattler-build checks the
//! sha256) and passes the unpacked directory as -Dpkgconf=<dir>. The
//! `test` step checks that the zon's URL and the recipe's URL and sha256
//! are these.
const std = @import("std");
const mem = std.mem;

pub const version = "3.0.11";
pub const url = "https://distfiles.ariadne.space/pkgconf/pkgconf-" ++ version ++ ".tar.xz";
pub const sha256 = "d0cd841bc8e55b9da888106c00dc256d05b7d1d8e5a46f4be4eb4c5125bd2dc4";
/// meson.build's `license`; COPYING is its text.
pub const license = "ISC";

const sources = [_][]const u8{
    "libpkgconf/argvsplit",  "libpkgconf/audit",    "libpkgconf/buffer",   "libpkgconf/bufferset",
    "libpkgconf/bytecode",   "libpkgconf/bsdstubs", "libpkgconf/cache",    "libpkgconf/client",
    "libpkgconf/dependency", "libpkgconf/fileio",   "libpkgconf/fragment", "libpkgconf/license",
    "libpkgconf/output",     "libpkgconf/parser",   "libpkgconf/path",     "libpkgconf/personality",
    "libpkgconf/pkg",        "libpkgconf/queue",    "libpkgconf/tuple",    "libpkgconf/variable",
    "libpkgconf/version",    "cli/main",            "cli/core",            "cli/getopt_long",
    "cli/renderer-msvc",
};

/// pkgconf's pkgconf.manifest.in less its assemblyIdentity (whose version
/// must have four parts): the UTF-8 code page and long paths.
const manifest =
    \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    \\<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
    \\  <application>
    \\    <windowsSettings>
    \\      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    \\      <longPathAware  xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    \\    </windowsSettings>
    \\  </application>
    \\</assembly>
    \\
;

pub const Error = error{PkgconfBuild};

/// pkgconf for `os` and `arch` (Windows: pkgconf.exe, *-windows-gnu;
/// linux: glibc 2.17; macOS: 13.0; the baseline CPU on unix: it ships)
/// from the unpacked tarball `dir` (absolute), whose meson.build must be
/// this version's.
pub fn add(b: *std.Build, os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch, dir: []const u8) Error!*std.Build.Step.Compile {
    const meson = std.Io.Dir.cwd().readFileAlloc(b.graph.io, b.fmt("{s}/meson.build", .{dir}), b.allocator, .limited(1024 * 1024)) catch |err|
        return fail("pkgconf: cannot read {s}/meson.build ({t}): -Dpkgconf names pkgconf {s}'s unpacked tarball", .{ dir, err, version });
    const got = mesonString(meson, "version : '") orelse
        return fail("pkgconf: {s}/meson.build names no version", .{dir});
    if (!mem.eql(u8, got, version))
        return fail("pkgconf: {s} is pkgconf {s}, not {s} (zigbuild/toolchain/pkgconf.zig's, which SOURCES records)", .{ dir, got, version });
    const bugreport = mesonString(meson, "cdata.set_quoted('PACKAGE_BUGREPORT', '") orelse
        return fail("pkgconf: {s}/meson.build sets no PACKAGE_BUGREPORT", .{dir});

    const query: std.Target.Query = switch (os) {
        .windows => .{ .cpu_arch = arch, .os_tag = .windows, .abi = .gnu },
        .linux => .{ .cpu_arch = arch, .os_tag = .linux, .abi = .gnu, .cpu_model = .baseline, .glibc_version = .{ .major = 2, .minor = 17, .patch = 0 } },
        .macos => .{ .cpu_arch = arch, .os_tag = .macos, .cpu_model = .baseline, .os_version_min = .{ .semver = .{ .major = 13, .minor = 0, .patch = 0 } } },
        else => return fail("pkgconf: no build for {t}", .{os}),
    };
    const gen = b.addWriteFiles();
    _ = gen.add("libpkgconf/config.h", b.fmt("{s}" ++
        \\#define PACKAGE_BUGREPORT "{s}"
        \\#define PACKAGE_NAME "pkgconf"
        \\#define PACKAGE_VERSION "{s}"
        \\#define PKG_DEFAULT_PATH ""
        \\#define SYSTEM_INCLUDEDIR ""
        \\#define SYSTEM_LIBDIR ""
        \\#define PERSONALITY_PATH ""
        \\
    , .{ configDecls(os), bugreport, version }));
    const mod = b.createModule(.{
        .target = b.resolveTargetQuery(query),
        .optimize = .ReleaseFast,
        .strip = true,
        .link_libc = true,
    });
    mod.addIncludePath(gen.getDirectory());
    mod.addIncludePath(b.graph.cwdRelativePath(dir));
    mod.addIncludePath(b.graph.cwdRelativePath(b.fmt("{s}/libpkgconf", .{dir})));
    mod.addIncludePath(b.graph.cwdRelativePath(b.fmt("{s}/cli", .{dir})));
    // -fno-file-reproducible keeps the mapped path's `/` (once a map
    // applies, clang otherwise writes the target's `\`).
    const flags: []const []const u8 = &.{
        "-std=c99",                               "-O2",               "-D_ATFILE_SOURCE",          "-D_BSD_SOURCE",
        "-D_DARWIN_C_SOURCE",                     "-D_DEFAULT_SOURCE", "-D_POSIX_C_SOURCE=200809L", "-D_XOPEN_SOURCE=700",
        "-DPKGCONFIG_IS_STATIC",                  "-Wall",             "-Wextra",                   "-fno-file-reproducible",
        b.fmt("-ffile-prefix-map={s}/=", .{dir}),
    };
    for (sources) |s| mod.addCSourceFile(.{ .file = b.graph.cwdRelativePath(b.fmt("{s}/{s}.c", .{ dir, s })), .flags = flags });
    if (os == .windows) mod.linkSystemLibrary("advapi32", .{});
    return b.addExecutable(.{
        .name = "pkgconf",
        .root_module = mod,
        .win32_manifest = if (os == .windows) b.addWriteFiles().add("pkgconf.manifest", manifest) else null,
    });
}

/// config.h's HAVE_DECL_ lines for `os`: what meson.build's probes give
/// there (the header comment's table).
fn configDecls(os: std.Target.Os.Tag) []const u8 {
    return switch (os) {
        .windows =>
        \\#define HAVE_DECL_STRNDUP 0
        \\#define HAVE_DECL_REALLOCARRAY 0
        \\#define HAVE_DECL_PLEDGE 0
        \\#define HAVE_DECL_UNVEIL 0
        \\#define HAVE_DECL_READLINKAT 0
        \\#define HAVE_DECL_MKDTEMP 0
        \\#define HAVE_DECL_GETC_UNLOCKED 0
        \\#define HAVE_DECL_NL_LANGINFO_L 0
        \\
        ,
        .macos =>
        \\#define HAVE_DECL_STRNDUP 1
        \\#define HAVE_DECL_REALLOCARRAY 0
        \\#define HAVE_DECL_PLEDGE 0
        \\#define HAVE_DECL_UNVEIL 0
        \\#define HAVE_DECL_READLINKAT 1
        \\#define HAVE_DECL_MKDTEMP 0
        \\#define HAVE_DECL_GETC_UNLOCKED 1
        \\#define HAVE_DECL_NL_LANGINFO_L 1
        \\
        ,
        else =>
        \\#define HAVE_DECL_STRNDUP 1
        \\#define HAVE_DECL_REALLOCARRAY 0
        \\#define HAVE_DECL_PLEDGE 0
        \\#define HAVE_DECL_UNVEIL 0
        \\#define HAVE_DECL_READLINKAT 1
        \\#define HAVE_DECL_MKDTEMP 1
        \\#define HAVE_DECL_GETC_UNLOCKED 1
        \\#define HAVE_DECL_NL_LANGINFO_L 1
        \\
        ,
    };
}

/// The single-quoted value after `key` in meson.build.
fn mesonString(meson: []const u8, key: []const u8) ?[]const u8 {
    const at = mem.indexOf(u8, meson, key) orelse return null;
    const rest = meson[at + key.len ..];
    return rest[0 .. mem.indexOfScalar(u8, rest, '\'') orelse return null];
}

fn fail(comptime fmt: []const u8, args: anytype) error{PkgconfBuild} {
    std.debug.print("error: " ++ fmt ++ "\n", args);
    return error.PkgconfBuild;
}

// --- tests: the pins agree --------------------------------------------

test "build.zig.zon fetches this url" {
    const zon = @embedFile("build.zig.zon");
    try std.testing.expect(mem.indexOf(u8, zon, ".url = \"" ++ url ++ "\",") != null);
}

test "recipe.yaml's pkgconf source is this url and sha256" {
    // build.zig's test step passes the recipe's path (the conda build
    // runs no test, and its sources hold no recipe/)
    const recipe_path = @import("paths").recipe;
    const io = std.testing.io;
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, recipe_path, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(yaml);
    const at = mem.indexOf(u8, yaml, "url: " ++ url ++ "\n") orelse return error.RecipeHasNoPkgconfUrl;
    var lines = mem.splitScalar(u8, yaml[at..], '\n');
    _ = lines.next();
    const next = mem.trim(u8, lines.next() orelse "", " \r");
    try std.testing.expectEqualStrings("sha256: " ++ sha256, next);
}

test "make's, zip's and r-zig's Windows programs carry this manifest" {
    // the literal as each build.zig spells it (b15-native ND-5): one
    // manifest for every exe the build tools build but busybox
    const a = std.testing.allocator;
    var literal: std.ArrayList(u8) = .empty;
    defer literal.deinit(a);
    try literal.appendSlice(a, "const manifest =\n");
    var lines = mem.splitScalar(u8, manifest, '\n');
    while (lines.next()) |l| try literal.print(a, "    \\\\{s}\n", .{l});
    try literal.appendSlice(a, ";\n");
    for ([_][]const u8{ @import("paths").make_build, @import("paths").zip_build, @import("paths").busybox }) |path| {
        const src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, a, .limited(1 << 20));
        defer a.free(src);
        if (mem.indexOf(u8, src, literal.items) == null) {
            std.debug.print("{s}: its manifest is not pkgconf.zig's\n", .{path});
            return error.ManifestDiffers;
        }
    }
}

test "config.h: the eight HAVE_DECL_ macros the sources test, once each, on every OS" {
    const names = [_][]const u8{ "STRNDUP", "REALLOCARRAY", "PLEDGE", "UNVEIL", "READLINKAT", "MKDTEMP", "GETC_UNLOCKED", "NL_LANGINFO_L" };
    for ([_]std.Target.Os.Tag{ .windows, .linux, .macos }) |os| {
        const decls = configDecls(os);
        for (names) |name| {
            var buf: [64]u8 = undefined;
            const key = try std.fmt.bufPrint(&buf, "#define HAVE_DECL_{s} ", .{name});
            try std.testing.expectEqual(1, mem.count(u8, decls, key));
        }
        try std.testing.expectEqual(names.len, mem.count(u8, decls, "\n"));
        try std.testing.expectEqual(names.len, mem.count(u8, decls, "#define HAVE_DECL_"));
    }
    // the probes' differences: unix has strndup, readlinkat, getc_unlocked
    // and nl_langinfo_l; mkdtemp is linux's only (macOS: unistd.h)
    try std.testing.expect(mem.indexOf(u8, configDecls(.windows), "STRNDUP 0\n") != null);
    try std.testing.expect(mem.indexOf(u8, configDecls(.linux), "MKDTEMP 1\n") != null);
    try std.testing.expect(mem.indexOf(u8, configDecls(.macos), "MKDTEMP 0\n") != null);
    try std.testing.expect(mem.indexOf(u8, configDecls(.macos), "NL_LANGINFO_L 1\n") != null);
    try std.testing.expect(mem.indexOf(u8, configDecls(.linux), "REALLOCARRAY 0\n") != null);
}

test "meson.build's strings" {
    const meson = "project(\n  'pkgconf',\n  'c',\n  version : '3.0.11',\n  license : 'ISC',\n";
    try std.testing.expectEqualStrings("3.0.11", mesonString(meson, "version : '").?);
    try std.testing.expect(mesonString(meson, "nothing '") == null);
}

test "recipe-sources/recipe.yaml packages this archive with this sha256, and zig-toolchain.sh unpacks it (b17, B16-D76)" {
    const archive = "pkgconf-" ++ version ++ ".tar.xz";
    const io = std.testing.io;
    const a = std.testing.allocator;
    const paths = @import("paths");
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, paths.recipe_sources, a, .limited(1024 * 1024));
    defer a.free(yaml);
    // the source's sha256, then its file_name on the next line
    try std.testing.expect(std.mem.indexOf(u8, yaml, "sha256: " ++ sha256 ++ "\n      file_name: " ++ archive ++ "\n") != null);
    const sh = try std.Io.Dir.cwd().readFileAlloc(io, paths.toolchain_sh, a, .limited(1024 * 1024));
    defer a.free(sh);
    try std.testing.expect(std.mem.indexOf(u8, sh, "pkgconf:" ++ archive) != null);
}
