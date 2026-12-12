# chore-release-16: publish build 16

Build 16 goes to universe as `_16`, conda only, from main after this
release PR. The recipe on main (cba6cf3, the merge of PR #76) is
already number 16, and universe's newest is `_15`, so there is no
bump. `_16` carries build 16's waves and build 17's changes (below):
build 17 was never published under its own number.
Lock d969c757c8f1 (pixi.lock's sha256, on cba6cf3 and on this PR).
Build 15 was published on 2026-12-07 from a030ea4
(chore-release-15/PLAN.md).

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| R16-D1 | the number | **(a) publish as `_16` with no bump: the recipe on main is 16, universe's newest is `_15`**; (b) bump to 17 first | user, 2026-12-11 |
| R16-D2 | the channels | **(a) universe (conda) only; the GitHub Release and PyPI after RELEASE.md's one-time setup, as build 15 (B16-D75)**; (b) every channel now | user, 2026-12-11 |
| R16-D3 | the order | **(a) the release PR now, the repro and stress runs after the release**; (b) the stress gate and the probe before the merge (RELEASE.md Before 1) | user, 2026-12-11 |
| R16-D4 | the CRAN snapshot (RELEASE.md Before 7) | **(a) Posit Package Manager's 2026-12-10**, the last full day with a snapshot (2026-12-11, today, answers too; a date with no snapshot answers 404) | implementer default, 2026-12-11 |

R16-D3 is a deliberate exception to RELEASE.md Before 1: the stress
gate's four dispatches and the Windows on ARM probe run on main after
the publish, by the user's choice. The release PR still takes the
`full-ci` label (build-r's full tier, the conda-zig gate,
conda-package).

## What `_16` carries

From main's log since build 15's publish commit a030ea4 (V,
`git log a030ea4..cba6cf3`: 7 pull requests, 57 commits besides
the merges). recipe/recipe.yaml's `15 → 16` entry lists the changes to the
conda packages, build 17's since this PR (R16-F2); the b17-* records
have the details.

Build 16:
- PR #62 (b16-wave-a, 2026-12-07): flang-zig 23.1.5 build 1 on every
  platform, whose macOS build folds libm intrinsics again (b16 T1;
  build 15's Fortran known issue); foldconst and foldconst77 expect ok
  on macOS; the SIGPIPE trap and watcher behind R_ZIG_ERRTRAP_DIR (b16
  T4).
- PR #72 (b16-bump, 2026-12-07): the build number 16 and build 15's
  publish record; libRblas as a BLAS dispatcher written in Zig,
  R_ZIG_BLAS, the openblas flavor removed (b16 T7); export lists for
  libRblas, libRblas-ref and libRlapack (T3); rzig's Mach-O bind addend
  check (T2); the Liberation fonts for R's generic names,
  R_ZIG_SYSTEM_FONTS (T8); zig-libs first on linux and macOS,
  R_ZIG_ENV_LIBS, linux C++ on zig's libc++, the CA order of patch
  0011 (T9); Windows R CMD finds gcc, g++ and ar by name (B16-D57);
  `zig build fetch` stops at a proxy (B16-D67); the stress suite's
  lists, dated snapshots, binary output and source cache (T5, T6);
  build 16's CI tiers (b16-ci); GNU make from mirrors.kernel.org with
  retries; r-zig-native-tools dropped (ND-D2, B16-D78).
- PRs #64 and #71 (feat-just-works, 2026-12-07 and 2026-12-10): the
  compat lists and the Windows results for the top 550 compiled
  packages; compat/binary.R, binary packages that a second build at
  the same path reproduces byte for byte. Not in the conda packages.

Build 17:
- PR #74 (b17-repro, 2026-12-09): R's code and help databases hold no
  build directory (patch 0023, B16-D79) and R's own library no build
  time (patch 0024, fetch.zig); rzig's mixed-runtime warning names
  every libstdc++ library; the build tools' sources (make, zip,
  busybox, pkgconf) as noarch `r-zig-source-*` packages on universe,
  published by sources.yaml (B16-D76, B17-D1).
- PR #75 (b17-winac, 2026-12-10): ND-8, autoconf configure scripts on
  Windows with no settings: busybox's `uname -s` answers MINGW64_NT
  (patch 0005), an R-shipped etc/config.site and PATH_SEPARATOR `;` in
  Rcmd_environ; the toolchain build takes the build tools' sources
  from the env.
- PR #76 (b17-oner, merged 2026-12-12 02:04 UTC): one R. On linux and
  macOS R links libs-zig-pixi's static zig-* archives: no conda-forge
  library in R's binaries but libomp; libR exports R's API only; rzig
  gives a bare -l its archive's closure and adds the archives a link
  lacks; licence records for every linked archive, in the trees and in
  r-zig-slim's info/licenses; CI fixes OF28 to OF30 (zig-xz's xz on
  PATH, verify-bundle's TLS check, make-wheel's tree check). Windows
  is unchanged (conda-forge's DLLs).
- The libiconv 1.18 relock (b17-oner D11, D12, OF27; in PR #76): the
  lock moves only zig-libiconv, 1.17 _1 to 1.18 _0, on all six
  subdirs: libs' build with the extra encodings and a fixed UTF-8-MAC
  encoder; iconvlist() has 672 names again, as conda-forge's libiconv
  gave R through build 15.

## Before (RELEASE.md "Before")

Checked 2026-12-11 on main cba6cf3 (a fresh detached worktree) and on
this PR's change.

| item | check | result |
|---|---|---|
| 1 | the release PR with `full-ci`; the stress gate and the Windows on ARM probe | the PR's CI: open. The stress gate and the probe run after the release (R16-D3) |
| 2 | universe's newest is `_15` on every subdir | go (V, each subdir's repodata.json): r-zig-* at `_15` only; seven on linux-64, linux-aarch64, osx-64, osx-arm64, eight on win-64 and win-arm64 (r-zig-native-tools); no `_16`. The recipe's number 16 is the next |
| 3 | `pixi lock --check` | go (V, pixi 0.86.0): up to date; sha256 d969c757c8f14b83e2cc9654d4e4c51d0b33602c837a621e8eb70e30ec8c6caf |
| 4 | the publish preflight | go: disk (gamma's work disk 7.4 TB free; omega 473 GB); lockfile (item 3); no gitignored recipe inputs (`git status --ignored` lists nothing; the recipe's `path:` sources scripts, build.zig, zigbuild and LICENSE are tracked). No token check: hosted CI publishes through OIDC |
| 5 | the tag v4.6.2-16 is free | go (V): `gh release view v4.6.2-16` says "release not found"; `git ls-remote --tags origin v4.6.2-16` prints nothing. The PyPI names: not checked (R16-D2) |
| 6 | the rehearsal | planned: a build.yaml dispatch on main without CONDA_PUBLISH after the merge (Publish 1); release.yaml's rehearsal waits for the one-time setup (R16-D2) |
| 7 | the CRAN snapshot date | moved, 2026-12-05 to 2026-12-10 (R16-D4); contract, pkg-parity and hermetic below |

## The CRAN snapshot (RELEASE.md Before 7)

scripts/env.sh: `R_ZIG_CRAN` is
https://packagemanager.posit.co/cran/2026-12-10 (was 2026-12-05).
A HEAD request on `<date>/src/contrib/PACKAGES` answers 200 for
2026-12-09, 2026-12-10 and 2026-12-11 and 404 for a date with no
snapshot (V, 2026-12-11).

Run once on omega (linux-64, pixi --locked, lock d969c757c8f1, this
PR's tree, a private rattler cache; `install`, `toolchain`, `build`
first):

| task | time | result |
|---|---|---|
| contract | 226 s | pass (V): "Contract test passed (slim/linux)"; Rcpp, data.table, minqa, quadprog, the BLAS and LAPACK link, pak, ps, and the no-make runs (cppFunction, cpp11 through callr, pak's probe and install, a tier-2 package) OK; every source from cran/2026-12-10 (otel, Rcpp, data.table 1.18.6.1, minqa, quadprog, pak 0.11.2, ps, cpp11, callr, processx) |
| pkg-parity | 168 s | pass (V): "pkg-parity verified (linux/slim)"; cli, digest, quadprog, Rcpp and minqa give identical exports and rzig command lines through rzig build and make; R CMD SHLIB's nine shapes identical; the caches, tier 2 and tier 3 cases as expected; quadprog on the base alone with no make |
| hermetic | 9 s | pass (V): "tier 0/1 scenario OK"; R6 2.6.1 from cran/2026-12-10 |

Before them on the same copy: `pixi install --locked` 23 s,
`toolchain` 145 s, `build` 219 s, all pass. The run's copy was
removed afterwards. The run predates R16-F1 and R16-F2's fixes, which
change a README line and recipe comments only: not run again.

## Publish (RELEASE.md "Publish", N = 16, conda only)

For the user, in this order, with nothing but records and docs on main
in between:

```bash
# 1. merge the release PR (its full-ci run green), then the rehearsal:
gh workflow run build.yaml --ref main        # no CONDA_PUBLISH: run R0
# read R0: six conda-package jobs, 7 r-zig `_16` per subdir

# 2. conda
gh variable set CONDA_PUBLISH --body true
gh workflow run build.yaml --ref main        # run R
# when R is done, success or not:
gh variable delete CONDA_PUBLISH

# 3. universe on all six platforms
gh workflow run release-check.yaml --ref main \
  -f tag=v4.6.2-16 -f github=false -f conda=true
```

Not this release (R16-D2): Publish 4 to 12 (R_ZIG_RELEASE, the
GitHub Release, PyPI, L5).

## After (RELEASE.md "After"), still to do

1. universe has seven r-zig-* `_16` per subdir on all six (slim,
   compilers, build-tools, extras, toolchain, recommended, tcltk; no
   r-zig-native-tools from build 16).
2. release-check's conda leg, row by row, on six platforms.
3. macOS packages: every Mach-O file's minos 13.0.
4. The github and pypi legs, L5: not run (R16-D2).
5. This record gets the run ids, the date and the build strings; the
   recipe comment on number 16 gets the publish line; README's install
   section names build 16; the release table of
   `.github/devdocs/README.md` gets the row.
6. Only then may `_15` files be pruned from universe, if at all.

After the release, by the user's choice (R16-D3): the stress gate's
four dispatches and the Windows on ARM probe on main (RELEASE.md
Before 1, stress/README.md), and the repro dispatch; each result
table read row by row and recorded here.

## Findings

| id | tag | finding |
|---|---|---|
| R16-F1 | V | README.md said ND-8's uname change is "from build 17" (the Windows build tools paragraph); it ships in `_16`. Fixed in this PR: "from `_16`". |
| R16-F2 | V | recipe/recipe.yaml's `15 → 16` entry listed build 16's changes only; build 17's changes to the conda packages were in the b17-* records and the recipe's own comments. Fixed in this PR, before the publish: rattler-build embeds the recipe in each package, and RELEASE.md allows only records and docs on main between the run and the release. The entry now adds one R (the static zig-* archives on linux and macOS, their licence records), zig-libiconv 1.18, patches 0023 and 0024, busybox patch 0005 and Windows' etc/config.site. After 5 adds only the publish line. |
| R16-F3 | V | Posit Package Manager answers 200 for today's date (2026-12-11), a snapshot that may still change; the record takes the last full day (R16-D4). |
