# Developer records

One directory per branch, as [CONVENTIONS.md](CONVENTIONS.md) says. This
page is the map: which files are rules, which are the current work and
which are history.

## How to read this directory

- **Living documents** state what holds now. A change that makes one of
  them wrong corrects it in the same pull request.
- **Branch records** (`<branch>/PLAN.md`) state what a branch decided
  and found, at the date they give. After the branch merges they are
  history: they are not rewritten when a later branch changes the
  design, so they can name things that no longer exist. A closed item
  gets a dated note, not an edit of its text.
- A record cites another by its directory and its item id (`b13-fixes
  F14`, `chore-release-11 finding 23`). Code comments cite records the
  same way.
- The "Release records" table says what is published. The first
  section of "Branch records" is the work for the next build.

## Living documents

| File | What it holds |
| --- | --- |
| [CONVENTIONS.md](CONVENTIONS.md) | The goals, the working principles and the commit rules |
| [RELEASE.md](RELEASE.md) | The steps of every release, on every channel: conda on universe, the GitHub Release, PyPI and the linux binary repository |
| [CXX-STDLIB.md](CXX-STDLIB.md) | The C++ standard library on each OS, and why |
| [../../README.md](../../README.md) | What users install and how; the CI tiers |
| [../../stress/README.md](../../stress/README.md) | The stress suite: its rows, their expectations, how to read a run |
| [../../repo/README.md](../../repo/README.md) | The linux binary package repository (experimental): its use, layout and build |
| [../../zigbuild/toolchain/licenses/README.md](../../zigbuild/toolchain/licenses/README.md) | How the licence texts of packages that ship none are taken |
| [../../CONTRIBUTING.md](../../CONTRIBUTING.md) | How to report a package that does not build, and how to change the code |
| [../../compat/README.md](../../compat/README.md) | The compatibility table: how much of CRAN installs from source, per platform; its lists, runs and binary packages |
| [../../zigbuild/tools/rzig/applets/README.md](../../zigbuild/tools/rzig/applets/README.md) | rzig's applets: the rules of an applet, the 82 names, their tests and what they do on Windows |

## Release records

| Build | Published | Record |
| --- | --- | --- |
| 20 | 2026-12-30 | No release directory. Its records are `b20-core/`, `w20-noise/`, `no-downloads/` (ND-D10), `../../zigbuild/tools/rzig/applets/README.md` and `feat-just-works/` (P86-P88: R installs a .conda package, patch 0030). #96 and #98 merged as main fdf8a3d, published by dispatch run 52740993192, conda only: seven subdirs; release-check 52988904573 on six platforms |
| 19 | 2026-12-22 | No release directory. Its records are `runtime-capabilities/IMPLEMENTATION.md`, `w19-wasm/` and `no-downloads/` (#95 merged as main e2ea61a, published by run 50922259226, conda only: six subdirs and emscripten-wasm32) |
| 18 | 2026-12-17 | `wave19/` (published from #86, merged as main 292dd90, under the number 18, W19-NUM; conda only. Wave 18's own build 18, #84, was not released) |
| 17 | 2026-12-12 | `chore-release-16/` (#78 merged as main be37986, published by dispatch run 48990738855, conda only) |
| 16 | 2026-12-11 | `chore-release-16/` (publish run 48969460326, release-check 48980376263, conda only) |
| 15 | 2026-12-07 | `chore-release-15/` (conda only; the GitHub Release and PyPI wait for the one-time setup, B16-D75) |
| 14 | 2026-11-30 | `chore-release-14/` |
| 13 | 2026-11-26 | `chore-release-13/` |
| 12 | 2026-11-24 | `chore-release-12/` (`BACKLOG.md` is the list that builds 12 to 15 work through; its section 6 is what is open after build 15) |
| 11 | 2026-11-18 | `chore-release-11/` |
| 10 | 2026-11-09 | `feat-standalone-toolchain/PLAN.md`, "Phase 9" |
| 9 | 2026-11-05 | `feat-standalone-toolchain/PLAN.md` (dispatch 41942729382) |

## Branch records, newest first

### Build 20 (in progress)

| Directory | Topic |
| --- | --- |
| `feat-applets/` | rzig's applets: 82 POSIX tools in Zig (sh, awk, sed, grep, find, diff and the coreutils that configure scripts and make recipes run), MIT, in `zigbuild/tools/rzig/applets/`, each tested against reference tools on linux, macOS and Windows with both zigs (AP-D1 to AP-D14, AP-F1 to AP-F14). The record is the branch's state of 2026-12-21, files only. Build 20 adds the swap: on Windows rzig is `sh.exe` and `bash.exe` in `usr/bin` and the launcher starts the other 80 names; busybox-w32 stays for tar, gzip, gunzip, zcat, uncompress, xz, unzip and patch; linux and macOS keep the host's `/bin/sh` and POSIX tools |
| `w20-noise/` | Three hosted-CI noise sources (approved 2026-12-24): `stress.R --strict` fails on network rows only above a limit (2, or 5% of targets; `--network-limit=N`, 0 restores the old rule; `(net)` rows and their own report section), `scripts/env.sh`'s watcher reruns a script once after a silent end from outside (F-R3-1b), and patch 0031 makes reg-tests-1c's str() timing check robust to Windows' 15.625 ms timer ticks (N-D1 to N-D8) |

Build 20 also takes zig-toolchain-core as a release that `build.zig.zon`
names by url and hash. The vendored copy (`zigbuild/vendor/`) is gone.
`zig build --fork=<core checkout>` builds with a local core, and
`scripts/zig-build.sh` passes `--fork=<dir>` on to the toolchain build.
The recipe takes the same tarball, checked by sha256, into
`zig-pkg/<hash>` and runs `zig build conda` with `--system zig-pkg`,
so the build fetches nothing. This change has no record directory: the
comments in `build.zig.zon`, `scripts/zig-build.sh` and
`recipe/recipe.yaml` hold it. Rows below that say a core version is
"vendored" describe the copy that build 20 removed.

### Lanes across builds

| Directory | Topic |
| --- | --- |
| `feat-just-works/` | `install.packages()` works everywhere, with nothing installed (started 2026-12-03; PRs #64, #71, #81 and #94): the compatibility table (`compat/`), binary packages and their conda channel directory. `PLAN.md` opens with "State on 2026-12-19": which decisions stand, and which records replaced the others. `REPRODUCIBLE_BUILDS.md`: what stands between r-zig and reproducible builds, by owner. `ZIG_STD_HTTP_FAULTS.md`: two faults in Zig's std.http client (proxies and timeouts), documented and not reported |

### Build 19 (published 2026-12-22)

| Directory | Topic |
| --- | --- |
| `runtime-capabilities/` | `PLAN.md`: the answer, the decisions for the user, an outline and the findings; `NOTES.md`: every experiment and what failed; `prototypes/`: the patches and tests; `HANDOFF.md`: the brief for a session that explores one R per target with its capabilities as add-ons found at run time (graphics devices, tcltk, translations, readline, ICU, and OpenMP through a dispatcher as libRblas is for BLAS), in place of the slim, full and minimal builds; hypotheses, experiments and the plan it should return; `IMPLEMENTATION.md`: build 19's implementation of it (one R, `r-zig-base` and its add-ons), with its decisions, findings and the checks on six platforms |
| `w19-wasm/` | Wave 19 stage 11: WebAssembly (`emscripten-wasm32`) as an r-zig target, built by build.zig: zig cc compiles R and emcc links; on linux-64 a cross R that builds packages for it; conda packages only. It builds on the `feat-wasm/` review below. `PROPOSAL-zig-toolchain-core.md`: Emscripten targets in zig-toolchain-core, done as v0.4.0 |
| `no-downloads/` | No prebuilt library downloads while R installs a package: one table (`zigbuild/tools/downloads.zig`), from which build.zig writes Windows' `Makevars.site`, `etc/r-zig-packages.tsv` and `etc/r-zig-downloads.txt`; `download.file()` refuses the known prebuilt sources while `R CMD INSTALL` runs (patch 0029, `R_ZIG_ALLOW_DOWNLOADS`), and so do the curl R package's download functions (patch 0032); ND-D1 to ND-D11 |
| `g36-libs-on-demand/` | Libraries on demand (goal G36, build 21): rzig fetches the zig-* packages a package needs before its configure, from a manifest pinned per release (`zigbuild/libs/`, `R_HOME/etc/zig-libs-*.tsv`), into a per-user cache; design, G36-D1 to D10, the prototype's deviations and the checks |

### Reviews (no build)

| Directory | Topic |
| --- | --- |
| `feat-wasm/` | R on WebAssembly: what webR and emscripten-forge's R do, what r-zig would need (Emscripten stays the linker; our flang has no wasm target), where the three could share one patch set, one ABI and one package build path; toolchain checks of 2026-12-15; what the most restrictive target teaches the six (T1 to T14: abilities instead of OS names, each change proved by an unchanged tree); six decisions (all (a), 2026-12-15); spike W1 and W1.5 (R 4.6.2 built for emscripten-wasm32 from our source lists, run in node and Firefox with 22 CRAN packages and R's regression tests, next to emscripten-forge's packages; W-F10 on). Also `ZIG_URGENT_MILESTONE.md` and `ZIG_0_18_MILESTONE.md`: what Zig's "Urgent" (32349) and "0.18.0" (75630) milestones, read 2026-12-15, could change in r-zig |

### Build 18 (published 2026-12-17)

| Directory | Topic |
| --- | --- |
| `wave19/` | Wave 19, released as build 18 from PR #86 (W19-REL, W19-NUM): pkgconf built from source on linux and macOS, win-arm64 without the x64 sub-architecture, target abilities in place of OS switches with one record per subdir, rzig's host and target apart, one environment table (`zigbuild/tools/environ.zig`) and one kit table (`zigbuild/toolchain/kit.tsv`), the stress env on libs-zig-pixi's zig-* libraries on every OS, flang-pixi's build 5. Stages 5 to 11 follow in later pull requests (stage 11 is `w19-wasm/`) |
| `wave18/` | Wave 18 (PR #84): the recipe's first build 18, not released after its stress gate (wave19 W19-F4, W19-F5), and the whole open backlog in one chain: `zig build conda` replaces build.sh (payload equal on linux-64, osx-arm64 and win-64), `.conda` files identical across path, time and CPU count on those three, one R on Windows (zig-cairo and zig-pango, zig-libiconv, no vendored DLL but libomp), long paths in make, busybox and zip, rzig's `patch` on unix, the census and run-time manifest tools, the libc++ mirror and R_ZIG_SYSTEM_LIBS removed; `MILESTONES.md` splits the tool work into building R, its run time and the package toolchain, with goals for waves 18 and 19 |
| `b18-wheel-blas/` | After one R: can the wheel be the same R as the standalone tree and conda (what one R removes from minimal's reasons, OpenMP in a Python process, the console scripts), and zig-openblas (shared, pthreads and OpenMP variants, Fortran LAPACK) with the benchmarks that choose its threading |
| `b21-core3/` | zig-toolchain-core v0.3.0 vendored: every `-l <name>` as one word before rzig's -l rules, and Windows' -lsynchronization as the API set in the core for both wrappers (M-5); --exclude-libs dropped in -Wl,/-Xlinker; rzig's own rename gone |
| `relock-flang3/` | flang-pixi's 4302f08 builds (flang-zig, flang-rt-zig, llvm-openmp 3; lld-zig 2): reproducible outputs, win-64 CRT objects built one way, macOS libomp with a pinned SDK, relative rpath and fixed UUID; pins and lock moved after a dev-lock test on five platforms |
| `b20-core/` | Wave 18: zig-toolchain-core v0.2.0 vendored; rzig applies its shared rules in one call (linker options zig cc cannot take, the strip of unasked debug info, NOICF and -Brepro on Windows) instead of its own copies, so rzig and libs-zig-pixi give zig the same words |
| `b19-trace/` | Wave 18's first item: rzig tries a failed write of its own output again on Windows (stdio.zig), and pkg-parity runs a package's zig path once more when its log lacks some of make's command lines and adds none (two compiles' trace lines lost on hosted runners; not a write race, F2) |

### Build 17 (published 2026-12-12)

| Directory | Topic |
| --- | --- |
| `b18-shim/` | Build 17's first wave: rzig gives every Windows image link `-Wl,-Brepro` (a hash for the PE timestamp, ZT-112) and x86_64 links zig-toolchain-core's setjmp shim in cfguard.o (M-3, ZT-070), from the vendored v0.1.0 checked by its tree hash (S-2) |
| `b17-oner/` | Build 17, "one R": on linux and macOS R links libs-zig-pixi's static zig-* archives (no conda-forge library in R's binaries but libomp), libR exports R's API only, rzig gives a bare -l its archive's closure and the libraries libR no longer exports, macOS package images drop the archives' names, collation-only ICU data in libR and no libstdc++, r-zig's fonts.conf for zig-fontconfig, the static libraries' licence records in the tree and the conda packages, zig-libs' tools on R CMD's PATH |
| `b17-winac/` | Build 17, ND-8: autoconf configure scripts on Windows with no settings: busybox's uname answers MINGW64_NT (patch 0005), an R-shipped etc/config.site and PATH_SEPARATOR in Rcmd_environ; Rgraphviz, Rmpfr and Rduckhts install |
| `b17-repro/` | Build 17: R's code and help databases without the build directory (patch 0023) or build times (patch 0024, fetch.zig), two builds at one path byte-identical on linux-64, osx-arm64 and win-64; rzig's mixed-runtime warning naming every libstdc++ library; the build tools' sources as noarch packages (recipe-sources/, B16-D76); the implementer defaults, answered in wave 18 (dated note) |

### Build 16 (published 2026-12-11)

| Directory | Topic |
| --- | --- |
| `chore-release-16/` | Build 16's release, conda only (R16-D2): `_16` carries build 16's waves and build 17's changes (no bump, R16-D1); the Before checks, the CRAN snapshot moved to 2026-12-10 with contract, pkg-parity and hermetic, the publish commands; the stress gate and the Windows on ARM probe after the release (R16-D3) |
| `b16-blas/` | Build 16 wave C: `libRblas` as a BLAS dispatcher written in Zig (`R_ZIG_BLAS`: R's own, `openblas`, `accelerate` or a path; the `-Dblas=openblas` flavor removed, B16-D35), export lists for libRblas, libRblas-ref and libRlapack on every OS (macOS by a post-link cut, B16-D64), rzig's Mach-O bind check on R's own images (B16-D6 to D9, D65); the implementer defaults, answered in wave 18 (dated note) |
| `b16-ci/` | Build 16's CI tiers (supersedes chore-ci-tiers' CI1): a push tier of 13 jobs on upstream zig, `full-ci` the only label (full legs, the conda-forge zig gate conda-zig.yaml, conda-package), docs-only pushes skipped after a green run, the merge rule, the wave's stress and repro dispatches, macOS limits, the toolchain fetch retry; the measured baseline; B16-D58 to D60 and the implementer defaults, answered in wave 18 (dated note) |
| `b16-t9/` | Build 16 T9: libs-zig-pixi's zig-* libraries first on linux and macOS too (`<env>/zig-libs/<triple>`, `R_ZIG_ENV_LIBS` to opt out, unix `etc/Rcmd_environ`, libiconv.a; B16-D49, D51, D56), linux C++ with zig's libc++ and the libstdc++ opt-in with the mixed-runtime warning (patch 0022, B16-D54), patch 0011's CA order with R's environment's bundle first (B16-D50, D55); the implementer defaults, answered in wave 18 (dated note) |

### Build 15 (2026-11-30 to 2026-12-06, PRs #61 and #63; published 2026-12-07)

| Directory | Topic |
| --- | --- |
| `chore-release-15/` | Build 15's release: its user-facing notes (`NOTES.md`, which release.yaml puts into the GitHub Release) and its record (`PLAN.md`: the gate on PR #61's head (CI rounds 3 to 6), SEC-1 (PR #63), the 6c list, the decisions, the known issues, the publish run and the checks after it) |
| `b15-blas/` | The openblas flavor on five platforms (win-arm64 withdrawn from build 15: OpenBLAS detects no core on Windows ARM64 and runs its generic ARMV8 kernels, OB5-R2 c), `sessionInfo()`'s BLAS and LAPACK on Windows (patch 0019), the win-64 pin's check, the smoke test's file-based run; the next wave's Zig Rblas.dll and the end goal of a BLAS switch like CRAN's (backlog N15-21, N15-22); its upstream drafts and probe programs |
| `b15-docs/` | Build 15's documentation lane: README's platform table and install text for every channel, the release notes, CONVENTIONS' goals, LICENSE's busybox note, the old records' boxes and the backlog's next-wave list |
| `b15-langs/` | Rust and Go through R's zig: rzig as cargo's linker and cc-rs's compiler on every OS, Windows' rustc link rules, Go's archiver, the TAR rule; the design study (prototypes, measurements on five platforms, the menu Q1 to Q4) and its implementation |
| `b15-native/` | The native Windows build tools as the default (busybox-w32, GNU make, zip, pkgconf, the applet launcher and cygpath), no MSYS2 path for users, zip on every OS, long paths (busybox's patch 0004), the CRAN and Bioconductor census |
| `b15-recipe/` | Build 15's recipe lane: rattler-build's linking check at zero (R's and glibc's libraries allowed, overlinking an error), macOS install names, the recipe tests' one environment reset, R CMD INSTALL --build in the tests, r-zig-tcltk on win-arm64; the next wave's `zig build conda` |
| `b15-release/` | Build 15's release lane: the standalone archives (recommended, full, relocation), release.yaml, release-check.yaml, the source mirror, PyPI, L5 on GitHub Pages; its Test stage (every host, docker distributions, macOS full's libintl.h) and the fixes from its review |
| `b15-rzig/` | Build 15's rzig lane: rzig def, fetch's checksum rule and the patch series in Zig, compiler-free vendored configs, the bootstrap's file steps and the vendoring in Zig, no iconvlist, tcltk without patchelf, per-target Makevars flags, verify-bundle's guards, the CRAN snapshot |
| `b15-stress/` | Build 15's stress lane: Rust and Go rows, rzig as Rust's C toolchain, Windows' unwinder, strict runs and the release gate |
| `b15-wheel/` | Build 15's wheels: six wheels, `.postN` versions, front-end link flags (F46), rpy2's API mode, the recommended and extras wheels |

### Build 14 (2026-11-26 to 2026-11-29, PR #60; published 2026-11-30)

| Directory | Topic |
| --- | --- |
| `chore-review-consistency/` | A review of the whole project against its goals: rzig make-parity fixes, script checks, this page |
| `chore-release-14/` | Build 14's release: the publish run and the checks after it |
| `b14-l4/` | Native Windows build tools, an opt-in (`r-zig-native-tools`; the default since build 15, `b15-native/`) |
| `b14-l5/` | The linux binary package repository (experimental) |
| `b14-openblas/` | The Windows openblas crash at `ar.ols` |
| `b14-rhtslib/` | Rhtslib's `regex.h` on Windows |
| `b14-review/` | The review's findings B1 to B17 handled in build 14, and the build-14 tracks' records |

### Build 13 (2026-11-24 to 2026-11-26)

| Directory | Topic |
| --- | --- |
| `b13-integration/` | The integration plan of the tracks below, and its CI wave |
| `b13-build/` | `zig build fetch`, config capture with rzig, the BLAS contract, GNU make built with zig |
| `b13-recipe/` | The recipe: the `r-zig-tcltk` add-on, licence and test hygiene |
| `b13-rzig/` | `R_ZIG_TOOLCHAIN_ENV`, `R_ZIG_SYSTEM_LIBS` |
| `b13-env-ci/` | The pixi features, Windows wheels, the gated release workflow |
| `b13-stress/`, `b13-slice2/` | Stress rows; the `zig-*` libraries of libs-zig-pixi slice 2 |
| `b13-hosts/` | Checks on the test hosts |
| `b13-design/` | The designs of L4 and L5, with prototypes |
| `b13-leftovers/`, `b13-fixes/`, `b13-make-aarch64/` | The open items after the integration; fixes found by the build-13 CI wave |

### Build 12 (2026-11-18 to 2026-11-24)

| Directory | Topic |
| --- | --- |
| `feat-linux-libstdcxx/` | libstdc++ for all C++ on linux |
| `feat-winarm-gaps/` | Windows on ARM gaps after release 11 |
| `feat-zig-libs/`, `feat-zig-libs-universe/` | The `zig-*` libraries of libs-zig-pixi on Windows |
| `docs-backlog-hygiene/` | The record-only items of the backlog; the menu answers D1 to D12 |
| `chore-env-ci/`, `fix-rzig-quick/`, `fix-verify-scripts/`, `test-stress-rows/` | Batch 1 |
| `wave2-build/`, `wave2-compat/`, `wave2-rzig/`, `wave2-licences/`, `wave2-fixes/` | Wave 2 |

### Build 11 (2026-11-10 to 2026-11-18)

| Directory | Topic |
| --- | --- |
| `feat-zig-017/` | The zig 0.17 port |
| `feat-win-zig-binutils/` | Windows' binutils from zig and rzig |
| `feat-win-arm64/` | Windows on ARM |
| `feat-win-variants/` | One variant table for every OS |
| `feat-config-rzig/` | `R CMD config` answered by rzig |
| `feat-extras-group/` | The extras group (cmake) |
| `feat-recommended-packages/` | R's recommended packages as their own package |

### Builds 5 to 10 (2026-09-29 to 2026-11-09)

| Directory | Topic |
| --- | --- |
| `feat-no-host-paths/` | No build-machine paths; a base R that installs without a toolchain |
| `feat-standalone-toolchain/` | R as a base plus toolchain groups, on three channels (phases 0 to 9, pkgconf) |
| `feat-zig-pkg-build/`, `fix-zig-pkg-build-review/` | R installs source packages with zig alone (`rzig build`) |
| `feat-shared-build-runner/`, `feat-tier1-engine/` | The tier-1 build runner inside rzig |
| `feat-shlib-rzig-build/` | `R CMD SHLIB` through `rzig build` |
| `feat-r-home-link-objects/` | rzig's link objects in `R_HOME` |
| `feat-win-link-fixes/`, `fix-r-utf8-manifest/` | Windows link fixes; R's UTF-8 manifest |
| `fix-rzig-baseline-cpu/`, `fix-rzig-follow-ups/` | Baseline CPU for packages; rzig follow-ups |
| `fix-no-build-leftovers/`, `fix-icu-pin/` | No build paths in R's compressed files; the ICU pin |
| `feat-stress-suite/`, `fix-stress-round1/` | The stress suite and its first round |
| `chore-ci-tiers/` (superseded by `b16-ci/`), `chore-deps-ci-checks/`, `chore-lock-and-ci-refresh/`, `chore-relock-flang-rt-10/` | The CI tiers, CI checks and lock updates |

### Milestones 1 to 8 (2026-07 to 2026-09)

| Directory | Topic |
| --- | --- |
| `feat-initial-setup/` | The first design: R built with zig and pixi |
| `feat-zig-build/` | Milestone 5: R built by `zig build` alone. Its `PLAN.md` has "Regenerating the vendored config", which code comments cite (the root `PLAN.md` and `TODO.md` symlinks to it are gone since 2026-11-26) |
| `feat-prefix-publish/` | Publishing to prefix.dev; the self-hosted CI fleet (decommissioned 2026-09-19) |
| `feat-legacy-retirement/` | Milestone 7: the autoconf and gnuwin32 builds retired |
| `feat-cross-platform-standardization/` | Milestone 8: the same build on every platform |
| `consolidation/` | One direction for the zig, pixi and conda-forge projects; flang with zig (phase 2) |
| `feat-wheel-minimal/` | The `minimal` variant and the Python wheel |

## A new record

1. Make `.github/devdocs/<branch>/PLAN.md`.
2. Start with the goal, the base commit and the date.
3. Keep a `## Decisions` table (the question, the options, the choice,
   the reason, who decided and when) and a `## Findings` list (one fact
   per entry, with its evidence: the command, the run id or the
   `file:line`). Tag a fact **V** verified, **I** inferred or **A**
   assumption.
4. Record the tests that ran and where, and list what is not verified.
5. Add the directory to this page.
