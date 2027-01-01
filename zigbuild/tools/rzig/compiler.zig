//! zig-cc and zig-cxx (gcc.exe and g++.exe on Windows), and zig-fc's
//! shared links (fortran.zig): what the bash shims did to the caller's
//! arguments, in their order, and the flags of the environments a package
//! compiles against (environment.zig), which Makeconf's CPPFLAGS and
//! LDFLAGS carried before F3b. The steps every OS shares are here; the
//! macOS and Windows ones are darwin.zig and windows.zig, the Fortran
//! runtime flang_rt.zig. Every other step works around a zig or
//! conda-forge quirk; the comments say which.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const darwin = @import("darwin.zig");
const emscripten = @import("emscripten.zig");
const windows = @import("windows.zig");
const flang_rt = @import("flang_rt.zig");
const environment = @import("environment.zig");
const archives = @import("archives.zig");
const dso_fini = @import("dso_fini.zig");
const cfguard = @import("cfguard.zig");
const clear_cache = @import("clear_cache.zig");
const target = @import("target.zig");
const libstdcxx = @import("libstdcxx.zig");
const envlibs = @import("envlibs.zig");
const ziglibs = @import("ziglibs.zig");
const rust = @import("rust.zig");
const response_file = @import("response.zig");
const prefix_map = @import("prefix_map.zig");
const core = @import("zig_toolchain_core");
const Args = cmdline.Args;

pub const Lang = enum { c, cxx };

/// What zig-cc and zig-c++ run for the caller's arguments: zig with
/// `argv`'s words, or, for a link on a wasm target, emcc's whole command
/// (zig-toolchain-core's rule group E-1, emscripten.zig). error.NoEmscripten
/// after the emscripten group's text.
pub fn command(ctx: *Ctx, lang: Lang, caller: Args) !Ctx.Command {
    if (ctx.target.os == .emscripten and core.emscripten.isLink(caller)) return .{ .program = try emscripten.linkArgv(ctx, switch (lang) {
        .c => .c,
        .cxx => .cxx,
    }, caller, false) };
    return .{ .zig = try argv(ctx, lang, caller) };
}

/// zig-toolchain-core's shared rules (build.zig.zon's release,
/// register S-2; one call, Z-1), the call libs-zig-pixi's wrapper makes,
/// so both give zig the same words: linker options zig cc cannot take out
/// of -Wl, and -Xlinker (M-2); every -l as one word, `-l <name>` as
/// `-l<name>`, so rzig's -l rules (libstdcxx, flang_rt, windows.libs) see
/// one spelling, and on Windows -lsynchronization as the API set
/// -lapi-ms-win-core-synch-l1-2-0 (M-5); on linux and macOS links, -Wl,--strip-debug
/// when nothing asks for debug info; on Windows image links, lld's ICF off
/// (/OPT:NOICF in _LINK_) and -Wl,-Brepro (M-6, D-10). Each rule's reasons
/// are in the core's files (linker_args.zig, lib_words.zig, link_rules.zig). The words it
/// adds go at the end of the caller's.
///
/// The core reads no file: the input objects' debug info is read here
/// (debug_info.anyInput), from the words with a response file's in its
/// place, as zig reads them (rzig build's links name their objects in
/// one). A -g inside a response file counts as debug info asked for. A
/// variable a rule sets goes into the command's environment, named in
/// ctx.env_set (RZIG_TRACE shows it before zig's line).
///
/// A wasm target: `em`, Emscripten's root (emscripten.env), as the core's
/// Facts.emscripten; the core puts emcc's code generation and headers in
/// front of the words (rule group E-1). Its links are command()'s, so
/// they never come here.
fn sharedRules(ctx: *Ctx, lang: Lang, args: Args, em: ?[]const u8) !Args {
    var facts: core.Facts = .{ .emscripten = em };
    if ((ctx.target.os == .linux or ctx.target.os == .macos) and !cmdline.compileOnly(args)) {
        const words = response_file.expand(ctx, args) catch args;
        facts.debug_inputs = cmdline.debugOption(words) or core.debug_info.anyInput(ctx.io, words);
    }
    switch (try coreRewrite(ctx, lang, args, facts)) {
        .fail => |msg| {
            ctx.warn("{s}", .{msg});
            return error.SharedRule;
        },
        .out => |o| {
            try setEnv(ctx, o.env);
            return o.words;
        },
        // an Emscripten link: command() and fortran.zig hand those to
        // emscripten.linkArgv, by the core's own isLink
        .run => unreachable,
    }
}

/// zig-toolchain-core's `rewrite` of `args` for R's target, with rzig's
/// environment as the core's env (sharedRules, emscripten.linkArgv)
pub fn coreRewrite(ctx: *Ctx, lang: Lang, args: Args, facts: core.Facts) !core.Result {
    const a = ctx.arena;
    var env: std.ArrayList([2][]const u8) = .empty;
    var it = ctx.env.iterator();
    while (it.next()) |kv| try env.append(a, .{ kv.key_ptr.*, kv.value_ptr.* });
    const tool: core.Tool = switch (lang) {
        .c => .cc,
        .cxx => .cxx,
    };
    return core.rewrite(a, tool, coreTriple(ctx), env.items, facts, args);
}

/// R's target as the core's rules take it (coreRewrite, rust.linkWords):
/// the core's own table's zig-libs name, the OS its rules go by. rzig's
/// -target (target.zig) says more, and macOS's "native" would be the
/// host's. wasm64 has a record there before rzig has a row (S11-D17).
/// "unknown-other" for a target the table does not have.
pub fn coreTriple(ctx: *const Ctx) []const u8 {
    const os = std.meta.stringToEnum(core.targets.Os, @tagName(ctx.target.os));
    const cpu = std.meta.stringToEnum(core.targets.Cpu, @tagName(ctx.target.arch));
    const rec = if (os != null and cpu != null) core.targets.findOs(os.?, cpu.?) else null;
    return if (rec) |r| r.zig_libs else "unknown-other";
}

/// The variables a core rule sets, into the command's environment, named
/// in ctx.env_set (main.zig hands them to the command)
pub fn setEnv(ctx: *Ctx, env: core.Env) !void {
    for (env) |kv| {
        try ctx.env.put(kv[0], kv[1]);
        try ctx.env_set.append(ctx.arena, kv[0]);
    }
}

/// zig's arguments after its own path:
///   cc|c++ -fno-sanitize=undefined [-fvisibility=default: not for plain
///          assembly] -mcpu=baseline -Wno-error=date-time
///          [-g0] [<target>] [-F<SDK frameworks>]
///          [C and C++ compiles: -ffile-prefix-map=<dir>/=<name>...
///          (prefix_map.zig)] [<soname>]
///          [-Wl,--undefined-version] [<linux shared library's
///          finalization object | Windows link's CFG stub and import
///          library>]
///          [linux C++: -nostdinc++ -nostdlib++]
///          <caller's, rewritten (rust.zig: R's own triple and -arch,
///          rustc's link words; every -l one word, Windows'
///          -lsynchronization the API set: sharedRules), no -mtune=
///          (Windows links: no -flto)>
///          [zig-toolchain-core's: linux and macOS -Wl,--strip-debug |
///          Windows -Wl,-Brepro (sharedRules)]
///          [<environments' -L/-rpath>] <environments' headers> [-lomp]
///          [Windows DLL link: -lws2_32 -lkernel32
///          -lapi-ms-win-core-synch-l1-2-0] [Windows C image link:
///          -lunwind] [linux C++ under R_ZIG_ENV_LIBS: libstdc++'s
///          headers, -D_GLIBCXX_SYSHDR, its runtime's paths | linux C
///          shared link: -lc++] [linux and macOS link: the closure
///          of each zig-libs archive a bare -l binds (ziglibs.closure),
///          zig-libs' libiconv.a]
///          [-L<SDK>/usr/lib]
///          [Windows compile to an object: -Xclang
///          -object-file-name=<base name of -o> (windows.objectName)]
/// With rustc's response file among the caller's arguments, everything
/// after cc|c++ goes in a response file of rzig's (rust.repack).
pub fn argv(ctx: *Ctx, lang: Lang, caller: Args) !Args {
    const a = ctx.arena;
    var before: Args = &.{};
    var link_last: Args = &.{};
    var no_sdk = false;
    var em: ?[]const u8 = null;
    // R's target, every OS (target.zig), never zig's native one, which
    // is the platform of the zig that runs: an x64 zig on Windows on ARM
    // compiled for x64 against an arm64 R (finding 29).
    switch (ctx.target.os) {
        // linux: <arch>-linux-gnu with the glibc floor build.zig uses for
        // R itself: packages are often compiled on a newer login node than
        // the compute nodes that load them, and glibc is backward
        // compatible, so a floor, not a restriction. Not a native target,
        // so zig adds no rpaths either. A query with no input
        // (-dumpversion, -dumpmachine, -v, -###, -print-*) gets the
        // triple without the floor, which clang rejects there: it
        // answers, then exits 1 (the core's rule group M-21,
        // query_words). Windows: <arch>-windows-gnu (target.zig).
        .linux => before = try ctx.arena.dupe([]const u8, &.{ "-target", core.query_words.target(target.zig(ctx.target.os, ctx.target.arch).?, caller) }),
        // and the _Float16 limits MinGW's headers hide (windows.iec_60559_types)
        .windows => before = try ctx.arena.dupe([]const u8, &.{ "-target", target.zig(ctx.target.os, ctx.target.arch).?, windows.iec_60559_types }),
        .macos => {
            const t = try darwin.target(ctx);
            before = t.before;
            link_last = t.link_last;
            no_sdk = t.no_sdk;
        },
        // the target and emcc's own code generation and headers: the
        // core's (rule group E-1, sharedRules), from Emscripten's root
        .emscripten => em = (try emscripten.env(ctx)) orelse return error.NoEmscripten,
        .other => {},
    }

    // rustc's response file read in place, rewritten with the rest and
    // handed to zig in one of rzig's (rust.zig)
    const rsp = try rust.expandResponse(ctx, caller);
    // cc-rs's --target=<LLVM triple> and rustc's -arch for R's platform:
    // R's target above says it; rustc's link words zig cannot take
    // (rust.zig)
    var args = try marchArgs(ctx, try dropTune(ctx, try rust.linkWords(ctx, try rust.ownPlatform(ctx, rsp.args))));
    // zig cc --version on macOS writes an empty a.o in the working
    // directory (conda-forge's zig and upstream 0.16.0, and both 0.17.1
    // on omicron, cc and c++, with and without -target: backlog H1,
    // b13-rzig PLAN.md; linux's writes none). R's `make compilers` and
    // rzig build's "using C compiler" line left it beside R CMD SHLIB's
    // sources, where on make's path it stood for a source named a.c or
    // a.cpp, and Rcpp's macOS OpenMP plugin in
    // its caller's directory (feat-shlib-rzig-build round 1, omicron). A
    // version query compiles nothing: with -c zig prints the same text
    // and writes nothing.
    if (ctx.target.os == .macos and !cmdline.compileOnly(args)) {
        for (args) |x| if (mem.eql(u8, x, "--version")) {
            args = try mem.concat(a, []const u8, &.{ args, &.{"-c"} });
            break;
        };
    }
    // linux links: a run path into the package's directory as $ORIGIN's
    // way to it (prefix_map.runPaths)
    args = try prefix_map.runPaths(ctx, args);
    // zig-toolchain-core's shared rules, libs-zig-pixi's wrapper's too
    // (sharedRules): before the rest, so they see the caller's words
    args = try sharedRules(ctx, lang, args, em);
    args = try flang_rt.resolve(ctx, args);
    args = try archives.rename(ctx, args);
    if (ctx.target.os == .windows) args = try windows.objSuffix(ctx, args);
    // Windows compiles: the object's CodeView name, its output's base name
    // (windows.objectName; register M-7 a), after the caller's words
    const objname: Args = if (ctx.target.os == .windows) try windows.objectName(ctx, args) else &.{};
    // the caller's arguments decide these, not a directory's name
    const soname = try sonameFlag(ctx, args);
    const undefined_version = ctx.target.os == .linux and !cmdline.compileOnly(args) and cmdline.anyContains(args, "-version-script");
    const fini = if (ctx.target.os == .linux and dso_fini.wanted(args)) try linkObject(ctx, dso_fini.file, dso_fini.consequence) else null;
    // linux C++ with zig's libc++ (envlibs.libcxx): a C++ command, or one
    // that names a C++ runtime (a C link of C++ objects), as the caller
    // gave it
    const cxx_libcxx = ctx.target.os == .linux and envlibs.libcxx(ctx) and (lang == .cxx or libstdcxx.namesRuntime(args));
    // and on its shared links the marker R's loader reads (b16 T9, design
    // F b; rzig's build.zig markerObject, patch 0022): not on C links, not
    // under R_ZIG_ENV_LIBS (build 15's commands)
    const marker = if (cxx_libcxx and dso_fini.wanted(args)) try linkObject(ctx, cxx_marker.file, cxx_marker.consequence) else null;
    // Windows: the CFG stub is x86_64 code, the cache flush aarch64's;
    // aarch64 CFG needs no stub (cfguard.zig)
    const cfg = if (ctx.target.os == .windows and cfguard.wanted(args)) switch (ctx.target.arch) {
        .x86_64 => try linkObject(ctx, cfguard.file, cfguard.consequence),
        .aarch64 => try linkObject(ctx, clear_cache.file, clear_cache.consequence),
        .wasm32, .wasm64 => null, // a Windows link's only
    } else null;
    const g0 = !cmdline.debugOption(args);
    // C and C++ compiles: the build machine's directories as stable
    // names (prefix_map.zig; register M-8 a)
    const maps = try prefix_map.flags(ctx, args);
    // Windows: a zig-libs -I (LOCAL_SOFT's) searched after zig's headers
    if (ctx.target.os == .windows) args = try windows.demoteZigLibs(ctx, args);
    // unix, R_ZIG_ENV_LIBS on: no zig-libs path from the caller either
    // (b16 T9 R5: a pkg-config answer from an R CMD whose shell had not
    // seen the switch, set only in ~/.Renviron)
    if (envlibs.on(ctx)) args = try dropZigLibs(ctx, args);
    // ... but zlib stays zig-zlib's (D9): its two headers before the
    // environments' -I, -lz its libz.a
    if (envlibs.on(ctx)) if (try ziglibs.zigZlib(ctx)) |zl| {
        args = try ziglibs.envZlib(ctx, args, zl);
    };
    args = try envFlags(ctx, args);
    // linux: zig's libc++, as macOS and Windows (b16 T9, B16-D54), unless
    // R_ZIG_ENV_LIBS is on (envlibs.zig, B16-X1): then libstdc++ for all
    // C++ (libstdcxx.zig). There the caller's -lstdc++ and -lgcc_s become
    // the runtime's paths on every link, C links too; a C++ command gets
    // the headers and the runtime, after the environments' -I, as gcc
    // searches -I before its C++ headers.
    var cxx: libstdcxx.Flags = .{};
    if (ctx.target.os == .linux) {
        const rt = try libstdcxx.runtime(ctx);
        if (envlibs.libcxx(ctx)) {
            args = try libstdcxx.toLibcxx(ctx, args, rt, lang == .c and cmdline.anyWord(args, "-shared"));
        } else {
            args = try libstdcxx.rewriteLibs(ctx, args, rt);
            if (libstdcxx.isCxx(lang == .cxx, args)) cxx = try libstdcxx.flags(ctx, args, rt);
        }
    }
    // linux and macOS: a bare -l that binds a zig-libs archive takes that
    // archive's static closure from its .pc file (wave 17, decision B;
    // ziglibs.closure): pak's bundled curl links -lcurl alone. Before
    // iconvArchive and hideScript, which then see the added archives.
    if (!envlibs.on(ctx)) args = try ziglibs.closure(ctx, args);
    // linux and macOS shared links: a zig-libs library libR exported
    // until wave 17 (zlib, bzip2, xz, zstd, libdeflate, PCRE2) that the
    // link's code uses and nothing on the line defines (httpuv's linux
    // Makevars links no -lz): its archive and closure
    // (ziglibs.missingArchives)
    if (!envlibs.on(ctx)) args = try ziglibs.missingArchives(ctx, args);
    // R_ZIG_ENV_LIBS on: the environments' shared zlib, xz, ... for the
    // same names (ziglibs.missingEnvLibs)
    if (envlibs.on(ctx)) args = try ziglibs.missingEnvLibs(ctx, args);
    // linux and macOS: zig-libiconv's archive on links (b16 T9, B16-D51)
    const iconv = try iconvArchive(ctx, args);
    // linux shared links: zig-libs archives' symbols local, not exported
    // (b16 T9 review finding 4; ziglibs.hideScript)
    const hide = if (envlibs.on(ctx)) null else try ziglibs.hideScript(ctx, args, iconv);
    // after envFlags: an -l, -lomp included, resolves in its directories
    var implib: Args = &.{};
    if (ctx.target.os == .windows) {
        args = try windows.libs(ctx, args);
        args = try windows.defaultLibs(ctx, args);
        args = try windows.unwinder(ctx, args, lang == .cxx);
        args = try windows.exeSuffix(ctx, args);
        // after exeSuffix: the import library is named after the output
        if (cfguard.wanted(args)) {
            args = try windows.noLtoLink(ctx, args);
            implib = try windows.implib(ctx, args);
        }
    }
    if (ctx.target.os == .macos) {
        args = try darwin.dedupLibs(ctx, args);
        if (cmdline.compileOnly(args)) link_last = &.{} else if (no_sdk) ctx.warn("{s}", .{darwin.no_sdk});
    }

    var out: std.ArrayList([]const u8) = .empty;
    try out.append(a, switch (lang) {
        .c => "cc",
        .cxx => "c++",
    });
    // zig cc enables UBSan in trap mode by default; R's numeric code has
    // benign UB that would SIGILL at run time.
    try out.append(a, "-fno-sanitize=undefined");
    // zig cc leaves symbol visibility to the target's default: default on
    // ELF, Mach-O and COFF, hidden on wasm (feat-wasm W-F3, T5). R finds a
    // package's routines by name, so default is stated on every target:
    // the same objects on the six (wave 19 WP5: cli, digest and Rcpp,
    // byte for byte). Before the caller's, so a package's
    // -fvisibility=hidden (C_VISIBILITY) still wins. Not for plain
    // assembly, where clang warns that the option is unused.
    if (!cmdline.plainAssembly(args)) try out.append(a, "-fvisibility=default");
    try out.append(a, cpu_flag);
    // zig cc adds -Werror=date-time at -O1 and above (reproducible
    // builds), so a __DATE__ or __TIME__ stops the compile (stress round
    // 1, Z1: duckdb's bundled pcg header, arrow's bundled mimalloc, on
    // every OS). gcc and clang only warn, and only with -Wdate-time. After
    // zig's own flag, before the caller's: a package's -Werror=date-time
    // still wins.
    try out.append(a, "-Wno-error=date-time");
    // zig cc emits DWARF without -g (-debug-info-kind=constructor at -O2),
    // and Makeconf's CFLAGS are -O2 alone: an installed linux .so kept it
    // (stress round 1, Z10: mlpack 304 MB, duckdb 426 MB, arrow 402 MB).
    // So no debug info unless the caller asks for some: any -g option
    // (-g, -g0 to -g3, -ggdb, -gdwarf-5, -gline-tables-only, ...) leaves
    // it to the caller. On a link line it changes nothing.
    if (g0) try out.append(a, "-g0");
    // zig cc gives clang -c beside a caller's -S, and clang warns that -c
    // is unused (zig 0.17.0 and 0.17.1, conda-forge's and upstream's):
    // an error with -Werror, where gcc and clang compile. configure
    // scripts probe that way: R's own asks `$CC -Werror -S` whether the
    // compiler has visibility attributes, and got "no" on linux. Before
    // the caller's arguments, so its own -Wunused-command-line-argument
    // wins.
    for (args) |x| if (mem.eql(u8, x, "-S")) {
        try out.append(a, "-Wno-unused-command-line-argument");
        break;
    };
    try out.appendSlice(a, before);
    try out.appendSlice(a, maps);
    if (soname) |s| try out.append(a, s);
    // ld.lld stops at a version script that names a symbol the link does
    // not define (--no-undefined-version, its default since LLVM 16); GNU
    // ld does not (stress round 1, Z4: oneTBB's tbbmalloc, bundled in
    // RcppParallel). Linux links with a version script (-version-script
    // in any argument, one dash or two) get GNU ld's behaviour, before
    // the caller's arguments, so its own --no-undefined-version wins. It
    // also lets a real mistake in a version script pass, as GNU ld does.
    if (undefined_version) try out.append(a, "-Wl,--undefined-version");
    if (fini) |o| try out.append(a, o);
    if (marker) |o| try out.append(a, o);
    // zig's MinGW runtime lacks x86_64's __guard_dispatch_icall_dummy
    // (stress round 2, Z11: magick's bundle; cfguard.zig), and its aarch64
    // compiler_rt __clear_cache (finding 36: the same bundle's libffi;
    // clear_cache.zig)
    if (cfg) |o| try out.append(a, o);
    // zig's import library, which GNU ld does not write, where it is
    // deleted after the link; windows.implib
    try out.appendSlice(a, implib);
    try out.appendSlice(a, cxx.pre);
    try out.appendSlice(a, args);
    try out.appendSlice(a, cxx.post);
    if (iconv) |p| try out.append(a, p);
    if (hide) |p| {
        try out.append(a, try ctx.fmt("-Wl,--version-script={s}", .{p}));
        // names the link does not take (members no input needs)
        try out.append(a, "-Wl,--undefined-version");
        if (ctx.on("RZIG_TRACE")) ctx.warn("note: {s}: zig-libs archives' symbols not exported", .{p});
    }
    try out.appendSlice(a, link_last);
    try out.appendSlice(a, objname);
    // RZIG_TRACE, unix links: which file each -l binds (b16 T9), as
    // windows.libs says it on Windows: stress.R's zig-libs column
    if ((ctx.target.os == .linux or ctx.target.os == .macos) and !cmdline.compileOnly(out.items) and ctx.on("RZIG_TRACE")) try traceLibs(ctx, out.items[1..]);
    // linux C++ with zig's libc++, a shared link whose code uses the C++
    // API of a library built with gcc's libstdc++ (conda-forge's, the
    // system's): say what builds it (b16 T9, B16-D54). The link may
    // succeed and the package fail at load. Not for a C API alone, nor an
    // executable (review 2 finding 1; ziglibs.libstdcxxLibrary).
    if (cxx_libcxx and !cmdline.compileOnly(out.items) and libstdcxx.hasInput(out.items)) {
        const uses = try ziglibs.libstdcxxLibraries(ctx, out.items[1..]);
        if (uses.len > 0) {
            // every such library, in the link's order (b17): "A (a)",
            // "A (a) and B (b)", "A (a), B (b) and C (c)"
            var list: std.ArrayList(u8) = .empty;
            for (uses, 0..) |u, i| {
                if (i > 0) try list.appendSlice(ctx.arena, if (i + 1 == uses.len) " and " else ", ");
                try list.print(ctx.arena, "{s} ({s})", .{ u.library, u.scope });
            }
            ctx.warn("warning: this library uses the C++ API of {s}, which {s} built with gcc's libstdc++ (conda-forge's C++ libraries, a distribution's, prebuilt ones), and C++ on linux links zig's libc++: such a package fails at load (undefined std::__1 or __cxx11 symbols). The opt-in is R_ZIG_ENV_LIBS=1 (linux; etc/Renviron.site or ~/.Renviron, then reinstall the library's C++ packages): C++ with gcc's libstdc++, against those libraries", .{ list.items, if (uses.len == 1) "was" else "were" });
        }
    }
    if (rsp.file) |f| {
        const repacked = try rust.repack(ctx, out.items, f);
        // RZIG_TRACE: that rustc passed its words in a response file, so a
        // log tells which links took this path (b15-langs F25), and where
        // zig's went (its command line when repack could not write them)
        if (ctx.on("RZIG_TRACE")) ctx.warn("rustc response file: {d} words, zig's {s}", .{ rsp.args.len, if (repacked.ptr == out.items.ptr) "on its command line" else try ctx.fmt("in {s}", .{f}) });
        return repacked;
    }
    return out.items;
}

/// The CPU packages are compiled for, on every OS: the baseline of the
/// target's architecture (x86-64 on linux and Windows x86_64, generic on
/// linux and Windows aarch64, apple-m1 on macOS arm64, core2 on macOS
/// x86_64), as build.zig compiles R itself (cpu_model = .baseline). A
/// package compiled on one machine is loaded on others: CI-built binary
/// packages, a shared library on a cluster's compute nodes, so no
/// instruction may depend on the compiling machine's CPU (AVX2, AVX-512).
/// zig resolves a target that names its architecture to that baseline
/// already, as every OS's -target above does since finding 29, and no
/// target to the machine's own CPU (Windows before then: target-cpu
/// "skylake" on kappa, 2026-10-06); the flag stays, one explicit rule,
/// the same everywhere.
/// Before the caller's arguments: zig takes the last -mcpu or -march, so
/// a package's own -march=native still wins. zig reads -mtune as one of
/// them too, which is why dropTune drops it.
const cpu_flag = "-mcpu=baseline";

/// The answer to `--print-prog-name=<tool>` (also `-print-prog-name=`,
/// and the name as the next word) for the tools rzig knows: `ar` and
/// `ranlib`, rzig's own archiver beside this binary (zig-ar and
/// zig-ranlib; Windows ar.exe and ranlib.exe), so a caller needs no host
/// ar (b15-langs Q4 A, F31); on Windows also nm, objdump, strip, dlltool,
/// windres and as, rzig's binutils beside it (nm.exe ...; binutils.zig);
/// and `ld`, the bare name, as clang prints a tool it finds nowhere: the
/// toolchain has no ld, and zig's clang would name one from its own
/// directory or PATH, such as the build env's x86_64-conda-linux-gnu-ld
/// (conda-forge zig, w18 N15-14), which links with another toolchain's
/// rules. Go asks so for the archiver of a -buildmode=c-archive build
/// when no -extar names one (cmd/link's findExtLinkTool, after its
/// linkerFlagSupported probe with the flag among a link's words), and
/// reads the whole output, stderr too, as the path: main.zig prints it
/// before any zig or trace line; libtool's configure asks for ld. null
/// for any other name or command, which zig answers (clang prints the
/// bare name, or a path it found), and when the tool's file is not there
/// (a lone rzig, such as a dev build of rzig's own build.zig, which
/// installs `rzig` only; final review RZ-7). A compile or link in the
/// same command does not run: clang prints and stops there too.
pub fn progName(ctx: *Ctx, caller: Args) !?[]const u8 {
    // the question: zig-toolchain-core's rust_words.progNameAsked; the
    // answer: rust_words.progName from the tools whose files are there
    const rw = core.rust_words;
    const tool = rw.progNameAsked(caller) orelse return null;
    var tools: rw.ProgTools = .{};
    const windows_binutils = [_][]const u8{ "nm", "objdump", "strip", "dlltool", "windres", "as" };
    const own: ?[]const u8 = if (mem.eql(u8, tool, "ar"))
        (if (ctx.host == .windows) "ar.exe" else "zig-ar")
    else if (mem.eql(u8, tool, "ranlib"))
        (if (ctx.host == .windows) "ranlib.exe" else "zig-ranlib")
    else for (windows_binutils) |n| {
        if (ctx.host == .windows and mem.eql(u8, tool, n)) break try ctx.fmt("{s}.exe", .{n});
    } else null;
    if (own) |o| if (environment.toolchain(ctx)) |dir| {
        const path = try ctx.fmt("{s}/{s}", .{ dir, o });
        if (ctx.isFile(path)) {
            if (mem.eql(u8, tool, "ar")) {
                tools.ar = path;
            } else if (mem.eql(u8, tool, "ranlib")) {
                tools.ranlib = path;
            } else tools.other = try ctx.arena.dupe([2][]const u8, &.{.{ tool, path }});
        }
    };
    return rw.progName(caller, tools);
}

/// The caller's -mtune=<cpu>, dropped. zig cc reads it as the CPU to
/// compile for, as it reads -mcpu and -march, never as tuning alone:
/// after -mcpu=baseline, -mtune=native gives target-cpu "skylake-avx512"
/// and -mtune=haswell "haswell", with tune-cpu "generic" either way (zig
/// 0.16.0, 2026-10-06); a gcc spelling zig has no CPU for fails the
/// compile (-mtune=generic: "unknown target CPU 'generic'"; aarch64's
/// -mtune=cortex-a76). gcc, clang and flang only schedule for that CPU,
/// so a Makevars, a package's or ~/.R/Makevars, may well pass
/// -mtune=native as a portable flag; through zig it would make a package
/// that needs the compiling machine's CPU. Nothing is lost: zig tunes
/// for "generic" anyway. zig-fc's flang commands keep it (flang:
/// target-cpu "x86-64", tune-cpu the named one). The value of
/// `-Xarch_<arch>` stays: clang's driver reads it, as clang does.
fn dropTune(ctx: *Ctx, caller: Args) !Args {
    var out: std.ArrayList([]const u8) = .empty;
    for (caller, 0..) |x, i| {
        if (!mem.startsWith(u8, x, "-mtune=") or cmdline.xarchValue(caller, i)) try out.append(ctx.arena, x);
    }
    return out.items;
}

/// clang's `-march=armv<N>[.<M>]-a[+<ext>...]`, an Arm architecture, in
/// zig's words: `-mcpu=generic+v<N>[_<M>]a[+<feature>...]` (stress round
/// 1, Z5). zig cc reads -march as a CPU name and stops: "unknown CPU:
/// 'armv8'", also with +crc (arrow's CMake probes and its bundled
/// aws-checksums on aarch64, macOS and linux alike). clang's extension
/// names in zig's spelling: the ones it names otherwise (simd neon, fp
/// fp_armv8, fp16 fullfp16, rdma rdm, rng rand, memtag mte, profile spe,
/// fcma complxnum, jscvt jsconv, pmuv3 perfmon, predres2 specres2),
/// `-` as `_` (sve2-aes), no<x> as -<x>. Other -march values (CPU names,
/// armv8-r) are kept. On every arch: it names an Arm architecture, which
/// zig refuses elsewhere in either spelling.
/// It stays where the caller put it, after -mcpu=baseline, so the
/// package's architecture wins, as its -march would: generic+v8a+crc
/// instead of the baseline (generic on linux aarch64, apple-m1 on macOS).
/// The value of `-Xarch_<arch>` stays clang's -march: zig hands it to
/// clang's driver, which refuses zig's -mcpu spelling ("unsupported
/// argument 'generic+v8a+crypto' to option '-mcpu='", s2's bundled
/// abseil on macOS, R2-4's --conda run).
///
/// A CPU name in clang's spelling, `-march=<cpu>` or `-mcpu=<cpu>`[+ext]
/// (skylake-avx512, x86-64-v3, cortex-a76, apple-m1), is zig's with `-`
/// as `_`: zig reads a `-` there as "remove feature" and stops ("unknown
/// CPU feature: 'avx512'", "unknown CPU: 'x86'"; zig 0.17.1,
/// 2026-11-15; arrow's bundled aws-checksums probes -march=skylake-avx512
/// on x86_64). Only when the `_` form is a CPU zig knows for R's arch
/// (ctx.target.arch) and the value as given is not; anything else stays as the
/// caller wrote it (zig's own `cpu-feature` syntax, native, a typo).
fn marchArgs(ctx: *Ctx, args: Args) !Args {
    var out: std.ArrayList([]const u8) = .empty;
    for (args, 0..) |x, i| {
        if (cmdline.xarchValue(args, i)) {
            try out.append(ctx.arena, x);
            continue;
        }
        if (cmdline.flagValue(x, "-march=")) |v| {
            if (try armMcpu(ctx.arena, v)) |m| {
                try out.append(ctx.arena, m);
                continue;
            }
            try out.append(ctx.arena, (try clangCpu(ctx, "-march=", v)) orelse x);
        } else if (cmdline.flagValue(x, "-mcpu=")) |v| {
            try out.append(ctx.arena, (try clangCpu(ctx, "-mcpu=", v)) orelse x);
        } else try out.append(ctx.arena, x);
    }
    return out.items;
}

/// `<flag><cpu>[+ext...]` with clang's CPU name in zig's spelling (the
/// extensions as armMcpu names them), or null when nothing changes.
fn clangCpu(ctx: *Ctx, flag: []const u8, v: []const u8) !?[]const u8 {
    var it = mem.splitScalar(u8, v, '+');
    const name = it.first();
    if (mem.indexOfScalar(u8, name, '-') == null) return null;
    const arch: std.Target.Cpu.Arch = switch (ctx.target.arch) {
        .x86_64 => .x86_64,
        .aarch64 => .aarch64,
        .wasm32 => .wasm32,
        .wasm64 => .wasm64,
    };
    if (arch.parseCpuModel(name) != null) return null;
    const zname = try ctx.arena.dupe(u8, name);
    mem.replaceScalar(u8, zname, '-', '_');
    if (arch.parseCpuModel(zname) == null) return null;
    var s: std.ArrayList(u8) = .empty;
    try s.appendSlice(ctx.arena, flag);
    try s.appendSlice(ctx.arena, zname);
    try armExts(ctx.arena, &s, &it);
    return s.items;
}

const arm_ext_names = std.StaticStringMap([]const u8).initComptime(.{
    .{ "simd", "neon" },    .{ "fp", "fp_armv8" },   .{ "fp16", "fullfp16" },     .{ "rdma", "rdm" },
    .{ "rng", "rand" },     .{ "memtag", "mte" },    .{ "profile", "spe" },       .{ "fcma", "complxnum" },
    .{ "jscvt", "jsconv" }, .{ "pmuv3", "perfmon" }, .{ "predres2", "specres2" },
});

/// `armv<N>[.<M>]-a[+ext...]` as zig's -mcpu, or null for any other value.
fn armMcpu(a: mem.Allocator, v: []const u8) !?[]const u8 {
    var it = mem.splitScalar(u8, v, '+');
    const arch = it.first();
    if (!mem.startsWith(u8, arch, "armv") or !mem.endsWith(u8, arch, "-a")) return null;
    const ver = arch["armv".len .. arch.len - "-a".len];
    if (ver.len == 0) return null;
    for (ver) |c| if (!std.ascii.isDigit(c) and c != '.') return null;
    var s: std.ArrayList(u8) = .empty;
    try s.appendSlice(a, "-mcpu=generic+v");
    for (ver) |c| try s.append(a, if (c == '.') '_' else c);
    try s.append(a, 'a');
    try armExts(a, &s, &it);
    return s.items;
}

/// clang's `+<ext>` list, the rest of `it`, in zig's words onto `s`.
fn armExts(a: mem.Allocator, s: *std.ArrayList(u8), it: *mem.SplitIterator(u8, .scalar)) !void {
    while (it.next()) |e| {
        if (e.len == 0) continue;
        const off = e.len > 2 and mem.startsWith(u8, e, "no");
        const name = if (off) e[2..] else e;
        try s.append(a, if (off) '-' else '+');
        for (arm_ext_names.get(name) orelse name) |c| try s.append(a, if (c == '-') '_' else c);
    }
}

/// <rzig's directory>/<file>, a link object R's build installs beside
/// rzig (build.zig's linkObject: dso_fini.zig's, cfguard.zig's,
/// clear_cache.zig's). Not
/// there (a broken install, rzig copied alone): null and a warning, and
/// the link goes on without it. null when rzig does not know its
/// directory (environment.toolchain; unit tests that set no self_exe).
fn linkObject(ctx: *Ctx, file: []const u8, consequence: []const u8) !?[]const u8 {
    const dir = environment.toolchain(ctx) orelse return null;
    const obj = try ctx.fmt("{s}/{s}", .{ dir, file });
    if (ctx.isFile(obj)) return obj;
    ctx.warn("warning: no {s}: {s}", .{ obj, consequence });
    return null;
}

/// The C++ runtime marker beside rzig on linux (rzig's build.zig
/// markerObject, objects/cxx_libcxx.zig; b16 T9, design F b).
const cxx_marker = struct {
    const file = "cxx_libcxx.o";
    const consequence = "R cannot tell at load that this library's C++ is zig's libc++ (patch 0022's check)";
};

/// linux's target for rzig's own architecture (target.zig), which the
/// tests compare with.
pub const linux_target = target.zig(.linux, .own).?;

/// GNU ld records a bare "libR.so" as DT_NEEDED when a library has no
/// SONAME; zig's lld records the path it resolved (e.g.
/// "../../lib/libR.so"), which breaks at run time. So a shared library
/// named lib*.so* without an explicit -soname gets one, on every OS as the
/// shims did. Only the first `-o`'s argument counts.
fn sonameFlag(ctx: *Ctx, args: Args) !?[]const u8 {
    if (!cmdline.anyWord(args, "-shared") or cmdline.anyContains(args, "-soname")) return null;
    if (args.len < 2) return null;
    for (args[0 .. args.len - 1], args[1..]) |x, next| {
        if (!mem.eql(u8, x, "-o")) continue;
        const base = if (mem.findScalarLast(u8, next, '/')) |i| next[i + 1 ..] else next;
        // the glob lib*.so*
        if (mem.startsWith(u8, base, "lib") and mem.find(u8, base[3..], ".so") != null) {
            return try ctx.fmt("-Wl,-soname,{s}", .{base});
        }
        return null;
    }
    return null;
}

/// Windows: the environments' headers on every compile, searched after
/// zig's own MinGW and libc++ headers (-idirafter), so a conda-forge
/// header cannot shadow one of theirs (an env stdint.h or pthread.h would,
/// with -I). false: only on -fopenmp calls, which need omp.h, as before
/// F3b; the fallback should a Library/include header still break a
/// compile through an #include_next chain.
const windows_headers_always = true;

/// The environments' flags (environment.zig), each only when its directory
/// exists, R's own environment first (after its zig-libs, item 4, as
/// R_ZIG_EXTRA_ENV's; on unix since b16 T9), then the toolchain's openmp/ (when
/// the base has libomp, B40; its lib/ only on Windows, with libomp.lib):
///   -I<dir>/include (Windows: -idirafter <dir>/include) on every call,
///     after the caller's arguments: a package's own and its LinkingTo
///     headers come first, and the environment's still before the C
///     library's and the SDK's;
///   -L<dir>/lib, and -Wl,-rpath,<dir>/lib for a conda env (unless
///     R_ZIG_ENV_RPATH is 0 or origin, `envRpath`; relative for a package
///     installed into R's own library, `libraryRpath`), on links, after the caller's
///     arguments too: a package's own -L directories
///     are searched first, so a library it bundles wins over the
///     environment's of the same name, and its own rpath comes first.
///     Before (as Makeconf's LDFLAGS sat on R CMD SHLIB's link line) they
///     went before the first -o, and with tbb-devel in the environment
///     RcppParallel's -ltbb bound the environment's TBB, not its bundled
///     one (stress round 1, R2: on Windows conda's MSVC tbb.lib, which
///     does not link). Where an -L sits among -l's does not matter: zig
///     (and lld) search every -L directory for every -l;
///   -lomp on a -fopenmp link: zig cc does -fopenmp codegen but bundles
///     neither omp.h nor libomp and won't link it, so llvm-openmp's, when
///     an environment (openmp/ included) has omp.h and the caller does not
///     link libomp itself. Some packages (data.table) probe OpenMP
///     themselves and put -lomp in PKG_LIBS on top of R's
///     SHLIB_OPENMP_CFLAGS; a second libomp would be a duplicate
///     LC_LOAD_DYLIB, which newer macOS dyld refuses to load. On Windows
///     windows.libs resolves it to libomp.lib.
fn envFlags(ctx: *Ctx, args: Args) !Args {
    const a = ctx.arena;
    const envs = try environment.list(ctx);
    const link = !cmdline.compileOnly(args);
    const headers = ctx.target.os != .windows or windows_headers_always or cmdline.anyContains(args, "-fopenmp");
    const rpath = envRpath(ctx);
    var inc: std.ArrayList([]const u8) = .empty;
    var lib: std.ArrayList([]const u8) = .empty;
    if (link and rpath == .origin) try lib.append(a, if (ctx.target.os == .macos) "-Wl,-rpath,@loader_path" else "-Wl,-rpath,$ORIGIN");
    for (envs) |e| {
        // a wasm target: the target's headers alone (its zig-libs, its
        // target environment: S11-D19), never the linux environment's, and
        // no -L (its links are emcc's, which gets the target's lib/ from
        // emscripten.linkArgv)
        if (ctx.target.os == .emscripten and !e.zig_libs and !e.target) continue;
        const include = try ctx.fmt("{s}/include", .{e.dir});
        if (headers and ctx.isDir(include)) {
            if (ctx.target.os == .windows) {
                // not twice: the caller's zig-libs -I is one by now
                if (!try windows.hasIdirafter(ctx, args, include)) try inc.appendSlice(a, &.{ "-idirafter", include });
            } else {
                try inc.append(a, try ctx.fmt("-I{s}", .{include}));
            }
        }
        const dir = try ctx.fmt("{s}/lib", .{e.dir});
        if (!link or ctx.target.os == .emscripten or !ctx.isDir(dir)) continue;
        try lib.append(a, try ctx.fmt("-L{s}", .{dir}));
        if (e.conda and rpath == .env) try lib.append(a, try ctx.fmt("-Wl,-rpath,{s}", .{(try libraryRpath(ctx, args, e)) orelse dir}));
    }
    var omp: Args = &.{};
    if (link and cmdline.anyContains(args, "-fopenmp") and !linksLibomp(args) and try environment.openmp(ctx, envs) != null) {
        omp = try ompFlags(ctx, args, envs, rpath);
    }
    return mem.concat(a, []const u8, &.{ args, lib.items, inc.items, omp });
}

/// envFlags' -lomp, and on a linux or macOS executable an rpath to the
/// directory of the libomp it binds, when no rpath above names it (a
/// standalone tree or the wheel: no conda env, so no environment rpath).
/// A package's shared library needs none, as R has loaded libomp before
/// it; an executable runs on its own: a program that embeds R and adds
/// -fopenmp itself (R CMD config's --ldflags held it until build 19, as
/// Debian's R does), or a configure test. macOS's linker keeps libomp even when the program
/// calls none of it, so dyld must find @rpath/libomp.dylib at start
/// (wave 18 FE1).
fn ompFlags(ctx: *Ctx, args: Args, envs: []const environment.Env, rpath: EnvRpath) !Args {
    const lomp: Args = &.{"-lomp"};
    if (ctx.target.os == .windows or rpath != .env) return lomp;
    for ([_][]const u8{ "-shared", "-dynamiclib", "-bundle", "-r" }) |w| if (cmdline.anyWord(args, w)) return lomp;
    const name = if (ctx.target.os == .macos) "libomp.dylib" else "libomp.so";
    for (envs) |e| {
        const dir = try ctx.fmt("{s}/lib", .{e.dir});
        if (!ctx.isFile(try ctx.fmt("{s}/{s}", .{ dir, name }))) continue;
        // a conda env's lib/ has its environment rpath already
        if (e.conda) return lomp;
        return ctx.arena.dupe([]const u8, &.{ "-lomp", try ctx.fmt("-Wl,-rpath,{s}", .{dir}) });
    }
    return lomp;
}

/// zig-libiconv's lib/libiconv.a, by path, last on a linux or macOS link
/// (b16 T9, B16-D51): packages compile iconv_open as libiconv_open
/// (zig-libs' iconv.h, first on the -I list, as conda's iconv.h maps
/// it), and zig-libiconv defines only libiconv_* (libs D184, D190).
/// Until now libR's NEEDED libiconv.so.2 gave those at load (linux's
/// global scope; macOS's flat lookup); a static libiconv in libR, which
/// exports nothing extra (D51), cannot, and macOS's two-level namespace
/// needs the library at link time anyway. By path, not -liconv: a
/// caller's earlier -L<env>/lib (a conda .pc) would bind conda's
/// libiconv.so, and without zig-libiconv -liconv may not resolve at all.
/// Only when the link's own code names libiconv (`refersToIconv`): lld
/// also takes an archive's members for a shared library's undefined
/// symbols, and libR.so's libiconv_* made every package carry the 0.9 MB
/// member, exported (b16 T9-F4: stress leg 2, foldconst.so 3.9 KB -> 932 KB).
/// The first zig-libs environment that has it; none under R_ZIG_ENV_LIBS
/// (no zig-libs), on a compile, a relocatable (-r) or -nostdlib link, or a
/// command with no input (--version); once.
fn iconvArchive(ctx: *Ctx, args: Args) !?[]const u8 {
    if (ctx.target.os != .linux and ctx.target.os != .macos) return null;
    if (cmdline.compileOnly(args) or !libstdcxx.hasInput(args)) return null;
    for ([_][]const u8{ "-r", "-nostdlib", "-nodefaultlibs" }) |w| if (cmdline.anyWord(args, w)) return null;
    for (try environment.list(ctx)) |e| {
        if (!e.zig_libs) continue;
        const p = try ctx.fmt("{s}/lib/libiconv.a", .{e.dir});
        if (!ctx.isFile(p)) continue;
        if (cmdline.anyWord(args, p)) return null;
        const why = (try refersToIconv(ctx, args, p)) orelse return null;
        if (ctx.on("RZIG_TRACE")) ctx.warn("note: {s} added: {s} names libiconv", .{ p, why });
        return p;
    }
    return null;
}

/// The first of the link's own inputs that names libiconv, or null: an
/// object whose bytes, or an archive whose members' string tables, hold
/// "libiconv" (libiconv_open, Mach-O's _libiconv_open; ziglibs.mentions:
/// names only, not code, review finding 9), on the command line or in its
/// response file, a source compiled in the same command whose text
/// holds "iconv" (a configure test), or an archive an -l finds in the
/// command's -L directories (a zig-libs library over iconv: libxml2.a).
/// A false hit adds an archive that may give nothing. Not shared
/// libraries, not `iconv` itself.
fn refersToIconv(ctx: *Ctx, given: Args, iconv: []const u8) !?[]const u8 {
    const args = response_file.expand(ctx, given) catch given;
    var it = cmdline.inputs(args);
    while (it.next()) |i| {
        const x = args[i];
        if (mem.endsWith(u8, x, ".o") or mem.endsWith(u8, x, ".a")) {
            if (!mem.eql(u8, x, iconv) and ziglibs.mentions(ctx, x, "libiconv")) return x;
        } else if (cmdline.isSource(x) and ziglibs.mentions(ctx, x, "iconv")) return x;
    }
    const dirs = try cmdline.libDirs(ctx.arena, args);
    for (args) |x| {
        const name = cmdline.flagValue(x, "-l") orelse continue;
        if (ziglibs.unix_runtimes.has(name) or mem.eql(u8, name, "iconv")) continue;
        const f = (try ziglibs.resolvedUnix(ctx, dirs.items, name)) orelse continue;
        if (mem.endsWith(u8, f, ".a") and ziglibs.mentions(ctx, f, "libiconv")) return f;
    }
    return null;
}

/// R_ZIG_ENV_LIBS on, unix (envlibs.zig; b16 T9 R5): the caller's words
/// that name a zig-libs directory go, -I, -isystem, -idirafter and -L
/// (one word or two, and the linker's -Wl,-L<dir> and -Wl,-L,<dir>) and an
/// archive below one, so the environments' libraries alone are used, as
/// through build 15. They come from an R CMD whose shell had not seen the
/// switch (etc/Rcmd_environ puts zig-libs' .pc files first; the switch
/// set in ~/.Renviron only reaches R). A dropped archive is a warning
/// (the link may then miss its symbols; review finding 7), a directory a
/// note under RZIG_TRACE.
fn dropZigLibs(ctx: *Ctx, args: Args) !Args {
    const n = (try ziglibs.needle(ctx)) orelse return args;
    const a = ctx.arena;
    const flags = [_][]const u8{ "-I", "-L", "-isystem", "-idirafter", "-Wl,-L,", "-Wl,-L" };
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        const two = i + 1 < args.len and for (flags[0..4]) |f| {
            if (mem.eql(u8, x, f)) break true;
        } else false;
        const archive = !two and mem.endsWith(u8, x, ".a") and x.len > 0 and x[0] != '-';
        const path: ?[]const u8 = if (two) args[i + 1] else if (archive) x else for (flags) |f| {
            if (mem.startsWith(u8, x, f)) break x[f.len..];
        } else null;
        if (path) |p| if (ziglibs.underDir(p, n)) {
            if (archive) {
                ctx.warn("warning: {s} on: {s} dropped (a zig-libs archive; the switch builds against the environments' libraries)", .{ envlibs.variable, x });
            } else if (ctx.on("RZIG_TRACE")) ctx.warn("note: {s} on: {s}{s}{s} dropped (zig-libs)", .{ envlibs.variable, x, if (two) " " else "", if (two) args[i + 1] else "" });
            if (two) i += 1;
            continue;
        };
        try out.append(a, x);
    }
    return out.items;
}

/// RZIG_TRACE on a linux or macOS link: one line per -l, `lib -l<n>
/// <file>` (windows.libs' format; stress.R's zig-libs column reads it):
/// the file the linker takes, in its order, the -L directories as the
/// command has them (the caller's, then the environments', zig-libs
/// first), in each linux's lib<n>.so then lib<n>.a, macOS's lib<n>.tbd,
/// .dylib, then .a (zig's paths-first search); `(zig)` for a name zig
/// serves itself (libc's, its libc++), `(none)` when no directory has it.
fn traceLibs(ctx: *Ctx, args: Args) !void {
    const dirs = try cmdline.libDirs(ctx.arena, args);
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        const name = cmdline.flagValue(x, "-l") orelse if (mem.eql(u8, x, "-l") and i + 1 < args.len) blk: {
            i += 1;
            break :blk args[i];
        } else continue;
        if (ziglibs.unix_runtimes.has(name)) {
            ctx.warn("lib -l{s} (zig)", .{name});
            continue;
        }
        ctx.warn("lib -l{s} {s}", .{ name, (try ziglibs.resolvedUnix(ctx, dirs.items, name)) orelse "(none)" });
    }
}

/// R_ZIG_ENV_RPATH (b14-l5, b13-design L5-F4; experimental): the rpath
/// a link gets in place of the conda environments' (`.env`, the
/// default: unset, empty or any other value; local installs,
/// R_ZIG_EXTRA_ENV's libraries outside R's env).
///   0       none: the binary names no directory of the build machine;
///   origin  only the binary's own directory ($ORIGIN, macOS
///           @loader_path, a DT_RUNPATH on linux): binaries for the
///           package repository, which carry the libraries they need
///           outside R's own in <pkg>/libs beside the package's .so
///           (repo/build-repo.R; b14-l5 D14, F24-F28). That finds them in
///           every process that loads the package: R from any env or
///           the wheel, and R embedded in a Python from outside the env,
///           where neither the R executable's DT_RPATH nor libR's
///           applies to a dlopened library's dependencies (b14-l5 F6).
/// An absolute rpath into the build env would name the build machine,
/// and as a DT_RUNPATH it also turns off the R executable's DT_RPATH
/// for the package's libraries.
const EnvRpath = enum { env, none, origin };

fn envRpath(ctx: *const Ctx) EnvRpath {
    const v = ctx.getenv("R_ZIG_ENV_RPATH") orelse return .env;
    if (mem.eql(u8, v, "0")) return .none;
    if (mem.eql(u8, v, "origin")) return .origin;
    return .env;
}

/// The rpath into R's own conda environment's lib/ for a package's
/// shared library that R CMD INSTALL installs into R_HOME/library of that
/// environment (R_LIBRARY_DIR, which R CMD INSTALL sets, is
/// <dir>/lib/R/library): relative to where the library lands,
/// <library>/<pkg>/libs[R_ARCH], so `@loader_path/../../../..` on macOS
/// and `$ORIGIN/../../../..` on linux, as R's own modules have it
/// (build.zig relRPaths). An absolute one names the build machine's env:
/// in the conda build that is rattler-build's host prefix, which only
/// rattler-build's relink rewrote (register M-13). null, the absolute
/// rpath, for any other link: another environment, another library (a
/// user library), an executable (a configure test runs where it is
/// linked), or no R CMD INSTALL.
fn libraryRpath(ctx: *const Ctx, args: Args, e: environment.Env) !?[]const u8 {
    if (ctx.target.os == .windows) return null;
    if (!cmdline.anyWord(args, "-shared") and !cmdline.anyWord(args, "-dynamiclib") and !cmdline.anyWord(args, "-bundle")) return null;
    const own = (try environment.own(ctx)) orelse return null;
    if (!mem.eql(u8, own.dir, e.dir)) return null;
    const lib_dir = ctx.getenv("R_LIBRARY_DIR") orelse return null;
    const cwd = Io.Dir.cwd();
    const home = environment.rhome(ctx) orelse return null;
    const want = cwd.realPathFileAlloc(ctx.io, try ctx.fmt("{s}/{s}/library", .{ e.dir, home }), ctx.arena) catch return null;
    const have = cwd.realPathFileAlloc(ctx.io, lib_dir, ctx.arena) catch return null;
    if (!mem.eql(u8, want, have)) return null;
    // <library>/<pkg>/libs, plus one level per R_ARCH component ("" on unix)
    var up: std.ArrayList(u8) = .empty;
    try up.appendSlice(ctx.arena, if (ctx.target.os == .macos) "@loader_path/../../../.." else "$ORIGIN/../../../..");
    var arch = mem.tokenizeScalar(u8, ctx.getenv("R_ARCH") orelse "", '/');
    while (arch.next()) |_| try up.appendSlice(ctx.arena, "/..");
    return up.items;
}

fn linksLibomp(args: Args) bool {
    for (args) |x| {
        if (mem.eql(u8, x, "-lomp") or mem.endsWith(u8, x, "/libomp.lib")) return true;
    }
    return false;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");
const expectArgs = testutil.expectArgs;
const pre: Args = &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", linux_target };
/// Windows' target for rzig's own architecture (target.zig).
const win_target = target.zig(.windows, .own).?;
/// `pre` of a command with -S: zig's unused -c is no warning (argv)
const pre_s: Args = &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-Wno-unused-command-line-argument", "-target", linux_target };

/// prefix_map.zig's flag for the environment at <root>/<sub>, on a C or
/// C++ compile with no other directory to map.
fn envMap(f: *testutil.Fixture, sub: []const u8) []const u8 {
    return f.fmt("-ffile-prefix-map={s}/=" ++ prefix_map.env_name, .{f.path(sub)});
}

/// What a linux C++ compile gets from libstdcxx.zig: `pre` before the
/// caller's arguments, `post` after them.
const CxxFlags = struct { pre: Args, post: Args };

/// libstdc++'s headers and runtime in <root>/cxx, which R_ZIG_EXTRA_ENV
/// names (testutil.libstdcxxEnv), as every linux C++ command needs. It
/// has no include/, so a compile gets no other flag from it (a link gets
/// its -L). The flags of a compile.
fn cxxEnv(f: *testutil.Fixture) !CxxFlags {
    try testutil.libstdcxxEnv(f, "cxx");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("cxx"));
    const g = f.fmt("{s}/lib/gcc/{s}/15.3.0", .{ f.path("cxx"), libstdcxx.triple(&f.ctx) });
    return .{ .pre = &.{"-nostdinc++"}, .post = try f.ctx.arena.dupe([]const u8, &.{
        f.fmt("-I{s}/include/c++", .{g}),
        f.fmt("-I{s}/include/c++/{s}", .{ g, libstdcxx.triple(&f.ctx) }),
        f.fmt("-I{s}/include/c++/backward", .{g}),
        "-D_GLIBCXX_SYSHDR",
    }) };
}

test "linux: glibc floor pinned, UBSan off, the caller's arguments kept" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try testing.expect(mem.endsWith(u8, linux_target, "-linux-gnu.2.17"));
    try expectArgs(pre ++ &[_][]const u8{ "-std=gnu23", "-c", "a.c", "-o", "a.o" }, try argv(&f.ctx, .c, &.{ "-std=gnu23", "-c", "a.c", "-o", "a.o" }));
    // a query with no input (configure's `$CC -dumpversion`, R CMD
    // config's -print-file-name=): the triple without the floor (M-21);
    // a verbose compile keeps it. No -Wl,--strip-debug on a query (M-6):
    // clang takes it as an input, and `-v` then links, `-###` prints a
    // link command
    const q_pre: Args = &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", linux_target[0 .. linux_target.len - ".2.17".len] };
    try expectArgs(q_pre ++ &[_][]const u8{"-dumpmachine"}, try argv(&f.ctx, .c, &.{"-dumpmachine"}));
    try expectArgs(q_pre ++ &[_][]const u8{"-print-file-name=libc.so"}, try argv(&f.ctx, .c, &.{"-print-file-name=libc.so"}));
    try expectArgs(q_pre ++ &[_][]const u8{"-v"}, try argv(&f.ctx, .c, &.{"-v"}));
    try expectArgs(q_pre ++ &[_][]const u8{"-###"}, try argv(&f.ctx, .c, &.{"-###"}));
    // with an input, -v is a verbose link again: the floor and the strip
    try expectArgs(pre ++ &[_][]const u8{ "-v", "-o", "m", "m.o", "-Wl,--strip-debug" }, try argv(&f.ctx, .c, &.{ "-v", "-o", "m", "m.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-v", "-c", "a.c" }, try argv(&f.ctx, .c, &.{ "-v", "-c", "a.c" }));
    // C++: zig's libc++; under R_ZIG_ENV_LIBS libstdc++'s headers around
    // the caller's (libstdcxx.zig)
    const cxx = try cxxEnv(&f);
    const cxx_head: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", linux_target };
    // the environment's prefix map (prefix_map.zig) after the target
    const m: Args = &.{envMap(&f, "cxx")};
    try expectArgs(try mem.concat(f.ctx.arena, []const u8, &.{ cxx_head, m, &.{ "-c", "a.cpp" } }), try argv(&f.ctx, .cxx, &.{ "-c", "a.cpp" }));
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try expectArgs(try mem.concat(f.ctx.arena, []const u8, &.{ cxx_head, m, cxx.pre, &.{ "-c", "a.cpp" }, cxx.post }), try argv(&f.ctx, .cxx, &.{ "-c", "a.cpp" }));
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
    _ = f.env.swapRemove("R_ZIG_EXTRA_ENV");
    // nothing is de-duplicated off macOS
    try expectArgs(pre ++ &[_][]const u8{ "-lm", "-lm", "-Wl,--strip-debug" }, try argv(&f.ctx, .c, &.{ "-lm", "-lm" }));
}

test "every OS: the baseline CPU, once, before the target and the caller's own -march/-mcpu; -mtune dropped" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // linux C++: zig's libc++, no headers added (an environment with
    // libstdc++'s, which only R_ZIG_ENV_LIBS uses)
    _ = try cxxEnv(&f);
    // no SDK (the fixture's xcrun runs nothing): macOS's target alone
    const mac: Args = &.{ "-target", (if (builtin.cpu.arch == .aarch64) "aarch64" else "x86_64") ++ "-native.13.0" };
    const targets = [_]struct { os: Ctx.Os, target: Args }{
        .{ .os = .linux, .target = &.{ "-target", linux_target } },
        .{ .os = .macos, .target = mac },
        // Windows: R's target since finding 29; before it none, and
        // without the flag zig compiled for the machine's own CPU
        .{ .os = .windows, .target = &.{ "-target", win_target, windows.iec_60559_types } },
    };
    for (targets) |t| {
        c.native(t.os);
        for ([_]Lang{ .c, .cxx }) |lang| {
            const head: Args = &.{ if (lang == .c) "cc" else "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" };
            // Windows: the object's CodeView name last (windows.objectName)
            const objname: Args = if (t.os == .windows) &.{ "-Xclang", "-object-file-name=a.o" } else &.{};
            // the environment's prefix map (prefix_map.zig) after the target
            const m: Args = &.{envMap(&f, "cxx")};
            // macOS C++ compiles: zig-toolchain-core's M-23 after the
            // caller's words (Apple's SDK 27 math.h and libc++'s float.h)
            const mods: Args = if (t.os == .macos and lang == .cxx) &.{"-fno-cxx-modules"} else &.{};
            try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, t.target, m, &.{ "-O2", "-c", "a.c", "-o", "a.o" }, mods, objname }), try argv(c, lang, &.{ "-O2", "-c", "a.c", "-o", "a.o" }));
            // a package's own CPU choice comes later, so zig takes it
            try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, t.target, m, &.{ "-march=native", "-mcpu=haswell", "-c", "a.c", "-o", "a.o" }, mods, objname }), try argv(c, lang, &.{ "-march=native", "-mcpu=haswell", "-c", "a.c", "-o", "a.o" }));
            // -mtune=, which zig would take as the CPU, goes; the rest stays
            try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, t.target, m, &.{ "-O2", "-march=haswell", "-mtune", "-c", "a.c", "-o", "a.o" }, mods, objname }), try argv(c, lang, &.{ "-mtune=native", "-O2", "-march=haswell", "-mtune=haswell", "-mtune", "-c", "a.c", "-o", "a.o" }));
            // links too: a shared library carries the objects' code
            const link = try argv(c, lang, &.{ "-shared", "-mtune=native", "-o", "pkg.so", "a.o" });
            try expectArgs(head, link[0..6]);
            var n: usize = 0;
            for (link) |x| {
                n += @intFromBool(mem.startsWith(u8, x, "-mcpu="));
                try testing.expect(!mem.startsWith(u8, x, "-mtune"));
            }
            try testing.expectEqual(1, n);
        }
    }
}

test "SONAME for lib*.so* only, first -o only, never over an explicit one" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try expectArgs(pre ++ &[_][]const u8{ "-Wl,-soname,libR.so", "-shared", "-o", "../lib/libR.so", "x.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "../lib/libR.so", "x.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-Wl,-soname,libfoo.something", "-shared", "-o", "libfoo.something", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-o", "libfoo.something" }));
    try expectArgs(pre ++ &[_][]const u8{ "-Wl,-soname,lib.so", "-shared", "-o", "lib.so", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-o", "lib.so" }));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "pkg.so", "-o", "libx.so", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-o", "pkg.so", "-o", "libx.so" }));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-Wl,-soname,x", "-o", "libx.so", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-Wl,-soname,x", "-o", "libx.so" }));
    try expectArgs(pre ++ &[_][]const u8{ "-o", "libx.so", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-o", "libx.so" }));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-Wl,--strip-debug" }, try argv(c, .c, &.{"-shared"}));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-olibx.so", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-olibx.so" }));
    // a word inside one argument counts, as it did in " $* "
    try expectArgs(pre ++ &[_][]const u8{ "-Wl,-soname,liby.so", "-DX=a -shared b", "-o", "liby.so", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-DX=a -shared b", "-o", "liby.so" }));
}

/// A decoy every environment test sets: an activated conda env with
/// OpenMP and zlib, which R is not installed in. Nothing may come from it.
fn decoy(f: *testutil.Fixture) !void {
    try f.tmp.dir.createDirPath(testing.io, "decoy/conda-meta");
    for ([_][]const u8{ "include/omp.h", "include/zlib.h", "lib/libomp.so", "lib/libz.so", "Library/include/omp.h", "Library/lib/libomp.lib", "Library/lib/libz.dll.a" }) |p| {
        try f.touch(f.fmt("decoy/{s}", .{p}));
    }
    try f.env.put("CONDA_PREFIX", f.path("decoy"));
}

fn expectNoDecoy(args: Args) !void {
    for (args) |x| try testing.expect(mem.find(u8, x, "decoy") == null);
}

/// rzig's path in an installed tree <name> (so <name>/lib exists), with
/// include/omp.h when `omp` and a conda-meta/ directory when `conda`.
fn tree(f: *testutil.Fixture, name: []const u8, conda: bool, omp: bool) ![]const u8 {
    try f.tmp.dir.createDirPath(testing.io, f.fmt("{s}/lib/R/bin/toolchain", .{name}));
    if (omp) try f.touch(f.fmt("{s}/include/omp.h", .{name}));
    if (conda) try f.tmp.dir.createDirPath(testing.io, f.fmt("{s}/conda-meta", .{name}));
    return f.path(f.fmt("{s}/lib/R/bin/toolchain/zig-cc", .{name}));
}

test "R's environment: -I, -L after the caller's, -lomp on -fopenmp links (standalone tree)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    c.self_exe = try tree(&f, "tree", false, true);
    const rh = f.path("tree/lib/R");
    const inc = f.fmt("-I{s}", .{f.path("tree/include")});
    const l = f.fmt("-L{s}", .{f.path("tree/lib")});
    const rinc = f.fmt("-I{s}/include", .{rh});
    const rlib = f.fmt("-L{s}/lib", .{rh});
    // a C compile's prefix map for the tree (prefix_map.zig)
    const m = envMap(&f, "tree");
    // R CMD SHLIB's compile and link lines with $(SHLIB_OPENMP_CFLAGS)
    // (Makeconf's CPPFLAGS and LDFLAGS empty)
    try expectArgs(
        pre ++ &[_][]const u8{ m, "-std=gnu23", rinc, "-DNDEBUG", "-fopenmp", "-fpic", "-O2", "-c", "a.c", "-o", "a.o", inc },
        try argv(c, .c, &.{ "-std=gnu23", rinc, "-DNDEBUG", "-fopenmp", "-fpic", "-O2", "-c", "a.c", "-o", "a.o" }),
    );
    try expectArgs(
        pre ++ &[_][]const u8{ "-std=gnu23", "-shared", rlib, "-o", "pkg.so", "a.o", "-fopenmp", rlib, "-lR", "-Wl,--strip-debug", l, inc, "-lomp", "-lc++" },
        try argv(c, .c, &.{ "-std=gnu23", "-shared", rlib, "-o", "pkg.so", "a.o", "-fopenmp", rlib, "-lR" }),
    );
    // a package's own -L comes before the environment's (R2): its bundled
    // libfoo wins over the environment's
    try expectArgs(
        pre ++ &[_][]const u8{ "-shared", rlib, "-o", "pkg.so", "a.o", "-L/opt/foo/lib", "-lfoo", "-lz", rlib, "-lR", "-Wl,--strip-debug", l, inc, "-lc++" },
        try argv(c, .c, &.{ "-shared", rlib, "-o", "pkg.so", "a.o", "-L/opt/foo/lib", "-lfoo", "-lz", rlib, "-lR" }),
    );
    // configure's ac_link
    try expectArgs(
        pre ++ &[_][]const u8{ m, "-std=gnu23", "-o", "conftest", "-O2", "conftest.c", "-lz", "-Wl,--strip-debug", l, inc },
        try argv(c, .c, &.{ "-std=gnu23", "-o", "conftest", "-O2", "conftest.c", "-lz" }),
    );
    // no -o (a.out); -lomp last
    try expectArgs(pre ++ &[_][]const u8{ m, "-O2", "-fopenmp", "test-omp.c", "-Wl,--strip-debug", l, inc, "-lomp" }, try argv(c, .c, &.{ "-O2", "-fopenmp", "test-omp.c" }));
    // the caller's own -lomp: none added; -fopenmp-simd counts (a substring, as in the shims)
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "dt.so", "a.o", "-fopenmp", "-lomp", "-Wl,--strip-debug", l, inc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "dt.so", "a.o", "-fopenmp", "-lomp" }));
    try expectArgs(pre ++ &[_][]const u8{ "-fopenmp-simd", "-o", "p", "a.o", "-Wl,--strip-debug", l, inc, "-lomp" }, try argv(c, .c, &.{ "-fopenmp-simd", "-o", "p", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-Xlinker", "-o", "-Xlinker", "x", "a.o", "-Wl,--strip-debug", l, inc }, try argv(c, .c, &.{ "-Xlinker", "-o", "-Xlinker", "x", "a.o" }));
    // compile only (-c -S -E -M -MM): headers, no -L, no -lomp
    inline for ([_][]const u8{ "-c", "-S", "-E", "-M", "-MM" }) |only| {
        const p = comptime if (mem.eql(u8, only, "-S")) pre_s else pre;
        try expectArgs(p ++ &[_][]const u8{ m, only, "-fopenmp", "a.c", inc }, try argv(c, .c, &.{ only, "-fopenmp", "a.c" }));
    }
}

fn hasWord(args: Args, w: []const u8) bool {
    for (args) |x| if (mem.eql(u8, x, w)) return true;
    return false;
}

test "-fopenmp executables: an rpath to the tree's libomp, none on shared links (FE1)" {
    inline for (.{ .linux, .macos }) |os| {
        var f: testutil.Fixture = undefined;
        try f.init(os);
        defer f.deinit();
        try decoy(&f);
        const c = &f.ctx;
        c.self_exe = try tree(&f, "tree", false, true);
        try f.touch(if (os == .macos) "tree/lib/libomp.dylib" else "tree/lib/libomp.so");
        const rp = f.fmt("-Wl,-rpath,{s}", .{f.path("tree/lib")});
        // a program that embeds R, linked with R CMD config's --ldflags
        const exe = try argv(c, .c, &.{ "embed.c", "-o", "embed", "-fopenmp", "-Ltree/lib/R/lib", "-lR" });
        try testing.expect(hasWord(exe, "-lomp") and hasWord(exe, rp));
        // a package's shared library: R has loaded libomp already
        const so = try argv(c, .c, &.{ if (os == .macos) "-dynamiclib" else "-shared", "-o", "p.so", "a.o", "-fopenmp" });
        try testing.expect(hasWord(so, "-lomp") and !hasWord(so, rp));
        // the caller's own -lomp: nothing added
        const own = try argv(c, .c, &.{ "-o", "x", "a.o", "-fopenmp", "-lomp" });
        try testing.expect(!hasWord(own, rp));
        // R_ZIG_ENV_RPATH=0: no rpath from rzig at all
        try f.env.put("R_ZIG_ENV_RPATH", "0");
        const none = try argv(c, .c, &.{ "embed.c", "-o", "embed", "-fopenmp" });
        try testing.expect(hasWord(none, "-lomp") and !hasWord(none, rp));
    }
}

test "-fopenmp executables in a conda env: its environment rpath only (FE1)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    c.self_exe = try tree(&f, "env", true, true);
    try f.touch("env/lib/libomp.so");
    const rp = f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")});
    const exe = try argv(c, .c, &.{ "embed.c", "-o", "embed", "-fopenmp" });
    var n: usize = 0;
    for (exe) |x| if (mem.eql(u8, x, rp)) {
        n += 1;
    };
    try testing.expectEqual(@as(usize, 1), n);
}

/// The `lib -l` lines among the warnings so far, which it forgets.
fn libLines(f: *testutil.Fixture) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = mem.splitScalar(u8, f.takeWarnings(), '\n');
    while (it.next()) |l| if (mem.find(u8, l, ": lib -l") != null) {
        try out.appendSlice(f.ctx.arena, l);
        try out.append(f.ctx.arena, '\n');
    };
    return out.items;
}

test "R_ZIG_ENV_LIBS (D9): zlib stays zig-zlib's: -lz its libz.a, its two headers alone before the environment's -I; nothing without zconf.h" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    c.self_exe = try tree(&f, "env", true, false);
    const zt = target.zigLibs(.linux, c.target.arch).?;
    const zl = f.path(f.fmt("env/zig-libs/{s}", .{zt}));
    try f.write(f.fmt("env/zig-libs/{s}/include/zlib.h", .{zt}), "/* zlib.h */\n", .default_file);
    try f.touch(f.fmt("env/zig-libs/{s}/include/curl/curl.h", .{zt}));
    try f.touch(f.fmt("env/zig-libs/{s}/lib/libz.a", .{zt}));
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try f.env.put("XDG_CACHE_HOME", f.path("cache"));
    // no zconf.h: zlib follows the switch
    for (try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o", "-lz" })) |w| try testing.expect(!mem.endsWith(u8, w, "libz.a"));
    try f.write(f.fmt("env/zig-libs/{s}/include/zconf.h", .{zt}), "/* zconf.h */\n", .default_file);
    const link = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o", "-lz" });
    const za = f.fmt("{s}/lib/libz.a", .{zl});
    var has_za = false;
    for (link) |w| has_za = has_za or mem.eql(u8, w, za);
    try testing.expect(has_za);
    for (link) |w| try testing.expect(!mem.eql(u8, w, "-lz"));
    const comp = try argv(c, .c, &.{ "-c", "h.c" });
    var inc: ?[]const u8 = null;
    for (comp) |w| if (mem.startsWith(u8, w, "-I") and mem.indexOf(u8, w, "zlib-include-") != null) {
        inc = w[2..];
    };
    const d = inc orelse return error.NoZlibInclude;
    try testing.expect(c.isFile(f.fmt("{s}/zlib.h", .{d})) and c.isFile(f.fmt("{s}/zconf.h", .{d})));
    // zig-libs' other headers stay out, and its include/ is not on the line
    try testing.expect(!c.isFile(f.fmt("{s}/curl/curl.h", .{d})));
    for (comp) |w| try testing.expect(!mem.eql(u8, w, f.fmt("-I{s}/include", .{zl})));
    // D10: `rzig zlib-pc`'s directory, zlib.pc alone: Cflags that
    // directory, Libs -lz, zig-zlib's version
    try f.write(f.fmt("env/zig-libs/{s}/lib/pkgconfig/zlib.pc", .{zt}), "Name: zlib\nVersion: 1.3.1\nLibs: -lz\n", .default_file);
    try f.touch(f.fmt("env/zig-libs/{s}/lib/pkgconfig/libcurl.pc", .{zt}));
    const pcd = (try ziglibs.zlibPcDir(c)) orelse return error.NoZlibPc;
    const pc = try std.Io.Dir.cwd().readFileAlloc(c.io, f.fmt("{s}/zlib.pc", .{pcd}), c.arena, .limited(1 << 16));
    try testing.expect(mem.indexOf(u8, pc, f.fmt("includedir={s}\n", .{d})) != null);
    try testing.expect(mem.indexOf(u8, pc, "Cflags: -I${includedir}\n") != null and mem.indexOf(u8, pc, "Libs: -lz\n") != null);
    try testing.expect(mem.indexOf(u8, pc, "Version: 1.3.1\n") != null);
    try testing.expect(!c.isFile(f.fmt("{s}/libcurl.pc", .{pcd})));
}

test "unix zig-libs (b16 T9): -I/-L before the environment's, no rpath, the iconv archive last; R_ZIG_ENV_LIBS: build 15's line, the caller's zig-libs words dropped" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    try f.touch("decoy/zig-libs/x86_64-linux-gnu/lib/libiconv.a");
    try f.touch("decoy/zig-libs/aarch64-linux-gnu/lib/libiconv.a");
    const c = &f.ctx;
    c.self_exe = try tree(&f, "env", true, false);
    const zt = target.zigLibs(.linux, c.target.arch).?;
    const zl = f.path(f.fmt("env/zig-libs/{s}", .{zt}));
    try f.touch(f.fmt("env/zig-libs/{s}/include/zlib.h", .{zt}));
    try f.touch(f.fmt("env/zig-libs/{s}/lib/libz.a", .{zt}));
    try f.touch("env/include/zlib.h");
    try f.touch("env/lib/libz.so");
    try f.touch("env/lib/libiconv.so");
    const env_l: Args = &.{ f.fmt("-L{s}/lib", .{zl}), f.fmt("-L{s}", .{f.path("env/lib")}), f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")}) };
    const env_i: Args = &.{ f.fmt("-I{s}/include", .{zl}), f.fmt("-I{s}", .{f.path("env/include")}) };
    // an object whose symbol string table names libiconv_open, one that
    // does not (its code or data bytes may: review 2 finding 6)
    try f.write("obj/a.o", try ziglibs.testObject(c.arena, "\x00libiconv_open\x00iconv\x00"), .default_file);
    try f.write("obj/b.o", try mem.concat(c.arena, u8, &.{ try ziglibs.testObject(c.arena, "\x00iconv_open\x00"), "libiconv_open in its data" }), .default_file);
    try f.write("obj/conftest.c", "#include <iconv.h>\nint main(void) { return iconv_open(\"a\", \"b\") == 0; }\n", .default_file);
    const ao = f.path("obj/a.o");
    const bo = f.path("obj/b.o");
    const link: Args = &.{ "-shared", "-o", "p.so", ao, "-lz", "-liconv", "-lm", "-lfoo" };
    // no libiconv.a in zig-libs: no archive
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, link, &.{"-Wl,--strip-debug"}, env_l, env_i, &.{"-lc++"} }), try argv(c, .c, link));
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{envMap(&f, "env")}, &.{ "-c", "a.c" }, env_i }), try argv(c, .c, &.{ "-c", "a.c" }));
    const iconv = f.fmt("{s}/lib/libiconv.a", .{zl});
    try f.touch(f.fmt("env/zig-libs/{s}/lib/libiconv.a", .{zt}));
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, link, &.{"-Wl,--strip-debug"}, env_l, env_i, &.{ "-lc++", iconv } }), try argv(c, .c, link));
    // only when the link's own code names libiconv: libR.so's libiconv_*
    // would pull the member into every package (stress leg 2)
    const nolink: Args = &.{ "-shared", "-o", "p.so", bo, "-lz", "-lm" };
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, nolink, &.{"-Wl,--strip-debug"}, env_l, env_i, &.{"-lc++"} }), try argv(c, .c, nolink));
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ "-o", "m", "m.o", "-Wl,--strip-debug" }, env_l, env_i }), try argv(c, .c, &.{ "-o", "m", "m.o" }));
    // a zig-libs archive over iconv an -l finds (libxml2.a): a member's
    // string table names it (its symbol table, empty here, would not)
    try f.write(f.fmt("env/zig-libs/{s}/lib/libxml2.a", .{zt}), try ziglibs.testArchive(c.arena, &.{}, &.{try ziglibs.testObject(c.arena, "\x00xmlInit\x00libiconv_open\x00")}), .default_file);
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ "-shared", "-o", "p.so", bo, "-lxml2", "-Wl,--strip-debug" }, env_l, env_i, &.{ "-lc++", iconv } }), try argv(c, .c, &.{ "-shared", "-o", "p.so", bo, "-lxml2" }));
    // a configure test compiled and linked at once: its source names iconv
    const conftest = f.path("obj/conftest.c");
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ envMap(&f, "env"), "-o", "conftest", conftest, "-Wl,--strip-debug" }, env_l, env_i, &.{iconv} }), try argv(c, .c, &.{ "-o", "conftest", conftest }));
    // in a response file (rzig build's objects.rsp)
    try f.write("obj/objs.rsp", ao, .default_file);
    const rsp = f.fmt("@{s}", .{f.path("obj/objs.rsp")});
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ "-shared", "-o", "p.so", rsp, "-Wl,--strip-debug" }, env_l, env_i, &.{ "-lc++", iconv } }), try argv(c, .c, &.{ "-shared", "-o", "p.so", rsp }));
    // once: the caller's own path kept
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ "-o", "m", ao, iconv, "-Wl,--strip-debug" }, env_l, env_i }), try argv(c, .c, &.{ "-o", "m", ao, iconv }));
    // none on a compile, -r, -nostdlib, or with no input
    for ([_]Args{ &.{ "-c", conftest }, &.{ "-r", "-o", "x.o", ao }, &.{ "-nostdlib", "-shared", "-o", "x.so", ao }, &.{"--version"} }) |x| {
        for (try argv(c, .c, x)) |w| try testing.expect(!mem.eql(u8, w, iconv));
    }
    // RZIG_TRACE: the file each -l binds, zig-libs' first (the
    // fixture's missing dso_fini.o warns too: only the lib lines here)
    _ = f.takeWarnings();
    try f.env.put("RZIG_TRACE", "1");
    _ = try argv(c, .c, link);
    try testing.expect(mem.find(u8, f.warnings.items, f.fmt("note: {s} added: {s} names libiconv", .{ iconv, ao })) != null);
    try testing.expectEqualStrings(f.fmt(
        \\rzig-test: lib -lz {s}/lib/libz.a
        \\rzig-test: lib -liconv {s}/lib/libiconv.a
        \\rzig-test: lib -lm (zig)
        \\rzig-test: lib -lfoo (none)
        \\rzig-test: lib -lc++ (zig)
        \\
    , .{ zl, zl }), try libLines(&f));
    // nothing on a compile
    _ = try argv(c, .c, &.{ "-c", "a.c" });
    try testing.expectEqualStrings("", f.takeWarnings());
    _ = f.env.swapRemove("RZIG_TRACE");
    // the switch: build 15's line; a zig-libs path from the caller (a
    // pkg-config answer, R5) goes, one word or two
    const plain_l: Args = &.{ f.fmt("-L{s}", .{f.path("env/lib")}), f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")}) };
    const plain_i: Args = &.{f.fmt("-I{s}", .{f.path("env/include")})};
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, link, &.{"-Wl,--strip-debug"}, plain_l, plain_i }), try argv(c, .c, link));
    const callers: Args = &.{ "-shared", "-o", "p.so", "a.o", f.fmt("-I{s}/include", .{zl}), "-L", f.fmt("{s}/lib", .{zl}), f.fmt("{s}/lib/libz.a", .{zl}), "-isystem", f.fmt("{s}/include/sub", .{zl}), f.fmt("-I{s}-x/include", .{zl}), f.fmt("-Wl,-L,{s}/lib", .{zl}), f.fmt("-Wl,-L{s}/lib", .{zl}), "-lz" };
    _ = f.takeWarnings();
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ "-shared", "-o", "p.so", "a.o", f.fmt("-I{s}-x/include", .{zl}), "-lz", "-Wl,--strip-debug" }, plain_l, plain_i }), try argv(c, .c, callers));
    // a dropped archive warns without RZIG_TRACE (review finding 7)
    try testing.expect(mem.find(u8, f.takeWarnings(), f.fmt("warning: R_ZIG_ENV_LIBS on: {s}/lib/libz.a dropped (a zig-libs archive", .{zl})) != null);
    try f.env.put("RZIG_TRACE", "1");
    _ = try argv(c, .c, callers);
    const traced = f.takeWarnings();
    try testing.expect(mem.find(u8, traced, "note: R_ZIG_ENV_LIBS on: -L ") != null);
    _ = f.env.swapRemove("RZIG_TRACE");
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
    try expectNoDecoy(try argv(c, .c, link));
    // a zig-libs archive with a symbol table: its names kept out of the
    // shared library's exports (ziglibs.hideScript; review finding 4)
    try f.env.put("XDG_CACHE_HOME", f.path("cache"));
    try f.write(f.fmt("env/zig-libs/{s}/lib/libz.a", .{zt}), try ziglibs.testArchive(c.arena, &.{"deflate"}, &.{}), .default_file);
    const hidden = try argv(c, .c, &.{ "-shared", "-o", "p.so", bo, "-lz" });
    const vs = hidden[hidden.len - 2 ..];
    try testing.expect(mem.startsWith(u8, vs[0], f.fmt("-Wl,--version-script={s}", .{f.path("cache/r-zig/version-script-")})));
    try testing.expectEqualStrings("-Wl,--undefined-version", vs[1]);
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    for (try argv(c, .c, &.{ "-shared", "-o", "p.so", bo, "-lz" })) |w| try testing.expect(mem.find(u8, w, "version-script") == null);
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
}

test "linux C++ with zig's libc++ (b16 T9; the only linux build, ENV-1 E6): no libstdc++ flags, -lstdc++ is -lc++, C shared links get -lc++; R_ZIG_ENV_LIBS: libstdc++'s line" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const cxx = try cxxEnv(&f);
    const cxx_pre: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", linux_target };
    const m: Args = &.{envMap(&f, "cxx")};
    const libstdcxx_compile = try mem.concat(c.arena, []const u8, &.{ cxx_pre, m, cxx.pre, &.{ "-c", "a.cpp" }, cxx.post });
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ cxx_pre, m, &.{ "-c", "a.cpp" } }), try argv(c, .cxx, &.{ "-c", "a.cpp" }));
    const l = f.fmt("-L{s}", .{f.path("cxx/lib")});
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ cxx_pre, &.{ "-shared", "-o", "p.so", "a.o", "-lc++", "-Wl,--strip-debug", l } }), try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o", "-lstdc++", "-lstdc++fs" }));
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ cxx_pre, &.{ "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug", l } }), try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o" }));
    // a C shared link (tok's cc-rs objects; CMake C targets): -lc++ last
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug", l, "-lc++" } }), try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" }));
    // a C executable (configure): nothing added
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, m, &.{ "-o", "conftest", "conftest.c", "-Wl,--strip-debug", l } }), try argv(c, .c, &.{ "-o", "conftest", "conftest.c" }));
    // R_ZIG_ENV_LIBS: build 15's libstdc++ line exactly, no -lc++
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try expectArgs(libstdcxx_compile, try argv(c, .cxx, &.{ "-c", "a.cpp" }));
    for (try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o", "-lstdc++" })) |w| try testing.expect(!mem.eql(u8, w, "-lc++"));
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
}

test "conda env: rpath into its lib after its -L; missing directories add nothing" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    c.self_exe = try tree(&f, "env", true, true);
    const inc = f.fmt("-I{s}", .{f.path("env/include")});
    const l = f.fmt("-L{s}", .{f.path("env/lib")});
    const rp = f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")});
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "z.so", "z.o", "-lz", "-Wl,--strip-debug", l, rp, inc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "z.so", "z.o", "-lz" }));
    // a package's own rpath and -L first (R2): its bundled libtbb.so.2
    // is found, at link and at load time, before the environment's
    try expectArgs(
        pre ++ &[_][]const u8{ "-shared", "-Ltbb/lib", "-Wl,-rpath,$ORIGIN/../lib", "-o", "p.so", "a.o", "-ltbb", "-Wl,--strip-debug", l, rp, inc, "-lc++" },
        try argv(c, .c, &.{ "-shared", "-Wl,-Ltbb/lib", "-Wl,-rpath,$ORIGIN/../lib", "-o", "p.so", "a.o", "-ltbb" }),
    );
    try expectArgs(pre ++ &[_][]const u8{ envMap(&f, "env"), "-c", "z.c", inc }, try argv(c, .c, &.{ "-c", "z.c" }));
    // no include/ (the wheel's r_zig/R): -L only; no omp.h: no -lomp
    c.self_exe = try tree(&f, "wheel", false, false);
    const wl = f.fmt("-L{s}", .{f.path("wheel/lib")});
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-Wl,--strip-debug", wl, "-lc++" }, try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ envMap(&f, "wheel"), "-fopenmp", "-c", "a.c" }, try argv(c, .c, &.{ "-fopenmp", "-c", "a.c" }));
}

test "R_ZIG_ENV_RPATH: 0 drops a conda env's rpath, origin puts $ORIGIN in its place, other values keep it" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    c.self_exe = try tree(&f, "env", true, true);
    const inc = f.fmt("-I{s}", .{f.path("env/include")});
    const l = f.fmt("-L{s}", .{f.path("env/lib")});
    const rp = f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")});
    try f.env.put("R_ZIG_ENV_RPATH", "0");
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "z.so", "z.o", "-lz", "-Wl,--strip-debug", l, inc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "z.so", "z.o", "-lz" }));
    // a package's own rpath is the package's: kept
    try expectArgs(
        pre ++ &[_][]const u8{ "-shared", "-Wl,-rpath,$ORIGIN/../lib", "-o", "p.so", "a.o", "-Wl,--strip-debug", l, inc, "-lc++" },
        try argv(c, .c, &.{ "-shared", "-Wl,-rpath,$ORIGIN/../lib", "-o", "p.so", "a.o" }),
    );
    // R_ZIG_EXTRA_ENV's conda env loses its rpath too
    try f.tmp.dir.createDirPath(testing.io, "extra/lib");
    try f.tmp.dir.createDirPath(testing.io, "extra/conda-meta");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("extra"));
    const xl = f.fmt("-L{s}", .{f.path("extra/lib")});
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "z.so", "z.o", "-Wl,--strip-debug", l, xl, inc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "z.so", "z.o" }));
    _ = f.env.swapRemove("R_ZIG_EXTRA_ENV");
    // empty is unset, as everywhere in rzig; "1" keeps it
    inline for ([_][]const u8{ "", "1" }) |v| {
        try f.env.put("R_ZIG_ENV_RPATH", v);
        try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "z.so", "z.o", "-Wl,--strip-debug", l, rp, inc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "z.so", "z.o" }));
    }
    // origin: $ORIGIN once, before the environments' -L, on links only
    try f.env.put("R_ZIG_ENV_RPATH", "origin");
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("extra"));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "z.so", "z.o", "-lz", "-Wl,--strip-debug", "-Wl,-rpath,$ORIGIN", l, xl, inc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "z.so", "z.o", "-lz" }));
    try expectArgs(pre ++ &[_][]const u8{ envMap(&f, "env"), envMap(&f, "extra"), "-c", "z.c", inc }, try argv(c, .c, &.{ "-c", "z.c" }));
    _ = f.env.swapRemove("R_ZIG_EXTRA_ENV");
    // a package's own rpath stays first
    try expectArgs(
        pre ++ &[_][]const u8{ "-shared", "-Wl,-rpath,$ORIGIN/../lib", "-o", "p.so", "a.o", "-Wl,--strip-debug", "-Wl,-rpath,$ORIGIN", l, inc, "-lc++" },
        try argv(c, .c, &.{ "-shared", "-Wl,-rpath,$ORIGIN/../lib", "-o", "p.so", "a.o" }),
    );
}

test "R CMD INSTALL into R's own library of its conda env: a relative rpath on shared links; absolute elsewhere (register M-13)" {
    inline for (.{ Ctx.Os.linux, Ctx.Os.macos }) |os| {
        var f: testutil.Fixture = undefined;
        try f.init(os);
        defer f.deinit();
        try decoy(&f);
        const c = &f.ctx;
        c.self_exe = try tree(&f, "env", true, true);
        try f.tmp.dir.createDirPath(testing.io, "env/lib/R/library");
        try f.tmp.dir.createDirPath(testing.io, "user-lib");
        const abs = f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")});
        const rel = if (os == .macos) "-Wl,-rpath,@loader_path/../../../.." else "-Wl,-rpath,$ORIGIN/../../../..";
        const has = struct {
            fn has(args: Args, w: []const u8) bool {
                for (args) |x| if (mem.eql(u8, x, w)) return true;
                return false;
            }
        }.has;
        // no R CMD INSTALL: the absolute rpath, as before
        var got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(has(got, abs) and !has(got, rel));
        // into R's own library: relative, in the absolute one's place
        try f.env.put("R_LIBRARY_DIR", f.path("env/lib/R/library"));
        got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(has(got, rel) and !has(got, abs));
        if (os == .macos) {
            got = try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", "a.o" });
            try testing.expect(has(got, rel) and !has(got, abs));
        }
        // the same library through another spelling of its path
        try f.env.put("R_LIBRARY_DIR", f.path("env/lib/R/library/../library"));
        got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(has(got, rel));
        // an R_ARCH component: one more level
        try f.env.put("R_ARCH", "/x64");
        got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(has(got, f.fmt("{s}/..", .{rel})));
        _ = f.env.swapRemove("R_ARCH");
        // an executable (a configure test): absolute
        got = try argv(c, .c, &.{ "-o", "conftest", "conftest.o" });
        try testing.expect(has(got, abs) and !has(got, rel));
        // a compile: no rpath at all
        got = try argv(c, .c, &.{ "-c", "a.c" });
        try testing.expect(!has(got, rel) and !has(got, abs));
        // a user library: absolute
        try f.env.put("R_LIBRARY_DIR", f.path("user-lib"));
        got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(has(got, abs) and !has(got, rel));
        // R_ZIG_ENV_RPATH keeps its meaning (E5): 0 none, origin its own
        try f.env.put("R_LIBRARY_DIR", f.path("env/lib/R/library"));
        try f.env.put("R_ZIG_ENV_RPATH", "0");
        got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(!has(got, rel) and !has(got, abs));
        try f.env.put("R_ZIG_ENV_RPATH", "origin");
        got = try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expect(!has(got, rel) and !has(got, abs) and has(got, if (os == .macos) "-Wl,-rpath,@loader_path" else "-Wl,-rpath,$ORIGIN"));
    }
}

test "linux C++ under R_ZIG_ENV_LIBS: libstdc++'s headers after the environments', its runtime on links, C links' -lstdc++, zig-cc -x c++, no input" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // the opt-in (envlibs.zig): libstdc++ for all C++ on linux
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    // a standalone tree: its runtime in lib/, the compilers group's
    // headers in libstdcxx/, the base's shims beside rzig
    c.self_exe = try tree(&f, "tree", false, false);
    try f.touch("tree/include/zlib.h");
    try f.touch("tree/lib/libstdc++.so.6");
    try f.touch("tree/lib/libgcc_s.so.1");
    const tc = f.path("tree/lib/R/bin/toolchain");
    try testutil.libstdcxx(&f, "tree/lib/R/bin/toolchain/libstdcxx", "15.3.0");
    try f.tmp.dir.createDirPath(testing.io, "tree/lib/R/bin/toolchain/libstdcxx-shim");
    const t = libstdcxx.triple(c);
    const g = f.fmt("{s}/libstdcxx/lib/gcc/{s}/15.3.0", .{ tc, t });
    const hdr: Args = &.{ f.fmt("-I{s}/libstdcxx-shim", .{tc}), f.fmt("-I{s}/include/c++", .{g}), f.fmt("-I{s}/include/c++/{s}", .{ g, t }), f.fmt("-I{s}/include/c++/backward", .{g}), "-D_GLIBCXX_SYSHDR" };
    const inc = f.fmt("-I{s}", .{f.path("tree/include")});
    const l = f.fmt("-L{s}", .{f.path("tree/lib")});
    const so = f.path("tree/lib/libstdc++.so.6");
    const gcc_s = f.path("tree/lib/libgcc_s.so.1");
    const cxx_head: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", linux_target };
    // a compile: the environment's -I first, then libstdc++'s
    const m = envMap(&f, "tree");
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ cxx_head, &.{ m, "-nostdinc++", "-c", "a.cpp", inc }, hdr }), try argv(c, .cxx, &.{ "-c", "a.cpp" }));
    // a link: -nostdlib++, and the runtime by path, last
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ cxx_head, &.{ "-nostdinc++", "-nostdlib++", "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug", l, inc }, hdr, &.{ so, gcc_s } }),
        try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o" }),
    );
    // a C link of C++ objects: -lstdc++ is the runtime, with libgcc_s
    // (zig would link its libunwind.a, and a throw aborts); -lgcc_s alone
    try expectArgs(pre ++ &[_][]const u8{ "-o", "m", "m.o", "t.o", so, gcc_s, "-Wl,--strip-debug", l, inc }, try argv(c, .c, &.{ "-o", "m", "m.o", "t.o", "-lstdc++" }));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "r.so", "a.o", gcc_s, "-Wl,--strip-debug", l, inc }, try argv(c, .c, &.{ "-shared", "-o", "r.so", "a.o", "-lgcc_s" }));
    // zig-cc with -x c++ is C++
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, &.{ m, "-nostdinc++", "-x", "c++", "-c", "a.c", inc }, hdr }), try argv(c, .c, &.{ "-x", "c++", "-c", "a.c" }));
    // no input: nothing added, and no headers needed
    try expectArgs(cxx_head ++ &[_][]const u8{ "--version", "-Wl,--strip-debug", l, inc }, try argv(c, .cxx, &.{"--version"}));
    c.self_exe = "/x/zig-out/bin/zig-cxx";
    // a query: the target without the glibc floor (M-21), as clang
    // answers it and then exits 1 with the floor; --version keeps it.
    // No strip word on a query (M-6): `-v` would link
    const unfloored = linux_target[0 .. linux_target.len - ".2.17".len];
    try testing.expectEqualStrings(unfloored, core.query_words.withoutGlibc(linux_target));
    const query_head: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", unfloored };
    try expectArgs(query_head ++ &[_][]const u8{"-dumpversion"}, try argv(c, .cxx, &.{"-dumpversion"}));
    try expectArgs(query_head ++ &[_][]const u8{"-v"}, try argv(c, .cxx, &.{"-v"}));
    // no headers anywhere: a compile stops with the compilers group's text
    try testing.expectError(error.NoLibstdcxx, argv(c, .cxx, &.{ "-c", "a.cpp" }));
    try testing.expect(mem.find(u8, f.takeWarnings(), "Compiling needs the r-zig compilers") != null);
    // macOS and Windows: libc++, unchanged
    c.native(.macos);
    for (try argv(c, .cxx, &.{ "-c", "a.cpp" })) |x| try testing.expect(mem.find(u8, x, "libstdc") == null and !mem.eql(u8, x, "-nostdinc++"));
}

test "R_ZIG_EXTRA_ENV: after R's own; with no R tree; the decoy never" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    _ = try tree(&f, "env", true, true);
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    const einc = f.fmt("-I{s}", .{f.path("env/include")});
    const el = f.fmt("-L{s}", .{f.path("env/lib")});
    const erp = f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")});
    // the dev tree under pixi: the tree's own, then the pixi env's
    c.self_exe = try tree(&f, "tree", false, true);
    const inc = f.fmt("-I{s}", .{f.path("tree/include")});
    const l = f.fmt("-L{s}", .{f.path("tree/lib")});
    try expectArgs(
        pre ++ &[_][]const u8{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-Wl,--strip-debug", l, el, erp, inc, einc, "-lomp", "-lc++" },
        try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o" }),
    );
    // a bare copy of rzig: the extra environment alone
    c.self_exe = "/x/zig-out/bin/zig-cc";
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug", el, erp, einc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" }));
    // and none at all: the caller's arguments only, CONDA_PREFIX or not
    _ = f.env.swapRemove("R_ZIG_EXTRA_ENV");
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-fopenmp", "-c", "a.c" }, try argv(c, .c, &.{ "-fopenmp", "-c", "a.c" }));
    // linux C++ needs libstdc++'s headers and runtime: an environment
    // that is not the decoy
    _ = try cxxEnv(&f);
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        c.native(os);
        c.self_exe = null;
        try expectNoDecoy(try argv(c, .cxx, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-lz" }));
        c.self_exe = try tree(&f, "tree2", false, false);
        try expectNoDecoy(try argv(c, .cxx, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-lz" }));
        try expectNoDecoy(try argv(c, .cxx, &.{ "-fopenmp", "-c", "a.cpp" }));
    }
}

test "Windows: -idirafter, no rpath, -lz and -lomp through the environment's -L" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    try f.env.put("PATH", f.path("nothing"));
    try f.tmp.dir.createDirPath(testing.io, "env/conda-meta");
    for ([_][]const u8{ "env/Library/include/omp.h", "env/Library/include/zlib.h", "env/Library/lib/libomp.lib", "env/Library/lib/libz.dll.a", "env/Library/lib/R/bin/toolchain/gcc.exe" }) |p| try f.touch(p);
    // installed: <prefix>/Library/lib/R/bin/toolchain/gcc.exe
    c.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    const inc = f.path("env/Library/include");
    const l = f.fmt("-L{s}", .{f.path("env/Library/lib")});
    const omp = f.path("env/Library/lib/libomp.lib");
    const z = f.path("env/Library/lib/libz.dll.a");
    // the environment's root, without /Library, as a prefix map (prefix_map.zig)
    try expectArgs(&.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types, envMap(&f, "env"), "-c", "z.c", "-o", "z.o", "-idirafter", inc, "-Xclang", "-object-file-name=z.o" }, try argv(c, .c, &.{ "-c", "z.c", "-o", "z.o" }));
    try expectArgs(
        &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", z, "-Wl,-Brepro", l, "-idirafter", inc, omp, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" },
        try argv(c, .cxx, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-lz" }),
    );
    // the caller's -lomp, resolved the same way; none added
    try expectArgs(
        &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", omp, "-Wl,-Brepro", l, "-idirafter", inc, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" },
        try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-lomp" }),
    );
}

test "Windows: a zig-libs -I (LOCAL_SOFT's, R_ZIG_LIBS spelled as Rcmd_environ does) becomes -idirafter, in place, not added twice" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    try f.env.put("PATH", f.path("nothing"));
    const triple = target.zig(.windows, c.target.arch).?;
    for ([_][]const u8{ "env/Library/include/zlib.h", "env/Library/lib/R/bin/toolchain/gcc.exe", f.fmt("env/Library/zig-libs/{s}/include/gdal.h", .{triple}), f.fmt("env/Library/zig-libs/{s}/include/nlopt/nlopt.h", .{triple}), f.fmt("env/Library/zig-libs/{s}/lib/libz.a", .{triple}) }) |p| try f.touch(p);
    c.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    const inc = f.path("env/Library/include");
    const zinc = f.path(f.fmt("env/Library/zig-libs/{s}/include", .{triple}));
    const head: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types };
    // R's environment's prefix map (prefix_map.zig)
    const m: Args = &.{envMap(&f, "env")};
    // Rcmd_environ's R_ZIG_LIBS: ${R_HOME}/../../zig-libs/<triple>, and
    // make's -I"$(LOCAL_SOFT)/include" (a caller may spell it with `\`
    // and another case)
    const rzl = f.fmt("{s}/../../zig-libs/{s}", .{ f.path("env/Library/lib/R"), triple });
    try f.env.put("R_ZIG_LIBS", rzl);
    const local = f.fmt("{s}/include", .{rzl});
    const upper = try std.ascii.allocUpperString(c.arena, try mem.replaceOwned(u8, c.arena, local, "/", "\\"));
    const sub = f.fmt("{s}/include/nlopt", .{rzl});
    // joined and separate -I, the include dir and one below it; other -I
    // (a package's own, a name that only starts like zig-libs') kept, in
    // their places; zig-libs' include/ not added again after them
    const other = f.fmt("{s}2/include", .{rzl});
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, m, &.{ "-I.", "-idirafter", local, "-Ipkg/inc", "-idirafter", upper, "-idirafter", sub, f.fmt("-I{s}", .{other}), "-c", "a.cpp", "-o", "a.o", "-idirafter", inc, "-Xclang", "-object-file-name=a.o" } }),
        try argv(c, .cxx, &.{ "-I.", f.fmt("-I{s}", .{local}), "-Ipkg/inc", "-I", upper, f.fmt("-I{s}", .{sub}), f.fmt("-I{s}", .{other}), "-c", "a.cpp", "-o", "a.o" }),
    );
    // LOCAL_LIBS: -L<zig-libs>/lib/x64 (none) dropped, -L<zig-libs>/lib
    // kept, as an -L elsewhere that does not exist
    const objects: Args = &.{ "-shared", "-o", "p.dll", "a.o" };
    const link = try argv(c, .cxx, try mem.concat(c.arena, []const u8, &.{ objects, &.{ f.fmt("-L{s}/lib/x64", .{rzl}), "-L", f.fmt("{s}/lib/x64", .{rzl}), f.fmt("-L{s}/lib", .{rzl}), "-Lnowhere" } }));
    var lflags: std.ArrayList([]const u8) = .empty;
    for (link) |x| if (mem.startsWith(u8, x, "-L")) try lflags.append(c.arena, x);
    try expectArgs(&.{ f.fmt("-L{s}/lib", .{rzl}), "-Lnowhere", f.fmt("-L{s}", .{f.path(f.fmt("env/Library/zig-libs/{s}/lib", .{triple}))}), f.fmt("-L{s}", .{f.path("env/Library/lib")}) }, lflags.items);
    // no -I of it: zig-libs' include/ first, as before
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, m, &.{ "-c", "a.cpp", "-o", "a.o", "-idirafter", zinc, "-idirafter", inc, "-Xclang", "-object-file-name=a.o" } }),
        try argv(c, .cxx, &.{ "-c", "a.cpp", "-o", "a.o" }),
    );
    // without R_ZIG_LIBS (outside R CMD): the environment's own zig-libs
    // still counts, spelled as rzig finds it
    _ = f.env.swapRemove("R_ZIG_LIBS");
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, m, &.{ "-idirafter", zinc, "-c", "a.cpp", "-o", "a.o", "-idirafter", inc, "-Xclang", "-object-file-name=a.o" } }),
        try argv(c, .cxx, &.{ f.fmt("-I{s}", .{zinc}), "-c", "a.cpp", "-o", "a.o" }),
    );
    // R_ZIG_LIBS alone (no zig-libs in R's env; a user's LOCAL_SOFT tree)
    c.self_exe = null;
    try f.env.put("R_ZIG_LIBS", f.path("soft"));
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, &.{ "-idirafter", f.path("soft/include"), "-I", f.path("softer/include"), "-c", "a.cpp", "-o", "a.o", "-Xclang", "-object-file-name=a.o" } }),
        try argv(c, .cxx, &.{ "-I", f.path("soft/include"), "-I", f.path("softer/include"), "-c", "a.cpp", "-o", "a.o" }),
    );
    // linux: never (no zig-libs there)
    c.native(.linux);
    c.self_exe = null;
    const l = try argv(c, .c, &.{ f.fmt("-I{s}", .{f.path("soft/include")}), "-c", "a.c" });
    for (l) |x| try testing.expect(!mem.eql(u8, x, "-idirafter"));
}

test "Windows on ARM: the environment's headers and libraries; Rtools' unresolved curl closure dropped" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    c.target.arch = .aarch64;
    const a64 = target.zig(.windows, .aarch64).?;
    try f.env.put("PATH", f.path("nothing"));
    for ([_][]const u8{ "env/Library/include/zlib.h", "env/Library/lib/libomp.lib", "env/Library/lib/libz.dll.a", "env/Library/lib/R/bin/toolchain/gcc.exe", "env/Library/lib/R/bin/toolchain/clear_cache.o", "rtools/include/nlopt.h", "rtools/lib/libnlopt.a", "rtools/lib/libidn2.a" }) |p| try f.touch(p);
    c.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    const inc = f.path("env/Library/include");
    const l = f.fmt("-L{s}", .{f.path("env/Library/lib")});
    const omp = f.path("env/Library/lib/libomp.lib");
    const cc_o = f.path("env/Library/lib/R/bin/toolchain/clear_cache.o");
    try expectArgs(&.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", a64, windows.iec_60559_types, envMap(&f, "env"), "-c", "a.cpp", "-o", "a.o", "-idirafter", inc, "-Xclang", "-object-file-name=a.o" }, try argv(c, .cxx, &.{ "-c", "a.cpp", "-o", "a.o" }));
    // -lnlopt: in no -L directory, kept (zig then stops at it); -lidn2:
    // Rtools' curl closure, in no -L directory, dropped; -lz and -lomp:
    // the environment's (libz.dll.a and libomp.lib by path)
    try expectArgs(
        &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", a64, windows.iec_60559_types, cc_o, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-o", "pkg.dll", "a.o", "-lnlopt", omp, f.path("env/Library/lib/libz.dll.a"), "-Wl,-Brepro", l, "-idirafter", inc, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" },
        try argv(c, .cxx, &.{ "-shared", "-o", "pkg.dll", "a.o", "-lnlopt", "-lidn2", "-lomp", "-lz" }),
    );
    // conda-forge's real names: z.lib and libomp.lib. -lz is left to zig,
    // which takes the environment's z.lib; a -fopenmp link gets the
    // environment's libomp.lib
    try f.tmp.dir.deleteFile(testing.io, "env/Library/lib/libz.dll.a");
    try f.touch("env/Library/lib/z.lib");
    try f.touch("env/Library/include/omp.h");
    try expectArgs(
        &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", a64, windows.iec_60559_types, cc_o, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-lz", "-Wl,-Brepro", l, "-idirafter", inc, omp, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" },
        try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-lz" }),
    );
    try testing.expectEqualStrings("", f.takeWarnings());
    // an environment without llvm-openmp: no -lomp
    try f.tmp.dir.deleteFile(testing.io, "env/Library/include/omp.h");
    try f.tmp.dir.deleteFile(testing.io, "env/Library/lib/libomp.lib");
    try expectArgs(
        &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", a64, windows.iec_60559_types, cc_o, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-Wl,-Brepro", l, "-idirafter", inc, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" },
        try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o" }),
    );
    // an import library in the environment's lib/: by path
    try f.touch("env/Library/lib/libboost_thread-mt-a64.dll.a");
    try expectArgs(
        &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", a64, windows.iec_60559_types, cc_o, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-o", "pkg.dll", "a.o", f.path("env/Library/lib/libboost_thread-mt-a64.dll.a"), "-Wl,-Brepro", l, "-idirafter", inc, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" },
        try argv(c, .c, &.{ "-shared", "-o", "pkg.dll", "a.o", "-lboost_thread-mt-a64" }),
    );
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "the toolchain's openmp/: headers on every call, -lomp on -fopenmp links, only with the base's libomp (B40)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    // a standalone tree after phase 3: no include/omp.h of its own
    c.self_exe = try tree(&f, "tree", false, false);
    try f.touch("tree/lib/R/bin/toolchain/openmp/include/omp.h");
    const l = f.fmt("-L{s}", .{f.path("tree/lib")});
    const oinc = f.fmt("-I{s}", .{f.path("tree/lib/R/bin/toolchain/openmp/include")});
    // a tree without libomp (none is built today): nothing from openmp/
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-Wl,--strip-debug", l, "-lc++" }, try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o" }));
    const m = envMap(&f, "tree");
    try expectArgs(pre ++ &[_][]const u8{ m, "-fopenmp", "-c", "a.c" }, try argv(c, .c, &.{ "-fopenmp", "-c", "a.c" }));
    // R's tree: libomp.so in <top>/lib, where -lomp then finds it
    try f.touch("tree/lib/libomp.so");
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-fopenmp", "-o", "p.so", "a.o", "-Wl,--strip-debug", l, oinc, "-lomp", "-lc++" }, try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "p.so", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ m, "-c", "a.c", oinc }, try argv(c, .c, &.{ "-c", "a.c" }));
    // the caller's own -lomp: none added
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-fopenmp", "-o", "dt.so", "a.o", "-lomp", "-Wl,--strip-debug", l, oinc, "-lc++" }, try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "dt.so", "a.o", "-lomp" }));
    // after R's own environment's headers, before R_ZIG_EXTRA_ENV's
    try f.touch("tree/include/zlib.h");
    _ = try tree(&f, "env", true, true);
    try f.env.put("R_ZIG_EXTRA_ENV", f.path("env"));
    try expectArgs(
        pre ++ &[_][]const u8{ envMap(&f, "env"), m, "-c", "a.c", f.fmt("-I{s}", .{f.path("tree/include")}), oinc, f.fmt("-I{s}", .{f.path("env/include")}) },
        try argv(c, .c, &.{ "-c", "a.c" }),
    );
}

test "Windows: the toolchain's openmp/: -idirafter, -L openmp/lib and libomp.lib, with libomp.dll beside R.dll" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    try f.env.put("PATH", f.path("nothing"));
    for ([_][]const u8{ "env/Library/lib/R/bin/toolchain/gcc.exe", "env/Library/lib/R/bin/toolchain/openmp/include/omp.h", "env/Library/lib/R/bin/toolchain/openmp/lib/libomp.lib" }) |p| try f.touch(p);
    c.self_exe = f.path("env/Library/lib/R/bin/toolchain/gcc.exe");
    const head: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types };
    const implib: Args = &.{ "-Xlinker", "--out-implib=pkg.dll.rzig.lib" };
    const l = f.fmt("-L{s}", .{f.path("env/Library/lib")});
    const ol = f.fmt("-L{s}", .{f.path("env/Library/lib/R/bin/toolchain/openmp/lib")});
    const oinc = f.path("env/Library/lib/R/bin/toolchain/openmp/include");
    const omp = f.path("env/Library/lib/R/bin/toolchain/openmp/lib/libomp.lib");
    // no libomp.dll beside R.dll: nothing from openmp/
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, implib, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-Wl,-Brepro", l, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" } }), try argv(c, .cxx, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o" }));
    // R_HOME/bin$(R_ARCH): bin/x64 on x86_64, bin on aarch64
    try f.touch(f.fmt("env/Library/lib/R/bin{s}/libomp.dll", .{target.rArch(.windows, c.target.arch)}));
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, implib, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o", "-Wl,-Brepro", l, ol, "-idirafter", oinc, omp, "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" } }),
        try argv(c, .cxx, &.{ "-shared", "-fopenmp", "-o", "pkg.dll", "a.o" }),
    );
    // a compile: the headers only
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, &.{ envMap(&f, "env"), "-c", "a.cpp", "-o", "a.o", "-idirafter", oinc, "-Xclang", "-object-file-name=a.o" } }), try argv(c, .cxx, &.{ "-c", "a.cpp", "-o", "a.o" }));
}

test "Windows: R's target, the Fortran runtime before the -l lookup" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try f.env.put("PATH", f.path("nothing"));
    try f.touch("d/libz.dll.a");
    const l = f.fmt("-L{s}", .{f.path("d")});
    try expectArgs(
        &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types, "-Xlinker", "--out-implib=pkg.dll.rzig.lib", "-shared", "-o", "pkg.dll", "a.o", l, f.path("d/libz.dll.a"), "-Wl,-Brepro", "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" },
        try argv(&f.ctx, .c, &.{ "-shared", "-o", "pkg.dll", "a.o", l, "-lz", "-lflang_rt.runtime" }),
    );
}

test "every OS: -lgfortran and -lquadmath link flang's runtime, once; no gfortran is asked" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-ins for flang and gfortran
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const rd = f.path("llvm/lib/clang/23");
    try f.touch("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a");
    const rt = f.path("llvm/lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a");
    try f.write("bin/flang", f.fmt("#!/bin/sh\n[ \"$1\" = -print-resource-dir ] && printf '%s\\n' '{s}'\n", .{rd}), .fromMode(0o755));
    // an Rtools gfortran, which Windows asked for its libdir before
    try f.touch("gcc/libgfortran.dll.a");
    try f.write("bin/gfortran", f.fmt("#!/bin/sh\n: > '{s}'\necho '{s}'\n", .{ f.path("gfortran-ran"), f.path("gcc/libgfortran.dll.a") }), .fromMode(0o755));
    try f.env.put("PATH", f.path("bin"));
    const mac: Args = &.{ "-target", (if (builtin.cpu.arch == .aarch64) "aarch64" else "x86_64") ++ "-native.13.0" };
    // linux C shared links: zig's libc++ last (libstdcxx.toLibcxx)
    const targets = [_]struct { os: Ctx.Os, target: Args, tail: Args = &.{}, implib: Args = &.{}, ws2: Args = &.{} }{
        .{ .os = .linux, .target = &.{ "-target", linux_target }, .tail = &.{ "-Wl,--strip-debug", "-lc++" } },
        .{ .os = .macos, .target = mac, .tail = &.{"-Wl,--strip-debug"} },
        .{ .os = .windows, .target = &.{ "-target", win_target, windows.iec_60559_types }, .tail = &.{"-Wl,-Brepro"}, .implib = &.{ "-Xlinker", "--out-implib=p.so.rzig.lib" }, .ws2 = &.{ "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" } },
    };
    for (targets) |t| {
        c.native(t.os);
        const head: Args = &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" };
        // R CMD SHLIB's link of a package whose Makevars was written for
        // gcc (PKG_LIBS = -lgfortran -lquadmath), then $(FLIBS)
        try expectArgs(
            try mem.concat(c.arena, []const u8, &.{ head, t.target, t.implib, &.{ "-shared", "-o", "p.so", "a.o", "-L/r/lib", rt, "-lm" }, t.tail, t.ws2 }),
            try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o", "-L/r/lib", "-lgfortran", "-lquadmath", "-lflang_rt.runtime", "-lm" }),
        );
        // either alone
        for ([_][]const u8{ "-lgfortran", "-lquadmath" }) |l| {
            try expectArgs(
                try mem.concat(c.arena, []const u8, &.{ head, t.target, t.implib, &.{ "-shared", "-o", "p.so", "a.o", rt }, t.tail, t.ws2 }),
                try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o", l }),
            );
        }
    }
    try testing.expect(!f.ctx.exists(f.path("gfortran-ran")));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "macOS: target, SONAME, -l de-duplicated with the environment's, SDK -L last on links only, --strip-debug" {
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-in for xcrun
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    try decoy(&f);
    const c = &f.ctx;
    try f.write("bin/xcrun", "#!/bin/sh\necho /SDK\n", .fromMode(0o755));
    c.xcrun = f.path("bin/xcrun");
    try f.env.put("PATH", f.path("nothing"));
    c.self_exe = try tree(&f, "env", true, true);
    const inc = f.fmt("-I{s}", .{f.path("env/include")});
    const l = f.fmt("-L{s}", .{f.path("env/lib")});
    const rp = f.fmt("-Wl,-rpath,{s}", .{f.path("env/lib")});
    const t: Args = &.{ "-target", (if (builtin.cpu.arch == .aarch64) "aarch64" else "x86_64") ++ "-native.13.0", "-F/SDK/System/Library/Frameworks" };
    try expectArgs(
        &[_][]const u8{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" } ++ t ++ &[_][]const u8{ "-Wl,-soname,libx.so", "-shared", "-fopenmp", "-o", "libx.so", "-L/r", "-lR", "-lomp", "-Wl,--strip-debug", l, rp, inc, "-L/SDK/usr/lib" },
        try argv(c, .c, &.{ "-shared", "-fopenmp", "-o", "libx.so", "-L/r", "-lR", "-lomp", "-lR", "-lflang_rt.runtime", "-lomp" }),
    );
    // data.table: -lomp added once, then no second from the caller's; compiles get no SDK -L;
    // a C++ compile gets zig-toolchain-core's M-23 after the caller's words
    try expectArgs(
        &[_][]const u8{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" } ++ t ++ &[_][]const u8{ envMap(&f, "env"), "-Xclang", "-fopenmp", "-c", "a.cpp", "-fno-cxx-modules", inc },
        try argv(c, .cxx, &.{ "-Xclang", "-fopenmp", "-c", "a.cpp" }),
    );
    try expectArgs(
        &[_][]const u8{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" } ++ t ++ &[_][]const u8{ "-dynamiclib", "-o", "p.so", "a.o", "-L/env/lib", "-lomp", "-fopenmp", "-Wl,--strip-debug", l, rp, inc, "-L/SDK/usr/lib" },
        try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", "a.o", "-L/env/lib", "-lomp", "-fopenmp", "-lomp" }),
    );
    // a version query: -c, so zig writes no a.o, and no link flags
    try expectArgs(
        &[_][]const u8{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" } ++ t ++ &[_][]const u8{ "--version", "-c", inc },
        try argv(c, .c, &.{"--version"}),
    );
    // a standalone tree: its -L before the SDK's, so its libz wins
    c.self_exe = try tree(&f, "tree", false, false);
    try expectArgs(
        &[_][]const u8{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" } ++ t ++ &[_][]const u8{ "-dynamiclib", "-o", "z.so", "z.o", "-lz", "-Wl,--strip-debug", f.fmt("-L{s}", .{f.path("tree/lib")}), "-L/SDK/usr/lib" },
        try argv(c, .c, &.{ "-dynamiclib", "-o", "z.so", "z.o", "-lz", "-lz" }),
    );
}

test "every OS: -fvisibility=default before the caller's, not for plain assembly" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        c.native(os);
        const got = try argv(c, .c, &.{ "-fvisibility=hidden", "-c", "a.c", "-o", "a.o" });
        try testing.expectEqualStrings("-fvisibility=default", got[2]);
        var at: usize = 0;
        for (got, 0..) |x, i| if (mem.eql(u8, x, "-fvisibility=hidden")) {
            at = i;
        };
        try testing.expect(at > 2);
        try testing.expectEqualStrings("-fvisibility=default", (try argv(c, .c, &.{ "-c", "a.S", "-o", "a.o" }))[2]);
        for ([_]Args{ &.{ "-c", "a.s", "-o", "a.o" }, &.{ "-x", "assembler", "-c", "a.asm", "-o", "a.o" } }) |asm_args| {
            for (try argv(c, .c, asm_args)) |x| try testing.expect(!mem.eql(u8, x, "-fvisibility=default"));
        }
    }
    _ = f.takeWarnings();
}

test "every OS: -Wno-error=date-time always; -g0 unless the caller passes a -g option" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // linux C++ needs libstdc++ (libstdcxx.zig)
    _ = try cxxEnv(&f);
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        c.native(os);
        const plain = try argv(c, .c, &.{ "-O2", "-c", "a.c", "-o", "a.o" });
        try expectArgs(&.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" }, plain[0..6]);
        // links too: the same flags (a link's output does not change)
        try expectArgs(&.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0" }, (try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o" }))[0..6]);
        for ([_][]const u8{ "-g", "-g0", "-g1", "-g3", "-ggdb", "-ggdb3", "-gdwarf-4", "-gdwarf", "-gline-tables-only", "-gsplit-dwarf", "-gz" }) |g| {
            const got = try argv(c, .c, &.{ "-O2", g, "-c", "a.c", "-o", "a.o" });
            try expectArgs(&.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time" }, got[0..5]);
            var n: usize = 0;
            for (got) |x| n += @intFromBool(mem.eql(u8, x, "-g0"));
            try testing.expectEqual(@as(usize, @intFromBool(mem.eql(u8, g, "-g0"))), n);
        }
    }
    // a caller's -Werror=date-time comes after ours, so it wins
    c.native(.linux);
    try expectArgs(pre ++ &[_][]const u8{ envMap(&f, "cxx"), "-Werror=date-time", "-c", "a.c" }, try argv(c, .c, &.{ "-Werror=date-time", "-c", "a.c" }));
}

test "linux links without a -g option or an object with debug info: --strip-debug, after the SONAME and --undefined-version" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // a package's library and an executable (configure's, CMake's), C and C++
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "pkg.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "pkg.so", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-o", "conftest", "conftest.c", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-o", "conftest", "conftest.c" }));
    // C++: right after the caller's words, libstdc++'s flags after it
    // (libstdcxx.zig)
    _ = try cxxEnv(&f);
    {
        const got = try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o" });
        const i = for (got, 0..) |x, k| {
            if (mem.eql(u8, x, "a.o")) break k;
        } else return error.TestUnexpectedResult;
        try testing.expectEqualStrings("-Wl,--strip-debug", got[i + 1]);
    }
    _ = f.env.swapRemove("R_ZIG_EXTRA_ENV");
    // before the caller's arguments
    try expectArgs(
        pre ++ &[_][]const u8{ "-Wl,-soname,libx.so", "-Wl,--undefined-version", "-shared", "-Wl,--version-script=v", "-o", "libx.so", "a.o", "-Wl,--strip-debug", "-lc++" },
        try argv(c, .c, &.{ "-shared", "-Wl,--version-script=v", "-o", "libx.so", "a.o" }),
    );
    // any -g option on the link line keeps the debug info, -g0 included
    for ([_][]const u8{ "-g", "-g0", "-g3", "-ggdb", "-gdwarf-4", "-gline-tables-only", "-gsplit-dwarf" }) |g| {
        try expectArgs(
            &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-target", linux_target, "-shared", g, "-o", "p.so", "a.o", "-lc++" },
            try argv(c, .c, &.{ "-shared", g, "-o", "p.so", "a.o" }),
        );
    }
    // an input object with debug info keeps it: -g on the compile lines
    // only (pkgbuild's compile_dll(debug = TRUE)); sharedRules
    try f.write("dbg.o", @embedFile("testdata/f-g.o"), .default_file);
    const dbg = f.path("dbg.o");
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "p.so", "a.o", dbg, "-lR", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o", dbg, "-lR" }));
    // compiles: none
    inline for ([_][]const u8{ "-c", "-S", "-E", "-M", "-MM" }) |only| {
        const p = comptime if (mem.eql(u8, only, "-S")) pre_s else pre;
        try expectArgs(p ++ &[_][]const u8{ only, "a.c" }, try argv(c, .c, &.{ only, "a.c" }));
    }
    // a command that links nothing gets it too; zig ignores it there
    try expectArgs(pre ++ &[_][]const u8{ "--version", "-Wl,--strip-debug" }, try argv(c, .c, &.{"--version"}));
    // Windows: none (macOS: the next test)
    c.native(.windows);
    for ([_]Args{ &.{ "-shared", "-o", "p.so", "a.o" }, &.{ "-o", "prog", "a.o" } }) |args| {
        for (try argv(c, .cxx, args)) |x| try testing.expect(!mem.eql(u8, x, "-Wl,--strip-debug"));
    }
}

test "macOS without an SDK (no Command Line Tools): a link warns once, a compile and a version query do not (M-28)" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    if (builtin.os.tag == .windows) return error.SkipZigTest; // shell-script stand-in for xcrun
    // the fixture's xcrun does not exist (a dry run on another OS): no warning
    _ = try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", "a.o", "-lz" });
    try testing.expectEqualStrings("", f.takeWarnings());
    // /usr/bin/xcrun without the Command Line Tools: an error on stderr,
    // nothing on stdout, exit 1
    try f.write("bin/xcrun", "#!/bin/sh\necho 'xcrun: error: invalid active developer path' >&2; exit 1\n", .fromMode(0o755));
    c.xcrun = f.path("bin/xcrun");
    _ = try argv(c, .c, &.{ "-c", "a.c", "-o", "a.o" });
    _ = try argv(c, .c, &.{"--version"});
    try testing.expectEqualStrings("", f.takeWarnings());
    _ = try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", "a.o", "-lz" });
    try testing.expectEqualStrings(f.fmt("rzig-test: {s}\n", .{darwin.no_sdk}), f.takeWarnings());
    // with an SDK: no warning
    try f.write("bin/xcrun", "#!/bin/sh\necho /SDK\n", .fromMode(0o755));
    _ = try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", "a.o", "-lz" });
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "macOS links without a -g option or an object with debug info: --strip-debug, as on linux" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    // no SDK (the fixture's xcrun runs nothing): macOS's target alone
    const head: Args = &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time" };
    const t: Args = &.{ "-target", (if (builtin.cpu.arch == .aarch64) "aarch64" else "x86_64") ++ "-native.13.0" };
    const g0 = head ++ &[_][]const u8{"-g0"} ++ t;
    const strip: Args = &.{"-Wl,--strip-debug"};
    // R CMD SHLIB's link (SHLIB_LDFLAGS), an executable, C and C++
    const shlib: Args = &.{ "-dynamiclib", "-Wl,-headerpad_max_install_names", "-undefined", "dynamic_lookup", "-o", "pkg.so", "a.o", "-L/r/lib", "-lR" };
    try expectArgs(g0 ++ shlib ++ strip, try argv(c, .c, shlib));
    try expectArgs(g0 ++ &[_][]const u8{ "-o", "conftest", "conftest.c" } ++ strip, try argv(c, .c, &.{ "-o", "conftest", "conftest.c" }));
    {
        const got = try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o" });
        try testing.expectEqualStrings("-Wl,--strip-debug", got[got.len - 1]);
    }
    // after the SONAME
    try expectArgs(head ++ &[_][]const u8{"-g0"} ++ t ++ &[_][]const u8{ "-Wl,-soname,libx.so", "-shared", "-o", "libx.so", "a.o", "-Wl,--strip-debug" }, try argv(c, .c, &.{ "-shared", "-o", "libx.so", "a.o" }));
    // any -g option on the link line keeps the debug map, -g0 included
    for ([_][]const u8{ "-g", "-g0", "-g3", "-gdwarf-4", "-gline-tables-only" }) |g| {
        try expectArgs(head ++ t ++ &[_][]const u8{ "-dynamiclib", g, "-o", "p.so", "a.o" }, try argv(c, .c, &.{ "-dynamiclib", g, "-o", "p.so", "a.o" }));
    }
    // an input object with debug info keeps it (a Mach-O object's
    // __debug_info); sharedRules
    try f.write("dbg.o", @embedFile("testdata/f-g-macos.o"), .default_file);
    try f.write("nodbg.o", @embedFile("testdata/f-g0-macos.o"), .default_file);
    const dbg = f.path("dbg.o");
    const nodbg = f.path("nodbg.o");
    try expectArgs(head ++ &[_][]const u8{"-g0"} ++ t ++ &[_][]const u8{ "-dynamiclib", "-o", "p.so", nodbg, dbg, "-lR" }, try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", nodbg, dbg, "-lR" }));
    try expectArgs(g0 ++ &[_][]const u8{ "-dynamiclib", "-o", "p.so", nodbg, "-lR" } ++ strip, try argv(c, .c, &.{ "-dynamiclib", "-o", "p.so", nodbg, "-lR" }));
    // compiles and a version query (-c added): none
    try expectArgs(head ++ &[_][]const u8{"-g0"} ++ t ++ &[_][]const u8{ "-c", "a.c" }, try argv(c, .c, &.{ "-c", "a.c" }));
    try expectArgs(head ++ &[_][]const u8{"-g0"} ++ t ++ &[_][]const u8{ "--version", "-c" }, try argv(c, .c, &.{"--version"}));
}

test "linux links with a version script: --undefined-version, before the caller's arguments" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // oneTBB's tbbmalloc
    try expectArgs(
        pre ++ &[_][]const u8{ "-Wl,-soname,libtbbmalloc.so.2", "-Wl,--undefined-version", "-shared", "-Wl,--version-script=tbbmalloc.def", "-o", "libtbbmalloc.so.2", "a.o", "-Wl,--strip-debug", "-lc++" },
        try argv(c, .c, &.{ "-shared", "-Wl,--version-script=tbbmalloc.def", "-o", "libtbbmalloc.so.2", "a.o" }),
    );
    // every spelling; the caller's own --no-undefined-version comes later and wins
    for ([_][]const u8{ "-Wl,--version-script,v.map", "-Wl,-version-script=v.map" }) |vs| {
        try expectArgs(pre ++ &[_][]const u8{ "-Wl,--undefined-version", "-shared", vs, "-o", "p.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", vs, "-o", "p.so", "a.o" }));
    }
    try expectArgs(
        pre ++ &[_][]const u8{ "-Wl,--undefined-version", "-shared", "-Xlinker", "--version-script", "-Xlinker", "v.map", "-Wl,--no-undefined-version", "-o", "p.so", "-Wl,--strip-debug" },
        try argv(c, .c, &.{ "-shared", "-Xlinker", "--version-script", "-Xlinker", "v.map", "-Wl,--no-undefined-version", "-o", "p.so" }),
    );
    // no version script, a compile, macOS and Windows: nothing
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "p.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-Wl,--version-script=v.map", "-c", "a.c" }, try argv(c, .c, &.{ "-Wl,--version-script=v.map", "-c", "a.c" }));
    for ([_]Ctx.Os{ .macos, .windows }) |os| {
        c.native(os);
        for (try argv(c, .c, &.{ "-shared", "-Wl,--version-script=v.map", "-o", "p.so", "a.o" })) |x| try testing.expect(!mem.eql(u8, x, "-Wl,--undefined-version"));
    }
}

test "-march=armv<N>-a[+ext]: zig's -mcpu, after -mcpu=baseline; other -march values kept" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // arrow's CMake probe and aws-checksums
    try expectArgs(pre ++ &[_][]const u8{ "-mcpu=generic+v8a", "-c", "a.c", "-o", "a.o" }, try argv(c, .c, &.{ "-march=armv8-a", "-c", "a.c", "-o", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-O2", "-mcpu=generic+v8a+crc", "-c", "a.c", "-o", "a.o" }, try argv(c, .c, &.{ "-O2", "-march=armv8-a+crc", "-c", "a.c", "-o", "a.o" }));
    // a minor version, clang's extension names, no<x>
    try expectArgs(
        pre ++ &[_][]const u8{ "-mcpu=generic+v8_2a+neon-crypto+fullfp16+sve2_aes+rdm+rand+mte+spe+fp_armv8+dotprod", "-c", "a.c", "-o", "a.o" },
        try argv(c, .c, &.{ "-march=armv8.2-a+simd+nocrypto+fp16+sve2-aes+rdma+rng+memtag+profile+fp+dotprod", "-c", "a.c", "-o", "a.o" }),
    );
    try expectArgs(pre ++ &[_][]const u8{ "-mcpu=generic+v9a+sve2", "-c", "a.c", "-o", "a.o" }, try argv(c, .c, &.{ "-march=armv9-a++sve2+", "-c", "a.c", "-o", "a.o" }));
    try expectArgs(pre ++ &[_][]const u8{ "-mcpu=generic+v8a+complxnum+jsconv+perfmon-specres2", "-c", "a.c" }, try argv(c, .c, &.{ "-march=armv8-a+fcma+jscvt+pmuv3+nopredres2", "-c", "a.c" }));
    // CPU names, other profiles, odd versions: kept
    const kept: Args = &.{ "-march=native", "-march=haswell", "-march=armv8-r", "-march=armv8-m.main", "-march=armv-a", "-march=armvx-a", "-march=", "-march", "-c", "a.c", "-o", "a.o" };
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, kept }), try argv(c, .c, kept));
    // clang's CPU names, -march and -mcpu, for R's arch: zig's spelling;
    // zig's own syntax, other arches' CPUs and unknown names kept
    c.target.arch = .x86_64;
    const pre_x = &[_][]const u8{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", target.zig(.linux, .x86_64).? };
    try expectArgs(pre_x ++ &[_][]const u8{ "-march=skylake_avx512", "-mcpu=x86_64_v3", "-march=x86_64", "-c", "a.c" }, try argv(c, .c, &.{ "-march=skylake-avx512", "-mcpu=x86-64-v3", "-march=x86-64", "-c", "a.c" }));
    const kept_x: Args = &.{ "-march=haswell-avx", "-mcpu=baseline-sse4_2", "-march=cortex-a76", "-march=x86_64_v4", "-mcpu=native", "-c", "a.c" };
    try expectArgs(pre_x ++ kept_x, try argv(c, .c, kept_x));
    c.target.arch = .aarch64;
    const pre_a = &[_][]const u8{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", target.zig(.linux, .aarch64).? };
    try expectArgs(pre_a ++ &[_][]const u8{ "-mcpu=cortex_a76+crypto-crc", "-mcpu=apple_m1", "-march=neoverse_n1", "-c", "a.c" }, try argv(c, .c, &.{ "-mcpu=cortex-a76+crypto+nocrc", "-mcpu=apple-m1", "-march=neoverse-n1", "-c", "a.c" }));
    try expectArgs(pre_a ++ &[_][]const u8{ "-march=skylake-avx512", "-c", "a.c" }, try argv(c, .c, &.{ "-march=skylake-avx512", "-c", "a.c" }));
    c.target.arch = .own;
    // macOS: after the baseline (apple-m1 on arm64), so the package's wins
    c.native(.macos);
    const got = try argv(c, .cxx, &.{ "-march=armv8-a+crc", "-c", "a.cpp", "-o", "a.o" });
    try testing.expectEqualStrings("-mcpu=baseline", got[3]);
    // (and zig-toolchain-core's M-23 last on a macOS C++ compile)
    try expectArgs(&.{ "-mcpu=generic+v8a+crc", "-c", "a.cpp", "-o", "a.o", "-fno-cxx-modules" }, got[got.len - 6 ..]);
    // -Xarch_<arch>'s value is clang's: abseil's CMake on macOS, kept, and
    // so is a -mtune there
    const xarch: Args = &.{ "-Xarch_x86_64", "-maes", "-Xarch_arm64", "-march=armv8-a+crypto", "-Xarch_arm64", "-mtune=apple-m1", "-c", "a.cpp", "-o", "a.o" };
    const got_x = try argv(c, .cxx, xarch);
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ xarch, &.{"-fno-cxx-modules"} }), got_x[got_x.len - xarch.len - 1 ..]);
}

test "linker options zig cannot take, through the whole line" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // RcppParallel's bundled TBB through CMake, then its PKG_LIBS
    try expectArgs(
        pre ++ &[_][]const u8{ "-Wl,-soname,libtbb.so.2", "-Wl,--undefined-version", "-shared", "-Xlinker", "--dependency-file=CMakeFiles/tbb.dir/link.d", "-Wl,--version-script=tbb.def", "-o", "libtbb.so.2", "a.o", "-Wl,--strip-debug", "-lc++" },
        try argv(c, .c, &.{ "-shared", "-Xlinker", "--dependency-file=CMakeFiles/tbb.dir/link.d", "-Wl,--version-script=tbb.def", "-o", "libtbb.so.2", "a.o" }),
    );
    try expectArgs(
        pre ++ &[_][]const u8{ "-shared", "-o", "RcppParallel.so", "a.o", "-Ltbb/build/lib_release", "-ltbb", "-ltbbmalloc", "-Wl,--strip-debug", "-lc++" },
        try argv(c, .c, &.{ "-shared", "-o", "RcppParallel.so", "a.o", "-Wl,-Ltbb/build/lib_release", "-ltbb", "-ltbbmalloc" }),
    );
    // StanHeaders' Makevars.win
    c.native(.windows);
    try expectArgs(
        &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types, "-Xlinker", "--out-implib=StanHeaders.dll.rzig.lib", "-shared", "-o", "StanHeaders.dll", "a.o", "-Wl,-Brepro", "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" },
        try argv(c, .cxx, &.{ "-shared", "-Wl,--allow-multiple-definition", "-o", "StanHeaders.dll", "a.o" }),
    );
}

test "every OS: an archive input without zig's extension goes as a copy named .a" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    try f.env.put("XDG_CACHE_HOME", f.path("cache"));
    try f.write("deps/v8_monolith", "!<arch>\nmember data", .default_file);
    // V8's link line on macOS
    const got = try argv(c, .cxx, &.{ "-dynamiclib", "-o", "V8.so", "a.o", f.path("deps/v8_monolith"), "-lR" });
    try testing.expectEqualStrings(f.path("cache/r-zig/archive-7c6d5f344466ae401a4452a2a4a40ec7/v8_monolith.a"), got[got.len - 3]);
    for ([_]Ctx.Os{ .linux, .windows }) |os| {
        c.native(os);
        const l = try argv(c, .c, &.{ "-shared", "-o", "p.so", f.path("deps/v8_monolith") });
        // then the shared rules' word (linux's -Wl,--strip-debug,
        // Windows' -Wl,-Brepro); linux: then zig's libc++ of a C shared
        // link; Windows: then its default system libraries
        // (windows.defaultLibs) and the unwinder of a C link
        // (windows.unwinder)
        const tail: usize = if (os == .windows) 5 else 2;
        try testing.expect(mem.endsWith(u8, l[l.len - 1 - tail], "/v8_monolith.a"));
    }
}

test "every OS: an object input without zig's extension goes as a copy named .o" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    try f.env.put("XDG_CACHE_HOME", f.path("cache"));
    // an ELF ET_REL object, as Rhtslib's htslib names them
    try f.write("kfunc.pico", "\x7fELF\x02\x01\x01" ++ "\x00\x00\x00\x00\x00\x00\x00\x00\x00" ++ "\x01\x00\x3e\x00", .default_file);
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        c.native(os);
        const l = try argv(c, .c, &.{ "-shared", "-Wl,-soname,libhts.so.3", "-o", "libhts.so", f.path("kfunc.pico"), "-lz" });
        try testing.expect(cmdline.anyWord(l, f.path("cache/r-zig/object-f43453b3fe51a3fba833a8277427ab17/kfunc.pico.o")));
        try testing.expect(!cmdline.anyWord(l, f.path("kfunc.pico")));
    }
}

test "Windows: -c without -o names <stem>.o, as MinGW gcc" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // QuickJSR
    try expectArgs(
        &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types, "-O2", "-c", "quickjs/libquickjs.c", "-o", "libquickjs.o", "-Xclang", "-object-file-name=libquickjs.o" },
        try argv(c, .c, &.{ "-O2", "-c", "quickjs/libquickjs.c" }),
    );
    // unix: zig's default is <stem>.o already
    c.native(.linux);
    try expectArgs(pre ++ &[_][]const u8{ "-O2", "-c", "a.c" }, try argv(c, .c, &.{ "-O2", "-c", "a.c" }));
}

test "linux shared links: the finalization object first among the inputs; nothing elsewhere" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // beside rzig, as R's build installs it (no R tree: no environment);
    // Windows' too, for the loop below (cfguard.o on an x86_64 machine,
    // clear_cache.o on an aarch64 one)
    c.self_exe = f.path("tc/zig-cc");
    try f.touch("tc/dso_fini.o");
    try f.touch("tc/cfguard.o");
    try f.touch("tc/clear_cache.o");
    const fini = f.path("tc/dso_fini.o");
    // after the SONAME and --undefined-version, before the caller's
    // arguments (and an -x it may give)
    try expectArgs(pre ++ &[_][]const u8{ fini, "-shared", "-o", "pkg.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "pkg.so", "a.o" }));
    try expectArgs(
        pre ++ &[_][]const u8{ "-Wl,-soname,libx.so", "-Wl,--undefined-version", fini, "-x", "c", "-shared", "-Wl,--version-script=v", "-o", "libx.so", "x.c", "-Wl,--strip-debug", "-lc++" },
        try argv(c, .c, &.{ "-x", "c", "-shared", "-Wl,--version-script=v", "-o", "libx.so", "x.c" }),
    );
    // executables, links that bring their own startup files, compiles
    // (a C shared link gets zig's libc++, but not with -nostdlib)
    for ([_]struct { Args, Args }{
        .{ &.{ "-o", "prog", "a.o" }, &.{} },
        .{ &.{ "-shared", "-nostartfiles", "-o", "p.so", "crtbeginS.o", "a.o", "crtendS.o" }, &.{"-lc++"} },
        .{ &.{ "-shared", "-nostdlib", "-o", "p.so", "a.o" }, &.{} },
    }) |x| try expectArgs(try mem.concat(c.arena, []const u8, &.{ pre, x[0], &.{"-Wl,--strip-debug"}, x[1] }), try argv(c, .c, x[0]));
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-c", "a.c", "-o", "a.o" }, try argv(c, .c, &.{ "-shared", "-c", "a.c", "-o", "a.o" }));
    // macOS and Windows: none
    for ([_]Ctx.Os{ .macos, .windows }) |os| {
        c.native(os);
        for (try argv(c, .c, &.{ "-shared", "-o", "p.so", "a.o" })) |x| try testing.expect(mem.find(u8, x, "dso_fini") == null);
    }
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "linux C++ with zig's libc++: the C++ runtime marker after the finalization object on C++ shared links only; a shared link that uses the C++ API of a library built with libstdc++ warns (b16 T9, B16-D54)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    c.self_exe = f.path("tc/zig-cc");
    try f.touch("tc/dso_fini.o");
    try f.touch("tc/cxx_libcxx.o");
    // libstdc++'s headers and runtime, for the switch's commands
    _ = try cxxEnv(&f);
    const fini = f.path("tc/dso_fini.o");
    const mark = f.path("tc/cxx_libcxx.o");
    const at = struct {
        fn index(args: Args, w: []const u8) ?usize {
            for (args, 0..) |x, i| if (mem.eql(u8, x, w)) return i;
            return null;
        }
    }.index;
    // a C++ shared link, a C link naming a C++ runtime: right after
    // dso_fini.o
    for ([_]struct { Lang, Args }{
        .{ .cxx, &.{ "-shared", "-o", "p.so", "a.o" } },
        .{ .c, &.{ "-shared", "-o", "p.so", "a.o", "-lstdc++" } },
    }) |x| {
        const got = try argv(c, x[0], x[1]);
        try testing.expectEqual(at(got, fini).? + 1, at(got, mark).?);
    }
    // not on a C link (-lc++ appended, E a), an executable, a compile,
    // -nostdlib; not under R_ZIG_ENV_LIBS
    for ([_]struct { Lang, Args }{
        .{ .c, &.{ "-shared", "-o", "p.so", "a.o" } },
        .{ .cxx, &.{ "-o", "prog", "a.o" } },
        .{ .cxx, &.{ "-c", "a.cpp" } },
        .{ .cxx, &.{ "-shared", "-nostdlib", "-o", "p.so", "a.o" } },
    }) |x| try testing.expect(at(try argv(c, x[0], x[1]), mark) == null);
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    try testing.expect(at(try argv(c, .cxx, &.{ "-shared", "-o", "p.so", "a.o" }), mark) == null);
    _ = f.env.swapRemove("R_ZIG_ENV_LIBS");
    // a library built with libstdc++ (version needs: libstdc++.so.6)
    // whose C++ API the objects use: the hint, once, on C++ shared links;
    // its C API alone, a C library, an executable: none (review 2
    // finding 1)
    const a = c.arena;
    try f.write("lib/libgdal.so", try ziglibs.testElf(a, 3, 11, &.{
        .{ .name = "GDALOpen", .defined = true },
        .{ .name = "_ZN18OGRGeometryFactory7forceToESt10unique_ptrI11OGRGeometrySt14default_deleteIS1_EE18OGRwkbGeometryTypePKPKcPKv", .defined = true },
    }, true), .default_file);
    try f.write("lib/libcurl.so", try ziglibs.testShared(a, false), .default_file);
    try f.write("ogr.o", try ziglibs.testElf(a, 1, 2, &.{.{ .name = "_ZN18OGRGeometryFactory7forceToENSt3__110unique_ptrI11OGRGeometryNS0_14default_deleteIS2_EEEE18OGRwkbGeometryTypePKPKcPKv", .defined = false }}, null), .default_file);
    try f.write("capi.o", try ziglibs.testElf(a, 1, 2, &.{ .{ .name = "GDALOpen", .defined = false }, .{ .name = "_Znwm", .defined = false } }, null), .default_file);
    const ogr = f.path("ogr.o");
    const capi = f.path("capi.o");
    _ = f.takeWarnings();
    const l = f.fmt("-L{s}", .{f.path("lib")});
    _ = try argv(c, .cxx, &.{ "-shared", "-o", "p.so", capi, ogr, l, "-lcurl", "-lgdal" });
    const w = f.takeWarnings();
    try testing.expect(mem.find(u8, w, f.fmt("warning: this library uses the C++ API of {s} (OGRGeometryFactory), which was built with gcc's libstdc++", .{f.path("lib/libgdal.so")})) != null);
    try testing.expect(mem.find(u8, w, "The opt-in is R_ZIG_ENV_LIBS=1 (linux;") != null);
    try testing.expectEqual(1, mem.count(u8, w, "gcc's libstdc++ (conda-forge's"));
    for ([_]struct { Lang, Args }{
        .{ .cxx, &.{ "-shared", "-o", "p.so", ogr, l, "-lcurl" } },
        .{ .cxx, &.{ "-shared", "-o", "p.so", capi, l, "-lcurl", "-lgdal" } },
        .{ .cxx, &.{ "-o", "conftest", ogr, l, "-lgdal" } },
        .{ .c, &.{ "-shared", "-o", "p.so", ogr, l, "-lgdal" } },
        .{ .cxx, &.{ "-c", "a.cpp", l, "-lgdal" } },
    }) |x| {
        _ = try argv(c, x[0], x[1]);
        try testing.expect(mem.find(u8, f.takeWarnings(), "libstdc++ (conda-forge's") == null);
    }
    try f.env.put("R_ZIG_ENV_LIBS", "1");
    _ = try argv(c, .cxx, &.{ "-shared", "-o", "p.so", ogr, l, "-lgdal" });
    try testing.expect(mem.find(u8, f.takeWarnings(), "libstdc++ (conda-forge's") == null);
}

test "a link object missing beside rzig: the link goes on without it, with a warning; no zig is asked" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    // a zig that would fail to run: the object is never compiled now
    c.zig = &.{f.path("no/zig")};
    c.self_exe = f.path("tc/zig-cc");
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "pkg.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "pkg.so", "a.o" }));
    try testing.expectEqualStrings(f.fmt("rzig-test: warning: no {s}: this library's static destructors may run after it is unloaded\n", .{f.path("tc/dso_fini.o")}), f.takeWarnings());
    // nothing written anywhere: no cache, no object
    try testing.expect(!c.exists(f.path("tc")));
    try testing.expect(!c.exists(f.path("no")));
    // Windows: the object of R's architecture, x86_64's CFG stub and
    // aarch64's cache flush
    c.native(.windows);
    for ([_]target.Arch{ .x86_64, .aarch64 }, [_][]const u8{
        f.fmt("rzig-test: warning: no {s}: code compiled with Control Flow Guard cannot link\n", .{f.path("tc/cfguard.o")}),
        f.fmt("rzig-test: warning: no {s}: code that calls __clear_cache (libffi's closures) cannot link\n", .{f.path("tc/clear_cache.o")}),
    }) |arch, want| {
        c.target.arch = arch;
        _ = try argv(c, .c, &.{ "-shared", "-o", "pkg.dll", "a.o" });
        try testing.expectEqualStrings(want, f.takeWarnings());
    }
    c.target.arch = .own;
    // rzig's directory unknown: none, and no warning
    c.self_exe = null;
    c.native(.linux);
    try expectArgs(pre ++ &[_][]const u8{ "-shared", "-o", "pkg.so", "a.o", "-Wl,--strip-debug", "-lc++" }, try argv(c, .c, &.{ "-shared", "-o", "pkg.so", "a.o" }));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "Windows: -target names R's arch, x86_64 and aarch64, on compiles and links; the CFG stub on x86_64, the cache flush on aarch64 (findings 29, 36)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    c.self_exe = f.path("tc/gcc.exe");
    try f.touch("tc/cfguard.o");
    try f.touch("tc/clear_cache.o");
    // rzig's arch is R's: an arm64 R's rzig names aarch64 to the x64 zig
    // an emulated win-64 environment put first on PATH (stress run
    // 43773932212), which compiled for x64 with no target
    for ([_]target.Arch{ .x86_64, .aarch64 }, [_][]const u8{ "x86_64-windows-gnu", "aarch64-windows-gnu" }) |arch, t| {
        c.target.arch = arch;
        const head: Args = &.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", t, windows.iec_60559_types };
        try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, &.{ "-O2", "-c", "a.c", "-o", "a.o", "-Xclang", "-object-file-name=a.o" } }), try argv(c, .c, &.{ "-O2", "-c", "a.c", "-o", "a.o" }));
        const stub: Args = &.{f.path(if (arch == .x86_64) "tc/cfguard.o" else "tc/clear_cache.o")};
        try expectArgs(
            try mem.concat(c.arena, []const u8, &.{ head, stub, &.{ "-Xlinker", "--out-implib=p.dll.rzig.lib", "-shared", "-o", "p.dll", "a.o", "-Wl,-Brepro", "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lunwind" } }),
            try argv(c, .c, &.{ "-shared", "-o", "p.dll", "a.o" }),
        );
        // a caller's own -target comes after R's, so zig takes it
        try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, &.{ "-target", "x86_64-windows-msvc", "-c", "a.c", "-o", "a.o", "-Xclang", "-object-file-name=a.o" } }), try argv(c, .c, &.{ "-target", "x86_64-windows-msvc", "-c", "a.c", "-o", "a.o" }));
    }
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "Windows links: the CFG stub and the import library before the caller's arguments, no -flto; nothing elsewhere" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    c.self_exe = f.path("tc/gcc.exe");
    try f.touch("tc/cfguard.o");
    try f.touch("tc/clear_cache.o");
    try f.touch("tc/dso_fini.o");
    // the object of R's architecture (rzig's own here): x86_64's CFG
    // stub, aarch64's cache flush; the rest is the same
    const stub: Args = &.{f.path(if (builtin.cpu.arch == .x86_64) "tc/cfguard.o" else "tc/clear_cache.o")};
    const head: Args = &.{ "c++", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", win_target, windows.iec_60559_types };
    // magick's link, and an executable (CMake's): the default libraries
    // on the DLL only
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, stub, &.{ "-Xlinker", "--out-implib=magick.dll.rzig.lib", "-shared", "-s", "-o", "magick.dll", "tmp.def", "a.o", "-lrsvg-2", "-Wl,-Brepro", "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" } }),
        try argv(c, .cxx, &.{ "-shared", "-s", "-o", "magick.dll", "tmp.def", "a.o", "-lrsvg-2" }),
    );
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, stub, &.{ "-Xlinker", "--out-implib=cmTC_1.exe.rzig.lib", "-o", "cmTC_1.exe", "a.obj", "-Wl,-Brepro" } }), try argv(c, .cxx, &.{ "-o", "cmTC_1.exe", "a.obj" }));
    // R CMD INSTALL --use-LTO (LTO_OPT=-flto): the compile keeps it, the
    // link drops it, after exeSuffix's name
    try expectArgs(try mem.concat(c.arena, []const u8, &.{ head, &.{ "-O2", "-flto", "-c", "f.cpp", "-o", "f.o", "-Xclang", "-object-file-name=f.o" } }), try argv(c, .cxx, &.{ "-O2", "-flto", "-c", "f.cpp", "-o", "f.o" }));
    try expectArgs(
        try mem.concat(c.arena, []const u8, &.{ head, stub, &.{ "-Xlinker", "--out-implib=px.exe.rzig.lib", "-O2", "-o", "px.exe", "f.o", "-Wl,-Brepro" } }),
        try argv(c, .cxx, &.{ "-flto", "-O2", "-o", "px", "f.o", "-flto=thin" }),
    );
    // what main.zig's run deletes after each link: the import libraries
    try expectArgs(&.{ "magick.dll.rzig.lib", "cmTC_1.exe.rzig.lib", "px.exe.rzig.lib" }, c.discard.items);
    // and what it hands zig: lld's ICF off (finding 35), set once
    try testing.expectEqualStrings("/OPT:NOICF", c.env.get("_LINK_").?);
    try expectArgs(&.{"_LINK_"}, c.env_set.items);
    // compiles, windres' preprocessing, --version, a partial link
    c.discard = .empty;
    _ = c.env.swapRemove("_LINK_");
    c.env_set = .empty;
    for ([_]Args{
        &.{ "-c", "a.cpp", "-o", "a.o" },
        &.{ "-E", "-xc", "-DRC_INVOKED", "r.rc" },
        &.{"--version"},
        &.{ "-r", "-flto", "a.o", "-o", "part.o" },
    }) |args| for (try argv(c, .cxx, args)) |x| {
        try testing.expect(mem.find(u8, x, "cfguard") == null and mem.find(u8, x, "clear_cache") == null and mem.find(u8, x, "implib") == null);
    };
    // linux and macOS: none, and -flto stays
    for ([_]Ctx.Os{ .linux, .macos }) |os| {
        c.native(os);
        const got = try argv(c, .c, &.{ "-shared", "-flto", "-o", "p.so", "a.o" });
        for (got) |x| try testing.expect(mem.find(u8, x, "cfguard") == null and mem.find(u8, x, "clear_cache") == null and mem.find(u8, x, "implib") == null);
        try testing.expect(cmdline.anyWord(got, "-flto"));
    }
    try testing.expectEqual(0, c.discard.items.len);
    try testing.expect(c.env.get("_LINK_") == null and c.env_set.items.len == 0);
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "Windows: -Wl,-Bdynamic through the whole line, a -Wl, list's too; -Xlinker's left (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    const got = try argv(c, .c, &.{ "-shared", "-o", "p.dll", "a.o", "-Wl,-Bstatic,-lfoo,-Bdynamic", "-lbar", "-Xlinker", "-Bdynamic", "-lbaz" });
    var i: usize = 0;
    while (i < got.len and !mem.eql(u8, got[i], "-lfoo")) : (i += 1) {}
    try testing.expect(i > 0 and i + 6 <= got.len);
    try expectArgs(&.{ "-Wl,-Bstatic", "-lfoo", "-Wl,-search_paths_first", "-lbar", "-Xlinker", "-Bdynamic", "-lbaz" }, got[i - 1 .. i + 6]);
}

test "every -l one word and Windows' -lsynchronization the API set, before rzig's -l rules (zig-toolchain-core v0.3.0, M-5)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // the two-word and -Wl, spellings reach windows.libs as one -l word:
    // -l stdc++ becomes zig's libc++ as -lstdc++ does
    const got = try argv(c, .c, &.{ "-shared", "-o", "p.dll", "a.o", "-l", "synchronization", "-Wl,-lsynchronization", "-l", "stdc++", "-lfoo" });
    var i: usize = 0;
    while (i < got.len and !mem.eql(u8, got[i], "a.o")) : (i += 1) {}
    try testing.expect(i + 5 <= got.len);
    try expectArgs(&.{ "a.o", "-lapi-ms-win-core-synch-l1-2-0", "-lapi-ms-win-core-synch-l1-2-0", "-lc++", "-lfoo" }, got[i .. i + 5]);
    // a -l that is another option's value stays
    const kept = try argv(c, .c, &.{ "-shared", "-o", "p.dll", "a.o", "-Xlinker", "-l" });
    i = 0;
    while (i < kept.len and !mem.eql(u8, kept[i], "a.o")) : (i += 1) {}
    try expectArgs(&.{ "a.o", "-Xlinker", "-l" }, kept[i .. i + 3]);

    var g: testutil.Fixture = undefined;
    try g.init(.linux);
    defer g.deinit();
    // elsewhere: one word, no rename
    const lin = try argv(&g.ctx, .c, &.{ "-shared", "-o", "p.so", "a.o", "-l", "m", "-l", "synchronization" });
    i = 0;
    while (i < lin.len and !mem.eql(u8, lin[i], "a.o")) : (i += 1) {}
    try expectArgs(&.{ "a.o", "-lm", "-lsynchronization" }, lin[i .. i + 3]);
}

test "meson's preprocess step reaches zig without -c: -E wins, as with gcc and clang (zig-toolchain-core v0.3.1, D-23, ZT-015)" {
    for ([_]Ctx.Os{ .linux, .macos, .windows }) |os| {
        var f: testutil.Fixture = undefined;
        try f.init(os);
        defer f.deinit();
        const got = try argv(&f.ctx, .c, &.{ "-E", "-P", "-xc", "a.c", "-c", "-o", "a.i" });
        for (got) |w| try testing.expect(!mem.eql(u8, w, "-c"));
        var i: usize = 0;
        while (i < got.len and !mem.eql(u8, got[i], "-P")) : (i += 1) {}
        try testing.expect(i > 0 and i + 4 < got.len);
        try expectArgs(&.{ "-E", "-P", "-xc", "a.c" }, got[i - 1 .. i + 3]);
    }
}

test "Windows: rustc's build-script and proc-macro links through the whole line, gnu and gnullvm (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    c.self_exe = f.path("tc/gcc.exe");
    try f.touch("tc/cfguard.o");
    try f.touch("tc/clear_cache.o");
    // x86_64-pc-windows-gnu, a build script (rustup's gnu host): rzig's
    // head, the CFG stub and its import library, then rustc's words
    // rewritten: no -lmsvcrt, -l:libpthread.a or
    // -Wl,--disable-auto-image-base, -lgcc_eh as -lunwind,
    // -lsynchronization as the API set (windows.libs), no -Wl,-O1, and no
    // -lws2_32 or second -lunwind (an executable, -nodefaultlibs)
    c.target.arch = .x86_64;
    const exe = "C:/p/target/release/build/x/build_script_build-1.exe";
    try expectArgs(&.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", "x86_64-windows-gnu", windows.iec_60559_types, f.path("tc/cfguard.o"), "-Xlinker", "--out-implib=" ++ exe ++ ".rzig.lib", "-fno-use-linker-plugin", "-Wl,--dynamicbase", "-m64", "C:/t/rustc1/symbols.o", "C:/p/target/release/build/x/build_script_build-1.build_script_build.0.rcgu.o", "-L", "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib", "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/libstd-1.rlib", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0", "-lntdll", "-lunwind", "-lmingwex", "-lmingw32", "-lgcc", "-lmingwex", "-luser32", "-lkernel32", "-nodefaultlibs", "-o", exe, "-Wl,--gc-sections", "-Wl,-Brepro" }, try argv(c, .c, &.{
        "-fno-use-linker-plugin",                                                       "-Wl,--dynamicbase", "-Wl,--disable-auto-image-base",                 "-m64",                                                        "C:/t/rustc1/symbols.o",
        "C:/p/target/release/build/x/build_script_build-1.build_script_build.0.rcgu.o", "-L",                "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib", "C:/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/libstd-1.rlib", "-lkernel32",
        "-lsynchronization",                                                            "-lntdll",           "-lgcc_eh",                                      "-l:libpthread.a",                                             "-lmsvcrt",
        "-lmingwex",                                                                    "-lmingw32",         "-lgcc",                                         "-lmsvcrt",                                                    "-lmingwex",
        "-luser32",                                                                     "-lkernel32",        "-nodefaultlibs",                                "-o",                                                          exe,
        "-Wl,--gc-sections",                                                            "-Wl,-O1",
    }));
    // aarch64-pc-windows-gnullvm, a proc-macro DLL: the cache flush, no
    // import library of rzig's (rustc names one), the export list as an
    // input, -lunwind for --unwindlib, no -nolibc, then the default
    // libraries of a DLL
    c.target.arch = .aarch64;
    try expectArgs(&.{ "cc", "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline", "-Wno-error=date-time", "-g0", "-target", "aarch64-windows-gnu", windows.iec_60559_types, f.path("tc/clear_cache.o"), "-lunwind", "-static-libgcc", "C:/t/rustc2/symbols.o", "C:/p/deps/m-1.m.0.rcgu.o", "C:/t/rustc2/list.def", "-lkernel32", "-lmingw32", "-lmingwex", "-luser32", "-shared", "-Wl,--out-implib=C:/p/deps/libm-1.dll.a", "-o", "C:/p/deps/m-1.dll", "-Wl,-Brepro", "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" }, try argv(c, .c, &.{ "-nolibc", "--unwindlib=libunwind", "-static-libgcc", "C:/t/rustc2/symbols.o", "C:/p/deps/m-1.m.0.rcgu.o", "-Wl,C:/t/rustc2/list.def", "-lkernel32", "-lmingw32", "-lmingwex", "-lmsvcrt", "-luser32", "-shared", "-Wl,--out-implib=C:/p/deps/libm-1.dll.a", "-o", "C:/p/deps/m-1.dll" }));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "rustc's response file through the whole line: zig gets rzig's, with every rule applied (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    c.self_exe = f.path("tc/gcc.exe");
    c.target.arch = .x86_64;
    try f.touch("tc/cfguard.o");
    try f.write("rustcZ/linker-arguments", "-fno-use-linker-plugin\nC:\\\\Users\\\\R\\ user\\\\t\\\\symbols.o\n-lmsvcrt\n-lgcc_eh\n-l:libpthread.a\n-nodefaultlibs\n-o\nC:\\\\p\\\\b-1.exe\n", .default_file);
    const rsp = f.path("rustcZ/linker-arguments");
    const got = try argv(c, .c, &.{f.fmt("@{s}", .{rsp})});
    try expectArgs(&.{ "cc", f.fmt("@{s}.rzig", .{rsp}) }, got);
    const response = @import("response.zig");
    try expectArgs(&.{
        "-fno-sanitize=undefined", "-fvisibility=default", "-mcpu=baseline",                       "-Wno-error=date-time",   "-g0",                             "-target",  "x86_64-windows-gnu", windows.iec_60559_types,
        f.path("tc/cfguard.o"),    "-Xlinker",             "--out-implib=C:\\p\\b-1.exe.rzig.lib", "-fno-use-linker-plugin", "C:\\Users\\R user\\t\\symbols.o", "-lunwind", "-nodefaultlibs",     "-o",
        "C:\\p\\b-1.exe",          "-Wl,-Brepro",
    }, try response.expand(c, got[1..]));
    try testing.expectEqualStrings("", f.takeWarnings());
}

test "macOS: rustc's build-script link keeps R's target, drops -arch; another arch stops (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    for ([_]target.Arch{ .aarch64, .x86_64 }, [_][]const u8{ "arm64", "x86_64" }, [_][]const u8{ "x86_64", "arm64" }) |arch, own, other| {
        c.target.arch = arch;
        const got = try argv(c, .c, &.{ "/t/symbols.o", "/t/b.rcgu.o", "-arch", own, "-mmacosx-version-min=11.0.0", "-o", "/p/build_script_build-1", "-Wl,-dead_strip", "-nodefaultlibs", "-lSystem", "-lm" });
        try testing.expect(!cmdline.anyWord(got, "-arch") and !cmdline.anyWord(got, own));
        try testing.expect(cmdline.anyWord(got, target.zig(.macos, arch).?) and cmdline.anyWord(got, "-lSystem"));
        try testing.expectError(error.OtherPlatform, argv(c, .c, &.{ "-arch", other, "-o", "b", "b.o" }));
        try testing.expect(mem.find(u8, f.takeWarnings(), "R's packages are built for R's platform") != null);
    }
}

test "--print-prog-name=ar and =ranlib: rzig's archiver beside it, every spelling Go uses; Windows' binutils; ld bare; other names, no path and no file: zig's (b15-langs Q4 A)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const tc = "r/lib/R/bin/toolchain";
    try f.tmp.dir.createDirPath(testing.io, tc);
    c.self_exe = f.path(tc ++ "/zig-cc");
    // a lone rzig (rzig's own build.zig installs `rzig` only): no file
    // beside it, zig answers (final review RZ-7)
    try testing.expect(try progName(c, &.{"--print-prog-name=ar"}) == null);
    try f.touchExe(tc ++ "/zig-ar");
    try f.touchExe(tc ++ "/zig-ranlib");
    const zig_ar = f.path(tc ++ "/zig-ar");
    const zig_ranlib = f.path(tc ++ "/zig-ranlib");
    try testing.expectEqualStrings(zig_ar, (try progName(c, &.{"--print-prog-name=ar"})).?);
    // Go's linkerFlagSupported probe: the flag among a link's words
    try testing.expectEqualStrings(zig_ar, (try progName(c, &.{ "-m64", "-o", "/t/a.out", "--print-prog-name=ar", "/t/trivial.c" })).?);
    // Go's findExtLinkTool: the name as the next word, after -arch
    try testing.expectEqualStrings(zig_ar, (try progName(c, &.{ "-arch", "arm64", "--print-prog-name", "ar" })).?);
    try testing.expectEqualStrings(zig_ranlib, (try progName(c, &.{"-print-prog-name=ranlib"})).?);
    c.native(.windows);
    const wtc = "w/Library/lib/R/bin/toolchain";
    try f.tmp.dir.createDirPath(testing.io, wtc);
    c.self_exe = f.path(wtc ++ "/gcc.exe");
    try testing.expect(try progName(c, &.{"--print-prog-name=ranlib"}) == null);
    try f.touch(wtc ++ "/ar.exe");
    try f.touch(wtc ++ "/ranlib.exe");
    const ar_exe = f.path(wtc ++ "/ar.exe");
    const ranlib_exe = f.path(wtc ++ "/ranlib.exe");
    try testing.expectEqualStrings(ar_exe, (try progName(c, &.{"--print-prog-name=ar"})).?);
    try testing.expectEqualStrings(ranlib_exe, (try progName(c, &.{"--print-prog-name=ranlib"})).?);
    // Windows' binutils beside gcc.exe, when there (w18 N15-14)
    try testing.expect(try progName(c, &.{"-print-prog-name=nm"}) == null);
    for ([_][]const u8{ "nm", "objdump", "strip", "dlltool", "windres", "as" }) |n| {
        try f.touch(f.fmt(wtc ++ "/{s}.exe", .{n}));
        try testing.expectEqualStrings(f.path(f.fmt(wtc ++ "/{s}.exe", .{n})), (try progName(c, &.{f.fmt("--print-prog-name={s}", .{n})})).?);
    }
    // ld: the bare name on every OS, never zig's clang's search
    try testing.expectEqualStrings("ld", (try progName(c, &.{"--print-prog-name=ld"})).?);
    try testing.expectEqualStrings("ld", (try progName(c, &.{ "-print-prog-name", "ld" })).?);
    for ([_]Args{ &.{"--print-prog-name"}, &.{ "-c", "a.c" }, &.{"-print-prog-name=ld.lld"}, &.{"--print-file-name=ar"} }) |a| try testing.expect(try progName(c, a) == null);
    c.native(.linux);
    try testing.expectEqualStrings("ld", (try progName(c, &.{"--print-prog-name=ld"})).?);
    try testing.expect(try progName(c, &.{"--print-prog-name=nm"}) == null);
    c.native(.windows);
    c.self_exe = null;
    try testing.expect(try progName(c, &.{"--print-prog-name=ar"}) == null);
    try testing.expectEqualStrings("", f.takeWarnings());
}
