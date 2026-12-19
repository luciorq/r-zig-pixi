//! Packages that download a prebuilt library while they install, and the
//! zig-* libraries r-zig gives them instead (no-downloads PLAN; the
//! user, 2026-12-19: "if a binary does not exist it should be provided
//! by zig-* libraries"). The one place that names CRAN packages; three
//! files are written from it at build time (build.zig):
//!
//!   - Windows etc$(R_ARCH)/Makevars.site (`windowsSite`), `programs`: a
//!     package that downloads a prebuilt program into a make target (zip's
//!     tools/zip.exe) gets the build tools' own one copied there instead.
//!   - Windows etc$(R_ARCH)/Makevars.site (`windowsSite`), `bundles`: a package whose
//!     Makevars.ucrt runs tools/winlibs.R from an order-only `$(RWINLIB)`
//!     target (an r-windows bundle from GitHub, no local path) gets that
//!     target with `mkdir -p` as its recipe (GNU make takes the later one:
//!     install.R reads Makevars.ucrt, Makeconf, Makevars.site,
//!     winshlib.mk), so winlibs.R never runs and the package's `cleanup`
//!     removes an empty directory; its flags come from the zig-* module's
//!     pkg-config file (--static: rzig's zig-libs closure is linux and
//!     macOS only), its own Windows system libraries kept. A missing
//!     module stops the install in that recipe with one line naming the
//!     zig-* package. No `$(shell)` outside recursive assignments and
//!     recipes: rzig's `R CMD config`, which install.R runs on Windows for
//!     every package, reads this file without make and refuses an
//!     expanded `$(shell)`; `=` and `+=` stay unexpanded there.
//!     The package's own RWINLIB is not changed: its prerequisite lines
//!     were expanded when its Makevars was read.
//!   - etc/r-zig-packages.tsv (`packagesTsv`): variables install.R sets
//!     for one package's install (patch 0029), where the package itself
//!     has a switch (arrow's LIBARROW_BINARY, V8's INCLUDE_DIR/LIB_DIR);
//!     `@zig_libs@` is R_ZIG_LIBS (etc/Rcmd_environ).
//!   - etc/r-zig-downloads.txt (`downloadsTxt`): URL prefixes of prebuilt
//!     libraries; download.file() refuses them during R CMD INSTALL
//!     (patch 0029), unless R_ZIG_ALLOW_DOWNLOADS is set.
const std = @import("std");
const mem = std.mem;

pub const Os = enum { linux, macos, windows };

/// A Windows package whose Makevars.ucrt downloads its bundle through an
/// order-only `$(RWINLIB)` target.
pub const Bundle = struct {
    package: []const u8,
    /// pkg-config modules that replace the bundle
    modules: []const u8,
    /// the zig-* package that has them (the message when they are missing)
    zig: []const u8,
    /// the package's own Windows system libraries (its Makevars.ucrt), kept
    system_libs: []const u8,
};

/// CRAN's packages as of 2026-12-19 (curl 8.3.0, gert, magick 2.9.1:
/// src/Makevars.ucrt; read in no-downloads PLAN).
pub const bundles = [_]Bundle{
    .{ .package = "curl", .modules = "libcurl", .zig = "zig-libcurl", .system_libs = "-lwinhttp -lgdi32 -lws2_32 -lcrypt32 -lbcrypt -lwldap32" },
    .{ .package = "gert", .modules = "libgit2", .zig = "zig-libgit2", .system_libs = "-lwinhttp -lws2_32 -lcrypt32 -lole32 -lrpcrt4 -lsecur32" },
    .{ .package = "magick", .modules = "Magick++-6.Q16", .zig = "zig-imagemagick", .system_libs = "-lusp10 -liphlpapi -lgdiplus -lgdi32 -lole32 -ldnsapi -lmsimg32 -lws2_32 -luserenv -lbcrypt -lurlmon -lrpcrt4 -lshlwapi -luuid -lntdll" },
};

/// A Windows package whose Makevars.win downloads a prebuilt program into
/// a make target; R's build tools have it (built from source by the
/// toolchain tree, R_HOME/bin/toolchain/usr/bin, on R CMD's PATH).
pub const Program = struct {
    package: []const u8,
    /// the make target the package's recipe downloads
    target: []const u8,
    /// the build tools' program copied there instead
    program: []const u8,
};

/// zip 2.3.x: tools/zip.exe from rwinlib (tools/getzipexe.R), Info-ZIP's
/// zip; the build tools' zip is Info-ZIP 3.0 built with zig.
pub const programs = [_]Program{
    .{ .package = "zip", .target = "tools/zip.exe", .program = "zip" },
};

/// One variable for one package's install, on the OSes listed.
pub const Var = struct {
    package: []const u8,
    oses: []const Os,
    name: []const u8,
    value: []const u8,
};

const unix = &[_]Os{ .linux, .macos };

pub const vars = [_]Var{
    // arrow: no libarrow download or build; zig-arrow by pkg-config (the
    // stress row's LIBARROW_BINARY@linux/macos=false, B16-D62). Windows'
    // configure.win takes pkg-config's arrow already.
    .{ .package = "arrow", .oses = unix, .name = "LIBARROW_BINARY", .value = "false" },
    .{ .package = "arrow", .oses = unix, .name = "LIBARROW_BUILD", .value = "false" },
    // V8: its configure takes INCLUDE_DIR/LIB_DIR before it downloads
    // (linux: jeroen/build-v8-static by curl::curl_download; macOS:
    // autobrew by shell curl). zig-libs has no libv8 yet (asked of
    // libs-zig-pixi), so configure stops at its libv8 check instead.
    .{ .package = "V8", .oses = unix, .name = "INCLUDE_DIR", .value = "@zig_libs@/include" },
    .{ .package = "V8", .oses = unix, .name = "LIB_DIR", .value = "@zig_libs@/lib" },
};

/// URL prefixes of prebuilt libraries that packages fetch while they
/// install: r-windows' and rwinlib's bundles (tools/winlibs.R: V8, gifski
/// with FORCE_STATIC_GIFSKI, and older Makevars.win), V8's static libv8,
/// autobrew.
pub const prebuilt = [_][]const u8{
    "https://github.com/r-windows/bundles/releases/download/",
    "https://github.com/rwinlib/",
    "https://github.com/jeroen/build-v8-static/",
    "https://autobrew.github.io/",
};

/// The lines of Makevars.site for `bundles`, after its CARGO_LINKER line.
pub fn windowsSite(a: mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("## r-zig: packages that download a prebuilt Windows bundle (tools/winlibs.R) take zig-* libraries (zigbuild/tools/downloads.zig).\n");
    for (bundles) |x| {
        try w.print(
            \\ifeq ($(R_PACKAGE_NAME),{[p]s})
            \\ifdef RWINLIB
            \\$(RWINLIB):
            \\{[tab]s}@pkg-config --exists {[m]s} || {{ echo "r-zig: {[p]s} links {[m]s}, which {[z]s} provides and this R does not find (pkg-config {[m]s}): add {[z]s} to R's env, or name an env that has it in R_ZIG_EXTRA_ENV; r-zig does not download prebuilt libraries" >&2; exit 1; }}
            \\{[tab]s}@mkdir -p $@
            \\endif
            \\PKG_CPPFLAGS += $(shell pkg-config --cflags {[m]s})
            \\PKG_LIBS = $(shell pkg-config --static --libs {[m]s}) {[s]s}
            \\endif
            \\
        , .{ .p = x.package, .m = x.modules, .z = x.zig, .s = x.system_libs, .tab = "\t" });
    }
    for (programs) |x| {
        try w.print(
            \\ifeq ($(R_PACKAGE_NAME),{[p]s})
            \\{[t]s}:
            \\{[tab]s}@z=$$(command -v {[g]s}) && cp "$$z" $@ || {{ echo "r-zig: {[p]s} wants a prebuilt {[t]s}; r-zig gives it the build tools' {[g]s} (R_HOME/bin/toolchain/usr/bin), which this R does not find; r-zig does not download prebuilt programs" >&2; exit 1; }}
            \\endif
            \\
        , .{ .p = x.package, .t = x.target, .g = x.program, .tab = "\t" });
    }
    return out.toOwnedSlice();
}

/// etc/r-zig-packages.tsv for `os`: package, name, value; tab-separated,
/// one row a line.
pub fn packagesTsv(a: mem.Allocator, os: Os) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    for (vars) |v| {
        if (mem.indexOfScalar(Os, v.oses, os) == null) continue;
        try out.writer.print("{s}\t{s}\t{s}\n", .{ v.package, v.name, v.value });
    }
    return out.toOwnedSlice();
}

/// etc/r-zig-downloads.txt: a comment, then one URL prefix a line.
pub fn downloadsTxt(a: mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    try out.writer.writeAll("# r-zig: download.file() refuses these during R CMD INSTALL (zigbuild/tools/downloads.zig); R_ZIG_ALLOW_DOWNLOADS=1 allows them\n");
    for (prebuilt) |p| try out.writer.print("{s}\n", .{p});
    return out.toOwnedSlice();
}

const testing = std.testing;

test "Makevars.site: one guarded block per bundle package, the recipe that replaces winlibs.R, flags from pkg-config" {
    const s = try windowsSite(testing.allocator);
    defer testing.allocator.free(s);
    for (bundles) |x| {
        const head = try std.fmt.allocPrint(testing.allocator, "ifeq ($(R_PACKAGE_NAME),{s})\n", .{x.package});
        defer testing.allocator.free(head);
        try testing.expectEqual(@as(usize, 1), mem.count(u8, s, head));
    }
    try testing.expectEqual(bundles.len, mem.count(u8, s, "ifdef RWINLIB\n$(RWINLIB):\n\t@pkg-config --exists "));
    try testing.expectEqual(bundles.len, mem.count(u8, s, "\t@mkdir -p $@\nendif\n"));
    // $(shell) only in recursive assignments (rzig's R CMD config expands
    // no assignment it is not asked for, and no recipe)
    var lines = mem.splitScalar(u8, s, '\n');
    while (lines.next()) |line| if (mem.indexOf(u8, line, "$(shell") != null)
        try testing.expect(mem.startsWith(u8, line, "PKG_CPPFLAGS += ") or mem.startsWith(u8, line, "PKG_LIBS = "));
    // every ifeq closed, and nothing assigns RWINLIB itself
    try testing.expectEqual(mem.count(u8, s, "ifeq ") + mem.count(u8, s, "ifdef "), mem.count(u8, s, "endif\n"));
    try testing.expect(mem.indexOf(u8, s, "RWINLIB =") == null);
    try testing.expect(mem.indexOf(u8, s, "PKG_LIBS = $(shell pkg-config --static --libs libcurl) -lwinhttp") != null);
    try testing.expect(mem.indexOf(u8, s, "add zig-libgit2 to R's env") != null);
    try testing.expect(mem.indexOf(u8, s, "$(error") == null);
    // zip: its tools/zip.exe target copies the build tools' zip
    try testing.expect(mem.indexOf(u8, s, "ifeq ($(R_PACKAGE_NAME),zip)\ntools/zip.exe:\n\t@z=$$(command -v zip) && cp \"$$z\" $@ || ") != null);
}

test "r-zig-packages.tsv: rows for the OS only, three fields" {
    const l = try packagesTsv(testing.allocator, .linux);
    defer testing.allocator.free(l);
    try testing.expect(mem.indexOf(u8, l, "arrow\tLIBARROW_BINARY\tfalse\n") != null);
    try testing.expect(mem.indexOf(u8, l, "V8\tINCLUDE_DIR\t@zig_libs@/include\n") != null);
    var it = mem.splitScalar(u8, mem.trimEnd(u8, l, "\n"), '\n');
    while (it.next()) |row| try testing.expectEqual(@as(usize, 2), mem.count(u8, row, "\t"));
    const w = try packagesTsv(testing.allocator, .windows);
    defer testing.allocator.free(w);
    try testing.expectEqualStrings("", w);
}

test "r-zig-downloads.txt: the prefixes after one comment line" {
    const d = try downloadsTxt(testing.allocator);
    defer testing.allocator.free(d);
    try testing.expect(mem.startsWith(u8, d, "# r-zig:"));
    try testing.expect(mem.indexOf(u8, d, "\nhttps://github.com/r-windows/bundles/releases/download/\n") != null);
    for (prebuilt) |p| try testing.expect(mem.endsWith(u8, p, "/"));
}
