# runtime-capabilities: one R, capabilities on demand

Answer to [HANDOFF.md](HANDOFF.md). Started 2026-12-17 on wave 19's code
(`f9a37de`; PR #86 merged the same day as `292dd90`, no file differs).
Tags: V verified (a run or a file says so), I inferred. build.zig, the
recipe and the workflows are unchanged; the prototype is in
[prototypes/](prototypes/), and how each experiment was run, with what
failed, in [NOTES.md](NOTES.md).

Implemented on 2026-12-18 (build 19): what changed, the decisions taken
on the way (RC-D12 onward), the findings (RC-I..) and the checks on six
platforms are in [IMPLEMENTATION.md](IMPLEMENTATION.md). The text below
is the plan as it was decided; where the two differ, IMPLEMENTATION.md
is the state.

## The answer

It works: one R per platform, built with everything, and optional parts
that are files R finds when they are there. The prototype passes
`make check` and the contract test on all six platforms. Run-time
`capabilities()` and the graphics add-on also work in WebAssembly.

- **The base** has ICU, libdeflate, the translation code, readline (unix)
  and libomp. Against today's minimal that is 2.0 MB more to download on
  linux-64.
- **Add-ons**: graphics (the cairo module and its fonts), translations,
  Tcl/Tk, and OpenBLAS (RC-F24: today it needs a variable; the prototype
  makes it a file R finds). They are packages of files: `pixi add`
  one beside the base and `capabilities()` changes in the R session that
  is already running; no second build of R (RC-F23).
- **OpenMP needs no dispatcher and no change to R.** Our libomp is built
  so that it does not meet another copy. That fixes the torch crash on
  macOS, and the same abort beside MKL on Linux and Windows, which nobody
  had reported.
- slim, full and minimal go away: 19 config directories become 7, and 23
  build jobs of a full CI run become 11.

| download, zstd -19, MB | linux-64 | linux-aarch64 | osx-arm64 | win-64 | win-arm64 |
|---|---|---|---|---|---|
| **base** (without libomp) | 33.30 | 33.17 | 32.54 | 33.91 | 33.38 |
| libomp | 0.31 | 0.3 | 0.34 | 0.27 | 0.20 |
| graphics: module | 2.67 | 2.39 | 3.74 | 1.99 | 1.78 |
| graphics: fonts | 1.60 | 1.60 | 1.61 | 1.60 | 1.61 |
| translations | 1.48 | 1.49 | 1.50 | 1.49 | 1.51 |
| Tcl/Tk | 3.04 | 3.09 | 2.09 | 2.6 | 2.4 |
| today's slim / minimal / full | 38.46 / 31.72 / 44.26 | | | | |

Trees packed as one tar. libomp on linux-aarch64 is inferred from
linux-64's stripped file. Tcl/Tk on Windows is by difference, and Windows
leaves out `Library/zig-libs`. osx-64 was built but not measured. Base,
libomp and graphics together make 37.9 MB on linux-64, less than today's
slim, with JPEG and TIFF added and the translation files slim cannot use
(RC-F4) gone.

## Decisions for the user

★ is the recommendation. **Answered 2026-12-17: the user chose the
recommended option, (a), in RC-D4 to RC-D10** ("All recommended"). The
options stay here for the record; "Decisions taken" has the rows.

**RC-D4. What the base always has**
- **(a) ★ ICU, libdeflate, the translation code, readline and libomp.**
  Graphics, translations and Tcl/Tk are add-ons.
- (b) As (a), with graphics in the base too: 4.3 MB more for everyone.
- (c) Keep slim, full and minimal.

**RC-D5. OpenMP**
- **(a) ★ The private libomp, in the base; R itself stays as it is.** Two
  thread pools when torch is there too (RC-F11).
- (b) As (a), and R itself no longer uses libomp. `dist()` gets 18%
  faster at the default, but R can never run it on several threads, it
  takes a patch, and packages stop finding libomp (RC-F20).
- (c) A dispatcher onto the runtime that is already in the process. Does
  not work beside scikit-learn (RC-F12).

**RC-D6. Names.** In every option the add-ons are `r-zig-graphics`,
`r-zig-translations` and `r-zig-tcltk`, and `r-zig-slim` stays as a
package with no files that brings base and graphics, so nothing breaks for
its users.
- **(a) ★ `r-zig-base` is the base, and `r-zig` is a package with no files
  that brings the base and every add-on.** `pixi add r-zig` gives the R
  people expect, with `png()`; the small one is asked for by name. Both
  names are free on universe.
- (b) `r-zig` is the base. Shorter, but a first install has no `png()` on
  unix.
- (c) `r-zig-slim` stays the base's name. No rename, but a new install of
  it has no `png()` on unix.

The recommendation was (b) until 2026-12-17. It moved because the user
named the base "r-zig-base or r-zig-minimal" that day, and because a
first install that cannot plot to a PNG file would surprise people.

**RC-D7. readline's licence.** GNU readline is GPL-3, so a base with it
inside is GPL-3 only; R alone is GPL-2 or GPL-3. Today's full has the same
tie through a shared library.
- **(a) ★ GNU readline in the base**, the licence field changed to match.
- (b) libedit (BSD) instead: not tried, and libs-zig-pixi has no package.
- (c) No line editing in the base, as slim today.

**RC-D8. Python wheels**
- **(a) ★ One wheel on every system: base and graphics together.** macOS
  and Windows gain plots, ICU and OpenMP, for about 6 MB more (the
  linux-64 trees' difference).
- (b) The base alone, and graphics as a second wheel. Linux users who
  have `png()` today lose it until they install that.

**RC-D9. Windows' png, jpeg and tiff.** On Windows these three devices
are code in `grDevices.dll`, so they are in the base there, and the
graphics add-on brings only the cairo devices (`svg()`, `cairo_pdf()`,
`type = "cairo"`) and the fonts (RC-F5, RC-F9). Without the fonts they
draw with the system's font (RC-F18).
- **(a) ★ Accept the difference.** `capabilities()` tells the truth on
  each system, and a Windows base can plot to a file.
- (b) The base on Windows depends on the fonts package (1.6 MB), so its
  plots look the same with and without the add-on.
- (c) Move the three devices out of `grDevices.dll` into a module. A
  larger patch to R, not tried.

**RC-D10. The JPEG library.** The prototype uses zig-libjpeg (IJG's
library), which exists for all six platforms. full used libjpeg-turbo,
which writes a 3000 x 3000 plot in 0.07 s instead of 0.36 s (RC-F18).
- **(a) ★ zig-libjpeg now**; ask libs-zig-pixi for libjpeg-turbo only if
  somebody misses the speed.
- (b) Ask libs-zig-pixi for a zig libjpeg-turbo first, and take JPEG into
  the add-on when it exists.

**RC-D12. How R takes OpenBLAS** (open). Today: install conda-forge's
libopenblas and set `R_ZIG_BLAS=openblas`.
- **(a) ★ `r-zig-openblas` puts the OpenBLAS library beside libRblas, and
  the dispatcher uses it when `R_ZIG_BLAS` is not set** (RC-F24). The
  variable stays as the override: `r` for R's own BLAS, `accelerate`, a
  path. `r-zig` does not bring this add-on, because another BLAS changes
  results in the last bits and starts threads.
- (b) Only the variable, as today; `r-zig-openblas` would set it through
  conda's activation. Does nothing for an env that is not activated, an
  archive or a wheel.
- (c) A text file in `R_HOME/etc` that names the provider. Needs file
  reading in the dispatcher on each OS, and one more thing to explain.

**RC-D13. Which OpenBLAS is in the add-on** (open)
- **(a) ★ libs-zig-pixi's zig-openblas, when it is built**: one library
  that needs no other file, on all six platforms. Until then nothing
  changes for users (`pixi add libopenblas` and the variable).
- (b) conda-forge's now, zig-openblas later. No win-arm64, win-64 held at
  0.3.33, and on linux it needs libgfortran, libquadmath and libgcc_s
  beside it.

## Implementation outline (for the main session)

One pull request, one commit per topic, from `main`:

1. **libomp**: take flang-pixi's new `llvm-openmp` (below) and relock.
   R must be built with it: win-arm64's conda package, every archive and
   every wheel hold a copy of libomp made at build time (RC-F21).
2. **R patch**: 0028, with a contract test that removes each add-on's file
   and checks that the answer flips. The error text names the package from
   RC-D6. On Windows `png(type = "cairo")` still says "unable to load
   winCairo.dll: was it built?" and needs the same text.
   `capabilities("tcltk")` becomes FALSE where the tcltk package is not
   installed, so the base's tests change in the same commit:
   `recipe/recipe.yaml:930` and `recipe/test-win.R:38` ask for TRUE, and
   the comments at `recipe.yaml:885` and `:1386` say TRUE either way.
3. **build.zig**: one feature set per target, from what the target can do,
   in place of `Variant`; one config directory per target. From
   `build.diff`: the static image and readline link lines, the existing
   setjmp shim when grDevices.dll is linked (x86_64), and R's own
   `src/extra/intl` in libR on macOS. The records and `verify-tree.sh`
   then stop looking for the env's `libintl.h`, and `verify-tree.sh`
   expects readline's archives in libR.
4. **Recipe**: the outputs of RC-D6. The fonts' dependency moves to
   graphics. The same two base tests also ask for no JPEG, TIFF and
   translations, which the base and graphics now have. On Windows the C
   runtime files that Tcl needs (`api-ms-win-*`,
   `VCRUNTIME140.dll`, `zlib1.dll`) go with Tcl/Tk.
5. **Archives and wheels**: the base archive plus one per add-on,
   unpacked into the same directory as the compilers archive is today.
   `make-wheel.py` loses `WHEEL_VARIANT`.
6. **CI**: the six default and five openblas legs stay. New test: R beside
   torch on macOS and beside MKL on Linux, both load orders. It must check
   which libomp file the process has (RC-F20).
7. **wasm (stage 11)**: the same feature table, so no variant of its own.
8. **OpenBLAS** (after RC-D12 and RC-D13): `blas-addon.diff` in the
   dispatcher, with its unit test. Still to write: the `openblas` keyword
   looks at the add-on's file first (in the prototype it found the
   system's library instead), and the Windows ARM64 refusal goes when
   zig-openblas works there. A new output `r-zig-openblas` copies
   zig-openblas's shared library beside libRblas (`R_HOME/lib`,
   `R_HOME\bin\x64`), one build per thread variant; the same file as an
   archive add-on. CI's five openblas legs then install the add-on in
   place of setting the variable. `sessionInfo()` and
   `extSoftVersion()["BLAS"]` already name the file that serves.

## Requests to other sessions

**flang-pixi**, for the next `llvm-openmp` build (RC-F10, RC-F11):
1. osx-64 and osx-arm64: export no C++ symbol,
   `-Wl,-unexported_symbol,__Z*` in `OMP_LDFLAGS`.
2. All six: no process-wide registration, `prototypes/libomp-private.patch`
   without its `#ifdef`. With it the copies stop refusing each other, so
   (1) has to come with it on macOS.

State, 2026-12-17: the user sent the request and flang-pixi accepted it
(its decisions 41a and 42a, branch `feat/omp-coexist`). The patch goes in
without the `#ifdef`, as `0002-openmp-no-duplicate-runtime-registration.patch`.

| | |
|---|---|
| Builds to pin, once published | llvm-openmp 23.1.5 `zig_*_6` and flang-rt-zig 23.1.5 `zig_*_6`; lld-zig 3 and flang-zig 5 stay |
| Its new build checks | macOS: no `__Z*` export and no weak external symbol in libomp.dylib; Linux: libomp.so imports neither `shm_open` nor `shm_unlink` |
| Stays for now | `run_constraints: intel-openmp <0.0a0` |
| Published until then | the `_5` set |

flang-pixi publishes after two things: its linux-64 CI build matches an
omega build byte for byte, and **this session's Windows test passes on its
CI's win-64 `libomp.dll`** (artifact `channel-win-64`; it sends the run
id). The test is ready (RC-F21):

```bash
# in the VM's Git bash, with the artifact unpacked as a channel directory
bash two-openmp-windows.sh /d/t6 'zig_*_6' /d/channel
```

Expected on each line: `RESULT ok` and two runtime files. win-arm64 can be
tested the same way, beside conda-forge's libomp.

**libs-zig-pixi**: nothing to build for the base and the graphics
add-on. For
OpenBLAS (RC-D12, RC-D13), answers to its draft CONTRACT entry for
zig-openblas, to send after the user's decision:
1. The shared library as drafted is right: one file that needs no other,
   uniquely named `libopenblas_zig.*`. R's add-on copies it beside
   libRblas when the add-on is built.
2. "Where the dispatcher finds it" changes: R uses it without a variable
   when `r-zig-openblas` is installed, from R's own directory.
   zig-openblas alone in an env does not switch R's BLAS, so a package
   that links `libopenblas.a` can have it installed.
3. The OpenMP variant must link flang-pixi's llvm-openmp `zig_*_6` or
   later, the libomp that can live beside another runtime (RC-F11).

zig-libjpeg, zig-libtiff, zig-libwebp, zig-readline and zig-ncurses are
on universe for all six platforms, and macOS takes libintl from R's own
source (RC-F15).

## What is a patch to R, and what is packaging

| | |
|---|---|
| Patch to R | 0028 (`capabilities()` and the device errors) |
| Patch to LLVM | libomp without registration |
| Build and packaging only | JPEG, TIFF, readline, translations, ICU, names |

CRAN goes part of the way: its macOS R is compiled without OpenMP and,
since R 4.3.0, ships a `libomp.dylib` for packages to share
([r-sig-mac, April 2025](https://stat.ethz.ch/pipermail/r-sig-mac/2025-April/015187.html),
[mac.r-project.org/openmp](https://mac.r-project.org/openmp/)). Whether to
offer anything upstream is the user's decision.

## Decisions taken

| id | question | options | chosen | who, date |
|---|---|---|---|---|
| RC-D1 | the plan | the nine steps of the plan | start | user, 2026-12-17 |
| RC-D2 | how much the always-on parts may add to the base download | **(a) up to 2 MB in total**; (b) up to 5 MB; (c) report only | (a); measured 2.01 MB on linux-64, 10 kB over | session default, 2026-12-17 |
| RC-D3 | must threaded data.table work beside torch in one macOS process | **(a) yes**; (b) no | (a); it does, with RC-F11 | session default, 2026-12-17 |
| RC-D4 | what the base always has | (a) ICU, libdeflate, translation code, readline, libomp; (b) graphics too; (c) keep the variants | (a) | user, 2026-12-17 |
| RC-D5 | OpenMP | (a) private libomp, R unchanged; (b) R without libomp; (c) a dispatcher | (a); flang-pixi builds it as `zig_*_6` | user, 2026-12-17 |
| RC-D6 | names | (a) `r-zig-base`, and `r-zig` brings everything; (b) `r-zig` is the base; (c) `r-zig-slim` stays the base | (a) | user, 2026-12-17 |
| RC-D7 | readline's licence | (a) GNU readline, base GPL-3 only; (b) libedit; (c) none | (a) | user, 2026-12-17 |
| RC-D8 | wheels | (a) one wheel, base and graphics; (b) graphics as a second wheel | (a) | user, 2026-12-17 |
| RC-D9 | Windows' png, jpeg and tiff in the base | (a) accept; (b) fonts with the Windows base; (c) a module | (a) | user, 2026-12-17 |
| RC-D10 | the JPEG library | (a) zig-libjpeg now; (b) libjpeg-turbo first | (a) | user, 2026-12-17 |
| RC-D11 | what `capabilities("NLS")` answers without the translations add-on | **(a) TRUE**, as compiled; (b) FALSE until the add-on is there | (a): the translation code works, and packages' own catalogs are used without the add-on (RC-F22) | session default, 2026-12-17 |

## Hypotheses

| id | result |
|---|---|
| RC-H1 graphics as an add-on | passes, with patch 0028 for the error (RC-F3, RC-F9) |
| RC-H2 JPEG and TIFF cost only the add-on | passes on unix; on Windows they are in grDevices.dll, so in the base (RC-F5) |
| RC-H3 translation code always on, catalogs an add-on | passes (RC-F14, RC-F15) |
| RC-H4 readline always on | passes (RC-F16) |
| RC-H5 ICU | always on: with libdeflate 1.1 MB, so no dispatcher (RC-F17) |
| RC-H6 OpenMP at run time | passes with a design the handoff did not have (RC-F10 to F13, F20) |
| RC-H7 `capabilities()` from what is installed | passes on all six platforms and wasm (RC-F9) |
| RC-H8 one base serves the wheels | passes on osx-arm64, torch and scikit-learn (RC-F11) |
| RC-H9 the same on wasm | passes (RC-F19) |

## Findings

### RC-F1: R's own OpenMP does nothing by default (V)

R 4.6.2 has four OpenMP pragmas: two `omp simd` (`main/array.c:693`,
`:719`) and two `omp parallel for` (`main/array.c:1945`, colSums and its
family; `stats/src/distance.c:253`, `dist()`). Both parallel loops take
their thread count from `R_num_math_threads`, which starts at 1
(`include/Defn.h:1732`) and cannot pass `R_max_num_math_threads`, also 1
(`:1733`; `main/eval.c:9365-9381`). Only `.Internal()` calls change them.

In the published build 17, two files link libomp on linux-64, win-64 and
osx-arm64: libR (R.dll) and stats. On linux-64 each imports five names:
`__kmpc_fork_call`, `__kmpc_for_static_init_*`, `__kmpc_for_static_fini`,
`__kmpc_global_thread_num`, `__kmpc_push_num_threads`.

`dist()` skips the OpenMP region at one thread. The colSums family does
not: it calls `__kmpc_fork_call` with one thread, so libomp initializes
in any process that calls `colSums()`.

### RC-F2: `capabilities()` is compile-time on unix, cairo included (V)

HANDOFF's E6 says cairo is answered by loading the module. On unix it is
`#ifdef HAVE_WORKING_CAIRO`, so TRUE whatever is installed; only Windows
looks for the file (`stat()` of winCairo.dll) (`main/platform.c:2620-2645`).
RC-H1 needs RC-H7's patch first.

### RC-F3: without cairo.so, png() warns and opens no device (V)

On linux-64 slim with `cairo.so` deleted, `capabilities()` still says
cairo and png are there. png, jpeg, tiff, svg, cairo_pdf and cairo_ps
only warn ("failed to load cairo DLL") and open no device, so the plot
goes to `Rplots.pdf`. pdf and postscript work. An add-on needs an error
there (RC-F9).

### RC-F4: slim ships translations it cannot use (V)

Build 17 has 484 `.mo` files, 9.3 MB, in `library/translations` on every
platform, with `ENABLE_NLS` off: 1.5 MB of each download (zstd -19).

### RC-F5: where the graphics code is differs on Windows (V)

png, jpeg and tiff for Windows' own devices compile into `grDevices.dll`
(patch 0015 stubs what a variant lacks), not into winCairo.dll. On unix
all three are in cairo.so.

### RC-F6: sizes in build 17 (V)

Bytes of the installed file; R_HOME is the sum of its files. Windows'
build 17 still linked conda-forge's shared libraries (one R came to
Windows in wave 18). In the prototype R.dll is 9,253,376 bytes, internet
7,004,672, winCairo.dll 5,219,840 and grDevices.dll 2,562,048.

| platform | R_HOME | libR | internet | cairo | cairo, zstd -19 |
|---|---|---|---|---|---|
| linux-64 | 80,290,652 | 10,478,488 | 8,660,144 | 4,996,984 | 1,875,653 |
| linux-aarch64 | 75,985,565 | 10,035,928 | 7,983,800 | 4,683,840 | 1,709,961 |
| osx-64 | 83,805,709 | 10,554,439 | 9,116,201 | 8,289,030 | 3,219,759 |
| osx-arm64 | 82,333,692 | 10,544,936 | 9,116,264 | 8,549,472 | 3,052,197 |
| win-64 | 85,132,422 | 3,410,944 | 133,632 | 1,162,240 | 483,351 |
| win-arm64 | 76,394,533 | 3,065,344 | 71,168 | 977,408 | 418,476 |

### RC-F7: HANDOFF's E4 and E9 describe builds before one R (V on linux-64)

libR and cairo.so need no shared library of ours but libRblas and libomp
(libR) and libR (cairo.so); ICU, png and the cairo stack are static.
internet.so needs no shared ICU either.

### RC-F8: R without libomp costs nothing at R's defaults (V, linux-64; not chosen, RC-F20)

Design A: R's own C gets `-fopenmp-simd`, nothing in R links libomp, and
a patch (0027, no longer in `prototypes/`) keeps the two simd loops. Best
of 9 runs (dist: of 5), seconds, omega, 8 cores:

| | today, 1 thread (default) | A, 1 thread | today, 8 threads | A, 8 threads |
|---|---|---|---|---|
| colSums, 1e4 x 4000 | 0.032 | 0.032 | 0.007 | 0.032 |
| colMeans, na.rm | 0.082 | 0.082 | 0.011 | 0.082 |
| dist, 3000 x 200 | 1.76 | 1.45 | 0.43 | 1.45 |
| %*%, default.simd, 1500^2 | 1.11 | 1.12 | same | same |

Only `.Internal(setNumMathThreads())` reaches the 8-thread columns
(RC-F1). `make check` passes: 68 comparisons OK, as the baseline.

### RC-F9: `capabilities()` from what is installed (V, six platforms and wasm)

Patch 0028 looks for the cairo module and for tcltk's shared object, and a
cairo device without its module is an error that names the add-on. On the
combined tree: with both files, jpeg, png, tiff, tcltk and cairo are TRUE
and ten device calls (tiff also with lzw, jpeg and zstd) write files.
With both files deleted the five answers are FALSE, the cairo devices
stop with "png() needs R's cairo graphics module, which is not installed
(r-zig-graphics)", and pdf works. linux-aarch64, osx-64 and osx-arm64 do
the same. On Windows cairo and tcltk turn FALSE; png, jpeg and tiff stay
TRUE and work, because they are in grDevices.dll (RC-F5).

### RC-F10: why torch and R crash in one process on macOS (V)

Two separate faults, both from two copies of libomp:

1. **Shared C++ symbols.** Each libomp exports 22 weak C++ template
   symbols, and dyld merges them across the two libraries. R's worker
   thread then runs torch's code on R's data: the crash report shows
   `__kmp_suspend_64` of torch's libomp called from R's, a null pointer.
2. **The registration check.** Each libomp registers itself for the
   process; the second aborts with "OMP: Error #15".

`colSums()` alone is enough to set off the second (RC-F1).

### RC-F11: a private libomp removes both faults (V, osx-arm64 and linux-64)

Design E, new: the same libomp 23.1.5, (1) exporting no C++ symbol
(`-unexported_symbol,__Z*`, macOS) and (2) without the process-wide
registration (one `return` in each of two functions of `kmp_runtime.cpp`).
The C exports do not change.

osx-arm64, torch 2.15.0, scikit-learn 1.10.0 and threaded data.table, six
load orders x two thread settings x five runs. Runs that passed, of 60:

| libomp | today's R | R without libomp (A) |
|---|---|---|
| as shipped | 5 | 10 |
| no C++ symbols | 10 | 20 |
| **no C++ symbols, no registration (E)** | **60** | **60** |

So A alone does not fix it: the fault returns with the first OpenMP
package. E alone does, with R unchanged. With today's R and E also three
runs of `mclapply()` forks and a 150-round alternating soak passed.
Alternating torch and data.table took 0.0285 s against 0.0258 s for the
two alone: the price of two thread pools.

linux-64: PyPI torch brings libgomp, which lives beside libomp. **MKL's
libiomp5 does not**: with today's libomp it aborts with Error #15 (0 of
15 in three of the four orders; 5 of 5 only with libiomp5 loaded
RTLD_GLOBAL first). With E: 40 of 40 over torch, libiomp5 (local and
global) and libgomp, both orders, and 40 of 40 again with a wheel that
`make-wheel.py` made from the final prototype. The final osx-arm64 tree
repeats the macOS result: 60 of 60, forks and soak. Both 60s were run
again with a test that checks `colSums()` and `rowSums()` properly
(NOTES.md): 60 of 60 each.

### RC-F12: a dispatcher onto the host's libomp cannot work everywhere (V)

Design B would send R packages to the runtime already in the process.
scikit-learn's bundled libomp lacks `__kmpc_dispatch_deinit`,
`__kmpc_masked` and `__kmpc_end_masked`, which data.table needs. torch's
has them. Design B is rejected.

### RC-F13: OpenMP in packages (V, linux-64)

356 packages of the test channel have 377 shared objects; 18 link libomp
(collapse, fixest, mgcv, RcppArmadillo, TMB and others). They import 34
names; with data.table, not in that channel, 44.

On **win-64** the same abort (Error #15) comes from MKL's libiomp5md.dll
beside libomp.dll: 0 of 10. With the registry name changed in the DLL
(two bytes, the same effect as no registration) 10 of 10. R's own
`colSums()` and data.table ran in turn with MKL, both load orders.

data.table's own suite passes with the private libomp on linux-64: all
11,129 tests, 8 threads. (A first run had used the env's shipped libomp;
this one checked the process's loaded files.)

### RC-F14: translations as an add-on (V, linux-64)

Without `library/translations` R speaks English, and
`Sys.setLanguage("de")` warns "no natural language support or missing
translations". With the directory back, the next session speaks German. A
session that is already running does not see it, so installing the add-on
needs a restart of R.

### RC-F15: macOS needs no libintl library (V, osx-arm64 and osx-64)

R's source bundles gettext's runtime (`src/extra/intl`), which Windows
uses. Compiled into libR on macOS it costs 20 kB and replaces
libintl.8.dylib and libiconv.2.dylib (1.4 MB). German, French, Japanese
and Portuguese messages work, and packages' own too (data.table in Chinese
and Portuguese, from R and from C; cluster and nlme in German).

With one R, `ENABLE_NLS` is the same for every package build. Today a
macOS package built with full's headers needs names slim does not have (I).

### RC-F16: static readline (V, linux-64 and osx-arm64)

Adds 0.16 MB to the download. `capabilities("cledit")` is TRUE in a
terminal, Ctrl-A, Ctrl-E and Tab completion work, also with `TERM` dumb
and with one that does not exist.

### RC-F17: ICU (V, linux-64)

R calls about ten ICU functions, all for collation, plus the version
query. libR with ICU and libdeflate is 1.1 MB larger to download than
minimal's. A run-time choice would save at most that, for about the work
of the BLAS dispatcher.

### RC-F18: the combined prototype (V)

`build.diff` (42 lines added, 37 removed), patch 0028 and the private
libomp. Each platform built from a clean tree:

| platform | `make check` | contract test | packages from source, in a new library | 15 recommended packages |
|---|---|---|---|---|
| linux-64, conda-forge's zig | passes | passes | pass | pass |
| linux-aarch64 | passes | passes | pass | pass |
| osx-arm64 | passes | passes | pass | pass |
| osx-64 (Rosetta) | passes | passes | pass | pass |
| win-64 | passes | passes | pass | pass |
| win-arm64 | passes | passes | pass | pass |

The two Windows rows used a libomp.dll with a changed registration name,
not one built from the patch ("Not checked").

The packages are data.table (4 threads), RcppArmadillo, jpeg and png. On
linux-64 upstream zig builds it too and `make check` passes (with design
A still in). linux-64's six wheels, made with `make-wheel.py
--any-variant`, pass the repository's wheel test. On linux-64 the other
checks of `build-r.yaml` pass too: verify-tree (also on osx-arm64), smoke,
pkg-parity, verify-recommended, hermetic and verify-package.

On linux-aarch64 and win-arm64 `HoltWinters(co2)` warns about its
optimizer, so `make check` notes a difference. Released build 17 does the
same on linux-aarch64.

With the add-on files deleted, R's own examples and tests of eight base
packages still pass on linux-64.

On win-64 grDevices.dll needs the repository's setjmp shim, because the
static libtiff and libpng are compiled by upstream zig. Without the fonts
Windows' `png()` draws with the system's font, so plots look different.

JPEG gets slower: zig-libjpeg is IJG's library, full's was libjpeg-turbo.
A 1000 x 800 plot takes 10 ms to write instead of 4, 3000 x 3000 pixels
0.36 s instead of 0.07.

### RC-F19: WebAssembly (V, node)

The spike's R with the same two patches: `capabilities()` is FALSE for
png, jpeg, tiff and cairo, and the devices stop with the same error. With
a 3.0 MB `cairo.so` side module (0.87 MB compressed) all four turn TRUE,
and png, jpeg, tiff, svg and cairo_pdf write files, with text. The
libraries were emscripten-forge's. data.table runs with one thread:
packages compiled without `-fopenmp` need no OpenMP stub.

### RC-F20: why R keeps its own link to libomp (V, linux-64)

Design A looked better until the recommended packages were built: mgcv
installed and then did not load, "libomp.so: cannot open shared object
file". rzig gives a package's library no path to libomp, because R has
loaded it already (`zigbuild/tools/rzig/compiler.zig:663`). With design A
that is no longer true, and every package in a user's own library would
need a path of its own. Earlier package tests had passed only because the
test environment's own libomp was found.

RC-F11's table shows that A adds nothing: with the private libomp today's
R passes 60 of 60. So the simpler design is also the safer one.

### RC-F21: the Windows test for flang-pixi's build is ready (V, win-64 and win-arm64)

`tests/two-openmp-windows.sh` installs the published r-zig-slim with a
given llvm-openmp build, builds data.table and a small OpenMP library
(`par.c`) with it, and runs R's `colSums()`, data.table and a second
runtime in turn, five runs per runtime and load order. Each run prints the
files of the OpenMP runtimes the process has. Second runtimes: MKL's
libiomp5md.dll (x64 only), and conda-forge's own libomp.dll loaded as
`libomq.dll`, which needs no MKL and so also runs on ARM64.

Dry run with r-zig-slim build 18 and today's llvm-openmp:

| llvm-openmp | win-64, beside MKL | win-64, beside conda-forge's libomp | win-arm64, beside conda-forge's libomp |
|---|---|---|---|
| `zig_*_5`, as published | 0 of 10, Error #15 | 0 of 10, Error #15 | 0 of 10, Error #15 |
| `zig_*_5`, registration name changed | 10 of 10 | 10 of 10 | 10 of 10 |

On win-64 MKL and conda-forge's libomp agree, so the second can stand in
for MKL on ARM64.

**On win-arm64 R has its own copy of libomp.dll.** Since build 18 the
conda package holds `Library/lib/R/bin/libomp.dll`, copied from the env
when R was built, so that R starts from an env that is not activated
(`build.zig` `condaOmpStep`, W19-OMP b). R loads that copy. A newer
llvm-openmp in the env therefore changes nothing for R: the first ARM run,
which changed only the env's file, still failed 10 of 10. The test now
puts the tested file there too and says so. The archives and the wheels
carry a copy on every platform. So the fix reaches users only through an R
built with the new libomp, not through the dependency pin alone.

Not tried: the script's third argument, a channel directory. It is passed
as flang-pixi's own smoke test passes it (`file:///` and `cygpath -m`).
`RZ_UNIVERSE` (another copy of universe) was tried on win-64.

### RC-F22: packages keep their own translations without the add-on (V, linux-64)

The combined prototype, data.table built from source, `LC_ALL=en_US.UTF-8`
and `LANGUAGE` set to pt_BR, zh_CN and de:

| | R's own messages (C, R, stats) | data.table's messages (R and C) |
|---|---|---|
| with `library/translations` | translated | pt_BR and zh_CN translated; de English (it has no German catalog) |
| without it | English | the same as with it |

`capabilities("NLS")` is TRUE in both. That is the right answer: the
add-on holds only R's own catalogs (484 `.mo` files), and a package's
catalogs are in the package.

### RC-F23: the add-ons as packages, added while R runs (V, linux-64)

The combined prototype's standalone tree, built once and split by file
list into four conda packages (`.conda` sizes), in a local channel:

| package | files | MB |
|---|---|---|
| base | 1428 | 35.06 |
| graphics (cairo.so, the fonts and their configuration) | 15 | 4.65 |
| Tcl/Tk | 445 | 3.32 |
| translations | 487 | 1.74 |

An env with the base alone, and one R session that calls `pixi add` and
`pixi remove` itself:

| step, in the same R session | png, jpeg, tiff, cairo | tcltk | what happens |
|---|---|---|---|
| base alone | FALSE | FALSE | `png()` and `svg()` stop with the error that names the add-on; `pdf()` writes |
| `pixi add` graphics | TRUE | FALSE | `png()`, `jpeg()`, `tiff()` and `svg()` write files |
| `pixi add` Tcl/Tk | TRUE | TRUE | `library(tcltk)` loads (no display on the host, so no Tk) |
| `pixi add` translations | TRUE | TRUE | still English in this session; German in a new one |
| `pixi remove` graphics | FALSE | TRUE | `png()` stops with the same error |

NLS, ICU and libcurl are TRUE throughout. libR.so in the env is the
tree's file, byte for byte: R was compiled once.

These are the standalone tree's files under prototype names, not the
recipe's outputs. The recipe's own split is in "Not checked".

### RC-F24: OpenBLAS as an add-on R finds (V, linux-64)

Today the BLAS provider is chosen only by `R_ZIG_BLAS`; there is no
OpenBLAS package of ours, and libs-zig-pixi's zig-openblas is a draft
contract, not built. `blas-addon.diff` (26 lines of code and a unit test)
changes the dispatcher: while `R_ZIG_BLAS` is not set it loads
`libopenblas_zig.so.0` (`.0.dylib`, `.dll`) from its own directory when
the file is there. The unit tests pass (15, one skipped as before) and
the file compiles for the other five targets.

The package test of RC-F23 again, with a fifth package that holds
conda-forge's libopenblas 0.3.34 (pthreads) under that name, and the
three libraries it needs, as a stand-in. A 2000 x 2000 `crossprod`,
8 threads for OpenBLAS:

| new R session | BLAS that serves | seconds |
|---|---|---|
| base alone | libRblas-ref.so | 4.51 |
| after `pixi add` of the add-on, no variable | libopenblas_zig.so.0 | 0.12 |
| the same, `R_ZIG_BLAS=r` | libRblas-ref.so | 4.52 |
| after `pixi remove` | libRblas-ref.so | 4.10 |

The results are equal to the printed six decimals. The session that ran
`pixi add` kept R's own BLAS: the provider is fixed at the first BLAS
call, so the add-on serves from the next session, as translations do.
`sessionInfo()` and `extSoftVersion()` name the file.

Found on the way: with the add-on installed, `R_ZIG_BLAS=openblas` took
the host's `/usr/lib/x86_64-linux-gnu/libopenblas.so.0`, because the
keyword's search does not know the add-on's file yet (outline, step 8).

The stand-in package is 10.4 MB. Not run on the other five platforms.

## Where the evidence is

`prototypes/` has the patches (`build.diff`, 0028, `libomp-private.patch`,
`blas-addon.diff`)
and, in `tests/`, the programs that put two OpenMP runtimes in one process
(macOS, Linux, Windows) and the one that builds the packages. Logs and
run scripts are outside the repository, in the maintainer's
`temp/r-zig-pixi/runtime-caps/`. To repeat a build: `f9a37de`, apply
`build.diff`, copy 0028 to `zigbuild/patches/R-4.6.2/`, relock, then
`pixi run -e full build`, `check`, `toolchain`, `contract`, `recommended`.

## Not checked


- torch on Windows itself (MKL's runtime was used in its place).
- **A libomp.dll built from the patch.** On win-64 and win-arm64 the tests
  ran with the shipped DLL and two bytes of the registration variable's
  name changed, which has the same effect. flang-pixi's Windows build from
  the patch must pass `tests/two-openmp-windows.sh` before it is published
  (RC-F21); that run is still to come.
- Two OpenMP runtimes in one process on osx-64, linux-aarch64 and
  win-arm64; the private libomp itself ran there in all the tests above.
- Upstream zig on the other five platforms.
- **OpenBLAS as an add-on anywhere but linux-64**, and with
  zig-openblas itself (not built). Which thread variant is the default
  waits for the benchmark that `b18-wheel-blas` decided on.
- **The recipe's own split.** The add-ons were built as packages only
  from the standalone tree on linux-64 (RC-F23); elsewhere each was tried
  by deleting and restoring its files. The outputs of `recipe.yaml`, the
  per-add-on archives and a second wheel were not built. `r-zig-tcltk` is
  such an output today on all six platforms.
- Removing the translations on macOS and Windows (RC-F14 is linux-64).
- readline on linux-aarch64 and osx-64 beyond `make check`; ICU's size on
  the other platforms; osx-64's sizes.
