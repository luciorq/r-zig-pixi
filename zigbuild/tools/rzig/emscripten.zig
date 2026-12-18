//! emscripten (emscripten-wasm32; wasm64 once it has a row, S11-D17): what
//! rzig runs for a wasm target, the cross R's compilers (S11-D14). The
//! target's facts are its targets.zig row; its compile and link words are
//! zig-toolchain-core's rule group E-1 (S11-D20: the core's
//! src/emscripten.zig, the same for every repository); this file is the
//! rest, what needs rzig's environments, as darwin.zig and windows.zig
//! hold their OS's (S11-D15).
//!
//! - Compiles (and questions to the driver) go to zig, as on every
//!   target: compiler.zig gives the core Emscripten's root (`env`) and
//!   the core puts emcc's code generation and headers in front (the
//!   flags build.zig's zigbuild/emscripten.zig compiles R with; S11-F1).
//! - Links go to emcc, em++ for C++ (`linkArgv`: the core's `.run`, then
//!   the target's lib/ and, for a configure test program from zig-fc, the
//!   Fortran runtime). `-shared` is a side module, loaded by R.wasm, the
//!   main module, which exports R, the BLAS, LAPACK and the Fortran
//!   runtime (S11-F8), so a package links none of them: the cross R's
//!   Makeconf has empty LIBR, BLAS_LIBS, LAPACK_LIBS and FLIBS (S11-F15:
//!   the EH personality shim is R.wasm's).
//! - Fortran: flang-zig-wasm32's `<flang triple>-flang` (flang-pixi) in
//!   the same environment as Emscripten, the modules of the target's
//!   Fortran runtime (`modulesDir`); links as above.
//!
//! Where things are, with no new environment variable (S11-D11):
//! Emscripten (emscripten-forge's package: bin/emcc, opt/emsdk) and the
//! flang where rzig looks for zig and flang (find_zig.zig's order; S11-D18
//! made Emscripten a toolchain group): the environment
//! R_ZIG_TOOLCHAIN_ENV names, R's own and R_ZIG_EXTRA_ENV's
//! (environment.zig), then PATH (a standalone R tree with the toolchain
//! in an activated environment, as CI's wasm job has it); the target's
//! libraries in the target environment, R_ZIG_EXTRA_ENV
//! naming an environment of emscripten-wasm32 packages (S11-D19:
//! emscripten-forge's, rattler-build's host prefix; environment.zig), or
//! in a zig-libs/<triple> (zig-libs/wasm32-emscripten) that
//! environment.list gives for this target.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const environment = @import("environment.zig");
const groups = @import("groups.zig");
const flang_rt = @import("flang_rt.zig");
const target = @import("target.zig");
const compiler = @import("compiler.zig");
const find_zig = @import("find_zig.zig");
const core = @import("zig_toolchain_core");
const Args = cmdline.Args;

pub const Lang = enum { c, cxx };

/// Emscripten below its environment (emscripten-forge's layout; the core's)
const emsdk = core.emscripten.emsdk;

/// The environment Emscripten is installed in: the first with bin/emcc
/// and opt/emsdk of `toolRoots`, then emcc's on PATH (<root>/bin/emcc);
/// null when none has it.
pub fn find(ctx: *Ctx) !?[]const u8 {
    for (try toolRoots(ctx)) |r| if (isEmscripten(ctx, r)) return r;
    const emcc = (try find_zig.onPath(ctx, "emcc")) orelse return null;
    const bin = emcc[0 .. mem.findScalarLast(u8, emcc, '/') orelse return null];
    const root = bin[0 .. mem.findScalarLast(u8, bin, '/') orelse return null];
    return if (isEmscripten(ctx, root)) root else null;
}

fn isEmscripten(ctx: *Ctx, root: []const u8) bool {
    const emcc = ctx.fmt("{s}/bin/emcc", .{root}) catch return false;
    const sdk = ctx.fmt("{s}" ++ emsdk, .{root}) catch return false;
    return ctx.isFile(emcc) and ctx.isDir(sdk);
}

/// The environments that may hold Emscripten and the target's flang, in
/// find_zig's order: R_ZIG_TOOLCHAIN_ENV's, then R's own and the extra
/// one, not a zig-libs directory or a target environment (their
/// programs, if any, do not run here)
fn toolRoots(ctx: *Ctx) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (try environment.toolchainEnv(ctx)) |e| try out.append(ctx.arena, e.dir);
    for (try environment.list(ctx)) |e| if (!e.zig_libs and !e.target) try out.append(ctx.arena, e.dir);
    return out.items;
}

/// `find`'s, or null after the emscripten group's text (groups.zig;
/// S11-D18: Emscripten is a toolchain group, as zig and flang are)
pub fn env(ctx: *Ctx) !?[]const u8 {
    if (try find(ctx)) |e| return e;
    try groups.report(ctx, groups.no_emscripten, .emscripten);
    return null;
}

/// The target's library directories: environment.list's zig-libs for
/// this target's triple, and the target environment (S11-D19:
/// R_ZIG_EXTRA_ENV naming emscripten-forge's libraries)
fn targetLibs(ctx: *Ctx) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (try environment.list(ctx)) |e| if (e.zig_libs or e.target) try out.append(ctx.arena, e.dir);
    return out.items;
}

/// emcc's (em++'s for C++) link of the caller's arguments, the core's
/// (rule group E-1: emcc's error and exception flags, -m64 on wasm64,
/// `-shared`/`-dynamiclib` a side module, Emscripten's bin first on PATH
/// for emcc alone: S11-F17), then the target libraries' lib/. `runtime`:
/// the Fortran runtime for a zig-fc link that is not a side module (a
/// configure test program; a side module has R.wasm's). The caller has
/// asked the core's isLink. error.NoEmscripten after the emscripten
/// group's text.
pub fn linkArgv(ctx: *Ctx, lang: Lang, caller: Args, runtime: bool) !Args {
    const a = ctx.arena;
    const e = (try env(ctx)) orelse return error.NoEmscripten;
    const run = switch (try compiler.coreRewrite(ctx, switch (lang) {
        .c => .c,
        .cxx => .cxx,
    }, caller, .{ .emscripten = e })) {
        .run => |r| r,
        .fail => |msg| {
            ctx.warn("{s}", .{msg});
            return error.SharedRule;
        },
        // the caller asked the core's isLink
        .out => unreachable,
    };
    try compiler.setEnv(ctx, run.env);
    var out: std.ArrayList([]const u8) = .empty;
    try out.append(a, run.program);
    try out.appendSlice(a, run.words);
    for (try targetLibs(ctx)) |d| try out.append(a, try ctx.fmt("-L{s}/lib", .{d}));
    const side = cmdline.anyWord(caller, "-shared") or cmdline.anyWord(caller, "-dynamiclib");
    if (runtime and !side) try out.append(a, flang_rt.flag);
    return out.items;
}

/// flang-zig-wasm32's flang: <flang triple>-flang in Emscripten's
/// environment, else in another of rzig's environments; null when none
/// has it.
pub fn flang(ctx: *Ctx) !?[]const u8 {
    const triple = target.flang(ctx.target.os, ctx.target.arch) orelse return null;
    const name = try ctx.fmt("{s}-flang", .{triple});
    for (try toolRoots(ctx)) |r| {
        const p = try ctx.fmt("{s}/bin/{s}", .{ r, name });
        if (ctx.isFile(p)) return p;
    }
    return find_zig.onPath(ctx, name);
}

/// The intrinsic modules of the target's Fortran runtime:
/// <zig-libs>/lib/clang/<version>/finclude/flang/<flang triple>, the
/// first that is a directory; null when none is.
pub fn modulesDir(ctx: *Ctx) !?[]const u8 {
    const triple = target.flang(ctx.target.os, ctx.target.arch) orelse return null;
    for (try targetLibs(ctx)) |d| {
        const clang = try ctx.fmt("{s}/lib/clang", .{d});
        for (try flang_rt.globDirs(ctx, clang)) |v| {
            const m = try ctx.fmt("{s}/{s}/finclude/flang/{s}", .{ clang, v, triple });
            if (ctx.isDir(m)) return m;
        }
    }
    return null;
}

const testing = std.testing;
const testutil = @import("testutil.zig");

/// The tests' PATH lookups (find_zig.onPath) as on the cross rzig's host,
/// linux-64 (targets.cross_host): `:`-separated and a program without
/// .exe; a Windows host's rzig is never a cross one (S11-F44)
const posix_path = builtin.os.tag != .windows;

/// A cross R's environment in the fixture: rzig in
/// env/lib/R-emscripten-wasm32/bin/toolchain (S11-D21), Emscripten and
/// flang-zig-wasm32 in env, the target's libraries in
/// env/zig-libs/wasm32-emscripten
fn crossEnv(f: *testutil.Fixture) !void {
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    try f.touchExe("env/lib/R-emscripten-wasm32/bin/toolchain/rzig");
    f.ctx.self_exe = f.path("env/lib/R-emscripten-wasm32/bin/toolchain/rzig");
    try f.touchExe("env/bin/emcc");
    try f.touchExe("env/bin/em++");
    try f.touchExe("env/bin/wasm32-unknown-emscripten-flang");
    try f.tmp.dir.createDirPath(testing.io, "env" ++ emsdk ++ "/cache/sysroot/include");
    try f.tmp.dir.createDirPath(testing.io, "env/zig-libs/wasm32-emscripten/include");
    try f.tmp.dir.createDirPath(testing.io, "env/zig-libs/wasm32-emscripten/lib/clang/23/finclude/flang/wasm32-unknown-emscripten");
}

test "a wasm compile: zig, with the core's Emscripten words (E-1) from the environment's Emscripten" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try crossEnv(&f);
    for ([_]compiler.Lang{ .c, .cxx }) |l| {
        const words = try compiler.argv(&f.ctx, l, &.{ "-c", "a.c", "-o", "a.o" });
        const pre = try core.emscripten.compileWords(f.ctx.arena, "wasm32-emscripten", f.path("env"), l == .cxx);
        try testing.expect(testutil.indexOfSeq(words, pre) != null);
    }
}

test "a wasm link: em++ with R's error flags, -shared a side module, the target's lib/" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try crossEnv(&f);
    const lib = f.fmt("-L{s}/lib", .{f.path("env/zig-libs/wasm32-emscripten")});
    try testutil.expectArgs(&.{ f.path("env/bin/em++"), "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm", "-sSIDE_MODULE=1", "-o", "p.so", "a.o", lib }, try linkArgv(&f.ctx, .cxx, &.{ "-shared", "-o", "p.so", "a.o" }, true));
    // a test program of configure's, from zig-fc: the Fortran runtime
    try testutil.expectArgs(&.{ f.path("env/bin/emcc"), "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm", "-o", "conftest", "conftest.o", lib, flang_rt.flag }, try linkArgv(&f.ctx, .c, &.{ "-o", "conftest", "conftest.o" }, true));
    try testing.expectEqualStrings(f.path("env/bin"), f.env.get("PATH").?[0..f.path("env/bin").len]);
    try testing.expectEqualStrings("PATH", f.ctx.env_set.items[0]);
    // wasm64 has no record yet (S11-D17), so no cross R home
    // (lib/R-<subdir>), no environment and no target libraries: the
    // Emscripten found is PATH's (the link above put env/bin first), with
    // the core's -m64
    f.ctx.target.arch = .wasm64;
    if (!posix_path) return;
    try testutil.expectArgs(&.{ f.path("env/bin/emcc"), "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm", "-m64", "a.o" }, try linkArgv(&f.ctx, .c, &.{"a.o"}, false));
    // and none without it
    try f.env.put("PATH", "/nonexistent");
    try testing.expectError(error.NoEmscripten, linkArgv(&f.ctx, .c, &.{"a.o"}, false));
}

test "Emscripten and the target's flang: R_ZIG_TOOLCHAIN_ENV's first, R's environment's, then PATH's (find_zig's order)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    // a standalone tree (no conda-meta), the toolchain elsewhere
    try f.touchExe("tree/lib/R-emscripten-wasm32/bin/toolchain/rzig");
    f.ctx.self_exe = f.path("tree/lib/R-emscripten-wasm32/bin/toolchain/rzig");
    for ([_][]const u8{ "tc", "onpath" }) |d| {
        try f.touchExe(f.fmt("{s}/bin/emcc", .{d}));
        try f.touchExe(f.fmt("{s}/bin/wasm32-unknown-emscripten-flang", .{d}));
        try f.tmp.dir.createDirPath(testing.io, f.fmt("{s}" ++ emsdk, .{d}));
    }
    try testing.expect(try find(&f.ctx) == null);
    try testing.expect(try flang(&f.ctx) == null);
    if (posix_path) {
        try f.env.put("PATH", f.fmt("/nowhere:{s}", .{f.path("onpath/bin")}));
        try testing.expectEqualStrings(f.path("onpath"), (try find(&f.ctx)).?);
        try testing.expectEqualStrings(f.path("onpath/bin/wasm32-unknown-emscripten-flang"), (try flang(&f.ctx)).?);
    }
    try f.env.put("R_ZIG_TOOLCHAIN_ENV", f.path("tc"));
    try testing.expectEqualStrings(f.path("tc"), (try find(&f.ctx)).?);
    try testing.expectEqualStrings(f.path("tc/bin/wasm32-unknown-emscripten-flang"), (try flang(&f.ctx)).?);
    // emcc on PATH without opt/emsdk beside it is not Emscripten's
    if (!posix_path) return;
    _ = f.env.swapRemove("R_ZIG_TOOLCHAIN_ENV");
    try f.touchExe("bare/bin/emcc");
    try f.env.put("PATH", f.path("bare/bin"));
    try testing.expect(try find(&f.ctx) == null);
}

test "flang and its modules: flang-zig-wasm32 and the target's Fortran runtime" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try crossEnv(&f);
    try testing.expectEqualStrings(f.path("env/bin/wasm32-unknown-emscripten-flang"), (try flang(&f.ctx)).?);
    try testing.expectEqualStrings(f.path("env/zig-libs/wasm32-emscripten/lib/clang/23/finclude/flang/wasm32-unknown-emscripten"), (try modulesDir(&f.ctx)).?);
}

test "no Emscripten: null, after the emscripten group's text; no target flang: zig-fc says the same group's" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    try testing.expectError(error.NoEmscripten, compiler.argv(&f.ctx, .c, &.{ "-c", "a.c" }));
    const p: groups.Platform = .{ .r = groups.this.r, .name = groups.this.name, .windows = groups.this.windows, .linux = groups.this.linux, .zig = groups.this.zig, .target = "emscripten-wasm32" };
    const t = try groups.text(f.ctx.arena, .emscripten, p);
    try testing.expectEqualStrings(f.fmt("rzig-test: " ++ groups.no_emscripten ++ "\n{s}", .{t}), f.takeWarnings());
    try testing.expectError(error.NoFlang, @import("fortran.zig").command(&f.ctx, &.{ "-c", "a.f90" }));
    try testing.expectEqualStrings(f.fmt("rzig-test: " ++ groups.no_target_flang ++ "\n{s}", .{t}), f.takeWarnings());
}

test "zig-cc on a wasm target: a compile is zig's with the target's headers, never the environment's; a link is emcc's" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try crossEnv(&f);
    try f.tmp.dir.createDirPath(testing.io, "env/include");
    const c = try compiler.command(&f.ctx, .c, &.{ "-c", "a.c", "-o", "a.o" });
    const zl = f.fmt("-I{s}/include", .{f.path("env/zig-libs/wasm32-emscripten")});
    var target_inc = false;
    for (c.zig) |x| {
        try testing.expect(!mem.eql(u8, x, f.fmt("-I{s}/include", .{f.path("env")})));
        try testing.expect(!mem.startsWith(u8, x, "-L"));
        if (mem.eql(u8, x, zl)) target_inc = true;
    }
    try testing.expect(target_inc);
    const l = try compiler.command(&f.ctx, .cxx, &.{ "-shared", "-o", "p.so", "a.o" });
    try testing.expectEqualStrings(f.path("env/bin/em++"), l.program[0]);
}

test "the target environment (S11-D19): R_ZIG_EXTRA_ENV with emscripten-wasm32 packages gives the headers, lib/ and modules; Emscripten and flang stay R's environment's" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try crossEnv(&f);
    // the rig's old layout gone: the target's libraries only in the
    // target environment
    try f.tmp.dir.deleteTree(testing.io, "env/zig-libs");
    try f.tmp.dir.createDirPath(testing.io, "tgt/conda-meta");
    try f.tmp.dir.createDirPath(testing.io, "tgt/include");
    try f.tmp.dir.createDirPath(testing.io, "tgt/lib/clang/23/finclude/flang/wasm32-unknown-emscripten");
    try f.tmp.dir.writeFile(testing.io, .{ .sub_path = "tgt/conda-meta/emscripten-abi-6.0.8-h_4.json", .data = "{\n  \"name\": \"emscripten-abi\",\n  \"subdir\": \"noarch\"\n}\n" });
    try f.tmp.dir.writeFile(testing.io, .{ .sub_path = "tgt/conda-meta/libzlib-static-1.3.2-h_1.json", .data = "{\n  \"name\": \"libzlib-static\",\n  \"subdir\": \"emscripten-wasm32\"\n}\n" });
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("tgt"));
    const envs = try environment.list(&f.ctx);
    const t = envs[envs.len - 1];
    try testing.expect(t.target and !t.conda);
    try testing.expectEqualStrings(f.path("tgt"), t.dir);
    const c = try compiler.command(&f.ctx, .c, &.{ "-c", "a.c", "-o", "a.o" });
    try testing.expect(testutil.indexOfSeq(c.zig, &.{f.fmt("-I{s}/include", .{f.path("tgt")})}) != null);
    const l = try linkArgv(&f.ctx, .c, &.{ "-shared", "-o", "p.so", "a.o" }, false);
    try testing.expectEqualStrings(f.fmt("-L{s}/lib", .{f.path("tgt")}), l[l.len - 1]);
    try testing.expectEqualStrings(f.path("env/bin/emcc"), l[0]);
    try testing.expectEqualStrings(f.path("env/bin/wasm32-unknown-emscripten-flang"), (try flang(&f.ctx)).?);
    try testing.expectEqualStrings(f.path("tgt/lib/clang/23/finclude/flang/wasm32-unknown-emscripten"), (try modulesDir(&f.ctx)).?);
}

test "the target environment needs the target's packages, and a native rzig never asks" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try crossEnv(&f);
    try f.tmp.dir.createDirPath(testing.io, "host/conda-meta");
    try f.tmp.dir.writeFile(testing.io, .{ .sub_path = "host/conda-meta/zlib-1.3.2-h_1.json", .data = "{\"name\":\"zlib\",\"subdir\":\"linux-64\"}" });
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("host"));
    const envs = try environment.list(&f.ctx);
    try testing.expect(!envs[envs.len - 1].target and envs[envs.len - 1].conda);
    // compact JSON counts too, and a native target never reads conda-meta
    try f.tmp.dir.writeFile(testing.io, .{ .sub_path = "host/conda-meta/zlib-1.3.2-h_1.json", .data = "{\"name\":\"zlib\",\"subdir\":\"emscripten-wasm32\"}" });
    f.ctx.env_roots = .empty;
    try testing.expect((try environment.list(&f.ctx))[envs.len - 1].target);
    f.ctx.target = .{ .os = .linux, .arch = .own };
    f.ctx.env_roots = .empty;
    const native = try environment.list(&f.ctx);
    try testing.expect(!native[native.len - 1].target);
}
