# flang-pixi → r-zig-pixi handoff: review of the Phase 2 wiring, caveats, and everything learned on the toolchain side (2026-09-19)

Written from the flang-pixi side after reviewing this repo's Phase 2
implementation (build.zig `FortranCompiler`/`findFlangRt`/`fortranOne`/
`linkFortranRt`, pixi.toml + recipe.yaml target splits, the osx-arm64
vendored config, scripts/env.sh, zigbuild/tools, CI). Ground truth for
the toolchain is flang-pixi `docs/10-status-log.md` (log), `docs/11`
(interface contract), `docs/14` (what is on universe). Everything below
is measured, not assumed, unless marked *expect*.

## 0. What flang-pixi ships (facts to build against)

| | |
|---|---|
| packages | `lld-zig`, `flang-zig`, `flang-rt-zig` — version **23.1.1**, zig 0.16.0, channel `https://prefix.dev/universe`. `llvm-zig` is build-time only and is never published. |
| subdirs | all six: linux-64, linux-aarch64, osx-64, osx-arm64, win-64, win-arm64 — every one validated on GitHub's native runners (smoke + Fortran OpenMP; ABI probe on unix). |
| build numbers | **differ per subdir** (each bump fixed one subdir): win-arm64 lld `_3`/flang `_4`/flang-rt `_7`; linux-aarch64 + osx-64 flang-rt `_5`; the rest lower. **Pin by version only** (`flang-zig ==23.1.1`), never by build string. Older win-arm64 builds still on universe are dead (fail to load); the solver picks the newest, so they only bite if someone pins them. |
| flang binary | `$PREFIX/bin/flang` (unix), `$PREFIX/Library/bin/flang.exe` (win); `flang-new` alias exists too. `flang-zig` run-depends on `lld-zig`. |
| runtime archive | `lib/clang/23/lib/<dir>/libflang_rt.runtime.a` with `<dir>` = `x86_64-unknown-linux-gnu` / `aarch64-unknown-linux-gnu` / `darwin` (macOS, both arches; a `.dylib` sits beside the `.a`) / `Library/lib/clang/23/lib/x86_64-w64-windows-gnu` / `aarch64-w64-windows-gnu` (Windows). `lib/libflang_rt.runtime.a` symlink/copy exists on unix as a convenience. `findFlangRt`'s two-level glob is the right consumer code. |
| intrinsic modules | `lib/clang/23/finclude/flang/<conda-triple>/*.mod` (`x86_64-conda-linux-gnu`, `aarch64-conda-linux-gnu`, `x86_64-apple-darwin13.4.0`, `arm64-apple-darwin20.0.0`; Windows `x86_64-w64-mingw32` / `aarch64-w64-mingw32` with a copy under the `*-w64-windows-gnu` name). The driver only finds them through `flang.cfg` (next row). |
| `flang.cfg` (unix) | `-Wl,-L,<CFGDIR>/../lib`, `-Wl,-rpath,<CFGDIR>/../lib`, `-fintrinsic-modules-path <CFGDIR>/../lib/clang/23/finclude/flang/<triple>`, `-Wl,-rpath-link,…`, `--sysroot=<CFGDIR>/../<triple>/sysroot` (linux), `-fuse-ld=lld`, `--rtlib=compiler-rt`. |
| `flang.cfg` (win) | `-fuse-ld=lld`, `-fintrinsic-modules-path <CFGDIR>/../lib/clang/23/finclude/flang/<arch>-w64-mingw32`, and on win-arm64 `-lcompat_arm64`. |
| OpenMP | flang-rt-zig run-depends on conda-forge **`llvm-openmp`** (host dep on win) and ships `omp_lib.mod`, `omp_lib_kinds.mod`, `omp_lib.h` next to the intrinsic modules; on Windows also `Library/<triple>/lib/libomp.dll.a` (import lib for conda-forge's `libomp.dll`, made with zig dlltool) and an empty `libatomic.a` (the MinGW driver emits `-latomic -lomp`). Never build a second libomp: one OpenMP runtime per process, the same `libomp.dll`/`libomp.so` zig cc's C code uses. `flang -fopenmp` + `use omp_lib` proven on all six subdirs. |
| Windows CRT | `Library/<arch>-w64-mingw32/lib/` holds zig's mingw CRT extracted into GNU names (`libmsvcrt.a` = zigc + all UCRT api-set import libs merged; `libmingw32.a`; `libgcc.a` = compiler-rt; `libkernel32.a` …) so the flang driver's MinGW toolchain logic links without gcc. On win-arm64 `libmsvcrt.a` also contains a `wcstold` shim (zig's aarch64 CRT lacks it) and `libcompat_arm64.a` exists (see §3). |
| what is NOT shipped on Windows | no `llvm-nm`, `llvm-ar`, `llvm-objdump`, `dlltool` binaries — flang-zig ships `flang.exe`, `flang-new.exe`, `bbc.exe`, `tco.exe`, `fir-opt.exe`, `fir-lsp-server.exe`, `f18-parse-demo.exe`; lld-zig ships `ld.lld`, `lld-link`, `lld`, `ld64.lld`, `wasm-ld`. |
| glibc floor | linux packages depend on `__glibc >=2.17` / `sysroot_linux-64 >=2.17` (enforced by a build-time tripwire in flang-pixi). macOS floor `__osx >=11.0` (arm64) / `>=10.13`-class (osx-64, see docs/06). Same floor r-zig-pixi already ships against. |
| closure cost | ~1.5 GiB installed per platform (flang-zig ~880 MiB unix / 173 MiB compressed on win, lld-zig ~94 MiB compressed, flang-rt-zig ~6 MiB). |

## 1. Review of what is in the repo now

**Right, keep:**
- Fortran compiler as a *dependency decision*, probed on disk, printed once (`r-zig: Fortran compiler = …`). Matches flang-pixi's contract #1.
- The uncommitted BUILD_PREFIX-then-CONDA_PREFIX probe order in build.zig is correct for rattler-build: compilers live in `$BUILD_PREFIX`, the runtime in the host prefix; `findFlangRt` searching the host prefix is right because flang-rt-zig is a host dep. Keep both `flang-zig` (build) and `flang-rt-zig` (host + run) in the recipe exactly as done for osx-arm64.
- `-lflang_rt.runtime` linked **statically**, `link_libcpp` on macOS. Measured on the Linux archives: the only C++-runtime undefined symbol is `__cxa_atexit` (libc), so Linux needs no libc++; macOS evidently does (you found it) — *expect* Windows to behave like macOS, so set `link_libcpp = true` there too when the win-64 leg comes (zig links its libc++ statically on windows-gnu; there is no libc++.dll to depend on).
- `SHLIB_OPENMP_CFLAGS=-fopenmp` kept; `R_SYSTEM_ABI … ClassicFlang`; explicit FLIBS (contract #3: autoconf mis-parses flang's `-###`).

**Will break, fix before the next platform:**

1. **The LLVM major is hard-coded in every vendored FLIBS.** osx-arm64: `-L@ZR_CONDA@/lib/clang/23/lib/darwin`; linux-x86_64: `-L@ZR_CONDA@/lib/clang/22/lib/x86_64-unknown-linux-gnu` with `FC_VER = flang 22.1.8`. That string lands in the installed `Makeconf`, i.e. in every user package link. conda-forge already ships flang 23.1.1 on linux-64, so the next fresh solve of `flang = "*"` (rattler-build always solves fresh — the same class of bug as the gfortran 15.2.0→16.1.0 path you already hit) makes the `-L` dir vanish and `-lflang_rt.runtime` fail to resolve. Fix once, generically: let gen-subst.sh capture the path as a token (`@ZR_FLANGRT_DIR@`) and have build.zig substitute it from `findFlangRt` at build time, the same way `@ZR_CONDA@` is substituted. Then bumping flang-pixi to LLVM 24 later costs nothing here.

2. **Fortran OpenMP regressed silently on flang platforms.** gfortran configs carry `SHLIB_OPENMP_FFLAGS=-fopenmp`; both flang captures have it empty (R's configure probes `use omp_lib`, which failed because no `omp_lib.mod` existed when they were captured). With flang-rt-zig ≥ build 4 the module exists and `flang -fopenmp` links against conda-forge's libomp on every subdir, so packages using `$(SHLIB_OPENMP_FFLAGS)` (there are CRAN packages with Fortran OpenMP) can have it back: set `SHLIB_OPENMP_FFLAGS=-fopenmp` in the flang-zig configs, or re-capture with the module present. Caveat for linux-64 while it stays on **conda-forge's** flang: conda-forge's `llvm-openmp` ships no `omp_lib.mod`, so `use omp_lib` fails there (directives alone work). Moving linux-64 to flang-zig too would make all six identical.

3. **Windows still hard-codes gfortran** in `buildWindows`: `FC_VER = "gfortran (conda-forge, MinGW target)"`, `FC = "<conda>/Library/bin/gfortran.exe"`, and the gfortran-specific import-lib dance in `linkFortranRt`. With flang the Windows leg needs: `FC = "<conda>/Library/bin/flang.exe"` (absolute path — same reasoning as gfortran: never route flang through BINPREF, and **never copy `flang.exe` anywhere**: it finds `flang.cfg` relative to its own location, and without the cfg every compile dies with "cannot find module iso_c_binding" / "runtime derived type info descriptor was not generated"), `FLIBS = -L<conda>/Library/lib/clang/23/lib/x86_64-w64-windows-gnu -lflang_rt.runtime`, `SHLIB_FCLD = $(FC)` so Fortran packages link through the flang driver (which then applies `-fuse-ld=lld` and needs `ld.lld.exe` from lld-zig on PATH — it is, in `Library/bin`), and `FC_VER` from `flang --version`.

4. **Dropping `gfortran` on win-64 also drops binutils.** `winMakeImportLibFor` / `winMakeImportStub` call `x86_64-w64-mingw32-dlltool` and `x86_64-w64-mingw32-nm`, which come with conda-forge's gcc toolchain, and neither flang-zig nor lld-zig ships an nm. Options: `zig dlltool` is a drop-in replacement for dlltool (`zig dlltool -m i386:x86-64 -d x.def -D R.dll -l R.dll.a`; flang-pixi builds `libomp.dll.a` exactly this way); for the symbol dump either keep a binutils package in build deps, use conda-forge's `llvm-tools` (MSVC-built but reads COFF fine), or parse the COFF symbol table in a few lines of Python (flang-pixi's `scripts/pe-exports.py` does the DLL-export half).

5. **CI's Windows consume test solves without universe.** `pixi init --channel "$channel" --channel conda-forge` — once `r-zig-slim` run-depends on `flang-zig` on win-64 that solve needs `--channel https://prefix.dev/universe` too. Same for any fresh `pixi init` a user does: document it.

6. **osx-64 in CI runs on `macos-15-intel`, so the Rosetta caveat is only on omicron.** flang-pixi's osx-64 packages were built under Rosetta and then validated on a real Intel runner (run 35444075028); the build host's `CONDA_TOOLCHAIN_HOST` was unset in that setup, which is why flang-rt `_5` derives its paths from `target_platform`. Nothing to do here, but if osx-64 flang-rt looks wrong, check you have `_5`, not `_4`.

## 2. Traps we hit that a consumer can hit too

- **zig's Run-step cache does not track the flang binary.** After swapping the Fortran compiler (gfortran → flang, or flang 22 → 23) `zig build` happily reuses old `.o`/`.mod` outputs: `rm -rf build/zig-cache` (and the global cache if `--global-cache-dir` is used) or you will "validate" the old objects. This is how the first "flang 23 passes lapack.R" run on linux-64 was nearly wrong.
- **LLVM 23 moved the intrinsic `.mod` files** from `include/flang` to `lib/clang/23/finclude/flang/<driver-triple>/`, and the driver matches that directory name exactly. flang-pixi renames it to the conda triple and points the driver there in `flang.cfg`. Consumers should not pass `-fintrinsic-modules-path` themselves and should not rely on `include/flang` existing (it does not).
- **flang warnings that look like errors.** `-Wfolding-failure` on loessf.f/cmplx.f/dlapack.f (`exp(real(kind=8)) cannot be folded on host`) is harmless; zig prints captured stderr under a "failed command" heading even for exit 0. Also *expect* `-fpic` to be reported as unused on Windows; drop it there rather than teaching yourself to ignore the warning.
- **macOS: the `.dylib` beside the `.a`.** Your `preferred_link_mode = .static` handles libR/libRblas/libRlapack; but a *package* linked by the flang driver with `-L…/darwin -lflang_rt.runtime` (FLIBS in Makeconf) lets ld64.lld pick the dylib first, so package `.so`s may carry an `@rpath/libflang_rt.runtime.dylib` dependency resolved through `-Wl,-rpath,<CFGDIR>/../lib` from `flang.cfg`. minqa passed the contract suite, so it resolves — just know which one you got (`otool -L`) before promising relocatability of user-built packages. If you want the static one always, put `<dir>/libflang_rt.runtime.a` in FLIBS instead of `-lflang_rt.runtime`.
- **Linux: `flang.cfg` adds `-Wl,-rpath,$CONDA/lib` to every driver link.** package-standalone.sh strips `-Wl,-rpath,$CONDA/lib` from Makeconf, but the cfg re-adds it inside the driver, so user-built Fortran packages get an absolute RUNPATH to the env's lib dir. Harmless in a pixi env; relevant only to the "relocatable bundle" story.
- **Linux: `--sysroot` in `flang.cfg` and the glibc floor.** flang-zig links against conda's `sysroot_linux-64 2.17` (the cfg's `--sysroot`) and `--rtlib=compiler-rt`, so Fortran objects never reference glibc symbols newer than 2.17 — consistent with zig's `-target …-gnu.2.17`. Your gfortran-only `-fno-tree-loop-vectorize` (libmvec) is not needed for flang: flang never picks up glibc's `math-vector-fortran.h`.
- **`SDKROOT` on macOS.** The flang driver locates the SDK via `xcrun` when `SDKROOT` is unset; in a sandbox without Xcode CLT that yields "library not found for -lSystem". flang-pixi's CI sets `SDKROOT=$(xcrun --show-sdk-path)` explicitly. rattler-build's conda-forge-style activation usually sets it; if a link step fails only in the package job, this is the first thing to check.
- **Windows: `SHLIB_OPENMP_FFLAGS=-fopenmp` needs the two shims.** The MinGW driver emits `-latomic -lomp`; both resolve only because flang-rt-zig ships `libatomic.a` (empty) and `libomp.dll.a` in the CRT lib dir. `llvm-openmp` must be installed at link *and* run time (it is a run dep of flang-rt-zig, so a normal solve has it).
- **`pixi publish` / pixi-build would silently raise your glibc floor.** Not your path today, but if r-zig-pixi ever builds packages through pixi-build instead of rattler-build: pixi derives `c_stdlib_version` from the *build machine's* `__glibc`/`__osx` (defaults 2.28/13.0) and ignores `variants.yaml`; only `[workspace.build-variants]` in the manifest overrides it. flang-pixi lost two days to packages that said `__glibc >=2.28` while the recipe said 2.17. `scripts/check-stdlib-floor.py` there is a 60-line tripwire you can copy.
- **prefix.dev quirks.** `rattler-build upload prefix` prints nothing on success without `-v`; repodata re-indexes asynchronously (minutes; Windows subdirs were slowest) — verify uploads through the GraphQL API, not by absence of an error. The upload key scope needed to delete a file (`channel:delete-package`) is separate; plan for dead builds to linger.

## 3. Windows on ARM (for when win-arm64 becomes a platform here)

Three gaps in zig 0.16's bundled mingw-w64 CRT for `aarch64-windows-gnu`, all found the hard way, all self-contained in flang-pixi's packages — but only for links that go through the **flang driver**. `zig build` links get none of them and need them as follows:

1. **`__C_specific_handler` (SEH personality, referenced by any code using `__try`/SEH; all of LLVM).** zig's arm64 `libkernel32.a` claims KERNEL32.dll exports it — true on x64 only; arm64 kernel32 and ntdll do not, arm64 exports it from the UCRT (`api-ms-win-crt-private-l1-1-0.dll` → ucrtbase; also vcruntime140). Plain `zig cc` resolves it right; anything that names `-lkernel32` ahead of the CRT (**CMake's MinGW platform module does on every link line**) resolves it from KERNEL32 and the exe/dll dies at load with `0xC0000139 STATUS_ENTRYPOINT_NOT_FOUND`. flang-pixi's fix is `Library/aarch64-w64-mingw32/lib/libcompat_arm64.a` (a one-symbol import library for the private api set + the wcstold shim), on every link of its own builds and via `-lcompat_arm64` in `flang.cfg`. R itself does not use SEH; R packages built with CMake (or anything passing `-lkernel32`) would. build.zig never links kernel32 explicitly, so R.dll is fine; keep it that way.
2. **`wcstold` is missing from zig's aarch64 CRT** (x64 has it). One-line shim: `long double wcstold(const wchar_t *n, wchar_t **e) { return (long double)wcstod(n, e); }` — exact on arm64 Windows where long double is double. flang-pixi bakes it into the extracted `libmsvcrt.a` for flang links; a `zig build` of anything calling `wcstold` needs its own copy.
3. **`__intrinsic_setjmpex` is fine.** arm64 ucrtbase exports it (verified from the real DLL); the first guess that setjmp was missing cost a full 3.5 h chain rebuild. Lesson that transfers: when a Windows binary exits `0xC0000139`, do not diff imports against another arch — resolve every imported symbol on the target machine. flang-pixi's `scripts/pe-resolve-imports.py` (pure Python, `GetProcAddress` per import) does that and is now the CI diag step; the Windows SDK NuGet `Microsoft.Windows.SDK.CPP.arm64` (`c/ucrt/arm64/ucrt.lib`, `c/um/arm64/kernel32.Lib`) plus the redist `ucrtbase.dll` inside the base SDK NuGet are the offline ground truth for what arm64 Windows exports.

Also: the `zig_win-arm64` package exists only in the win-64 subdir, so win-arm64 is a cross-only target for anything built with zig through conda (r-zig-pixi included) until that changes; `windows-11-arm` hosted runners can *run* the result.

## 4. Per-platform checklist before flipping a default (what flang-pixi already proved, so you only re-prove the R side)

For each platform, flang-pixi's `test.yml` run on the native runner already shows: `flang --version`, hello + derived types (exercises the intrinsic-module path), `-fopenmp` with directives and `use omp_lib` (3 threads), and on unix the zig-cc↔flang ABI probe. What only r-zig-pixi can prove: `pixi run build` at -O2, `check`'s lapack.R (the gfortran-darwin zgesdd miscompile detector), the contract suite (minqa = package Fortran through `$(FLIBS)`; data.table = OpenMP), `verify-package`, and the conda-package job with a *fresh* solve (that is where hard-coded paths and missing channels surface, never in the dev env with its lockfile).

Order that matches value and risk: osx-64 (same mechanism as osx-arm64, runtime dir also `darwin`, no Rosetta in CI) → linux-aarch64 (flang-rt `_5`; drops the gfortran sysroot-leak workaround) → win-64 (items 3–5 above; the only MinGW flang in existence, so also the only path to zero-gfortran on Windows) → win-arm64 (§3, plus adding the platform).

## 5. Where to look in flang-pixi

`docs/11` interface contract (items 5–8 added 2026-09-19 for the Windows legs) · `docs/10` status log (every finding, dated; the 2026-09-19 entries cover finclude, OpenMP, the two win-arm64 diagnoses) · `docs/14` publishing runbook + the live file list on universe · `docs/06` recipe conventions (why standalone rattler-build, not pixi-build) · `docs/13` zig-feedstock glibc coupling · `scripts/ci-smoke.sh`, `ci-omp.sh`, `ci-abi.sh`, `pe-resolve-imports.py`, `check-stdlib-floor.py` (all reusable as-is) · `tests/openmp/*.f90` (OpenMP smoke sources).

## 6. The conda-forge zig is not upstream zig — reconciled with r-zig-pixi's findings (2026-10-01; first written 2026-09-30, flang-pixi docs/16)

Measured on zig-feedstock build 19; corrected and extended after this
branch's own measurements (PLAN.md "flang-pixi handoff §6, reconciled" and
"Packaging (phase T)"). Facts, then what flang-pixi recommends.

**libc++**
- conda-forge's zig prefers a *shared* libc++ whenever
  `<zig lib dir>/../../lib/libc++.{1.dylib,so.1}` exists (patch
  `Lld.zig-prefer-shared-libcxx`, native-arch links only, no opt-out:
  `-static-libstdc++` is ignored, `-stdlib=` stripped by the wrappers).
  Always true on macOS (`zig_impl_osx-*` run-depends on `libcxx 21.*`), true
  on Linux the moment a `libcxx` package enters the env, never on Windows
  today (no `libc++.dll.a` there).
- The `ZIG_LIB_DIR` mirror defeats it: a **real** directory `<mirror>/lib/zig`
  whose entries are symlinks into the env's `lib/zig`. The probe is an
  `access()` on `<lib dir>/../../lib/<name>`, and the kernel resolves `..`
  after following symlinks, so a symlinked `lib/zig` would point the probe
  straight back into the env. Both projects use the same construction;
  flang-pixi's four build scripts have since 2026-09-30, r-zig-pixi's
  `zig-build.sh` and shims too.
- **`zig build`'s local cache is not keyed on the probe's outcome** (found
  by r-zig-pixi): a warm cache hands back shared-libc++ link outputs after
  the mirror is switched on, so a mirror build needs its own
  `ZIG_LOCAL_CACHE_DIR` or a cold cache. Plain `zig cc` follows
  `ZIG_LIB_DIR` on every call. (flang-pixi builds in fresh rattler-build
  work dirs, so it never saw this.)
- flang-pixi's packages are static libc++ on all six subdirs (published
  2026-09-30; universe pruned to exactly the 18 live files). The macOS
  binaries depend on `libSystem` only and the packages no longer depend on
  `libcxx`. Exceptions crossing from a package into code built against a
  different libc++ are catchable only as `catch(...)`: known, accepted.

**The flang runtime: link the archive by path, and keep the dylib off the
line (2026-10-01).** The clang resource dir (`lib/clang/23/lib/darwin` on
macOS, `lib/clang/23/lib/<triple>` on Linux) holds both
`libflang_rt.runtime.a` and the shared library, and `lib/` symlinks both.
Two traps, both measured:
- `-L<dir> -lflang_rt.runtime` takes the shared one on macOS (zig and the
  flang driver alike; the driver also records an absolute rpath to the env's
  `lib`), so packages built that way load only inside the build env. Your
  archive-path `FLIBS` is the right rule.
- **Apple's `ld` cannot link the archive while the dylib is reachable.**
  zig-built dylibs export `___dso_handle` (Apple-built ones do not;
  `libflang_rt.runtime.dylib` does). The flang driver always adds
  `-lflang_rt.runtime` plus the resource dir, so `flang -shared obj
  <dir>/libflang_rt.runtime.a` through Apple's `ld` (R's
  `SHLIB_FCLD=$(FC)` on macOS) fails: `ld: fixup error
  (kind=arm64_adrp_lo12) at '__GLOBAL__sub_I_external_unit.cpp' … target
  '___dso_handle'`, with `_4` and `_8` alike. It links when the dylib is off
  the search path (archive-only dir first on `-L`), with `-fuse-ld=lld`,
  and under zig's own linker. If your Fortran packages currently link, check
  which linker and search path they really use; the robust fix is on the
  flang-pixi side (next bullet).
- **Done 2026-10-01 (evening): flang-rt build 9** — static-only (no
  `.so`/`.dylib` on any subdir) with hidden visibility, on universe as
  linux-64 `zig_501841f_9`, linux-aarch64 `zig_852aba2_9`, osx-arm64
  `zig_eb63498_9`, osx-64 `zig_79df4ff_9` (Windows unchanged: `_4` win-64,
  `_7` win-arm64, always static-only). Verified from universe: on osx-arm64
  the flang driver through Apple's `ld` links the archive path and
  `-lflang_rt.runtime` alike, results depend on `libSystem` only, and a
  Fortran dylib exports 2–4 symbols (was 828); on linux-64 a Fortran `.so`
  exports 2 (was 1,238). Re-lock with `build-number >= 9` and drop any
  version-script workaround; `FLIBS` may keep the archive path.
- Your `_4` numbers: the 88 members at 13.0 are flang-rt `_4`; `_8` (on
  universe since 2026-09-30) is 11.0 throughout — re-lock to see it. The
  macOS dylib depends on `libSystem` only (no libc++).

**Runtime symbols re-exported by Fortran packages (your question).**
Measured: a Fortran `.so` linking the archive statically exports 1,238
symbols on Linux (1,142 runtime: `_Fortran*`, `_ZN7Fortran*`, CFI_*, …) and
828 on macOS (808 runtime). flang-pixi's view: hide them, at build time.
Link-time options are uneven — Linux: a version script through zig+lld
works (`{ global: *; local: _Fortran*; _ZN7Fortran*; _ZNK7Fortran*;
_ZT[VIS]N7Fortran*; };` leaves 25 exports; `--exclude-libs` is rejected by
zig); macOS: zig's Mach-O linker *accepts and ignores*
`-exported_symbols_list` and rejects `-unexported_symbols_list` and
`-hidden-l`, so nothing at link time works under zig there. flang-rt has no
visibility option of its own (hidden only for CUDA offload objects), so
build 9 compiles the runtime with `-fvisibility=hidden
-fvisibility-inlines-hidden`; consumers export nothing of it without doing
anything (measured above). Code that wants the runtime's C API (`CFI_*`)
must link the archive itself.

**macOS deployment target and flang — closed (2026-10-01, both sides).**
- A flang-compiled object carries `minos` = the host SDK's version (26.0 on
  omicron) unless told otherwise. `-mmacosx-version-min=13.0`,
  `-mmacos-version-min=13.0`, `--target=arm64-apple-macosx13.0` and
  `MACOSX_DEPLOYMENT_TARGET=13.0` all give 13.0, for objects and flang's own
  links. The flag beats the env var (flag 11.0 + env 13.0 → 11.0, silently)
  and the last flag wins. Your choice — the flag in R's build and inside
  Makeconf's `FC` — is right.
- zig's Mach-O linker stamps the link's floor over newer objects without a
  word; Apple's `ld` warns and does the same. flang's own macOS link runs
  Apple's `ld` and needs `SDKROOT` (`-fuse-ld=lld` works but still needs
  the SDK's `libSystem.tbd`): the Xcode CLT is a requirement of any tier
  that links Fortran on macOS.
- `-target <arch>-native.13.0` (literal `native` + `MAJOR.MINOR`) is
  verified at the binary level on osx-arm64, no macOS 13 load test yet:
  `minos 13.0`, no `LC_RPATH` per `-L`, the SDK's headers and libSystem;
  at link time add `-F$SDK/System/Library/Frameworks` and
  `-L$SDK/usr/lib` LAST (SDK `-L` first silently binds `-lz`/`-liconv`/
  `-lcurl` to the SDK's `.tbd` stubs against conda's headers; a missing SDK
  `-L` is what produced the conda-forge zig panic and upstream's libobjc
  error). The `-fvisibility=hidden -O3` crash did not reproduce.
  `<arch>-macos.13.0` stays unusable (loses `usr/include`: `net/if_media.h`,
  libDER). conda-forge zig still links the shared libc++ with any pinned
  target unless the mirror is on. The same form works on the conda-forge
  zig 0.17 dev snapshot (measured 2026-10-01 on omicron).

**Windows, corrected.** r-zig-pixi's shims call `x86_64-w64-mingw32-zig.exe`
from `zig_impl_win-64` — the real zig binary (`zig.bat` only forwards to
it), whose default target is `x86_64-windows…-gnu`, the gnu ABI. The MSVC
default and the flag dropping belong to the `zig_win-64` wrappers
(`x86_64-w64-mingw32-zig-cc.exe`/`-cxx.exe`, ~200 KB) only; those fail with
`WindowsSdkNotFound` on a machine without Visual Studio unless given
`-target x86_64-windows-gnu`. The host's Windows 11 version reaches
neither the PE header versions (6.0) nor `_WIN32_WINNT` (0x0a00). The
arm64 `__C_specific_handler` entry in zig's kernel32 import library is
still present in build 19 (§3).

**Wrapper flag drops (the `zig_win-64`/`zig_linux-64`/`zig_osx-*` `-cc`/
`-cxx` wrappers only):** `-march=`, `-mtune=`, `-ftree-vectorize`,
`-fstack-protector*`, `-fno-plt`, `-fdebug-prefix-map=`, `-stdlib=`,
`-lgcc_s`, `-lgcc_eh`, `-Wl,-rpath-link*`; `-static-libstdc++` is reported
unused. Plain zig honours them all. Keep plain zig behind the shims.

**Lockfile notes (r-zig-pixi's):** `libcxx 21.1.8` sits in every macOS R
build env through `zig_impl_osx-*` and cannot be dropped; `23.1.2` only in
the Python-only `wheel` env (irrelevant). Mixed zig builds (`_19` in
minimal, `_15` elsewhere): unify on `_19`, the build all of this was
measured on.

**Shipping zig means shipping conda LLVM 21** (`libllvm21`,
`libclang-cpp21.1`; `vc14_runtime`+`ucrt` on Windows; `libcxx` on macOS):
the conda zig binary is dynamically linked, unlike upstream's.

**rattler-build pitfalls r-zig-pixi hit (not seen in flang-pixi, which has
no staging outputs or `path:` sources):** the staging-output `build_cache`
key does not hash `path:` sources, so local rebuilds after editing them
reuse the old output (delete `<output-dir>/build_cache`); a staging output
gets no `PKG_NAME`/`PKG_VERSION`, pass them via `script: {file, env}`.

## 7. Long-term vision — a static R channel — and the one-build-number-per-release rule (2026-10-06; flang-pixi docs/18, docs/13)

**The vision (user, 2026-10-06).** A conda channel that distributes a
portable R and R packages whose compiled code is statically linked: packages
stay `.so`/`.dylib`/`.dll` (R dlopens them) but carry their third-party
libraries inside, with hidden visibility, and depend at run time only on R,
libc, and a small set of single-instance runtimes shipped with R itself.
Packages may be *built* with conda-forge tools but must be distributable
without conda-forge run-time dependencies — CRAN's macOS/Windows binary
model extended to Linux, zig as the toolchain, flang-pixi as the compiler
layer. Nothing is being built for it yet; this section says what it would
ask of r-zig-pixi so it can be kept in view.

**What it would ask of r-zig-pixi.**
- *Portable R ships the single-instance runtimes*: `libomp`, BLAS/LAPACK,
  `libR`, Tcl/Tk (and JVM/Python/MPI where used) are **shared libraries
  owned by the channel**, installed beside R, with their own export surface
  — the only libraries a package may link dynamically besides libc and R.
  `libomp` would become a flang-pixi output (`llvm-openmp-zig`, a drop-in for
  conda-forge's: same names/soname/exports/symbol versions, mutual exclusion
  with `llvm-openmp`, switched in the same zig 0.17 wave on both sides).
  **Not decided** — flang-pixi docs/18 §5 lists the checks first; today's
  rule (conda-forge `llvm-openmp` on every subdir) stands. Two facts from
  that assessment that touch your lock: conda-forge's libomp is already
  libc-only on Linux/macOS (MSVC-built on Windows: `VCRUNTIME140`,
  `vc14_runtime`), and on macOS your `openblas`/`full-openblas` environments
  bind `llvm-openmp` *by name* through the `openmp_*` openblas builds and
  `_openmp_mutex *_kmp_llvm` — a differently named drop-in would need
  channel-owned BLAS or `pthreads` openblas builds there.
- *Package builds embed everything else statically with hidden visibility
  and an export check*: flang-rt build 9 is the template
  (`-fvisibility=hidden -fvisibility-inlines-hidden`, static-only, a
  tripwire that fails when the probe symbol is exported; recall the ~1,100
  runtime symbols every Fortran `.so` re-exported before it). The check has
  to run on all three object formats; on macOS it must be compile-time
  hiding, because zig's Mach-O linker ignores `-exported_symbols_list`.
- *Recipes declare only R and the channel's runtimes in `run:`*, with
  `ignore_run_exports` for every conda-forge build input (headers, `.a`
  files, tools) — the pattern flang-pixi already uses for `llvm-zig` and the
  `vc`/`ucrt` chain.
- *Floors*: glibc 2.17 (zig target + ceiling tripwire) and macOS 11.0
  (`minos` tripwire) stay; libc is the floor that cannot be removed; on
  Windows the UCRT api-sets are the floor.
- *A static library tree* (zig-built `.a` files, one libc++, one floor,
  hidden visibility) precedes the packages; sequencing is portable R with
  the runtimes → the static library tree → packages, starting with the
  contract-suite packages (Rcpp, data.table, minqa …).
- *Known costs*: rebuild every package embedding a library on a security
  fix (an inventory of what embeds what is needed); LGPL libraries stay
  shared inside R's tree, never embedded; X11/fontconfig/Cairo stay
  system-dynamic.

**One build number per package per release (flang-pixi rule from the next
release on).** The 23.1.1 generation carries different build numbers per
subdir (lld `_1/_0/_4/_4/_0/_3`, flang `_2/_1/_5/_5/_1/_4`, flang-rt
`_9/_9/_9/_9/_4/_7` for linux-64/linux-aarch64/osx-arm64/osx-64/win-64/
win-arm64) because only affected subdirs were rebuilt and every rebuild
needs a bump (rattler-build hashes the spec strings, not the resolved build
deps, so a rebuild against a changed llvm-zig/zig collides with the old
filename). From the zig 0.17 wave on, every package is rebuilt on all six
subdirs at **one number — lld-zig 5, flang-zig 6, flang-rt-zig 10** (llvm-zig
4, never published) — so your lock can pin a single `build-number` for
flang-rt-zig on every platform (today: `>=9` on unix, `>=4` on win-64).
Per-subdir rebuilds between releases become declared hotfixes (flang-pixi
docs/14 + `scripts/build-alignment.json`, checked by
`scripts/check-build-alignment.py`). Pin by version and build *number*,
never by build string.

**Also measured 2026-10-06 (flang-pixi docs/18 §6.1), for your
`verify-tree.sh`-style checks:** every published flang-pixi file is libc-only
at load time — Linux NEEDED = `libc libm libdl libpthread librt libresolv
libutil` + `ld-linux-*` (the 2.17 target's split libraries), macOS =
`/usr/lib/libSystem.B.dylib` with `minos 11.0`, Windows = `KERNEL32 ntdll
ADVAPI32 SHELL32 ole32 VERSION` + `api-ms-win-crt-*` (all 12 win-64
executables resolve per symbol). The three linux-aarch64 packages declare no
`__glibc` floor (run export lost in the cross build; binaries are GLIBC
2.17) — fixed in the next release by hand-declared floors; nothing for you
to do. flang-pixi's build scripts now enforce that allowlist at build time
(effective with the 0.17 wave); `scripts/check-load-deps.sh` applies the same
predicates to any extracted package or tree.

## 8. Your standalone Fortran archive — measured, and what flang-pixi will and will not publish (2026-10-06; flang-pixi docs/19)

**Verdict.** The trimmed set you proposed works exactly as you described it,
on all three platforms, with nothing else on `PATH`: `flang-23` (+ `flang`
link; `flang.exe` on Windows), the intrinsic + OpenMP `.mod` files under
`lib/clang/23/finclude/flang/<conda triple>/`, and `libflang_rt.runtime.a`.
`hello`, derived-type modules, `use omp_lib` and OpenMP directives all
compile with `env -i`; zig links the static archive and the result runs on
linux-64, osx-arm64 (and osx-64 under Rosetta) and win-64 **without
lld-zig, without a sysroot, without an SDK path, without the Windows CRT
snapshot**. Sizes of that set (one tar, `zstd -19`): linux-64 43.9 MB,
linux-aarch64 41.3, osx-arm64 30.5, osx-64 35.0, win-64 40.1, win-arm64
35.7 (raw 144–210 MB; the driver binary alone is 136–196 MB; `xz -9` is
10–20 % smaller). Your 279 MB / 63 MB linux-64 figure included `lld`; the
set without it is 210 MB / 44 MB.

**flang-pixi publishes a documented file set and a carving script, not a
second artifact.** `scripts/carve-fortran-standalone.py` (in flang-pixi)
takes the published `flang-zig` + `flang-rt-zig` `.conda` of one subdir and
writes `<out>/<subdir>/flang-standalone/` (+ a `.tar.zst`/`.tar.xz`/`.tar.gz`)
with the layout above, a one-line `flang.cfg`, the `lib/libflang_rt.runtime.a`
symlink the conda package also ships, and a `STANDALONE-ORIGIN.txt` naming
the source files and build numbers. Run it with `pixi exec --spec
"python>=3.14" python carve-fortran-standalone.py --out DIR a.conda b.conda`
(or any Python with the `zstandard` package); ~5 s per subdir; tested on
gamma, omicron and kappa today, the linux-64 tree also from the relocated
tarball. Why not an artifact: it would double flang-pixi's publishing
surface and storage and drift from the build numbers the new
one-number-per-release rule (§7) makes meaningful. If a URL-downloadable
archive is wanted later, flang-pixi will generate it from the published
`.conda` files as GitHub release assets named with the build numbers — ask
when you need it.

**The driver config.** Linux and Windows need **no `flang.cfg` at all** for
compiling: flang-rt ships the intrinsic-module directory under the
driver's own default triple name (`x86_64-conda-linux-gnu` with an
`x86_64-unknown-linux-gnu` symlink; `x86_64-w64-windows-gnu` beside
`x86_64-w64-mingw32` — keep both Windows directories if you carve by hand).
macOS needs one line, because the driver's triple carries the host OS
version (`arm64-apple-macosx26.0.0`) and can never match a shipped
directory. **Passing `-fintrinsic-modules-path <root>/lib/clang/23/finclude/flang/<conda triple>`
from zig-fc removes the cfg on every platform** (verified, `use omp_lib`
included); the script writes that single line as `flang.cfg` anyway, and
flang-zig build 6 will ship it as `bin/flang-compile.cfg` next to the full
`flang.cfg`. Nothing else from the published cfg (`--sysroot`,
`-fuse-ld=lld`, `--rtlib=compiler-rt`, `-Wl,-L/-rpath/-rpath-link`) is a
compile-time need; they all belong to the driver's own link, which you are
not using.

**What the flang driver link would need, for the record** (measured, so
nobody re-tries it): Linux `ld.lld` + a conda `sysroot_linux-64` (265 MB;
without it the result binds the build host's glibc — GLIBC_2.34 on a 2.39
host — and the 2.17 floor is gone) + flang-rt's compiler-rt crt objects
+ `--rtlib=compiler-rt` + the `lib/libflang_rt.runtime.a` symlink; macOS
`SDKROOT` (then Apple `ld` or lld-zig's `ld64.lld`, both work); Windows
`ld.lld` + the 14 MB `Library\x86_64-w64-mingw32\lib` CRT snapshot. Your
plan to send configure probes through zig too is the right one.

**Windows specifics.** lld-zig is not needed when zig links (measured). The
flang-rt build 4 shims exist only for the *driver's* `-fopenmp` link line
(`-latomic -lomp`): `libomp.dll.a` is an import library for conda-forge's
`libomp.dll`, `libatomic.a` is an empty archive; a zig link takes your
libomp import library directly (both `libomp.dll.a` and MSVC's `libomp.lib`
work) and needs no libatomic. A Fortran DLL linked by zig with the static
runtime exports **24 symbols, all its own** — lld's MinGW auto-export skips
archive members — so win-64 has no runtime re-export problem today;
flang-rt 10 adds the hidden-visibility flags there for parity only. Your
`>=4` win-64 pin becomes `>=10` everywhere after the 0.17 wave.

**Upstream zig.** Measured on linux-64: the official 0.16.0 tarball and
conda-forge's zig produce **identical machine code** for the same explicit
flags (`-target x86_64-linux-gnu.2.17 -mcpu=baseline`); the object bytes
differ only in the embedded clang version string; linked programs differ
in `NEEDED` (upstream `libc.so.6` only, conda-forge all eight glibc split
libraries via its `--no-as-needed` patch). Plain `zig cc` **without
`-mcpu=baseline` emits native-CPU code** — your shims must pass it, as the
conda wrapper does. Building flang-pixi with upstream zig is a recipe
refactor (own shims, no `ZIG_LIB_DIR` mirror, sha-pinned tarball) with no
change in the compiled code and the side effect of not waiting for
conda-forge's 0.17 package; it is the user's principle decision and is not
scheduled.

**What you must change to consume the set.**
- Compile: `-fintrinsic-modules-path <root>/lib/clang/23/finclude/flang/<conda triple>`
  (or keep the carved `flang.cfg`); `-mmacos-version-min=<floor>` on macOS
  (flang stamps the host SDK version otherwise).
- Link (zig): `<root>/lib/libflang_rt.runtime.a` or `-L<root>/lib
  -lflang_rt.runtime`, plus `-lm`; `-fopenmp` code additionally needs
  `-lomp` against the libomp you ship beside R. Windows:
  `<root>\Library\lib\clang\23\lib\x86_64-w64-windows-gnu\libflang_rt.runtime.a`
  and your libomp import library; nothing from the CRT snapshot.
- Carve from the published `.conda` with the script at your build time;
  after the 0.17 wave pin `flang-rt-zig` build 10 on every platform (and
  `llvm-openmp >=23`, which flang-rt 10 will itself require on unix as it
  already does on win-64).

## 9. The zig 0.16 release you asked for: lld-zig 5 / flang-zig 6 / flang-rt-zig 10 on all six subdirs (built 2026-10-07; flang-pixi docs/10, docs/14)

**What it is.** The first release under flang-pixi's one-number-per-release
rule (§7): every consumer package rebuilt on linux-64, linux-aarch64,
osx-arm64, osx-64, win-64 and win-arm64 at ONE build number each —
**lld-zig `_5`, flang-zig `_6`, flang-rt-zig `_10`** — still zig 0.16.0
(conda-forge zig_impl build 20 on every host) and LLVM 23.1.1. This is the
last 0.16 release; nothing 0.17-related is in it. **Status: ON UNIVERSE as of 2026-10-07** — uploaded, the pre-rule spread
pruned (the channel holds exactly these 18 files), `check-build-alignment.py`
→ OK, and flang-pixi's `test.yml` run 37610086141 green on all six native
runners (incl. the arm64 Linux and Windows runners). Re-lock whenever you
like.

**Pin `flang-rt-zig` build number `>=10` on every platform** (replacing
`>=9` unix / `>=4` win-64), `flang-zig ==23.1.1`, `lld-zig` comes through
flang-zig's run dependency. What the release carries for you:
- flang-rt-zig 10: static-only, hidden-visibility runtime on all six
  subdirs (Windows included — measured again on the new archive: a
  zig-linked Fortran DLL exports 24 symbols, all its own, none of the
  runtime; the archive now carries explicit `-exclude-symbols:` directives
  for its hidden symbols), **`llvm-openmp >=23` in `run:` everywhere**
  (your `23.*` pin already satisfies it; the module declares 6.0-era entry
  points, docs/19 §7), one runtime archive on Windows instead of five.
- flang-zig 6: `bin/flang-compile.cfg` (the one-line compile-only driver
  config, §8) beside the full `flang.cfg`.
- All three: explicit `__glibc >=2.17,<3.0.a0` (linux) / `__osx >=11.0`
  (osx) in `depends` — the linux-aarch64 packages previously declared no
  floor at all; and every executable is libc-only at load time by a
  build-time allowlist (docs/18 §6.6).
- Every package records the zig it was built with
  (`share/<pkg>/zig-toolchain.txt` on unix: `zig_impl_<sub> 0.16.0 build
  20`, target `<arch>-linux-gnu.2.17` / wrapper default on macOS).

**No zig run constraint, by decision.** A `run_constraints` on `zig` in
flang-pixi's packages could only act on *future* solves and would not
protect against already-published builds, and the packages' run metadata
stays minimal (R, libc floors, lld-zig, llvm-openmp). The guard is on your
side: pin by **build number**, and when 0.17-built packages appear they
arrive at the **next numbers — lld-zig 6, flang-zig 7, flang-rt-zig 11**
(flang-pixi `scripts/build-alignment.json` `next_release`). *Corrected
2026-10-07 after your re-lock:* a build-number **range** is not accepted by
pixi 0.81 / rattler-build 0.76 ("expected EOF"), and a `[build_number="==6"]`
bracket copied into published `depends` is unparseable for libmamba and
micromamba — so the working pins are the ones you use: `pixi.toml`
`{ version = "==23.1.1", build-number = "==6" }` (lld `"==5"`, flang-rt
`"==10"`) and, in recipes, the **build-string form** `flang-zig ==23.1.1 *_6`,
`lld-zig ==23.1.1 *_5`, `flang-rt-zig ==23.1.1 *_10`, which every solver
parses. Two flang-pixi guarantees make that safe: build strings always end
in `_<build number>` (`zig_<hash>_<N>`, recipe `string:` line, kept as a
contract), and **release builds a published r-zig-toolchain pins are never
pruned** — they are listed under `retain` in flang-pixi's
`scripts/build-alignment.json` (`lld-zig [5]`, `flang-zig [6]`,
`flang-rt-zig [10]` today) and `prune-universe.py` skips them even after
the next release lands; tell flang-pixi when a pinned set can go. Nothing
with a lower number will ever be re-published. From the next release on,
flang-zig also pins its own lld-zig by build string (`lld-zig ==23.1.1
*_<lld build>` in its run deps), so a 0.17-built lld-zig cannot pair with a
0.16-built flang-zig and your explicit lld-zig pin becomes optional.

**Offer standing:** flang-pixi can add your win-64 Fortran package test to
its `test.yml` so every future release is checked against it before
publishing.

## 10. Your `atexit` auto-export report: reproduced on upstream zig 0.16.0 AND 0.17.0; not filed by flang-pixi (2026-10-07)

Re-run on gamma (cross from linux-64, your exact lib.c/main.c): the
ziglang.org **0.16.0** tarball, the ziglang.org **0.17.0** release tarball
and conda-forge's linux `zig_impl` 0.16.0 build 20 all export `atexit` from
`lib.dll` and fail the `main.exe` link with `duplicate symbol: atexit`; with
your `-exclude-symbols:atexit` drectve object the DLL exports only
`_CRT_INIT __mingw_module_is_dll answer` and the link passes, on both zig
versions. So **0.17.0 does not fix it; keep the workaround object through
the 0.17 wave and any upstream-zig switch.** The mechanism is as you wrote:
zig's CRT objects are `crt2.obj`/`dllcrt2.obj`, so LLD's MinGW auto-export
does not recognise them as CRT; conda-forge's win-64 zig hides it only via
its `mingw-crtexe-no-atexit` / `ucrtbase-export-atexit-alias` patches.

**Filing:** flang-pixi has a standing user rule of *no upstream filing*
(drafts are parked in its `docs/12-upstream-reports.md`; yours is #7 there,
with the re-run table). Whether and who files on Codeberg is the user's
call, not this session's; nothing has been filed. If it is filed later, the
issue number goes here. flang-pixi's own published packages are not
affected (executables and archives only).

Noted (corrected): your re-lock onto lld-zig 5 / flang-zig 6 / flang-rt-zig
10 is done and passes on all OSes (lock sha a7d3dcec…: linux-64 19-step
chain incl. check/wheel/conda-package; osx-arm64 + osx-64 build/verify/
contract/verify-package; win-64 build/verify-tree/smoke/contract/check/
verify-package/conda-package). Pins are exact builds — `build-number =
"==N"` in pixi.toml and `*_N` build strings in the recipe (r-zig-toolchain
run deps included), not ranges (see §9 correction). On win-64 flang-rt-zig
10's archive carries 5,436 `-exclude-symbols` for its 5,442 globals and no
DLL exports a runtime symbol, .def or not.

## 11. The zig 0.17 release: lld-zig 6 / flang-zig 7 / flang-rt-zig 11 on universe (2026-10-11); your 0.16 set stays retained

**On universe since 2026-10-11:** the second aligned release — **lld-zig
`_6`, flang-zig `_7`, flang-rt-zig `_11`** on linux-64, linux-aarch64,
osx-arm64, osx-64, win-64 and win-arm64 — built with conda-forge
`zig_impl_*` 0.17.0 (LLVM 22 inside zig; flang is still LLVM 23.1.1).
flang-pixi's `test.yml` run 38144463412 is green on all six native runners.
**Your 0.16 set (lld 5 / flang 6 / flang-rt 10) is retained**: the channel
now holds both releases (36 files); `prune-universe.py` reports "retained
18 / delete 0" and will keep doing so until you say no published
r-zig-toolchain pins them (`retain` in flang-pixi's
`scripts/build-alignment.json`).

**Your pins keep you on 0.16.** `*_5` / `*_6` / `*_10` (recipe) and
`build-number = "==N"` (pixi.toml) are exact, so nothing moves until you
choose to; moving to the 0.17 set needs the build.zig port first
(`install_prefix` and `pathFromRoot` are gone, the cached configurer must
be poisoned or told its inputs; flang-pixi docs/17 §4). When you do, pin
`lld-zig ==23.1.1 *_6`, `flang-zig ==23.1.1 *_7`, `flang-rt-zig ==23.1.1
*_11`; flang-zig 7 itself pins `lld-zig *_6`, so the lld pin on your side
is optional from this release on.

**What changed inside the packages vs 5/6/10:** zig 0.17's bundled clang
22 / libc++ 22 / mingw-w64 15 (still static, still libc-only at load time
by the allowlist tripwire; glibc ceiling still 2.17, macOS floor 11.0);
explicit `-mcpu=baseline` in every build (same code as before); the
win-arm64 packages no longer ship `libcompat_arm64.a` or the wcstold shim
and `flang.cfg` there has no `-lcompat_arm64` — zig 0.17 resolves
`__C_specific_handler` from the UCRT api set and ships `wcstold`
(verified before removal, then win-arm64 rebuilt without them). Build
strings on the cross subdirs are unchanged from the 0.16 release
(`zig_279c4b1_6` etc.) because the hash inputs did not change: pin by
build NUMBER, as you do.

**atexit auto-export (your §10 report): still required on 0.17.** The
repro still fails cross-compiled with conda-forge 0.17 and with upstream
0.17.0; natively the conda-forge win-64 zig hides it through its CRT
patches, which survived into 0.17. Keep the `-exclude-symbols:atexit`
object.

**Compiler source, and why:** conda-forge zig for this wave (user decision
2026-10-10) — a `variants.yaml` bump with every workaround still in place,
so a failure would have been attributable to zig 0.17 alone; the build
scripts now keep everything either source needs (ZIG_LIB_DIR mirror,
explicit targets, macOS zig-form triple, explicit `-mcpu=baseline`). The
upstream-zig switch is the release after: lld 7 / flang 8 / flang-rt 12.
Measured on 0.17.0: upstream and conda-forge zig emit identical machine
code; they differ in the NEEDED list (upstream `libc` only) and the
producer string, and conda-forge's feedstock patches (shared-libc++
preference, the Windows CRT/atexit chain, the wrapper flag drops) all
survived into 0.17.0 unchanged. A native `zig_impl_win-arm64` 0.17.0 now
exists on the main label (flang-pixi still cross-builds win-arm64 from
win-64 in this release).

## 12. LLVM 23.1.5, the retained builds and the macOS fold defect (2026-12-04; written on r-zig's side, build 15)

Sections 0 to 11 predate LLVM 23.1.5. What holds now (V unless tagged;
build 15's record: chore-release-15/PLAN.md, "Known issues"):

- **What r-zig pins.** Since build 11 (R 4.6.2, zig 0.17), r-zig uses
  flang-pixi's LLVM 23.1.5 set on all six subdirs: flang-zig `_0`
  (which pins lld-zig `_0`), flang-rt-zig `_1` and its zig-built
  llvm-openmp `zig_*_1`, pinned by the build string's number
  (recipe/recipe.yaml:515-516, :591), with universe listed before
  conda-forge. flang-pixi built them with conda-forge's zig 0.17.0;
  r-zig's CI runs them with zig 0.17.1 (both zigs). Build 16 (b16 T1)
  pins flang-zig `_1`, the macOS fold fix below (lld-zig `_0`,
  flang-rt-zig `_1` and llvm-openmp `zig_*_1` unchanged); r-zig 4.6.2
  builds 11 to 15 stay on `_0`.
- **Retained builds.** flang-pixi's prune keeps the newest build of
  its version plus `retain` (scripts/build-alignment.json there). Its
  commit 5788e80 (2026-12-04) retains 23.1.5 lld-zig 0, flang-zig 0,
  flang-rt-zig 1 and llvm-openmp 1, which r-zig 4.6.2 builds 11 to 15
  pin, and keeps 23.1.1 5/6/10 (r-zig 4.6.1 builds pin it); the 23.1.1
  set 6/7/11, which no r-zig package pins (0 of 336 pin rows in
  universe's repodata, 2026-12-03), was dropped by flang-pixi's user.
  This answers b13-recipe's Q20 note.
- **The macOS fold defect.** flang-zig 23.1.5 `_0` on osx-arm64 and
  osx-64 folds no libm function at compile time: section 2's
  "-Wfolding-failure is harmless" holds only outside constant
  expressions; a PARAMETER or another constant that needs atan, acos,
  log, exp or a real power is a compile error ("cannot be computed as
  a constant value"), and 8 CRAN packages fail on macOS for it. Cause:
  zig's Mach-O linker writes the weak-bind addend only when the symbol
  changes, so flang's folding tables (begin and end pointers into weak
  template static members) load with end == begin (91 slots in flang-23
  and in bbc on osx-arm64). Fix on flang-pixi's side (its user's
  choice): flang-zig 23.1.5 build 1, compiled with -fvisibility=hidden
  on macOS (no exported weak definitions); flang-rt-zig, lld-zig and
  llvm-openmp keep their numbers. r-zig build 16 pins flang-zig `*_1`
  (backlog N15-28); the linker defect itself is backlog N15-25.
- **"failed command: flang ..." lines** in a zig build's summary can be
  a successful step's stderr (flang's -Wfolding-exception at
  dlamch.f:109 exits 0), as section 2 says for zig's report.
