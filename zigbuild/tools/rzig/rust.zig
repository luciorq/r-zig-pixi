//! Rust under R CMD: rzig is cargo's linker and cc-rs's C and C++
//! compiler and archiver for R's platform, on every OS (b15-langs,
//! decisions Q1 A, Q2 A, Q3 A; first form b15-stress ST4). R's
//! environment (build.zig's rustEnv: etc/Renviron on unix,
//! etc/Rcmd_environ on Windows) names rzig in cargo's
//! CARGO_TARGET_<TRIPLE>_LINKER (build scripts, proc-macros, a cdylib such
//! as rextendr's rust_source()) and in cc-rs's CC_<triple>, CXX_<triple>
//! and AR_<triple> (a crate's C and C++ compiled by its build script), so
//! a Rust package needs no second C toolchain. R's own link of the
//! package's shared object (the crate's static library in PKG_LIBS) was
//! always rzig's. This file takes what zig cannot from those callers.
//!
//! Every OS:
//!   - cc-rs gives a compiler it detects as clang (zig cc is one to it)
//!     `--target=<LLVM triple>`, from its own table:
//!     x86_64-unknown-linux-gnu, arm64-apple-macosx, x86_64-pc-windows-gnu
//!     (gnullvm's too). zig reads the triple as its own <arch>-<os>-<abi>
//!     and stops: "unable to parse target query
//!     'x86_64-unknown-linux-gnu': UnknownOperatingSystem" (tok's esaxx
//!     and oniguruma on delta, 2026-11-30), "unknown architecture:
//!     'arm64'" (omicron, the same day). rzig puts R's own -target first
//!     (target.zig), so a triple that names R's platform is dropped; one
//!     that names another platform stops the command with a message (R's
//!     packages are built for R's platform; zig could not have parsed the
//!     triple either). A triple of four words is LLVM's whatever its vendor
//!     (conda-forge's x86_64-conda-linux-gnu, a distribution's
//!     x86_64-redhat-linux-gnu): no zig target query has four. The words
//!     after -Xlinker, -Xclang and the other -X<tool> options are that
//!     tool's, never the driver's -target or -arch (final review RZ-3,
//!     RZ-6). tok and string2path ask for x86_64-pc-windows-gnu
//!     on Windows on ARM too (b15-langs F29), and stop at cc-rs's first
//!     compile, not at R's link. Any other -target (zig's own spelling,
//!     x86_64-windows-msvc) is the caller's, as before: zig takes the last.
//!   - `-Wl,-O<n>` (rustc at opt-level 2 and 3): zig takes it and warns
//!     "ignoring deprecated linker optimization setting" (zig 0.17.1
//!     main.zig), which rustc 1.100 shows as a warning; dropped, as
//!     cargo-zigbuild does.
//!   - rustc's response file (`@<tmpdir>/linker-arguments`, when the link
//!     line is too long to start; Windows' limit is 32,767 characters):
//!     one argument per line, `\` and space escaped with `\`. zig reads
//!     response files with Windows' rules (`\` literal unless before a
//!     quote), so `C:\\x` stays doubled and an escaped space splits a
//!     word, and rzig's rules would not see the words inside. rzig reads
//!     it as rustc wrote it, applies every rule, and hands zig the result
//!     in a response file of its own beside rustc's (rustc removes its
//!     tmpdir after the link), as cargo-zigbuild does; a path with a `'`,
//!     which zig's reader cannot give back, relative to the directory zig
//!     runs in (repack). Seen on kappa: a long cdylib link, both rustup
//!     hosts, both zigs (b15-langs F25).
//!
//! macOS: rustc links with `-arch <arm64|x86_64>`. zig ignores it on a
//! link, but on a compile clang's driver lets -arch override the target's
//! arch, so rzig drops an -arch of R's arch and stops at another (a
//! universal or Rosetta-crossed build). Its `-mmacosx-version-min=` zig
//! ignores on a link: rzig's target says R's floor (darwin.zig), so a
//! build script, a proc-macro and a cdylib get minos 13.0 as packages do,
//! and R's environment sets MACOSX_DEPLOYMENT_TARGET to the same for
//! rustc's own objects and cc-rs's flags (b15-langs F3, F6). Its other
//! words (`-nodefaultlibs -lSystem -lm`, `-Wl,-dead_strip`, `-dynamiclib`,
//! `-Wl,-exported_symbols_list,<f>`) zig 0.17.1 takes.
//!
//! linux-aarch64: rustc passes `-Wl,--fix-cortex-a53-843419` (the
//! Cortex-A53 erratum's linker fix) on every link it makes: build
//! scripts, proc-macros and cdylibs, the library R loads from
//! rextendr::rust_source() among them (b15-langs results, "aarch64
//! Cortex-A53 word"). zig's linker refuses it: "unsupported linker arg"
//! (gifski's and tok's build scripts, delta, docker linux/arm64, both
//! zigs, 2026-11-30). Dropped, as zig has no such fix: no zig link in R
//! gets it, R's own and every package's included (final review RZ-5).
//! linux-x86_64's dist rustc adds
//! `-fuse-ld=lld -B<sysroot>/.../gcc-ld` (self-contained lld): clang
//! options zig ignores on a link; rzig leaves them. Its `-lgcc_s` is the
//! environment's libgcc_s.so.1 (libstdcxx.zig); the package's own .so
//! never names it (b15-langs F10: its `_Unwind_*` bind to the libgcc_s
//! libR loads).
//!
//! Windows, rustc's windows-gnu (rustup's x86_64-pc-windows-gnu host) and
//! gnullvm (x86_64- and aarch64-pc-windows-gnullvm) link lines (rustc
//! 1.100.0 compiler/rustc_target/src/spec/base/windows_gnu.rs and
//! windows_gnullvm.rs; b15-langs F16, F17):
//!   - `-lmsvcrt`: dropped. R and zig's MinGW use UCRT; upstream zig has
//!     no msvcrt.def ("unable to find dynamic system library"),
//!     conda-forge's has one and would import msvcrt.dll beside UCRT. The
//!     gnu std's own C symbols (memcmp, memcpy, ... atexit) are all UCRT's.
//!     cargo-zigbuild drops it too (its PR #274).
//!   - `-l:libpthread.a`: dropped. A file query zig serves no file for;
//!     it came with libgcc_eh's posix thread model, which zig's libunwind
//!     does not need.
//!   - `-lgcc_eh`, `-lgcc_s`, `-l:libunwind.a` and gnullvm's
//!     `--unwindlib=libunwind`: `-lunwind`, once: zig's LLVM libunwind,
//!     which has `_GCC_specific_handler` for SEH (Unwind-seh.cpp). zig
//!     0.17.1 already reads -lgcc_eh and -lgcc_s as its libunwind, but
//!     takes `--unwindlib=` as a clang option it ignores on a link, so a
//!     gnullvm link got no unwinder. `-lgcc` stays: both zigs read it as
//!     compiler_rt, which is what libgcc is.
//!   - gnullvm's `-nolibc`: dropped. zig reads it as -nostdlib, which
//!     drops its compiler_rt (cargo-zigbuild's PR #439 adds
//!     -lcompiler_rt back instead); without it zig links its MinGW libc
//!     and compiler_rt as for every R package DLL, and rustc names
//!     mingw32, mingwex, kernel32 and user32 itself.
//!   - `-Wl,--disable-auto-image-base`: dropped. zig warns "auto-image-base
//!     options are unimplemented and ignored" on every windows-gnu link
//!     (zig 0.17.1, both), which rustc shows. cargo-zigbuild drops it too.
//!   - `-Wl,<tmp>/list.def` (a proc-macro's or cdylib's export list):
//!     the .def file as an input, as R's winshlib.mk passes tmp.def. zig
//!     says "unsupported linker arg" for it in -Wl,; cargo-zigbuild drops
//!     it (its PR #208), which exports every global symbol instead.
//!   - `-Wl,-Bdynamic` (around a cdylib's, proc-macro's or build
//!     script's native libraries): windows.libs' rule, zig's
//!     `-Wl,-search_paths_first`, on every link with that word.
//!   - `-lsynchronization`: zig-toolchain-core's lib_words (M-5), the
//!     API set's name, before windows.libs.
//! Its other words zig takes: `-fno-use-linker-plugin`, `-m64`,
//! `-static-libgcc` and `-nodefaultlibs` as clang options a link ignores,
//! `-Wl,--dynamicbase`, `-Wl,--high-entropy-va`, `-Wl,--out-implib=`.
//! Every image these links make imports UCRT's API sets and no
//! msvcrt.dll; rustup gnu's own linker (rust-mingw's gcc) gives msvcrt.dll
//! (b15-langs F18).
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const target = @import("target.zig");
const response = @import("response.zig");
const Args = cmdline.Args;

/// The vendors of LLVM's and Rust's three-word triples for the six
/// platforms (aarch64-apple-darwin, arm64-apple-macosx,
/// x86_64-w64-mingw32), which no zig target query has in its second
/// place, and of the four-word ones cc-rs gives (x86_64-unknown-linux-gnu,
/// x86_64-pc-windows-gnu).
const vendors = std.StaticStringMap(void).initComptime(.{ .{"unknown"}, .{"pc"}, .{"apple"}, .{"w64"} });

/// Whether `triple` (arch-vendor-os[-env]) names R's platform: true, it
/// does; false, another one; null, it is no LLVM or Rust triple (a zig
/// target query, left to zig). Four words are a triple whatever the
/// vendor (x86_64-conda-linux-gnu, x86_64-redhat-linux-gnu): a zig
/// target query has three at most (arch-os-abi).
fn ownTriple(ctx: *const Ctx, triple: []const u8) ?bool {
    var it = mem.splitScalar(u8, triple, '-');
    const arch = it.next() orelse return null;
    const vendor = it.next() orelse return null;
    const os = it.next() orelse return null;
    const env = it.next() orelse "";
    if (it.next() != null) return null;
    if (!vendors.has(vendor) and env.len == 0) return null;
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
    return o == ctx.target.os and a == ctx.target.arch;
}

/// Whether macOS' `-arch <name>` names R's arch.
fn ownArch(ctx: *const Ctx, name: []const u8) bool {
    return switch (ctx.target.arch) {
        .aarch64 => mem.eql(u8, name, "arm64") or mem.eql(u8, name, "aarch64"),
        .x86_64 => mem.eql(u8, name, "x86_64") or mem.eql(u8, name, "x86_64h"),
        .wasm32 => mem.eql(u8, name, "wasm32"),
        .wasm64 => mem.eql(u8, name, "wasm64"),
    };
}

fn otherPlatform(ctx: *Ctx, what: []const u8) error{OtherPlatform} {
    ctx.warn("cannot compile for {s}: R's packages are built for R's platform ({s})", .{ what, target.name(ctx.target.os, ctx.target.arch) orelse "unknown" });
    return error.OtherPlatform;
}

/// The caller's arguments without `--target=<t>`, `--target <t>` and
/// `-target <t>` where <t> is an LLVM or Rust triple of R's platform,
/// without macOS' `-arch <R's arch>`, and without rustc's
/// `-Wl,--fix-cortex-a53-843419` (module doc). error.OtherPlatform,
/// after a message, when a triple or an -arch names another platform.
/// The word after -Xlinker, -Xclang, -Xpreprocessor, -Xassembler and the
/// other -X<tool> options (-Xarch_<arch> too) is that tool's: kept as it
/// is (`-Xlinker -arch -Xlinker x86_64`, final review RZ-3).
pub fn ownPlatform(ctx: *Ctx, caller: Args) !Args {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < caller.len) : (i += 1) {
        const x = caller[i];
        if (mem.startsWith(u8, x, "-X") and (cmdline.takesValue(x) or mem.startsWith(u8, x, "-Xarch_")) and i + 1 < caller.len) {
            try out.appendSlice(ctx.arena, caller[i .. i + 2]);
            i += 1;
            continue;
        }
        if (mem.eql(u8, x, "-Wl,--fix-cortex-a53-843419")) continue;
        if (ctx.target.os == .macos and mem.eql(u8, x, "-arch") and i + 1 < caller.len) {
            if (!ownArch(ctx, caller[i + 1])) return otherPlatform(ctx, try ctx.fmt("-arch {s}", .{caller[i + 1]}));
            i += 1;
            continue;
        }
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
        if (!own) return otherPlatform(ctx, value);
        if (split) i += 1;
    }
    return out.items;
}

/// The unwinder names of rustc's Windows link lines, which become one
/// `-lunwind` (module doc); the caller's own -lunwind counts as one.
const unwinders = std.StaticStringMap(void).initComptime(.{
    .{"-lgcc_eh"}, .{"-lgcc_s"}, .{"-l:libunwind.a"}, .{"--unwindlib=libunwind"}, .{"-lunwind"},
});

/// Words of rustc's Windows link lines that are dropped (module doc).
const windows_dropped = std.StaticStringMap(void).initComptime(.{
    .{"-lmsvcrt"}, .{"-l:libpthread.a"}, .{"-nolibc"}, .{"-Wl,--disable-auto-image-base"},
});

/// `-Wl,<file>.def`, one -Wl, item: the file, an input (module doc).
fn wlDefFile(x: []const u8) ?[]const u8 {
    const v = cmdline.flagValue(x, "-Wl,") orelse return null;
    if (mem.findScalar(u8, v, ',') != null or v[0] == '-') return null;
    if (v.len < 5 or !std.ascii.eqlIgnoreCase(v[v.len - 4 ..], ".def")) return null;
    return v;
}

/// `-Wl,-O<digits>`, rustc's linker optimization level (module doc).
fn wlOptLevel(x: []const u8) bool {
    const v = cmdline.flagValue(x, "-Wl,-O") orelse return false;
    for (v) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// A link's arguments with rustc's words rewritten (module doc): every
/// OS `-Wl,-O<n>` dropped; Windows the CRT, thread and unwinder libraries,
/// -nolibc and the export list's -Wl,. A compile is left as it is.
pub fn linkWords(ctx: *Ctx, args: Args) !Args {
    if (cmdline.compileOnly(args)) return args;
    var out: std.ArrayList([]const u8) = .empty;
    var unwind = false;
    for (args) |x| {
        if (wlOptLevel(x)) continue;
        if (ctx.target.os == .windows) {
            if (windows_dropped.has(x)) continue;
            if (unwinders.has(x)) {
                if (!unwind) try out.append(ctx.arena, "-lunwind");
                unwind = true;
                continue;
            }
            if (wlDefFile(x)) |d| {
                try out.append(ctx.arena, d);
                continue;
            }
        }
        try out.append(ctx.arena, x);
    }
    return out.items;
}

/// The base name of rustc's response file, in its temporary directory.
const response_name = "linker-arguments";

/// The caller's arguments with rustc's response file read in place
/// (module doc), and the response file to write zig's command into, or
/// the arguments as they were and null.
pub const Expanded = struct { args: Args, file: ?[]const u8 = null };

pub fn expandResponse(ctx: *Ctx, caller: Args) !Expanded {
    for (caller, 0..) |x, i| {
        if (x.len < 2 or x[0] != '@') continue;
        const path = x[1..];
        const base = path[if (mem.findLastAny(u8, path, "/\\")) |s| s + 1 else 0..];
        if (!mem.eql(u8, base, response_name)) continue;
        const text = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.arena, .limited(64 * 1024 * 1024)) catch continue;
        const words = try gnuLines(ctx.arena, text);
        return .{
            .args = try mem.concat(ctx.arena, []const u8, &.{ caller[0..i], words, caller[i + 1 ..] }),
            .file = try ctx.fmt("{s}.rzig", .{path}),
        };
    }
    return .{ .args = caller };
}

/// rustc's response file's words: one per line, a `\` before any
/// character taking it as it is (rustc escapes `\` and space).
fn gnuLines(a: mem.Allocator, text: []const u8) !Args {
    var out: std.ArrayList([]const u8) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var w: std.ArrayList(u8) = try .initCapacity(a, line.len);
        var j: usize = 0;
        while (j < line.len) : (j += 1) {
            if (line[j] == '\\' and j + 1 < line.len) j += 1;
            w.appendAssumeCapacity(line[j]);
        }
        try out.append(a, w.items);
    }
    return out.items;
}

/// zig's command (`cc`/`c++` first) with the rest in `file`, as zig reads
/// a response file (response.Words: `"` quotes, backslashes doubled only
/// before a quote). zig's reader takes a `'` for a quote and gives none
/// back (response.rspText), so a word with an absolute path that holds
/// one (C:\Users\O'Brien\...: the user's TEMP, where rustc's tmpdir and
/// symbols.o are, and rustup's toolchain) names it relative to the
/// directory rzig and zig run in, as rzig build's objects.rsp does
/// (response.rspName): a `'` in the part the two share drops out
/// (`relativeWord`). The command as it was, with a warning, when a word
/// keeps a `'` (a path on another drive, below no shared `'`, or a word
/// that is no path) or the file cannot be written: rustc wrote a response
/// file because the command line was too long to start, so zig's may
/// fail to start too, and the warning says why.
pub fn repack(ctx: *Ctx, argv: Args, file: []const u8) !Args {
    var text: std.ArrayList(u8) = .empty;
    var cwd: ?[]const u8 = null;
    for (argv[1..]) |word| {
        var w = word;
        if (mem.findScalar(u8, w, '\'') != null) {
            if (cwd == null) cwd = Io.Dir.cwd().realPathFileAlloc(ctx.io, ".", ctx.arena) catch "";
            w = try relativeWord(ctx, cwd.?, w);
        }
        if (mem.findScalar(u8, w, '\'') != null) {
            ctx.warn("rustc's link words go to zig on its command line, which may be too long to start: zig's response file cannot hold a ' ({s})", .{word});
            return argv;
        }
        try text.append(ctx.arena, '"');
        var backslashes: usize = 0;
        for (w) |c| {
            if (c == '\\') {
                backslashes += 1;
                continue;
            }
            @memset(try text.addManyAsSlice(ctx.arena, if (c == '"') 2 * backslashes + 1 else backslashes), '\\');
            backslashes = 0;
            try text.append(ctx.arena, c);
        }
        @memset(try text.addManyAsSlice(ctx.arena, 2 * backslashes), '\\');
        try text.appendSlice(ctx.arena, "\"\n");
    }
    Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = file, .data = text.items }) catch |err| {
        ctx.warn("rustc's link words go to zig on its command line, which may be too long to start: cannot write {s}: {t}", .{ file, err });
        return argv;
    };
    return ctx.arena.dupe([]const u8, &.{ argv[0], try ctx.fmt("@{s}", .{file}) });
}

/// The options before a path in the words of rustc's and rzig's links
/// (`-L <dir>` is two words, the path one of them; rustc's
/// `-Wl,--out-implib=`; rzig's `-Xlinker --out-implib=`).
const path_options = [_][]const u8{ "", "-L", "-I", "--out-implib=", "-Wl,--out-implib=" };

/// `w` with the absolute path it is, or has after one of path_options,
/// relative to `cwd` (response.rspName: `./` or `../` first, `/` on
/// Windows; still absolute on another drive); `w` itself otherwise, or
/// with no `cwd`.
fn relativeWord(ctx: *Ctx, cwd: []const u8, w: []const u8) ![]const u8 {
    if (cwd.len == 0) return w;
    for (path_options) |o| {
        if (!mem.startsWith(u8, w, o) or !std.fs.path.isAbsolute(w[o.len..])) continue;
        return ctx.fmt("{s}{s}", .{ o, try response.rspName(ctx.arena, ctx.env, cwd, w[o.len..]) });
    }
    return w;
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
        // any vendor's four words (final review RZ-6): a distribution's,
        // conda-forge's own (target.flang's)
        .{ .os = .linux, .arch = .x86_64, .triples = &.{ "x86_64-unknown-linux-gnu", "x86_64-pc-linux-gnu", "x86_64-conda-linux-gnu", "x86_64-redhat-linux-gnu" } },
        .{ .os = .linux, .arch = .aarch64, .triples = &.{ "aarch64-unknown-linux-gnu", "aarch64-conda-linux-gnu" } },
        .{ .os = .macos, .arch = .x86_64, .triples = &.{ "x86_64-apple-macosx", "x86_64-apple-darwin", "x86_64-apple-macosx10.13.0" } },
        .{ .os = .macos, .arch = .aarch64, .triples = &.{ "arm64-apple-macosx", "aarch64-apple-darwin", "arm64-apple-macosx11.0.0" } },
        .{ .os = .windows, .arch = .x86_64, .triples = &.{ "x86_64-pc-windows-gnu", "x86_64-pc-windows-gnullvm", "x86_64-w64-mingw32", "x86_64-w64-windows-gnu" } },
        .{ .os = .windows, .arch = .aarch64, .triples = &.{ "aarch64-pc-windows-gnu", "aarch64-pc-windows-gnullvm", "aarch64-w64-mingw32", "aarch64-w64-windows-gnu" } },
    };
    for (cases) |k| for (k.triples) |t| {
        c.native(k.os);
        c.target.arch = k.arch;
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
    c.target.arch = .x86_64;
    for ([_][]const u8{ "aarch64-unknown-linux-gnu", "x86_64-unknown-linux-musl", "x86_64-pc-windows-gnu", "wasm32-unknown-unknown", "i686-unknown-linux-gnu", "x86_64-apple-darwin", "aarch64-conda-linux-gnu", "x86_64-conda-linux-musl" }) |t| {
        try testing.expectError(error.OtherPlatform, ownPlatform(c, &.{ f.fmt("--target={s}", .{t}), "-c", "a.c" }));
        const w = f.takeWarnings();
        try testing.expect(mem.find(u8, w, f.fmt("cannot compile for {s}: R's packages are built for R's platform (x86_64-linux-gnu)\n", .{t})) != null);
    }
    // Windows on ARM: an x86_64 triple from a package that derives it from
    // WIN or R_ARCH (tok, string2path: x86_64-pc-windows-gnu; survey-rust
    // SR-49)
    c.native(.windows);
    c.target.arch = .aarch64;
    try testing.expectError(error.OtherPlatform, ownPlatform(c, &.{ "--target=x86_64-pc-windows-gnu", "-c", "a.c" }));
    try testing.expect(mem.find(u8, f.takeWarnings(), "(aarch64-windows-gnu)") != null);
}

test "rustc's linux-aarch64 link word -Wl,--fix-cortex-a53-843419 dropped" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    c.target.arch = .aarch64;
    // rustc's link of a build script (gifski's rayon-core, docker linux/arm64)
    try expectArgs(
        &.{ "/t/symbols.o", "-Wl,--as-needed", "-lgcc_s", "-o", "build_script_build", "-Wl,--gc-sections", "-pie", "-nodefaultlibs" },
        try ownPlatform(c, &.{ "-Wl,--fix-cortex-a53-843419", "/t/symbols.o", "-Wl,--as-needed", "-lgcc_s", "-o", "build_script_build", "-Wl,--gc-sections", "-pie", "-nodefaultlibs" }),
    );
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "macOS: -arch of R's arch dropped, compile and link; another arch stops" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    for ([_]struct { arch: target.Arch, own: []const []const u8, other: []const u8 }{
        .{ .arch = .aarch64, .own = &.{ "arm64", "aarch64" }, .other = "x86_64" },
        .{ .arch = .x86_64, .own = &.{ "x86_64", "x86_64h" }, .other = "arm64" },
    }) |k| {
        c.target.arch = k.arch;
        for (k.own) |a| {
            // rustc's link of a build script (omicron, b15-stress F3)
            try expectArgs(
                &.{ "/t/symbols.o", "-mmacosx-version-min=11.0.0", "-o", "build_script_build", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" },
                try ownPlatform(c, &.{ "/t/symbols.o", "-arch", a, "-mmacosx-version-min=11.0.0", "-o", "build_script_build", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" }),
            );
            try expectArgs(&.{ "-c", "a.c" }, try ownPlatform(c, &.{ "-arch", a, "-c", "a.c" }));
        }
        try testing.expectError(error.OtherPlatform, ownPlatform(c, &.{ "-arch", k.other, "-c", "a.c" }));
        try testing.expect(mem.find(u8, f.takeWarnings(), f.fmt("cannot compile for -arch {s}: R's packages are built for R's platform", .{k.other})) != null);
        // a universal build: R's arch, then another
        try testing.expectError(error.OtherPlatform, ownPlatform(c, &.{ "-arch", k.own[0], "-arch", k.other, "-c", "a.c" }));
        _ = f.takeWarnings();
        // the value of -Xlinker and the other -X<tool> options is that
        // tool's, R's arch or another (final review RZ-3)
        for ([_][]const u8{ k.own[0], k.other }) |a| for ([_][]const u8{ "-Xlinker", "-Xclang", "-Xpreprocessor", "-Xassembler", "-Xarch_arm64" }) |xt| {
            const xs: Args = &.{ "-o", "a.out", "a.o", xt, "-arch", xt, a };
            try expectArgs(xs, try ownPlatform(c, xs));
            const xtarget: Args = &.{ "-c", "a.c", xt, "-target", xt, "x86_64-unknown-linux-gnu", xt, "--target=x86_64-pc-windows-gnu" };
            try expectArgs(xtarget, try ownPlatform(c, xtarget));
        };
        // ... and the driver's own word after them is the driver's
        try expectArgs(&.{ "-Xlinker", "-dead_strip", "-c", "a.c" }, try ownPlatform(c, &.{ "-Xlinker", "-dead_strip", "-arch", k.own[0], "-c", "a.c" }));
        try testing.expectError(error.OtherPlatform, ownPlatform(c, &.{ "-Xlinker", "-dead_strip", "-arch", k.other, "-c", "a.c" }));
        _ = f.takeWarnings();
    }
    // linux and Windows: -arch is the caller's (clang ignores it there);
    // a dangling -arch too
    c.native(.linux);
    try expectArgs(&.{ "-arch", "x86_64", "-c", "a.c" }, try ownPlatform(c, &.{ "-arch", "x86_64", "-c", "a.c" }));
    c.native(.macos);
    try expectArgs(&.{ "-c", "a.c", "-arch" }, try ownPlatform(c, &.{ "-c", "a.c", "-arch" }));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "zig's own target queries and other words: the caller's, unchanged" {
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
        &.{ "/t/symbols.o", "-mmacosx-version-min=11.0.0", "-o", "build_script_build", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" },
    }) |args| try expectArgs(args, try ownPlatform(c, args));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "linkWords: rustc's windows-gnu build-script link" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // rustc 1.100.0's x86_64-pc-windows-gnu executable, static std
    // (base/windows_gnu.rs: pre-link, objects, late_link_args, static)
    const rustc: Args = &.{
        "-fno-use-linker-plugin", "-Wl,--dynamicbase",                                                            "-Wl,--disable-auto-image-base", "-m64",                                          "-Wl,--high-entropy-va",
        "C:/t/rustc1/symbols.o",  "C:/p/target/release/build/x/build_script_build-1.build_script_build.0.rcgu.o", "-L",                            "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib", "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/libstd-1.rlib",
        "-lkernel32",             "-lsynchronization",                                                            "-lntdll",                       "-luserenv",                                     "-lws2_32",
        "-ldbghelp",              "-lgcc_eh",                                                                     "-l:libpthread.a",               "-lmsvcrt",                                      "-lmingwex",
        "-lmingw32",              "-lgcc",                                                                        "-lmsvcrt",                      "-lmingwex",                                     "-luser32",
        "-lkernel32",             "-Wl,--nxcompat",                                                               "-nodefaultlibs",                "-o",                                            "C:/p/target/release/build/x/build_script_build-1.exe",
        "-Wl,--gc-sections",      "-Wl,-O1",
    };
    try expectArgs(&.{
        "-fno-use-linker-plugin",                                      "-Wl,--dynamicbase",                                                            "-m64",              "-Wl,--high-entropy-va",
        "C:/t/rustc1/symbols.o",                                       "C:/p/target/release/build/x/build_script_build-1.build_script_build.0.rcgu.o", "-L",                "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib",
        "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/libstd-1.rlib", "-lkernel32",                                                                   "-lsynchronization", "-lntdll",
        "-luserenv",                                                   "-lws2_32",                                                                     "-ldbghelp",         "-lunwind",
        "-lmingwex",                                                   "-lmingw32",                                                                    "-lgcc",             "-lmingwex",
        "-luser32",                                                    "-lkernel32",                                                                   "-Wl,--nxcompat",    "-nodefaultlibs",
        "-o",                                                          "C:/p/target/release/build/x/build_script_build-1.exe",                         "-Wl,--gc-sections",
    }, try linkWords(c, rustc));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "linkWords: rustc's gnullvm proc-macro link, both arches" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    for ([_]target.Arch{ .x86_64, .aarch64 }) |arch| {
        c.target.arch = arch;
        // base/windows_gnullvm.rs: -nolibc --unwindlib=libunwind
        // -static-libgcc, the export list, the import library
        try expectArgs(
            &.{ "-lunwind", "-static-libgcc", "C:/t/rustc2/symbols.o", "C:/p/target/release/deps/serde_derive-1.serde_derive.0.rcgu.o", "C:/t/rustc2/list.def", "-lkernel32", "-lmingw32", "-lmingwex", "-luser32", "-shared", "-Wl,--out-implib=C:/p/target/release/deps/libserde_derive-1.dll.a", "-o", "C:/p/target/release/deps/serde_derive-1.dll" },
            try linkWords(c, &.{ "-nolibc", "--unwindlib=libunwind", "-static-libgcc", "C:/t/rustc2/symbols.o", "C:/p/target/release/deps/serde_derive-1.serde_derive.0.rcgu.o", "-Wl,C:/t/rustc2/list.def", "-lkernel32", "-lmingw32", "-lmingwex", "-lmsvcrt", "-luser32", "-shared", "-Wl,--out-implib=C:/p/target/release/deps/libserde_derive-1.dll.a", "-o", "C:/p/target/release/deps/serde_derive-1.dll" }),
        );
        // the unwinder once, where the first of its names was
        try expectArgs(&.{ "-o", "x.exe", "-lunwind", "a.o" }, try linkWords(c, &.{ "-o", "x.exe", "--unwindlib=libunwind", "a.o", "-l:libunwind.a", "-lunwind", "-lgcc_s" }));
    }
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "linkWords: compiles, other words and other OSes unchanged; -Wl,-O<n> dropped on every link" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        c.native(os);
        // a compile keeps every word
        const compile: Args = &.{ "-c", "a.c", "-o", "a.o", "-lmsvcrt", "-nolibc", "-Wl,-O1" };
        try expectArgs(compile, try linkWords(c, compile));
        try expectArgs(&.{ "-shared", "-o", "p", "a.o", "-Wl,-O", "-Wl,-Ox", "-Wl,-O1,--as-needed" }, try linkWords(c, &.{ "-shared", "-o", "p", "a.o", "-Wl,-O1", "-Wl,-O", "-Wl,-Ox", "-Wl,-O2", "-Wl,-O1,--as-needed" }));
    }
    // linux and macOS: rustc's other words, and the Windows names, kept
    for ([_]Ctx.Os{ .linux, .macos }) |os| {
        c.native(os);
        const l: Args = &.{ "-m64", "-fuse-ld=lld", "-B/rust/lib/rustlib/x86_64-unknown-linux-gnu/bin/gcc-ld", "a.o", "-lgcc_s", "-lgcc_eh", "-lmsvcrt", "-nolibc", "-l:libpthread.a", "-Wl,x.def", "-o", "p" };
        try expectArgs(l, try linkWords(c, l));
    }
    // Windows: a .def that is no single -Wl, item, and options, kept
    c.native(.windows);
    const w: Args = &.{ "-Wl,--output-def,x.def", "-Wl,-s", "-Wl,", "tmp.def", "-lgcc", "-o", "p.dll", "-shared" };
    try expectArgs(w, try linkWords(c, w));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "rustc's response file: read with GNU rules, rewritten, handed to zig in its own" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // rustc's Escape (link.rs): `\` and space escaped, one argument per line
    try f.write("rustcX/linker-arguments",
        \\-nolibc
        \\C:\\Users\\R\ user\\t\\symbols.o
        \\-Wl,C:\\Users\\R\ user\\t\\list.def
        \\-lmsvcrt
        \\--unwindlib=libunwind
        \\-o
        \\C:\\p\\target\\release\\deps\\m-1.dll
        \\
    , .default_file);
    const rsp = f.fmt("@{s}", .{f.path("rustcX/linker-arguments")});
    const e = try expandResponse(c, &.{ "-shared", rsp, "-lkernel32" });
    try expectArgs(&.{ "-shared", "-nolibc", "C:\\Users\\R user\\t\\symbols.o", "-Wl,C:\\Users\\R user\\t\\list.def", "-lmsvcrt", "--unwindlib=libunwind", "-o", "C:\\p\\target\\release\\deps\\m-1.dll", "-lkernel32" }, e.args);
    try testing.expectEqualStrings(f.path("rustcX/linker-arguments.rzig"), e.file.?);
    // zig's command in a file zig reads back word for word (response.zig),
    // a word with a quote and one that ends in a backslash too
    const zig_argv: Args = &.{ "cc", "-target", "x86_64-windows-gnu", "C:\\Users\\R user\\t\\list.def", "-DX=\"a b\"", "C:\\dir\\", "-lunwind" };
    const packed_argv = try repack(c, zig_argv, e.file.?);
    try expectArgs(&.{ "cc", f.fmt("@{s}", .{e.file.?}) }, packed_argv);
    try expectArgs(zig_argv[1..], try response.expand(c, packed_argv[1..]));
    // a word that keeps a single quote (no path; a path below this
    // directory's, the `'` in the part not shared), or a file that cannot
    // be written: the command as it was, no file, and a warning that says
    // why
    for ([_][]const u8{ "-DX='a'", f.path("rustcX/O'Brien/symbols.o") }) |q| {
        const quoted: Args = &.{ "cc", "a.o", q };
        try expectArgs(quoted, try repack(c, quoted, f.path("rustcX/q.rzig")));
        try testing.expect(!c.isFile(f.path("rustcX/q.rzig")));
        try testing.expectEqualStrings(f.fmt("rzig-test: rustc's link words go to zig on its command line, which may be too long to start: zig's response file cannot hold a ' ({s})\n", .{q}), f.takeWarnings());
    }
    try expectArgs(zig_argv, try repack(c, zig_argv, f.path("rustcW/none/x.rzig")));
    try testing.expect(mem.find(u8, f.takeWarnings(), f.fmt("rzig-test: rustc's link words go to zig on its command line, which may be too long to start: cannot write {s}: ", .{f.path("rustcW/none/x.rzig")})) != null);
    // another response file, or a missing one: left to zig
    for ([_][]const u8{ f.fmt("@{s}", .{f.path("rustcX/objects.rsp")}), f.fmt("@{s}", .{f.path("rustcY/linker-arguments")}), "@" }) |x| {
        const o = try expandResponse(c, &.{ "-o", "p", x });
        try expectArgs(&.{ "-o", "p", x }, o.args);
        try testing.expect(o.file == null);
    }
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "relativeWord: a path with a ' relative to the directory zig runs in, bare or after an option; other words as they are" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // the build below the user's home (TEMP), and rustup's toolchain in
    // the same home: the `'` drops out (response.rspName's cases)
    const cases: []const [3][]const u8 = if (@import("builtin").os.tag == .windows) &.{
        .{ "C:\\Users\\O'Brien\\pkg\\src", "C:/Users/O'Brien/pkg/src/target/release/deps/m-1.m.0.rcgu.o", "./target/release/deps/m-1.m.0.rcgu.o" },
        .{ "C:\\Users\\O'Brien\\pkg\\src", "C:/Users/O'Brien/pkg/.rzig/obj/0/a.o", "../.rzig/obj/0/a.o" },
        .{ "C:\\Users\\O'Brien\\pkg\\src", "-LC:/Users/O'Brien/pkg/.rustup/lib", "-L../.rustup/lib" },
        .{ "C:\\Users\\O'Brien\\pkg\\src", "-Wl,--out-implib=C:/Users/O'Brien/pkg/src/target/libm-1.dll.a", "-Wl,--out-implib=./target/libm-1.dll.a" },
        // another drive: absolute, so the `'` stays
        .{ "C:\\Users\\O'Brien\\pkg\\src", "D:/O'Brien/a.o", "D:/O'Brien/a.o" },
    } else &.{
        .{ "/home/O'Brien/pkg/src", "/home/O'Brien/pkg/src/target/release/deps/m-1.m.0.rcgu.o", "./target/release/deps/m-1.m.0.rcgu.o" },
        .{ "/home/O'Brien/pkg/src", "/home/O'Brien/pkg/.rzig/obj/0/a.o", "../.rzig/obj/0/a.o" },
        .{ "/home/O'Brien/pkg/src", "-L/home/O'Brien/.rustup/lib", "-L../../.rustup/lib" },
        .{ "/home/O'Brien/pkg/src", "--out-implib=/home/O'Brien/pkg/src/target/b-1.exe.rzig.lib", "--out-implib=./target/b-1.exe.rzig.lib" },
        // a `'` the two do not share stays
        .{ "/home/me/src", "/home/O'Brien/t/a.o", "../../O'Brien/t/a.o" },
    };
    for (cases) |k| try testing.expectEqualStrings(k[2], try relativeWord(c, k[0], k[1]));
    // no path, a relative one, or no current directory: as it is
    for ([_][]const u8{ "-DX='a'", "-lkernel32", "O'Brien/a.o", "-L" }) |w| try testing.expectEqualStrings(w, try relativeWord(c, cases[0][0], w));
    try testing.expectEqualStrings(cases[1][1], try relativeWord(c, "", cases[1][1]));
}
