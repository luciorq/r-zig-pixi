//! Windows: what the shims did to a compiler command line under MSYS
//! (`uname -s` MINGW*/MSYS*), in gcc.exe/g++.exe's place.
const std = @import("std");
const mem = std.mem;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const environment = @import("environment.zig");
const Args = cmdline.Args;

/// On every Windows command, after R's target (compiler.argv): MinGW's
/// fenv.h includes float.h before a source can ask for the ISO/IEC TS
/// 18661-3 names, so FLT16_MAX and the other _Float16 limits stay
/// undeclared in code that includes both (Rhdf5lib's HDF5 2.0, which
/// enables _Float16 on Windows: K9, stress/packages.tsv). Defining it
/// only declares more of float.h's macros; a source's own `#define ... 1`
/// is the same definition, no warning. Measured on linux, both zigs
/// 0.17.1, x86_64- and aarch64-windows-gnu: FLT16_MAX undeclared without
/// it, compiles with it, C and C++; a link line with it and -Werror links
/// (fix-rzig-quick M-1). Before the caller's arguments, so its -U wins.
pub const iec_60559_types = "-D__STDC_WANT_IEC_60559_TYPES_EXT__";

/// zig's MinGW `-l` search tries only <n>.dll, <n>.lib and lib<n>.a. It
/// misses lib<n>.dll.a (MinGW import libraries, what GNU ld tries first)
/// and lib<n>.lib (conda-forge's MSVC naming: libbz2.lib, libcurl.lib), so
/// name the file when only a missed name exists. MinGW's library names
/// zig has no import library for under that name are renamed first
/// (mingw_names). Also the -mwindows libraries. (-lgfortran and
/// -lquadmath are flang's runtime by now: flang_rt.zig.) An -l of
/// Rtools' curl closure that no -L directory has and zig does not serve
/// is dropped (`rtools_curl`).
/// `-Wl,-Bdynamic` becomes zig's `-Wl,-search_paths_first` (search_first).
/// RZIG_TRACE (on: Ctx.on): one line per -l, `lib -l<n> <file>`, the file the
/// first -L directory with one of its names has (`resolved`), `(zig)` for
/// a name zig serves itself whatever -L holds (`zigServes`), `(dropped:
/// Rtools curl closure)`, or `(none)`: which link bound a zig-libs
/// archive or an environment's library (stress.R's report).
pub fn libs(ctx: *Ctx, args: Args) !Args {
    const a = ctx.arena;
    const dirs = try cmdline.libDirs(a, args);
    const trace = ctx.on("RZIG_TRACE");
    var out: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (mem.eql(u8, x, "-Wl,-Bdynamic")) {
            try out.append(a, search_first);
            continue;
        }
        var name = cmdline.flagValue(x, "-l") orelse {
            try out.append(a, x);
            continue;
        };
        var l = x;
        // GNU's C++ runtime is zig's libc++ here (b15-langs Q2 A, F16):
        // every C++ object of a package, a crate's cc-rs objects too, is
        // zig c++'s (libc++'s std::__1), and a conda env's
        // libstdc++.dll.a (MinGW gcc's) does not have libc++'s symbols:
        // tok's -lstdc++ (rustc's native-static-libs for esaxx-rs' C++)
        // stopped at `undefined symbol: std::bad_array_new_length::...`
        // (kappa, 2026-11-30). zig serves -lc++ itself, before any -L.
        // Every package's -lstdc++, not only Rust's (b15-langs M3).
        if (mem.eql(u8, name, "stdc++")) {
            try out.append(a, "-lc++");
            if (trace) ctx.warn("lib -lstdc++ -lc++ (zig)", .{});
            continue;
        }
        if (mingw_names.get(name)) |n| {
            name = n;
            l = try ctx.fmt("-l{s}", .{n});
        }
        if (rtools_curl.has(name) and try resolved(ctx, dirs.items, name) == null and !try zigServes(ctx, name)) {
            if (trace) ctx.warn("lib -l{s} (dropped: Rtools curl closure)", .{name});
            continue;
        }
        try out.append(a, (try importLib(ctx, dirs.items, name)) orelse l);
        if (trace) ctx.warn("lib -l{s} {s}", .{ name, if (try zigServes(ctx, name)) "(zig)" else (try resolved(ctx, dirs.items, name)) orelse "(none)" });
    }
    // GNU gcc's -mwindows also links the GDI/shell set; zig only sets the
    // subsystem. gnuwin32's makefiles rely on the implicit libraries.
    if (cmdline.anyWord(args, "-mwindows")) {
        try out.appendSlice(a, &.{ "-lgdi32", "-lcomdlg32", "-lwinspool", "-ladvapi32", "-lshell32" });
    }
    return out.items;
}

/// What `-Wl,-Bdynamic` becomes (libs). rustc's windows-gnu links put a
/// `-Wl,-Bstatic` / `-Wl,-Bdynamic` pair around the native libraries of a
/// cdylib, proc-macro or build script (b15-langs Q2 A, F16). zig reads
/// -Bdynamic as "dynamic, no fallback" and on Windows then looks only for
/// <n>.dll, so an import library named lib<n>.a (winapi's
/// libwinapi_advapi32.a, windows-targets' libwindows.0.52.0.a) is "unable
/// to find dynamic system library ... using strategy no_fallback" (gifski
/// on kappa, 2026-11-30). zig's -search_paths_first looks for the dynamic
/// names, then lib<n>.a, as cargo-zigbuild does. It acts on the word
/// `-Wl,-Bdynamic` on every package's link, not only Rust's (b15-langs
/// M3): rustc's form, and what linker_args.rewrite leaves of a -Wl, list
/// whose -l items it took out (`-Wl,-Bstatic,-lfoo,-Bdynamic`). A
/// -Bdynamic after -Xlinker or among other options
/// (`-Wl,-Bdynamic,-rpath,/x`), which rustc does not write, is left as it
/// is. -Bstatic stays: zig finds lib<n>.a with it, and zig 0.17.1 (both)
/// has no -search_paths_first_static ("unsupported linker arg", delta,
/// 2026-11-30).
const search_first = "-Wl,-search_paths_first";

/// A DLL link's default system libraries, after the caller's: -lws2_32
/// (feat-win-link-fixes item 2), then -lkernel32 and Windows'
/// synchronization API set. MinGW gcc links its LIB_SPEC set by
/// default (mingw32.h: advapi32, shell32, user32, kernel32), which zig
/// links too without an -l; neither has Winsock. CRAN's R adds none
/// (Makeconf), and a package that calls Winsock names -lws2_32 itself
/// (whether Rtools' static .pc chain may supply it: UNVERIFIED). ragg's
/// Makevars.win does in its rwinlib branch only: with the env's libraries
/// through pkg-config its link stopped at
/// `undefined symbol: __declspec(dllimport) htons` (AggDevice16.h
/// includes winsock.h; KN's cause e). An import library adds a DLL import
/// only for a symbol the link takes from it: with and without it a DLL's
/// import table is the same, with both zigs (kappa and gamma,
/// 2026-10-21), and ws2_32's 197 names share none with kernel32,
/// user32, advapi32, shell32, ntdll or the CRT's. Only for a link that
/// gets gcc's LIB_SPEC: -shared as a word, no -c/-S/-E/-M/-MM, no
/// -nostdlib or -nodefaultlibs (-nostartfiles still gets it). Executables
/// (configure's conftests, helper programs) are left as they were. zig's
/// own import library: after windows.libs, which would resolve it in the
/// caller's -L directories.
/// Then the API set of WaitOnAddress and WakeByAddress*,
/// api-ms-win-core-synch-l1-2-0 (b15-langs Q2 A, F16): Rust's std calls
/// them on windows-gnu and gnullvm, MinGW gcc finds them in Rtools'
/// libkernel32.a, and zig's kernel32.def has none, so a Rust static library
/// linked by a template that names no -lsynchronization (savvy's: -lws2_32
/// -ladvapi32 -luserenv -lbcrypt -lntdll) stopped at `undefined symbol:
/// WakeByAddressSingle` (kappa, 2026-11-30). The API set's other 14
/// functions are kernel32's too (Sleep, the condition variable, InitOnce
/// and synchronization barrier functions, SignalObjectAndWait), and lld
/// binds a function to the first import library on the line that has it,
/// before the kernel32 zig adds after the caller's: named alone, the API
/// set took Sleep from every DLL (MinGW's CRT calls it), so each one
/// imported it from there. -lkernel32 first, zig's own import library as
/// ws2_32's (its .def is in zig's lib-common), keeps those kernel32's: a
/// DLL that calls none of WaitOnAddress and WakeByAddress* imports what it
/// did without the rule, and one that does imports just those from the API
/// set (delta, cross links with both zigs 0.17.1, x86_64- and
/// aarch64-windows-gnu: a C DLL's import table with the three names is the
/// one without them; review of the b15-langs lane, 2026-11-30). The API set
/// is in every Windows since 8, resolved by the loader, so a DLL that
/// imports it loads wherever R does. The rule is on every package DLL link,
/// so the full Windows stress runs before a release (b15-langs M3).
pub fn defaultLibs(ctx: *Ctx, args: Args) !Args {
    if (cmdline.compileOnly(args) or !cmdline.anyWord(args, "-shared")) return args;
    for (args) |x| if (mem.eql(u8, x, "-nostdlib") or mem.eql(u8, x, "-nodefaultlibs")) return args;
    return mem.concat(ctx.arena, []const u8, &.{ args, &default_libs });
}

/// defaultLibs' words, in their order: kernel32 before the API set
/// (defaultLibs).
const default_libs = [_][]const u8{ "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" };

/// A C image link's unwinder, last: -lunwind, zig's libunwind (fix-rzig-quick
/// D9 a). MinGW gcc links libgcc_eh on a C link (-static-libgcc, R's
/// default) and llvm-mingw's clang links libunwind; zig cc links neither
/// for C, only with libc++ on a C++ link. Rust static libraries built for
/// windows-gnu/gnullvm call the unwinder (std's rust_eh_personality):
/// gifski's prebuilt library from the r-windows clang bundles, linked by
/// R CMD SHLIB through gcc.exe, stopped at 9 undefined `_Unwind_*` and
/// `_GCC_specific_handler`, with both zigs, and linked with
/// `SHLIB_LIBADD = -lunwind` (kappa, 2026-10-15,
/// feat-standalone-toolchain PLAN.md phase 5 step 3b). An archive, after
/// every input: a link that references no `_Unwind_*` takes nothing from
/// it, so a DLL's import table and code stay as they were. zig serves
/// the name itself, before any -L directory (`zig_runtimes`), so it comes
/// after `libs`. An image link only, as cfguard.wanted's (an -o, no
/// -c/-S/-E/-M/-MM, no -r): a DLL and a program (configure's conftests
/// too); not a C++ command (zig adds libunwind with libc++ there), not
/// under -nostdlib or -nodefaultlibs, and not twice (the caller's
/// -lunwind).
pub fn unwinder(ctx: *Ctx, args: Args, cxx: bool) !Args {
    if (cxx or cmdline.compileOnly(args) or !cmdline.anyWord(args, "-o") or cmdline.anyWord(args, "-r")) return args;
    for (args) |x| {
        if (mem.eql(u8, x, "-nostdlib") or mem.eql(u8, x, "-nodefaultlibs") or mem.eql(u8, x, "-lunwind")) return args;
    }
    return mem.concat(ctx.arena, []const u8, &.{ args, &.{"-lunwind"} });
}

/// MinGW library names upstream zig has no import library for, and the
/// name it has one under. zig makes the import library for -l<n> from
/// <n>.def in its lib/libc/mingw, and upstream zig ships no .def under
/// these names; conda-forge's zig ships prebuilt MinGW import libraries
/// as well, so it links either name. One rule for both zigs: the name
/// both have a .def for, which imports the same functions from the same
/// DLL.
///   synchronization: WaitOnAddress, WakeByAddressSingle and
///     WakeByAddressAll, which Rust's standard library calls on
///     windows-gnu (rustc's native-static-libs list -lsynchronization, so
///     Rust-based packages' Makevars.win name it, and rustc passes it on
///     its own links). They live in the API set api-ms-win-core-synch-l1-2-0;
///     conda-forge's synchronization.def is that API set's .def (LIBRARY
///     api-ms-win-core-synch-l1-2-0.dll, the same 17 exports). Upstream
///     zig 0.16.0: "unable to find dynamic system library
///     'synchronization'"; with the API set's name both zigs link it
///     (cross-compiled from linux-64, and natively on kappa with this
///     rule, 2026-10-08: the same import table).
const mingw_names = std.StaticStringMap([]const u8).initComptime(.{
    .{ "synchronization", "api-ms-win-core-synch-l1-2-0" },
});

/// The libraries of Rtools45's static libcurl closure that zig-libcurl
/// may not have (older builds) or does not use (gcrypt, gpg-error). A
/// package that links libcurl on Windows may
/// copy Rtools' list into its Makevars.win (Rhtslib 3.8.0's Makevars.win
/// and R/zzz.R pkgconfig(), which Rsamtools and other LinkingTo packages
/// use: -lidn2 -lunistring -lssh2 -lgcrypt -lgpg-error always, -lnghttp2
/// and -lpsl when $(R_TOOLS_SOFT)/lib has their archives). Rtools45's
/// libcurl.pc (toolchain-libs 6768, x86_64 and aarch64, the same Libs)
/// names: curl secur32 nghttp2 idn2 unistring iconv charset wldap32 ssh2
/// gcrypt gpg-error ws2_32 z psl bcrypt advapi32 crypt32 ssl crypto
/// gdi32 zstd brotlidec brotlicommon m pthread. zig-libcurl 8.18.0
/// (libs-zig-pixi) builds 0 and 1 link only -lz -lbrotlidec
/// -lbrotlicommon -lzstd and system libraries; build 2 (libs slice 3,
/// 2026-11-27) adds Rtools45's features, so its libcurl.pc Requires
/// libssh2 (OpenSSL backend), libidn2, libnghttp2 and libpsl, and
/// zig-libunistring comes with libidn2. The names:
///   nghttp2    HTTP/2 (zig-nghttp2 since build 2)
///   idn2       IDN through libidn2 (zig-libidn2 since build 2)
///   unistring  libidn2's and libpsl's dependency (zig-libunistring)
///   ssh2       SCP and SFTP (zig-libssh2 since build 2)
///   gcrypt     libssh2's crypto backend in Rtools (zig-libssh2: OpenSSL)
///   gpg-error  libgcrypt's dependency
///   psl        the public suffix list (zig-libpsl since build 2)
/// Every other name is served: zig's MinGW import libraries (secur32,
/// wldap32, ws2_32, bcrypt, advapi32, crypt32, gdi32, m, pthread) or a
/// zig-* package (curl, z, ssl, crypto, zstd, brotli*, iconv and charset:
/// zig-libiconv). zig stops a link at an -l it cannot find ("unable to
/// find dynamic system library"), so such a link only went through with
/// Rtools' own tree on -L (b14-rhtslib F9). Dropped only when
/// unresolved: an -l that an -L directory has (zig-libs' libssh2.a with
/// zig-libcurl build 2, conda-forge's libssh2.lib in an env) or that zig
/// serves links as before. With build 2 in the env only gcrypt and
/// gpg-error stay unresolved; the other five are dropped only next to an
/// older zig-libcurl, whose code calls none of them.
const rtools_curl = std.StaticStringMap(void).initComptime(.{
    .{"nghttp2"}, .{"idn2"}, .{"unistring"}, .{"ssh2"}, .{"gcrypt"}, .{"gpg-error"}, .{"psl"},
});

/// MinGW gcc names an executable link's output `<name>.exe` when `-o`
/// gives a name without an extension (`gcc px.c -o px` writes px.exe);
/// zig writes exactly the name given. Packages build helper programs that
/// way and then look for the .exe (ps and processx: px.exe,
/// interrupt.exe, which no r-zig build had before 2026-10-02). Shared
/// libraries and compile-only calls keep their names.
pub fn exeSuffix(ctx: *Ctx, args: Args) !Args {
    if (cmdline.compileOnly(args) or cmdline.anyWord(args, "-shared") or cmdline.anyWord(args, "-r")) return args;
    const i = cmdline.outputIndex(args) orelse return args;
    if (i + 1 >= args.len) return args;
    const name = args[i + 1];
    const base = if (mem.lastIndexOfAny(u8, name, "/\\")) |sep| name[sep + 1 ..] else name;
    if (base.len == 0 or mem.indexOfScalar(u8, base, '.') != null) return args;
    const out = try ctx.arena.dupe([]const u8, args);
    out[i + 1] = try ctx.fmt("{s}.exe", .{name});
    return out;
}

/// An image link's -flto and -flto=<x> (Makeconf.win's LTO_OPT, what R
/// CMD INSTALL --use-LTO sets), dropped. With it zig 0.16 (conda-forge's
/// and upstream's) builds its MinGW runtime for LTO as well, and every
/// x86_64-windows-gnu link of objects compiled with -flto stops at
/// symbols that runtime then lacks: "lld-link: error: undefined symbol:
/// wmemchr ... frexpf", from zig cc alone (phase 3's LTO record on
/// kappa, 2026-10-11; -flto=thin too). Without it zig hands those objects
/// (LLVM bitcode) to lld all the same, and lld optimizes them together:
/// the package's code still gets LTO, and zig's runtime is linked as it
/// is, as GCC's LTO leaves MinGW's runtime alone. Compiles keep -flto; a
/// command that compiles and links at once compiles without it.
pub fn noLtoLink(ctx: *Ctx, args: Args) !Args {
    var out: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (mem.eql(u8, x, "-flto") or mem.startsWith(u8, x, "-flto=")) continue;
        try out.append(ctx.arena, x);
    }
    return out.items;
}

/// zig writes an import library for every DLL it links (and for a
/// program that exports symbols), beside it, named after the link's
/// first input: rzig's CFG stub comes first (cfguard.zig), so every
/// package link left src/guard_dispatch.lib (the stub's name in rzig's
/// cache then), which R CMD build packs and R CMD check warns about
/// ("These are unlikely file names for src files"; kappa, 2026-10-11).
/// GNU ld writes none unless asked, and zig cc has no flag for none. So
/// an image link that names none (--out-implib, -implib) names
/// <output>.rzig.lib, which main.zig's run deletes when zig is done
/// (ctx.discard): no link leaves one, and the next link of the same output
/// replaces one a killed link left. Through -Xlinker, as a comma in the
/// output's path would split a -Wl, flag.
pub fn implib(ctx: *Ctx, args: Args) !Args {
    if (cmdline.anyContains(args, "-implib")) return &.{};
    const i = cmdline.outputIndex(args) orelse return &.{};
    if (i + 1 >= args.len) return &.{};
    const lib = try ctx.fmt("{s}.rzig.lib", .{args[i + 1]});
    try ctx.discard.append(ctx.arena, lib);
    return ctx.arena.dupe([]const u8, &.{ "-Xlinker", try ctx.fmt("--out-implib={s}", .{lib}) });
}

/// A reproducible PE timestamp on an image link: `-Wl,-Brepro`, so lld
/// writes a hash of the image in the COFF header's TimeDateStamp, as zig
/// already asks for in an optimized link. R's package links carry -s
/// (DLLFLAGS) and no -O, and there zig 0.17 writes SOURCE_DATE_EPOCH, or
/// the time of the link when it is unset: two builds of one package gave
/// DLLs that differed in those 4 bytes (T85; ZT-112). With -Brepro the
/// stamp is a hash whatever SOURCE_DATE_EPOCH says, and needs no release
/// epoch (D-10). zig cc takes it through -Wl, (not --Brepro, and GNU ld's
/// --no-insert-timestamp is "unsupported linker arg"). A link that names
/// -Brepro or /Brepro itself gets nothing more. An unstripped image is
/// not fixed by it: its CodeView record names a .pdb in zig's cache (b15
/// F69), which no timestamp choice changes.
/// The words go with rzig's own before the caller's (compiler.zig).
pub fn brepro(args: Args) Args {
    for (args) |x| if (std.ascii.findIgnoreCase(x, "brepro") != null) return &.{};
    return &.{repro_flag};
}
pub const repro_flag = "-Wl,-Brepro";

/// lld's identical code folding (ICF) off on a link: `/OPT:NOICF` in
/// _LINK_, which lld-link reads as words of its command line (as MSVC's
/// link.exe does), before zig's own. zig cc turns ICF on for every
/// Windows link with -s, R's DLLFLAGS: it gives lld no -DEBUG then, and
/// lld's default without -DEBUG is /OPT:REF,ICF. ICF reads each object's
/// .llvm_addrsig, and the r-windows clang-aarch64 and clang-x86_64
/// freetype bundles' have a symbol index past the symbol table, so
/// textshaping's and ragg's links stopped: "invalid symbol index in
/// addrsig section" (chore-release-11 finding 35; reproduced with a
/// cross link from linux, both arches). zig cc takes no /OPT: from -Wl,
/// or -Xlinker ("unsupported linker arg"), so the environment is the way
/// in. Little is lost: in a png+zlib C DLL and in a small C++ DLL of
/// templates (std::vector, std::map, std::sort), both arches, both zigs
/// 0.17.1, ICF folded no function (lld's /VERBOSE), and the DLLs were
/// the same size with and without it; on aarch64 it merged one string
/// constant. Not checked on a large C++ package. Off, it also cannot fold two functions whose addresses a package
/// compares. -s keeps lld's /OPT:REF, which -g would drop with ICF. A
/// _LINK_ of the caller's comes after, so its own /OPT:ICF still wins.
/// lld-link reads LINK too: it puts _LINK_'s words first, then LINK's,
/// then zig's arguments, and the last /OPT: wins. So a LINK=/OPT:ICF of
/// the caller's also turns ICF back on; rzig leaves LINK alone (checked
/// with zig 0.17.1 and _LINK_="/OPT:NOICF /VERBOSE" LINK=/OPT:ICF: lld's
/// "Command line: lld-link /OPT:NOICF /VERBOSE /OPT:ICF -lldmingw ...",
/// and the addrsig error again; feat-winarm-gaps).
pub fn noIcf(ctx: *Ctx) !void {
    const old = ctx.getenv(link_env);
    if (old) |v| {
        var it = mem.tokenizeAny(u8, v, " \t");
        while (it.next()) |w| if (std.ascii.eqlIgnoreCase(w, no_icf)) return;
    }
    try ctx.env.put(link_env, if (old) |v| try ctx.fmt("{s} {s}", .{ no_icf, v }) else no_icf);
    try ctx.env_set.append(ctx.arena, link_env);
}
pub const link_env = "_LINK_";
pub const no_icf = "/OPT:NOICF";

/// MinGW gcc writes `-c a.c` without `-o` to a.o; zig writes a.obj, its
/// COFF default. Packages compile that way and then name the .o (stress
/// round 1, Z7: QuickJSR runs `$(R_CC) ... -c libquickjs.c`, then `ar -rs
/// ... libquickjs.o`, which failed on kappa and skipped rstan). With `-c`,
/// no -S, -E, -M or -MM, no output named (`-o <file>`, `-o<file>`) and one
/// source file, name the output as gcc does: the source's base name with
/// .o, in the current directory. Several sources keep zig's names (one -o
/// cannot name them); autoconf's object-suffix probe then finds .o, as
/// with gcc.
pub fn objSuffix(ctx: *Ctx, args: Args) !Args {
    var compile = false;
    for (args) |x| {
        if (mem.eql(u8, x, "-c")) compile = true;
        for ([_][]const u8{ "-S", "-E", "-M", "-MM" }) |f| if (mem.eql(u8, x, f)) return args;
        if (x.len > 2 and mem.startsWith(u8, x, "-o")) return args; // a joined -o<file>
    }
    if (!compile or cmdline.outputIndex(args) != null) return args;
    var src: ?[]const u8 = null;
    var it = cmdline.inputs(args);
    while (it.next()) |i| {
        if (!cmdline.isSource(args[i])) continue;
        if (src != null) return args;
        src = args[i];
    }
    const base = cmdline.baseName(src orelse return args);
    const stem = base[0 .. mem.findScalarLast(u8, base, '.') orelse base.len];
    return mem.concat(ctx.arena, []const u8, &.{ args, &.{ "-o", try ctx.fmt("{s}.o", .{stem}) } });
}

/// The caller's -I<dir> and -I <dir> where <dir> is zig-libs or below it
/// become -idirafter <dir>, in place: zig-libs' headers are searched after
/// zig's own MinGW and libc++ headers, as environment.zig's flags put
/// them, so none of its names can shadow one of theirs. Makeconf.win's
/// LOCAL_CPPFLAGS (-I"$(LOCAL_SOFT)/include", on every package compile)
/// is the one that comes this way: Rcmd_environ defaults LOCAL_SOFT to
/// zig-libs (build.zig's rcmdEnviron; b13-fixes), as CRAN sets it to its
/// library tree, and so do a package's -I$(R_TOOLS_SOFT)/include/<dir>
/// (nloptr). An -I of a whole MinGW sysroot broke every libc++ compile
/// (feat-winarm-gaps finding 22: "<cstddef> tried including <stddef.h>
/// but didn't find libc++'s"). zig-libs: each environment's
/// (environment.zig, item 4) and R_ZIG_LIBS (Rcmd_environ's
/// R_HOME/../../zig-libs/<triple>); paths compared ignoring case, `/` or
/// `\`, `.` and `..` (`samePath`). Other -I untouched, -isystem too.
/// Also an -L<dir> (or -L <dir>) under zig-libs that is not a directory is
/// dropped: LOCAL_LIBS names -L"$(LOCAL_SOFT)/lib$(R_ARCH)" (lib/x64)
/// before lib, and zig warned on every link "unable to open library
/// directory" for it (kappa, b13-fixes).
pub fn demoteZigLibs(ctx: *Ctx, args: Args) !Args {
    var roots: std.ArrayList([]const u8) = .empty;
    for (try environment.list(ctx)) |e| if (e.zig_libs) try roots.append(ctx.arena, e.dir);
    if (ctx.getenv("R_ZIG_LIBS")) |v| if (v.len > 0) try roots.append(ctx.arena, v);
    if (roots.items.len == 0) return args;
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        const lib = mem.startsWith(u8, x, "-L");
        if (!lib and !mem.startsWith(u8, x, "-I")) {
            try out.append(ctx.arena, x);
            continue;
        }
        const sep = x.len == 2 and i + 1 < args.len;
        const dir = if (sep) args[i + 1] else if (x.len > 2) x[2..] else {
            try out.append(ctx.arena, x);
            continue;
        };
        const zl = for (roots.items) |r| {
            if (try underPath(ctx, dir, r)) break true;
        } else false;
        if (!zl or (lib and ctx.isDir(dir))) {
            try out.append(ctx.arena, x);
            continue;
        }
        if (!lib) try out.appendSlice(ctx.arena, &.{ "-idirafter", dir });
        if (sep) i += 1;
    }
    return out.items;
}

/// Whether `args` already has `-idirafter <dir>` (`samePath`): an
/// environment's include/ is not added twice (compiler.envFlags), as when
/// demoteZigLibs made the caller's zig-libs -I one.
pub fn hasIdirafter(ctx: *Ctx, args: Args, dir: []const u8) !bool {
    var i: usize = 0;
    while (i + 1 < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "-idirafter") and try samePath(ctx, args[i + 1], dir)) return true;
    }
    return false;
}

/// Windows paths `a` and `b` name the same place, lexically: ignoring
/// case, `/` against `\`, repeated separators, `.` and `..` components.
pub fn samePath(ctx: *Ctx, a: []const u8, b: []const u8) !bool {
    return std.ascii.eqlIgnoreCase(try normalPath(ctx, a), try normalPath(ctx, b));
}

/// `path` is `dir` or below it (`samePath`'s comparison).
pub fn underPath(ctx: *Ctx, path: []const u8, dir: []const u8) !bool {
    const p = try normalPath(ctx, path);
    const d = try normalPath(ctx, dir);
    if (p.len < d.len or !std.ascii.eqlIgnoreCase(p[0..d.len], d)) return false;
    return p.len == d.len or p[d.len] == '/' or (d.len > 0 and d[d.len - 1] == '/');
}

/// `path` with `/` separators, no empty or `.` components and each `..`
/// applied (not above the root: a drive's `C:` or a leading `/` stays).
fn normalPath(ctx: *Ctx, path: []const u8) ![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    const lead = path.len > 0 and (path[0] == '/' or path[0] == '\\');
    var it = mem.tokenizeAny(u8, path, "/\\");
    while (it.next()) |c| {
        if (mem.eql(u8, c, ".")) continue;
        if (mem.eql(u8, c, "..")) {
            if (parts.items.len > 0 and !(parts.items.len == 1 and mem.endsWith(u8, parts.items[0], ":"))) _ = parts.pop();
            continue;
        }
        try parts.append(ctx.arena, c);
    }
    const joined = try mem.join(ctx.arena, "/", parts.items);
    return if (lead) ctx.fmt("/{s}", .{joined}) else joined;
}

/// GNU ld's order in each directory, against what zig finds by itself.
fn importLib(ctx: *Ctx, dirs: Args, name: []const u8) !?[]const u8 {
    for (dirs) |d| {
        const dll_a = try ctx.fmt("{s}/lib{s}.dll.a", .{ d, name });
        if (ctx.isFile(dll_a)) return dll_a;
        // zig will find these itself
        if (ctx.isFile(try ctx.fmt("{s}/{s}.dll", .{ d, name })) or
            ctx.isFile(try ctx.fmt("{s}/{s}.lib", .{ d, name })) or
            ctx.isFile(try ctx.fmt("{s}/lib{s}.a", .{ d, name }))) return null;
        const lib_lib = try ctx.fmt("{s}/lib{s}.lib", .{ d, name });
        if (ctx.isFile(lib_lib)) return lib_lib;
    }
    return null;
}

/// Whether zig links its own -l<name> on a windows-gnu link, before any
/// -L directory: a non-archive lib<name>.a first on -L links for these
/// (b13-stress F11, both zigs 0.17.1, x86_64 and aarch64, delta
/// 2026-11-24), while an unknown name reads the file and fails. Its libc,
/// C++ and unwinder runtimes by name (`zig_runtimes`), and every name
/// with a MinGW .def in zig's lib dir (lib-common, then the arch's
/// lib64/libarm64; conda-forge's has more, msvcrt and synchronization):
/// ws2_32, ole32, psapi, shell32, kernel32 and the like. zig's lib dir:
/// ZIG_LIB_DIR, else beside the zig rzig runs (<dir>/lib, upstream's and
/// the wheel's; <dir>/../lib/zig, conda's); `python3 -m ziglang` names
/// none, so only the runtimes count there. For the trace only.
fn zigServes(ctx: *Ctx, name: []const u8) !bool {
    if (zig_runtimes.has(name)) return true;
    const lib = (try zigLibDir(ctx)) orelse return false;
    const arch_dir = switch (ctx.arch) {
        .x86_64 => "lib64",
        .aarch64 => "libarm64",
    };
    for ([_][]const u8{ "lib-common", arch_dir }) |d| for ([_][]const u8{ "def", "def.in" }) |ext| {
        if (ctx.isFile(try ctx.fmt("{s}/libc/mingw/{s}/{s}.{s}", .{ lib, d, name, ext }))) return true;
    };
    return false;
}

const zig_runtimes = std.StaticStringMap(void).initComptime(.{
    .{"c"},      .{"m"},      .{"pthread"}, .{"winpthread"}, .{"mingw32"}, .{"mingwex"},
    .{"uuid"},   .{"dxguid"}, .{"c++"},     .{"stdc++"},     .{"c++abi"},  .{"supc++"},
    .{"unwind"}, .{"gcc"},    .{"gcc_s"},   .{"gcc_eh"},
});

/// The lib dir of the zig rzig runs (ctx.zig): ZIG_LIB_DIR as set (not
/// checked, as zig takes it), else <dir>/lib (upstream's, the wheel's, the
/// toolchain tree's zig/) or <dir>/../lib/zig (conda's, Library/bin's on
/// Windows), the first that holds std/std.zig; null for `python3 -m
/// ziglang` or a zig with neither beside it. The link trace's zigServes
/// reads it, and windres' INCLUDE (binutils.zig's zigHeaders).
/// libcxx_mirror.zig has its own (ZIG_LIB_DIR, else conda's layout).
pub fn zigLibDir(ctx: *Ctx) !?[]const u8 {
    if (ctx.getenv("ZIG_LIB_DIR")) |d| return d;
    const argv = ctx.zig orelse return null;
    if (argv.len != 1) return null;
    const p = argv[0];
    const dir = if (mem.lastIndexOfAny(u8, p, "/\\")) |i| p[0..i] else ".";
    const up = try ctx.fmt("{s}/lib", .{dir});
    if (ctx.isFile(try ctx.fmt("{s}/std/std.zig", .{up}))) return up;
    const conda = try ctx.fmt("{s}/../lib/zig", .{dir});
    if (ctx.isFile(try ctx.fmt("{s}/std/std.zig", .{conda}))) return conda;
    return null;
}

/// The first of GNU ld's and zig's names for -l<name> in the first
/// directory of `dirs` that has one (any of them: a trace says where the
/// name is, importLib what is linked; null: libs may drop an
/// `rtools_curl` name).
fn resolved(ctx: *Ctx, dirs: Args, name: []const u8) !?[]const u8 {
    for (dirs) |d| {
        const names = [_][]const u8{
            try ctx.fmt("{s}/lib{s}.dll.a", .{ d, name }), try ctx.fmt("{s}/{s}.dll", .{ d, name }),
            try ctx.fmt("{s}/{s}.lib", .{ d, name }),      try ctx.fmt("{s}/lib{s}.a", .{ d, name }),
            try ctx.fmt("{s}/lib{s}.lib", .{ d, name }),
        };
        for (names) |p| if (ctx.isFile(p)) return p;
    }
    return null;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");
const expectArgs = testutil.expectArgs;

test "import libraries GNU ld would find; zig's own names left to zig; -mwindows" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    for ([_][]const u8{ "d1/libdlla.dll.a", "d1/ziglib.lib", "d1/libmsvc.lib", "d1/stop.dll", "d2/libstop.dll.a", "d2/libdlla.lib", "d2/libonly2.dll.a" }) |p| try f.touch(p);
    const l1 = f.fmt("-L{s}", .{f.path("d1")});
    const l2 = f.fmt("-L{s}", .{f.path("d2")});
    try expectArgs(&.{
        l1,          l2,                          f.path("d1/libdlla.dll.a"), "-lziglib",   f.path("d1/libmsvc.lib"), "-lstop",
        "-lnowhere", f.path("d2/libonly2.dll.a"), "-L",                       "/x",         "-l",                     "x",
        "-mwindows", "-lgdi32",                   "-lcomdlg32",               "-lwinspool", "-ladvapi32",             "-lshell32",
    }, try libs(&f.ctx, &.{ l1, l2, "-ldlla", "-lziglib", "-lmsvc", "-lstop", "-lnowhere", "-lonly2", "-L", "/x", "-l", "x", "-mwindows" }));
    // -mwindows as a word only
    try expectArgs(&.{"-mwindowsx"}, try libs(&f.ctx, &.{"-mwindowsx"}));
}

test "Rtools' curl closure: an unresolved -lidn2 ... -lpsl dropped; resolved ones, zig's own and other names kept" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    // zig-libs (zig-libcurl's closure, zig-libgnurx's libregex.a) and a
    // conda env with conda-forge's libssh2.lib
    for ([_][]const u8{ "z/libcurl.a", "z/libbz2.a", "z/liblzma.a", "z/libiconv.a", "z/libssl.a", "z/libcrypto.a", "z/libz.a", "z/libzstd.a", "z/libbrotlidec.a", "z/libbrotlicommon.a", "z/libregex.a", "e/libssh2.lib" }) |p| try f.touch(p);
    const lz = f.fmt("-L{s}", .{f.path("z")});
    const le = f.fmt("-L{s}", .{f.path("e")});
    // Rhtslib 3.8.0's Makevars.win PKG_LIBS (brotli: R_TOOLS_SOFT is zig-libs)
    const rhtslib: Args = &.{ "-lm", "-lbz2", "-llzma", "-lcurl", "-lsecur32", "-lbrotlidec", "-lbrotlicommon", "-lbcrypt", "-lidn2", "-lunistring", "-liconv", "-lssl", "-lcrypto", "-lz", "-lcrypt32", "-lwsock32", "-lwldap32", "-lssh2", "-lgcrypt", "-lgpg-error", "-lws2_32", "-lzstd", "-lregex" };
    const in = try mem.concat(f.ctx.arena, []const u8, &.{ &.{ "-shared", "-o", "Rhtslib.dll", "a.o", lz, le }, rhtslib });
    const kept: Args = &.{ "-shared", "-o", "Rhtslib.dll", "a.o", lz, le, "-lm", "-lbz2", "-llzma", "-lcurl", "-lsecur32", "-lbrotlidec", "-lbrotlicommon", "-lbcrypt", "-liconv", "-lssl", "-lcrypto", "-lz", "-lcrypt32", "-lwsock32", "-lwldap32", f.path("e/libssh2.lib"), "-lws2_32", "-lzstd", "-lregex" };
    try expectArgs(kept, try libs(&f.ctx, in));
    try testing.expectEqualStrings("", f.takeWarnings());
    // the trace names each dropped one
    try f.env.put("RZIG_TRACE", "1");
    try expectArgs(&.{ lz, le, f.path("e/libssh2.lib") }, try libs(&f.ctx, &.{ lz, le, "-lidn2", "-lssh2", "-lgpg-error", "-lnghttp2", "-lpsl", "-lunistring", "-lgcrypt" }));
    try testing.expectEqualStrings(f.fmt(
        \\rzig-test: lib -lidn2 (dropped: Rtools curl closure)
        \\rzig-test: lib -lssh2 {s}
        \\rzig-test: lib -lgpg-error (dropped: Rtools curl closure)
        \\rzig-test: lib -lnghttp2 (dropped: Rtools curl closure)
        \\rzig-test: lib -lpsl (dropped: Rtools curl closure)
        \\rzig-test: lib -lunistring (dropped: Rtools curl closure)
        \\rzig-test: lib -lgcrypt (dropped: Rtools curl closure)
        \\
    , .{f.path("e/libssh2.lib")}), f.takeWarnings());
    _ = f.env.swapRemove("RZIG_TRACE");
    // any of zig's and GNU ld's names in any -L directory keeps it
    for ([_][]const u8{ "z/libidn2.a", "e/unistring.lib", "e/libgcrypt.dll.a", "e/gpg-error.dll", "e/libpsl.lib" }) |p| try f.touch(p);
    try expectArgs(
        &.{ lz, le, "-lidn2", "-lunistring", f.path("e/libgcrypt.dll.a"), "-lgpg-error", f.path("e/libpsl.lib") },
        try libs(&f.ctx, &.{ lz, le, "-lidn2", "-lunistring", "-lgcrypt", "-lgpg-error", "-lpsl" }),
    );
    // a two-argument -L is searched as well (b14-review B7)
    const le2: Args = &.{ "-L", f.path("e") };
    try expectArgs(
        try mem.concat(f.ctx.arena, []const u8, &.{ le2, &.{ f.path("e/libgcrypt.dll.a"), f.path("e/libpsl.lib"), "-lgpg-error" } }),
        try libs(&f.ctx, try mem.concat(f.ctx.arena, []const u8, &.{ le2, &.{ "-lgcrypt", "-lpsl", "-lgpg-error", "-lnghttp2" } })),
    );
    // a name zig serves (a .def in its MinGW tree) is zig's
    for ([_][]const u8{ "up/zig", "up/lib/std/std.zig", "up/lib/libc/mingw/lib-common/nghttp2.def" }) |p| try f.touch(p);
    f.ctx.zig = &.{f.path("up/zig")};
    try expectArgs(&.{"-lnghttp2"}, try libs(&f.ctx, &.{"-lnghttp2"}));
    // only the list's names, as one-argument -l: other unresolved ones
    // stay and fail the link as before
    const others: Args = &.{ "-lnowhere", "-lidn", "-lssh", "-lcharset", "-l", "idn2", "-Wl,-lidn2", "-lidn2x" };
    try expectArgs(others, try libs(&f.ctx, others));
}

test "RZIG_TRACE: where each -l is, zig-libs' archive first" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    for ([_][]const u8{ "z/libgdal.a", "z/libz.a", "e/gdal.lib", "e/libz.dll.a", "e/zlib.lib" }) |p| try f.touch(p);
    const lz = f.fmt("-L{s}", .{f.path("z")});
    const le = f.fmt("-L{s}", .{f.path("e")});
    const in: Args = &.{ lz, le, "-lgdal", "-lz", "-lzlib", "-lkernel32" };
    // the arguments are what they were without the trace
    try expectArgs(in, try libs(&f.ctx, in));
    try testing.expectEqualStrings("", f.takeWarnings());
    try f.env.put("RZIG_TRACE", "0");
    try expectArgs(in, try libs(&f.ctx, in));
    try testing.expectEqualStrings("", f.takeWarnings());
    try f.env.put("RZIG_TRACE", "1");
    try expectArgs(in, try libs(&f.ctx, in));
    try testing.expectEqualStrings(f.fmt("rzig-test: lib -lgdal {s}\nrzig-test: lib -lz {s}\nrzig-test: lib -lzlib {s}\nrzig-test: lib -lkernel32 (none)\n", .{
        f.path("z/libgdal.a"), f.path("z/libz.a"), f.path("e/zlib.lib"),
    }), f.takeWarnings());
}

test "RZIG_TRACE: (zig) for a name zig serves itself, whatever -L holds" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    // a library tree's lib/ with MinGW's import libraries and a libc++.a
    for ([_][]const u8{ "t/libc++.a", "t/libws2_32.a", "t/libole32.a", "t/libaclui.a", "t/libgdal.a" }) |p| try f.touch(p);
    // upstream's layout: <dir>/zig, <dir>/lib/std/std.zig
    for ([_][]const u8{ "up/zig", "up/lib/std/std.zig", "up/lib/libc/mingw/lib-common/ws2_32.def.in", "up/lib/libc/mingw/lib-common/ole32.def", "up/lib/libc/mingw/lib64/aclui.def" }) |p| try f.touch(p);
    try f.env.put("RZIG_TRACE", "1");
    const in: Args = &.{ f.fmt("-L{s}", .{f.path("t")}), "-lc++", "-lws2_32", "-lole32", "-laclui", "-lgdal" };
    const want = "rzig-test: lib -lc++ (zig)\nrzig-test: lib -lws2_32 {s}\nrzig-test: lib -lole32 {s}\nrzig-test: lib -laclui {s}\nrzig-test: lib -lgdal {s}\n";
    // no zig known: the runtimes alone
    try expectArgs(in, try libs(&f.ctx, in));
    try testing.expectEqualStrings(f.fmt(want, .{ f.path("t/libws2_32.a"), f.path("t/libole32.a"), f.path("t/libaclui.a"), f.path("t/libgdal.a") }), f.takeWarnings());
    // the zig rzig runs: its .def names too, lib64's on x86_64 only
    f.ctx.zig = &.{f.path("up/zig")};
    f.ctx.arch = .x86_64;
    try expectArgs(in, try libs(&f.ctx, in));
    try testing.expectEqualStrings(f.fmt(want, .{ "(zig)", "(zig)", "(zig)", f.path("t/libgdal.a") }), f.takeWarnings());
    f.ctx.arch = .aarch64;
    _ = try libs(&f.ctx, in);
    try testing.expectEqualStrings(f.fmt(want, .{ "(zig)", "(zig)", f.path("t/libaclui.a"), f.path("t/libgdal.a") }), f.takeWarnings());
    // conda's layout, <env>/bin/zig and <env>/lib/zig; ZIG_LIB_DIR first
    for ([_][]const u8{ "env/bin/zig", "env/lib/zig/std/std.zig", "env/lib/zig/libc/mingw/lib-common/ole32.def" }) |p| try f.touch(p);
    f.ctx.zig = &.{f.path("env/bin/zig")};
    _ = try libs(&f.ctx, in);
    try testing.expectEqualStrings(f.fmt(want, .{ f.path("t/libws2_32.a"), "(zig)", f.path("t/libaclui.a"), f.path("t/libgdal.a") }), f.takeWarnings());
    // python3 -m ziglang: no lib dir
    f.ctx.zig = &.{ "python3", "-m", "ziglang" };
    _ = try libs(&f.ctx, in);
    try testing.expectEqualStrings(f.fmt(want, .{ f.path("t/libws2_32.a"), f.path("t/libole32.a"), f.path("t/libaclui.a"), f.path("t/libgdal.a") }), f.takeWarnings());
    try f.env.put("ZIG_LIB_DIR", f.path("up/lib"));
    _ = try libs(&f.ctx, in);
    try testing.expectEqualStrings(f.fmt(want, .{ "(zig)", "(zig)", f.path("t/libaclui.a"), f.path("t/libgdal.a") }), f.takeWarnings());
}

test "defaultLibs: -lws2_32, -lkernel32 and the synchronization API set last on a DLL link, as gcc's LIB_SPEC applies; nothing elsewhere" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // winshlib.mk's link, R CMD SHLIB's, a CMake-style one with -nostartfiles
    for ([_]Args{
        &.{ "-shared", "-s", "-static-libgcc", "-o", "ragg.dll", "tmp.def", "a.o", "-lfreetype", "-LC:/R/bin/x64", "-lR" },
        &.{ "-shared", "-o", "p.dll", "@C:/t/.rzig/objects.rsp" },
        &.{ "-O2", "-shared -s", "-nostartfiles", "-o", "x.dll", "x.o", "-lws2_32" },
    }) |args| try expectArgs(try std.mem.concat(c.arena, []const u8, &.{ args, &.{ "-lws2_32", "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" } }), try defaultLibs(c, args));
    // kernel32 right before the API set, the last two words: lld takes a
    // function both export (Sleep) from the first library on the line, so
    // only WaitOnAddress and WakeByAddress* come from the API set
    // (b15-langs review)
    const l = try defaultLibs(c, &.{ "-shared", "-o", "p.dll", "a.o" });
    try expectArgs(&.{ "-lkernel32", "-lapi-ms-win-core-synch-l1-2-0" }, l[l.len - 2 ..]);
    // executables, compiles, -nostdlib and -nodefaultlibs, -shared inside
    // another word: unchanged
    for ([_]Args{
        &.{ "-o", "conftest.exe", "conftest.c" },
        &.{ "-c", "-shared", "a.c" },
        &.{ "-E", "-shared", "a.c" },
        &.{ "-shared", "-nostdlib", "-o", "x.dll", "x.o" },
        &.{ "-shared", "-nodefaultlibs", "-o", "x.dll", "x.o" },
        &.{ "-Wl,-shared", "-o", "x.dll", "x.o" },
        &.{ "-sharedx", "-o", "x.dll", "x.o" },
    }) |args| try expectArgs(args, try defaultLibs(c, args));
}

test "unwinder: -lunwind last on a C image link (DLL or program); nothing elsewhere" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // R CMD SHLIB's link (gifski's prebuilt Rust library), a program, a
    // -nostartfiles DLL, after defaultLibs' -lws2_32
    for ([_]Args{
        &.{ "-shared", "-s", "-static-libgcc", "-o", "gifski.dll", "tmp.def", "wrapper.o", "-Lw/lib", "-lgifski", "-lws2_32", "-lntdll" },
        &.{ "-o", "conftest.exe", "conftest.c" },
        &.{ "-O2", "-shared", "-nostartfiles", "-o", "x.dll", "x.o", "-lws2_32" },
    }) |args| try expectArgs(try std.mem.concat(c.arena, []const u8, &.{ args, &.{"-lunwind"} }), try unwinder(c, args, false));
    // C++ (zig's libc++ brings libunwind), compiles, no output, a partial
    // link, -nostdlib, -nodefaultlibs, the caller's own -lunwind, a
    // version query: unchanged
    try expectArgs(&.{ "-shared", "-o", "p.dll", "a.o" }, try unwinder(c, &.{ "-shared", "-o", "p.dll", "a.o" }, true));
    for ([_]Args{
        &.{ "-c", "a.c", "-o", "a.o" },
        &.{ "-E", "-xc", "-DRC_INVOKED", "r.rc", "-o", "r.i" },
        &.{ "-S", "a.c", "-o", "a.s" },
        &.{ "-M", "a.c", "-o", "a.d" },
        &.{ "-MM", "a.c", "-o", "a.d" },
        &.{ "-shared", "a.o" },
        &.{ "-r", "a.o", "-o", "part.o" },
        &.{ "-shared", "-nostdlib", "-o", "x.dll", "x.o" },
        &.{ "-shared", "-nodefaultlibs", "-o", "x.dll", "x.o" },
        &.{ "-shared", "-o", "x.dll", "x.o", "-lunwind", "-lws2_32" },
        &.{"--version"},
    }) |args| try expectArgs(args, try unwinder(c, args, false));
}

test "-lsynchronization: the API set's name, which both zigs have an import library for" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const l1 = f.fmt("-L{s}", .{f.path("d1")});
    // Rust's libraries on a package's link line
    try expectArgs(
        &.{ "a.o", l1, "-lrustpkg", "-lws2_32", "-lapi-ms-win-core-synch-l1-2-0", "-lntdll" },
        try libs(&f.ctx, &.{ "a.o", l1, "-lrustpkg", "-lws2_32", "-lsynchronization", "-lntdll" }),
    );
    // looked up under the new name, as any other -l
    try f.touch("d1/libapi-ms-win-core-synch-l1-2-0.dll.a");
    try expectArgs(&.{ l1, f.path("d1/libapi-ms-win-core-synch-l1-2-0.dll.a") }, try libs(&f.ctx, &.{ l1, "-lsynchronization" }));
    // only that name, as a one-argument -l
    const others: Args = &.{ "-lsynchronizationx", "-lsynch", "-l", "synchronization", "-Wl,-lsynchronization" };
    try expectArgs(others, try libs(&f.ctx, others));
}

test "noLtoLink: -flto and -flto=<x> off a link; the rest kept" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try expectArgs(
        &.{ "-shared", "-O2", "-o", "pkg.dll", "f.o", "-fno-lto" },
        try noLtoLink(&f.ctx, &.{ "-shared", "-flto", "-O2", "-o", "pkg.dll", "f.o", "-flto=thin", "-fno-lto", "-flto=auto" }),
    );
}

test "implib: <output>.rzig.lib through -Xlinker, to delete; none over the caller's own" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    // winshlib.mk's link, and a program in a directory with a comma
    try expectArgs(&.{ "-Xlinker", "--out-implib=pkg.dll.rzig.lib" }, try implib(c, &.{ "-shared", "-s", "-o", "pkg.dll", "tmp.def", "a.o" }));
    try expectArgs(&.{ "-Xlinker", "--out-implib=C:/a,b/px.exe.rzig.lib" }, try implib(c, &.{ "px.o", "-o", "C:/a,b/px.exe" }));
    // main.zig's run deletes them after the link
    try expectArgs(&.{ "pkg.dll.rzig.lib", "C:/a,b/px.exe.rzig.lib" }, c.discard.items);
    // the caller names one (CMake's -Wl,--out-implib,lib<name>.dll.a),
    // or there is no output to name it after: none, nothing to delete
    c.discard = .empty;
    for ([_]Args{
        &.{ "-shared", "-o", "libfoo.dll", "a.o", "-Wl,--out-implib,libfoo.dll.a" },
        &.{ "-shared", "-o", "foo.dll", "a.o", "-Xlinker", "--out-implib", "-Xlinker", "foo.lib" },
        &.{ "-shared", "-o", "foo.dll", "a.o", "-Wl,-implib,foo.lib" },
        &.{ "-shared", "-Xlinker", "-o", "a.o" },
        &.{ "-shared", "a.o", "-o" },
    }) |args| try expectArgs(&.{}, try implib(c, args));
    try testing.expectEqual(0, c.discard.items.len);
}

test "brepro: -Wl,-Brepro on an image link, none when the caller names it" {
    try expectArgs(&.{"-Wl,-Brepro"}, brepro(&.{ "-shared", "-s", "-o", "p.dll", "a.o" }));
    for ([_]Args{
        &.{ "-shared", "-o", "p.dll", "a.o", "-Wl,-Brepro" },
        &.{ "-shared", "-o", "p.dll", "a.o", "-Wl,/BREPRO" },
        &.{ "-shared", "-o", "p.dll", "a.o", "-Xlinker", "/Brepro" },
    }) |in| try expectArgs(&.{}, brepro(in));
}

test "noIcf: /OPT:NOICF first in _LINK_, the caller's words kept after it, once" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    try noIcf(c);
    try testing.expectEqualStrings("/OPT:NOICF", c.env.get("_LINK_").?);
    try testing.expectEqual(1, c.env_set.items.len);
    // already there (a nested rzig): left as it is
    try c.env.put("_LINK_", "/verbose /opt:noicf");
    c.env_set = .empty;
    try noIcf(c);
    try testing.expectEqualStrings("/verbose /opt:noicf", c.env.get("_LINK_").?);
    try testing.expectEqual(0, c.env_set.items.len);
    // the caller's own, after ours
    try c.env.put("_LINK_", "/OPT:ICF");
    try noIcf(c);
    try testing.expectEqualStrings("/OPT:NOICF /OPT:ICF", c.env.get("_LINK_").?);
}

test "objSuffix: gcc's .o for -c without -o" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try expectArgs(&.{ "-O2", "-c", "libquickjs.c", "-o", "libquickjs.o" }, try objSuffix(&f.ctx, &.{ "-O2", "-c", "libquickjs.c" }));
    try expectArgs(&.{ "-c", "src\\sub/a.cpp", "-I", "x.c", "-include", "b.h", "-o", "a.o" }, try objSuffix(&f.ctx, &.{ "-c", "src\\sub/a.cpp", "-I", "x.c", "-include", "b.h" }));
    try expectArgs(&.{ "-c", "x.f90", "-o", "x.o" }, try objSuffix(&f.ctx, &.{ "-c", "x.f90" }));
    // an output named, several sources, no -c, -E, -S, -M, -MM: unchanged
    for ([_]Args{
        &.{ "-c", "a.c", "-o", "b.o" },
        &.{ "-c", "a.c", "-ob.o" },
        &.{ "-c", "a.c", "b.c" },
        &.{ "a.c", "-o", "a" },
        &.{ "-E", "-c", "a.c" },
        &.{ "-M", "-c", "a.c" },
        &.{ "-MM", "-c", "a.c" },
        &.{ "-S", "-c", "a.c" },
        &.{ "-c", "-" },
        &.{ "-c", "a.o" },
    }) |args| try expectArgs(args, try objSuffix(&f.ctx, args));
}

test "exeSuffix: gcc's .exe for an executable named without an extension" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try expectArgs(&.{ "-O2", "px.c", "-o", "px.exe" }, try exeSuffix(&f.ctx, &.{ "-O2", "px.c", "-o", "px" }));
    try expectArgs(&.{ "-o", "tools/cmdzip.exe", "a.c" }, try exeSuffix(&f.ctx, &.{ "-o", "tools/cmdzip", "a.c" }));
    try expectArgs(&.{ "-o", "C:\\x.y\\conftest.exe", "a.c" }, try exeSuffix(&f.ctx, &.{ "-o", "C:\\x.y\\conftest", "a.c" }));
    // already named, a DLL, a compile, an object: unchanged
    try expectArgs(&.{ "-o", "px.exe", "px.c" }, try exeSuffix(&f.ctx, &.{ "-o", "px.exe", "px.c" }));
    try expectArgs(&.{ "-shared", "-o", "ps", "a.o" }, try exeSuffix(&f.ctx, &.{ "-shared", "-o", "ps", "a.o" }));
    try expectArgs(&.{ "-c", "a.c", "-o", "a" }, try exeSuffix(&f.ctx, &.{ "-c", "a.c", "-o", "a" }));
    try expectArgs(&.{ "-Xlinker", "-o", "a.c" }, try exeSuffix(&f.ctx, &.{ "-Xlinker", "-o", "a.c" }));
}

test "samePath and underPath: case, separators, `.` and `..`, not a longer name" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    const c = &f.ctx;
    try testing.expect(try samePath(c, "C:/env/Library/lib/R/../../zig-libs/x/include", "c:\\ENV\\library\\zig-libs\\x\\include\\"));
    try testing.expect(try samePath(c, "C:/a/./b//c", "C:/a/b/c"));
    try testing.expect(!try samePath(c, "C:/a/b", "C:/a/bc"));
    try testing.expect(!try samePath(c, "C:/a/b", "D:/a/b"));
    // `..` never goes above a drive or the root
    try testing.expect(try samePath(c, "C:/../a", "C:/a"));
    try testing.expect(try samePath(c, "/../a", "/a"));
    try testing.expect(try underPath(c, "C:/zl/include/nlopt", "c:\\ZL"));
    try testing.expect(try underPath(c, "C:/zl", "C:/zl/"));
    try testing.expect(!try underPath(c, "C:/zl2/include", "C:/zl"));
    try testing.expect(!try underPath(c, "C:/z", "C:/zl"));
}

test "Windows: -Wl,-Bdynamic as zig's falling-back search mode, -Bstatic kept; other spellings as they are (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    // rustc's pair around a cdylib's native libraries (gifski's winapi)
    try expectArgs(
        &.{ "-shared", "-o", "g.dll", "a.o", "-Wl,-Bstatic", "x.rlib", "-Wl,-search_paths_first", "-lwinapi_advapi32", "-lkernel32" },
        try libs(&f.ctx, &.{ "-shared", "-o", "g.dll", "a.o", "-Wl,-Bstatic", "x.rlib", "-Wl,-Bdynamic", "-lwinapi_advapi32", "-lkernel32" }),
    );
    const others: Args = &.{ "-Wl,-Bdynamic,-rpath,/x", "-Xlinker", "-Bdynamic", "-Wl,-Bdynamicx", "-Bdynamic" };
    try expectArgs(others, try libs(&f.ctx, others));
}

test "Windows: -lstdc++ is zig's libc++, never an environment's libstdc++.dll.a (b15-langs)" {
    var f: testutil.Fixture = undefined;
    try f.init(.windows);
    defer f.deinit();
    try f.touch("env/libstdc++.dll.a");
    const l = f.fmt("-L{s}", .{f.path("env")});
    try expectArgs(&.{ "a.o", l, "-ltok", "-lc++", "-lole32" }, try libs(&f.ctx, &.{ "a.o", l, "-ltok", "-lstdc++", "-lole32" }));
}
