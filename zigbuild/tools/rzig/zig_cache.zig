//! zig's global cache for the zigs rzig runs, keyed by single job
//! (register ZT-173, M-20 a). zig 0.17.1 builds compiler_rt on as many
//! threads as it has CPUs, and the names of compiler_rt's anonymous
//! constants (`__anon_<N>`) encode the thread that made them: 1 CPU gives
//! __anon_10122.., 4 CPUs __anon_536875507.., 104 threads
//! __anon_855642610.. on linux-64, the same on macOS and Windows MinGW
//! (b17 checks/anon-drift.md; flang docs/10). A binary that links such a
//! function (128-bit float compares, the f128 math) then differs between
//! machines. One job gives the same names on every machine, but zig cc
//! takes no -j, and zig's cache key ignores the job count: a single-job
//! build into a cache that a parallel one filled reuses the parallel
//! names.
//!
//! So rzig gives every zig it runs a cache of its own, <zig's global
//! cache>/rzig-j1 (`apply`), which only rzig fills, and before a link it
//! fills that cache's compiler_rt for the link's target, CPU and kind
//! with `zig build-lib -j1` (`prewarm`): the link then finds it there and
//! builds nothing. compiler_rt's cache entry follows the target, the CPU,
//! -lc and one of four kinds, measured on omega with upstream zig 0.17.1
//! (w18 exp1, exp2): -Os or -Oz (ReleaseSmall); else any strip (-s,
//! -Wl,-s, -Wl,-S, --strip-debug, --strip-all; zig-toolchain-core adds
//! --strip-debug on linux and macOS links) (ReleaseFast stripped); else
//! -O0, -Og or no -O (Debug); else ReleaseFast. -g, -fPIC, frame pointer,
//! stack protector, C or C++, an executable or a shared library give the
//! same entry. `zig build-lib -dynamic -lc` with the same target, CPU and
//! mode makes the same entry. Each kind is filled once per cache, by one
//! job: the others wait for its marker (`warm_dir`).
//! What a link builds besides compiler_rt (libc stubs, libc++) is C and
//! C++ through clang: the same on any CPU count.
//!
//! linux C++ links: zig's libc++, libc++abi and libunwind, which zig
//! builds into the cache with debug info, also come from a fill of
//! rzig's (`Warm.cxx`). Their DWARF names the working directory of the
//! zig that built them (DW_AT_comp_dir), and zig's cache key does not
//! hold it: every later link took the first link's directory, a package
//! build directory, so the library depended on where and after what it
//! was built (RcppParallel's libtbb.so.2 and libtbbmalloc_proxy.so.2,
//! the only libraries of five packages that differed between two build
//! paths on omega, 2026-12-25; a link with debug info keeps it, the core
//! strips it from the others). The fill runs in `/`, the directory its
//! DWARF then names on every machine, with all jobs: compiler_rt is
//! filled single-job first, and libc++ is clang's C++. (Not zig's lib
//! dir: build-lib panics there, "attempt to use null value", conda-forge
//! zig 0.17.1 on omega.)
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cache = @import("cache.zig");
const bindcheck = @import("bindcheck.zig");
const cmdline = @import("cmdline.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;

/// The cache's directory name, under zig's global cache.
pub const name = "rzig-j1";

/// The variable zig reads its global cache from.
pub const variable = "ZIG_GLOBAL_CACHE_DIR";

/// zig's own global cache, as zig 0.17.1 finds it (its introspect.zig):
/// ZIG_GLOBAL_CACHE_DIR; on a Windows host %LOCALAPPDATA%/zig; else
/// $XDG_CACHE_HOME/zig, then $HOME/.cache/zig. null with none of these:
/// zig stops there itself (AppDataDirUnavailable).
pub fn zigGlobal(ctx: *const Ctx) !?[]const u8 {
    if (ctx.getenv(variable)) |d| return d;
    if (builtin.os.tag == .windows) {
        if (ctx.getenv("LOCALAPPDATA")) |d| return try ctx.fmt("{s}/zig", .{d});
        return null;
    }
    if (ctx.getenv("XDG_CACHE_HOME")) |d| return try ctx.fmt("{s}/zig", .{d});
    if (ctx.getenv("HOME")) |d| return try ctx.fmt("{s}/.cache/zig", .{d});
    return null;
}

/// <zig's global cache>/rzig-j1; that cache itself when it is one
/// already (a zig rzig runs that runs rzig again: R CMD from a build
/// script).
pub fn dir(ctx: *const Ctx) !?[]const u8 {
    const base = (try zigGlobal(ctx)) orelse return null;
    const trimmed = mem.trimEnd(u8, base, "/\\");
    if (mem.eql(u8, cmdline.baseName(trimmed), name)) return trimmed;
    return try ctx.fmt("{s}/{s}", .{ trimmed, name });
}

/// ZIG_GLOBAL_CACHE_DIR set to `dir` in `ctx.env`, the environment
/// main.zig hands zig, and named in ctx.env_set (RZIG_TRACE shows it).
/// The directory, or null when zig would have no cache (nothing set).
pub fn apply(ctx: *Ctx) !?[]const u8 {
    const d = (try dir(ctx)) orelse return null;
    if (ctx.env.get(variable)) |v| if (mem.eql(u8, v, d)) return d;
    try ctx.env.put(variable, d);
    try ctx.env_set.append(ctx.arena, variable);
    return d;
}

/// compiler_rt's kind, as its cache entry follows it (the file's head).
pub const Kind = enum {
    debug,
    fast,
    strip,
    small,

    /// zig build-lib's options for it.
    fn options(k: Kind) []const []const u8 {
        return switch (k) {
            .debug => &.{"-ODebug"},
            .fast => &.{"-OReleaseFast"},
            .strip => &.{ "-OReleaseFast", "-fstrip" },
            .small => &.{"-OReleaseSmall"},
        };
    }
};

/// The kind a zig cc link's words give: the last -O decides the mode,
/// any strip option the rest.
pub fn kindOf(words: []const []const u8) Kind {
    var opt: []const u8 = "0";
    var strip = false;
    for (words) |x| {
        if (mem.startsWith(u8, x, "-O")) opt = x[2..];
        if (mem.eql(u8, x, "-s")) strip = true;
        if (mem.startsWith(u8, x, "-Wl,")) {
            var it = mem.splitScalar(u8, x[4..], ',');
            while (it.next()) |w| {
                for ([_][]const u8{ "-s", "-S", "--strip-debug", "--strip-all", "-strip-debug", "-strip-all" }) |s| {
                    if (mem.eql(u8, w, s)) strip = true;
                }
            }
        }
    }
    if (mem.eql(u8, opt, "s") or mem.eql(u8, opt, "z")) return .small;
    if (strip) return .strip;
    if (mem.eql(u8, opt, "0") or mem.eql(u8, opt, "g")) return .debug;
    return .fast;
}

/// What a link's compiler_rt is built for.
pub const Warm = struct {
    target: []const u8,
    /// the last -mcpu=, null when there is none (zig's native CPU)
    cpu: ?[]const u8,
    kind: Kind,
    /// linux: the link takes zig's libc++ (the file's head), filled too
    cxx: bool = false,
};

/// A link of zig's libc++: zig c++ without -nostdlib, -nostdlib++ or
/// -nodefaultlibs, or any -lc++ (`words` as for warmFor).
fn takesLibcxx(words: []const []const u8) bool {
    if (cmdline.anyWord(words, "-lc++")) return true;
    if (words.len == 0 or !mem.eql(u8, words[0], "c++")) return false;
    for ([_][]const u8{ "-nostdlib", "-nostdlib++", "-nodefaultlibs" }) |n| if (cmdline.anyWord(words, n)) return false;
    return true;
}

/// The compiler_rt a zig cc command (`words`: zig's arguments after its
/// own path, `cc` first) builds when it links; null for one that does
/// not link (bindcheck.linkOutput's rule), one without -target, and one
/// whose CPU build-lib cannot be told: a -march=, an -m<feature> that
/// changes it (-msse4.2, -mavx2, -mno-...) or -Xclang. The link then
/// builds its own, on every thread.
pub fn warmFor(ctx: *Ctx, words: []const []const u8) !?Warm {
    if ((try bindcheck.linkOutput(ctx, words)) == null) return null;
    var t: ?[]const u8 = null;
    var cpu: ?[]const u8 = null;
    var i: usize = 1;
    while (i < words.len) : (i += 1) {
        const x = words[i];
        if (mem.eql(u8, x, "-target") and i + 1 < words.len) {
            t = words[i + 1];
            i += 1;
        } else if (mem.startsWith(u8, x, "--target=")) {
            t = x["--target=".len..];
        } else if (mem.startsWith(u8, x, "-mcpu=")) {
            cpu = x["-mcpu=".len..];
        } else if (mem.startsWith(u8, x, "-march=") or cpuFeature(x)) {
            return null;
        }
    }
    return .{ .target = t orelse return null, .cpu = cpu, .kind = kindOf(words), .cxx = ctx.target.os == .linux and takesLibcxx(words) };
}

/// An -m option that changes the CPU's features: -m<feature> and
/// -mno-<feature> but those that do not (ABI, OS, linker, code model).
fn cpuFeature(x: []const u8) bool {
    if (!mem.startsWith(u8, x, "-m") or x.len < 3) return false;
    for ([_][]const u8{ "-mcpu=", "-mtune=", "-mmacosx-version-min=", "-mmacos-version-min=", "-mwindows", "-mconsole", "-mdll", "-mthreads", "-municode", "-m32", "-m64", "-mcmodel=", "-mstack", "-mabi=", "-mfloat-abi=" }) |ok| {
        if (mem.startsWith(u8, x, ok)) return false;
    }
    return true;
}

/// `zig build-lib`'s arguments (after zig's own words) that fill `w`'s
/// compiler_rt, writing `out` from `src`; with `w.cxx` libc++ and all
/// jobs (compiler_rt is in the cache then).
pub fn buildLibArgs(ctx: *Ctx, w: Warm, src: []const u8, out: []const u8) ![]const []const u8 {
    var args: std.ArrayList([]const u8) = .empty;
    const a = ctx.arena;
    try args.appendSlice(a, if (w.cxx) &.{ "build-lib", "-dynamic", "-lc", "-lc++" } else &.{ "build-lib", "-dynamic", "-lc", "-j1" });
    try args.appendSlice(a, &.{ "-target", w.target });
    if (w.cpu) |c| try args.append(a, try ctx.fmt("-mcpu={s}", .{c}));
    try args.appendSlice(a, w.kind.options());
    try args.appendSlice(a, &.{ try ctx.fmt("-femit-bin={s}", .{out}), src });
    return args.items;
}

/// The marker's name for `w` and this zig, under `warm_dir`.
fn key(zig: []const []const u8, w: Warm) cache.Key {
    var h = Sha256.init(.{});
    for (zig) |z| {
        h.update(z);
        h.update("\x00");
    }
    h.update(w.target);
    h.update("\x00");
    h.update(w.cpu orelse "(native)");
    h.update("\x00");
    h.update(@tagName(w.kind));
    if (w.cxx) h.update("\x00c++");
    return cache.hexKey(h.finalResult());
}

/// The markers' directory in the cache: <key> once a job filled that
/// compiler_rt, <key>.lock (a directory) while one does.
pub const warm_dir = "rzig-warm";

/// How long a job waits for another's fill (a single-job compiler_rt
/// takes about a minute on omega), and when a lock counts as left by a
/// job that was killed.
const wait_ms = 20 * 60 * 1000;
const poll_ms = 250;
const stale_s = 30 * 60;

/// Before a link (`words` as for warmFor), its compiler_rt in the cache
/// `cache_dir` filled by one job, by this job or by another it waits for.
/// It never stops the link: a fill that fails or a wait that ends leaves
/// it to the link (RZIG_TRACE says so), which then builds compiler_rt
/// itself.
pub fn prewarm(ctx: *Ctx, zig: []const []const u8, words: []const []const u8, cache_dir: []const u8, trace: bool) void {
    prewarmWaiting(ctx, zig, words, cache_dir, trace, wait_ms) catch |err| {
        if (trace) ctx.warn("note: zig cache: compiler_rt or libc++ not filled by rzig ({t}); the link builds it", .{err});
    };
}

fn prewarmWaiting(ctx: *Ctx, zig: []const []const u8, words: []const []const u8, cache_dir: []const u8, trace: bool, max_ms: u64) !void {
    const w = (try warmFor(ctx, words)) orelse return;
    // a libc++ fill after its compiler_rt's single-job one
    if (w.cxx) {
        var c = w;
        c.cxx = false;
        try warmOne(ctx, zig, c, cache_dir, trace, max_ms);
    }
    try warmOne(ctx, zig, w, cache_dir, trace, max_ms);
}

fn warmOne(ctx: *Ctx, zig: []const []const u8, w: Warm, cache_dir: []const u8, trace: bool, max_ms: u64) !void {
    const cwd = Io.Dir.cwd();
    const markers = try ctx.fmt("{s}/{s}", .{ cache_dir, warm_dir });
    try cwd.createDirPath(ctx.io, markers);
    const k = key(zig, w);
    const done = try ctx.fmt("{s}/{s}", .{ markers, &k });
    const lock = try ctx.fmt("{s}.lock", .{done});
    var waited: u64 = 0;
    while (!ctx.exists(done)) {
        if (cwd.createDir(ctx.io, lock, .default_dir)) |_| {
            defer cwd.deleteTree(ctx.io, lock) catch {};
            return fill(ctx, zig, w, cache_dir, lock, done, trace);
        } else |err| switch (err) {
            error.PathAlreadyExists => {},
            else => |e| return e,
        }
        if (stale(ctx, lock)) {
            cwd.deleteTree(ctx.io, lock) catch {};
            continue;
        }
        if (waited >= max_ms) return error.WaitedTooLong;
        try ctx.io.sleep(.fromMilliseconds(poll_ms), .awake);
        waited += poll_ms;
    }
}

/// Whether a lock is older than `stale_s`: its job was killed.
fn stale(ctx: *Ctx, lock: []const u8) bool {
    const st = Io.Dir.cwd().statFile(ctx.io, lock, .{}) catch return false;
    const age = Io.Clock.real.now(ctx.io).toSeconds() - st.mtime.toSeconds();
    return age > stale_s;
}

/// The single-job build, in the lock's directory (libc++'s: in `/`), then
/// the marker.
fn fill(ctx: *Ctx, zig: []const []const u8, w: Warm, cache_dir: []const u8, lock: []const u8, done: []const u8, trace: bool) !void {
    const cwd = Io.Dir.cwd();
    const src = try ctx.fmt("{s}/w.c", .{lock});
    try cwd.writeFile(ctx.io, .{ .sub_path = src, .data = "int rzig_j1(int x) { return x + 1; }\n" });
    const argv = try mem.concat(ctx.arena, []const u8, &.{ zig, try buildLibArgs(ctx, w, src, try ctx.fmt("{s}/w.lib", .{lock})) });
    var env = try ctx.env.clone(ctx.arena);
    try env.put(variable, cache_dir);
    // the library's own objects there too, never in a .zig-cache that a
    // build.zig above the working directory would name
    try env.put("ZIG_LOCAL_CACHE_DIR", cache_dir);
    const run_in = if (w.cxx) "/" else lock;
    if (trace) ctx.warn("zig cache: {s} for {s} ({t}) {s}: {s}", .{ if (w.cxx) "libc++" else "compiler_rt", w.target, w.kind, if (w.cxx) "in /" else "single-job", try mem.join(ctx.arena, " ", argv) });
    var child = try std.process.spawn(ctx.io, .{
        .argv = argv,
        .cwd = .{ .path = run_in },
        .environ_map = &env,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    });
    const term = try child.wait(ctx.io);
    switch (term) {
        .exited => |c| if (c != 0) return error.BuildLibFailed,
        else => return error.BuildLibFailed,
    }
    try cwd.writeFile(ctx.io, .{ .sub_path = done, .data = try mem.join(ctx.arena, " ", argv[zig.len..]) });
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");
const expectArgs = testutil.expectArgs;

test zigGlobal {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try testing.expectEqual(null, try zigGlobal(c));
    try f.env.put("LOCALAPPDATA", "C:/Users/u/AppData/Local");
    try f.env.put("HOME", "/h");
    const home = if (builtin.os.tag == .windows) "C:/Users/u/AppData/Local/zig" else "/h/.cache/zig";
    try testing.expectEqualStrings(home, (try zigGlobal(c)).?);
    try f.env.put("XDG_CACHE_HOME", "/x");
    if (builtin.os.tag != .windows) try testing.expectEqualStrings("/x/zig", (try zigGlobal(c)).?);
    // empty is unset
    try f.env.put("XDG_CACHE_HOME", "");
    try testing.expectEqualStrings(home, (try zigGlobal(c)).?);
    try f.env.put(variable, "/zgc");
    try testing.expectEqualStrings("/zgc", (try zigGlobal(c)).?);
}

test "dir and apply: <zig's global cache>/rzig-j1, set for zig and named for RZIG_TRACE; once, however often rzig runs rzig" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try testing.expectEqual(null, try apply(c));
    try testing.expectEqual(0, c.env_set.items.len);
    try f.env.put(variable, "/zgc/");
    try testing.expectEqualStrings("/zgc/rzig-j1", (try apply(c)).?);
    try testing.expectEqualStrings("/zgc/rzig-j1", f.env.get(variable).?);
    try expectArgs(&.{variable}, c.env_set.items);
    // again (a nested rzig sees its parent's value): the same, not set again
    try testing.expectEqualStrings("/zgc/rzig-j1", (try apply(c)).?);
    try expectArgs(&.{variable}, c.env_set.items);
    try f.env.put(variable, "C:\\zgc\\rzig-j1\\");
    try testing.expectEqualStrings("C:\\zgc\\rzig-j1", (try dir(c)).?);
    if (builtin.os.tag != .windows) {
        _ = f.env.swapRemove(variable);
        try f.env.put("HOME", "/h");
        try testing.expectEqualStrings("/h/.cache/zig/rzig-j1", (try dir(c)).?);
    }
}

test "kindOf: compiler_rt's four cache entries (w18 exp1, exp2)" {
    const cases = [_]struct { words: []const []const u8, kind: Kind }{
        .{ .words = &.{ "cc", "-shared", "-o", "p.so", "a.o" }, .kind = .debug },
        .{ .words = &.{ "cc", "-O0", "-shared", "-o", "p.so", "a.o" }, .kind = .debug },
        .{ .words = &.{ "cc", "-Og", "-o", "p", "a.o" }, .kind = .debug },
        .{ .words = &.{ "cc", "-O2", "-shared", "-o", "p.so", "a.o" }, .kind = .fast },
        .{ .words = &.{ "c++", "-O3", "-g", "-o", "p", "a.o" }, .kind = .fast },
        .{ .words = &.{ "cc", "-O", "-o", "p", "a.o" }, .kind = .fast },
        .{ .words = &.{ "cc", "-Ofast", "-o", "p", "a.o" }, .kind = .fast },
        .{ .words = &.{ "cc", "-O0", "-O2", "-o", "p", "a.o" }, .kind = .fast },
        .{ .words = &.{ "cc", "-O2", "-O0", "-o", "p", "a.o" }, .kind = .debug },
        // any strip, any -O but -Os/-Oz
        .{ .words = &.{ "cc", "-O2", "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug" }, .kind = .strip },
        .{ .words = &.{ "cc", "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug" }, .kind = .strip },
        .{ .words = &.{ "cc", "-O2", "-shared", "-s", "-o", "p.dll", "a.o" }, .kind = .strip },
        .{ .words = &.{ "cc", "-O2", "-o", "p", "a.o", "-Wl,--strip-all" }, .kind = .strip },
        .{ .words = &.{ "cc", "-O2", "-o", "p", "a.o", "-Wl,-x,-S" }, .kind = .strip },
        .{ .words = &.{ "cc", "-O2", "-o", "p", "a.o", "-Wl,-s" }, .kind = .strip },
        .{ .words = &.{ "cc", "-g", "-O2", "-o", "p", "a.o", "-Wl,--strip-debug" }, .kind = .strip },
        .{ .words = &.{ "cc", "-Os", "-o", "p", "a.o" }, .kind = .small },
        .{ .words = &.{ "cc", "-Oz", "-o", "p", "a.o", "-Wl,--strip-debug" }, .kind = .small },
        // not strip: a -Wl, word that only contains the letters
        .{ .words = &.{ "cc", "-O2", "-o", "p", "a.o", "-Wl,-soname,libs.so" }, .kind = .fast },
    };
    for (cases) |case| try testing.expectEqual(case.kind, kindOf(case.words));
}

test "warmFor: links only, with R's target and CPU; none when build-lib could not name the CPU" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const w = (try warmFor(c, &.{ "cc", "-fno-sanitize=undefined", "-mcpu=baseline", "-g0", "-target", "x86_64-linux-gnu.2.17", "-O2", "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug" })).?;
    try testing.expectEqualStrings("x86_64-linux-gnu.2.17", w.target);
    try testing.expectEqualStrings("baseline", w.cpu.?);
    try testing.expectEqual(Kind.strip, w.kind);
    // the caller's -mcpu after rzig's; --target=
    const w2 = (try warmFor(c, &.{ "cc", "-mcpu=baseline", "--target=aarch64-macos.13.0", "-mcpu=apple_m1", "-o", "p", "a.o" })).?;
    try testing.expectEqualStrings("aarch64-macos.13.0", w2.target);
    try testing.expectEqualStrings("apple_m1", w2.cpu.?);
    // -m options that leave the CPU alone
    try testing.expect(try warmFor(c, &.{ "cc", "-target", "x86_64-windows-gnu", "-mwindows", "-municode", "-m64", "-o", "p.exe", "a.o" }) != null);
    try testing.expectEqual(null, (try warmFor(c, &.{ "cc", "-target", "x86_64-windows-gnu", "-o", "p.exe", "a.o" })).?.cpu);
    for ([_][]const []const u8{
        // compiles, queries, no input
        &.{ "cc", "-target", "x86_64-linux-gnu", "-c", "a.c", "-o", "a.o" },
        &.{ "cc", "-target", "x86_64-linux-gnu", "-E", "a.c" },
        &.{ "cc", "-target", "x86_64-linux-gnu", "--version" },
        &.{ "cc", "-target", "x86_64-linux-gnu" },
        // no target; a CPU build-lib cannot be told
        &.{ "cc", "-o", "p", "a.o" },
        &.{ "cc", "-target", "x86_64-linux-gnu", "-march=haswell", "-o", "p", "a.o" },
        &.{ "cc", "-target", "x86_64-linux-gnu", "-mavx2", "-o", "p", "a.o" },
        &.{ "cc", "-target", "x86_64-linux-gnu", "-mno-sse4.2", "-o", "p", "a.o" },
    }) |words| try testing.expectEqual(null, try warmFor(c, words));
}

test "warmFor: linux links of zig's libc++ fill it too; not with -nostdlib++, not on macOS" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const t: []const []const u8 = &.{ "-target", "x86_64-linux-gnu.2.17", "-O2", "-shared", "-o", "p.so", "a.o" };
    try testing.expect((try warmFor(c, try mem.concat(c.arena, []const u8, &.{ &.{"c++"}, t }))).?.cxx);
    try testing.expect((try warmFor(c, try mem.concat(c.arena, []const u8, &.{ &.{"cc"}, t, &.{"-lc++"} }))).?.cxx);
    try testing.expect(!(try warmFor(c, try mem.concat(c.arena, []const u8, &.{ &.{"cc"}, t }))).?.cxx);
    try testing.expect(!(try warmFor(c, try mem.concat(c.arena, []const u8, &.{ &.{ "c++", "-nostdlib++" }, t }))).?.cxx);
    // a libc++ warm has a marker of its own
    const w = (try warmFor(c, try mem.concat(c.arena, []const u8, &.{ &.{"c++"}, t }))).?;
    var plain = w;
    plain.cxx = false;
    try testing.expect(!mem.eql(u8, &key(&.{"zig"}, w), &key(&.{"zig"}, plain)));
    c.target.os = .macos;
    try testing.expect(!(try warmFor(c, try mem.concat(c.arena, []const u8, &.{ &.{"c++"}, t }))).?.cxx);
}

test "buildLibArgs: the same target, CPU and kind, one job, libc, a shared library" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try expectArgs(
        &.{ "build-lib", "-dynamic", "-lc", "-j1", "-target", "x86_64-linux-gnu.2.17", "-mcpu=baseline", "-OReleaseFast", "-fstrip", "-femit-bin=/l/w.lib", "/l/w.c" },
        try buildLibArgs(&f.ctx, .{ .target = "x86_64-linux-gnu.2.17", .cpu = "baseline", .kind = .strip }, "/l/w.c", "/l/w.lib"),
    );
    try expectArgs(
        &.{ "build-lib", "-dynamic", "-lc", "-j1", "-target", "x86_64-windows-gnu", "-OReleaseSmall", "-femit-bin=o", "s" },
        try buildLibArgs(&f.ctx, .{ .target = "x86_64-windows-gnu", .cpu = null, .kind = .small }, "s", "o"),
    );
    // libc++: all jobs
    try expectArgs(
        &.{ "build-lib", "-dynamic", "-lc", "-lc++", "-target", "x86_64-linux-gnu.2.17", "-mcpu=baseline", "-OReleaseFast", "-femit-bin=o", "s" },
        try buildLibArgs(&f.ctx, .{ .target = "x86_64-linux-gnu.2.17", .cpu = "baseline", .kind = .fast, .cxx = true }, "s", "o"),
    );
    try expectArgs(&.{"-ODebug"}, Kind.debug.options());
    try expectArgs(&.{"-OReleaseFast"}, Kind.fast.options());
}

test "prewarm: one fill per kind and zig, its marker; a fill that fails leaves no marker; a link a lock holds waits, then goes on" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // /bin/sh stand-in for zig
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const zc = f.path("zc");
    // a zig that records its arguments, its cache and its directory, and
    // writes the library build-lib names
    const log = f.path("calls");
    const fake = f.path("zig");
    try f.write("zig", f.fmt(
        \\#!/bin/sh
        \\echo "$ZIG_GLOBAL_CACHE_DIR $ZIG_LOCAL_CACHE_DIR $*" >> '{s}'
        \\for a; do case $a in -femit-bin=*) : > "${{a#-femit-bin=}}";; esac; done
        \\[ -z "$RZIG_FAKE_FAIL" ]
        \\
    , .{log}), .fromMode(0o755));
    const link: []const []const u8 = &.{ "cc", "-mcpu=baseline", "-target", "x86_64-linux-gnu.2.17", "-O2", "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug" };
    prewarm(c, &.{fake}, link, zc, false);
    prewarm(c, &.{fake}, link, zc, false);
    // one fill; the marker names its arguments; no lock left
    const calls = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    try testing.expectEqual(1, mem.count(u8, calls, "\n"));
    try testing.expect(mem.startsWith(u8, calls, f.fmt("{s} {s} build-lib -dynamic -lc -j1 -target x86_64-linux-gnu.2.17 -mcpu=baseline -OReleaseFast -fstrip -femit-bin=", .{ zc, zc })));
    var markers = try Io.Dir.cwd().openDir(c.io, f.path("zc/" ++ warm_dir), .{ .iterate = true });
    defer markers.close(c.io);
    var it = markers.iterate();
    var n: usize = 0;
    while (try it.next(c.io)) |e| {
        try testing.expect(!mem.endsWith(u8, e.name, ".lock"));
        n += 1;
    }
    try testing.expectEqual(1, n);
    // another kind fills again; a compile none
    prewarm(c, &.{fake}, &.{ "cc", "-target", "x86_64-linux-gnu.2.17", "-Os", "-o", "p", "a.o" }, zc, false);
    prewarm(c, &.{fake}, &.{ "cc", "-target", "x86_64-linux-gnu.2.17", "-c", "a.c", "-o", "a.o" }, zc, false);
    const calls2 = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    try testing.expectEqual(2, mem.count(u8, calls2, "\n"));
    try testing.expect(mem.find(u8, calls2, "-OReleaseSmall") != null);
    // a failing fill: no marker, a note under RZIG_TRACE, tried again next time
    try f.env.put("RZIG_FAKE_FAIL", "1");
    const debug_link: []const []const u8 = &.{ "cc", "-target", "x86_64-linux-gnu.2.17", "-o", "p", "a.o" };
    prewarm(c, &.{fake}, debug_link, zc, true);
    try testing.expect(mem.find(u8, f.takeWarnings(), "not filled by rzig (BuildLibFailed)") != null);
    _ = f.env.swapRemove("RZIG_FAKE_FAIL");
    prewarm(c, &.{fake}, debug_link, zc, false);
    const calls3 = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    try testing.expectEqual(2, mem.count(u8, calls3, "-ODebug"));
    // another job's lock: this one waits, then goes on without a fill
    const fast_link: []const []const u8 = &.{ "cc", "-target", "x86_64-linux-gnu.2.17", "-O2", "-o", "p", "a.o" };
    const k = key(&.{fake}, (try warmFor(c, fast_link)).?);
    try Io.Dir.cwd().createDirPath(c.io, f.fmt("{s}/{s}/{s}.lock", .{ zc, warm_dir, &k }));
    try testing.expectError(error.WaitedTooLong, prewarmWaiting(c, &.{fake}, fast_link, zc, false, 2 * poll_ms));
    const calls4 = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    try testing.expectEqualStrings(calls3, calls4);
    // its marker appears while this job waits: no fill of its own
    try Io.Dir.cwd().writeFile(c.io, .{ .sub_path = f.fmt("{s}/{s}/{s}", .{ zc, warm_dir, &k }), .data = "" });
    try prewarmWaiting(c, &.{fake}, fast_link, zc, false, 2 * poll_ms);
    const calls5 = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    try testing.expectEqualStrings(calls4, calls5);
}

test "prewarm: a C++ link fills compiler_rt single-job, then libc++ in /, once" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // /bin/sh stand-in for zig
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const zc = f.path("zc");
    const log = f.path("calls");
    // a zig that records its directory too
    const fake = f.path("zig");
    try f.write("zig", f.fmt(
        \\#!/bin/sh
        \\echo "$PWD $*" >> '{s}'
        \\for a; do case $a in -femit-bin=*) : > "${{a#-femit-bin=}}";; esac; done
        \\
    , .{log}), .fromMode(0o755));
    const link: []const []const u8 = &.{ "c++", "-mcpu=baseline", "-target", "x86_64-linux-gnu.2.17", "-O2", "-shared", "-o", "p.so", "a.o" };
    prewarm(c, &.{fake}, link, zc, false);
    prewarm(c, &.{fake}, link, zc, false);
    const calls = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    var lines = mem.splitScalar(u8, mem.trimEnd(u8, calls, "\n"), '\n');
    const first = lines.next().?;
    const second = lines.next().?;
    try testing.expectEqual(null, lines.next());
    try testing.expect(mem.find(u8, first, " build-lib -dynamic -lc -j1 -target x86_64-linux-gnu.2.17 -mcpu=baseline -OReleaseFast -femit-bin=") != null);
    try testing.expect(mem.startsWith(u8, second, "/ build-lib -dynamic -lc -lc++ -target x86_64-linux-gnu.2.17 -mcpu=baseline -OReleaseFast -femit-bin="));
    // a C link of the same kind after it: filled already
    prewarm(c, &.{fake}, &.{ "cc", "-mcpu=baseline", "-target", "x86_64-linux-gnu.2.17", "-O2", "-shared", "-o", "q.so", "b.o" }, zc, false);
    const calls2 = try Io.Dir.cwd().readFileAlloc(c.io, log, c.arena, .limited(1 << 16));
    try testing.expectEqualStrings(calls, calls2);
}
