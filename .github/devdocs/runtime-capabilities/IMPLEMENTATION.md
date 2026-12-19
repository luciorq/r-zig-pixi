# One R: the implementation record

The user's instruction of 2026-12-17: "Implement everything. Make no
mistake. Get it ready for release." This file is the state of that work:
what is done, what is checked and where, and what waits. PLAN.md has the
design, its findings (RC-F..) and the decisions (RC-D..).

Work happens in this worktree, on top of `main` (292dd90) and the plan's
commits. The user makes every commit; the command block is at the end of
the session's last message.

## Stages

| # | stage | state (2026-12-18) |
|---|---|---|
| 1 | build.zig: one feature set per target (`targetFeatures`), no `Variant`, no `-Dvariant`, no `-Dtcltk`; config directories one per target; patch 0028 | done |
| 2 | pixi.toml: one R environment (`default`), `openblas`, `pkg`, `wheel`, `stress`; tasks `verify-addons`, `wheel-omp-test`; relock | done |
| 3 | scripts: env.sh (`$ADDONS`, `addon_files`, `addon_check`), verify-tree, smoke, contract, parity, hermetic, compile-tree; new `verify-addons.sh` | done |
| 4 | the add-on table `zigbuild/addons.tsv` and its reader `zigbuild/tools/addons.zig` | done |
| 5 | recipe: `r-zig-base`, `r-zig-graphics`, `r-zig-translations`, `r-zig-tcltk`, `r-zig`, `r-zig-slim` (compatibility); tests; build number 19 | done |
| 6 | archives (base and one per add-on) and wheels (base and graphics, OpenMP on) | done |
| 7 | workflows | done; first run on GitHub is the user's push |
| 8 | BLAS dispatcher: the OpenBLAS add-on's file | done; the package waits for libs-zig-pixi's zig-openblas (RC-D13) |
| 9 | llvm-openmp `zig_*_6`: Windows test on flang-pixi's CI artifact, then relock | done: the tests on win-64, win-arm64 and linux-64 before the publication (RC-I24, RC-I26, RC-I28), the relock after it (RC-I30) |
| 10 | README, records | done |
| 11 | the checks on six platforms | see Checks |

## The interface (what every file follows)

One R. No variant, no flavor, no `-Dvariant`, no `-Dtcltk`, no
`R_BUILD_VARIANT`, no `full` or `minimal` pixi environment.

**Build.** `pixi run build` (the default environment) builds the one R of
the platform: `build.zig`'s `targetFeatures(os)` (everything on, readline
on unix only). The vendored config is `zigbuild/config/<plat>` (`linux-x86_64`,
`linux-arm64`, `osx-x86_64`, `osx-arm64`, `win`, and `win-common`).
`capabilities()` of the full tree: jpeg, png, tiff, tcltk, cairo, NLS,
ICU, libcurl all TRUE on every OS; `extSoftVersion()["readline"]` is set
on unix.

**pixi environments**: `default` (builds R), `openblas` (the same tree,
checks run with `R_ZIG_BLAS=openblas`), `pkg`, `wheel`, `stress`.
Features: `toolchain`, `r-libs`, `pipeline`, `openblas`, `pkg`, `wheel`,
`stress`.

**Paths** (`scripts/env.sh`; `$VARIANT` and `$FLAVOR` are gone):

| what | was | is |
|---|---|---|
| the R tree, `$PREFIX` | `dist/<flavor>/R-<ver>-zig` | `dist/r/R-<ver>-zig` |
| recommended packages' tree | `dist/recommended/<flavor>/R-<ver>-zig` | `dist/recommended/R-<ver>-zig` |
| the compile tree | `build/compile-tree/<flavor>/R-<ver>-zig` | `build/compile-tree/R-<ver>-zig` |
| object directory | `build/obj-<ver>-<flavor>` | `build/obj-<ver>` |
| toolchain tree | `dist/toolchain/R-<ver>-zig` | the same |
| runtime manifest | `build/runtime/<flavor>/RUNTIME.json` | `build/runtime/RUNTIME.json` |

**Add-ons.** `zigbuild/addons.tsv` is the table: which files of the tree
are the `graphics`, `translations` and `tcltk` add-ons'; every other file
is the base's. `zigbuild/tools/addons.zig` lists them (`names`, `list`,
`check`); `env.sh` has `$ADDONS`, `addon_files [--dirs] <tree> <name>`
(`<name>` an add-on or `base`) and `addon_check <tree>`. The licence
texts follow the files (the rule is in the table's header).

| add-on | unix | Windows | capabilities without it |
|---|---|---|---|
| graphics | `library/grDevices/libs/cairo.so`; tree: `fonts/`, `etc/fonts/` | `library/grDevices/libs<arch>/winCairo.dll`; tree: fonts and their configuration | unix: png, jpeg, tiff, cairo FALSE. Windows: cairo FALSE (png, jpeg, tiff stay TRUE: `grDevices.dll`, RC-D9) |
| translations | `library/translations/` | the same | NLS stays TRUE (RC-D11); R's messages are English |
| tcltk | `library/tcltk/`; tree: Tcl/Tk's libraries and scripts in `lib/` | `library/tcltk/`; tree: `R_HOME/Tcl` | tcltk FALSE |

A device that needs the missing module stops with
"png() needs R's cairo graphics module, which is not installed (r-zig-graphics)"
(patch 0028); `pdf()` and `postscript()` always work.

**Standalone archives** (`scripts/package-standalone.sh`, in `dist/`):

| archive | holds |
|---|---|
| `R-<ver>-<plat>.<ext>` | the base: the tree without the add-ons' files |
| `R-<ver>-<plat>-<addon>.<ext>` | one per add-on (`graphics`, `translations`, `tcltk`), unpacked over the base |
| `R-<ver>-<plat>-recommended.<ext>` | R's recommended packages |
| `R-<ver>-<plat>-<group>.<ext>` | the toolchain groups, as before |

`<ext>` is `tar.gz`, `zip` on Windows; the compilers group stays `tar.xz`.
Until build 19 the base was `R-<ver>-<flavor>-<plat>.<ext>` and the
recommended archive `R-<ver>-<flavor>-<plat>-recommended.<ext>`.

**Conda packages** (`recipe/recipe.yaml`, one build):

| package | files | depends on |
|---|---|---|
| `r-zig-base` | the base | the zig-* libraries packages compile against, llvm-openmp |
| `r-zig-graphics` | the cairo module | base (exact), the fonts, the cairo stack's zig-* libraries |
| `r-zig-translations` | `library/translations` | base (exact) |
| `r-zig-tcltk` | `library/tcltk` | base (exact), tk 8.6 |
| `r-zig` | none | base and the three add-ons (exact) |
| `r-zig-slim` | none (compatibility) | base and graphics (exact) |
| `r-zig-compilers`, `r-zig-build-tools`, `r-zig-extras`, `r-zig-toolchain`, `r-zig-recommended` | as before | base (exact) |

**Wheels**: one `r-zig` wheel per platform, the base and graphics
(RC-D8): the tree without the files of the translations and tcltk
archives. OpenMP on, on every OS. No `WHEEL_VARIANT`.

**Licence**: the base on unix has GNU readline inside libR, so it is
`GPL-3.0-only` there (RC-D7); Windows' base has no readline and keeps R's
`GPL-2.0-only OR GPL-3.0-only`.

**CI legs**: `default` on six platforms and `openblas` on five; no `full`
or `minimal` leg.

**The vendored configs after a fresh capture** (RC-I9). `pixi run
configure` and `gen-subst.sh` (gen-config.yaml runs both) give a set
that the build refuses (`checkConfigFeatures`, `contract.zig`), because
configure cannot see the static zig-* libraries. These keys are then set
by hand, as in the set in the repository (compare with `diff -r`):

| file | keys |
|---|---|
| `config.h` | `CC_VER`, `FC_VER` as the placeholders `@CC_VER@`, `@FC_VER@`; defined: `HAVE_PNG`, `HAVE_TIFF`, `HAVE_TIFFIO_H`, `HAVE_WORKING_CAIRO`, `HAVE_WORKING_X11_CAIRO`, `HAVE_PANGOCAIRO`, `HAVE_CAIRO_PDF`, `HAVE_CAIRO_PS`, `HAVE_CAIRO_SVG` |
| `subst.txt` | `CC_VER`, `FC_VER` (placeholders); `PAPERCONF="false"`; `LIBS` and `LIBS_PKGS`, `CURL_LIBS` and `CURL_CPPFLAGS`, `BITMAP_LIBS` and `BITMAP_CPPFLAGS`, `CAIRO_LIBS` and `CAIRO_CPPFLAGS`, `CAIROX11_LIBS` and `CAIROX11_CPPFLAGS` (the zig-libs directory and each library's static closure); `BUILD_DEVCAIRO_TRUE=""`, `BUILD_DEVCAIRO_FALSE="#"`; `READLINE_LIBS="-lreadline -lncursesw "`; macOS: `LIBINTL="-framework CoreFoundation"` |

## Decisions taken while implementing

Every row is a default of this session under the user's instruction of
2026-12-17 ("Implement everything ... If you have any doubt test
possibilities until you find the one that aligns better with our goals"),
except where "user" is named. Each can be changed before the release.

| id | question | options | chosen, and why | who, date |
|---|---|---|---|---|
| RC-D12 | how R takes OpenBLAS | (a) the add-on's file beside libRblas; (b) the variable only; (c) a text file | (a): a file R finds, as the cairo module | user ("all recommended"), 2026-12-17 |
| RC-D13 | which OpenBLAS is in the add-on | (a) zig-openblas when it is built; (b) conda-forge's now | (a): the dispatcher change ships now, the package when libs-zig-pixi has the library | user, 2026-12-17 |
| RC-D14 | which zig-* run dependencies the base keeps | (a) the cairo stack's (cairo, pango, harfbuzz, fontconfig, freetype, glib), libjpeg, libtiff and the fonts go to `r-zig-graphics`, the rest stay; (b) all stay in the base | (a): the base is what an install without graphics needs; packages that draw (ragg, Cairo, jpeg, tiff) need `r-zig-graphics` (or `r-zig`) in the env to compile | session, 2026-12-18 |
| RC-D15 | what `r-zig` brings | (a) base + graphics + translations + tcltk; (b) also the recommended packages; (c) also the toolchain | (a): RC-D6's text; the recommended packages and the toolchain stay opt-in, as they were for r-zig-slim | session, 2026-12-18; the user, 2026-12-18: "No recommended in the r-zig meta package" |
| RC-D16 | the tree's directory and the variables | (a) `dist/r/R-<ver>-zig`, `$VARIANT` and `$FLAVOR` removed; (b) keep `dist/slim` | (a): no name of a variant is left to mislead | session, 2026-12-17 |
| RC-D17 | how the split is stated | (a) one table, `zigbuild/addons.tsv`, read by one tool for archives, checks and wheels, and the conda packages held to it after the build; (b) derived from the link closure; (c) lists in each script | (a): one place, checked on every platform against the real tree (`addon_check`), simple to read and to extend with an add-on | session, 2026-12-17 |
| RC-D18 | one test per add-on for every channel | (a) the recipe's `test-base.R`, `test-graphics.R`, `test-translations.R`, `test-tcltk.R`, `test-all.R` also run on the tree (`verify-addons`) and in `conda-consume`; (b) separate tests per channel | (a): one statement of what an add-on does | session, 2026-12-18 |
| RC-D19 | gettext package in the envs | (a) dropped everywhere (linux: glibc's; macOS and Windows: R's own `src/extra/intl`); (b) kept for msgfmt | (a): R's build compiles no catalog (the `.mo` files are in R's tarball) | session, 2026-12-17 |
| RC-D20 | the wheel's contents and how it gets them | (a) the tree without the members of the translations and tcltk archives (so `pixi run package` first); (b) run the table tool from the wheel env | (a): the wheel env has Python only | session, 2026-12-17 |
| RC-D21 | `wheel-omp-test` where PyPI has no second LLVM or Intel OpenMP | (a) skip with a line (linux aarch64, Windows ARM64); (b) fail | (a): there is nothing to load beside R there | session, 2026-12-18; confirmed by the user, 2026-12-19 |
| RC-D22 | the build number | 19: universe has `_18` since 2026-12-17 (W19-NUM's rule: the number after universe's newest) | | session, 2026-12-18 |
| RC-D23 | `recipe/build.sh`, `scripts/check-minimal.sh`, `scripts/minimal-deny.txt` | removed: the recipe runs `zig build conda` since build 18 on six subdirs (wave 18's condition for deleting build.sh), and build.sh passed `-Dtcltk`, which is gone; the minimal check has no variant to check | | session, 2026-12-18 |
| RC-D24 | patch 0028's macro | a local variable (`bitmap`), not `R_ZIG_BITMAP`: `environ.zig`'s register takes every `R_ZIG_*` name in the patches for an environment variable | | session, 2026-12-18 |
| RC-D25 | macOS `charsetalias.h` | a string in build.zig, not a file in `zigbuild/config/`: the contract allows only the platforms' sets there | | session, 2026-12-18 |
| RC-D26 | the locale the translation checks need on linux CI | (a) a step that makes `en_US.UTF-8` when `locale -a` has not got it (build-r.yaml, build.yaml's conda-package); (b) skip the message check without one; (c) build a locale in the test with localedef | (a): the check stays strict (`cannot_check` is an error in CI), one line, no effect where the image has the locale | session, 2026-12-18 |
| RC-D27 | the packages' run dependency on llvm-openmp once `_6` is published (it was `>=23.1.5 zig_*`, which admits `_5`: code review, 2026-12-18) | (a) `==23.1.5 zig_*_6`, the host pin's spec; (b) keep the floor and say nothing of the build; (c) `[build_number=">=6"]` in brackets | (a): the behaviour the README states (R beside another OpenMP runtime) is `_6`'s, and in a conda env on unix R runs the env's libomp, so the env must hold `_6`. r-zig-compilers already pins flang-rt-zig to one build, which pins this version. (b) leaves `_5` in solved envs; (c) a build number means nothing across versions (23.1.6 `_0`) and not every solver reads brackets in `depends`. A flang-pixi `_7` then needs a new r-zig build, as its flang-rt-zig does today **Changed by the user, 2026-12-19, to (b)**: "it is okay build 5 and previous are going to be pruned from the channel after no one is using it anymore". The three run dependencies (r-zig-base, r-zig-compilers, r-zig-recommended) are `>=23.1.5 zig_*` again, as r-zig-cross-emscripten-wasm32's; the build's host pin stays `==23.1.5 zig_*_6` | session, 2026-12-18; user (b), 2026-12-19 |
| RC-D28 | keeping the old `r-zig-slim` (builds up to 18, which hold R's files) out of an env with `r-zig-base` (code review, 2026-12-18) | (a) `run_constraints` on r-zig-base: `r-zig-slim ==<version> *_<build number>`, written out; (b) `pin_subpackage("r-zig-slim", exact=True)` there; (c) nothing | (a). (b) is a cycle: r-zig-slim pins r-zig-base exactly. (c) lets both install (RC-I27). The number is written twice in the recipe, so `conda-package.sh` checks it against `build.number` before the build | session, 2026-12-18 |
| RC-D29 | `Library/zig-libs` in the Windows base archive and wheel (41.6 of the wheel's 93.6 MiB, compile time only: RC-I22, RC-I29) | (a) leave it in the base for build 19; (b) r-zig carries a copy as its own archive and wheel (`R-<ver>-win-*-libs.zip`, `r-zig-libs`), which r-zig-compilers requires on Windows; (c) ship nothing, rzig downloads libs-zig-pixi's `zig-*` packages from universe on first need; (d) ship nothing, the user installs the `zig-*` packages with pixi and sets `R_ZIG_EXTRA_ENV` | (a) now, (c) later. The user first chose (b), then asked whether the files are not libs-zig-pixi's packages already: they are (the tree's SOURCES names each package's URL and sha256; conda installs them as packages and copies nothing), so (b) would publish the same files a second time. (c) waits for rzig's tooling (Future work). Nothing was changed for (b) | the user, 2026-12-18 |
| RC-D30 | what the WebAssembly target (wave 19 stage 11, PR #87, merged into main on 2026-12-18 before this branch) is in one R. It was built on the variants: its conda package was `r-zig-slim` for the emscripten-wasm32 subdir, with the linux-64 `r-zig-slim` as its host R, `-Dvariant` refused for it, and its R and cross R carried the host's tcltk R files and message catalogs | (a) the wasm subdir publishes `r-zig-base` alone, and the cross package requires the linux-64 `r-zig-base`; the wasm R and the cross R have no add-on file; (b) keep the name `r-zig-slim` there, a package with files under a name that is an empty package on the six platforms; (c) `r-zig-base` and an empty `r-zig-slim` on the wasm subdir too | **(a)**. The target's config set has no cairo, NLS or Tcl/Tk, so no add-on exists there and the base is the whole R; neither name was ever published for that subdir, so no old name needs keeping. The add-on files are left out by the add-on table (`wasm-tree` reads `zigbuild/addons.tsv`), so the tree is the same from a host that has the add-ons (the standalone tree, the conda staging prefix) and from one that has not (the installed `r-zig-base`), and the cross R links nothing that `r-zig-base` does not bring. The user's rule for the merge (2026-12-18): where the two lanes differ, this lane's decision stands. Replaces S11-D23's package name and S11-D8's "no variant part" wording, nothing else of that lane | session, 2026-12-18; confirmed by the user, 2026-12-18 (answer "a" to the menu a/b/c) |
| RC-D31 | where the OpenBLAS add-on's file comes from in the one tree (PR after #88 and #89; the user, 2026-12-19: "fold both in the next PR on top of the new main", zig-cmake and zig-openblas) | (a) zig-openblas is in every build env (`r-libs`), `build.zig` copies its one shared library beside libRblas on every channel, and the add-on table cuts it out of the base (`openblas` rows, scope `all`); (b) only an `openblas` env has zig-openblas and only its tree has the file; (c) the packaging steps fetch the file apart from the build | **(a)**: it is the session's design, one R built with everything and cut by `zigbuild/addons.tsv`. With (b) the default legs' tree, the one that is packaged, would have no add-on to cut, and (c) is a second way to make an add-on. What follows from (a): the built tree's R takes OpenBLAS when `R_ZIG_BLAS` is not set, so each env says which BLAS its checks are for: `refblas` (`R_ZIG_BLAS=r`; the default, pkg, stress and wasm envs: what the base alone has) and `openblas` (`R_ZIG_BLAS=openblas`: the keyword takes the add-on's file first). The case with no variable is checked by `verify-addons` (the base alone, then the add-on over it, `recipe/test-openblas.R`), `verify-package`'s `addon.R` and `conda-consume` (`pixi add` and `pixi remove` of r-zig-openblas) | session, 2026-12-19; confirmed by the user the same day (their answers "1 - a", "2 - a") |
| RC-D32 | which packages carry OpenBLAS | (a) conda `r-zig-openblas` and the standalone archive `R-<ver>-<platform>-openblas`, not in `r-zig`, no wheel; (b) also in `r-zig`; (c) also a wheel | **(a)**. Not in `r-zig`: RC-D15 names its three add-ons, and an optimized BLAS changes results in the last bits, so it is asked for by name. No wheel: the library is 22 to 26 MB a platform (6 MB on osx-arm64) and the win_amd64 wheel is at 93.6 of PyPI's 100 MiB; the wheel's R keeps the reference BLAS and `R_ZIG_BLAS=<path>` | session, 2026-12-19; confirmed by the user the same day (their answers "1 - a", "2 - a") |
| RC-D33 | the Windows ARM64 refusal of `R_ZIG_BLAS=openblas` | (a) the add-on's file is taken there as everywhere (the dispatcher already looked for it first); any other OpenBLAS stays refused, with a message that names r-zig-openblas; (b) take any OpenBLAS there | **(a)**: what failed R's `make check` there was conda-forge's library with its generic ARMV8 kernels (N15-21), and that has not changed; zig-openblas reads the CPU id. The openblas env and CI leg now exist on win-arm64 (`zigbuild/tools/platforms.zig`'s two exceptions removed) | session, 2026-12-19; confirmed by the user, 2026-12-19 (RC-I46) |
| RC-D34 | the Windows base's `zig-libs` copy now that zig-openblas and zig-cmake are in the env | (a) leave their files out (their conda-meta `files`), so the base is what it was plus zig-libarchive and zig-lz4, which zig-cmake depends on; (b) copy everything | **(a)**: 57 MB of OpenBLAS (a static archive and the DLL) and 30 MB of cmake that no package build of the base needs; the add-on has the DLL and the extras group the cmake. zig-libarchive and zig-lz4 stay: they are libraries a package can link (CRAN's archive), as the other zig-* archives there **Changed by the user, 2026-12-19, to: leave zig-libarchive and zig-lz4 out too** ("leave them out ... if they are really just cmake build dependencies remove them now"; the general fix is the backlog's libs-on-demand). They are: in the default env of this lock nothing but zig-cmake depends on zig-libarchive, and nothing but zig-libarchive on zig-lz4 (zig-arrow, which also names zig-lz4, is the stress env's), and cmake is linked statically. `build.zig` `not_the_bases` names the four packages. Measured on win-64 after it (RC-I39) | session, 2026-12-19; user (leave out), 2026-12-19 |
| RC-D35 | `openblas-zen-check` and CI's Windows x64 crash diagnostics | (a) the diagnostics step goes (its own comment tied it to the win-64 pin of conda-forge's OpenBLAS, which is gone); the tool stays, with a note that it is for conda-forge's DLL and is no verdict on zig-openblas' (it says "keep" there: #6027 keeps the vendor compare it looks for); (b) remove the tool too; (c) teach the tool #6027's shape | **(a)**: nothing in the tree needs a verdict on zig-openblas' DLL any more (libs applies the fixes and tests them), and a user can still read conda-forge's DLL with it | session, 2026-12-19; confirmed by the user, 2026-12-19 |
| RC-D36 | cmake of the standalone tree (wave 19 W19-CM) | (a) Kitware's archives, cmake alone at GLIBC 2.28 on linux-aarch64 (build 18); (d) libs-zig-pixi's zig-cmake, copied from the env as flang and OpenMP are | **(d)**, the user's 2026-12-19 instruction. conda keeps conda-forge's cmake (r-zig-extras) and the wheels PyPI's, as decided before. `cmake/SOURCES` names zig-cmake and, as `linked:` lines, every static archive of its zig-* dependency closure, each with its licence texts (a superset: only libs' build knows which the linker took) | user, 2026-12-19 |

## Findings

V = verified here (where), I = inferred.

| id | finding | evidence |
|---|---|---|
| RC-I1 | V | One build gives every capability on linux-64: `capabilities()` jpeg, png, tiff, tcltk, NLS, cairo, ICU, libcurl TRUE; readline 8.3 in libR; 2375 files, 104 MB | omega `~/rz/one-r`, `pixi run --locked build`, 2026-12-17/18 |
| RC-I2 | V | The table splits that tree into base 1402 files, graphics 35, translations 487, tcltk 451; every file is in exactly one list; each add-on gets the licence directories of what only it links | `addons check` and `list`, `verify-addons` step 1 |
| RC-I3 | V | The base alone runs with an empty environment (`env -i`): cairo, png, jpeg, tiff and tcltk FALSE, NLS TRUE; `pdf()` draws; every cairo device stops with the error naming r-zig-graphics; its `lib/` has no shared library but libomp | `verify-addons` step 2, linux-64, osx-arm64, osx-64 |
| RC-I4 | V | Each add-on over the base passes its test and can be taken away again; an add-on's own directories must go with its files (an empty `library/tcltk` is still a package to `system.file()`) | `verify-addons` step 3; first run failed on that, fixed in `take()` |
| RC-I5 | V | In one running R session the files of graphics arrive, are taken away and arrive again, and `capabilities()` follows each time; then png, jpeg, tiff, svg and cairo_pdf draw; tcltk arrives and `library(tcltk)` runs Tcl 8.6.13; translations are there for the next session | `verify-addons` step 4 (`scripts/verify-addons.R`), linux-64, osx-arm64, osx-64 |
| RC-I6 | V | gettext ignores `LANGUAGE` in the C locale, and glibc's also in C.UTF-8: the translations test needs a UTF-8 locale of another name (`locale -a`). `test-translations.R` and `verify-bundle.sh` pick one; a machine with none cannot check messages | the archives agent's run with R 4.5.3 on gamma; omega has en_US.UTF-8 |
| RC-I7 | V | On unix `grSoftVersion()`'s libpng, jpeg and libtiff are empty in every r-zig build: they are the X11 module's answers, and r-zig builds no X11 module | `test-graphics.R` on omega |
| RC-I8 | V | MSYS turns the argument `/x64` into a Windows path before zig gets it: `--r-arch` is passed without its slash (`$ADDONS_RARCH`) | win2025, first `verify-tree`: "no file at Library/lib/R/library/grDevices/libs/D:/a/.../Library/x64/winCairo.dll" |
| RC-I9 | V | A fresh configure capture in the one-R env does not give the vendored set on linux-x86_64: it finds no cairo, png or tiff and conda paths for curl and the base libraries (92 diff lines), because configure does not see libs-zig-pixi's static archives. The vendored sets have been captures plus hand edits since build 17 (zig-libs); this change adds READLINE_LIBS, BITMAP_LIBS and macOS's LIBINTL to those edits. `contract.zig` holds every set to the feature table | omega `~/rz/one-r/cap`: `pixi run configure`, `gen-subst.sh`, `diff -r` |
| RC-I10 | V | `platforms.zig` cut a config directory's name at its last `-` (the variant); with one set per platform that made `linux-x86_64` into `linux`. It reads the whole name now; two exceptions changed (gen-config has linux-64; build-full is the openblas legs, five platforms) | `zig test zigbuild/tools/platforms.zig` |
| RC-I11 | V | macOS's old bash (3.2) fails on `"${a[@]}"` of an empty array under `set -u`: env.sh uses `${a[@]+"${a[@]}"}` | read; env.sh runs under `set -u` |
| RC-I12 | V | A zig 0.17.1 program that writes more to an MSYS2 pipe than the pipe takes at once ends in "reached unreachable code" (`std/Io/Threaded.zig`, `.PENDING => unreachable`, in both the positional and the streaming write): the pipe's handle is overlapped. The base's file list (2645 lines on win-64) is such a write. `addons.zig` writes stdout through kernel32's `WriteFile` on Windows, which waits, as `zigbuild/busybox/cygpath.zig` already does. A fact for a person to report upstream, if they want | win2025: `verify-addons` exit 3 twice (logs a2, a3), exit 0 after the change (a5) |
| RC-I13 | V | R's `system2(env =)` on Windows puts `NAME=value` after the command, which Rscript reads as its script's name: the child prints nothing. `test-translations.R` sets the variables in its own session around the call | win2025: "LANGUAGE=en: ''" (a4), translated messages (a5) |
| RC-I14 | V | glibc 2.43 (Ubuntu 26.04): under `LC_ALL=C.UTF-8 LANGUAGE=de` R's warning is English, under `en_US.UTF-8` German; `C` and `POSIX` English. So a container whose only UTF-8 locale is C's shows R in English with any R, and the linux CI jobs make `en_US.UTF-8` when the image has not got it (RC-D26) | omega, the built tree, `env -i ... LC_ALL=<l> LANGUAGE=de Rscript -e 'log(-1)'` |
| RC-I15 | V | With OpenMP on, configure appends `-fopenmp` to `MAIN_LDFLAGS`, which `R CMD config --ldflags` and `libR.pc` give to a front end that embeds R (rpy2's API mode, RInside, littler). Apple's clang stops there ("unsupported option '-fopenmp'"), and a host gcc links libgomp into the front end, a second OpenMP runtime. The macOS wheel had no OpenMP until build 19, so its test did not see it; the conda and archive R on macOS had the flag since OpenMP was turned on. build.zig now drops R_OPENMP_CFLAGS's words from MAIN_LDFLAGS on every platform: libR links libomp itself, and CRAN's macOS and Windows R have no such flag there | omicron `wheel-test`: "a front end linked with R CMD config through /usr/bin/cc: exit 1"; after the change see Checks |
| RC-I16 | V | A conda package's payload also holds the recipe's test files (`etc/conda/test-files/<package>/0/`), which rattler-build packs: `conda-package.sh`'s split check leaves them and `info/` out | omega `conda-package`: r-zig-graphics has `cairo.so` and `etc/conda/test-files/r-zig-graphics/0/test-graphics.R` |
| RC-I17 | V, seen twice, not reproduced on demand | win2025: `contract`'s first step (`config-parity.sh`, not changed here) stopped making progress at a `make` that had written its recipe's script (`make2192-1.sh`: `echo OBJCFLAGS = ~/inc -I~/x`); 19 minutes later the guest still used 3 CPUs, and every program that lists processes (tasklist, PowerShell's Get-Process and Get-CimInstance, MSYS ps, a new `bash -l`) hung, while cmd's own commands answered. The VM was reset to golden and the same run repeated with the same sources: `contract` passed in 780 s (`config-parity` in about 4 minutes). Not reproduced, so a fault of that guest session; the earlier Windows record (build.yaml's note on an MSYS spawn hang, 2026-09-20) describes the same picture. A second time the same day, in `pkg-parity` (not changed here but for the tree's path): during cli's install with `ZIG_LOCAL_CACHE_DIR` set (about 3 minutes in) the guest stopped: its sshd accepted no session, the taskbar clock stayed at 13:47 for five minutes, the container used 300% CPU, QEMU's monitor said `running` with most virtual CPUs in kernel mode. The guest took the ACPI power button and shut down cleanly; started again without a reset, the same tree's `pkg-parity` passed in 266 s under a monitor (free memory never under 22 GB of 24, 128 to 174 processes). Neither stop left a failed check: both checks pass on the same files. What stops the guest is not known; no memory shortage, no process storm. GitHub's runners are the next evidence (the workflows' step timeouts end such a job) | win2025 logs a5 (hang) and c1 (pass), `dir` of the guest's Temp at 11:37 UTC; c5 (hang), two screenshots 13:51 and 13:52 UTC with the clock at 1:47 PM, `info registers -a` three times, c6 (pass) with the monitor's samples |
| RC-I18 | V | The OpenBLAS add-on's file works on the built tree: with `libopenblas_zig.so.0` beside libRblas (conda-forge's OpenBLAS as a stand-in) `extSoftVersion()[["BLAS"]]` names that file with `R_ZIG_BLAS` unset and with `R_ZIG_BLAS=openblas`; with `R_ZIG_BLAS=r`, and after the file is taken away, it names `libRblas-ref.so`; a path in `R_ZIG_BLAS` is used as before. `crossprod()` gives 4704 each time | omega, `~/rz/one-r/blas-addon.sh`, six cases |
| RC-I19 | V | `wheel-omp-test` fails with the `zig_*_5` libomp, as it must: beside MKL's libiomp5 on linux-64, 0 of 2 load orders passed at first (R first: SIGABRT with Error #15; MKL first: R's region ran on no new thread, which RC-I26 explains and the test no longer counts as a failure). With the test as it is now: 1 of 2 with `_5` (R first aborts), 2 of 2 with `_6` (RC-I26) | omega, `pixi run -e wheel wheel-omp-test`: exit 1 (b11), exit 1 with the corrected test (b16) |
| RC-I20 | V | The Windows wheel's R is `r_zig/R/lib/R`, with no `Library` directory above `lib/R`, so rzig finds no environment of R's own there (`environment.own`). Until build 19 that cost nothing: the wheel's R had no OpenMP. With OpenMP on, a package compiled with `$(SHLIB_OPENMP_CFLAGS)` in the wheel did not get the compilers wheel's `openmp/include` ("omp.h file not found"). rzig's `toolchainOpenmp` now asks, on Windows, for `R_HOME/bin$(R_ARCH)/libomp.dll` from rzig's own place (R_HOME two directories above), the same file as before in the archive and conda layouts | win2025 `wheel-test`: exit 1 at rzigwheelomp (c2); the unit test "Windows: the toolchain's openmp/ with libomp.dll beside R.dll"; after the change see Checks |
| RC-I21 | V | Windows: rattler-build's link check stops r-zig-graphics ("Overlinking against grDevices.dll"): `winCairo.dll` imports `grDevices.dll`, a file of r-zig-base, which the check cannot place, as it cannot place `R.dll`. `**/grDevices.dll` joins the recipe's list of R's own libraries (Windows). The unix module `cairo.so` names no file of the base but libR | win2025 `conda-package` exit 1 (c3); after the change see Checks |
| RC-I22 | V | The `r-zig` wheel for win_amd64 is 93.6 MiB, of PyPI's 100 MiB per file (release-assets.py's limit): it holds `zig-libs`, the static libraries packages compile against, as the Windows base archive does (91.5 MiB). The other platforms' wheels are 45 to 47 MiB. Measured on the built tree (all add-ons in, 258 MiB in 4209 files; gzip -6 per part, as a wheel's deflate): `Library/zig-libs` 41.6 MiB compressed (135 raw: 60 static archives 38.6, headers 2.7; ICU's archives 17.4 of it, `libicudt.a` alone 31.6 raw; OpenSSL 4.7; glib, gio, harfbuzz, cairo, pango 7.3), `lib/R/bin/toolchain` 12.6 (34 raw: the `.exe` tools, about 2.1 MiB each), the rest of R 44.0. linux-64's whole tree is 104 MiB raw and 51.5 compressed, so R itself is the same size on both; the difference is the static libraries and the tool binaries | win2025 `dist/wheel`, 2026-12-18; `dist/r` of the `_6` rerun (g1), omega's for linux |
| RC-I23 | V | The linux-arm VM's `/tmp` is a tmpfs with a quota: `conda-consume`'s six pixi environments under `mktemp -d` ended with "Quota exceeded (os error 122)" while linking tzdata. With `TMPDIR` on the disk the same check passed. A property of that VM (GitHub's runners have `/tmp` on disk); nothing changed in the script | linux-arm VM d1 (exit 1), d2 with `TMPDIR=~/work/one-r/tmp` (exit 0) |
| RC-I24 | V | The Windows two-OpenMP test owed to flang-pixi, win-64, on its CI's package (run 50186966776, artifact `channel-win-64` of 14:53 UTC: `llvm-openmp-23.1.5-zig_2c0d875_6.conda`, sha256 `1cfd1aa9...3b42db30`): 20 of 20 runs end with `RESULT ok`, 5 for each of MKL's `libiomp5md.dll` first, R first, conda-forge's `libomp.dll` (23.1.7, as `libomq.dll`) first, R first; both runtimes loaded in every run. The tested `libomp.dll` (sha256 `f4752166...19d17a8a`) holds no `__KMP_REGISTERED_LIB_` name. R was the published `r-zig-slim` build 18. With `_5` the same test passed 0 of 10 as published (PLAN's record) | win2025, `prototypes/tests/two-openmp-windows.sh /d/a/omp6/w 'zig_*_6' /d/a/omp6/ch64`, 2026-12-18 15:01 UTC |
| RC-I25 | V | win-arm64, the conda build: Matrix failed with "ar: error: Source/ccolamd.o: No such file or directory" (and `Check/cholmod_check.o` in CHOLMOD), the first object of two of its seven SuiteSparse archives. Matrix's Makevars runs `cd <dir> && $(MAKE) clean all` for each, and the recommended build set `MAKEFLAGS=-j<n>`: under -j GNU make updates the goals of one command line at once (a makefile of five lines shows it: `make -j4 clean all` with a `clean` that waits one second deletes the object `all` made and the archive rule fails; without -j it passes). A `clean` that starts late deletes what `all` has compiled. Not from this change: the same lines built every `r-zig-recommended` since build 11, and the same tree's `recommended` task had passed minutes before on that VM. The recommended build now gives rzig its job count (`R_ZIG_JOBS`) and make none, as a plain `R CMD INSTALL` does. Cost: Matrix alone 170 s serial against 46 s with -j104 on omega | win11-arm e1 (`conda-package` exit 1, log lines 983 to 1029 and 1699), the five-line makefile on gamma (GNU make 4.3), omega `mx/times.txt`; after the change see Checks |
| RC-I26 | V | linux-64 with llvm-openmp `zig_*_6` from flang-pixi's CI artifact (run 50186966776, `llvm-openmp-23.1.5-zig_89e26e6_6.conda`), before it is published: a copy of the tree locked to it (a file channel before universe, linux-64 only) builds, and `wheel-omp-test` passes: R first 3 of 3, MKL first 3 of 3, 20 rounds each, two runtime files in each process, clean exits. The first run with `_6` failed the MKL-first order on the test's own check: "R ran its region and the process still has 4 threads". `LD_DEBUG=bindings` shows why: `mkl_rt` loads MKL's threading layer into the global symbol scope, libiomp5 with it, so an R loaded afterwards has `__kmpc_fork_call` of libR.so, stats.so and of its libomp.so itself bound to libiomp5.so. R's regions then run on MKL's runtime and start no thread: ELF's lookup order, the case PLAN records as "libiomp5 loaded RTLD_GLOBAL first" (passing with every libomp). The test now asks whether an OpenMP entry point is in the global scope before R loads and, when so, does not require new threads. `verify-tree` fails in that copy, as it should: `share/licenses/SOURCES` names the file channel's path, which the published package will not | omega `~/rz/one-r/src6`: f2 (lock, build 0; `verify-tree` 1), f5 (`wheel-omp-test` 1), g1 (the bindings), f6 (`wheel-omp-test` 0, `wheel-test` 0); control b16 with `_5`: exit 1, R first aborts |
| RC-I27 | V | Code review, 2026-12-18: r-zig-slim held R's files up to build 18 and r-zig-base holds the same paths now; nothing kept an old r-zig-slim out of an env that gets r-zig-base through an add-on. Shown with build 19's packages as they were, beside universe's (no channel priority, as one channel with both builds): an env whose manifest holds r-zig-slim at `*_18`, then `pixi add r-zig-tcltk`, ends with r-zig-base `_19` and r-zig-slim `_18` both installed, two packages owning `lib/R/bin/exec/R`. With `r-zig-slim = "*"` pixi moved r-zig-slim to `_19` by itself; conda and mamba keep what is installed. r-zig-base now constrains r-zig-slim to its own build (RC-D28). With it the same steps end with one R: held at `*_18`, the solve takes r-zig-tcltk `_18` beside r-zig-slim `_18` (the old R, whole); with `"*"`, r-zig-base, r-zig-graphics, r-zig-slim and r-zig-tcltk all `_19`. One package owns `lib/R/bin/exec/R` in each; `conda-package` and `conda-consume` pass with the constraint (b18) | omega `~/rz/one-r/slim18/`: `before`, `before-pin` (the packages without the constraint), `after`, `after-pin` (with it) |
| RC-I28 | V | The Windows two-OpenMP test, win-arm64, on flang-pixi's cross-built package (run 50186966776, artifact `channel-win-arm64` of 18:50 UTC: `llvm-openmp-23.1.5-zig_6573887_6.conda`, sha256 `fe85d1c5...3b20b038`): 10 of 10 runs end with `RESULT ok`, 5 with conda-forge's `libomp.dll` (23.1.7, as `libomq.dll`) first and 5 with R first; both runtimes loaded in every run. The tested `libomp.dll` (sha256 `f470fc9b...2c1740b0`) holds no `__KMP_REGISTERED_LIB_` name; the script put it in place of the copy r-zig-slim build 18 carries beside R.dll there. No MKL exists for win-arm64. The table went to the flang-pixi session on the user's word (2026-12-18), with win-64's (RC-I24) and linux-64's (RC-I26) | win11-arm VM, `prototypes/tests/two-openmp-windows.sh /c/a/omp6/w 'zig_*_6' /c/a/omp6/cha`, 2026-12-18 18:55 UTC |
| RC-I29 | V | Windows: R runs without `Library/zig-libs` (the user's question, 2026-12-18). The directory holds 979 headers, 75 `.pc` files, 60 static archives, 31 cmake files and one program (`bin/xz.exe`); no DLL. From a copy of the built tree without it (124 MiB of 258), with only Windows' own directories on PATH: `capabilities()` as with it (jpeg, png, tiff, tcltk, cairo, ICU, libcurl TRUE), ICU collation, `png(type = "cairo")`, `cairo_pdf`, an https read, tcltk, LAPACK and BLAS, every base package loaded, and no DLL loaded from outside the copy. R's DLLs hold what they need of those archives (linked statically at build); the directory serves package compilation only. It is 41.6 of the wheel's 93.6 MiB (RC-I22) | win2025, the `_6` rerun's `dist/r`, `nozl.sh` |
| RC-I30 | V | The relock to flang-pixi's build 6 (published 2026-12-18T18:58:58Z, its session's message): pixi.toml's llvm-openmp `zig_*_6` and flang-rt-zig build 6, the recipe's host pin, three pins of flang-rt-zig and the three run dependencies on llvm-openmp (RC-D27); flang-zig stays 5, lld-zig 3. `pixi lock` moved 12 packages and no other: llvm-openmp and flang-rt-zig on the six platforms. The lock's sha256 of llvm-openmp are the files tested before the publication: win-64 `1cfd1aa9...` (RC-I24), win-arm64 `fe85d1c5...` (RC-I28), linux-64 `c16c68f3...` (the artifact of RC-I26). With the published packages: linux-64 (g1) fetch, build, verify-tree, verify-addons, smoke, toolchain, contract, recommended, verify-recommended, package-toolchain, package-recommended, verify-package, wheel, wheel-omp-test, wheel-test, conda-package (914 s), conda-consume, all 0; osx-arm64 and osx-64 (g1 to g3) fetch, build, verify-addons, smoke, toolchain, recommended, package, wheel, wheel-omp-test (arm64 beside torch, x86_64 beside scikit-learn: 2 of 2 load orders, 3 runs each), wheel-test, all 0; win-64 (g1, g2) fetch, build, verify-addons, smoke, toolchain, recommended, package-toolchain, package-recommended, package, wheel, wheel-omp-test (beside MKL's libiomp5md.dll, 2 of 2 load orders, 3 runs each; the wheel's `libomp.dll` is sha256 `f4752166...`, the file of RC-I24), wheel-test, all 0. Not built again with it: linux-aarch64 and win-arm64 (two packages of the lock differ; `wheel-omp-test` skips there), which CI builds | omega, omicron, win2025; logs `g1`, `g2`, `g3` (removed with the work directories) |
| RC-I31 | V | `wheel-omp-test`'s scikit-learn check was wrong, found on osx-64, the one platform where it runs (osx-arm64 takes torch; PyPI has no torch for osx-64 and this Python): it asked KMeans to split two clouds of 30000 points exactly, and one point of the second cloud is nearer the first centre (centres 3 apart in 8 dimensions, 8.5 standard deviations; numpy 2.5.5's stream of seed 0). KMeans gave 29999 and 30001 with no R loaded, on osx-64 and osx-arm64 alike. The clouds are now 6 apart (17 standard deviations); the check passes alone on both, and beside R on osx-64 (2 of 2 load orders) | omicron, `sk64.py` in venvs of scikit-learn 1.10.0 alone; g3 |
| RC-I32 | V | **The merge of main (PR #85, the feat-wasm review, and PR #87, wave 19 stage 11: emscripten-wasm32 as a target) into this branch, 2026-12-18.** Twelve files conflicted (the two devdocs indexes, `README.md`, `pixi.lock`, `recipe/recipe.yaml`, `scripts/conda-consume.sh`, `scripts/conda-package.sh`, `zigbuild/conda/stage.zig`, `zigbuild/config/contract.zig`, `zigbuild/tools/platforms.zig`, `zigbuild/tools/rzig/environment.zig`, `zigbuild/tools/rzig/test.sh`); each keeps both lanes' content. Where the lanes had decided differently, in the table below, this lane's stands (the user, 2026-12-18). Four things git merged without a conflict and that were wrong: `pixi.toml` lost the `wasm` environment's line (its neighbours had changed); `build.zig` passed `variant != .slim` to the wasm build, a name that no longer exists; `environment.zig` had a local `rhome` beside #87's new function `rhome` (a compile error); an rzig test expected the old package name in a warning. `pixi.lock` was made again by `pixi lock` from this branch's: the 29 environment and platform sets it had are unchanged, the `wasm` environment is new and differs from main's by llvm-openmp and flang-rt-zig `_6` and the one R's libraries (X11, zig-libjpeg, zig-libtiff, zig-libwebp, zig-readline, zig-ncurses) | omega, linux-64, the whole merged tree: rzig-test 343 of 343; fetch, build, verify-tree, verify-addons, smoke, toolchain, compile-tree, contract 0; in the wasm environment build, compile-tree, wasm-target-env, wasm-r, wasm-cross-r 0 and wasm-test 0 (regression tests ok 54, expected failures 13, failures 0, unexpected passes 0, the counts of #87's last run; 22 of 22 packages "same" under the native and the wasm R); conda-package 0 (1443 s; twelve linux-64 packages and `emscripten-wasm32/r-zig-base-4.6.2-*_19.conda`) and conda-consume 0 (the wasm `r-zig-base` under node: `wasm32-unknown-emscripten 55`). Not run after the merge: the other five platforms, and rzig's tests on Windows (CI) |
| RC-I33 | V | Full CI on the merged head `14b54e3` (2026-12-19): `sources` passed, `gen-config` 5 of 5, `build-r` 25 passed and 2 skipped by design (with the new `wasm` job), `conda-zig` 13 of 13 after one rerun. First attempt of `conda-zig` (run 50417057726): `windows-11-arm / toolchain` failed in `verify-toolchain.sh` with no message right after "records verified"; the error trap's record says `rc=1 how=killed ended=no`, a script ended from outside and not by a failed check (`scripts/env.sh`, the MSYS rule). `windows-11-arm / default` failed only for the missing `toolchain-Windows-ARM64` artifact. The merge did not change that script and the job had passed on `7d8942a`; the rerun of the two jobs passed. Taken as a runner event; cause not known, same family as RC-I17 | GitHub runs 50417057416, 50417057415, 50417057612, 50417057726 |
| RC-I34 | V | The checks that had to learn the OpenBLAS add-on's file (feat-blas-cmake, 2026-12-19, omega; each stopped a run and names what it guards): `zigbuild/tools/platforms.zig` held two exceptions, "the openblas feature and CI's openblas legs lack win-arm64", which fail once the place has the platform (removed); `verify-tree`'s records check took `lib/R/lib/libopenblas_zig.so.0` for a `file:` line that is no file from the env (it is one: added to that list); its baseline-CPU check found SSE3 and newer instructions in it (`haddps`, `movshdup`: the library holds the kernels of every CPU and takes one at run time, so it is left out as the env's other libraries are); `verify-addons.R` (add-ons arriving in a running session) did not put the new add-on in place, so the last comparison of the copy against the tree failed by the add-on's two files (a case added: a session that has made a BLAS call keeps its BLAS, the next one takes the file); `verify-bundle.sh` scenario 1b refuses an add-on it has no check for (a case added, `recipe/test-openblas.R`) |
| RC-I35 | V | R's `make check` passes with zig-openblas as R's BLAS on the five platforms run here (2026-12-19; `pixi run -e openblas check`, `R_ZIG_BLAS=openblas`): linux-64 (omega, core SkylakeX), osx-arm64 and osx-64 under Rosetta (omicron), win-64 (the win2025 VM on delta, core SkylakeX) and win-arm64 (the win11-arm VM on omicron, core `neoversen1`). win-arm64 is the platform where conda-forge's OpenBLAS failed it with generic kernels (N15-21). `scripts/smoke-test.sh` compares its BLAS results with the reference: relative difference 2.79e-14 on linux-64 and win-64 |
| RC-I36 | V | win-arm64, the win11-arm VM, 2026-12-19: the first `pixi run check` (R's reference BLAS, `R_ZIG_BLAS=r`) failed in `reg-tests-1b.R` with `Error: tm[1] <= tm0[1] is not TRUE`, a comparison of two timings of the same session; the same command passed on the next run (245 s), nothing changed between them. The path loads no OpenBLAS. Read as a timing flake of the VM; not seen on the other four platforms |
| RC-I37 | V | The Windows base after this PR (win-64, the win2025 VM, 2026-12-19): `Library/zig-libs/x86_64-windows-gnu` has no file of zig-openblas or zig-cmake (`build.zig` leaves out the files of their conda-meta records, RC-D34); the tree has `libopenblas_zig.dll` in `bin/x64` only, the add-on's. zig-cmake's dependencies zig-libarchive and zig-lz4 are new in the env, and their archives ride in (`libarchive.a`, `liblz4.a`): the `zig-libs` copy is 137 MB, the base zip 97,263,415 bytes, the win_amd64 `r_zig` wheel 99,448,464 bytes, 94.8 MiB (93.6 MiB before), against PyPI's 100 MiB a file. The next library that comes into the Windows env must be held against that limit |
| RC-I38 | V | Sizes of the new add-on (2026-12-19): the conda package `r-zig-openblas-4.6.2-*_19.conda` on linux-64 is 2,088,405 bytes; the standalone archives `R-4.6.2-linux-64-openblas.tar.gz` 6,709,412 bytes (two files: the library and its licence) and `R-4.6.2-win-64-openblas.zip` 6,077,246 bytes. The standalone tree's `cmake/` from zig-cmake is 32 MB on linux-64 and the extras archive 10,382,973 bytes there, 11,273,299 bytes on win-64 |
| RC-I39 | V | win-64 with zig-libarchive's and zig-lz4's files left out of the base (the win2025 VM, 2026-12-19; fetch, build, verify-tree, verify-addons, smoke, toolchain, package, package-toolchain, verify-package, recommended, wheel, wheel-test all 0): the `zig-libs` copy is 135 MB, the base zip 96,416,674 bytes, the win_amd64 `r_zig` wheel 94.0 MiB (2728 files, 230.0 MiB unpacked; 94.8 MiB with the two packages). The 93.6 MiB noted before this PR was measured on another lock state and was not measured again here: what the remaining 0.4 MiB is has not been looked at |
| RC-I40 | V | linux-aarch64, the linux-arm VM on omicron (2026-12-19, the user's choice to run it before CI; the tree of PR #91's head plus the base change): fetch, build, verify-tree, verify-addons, smoke, `-e openblas smoke`, `-e openblas check`, check, toolchain, verify-toolchain, contract, package, package-toolchain, verify-package all 0; OpenBLAS core `neoversen1` |
| RC-I41 | V | PR #91's first CI run (head `7938f06`): `conda-package / osx-arm64` and `osx-64` failed with rattler-build's `linking check error: Overlinking against: @rpath/libopenblas_zig.0.dylib (file: "lib/R/lib/libopenblas_zig.0.dylib")`: its check lists the library's own install name among what it links against and finds it in no package (read in the osx-arm64 job's log; the osx-64 job not read). The conda-package task had been run on linux-64 only before the PR. Fix: that name in r-zig-openblas' `missing_dso_allowlist` on macOS (`recipe/recipe.yaml`). After it, on omicron (osx-arm64): recommended, `-e pkg conda-package`, `-e pkg conda-consume` all 0 |
| RC-I42 | O | The same CI run: `macos-26-intel / toolchain` was cancelled by its 30-minute limit while in the step "Toolchain build tests" (started 13:39:09Z, the job ended 14:13:11Z; the other five toolchain jobs took 3 to 19 minutes), and `macos-26-intel / default` then failed in 1 s at "Download the toolchain groups", which that job would have uploaded. The job's log could not be fetched (the API answered BlobNotFound). `pixi run --platform osx-64 toolchain-test` on omicron, same sources, exits 0 in 20 s. Not explained: a rerun is the next evidence |
| RC-I43 | V | PR #91's second CI run (head `18b9a2f`, label `full-ci`, runs 50505357577 and 50505357480): 39 jobs pass, 2 skipped by design (`conda-publish`, `repro compare`), none failed. `conda-package` passes on all six platforms; `macos-26-intel / toolchain` passes in 15m52s and `macos-26-intel / default` in 49m31s, so the 30-minute stop of RC-I42 did not repeat and stays unexplained (one occurrence) |
| RC-I44 | V | zig-cmake build `_1` (on universe 2026-12-19: no run dependencies, the bundled libraries' licence texts in `licenses/cmake/<lib>/`, `bin/cmake` byte-identical to `_0`) cannot be taken by this tree as it is: `zigbuild/toolchain/build.zig` reads cmake's linked-archive record from the run dependencies of zig-cmake's conda-meta record and stops with "no package it depends on has an archive" when there are none, and `scripts/verify-toolchain.sh` requires at least one `linked:` line. The lock stays at `_0` (the main session pins build number 0 in its relock). Next, in a PR after #91: the record from zig-cmake's own licence texts plus a list of the linked zig-* libraries kept in `zigbuild/toolchain` and checked against the lock |
| RC-I45 | V | What zig-cmake `_1` holds, read in the linux-64 package (`zig-cmake-4.4.5-zig_1afed69_1.conda`): `bin/cmake`, `share/cmake-4.4/`, `provenance/zig-cmake.txt` (zig and toolchain versions; no list of linked archives) and `licenses/cmake/` with CMake's `LICENSE.rst`, `Licenses/` and the texts of the code CMake compiles from its own tree (cmcppdap, cmelf, cmjsoncpp, cmlibrhash, cmsys, KWIML). It holds no licence text of the zig-* libraries its recipe links in from the host env (zig-libcurl, zig-libarchive, zig-libuv, zig-expat, zig-zlib, zig-zstd, zig-xz, zig-bzip2, zig-nghttp2, and what those were linked with), and with no run dependency the env no longer holds zig-libarchive and zig-lz4. So with `_1` the standalone tree can record those libraries only if the env names them itself, or if zig-cmake carries their texts. Open to the user |
| RC-I46 | V | The user's ask (2026-12-19): is anything else still turning OpenBLAS off on Windows or ARM? Searched the tree for OpenBLAS, `R_ZIG_BLAS` and the add-on's file names beside win, arm, aarch64, skip, refuse and exclude. Code and CI: nothing but the dispatcher's Windows ARM64 rule of RC-D33 (`zigbuild/rblas/dispatch.zig`: the add-on's file is taken, any other OpenBLAS refused) and its two unit tests; `pixi.toml`'s openblas env, `build.yaml`'s openblas legs and `stress.yaml`'s `openblas` input cover the six platforms; `platforms.zig` has no exception left. Three sentences were out of date and are corrected: README's CI section ("openblas on all but windows-11-arm"), `stress/README.md` twice (the openblas env "has no win-arm64"). One thing is left as it was: the release's stress dispatch 3 in `stress/README.md` names five runners, without windows-11-arm, whose openblas stress leg has never run. Open to the user |

## Checks

Run on 2026-12-18 on the development hosts, from copies of this worktree
with no git directory (`SOURCE_DATE_EPOCH=1797550203` in place of the
commit's time), `pixi run --locked`. Every cell is a pixi task and its
exit status; "0" is a pass. The last sources are those of the hand-over
(after RC-I20 and RC-I21). GitHub's runners have not run this tree: the
first push is that evidence.

| task | linux-64 | linux-aarch64 | osx-arm64 | osx-64 | win-64 | win-arm64 |
|---|---|---|---|---|---|---|
| `fetch`, `build` | 0 | 0 | 0 | 0 | 0 | 0 |
| `verify-tree` | 0 | 0 | 0 | 0 | 0 | 0 |
| `verify-addons` (the base alone, each add-on in and out, in one session, all) | 0 | 0 | 0 | 0 | 0 | 0 |
| `smoke` | 0 | 0 | 0 | 0 | 0 | 0 |
| `rzig-test` (rzig's unit tests) | 0 | 0 | 0 | 0 | 0 | 0 |
| `toolchain` | 0 | 0 | 0 | 0 | 0 | 0 |
| `contract` | 0 | 0 | 0 | 0 | 0 | 0 |
| `recommended`, `verify-recommended` | 0 | 0 | 0 | 0 | 0 | 0 |
| `package-toolchain`, `package-recommended`, `verify-package` (eight archives) | 0 | 0 | 0 | 0 | 0 | 0 |
| `hermetic` | 0 | 0 | 0 | 0 | 0 | 0 |
| `check` (R's `make check`) | 0 | 0 | 0 | 0 | 0 | 0 |
| `pkg-parity` | 0 | not run | 0 | not run | 0 | 0 |
| `wheel`, `wheel-test` (wheel env) | 0 | 0 | 0 | 0 | 0 | 0 |
| `conda-package` (pkg env: eleven packages, the recipe's tests, the split check) | 0 | 0 | 0 | 0 | 0 | 0 |
| `conda-consume` (pkg env: `pixi add` and `pixi remove` of the add-ons) | 0 | 0 | 0 | 0 | 0 | 0 |

Where: linux-64 on omega (runs b5, b10 to b13); linux-aarch64 in the
linux-arm VM on omicron (d1, d2); osx-arm64 and osx-64 on omicron (a2 to
a5; osx-64 under Rosetta); win-64 in the win2025 VM on delta (c1 to c6);
win-arm64 in the win11-arm VM on omicron (e1 to e3).

More, on linux-64:

| what | result |
|---|---|
| upstream zig (`fetch-zig`, `ZIG_BIN`): `build`, `verify-tree`, `verify-addons`, `smoke`, `toolchain`, `contract`, `package-toolchain`, `verify-package` | 0 (b9) |
| the `openblas` env: `build`, `verify-tree`, `verify-addons`, `smoke`, `contract`, `check` | 0 (b14) |
| `toolchain-test`, `rblas-test` | 0 (b13) |
| the OpenBLAS add-on's file beside libRblas, six cases | as designed (RC-I18) |
| `wheel-omp-test` with llvm-openmp `zig_*_5` (the lock's until RC-I30) | failed, as it must: R first aborts with Error #15 (RC-I19); with `_6` it passes (RC-I26, RC-I30) |
| `wheel-omp-test` with `zig_*_6` from flang-pixi's CI artifact, in a copy locked to it | 0: 2 of 2 load orders (RC-I26) |
| `scripts/release-assets.py` on the real files of one platform | names only the other five platforms' files as missing |
| a fresh configure capture against the vendored set | differs (RC-I9); the vendored set is the hand-set one |

`verify-addons`' file counts (the tree is the sum of the four lists):
linux 2375 = base 1402 + graphics 35 + translations 487 + tcltk 451
(both linux CPUs); win-64 4209 = 2645 + 16 + 487 + 1061; win-arm64 4192 =
2629 + 16 + 487 + 1060.

The win-arm64 `conda-package` failed once (e1, Matrix under `make -j`,
RC-I25) and passed after the change (e3); the linux-aarch64
`conda-consume` failed once on the VM's `/tmp` (RC-I23) and passed with
`TMPDIR` on disk; win-64's `pkg-parity` was cut once by the guest's stop
(RC-I17) and passed on the rerun. After the last two changes (RC-I20's
rzig, RC-I25's serial make) the tasks they touch ran again: `rzig-test`
on linux-64, linux-aarch64, win-64 and win-arm64; `recommended`,
`verify-recommended` and `package-recommended` on linux-64, win-64 and
win-arm64; `conda-package` and `conda-consume` on linux-64 (b17), win-64
(c8) and win-arm64 (e3). On osx-arm64 and osx-64 (a6):
`rzig-test`, `build`, `toolchain`, `recommended`, `verify-recommended`,
`package-toolchain`, `package-recommended`, `verify-package`, `wheel`,
`wheel-test`, `conda-package` and `conda-consume`, all 0. The last
change of all, r-zig-base's constraint on r-zig-slim (RC-D28), ran
`conda-package` and `conda-consume` on linux-64 only (b18); its check in
`conda-package.sh` ran alone on macOS's and Git for Windows' shells.

What failed on the way, and what changed for it: RC-I8 (MSYS turned
`/x64` into a path), RC-I12 (zig's stdout on an MSYS pipe), RC-I13
(`system2(env=)` on Windows), RC-I15 (`-fopenmp` in `R CMD config
--ldflags`), RC-I16 (conda's test files in the payload), RC-I20 (OpenMP
headers in the Windows wheel), RC-I21 (the link check and
`grDevices.dll`), RC-I25 (Matrix under `make -j`). Each was run again after its change, on the platform
that showed it and on linux-64. RC-I17 (the Windows guest stopped twice)
and RC-I23 (the linux-arm VM's `/tmp`) changed nothing in the tree.

Sizes, MiB:

| file | linux-64 | linux-aarch64 | osx-arm64 | osx-64 | win-64 | win-arm64 |
|---|---|---|---|---|---|---|
| the base archive | 39.50 | 38.89 | 39.28 | 39.93 | 91.48 | 86.96 |
| graphics | 5.30 | 4.99 | 6.55 | 6.83 | 4.49 | 4.24 |
| translations | 2.95 | 2.95 | 2.95 | 2.95 | 3.22 | 3.22 |
| tcltk | 3.68 | 3.76 | 2.61 | 2.73 | 3.54 | 3.35 |
| recommended | 23.74 | 23.36 | 23.29 | 23.50 | 24.22 | 23.45 |
| compilers (`.tar.xz`) | 94.46 | 85.83 | 77.70 | 86.83 | 86.42 | 76.39 |
| the `r-zig` wheel | 45.38 | 44.52 | 46.42 | 47.33 | 93.58 | 88.88 |
| conda `r-zig-base` | 31.8 | 31.62 | | | | 32.08 |
| conda `r-zig-graphics` | 2.7 | 2.41 | | | | 1.82 |
| conda `r-zig-translations` | 1.5 | 1.51 | | | | 1.51 |
| conda `r-zig-tcltk` | 0.3 | 0.30 | | | | 0.30 |

### The PR after #88: zig-cmake and r-zig-openblas (2026-12-19)

Run on the development hosts from copies of the worktree with no git
directory, `pixi run --locked`, branch `feat-blas-cmake`. linux-64 ran
again, whole, after the branch moved to main `746b2ba` (#90); the other
four ran on the tree before that move, which differs by #90's files
only (the vendored core and rzig's `compiler.zig`, `cmdline.zig` tests).
linux-aarch64 ran later the same day in the linux-arm VM (RC-I40). Every
cell is the task's exit status. After PR #91's first CI run the
conda-package and conda-consume tasks also ran on osx-arm64 (RC-I41).

| task | linux-64 | osx-arm64 | osx-64 | win-64 | win-arm64 |
|---|---|---|---|---|---|
| `rzig-test` | 0 | | | | |
| `fetch`, `build` | 0 | 0 | 0 | 0 | 0 |
| `verify-tree` | 0 | 0 | 0 | 0 | 0 |
| `verify-addons` (the base alone, each add-on, openblas among them) | 0 | 0 | 0 | 0 | 0 |
| `smoke` (`R_ZIG_BLAS=r`) | 0 | 0 | 0 | 0 | 0 |
| `-e openblas smoke` | 0 | 0 | 0 | 0 | 0 |
| `-e openblas check` (R's `make check`, zig-openblas) | 0 | 0 | 0 | 0 | 0 |
| `check` (R's reference BLAS) | 0 | 0 | 0 | 0 | 0, at the second run (RC-I36) |
| `toolchain`, `verify-toolchain` (cmake from zig-cmake) | 0 | 0 | 0 | 0 | 0 |
| `toolchain-test`, `compile-tree` | 0 | | | | |
| `contract` | 0 | 0 | 0 | 0 | 0 |
| `package`, `package-toolchain`, `verify-package` | 0 | 0 | 0 | 0 | 0 |
| `recommended`, `-e wheel wheel`, `wheel-test` | 0 | | | 0 | |
| `-e wheel wheel-omp-test` | 0 | | | | |
| `-e pkg conda-package`, `conda-consume` (`pixi add` and `pixi remove` of r-zig-openblas) | 0 | | | | |
| `-e wasm` build, `compile-tree`, `wasm-target-env`, `wasm-r`, `wasm-cross-r`, `wasm-test` | 0 | | | | |

Hosts: omega (linux-64), omicron (both Mac arches; osx-64 under
Rosetta), the win2025 VM on delta and the win11-arm VM on omicron, each
VM reset to its golden image before and after, the locks given back.


## The merge with wave 19 stage 11 (WebAssembly): what each lane had decided

One row for each point where PR #87 and this branch differed. The rule is
the user's (2026-12-18): this lane's decisions are the later ones and
stand. Everything else of #87 is kept as it was merged.

| point | #87 (w19-wasm) | this branch | in the merged tree |
|---|---|---|---|
| variants | slim, full, minimal; the wasm target refused `-Dvariant=full` or `minimal` (S11-D8) | none: one R per platform (RC-D4) | none; the refusal and its option are gone, the wasm target has its one config set as before |
| the wasm subdir's package | `r-zig-slim` (S11-D23 a) | `r-zig-slim` is a package with no file | `r-zig-base` alone (RC-D30) |
| the host R of the wasm recipe, and what the cross package requires | the linux-64 `r-zig-slim` of the same build | the R is `r-zig-base` | `r-zig-base` of the same build |
| add-on files in the wasm R and the cross R | the host's tcltk R files (wasm R) and message catalogs (both); no tcltk in the cross R by a package list | add-ons are files of the table `zigbuild/addons.tsv` | none in either, by the table (`wasm-tree`); the recipes' content tests say so |
| config directory names | `<platform>-<variant>` and `emscripten-wasm32` | `<platform>` | `<platform>` and the cross sets (`contract.cross_sets`) |
| build number | 18 in both recipes | 19 | 19 in both (`conda-package.sh` holds them equal) |
| llvm-openmp | `>=23.1.5 zig_*` for the cross package; `_5` in the lock | `==23.1.5 zig_*_6` (RC-D27) | the cross package keeps `>=23.1.5 zig_*` beside `r-zig-base`'s exact pin, which decides; `_6` in the lock |
| a cross rzig and the host R's OpenMP directory | no such directory in the list | `toolchainOpenmp` adds `bin/toolchain/openmp` when R has libomp | not for a cross rzig: the host's libomp is not the target's |
| CI legs | 23 and `wasm` | 11 | 11 and `wasm` |
| the `wasm` pixi environment | features toolchain, r-libs, slim, wasm, pipeline | no slim feature | toolchain, r-libs, wasm, pipeline |

## Not done here

| what | why | who |
|---|---|---|
| the release (tag, universe, PyPI) | after CI on GitHub's runners; `_6` is in the lock (RC-I30). The commit that holds the relock must be later than 2026-12-18T18:58:58Z: `conda-package.sh` solves with `--exclude-newer` at the commit's time | the user |
| `r-zig-openblas` (the package) | **done in the PR after #88 (2026-12-19; RC-D31 to RC-D35, RC-I34 to RC-I38, the checks above).** Before that: it waited for libs-zig-pixi's `zig-openblas` (RC-D13); R's side is in (RC-I18). What that package must be was written for its session on 2026-12-18, for the user to pass on: one shared library that needs no other file, `libopenblas_zig.so.0` / `libopenblas_zig.0.dylib` / `libopenblas_zig.dll`, exporting the Fortran BLAS names of `zigbuild/rblas/names.zig` (LP64, C struct return for `zdotc_` and `zdotu_`), its LAPACK not needed, the kernels chosen by CPU at run time, a pthreads build first and an OpenMP build only against llvm-openmp `zig_*_6`, no OpenBLAS 0.3.34 Zen 4/5 block (#6013), Windows ARM64 only if it can tell the CPU. Its session's answer the same day (libs D297 to D300, the user's scope there; a statement of that session, not checked here): the build has started on omega; BLAS only (no LAPACK, no Fortran), the shared `libopenblas_zig` with the Fortran BLAS names, CBLAS and `openblas_*`, and a static `libopenblas.a`; OpenBLAS 0.3.34 with upstream's #6014 and #6027 as patches for the Zen 4/5 block, the win-64 DLL to be read with `openblas-zen-check`; pthreads only for now; win-arm64 tried with a patch that reads the CPU id from the registry, left out if the kernel choice cannot be shown; the file is in the package at `zig-libs/<triple>/lib/` (Windows `Library\zig-libs\<triple>\lib\`), from where r-zig-openblas copies it beside libRblas. Its second message that day (again that session's statement, not checked here): zig-openblas 0.3.34 build 0 is built and tested on all six subdirs and waits for the user's merge of libs' `feat-openblas` and its release run before it is on universe. One file per platform that needs only system libraries; all 77 names exported, `zdotc_` and `zdotu_` by value; pthreads only; patches: upstream #6014 and #6027 (the Zen 4/5 block, not run on a real Zen 4/5), #6234 (the AVX-512 DGEMM kernel on Windows gave wrong results and crashed for K > 341, #6232) and libs' own core detection for Windows on Arm (the CPU id from the registry; in the VM it picked VORTEX, not generic ARMV8; not run on Neoverse or Oryon hardware). `openblas-zen-check` says "keep" for its win-64 DLL because #6027 keeps the vendor compare and adds a core-name test after it: the check needs a second look before it is used on this library. With `r-zig-slim` build 18 and `R_ZIG_BLAS=<path>` a 2000 x 2000 crossprod gave the same value as R's BLAS on every platform (linux-64 4.20 s to 0.03 s). Left for this lane: R's `make check` with it on each platform, the `nlminb` block on win-arm64 first (N15-21), then the `r-zig-openblas` output and lifting the Windows ARM64 refusal if that passes | libs-zig-pixi, then this lane Third report from libs (2026-12-19, their statement, not checked here): their release run 50406393136 failed in the osx-64 test and published nothing, so `zig-openblas` is still not on universe; the build strings are unchanged. Cause (libs S10-F17): on osx-64 a program linked statically against `libopenblas.a` crashed with SIGTRAP in its first kernel call, because OpenBLAS ends each Darwin x86_64 assembly kernel with `.subsections_via_symbols` and zig's Mach-O linker then drops the code after the first `.L` label. `libopenblas_zig.0.dylib`, the file `R_ZIG_BLAS` loads, was not affected (its objects are merged with `-r` first) and its tests passed; osx-arm64 was not affected. Fix: libs' patch 0004 (their PR 50, D305). For r-zig this changes nothing in the plan: R opens the shared library only. One thing to keep in mind when R's `make check` runs with it on osx-64 under Rosetta: Bulldozer-family cores, when forced, end with SIGILL there (no FMA4/XOP) and are never auto-detected. **Published (2026-12-19):** `zig-openblas 0.3.34` build 0 is on prefix.dev universe for all six subdirs, checked here with `pixi search` per platform: linux-64 `zig_69262bf_0`, linux-aarch64 `zig_3c193be_0`, osx-64 `zig_74d02a9_0`, osx-arm64 `zig_f9c6a64_0`, win-64 `zig_fe01f3a_0`, win-arm64 `zig_3b94770_0` (libs release run 50436678086; the osx-64 package has patch 0004, same hash, by libs' statement). So the wait is over: what is left is r-zig's own follow-up, in this order: R's `make check` with it per platform (win-arm64 `nlminb` first, N15-21), the `r-zig-openblas` recipe output and archive add-on, the Windows ARM64 refusal, `openblas-zen-check`. |
| the first run on GitHub's runners | the user pushes | the user |

## Future work

### Libraries on demand: rzig resolves what a package needs (the user, 2026-12-18)

The direction, from RC-D29: no channel carries a copy of the static
libraries packages compile against. rzig gets libs-zig-pixi's `zig-*`
packages from the channel when a package's build needs them. Then the
Windows base archive and wheel drop `Library/zig-libs` (41.6 MiB of
the win-64 wheel, RC-I22), and linux and macOS archives and wheels,
which hold no such directory today (their packages link the host's
libraries), can get the same libraries the same way.

What it needs before `zig-libs` can leave the Windows base, in the
user's words: "as soon as rzig has the tooling for distinguishing
compile time libraries from runtime libraries for the installation of
R packages", and "when installing / compiling R packages rzig should
have a way of resolving this dependency path".

1. A map from an R package to what it needs, in two columns: what its
   build needs (headers, static archives, `.pc` files, tools such as
   `protoc`) and what the installed package needs when it runs (a
   shared library, data files, a program on PATH). The static `zig-*`
   archives are build-time only: R runs without them (RC-I29), and a
   package linked against them carries its copy. The runtime column is
   what must stay installed, or be installed with a binary package.
2. Dependency resolution: from a package's needs (its
   `SystemRequirements`, the `-l` names and `pkg-config` names its
   build asks for) to `zig-*` packages and their own dependencies, at
   versions that fit the R that is installed (R's own binaries link
   some of the same archives: `share/licenses/SOURCES`' `linked:`
   lines say which).
3. The fetch itself: where the packages come from (universe), where
   they are put (`<prefix>/zig-libs/<triple>`, Windows
   `Library/zig-libs/<triple>`, where rzig, `etc/Rcmd_environ` and
   `r-zig.cmake` already look), checked by sha256, with no conda or
   pixi installed. Another session has a proof of concept of handling
   the conda packages; the dependency resolution and the map are not
   done there (the user, 2026-12-18). The feat-just-works lane planned
   "system libraries on demand through r-zig's pkg-config"
   (`.github/devdocs/feat-just-works/PLAN.md`, on its own branch).
4. What stays possible offline: a build with no network needs the
   libraries put there beforehand (an archive, or today's
   `R_ZIG_EXTRA_ENV`, which names one more environment with its
   zig-libs).

Facts this starts from, measured in this session:

- The Windows tree's `Library/zig-libs/<triple>` is 135 MiB in 60
  archives, 979 headers, 75 `.pc` files, 31 cmake files and one
  program (`bin/xz.exe`); ICU's archives are 17.4 MiB of the 41.6
  compressed (RC-I22).
- R on Windows runs from a tree without it, every capability as with
  it (RC-I29).
- Only the Windows tree holds it: build.zig copies the env's
  `zig-libs` there (installEnvRuntime, "one R on Windows"), and not on
  linux or macOS, whose trees have no such directory (omega's and
  omicron's `dist/r`, 2026-12-18; their build envs hold
  `zig-libs/x86_64-linux-gnu`, 135 MiB, and `zig-libs/aarch64-macos`).
- conda already has the split by package: `zig-*` are run dependencies
  of r-zig-base (the cairo stack's of r-zig-graphics), there for
  packages and not for R (the recipe's comment). Whether they move to
  the compilers' side belongs to the same work.
- The way to cut the tree is there if a copy is wanted after all
  (RC-D29's b): one row in `zigbuild/addons.tsv`
  (`libs	windows	tree	Library/zig-libs`) gives the archive; the
  loops over `$ADDONS` then need the add-ons of this OS only and the
  ones with a conda package apart (env.sh, verify-addons.sh,
  verify-bundle.sh's scenario 1b, conda-package.sh, release-assets.py,
  make-wheel.py's `ADDONS_OUT`), and the licence texts follow by the
  existing rule (a package linked into R's binaries keeps its texts in
  the base; `zig-libs/<triple>/licenses/` goes with the directory).
