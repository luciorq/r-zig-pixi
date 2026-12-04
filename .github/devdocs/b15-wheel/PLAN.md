# b15-wheel: the r-zig PyPI wheels (build 15, lane wheel)

Scope: `b15/scope/wheel.md` items W1-W7, W9-W12 (W8 is lane release's,
W13 lane docs', W14 is moot under ND-D1 a), with the resolved decisions
of `b15/DECISIONS.md` and the corrections of `b15/scope/CRITIC.md`.
Base: build14 head 73676a7, lock 0b512c3435b4 (unchanged here). Lands in
build 15. Dates: 2026-11-29 (implementation), 2026-11-29/30 (test stage),
2026-11-30 (review fixes).

Tags: **V** verified (code read at the cited place, or a run named in
"Tests"), **I** inferred, **A** assumption.

## What changed

| file | item | what |
|---|---|---|
| `build.zig` | W1 | `makeconfLibs`: Makeconf's `LIBS` (`LIBS_PKGS`) keeps only `-lm -ldl -lrt -lpthread`, on every channel; R's own link keeps the S-table's `LIBS` (`ctx.subst`) |
| `scripts/verify-tree.sh` | W1 | Makeconf's `LIBS` names no library outside that set (every OS) |
| `scripts/frontend-link-check.R` (new) | W1, W10 | a front end that embeds R, linked with `R CMD config --cppflags --ldflags` (or `pkg-config --cflags --libs libR`) and the compiler given (default `R CMD config CC`, rzig), run; prints 55 or fails |
| `scripts/wheel_checks.py` (new) | W2, W5, W1, W13 | the checks both wheel tests run: `finder` (15 checks of `r_zig.pth`, Windows registry aware), `user-library` (asserts the documented `<platform>-zig` name, prints `R_LIBS_USER`), `frontend`, `rpy2` (network), `rpy2-api` (network and a C compiler); rpy2's three distributions pinned (review R1, D9) |
| `scripts/wheel-test.sh` | W1-W6, W9, W10 | the version from r-zig's file name; six wheels; the two bash blocks replaced by `wheel_checks.py` calls; libR.pc; r-zig-recommended; the front-end check; r-zig-extras with PyPI cmake; rpy2 and its API mode |
| `scripts/wheel-test-windows.py` | W2-W6, W9, W12 | the same, by importing `wheel_checks`; the stale `no wheels for Windows` fallback dropped; zig-fc without flang, R CMD SHLIB without make, the CONDA_PREFIX argv check and `python -m ziglang` (W12) ported, W12's block asserting that rzig's compilers check found the venv's `python.exe -m ziglang` (review R3); the zip block (W3) |
| `scripts/make-wheel.py` | W3, W4, W6, W9, W10, W11 | six wheels; version `<R>.post<build>` from the recipe; this R's older wheels for the platform removed from the out dir; r-zig-extras (`cmake>=4.4,<4.5`), r-zig-toolchain requires it; Rprofile.site puts the sibling PyPI cmake first on PATH (D7); r-zig-recommended from `--recommended-prefix` (required), its licence checked against the recipe; lib/pkgconfig kept (libR.pc) and scanned for build paths; one licence rule for r-zig-build-tools on every OS; r-zig's MIT text and zig's texts in the dist-info of every wheel holding a binary zig built; descriptions (six, the release link for sources; rpy2's API mode names `R_HOME`, review R5); `CXX_LICENSE` parenthesised; the Renviron.site comment names Windows' `python -m ziglang` (review R3) |
| `python/r_zig/__init__.py` | W4, W6, W9 | docstring: the groups, cmake, recommended, the version rule |
| `python/r_zig/_rpy2.py` | W5 | docstring: rpy2-rinterface builds from source on every OS with Python 3.15 |
| `pixi.toml` | W4, W6, W9 | the wheel env's comments only (six wheels, the version); no dependency or lock change |
| `zigbuild/tools/rzig/groups.zig` | W4 | the extras pip line `pip install r-zig-extras; r-zig-toolchain installs every group`, its doc comment (Rprofile.site, F33) and two test expectations |
| `zigbuild/tools/rzig/find_zig.zig` | W12 | the last resort asks `python3`, then on Windows `python`, for ziglang (`pythonZiglang`), with a unit test of the order |
| `zigbuild/tools/rzig/main.zig` | W12 | the doc comment on zig's lookup order names `python -m ziglang` on Windows (review R3; comment only) |
| `.github/workflows/build.yaml` | W6 | `recommended` on every minimal leg (build's linux-64 and build-full's five) |
| `.github/workflows/build-r.yaml` | W6 | the input's description and the wheel step's comment |

Not touched here (other lanes' files, see "Handoffs"): README.md,
repo/README.md, RELEASE.md, devdocs/README.md (lane docs);
release.yaml (lane release); zigbuild/toolchain/build.zig (W11's tree
part, WD11's unix zip).

## Decisions

| id | question | options (chosen in bold) | reason | who, date |
|---|---|---|---|---|
| WD1 | the wheels' version | **(a) `<R>.post<build>`, every group `==`**; (b) `<R>.<build>`; (c) the R version; (d) build tags | a rebuild upgrades normally; ziglang does the same | user (DECISIONS.md), 2026-11-29 |
| WD2 | where the shared checks live | **(a) scripts/wheel_checks.py**; (b) one Python test; (c) Windows copies | one implementation without rewriting 600 lines | default, DECISIONS.md |
| WD3 | when CI builds recommended for the wheel | **(a) every minimal leg**; (b) full tier only | one path: make-wheel always requires the tree | default, DECISIONS.md |
| WD4 | the extras wheel | **(a) r-zig-extras, no files, `cmake>=4.4,<4.5`, in r-zig-toolchain**; (b) not in toolchain; (c) Kitware's cmake in a wheel; (d) none | the user's 2026-11-13 rule (pip keeps PyPI's cmake), conda parity | default, DECISIONS.md |
| WD5 | F46, the front-end link flags | **(a) Makeconf `LIBS` = `-lm -ldl -lrt -lpthread` only, every channel**; (b) ship link names; (c) document `-l:` | libR names its own libraries; upstream does it on darwin | default, DECISIONS.md |
| WD8 | the win-arm64 user library's name | **(a) keep `win-aarch64-zig`**, `wheel_checks.py user-library` asserts it; (b) rename | no library moves under users | default, DECISIONS.md (doc text: lane docs) |
| WD10 | rpy2's run-time mode after W1 | **ABI stays the finder's default; API on request** (`RPY2_CFFI_MODE=API`) | D26/D27 unchanged; an API build is per venv (rpath into it) | default, scope |
| D1 | where W1's rule is checked | **verify-tree.sh** (every OS); a build.zig `test` block | build.zig has no test step of its own (`grep '^test ' build.zig`: none, V) | me, 2026-11-29 |
| D2 | the r-zig version source | **the recipe's one `  number: N` line** (die unless exactly one); an env variable | one source: the release bump moves conda and pip together | me, 2026-11-29 |
| D3 | stale wheels in dist/wheel after a bump | **make-wheel removes this R's r-zig wheels (any `.postN`, any build tag) for the same platform tag before writing**; the tests pick the newest | the tests keep their "exactly one wheel per name" rule; another platform's wheels in the same dir stay (delta: `make-wheel: removed the earlier r_zig-4.6.2.post14-...` on the second run) | me, 2026-11-29 |
| D4 | which recommended packages | **the set R's `share/make/vars.mk` names (`R_PKGS_RECOMMENDED`)**, and the recommended tree's `R_HOME/library` must hold exactly those | no hand-kept list; a stale tree stops make-wheel | me, 2026-11-29 |
| D5 | r-zig-recommended's licence | **a constant equal to the recipe's line, checked by a regex at every run**; parse the recipe alone | the constant keeps the classifiers next to it; the check stops drift | me (scope's design), 2026-11-29 |
| D6 | W11: where r-zig's and zig's texts come from for the wheels | **make-wheel: the repository's LICENSE and the toolchain tree's `zig/LICENSES/ziglang/`**; installBase (zigbuild/toolchain/build.zig) writes `share/licenses/{r-zig,zig}` into the tree | make-wheel already reads both trees; installBase is ordered after ND-1 in a file this lane does not own (CRITIC 1.3, 1.5: SR proposed). The tree part is handed to lane release for the standalone base archive. make-wheel dedupes a text given twice, so the tree part can land later with no change here | me, 2026-11-29 |
| D7 | the extras PATH entry when R starts without the venv | **R_HOME/etc/Rprofile.site (make-wheel writes it already, b14-l5 D21's user library): `<site-packages>/cmake/data/bin`, normalised, first on PATH when it exists**; Renviron.site `PATH=${R_HOME}/../../../../cmake/data/bin...` (the scope's design); a launcher change | Renviron cannot resolve `..`, and Windows' SearchPath (Sys.which, system2) takes no `..` in a PATH entry (F23), so R code such as nloptr's would not find cmake; one R snippet on every OS. Neither file is read with `--vanilla`, as for ZIG_BIN | me, 2026-11-29 (changed after F20, F23) |
| D8 | where the extras wheel's PATH check runs | **R started from R_HOME/bin with PATH = /usr/bin:/bin (Windows: System32)**, not the console script | PyPI cmake also puts a `cmake` script in the venv's bin, which would hide a broken Rprofile.site line | me, 2026-11-29 |
| D9 | rpy2 pin in the checks | **`rpy2==3.6.9 rpy2-rinterface==3.6.7 rpy2-robjects==3.6.6` in one pip call** (after review R1); `rpy2==3.6.9` alone (the first form: rpy2 3.6.9 is a metapackage requiring `rpy2-rinterface>=3.6.7` and `rpy2-robjects>=3.6.6`, so a new release of either changed what CI installs and what `rpy2-api` compiles, F39); a constraints file | b14-l5 measured these versions; with all three pinned a new rpy2 release cannot change what the checks install or build. Their own requirements (cffi, jinja2, tzlocal) and the build's setuptools stay unpinned (the comment says so) | scope, 2026-11-29; corrected after review R1, 2026-11-30 |
| D10 | `rpy2-api` without a compiler | **a note; an error under `CI=true` on linux and macOS**; Windows: a note (MSVC and an R.lib) | delta has no compiler; runners do | scope, 2026-11-29 |
| D11 | ND-10's make-wheel.py and wheel-test-windows.py parts (the Windows build tools under ND-D1 a) | **not done here**: the Windows `bt_dirs`/`TOOLCHAIN_ETC`, `windows_tags` over the build tools and the Windows description stay as on 73676a7, apart from the extras sentence and the release link | ND-10 is not in this lane's items; the edits are small and listed for the integration (lanes/wheel/HANDOFFS.md) | me, 2026-11-29 |
| D12 | W3's unix zip check (`utils::zip()` with PATH = the venv) | **handed to the integration**: the exact lines are in lanes/wheel/HANDOFFS.md | WD11's unix zip is lane native's build; before it lands the check fails every run | me, 2026-11-29 |
| D13 | the delta builds after F28 | **rebuild with `R_LIBS_USER=NULL` in the environment**; delete delta's empty `~/.local/share/R/linux-64-zig/4.6`; fix build.zig here | the directory is shared host state other lanes' runs may make again; the fix is in lane rzig's bootstrap area (recorded in F28 for it) | tester, 2026-11-30 |
| D14 | the toolchain tree for the omicron runs (F32) | **73676a7's CI artifacts (toolchain-macOS-ARM64/X64 of build-r 46319705915) through `pixi run -e minimal unpack-toolchain`**, as CI's minimal legs do; a toolchain build on omicron | this lane changes nothing the toolchain build makes (zigbuild/toolchain untouched; make-wheel reads its zig/LICENSES/ziglang, which the archive has); verify-toolchain passed on the unpacked tree | tester, 2026-11-30 |
| D15 | review R3: the no-zig text (`groups.no_zig`) names only `python3 -m ziglang`, while rzig also asks `python` on Windows | **(a) hand the text to lane rzig (HANDOFFS.md 5: the Windows branch of the string, its groups.zig test, verify-bundle.sh's `no_zig_line`)**; (b) change it here | lane rzig's RV4 rewrites that same string and verify-bundle.sh's matcher (wt/b15-rzig: `no zig (ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's bin, ...)`, groups.zig:179, verify-bundle.sh:447; CRITIC 1.1, 1.3); a change here collides on the same lines, and verify-bundle.sh is a file five lanes edit. This lane fixed its own texts (wheel-test-windows.py's assertion, make-wheel.py's comment, main.zig's doc comment) | me, 2026-11-30 |
| D16 | review R4: the build-tools wheel's texts before lane native's ND-1/ND-10 and WD11 land | **(a) keep D11/D12: the texts stay as they are for 73676a7's toolchain tree; HANDOFFS.md 1 (Windows) and 2 (unix, now with the summary and every other text naming GNU make alone) list the edits for the integration**; (b) derive the summary and description from `usr/SOURCES` now | in this worktree the texts match the trees this lane builds and tests (unix usr/ = GNU make, F8; Windows MSYS2 usr/ and etc/, F37); (b) would guess another lane's layout before it exists | me, 2026-11-30 |
| D17 | review R6: the linux CI combination (pixi's conda-forge python, the host's gcc, `CI=true`) before CI | **(a) run it: delta docker python:3.12 (gcc 14, pkg-config) with the worktree copy and its pixi envs mounted at their delta paths, `CI=true pixi run --locked -e wheel wheel-test`**; (b) name it in the "CI only" row | the same python, venvs and checks as build-r's linux-64 minimal leg, with a host compiler as on the runner (delta has none) | me, 2026-11-30 |
| D18 | review R3's Windows test while kappa's heavy lock is held (lane native, from 08:55) | **(a) a light kappa run (no R build): 73676a7's r-zig and r-zig-compilers wheels in a venv of python 3.15.2, `gcc.exe --rzig-check` with the block's environment and the block's assertion, first with 73676a7's rzig (must fail), then with the build-15 rzig cross-built on delta (`zig build --build-file zigbuild/tools/rzig/build.zig -Dtarget=x86_64-windows-gnu -Dr-version=4.6.2`, must pass); R1's `wheel_checks.rpy2` in the same run**; (b) wait for the lock and run wheel-test-windows.py whole | only the assertion changed in that script; the whole script runs again in the integration's kappa run (HANDOFFS.md 1) | me, 2026-11-30 |

## Findings

| id | tag | finding and evidence |
|---|---|---|
| F1 | V | **F46 reproduced on 73676a7:** the baseline r-zig wheel (build-r 46319705915), python:3.12 with gcc 14.2 on delta: `R CMD config --ldflags` = `-Wl,--export-dynamic -L<r_home>/lib -lR -L<r_home>/../../lib -lpcre2-8 -lzstd -llzma -lbz2 -lz -lrt -ldl -lm -liconv`; `frontend-link-check.R gcc`: `/usr/bin/ld: cannot find -liconv` (that image has the -dev packages of the others) |
| F2 | V | **libR names every library the old LIBS did:** baseline libR.so `NEEDED` pcre2-8.so.0, zstd.so.1, lzma.so.5, bz2.so.1.0, z.so.1, iconv.so.2, stdc++, gcc_s, m, c, ld-linux, pthread, dl; `RUNPATH [$ORIGIN:$ORIGIN/../..]` (readelf in python:3.12). So a front end needs `-lR` alone |
| F3 | V | **The design works before any rebuild:** the baseline wheel with its Makeconf's `LIBS` edited to `-lrt -ldl -lm`, python:3.12-slim + gcc and libc6-dev only (no libiconv on the host): the front end links and prints 55; GNU ld found libR's needed libraries through libR's RUNPATH |
| F4 | V | **W1 after the change (delta, minimal):** Makeconf `LIBS = -lrt -ldl -lm`; verify-tree's new line `LIBS = -lrt -ldl -lm`; in the new wheel: rzig (zig-cc), gcc (`/usr/bin/cc`) and `pkg-config --cflags --libs libR` + gcc each link the front end and it prints 55 (python:3.12) |
| F5 | V | **rpy2 API mode against the wheel (W1, W5):** python:3.12 + gcc, `R_HOME=<wheel R_HOME> RPY2_CFFI_MODE=API pip install --no-binary rpy2-rinterface rpy2==3.6.9`: `API mode interface built.`; run with only `RPY2_CFFI_MODE=API` set (python -I, PATH without R): `_rinterface_cffi_api`, `R.home()` the wheel's, `sum(1:10)` 55, `memoryview()` `[1, 2, 3]`. b14-l5 limit 4 ("API cannot be built against the wheel") no longer holds |
| F6 | V | **rpy2 ABI, two commands, venv not activated (W5), delta python 3.15.2:** rpy2-rinterface built from its sdist (`ABI mode interface built.`); probe `_rinterface_cffi_abi`, `R.home()` the wheel's, 55, `.libPaths()[1]` the user library; a package installed through rpy2 loads in a new process |
| F7 | V | **The baseline Windows build-tools wheel already carries zip:** `r_zig_build_tools-4.6.2-py3-none-win_amd64.whl` has `usr/bin/zip.exe`, `License: ... Info-ZIP ...`, `dist-info/licenses/zip/LICENSE` (artifact of 46319705915). W3's Windows part needed only its tests |
| F8 | V | **The unix build-tools licence rule, one path:** the toolchain tree's `usr/SOURCES` has one `license: GPL-3.0-or-later` (make); METADATA `License: GPL-3.0-or-later` and its classifier as before; the dist-info text moves from `licenses/COPYING` to `licenses/make/COPYING` (its place in `usr/LICENSES/`), plus `r-zig/LICENSE` and `zig/**` (W11) |
| F9 | V | **`CXX_LICENSE` read wrong:** `GPL-2.0-only OR GPL-3.0-only AND GPL-3.0-only WITH GCC-exception-3.1` parses as `A OR (B AND C)` (SPDX: AND binds tighter); now `(GPL-2.0-only OR GPL-3.0-only) AND ...`, as the recipe writes its own expressions |
| F10 | V | **PyPI cmake's layout (W4's A):** `<site-packages>/cmake/data/bin/cmake` (`cmake.exe`), cmake 4.4.5 (delta wheel-test: `zig-cc: extras ok: cmake at <site-packages>/cmake/data/bin/cmake`); PyPI cmake also installs `<venv>/bin/cmake`, so the check runs without the venv on PATH (D8) |
| F11 | V | **Upgrades across `.postN` (W9), delta, pip 25 and uv:** a venv with the six names at `.post14` (`--find-links`), then `install -U r-zig-toolchain r-zig-recommended` from a `.post15` dir: all six at `.post15`, `pip check` clean, with pip and with uv. `install -U r-zig` alone: r-zig `.post15`, the groups `.post14`, `pip check` names the three pins (pip warns at install; uv says nothing). Documented as the upgrade rule |
| F12 | V | **Metadata valid for PyPI:** `twine check --strict` (twine 7.0.0) passes all six linux-64 wheels; every Classifier is in `trove-classifiers` (pixi exec, delta) |
| F14 | V | **W1 on slim, delta:** `pixi run --locked build` (slim), `verify-tree` (`LIBS = -lrt -ldl -lm`; slim's S-table also had `-ldeflate -licuuc -licui18n`), `config-parity.sh` on the installed tree (rzig matches R's script with make in all 306 cases, `--ldflags` included) and `contract` (CRAN packages through Makeconf, rzig build and make; `Contract test passed (slim/linux)`) |
| F15 | V | **littler from CRAN with the wheel (W1's front end), delta:** venv with `r-zig-toolchain` from dist/wheel, not activated (`env -i`, PATH venv bin + /usr/bin:/bin): `install.packages("littler")` builds `r` through make and rzig with `... -lR -lrt -ldl -lm ... -Wl,-rpath,<R_HOME>/lib`; `r -e 'cat(R.home(), sum(1:10))'` with PATH=/usr/bin:/bin prints the wheel's R_HOME and 55; `r` needs only libR.so and libc (RUNPATH R_HOME/lib). Before W1 its link named `-lpcre2-8 ... -liconv` (F1) |
| F16 | V | **rpy2 on linux-aarch64 (W5), delta docker `--platform linux/arm64` (qemu binfmt registered), python:3.12-slim, the ubuntu-24.04-arm r-zig wheel of 46319705915 (finder unchanged since):** `wheel_checks.py rpy2`: rpy2-rinterface built from its sdist in ABI mode, venv not activated; `_rinterface_cffi_abi`, `R.home()` the wheel's, 55, `.libPaths()[1]` `~/.local/share/R/linux-aarch64-zig/4.6`; a package installed through rpy2 loads in a new process. Also `user-library` (R_LIBS_USER `~/.local/share/R/linux-aarch64-zig/4.6`) and the 15 `finder` checks pass there |
| F17 | V | **omicron (osx-arm64, macOS, pixi python 3.15.2), the whole chain:** `-e minimal build` (3.5 min), `verify-tree` (`LIBS = -ldl -lm`; libR.dylib loads `@rpath/libpcre2-8.0.dylib`, `libz.1`, `libiconv.2`, `libbz2`, `liblzma.5`, `libzstd.1` with LC_RPATH `@loader_path`, `@loader_path/../..`), `toolchain`, `recommended`, `verify-recommended`, `-e wheel wheel` (six `macosx_13_0_arm64` wheels), `wheel-test`: pass, every block: libR.pc; user library `osx-arm64-zig`; the 15 finder checks; recommended; front end through rzig and Apple clang (`/usr/bin/cc`); extras' cmake 4.4.5 through Renviron.site (this run had the Renviron.site form of D7; the final Rprofile.site form: F25); rpy2 ABI built from the sdist; rpy2 API built with `/usr/bin/cc` (CC passed, the conda python's sysconfig compiler is not on the host) and run, `memoryview()` `[1, 2, 3]`. TLS skipped: LuLu blocks R's own network there (`Resolving timed out`), as for every new binary outside ~/.pixi |
| F18 | V | **macOS, python 3.12 with PyPI's binary rpy2-rinterface (W5):** `rpy2_rinterface-3.6.7-cp312-cp312-macosx_10_13_universal2.whl` (downloaded on delta, installed offline on omicron through `PIP_NO_INDEX`/`PIP_FIND_LINKS`), venv not activated: `_rinterface_cffi_abi` on the wheel's R, 55, the user library first, a package installed through rpy2 loads. A binary wheel works with the finder's ABI default |
| F19 | V | **omicron Rosetta (osx-64, a copy whose pixi.toml platforms = ["osx-64"], run without `--locked`; that copy's lock became 2e427729892b, the worktree's is unchanged):** the same chain as F17, six `macosx_13_0_x86_64` wheels, `wheel-test` passes every block: user library `osx-64-zig`, the 15 finder checks, recommended, the front end through rzig and Apple clang, cmake 4.4.5 through Renviron.site (the earlier form of D7, as F17), rpy2 ABI (sdist) and API (`memoryview()` `[1, 2, 3]`) |
| F20 | V | **An unquoted `${PATH}` in Renviron.site breaks every Windows R session (found on kappa; the line is gone, D7):** the first Windows run had `PATH=${R_HOME}/../../../../cmake/data/bin;${PATH}`; inside Rscript `Sys.getenv("PATH")` ended `...;C:Usersadminrz-b15-wheeldbgvScripts;C:WindowsSystem32;C:Windows` (R's Renviron drops backslashes outside quotes, ?Startup), so System32 and the venv's Scripts left R's PATH, and rzig's `python -m ziglang` fallback found no python (W12's install failed with the compilers text). `R CMD` was not affected (Rcmd_environ's line is quoted). Quoting it fixed that (second kappa run), then F23 moved the entry to Rprofile.site; wheel-test-windows.py checks `Sys.which("cmd")` in an R session |
| F21 | V | **W12 on Windows:** rzig built on kappa, the wheel's venv (`Scripts` has `python.exe`, no `python3.exe`), PATH = Scripts + System32, `ZIG_BIN=C:/nonexistent/zig.exe`: `gcc.exe --rzig-check` (directly and under `R CMD`) says `zig-cc: compilers ok: zig 0.17.1 at C:/.../Scripts/python.exe -m ziglang`. Before W12 rzig asked `python3` only |
| F22 | V | **kappa has a registry R** (rpy2's last resort): `wheel_checks.py finder` saw `_registry_r()` True and expected the finder to step aside in the five no-R-on-PATH cases; all fifteen checks matched that |
| F23 | V | **Windows' SearchPath takes no `..` in a PATH entry (kappa):** with `<R_HOME>/../../../../cmake/data/bin` first on PATH (the quoted Renviron.site line) and cmake.exe there (`file.exists` TRUE), `Sys.which("cmake")` is `""` and `system2("cmake")` says not found (R's expandcmd, src/gnuwin32/run.c, calls SearchPath); the same directory normalised (either slash) is found. A configure.win (sh) found it either way. Hence D7: Rprofile.site, normalised. The first passing Windows run had hidden this: `Rscript.exe -e` with a multi-line expression ran nothing, so its stopifnot never ran; the check now runs from a file and asserts its output |
| F24 | V | **Windows x64 (kappa), the whole chain with the final code:** `-e minimal build` (9 min), `verify-tree` (`LIBS = -lm`), `toolchain`, `recommended`, `verify-recommended` (under the heavy lock, 22:32-22:57), `-e wheel wheel` (six `win_amd64` wheels: r-zig 56.1 MiB, build-tools 10.4, recommended 24.3), `wheel-test` (wheel-test-windows.py): pass, every block: user library `win-64-zig`, 15 finder checks with a registry R (F22), TLS, recommended, the front end through rzig (`gcc.exe`) prints 55, zig-fc without flang, the decoy argv, the `python -m ziglang` install (W12), the Makevars-rule stop with the pip line, R CMD SHLIB without make, zip (W3), extras (`zig-cc: extras ok: cmake at .../site-packages/cmake/data/bin/cmake.exe`; Sys.which with PATH = System32; configure.win ran cmake 4.4.5), the second venv, rpy2 ABI from the sdist (R_HOME set: registry R), API noted (Windows). `rzig-test` on kappa: pass |
| F25 | V | **omicron (osx-arm64) again with the final code (Rprofile.site's cmake entry, the Windows fixes):** minimal build, toolchain, recommended, wheel, wheel-test: pass; `zig-cc: extras ok: cmake at /private/var/.../site-packages/cmake/data/bin/cmake` (normalised), rpy2 API `memoryview()` `[1, 2, 3]` |
| F13 | V | **Sizes (linux-64 minimal, .post14):** r-zig 51.2 MiB (99.1 unpacked), r-zig-recommended 24.0 MiB (30.0), r-zig-compilers 3.0 MiB, r-zig-build-tools 0.2 MiB, r-zig-extras and r-zig-toolchain their dist-info alone. The recommended build for minimal took 2 min 48 s on delta |
| F26 | V | **F46 on macOS is a run-time failure (test stage, omicron, both arches):** the 73676a7 macos-latest and macos-15-intel r-zig wheels, python 3.12 venv, `frontend-link-check.R /usr/bin/cc` (Apple clang 21): `LIBS = -L$(R_HOME)/../../lib -lbz2 -lz -ldl -lm -liconv`; the link finds the wheel's own `libbz2.dylib` (install name `@rpath/libbz2.dylib`) through that `-L`, and the program stops at start: `dyld: Library not loaded: @rpath/libbz2.dylib` (its rpath is R_HOME/lib only). With W1's rule written into the same Makeconf (`LIBS = -ldl -lm`) it links and prints 55. The scope expected a link against the SDK's libraries |
| F27 | V | **F46 and W1's rule on linux-aarch64 (test stage, docker `--platform linux/arm64` on delta, python:3.12 with gcc 14):** the 73676a7 ubuntu-24.04-arm wheel: `/usr/bin/ld: cannot find -liconv`; with `LIBS = -lrt -ldl -lm` written into its Makeconf: links and prints 55. Its libR.so names libpcre2-8.so.0, libzstd.so.1, liblzma.so.5, libbz2.so.1.0, libz.so.1, libiconv.so.2 itself, `RUNPATH [$ORIGIN:$ORIGIN/../..]` (readelf). The build-15 aarch64 wheel is CI only |
| F28 | V | **A build on a host where this R's per-user library exists writes that path into base.rdx (test stage, delta; not this lane's change):** the first test-stage `-e minimal build` passed, then `verify-tree` stopped: `lib/R/library/base/R/base.rdx (its objects, uncompressed): /home/luciorq/.local/share/R/linux-64-zig/4.6`. That directory was empty, made 2026-11-29 22:46 (after this lane's implementation runs; by some R start with delta's real HOME: the wheel's Rprofile.site creates R_LIBS_USER at the first start, b14-l5 U5). The bootstrap R puts an existing R_LIBS_USER into `.libPaths()`'s `.lib.loc`, and build.zig's "relative R_HOME in code DBs" step rewrites only R_HOME. The same build with `R_LIBS_USER=NULL` in the environment (R >= 4.2: an empty user library list) wrote a clean base.rdx and verify-tree passed. Proposed fix, for lane rzig (RV6's bootstrap) or the integration: `Boot.r` sets `R_LIBS_USER=NULL` for every bootstrap R run (build.zig:4949-4960). A conda build on such a host would carry the path too, since conda trees skip that check (**I**, not checked) |
| F29 | V | **W1 on the conda channel (test stage, delta):** `pixi run --locked -e pkg conda-package` (every output, 996 s) and `conda-consume` pass; in a fresh workspace from that dist/conda with r-zig-toolchain: `LIBS = -lrt -ldl -lm`, `R CMD config --ldflags` = `-Wl,--export-dynamic -fopenmp -L<env>/lib/R/lib -lR -lrt -ldl -lm`, and `frontend-link-check.R` through rzig prints 55 |
| F30 | V | **pixi `[pypi-dependencies]` (uv inside pixi; W5 front end, test stage, delta, python 3.12):** r-zig (the wheel by path) and `rpy2==3.6.9` in one solve fails as pip's one command does (rpy2-rinterface's build: `R home found: None`, b14-l5 F44); r-zig first, then rpy2 added to the manifest: installs, and `python -I` runs `_rinterface_cffi_abi` on the wheel's R, `sum(1:10)` 55 |
| F31 | V | **Checks of the checks (test stage, delta):** with `r_zig.pth` removed, `wheel_checks.py finder` fails at its first acting check (`import rpy2, no R on PATH`: got `- -`), as b14-l5 F45; the new wheel's front end links through gcc in python:3.12-slim with only gcc and libc6-dev installed (no -dev package of pcre2, zstd, lzma, bz2, zlib or iconv) and prints 55 |
| F32 | V | **omicron's network during the test stage:** 23:48-00:09 neither zig-built programs (R's fetch tool, zig's package fetch) nor the env's curl resolved cran.r-project.org or ftp.gnu.org (`UnknownHostName`, `Could not resolve host`); at 00:10 the same curl reached both. zig's package cache seeded from delta (`p/<hash>.tar.gz`, or `zig fetch <archive>` on omicron, which printed the manifest's hashes) then gave `hash mismatch` in `zig build` for all four lazy dependencies of zigbuild/toolchain (**I**: a zig 0.17 package-cache quirk on macOS; not investigated). Hence D14 |
| F33 | V | **A stale comment:** groups.zig's extras pip line said Renviron.site puts PyPI's cmake on PATH; since D7 it is Rprofile.site. Fixed in the test stage (comment only; `zig fmt --check` clean) |
| F34 | V | **`python -m build` of rpy2-rinterface's sdist beside the wheel (W5 front end, test stage, delta, python 3.15.2, PyPA build, isolated):** venv not activated: fails, `R home found: None` (the isolated build env has no `r_zig.pth`, as pip's one command, F30); venv activated (its bin first on PATH): `R home found: <venv>/.../r_zig/R/lib/R`, the wheel builds |
| F35 | V | **W2 and W5 on Windows x64 with the 73676a7 windows-latest r-zig wheel (test stage, kappa; the finder is unchanged since), registry R 4.6.1 present (HKLM):** uv's launcher: a `uv venv` with `uv pip install` of the wheel has uv's `Scripts\R.exe` (47,104 bytes, `R --version` runs this R); `wheel_checks.finder` with that venv: the 15 lines, the activated case counted as this R, the no-R-on-PATH cases left to the registry R. Python 3.12 (pixi exec): PyPI's cp312 win_amd64 rpy2-rinterface, venv not activated, `R_HOME` set (a registry R): ABI on the wheel's R, 55, a package installed through rpy2 loads; the same venv activated, nothing set: ABI on the wheel's R. uv (python 3.15.2): `uv pip install rpy2==3.6.9` builds rpy2-rinterface from its sdist (`py3-none-any`, ABI) and installs; not activated, rpy2 runs on the registry R (`C:/PROGRA~1/R/R-46~1.1`: rpy2's own last resort, the finder steps aside, F22); activated: on the wheel's R, 55 |
| F36 | V | **b14-l5 F47's path after W1 (test stage, delta docker python:3.12 with gcc, uv 0.13.10):** `uv venv`, activated, `uv pip install` of the new r-zig wheel, then `uv pip install --no-cache rpy2==3.6.9`: rpy2-rinterface's build finds `R home found: <venv>/.../r_zig/R/lib/R` (the venv's `R` on PATH) and builds with CFFI_MODE.ANY; at run time ABI on the wheel's R (activated and not), and with `RPY2_CFFI_MODE=API` the API module loads on the wheel's R, 55 |
| F37 | V | **make-wheel's Windows path, wrapped on linux (test stage, delta; the scope's W3 delta row):** 73676a7's win-64 minimal tree (standalone-minimal-windows-latest) and toolchain archives (toolchain-Windows-X64), and a stand-in recommended tree (delta's minimal packages under `Library/lib/R/library`: metadata and licences only, never installed): six `4.6.2.post14` `win_amd64` wheels (r-zig 56.1 MiB, build-tools 10.4 MiB); every `==` pin; extras requires `cmake>=4.4,<4.5`; no libR.pc; build-tools holds `usr/bin/zip.exe`, `dist-info/licenses/zip/LICENSE`, License `... ISC AND Info-ZIP AND ...` from SOURCES; r-zig, build-tools and recommended carry `r-zig/LICENSE` and the toolchain tree's 16 zig texts; `twine check --strict` and trove-classifiers pass |
| F38 | V | **kappa's full chain did not run in the test stage: the heavy lock was never free for this lane (2026-11-29 23:49 to 2026-11-30 09:36).** Holders seen: b15-stress (from 23:14), b15-release (00:15), b15-native (02:11), b15-recipe `conda-package win-64` (02:50), b15-native (03:31), b15-blas (04:24, 04:50), b15-rzig (05:42), b15-native (07:08, 08:55, still at 09:36). This lane's batch tried `mkdir` 434 times (every 3 min, every minute from 03:35; logs: test-logs/kappa/summary.txt) and was stopped at 09:36 without taking the lock. Windows evidence for this lane's code: the implementation stage's whole chain on kappa with the final code (F24), the baseline-wheel checks of F35 (no heavy job), and F37. Closed in the review stage: F43 |
| F39 | V | **Review R1, the rpy2 pin (PyPI JSON, 2026-11-30):** rpy2 3.6.9 requires `rpy2-rinterface>=3.6.7` and `rpy2-robjects>=3.6.6` (the newest releases today are exactly 3.6.7 and 3.6.6, so it resolved as measured); rpy2-rinterface 3.6.7 requires `cffi>=1.15.1`, rpy2-robjects 3.6.6 `rpy2-rinterface>=3.6.0`, `jinja2`, `tzlocal`. So `rpy2==3.6.9` alone fixed neither what CI installs nor what `rpy2-api` compiles, and D9's reason was wrong. With the three pinned in one pip call (D9): delta wheel-test, the `CI=true` docker run (F42) and kappa (F40's run) print `pip install rpy2==3.6.9 rpy2-rinterface==3.6.7 rpy2-robjects==3.6.6` and pass |
| F40 | V | **Review R3, the Windows W12 check (kappa, light run of D18, python 3.15.2, a venv whose Scripts has no python3.exe, 73676a7's r-zig and r-zig-compilers wheels, PATH = Scripts;System32;Windows, `ZIG_BIN=C:/nonexistent/zig.exe`):** 73676a7's `gcc.exe --rzig-check`: exit 127, `zig-cc: no zig (ZIG_BIN, R_HOME/bin/toolchain/zig, the environment's bin, PATH, python3 -m ziglang)`, so the new assertion fails; the build-15 rzig (cross-built on delta, sha256 71df014b...) as gcc.exe: exit 0, `zig-cc: compilers ok: zig 0.17.1 at C:/Users/admin/rz-b15-wheel/tmp/r3-.../venv/Scripts/python.exe -m ziglang`, so it passes. Before the fix the block checked only `rzig build: tier 1`. The no-zig text still names `python3` alone on Windows: D15 |
| F41 | V | **Review R5, rpy2's API mode installed with pip (delta docker, gcc 14; python:3.12 with pip 25.0.1 and pixi's python 3.15.2 with pip 26.2.2; the three pins, `RPY2_CFFI_MODE=API`, `--no-binary rpy2-rinterface`):** venv not activated and no `R_HOME`: pip fails, `API mode requested but No R in the PATH, or R_HOME defined.` (r_zig.pth leaves a set mode alone, `_rpy2.py`'s setuptools branch never sets R_HOME); venv activated, no `R_HOME`: `R home found: <venv>/.../r_zig/R/lib/R` through `R RHOME` (the venv's console script), API built and run on the wheel's R, 55, memoryview `[1, 2, 3]`; `R_HOME` set, not activated: the same. b14-l5 F27 (the venv's `R` dies inside pip's isolated build) did not reproduce with either pip; wheel_checks.py's comment no longer cites it, and the description now says to set `R_HOME` |
| F42 | V | **Review R6, the linux CI combination (delta docker python:3.12: gcc 14.2, pkg-config 1.8.1; the worktree copy and its pixi envs mounted at their delta paths; `CI=true pixi run --locked -e wheel wheel-test`, pixi's conda-forge python 3.15.2):** passes every block, also the ones delta alone only notes: the front end through `/usr/bin/cc` and through pkg-config's libR (each prints 55), and `rpy2-api`: `rpy2-rinterface built in API mode against the wheel's R with /usr/bin/cc` with that python's sysconfig, API run, memoryview `[1, 2, 3]` |
| F43 | V | **kappa (win-64), the whole chain with the review's final code (closes F38's gap):** the heavy lock taken at 10:17:19 (free after lane native's release), sources a copy of this worktree, lock 0b512c3435b4: `pixi lock --check`, `-e minimal build` (`R_LIBS_USER=NULL`: kappa also has `%LOCALAPPDATA%\R\win-64-zig`; 9 min), `verify-tree` (`LIBS = -lm`), `toolchain` (8 min), `verify-toolchain`, `recommended` (5 min), `verify-recommended`, `-e wheel wheel` (six `4.6.2.post14` `win_amd64` wheels: r-zig 56.1 MiB, build-tools 10.4, recommended 24.3), `wheel-test` (wheel-test-windows.py): pass, every block: user library `win-64-zig`; the 15 finder lines with a registry R (F22); recommended; the front end through rzig; zig-fc without flang; the decoy argv; W12 with R3's assertion (`ok: zig-cc: compilers ok: zig 0.17.1 at C:/.../venv/Scripts/python.exe -m ziglang`) and its install; the Makevars-rule stop; R CMD SHLIB without make; zip (W3); extras (configure.win ran cmake 4.4.5); the second venv; rpy2 with the three pins (ABI from the sdist, `R_HOME` set: a registry R); API noted (Windows). `rzig-test`: 220/251 unit tests (31 skipped on Windows, none failed), fetch tests 5/5. Lock released 10:47 (lane native took it at 10:47:33); logs: test-logs/review/kappa/ |

## Tests

Hosts per DECISIONS.md: delta for builds and tests, docker on delta for
other images and linux/arm64 (qemu), omicron for macOS, kappa for
Windows. Implementation stage (2026-11-29): every pixi row ran at lock
0b512c3435b4 (the worktree's, unchanged), except omicron Rosetta's copy
(2e427729892b, F19); docker rows use the image's python and no lock.

| host | what | result |
|---|---|---|
| delta | `pixi run --locked -e minimal build`, `verify-tree`, `toolchain`, `verify-toolchain`, `recommended`, `verify-recommended` | pass (21:36-21:46) |
| delta | `pixi run --locked -e wheel wheel`, `wheel-test` (python 3.15.2) | pass: six wheels, every block above; host-compiler and pkg-config front ends and rpy2-api noted as skipped (no compiler on delta) |
| delta (docker python:3.12, gcc, pkg-config) | `wheel_checks.py frontend` (rzig, cc, pkg-config) and `rpy2-api` with `CI=true` on the new wheels | pass (F4, F5) |
| delta (docker python:3.12, python:3.12-slim + gcc) | F46 before/after on the baseline wheel | F1, F3 |
| delta | `pixi run --locked -e minimal rzig-test` with conda-forge zig and with `ZIG_BIN` = `fetch-zig`'s upstream 0.17.1 | pass both (unit tests incl. groups.zig, find_zig.zig's new test; link-objects-test) |
| delta | `zig fmt --check` build.zig, groups.zig, find_zig.zig | clean |
| delta | `actionlint` (with shellcheck) build.yaml, build-r.yaml | clean |
| delta | `shellcheck -S warning` wheel-test.sh, verify-tree.sh | only warnings on lines this lane did not change (SC2046 wheel-test.sh's uninstall check, SC2010/SC2046 in verify-tree.sh) |
| delta | `python -m py_compile` make-wheel.py, wheel_checks.py, wheel-test-windows.py; `bash -n` wheel-test.sh | clean |
| delta | upgrade `.post14` -> `.post15`, pip and uv (W9) | F11 |
| delta | `twine check --strict`, trove-classifiers | F12 |
| delta | slim `build`, `verify-tree`, `config-parity.sh`, `contract` | pass (F14) |
| delta | littler from CRAN with the wheel R + r-zig-toolchain, `r -e` | pass (F15) |
| delta (docker linux/arm64, qemu) | `wheel_checks.py rpy2`, `user-library`, `finder` with python:3.12-slim and the ubuntu-24.04-arm baseline wheel | pass (F16) |
| omicron (osx-arm64) | the whole chain: minimal build, verify-tree, toolchain, recommended, verify-recommended, wheel, wheel-test | pass (F17) |
| omicron (osx-arm64) | `wheel_checks.py rpy2` with python 3.12 and PyPI's universal2 rpy2-rinterface, offline | pass (F18) |
| omicron Rosetta (osx-64) | the same chain | pass (F19) |
| kappa (win-64) | the whole chain (build under the heavy lock), wheel, wheel-test, rzig-test | pass after F20 and F23 (F24) |
| delta | wheel + wheel-test again with the Rprofile.site cmake entry | pass |
| omicron (osx-arm64) | the chain again with the final code | pass (F25) |
| delta | final tree: `pyflakes` (make-wheel.py, wheel_checks.py, wheel-test-windows.py, r_zig), `bash -n`, `zig fmt --check`, `actionlint`, `pixi lock --check` (lock 0b512c3435b4 unchanged) | clean |

## Test stage (2026-11-29/30)

A second pass over every done item's test plan, from fresh scratch
copies of this worktree (rsync without .git, .pixi, build, dist), lock
0b512c3435b4 unless the row says otherwise. Logs: b15/lanes/wheel/test-logs/.
Baseline: the 73676a7 artifacts of build-r 46319705915.

| host | item | command | result | lock |
|---|---|---|---|---|
| delta | W1, W6, W9, W10 | `pixi run --locked -e minimal build` | pass; then `verify-tree` failed on base.rdx (F28, not this lane's) | 0b512c3435b4 |
| delta | W1, W6 | the same build with `R_LIBS_USER=NULL` (D13), `-e minimal verify-tree`, `toolchain`, `verify-toolchain`, `recommended`, `verify-recommended` | pass; `LIBS = -lrt -ldl -lm`; recommended 282 s | 0b512c3435b4 |
| delta | W2-W6, W9-W11 | `pixi run --locked -e wheel wheel`, `wheel-test` (python 3.15.2) | pass: six `.post14` manylinux_2_17_x86_64 wheels; libR.pc, user library `linux-64-zig`, the 15 finder lines (labels and values as 73676a7's bash block), recommended, front end through rzig, extras (cmake 4.4.5 through Rprofile.site, configure ran it), second venv, rpy2 ABI from the sdist; host cc, pkg-config and rpy2-api noted (no compiler on delta) | 0b512c3435b4 |
| delta | W4, W12 | `pixi run --locked -e minimal rzig-test`, and with `ZIG_BIN=$(pixi run fetch-zig)` (upstream 0.17.1) | pass both: 251/251 unit tests, fetch tests, check-test, link-objects-test | 0b512c3435b4 |
| delta | W1 | slim: `pixi run --locked build` (with `R_LIBS_USER=NULL`), `verify-tree`, `contract` | pass; `LIBS = -lrt -ldl -lm`; config-parity: rzig matches R's script in all 306 cases; `Contract test passed (slim/linux)` | 0b512c3435b4 |
| delta | W1 | `pixi run --locked -e pkg conda-package`, `conda-consume`; a workspace from that dist/conda with r-zig-toolchain, `frontend-link-check.R` | pass (F29) | 0b512c3435b4 |
| delta docker python:3.12 (amd64) | W1 | the 73676a7 r-zig wheel, `frontend-link-check.R gcc` | fails as expected: `cannot find -liconv` (F46 reproduced, as F1) | - |
| delta docker python:3.12 (amd64, gcc 14, pkg-config 1.8.1) | W1, W5, W10 | the new wheel + r-zig-compilers: `wheel_checks.py frontend` (rzig, `/usr/bin/cc`, pkg-config's libR), `CI=true wheel_checks.py rpy2-api` | pass: each front end prints 55; `API mode interface built.`; `_rinterface_cffi_api` on the wheel's R, `memoryview` `[1, 2, 3]` | - |
| delta docker python:3.12-slim + gcc, libc6-dev | W1 | the new wheel, `frontend-link-check.R gcc` | pass (F31) | - |
| delta docker python:3.12 (gcc) | W1, W5 | uv venv activated, `uv pip install rpy2` (F47's path) | F36 | - |
| delta | W2 | negative: `r_zig.pth` removed, `wheel_checks.py finder` | fails at the first acting check, as it should (F31) | 0b512c3435b4 |
| delta | W9 | `make-wheel.py --version 4.6.2.post15 --out-dir dist/wheel15`; pip and uv (0.13.9): the six names at `.post14`, then `install -U r-zig-toolchain r-zig-recommended` from `.post15` | pass: all six at `.post15`, `pip check` and `uv pip check` clean; `-U r-zig` alone: r-zig `.post15`, the groups `.post14`, both checks name the three pins (pip warns at install, uv does not), as F11 | 0b512c3435b4 |
| delta | W3, W4, W6, W9, W10, W11 | the six wheels' contents and metadata (a stdlib script over the zips) | pass: one version and tag; every `==` pin; extras requires `cmake>=4.4,<4.5`; extras and toolchain hold their dist-info alone; libR.pc relocatable; `r-zig/LICENSE` (the repository's) and `zig/**` (equal to the toolchain tree's 16 texts) in r-zig, build-tools and recommended, in no other; build-tools License, classifiers and payload as on 73676a7, `licenses/make/COPYING` = 73676a7's `licenses/COPYING`; r-zig-recommended holds `r_zig/R/lib/R/library/<15>/` alone, r-zig none of the 15; its seven licence texts | 0b512c3435b4 |
| delta | W7, W8 input | `twine check --strict`, every Classifier in trove-classifiers (pixi exec) | pass, no unknown classifier | 0b512c3435b4 |
| delta | W7 | DOCS-HANDOFF.md's snippet in a fresh activated venv: ziglang and cmake from PyPI, then `--no-index --find-links dist/wheel r-zig-toolchain r-zig-recommended`; `R --version`, `library(Matrix); library(mgcv)`, `r_zig.r_home()` | pass | 0b512c3435b4 |
| delta | W1 | littler 0.3.24 from CRAN with the new wheel R + r-zig-toolchain, venv not activated (`env -i`), then `r -e` with PATH=/usr/bin:/bin | pass: prints the wheel's R_HOME and 55; `r` needs libR.so and libc only (RUNPATH R_HOME/lib) | 0b512c3435b4 |
| delta | W5 | pixi `[pypi-dependencies]` | F30 | - |
| delta | W5 | `python -m build --wheel` of the rpy2-rinterface 3.6.7 sdist, venv not activated and activated | F34 | - |
| kappa (win-64) | W2, W5 | the 73676a7 windows-latest wheel (light, no heavy lock): `wheel_checks.finder` in a uv venv (uv's launcher); `wheel_checks.rpy2` with python 3.12; that venv activated; uv venv + `uv pip install rpy2` | pass (F35) | 0b512c3435b4 (wheel env) |
| kappa (win-64) | W1-W6, W9, W12 | `-e minimal build`, `verify-tree`, `toolchain`, `verify-toolchain`, `recommended`, `verify-recommended`, `-e wheel wheel`, `wheel-test` (wheel-test-windows.py), `rzig-test`, under the heavy lock | not run: the lock was held by other lanes for the whole window (F38) | - |
| delta | W3, W4, W9, W11 | make-wheel on 73676a7's Windows trees (F37), contents check, twine, classifiers | pass (F37) | 0b512c3435b4 |
| delta docker linux/arm64 (qemu) python:3.12 | W1 | the 73676a7 aarch64 wheel: F46, then W1's rule written into its Makeconf | F27 | - |
| delta docker linux/arm64 (qemu) python:3.12-slim | W2, W5, W13's check | the 73676a7 aarch64 wheel (finder unchanged since): `wheel_checks.py user-library`, `finder`, `rpy2` | pass: `linux-aarch64-zig`; 15 finder lines; rpy2-rinterface from its sdist in ABI mode, venv not activated, 55, the package installed through rpy2 loads | - |
| delta docker linux/arm64 (qemu) python:3.15-slim | W5 | the same wheel, `wheel_checks.py rpy2` | pass, as above with python 3.15 | - |
| omicron (osx-arm64) | W1 | the 73676a7 macos-latest wheel, `frontend-link-check.R /usr/bin/cc`, then W1's rule | F26 | - |
| omicron (osx-arm64) | W1-W6, W9-W11 | `-e minimal build`, `verify-tree`, `unpack-toolchain` (D14), `verify-toolchain`, `recommended`, `verify-recommended`, `-e wheel wheel`, `wheel-test` (python 3.15.2) | pass (34 ok lines): six `macosx_13_0_arm64` wheels; `osx-arm64-zig`; 15 finder lines; recommended; front end through rzig and Apple clang; extras cmake 4.4.5 through Rprofile.site; rpy2 ABI from the sdist; rpy2 API with `/usr/bin/cc`, `memoryview` `[1, 2, 3]`; TLS skipped (connection timed out, F32) | 0b512c3435b4 |
| omicron (osx-arm64) | W5, W10 | python 3.12 (pixi exec), PyPI's universal2 rpy2-rinterface 3.6.7 offline: `wheel_checks.py rpy2`, then the same venv activated, with `R_HOME` set, and with `r_zig.pth` removed; the front end through pkgconf's `libR.pc` and Apple clang | pass: binary wheel, ABI on the wheel's R, 55 in all three; the control fails (`Unable to determine R_HOME`); pkg-config front end prints 55 | - |
| omicron Rosetta (osx-64) | W1 | the 73676a7 macos-15-intel wheel, as the arm64 row | F26 | - |
| omicron Rosetta (osx-64) | W1-W6, W9-W11 | the arm64 chain on the osx-64 copy (`platforms = ["osx-64"]`, not `--locked`), under `arch -x86_64` | pass (34 ok lines): six `macosx_13_0_x86_64` wheels, `osx-64-zig`, rpy2 ABI and API | 2e427729892b (the copy's own lock) |
| omicron Rosetta (osx-64) | W5, W10 | as the arm64 python 3.12 and pkgconf row | pass (the control fails with `r_home is None`) | - |
| delta | all | final tree after F33: `zig fmt --check`, `actionlint` (build.yaml, build-r.yaml), `shellcheck -S warning`, `pyflakes`, `bash -n`, `pixi lock --check` | clean; shellcheck's warnings only on lines 73676a7 has (wheel-test.sh:573, verify-tree.sh:214, 679, 979, 1168); lock unchanged | 0b512c3435b4 |
| CI only | W1-W6, W12 | linux-aarch64 and win-arm64 with build-15 wheels (minimal legs), stress (a Makevars using `$(LIBS)`) | not run here | - |

### Review fixes (2026-11-30)

Sources: this worktree after the review's edits (R1, R3, R5); logs:
b15/lanes/wheel/test-logs/review/.

| host | item | command | result | lock |
|---|---|---|---|---|
| kappa (win-64) | R3, R1 | light run (D18, no heavy job): 73676a7's r-zig and r-zig-compilers wheels, `gcc.exe --rzig-check` with the W12 block's environment, 73676a7's rzig then the build-15 rzig cross-built on delta; `wheel_checks.rpy2` with the three pins (pixi exec python 3.15.2) | pass: the assertion fails on 73676a7's rzig (exit 127, no zig) and passes on the new one (F40); rpy2 from the sdist in ABI mode, `R_HOME` set (a registry R), 55, the package loads | - (pixi exec) |
| delta | R1, R3, R5 | `pixi lock --check`; `-e minimal build`, `verify-tree`, `toolchain`, `verify-toolchain`, `recommended`, `verify-recommended` (all with `R_LIBS_USER=NULL`, D13); `-e wheel wheel`; `wheel-test` | pass 10:01-10:10: `LIBS = -lrt -ldl -lm`; the 15 recommended packages; six `.post14` wheels; every wheel-test block, rpy2 with the three pins; host cc, pkg-config and rpy2-api noted (no compiler on delta) | 0b512c3435b4 |
| delta | R3 (main.zig) | `-e minimal rzig-test` with conda-forge zig and with `ZIG_BIN` = `fetch-zig`'s upstream 0.17.1 | pass both: 251/251 unit tests, fetch tests 5/5, check-test, link-objects-test | 0b512c3435b4 |
| delta | R5 | `-e wheel wheel` again with the final description; `twine check --strict` (7.0.0) and every Classifier in trove-classifiers (pixi exec) | pass, no unknown classifier; r-zig's METADATA has the `R_HOME` sentence | 0b512c3435b4 |
| delta docker python:3.12 (gcc 14.2, pkg-config 1.8.1) | R6, R1 | `CI=true pixi run --locked -e wheel wheel-test` with pixi's python 3.15.2 (D17) | pass (F42) | 0b512c3435b4 |
| delta docker python:3.12 | R5 | rpy2 API with pip: not activated, activated, `R_HOME` set; python 3.12 (pip 25.0.1) and pixi's 3.15.2 (pip 26.2.2) | F41 | - and 0b512c3435b4 |
| kappa (win-64) | all, R1, R3 | the whole chain under the heavy lock (10:17-10:47) | pass (F43) | 0b512c3435b4 |
| delta | all | final tree: `zig fmt --check` (build.zig, find_zig.zig, groups.zig, main.zig), `pyflakes` (exit 0), `py_compile`, `bash -n`, `actionlint` (build.yaml, build-r.yaml), `shellcheck -S warning`, `pixi lock --check` | clean; shellcheck warns only on lines 73676a7 has (wheel-test.sh:573, verify-tree.sh:214, 679, 979, 1168); lock 0b512c3435b4 unchanged | 0b512c3435b4 |
| delta, kappa, omicron | - | remote scratch | deleted: delta ~/rz/b15-wheel, kappa C:\Users\admin\rz-b15-wheel (and this lane's heavy lock), omicron had none left | - |

## Review (2026-11-30)

An independent review of `git diff 73676a7` and the new files reported one
medium and five low items. Each was checked against the code first.

| id | severity | verdict | done | evidence |
|---|---|---|---|---|
| R1 | medium | confirmed: `rpy2==3.6.9` pins a metapackage with open lower bounds | fixed: wheel_checks.py pins rpy2, rpy2-rinterface and rpy2-robjects in one pip call; D9 and the comment corrected | F39 |
| R2 | low | confirmed for this worktree's release.yaml (73676a7's: four names, `for n in r_zig_compilers r_zig_build_tools r_zig_toolchain`; no tag against version) | no change here: release.yaml is lane release's (DECISIONS: SR3). Its worktree already checks it: wt/b15-release `scripts/release-assets.py` (the six names by default, the tag `v<R>-<N>` against the checkout's R version and recipe number, every wheel `<R>.post<N>`, no build tag). HANDOFFS.md 3 says so | read of wt/b15-release, 2026-11-30 |
| R3 | low | confirmed: the W12 block checked only `rzig build: tier 1`; two texts named `python3` alone | fixed: wheel-test-windows.py asserts that rzig's compilers check in that block's environment found `<venv>/Scripts/python.exe -m ziglang`; make-wheel.py's Renviron.site comment and rzig main.zig's doc comment name Windows' `python`. The no-zig text (`groups.no_zig`, its test, verify-bundle.sh's matcher): lane rzig, whose RV4 rewrites them (D15, HANDOFFS.md 5) | F40 |
| R4 | low | confirmed as an integration item: the texts match 73676a7's toolchain trees, which this lane builds against (F8, F37); they become wrong when lane native's ND-1/ND-10 and WD11 land | HANDOFFS.md 1 had every Windows edit; HANDOFFS.md 2 now also lists the unix summary (`metadata()`) and every other text that names GNU make alone (D16) | make-wheel.py `metadata()`, `DESCRIPTIONS` |
| R5 | low | confirmed: `_rpy2.py`'s setuptools branch acts only when `RPY2_CFFI_MODE` is unset and never sets `R_HOME` | fixed: r-zig's description says to install with `R_HOME` set to `r_zig.r_home()`'s output; wheel_checks.py's comment gives the measured reason | F41 |
| R6 | low | confirmed: the combination had never run | run (D17): passes | F42 |

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-wheel) put this lane fourth, after lanes rzig (series 002-013),
recipe (014-019) and native (020-024). Series 025-029 and 031 are this
lane's six commits, with COMMITS.md's messages; series 030 lands lane
native's ND-10 patch and this lane's HANDOFFS.md §2 between them.

- **V (gamma).** COMMITS.md's staging commands, run into a lane index
  from 73676a7 (no commit), give six trees; the last equals the
  worktree's files. No pixi.lock change (0b512c3435b4).
- **V (gamma).** Only commit 1 met an earlier lane: build.zig's
  `makeconfLibs` goes in after `makeconfValue`, whose next function's
  comment lane rzig reworded (vendor-libs.sh is gone); the three-way
  apply merged it with no conflict. Commits 2 to 5 applied cleanly; 026
  and 029 equal this lane's patches byte for byte. Lane rzig's
  make-wheel.py docstring line (build.zig's vendor step) stays.
- **Not done here, now done (series 030).** D11 and review R4 (ND-10's
  make-wheel.py and wheel-test-windows.py edits, and every text that named
  GNU make alone): lane native's b15/lanes/native/ND-10-wheel.patch,
  turned into a git patch on this lane's last tree and applied three-way,
  with no conflict. D12 (W3's unix zip check): HANDOFFS.md §2's block, as
  written, in wheel-test.sh after the make check, and the script's header
  names it.
- **F28 closed by lane rzig (V, delta).** Series 008 gives the bootstrap
  R only R's own library. This merge's minimal build ran with
  `~/.local/share/R/linux-64-zig/4.6` present and `R_LIBS_USER` unset,
  and verify-tree passed; D13's `R_LIBS_USER=NULL` is no longer needed.
- **V (delta, lock 0b512c3435b4 before and after).** On the merged tree:
  `zig fmt --check` (build.zig, find_zig.zig, main.zig, groups.zig;
  0.17.1); `bash -n` and shellcheck 0.11.0 of verify-tree.sh and
  wheel-test.sh (the same 7 warnings as series 024, all on 73676a7's
  lines); `py_compile` and pyflakes of the five .py files (clean); the
  two workflows parse and actionlint 1.7.12 passes; frontend-link-check.R
  parses; `pixi run fetch` ("Applied the 17 patches"); `zig build -l` for
  slim and minimal (8 steps); `rzig-test` with conda-forge zig and with
  `fetch-zig`'s upstream 0.17.1: 253/253 each, fetch 12/12, bootgate 5/5,
  vendor 4/4, check-test.sh 68 passed.
- **V (delta, linux-64).** `-e minimal build`, `verify-tree` (`LIBS =
  -lrt -ldl -lm`), `toolchain` (`usr/ (make (built), zip (built))`),
  `verify-toolchain`, `recommended`, `verify-recommended`, `-e wheel
  wheel` (six `4.6.2.post14` manylinux_2_17_x86_64 wheels), a contents
  check (every `==` pin; no toolchain `etc/` in any wheel;
  r-zig-build-tools holds usr/bin/make and usr/bin/zip, `License:
  GPL-3.0-or-later AND Info-ZIP`, `Summary: ... GNU make and zip`, its
  description names Info-ZIP zip and no MSYS2; r-zig-toolchain's says
  GNU make and zip), `twine check --strict` (6 PASSED), `wheel-test`:
  every block, the new one `ok: utils::zip() with
  <venv>/.../r_zig/R/lib/R/bin/toolchain/usr/bin/zip`; the host-compiler
  front ends and rpy2-api noted (no compiler on delta), as before.
- Not run here: Windows and macOS. ND-10's Windows block in
  wheel-test-windows.py (busybox's `uname`, gawk, no MSYS DLL) and
  `windows_tags()` over R and the native build tools first run in the
  test stage after integration (kappa) or CI's minimal legs.
- Open items of this lane, with owners, are in MERGE-LOG.md, "Deferred
  to Fixups" (merge-wheel): D15's Windows no-zig text, W11's tree part,
  the release items of HANDOFFS.md §3, DOCS-HANDOFF.md.
- **D15 done (fixups).** `groups.no_zig` names `python3 or python -m
  ziglang` on Windows and `python3 -m ziglang` elsewhere (HANDOFFS.md 5's
  string); groups.zig's `test report` builds its expectation the same
  way, and verify-bundle.sh's `no_zig_line` takes the Windows words when
  `OS=windows`. check.zig and pkgbuild.zig use `groups.no_zig` by name.
  The checks are in MERGE-LOG.md, section "fixups". V: rzig-test 258/258
  with both zigs (delta); on kappa `gcc.exe --rzig-check` of the slim
  tree with PATH = System32 and ZIG_BIN=C:/nonexistent/zig.exe exits 127
  with `zig-cc: no zig (ZIG_BIN, R_ZIG_TOOLCHAIN_ENV's bin,
  R_HOME/bin/toolchain/zig, the environment's bin, PATH, python3 or
  python -m ziglang)`, and verify-package's no-zig scenario passes there
  with the Windows `no_zig_line`.
- **W11's tree part: not taken at integration (fixups).** The reason is
  in b15-release's record (Integration); D6 holds: the wheels carry
  r-zig's and zig's texts from make-wheel. Lane docs' next-wave list.
- **W11's tree part, done in the final wave (2026-12-01, the user's
  decision 4 a).** installBase writes share/licenses/{r-zig,zig}: the
  repository's LICENSE and the texts of the zig that built R, at the
  paths make-wheel gives them (`zig/LICENSE`, `zig/lib/...`). D6 holds,
  with no change to make-wheel.py but a comment: the r-zig wheel gets
  each text once (write_wheel's dedupe of a path given twice with one
  content). Record and checks: b15-release's PLAN.md, "Final wave".

## Handoffs (lanes/wheel/)

- `PYPI-NAMES.md`: the six PyPI names, versions and tags (lane release).
- `DOCS-HANDOFF.md`: README, repo/README.md, RELEASE.md and
  devdocs/README.md text (lane docs).
- `HANDOFFS.md`: ND-10's make-wheel.py and wheel-test-windows.py edits
  (integration with lane native), WD11's unix zip check, W11's
  installBase part and release.yaml's set and version checks (lane
  release), the optional `frontend-link-check.R` calls (verify-bundle.sh,
  recipe/test-compilers.R), the Windows no-zig text for lane rzig (D15),
  F28's base.rdx fix (lane rzig or the integration).
- `COMMITS.md`: the proposed commit split.

## Not done (with the reason)

- ND-10's make-wheel.py and wheel-test-windows.py edits for the native
  Windows build tools (D11): not this lane's item; listed in
  lanes/wheel/HANDOFFS.md for the integration with lane native.
- W3's unix zip check (D12): waits for lane native's WD11 (Info-ZIP zip
  on linux and macOS); the lines are in HANDOFFS.md.
- W11's tree part (installBase writes share/licenses/{r-zig,zig} for the
  standalone base archive): lane release's file order (CRITIC 1.3/1.5);
  the wheels carry the texts from make-wheel already (D6). Done in the
  final wave (Integration, above).
- W7's README, repo/README.md, RELEASE.md and devdocs/README.md text:
  lane docs integrates them (DOC-7, DOC-12); the text is in
  lanes/wheel/DOCS-HANDOFF.md. release.yaml's notes and set check: lane
  release (HANDOFFS.md 3).
- W5's other front ends: pipx and Poetry not run. pixi
  `[pypi-dependencies]` (F30) and `python -m build` (F34) ran in the
  test stage.
- W1's conda-package run: done in the test stage (F29). The stress suite
  is still the check for a package Makevars that used `$(LIBS)` (CI,
  build-15 wave).
- linux-aarch64 and win-arm64 with the build-15 wheels: CI only (the
  minimal legs of the build-15 wave); linux-aarch64 ran on the baseline
  wheel under qemu (F16, F27).
- The test stage's kappa chain: not run then (F38); run in the review
  stage with the final code (F43).
- Review R3's no-zig text (`groups.no_zig` on Windows, its test,
  verify-bundle.sh's matcher): lane rzig's (D15, HANDOFFS.md 5).
- Review R2 (release.yaml's six names and tag check): lane release's
  file; its worktree already has it (Review table).
- Review R4 (the build-tools wheel's texts under ND-D1 a and WD11): the
  integration, with HANDOFFS.md 1 and 2 (D16).

## The wheel tests and pip's cache (host chains round 2, C-10; 2026-12-03)

- **F44 (V) The wheel tests wrote the user's pip cache.** wheel-test.sh's
  `pip_` and wheel-test-windows.py's `pip()` run pip with the caller's
  environment, so pip used its default cache, the user's: in round 2's
  host chains omega got a new ~/.cache/pip in wheel-test's window (44
  entries), the delta VM %LOCALAPPDATA%\pip, kappa two entries
  (b15/final/chains-r2-consolidated/mergelog-r2.md, C-10; b15
  DECISIONS.md, KAPPA-C). The test's own R runs (`run_with`, `env -i`)
  and wheel_checks.py's calls already had a home in the test's
  directory; wheel_checks.py passes `PIP_*` through.
- **D19 (where the wheel tests' pip caches, F44).** (a) `PIP_CACHE_DIR`
  in the test's temporary directory, removed with it, unless the caller
  set one; (b) `--no-cache-dir` on every pip call; (c) a scratch HOME
  for the whole test. Took (a): one line per test; within one run pip
  keeps its cache, so the second venv's ziglang (about 100 MB) can come
  from it as before (I); a caller's own cache setting still wins. (b)
  drops that reuse, (c) also moves pixi's and R's per-user files. Each
  test is on its own OS (unix, Windows). Default, 2026-12-03.
- **Checked (V, omega, b15/fixround-r4/omega/wheel.log).** CI round 3's
  six linux-64 wheels (build-r 47158556967, `r-zig-wheel-ubuntu-latest`),
  `pixi run --locked -e wheel`, each run with its own empty HOME:
  6db481e's wheel-test.sh passed and left 12 files in HOME/.cache/pip;
  the new one passed and left no file under HOME, and no wheel-test
  directory in TMPDIR. The tested copy differs from the committed one
  in its comment only. Again with the committed files (2026-12-04,
  b15/fixround-r4/topics/stress/omega/ev/wheel.log): passed, no file
  under HOME.
- **Checked on Windows (V, the win11-arm VM,
  b15/fixround-r4/topics/stress/vm/logs/run.status, wheel.log).** CI
  round 3's six win-arm64 wheels (`r-zig-wheel-windows-11-arm`),
  `pixi run --locked -e wheel wheel-test` (wheel-test-windows.py):
  passed; %LOCALAPPDATA%\pip absent before and after the run, and
  nothing left in the run's TMP. win-64 not run (I).
