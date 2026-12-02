# b15-blas: the openblas flavor on six platforms, and Windows' BLAS names

Build 15, lane blas, worktree `wt/b15-blas` (base 73676a7, uncommitted),
2026-11-29; TEST stage 2026-11-29/30; review fixes 2026-11-30. Items OB-1
to OB-14 of the build-15 scoping of this lane, with the wave's decisions U1 b, U2 a, U3 a, U4 a and U5 a. The scoping's
findings, outside the repo, that this record relies on (F14 onward are
this lane's):

- F1: conda-forge has had win-arm64 openblas since 2026-09-11 (76 of
  Rblas.def's names exported, imports only UCRT, KERNEL32, VCRUNTIME140).
- F3: in `gotoblas_t`, dgemm P is at +0x2F0 and Q at +0x2F4; 0.3.34's
  win-64 DLL has 11 `cmp $0x68747541` (AuthenticAMD), 0.3.33's none.
- F7, F9: zig 0.17.1 can write LC_REEXPORT_DYLIB but nothing asks for
  it, and resolves a re-exported `@rpath` dylib against the cwd
  (re-checked: F17).
- F10: R's internal LAPACK exports names OpenBLAS lacks (re-checked on
  4.6.2: F23).
- F11: Windows R names no BLAS or LAPACK: `HAVE_DLADDR` is undefined
  (zigbuild/config/win-*/config.h:278), and both lookups need it.
- F12: build-r.yaml's hermetic step skipped openblas. F13: the stale
  comment of OB-14.

Tags: V verified (command, run or file:line given), I inferred, A
assumption.

## What changed

| item | change | files |
|---|---|---|
| OB-1 | win-64 stays pinned to 0.3.33. New check that decides the unpin without an AMD machine: `pixi run openblas-zen-check <openblas.dll>` (a std-only Zig tool, unit tests inside, run by toolchain-test: D12) | zigbuild/tools/openblas_zen_check.zig (new), pixi.toml (task, pin comment), zigbuild/toolchain/build.zig (test root) |
| OB-2 | the openblas flavor's smoke prints the CPU and the OpenBLAS core | scripts/smoke-test.sh |
| OB-3 | Intel reproduction of the crash mechanism (scratch only, no repo change) | - |
| OB-4 | the diagnostics step: x64 only; section 4 runs the newest conda-forge build in a copy of the tree (was 0.3.33, the tree's own since the pin); cause stated as confirmed | .github/workflows/build-r.yaml |
| OB-5 | openblas env on win-arm64; a windows-11-arm openblas leg; stress.yaml no longer rejects openblas on ARM64 Windows | pixi.toml, pixi.lock, build.yaml, stress.yaml |
| OB-6 | macos-latest and macos-15-intel openblas legs in the full tier (21 -> 24 legs) | build.yaml, pixi.toml (count) |
| OB-7 | hermetic tier 0/1 on the openblas legs | build-r.yaml |
| OB-8 | U1 b: the macOS limitation confirmed on omicron; documented in README's BLAS section | - (README.md: OB-10) |
| OB-9 | U3 a: R patch 0019, Windows `sessionInfo()`, `extSoftVersion()` and `La_library()` name the DLLs; smoke asserts BLAS and LAPACK on every OS; recipe test-win.R asserts them for r-zig-slim | zigbuild/patches/R-4.6.2/0019-windows-blas-lapack-path.patch (new), scripts/smoke-test.sh, recipe/test-win.R |
| OB-10 | README: a BLAS section after Variants; the CI section's leg list and count (24, openblas on all six; OB-5, OB-6); the devdocs index row (D11, review L1) | README.md, .github/devdocs/README.md |
| OB-11 | the LAPACK cross-load gap re-verified on 4.6.2 | - (documented in README's BLAS section: OB-10) |
| OB-12 | three upstream drafts (U4 a: the user posts) | .github/devdocs/b15-blas/UPSTREAM-DRAFTS.md (new) |
| OB-13 | U5 a recorded: no BLAS route change in build 15 | - |
| OB-14 | stale comment: not changed in this tree; the corrected line goes to integration, on top of lane rzig's edit of the same line (D13, review L4) | - |
| F15 | smoke-test.sh runs its R program from a file (it had grown past R's `-e` limit) | scripts/smoke-test.sh |
| review L6 | the programs behind F18, F19, F21 and F22, so they can be rerun from the repository (D15) | .github/devdocs/b15-blas/PROBES.md (new) |

pixi.lock: 0b512c3435b4 -> **0e84cc740c52** (sha256
0e84cc740c526867ba0dc3ad8160d8028ab87cf060fe901ec19a7b074a4c4d97), by
`pixi lock` on delta (pixi 0.84.2) after OB-5's platforms change. The
diff only adds: the openblas env's win-arm64 section (71 lines) and two
package records, libopenblas 0.3.34 `pthreads_h0d97b43_2` and openblas
0.3.34 `pthreads_h2a8e138_2` (win-arm64). No line removed, no other env
changed (V: `diff` 96 added, 0 removed lines; `pixi lock --check` ok).

## Decisions

| id | question | options | chosen | reason | who, date |
|---|---|---|---|---|---|
| U1 | M-23 on macOS (OB-8) | (a) Zig re-export tool + R_HOME/lib link; (b) confirm on omicron, document, report the zig gaps; (c) record only | (b) | no published artifact can hit it (the flavor is not packaged, the binary repository is linux-only); (a) stacks two workarounds for two zig gaps | wave decision (default), 2026-11-30 |
| U2 | openblas parity in CI (OB-5, OB-6) | (a) win-arm64 env + windows-11-arm, macos-latest, macos-15-intel legs (24); (b) win-arm64 only (22); (c) none | (a) | the flavor then holds on all six; the full tier runs on request only | wave decision (default), 2026-11-30 |
| U3 | Windows BLAS/LAPACK reporting (OB-9) | (a) R patch 0019 + one smoke assertion for every OS; (b) smoke checks OpenBLAS's `Core:` line on Windows; (c) none | (a), numbered 0019 (lane native changes 0018; integration may renumber) | uniform for users, not only the test; small C, Windows only | wave decision (default), 2026-11-30 |
| U4 | upstream (OB-12) | (a) three drafts; (b) (a) + a feedstock PR; (c) nothing | (a): drafts only, the user posts. (2026-11-30, user: I, no upstream reports yet; the drafts stay unposted) | cheap; the first may bring the build that ends the pin | wave decision (default), 2026-11-30 |
| U5 | the BLAS route (OB-13) | (a) no change in build 15; (b) ask libs-zig-pixi for a zig-built OpenBLAS later; (c) conda-forge's switchable libblas + a published flavor | (a) | no build-15 goal needs it; (b) and (c) each add a package and CI. (b) stays the candidate for a later build: one toolchain, no gfortran runtime, no pin | wave decision (default), 2026-11-30 |
| D1 | where OB-3 lives | (a) scratch + this record; (b) a repo test | (a) | a diagnostic of one upstream bug | scoping default, 2026-11-29 |
| D2 | the pin's form | (a) `0.3.33.*`; (b) `0.3.33.*\|>=0.3.35` | (a) | an unpin is a reviewed change with the check's output | scoping default |
| D3 | the diagnostics step | (a) keep sections 1 to 3, section 4 runs the newest conda-forge build instead of 0.3.33, X64 guard, delete at the unpin; (b) delete now; (c) keep as it is | (a) | the only Zen evidence path while pinned; section 4 compared 0.3.33 with itself since the pin. The scoping called (a) "trim": nothing was removed, section 4 was rewritten and the step grew by six lines (review L2) | scoping default; wording corrected 2026-11-30 |
| D4 | OB-11's gap | (a) record + docs; (b) R's Rlapack in the unix openblas flavor | (a) | (b) gives up OpenBLAS's LAPACK and two LAPACKs interpose (R-admin) | scoping default |
| D5 | where the CPU line goes | (a) smoke-test.sh (R); (b) a workflow step | (a) | every leg and every local run, no new shell | scoping default |
| D6 | how OB-1's unpin check is implemented | (a) a std-only Zig tool reading the PE file, run by `zig run` as a pixi task; (b) a shell script around `objdump -d \| grep`; (c) only a procedure in this record | (a) | simplicity first and Zig over shell; runs on any OS with the env's zig (the env's objdump reads PE only on linux-64); unit-tested (toolchain-test since the review, D12); calibrated against objdump (F14) | default (lane), 2026-11-29; user may revisit |
| D7 | smoke-test.sh past R's `-e` limit (F15) | (a) the program through a file, as contract-test.sh; (b) trim comments to fit; (c) several `-e` | (a) | (b) breaks again with the next addition and was 8,026 of 10,000 encoded bytes before this lane; (a) is the repo's own pattern | default (lane), 2026-11-29 |
| D8 | recipe/test-win.R (lane recipe's file) | (a) one assertion that r-zig-slim names Rblas.dll and Rlapack.dll; (b) leave it | (a) | patch 0019 changes what the conda package does; the recipe test is the only check on the package itself | default (lane), 2026-11-29 |
| D9 | omicron scratch | (a) `~/.pixi/rz-b15-blas` (and `-osx64`); (b) the wave's `~/rz-b15-blas` with detached envs | (a) | LuLu lets only binaries under `~/.pixi/*` reach the network; contract and pkg-parity download from CRAN with the tree's R, which lives in the project's `dist/` | default (lane), 2026-11-29 |
| D10 | the build-full matrix | (a) `env: [full, openblas]` over the four unix runners, Windows' openblas as includes; (b) six openblas includes | (a) | three fewer entries for the same legs | default (lane) |
| D11 | the README, devdocs index and recipe changelog text | (a) handed off; (b) edited here | (b) for README (the BLAS section, the CI lines) and the index row; (a) for the recipe changelog | revised at the review (L1). DECISIONS.md reserves only README's install text for lane docs (DOC-7), lanes native, release and stress edit README or the index in their trees, and README is a living document (`.github/devdocs/README.md`): this lane's build.yaml made its CI lines wrong. The changelog belongs to integration's 14 -> 15 bump. Was (a) for all three, read as "README is lane docs'" | default (lane), 2026-11-29; revised 2026-11-30 |
| D12 | where openblas_zen_check.zig's unit tests run in CI (review L5) | (a) a root of zigbuild/toolchain/build.zig's test step (toolchain-test); (b) a line in zigbuild/tools/rzig/test.sh (rzig-test), beside fetch.zig's; (c) none | (a), after wheel.zig | Zig over shell; toolchain-test already tests files outside its directory (cairo.zig, busybox/patch.zig), lane release adds mirror.zig there, a `zig run` tool like this one, and CI runs it on all six platforms and with upstream zig (toolchain.yaml). The place: `git merge-file` against lanes native, release and rzig gives no conflict after wheel.zig, one with lane native at the list's end, one with lane release after cmake.zig; (b) conflicts with lane rzig's rewrite of those lines | default (lane), 2026-11-30 |
| D13 | OB-14's comment (review L4) | (a) keep the hunk, applied last; (b) drop it here, the corrected line to integration | (b) | lane rzig rewrites the same line (`vendor-libs.sh's` -> `the vendor step's`, keeping `lib/libopenblas.so`): `git merge-file` gives a conflict, and this lane's text named vendor-libs.sh, which lane rzig's RV7 replaces with zigbuild/tools/vendor.zig. Integration writes, on lane rzig's line: `// links name a copy (the vendor step makes none since b13-build N7)`; neither vendor-libs.sh nor vendor.zig makes a link (V: no symlink call in either) | default (lane), 2026-11-30 |
| D14 | the hermetic comment's VCRUNTIME140 claim (review L3) | (a) reword the comment, record F32 for the closure check's owner; (b) an openblas-only verify-tree check that openblas.dll's imports are files in bin/x64 | (a) | F32 is not the flavor's: every Windows tree vendors VCRUNTIME140.dll and every check accepts System32's copy; the fix is one rule in verify-helpers.sh's `win_system_dll`, a file lane rzig rewrites this wave; (b) would cover one DLL of thirty | default (lane), 2026-11-30 |
| D15 | the record's files outside the repository (review L6) | (a) the drafts and the probe programs into this directory; (b) say they are transient | (a), and (b) for the host drivers and logs | the lane scope put the drafts in the record; F18, F19, F21 and F22 need their programs to be rerun; the drivers only moved files and held locks | default (lane), 2026-11-30 |

## Findings

- **F14 (V) OB-1's check, calibrated.** `pixi run openblas-zen-check`
  (zigbuild/tools/openblas_zen_check.zig) on delta, 2026-11-29:
  - win-64 0.3.33 `pthreads_h877e47f_0` (.conda sha256 104bba89...): 0
    compares, 1 store to gotoblas_HASWELL's dgemm P/Q; exit 0.
  - win-64 0.3.34 `pthreads_h952cde7_2` (138056f6..., the lock's before
    the pin): 11 compares, 3 stores; exit 1.
  - win-arm64 0.3.34 `pthreads_h0d97b43_2`: exit 2, "not an x86_64
    DLL" (COFF ARM64; no check needed there).
  - The compare count equals `objdump -d --no-show-raw-insn openblas.dll
    | grep -c 'cmp    $0x68747541'` with the env's GNU objdump 2.46.1
    (0 and 11). The three 0.3.34 stores to VA 0x181ae6b38
    (gotoblas_HASWELL, export RVA 0x1AE6848, + 0x2F0): `mov %rcx` at
    0x180b887be (the default `movabs $0x8000000200`, P 512 Q 128), `mov
    %rax` at 0x180b888de (the block's `movabs $0x20000000200`, P 512 Q
    512, after `cmp $0x68747541,%ebx`, `xor $0x400,%r8d`, `cpuid` leaf 7,
    `test $0x10000,%ebx`), `mov %eax` at 0x180b8893f (P rounded to the
    kernel's unroll). F3 named the first two only.
  - conda-forge's newest win-64 libopenblas is still 0.3.34
    `pthreads_h952cde7_2` (`pixi search -c conda-forge -p win-64
    libopenblas`, 2026-11-29): the pin stays.
- **F15 (V) smoke-test.sh had grown past R's `-e` limit and passed
  without running.** R's front end keeps `-e` expressions in a
  10,000-byte buffer and omits a longer one with a warning only
  (R 4.6.2 src/unix/system.c:441-446, `cmdlines[10000]`;
  src/gnuwin32/system.c:1308); unix's bin/R first encodes spaces as
  `~+~` and newlines as `~n~`. The smoke block was 5,746 bytes (8,026
  encoded) at 73676a7 and 8,020 (11,200 encoded) with this lane's
  additions. delta's first run: "WARNING: '-e ~n~~+~~+~#~+~Fortran..."
  (the message is cut at 1,024 bytes before "omitted as input is too
  long"), R read no program, and smoke exited 0 in 0 s on both flavors.
  Fixed by D7; the rerun ran every assertion (the logs carry "numerics
  OK" and the BLAS lines). On Windows `Rscript.exe -e` passes the raw
  text (8,020 < 10,000), so it ran there either way. contract-test.sh
  made the same change earlier for the same reason (its comment at
  :101-103).
- **F16 (V) What the two upstream fixes do.** `gh api
  repos/OpenMathLib/OpenBLAS/pulls/6014/files`: the whole Zen 4/5 block
  in `kernel/setparam-ref.c` goes under `#ifndef NO_AVX512` (conda-forge
  builds with NO_AVX512=1, b14-openblas). `.../6027/files`: inside the
  block, the resize applies only when `gotoblas_corename()` is
  cooperlake, skylakex or sapphirerapids. So a fixed conda-forge build
  has no compare (the check's exit 0), and a fixed build without
  NO_AVX512 would keep the compare though safe: the tool's doc says to
  read that one's disassembly.
- **F17 (V) Upstream status, 2026-11-29** (`gh api`): OpenBLAS latest
  release v0.3.34 (2026-07-16); #6014 merged 2026-09-06 (d3d4c6cd),
  #6027 merged 2026-09-13 (e5a25b7a); develop 93a2969ea6 (2026-11-27);
  milestone 0.3.35: 3 open, 224 closed, no due date. openblas-feedstock
  #196 open, 3 comments, the last 2026-09-06; feedstock PR #195 ("Enable
  native Windows ARM64 builds") merged 2026-09-10. OpenBLAS develop
  common.h:544 (`readenv` = `GetEnvironmentVariable`) and :820-823
  (`return readenv(p,env) ? 0 : atoi(p);`): b14-openblas F3 still holds.
  zig 0.17.1 (codeberg tag): src/link.zig:1982 `reexport: bool`,
  src/link/MachO.zig:2831-2832 and :2888-2892, :1083-1092 (rpaths with
  `@loader_path/` stripped), src/main.zig has no "reexport" (F7, F9).
- **F18 (V) The win-arm64 forwarder links, with both zigs.** delta:
  winBlasForwarder's module, .def and import library replicated in a
  scratch build.zig (PROBES.md, `ob5-forwarder-build.zig`)
  for `aarch64-windows-gnu`, against the win-arm64 `openblas.lib` (openblas 0.3.34
  `pthreads_h2a8e138_2`) and R 4.6.2's Rblas.def (76 names). conda-forge
  zig 0.17.1 and upstream zig 0.17.1 (`pixi run fetch-zig`): `llvm-readobj
  --coff-exports`: 76 `ForwardedTo: openblas.<name>`, Machine 0xAA64;
  `llvm-objdump -p`: openblas.dll in the import table; `llvm-nm` on
  libRblas.dll.a: `T dgemm_` (a code import, as verify-tree.sh:913
  checks). The runtime proof is CI's windows-11-arm leg.
- **F19 (V) Patch 0019 on Windows (kappa, i7-8850H, win-64).** conda-forge
  zig: default tree `sessionInfo()`: BLAS
  `C:/Users/admin/rz-b15-blas/dist/slim/R-4.6.2-zig/Library/lib/R/bin/x64/Rblas.dll`,
  LAPACK `.../bin/x64/Rlapack.dll`; openblas tree: BLAS
  `.../bin/x64/openblas.dll` (the forwarded export resolved), LAPACK
  `.../bin/x64/Rlapack.dll`. `extSoftVersion()["BLAS"]` and
  `La_library()` equal them, both files exist and sit in `R.home("bin")`,
  no backslash (ob9-si.R, PROBES.md). A copy of the openblas tree under
  `C:\Users\admin\rz-b15-blas\na-é中\` prints its own UTF-8 path and
  passes the same checks (`Encoding()` UTF-8; the log shows the path as
  mojibake only because Windows PowerShell 5.1 decoded R's UTF-8 output
  as code page 437). delta: patched platform.c and Lapack.c compile
  for x86_64- and aarch64-windows-gnu with both zigs (the objects import
  GetModuleHandleW, GetModuleHandleExW, GetProcAddress,
  GetModuleFileNameW, WideCharToMultiByte). On unix the patch is inert
  (an `#elif` after the dladdr branch): delta and omicron trees report
  libRblas/libRlapack or libopenblas as before.
- **F20 (V) The CPU and core lines (OB-2).** delta (linux-64): "CPU:
  Intel(R) Core(TM) i9-10900X CPU @ 3.70GHz", "OpenBLAS Core: SkylakeX";
  kappa (win-64): "CPU: Intel(R) Core(TM) i7-8850H CPU @ 2.60GHz
  (Intel64 Family 6 Model 158 Stepping 10, GenuineIntel)", "OpenBLAS
  Core: Haswell"; omicron (osx-arm64): "CPU: Apple M2 Pro", "OpenBLAS
  Core: none printed" (I: conda-forge builds it for one core there). The
  registry key
  also holds a type-9 value, which `readRegistry()` warns about
  ("unhandled key type 9"): suppressed.
- **F21 (V) OB-3: F1's mechanism reproduced on Intel, for dgemm.** kappa
  (ob3.ps1, and poke.dll cross-built on delta from poke.zig: PROBES.md):
  with gotoblas_HASWELL's dgemm Q set from 128 to 512 after load (P 512; the
  poke confirmed `gotoblas` points at that table), `Y %*% X` (dgemm,
  k = 1853) and `ar.ols(order.max = 6)` exit 0xC0000005, also with
  OPENBLAS_NUM_THREADS=1, in both the 0.3.33 tree and a copy with the
  0.3.34 `pthreads_h952cde7_2` DLL. Without the poke every case exits 0
  on both (Intel: no AMD block). `OPENBLAS_CORETYPE=Sandybridge` with
  gotoblas_SANDYBRIDGE's Q poked from 256 to 512: every case exits 0
  (b14-openblas F4, I -> V). Not as expected: the dsyrk cases
  (`crossprod(X[1:160, ])`, `crossprod(X)`, k = 160 and 1853) exit 0
  with the poke, while #6013 reports dsyrk crashing from k = 160 on an
  EPYC 9V45 (I: a stack overrun faults only when it reaches a live
  frame, which depends on the path and the stack layout). F1 holds for
  dgemm; dsyrk on Intel stays unexplained.
- **F22 (V) OB-8: the macOS limitation, confirmed (osx-arm64).** omicron
  (ob8.sh, PROBES.md), quadprog 1.5-8 and a test package calling
  `dgesv_` and `ddot_` through `$(LAPACK_LIBS) $(BLAS_LIBS)`, each built
  in both trees' compile trees and loaded in both installed trees (8
  cases). Built in the
  internal tree: `nm -m` binds `_ddot_ (from libRblas)`, `_dgesv_ (from
  libRlapack)`, `_daxpy_ (from libRblas)` two-level; in the openblas
  tree both packages fail: "Symbol not found: _daxpy_ ... Expected in:
  .../dist/slim-openblas/R-4.6.2-zig/lib/R/lib/libRblas.dylib". The
  forwarder exports 3 names (`nm -gU`) and loads
  `@rpath/libopenblas.0.dylib` without re-exporting it. Built in the
  openblas tree: the same names are flat (`(undefined) external _ddot_`,
  no library), and the packages load and compute in both trees. The
  other six cases pass. b13-build D9 (I) is now V.
- **F23 (V) OB-11 on 4.6.2.** delta, `nm -D --defined-only`, C locale:
  `dist/slim/.../lib/R/lib/libRlapack.so` exports 1,258 names, of which
  623 are LAPACK-style (`[a-z0-9]*_`), 580 flang character literals
  (`_QQclX...`) and 54 flang module names (`_QM...`). Against the
  vendored `libopenblas.so.0` (0.3.34, 18,343 names): the LAPACK-style
  names missing are `dlarscl2_` and `dlascl2_`; of the module names
  `_QMla_xisnanPdisnan`, `_QMla_xisnanPsisnan` and the 52
  `_QMla_constants*` (F10 counted 626 names on the 4.6.1 tree).
  libRblas.so: only 56 `_QQclX...` literals are missing from OpenBLAS,
  no BLAS name. Load test, delta: a C file calling `dlascl2_` built with
  `R CMD SHLIB` in the default compile tree (`PKG_LIBS = $(LAPACK_LIBS)
  $(BLAS_LIBS) $(FLIBS)`) loads and computes in the default tree and
  fails in the openblas tree with "undefined symbol: dlascl2_"; one
  calling `dgesv_` loads and computes in both.
- **F24 (V) libRlapack and libRblas export flang's internal symbols.**
  The `_QQclX...` (character literals) and `_QM...` (module variables and
  procedures) names of F23 are default-visibility exports of R's own
  libraries. No package's code names them (I: flang emits its own
  literals in each object). Not changed here; a candidate for an
  export list or `-fvisibility` on R's Fortran in a later build.
- **F25 (V) The openblas flavor on macOS, both archs (OB-6).** omicron,
  lock 0e84cc740c52: osx-arm64 build 322 s, verify-tree (macOS floor
  13.0, 66 Mach-O files; load commands relative), smoke, toolchain,
  contract, pkg-parity, hermetic, check (39 test files, all OK) pass.
  osx-64 under Rosetta (a copy whose pixi.toml says
  `platforms = ["osx-64"]`; its re-solved openblas env equals the lock's
  osx-64 openblas packages, 95 of 95): build 417 s, verify-tree, smoke,
  toolchain, contract, pkg-parity, hermetic and check (39 test files,
  all OK) pass; smoke prints "CPU: Apple M2 Pro" and "OpenBLAS Core:
  Nehalem" (Rosetta's x86_64 CPU as OpenBLAS sees it). Both
  trees vendor libopenblas.0.dylib with libgfortran.5, libquadmath.0
  and libgcc_s.1.1 in `lib/`. hermetic's CRAN step says "offline,
  skipped" on omicron: its tree copy lives in a temp dir outside
  `~/.pixi`, which LuLu blocks (D9); on delta and kappa it installs R6.
- **F26 (V) Windows' openblas tree runs hermetically (OB-7).** kappa:
  `pixi run -e openblas hermetic` passes ("PATH=Library/lib/R/bin/x64 +
  System32, empty environment"); `bin/x64` holds openblas.dll and
  VCRUNTIME140.dll (vendor-libs.sh). System32 also has a
  vcruntime140.dll; the loader takes the application directory's copy
  first (I: the standard search order, vcruntime140 is no KnownDLL).
  Review (L3): the hermetic check cannot tell which copy loads: PATH
  keeps System32, and its R.dll check (hermetic-check.sh:71) accepts a
  DLL found there, as verify-tree's closure does (F32). That bin/x64
  holds the copy is V; that it is the one loaded stays I.
  delta (linux-64): passes; the programs strace saw are /bin/sh, the
  check's own `env`, the tree's R launchers, rzig and zig-cc.
- **F27 (V) The diagnostics step needs pwsh 7, which CI has.** Under
  Windows PowerShell 5.1 with `$ErrorActionPreference = 'stop'`, the
  first case stops the script: OpenBLAS writes "Core: Haswell" to stderr
  (OPENBLAS_VERBOSE=2), and 5.1 turns a native command's redirected
  stderr into a terminating NativeCommandError. pwsh 7.2 and later do
  not (PSNotApplyErrorActionToStderr), and the step says `shell: pwsh`.
  b14-openblas tested on 5.1 with a stand-in tree whose BLAS printed
  nothing. Two earlier runs are void: one ran while `pixi run -e
  openblas check` re-ran the R bootstrap on the same tree (methods'
  `.onLoad` failed in both, the check too; each passed when run alone),
  one reused a RUNNER_TEMP whose tree copy came from that broken state
  (`Copy-Item` then nests the new copy; CI's RUNNER_TEMP is fresh).

Found in the TEST stage (section "TEST stage" below):

- **F28 (V) A user library on the build host lands in base.rdb.** Not
  this lane's change. delta, 2026-11-29: `~/.local/share/R/linux-64-zig/4.6`
  (empty) appeared at 22:46:18, made by another lane's run. The openblas
  tree built after it failed `verify-tree`: "lib/R/library/base/R/base.rdx
  (its objects, uncompressed): /home/luciorq/.local/share/R/linux-64-zig/4.6".
  `lazyLoad()` of each tree's base DB: `.libPaths`' closure saved
  `.lib.loc` = that directory and "library" in the openblas tree, and
  "library" alone in the default tree, built before the directory
  existed. Lane recipe's minimal tree failed the same way on delta at
  22:51:30 (b15-recipe logs/wheel/minimal-verify-tree.log:9). Rebuilt
  with `XDG_DATA_HOME` set to an empty directory, the openblas tree
  passes `verify-tree` and saves "library" alone. kappa, 2026-11-30: the
  same in both flavors with `C:/Users/admin/AppData/Local/R/win-64-zig/4.6`
  (made 2026-11-29 23:02, after the implement stage's kappa runs, which
  passed); built with `R_LIBS_USER=NULL` in the environment, both trees
  pass verify-tree and save "library" alone. Mechanism (V, R
  4.6.2's sources): the bootstrap's `R --vanilla` still reads the system
  profile, whose `.libPaths(c(R_LIBS, R_LIBS_USER))` keeps a directory
  only when it exists (src/library/profile/Rprofile.unix:8-14; `.libPaths`
  is a closure, src/library/base/R/zdynvars.R:40); patch 0001 makes
  R_LIBS_USER's default the XDG directory every r-zig R installs packages
  to; makebasedb.R then saves base's environment, the closure included.
  So a build on a machine where an r-zig R installed packages carries
  that machine's path; CI's fresh runners never have it. verify-tree
  catches it. Suggested owner: lane rzig (build.zig's `Boot.r` sets the
  bootstrap's environment): for example drop R_LIBS and set R_LIBS_USER
  to `NULL`, R's own off switch (Rprofile.unix:10, Rprofile.windows:21),
  there; setting it from outside the build worked on kappa (above). It
  reaches conda packages too: the win-64 r-zig-slim `_14` that kappa's
  `conda-package` built in this stage saves `.lib.loc` =
  "C:/Users/admin/AppData/Local/R/win-64-zig/4.6", "library" (its
  base.rdb, read with `lazyLoad()` on delta). Packages built on CI's
  fresh runners do not have it; a local `conda-package` before a publish
  would ship it.
- **F29 (V) linux: a LAPACK caller built in the openblas flavor does not
  load in the internal one.** delta: a package calling `dgesv_` (`PKG_LIBS
  = $(LAPACK_LIBS) $(BLAS_LIBS) $(FLIBS)`) built in
  build/compile-tree/slim-openblas records only `libR.so` as NEEDED: the
  linker's as-needed drops libRlapack.so, a forwarder whose only own
  symbol is `r_zig_blas_provider` (`dgesv_` resolves through its NEEDED
  libopenblas.so.0 at link time). In dist/slim it fails: "undefined
  symbol: dgesv_", also after `solve()` loaded R's LAPACK module; in
  dist/slim-openblas it computes. quadprog 1.5-8 (BLAS only) loads both
  ways (libR itself needs libRblas). Built in the internal flavor, the
  `dgesv_` package loads in both. Since b13-build D6; b13-build F6 tested
  quadprog only. macOS does not have it: the openblas-built package keeps
  `LC_LOAD_DYLIB @rpath/libRlapack.dylib` and loads in the internal tree
  (OB-8). Windows keeps R's own Rlapack.dll in both flavors. Nothing
  published can hit it (the flavor is not packaged). README's BLAS
  section says so (the handoff's "linux: both ways" was corrected first).
  A fix is for a later build, for example `-Wl,--no-as-needed` around
  the openblas flavor's `-lRlapack -lRblas` in its Makeconf (I, not
  tried).
- **F30 (V) The smoke test's BLAS/LAPACK assertion runs and bites (F15's
  fix).** The default flavor's smoke run against the openblas tree
  (`R_TEST_R_BIN`) exits 1 with "sessionInfo() names BLAS
  .../libopenblas... in the internal flavor" on delta, omicron arm64 and
  omicron osx-64; before F15's fix unix smoke could not fail this way.
- **F31 (V) Windows: Rterm.exe and Rscript.exe crash on a script file that
  does not exist.** Not this lane's change. kappa: `Rterm.exe --vanilla
  --no-echo --file=<missing>.R` and `Rscript.exe --vanilla <missing>.R`
  exit 0xC0000005 with no message, in this lane's openblas tree and in
  73676a7's own standalone archive (build-r 46319705915,
  `R-4.6.2-slim-win-64.zip`); `Rscript.exe -e "cat(1)"` exits 0. R's
  Windows front end reports a missing `--file=` through `R_Suicide()`
  (src/gnuwin32/system.c:1283-1291), which calls `ptr_Suicide` (:170-174)
  and should print "Fatal error: cannot open file ..." (Rstd_Suicide,
  :176-182). Why it faults, and whether upstream R's own build does the
  same, was not checked (I: the pointer may not be set yet that early).
  Found because a broken path in this stage's own kappa script made
  every Rscript call crash (`b15/lanes/blas/test/logs/kappa`).
  Suggested owner: lane native or rzig (Windows front ends).

Found in the review (section "Review stage" below):

- **F32 (V) Windows: the closure checks take System32's VC++ runtime for
  the system's.** Not this lane's change. `win_system_dll`
  (scripts/verify-helpers.sh:263-266) accepts an API set name or any
  file found in System32; verify-tree's DLL closure
  (scripts/verify-tree.sh:1038-1042) and hermetic-check's R.dll check
  (scripts/hermetic-check.sh:71) use it. Every Windows tree vendors
  VCRUNTIME140.dll: 73676a7's standalone archives (build-r 46319705915,
  slim win-64, slim win-arm64 and minimal win-64, listed on gamma) hold
  `R-4.6.2-zig/Library/lib/R/bin/x64/VCRUNTIME140.dll`, and kappa's
  trees vendor 29 (default) and 30 (openblas: plus openblas.dll) conda
  DLLs. kappa's System32 has a vcruntime140.dll (F26), as GitHub's
  Windows images do (I: Visual Studio is installed there). So a tree
  that lost its copy would pass verify-tree and hermetic in CI and on
  kappa, and fail to start on a Windows without the VC++ redistributable
  (I: Windows does not ship it). Nothing is missing today:
  vendor-libs.sh copies every import found in the env's `Library/bin`.
  Suggested fix (verify-helpers.sh's owner; lane rzig rewrites the file
  this wave): `win_system_dll` never accepts the VC++ runtime's names
  (`vcruntime140*.dll`, `msvcp140*.dll`, `vcomp140.dll`,
  `concrt140.dll`), so the tree must hold them. Not changed here (D14).

## Tests

Hosts and locks: delta and kappa ran lock 0e84cc740c52 from this
worktree; omicron's arm64 copy the same; the osx-64 copy re-solved from
it (F25).

| host | what | result |
|---|---|---|
| delta | `zig fmt --check` openblas_zen_check.zig, poke.zig, the scratch build.zig; `zig test openblas_zen_check.zig` | ok; 3 of 3 tests pass |
| delta | `pixi run openblas-zen-check` on the three DLLs (F14), and the pixi.toml comment's `unzip -p ... \| zstd -d \| tar -x` | exit 0 / 1 / 2 as expected |
| delta | `pixi lock`, `pixi lock --check`, lock diff | 0e84cc740c52, additions only (above) |
| delta | linux-64 `pixi run build`, `smoke` (default); `-e openblas build`, `verify-tree`, `smoke`, `hermetic` | all pass; smoke rerun after D7 runs every assertion (F15, F20) |
| delta | actionlint on build.yaml, build-r.yaml, stress.yaml (with shellcheck); shellcheck -x scripts/smoke-test.sh; `bash -n` | actionlint 0 findings; shellcheck SC1091/SC2016 infos only, as at 73676a7 |
| delta | forwarder pre-check for win-arm64, both zigs (F18); patch 0019's files for both Windows arches, both zigs (F19) | pass |
| delta | OB-11 (F23) | as described |
| omicron (osx-arm64) | `-e openblas` build, verify-tree, smoke, toolchain, contract, pkg-parity, hermetic, check; default build, smoke, compile-tree; OB-8 matrix (F22) | all pass; OB-8 as expected under U1 b |
| omicron (osx-64, Rosetta) | `-e openblas` build, verify-tree, smoke, toolchain, contract, pkg-parity, hermetic, check | all pass (F25) |
| kappa (win-64) | default build, smoke; `-e openblas` build, verify-tree, smoke, hermetic, check (40 test files); ob9-si.R in both trees and the non-ASCII copy (F19); OB-3 (F21); test-win.R's new lines in the default tree | all pass |
| kappa | OB-4's step script, extracted from build-r.yaml, under pwsh 7.6.10 (conda-forge `powershell`, as CI's `shell: pwsh`) with `$ErrorActionPreference = 'stop'` and a fresh RUNNER_TEMP | 31 cases exit 0 (sections 1, 3, 4); section 2 prints "no x64 cdb.exe"; section 4 finds `libopenblas-0.3.34-pthreads_h952cde7_2` and runs its copy; summary; exit 0 (F27) |
| kappa | upstream zig (`pixi run fetch-zig`, ZIG_BIN = PyPI's ziglang 0.17.1): default build (610 s) + smoke | pass; smoke names `.../bin/x64/Rblas.dll` and `.../bin/x64/Rlapack.dll` |
| CI only | windows-11-arm openblas (OB-5's runtime proof), the macOS openblas legs, a Zen runner (chance only; OB-2's line makes it readable) | not run (lanes dispatch no CI) |

Cleanup: kappa's scratch (`C:\Users\admin\rz-b15-blas`) and the two
`pixi exec` envs this lane created there (powershell, libopenblas) are
deleted, and the heavy lock was held 21:47-22:33 and removed; delta's
`~/rz/b15-blas*` and omicron's `~/.pixi/rz-b15-blas*` are deleted. The
scratch scripts and the small logs are in the wave's shared notes
(`b15/lanes/blas/scratch`, `b15/lanes/blas/logs`).

## TEST stage (2026-11-29/30)

A second pass over every done item's test plan, on the lane's worktree at
lock 0e84cc740c52 (copied to each host). Scripts and small logs: `b15/lanes/blas/test/` (scripts/, and
logs/ per host). Lock sha for every row: 0e84cc740c52 (omicron's osx-64
copy re-solved from it: 95 of 95 openblas packages equal the lock's
osx-64 section).

Changed by this stage: nothing in the repo except this record (F28 to
F31, this section, the open items). Outside it, the handoff's
cross-loading text (F29; the wave's DOCS-HANDOFF.md, whose text is in
README since the review). Every
failure below is either not this lane's (F28, F31) or the test
harness's own and rerun (two rows say which); none needed a code fix.

Void runs, rerun: on kappa the first OB-9/OB-3/OB-4 pass ran with a
broken scripts path (PowerShell's `$t` loop variable is `$T`, the
scripts directory: names are case-insensitive), so every `Rscript.exe`
call got a missing file and crashed (which is how F31 was found) and
the `.ps1` calls found no file; kt3.ps1 reran them all (the rows
below). The first delta contract/pkg-parity calls ran before
`toolchain`.

| host | item | command | result |
|---|---|---|---|
| gamma | OB-12 | `gh api` re-read of the drafts' facts, 2026-11-30: OpenBLAS latest release, PRs #6014/#6027, milestone 0.3.35, develop head and common.h:544/818-824, feedstock #196 | unchanged from F17: v0.3.34 (2026-07-16); both PRs merged (d3d4c6cd, e5a25b7a); 0.3.35 open 3, closed 224, no due date; develop 93a2969ea6; `readenv_atoi` still `? 0 : atoi(p)`; #196 open, 3 comments, last 2026-09-06 |
| gamma | OB-5 | `diff` of pixi.lock against 73676a7's | 96 lines added, 0 removed; the added package URLs are 39 win-arm64 and 29 noarch ones (the openblas env's new win-arm64 section and its two package records) |
| delta | lock | `pixi lock --check` | ok |
| delta | OB-1, OB-14 | `zig fmt --check` openblas_zen_check.zig and zigbuild/toolchain/build.zig; `zig test zigbuild/tools/openblas_zen_check.zig` | ok; 3 of 3 tests pass |
| delta | OB-1 | `pixi run openblas-zen-check` on win-64 0.3.33 `pthreads_h877e47f_0`, win-64 0.3.34 `pthreads_h952cde7_2`, win-arm64 0.3.34 `pthreads_h0d97b43_2`; both win-64 at once; no argument | exit 0 (0 compares, 1 store) / 1 (11 compares, 3 stores) / 2 ("not an x86_64 DLL") / 1 / 2 (usage); `objdump -d --no-show-raw-insn \| grep -c 'cmp    $0x68747541'` gives 0 / 11 / 0 |
| delta | OB-1 | pixi.toml's documented `unzip -p ... \| zstd -d \| tar -x Library/bin/openblas.dll` on the 0.3.34 `_2` package, then the check | the same bytes as the full extraction (`cmp`); exit 1 |
| delta | OB-1 | `pixi search -c conda-forge -p win-64 libopenblas` | newest still 0.3.34 `pthreads_h952cde7_2`: the pin stays |
| omicron (osx-arm64) | OB-1 | `pixi run openblas-zen-check` on the win-64 0.3.33 and 0.3.34 `_2` DLLs | exit 0 / 1, the same counts: the check runs on macOS too |
| delta | OB-5 | the win-arm64 forwarder pre-check (`ob5-forwarder-build.zig`, `-Dtarget=aarch64-windows-gnu`, openblas.lib of `openblas-0.3.34-pthreads_h2a8e138_2`), conda-forge zig 0.17.1 and upstream zig 0.17.1 (`pixi run fetch-zig`) | both: Machine ARM64 (0xAA64), 76 `ForwardedTo: openblas.<name>`, openblas.dll in the import table, `T dgemm_` in libRblas.dll.a; Rblas.def's 76 names all exported by the win-arm64 openblas.dll (13,718 names) |
| delta | OB-9 | the patched platform.c and Lapack.c (this tree's R 4.6.2 after `fetch`), win-slim config.h/Rconfig.h, `zig cc -target {x86_64,aarch64}-windows-gnu -c`, both zigs | 8 of 8 compile, 0 warnings; every object imports GetModuleHandleW, GetModuleHandleExW, GetProcAddress, GetModuleFileNameW, WideCharToMultiByte |
| delta | CI files | actionlint 1.7.12 (with shellcheck) on build.yaml, build-r.yaml, stress.yaml; `shellcheck -x`, `bash -n` on smoke-test.sh | actionlint 0 findings; shellcheck SC1091 and SC2016 infos only (unchanged lines) |
| delta (linux-64) | OB-9, F15 | `pixi run build`, `verify-tree`, `smoke` (default) | pass; smoke runs every block ("numerics OK" ... BLAS libRblas.so, LAPACK libRlapack.so) and prints no CPU line |
| delta | OB-2, OB-6/7, OB-9 | `pixi run -e openblas build`, `verify-tree`, `smoke`, `hermetic`, `check` | build, smoke, hermetic, check (39 test files OK) pass; verify-tree failed on a host path in base.rdx: F28, not this lane's; after a rebuild with an empty `XDG_DATA_HOME`: build, verify-tree, smoke ("CPU: Intel(R) Core(TM) i9-10900X", "OpenBLAS Core: SkylakeX"; BLAS and LAPACK libopenblas.so.0), hermetic (strace: /bin/sh, env, the launchers, rzig, zig-cc) pass |
| delta | OB-6 (linux) | `pixi run toolchain`, `toolchain-test`; then `-e openblas contract`, `pkg-parity` | pass (the first contract/pkg-parity call ran before `toolchain` and stopped at "no build-tools directory": the chain's order, not a defect) |
| delta, omicron arm64, omicron osx-64 | F15 | the default flavor's smoke against the openblas tree (`R_TEST_R_BIN=<openblas tree>/bin/R pixi run bash scripts/smoke-test.sh`) | exit 1, "sessionInfo() names BLAS .../libopenblas... in the internal flavor": the program runs and its assertion bites (F30) |
| delta | OB-11 | `nm -D --defined-only` of the default libRlapack.so and the vendored libopenblas.so.0 (18,343 names) | LAPACK-style names missing: `dlarscl2_`, `dlascl2_`; 54 `_QM` names (`_QMla_xisnan*` and 52 `_QMla_constants*`); libRblas: none (F23 holds) |
| delta | OB-11 | two packages (`dlascl2_`; `dgesv_`, both `PKG_LIBS = $(LAPACK_LIBS) $(BLAS_LIBS) $(FLIBS)`) built in each compile tree, loaded in each installed tree; quadprog 1.5-8 the same | default-built: `dgesv_` loads in both, `dlascl2_` fails in openblas ("undefined symbol: dlascl2_"); in the openblas compile tree the `dlascl2_` package does not install (the same error at its load test); openblas-built `dgesv_` package fails in the default tree ("undefined symbol: dgesv_"): F29; quadprog all four pass |
| omicron (osx-arm64) | OB-6, OB-7, OB-9, OB-2 | `-e openblas build`, `verify-tree`, `smoke`, `toolchain`, `contract`, `pkg-parity`, `hermetic`, `check`; default `build`, `verify-tree`, `smoke`, `compile-tree` | all pass; smoke "CPU: Apple M2 Pro", "OpenBLAS Core: none printed", BLAS and LAPACK libopenblas.0.dylib; default libRblas.dylib/libRlapack.dylib; check 39 test files OK (tools-Ex NOTE only) |
| omicron (osx-arm64) | OB-8 | ob8.sh (quadprog 1.5-8, dgesvt: `dgesv_` + `ddot_`), each built in both compile trees, each loaded alone in both trees | 6 of 8 load; the two internal-built ones fail in the openblas tree ("Symbol not found: _ddot_" / "_daxpy_"); `nm -m`: internal-built `_daxpy_ (from libRblas)`, openblas-built flat (F22 holds) |
| omicron (osx-64, Rosetta) | OB-6, OB-7, OB-9, OB-2, OB-8 | the same openblas chain; default `build`, `smoke`; the OB-8 matrix | all pass (zig and R x86_64 Mach-O); smoke "OpenBLAS Core: Nehalem"; check 39 OK; OB-8 the same 6 of 8 as arm64 |
| kappa (win-64, i7-8850H; heavy lock held 04:24-05:42) | lock | `pixi lock --check` | ok |
| kappa | OB-9, F15 | `pixi run build`, `verify-tree`, `smoke` (default, conda-forge zig) | build and smoke pass: BLAS `.../bin/x64/Rblas.dll`, LAPACK `.../bin/x64/Rlapack.dll`; verify-tree failed on F28 (`C:/Users/admin/AppData/Local/R/win-64-zig/4.6` in base.rdx; that directory appeared 2026-11-29 23:02, after the implement stage's kappa run) |
| kappa | OB-2, OB-6/7, OB-9 | `-e openblas build`, `verify-tree`, `smoke`, `hermetic`, `check` | build, smoke, hermetic, check (40 of 40 test files OK, tools-Ex NOTE only) pass; smoke "CPU: Intel(R) Core(TM) i7-8850H CPU @ 2.60GHz (Intel64 Family 6 Model 158 Stepping 10, GenuineIntel)", "OpenBLAS Core: Haswell", BLAS `.../bin/x64/openblas.dll`, LAPACK `.../bin/x64/Rlapack.dll`; hermetic "PATH=Library/lib/R/bin/x64 + System32, empty environment" with CRAN's R6; verify-tree failed on F28 as above |
| kappa | F15/F30 | the default flavor's smoke against the openblas tree | exit 1, "sessionInfo() names BLAS .../openblas.dll and LAPACK .../Rlapack.dll in the internal flavor" |
| kappa | OB-9, both zigs, F28 | upstream zig (`pixi run fetch-zig`, ZIG_BIN = PyPI ziglang 0.17.1): `pixi run build` with `R_LIBS_USER=NULL`, then `verify-tree`, `smoke`; the openblas tree removed and rebuilt (conda-forge zig) with `R_LIBS_USER=NULL`, then `verify-tree`, `smoke`, `hermetic` | all pass; both trees' base DB saves `.lib.loc` "library" alone while kappa's user library exists (f28.R): the F28 cause and its fix direction, V on Windows |
| kappa | OB-9 | ob9-si.R in both trees (default: the upstream-zig build) and in a copy of each under `t\na-é中-<flavor>` | 4 of 4 "OB9 OK": `sessionInfo()`, `extSoftVersion()["BLAS"]` and `La_library()` agree, the files exist in `R.home("bin")`, forward slashes; the non-ASCII copies print their own path, `Encoding()` UTF-8 |
| kappa | OB-9, D8 | recipe/test-win.R's new block (tw.R) in the default tree | "test-win block OK" (Rblas.dll, Rlapack.dll) |
| kappa | OB-1 | `pixi run openblas-zen-check` on the tree's vendored openblas.dll and on 0.3.34 `_2`'s | exit 0 (0 compares, 1 store: the pin's 0.3.33 is what the tree vendors) / 1 (11, 3): the check runs on Windows too |
| kappa | OB-3 | ob3.ps1 with poke.dll (cross-built on delta from scratch/poke.zig, `zig build-lib -dynamic -target x86_64-windows-gnu -O ReleaseSmall`), 0.3.33 tree and a 0.3.34 `_2` copy | the same 28 results as F21: with Q 512 poked, dgemm `Y %*% X` and `ar.ols` (also one thread) exit 0xC0000005 on both versions; every dsyrk case and every Sandybridge case exit 0; nothing fails without the poke |
| kappa | OB-4 | the step's script, extracted from build-r.yaml (`$ErrorActionPreference = 'stop'` before it, GitHub's exit line after), fresh RUNNER_TEMP, under conda-forge pwsh 7.6.10 (`pixi exec --spec powershell -- cmd /c pwsh`) and under Windows PowerShell 5.1 | pwsh: exit 0, 31 cases all 0x00000000, "no x64 cdb.exe", section 4 runs `libopenblas-0.3.34-pthreads_h952cde7_2` from pixi exec's cache in a tree copy; 5.1: stops at the first case (NativeCommandError on OpenBLAS's "Core: Haswell"), F27 |
| kappa | OB-9, D8 (r-zig-slim on win-64) | `pixi run -e pkg conda-package`, then `conda-consume` | both exit 0 (1,820 s and 330 s); the 8 win-64 outputs `_14` built, each "all tests passed!"; r-zig-slim's test-win.R prints `BLAS: .../Library/lib/R/bin/x64/Rblas.dll`, `LAPACK: .../Rlapack.dll`, "conda R OK"; conda-consume's native-tools checks ok. The package's base.rdb carries kappa's user library (F28) |
| delta, docker `--platform linux/arm64` (qemu-user 9.2.2, ubuntu:24.04, pixi 0.84.2 aarch64; linux-aarch64) | OB-2, OB-7, OB-9, F15 | `-e openblas build`, `verify-tree`, `smoke`, `hermetic`; default `build`, `verify-tree`, `smoke`; the negative smoke | all pass (openblas build 8,562 s under emulation, default 1,718 s); smoke: BLAS and LAPACK libopenblas.so.0, "CPU: ARMv8 Processor rev 0 (v8l)" and "OpenBLAS Core: armv9sme" (qemu's emulated CPU, not a real one); default libRblas.so/libRlapack.so; hermetic passes with its note "strace unavailable or cannot trace" (ptrace under qemu-user), CRAN's R6 installed and removed; negative smoke exit 1. contract, pkg-parity and check not run under emulation: CI's ubuntu-24.04-arm openblas leg |

CI only (not run by the stage; lanes dispatch no CI): the windows-11-arm
openblas leg (OB-5's runtime proof: build, verify-tree, smoke with OB-2
and OB-9's lines, contract, pkg-parity, check, hermetic), the
macos-latest and macos-15-intel openblas legs (OB-6; local evidence above
on omicron), windows-11-arm default with patch 0019, and the
ubuntu-24.04-arm openblas leg's contract, pkg-parity and check (not run
under qemu). A Zen 4/5 runner stays chance only; OB-2's CPU line makes
such a run readable.

TEST cleanup: delta's `~/rz/b15-blas*` and the `b15-blas-arm` container
(its root-owned files removed through a container), omicron's
`~/.pixi/rz-b15-blas*`, kappa's `C:\Users\admin\rz-b15-blas` and the two
`pixi exec` envs this stage made there (`cached-envs-v0\powershell-*`,
`libopenblas-*`, created 04:49 and 05:06) are deleted. kappa's heavy lock
was held 04:24-05:42 (owner.txt `b15-blas`, then `b15-blas-kt3`) and
removed. The user library directories on delta and kappa (F28) were
made by other lanes and are left as they are.

## Review stage (2026-11-30)

An independent review of this tree after the TEST stage reported six
low findings, L1 to L6, and no high or medium one. Each was checked
against the code; all six hold, and each is fixed here (L4 by taking the
change out of this tree for integration). pixi.lock is unchanged:
0e84cc740c52.

| id | the review's point | checked | what was done |
|---|---|---|---|
| L1 | README's CI section still says openblas on linux and windows-latest and 21 legs; the devdocs index has no b15-blas row | V: README.md:655-656 and :679-681 against build.yaml's 24 legs (7 core, then 8 + 3 + 6 in build-full) | README's CI lines (24, openblas on all six), the BLAS section (OB-10) and the index row placed in this tree (D11 revised) |
| L2 | D3 and the CI commit's title say "trimmed", and nothing was removed | V: build-r.yaml's diff is the X64 guard, comments and section 4 rewritten | D3's text and the commit title say what changed |
| L3 | the hermetic comment says the check shows openblas.dll's VCRUNTIME140 loading from bin\x64, which it cannot tell | V: hermetic-check.sh:71, verify-tree.sh:1038-1042, verify-helpers.sh:263-266; the gap is every Windows tree's (F32) | the comment says what hermetic checks and points to F32; F26 corrected (D14) |
| L4 | the OB-14 hunk is in lane native's file | V, and more: lane rzig rewrites the same line (`git merge-file`: one conflict), and the new text named vendor-libs.sh, which lane rzig replaces | hunk removed (the line is 73676a7's again); the corrected line goes to integration (D13) |
| L5 | no task or CI step runs openblas_zen_check.zig's unit tests | V: not among toolchain-test's roots (zigbuild/toolchain/build.zig:354-365) nor in rzig-test (zigbuild/tools/rzig/test.sh) | a root of toolchain-test (D12); pixi.toml's comment says so |
| L6 | the drafts, the README handoff and the programs behind F18 and F21 live outside the repository | V | UPSTREAM-DRAFTS.md and PROBES.md (F18, F19, F21, F22) in this directory; the handoff's text is in README now; the host drivers and the logs stay in the wave's scratch, transient (D15) |

Tests (lock 0e84cc740c52, this tree rsynced to delta):

| host | what | result |
|---|---|---|
| delta | `pixi lock --check` | ok |
| delta | `zig fmt --check` zigbuild/tools/openblas_zen_check.zig and zigbuild/toolchain/build.zig | ok |
| delta | `pixi run toolchain-test --summary all`, conda-forge zig 0.17.1 | 22 of 22 steps, 61 of 61 tests; ten test roots (nine at 73676a7), the tool's "run test 3 pass (3 total)" |
| delta | the same with upstream zig 0.17.1 (`ZIG_BIN` = `pixi run fetch-zig`'s zig) | 22 of 22 steps, 61 of 61 tests |
| delta | `zig test zigbuild/tools/openblas_zen_check.zig` with both zigs; `pixi run openblas-zen-check` with no argument | 3 of 3 with each zig; exit 2 and the usage text |
| delta | negative: a failing test appended to the tool in the delta copy, then `toolchain-test` | fails, "'openblas_zen_check.test.b15-blas review: must fail' failed", 3 of 4 in that root: the root is wired; the file restored (`cmp`) |
| delta | actionlint 1.7.12 (with shellcheck) on build.yaml, build-r.yaml, stress.yaml, toolchain.yaml; `bash -n` and `shellcheck -x` on smoke-test.sh | actionlint 0 findings; the SC1091 and SC2016 infos only, as at 73676a7 |
| gamma | `git diff --check` | clean |
| gamma | `git merge-file` of each file this tree changes against the trees of lanes native, release, rzig, wheel, stress and recipe (2026-11-30) | two conflicts, both with lane release (the devdocs index's "Build 15" table, build-r.yaml's standalone-archive comment; see "For integration"); none elsewhere. Before D13 the toolchain build.zig had one with lane rzig |
| gamma | the bin/x64 VC++ runtime files of 73676a7's Windows standalone archives (F32) | `VCRUNTIME140.dll` in slim win-64, slim win-arm64 and minimal win-64 |

Not rerun: no R build or host run. The changes are README and record
text, two comments (build-r.yaml, pixi.toml), one line removed again
(OB-14) and one test root, which behaves the same on every host: the
tool compiled and ran on omicron and kappa in the TEST stage, and CI's
toolchain job runs toolchain-test on all six platforms with both zigs.

Cleanup: delta's `~/rz/b15-blas*` deleted; omicron and kappa hold none
of this lane's scratch (checked; kappa's `rz-b15-heavy.lock` is lane
rzig's, owner.txt `b15-rzig`). Script and logs:
`b15/lanes/blas/review/` (wave scratch).

## Not done, or open

- OB-1's unpin waits on a conda-forge win-64 build with #6014 or on
  OpenBLAS 0.3.35 (F17). Then: delete pixi.toml's
  `[feature.openblas.target.win-64.dependencies]` and its comment,
  `pixi lock` (only the win-64 openblas env may change), run
  `pixi run openblas-zen-check` on the new DLL (exit 0), delete
  build-r.yaml's diagnostics step in the same commit, kappa regression
  (build, verify-tree, smoke, contract, check), then CI's windows-latest
  openblas leg.
- F21's dsyrk difference stays unexplained (I); the TEST stage got the
  same 28 results.
- F24 (flang internals exported) is a note for a later build.
- F28 (a host user library in base.rdb, conda packages included): not
  this lane's; for lane rzig (the bootstrap's environment). Until then,
  build with no r-zig user library present, or with `R_LIBS_USER=NULL`.
- F29 (linux: openblas-built LAPACK callers do not load in the internal
  flavor): documented in the handoff; a fix waits for the flavor to be
  published (U5 a).
- F31 (Windows front ends crash on a missing script file): not this
  lane's; for lane native or rzig.
- F32 (the closure checks accept System32's VC++ runtime): not this
  lane's; for the owner of verify-helpers.sh (lane rzig this wave).
- The three upstream drafts are the user's to post (U4 a). (2026-11-30,
  user: I, not posted yet.)
- For integration (the commit split with files and hunks:
  `b15/lanes/blas/COMMITS.md`):
  - patch 0019's number follows lane native's change to 0018; if it is
    renumbered, the comments that cite "patch 0019" (scripts/smoke-test.sh,
    recipe/test-win.R, README's BLAS section) change with it;
  - OB-14 (D13): on lane rzig's line 920 of zigbuild/toolchain/build.zig,
    write `// links name a copy (the vendor step makes none since b13-build N7)`;
  - the recipe's 14 -> 15 changelog names patch 0019, for example
    `# Windows: sessionInfo(), extSoftVersion()["BLAS"] and La_library()`
    `# name Rblas.dll and Rlapack.dll (R patch 0019; b15-blas OB-9)`;
  - `git merge-file` against the other lanes' trees (2026-11-30): two
    conflicts, both with lane release. `.github/devdocs/README.md`: both
    add a "Build 15 (in progress)" table; keep one table with both rows.
    build-r.yaml's standalone-archive comment: take lane release's text
    (it says openblas is not packaged and no longer that its relocation
    is manual). No conflict in README.md, build.yaml, stress.yaml,
    pixi.toml, smoke-test.sh, test-win.R or the toolchain build.zig;
  - stress.yaml's input check comes after lane native's `msys_tools` and
    lane stress's `strict` inputs;
  - pixi.toml's hunks belong to three commits (the platforms line and its
    comment: win-arm64; the leg count: CI; the task and the pin comment:
    the check).

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-blas) put this lane fifth, after lanes rzig (series 002-013),
recipe (014-019), native (020-024) and wheel (025-031). Series 032 to
038 are this lane's seven commits, in COMMITS.md's order and with its
messages.

- **V (gamma).** COMMITS.md's staging commands (the three pixi.toml
  hunk patches by `git apply --cached`), run into a lane index from
  73676a7 (no commit), give seven trees; the last equals the worktree's
  files.
- **pixi.lock is not in the series.** Commit 3 (series 034) carries
  pixi.toml's platforms line and stress.yaml only. The lock change of
  this lane (0b512c3435b4 -> 0e84cc740c52, the openblas env's win-arm64
  section) comes back with integration's one relock, after the last
  code commit. V (delta, `pixi lock --check` on the merged tree, lock
  0b512c3435b4, nothing written): only the openblas environment would
  change, 70 packages added, among them libopenblas 0.3.34
  `pthreads_h0d97b43_2` and openblas 0.3.34 `pthreads_h2a8e138_2`, the
  records this lane's lock has.
- **V (gamma).** Every commit applied three-way with no conflict.
  recipe/test-win.R (032): this lane's `sessionInfo()` block sits before
  `cat("conda R OK\n")`, lane recipe's two-line tcltk tail follows it
  (the arm64 branch is gone), and lane rzig's iconvlist check stays.
  smoke-test.sh (033): lane rzig's iconvlist lines are part of the
  program, which runs from a file now. build.yaml (035): 24 legs, 7 in
  build and 17 in build-full, beside lane wheel's `recommended:` keys.
  Series 032-035 and 037 have this lane's added and removed lines
  exactly (034 without pixi.lock); only context lines differ.
- **Patch number: 0019 stays** (DECISIONS U3 a). Lane native deleted
  0018 (series 020), so the series is 0001-0017 and 0019; fetch.zig
  applies the directory's files in name order. V (delta): `pixi run
  fetch` printed "Applied the 18 patches", and the patched platform.c
  and Lapack.c hold 0019's three r-zig comments. 0018 and 0019 touch
  no common file, and 0014 (changed by lane native) touches
  Rprofile.windows only.
- **OB-14 (D13), done in series 036.** On lane rzig's line of
  zigbuild/toolchain/build.zig (`// links (lib/libopenblas.so, the
  vendor step's) name a copy`) now reads `// links name a copy (the
  vendor step makes none since b13-build N7)`. V (grep):
  zigbuild/tools/vendor.zig reads links but makes none. It is part of
  commit 5, this lane's one commit in that file; the message is kept.
- **F28 closed by lane rzig (V, delta).** Series 008 gives the
  bootstrap R only R's own library. Both flavors below were built with
  `~/.local/share/R/linux-64-zig/4.6` present and `R_LIBS_USER` unset,
  and verify-tree passed.
- **V (delta, linux-64, lock 0b512c3435b4 before and after, `pixi
  install --frozen`).** On the merged tree: `zig fmt --check`
  openblas_zen_check.zig and zigbuild/toolchain/build.zig (0.17.1);
  `bash -n` and shellcheck 0.11.0 `-S warning` of smoke-test.sh (0
  findings, as series 031); YAML parse and actionlint 1.7.12 (with
  shellcheck) of build.yaml, build-r.yaml and stress.yaml (0 findings);
  recipe/test-win.R parses; `zig build -l` for slim and for
  `-Dblas=openblas` (8 steps each); `rzig-test`: 253/253, fetch 12/12,
  bootgate 5/5, vendor 4/4, check-test.sh 68 passed; `toolchain-test
  --summary all` with conda-forge zig and with `fetch-zig`'s upstream
  0.17.1: 28/28 steps, 73/73 tests each, 13 test roots, the third
  "3 pass (3 total)" (I: this tool's, third in the list; the summary
  does not name roots); `pixi run openblas-zen-check` with no argument:
  exit 2 and the usage text.
- **V (delta, linux-64).** `build` (141 s), `verify-tree`, `smoke`:
  "numerics OK", BLAS libRblas.so, LAPACK libRlapack.so. `-e openblas
  build` (116 s), `verify-tree`, `smoke`: BLAS and LAPACK
  libopenblas.so.0, "CPU: Intel(R) Core(TM) i9-10900X CPU @ 3.70GHz",
  "OpenBLAS Core: SkylakeX"; `hermetic` passes (strace: /bin/sh, env,
  the launchers, rzig, zig-cc). The default flavor's smoke against the
  openblas tree exits 1 with "sessionInfo() names BLAS ..." (F30).
- **V (delta).** Patch 0019's platform.c and Lapack.c of the merged
  tree (this lane's xc0019.sh), `zig cc -target x86_64-windows-gnu` and
  `aarch64-windows-gnu`, conda-forge and upstream zig 0.17.1: 8 of 8
  compile, 0 errors, each object imports GetModuleHandleW,
  GetModuleHandleExW, GetProcAddress, GetModuleFileNameW,
  WideCharToMultiByte.
- Not run here: Windows (0019 runs only there), macOS, linux-aarch64,
  the CI legs. Owners: the post-integration test stage (kappa: build,
  smoke, test-win.R's block in conda-package win-64) and the build-15
  CI wave (windows-11-arm openblas, the macOS openblas legs,
  ubuntu-24.04-arm's contract, pkg-parity and check).
- Open items of this lane, with owners, are in MERGE-LOG.md, "Deferred
  to Fixups" (merge-blas): the recipe changelog line (the bump), the
  relock, the devdocs index table and build-r.yaml's archive comment
  (merge-release), F31 and F32, F24 and F29.
- **F32 taken (fixups).** `win_system_dll` (scripts/verify-helpers.sh)
  never accepts `vcruntime140*`, `msvcp140*`, `vcomp140.*` or
  `concrt140.*`, whatever System32 holds, so verify-tree's closure,
  hermetic, verify-toolchain and verify-recommended want the tree's own
  copy. The host runs are in MERGE-LOG.md, section "fixups".
  V (kappa, win-64, the merged tree with every fixup): verify-tree
  ("DLL closure verified: 68 PE files; 35 DLLs they import are in the
  tree, 20 the system's"), verify-toolchain ("closures verified: 98 PE
  files"), verify-recommended (13 binaries), hermetic and verify-package
  all pass with the rule, so every VC++ runtime DLL a Windows tree
  imports is its own copy. win-arm64: CI's windows-11-arm legs.
- **Bump (integration, 2026-11-30).** The changelog lines (patch 0019,
  OB-9) are in recipe.yaml's `14 → 15` entry as written above.
- **Relock (integration, 2026-11-30).** pixi.lock 0b512c3435b4 ->
  1cf4c9cd521a (`pixi lock` on delta, pixi 0.85.0, on series 056). Its
  openblas part is this lane's lock change exactly: the same 96 added
  lines as 0e84cc740c52, the openblas env's new win-arm64 section (70
  packages, libopenblas 0.3.34 `pthreads_h0d97b43_2` and openblas 0.3.34
  `pthreads_h2a8e138_2`); win-64's openblas env keeps 0.3.33 (OB-1); no
  other environment changed on win-arm64. V (delta): `pixi lock --check`
  ok; `pixi install --locked -e openblas` ok. Package diff: MERGE-LOG.md,
  section "bump".

## Suggested commits (one per topic)

The split, with every file and pixi.toml's hunks, is also in the wave's
notes (`b15/lanes/blas/COMMITS.md`), in this order:

1. `fix: name the BLAS and LAPACK libraries in sessionInfo() on Windows (R patch 0019)`
   (zigbuild/patches/R-4.6.2/0019-windows-blas-lapack-path.patch,
   recipe/test-win.R)
2. `test: smoke runs its R program from a file, checks BLAS and LAPACK on every OS, and prints the openblas CPU and core`
   (scripts/smoke-test.sh)
3. `feat: the openblas flavor on win-arm64` (pixi.toml: the
   `[feature.openblas]` comment and platforms; pixi.lock;
   .github/workflows/stress.yaml)
4. `chore(ci): openblas legs on windows-11-arm and macOS, hermetic on openblas, the openblas diagnostics on x64 only and against the newest build`
   (.github/workflows/build.yaml, .github/workflows/build-r.yaml,
   pixi.toml: the leg count)
5. `feat: a check that tells when the win-64 openblas pin may go`
   (zigbuild/tools/openblas_zen_check.zig, zigbuild/toolchain/build.zig,
   pixi.toml: the task and the pin comment)
6. `docs: the BLAS flavor and the 24 CI legs in the README` (README.md)
7. `docs: the b15-blas record, its upstream drafts and probe programs`
   (.github/devdocs/README.md, .github/devdocs/b15-blas/PLAN.md,
   .github/devdocs/b15-blas/UPSTREAM-DRAFTS.md,
   .github/devdocs/b15-blas/PROBES.md)

## Final review (2026-12-01)

W5 (b15/final/review-windows, V): build-r.yaml's hermetic step comment
(series 035) said verify-tree's closure check "on Windows counts any
DLL in System32 as the system's, the VC++ runtime too (F32)". Since
series 052 (fixups) win_system_dll never counts the VC++ runtime as the
system's (verify-helpers.sh: vcruntime140*, msvcp140*, vcomp140,
concrt140), so the tree must hold it. The comment says so now (series
089).
