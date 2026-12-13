# relock-flang3: flang-pixi's 4302f08 builds

flang-pixi rebuilt its LLVM 23.1.5 toolchain at 4302f08 and published
it to `universe`: flang-zig, flang-rt-zig and llvm-openmp build 3,
lld-zig build 2, six subdirs. What changes for r-zig: reproducible
outputs on every platform (archives, binaries, package metadata);
win-64 flang-rt-zig's MinGW CRT objects built in one job with a
private cache, bare member names and -g0; macOS libomp linked against
a pinned SDK's libSystem.tbd, with a relative rpath, no relink and a
fixed UUID. No feature or ABI change. This branch moves pixi.toml's
and recipe/recipe.yaml's pins from build 1 to build 3 and relocks.

Base: main a2af912.

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| RF-D1 | when to test flang's builds | (a) after flang's publish; **(b) before it, from delta's local channel with a dev lock, so flang publishes tested files** | user (b), 2026-12-12 |
| RF-D2 | the relock | **(a) the three pins (flang-zig, flang-rt-zig build-number; llvm-openmp's `zig_*_3`) in pixi.toml and the recipe, `pixi lock` against universe only; nothing else may move** | implementer default, 2026-12-13 |

## Findings

| id | tag | finding |
|---|---|---|
| RF-F1 | V | Dev lock (b74f803 + the three pins, against delta's channel) moved 48 url lines: exactly the 24 files, 0 other changes. |
| RF-F2 | V | With it, CI's toolchain job and build-r leg pass on linux-64 (omega), osx-arm64 and osx-64 (omicron, osx-64 under Rosetta), win-64 (delta's VM) and win-arm64 (omicron's VM): toolchain-test, package-toolchain, verify-toolchain (unix), toolchain (Windows), rzig-test, build, verify-tree, smoke, pkg-parity (cli, digest, quadprog, Rcpp, unix minqa identical on both paths; the fortran, fclink and fmod SHLIB pairs load on both). |
| RF-F3 | V | macOS libomp.dylib (osx-arm64 and osx-64): LC_BUILD_VERSION minos 11.0 sdk 11.0, LC_RPATH `@loader_path/../lib`, id `@rpath/libomp.dylib`, a fixed UUID, libSystem.B.dylib its only dylib. |
| RF-F4 | V | This branch's lock (against universe, no mirror) moves the same 48 url lines, 0 others; the 24 records' sha256 equal the tested dev lock's. `rz-push.sh check pixi.lock`: 287 universe files, 0 not published. |
| RF-F5 | V | flang-zig 3 depends on `lld-zig ==23.1.5 *_2`, flang-rt-zig 3 on `llvm-openmp ==23.1.5 zig_*`; flang-pixi's test.yml against universe (run 49112850396) green on six runners. |
| RF-F6 | I | Not tested here: linux-aarch64 (no host leg); hosted CI covers it. Whether the win-64 CRT change also reached win-arm64 was not checked (only that win-arm64 works). |
| RF-F7 | I | The recipe's build number stays 17; the next publish needs its own number, or `--skip-existing` keeps the build-17 files (memory of the gfortran case). Decided at release. |
