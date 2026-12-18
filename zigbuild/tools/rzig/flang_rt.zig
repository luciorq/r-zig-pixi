//! The Fortran runtime. Makeconf's FLIBS says -lflang_rt.runtime
//! (feat-no-host-paths F1.5), and zig-fc's shared links add it
//! (fortran.zig); link the static archive of the flang `flang` finds, the
//! compiler zig-fc runs, wherever its LLVM keeps it (<resource
//! dir>/lib/<triple>/): never a shared runtime, which would need an rpath
//! into the environment at load time (flang-rt-zig >= 9 ships none, but
//! conda-forge's flang-rt and older flang-rt-zig builds have one next to
//! the archive), and not tied to the LLVM major R was built with. Once:
//! R CMD SHLIB repeats $(FLIBS). No flang:
//! nothing this link has was compiled by it, so the flag goes (CRAN's
//! usual `PKG_LIBS = $(LAPACK_LIBS) $(BLAS_LIBS) $(FLIBS)` puts it on C and
//! C++ links too). A flang without the archive: dropped with a warning, so
//! only a Fortran package fails, at its load test.
//!
//! -lgfortran and -lquadmath, as a Makevars written for gcc names them
//! (`PKG_LIBS = -lgfortran -lquadmath`, Rtools' habit on Windows), are this
//! runtime too, on every OS: FC is flang, so the Fortran runtime a link
//! needs is flang's, and gfortran's defines no symbol flang's code calls.
//! The three flags count as one: the first becomes the archive, every
//! other goes. Before (linux-64, 2026-10-08): -lgfortran failed the link
//! ("unable to find dynamic system library 'gfortran'") wherever the
//! environment had no conda-forge libgfortran (all but the openblas
//! flavor's, which build 16 removed: B16-D35), and where it had one zig
//! dropped it as unneeded and the package failed to load ("undefined
//! symbol: _FortranAioBeginExternalListOutput"); -lquadmath linked nothing (libgcc's
//! libquadmath, dropped as unneeded) or, with no environment, failed the
//! link. macOS (osx-arm64, the same day): both failed the link, as neither
//! the environment nor the SDK has either library. Windows looked for a
//! gfortran on PATH and linked Rtools' libgfortran, which has no flang
//! symbol either, and failed the link without one. C that calls
//! libquadmath itself needs GCC's quadmath.h, which zig does not ship and
//! GCC keeps in its own lib/gcc/<triple>/<version>/include, on no
//! environment's include path.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const find_zig = @import("find_zig.zig");
const environment = @import("environment.zig");
const Args = cmdline.Args;

pub const flag = "-lflang_rt.runtime";
const archive = "libflang_rt.runtime.a";

/// The flags that name the runtime: FLIBS's, then gfortran's runtime and
/// its quad-precision library.
const flags = [_][]const u8{ flag, "-lgfortran", "-lquadmath" };

/// `args` with the first of the runtime's flags replaced by the archive
/// (or dropped) and every later one dropped. Unchanged, and flang not
/// asked, when no argument has one of them as a word (the shims' `" $* "`
/// test).
pub fn resolve(ctx: *Ctx, args: Args) !Args {
    for (flags) |f| {
        if (cmdline.anyWord(args, f)) break;
    } else return args;
    var found = try find(ctx);
    var out: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (!isFlag(x)) {
            try out.append(ctx.arena, x);
            continue;
        }
        if (found) |a| try out.append(ctx.arena, a);
        found = null;
    }
    return out.items;
}

fn isFlag(x: []const u8) bool {
    for (flags) |f| if (mem.eql(u8, x, f)) return true;
    return false;
}

/// The flang zig-fc runs, and whose runtime every link resolved here uses,
/// so the compiler and its runtime stay paired (feat-standalone-toolchain
/// B2 a, B34 a), the first that is there: the one in the bin/ of the
/// environment R_ZIG_TOOLCHAIN_ENV names (Library/bin on Windows; backlog
/// L6, find_zig.zig's order); the compilers group's,
/// <rzig dir>/flang/bin/flang (flang.exe); the one in the bin/ of the
/// environment R is installed in (a conda env used without activation);
/// PATH's.
pub fn flang(ctx: *Ctx) !?[]const u8 {
    // a wasm target: flang-zig-wasm32's <triple>-flang (emscripten.zig)
    if (ctx.target.os == .emscripten) return @import("emscripten.zig").flang(ctx);
    if (try environment.toolchainEnv(ctx)) |e| {
        if (try find_zig.inDir(ctx, try ctx.fmt("{s}/bin", .{e.dir}), "flang")) |p| return p;
    }
    if (environment.toolchain(ctx)) |tc| {
        if (try find_zig.inDir(ctx, try ctx.fmt("{s}/flang/bin", .{tc}), "flang")) |p| return p;
    }
    if (try environment.own(ctx)) |e| {
        if (try find_zig.inDir(ctx, try ctx.fmt("{s}/bin", .{e.dir}), "flang")) |p| return p;
    }
    return find_zig.onPath(ctx, "flang");
}

/// <flang -print-resource-dir>/lib/*/libflang_rt.runtime.a, the first in
/// glob order that is a file.
fn find(ctx: *Ctx) !?[]const u8 {
    const fc = (try flang(ctx)) orelse return null;
    const res = ctx.capture(&.{ fc, "-print-resource-dir" });
    if (!res.ok or res.stdout.len == 0) return null;
    // a Windows flang's answer: CRLF and backslashes
    var dir = res.stdout;
    if (mem.endsWith(u8, dir, "\r")) dir = dir[0 .. dir.len - 1];
    dir = try mem.replaceOwned(u8, ctx.arena, dir, "\\", "/");

    for (try globDirs(ctx, try ctx.fmt("{s}/lib", .{dir}))) |sub| {
        const a = try ctx.fmt("{s}/lib/{s}/" ++ archive, .{ dir, sub });
        if (ctx.isFile(a)) return a;
    }
    ctx.warn("warning: no " ++ archive ++ " under {s}/lib/*/; dropping " ++ flag ++ ", -lgfortran and -lquadmath", .{dir});
    return null;
}

/// The directory of flang's intrinsic modules, for zig-fc's
/// `-fintrinsic-modules-path` (fortran.zig): the `.mod` files of
/// ISO_C_BINDING, IEEE_ARITHMETIC, OMP_LIB and the others, and
/// omp_lib.h, which flang-rt installs for each target under
/// `<tree>/lib/clang/<v>/finclude/flang/<t>/`, `<tree>` being the LLVM
/// tree whose `bin/` holds flang. Found from flang's own place, as a
/// string: its real path (symlinks resolved, so a PATH flang linked into
/// an LLVM tree finds that tree; conda's bin/flang -> flang-23 stays in
/// bin/), `\` turned into `/`, less its last two components (the file,
/// then bin/), so the result has no `..` (feat-standalone-toolchain phase
/// 6, Cc3). Then:
/// - `<v>`: the first entry of lib/clang/ in byte order that holds
///   finclude/flang/ (an environment can hold another LLVM's
///   lib/clang/<v> without Fortran modules, Cc8);
/// - `<t>`: the first directory named for the CPU rzig was built for
///   (`x86_64-`; `aarch64-` or `arm64-`, macOS's conda triple being
///   arm64-apple-darwin20.0.0), else the first in byte order: an LLVM
///   with several targets' modules sorts aarch64-* first, and the `.mod`
///   bytes differ per CPU (Cc8, Cg8). flang-rt-zig's trees have one CPU's
///   directories each, so there the rule is byte order, which picks the
///   directory flang-zig's flang.cfg names (x86_64-conda-linux-gnu before
///   the x86_64-unknown-linux-gnu symlink; x86_64-w64-mingw32 before
///   x86_64-w64-windows-gnu): beside a conda env's cfg the flag repeats
///   its path, which flang takes (phase 6's PP probe).
/// null when there is none. No process runs, so a Fortran compile pays
/// three directory reads, not a second flang (`-print-resource-dir`); and
/// no triple or LLVM major is built into rzig, which would tie it to
/// conda's triple names and one LLVM (FLANG_PIXI_HANDOFF.md §1).
pub fn modulesDir(ctx: *Ctx, fc: []const u8) !?[]const u8 {
    const real: []const u8 = Io.Dir.cwd().realPathFileAlloc(ctx.io, fc, ctx.arena) catch fc;
    const path = try mem.replaceOwned(u8, ctx.arena, real, "\\", "/");
    const bin = mem.findScalarLast(u8, path, '/') orelse return null;
    const tree_end = mem.findScalarLast(u8, path[0..bin], '/') orelse return null;
    const clang = try ctx.fmt("{s}/lib/clang", .{path[0..tree_end]});
    const finclude = for (try globDirs(ctx, clang)) |v| {
        const d = try ctx.fmt("{s}/{s}/finclude/flang", .{ clang, v });
        if (ctx.isDir(d)) break d;
    } else return null;
    var first: ?[]const u8 = null;
    for (try globDirs(ctx, finclude)) |t| {
        const d = try ctx.fmt("{s}/{s}", .{ finclude, t });
        if (!ctx.isDir(d)) continue;
        for (cpu_prefixes) |c| if (mem.startsWith(u8, t, c)) return d;
        if (first == null) first = d;
    }
    return first;
}

/// The names a module directory for rzig's own CPU starts with (rzig's
/// arch is R's: Ctx.target's default, target.zig).
const cpu_prefixes: []const []const u8 = switch (@import("builtin").cpu.arch) {
    .x86_64 => &.{"x86_64-"},
    .aarch64 => &.{ "aarch64-", "arm64-" },
    else => &.{},
};

/// What `<dir>/*` expands to, as names: not hidden, in byte order (the
/// shell's under LC_ALL=C; any order picks the same archive when there is
/// one triple directory, as every LLVM layout has).
pub fn globDirs(ctx: *Ctx, dir_path: []const u8) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var dir = Io.Dir.cwd().openDir(ctx.io, dir_path, .{ .iterate = true }) catch return names.items;
    defer dir.close(ctx.io);
    var it = dir.iterate();
    while (it.next(ctx.io) catch null) |entry| {
        if (entry.name.len == 0 or entry.name[0] == '.') continue;
        try names.append(ctx.arena, try ctx.arena.dupe(u8, entry.name));
    }
    mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, a: []const u8, b: []const u8) bool {
            return mem.lessThan(u8, a, b);
        }
    }.lt);
    return names.items;
}

// ---------------------------------------------------------------------------

const builtin = @import("builtin");
const testing = std.testing;
const testutil = @import("testutil.zig");
const expectArgs = testutil.expectArgs;

test "no flang on PATH: every -lflang_rt.runtime dropped; flang never asked without the flag" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try f.env.put("PATH", f.path("nothing"));
    try expectArgs(&.{ "-o", "q.so", "a.o", "-lm" }, try resolve(&f.ctx, &.{ "-o", "q.so", "a.o", "-lflang_rt.runtime", "-lm", "-lflang_rt.runtime" }));
    // the flag inside another argument triggers the lookup but is no flag
    try expectArgs(&.{"-DX=a -lflang_rt.runtime b"}, try resolve(&f.ctx, &.{"-DX=a -lflang_rt.runtime b"}));
    try expectArgs(&.{ "-lflang_rt", "x.o" }, try resolve(&f.ctx, &.{ "-lflang_rt", "x.o" }));
    // gfortran's runtime and libquadmath are this runtime: dropped too
    try expectArgs(&.{ "a.o", "-lm" }, try resolve(&f.ctx, &.{ "a.o", "-lgfortran", "-lm", "-lquadmath" }));
}

test "flang: R_ZIG_TOOLCHAIN_ENV's bin, the toolchain's flang/bin, then the environment's bin, then PATH" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try f.tmp.dir.createDirPath(testing.io, "tree/lib/R/bin/toolchain");
    c.self_exe = f.path("tree/lib/R/bin/toolchain/zig-fc");
    try testing.expect(try flang(c) == null);
    const on_path = try f.touchProgram("p/flang");
    try f.env.put("PATH", f.path("p"));
    try testing.expectEqualStrings(on_path, (try flang(c)).?);
    const in_bin = try f.touchProgram("tree/bin/flang");
    try testing.expectEqualStrings(in_bin, (try flang(c)).?);
    // the compilers group's flang/bin/flang (not flang/flang)
    _ = try f.touchProgram("tree/lib/R/bin/toolchain/flang/flang");
    try testing.expectEqualStrings(in_bin, (try flang(c)).?);
    const in_tc = try f.touchProgram("tree/lib/R/bin/toolchain/flang/bin/flang");
    try testing.expectEqualStrings(in_tc, (try flang(c)).?);
    // R_ZIG_EXTRA_ENV's bin is not looked in; a bare copy: its own flang/bin
    _ = try f.touchProgram("extra/bin/flang");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("extra"));
    c.self_exe = f.path("bare/zig-fc");
    try testing.expectEqualStrings(on_path, (try flang(c)).?);
    const bare = try f.touchProgram("bare/flang/bin/flang");
    try testing.expectEqualStrings(bare, (try flang(c)).?);
    // R_ZIG_TOOLCHAIN_ENV's bin (L6) before all of them
    try f.env.put("R_ZIG_TOOLCHAIN_ENV", f.path("tcenv"));
    try f.tmp.dir.createDirPath(testing.io, "tcenv/bin");
    try testing.expectEqualStrings(bare, (try flang(c)).?);
    const tcenv = try f.touchProgram("tcenv/bin/flang");
    try testing.expectEqualStrings(tcenv, (try flang(c)).?);
}

test "the runtime of the flang the lookup chose" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-ins for flang
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try f.tmp.dir.createDirPath(testing.io, "tree/lib/R/bin/toolchain");
    f.ctx.self_exe = f.path("tree/lib/R/bin/toolchain/zig-fc");
    for ([_][]const u8{ "tc", "path" }) |w| {
        try f.touch(f.fmt("{s}/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a", .{w}));
    }
    try f.write("p/flang", f.fmt("#!/bin/sh\necho '{s}'\n", .{f.path("path/lib/clang/23")}), .fromMode(0o755));
    try f.write("tree/lib/R/bin/toolchain/flang/bin/flang", f.fmt("#!/bin/sh\necho '{s}'\n", .{f.path("tc/lib/clang/23")}), .fromMode(0o755));
    try f.env.put("PATH", f.path("p"));
    try expectArgs(&.{ "a.o", f.path("tc/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a") }, try resolve(&f.ctx, &.{ "a.o", "-lflang_rt.runtime" }));
}

test "flang's resource dir: the archive once, in place of the first flag" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-in for flang
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const rd = f.path("llvm/lib/clang/23");
    try f.write("bin/flang", f.fmt("#!/bin/sh\n[ \"$1\" = -print-resource-dir ] && printf '%s\\n' '{s}'\n", .{rd}), .fromMode(0o755));
    try f.env.put("PATH", f.path("bin"));
    // no archive: dropped, with a warning
    try f.touch("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libother.a");
    try expectArgs(&.{ "a.o", "-lm" }, try resolve(&f.ctx, &.{ "a.o", "-lflang_rt.runtime", "-lm", "-lflang_rt.runtime" }));
    try testing.expectEqualStrings(f.fmt("rzig-test: warning: no libflang_rt.runtime.a under {s}/lib/*/; dropping -lflang_rt.runtime, -lgfortran and -lquadmath\n", .{rd}), f.takeWarnings());
    // the first triple directory in byte order that has it; a directory of that name is no archive
    try f.tmp.dir.createDirPath(testing.io, "llvm/lib/clang/23/lib/.hidden/libflang_rt.runtime.a");
    try f.tmp.dir.createDirPath(testing.io, "llvm/lib/clang/23/lib/a-dir/libflang_rt.runtime.a");
    try f.touch("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a");
    try f.touch("llvm/lib/clang/23/lib/zz/libflang_rt.runtime.a");
    const a = f.path("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a");
    try expectArgs(&.{ "a.o", a, "-lm" }, try resolve(&f.ctx, &.{ "a.o", "-lflang_rt.runtime", "-lm", "-lflang_rt.runtime" }));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "-lgfortran and -lquadmath: the same runtime, once, in place of the first of the three, on every OS" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-in for flang
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const rd = f.path("llvm/lib/clang/23");
    try f.write("bin/flang", f.fmt("#!/bin/sh\n[ \"$1\" = -print-resource-dir ] && printf '%s\\n' '{s}'\n", .{rd}), .fromMode(0o755));
    try f.env.put("PATH", f.path("bin"));
    try f.touch("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a");
    const a = f.path("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a");
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        f.ctx.native(os);
        // a Makevars written for gcc: PKG_LIBS = -lgfortran -lquadmath
        try expectArgs(&.{ "a.o", a, "-lm" }, try resolve(&f.ctx, &.{ "a.o", "-lgfortran", "-lquadmath", "-lm" }));
        try expectArgs(&.{a}, try resolve(&f.ctx, &.{"-lquadmath"}));
        // and $(FLIBS) after it: the archive where the first flag was
        try expectArgs(
            &.{ "a.o", a, "-lm", "-lm" },
            try resolve(&f.ctx, &.{ "a.o", "-lquadmath", "-lm", "-lflang_rt.runtime", "-lgfortran", "-lm" }),
        );
        try expectArgs(&.{ "a.o", a }, try resolve(&f.ctx, &.{ "a.o", "-lflang_rt.runtime", "-lgfortran" }));
    }
    // other names, the two-argument form and a flag inside another
    // argument are no flags (the last asks flang, as before)
    const others: Args = &.{ "-lgfortran5", "-lquadmathx", "-l", "gfortran", "-DX=a -lgfortran b", "-Wl,-lquadmath" };
    try expectArgs(others, try resolve(&f.ctx, others));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "a Windows flang's answer: CRLF stripped, backslashes turned" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-in for flang
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try f.touch("llvm/lib/x86_64-w64-windows-gnu/libflang_rt.runtime.a");
    // printf's %s prints its argument as is, backslashes included
    const back = try mem.replaceOwned(u8, f.ctx.arena, f.path("llvm"), "/", "\\");
    try f.write("bin/flang", f.fmt("#!/bin/sh\nprintf '%s\\r\\n' '{s}'\n", .{back}), .fromMode(0o755));
    try f.env.put("PATH", f.path("bin"));
    try expectArgs(&.{f.path("llvm/lib/x86_64-w64-windows-gnu/libflang_rt.runtime.a")}, try resolve(&f.ctx, &.{"-lflang_rt.runtime"}));
}

test "flang that fails or says nothing: dropped without looking further" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-ins for flang
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try f.env.put("PATH", f.path("bin"));
    try f.write("bin/flang", "#!/bin/sh\necho /somewhere\nexit 3\n", .fromMode(0o755));
    try expectArgs(&.{"x.o"}, try resolve(&f.ctx, &.{ "x.o", "-lflang_rt.runtime" }));
    try f.write("bin/flang", "#!/bin/sh\n", .fromMode(0o755));
    try expectArgs(&.{"x.o"}, try resolve(&f.ctx, &.{ "x.o", "-lflang_rt.runtime" }));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "modulesDir: from flang's own tree, no `..`, the CPU's directory, the lib/clang/<v> that has modules" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const tc = "tree/lib/R/bin/toolchain/flang";
    const fc = try f.touchProgram(tc ++ "/bin/flang");
    // none: no lib/clang, or no finclude/flang under it
    try testing.expect(try modulesDir(c, fc) == null);
    try f.tmp.dir.createDirPath(testing.io, tc ++ "/lib/clang/23/lib");
    try testing.expect(try modulesDir(c, fc) == null);
    // the one directory, as a plain path: `/` only and no `..` (Cc3)
    try f.tmp.dir.createDirPath(testing.io, tc ++ "/lib/clang/23/finclude/flang/x86_64-conda-linux-gnu");
    const want = f.path(tc ++ "/lib/clang/23/finclude/flang/x86_64-conda-linux-gnu");
    const got = (try modulesDir(c, fc)).?;
    try testing.expectEqualStrings(want, got);
    try testing.expect(mem.find(u8, got, "..") == null and mem.findScalar(u8, got, '\\') == null);
    // lib/clang/21 sorts first but holds no finclude/flang: 23's (Cc8)
    try f.tmp.dir.createDirPath(testing.io, tc ++ "/lib/clang/21/include");
    try testing.expectEqualStrings(want, (try modulesDir(c, fc)).?);
    // a file in finclude/flang/ is no module directory
    try f.touch(tc ++ "/lib/clang/23/finclude/flang/a-file");
    try testing.expectEqualStrings(want, (try modulesDir(c, fc)).?);
}

test "modulesDir: linux's and Windows' twins give the cfg's directory; another CPU's comes second" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // symlinks
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // linux: the conda triple's directory and the unknown triple's symlink to it
    const fc = try f.touchProgram("lx/bin/flang");
    try f.tmp.dir.createDirPath(testing.io, "lx/lib/clang/23/finclude/flang/x86_64-conda-linux-gnu");
    try f.tmp.dir.symLink(testing.io, "x86_64-conda-linux-gnu", "lx/lib/clang/23/finclude/flang/x86_64-unknown-linux-gnu", .{ .is_directory = true });
    try testing.expectEqualStrings(f.path("lx/lib/clang/23/finclude/flang/x86_64-conda-linux-gnu"), (try modulesDir(c, fc)).?);
    // win-64: two directories, the first
    const wfc = try f.touchProgram("win/bin/flang");
    for ([_][]const u8{ "x86_64-w64-windows-gnu", "x86_64-w64-mingw32" }) |t| try f.tmp.dir.createDirPath(testing.io, f.fmt("win/lib/clang/23/finclude/flang/{s}", .{t}));
    try testing.expectEqualStrings(f.path("win/lib/clang/23/finclude/flang/x86_64-w64-mingw32"), (try modulesDir(c, wfc)).?);
    // an LLVM with two CPUs' modules: the one rzig was built for (Cc8, Cg8)
    const mfc = try f.touchProgram("multi/bin/flang");
    for ([_][]const u8{ "aarch64-unknown-linux-gnu", "x86_64-unknown-linux-gnu" }) |t| try f.tmp.dir.createDirPath(testing.io, f.fmt("multi/lib/clang/23/finclude/flang/{s}", .{t}));
    const mine = if (builtin.cpu.arch == .aarch64) "aarch64-unknown-linux-gnu" else "x86_64-unknown-linux-gnu";
    try testing.expectEqualStrings(f.path(f.fmt("multi/lib/clang/23/finclude/flang/{s}", .{mine})), (try modulesDir(c, mfc)).?);
    // conda's bin/flang -> flang-23 stays in bin/; a flang linked from
    // elsewhere into an LLVM tree finds that tree's modules, never `..`
    try f.touchExe("lx/bin/flang-23");
    try f.tmp.dir.symLink(testing.io, "flang-23", "lx/bin/flang-new", .{});
    try testing.expectEqualStrings(f.path("lx/lib/clang/23/finclude/flang/x86_64-conda-linux-gnu"), (try modulesDir(c, f.path("lx/bin/flang-new"))).?);
    try f.tmp.dir.createDirPath(testing.io, "user/bin");
    try f.tmp.dir.symLink(testing.io, f.path("lx/bin/flang-23"), "user/bin/flang", .{});
    try testing.expectEqualStrings(f.path("lx/lib/clang/23/finclude/flang/x86_64-conda-linux-gnu"), (try modulesDir(c, f.path("user/bin/flang"))).?);
    // a relative flang path is resolved too
    try testing.expect(mem.find(u8, (try modulesDir(c, f.path("lx/bin/../bin/flang"))).?, "..") == null);
}
