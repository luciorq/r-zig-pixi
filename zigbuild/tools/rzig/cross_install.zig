//! `rzig cross-install`: R packages built for a cross target, by the cross
//! R's rzig (S11-D13, S11-D22). R CMD INSTALL runs a package's R code
//! (lazy loading, byte compiling, its dependencies loaded), which a cross
//! R cannot do with libraries built for another platform (S11-F18, F19).
//! So each package, in the order given:
//!
//! 1. the environment's own R (<env>/lib/R) installs it into the native
//!    library, beside the target library and kept, where the packages
//!    after it find their dependencies;
//! 2. that installation is copied into the target library, the R-level
//!    files being the same on every platform (S11-D4);
//! 3. when it has native code, the cross R (<env>/lib/R-<subdir>, this
//!    rzig's) compiles it for the target, `R CMD INSTALL --libs-only
//!    --no-test-load` into the target library, its native libs/ removed
//!    first; on a wasm target every shared library there must be
//!    WebAssembly;
//! 4. its Built field names the target's platform (built.zig, S11-D16),
//!    the platform the cross R's etc/Renviron gives R_PLATFORM.
//!
//! The native step runs without R_ZIG_EXTRA_ENV when that names a
//! target environment (environment.targetEnv): its libraries are not the
//! native compile's. Neither step inherits what an R that started rzig set
//! for itself (R_HOME, R_PLATFORM, its default CMAKE_TOOLCHAIN_FILE;
//! S11-D24): each R sets its own.
//! Dependencies are not resolved: the packages are given in an order where
//! each one's dependencies come before it, or are in the native library
//! already.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const stdio = @import("stdio.zig");
const environment = @import("environment.zig");
const target = @import("target.zig");
const built = @import("built.zig");

pub const usage =
    \\usage: rzig cross-install --library=DIR [--native-library=DIR] <package>...
    \\
    \\Builds R packages for the cross R's target: each one installed by the
    \\environment's own R into the native library (default: DIR.native),
    \\copied into the target library DIR, and its native code compiled for
    \\the target by the cross R (R CMD INSTALL --libs-only). A package is a
    \\source tarball <name>_<version>.tar.gz or a source directory, given
    \\after the packages it depends on. Run by the cross R's rzig,
    \\<env>/lib/R-<subdir>/bin/toolchain/rzig.
    \\
;

pub fn run(ctx: *Ctx, args: []const []const u8) !u8 {
    var library: ?[]const u8 = null;
    var native_library: ?[]const u8 = null;
    var pkgs: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (mem.startsWith(u8, x, "--library=")) {
            library = x["--library=".len..];
        } else if (mem.startsWith(u8, x, "--native-library=")) {
            native_library = x["--native-library=".len..];
        } else if (mem.eql(u8, x, "--help") or mem.eql(u8, x, "-h")) {
            try stdio.writeAll(ctx.io, .stdout(), usage);
            return 0;
        } else if (x.len > 1 and x[0] == '-') {
            ctx.warn("cross-install: unknown option {s}\n{s}", .{ x, usage });
            return 2;
        } else try pkgs.append(ctx.arena, x);
    }
    const lib_arg = library orelse {
        ctx.warn("cross-install: no --library\n{s}", .{usage});
        return 2;
    };
    if (lib_arg.len == 0 or pkgs.items.len == 0) {
        ctx.warn("cross-install: {s}\n{s}", .{ if (lib_arg.len == 0) "--library is empty" else "no package given", usage });
        return 2;
    }
    const r = (try rs(ctx)) orelse return 2;
    const cwd = Io.Dir.cwd();
    const lib = try absDir(ctx, lib_arg);
    const native = try absDir(ctx, native_library orelse try ctx.fmt("{s}.native", .{lib_arg}));
    if (mem.eql(u8, lib, native)) {
        ctx.warn("cross-install: the target library and the native library are one directory, {s}", .{lib});
        return 2;
    }
    const native_env = try childEnv(ctx, true);
    const cross_env = try childEnv(ctx, false);
    var lib_dir = try cwd.openDir(ctx.io, lib, .{});
    defer lib_dir.close(ctx.io);

    for (pkgs.items) |p| {
        const name = packageName(ctx, p) catch |err| {
            ctx.warn("cross-install: {s}: no package name ({t}): a <name>_<version>.tar.gz or a directory with a DESCRIPTION", .{ p, err });
            return 2;
        };
        try say(ctx, "{s}: the native install, into {s}", .{ name, native });
        const native_lib_opt = try ctx.fmt("--library={s}", .{native});
        if (try spawn(ctx, &.{ r.native, "CMD", "INSTALL", native_lib_opt, p }, &native_env)) |code| {
            ctx.warn("cross-install: {s}: the native install failed (exit {d})", .{ name, code });
            return 1;
        }
        const from = try ctx.fmt("{s}/{s}", .{ native, name });
        if (!ctx.isDir(from)) {
            ctx.warn("cross-install: {s}: the native install left no {s}", .{ name, from });
            return 1;
        }
        try lib_dir.deleteTree(ctx.io, name);
        try copyTree(ctx, from, try ctx.fmt("{s}/{s}", .{ lib, name }));
        const libs = try ctx.fmt("{s}/libs", .{name});
        const has_libs = ctx.isDir(try ctx.fmt("{s}/{s}", .{ lib, libs }));
        if (has_libs) {
            try lib_dir.deleteTree(ctx.io, libs);
            try say(ctx, "{s}: its native code for {s}, into {s}", .{ name, r.platform, lib });
            const lib_opt = try ctx.fmt("--library={s}", .{lib});
            if (try spawn(ctx, &.{ r.cross, "CMD", "INSTALL", "--libs-only", "--no-test-load", lib_opt, p }, &cross_env)) |code| {
                ctx.warn("cross-install: {s}: the cross R's install failed (exit {d})", .{ name, code });
                return 1;
            }
            if (try checkLibs(ctx, lib_dir, libs)) |bad| {
                ctx.warn("cross-install: {s}: {s}/{s} is not a library for {s}", .{ name, lib, bad, r.platform });
                return 1;
            }
            if (try built.rewriteDescription(ctx.io, ctx.arena, lib_dir, name, r.platform)) {
                if (try spawn(ctx, &.{ r.rscript, "--vanilla", "-e", built.rds_script, lib, r.platform, name }, &cross_env)) |code| {
                    ctx.warn("cross-install: {s}: the Built field of Meta/package.rds was not rewritten (exit {d})", .{ name, code });
                    return 1;
                }
            }
        }
        try say(ctx, "{s}: done{s}", .{ name, if (has_libs) "" else " (no native code)" });
    }
    return 0;
}

/// The programs cross-install runs and the target's R platform
const Rs = struct {
    native: []const u8,
    cross: []const u8,
    rscript: []const u8,
    platform: []const u8,
};

/// The environment's own R and the cross R, from where this rzig is
/// installed; null, with a message, when this is no cross R's rzig or one
/// of them is missing
fn rs(ctx: *Ctx) !?Rs {
    const sub = target.subdir(ctx.target.os, ctx.target.arch);
    if (!environment.isCross(ctx)) {
        ctx.warn("cross-install: this rzig compiles for the platform it runs on; cross-install is a cross R's (<env>/lib/R-<subdir>/bin/toolchain/rzig)", .{});
        return null;
    }
    const home = environment.rhome(ctx) orelse {
        ctx.warn("cross-install: no target record for this rzig's target", .{});
        return null;
    };
    const env = (try environment.own(ctx)) orelse {
        ctx.warn("cross-install: this rzig is not in a cross R (<env>/{s}/bin/toolchain)", .{home});
        return null;
    };
    const out: Rs = .{
        .native = try ctx.fmt("{s}/lib/R/bin/R", .{env.dir}),
        .cross = try ctx.fmt("{s}/{s}/bin/R", .{ env.dir, home }),
        .rscript = try ctx.fmt("{s}/{s}/bin/Rscript", .{ env.dir, home }),
        .platform = "",
    };
    if (!ctx.isFile(out.native)) {
        ctx.warn("cross-install: no {s}: the environment's own R (r-zig-base, beside r-zig-cross-{s})", .{ out.native, sub orelse "?" });
        return null;
    }
    for ([_][]const u8{ out.cross, out.rscript }) |f| if (!ctx.isFile(f)) {
        ctx.warn("cross-install: no {s}: the cross R is incomplete", .{f});
        return null;
    };
    const renviron = try ctx.fmt("{s}/{s}/etc/Renviron", .{ env.dir, home });
    const text = Io.Dir.cwd().readFileAlloc(ctx.io, renviron, ctx.arena, .limited(1 << 20)) catch |err| {
        ctx.warn("cross-install: {s}: {t}", .{ renviron, err });
        return null;
    };
    var r = out;
    r.platform = renvironPlatform(text) orelse {
        ctx.warn("cross-install: {s} has no R_PLATFORM='<platform>' line", .{renviron});
        return null;
    };
    return r;
}

/// etc/Renviron's R_PLATFORM, R_PLATFORM='<platform>' (wasm-tree writes
/// the target's outright, S11-D24), or R's own default form
/// R_PLATFORM=${R_PLATFORM-'<platform>'}
fn renvironPlatform(text: []const u8) ?[]const u8 {
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        for ([_][2][]const u8{ .{ "R_PLATFORM='", "'" }, .{ "R_PLATFORM=${R_PLATFORM-'", "'}" } }) |form| {
            if (!mem.startsWith(u8, line, form[0]) or !mem.endsWith(u8, line, form[1]) or line.len < form[0].len + form[1].len) continue;
            const v = line[form[0].len .. line.len - form[1].len];
            if (v.len == 0 or mem.indexOfAny(u8, v, "'$ ") != null) return null;
            return v;
        }
    }
    return null;
}

/// rzig's environment for an R it runs: without what an R that started
/// rzig exports for itself (S11-D24: rzig cross-install run from an R
/// session), so each R sets its own: R_HOME, R_PLATFORM, and a
/// CMAKE_TOOLCHAIN_FILE that is that R's default (the value of its
/// R_ZIG_CMAKE_TOOLCHAIN_FILE; one the user set stays); and for the native
/// step without an R_ZIG_EXTRA_ENV that names a target environment
fn childEnv(ctx: *Ctx, native: bool) !std.process.Environ.Map {
    var env = try ctx.env.clone(ctx.arena);
    _ = env.swapRemove("R_HOME");
    _ = env.swapRemove("R_PLATFORM");
    if (env.get("CMAKE_TOOLCHAIN_FILE")) |c| if (env.get("R_ZIG_CMAKE_TOOLCHAIN_FILE")) |d| if (mem.eql(u8, c, d)) {
        _ = env.swapRemove("CMAKE_TOOLCHAIN_FILE");
    };
    if (native) if (try environment.extra(ctx)) |e| {
        if (try environment.targetEnv(ctx, e.dir)) _ = env.swapRemove("R_ZIG_EXTRA_ENV");
    };
    return env;
}

/// A package's name: a source directory's DESCRIPTION Package field, or a
/// tarball's file name up to its first `_` (R's <name>_<version>.tar.gz)
fn packageName(ctx: *Ctx, p: []const u8) ![]const u8 {
    if (ctx.isDir(p)) {
        const text = try Io.Dir.cwd().readFileAlloc(ctx.io, try ctx.fmt("{s}/DESCRIPTION", .{p}), ctx.arena, .limited(4 << 20));
        return descriptionPackage(text) orelse error.NoPackageField;
    }
    if (!ctx.isFile(p)) return error.FileNotFound;
    return tarballName(p) orelse error.NotATarball;
}

fn descriptionPackage(text: []const u8) ?[]const u8 {
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!mem.startsWith(u8, line, "Package:")) continue;
        const v = mem.trim(u8, line["Package:".len..], " \t\r");
        return if (v.len == 0) null else v;
    }
    return null;
}

fn tarballName(p: []const u8) ?[]const u8 {
    const base = p[if (mem.findScalarLast(u8, p, '/')) |i| i + 1 else 0..];
    const u = mem.indexOfScalar(u8, base, '_') orelse return null;
    if (u == 0 or !mem.endsWith(u8, base, ".tar.gz")) return null;
    return base[0..u];
}

/// `dir` created when missing, as an absolute path (R CMD INSTALL runs
/// in another working directory)
fn absDir(ctx: *Ctx, dir: []const u8) ![]const u8 {
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(ctx.io, dir);
    return try cwd.realPathFileAlloc(ctx.io, dir, ctx.arena);
}

/// `argv` run with `env`, its output passed on; null when it exited 0,
/// else its exit code (1 for another end, 127 when it could not start)
fn spawn(ctx: *Ctx, argv: []const []const u8, env: *const std.process.Environ.Map) !?u8 {
    var child = std.process.spawn(ctx.io, .{ .argv = argv, .environ_map = env }) catch |err| {
        ctx.warn("cross-install: cannot run {s}: {t}", .{ argv[0], err });
        return 127;
    };
    return switch (try child.wait(ctx.io)) {
        .exited => |c| if (c == 0) null else c,
        else => 1,
    };
}

/// The first file below `libs` (in `lib`) that is a shared library not
/// for the target, or none: on a wasm target every .so is WebAssembly
/// ("\0asm"), and there is at least one
fn checkLibs(ctx: *Ctx, lib: Io.Dir, libs: []const u8) !?[]const u8 {
    if (ctx.target.os != .emscripten) return null;
    var d = lib.openDir(ctx.io, libs, .{ .iterate = true }) catch return libs;
    defer d.close(ctx.io);
    var w = try d.walk(ctx.arena);
    defer w.deinit();
    var n: usize = 0;
    while (try w.next(ctx.io)) |e| {
        if (e.kind != .file or !mem.endsWith(u8, e.basename, ".so")) continue;
        n += 1;
        var f = try e.dir.openFile(ctx.io, e.basename, .{});
        defer f.close(ctx.io);
        var buf: [4]u8 = undefined;
        const got = try f.readPositionalAll(ctx.io, &buf, 0);
        if (got != 4 or !mem.eql(u8, &buf, "\x00asm")) return try ctx.fmt("{s}/{s}", .{ libs, e.path });
    }
    return if (n == 0) try ctx.fmt("{s} (no .so)", .{libs}) else null;
}

/// `from`'s tree copied to `to`: directories, files with their
/// permissions, symbolic links as links
fn copyTree(ctx: *Ctx, from: []const u8, to: []const u8) !void {
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(ctx.io, to);
    var src = try cwd.openDir(ctx.io, from, .{ .iterate = true });
    defer src.close(ctx.io);
    var dst = try cwd.openDir(ctx.io, to, .{});
    defer dst.close(ctx.io);
    var w = try src.walk(ctx.arena);
    defer w.deinit();
    while (try w.next(ctx.io)) |e| switch (e.kind) {
        .directory => try dst.createDirPath(ctx.io, e.path),
        .file => try e.dir.copyFile(e.basename, dst, e.path, ctx.io, .{ .make_path = true }),
        .sym_link => {
            var buf: [4096]u8 = undefined;
            const n = try e.dir.readLink(ctx.io, e.basename, &buf);
            try dst.symLink(ctx.io, buf[0..n], e.path, .{});
        },
        else => {
            ctx.warn("cross-install: {s}/{s} is a {t}, not a file, directory or link", .{ from, e.path, e.kind });
            return error.UnexpectedFileKind;
        },
    };
}

fn say(ctx: *Ctx, comptime f: []const u8, args: anytype) !void {
    try stdio.writeAll(ctx.io, .stdout(), try ctx.fmt("* rzig cross-install: " ++ f ++ "\n", args));
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

test renvironPlatform {
    try testing.expectEqualStrings("wasm32-unknown-emscripten", renvironPlatform("A=1\nR_PLATFORM='wasm32-unknown-emscripten'\r\nB=2\n").?);
    try testing.expectEqualStrings("wasm32-unknown-emscripten", renvironPlatform("A=1\nR_PLATFORM=${R_PLATFORM-'wasm32-unknown-emscripten'}\r\nB=2\n").?);
    try testing.expect(renvironPlatform("R_PLATFORM=''\n") == null);
    try testing.expect(renvironPlatform("R_PLATFORM='\n") == null);
    try testing.expect(renvironPlatform("R_PLATFORM=${R_PLATFORM-''}\n") == null);
    try testing.expect(renvironPlatform("R_PLATFORM=x\n") == null);
}

test "package names: a tarball's, a DESCRIPTION's" {
    try testing.expectEqualStrings("Rcpp", tarballName("/src/Rcpp_1.0.14.tar.gz").?);
    try testing.expectEqualStrings("data.table", tarballName("data.table_1.17.0.tar.gz").?);
    try testing.expect(tarballName("/src/Rcpp.tar.gz") == null);
    try testing.expect(tarballName("/src/_1.0.tar.gz") == null);
    try testing.expect(tarballName("/src/Rcpp_1.0.zip") == null);
    try testing.expectEqualStrings("zoo", descriptionPackage("Type: Package\nPackage: zoo \r\nVersion: 1\n").?);
    try testing.expect(descriptionPackage("Version: 1\n") == null);
}

test "cross-install: a native rzig refuses; a cross rzig without its R's says what is missing" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.self_exe = f.path("env/lib/R/bin/toolchain/rzig");
    try testing.expectEqual(@as(u8, 2), try run(&f.ctx, &.{ "--library=x", "pkg_1.0.tar.gz" }));
    try testing.expect(mem.indexOf(u8, f.warnings.items, "compiles for the platform it runs on") != null);
    f.warnings.clearRetainingCapacity();
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    f.ctx.self_exe = f.path("env/lib/R-emscripten-wasm32/bin/toolchain/rzig");
    try f.tmp.dir.createDirPath(testing.io, "env/lib/R-emscripten-wasm32/bin/toolchain");
    try testing.expectEqual(@as(u8, 2), try run(&f.ctx, &.{ "--library=x", "pkg_1.0.tar.gz" }));
    try testing.expect(mem.indexOf(u8, f.warnings.items, "the environment's own R (r-zig-base, beside r-zig-cross-emscripten-wasm32)") != null);
    // usage errors
    for ([_][]const []const u8{ &.{"pkg_1.0.tar.gz"}, &.{"--library=x"}, &.{ "--library=", "p_1.tar.gz" }, &.{ "--bogus", "--library=x" } }) |a| {
        try testing.expectEqual(@as(u8, 2), try run(&f.ctx, a));
    }
}

test "childEnv: without what the R that started rzig set for itself (S11-D24)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    try f.env.put("R_HOME", "/env/lib/R");
    try f.env.put("R_PLATFORM", "x86_64-pc-linux-gnu");
    try f.env.put("R_ZIG_CMAKE_TOOLCHAIN_FILE", "/env/lib/R/etc/r-zig.cmake");
    try f.env.put("CMAKE_TOOLCHAIN_FILE", "/env/lib/R/etc/r-zig.cmake");
    try f.env.put("KEEP", "1");
    for ([_]bool{ true, false }) |native| {
        const e = try childEnv(&f.ctx, native);
        try testing.expect(e.get("R_HOME") == null);
        try testing.expect(e.get("R_PLATFORM") == null);
        try testing.expect(e.get("CMAKE_TOOLCHAIN_FILE") == null);
        try testing.expectEqualStrings("1", e.get("KEEP").?);
    }
    // a CMAKE_TOOLCHAIN_FILE the user set is theirs
    try f.env.put("CMAKE_TOOLCHAIN_FILE", "/mine.cmake");
    try testing.expectEqualStrings("/mine.cmake", (try childEnv(&f.ctx, false)).get("CMAKE_TOOLCHAIN_FILE").?);
}

test "checkLibs: wasm libraries only, and at least one" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    f.ctx.target = .{ .os = .emscripten, .arch = .wasm32 };
    try f.tmp.dir.createDirPath(testing.io, "lib/p/libs");
    var lib = try f.tmp.dir.openDir(testing.io, "lib", .{});
    defer lib.close(testing.io);
    try testing.expectEqualStrings("p/libs (no .so)", (try checkLibs(&f.ctx, lib, "p/libs")).?);
    try lib.writeFile(testing.io, .{ .sub_path = "p/libs/p.so", .data = "\x00asm\x01\x00\x00\x00" });
    try lib.writeFile(testing.io, .{ .sub_path = "p/libs/symbols.rds", .data = "x" });
    try testing.expect(try checkLibs(&f.ctx, lib, "p/libs") == null);
    try lib.writeFile(testing.io, .{ .sub_path = "p/libs/q.so", .data = "\x7fELF\x02\x01" });
    try testing.expectEqualStrings("p/libs/q.so", (try checkLibs(&f.ctx, lib, "p/libs")).?);
}

test "copyTree: files with their mode, directories, links" {
    // a Windows host: no unix mode, and a link needs a privilege (a cross
    // rzig runs on linux-64, targets.cross_host; S11-F44)
    const posix = builtin.os.tag != .windows;
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try f.tmp.dir.createDirPath(testing.io, "a/R/sub");
    try f.tmp.dir.writeFile(testing.io, .{ .sub_path = "a/DESCRIPTION", .data = "Package: a\n" });
    try f.tmp.dir.writeFile(testing.io, .{ .sub_path = "a/R/sub/x", .data = "x", .flags = .{ .permissions = .executable_file } });
    if (posix) try f.tmp.dir.symLink(testing.io, "DESCRIPTION", "a/link", .{});
    try copyTree(&f.ctx, f.path("a"), f.path("b"));
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("Package: a\n", try f.tmp.dir.readFile(testing.io, "b/DESCRIPTION", &buf));
    try testing.expectEqualStrings("x", try f.tmp.dir.readFile(testing.io, "b/R/sub/x", &buf));
    if (!posix) return;
    const st = try f.tmp.dir.statFile(testing.io, "b/R/sub/x", .{});
    try testing.expect(st.permissions.toMode() & 0o100 != 0);
    const n = try f.tmp.dir.readLink(testing.io, "b/link", &buf);
    try testing.expectEqualStrings("DESCRIPTION", buf[0..n]);
}
