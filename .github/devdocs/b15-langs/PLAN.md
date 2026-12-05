# b15-langs: R's zig as the linker and C compiler of cargo and cgo builds

A design study with prototypes, before any lane changes (the user,
2026-11-30, "User direction" in b15/DECISIONS.md: H, the Rust/Go stress
rows, is replaced by this study; U-S1, U-S2 and U-S4 stand until the
menu below is answered). The user answered the menu the same day (all
recommended); "Implementation (build 15)" at the end says what series
062 to 073 did and what the rounds on kappa, omicron and delta found.

Base: build15 a1609ac (detached worktree `wt/b15-langs`). The R under
test is the published build 14 (`r-zig-slim ==4.6.2 *_14`,
`r-zig-toolchain ==4.6.2 *_14`, universe before conda-forge), with a
prototype rzig swapped in where a row says so.

Tags: V verified (run or read, with the log and line), I inferred, A
assumption. `L/` is the lane scratch on gamma,
`/data/gamma/luciorq/workspaces/temp/r-zig-pixi/b15/langs/`.

## The question

Can every native link and every C/C++ compile inside a package's cargo
or go build go through R's own zig (rzig), on all six platforms, with
both zigs, and with no new shell shim? And which way should r-zig do it?

Rust options: (a) rzig as cargo's linker and cc-rs's compiler, set by
R's Renviron (unix) and Rcmd_environ (Windows), with an opt-out; (b) a
`cargo` shim that runs `cargo zigbuild`; (c) nothing new (today).
Windows: (i) link the triple the package asks for through rzig; (ii)
force `*-pc-windows-gnullvm`; (iii) gifski's prebuilt library only.
Go: (1) a GOENV file in R_HOME/etc; (2) CC/CXX for go only, in the
package recipe; (3) nothing.

## Sources

| agent | record |
|---|---|
| survey-rust | `L/survey-rust/SURVEY.md` (SR-1 to SR-56) |
| survey-go | `L/survey-go/SURVEY.md` |
| rzig-proto | `L/rzig-proto/DESIGN.md` (D1-D16), `L/rzig-proto/SWAP.md`, `L/rzig-proto/rzig-proto.patch` |
| rust-linux | `L/rust-linux/evidence/results-tables.txt`, cells under `L/rust-linux/evidence/evidence-pack/` |
| rust-macos | `L/rust-macos/runs/tables.txt` |
| rust-windows | `L/rust-windows/ev/results-table.md`, `L/rust-windows/logs/` |
| go-unix | `L/go-unix/evidence/compact.md` |
| go-windows | `L/go-windows/logs/g06-spec-table.md` |
| critic | `L/critic/checks/c1-checks.log` (checks C1-C20) |
| gapfill | `L/gapfill/gapfill-proto.patch`, `L/gapfill/logs/`, `L/gapfill/ev/` |

The critic's written verdict (`L/critic/CRITIC.md`) and the gapfill's
`L/gapfill/REPORT.md` were not on disk when this record was written
(2026-11-30, 15:45). This record uses the critic's checks C1-C20 as
its downgrades (each finding below names the check that limits it), and
the gapfill's own logs and evidence. rzig-proto's record is DESIGN.md
(no REPORT.md).

Versions: rustc 1.100.0 (0ef1bc386 2026-11-09) and cargo 1.100.0
(3acc79c0c 2026-11-05), from conda-forge (`rust 1.100.0`) and from
rustup; go1.27.4 (upstream archives; conda-forge `go 1.27.4`
`nocgo_*`/`cgo_*` builds, `go-cgo`, `go-nocgo`); zig 0.17.1 twice
(conda-forge `zig 0.17.1`, PyPI `ziglang 0.17.1`); cargo-zigbuild 0.24.1;
pixi 0.84.2 and 0.85.0; r-zig-slim 4.6.2 `_14` (linux-64 h3e03716_14,
win-64 hb04b5bb_14, win-arm64 he73fba8_14).

Hosts: delta (linux-64, and linux-aarch64 in docker under qemu), omicron
(osx-arm64, and osx-64 under Rosetta), kappa (win-64). No win-arm64
host exists: win-arm64 is static checks and cross builds only.

## What was prototyped

1. **rzig-proto** (option a, all six platforms). The worktree diff of
   `wt/b15-langs` is exactly `L/rzig-proto/rzig-proto.patch` (V: same
   hunks: 279 lines added and 21 removed in `build.zig`, `compiler.zig`,
   `windows.zig`, `ar.zig`, `main.zig` and `fortran.zig`, plus the new
   `zigbuild/tools/rzig/rust.zig`, 535 lines with tests;
   `L/rzig-proto/rzig-proto.diffstat.txt`). It carries the stress
   lane's rzig hunks (`rust.zig`'s first form, `windows.zig`'s
   `-lunwind`, `ar.zig`'s dash words) so a swapped binary has every
   Rust and Go fix of build 15; `L/rzig-proto/rzig-proto-on-stress.patch`
   is this lane's part alone.
   - `rust.zig`: drops cc-rs's `--target=<LLVM triple>` of R's
     platform and stops on another platform; drops macOS `-arch` of R's
     arch and stops on another; on Windows drops `-lmsvcrt`,
     `-l:libpthread.a`, `-nolibc`, `-Wl,--disable-auto-image-base`, maps
     `-lgcc_eh`/`-lgcc_s`/`--unwindlib=libunwind` to one `-lunwind`,
     passes rustc's `list.def` as an input; drops `-Wl,-O<n>` and the
     linux-aarch64 Cortex-A53 word; reads rustc's `linker-arguments`
     response file with rustc's quoting (DESIGN D2-D9).
   - `build.zig` `rustEnv`: per Rust host triple of R's platform,
     `CARGO_TARGET_<T>_LINKER=${R_ZIG_CARGO_LINKER-${R_ZIG_CC}}` and
     `CC_/CXX_/AR_<t>` with `R_ZIG_CARGO_CC/CXX/AR` opt-outs, and
     `MACOSX_DEPLOYMENT_TARGET=13.0` on macOS; unix into etc/Renviron,
     Windows into etc/Rcmd_environ (DESIGN D10). Triples: linux
     `<arch>-unknown-linux-gnu`, macOS `<arch>-apple-darwin`, win-64
     `x86_64-pc-windows-gnu` and `-gnullvm`, win-arm64
     `aarch64-pc-windows-gnullvm`; never `*-msvc`.
   - Unit tests 263/263 with each zig (`L/rzig-proto/logs/01-unit.log:7,17`).
2. **gapfill** (on top of rzig-proto, in scratch only, not in the
   worktree): `L/gapfill/gapfill-proto.patch`. Windows `-Wl,-Bdynamic`
   to `-Wl,-search_paths_first`; `-lstdc++` to `-lc++`;
   `-lapi-ms-win-core-synch-l1-2-0` on every DLL link; no trace for
   `dlltool` (rustc reads any dlltool stderr as a failure); rzig answers
   `--print-prog-name=ar|ranlib` with its own archiver (Go); a trace line
   when rustc's response file is used. Unit tests 266/266 with each zig
   (`L/gapfill/logs/d01-build.log:4`, `d10-unit-up.log:2`). Measured
   with two R-side additions on Windows: `etc/x64/Makevars.site` with
   `CARGO_LINKER = $(R_HOME)/bin/toolchain/gcc.exe`, and rzig copied as
   `bin/toolchain/usr/bin/dlltool.exe` (`L/gapfill/kstage/k03-swap.bat:1-5`).
3. **Option (b)**: a `cargo` shim per platform (Zig, no shell) that runs
   `cargo zigbuild`, built for measurement only
   (`L/rzig-proto/cargo-zigbuild/CARGO-ZIGBUILD.md`,
   `L/rzig-proto/logs/07-shim.log`). Nothing of it is in the worktree.
4. **Go**: GOENV files, recipe variants and the stress lane's U-S4 row,
   run as packages (`L/go-unix/pkgs/`, `L/go-windows/scripts/`).

Test rows: gifski 1.32.0-2, tok 0.2.3, string2path 0.3.1 (CRAN Archive),
a rextendr 0.5.0 template package (rxtpl/rxt) and a savvy 0.11.0 template
package (svtpl/svt); for Go the U-S4 local `cgo` row, a c-archive row
with C++ (`cgoar`) and a c-shared row (`cgoso`).

## Measurements

Cell names: option (a, b0 shim without target, bT shim with target, c
today), Rust (cf conda-forge, ru/gnu/gnullvm rustup host), zig (zcf/cf
conda-forge, zup/up/aup upstream).

### Rust, linux

linux-64 on delta (no host compiler), strace census of every exec
(`L/rust-linux/evidence/results-tables.txt`; critic C1 recounted it).

| row | a (cf, ru; both zigs) | c (cf) | c (ru) | b0 (cf) | bT (cf, ru) |
|---|---|---|---|---|---|
| gifski | ok, 5/5 rustc links by rzig | ok, conda gcc links | FAIL `cc` not found | ok, conda gcc links | FAIL `cc` not found |
| tok | ok, 26/26 links, 49 cc-rs compiles by rzig | FAIL cc-rs finds no `cc` | FAIL | FAIL | FAIL |
| rextendr template | ok, 8/8 | ok, conda gcc | FAIL | ok, conda gcc | FAIL |
| savvy template | ok, 5/5, 2 cc-rs | FAIL `unable to parse target query 'x86_64-unknown-linux-gnu'` | FAIL | FAIL (same) | FAIL |
| string2path (TAR=/usr/bin/tar) | ok, 9/9, 2 cc-rs | FAIL (target query) | FAIL | FAIL (target query) | FAIL |
| string2path (R's TAR) | FAIL `internal: not found` | FAIL | FAIL | FAIL | FAIL |

Every passing row: no libgcc_s/libgcc NEEDED, GLIBC at most 2.17,
loads and passes its smoke (`results-tables.txt:3-34,78-92`). With a host
gcc (docker ubuntu:24.04): option c with rustup links with the host
`cc`, and tok's cc-rs objects say `GCC: (Ubuntu 13.3.0...)`; savvy and
string2path still fail; option a is unchanged (`:94-116`).

linux-aarch64 (docker, debian:12): option a ok for all five rows with
conda-forge rust and conda-forge zig; rextendr/savvy templates with
upstream zig and with rustup too. Option c fails savvy, string2path and
tok as on linux-64 (`:118-137`). No strace here (see F2).

### Rust, macOS

omicron, arm64 and x86_64 under Rosetta (`L/rust-macos/runs/tables.txt`).

| row | a (cf, ru; aup) | c and b (cf, ru) | bt |
|---|---|---|---|
| gifski | ok; 5/5 links by rzig; host tools minos 13.0 | ok; Apple ld links (host tools 11.0 arm64, 10.12 x86_64) | FAIL |
| tok | ok; 26/26 links, 49 cc-rs compiles, 5 archives by rzig; cc-rs objects minos 13.0 | ok; Apple cc compiles 49 (objects minos 26.4) | FAIL |
| rextendr template | ok; 8/8 | ok; Apple ld | - |
| savvy template | ok; 5/5, 2 cc-rs | FAIL (cc-rs's `--target` through R's CC) | FAIL |
| string2path (TAR=/usr/bin/tar) | ok; 9/9, 2 cc-rs | FAIL | - |

The package dylib is minos 13.0 in every passing cell (zig links it);
no libgcc_s, libunwind or libc++ (`tables.txt:2-89`; critic C5).
Override cases are F7.

### Rust, Windows x64 (kappa)

| configuration | rows | result | evidence |
|---|---|---|---|
| conda-forge rust (MSVC host), proto or build 14 | all five | FAIL: build scripts need `link.exe`; no gnullvm std | `L/rust-windows/ev/results-table.md:3-8,47-51` |
| build 14, rustup gnu host | all five | FAIL: `_Unwind_Resume`, the Rtools linker name, cc-rs | `results-table.md:52-57` |
| (iii) gifski prebuilt, FORCE_STATIC_GIFSKI=1 | gifski | build 14 FAIL `_Unwind_Resume`; proto ok, UCRT | `results-table.md:34,58` |
| (i) rzig-proto alone, rustup gnu/gnullvm | rextendr template | ok, panic caught, UCRT only | `results-table.md:9,15-17` |
| (i) rzig-proto alone | savvy, string2path, tok, gifski-gnu | FAIL: Rtools linker name; `WakeByAddressSingle`; `dlltool.exe` not found or trace on its stderr; `-lstdc++`; `-Wl,-Bdynamic` with winapi's lib*.a | `results-table.md:10-14,18-23,27,30-31` |
| (i) gapfill rzig + Rcmd_environ lines + shipped Makevars.site + dlltool.exe | rextendr, savvy, string2path, tok, gifski-gnu x rustup gnu and gnullvm hosts x both zigs | **20/20 ok**, smoke ok, UCRT only | `L/gapfill/logs/k04-rust.log:1-20` |
| (ii) gnullvm by editing the Makevars | string2path, savvy, tok `-gnullvm` variants | ok (only after the edit) | `results-table.md:24,26,33` |
| (b) cargo-zigbuild | five | not run in 5 cells ("no such command"); others FAIL `_Unwind_Resume` | `results-table.md:35-46`; critic C11 |

gifski-gnu is gifski with its rule edited to x86_64-pc-windows-gnu; the
CRAN gifski asks for gnullvm on r-zig (F20).

### Rust, Windows arm64 (no host: cross builds and static checks)

| check | result | evidence |
|---|---|---|
| Makeconf of r-zig `_14` win-arm64 | `WIN = 64`, `R_ARCH = /x64`, `IMPDIR = bin/x64`, `USE_LLVM =` empty, `COMPILED_BY = clang-22.1.8` | critic C13; survey SR-46 |
| arm64 rzig `gcc.exe -dumpmachine` (under binfmt) | `aarch64-unknown-windows-gnu` | `L/rust-windows/logs/d02-a64prep.log` |
| aarch64-pc-windows-gnullvm staticlibs (rustup std), linked by arm64 rzig-proto, both zigs | rextendr template links; gifski, savvy, string2path and tok (forced to aarch64) link once `-lsynchronization` is added | `L/rust-windows/logs/d03-a64-cf.log`, `d03-a64-up.log` |
| imports of the arm64 DLLs | ARM64; UCRT api sets, KERNEL32, ntdll, api-ms-win-core-synch; no msvcrt | same logs, "DLL imports" |
| what tok and string2path ask for on ARM64 | x86_64-pc-windows-gnu (WIN=64; hard-coded) | survey SR-49; `d03-a64-cf.log:72` |

### Go

| platform | (2) recipe CC/CXX/AR (U-S4 form) | (1) GOENV file, as specified | (1) + rzig answers `--print-prog-name=ar` | (3) nothing |
|---|---|---|---|---|
| linux-64 | ok (3 rows, 3 go flavours) | ok (host `/usr/bin/ar`) | ok | cgo off, or conda compilers |
| linux-aarch64 (docker, no ar) | ok | FAIL `running ar failed` | ok | cgo off |
| osx-arm64, osx-64 | ok with the ar.zig fix; build 14 FAIL | ok with Xcode's ar; FAIL without CLT | ok without CLT | Apple clang (minos 26.0) or cgo off |
| win-64 | ok (both zigs) | FAIL `running ar failed` | ok (both zigs) | cgo off, or conda's gcc not found |
| win-arm64 | cross only: c-archive, DLL, c-shared with raw zig `-target aarch64-windows-gnu` | - | - | - |

Evidence: `L/go-unix/evidence/compact.md:2-74`;
`L/go-windows/logs/g06-spec-table.md:2-48`; `L/gapfill/logs/d08-a64.log`,
`L/gapfill/ev/omicron/out/om-arm64/`, `om-x64/` (install.rc 0),
`L/gapfill/logs/k05-gopost.log`; `L/go-windows/logs/g04-arm64.txt`.

## Findings

### Rust on linux and macOS

- **F1 (V)** Option a puts every rustc link and every cc-rs compile of
  the five rows through rzig on linux-64: 5, 8, 5, 26 and 9 rustc links
  by rzig, 0 by any host tool, with conda-forge rust (its activation
  sets `CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x86_64-conda-linux-gnu-cc`;
  R's line replaced it) and with rustup, both zigs. Evidence:
  `results-tables.txt:3-34,82-85`; critic C1 (strace column);
  `evidence-pack/linux-64/a-cf-zcf-tok/env.txt:12`.
- **F2 (I)** On linux-aarch64 every option-a row installs and passes
  its smoke, and cargo's `-C linker=` names zig-cc. There is no strace
  census there, and the trace through cargo is capped (F14), so "every
  link by rzig" rests on the `-C linker` word (`results-tables.txt:118-133`).
- **F3 (V)** Option a on macOS, both arches: rzig did every cargo link,
  every cc-rs compile and archive; host tools, cc-rs objects and the
  package dylib are all minos 13.0; both zigs on both arches.
  Evidence: `tables.txt:2-89`.
- **F4 (V)** Today (build 14, option c) Apple's ld links cargo's host
  tools on macOS (minos 11.0 arm64, 10.12 x86_64) and Apple cc compiles
  cc-rs code (minos 26.4) that ends inside a 13.0 dylib; on linux
  conda's gcc or a host gcc links, and with no host compiler rustup
  rows fail. Savvy-style packages (`CC="$(CC)"` exported to cargo) and
  string2path fail on every OS: cc-rs adds `--target=<LLVM triple>`,
  which build 14's rzig passes to zig. Evidence: `tables.txt:14,42,50`;
  `results-tables.txt:54-76,94-110`; critic C5. Limit (critic C20):
  options b and c ran on the build-14 env, not on the stress lane's
  U-S2 b; U-S2 b's own evidence is the stress lane's (b15-stress D1,
  F1-F4).
- **F5 (V)** Option b adds nothing. Without `--target` cargo-zigbuild
  sets nothing (b0 equals c). With `--target` equal to the host (bT) it
  turns on `target-applies-to-host=false`, so build scripts link with
  the default `cc` ("linker `cc` not found"), and the archive moves to
  `target/<triple>/`, which no unix template reads. It never overrides
  an existing `CARGO_TARGET_*_LINKER`, and it calls zig, not rzig.
  Evidence: `results-tables.txt:36-53`; `tables.txt:10,17,43`; survey
  SR-1, SR-2, SR-5, SR-36.
- **F6 (V)** `MACOSX_DEPLOYMENT_TARGET=13.0` plus rzig's own
  `-target <arch>-native.13.0` give minos 13.0 on everything rzig
  touches; nothing else reaches 13.0 under option c (F3, F4).
- **F7 (V)** Who wins over R's lines (option a, linux-64 and macOS):
  a linker in `.cargo/config.toml` or under the package's own
  `CARGO_HOME` loses to R's variable; a package that exports
  `CARGO_HOME` still links with rzig; a make variable the recipe exports
  (savvy's and string2path's `CARGO_LINKER` pattern) wins, but
  `CARGO_LINKER = $(R_HOME)/bin/toolchain/zig-cc` in a site or user
  Makevars wins over it; a make-level `export` wins, and a site Makevars
  export wins over it; a literal export in the recipe and
  `RUSTFLAGS = -C linker=cc` win, and nothing in R's make files can
  change them. Evidence: `results-tables.txt:16-34` (rxvar, rxvar-site,
  rxvar-user, rxcfg, rxrf, svlit, svlit-site); `tables.txt:90-134`
  (ovmkvar, ovmkvar-site, ovmkvar-user, ovmkexp-site, ovlit, ovlit-site,
  ovrf, ovcfg, ovhome).
- **F8 (V)** The opt-outs work one tool at a time:
  `R_ZIG_CARGO_LINKER=<tool>` gives cargo that linker while cc-rs stays
  on rzig; `R_ZIG_CARGO_CC/CXX` give cc-rs that compiler while cargo
  links with rzig. An empty value cannot unset a variable: bin/Rcmd's
  sh exports it empty. Evidence: `results-tables.txt:8`;
  `tables.txt:94-97`; `L/rzig-proto/logs/04-props.log:41,57-59,65`.
- **F9 (V)** Only the `CC_<triple_with_underscores>` spelling reaches
  cargo under R CMD INSTALL: GNU make 4.4.1 does not pass names with
  `-` to recipes, and bin/Rcmd's sh runs such a Renviron line as a
  command. Evidence: `L/rzig-proto/logs/04-props.log:13-20,71`.
- **F10 (V)** No package `.so` in any option has a libgcc_s or libgcc
  NEEDED. But it has 12-14 undefined `_Unwind_*` symbols, `BIND_NOW`,
  and no NEEDED that provides them: they bind at load to the libgcc_s
  that libR.so loads (b15-stress F6). Evidence: critic C4.
- **F11 (V)** Panics: the rextendr template's panic comes back as an R
  error on linux-64 and Windows (gnu and gnullvm hosts); tok's error
  path, a panic (b15-stress F7), comes back as an R error on macOS both
  arches. A panic in a `panic=abort` crate (savvy template) ends the R
  process on Windows (status 1033). The macOS rextendr smoke had no
  panic call (critic C6, C10). Evidence:
  `L/rust-windows/ev/kappa/runs/a-gl-rxtpl/smoke.log`,
  `a-gnu-sync-svtpl/panic.log:1`.
- **F12 (V)** Every package whose Makevars runs `$(TAR)` fails on r-zig
  unix: Renviron's `TAR=${TAR-'internal'}` (build.zig, finalRenviron)
  reaches make, and the recipe runs `internal --extract ...`
  ("internal: not found"). The cran-scan has 11 such lines in 6 CRAN
  packages (sezgi, clarabel, WebGestaltR, rsamplr, gglinedensity,
  prqlr), all Rust vendor tarballs; string2path too. A Makeconf line
  `ifeq ($(TAR),internal)` / `TAR = tar` / `endif` fixes string2path and
  rsamplr and keeps R's own `untar()`; `TAR=${TAR-'tar'}` in Renviron
  breaks `untar()` where no tar exists. Evidence: critic C19,
  `L/critic/checks/tar-users.txt`; `L/gapfill/logs/d07-tar.log`,
  `d09-s2p.log`.
- **F13 (V)** rzig's archive cache copies each `.rlib` of a build-script
  or proc-macro link into `${XDG_CACHE_HOME:-$HOME/.cache}/r-zig`: tok
  55 MB in 36 files on a cold build, 82 MB after a second; gifski 42 MB,
  then 61 MB. Evidence: `L/gapfill/logs/d06-cache.log` (DESIGN D15).
- **F14 (V)** `RZIG_TRACE=1` through cargo shows rustc's links only for
  path crates: rustc 1.100 prints linker output through the
  `linker_messages` lint, which cargo caps for registry and vendored
  crates. Every real row's install log had 0 such lines while strace
  counted the links. rzig-proto D14 holds for path crates only.
  Evidence: critic C1, C2, C3.

### Rust on Windows

- **F15 (V)** conda-forge's Windows rustc is an MSVC host: no row builds
  on kappa, because build scripts need `link.exe` and MSVC libraries,
  and conda-forge has no gnullvm std. Its rustc links gnu target
  artifacts through rzig, but not its own host artifacts. Evidence:
  `results-table.md:3-8,47-51`; `L/rust-windows/logs/k03-crt.log`
  (t7, t8); `d05-ruststd.log`; survey SR-55.
- **F16 (V)** rustup's `x86_64-pc-windows-gnu` or `-gnullvm` host with
  the rzig-proto lines alone builds the rextendr template only. The
  rest stop on: the Rtools linker name exported by savvy and
  string2path; `WakeByAddressSingle` (std's `WaitOnAddress` set) without
  `-lsynchronization`; `dlltool.exe` not on PATH, then rzig's trace on
  dlltool's stderr (with `RZIG_TRACE` off it links); tok's `-lstdc++` (conda's libstdc++.dll.a against
  zig's libc++: duplicate and undefined `bad_array_new_length`); and
  `-Wl,-Bdynamic` with winapi's `lib*.a` import libraries (zig's
  `no_fallback`). Evidence: `results-table.md:9-33`, `:29-30` (trace on and off);
  `L/rust-windows/logs/k07-cxx.log`;
  `L/rust-windows/ev/kappa/runs/a-gnu-gifski-gnu/install.log:181`;
  `a-gnu-syncdll-string2path/install.log:60`.
- **F17 (V)** The gapfill rzig plus three R-side pieces (the Rcmd_environ
  Rust lines, `etc/x64/Makevars.site` with `CARGO_LINKER`, rzig as
  `bin/toolchain/usr/bin/dlltool.exe`) build all five rows with both
  rustup hosts and both zigs: 20 of 20 install, load and pass the smoke,
  with no `R_MAKEVARS_SITE` and no PATH change by the test. Evidence:
  `L/gapfill/logs/k04-rust.log:1-20`; `L/gapfill/kstage/k03-swap.bat`;
  `L/gapfill/logs/k03-swap.log` (marker).
- **F18 (V)** C runtime: every image rzig linked imports UCRT api sets
  and no `msvcrt.dll`, for gnu and gnullvm targets and hosts; rustup
  gnu's own default linker (rust-mingw's gcc) imports `msvcrt.dll`.
  Evidence: `k03-crt.log` (t1 against t2, t5, t6); critic C8, C9.
- **F19 (V)** Option iii needs rzig's `-lunwind` (stress ST3): build 14
  fails gifski's prebuilt link on `_Unwind_Resume`, the proto links it.
  Evidence: `results-table.md:34,58`.
- **F20 (V)** The CRAN gifski cannot build from source on r-zig win-64
  with any linker: its `rustarch.R` picks x86_64-pc-windows-gnullvm
  because `R_COMPILED_BY` says clang, and its `vendor.tar.xz` has no
  `windows_x86_64_gnullvm/lib/*.a` ("failed to calculate checksum").
  Evidence: critic C12; `results-table.md:13`.
- **F21 (V)** On r-zig win-64 (runtime, kappa) `R_COMPILED_BY` is
  `clang 22.1.8` and `R_ARCH` is `/x64`, so the rextendr template and
  gifski ask for x86_64-pc-windows-gnullvm, and savvy (`gcc.exe
  -dumpmachine` = `x86_64-unknown-windows-gnu`), tok (`WIN`) and
  string2path (hard-coded) ask for x86_64-pc-windows-gnu. R must link
  both. Evidence: critic C14; `runs/a-gl-rxtpl/info.txt`; survey SR-49.
- **F22 (V)** Forcing gnullvm from R's side is not possible: every
  Windows Makevars passes `--target` and reads
  `target/<triple>/release`, so `CARGO_BUILD_TARGET` does not apply.
  Edited Makevars build gnullvm fine (Measurements, Windows x64, row
  ii). Evidence: survey SR-36; `results-table.md:24,26,33`.
- **F23 (V)** Rcmd_environ reaches R CMD only: an R session (and so
  `rextendr::rust_source()`) does not see the Rust lines on Windows.
  Evidence: `L/rust-windows/logs/k09-session.log`.
- **F24 (V)** Naming `-lapi-ms-win-core-synch-l1-2-0` adds that import
  to a C-only DLL that does not use it. The gapfill's default therefore
  changes every package DLL's import list on Windows. Evidence:
  `L/rust-windows/logs/k05-syncimp.log`.
- **F25 (V)** rustc's `@linker-arguments` response file goes through
  rzig: a real long cdylib link used it and linked on kappa with both
  hosts and both zigs. Evidence: `L/gapfill/logs/k06-g7.log:3,22,41,60,77`.
- **F26 (V)** Rust std per triple: conda-forge has
  `rust-std-x86_64-pc-windows-gnu` but no gnullvm std for either arch;
  rustup 1.100.0 has std, rustc, cargo and rust-mingw for
  x86_64-pc-windows-gnu, x86_64-pc-windows-gnullvm and
  aarch64-pc-windows-gnullvm. There is no aarch64-pc-windows-gnu.
  Evidence: `L/rust-windows/logs/d05-ruststd.log`; survey SR-53, SR-54.

### Rust on Windows arm64

- **F27 (V static, A runtime)** r-zig `_14` win-arm64 says `WIN = 64`,
  `R_ARCH = /x64`, `IMPDIR = bin/x64`, `COMPILED_BY = clang-22.1.8`; its
  R.dll is ARM64 with `aarch64-w64-mingw32` and `ucrt` strings. So at run
  time `R.version$arch` is "aarch64" and packages install into
  `libs/x64` (A: no host ran R). Evidence: critic C13; survey SR-45 to
  SR-48.
- **F28 (V cross)** Linked by the arm64 rzig on delta (binfmt), both
  zigs: rustup's aarch64-pc-windows-gnullvm staticlibs of all five rows
  give ARM64 DLLs that import UCRT, KERNEL32, ntdll and
  api-ms-win-core-synch only, once `-lsynchronization` is present (the
  gapfill's default). Evidence: `d03-a64-cf.log`, `d03-a64-up.log`.
- **F29 (V/I)** tok (from `WIN`) and string2path (hard-coded) ask for
  x86_64-pc-windows-gnu on Windows ARM64, so their objects cannot join an
  ARM64 R DLL. These are package bugs; CRAN's aarch64 R (`WIN=`) breaks
  them too (I). Templates keyed on `R_ARCH` would pick x86_64 on r-zig
  (I). Evidence: survey SR-49; `d03-a64-cf.log:72`.

### Go

- **F30 (V)** Way 2 (the package recipe passes CC, CXX and AR to go, the
  U-S4 row's form) builds all three rows on linux-64, linux-aarch64,
  osx-arm64, osx-64 and win-64, with upstream go, conda-forge nocgo and
  go-cgo, both zigs. Every cgo compile and the package link go through
  rzig. macOS needs ar.zig's dash form (stress F20): build 14 fails
  there. Evidence: `compact.md:9-11,21-23,33-35,45-47,57-59,69-71`;
  `g06-spec-table.md:22-34,44-48`.
- **F31 (V)** Way 1 as specified (no `-extar`) needs a host `ar` for
  `-buildmode=c-archive`: Go asks `CC --print-prog-name=ar`, rzig did
  not answer, and Go ran a bare `ar` from PATH. It fails on
  linux-aarch64 docker, macOS without CLT and kappa. With the gapfill
  rzig, which answers with its own zig-ar, the same cells pass. Evidence:
  critic C16; `compact.md:15`; `g06-spec-table.md:18-19`;
  `L/gapfill/logs/d08-a64.log` (up-W1-cgoar install=0);
  `L/gapfill/ev/omicron/out/om-arm64/*-W1-cgoar-noclt/install.rc`;
  `L/gapfill/logs/k05-gopost.log` (gf-*-bare-w1s).
- **F32 (V)** Way 3 (nothing) is not R's toolchain: cgo is off with
  conda-forge nocgo go, and with upstream go when no host compiler
  exists ("build constraints exclude all Go files"); upstream go on
  macOS uses Apple clang (objects minos 26.0); go-cgo names conda's
  compilers. Evidence: `compact.md:12-14,24-26,36-38,60-62`;
  `g06-spec-table.md:35-43`.
- **F33 (V)** A GOENV file must be LF; the environment beats it; `go env
  -w` writes into R's file when it is writable; `R --vanilla` skips
  Renviron.site, so the line belongs in etc/Renviron; `GOFLAGS=-mod=vendor`
  in it breaks a module without `vendor/` ("inconsistent vendoring").
  On Windows only R CMD sees it. Evidence: survey-go 1.10;
  `L/go-unix/logs/delta/s5-goenv-w.log`, `s6-renviron-goenv.log`;
  `g06-spec-table.md:8,14`; `L/go-windows/logs/k17-reach.log`.
- **F34 (V)** Through rzig: macOS minos 13.0; linux NEEDED libc and
  libpthread only, and the c-archive rows load on glibc 2.17 (centos 7)
  and 2.28 (rocky 8); Windows imports KERNEL32 and UCRT only, and Go's
  runtime loads bcryptprimitives, powrprof and umpdc at init. Evidence:
  `compact.md`; `L/go-unix/logs/delta/s7-oldglibc.log`;
  `L/go-windows/logs/k50-modules.log`.
- **F35 (V)** Offline: GOCACHE and GOPATH in the build directory,
  `GOPROXY=off`, `GOTOOLCHAIN=local` built under strace (linux), docker
  `--network none` and macOS `sandbox-exec` with network denied. On
  Windows only a refused proxy was used (critic C18: I there). Go writes
  telemetry counters to the user's config dir on every command;
  `GOTELEMETRY=off` in the environment does nothing; pointing HOME
  (macOS) or APPDATA (Windows) at the build directory for the go command
  stops it (0 telemetry files against 10). zig and rzig still write their
  caches under HOME. Evidence: survey-go 1.9;
  `L/gapfill/ev/omicron/out/om-arm64/up-W2-cgoar-g8home/home-after.txt`
  against `-g8ctl`; `g06-spec-table.md:26`.
- **F36 (V cross)** windows/arm64 cgo: c-archive, a package DLL and
  c-shared built from kappa with raw zig `-target aarch64-windows-gnu`
  (both zigs); ARM64, UCRT imports. The x64 rzig cannot link arm64 (its
  `cfguard.o`), and the arm64 rzig was not used for Go. Evidence:
  `L/go-windows/logs/g04-arm64.txt`; critic C15.
- **F37 (V)** No CRAN package ships or builds Go code. Evidence:
  survey-go section 3.
- **F38 (V)** On macOS, Go's probe forms with `-c -x c - -o /dev/null`
  leave an empty `-.o` in the current directory through rzig.
  Evidence: `L/go-unix/logs/omicron/s8-dashdoto.log`.

### Both languages

- **F39 (V)** macOS without an SDK: a link that names `-lresolv` fails
  (gifski under option a, DEVELOPER_DIR=/nonexistent; Go c-shared);
  tok and both templates build there. This is r-zig's existing contract
  (CONVENTIONS: SDK for SDK libraries). Evidence:
  `L/gapfill/ev/omicron/runs/progress.txt`,
  `runs/g4-arm64-gifski/install.log:82`; critic C17.
- **F40 (V)** Both zigs behave the same in every pair measured (linux,
  macOS, Windows x64, cross arm64); conda-forge zig has `msvcrt.def` and
  `synchronization.def`, upstream does not, which rzig's rules make
  moot (`-lmsvcrt` dropped, `-lsynchronization` mapped). Evidence: the
  zcf/zup, cf/up and aup columns above; survey SR-18.

## Risks

- **R1** Option a replaces a user's or conda's `CARGO_TARGET_<T>_LINKER`
  and `CC_<t>` unconditionally. The opt-out is to name another tool in
  `R_ZIG_CARGO_*`; there is no off switch without R code (F8).
- **R2** Packages that export a literal linker or set `-C linker` keep
  their own linker (F7). Forcing is "every package that lets R choose".
- **R3** The gapfill's Windows rules act on every package, not only
  Rust: `-lstdc++` to `-lc++`, the synch import in every DLL (F24),
  `-Bdynamic` to search_paths_first. A full Windows stress is needed
  before release.
- **R4** The rlib copies grow `~/.cache/r-zig` by tens of MB per build
  (F13); with zig's cache they are HOME writes in a CRAN-style build.
- **R5** linux unwinding relies on libR's libgcc_s at load (F10). A
  host process that loads a package `.so` without libR's libgcc_s fails
  with BIND_NOW (I).
- **R6** Evidence through RZIG_TRACE is partial (F14). Checks need
  strace or cargo's verbose `-C linker=` word.
- **R7** Windows Rust needs rustup's gnu or gnullvm host, outside conda
  (F15). Users of conda-forge's rust on Windows get an error from
  `link.exe`, not from r-zig.
- **R8** win-arm64 has never run on hardware (F27-F29, F36).
- **R9** A new rustc can add link words zig rejects (as 1.100 did for
  gnullvm's static libunwind). rust.zig follows rustc's words and needs
  a check per rustc release.
- **R10** Integration: rzig-proto's `rust.zig` is a superset of the
  stress lane's; `rustEnv` replaces the stress lane's (its D3 user-CC
  precedence and D4 unset in stress.R change). Take one, drop the
  duplicate hunks (DESIGN "What the patch has").
- **R11** `dlltool.exe` in `bin/toolchain/usr/bin` touches lane native's
  directory (ND-D1).

## Not verified, and why

- win-arm64 on hardware: no host exists. Probes are ready and were not
  dispatched (no lane dispatches CI): `L/gapfill/ci-probe/README.txt`
  (Rust and Go, the gapfill win-arm64 rzig.exe, sha256 2c671a93...8970),
  `L/rust-windows/ci-probe/probe-win-arm64-rust.sh`,
  `L/gapfill/ci-probe/go/job-snippet.yaml.txt`. A probe needs a
  windows-11-arm runner, network (CRAN, crates.io, static.rust-lang.org,
  go.dev, PyPI, prefix.dev, conda-forge), about 6 GB and 60-90 minutes;
  it prints `R.version`, `R_ARCH`, `WIN`, `R_COMPILED_BY`, `R CMD config
  CC`, `-dumpmachine`, installs the five rows with rustup's
  aarch64-pc-windows-gnullvm, and the Go rows.
- The stress lane's U-S2 b itself: options b and c ran on build 14, not
  on U-S2 b (critic C20).
- Option b on Windows: 5 cells never ran cargo-zigbuild (critic C11).
- A rextendr panic on macOS (critic C6); tok's panic path did run (F11).
- Windows Go offline beyond a refused proxy (critic C18).
- A link census on linux-aarch64 (no strace, F2).
- The gapfill's Windows rules on non-Rust packages (R3), and a sweep of
  the 103 CRAN packages that name cargo or rust (survey-go section 3).
- rustc's response file on unix (seen on Windows only, F25);
  `rust_source()` cdylibs; raw-dylib import libraries other than
  string2path's `windows-strings`.

## Decisions

Lane defaults taken by this study (2026-11-30, lane):

- **L1** The critic's checks C1-C20 limit the findings (CRITIC.md was
  not written). Reason: they are the critic's evidence; each limit is
  named in the finding.
- **L2** string2path stays out of the stress list (U-S3 a stands): it
  builds under option a once TAR is fixed (F12), but CRAN archived it.

The menu for the user. Status: **decided, user, 2026-11-30: Q1 A, Q2 A,
Q3 A, Q4 A** ("All recommended."). One question per platform group; ★
is the recommendation.

Main-session defaults in the same batch (2026-11-30, accepted with the
menu):

- **M1** The unix TAR fix in the Makeconf form (F12), under every
  option: make's `$(TAR)` is `tar` when Renviron's TAR is `internal`;
  R's own `untar()` stays internal.
- **M2** Before Q1 A ships, rzig stops growing `~/.cache/r-zig` with
  rlib copies (F13, R4). The form is chosen by measurement in the
  build-15 implementation.
- **M3** The gapfill's Windows rules act on every package (R3), so the
  full Windows stress runs before any release.

### Q1. Rust on linux and macOS

- **A ★** Option a: rzig as cargo's linker and cc-rs's compiler, set
  unconditionally in etc/Renviron with the `R_ZIG_CARGO_*` opt-outs and
  `MACOSX_DEPLOYMENT_TARGET=13.0`, rzig-proto's `rust.zig`, plus the
  Makeconf TAR line. [F1, F3, F6-F9, F12: all five rows, both rusts,
  both zigs, minos 13.0, no libgcc]. Replaces U-S2 b and the stress
  lane's D3/D4 (stress.R stops unsetting conda's variable); keeps U-S1
  a's conda-forge rust and U-S3 a. Build 15, at integration. Size M:
  rzig (rust.zig, compiler.zig, main.zig), build.zig (Renviron rustEnv,
  Makeconf TAR), verify-tree.sh, stress (stress.R, expects).
- **B** Keep U-S2 b as the stress lane built it: cc-rs through R's
  compilers, cargo's linker R's only when nothing else set one (so
  conda-forge rust's activation keeps conda's gcc unless stress.R
  unsets it). [b15-stress D1, D4, F1-F4; F4 here for build 14]. Keeps
  U-S2 b. Build 15. Size S (already in wt/b15-stress); add the TAR
  line separately.
- **C** Option c: no Rust lines; report only. [F4: Apple ld and Apple
  cc (minos 11.0/26.4), host gcc, savvy and string2path fail]. Replaces
  U-S2 b with its fallback c everywhere. Build 15. Size S (stress lane
  drops ST4's rustEnv).
- **D** Option b, a cargo shim to `cargo zigbuild`. [F5: does nothing
  without `--target`; with it, build scripts lose their linker and the
  archive moves]. Not recommended. Would be build 16. Size M plus a
  shipped shim, against the "no new shim" rule.

### Q2. Rust on Windows x64

- **A ★** Option i: link whatever triple the package asks for
  (x86_64-pc-windows-gnu and -gnullvm) through rzig, with the gapfill
  rules, the Rcmd_environ lines, a shipped `etc/x64/Makevars.site`
  (`CARGO_LINKER`) and rzig as `usr/bin/dlltool.exe`; document rustup's
  gnu or gnullvm host as the supported Rust. Stress rows stay U-S1 a
  (prebuilt gifski, tok out) until CI has a rustup gnu host. [F15-F18,
  F21, F25: 20/20 on kappa, both hosts, both zigs, UCRT only]. Replaces
  U-S2 b's Windows fallback c; keeps U-S1 a's Windows rows. Build 15
  for the R side; the from-source Windows rows in build 16. Size M:
  rzig (windows.zig, rust.zig, main.zig), build.zig (rcmdEnviron,
  Makevars.site install, dlltool copy), recipe (file list), docs.
- **B** A, plus from-source Windows stress rows now (tok and both
  templates with rustup's gnu host installed by the stress job). [F17].
  Replaces U-S1 a's Windows part too. Build 15. Size L: adds CI time,
  network and a non-conda toolchain to the stress job.
- **C** Option iii only: keep U-S1 a and U-S2 b's fallback c (prebuilt
  gifski with `-lunwind`; no cargo lines on Windows). [F19; F16: every
  from-source row fails on build 14]. Keeps U-S1 a, U-S2 b. Build 15.
  Size S.
- **D** Option ii, force gnullvm. [F22: impossible from R's side;
  packages pass `--target`]. Not recommended; needs Makevars patches
  per package.

### Q3. Rust on Windows arm64

- **A ★** The same R side as Q2 A for aarch64-pc-windows-gnullvm (the
  code is shared), shipped in build 15 and documented as cross-verified
  only; the user dispatches the prepared windows-11-arm probe before any
  claim. [F26-F28: cross links, ARM64, UCRT; probes ready]. Replaces
  U-S2 b's fallback c on arm64; keeps U-S1 a's prebuilt
  gifski-clang-aarch64 row. Build 15. Size S on top of Q2 A (rzig,
  build.zig rcmdEnviron).
- **B** A, plus a build-16 change to CRAN's aarch64 layout (`WIN=`,
  empty `R_ARCH`, `bin/` without `x64/`), so templates keyed on
  `R_ARCH` or `WIN` get aarch64. [F27, F29; survey SR-41]. It does not
  fix tok or string2path. No earlier default. Build 16. Size L: recipe,
  build.zig, install paths, every `libs/x64` user.
- **C** No Rust lines on win-arm64 until a host or a CI probe has run.
  [F27-F28 are static and cross only]. Keeps U-S2 b's fallback c on
  arm64. Build 15. Size S.

### Q4. Go (cgo)

- **A ★** Way 2 stays the pattern (the package recipe passes CC, CXX
  and AR; GOCACHE/GOPATH in the build dir; `GOPROXY=off`;
  `GOTOOLCHAIN=local`), plus rzig answering `--print-prog-name=ar` so no
  `-extar` or host ar is needed, plus the U-S4 row's fixes: pass CXX,
  point HOME/APPDATA/XDG_CONFIG_HOME at the build dir for go, drop the
  no-op `GOTELEMETRY=off`. No GOENV file. [F30, F31, F35, F37].
  Refines U-S4 a (row kept; expect `?` on windows-11-arm until it
  runs). Build 15. Size S: rzig (rust.zig `progName`, main.zig),
  stress/local/cgo Makevars and Makevars.win, docs.
- **B** Way 1: ship `R_HOME/etc/go.env` (LF, absolute paths per
  install) with `GOENV=${GOENV-...}` in etc/Renviron and Rcmd_environ,
  plus rzig's ar answer; no `GOFLAGS=-mod=vendor`. [F31, F33: works
  with the ar answer; `go env -w` writes R's file; R CMD only on
  Windows; needs relocation for the standalone tree and the wheel].
  Replaces U-S4 a's recipe form. Build 16. Size M: build.zig,
  recipe (prefix rewrite), standalone and wheel relocation, rzig.
- **C** Way 3: nothing in R; the U-S4 row as it is (with `-extar`).
  [F32 for packages without the recipe form]. Keeps U-S4 a. Build 15.
  Size S.

## Implementation (build 15)

The user's answers (b15/DECISIONS.md, "User answers, langs menu",
2026-11-30: "All recommended.") were implemented by the langs workflow
(wf_f91e941e-a91: implement, cache design, the M2 fold, a correctness
and a fidelity review, the review fix, testers on delta, omicron and
kappa, the test fix, a second omicron round). Its kappa round 2 ran on
after the workflow stopped at the account's usage limit, and the main
session collected it (b15/final/collect-kappa-r2/summary.txt). The lane
stack (b15/lanes/langs/: series.tsv, COMMITS.md, patches/, stack/ with
split.py and restack.sh) is series 062 to 073 of the build-15
integration (MERGE-LOG.md, merge-langs), applied on 061 with no -3.
Evidence: b15/lanes/langs/ev/. Tags as above: V verified, I inferred,
A assumption.

### Commits

| series | lane | decision | what |
|---|---|---|---|
| 062 | 001 | the record | this file, as the study left it, and its row in the devdocs map |
| 063 | 002 | M1 | make's TAR is `tar` when R's TAR is `internal` (F12; L13) |
| 064 | 003 | Q4 A | rzig answers `--print-prog-name=ar` and `=ranlib` with its own archiver (L3) |
| 065 | 004 | Q2 A, Q3 A, M3 | rzig's Windows link rules on every package DLL: `-Wl,-Bdynamic` falls back to `lib<name>.a`, `-lstdc++` is zig's libc++, kernel32 before the synchronization API set |
| 066 | 005 | Q1 A, Q2 A, Q3 A | rzig takes rustc's and cc-rs's words on every OS (rust.zig) and is rustc's dlltool on Windows |
| 067 | 006 | M2 | rustc's `.rlib` goes to zig as it is: no copies in ~/.cache/r-zig (F13, R4; below) |
| 068 | 007 | Q1 A, Q2 A, Q3 A | R's etc/Renviron (unix) and etc/Rcmd_environ (Windows) name rzig cargo's linker and cc-rs's compilers, `R_ZIG_CARGO_*` name others; Windows' etc/x64/Makevars.site CARGO_LINKER and usr/bin/dlltool.exe |
| 069 | 008 | Q4 A | the cgo row passes CXX and no `-extar`, and keeps Go's files in the build directory (L9) |
| 070 | 009 | Q3 A | the Windows on ARM probe's Rust rows from source (stress.R `--rust`); stress.R's CARGO_HOME in the run directory (test fix) |
| 071 | 010 | Q3 A | stress.yaml's `rustup` input (L10) |
| 072 | 011 | Q1 A | the Rust rows test R's own lines: stress.R unsets nothing (L11) |
| 073 | 012 | M3 | README's "Rust and Go packages"; stress/README.md's probe and the full Windows stress; RELEASE.md's gate |

Later lines that complete or fix this lane's work (V, series.tsv):

- 074 (small 01): the recipe's 14 to 15 entry names this lane's
  changes, cargo's linker R's on every OS (bump Deferred 4).
- 075 (small 02): pixi.toml's stress rust comment follows Q1 A (review
  LF4).
- 081, 082 (b15-native ND-LP1, ND-LP2): busybox-w32 patch 0004, the fix
  of kappa round 1's blocker (below).
- 083 (final review RZ-1, RZ-3 to RZ-7): the next section.
- 100 (b15-docs): this section, and README's rextendr paragraph
  corrected from kappa round 2's phase E.

### Lane decisions L3 onward (lane, 2026-11-30)

| id | decision | reason |
|---|---|---|
| L3 | rzig's `--print-prog-name=ar` and `=ranlib` answer lives in compiler.zig (a C driver's query), answered in main.zig before zig is looked for or any trace line | Go reads the answer with its stderr (`CombinedOutput`): one line only. V delta (impl d-check), omicron and kappa: one line with RZIG_TRACE=1 |
| L4 | rzig's `usr/bin/dlltool.exe` is installed by R's build.zig into the R tree (Windows) and travels with usr/: conda's and the wheel's r-zig-build-tools, the standalone base archive | options (a) this, (b) the toolchain build installs a second rzig, (c) r-zig-slim owns it (rattler-build cannot take one file of an excluded directory back); (a) is the least code and works on every channel. A build-16 option: the toolchain build owns it, so the build-tools group has it on every channel |
| L5 | environment.toolchain treats `<...>/bin/toolchain/usr/bin/<exe>` as R_HOME/bin/toolchain | else the dlltool copy finds neither R's env nor the standalone tree's zig/. V kappa r1 A2-checks:1-26 (no zig on PATH) |
| L6 | `R_ZIG_CARGO_LINKER`, `_CC`, `_CXX`, `_AR`: unset gives R's tool, a command that command, one tool at a time; never empty | under unix `R CMD` an empty one makes the variable empty (cargo then passes rustc an empty `-C linker=` and every link stops; cc-rs runs its own default), in a unix session R skips the line and the earlier value stays; under Windows `R CMD` the variable is removed (R's reader strips the quoted `""`, and `putenv("NAME=")` removes it: review C5's mechanism corrected). No 0/1 switch: R's reader has no conditional. V delta r1 d05.out:17-33, omicron r2 optout-empty install.log:42, :48, kappa r2 A3b-checks.log:73-95 |
| L7 | the helper names R_ZIG_CC, R_ZIG_CXX, R_ZIG_AR (as R_ZIG_RC, R_ZIG_NM) | they replace the stress lane's R_ZIG_RUST_*; nothing else read those |
| L8 | `MACOSX_DEPLOYMENT_TARGET=13.0` unconditional, no opt-out | the decision's text; its own `## r-zig:` line |
| L9 | the cgo row drops `-extar`, passes CXX, points HOME, XDG_CONFIG_HOME and APPDATA at go/.gohome (removed after), drops `GOTELEMETRY=off`, keeps `GOENV=off` | Go's own question to CC then tests rzig's answer and ar.zig's dash form (V: the archive line names zig-ar) |
| L10 | the probe is stress.yaml's `rustup` input plus stress.R `--rust=DIR` and four rows tagged `rustup` (rxtpl, svtpl, gifski:rustup, tok:rustup); after review LF2 and LF3 the input is a boolean that acts on windows-11-arm legs only and the rows' oses is `windows-aarch64` | an input of the existing workflow reuses the conda leg's packages and the report; Q2 A puts Windows x64's from-source rows in build 16, so the x64 part was withdrawn |
| L11 | stress.R's `--conda` leg unsets no Rust name | R's lines are unconditional (b15-stress D16's Rust part moot) |
| L12 | etc/x64/Makevars.site, Windows only, one line; after review C2 `CARGO_LINKER = $(or $(R_ZIG_CARGO_LINKER),$(R_HOME)/bin/toolchain/gcc.exe)` | relative to R_HOME (relocatable); no unix site file (the unix templates export no CARGO_LINKER, F7); the `$(or)` keeps the opt-out for savvy's template, which exports `$(CARGO_LINKER)` |
| L13 | the TAR rule at the end of unix etc/Makeconf | make exports the value to recipes; R sessions keep `internal` (V delta r1 d05b.out:6-11) |
| L14 | the synchronization API set's comment, then the rule itself (review C1): `-lws2_32 -lkernel32 -lapi-ms-win-core-synch-l1-2-0` | named alone ahead of zig's own kernel32 the API set took Sleep and 13 other kernel32 functions, so every DLL imported it; with kernel32 first a non-Rust DLL's imports equal build 14's and only `WaitOnAddress` and `WakeByAddress*` callers import the API set (V review-correctness probe4.log, probe5.log; review-fix d-c1.out; kappa r2 dllscan.log:1: the API set in gifski.dll and magick.dll only) |
| L15 | verify-tree in a Windows conda env checks dlltool.exe only when present | an env with r-zig-slim alone still verifies |
| L16 | one commit per topic: the review fix split the stack into the 12 above (stack/split.py, split.tsv) | review LF8; each intermediate tree passes the unit tests and `zig fmt` |

### M2: rustc's rlibs (cache design, fold)

The cause (V, b15/lanes/langs/ev/cache/): rustc passes every crate and
std `.rlib` by path on build-script, proc-macro and cdylib links;
archives.zig's list of names zig takes had no `.rlib`, so rzig copied
each into ${XDG_CACHE_HOME:-~/.cache}/r-zig as `<name>.rlib.a`, keyed by
content. rustc writes the build directory into every crate rlib, so the
keys never repeat (69 of 69 differ between two builds of tok, c41). zig
treats `.rlib` as a static library since 0.14 (0.17.1's
Compilation.zig, both builds, c02, c03).

| form | tok links (26) | gifski links (5) | rzig cache, tok cold then warm | HOME writes | chosen |
|---|---|---|---|---|---|
| (0) `.rlib` in zigTakes, no copy | 1524 ms | 275 ms | 0 | 0 | ★ |
| (1) a copy per link, removed after | 2252 ms | 418 ms | 0 | 0 | |
| (2) the content cache (build 14), plus a size bound | 4497 ms | 842 ms | 52.5 MB (36 files), then 78.1 MB (51) | yes | |
| (3) per-link symlinks | 1597 ms | 284 ms | 0 | 0 | |

Means of four installs each on delta (linux-64, both zigs, both rusts;
c20-results.tsv, c21-replay.log: all 26 links' outputs byte-identical
across the forms). macOS (omicron, tok): (0) 3400 and 3298 ms, no copy,
against (2)'s 42.4 MB then 63.1 MB. Windows x64 (gifski cdylib cross
builds, both zigs): (0) 0 cache files, DLL links 57 to 102 ms against
243 to 317 ms; all 8 DLLs load and encode a GIF on kappa. Chosen (0):
one word and tests, no unix exec-to-spawn change, no temp directory.
The fold (series 067) measured one tok install, cold and warm, under
strace: 0 files in r-zig and HOME, 558 `.rlib` words to zig and 0
`.rlib.a`; the old archives.zig wrote 36 files, 52.5 MiB (ev/m2fold/
delta/d-m2.out:41-89). The content cache stays for V8's v8_monolith and
Rhtslib's .pico objects. b15-langs F13's and D15's advice
(`XDG_CACHE_HOME` for a no-HOME-write Rust build) is no longer needed.

### Reviews and the review fix (2026-11-30)

Two reviews of the stack before the split (ev/review-correctness/,
ev/review-fidelity/), every finding fixed or corrected by the review fix
(ev/review-fix/), none refuted:

| id | finding | outcome |
|---|---|---|
| C1 | the synchronization API set took kernel32's functions on every DLL | fixed (L14), series 065 |
| C2 | Makevars.site's CARGO_LINKER ignored `R_ZIG_CARGO_LINKER` | fixed (L12), 068 |
| C3 | a `'` in a path sent every rustc link to the command line, and the trace named a file not written | fixed: the word made relative to the link's directory first, a warning on the fallback, the trace after the write; tests (066) |
| C4 | the `-Wl,-Bdynamic` rule matched the exact word only | fixed: in windows.libs after the `-Wl,` split; the comment names what stays (065) |
| C5 | the Windows meaning of an empty opt-out | corrected: removed, not kept (L6), 068 and 073 |
| LF1 | contract-test.sh's "base alone" check refused the Windows base's dlltool.exe (every Windows CI leg would fail) | fixed: the check compares with verify-helpers.sh's base_extra_files (068); V on kappa r1 (A-contract.log) |
| LF2, LF3 | the rustup step and rows covered Windows x64 (Q2 B's content) | fixed (L10), 070 to 073 |
| LF4 | pixi.toml's stress rust comment | text for the merge step, series 075 |
| LF5 | the docs said the Windows base holds rzig only | fixed: README and hermetic-check.sh name usr/bin/dlltool.exe (068, 073) |
| LF6 | README did not say what a session's cargo links | fixed (073); corrected again from kappa round 2 (series 100) |
| LF7 | the recipe comment conflicted with series 054 | fixed: every patch applies on 057 without -3 |
| LF8 | two commits held three topics each | fixed (L16) |
| LF9 | no wheel test of dlltool.exe and Makevars.site | fixed: wheel-test-windows.py checks both (068); V kappa r1 C-wheel-test.log:150-151 |
| LF10 | RELEASE.md's report-only MSYS2 leg | dropped (073) |
| LF11 | long doc lines, the probe's ENABLE_HOSTED_JOBS | fixed |

### Host tests

| round | host | tree, lock | method | result |
|---|---|---|---|---|
| delta r1 | delta, linux-64; linux-aarch64 in docker (qemu); Windows by cross builds | 928187d8 (lane be325e19 on 057), 1cf4c9cd521a | the full build, contract, hermetic, package, verify-package; per-cell `R CMD INSTALL` under strace with `CARGO_TERM_VERBOSE` (gifski, tok, string2path 0.3.1, rxtpl, svtpl x conda-forge rust and rustup x both zigs), opt-outs, overrides, M1, M2, cgo; aarch64 by rzig swapped into build 14's packages | ok: 273/273 unit tests with each zig; 20 of 20 cells; every rustc link through R's zig-cc (gifski 53 of 53, tok 96 of 96 `-C linker=` words), no libgcc_s, GLIBC at most 2.17; stress `--strict gifski tok cgo` 3 ok, 0 unexpected with each zig. Known: ubuntu 24.04's tar under qemu (chain-arm64 CA-1); gifski's vendor tree lacks windows_x86_64_gnullvm (F20). ev/test-delta-r1/results.tsv |
| omicron r1 | osx-arm64, osx-64 (Rosetta) | 928187d8 | the full build with each zig; per-row installs with Apple-tool wrappers before /usr/bin, Mach-O scans of minos and linker | ok on both arches: "Rust verified ... MACOSX_DEPLOYMENT_TARGET=13.0"; minos 13.0 on dylibs, build scripts and cc-rs objects; no Apple compiler, linker or archiver; M2 0 copies. Fail: README's account of an empty `R_ZIG_CARGO_LINKER` (docs; fixed by the test fix). Known: gifski without the Command Line Tools (`-lresolv`, F39). ev/test-omicron-r1/rows.tsv |
| kappa r1 | win-64 | 928187d8 | chain-windows' phase A (the full build and checks), the Q2 A matrix (5 rows x gnu and gnullvm hosts x both zigs), cgo, `stress.R --rust`, `stress all --strict --trace` with each zig, build 14 by `--conda=universe` on 24 rows, local packages, conda-package, consume, wheels, rextendr | ok: every phase A step; dlltool.exe silent and found without zig on PATH; the empty opt-out removes the variable; cgo 4 of 4; `stress all` with each zig 0 unexpected; build 14's 24 rows the same, 59 of 59 DLL import lists identical. Fail: 6 of 20 matrix cells and tok:rustup at their `rm -Rf` (busybox past MAX_PATH; not this lane: series 081); `stress.R --rust` wrote crates.io files into the user's ~/.cargo (this lane: fixed by the test fix, series 070). Known: conda-forge's MSVC-host rust (busybox's `link` answers `link.exe`, R7, b15-native ND-LP4); gifski:rustup (F20); rextendr in a session stopped at extendr-api's build script (R off PATH). ev/test-kappa-r1/ |
| test fix r1 | delta | 2165115b (lane) | stress.R's CARGO_HOME before and after on svtpl | HOME/.cargo 423 files before, 0 after; the run's cargo-home 0, then 423 (ev/fix-r1/delta/d-fix2.out:16, :25, :36, :37) |
| omicron r2 | osx-arm64, osx-64 | 20e3cb20 (lane 2165115b on 061, = series 073) | round 1's, 47 installs, one toolchain pair per row | no lane failure; the empty-linker row fails as the corrected README says; cc-rs's fallback for CC, CXX and AR measured. Known: gifski without CLT (F39); verify-tree's zig-cc writes a zig-lib mirror into ~/.cache/r-zig (older than this lane). ev/test-omicron-r2/rows.tsv, compare-r1.tsv |
| kappa r2 | win-64 | 20e3cb20, 1cf4c9cd521a (A-lock-check.log, pixi 0.85.0) | phase A again; B2 (one pass of each matrix and cgo row); stress `--rust`; C (packages); `stress all --strict --trace --libs-smoke=main`, conda-forge zig; E (rextendr) | below. ev/test-kappa-r2/ |

Kappa round 2 (V; ev/test-kappa-r2/, b15/final/collect-kappa-r2/;
RUN.out ends RUN_DONE at 13:03, E.status EXIT=done at 15:47 after 4 h
22 min waiting for the heavy lock):

- Phase A: every step rc 0 (lock-check, four installs,
  package-toolchain, verify-toolchain, unpack-toolchain, rzig-test
  242 of 273 with 31 skipped for the OS, build, verify-tree, smoke,
  verify-package, the MSYS2 scan of 4 archives with 0 failures).
  verify-tree: "Rust verified" for x86_64_pc_windows_gnu and gnullvm,
  `etc/x64/Makevars.site` with CARGO_LINKER, `usr/bin/dlltool.exe` the
  same file as gcc.exe (883f19b7). A3 and A3b (after B2 made the compile
  tree): every Rcmd_environ line quoted; `R CMD sh -c 'command -v
  dlltool'` names bin/toolchain/usr/bin/dlltool.exe in the compile tree
  and the standalone set; with no zig on PATH the base, compilers and
  build-tools archives give rc 0 and a 1408-byte import library, also
  through `cmd /c`, with stderr empty under RZIG_TRACE=1. A3's rc 127
  rows ("env: 'env': No such file") are the script's narrowed PATH; A3b
  covers the same checks.
- B2 (upstream zig, gnu host): rxtpl, svtpl, string2path and tok ok,
  rxtpl's panic caught; every DLL imports the UCRT API sets, KERNEL32
  and the synchronization API set, no bad import; every host link
  through gcc.exe (rzig), 0 default linkers, 0 HOME writes, 0 rzig cache
  files. Non-ok, with cause: up-gnu-gifski-gnu and cf-gnullvm-tok stop
  at the package's `rm -Rf` ("can't remove ... Directory not empty",
  busybox's MAX_PATH limit: round 2's tree is before series 081), and
  pass rerun with a short TMPDIR; cfrust-tok as known (conda-forge's
  MSVC rustc calls `link.exe`, and busybox's `link` answers). G7: cargo
  rc 0, a rustc response file of 311 words, a UCRT DLL. cgo with
  conda-forge's go 1.27.4 and go.dev's: ok, no `-extar`, the archive
  line names R's toolchain/ar.exe, `--print-prog-name=ar` one line with
  RZIG_TRACE=1, Go's telemetry in .gohome, 0 home writes. Local
  packages (b15, upstream zig): explicit `-lstdc++`,
  `-Bstatic`/`-Bdynamic` and an own import library pass the smoke; the
  logs show `-lstdc++` mapped to `-lc++` and `-Wl,-Bdynamic` to
  `-Wl,-search_paths_first`.
- Stress with `--rust` (every expect `?`):

| run | ok | not ok | unexpected | not-ok cause |
|---|---|---|---|---|
| rustup-asis (the rows as shipped) | cgo | none | 0 | none |
| rustup-x64-gnu (long run directory) | rxtpl, svtpl | gifski:rustup, tok:rustup | 0 | gifski: F20, vendored `libwindows.0.52.0.a` missing (the package's); tok: busybox's rm past MAX_PATH |
| rustup-x64-gnu-short | rxtpl, svtpl, tok:rustup | gifski:rustup | 0 | F20 |
| rustup-proxy | svtpl | none | 0 | none |

- C (packages): the eight `_15` packages built, "all tests passed" 8 of
  8; conda-consume ok ("under R CMD, sh, make and dlltool are the
  group's"); the minimal build, its verify-tree and the recommended
  packages ok; 6 wheels built and wheel-test passed. dlltool.exe is only
  in r-zig-build-tools (conda and wheel); r-zig-slim and the r_zig wheel
  have Makevars.site and no usr/. MSYS2 scan: 14 archives, 0 failures,
  1 note (a test file's text names msys-2.0.dll to check it is absent).
- The full Windows stress (M3), `stress all --strict --trace
  --libs-smoke=main`, conda-forge zig 0.17.1, the tree, 102.6 min:
  "Targets: 1 install-failed, 50 ok. Unexpected (!): 0. Dependencies:
  127 ok." (all-cf/report.md:11), libs smoke pass, 21 checks (:9). The
  one non-ok row: arrow, install-failed, class abi, expect fail-abi
  (lld-link: undefined `arrow::ChunkResolver::ChunkResolver`): expected.
  All 51 target rows have round 1's status, class and expect, so the
  synchronization import, `-lstdc++` as libc++ and `-Bdynamic` as
  search_paths_first show no regression. DLL scan: 120 DLLs, 0 bad
  imports, 0 msvcrt, all UCRT; the API set only in gifski.dll and
  magick.dll (dllscan.log:1). The cxxmix error-path strings are the
  probe's intended output, as in round 1. Round 2 ran with conda-forge
  zig only; round 1 ran it with both zigs.
- E (F23: rextendr 0.5.0 `rust_function`, rustup 1.100.0 gnu host,
  Rtools 4.5 installed at C:\rtools45, not on PATH):

| mode | result | cargo's linker |
|---|---|---|
| session, Rtools present | `add_one(41)` = 42 | Rtools' gcc |
| session, README's advice (the variable set to R's gcc.exe first) | `add_one(41)` = 42 | Rtools' gcc |
| `R CMD Rscript` | `add_one(41)` = 42 | Rtools' gcc |
| session, no Rtools | stops before cargo: `path[1]="C:/nonexistent-rtools45"` not found | none |
| session, `use_rtools = FALSE` | every build script fails: linker `x86_64-w64-mingw32.static.posix-gcc.exe` not found | none |

  In the three passing modes every rustc run (18 of 18 in each log)
  names `-C linker=x86_64-w64-mingw32.static.posix-gcc.exe`; the DLL
  has GNU ld's `.idata` section (rzig's DLLs have their imports in
  `.rdata`) and imports UCRT, no msvcrt. Under `R CMD` the variable was
  R's gcc.exe before rextendr ran (E-rcmd-rtools.log:7); rextendr
  replaced it (its `get_cargo_envvars()`, the "rextendr's cargo env"
  line of each E log).

What round 2 says about round 1's fixes:

- stress.R's CARGO_HOME holds: the run's cargo-home got the same 423
  files as on delta (rustup-x64-gnu, -short, -proxy); the user's
  `.cargo` and `.rustup` did not change (before and after snapshots
  differ in the header line only, 525 and 67825 entries). tok and rxtpl
  keep their own CARGO_HOME.
- README's empty opt-out on Windows holds: under `R CMD` an empty
  `R_ZIG_CARGO_*` removes CARGO_TARGET_*, CC_, CXX_ and AR_, and the
  values set before do not come back; a session keeps its values, and
  make falls back to gcc.exe (A3b-checks.log:73-95). G7's empty cell:
  cargo rc 0 with cargo's own linker, a DLL that imports msvcrt.dll
  (B-g7.log:20-28), as README says.
- README's rextendr paragraph was wrong: it said a cargo started from a
  session (rextendr's `rust_source()`) keeps cargo's own linker and
  makes msvcrt DLLs, fixed by `R CMD` or the variable in the session.
  rextendr 0.5.0 sets cargo's linker to Rtools' gcc itself in every
  case, over both; with Rtools the DLL is UCRT, without it the build
  fails. Round 1's "works under `R CMD Rscript`" was Rtools, not rzig.
  That Rcmd_environ does not reach a session still holds. Corrected in
  README by series 100 (b15-docs).

### Findings of the implementation

| id | tag | finding and evidence |
|---|---|---|
| I1 | V | busybox-w32's `rm -Rf` could not delete a path past MAX_PATH with LongPathsEnabled=1 ("Directory not empty"), MSYS2's rm could: gifski's Makevars.ucrt:14 and tok's `rust_clean` (Makevars.win:36) failed under R CMD (kappa r1, B/rm-longpath.log; 240 characters ok, 275 and 300 fail). Not this lane's; fixed by busybox patch 0004 (b15-native ND-LP1, series 081: 7 of 7 cells pass, b15-native F57) |
| I2 | V | busybox's `link` applet answers a bare `link.exe` under R CMD, which only conda-forge's MSVC-host rustc starts (kappa r1 cfrust-*). Kept (b15-native ND-LP4: Rtools45 and Git for Windows have a link.exe too) |
| I3 | V | rextendr 0.5.0 sets cargo's linker to Rtools45's gcc in a session and under R CMD (kappa r2 E, above); README corrected |
| I4 | V | in a session with R off PATH extendr-api 0.9.0's build script panics on `DEP_R_R_VERSION_MAJOR` before any link (kappa r1, B2/G2-session-gnu.log); a plain cargo from a session (not rextendr) was not measured in round 2 |
| I5 | V | svtpl's template writes crates.io files into ~/.cargo without a CARGO_HOME (kappa r1 cleanup.txt: 121 entries); stress.R now sets one (test fix) |
| I6 | I | the cgo row outside a conda env: with HOME at go/.gohome and no ZIG_GLOBAL_CACHE_DIR or XDG_CACHE_HOME, zig's global cache lands in go/.gohome/.cache/zig and is removed with it, so a standalone or pip user's cgo build recompiles zig's cached objects each time (delta r1 note 3); on the final review's open list |
| I7 | V | `zig-cc --print-prog-name=ld` (nm, objdump) falls through to zig cc; older than this lane, Go asks only for ar and ranlib (delta r1 note 4) |
| I8 | V | rzig built with conda-forge zig and with upstream zig is byte-identical on each macOS arch; Rust std members in a staticlib keep their toolchain's minos (11.0 arm64, 10.12 x64) inside a 13.0 dylib (omicron r1 notes 1, 3) |

### Not verified, and what stays open

- Windows on ARM: R's Rust lines for aarch64-pc-windows-gnullvm were
  checked by cross builds only (delta r1: five rows with each zig) until
  the probe ran (stress/README.md, "The Windows on ARM probe"). The
  release gate lists it (RELEASE.md "Before" 1). PR #61's probes,
  46824352872 (CI round 1, job 143280602469) and 47035222658 (round 2,
  job 144025496453) (V): rxtpl, svtpl, cgo and gifski:rustup ok,
  tok:rustup install-failed, class package (F29, as expected). So
  gifski:rustup is ok on Windows on ARM, not expected to fail: it builds
  for aarch64-pc-windows-gnullvm from its vendored crates ("Building for
  aarch64-pc-windows-gnullvm", gifski-rustup.log:19; "Compiling
  windows_aarch64_gnullvm v0.52.6", :23), and F20 is win-64's (no
  windows_x86_64_gnullvm libraries in its vendor.tar.xz). Caveat (V/I):
  the runner's rustup cargo proxy in ~/.cargo/bin was first on PATH for
  that row (:5, :21); which toolchain it picked is not printed (I).
  Evidence: b15/ci2r/stress-d4-probe/stress-windows-11-arm-conda/
  (report.md:14-18, logs/gifski-rustup.log).
- M3: the full Windows stress on CI, the release gate's four dispatches'
  Windows legs read row by row, before any release. kappa's local runs
  (round 1 with both zigs, round 2 with conda-forge zig) are not CI's
  runners. The DLL scan (all UCRT) has no CI source: no workflow, stress
  script or CI log runs one (V, PR #61's CI rounds 1 and 2). Its
  evidence is the hosts' (V): kappa round 2 above (dllscan.log:1), and
  the build-15 host chains of 2026-12-03 on tree ef5f87c3, kappa and
  delta's Windows VM: 120 DLLs, 0 with bad imports, 0 msvcrt, all UCRT,
  the synchronization API set in gifski.dll and magick.dll only
  (b15/final/chain-kappa-r2/logs/kappa/all-cf/dllscan.log:1-2,
  chain-vm-r2/logs/vm/all-cf/dllscan.log:1-2).
- Windows x64's from-source Rust stress rows: build 16 (Q2 A).
- A plain cargo started from a Windows R session, not through rextendr
  (I4).
- linux-aarch64 natively (qemu and the swap method only) and the
  hosted macOS runners: the build-15 CI wave.
- Host leftovers the collect step listed, not deleted (the user's
  call): kappa, 52 `Rtmp*` directories of 30 November and 1 December in
  %TEMP% (55.0 MB), `C:\Users\admin\.cargo` (437 files, 176 MB; round
  1's svtpl writes among them), 18 October `cfguard-*` directories in
  %LOCALAPPDATA%\r-zig (not build 15's); delta, ~/rz/b15-li-impl (16
  GB) and ~/.cache/r-zig (86 MB, 85 `archive-*`); omicron,
  ~/.cache/r-zig (95 MB: 111 `archive-*`, 38 `zig-lib-*`); gamma, the
  private indexes b15/lanes/langs/test-*.index and
  b15/langsimpl/test-kappa-r2 (215 MB).

The final review's fixes to this code are below.

## Final review (2026-12-01)

The final review of the build-15 series found six things in the rzig
code series 064 and 066 added (b15/final/rev-rzig; each confirmed in
b15/final/refute-rev, V). Fixed in series 083 (the user commits;
scratch and evidence b15/final/rfix/):

| id | what was wrong | fix |
|---|---|---|
| RZ-1 | rzig as rustc's dlltool still wrote to stderr: find_zig asks for R_ZIG_TOOLCHAIN_ENV before every command, and when it names no directory environment.realRoot warns. rustc fails a raw-dylib import library on any dlltool stderr (F16), while a C compile in the same build only warns. V: delta, rc 0 and 109 bytes on stderr (refute-rev/logs/probe-rzig.log 5-6, 31-32) | main.zig's `quiet(t)` (dlltool) sets Ctx.quiet, and then `Ctx.on` (a switch neither on nor off) and realRoot print nothing; what stops the command is still said. RZIG_TRACE's rule is the same function. Test "dlltool is quiet: ..." (main.zig) |
| RZ-3 | ownPlatform read the word after -Xlinker (-Xclang, -Xpreprocessor, -Xassembler) as the driver's -arch or -target: `-Xlinker -arch -Xlinker x86_64` stopped with "cannot compile for -arch -Xlinker" | the word after an -X<tool> option (cmdline.takesValue's -X names, and -Xarch_<arch>) is kept as it is; cases in the test "macOS: -arch of R's arch dropped" |
| RZ-4 | the other-platform message named R's platform by zig's query (`x86_64-native.13.0`, `x86_64-linux-gnu.2.17`) | target.name: `x86_64-linux-gnu`, `aarch64-macos 13.0`, `x86_64-windows-gnu`; its test in target.zig |
| RZ-5 | the module doc said only build scripts and proc-macros get `-Wl,--fix-cortex-a53-843419`; rustc passes it on cdylib links too (test-delta-r1 a64-linkargs.out, the results row "aarch64 Cortex-A53 word") | doc only: every rustc link on linux-aarch64 has it, zig cannot take it, and no zig link in R gets the fix |
| RZ-6 | a triple of another vendor (conda-forge's `x86_64-conda-linux-gnu`, `x86_64-redhat-linux-gnu`) went to zig unchanged and stopped it ("unable to parse target query"; build 14 did the same, no caller known) | a triple of four words is LLVM's whatever its vendor (no zig target query has four); the test adds `x86_64-pc-linux-gnu`, conda's, redhat's and flang's `x86_64-w64-windows-gnu`, and conda's musl and aarch64 as other platforms |
| RZ-7 | `--print-prog-name=ar` answered `<rzig dir>/zig-ar` without looking: a lone rzig (rzig's own build.zig installs `rzig` only) sent Go to a file that is not there | rzig answers only with a file that is there, else zig answers (clang's bare name); the test makes the files and checks a lone rzig |

Checks (V, lock 1cf4c9cd521a): delta, the working tree with series
083-086's code, `zig fmt --check` clean with conda-forge zig 0.17.1 and
upstream zig 0.17.1 (PyPI ziglang); rzig-test with each zig: 6/6
steps, 275/275 tests (two more than 082: target.name's and dlltool's
quiet), the check suite 68/0, link-objects-test ok
(b15/final/rfix/logs/delta1/10-, 11-rzig-test-*.log). kappa (win-64,
conda-forge zig): rzig-test 6/6 steps, 244/275 tests with 31 skipped
for the OS (as every Windows run of the series), its three Zig test
suites 12/12, 5/5 and 5/5 (b15/final/rfix/kappa/logs/rzig-test.log).
