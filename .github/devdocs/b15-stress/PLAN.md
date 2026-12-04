# b15-stress: what the stress suite did not cover

Build 15, lane stress, from build14 head 73676a7 (lock 0b512c3435b4),
worktree wt/b15-stress, uncommitted. Scope: b15/scope/stress.md (ST1 to
ST14), critic gap 3 (CI5) and b14-review's unrun `RZIG_SMOKE_CRAN=1`
(b14-review PLAN.md:305), with the decisions of b15/DECISIONS.md (U-S1 a,
U-S2 b probe-gated with fallback c, U-S3 a, U-S4 a, U-S5 a, U-S6 a).
Tags: **V** seen in code, a log or a run here; **I** inferred; **A**
read from a source or a record, not run.

## Summary

| id | item | state | where |
|---|---|---|---|
| ST1 | upstream-zig stress legs on linux and macOS | done; test stage: full upstream runs on delta (2 unexpected, F25) and omicron (0 unexpected), osx-64 `--skip=heavy`, arm64 g0 g3 g5; the six-runner legs are the gate's dispatch 2 (CI, the user dispatches) | stress/README.md "The release gate" |
| ST2 | Rust rows gifski and tok (U-S1 a, U-S3 a) | done; lock changed (stress env only); test stage: gifski's Windows row fixed (D14) | packages.tsv, smoke/gifski.R, smoke/tok.R, pixi.toml, pixi.lock |
| ST3 | Windows `-lunwind` for C image links (fix-rzig-quick D9 a) | done; kappa: gifski ok with both zigs and both tool sets, link cost about 1%, a plain DLL unchanged (test stage) | windows.zig `unwinder`, compiler.zig |
| ST4 | R's compilers for cc-rs and cargo (U-S2 b, gated) | done: (b) on linux and macOS, (c) on Windows; test stage: linux-aarch64's build scripts fixed (D12), macOS without Xcode's tools builds tok | rust.zig (new), compiler.zig, main.zig, build.zig `rustEnv`, verify-tree.sh, stress.R |
| ST5 | Go: a local `cgo` row (U-S4 a) | done; lock changed (stress env only); test stage: macOS with conda-forge's zig fixed (D13, ar.zig); ok on all five hosts | stress/local/cgo, packages.tsv, pixi.toml, ar.zig |
| ST6 | `strict` input, libs smoke on Windows only, `-upstream` artifact name, the gate's dispatch list (U-S5 a, critic gap 3 CI5) | done (workflow and list); the dispatches are the user's | stress.yaml, stress/README.md, RELEASE.md |
| ST7 | `cxxmix` row | done; test stage: ok on linux (24 packages), Windows (8) and osx-arm64 without arrow; with arrow after sf it aborts on macOS (F23, not this lane's) | stress/local/cxxmix, smoke/cxxmix.R |
| ST8 | `rfront` row; unix bin/R under busybox sh | done on delta (row ok, both zigs; busybox: front ends, R CMD INSTALL, rscript-test.sh 75 of 75); test stage: Windows argument line fixed (D15), ok under busybox and MSYS2 sh | stress/local/rfront, smoke/rfront.R |
| ST9 | rstan's Windows smoke with `-std=gnu++17` (U-S6 a) | done; kappa: compiled and sampled with both zigs (test stage); expect `?` until a CI run id | smoke/rstan.R, packages.tsv |
| ST10 | os-arch in every row filter; the report names the zig binary | done | stress.R |
| ST11 | `autovars` row (N1) | done; kappa: tier 1 `#error` (N1, as designed), ok with `R_ZIG_PKG_BUILDER=make`. 2026-12-01 (final review REC-13): with b15-rzig's RV9 in the series, rzig build sends the package to make, and the row is ok (b15/lanes/langs/ev/test-kappa-r2/all-cf/rows.tsv: `autovars target g0 ? ok`) | stress/local/autovars, packages.tsv |
| ST12 | zig-arrow request to libs-zig-pixi | sent 2026-12-02 by the main session and acknowledged by libs-zig-pixi the same day (zig-arrow became its slice 4; chore-release-15/PLAN.md, ST12). Before: drafted (user approves): b15/lanes/stress/LIBS-MESSAGE.md. 2026-11-30, user: ST12 a, send it after integration, re-checked against the merged tree; the re-checked copy is b15/integration/merge-stress/handoff/LIBS-MESSAGE.md (its claims still hold on series 082: packages.tsv's arrow expects, Rcmd_environ's zig-libs-first PKG_CONFIG_PATH); the main session sends it (final review REC-15) | lane notes |
| ST13 | record the windows-11-arm runs on 73676a7 | done (findings F14) | this record |
| ST14 | README and records | done | stress/README.md, CXX-STDLIB.md, RELEASE.md, TODO.md, BACKLOG.md, devdocs README |
| b14-review:305 | `RZIG_SMOKE_CRAN=1` never run | run on delta (Tests) | - |
| review | R1 to R7 of the independent review | six fixed, R3 in part, none rejected outright; the conda leg re-run with the package's own cc-rs lines (F32) | "Review stage", D16 to D21 |

## Decisions

Each: the options, the choice, the reason, who, the date (2026-11-30
unless said). "Lane" means this lane's default within the user's
decision; each is easy to change.

Later in build 15 (b15-langs, the user's Q1 A to Q4 A, 2026-11-30;
`.github/devdocs/b15-langs/PLAN.md`): R's Rust lines are unconditional
on every OS, with the `R_ZIG_CARGO_*` opt-outs, cargo's linker included
on Windows, which replaces D1's Windows fallback (c), D3 (cc-rs's names
no longer default to the environment's `CC`, `CXX`, `AR`) and D4
(stress.R unsets nothing; R's line replaces conda-forge rust's), and
makes D16's Rust names moot; the cgo row passes `CXX` and no `-extar`
(rzig answers Go's `--print-prog-name=ar`), which replaces D11.

- **D1 (U-S2 b's gate, per OS).** (a) (b) everywhere; (b) (b) where the
  probe ran, (c) elsewhere; (c) (c) everywhere. Took (b): linux and
  macOS get cc-rs's `CC_/CXX_/AR_<target>` and cargo's
  `CARGO_TARGET_<TARGET>_LINKER`; Windows gets cc-rs's three only.
  Reason: the probe passed on linux-64 (delta: F1, F3) and osx-arm64
  (omicron: F3, F4); on Windows no windows-gnu Rust toolchain is in the
  suite (U-S1 a), so rustc's link through gcc.exe cannot be tested,
  which is U-S2's fallback (c). Lane, within the user's U-S2 b.
- **D2 (rust.zig's scope).** (a) drop `--target=<LLVM triple>` and
  macOS's `-arch` of R's platform (the scope's design); (b) the triple
  only. Took (b): zig accepts `-arch arm64` on a macOS compile and link
  (F4), and rustc's macOS link words go through as they are (tok-c and
  gifski-c on omicron); a rule for `-arch` would change nothing. A
  triple that names another platform stops the command with a message
  (exit 1; zig could not parse it either). Lane.
- **D3 (cc-rs's variables and a user's CC).** (a) `CC_<target>` defaults
  to R's zig-cc; (b) to the environment's `CC` when set, else zig-cc
  (helpers `R_ZIG_RUST_<TOOL>_DEFAULT`). Took (b): cc-rs reads
  `CC_<target>` before `CC`, so (a) would override a user's `CC` that
  cc-rs honours today. The same for CXX and AR. Cargo's linker has no
  generic variable: its default is R's zig-cc unless set. Lane.
- **D4 (the stress env's cargo linker).** conda-forge rust's linux
  activation sets `CARGO_TARGET_<T>_LINKER` to conda's gcc (F11), which
  R's default leaves alone. stress.R unsets every
  `CARGO_TARGET_*_LINKER` for its children, so the rows test R's default
  (critic 1.2). Not taken: a row env per variable (the env column cannot
  unset one). Lane.
- **D5 (new rows' expects).** `?` until a run with a run id (b13-stress
  D8's rule), also autovars, whose scope said `ok`: it fails today by
  design (N1) and passes once RV9 is in; the first run sets it. Lane.
- **D6 (rstan on Windows).** The smoke changed (U-S6 a), so the old
  `windows=fail-package` would mark a good run unexpected and fail the
  strict gate: `windows=?` until a Windows run, then `ok` with its id.
  Lane.
- **D7 (the release gate).** U-S5 a's three strict dispatches plus
  critic gap 3: five dispatches, written against the inputs after
  integration (the native-default lane's `msys_tools`, ND-7): 1
  conda-forge zig both distributions strict with libs smoke; 2 upstream
  zig tree strict; 3 `variant=full` strict; 4 `variant=openblas` strict
  (six runners once the blas lane's OB-5 lands, else five); 5 Windows
  `msys_tools=true` report-only. The list lives in stress/README.md
  ("The release gate"); RELEASE.md's "Before" 1 points to it. Lane, from
  the user's U-S5 a. (2026-12-03: five runners. OB-5 is withdrawn from
  build 15, b15-blas OB5-R2 c; see the dated note under "Two texts
  changed at the merge".)
- **D8 (which zig, ST10).** (a) `ZIG_BIN`, else `Sys.which("zig")` (the
  scope); (b) rzig's own answer, `RZIG_PRINT_ARGV=1 <CC> --version`'s
  first word, falling back to (a). Took (b): rzig's lookup order puts
  `R_ZIG_TOOLCHAIN_ENV`'s, the compilers group's and R's env's zig before
  PATH (find_zig.zig), so (a) can name a zig that did not run. Lane.
- **D9 (the unwinder's scope, ST3).** An image link as cfguard.wanted
  defines it (an `-o`, no `-c/-S/-E/-M/-MM`, no `-r`): DLLs and
  programs, as D9 a says; C commands only (`g++.exe` links get libunwind
  with libc++ from zig); not under `-nostdlib`/`-nodefaultlibs`; not
  when the caller has `-lunwind`; after `windows.libs`, so no `-L`
  directory's libunwind.a takes it. Lane, from the user's D9 a.
- **D10 (libs smoke).** The workflow passes `--libs-smoke` on Windows
  legs only; stress.R keeps the option for any OS. Lane (scope ST6).
- **D11 (cgo's archiver).** Go's c-archive mode runs `ar` from PATH
  unless `-extar` names one; the Makevars passes R's `AR` (zig-ar):
  delta has no `ar` on PATH, and one toolchain. Lane.

Test stage (2026-11-30): four defects of this lane's work, each fixed in
the worktree and re-run (section "Test stage").

- **D12 (rustc's linux-aarch64 link word, F19).** (a) rust.zig drops
  `-Wl,--fix-cortex-a53-843419`; (b) keep cargo's own linker on
  linux-aarch64 (conda's gcc or the host's `cc`: two toolchains there);
  (c) pass it to zig in another spelling (zig's linker front end has no
  such option). Took (a): the word reaches only cargo's links of build
  scripts and proc-macros, programs run once on the build machine; R's
  link of the package's shared object never had it. Lane.
- **D13 (ar's dash form, F20).** (a) ar.zig reads an operation given one
  dash word per letter (`-q -c -s`, Go's `-extar` call); (b) cgo's
  Makevars drops `-extar` (Go then runs `ar` from PATH: Xcode's on macOS,
  none on delta); (c) a wrapper script in the row. Took (a): D11's one
  toolchain stays, and the stray `-c` file goes for every caller of that
  form. ar.zig is not in this lane's file list (integration notes). Lane.
- **D14 (gifski under make -j, F21).** (a) the row's env gets
  `MAKEFLAGS=-j1`, as protolite's; (b) the same for Windows only (the env
  column has no per-OS form); (c) patch gifski's Makevars.win. Took (a):
  on linux and macOS cargo runs its own `-j 2`, the C part is one file.
  Lane.
- **D15 (rfront's argument line, F22).** (a) the separator as
  `intToUtf8(124L)`, no `"` or `|` in the `-e` text; (b) that line runs
  `bin${R_ARCH_BIN}/Rscript` (it then no longer tests the `bin/` front
  end). Took (a). Also: cxxmix's macOS listing runs `/usr/sbin/lsof` by
  path (stress.R's narrowed PATH has no /usr/sbin; the listing was empty
  on omicron). Lane.

Review stage (2026-11-30): an independent review of the diff, seven
findings (R1 to R7, section "Review stage"); six fixed, R3 fixed in
part (D20).

- **D16 (the conda leg's Rust names, R1, F32).** (a) the `--conda` block's
  `mine` list also takes every `CC_/CXX_/AR_<lowercase target>` and
  `R_ZIG_RUST_*` name, and the existing filter unsets those whose value
  is under the tree's R_HOME (the review's fix); (b) the exact names from
  build.zig's `rustTargets` (the six-platform table copied into R); (c)
  unset every such name whatever its value (it would drop a user's own
  setting). Took (a): no second table, and a value that is not the
  tree's stays, as for the CMake and CA-bundle names. Lane.
- **D17 (the conda leg's go, R2, F33).** (a) stress.R writes a sysdep's
  spec from a small map, `go = { version = "*", build = "nocgo*" }`, as
  pixi.toml's stress feature; (b) a build spec word in packages.tsv's
  sysdeps column (a format change for one row); (c) leave `"*"`. Took
  (a). Lane.
- **D18 (the report's zig as a command, R6, F34).** The zig is what rzig's
  dry run prints first: one path, or find_zig's three words `python3 -m
  ziglang`; the report names the command and runs it with `version`.
  Lane.
- **D19 (cxxmix's list, R5).** (a) say what the smoke does: a fixed list
  of 25 C++, Rust and Go packages (cxxmix.R's `pkgs`), those the run
  installed; (b) build the list from packages.tsv's C++ groups and their
  installed dependencies (more packages in one process: a new test, to
  re-run on five hosts). Took (a): the scope's ST7 design names the list,
  and the code follows it; (b) stays a possible extension (DESeq2,
  StanHeaders, fst and the other C++ rows are not loaded together today).
  Lane.
- **D20 (the gate list and other lanes' inputs, R3).** The list is written
  for the integrated tree (DECISIONS: plan against ND-7's default and its
  `msys_tools`); both inputs exist in their lanes' worktrees (V: `git
  diff` of wt/b15-native's stress.yaml adds `msys_tools` and removes
  `native_tools` and `msys_from_tree`; wt/b15-blas's removes the
  windows-11-arm openblas stop). So dispatch 5 and "the default since
  build 15" stay; dispatch 4's comment, which promised a five-runner
  fallback the command does not have, now says windows-11-arm needs
  OB-5. Integration checks the commands against the merged stress.yaml
  (integration notes). Lane.
- **D21 (a tool named in a dated record, R7).** CXX-STDLIB.md's
  heading and sentence of 2026-11-18 now say "a default, not the user's"
  (DECISIONS: records name the person or "a default", no tool; the text
  predates this lane, the file is in its docs commit). Other tracked
  files that do are not this lane's (V, `git grep -i`, 2026-11-30): 65 lines
  in 9 records (feat-winarm-gaps/PLAN.md 33, feat-linux-libstdcxx/PLAN.md
  16, feat-zig-pkg-build/consolidation/FINDINGS.md 10, six with one
  each), and the build path in the debug strings of
  zigbuild/tools/rzig/testdata/win-syms.o: a note for the docs lane.
  Lane.

## Findings

- **F1 (V)** delta (linux-64) has no host C compiler (`which cc c++ gcc`:
  none). tok with cargo's defaults: "esaxx-rs@0.1.10: Compiler family
  detection failed ... failed to find tool "c++"" (run r1). With R's
  compilers by hand it went further, then F2 (run p1). With build.zig's
  `rustEnv` and rust.zig: ok (run r2, conda-forge zig; r3-up, upstream
  zig). gifski (pure Rust) and cgo: ok in every run.
- **F2 (V)** zig refuses cc-rs's triples: linux, "unable to parse target
  query 'x86_64-unknown-linux-gnu': UnknownOperatingSystem" (delta, p1);
  macOS, "unknown architecture: 'arm64'" for
  `--target=arm64-apple-macosx` (omicron). cc-rs 1.2.62 (tok's vendor)
  passes `--target=<llvm_target>` to any clang-family compiler from its
  table (lib.rs:2311-2312, target/generated.rs): x86_64-unknown-linux-gnu,
  arm64-apple-macosx, x86_64-pc-windows-gnu (gnullvm maps to gnu).
- **F3 (V)** rzig as cargo's linker: linux-64 (gifski:linker in p1, and
  every r2/r3-up run: the "archive-*" entries the report lists are the
  `.rlib` inputs archives.zig copies), osx-arm64 (omicron, build 13's
  rzig behind a wrapper that drops only the triple: tok-c and gifski-c
  build and their smokes pass; 26 build-script links with `-arch arm64`
  kept). rustc's macOS link words: `-arch arm64`,
  `-mmacosx-version-min=11.0.0`, `-nodefaultlibs -lSystem -lm`,
  `-Wl,-dead_strip`.
- **F4 (V)** zig 0.17.1 (conda-forge, build 13's env on omicron) accepts
  `-arch arm64` on a compile and on a link; `--target=arm64-apple-macosx`
  fails (F2).
- **F5 (V)** ST3 on delta, through rzig's own Windows argv
  (`RZIG_OS=windows RZIG_PRINT_ARGV=1 zig-cc ...`, run with the target's
  `-target`): a C file calling gifski's API, linked as a DLL with
  r-windows' gifski-1.32.0-clang-x86_64 and -clang-aarch64 libgifski.a
  and gifski's Makevars.win libraries: without `-lunwind`, 9 undefined
  (`_GCC_specific_handler`, `_Unwind_GetDataRelBase`,
  `_Unwind_GetIPInfo`, `_Unwind_GetLanguageSpecificData`,
  `_Unwind_GetRegionStart`, `_Unwind_GetTextRelBase`, `_Unwind_Resume`,
  `_Unwind_SetGR`, `_Unwind_SetIP`), both arches, as on kappa in
  2026-10; with rzig's `-lunwind`, both link. A plain C DLL (puts) with
  and without it: the same 23 imported functions from the same 5 DLLs
  (x86_64, GNU objdump -p; objdump has no aarch64 PE support here).
- **F6 (V)** linux-64 `.so` files (r2): tok.so and gifski.so need only
  libR, libm, libc, ld-linux, libpthread, libdl: their Makevars link the
  crate's archive alone, so `-lgcc_s`/`-lstdc++` from rustc's
  native-static-libs never reach the link, and their `_Unwind_*` (12, 14)
  and C++ runtime symbols (7, 2) bind at load to the libgcc_s and
  libstdc++ that libR.so loads. Highest GLIBC symbol version 2.17 (the
  floor). cgo.so: `FLAGS STATIC_TLS`, `FLAGS_1 NODELETE`, GLIBC up to
  2.3.2.
- **F7 (V)** tok's error path is a Rust panic ("called `Result::unwrap()`
  on an `Err` value") that extendr catches and turns into an R error, on
  linux-64 (both zigs) and osx-arm64: Rust unwinding through code rzig
  linked works there. gifski's is an error code (`Failed gifski_finish`).
- **F8 (V)** Under R CMD INSTALL on linux, R and Rscript are not on PATH:
  rfront's configure got "R: not found" and "Rscript: not found" from
  dash, and from busybox sh's front end. CRAN's form,
  `"${R_HOME}/bin/R"`, works. Recorded by the row, not checked.
- **F9 (V)** `Rscript -e expr --args a b` passes `--args` itself as the
  first trailing argument (rfront's first run, r2); CRAN's form has no
  `--args` after `-e`. The row's configure was corrected.
- **F10 (V)** busybox 1.37.0 (delta's) as sh: `busybox sh bin/R
  --version`, `busybox sh lib/R/bin/R RHOME`, `R CMD config CC`, `R CMD
  INSTALL` of rfront with PATH's `sh` a busybox link (R's `exec sh
  .../Rcmd`), and rscript-test.sh with `SH` that link: 75 passed, 0
  failed (r-base 4.6.2 from `pixi exec`, as build-r's step). Closes
  b14-review's "Not verified: busybox sh for bin/R" (PLAN.md:387-389):
  the earlier failure was the relative `SH` (the scope's I).
- **F11 (V)** conda-forge rust 1.100.0 on linux-64 brings gcc_impl
  15.3.0 (`x86_64-conda-linux-gnu-cc` only, no g++) and libsanitizer;
  its activation sets only
  `CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="x86_64-conda-linux-gnu-cc"`.
  On osx-arm64 it brings no compiler and no activation (omicron).
  conda-forge go 1.27.4's nocgo builds have no dependencies and no
  activation; cgo works with them (CGO_ENABLED=1 in the Makevars).
- **F12 (V)** macOS tok.so (osx-arm64, omicron) in both probes (cargo's
  defaults with Apple's clang, and rzig): no undefined `std::__1`
  symbols (esaxx's code is inlined), 6 undefined `__cxa_*`/`__gxx_*`
  bound at load (`-undefined dynamic_lookup`); `otool -L`: libR and
  libSystem (gifski: also libresolv).
- **F13 (V)** cgo: Go builds `runtime/cgo` and the package's cgo code
  with rzig as `CC` (132 traced zig-cc lines in cgo.log on delta, R's
  own compile and link included; Go adds `-m64 -pthread
  -fno-caret-diagnostics -Qunused-arguments -Wl,--no-gc-sections
  -fmessage-length=0 -ffile-prefix-map=... -gno-record-gcc-switches`, all
  taken by zig), and zig-ar takes Go's `-extar` call (`-q -c -s`): the
  archive built and linked. That Go's `cgo -dynimport` link also went
  through rzig is inferred (I): no other C compiler is on delta.
- **F14 (A, ST13)** windows-11-arm on 73676a7, tree, native tools,
  trace, all rows: 46319790928 (conda-forge zig) and 46319793297
  (upstream zig 0.17.1, `build/zig-upstream/ziglang-0.17.1-win-arm64/
  ziglang/zig.exe` in the trace): 43 ok, arrow at its link (`machine type
  x64 conflicts with arm64`, expect fail-package), rstan (expect), 0
  unexpected, 127 dependencies ok (T/st46319790928, T/st46319793297
  report.md). They show F-C9 and F-C11's fixes on arm64 (arrow passes
  nixlibs.R's checksum). Both reports said only "zig 0.17.1": ST10.
- **F15 (I)** Rust from source on Windows stays untested: conda-forge's
  Windows rustc is an MSVC host with no windows-gnu or gnullvm std, and
  the runners' rustup is the host's, not r-zig's (U-S1 a).

## Tests

Lock: 0b512c3435b4 → **3e8d3cdbbc30** (`pixi lock` on delta, pixi
0.84.2): only the stress env changed: go 1.27.4 nocgo on all six
platforms; rust 1.100.0 and its rust-std on linux-64, linux-aarch64,
osx-64, osx-arm64; gcc_impl and libsanitizer 15.3.0 on the two linux
platforms. Every delta run used 3e8d3cdbbc30.

| host | what | result |
|---|---|---|
| delta | `pixi lock`; the per-env diff | stress env only (above) |
| delta | `zig fmt --check build.zig zigbuild/` | ok |
| delta | rzig unit tests, `zig build test` in zigbuild/tools/rzig, conda-forge zig 0.17.1 and upstream zig 0.17.1 | 254 of 254, each |
| delta | `pixi run rzig-test` (units, fetch.zig, check-test.sh, link-objects-test.sh), both zigs | rc 0, rc 0 |
| delta | `pixi run build`, `pixi run verify-tree` (with the new Rust check) | ok; "Rust verified: lib/R/etc/Renviron makes R's compilers cc-rs's for x86_64_unknown_linux_gnu, and R's C compiler cargo's linker" |
| delta | stress r1 (before rustEnv): gifski tok cgo, conda-forge zig | gifski ok, cgo ok, tok install-failed (F1) |
| delta | probe p1 (STRESS_TSV copy): tok with CC_/CXX_/AR_ by hand; tok:linker, gifski:linker with cargo's linker too | tok, tok:linker: F2; gifski:linker ok |
| delta | stress r2 (rustEnv, rust.zig): rfront gifski tok cgo, conda-forge zig | 3 ok, rfront smoke-failed (F9, fixed) |
| delta | stress r3-up, upstream zig, `--strict`: tinyjobs rfront gifski tok cgo cxxmix | 6 of 6 ok, 0 unexpected, exit 0; report: "zig 0.17.1 (`.../zig-upstream/ziglang-0.17.1-linux-64/ziglang/zig`)" |
| delta | cxxmix after a C++ subset (Rcpp RcppArmadillo stringi V8 protolite textshaping ragg magick qs2), conda-forge zig, `--resume` into r3-up | 9 of 10 ok; protolite install-failed ('bitset' file not found), then ok alone with cxxmix (F16); cxxmix ok: F17 |
| delta | ST3 cross-links (F5) | as F5 |
| delta | `.so` inspection (F6) | as F6 |
| delta | busybox front ends and rscript-test.sh (F10) | as F10 |
| delta | `RZIG_SMOKE_CRAN=1 pixi run rzig-test dist/slim/R-4.6.2-zig` (b14-review:305) | rc 0: 254 units, fetch 5 of 5, check-test 67 of 67, link objects ok, "ok: CRAN Rcpp, data.table, quadprog from source through rzig" |
| delta | strict both ways: r3-up `--strict` (0 unexpected), and a STRESS_TSV copy with tinyjobs' expect `fail-package` | exit 0; exit 1 ("Unexpected (!): 1") |
| delta | ST10's filters for the six platforms (stress.R's own code over packages.tsv); `stress --sysdeps`, `--list`, `--list g5` on linux-64 | 51 rows on linux and macos-aarch64, 50 elsewhere; arrow:source's cmake now reaches macos-aarch64's sysdeps (the old os-only filter gave none); --sysdeps lists go and rust; g5: gifski, tok, cgo |
| delta | actionlint stress.yaml; shellcheck -S warning verify-tree.sh, rfront's configure scripts; `sh -n`, `bash -n`; R `parse()` of stress.R, smoke/*.R, local/*/R/*.R; ASCII of smoke files and packages.tsv | actionlint 0; shellcheck: verify-tree.sh's 4 warnings are HEAD's 4 (lines outside this change), configure scripts clean; parse ok; ASCII ok |
| delta, docker linux/arm64 (qemu 9.2) | build 13's r-zig from universe (conda dist) with this lane's rzig (cross-built, ReleaseSafe) and the Rust Renviron lines; stress.R: cgo gifski rfront tok | cgo ok (2.5 min), rfront ok; gifski and tok install-failed at `tar xf vendor.tar.xz` ("Cannot open: Invalid argument" for every member): ubuntu 24.04's GNU tar under qemu-user, before any compile (F18) |
| omicron (osx-arm64) | build 13's r-zig-slim + r-zig-toolchain, conda-forge rust, offline tarballs: tok and gifski with cargo's defaults (a), with rzig by hand dropping triple and -arch (b), dropping the triple only (c); smokes | a, b, c: install rc 0, smokes TRUE (F3, F4, F7, F12) |

Evidence archive: b15/lanes/stress/delta/b15-stress-evidence.tgz (the
runs' reports and logs, the chains, probe.tsv, strict.tsv, the arm64
run) and b15/lanes/stress/omicron/ (the macOS probe's scripts and logs).
Remote scratch removed (delta ~/rz/b15-stress*, omicron ~/rz-b15-stress
and ~/.pixi/detached-b15-stress).

Not run at this stage, all since run in the test stage below (kappa's
ST2 Windows gifski, ST3 end to end, ST7, ST8, ST9 and ST11 rows;
omicron-rosetta; the linux-64 full upstream run), so this list is
superseded: what stays unrun is in "Test stage" (CI-only legs, the CI
dispatches).

## Later findings

- **F16 (V)** protolite's "'bitset' file not found" (absl's hash.h) in
  the C++ subset run was this lane's own overlap: a second
  `pixi run -e stress stress` (the strict check) started its
  `compile-tree` task, which copies the toolchain groups into the compile
  tree again, while protolite compiled from it (protolite.log 22:08:09,
  the other run's log 22:08:39). Alone, protolite and cxxmix: ok. Two
  stress runs from one checkout must not overlap (the compile tree is
  shared); the README's "Run it locally" says the task makes it on every
  run.
- **F17 (V)** cxxmix on linux-64 with 13 packages loaded in one R
  (Rcpp, RcppArmadillo, RcppParallel, V8, protolite, stringi, magick,
  textshaping, ragg, qs2, tok, gifski, cgo; built by both zigs, one
  library): every error path an R error (magick, V8, protolite,
  RcppArmadillo, stringi, tok's Rust panic, gifski), ragg's text through
  textshaping ok, `/proc/self/maps`: one libstdc++ (the tree's
  lib/libstdc++.so.6), no libc++; gc and R's exit ok.
- **F18 (I)** linux-aarch64 under qemu-user: Go's runtime, cgo and rzig
  work (cgo ok); the Rust rows stop at GNU tar's extraction under
  emulation, so they stay CI-only there (ubuntu-24.04-arm, the gate).
  Test stage: V, and the rows do run there with bsdtar (F29), which found
  F19.

## Test stage (2026-11-30)

Every done item's test plan on its hosts, at lock **3e8d3cdbbc30**
(delta, omicron osx-arm64 and kappa: `pixi lock --check` "already
up-to-date"). omicron-rosetta: a copy with `platforms = ["osx-64"]`,
re-solved to bb413cb01421 in that scratch copy only. linux/arm64: a
docker container on delta (qemu-user), its own manifest: build 13's
r-zig-slim and r-zig-toolchain from universe plus the stress sysdeps,
with this lane's rzig cross-built from the worktree
(`-Dtarget=aarch64-linux-gnu.2.17`) and build.zig's Rust lines (delta's
linux-64 etc/Renviron lines with aarch64's target) put into etc/Renviron
after the CMake lines. omicron's trees were under `~/.pixi/rz-b15-stress`
(LuLu lets binaries there reach CRAN, chore-release-11 finding 11).
kappa's runs held the heavy lock.

The stage found four defects in this lane's work (F19 to F22), fixed in
the worktree (D12 to D15) and re-run, and recorded six that are not
this lane's (F23 to F28).

### Fixes and their re-runs

| finding | fix | re-run, result |
|---|---|---|
| F19 linux-aarch64 build scripts | D12, rust.zig | docker linux/arm64, `--strict`: gifski with upstream zig ok; gifski, tok and cxxmix with conda-forge's zig ok |
| F20 macOS cgo with conda-forge's zig | D13, ar.zig | omicron, rebuilt tree: `cgo rfront gifski` (conda-forge zig, `--strict`) 3 ok; cgo with `DEVELOPER_DIR=/nonexistent` ok; cgo with upstream zig ok; no `-c` file in any run |
| F21 gifski on Windows | D14, packages.tsv | kappa: upstream zig and native tools, and conda-forge zig and MSYS2 tools: ok both |
| F22 rfront on Windows | D15, rfront's configure(.win) | kappa: ok under busybox sh and MSYS2 sh |
| cxxmix's macOS listing empty | D15 (lsof by path) | omicron: lists the stress env's libc++.1.0.dylib |

rzig's unit tests after D12 and D13: `zig build test` 255 of 255 with
conda-forge's and upstream zig 0.17.1 (delta), and `pixi run rzig-test`
255 of 255 on omicron. D12 and D13 change nothing on Windows (ar.zig's
rule is macOS's; rustc gives the cortex word only on linux-aarch64), so
kappa's runs, made before them, stand for the final code there.

### Results

| item | host | command | result |
|---|---|---|---|
| all | delta | `pixi lock --check`; `pixi install` default, stress, pkg; `pixi run zig fmt --check build.zig zigbuild/` | up to date; ok; ok |
| ST3, ST4 units | delta | `pixi run rzig-test`, conda-forge zig and `ZIG_BIN=<fetch-zig>` | rc 0 both: 254/254 units, fetch 5/5, check-test 67/67, link objects ok (before D12/D13; 255 after) |
| units | omicron, omicron-rosetta, kappa | `pixi run rzig-test` | osx-arm64 254/254 both zigs (255 after D12/D13); osx-64 254/254; win-64 224/254 (30 skipped), fetch 5/5 |
| build | delta | `pixi run build`, `verify-tree`, `toolchain`, `verify-toolchain` | ok; "Rust verified: lib/R/etc/Renviron makes R's compilers cc-rs's for x86_64_unknown_linux_gnu, and R's C compiler cargo's linker" |
| build | omicron, omicron-rosetta | the same | ok; Rust verified for aarch64_apple_darwin and x86_64_apple_darwin |
| build | kappa | the same | build ok; verify-tree: "Rust verified: Library/lib/R/etc/Rcmd_environ makes R's compilers cc-rs's for x86_64_pc_windows_gnullvm", then rc 1 on an unrelated check (F27); toolchain: first try lost CMake's download (`HttpConnectionClosing`), second ok; verify-toolchain ok |
| conda | delta | `pixi run -e pkg conda-package` | 7 outputs (number 14), the recipe's tests pass |
| b14-review:305 | delta | `RZIG_SMOKE_CRAN=1 pixi run rzig-test dist/slim/R-4.6.2-zig` | rc 0, "ok: CRAN Rcpp, data.table, quadprog from source through rzig" |
| rzig | delta | `pixi run contract` | "Contract test passed (slim/linux)" |
| ST1 (and ST2, ST4, ST5, ST7, ST8 in it) | delta | `ZIG_BIN=<upstream> pixi run -e stress stress --jobs=10 --trace --strict all` | 49 ok; nloptr (!) install-failed (F25), lme4 (!) skipped for it; exit 1 for those two only; new rows ok; cxxmix: 24 packages in one R, every error path an R error, one libstdc++, no libc++; report: "zig 0.17.1 (`.../zig-upstream/ziglang-0.17.1-linux-64/ziglang/zig`)" |
| the same, conda-forge zig | delta | `pixi run -e stress stress --jobs=10 --trace --strict all` | the same as the upstream run: 49 ok, nloptr (!) and lme4 (!) only (F25), exit 1; new rows ok; cxxmix 24 packages, one libstdc++, no libc++; report: "zig 0.17.1 (`.../.pixi/envs/stress/bin/zig`)" |
| ST2 conda | delta | `stress.R --conda --strict tinyjobs rfront gifski tok cgo cxxmix` (dist/conda) | 6 of 6 ok, 0 unexpected; the report names the conda env's zig and r-zig-slim-4.6.2-h3e03716_14. But cc-rs ran the dev tree's zig-cc and zig-cxx there, not the conda package's (F32, review stage): this run did not test the package's Rust lines; re-run after D16 in "Review stage" |
| ST4 | delta | tok installed in place, its cargo target kept (F30) | cc-rs read `CXX_x86_64_unknown_linux_gnu = Some(.../zig-cxx)`; every build script linked by LLD with zig's clang |
| ST2 | delta | readelf/nm/objdump of up-all's gifski.so, tok.so, cgo.so | as F6, with upstream zig: no libstdc++/libgcc_s NEEDED, 14 and 12 `_Unwind_*` undefined, GLIBC at most 2.17; cgo.so STATIC_TLS, NODELETE |
| ST8 | delta | busybox 1.37 sh: `bin/R --version`, `lib/R/bin/R RHOME`, `R CMD config CC`, `R CMD INSTALL` rfront (PATH's sh busybox), rscript-test.sh with `SH` busybox | all rc 0; rscript-test 75 passed, 0 failed |
| ST6 | delta | `--strict tinyjobs`; the same with a STRESS_TSV whose tinyjobs expects fail-package | exit 0; exit 1, "Unexpected (!): 1" |
| ST10 | delta, omicron | the row filters over packages.tsv for six platforms; `--list g5`; `--sysdeps all`; omicron `--sysdeps arrow:source` | 51 rows on linux and macos-aarch64, 50 elsewhere; arrow:source's cmake on macos-aarch64 (the os-only filter gave none); g5 = gifski tok cgo (windows: gifski cgo); go and rust listed; omicron: cmake |
| ST6 lint | delta, gamma | actionlint; shellcheck -S warning; `sh -n`, `bash -n`; R `parse()`; ASCII | actionlint 0; shellcheck: verify-tree.sh's 4 warnings are HEAD's 4 (moved by 38 lines), configure scripts clean; ok; ok; ASCII (grep -P on gamma) |
| ST1, ST2, ST4, ST5, ST7, ST8 | omicron osx-arm64 | upstream zig, `--strict all` | 50 ok, cxxmix smoke-failed (crash, F23), 0 unexpected, exit 0; gifski, tok, cgo, rfront ok; nloptr ok through the host's c++ (F25) |
| ST2, ST5, ST7 | omicron | conda-forge zig: tinyjobs rfront gifski tok cgo and a C++ set (Rcpp RcppArmadillo V8 protolite magick stringi textshaping ragg qs2 sf) cxxmix | 15 ok, cgo install-failed (F20, fixed: above); cxxmix ok with 14 packages (sf's conda libc++ loaded, no arrow) |
| ST4 | omicron | `DEVELOPER_DIR=/nonexistent` (no Xcode tools): gifski tok cgo | tok ok (cc-rs and cargo's linker are rzig; nothing of Xcode's ran); gifski `-lresolv` not found (F26); cgo F20, ok after D13 |
| ST1 | omicron-rosetta osx-64 | upstream zig, `--strict --skip=heavy` | 48 ok, 0 unexpected, exit 0 (59 min under Rosetta): gifski, tok, cgo, rfront ok; cxxmix ok with 23 packages, arrow after sf among them; lme4 and nloptr ok through the host's AppleClang (F25); its tree had the pre-D13 rzig, so cgo (upstream zig) left a `-c` file (F20) |
| ST1, ST2, ST5, ST8 | docker linux/arm64 | upstream zig, `--strict g0 g3 gifski cgo` (bsdtar as tar, F29) | 17 ok; hdf5r (!) `patch: not found` (F28, the container); gifski F19 |
| ST2, ST5, ST8 | docker linux/arm64 | conda-forge zig: rfront cgo tok | rfront ok, cgo ok (4.5 min), tok F19 |
| F19 re-run | docker linux/arm64 | after D12: gifski (upstream zig); gifski tok cxxmix (conda-forge zig), timeouts raised to 120 min in a STRESS_TSV copy for emulation | gifski ok (13 min); then gifski ok (14 min), tok ok (23 min: cc-rs's C and C++ and every build script through rzig on aarch64), cxxmix ok (one libstdc++, no libc++); 0 unexpected, exit 0 |
| ST2, ST3, ST5, ST7, ST8, ST9, ST11 | kappa win-64 | conda-forge zig, MSYS2 tools (the tree's default at 73676a7), `--strict`: tinyjobs rfront autovars curl magick gifski cgo Rcpp RcppArmadillo stringi V8 rstan cxxmix | 10 ok; gifski F21, rfront F22 (both fixed: below), autovars install-failed `#error "STEM: ..."` (N1, as designed); rstan ok (the model compiled with gnu++17 and sampled: ST9); cgo ok (Go's `-extar` zig-ar.exe); cxxmix ok (8 packages, 114 modules, no libc++/libstdc++/libgcc_s/libunwind DLL); exit 0 |
| ST11 | kappa | `R_ZIG_PKG_BUILDER=make`: autovars | ok (make keeps `$($*-CPPFLAGS)`) |
| ST2, ST3, ST5, ST7, ST8, ST9 | kappa | upstream zig, `--native-tools --strict`: tinyjobs rfront autovars gifski cgo magick rstan cxxmix (after D14, D15) | 7 ok, autovars (N1); gifski's link has rzig's `-lunwind`, its log names no msvcrt; cxxmix ok (Rcpp RcppParallel magick rstan gifski cgo; 103 modules, no C++ runtime DLL); exit 0 |
| ST2, ST8 | kappa | conda-forge zig, MSYS2 tools: gifski rfront (after D14, D15) | 2 ok |
| ST8 | kappa | rfront's lines | the first three arguments unchanged under both shells; `/c/d` became `c:/d` (busybox) and `C:/d` (MSYS2); bare `R RHOME` answered (R.bat's 8.3 path), bare `Rscript` too |
| ST3 | kappa | rzig's zig argv for a conftest program, 20 links with and without its trailing `-lunwind` (zig's cache warm); a plain C DLL linked both ways | 4059 ms and 4012 ms (about 1%); both DLLs 218112 bytes, the same imports from 5 DLLs (rzig's `objdump -p`) |
| final | delta | after every fix: fmt, rzig-test both zigs, build, verify-tree, `RZIG_SMOKE_CRAN=1` rzig-test, `--strict g0 g5 cxxmix` with each zig | fmt ok; rzig-test 255/255 units, fetch 5/5, check-test 67/67 with each zig; build ok; verify-tree: the Rust line verified, then F27 (the user library appeared on delta at 22:46; the 22:29 build had passed); `RZIG_SMOKE_CRAN=1` rc 0; `g0 g5 cxxmix` 6 of 6 ok, 0 unexpected, with each zig |

CI-only, not run here: ubuntu-24.04-arm (real arm64: the Rust rows with
D12), macos-15-intel, windows-11-arm (gifski's clang-aarch64 bundle,
Go's windows/arm64 cgo, rstan), and the release gate's five dispatches
(stress/README.md, including critic gap 3's variant=full and
variant=openblas). The user dispatches them.

Not run, with the reason: Rust from source on Windows and tok there
(U-S1 a); a conda distribution on macOS or Windows (the scope names
delta's); kappa's 73676a7 timings of `tinyjobs curl` (no 73676a7 tree
there; ST3's cost measured directly instead).

### Findings of the test stage

- **F19 (V)** linux-aarch64: rustc links every build script with
  `-Wl,--fix-cortex-a53-843419`, and zig's linker refuses it
  ("error: unsupported linker arg: --fix-cortex-a53-843419"), so with
  rzig as cargo's linker (ST4) gifski (upstream zig) and tok (conda-forge
  zig) stopped at their first build script (docker linux/arm64,
  arm/run-up and run-cf). The probe had run linux-64 and osx-arm64 only.
  Fixed by D12; gifski and tok ok after it (both zigs).
- **F20 (V)** macOS: rzig's ar rule (conda-forge zig's `ar` cannot create
  an archive, ar.zig) read Go's `-q -c -s <archive> <objects>` with `-c`
  as the archive: it seeded a file named `-c` in the Go package's
  directory and left the real archive missing, so cgo failed with
  conda-forge's zig ("ar: error: unable to open
  '.../b001/exe/a.out.a': No such file or directory": omicron cf-sel and
  noclt), and the upstream run left a stray `-c` (up-all's
  src/cgo/src/go/-c). Fixed by D13 (unit test: `-q -c -s` and `-t -v`).
- **F21 (V)** Windows: gifski's Makevars.win adds `clean winlibs` to
  `all`, so under the runner's `make -j8` the DLL linked while
  winlibs.R was still downloading the bundle: "unable to find dynamic
  system library gifski", and winlibs.R's `[1] TRUE` after it (kappa w1).
  Fixed by D14.
- **F22 (V)** Windows: R's `bin/Rscript.exe` runs `bin/x64/Rscript.exe`
  through cmd.exe (R's src/gnuwin32/front-ends/rcmdfn.c, PROCESS_CMD:
  `\"`-escaped arguments, `system()`), so the `"|"` in rfront's `-e`
  became a pipe ("'\")"' is not recognized as an internal or external
  command"), the args line was empty and the smoke FALSE (kappa w1).
  R's own behaviour, CRAN's R the same (I). Fixed by D15.
- **F23 (V)** osx-arm64, one process: arrow (built by rzig: zig's static
  libc++ with weak definitions, plus arrow's prebuilt libarrow) aborts in
  its static initializer (`default_memory_pool` -> `~basic_ostringstream`
  -> `std::locale::~locale` in libc++.1.0.dylib: "pointer being freed was
  not allocated") when conda-forge's libc++.1.0.dylib is already loaded:
  after sf, terra, gdalraster, s2 or magick (their conda libraries link
  it), not after Rcpp, RcppParallel or V8; arrow first, then sf: ok
  (omicron, ~/Library/Logs/DiagnosticReports/R-2026-11-29-232629.ips,
  the repro matrix in b15/lanes/stress/test/omicron). cxxmix without
  arrow: 24 packages ok. osx-64 (Rosetta, upstream zig) did not abort:
  its cxxmix loaded arrow after sf (23 packages, ok). Not this lane's
  code: the macOS C++ runtime
  choice (CXX-STDLIB.md, zig's static libc++ in each package). Open for
  the user: a menu for the rzig owner (e.g. zig's libc++ symbols hidden in
  a package's dylib, or link conda's libc++ when R's env has it). The
  cxxmix row (expect `?`) shows it on osx-arm64 legs.
- **F24 (V)** macOS: magick's error from conda-forge's libMagick++ (a C++
  exception thrown in conda's libc++) reaches R as "c++ exception
  (unknown reason)", also with magick alone in a fresh R, on osx-arm64
  and osx-64; linux gives
  ImageMagick's message ("unable to open image ..."). The catch in
  magick.so (zig's libc++abi) does not match the type: no crash, the
  message is lost. Not this lane's (same owner as F23).
- **F25 (V)** nloptr 2.2.1 builds NLopt with cmake from
  `R CMD config CXX11`, defunct in R 4.6 (empty), so cmake looks for a
  C++ compiler on PATH: on omicron it took AppleClang 21 (/usr/bin/c++,
  a host compiler in a package's library; osx-64 the same); on delta,
  which has none,
  "No CMAKE_CXX_COMPILER could be found": nloptr (!) and lme4 (!) in
  both delta full runs. CI's runners have a c++ (I: the same leak there).
  Not this lane's; a fix candidate for the owner of R's CMake toolchain
  file (etc/r-zig.cmake): name R's compilers when CC/CXX are unset.
- **F26 (V)** macOS without Xcode's tools (`DEVELOPER_DIR=/nonexistent`):
  tok installs and passes its smoke (ST4: no host compiler needed);
  gifski's `-lresolv` is not found: zig ships no libresolv.tbd, and
  rzig's `-L<SDK>/usr/lib` needs the SDK (with it, gifski.so names
  /usr/lib/libresolv.9.dylib). Open (rzig): a stub, or the SDK as
  gifski's stated need.
- **F27 (V)** kappa's verify-tree: base.rdx names
  `C:/Users/admin/AppData/Local/R/win-64-zig/4.6`, the user library (an
  empty directory created at 23:02:34, during this build's window; its
  creator not found: I, another session's R). The same on delta: the
  final build (00:58) names `/home/luciorq/.local/share/R/linux-64-zig/4.6`,
  an empty directory that appeared at 22:46 on that shared host, where
  the 22:29 build had passed. So R's build keeps the user library's path
  in base.rdx whenever that directory exists (I: `.libPaths()`'s
  `.lib.loc`, set at start-up from R_LIBS_USER, saved with base's
  objects). CI's trees pass (no such directory on a runner). Not this
  lane's; for the build's owner: run the build's R with R_LIBS_USER set
  to a path that does not exist.
- **F28 (V)** hdf5r in the minimal ubuntu container: "patch: not found"
  (its Makevars patches its sources; r-zig's unix build-tools group has
  make only; delta and CI have /usr/bin/patch). An environment of the
  test, recorded; a unix `patch` in the build-tools group is the native
  lane's question.
- **F29 (V)** GNU tar 1.35 under qemu-user cannot extract gifski's
  vendor.tar.xz ("Cannot mkdir: Invalid argument"), the same file
  extracts in the same image under amd64, and libarchive's bsdtar
  extracts it under qemu: F18 is emulation's. With `tar` -> bsdtar in the
  container env, the Rust rows ran on linux-aarch64 (emulated) and found
  F19.
- **F30 (V)** cc-rs and cargo used R's tools on linux-64 (delta, tok in
  place, cargo target kept): esaxx-rs's build-script output
  `CXX_x86_64_unknown_linux_gnu = Some(.../bin/toolchain/zig-cxx)` and
  rzig's trace as `cargo:warning` lines; every build script's .comment
  "Linker: LLD 22.1.8" and zig's "clang version 22.1.8", no GCC.
- **F31 (V)** the busybox check installed stress/local/rfront in place
  (R CMD INSTALL leaves rfront.o, rfront.so and inst/rfront.txt), and the
  next stress run's copy carried them (up-all's rfront compiled nothing);
  cleaned and re-run (up-rerun, cf-rerun: rfront and gifski ok with each zig, rfront.c compiled). A git checkout
  has none.

Evidence: b15/lanes/stress/test/ (delta/, omicron/, kappa/: reports,
logs, chains, omicron's crash report and arrow matrix). Remote scratch
removed: delta ~/rz/b15-stress (33 GB, with the arm64 container's
files) and /tmp/b15st-*; omicron ~/.pixi/rz-b15-stress,
~/.pixi/detached-b15-stress and -x64, and the nine R crash reports of
these runs; kappa C:\Users\admin\rz-b15-stress. Left: the shared
caches (rzig's ~/.cache/r-zig and AppData\Local\r-zig, zig's).

## Review stage (2026-11-30)

An independent review of the diff against 73676a7 and the new files
(seven findings, R1 to R7 below, in its order), each checked here
against the code, then fixed or recorded. Lock **3e8d3cdbbc30** (delta:
`pixi lock --check` up to date). Nothing was rejected outright; R3's
"mark the ND-7 lines as conditional" was not taken (D20).

| review | claim | check here | verdict, action |
|---|---|---|---|
| R1 (medium) | the conda legs' cc-rs inherits the dev tree's `CC_/CXX_/AR_<target>` | build.zig `rustEnv` writes `${X-...}`; stress.R's `mine` had only the CMake and CA names; probe and A/B on delta (F32) | confirmed; D16; the conda leg re-run |
| R2 (low) | the conda workspace's `go = "*"` drops pixi.toml's nocgo spec | stress.R wrote `"%s = \"*\""` for every sysdep; a solve picks cgo builds on two platforms (F33) | confirmed; D17 |
| R3 (low) | the gate list assumes ND-7's `msys_tools`, native as default, and OB-5 | true for this tree alone; both are in their lanes' worktrees; dispatch 4's comment promised a fallback its command lacks | in part: dispatch 4's comment fixed, the rest kept for the integrated tree (D20), integration note |
| R4 (low) | the "Not run on kappa" paragraph contradicts the test stage | it predates the test stage | confirmed; marked superseded |
| R5 (low) | cxxmix's docs say it loads every C++, Rust and Go package of the run | cxxmix.R's `pkgs` is a fixed list of 25 | confirmed; D19 (README, the row's note, cxxmix.R's header, CXX-STDLIB.md) |
| R6 (low) | the report's zig can be `python3` | find_zig.zig returns `python3 -m ziglang` (step 6), printed one word per line (main.zig `printArgv`); F34 | confirmed; D18 |
| R7 (low) | CXX-STDLIB.md, edited here, names a tool where a record names who decided | lines 268 and 270, text of 2026-11-18 | confirmed; D21 |

### Findings of the review stage

- **F32 (V, R1)** The `--conda` legs ran cc-rs with the dev tree's
  compilers. The tree's R reads its etc/Renviron at start-up
  (`CC_/CXX_/AR_x86_64_unknown_linux_gnu` = the compile tree's zig-cc,
  zig-cxx, zig-ar), starts the conda R through `pixi run`, and the conda
  R's `${X-...}` lines keep an inherited value. Probe on delta (the tree's
  Rscript starting the conda env's): before D16 the conda R saw the
  compile tree's three paths, after it the conda env's own. A/B, the
  conda env's etc/Renviron without its three cc-rs lines, `--conda
  --resume tok`: stress.R without D16, tok ok (the tree's tools; delta
  has no other C compiler); with D16, install-failed ("onig_sys@69.9.3:
  ... failed to find tool \"cc\""); the lines restored, with D16, ok.
  Cargo's linker was the conda R's all along (stress.R unsets
  `CARGO_TARGET_*_LINKER` in the conda child, then the conda R's
  Renviron sets it). So the test stage's "ST2 conda 6 of 6" did not test
  the package's cc-rs lines; the re-run does. CI's conda legs start the
  same way (stress.yaml: the dev tree's R starts the conda leg), so the
  linux and macOS conda legs had it too; the Windows ones not (I: the
  Windows lines are only in etc/Rcmd_environ, build.zig `rcmdEnviron`,
  which only R CMD reads, not the parent Rscript).
- **F33 (V, R2)** A solve of r-zig-slim, r-zig-toolchain, pkg-config and
  `go = "*"` (universe and conda-forge, six platforms, delta, pixi 0.84.2)
  picks go 1.27.4's cgo builds on osx-arm64 (`cgo_h5804ab5_1`) and win-64
  (`cgo_hd128cbd_1`), the nocgo ones elsewhere. The conda legs there
  would have tested another go than the tree legs, with what the cgo
  builds bring (A, pixi.toml's comment: conda's gcc runtime libraries,
  on win-64 a shared libstdc++). After D17 the linux-64 conda env has
  `go-1.27.4-nocgo_h5bca530_1`.
- **F34 (V, R6)** With no zig in R's groups, R's env or PATH and a
  python3 that has ziglang (delta: `env -i`, PATH `/usr/bin:/bin`,
  PYTHONPATH the fetched ziglang 0.17.1), rzig's dry run prints
  `python3`, `-m`, `ziglang`, `cc`, ...; the report said zig `python3`
  and ran `python3 version`. After D18: "zig 0.17.1 (`python3 -m
  ziglang`)", tinyjobs ok. A wheel R, not a tree or conda R, reaches this.

### Results

| item | host | command | result |
|---|---|---|---|
| all | delta | `pixi lock --check`; `pixi install` default, stress, pkg; `pixi run zig fmt --check build.zig zigbuild/` | up to date (3e8d3cdbbc30); ok; ok |
| build | delta | `pixi run build`, `verify-tree`, `toolchain`, `verify-toolchain`, `-e pkg conda-package` | ok (6 min); verify-tree: "Rust verified" for x86_64_unknown_linux_gnu, then F27 (the user library directory of 22:46 is still there); ok; ok; 7 outputs (number 14), the recipe's tests pass |
| R6 | delta | `stress --strict tinyjobs` (tree) | 1 ok; "zig 0.17.1 (`.../.pixi/envs/stress/bin/zig`)" |
| R1, R2 | delta | `stress --conda --strict tinyjobs rfront gifski tok cgo cxxmix` (dist/conda, D16, D17) | 6 of 6 ok, 0 unexpected; the workspace's `go = { version = "*", build = "nocgo*" }`, the env's go nocgo |
| R1 | delta | probe (the tree's Rscript starts the conda env's, as `--conda` does) | F32: the tree's paths before D16, the conda env's after |
| R1 | delta | A/B, `--conda --resume tok` with the conda env's cc-rs lines removed: without D16, with D16; then restored, with D16 | ok; install-failed (cc-rs: no "cc"); ok |
| R2 | delta | `pixi lock` of a six-platform workspace with `go = "*"` | F33 |
| R6 | delta | rzig's dry run and `stress.R --keep-path --strict tinyjobs` with only `python3 -m ziglang` | F34 |
| final | delta | the final tree (a checksum rsync: only this record and stress/README.md differed from the tree the runs above used): `pixi lock --check`; `zig fmt --check`; `pixi run rzig-test` with conda-forge's zig and with `ZIG_BIN` upstream 0.17.1; R `parse()` of stress.R, smoke/*.R, local/*/R/*.R; non-ASCII grep; actionlint stress.yaml; shellcheck -S warning verify-tree.sh and rfront's configure scripts; `sh -n`; `stress --list g5`, `--sysdeps` | up to date (3e8d3cdbbc30); ok; 255/255 units, fetch 5/5, check-test 67/67, link objects ok, with each zig; ok; none; 0; verify-tree.sh's 4 warnings at lines 213, 709, 1009, 1198, outside the lane's one hunk (471-508): HEAD's; ok; gifski, tok, cgo; go and rust listed |

Evidence: b15/lanes/stress/review/b15st-review-evidence.tgz (the three
chains and their logs, the probe, the reports, the A/B's reports and tok
logs, the conda workspace's pixi.toml, the solve's workspace; its go
lines are in chain2.log). Remote scratch removed: delta ~/rz/b15-stress
(18 GB) and /tmp/b15st-review-evidence.tgz.

## Integration notes

- stress.yaml and stress.R are the native-default lane's too (ND-7:
  `--native-tools`/`--msys-from-tree` become `--msys-tools`). This lane
  did not touch those lines; its edits: the header comment, the
  `libs_smoke` and new `strict` inputs, the Stress step's two `args`
  lines, the upload name; stress.R's `on_this`, the zig lines, the cargo
  linker unset. The gate list (stress/README.md) already names
  `msys_tools`.
- build.zig: `rustEnv` and `rustTargets` after rcmdEnviron, and two
  calls (rcmdEnviron's end, finalRenviron after the CMake lines); the
  native-default lane edits both functions' other lines (ND-2, ND-18).
- windows.zig and compiler.zig are the rzig lane's too: `unwinder` sits
  after `defaultLibs`, one call after it in compiler.zig.
- ar.zig (test stage, D13): the operation reader in `argv` and a
  `dashLetters` helper, plus two cases in its test; not in this lane's
  scope list, so the rzig lane should see it at integration.
- rust.zig (test stage, D12): one more word dropped in `ownPlatform`,
  and a unit test.
- pixi.lock: re-lock once at integration (go, rust in the stress env).
- The blas lane's OB-5 edits stress.yaml's input check (:122-136): not
  touched here.
- autovars' expect becomes `ok` with RV9's first green Windows run;
  rstan's `windows=` with the first Windows run of the new smoke (kappa
  passed it with both zigs: test stage; expects change from CI run ids).
- The release gate's commands (stress/README.md, D20) need lane native's
  ND-7 (`msys_tools`; native tools the Windows default) and lane blas's
  OB-5 (openblas on windows-11-arm, the "Check the inputs" stop gone).
  Both are in their worktrees (V, `git diff`, 2026-11-30); after the
  merge, check each `-f` against the merged stress.yaml's inputs.
- stress.R's `--conda` block: D17's `spec` lines sit two lines after the
  `deps` line ND-7 changes (`r-zig-msys2-tools`), D16's in `mine` further
  down: textual neighbours (a merge may flag the first), no overlap in
  meaning.
- Not this lane's (D21): those mentions left in 9 older records and in
  a test object's debug strings, for the user's next-wave list.

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-stress) put this lane seventh and last, after lanes rzig (series
002-013), recipe (014-019), native (020-024), wheel (025-031), blas
(032-038) and release (039-044). Series 045 to 049 are this lane's five
commits, in COMMITS.md's order and with its messages.

- **V (gamma).** COMMITS.md's staging commands, run into a lane index
  from 73676a7 (no commit), give five trees; the last equals the
  worktree's files. This lane's pixi.lock (3e8d3cdbbc30) is not in the
  series: the integration re-locks once, after the last code commit,
  and that relock must give the stress env the go and rust of "Tests"
  (stress env only).
- **Conflicts, both lanes kept (V, gamma), all with lane native's ND-7
  (series 023), as "Integration notes" foresaw.** stress/packages.tsv:
  native's `maps` row, then this lane's gifski, tok and cgo rows, after
  zigcmake. stress/stress.R's report list: native's `build_tools` (in
  place of `msys_from_tree` and `native_tools`), then this lane's `zig`,
  `zig_path` and `cc` (D8, D18). .github/workflows/stress.yaml's Stress
  step: native's `--msys-tools` line, then this lane's Windows-only
  `--libs-smoke` line and its `--strict` line (D10, ST6). stress/README.md's
  inputs paragraph: native's `msys_tools`, then this lane's `libs_smoke`
  (Windows legs only) and `strict`. .github/devdocs/RELEASE.md "Before"
  1: this lane's sentence (lane release rewrote the same one; its merge
  note says take this lane's). D17's `spec` lines in stress.R's
  `--conda` block merged beside native's `r-zig-msys2-tools` deps line
  with no conflict.
- **Two texts changed at the merge.** The devdocs index's `b15-stress/`
  row moved from "Build 14 (in progress)" to the one "Build 15 (in
  progress)" table, beside lanes blas's and release's rows. The release
  gate's dispatch 4 comment (D20): windows-11-arm has the openblas
  flavor since build 15 (lane blas's OB-5, series 034 and 035;
  stress.yaml's "Check the inputs" step no longer stops it), in place of
  "needs ... without it the leg's Check the inputs step fails".
  (2026-12-03: no longer true. The gate's CI round 2 failed on
  windows-11-arm / openblas, and the user withdrew OB-5 from build 15,
  b15-blas OB5-R2 c (F33 to F38 there). stress.yaml's "Check the
  inputs" stops a windows-11-arm openblas leg again, with its own
  message, and dispatch 4 in stress/README.md runs on the five other
  runners. OB-5's return: backlog N15-21.)
- **The gate against the merged stress.yaml (D20; V, gamma).** 13
  inputs; every `-f` of the five dispatches names one of them with a
  valid value (`zig=upstream`, `variant=full|openblas`,
  `distribution=both|tree`, `channel=local`, `msys_tools`, `strict`,
  `libs_smoke`, `trace`). Dispatch 5 and RELEASE.md's "report-only MSYS2
  leg" follow the build-16 folds step (ND-D1 (e): MSYS2 removed now).
- **Lane rzig's files.** compiler.zig, windows.zig and ar.zig were not
  changed by an earlier lane; main.zig and fortran.zig merged with no
  conflict (ar.zig's D13 is series 046, its own `fix:` commit, as the
  integration notes asked). build.zig's `rustEnv` calls sit at the end
  of lane native's rcmdEnviron and after finalRenviron's CMake lines;
  verify-tree.sh's Rust block follows lane native's build-tools check,
  before its "build tools verified" line, as here.
- **V (delta, linux-64, lock 0b512c3435b4 before and after, `pixi
  install --frozen`, pixi 0.85.0).** `zig fmt --check` of build.zig and
  rzig's rust, compiler, main, windows, fortran and ar.zig (0.17.1);
  `bash -n` verify-tree.sh, `sh -n` and `bash -n` rfront's configure
  and configure.win; shellcheck 0.11.0 `-S warning`: verify-tree.sh's 4
  findings, the same as series 044's (SC2046, SC2010 x3), rfront's
  scripts none; YAML parse and actionlint 1.7.12 (with shellcheck) of
  stress.yaml: ok, no finding; R `parse()` of stress.R, smoke/*.R and
  local/*/R/*.R: 15 files ok; no non-ASCII line in packages.tsv, the
  smokes, local/*/R or stress.R; `pixi run fetch`: "Applied the 18
  patches"; `zig build -l -Dprefix=...`: 8 steps, check among them;
  `rzig-test` with conda-forge zig and with `fetch-zig`'s upstream
  0.17.1: 258/258 units each (series 044: 253; this lane's 5), fetch
  12/12, bootgate 5/5, vendor 4/4, check-test.sh 68 passed, 0 failed;
  `toolchain-test --summary all`: 30/30 steps, 98/98 tests.
- **V (delta, the merged tree's build, `~/.local/share/R/linux-64-zig/4.6`
  present, `R_LIBS_USER` unset).** `build` (139 s), `verify-tree`: "Rust
  verified: lib/R/etc/Renviron makes R's compilers cc-rs's for
  x86_64_unknown_linux_gnu, and R's C compiler cargo's linker", then
  lane native's "build tools verified" and "installed tree verified
  (linux/slim)" (F27 closed by lane rzig's series 008); etc/Renviron has
  the 10 Rust lines; `toolchain`, `verify-toolchain` ok.
- **V (delta, the stress rows; this lane's lock 3e8d3cdbbc30 copied into
  the scratch copy only, for go 1.27.4 and rustc 1.100.0 in the stress
  env, then the current lock restored).** `stress --jobs=8 --trace
  --strict g0 g5 cxxmix` with conda-forge zig and with upstream zig
  (`ZIG_BIN`): each "Targets: 6 ok. Unexpected (!): 0", exit 0
  (tinyjobs, rfront, gifski, tok, cgo, cxxmix); report.json
  `build_tools` "r-zig", `zig_path` the zig that ran, `cc` R's zig-cc;
  the report's zig line names each binary.
- **Not run here (I: Windows and macOS code merged with no conflict;
  the post-integration test stage and the CI wave).** kappa: this lane's
  Windows rows (gifski's unwinder, rfront, cgo, rstan, autovars,
  cxxmix) on the merged tree, whose default Windows tools are now lane
  native's busybox-w32 set (this lane's kappa runs had 73676a7's MSYS2
  tools and build 14's `--native-tools`); autovars should be `ok` there
  with lane rzig's RV9 (series 004). omicron: ar.zig's D13 and the Rust
  rows on the merged tree. The `--conda` leg.
- **The build-16 fold (fixups; user, 2026-11-30: ND-D1 e).** r-zig has
  no MSYS2 path in build 15, so the release gate (D7, D20) has four
  dispatches: dispatch 5 (`msys_tools=true`, report-only) is gone with
  the `msys_tools` input and stress.R's `--msys-tools` (stress.yaml has
  12 inputs). R3 checked again on the folded tree (V, gamma, PyYAML;
  b15/integration/fixups/scripts/gate-check.py): every `-f` of the 10
  `gh workflow run` lines in stress/README.md names one of the 12 inputs
  with a valid value. rfront's configure.win and smoke, packages.tsv's
  rfront and maps notes and zigcmake's header no longer name an MSYS2
  shell.
- **Relock (integration, 2026-11-30).** pixi.lock 0b512c3435b4 ->
  1cf4c9cd521a (`pixi lock` on delta, pixi 0.85.0, on series 056). Its
  stress part is this lane's lock change exactly: the same 234 added
  lines as 3e8d3cdbbc30, go 1.27.4's nocgo builds on all six subdirs (no
  `cgo_` build), rust 1.100.0 and its rust-std on the four unix subdirs
  and none on Windows, gcc_impl and libsanitizer 15.3.0 `_7` on the two
  linux subdirs. V (delta): `pixi lock --check` ok; `pixi install
  --locked -e stress` ok, go1.27.4, rustc and cargo 1.100.0. The stress
  env's six libs-zig-pixi Windows packages stay at their `_0` builds
  (pixi keeps locked builds when it re-solves; MERGE-LOG.md, section
  "bump").
- **F25 fixed (integration chainfix, 2026-12-01; MERGE-LOG.md,
  chain-delta CF-1).** The final tree's stress on delta had nloptr (!)
  in every leg again ("No CMAKE_CXX_COMPILER could be found"). R's CMake
  toolchain file (build.zig's cmakeToolchain, etc/r-zig.cmake) now names
  R's compilers when a build names none (no -DCMAKE_<LANG>_COMPILER, CC
  or CXX unset or empty): R_HOME/bin/toolchain's zig-cc and zig-cxx,
  gcc.exe and g++.exe on Windows, when they exist; verify-tree checks
  the two lines and the files. nloptr's configure still says "Could not
  detect C++ compiler with R CMD config"; CMake then takes zig-cxx. V
  (delta, linux-64, `--strict`): nloptr, lme4, s2 and RcppParallel ok on
  the tree with conda-forge zig; nloptr ok with upstream zig and on the
  conda leg (channel local: this tree's `_15` packages); each nloptr log
  has "The CXX compiler identification is Clang 22.1.8" and the tree's
  (or the conda env's) zig-cxx. V (omicron, osx-arm64 and osx-64): nloptr
  ok, NLopt built with zig-cxx, where the Test stage's runs took the
  host's AppleClang. V (kappa, win-64): under `R CMD BATCH` (CC and CXX
  unset, Rcmd_environ's CMAKE_TOOLCHAIN_FILE and Unix Makefiles) a C and
  C++ CMake project configured with R_HOME/bin/toolchain's gcc.exe and
  g++.exe, built and ran; with CXX naming a compiler that does not
  exist, CMake took it and stopped (a named compiler wins); zigcmake
  (which names its compilers) ok; verify-tree passes. The row's expect
  stays ok; CI's runners now build NLopt with R's compiler too, not
  /usr/bin/c++.

## Proposed commits (the user commits)

In this order (b15/lanes/stress/COMMITS.md has the commands). ar.zig's
D13 is its own `fix:` commit (a defect of an existing macOS rule, any
caller of the dash form); rust.zig and the Windows unwinder share
compiler.zig, so they stay one commit.

1. `feat: R's compilers for Rust's cc-rs and cargo, and zig's unwinder on Windows C links` — zigbuild/tools/rzig/{rust.zig,compiler.zig,main.zig,windows.zig,fortran.zig}, build.zig, scripts/verify-tree.sh
2. `fix: zig-ar on macOS reads an operation given one dash word per letter, as Go's -extar` — zigbuild/tools/rzig/ar.zig
3. `test: stress rows for Rust, Go, R's front ends, one-process C++ and per-file flags` — stress/packages.tsv, stress/stress.R, stress/smoke/{gifski,tok,rfront,cxxmix,rstan}.R, stress/local/{cgo,rfront,autovars,cxxmix}/, pixi.toml, pixi.lock
4. `chore(ci): stress strict input, libs smoke on Windows only, upstream artifact name` — .github/workflows/stress.yaml
5. `docs: the stress release gate, Rust and Go, and b15-stress's record` — stress/README.md, .github/devdocs/{b15-stress/PLAN.md,README.md,RELEASE.md,CXX-STDLIB.md,chore-release-12/BACKLOG.md,feat-standalone-toolchain/TODO.md}

## The Stress step's time limit (CI round 2, F-R2-6; 2026-12-03)

- **F35 (V) A leg at the job's limit.** CI round 2's stress dispatch 1,
  macos-15-intel / conda (job 144017653351), used 355.2 of the 360
  minutes: 59.6 before the Stress step (60.3 from the start of its first
  step, review-r4), the step 294.5, 1.0 after it. Round 1's same leg
  took 40.3, 210.9 and 0.3. Over 96 stress jobs of 19 runs (build 14
  and build 15 rounds 1 to 3) the longest start before the step is that
  59.6 min and the longest time after it 1.0 min
  (b15/fixround-r4/timing/steps.tsv). stress.R rewrote report.json and
  report.md in place after every package, so a run stopped while it
  wrote could leave half a file, and a report written during the run
  did not say which items it had not run.
- **What a job at its limit does (V: actions/runner 59540b3's source;
  I: that a job's `timeout-minutes` reaches the runner as this cancel,
  and how long the hosted service lets the cancel run).** A job cancel
  evaluates the `if` of the running step and of every later step again
  (StepsRunner.cs:145-200): the running Stress step (its condition is
  the default `success()`) is cancelled, and `if: always()` steps still
  run. The runner kills the job's worker only after the cancel
  message's timeout, at least 60 s, less 15 s (JobDispatcher.cs:140-155,
  :1269-1285); the steps after Stress took at most 1.0 min (above). So
  after a timeout the summary step and the upload are expected to run,
  with the report as last written (I until a hosted job shows it). A
  job cancel and a step timeout cancel the same token of the step
  (StepsRunner.cs:184, :313), so the step's process sees the same
  sequence: a `run` step is cancelled without a forced kill
  (ScriptHandler.cs:346): SIGINT to the step's bash, 7.5 s later
  SIGTERM, then Process.Kill of bash if it is still alive
  (ProcessInvoker.cs:443-481). On linux and macOS the signals go to bash
  alone (`kill(pid)`, :836-852), and the step ends 5 s after bash exits
  while its children still hold the output (:485-497). The job's end
  kills what is left (JobExtension.cs:893, "Cleaning up orphan
  processes"). On Windows CTRL_C and CTRL_BREAK go to every process of
  the console, then the process tree from bash is killed
  (SendCtrlSignal, WindowsKillProcessTree).
- **The same sequence on omega (V, b15/fixround-r4/omega/cut3.log).** A
  python driver ran the Stress step's shape (`bash --noprofile --norc
  -eo pipefail`, `pixi run --locked -e stress stress --strict tinyjobs
  duckdb rfront`) and cut it 30 s into duckdb's compile. SIGINT changed
  nothing in 7.5 s (bash waits for pixi); SIGTERM ended bash. pixi,
  stress.R's R, R CMD INSTALL, make and the compilers kept running
  (pixi's parent became 1) and were still compiling duckdb 60 s after
  the step's end, until the driver killed them as the job's end would.
  report.json stayed valid JSON with `finished` false and `not_run`
  "duckdb"; report.md's first line ended "(running)" and it said "Still
  to run: 1 of 4 items, in order: duckdb."; no `.part` file was left. An
  earlier cut that came 5 s before the run's end (cut.log): bash waited
  for it and exited 0, the report final. Windows not run (I).
- **D22 (the Stress step's limit, F35).** (a) `timeout-minutes: 295` on
  the Stress step, 360 minus 60 (the longest start, 59.6) minus 5 (after
  it, at most 1.0); (b) a deadline inside stress.R from the job's start
  (a first step records the time): no new row after it, each row's
  timeout capped, a final report with the rows not run, so a leg uses
  all of its time; (c) split the macos-15-intel conda leg (heavy rows in
  a leg of their own); (d) no limit on the step: the job's cancel at 360
  minutes, with each report file written beside itself and renamed over
  the old one, a report written during the run that names the items
  still to run (`info.not_run`, a "Still to run" line), and an `if:
  always()` step after Stress that puts such a report into the job
  summary (stress.R writes the summary only at its end); (e) a limit
  from the job's start: a first step records the time, a step before
  Stress outputs 360 minus the minutes gone minus 5, and Stress takes
  `timeout-minutes: ${{ fromJSON(steps.budget.outputs.min) }}` (the
  runner evaluates a step's timeout with the steps context,
  StepsRunner.cs:100, :301, V; whether GitHub's workflow schema accepts
  it, I). The first draft took (a), on the premise that a job stopped
  at its limit runs no later step; the review (review-r4 P1) found the
  runner's source says otherwise (above), and (a) fails a leg whose
  Stress step needs between 295 and about 300 minutes. Took (d): the
  user, 2026-12-04 ("No step limit"). A leg that reaches 360 minutes
  still fails; its report and logs are expected in the job summary and
  the artifact (I). (b), (c) and (e) are for the next wave (backlog).

## Go's telemetry and the cgo row (host chains round 2, C-11 F3; 2026-12-03)

- **F36 (V) The cgo row writes nothing under HOME; the omicron files
  came from the chain's own `go version`.** Round 2's omicron chain
  found two new Go counter files in the user's ~/Library/Application
  Support/go/telemetry/local, `go@go1.27.4-...-darwin-arm64` at 09:52:21
  and `...-darwin-amd64` at 10:15:39 local time, and upload.token
  touched (b15/final/chain-omicron-r2/logs/gocheck-1.txt). Only `go@`
  files, the go command's own counters, none of compile, asm, cgo or
  link. The chain's rows harness ran `go version` with the user's HOME
  when it wrote each row's env.log (chain-omicron-r2/scripts/inner.sh:42),
  and its first row's env.log started at 09:52:17 (arm64) and 10:15:08
  (x64), and printed "go version go1.27.4 darwin/arm64" (and amd64)
  (omicron/runs/{arm64,x64}/cf-cf/tok/env.log:2, :15). The stress cgo
  row already gives the go command a HOME, XDG_CONFIG_HOME and APPDATA in
  its build directory (stress/local/cgo/src/Makevars, Makevars.win;
  b15-langs F35, L9). omega (V, b15/fixround-r4/omega/cgo.log):
  `pixi run --locked -e stress stress --strict cgo` with an empty
  scratch HOME, cgo ok; 70 s after the run no file under HOME newer than
  its start (outside pixi's and rattler's caches) and no HOME/.config.
- **D23 (Go's telemetry in stress, F36).** (a) no change: the row's
  Makevars keeps go's files in the build directory, and `GOTELEMETRY=off`
  in the environment does nothing (b15-langs F35); (b) set it anyway.
  Took (a). For the next host chains: their harness runs `go version`
  with a scratch HOME, as their deps.sh does. Default, 2026-12-03.

## A guard row for flang's macOS folding (F-flang-fold; 2026-12-04)

- **F37 (V) flang-zig 23.1.5's macOS builds compute no libm function
  (atan, acos, log, exp, a real power) at compile time.** A PARAMETER whose value needs atan, acos, log,
  exp or a power with a real exponent, in real(4) or real(8), stops the
  compile: "Value of named constant 'pi' (4._8*atan(1._8)) cannot be
  computed as a constant value"; outside constant expressions flang
  only warns ("cannot be folded on host") and computes the value at
  run time. Cause (I here; V on flang-pixi's side and in
  b15/macho-verify/): zig's Mach-O linker drops weak-bind addends
  (F-macho-addend, chore-release-15/PLAN.md "Known issues"), so
  flang's folding tables load empty. flang-pixi's own
  measurement found it on osx-arm64 and osx-64; linux-64's flang-zig
  computes the same constants (b15/flang-fold/confirm/env/probe-arm64.txt,
  probe-linux.txt). 8 CRAN packages of the 414 with Fortran fail to
  install on macOS for this, none in this suite
  (b15/flang-fold/confirm/files-affected.tsv, synthesis/stress-check.tsv).
  The new local row `foldconst` (stress/local/foldconst): src/fold.f90
  sets ten PARAMETERs from atan, acos, log, exp and a real power, five
  in real(4) and five in real(8); src/fold77.f the fixed-form spelling
  of CRAN's QTLRel, LMest and fmri (DATAN, DACOS, 0.1D0**300.0D0);
  values() returns them through .Fortran, and the smoke
  (smoke/foldconst.R) compares them with R's own (relative error:
  real(4) at most 1e-6, real(8) at most 1e-13). Runs of the row alone,
  `stress --strict foldconst`, on the tested tree 5707375f (a `git
  archive` of this commit's tree before these records and the row's
  dated note):
  - omega, linux-64, the tree with CI round 3's toolchain groups
    (build-r 47158556967): ok, strict exit 0; relative errors real(4)
    3.0e-8, real(8) 2.2e-16, fixed form 0
    (b15/fixround-r4/topics/stress/omega/ev2/).
  - omicron, osx-arm64, the same with the stress env's flang-zig
    23.1.5 zig_679338f_0: install-failed, class package, as expected
    (strict exit 0, 0 unexpected); first error "error: Semantic errors
    in fold.f90", then the line "Value of named constant 'pi4'
    (4._4*atan(1._4)) cannot be computed as a constant value" and nine
    more; rzig build stopped at fold.f90, and flang -fsyntax-only on
    fold77.f gives the same error for its three constants
    (b15/fixround-r4/topics/stress/omicron/ev/, f77.log).
  - the win11-arm VM (Windows 11 ARM64, windows-aarch64), the same with
    CI round 3's win-arm64 toolchain groups, the row run from Git bash
    as the Stress step runs it: ok, strict exit 0; both Fortran files
    compiled; relative errors real(4) 3.0e-8, real(8) 0, fixed form 0
    (b15/fixround-r4/topics/stress/vm/logs/).
  - Not run: osx-64 (flang-pixi's measurement and the fold check's
    osx-64 compiles agree with osx-arm64, b15/flang-fold/confirm/
    x64-agreement.tsv; I for this row), win-64 (the delta VM was
    taken by the other round-4 topics; I).
  - The first omega run (ev/) failed the smoke: the test compared
    real(4)'s 2**(-0.5) with 2^-52.5; both kinds now take 2**(-52.5).
- **D24 (a guard for F37).** (a) a local row, expect ok, `fail-package`
  on macOS (both arches), whose note says the expect changes when
  flang-pixi's fix reaches r-zig; (b) the same row with `?` on macOS:
  no strict leg would notice the fix; (c) a CRAN row (tweedie or
  QTLRel): the real case, but CRAN's changes and their dependencies
  decide it, and one spelling only. Took (a): the user, 2026-12-04
  ("Ship + note + guard row"); the row's shape (two files, g0 after
  autovars, the tolerances) is the lane's default. When a flang-zig
  build that folds on macOS is pinned (build 16, the user's "Next for
  both"), the macOS legs show the row as unexpected (status ok): its
  expect becomes ok then.
