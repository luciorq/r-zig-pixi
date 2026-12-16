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
| stress gate of build 18 (08f4d0a) | dispatched 2026-12-16; a failure is fixed in this wave, and build 18 is then not released |

## Findings

| id | tag | finding |
|---|---|---|
| W19-F1 | V | T11's platform check caught N23-3's recipe context `rarch`, which named win-64 only ("win-64 in 2 conditions, win-arm64 in 1"): the two changes were made apart and met only in the merge. `rarch` now names both Windows arches; rattler-build renders etc/x64 and libs/x64 on win-64 and neither on win-arm64. |
| W19-F2 | V | A tree built in the stress env carries conda-forge's fontconfig configuration (that env has conda-forge's fontconfig, so writesFonts is false by design), and verify-tree rejects it; a later default-env build into the same prefix then fails on the stale etc/fonts/conf.d. Release trees are built in the default env; a test tree for verify-tree must be too. |
| W19-F3 | V | R's own build compiles with zig straight from build.zig, not through rzig, so W19-ASLR2's fixed address space covers package builds only. R's slim tree was the same in 6 builds of 6 with ASLR on (1952 files, wave 18); a rarer flip is not excluded. |
| W19-F4 | V | build 18's stress gate (conda-forge zig, strict): arrow:source fails on macos-latest (tree), ok in build 15. zig-libs' libcrypto.pc requires zlib; CMake's FindOpenSSL, given a static libcrypto, calls find_package(ZLIB), which defines ZLIB::ZLIB from zig-libs, and arrow's bundled zlib then adds the same target and stops. linux's stress env still finds conda-forge's shared OpenSSL. |
