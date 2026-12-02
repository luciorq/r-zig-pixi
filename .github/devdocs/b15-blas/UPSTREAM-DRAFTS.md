# b15-blas OB-12: three upstream drafts (the user posts; U4 a)

Facts read 2026-11-29 and re-read 2026-11-30 with `gh api`, unchanged
(PLAN.md, findings F16 and F17, and the TEST stage's OB-12 row):
OpenBLAS's latest release is v0.3.34 (2026-07-16); PR #6014 merged
2026-09-06 (d3d4c6cd) and #6027 merged 2026-09-13 (e5a25b7a), both on
develop (head 93a2969ea6, 2026-11-27); milestone 0.3.35 has 3 open and
224 closed issues and no due date. conda-forge's newest win-64
libopenblas is still 0.3.34 `pthreads_h952cde7_2` (2026-09-11);
openblas-feedstock#196 is open, 3 comments, the last 2026-09-06.

Nothing below names the project's private hosts. Each draft is ready to
paste; edit freely.

---

## 1. Comment on conda-forge/openblas-feedstock#196

Where: https://github.com/conda-forge/openblas-feedstock/issues/196

> Thanks for tracking this down upstream. The two fixes are merged on
> OpenBLAS's develop branch:
>
> - OpenMathLib/OpenBLAS#6014 (d3d4c6cd27689dd3861967537526ca19cba4d09d),
>   "Avoid applying the L3-based GEMM block resizing for Zen5+ to older
>   fallback kernels": the Zen 4/5 block in `kernel/setparam-ref.c` goes
>   under `#ifndef NO_AVX512`, which this feedstock's Windows build sets;
> - OpenMathLib/OpenBLAS#6027 (e5a25b7afa4f9d40916039ba34b753c6b70039a0),
>   "Increase blocksize for AMD server in DYNAMIC_ARCH only if CORETYPE
>   matches AVX512" (the same block on builds without NO_AVX512, and the
>   last-bit differences of #6021 on linux).
>
> 0.3.35 has no date yet (its milestone has 3 open issues). Would a build
> 3 of 0.3.34 with these two commits as patches be acceptable? Both are
> small and touch only `kernel/setparam-ref.c`.
>
> For the record, how it shows downstream: R built against win-64
> `libopenblas 0.3.34 pthreads_h952cde7_2` crashes (0xC0000005) in
> `ar.ols()`'s `crossprod()`, any dsyrk/dgemm with an inner dimension
> over 128, on GitHub's windows-latest runners with an AMD EPYC 9V45
> (Zen 5, AVX-512 exposed); Intel runners and 0.3.33 pass. A
> disassembly check that needs no AMD machine: in the DLL of a fixed
> build, `objdump -d openblas.dll | grep -c 'cmp    $0x68747541'`
> (AuthenticAMD) prints 0; `pthreads_h952cde7_2` gives 11, one per
> x86_64 core table, and 0.3.33 gives 0. We pin win-64 to 0.3.33
> meanwhile.

---

## 2. Issue on OpenMathLib/OpenBLAS: `readenv_atoi` is inverted on Windows

Where: https://github.com/OpenMathLib/OpenBLAS/issues/new

Title: `Windows: readenv_atoi() returns 0 when the variable is set (OPENBLAS_L2_SIZE ignored)`

> On Windows, `common.h` defines (develop at 93a2969ea6, line 544)
>
> ```c
> #define readenv(p, n) GetEnvironmentVariable((LPCTSTR)(n), (LPTSTR)(p), sizeof(p))
> ```
>
> `GetEnvironmentVariable` returns the length of the value, nonzero when
> the variable is set, and 0 when it is not. The non-Windows `readenv`
> returns the value pointer, so `readenv(p, env)` is "true when set" on
> both. But the Windows `readenv_atoi` (lines 820-823) reads
>
> ```c
> static __inline int readenv_atoi(char *env) {
>   env_var_t p;
>   return readenv(p,env) ? 0 : atoi(p);
> }
> ```
>
> so on Windows it returns 0 when the variable is set and `atoi()` of an
> uninitialised buffer when it is not. Suggested fix:
>
> ```c
>   return readenv(p,env) ? atoi(p) : 0;
> ```
>
> Callers I found: `kernel/setparam-ref.c` (`OPENBLAS_L2_SIZE`),
> `driver/others/init.c`, and the `PRINT_DEBUG_*` macros (`GOTO_DEBUG`).
> `openblas_read_env()` itself uses `if (readenv(p, ...)) ret = atoi(p);`
> and works (OPENBLAS_VERBOSE, OPENBLAS_NUM_THREADS, OPENBLAS_CORETYPE).
>
> Seen in conda-forge's win-64 0.3.34 `openblas.dll`: the
> `GetEnvironmentVariableA("OPENBLAS_L2_SIZE", buf, 0x104)` result is
> tested and a nonzero result (set) takes the cpuid path, a zero result
> (unset) calls `atoi(buf)`. So the `OPENBLAS_L2_SIZE=2048` workaround
> from #6021 does nothing on Windows.

---

## 3. Issue on ziglang/zig (Codeberg): Mach-O re-exports

Where: https://codeberg.org/ziglang/zig/issues/new

Title: `Mach-O: no way to emit LC_REEXPORT_DYLIB, and a re-exported @rpath dylib resolves relative to the cwd`

> Zig 0.17.1. Use case: a forwarding library, the way R's
> `libRblas.dylib` can stand for an external BLAS. The forwarder has no
> code of its own; it should re-export `libopenblas.0.dylib`
> (`-reexport-lopenblas` in ld64) so that a package linked against
> `-lRblas` binds `ddot_` two-level to `libRblas.dylib` and dyld follows
> the re-export.
>
> 1. **Nothing asks the linker for a re-export.** `src/link.zig` has
>    `Query.reexport` (line 1982) and `src/link/MachO.zig` writes
>    `LC_REEXPORT_DYLIB` for such an input (lines 2831-2832) and leaves
>    `MH_NO_REEXPORTED_DYLIBS` unset only then (2888-2892). But
>    `src/main.zig` never sets `reexport` (no `-reexport-l`,
>    `-reexport_library` or `-reexport_framework`), so `zig cc` reports
>    "unsupported linker arg" for them, and `std.Build.Module`'s
>    `linkSystemLibrary` options have no such field either.
> 2. **A re-exported dylib named by @rpath resolves against the cwd.**
>    When linking against a dylib that re-exports another one,
>    `MachO.zig` (lines 1029-1118) looks the dependency up by basename in
>    the -L dirs, then through the umbrella's LC_RPATHs with
>    `@loader_path/` stripped and the rest joined to the current
>    directory (1083-1092; a bare `@loader_path` entry is not stripped),
>    then as a path, else "unable to resolve dependency". ld64 resolves
>    `@loader_path` against the umbrella's own directory. With the
>    forwarder in `R_HOME/lib` (rpaths `@loader_path`,
>    `@loader_path/../..`) and the target two directories up, every link
>    against the forwarder fails unless the target is also on a -L path.
>
> Expected: (1) a `-reexport-l<name>` / `-reexport_library <path>`
> option in `zig cc`/`zig build-lib` and a `.reexport = true` option in
> `linkSystemLibrary`; (2) `@loader_path` in a re-exporting dylib's
> rpaths resolved against that dylib's directory.
>
> Note: conda-forge's zig ships a `zig ld64.lld` (LLD 22, from its
> feedstock's patches) that accepts `-reexport-l`, but upstream zig has
> no such entry point.

---

Option U4 (b), not taken: a feedstock PR adding the two commits as
patches 0004/0005 and build number 3. The diffs are the two PRs' patches
to `kernel/setparam-ref.c` (`gh api repos/OpenMathLib/OpenBLAS/pulls/6014/files`
and `.../6027/files`), 6 and 5 changed lines.
