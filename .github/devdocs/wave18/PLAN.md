# wave18: build 18, the open backlog in one chain

Build 17 is published. Wave 18 carries the recipe's build 18 and the
whole open backlog, as one pull request with one commit per topic and
CI run once, on the 6-job core (full-ci only before the release).

Base: main 6ce8515 (#82 relock-flang3 and #83 b21-core3 merged).

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| W18-D1 | the next wave | **(a) build 18 bump + the wave-18 list**; (b) stress gate and WoA probe first; (c) stop | user (a), 2026-12-13 |
| W18-D2 | how much of the backlog | **"fold all backlog into this next chain of work"** | user, 2026-12-13 |
| W18-U1 | Windows cairo (winCairo.dll) | **(a) one cairo: pango and fontconfig text on Windows, through an R patch and libs-zig-pixi's zig-cairo, zig-pango and zig-fontconfig; a and b prototyped on the Windows x64 VM first, b the fallback**; (b) libs-zig-pixi's zig-cairo with GDI text; (c) a GDI-only zig-cairo-gdi, as Rtools | user (a), 2026-12-13 |
| W18-U2 | owner of the 15 recommended packages (feat-just-works F80 (5)) | **(a) they stay out of the rz-cran channel; a package that depends on one names r-zig-recommended**; (b) r-zig-recommended becomes a metapackage over rz-cran-* | user (a), 2026-12-13 |
| W18-U3 | scope | **(a) the open list and a triage of the older items (closed or folded in); the five directions (cross-built linux-aarch64, musl, the public channel, a release outside universe, the paper) become wave 19's plan**; (b) a and the directions; (c) the open list only | user (a), 2026-12-13 |
| W18-U4 | implementer defaults the user never confirmed (b16-blas, b16-t9, b17-repro, b16-ci, D-10 refined, the zstd worker mode) | (a) confirm all; **(b) one menu each, during the wave** | user (b), 2026-12-13 |
| W18-U5 | the BLAS, repro and CI defaults never confirmed (b16-blas D-a..q, D-T2-a..d; b17-repro B17-1..5; b16-ci CI-D2..17; D-10 refined) | **all confirmed as recorded, except D-q: (b) zigbuild/toolchain/licenses/libgfortran5 removed** | user, 2026-12-13/14 |
| W18-U6 | the zstd worker mode of the shared .conda packer (register ZT-119) | **(b) four workers, as zig-toolchain-core's canonicalize-conda: compat/channel.py changes**; (a) none | user (b), 2026-12-13 |
| W18-E1 | R_ZIG_ENV_LIBS, the linux libstdc++ opt-in (b16-t9 T9-A, T9-B) | **(a) kept, one switch, same name**; (b) renamed; (c) removed | user (a), 2026-12-14 |
| W18-E2 | R_ZIG_ENV_LIBS on macOS | (a) folded to off; **(b) kept** | user (b), 2026-12-14 |
| W18-E3 | R_ZIG_SYSTEM_LIBS (T9-G) | **(a) removed in build 18, a warning when set**; (b) deprecated; (c) kept | user (a), 2026-12-14 |
| W18-E4 | the mixed-runtime checks (T9-E, T9-F, T9-J, T9-K, T9-L, B17-5) | **(a) all kept, as recorded; their messages name the opt-in** | user (a), 2026-12-14 |
| W18-E5 | R_ZIG_ENV_RPATH | **(a) kept until repo/ is kept or retired** | user (a), 2026-12-14 |
| W18-E6 | rzig's linux libc++ build option | **(a) gone: libc++ is the only linux build** | user (a), 2026-12-14 |
| W18-M16 | the libc++ mirror (register M-16 c) | **(a) deleted, R's own build included; the tripwire stays** | user (a), 2026-12-14 |
| W18-WIN1 | iconv on Windows | (a) R's win_iconv; **(b) zig-libiconv, as unix (an R patch)** | user (b), 2026-12-14 |
| W18-WIN2 | the standalone Windows zip | **(a) ships zig-libs/<triple>**; (b) none; (c) an add-on | user (a), 2026-12-14 |
| W18-WIN3 | the Windows conda packages' run dependencies | **(a) the zig-* packages, as unix**; (b) conda-forge's | user (a), 2026-12-14 |
| W18-WIN4 | one R on Windows | **(a) in this wave**; (b) its own wave | user (a), 2026-12-14 |
| W18-WH1 | OpenMP in the wheels (WHEEL-1) | **(1) on for linux, off for macOS until one OpenMP runtime per process works there**; (2) on with docs; (3) off | user (1), 2026-12-14 |
| W18-M3 | pkg-config in R CMD on unix | **(a) PKG_CONFIG_LIBDIR set: zig-libs, R's own and the env's .pc files only**; (b) the host's visible; (c) rzig repairs host paths | user (a), 2026-12-14 |
| W18-M1 | the geos-config shim and the opt-in's PATH | **(a) both fixed; sf, terra, lwgeom, gdalraster, protolite and RProtoBuf move to zig-* without the opt-in** | user (a), 2026-12-14 |
| W18-N17 | N15-17, the Windows toolchain build | **(a) in this wave, after one R on Windows, on the Windows x64 VM** | user (a), 2026-12-14 |
| W18-LD | a shared `ld` for flang-zig and rzig (N15-14) | **lld-zig stays (flang-zig keeps working without zig); no shared launcher; rzig keeps its bare `ld` answer** | user, 2026-12-14 |
| W18-M10W | zig-zstd in the Windows packaging environment (register M-10) | **(a) yes, so Windows .conda files are canonicalized too (combined relock)** | user (a), 2026-12-14 |
| W18-M13 | absolute rpaths in macOS packages (register M-13) | (a) relink stays; (b) tripwire only; **(c) rzig writes relative rpaths now, r-zig-recommended drops the relink** | user (c), 2026-12-14 |
| W18-REL2 | build provenance attestations | **kept in release.yaml only, as now; revisit at the first stable release other projects depend on** | user, 2026-12-14 |
| W18-M17 | M17-1, M17-2 (PROVENANCE.txt, the conda-forge provenance guard), REL3-1 (PyPI checksums job) | **(a) each** | user (a), 2026-12-14 |
| W18-C2 | cut 2 (feat-just-works P42) | **zig build conda (N15-1) in this wave as its own commit, the dev environment's port in wave 19; rzig's patch applet on unix; make and busybox long paths fixed and zip patched; GNU make stays the fallback** | user, 2026-12-14 |
| W18-MS | how the tool work is split | **three milestones, A (tools that build R), B (R's runtime dependencies), C (the package toolchain), plus a shared lane S; plan in .github/devdocs/wave18/MILESTONES.md** | user (workflow request), 2026-12-14 |
| W18-MS-D1 | host tools allowed on unix | **(a) /bin/sh and a generated, checked POSIX list, for waves 18 and 19 (G31 reopens it)** | user (a), 2026-12-14 |
| W18-MS-D2 | which tools reach the session and which reach R CMD only | (a) all session-wide; **(b) the full tools session-wide; r-zig's own (patch applet, pkgconf, archive applets) on R CMD's PATH only**; (c) all R CMD only | user (b), 2026-12-14 |
| W18-MS-D3 | milestone layout | **(a) A, B, C and lane S** | user (a), 2026-12-14 |
| W18-MS-D4 | the build-18 gate | **(a) G5-G8 and .conda payload identity on linux-64, osx-arm64 and win-64; the other subdirs measured** | user (a), 2026-12-14 |
| W18-MS-D5 | pkgconf | **(a) built from source, wave 19's first stage** | user (a), 2026-12-14 |
| W18-MS-D6 | rzig doing a package's build after configure | (a) everywhere; (b) never; **(c) only for packages on a list proven equal to make** | user (c), 2026-12-14 |
| W18-MS-D7 | sh on Windows | **(a) busybox ash stays as sh.exe and bash.exe through wave 19; decided again on G1's numbers** | user (a), 2026-12-14 |
| W18-MS-D8 | CA certificates on unix | (a) the bundle; (b) the system directory; **(c) both: R's curl gets CAINFO and CAPATH; ca-certificates a run dependency** | user (c), 2026-12-14 |
| W18-L1 | libomp's lookups of host libarcher.so and libmemkind.so at the first parallel region | (a) `OMP_TOOL=${OMP_TOOL-disabled}` in etc/Renviron and a flang patch for libmemkind; **(b) a flang patch for both, no R-side setting (b1: no stopgap)**; (c) the Renviron line only; (d) record | user (b1), 2026-12-15 |
| W18-N23 | the wrong 17-digit output on win-arm64 (N15-23) | (a) record; **(b) measure CRAN's win-arm64 R first, patch only if it prints otherwise**; (c) an R bug report | user (b), 2026-12-15 |
| W18-N23-2 | after F14: CRAN prints the same digits | **(a) record as upstream R's**; (b) an R patch of our own; (c) a report to R | user (a), 2026-12-15 |
| W18-N23-3 | bin/x64 on win-arm64 (F14) | **(a) no sub-architecture on win-arm64, as CRAN's R, in wave 19**; (b) keep and record | user (a), 2026-12-15 |
| W18-U7 | the CP65000 (UTF-7) tail | **(a) record**; (b) an R patch; (c) upstream | user (a), 2026-12-15 |
| W18-D2W | R CMD-only tools on Windows | **(a) busybox patch and pkgconf stay on the session's PATH**; (b) R CMD only, as on unix | user (a), 2026-12-15 |
| W18-N158-D1 | mirror.zig's tries | **(a) each try a child process; https through a proxy refused**; (b) in-process | user (a), 2026-12-15 |
| W18-L2 | libs-zig-pixi's #33 (zig-toolchain 0.3.0, 82 libraries, builds +1) | **(a) a relock PR after this wave, with flang's llvm-openmp 4 (W18-L1) and core v0.3.1 if out**; (b) in this wave; (c) wait for core v0.3.1 | user (a), 2026-12-15 |
| W18-FE1 | a program linked with R CMD config's --ldflags (-fopenmp) cannot find libomp on macOS (F16) | **(a) rzig adds an rpath to libomp's lib/ on an executable link that gets its -lomp, outside conda envs**; (b) the check adds the rpath; (c) skip on macOS, wave 19 | user (a), 2026-12-15 |

## The list

| item | what | state |
|---|---|---|
| ZT-173 / M-20 | rzig's zig cache keyed by single-job, filled by a -j1 run, so compiler_rt's `__anon_N` names do not follow the CPU count | done |
| M-7 | COFF object name = the `-o` basename | done |
| M-16 (c) | ZIG_LIBCXX unset in rzig's child, with a tripwire; the libc++ mirror deleted (W18-M16) | done |
| ZT-015 | `-E` with `-c` (meson): zig-toolchain-core v0.3.1 (D-23), vendored | done |
| ENV-1 | W18-E1..E6: R_ZIG_SYSTEM_LIBS removed with a warning, rzig's linux libc++ option gone | done |
| M-1, M-3 | W18-M1, W18-M3 | done |
| Windows cairo, one R on Windows | W18-U1 (a), W18-WIN1..4: winCairo on zig-cairo and zig-pango (patch 0025), zig-libiconv (patch 0026), zig-libs in the zip, libomp the only vendored DLL | done; G8 below |
| WHEEL-1 | W18-WH1 | done |
| M-8, M-10, M-13, M-17, N15-29, REL-3 | prefix maps, one epoch and canonicalized .conda files, relative rpaths with a tripwire, PROVENANCE.txt and its guard, reproducible tar, PyPI checksums | done |
| N15-6, -9, -10, -12, -14, -17, -20, -26, REC-21, PKG-10 | the small items (triage) | done |
| zig cc --version | build.zig's version probes use a fixed target, so zig starts no host cc | done |
| G1, G3 | census tool, run-time manifest (MILESTONES.md) | done |
| G4 | code-page aliases (patch 0026) | done; UTF-7 open |
| G7 | rzig `patch` on unix, R CMD only | done |
| G6 | long paths in make, busybox and zip | done |
| G5 | `zig build conda` | done: payload equal to the build.sh path on linux-64, osx-arm64 (both zigs) and win-64; build.sh deleted after the other subdirs pass |
| G11 | run-time compilation from a plain session | 15 of 18 ok; win-64 TMB was rzig's OBJECTS split (fixed), win-64 rextendr needs Rtools and Rust |
| G2 | launcher facts | done: bash from the caller's PATH on unix, cmd.exe on Windows |
| G8 | one R on Windows finished | done on win-64 (conda build, verify-bundle, wheel) and native win-arm64 smoke |
| G9 | .conda identity | done: 7 of 7 equal across path, time and CPU count on linux-64, osx-arm64, win-64 |
| G10 | three-architecture record | from the pull request's full-ci and the stress dispatch |
| zig-openblas | libs-zig-pixi D241; the CONTRACT entry first | waits on libs-zig-pixi's draft |
| ZT-174 | macOS `-g` link nondeterminism | upstream zig; recorded |
| M-11, M-12, M-14 | shared-core extractions | later, zig-toolchain-core's own line |
| stress, WoA probe, repro dispatch | chore-release-16 R16-D3 | the user dispatches |
| build 18 | recipe number 17 to 18 | last commit |

## Findings

| id | tag | finding |
|---|---|---|
| F1 | V | #82's CI (6-job core, 478ee46): 13 pass, 7 skipped by design, no fail. #83's (812dddd): 13 pass, 6 skipped by design, no fail. |
| F2 | V | flang-pixi's native linux-aarch64 build of its 4302f08 matched CI run 48957478115 byte for byte for all five packages (zig_9514942): universe's linux-aarch64 files are reproduced independently (flang-pixi, 2026-12-13). |
| F3 | V | Every library on the cairo and pango text path is on universe for win-64 and win-arm64: zig-cairo 1.18.6 _1, zig-pango 1.58.3 _0, zig-harfbuzz 12.3.0 _2 (no graphite), zig-fontconfig 2.17.1 _1, zig-freetype 2.14.1 _2, with fribidi, pixman, glib, pcre2, libffi, libpng, zlib, expat, brotli and bzip2 (libs-zig-pixi, from universe's repodata, 2026-12-13). |
| F4 | V | rattler-build 0.80.1 exports its own SOURCE_DATE_EPOCH (its start time) after the recipe's secrets, so the epoch never reached R's build on either path: `Built:` was the wall clock. The recipe's secret is now R_ZIG_SOURCE_DATE_EPOCH, which `zig build conda` passes to its builds as SOURCE_DATE_EPOCH. |
| F5 | V | rattler-build starts a script line with the bash found on the caller's PATH on linux and macOS (the build env's first, then the caller's), and with cmd.exe on Windows, where `zig` is conda-forge's zig.bat. |
| F6 | V | `zig build conda`'s payload equals the build.sh path's file by file on linux-64 (2581 files), osx-arm64 (2577), both zigs, and win-64, at one path and epoch. |
| F7 | V | Two builds of the 7 packages at different paths, times and CPU counts give the same `.conda` sha256 on linux-64, osx-arm64 and win-64. On linux-64 the standalone archives and the wheel are equal too. |
| F8 | V | Windows packages kept the work path in `info/recipe/rendered_recipe.yaml`, written with `\`: the finish step's map named the `C:/` form, from which canonicalize-conda derives no `\` form. conda-package.sh now passes the `C:\` form. |
| F9 | V | R's `.vinstall_package_descriptions_as_RDS` rewrites a base package's Meta/package.rds only when it is not newer than DESCRIPTION; the step before it writes both. On linux the rewrite never happened; on Windows, whose file times tie, it sometimes rewrote methods' with a different References wrap. build.zig no longer runs the step; linux's packages are unchanged. |
| F10 | V | rzig split a make variable, OBJECTS, with shell word rules, which dropped the backslashes of a Windows tempdir() path (`TMB::compile`); it now splits at blanks, as make does. |
| F11 | V | Rcpp, cpp11, inline and rstan compile from a plain R session through rzig on linux-64, osx-arm64 and win-64; TMB on linux and macOS, and on Windows after F10; rextendr on linux and macOS (G11). |
| F12 | V | PR #84's core CI: the unix `default` legs failed in verify-bundle.sh, which still wanted R CMD's PATH to start with bin/toolchain/usr/bin; G7 put bin/toolchain/rcmd first there (W18-MS-D2). The check now wants rcmd, then the build tools. Past it, on omega, tls-check.R still had build 17's CA rule (a directory alone under SSL_CERT_DIR); with W18-MS-D8 c a file and a directory are trusted together, and the checks now pair them. Its CONDA_PREFIX check flagged rzig's prefix maps of zig's lib dir, in the build env with conda-forge's zig (CI uses upstream zig); they are left out as the zig word is. |
| F13 | V | PR #84's macos-latest leg: pkg-parity saw digest's `-ffile-prefix-map` words in another order on the two paths. rzig orders them by directory length (prefix_map.zig), and the package's temporary directory and rzig's zig cache differ in length between installs; pkg-parity now sorts those words before comparing. |
| F14 | V | CRAN's R Core win-arm64 builds (R 4.5.3, R-devel r89353) print the same `%.17g` digits as r-zig on win-arm64 (1e-300 as 0.99999999999999947e-300): upstream R's (trio in a 64-bit long double). r-zig's win-arm64 R has bin/x64 and reports `aarch64-w64-mingw32/x64`; CRAN's has no sub-architecture. |
| F15 | V | libomp looks up libarcher.so and libmemkind.so at the first parallel region, not at R's start; OMP_TOOL set inside the session removes the libarcher lookup only. flang's llvm-openmp 4 removes both (flang's trace); macOS has the libarcher lookup only, Windows neither (flang, from the binaries' strings). |
| F16 | V | PR #84's second core CI run: macos-latest failed in verify-bundle's new front-end check (N15-9). R CMD config --ldflags has -fopenmp, rzig added -lomp, and macOS's linker kept libomp in a program that calls none of it; its only rpath was R_HOME/lib, libomp is in <top>/lib, so dyld aborted. linux passed only because zig's ELF link dropped the unused libomp. After W18-FE1 a program that calls OpenMP, linked by the tree's zig-cc, has a RUNPATH to <top>/lib and runs in an empty environment (omega). |

## Wave 19, planned

Wave 19 follows the goals G12 to G30 in MILESTONES.md, pkgconf from
source first (W18-MS-D5), and the five directions W18-U3 moved here:

| direction | first step |
|---|---|
| cross-built linux-aarch64 | a linux-aarch64 R built on linux-64, compared with the native build (G34's first half) |
| musl | a linux-64 musl R from the same build graph; which zig-* libraries libs-zig-pixi has for musl |
| the public channel | the rz-cran channel's packages served beside universe, their parity with CRAN (G25) |
| a release outside universe | the GitHub Release and PyPI legs (B16-D75's one-time setup), the standalone archives and wheels as release files |
| the paper | the measurements of waves 18 and 19 (G9, G20, G24, G29) as its results |

Carried from wave 18:
- build.sh deleted once `zig build conda` passes on linux-aarch64,
  osx-64 and win-arm64 (G5; the delete is its own commit).
- G10's empty cells, from build 18's full-ci and stress runs.
- zig-openblas, after libs-zig-pixi's CONTRACT draft.
- rextendr on Windows looks for Rtools (G11): a compat-table row, and
  r-zig's cargo linker setting in a plain Windows session.
- the relock onto libs-zig-pixi's #33 and flang's llvm-openmp 4 /
  flang-rt-zig 4 (W18-L2, W18-L1).
- no bin/x64 sub-architecture on win-arm64 (W18-N23-3): build.zig,
  rzig's R_ARCH default, runtime-expect/windows.txt, tested on the
  win-arm64 VM.
- ZT-174 (macOS `-g` links): upstream zig; recorded.
