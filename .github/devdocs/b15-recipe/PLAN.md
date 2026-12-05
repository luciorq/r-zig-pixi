# b15-recipe: the recipe lane of build 15

The recipe items of build 15's scope `hostleaks-small` (SF2-SF8, CT1,
CT2, RC1) and the critic's gap 1 (r-zig-tcltk on win-arm64, here T1).
OP1 is not done here: native-default ND-10 rewrites that text.

- Base: build14 head `73676a7`, pixi.lock `0b512c3435b4` (unchanged).
- Date: 2026-11-29. Hosts: delta (linux-64) only; no omicron or kappa run.
  The test stage (2026-11-30, section "Test stage") ran delta, docker
  linux/arm64 on delta, omicron, omicron-rosetta and kappa. The review
  and its fixes (2026-11-30, section "Review and fix stage") ran delta,
  omicron and omicron-rosetta; kappa's run waited five hours for the
  heavy lock and was dropped.
- Tags: **V** verified here (command, run or `file:line`), **I** inferred,
  **A** assumption.
- The recipe number stays 14: integration bumps it once (DECISIONS). The
  lane's lines are in recipe.yaml's note above `number:` ("Build 15,
  recipe lane"), for integration to merge into the `14 → 15` paragraph.

## Items

| id | state | what changed |
|---|---|---|
| SF2 | done | `recipe/test-env.R` (new): one `Sys.unsetenv()` of 23 variables, each explained. The six tests that had their own list source it first (test-preflight, -compilers, -build-tools, -extras, -toolchain, -native-tools); it is in `files: recipe:` of their six outputs |
| SF3 | done, changed (F1) | r-zig-recommended runs on `llvm-openmp >=23.1.5 zig_*`. No host pins: they cannot resolve the recommended packages' libR (F1); R's own libraries are in the allowlist on every OS instead (D1) |
| SF4 | done | Windows: `**/R.dll`, `Rblas.dll`, `Rlapack.dll`, `Rgraphapp.dll`, `Riconv.dll` in the top-level `missing_dso_allowlist` |
| SF5 | done | linux: glibc's seven sonames in the top level and in r-zig-build-tools' own block (F2) |
| SF6 | done | build.zig `macShlib`: macOS install name = the shipped file name (`stats.so`, `lapack.so`, `cairo.so`, ...) for R's package and module objects |
| SF7 | done | the same helper sets `dead_strip_dylibs` for those objects |
| SF8 | done (CI checks linux-aarch64 and win-arm64) | `overlinking_behavior: error` on every subdir, in the top level and r-zig-build-tools' block (D2, revised in the review stage: delta, kappa and omicron measured 0) |
| CT1 | done | test-toolchain.R: `R CMD INSTALL --build --preclean` of rzigc, the archive's name and contents, its install as a binary package into a fresh library, `Built:`'s platform, a load in a fresh R; Windows: the `zip` under R CMD is `usr/bin/zip.exe` |
| CT2 | done | test-toolchain.R: `loads_in(lib, pkg, code)` runs a fresh Rscript with `lib` first; the four make-built packages load there |
| RC1 | done | below, "Record corrections" |
| T1 | implemented; runtime unverified (CI windows-11-arm, R5) | r-zig-tcltk on win-arm64: the skip, build.sh's condition, the staging host's `tk` condition, r-zig-slim's tcltk exclusion conditions, test-win.R's arm64 branch and conda-consume.sh's condition are gone |

## Decisions

- **D1 (default taken here; the user may revisit).** R's own libraries
  in `missing_dso_allowlist` on every OS: linux `libR.so`, `libRblas.so`,
  `libRlapack.so`; macOS the `.dylib` names; Windows the five DLLs
  (D-O1 a, which the user took for Windows, widened to unix). Options:
  - (a) ★ the allowlist on every OS, no host pins. One rule; the exact
    r-zig-slim pin of every output with binaries guarantees the files.
  - (b) host pins (`pin_subpackage("r-zig-slim", exact=True)` in host) on
    r-zig-tcltk and r-zig-recommended, plus the allowlist for the names
    no rpath resolves. tcltk.so's libR is then checked by ownership; the
    recommended packages' libR names still need the allowlist (F1). Two
    mechanisms, and r-zig-slim installed into two more host envs.
  - (c) an rpath into R_HOME/lib in every package rzig links, so
    rattler-build resolves libR. Changes every package build; not R's
    convention (packages find libR because R loaded it).
  Easy to change: the host pin is two lines per output (run 1 below had
  them).
  Scope (review R2, 2026-11-30; default taken here, the user may
  revisit): D-O1 a names r-zig-slim, r-zig-recommended and r-zig-tcltk.
  The list sits in the top-level block, so every output that has no
  `dynamic_linking` of its own takes it: also r-zig-compilers,
  r-zig-extras, r-zig-toolchain and, on Windows, r-zig-native-tools.
  r-zig-build-tools' own block has glibc's names only. Options:
  - (i) ★ the top level, every output. One list in one place. Every
    output pins r-zig-slim exactly (V: the seven run lists in
    recipe.yaml and the six-subdir render), so wherever a file names
    libR or R.dll, R's library is installed beside it, which is what the
    check guards. In the test stage R's names matched files of
    r-zig-recommended and r-zig-tcltk only on linux-64 and osx-arm64 (19
    each: KernSmooth 2, Matrix 3, mgcv 3, ten packages 1, tcltk 1; the
    `linking.txt` of `test/delta` and `test/omicron-arm64`), and of
    r-zig-slim, r-zig-recommended and r-zig-tcltk on win-64 (32, Test
    stage table); never of the four others (V).
  - (ii) the list on the three outputs only. Each then needs its own
    `dynamic_linking` block, which replaces the top level's whole (F2),
    so each repeats `overlinking_behavior` and glibc's seven names:
    three more copies of the list. The gain is nil today:
    r-zig-compilers, r-zig-extras and r-zig-toolchain ship no file
    (`files: []`, recipe.yaml; their content is run dependencies), so
    the check has nothing to read there; r-zig-native-tools ships
    `native/**` (busybox, make, zip, pkgconf, built with zig without R).
    A link to R in one of them would be a design error, not a missing
    dependency, which is what this check is for.
  Easy to change: move the three `then:` lists into per-output blocks.
- **D2 (revised in the review stage, R1; default, the user may
  revisit).** SF8: `overlinking_behavior: error` on every subdir, in the
  top level and in r-zig-build-tools' block. Options:
  - (a) ★ `error` everywhere now. D-O3 a's condition holds: delta,
    kappa and omicron read 0 "Overlinking against" on linux-64, win-64,
    osx-arm64 and osx-64 (Test stage). linux-aarch64 reads 0 by the
    static check (I) and win-arm64 has win-64's classes (TF5), as D-O3
    a's reason assumes; the CI legs are their test, and an error names
    the file and the library. One rule, no per-subdir condition, and the
    build-15 CI wave runs SF8 on every leg (hostleaks-small "the six
    conda-package legs with SF8 on"). A surprise is a one-word revert
    (`ignore`) per block.
  - (b) `error` on the four measured subdirs, `ignore` on linux-aarch64
    and win-arm64 until their CI legs read 0. A warning there passes the
    wave unread, and SF8 needs one more change after it.
  - (c) linux-64 only, warnings elsewhere (this lane's first D2, D-O3 a
    applied per subdir and per CI leg): after the test stage it lagged
    D-O3 a, and recipe.yaml's comment above it stated (b)'s rule, which
    the code did not follow (R1).
  Easy to change: one Jinja condition per block (b), or `ignore` (c).
- **D3.** test-env.R finds itself from `commandArgs(FALSE)`: `--file=<f>`
  (build 14's unix Rscript and every Windows Rscript) or `-f <f>` (the
  unix Rscript up to build 13, F3), with `~+~` back to a space. Not
  found: `source()` fails on `NA/test-env.R`, so a caller that runs a
  test another way fails loudly.
- **D4.** test-env.R's list is the spec's 21 names plus `R_ZIG_CONFIGURE`
  (check.zig:400 reads it; patch 0009 sets it per package) and
  `RZIG_XCRUN` (main.zig:300, read under `RZIG_PRINT_ARGV`, which
  test-toolchain.R and test-compilers.R set). `R_ZIG_NATIVE_TOOLS` stays
  in it (native-default may drop it with its reader, ND-16).
  `R_ZIG_CA_BUNDLE` and `R_ZIG_LIBS` are not in it: R's own environment
  files set them.
- **D5.** CT1 builds with `--preclean`, so the archive holds a fresh
  build, not the objects make_ref left in `src/`. Windows' binary
  install prints "successfully unpacked and MD5 sums checked" (utils'
  unpackPkgZip), unix also "installing *binary* package" (install.R:526):
  the test accepts both sums and needs the second only on unix.
- **D6.** macShlib is applied where the file name is chosen (the module
  installs and the library stage, build.zig:1049-1078), not inside
  addSharedLib: four call sites, Windows and libR untouched.
- **D7 (review stage, 2026-11-30; default).** Files other lanes own or
  edit too get hand-offs, not edits: README.md:120-121 (R3), test-env.R's
  `R_ZIG_NATIVE_TOOLS` line (R6) and the devdocs index row ("Text for
  other lanes"). Options: (a) ★ hand-offs: lane docs owns README after
  integration and lane native edits it too; test-env.R's line is right
  on this lane's base, where patch 0018 still reads the variable; lanes
  release and stress already edit the index table in two different
  ways. (b) edit them here: more merge conflicts, and test-env.R would
  describe a tree this lane does not have.
- **D8 (review stage; default).** The proposed commits are one per topic
  (b15/lanes/recipe/COMMITS.md). recipe.yaml and test-toolchain.R carry
  two or three topics each, so their first parts are staged from
  patches (`git apply --cached`) cut from the worktree's hunks against
  base 73676a7. Options: (a) ★ patches: one command block, checked on
  gamma (each step's index equals the hunk-by-hunk split, nothing left
  over). (b) commits by file (three, as the test stage proposed): one
  commit then mixes the linking check, T1 and SF2. (c) `git add -p` by
  hand: interactive, and the hunks to pick are easy to get wrong.

## Findings

- **F1 V (SF3's premise).** Host pins do not resolve the recommended
  packages' libR. build-14 PR run 46280410955: linux-64 job 141401067938
  warns "Overlinking against \"libR.so\"" (bare) for 13 recommended
  packages, `libRblas.so` (3), `libRlapack.so` (2); osx-arm64 job
  141401068000 warns `@rpath/libR.dylib` (13), `@rpath/libRblas.dylib`
  (3), `@rpath/libRlapack.dylib` (2). Bare and `@rpath/` names are
  unresolved ones: rattler-build 0.80.1 resolves a linux library through
  the file's rpaths only (linux/link.rs:128-175), and these packages'
  rpath is the env's lib/ (rzig), not R_HOME/lib. An owner check in the
  host never sees them (post_process/checks.rs:577-604). Only tcltk.so,
  with build.zig's relative rpath into R_HOME/lib, resolves
  (`lib/R/lib/libR.so` in the same job). mgcv's libomp is unresolved too,
  but its file name maps to llvm-openmp through the staging library map
  (checks.rs:671-689; staging map strips `@rpath/`,
  package_nature.rs:258-272), so llvm-openmp as a run dependency is
  enough.
- **F2 V.** An output's own `build.dynamic_linking` replaces the top
  level's whole (rattler-build 0.80.1). Toy recipe on delta
  (`~/rz/b15-recipe/toy`, deleted at the end): with only
  `binary_relocation: false` in an output, its rendered block had no
  allowlist and its `libc.so.6` warned; with the list repeated it was
  skipped ("is missing in run dependencies ... yet it is included in the
  allow list"). The same toy showed `**/libc.so.6` matching the bare
  name, `overlinking_behavior: error` failing the build with the file
  named once the glob was wrong, and an inheriting output's host pin of
  a sibling resolving `lib/R/lib/libR.so (toy-slim)` with
  `--error-overlapping-files` quiet.
- **F3 V.** The unix Rscript up to build 13 runs `R --no-echo
  --no-restore -f <file>` (universe's r-zig-slim 4.6.2 `_13` on delta:
  `commandArgs(FALSE)` has `-f`, no `--file=`); build 14's launcher passes
  `--file=` (zigbuild/launchers/Rscript). The first test-env.R line
  (`--file=` only) failed there with `NA/test-env.R`; D3.
- **F4 V (T1).** conda-forge has tk 8.6.13 for win-arm64
  (`tk-8.6.13-hdbd296b_4`, in pixi.lock): `Library/bin/tcl86t.dll`,
  `tk86t.dll`, `Library/lib/tcl86t.lib`, `tk86t.lib`, the names win-full's
  TCLTK_LIBS links (`-ltcl86t -ltk86t -luser32`). On delta, zig 0.17.1
  compiled R 4.6.2's Windows tcltk sources (init.c, tcltk.c, tcltk_win.c,
  `-DWin32`, win-slim's config.h with HAVE_TCLTK, as `-Dtcltk` makes it)
  for aarch64-windows-gnu and linked tcltk.dll against those import
  libraries and an R.dll import library made from its 48 undefined
  symbols: an ARM64 DLL importing R.dll, tcl86t.dll, tk86t.dll and
  USER32.dll. A `pixi lock` of the staging host's libraries for
  win-arm64 with `tk 8.6.*` solves to that build. Not run: the DLL on
  windows-11-arm (CI).
- **F5 V (SF6, SF7).** zig 0.17.1's Mach-O link honours the Compile
  fields addSharedLib's objects use: a cross build on delta
  (aarch64-macos, `linker_allow_shlib_undefined`,
  `headerpad_max_install_names`) of a library linking two dylibs and
  calling one gave `LC_ID_DYLIB @rpath/libpkg_stats.dylib` and both
  `LC_LOAD_DYLIB`s by default, and `LC_ID_DYLIB stats.so` with only the
  called dylib with `install_name = "stats.so"` and
  `dead_strip_dylibs = true`. `zig cc -shared -o rzigc.so` writes
  `rzigc.so` as the id, as rzig's package links do (pkg-parity.sh:32).
  vendor-libs.sh walks each copied library's own dependencies
  (vendor-libs.sh:155-175), so the standalone tree still gets cairo's
  libraries through libcairo.
- **F6 V.** qemu-user on delta runs an arm64 container's CPU-bound
  Python loop about 200 times slower than native (93.78 s vs 0.48 s,
  python:3.12-slim, load average 15): a linux-aarch64 conda-package run
  (R, the recommended packages, seven test scripts compiling packages)
  is not practical there. linux-aarch64 is CI-only.

## Record corrections (RC1; old records not rewritten)

- b13-env-ci F11 ("the 37 warnings left are r-zig-recommended's"): the
  build-14 PR's win-64 job 141401068078 has 38, by file: r-zig-slim's
  stats.dll 3, lapack.dll 2, internet.dll 2, utils.dll 2, grDevices.dll
  2, and tools, splines, parallel, methods, grid, graphics, winCairo 1
  each (18); r-zig-recommended's 19 (mgcv 4, Matrix 3, KernSmooth 2, ten
  packages 1); r-zig-tcltk's tcltk.dll 1 (`gh run view --job ... --log`).
- b14-l5 PLAN.md:134 ("None of them checks an rpath"): test-toolchain.R
  checks the link's `-Wl,-rpath,<env>/lib` (dry run, decoy CONDA_PREFIX)
  and rzigz.so's RUNPATH or LC_RPATH. With `R_ZIG_ENV_RPATH` exported a
  caller's run failed there (now reset, SF2).
- b14-review B14 follow-up row ("`sh -c 'rm; cp'` (check tree) ... `sh`
  is /usr/bin/sh"): that step is addCheckStepWindows' (build.zig:2547),
  Windows only. linux's build names no `sh`; it runs `/bin/sh` through
  R's shebangs and Makeconf's SHELL.
- b13-recipe R4 and recipe.yaml/build.sh's "conda-forge has no tk 8.6 for
  win-arm64 (only 9.0)": wrong (F4).

## Tests

| host | what | result |
|---|---|---|
| delta | `zig fmt --check build.zig zigbuild` | ok |
| delta | `bash -n`, `shellcheck -S warning` (pixi exec) of recipe/build.sh and scripts/conda-consume.sh | ok; base 0 warnings, new 0 (one SC2154 fixed by keeping `${target_platform:?}`) |
| delta | `rattler-build build --render-only` (0.80.1, pkg env) for the six subdirs, new and base recipe | all render; same outputs, plus r-zig-tcltk on win-arm64; no build string changes; dynamic_linking and run deps as designed |
| delta | test-toolchain.R (edited) against universe's r-zig-toolchain 4.6.2 `_13`, linux-64 | pass: CT2's four fresh loads, CT1's `rzigc_0.1_R_x86_64-pc-linux-gnu.tar.gz` installed from the archive and loaded |
| delta | CT2 bite: lib_make/rzigc/libs/rzigc.so deleted after make_ref, `_13` env | base check (`loadNamespace(lib.loc = lib_make)`) passes; new `loads_in` fails ("rzigc does not load from .../lib-make") |
| delta | SF2 bite: `RZIG_PRINT_ARGV=1 R_ZIG_C_STD=c89 RZIG_KEEP_ROOT=1 R_ZIG_ENV_RPATH=origin ZIG_LIB_DIR=/nonexistent` exported, `_13` env | base test-toolchain.R fails (R CMD INSTALL of rzigc: a dry run); new one passes |
| delta | toy recipes (F2) | as F2 |
| delta | T1 cross-compile and link (F4) | as F4 |
| delta | SF6/SF7 cross link (F5) | as F5 |
| delta | `pixi run -e pkg conda-package` linux-64, run 1 (SF3 as specified: host pins on r-zig-tcltk and r-zig-recommended; glibc allowlist; no unix R-library names) | exit 0, all seven outputs' tests pass; 18 "Overlinking against" (71 in build 14's job 141401067938): exactly F1's, recommended's `libR.so` 13, `libRblas.so` 3, `libRlapack.so` 2; libomp's and tcltk's gone. conda-consume after it: exit 0, seven environments |
| delta | conda-package linux-64, run 2 (the final recipe: D1, no host pins, `overlinking_behavior: error` on linux-64) | exit 0, all seven outputs' tests pass, 0 "Overlinking against"; 70 allow-list skips (glibc 51; `libR.so` 13, `lib/R/lib/libR.so` 1 (tcltk.so), `libRblas.so` 3, `libRlapack.so` 2); mgcv's libomp taken as llvm-openmp's. test-toolchain.R: `rzigc_0.1_R_x86_64-pc-linux-gnu.tar.gz`, loads from lib-make and lib-binary |
| delta | `pixi run -e pkg conda-consume` after run 2 | exit 0: default, compilers, build-tools, extras, toolchain (CT1, CT2 lines OK), recommended, tcltk |
| delta | conda-consume after run 2 with `R_ZIG_ENV_RPATH=origin RZIG_PRINT_ARGV=1 RZIG_KEEP_ROOT=1 R_ZIG_C_STD=c89 ZIG_LIB_DIR=/nonexistent MAKEFLAGS=X=1` exported (SF2) | exit 0, the same seven test scripts pass (the base test-toolchain.R fails under these, row "SF2 bite") |
| delta | test-env.R's line from `sp ace/probe.R` with `RZIG_PRINT_ARGV=1` exported, relative and absolute path: build 13's Rscript (`-f`) and run 2's r-zig-slim (`--file=/.../sp~+~ace/...`) | sourced, the variable reset, both |
| CI | osx-64, osx-arm64, win-64, win-arm64, linux-aarch64 conda-package legs | not run (lane rules: no CI). Expected 0 warnings each (I: every class in the build-14 logs is covered: D1, SF5, SF6, SF7, llvm-openmp); then SF8's condition widens |
| CI | windows-11-arm: r-zig-tcltk's build and test-tcltk.R, test-win.R's `caps[["tcltk"]]` | not run |
| omicron | SF6/SF7 on a real build: `otool -D library/stats/libs/stats.so` = `stats.so`, `otool -L library/grDevices/libs/cairo.so` without libffi, fribidi, graphite2, libintl, pixman; verify-tree; smoke | not run (CI's macOS legs run verify-tree and smoke) |
| kappa | Windows allowlist against an absolute CRAN R path (globset turns `\` into `/`, I) | not run (CI's windows runners have CRAN R on PATH: the conda-package leg is the test) |

## Test stage (2026-11-30)

The worktree as implemented, unchanged in this stage (no test failed
because of the lane's change). pixi.lock `0b512c3435b4` on every host
(sha256 checked on delta, omicron, the osx-64 copy and kappa). Evidence:
`b15/lanes/recipe/test/` on gamma (logs per host; `ci14-overlinking/` holds
the build-14 jobs' warning lines). Remote scratch deleted at the end.

| host | command | result |
|---|---|---|
| delta | `zig fmt --check build.zig zigbuild` (pkg env, 0.17.1; a misformatted file fails it); `bash -n`; `shellcheck -S warning` 0.11.0 of recipe/build.sh and scripts/conda-consume.sh, new and base | ok; 0 warnings both |
| delta | `rattler-build build --render-only`, six subdirs, new against base (73676a7) | same outputs, plus r-zig-tcltk on win-arm64 (7 → 8); no build string changes; r-zig-recommended runs on `llvm-openmp >=23.1.5 zig_*`; linux-64 `overlinking_behavior: error`, the others the default; allowlist: linux 10 names (build-tools 7), osx 3, win 5; r-zig-build-tools' block has no allowlist off linux |
| delta | `--render-only --with-solve`, build and host platform win-arm64, new and base | both solve; identical build strings; r-zig-tcltk runs on `tk 8.6.*` (the staging host's solve is not in the output: pixi.lock's `tk-8.6.13-hdbd296b_4` in the full, pkg and wheel envs is the evidence, :1197, :2699, :4059) |
| delta | `pixi run -e pkg conda-package` (linux-64) | exit 0, seven outputs, all tests pass; 0 "Overlinking against" (build 14: 71); 70 allow-list skips: glibc 51, `libR.so` 13 + `lib/R/lib/libR.so` 1, `libRblas.so` 3, `libRlapack.so` 2. In the recipe test: CT1 `rzigc_0.1_R_x86_64-pc-linux-gnu.tar.gz`, CT2's fresh loads. Build strings equal build 14's CI artifacts (job 141401067938) |
| delta | SF8 bite: a copy of the recipe without `**/libpthread.so.0` in the top-level list, conda-package | fails: `linking check error: Overlinking against: libpthread.so.0 (file: "lib/R/lib/libR.so")` |
| delta | `pixi run -e pkg conda-consume`, plain, then with `R_ZIG_ENV_RPATH=origin RZIG_PRINT_ARGV=1 RZIG_KEEP_ROOT=1 R_ZIG_C_STD=c89 ZIG_LIB_DIR=/nonexistent MAKEFLAGS=X=1 R_ZIG_CONFIGURE=1 RZIG_OS=windows R_ZIG_NO_PREFLIGHT=1 R_ZIG_PKG_BUILDER=make RZIG_TRACE=1` exported | both exit 0, seven environments (CT1 line in the toolchain env) |
| delta | the edited tests against universe's linux-64 `_13` (scratch pixi workspace) | test-compilers, -build-tools, -extras, -toolchain pass (CT1, CT2 through build 13's `-f` Rscript); test-preflight.R stops at `tools:::.rzig_on`, build 14's (TF3) |
| delta | the same with the hostile list above; base tests too | new four pass; base test-compilers.R fails ("rzigc: not installed through rzig build's tier 1"), base test-toolchain.R fails (a dry run: "rzig build: cannot copy .../rzigc.so") |
| delta | test-extras.R from `sp ace/`, absolute and relative, `RZIG_PRINT_ARGV=1` exported, `_13` | pass both |
| delta | CT2 bite: lib-make's `rzigc.so` deleted after `make_ref`, `_13` | base passes its check; new fails: "rzigc does not load from .../lib-make" |
| delta | wheel path: `pixi run -e minimal build`, `-e minimal toolchain`, `-e wheel wheel`, `-e wheel wheel-test` | exit 0; test-preflight.R through the wheel's Rscript (`--file=`) finds test-env.R. wheel-test.sh runs under `env -i`, so a caller's settings never reach it (a hostile run is the same, exit 0) |
| delta | `pixi run -e minimal verify-tree`; then base 73676a7 minimal build + verify-tree; new slim build + verify-tree + smoke | verify-tree fails on new and base alike: `base.rdx` names `~/.local/share/R/linux-64-zig/4.6` (TF1, not this lane); smoke passes |
| delta | new slim build with `R_LIBS_USER` naming a missing directory, then verify-tree | exit 0, the whole tree verified (rpaths relative, DT_NEEDED bare, glibc 2.17, CPU baseline) |
| delta | T1, F4 repeated independently: R 4.6.2's init.c, tcltk.c, tcltk_win.c with zig 0.17.1 `-target aarch64-windows-gnu -DHAVE_CONFIG_H -DWin32`, win-slim's config.h with `#define HAVE_TCLTK 1` (tcltkConfigH's change), against `tk-8.6.13-hdbd296b_4` (win-arm64, `micromamba --platform win-arm64`); linked `-lR` (a `zig dlltool -m arm64` import library of the 48 R symbols the link needs) `-ltcl86t -ltk86t -luser32` | compiles and links: `tcltk.dll` PE32+ ARM64, imports R.dll, tcl86t.dll, tk86t.dll, USER32.dll, KERNEL32 and the UCRT; exports `R_init_tcltk` (`test/t1-cross/`) |
| delta | qemu probe: `python:3.12-slim`, a 3e6-term loop, amd64 against arm64 | 0.20 s against 38.69 s (about 190 times): linux-aarch64 conda-package is CI-only (F6) |
| docker linux/arm64 (delta) | universe's linux-aarch64 `_13` (slim, extras, recommended, tcltk, build-tools) installed natively (`micromamba create --platform linux-aarch64`); `readelf -d` of every ELF file, each NEEDED against the package's files, its run dependencies and the new allowlist | every name covered except r-zig-recommended's `libomp.so` (llvm-openmp, not a run dependency in `_13`), which SF3 adds: 0 expected (I) |
| docker linux/arm64 (delta) | aarch64 Rscript (`-f`) under qemu: a probe sourcing test-env.R from `sp ace/`, absolute and relative, `RZIG_PRINT_ARGV=1 R_ZIG_ENV_RPATH=origin` exported; test-extras.R from `sp ace/` | pass all |
| omicron (osx-arm64) | `pixi run build` (R's tarball from delta, sha256 checked: LuLu blocks the fetch tool in the project's zig cache), verify-tree, smoke | all exit 0; verify-tree "relative install names" |
| omicron (osx-arm64) | `otool -D`/`-L` of R's 12 package and module objects, against build 14's standalone (run 46319705915) | every id is the file name (was `@rpath/libpkg_<x>.dylib`, `libmod_<x>.dylib`); cairo.so names 9 libraries (was 32: libffi, fribidi, graphite2, libintl and pixman gone, TF2); lapack.so drops libRblas and libomp |
| omicron (osx-arm64) | a runtime script (`b15/lanes/recipe/test/mac-runtime.R`): png, svg and cairo_pdf through cairo.so; solve, det, svd, qr, eigen, chol; lm, loess; libcurlVersion and url(); every base package with compiled code; mclapply | pass; the tree copied elsewhere and run with `env -i` draws and solves too |
| omicron (osx-arm64) | `pixi run -e pkg conda-package` | exit 0, seven outputs, all tests pass; 0 "Overlinking against" (build 14: 38); 19 allow-list skips (`@rpath/libR.dylib` 13, `@rpath/libRblas.dylib` 3, `@rpath/libRlapack.dylib` 2, `lib/R/lib/libR.dylib` 1); CT1 `rzigc_0.1.tgz`; build strings equal build 14's (job 141401068000) |
| omicron (osx-arm64) | conda-consume, plain and with the hostile list | both exit 0, seven environments |
| omicron-rosetta (osx-64) | `pixi run --frozen --platform osx-64` build, verify-tree, smoke, otool, the runtime script (zig and all 12 objects x86_64) | all pass; the same ids and load commands as osx-arm64 (TF4: how the env was made) |
| omicron-rosetta (osx-64) | `pixi run --frozen --platform osx-64 -e pkg conda-package` | exit 0, seven outputs, all tests pass; 0 "Overlinking against" (build 14: 38); the same 19 skips; CT1 `rzigc_0.1.tgz`; build strings equal build 14's (job 141401068080) |
| omicron-rosetta (osx-64) | conda-consume (`--frozen --platform osx-64`) | exit 0, seven environments (CT1 `rzigc_0.1.tgz`) |
| omicron-rosetta (osx-64) | the edited test-toolchain.R and test-compilers.R against universe's osx-64 `_13` (R `x86_64-apple-darwin`), plain and with `RZIG_PRINT_ARGV=1 R_ZIG_ENV_RPATH=origin R_ZIG_C_STD=c89 RZIG_KEEP_ROOT=1` (+ `MAKEFLAGS=X=1` for compilers) | pass all (CT1 `rzigc_0.1.tgz`, CT2's four fresh loads); a first test-compilers.R run in the toolchain env failed, a harness error (that env has make, the test asserts none) |
| kappa (win-64) | `pixi run -e pkg conda-package` under the heavy lock (07:50-08:31Z; queued from 03:11Z behind lanes wheel, stress, release and native), with a decoy directory first on PATH holding build 14's R.dll and Rblas.dll (`where`: both there, Rlapack.dll not found), as the runners' CRAN R | exit 0, eight outputs, all tests pass; 0 "Overlinking against" (build 14's job 141401068078: 38); 32 allow-list skips: 30 absolute paths (`C:\Users\admin\rz-b15-recipe\decoy\R.dll` 26: slim 12, recommended 13, tcltk 1; `...\Rblas.dll` 4) and the bare `Rlapack.dll` 2 (recommended): the `**/R.dll` globs match both forms (SF4, D-O1 a). mgcv's libomp.dll passes as llvm-openmp's. test-win.R: "conda R OK", no tcltk package in the base; tcltk: "Tcl 8.6.13; Tk up"; CT1 `rzigc_0.1.zip` with R CMD's zip `...\bin\toolchain\usr\bin\zip.exe`. Build strings equal build 14's |
| kappa (win-64) | conda-consume, plain, then with `R_ZIG_ENV_RPATH=origin RZIG_PRINT_ARGV=1 RZIG_KEEP_ROOT=1 R_ZIG_C_STD=c89 ZIG_LIB_DIR=C:\nonexistent MAKEFLAGS=X=1 R_ZIG_CONFIGURE=1 RZIG_OS=linux R_ZIG_NO_PREFLIGHT=1 R_ZIG_PKG_BUILDER=make RZIG_TRACE=1 R_ZIG_NATIVE_TOOLS=1 CMAKE_GENERATOR=Ninja R_CUSTOM_TOOLS_PATH=C:\nonexistent` set | both exit 0, eight environments (test-win.R, preflight, compilers, build-tools, extras, toolchain with CT1's zip.exe line, recommended, tcltk, native-tools) |
| kappa (win-64) | the edited test-toolchain.R against universe's win-64 `_13` (scratch pixi workspace; light, no heavy lock) | CT2's fresh load from lib-make passes; CT1 bites as designed: build 13's env has no zip.exe (`where /R` finds none), so `R CMD INSTALL --build` exits 0 with no archive and the test stops: "R CMD INSTALL --build made , not ^rzigc_0[.]1[.]zip$" |
| kappa (win-64) | a probe sourcing test-env.R from `rz-b15-recipe\sp ace\rec\`, absolute and relative path, `RZIG_PRINT_ARGV=1 R_ZIG_NATIVE_TOOLS=1` set, `_13` | pass both: Windows' Rscript passes `--file=` with the space as is |
| CI only | linux-aarch64 and win-arm64 conda-package and conda-consume (overlinking count, CT1, CT2, test-win.R and test-tcltk.R on windows-11-arm: T1's runtime) | not run here |

### Findings (test stage)

- **TF1 V (not this lane: rzig's bootstrap).** A build on a machine where
  R's default user library exists bakes its path into `base.rdx`:
  delta's `~/.local/share/R/linux-64-zig/4.6` (made 2026-11-30 03:46Z,
  empty; I: by another lane's wheel run, as the wheel's Rprofile.site
  creates R_LIBS_USER) made verify-tree fail the minimal and slim trees,
  base 73676a7 the same. The same slim build with `R_LIBS_USER` naming a
  missing directory verifies clean, so the bootstrap's R runs take
  R_LIBS_USER from etc/Renviron's default (I: `.libPaths()`' closure
  state is saved in base's lazy-load database). Fix for lane rzig
  (bootstrap, RV6): run the bootstrap with `R_LIBS_USER` (and
  `R_LIBS_SITE`) naming a path that does not exist. I: conda-package and
  the CI runners have no such directory, so they are not affected. The
  same on kappa (lane release's verify-tree of its default build there,
  2026-11-30): `Library/lib/R/library/base/R/base.rdx` names
  `C:/Users/admin/AppData/Local/R/win-64-zig/4.6`.
- **TF2 V (SF7).** `dead_strip_dylibs` drops every dylib an object calls
  nothing from, not only the five of the build-14 warnings: cairo.so
  (32 libraries, now 9: libR, libSystem, cairo, fontconfig, gobject,
  pango, pangocairo, png16, libobjc) also drops AppKit,
  ApplicationServices, Carbon, CoreFoundation, Foundation, libomp, glib,
  gio, gmodule, harfbuzz, harfbuzz-gobject, expat, freetype, iconv,
  pcre2, pangoft2, libz and libresolv; lapack.so drops libRblas and
  libomp. All of them load and
  work (the runtime rows, osx-arm64 and osx-64). One effect on the
  standalone tree: vendor-libs.sh now copies 40 dylibs, not 41 (build
  14's osx-arm64 archive): `libharfbuzz-gobject.0.dylib` was named only by
  cairo.so; nothing in the tree needs it and no file of the repo names it.
- **TF3 V.** test-preflight.R cannot run against build 13
  (`tools:::.rzig_on` is build 14's; base's test-preflight.R:190 has the
  same call), so its D3 `-f` path is shown by the other tests and the
  probes, its `--file=` path by the conda and wheel runs.
- **TF4 V (method).** On omicron, pixi 0.84.2 installs the lock's
  osx-arm64 section with `pixi run --frozen`, and also after the
  workspace's `platforms` is set to `["osx-64"]` (the lock is still
  satisfied, so nothing re-solves): the first two "osx-64" builds here
  were arm64 (`lipo -archs`). `pixi run --frozen --platform osx-64` on the
  unchanged pixi.toml installs the lock's own osx-64 section (zig
  `Mach-O 64-bit executable x86_64`); the osx-64 rows use it.
- **TF5 V (RC1).** The build-14 win-64 job's 38 warnings split 18
  r-zig-slim, 19 r-zig-recommended, 1 r-zig-tcltk by the warned file's
  path; win-arm64's 37 as 18 and 19; every class in the six jobs maps to
  D1, SF5, SF6, SF7 or llvm-openmp (`ci14-overlinking/`).

### SF8 after the test stage

Measured at 0 "Overlinking against" locally: linux-64 (delta),
osx-arm64 (omicron), osx-64 (omicron-rosetta) and win-64 (kappa, with
R's DLLs resolving on PATH as on the runners). That is D-O3 a's
condition (delta, kappa and omicron at 0) for these four subdirs.
linux-aarch64 is 0 by the static check (I) and win-arm64 has the same
classes as win-64 (TF5). Not changed in the test stage (no test
failed, and D2 names CI legs): integration or the CI wave widens the two
conditions to these four subdirs now, or writes `error` once
linux-aarch64 and win-arm64 read 0 in CI.

Closed in the review stage (2026-11-30, R1): `error` on every subdir
(D2 a, revised), with conda-package re-run under it on delta, omicron
and omicron-rosetta; kappa's re-run never got the heavy lock (section
"Review and fix stage").

## Review and fix stage (2026-11-30)

An independent review of the worktree (the implementation and its test
stage) reported R1 (medium) and R2-R6 (low), and no high-severity
defect. Each was checked against the code before acting.

| id | verdict | evidence | action |
|---|---|---|---|
| R1 | confirmed | recipe.yaml's two `overlinking_behavior` lines (top level, r-zig-build-tools) were `error` on linux-64 only, while the comment above the first said "an error ... on each subdir measured at no warning", and the test stage had measured 0 on linux-64, osx-arm64, osx-64 and win-64: D-O3 a's condition | fixed: `error` on every subdir in both blocks; the comment and the "Build 15, recipe lane" note say so (D2 revised, with options) |
| R2 | record gap confirmed; code kept | the R names are in the top-level list, so r-zig-compilers, -extras, -toolchain and (Windows) -native-tools take them too, which D1 did not say; the first three ship no file (`files: []`), every output pins r-zig-slim exactly, and in the test stage the names matched files of slim, recommended and tcltk only | D1 gains its scope, options (i) ★ every output and (ii) the three outputs only, with the reason |
| R3 | confirmed | README.md:120-121 ("every platform but win-arm64, where conda-forge has no Tk 8.6") was missing from the docs hand-off | added to "Text for other lanes" (docs), with a repo-wide grep (four places, all listed). README is not edited here: lane docs owns it after integration, and lane native edits it too |
| R4 | confirmed | r-zig-recommended's comment said its libomp is r-zig-slim's, while the change names llvm-openmp as its own run dependency (SF3, F1) | reworded: libR, Rblas and Rlapack are r-zig-slim's (the exact pin); mgcv's libomp is llvm-openmp's, named directly |
| R5 | confirmed | Items said T1 "done (CI proves the runtime)"; nothing ran on win-arm64, and test-win.R now asserts tcltk there | T1: "implemented; runtime unverified (CI windows-11-arm)" |
| R6 | confirmed (integration) | test-env.R:21 cites patch 0018, which lane native deletes (ND-D1 a), leaving no reader of `R_ZIG_NATIVE_TOOLS`; native's test-build-tools.R and test-msys2-tools.R add `R_ZIPCMD` to their unset lists | "Text for other lanes", integration with lane native. test-env.R is unchanged here: on this lane's base patch 0018 exists and reads the variable (`grep -c` gives 10 lines in the patch) |

### Tests (review and fix stage)

The worktree after the fixes (recipe.yaml's two `overlinking_behavior`
lines and three comments; no other code change), pixi.lock
`0b512c3435b4` on every host (sha256 checked). Evidence: `b15/lanes/recipe/fix/`
on gamma, per host.

| host | command | result |
|---|---|---|
| delta | YAML parse of recipe.yaml; `zig fmt --check build.zig zigbuild` (pkg env, 0.17.1); `bash -n` and `shellcheck -S warning` 0.11.0 of recipe/build.sh and scripts/conda-consume.sh, new and base | ok; 0 warnings both |
| delta | `rattler-build build --render-only`, six subdirs, new against base 73676a7 | every output of every subdir renders `overlinking_behavior: error`; same outputs as base plus r-zig-tcltk on win-arm64; no build string changes (the test stage's strings) |
| delta | `pixi run -e pkg conda-package` (linux-64) | exit 0 (09:00Z), seven outputs, "all tests passed" seven times; 0 "Overlinking against", 0 "linking check error"; 70 allow-list skips as in the test stage (glibc 51, `libR.so` 13 + `lib/R/lib/libR.so` 1, `libRblas.so` 3, `libRlapack.so` 2); CT1 `rzigc_0.1_R_x86_64-pc-linux-gnu.tar.gz`; build strings as build 14's |
| delta | `pixi run -e pkg conda-consume`, plain, then with the test stage's 11 hostile variables | both exit 0, seven environments |
| omicron (osx-arm64) | `pixi run --frozen -e pkg conda-package`, then conda-consume | exit 0 (09:02Z), seven outputs, "all tests passed" seven times; 0 "Overlinking against", 0 "linking check error"; 19 allow-list skips as in the test stage (`@rpath/libR.dylib` 13, `@rpath/libRblas.dylib` 3, `@rpath/libRlapack.dylib` 2, `lib/R/lib/libR.dylib` 1); CT1 `rzigc_0.1.tgz`; build strings as the test stage's (slim `ha6b6fea_14`, toolchain `h67a8f2a_14`, the others `ha177156_14`). conda-consume exit 0, seven environments |
| omicron-rosetta (osx-64) | `pixi run --frozen --platform osx-64 -e pkg conda-package` (rattler-build `Mach-O 64-bit executable x86_64`), then conda-consume the same way | exit 0 (09:18Z), seven outputs, all tests pass; 0 "Overlinking against", 0 "linking check error"; the same 19 skips; CT1 `rzigc_0.1.tgz`; build strings as the test stage's (slim `h9825941_14`, toolchain `hb55720a_14`, the others `h701b550_14`). conda-consume exit 0, seven environments |
| kappa (win-64) | conda-package with build 14's R.dll and Rblas.dll first on PATH (the test stage's decoy, from the 73676a7 standalone archive), then conda-consume, under the heavy lock | not run: queued from 08:55Z to 13:56Z and never got the lock (held in turn by lanes native, blas (I, by its directory's times), rzig and native again, each retaking it within seconds of a release; the retry went from 3 min to 30 s to 5 s). Stopped, scratch deleted, the lock never taken. What it would show: the test stage's 0 "Overlinking against" on win-64 with this recipe under `error`, which by the switch's nature passes (an error is raised only for a warning that exists); the windows-latest conda-package leg runs it (Open) |
| delta | the commit split (COMMITS.md): steps 2 and 4's recipe.yaml rendered for linux-64, win-arm64 and osx-arm64; R parse (conda-forge r-base 4.5) of step 2's test-toolchain.R, the final one and test-env.R | all render (step 2: seven outputs; step 4: eight on win-arm64; overlinking the default in both, `error` from step 5); all parse |

### Findings (review stage)

- **RF1 V (hosts, not this lane's code).** kappa's heavy lock can starve
  a waiter: from 08:55Z to 13:56Z it passed from lane native to blas
  (I), rzig and native again, each time to a lane that took it within
  seconds of the release (the lock directory's creation time moved
  09:24Z, 10:42Z; owner files `b15-rzig`, `b15-native`), while this
  lane's waiter retried every 3 min, then 30 s, then 5 s. DECISIONS'
  rule ("wait and retry every few minutes") has no queue. A fix for the
  next wave: a FIFO (a waiter writes `rz-b15-queue\<time>-<lane>`, and
  the oldest entry takes the lock), or the main session schedules the
  kappa jobs.
- **RF2 V (method).** `rattler-build --render-only` on delta for osx-64
  and osx-arm64 gives other build strings than the native builds on
  omicron (osx-64 slim `h1e72d05_14` rendered, `h9825941_14` built;
  osx-arm64 `hba28f0e_14` against `ha6b6fea_14`), for new and base
  alike. The native builds' strings are the ones the test stage matched
  to build 14's CI artifacts. So a cross-render compares new against
  base only; a check against CI's strings needs a build (or render) on
  the subdir's own platform. Cause not looked into.

## Text for other lanes

- docs (README.md:120-121 says r-zig-tcltk is on "every platform but
  win-arm64, where conda-forge has no Tk 8.6" (review R3); README.md:322
  and :331 say "not on win-arm64"; RELEASE.md:69-70 counts "six on
  win-arm64 (no r-zig-tcltk there)"): r-zig-tcltk is on all six subdirs
  from build 15, against conda-forge's win-arm64 tk 8.6.13, so win-arm64
  has as many outputs as win-64. V: a grep of every file outside the
  branch records for a line with arm64 or aarch64 and tcltk, tk, Tcl/Tk,
  tcl86 or tk86 finds these four places only, besides pixi.lock's tk
  URLs, the zigbuild configs' configure lines and this lane's own
  comments; recipe.yaml:317-321 is the build-13 history paragraph,
  correct as history.
- docs (index): `.github/devdocs/README.md` gains the row
  `| \`b15-recipe/\` | Build 15's recipe lane: rattler-build's linking
  check at zero (R's and glibc's libraries allowed, overlinking an
  error), macOS install names, the recipe tests' one environment reset,
  R CMD INSTALL --build in the tests, r-zig-tcltk on win-arm64 |`.
  Not added here: lanes release and stress already edit that table in
  two different ways; integration picks one.
- native-default (ND-9): test-msys2-tools.R (lane native's tree has it
  now, with its own unset list at :15-17) sources test-env.R (the line
  the six tests start with) and lists it in its output's `files:
  recipe:`; test-env.R already resets `R_CUSTOM_TOOLS_PATH` and
  `CMAKE_GENERATOR`, which it then sets.
- release (SR3's expected file list, SR7): win-arm64 now has
  r-zig-tcltk, so it has the same outputs as win-64.
- integration: recipe.yaml's "Build 15, recipe lane" lines go into the
  `14 → 15` paragraph with the bump.
- integration with lane native (review R6; V: `git status` and grep of
  wt/b15-native, 2026-11-30). Native edits the same six test files,
  conda-consume.sh, recipe.yaml, build.sh and build.zig, and adds
  recipe/test-msys2-tools.R.
  - Each test keeps its single `source(...test-env.R)` line in place of
    a `Sys.unsetenv()` list; native's test-build-tools.R:30 and
    test-msys2-tools.R:17 add `R_ZIPCMD` to their lists (test-build-tools.R
    :26 gives the reason: it names another zip): it goes into test-env.R
    with that reason, and test-msys2-tools.R sources test-env.R and lists
    it in `files: recipe:`. Native's PATH changes in those files stay.
  - Native deletes patch 0018 (ND-D1 a), and nothing in its tree reads
    `R_ZIG_NATIVE_TOOLS` any more (only comments: test-native-tools.R:3,
    patch 0009's comment, recipe.yaml's build-14 history). With its
    reader gone, test-env.R's `R_ZIG_NATIVE_TOOLS` (the list entry and
    the line citing patch 0018, test-env.R:21) goes too (ND-16).
  - Native does not touch `dynamic_linking`. Its new r-zig-msys2-tools
    (no files) takes the top-level block; r-zig-build-tools keeps its own
    block with `overlinking_behavior: error` and glibc's names (F2: an
    output's block replaces the top level's whole). The critic's "SF8
    must see the final output set" is the build-15 CI wave, every leg
    with SF8 on (D2 a); build 14's zig-built Windows tools (native set,
    zip) gave no warning (TF5), so their move into r-zig-build-tools is
    expected at 0 (I).
- main session (hosts): RF1, kappa's heavy lock has no queue, so a
  waiter can starve; this lane's kappa re-run was dropped for it.
- rzig (bootstrap, RV6): TF1, the user library's path in `base.rdx` when
  `~/.local/share/R/<plat>-zig/<ver>` exists on the build machine; the
  bootstrap's R runs need `R_LIBS_USER` (and `R_LIBS_SITE`) set to a
  missing path. Reproduced on base 73676a7 (delta, 2026-11-30).

## Open (for the build-15 CI wave)

- SF8 on the CI legs: every conda-package leg runs with
  `overlinking_behavior: error` (D2 a). linux-aarch64 and win-arm64 meet
  it there first (r-zig-tcltk's first win-arm64 build among them), and
  win-64's leg is its first run there under `error` (kappa's re-run in
  the review stage did not get the heavy lock; the test stage read 0
  there). A failing leg prints `linking check error: Overlinking against: <lib>
  (file: "<file>")`: allow the class or add the run dependency, or fix
  the link; the fallback is `ignore` on that subdir (D2 b).
- SF6/SF7 on a real macOS build: done locally in the test stage
  (osx-arm64 and osx-64: verify-tree, smoke, otool, the runtime script,
  conda-package at 0 warnings); the macOS legs repeat it. A release
  check could add `otool -D` of stats.so.
- TF1 (the user library's path in `base.rdx`) is lane rzig's: a local
  verify-tree on a machine with `~/.local/share/R/<plat>-zig/<ver>` fails
  until the bootstrap clears `R_LIBS_USER`.
- T1's runtime: windows-11-arm's conda-package leg (r-zig-tcltk's
  test-tcltk.R, r-zig-slim's test-win.R) and conda-consume's tcltk env.
- The Windows globs against a CRAN R on PATH (absolute paths): shown on
  kappa with a decoy directory (test stage); the windows-latest and
  windows-11-arm legs, whose runners have a CRAN R, repeat it.

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-recipe) put this lane second in the series, after lane rzig
(series 002-013). Series 014-019 are this lane's six commits, one each,
with COMMITS.md's messages.

- **V (gamma).** COMMITS.md's staging commands, run into a lane index
  from 73676a7 (no commit), give six trees; the last equals the
  worktree's files.
- **V (gamma).** Commit 1 met lane rzig's `soStub` (RV8), added at the
  same place, after `addSharedLib`: both kept, `macShlib` first (beside
  `addSharedLib`, whose objects it sets), then `soStub`. The four call
  sites applied unchanged. Commits 2 to 6 applied with `git apply -3`
  and no conflict; commit 4's test-win.R took rzig's iconvlist line in
  the three-way merge (no arm64 branch, the iconvlist check kept).
- **V (omicron).** F5 and TF2 name scripts/vendor-libs.sh, which lane
  rzig replaced by zigbuild/tools/vendor.zig (RV7). vendor.zig copies the
  same closure (each copy's libraries until none is added; rzig
  F-RZ28). The merged tree's slim build on omicron (osx-arm64): build
  ("Applied the 18 patches"; R's tarball from delta, sha256 checked),
  verify-tree, smoke and test/mac-runtime.R pass; the 12 package and
  module objects have their file name as install name; cairo.so names 9
  libraries; lib/ holds 40 vendored dylibs, no libharfbuzz-gobject
  (TF2's count).
- **I.** TF1 (the user library in base.rdx) is lane rzig's series 008
  ("the bootstrap's R sees only R's own library"); not measured again
  here.
- **V (delta, lock 0b512c3435b4, unchanged).** On the merged tree:
  `pixi install --frozen` (default, pkg); `zig fmt --check build.zig`
  (0.17.1); `bash -n` and `shellcheck -S warning` 0.11.0 of
  recipe/build.sh and scripts/conda-consume.sh; recipe.yaml parses; the
  eight changed .R files parse (conda-forge r-base); `pixi run fetch`
  (18 patches); `zig build -l` for slim (8 steps, check among them);
  `pixi run rzig-test` (252/252, fetch 12/12, bootgate 5/5, vendor 4/4,
  check-test.sh 68 passed 0 failed). `--render-only` of the six subdirs
  against series 013: the same outputs plus r-zig-tcltk on win-arm64,
  no build string changed (the strings of this lane's own render),
  `overlinking_behavior: error` on every output. Series 014 to 017's
  recipes render for linux-64, osx-arm64 and win-arm64 (seven outputs,
  eight on win-arm64 from 017; overlinking the default before 018).
- **V (delta).** `pixi run -e pkg conda-package` (linux-64), private
  rattler cache (MF1): exit 0, seven outputs, "all tests passed" seven
  times, 0 "Overlinking against", 0 "linking check error"; 70 allow-list
  skips as in the review stage (glibc 51, `libR.so` 13 +
  `lib/R/lib/libR.so` 1 (tcltk.so, now linked against rzig's stubs),
  `libRblas.so` 3, `libRlapack.so` 2); r-zig-slim's one-liner with
  rzig's iconvlist check; CT1 `rzigc_0.1_R_x86_64-pc-linux-gnu.tar.gz`,
  CT2's fresh loads; tcltk "Tcl 8.6.13". Build strings as this lane's.
  `pixi run -e pkg conda-consume`: exit 0, seven environments.
- **MF1 V (delta; method, every lane).** conda-package's test phase can
  test another build's package. The first run took each output from the
  shared rattler cache by file name ("Collecting tests from
  '~/.cache/rattler/cache/pkgs/r-zig-slim-4.6.2-h3e03716_14'"): r-zig-slim's
  test there had no iconvlist line, while the built package's
  info/tests/tests.yaml has it. The file name is the same for every
  lane's build (number 14, and a build string from the variant only), so
  an earlier lane's extraction answered. conda-consume (pixi) checked
  the hashes and extracted the new packages again (the cache entries'
  times fall in its run). With `RATTLER_CACHE_DIR` naming a new
  directory the tests were collected from fresh extractions. The linking
  check runs on the files being packaged, so its counts hold either way;
  a conda-package test row on a shared host (delta, omicron, kappa)
  shows the package built then only with a private cache (I: this
  lane's Test stage rows ran with shared caches; their CT1 lines show at
  least test-toolchain.R was this lane's).
- The lane's notes for other lanes and the CI wave ("Text for other
  lanes", "Open") are in MERGE-LOG.md, "Deferred to Fixups"
  (merge-recipe), with their owners.
- **Bump (integration, 2026-11-30).** The lane's note above `number:`
  ("Build 15, recipe lane") is merged into recipe.yaml's `14 → 15`
  entry, and the number is 15 (MERGE-LOG.md, section "bump").

## Next wave: no MSYS2 at build time (user decision 5 a, 2026-12-01)

FX-4 (b15/integration, fixups) asked whether the conda build should
stop using MSYS2's m2 packages now. The user's answer 5 a: in the next
wave, by approach A, one Zig entry, `zig build conda`, that reads
rattler-build's variables and does what recipe/build.sh, zig-build.sh,
zig-toolchain.sh, zig-recommended.sh and env.sh's recipe part do today
(make from this recipe's own toolchain build; the licence copy with
std.json), one script line on all six subdirs, and no m2 package in the
recipe. Until then recipe.yaml keeps its m2 build dependencies (build
time only: no package ships an m2 file or depends on one), and the dev
env's m2 packages and their bash scripts stay until a later step.
Recorded here as the decision asks (final review PKG-11).

## Files

recipe/recipe.yaml, recipe/build.sh, recipe/test-env.R (new),
recipe/test-{preflight,compilers,build-tools,extras,toolchain,native-tools,win}.R,
scripts/conda-consume.sh, build.zig (macShlib and its four call sites),
this record. Outside the repo: the proposed commits in
`b15/lanes/recipe/COMMITS.md`, with `commits/` (three patches and the
tools that cut and check them, D8).
