# chore-release-15: publish build 15

Build 15 was published on 2026-12-07 to universe, conda only
(B16-D75), from main a030ea4: the merge of PR #63 (SEC-1, head
6798e2c) on 3861e56, the merge of PR #61 (branch build15, 2026-12-05).
Lock 3e8d3cdbbc30 (pixi.lock's sha256, the same on 079a4d2, 3861e56
and a030ea4). The publish and the checks after it are in "Publish" and
"After" below. Before the merge: CI round
3 ran on head 6db481e (tree d7759fd63aea, lock 3e8d3cdbbc30, recipe
number 15, 113 commits on main a1609ac, build 14's merge), round 4 on
7701375 (series 114 to 121, tree 51c6f6e63c42), round 5 on 089d87e
(series 122 to 129), round 6, the final gate, on 079a4d2 (series 130
to 132, tree 029e48beec74); 133 is this record of it. The merge
followed round 6 (R-D76). Build 14 was published on 2026-11-30 (run
46411525937).

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption. Paths that start with `b15/` are the
build-15 work directory outside the repository, as in the b15-*
records.

## What build 15 contains

What changes for a user is in NOTES.md (this directory), which
release.yaml puts into the GitHub Release; recipe/recipe.yaml's
`14 -> 15` entry lists every change to the conda packages. The lanes
keep their records in .github/devdocs/b15-*/:
- b15-native: the Windows build tools built with zig (busybox-w32 with
  r-zig's patches 0001 to 0004, GNU make, zip, pkgconf, cygpath, the
  applet launcher) as the default, no MSYS2 path for users, long paths.
- b15-langs: Rust and Go through R's compilers on every OS.
- b15-rzig: rzig def, the patch series in Zig, the bootstrap's file
  steps, rzig's windres through zig rc (RC-1).
- b15-release: the standalone archives (slim, minimal, full, each with
  its recommended archive), release.yaml, release-check.yaml, the
  source mirror, PyPI; GitHub's per-step names out of the bootstrap's
  key (CX-F2, R-D53 b); bootgate keyed on bytes (F69, R-D55); one mode
  rule for archive members and macOS make and zip without the host's
  SDK (C-1: F70, F71, R-D56); the windows-11-arm ERR trap (F72, R-D57),
  on every windows-11-arm job since round 5 (R-D66); scenario 5's tree
  retried on Windows (F73, R-D58); pkg-parity's message and evidence
  (F74, F75, R-D59); on linux R's TLS stack and fontconfig under
  private names and R's cairo module loading the tree's fonts.conf
  (F76 to F80, R-D62, R-D63, R-D71).
- b15-wheel: six PyPI wheels at 4.6.2.post15.
- b15-blas: the openblas flavor on five platforms (win-arm64 withdrawn,
  OB5-R2 c) and `sessionInfo()`'s BLAS and LAPACK on Windows.
- b15-recipe: rattler-build's linking check, r-zig-tcltk on win-arm64.
- b15-stress: the Rust and Go rows, strict runs, the release gate, the
  foldconst and foldconst77 rows, a report written whole.
- b15-docs: README, the release notes, the backlog's next-wave list.

Commits (V, `git log a1609ac..6db481e`): 113. Series 001 to 107 (the
lanes, the integration and the final wave), 108 to 111 (the fix round
after CI round 1: RC-1, CX-J1, CX-F2, ND-J6), 112 (win-arm64 drops the
openblas flavor, OB5-R2 c) and 113 (build legs keep bootgate's lists,
R-D54 b). Round 4 adds 114 (this record), 115 (bootgate on bytes,
N15-24), 116 and 117 (C-1), 118 (the stress report written whole, no
step limit), 119 (the wheel tests' pip cache), 120 (the foldconst row)
and 121 (the F-R3-1 diagnostic trap). Round 5 adds 122 (this record's
round 4 gate), 123 (F73), 124 (F74, F75), 125 (F76 to F80: fonts and
TLS), 126 (the trap on every windows-11-arm job, R4-N3), 127 (foldconst
split, R4-N5), 128 (stress.R offline, R-D69) and 129 (the host checks
before CI, C-1 met). Round 6 adds 130 (F81: vendor.zig's module match
on a Windows host), 131 (F82: tls-bind.R's network errors a skip) and
132 (round 5's record); 133 records round 6, the gate.

## SEC-1: an empty search-path element on linux, fixed before the publish (2026-12-06)

Found while build 16 was in work (its wave C), confirmed in the
published r-zig-slim 4.6.2 h3e03716_14 (linux-64, universe):
etc/ldpaths set LD_LIBRARY_PATH="${R_LD_LIBRARY_PATH}:${LD_LIBRARY_PATH}",
so with LD_LIBRARY_PATH unset the trailing empty element was the
current directory, which glibc searches before a library's RUNPATH:
an R started in a directory holding a library it needs, or one its env
lacks (the conda package's DT_RPATH comes first), loaded that file
(CWE-427; V: a planted libdl.so.2 printed its marker under build 14).
In build.zig since 182d313 (2026-10-01): every published linux package
and linux standalone tree since then. An audit of every search path
the build writes found the same flaw in etc/Renviron's PATH (a
trailing ':' under `env -i`; R's system() ran a program planted in the
current directory) and in Rprofile.windows (a trailing ';' when PATH is
empty, patch 0014).

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| SEC-1 a | how it ships | **(a) a fix PR on main now, then publish build 15 with it**; (b) with build 16 only; (c) fix on main, publish later | The user's choice, 2026-12-06: universe should stop serving the vulnerable build 14 as its newest |
| SEC-1 b | scope | **(a) ldpaths, Renviron's PATH and patch 0014 together, with checks in verify-tree and verify-bundle**; (b) ldpaths only | The user's choice: one bug class, one fix |
| SEC-1 c | an empty R_LD_LIBRARY_PATH set by the caller | **(b) counts as unset (`:=`), beyond upstream R**; (a) as upstream | The user's choice |
| SEC-1 d | the stress gate for this publish | **(a) build-r's full tier and upstream-zig on the release PR; the stress gate cited from round 6 on 079a4d2** (the fix changes no package build path), a deliberate exception to RELEASE.md Before 1; (b) the full gate again | The user's choice, for a security hotfix |
| SEC-1 e | the CRAN snapshot (RELEASE.md Before 7) | **(a) moves to Posit's 2026-12-05 in the release PR** | The user's choice |

Fix (V on omega, linux-64): ldpaths sets LD_LIBRARY_PATH to
R_LD_LIBRARY_PATH alone when it is empty (R's own ldpaths.in form; the
macOS branch was already guarded); etc/Renviron's PATH falls back to
the build tools' directory, not an empty element; patch 0014 adds no
';' to an empty PATH. verify-tree reads etc/ldpaths and etc/Renviron
with each variable unset, empty and set and fails on any empty
element (it fails on build 14's ldpaths); verify-bundle runs the moved
R under `env -i` the same way. Under the fixed tree neither planted
library loads. Not run before CI: macOS and Windows hosts.

## Publish (2026-12-07)

The user's choices (b16/DECISIONS.md, V): build 15 goes to universe
only (B16-D75, 2026-12-07); the GitHub Release and PyPI wait for
RELEASE.md's one-time setup and go out together later (rejected: conda
and GitHub now with PyPI later; the setup first for all channels). The
setup is not done (V, 2026-12-07): the repository has no environments
(pypi, testpypi) and immutable releases are off. So release.yaml's
rehearsal (R_ZIG_RELEASE, testpypi) waits with them, and the conda
rehearsal is a build.yaml dispatch without CONDA_PUBLISH. The tag
v4.6.2-15 was free (V, before PR #63).

| step | result |
|---|---|
| `gh pr merge 63` | user, 2026-12-06 22:55 UTC, merge a030ea4 (SEC-1 above; its gate: build-r's full tier and upstream-zig on 6798e2c, the stress gate cited from round 6, SEC-1 d) |
| R0, the rehearsal: `gh workflow run build.yaml --ref main`, no CONDA_PUBLISH | run 47713046879 (22:55 UTC). Attempt 1 failed only on its 5 ubuntu-latest jobs: the toolchain job's zig lazy fetch of make-4.4.1.tar.gz from ftp.gnu.org timed out, and the 4 jobs that download its archive followed; every other job passed, the 6 conda-package jobs included. Attempt 2 (`gh run rerun --failed`, which reran the 22 jobs that need the toolchain matrix, not only the 5): success, packaging and conda-publish skipped by design. A second dispatch, 47713497548, was cancelled by the user (a duplicate) |
| R0's packages | 7 r-zig `_15` per unix subdir and 8 per Windows subdir (After 1's count); linux-64 r-zig-slim's etc/ldpaths, sourced with LD_LIBRARY_PATH unset, empty (R_LD_LIBRARY_PATH empty too) and set, gives no empty element (V) |
| `gh variable set CONDA_PUBLISH --body true` | user, 2026-12-07 13:20 UTC |
| P1, the publish: `gh workflow run build.yaml --ref main` | run 47829411011 on a030ea4, dispatched 13:20 UTC. conda-publish success at 14:07 UTC: 44 files on universe (`rattler-build upload prefix --skip-existing` per subdir, through OIDC). Run conclusion: success, every job (packaging skipped by design) |
| `gh variable delete CONDA_PUBLISH` | done (user; `gh variable list` shows only ENABLE_HOSTED_JOBS) |
| release-check.yaml, conda | run 47839397728 (v4.6.2-15, dispatched 14:13 UTC): success, read row by row. ubuntu-latest, ubuntu-24.04-arm, macos-latest, macos-15-intel, windows-latest and windows-11-arm each install r-zig-slim and r-zig-toolchain `==4.6.2=*_15` from universe; relocate-check: R.home() in the cached env, `R CMD config CC` the env's zig-cc (gcc.exe on Windows), its two C libraries and the Fortran one build and load, install OK (RELEASE.md Publish 3) |

Main moved after P1 (V): the user merged #64 (feat-just-works,
f6c00b3) and #62 (b16-wave-a, b8c9784) on 2026-12-07, 14:40 to 14:41
UTC. P1 and release-check ran on a030ea4 and are not affected; a
release.yaml run for P1 would now stop at its "only docs since the run"
check. Whether build 15 still gets a GitHub Release and PyPI upload, or
the first is build 16's, is open (I; the user's call, B16-D75).

## After (RELEASE.md "After")

| check | host | result |
|---|---|---|
| 1. universe at `_15` | gamma, universe's repodata.json | 44 files: seven on linux-64, linux-aarch64, osx-64, osx-arm64; eight on win-64 and win-arm64 (r-zig-tcltk on win-arm64 from build 15, and r-zig-native-tools) (V) |
| 2. a fresh universe environment, six platforms | GitHub, release-check 47839397728's conda leg | as in Publish, above; no host check of build 15 from universe in this record |
| 3. macOS minos 13.0 | none | not recorded for `_15` (build 14's: 74 Mach-O files, all 13.0; build 15 builds them with the same zig and floor: I) |
| 4. the github and pypi legs, L5 | none | not run: nothing is published there (B16-D75) |

Build strings (V, universe's repodata, 2026-12-07):

| subdir | r-zig-slim | r-zig-toolchain | compilers, build-tools, extras, recommended, tcltk | native-tools |
|---|---|---|---|---|
| linux-64 | h3e03716_15 | hd27fc9b_15 | h50fdccf_15 | none |
| linux-aarch64 | h0122563_15 | hef5ceb6_15 | h1d9d5c3_15 | none |
| osx-64 | h9825941_15 | h8db8318_15 | h7287305_15 | none |
| osx-arm64 | ha6b6fea_15 | h01ca926_15 | h73f584d_15 | none |
| win-64 | hb04b5bb_15 | h36bc318_15 | h6edb79f_15 | h8cdcc19_15 |
| win-arm64 | he73fba8_15 | h53de3ed_15 | h2961b48_15 | h28b3ff1_15 |

r-zig-slim's hashes are build 14's; r-zig-toolchain's, the groups' and
native-tools' changed (their dependencies changed).

Open after the publish:
- The prune of build 14 from universe (B16-D73, the user's, 2026-12-06):
  every r-zig-* `_14` file on the six subdirs (43 files), for SEC-1.
  It waits for libs-zig-pixi: its r-consumer jobs pin r-zig-slim and
  r-zig-toolchain `*_14` on its main; its move to `*_15` (its PR #23)
  must be merged and confirmed first. B16-D74's GitHub Release and PyPI
  deletions of build 14 do not apply: build 14 was never published
  there (correction of 2026-12-07, V: no release, no tag, the six PyPI
  names unknown on pypi.org and test.pypi.org).
- The first GitHub Release and PyPI upload (B16-D75): after the
  one-time setup (the pypi and testpypi environments, the trusted
  publishers, immutable releases), with release.yaml's rehearsal.
- The recipe comment on the published number (RELEASE.md After 5),
  README's "newest is build 15; build 16 is next" and the release
  table of `.github/devdocs/README.md`: written with this record, at
  the 15 to 16 bump (build 16's top pull request).

## Gate on 079a4d2 (CI rounds 5 and 6)

Round 5 ran series 122 to 129 on 089d87e. Its Windows build legs all
stopped at "rzig tests" (F81, a test of vendor.zig's linux renaming on
a Windows host), and tls-bind.R failed on a DNS timeout in one macOS
leg (F82); its stress runs had only network rows (R5-N1, R5-N2), and
its full and openblas runs Unexpected 0 on every leg. Round 6 ran
130 to 132 on 079a4d2, created 2026-12-05 by the user's block
(b15/fixround-r6/final/COMMANDS.txt), and is the gate. Read row by row
(V: b15/ci6r/; findings R6-N1 to R6-N6 and the user's R-D72, R-D75,
R-D76 in b15-release PLAN.md, "CI round 6 on 079a4d2").

| run | what | result |
|---|---|---|
| 47509675395 | build-r, pull_request, full tier | success: 37 of 37 (toolchain 6, default, full and minimal 6 each, openblas 5, conda-package 6); the PR's checks 47 pass, 2 skipped |
| 47509675283 | upstream-zig, pull_request | success: 12 of 12 |
| 47509682996, 47509685817 | build.yaml dispatches A and B | linux and Windows legs success; their macOS legs still in GitHub's queue at the merge (R-D76: read after it). A against B: 18 of 18 toolchain archives the same bytes, R archives only N15-4's classes, no PE member different (R6-N6) |
| 47509665496 | stress 1: tree and conda, strict, libs smoke | failure: three macOS legs, all network (R6-N2 arrow timeout in a source fetch and DNS skips, R6-N3 the artifact upload, R6-N4); the other 9 legs Unexpected 0; attempt 2 of the three legs after the merge |
| 47509669018 | stress 2: upstream zig | success: 6 of 6 legs Unexpected 0 |
| 47509672454 | stress 3: the full variant | failure: windows-11-arm toolchain, F-R3-1 (R6-N1; rerun 47520673581 success, Unexpected 0); macos-15-intel DNS, 13 rows (R6-N5, no rerun, R-D75); the other 4 legs Unexpected 0 |
| 47509675439 | stress 4: openblas, five runners | success: Unexpected 0 |
| 47509679455 | the Windows on ARM probe | success: tok:rustup install-failed (?) as before |

- V, round 5's open items now shown: Windows' libcurl private
  (Schannel, no libssl or libcrypto import) on both Windows arches;
  private names on linux-aarch64 and osx-64 as on the other unix legs;
  fonts on the default and full legs; the packages' libcurl apart from
  R's in either order on the 12 unix default, full and minimal legs;
  the wheel test on 6 of 6; the ERR trap on windows-11-arm's
  conda-package job; foldconst77 fail-package on macOS as expected
  for flang-zig build 0 (build 16 pins build 1, N15-28).

Verdict (V): every failure of round 6 is the network (R6-N2 to R6-N5)
or F-R3-1 (R6-N1, rerun green); no build, check or test failure. The
gate is met.

## Gate on 7701375 (CI round 4)

Round 4 ran series 114 to 121 on head 7701375 (tree 51c6f6e63c42),
created 2026-12-04 by the user's block
(b15/fixround-r4/final2/COMMANDS.txt). SOURCE_DATE_EPOCH: 1796384902
(7701375's commit time) in the dispatches and the stress runs,
1796384908 (the merge commit) in the pull request's runs. All 177 jobs
have head_sha 7701375 and run_attempt 1. Each table was read row by
row (V: b15/ci4r/synthesis.md, read-build/notes.md,
read-stress/notes.txt, topics/notes.md; a critic's corrections W1 to W7
applied, critic/notes.md). The findings R4-N1 to R4-N11 and the user's
decisions R-D64 to R-D70 are in b15-release PLAN.md ("CI round 4 on
7701375").

| run | what | result |
|---|---|---|
| 47328506373 | build-r, pull_request, full tier | failure: 34 of 35 jobs that ran; windows-11-arm / full (job 145040911874) failed R's reg-tests-1c, `t2/t1 < 30` with 40, a timing flake (R4-N1, R-D64 a: rerun) |
| 47328506235 | upstream-zig, pull_request | failure: 11 of 12; windows-11-arm / default (job 145037642785) verify-package scenario 5, mv "Permission denied" (b15-release F73; fixed by 123) |
| 47328519835 | build.yaml dispatch A | success: 35 of 35 |
| 47328523619 | build.yaml dispatch B | failure: 34 of 35; windows-11-arm / default (job 145095218956) pkg-parity, one rzig trace line missing on the zig path and no message (F74, F75; 124), so no check, no verify-package and no slim windows-11-arm archive in B |
| 47328497556 | stress dispatch 1: conda-forge zig, tree and conda, strict, libs smoke | success: 18 jobs |
| 47328502384 | stress dispatch 2: upstream zig | failure: macos-latest / tree (job 145033805217): DNS, Biobase and abind download-failed, DESeq2, scran and rstan skipped (R4-N2) |
| 47328506721 | stress dispatch 3: the full variant | failure: macos-15-intel / tree / full (job 145044965622): about 12 minutes of DNS failures, 8 unexpected rows, none for a build reason (R4-N2) |
| 47328511154 | stress dispatch 4: openblas, five runners | success: 10 jobs |
| 47328515439 | the Windows on ARM probe | success: tok:rustup install-failed (?) as in rounds 1 to 3 |

- V, the build runs: toolchain 24 of 24, conda-package 18 of 18 (every
  package `_15`, names and build hashes PR == A == B == round 3); config
  parity 75 of 75 (324 cases on linux and macOS, 333 on Windows);
  verify-tree and smoke 75 of 75; pkg-parity 74 of 75; check 73 of 74
  that ran; verify-package 57 of 58; wheels 18 of 18. No `##[error]` or
  `##[warning]` beyond the failures.
- V, the series: check skipped R's bootstrap on 74 of 74 legs and
  verify-package on 58 of 58 (115, N15-24 fixed); A against B 0
  differing PE, ELF or Mach-O members (round 3: 158 PE pairs), the 18
  toolchain archives and 24 non-R wheels the same bytes, the R archives
  only R's known classes (N15-4); 178 archives and wheels with modes
  0644, 0755 and d755 only and macOS LC_BUILD_VERSION minos 13.0, sdk
  27.0 (116, 117; C-1 itself needs a host chain, R4-N4); 30 of 30
  stress reports written whole (118); 18 of 18 wheel tests (119);
  foldconst fail-package on 10 of 10 macOS legs and ok on 19 of 19
  others, win-64 for the first time (120; R4-N5); an errtrap artifact
  for each of the 3 failed windows-11-arm jobs, each naming its script
  line, and no silent exit (121; R4-N3).
- V, stress: on the 29 full legs 0 missing, 0 extra and 0 mismatched
  rows (53 targets on linux and macOS arm64, 52 on macOS x86_64 and
  Windows), 0 timeouts; arrow on macos-15-intel ok 5 of 5 (29.0 to
  52.8 min); the known non-ok rows as before (cxxmix ? on macos-latest,
  arrow fail-abi on windows-latest and fail-package on windows-11-arm).

Round 4's verdict (V): green but five jobs: R's timing test on
windows-11-arm (a flake, R-D64), two windows-11-arm failures fixed or
instrumented in round 5 (F73; F74 and F75), and two macOS stress legs
lost to DNS (R4-N2). Round 5 (series 122 to 128) is the final gate,
with the same nine runs; what it has to show is in b15-release PLAN.md
("CI round 4 on 7701375", last paragraph).

## Gate on 6db481e (CI round 3)

PR #61 has the labels full-ci and upstream-zig (V: b15/DECISIONS.md,
"PR #61 fix round pushed"). Round 3's runs were created 2026-12-03,
17:06:27 to 17:06:41 UTC, by the user's block
(b15/fixround-r3/COMMANDS.txt:39-45). The dispatches' and stress
toolchain jobs' SOURCE_DATE_EPOCH is 6db481e's commit time 1796317582
(V: A job 144474772498:134, B job 144491258329:147, stress job
144439228470:145); the pull request's runs build the merge commit,
1796317591 (V: job 144504594777:158). Every build leg uploads
bootgate's lists after the build and after check, as the artifacts
bootgate-lists-<env>-<os>[-upstream] (113): the input of N15-24. Each
result is read row by row, never from a job's status alone (V:
b15/ci3r/read-build/ and read-stress/, every log and job JSON saved;
a critic re-fetched 17 claims with gh and confirmed all,
b15/ci3r/critic/).

| run | what | result |
|---|---|---|
| 47158556967 | build-r (build.yaml), pull_request, full tier: 6 toolchain jobs, 23 legs (openblas on five platforms), 6 conda-package with conda-consume | success: 35 of 35 jobs that ran (packaging and conda-publish skipped by design); every leg green (below) |
| 47158557098 | upstream-zig, pull_request | success: 12 of 12 (6 toolchain, 6 default legs); verify-package runs its toolchain pass and prints the "no build pass" note on 6 of 6 (job 144516561619:5322-5323) |
| 47158575322 | build.yaml dispatch A on build15 (H2 a) | 34 success, 1 failure: windows-11-arm / full, job 144474772498, `pixi run -e full verify-tree` printed its first line and exited 1 after 3.3 s with no message (:2002-2003): F-R3-1b (Findings). Its build step passed (:1976 "zig-built R OK") |
| 47158580169 | build.yaml dispatch B on build15: the second run of one commit (b15-release F57, F60) | success: 35 of 35. A against B: all 18 toolchain group archives the same bytes; base and recommended archives differ only by F60's known classes (6c, "Two dispatches") |
| 47158537230 | stress dispatch 1: conda-forge zig, six runners, tree and conda (channel local), strict, libs smoke | success: 12 legs, "Unexpected (!): 0" on each; linux 52 ok (e.g. 144449938201:1124); macos-latest 51 ok, 1 smoke-failed cxxmix (?; 144449938752:1978); macos-15-intel tree 50 ok, arrow timeout 60.34 min (?; 144449938450:1954), conda 51 ok (arrow ok 47.23, 144449938342:9298, :9458); windows-latest 50 ok, arrow fail-abi (144449938998:1486); windows-11-arm 50 ok, arrow fail-package (144449938909:1387); libs smoke 21 PASS, "ALL_PASS: TRUE" |
| 47158542943 | stress dispatch 2: upstream zig, six runners, tree, strict | failure, 4 jobs, none from the tree (Findings, F-R3-1): macos-15-intel toolchain 144439228470 (network: ftp.gnu.org timeout, :387-390) and its tree leg 144449321549 (no toolchain artifact, :576); macos-latest tree 144449320098 (network: 2 download-failed dependencies, DESeq2 and scran skipped, :2006); windows-11-arm tree 144449320260 (F-R3-1, :480-489). ubuntu-latest and ubuntu-24.04-arm 52 ok, windows-latest 50 ok and arrow fail-abi (144449319759:1502) |
| 47158549181 | stress dispatch 3: the full variant, six runners, tree, strict | success: 6 legs, "Unexpected (!): 0"; macos-15-intel 51 ok, arrow ok 52.2 min (144453618450:1953, :2113); macos-latest cxxmix smoke-failed (?); Windows arrow as dispatch 1 |
| 47158559410 | stress dispatch 4: the openblas variant, five runners (no windows-11-arm, OB5-R2 c), tree, strict | success: 5 legs, "Unexpected (!): 0"; macos-15-intel 50 ok, arrow timeout 60.34 min (?; 144467416809:1169), job 294.1 of 360 minutes (F-R2-6) |
| 47158566427 | the Windows on ARM probe: windows-11-arm, conda, rows `rustup cgo`, rustup's Rust | success: "1 install-failed, 4 ok. Deps 2 ok" (144461113837:8995): rxtpl, svtpl, cgo, gifski:rustup ok; tok:rustup install-failed, class package (? ; b15-langs F29), as rounds 1 and 2 |

The build runs' legs (V, b15/ci3r/read-build/legs-table.tsv, 75 legs;
cxf2.tsv; toolchain.tsv; conda-package.tsv):
- 74 of 75 legs green in every step (the 75th is F-R3-1b). Config
  parity "in all 324 cases" on 52 of 52 linux and macOS legs, 333 on 22
  of 22 Windows legs (e.g. PR jobs 144504594777:751, 144504594384:1061);
  the contract passed 74 of 74; rzig-test 277/277 on linux and macOS,
  246/277 with 31 skipped on Windows.
- check on 74 legs: no FAILED, WARNING or ERROR line; the NOTE and
  shown-diff bodies are byte-equal to round 2's (the known differences
  below). verify-tree 74 of 74, its record counts equal to round 2's
  per OS and variant; smoke, pkg-parity and hermetic 74 of 74;
  recommended 53 of 53; verify-package both passes 53 of 53; wheels on
  18 minimal legs, six at 4.6.2.post15 each, wheel test passed 18 of 18.
- 24 toolchain jobs and 18 conda-package jobs green: 7 variants (8 on
  Windows), every package `_15`, overlink 0, tcltk OK, consume OK; build
  strings equal to round 2's in PR, A and B.
- openblas smoke: macos-15-intel Sandybridge 3 of 3; macos-latest
  prints no core (known); ubuntu-24.04-arm neoversev2; ubuntu-latest
  SkylakeX or Cooperlake; windows-latest Zen, and Haswell on B's Xeon
  Platinum 8370C (144491259179:1040-1041), where linux picks SkylakeX on
  the same CPU model (144504595739:719-720); why: I (conda-forge's
  win-64 OpenBLAS core list or the OS's AVX-512 state), not gated.
- macOS flang folding warnings: 314 per conda-zig leg, 308 upstream, as
  round 2 (F-flang-fold, Known issues).
- N15-24: check ran R's bootstrap again on 13 of 74 legs (ubuntu-latest
  1 of 13, ubuntu-24.04-arm 4 of 13, windows-latest 1 of 13,
  windows-11-arm 7 of 9, macOS 0 of 26), and verify-package for the
  first time on CI on 1 of 49 (A windows-11-arm / minimal, job
  144474772310:4621 and :6004). Cause: b15-release F69; fix: 115.

Stress rows (V, b15/ci3r/read-stress/, check.py over 28 reports): the
27 full legs have exactly packages.tsv's rows for their OS (52 on
linux and macOS arm64, 51 on macOS x86_64 and Windows), 0 missing, 0
extra, 0 expect mismatches, 127 dependencies; the only Unexpected rows
are dispatch 2's macos-latest network pair. Against round 2, row by row
the same except arrow on macos-15-intel (below), dispatch 2's failed
legs and three package versions (RcppEigen, ggplot2, sf; all ok). Conda
legs' build strings equal round 2's.

Round 3's verdict (V): green except five failed jobs, none from the code
under test: three network failures in stress dispatch 2 (one of them
the tree leg whose toolchain artifact was never made) and two
windows-11-arm silent exits (F-R3-1 and F-R3-1b; cause I). The
macos-15-intel openblas stress leg's margin to the job limit fell to
65.9 minutes (F-R2-6).

Round 2 on 65671a6 (before 112 and 113), read row by row (V:
b15/ci2r/, its critic/ and late-macos/): build-r 47035215638 (the pull
request's), dispatch A 47035226617 and dispatch B 47035230332 failed on
F-R2-1 (windows-11-arm / openblas, 3 of 3; withdrawn by 112) and on the
network (F-R2-3, F-R2-4); every other build leg passed. upstream-zig
47035215660 passed. Stress 47035207244, 47035211804, 47035215836,
47035219145 and the probe 47035222658 passed, with "Unexpected (!): 0"
on all 30 dispatch legs. Round 1 on 1f304a99 (b15/ci1/) stopped at the
Windows contract on all 26 Windows legs (CX-J1, fixed by 109c), and
ran R's bootstrap again in check on 52 of 52 linux and macOS legs
(CX-F2, fixed by 110; b15/DECISIONS.md, CI round 1).

### Round 4: what it had to show

The user's choice (b15/DECISIONS.md, "User answers (~00:00Z
2026-12-04)"): one more round before the merge, on series 114 to 121,
with the same five stress dispatches (dispatch 4 on five runners), the
probe and the two build.yaml dispatches; the pull request's runs start
with the push. What round 4 has to show, beyond round 3's rows: every
leg's check and verify-package print "bootstrap inputs unchanged"
(115, N15-24), the Windows archives of A and B without the PE build-id
difference (115, I), the archives' modes and macOS make and zip bytes
(116, 117: the Windows wheels and macOS build-tools change once),
foldconst fail-package on macOS and ok elsewhere (120), and an errtrap-*
artifact if a windows-11-arm leg exits silently again (121). Its
results are in "Gate on 7701375" (above); round 5 became the final gate
(b15-release R-D64 to R-D70).

### Counts that changed since round 1 (V)

- rzig-test: 277/277 tests on every linux and macOS leg (round 1
  275/275), 246/277 with 31 skipped on Windows (244/275); the check
  suite 70 (68). The two new tests are RC-1's (108). Source:
  b15/ci2r/critic/round1-differences.tsv, row 8; the host chains'
  mergelog-r2.md, "Differences". Round 3 the same.
- The contract's config-parity: "R CMD config (rzig) matches R's script
  with make in all 333 cases ... (3 SHELL cases left out on Windows)"
  on Windows (b15/ci2r/build-windows/logs/144025152663.log:1037), 324
  cases on linux and macOS (build-linux/logs/144025152899.log:713).
  Round 1: 309 and 306. 109c added the cases and 111 four Windows-parent
  ones (b15-native PLAN.md:1295-1296).
- busybox patch 0004's check (recipe/test-build-tools.R): "busybox
  makes, copies, moves, archives and removes a tree of N characters:
  OK", with N set by the prefix: 292 to 293 on windows-11-arm
  (build-pkg/logs/144009581765.log:5890, 293; 144009625622 and
  144009635907, 292), 290 on windows-latest (144009625647.log:5916);
  round 1 292 to 293. kappa's tree is 286 characters in round 1 and 287
  in round 2, delta's Windows VM 293 (host chains round 2).

### Known differences in R's check (not gated)

Each is also in round 1 or in build 14's logs (V,
b15/ci2r/critic/handover-checks.tsv and round1-differences.tsv). Log
paths are under b15/ci2r/. Round 3's bodies are byte-equal to round
2's (V, b15/ci3r/read-build/notes.md: tools-Ex 74 of 74, stats-Ex 10
of 10 ubuntu-24.04-arm non-openblas legs and 9 of 9 windows-11-arm,
datasets and iec60559 9 of 9 windows-11-arm, reg-plot.pdf 74 of 74).
- tools-Ex.Rout NOTE on every leg: grid's vignette metadata
  (feat-no-host-paths PLAN.md:2936). build-windows/logs/144025152728.log:5372,
  build-linux/logs/144025152899.log:4035.
- reg-plot.pdf: a text-position diff on every OS that reaches it; R
  does not gate that comparison (feat-zig-build/TODO.md:149-153).
  144025152728.log:5514, 144025152899.log:3937.
- stats-Ex.Rout NOTE (HoltWinters(co2), "optimization difficulties";
  chain-arm64 CA-3): on ubuntu-24.04-arm default, full and minimal (9
  of 9; 0 of 3 openblas legs) and on windows-11-arm (12 of 12,
  byte-identical to build 14's job 141528985639, :5349).
  144025152899.log:4051, 144025152728.log:5396.
- windows-11-arm only, also in build 14's job 141528985639 (:5413,
  :5430): datasets.Rout (the last digit of three numbers str() prints;
  I: the same printing path as N15-23) and iec60559.Rout (subnormals
  printed as `10.000000e-309`, N15-23). 144025152728.log:5460, :5476.

### The stress rows whose expect is `?`

As round 2's readers found them (b15/ci2r/stress-*/q_expects.tsv,
critic/q_expects-merged.tsv, late-macos/stress/). No `?` row failed a
strict leg, and none changed status from round 1 where both rounds ran
it, except arrow on macos-15-intel (dispatch 1 conda ok -> timeout,
dispatch 4 openblas timeout -> ok; runner speed, the arrow row below).
Round 3 (V, b15/ci3r/read-stress/q_expects.tsv, 152 rows): every `?`
row ok except arrow's timeout on macos-15-intel tree and openblas (ok
47.23 min on conda and 52.2 on full; those runners were faster: row
minutes without arrow 142.0 and 158.5 against 188.1 and 198.4,
speed.txt, I), cxxmix crash on 5 of 5 macos-latest legs, and tok:rustup
in the probe. stress/packages.tsv is not changed here.

| row | expect | round 2 result |
|---|---|---|
| rfront, gifski | ? | ok on 30 of 30 legs |
| cgo | ? | ok on 30 of 30 legs and in the probe |
| tok | ? (linux, macOS) | ok on 20 of 20 legs |
| autovars, rstan | ? (Windows) | ok on 10 of 10 Windows legs |
| cxxmix | ? | ok on 25 legs; smoke-failed, class crash, on macos-latest 5 of 5, as in round 1 (b15-stress F23, N15-12) |
| arrow | macos-x86_64=? | macos-15-intel: ok 3 of 5 (37.19, 40.57, 46.86 min), timeout 2 of 5 (60.02, 60.34 min): runner speed, as e105298 says |
| rxtpl, svtpl, gifski:rustup | ? (probe) | ok (gifski:rustup 15.57 min) |
| tok:rustup | ? (probe) | install-failed, class package (b15-langs F29, expected) |

### Hosts

The round 2 host chains (2026-12-03, UTC) ran tree ef5f87c3: 65671a6
with 112, which is round 3's tree d7759fd6 without 113. 113 changes
only build-r.yaml's bootgate-list steps, b15-release PLAN.md and the
backlog (V, `git show --stat 6db481e`), none of which a host chain
runs. 112 changes no input of a linux, macOS or win-64 build (V: its
file list; the lock lost only the win-arm64 openblas env), and no
host chain built win-arm64. Lock 3e8d3cdbbc30, SOURCE_DATE_EPOCH
1796271954. Record (V): b15/final/chains-r2-consolidated/mergelog-r2.md.
- omega, linux-64, both zigs (14:12-15:36): 108 steps, all rc 0: the
  toolchain jobs, the default, minimal, openblas and full legs with
  contract (324 cases), pkg-parity, check, recommended, hermetic and
  verify-package, the wheels, conda-package and conda-consume, stress
  `--strict all` 52 ok (rows = CI round 2's job 144017653342); 0
  bootstrap reruns in 12 gated steps. Its toolchain group archives
  differed from CI's bytes at the same SOURCE_DATE_EPOCH (C-1: umask
  modes, fixed by 116).
- delta, linux-aarch64 in docker under qemu-user, both zigs
  (14:15-19:32): every step rc 0 but verify-package in a plain
  debian:12 (no xz: b15-release F30, R-D27, expected), which passes
  with xz-utils; the toolchain archives are CI's bytes; 0 reruns in 7
  gated steps.
- delta's Windows Server 2025 VM, win-64, both zigs (14:07-18:30):
  every leg rc 0 (package-toolchain's first try lost the network);
  contract 333 cases; stress `--strict all` 50 ok and arrow fail-abi
  (= CI); the toolchain archives and four group wheels are CI's bytes;
  each new flavor's second build ran R's bootstrap again (C-3, N15-24);
  a harness fault (a per-step GUID in a variable not named GITHUB_*,
  C-4) was fixed and its legs replayed (RA, RU).
- omicron, osx-arm64 and osx-64 under Rosetta (14:21-15:42): the
  openblas, full, default and upstream legs build, verify, smoke and
  check ok on both arches (reg-tests-1e OK with OpenBLAS). The network
  steps (hermetic's CRAN, verify-package's TLS, stress nloptr and maps,
  conda-package) failed or were skipped: the scratch was outside the
  host firewall's rule (C-9; the host, not the tree; CI round 2 has each
  green). compilers and extras are CI's bytes, build-tools is not (C-1:
  the macOS SDK field, fixed by 117).
- kappa, win-64, Windows 11 (14:08-20:41): every phase rc 0;
  config-parity 333 cases in 10 parent contexts with both zigs; J2 18
  of 18 per zig; stress `--strict all` = CI and round 1; the DLL scan:
  120 DLLs, 0 with bad imports, 0 msvcrt, all UCRT; the toolchain
  archives and four group wheels are CI's bytes; phase A's harness
  fault redone as A2 (4 skips, one base sha); B's verify-package ran R's
  bootstrap again (C-3's shape).

On round 3's tree d7759fd6 (2026-12-03 and 04; input `git archive` of
6db481e, sha256 a0163b05dd1e; lock 3e8d3cdbbc30 before and after every
phase; SOURCE_DATE_EPOCH 1796317582):
- omicron's Windows 11 on ARM VM, win-arm64, the first win-arm64 chain
  on a host (V, b15/final/chain-winarm-vm-r3/critic/mergelog-winarm-vm-r3.md):
  F-R3-1 not reproduced: the exact CI step passed 55 of 55 times (C:
  NTFS 25, Defender on 10, a ReFS Dev Drive D: at CI's paths 20) and
  3 x 1500 command substitutions under the env's bash failed 0 times;
  the harness gave bash files, not pipes, as stdio. Every phase green
  after network or harness retries (zig's lazy cmake fetch,
  "HttpConnectionClosing", twice; stress run 1's harness "unbound
  variable"): contract 333 cases, check as CI's, 6 wheels, wheel test
  passed, 8 conda packages with dispatch A's build strings, stress
  `--strict all` 50 ok and arrow fail-package, its 178 rows equal to CI
  dispatch 1's job 144449938909 in expect, status, class and first
  error; the toolchain archives are dispatch A's and stress dispatch
  2's bytes. N15-24: the full flavor's check ran R's bootstrap again
  (11 include/ headers with new mtimes, the include WriteFile), the
  other three flavors skipped.
- delta's Windows Server 2025 VM, N15-24 (V, b15/n1524/ and
  b15/fixround-r4/topics/n1524/notes.md): the second build of a fresh
  flavor ran R's bootstrap again for 10 top-level headers zig had
  rewritten with the same bytes, which found the cause (b15-release
  F69: zig 0.17.1's cache and inputs written in the clock tick of a
  step's cache check). With 115 on the same tree: that build, a racy
  touch of the stub .def, the generated headers and zzz.R, then check
  and verify-package all skip; a one-byte header change runs it; R.dll,
  Rgraphapp.dll, Rterm.exe, utils.dll and stats.dll have one SHA-256
  across zig's o/ dirs; contract 333 cases; rzig-test 246/277 with 31
  skipped. The same cases pass on omega, omicron osx-arm64 and the
  win11-arm VM (115's record, R-D55).
- Round 4's other topics were tested on omega, omicron, delta's VM and
  the win11-arm VM; each commit's record names its hosts and logs
  (b15-release F70 to F72; b15-stress F35 to F37; b15-wheel F44).

## 6c: before build 15's release

The list in chore-release-12/BACKLOG.md, "6c". Status from CI round 2
(V) unless the line says otherwise; round 3 repeats every pass below
(V, b15/ci3r/read-build/notes.md, read-stress/notes.txt), round 4 again
but its five failures (Gate on 7701375), and round 5 is the final
gate. Log paths are under b15/ci2r/.

| item | status | evidence |
|---|---|---|
| The release gate: a PR with full-ci and upstream-zig, the four strict stress dispatches, the Windows on ARM probe, every table read row by row | round 3's nine runs on 6db481e and round 4's on 7701375 read row by row (Gate); rounds 1 and 2 too; round 5 on 122 to 128 is the final gate | V: b15/DECISIONS.md "PR #61 fix round pushed"; b15/ci1/, b15/ci2r/, b15/ci3r/ |
| CX-F2: every leg's check and verify-package print "bootstrap inputs unchanged" | met on 7701375: check skipped on 74 of 74 legs, verify-package on 58 of 58 (115). Not met on 6db481e. Round 2: verify-package skipped on every leg, check on 22 of 22 macOS legs, 21 of 26 linux, 15 of 26 Windows (F-R2-5). Round 3: check reran on 13 of 74 legs, verify-package on 1 of 49. Cause found (b15-release F69), fixed by 115 (R-D55); round 4 shows it (N15-24) | V: critic/cxf2-all.tsv, handover-checks.tsv (c)1.1 and (c)1.2; late-macos/build/notes.txt; b15/ci3r/read-build/cxf2.tsv |
| Two dispatches of one commit (SOURCE_DATE_EPOCH, b15-release F57, F60) | round 2: the 15 comparable toolchain group archives, the 16 group wheels and the Windows zips of one tree are the same bytes in A and B; macOS not comparable (F-R2-3). Round 3: all 18 toolchain archives and 4 of 6 wheels per OS the same; the base and recommended archives and the r_zig and r_zig_recommended wheels differ only by clocks, tempdir() paths, the .rdx indexes and RECORD, on Windows the PE TimeDateStamp and RSDS GUID (158 members, plus the 24 of the zip A did not make: round 2's 182) and Meta/package.rds folding (4 members); macOS, compared for the first time, only by the first four (b15-release F60's open item, N15-4) | V: archives/shatable.tsv, archives/analysis/pe-diff.tsv; handover-checks.tsv (c)5.1 to (c)5.5; b15/ci3r/read-build/archives/ |
| windows-11-arm: ND-D6's launcher | pass, conda-package win-arm64 3 of 3: "the launcher's 87 names ... and cygpath from R: OK" | V: build-pkg/logs/144009581765.log:5868 |
| windows-11-arm: F32's rule | pass: "== DLL closure verified" on 12 of 12 windows-11-arm legs | V: build-windows/logs/144025152728.log:973 |
| windows-11-arm: r-zig-tcltk's tests | pass, 3 of 3: 8 variants, "conda tcltk OK: Tcl 8.6.13 ; Tk up" | V: build-pkg/logs/144009581765.log:6851 |
| windows-11-arm: busybox patch 0004 | pass: the long tree's check OK, 292 to 293 characters on windows-11-arm (290 on windows-latest) | V: Counts, above |
| windows-11-arm: the openblas legs | withdrawn from build 15 after F-R2-1 (OB5-R2 c, 112); backlog N15-21 | V: b15-blas F33 to F41 |
| The macOS openblas legs (series 058) | round 2: 5 of 6 legs ran, all passed smoke and check; B's macos-latest leg stopped at its toolchain download (F-R2-3). Round 3: 6 of 6 passed ("OpenBLAS Core: Sandybridge" on macos-15-intel, no core printed on macos-latest) | V: handover-checks.tsv (c)1.9; late-macos/build/notes.txt; b15/ci3r/read-build/openblas-smoke.tsv |
| nloptr (series 060) | ok on every stress leg, conda legs included; round 3 ok on 27 of 27 full legs | V: handover-checks.tsv (c)3.8; late-macos/stress/; b15/ci3r/read-stress/notes.txt |
| ziptime with upstream zig on Windows | pass: 2210 entries (x64), 2193 (ARM) at 2026-12-03 04:26:00 | V: build-pkg/logs/144021220193.log:5689, 144021220263.log:5664 |
| W11 on macOS, linux-aarch64 and win-arm64 | pass: "r-zig's and zig's texts (16 of zig ...)" in the records line of every leg; the upstream legs carry ziglang's set (lib/libtsan/LICENSE.TXT) | V: handover-checks.tsv (c)1.3, (c)2.3 |
| release.yaml's and release-check.yaml's first runs (the rehearsal) | not run: they run only on main, after the merge (RELEASE.md "Rehearsal") | V: b15-release "Not done here" |
| chain-arm64 CA-3 (stats-Ex on aarch64) | known, not gated (Known differences, above) | V: build-linux/logs/144025152899.log:4051 |
| CA-4 (openblas threads) | not slower: the arm64 openblas contract took 177, 188 and 198 s against default's 204, 205 and 192 s (PR, A, B) | V: build-linux/step-times.tsv |
| The DLL scan (dispatch 1 Windows, "all UCRT"; not a 6c line, the handover's (c)3) | no CI source: no dllscan in the workflows, stress scripts or logs (round 3 the same). The hosts' scans of the full Windows stress: 120 DLLs, 0 bad imports, 0 msvcrt, all UCRT, the synchronization API set only in gifski.dll and magick.dll (kappa and delta's VM, round 2; kappa round 2 of b15-langs, PLAN.md:826-828) | V: b15/final/chain-kappa-r2/logs/kappa/all-cf/dllscan.log:1-2, chain-vm-r2/logs/vm/all-cf/dllscan.log:1-2 |
| ST12 | sent 2026-12-02 (next section) | V |
| C-1 on the hosts (R4-N4) | met on 7701375 (V): omega linux-64 (umask 0002) compilers, build-tools and extras, and omicron osx-arm64 (umask 0022) the same three, at SOURCE_DATE_EPOCH 1796384902, all byte-identical to dispatch A 47328519835; osx-64, linux-aarch64, Windows and upstream-zig archives not rebuilt on a host | V: b15/fixround-r5/c1-host/notes.md, omega/sha256.txt, mac/sha256.txt; b15/ci4r/critic/A-tc.txt; b15-release R4-N4 |

## ST12: the stress lane's message to libs-zig-pixi

- (V, b15/DECISIONS.md "Final wave done, 2026-12-02") ST12 a:
  LIBS-MESSAGE-final.txt was sent to the libs-zig-pixi session on
  2026-12-02 by the main session, re-checked against the merged tree.
  Its first paragraph said "its pull request, branch build15, follows"
  in place of "pull request build15", as no PR existed yet.
- (V, same) libs-zig-pixi acknowledged it that day: zig-arrow 26.0.1
  became its slice 4, published 2026-12-02 (its run 46972177040: 17 new
  zig-* packages on win-64 and win-arm64). It moves its r-consumer job
  to `*_15` when we tell it that build 15 is on universe: we tell it
  at the release.
- r-zig's side (A1 a, the user, 2026-12-02): zig-arrow in the stress
  feature, a relock and an `arrow:ziglibs` row, in the next wave after
  this gate (N15-18).

## Decisions and the open ones (the user's)

From b15/DECISIONS.md (V); none open blocks the merge.

| id | what | options and status | record |
|---|---|---|---|
| H1 | the package tests' CRAN snapshot | decided a (2026-12-02): R_ZIG_CRAN stays Posit's 2026-11-27 for PR #61 (scripts/env.sh:253) and moves in the publishing PR (RELEASE.md "Before" 7) | b15/DECISIONS.md "User answers, handover menu" |
| H2 | two build.yaml dispatches on build15 | decided a (2026-12-02); run in rounds 2, 3 and 4 | same |
| N15-24 fix | check's bootstrap reruns | decided (2026-12-04): bootgate hashes the tree's bytes and the payload by content, with a per-file digest cache keyed by path, size and mtime; R's Windows binaries stripped (115) | b15-release R-D55 |
| C-1 | archive bytes across hosts | decided (2026-12-04): fix both, the mode rule and the macOS make and zip target (116, 117) | b15-release R-D56 |
| stress limit | F-R2-6, the job's 360 minutes | decided (2026-12-04): no step limit; the report written whole and a summary step (118); follow-ups N15-26 | b15-stress D22 |
| round 4 | one more round before the merge | decided (2026-12-04): round 4 with the fixes, then the merge | b15/DECISIONS.md "User answers (~00:00Z 2026-12-04)" |
| F-R3-1 | the windows-11-arm silent exits | decided (2026-12-04): the diagnostic ERR trap (121); TRAP-1 a, 121 as it is (no SIGPIPE record) | b15-release R-D57; N15-27 |
| round 5 | round 4's five failures and its findings | decided (2026-12-04): F73 (R-D58 a), F74 and F75 (R-D59 a), the fonts and TLS isolation (R-D60 to R-D63, R-D71), reg-tests-1c a flake to rerun (R-D64 a), a stress source cache in the backlog (R-D65, N15-32), the trap on every windows-11-arm job (R-D66, R-D68 a), foldconst split (R-D67), stress.R offline (R-D69 b), their platform parts in round 5's CI (R-D70 a) | b15-release, "CI round 4 on 7701375", F73 to F80 |
| FOLD | F-flang-fold for build 15 | decided (2026-12-04): ship with a known-issue note (NOTES.md) and the foldconst guard row (120); the fix: flang-pixi's next item, then a small r-zig build 16 that pins it (N15-28) | Known issues, below; b15-stress D24 |
| MACHO | F-macho-addend | decided (2026-12-04): build 15 ships with a known-issue note; a post-link bind check in rzig in build 16 (both zigs); an upstream zig report, filed by the user from b15/macho-addend/upstream/zig-issue-draft.md; a conda-forge feedstock patch only if upstream is slow (N15-25) | Known issues, below |
| BLD-5 | gen-subst.sh's four CC_VER and FC_VER lines, put back by hand after a capture | open: (a) two sed lines in gen-subst.sh, the guard kept; (b) as now; (c) into Zig with `zig build conda` (N15-1) | b15-rzig PLAN.md, "BLD-5" |
| PKG-2, N15-5 | a new Windows checkout's second build runs R's bootstrap once more | open: (a, recommended) `zig build --fetch` with the build's options first; (b), (c), (d). With 115 a step zig runs again with the same bytes no longer runs the bootstrap; whether F64's lazy fetch still does is round 4's (I) | b15-release F61 to F64; BACKLOG N15-5 |
| N15-4 | the base and recommended archives of two builds of one commit | open: (a) patches and flags (for the PE build ids: no PDB, now 115's strip, I until round 4); (b) RELEASE.md says so; (c) leave. Also the .rdx indexes, RECORD and windows-11-arm's package.rds folding; the hosts' C-1 is fixed by 116 and 117 | b15-release F59, F60 and its open item; BACKLOG N15-4 |
| REL-2 | attestations made where the files are made (build-r.yaml, toolchain.yaml) | open | b15-release REL-2; BACKLOG N15-13 |
| REL-3 | a pypi check that TestPyPI's files equal SHA256SUMS | open | b15-release REL-3; BACKLOG N15-13 |
| PKG-10 | setup-pixi's pixi 0.85.0 (CI pins 0.84.2, which reads the lock) | open | b15-release PKG-10; BACKLOG N15-13 |
| REC-21 | its rest: the older records' tool mentions, zigbuild/tools/rzig/testdata/win-syms.o's build path | open | BACKLOG N15-13 |
| U-R2 | the upstream reports: OpenBLAS (draft 4), R (draft 5) | a: drafted as files; posting them is the user's (I: not posted yet) | b15-blas UPSTREAM-DRAFTS.md |
| F-R3-1, round 6 | its third occurrence (R6-N1) | decided (2026-12-05): a known windows-11-arm flake under the rerun policy; a SIGPIPE trap and a watcher in build 16 | b15-release R-D72; N15-27 |
| R6-N5 | rerun the network-lost full leg | decided (2026-12-05): no rerun (round 6 touches nothing it builds; round 5 had it at Unexpected 0) | b15-release R-D75 |
| the merge | before the last macOS dispatch legs | decided (2026-12-05): gate commit and merge now, the late legs read after | b15-release R-D76 |
| the release | merge PR #61, the rehearsal, the publish | the merge: decided (R-D76); the rehearsal and the publish: the user's call (no release for now) | RELEASE.md |

## Known issues (build 15 ships with them)

- F-flang-fold (V): on macOS (osx-arm64 and osx-64) flang-zig 23.1.5
  `_0` folds no libm function at compile time. A Fortran constant
  expression that needs one (atan, acos, log, exp, a real power; a
  PARAMETER, an initializer, a bound) stops the compile: "Value of
  named constant 'pi' (4._8*atan(1._8)) cannot be computed as a
  constant value". Elsewhere in the code flang warns
  ("-Wfolding-failure", 314 times per R build on macOS, 0 on other
  OSes) and computes the value at run time; R's own sources have no
  such constant, so R's numbers are unaffected (I). Measured by
  flang-pixi's session on omicron and by our scan: of 414 CRAN and
  Bioconductor 3.23 packages with Fortran sources, 8 CRAN packages fail
  on macOS (BTSR, Delaporte, dglars, fmri, HMMextra0s, LMest, QTLRel,
  tweedie; 15 sites) and 21 more depend on them (4 on Bioconductor, I);
  linux 0; no scanner miss in 406 others (b15/flang-fold/synthesis/).
  Cause: F-macho-addend (flang's folding tables are pointers into weak
  template members). r-zig 4.6.2 builds 11 to 14 on universe use the
  same flang-zig (r-zig-compilers pins flang-zig ==23.1.5 *_0,
  recipe/recipe.yaml:515), so they have it too (I: not run).
  Decisions (FOLD): ship build 15 with the NOTES.md paragraph and the
  foldconst row (120: fail-package on macOS); flang-pixi builds
  flang-zig 23.1.5 build 1 with -fvisibility=hidden on macOS (its
  user's approval; in progress on all six subdirs at this writing; its
  prototype: 0 corrupt slots, fold.f90 passes, the 8 packages' 80 files
  clean, information from its session); r-zig build 16 pins flang-zig
  `*_1`, relocks and runs full CI, and foldconst's expect becomes ok
  (N15-28).
- F-macho-addend (V, b15/macho-verify/synthesis/summary.md): zig
  0.17.1's Mach-O linker (both zigs, arm64 and x86_64; zig master too,
  as flang-pixi's session ran it)
  writes the bind and weak-bind opcodes without an addend per slot, so
  every dyld-bound 64-bit data pointer loads as the symbol plus the
  lowest same-symbol slot's addend in its segment. Hit: exported weak
  data (C++ inline or template static members, C weak data), explicitly
  instantiated weak_odr vtables and VTTs, imports with mixed addends
  (a dlopen'ed `-undefined dynamic_lookup` dylib, as R loads packages).
  Safe: hidden or auto-hidden definitions, plain globals, GOT and lazy
  binds; -fvisibility=hidden fixes the weak cases. Apple ld is right on
  all 648 of its matrix rows, zig wrong on 116 of its 312 (4 not
  built). Scan with a detector that replays dyld's bind state: R from round 3's tree 0
  corrupt of 11,680 bound slots (flang-rt inside libR is hidden); 36
  compiled CRAN packages (Rcpp, RcppEigen, RcppArmadillo, data.table,
  Matrix, stringi, igraph, duckdb and others) 0 corrupt, their tests
  pass; flang-zig's flang-23 and bbc 91 corrupt each (the fold tables).
  Builds 11 to 14 not downloaded (same zig and sources: I). Also found:
  `zig cc -bundle` crashes in all four zigs (r-zig links with
  -dynamiclib and -shared). Decisions (MACHO): above; N15-25.

## Findings

- F-R2-1 (V) windows-11-arm / openblas failed R's make check at
  reg-tests-1e.R (nlminb, R's Bug 19086 block, p=22: "function
  evaluation limit reached without convergence (9)") on 3 of 3 legs:
  build-r 47035215638 job 144025153350, A 47035226617 job 144059298923,
  B 47035230332 job 144084205554. conda-forge's OpenBLAS 0.3.34 detects
  no core on Windows ARM64 and runs its generic ARMV8 kernels; R's test
  is near its limit on any BLAS (177 to 200 evaluations of 200).
  Withdrawn from build 15 (112, OB5-R2 c); return: N15-21 (b15-blas F33
  to F41).
- F-R2-2 (V) every windows-11-arm leg, and build 14's, prints a diff in
  tests/iec60559.Rout (subnormals as `10.000000e-309`); the comparison
  does not fail. N15-23.
- F-R2-3 (V) network: dispatch B's macos-latest toolchain job
  144009636112 failed on "curl: (6) Could not resolve host:
  files.pythonhosted.org" (b15/ci2r/job-144009636112.log:368-372), so
  B's four macos-latest legs (144084204587, 144084205263, 144084205277,
  144084205644) stopped at the artifact download.
- F-R2-4 (V) network: the PR run's macos-15-intel / minimal (job
  144025153353) failed only at "Upload the r-zig wheel" (ENOTFOUND,
  b15/ci2r/job-144025153353.log:6394), after "== wheel test passed"
  (:6378).
- F-R2-5 (V) CX-F2 is not complete: check ran R's bootstrap again on 5
  of 26 linux legs and 11 of 26 Windows legs, at random, never in
  verify-package, never on macOS (b15-release F68). Round 3 kept
  bootgate's lists (R-D54 b) and ran it again on 13 of 74 legs and in
  one verify-package; the cause is zig 0.17.1's cache and racy inputs
  (b15-release F69), fixed by 115 (R-D55); N15-24.
- F-R2-6 (V) stress dispatch 1's macos-15-intel / conda leg (run
  47035207244, job 144017653351) used 355.2 of the job's 360 minutes
  (08:54:45-14:49:58 UTC; its Stress step 294.5 min, round 1 210.9
  min). Round 3's macos-15-intel jobs (b15/ci3r/read-stress/timing.txt):
  conda 241.7, tree 278.5, full 237.8, openblas 294.1 minutes (margin
  65.9; round 2 171.5): the leg near the limit moves with the runner's
  speed. 118 writes the report whole and keeps the Stress step without
  its own limit (b15-stress F35, D22 d); N15-26.
- F-R3-1 (V, cause open) stress dispatch 2 (upstream zig, run
  47158542943), windows-11-arm / tree (job 144449320260, image
  20261127.230.1): the step `zig="$(pixi run -e stress fetch-zig)"`
  under Git bash exited 1 after 5.4 s with no message
  (b15/ci3r/logs/144449320260.log:480-489): no "fetch-zig:
  downloading" line, which round 2's same leg (job 144017009400)
  printed 2 s after the pixi task line. Not from 112 or 113 (V: between
  65671a6 and 6db481e no file under scripts/, stress/ (README.md aside)
  or zigbuild/ changed; 112's stress.yaml changes only the variant
  input's text and the check that stops a windows-11-arm openblas leg,
  not run for this tree leg, and its pixi.toml only the openblas
  feature's platforms; the stress env's 126 win-arm64 lock entries are
  the same, only the openblas env's win-arm64 lost its 70). The same
  run's other failures are network (V): macos-15-intel / toolchain
  (upstream zig), job 144439228470: zig's lazy fetch of make's source
  from ftp.gnu.org failed ("build.zig.zon:18:20: error: server
  connection failed: Timeout", 144439228470.log:387-390), so its tree
  leg 144449321549 found no toolchain artifact (:576); macos-latest /
  tree, job 144449320098: S4Arrays "SSL connect error" (:1865) and
  bioconductor.org "Could not resolve hostname" for assorthead (:1904),
  so 2 dependencies download-failed and their targets DESeq2 and scran
  were skipped, "Unexpected (!): 2" (:1896, :1939, :2006; artifact
  stress-macos-latest-tree-upstream report.md:55-56).
- F-R3-1b (V, cause open) dispatch A 47158575322, windows-11-arm / full
  (job 144474772498, image 20261123.225.2, :18): `pixi run -e full
  verify-tree` under pwsh printed "== verifying the installed tree ...
  (windows/full)" and exited 1 3.3 s later with no message
  (:2002-2003); its runner was not slow (unpack 18.8 s). verify-tree
  passed on the other round 3 windows-11-arm legs. With F-R3-1: one
  case on each image and each parent shell, both right after a pixi
  task started; 2 silent exits in 128 pixi tasks in round 3's
  windows-11-arm logs, 0 in 214 on the omicron win11-arm VM (I: the
  trigger is on the runner's side). Hypotheses (I): H1, m2 bash's
  stderr pipe is gone and its first write ends it; H2, a child of a
  command substitution exits 1 silently under set -e. Decision (the
  user, 2026-12-04): the diagnostic trap, 121 (b15-release F72,
  R-D57): scripts/env.sh's ERR trap behind R_ZIG_ERRTRAP_DIR on the
  windows-11-arm legs of build-r.yaml and stress.yaml, errtrap-*
  uploaded when a job fails, fsutil's volume info for C: and D:. TRAP-1
  a: 121 as it is; a failed leg with no record points to H1 (a SIGPIPE
  kills m2 bash before any ERR, seen on delta's VM). N15-27.
