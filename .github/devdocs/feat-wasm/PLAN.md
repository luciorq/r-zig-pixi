# feat-wasm: R on WebAssembly, and what r-zig could unify

Branch `feat-wasm`, from main `6ce8515`. A review, no code. Started
2026-12-15.

Tags: V verified here (with how), R read in a source (repository, file,
issue), A reported by someone else, I inferred.

## Why

The user asked (2026-12-15): what would it take for this project to
support WebAssembly; two projects already ship R for WebAssembly, webR
and the emscripten-forge distribution (Isabel Paredes, QuantStack; the
user calls it "R-lite"), and both apply several workarounds; can this
project unify them. Earlier prior art, read 2026-09-25, is in
`feat-no-host-paths/PLAN.md` ("Prior art: R on WebAssembly"); this
record supersedes it where they differ.

Sources read on 2026-12-15 (R unless marked): `r-wasm/webr` (main),
`r-wasm/flang-wasm`, `r-wasm/llvm-project` branch `wasm`, `r-wasm/rwasm`,
`emscripten-forge/recipes` branch `emscripten-6x` (`recipes_wasm/r-base`,
`recipes_native/cross-r-base`, `recipes_native/flang_emscripten-wasm`),
`IsabelParedes/r-main`, the Jupyter blog post "R in the Browser:
Announcing Our WebAssembly Distribution" (2025-02-28), Zig 0.17.0 and
0.17.1 sources and issues, and the three repositories of this project.

## The two projects today

| | webR (Posit) | emscripten-forge R (QuantStack) |
|---|---|---|
| R | 4.6.0; 9 patches in `patches/R-4.6.0/`, applied with quilt | 4.6.2 and 4.5.3; 16 patches in `recipes_wasm/r-base/` |
| C and C++ | Emscripten 5.0.7 (`flang-wasm` Dockerfile `EMSCRIPTEN_VERSION`; a Nix flake too) | Emscripten 6.0.8, a conda package (`emscripten_emscripten-wasm32`); its clang reports 24.0.0git (V, W-F6) |
| Fortran | LLVM flang 23.1.4 from the fork `r-wasm/llvm-project` branch `wasm`: 6 commits (wasm32 codegen target, 32-bit `long` and index types, 32-bit `C_PTR`, complex reductions, and Fortran COMMON blocks in the wasm object writer and `wasm-ld`); flang-rt built with `emcmake` | `flang_emscripten-wasm32` 23.1.6, 7 patches originally from Serge Guelton's `feature/flang-wasm` branch, built against conda-forge's LLVM; `libflang-rt` as its own package |
| Build of R | autotools; a native R is built first and runs every build-time R step; `emscripten-lazyload.diff` makes it write lazy-load databases into the wasm library | the same in one recipe: `0009-Use-linux-executables.patch` points `R_EXE` at the native R; native `.so` files of the base packages are swapped in for lazy loading, then restored |
| Errors | `-fwasm-exceptions -sSUPPORT_LONGJMP=wasm` everywhere | the same |
| Loading | R is `MAIN_MODULE`, packages `SIDE_MODULE`, Emscripten's `dlopen` | the same (`emcc -shared`) |
| Packages | rwasm: the host R runs `R CMD INSTALL --build`; a package's `configure` is renamed and run under `emconfigure`; fake `uname`, `pkg-config` (adds `--static`, drops duplicates) and `cargo` first on PATH; `R.version` patched by a profile; per-package Makevars overrides (`inst/Makevars/<pkg>.mk`) and forks (`inst/webr-remotes`). `repo.r-wasm.org/bin/emscripten/contrib/4.6/PACKAGES`: 24,640 binaries | rattler-build recipes run `$R CMD INSTALL $R_ARGS` over `cross-r-base` (conda-forge's native r-base 4.5.3 or 4.6.1 with a Makeconf rewritten for the wasm R); 178 recipe directories, 172 names in the wasm32 index; pure-R packages from conda-forge `noarch` |
| Libraries | about 40 Makefile recipes (`libs/recipes/`), static, `-fPIC` | conda recipes on the same channel |
| Run-time install | `webr::install()`; a package `.tgz` is mounted as a filesystem image | `%mamba install` in JupyterLite (mambajs: rattler in wasm); `install.packages()` stops by design (xeus-r #159; #301 open) |
| Front end | the `webr` npm package: a worker, SharedArrayBuffer or PostMessage channel, a canvas device, `download.file` over XMLHttpRequest | r-main (BSD-3, `Rf_initEmbeddedR`, empack), the xeus-r kernel, Lucent (Shiny) |
| Off | X11, readline, NLS, OpenMP, threads, libcurl in base R, JIT, recommended packages | the same, and the internet module |
| Other ABIs | WASI: none (webr #166: setjmp/longjmp was the blocker) | wasm32 and wasm64 (6x, announced 2026-12-03) |

Their shared workarounds: a native R for R's build steps; a
`sigsuspend` stub; `Sys.which()` returning `""`; `system()` stopped or
hooked; configure answers forced by hand; libtool told that
`emscripten*` is linux; libcurl cut out; duplicate `-lz` and `-lpng16`
removed with sed; `ERROR_ON_UNDEFINED_SYMBOLS=0`. No shared work shows in
either tracker; xeus-r #248 calls emscripten-forge's R "webR's R build",
which the recipes contradict.

What keeps their binaries apart: three Emscripten pins (webR 5.0.7,
Pyodide's `pyemscripten_2026_0` 5.0.3, emscripten-forge 6.0.8), and
Emscripten makes no ABI promise between versions (Pyodide's ABI page);
two flang patch sets; two R patch sets; two package formats.

## Findings

| ID | Finding |
|---|---|
| W-F1 | **Zig cannot be the browser toolchain alone.** Zig 0.17 builds a libc only for `wasm32-wasi-musl` among wasm targets (`std/zig/target.zig`, R); Emscripten's libc is not bundled (ziglang #20090, closed not planned 2025-10-31, R). V: `zig cc -target wasm32-emscripten -c sj.c` fails with "'setjmp.h' file not found" without emsdk's headers. The JS glue, `dlopen`, wasm exception handling and sjlj come from `emcc`. |
| W-F2 | **WASI is not a route for R today.** V with zig 0.17.1 (conda-forge): `zig cc -target wasm32-wasi` on a setjmp file stops at wasi-libc's `#error` ("Setjmp/longjmp support requires Exception handling support ... compile with -mllvm -wasm-enable-sjlj"); with `-mcpu=generic+exception_handling -mllvm -wasm-enable-sjlj` the link fails on an undefined `__c_longjmp`; a C++ `throw` fails to link (`__cxa_allocate_exception`, `__cxa_throw` undefined: Zig builds libc++abi without exceptions for WASI, R `src/libs/libcxx.zig`); a `dlopen` call links, and wasi-libc's `dlopen` is a stub (R `dl.c`). No flang runtime exists for WASI (R). Zig 0.18's milestone lists dropping wasi-libc (`feat-no-host-paths/ZIG_IO.md`). |
| W-F3 | **Zig as the C compiler, emcc as the linker, works.** V: `zig cc -target wasm32-emscripten -isystem <emsdk>/cache/sysroot/include -O2 -fno-sanitize=undefined -mcpu=generic+exception_handling -mllvm -wasm-enable-sjlj -fPIC -c`, linked by `emcc -fwasm-exceptions -sSUPPORT_LONGJMP=wasm`, runs in node 26 ("longjmp 3"); a side module built the same way and `dlopen`ed by an `emcc -sMAIN_MODULE=1` program returns the right value (it also sets and takes a longjmp). Three things had to be given by hand, each a trap for a driver: (1) zig cc's default debug mode adds UBSan calls (`__ubsan_handle_*` undefined at link), so `-O2` or `-fno-sanitize=undefined`; (2) zig cc hides symbols by default on this target, so the side module's function was `.hidden` and the call stopped with "function signature mismatch" until `-fvisibility=default` (rwasm's comment notes Emscripten's `dlopen` ignores `RTLD_LOCAL`); (3) the EH feature and `-mllvm -wasm-enable-sjlj`. Not tried: C++ exceptions across zig-compiled objects with emcc's libc++ (Zig's own libc++ for Emscripten would clash with emcc's, I). Zig 0.17.1's clang is 22.1.8, Emscripten 6.0.8's is 24.0.0git (V): two LLVM versions on one object format. |
| W-F4 | **emcc alone covers C and C++.** V: `emcc -fwasm-exceptions -sSUPPORT_LONGJMP=wasm` setjmp test prints "longjmp 3" in node; `em++ -fwasm-exceptions` C++ throw/catch prints "caught boom". |
| W-F5 | **Our flang has no wasm target.** V: flang-zig 23.1.5 (universe) `--target=wasm32-unknown-emscripten -c` stops: "No available targets are compatible with triple". flang-pixi builds `LLVM_TARGETS_TO_BUILD = X86;AArch64` (R, `packages/llvm-zig/recipe/variants.yaml`); its flang-rt cross block knows the six conda subdirs only (R, `flang-rt-zig/recipe/build.sh`). lld-zig already ships `wasm-ld` (R, FLANG_PIXI_HANDOFF.md). Upstream wasm support in flang is open: llvm#226471 (meta), PRs #226427 and #226470 (R). |
| W-F6 | **emscripten-forge's flang does not run on Ubuntu 24.04 and does not compile an uninitialized Fortran COMMON block.** V: `flang_emscripten-wasm32` 23.1.6 `hb5feae5_0` needs `GLIBC_2.43` (`objdump -T`) and declares no `__glibc` constraint, so pixi installs it on gamma (glibc 2.39) and it fails at start ("version `GLIBC_2.43' not found"). On omega (glibc 2.43) it runs and reports "flang version 23.1.7" (the driver comes from conda-forge's libclang-cpp 23.1.7). A subroutine that uses `common /blk/` with no BLOCK DATA in the same file stops: "common symbols are not yet implemented for Wasm: blk_" (with and without `-fPIC -O2`); a BLOCK DATA unit and R's `stats/src/ppr.f` (its commons are initialized in the same file) compile. webR's fork carries a COMMON-block patch for the object writer and `wasm-ld` (commit `3a3a2ac`, R), so the two Fortran compilers differ here; a CRAN package whose commons are defined in another file than they are used is the case that fails (I; not counted). The same env also showed that `flang_emscripten-wasm32` and flang-zig both own `bin/flang`, `bin/flang-new` and `bin/flang-23`, and emscripten-core and lld-zig both own `bin/wasm-ld`: one env cannot hold both toolchains (V). |
| W-F7 | **What our build already removes.** build.zig builds R from a captured configuration with no autotools run (R: `zigbuild/config/*`, `zigbuild/tools/gen-subst.sh`). emscripten-forge's patches 0001, 0002, 0003, 0008, 0010 and 0012 and webR's `emscripten-configure.diff` change `configure` or Makefiles, which this build does not run (I). Our R patches 0002 (`Sys.which` in R), 0003 (`osVersion` without `uname`; its text notes webR patches the same function), 0004 (tempdir removed in R), 0005 (INSTALL without mv, cp, tar) and 0006 (`install.packages` without make) take out process calls on every platform, where the wasm projects stub them out (R). Patch 0012 (spawnWait) adds a fork path, to be left out for wasm. |
| W-F8 | **What our build lacks for wasm** (R, file:line in the exploration of 2026-12-15): build.zig has no target option and three OSes (`Os = enum { linux, macos, windows }`, `build.zig:82`; `error.UnsupportedOS` at `:528-535`); 18 `switch (os)` sites and about 53 `ctx.os` tests; `bootstrap()` (`:6336-6788`) runs the just-built R about 25 times, which for wasm must be a host R writing into the target library; libRblas is a Zig dispatcher that `dlopen`s the BLAS (`zigbuild/rblas/dispatch.zig`); rzig compiles for x86_64 and aarch64 only (`rzig/target.zig:21-24`) and rejects foreign Rust triples, `wasm32-unknown-unknown` among them, by design (`rust.zig:419`); libs-zig-pixi's target table has six rows (`toolchain/src/target.zig:57-64`); the wheel tagger knows no emscripten tag (`scripts/make-wheel.py`). |
| W-F9 | **Our host R would be exact.** emscripten-forge's packages for its 4.6.2 wasm R are cross-built against conda-forge's native r-base 4.6.1 (R, `cross-r-base` variants); webR builds a native R in its image. r-zig's linux-64 R is the same source, the same patches and the same build.zig as a wasm R built here would be (I). This is spike X2 of `feat-just-works` (cross-building packages from one linux host) on a target where cross is the only way. |
| W-F10 | **R's own `configure` finishes for wasm with no patch to it; three invocation choices replace the configure patches both projects carry** (spike W1.1, V on omega). `emconfigure configure --build=x86_64-pc-linux-gnu --host=wasm32-unknown-linux-gnu` with the minimal options of our linux-64 slim set, `CC=emcc FC=flang` (emscripten-forge's), `-fwasm-exceptions -sSUPPORT_LONGJMP=wasm`, and 19 cache answers for checks a cross configure cannot run or that Emscripten answers wrongly (`r_cv_*` for zlib, bzlib, lzma, pcre2, `size_max`, `log1p`; `ac_cv_have_decl_*=no` for getrusage, getrlimit, sigaltstack, wcsftime, umask, sched_get/setaffinity; `r_cv_search_pthread_kill=no`; three libcurl answers, then undefined in `config.h`). The choices: (1) `--host=wasm32-unknown-linux-gnu`, because libtool's macro has no emscripten case and configure stops with "${}: bad substitution" (configure:24665); the platform strings are rewritten after (emscripten-forge patches 0001 and libtool instead); (2) `--without-lapack`, because the cross-compiling ATLAS branch leaves `-lblas` in LIBS (emscripten-forge patch 0010 fixes the same bug); (3) libcurl answered yes so configure passes, then `HAVE_LIBCURL` undefined (emscripten-forge patches 0002/0003 cut it from configure). The resulting `config.h` differs from `zigbuild/config/linux-x86_64-minimal/config.h` in 23 `HAVE_*` macros undefined for wasm (getrlimit, getrusage, sigaltstack, setitimer, pthread, sched affinity, umask, wcsftime, zstd, `LIBC_STACK_END`, `GLIBC2`, the `WORKING_*` run-time checks a cross configure cannot run, `R_PROFILING`) plus `R_CPU`, `R_PLATFORM`, `R_VENDOR`, `SIZEOF_LONG` 4, `SIZEOF_SIZE_T` 4. A zigbuild config directory (`config.h`, `Rconfig.h` via `tools/GETCONFIG`, a 410-entry `subst.txt` from `config.status`'s S-table) comes out of it the way `gen-subst.sh` makes ours: wasm is one more config set, not a new mechanism. |
| W-F11 | **All of R compiles and links for wasm from our source lists, with one stub** (W1.2, V). A 180-line driver reads `zigbuild/rspec.zig`'s lists and build.zig's group flags (`-std=gnu23 -O2 -fpic -DHAVE_CONFIG_H`, the per-group `-I` and `-fvisibility=hidden`) and compiles 373 C and 43 Fortran files (main, appl, nmath, tre, tzone, xdr, unix, BLAS, LAPACK's ordered f90 modules, the base packages) with emcc and emscripten-forge's flang: 0 failures, 81 s wall on omega at 48 jobs. `R.wasm` (18 MB, `MAIN_MODULE=1`) holds libR, the reference BLAS and LAPACK linked in (T8: no `dlopen` dispatcher); the nine base packages and `modules/lapack.so` are `SIDE_MODULE`s. The only undefined symbol was `sigsuspend` (sys-unix.c's wait for a child, which a wasm R never starts): a three-line link-time C stub, where webR and emscripten-forge patch R (emscripten-forge patch 0004). One more lesson for T-order: `grDevices.so` must also carry `devCairo.c`/`cairoFns.c` (build.zig's cairo group, on every OS), or loading it fails on `cairoVersion`; the dependency lives in build.zig's group list, not in rspec's grDevices list. |
| W-F12 | **The host R's R-level tree is the wasm R's library; bootstrap needs no wasm R run** (W1.3, V). The assembled R_HOME is r-zig-slim 4.6.2 `h81b34b9_17` (linux-64, universe) with its 16 native files removed (libR, libRblas, libRblas-ref, libRlapack, the nine package libs, `cairo.so`, `modules/internet.so`, `modules/lapack.so`) and the wasm build's put in their place, plus `libpcre2-8.so` beside `R.js` (emscripten-forge ships PCRE2 only as a side module). Only the `Built:` field of the 14 base packages' `DESCRIPTION` and `Meta/package.rds` names the platform, rewritten by the host R. The `.rdb`/`.rdx` lazy-load files, `Meta/*.rds`, `share/` and `etc/` are taken as they are. This is the cheapest form of webR's `emscripten-lazyload.diff` and emscripten-forge's patch 0009: neither project could do it, because their host R is not the same build as their wasm R. For us it is (W-F9): same source, same 23 patches, same build file. |
| W-F13 | **It runs** (W1.3, V, node 26.14.0, `-sNODERAWFS=1`). `R version 4.6.2 (2026-10-29) wasm32-unknown-emscripten`; `sessionInfo()` names "Platform: wasm32-unknown-emscripten (32-bit)", "Running under: Emscripten emscripten 6.0.8", LAPACK 3.12.1, the seven default packages attached; `summary(lm(y ~ x))` on `set.seed(1)` data and `solve()` print the expected tables. `extSoftVersion()`: zlib 1.3.2, bzlib 1.0.8, xz 5.4.0, PCRE 10.49, TRE, GNU libiconv 1.19. `capabilities()`: iconv, fifo, sockets, long.double TRUE; libcurl, cairo, ICU, NLS, Rprof FALSE. `system("ls", intern = TRUE)` ends in R's own error "cannot popen 'ls', probable reason 'Function not implemented'" with no R patch (both projects patch `system()`); `Sys.which("ls")` finds `/usr/bin/ls` only because NODERAWFS shows node's file system (in a browser it is ""). |
| W-F14 | **Startup is 7 s in node, 1.5 s with V8's baseline compiler only** (V, three runs each). Native r-zig: 0.14 s. The wasm module itself compiles in 65 ms (`WebAssembly.compile`, 11,255 exports), and the main thread spends 1.5 s (cpu profile; 554 ms in NODERAWFS's `readlinkSync`). The rest is V8 optimizing R's large functions: `--liftoff-only` gives 1.47 s, `--no-liftoff` 9.3 s, `--no-wasm-tier-up` and lazy compilation change nothing. A browser caches compiled code across loads; a `node Rscript.js` test front end should pass `--liftoff-only` or V8's code cache. Not compared with webR's start time. |
| W-F15 | **21 of 22 CRAN packages cross-build and work in the wasm R; the one failure is W-F6's COMMON block** (W1.4, V). The 20 asked for (R6, magrittr, glue, cli, rlang, jsonlite, digest, fansi, utf8, vctrs, lifecycle, pillar, tibble, data.table, Rcpp, stringi, Matrix, mvtnorm, quadprog, zoo) plus their two missing dependencies (pkgconfig, lattice), sources from CRAN on 2026-12-15. The path: the host R (r-zig-slim plus r-zig-compilers) installs the 22 natively first (386 s; the host R loads them while it installs each package's dependents), then a copy of the host R whose `etc/Makeconf` has 45 values rewritten (`emcc`/`em++`, emscripten-forge's flang, `-sSIDE_MODULE=1`, the wasm prefix, empty `LIBR`/`BLAS_LIBS`/`LAPACK_LIBS`/`FLIBS`/OpenMP; `xconf.py`) runs `R CMD INSTALL --no-test-load` one package at a time (196 s, `R_ZIG_PKG_BUILDER=make`: rzig compiles for x86_64 and aarch64 only, W-F8). All 17 package libraries are wasm (magic `0061736d`); stringi with its bundled ICU is 5 MB, Matrix 1.8 MB. Each package loads in the wasm R in its own process and gives the native answer: digest's sha256 of "a" equals native r-zig's, stringi upper-cases "straße" to "STRASSE", Matrix's sparse solve returns 1 2 3, data.table groups, quadprog solves. mvtnorm stops in `tvpack.f`: "common symbols are not yet implemented for Wasm: tvtmbk_" (webR's COMMON patch covers it; W-P3's known failure). This is the same job as emscripten-forge's `cross-r-base`, done with our own host R and no per-package recipe; an rzig wasm mode would own the 45 values instead of a rewritten file. |
| W-F16 | **Cross-compiled packages must see the target R's `Rconfig.h`, not the host's** (W1.4, V; the first lesson of T-order for cross builds). The first wasm pass compiled with the host R's include directory: its `Rconfig.h` says `SIZEOF_SIZE_T 8` and `HAVE_ENUM_BASE_TYPE 1`, the wasm one `4` and undefined (the only two lines that differ). With 8, `Rinternals.h` turns on `LONG_VECTOR_SUPPORT` and a 64-bit `R_XLEN_T_MAX` on a 32-bit target: fansi's `.onLoad` stopped ("Invalid custom limit", its `R_XLEN_T` limit overflowed) and Matrix aborted node with "memory access out of bounds" in `sparseMatrix()`. Nineteen other packages worked by luck. With the wasm `Rconfig.h` in place all 21 pass. For the native cross builds of the just-works plan (X2: one linux host builds for the other platforms) the same rule holds: `R_INCLUDE_DIR` belongs to the target, and every 64-bit target happens to share these two lines, which hides the bug. |
| W-F17 | **W-F6's COMMON blocks can be handled without rebuilding any compiler** (W1.6, V, asked by the user 2026-12-15). Cause: flang lowers a COMMON block that no BLOCK DATA initializes to an LLVM `common` global (`@blk_ = common local_unnamed_addr global [32 x i8] zeroinitializer`), the old C tentative-definition linkage whose copies the linker merges at the largest size. LLVM's wasm object format has no common symbols, so the writer stops. webR changes LLVM itself (object writer and `wasm-ld`, `3a3a2ac`), which needs its own `wasm-ld` at every link instead of Emscripten's, against W-P2. Tried: a 30-line wrapper `wflang` compiles each Fortran file to LLVM IR (`-S -emit-llvm`), rewrites `common` linkage to `weak`, and compiles the IR with the same flang. The block becomes a weak zero-filled definition (`W blk_`), data set in one file is read in another (C caller: 4.5), and mvtnorm builds with it and gives native r-zig's numbers (`pmvnorm` with TVPACK 0.822204 and 0.650178, `qmvnorm` 1.6322, `rmvnorm` means): 22 of 22 packages. The catch, measured with `wasm-ld -Map`: for weak symbols the linker keeps the **first** definition, not the largest (`/blk/` declared as 4 doubles in a.f and 8 in c.f: 0x20 bytes when a.o comes first, 0x40 when c.o does), so a file that declares the block larger writes past it. Different sizes are non-standard for a named block and legal for blank COMMON (`_BLNK__`); mvtnorm's two blocks are each defined once. A link step that reads `llvm-nm -S` over the objects and puts first a small object with a weak definition of each block at its largest size gives the linker's choice the `common` meaning. Both pieces belong to an rzig wasm mode, not to R or flang. |
| W-F18 | **The flang side of W-F17 is a 15-line change in flang's lowering, and it needs a flang that targets wasm, which flang-pixi does not build yet** (R, 2026-12-15, LLVM `release/23.x` at `8bd1f7f0e771` and tag `llvmorg-23.1.5`). Uninitialized COMMON blocks get `common` linkage in `declareCommonBlock` (`flang/lib/Lower/ConvertVariable.cpp:1675`), and so do uninitialized BIND(C) module variables (`:655`); `CodeGen.cpp:3723` maps the name to `LLVM::Linkage::Common`. `flang-wasm-common-weak.patch` beside this record adds `commonOrWeakLinkage()`, which returns `builder.createWeakLinkage()` when `fir::getTargetTriple(module).isWasm()` and `createCommonLinkage()` otherwise. It applies to both refs (`git apply --check`); it has not been compiled. Native targets are untouched. The link step of W-F17 (largest copy first) stays outside the compiler. A flang to carry it: flang-pixi builds `LLVM_TARGETS_TO_BUILD = X86;AArch64` (W-F5). emscripten-forge's flang (`recipes_native/flang_emscripten-wasm`, branch `emscripten-6x`) is flang 23.1.6 with 7 patches from Serge Guelton's `feature/flang-wasm` branch and Isabel Paredes: 0001 wasm CodeGen ABI, 0002 32-bit index width, 0003 "Specialize flang to target wasm32 and wasm64", 0004 `__wasm*` macros, and 0005-0007 for flang-rt (`iso_c_binding`, signature mismatches, no pthread). Patch 0003 replaces `sizeof(std::size_t)` and the other host C sizes in `RTBuilder.h`, `DescriptorModel.h` and `DataLayout.h` with compile-time `FLANG_TARGET_SIZEOF_*` (cmake option `FLANG_WASM64`): that binary emits wasm32 sizes for every target, so it is a separate wasm-only compiler (`LLVM_TARGETS_TO_BUILD=WebAssembly`, default triple `wasm32-unknown-emscripten`), not something to fold into a native flang. The upstream series (llvm#226471: PR #226424 index width, #226427 CodeGen ABI, #226470 macros, all open) makes the same changes target-aware at run time; its "runtime ABI and descriptor construction" step is still pending, and it does not mention COMMON blocks. |
| W-F19 | **R's regression tests: every wasm-only failure is a missing ability, none is a wrong result, once W-F20 and W-F21 are in** (W1.5a, V, node, 2026-12-15). All 67 `tests/*.R` of R 4.6.2 but `reg-large` (it allocates long vectors on purpose: native r-zig reached 24 GB before it was stopped, and wasm32 addresses 4 GB) run under the wasm R and under native r-zig 4.6.2 with one harness (`R --vanilla -f`, `LC_ALL=C.UTF-8`, every data file linked, each process under a 6 GB `systemd-run` cap). Exit 0: native 63, wasm 54. The 9 wasm-only failures: 4 need a process (`system()`/`popen`: `iconv`, `reg-packages`, `reg-tests-1a`, `reg-tests-1c`), 5 need the network (`internet`, `internet2`, `libcurl`, `sockets`, `misc-devel`: no internet module, W-F11). The 4 that fail on both come from the harness (`eval-etc-2` wants Matrix in R's library, `gct-foot` is a fragment, `reg-win` is Windows-only, `test-system` wants its compiled helper). Of the 30 tests with a `.Rout.save`, the wasm output differs only in `reg-tests-2` (1 line: a byte-order mark read correctly in UTF-8 where `make check`'s C locale mangles it); native differs more (`datasets`, `eval-etc`, `reg-tests-2`: ICU collation under the same locale). Time summed over the tests: native 121 s, wasm 369 s (`--liftoff-only`). Before the fixes two more failed: `reg-tests-1d` (W-F20) and `reg-tests-1e` (W-F21). |
| W-F20 | **A float-to-integer cast that is undefined on every 32-bit R gives a wrong answer on wasm; `-fno-strict-float-cast-overflow` fixes it** (W1.5a, V). `iM2 <- .Machine$integer.max - 1L; iM2:(iM2 + 2)` gave `int [1:2]` in the wasm R, native gives `num [1:3]`. `seq_colon()` (`src/main/seq.c:104`) tests `n2 == (R_xlen_t) n2`; without long vectors `R_xlen_t` is a 32-bit int and 2^31 overflows it, undefined in C. A 5-line probe (`x == (int) x` at 2^31): emcc says equal at `-O0` and `-O2`, not equal with `-fno-strict-float-cast-overflow`; zig cc for 32-bit x86 says not equal (its conversion gives INT_MIN). R built with that flag passes `reg-tests-1d`. The flag defines the cast as saturating, so it changes no defined result; it belongs in the wasm target's C flags for R and for packages (the rzig wasm mode), and the R line is a candidate for the "what could be proposed" list (W-P4). |
| W-F21 | **R never checks its C stack on wasm until the front end tells it the bounds** (W1.5a, V). `format("é", width = 2^31 - 3)` stops native R with "C stack usage 2147516195 is too close to the limit"; the wasm R ran past its stack ("memory access out of bounds"). R takes the bounds from `getrlimit()` and `__libc_stack_end` (`src/unix/system.c`), and with neither (W-F10's `config.h`) `R_CStackLimit` stays -1, which turns the check off. A 20-line `wasm-main.c` in place of `src/main/Rmain.c` sets `R_CStackStart` and `R_CStackLimit` from `emscripten_stack_get_base()`/`get_end()` after `Rf_initialize_R()`: `Cstack_info()` then reports size 4980736, direction 1, and the call stops with R's message ("C stack usage 2147483647 is too close to the limit"); `reg-tests-1e` passes. No R patch: the front end is the target's (T-table: where a target's libc gives no stack bounds, the front end does). |
| W-F22 | **The same R runs in a browser** (W1.5b, V, headless Firefox 162.0 from conda-forge, Selenium 4.55). The objects of W1.2 linked with `-sENVIRONMENT=web` and R_HOME plus the 22 packages preloaded into Emscripten's memory file system (`R.data` 99 MB without docs and help, `R.wasm` 18 MB, `R.js` 0.8 MB, `libpcre2-8.so` beside it), served by `python3 -m http.server` on localhost. Page load to R's first line: about 1.0 s, R's own run 0.36 s; `sessionInfo()`, `lm()`, `solve()` as in node; all 22 packages load (5.6 s for the loop), stringi "STRASSE", Matrix's solve 1 2 3, mvtnorm 0.822204, digest's sha256 as native. In the browser `Sys.which("ls")` is `""` and `system()` ends in R's "Function not implemented", both without a patch; `url("https://...")` says libcurl is not supported (no download hook yet, webR's `xhr.c` is the reference). Firefox needed gtk3, alsa-lib, libxkbcommon and xorg-libxt from conda-forge, `LD_LIBRARY_PATH` to the env's lib, and `MOZ_DISABLE_CONTENT_SANDBOX=1` (no user namespaces for the sandbox on omega). |
| W-F23 | **emscripten-forge's compiled R packages load in our wasm R, and ours next to theirs** (W1.5c, V). Their 6x channel for `emscripten-wasm32` (r-base 4.6.2 `hb510e52_0`; glue, digest, cli, jsonlite, rlang, data.table, stringi, Matrix, vctrs, mvtnorm, xml2, lattice, lifecycle; `Built: R 4.6.1; x86_64-conda-linux-gnu`, cross-built on their native R) installs on omega with pixi. In our R, 8 of 11 loaded at once; glue, mvtnorm and Matrix stopped because their side modules list `libR.so`, `libRblas.so` or `libRlapack.so` as needed: their R ships those as separate side modules, ours links them into `R.wasm` (T8). Three empty 64-byte side modules with those names beside `R.js` let all 11 load and give the expected answers (glue "a2", Matrix's solve 1 2 3, mvtnorm 0.822204, xml2 "hi"). One session can mix the two: our tibble, pillar, fansi and utf8 on top of their vctrs, rlang, cli, glue and lifecycle. So W-P2's ABI choice works in practice: same Emscripten 6.0.8, same exception and longjmp flags, same R version. The reverse (our packages in their R) was not run. |
| W-F24 | **flang-pixi's `flang-zig-wasm32`/`-wasm64` 23.1.5 (`zig_89e26e6_0`, branch `feat/flang-wasm` `3b518df`, patches ef-0001..0004, the COMMON patch as 0005 and 0006, which takes the target from a `<triple>-flang` program name as clang's driver does; sha256 `6aa86902…` and `bf3e363d…`; built on omega, not published) pass every test emscripten-forge's flang passed, with no difference** (V, 2026-12-15, `w1/fz/ftest.sh`). `--version` names `wasm32-unknown-emscripten` and `wasm64-unknown-emscripten`; the COMMON and wasm64 compiles ran without `--target` (0006's name rule), R's build passed `--target` explicitly (the override). COMMON without BLOCK DATA compiles with no wrapper (the 0005 patch): `W blk_` at 0x20 and 0x40, the two-file program prints 4.5, and wasm64's IR has `@blk_ = weak` with triple `wasm64-unknown-emscripten`. R's 43 Fortran sources compile with `wasm32-unknown-emscripten-flang` (373 C with emcc, 0 failures), and that R gives the same output as the emscripten-forge-flang build in `lapack`, `reg-BLAS`, `lm-tests`, `d-p-q-r-tests`, `p-r-random-tests` and `arith-true` (0 differing lines) and `reg-tests-1d` (14 lines, all `proc.time()` timings). mvtnorm 1.5-0 builds with no wrapper and gives native r-zig's `pmvnorm` (0.6501779, 0.822204) and `qmvnorm` (1.6322). A harness trap on the way: the first run put the second pixi env's `bin/` (its own emscripten-core 6.0.8) first on PATH without activating it; that emcc linked an `R.wasm` with 10,022 exports instead of 11,252 (R's C symbols such as `R_NilValue` missing, so every side module failed to load) from objects with the same symbols. Run emcc only from an activated environment (cause not read further). |
| W-F25 | **The published packages pass the same tests** (V, 2026-12-17). flang-pixi published `flang-zig-wasm32` and `flang-zig-wasm64` 23.1.5 `zig_89e26e6_0` on universe, linux-64 only, depending on `__glibc >=2.17,<3.0.a0`. They come from flang-pixi commit `0a35a50`, CI run 49848253776 (the same release as lld-zig 3, flang-zig 5, flang-rt-zig 5 and llvm-openmp 5 on all six platforms); flang-pixi reports the linux-64 packages byte-identical to an independent build on another host. Same build string as W-F24's omega build from `3b518df`, so different bytes (sha256 `57e49e87…` and `61ced483…` against `6aa86902…` and `bf3e363d…`). `ftest.sh` against `https://prefix.dev/universe` gives W-F24's results line for line: COMMON `W blk_` 0x20/0x40 and 4.5, wasm64 `@blk_ = weak`, R's 43 Fortran sources with 0 failures, the six R tests identical to the emscripten-forge-flang build and `reg-tests-1d` differing only in timings, mvtnorm 0.6501779, 0.822204 and 1.6322 as native. Rechecked on 2026-12-17 after the user's rule that universe is the reference when it is newer than a peer session's report: every universe subdir lists only these two wasm files, linux-64, the ones tested here. Stage 11 can take its Fortran compiler from universe instead of emscripten-forge (libflang-rt and Emscripten still from emscripten-forge, flang-pixi 29a). |

## Where unification is real (I)

1. **One process-free R patch set, aimed at R itself.** Ours (0002 to
   0006) plus a small `__EMSCRIPTEN__` set (a `sigsuspend` stub, a
   `system()` hook, a download hook) covers what both projects patch,
   apart from their configure patches (W-F7). A patch that removes a
   process call works natively too, which is what makes it a candidate
   for R; a stub is not.
2. **One ABI: emscripten-forge's.** The same machinery as ours (pixi,
   rattler-build, prefix.dev, conda subdirs), wasm32 and wasm64, R
   4.6.2, flang 23. Matching its Emscripten pin lets its packages and
   conda-forge's `noarch` R packages install next to our R, and ours
   next to theirs. webR's binaries stay on webR's pin; the channel step
   (`compat/channel.py`, one `.conda` with conda's index and R's
   `PACKAGES` beside it) can write both install paths from one artifact.
3. **One package build path.** An rzig `wasm32-emscripten` mode answers
   the target to `configure`, gives emcc's flags, `SIDE_MODULE` links and
   static pkg-config, and replaces rwasm's fake programs and the
   per-recipe `cross-r-base`; the pipeline that builds native binaries
   (stress, `--build`, channel) builds wasm binaries, and the
   compatibility table gains a wasm column that names each failure's
   cause. W-F3's three traps are exactly what such a driver must own.
4. **One Fortran.** Two downstream flang-wasm patch sets exist and
   differ on COMMON blocks (W-F6); flang-pixi, whose flang already runs on
   glibc 2.17, could carry one and follow llvm#226471.

## What is missing, by layer (sizes: S days, M one to two weeks, L more)

| Layer | Needed | Size | Owner |
|---|---|---|---|
| C and C++ | Emscripten as emscripten-forge's conda package; compile with emcc, or zig cc with W-F3's flags, and link with emcc | S | main |
| Fortran | a flang with the WebAssembly target and a wasm patch set, flang-rt built with emcc, and the COMMON-block patch (W-F6); in a separate env from flang-zig until the file clash is solved | S to adopt (on glibc 2.43 hosts only), L to own | flang-pixi |
| Libraries | an `emscripten-wasm32` row in libs' target table, cross files, per-recipe fixes; R itself needs zlib, bzip2, xz, pcre2, and libpng, freetype and the cairo stack for graphics | M | libs-zig-pixi |
| R | a fourth OS in build.zig; a hand-written config set (as Windows has); `bootstrap()` on a host R writing into the target library; base packages as side modules or linked in; the reference BLAS linked in place of the dispatcher; patch 0012 off; new patches: `sigsuspend`, `system()` policy, download hook | M to L | main |
| Front end | none of ours: a `MAIN_MODULE` R and `libR` that webR's worker, r-main and xeus-r can load; `node Rscript.js` for tests | S | main |
| Packages | rzig's wasm mode; a wasm column in the compatibility table | M | main, this lane |
| Distribution | the `emscripten-wasm32` subdir on universe; optionally a CRAN-like `bin/emscripten/contrib/4.6` | S, last | lane |

Said plainly: on the browser target the project goal "one toolchain,
Zig" does not hold; Emscripten stays the linker and the C library. What
Zig and this project bring is the build of R without autotools, the
process-free patches, the host R, rzig, the static libraries and the
reproducible channel. The README would list wasm as a seventh platform
with its exceptions (no processes, no compiling in the browser, no
threads).

## What the most restrictive target teaches (the user's question, 2026-12-15)

The user asked to use WebAssembly as the baseline: it is the most
restrictive target in sight, so what it needs shows where the project
names targets where it should name abilities, and what could change now
without breaking the six platforms.

**The principle.** Describe a target by what it can do, not by its name.
Today a branch asks "is this Windows?" where it means "does this target
have processes?", "can the build host run this target's R?", "which
program links?". Wasm answers "no" or "something else" to all of them,
so each such question shows up as a place to change. The six platforms
keep their answers, so their builds do not move.

What a target needs to declare (wasm's answer in brackets):

| Ability | linux | macOS | Windows | wasm32-emscripten |
|---|---|---|---|---|
| processes (spawn, a shell for scripts) | yes | yes | yes, no `/bin/sh` | no |
| the build host can run this target's R | yes, natively | yes (osx-64 under Rosetta) | yes (win-arm64 runs x64 under emulation) | no: a host R, or node for tests |
| dynamic loading | `dlopen` | `dlopen` | `LoadLibrary` | Emscripten's `dlopen`, symbols must be visible (W-F3) |
| threads, OpenMP | yes | yes | yes | no |
| C library from | zig (glibc stubs, 2.17 floor) | the macOS SDK | zig (MinGW-w64) | emsdk's sysroot |
| link driver | zig | zig + SDK paths | zig | `emcc` |
| shared library form | `.so` | `.dylib` | `.dll` + import lib | `.so` side module |
| R_HOME in a prefix | `lib/R` | `lib/R` | `Library/lib/R` | `lib/R` |
| downloads | libcurl | libcurl | libcurl | the host's fetch |
| Fortran | flang-zig | flang-zig | flang-zig | a patched flang (W-F5, W-F6) |
| configuration source | captured configure run | captured | R's fixed headers, edited | hand-written |

### Where the code names targets, and the change that names abilities

Each row: the assumption, where it lives (read 2026-12-15 at `6ce8515`),
the change, and whether the six platforms stay as they are.

| ID | Assumption | Where | Change | Six platforms |
|---|---|---|---|---|
| T1 | A target is one of three OS names | build.zig `Os = enum { linux, macos, windows }` (`:82`), `error.UnsupportedOS` (`:528-535`), `UnsupportedArch` (`:601-608`); `platform`, `dylib_ext`, `config_dir`, `rhome` as switches (`:610-660`); 17 `switch (os)` lines and 41 `os ==`/`!=` tests in build.zig (grep) | One target record (a struct per row of a table): zig query, conda subdir, config directory, library suffix, R_HOME layout, and the abilities above. The switches read fields. A new target is a new row plus whatever its answers make new | unchanged: the six rows give today's values. Checked by building before and after the change at one path and comparing the installed tree: b17-repro measured two builds at one path as identical for the whole slim tree (2,020 of 2,020 files on linux-64, 2,000 on osx-arm64, 1,955 on win-64), so any changed byte is the refactor's |
| T2 | The build host runs the R it builds | `bootstrap()` (`build.zig:6336-6788`) runs the new `bin/R` about 25 times; its last step runs Rscript | A `-Dhost-r=<path>` option: the R that runs the build-time R code, default the R just built. Lazy-load files go to the target library (webR's `emscripten-lazyload.diff` is the reference) | unchanged by default. A native build with `-Dhost-r` set to the same version's published R must give the same bytes: that is the test, and the same option is spike X2 (linux-aarch64 or win-arm64 R built on an x86_64 host) |
| T3 | rzig's target is the OS and CPU rzig was built for | `rzig/target.zig:21-24` (`@compileError("rzig compiles for x86_64 and aarch64 only")`), `target.zig` `zig()` switch; `Ctx.Os.host` from `builtin.os.tag`; 84 `os.tag` uses in 19 rzig files | Split the host (where rzig runs: paths, spawning, file system) from the target (flags, suffixes, link rules), and read the target from the same table as T1, given at rzig's build. Each of the 84 uses is classed host or target | unchanged: on the six, host and target are the same row. Classing the 84 uses is the work; no rzig behavior changes until a row differs |
| T4 | zig is the link driver | rzig's link path; zig-toolchain-core's link rules (`link_rules.zig` derives the OS from the triple, `osOf`) | The link driver as a target field (`zig` or `emcc`); the shared core already reads its target from a triple string, the natural place for that field and for the table of T1 (the three repositories then share one target list) | unchanged: `zig` on the six |
| T5 | zig cc's defaults are the right defaults | W-F3: on wasm zig cc hides symbols by default and adds UBSan in debug mode | rzig names every such choice on every target: it already passes `-fno-sanitize=undefined` (`compiler.zig:265`); add the symbol visibility R packages expect, stated, not left to zig's per-target default | to check: `-fvisibility=default` is what the six get today without the flag (I); bindcheck (`bindcheck.zig:979`) already knows the hidden case. Same bytes before and after proves it |
| T6 | R may start processes | R patch 0012 adds a fork path (spawnWait); `system()`, `system2()`, `Sys.which()` | One switch in our R, a `HAVE_PROCESSES`-style define from the target record: 0012 off, `system()` stops with one clear message, `Sys.which()` returns `""`. Patches 0002 to 0006 already remove process calls on every platform: keep writing patches that way (in R, not stubs) | unchanged: the define is on for the six |
| T7 | Binary installs on linux go through `R CMD INSTALL` | R itself installs binaries in-process on macOS (`.install.macbinary`) and Windows (`unpackPkgZip`); linux and the `.conda` files of the channel step need a tar program (`R_INSTALL_TAR`, F22; F80 (6) for Windows) | One in-process binary install for every target (R code over `utils::untar` and a `.conda` reader), which wasm needs because it has no processes, and which removes the tar program F80 (6) waits for | new path beside the old; the old stays until the new one passes the channel tests of F79 to F81 |
| T8 | BLAS is loaded at run time | libRblas's dispatcher `dlopen`s `R_ZIG_BLAS` or the reference BLAS (`zigbuild/rblas/dispatch.zig:466-495`) | A build option that links the reference BLAS in directly; the dispatcher stays the default where `dlopen` exists | unchanged by default; the option also serves fully static builds (spike X3, musl) |
| T9 | A configuration comes from configure or from R's Windows headers | `gen-subst.sh:35-39` refuses any OS but linux and macOS; Windows is hand-made (`zigbuild/config/win-*/PROVENANCE`) | Write down the contract a config directory meets (its files, the keys build.zig reads, the variant flips `checkVariantConfig` checks), so a hand-written set for a new target is checked the same way as a captured one | unchanged: the check already runs on the six |
| T10 | The variant table knows three flavors | slim, minimal, full (`zigbuild/config/*`, `-Dvariant`) | Abilities limit a variant: a target without threads drops OpenMP, one without libcurl drops the internet module, whatever the variant asks. minimal (no cairo, ICU, OpenMP, libdeflate) is already closest to wasm | unchanged: every ability is present on the six |
| T11 | A platform list is written out in many places | pixi.toml `platforms` (several environments), recipe subdirs, `scripts/make-wheel.py` tags (`:65-87`, `:272-336`), `compat/channel.py` `ARCH` and `PREFIX`, libs `toolchain/src/target.zig:57-64`, flang-rt's cross block (`flang-rt-zig/recipe/build.sh:221-247`), CI matrices | One generated or checked list: each place reads the target table or a check fails when one place has a row the others lack | unchanged; the check finds today's deliberate differences (win-arm64's missing r-zig-tcltk until build 15, pixi.toml `:595` with five platforms) and records each as an exception |
| T12 | Tests run the target's R on the runner | stress, recipe tests, `rscript-test.sh` | A runner prefix per target (none; Rosetta and x64 emulation already happen without one; `node` for wasm) used by every script that starts R | unchanged: the prefix is empty on the six |
| T13 | Two toolchains never share an environment | W-F6: flang-zig and `flang_emscripten-wasm32` both own `bin/flang`; lld-zig and emscripten-core both own `bin/wasm-ld` | Target-prefixed tool names in our packages (flang-zig already ships `x86_64-conda-linux-gnu-flang.cfg`), plain names only as aliases, so a cross environment can hold the host's and the target's tools | unchanged for users of the plain names; flang-pixi's decision |
| T14 | Our tools run where they are installed | W-F6: emscripten-forge's flang needs glibc 2.43 and declares nothing, so it installs and then fails | A check in each recipe that every executable's highest GLIBC symbol is at most the declared floor, and a `__glibc` run constraint that says it (our floor is 2.17; `make-wheel.py` already reads the highest GLIBC symbol for the wheel tag) | unchanged if every package already meets 2.17; the check makes it a test |

### Order (I)

1. **Now, no behavior change, each proved by same bytes:** T1 (the target
   record in build.zig), T3's classing of host and target uses, T5
   (stated visibility), T9 (the config contract), T11 (one checked
   list), T14 (the glibc check). These are refactors and checks; the
   test for each is that the six platforms build the same tree.
2. **New options with the old default:** T2 (`-Dhost-r`), T6 (the
   processes define), T8 (static reference BLAS), T10 (abilities limit
   a variant), T12 (runner prefix). Each also serves a native goal:
   X2's cross builds, musl (X3), a static R.
3. **New paths beside old ones:** T7 (in-process binary install), T4
   (the link driver field), T13 (prefixed tool names).
4. **Wasm itself** (W-P1) then needs only its row, its config set, its
   patches and its toolchain.

What stays per-OS on purpose: Windows' front ends (Rterm, `Rgraphapp`,
`R_ARCH` `/x64`), macOS's SDK lookup, Windows' `Library/` prefix and
MinGW import libraries. They are facts of those systems; the record
holds them as fields of their rows, not as branches spread through the
build.

## Decisions

Put to the user on 2026-12-15, recommended option first, marked ★. The
user chose every recommended option the same day ("All recommended."),
so W-P1 to W-P6 are decided as (a). W-P7 to W-P12 were put after spike W1 and decided the same day.

| ID | Question | Options | Decided |
|---|---|---|---|
| W-P1 | Scope | (a) ★ a spike first (W1, omega, about a week): R 4.6.2 with our patches built by build.zig for `emscripten-wasm32` with emscripten-forge's Emscripten and flang and our linux-64 R as host; success is `node Rscript.js -e 'sessionInfo(); summary(lm(...))'`, then 20 packages through an rzig wasm mode; numbers and a new menu after; (b) this record only, revisit after wave 19; (c) a full lane now, wasm as a seventh platform | (a), user, 2026-12-15 |
| W-P2 | ABI to match | (a) ★ emscripten-forge's (Emscripten 6.0.8, conda, wasm32 and wasm64); (b) webR's (5.0.7, its 24,640 binaries); (c) Pyodide's (5.0.3, R inside Python in the browser) | (a), user, 2026-12-15 |
| W-P3 | Fortran | (a) ★ emscripten-forge's `flang_emscripten-wasm32` for the spike, on omega (glibc 2.43), packages with cross-file COMMON blocks counted as known failures; flang-pixi decides later whether to own a wasm flang; (b) flang-pixi builds the WebAssembly target now, with webR's COMMON patch (its session's work) | (a), user, 2026-12-15 |
| W-P4 | Upstream (P57 of feat-just-works says none now) | (a) ★ none; this record keeps the list of what could be proposed (W-F6's missing `__glibc` constraint, the process-free patches, the shared ABI); (b) the user opens a conversation with webR and emscripten-forge | (a), user, 2026-12-15 |
| W-P5 | The target-neutral changes (T1 to T14) | (a) ★ step 1 of the order (T1, T3's classing, T5, T9, T11, T14) goes to the main session as a design item for the next wave, each change proved by an unchanged slim tree on the six platforms; steps 2 and 3 follow as their native uses come up (X2, X3, F80 (6)); (b) only with the wasm spike, if W-P1 is (a) or (c); (c) record only | (a), user, 2026-12-15 |
| W-P6 | Zig's next release | (a) ★ read the 0.18.0 milestone (75630) the way `ZIG_URGENT_MILESTONE.md` reads the Urgent one, since it gates the move to 0.18; (b) leave it until that wave | (a), user, 2026-12-15 |
| W-P7 | After spike W1 (W-F10 to W-F16) | (a) ★ W1.5 in scratch first: R's regression tests under the wasm R, the R and the 21 packages loaded in a browser page, and our packages loaded next to emscripten-forge's binaries (same Emscripten pin); then W2; (b) W2 now: a wasm target in build.zig (4th target as ability rows, the W1 config directory, bootstrap from the host tree) and an rzig wasm mode, on a branch of its own, stacked as a draft PR; it touches main's build files, so it waits for or joins T-order step 1 (W-P5); (c) stop here: the record stands, wasm waits until T-order step 1 lands | (a), user, 2026-12-15 |
| W-P8 | Where W-F17's COMMON fix lives | (a) ★ in the rzig wasm mode: Fortran compiles through IR with `common` rewritten to `weak`, and the link puts first an object with each block at its largest size; emscripten-forge's flang used as it is; (b) a flang change (weak linkage for COMMON on wasm targets, at lowering; location in flang not yet read) in whoever builds the wasm flang (flang-pixi or emscripten-forge), with the same link step; (c) webR's LLVM patch (common symbols in the wasm object format and `wasm-ld`): the `common` meaning exactly, but its own `wasm-ld` at every link, against W-P2 | (a), user, 2026-12-15, and flang-pixi carries the compiler side too, independent of r-zig, from its next rebuild (W-F18, W-P9) |
| W-P9 | What flang-pixi's next rebuild carries for wasm (W-F18) | (a) ★ a separate wasm-only output beside flang-zig (for example `flang-zig-wasm32`): flang 23.1.x with emscripten-forge's patches 0001-0004 and the COMMON patch, `LLVM_TARGETS_TO_BUILD=WebAssembly`, built on flang-pixi's glibc floor (which also removes W-F6's glibc 2.43 problem), and an `emscripten-wasm32` flang-rt built with emcc and patches 0005-0007; flang-zig itself unchanged; (b) the COMMON patch in flang-zig only: inert until flang-zig targets wasm, so it is carried but not tested; (c) WebAssembly added to flang-zig with the upstream PRs: not enough today, because the target-aware runtime ABI and descriptors are still pending upstream, so a 64-bit host flang would emit 64-bit runtime call sizes for wasm32 (I, from patch 0003's purpose) | (a), user, 2026-12-15; the user asked whether a wasm64 output belongs too (W-P10) |
| W-P10 | A `flang-zig-wasm64` output too | (a) ★ yes, from the same recipe: emscripten-forge builds both from one patch set with `FLANG_WASM64=ON` (its 6x channel has `flang_emscripten-wasm64` 23.1.0 to 23.1.6, and an `emscripten-wasm64` subdir at near parity: 2,052 files against 2,071, r-base 4.6.2, 164 `r-*` packages, `libflang-rt` 23.1.6), the COMMON patch tests `isWasm()`, which covers wasm64, and the extra cost is one more build and a smoke test (compile, link, run in node); r-zig keeps wasm32 as its target until a wasm64 R is asked for, because Safari has no Memory64 yet (Chrome since 133, Firefox since 134; caniuse and WebKit bug 300538, read 2026-12-15); (b) wasm32 only; wasm64 when R on wasm64 is asked for | (a), user, 2026-12-15; on which hosts: W-P12 |
| W-P11 | After W1.5 (W-F19 to W-F23): W2, the wasm target in the repository | (a) ★ W2 now on its own branch from main (`feat-wasm-build`), stacked as a draft PR: the W1 config directory as `zigbuild/config/emscripten-wasm32-minimal`, a wasm target in build.zig expressed as ability fields (T1 to T14), the host-tree R_HOME of W-F12, `wasm-main.c`, the cast flag, and an rzig wasm mode (Makeconf values of W-F15, the COMMON rewrite and link step of W-F17, the target's `Rconfig.h` of W-F16, the three empty `libR`/`libRblas`/`libRlapack` side modules of W-F23); it touches main's build files, so the main session is told and the branch rebases onto T-order step 1 when that lands; (b) W2 waits until the main session lands T-order step 1, then builds on it; (c) stop: the record and the scratch evidence stand | neither: the user, 2026-12-15: the main session's build 19 includes the wasm target; after build 18's release the main session opens the build-19 PR and this lane works on top of it with that session; this lane sends it what it learned (W-F10 to W-F23) |
| W-P12 | Hosts for flang-pixi's wasm compilers (W-P9, W-P10) | (a) ★ linux-64 and osx-arm64, the two hosts where emscripten-forge ships Emscripten itself (`emscripten-core` 6.0.8) and its flang (6x channel, read 2026-12-15: those two subdirs carry `flang_emscripten-wasm32`/`-wasm64`, linux-aarch64, osx-64 and win-64 carry none): a wasm Fortran compiler without emcc on the same host has nothing to link with; the wasm flang-rt (`emscripten-wasm32`, `emscripten-wasm64` subdirs) built once, on linux-64; the extra cost per host is two flang builds (wasm32 and wasm64 are two binaries while patch 0003 fixes the sizes at build time) against an llvm-zig that adds `WebAssembly` to `LLVM_TARGETS_TO_BUILD` (`variants.yaml:67`, now `X86;AArch64`), LLVM itself not built twice; (b) linux-64 only: one host, CI-shaped, and macOS users use pixi's linux containers or CI; (c) all six hosts: no Emscripten to pair with on four of them until emscripten-forge or we build `emscripten-core` there | (b), user, 2026-12-15: linux-64 only first, tested well; other hosts later |

Wave 19's answer (relayed by the user on 2026-12-15, from the main
session): its user confirmed W19-WASM a the same day. The
`emscripten-wasm32` target is stage 11 of wave 19 / build 19, after the
target record (T1) and rzig's host/target classing (T3), so it lands as
one new target row, not as OS branches. Pass line: R runs in node and in
a browser page, the 22 packages of W-F15 give native answers, and the
six platforms' slim trees stay unchanged. The ten build-19 items
(W-F10 to W-F23) are recorded there. Wave 19 works in worktrees on top
of `58756f3` (runners and pixi 0.87.0, on build 18's `db9e32f`); stages
1 (G12 pkgconf on unix), 2 (win-arm64 without `bin/x64`) and 3 part 1
(T5, T9, T11, T14) were running; T1 and T3 start after stages 1 and 2
merge. The wave-19 PR opens after build 18's release, and this lane
works on top of its branch. The main session adopts the target-
`Rconfig.h` rule for its own cross builds (X2); that rule is W-F16 (the
main session's note cites W-F23, the emscripten-forge finding).

flang-pixi's answer (relayed by the user on 2026-12-15): its user decided
28b, the wasm compilers as a release of their own on LLVM 23.1.5 after
the llvm-openmp 4 / flang-rt-zig 4 release, and 29a, libflang-rt and
Emscripten from emscripten-forge, flang-pixi building only the
compilers. Branch `feat/flang-wasm` at `91e2c1f`:
`packages/flang-zig/recipe/wasm.yaml` gives `flang-zig-wasm32` and
`flang-zig-wasm64` (linux-64 host, build 0), each with one executable,
`bin/wasm32-unknown-emscripten-flang` or
`bin/wasm64-unknown-emscripten-flang`, whose name sets the target, so
nothing clashes with `bin/flang` or `bin/wasm-ld` (W-F6); run dependency
`__glibc >=2.17`; no driver config, so `-fintrinsic-modules-path` points
at emscripten-forge's libflang-rt `finclude`; compile only, Emscripten
links. Patches: emscripten-forge's 0001-0004 and
`flang-wasm-common-weak.patch` as 0005, on llvmorg-23.1.5. llvm-zig and
lld-zig gain the WebAssembly backend (`X86;AArch64;WebAssembly`), so
that release rebuilds lld-zig 3, flang-zig 5, flang-rt-zig 5 and
llvm-openmp 5. The linux-64 chain started on omega at 19:00Z
(`~/rz/flang-wasm`, about 3 h). Asked of this lane: rerun the COMMON
test, R's 43 Fortran sources and mvtnorm against the packages
(`~/rz/flang-wasm/o/linux-64/`) and report differences from
emscripten-forge's flang; the harness is `w1/fz/ftest.sh` in the
evidence directory.

Wave 19's release decision W19-REL (a), user 2026-12-17 (wave19/PLAN.md
on `w19-build19`): build 19 is released from PR #86 (T1 `211f89c` and
T3 `f8fe894` are in it); stages 5 to 11 follow in later PRs, so the wasm
target (stage 11) is one of those later PRs, after #86 merges.

## Tests run (2026-12-15)

Scratch under the job's temporary directory on gamma; the Fortran checks
on omega under `~/rz/wchk`, removed after. Toolchains: zig 0.17.1 and
flang-zig 23.1.5 (universe, conda-forge); `emscripten_emscripten-wasm32`
6.0.8 `ha770c72_4`, `emscripten-core` 6.0.8 `h7db64ff_4` and
`flang_emscripten-wasm32` 23.1.6 `hb5feae5_0` from
`https://prefix.dev/emscripten-forge/6x`; nodejs 26.14.0. Sources: a
setjmp/longjmp test, a `dlopen` test, a C++ throw, a Fortran COMMON
subroutine with a C caller, a BLOCK DATA unit, R 4.6.2's
`src/library/stats/src/ppr.f`, and a side module with its host. Results
are in W-F1 to W-F6.

Spike W1 (2026-12-15, omega under `~/rz/wasm1`, about 3 hours): R 4.6.2
with our 23 patches (`zig build fetch -Dfetch-only` of the feat-wasm
tree); Emscripten 6.0.8 `h7db64ff_4`, `flang_emscripten-wasm32` 23.1.6,
nodejs 26.14.0, a foreign `emscripten-wasm32` pixi prefix with zlib,
bzip2, xz, libiconv, pcre2 and `libflang-rt-static`; host r-zig-slim
4.6.2 `h81b34b9_17` and r-zig-compilers from universe. Scripts and
outputs (configure log, config directory, build driver `wbuild.py`,
R_HOME assembly, Makeconf rewrite `xconf.py`, install logs, load tests)
are kept outside the repository at
`/data/gamma/luciorq/workspaces/temp/r-zig-pixi/wasm/w1/`. No build file
of the repository was changed. Results are in W-F10 to W-F16.

W1.5 (2026-12-15, same place, about 2 hours): R's `tests/*.R` under the
wasm R and native r-zig, every process under a `systemd-run --user
--scope -p MemoryMax=` cap after `reg-large` reached 24 GB natively; R
rebuilt twice for W-F20 (C flag) and W-F21 (`wasm-main.c`); a browser
link of the same objects tested in headless Firefox 162.0; and
emscripten-forge's `emscripten-wasm32` r-base 4.6.2 with 13 R packages
installed by pixi and loaded into our R. Results are in W-F19 to W-F23.

## Not verified

- webR's Fortran history before LLVM flang beyond the gfortran and
  DragonEgg route (no f2c found).
- The exact module format of emscripten-forge's `-shared` package
  libraries.
- Zig master's libc++ for WASI (it may have dropped the WASI branch).
- How many CRAN packages define a COMMON block in one file and use it in
  another (W-F6's failure case).
- C++ exceptions across zig-compiled objects linked by emcc (W-F3).
- Browsers other than Firefox (Chrome and Safari were not run), and R
  in a Web Worker (the page runs R on the main thread).
- Our packages in emscripten-forge's R (only theirs in ours, W-F23).
- `make check`'s exact harness (C locale, `R CMD BATCH`); W-F19 used one
  harness for both Rs instead.
- A wasm build through build.zig itself: W1 used a driver that reads
  build.zig's lists and flags, so the 4th `Os` and the bootstrap change
  of W-F8 stay unproven.
