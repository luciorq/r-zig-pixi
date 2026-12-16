//! Info-ZIP zip for the build tools (.github/devdocs/b14-l4/PLAN.md, user
//! decision U4; linux and macOS since build 15, b15 decision WD11 a): R
//! CMD INSTALL --build and utils::zip() run `zip` (R_ZIPCMD, default
//! "zip"), which neither MSYS2's set (no m2-zip in r-zig-build-tools)
//! nor busybox-w32 (no zip applet) had, nor a linux or macOS host without
//! one (python:*-slim). Built from Info-ZIP's release tarball by
//! zigbuild/zip/build.zig (the toolchain build's r_zig_zip path
//! dependency) into usr/bin/zip (Windows zip.exe; r-zig-build-tools).
//!
//! The tarball: `url` and `sha256` below, which SOURCES records. The
//! standalone build fetches it as build.zig.zon's lazy `zip` dependency
//! from Debian's copy of the same tarball (`mirror`; zig keeps
//! SourceForge's redirect target's top directory, so the tree's hash
//! differs) and checks its own hash of the tree; the conda build takes it
//! as a source of recipe/recipe.yaml (rattler-build checks the sha256)
//! and passes the unpacked directory as -Dzip=<dir>. The `test` step
//! checks that the zon's URL and the recipe's URL and sha256 are these.
const std = @import("std");
const mem = std.mem;

pub const version = "3.0";
pub const url = "https://downloads.sourceforge.net/project/infozip/Zip%203.x%20%28latest%29/3.0/zip30.tar.gz";
/// The same tarball (sha256), as Debian ships it.
pub const mirror = "https://deb.debian.org/debian/pool/main/z/zip/zip_3.0.orig.tar.gz";
pub const sha256 = "f0e8bb1f9b7eb0b01285495a2699df3a4b766784c1765a8f1aeedf63c0806369";
/// LICENSE is its text (the Info-ZIP license, version 2007-Mar-4).
pub const license = "Info-ZIP";
/// zigbuild/zip/build.zig's `patches`, the same files in the same order
/// (the test checks), applied for Windows: paths past MAX_PATH (backlog
/// N15-7). installZip ships them, and the Zig source they call, in
/// LICENSES/zip/ on Windows (the license asks that an altered version be
/// marked as one).
pub const patches = [_][]const u8{
    "patches/0001-long-paths.patch",
};
/// r-zig's Zig source zip's Windows build links, relative to zigbuild/zip.
pub const windows_zig = [_][]const u8{"../winpath/longpath.zig"};

test "zigbuild/zip applies these patches, which exist" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    const src = try std.Io.Dir.cwd().readFileAlloc(io, @import("paths").zip_build, a, .limited(1024 * 1024));
    defer a.free(src);
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(a);
    try list.appendSlice(a, "pub const patches = [_][]const u8{\n");
    for (patches) |p| try list.print(a, "    \"{s}\",\n", .{p});
    try list.appendSlice(a, "};\n");
    try std.testing.expect(mem.indexOf(u8, src, list.items) != null);
    const dir = std.fs.path.dirname(@import("paths").zip_build).?;
    for (patches ++ windows_zig) |p| {
        const path = try std.fs.path.join(a, &.{ dir, p });
        defer a.free(path);
        try std.Io.Dir.cwd().access(io, path, .{});
    }
}

test "build.zig.zon fetches the mirror" {
    const zon = @embedFile("build.zig.zon");
    try std.testing.expect(mem.indexOf(u8, zon, ".url = \"" ++ mirror ++ "\",") != null);
    const own = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, @import("paths").zip_zon, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(own);
    try std.testing.expect(mem.indexOf(u8, own, ".url = \"" ++ mirror ++ "\",") != null);
}

test "recipe.yaml's source is this url, the mirror and sha256" {
    const recipe_path = @import("paths").recipe;
    const io = std.testing.io;
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, recipe_path, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(yaml);
    // `url:`, `- <url>`, `- <mirror>`, then `sha256:`
    const at = mem.indexOf(u8, yaml, "- " ++ url ++ "\n") orelse return error.RecipeHasNoZipUrl;
    try std.testing.expect(mem.endsWith(u8, mem.trimEnd(u8, yaml[0..at], " "), "url:\n"));
    var lines = mem.splitScalar(u8, yaml[at..], '\n');
    _ = lines.next();
    try std.testing.expectEqualStrings("- " ++ mirror, mem.trim(u8, lines.next() orelse "", " \r"));
    try std.testing.expectEqualStrings("sha256: " ++ sha256, mem.trim(u8, lines.next() orelse "", " \r"));
}

test "recipe-sources/recipe.yaml packages this archive with this sha256, and zig-toolchain.sh unpacks it (b17, B16-D76)" {
    const archive = "zip30.tar.gz";
    const io = std.testing.io;
    const a = std.testing.allocator;
    const paths = @import("paths");
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, paths.recipe_sources, a, .limited(1024 * 1024));
    defer a.free(yaml);
    // the source's sha256, then its file_name on the next line
    try std.testing.expect(std.mem.indexOf(u8, yaml, "sha256: " ++ sha256 ++ "\n      file_name: " ++ archive ++ "\n") != null);
    const sh = try std.Io.Dir.cwd().readFileAlloc(io, paths.toolchain_sh, a, .limited(1024 * 1024));
    defer a.free(sh);
    try std.testing.expect(std.mem.indexOf(u8, sh, "zip:" ++ archive) != null);
}
