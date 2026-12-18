# runtime-capabilities: experiment notes

Every experiment behind [PLAN.md](PLAN.md), including the ones that failed
and the mistakes worth not repeating. All of 2026-12-17, R 4.6.2, zig
0.17.1, base commit `f9a37de`. PLAN.md's RC-F numbers hold the
conclusions; this file says how they were reached.

Logs and run scripts: the maintainer's `temp/r-zig-pixi/runtime-caps/`
(`scripts/`, and a directory per host). The worktrees and scratch
directories on the build hosts are removed. The final runs' step logs were
kept for linux-64 and macOS. For the three virtual machines (linux-aarch64,
win-64, win-arm64) only the results below and the summaries remain, as the
machines were reset.

## Where things stand

- Done: all experiments, the prototype on six platforms, PLAN.md.
- Waiting for the user: RC-D4 to RC-D8. All recommendations are (a).
- flang-pixi accepted the libomp request and builds `zig_*_6` (PLAN.md,
  "Requests to other sessions"). **Owed to it:** when it sends its CI run
  id, download the `channel-win-64` artifact (and win-arm64's), take the
  VM's lock, and run `tests/two-openmp-windows.sh <dir> 'zig_*_6'
  <channel dir>`. Expected: every line `RESULT ok` with two runtimes
  listed. Report the table back through the user.
- Then the main session implements the outline.

## Later the same day (2026-12-17)

- Universe has r-zig-slim build 18 since 2026-12-17 20:01 UTC. On
  win-arm64 it carries its own `libomp.dll` in R's `bin` (PLAN RC-F21).
- Git bash on Windows ARM is an x64 program: `PROCESSOR_ARCHITECTURE` is
  AMD64 there and `uname -m` x86_64. Ask `pixi info` for the platform.
  The first two ARM runs installed win-64 packages because of that.
- After copying a script into a VM, compare its md5: one copy failed
  without an error and an old script ran.
- For the VM on the Mac: `pixi install --platform win-arm64` on the Linux
  host with `RATTLER_CACHE_DIR` set, pack the cache, serve it on the wired
  address, unpack in the guest and set `RATTLER_CACHE_DIR` there (492 MB
  in 4 s). The maintainer's local copy of universe is served on another
  network and was a few days old; `RZ_UNIVERSE` points the test at it.
- A package install from the compile tree needs the env's zig: run
  `Rscript` through `pixi run -e full`, else `~/.pixi/bin/zig` (0.16) is
  found and rzig refuses it.
- New evidence directories: `review/nls`, `review/packages`,
  `review/win-harness`, `review/openblas`.
- The user answered RC-D4 to RC-D10: every recommended option. Open now:
  RC-D12 and RC-D13 (OpenBLAS as an add-on).
- The dispatcher's unit tests: `pixi run -e full rblas-test` (135 s the
  first time). A compile check for another target:
  `"$ZIG" build-obj -fno-emit-bin -lc -target <t> zigbuild/rblas/dispatch.zig`
  after `. scripts/env.sh`, inside `pixi run -e full`.
- No build file, recipe or workflow of the repository was changed.

## The prototype

Built from the `full` variant, because it already has every feature.

| piece | what it does |
|---|---|
| `build.diff` | static JPEG, TIFF, readline and ncurses from the zig-* packages, hidden in libR and cairo.so; setjmp shim in grDevices.dll (x86_64); R's `src/extra/intl` in libR on macOS; records and verify-tree without the env's `libintl.h` |
| `0028-capabilities-installed.patch` | `capabilities()` looks for the module files; a cairo device without its module is an error |
| `libomp-private.patch` | libomp neither looks for nor announces itself to another copy |

Repeat it: check out `f9a37de`, `git apply build.diff`, copy 0028 into
`zigbuild/patches/R-4.6.2/`, `pixi lock`, then `pixi run -e full build`,
`check`, `toolchain`. Put the private libomp in the tree **and** in the
env, then `contract` and `recommended`. The overlay comes after
`toolchain`, which checks the env's files against their records.

The private libomp, from LLVM 23.1.5's `runtimes/` with flang-pixi's own
options: `-DRZ_OMP_PRIVATE` in `LIBOMP_CXXFLAGS`, and on macOS
`-Wl,-unexported_symbol,__Z*` in `LIBOMP_LDFLAGS`. Cross-built for osx-64
(`CMAKE_OSX_ARCHITECTURES=x86_64`) and linux-aarch64
(`CMAKE_SYSTEM_PROCESSOR=aarch64`). On Windows it was the shipped DLL with
the registration variable's name changed
(`__KMP_REGISTERED_LIB_` to `__RZP_REGISTERED_LIB_`, two bytes differ). A
Windows DLL built from the patch has not been tried.

## OpenMP

1. **What R uses.** Four pragmas, off by default (RC-F1). Two files link
   libomp: libR and stats.
2. **Design A, R without libomp.** `-fopenmp-simd`, `linkOmp` returns at
   once, patch 0027 for two `#if` lines in `array.c` and one in
   `options.c`. Timings in RC-F8. Rejected, see 7.
3. **What packages import.** Symbol scan of the linux-64 test channel: 377
   shared objects, 18 use libomp, 34 names, 44 with data.table (RC-F13).
4. **Design B, a dispatcher onto the host's runtime.** torch's libomp
   exports all 44 names; scikit-learn's lacks three that data.table
   needs (RC-F12). Rejected without building it.
5. **A stub runtime for R without OpenMP.** Not needed: libomp is 0.3 MB,
   and on wasm packages compile without `-fopenmp`.
6. **Design E, the private libomp.** Three builds on osx-arm64: v0 as
   shipped, v1 without exported C++ symbols, v2 also without
   registration. Six load orders, two thread settings, five runs each:

   | runs that passed, of 60 | v0 | v1 | v2 |
   |---|---|---|---|
   | today's R | 5 | 10 | **60** |
   | R without libomp (A) | 10 | 20 | 60 |

   v1 removes the crash and leaves Error #15; v2 removes both.
   Of v0's failures 5 (today's R) and 10 (A) are crashes, the rest Error
   #15; v1 and v2 have no crash. So macOS should get both parts: without
   the first, removing the check would only uncover the crash (inferred,
   that build was not made). Linux and Windows need only the registration
   part.
7. **Why A went.** `pixi run recommended` on the A tree: mgcv compiled,
   then "libomp.so: cannot open shared object file". rzig adds no path to
   libomp because R has loaded it (`compiler.zig:663`).
8. **Other runtimes.** linux-64, per runtime and load order, with the
   real wheel: torch's libgomp, MKL's libiomp5 (local and global), libgomp
   global: 40 of 40. Shipped libomp beside libiomp5: Error #15. win-64:
   MKL, R's `colSums()` and data.table in turn: shipped 0 of 10, private
   10 of 10.
9. **Harder cases**, osx-arm64: `mclapply()` forks and a 150-round soak
   pass, with the final tree too. Two pools cost about 10%: 0.0285 s
   against 0.0258 s.

## Graphics

- `capabilities()` on unix is compile-time even for cairo; HANDOFF's E6 is
  wrong there (RC-F2). Without `cairo.so`, `png()` only warned and the
  plot went to `Rplots.pdf` (RC-F3).
- Tested by deleting and restoring `cairo.so` (winCairo.dll) and tcltk's
  library. Answers flip both ways, devices stop with the new error, pdf
  works. On Windows png, jpeg and tiff are in grDevices.dll and stay.
- With the files deleted, `tools::testInstalledPackage` (examples and
  tests) of grDevices, graphics, grid, stats, utils, tools, methods and
  datasets gives status 0 (linux-64).
- Windows `png(type = "cairo")` without winCairo.dll still gives R's old
  text. Windows without the fonts draws with the system font.
- The static libtiff and libpng broke the win-64 link with
  `duplicate symbol: __intrinsic_setjmp`; the repository's setjmp shim
  fixes it. win-arm64 does not need it.
- JPEG is 2.5 to 5 times slower than libjpeg-turbo (RC-F18).

## Translations, readline, ICU

- macOS libintl: R's own `src/extra/intl`, 19 `libintl_` names exported,
  `libintl.h` generated from `libgnuintl.h.in`, and `charsetalias.h` with
  one line (`* UTF-8`). Replaces two dylibs.
- `LANGUAGE=de` does nothing under `C.UTF-8`, with any build: glibc
  ignores it. Use `en_US.UTF-8` or `de_DE.UTF-8` in tests.
- readline was driven through a pseudo-terminal: `cledit`, Ctrl-A,
  Ctrl-E, Tab, under `TERM` xterm-256color, xterm-kitty, dumb and an
  unknown name.
- ICU: measured only, kept in the base (RC-F17).

## WebAssembly

The spike's R, in node, with both R patches. Base without cairo: answers
FALSE, clear error, pdf works. `cairo.so` as a side module with
emscripten-forge's libraries: all devices write files. Build inside the
activated environment (`pixi run -e em`): without it `EMCC_CFLAGS` is
missing and the modules do not register.

## Results per platform

Final design (E, 0028, `build.diff`), seconds per step:

| | build | check | contract | packages | recommended |
|---|---|---|---|---|---|
| linux-64 | 165 | 145 | 163 | 34 | 145 |
| linux-aarch64 (VM) | 90 | 71 | 182 | 55 | 93 |
| osx-arm64 | 84 | 80 | 170 | 37 | 99 |
| osx-64 (Rosetta) | 141 | 132 | 564 | 214 | 197 |
| win-64 (VM) | 438 | 190 | 777 | 142 | 169 |
| win-arm64 (VM) | 617 | 244 | 1389 | 158 | 182 |

All exit 0. The hosts differ, so the times compare nothing.

- A second `make check` in one directory prints six more "OK" lines: it
  also compares with the first run's output.
- The only notes are in `tools-Ex` (also before the change), `reg-plot`
  (one line), and `stats-Ex` on the two ARM platforms: the
  `HoltWinters(co2)` warning, and on win-arm64 also one rounded digit. The
  warning is in released build 17 on linux-aarch64 too.

Tested only with design A still in, and not repeated, because libomp has
no part in it: upstream zig on linux-64, the eight packages' installed
tests without add-on files, readline, translations and wasm.

## Mistakes that gave wrong results, and the check that catches them

The last two were found by a code review of these files.

1. **The wrong libomp.** data.table's suite "passed with the private
   libomp" but had loaded the env's shipped one: a package built inside
   the pixi env has the env's `lib/` in its search path. Print the
   process's loaded files (`/proc/self/maps`, `vmmap`) in every OpenMP
   test. Repeated correctly: 11,129 tests pass.
2. **The wrong R.** rpy2 takes the first `R` on PATH, before the wheel's.
   One run tested another R of the host. Keep PATH free of any `R`.
3. **A silent pip failure.** The venv had no pip, so the old wheel stayed.
   Compare a file of the installed wheel with the one just built.
4. **Stale files in `dist/`.** An earlier osx-arm64 size was 0.9 MB too
   large because old dylibs were left. Delete `dist/` before measuring.
5. **Testing inside the env only.** The missing path to libomp (OpenMP, 7)
   showed only in `recommended`, which installs outside the R tree.
6. **Tests that could not fail.** The macOS program passed R's
   `all.equal()` text on as "true", so a wrong `colSums()` would have
   counted as a pass; the package program printed FALSE and still ended
   with its OK line (the saved logs show TRUE for every package). Both
   are fixed, and the macOS runs repeated: 60 of 60 with today's R and
   60 of 60 with the final tree, each with the private libomp.
7. **Static checks not run.** `verify-tree` was missing from the first
   round and would have failed on readline's archives. Run every check
   of `build-r.yaml`, not only check and contract. With
   `verify-tree.sh` fixed, linux-64 passes verify-tree, smoke,
   pkg-parity, recommended, verify-recommended, hermetic,
   package-toolchain, package-recommended, verify-package and check;
   osx-arm64 passes verify-tree and smoke. The other four platforms did
   not run these.
