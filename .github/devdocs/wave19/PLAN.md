# Wave 19

Wave 19 follows wave 18's plan (.github/devdocs/wave18/PLAN.md, "Wave
19, planned"; MILESTONES.md, goals G12 to G30). It starts after build
18's PR (#84) and the follow-up that moves CI to the newest runners
and relocks (W18-P87, W18-L2).

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| W18-MS-D5 | pkgconf | **(a) built from source, wave 19's first stage** | user (a), 2026-12-14 |
| W18-N23-3 | bin/x64 on win-arm64 | **(a) no sub-architecture on win-arm64, as CRAN's R** | user (a), 2026-12-15 |
| W-P5 | the target-neutral changes from feat-wasm | **(a) step 1 (T1, T3's classing, T5, T9, T11, T14) as a design item of this wave, each proved by an unchanged slim tree on six platforms** | user (a), 2026-12-15 (feat-wasm lane) |
| W19-WASM | the WebAssembly target (emscripten-wasm32) in build 19 | **(a) yes, as a late stage after the target record (T1, T3): the target is one new row; the feat-wasm lane works on top of this wave's PR**; (b) now, in parallel; (c) wave 20 | user (a), 2026-12-15 |
| W19-T14R | the GLIBC floor check's reader | (a) the Python script, the objdump checks switched to it; (b) keep both; **(c) one reader in Zig: runtime_manifest.zig reads version needs; verify-tree, verify-toolchain (2.28 -> 2.17), verify-recommended and conda-package.sh use it** | user (c), 2026-12-15 |
| W19-GLIBC | `__glibc >=2.17` on r-zig-slim (metadata only) | **(a) in wave 19**; (b) a later build-number bump | user (a), 2026-12-15 |
| W19-CONTRACT | contract.zig repeats checkVariantConfig's rows | **(a) next wave, build.zig calls contract.zig**; (b) keep both | user (a), 2026-12-15 |
| W19-OMP | R from a win-arm64 conda env that is not activated, once bin/x64 and Rfe are gone (measured: today it starts through Rfe; the new layout fails 0xC0000135, as R.dll cannot find libomp.dll) | (a) accept, activation required; **(b) the conda build copies libomp.dll into R_HOME\bin, as the standalone tree has it**; (c) a launcher under another name | user (c) measure, then (b), 2026-12-15 |
| W19-ASLR2 | rzig and zig-toolchain-core's address_space helper (libs' ASLR fix, opt-in by SOURCE_DATE_EPOCH, linux) | **(a) wave 19: vendor core v0.3.3, rzig calls address_space.apply before it execs zig**; (b) not now (R's 6 ASLR builds identical); (c) a later wave | user (a), 2026-12-16 |
| W19-S1 | arrow:source after build 18's stress gate (F4) | **(a) -DZLIB_SOURCE=SYSTEM, on every OS** (libs publishes the same libraries everywhere) | user (a), 2026-12-16 |
| W19-S2 | the macos-15-intel conda leg's deadline (F5) | **(a) arrow runs last (before cxxmix), and the stress env takes libs' zig-* libraries instead of compiling heavy ones (W19-ZL)** | user (a), 2026-12-16 |
| W19-S3 | flang-pixi's build 4 | **(a) in wave 19, a commit of its own** | user (a), 2026-12-16 |
| W19-S4 | the stage 4 agents' six open questions (check scope, emitted comments, wheel files; kit scope, busybox names, other readers) | **(a) each agent's recommendation** | user (a), 2026-12-16 |
| W19-ZL-A | unix keeps conda-forge's gsl, hdf5 and libnetcdf for their config scripts (F8) | **(a) keep them until libs ships gsl-config, nc-config and h5cc, and ask libs to start** (libs slice 10, scheduled) | user (a), 2026-12-17 |
| W19-ZL-B | the 7 zig-* names new to Windows (gpgme, libassuan, libgcrypt, libgpg-error, libltdl, ncurses, readline) | **(a) keep them, tested on Windows** | user (a), 2026-12-17 |
| W19-ZL-C | conda-forge's libraries left in the Windows stress env | (a) keep; **(b) drop those not needed, tested locally** (W19-WC: all but libboost-headers) | user (b), 2026-12-17 |
| W19-ZL-D | arrow's heavy@linux tag | **(a) drop it** | user (a), 2026-12-17 |
| W19-ZL-E | arrow:source's re2 and abseil (F7) | **(a) -Dre2_SOURCE=SYSTEM -Dabsl_SOURCE=SYSTEM** | user (a), 2026-12-17 |
| W19-ZL-F | cxxmix's smoke crash on macOS arm64 (mimalloc suspected) | **(a) a separate item** | user (a), 2026-12-17 |
| W19-ZL-G | R_ZIG_ENV_LIBS runs (zig-* left out) have no conda-forge libraries to fall back to | **(a) accepted** | user (a), 2026-12-17 |
| W19-FL5 | flang-pixi's build 5 (no compiler change) | (a) wave 20; **(b) now, in commit 15's place** | user (b), 2026-12-17 |
| W19-REL | release from this PR or after stages 5 to 11 | **(a) release from PR #86 (build 17 is universe's newest; stages 5 to 11 follow in later PRs)**; (b) stages 5 to 11 on this PR first | user (a), 2026-12-17 |
| W19-NUM | the build number | **(a) 18, the number after universe's newest (17); build 18 was never published**; (b) 19, as the wave | user (a), 2026-12-17 |
| W19-CRAN | the package tests' CRAN snapshot (RELEASE.md Before 7) | **2026-12-16, the last full day with a snapshot** (was 2026-12-10) | implementer default, 2026-12-17 |
| W19-CM | verify-toolchain on linux-aarch64: Kitware's cmake 4.4.5 needs GLIBC_2.28, the floor is 2.17 since W19-T14R (PR #86's ubuntu-26.04-arm toolchain job failed) | **(a) cmake alone keeps the floor cmake.zig records for Kitware's archive (2.28 aarch64, 2.17 x86_64); every other file stays at 2.17**; (b) 2.28 for the whole linux-aarch64 toolchain; (c) 2.28 on all linux; (d) cmake built with zig first. libs is running a zig-cmake proof of concept (all 6 subdirs); its report reopens this. Revisited after the report (W19-F12): (a) kept for build 18; if libs publishes zig-cmake before the next stress round, that round tries it Closed with (d), 2026-12-19 (the user: zig-cmake and zig-openblas in the PR after #89): libs-zig-pixi published `zig-cmake 4.4.5 zig_*_0` on universe for all six subdirs; the standalone tree's `cmake/` is a copy of that package (`zigbuild/toolchain/build.zig` `cmakeDir`: `bin/cmake`, `share/cmake-4.4/{Modules,Templates}` from `<env>/zig-libs/<triple>/`), pinned in pixi.toml's toolchain feature. Kitware's five archives and build.zig.zon's `cmake_*` dependencies are gone, and with them verify-toolchain's exception: cmake is held to the common GLIBC 2.17 floor. `cmake/SOURCES` has zig-cmake's block and, as `linked:` lines naming `bin/cmake`, every static archive of the zig-* packages of its dependency closure, each with `LICENSES/<package>/`. conda keeps conda-forge's cmake (r-zig-extras) and the wheels PyPI's. The record is runtime-capabilities RC-D36 | user (a), 2026-12-17; revisit (a), 2026-12-17; user (d), 2026-12-19 |

## Stages

Order is execution order. Each stage is one commit or a few; the wave
is one PR (one CI run at the end, the core on every push).

| stage | goals | what | pass when |
|---|---|---|---|
| 1 | G12 | pkgconf from source on linux and macOS, in R_HOME/bin/toolchain/rcmd (W18-MS-D2) | MILESTONES.md G12 |
| 2 | N23-3 | win-arm64 without the x64 sub-architecture: build.zig, rzig's R_ARCH default, runtime-expect/windows.txt | the win-arm64 tree has bin/Rscript.exe and no bin/x64; R.version$platform is aarch64-w64-mingw32; win-64 unchanged; smoke and verify-tree on the win11-arm VM |
| 3 | W-P5 | target abilities instead of OS switches, step 1 (feat-wasm PLAN.md's T1, T3, T5, T9, T11, T14) | the slim tree unchanged on six platforms, two builds at one path each |
| 4 | G14, G15 | one environment table, one kit table | MILESTONES.md G14, G15 |
| 5 | G13 | the dev environment's port: no .sh left but a declared list | MILESTONES.md G13 |
| 6 | G16, G17 | hermetic gates; no sh in R's own build graph | MILESTONES.md G16, G17 |
| 7 | G18, G19, G20 | macOS without the SDK's libc, linux without patchelf, identity bar R2 | MILESTONES.md G18-G20 |
| 8 | G21, G22 | run-time host programs and the probe; channel parity | MILESTONES.md G21, G22 |
| 9 | G23-G28, G30 | the package toolchain's goals | MILESTONES.md |
| 10 | G29 | build 18 rebuilt from its tag | MILESTONES.md G29 |
| 11 | W19-WASM | emscripten-wasm32: its config set, link layout (reference BLAS linked in, T8), wasm-main.c, -fno-strict-float-cast-overflow, an rzig wasm mode with the target's R_INCLUDE_DIR, the host-tree bootstrap (feat-wasm PLAN.md W-F10 to W-F23) | R runs in node and a browser page; the feat-wasm lane's 22 packages give native answers; the six platforms' slim trees unchanged |

Carried from wave 18: build.sh deleted once `zig build conda` passes on
linux-aarch64, osx-64 and win-arm64; G10's empty cells; zig-openblas
after libs-zig-pixi's CONTRACT draft; rextendr on Windows (G11);
ZT-174 recorded.

The five directions (W18-U3) wait for their stage: the cross-built
linux-aarch64 R with G34, musl, the public channel with G25, a release
outside universe, and the paper from G9, G20, G24 and G29's numbers.

## The list

| item | state |
|---|---|
| stage 1, G12 | done 2026-12-16: pkgconf from source in R_HOME/bin/toolchain/rcmd; V linux-64 (build, toolchain, verify-toolchain, verify-tree, compile-tree, rzig-test, the pkg-config checks) and osx-arm64 (the same, and pkg-config through R CMD SHLIB with zig-libs' libxml2 and zlib, loaded) |
| stage 2, N23-3 | done 2026-12-16 on linux-64's checks and render (both Windows targets); the win11-arm VM run of the new layout pending |
| W19-OMP | done in code 2026-12-16: vendor.zig `omp`, build.zig condaOmpStep, verify-tree.sh's aarch64 conda check; V vendor.zig tests; the conda-package run and the VM pending |
| stage 3, W-P5 T5, T9, T11, T14 | done 2026-12-16 (one commit each) |
| stage 3, W-P5 T1 | done 2026-12-16: zigbuild/tools/targets.zig, one record per subdir, read by build.zig and platforms.zig; V the slim tree the same before and after at one path on all six platforms (linux-64 1952 files, osx-arm64 1948, osx-64 1948, win-64 3127, win-arm64 3111, linux-aarch64 1952 on a native arm64 VM; 0 differing); the toolchain and recommended build roots keep their own switches (a package dependency first) |
| stage 3, W-P5 T3 | done 2026-12-16: rzig's host (where it runs) and target (what it compiles for) apart in code; V rzig-test with both zigs, 246 dry-run command lines the same for linux, macOS and Windows, the slim tree the same but for rzig's binaries |
| W19-ASLR2 | done 2026-12-16: zig-toolchain-core v0.3.3 vendored (tag on e6c5c75, PR #11's merge; tree hash 3536cd04... from a fresh git archive and rzig-test's check); rzig calls address_space.apply at its start, so zig and flang run with ADDR_NO_RANDOMIZE on linux when SOURCE_DATE_EPOCH is set; V rzig-test 72/72 with both zigs (zig's persona set with a value, not unset or empty); slim tree: only rzig's binaries and the base packages' Built: dates differ |
| stage 4, G14 | done 2026-12-16: zigbuild/tools/environ.zig, the register of 57 names and every line r-zig writes; session and rcmd emitters write etc/Renviron, etc/Rcmd_environ and base's Windows Rprofile block; patch 0014 gone; the README's list generated |
| stage 4, G15 | done 2026-12-16: zigbuild/toolchain/kit.tsv and kit.zig; the toolchain build, rzig's names, census --kit and test-build-tools.R read it |
| stage 4 proof | V on the G14+G15 merge: slim and toolchain trees the same before and after on linux-64 (1952/22171 files), win-64 (3127/21459), linux-aarch64 (1952/22171) and win-arm64 (3111/21459), 0 differing; macOS by each agent (osx-arm64, osx-64); test-build-tools.R passes on Windows for the first time; rzig-test 321/321 + 72/72 with both zigs |
| stress gate of build 18 (08f4d0a) | read 2026-12-16, 31/31 legs: unexpected arrow:source on all five macos-latest legs (F4) and two rows not run on the macos-15-intel conda leg (F5); everything else ok or as expected. Build 18 is not released; the fixes are in this wave |
| W19-S1, S2 | done 2026-12-16: arrow:source passes -DZLIB_SOURCE=SYSTEM on every OS; arrow runs just before cxxmix (cxxmix must stay last: its smoke loads the run's cxx packages); V arrow:source --strict ok on linux-64 (6.06 min) |
| W19-ZL | done 2026-12-17: the stress env takes every zig-* library libs publishes, on every OS (stress/zig-libs.sh); linux and macOS drop the conda-forge libraries they replace; arrow links zig-arrow by pkg-config everywhere (linux 13.45 -> 1.08 min, macOS arm64 19.16 -> 0.55, x86_64 49.93 -> 0.93); V linux-64 31/32 rows ok, magick as expected; osx-arm64 and osx-64 the changed rows ok |
| W19-WC | done 2026-12-17: no conda-forge library in the Windows stress env but libboost-headers; relock 96 removals in the Windows stress env only; V stress g0 g3 g4 32/32 ok, 0 unexpected, on win-64 (delta VM) and win-arm64 (omicron VM); the moved rows link zig-* |
| W19-S3, FL5 | done 2026-12-17: flang-zig, flang-rt-zig and llvm-openmp build 5, lld-zig 3 (build 4 first, tested on six platforms 2026-12-16); relock changes those four only; V build, toolchain, verify-tree, smoke and rzig-test on all six platforms (321/321 on linux and macOS, with both zigs and the 72 script checks on linux-64; 292/321 on Windows, 29 skipped: shell-script stand-ins, modes, symlinks); linux-64 stress g0 g3 g4 --strict 29 ok, magick fail-abi as expected, 0 unexpected |
| release prep | 2026-12-17: CRAN snapshot 2026-12-16; V linux-64: contract, pkg-parity and hermetic pass against cran/2026-12-16; then full-ci and the stress gate on the release sha |

## Findings

| id | tag | finding |
|---|---|---|
| W19-F1 | V | T11's platform check caught N23-3's recipe context `rarch`, which named win-64 only ("win-64 in 2 conditions, win-arm64 in 1"): the two changes were made apart and met only in the merge. `rarch` now names both Windows arches; rattler-build renders etc/x64 and libs/x64 on win-64 and neither on win-arm64. |
| W19-F2 | V | A tree built in the stress env carries conda-forge's fontconfig configuration (that env has conda-forge's fontconfig, so writesFonts is false by design), and verify-tree rejects it; a later default-env build into the same prefix then fails on the stale etc/fonts/conf.d. Release trees are built in the default env; a test tree for verify-tree must be too. |
| W19-F3 | V | R's own build compiles with zig straight from build.zig, not through rzig, so W19-ASLR2's fixed address space covers package builds only. R's slim tree was the same in 6 builds of 6 with ASLR on (1952 files, wave 18); a rarer flip is not excluded. |
| W19-F4 | V | build 18's stress gate (conda-forge zig, strict): arrow:source fails on macos-latest (tree), ok in build 15. zig-libs' libcrypto.pc requires zlib; CMake's FindOpenSSL, given a static libcrypto, calls find_package(ZLIB), which defines ZLIB::ZLIB from zig-libs, and arrow's bundled zlib then adds the same target and stops. linux's stress env still finds conda-forge's shared OpenSSL. |
| W19-F5 | V | The macos-15-intel conda leg of build 18's gate left stringi:bundled and RcppParallel:system-tbb unrun: arrow's libarrow build hit its 60 min timeout on a slow runner, and the run's deadline (near the job's 360 min limit, N15-26) then started no later row. Hosted macos-15-intel runners differ about 2x in speed. |
| W19-F6 | V (libs) | zig's global cache hits only for a zig binary at the same path: one ZIG_GLOBAL_CACHE_DIR shared by two envs' copies of the same zig missed for the second (26.5 s cold, then 0.2 s). Every fresh rattler-build test env misses (I: our conda-package tests too; a CI time candidate, not a failure). |
| W19-F7 | V | arrow:source with zig-re2 in the env compiled arrow against zig-re2's headers (rzig's zig-libs -I beats the bundled target's -isystem) and linked the bundled re2 that nixlibs.R asks for, so arrow failed to load. -Dre2_SOURCE=SYSTEM -Dabsl_SOURCE=SYSTEM take both from the env. |
| W19-F8 | V | CRAN's gsl, hdf5r and ncdf4 configure only through gsl-config, h5cc and nc-config, which zig-gsl, zig-hdf5 and zig-netcdf do not ship (.pc files only): with zig-* alone each stops in configure. unix keeps conda-forge's three until libs ships the scripts (slice 10), and those rows link conda-forge's libraries meanwhile. |
| W19-F9 | V | No Windows row needs a conda-forge library: with only libboost-headers left, g0 g3 g4 pass on both Windows arches and openssl, gert, qs2, xml2 and the font and image rows link zig-* (the report's zig-libs column). conda-forge's openssl, zstd and libxml2 stay in the env as cmake's, curl's and glib's dependencies, linked by no row. magick takes its own static bundle. |
| W19-F10 | V | PR #86's ubuntu-26.04-arm toolchain job failed on Kitware's cmake (GLIBC_2.28 > 2.17), a known need (cmake.zig) that W19-T14R's floor change missed: the wave's local runs built the toolchain on every platform but ran verify-tree, not verify-toolchain, after it (vm-fl5.sh, omega-fl5.sh); on linux-64 Kitware's cmake needs only 2.17. Local checks for a change to a verify script run that script on every platform. With W19-CM a, verify-toolchain passes on omega (linux-64, cmake 2.17) and the linux-arm VM (linux-aarch64, cmake 2.28, the 6 other files 2.17); cmake's bound lowered on purpose (2.16, 2.27) fails, and 1415df2's script fails on the VM as CI did (lock cdfb4449). |
| W19-F11 | V | PR #86's windows-11-arm default job failed on 1415df2 and ec8a4d0 in verify-bundle's R CMD PATH check: since 443a91d win-arm64 R has no x64 sub-architecture, and the check took the first PATH entry ending in /bin, bin/toolchain/usr/bin (base's Rprofile puts it first), not R_HOME/bin, so it read the wrong four entries. R's PATH was right. The check now matches R_HOME's bin as a whole normalized path; verify-package passes on the win2025 VM (win-64, bin/x64) and the win11-arm VM (win-arm64, bin) with the four cases (unset, empty, R_CUSTOM_TOOLS_PATH, R_ZIG_TOOLCHAIN_ENV); lock cdfb4449. As F10: the local runs for 443a91d did not run verify-package on win-arm64. |
| W19-F12 | V (libs) | libs' zig-cmake proof of concept (cmake 4.4.5 with zig-toolchain 0.4.0, branch poc-zig-cmake): all 6 subdirs build (Windows adds -lole32 -loleaut32; macOS a CMake_NO_COREFOUNDATION patch: no frameworks, .app programs read from Info.plist, `cmake --open` unsupported). linux needs glibc's libraries only, at most GLIBC_2.17; Windows system DLLs and UCRT only; macOS libSystem only, minos 13.0. curl from zig-* (OpenSSL 3.6.0 on unix, Schannel on Windows). 50 to 110 s per subdir on omega, 7.7 to 8.7 MB packages. Natively on all 6: --version, a Ninja and zig cc project, and an HTTPS download with TLS_VERIFY. Its linux-aarch64 crash at start was b13-make-aarch64's F1 (rattler-build's patchelf relink), fixed by binary_relocation: false. |
