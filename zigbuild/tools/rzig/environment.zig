//! The environments a package compiles against (feat-no-host-paths F3b):
//! the one R is installed in, and at most one more, named on purpose. The
//! one place rzig decides them; compiler.zig turns them into flags, the
//! ones Makeconf's CPPFLAGS and LDFLAGS carried before (both are empty
//! now, in every distribution).
//!
//! 1. R's own. rzig is installed in <root>/lib/R/bin/toolchain
//!    (<root>/Library/lib/R/bin/toolchain on Windows), so its own path,
//!    symlinks resolved (main.zig's selfExe), names the root: a conda env,
//!    the standalone prefix, the wheel's r_zig/R. Anywhere else
//!    (zig-out/bin, a bare copy) rzig has no environment of its own.
//! 2. R_ZIG_EXTRA_ENV, when set: one more environment root, for a
//!    standalone R compiling against an environment of libraries, and for
//!    the dev tree under pixi (pixi.toml sets it to the pixi env). It
//!    counts whether or not rzig found an environment of its own. Made
//!    absolute and resolved to its real path, so that it is dropped when it
//!    names R's own (a symlinked or differently spelled path included). Set
//!    it to an absolute path: a relative one resolves against the
//!    directory each compile runs in (R CMD INSTALL compiles in the
//!    package's src/), not the one it was set in.
//!
//! 3. (Retired in build 14: a Windows on ARM library tree after every
//!    environment. zig-* packages serve those libraries now; b14-rhtslib.)
//!
//! 4. zig-libs, every OS: an environment's (1, 2) static libraries
//!    built with zig (C++ with libc++) by libs-zig-pixi (its zig-* conda
//!    packages: zig-zlib, zig-openssl, zig-gdal, zig-proj, ...), in
//!    <dir>/zig-libs/<triple> (target.zigLibs: x86_64-linux-gnu,
//!    aarch64-linux-gnu, x86_64-macos, aarch64-macos, x86_64-windows-gnu,
//!    aarch64-windows-gnu; libs D181-D190), with include/, lib/ (lib<n>.a
//!    only) and lib/pkgconfig. When that directory exists it counts as one
//!    more environment right before its parent: its headers and archives
//!    come first, so a -lgdal binds the zig-built archive and not
//!    conda-forge's library of the same name (on Windows its MSVC import
//!    library), and gdal.h is the archive's (libs-zig-pixi DESIGN 7, item
//!    1). It also takes the -l of every library it has (-lz, -lssl,
//!    -lexpat, -lsqlite3) for every package of that environment. Never
//!    the OpenMP provider (none ships omp.h). RZIG_TRACE marks it
//!    `(zig-libs)`. On unix since b16 T9 (B16-D49: zig-* first is r-zig's
//!    rule on every OS), as plain -I/-L like the environment's own; not
//!    with R_ZIG_ENV_LIBS on (envlibs.zig), which keeps build 15's
//!    environments.
//!
//! 5. R_ZIG_TOOLCHAIN_ENV, when set (backlog L6; feat-no-host-paths item
//!    4): the root of an environment that holds the toolchain, zig and
//!    flang (with its ld.lld beside it) and on linux libstdc++'s headers
//!    (conda's r-zig-compilers installed there instead of in R's own
//!    environment: one toolchain env shared by several R envs, as Rtools
//!    is installed once). Not one more environment of headers and
//!    libraries for packages: find_zig, flang_rt and libstdcxx look in it
//!    (`toolchainEnv`), list() does not. Resolved as R_ZIG_EXTRA_ENV.
//!
//! 6. The zig-libs cache (goal G36, libs.zig): <cache root>/zig-libs/
//!    <triple> (cache.zig's root, per user), where rzig puts the zig-*
//!    packages it fetched for a package's build, one merged prefix with
//!    the layout of item 4. When that directory exists it counts as one
//!    more zig-libs environment right after R's own zig-libs and before
//!    R's environment, so a bare -lgdal binds its archive before a
//!    shared library of R's environment. Only for an rzig installed in
//!    an R tree (item 1): the one in zig-out that builds R never takes a
//!    user's cache. Never for a cross rzig, not with R_ZIG_ENV_LIBS on.
//!
//! An environment's directory is its root on unix and <root>/Library on
//! Windows (conda-forge's place for everything that is not Python): its
//! include/ and lib/ are what the flags name. It is a conda environment
//! when <root>/conda-meta is a directory, on unix only: links then get an
//! rpath into its lib/, so a library of the env loads in any process that
//! loads the package (glibc applies only the executable's own DT_RPATH to
//! a dlopened library's dependencies). Windows has no rpath.
//!
//! The compilers group's OpenMP files (feat-standalone-toolchain B22, B40)
//! count as one more environment, right after R's own: <rzig dir>/openmp,
//! with include/omp.h (and on Windows lib/libomp.lib). Only when R's own
//! environment has the libomp runtime those files are for
//! (`toolchainOpenmp` below). In a conda env there is no openmp/:
//! conda's llvm-openmp puts omp.h into the environment itself (B41). The
//! wheels have it since build 19 (r-zig-compilers; before, the wheel's R
//! had no OpenMP on macOS and Windows).
//!
//! CONDA_PREFIX is never read, nor PIXI_* or R_HOME, and the current
//! directory names no environment: an activated environment R is not
//! installed in must not change what a package compiles against.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const target = @import("target.zig");
const envlibs = @import("envlibs.zig");
const cache = @import("cache.zig");

pub const Env = struct {
    /// Holds include/ and lib/: the root, or <root>/Library on Windows.
    dir: []const u8,
    /// <root>/conda-meta is a directory (never on Windows): links get an
    /// rpath into <dir>/lib.
    conda: bool,
    /// An environment's <dir>/zig-libs/<triple> (item 4): never the
    /// OpenMP provider, never an rpath.
    zig_libs: bool = false,
    /// A cross rzig's target environment (wave 19 S11-D19): the
    /// R_ZIG_EXTRA_ENV environment, when rzig's target is another OS than
    /// the one it runs on and that environment's conda-meta has a package
    /// of the target's subdir (emscripten-forge's emscripten-wasm32
    /// libraries, rattler-build's host prefix). Its include/ and lib/ are
    /// the target's; never the OpenMP provider, never an rpath (`conda`
    /// false). No new variable (S11-D11).
    target: bool = false,
};

/// Where a native R's rzig is installed, below the environment's
/// directory (the build tools' usr/bin copy is below it: `toolchain`).
const toolchain_dir = "/lib/R/bin/toolchain";
const library = "/Library";

/// The build tools' directory below rzig's (their usr/bin), where Windows
/// has one more copy of rzig, dlltool.exe (`toolchain`).
const usr_bin = "/usr/bin";

/// True when rzig compiles for another OS than the one it runs on: the
/// cross R's rzig (S11-D14).
pub fn isCross(ctx: *const Ctx) bool {
    return ctx.target.os != ctx.host;
}

/// R_HOME below R's environment: lib/R; for a cross rzig,
/// lib/R-<target subdir>, the cross R beside the environment's own R
/// (S11-D21). null for a cross target without a record (wasm64).
pub fn rhome(ctx: *const Ctx) ?[]const u8 {
    if (!isCross(ctx)) return "lib/R";
    return target.crossRhome(ctx.target.os, ctx.target.arch);
}

/// R's own environment, from the directory this binary is installed in:
/// <dir>/<R_HOME>/bin/toolchain (`toolchain`, `rhome`: lib/R, or
/// lib/R-<subdir> for a cross rzig), with <dir> ending in /Library on
/// Windows (compared ignoring case there). null anywhere else.
pub fn own(ctx: *const Ctx) !?Env {
    const bin = toolchain(ctx) orelse return null;
    const home = rhome(ctx) orelse return null;
    const suffix = try ctx.fmt("/{s}/bin/toolchain", .{home});
    if (!endsWith(ctx, bin, suffix)) return null;
    const dir = bin[0 .. bin.len - suffix.len];
    if (ctx.host == .windows) {
        if (!endsWith(ctx, dir, library)) return null;
        return .{ .dir = dir, .conda = false };
    }
    return .{ .dir = dir, .conda = try isConda(ctx, dir) };
}

/// The environment R_ZIG_EXTRA_ENV names (unset or empty: none), at its
/// real path; none, with a warning, when that path does not resolve.
pub fn extra(ctx: *Ctx) !?Env {
    return named(ctx, "R_ZIG_EXTRA_ENV");
}

/// The environment root the variable `name` names, at its real path;
/// none when it is unset or empty, and with a warning when the path does
/// not resolve. The path is resolved once per command for each value
/// (ctx.env_roots), so the warning is printed once: a compile asks for
/// the environments up to four times (compiler.envFlags, libstdcxx,
/// windows.demoteZigLibs, RZIG_TRACE's list; b14-review B7).
fn named(ctx: *Ctx, comptime name: []const u8) !?Env {
    const v = ctx.getenv(name) orelse return null;
    const real = for (ctx.env_roots.items) |r| {
        if (mem.eql(u8, r.name, name) and mem.eql(u8, r.value, v)) break r.root;
    } else blk: {
        const r = try realRoot(ctx, name, v);
        try ctx.env_roots.append(ctx.arena, .{ .name = name, .value = v, .root = r });
        break :blk r;
    };
    const root = real orelse return null;
    if (ctx.host == .windows) return .{ .dir = try ctx.fmt("{s}" ++ library, .{root}), .conda = false };
    return .{ .dir = root, .conda = try isConda(ctx, root) };
}

fn realRoot(ctx: *const Ctx, comptime name: []const u8, v: []const u8) !?[]const u8 {
    var root: []const u8 = Io.Dir.cwd().realPathFileAlloc(ctx.io, v, ctx.arena) catch |err| {
        if (!ctx.quiet) ctx.warn("warning: " ++ name ++ "={s}: {t}; ignored", .{ v, err });
        return null;
    };
    if (builtin.os.tag == .windows) root = try mem.replaceOwned(u8, ctx.arena, root, "\\", "/");
    return root;
}

/// The environment R_ZIG_TOOLCHAIN_ENV names (item 5; unset or empty:
/// none), at its real path; none, with a warning, when that path does not
/// resolve. Its bin/ (Library/bin on Windows) holds zig and flang (for a
/// wasm target Emscripten and the target's flang too: emscripten.zig).
pub fn toolchainEnv(ctx: *Ctx) !?Env {
    return named(ctx, "R_ZIG_TOOLCHAIN_ENV");
}

/// R's own environment (after its zig-libs and the zig-libs cache), the
/// toolchain's OpenMP files, then the extra one (after its zig-libs)
/// unless it is R's own. ctx is mutable for `named`'s memo.
pub fn list(ctx: *Ctx) ![]const Env {
    var out: std.ArrayList(Env) = .empty;
    const o = try own(ctx);
    if (o) |e| {
        if (try zigLibs(ctx, e)) |z| try out.append(ctx.arena, z);
        if (try cacheLibs(ctx)) |c| try out.append(ctx.arena, c);
        try out.append(ctx.arena, e);
    }
    if (try toolchainOpenmp(ctx, o)) |t| try out.append(ctx.arena, t);
    if (try extra(ctx)) |found| {
        var e = found;
        const same = if (o) |oe| (if (ctx.host == .windows) std.ascii.eqlIgnoreCase(oe.dir, e.dir) else mem.eql(u8, oe.dir, e.dir)) else false;
        if (!same and isCross(ctx) and try targetEnv(ctx, e.dir)) e = .{ .dir = e.dir, .conda = false, .target = true };
        if (!same) {
            if (try zigLibs(ctx, e)) |z| try out.append(ctx.arena, z);
            try out.append(ctx.arena, e);
        }
    }
    return out.items;
}

/// Whether the environment at `root` holds packages of rzig's target's
/// conda subdir: a conda-meta record with `"subdir": "<subdir>"` (a
/// noarch package says "noarch"). Read until the first such record.
pub fn targetEnv(ctx: *Ctx, root: []const u8) !bool {
    const subdir = target.subdir(ctx.target.os, ctx.target.arch) orelse return false;
    const meta = try ctx.fmt("{s}/conda-meta", .{root});
    var dir = Io.Dir.cwd().openDir(ctx.io, meta, .{ .iterate = true }) catch return false;
    defer dir.close(ctx.io);
    const want = try ctx.fmt("\"subdir\": \"{s}\"", .{subdir});
    const compact = try ctx.fmt("\"subdir\":\"{s}\"", .{subdir});
    var it = dir.iterate();
    while (it.next(ctx.io) catch null) |entry| {
        if (entry.kind != .file or !mem.endsWith(u8, entry.name, ".json")) continue;
        const text = dir.readFileAlloc(ctx.io, entry.name, ctx.arena, .limited(1 << 22)) catch continue;
        if (mem.indexOf(u8, text, want) != null or mem.indexOf(u8, text, compact) != null) return true;
    }
    return false;
}

/// <parent dir>/zig-libs/<triple> (item 4), when it is a directory and
/// R_ZIG_ENV_LIBS is off (on unix; Windows ignores the switch); null
/// otherwise.
pub fn zigLibs(ctx: *Ctx, parent: Env) !?Env {
    const triple = target.zigLibs(ctx.target.os, ctx.target.arch) orelse return null;
    if (envlibs.on(ctx)) return null;
    const dir = try ctx.fmt("{s}/zig-libs/{s}", .{ parent.dir, triple });
    if (!ctx.isDir(dir)) return null;
    return .{ .dir = dir, .conda = false, .zig_libs = true };
}

/// The zig-libs cache (item 6): <cache root>/zig-libs/<triple>, when it is
/// a directory, rzig compiles for its own platform and R_ZIG_ENV_LIBS is
/// off; null otherwise (no cache home included).
pub fn cacheLibs(ctx: *Ctx) !?Env {
    if (isCross(ctx)) return null;
    const triple = target.zigLibs(ctx.target.os, ctx.target.arch) orelse return null;
    if (envlibs.on(ctx)) return null;
    const root = cache.root(ctx) catch return null;
    const dir = try ctx.fmt("{s}/zig-libs/{s}", .{ root, triple });
    if (!ctx.isDir(dir)) return null;
    return .{ .dir = dir, .conda = false, .zig_libs = true };
}

/// rzig's own directory, where the toolchain's groups are (R_HOME/bin/
/// toolchain when it is installed): zig/, flang/, openmp/. The copy in
/// the build tools' R_HOME/bin/toolchain/usr/bin, Windows' dlltool.exe
/// (the toolchain build's installDlltool: rustc runs a windows-gnu crate's
/// dlltool from PATH, b15-langs Q2 A), is rzig of R_HOME/bin/toolchain too, so it finds
/// the same zig and environment. null when the OS would not say where
/// rzig is.
pub fn toolchain(ctx: *const Ctx) ?[]const u8 {
    const exe = ctx.self_exe orelse return null;
    const dir = exe[0 .. mem.findScalarLast(u8, exe, '/') orelse return null];
    if (endsWith(ctx, dir, toolchain_dir ++ usr_bin)) return dir[0 .. dir.len - usr_bin.len];
    return dir;
}

/// <rzig dir>/openmp, when that directory exists and R has the libomp
/// runtime its files are for (B40): in R's own environment `base`,
/// <dir>/lib/libomp.so or .dylib; on Windows R_HOME/bin$(R_ARCH)/
/// libomp.dll, beside R.dll (bin/x64 on x86_64, bin on aarch64:
/// target.rArch), with R_HOME two directories above rzig's. Windows asks
/// R_HOME and not `base`, because the wheel there has no Library
/// directory above lib/R (r_zig/R/lib/R), so no environment of R's own,
/// and since build 19 its R has OpenMP too (runtime-capabilities RC-I20).
/// An R without libomp gets no header: a flagless omp.h probe then finds
/// none, as its Makeconf's empty SHLIB_OPENMP_* says, instead of a header
/// whose -lomp link would fail.
fn toolchainOpenmp(ctx: *const Ctx, base: ?Env) !?Env {
    // a cross rzig compiles for another target: the host R's libomp is
    // not that target's (wave 19 stage 11)
    if (isCross(ctx)) return null;
    const tc = toolchain(ctx) orelse return null;
    const dir = try ctx.fmt("{s}/openmp", .{tc});
    if (!ctx.isDir(dir)) return null;
    const found: Env = .{ .dir = dir, .conda = false };
    if (ctx.target.os == .windows) {
        const below_rhome = "/bin/toolchain";
        if (!endsWith(ctx, tc, below_rhome)) return null;
        const home = tc[0 .. tc.len - below_rhome.len];
        const dll = try ctx.fmt("{s}/bin{s}/libomp.dll", .{ home, target.rArch(ctx.target.os, ctx.target.arch) });
        return if (ctx.isFile(dll)) found else null;
    }
    const b = base orelse return null;
    for ([_][]const u8{ "lib/libomp.so", "lib/libomp.dylib" }) |r| {
        if (ctx.isFile(try ctx.fmt("{s}/{s}", .{ b.dir, r }))) return found;
    }
    return null;
}

/// The environment whose llvm-openmp a -fopenmp link uses: the first with
/// include/omp.h (R's conda env with llvm-openmp, the toolchain's openmp/,
/// R_ZIG_EXTRA_ENV's). A standalone base has no omp.h of its own since
/// phase 3: the compilers group's openmp/ holds it. Never zig-libs.
pub fn openmp(ctx: *const Ctx, envs: []const Env) !?Env {
    for (envs) |e| {
        if (e.zig_libs) continue;
        if (ctx.isFile(try ctx.fmt("{s}/include/omp.h", .{e.dir}))) return e;
    }
    return null;
}

fn isConda(ctx: *const Ctx, root: []const u8) !bool {
    if (ctx.host == .windows) return false;
    return ctx.isDir(try ctx.fmt("{s}/conda-meta", .{root}));
}

fn endsWith(ctx: *const Ctx, s: []const u8, suffix: []const u8) bool {
    return if (ctx.host == .windows) std.ascii.endsWithIgnoreCase(s, suffix) else mem.endsWith(u8, s, suffix);
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

/// A decoy every test sets: a conda env with OpenMP, as an activated env
/// R is not installed in looks. Nothing may come from it.
fn decoy(f: *testutil.Fixture) !void {
    try f.tmp.dir.createDirPath(testing.io, "decoy/conda-meta");
    try f.touch("decoy/include/omp.h");
    try f.touch("decoy/lib/libomp.so");
    try f.touch("decoy/Library/include/omp.h");
    try f.touch("decoy/Library/lib/libomp.lib");
    try f.env.put("CONDA_PREFIX", f.path("decoy"));
}

fn expectEnvs(f: *testutil.Fixture, expected: []const Env) !void {
    const got = try list(&f.ctx);
    errdefer for (got) |e| std.debug.print("got: {s} conda={}\n", .{ e.dir, e.conda });
    try testing.expectEqual(expected.len, got.len);
    for (expected, got) |e, g| {
        try testing.expectEqualStrings(e.dir, g.dir);
        try testing.expectEqual(e.conda, g.conda);
        try testing.expect(mem.find(u8, g.dir, "decoy") == null);
    }
}

test "own: <dir>/lib/R/bin/toolchain, else none; never CONDA_PREFIX" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-cc");
    try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    // a conda env: conda-meta a directory, not a file
    try f.touch("tree/conda-meta");
    try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    f.ctx.self_exe = f.path("env/lib/R/bin/toolchain/zig-cxx");
    try expectEnvs(&f, &.{.{ .dir = f.path("env"), .conda = true }});
    // anywhere else: nothing, the decoy included
    for ([_][]const u8{ "/x/zig-out/bin/rzig", "/x/lib/R/bin/zig-cc", "/x/xlib/R/bin/toolchain/zig-cc", "zig-cc" }) |p| {
        f.ctx.self_exe = p;
        try expectEnvs(&f, &.{});
    }
    f.ctx.self_exe = null;
    try expectEnvs(&f, &.{});
    try testing.expect(try openmp(&f.ctx, try list(&f.ctx)) == null);
    // R installed at /
    f.ctx.self_exe = "/lib/R/bin/toolchain/zig-cc";
    try expectEnvs(&f, &.{.{ .dir = "", .conda = false }});
}

test "own: a cross rzig's environment is <dir>/lib/R-<target subdir>/bin/toolchain's (S11-D21)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    f.ctx.self_exe = f.path("env/lib/R-emscripten-wasm32/bin/toolchain/zig-cc");
    try testing.expectEqualStrings("lib/R-emscripten-wasm32", rhome(&f.ctx).?);
    const e = (try own(&f.ctx)).?;
    try testing.expectEqualStrings(f.path("env"), e.dir);
    try testing.expect(e.conda);
    // the native R's directory is not a cross rzig's, nor another target's
    for ([_][]const u8{ "env/lib/R/bin/toolchain/zig-cc", "env/lib/R-emscripten-wasm64/bin/toolchain/zig-cc" }) |p| {
        f.ctx.self_exe = f.path(p);
        try testing.expect(try own(&f.ctx) == null);
    }
    // wasm64 has no record: no R_HOME, no environment
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm64 };
    try testing.expect(rhome(&f.ctx) == null);
    try testing.expect(try own(&f.ctx) == null);
    // a native rzig: lib/R
    f.ctx.target = .{ .os = .linux, .arch = .own };
    try testing.expectEqualStrings("lib/R", rhome(&f.ctx).?);
}

test "Windows: <root>/Library, ignoring case; no conda rpath" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    f.ctx.self_exe = "C:/env/Library/lib/R/bin/toolchain/gcc.exe";
    try expectEnvs(&f, &.{.{ .dir = "C:/env/Library", .conda = false }});
    f.ctx.self_exe = "C:/env/library/LIB/r/bin/Toolchain/g++.exe";
    try expectEnvs(&f, &.{.{ .dir = "C:/env/library", .conda = false }});
    f.ctx.self_exe = f.fmt("{s}/Library/lib/R/bin/toolchain/gcc.exe", .{f.path("env")});
    try expectEnvs(&f, &.{.{ .dir = f.fmt("{s}/Library", .{f.path("env")}), .conda = false }});
    // no Library: not an installed tree on Windows
    f.ctx.self_exe = "C:/env/lib/R/bin/toolchain/gcc.exe";
    try expectEnvs(&f, &.{});
}

test "R_ZIG_EXTRA_ENV: resolved, after R's own, dropped when the same" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    try f.tmp.dir.createDirPath(testing.io, "tree/lib/R/bin/toolchain");
    // with no R tree of its own too
    try f.env.put("R_ZIG_EXTRA_ENV", f.fmt("{s}/", .{f.path("env")}));
    try expectEnvs(&f, &.{.{ .dir = f.path("env"), .conda = true }});
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-cc");
    try expectEnvs(&f, &.{ .{ .dir = f.path("tree"), .conda = false }, .{ .dir = f.path("env"), .conda = true } });
    // a symlink or a path with dots names the same place (symlinks need
    // privileges on Windows)
    if (builtin.os.tag != .windows) {
        try f.tmp.dir.symLink(testing.io, f.path("tree"), "link", .{ .is_directory = true });
        try f.env.put("R_ZIG_EXTRA_ENV", f.path("link"));
        try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    }
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("tree/lib/.."));
    try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    // a missing one: ignored, with one warning however often the
    // environments are asked for in a command (b14-review B7)
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("nowhere"));
    try f.env.put("R_ZIG_TOOLCHAIN_ENV", f.path("nowhere2"));
    for (0..4) |_| {
        try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
        try testing.expect(try extra(&f.ctx) == null);
        try testing.expect(try toolchainEnv(&f.ctx) == null);
    }
    try testing.expectEqualStrings(f.fmt(
        \\rzig-test: warning: R_ZIG_EXTRA_ENV={s}: FileNotFound; ignored
        \\rzig-test: warning: R_ZIG_TOOLCHAIN_ENV={s}: FileNotFound; ignored
        \\
    , .{ f.path("nowhere"), f.path("nowhere2") }), f.takeWarnings());
    _ = f.env.swapRemove("R_ZIG_TOOLCHAIN_ENV");
    // the memo is per value: the conda-meta of a resolved path is looked
    // at every time, and a new value is resolved again
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env2"));
    try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    try testing.expect(mem.find(u8, f.takeWarnings(), "R_ZIG_EXTRA_ENV=") != null);
    try f.tmp.dir.createDirPath(testing.io, "env3");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env3"));
    try expectEnvs(&f, &.{ .{ .dir = f.path("tree"), .conda = false }, .{ .dir = f.path("env3"), .conda = false } });
    try f.tmp.dir.createDirPath(testing.io, "env3/conda-meta");
    try expectEnvs(&f, &.{ .{ .dir = f.path("tree"), .conda = false }, .{ .dir = f.path("env3"), .conda = true } });
    try testing.expectEqualStrings("", f.takeWarnings());
    try f.env.put("R_ZIG_EXTRA_ENV", "");
    try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    try testing.expectEqualStrings("", f.takeWarnings());
    // Windows: <root>/Library, no rpath
    f.ctx.native(.windows);
    f.ctx.self_exe = null;
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    try expectEnvs(&f, &.{.{ .dir = f.fmt("{s}/Library", .{f.path("env")}), .conda = false }});
}

test "zig-libs on Windows: <dir>/zig-libs/<triple> before its environment, never OpenMP" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    try f.tmp.dir.createDirPath(testing.io, "decoy/Library/zig-libs/x86_64-windows-gnu/lib");
    try f.tmp.dir.createDirPath(testing.io, "decoy/Library/zig-libs/aarch64-windows-gnu/lib");
    try f.tmp.dir.createDirPath(testing.io, "env/Library/lib/R/bin/toolchain");
    try f.tmp.dir.createDirPath(testing.io, "extra/Library");
    f.ctx.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    const env: Env = .{ .dir = f.path("env/Library"), .conda = false };
    const ext: Env = .{ .dir = f.path("extra/Library"), .conda = false };
    // absent: nothing added
    try expectEnvs(&f, &.{env});
    // a file of that name is no directory
    try f.touch("env/Library/zig-libs/x86_64-windows-gnu");
    f.ctx.target.arch = .x86_64;
    try expectEnvs(&f, &.{env});
    try f.tmp.dir.deleteFile(testing.io, "env/Library/zig-libs/x86_64-windows-gnu");
    // R's own: before it, for this R's arch only
    try f.touch("env/Library/zig-libs/x86_64-windows-gnu/include/omp.h");
    try f.touch("env/Library/zig-libs/x86_64-windows-gnu/lib/libgdal.a");
    const own_x64: Env = .{ .dir = f.path("env/Library/zig-libs/x86_64-windows-gnu"), .conda = false };
    try expectEnvs(&f, &.{ own_x64, env });
    var got = try list(&f.ctx);
    try testing.expect(got[0].zig_libs and !got[1].zig_libs);
    f.ctx.target.arch = .aarch64;
    try expectEnvs(&f, &.{env});
    try f.tmp.dir.createDirPath(testing.io, "env/Library/zig-libs/aarch64-windows-gnu");
    try expectEnvs(&f, &.{ .{ .dir = f.path("env/Library/zig-libs/aarch64-windows-gnu"), .conda = false }, env });
    f.ctx.target.arch = .x86_64;
    // the extra environment's: before it, after R's own and its zig-libs
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("extra"));
    try expectEnvs(&f, &.{ own_x64, env, ext });
    try f.tmp.dir.createDirPath(testing.io, "extra/Library/zig-libs/x86_64-windows-gnu");
    const ext_x64: Env = .{ .dir = f.path("extra/Library/zig-libs/x86_64-windows-gnu"), .conda = false };
    try expectEnvs(&f, &.{ own_x64, env, ext_x64, ext });
    // the extra environment is R's own: its zig-libs once
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    try expectEnvs(&f, &.{ own_x64, env });
    // no R of its own: the extra environment's alone
    f.ctx.self_exe = null;
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("extra"));
    try expectEnvs(&f, &.{ ext_x64, ext });
    // never OpenMP's provider, even with an omp.h: the environment's
    f.ctx.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    got = try list(&f.ctx);
    try testing.expect(try openmp(&f.ctx, got) == null);
    try f.touch("env/Library/include/omp.h");
    try testing.expectEqualStrings(env.dir, (try openmp(&f.ctx, got)).?.dir);
    try testing.expectEqualStrings("", f.takeWarnings());
    // Windows ignores R_ZIG_ENV_LIBS (b16 T9)
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    f.ctx.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    _ = f.env.swapRemove("R_ZIG_EXTRA_ENV");
    try expectEnvs(&f, &.{ own_x64, env });
}

test "zig-libs on unix: libs' triples, before each environment; R_ZIG_ENV_LIBS drops them (b16 T9)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    try f.tmp.dir.createDirPath(testing.io, "decoy/zig-libs/x86_64-linux-gnu/lib");
    try f.tmp.dir.createDirPath(testing.io, "tree/lib/R/bin/toolchain");
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-cc");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    const tree: Env = .{ .dir = f.path("tree"), .conda = false };
    const env: Env = .{ .dir = f.path("env"), .conda = true };
    // none installed: build 15's list
    try expectEnvs(&f, &.{ tree, env });
    // zig's -target names (glibc floor, native) and other OSes' are not libs'
    try f.tmp.dir.createDirPath(testing.io, "tree/zig-libs/x86_64-linux-gnu.2.17/lib");
    try f.tmp.dir.createDirPath(testing.io, "tree/zig-libs/aarch64-linux-gnu.2.17/lib");
    try f.tmp.dir.createDirPath(testing.io, "tree/zig-libs/x86_64-windows-gnu/lib");
    try f.tmp.dir.createDirPath(testing.io, "tree/zig-libs/x86_64-native.13.0/lib");
    try expectEnvs(&f, &.{ tree, env });
    for ([_]target.Arch{ .x86_64, .aarch64 }) |a| {
        f.ctx.target.arch = a;
        const triple = target.zigLibs(.linux, a).?;
        try f.tmp.dir.createDirPath(testing.io, f.fmt("tree/zig-libs/{s}/lib", .{triple}));
        try f.tmp.dir.createDirPath(testing.io, f.fmt("env/zig-libs/{s}/include", .{triple}));
        const tz: Env = .{ .dir = f.path(f.fmt("tree/zig-libs/{s}", .{triple})), .conda = false };
        const ez: Env = .{ .dir = f.path(f.fmt("env/zig-libs/{s}", .{triple})), .conda = false };
        try expectEnvs(&f, &.{ tz, tree, ez, env });
        const got = try list(&f.ctx);
        try testing.expect(got[0].zig_libs and !got[1].zig_libs and got[2].zig_libs and !got[3].zig_libs);
        // never conda (no rpath into it), even inside a conda env
        try testing.expect(!got[2].conda);
        // the switch: build 15's list, whatever is installed
        try f.env.put("R_ZIG_ENV_LIBS", "1");
        try expectEnvs(&f, &.{ tree, env });
        _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
        // R_ZIG_SYSTEM_LIBS is gone (ENV-1 E3): zig-libs stay
        try f.env.put("R_ZIG_SYSTEM_LIBS", "1");
        try expectEnvs(&f, &.{ tz, tree, ez, env });
        _ = f.env.swapRemove("R_ZIG_SYSTEM_LIBS");
    }
    f.ctx.target.arch = .x86_64;
    // macOS: <arch>-macos
    f.ctx.native(.macos);
    try expectEnvs(&f, &.{ tree, env });
    try f.tmp.dir.createDirPath(testing.io, "tree/zig-libs/x86_64-macos/lib");
    const mz: Env = .{ .dir = f.path("tree/zig-libs/x86_64-macos"), .conda = false };
    try expectEnvs(&f, &.{ mz, tree, env });
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try expectEnvs(&f, &.{ tree, env });
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
    // the extra environment is R's own: its zig-libs once
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("tree"));
    try expectEnvs(&f, &.{ mz, tree });
    // never the OpenMP provider
    try f.touch("tree/zig-libs/x86_64-macos/include/omp.h");
    try testing.expect(try openmp(&f.ctx, try list(&f.ctx)) == null);
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "the zig-libs cache (G36): after R's own zig-libs, before R's environment; only for an installed rzig; not under R_ZIG_ENV_LIBS, not for a cross rzig" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    f.ctx.target.arch = .x86_64;
    try f.env.put("XDG_CACHE_HOME", f.path("c"));
    try f.tmp.dir.createDirPath(testing.io, "tree/zig-libs/x86_64-linux-gnu");
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-cc");
    // no cache directory yet: as before
    try expectEnvs(&f, &.{ .{ .dir = f.path("tree/zig-libs/x86_64-linux-gnu"), .conda = false }, .{ .dir = f.path("tree"), .conda = false } });
    try f.tmp.dir.createDirPath(testing.io, "c/r-zig/zig-libs/x86_64-linux-gnu");
    try expectEnvs(&f, &.{ .{ .dir = f.path("tree/zig-libs/x86_64-linux-gnu"), .conda = false }, .{ .dir = f.path("c/r-zig/zig-libs/x86_64-linux-gnu"), .conda = false }, .{ .dir = f.path("tree"), .conda = false } });
    try testing.expect((try list(&f.ctx))[1].zig_libs);
    // R's tree without zig-libs (a standalone tree): the cache first
    try f.tmp.dir.deleteTree(testing.io, "tree/zig-libs");
    try expectEnvs(&f, &.{ .{ .dir = f.path("c/r-zig/zig-libs/x86_64-linux-gnu"), .conda = false }, .{ .dir = f.path("tree"), .conda = false } });
    // R_ZIG_ENV_LIBS on: build 15's environments, no zig-libs
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try expectEnvs(&f, &.{.{ .dir = f.path("tree"), .conda = false }});
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
    // no R tree (rzig in zig-out, which builds R): never a user's cache
    f.ctx.self_exe = null;
    try expectEnvs(&f, &.{});
    // a cross rzig (wasm): never
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    try testing.expect(try cacheLibs(&f.ctx) == null);
}

test "zig-libs before the extra environment, on Windows on ARM" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    f.ctx.target.arch = .aarch64;
    try f.tmp.dir.createDirPath(testing.io, "env/Library/lib/R/bin/toolchain");
    try f.tmp.dir.createDirPath(testing.io, "env/Library/zig-libs/aarch64-windows-gnu/lib");
    try f.tmp.dir.createDirPath(testing.io, "extra/Library");
    f.ctx.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("extra"));
    try expectEnvs(&f, &.{
        .{ .dir = f.path("env/Library/zig-libs/aarch64-windows-gnu"), .conda = false },
        .{ .dir = f.path("env/Library"), .conda = false },
        .{ .dir = f.path("extra/Library"), .conda = false },
    });
    const got = try list(&f.ctx);
    try testing.expect(got[0].zig_libs and !got[1].zig_libs and !got[2].zig_libs);
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "OpenMP: the first environment with include/omp.h" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    try f.tmp.dir.createDirPath(testing.io, "tree/lib/R/bin/toolchain");
    try f.tmp.dir.createDirPath(testing.io, "env/include/omp.h"); // a directory is no header
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-cc");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    try testing.expect(try openmp(&f.ctx, try list(&f.ctx)) == null);
    try f.touch("env2/include/omp.h");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env2"));
    try testing.expectEqualStrings(f.path("env2"), (try openmp(&f.ctx, try list(&f.ctx))).?.dir);
    try f.touch("tree/include/omp.h");
    try testing.expectEqualStrings(f.path("tree"), (try openmp(&f.ctx, try list(&f.ctx))).?.dir);
}

test toolchain {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try testing.expect(toolchain(&f.ctx) == null);
    f.ctx.self_exe = "/t/lib/R/bin/toolchain/zig-cc";
    try testing.expectEqualStrings("/t/lib/R/bin/toolchain", toolchain(&f.ctx).?);
    f.ctx.self_exe = "C:/t/Library/lib/R/bin/toolchain/gcc.exe";
    try testing.expectEqualStrings("C:/t/Library/lib/R/bin/toolchain", toolchain(&f.ctx).?);
    f.ctx.self_exe = "/x/zig-out/bin/rzig";
    try testing.expectEqualStrings("/x/zig-out/bin", toolchain(&f.ctx).?);
    f.ctx.self_exe = "zig-cc";
    try testing.expect(toolchain(&f.ctx) == null);
    // the build tools' copy (Windows dlltool.exe): R_HOME/bin/toolchain's,
    // and R's environment as for gcc.exe; another usr/bin is its own
    f.ctx.native(.windows);
    f.ctx.self_exe = "C:/t/Library/lib/R/bin/toolchain/usr/bin/dlltool.exe";
    try testing.expectEqualStrings("C:/t/Library/lib/R/bin/toolchain", toolchain(&f.ctx).?);
    try testing.expectEqualStrings("C:/t/Library", (try own(&f.ctx)).?.dir);
    f.ctx.self_exe = "C:/t/Library/lib/R/bin/toolchain/USR/bin/dlltool.exe";
    try testing.expectEqualStrings("C:/t/Library", (try own(&f.ctx)).?.dir);
    f.ctx.self_exe = "C:/t/Library/usr/bin/dlltool.exe";
    try testing.expectEqualStrings("C:/t/Library/usr/bin", toolchain(&f.ctx).?);
    try testing.expect(try own(&f.ctx) == null);
}

test "the toolchain's openmp/: after R's own environment, only with the base's libomp runtime (B40)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    try f.touch("tree/lib/R/bin/toolchain/openmp/include/omp.h");
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-cc");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    const tree: Env = .{ .dir = f.path("tree"), .conda = false };
    const omp: Env = .{ .dir = f.path("tree/lib/R/bin/toolchain/openmp"), .conda = false };
    const env: Env = .{ .dir = f.path("env"), .conda = true };
    // minimal: no libomp in the base, so openmp/ does not count
    try expectEnvs(&f, &.{ tree, env });
    try testing.expect(try openmp(&f.ctx, try list(&f.ctx)) == null);
    // linux's libomp.so, macOS's libomp.dylib
    for ([_][]const u8{ "tree/lib/libomp.so", "tree/lib/libomp.dylib" }) |rt| {
        try f.touch(rt);
        try expectEnvs(&f, &.{ tree, omp, env });
        try testing.expectEqualStrings(omp.dir, (try openmp(&f.ctx, try list(&f.ctx))).?.dir);
        try f.tmp.dir.deleteFile(testing.io, rt);
    }
    // a libomp elsewhere (the extra environment's, a Windows DLL on unix) is not the base's
    try f.touch("env/lib/libomp.so");
    try f.touch("tree/lib/R/bin/x64/libomp.dll");
    try expectEnvs(&f, &.{ tree, env });
    // no openmp/ directory: nothing, libomp or not
    try f.touch("tree/lib/libomp.so");
    f.ctx.self_exe = f.path("tree2/lib/R/bin/toolchain/zig-cc");
    try f.tmp.dir.createDirPath(testing.io, "tree2/lib/R/bin/toolchain");
    try f.touch("tree2/lib/libomp.so");
    try expectEnvs(&f, &.{ .{ .dir = f.path("tree2"), .conda = false }, env });
    // a bare copy of rzig beside an openmp/: no base, so nothing
    try f.touch("bare/openmp/include/omp.h");
    f.ctx.self_exe = f.path("bare/zig-cc");
    try expectEnvs(&f, &.{env});
}

test "Windows: the toolchain's openmp/ with libomp.dll beside R.dll" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    try f.touch("env/Library/lib/R/bin/toolchain/openmp/include/omp.h");
    try f.touch("env/Library/lib/R/bin/toolchain/openmp/lib/libomp.lib");
    f.ctx.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    const lib: Env = .{ .dir = f.path("env/Library"), .conda = false };
    try expectEnvs(&f, &.{lib});
    // unix's runtime names do not count on Windows
    try f.touch("env/Library/lib/libomp.so");
    try expectEnvs(&f, &.{lib});
    f.ctx.target.arch = .x86_64;
    try f.touch("env/Library/lib/R/bin/x64/libomp.dll");
    try expectEnvs(&f, &.{ lib, .{ .dir = f.path("env/Library/lib/R/bin/toolchain/openmp"), .conda = false } });
    // aarch64: R_HOME/bin/libomp.dll (no sub-architecture); bin/x64's
    // does not count there
    f.ctx.target.arch = .aarch64;
    try expectEnvs(&f, &.{lib});
    try f.touch("env/Library/lib/R/bin/libomp.dll");
    try expectEnvs(&f, &.{ lib, .{ .dir = f.path("env/Library/lib/R/bin/toolchain/openmp"), .conda = false } });
    f.ctx.target.arch = .x86_64;
    try f.tmp.dir.deleteFile(testing.io, "env/Library/lib/R/bin/x64/libomp.dll");
    try expectEnvs(&f, &.{lib});
    // the wheel: r_zig/R/lib/R with no Library above it, so no
    // environment of R's own; the compilers wheel's openmp/ counts all
    // the same once R's libomp.dll is beside R.dll (RC-I20)
    try f.touch("venv/r_zig/R/lib/R/bin/toolchain/openmp/include/omp.h");
    f.ctx.self_exe = f.path("venv/r_zig/R/lib/R/bin/toolchain/gcc.exe");
    try expectEnvs(&f, &[_]Env{});
    try f.touch("venv/r_zig/R/lib/R/bin/x64/libomp.dll");
    try expectEnvs(&f, &.{.{ .dir = f.path("venv/r_zig/R/lib/R/bin/toolchain/openmp"), .conda = false }});
}
