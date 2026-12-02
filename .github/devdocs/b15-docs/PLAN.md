# b15-docs: the documentation lane of build 15

The user-facing documents and the old records checked against build
15's final code, after the integration (b15/scope/docs.md, DOC-1 to
DOC-15, and its section "Stale after integration"). Base: the
integration series 091 (tree 3c77a775, b15/integration/series.tsv),
lock 1cf4c9cd521a (unchanged: no pixi.toml change). Date: 2026-12-01.
Inputs: the scope, the lanes' DOCS-HANDOFF.md files (blas, native,
release, wheel), b15-rzig's "Text for the docs and release lanes", every
"For the docs lane" and docs-owned Deferred item of
b15/integration/MERGE-LOG.md, b15/DECISIONS.md, and the langs workflow's
journal and evidence. Tags: **V** verified (code read, a record's
evidence opened, or a command run), **I** inferred, **A** assumption.

## Decisions

| id | question | chosen | reason | who, when |
|---|---|---|---|---|
| D-docs-1 | who writes the shared documents | the docs lane, last, from the lanes' texts | one voice, no merge conflicts (scope) | scope default, 2026-11-29 |
| D-docs-2 | where the newest published build is named | once, in README's install section; stress/README.md, README's CI section and "More detail" point there; RELEASE.md After 5 updates it | one place to change per release | scope default |
| D-docs-3 | closing old boxes | a box whose "done looks like" is met with cited evidence is ticked with a dated note; won't-do, watch, deferred or partly-done boxes get the note only | extends docs-backlog-hygiene B2 | scope default |
| D-docs-4 | a platform table | README `## Platforms`, after Goals: the six subdirs against the channels, then each exception with its reason | parity visible in one place; CONVENTIONS' new parity goal points at it | scope default |
| D-docs-5 | a committed docs checker | no: the checks are a scratch script (b15/final/docs/checks/docs-check.py) | simplicity rule | scope default |
| D-docs-6 | where the next wave's list lives | chore-release-12/BACKLOG.md section 6 ("Open after build 15"), each row with its source; b15-recipe PLAN.md keeps `zig build conda`'s own record | BACKLOG.md is the list builds 12 to 15 worked through; one list, not one per record | lane, 2026-12-01 |
| D-docs-7 | build 15's release notes | `.github/devdocs/chore-release-15/NOTES.md` now, user-facing, no draft markers | release.yaml prints that file under "Changes" (release.yaml:294-297); the release PR re-reads it before the release | lane |
| D-docs-8 | the conda and mamba command (DOC-7 item 2) | written only after a run: `--override-channels -c universe -c conda-forge` | V on delta (findings DF1) | lane |
| D-docs-9 | CA-6 (gcc 12 cannot include R.h) | a README sentence now, beside the front ends, and the next-wave list says no code change | a verified user-facing limit; an Rconfig.h that depends on the includer would leave upstream R | lane |
| D-docs-10 | build 14's win-64 After row (KAPPA_RESULT) | the row the final review wrote (2026-12-01, with its log) stays, and the main session's post-publish check of 2026-11-30 is added beside it | both are checks of `_14`; the earlier one has no log kept | lane |
| D-docs-11 | the "Implementation (build 15)" section of b15-langs, which the final review wrote short | rewritten whole from the langs workflow's journal and kappa round 2 | the task's list: commits, L3 onward, M2's numbers, reviews, host tables, V/I/A | lane |

The user's answers this lane implements: UD-1 a (build 14 published on
its own, b15/DECISIONS.md "Base"), G = UD-2 a (CONVENTIONS' wheels and
parity bullet, 2026-11-30), UD-3 a (LICENSE names the busybox-w32
patches, GPL-2.0-only), I (nothing posted upstream), ND-D1 e, ND-D6 a,
ST12 a (the libs message stays the main session's), decision 5 a
(`zig build conda` on the next wave's list only).

## What each item did

| item | state | series |
|---|---|---|
| DOC-1 BACKLOG.md | every untagged row tagged with its state after builds 12 to 15 (the scope's table, re-derived against the final tree: M-15, L4, L3, L5, L1, CI3, CI5, N7 changed with build 15); status bullets for builds 13, 14 and 15; section 6, "Open after build 15": decided (`zig build conda`, Windows x64's Rust rows, r-zig-native-tools dropped), open with options (N15-4 to N15-19), and what waits for the release gate | 102 |
| DOC-2 standalone TODO.md | 24 boxes with a dated note, 17 of them ticked (B24, N7 with b15-rzig F-RZ7's text, N9 with SR11, the later checks); the icu pin and `zig cc --version` watch, three menus not taken, the cache deferred | 103 |
| DOC-3 other records | feat-zig-build's `zig build fetch` ticked; consolidation's two flang-pixi lines and the scratch line noted; b14-rhtslib's "For the user" noted as applied (its libs note goes with ST12's) | 103 |
| DOC-4 stress/README.md | zig-libs slice 3, arrow's 60 min and `?` on macos-x86_64, the timeouts seen on macOS, the later runs' records (with the right records for 45219870330), libdeflate's cap gone, the newest build named in the README; the probe and the release gate were already in (series 073, 090) | 097 |
| DOC-5 make-wheel.py texts | nothing to do (DF6) | - |
| DOC-6 README against the code | gated workflows (090), rpy2 until PyPI (092), the Windows user library (092), the toolchain task's comment (106), "More detail" (092); the upstream-zig tag sentence needs no change (RELEASE.md Publish 7 creates the tag with the user's token) | 092, 106 |
| DOC-7 install text | the platform table; conda, mamba and micromamba (run on delta); the per-user library's names (WD8 a); rpy2's API mode and pixi's `[pypi-dependencies]` order; front ends and CA-6; PyPI after a release; the release's three flavors, "Download and verify", "Requirements and limits", "Downloads from a browser" (release DOCS-HANDOFF 1a, 1c-1e) | 092 |
| DOC-8 the newest build | README names build 14 (2026-11-30) in its install section only; the CI section and stress/README.md point there; RELEASE.md After 5 | 092, 097, 098 |
| DOC-9 devdocs map | build 14's release row and dates; build 15's rows (native, recipe, rzig, wheel, chore-release-15, b15-docs) sorted; repo/README.md and the licence texts' README as living documents; the b14-l4 row says the default moved | 105, 107 |
| DOC-10 CONVENTIONS | the map link; G = UD-2 a: wheels in the install goal, "The same R on six platforms"; the native-tools goal marked done (fixups "For the docs lane" 7) | 093 |
| DOC-11 CXX-STDLIB.md | `-Wl,-lstdc++` rewritten since build 12 (DF3); the three "not tested" items tested in build 12; Windows' `-lstdc++` is zig's libc++ since build 15 (DF4) | 099 |
| DOC-12 RELEASE.md | the release lane wrote the procedures (044, 088); here: Before 1 names the four dispatches and the Windows on ARM probe (M3, Q3 A), Before 7 the CRAN snapshot date (RV11, the text exactly), After 5 the README's newest build and the map's release table | 098 |
| DOC-13 LICENSE | UD-3 a: patches 0001 to 0004 under busybox-w32's GPL-2.0-only, shipped in usr/LICENSES/busybox-w32/patches/; README's licence line too | 094 |
| DOC-14 release notes | chore-release-15/NOTES.md (D-docs-7) | 104 |
| DOC-15 this record | this file and its map row | 107 |

The lanes' texts, and where each went:

- release DOCS-HANDOFF: 1a, 1c, 1d, 1e (092); 1b, 3, 4a, 4b were in
  (090); 2 (092, merged with the wheel lane's); 5 nothing.
- wheel DOCS-HANDOFF: the six-wheel block and table (090); rpy2's API
  mode, the pixi order, the platforms rpy2 ran on, "Install from PyPI"
  as "once a release has put them on PyPI", the win-arm64 user library
  (092); repo/README.md's rpy2 section was in (090); RELEASE.md's PyPI
  section was in (044, 088); the map row (105).
- native DOCS-HANDOFF: 1 and 3 and 5 were in (056, 090); 2 (095,
  adapted to ND-D6 a and ND-D1 e: busybox as sh and bash, the launcher
  under every other name, R_CUSTOM_TOOLS_PATH for MSYS2); 4 (095); 6
  (093; the layered-toolchain bullet was in); 7 (RELEASE.md After 1 was
  in: eight on each Windows subdir); 8 (105); 9 (the bump, 056, and
  074).
- blas DOCS-HANDOFF: nothing left (the lane placed its text).
- b15-rzig: RV9's builder sentence, RV5's build comment, RV11's test
  line (096); RV11's RELEASE.md line (098); N7's note (103); the map
  row (105); HL2's Goals sentence was in CONVENTIONS already (D-RZ24,
  README's Goals point there); F-RZ29, F-RZ37, F-RZ40 (102, section 6).
- MERGE-LOG "For the docs lane": fixups 1 to 7 (the MSYS2 texts were
  fixed by 053, 054 and 090; 3 was LF10; 7 in 093); final-apply (the
  LICENSE note, 094; the SOURCE note, 087; b15-langs' section, 100);
  final-review-fix (UD-2 a, UD-3 a, DOC-15, the handoffs above); bump
  Deferred 3 (the win-arm64 note and the Pages line were in by 090);
  chainfix Deferred 4 (CA-6, 092; CX-F5's outcome: RELEASE.md has no
  SR11 text, and the reproducibility sentence waits for the user's
  option on N15-4; "vendor 4/4" is history in older records).
- The langs record (100) and build 14's record (101), as the task asked.

## Findings

| id | tag | finding and evidence |
|---|---|---|
| DF1 | V | **README's conda and mamba command** (delta, 2026-12-01, b15/final/docs/delta/condamamba.out): `create -p <dir> --override-channels -c https://prefix.dev/universe -c conda-forge r-zig-slim r-zig-toolchain` with conda 26.10.0, mamba 2.10.0 and micromamba 2.10.0 (pixi exec, fresh package caches, an empty condarc): each installs build 14 (r-zig-slim h3e03716_14, r-zig-toolchain h71bc1f0_14 and the three groups h9d0481e_14, all from universe), R 4.6.2 starts, `R CMD config CC` is the env's zig-cc, a C `R CMD SHLIB` in the activated env (`run -p`) builds and the object loads (42). Dry-run solves for the other five subdirs pick universe's `_14` (linux-aarch64 h0122563_14, win-64 hb04b5bb_14, win-arm64 he73fba8_14; osx-64 h9825941_14 and osx-arm64 ha6b6fea_14 with `CONDA_OVERRIDE_OSX=13.0`, since a linux host has no `__osx`: condamamba-osx.out). Scratch removed (9.6 GB) |
| DF2 | V | **README's rextendr paragraph was wrong**: rextendr 0.5.0 sets cargo's linker to Rtools45's gcc itself, in a session and under R CMD (b15-langs, kappa round 2, phase E). Corrected in series 100 |
| DF3 | V | **CXX-STDLIB.md said `-Wl,-lstdc++` is not rewritten** ("a known gap"); linker_args.zig turns a linker list's `-l` into the driver's since build 12 (its doc, lines 11-18; fix-rzig-quick Q24, I7) |
| DF4 | V | **Windows' `-lstdc++`**: build 14 took a conda env's MinGW libstdc++.dll.a and the link failed with duplicate symbols; build 15 maps it to `-lc++` and the package passes its smoke, both zigs (b15/lanes/langs/ev/test-kappa-r1/localpk/LP-results.txt) |
| DF5 | V | **README's long-path sentence** ("past about 260 characters R and make stop finding files") was half stale after busybox's patch 0004: busybox takes long paths, make's directory reading and zip do not, and R needs LongPathsEnabled (b15-native F52, F54 to F57). Rewritten in 095 |
| DF6 | V | **DOC-5 is moot**: zigbuild/toolchain/licenses has no m2-* directory, and make-wheel.py's Windows build-tools text names busybox-w32, make, zip, cygpath, pkgconf and dlltool, with r-zig's patches as busybox's complete source (scripts/make-wheel.py, the `-windows` description) |
| DF7 | V | **The stress run 45219870330** is feat-zig-libs-universe's (F4 to F7) and chore-release-12's, not test-stress-rows' as the scope said (grep of the records) |
| DF8 | V | **README's empty-opt-out sentence** ("On no OS does the variable get back the value it had") holds under R CMD only: in an R session on linux and macOS R skips the line and the earlier value stays (b15-langs omicron r2, misc M6). Clarified in 100 |
| DF9 | I | make-wheel.py's Windows text says r-zig's etc/Rcmd_environ puts the tools first on PATH; R also does so in sessions (README; patch 0014). Not wrong for R CMD; the wheel lane's file, not changed here |

## Checks (V, gamma, on the series' trees)

- Gate and links (b15/final/docs/checks/docs-check.py, a git archive of
  the last tree): 23 `gh workflow run` commands in README.md,
  stress/README.md, RELEASE.md and repo/README.md, each `-f` an input of
  its workflow with a valid boolean or choice value, every workflow
  dispatchable: 0 problems. The fixups' gate-check.py (stress/README.md
  against stress.yaml): 13 inputs, 11 commands, 0 problems. 27 relative
  markdown links in the 132 tracked .md files resolve, anchors included:
  0 problems. tasks-check.py: the 57 `pixi run` lines name existing
  tasks and environments (one `<env>` placeholder).
- "not published yet" statements: README's wheels, standalone archives
  and repository, each true today (nothing published from build 15).
- The rehearsal from a1609ac: below, in the integration's log
  (b15/integration/MERGE-LOG.md, "docs").

## Not verified, and open

- DOC-7's host tests that need a publish: the standalone download and
  checksum blocks, `gh attestation verify`, PyPI installs and the
  repository snippet (nothing is published). The quarantine and Mark of
  the Web text rests on b15-release F9, F10 and F34 (CI archives on
  omicron and kappa).
- conda and mamba on macOS and Windows: dry-run solves only (DF1); the
  pixi path is the After checks' (chore-release-14).
- "Windows: 10 or 11 on x64, 11 on arm64" is release.yaml's text: no
  Windows 10 host here (A).
- win-arm64's per-user library name `win-aarch64-zig`: from patch 0001
  and wheel_checks.py's assertion (WD8 a), V in code; the
  windows-11-arm leg's printed value not read here.
- The next wave and the release gate: BACKLOG.md section 6. Nothing
  there is decided by this lane.
- NOTES.md is to be re-read in the release PR against what is
  published (D-docs-7).
