//! busybox-w32 for Windows' build tools (the build-tools group's usr/,
//! r-zig-build-tools, since build 15: b15 decision ND-D1 a; native/ of the
//! opt-in r-zig-native-tools in build 14, .github/devdocs/b14-l4/PLAN.md):
//! built from the release's source (GitHub's archive of its tag:
//! frippery.org's tarball of it refuses GitHub's hosted runners,
//! b14-review D-B1; the trees are the same but .frp_describe) by
//! zigbuild/busybox/build.zig (the toolchain build's r_zig_busybox path
//! dependency), with zig-built GNU make (zigbuild/make/build.zig), zip and
//! pkgconf beside it: the sh, sed, awk, grep and coreutils R's makefiles
//! and packages' configure scripts run, in place of MSYS2's.
//!
//! r-zig's patches to it (`patches`; zigbuild/busybox/patches/, applied by
//! zigbuild/busybox/build.zig) go into usr/LICENSES/busybox-w32/
//! with LICENSE: with the tarball they are the exe's complete source.
//!
//! The tarball: `url` and `sha256` below, which usr/SOURCES records.
//! The standalone build fetches it as build.zig.zon's lazy `busybox`
//! dependency (zig checks its own hash of the tree); the conda build takes
//! it as a source of recipe/recipe.yaml (rattler-build checks the sha256)
//! and passes the unpacked directory as -Dbusybox=<dir>. The `test` step
//! checks that the zon's URL and the recipe's URL and sha256 are these.
const std = @import("std");
const mem = std.mem;

/// busybox-w32's release name (its git tag; frippery.org's .frp_describe); the test
/// checks zigbuild/busybox/build.zig builds the same.
pub const version = "FRP-6354-g5f09fb446";
pub const url = "https://github.com/rmyorston/busybox-w32/archive/refs/tags/" ++ version ++ ".tar.gz";
pub const sha256 = "b076d55e4aca74d57d4e77c2ca77abc94dd4926f424fa752889414e1b68f6ebc";
/// LICENSE is its text (GPL version 2 only, as busybox states).
pub const license = "GPL-2.0-only";
/// busybox-w32's source repository (the tarball is its release tag's).
pub const repository = "https://github.com/rmyorston/busybox-w32";
/// zigbuild/busybox/build.zig's `patches`, the same files in the same
/// order (the test checks): MSYS2-style drive paths (b14-l4 PLAN.md, U5)
/// and the shell's imported values as they are, backslashes kept
/// (b15-native ND-J6 a); GNU long options for the checksum applets
/// (b14-review F-C9); an applet started by its 8.3 short name, as R
/// starts a program (b14-review F-C11); paths past MAX_PATH in their
/// \\?\ form, with or without the system's LongPathsEnabled (b15-native
/// ND-LP1).
pub const patches = [_][]const u8{
    "patches/0001-msys-drive-paths.patch",
    "patches/0002-sum-long-options.patch",
    "patches/0003-short-name-applet.patch",
    "patches/0004-long-paths.patch",
    "patches/0005-uname-mingw64.patch",
};

// The names usr/bin has busybox.exe under are kit.tsv's busybox-w32 row:
// busybox and its copies (b15 decision ND-D6 a) sh and bash, the shell,
// which GNU make runs every recipe line with a metacharacter through
// (SHELL, sh.exe on PATH), autoconf's CONFIG_SHELL and R CMD sh start, and
// which runs its applets in its own process or as its own exe
// (FEATURE_PREFER_APPLETS, FEATURE_SH_STANDALONE in config/<arch>.config),
// so no launcher comes between. Its 8.3 name works too (patch 0003). Until
// ND-D6 every name of `applets` was a copy too (0.74 MB each).

/// The names a program outside busybox's sh starts by name: GNU make on
/// Windows starts a recipe line without a metacharacter itself
/// (CreateProcess, so a real <name>.exe), and R, cmake and configure
/// scripts start a few tools by name. Each is a copy of r-zig's launcher
/// (zigbuild/busybox/applet.zig), as `long_tail`'s are (b15 decision
/// ND-D6 a: one more process start, a few KB in place of 0.74 MB per
/// name). The list: what ran on kappa under MSYS2 in 50 package installs
/// (b13-build F11: basename, cat, cp, cut, echo, rm, sed, touch, tr),
/// phase 7's names (awk, grep, find, xargs, which), the configure-script
/// and makefile commands of R-exts and winshlib.mk (mkdir, mv, ln, chmod,
/// test, expr, ...), and the archive and patch tools configure scripts run
/// (tar, gzip, unzip, patch, diff), and the checksum tools packages'
/// scripts start from R (system2: no sh), as arrow's tools/nixlibs.R
/// checks its libarrow with `sha512sum --status -c` (md5sum, sha1sum,
/// sha256sum, sha512sum; b14-review F-C9). `busybox --install DIR` makes
/// the rest (179 names); `long_tail` below has the ones MSYS2's set had.
/// Each name's CONFIG_ symbol is the name in upper case (the test checks
/// both configurations build it).
pub const applets = [_][]const u8{
    "awk",    "basename", "cat",    "chmod",   "cmp",       "cp",        "cut",    "date",
    "diff",   "dirname",  "echo",   "env",     "expr",      "false",     "find",   "grep",
    "egrep",  "fgrep",    "gunzip", "gzip",    "head",      "install",   "ln",     "ls",
    "md5sum", "mkdir",    "mktemp", "mv",      "od",        "patch",     "printf", "pwd",
    "rm",     "rmdir",    "sed",    "sha1sum", "sha256sum", "sha512sum", "sleep",  "sort",
    "tail",   "tar",      "tee",    "test",    "touch",     "tr",        "true",   "uname",
    "uniq",   "unzip",    "wc",     "which",   "xargs",     "xz",
};

/// The long tail (b15 decision ND-D3 a): the names MSYS2's set had as
/// programs (its 11 m2 packages' usr/bin until build 14, less what no
/// build ran: build 14's m2_exclude) that busybox implements and that are
/// not busybox-w32's (kit.tsv) or in `applets`. Each is a copy of r-zig's launcher
/// (zigbuild/busybox/applet.zig, a few KB), which starts busybox.exe
/// beside it as that applet: a file for make's, R's and cmake's direct
/// starts, at no busybox copy's 0.74 MB. Inside busybox's sh they ran as
/// applets already. MSYS2 names busybox lacks stay absent (arch, csplit,
/// fmt, mkfifo, mknod, nice, nohup, pr, sha224sum, gkill, gzip's z*
/// scripts but zcat; hostname is System32's). Each name is in `config`'s
/// form: the busybox CONFIG_ symbol, where it is not the name in upper
/// case (the test checks both configurations build it).
pub const long_tail = [_]Applet{
    .{ .name = "[", .config = "TEST1" }, .{ .name = "base64" }, .{ .name = "cksum" },      .{ .name = "comm" },
    .{ .name = "dd" },                   .{ .name = "du" },     .{ .name = "expand" },     .{ .name = "fold" },
    .{ .name = "id" },                   .{ .name = "join" },   .{ .name = "link" },       .{ .name = "nl" },
    .{ .name = "nproc" },                .{ .name = "paste" },  .{ .name = "printenv" },   .{ .name = "readlink" },
    .{ .name = "realpath" },             .{ .name = "seq" },    .{ .name = "sha384sum" },  .{ .name = "split" },
    .{ .name = "stat" },                 .{ .name = "sum" },    .{ .name = "tac" },        .{ .name = "timeout" },
    .{ .name = "truncate" },             .{ .name = "tsort" },  .{ .name = "unexpand" },   .{ .name = "unlink" },
    .{ .name = "whoami" },               .{ .name = "yes" },    .{ .name = "uncompress" }, .{ .name = "zcat" },
};

/// A busybox applet by name, and its CONFIG_ symbol where that is not the
/// name in upper case.
pub const Applet = struct {
    name: []const u8,
    config: ?[]const u8 = null,
};

/// r-zig's own programs in usr/bin beside busybox (zigbuild/busybox/:
/// the launcher, applet.zig, and cygpath.zig, b15 decision ND-D5 a), as
/// SOURCES records them: one package, this repository's, MIT
/// (LICENSES/r-zig/LICENSE). `own_version` is theirs: raise it with a
/// change to either (each file line has its sha256 anyway).
pub const own_package = "r-zig";
pub const own_version = "1";
pub const own_license = "MIT";

test "build.zig.zon fetches this url" {
    const zon = @embedFile("build.zig.zon");
    try std.testing.expect(mem.indexOf(u8, zon, ".url = \"" ++ url ++ "\",") != null);
}

test "recipe.yaml's win source is this url and sha256" {
    const recipe_path = @import("paths").recipe;
    const io = std.testing.io;
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, recipe_path, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(yaml);
    const at = mem.indexOf(u8, yaml, "url: " ++ url ++ "\n") orelse return error.RecipeHasNoBusyboxUrl;
    var lines = mem.splitScalar(u8, yaml[at..], '\n');
    _ = lines.next();
    const next = mem.trim(u8, lines.next() orelse "", " \r");
    try std.testing.expectEqualStrings("sha256: " ++ sha256, next);
}

test "zigbuild/busybox builds this release" {
    const io = std.testing.io;
    const src = try std.Io.Dir.cwd().readFileAlloc(io, @import("paths").busybox, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(src);
    try std.testing.expect(mem.indexOf(u8, src, "pub const frp = \"" ++ version ++ "\";") != null);
    const zon = try std.Io.Dir.cwd().readFileAlloc(io, @import("paths").busybox_zon, std.testing.allocator, .limited(1024 * 1024));
    defer std.testing.allocator.free(zon);
    try std.testing.expect(mem.indexOf(u8, zon, ".url = \"" ++ url ++ "\",") != null);
}

test "zigbuild/busybox applies these patches, which exist" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    const src = try std.Io.Dir.cwd().readFileAlloc(io, @import("paths").busybox, a, .limited(1024 * 1024));
    defer a.free(src);
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(a);
    try list.appendSlice(a, "pub const patches = [_][]const u8{\n");
    for (patches) |p| try list.print(a, "    \"{s}\",\n", .{p});
    try list.appendSlice(a, "};\n");
    try std.testing.expect(mem.indexOf(u8, src, list.items) != null);
    const dir = std.fs.path.dirname(@import("paths").busybox).?;
    for (patches) |p| {
        const path = try std.fs.path.join(a, &.{ dir, p });
        defer a.free(path);
        try std.Io.Dir.cwd().access(io, path, .{});
    }
}

/// The names usr/bin has r-zig's launcher under (kit.tsv's applets row,
/// `@busybox.zig`): `applets` and the long tail (no kit row since build 20).
pub fn launcherNames(a: mem.Allocator) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    try names.appendSlice(a, &applets);
    for (long_tail) |l| try names.append(a, l.name);
    return names.toOwnedSlice(a);
}

test "each name once, none of rzig's" {
    const a = std.testing.allocator;
    const kit = @import("kit.zig");
    // every name Windows' usr/bin has but rzig's own (dlltool.exe there
    // is rzig, on purpose): the kit's rows there, the launcher's names
    // expanded
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(a);
    const launcher = try launcherNames(a);
    defer a.free(launcher);
    for (kit.rows) |*r| {
        if (!r.on(.windows) or !mem.eql(u8, r.dir, "usr/bin") or r.source == .rzig) continue;
        try names.appendSlice(a, if (r.busybox_names) launcher else r.names);
    }
    try std.testing.expect(names.items.len > 0);
    for (names.items, 0..) |x, i| for (names.items[i + 1 ..]) |y| {
        if (mem.eql(u8, x, y)) {
            std.debug.print("usr/bin/{s}.exe twice\n", .{x});
            return error.NameTwice;
        }
    };
    // rzig's own names in R_HOME/bin/toolchain (kit.tsv's rzig rows;
    // zigbuild/tools/rzig/main.zig's Tool), which R's Makeconf names by
    // path, and busybox's strings (b13-design L4-F12): never shadowed by
    // a copy here
    for (names.items) |x| {
        try std.testing.expect(!mem.eql(u8, x, "strings"));
        for (kit.rows) |*r| {
            if (r.source != .rzig or !r.on(.windows)) continue;
            for (r.names) |n| try std.testing.expect(!mem.eql(u8, x, n));
        }
    }
}

/// Whether config/<arch>.config builds the applet `sym` (CONFIG_<sym>=y).
fn configured(config: []const u8, sym: []const u8) bool {
    var lines = mem.splitScalar(u8, config, '\n');
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (line.len == "CONFIG_".len + sym.len + 2 and mem.startsWith(u8, line, "CONFIG_") and
            mem.eql(u8, line["CONFIG_".len..][0..sym.len], sym) and mem.endsWith(u8, line, "=y")) return true;
    }
    return false;
}

test "busybox builds each launcher name's applet (applets, the long tail), on both arches" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const dir = std.fs.path.dirname(@import("paths").busybox).?;
    for ([_][]const u8{ "x86_64", "aarch64" }) |arch| {
        const path = try std.fmt.allocPrint(a, "{s}/config/{s}.config", .{ dir, arch });
        defer a.free(path);
        const config = try std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 20));
        defer a.free(config);
        var wanted: std.ArrayList(Applet) = .empty;
        defer wanted.deinit(a);
        for (applets) |n| try wanted.append(a, .{ .name = n });
        try wanted.appendSlice(a, &long_tail);
        for (wanted.items) |w| {
            const sym = w.config orelse try std.ascii.allocUpperString(a, w.name);
            defer if (w.config == null) a.free(sym);
            if (!configured(config, sym)) {
                std.debug.print("config/{s}.config does not build {s} (CONFIG_{s})\n", .{ arch, w.name, sym });
                return error.NotAnApplet;
            }
        }
    }
}

test "kit.tsv's archivers row is the launcher's busybox_tools, and busybox builds each" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const kit = @import("kit.zig");
    const dir = std.fs.path.dirname(@import("paths").busybox).?;
    const path = try std.fmt.allocPrint(a, "{s}/applet.zig", .{dir});
    defer a.free(path);
    const src = try std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 20));
    defer a.free(src);
    const row = for (kit.rows) |*r| {
        if (mem.eql(u8, r.tool, "archivers")) break r;
    } else return error.NoArchiversRow;
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(a);
    try list.appendSlice(a, "pub const busybox_tools = [_][]const u8{ ");
    for (row.names, 0..) |n, i| try list.print(a, "{s}\"{s}\"", .{ if (i == 0) "" else ", ", n });
    try list.appendSlice(a, " };\n");
    try std.testing.expect(mem.indexOf(u8, src, list.items) != null);
    for (row.names) |n| {
        for (applets) |x| {
            if (mem.eql(u8, x, n)) break;
        } else for (long_tail) |l| {
            if (mem.eql(u8, l.name, n)) break;
        } else {
            std.debug.print("busybox.zig builds no {s}, which the archivers row names\n", .{n});
            return error.NotAnApplet;
        }
    }
}

test "recipe-sources/recipe.yaml packages this archive with this sha256, and zig-toolchain.sh unpacks it (b17, B16-D76)" {
    const archive = "busybox-w32-" ++ version ++ ".tar.gz";
    const io = std.testing.io;
    const a = std.testing.allocator;
    const paths = @import("paths");
    const yaml = try std.Io.Dir.cwd().readFileAlloc(io, paths.recipe_sources, a, .limited(1024 * 1024));
    defer a.free(yaml);
    // the source's sha256, then its file_name on the next line
    try std.testing.expect(std.mem.indexOf(u8, yaml, "sha256: " ++ sha256 ++ "\n      file_name: " ++ archive ++ "\n") != null);
    const sh = try std.Io.Dir.cwd().readFileAlloc(io, paths.toolchain_sh, a, .limited(1024 * 1024));
    defer a.free(sh);
    try std.testing.expect(std.mem.indexOf(u8, sh, "busybox:" ++ archive) != null);
}
