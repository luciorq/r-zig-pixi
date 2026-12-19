//! R's wasm main module's own code (wave 19 stage 11): the entry point in
//! place of src/main/Rmain.c, and what Emscripten 6.0.8 lacks that R's
//! C and zig's clang ask for. Linked into R.wasm by zigbuild/emscripten.zig.
const std = @import("std");

extern fn Rf_initialize_R(argc: c_int, argv: [*]?[*:0]u8) c_int;
extern fn Rf_mainloop() void;
extern fn emscripten_stack_get_base() usize;
extern fn emscripten_stack_get_end() usize;
extern fn __errno_location() *c_int;
extern fn __gxx_wasm_personality_v0(exception: ?*anyopaque) c_int;
extern var R_running_as_main_program: c_int;
extern var R_CStackStart: usize;
extern var R_CStackLimit: usize;
extern var R_CStackDir: c_int;

/// main(argc, argv): clang's name for it on wasm, which Emscripten's
/// runtime calls. R takes its C stack's bounds from getrlimit() and
/// __libc_stack_end (src/unix/system.c), which Emscripten has neither of,
/// so R_CStackLimit would stay -1 and R would never check its stack: a deep
/// recursion runs past the stack into other memory (feat-wasm W-F21).
/// Emscripten knows the bounds; R gets them after Rf_initialize_R set its
/// own.
export fn __main_argc_argv(argc: c_int, argv: [*]?[*:0]u8) c_int {
    R_running_as_main_program = 1;
    _ = Rf_initialize_R(argc, argv);
    const base = emscripten_stack_get_base();
    R_CStackStart = base;
    R_CStackLimit = base - emscripten_stack_get_end();
    R_CStackDir = 1; // the stack grows down
    Rf_mainloop(); // does not return
    return 0;
}

/// Emscripten's libc has no sigsuspend. R calls it only in the timeout
/// wait for a child process (src/unix/sys-unix.c), which a wasm R never
/// starts. webR and emscripten-forge patch the same stub into R.
export fn sigsuspend(mask: ?*const anyopaque) c_int {
    _ = mask;
    __errno_location().* = @backingInt(std.c.E.INVAL);
    return -1;
}

/// zig 0.17.1's clang (22) lowers C++ catch blocks for wasm to calls of
/// _Unwind_CallPersonality; Emscripten 6.0.8's libunwind (LLVM 24) names
/// the same function __gxx_wasm_personality_v0 (S11-F3). Packages'
/// C++ compiled by zig and linked as side modules find it here.
export fn _Unwind_CallPersonality(exception: ?*anyopaque) c_int {
    return __gxx_wasm_personality_v0(exception);
}
