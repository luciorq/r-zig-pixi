//! A caller's platform in LLVM's or Rust's words (b15-stress ST4,
//! decision U-S2 b). Under R CMD, R's environment makes R's compilers
//! the C and C++ compilers of cc-rs (a Rust crate's build script compiling
//! its C and C++: CC_<target>, CXX_<target>, AR_<target>) and, on linux
//! and macOS, cargo's linker (CARGO_TARGET_<TARGET>_LINKER, which links
//! build scripts and proc-macros; build.zig's rustEnv), so a Rust package
//! needs no second C toolchain. cc-rs gives a compiler it detects as clang
//! (zig cc is one to it) `--target=<LLVM triple>`, from its own table:
//! x86_64-unknown-linux-gnu, arm64-apple-macosx, x86_64-pc-windows-gnu
//! (gnullvm's too). zig reads the triple as its own <arch>-<os>-<abi> and
//! stops: "unable to parse target query 'x86_64-unknown-linux-gnu':
//! UnknownOperatingSystem" (tok's esaxx and oniguruma on delta,
//! 2026-11-30), "unknown architecture: 'arm64'" (omicron, the same day).
//! rzig puts R's own -target first (target.zig), so a triple that names
//! R's platform is dropped; one that names another platform stops the
//! command with a message (R's packages are built for R's platform; zig
//! could not have parsed the triple either). Any other -target (zig's own
//! spelling, x86_64-windows-msvc) is the caller's, as before: zig takes
//! the last one. rustc's macOS link words (`-arch arm64`,
//! `-mmacosx-version-min=`, `-nodefaultlibs -lSystem`, `-Wl,-dead_strip`)
//! zig takes as they are (omicron: a compile and a link with `-arch
//! arm64`, and tok's build scripts linked through rzig, 2026-11-30), so
//! they need no rule. On linux-aarch64 rustc links every build script with
//! `-Wl,--fix-cortex-a53-843419` (the Cortex-A53 erratum's linker fix),
//! which zig's linker refuses: "unsupported linker arg", gifski's and
//! tok's build scripts (delta, docker linux/arm64, both zigs,
//! 2026-11-30). rzig drops that word: it only links cargo's build scripts
//! and proc-macros, programs that run once on the build machine, and R's
//! own link of the package's shared object never had it.
const std = @import("std");
const mem = std.mem;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const target = @import("target.zig");
const Args = cmdline.Args;

/// The vendors of LLVM's and Rust's triples for the six platforms
/// (x86_64-unknown-linux-gnu, aarch64-apple-darwin, arm64-apple-macosx,
/// x86_64-pc-windows-gnu, x86_64-w64-mingw32), which no zig target query
/// has in its second place.
const vendors = std.StaticStringMap(void).initComptime(.{ .{"unknown"}, .{"pc"}, .{"apple"}, .{"w64"} });

/// Whether `triple` (arch-vendor-os[-env]) names R's platform: true, it
/// does; false, another one; null, it is no LLVM or Rust triple (a zig
/// target query, left to zig).
fn ownTriple(ctx: *const Ctx, triple: []const u8) ?bool {
    var it = mem.splitScalar(u8, triple, '-');
    const arch = it.next() orelse return null;
    const vendor = it.next() orelse return null;
    const os = it.next() orelse return null;
    const env = it.next() orelse "";
    if (!vendors.has(vendor)) return null;
    const a: target.Arch = if (mem.eql(u8, arch, "x86_64"))
        .x86_64
    else if (mem.eql(u8, arch, "aarch64") or mem.eql(u8, arch, "arm64"))
        .aarch64
    else
        return false;
    const o: Ctx.Os = if (mem.eql(u8, os, "linux") and mem.eql(u8, env, "gnu"))
        .linux
    else if (mem.eql(u8, vendor, "apple") and (mem.startsWith(u8, os, "macos") or mem.startsWith(u8, os, "darwin")) and env.len == 0)
        .macos
    else if ((mem.eql(u8, os, "windows") and (mem.eql(u8, env, "gnu") or mem.eql(u8, env, "gnullvm"))) or (mem.eql(u8, os, "mingw32") and env.len == 0))
        .windows
    else
        return false;
    return o == ctx.os and a == ctx.arch;
}

/// The caller's arguments without `--target=<t>`, `--target <t>` and
/// `-target <t>` where <t> is an LLVM or Rust triple of R's platform, and
/// without rustc's `-Wl,--fix-cortex-a53-843419` (module doc).
/// error.OtherPlatform, after a message, when one names another platform.
pub fn ownPlatform(ctx: *Ctx, caller: Args) !Args {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < caller.len) : (i += 1) {
        const x = caller[i];
        if (mem.eql(u8, x, "-Wl,--fix-cortex-a53-843419")) continue;
        const joined = mem.startsWith(u8, x, "--target=");
        const split = (mem.eql(u8, x, "--target") or mem.eql(u8, x, "-target")) and i + 1 < caller.len;
        if (!joined and !split) {
            try out.append(ctx.arena, x);
            continue;
        }
        const value = if (joined) x["--target=".len..] else caller[i + 1];
        const own = ownTriple(ctx, value) orelse {
            try out.append(ctx.arena, x);
            continue;
        };
        if (!own) {
            ctx.warn("cannot compile for {s}: R's packages are built for R's platform ({s})", .{ value, target.zig(ctx.os, ctx.arch) orelse "unknown" });
            return error.OtherPlatform;
        }
        if (split) i += 1;
    }
    return out.items;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");
const expectArgs = testutil.expectArgs;

test "cc-rs's --target=<LLVM triple> of R's platform dropped, every OS and arch" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const cases = [_]struct { os: Ctx.Os, arch: target.Arch, triples: []const []const u8 }{
        .{ .os = .linux, .arch = .x86_64, .triples = &.{"x86_64-unknown-linux-gnu"} },
        .{ .os = .linux, .arch = .aarch64, .triples = &.{"aarch64-unknown-linux-gnu"} },
        .{ .os = .macos, .arch = .x86_64, .triples = &.{ "x86_64-apple-macosx", "x86_64-apple-darwin", "x86_64-apple-macosx10.13.0" } },
        .{ .os = .macos, .arch = .aarch64, .triples = &.{ "arm64-apple-macosx", "aarch64-apple-darwin", "arm64-apple-macosx11.0.0" } },
        .{ .os = .windows, .arch = .x86_64, .triples = &.{ "x86_64-pc-windows-gnu", "x86_64-pc-windows-gnullvm", "x86_64-w64-mingw32" } },
        .{ .os = .windows, .arch = .aarch64, .triples = &.{ "aarch64-pc-windows-gnu", "aarch64-pc-windows-gnullvm", "aarch64-w64-mingw32" } },
    };
    for (cases) |k| for (k.triples) |t| {
        c.os = k.os;
        c.arch = k.arch;
        // cc-rs's compile (esaxx's, tok), and the split forms
        try expectArgs(
            &.{ "-O3", "-ffunction-sections", "-fPIC", "-std=c++11", "-c", "esaxx.cpp", "-o", "esaxx.o" },
            try ownPlatform(c, &.{ "-O3", "-ffunction-sections", "-fPIC", f.fmt("--target={s}", .{t}), "-std=c++11", "-c", "esaxx.cpp", "-o", "esaxx.o" }),
        );
        try expectArgs(&.{ "-c", "a.c" }, try ownPlatform(c, &.{ "-target", t, "-c", "a.c" }));
        try expectArgs(&.{ "-c", "a.c" }, try ownPlatform(c, &.{ "-c", "a.c", "--target", t }));
    };
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "a triple of another platform stops, with a message" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    c.arch = .x86_64;
    for ([_][]const u8{ "aarch64-unknown-linux-gnu", "x86_64-unknown-linux-musl", "x86_64-pc-windows-gnu", "wasm32-unknown-unknown", "i686-unknown-linux-gnu", "x86_64-apple-darwin" }) |t| {
        try testing.expectError(error.OtherPlatform, ownPlatform(c, &.{ f.fmt("--target={s}", .{t}), "-c", "a.c" }));
        const w = f.takeWarnings();
        try testing.expect(mem.find(u8, w, f.fmt("cannot compile for {s}: R's packages are built for R's platform (x86_64-linux-gnu.", .{t})) != null);
    }
}

test "rustc's linux-aarch64 link word -Wl,--fix-cortex-a53-843419 dropped" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    c.arch = .aarch64;
    // rustc's link of a build script (gifski's rayon-core, docker linux/arm64)
    try expectArgs(
        &.{ "/t/symbols.o", "-Wl,--as-needed", "-lgcc_s", "-o", "build_script_build", "-Wl,--gc-sections", "-pie", "-nodefaultlibs" },
        try ownPlatform(c, &.{ "-Wl,--fix-cortex-a53-843419", "/t/symbols.o", "-Wl,--as-needed", "-lgcc_s", "-o", "build_script_build", "-Wl,--gc-sections", "-pie", "-nodefaultlibs" }),
    );
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "zig's own target queries, rustc's macOS link words and other words: the caller's, unchanged" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    for ([_]Args{
        &.{ "-target", "x86_64-windows-msvc", "-c", "a.c" },
        &.{ "--target=aarch64-linux-gnu", "-c", "a.c" },
        &.{ "-target", "native", "-c", "a.c" },
        &.{ "-c", "a.c", "-target" },
        &.{ "-Xlinker", "--target=x", "-o", "a.out" },
        // rustc's link of a build script on macOS (omicron)
        &.{ "/t/symbols.o", "-arch", "arm64", "-mmacosx-version-min=11.0.0", "-o", "build_script_build", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" },
    }) |args| try expectArgs(args, try ownPlatform(c, args));
    try testing.expectEqualStrings("", f.takeWarnings());
}
