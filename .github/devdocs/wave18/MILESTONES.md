# Three milestones: building R, its run time, the package toolchain

Wave 18 splits the tool work in three milestones and one shared lane
(W18-MS, W18-MS-D3). Each milestone has its own user, its own promise
and its own acceptance test. They move together through the shared
lane, so one tool is built once.

| | milestone | serves | promise | acceptance |
|---|---|---|---|---|
| A | tools that build R | the maintainer | the same bytes from any build host, with no host tool but a launcher, `/bin/sh` and the libc | payload equal file by file to the previous build path; `.conda` identity |
| B | R's run-time dependencies | every R session | the same behaviour everywhere, with a short, written list of host files | the run-time manifest (`zigbuild/tools/runtime-expect/`) and the probe |
| C | the package toolchain | whoever installs a package | packages build and install with r-zig's toolchain only, reproducibly | compat tables, package parity, package identity |
| S | shared lane | A, B and C | one copy of each measurement tool and table | its own goals below |

r-zig's R reports `.Platform$pkgType` "source" on every platform, so
`install.packages()` compiles on all six: C is the main user path.

## Shared and separate

Shared (lane S), one copy each:
- the census tool and the allowed-host table, per phase and OS
  (`zigbuild/tools/census.zig`, `census-hosts.tsv`, `census-posix.txt`);
- the definition of "identical" and the tree-hash tool;
- the ELF, Mach-O and PE needed-library reader
  (`zigbuild/tools/runtime_manifest.zig`);
- the clean build environment (TZ, LC_ALL, HOME, TMPDIR, umask,
  SOURCE_DATE_EPOCH, no user Makevars);
- the environment variable list, with two emitters (session, R CMD);
- the kit table (tool, source, OS, scope);
- the floors and the zig pin;
- the patcher and the archive library;
- channel parity: what may differ between conda, the standalone
  archive and the wheel.

Separate, per milestone: acceptance tests and compatibility bars; the
allowed host list per phase (building R, running R and building a
package are three lists in one table); the release of changes: a change
to what a unix session or configure script finds ships apart from A's
entry change.

## Known asymmetry

A can reach "no host tool but a launcher, `/bin/sh` and the libc". C
cannot reach "only r-zig's toolchain" on unix while configure scripts
run the host's `/bin/sh`, sed, awk and grep. Windows already carries
its own base (busybox). For waves 18 and 19, `/bin/sh` and a generated,
checked POSIX list (`census-posix.txt`) are the allowed host tools on
unix (W18-MS-D1); goal G31 reopens that decision.

## Items no milestone owns alone

| item | where it sits |
|---|---|
| the recommended packages | built with C's toolchain during A's build, shipped as B's content |
| compiling from a plain session (`Rcpp::sourceCpp`, `cpp11::cpp_source`, `inline`, `TMB::compile`, Stan, `rextendr::rust_source`) | C's toolchain in B's session; goal G11 |
| run-time data of statically linked libraries (`share/proj`, `share/gdal`) | copied at build time (C), needed at run time (B); goal G27 |
| binary packages and cross-built binaries | consume B's closure rule and C's identity bar; goal G34 |
| on-demand zig-* libraries | B's layout, C's pkg-config miss, libs-zig-pixi's list; goal G36 |
| front ends that start or embed R (rpy2, IDEs, Jupyter) | they bring their own PATH and environment; B's session table and C's PATH scope both apply |
| rebuilding an old release | the lock, the source mirror and the pinned zig must still give the same bytes; goal G29 |
| pins shared with the sister projects (zig 0.17.*, floors, flang builds) | CONTRACT.md section 4 |

## Goals

Each goal has one pass line. Order is execution order inside a wave.
`->` = depends on. Wave 18 goals marked **gate** block build 18
(W18-MS-D4); the others are measurements recorded either way.

### Wave 18

| id | ms | goal | pass when | state |
|---|---|---|---|---|
| G1 | S | One census tool in Zig, one allowed-host table (phase x OS) | the tool traces `execve` and `openat` on linux; it has run on R's build, the recommended build, B's probe, and stress + core-500 + the 50 Bioconductor packages, on the build host and in a slim container; the table has zero unclassified rows; report-only | done |
| G2 | A | The launcher facts | a stub one-line recipe builds on win-64 with no m2-* package and on linux-64 and osx-arm64 with no conda-forge bash; the record names the interpreter path on each, and whether zig loses the SDK with `/usr/bin` off PATH | done |
| G3 | B | `runtime_manifest.zig` | RUNTIME.json exists for six platforms (slim, standalone) and for conda and wheel on linux-64, osx-arm64, win-64, taken from the current build.sh path; every needed library is in the per-OS expect file; verify-tree.sh's closure block is deleted in the same change; manifests equal for both zigs on linux-64 and osx-arm64 | done |
| G4 | B | Code-page aliases (patch 0026), then the patch series is frozen | every `CPnnn` name build 17 accepted converts, or is listed in the release notes; lands before G5's baseline | done; UTF-7 tail recorded (W18-U7) |
| G5 | A | `zig build conda` (decided), **gate** | on six subdirs and both zigs: payload equal file by file to a build.sh-path build of the same tree and epoch (Matrix the one named exception if G2 shows another make), RUNTIME.json equal; the recipe build list holds no m2-*, bash, coreutils, sed, grep, gawk, tar, zip; build.sh is deleted in the next commit. -> G2, G3, G4 | linux-64, osx-arm64, win-64 equal; others at full-ci |
| G6 | C | Long paths in make, busybox and zip (decided), **gate** | a package installs and zips under a path longer than 260 characters on win-64 with LongPathsEnabled 0 and 1, and once on win-arm64; zip's bytes for short paths equal the unpatched zip's | done |
| G7 | C | rzig `patch` on unix (decided), **gate** | rzig's size and start time are recorded first; a fixture set (CRLF patch and target, create and delete through `/dev/null`, `-p` forms, `.orig`/`.rej`, several files from stdin, exit status 1 and 2) gives GNU patch's result; a test shows R's own series cannot enable offset or fuzz; visible as decision W18-MS-D2 says | done |
| G8 | B | One R on Windows finished, **gate** | full variant, conda build on G5's entry, verify-bundle and the wheel step pass on win-64; smoke rc 0 on a native win-arm64 run. -> G5 | done |
| G9 | S | Identity bar R1 measured | `.conda` sha256 equal on linux-64, osx-arm64, win-64 across two paths, two wall-clock times and two CPU counts (**gate**, per decision W18-MS-D4); the other three subdirs built twice in one job at two work dirs, residue listed; standalone archive and wheel compared on linux-64; non-foreign stress package trees compared under the clean-environment table with `Built:` and SOURCE_DATE_EPOCH behaviour stated | gate part done (7 of 7 equal on three subdirs); others at full-ci |
| G10 | S | Three-architecture record | a 3 x 3 table (linux-aarch64, osx-64, win-arm64 by A, B, C) where each cell names a run: two-path build, manifest, stress groups g1-g3; no empty cell | from full-ci and the stress dispatch |
| G11 | C | Run-time compilation probe | `Rcpp::sourceCpp`, `cpp11::cpp_source`, `inline::cfunction`, `TMB::compile`, one Stan model and `rextendr::rust_source` run from a plain R session on linux-64, osx-arm64, win-64; each compiles and loads, or has a recorded cause; report-only | 15 of 18 ok; rzig fix for TMB on win-64; rextendr on win-64 needs Rtools |

Not in wave 18: anything that changes what a unix session or a unix
configure script finds (pkgconf, archive applets, plan after
configure), and every new R patch except G4.

### Wave 19

| id | ms | goal | pass when |
|---|---|---|---|
| G12 | C | pkg-config on unix | in a slim container with no host pkg-config, r-zig's five `<name>-config` shims exit 0; core-500 before and after in a conda env holding common conda-forge libraries: no row goes from ok to not ok; behaviour in a plain session is as decision W18-MS-D2 says; both zigs; libs confirms `pkgconf --libs` (no `--static`) links on six |
| G13 | A | Dev env port (decided) | no `.sh` file left in scripts/, zigbuild/, recipe/, stress/, compat/ (38 today) except a declared list; pixi.toml holds no m2-* and no unix shell package; the upstream zig fetch is a Zig step with a sha256 pin |
| G14 | S | Environment table | etc/Renviron, etc/Rcmd_environ and Rprofile.windows are generated from one list with two emitters; the user-facing list is generated from it; a test fails on any `R_ZIG_*` user variable not in the ENV-1 list |
| G15 | S | Kit table | one file (tool, source, OS, scope) is read by the toolchain build, the recipe file lists, `recipe/test-build-tools.R`, the allowed-host table and the README; the test has no per-OS list |
| G16 | S | Hermetic gates | CI on linux fails on any `execve` or `openat` outside the table, in all three phases; macOS and Windows fail on a planted decoy in `/usr/local`, `/opt/homebrew`, `C:\rtools*` and on a compile line naming a path outside the allowed roots. -> G1, G13 |
| G17 | A | No sh in R's own build graph | the linux trace of R's build up to the start of the recommended packages shows zero `/bin/sh`; the shipped `bin/R` is byte-equal to before |
| G18 | A | macOS R without the SDK's libc | with vendored `.tbd` stubs, R's tree is identical on two osx-arm64 machines with different SDK versions; config captures redone and diffed; no stress macOS row regresses |
| G19 | A | linux without patchelf | the recipe has no patchelf; the ELF tripwire and `runtime_manifest --check` pass on the 7 packages for linux-64 and linux-aarch64 |
| G20 | S | Identity bar R2 | `.conda`, standalone archive and wheel are identical from two hosts: linux-64 with different glibc, osx-arm64 omicron against a hosted runner, win-64 delta VM against a hosted runner; the report records glibc, OS build and SDK. -> G18, G19 |
| G21 | B | Run-time host programs and probe | the linux trace of the probe plus the examples of base, utils, parallel, tools, grDevices shows no program but `/bin/sh`; the User-Agent is byte-equal to upstream R's on the same host; `detectCores()` equals the OS count; the probe is delivered as named sections with one hash each, and bitmap equality is measured on aarch64 and macOS before it is promised |
| G22 | B | Channel parity and the CRAN-difference table | manifest and probe sections are equal across conda, standalone and wheel per platform except rows in a written table; the symbol font resolves the same in conda and in the zip on Windows; one table lists every accepted difference from CRAN R with its decision |
| G23 | C | Plan after configure, on a proven list | the count of assignment-only generated Makevars is taken first and sets the make-free target; for every listed package pkg-parity is equal (compiler lines, exports, files in `src/`, installed tree); the make-free share is reported for linux, macOS and Windows legs |
| G24 | C | Package identity | two installs with source path, library path, env path, CPU count, TZ, locale and umask varied and SOURCE_DATE_EPOCH pinned are byte-identical for all non-foreign compiled stress rows on linux-64 and win-64 (macOS `-g` links excepted, recorded); the same for `R CMD INSTALL --build` files and `R CMD build` tarballs |
| G25 | C | Compat coverage | tables with causes exist in compat/results for osx-arm64 core-500, linux core-500 in the slim container, win-arm64 core-500, linux-aarch64 core-500, and the 50 Bioconductor packages as their own rows; no row ok in the 2026-12-04 or 2026-12-06 tables becomes not ok |
| G26 | C | Foreign toolchains | gifski, tok, the cgo fixture, nloptr, s2 and RcppParallel build with the network denied, from vendored sources, and pass G24's compare on linux, macOS, Windows |
| G27 | C | Package run-time data | sf and terra, installed and then moved to another path on each OS, load and transform a coordinate (their copied `share/proj` is found) |
| G28 | C | Read-only and offline install | with R's tree read-only and no network, stress group g1 installs on linux-64, osx-arm64, win-64; the record says where the compiler cache was written |
| G29 | S | Rebuild of a release | build 18 rebuilt from its tag, its lock and the source mirror, with the network limited to the mirror, gives the published `.conda` sha256 on linux-64 |
| G30 | A/C | One archive library | A's release archiver uses it; C's tar, gzip, unzip applets are added only if G1's slim-container run shows failures; then Windows moves to them after a parity run with `\`, `/`, drive and `/c/` paths |

### Later

| id | ms | goal | pass when |
|---|---|---|---|
| G31 | C | Two-host package identity | G24's compare across two linux distributions and across delta VM and a hosted Windows runner; macOS report-only with the SDK version recorded; the result reopens decision W18-MS-D1 |
| G32 | A | Matrix without make | R's own build starts no make on any OS; make is still shipped |
| G33 | A | macOS with no host program | the signer and the install-name rewriter are Zig (core's v0.4.0 line); the macOS build trace has no `codesign` and no `install_name_tool` |
| G34 | A/C | Cross builds (R3) | a linux-aarch64 R built on linux-64 equals the native one; a cross-built binary package equals the native one |
| G35 | B | `full` on zig-* and one OpenMP runtime per process on macOS wheels | the full variant's manifest names no conda-forge shared library but Tcl/Tk; a macOS wheel session with an OpenMP package loads one libomp |
| G36 | C | On-demand zig-* libraries | in an env without the library, `install.packages("xml2")` on six platforms fetches a pinned zig-* archive by sha256 and builds |
