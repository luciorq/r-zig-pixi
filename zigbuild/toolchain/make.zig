//! GNU make for the build-tools group's usr/bin/make on every OS (backlog
//! L7; .github/devdocs/b13-build/PLAN.md D10-D12): built from upstream's
//! release tarball by zigbuild/make/build.zig (the toolchain build's
//! r_zig_make path dependency), in place of conda-forge's make on linux
//! and macOS, and since build 15 of MSYS2's m2-make on Windows (b15
//! decision ND-D1 a; r-zig-native-tools' native/bin/make.exe in build 14,
//! b14-l4 PLAN.md).
//!
//! The tarball: `url` and `sha256` below, which usr/SOURCES records. The
//! standalone build fetches it as build.zig.zon's lazy `make` dependency
//! (zig checks its own hash of the tree); the conda build takes it as a
//! source of recipe/recipe.yaml (rattler-build checks the sha256) and
//! passes the unpacked directory as -Dmake=<dir>. The `test` step checks
//! that the zon's URL and the recipe's URL and sha256 are these.
//!
//! r-zig's patches to it (`patches`; zigbuild/make/patches/, applied by
//! zigbuild/make/build.zig on every OS) go into usr/LICENSES/make/ with
//! COPYING and SOURCE: with the tarball they are make's complete source.
const std = @import("std");
const mem = std.mem;

pub const version = "4.4.1";
pub const url = "https://ftp.gnu.org/gnu/make/make-" ++ version ++ ".tar.gz";
/// Where build.zig.zon fetches it: the same bytes from the mirror
/// recipe.yaml lists after `url` (ftp.gnu.org timed out in CI three
/// times; b16-ci CI-D1). SOURCES names `url`.
pub const fetch_url = "https://mirrors.kernel.org/gnu/make/make-" ++ version ++ ".tar.gz";
pub const sha256 = "dd16fb1d67bfab79a72f5e8390735c49e3e8e70b4945a15ab1f81ddb78658fb3";
/// COPYING is its text (GPL version 3; the sources say "or any later").
pub const license = "GPL-3.0-or-later";
/// zigbuild/make/build.zig's `patches`, the same files in the same order
/// (the test checks): make for Windows' shell metacharacters and builtins
/// as unix make's (b15-native CX-J1); paths past MAX_PATH on Windows
/// (backlog N15-7).
pub const patches = [_][]const u8{
    "patches/0001-unix-shell-lists.patch",
    "patches/0002-long-paths.patch",
};

/// r-zig's Zig sources make's Windows build links (zigbuild/make/build.zig;
/// part of make.exe's source, installMake ships them): relative to
/// zigbuild/make.
pub const windows_zig = [_][]const u8{ "dirent.zig", "../winpath/longpath.zig" };

test "build.zig.zon fetches fetch_url, a mirror recipe.yaml lists" {
    const zon = @embedFile("build.zig.zon");
    try std.testing.expect(mem.indexOf(u8, zon, ".url = \"" ++ fetch_url ++ "\",") != null);
    const recipe_path = @import("paths").recipe;
    const io = std.testing.io;
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, recipe_path, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(yaml);
    try std.testing.expect(mem.indexOf(u8, yaml, "- " ++ fetch_url ++ "\n") != null);
}

test "recipe.yaml's source is this url and sha256" {
    const recipe_path = @import("paths").recipe;
    const io = std.testing.io;
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, recipe_path, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(yaml);
    // `url: <url>`, or a mirror list whose first entry is `url`
    // (`url:`, `- <url>`, `- <mirror>`...), then `sha256:`.
    const scalar = mem.indexOf(u8, yaml, "url: " ++ url ++ "\n");
    const item = mem.indexOf(u8, yaml, "- " ++ url ++ "\n");
    const at = scalar orelse item orelse return error.RecipeHasNoMakeUrl;
    if (scalar == null) {
        const prev = mem.trimEnd(u8, yaml[0..at], " ");
        try std.testing.expect(mem.endsWith(u8, prev, "url:\n"));
    }
    var lines = mem.splitScalar(u8, yaml[at..], '\n');
    _ = lines.next();
    var line = mem.trim(u8, lines.next() orelse "", " \r");
    while (mem.startsWith(u8, line, "- https://")) line = mem.trim(u8, lines.next() orelse "", " \r");
    try std.testing.expectEqualStrings("sha256: " ++ sha256, line);
}

test "zigbuild/make applies these patches, which exist" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    const src = try std.Io.Dir.cwd().readFileAlloc(io, @import("paths").make_build, a, .limited(1024 * 1024));
    defer a.free(src);
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(a);
    try list.appendSlice(a, "pub const patches = [_][]const u8{\n");
    for (patches) |p| try list.print(a, "    \"{s}\",\n", .{p});
    try list.appendSlice(a, "};\n");
    try std.testing.expect(mem.indexOf(u8, src, list.items) != null);
    const dir = std.fs.path.dirname(@import("paths").make_build).?;
    for (patches ++ windows_zig) |p| {
        const path = try std.fs.path.join(a, &.{ dir, p });
        defer a.free(path);
        try std.Io.Dir.cwd().access(io, path, .{});
    }
}

test "recipe-sources/recipe.yaml packages this archive with this sha256, and zig-toolchain.sh unpacks it (b17, B16-D76)" {
    const archive = "make-" ++ version ++ ".tar.gz";
    const io = std.testing.io;
    const a = std.testing.allocator;
    const paths = @import("paths");
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, paths.recipe_sources, a, .limited(1024 * 1024));
    defer a.free(yaml);
    // the source's sha256, then its file_name on the next line
    try std.testing.expect(std.mem.indexOf(u8, yaml, "sha256: " ++ sha256 ++ "\n      file_name: " ++ archive ++ "\n") != null);
    const sh = try std.Io.Dir.cwd().readFileAlloc(io, paths.toolchain_sh, a, .limited(1024 * 1024));
    defer a.free(sh);
    try std.testing.expect(std.mem.indexOf(u8, sh, "make:" ++ archive) != null);
}
