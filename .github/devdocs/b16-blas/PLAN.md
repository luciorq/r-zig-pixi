# b16-blas: R's BLAS as a dispatcher, export lists, the Mach-O bind check

Build 16, wave C (topics T7, T3, T2 of the build-16 menu), work tree
`wt/b16c` (base 12792de, uncommitted), 2026-12-05/06. The user's
answers: B16-D35 (the `-Dblas=openblas` flavor removed), every other
menu item at its ★ option (B16-D6 to D13, D32 to D34, D36 to D38),
and after wave C's review B16-D63, D64, D65. Tags: V verified (log or
command named), I inferred.

## What changed

| topic | change | files |
|---|---|---|
| T7 | `libRblas` (`Rblas.dll`) is a dispatcher written in Zig: 77 typed wrappers (Rblas.def's 76 and `dsdot_`) that tail-call a slot; the first BLAS call fills every slot from the provider `R_ZIG_BLAS` names (`r`, `openblas`, `accelerate` or a file), and each name it lacks from R's reference BLAS, `libRblas-ref` (`Rblas-ref.dll`) beside it. `r_zig_blas_provider()` names the file that serves, for `sessionInfo()` | zigbuild/rblas/dispatch.zig, zigbuild/rblas/names.zig (new), build.zig (rblasDispatcher, Rblas-ref, checkRblasDef, rblas-test) |
| T7 | the `-Dblas=openblas` flavor removed (B16-D35); the openblas legs run the slim tree with `R_ZIG_BLAS=openblas` | build.zig, scripts/env.sh, scripts/zig-build.sh, zigbuild/tools/configure-only.sh, zigbuild/tools/gen-subst.sh, pixi.toml, .github/workflows/{build,build-r,stress}.yaml, recipe/recipe.yaml, recipe/test-win.R |
| T7 | patch 0019 renamed `0019-blas-lapack-provider.patch`: unix and Windows ask the dispatcher which file serves | zigbuild/patches/R-4.6.2/ |
| T3 | export lists (B16-D10 a, D11 a, D13 a): libRblas 78 names, libRblas-ref 77, libRlapack 624 (rspec.zig's vendored `rlapack_names`, checked against the Fortran by `vendor lapack-names --expect`); linux a version script, Windows a `.def`, macOS a post-link cut (B16-D64, below) | build.zig (exportList, lapackNamesCheck), zigbuild/rspec.zig, zigbuild/tools/vendor.zig, zigbuild/tools/macho_exports.zig (new) |
| T2 | rzig's Mach-O bind check (F-macho-addend): `rzig bindcheck`, run after each macOS link of a package and, as a build step, on each of R's own images (B16-D6 to D9) | zigbuild/tools/rzig/bindcheck.zig (new), main.zig, onoff.zig, testdata/, build.zig (macBindCheck) |
| fix R1-1 | `libRblas-ref` links `libR` on unix (DT_NEEDED / LC_LOAD_DYLIB) | build.zig |
| fix R1-2 | macOS: `openblas` looks by full path only (the tree, the prefix, `$CONDA_PREFIX`, Homebrew's two); a bare file name in `R_ZIG_BLAS` is refused | zigbuild/rblas/dispatch.zig |
| fix CF-1 | etc/ldpaths no longer ends `LD_LIBRARY_PATH` with an empty element (the current directory) | build.zig (ldpaths): SEC-1's fix (PR #63); wave C's own ldpaths change was left out when wave C was integrated |
| fix R1-9 | the smoke test compares the file that serves with a path `R_ZIG_BLAS` names (links resolved) | scripts/smoke-test.sh |
| tests | the smoke test embeds R in Python with `libR` loaded `RTLD_LOCAL` (unix); verify-tree checks the exact export sets on macOS too | scripts/embed-test.py (new), scripts/smoke-test.sh, scripts/verify-tree.sh |
| docs | README's BLAS section; stress/README.md (openblas variant); licenses/README.md (libgfortran5); a rzig/flang_rt.zig comment; b15-blas D4 superseded | README.md, stress/README.md, zigbuild/toolchain/licenses/README.md, zigbuild/tools/rzig/flang_rt.zig, .github/devdocs/b15-blas/PLAN.md, .github/devdocs/README.md |

## Decisions

| id | question | options | chosen | reason | who, date |
|---|---|---|---|---|---|
| B16-D35 | the `-Dblas=openblas` flavor | (a) removed in build 16, its legs become provider checks; (b) kept one more build | (a) | never published (b15-blas F37); the dispatcher serves OpenBLAS to every tree | the user, 2026-12-05 |
| B16-D6..D9 | the bind check: a corrupt slot; R's own images; an unclassified slot; turning it off | 6 a fail the link (bypass `R_ZIG_MACHO_BINDCHECK=0`); 7 a a build step per image; 8 a warn; 9 a an explicit rzig change at the zig bump | the ★ options | b16 menu.md | the user ("accept every ★"), 2026-12-05 |
| B16-D10..D13 | export lists | 10 a every OS; 11 a Rblas.def's 76 + `dsdot_` + `r_zig_blas_provider`; 12 a the dispatcher owns Rblas's list; 13 a Rlapack's list vendored, exact-set test | the ★ options | the same ABI on every OS; builds 11-15 export `dsdot_` | the user, 2026-12-05 |
| B16-D32..D38 | the dispatcher | 32 a `R_ZIG_BLAS`; 33 a the base ships R's BLAS only; 34 a typed Zig wrappers, `.always_tail`; 36 a Accelerate's `zdotc_`/`zdotu_` from R's own; 37 a the file and the count of R's own names; 38 a win-arm64: R's BLAS only | the ★ options | b16 menu.md | the user, 2026-12-05 |
| B16-D63 | ship `accelerate` though it fails R's `make check` (reg-tests-1e `nlminb`, R bug 19086) | (a) ship it, opt-in, documented; (b) withhold the keyword | (a). README's BLAS section says so, with CF-3 | a user choice with a stated cost; R's own BLAS stays the default | the user, after wave C's review (b16 DECISIONS.md) |
| B16-D64 | macOS export lists (zig 0.17.1 ignores `-exported_symbols_list`) | (a) enforced now by a post-link step; (b) a known gap | (a), as CF-4 | the same ABI on every OS (B16-D10 a) | the user, after wave C's review |
| B16-D65 | the bind check's false-failure rate (R1-8) | (a) a macOS stress pass (a core shard on omicron) with the check on before build 16 ships; (b) warn-only for build 16 | (a); not run in this wave (the gate's stress round) | the check fails installs; 36 .so were checked | the user, after wave C's review |
| b15-blas D4 | OB-11's LAPACK cross-load gap | (a) record | superseded: LAPACK is R's Rlapack on every OS since B16-D35 | the flavor is gone | build 16 |

### Implementer defaults, pending the user's menu

T7's (b16 waveC T7 notes.md) and T2's (b16 waveC T2-report.md) choices
where the menu was silent, and this fix round's (CF-*). Each holds until
the user's menu answers it.

| id | question | chosen (default) | other options | reason |
|---|---|---|---|---|
| D-a | run-once of the fill | an atomic state + yield spin; re-entry by the filling thread aborts with a message | pthread_once / InitOnceExecuteOnce; thread-local | one Zig path on every OS; no loader-lock work on Windows |
| D-b | `zdotc_`/`zdotu_` | a plain call (one frame), not `.always_tail` | assembly stubs | LLVM rejects musttail on the `{f64,f64}` return (V, T7 notes) |
| D-c | the setting's grammar | keywords `r`/`openblas`/`accelerate` in any case, anything else a file, empty = `r`; `R_ZIG_BLAS_VERBOSE` prints the choice | keywords only | MKL, BLIS, AOCL by path |
| D-d | where `openblas` looks | R_HOME's lib, the prefix's lib (`Library\bin`), `$CONDA_PREFIX`'s; then linux: the loader's search by file name; macOS (since R1-2): Homebrew's two directories by full path; Windows: nothing more | no system search; macOS bare name (T7's first version) | a system OpenBLAS serves on linux; dyld searches the current directory for a bare name, glibc does not (CF-1 removed the empty element that made it) |
| D-e | Accelerate recognised | the keyword, or the provider's `dgemm_` inside Accelerate.framework | the keyword only | a path to vecLib gets the same `zdotc_`/`zdotu_` rule |
| D-f | win-arm64 `openblas` | refused with a message; a path still loads | refuse paths too | B16-D38 a is about the keyword |
| D-g | the dispatcher named as provider | refused | none | infinite recursion |
| D-h | `sessionInfo()` text | `<file>; k of 77 names from R's own BLAS`, only for k > 0 | always the count | B16-D37 a |
| D-i | patch layout | 0019 extended and renamed `0019-blas-lapack-provider.patch` | a new patch | one topic |
| D-j | where the dispatcher's tests run | `zig build rblas-test` (pixi task), a build-r.yaml step; since CF-4 also macho_exports.zig's tests | toolchain-test | R's source not needed |
| D-k | the openblas CI legs | the slim tree, every check with the env's `R_ZIG_BLAS=openblas`; hermetic dropped there; stress: `R_ZIG_BLAS` = the env's library path | keep hermetic with the variable in it | an empty env has no `R_ZIG_BLAS` |
| D-l | files outside T7's list | scripts/zig-build.sh (`-Dblas` dropped), recipe/test-win.R (`rblas-ref.dll`) | - | the flavor's removal needs them |
| D-T2-a | an output the check cannot parse | a warning, the link goes on; `rzig bindcheck` exits 2 only for a missing or unreadable named file | fail | B16-D8's spirit |
| D-T2-b | stub-corrupt, dup-corrupt | fail like corrupt; stub-ok and dup-ok pass | warn | the slot is wrong |
| D-T2-c | the switch | `R_ZIG_MACHO_BINDCHECK` on when unset; onoff.zig's rule (other values: off with a warning) | - | as rzig's other switches |
| D-T2-d | the build.zig step | honours the switch; skipped on a cross-build (build CPU differs from R's target) | - | rzig for the target cannot run there |
| D-m | how the macOS cut works (CF-4) | a host Zig tool after the link: rebuild the export trie from the listed names' own entries in its old space (zero-padded), mark every other defined external symbol private extern (N_PEXT, not N_EXT), re-hash the ad-hoc signature's page hashes in Zig; nothing moves | (b) the same, re-signed with the system `codesign -f -s -`; (c) objects rewritten before the link (N_PEXT per .o) | (b) needs a host program and a macOS build machine; (c) touches ~700 objects and leaves the linker's own `__mh_dylib_header`/`___dso_handle` exported. The tool keeps LC_ID, the rpaths and every offset; a signature with an identity fails the step |
| D-n | `__mh_dylib_header`, `___dso_handle` | cut from libRblas, libRblas-ref and libRlapack (exact lists, as Apple's ld keeps them local); libR keeps them (no list) | keep them everywhere | the exact-set check on every OS |
| D-o | etc/ldpaths' empty element (CF-1) | fixed in build 16, as R's own ldpaths.in | leave it | a library planted in the current directory loads in place of the prefix's |
| D-p | the embed test (R1-1) | in smoke-test.sh, `python3 -I scripts/embed-test.py`, unix; skipped without python3 | a separate task | every smoke run, every CI leg |
| D-q | zigbuild/toolchain/licenses/libgfortran5 | kept, unused, the README says so | removed | removing it is a separate cleanup |

## Findings

Review 1 (b16 waveC review1.md) and this round (b16 waveCfix).

- R1-1 (V, fixed): R aborted at its first BLAS call when a program had
  loaded libR `RTLD_LOCAL`: libRblas-ref, which the dispatcher opens
  `RTLD_LOCAL`, left `xerbla_` undefined and had no DT_NEEDED on libR.
  Reproduced on omega with libRblas-ref's DT_NEEDED removed by patchelf:
  "cannot load R's reference BLAS ... undefined symbol: xerbla_",
  abort (exit 134); with the fix the embed test passes, R's own BLAS and
  OpenBLAS (waveCfix omega logs-final 009, 013).
- R1-2 (fixed): macOS `openblas` ended with a bare `libopenblas.0.dylib`,
  which dyld also looks for in the current directory.
- R1-3: the evidence gaps; this round's runs are under Tests.
- R1-9 (fixed): the smoke test compared nothing for a path.
- CF-1 (V, fixed): etc/ldpaths set `LD_LIBRARY_PATH="R_HOME/lib:"` when
  it was empty (build.zig since 182d313, 2026-10-01, so builds 11-15:
  I, not checked in a published package). glibc
  reads the empty element as the current directory and searches
  `LD_LIBRARY_PATH` before RUNPATH, so R started where a
  `libpcre2-8.so.0` lay loaded it in place of the prefix's (omega
  logs-main cwd-before.log: "symbol lookup error ... pcre2_match_data_create_8"),
  and `R_ZIG_BLAS=<bare name>` loaded a library from the current directory
  (logs-main 013). After the fix R runs there and the bare name is not
  found (logs-final 010, 014). macOS's ldpaths had no such element.
- CF-2 (V): CRAN's way, replacing `libRblas.so` by another BLAS, works
  with the dispatcher tree: a copy of libRblas-ref.so, and a copy of
  OpenBLAS's libopenblas.so.0 (the same three numbers to 1e-14; logs-final
  015).
- CF-3 (V): CRAN's own macOS R 4.6.1 (arm64, /Library/Frameworks on
  omicron) with `libRblas.vecLib.dylib` passes reg-tests-1e.R's `nlminb`
  block (R bug 19086: every p converges) of 4.6.1 and of 4.6.2; its
  4.6.2 run stops later, at a test of a 4.6.2 fix (PR#19100), with its own
  Rblas too (waveCfix omicron cran-veclib.log). r-zig's tree fails that
  block with `accelerate` (T7: p = 22, "function evaluation limit
  reached without convergence") and passes with R's own BLAS: the cause
  is not Accelerate alone (I: the pairing with r-zig's flang-built PORT
  code; bug 19086 is "compiler optimization related").
- CF-4 (B16-D64): zigbuild/tools/macho_exports.zig (see Tests).

## Tests (this fix round, 2026-12-06)

Evidence is outside the repository (b16/waveCfix: notes.md and the host
logs); the commands are in this record and in the scripts.

| host | what | result |
|---|---|---|
| omega (linux-64) | `zig fmt --check`; `rblas-test` (dispatcher 9, macho-exports 4) with conda-forge zig 0.17.1 and upstream zig 0.17.1; `zig build -l` with upstream zig | pass |
| omega | build, the default smoke (R's own BLAS: results equal to a child with `R_ZIG_BLAS=r`, the missing-provider message, the `xerbla_` R error, the embed test), verify-tree (78 / 77 / 624), `make check` | pass |
| omega | R1-1: libRblas-ref without its DT_NEEDED on libR (patchelf copy): the embed test aborts ("undefined symbol: xerbla_"); the built file: passes, with R's own BLAS and with OpenBLAS | V |
| omega | CF-1 before and after; `openblas` search with the final dispatch.zig (env, system by the loader's search, path, bare names, a bare name only the current directory has: not loaded after CF-1); CRAN's replace-libRblas way (CF-2) | V |
| omega | `-e openblas` smoke | pass |
| omicron osx-arm64 | build (with the bind check's steps and the macOS cut), verify-tree with exact sets (78 / 77 / 624), the cut's numbers below, `codesign --verify --strict` valid for the four dylibs, `dlsym` of a cut name fails and of a listed one works, the `openblas` search (full paths only; a bare name refused; a library planted in the current directory not loaded), `make check` with R's own BLAS | pass |
| omicron osx-64 (Rosetta) | build, verify-tree exact, smoke (embed under Rosetta), `accelerate` and `-e openblas` smokes, the search; no code signature (zig signs arm64 only), the cut needs none | pass |
| omicron osx-arm64 | build-15 package binaries: mvtnorm, expm, quantreg, RcppArmadillo, Matrix, glmnet, RcppEigen (and their dependencies) built by the base tree (12792de, build 15's BLAS), loaded in the new tree under R's own BLAS, `accelerate` and OpenBLAS | load; every value equal to the base tree's |
| omicron osx-arm64 | `contract` (C calling `dgemm_` and `dgesv_` through `BLAS_LIBS`/`LAPACK_LIBS`, linked against the cut dylibs) | pass |
| omicron osx-arm64, osx-64 | `rzig bindcheck` over each installed tree's lib, modules, library and bin/exec (osx-64's build skips the step: build machine arm64, D-T2-d) | 0 wrong |
| omicron | CRAN's own R 4.6.1 with vecLib, reg-tests-1e.R (CF-3) | the `nlminb` block passes |
| omicron osx-arm64 | the same block in r-zig's tree | R's own BLAS: all converge; `accelerate`: p = 22 "function evaluation limit reached without convergence (9)" |

What the macOS dylibs export (nm -gU; zig's link output, then the cut;
both arches the same counts):

| dylib | zig's link | installed | `_Q*` | `__mh_dylib_header`, `___dso_handle` |
|---|---|---|---|---|
| libR | 1263 | 1263 (no list) | 0 | exported (zig's Mach-O linker; Apple's ld keeps them local) |
| libRblas | 80 | 78 | 0 | cut |
| libRblas-ref | 135 | 77 | 56 -> 0 | cut |
| libRlapack | 1260 | 624 | 634 -> 0 | cut |

`___dso_handle` and `__mh_dylib_header` exported by libR (I, after
flang-pixi): harmful only next to an image linked by Apple's ld that
resolves `___dso_handle` to libR's instead of its own (an archive with
static initializers); R's packages link with rzig (zig), which
synthesizes its own. Not changed: libR has no export list.

## Not run (this round)

- Windows: build-15 package binaries in the new tree, and any Windows
  build of this round's sources (delta's VM and kappa held by other
  lanes for the whole round). The Windows code this round touches: the
  smoke test's path check and the embed step (skipped there). T7's kappa
  runs of the final Windows dispatcher stand (CRAN's own binaries load).
- osx-64: `make check` and `contract`; the bind check inside the build
  (skipped on an arm64 build machine; `rzig bindcheck` over the tree ran).
- linux-aarch64, win-arm64: cross-compiles only (T7).
- B16-D65's macOS stress pass; CI.

**Bump (2026-12-07).** T7's, T3's and T2's lines are in recipe.yaml's
`15 → 16` entry. The build-16 text this wave wrote into the `12 → 13`
and `14 → 15` entries went there too, and those entries again say what
builds 13 and 15 shipped.

## Note, 2026-12-14: the user's menu

The user confirmed the implementer defaults D-a to D-p and D-T2-a to
D-T2-d as recorded above, and chose (b) for D-q:
zigbuild/toolchain/licenses/libgfortran5 is removed in wave 18
(wave18 W18-U5).
