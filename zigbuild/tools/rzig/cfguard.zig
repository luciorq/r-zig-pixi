//! Windows links: the Control Flow Guard symbol zig's MinGW runtime lacks
//! (stress round 2, Z11). Code compiled with CFG (clang -mguard=cf, MSVC
//! /guard:cf, Rust's windows-gnullvm std) calls through
//! __guard_dispatch_icall_fptr on x86_64. mingw-w64 defines that pointer in
//! cfguard/mingw_cfguard_support.c and its target,
//! __guard_dispatch_icall_dummy (a `jmp *%rax`), in cfguard/guard_dispatch.S.
//! zig 0.16 (conda-forge's and upstream's) builds libmingw32 from the .c
//! file without the .S file, so such a link stops: "lld-link: error:
//! undefined symbol: __guard_dispatch_icall_dummy, referenced by
//! libmingw32.lib(mingw_cfguard_support.obj)". On kappa, magick's link
//! (its clang-x86_64 r-windows bundle: librsvg-2.a holds Rust's std,
//! compiled with CFG) and a one-file repro (`zig cc -mguard=cf`) fail so.
//!
//! The fix is guard_dispatch.S's part, objects/cfguard.zig (a naked
//! function around the one instruction; cfguard.S until
//! chore-release-11). R's build compiles it
//! into R_HOME/bin/toolchain/cfguard.o, beside rzig (build.zig's
//! linkObject), as dso_fini.zig's object; rzig assembled it into its cache
//! at link time before (feat-r-home-link-objects). compiler.zig passes it
//! on every Windows link (an -o, no compile-only flag and no -r: a partial
//! link makes no image, and zig's COFF -r takes one object). Nothing uses it
//! unless libmingw32's mingw_cfguard_support.obj is pulled in; other links
//! carry its 16 bytes of code. A zig whose libmingw32 has guard_dispatch.S's
//! member never pulls that member, as the symbol is already defined. The
//! code is x86_64's: R's build makes no cfguard.o for another
//! architecture, and on Windows on ARM rzig adds clear_cache.o in its
//! place (clear_cache.zig, compiler.zig). ARM64 needs no stub. clang's
//! ARM64 CFG calls only __guard_check_icall_fptr (the target in x15), and
//! zig's libmingw32 defines that pointer for aarch64
//! (mingw_cfguard_support.c), aimed at a function that only returns. Such
//! a link works and checks nothing: a MinGW image has no load config, so
//! CFG is not enforced, as on x86_64. link-objects-test.sh checks both
//! arches (feat-winarm-gaps).
//!
//! The symbol is excluded from lld's MinGW auto-export (a DLL with no .def
//! file and no dllexport exports every global symbol), with the
//! `-exclude-symbols:` directive clang writes for a hidden symbol: a DLL
//! exports what it exported before. A link that defines the symbol itself
//! in an object stops at a duplicate symbol; none is known. An archive
//! member, pulled only when needed, would avoid both, but takes a second
//! tool (zig ar) and step to make.
//!
//! The object also carries zig-toolchain-core's setjmp shim (register
//! M-3; zigbuild/vendor/zig-toolchain-core, src/shim/setjmp.zig, linked
//! in by rzig's build.zig as the module setjmp_shim). conda-forge's zig
//! compiles setjmp as a call to `_setjmp` (its libmingw32's), upstream
//! zig as a call through the CRT import `__imp__setjmp`. A link by
//! conda-forge's zig of objects of both kinds, such as libs-zig-pixi's
//! win-64 archives built with upstream zig (libpng, poppler; ZT-070),
//! stopped at "__intrinsic_setjmp was replaced". The shim defines
//! `__imp__setjmp` as a pointer to `__intrinsic_setjmp`, the one that
//! link already has; with upstream zig the CRT import member is then not
//! pulled. zig-toolchain-core tested the 8 combinations of objects and
//! linking zig on Windows Server 2025.
//!
//! No object when the file is missing: the link goes on without it, with
//! a warning.
const std = @import("std");
const cmdline = @import("cmdline.zig");
const Args = cmdline.Args;

/// The file in rzig's directory (compiler.zig's linkObject).
pub const file = "cfguard.o";
pub const consequence = "code compiled with Control Flow Guard cannot link";

/// Whether a command links an image: an -o, no compile-only flag and no
/// -r (`--version`, `-E` for windres, `-c` and a partial link get nothing).
pub fn wanted(args: Args) bool {
    return !cmdline.compileOnly(args) and cmdline.anyWord(args, "-o") and !cmdline.anyWord(args, "-r");
}

// ---------------------------------------------------------------------------

const testing = std.testing;

test wanted {
    try testing.expect(wanted(&.{ "-shared", "-o", "p.dll", "a.o" }));
    try testing.expect(wanted(&.{ "-o", "prog.exe", "a.o" }));
    for ([_]Args{
        &.{"--version"},
        &.{ "-E", "-xc", "-DRC_INVOKED", "r.rc" },
        &.{ "-c", "a.c", "-o", "a.o" },
        &.{ "-shared", "a.o" },
        &.{ "-r", "a.o", "-o", "part.o" },
    }) |args| try testing.expect(!wanted(args));
}
