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
//!     (patch 0029), and so does R CMD's own curl on linux and macOS,
//!     rzig as curl (rzig/curl_applet.zig, ND-D10: the autobrew scripts
//!     and bundles a configure fetches with the shell's curl), unless
//!     R_ZIG_ALLOW_DOWNLOADS is set.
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
    /// the make target whose recipe downloads: the order-only `$(RWINLIB)`
    /// (curl, gert, magick, ssh: it becomes `mkdir -p`), or a phony one
    /// (`winlibs`: redux and tfevents, whose paths are fixed
    /// ../windows/<lib> ones and need no directory)
    target: []const u8 = "$(RWINLIB)",
    /// recipe lines after the module check, for a phony target that also
    /// did other work (tfevents: protoc over its .proto files)
    recipe: []const []const u8 = &.{},
    /// make lines after the recipe (tfevents: `.NOTPARALLEL:`. Its
    /// objects are compiled from sources winlibs generates, which make
    /// cannot see when it looks for their rules under -j: its own
    /// `all: clean winlibs` builds only in order, as Rtools' serial make
    /// does; delta win2025 run b19w2: with prerequisite rules the
    /// objects were never compiled)
    rules: []const []const u8 = &.{},
    /// more flags for PKG_CPPFLAGS (redux includes <hiredis.h>, which
    /// zig-hiredis has in include/hiredis)
    extra_cflags: []const u8 = "",
    /// a variable that only the downloading Makevars defines: when set,
    /// the whole block applies only where it is defined (`ifdef`). gifski:
    /// Makevars.win's RWINLIB. With cargo on PATH its configure.ucrt keeps
    /// Makevars.ucrt, which builds gifski's own Rust code and links it
    /// (`-lmyrustlib`); the block's PKG_LIBS dropped that, and the link
    /// failed on gifski_new (windows-11-arm probe, stress run 53058254078,
    /// build 21).
    only_if: []const u8 = "",
};

/// CRAN's packages as of 2026-12-19 (curl 8.3.0, gert, magick 2.9.1:
/// src/Makevars.ucrt; read in no-downloads PLAN).
pub const bundles = [_]Bundle{
    .{ .package = "curl", .modules = "libcurl", .zig = "zig-libcurl", .system_libs = "-lwinhttp -lgdi32 -lws2_32 -lcrypt32 -lbcrypt -lwldap32" },
    .{ .package = "gert", .modules = "libgit2", .zig = "zig-libgit2", .system_libs = "-lwinhttp -lws2_32 -lcrypt32 -lole32 -lrpcrt4 -lsecur32" },
    .{ .package = "magick", .modules = "Magick++-6.Q16", .zig = "zig-imagemagick", .system_libs = "-lusp10 -liphlpapi -lgdiplus -lgdi32 -lole32 -ldnsapi -lmsimg32 -lws2_32 -luserenv -lbcrypt -lurlmon -lrpcrt4 -lshlwapi -luuid -lntdll" },
    // From the just-works lane's inventory of every compiled CRAN package
    // (2026-12-19, nd93 downloads-inventory.md): Windows packages that
    // always download and whose library zig-* has. ssh 0.9.x; redux and
    // tfevents with a phony `winlibs` target. (RDieHarder is not one: on
    // R >= 4.2 its configure.win runs ./configure, which needs gsl-config,
    // and writes the Makevars.ucrt R reads; its download is never used.)
    // rsvg 2.7: r-windows' librsvg bundle; zig-librsvg (libs D319) is
    // librsvg's Rust code with its C dependencies as zig-* packages
    // (librsvg-2.0.pc); rsvg calls no gdk-pixbuf function.
    .{ .package = "rsvg", .modules = "librsvg-2.0", .zig = "zig-librsvg", .system_libs = "-ldwrite -lusp10 -liphlpapi -lgdiplus -lgdi32 -lole32 -ldnsapi -lws2_32 -luserenv -lrpcrt4 -lbcrypt -lshlwapi -luuid -lmsimg32 -lntdll" },
    .{ .package = "ssh", .modules = "libssh", .zig = "zig-libssh", .system_libs = "-lws2_32 -lgdi32 -lcrypt32 -liphlpapi" },
    .{ .package = "redux", .modules = "hiredis", .zig = "zig-hiredis", .system_libs = "-lws2_32", .target = "winlibs", .extra_cflags = "-I$(shell pkg-config --variable=includedir hiredis)/hiredis" },
    .{ .package = "tfevents", .modules = "protobuf", .zig = "zig-protobuf", .system_libs = "", .target = "winlibs", .recipe = &.{
        "mkdir -p generated",
        "find proto -name '*.proto' -exec protoc -I proto --cpp_out=generated {} \\;",
    }, .rules = &.{".NOTPARALLEL:"} },
    // gifski 1.32: with no cargo on PATH (or FORCE_STATIC_GIFSKI) its
    // configure.ucrt removes Makevars.ucrt, and Makevars.win downloads
    // r-windows' gifski bundle; libs-zig-pixi's zig-libgifski is that
    // static library (gifski.pc from rustc's native-static-libs note).
    .{ .package = "gifski", .modules = "gifski", .zig = "zig-libgifski", .system_libs = "-lws2_32 -ladvapi32 -luserenv -ldbghelp -lbcrypt -lntdll", .target = "winlibs", .only_if = "RWINLIB" },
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
    // the just-works inventory, 2026-12-19: macOS autobrew bundles,
    // TileDB's and Bloomberg's prebuilt libraries, RcppCWB's static glib,
    // and the linux scripts of gert, magick and curl (taken only when
    // pkg-config finds nothing, or for magick when $CXX names clang)
    "https://github.com/autobrew/bundler/releases/download/",
    "https://github.com/TileDB-Inc/TileDB/releases/download/",
    "https://github.com/Rblp/blp/raw/",
    "https://github.com/PolMine/libglib/",
    "https://r-lib.github.io/gert/",
    "https://github.com/ropensci/magick/releases/download/",
    "https://github.com/jeroen/curl/releases/download/",
};

/// The lines of Makevars.site for `bundles`, after its CARGO_LINKER line.
pub fn windowsSite(a: mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("## r-zig: packages that download a prebuilt Windows bundle (tools/winlibs.R) take zig-* libraries (zigbuild/tools/downloads.zig).\n");
    for (bundles) |x| {
        const order_only = mem.eql(u8, x.target, "$(RWINLIB)");
        try w.print("ifeq ($(R_PACKAGE_NAME),{s})\n", .{x.package});
        if (x.only_if.len > 0) try w.print("ifdef {s}\n", .{x.only_if});
        if (order_only) try w.writeAll("ifdef RWINLIB\n");
        try w.print(
            \\{[t]s}:
            \\{[tab]s}@pkg-config --exists {[m]s} || {{ echo "r-zig: {[p]s} links {[m]s}, which {[z]s} provides and this R does not find (pkg-config {[m]s}): add {[z]s} to R's env, or name an env that has it in R_ZIG_EXTRA_ENV; r-zig does not download prebuilt libraries" >&2; exit 1; }}
            \\
        , .{ .t = x.target, .p = x.package, .m = x.modules, .z = x.zig, .tab = "\t" });
        if (order_only) try w.writeAll("\t@mkdir -p $@\nendif\n");
        for (x.recipe) |line| try w.print("\t{s}\n", .{line});
        for (x.rules) |line| try w.print("{s}\n", .{line});
        try w.print("PKG_CPPFLAGS += $(shell pkg-config --cflags {s})", .{x.modules});
        if (x.extra_cflags.len > 0) try w.print(" {s}", .{x.extra_cflags});
        try w.print("\nPKG_LIBS = $(shell pkg-config --static --libs {s})", .{x.modules});
        if (x.system_libs.len > 0) try w.print(" {s}", .{x.system_libs});
        try w.writeAll("\nendif\n");
        if (x.only_if.len > 0) try w.writeAll("endif\n");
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
    try out.writer.writeAll("# r-zig: download.file() and R CMD's curl (linux, macOS) refuse these during R CMD INSTALL (zigbuild/tools/downloads.zig); R_ZIG_ALLOW_DOWNLOADS=1 allows them\n");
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
    var order_only: usize = 0;
    for (bundles) |x| order_only += @intFromBool(mem.eql(u8, x.target, "$(RWINLIB)"));
    try testing.expectEqual(order_only, mem.count(u8, s, "ifdef RWINLIB\n$(RWINLIB):\n\t@pkg-config --exists "));
    try testing.expectEqual(order_only, mem.count(u8, s, "\t@mkdir -p $@\nendif\n"));
    // the phony-target packages: their `winlibs` recipe checks the module and
    // runs their own extra lines; no directory
    try testing.expect(mem.indexOf(u8, s, "ifeq ($(R_PACKAGE_NAME),redux)\nwinlibs:\n\t@pkg-config --exists hiredis || ") != null);
    try testing.expect(mem.indexOf(u8, s, "\tmkdir -p generated\n\tfind proto -name '*.proto' -exec protoc -I proto --cpp_out=generated {} \\;\n") != null);
    try testing.expect(mem.indexOf(u8, s, "--cpp_out=generated {} \\;\n.NOTPARALLEL:\nPKG_CPPFLAGS += $(shell pkg-config --cflags protobuf)\n") != null);
    try testing.expect(mem.indexOf(u8, s, "PKG_CPPFLAGS += $(shell pkg-config --cflags hiredis) -I$(shell pkg-config --variable=includedir hiredis)/hiredis\n") != null);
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
    // gifski: only its Makevars.win (RWINLIB) downloads; with cargo its
    // Makevars.ucrt builds and links its own Rust code, untouched
    try testing.expect(mem.indexOf(u8, s, "ifeq ($(R_PACKAGE_NAME),gifski)\nifdef RWINLIB\nwinlibs:\n\t@pkg-config --exists gifski || ") != null);
    try testing.expect(mem.indexOf(u8, s, "PKG_LIBS = $(shell pkg-config --static --libs gifski) -lws2_32 -ladvapi32 -luserenv -ldbghelp -lbcrypt -lntdll\nendif\nendif\n") != null);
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
