# b18-wheel-blas: the wheel as the same R, and an OpenBLAS of our own

Planning record, written 2026-12-09, for the work after one R (wave 17:
the zig-* libraries linked statically into R) ships. Nothing here is
implemented. Tags: V verified (a file or a run says so), I inferred
(from documentation or reasoning, not measured here).

## 1. Can the wheel be the same R as the standalone tree and conda?

The `r-zig` wheel wraps the `minimal` variant
(`.github/devdocs/feat-wheel-minimal/PLAN.md`), which drops four parts
of slim. Each was dropped for a reason; one R removes some of them.

| minimal drops | why it was dropped | after one R |
|---|---|---|
| cairo devices (`png()`, `svg()`) | the shared library closure (pango, harfbuzz, fontconfig, freetype, glib, pixman, X11 libraries) | the reason goes: the libraries are static archives inside R, no closure to ship (I) |
| ICU | about 35 MiB of shared libraries | the reason goes: libR links the collation-only data, and libR is 10.3 MB with ICU on linux-64 and macOS (V, one R round 6) |
| libdeflate | one more shared library | the reason goes: a small static archive (I) |
| OpenMP | a second OpenMP runtime in a Python process conflicts with those numpy, scipy and torch load | unchanged: the conflict is about the process, not the size |

So one R leaves OpenMP as the only feature that separates the wheel's R
from slim. Gaps one R does not close:

- **Fortran:** PyPI has no flang; packages with Fortran sources need
  one on PATH (README, the wheel section) (V).
- **Packages' own system libraries** (xml2's libxml2, fs's libuv): the
  conda env gets them from the zig-* packages, a pip install has no
  zig-* env. The just-works lane's on-demand zig-* libraries are the
  planned answer (I).
- **C++ packages on linux with ziglang alone:** today they need R's
  `lib/libstdc++.so.6`, which libR loads (README). One R removes
  libstdc++ from libR (decision C, V), so this may now work or break:
  to test.

### OpenMP: one thread does not make two runtimes safe

- Two copies of LLVM's OpenMP runtime (libomp, or Intel's libiomp5,
  the same code) in one process abort at initialization ("OMP: Error
  #15: Initializing libomp ..., but found ... already initialized").
  Each copy registers itself at its first OpenMP call or parallel
  region, whatever `OMP_NUM_THREADS` says, and a renamed file does not
  avoid it. The only switch, `KMP_DUPLICATE_LIB_OK=TRUE`, is documented
  by libomp as unsafe (I: libomp's documentation and numpy/torch
  issue reports, not measured here).
- GNU libgomp and LLVM's libomp are different runtimes and load side
  by side; the cost is oversubscription, not a crash (I).
- So the risk is macOS, where torch and scikit-learn wheels bundle
  their own libomp; on linux they use libgomp (I).
- A thread count of one only addresses oversubscription, the smaller
  problem.

### The console scripts never share a process with Python

The `r-zig` wheel declares `R` and `Rscript` as console scripts
(scripts/make-wheel.py, `entry_points`), and `python -m r_zig` starts R
too (V). `python/r_zig/__init__.py` (`_exec`):

- linux and macOS: sets R's environment and `os.execve`s
  `R/bin/R` or `R/bin/Rscript`: the Python process becomes R, and
  nothing Python loaded stays in it;
- Windows: starts `R_HOME/bin/R.exe` or `Rscript.exe` as a child and
  waits for it (`os.execve` on Windows returns to the console at once).

`R CMD INSTALL` and the rest go through the same `R` command;
`r_zig.r_home()` and `r_zig.environ()` give Python code the paths and
environment for `subprocess`. So R started from the wheel is its own
process and would use OpenMP as the standalone and conda R do. The risk
is only R embedded in Python (rpy2 through `r_zig.pth`, `ctypes`) next
to another LLVM-family OpenMP runtime.

### Decision WHEEL-1 and the experiment

Goal: the wheel is the same R as the standalone tree and conda (slim,
one R, OpenMP on). After one R ships, prototype and measure before
switching:

1. a wheel from slim with OpenMP on;
2. `Rscript` from the wheel: the wheel test suite;
3. R embedded in Python (rpy2), with numpy, scikit-learn and torch
   imported before R and after R, on linux-64 and osx-arm64, with
   default threads and with `OMP_NUM_THREADS=1`; record aborts (Error
   #15), hangs and wrong results;
4. the same with libR not linking libomp (only packages that use
   OpenMP load it, so it enters the process only with them);
5. C++ packages with ziglang alone on linux;
6. a package that needs a system library (the lane's on-demand path);
7. size against today's minimal wheel.

If it holds, the wheel switches to slim and `minimal` stays for the
smallest R.

## 2. zig-openblas

Today (V, README "BLAS"): libRblas is a dispatcher; `R_ZIG_BLAS` picks
the provider when R runs: R's reference BLAS by default, `openblas`
(conda-forge's libopenblas, the system's, Homebrew's), `accelerate`
(macOS itself), or a path. LAPACK is always R's own Rlapack; R uses
the 76 BLAS names of Rblas.def. conda-forge's OpenBLAS has two gaps
for us: win-64 is pinned to 0.3.33 (0.3.34 crashes on Zen 4 and 5,
`.github/devdocs/b14-openblas/`), and win-arm64 has none (N15-21).

Agreed with libs-zig-pixi (its D241), for wave 18, after one R ships:

- one package for the six subdirs;
- shared by design: R's dispatcher loads it when R runs; a scoped
  exception to libs' static rule (CONTRACT section 2, this package
  only);
- two build-string variants, pthreads and OpenMP; the OpenMP one links
  flang-pixi's libomp (llvm-openmp `zig_*`), the one OpenMP runtime a
  process may have;
- LAPACK: Fortran Reference LAPACK built with flang-zig, not OpenBLAS's
  C translation (C_LAPACK is an f2c copy on LAPACK 3.9.0 that missed
  the 2026 fixes, e.g. dbdsqr, dlasd2 and dgejsv in 0.3.34): libs'
  user, 2026-12-04. R does not use it; other users get a complete,
  current library. The build needs flang-zig and flang-rt.
- Before building, CONTRACT.md fixes the package name, the files
  (names, sonames) and where the dispatcher finds them, and how a
  variant is selected.

Open for the contract (I): with Fortran LAPACK inside, the shared
library needs flang-rt's runtime when it loads, either linked into it
or found beside it; the dispatcher must load it from the conda env,
the standalone tree and the wheel alike.

### Threads: measured, not assumed

pthreads works in every R variant and in a Python process; OpenMP
shares one runtime with R's and a package's OpenMP code, so OpenBLAS
called inside a package's parallel loop runs single-threaded where
pthreads oversubscribes the CPU (I: OpenBLAS's documentation; the
README advises `OPENBLAS_NUM_THREADS=1` for that today). We have not
benchmarked the two. The benchmark, with libs' two variants:

1. dgemm and `crossprod` at a few sizes, 1 thread and all cores;
2. BLAS called from a package's OpenMP loop (oversubscription);
3. `parallel::mclapply` after a fork;
4. the wheel's R in a Python process with numpy loaded (section 1).

Then one variant becomes the default, or each variant goes where it
fits (the OpenMP one with R's OpenMP, the pthreads one where OpenMP is
off).

## Decisions

| id | question | options | chosen | who |
|---|---|---|---|---|
| B17-U-BLAS | an OpenBLAS of our own | a zig-openblas after one R ships; b in wave 17; c keep conda-forge's | a | user, 2026-12-09 |
| B17-U-BLAS-T | its threading | a measure pthreads and OpenMP first; b pthreads only; c OpenMP only | a | user, 2026-12-09 |
| WHEEL-1 | the wheel and OpenMP | a prototype and measure (section 1); b switch to slim with OpenMP without the embedded tests; c keep minimal | a | user, 2026-12-09 |
| WHEEL-1 result | OpenMP in the wheels, after the measurement (V, 2026-12-14: linux-64 rpy2 + torch/scikit-learn 10/10 ok, their OpenMP is libgomp; osx-arm64: py-first segfault 5/5, R-first OMP Error #15 abort, also with OMP_NUM_THREADS=1: torch and scikit-learn bundle LLVM libomps) | 1 linux slim with OpenMP, macOS (and Windows) minimal; 2 OpenMP everywhere + KMP_DUPLICATE_LIB_OK docs; 3 OpenMP off everywhere; 4 preload R's libomp at Python start | 1 | user, 2026-12-14 |
| libs D241 | zig-openblas's form | six subdirs, shared, pthreads and OpenMP variants, Fortran Reference LAPACK (libs' user, 2026-12-04) | as listed | libs-zig-pixi's user, 2026-12-09 |
