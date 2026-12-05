# b15-rzig: lane rzig of build 15

The rzig and build items of build 15: `b15/scope/rzig-review.md` (RV1 to
RV17) and items HL1, HL2 and SF1 of `b15/scope/hostleaks-small.md`, with
the critic's corrections (`b15/scope/CRITIC.md`) and the resolved
decisions (`b15/DECISIONS.md`). Base: wt/build15 = build-14 head
73676a7, pixi.lock 0b512c3435b4 (unchanged here). Worktree
`wt/b15-rzig`, uncommitted. Tags: **V** verified (command, host, file),
**I** inferred, **A** assumption.

Two implementers work this lane in turn. Stage 1 (2026-11-29): RV1,
RV2, RV3, RV4 (= SF1), RV8, RV9, RV10, RV11, RV14, RV16 and the N7
shared-cache test (D-RZ1 to D-RZ10, F-RZ1 to F-RZ19). Stage 2
(2026-11-29/30): RV5, RV6 (with HL1 and HL2, which DECISIONS gives to
RV6) and RV7 (D-RZ11 to D-RZ25, F-RZ20 to F-RZ31), each behind its oracle
on delta; omicron, omicron-rosetta and kappa run them in the Test stage
(section "For the Test stage and integration"). Test stage (2026-11-30):
every done item's test plan on delta (linux-64), docker linux/arm64 on
delta (linux-aarch64), omicron (osx-arm64), omicron under Rosetta
(osx-64) and kappa (win-64), on the final code (F-RZ32 to F-RZ37,
section "Test stage"). Review and fix stage (2026-11-30): an
independent review's four findings, all confirmed and fixed (D-RZ26 to
D-RZ29, F-RZ38 to F-RZ41), and the proposed commit split (D-RZ30,
section "Review and fix stage").

## Status

| id | item | state | files |
|---|---|---|---|
| RV1 | `rzig def` de-duplication in linear time (N6) | done | zigbuild/tools/rzig/def.zig, binutils.zig (its test's caller) |
| RV2 | fetch stops on a missing checksum; `-Dpin-r-checksum` (N8) | done | zigbuild/tools/fetch.zig, build.zig |
| RV3 | vendored unix configs name no compilers (N9) | done | 24 files in zigbuild/config/{linux,osx}-*-{slim,full,minimal}/, build.zig, zigbuild/tools/gen-subst.sh (comment) |
| RV4 = SF1 | not-found texts name `R_ZIG_TOOLCHAIN_ENV`, in search order (B16) | done | zigbuild/tools/rzig/groups.zig, libstdcxx.zig, fortran.zig, scripts/verify-bundle.sh |
| RV8 | tcltk's DT_SONAME without patchelf | done (zig-built stand-ins, D-RZ3) | build.zig |
| RV9 | automatic variables and per-file `<stem>-CPPFLAGS` (N1, D4 a) | done; the CRAN scan (stage 2): no package moves to make (F-RZ31) | zigbuild/tools/rzig/makefile.zig, pkgplan.zig, check-test.sh |
| RV10 | verify-bundle.sh's always-true `pass_zig` guards (N3) | done, by a re-runnable script (D-RZ5) | scripts/verify-bundle.sh; `b15/lanes/rzig/rv10-transform.py` |
| RV11 | package tests against a dated CRAN snapshot (N5, D5 a) | done | scripts/env.sh, contract-test.sh, pkg-parity.sh, hermetic-check.sh |
| RV12 | pin the PyPI publish action | lane release (DECISIONS D6) | - |
| RV13, RV15 | include beside the including file; macOS `-c` | done before this wave | - |
| RV14 | macOS host tools | no separate work: state re-checked (F-RZ11); the vendoring part is RV7 with D3 a | - |
| RV16 | verification leftovers | done: F11, F15, B4 (osx-64), B7, the bootgate lists, RZIG_SMOKE_CRAN (F-RZ12 to F-RZ17) | none |
| N7 | one zig global cache for both zigs (critic gap 2) | tested, recorded as harmless (D-RZ7) | none |
| RV5 | R's patch series applied in Zig by `zig build fetch`; `zig build` refuses a tree without it (N4, D1 a) | done; oracle (GNU patch's tree) equal on delta (F-RZ20); a refusal is not cached (F-RZ38) | zigbuild/tools/rsource.zig (new), fetch.zig, build.zig, scripts/zig-build.sh, zigbuild/tools/rzig/test.sh, recipe/recipe.yaml (unix `patch` dropped), recipe/build.sh, zigbuild/tools/configure-only.sh and pixi.toml (comments) |
| RV6 | the bootstrap's and the check's file steps as bootgate ops in Zig (N4, menu 7 a) | done; oracle (the old path's tree) equal on delta but the expected differences (F-RZ24) | zigbuild/tools/fsops.zig (new), bootgate.zig, build.zig, zigbuild/tools/rzig/test.sh, recipe/recipe.yaml (unix `unzip`, `gzip` dropped) |
| HL1 | no utils/iconvlist on any OS (D-I1 a), verify-tree enforces it | done (F-RZ23) | build.zig (the `iconv -l` step gone; checkVariantConfig's HAVE_ICONVLIST row), scripts/verify-tree.sh, scripts/smoke-test.sh, recipe/recipe.yaml, recipe/test-win.R |
| HL2 | no shell by name from PATH (the Windows check tree in Zig); `/bin/sh` the stated unix contract (D-H2 a) | done; the build trace on delta (F-RZ22) | build.zig (addCheckStepWindows: `@fresh-tree`), .github/devdocs/CONVENTIONS.md |
| RV7 | scripts/vendor-libs.sh as Zig: zigbuild/tools/vendor.zig, run by build.zig (D0 a, D3 a) | done; oracle (vendor-libs.sh on a copy of the same tree) equal on delta for four flavors, the closure equal on build 14's archives of all six platforms (F-RZ27, F-RZ28); vendor-libs.sh deleted (D-RZ21) | zigbuild/tools/vendor.zig (new), build.zig, scripts/zig-build.sh, scripts/vendor-libs.sh (deleted), zigbuild/toolchain/build.zig and conda.zig (texts), comments in scripts/{verify-tree,verify-helpers,hermetic-check,package-standalone,env,verify-bundle}.sh, scripts/make-wheel.py, pixi.toml, recipe/build.sh, .github/workflows/build-r.yaml |
| F-RZ25 | the bootstrap kept the build machine's user library in base.rdx | fixed (D-RZ23) | build.zig (Boot.r) |
| RV17 | zig-build.sh retired | next wave | - |

## Decisions

All 2026-11-29, by default inside the approved build-15 decisions
(DECISIONS.md: D0 a, D1 a, D3 a, D4 a, D5 a; RV3 without new shell
logic, RV10 with a ZIG guard, N7 to test and record). The user may
revisit any of them; each is kept small to change.

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| D-RZ1 | RV3: how the vendored dirs stay free of compiler names | **normalise the 12 unix dirs once; build.zig stops on a non-placeholder line (checkCompilerPlaceholders); a capture's four lines are put back by hand, gen-subst.sh says so in a comment**; RV3's design: two more sed expressions in normalize-subst.sh and gen-subst.sh | DECISIONS (critic gap 4): no new shell logic when build.zig overwrites the values, which it does (F-RZ3). A capture's lines now stop the build with a text naming the four lines, instead of shipping stale names |
| D-RZ2 | RV3: where CC_VER and FC_VER enter the S-table | **applyVariantConfig, on every OS (after the check)**; Windows only, as before | one rule; applyVariantConfig is the one function both buildWindows and the unix path call after loading subst.txt. Unix reads the S-table's two nowhere (F-RZ3), so its output is unchanged |
| D-RZ3 | RV8: what stands in for conda-forge's libtcl8.6.so and libtk8.6.so at tcltk.so's link | **a zig-built shared library per name (soStub: DT_SONAME lib<name>.so, one exported function tcltk.c calls: Tcl_CreateInterp, Tk_Init), passed as before**; a stub with a dummy symbol (the spec's design); a stub linked `-needed-l` with its directory ahead of the env's; patchelf by the env's absolute path | prototypes on delta (F-RZ4): zig links shared libraries `--as-needed`, so a stub whose symbol nobody uses leaves no DT_NEEDED at all; `-needed-l` works but needs the stub's directory ahead of newCMod's env lib dir (Module internals); the one-symbol stub keeps the existing link shape. A change in tcltk.c that stopped calling either function would show as a load failure (library(tcltk), verify-tree's NEEDED check), not a silent one |
| D-RZ4 | RV9: which per-file flags send a package to make | **an automatic variable in a value of the package's own file (load time, makevars mode); a `$(...)` whose name holds an automatic variable (Makeconf.win's `$($*-CPPFLAGS)`) is "" while no variable of that form exists and needs make when one does (expansion time, perTarget)**; the spec's "an assignment to `<stem>-CPPFLAGS` needs make" in makevars mode | unix's Makeconf reads no per-target name (F-RZ8), so make ignores a unix `foo-CPPFLAGS` too: the spec's rule would send such packages to make on unix for nothing. The rule here follows make on both OSes, and also catches a user's ~/.R/Makevars that sets one |
| D-RZ5 | RV10: how the 16 guards go | **a deterministic script (rv10-transform.py) that removes them, the 4 dead branches, re-indents (here-documents and multi-line strings left alone) and proves the re-indent changed only whitespace between words (bash's `declare -f` text equal)**; a hand edit | the critic orders RV10 strictly last in verify-bundle.sh, after five other lanes' edits; integration runs the script again on the merged file instead of resolving a 2,400-line re-indent conflict |
| D-RZ6 | RV10: the two `[ -n "$pass_zig" ] && [ -x "$pass_zig" ]` | **an assertion (`[ -x "$pass_zig" ] \|\| error, exit 1`) before the block that held them**; keep `if [ -x ]` with its "skipped (no zig: ZIG_BIN unset...)" branch | the spec keeps `-x` as a real file check; its skip branch named a cause (no zig) that cannot happen there, and a check that cannot run should fail, not skip |
| D-RZ7 | N7: a per-zig subdirectory of the zig cache in rzig | **no: recorded as harmless (F-RZ7)**; rzig sets ZIG_GLOBAL_CACHE_DIR per zig | the two 0.17.1 zigs keep separate runtime builds (compiler_rt, libc++, libunwind) in one cache, and share compiled objects whose code is identical (they differ only in .comment and debug paths). A per-zig cache would cost a second set of objects for no change in behaviour |
| D-RZ8 | RV11: which snapshot | **Posit Package Manager `https://packagemanager.posit.co/cran/2026-11-27`, in env.sh's `R_ZIG_CRAN` (overridable)**; another date | the newest whole day before the lane; it serves sources and R 4.6 Windows binaries (F-RZ10) |
| D-RZ9 | README, RELEASE.md and devdocs index text | **sent as text below, not edited here** | the critic's order (section 1.3): every lane sends text, the docs lane integrates last |
| D-RZ10 | RV2: the pins test | **a fetch.zig test that finds the repository root by walking up from the working directory and compares recipe.yaml's source sha256 with scripts/checksums/R-<version>.sha256** | `@embedFile` cannot leave the test's package (zigbuild/tools); rzig/test.sh runs it from zigbuild/tools |
| D-RZ11 | RV5: where the series is applied and what records it | **the fetch tool (`zig build fetch`) applies it with zigbuild/busybox/patch.zig (a named import: patch.zig stays in busybox's package); zigbuild/tools/rsource.zig (std only) loads the series and reads the stamp for both the tool and build.zig; the stamp is `sha256sum *.patch`'s text, so a tree the old zig-build.sh stamped on linux or macOS stays valid (Windows: F-RZ32); `-Dfetch-only` stops build() after the fetch step; a tree whose stamp is not the series makes the install step fail with the text (as a missing tree does)**; GNU patch kept | the spec's design (RV5); patch.zig is the tool the toolchain build already applies busybox's patches with, strict as `patch -F0`; the oracle (F-RZ20) shows the same tree, byte for byte, as GNU patch's |
| D-RZ12 | RV5: GNU `patch` (D1 a) | **dropped from the recipe's unix build deps only; pixi.toml keeps `patch` (packages' configure scripts, hdf5r's, in the stress env) and m2-patch (the build-tools group's), their comments say why** | DECISIONS D1 a; no lock change |
| D-RZ13 | RV6: which ops | **eight, in zigbuild/tools/fsops.zig: `@fresh-tree` (rm -rf, cp -R, chmod -R u+w in one: the bootstrap's library reset and the Windows check tree), `@copy-file`, `@rm-file`, `@mkdir`, `@executable`, `@writable` (the unix check's chmod -R u+w), `@unzip`, `@gzip`; a gated step whose argv starts with an op runs it in bootgate's process, `bootgate op` runs one on every build**; the spec's separate `@rm-tree` and `@copy-tree`; the unix check made fresh too | one op for both "a fresh copy" users keeps the step list short (three bootstrap steps became one); the unix check keeps running make in its WriteFiles directory as before (a fresh copy there would change its config.status time trick), so it only needs `@writable` |
| D-RZ14 | RV6: `@unzip`'s file modes and times | **the unix mode each entry records (its central header's external attributes when made on unix), as unzip restores it; the time of extraction** | zoneinfo's modes then equal unzip's (F-RZ24); times: the standalone tar archives set every mtime to SOURCE_DATE_EPOCH (package-standalone.sh), and the bootgate's stamp is taken after the bootstrap, so no build depends on them |
| D-RZ15 | RV6: `@gzip`'s bytes | **std's deflate at level 9 with gzip -9n's header (no name, time 0, XFL 2, OS unix); the bytes differ from GNU gzip's (zlib's deflate), the contents are equal after gunzip, and two runs give the same bytes** | no gzip from PATH; the files are R's own data (grDevices' afm), read through gzfile() |
| D-RZ16 | RV6: the ops in the bootstrap's key | **bootgate's own path (zig's cache names it by content) joins the key: a change to an op runs the bootstrap again** | the ops moved from PATH programs into bootgate; without it a changed op would leave an older bootstrap's tree in place (seen: zoneinfo's modes before D-RZ14) |
| D-RZ17 | RV6: unix `unzip` and `gzip` in the recipe | **dropped from the unix build deps (recipe only); pixi.toml keeps both (fetch-zig.sh, the archives)** | R's build runs neither now; no lock change |
| D-RZ18 | RV7: the form of the Zig vendoring | **a host tool, zigbuild/tools/vendor.zig (`vendor remove`, `vendor copy`), run by two Run steps (vendorSteps): remove after the install step and before the bootstrap's gate, copy after the bootstrap's last step; the `r` step (and so check) after it**; the spec's makeFn custom steps in build.zig | the same form as fetch.zig and bootgate.zig: unit tests through `zig test` in rzig/test.sh, and the OS a parameter (`--os`), so delta checks the closure on macOS and Windows trees (F-RZ28). The install step cannot depend on copy (the gate depends on the install step: a cycle) |
| D-RZ19 | RV7: linux's `--strip-debug` | **the env's binutils strip, by its path (`$CONDA_PREFIX/bin/strip`)**; `zig objcopy --strip-debug` | zig 0.17.1's objcopy answers "unimplemented" for these libraries (F-RZ26); vendor-libs.sh ran the same strip from PATH |
| D-RZ20 | RV7: macOS's env-absolute names (D3 a) | **vendor.zig's reader finds a copy whose dependent load commands name `<env>/lib/...`, then `/usr/bin/install_name_tool -change` each to `@loader_path/<name>` and `/usr/bin/codesign --force --sign -`** | DECISIONS D3 a; the stated macOS exception, as xcrun. vendor-libs.sh also matched the copy's own LC_ID_DYLIB; conda-forge's ids are `@rpath/` names, and the archives' closure is the same (F-RZ28) |
| D-RZ21 | RV7: vendor-libs.sh itself | **deleted; zig-build.sh no longer runs it on any OS. The Test stage runs the oracle on omicron, omicron-rosetta and kappa with 73676a7's copy (`git show`); for an OS whose oracle differs, the fallback is vendor-libs.sh's call back in zig-build.sh and vendorSteps returning null on that OS** | delta's oracle is equal on four flavors and the reader's closure equals vendor-libs.sh's on all six platforms' archives (F-RZ27, F-RZ28); keeping the bash for macOS and Windows would leave the Zig code there untested by the Test stage's builds and checks |
| D-RZ22 | RV7: the PE reader | **the import and the delay-import directories (spec)**; import directory only, as `llvm-objdump -p`'s "DLL Name:" lines | a delay-loaded DLL is needed at run time as well; on the archives no delay import names an env DLL, so the closure is the same (F-RZ28) |
| D-RZ23 | F-RZ25: the bootstrap's library paths | **the bootstrap's R runs with R_LIBS_USER=R_HOME/library and without R_LIBS and R_LIBS_SITE** | base's code database keeps `.libPaths()` as the bootstrap saw it; R's own library is the only entry that belongs there (the R_HOME step makes it relative) |
| D-RZ24 | D-H2 a's sentence | **in .github/devdocs/CONVENTIONS.md's Goals, next to the macOS SDK exception; README.md's Goals already point there (text for the docs lane below if it wants the sentence in README too)** | DECISIONS D-H2 a, owner this lane; the critic's "one sentence, trivial merge" |
| D-RZ25 | Windows: the copies' read-only attribute (`@fresh-tree`, `@copy-file`, `@writable`, vendor's copies) | **left as the source's: `@writable` does nothing on Windows** | zig 0.17.1's `Permissions.setReadOnly` does not compile for Windows (F-RZ30); nothing the steps copy there is read-only (zig's cache, fetch.zig's extraction and conda's DLLs are plain files); MSYS's `chmod -R u+w` cleared the attribute. The Test stage's kappa build is the check |
| D-RZ26 | F-RZ38 (review F1): a `zig build` that build.zig refuses must not be cached | **`b.graph.poisonCache()` at the top of the refusal, except with -Dfetch-only (that graph does not read the tree, so it stays cached)**; declare the tree's stamp, its VERSION and the patch dir as configure inputs (`dependOnFileContents`, `dependOnFileMetadata`, `dependOnDirectoryContents`) | the rest of build() poisons the cache already (it reads R's tree, the configs and the env), so a refusal costs one configure run, as every build does; one line, no list of inputs to keep in step with rsource.zig. 2026-11-30, by default |
| D-RZ27 | F-RZ39 (review F2): the `@fresh-tree` test's modes | **the source made 0555 by chmod (the umask does not mask it); the copy checked for user rwx and no group or other write bit**; read the umask in the test | the op creates the copy with the source's mode plus u+w, which the umask masks as it masks `cp -R`'s: the test now checks only what holds under any umask that leaves the user's bits. 2026-11-30, by default |
| D-RZ28 | F-RZ40 (review F3): rzig's ad-hoc signature on macOS, a `/bin/sh -c` line with `cp`, `chmod` and `/usr/bin/codesign` (zigbuild/tools/rzig/build.zig) | **named in CONVENTIONS.md's sentence as part of the macOS exception; a shell-free form left for the next wave (text below)**; replace it now with a Zig copy and a direct codesign call | codesign signs in place and has no output option, so a shell-free step needs a small host tool in rzig's build.zig, which R's build and the toolchain build share, and omicron runs of both builds and of the CrowdStrike case that made the full signature (2026-10-02). The exception is the user's U4 a (chore-review-consistency: "state the exception"); this wave states it exactly. 2026-11-30, by default |
| D-RZ29 | F-RZ41 (review F4): env.sh's pointer to a RELEASE.md step | **the pointer dropped ("The date moves at each release"); the RELEASE.md line stays text for lane docs (below)**; keep the pointer and rely on integration | this lane does not edit RELEASE.md (CRITIC 1.1: lane release writes it, lane docs integrates it last); a comment must not name a step that does not exist yet. 2026-11-30, by default |
| D-RZ30 | the proposed commit split | **13 commits, one per topic, RV2 with RV5 (both rewrite fetch.zig's header and main); a file several topics change is cut by its hunks, staged by patches (b15/lanes/rzig/COMMITS.md, commits/); a hunk that names two topics goes with the later one, or is split where the earlier commit would not build without its part (build.zig's rsource import, rzig/test.sh's fetch test line)**; one commit for the lane; the Test stage's two (one refactor and the record) | the user's rule: one commit per topic, the user commits. The split is made by a script (commits/tools/make-split.py) and rehearsed (rehearse.sh: the last tree equals the worktree, nothing left unstaged); each commit's tree is checked on delta (F-RZ42). 2026-11-30, by default |

## Findings

- **F-RZ1 (V).** RV1: `rzig def` on two objects of 120,000 names each
  (100,000 functions and 20,000 globals, the same object twice, as
  COMDAT duplicates across a package's objects), delta: base 73676a7
  42.3 s (x86_64-windows-gnu) and 38.3 s (aarch64-windows-gnu), lane
  0.15 s and 0.15 s; the four .def files byte-identical (sha256
  caa0ca46...). kappa, rzig.exe cross-built from the lane: 0.26 s, the
  same bytes as delta's for both objects (`fc /b`).
- **F-RZ2 (V).** RV2: omicron, a copy with scripts/checksums/R-4.6.2.sha256
  moved aside and the tarball in build/: `zig build fetch` exits 1 with
  "error: no checksum for R-4.6.2.tar.gz in ...", the tarball kept; with
  `-Dpin-r-checksum` it writes the file (`cmp` equal to the committed
  one) and extracts. fetch.zig's unit tests (checkPin, the two pins
  agree) pass on delta with both zigs.
- **F-RZ3 (V).** RV3: R 4.6.2's only `@CC_VER@`/`@FC_VER@` users are
  src/gnuwin32/fixed/h/config.h and src/include/Makefile.win (grep of
  rsrc/R-4.6.2); configure.ac:3081-3084 defines and substitutes CC_VER.
  So the unix S-table's two values were read by nothing, and
  config.h's were overwritten by setDefine. Before: 11 of 12 unix dirs
  named clang 21.1.8 and flang 23.1.1. After the build on delta
  `R_compiled_by()` is "clang version 22.1.8 (https://github.com/conda-forge/clangdev-feedstock fb53dd8...)"
  and "flang version 23.1.5"; on omicron "clang version 22.1.8" and
  "flang version 23.1.5" (this build's compilers on both).
- **F-RZ4 (V).** RV8 prototypes, delta, both zigs: a stub
  libtcl8.6.so with only a dummy symbol, passed as an object: the
  linked library gets **no** DT_NEEDED for it (zig links `--as-needed`;
  it even dropped libc.so.6, unused there). The same stub through
  `linkSystemLibrary(.needed = true)` with its directory first: NEEDED
  libtcl8.6.so, and the library loads and runs Tcl 8.6.13 from the env
  (`info patchlevel`), but zig also put both library directories into
  RUNPATH (each_lib_rpath), and in build.zig the env's lib dir comes
  first (newCMod's addCondaLibPath). The stub that defines
  `Tcl_CreateInterp`, the one function the test library calls, as an
  object: NEEDED libtcl8.6.so by name, the other Tcl references
  undefined, `patchlevel: 8.6.13` at load (conda-forge zig and upstream
  zig). R's tcltk.c calls Tcl_CreateInterp (tcltk.c:717) and Tk_Init
  (:731).
- **F-RZ5 (V).** RV9's bug on Windows, kappa, build 14's base and
  compilers archives (baseline run 46319705915): a package whose
  Makevars.win sets `foo-CPPFLAGS = -DFOO=1` installs through rzig
  build (tier 1) and `foo()` returns 0 (the flag lost). With the lane's
  rzig.exe in R_HOME/bin/toolchain (all 16 copies) and the build-tools
  archive: `rzig build: pf needs make: foo-CPPFLAGS (src/Makevars.win:1),
  a variable for some targets only, which $($*-CPPFLAGS) reads per
  target`, make builds it, `foo()` is 1 and `bar()` 0, as make has it.
- **F-RZ6 (V).** RV10: the critic's claim (sections 2.4 and 3.5) that a
  direct `verify-bundle.sh build` with ZIG unset leaves pass_zig empty
  does not hold: the pass's `case` stops the build pass with "error: the
  build pass needs the build's zig, and env.sh found none (ZIG_BIN,
  PATH)" when `$ZIG` is empty (verify-bundle.sh:164 at 73676a7), and
  env.sh exits when ZIG_BIN names no zig that runs. The guard asked for
  exists; this lane only says so where pass_zig is set. Every guard body
  is indented deeper than its `if` (checked), so the transform's `fi`
  matching is the shell's.
- **F-RZ7 (V).** N7, delta, conda-forge zig 0.17.1 (lib dir in the
  env) and upstream zig 0.17.1 (PyPI ziglang) with one
  ZIG_GLOBAL_CACHE_DIR: `zig cc -shared` and `zig c++ -shared` after the
  other zig rebuilt compiler_rt (3.4 s) and libc++/libc++abi/libunwind
  (12.4 s), 2 and 13 new o/ entries, each zig's archives different
  (sha256); either zig's warm runs added nothing and kept working
  (shared libraries load and run), in both orders. `zig cc -c` and
  `zig c++ -c` with no local cache dir (a user's R CMD INSTALL) reuse
  the other zig's object (0 new entries). Each zig's own object of the
  same source, in separate caches, for x86_64 and aarch64 linux,
  x86_64 windows and aarch64 macos: .text, .rodata and .data identical;
  they differ in .comment (conda-forge's clang names its feedstock
  commit) and debug info (the zig lib dir's paths), and with `-g0` in
  .comment only. So a mixed cache changes no code; only the metadata of
  an object depends on which zig compiled it first.
- **F-RZ8 (V).** R 4.6.2's unix etc/Makeconf.in:174 ALL_CPPFLAGS reads
  no per-target name; src/gnuwin32/fixed/etc/Makeconf:283 has
  `$($*-CPPFLAGS)`, the only automatic variable in a value of R's make
  files outside recipes (grep of Makeconf.in, Makeconf.win, shlib.mk,
  winshlib.mk).
- **F-RZ9 (V).** `b15/cran-scan/` was empty when this stage ran
  (2026-11-29 21:30): the scan lane native runs (ND-6) has not
  delivered. RV9's counts (how many CRAN packages move from tier 1 to
  make) are pending; the rule is in, with unit, check-test and kappa
  tests.
- **F-RZ10 (V).** Posit Package Manager, 2026-11-27, 2026-11-26 and
  2026-11-20 (curl from delta): src/contrib/PACKAGES 200 (5.5 MB),
  bin/windows/contrib/4.6/PACKAGES 200 (jsonlite 2.0.0 there), no macOS
  arm64 4.6 binaries (404; none needed). contract's downloads on delta
  came from the snapshot ("trying URL
  'https://packagemanager.posit.co/cran/2026-11-27/src/contrib/Rcpp_1.1.2.tar.gz'").
- **F-RZ11 (V).** RV14's state is as the spec says: build.zig's
  `/usr/bin/xcrun` and rzig's `/usr/bin/codesign` (zigbuild/tools/rzig/build.zig)
  are the stated macOS exception; vendor-libs.sh's otool,
  install_name_tool and codesign go with RV7 (D3 a); the verify
  scripts keep otool as the independent reader.
- **F-RZ12 (V).** b14-review B7 (kappa, build 14's base and compilers
  archives): a local package with `PKG_LIBS = -L $(B7_SSH2) -lssh2`
  (two arguments) and a static libssh2.a there installs through rzig
  build: its link keeps `-L C:/.../ssh2 -lssh2`, RZIG_TRACE says "lib
  -lssh2 C:/.../ssh2/libssh2.a", and `f()` returns 42. The same with
  the lane's rzig.exe.
- **F-RZ13 (V).** b14-review B4 under Rosetta: rscript-test.sh against
  conda-forge r-base 4.6.2 for osx-64 (`pixi exec --platform osx-64`,
  its compiled Rscript an x86_64 Mach-O), omicron: 75 passed, 0 failed.
- **F-RZ14 (V).** The bootgate lists during a real bootstrap (delta,
  `R_ZIG_BOOTGATE_LIST=1 pixi run build` on a fresh tree):
  `<stamp>.check.list` and `<stamp>.stamp.list` written beside the
  stamp in build/zig-cache/.../local/r-zig-bootstrap/.
- **F-RZ15 (V).** smoke-test.sh with `RZIG_SMOKE_CRAN=1` (b14-review,
  never run): delta, the lane's slim tree, "ok: CRAN Rcpp, data.table,
  quadprog from source through rzig".
- **F-RZ16 (V).** chore-review-consistency F11, delta: `R_BLAS=openblas
  pixi run -e openblas configure` exits 1 with "error: no config capture
  for R_BLAS=openblas: the openblas flavor uses the internal-BLAS config
  (run this in the default, full or minimal environment)", and
  gen-subst.sh with "error: no vendored config for R_BLAS=openblas: ...".
- **F-RZ17 (V).** chore-review-consistency F15, delta: verify-recommended.sh
  with no objdump on PATH (and CONDA_PREFIX unset: env.sh rebuilds PATH
  from the env when it is set, so the env's binutils come back) prints
  "note: no objdump: the recommended packages' glibc ceiling is not
  checked (an error in CI)" and exits 0; with CI=true, "error: ... (CI:
  every check must run)" and exit 1.
- **F-RZ18 (V).** RV3's capture, delta: `pixi run configure` and
  gen-subst.sh in the default env give a linux-x86_64-slim dir whose
  only difference from the vendored one is the four compiler lines
  (`diff -r`): config.h's and subst.txt's CC_VER ("clang version 22.1.8
  (https://github.com/conda-forge/clangdev-feedstock fb53dd8...)") and
  FC_VER ("flang version 23.1.5"). With config.h's CC_VER line set to a
  compiler name, `pixi run build` stops in configure with
  "error: zigbuild/config/linux-x86_64-slim/config.h: #define CC_VER
  "clang version 21.1.8", not "@CC_VER@"" and the line that says what to
  write. build.zig has no `-Dtarget` (the target is the host's), so the
  Windows path cannot be configured from linux.
- **F-RZ19 (V).** RV8 in R's build, delta, full: tcltk.so's NEEDED are
  libR.so, libtcl8.6.so, libtk8.6.so, libc.so.6, all bare names, RUNPATH
  `$ORIGIN/../../../lib:$ORIGIN/../../../..`; with DISPLAY unset
  `library(tcltk)` loads it (dyn.load binds every Tcl and Tk symbol, R
  loads with RTLD_NOW) and `.Tcl("info patchlevel")` is 8.6.13;
  verify-tree (full) and smoke (full) pass. Tk's window was not opened
  (no X server or xvfb-run on delta).

- **F-RZ20 (V).** RV5's oracle, delta (stage2/scripts/rv5-oracle.sh):
  R 4.6.2 extracted by the old fetch tool and patched by the old
  zig-build.sh loop (GNU patch 2.8, `-p1 -f -F0`) against `zig build
  fetch -Dfetch-only` (patch.zig): `diff -r --no-dereference` empty; the
  two stamps byte-identical (`sha256sum *.patch`'s text, 18 lines); kind,
  mode and link target of all 5,459 entries identical; the 5,110 files no
  patch touches keep the same (tar) times. 18 patches, 16 files, 49 hunks.
  The tool's first run, its compile included: 56 s.
- **F-RZ21 (V).** RV5's other cases, delta: a tree the old zig-build.sh
  stamped is kept as it is (a marker file stays; "R source at ..., with
  the 18 patches of ..."); `zig build` on a pristine tree (rattler-style:
  GNU tar's extraction and the empty stamp) stops with "build/R-4.6.2 does
  not carry the patch series zigbuild/patches/R-4.6.2 (its stamp,
  .r-zig-patches): run `zig build fetch` ..."; `zig build fetch` then
  applies the series in place (the marker stays) and the tree equals the
  oracle's; an already patched tree given the empty stamp fails with
  "error: 0001-user-library-xdg.patch did not apply to
  .../src/library/base/R/library.R (HunkFailed)", exit 1, no stamp.
  fetch.zig's unit tests (prepare: extracted and patched, applied kept,
  pristine applied in place with the file's mode kept, a changed series
  extracted again, a failing hunk without stamp, a path outside the
  tree refused) and rsource.zig's pass.
- **F-RZ22 (V).** HL2's build trace, delta, the slim build with RV5, RV6
  and RV7 (`strace -f -e trace=execve` of `bash scripts/zig-build.sh`,
  250 successful execve): no program outside the worktree at all (no
  /usr/bin, no /bin path). The env's: bash, sed, dirname, uname, tr,
  cksum and cat (zig-build.sh and env.sh), zig, flang (its version line),
  strip (49, the vendored libraries, by path); zig's cache: fetch,
  configurer, maker, bootgate (53), vendor (2); the tree's bin/R (44, a
  `#!/bin/sh` script, so the kernel's /bin/sh, R's own launcher) with
  bin/exec/R, and bin/Rscript. The trace with RV5 and RV6 only (before
  RV7) had, besides, vendor-libs.sh's cp, chmod, mkdir, find, head, grep
  and patchelf, all the env's; neither has an iconv, rm, unzip, gzip, sh
  or patch. Before HL1, build.zig ran `iconv` by name, the host's
  /usr/bin/iconv (b14-review B14).
- **F-RZ23 (V).** HL1, delta: the slim tree has no utils/iconvlist;
  `writeLines(iconvlist())` gives the same 670 names from the old tree
  (with the file: the build machine's glibc list) and the new one
  (libiconv's own list either way: HAVE_ICONVLIST); verify-tree's new
  check and smoke's new assertion pass.
- **F-RZ24 (V).** RV6's oracle, delta: the slim tree against the old
  path's (both SOURCE_DATE_EPOCH=1764000000; compare-trees.sh): kind,
  mode and link target of every other entry identical; differences:
  utils/iconvlist gone (HL1); share/zoneinfo's modes 664/775 under
  delta's umask 002 where unzip restored the zip's 644/755 (fixed by
  D-RZ14: in the final build every entry but utils/iconvlist has the old
  path's kind, mode and link target); the 106 afm.gz differ in bytes
  (std's deflate, 4,014 against 3,967 bytes for Courier) and are equal
  after gunzip; base.rdb/rdx (F-RZ25's fix); and, besides,
  build-time stamps the old path has too (F-RZ29) and the vendored
  libraries conda rewrote with each env's own prefix (the two trees were
  built in two pixi envs; RV7's oracle uses one, F-RZ27). `pixi run
  check` (unix: `@executable`, `@writable`) passes.
- **F-RZ25 (V).** A host leak the old path has too: on delta, where an
  R user library ~/.local/share/R/linux-64-zig/4.6 existed (made
  2026-11-29 22:46 by some other run), the bootstrap's base.rdx kept it
  in `.lib.loc` ("/home/luciorq/.local/share/R/linux-64-zig/4.6",
  "library"), and verify-tree failed on both the old path's tree and the
  first new one ("lib/R/library/base/R/base.rdx (its objects,
  uncompressed): /home/luciorq/.local/share/R/linux-64-zig/4.6"). Any
  build machine whose user has this R's user library shipped it. With
  D-RZ23 `.lib.loc` is "library" alone and verify-tree passes.
- **F-RZ26 (V).** `zig objcopy --strip-debug` (zig 0.17.1, delta) on the
  env's libcurl.so.4, libicuuc.so.78, libgcc_s.so.1, libstdc++.so.6:
  "error: unimplemented", an empty output.
- **F-RZ27 (V).** RV7's oracle on delta (stage2/scripts/rv7-oracle.sh:
  vendor-libs.sh from the stage-1 tree on a copy of the tree build.zig
  vendored, in the same env): "same files, same bytes" for slim (1,985
  files, 49 libraries vendored), full (2,405), minimal (1,427) and
  slim-openblas (1,992); verify-tree and smoke pass on all four, `pixi
  run check` on slim. A stale copy (a 5-byte lib/libz.so.1) is gone
  before the bootstrap and the env's, stripped, is there after; a second
  build skips the bootstrap ("not running it again"), runs both vendor
  steps (16 s in all), and verify-tree passes again. Against the old
  path's trees (built in another pixi env), the vendored libraries
  differ only where conda wrote each env's own prefix into them at
  install (libcurl, libcrypto, libtinfo, libtcl8.6 and the like name
  ~/rz/b15-rzig-old/.pixi/envs/<env> or ~/rz/b15-rzig/.pixi/envs/<env>),
  and share/licenses/SOURCES with their sha256.
- **F-RZ28 (V).** RV7's reader and closure on real trees of every
  platform, delta: build 14's baseline archives (CI run 46319705915),
  their vendored files moved to a fake env, `vendor copy --os <os>`
  (stage2/scripts/rv7-archives.sh): the same files as vendor-libs.sh had
  copied for linux-64 (49), linux-aarch64 (49), osx-arm64 (41), osx-64
  (41), osx-arm64 minimal (19), win-64 (29, libomp.dll by --omp),
  win-arm64 (16) and win-64 minimal (24, no --omp). Every other name the
  binaries need is the system's (glibc's; macOS frameworks, libSystem,
  libc++, libobjc, libresolv; Windows' KERNEL32 and the rest, api-ms-win-*
  on arm64); no delay import names an env DLL.
- **F-RZ29 (V).** Two bootstrap outputs the old path has too that are
  not reproducible under a fixed SOURCE_DATE_EPOCH: methods'
  `.__C__sourceEnvironment` prototype keeps `dateCreated` (the bootstrap's
  wall clock), and tools' help for Rd2HTML keeps a `\Sexpr` date
  ("2026-11-30 at 03:59:13" against "04:25:13"). Not changed here (a
  reproducibility item for the docs/next wave).
- **F-RZ30 (V).** zig 0.17.1's `std.Io.File.Permissions.setReadOnly`
  and `readOnly` do not compile for Windows ("root source file struct
  'os.windows' has no member named 'FILE_ATTRIBUTE_READONLY'"): found by
  cross-compiling bootgate, vendor and fetch (and their tests) for
  x86_64 and aarch64 windows-gnu, x86_64 and aarch64 macOS and both
  linux arches on delta (D-RZ25); all compile now.
- **F-RZ31 (V).** RV9's scan (stage 2; lane native's b15/cran-scan,
  ND-6, 5,722 CRAN and 524 Bioconductor 3.23 packages with
  NeedsCompilation; stage2/scripts/rv9-scan.sh, delta): every package
  with a src/Makevars and no configure or src/Makefile (2,708) and every
  one with a Makevars.ucrt or .win and no configure.win/.ucrt or
  Makefile.win/.ucrt (2,072), as a stub (its DESCRIPTION and Makevars
  files, its other src/ members empty), `rzig build --classify` with
  73676a7's rzig and with this lane's: the same tier for all 4,780 (unix
  515 make, 2,193 makevars; Windows 464 make, 1,608 makevars, against
  build 14's win-64 Makeconf: a Windows stub's file as src/Makevars and
  R_ARCH=/x64, since `rzig build` takes the host's OS). No Makevars file
  of any of the 6,246 sets a `<stem>-CPPFLAGS`; 125 mention an automatic
  variable, and those of scanned packages were make before already (for
  their rules); the rest belong to packages with a configure script,
  whose Makevars is written at install. So RV9 changes no CRAN or
  Bioconductor package's tier today; it keeps a future one (or a user's
  ~/.R/Makevars) from losing a flag silently.

Test stage (2026-11-30):

- **F-RZ32 (V).** RV5 on Windows (kappa, test/scripts/rv5-oracle.sh and
  kappa-crlf.sh): 73676a7's fetch plus MSYS's GNU patch 2.8.1 against the
  lane's fetch give the same tree (5,467 entries: kind, mode, link
  target; bytes; the 5,130 files no patch touches keep their times, the
  16 links are copies, as before). Only the stamp differs: MSYS's
  sha256sum writes `<hex> *<name>` (binary mode) where rsource.zig, as
  unix's sha256sum, writes `<hex>  <name>`. So a Windows tree stamped by
  73676a7's zig-build.sh is `.other`, and `zig build fetch` extracts it
  again, once ("does not carry the patch series ...: extracting it
  again", then the same tree). D-RZ11's "stays valid" holds on linux
  and macOS; rsource.zig's header comment now says so (comment only, no
  code change: one re-extraction of a pre-RV5 Windows tree, under a
  minute; CI's trees are fresh). The autocrlf case: a clone of build14
  (= 73676a7) on kappa with `core.autocrlf=true`: `git ls-files --eol`
  gives `i/lf w/lf attr/text eol=lf` for the 18 patches, their bytes
  are the worktree's (the lane changes no patch), and their sha256 are
  the stamp's. The same patches saved with CRLF (1,365 CRs): fetch
  applies them and the tree equals the LF one (patch.zig drops a
  trailing `\r`). Windows also: `zig build` refuses a tree without the
  stamp with the text "build/R-4.6.2 does not carry the patch series
  zigbuild/patches/R-4.6.2 (its stamp, .r-zig-patches): run `zig build
  fetch` ..."; fetch applies the series in place to a pristine tree;
  an already patched tree with the empty stamp: "0001-user-library-xdg.patch
  did not apply to ...library.R (HunkFailed)", exit 1, no stamp.
- **F-RZ33 (V).** The trees built in this stage against build 14's CI
  archives (test/scripts/cmp-base.sh, cmp-base-norm.sh): the same paths
  but utils/iconvlist on linux-64 slim and minimal, osx-arm64 and osx-64
  slim; share/zoneinfo the same bytes; the 106 afm.gz equal after
  gunzip. Modes differ only for files the build takes from the
  repository (zigbuild/config/<dir>/Rconfig.h, zigbuild/toolchain/licenses/*,
  rzig's libstdcxx-shim headers, share/zig/rpkg/*.zig: 0640 here) and
  for bin/R, bin/Rscript and lib/R/bin/Rscript (0751 here), because the
  copies came from gamma's worktree, whose files are 0640 (umask 027),
  where CI checks out 0644. Not this lane's: F-RZ34's tree from 73676a7,
  built from a copy with the same modes, has the same modes. The build
  carries the checkout's file modes into the tree (as before this lane).
- **F-RZ34 (V).** RV6's oracle on osx-arm64 (omicron;
  test/scripts/omicron-old.sh, cmp-trees.sh): 73676a7's slim tree (GNU
  patch; the system's rm, cp, chmod, unzip, gzip and `iconv -l`;
  vendor-libs.sh) against the lane's, same lock, same copy modes, same
  host: every entry's kind, mode and link target equal but
  utils/iconvlist (2,226 against 2,225 entries); the 106 afm.gz equal
  after gunzip. Other bytes that differ: the 9 vendored dylibs into
  which conda wrote each env's own prefix, rzig and its five links (the
  lane's rzig), every base package's DESCRIPTION and Meta/package.rds
  (the `Built:` time), methods.rdb/.rdx and tools' help .rdb (F-RZ29),
  share/licenses/SOURCES (those dylibs' sha256). The same classes as
  delta's (F-RZ24); no user library on omicron, so base.rdb is equal
  (F-RZ25's case does not arise there).
- **F-RZ35 (V).** RV7's oracle (73676a7's vendor-libs.sh on a copy of
  the tree vendor.zig vendored, in the same env) gives "same files, same
  bytes" on every platform tested: linux-64 slim, full, minimal,
  slim-openblas (1,985, 2,405, 1,427, 1,992 files; 49, 58, 22, 52
  libraries); linux-aarch64 slim (1,985; 49); osx-arm64 slim and full
  (1,967 and 2,390; 41 and 52, full's libncurses.6.dylib rewritten to
  `@loader_path/libtinfo.6.dylib` and re-signed ad hoc by both to the
  same bytes); osx-64 slim (1,967; 41); win-64 slim, full and
  slim-openblas (1,921, 2,959, 1,925 files; 29, 35, 30 DLLs: libomp.dll
  in all three, openblas.dll with VCRUNTIME140.dll in slim-openblas;
  full's tcl86t.dll and tk86t.dll stay in Tcl/bin). So D-RZ21's per-OS
  fallback is not needed anywhere; vendor-libs.sh stays deleted. The
  win-64 slim tree has the same 1,921 files as build 14's
  windows-latest zip, its share/zoneinfo the same bytes, its 106 afm.gz
  equal after gunzip with gzip -9n's header.
- **F-RZ36 (V).** linux-aarch64 under qemu-user (docker `--platform
  linux/arm64` on delta, ubuntu 24.04): the unit tests cross-built on
  delta for aarch64-linux-gnu and run there: rzig 252/252, fetch (with
  patch.zig and rsource.zig) 12/12, bootgate with fsops 5/5, vendor 4/4.
  RV5's oracle with the two fetch tools cross-built for aarch64 and the
  aarch64 env's GNU patch 2.8 (test/scripts/arm-rv5.sh): diff -r
  identical, stamps identical, 5,459 entries' kind, mode and link
  target identical, the 5,110 files no patch touches the same times; an
  old-stamped tree kept; an already patched tree with the empty stamp:
  HunkFailed, exit 1, no stamp. (The pristine-in-place case did not run
  there: ubuntu's tar failed under qemu as root, "Cannot open: Invalid
  argument"; it ran on the four other platforms.) `zig build fetch` under
  qemu compiles build.zig's configurer for about 50 minutes per tree, so
  the oracle with five trees was stopped and run with the cross-built
  tools instead. The slim build itself under qemu (`pixi run build`, a
  fresh tree): 3,576 s, then verify-tree, smoke and RV7's oracle pass
  (49 libraries, "same files, same bytes", 1,985 files).
- **F-RZ37 (V; cause I).** On Windows the bootstrap's gate (M-19) never
  skips: a second `pixi run build` with nothing changed runs the whole
  bootstrap again (kappa, "R bootstrap: base mklazycomp success 13s",
  no "not running it again"; delta, omicron, omicron-rosetta and the
  arm64 container skip it). Not this lane's: 73676a7's tree, built twice
  on kappa with `R_ZIG_BOOTGATE_LIST=1` (test/logs/kappa/diag/), does
  the same. bootgate's lists (the first build's `.stamp.list` against
  the second's `.check.list`) show why, for both trees: the staged
  library payload's path (zig's cache names it by content; key line 2)
  is another one, and R.dll, R.exe, Rblas.dll, Rlapack.dll,
  Rgraphapp.dll, the front ends and modules/x64's DLLs have new times
  (the same sizes). The build's summary shows "WriteFile base/R/Rprofile"
  (the staged payload) and "win import library for R.dll" (rzig
  dlltool, a Run step) running again, so R's DLLs and what links them
  are made again on every build (I: the import library's bytes change
  from run to run). 73676a7's lists differ in 51 lines, this lane's in
  22: the vendored DLLs no longer differ (vendor.zig's remove and copy
  around the gate). Cost: about three minutes per Windows build; the
  tree is the same. For the next wave (a Windows reproducibility item:
  the import library and the payload).

Review and fix stage (2026-11-30; the review's findings F1 to F4):

- **F-RZ38 (V).** (review F1) zig 0.17.1 keeps the result of a
  configure run that did not poison the cache, keyed on the -D options
  and the build files only (lib/zig/compiler/Maker.zig:1232-1246: the
  key; std/Build.zig:216-223: `poisonCache`; `-l` and the step names are
  not in the key). build.zig's refusal (no tree, or a tree without the
  series) returned before `b.graph.poisonCache()`, so a refused `zig
  build -Dprefix=P` stayed refused after the `zig build fetch` its text
  asks for, until the -D set or build.zig changed. 73676a7 had it for a
  missing tree; RV5 extended it to pristine and stale trees.
  scripts/zig-build.sh and the recipe were not affected: they run `zig
  build fetch -Dfetch-only` first and then a configure that poisons the
  cache. Fixed by D-RZ26. delta, b15/lanes/rzig/fix/scripts/f1-cache.sh
  (a fresh copy, CONDA_PREFIX unset, so a configure past the refusal
  stops at once at "CONDA_PREFIX not set"): with conda-forge zig and with
  upstream zig 0.17.1, no tree: refused, `zig build fetch` extracts and
  applies, the same command then configures; a pristine tree (tar, the
  empty stamp): refused, fetch applies the series in place, the same
  command then configures; `--cache-poison=disallowed`: -Dfetch-only's
  configure is pure (cached), a refusal's panics "cache poisoned". The
  same test with the lane's build.zig before the fix (the poisonCache
  lines removed): both "the same command after fetch" cases FAIL (the
  refusal came back from the cache) and the refusal does not poison the
  cache, so the review's finding is reproduced. (I) The Test stage's rv5-oracle.sh ran
  `zig build` on a pristine tree and then on the same tree without a
  stamp, under the same key, so its second refusal ("one without a
  stamp", F-RZ21, F-RZ32, F-RZ36) may have been the first one's cached
  result; the two texts are the same. The fix stage's rv5-oracle.sh (now
  with the case "the refused command again, after fetch") ran both
  refusals with the fix: both refused with the text, and after fetch
  the same command configured ("configured past the refusal").
- **F-RZ39 (V).** (review F2) fsops.zig's `@fresh-tree` test wrote its
  source with mode 0555 through `writeFile`, which the umask masks, and
  expected the copy to be exactly 0755; the copy is made with the
  source's mode plus u+w, which the umask masks too (as `cp -R`'s). Under
  umask 027 (gamma's): source 0550, copy 0750, the test failed, so
  `pixi run rzig-test` failed there; the lane's hosts had umask 002 or
  022. The op is right; the test was not. Fixed by D-RZ27. delta: the
  pre-fix test under umask 027 "4 passed; 0 skipped; 1 failed"
  (@fresh-tree); the fixed one 5/5 under umask 027 and 022, and
  `pixi run rzig-test` under umask 027 passes. The test binary
  cross-built on delta: omicron (osx-arm64, and osx-64 under Rosetta,
  signed ad hoc first) 5/5 under umask 022 and 027; kappa (win-64) 5/5
  (the changed lines are compiled out on Windows).
- **F-RZ40 (V).** (review F3) CONVENTIONS.md's new sentence (D-RZ24)
  listed, on macOS, only xcrun and the vendoring's install_name_tool and
  codesign, but R's build also builds rzig through
  zigbuild/tools/rzig/build.zig, whose macOS step (:89-92) is `/bin/sh -c
  "cp ... && chmod u+w ... && /usr/bin/codesign --force --sign - ..."`:
  a build-time shell (by its absolute path), cp and chmod from PATH, and
  codesign for rzig. F-RZ11 named it as the stated exception; the
  sentence left it out. Fixed by D-RZ28: the sentence names it.
- **F-RZ41 (V).** (review F4) scripts/env.sh's R_ZIG_CRAN comment said
  the snapshot date moves at each release "(RELEASE.md)", but
  .github/devdocs/RELEASE.md has no such step (`grep -n
  "R_ZIG_CRAN\|snapshot\|packagemanager"`: nothing, in this worktree and
  in lane release's wt/b15-release on 2026-11-30); the line is this
  lane's text for lane docs (D-RZ9). Fixed by D-RZ29.
- **F-RZ42 (V).** The proposed commits (D-RZ30, b15/lanes/rzig/COMMITS.md).
  gamma, commits/tools/rehearse.sh: the 13 steps staged in a throwaway
  repository (base `git archive 73676a7`, the worktree's files over it,
  `git write-tree` for each commit): every `git apply --cached` applies,
  nothing is left unstaged, the last tree equals the worktree's files.
  delta, commits/tools/per-commit.sh on each of the 13 trees (lock
  0b512c3435b4 in all): `pixi install --locked`, `zig fmt --check`,
  `bash -n` of the lane's shell scripts, `zig build -l` (build.zig
  compiles and configures linux-64 slim against a patched R tree: the 8
  top-level steps, check among them) and `pixi run rzig-test`: all pass
  on all 13. rzig's unit tests 251 in commits 1 and 2, 252 from commit 3
  (RV9's test); check-test.sh 67 then 68; fetch's tests 5 before
  commit 6, 12 from it; bootgate's 5 from commit 9; vendor's 4 from
  commit 10.

## Tests

pixi.lock 0b512c3435b4 (unchanged) on every host. delta: Ubuntu 26.04,
x86_64; omicron: macOS 26, arm64 (the project under ~/.pixi, LuLu's
allowed directory); kappa: Windows 11, x86_64.

| host | what | result |
|---|---|---|
| delta | `zig fmt --check` zigbuild/tools/rzig, fetch.zig, build.zig | clean |
| delta | `pixi run rzig-test`, conda-forge zig 0.17.1 | 252/252 unit tests (250 at the base, + RV1's and RV9's), fetch.zig 7/7, check-test.sh 68 passed, 0 failed (+ RV9's case), link-objects-test ok |
| delta | `ZIG_BIN=<fetch-zig's> pixi run rzig-test` (upstream zig 0.17.1) | 252/252, 7/7, 68/0 |
| delta | fetch.zig's pins test with recipe.yaml's sha256 changed (a copy) | fails, as it should |
| kappa | rzig-test.exe (cross-built from delta, x86_64-windows-gnu) | 222 passed, 30 skipped (unix-only), 0 failed |
| kappa | rzig.exe as gcc.exe, PATH System32 only | `zig-cc: no zig (ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's bin, R_HOME/bin/toolchain/zig, ...)`, 127; with R_ZIG_TOOLCHAIN_ENV naming a missing dir, one warning then the text |
| delta, kappa | RV1 bench and parity | F-RZ1 |
| delta, omicron | RV2 fetch without the checksum file, then `-Dpin-r-checksum` | F-RZ2 (delta the same: exit 1 and the text, tarball kept; the pinned file equal to the committed one; extracted) |
| delta | `R_ZIG_BOOTGATE_LIST=1 pixi run build` (slim, fresh tree), verify-tree, smoke, `R_compiled_by()` | pass; F-RZ3, F-RZ14 |
| delta | `pixi run rzig-test <tree>` with and without `RZIG_SMOKE_CRAN=1` | pass; F-RZ15 |
| delta | `pixi run package-toolchain`, `pixi run verify-package` (toolchain and build passes) | pass (216 s) |
| delta | verify-bundle.sh before RV10 (with RV4's two lines) on the same archives | pass; its `==` lines equal the lane's but for temp dir names and one zig cache size (199 vs 198 MB) |
| delta | contract, pkg-parity, hermetic (RV11: the 2026-11-27 snapshot) | pass (contract 181 s, pkg-parity 149 s; fixtures cli 3.6.6 and others from the snapshot; hermetic's R6 2.6.1 from it through `env -i`) |
| delta | recommended, verify-recommended | pass (15 packages); F15: F-RZ17 |
| delta | `pixi run -e full build`, verify-tree, smoke, tcltk | pass; F-RZ19 |
| delta | RV3 capture and negative | F-RZ18 |
| delta | F11 | F-RZ16 |
| delta | shellcheck of the changed scripts against the base | the same counts but check-test.sh +1 (an SC2016 note on the new literal `$(@D)` printf, as the existing line 183's) |
| delta | N7 | F-RZ7 |
| omicron | `pixi run build` (slim), verify-tree, smoke, `R_compiled_by()` | pass; F-RZ3 |
| omicron | RV2 | F-RZ2 |
| omicron | package-toolchain, verify-package (both passes) | pass (308 s) |
| omicron | contract on the snapshot | pass ("contract program ran to the end", 11 downloads from packagemanager.posit.co/cran/2026-11-27) |
| omicron (Rosetta) | B4 | F-RZ13 |
| kappa | RV9 per-file flag, build 14's archives then the lane's rzig.exe | F-RZ5 |
| kappa | B7 | F-RZ12 |
| delta | `pixi run -e pkg conda-package` (linux-64; r-zig-tcltk is `-Dtcltk`) | pass: 7 outputs (build number still 14), every output's tests passed; r-zig-tcltk's tcltk.so NEEDED libR.so, libtcl8.6.so, libtk8.6.so, libc.so.6 by name. Its overlinking warnings (libR.so, libc.so.6) are lane recipe's SF items |
| delta (stage 2) | the old path (the stage-1 tree: GNU patch, coreutils, unzip, gzip, iconv, vendor-libs.sh): `pixi run build` for slim, full, minimal, openblas with SOURCE_DATE_EPOCH=1764000000 | the reference trees (380, 226, 220, 210 s) |
| delta (stage 2) | RV5 oracle: GNU patch's tree against `zig build fetch -Dfetch-only` | F-RZ20, F-RZ21 |
| delta (stage 2) | `zig test` fetch.zig (with patch.zig) and rsource.zig; bootgate.zig with fsops.zig; vendor.zig | 12/12, 5/5, 4/4 (conda-forge zig 0.17.1) |
| delta (stage 2) | RV5 + RV6 slim build under strace, then `pixi run check` | build pass; check pass (196 s); F-RZ22 (the trace before RV7) |
| delta (stage 2) | RV5 + RV6 + RV7 slim (strace), full, minimal, openblas: build, verify-tree, smoke, RV7's oracle, the tree against the old path's | all pass; F-RZ22, F-RZ23, F-RZ24, F-RZ27; slim's stale copy, rebuild (bootstrap skipped) and check pass |
| delta (stage 2) | vendor.zig's closure on build 14's archives (linux-64, linux-aarch64, osx-arm64, osx-64, osx-arm64 minimal, win-64, win-arm64, win-64 minimal) | F-RZ28 |
| delta (stage 2) | `zig objcopy --strip-debug` on four env libraries | "unimplemented" (F-RZ26) |
| delta (stage 2) | `pixi run rzig-test`, conda-forge zig 0.17.1 and upstream zig 0.17.1 (`ZIG_BIN=$(pixi run fetch-zig)`), the final code | both: 252/252 rzig unit tests, fetch 12/12, bootgate with fsops 5/5, vendor 4/4, check-test.sh 68 passed 0 failed, link-objects ok |
| delta (stage 2) | bootgate, vendor, fetch and their tests built for x86_64/aarch64 windows-gnu, x86_64/aarch64 macOS, x86_64/aarch64 linux (`--test-no-exec` for the tests) | all compile (after F-RZ30) |
| delta (stage 2) | the final slim build (the bootstrap runs again: bootgate's path in the key), its tree against the old path's, verify-tree, smoke, RV7's oracle | pass; entries equal but utils/iconvlist; zoneinfo's modes as unzip's; afm.gz's first 10 bytes as gzip -9n's; oracle "same files, same bytes (1985 files)" |
| delta (stage 2) | RV9's scan: 4,780 stubs, `rzig build --classify` with 73676a7's and the lane's rzig | F-RZ31: no tier changes |
| delta (stage 2) | `pixi run -e pkg conda-package` (linux-64), the final code | pass (1,016 s): 7 outputs, every output's tests passed (r-zig-slim's new iconvlist check among them); rattler's pristine tree got the series in place ("Applied the 18 patches of the series to $SRC_DIR/build/R-4.6.2") with no patch, unzip or gzip in the build env; no vendor step ran (the prefix is the env) |
| delta (stage 2) | shellcheck 0.11.0 (`pixi exec`) of zig-build.sh, verify-tree.sh, smoke-test.sh, hermetic-check.sh, package-standalone.sh, env.sh, verify-helpers.sh, recipe/build.sh, configure-only.sh, rzig/test.sh against the stage-1 tree | the same counts, zig-build.sh one fewer (2 to 1) |

## Test stage (2026-11-30)

The full test plan of every done item (rzig-review RV1 to RV16, N7;
hostleaks-small HL1, HL2, SF1) on its hosts, on the lane's final code:
fresh copies of wt/b15-rzig (no build/, no dist/, R's tarball in
build/), so every build fetched, patched and bootstrapped from scratch.
Scripts and logs: `b15/lanes/rzig/test/` (scripts/, logs/<host>/). The
oracles use 73676a7's tree (`git archive 73676a7`): its fetch.zig, its
zig-build.sh patch loop with GNU patch, its scripts/vendor-libs.sh. Lock
0b512c3435b4 on every host (pixi install --locked; the same sha after
every chain); omicron-rosetta's copy re-solves for `platforms =
["osx-64"]` (its lock 2e427729892b: 191 osx-64 packages, none outside
0b512c3435b4's). Stage 1's kappa runs of rzig.exe (RV1, RV4 = SF1, RV9,
B7) were not repeated: rzig's sources have not changed since (their
times, 2026-11-29 21:59 and before). The one change this stage made is
rsource.zig's header comment (F-RZ32), after the delta, omicron and
arm64 runs and before kappa's builds (comment only; `zig fmt --check`
clean).

| host | what | result |
|---|---|---|
| delta | `pixi install --locked` (default, full, minimal, openblas, pkg); `zig fmt --check` of build.zig, zigbuild/tools/*.zig, rzig, patch.zig | pass; clean |
| delta | `pixi run rzig-test` with conda-forge zig 0.17.1 and with upstream zig 0.17.1 (`fetch-zig`) | both: 252/252 rzig, fetch 12/12, bootgate with fsops 5/5, vendor 4/4, check-test.sh 68 passed 0 failed, link-objects ok |
| delta | RV5's oracle (test/scripts/rv5-oracle.sh: 73676a7's fetch + GNU patch 2.8 against `zig build fetch -Dfetch-only`) | diff -r identical, stamps identical, 5,459 entries' kind/mode/link and 5,110 untouched files' times identical; an old-stamped tree kept; `zig build` refuses a pristine tree and one without a stamp; fetch applies the series in place (same tree); an already patched tree with the empty stamp: HunkFailed, exit 1, no stamp |
| delta | slim from a fresh tree under `strace -ff -e trace=execve` (`bash scripts/zig-build.sh`, fetch included), test/scripts/trace-scan.sh | build pass (801 s, "Applied the 18 patches of the series"); 791 successful execve, every one inside the worktree (the env, build/'s zig caches, the tree), no /usr/bin or /bin path; no iconv, rm, cp, unzip, gzip, sh, patch, chmod, mkdir, find or patchelf; the env's strip 49 times by path; `#!/bin/sh` only for R's own launchers, lib/R/bin/R (44) and the prefix's bin/Rscript (1) (HL2, F-RZ22 holds on the final code) |
| delta | verify-tree, smoke, `R_compiled_by()`, `iconvlist()` | pass; clang 22.1.8 (conda-forge) and flang 23.1.5; 670 names, UTF-8 among them, no utils/iconvlist |
| delta | the tree against build 14's CI archive (slim, minimal), share/zoneinfo against `unzip` of zoneinfo.zip (umask 002), Courier.afm.gz's header | F-RZ33; zoneinfo the same names and modes as unzip's; `1f 8b 08 00 00 00 00 00 02 03` |
| delta | RV7's oracle (73676a7's vendor-libs.sh on a copy of each tree) | same files, same bytes: slim 1,985 (49 libraries), full 2,405 (58), minimal 1,427 (22), slim-openblas 1,992 (52) |
| delta | `pixi run build --summary all` again; a stale lib/libz.so.1 then `pixi run build`; verify-tree | no step names iconv (HL1); bootstrap skipped, unvendor and vendor ran; libz.so.1 is the env's, stripped; pass |
| delta | `pixi run check` (unix: `@executable`, `@writable`) | pass (204 s) |
| delta | package-toolchain, verify-package (RV4's texts, RV10's guards) | pass |
| delta | contract, pkg-parity, hermetic (RV11: Posit 2026-11-27) | pass |
| delta | recommended, verify-recommended; `RZIG_SMOKE_CRAN=1 pixi run rzig-test <tree>` | 15 packages, pass; "ok: CRAN Rcpp, data.table, quadprog from source through rzig" |
| delta | RV2: no checksum file, then `-Dpin-r-checksum` | exit 1 with the text, the tarball kept; the pinned file equals the committed one, extracted and patched |
| delta | RV3: `pixi run configure` + gen-subst.sh against the vendored dir; a config.h naming a compiler | only the four compiler lines differ; the build stops with "zigbuild/config/linux-x86_64-slim names a compiler in CC_VER/FC_VER: write the placeholders there ..." |
| delta | HL1's negative: linux-x86_64-slim/config.h without `HAVE_ICONVLIST` | the build stops: "HAVE_ICONVLIST is false, but the variant table (variantFeatures, slim on linux) says true" |
| delta | RV16 F11: `R_BLAS=openblas pixi run -e openblas configure`, gen-subst.sh | exit 1 with the texts |
| delta | full: build, verify-tree, smoke, tcltk.so's dynamic section, `.Tcl("info patchlevel")` (RV8), afm.gz of two builds | pass; NEEDED libR.so, libtcl8.6.so, libtk8.6.so, libc.so.6, RUNPATH relative; Tcl 8.6.13; slim's and full's afm.gz the same bytes |
| delta | minimal and openblas: build, verify-tree, smoke | pass |
| delta | `pixi run -e pkg conda-package` (linux-64) | pass (683 s): 7 outputs, every output's tests passed (r-zig-slim's iconvlist line among them); "Applied the 18 patches of the series to $SRC_DIR/build/R-4.6.2"; the build env has no patch, unzip or gzip; no vendor step |
| omicron (osx-arm64) | rzig-test, conda-forge zig and upstream zig | both: 252/252, 12/12, 5/5, 4/4 |
| omicron | slim from a fresh tree: build, verify-tree, smoke, `R_compiled_by()`, `iconvlist()` | pass (135 s); clang 22.1.8, flang 23.1.5; 672 names, no utils/iconvlist |
| omicron | the tree against build 14's macos-latest archive; zoneinfo against unzip; RV7's oracle | F-RZ33; same names and modes; same files, same bytes (1,967; 41 libraries) |
| omicron | `--summary all` rebuild; a stale lib/libz.1.dylib; check; package-toolchain, verify-package; contract | no iconv step, bootstrap skipped; the env's copy, `codesign -v` ok; pass (108 s); pass; pass |
| omicron | RV2 | as delta |
| omicron | full: build, verify-tree, smoke, RV7's oracle, the tinfo case, readline | pass; same files, same bytes (2,390; 52 libraries); libncurses.6.dylib names `@loader_path/libtinfo.6.dylib` (both tools); `codesign -v` passes for all 52; no env path left; readline 8.3, `capabilities("cledit")` TRUE |
| omicron | RV6's oracle: 73676a7's slim, same copy, lock and host | F-RZ34 |
| omicron-rosetta (osx-64) | rzig-test (x86_64 under Rosetta) | 252/252, 12/12, 5/5, 4/4 |
| omicron-rosetta | RV5's oracle | as delta's: identical (5,459 entries, 5,110 times, stamps), kept, refused, in place, HunkFailed |
| omicron-rosetta | slim from a fresh tree: build, verify-tree, smoke, `R_compiled_by()`, `R.version$arch`, `iconvlist()`; the tree against the macos-15-intel archive; RV7's oracle | pass (203 s); clang 22.1.8, flang 23.1.5, x86_64; 672 names, no file; F-RZ33; same files, same bytes (1,967; 41 libraries) |
| docker linux/arm64 on delta (linux-aarch64) | unit tests cross-built for aarch64-linux-gnu; RV5's oracle with cross-built fetch tools | F-RZ36 |
| docker linux/arm64 | slim from a fresh tree (`pixi run build`: fetch, patch.zig, the bootstrap's ops, vendor.zig on aarch64 ELF), verify-tree, smoke, `R_compiled_by()`, `iconvlist()`, RV7's oracle; the tree against build 14's ubuntu-24.04-arm archive (on delta's side: tar under qemu fails as root) | pass (3,576 s under qemu); clang 22.1.8, flang 23.1.5; 670 names, no utils/iconvlist; same files, same bytes (1,985; 49 libraries); F-RZ33 |
| docker linux/arm64 | `pixi run rzig-test` as is (compiled and run under qemu) | 252/252 rzig, 12/12, 5/5, 4/4, check-test.sh 68 passed 0 failed, link-objects ok (1,570 s) |
| kappa (win-64) | `pixi install --locked`; `pixi run rzig-test` (native Windows: the new tools' unit tests, F-RZ30's path) | pass: 252/252 rzig, fetch 12/12, bootgate with fsops 5/5, vendor 4/4 |
| kappa | RV5: the autocrlf clone, CRLF patches, the oracle against 73676a7 + MSYS GNU patch 2.8.1, the pristine and failing cases | F-RZ32 |
| kappa (heavy-job lock 05:42 to 06:25) | slim from a fresh tree: `pixi run build`, verify-tree, smoke, `R_compiled_by()` (RV3's Windows side), `iconvlist()`, RV7's oracle, the file list against build 14's zip | pass; clang 22.1.8, flang 23.1.5; 374 names, no utils/iconvlist; F-RZ35 |
| kappa | `pixi run build --summary all` again | no step names iconv but R's own Riconv.dll's; the bootstrap ran again: F-RZ37 |
| kappa | `pixi run check` (the Windows check tree by `bootgate op @fresh-tree`, no sh; HL2) | pass: make ran R's tests in the op's output directory (…/check/tests), every comparison OK |
| kappa | package-toolchain, verify-package (RV4's texts, RV10's guards) | pass (the four scenarios; "standalone archives verified (windows/slim ...)") |
| kappa | hermetic (RV11) | pass: jsonlite 2.0.0 win.binary and R6 2.6.1 from `packagemanager.posit.co/cran/2026-11-27` |
| kappa (lock 06:25 to 07:08) | two slim builds with `R_ZIG_BOOTGATE_LIST=1`, then the same with 73676a7's tree | F-RZ37 |
| kappa | full and slim-openblas: build, verify-tree, smoke, R checks, RV7's oracle | pass; F-RZ35 (full: Tcl/Tk in Tcl/bin; openblas: openblas.dll and VCRUNTIME140.dll vendored) |
| CI only | win-arm64 (every item), linux-aarch64 beyond slim (full, minimal, openblas, check, verify-package, conda-package), the conda-package legs off linux-64 (recipe test-win.R's iconvlist line), R built with upstream zig (the upstream-zig legs; here upstream zig ran rzig-test on delta and omicron only), the full tier and the stress suite (RV1's duckdb and mlpack rows, RV9) | not run here |

## Review and fix stage (2026-11-30)

An independent review (read-only) of the whole diff against 73676a7 and
DECISIONS.md found the lane in line with D0 a, D1 a, D3 a, D4 a, D5 a,
D-I1 a, D-H2 a, RV3 without new shell logic, RV10's ZIG guard
(verify-bundle.sh:164) and N7, re-ran `bash -n`, `zig fmt --check` and
the unit tests, and reported four findings. Each was checked here in the
code and by a run, and all four were confirmed and fixed; none was
rejected (F-RZ38 to F-RZ41, D-RZ26 to D-RZ29). The commit split is
D-RZ30, F-RZ42 and b15/lanes/rzig/COMMITS.md. Scripts and logs:
b15/lanes/rzig/fix/ (scripts/, logs/<host>/) and b15/lanes/rzig/commits/.
A fresh copy of the worktree on delta (no build/R-4.6.2, R's tarball in
build/); lock 0b512c3435b4 before and after every chain.

| host | what | result |
|---|---|---|
| delta | `pixi install --locked`; `zig fmt --check` of build.zig, zigbuild/tools/*.zig, rzig, patch.zig; `bash -n` scripts/env.sh | pass; clean |
| delta | `zig test bootgate.zig` (with fsops.zig) under umask 027 and 022; the pre-fix test under umask 027 | 5/5 and 5/5; pre-fix 4 passed, 1 failed (@fresh-tree): F-RZ39 |
| delta | `pixi run rzig-test` with conda-forge zig 0.17.1 under umask 027; with upstream zig 0.17.1 | both: 252/252 rzig unit tests, fetch 12/12, bootgate with fsops 5/5, vendor 4/4, check-test.sh 68 passed 0 failed, link-objects ok |
| delta | the bootgate test binary cross-built for x86_64/aarch64 windows-gnu, x86_64/aarch64 macOS, aarch64 linux | all build |
| omicron (osx-arm64, and osx-64 under Rosetta) | those binaries, umask 022 and 027 (x86_64 signed ad hoc first) | 5/5 in all four runs |
| kappa (win-64) | the x86_64-windows-gnu binary | 5/5 |
| delta | fix/scripts/f1-cache.sh with the fixed build.zig, conda-forge zig and upstream zig | both: every case PASS (refused, fetch, the same command configures; for no tree and for a pristine tree; -Dfetch-only pure, a refusal poisoned) |
| delta | f1-cache.sh with the pre-fix build.zig (conda-forge zig) | the bug reproduced: after fetch the same command is still refused, twice (no tree, pristine); the refusal does not poison the cache |
| delta | fix/scripts/rv5-oracle.sh (73676a7 + GNU patch 2.8 against `zig build fetch -Dfetch-only`, and the "refused command again after fetch" case) | as the Test stage's: diff -r identical, stamps identical (18 lines), 5,459 entries' kind/mode/link and 5,110 untouched files' times identical; an old-stamped tree kept; refused with and without a stamp; fetch applies in place (same tree); the refused command then configures (new case); HunkFailed, exit 1, no stamp |
| delta | slim from the fresh tree (`pixi run build`), verify-tree, smoke | pass (199 s; fetch applied the series, the bootstrap ran, 49 libraries vendored); "installed tree verified (linux/slim)"; "Smoke test passed (linux/slim)" |
| gamma | commits/tools/make-split.py, rehearse.sh: the 13 commits staged in a throwaway repository (base from `git archive 73676a7`) | every step stages; nothing left unstaged; the last tree equals the worktree's files |
| delta | commits/tools/per-commit.sh on each commit's tree: install, fmt, `bash -n`, `zig build -l` (linux-64 slim), rzig-test (on all 13: the test caches made every tree differ) | all pass on all 13: F-RZ42 |
| delta, omicron, kappa | remote scratch | deleted after the runs (delta ~/rz/b15-rzig, no container; omicron ~/rz-b15-rzig; kappa C:\Users\admin\rz-b15-rzig; kappa's heavy-job lock not taken: no job over 2 GB) |

## Text for the docs and release lanes

README.md, the builder paragraph (`R_ZIG_PKG_BUILDER`), RV9:

> `zig` never runs make, and a package or call that needs it (a
> `src/Makefile`, a Makevars rule, a Makevars value with an automatic
> variable such as `$@`, or on Windows a per-file `<file>-CPPFLAGS`)
> stops with the reason.

(The same diff is in `b15/lanes/rzig/readme-rv9.diff`.)

RELEASE.md, the release checklist, RV11:

> Move the CRAN snapshot date of the package tests (scripts/env.sh,
> `R_ZIG_CRAN`, a Posit Package Manager date) to a recent day, and run
> contract, pkg-parity and hermetic once with it.

README.md, the developer section on the test tasks, RV11 (one line):

> contract, pkg-parity and hermetic-check install from a dated CRAN
> snapshot (`R_ZIG_CRAN` in scripts/env.sh); set `R_ZIG_CRAN=https://cloud.r-project.org`
> to test against today's CRAN. The stress suite always uses today's.

.github/devdocs/feat-standalone-toolchain/TODO.md, under N7 (a dated
note; the box can be ticked):

> 2026-11-29 (b15-rzig F-RZ7): tested with both 0.17.1 zigs in one
> ZIG_GLOBAL_CACHE_DIR on delta: separate runtimes, shared objects of
> identical code; harmless, no per-zig cache (D-RZ7).

.github/devdocs/README.md index: a row for `b15-rzig`, "build 15's rzig
lane: rzig def, fetch's checksum rule, compiler-free vendored configs,
tcltk without patchelf, per-target Makevars flags, verify-bundle's
guards, the CRAN snapshot".

Stage 2's texts:

README.md, the developer block (`pixi run build`'s comment), RV5:

> `pixi run build         # zig build, no autoconf/make/gnuwin32 (first
> zig build fetch: R's sha256-pinned source with zigbuild/patches/ applied)`

README.md Goals (optional, D-RZ24: CONVENTIONS.md has it, and README's
Goals point there), HL2:

> On every unix, R's scripts and make's recipes run the system's
> `/bin/sh`, as for any R; R's build takes no other program from the
> host on linux.

.github/devdocs/README.md index row for `b15-rzig` (replacing stage 1's):
"build 15's rzig lane: rzig def, fetch's checksum rule and the patch
series in Zig, compiler-free vendored configs, the bootstrap's file
steps and the vendoring in Zig, no iconvlist, tcltk without patchelf,
per-target Makevars flags, verify-bundle's guards, the CRAN snapshot".

RELEASE.md or the next wave's list (F-RZ29): methods' sourceEnvironment
`dateCreated` and tools' Rd2HTML `\Sexpr` date make two bootstraps of the
same tree differ under a fixed SOURCE_DATE_EPOCH.

Test stage's text for the next wave's list (F-RZ37): on Windows the
bootstrap's gate never skips: R's import library (rzig dlltool) and the
staged library payload are made again on every build, so a rebuild with
nothing changed runs the bootstrap (about three minutes); the same at
73676a7.

Review and fix stage's text for the next wave's list (F-RZ40, D-RZ28):
rzig's ad-hoc signature on macOS (zigbuild/tools/rzig/build.zig) is a
`/bin/sh -c` line with cp, chmod and codesign; make it a Zig copy and a
direct `/usr/bin/codesign` call (codesign signs in place: a small host
tool that copies, makes the copy writable and runs codesign), with
omicron runs of R's and the toolchain's build and the CrowdStrike check
of 2026-10-02.

The RELEASE.md line above (RV11's CRAN snapshot date) is now the only
place that says when the date moves: scripts/env.sh no longer points at
RELEASE.md (D-RZ29), so lane docs must add it when it integrates
RELEASE.md.

## For the Test stage and integration

2026-11-30: the Test stage ran every item below (section "Test stage",
F-RZ32 to F-RZ37); none needed D-RZ21's fallback. What is left is for
integration (the last five items).

- RV5, RV6 and RV7 ran on delta only (DECISIONS: omicron,
  omicron-rosetta and kappa run them in the Test stage). There: a fresh
  tree (`rm -rf build/R-4.6.2`, or a clean worktree) and `pixi run
  build`, verify-tree, smoke, `pixi run check` (kappa: the Windows check
  tree is now `bootgate op @fresh-tree`, no sh), for slim and full; the
  Windows bootstrap's ops (`@fresh-tree`, `@unzip`, `@gzip`,
  `@copy-file`, `@rm-file` in bootgate's process, no m2 rm, cp, chmod,
  unzip or gzip).
- RV7's oracle on omicron (slim, full: the libtinfo case, `otool -L`
  shows `@loader_path/libtinfo.6.dylib`, `codesign -v` passes),
  omicron-rosetta (slim) and kappa (slim, full; libomp.dll in bin/x64):
  b15/lanes/rzig/stage2/scripts/rv7-oracle.sh with 73676a7's script put
  back beside env.sh and verify-helpers.sh (NOTES.md says how). If an
  OS's oracle differs: that OS gets vendor-libs.sh's call back in
  zig-build.sh and vendorSteps returns null for it (D-RZ21), recorded.
- RV5 on omicron-rosetta: `zig build fetch -Dfetch-only` and the oracle
  against GNU patch (stage2/scripts/rv5-oracle.sh's steps); kappa: the
  same with a checkout under `core.autocrlf=true` (.gitattributes keeps
  zigbuild/patches/** LF; patch.zig ignores a trailing `\r`).
- The first build after this lane's change runs the bootstrap once on
  every host (its key now has bootgate's path and the R_LIBS_USER line).
- The Windows side of RV3 (stage 1) is in the same kappa build:
  `R_compiled_by()` must name this zig's clang and flang 23.1.5.
- rv10-transform.py is run again on the merged verify-bundle.sh at
  integration, after every other lane's edits to it (it refuses an
  unknown guard form or a re-indent that changes more than whitespace).
- Other lanes' edits to the lines this lane changed: recipe.yaml (unix
  build deps without patch, unzip, gzip; the slim one-liner's iconvlist
  check), recipe/test-win.R (iconvlist), verify-tree.sh (the iconvlist
  check after the rzig-names check; vendor-libs.sh's name gone from its
  comments), zigbuild/toolchain/build.zig (the records' `how` texts:
  "strip --strip-debug (build.zig's vendor step)").
- The proposed commits (D-RZ30): b15/lanes/rzig/COMMITS.md, thirteen
  commits with the patches in b15/lanes/rzig/commits/. They are against
  73676a7; after another lane's commits to the same files, stage by hand
  with COMMITS.md's tables, or run commits/tools/make-split.py again on
  the rebased files. Commit 12 (RV10) is rv10-transform.py's output: run
  the script on the merged verify-bundle.sh instead of merging it.
- RELEASE.md's CRAN snapshot line (text above) is for lane docs (D-RZ29).

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-rzig) put this lane first in the series, on a1609ac and the
build-14 release record.

- **V.** Twelve of the 13 commits applied unchanged (`git apply -3`, no
  conflict); each series patch equals the lane's (`cmp`, gamma).
- **D-RZ31.** Commit 12 (RV10, verify-bundle.sh's re-indent) is not in
  the lane's place: the Fixups step runs rv10-transform.py on the merged
  file after the last lane that edits verify-bundle.sh, then the
  commit's two comments (b15/integration/merge-rzig/rv10-comments.patch),
  with the lane's message. Options: in place; **held for the Fixups
  step** (D-RZ5's plan). Reason (V, gamma): lane native's edit to
  verify-bundle.sh does not apply on the re-indented file; it applies on
  the file before RV10. The script on commit 11's file plus that patch
  gives commit 12's file byte for byte. 2026-11-30, by default
  (integration).
- **V.** delta, on the merged tree with lock 0b512c3435b4: `pixi install
  --frozen`; `zig fmt --check` of the 15 changed .zig files; `bash -n` of
  the 15 changed shell scripts; make-wheel.py compiles; build-r.yaml
  parses; `pixi run fetch` (18 patches applied in Zig); `zig build -l`
  for slim and full (8 steps, check among them); `pixi run rzig-test`
  (252/252, fetch 12/12, bootgate 5/5, vendor 4/4, check-test.sh 68
  passed 0 failed, link-objects ok); `pixi run toolchain-test`: all pass.
- **V (gamma, fixups).** D-RZ31 done: rv10-transform.py on the merged
  verify-bundle.sh (every lane merged; lanes native and release had
  edited it) printed "16 guards removed, 4 dead branches removed;
  re-indent checked with declare -f"; the commit's two comments applied
  with a 69-line offset; `bash -n` ok. The commit keeps this lane's
  message. The integration's MERGE-LOG.md, section "fixups", has the
  delta run.
- **V (fixups, delta and kappa).** After RV10: verify-package (both
  passes) and `verify-bundle.sh build` pass on delta (linux-64); on
  kappa (win-64) verify-package passes both passes (scenario 5, the
  no-zig preflight with the Windows text, Git for Windows' MSYS first
  and after on PATH). The last five items above: RV3's Windows side,
  `R_compiled_by()` on kappa's tree, says "clang version 22.1.8" and
  "flang version 23.1.5" (this zig's clang and flang-zig); kappa's
  default user library exists (AppData/Local/R/win-64-zig/4.6) and
  verify-tree passes there (D-RZ23 on Windows); the other lanes' edits
  to this lane's lines hold (grep: no unix patch, unzip or gzip build
  dependency, the iconvlist checks, "strip --strip-debug (build.zig's
  vendor step)"); RELEASE.md's CRAN snapshot line is lane docs'
  (MERGE-LOG.md, merge-rzig, Deferred 3).
- **RV7 missed the openblas closure (integration chainfix, 2026-12-01;
  MERGE-LOG.md, chain-macos CMF-1).** `pixi run -e openblas build`
  stopped on osx-arm64 and osx-64: "libgcc_s.1.1.dylib: cannot read its
  libraries: Unsupported". conda-forge's libgcc 16.2.0 (in the openblas
  env through libopenblas, then libgfortran5) ships libgcc_s.1.1.dylib
  as a universal Mach-O with one slice, and vendor.zig's reader knew
  only a thin 64-bit one. The oracle (F-RZ27, F-RZ28) covered slim,
  minimal and full, whose closures have no libgcc_s; vendor-libs.sh read
  with otool, which takes universal files. Fix: `format()` knows a
  universal Mach-O (`cafebabe` or `cafebabf`, 1 to 15 slices; a Java
  class file's version word is 45 or more), `needed()` returns the
  dependent dylibs of its thin 64-bit slices, each name once, and
  `isBinary()` reads 8 bytes; one new unit test (vendor 5/5 where
  records above say 4/4). V: `zig fmt --check`; rzig-test (258/258,
  vendor 5/5) on delta and on omicron's two arches; on omicron
  (osx-arm64, and osx-64 under Rosetta) the openblas leg's build,
  verify-tree ("installed tree verified (macos/slim-openblas)", 65
  Mach-O files at minos <= 13.0), smoke (libopenblas.0.dylib for BLAS
  and LAPACK), check and hermetic exit 0; the tree's lib/ has
  libgcc_s.1.1.dylib (still universal), libgfortran.5.dylib,
  libquadmath.0.dylib and libopenblas.0.dylib.

## Not verified

- win-arm64: every item (CI); its closure only (F-RZ28). linux-aarch64
  beyond the slim build, its checks and rzig-test (F-RZ36): CI.
- The bootstrap's file ops on Windows were seen through their results
  (the tree's files, zoneinfo's bytes, afm.gz, the check tree; F-RZ35),
  not through a process trace (kappa has no strace); on linux the trace
  shows no rm, cp, unzip, gzip or sh (F-RZ22, the Test stage's trace).
- RV5's pristine-in-place case on linux-aarch64 (ubuntu's tar under
  qemu; F-RZ36); it ran on the other four platforms.
- The conda builds off linux-64 (recipe/test-win.R's iconvlist line,
  the macOS and Windows recipe paths): CI's conda-package legs.
- Tk's window under an X server (F-RZ19).
- F-RZ37's cause (I): which input of "win import library for R.dll"
  or of the staged payload changes from run to run.
- The review's F1 fix (F-RZ38) ran on delta only: the configure cache is
  zig's own and the same on every OS (I); the normal path (zig-build.sh,
  the recipe) does not reach the refusal.
- The proposed commits' intermediate trees were configured and
  unit-tested (F-RZ42), not built: R was built from the last one only.

## Final review (2026-12-01)

The final review of the build-15 series (b15/final/rev-rzig,
b15/final/review-build; confirmed in b15/final/refute-rev, V) found two
things in this lane's work:

- **RZ-2 (series 004, RV9; fixed in series 084).** automaticIn took
  only `$(@)`, `$(@D)`, `$(@F)` and the like for an automatic variable,
  so a substitution reference to one (`$(@:.o=.c)`, `${<:.c=.h}`,
  `$(@F:.o=.c)`, `$(@:%.o=%.c)`) in a package's value loaded in tier 1
  and read "" where make gives each target its own value: the silent
  loss RV9 was meant to stop. V: delta, a scratch test with both zigs
  (refute-rev/logs/probe-rzig.log 15-22, 41-48). The name now ends at
  a `:` as well as at the paren, after D or F; five forms join the test
  "automatic variables: in a package's value it needs make", and a
  substitution reference to a package's own variable
  (`$(OBJS:.o=.c)`) still loads in tier 1. No CRAN or Bioconductor
  package is known to use one (V, refute-rev: a grep of b15/cran-scan's
  6,246 packages finds none). Checks: rzig-test with both zigs on delta,
  275/275 (b15/final/rfix/logs/10-, 11-rzig-test-*.log).
- **BLD-5 (series 006, RV3): not changed, for the user's next menu.**
  gen-subst.sh's comment asks for the four CC_VER and FC_VER lines of a
  new capture to be put back to `@CC_VER@` and `@FC_VER@` by hand, and
  checkCompilerPlaceholders stops the build until they are. The review
  asks gen-subst.sh to write the placeholders itself (two sed
  expressions), as simplicity-first prefers no manual step. That is the
  option D-RZ1 left out, because DECISIONS.md's RV3 rule says no new
  shell logic in normalize-subst.sh or gen-subst.sh while build.zig
  overwrites the values (critic gap 4). Options: (a) the two sed lines
  in gen-subst.sh, the guard kept; (b) as now (D-RZ1); (c) fold the
  capture's post-processing into Zig with the next wave's `zig build
  conda` (decision 5 a). A capture is rare (a new R version or
  platform), and a forgotten step stops the build with a text naming
  the four lines.

## RC-1: zig rc without clang's headers (2026-12-02)

Found after the series was committed (b15/DECISIONS.md, "libs slice 4
findings"). The user's RC-1 a: the fix made and tested in scratch and
held as a patch, for PR #61 only if its gate needs a fix round, else the
next wave. Scratch, scripts and logs in b15/rc1: impl/ (the first form),
review/ (its review), kappa/ (its Windows run), fix2/ (this form; its
logs in fix2/ev/).

- **RC-1 (V).** zig rc 0.17.1 with `/:auto-includes gnu`, conda-forge's
  zig and upstream's (PyPI ziglang) alike, stops on any .rc that
  includes <stdlib.h> or <malloc.h>, for `/:target` x64 and arm64:
  "any-windows-any/malloc.h:138:10: fatal error: 'mm_malloc.h' not
  found". MinGW's malloc.h, which stdlib.h includes, includes
  mm_malloc.h, one of clang's own headers in zig's lib/include
  (conda-forge: <env>/lib/zig/include; ziglang: <pkg>/ziglang/lib/include),
  and zig rc's auto-includes name only MinGW's directories (its
  preprocessor runs with -nostdinc; lib/compiler/resinator/preprocess.zig).
  MinGW's float.h fails the same way: it does `#include_next <float.h>`,
  clang's. A .rc with <windows.h> alone passes. rzig's windres ran
  exactly that command plus the caller's -I as /i, so an R package whose
  .rc includes stdlib.h did not install on Windows. V: delta, 2a07bfb3's
  rzig built with each zig: its windres exits 1 on stdlib.h, malloc.h
  and float.h .rc files, both targets (fix2/ev/{cf,up}/probes/table.tsv,
  column orig). kappa (Windows 11 x64, both zigs): R CMD INSTALL of a
  test package whose res.rc includes stdlib.h (rcstdlib) stops in
  $(RESCOMP) with that line (kappa/ev/kappa-logs/before-{cf,up}-install.log).
- **D-RZ32.** Where zig rc gets clang's headers. Options: (a) `/i <zig
  lib dir>/include` after the caller's /i, which zig rc searches before
  the auto-includes; (b) `zig env`'s lib_dir: one more zig process per
  windres, a second way to find the lib dir (it would also serve
  `python3 -m ziglang`); **(c) <zig lib dir>/include first in zig rc's
  INCLUDE, a caller's INCLUDE after it**; (d) `/:auto-includes none` and
  every directory named by rzig: a copy of zig rc's per-target list. zig
  rc hands its preprocessor the /i dirs as -I, then the auto-includes as
  -isystem, then INCLUDE's dirs as -isystem (preprocess.zig's
  appendAroArgs), so (c) searches the package's dirs, MinGW's, clang's,
  then the caller's INCLUDE. The first form took (a) by default, for GNU
  windres' order (gcc's -I, its own include dir, MinGW's). Its review
  found (F1 below) that zig rc must read MinGW's headers before clang's.
  So (c): the user's ("All recommended": the review's recommendation),
  2026-12-02. With (c) the command line is the one rzig gave before, and
  clang's headers serve only what MinGW's lack or #include_next
  (mm_malloc.h, float.h). The lib dir is windows.zig's zigLibDir, now pub
  (the link trace's zigServes reads it too): ZIG_LIB_DIR as set, not
  checked, as zig takes it; else <dir>/lib or <dir>/../lib/zig beside the
  zig rzig runs, the first that holds std/std.zig. libcxx_mirror.zig has
  a reader of its own (ZIG_LIB_DIR, else conda's layout) for the unix
  compiles. zig rc splits INCLUDE at its host's delimiter (`;` on
  Windows, `:` elsewhere), so a lib dir that holds it is left out, and
  zig rc runs as before. INCLUDE goes into ctx.env_set: RZIG_TRACE shows
  it before zig's line (RZIG_PRINT_ARGV prints the argv only).
- **The first form's review (b15/rc1/review).** F1 (V there, and V
  again here): with (a), clang's lib/include/limits.h came before
  MinGW's. It #undefs MinGW's hex values after its #include_next and
  defines them again with `*` (`(__SCHAR_MAX__*2  +1)`), and zig rc's
  parser has no `*` (its lexer's operators are + & | - ~;
  resinator/lex.zig). So with the first form an RCDATA's UCHAR_MAX gave
  the word 0x80, not 0xff (fix2/ev/{cf,up}/probes/uchar-word.txt), and
  UINT_MAX, ULONG_MAX, USHRT_MAX and a VERSIONINFO's `FILEFLAGSMASK
  USHRT_MAX` stopped with "expected ')'" (probes/table.tsv, column r1),
  both zigs, both targets; 2a07bfb3's windres compiled each, and this
  form gives 2a07bfb3's objects. Exposure (I): about 14 of b15/cran-scan's
  6,246 compiled packages have a .rc file, none known to use a limits.h
  value. F2: the first form's record named zigLibDir rzig's one reader of
  the lib dir, said ZIG_LIB_DIR was checked, cited toolchain-test's count
  from a log of cached steps, and still said kappa had not run; this
  record replaces it. F3: no commit message was held; one is now
  (b15/rc1/impl/108.msg).
- **V (delta, conda-forge's zig and upstream zig 0.17.1, lock
  1cf4c9cd521a).** `zig fmt --check` of binutils.zig and windows.zig;
  `pixi run rzig-test`: 276/276 unit tests, fetch 12/12, bootgate 5/5,
  vendor 5/5, check-test.sh 70/70, link-objects ok; rzig cross-built for
  x86_64-windows-gnu and aarch64-windows-gnu, and its unit tests as a
  Windows program (fix2/ev/{cf,up}/summary.tsv). `pixi run
  toolchain-test` 109/109, which does not build rzig. The linux rzig's
  windres of 2a07bfb3, of the first form and of this form, each zig, x64
  and arm64, on 44 .rc and .res inputs per target
  (fix2/ev/{cf,up}/probes/table.tsv): each of the 38 that 2a07bfb3's
  windres compiled gives the same object with this form, byte for byte:
  RC-1's windows.h and limits.h files, and its stdlib.h and limits.h
  ones with a package dir that has its own mm_malloc.h and limits.h; 17
  that use a limits.h or stdint.h value in a resource, and one with
  windows.h alone; a .res input, two ways; R's nine .rc files
  (src/gnuwin32, extra, modules; a stub Rversion.h) and oneTBB 2023.1's
  four; a header named only by a caller's INCLUDE. The 6 it did not
  compile now do: stdlib.h, malloc.h, three float.h values, and a .rc
  with stdlib.h, limits.h's UCHAR_MAX and USHRT_MAX and a caller's
  INCLUDE header (RCDATA words 0x1234 0xff 0xffff 0x5678;
  probes/own-words.txt). The order, from zig rc's dependency list: with
  the package dir, its limits.h, then MinGW's (#include_next), and its
  mm_malloc.h, no clang header; stdlib.h alone reads one clang header,
  lib/include/mm_malloc.h. kappa's test
  package's res.rc as Makeconf.win's rule runs it (`-Iinc -i res.rc`),
  each zig, x64 and arm64: fails with 2a07bfb3's windres, compiles with
  this form, the same objects as the first form's (pkgrc/). The zig in
  each layout rzig finds, no ZIG_BIN and no zig on PATH: the toolchain
  tree's zig/ under "T dir/R 4.6/bin/toolchain" beside rzig as windres,
  then the root renamed; a copy of conda-forge's layout under "C env"
  through ZIG_BIN; -I of "pkg inc": each passes for both targets with
  INCLUDE in its trace, and GNU make 4.4.1 reads the dependency rule
  (paths with spaces escaped) with every prerequisite a file (`make -q`
  0; layouts/table.tsv). A zig through a symlink in another directory:
  no lib dir, RC-1's error as before (see Open).
- **Depfiles (V, delta).** zig rc's list names a clang header only when
  one is read (lib/include/mm_malloc.h for stdlib.h); a windows.h-only
  .rc and a limits.h one give the same list as with 2a07bfb3's windres
  (probes/rc1-*.d). Make rebuilds the object when that header changes
  (I: from the rule; not run).
- **Tests (V, delta, both zigs).** binutils.zig: a new test, "windres:
  zig's lib/include first in INCLUDE, the command line unchanged, for
  each zig rzig finds": no INCLUDE without a lib dir (no zig, `python3
  -m ziglang`, a lone zig) or with one that holds the delimiter; the
  wheel's, TC/zig under a root with a space, conda's on unix and
  Windows' Library/bin, ZIG_LIB_DIR first; a caller's INCLUDE after it,
  an empty one as none. The GNU-options test is unchanged.
  check-test.sh: two checks run rzig's windres with the real zig rc, x64
  and arm64, on a .rc with stdlib.h, limits.h's UCHAR_MAX and USHRT_MAX in
  an RCDATA, and a header only the caller's INCLUDE names; the .res must
  hold 0x1234 0x00ff 0xffff 0x5678. Both fail with 2a07bfb3's rzig and
  with the first form's, and pass with this form's (fix2/ev/guard/table.tsv).
  verify-bundle.sh: btRc's res.rc includes <stdlib.h> and <limits.h>
  before <windows.h> and puts UCHAR_MAX and USHRT_MAX in an RCDATA, so
  both Windows passes (TC/zig, and on the default legs conda-forge's zig)
  need clang's mm_malloc.h and MinGW's limits.h, through $(RESCOMP) and
  tools.mk's `$(RESCOMP) -i r.rc` (not run here; see Not verified).
- **kappa (V, the first form: tree 5258d4bb; kappa/ev).** R built from
  the patched tree with conda-forge's zig. rcstdlib installed through
  $(RESCOMP), loaded, f() = 3, and its DLL's VERSIONINFO read back
  (ProductName rcstdlib, FileVersion 0.1.0.0 from the package's -Iinc),
  with each zig; 2a07bfb3's rzig swapped in as windres.exe brought RC-1's
  error back, each zig, and the fixed one put back fixed it. Direct runs
  on windows.h, stdlib.h, malloc.h and limits.h .rc files, x64 and arm64;
  the package's res.rc for arm64 (Aarch64 COFF, sha256 021325503371,
  each zig: the bytes this form gives on delta); `pixi run
  verify-package` with btRc's stdlib.h in both passes; rzig-test there,
  245 passed, 31 skipped. That run shows RC-1 on Windows and how to test
  it, with the /i form.
- **kappa (V, this form: tree 7074305a, lock 1cf4c9cd521a before and
  after; b15/rc1/kappa/ev/r2/, rows.tsv).** rzig-test 245 passed, 31
  skipped (Windows), with each zig, and delta's rzig-test build the same;
  package-toolchain, build, verify-tree and compile-tree rc 0. rcstdlib
  installs through $(RESCOMP), loads, f() = 3, FileVersion 0.1.0.0, with
  each zig; 2a07bfb3's rzig swapped in as windres.exe alone brings the
  mm_malloc.h error back, and the fixed one put back passes again (its
  objects equal the first fixed run's, 77/77 per zig). `-F pe-aarch64-little`: rc 0, the
  same object as delta's and round 1's. A caller's INCLUDE as INCLUDE,
  Include, include, a `;` list or empty: one entry, <zig lib>/include
  first, the caller's name kept (an envdump.exe as ZIG_BIN shows the
  environment block zig rc gets). All 72 RCDATA outputs hold 3412 ff00
  ffff 7856. `pixi run verify-package` rc 0 in both passes, btRc's
  res.rc with stdlib.h and limits.h's RCDATA through $(RESCOMP).
- **Open (I).** `python3 -m ziglang` and a zig whose lib dir is not
  beside it (a symlink from another directory, scoop's shims) have no
  lib dir in zigLibDir: their windres runs as before, without clang's
  headers. The gap itself is zig rc's (its gnu auto-includes leave out
  zig's lib/include). The user's answers, 2026-12-02 (b15/DECISIONS.md,
  "User answers, CI rerun and RC-1 open items"): R1 a, those zigs keep
  the old windres failure, recorded here as open (ZIG_BIN, the bundled
  zig, the conda env's zig and the wheel's are covered), and D-RZ32 (b),
  which would cover them, is not taken; R2 b (not the starred a), no
  report upstream for now, so rzig keeps its INCLUDE workaround.
- **Not verified here.** win-arm64 through CI's verify-bundle. GNU make
  reading a Windows depfile (one line, backslash paths): kappa's runs
  checked only the include order in it. (This form on a Windows host,
  zig rc reading INCLUDE split at `;`, a caller's `Include` and btRc's
  limits.h RCDATA in verify-bundle ran on kappa: above.)
