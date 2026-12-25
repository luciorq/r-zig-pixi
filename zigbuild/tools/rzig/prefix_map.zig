//! Prefix maps for package compiles (register M-8 a, ZT-114): the
//! directories of the build machine that a C or C++ compile can record
//! (__FILE__ in an assert, the debug info's file names and compilation
//! directory with -g) become stable names, so a package's objects carry
//! no build path. The names are the ones R's own build uses (build.zig's
//! filePathFlags):
//!   R's environment, R_ZIG_EXTRA_ENV's,
//!   a conda build's host prefix ($PREFIX)    -> conda-env/
//!   R_ZIG_TOOLCHAIN_ENV's, a conda build's
//!   build prefix ($BUILD_PREFIX)             -> build-env/
//!   the lib dir of the zig rzig runs         -> zig-lib/
//!   rzig's zig cache (zig_cache.zig)         -> zig-cache/
//!   the package's source directory           -> ""  (src/init.c)
//! build-env/ is the one name R's build has no use for: its zig lives in
//! the build prefix, mapped as zig-lib/.
//!
//! The package's directory is the nearest directory with a DESCRIPTION
//! file at or above the working directory, when R_PACKAGE_NAME is set:
//! R CMD INSTALL sets it for make, and rzig build for its compiles (both
//! compile in the package's src/; a bundled library's cmake build in a
//! directory below it). It catches a source named by its absolute path
//! (nloptr's bundled nlopt: `DIRECT assertion failure at
//! /tmp/<build>/nloptr/src/nlopt-src/...`, feat-just-works F70 (4)). The
//! compilation directory, src/ then, becomes "src". PREFIX and
//! BUILD_PREFIX count only with CONDA_BUILD set (rattler-build and
//! conda-build set it), as PREFIX is a common variable outside them.
//!
//! The maps are compile flags that rzig adds to zig's words, not the
//! package's CFLAGS, so a package that records its compiler and flags
//! (data.table's `cc` file) records none of them (register D-9,
//! LZ-13). Each directory is mapped as given and as it resolves, the
//! working directory also as $PWD spells it. clang's -ffile-prefix-map
//! is both -fmacro-prefix-map and -fdebug-prefix-map; it rewrites a path
//! that starts with OLD. clang tries the macro map's entries longest
//! first and the debug map's last flag first, so the flags go in order of
//! length, and the longest OLD a path starts with wins in both: zig's lib
//! dir inside a conda env is zig-lib/. The separator after OLD keeps
//! /x/env from matching /x/env2; on a Windows host clang matches either
//! separator and any case. Before the caller's words: a package's own map
//! of the same directory comes later and wins.
//!
//! flang has no such flag (feat-just-works F64 (6)): zig-fc's compiles
//! get none, as `compiles` sees no C or C++ source there.
//!
//! linux links: a run path into the package's directory (`runPaths`)
//! becomes $ORIGIN and the way from the output's directory to it. cmake
//! writes its build tree as a run path into the libraries it links
//! (RcppParallel's bundled libtbbmalloc_proxy.so.2:
//! <package>/src/tbb/build-tbb/clang_..._relwithdebinfo, omega
//! 2026-12-25), so the library named its build path. The relative form
//! finds the same directory while the library stays where it was linked,
//! and its own directory once installed beside the others.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const environment = @import("environment.zig");
const windows = @import("windows.zig");
const zig_cache = @import("zig_cache.zig");
const Args = cmdline.Args;

pub const env_name = "conda-env/";
pub const build_env_name = "build-env/";
pub const zig_lib_name = "zig-lib/";
pub const zig_cache_name = "zig-cache/";
pub const source_name = "";

pub const Map = struct {
    /// A directory, with a `/` at its end.
    old: []const u8,
    new: []const u8,

    fn shorter(_: void, x: Map, y: Map) bool {
        return x.old.len < y.old.len;
    }
};

/// The flags for `args`, the caller's words: one -ffile-prefix-map per
/// map when they compile C or C++ (`compiles`), none otherwise (a link,
/// a Fortran compile, a version query).
pub fn flags(ctx: *Ctx, args: Args) !Args {
    if (!compiles(args)) return &.{};
    const cwd = Io.Dir.cwd().realPathFileAlloc(ctx.io, ".", ctx.arena) catch null;
    return render(ctx, try maps(ctx, cwd));
}

/// The words compile a C-family source: an input with such an extension
/// (cmdline.isSource, without Fortran's and without assembler or LLVM IR
/// that is not preprocessed), or any input or `-` under a -x that is not
/// Fortran.
pub fn compiles(args: Args) bool {
    for (args, 0..) |x, i| {
        if (mem.eql(u8, x, "-")) {
            if (cmdline.xLang(args, i)) |l| if (!cmdline.isFortranLang(l)) return true;
        }
    }
    var it = cmdline.inputs(args);
    while (it.next()) |i| {
        if (cmdline.xLang(args, i)) |l| {
            if (!cmdline.isFortranLang(l)) return true;
            continue;
        }
        const x = args[i];
        if (!cmdline.isSource(x) or cmdline.isFortran(x)) continue;
        const ext = x[mem.findScalarLast(u8, x, '.').? + 1 ..];
        if (not_c.has(ext)) continue;
        return true;
    }
    return false;
}

/// linux links under R CMD INSTALL or rzig build (R_PACKAGE_NAME set):
/// each directory of a -Wl,-rpath list that is the package's directory
/// or below it, as $ORIGIN[/<way from the output's directory>]. Other
/// directories, other words and other OSes as they are.
pub fn runPaths(ctx: *Ctx, args: Args) !Args {
    if (ctx.target.os != .linux or ctx.getenv("R_PACKAGE_NAME") == null or cmdline.compileOnly(args)) return args;
    for (args) |x| {
        if (rpathList(x) != null) break;
    } else return args;
    const real = Io.Dir.cwd().realPathFileAlloc(ctx.io, ".", ctx.arena) catch return args;
    return runPathsIn(ctx, args, real);
}

/// runPaths with `wd`, the working directory's real path.
fn runPathsIn(ctx: *Ctx, args: Args, wd: []const u8) !Args {
    const root = packageDir(ctx, wd) orelse return args;
    const out_dir = try outputDir(ctx, args, wd);
    const out = try ctx.arena.dupe([]const u8, args);
    for (out) |*x| {
        const at = rpathList(x.*) orelse continue;
        var list: std.ArrayList(u8) = .empty;
        var it = mem.splitScalar(u8, x.*[at..], ':');
        var first = true;
        while (it.next()) |d| {
            if (!first) try list.append(ctx.arena, ':');
            first = false;
            try list.appendSlice(ctx.arena, (try originPath(ctx, d, root, out_dir)) orelse d);
        }
        x.* = try ctx.fmt("{s}{s}", .{ x.*[0..at], list.items });
    }
    return out;
}

/// Where a -Wl,-rpath word's list starts (-Wl,-rpath,<list>,
/// -Wl,-rpath=<list>, the same with --rpath); null for any other word and
/// for one with more linker words after a comma.
fn rpathList(x: []const u8) ?usize {
    for ([_][]const u8{ "-Wl,-rpath,", "-Wl,-rpath=", "-Wl,--rpath,", "-Wl,--rpath=" }) |p| {
        if (!mem.startsWith(u8, x, p)) continue;
        if (mem.findScalar(u8, x[p.len..], ',') != null) return null;
        return p.len;
    }
    return null;
}

/// The real directory the link writes its output to: -o's, else the
/// working directory's (a.out).
fn outputDir(ctx: *Ctx, args: Args, wd: []const u8) ![]const u8 {
    const i = cmdline.outputIndex(args) orelse return wd;
    if (i + 1 >= args.len) return wd;
    const o = args[i + 1];
    const slash = mem.findScalarLast(u8, o, '/') orelse return wd;
    const dir = if (slash == 0) "/" else o[0..slash];
    const abs = if (dir[0] == '/') dir else try ctx.fmt("{s}/{s}", .{ wd, dir });
    return Io.Dir.cwd().realPathFileAlloc(ctx.io, abs, ctx.arena) catch abs;
}

/// `dir` (as it resolves, when it exists) as $ORIGIN's way to it from
/// `out_dir`, when it is `root` or below it; null otherwise.
fn originPath(ctx: *Ctx, dir: []const u8, root: []const u8, out_dir: []const u8) !?[]const u8 {
    if (dir.len == 0 or dir[0] != '/') return null;
    const real = Io.Dir.cwd().realPathFileAlloc(ctx.io, dir, ctx.arena) catch dir;
    const d = mem.trimEnd(u8, real, "/");
    if (!mem.startsWith(u8, d, root) or (d.len > root.len and d[root.len] != '/')) return null;
    const way = try relative(ctx, mem.trimEnd(u8, out_dir, "/"), d);
    return if (way.len == 0) "$ORIGIN" else try ctx.fmt("$ORIGIN/{s}", .{way});
}

/// The way from the absolute directory `from` to the absolute directory
/// `to`: `..` for each name of `from` below the two's common directory,
/// then `to`'s names below it; "" for the same directory.
fn relative(ctx: *Ctx, from: []const u8, to: []const u8) ![]const u8 {
    var f = mem.tokenizeScalar(u8, from, '/');
    var t = mem.tokenizeScalar(u8, to, '/');
    var parts: std.ArrayList([]const u8) = .empty;
    while (true) {
        const a = f.peek();
        const b = t.peek();
        if (a == null or b == null or !mem.eql(u8, a.?, b.?)) break;
        _ = f.next();
        _ = t.next();
    }
    while (f.next()) |_| try parts.append(ctx.arena, "..");
    while (t.next()) |n| try parts.append(ctx.arena, n);
    return mem.join(ctx.arena, "/", parts.items);
}

/// isSource's extensions that clang does not preprocess.
const not_c = std.StaticStringMap(void).initComptime(.{ .{"s"}, .{"ll"}, .{"bc"} });

/// The maps, shortest OLD first; `cwd` is the working directory's real
/// path (null: no package directory).
pub fn maps(ctx: *Ctx, cwd: ?[]const u8) ![]const Map {
    var list: std.ArrayList(Map) = .empty;
    if (try environment.own(ctx)) |e| try add(ctx, &list, envRoot(ctx, e.dir), env_name);
    if (try environment.extra(ctx)) |e| try add(ctx, &list, envRoot(ctx, e.dir), env_name);
    if (try environment.toolchainEnv(ctx)) |e| try add(ctx, &list, envRoot(ctx, e.dir), build_env_name);
    if (ctx.getenv("CONDA_BUILD") != null) {
        if (ctx.getenv("PREFIX")) |p| try add(ctx, &list, p, env_name);
        if (ctx.getenv("BUILD_PREFIX")) |p| try add(ctx, &list, p, build_env_name);
    }
    if (try windows.zigLibDir(ctx)) |d| try add(ctx, &list, d, zig_lib_name);
    if (try zig_cache.dir(ctx)) |d| try add(ctx, &list, d, zig_cache_name);
    if (ctx.getenv("R_PACKAGE_NAME") != null) if (cwd) |c| {
        const wd = try slashes(ctx, c);
        if (packageDir(ctx, wd)) |root| {
            try add(ctx, &list, root, source_name);
            // the same directory as $PWD spells it (a symlink on the way:
            // macOS's /tmp, /var), when it names the working directory
            if (ctx.getenv("PWD")) |pwd| if (try logical(ctx, try slashes(ctx, pwd), wd, root)) |l| {
                try add(ctx, &list, l, source_name);
            };
        }
    };
    std.mem.sort(Map, list.items, {}, Map.shorter);
    return list.items;
}

/// -ffile-prefix-map=OLD=NEW for each map, in order.
pub fn render(ctx: *const Ctx, ms: []const Map) !Args {
    const out = try ctx.arena.alloc([]const u8, ms.len);
    for (ms, out) |m, *o| o.* = try ctx.fmt("-ffile-prefix-map={s}={s}", .{ m.old, m.new });
    return out;
}

/// An environment's root: its directory, without Windows' /Library
/// (environment.Env).
fn envRoot(ctx: *const Ctx, dir: []const u8) []const u8 {
    if (ctx.host == .windows and std.ascii.endsWithIgnoreCase(dir, "/Library")) return dir[0 .. dir.len - "/Library".len];
    return dir;
}

/// `dir` as given and as it resolves, once each, with a `/` at the end;
/// none for an empty or relative-to-itself spelling.
fn add(ctx: *Ctx, list: *std.ArrayList(Map), dir: []const u8, new: []const u8) !void {
    const real = Io.Dir.cwd().realPathFileAlloc(ctx.io, dir, ctx.arena) catch dir;
    for ([_][]const u8{ dir, real }) |form| {
        const trimmed = mem.trimEnd(u8, try slashes(ctx, form), "/");
        if (trimmed.len == 0 or mem.eql(u8, trimmed, ".")) continue;
        const old = try ctx.fmt("{s}/", .{trimmed});
        for (list.items) |m| {
            if (mem.eql(u8, m.old, old)) break;
        } else try list.append(ctx.arena, .{ .old = old, .new = new });
    }
}

/// `/` for a Windows host's `\` (rzig's paths, environment.zig).
fn slashes(ctx: *const Ctx, p: []const u8) ![]const u8 {
    if (builtin.os.tag != .windows) return p;
    return mem.replaceOwned(u8, ctx.arena, p, "\\", "/");
}

/// The nearest directory with a DESCRIPTION file at or above `wd`, an
/// absolute path with `/` separators; null at the root without one.
fn packageDir(ctx: *const Ctx, wd: []const u8) ?[]const u8 {
    var d = mem.trimEnd(u8, wd, "/");
    while (d.len > 0) {
        const desc = ctx.fmt("{s}/DESCRIPTION", .{d}) catch return null;
        if (ctx.isFile(desc)) return d;
        const i = mem.findScalarLast(u8, d, '/') orelse return null;
        d = d[0..i];
    }
    return null;
}

/// `root`, a directory at or above the real working directory `wd`, as
/// $PWD spells it: $PWD with as many directories taken off its end as
/// `wd` has below `root`. null when $PWD is not the working directory,
/// or already the same spelling.
fn logical(ctx: *Ctx, pwd: []const u8, wd: []const u8, root: []const u8) !?[]const u8 {
    const p = mem.trimEnd(u8, pwd, "/");
    if (mem.eql(u8, p, mem.trimEnd(u8, wd, "/"))) return null;
    const real = Io.Dir.cwd().realPathFileAlloc(ctx.io, p, ctx.arena) catch return null;
    if (!mem.eql(u8, mem.trimEnd(u8, try slashes(ctx, real), "/"), mem.trimEnd(u8, wd, "/"))) return null;
    const below = mem.count(u8, mem.trimEnd(u8, wd, "/")[root.len..], "/");
    var l = p;
    for (0..below) |_| l = l[0 .. mem.findScalarLast(u8, l, '/') orelse return null];
    return l;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");
const expectArgs = testutil.expectArgs;

test "compiles: C and C++ sources, -x, preprocessed assembler; not links, Fortran, plain assembler or a version query" {
    const yes = [_]Args{
        &.{ "-c", "a.c" },
        &.{ "-O2", "-c", "src/b.cpp", "-o", "b.o" },
        &.{ "-E", "conftest.c" },
        &.{ "-o", "conftest", "conftest.c" },
        &.{ "-c", "x.S" },
        &.{ "-x", "c", "-c", "x.in" },
        &.{ "-E", "-x", "c++", "-" },
        &.{ "-c", "m.mm" },
    };
    for (yes) |a| try testing.expect(compiles(a));
    const no = [_]Args{
        &.{ "-shared", "-o", "p.so", "a.o", "b.o" },
        &.{ "-c", "m.f90" },
        &.{ "-c", "x.s" },
        &.{"--version"},
        &.{ "-x", "f95", "-c", "y.in" },
        &.{ "-E", "-" },
        // -o's value is no input
        &.{ "-o", "a.c", "a.o" },
    };
    for (no) |a| try testing.expect(!compiles(a));
}

test "maps: R's environment, zig's lib dir and cache, each with its stable name; shortest first; nothing for a link" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // R's conda env, rzig in its toolchain dir, zig there with lib/zig
    try f.touch("env/conda-meta/history");
    try f.touch("env/lib/R/bin/toolchain/rzig");
    try f.touch("env/lib/zig/std/std.zig");
    try f.touch("env/bin/zig");
    c.self_exe = f.path("env/lib/R/bin/toolchain/rzig");
    c.zig = &.{f.path("env/bin/zig")};
    try f.env.put("ZIG_GLOBAL_CACHE_DIR", f.path("zcache/"));
    // zig's lib dir as windows.zigLibDir names it, and as it resolves
    try expectArgs(&.{
        f.fmt("-ffile-prefix-map={s}/=conda-env/", .{f.path("env")}),
        f.fmt("-ffile-prefix-map={s}/=zig-lib/", .{f.path("env/lib/zig")}),
        // the cache as it is named; it does not exist, so no other form
        f.fmt("-ffile-prefix-map={s}/=zig-cache/", .{f.path("zcache/rzig-j1")}),
        f.fmt("-ffile-prefix-map={s}/=zig-lib/", .{f.path("env/bin/../lib/zig")}),
    }, try render(c, try maps(c, null)));
    try expectArgs(&.{}, try flags(c, &.{ "-shared", "-o", "p.so", "a.o" }));
    try testing.expectEqual(4, (try flags(c, &.{ "-c", "a.c" })).len);
}

test "maps: R_ZIG_EXTRA_ENV and R_ZIG_TOOLCHAIN_ENV; PREFIX and BUILD_PREFIX only in a conda build; one map per directory" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try f.touch("x/include/a.h");
    try f.touch("tcenv/bin/zig");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("x"));
    try f.env.put("R_ZIG_TOOLCHAIN_ENV", f.path("tcenv"));
    try f.env.put("PREFIX", "/usr/local");
    try f.env.put("BUILD_PREFIX", f.path("x"));
    const base: []const Map = &.{
        .{ .old = f.fmt("{s}/", .{f.path("x")}), .new = env_name },
        .{ .old = f.fmt("{s}/", .{f.path("tcenv")}), .new = build_env_name },
    };
    const got = try maps(c, null);
    try testing.expectEqual(base.len, got.len);
    for (base, got) |e, g| {
        try testing.expectEqualStrings(e.old, g.old);
        try testing.expectEqualStrings(e.new, g.new);
    }
    // a conda build: PREFIX (any path) and BUILD_PREFIX, a directory
    // already mapped keeps its first name
    try f.env.put("CONDA_BUILD", "1");
    const cb = try render(c, try maps(c, null));
    try expectArgs(&.{
        "-ffile-prefix-map=/usr/local/=conda-env/",
        f.fmt("-ffile-prefix-map={s}/=conda-env/", .{f.path("x")}),
        f.fmt("-ffile-prefix-map={s}/=build-env/", .{f.path("tcenv")}),
    }, cb);
}

test "maps: the package's directory, the nearest DESCRIPTION above the working directory, with R_PACKAGE_NAME set; $PWD's spelling too" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try f.touch("tmp/pkg/DESCRIPTION");
    try f.touch("tmp/pkg/src/nlopt/build/CMakeCache.txt");
    const wd = f.path("tmp/pkg/src/nlopt/build");
    try testing.expectEqual(0, (try maps(c, wd)).len);
    try f.env.put("R_PACKAGE_NAME", "nloptr");
    try expectArgs(&.{f.fmt("-ffile-prefix-map={s}/=", .{f.path("tmp/pkg")})}, try render(c, try maps(c, wd)));
    // no DESCRIPTION up to the root: nothing
    try f.touch("other/src/a.c");
    try testing.expectEqual(0, (try maps(c, f.path("other/src"))).len);
    if (builtin.os.tag == .windows) return;
    // $PWD through a symlink to tmp: both spellings (the same length:
    // the real one first, as found)
    try f.tmp.dir.symLink(testing.io, "tmp", "lnk", .{ .is_directory = true });
    try f.env.put("PWD", f.path("lnk/pkg/src/nlopt/build"));
    try expectArgs(&.{
        f.fmt("-ffile-prefix-map={s}/=", .{f.path("tmp/pkg")}),
        f.fmt("-ffile-prefix-map={s}/=", .{f.path("lnk/pkg")}),
    }, try render(c, try maps(c, wd)));
    // a $PWD that is another directory adds nothing
    try f.env.put("PWD", f.path("other/src"));
    try testing.expectEqual(1, (try maps(c, wd)).len);
}

test "runPaths: a run path into the package's directory as $ORIGIN's way; others, other OSes and no R_PACKAGE_NAME as they are" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // absolute unix paths
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try f.touch("pkg/DESCRIPTION");
    try f.touch("pkg/src/tbb/build/rel/libtbbmalloc.so.2");
    try f.touch("pkg/src/tbb/build/src/proxy/proxy.o");
    try f.touch("env/lib/libz.so");
    const wd = f.path("pkg/src/tbb/build/src/proxy");
    const rel = f.path("pkg/src/tbb/build/rel");
    const link: Args = &.{ "-shared", "-o", "../../rel/libtbbmalloc_proxy.so.2", "proxy.o", f.fmt("-Wl,-rpath,{s}:", .{rel}), f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")}) };
    // the output's own directory: $ORIGIN; the list's empty entry and the
    // environment's directory kept
    try expectArgs(
        &.{ "-shared", "-o", "../../rel/libtbbmalloc_proxy.so.2", "proxy.o", "-Wl,-rpath,$ORIGIN:", f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")}) },
        try runPathsIn(c, link, wd),
    );
    // another directory of the package, from an output in the working
    // directory; -Wl,-rpath= and a slash at the end
    try expectArgs(
        &.{ "-o", "t", "proxy.o", "-Wl,-rpath=$ORIGIN/../../rel", "-Wl,--rpath,$ORIGIN/../../../../..:/opt/x" },
        try runPathsIn(c, &.{ "-o", "t", "proxy.o", f.fmt("-Wl,-rpath={s}/", .{rel}), f.fmt("-Wl,--rpath,{s}:/opt/x", .{f.path("pkg")}) }, wd),
    );
    // several linker words in one: as it is
    const many: Args = &.{ "-o", "t", f.fmt("-Wl,-rpath,{s},-z,now", .{rel}) };
    try expectArgs(many, try runPathsIn(c, many, wd));
    // outside a package: as it is
    try expectArgs(link, try runPathsIn(c, link, f.path("env/lib")));
    // runPaths: not without R_PACKAGE_NAME, not on a compile, not on macOS
    try expectArgs(link, try runPaths(c, link));
    try f.env.put("R_PACKAGE_NAME", "RcppParallel");
    const compile: Args = &.{ "-c", "a.c", f.fmt("-Wl,-rpath,{s}", .{rel}) };
    try expectArgs(compile, try runPaths(c, compile));
    c.target.os = .macos;
    try expectArgs(link, try runPaths(c, link));
}

test "relative: the way between two absolute directories" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try testing.expectEqualStrings("", try relative(c, "/a/b", "/a/b"));
    try testing.expectEqualStrings("c/d", try relative(c, "/a/b", "/a/b/c/d"));
    try testing.expectEqualStrings("../..", try relative(c, "/a/b/c/d", "/a/b"));
    try testing.expectEqualStrings("../../x/y", try relative(c, "/a/b/c", "/a/x/y"));
    try testing.expectEqualStrings("../bc", try relative(c, "/a/b", "/a/bc"));
}

test "maps: Windows: an environment's root without /Library" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    try f.touch("w/Library/include/a.h");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("w"));
    try expectArgs(&.{f.fmt("-ffile-prefix-map={s}/=conda-env/", .{f.path("w")})}, try render(c, try maps(c, null)));
}
