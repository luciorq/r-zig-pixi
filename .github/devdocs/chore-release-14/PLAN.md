# chore-release-14: publish build 14

Build 14 was published on 2026-11-30 from main a1609ac (merge of #60,
head f171d9b). Lock 0b512c3435b4. Release 13 was published on
2026-11-26 (run 45858899338, chore-release-13/PLAN.md).

Tags: **V** verified, **I** inferred, **A** assumption.

## What build 14 contains

The b14-* tracks in #60. Their records are in .github/devdocs/b14-*/:
- Windows native build tools, the opt-in add-on r-zig-native-tools:
  busybox-w32, GNU make, Info-ZIP zip and pkgconf built with zig, with
  r-zig's busybox patches 0001 to 0003 (b14-l4, b14-review F-C9, F-C11).
- Windows r-zig-build-tools gains `usr/bin/zip.exe` (b14-l4).
- rzig: R_ZIG_FALLBACK_SOFT and the Rtools45 tree are retired, and an
  unresolved `-l` of Rtools45's libcurl closure is dropped (b14-rhtslib).
- Rcmd_environ puts zig-libs' `bin/` on R CMD's PATH (protoc, b14-rhtslib).
- rzig takes R_ZIG_ENV_RPATH=origin for the experimental binary
  package repository, and the wheel fixes (b14-l5).
- The openblas diagnostics (b14-openblas).
- The stress suite: zig-libgnurx, zig-protobuf, zig-libcurl build 2 in
  the Windows env, protolite and RProtoBuf rows (b14-rhtslib), arrow's
  macos-x86_64 expect `?` (b14-review F-C12, D-S2).

## Gate

The final gate on 73676a7 is in b14-review/PLAN.md, "Final gate on
73676a7": build-r 46319705915 and upstream-zig 46319705929 all success,
stress 46319790928 and 46319793297 at 43 ok and 0 unexpected per leg,
publish preflight GO.

## Publish

| step | result |
|---|---|
| `gh pr merge 60 --merge` | user, 2026-11-30 11:39 UTC, merge a1609ac |
| `gh variable set CONDA_PUBLISH --body true` | user |
| `gh workflow run build.yaml --ref main` | run 46411525937, 11:40 to 15:18 UTC. The push run 46411296500 on the same commit ran too (19 success, 3 skipped); it does not publish (conda-publish runs on a dispatch only) |
| conda-package, all six subdirs | success |
| conda-publish | success, 13:21 to 13:23 UTC. `rattler-build upload prefix --channel universe --skip-existing` per subdir, through OIDC. Its first run at a release (chore-review-consistency "Not verified": closed) |
| run conclusion | success: all 34 jobs, `packaging` skipped (pull requests only). windows-latest / openblas passed (F1) |
| `gh variable delete CONDA_PUBLISH` | done (user; `gh variable list` shows only ENABLE_HOSTED_JOBS) |

## After (RELEASE.md "After")

| check | host | result |
|---|---|---|
| 1. universe at `_14` | delta, `postpub14.sh` (repodata.json) | every expected output: seven on linux-64, linux-aarch64, osx-64, osx-arm64; eight on win-64 (r-zig-native-tools); seven on win-arm64 (no r-zig-tcltk, by design). The newest build number is 14 on all six |
| 2. fresh universe env, linux-64 | delta | `r-zig-slim==4.6.2=*_14` and `r-zig-toolchain==4.6.2=*_14` install. R 4.6.2 starts. `R CMD config CC` = zig-cc. C and C++ `R CMD SHLIB` build, load and run |
| 2. fresh universe env, linux-aarch64 | delta, docker `--platform linux/arm64` (qemu) | the same, all ok (F2) |
| 2. fresh universe env, osx-arm64 | omicron | the same, all ok with C++ headers before R's (F3) |
| 2. fresh universe env, osx-64 | omicron, Rosetta | the same, all ok with C++ headers before R's (F3) |
| 2. fresh universe env, win-64 | kappa (2026-12-01, after build 15's integration; fresh PIXI_CACHE_DIR and RATTLER_CACHE_DIR, pixi 0.85.0) | `r-zig-slim==4.6.2=*_14` (hb04b5bb_14) and `r-zig-toolchain==4.6.2=*_14` (h16768e2_14, with r-zig-compilers, -build-tools and -extras hbd0566b_14) install from universe. R 4.6.2 (ucrt) starts. `R CMD config CC` = the env's `Library/lib/R/bin/toolchain/gcc.exe` (rzig). C and C++ `R CMD SHLIB` build, load and run (b15/final/rfix/kappa/logs/after14.log; final review REC-1). The same in the post-publish check of 2026-11-30 (the main session's, its scratch removed): `r-zig-slim ==4.6.2=*_14` (hb04b5bb_14) and `r-zig-toolchain ==4.6.2=*_14` (h16768e2_14) install, R 4.6.2 (ucrt) starts, `R CMD config CC` is bin/toolchain/gcc.exe (rzig), C and C++ `R CMD SHLIB` build, load and run, `R.version$arch` is x86_64 |
| 2. win-arm64 | none | no host. CI's conda-package / win-arm64 consume test passed (F4) |
| 3. macOS minos | delta | 74 Mach-O files, all minos 13.0 |
| native-tools consume test | GitHub, conda-package / win-64 and / win-arm64 | `test-native-tools.R` ran (closes chore-review-consistency F12's open env): "native tools: configure.win under busybox sh, make for Windows32, C++ through make: ok" on both |

Build strings:

| subdir | r-zig-slim | r-zig-toolchain | compilers, build-tools, extras, recommended, tcltk, native-tools |
|---|---|---|---|
| linux-64 | h3e03716_14 | h71bc1f0_14 | h9d0481e_14 |
| linux-aarch64 | h0122563_14 | h484c3ec_14 | h786f4f0_14 |
| osx-64 | h9825941_14 | hb55720a_14 | h701b550_14 |
| osx-arm64 | ha6b6fea_14 | h67a8f2a_14 | ha177156_14 |
| win-64 | hb04b5bb_14 | h16768e2_14 | hbd0566b_14 (with native-tools) |
| win-arm64 | he73fba8_14 | hb041489_14 | h38bb073_14 (native-tools, no tcltk) |

r-zig-slim's hashes are build 13's; r-zig-toolchain's and the groups'
changed (their dependencies changed).

libs-zig-pixi: its r-consumer job ran on these builds before this record
(run 46441165127, both Windows arches: INSTALL 24/24, SMOKE 68/68 on
win-64 and 66/66 on win-arm64, protolite finds protoc through
Rcmd_environ alone). Its CONTRACT section 6 for build 14 was reviewed
against main a1609ac on 2026-11-30 (four corrections, applied there;
libs slice3 S3-F10).

## Findings

- F1 (V) windows-latest / openblas passed in the publish run on an
  `__archspec=1=icelake` runner (job 141849218753, Windows Server 2025,
  image 20261123.321.1). Build 13's crash was on an AMD EPYC 9V45 (Zen 5)
  runner (chore-release-13 F1). The crash depends on the runner and
  stays open; the build-15 blas lane owns it.
- F2 (V) delta runs linux-aarch64 containers through qemu's binfmt
  handler (`tonistiigi/binfmt:qemu-v9.2.2 --install arm64`, registered
  on 2026-11-30; gone after a reboot). A fresh pixi 0.84.2 env of
  `_14` on debian:bookworm-slim arm64 built and loaded C and C++.
- F3 (V) A C++ test that includes `<R.h>` and `<Rinternals.h>` before
  `<string>` and `<vector>` fails on macOS (both arches) in libc++'s
  `__locale` ("too many arguments provided to function-like macro
  invocation"): Rinternals.h defines `length` as a macro, and libc++'s
  codecvt has a member of that name. The same file with the C++
  headers first, or with `R_NO_REMAP`, builds, loads and runs on
  osx-arm64 and osx-64. linux passed with either order because R there
  compiles against libstdc++'s headers. r-zig matches upstream here:
  R 4.5.0's NEWS says `R CMD INSTALL` compiles C++ with
  `-DR_NO_REMAP`, and Writing R Extensions says R_NO_REMAP "is always
  defined when the R headers are included from C++ code", but the
  pristine R-4.6.2.tar.gz has those `install.R` lines commented out
  (`## makeargs <- c(makeargs, "CXX_DEFS=-DR_NO_REMAP")`, line 2900), and
  no header defines it (`Rinternals.h:860` only tests it; `R.h` never
  sets it). `R CMD SHLIB` never adds it. So R's other advice applies:
  include C++ and system headers before the R headers (Writing R
  Extensions, "re-iterate the advice"). Any libc++ toolchain fails the
  same way, CRAN's macOS clang included: not an r-zig defect. The
  post-publish script now puts the C++ headers first.
- F4 (I) win-arm64 has no host: the consume tests of conda-package /
  win-arm64 in the publish run are its only check (all passed, the
  native-tools test included).
- F5 (V) pixi 0.84.2 warns on a bare version in a table spec:
  `version = "4.6.2"` logs "Encountered ambiguous version specifier
  `4.6.2` ... assuming you meant `==4.6.2`. In the future this will be
  an error"; `==4.6.2` does not. Measured on gamma, win-64 solve. Docs
  and pins use `==4.6.2` (repo/README.md already does).

## Left for build 15

- The recipe comment on the published number (RELEASE.md After 4):
  "published 2026-11-30, build.yaml run 46411525937 on main a1609ac",
  written at the 14 to 15 bump. Done there (build15, 2026-11-30), with
  README's "newest is build 14; build 15 is next".
- The binary package repository (repo.yaml) is not published at `_14`.
  Its first publish waits for the build-15 decision on immutable
  releases and GitHub Pages (b15 DECISIONS.md, UD7).
