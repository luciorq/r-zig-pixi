# runtime-capabilities: one R, capabilities on demand

Answer to [HANDOFF.md](HANDOFF.md). Started 2026-12-17 on wave 19's code
(`f9a37de`; PR #86 merged the same day as `292dd90`, no file differs).
Tags: V verified (a run or a file says so), I inferred. build.zig, the
recipe and the workflows are unchanged; the prototype is in
[prototypes/](prototypes/), and how each experiment was run, with what
failed, in [NOTES.md](NOTES.md).

## The answer

It works: one R per platform, built with everything, and optional parts
that are files R finds when they are there. The prototype passes
`make check` and the contract test on all six platforms. Run-time
`capabilities()` and the graphics add-on also work in WebAssembly.

- **The base** has ICU, libdeflate, the translation code, readline (unix)
  and libomp. Against today's minimal that is 2.0 MB more to download on
  linux-64.
- **Add-ons**: graphics (the cairo module and its fonts), translations,
  Tcl/Tk. BLAS is one already.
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

★ is the recommendation.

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

**RC-D6. Names**
- **(a) ★ `r-zig` is the base, with `r-zig-graphics`,
  `r-zig-translations` and `r-zig-tcltk`.** `r-zig-slim` stays as a package
  with no files that brings base and graphics, so nothing breaks for its
  users. `r-zig` is free on universe.
- (b) `r-zig-slim` stays the base's name. No rename, but a new install of
  it has no `png()` on unix.
- (c) `r-zig-base` is the base and `r-zig` brings everything.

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

## Implementation outline (for the main session)

One pull request, one commit per topic, from `main`:

1. **libomp**: take flang-pixi's new `llvm-openmp` (below) and relock.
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

## Requests to other sessions

**flang-pixi**, for the next `llvm-openmp` build (RC-F10, RC-F11):
1. osx-64 and osx-arm64: export no C++ symbol,
   `-Wl,-unexported_symbol,__Z*` in `OMP_LDFLAGS`.
2. All six: no process-wide registration, `prototypes/libomp-private.patch`
   without its `#ifdef`. With it the copies stop refusing each other, so
   (1) has to come with it on macOS.

**libs-zig-pixi**: nothing. zig-libjpeg, zig-libtiff, zig-libwebp,
zig-readline and zig-ncurses are on universe for all six platforms, and
macOS takes libintl from R's own source (RC-F15).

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

## Where the evidence is

`prototypes/` has the patches (`build.diff`, 0028, `libomp-private.patch`)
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
  name changed, which has the same effect. flang-pixi's first Windows
  build from the patch must pass `tests/two-openmp-windows.R` before R
  takes it.
- Two OpenMP runtimes in one process on osx-64, linux-aarch64 and
  win-arm64; the private libomp itself ran there in all the tests above.
- Upstream zig on the other five platforms.
