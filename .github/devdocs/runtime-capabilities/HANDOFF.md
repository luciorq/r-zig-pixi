# Handoff: one R, capabilities at run time

A brief for a new session that explores one question and returns
evidence and a plan. It is not a plan yet. Written 2026-12-17 by the
feat-wasm lane (session "r-zig - webassembly exploration") after a
discussion with the user. Based on wave 19 (branch `w19-build19`, PR
#86, at `f9a37de`), the code build 19 ships from (W19-REL (a)); once #86
merges, this branch rebases onto `main` with no other change.

## How to start

Open a session in a worktree of this branch (or of `main` once #86 has
merged) and give it this file as
its brief. Suggested session name: "r-zig - runtime capabilities". Its
record is `.github/devdocs/runtime-capabilities/PLAN.md` (create it
beside this file), with findings `RC-F<n>`, hypotheses `RC-H<n>` and
decisions `RC-D<n>`. Read first:

- this file;
- `build.zig`: the variant table (`Variant` at `:93`, `Features` at
  `:99`, `variantFeatures` at `:125`) and `checkVariantConfig` (`:4220`);
- wave 19's tables, where a capability's facts now live:
  `zigbuild/tools/targets.zig` (one record per target, T1),
  `zigbuild/tools/environ.zig` (one table emits R's environment files),
  `zigbuild/toolchain/kit.zig` (the toolchain's programs),
  `zigbuild/config/contract.zig` (every config directory against the
  variant table), and `.github/devdocs/wave19/PLAN.md`;
- `zigbuild/rblas/dispatch.zig`: the BLAS dispatcher, the existing proof
  that a capability can be chosen at run time;
- `pixi.toml`: the header (`# Three build variants`),
  `[feature.full-build]`, `[feature.openblas]`, `[feature.minimal]`;
- `recipe/recipe.yaml`: the outputs `r-zig-slim`, `r-zig-tcltk`,
  `r-zig-recommended`, `r-zig-extras`;
- `.github/devdocs/feat-win-variants/PLAN.md` (one variant table for
  every OS, 2026-11-14), `.github/devdocs/b18-wheel-blas/PLAN.md`
  (WHEEL-1: the OpenMP clash in the wheels), `.github/devdocs/b16-blas/`
  (the dispatcher's design and decisions);
- the feat-wasm review (branch `feat-wasm`, PR #85,
  `.github/devdocs/feat-wasm/PLAN.md`): T6 (processes), T8 (BLAS linked
  in), T10 (abilities limit a variant).

## The question

The user, 2026-12-17:

> The original R project has traditionally always built R with this
> concept of build time capabilities. In our project, [we] started
> mapping out those capabilities into different build packages like
> "slim", "minimal", and "full". There was also the concept of R BLAS
> vs OpenBLAS as built package. I agree with that vision where R is a
> single package and the capabilities come from addons, that could be
> installed when needed. Of course we also have the OpenMP as the
> hardest question to answer. Could a shim be devised for OpenMP like
> it is for OpenBLAS? The OpenBLAS variant already shows that this
> capability can be something resolved at runtime, not necessarily at
> configure / build time. This is a highly experimental proposal and
> deviates from how the R project or CRAN publishes their builds,
> right? But I think there is immense value in standardizing this API
> across the different OSes, architectures, and platforms. That could
> make R itself much more extensible and future proof when it comes to
> being adaptable to novel platforms. [...] I think we need more
> evidence and a proper plan.

So: one R per target, built with every capability the target can have;
each optional capability an add-on that can be installed later; R finds
at run time what is installed and says so in `capabilities()`; the same
mechanism on every OS, CPU and target, wasm included.

## Why now

- The variants were drawn when capabilities differed a lot per platform.
  Since 2026-11-14 one table serves every OS (feat-win-variants).
- BLAS moved from a build flavor to run time in build 16: libRblas is a
  dispatcher, `R_ZIG_BLAS` picks the provider, the reference BLAS is the
  per-name fallback (B16-D35; `-Dblas=openblas` removed).
- The tcltk package is already an add-on (`r-zig-tcltk`, built with
  `-Dtcltk` on top of slim).
- New targets push the same way: the WebAssembly target needs less than
  minimal because of what it cannot do (no threads, no processes, no
  internet module), not because a user chose a smaller R (feat-wasm,
  wave 19 stage 11).
- The macOS and Windows wheels exist as a separate variant mainly because
  of one capability, OpenMP (WHEEL-1).

## What exists today (facts, with sources)

| ID | Fact |
|---|---|
| E1 | Three variants, one table for every OS (`build.zig` `variantFeatures`): **slim** = png, cairo, ICU, libdeflate, OpenMP for packages and inside R; no NLS, tcltk, jpeg, tiff, readline. **full** = slim + NLS, tcltk, jpeg, tiff, readline (unix). **minimal** = slim − png, cairo, ICU, libdeflate, OpenMP. Each has its own vendored config (`zigbuild/config/<plat>-<variant>/`), checked on every build. |
| E2 | Who uses which: universe publishes **only `r-zig-slim`** (six subdirs, builds 15 to 17), plus add-ons (`r-zig-tcltk`, `r-zig-recommended`, `r-zig-extras`, `r-zig-compilers`, `r-zig-build-tools`, `r-zig-toolchain`). full: the standalone archives and CI's build-full legs. minimal: the macOS and Windows wheels and the archives; the linux wheels wrap slim (`scripts/make-wheel.py`, WHEEL-1). `scripts/release-assets.py` packs all three flavors. |
| E3 | Packages barely see the variant: `Rconfig.h` differs between slim and full only in `ENABLE_NLS`, and minimal's equals slim's (`zigbuild/config/linux-x86_64-*`, `osx-arm64-*`, diffed 2026-12-17). Makeconf differs in the OpenMP flags and Tcl/Tk. |
| E4 | Where each capability lives (measured 2026-12-17 on an older linux-64 build, `omega:~/rz/wt/just-works/dist/{slim,full}`, before zig-cairo): **files R loads on demand** — cairo, png, jpeg, tiff (all in `library/grDevices/libs/cairo.so`; full adds libtiff and libjpeg to its NEEDED), tcltk (`library/tcltk`), translations (`.mo` files); **linked into libR** — ICU (libicuuc, libicui18n), OpenMP (libomp), libdeflate, readline (full, unix), NLS (glibc has gettext; macOS needs libintl; Windows R has its own intl). full − slim: 12 MB and 420 files, most of it Tcl/Tk, jpeg/tiff and their libraries. |
| E5 | R's own OpenMP use is small (R 4.6.2 sources): two `#pragma omp simd reduction` in `main/array.c` (`:693`, `:719`), which need no OpenMP runtime with `-fopenmp-simd`; one `#pragma omp parallel for` in `main/array.c:1945` (colSums/rowSums family, `num_threads(R_num_math_threads)`, "nthreads = 1; /* for now */" when unset); one in `stats/src/distance.c:253` (`dist()`). No `omp_*` API calls. The weight of OpenMP is in packages (`SHLIB_OPENMP_CFLAGS`): data.table, many Bioconductor packages. |
| E6 | `capabilities()` (`src/main/platform.c`, `do_capabilities`) answers most entries from compile-time macros: `HAVE_JPEG`, `HAVE_PNG`, `HAVE_TIFF`, `HAVE_TCLTK`, `HAVE_X11`, `HAVE_AQUA`, `ENABLE_NLS`, `HAVE_LIBREADLINE`, `R_PROFILING`. So today the conda base says `capabilities("tcltk")` TRUE whether or not `r-zig-tcltk` is installed (`recipe/recipe.yaml`, the `r-zig-tcltk` output's comment). `cairo` is answered by loading the module. |
| E7 | The OpenMP clash (WHEEL-1, measured 2026-12-14): on osx-arm64, R's libomp and the LLVM libomp that torch and scikit-learn wheels bundle in one Python process: segfault (Python first) 5/5, "OMP Error #15" abort (R first), also with `OMP_NUM_THREADS=1`. On linux-64 the Python side uses libgomp and both coexist (10/10). |
| E8 | The BLAS dispatcher's shape (`zigbuild/rblas/dispatch.zig`, 875 lines, Zig, one source for six targets): every exported name is a typed wrapper that tail-calls a slot; the first call fills every slot once (not in a constructor or DllMain), from the provider `R_ZIG_BLAS` names, else the reference BLAS beside it; `r_zig_blas_provider()` reports the choice to `sessionInfo()` (patch 0019). |
| E9 | ICU reaches even the minimal wheel through libcurl → libpsl → ICU (14 of the wheel's ~49 MiB; pixi.toml `[feature.minimal]`), so dropping ICU from R does not drop it from the product while libcurl is conda-forge's. |

## What we can build ourselves

No dependency is a fixed constraint. The project controls the two
repositories that build its libraries and compilers, so any package a
design needs can be built, rebuilt with other options, split, or made
new, and published on universe:

- **libs-zig-pixi** builds the `zig-*` libraries R and its packages link
  (static libraries cross-built from one target table; its interface is
  its `CONTRACT.md`): for example zig-cairo, zig-pango, zig-libiconv,
  zig-openblas, and whatever ICU, readline, gettext/libintl or libcurl
  build a design asks for (E9: a libcurl without libpsl, so without ICU;
  a static ICU, or ICU's data as a file of its own).
- **flang-pixi** builds the LLVM side: flang-zig, flang-rt-zig, lld-zig,
  `llvm-openmp` (its `zig_*` builds, which r-zig's libomp comes from) and
  the wasm Fortran compilers (`flang-zig-wasm32`, `flang-zig-wasm64`). An
  OpenMP runtime built another way (a stubs build, a runtime without its
  own copy of a symbol, a build for a dispatcher to bind to) is a recipe
  change there, not a workaround here.

So a hypothesis that fails only because a dependency is built the wrong
way is not a dead end: record what the dependency would have to be, and
the plan can ask the owning session for it. Each repository has its own
session; requests go to it through the user, and its files are its own.

## How this relates to upstream R and CRAN

It deviates from how R and CRAN ship: upstream decides capabilities at
configure time and CRAN's binaries are one fixed build per platform.
What the proposal keeps: R's C API and headers; one `Rconfig.h` per
target for packages (E3 shows it is already almost variant-free);
`capabilities()` as the question packages ask. What it changes: the
answer to `capabilities()` becomes a fact about the installed R, found
at run time, and the set of files differs by add-on, not by build. The
session should record, for each capability, whether the change is a
patch to R (and so a candidate for upstream, user decision only: P57,
nothing upstream without the user) or only packaging.

## Hypotheses to test

Each needs an experiment with a pass line before any design decision.
Measure on linux-64 (omega), osx-arm64 (omicron) and win-64 (the
win2025 VM on delta); osx-64, linux-aarch64 and win-arm64 where a
result could differ.

| ID | Hypothesis | Experiment | Pass when |
|---|---|---|---|
| RC-H1 | The graphics devices can be an add-on: R without `cairo.so` degrades cleanly | remove `cairo.so` from a slim tree; `capabilities()`, `png()`, `svg()`, `cairo_pdf()`, `pdf()`, the graphics tests of `make check` | capabilities says FALSE for png/jpeg/tiff/cairo, the devices stop with a clear message, pdf/postscript work, no crash; with the add-on back, results equal slim's |
| RC-H2 | jpeg and tiff cost only the add-on | build `cairo.so` with jpeg and tiff (full's), ship it in the add-on; sizes and NEEDED per OS | the base's files do not change |
| RC-H3 | NLS can be always on, translations an add-on | `ENABLE_NLS` in the base on all six; the `.mo` files (`share/locale`, `library/*/po`) as an add-on; libintl's cost on macOS (static from zig-libs?) and Windows | base size grows by under an agreed limit; messages translated with the add-on, English without, no error |
| RC-H4 | readline can be always on (unix) | link libreadline (zig-libs, static) into every unix base; size, licence note | size within limit; `capabilities("cledit")` TRUE in a terminal |
| RC-H5 | ICU: always on, or a run-time library | count the ICU functions R calls (`src/main/util.c` and others); size of a static ICU in libR per OS; prototype a dispatcher like libRblas (or `dlopen` in R's collation code) | a measured choice: the base always has ICU, or ICU is an add-on with the C library's collation as fallback |
| RC-H6 | OpenMP can be resolved at run time (the hard one; see below) | prototypes A to C below | one design passes make check, data.table's tests with threads, the wheel's torch case on osx-arm64, and the wasm target's serial case |
| RC-H7 | `capabilities()` can answer from what is installed | a patch that asks the loader (cairo module), the library tree (tcltk), the translations directory, the OpenMP and BLAS dispatchers | each answer flips with the add-on, on all six; the patch is small and target-neutral |
| RC-H8 | One base serves the wheels too | the wheel built from the base plus chosen add-ons; the OpenMP case from RC-H6 | the macOS wheel passes WHEEL-1's torch and scikit-learn runs |
| RC-H9 | The same mechanism works on the wasm target | the wasm R (wave 19 stage 11) with add-ons as side modules; OpenMP serial | capabilities true to the target; no wasm-only variant name |

### RC-H6, OpenMP: designs to prototype

- **A. Remove the part from R itself.** R's own C without the OpenMP
  runtime: `-fopenmp-simd` keeps the two simd reductions (E5); the two
  parallel loops run serially or on R's own threads. The variant table
  already separates `openmp_r` and `openmp_pkgs`. Measure colSums-type
  and `dist()` timings with `R_num_math_threads` > 1 against today, and
  whether libR then needs no libomp at all. Packages keep
  `SHLIB_OPENMP_CFLAGS` and bring their runtime through an add-on.
- **B. A libomp dispatcher, as libRblas is for BLAS.** A Zig library
  with the OpenMP runtime's exported names (`__kmpc_*`, `omp_*`, and the
  `GOMP_*` names libomp also exports for gcc-compiled code) that binds,
  on the first call: to an OpenMP runtime already loaded in the process
  (the torch case: no second runtime), else to the one a variable names
  (`R_ZIG_OMP`, as `R_ZIG_BLAS`), else to an installed add-on (llvm's
  libomp), else to serial stubs (one thread; the wasm case). Questions
  to answer by experiment: the size of the ABI packages really import
  (scan the channel's binaries and the stress env's packages for
  undefined OpenMP symbols); forwarding variadic `__kmpc_fork_call`
  (the dispatcher's tail call keeps argument registers; prove it on
  x86_64, aarch64, Windows x64 and ARM64); thread-local and
  initialisation state (the binding must happen before any parallel
  region and never change); Windows (libomp vs vcomp names); macOS
  (finding an already-loaded runtime through dyld's image list or
  `dlopen(RTLD_NOLOAD)`). The runtimes it binds to can be built to fit: flang-pixi builds
  `llvm-openmp`.
- **C. Keep libomp linked** (today), with documented exceptions for
  embedding (wheels) and the wasm target.

Prior art to read and cite: LLVM's libomp stubs (`KMP_STUB`), conda-forge's
`_openmp_mutex` (switches the OpenMP runtime by package, not by build),
FlexiBLAS (the model for libRblas), the `KMP_DUPLICATE_LIB_OK` workaround
and why it is unsafe.

## A first sketch of the add-on API (to refine, not to adopt)

- The base: one R per target, built with the target's abilities (T10).
- Add-ons: files that drop into `R_HOME` (a module, a package directory,
  a data directory) or a provider a dispatcher binds to (BLAS, OpenMP),
  with a variable to override (`R_ZIG_BLAS`, `R_ZIG_OMP`, ...).
- Packaging: conda packages (`r-zig-cairo`, `r-zig-tcltk`,
  `r-zig-translations`, `r-zig-openmp`, `r-zig-openblas`), wheel extras,
  archive add-ons; the same names everywhere a target has them.
- Discovery: `capabilities()` and `sessionInfo()` say what is installed
  and which provider serves (as `r_zig_blas_provider()` does).
- Names: what happens to `r-zig-slim` (keep as the base's name, or a new
  base name with `r-zig-slim` as a compatibility package) is a user
  decision for the plan's menu.

## What the session delivers

1. `.github/devdocs/runtime-capabilities/PLAN.md`: the facts above
   re-checked on the then-current `main`; one finding per experiment,
   with commands, hosts, numbers and evidence paths; a per-platform
   size table (base and each add-on); the comparison of RC-H6's designs.
2. A decision menu (numbered or lettered options, recommended one marked
   ★): the base's capability set; which capabilities become add-ons; the
   OpenMP design; names; what changes in build.zig, the recipe, the
   wheels and the archives; what is a patch to R.
3. An implementation outline for the wave that would carry it (the main
   r-zig session owns build.zig, the recipe and the workflows; this
   session hands over, it does not change them), and the list of
   packages it asks libs-zig-pixi and flang-pixi to build or change,
   each with the reason and the experiment that showed the need.
4. Prototypes only in scratch directories or a branch of its own; no
   change to the build files until the user approves the plan.

## Rules the session inherits (from the project's memory)

- The user runs every git commit, push and PR: hand over the exact
  commands in one block. Commit types: feat, fix, docs, test, chore,
  refactor only. No attribution lines or session links. Doc-only commit
  messages end with ` [skip ci]`. Never add a CLAUDE.md or agent
  instruction file to the repository.
- Every question to the user as a lettered or numbered menu with the
  recommended option marked. Every decision and finding recorded in the
  branch's PLAN.md with options, reason, who and date, and evidence.
- Explore alternatives: prototype and measure several designs, including
  removing the part, before recommending.
- Hosts: builds on omega (primary Linux, `ssh omega`), omicron (macOS),
  the win2025 VM on delta (lock first); never heavy work on gamma or
  kappa. On omega, run tests under `systemd-run --user --scope -q -p
  MemoryMax=<cap> -p MemorySwapMax=0` (the user: do not crash omega).
  SSH as `env SSH_AUTH_SOCK=/run/user/1000/rz.sock ssh -o BatchMode=yes
  <host> ... < /dev/null`; copy scripts by file; long jobs detached with
  `setsid nohup`; stop only your own processes, by pid. Build hosts use
  `~/.pixi/bin/pixi`.
- Released packages: prefix.dev universe is the reference; if it has a
  newer build than a peer session reports, use that.
- Both zigs: R builds with conda-forge's zig and upstream's (PyPI
  `ziglang`); upstream is the reference.
- Prefer Zig over assembly or C for small stubs and link objects (the
  BLAS dispatcher is the pattern). Run `zig ast-check` on edited Zig.
- CRAN and Bioconductor compatibility first: never break what works
  with Rtools or CRAN's builds.
- Downloaded files are untrusted (own empty directory, `python3 -I`).
- The repository is public: no private host addresses.
- Peer sessions (main r-zig, flang-pixi, libs-zig-pixi) own their files;
  messages between sessions go through the user.
