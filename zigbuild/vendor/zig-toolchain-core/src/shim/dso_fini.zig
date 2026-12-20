//! Finalization object for linux-gnu shared libraries: the part of gcc's
//! crtbeginS.o that a zig link of a shared library lacks.
//!
//! zig links linux-gnu shared libraries without crtbeginS.o when it uses
//! its own glibc, as it does for a named target (`-target
//! x86_64-linux-gnu.2.28`, what a wrapper passes; for the native target
//! it links the host's libc and crtbeginS.o instead). The library
//! gets no .fini_array entry that calls __cxa_finalize, and lld's
//! stand-in for __dso_handle is the image base. The handlers a library
//! registers with __cxa_atexit (C++ static destructors) or atexit then
//! stay registered after dlclose, and glibc calls them at exit, after the
//! library's code is unmapped: the process crashes at exit (SIGSEGV).
//! Seen with R packages unloaded and then R quitting (lme4, fstcore,
//! RcppParallel with a zig-built libtbb.so).
//!
//! This object defines __dso_handle (its own address) and adds a
//! .fini_array entry that calls glibc's __cxa_finalize with it, so the
//! library's handlers run, and are forgotten, when it is unloaded.
//!
//! A wrapper links it into every linux-gnu shared link (`-shared`), as
//! the first input, where gcc puts crtbeginS.o: its .fini_array entry is
//! then the library's first, which runs last, after the library's own
//! destructors. Compile it position independent (it goes into shared
//! libraries), ReleaseSmall and stripped. Do not link it:
//! - with -nostartfiles or -nostdlib: the link chooses its own startup
//!   files, and gcc leaves crtbeginS.o out too;
//! - into executables: they are never unloaded, their handlers run at
//!   exit with their code still mapped;
//! - into static archives: ar makes them, nothing is linked;
//! - on macOS or Windows: they do not have this defect.
//!
//! A crtbeginS.o that a link names itself still links: __dso_handle is
//! weak here, so its strong one wins, and its own __cxa_finalize call
//! leaves nothing for ours to run (glibc runs each handler once).
//!
//! tests/dso_fini/ checks it (`zig build test`, linux-gnu hosts): a C++
//! static destructor in a zig-linked shared library runs at dlclose with
//! this object, and does not without it.

/// __dso_handle's storage: weak, so a crtbeginS.o the link names itself
/// wins; hidden, so each library has its own.
var dso_handle: *const anyopaque = @ptrCast(&dso_handle);

/// __dso_handle by its symbol, whichever definition the link chose.
const handle = @extern(*const *const anyopaque, .{ .name = "__dso_handle", .visibility = .hidden });

/// glibc's, weak: its address, null when nothing defines it. A variable,
/// so the test is made at run time (zig takes an @extern's address for
/// non-null).
var cxa_finalize: ?*const fn (*const anyopaque) callconv(.c) void = @extern(?*const fn (*const anyopaque) callconv(.c) void, .{ .name = "__cxa_finalize", .linkage = .weak });

fn finalize() callconv(.c) void {
    if (cxa_finalize) |f| f(handle.*);
}

/// The .fini_array entry, the first of the library's when this object
/// is the first input, so it runs last. Exported to be kept (zig drops an
/// unreferenced declaration); hidden, so it is local in the library, as
/// a static one is; weak, so a link that has this object twice (named by
/// hand, or in a -r object) keeps one entry, not a duplicate symbol.
const finalize_p: *const fn () callconv(.c) void linksection(".fini_array") = &finalize;

comptime {
    @export(&dso_handle, .{ .name = "__dso_handle", .linkage = .weak, .visibility = .hidden });
    @export(&finalize_p, .{ .name = "ztc_dso_fini_p", .linkage = .weak, .visibility = .hidden });
}
