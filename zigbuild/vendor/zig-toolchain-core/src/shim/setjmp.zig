//! setjmp link shim for x86_64-windows-gnu (register M-3).
//!
//! conda-forge's zig patches MinGW's setjmp.h (mingw-setjmp-no-crtimp):
//! objects it compiles call `_setjmp`, which its libmingw32 provides
//! together with `__intrinsic_setjmp`. Objects compiled by upstream zig
//! call through `__imp__setjmp`, the CRT import of `__intrinsic_setjmp`.
//! When conda-forge's zig links both kinds, both definitions of
//! `__intrinsic_setjmp` arrive and lld fails ("__intrinsic_setjmp was
//! replaced").
//!
//! This object defines the import slot itself and points it at
//! `__intrinsic_setjmp`, so every caller ends in the one definition the
//! linking zig already uses: upstream zig keeps the CRT import,
//! conda-forge zig keeps libmingw32's. It is not pointed at `_setjmp`:
//! with upstream zig that name is the import thunk, which jumps through
//! `__imp__setjmp`, so the call would loop.
//!
//! Safe in every x86_64-windows-gnu link, with either zig. aarch64 needs
//! nothing: there both zigs' objects call `__imp__setjmpex`.

extern fn __intrinsic_setjmp() callconv(.c) void;

export const __imp__setjmp: *const fn () callconv(.c) void = &__intrinsic_setjmp;
