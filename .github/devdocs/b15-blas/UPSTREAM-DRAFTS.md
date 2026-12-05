# b15-blas: upstream drafts (the user posts; OB-12 U4 a, OB5-R2 U-R2 a)

Drafts 1 to 3 are OB-12's (U4 a, 2026-11-30). Drafts 4 and 5 are
U-R2 a's (2026-12-03), after CI round 2 (PLAN.md, F33 to F38, and the
section "CI round 2: OB-5 withdrawn").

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

---

Facts for drafts 4 and 5, read 2026-12-03 (PLAN.md, F34 to F36):
OpenBLAS's latest release is still v0.3.34 (2026-07-16); develop's head
is 2377500406 (2026-12-03), whose `driver/others/dynamic_arm64.c` still
returns NULL from `get_coretype()` off linux and Android (lines
362-363); a search of OpenBLAS's issues for Windows ARM64 core
detection (2026-12-03) found only #5082, the build-time (getarch) one.
R Bug 19086 is CLOSED FIXED (r90163, r90165); R-devel r91020
(2026-12-02) has the same test block as R 4.6.2.

Unverified points: that the registry value `CP 4000` holds MIDR_EL1
on Windows ARM64 (PLAN.md, "Next wave" rule 5, I), and the name of
Windows' SVE feature constant (not in PLAN.md). Check both before
posting, or leave the "Suggested approach" out. Post draft 5 before
draft 4, and put its link in place of LINK-TO-THE-R-REPORT.

---

## 4. Issue on OpenMathLib/OpenBLAS: DYNAMIC_ARCH never detects the core on Windows ARM64

Where: https://github.com/OpenMathLib/OpenBLAS/issues/new

Title: `DYNAMIC_ARCH on Windows on Arm: get_coretype() returns NULL, so every CPU runs the generic ARMV8 kernels`

> On Windows on Arm a DYNAMIC_ARCH build never detects the CPU. In
> `driver/others/dynamic_arm64.c` (0.3.34, and develop at 2377500406),
> `get_coretype()` returns VORTEX or VORTEXM4 on macOS and reads
> MIDR_EL1 on Linux and Android, and on any other OS returns NULL
> (0.3.34 lines 359-360; develop 362-363):
>
> ```c
> #if (!defined OS_LINUX && !defined OS_ANDROID)
>   return NULL;
> #else
> ```
>
> `gotoblas_dynamic_init()` then prints "Falling back to generic ARMV8
> core" (at OPENBLAS_VERBOSE >= 1) and takes `gotoblas_ARMV8` (0.3.34
> lines 574-578). So unless OPENBLAS_CORETYPE is set, every Windows ARM64
> CPU runs the ARMV8 kernels, while the same DLL carries the NEOVERSEN1,
> NEOVERSEN2, NEOVERSEV1, THUNDERX2T99 and other tables. getarch already
> reads the registry on Windows for the build target (`cpuid_arm64.c`,
> #5082), but the run-time path has no Windows branch.
>
> Seen with conda-forge's win-arm64 `libopenblas 0.3.34
> pthreads_h0d97b43_2` (`openblas_get_config()`: "OpenBLAS 0.3.34
> DYNAMIC_ARCH NO_AFFINITY"), on GitHub's `windows-11-arm` runners
> (Azure Cobalt 100, a Neoverse N2: PROCESSOR_IDENTIFIER
> `ARMv8 (64-bit) Family 8 Model D49 Revision   0`, with three spaces
> before the 0): OPENBLAS_VERBOSE=2 prints "Core: armv8" (on a Windows
> 11 ARM64 VM it
> also prints "Falling back to generic ARMV8 core"). The same CPU under
> Linux (`ubuntu-24.04-arm`, the Linux build of 0.3.34) prints "Core:
> neoversev2".
>
> Suggested approach (not tried):
>
> - MIDR: Windows keeps each processor's ID registers in the registry,
>   under `HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\<n>`;
>   the value `CP 4000` (REG_QWORD) should be MIDR_EL1. With it, the
>   Linux table (implementer, part) applies as it is.
>   PROCESSOR_IDENTIFIER (above) has the part number and the revision,
>   but no implementer code.
> - SVE: `IsProcessorFeaturePresent()` with the SVE feature constant of
>   recent Windows SDKs, in place of `getauxval(AT_HWCAP) & HWCAP_SVE`.
>   Without it, the same NEOVERSEN1 fallback that Linux takes without
>   HWCAP_SVE.
>
> How we noticed: R 4.6.2's `make check` fails one regression test
> (`tests/reg-tests-1e.R`, `nlminb()` with bounds at p=22) with the
> ARMV8 kernels and passes with OPENBLAS_CORETYPE=NEOVERSEN1. That test
> sits at its own evaluation limit and fails with some reference-BLAS
> builds too (reported to R: LINK-TO-THE-R-REPORT), so this is not an
> accuracy report: the point is that a Neoverse N2 runs the generic
> kernels. In the ARMV8 table, `ddot` is `dot.S`; in NEOVERSEN1's and
> NEOVERSEN2's it is `dot.c`.

---

## 5. R bugzilla: the PR#19086 check at p=22 sits at eval.max

Where: https://bugs.r-project.org/, a new report that cites PR#19086
(19086 is CLOSED FIXED), or a comment on
https://bugs.r-project.org/show_bug.cgi?id=19086. Component: as 19086's
(Low-level).

Title: `reg-tests-1e.R: the PR#19086 nlminb() check fails at p=22 when evaluations reach eval.max (200)`

> The test block added for PR#19086 (r90163, tolerance amended in
> r90165) in `tests/reg-tests-1e.R` (R 4.6.2 lines 3328-3349; the same
> in R-devel r91020) asserts
>
> ```r
> optL <- lapply(p.s, function(p) nlminb(rep(0, p), f, lower=-1, upper=3))
> stopifnot(grepl("^relative convergence ", msgs))
> ```
>
> with nlminb()'s defaults (eval.max = 200, iter.max = 150). At p = 22
> the optimizer needs close to 200 function evaluations, so last-bit
> differences in BLAS `ddot` and `dnrm2` (which the PORT code calls
> through `dd7tpr` and `dv2nrm`, `src/library/stats/src/port.c`) or in
> code generation can reach the limit: p=22 then gives "function
> evaluation limit reached without convergence (9)", and `make check`
> stops.
>
> Measured with R 4.6.2 on aarch64, p = 22 (iterations, evaluations):
>
> | R build, machine | BLAS | p = 22 | first check |
> |---|---|---|---|
> | conda-forge r-base 4.6.2, osx-arm64 (Apple M2 Pro) | netlib reference BLAS 3.9.0 (conda-forge) | 140, 200 | fails |
> | the same | OpenBLAS 0.3.34 (conda-forge, built for VORTEX, not DYNAMIC_ARCH) | 144, 196 | passes |
> | the same | OpenBLAS 0.3.34 (release tarball, DYNAMIC_ARCH), OPENBLAS_CORETYPE=ARMV8 | 144, 186 | passes |
> | R built with zig cc and LLVM flang, osx-arm64 (Apple M2 Pro) | R's own BLAS | 140, 182 | passes |
> | the same | OpenBLAS 0.3.34 (release tarball, DYNAMIC_ARCH), OPENBLAS_CORETYPE=ARMV8 | 147, 200 | fails |
> | the same | the same, OPENBLAS_CORETYPE=NEOVERSEN1 | 146, 192 | passes |
> | R built with zig cc and LLVM flang, Windows 11 arm64 (a VM: QEMU with hvf on an Apple M2 Pro) | R's own BLAS | 139, 181 | passes |
> | the same | OpenBLAS 0.3.34 (conda-forge win-arm64, DYNAMIC_ARCH), its generic ARMV8 core (no OPENBLAS_CORETYPE) | 147, 200 | fails |
> | the same | the same, OPENBLAS_CORETYPE=THUNDERX2T99 | 140, 177 | passes |
>
> Every configuration needs 177 to 200 evaluations at p = 22. In the
> failing OpenBLAS runs the second check
> (`abs((obj / (p.s - 1)) - log(0.01)) < 1e-9` and
> `all.equal(parL, truepL, tolerance = 4e-5)`) passes: the optimum is
> reached. With netlib's reference BLAS it fails too, at 200
> evaluations: `|obj/(p-1) - log(0.01)|` is 1.6e-7 (limit 1e-9), and
> `max |par - 1|` is 2.0e-4 (`all.equal()`'s mean relative difference
> not measured).
>
> Suggestion: give the block a larger budget, for example
> `control = list(eval.max = 400, iter.max = 300)` in the `nlminb()`
> call, or keep the defaults and assert only the objective and the
> parameters, printing the messages without asserting them. (Not tried
> here whether a larger budget makes the netlib case pass its second
> check.)
