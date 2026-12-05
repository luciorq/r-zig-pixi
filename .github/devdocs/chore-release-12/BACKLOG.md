# Build 12 backlog (one batched release)

Inventory of 2026-11-23 (main 3395a08): every open item in the records and code, deduplicated and sized. Items are ticked here as batches land.

Source keys: **R** = recent sweep, **O** = older-records sweep, **K** = code sweep. Record paths are relative to `.github/devdocs/` unless they start with another folder. Sizes: S is under 1h, M is half a day, L is several days.

Build 12 is no longer a separate release step. It is the final batch after everything below lands. The publish and the recipe comment (R-B1, K4) are at the end.


## Status

- **Batch 1, PR #54 (branch build12-batch1, 2026-11-23):** five commits,
  records in `.github/devdocs/<batch>/PLAN.md`.
  - docs-backlog-hygiene: Q2, Q3, Q18, Q21, Q22, Q23; M12 checked (fix:
    `license_file` in the recipe, open); decisions D1-D12 (all defaults).
  - fix-rzig-quick: Q1, Q7, Q8, Q9, M-1, Q24, Q25, M-15 (decision);
    M-2 left to the stress row.
  - chore-env-ci: Q10, Q11, Q12, Q13, Q15, Q16, Q19, M-3 (env half),
    M-4, M-5, D10.
  - fix-verify-scripts: Q6, M-8, Q14, M-22; M-21 deferred.
  - test-stress-rows: Q4, Q5, Q17, H2; M-2 tree half was already done;
    M-6 deferred (needs macos-15-intel).
- **Wave 2, PR build12-wave2 (2026-11-23):** five commits, records in
  `.github/devdocs/<topic>/PLAN.md`.
  - wave2-licences: M12 (licence files in every package; `license`
    fields not changed).
  - wave2-build: M-19 (bootstrap skipped when its inputs are unchanged:
    a no-change build 18 s against about 110 s), M-21 (linux host tools
    from the env); M-20 deferred (design in its PLAN.md).
  - wave2-rzig: M-18 (tier-2 `cflags`/`cxxflags`), Q24's `-Xlinker`
    form checked; M-16 closed as won't-do: linux keeps `-I` (wave2-rzig
    W6, user 2026-11-23).
  - wave2-compat: M-12 (Ubuntu 22.04/24.04, Rocky 8: tree and conda ok),
    M-14 (rpy2: base packages now link libR), M-26 (pip, uv); M-13
    deferred: new item M-29 below.
  - wave2-fixes: verify-tree allows SSE4.1 on macOS (flang's penryn
    default; build-r 45275675601); stress/README notes the first r-zig
    build with zig-libs (12).
- **Build 12 published 2026-11-24** (run 45381914199; chore-release-12
  PLAN.md R12-F4). Everything still open below is build 13.
- **New item M-29 (from M-13):** rzig and distro libraries on linux:
  `/usr/include` and `/usr/lib` as `-idirafter`/last `-L` behind an
  opt-in, and distro `.pc` files' `-I/usr/include/<triple>` kept from
  mixing the host's glibc headers into zig's (`__time64_t`); the C++
  ABI part already works (wave2-compat F-M13).
- **Build 13 wave 1 (2026-11-24, branch build13):** seven topics,
  records in `.github/devdocs/<topic>/PLAN.md`; integration notes in
  `b13-integration/`. Rows below carry their b13 state.
  - b13-build: M-20 (`zig build fetch`, fetch-r.sh gone), M-17 (capture
    with rzig, toolchain/ shims gone), M-25 (35 unused MSYS2 files left
    out), M-7 + M-23 (BLAS forwarders; win-64 openblas env and CI leg),
    L7 (make built with zig). Open: M-23 on macOS (D9, no Mach-O
    re-export in zig), L7's recipe/toolchain wiring (its N5).
  - b13-rzig: M-28, M-29 (`R_ZIG_SYSTEM_LIBS`), L6
    (`R_ZIG_TOOLCHAIN_ENV`); H1 keeps `-c`; M-11 needs no change; M-27
    recorded as unsupported; M-2 is rstan's own `-std=c++1y` (GCC fails
    too). Open: L9 (design only).
  - b13-env-ci: L8, L2 (Windows wheels), L1 (release.yaml, gated off),
    M-24 (keep "source": Rcpp exceptions break with CRAN binaries),
    CI9/CI11 explained. New: r-zig-recommended's Windows linking check
    resolves R.dll from the runner's PATH (b13-env-ci F11).
  - b13-stress: M-3 (protolite `-j1`), M-6 (arrow's AVX-512 probe flag),
    M-9 (zigcmake row), M-10 (smoke files, `copies` check), W9
    (`--libs-smoke`), Q26 (no row change), M-2's smoke shows the
    compiler error. Open until the CI wave: every row change.
  - b13-recipe: build number 13, L3's first add-on r-zig-tcltk (not
    win-arm64), Q20 checked. Open: the note to flang-pixi and whether to
    delete r-zig 4.6.1 builds (user); `iconv -l` in the Windows conda
    build (b13-recipe F10).
  - b13-hosts: H3, H4, H6, CI8, CI10, CI12 done; H5 leftovers listed
    with the cleanup commands (user). Open: CI13 (dispatch).
  - b13-design: L4 (busybox-w32 + make with zig) and L5 (binary
    repository) designed with prototypes. Open: their menus (user).
  - Still open: the CI wave (CI1, CI3-CI7, CI9, CI13;
    `b13-integration/CI-WAVE.md`), rows that neither build 12 (above)
    nor b13 closed, L4, L5 and L9 menus, WAITS-LIBS (W1-W8, W10).
- **Open after batch 1:** the group 2 CI items (stress on #54), protolite's
  win-arm64 expect once M-3 runs, rstan's `-std=c++1y` (M-2), arrow on
  macos-x86_64 (M-6), licence files in the packages (M12), M-21, host
  items H1-H6, M-7..M-28 not picked, L and WAITS-LIBS groups.
- **Build 13 published 2026-11-26** (run 45858899338, chore-release-13).
- **Build 14, PR #60 (2026-11-26 to 2026-11-29; records b14-*),
  published 2026-11-30** (chore-release-14): L4 (r-zig-native-tools, an
  opt-in), L5 (the binary package repository, experimental,
  unpublished), W1 and W6 (zig-protobuf, zig-libgnurx, zig-libcurl build
  2: libs slice 3), W7 (R_ZIG_FALLBACK_SOFT retired), M-3's last half,
  M-7's Windows crash (the openblas 0.3.33 pin), CI1 and CI2 (Windows
  and macOS stress read row by row); CI4, CI13, Q23 and M1 obsolete with
  the Rtools45 tree. Rows carry their b14 state.
- **Build 15 (2026-11-29 to 2026-12-01; records b15-*, the integration
  series in b15/integration, outside the repository):** M-15 (Rust and
  Go: b15-stress, b15-langs), L4 as the default with no MSYS2 path for
  users (b15-native ND-D1 e), L3's tcltk on win-arm64 (b15-recipe), L1's
  release workflow finished and gated, L5 on GitHub Pages (b15-release),
  the wheels at six (b15-wheel), the openblas flavor on five platforms
  (b15-blas; win-arm64 withdrawn 2026-12-03, OB5-R2 c, N15-21), N7's
  cache question answered (b15-rzig D-RZ7).
  Rows carry their b15 state; what stays open is section 6.

---

## 1. Quick wins (S)

### 1a. Code or records, checked on gamma

Ordered by value.

| # | Item | Sources | Done looks like |
|---|---|---|---|
| Q1 (done b12: fix-rzig-quick) | `zig fmt --check` fails on `zigbuild/rspec.zig:10-34` and `zigbuild/tools/rzig/makefile.zig:115-116` | K1 | fmt applied; clean with both zigs; optionally a CI fmt step |
| Q2 (done b12: docs-backlog-hygiene) | Record touch-ups: the F6 re-run is done; gamma worktrees C2 are done; the "full tier, upstream-zig not run" lines; close the upstream-zig line with run 44735388684 | R-G1..G4 (R-A12, A13, A1, A2); K7 is resolved | feat-zig-libs-universe/PLAN.md:104,122; feat-winarm-gaps/PLAN.md:16-21,1215; feat-linux-libstdcxx/PLAN.md:947-953 |
| Q3 (done b12: docs-backlog-hygiene) | Stale open boxes: standalone TODO.md (153-165, 593-625, 659-679, 722-768, 1273, 1286), feat-cross-platform-standardization/PLAN.md:319-333, feat-initial-setup/TODO.md, consolidation/CONSENSUS.md:128-322, chore-lock-and-ci-refresh/PLAN.md:305-327 (N9 wording) | O-G2, O-G3, O-H | Ticked or annotated with evidence |
| Q4 (done b12: test-stress-rows) | Out-of-date row notes in packages.tsv: lwgeom `linux=fail-dependency` (L58, cause "not reached: s2"); hdf5r cause is now `off_t`/`HDoff_t` (L43); igraph cause is now `libxml/globals.h` (L50); rstan note still cites "open point H", which is resolved; sf/terra/gdalraster/s2 notes still say "? … before M5" | R-D7, K8, K11, K13, K-D | Notes match stress 45219870330 and 44438790229. The lwgeom expect becomes ok after one linux run |
| Q5 (done b13: libboost-headers@windows, b13-slice2 D4) | RPostgres sysdeps are `libpq libboost-headers@windows lz4-c@windows` (packages.tsv:47) | O-D1 (TODO.md:882 K1) | Column updated; the Windows conda row is checked in the stress batch |
| Q6 (done b12: fix-verify-scripts) | verify-tree.sh hard-codes GLIBCXX_3.4.34 | R-E8 (scripts/verify-tree.sh:1200,1226) | Bound derived from the libstdcxx-devel version in conda-meta |
| Q7 (done b12: fix-rzig-quick) | `zig cc -S` warns about an unused `-c` | R-F14 (chore-release-11/PLAN.md:396-398) | rzig drops `-c` with `-S` |
| Q8 (done b12: fix-rzig-quick) | `R_ZIG_PKG_BUILDER=zig` does not refuse a src/Makefile package | O-A8 (fix-zig-pkg-build-review/PLAN.md:519-521) | Clear stop line plus a unit or parity case |
| Q9 (done b12: fix-rzig-quick) | zig-fc's flang-driver still passes `-lgfortran -lquadmath` | O-A9 (fix-rzig-follow-ups/PLAN.md:629) | Dropped from fortran.zig, or the reason recorded |
| Q10 (done b12: chore-env-ci) | Six `conda-publish` tasks that differ only in subdir | R-F7 (chore-release-11/PLAN.md:427-428) | One task that takes the subdir |
| Q11 (done b12: chore-env-ci) | Remove libgdal-core (MSVC) from the win-64 stress env | R-D2 (feat-zig-libs-universe/PLAN.md:31 D4) | pixi.toml line gone, lock updated (CI check in group 2) |
| Q12 (done b12: chore-env-ci) | fontconfig, freetype and expat are in the Windows envs and recipe deps but unused there | O-A16 (feat-win-variants/PLAN.md:307; pixi.toml:314-317,337) | Moved to `target.unix`; re-locked |
| Q13 (done b12: chore-env-ci) | Stale BLAS comment at pixi.toml:471. **Conflict:** K2 says `-Dblas=openblas` exists in build.zig:29,275,661, but O-A15 (feat-win-variants/PLAN.md:297) says it is ignored on Windows | K2, O-A15, R-F8 part | Check build.zig's Windows branch. Then fix the comment and either drop win from the openblas envs (S) or move the work to M7 |
| Q14 (done b12: fix-verify-scripts; its omicron run CI10, b13) | pkg-parity `argv_of` does not keep `-F` | O-A7 (fix-zig-pkg-build-review/PLAN.md:515-518; scripts/pkg-parity.sh:167) | `(-[ILF]\|`. The omicron parity run is in group 2 |
| Q15 (done b12: chore-env-ci) | Dead `require_not_windows()` | K3 (scripts/env.sh:287-292) | Removed; `bash -n` passes |
| Q16 (done b12: chore-env-ci) | actions/cache@v5 not checked against the repo pins | R-C12 (feat-winarm-gaps/PLAN.md:1189) | Pinned like the other actions |
| Q17 (done b12: test-stress-rows) | `.zig-cache` left in the checkout root after stress (N6) | O-D8 (TODO.md:894; stress.R:403-410) | One local stress run leaves none; box ticked |
| Q18 (done b12: docs-backlog-hygiene, RELEASE.md) | Release rule "never delete `_N` before `_N+1`" belongs in a durable checklist | O-G1 (TODO.md:900; fix-icu-pin/PLAN.md:105-114) | Line in the release checklist |
| Q19 (checked b12: no icu 79 solve, recipe/variants.yaml; watch) | icu pin lift check (recipe/variants.yaml:48) | O-G4 (TODO.md:870) | `pixi search libxml2-16` result recorded; lifted if built against icu 79 |
| Q20 (b13: checked, note to flang-pixi is the user's) | Notify flang-pixi about retained lld-zig 5 / flang-zig 6 / flang-rt-zig 10 | O-G5 (chore-relock-flang-rt-10/PLAN.md:127-132) | `conda-channel-list` checked; note sent |
| Q21 (done b12: docs-backlog-hygiene) | macOS minos of the `_11` osx packages | O-B13 (feat-wheel-minimal/PLAN.md:154) | `llvm-otool -l` shows 13.0 |
| Q22 (done b12: docs-backlog-hygiene) | Is the wheel toolchain mechanism already settled by the group wheels? | O-B7 (feat-no-host-paths/PLAN.md:2765) | Closed with evidence, or moved to the decision menu |
| Q23 (done b12: docs-backlog-hygiene; obsolete b14: the variable is retired) | Document R_ZIG_FALLBACK_SOFT, or record it as stress-only until R-C2 | R-C3 (feat-winarm-gaps/PLAN.md:1197,136-143) | Doc line or a recorded decision |
| Q24 (done b12: fix-rzig-quick I7-I9) | CMake mixed C/C++ target, libunwind.a; `-Wl,-lstdc++` not rewritten (L21); a prebuilt libc++ archive inside a package | R-E6, R-E7 (feat-linux-libstdcxx/PLAN.md:966,968) | Probes or unit tests recorded |
| Q25 (done b12: fix-rzig-quick) | Which 29 rzig unit tests skip on windows-latest | R-E1 (feat-linux-libstdcxx/PLAN.md:956) | List with reasons; un-skip what can run |
| Q26 (done b13) | R_TOOLS_SOFT=tree side effects in Makevars (gert, stringi, qs2, fst, Rhdf5lib, V8, duckdb, mlpack, rstan, DESeq2, systemfonts, geos, Rsamtools). M, but source reading only | R-C6 (feat-winarm-gaps/PLAN.md:1161) | Findings per package |

### 1b. One decision menu (no code; ask once, record in PLAN.md)

| # | Decision | Sources |
|---|---|---|
| M1 (answered b12: docs-backlog-hygiene D1; obsolete b14: zig-* serve those libraries) | Rtools45 x64 tree fallback for hdf5r, gsl, igraph/scran and Rsamtools on win-64 (as on aarch64), or wait for zig-libs | K26, O-F4 |
| M2 (answered b12: docs-backlog-hygiene D2, accepted) | Wheel size: libcurl→libpsl→ICU (14 of 49 MiB). Pin `libcurl <8.21`, use a libpsl without ICU, or accept | R-F5, O-D12 (pixi.toml:490-492) |
| M3 (answered b12: docs-backlog-hygiene D3, kept) | arrow `heavy@linux`: keep or drop | R-E9, K17 (feat-linux-libstdcxx/PLAN.md:279-286; packages.tsv:65) |
| M4 (answered b12: docs-backlog-hygiene D4) | L4/L5 libstdc++ headers in the compilers group: confirm or pick L5(b) | R-E10, O-E7 (CXX-STDLIB.md:223-235) |
| M5 (answered b12: docs-backlog-hygiene D5) | ZL5–ZL23 "user may revisit" defaults | R-D6 (feat-zig-libs/PLAN.md:77-95) |
| M6 (answered b12: docs-backlog-hygiene D6) | Extras Help/ pages (decision A) and PATH order | R-F12, O-E3 (feat-extras-group/PLAN.md:484) |
| M7 (answered b12: docs-backlog-hygiene D7; b15: release.yaml finished, gated, not run) | Release job and PyPI timing ("parity stable" gate); B12 release workflow; reserve the PyPI names | R-F4, O-B2, O-B3 |
| M8 (answered b12: docs-backlog-hygiene D8) | Base/toolchain package naming (conda + PyPI, v3) | O-B5 |
| M9 (answered b12: docs-backlog-hygiene D9, later; b15: one cache for both zigs is harmless, b15-rzig D-RZ7) | zig cache: pre-seeding, sharing the cache between standalone and conda R, and a zig-binary hash in the key (N7) | O-E2, O-D9 |
| M10 (answered b12: docs-backlog-hygiene D10, only compression-level 0) | CI speed menu: compression-level 0, zig/ artifact split, upstream-zig reusing build.yaml's toolchain, the verify-package build pass, R_ZIG_TEST_ZIG_CACHE sharing, dropping check/hermetic from the core legs | O-C1, C2, C3, C4, C6, C7 |
| M11 (answered b12: docs-backlog-hygiene D11) | Close as won't-do or watch: A5 build root, A6 TMB precompile, A4 `-lmsvcrt`, A10 Windows `-lc++`, B11 installer, B12 manuals, D13 pak README line, E4 WinRT, G8 Falcon, G10 MinGW `-l`, D11 CFG no-op (but see C4 below), F15 BLAS route, F16/E5 r-base, E6 pixi_build_zig | O-A4/A5/A6/A10/B11/B12/D11/D13/E4/E5/E6/G8/G10; R-F15/F16 |
| M12 (answered b12: docs-backlog-hygiene D12; fixed b12: wave2-licences) | Licence completeness of the groups | O-E1 (TODO.md:1142) |

### 1c. S items that need a host

| # | Item | Sources | Host |
|---|---|---|---|
| H1 (done b13) | macOS `zig cc --version` writes `a.o`; re-check on 0.17 and drop the `-c` workaround (compiler.zig:70-83) | O-A1 | omicron |
| H2 (done b12: test-stress-rows; R_HOME/include is CRAN's set) | Windows R_HOME/include parity: iconv.h, graphapp.h, ga.h missing; Rinterface.h extra | O-A14 (feat-win-variants/PLAN.md:299) | kappa |
| H3 (done b13) | `pkgbuild::has_rtools(debug=TRUE)` with base + compilers only | O-D3 (feat-config-rzig/PLAN.md:248) | kappa |
| H4 (done b13) | `zig-lib-<n>` showing up in the user's `~/.cache/r-zig` | O-D14 | omicron |
| H5 (b13: listed, cleanup is the user's) | Host leftovers (test dirs, gamma runner unit, kappa zig cache, rel11 scratch) | O-G7 | hosts |
| H6 (done b13) | Watch on each zig update: conda-forge `zig ar` on osx (ar.zig:1-15); zig fetch cache repro (ZIG-FETCH-CACHE.md) | K5, K6, O-G9 | omicron, gamma |

---

## 2. CI runs only (no code)

Run these as one wave after the code batches merge, to keep round trips down. Ordered by value.

| # | Item | Sources | Done looks like |
|---|---|---|---|
| CI1 (b13: CI wave; done b14: 46202782519, 46202784678, 46202787240, 46280487370) | Full Windows stress with zig-* from universe: every group, windows-latest and windows-11-arm, tree and conda. Includes the Q5 RPostgres row and the Q11 libgdal-core drop | R-B6, K25, O-F4 | Every non-ok row listed with its cause |
| CI2 (done b14: 46202789484, 46280492506) | Stress on macOS after #49 (macos-latest, macos-15-intel); this also sets the arrow:source `macos-x86_64=?` expect | R-B5, K18 | 0 unexpected, every row read |
| CI3 (b13: CI wave; b15: the release gate's dispatch 2, b15-stress ST1; not run yet) | Stress with `zig=upstream` on ubuntu and macos | R-B4 (feat-linux-libstdcxx/PLAN.md:947,958) | Every row read |
| CI4 (obsolete b14: no Rtools45 tree, b14-rhtslib U3) | windows-11-arm rows outside the 19 targets, with and without `--no-rtools-libs` | R-B7 (feat-winarm-gaps/PLAN.md:1152) | Diff of the row tables |
| CI5 (b13: rows ok in 45305358893, openblas 45714077623; b15: the release gate's dispatches 3 and 4, full and openblas; not run yet) | Targeted linux stress: RcppParallel:system-tbb, mlpack, full and openblas variants; lwgeom expect (Q4) | R-E2 | Rows read |
| CI6 (done b13: b13-stress F8) | g1 stress with trace (Rcpp cppFunction, rstan stan_model) through rzig SHLIB | O-D2 (TODO.md:1072) | Log shows `rzig build: R CMD SHLIB, tier 1` |
| CI7 (done b13 and b14: magick's SVG smoke ok on windows-11-arm) | Run CFG code on win-arm64: the magick SVG smoke. Then O-D11 closes | R-C4, O-D11 | Smoke passes |
| CI8 (done b13) | Read-only log checks: extractor and time (R-C9); linux-aarch64 cross-link timings (R-C11); feat-r-home-link-objects UNVERIFIED items (O-D10); ICF off on arrow/duckdb DLLs (R-F11) | as listed | Recorded |
| CI9 (done b13: b13-env-ci F13) | build.yaml dispatch with `linux_runner=ubuntu-26.04` | O-C9 (build.yaml:43) | Run read |
| CI10 (done b13) | pkg-parity run on omicron for Q14 | O-A7 | Green |
| CI11 (done b13) | win-64 conda-package "Overlinking against" the pkg env's zstd.dll | O-A17 (chore-deps-ci-checks/PLAN.md:359) | Explained or gone |
| CI12 (done b13) | Host chains: R CMD config from cmd.exe and an R_HOME with a space (O-D4); extras group on macOS/Windows (O-D5); recommended packages on macOS/Windows (O-D6) | as listed | Host runs recorded |
| CI13 (obsolete b14: no Rtools45 tree, b14-rhtslib U3) | **Final, after publish:** `--conda channel=universe` windows-11-arm leg shows the R_ZIG_FALLBACK_SOFT line as used | R-B2 | Fallback line present |

---

## 3. M code items

Ordered by value.

| # | Item | Sources | Where |
|---|---|---|---|
| M-1 (done b12: fix-rzig-quick) | Rhdf5lib on Windows (both arches): supply `-D__STDC_WANT_IEC_60559_TYPES_EXT__` through rzig windows.zig or Makeconf. Already shown to work | K9 (packages.tsv:56) | kappa + windows-11-arm |
| M-2 (b13: not r-zig, smoke shows the error; b15: rstan ok on win-64, b15-stress U-S6 a, kappa) | rstan on Windows: the tree needs `bin/Rscript`; C++17 against plugin.R's `-std=c++1y` | K10 (packages.tsv:74) | kappa |
| M-3 (b13: fixed; b14: zig-protobuf on both Windows arches) | protolite on win-arm64: protoc and headers from one source (tree protoc first on PATH, or drop conda libprotobuf from the win-arm64 stress env) | R-C1, K16, O-F5 | windows-11-arm (cross-build repro on gamma) |
| M-4 (done b12: chore-env-ci) | upstream-zig.yaml: add windows-11-arm, plus linux-aarch64/osx-64 legs or a recorded no | R-B3, O-C5 | CI |
| M-5 (done b12: chore-env-ci; recommended-test wired b14 B9) | `recommended` / `verify-recommended` in build-r.yaml's per-OS chain (full tier) | R-F13, O-C8 | CI |
| M-6 (b13: fixed; b14: holds on fast runners, expect ? by runner speed, b14-review D-S2) | arrow on macos-x86_64: keep the env's `aws/common/config.h` (AVX-512) out of the bundled aws-checksums build, or use `-mno-avx512` | K17 (chore-release-11 finding 30) | macos-15-intel |
| M-7 (b13: done; b14: the openblas 0.3.33 pin on win-64, b14-openblas U1) | `-Dblas=openblas` on Windows, if Q13 shows it is ignored | R-F8, O-A15 | kappa |
| M-8 (done b12: fix-verify-scripts) | verify-tree baseline-CPU check misses legacy-encoded extensions | O-A11 (fix-rzig-baseline-cpu/PLAN.md:342) | gamma |
| M-9 (done b13) | CMake consumer of zig-libs on Windows (abseil, GEOS, TBB, expat configs) | R-D1 (feat-zig-libs/PLAN.md:337) | CI-win |
| M-10 (b13: done, CI wave) | Tree runtime smokes on win-arm64 (C++ exceptions across libc++ versions, libomp, proj.db, HDF5 1.12.1); single copy per library in a trace (sf/terra) | R-C7, R-C8 | CI-win |
| M-11 (done b13) | /OPT:NOICF native link of clang-aarch64 objects with a broken .llvm_addrsig | R-C5 | CI-win |
| M-12 (done b12: wave2-compat) | Older libstdc++ hosts (Ubuntu 22.04, RHEL 8) | R-E3 | gamma container |
| M-13 (moved to M-29, done b13: R_ZIG_SYSTEM_LIBS) | Standalone builds against distro GDAL and Magick++ (22.04/24.04) | R-E11 | gamma container |
| M-14 (done b12: wave2-compat) | rpy2 or another embedder loading an older libstdc++ first | R-E4 | gamma |
| M-15 (b15: done, b15-stress ST2-ST5) | cargo and go in a stress feature (gifski, string2path); the Windows Rust `-lunwind` rule (O-A3). 2026-11-30: rows gifski, tok (string2path archived on CRAN) and cgo; rzig's `-lunwind` (windows.zig unwinder) and R's compilers for cc-rs and cargo (rust.zig, build.zig rustEnv) | R-E5, O-A3 | gamma + CI |
| M-16 (won't do b12: wave2-rzig W6) | `-isystem` vs `-I` for env dirs on linux | R-F10 | gamma |
| M-17 (done b13) | gen-config captures with rzig; remove the 834-line bash shims | R-F6 | gamma + gen-config CI |
| M-18 (done b12: wave2-rzig) | Tier-2 `cflags` in rpkg LibraryOptions | O-A2 | gamma |
| M-19 (done b12: wave2-build; b15: the Windows gate, series 061, but a new checkout's second build (final review PKG-2)) | Content-stamp the bootstrap Run steps (~1.5 min per `zig build`) | O-A13 (feat-zig-build/TODO.md:117) | gamma |
| M-20 (done b13) | `zig build fetch` to retire fetch-r.sh | O-A12 | gamma + CI |
| M-21 (done b12: wave2-build) | Host tools on linux (cmp, find, ldd, bash, dirname) | O-A18 | gamma |
| M-22 (done b12: fix-verify-scripts; b15: the Windows zip too, b15-release SR11) | Reproducible standalone tar (N9) | O-B4 | gamma |
| M-23 (b13: done but macOS) | BLAS link contract for binary packages (forwarding libRblas) | O-B6 | gamma |
| M-24 (done b13 (keep source)) | win.binary as the default on win-64 (experiment) | R-F9 | CI-win |
| M-25 (done b13) | B39 restricted-PATH run, then trim the build-tools list | O-D7 | gamma + kappa |
| M-26 (done b12: wave2-compat) | pip upgrade and uv tests for the wheels (S) | O-B15 | gamma |
| M-27 (done b13 (unsupported, README)) | MSYS make started by Git bash crashes on win-arm64: record as unsupported, optionally repro | R-C10 | CI-win |
| M-28 (done b13) | macOS without the Command Line Tools (`xcrun` handling) | O-B14 | CI-mac |

---

## 4. L items

Propose leaving these out of build 12 unless chosen in the menu.

| # | Item | Sources |
|---|---|---|
| L1 (done b13 (gated off); b15: release.yaml finished, gated, not run yet) | Release job: standalone archives, GitHub Release, PyPI (gated by M7) | R-F4, O-B2, O-B3 |
| L2 (b13: done; b14: Windows minimal legs pass, b14-review) | Windows wheel (make-wheel.py win-64/arm64 and a wheel-test leg) | O-B1, R-F2 part |
| L3 (b13: tcltk done; b15: tcltk on win-arm64 too; NLS, JPEG, TIFF and readline stay in full) | One base with add-ons, tcltk first | R-F2, O-B10 |
| L4 (done b14: an opt-in, b14-l4; b15: the build tools on every channel, no MSYS2, b15-native ND-D1 e) | Native Windows build tools without MSYS2 | R-F1 |
| L5 (done b14: experimental, unpublished; b15: on GitHub Pages, unpublished, b15-release SR10) | Binary package repository | R-F3 |
| L6 (done b13) | Toolchain in its own env (`R_ZIG_TOOLCHAIN_ENV`) | O-B8 |
| L7 (done b13: unix; b14: Windows' native make; b15: in every OS's build-tools group) | GNU make built with zig | O-B9 |
| L8 (done b13) | Split pixi.toml `[dependencies]` into features (re-solves every env) | O-E8, R-F8 part |
| L9 (b13: design only) | rzig `pkg-config` mode (D10). Design first; leans on WAITS-LIBS | R-D3, O-F1 |

---

## 5. WAITS-LIBS (libs-zig-pixi)

M1 can unblock W3–W6 earlier.

| # | Item | Sources |
|---|---|---|
| W1 (done b14: zig-protobuf, libs slice 3) | zig-protobuf: protolite win-64 `fail-abi`, and the long-term aarch64 fix | K16, K19 |
| W2 (open: arrow windows=fail-abi, windows-aarch64=fail-package; b15: the zig-arrow request, b15-stress ST12) | zig-arrow or a `LIBARROW_BINARY=false` source build: arrow on Windows (win-arm64 downloads an x64 libarrow) | K17, K20 |
| W3 (done b13: libs slice 2) | zig-hdf5: hdf5r win-64 | K11, K21 |
| W4 (done b13: libs slice 2) | zig-gsl: gsl win-64 (the gslcblas MKL import lib) | K12, K22 |
| W5 (done b13: libs slice 2) | zig-libxml2 and zig-glpk: igraph, then scran, on win-64 | K13, K14, K23 |
| W6 (done b14: zig-libgnurx, zig-libcurl build 2) | zig-libgnurx and a static curl stack: Rsamtools win-64 | K15, K24 |
| W7 (done b14: b14-rhtslib U3) | Retire R_ZIG_FALLBACK_SOFT (needs nlopt, gsl, mpfr, gmp, glpk, hdf5, netcdf, udunits2, harfbuzz, libpq) | R-C2, O-F2 (CXX-STDLIB.md:203-205) |
| W8 (open) | zig-libs on linux and macOS | R-D4, O-F3 |
| W9 (done b13) | Run libs-zig-pixi's `tests/r/smoke.R` from stress or verify | R-D5 |
| W10 (b14: closed but arrow, W2) | Close the general Windows C++ ABI item once W1–W6 land | O-F6 |

---

## 6. Open after build 15 (2026-12-01): the next wave

The input list for the build after 15, from the build-15 records and
the integration log (b15/integration/MERGE-LOG.md, outside the
repository: each lane's "Deferred" lists, chainfix, final-apply,
final-review-fix). Each row names its source.

### 6a. Decided, for the next wave

| # | Item | Source |
|---|---|---|
| N15-1 | `zig build conda`: one Zig entry for the conda build that reads rattler-build's variables and does what recipe/build.sh, zig-build.sh, zig-toolchain.sh, zig-recommended.sh and env.sh's recipe part do (make from the recipe's own toolchain build, the licence copy with std.json), one script line on all six subdirs and no m2 package in the recipe; then the dev env's bash scripts and its m2 packages (m2-patch has no user left) | user decision 5 a (FX-4 b), b15-recipe "Next wave"; b15-rzig RV17 (zig-build.sh retired); fixups FXF-3; final review BLD-5 (c), PKG-11 |
| N15-2 | Windows x64's from-source Rust stress rows (rustup's gnu host in the stress job) | b15-langs Q2 A |
| N15-3 | r-zig-native-tools and test-native-tools.R dropped, in the release after build 15's | b15-native ND-D2 (user, 2026-11-30) |
| N15-21 | The openblas flavor back on win-arm64 (OB-5, withdrawn from build 15: conda-forge's OpenBLAS 0.3.34 never detects the core on Windows, and its generic ARMV8 kernels fail R's `make check` in reg-tests-1e.R). Work: (1) an Rblas.dll written in Zig for win-arm64 that loads openblas.dll itself on the first BLAS call, once, after it chose the core from the CPU id: OpenBLAS's own linux MIDR table; a user-set `OPENBLAS_CORETYPE` wins; no SVE core on Windows until one is verified on Windows hardware with SVE (so Neoverse N2, Cobalt 100's core, takes NEOVERSEN1, OpenBLAS's own answer without SVE); a version rule only at build time, from the locked OpenBLAS, or as a removal trigger; `_putenv`, then `LoadLibraryExW` of the absolute path; a query of the backend for `sessionInfo()`. First step: read `CP 4000` and PROCESSOR_IDENTIFIER on the omicron Windows ARM VM and on a windows-11-arm runner. Built so that it grows into N15-22. (2) The upstream OpenBLAS fix: draft 4 for the user to post. OB-5 returns when one holds, each time after a full R check on the omicron Windows ARM VM and in CI: (a) the Zig Rblas.dll passes them; (b) a conda-forge OpenBLAS detects the core on Windows; (c) R relaxes the test (draft 5). Then: pixi.toml's openblas platforms and comment, `pixi lock`, build.yaml's include, counts and comments, stress.yaml's check and its `variant` text, README's BLAS section (its table's "Windows (win-64)" header too) and CI section, stress/README.md's variant paragraph, release-gate intro and dispatch 4, the devdocs index row | b15-blas F33 to F38, OB5-R2 c (user, 2026-12-03), U-R2 a; its section "CI round 2: OB-5 withdrawn", "Next wave"; UPSTREAM-DRAFTS.md drafts 4 and 5 |

### 6b. Open, with options or an owner, not decided

| # | Item | Source |
|---|---|---|
| N15-4 | The base and recommended archives differ between two builds of one commit (R's `Sys.time()` in methods' and tools' databases, R CMD INSTALL's `Built:` and `tempdir()`; the derived .rdx indexes and the wheels' RECORD; on Windows lld's PE build ids, 182 members differing within 20 bytes in PR #61's CI round 2, A against B, the same counts in round 3, and inside one checkout on delta's Windows VM; Meta/package.rds of methods and tools folded or not, windows-11-arm in round 2, win-64 too in round 3). The toolchain group archives differed across hosts at one SOURCE_DATE_EPOCH (host chains C-1): umask modes and the macOS SDK field, fixed by series 116 and 117 (b15-release F70, F71, R-D56). R's Windows binaries are stripped since 115 (R-D55), which should end the PE part (I until round 4's A and B). Options for the rest: a (patches and flags), b (RELEASE.md says so), c (leave) | b15-rzig F-RZ29; b15-release F59, F60 and its open item (CI rounds 1 and 2, host chains C-1, C-3); final review PKG-1, REL-4, REC-2 |
| N15-5 | A new Windows checkout's second build runs R's bootstrap once more (the lazy cairo fetch's second configure): options a ★ (`zig build --fetch` with the build's options first), b, c, d; then a CI Windows leg's check and verify-package read for "bootstrap inputs unchanged". CI round 2: verify-package skips on every Windows leg; check runs it on 11 of 26, which F64's fetch does not explain (N15-24) | b15-rzig F-RZ37 (series 061 fixed its winDlltool part); b15-release F61; final review PKG-2 (F62 to F64) |
| N15-6 | rzig's macOS ad-hoc signature: a small Zig host tool in place of the `/bin/sh -c` line with cp, chmod and codesign | b15-rzig F-RZ40, D-RZ28 |
| N15-7 | Long paths on Windows: make.exe's directory reading past MAX_PATH (mingw-w64's opendir), zip.exe leaving out files past it, busybox's `cd`, link(), symlink(), readlink() and realpath() past it; upstream's FEATURE_LONG_PATHS if merged | b15-native ND-LP2, F54, F55, F51 |
| N15-8 | One download module for mirror.zig and fetch.zig | b15-release R-D8 (its INTEGRATION.md 6) |
| N15-9 | scripts/frontend-link-check.R from verify-bundle.sh and recipe/test-compilers.R (the front-end link on the standalone and conda channels) | b15-wheel HANDOFFS §4 (merge-wheel Deferred 5) |
| N15-10 | rzig's `R CMD config` says `$(SHELL)` = `/bin/sh` on Windows, GNU make the sh.exe it found | b15-native X-10, F40 (merge-native Deferred 7) |
| N15-11 | BLAS: `Rterm.exe --file=<missing>` and `Rscript.exe <missing>` exit 0xC0000005 with no message (also build 14); libRblas and libRlapack export flang's internal `_QQclX...` symbols; on linux an openblas-built LAPACK caller does not load in the internal flavor (`--as-needed` drops the forwarder); win-64's openblas pin goes when conda-forge ships #6014 or 0.3.35 | b15-blas F31, F24, F29, OB-1 (merge-blas Deferred 5) |
| N15-12 | Stress: osx-arm64 arrow aborts in its static initializer with conda-forge's libc++ loaded; a macOS libMagick++ exception reaches R as "c++ exception (unknown reason)"; macOS without the Command Line Tools, gifski's `-lresolv`; a unix `patch` in the build-tools group; cxxmix's list from packages.tsv (D19 b) | b15-stress F23, F24, F26, F28, D19 (merge-stress Deferred 5) |
| N15-13 | Final review, for the user's menu: REL-2 (attest in build-r.yaml and toolchain.yaml where the files are made), REL-3 (a pypi check that TestPyPI's files equal SHA256SUMS), PKG-10 (setup-pixi's pixi 0.85.0), W7 (an automated Ctrl+C and job check of the launcher), REC-21's rest (the older records' tool mentions, zigbuild/tools/rzig/testdata/win-syms.o's build path) | MERGE-LOG final-review-fix Deferred 3 to 8 |
| N15-14 | installBase stops for a zig that is neither the env's nor fetch-zig's (a third source); the conda packages keep conda-forge's zig-source/ layout (align in N15-1); vendored conda libraries hold the env's absolute path (vendor.zig); verify-tree's zig-cc writes into ~/.cache/r-zig; `zig-cc --print-prog-name=ld` falls through to zig cc; the cgo row's zig cache outside a conda env | MERGE-LOG final-apply "Open"; b15-langs I6, I7 |
| N15-15 | busybox copies for more names (ND-D6's option c), only if the user weighs the synthetic 500-start case (1.22x; real builds within 2.3%) | b15-native, Integration ND-D6; fixups FX-6 |
| N15-16 | kappa's heavy lock has no queue (a waiter starved five hours): a FIFO, or the main session schedules kappa's jobs | merge-recipe RF1 (hosts, not code) |
| N15-17 | The toolchain build owns rzig's dlltool.exe, so the build-tools group has it on every channel (today the standalone base carries it) | b15-langs L4 |
| N15-18 | libs-zig-pixi: zig-arrow (W2), zig-libs on linux and macOS (W8) | b15-stress ST12; W2, W8 |
| N15-19 | Older items still open: L9 (design only), M-23 on macOS (no Mach-O re-export in zig), Q19 (watch), Q20 (the user's note) | rows above |
| N15-20 | A path variable accepted whether written `C:\x` or `C:/x`, for every parent of R (PowerShell, cmd, RStudio, Git for Windows' bash, CI's shape), without breaking anything CRAN or Bioconductor packages build with Rtools: since 111, jpeg 0.1-11 with a LOCAL_SOFT written `C:\...` does not install (kappa: PowerShell and CI's shape), as in CI's shape before. Work: V on kappa of Rtools45 and build 14 with a backslash LOCAL_SOFT (jpeg); a survey of CRAN and Bioconductor configure.win and Makevars.win for environment variables used as paths (LOCAL_SOFT, `LIB_*`, `*_HOME`, R_TOOLS_SOFT, ...) and how they use them; options to prototype and judge: (a) R CMD's environment normalizes known path variables to `/` before package builds, as R's own installer build does for LOCAL_SOFT (Makeconf:51), (b) busybox converts a named list of path variables only, (c) others; a stress row with a backslash LOCAL_SOFT, expect fail until fixed | b15-native F84, ND-J9; the user, 2026-12-03 |
| N15-22 | End goal (the user, 2026-12-03): a BLAS switch like CRAN's R has, on all six platforms (the record's reading of "like in CRAN"). CRAN's R changes the BLAS after install without reinstalling packages: Windows by replacing `bin\x64\Rblas.dll`, macOS by the `libRblas.dylib` link (`libRblas.0.dylib` or `libRblas.vecLib.dylib`), linux by replacing `libRblas.so` (or update-alternatives, FlexiBLAS); R's own LAPACK stays on Windows and macOS (on linux unless R is built with an external LAPACK). r-zig's route: one Rblas per OS written in Zig (Rblas.dll, libRblas.so, libRblas.dylib) that exports Rblas.def's names in every configuration and loads its backend on the first BLAS call (R's reference BLAS built in, also the fallback for names a backend lacks such as `dgemmtr_`; OpenBLAS; Accelerate on macOS; a path), chosen by one environment variable that Renviron.site, ~/.Renviron or the process sets (R makes no BLAS call while it starts). One build per platform then replaces the two flavors; packages link the same `-lRblas -lRlapack` and load under every choice; N15-21 is its first step; replacing the file as CRAN documents still works (I). Open, for a menu: the backends each distribution ships, LAPACK on linux (R's own always, or a dispatcher), the variable's name, how `sessionInfo()` names the backend, typed wrappers or stubs. Out of scope: a switch inside a running session | b15-blas BS-1, F39 to F41, its section "End goal: a BLAS switch like CRAN's"; U5 (the BLAS route) |
| N15-23 | windows-11-arm: tests/iec60559.Rout differs from R's .Rout.save (the comparison does not fail, so `make check` passes): R prints the subnormals 1e-308 and 1e-316 as `10.000000e-309` and `10.000000e-317`. V in the saved logs of build 15's windows-11-arm default and openblas legs (build-r run 47035215638, jobs 144025152728 and 144025153350) and of build 14's windows-11-arm default (run 46319705915, job 141528985639); ubuntu-latest / openblas (job 144025153373) compares OK. Not OB-5's: R's reference BLAS gives it too. Cause (I): on Windows R maps snprintf to trio (src/gnuwin32/fixed/h/trioremap.h:35-36), whose long double has 64 bits on Windows ARM64 and 80 bits on x86_64. Work: `sprintf("%e", 1e-308)` and `print(c(1e-309, 1e-308))` on the omicron Windows ARM VM, the same with CRAN's R for Windows on ARM, then a menu (a record of a known diff, a fix, an R report) | CI round 2 of PR #61 (2026-12-03, finding F-R2-2 of the wave's notes) |
| N15-24 | check's remaining bootstrap reruns (CX-F2 after series 110): CI round 2 ran R's bootstrap again in check on 5 of 26 linux and 11 of 26 Windows legs, at random, never in verify-package (b15-release F68); round 3 on 13 of 74 legs (windows-11-arm 7 of 9, macOS 0 of 26) and in one verify-package (A windows-11-arm / minimal, job 144474772310). The host chains on ef5f87c3 (C-3): linux and macOS replays in none of 32 gated steps; delta's Windows VM ran it in each new flavor's second build (4 of 4), with 20 tree entries at new times and equal sizes and relinked DLLs differing in the PE TimeDateStamp and build id. Diagnosed in round 3: zig 0.17.1's cache and racy inputs (b15-release F69). Fixed by series 115, pending round 4 (R-D55 a with the digest cache, the user's choice 2026-12-04), checked on omega, the delta VM, omicron osx-arm64 and the win11-arm VM. Left: round 4's CI with no rerun (every leg's check and verify-package print "not running it again"; the *.hashed.list files say what each run hashed), then the bootgate-lists steps out of build-r.yaml in the next wave, or kept (a menu) | b15-release F68, F69, R-D54, R-D55 (the user, 2026-12-03 and 2026-12-04); host chains C-2, C-3 (b15/final/chains-r2-consolidated/mergelog-r2.md) |
| N15-25 | zig's Mach-O linker drops bind addends (F-macho-addend, build 15's known issue): zig 0.17.1 (both zigs, master too) writes the bind and weak-bind opcodes without an addend per slot (src/link/MachO/dyld_info/bind.zig: SET_ADDEND only on a symbol change, and a per-segment reset), so a dyld-bound data pointer into an exported weak definition, or one of several pointers at different offsets into one imported symbol, loads with the lowest same-symbol slot's addend. R (0 of 11,680 slots) and 36 compiled CRAN packages are clean; flang-zig's flang-23 and bbc are not (F-flang-fold, N15-28). Work (MACHO, the user, 2026-12-04): (1) a post-link bind check in rzig, in Zig: replay dyld's bind and weak-bind state for every macOS link rzig does and fail a link with a corrupt slot (a slot holding a weak function's stub exempt), both zigs, build 16; its teeth off once a fixed zig is pinned; (2) the upstream zig report with the weak, import and segment-carry reproducers and the `zig cc -bundle` crash (all four zigs crash; r-zig links with -dynamiclib and -shared), filed by the user from b15/macho-addend/upstream/zig-issue-draft.md (flang-pixi files none); (3) a conda-forge zig feedstock patch only if upstream is slow | chore-release-15 Known issues; b15/macho-verify/synthesis/summary.md, b15/macho-addend/upstream/ |
| N15-26 | Stress legs near the 360-minute job limit (F-R2-6): round 2's macos-15-intel conda leg used 355.2 minutes; round 3's openblas leg 294.1 (margin 65.9), the leg near the limit moving with the runner's speed. 118 writes the report whole and adds a summary step, with no step limit (b15-stress D22 d). Follow-ups (D22 b, c, e): (b) a deadline in stress.R from the job's start (a first step records the time; no new row after it, row timeouts capped, a final report naming the rows not run); (c) split the macos-15-intel conda leg (heavy rows in their own leg); (e) a Stress step limit from the job's start, `timeout-minutes: ${{ fromJSON(steps.budget.outputs.min) }}` (whether GitHub's schema takes it is I). First confirm on a hosted run that a job's timeout still runs the `if: always()` steps (the summary step and the upload; I today, b15-stress F35) | CI rounds 2 and 3 of PR #61 (finding F-R2-6; chore-release-15 Findings); b15-stress F35, D22 |
| N15-27 | windows-11-arm: pixi tasks end with status 1 and no message (F-R3-1): PR #61's CI round 3, stress dispatch 2 (upstream zig, run 47158542943) tree leg (job 144449320260), `zig="$(pixi run -e stress fetch-zig)"` under Git bash, before fetch-zig's "downloading" line; build dispatch A's full leg (job 144474772498, F-R3-1b), `pixi run -e full verify-tree` under pwsh, 3.3 s after its first line. Not 112 or 113 (no script or stress lock entry changed); the omicron VM did not reproduce it with file stdio. Round 4 carries a diagnostic (series 121, b15-release F72, R-D57): scripts/env.sh's ERR trap behind R_ZIG_ERRTRAP_DIR, set on the windows-11-arm legs of build-r.yaml and stress.yaml (since round 5 also on toolchain.yaml's windows-11-arm jobs and build.yaml's conda-package win-arm64 job, whose recipe gets it as a secret: R4-N3, R-D66, R-D68), records uploaded as errtrap-* when a job fails, and fsutil's volume info for C: and D:. On delta's Windows VM a stderr pipe whose reader is gone gives exactly the symptom and kills m2 bash by SIGPIPE before any ERR (no record). Round 4 (7701375): a record for each of the 3 failed windows-11-arm jobs, each naming its script line, and no silent exit. Work: read a failed leg's errtrap-* artifact and fsutil lines (a record: H2's line, or a child's signal; no record: a signal such as SIGPIPE, H1); a fix or a record; then remove the trap and the two steps, or keep them (a menu; TRAP-1 b adds a SIGPIPE record); a third occurrence in round 6 (stress 47509672454, windows-11-arm / toolchain, verify-toolchain, the trap on and no record: bash ended without a failed command), rerun green; merged as a known flake (R-D72), the SIGPIPE trap and watcher in build 16 | CI round 3 of PR #61 (finding F-R3-1; chore-release-15 Findings); b15-release F72, R-D57 |
| N15-28 | The macOS flang fold fix in r-zig (F-flang-fold, build 15's known issue: 8 CRAN packages fail on macOS, 21 more depend on them). flang-pixi builds flang-zig 23.1.5 build 1 with -fvisibility=hidden on macOS, on all six subdirs (its user's approval, 2026-12-04; lld-zig 0, flang-rt-zig 1, llvm-openmp 1 unchanged). Work, build 16 (the user, "Next for both"): flang-zig 23.1.5 build 1 is on universe since 2026-12-04 (all six subdirs; flang-pixi's test.yml green against it): pin flang-zig `*_1` (recipe/recipe.yaml, pixi.toml), relock, `rm -rf build/zig-cache` where a host kept one (zig's cache does not track the flang binary), full CI; set foldconst's and foldconst77's expect to ok (stress/packages.tsv; one row each since round 5, R4-N5) after a strict macOS leg shows them ok on both arches (round 4 ran foldconst ok on win-64); NOTES.md loses the known issue | chore-release-15 Known issues; b15/flang-fold/synthesis/; b15-stress F37, D24 |
| N15-29 | release.yaml's sources tar (line 439, `tar -cf out/R-$v-$n-sources.tar -C sources ...`) has none of package-standalone.sh's reproducible flags (--sort=name, owner and group 0, --mtime, --mode): its bytes depend on the runner and the download order (I, not run). Work: reuse tar_repro's flags, check that two runs give one sha | b15-release F70, R-D56 |
| N15-30 | Report to zig: Cache.checkInputPath compares a declared input's new hash with the input's own digest, which addInputPath never fills, so any changed mtime, and every racy input (stored as mtime 0, inode 0), misses with the same bytes; checkDiscoveredPath keeps the previous digest. With a fixed zig, R-D55 (a) stays (it keys on what the tree holds). The report is the user's to file | b15-release F69 |
| N15-31 | Vendored-dependency redesign (the user, R-D63, 2026-12-04): replace conda-forge's shared libraries in the standalone trees with r-zig/libs-built ones (zig-* static or private, built with relative or no baked paths) on all six platforms, so every OS uses one mechanism. Retires build 15's linux soname rename (vendor.zig's privatize, `.rz.` names), the CA rule's reliance on R_ZIG_CA_BUNDLE (patch 0011) and the cairo module's fontconfig loading (patch 0020). macOS keeps conda's install names until then. Also then: glib/gio and X11, which build 15 leaves with their sonames (the same collision as F77, not seen to break); libcrypto.rz.3 still tries the build env's ssl/openssl.cnf (its compiled-in OPENSSLDIR; missing on users' machines, trust unaffected); private sonames do not stop global symbol lookup: a system libssl loaded RTLD_GLOBAL first gives libcurl.rz.4 its OPENSSL_3.0.0 symbols from the system's (gamma, dyn.load(local = FALSE); R's own loads are local) | b15-release F77, F80, R-D62, R-D63; ties N15-18 (W8) and libs' catalog |
| N15-32 | Stress downloads during DNS outages (R4-N2): CI round 4's stress dispatch 2 macos-latest / tree lost Biobase and abind ("Could not resolve hostname", 3 tries) and so skipped DESeq2, scran and rstan; dispatch 3 macos-15-intel / tree / full had about 12 minutes of such failures, 3 targets and 9 dependencies download-failed, 6 targets skipped (round 3: one such leg). Work (the user, R-D65): a CRAN and Bioconductor source cache keyed by the package list (actions/cache), so a rerun or a later leg downloads nothing it already has; retries with backoff as the alternative | b15-release R4-N2, R-D65; b15/ci4r/synthesis.md |
| N15-33 | One bundled font set (the user, libs D154 and D158, confirmed 2026-12-04): the generic names (sans, serif, mono and the CSS forms) resolve to Liberation 2.1.x on every OS, explicit family names still reach the OS fonts, r-zig owns an opt-out switch (R-D62 D3). libs ships one noarch fonts package (alias-only fontconfig snippet, files under $PREFIX/fonts/liberation/); r-zig, build 16+: the linux and macOS fonts.conf wiring (patch 0020's configuration prefers the set), the Windows GDI devices (AddFontResourceEx FR_PRIVATE or another route) and the switch. After F76 (round 5) | b15-release R-D62; b15/DECISIONS.md (D154, D158) |

### 6c. Before build 15's release (the user's dispatches, not the next wave)

- The release gate (`.github/devdocs/RELEASE.md`, "Before" 1): a
  release PR with `full-ci` and `upstream-zig`, the four strict stress
  dispatches (the full Windows stress, b15-langs M3) and the Windows on
  ARM probe (b15-langs Q3 A), every table read row by row.
- What the records leave to CI: every leg's check and verify-package for
  "bootstrap inputs unchanged" (CX-F2); two dispatches of one commit for
  SOURCE_DATE_EPOCH (b15-release F57, F60); windows-11-arm for ND-D6's
  launcher, F32's rule, r-zig-tcltk's tests, busybox patch 0004 and the
  openblas legs (2026-12-03: windows-11-arm's openblas leg is withdrawn,
  b15-blas OB5-R2 c; N15-21); the macOS openblas legs (series 058);
  nloptr (series 060); ziptime with upstream zig on Windows; W11 on macOS, linux-aarch64
  and win-arm64; release.yaml's and release-check.yaml's first runs (the
  rehearsal); chain-arm64 CA-3 (stats-Ex on aarch64) and CA-4 (openblas
  threads).
- ST12: the stress lane's message to libs-zig-pixi, re-checked against
  the merged tree (the main session's).
- Status on PR #61's head 6db481e (CI round 3, read 2026-12-04; ST12
  sent 2026-12-02), and round 4 on series 114 to 121 as the final gate:
  chore-release-15/PLAN.md, "6c: before build 15's release".

---

## Work batches (parallel branches, no shared files)

Rule: only one batch edits `pixi.toml`/`pixi.lock`, only one edits `stress/packages.tsv`, and only one edits `.github/workflows/*`. The records under `.github/devdocs/` stay in B1, apart from each batch's own new PLAN.md.

**B1: `docs-backlog-hygiene`** (records only, gamma, about 2h)
- Items: Q2, Q3, Q18, Q22, and writing every 1b menu answer into the records. Plus a new `.github/devdocs/chore-release-12/PLAN.md` holding this backlog.
- Files: `.github/devdocs/{feat-zig-libs-universe,feat-winarm-gaps,feat-linux-libstdcxx,chore-lock-and-ci-refresh,feat-cross-platform-standardization,feat-initial-setup,feat-standalone-toolchain}/…`, `consolidation/CONSENSUS.md`, a release checklist doc, `CXX-STDLIB.md` (Q23 doc line).

**B2: `fix-rzig-quick`** (rzig code, gamma, then kappa/omicron)
- Items: Q1, Q7, Q8, Q9, H1, M-1 (Rhdf5lib define), the M-2 C++-standard half, Q24/Q25 tests, M-15's `-lunwind` decision.
- Files: `zigbuild/rspec.zig`, `zigbuild/tools/rzig/{makefile,compiler,fortran,windows}.zig`, the rzig pkg-builder source or the 0009 patch, the rzig unit tests.

**B3: `chore-env-ci`** (pixi, lock, workflows, gamma lock plus CI)
- Items: Q10, Q11, Q12, Q13 (plus drop win from the openblas envs if that is the outcome), Q15, Q16, Q19, M-3's env half (libprotobuf out of the win-arm64 stress env), M-4, M-5, the M10 menu outcomes.
- Files: `pixi.toml`, `pixi.lock`, `recipe/variants.yaml` (icu, only if lifted), `scripts/env.sh`, `.github/workflows/{upstream-zig,build-r,toolchain,build}.yaml`.

**B4: `fix-verify-scripts`** (scripts, gamma)
- Items: Q6, M-8, Q14, M-21 (optional), M-22 (optional).
- Files: `scripts/verify-tree.sh`, `scripts/pkg-parity.sh`, `scripts/package-standalone.sh`, `scripts/vendor-libs*`.

**B5: `test-stress-rows`** (stress data and tree contents, kappa plus Windows CI)
- Items: Q4, Q5, Q17, the M-2 tree half (`bin/Rscript` in the Windows tree), M-3's PATH-order half (only if B3 does not drop the env package), M-6, M1's x64 fallback if picked, H2 (include parity).
- Files: `stress/packages.tsv`, `stress/*.R`, the Windows install-list section of `build.zig`. B2 does not touch build.zig, so there is no conflict.

**Order:** B1–B5 run in parallel. After they merge, one CI wave runs group 2 (CI1–CI12) against the merged main. Then the release: K4 recipe comment in `recipe/recipe.yaml:235` (wt/chore-release-12), publish-preflight, the build.yaml dispatch (R-B1), and CI13. Groups 4 and 5 stay out of build 12 unless the menu pulls one in.

---

## Resolved (drop from the backlog)

- **Recent sweep:** A1 upstream-zig on #50/#51 (win-arm64 part moved to M-4); A2 full tier; A3 s2/sf/lwgeom absl; A4 sf on windows-latest; A5 make-path simulation; A6 tree leg with zig-libs; A7 verify-tree/bundle; A8 LIBS_ZIG_PIXI_TOKEN; A9 and A10 Next 4/5; A11 D5 committed (52220e6); A12 F6 re-run, so K7 is resolved too; A13 gamma worktrees; A14 omicron/kappa scratch; A15 `__clear_cache` upstream report (declined); A16 win-arm64 stress subset; A17 WinRT headers, avoided through zig-abseil; A18 C++ ABI on linux.
- **Older sweep, H list:** lld-zig pin; package-standalone `du`; D12 rattler flags; D8 cache key; D9 minimal deny-list; D10 glib; pango/harfbuzz pin; E3 binutils on linux; RZIG_PRINT_ARGV writer; linux C++ ABI; Windows slim/minimal; B24 binutils through rzig; B43 (only B39 stays, as M-25); less make; feat-shared-build-runner decisions; fix-zig-pkg-build-review decisions; the CONSENSUS boxes; standalone TODO phase boxes; phase-1 conda-package; cross-platform phases; initial-setup boxes; SOURCE_DATE_EPOCH; evex512; K2/bigobj; wheel licences; `--use-LTO`/Rprofile/dlltool/BINPREF; pkgconf remaining; win-zig-binutils ARM; tier1-engine UNVERIFIED; O-C10 optional stress dispatch, covered by later runs.
- **Code sweep:** "open point H" (R CMD config through rzig); sf, terra, gdalraster, lwgeom and s2 ok on Windows with zig-*; hdf5r, gsl, igraph, Rsamtools and scran ok on win-arm64 through the fallback; protolite and arrow ok on linux.
- **Build 15, round 4:** test hygiene (host chains C-10, C-11): the wheel tests keep pip's cache in their temporary directory (series 119, b15-wheel F44, D19); the Go telemetry files on omicron came from the host harness's own `go version`, not the cgo row, so the row is unchanged (b15-stress F36, D23); the harness runs `go version` with a scratch HOME next time.

One conflict needs checking before B3 edits anything: does `-Dblas=openblas` work on Windows? K2 says yes (build.zig:29,275,661). O-A15 says it is ignored there. Q13 settles it by reading build.zig's Windows branch.
