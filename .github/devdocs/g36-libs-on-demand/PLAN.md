# Libraries on demand (goal G36, build 21)

rzig fetches the libs-zig-pixi `zig-*` packages an R package needs,
before its configure runs, from a manifest pinned per release, into a
per-user cache.

The direction is the user's (2026-12-18): rzig resolves what a package
needs from a map of build-time and run-time needs, not on a pkg-config
miss (feat-just-works/PLAN.md P17 "overruled in mechanism", P40;
runtime-capabilities/IMPLEMENTATION.md, "Libraries on demand"). A peer
session built and measured a prototype on linux-64 of the earlier
mechanism (a pkg-config hook) and then of this one (a map consulted
before configure): `just-works/ondemand/NOTES.md`, `just-works/needs/`
(outside the repository). Of 369 top CRAN packages 9 need a fetch with
build 19's R: arrow, gert, gmp, magick, ncdf4, pdftools, sf, terra,
units; all fail without one.

## Design as built

| piece | where | what |
|---|---|---|
| manifest | `zigbuild/libs/manifest-<subdir>.tsv` -> `R_HOME/etc/zig-libs-manifest.tsv` | every `zig-*` package pixi.lock names for the subdir: name, version, build, file, sha256, size, zig-* depends; `pc` (module -> package), `lib` (archive -> package), `tool` rows. The prototype's format (`#rzlibs-manifest 1`) |
| needs map | `zigbuild/libs/needs-<subdir>.tsv` -> `R_HOME/etc/zig-libs-needs.tsv` | `package libs tools`: the zig-* packages an R package's build links, and tools as `<program>:<zig-* package>` (`cmake:zig-cmake`). linux-64 (40 rows), osx-64 and osx-arm64 (22 rows each, the same), win-64 (27 rows: 20, and 7 of just-works F117) |
| generator and check | `zigbuild/tools/zig_libs_tables.zig` | `zig run ... -- <subdir>...` writes the manifests from the lock (downloads the packages, reads `info/paths.json`); `zig test ...` (rzig-test) checks the committed tables against the lock, offline |
| build | `build.zig` (`zig_libs_tables`, `zigLibsTable`) | copies the subdir's two files into `R_HOME/etc` (unix stage, Windows install step), each only when the repository has it |
| `.conda` reader | `zigbuild/tools/rzig/conda.zig` | the prototype's zip member and zstd window reader; `extractPkg` (pkg member into a directory), `infoFile` (one info file) |
| tables parser | `zigbuild/tools/rzig/libs_tables.zig` | std only, shared by rzig and the generator |
| fetch and cache | `zigbuild/tools/rzig/libs.zig` | `forPackage` (the preflight's step), `plan`, `fetchAll`, the cache (`Cache`), `rzig libs want/need/list/dir` |
| preflight | `check.zig` `packageIn`, `main.zig` | after the toolchain groups pass: `libs.forPackage`; exit 1 on a failed fetch; a second stdout line `R_ZIG_PACKAGE_PATH=<cache>/bin`; on Windows a third, `R_TOOLS_SOFT=<cache>` (`libs.toolsSoft`, G36-D11) |
| R side | patch 0009 | the check's stdout to a file (not `intern`, where 127 is R's own error); `R_ZIG_PACKAGE_PATH` first on PATH for the package, restored by `on.exit` in `do_install_source`; `R_TOOLS_SOFT` set and restored the same way |
| search order | `environment.zig` item 6, `list`, `cacheLibs` | the cache is one more zig-libs environment right after R's own zig-libs, before R's environment; only for an rzig installed in an R tree (the one in zig-out that builds R never takes a user's cache) |
| link rules | `ziglibs.zig` `closure`, `missingArchives` | read the .pc files and archives of every zig-libs `-L` directory, in order, not only the first |
| R CMD | `environ.zig` | unix Rcmd_environ: `R_ZIG_LIBS_CACHE` (cache.zig's rule in sh), its `lib/pkgconfig` right after R's own zig-libs' in `PKG_CONFIG_PATH` and `PKG_CONFIG_LIBDIR`, whether it exists yet or not; Windows Rcmd_environ: the same with `XDG_CACHE_HOME`, else `LOCALAPPDATA` |

The cache: `cache.zig`'s root (`${XDG_CACHE_HOME:-$HOME/.cache}/r-zig`,
Windows `%LOCALAPPDATA%\r-zig`), `zig-libs/<triple>`, one merged
prefix. `.rzlibs/<package>.rec` (first line `<file>\t<sha256>`, then
the files), `.rzlibs/log.tsv`, `.rzlibs/lock`, `.rzlibs/dl/`,
`.rzlibs/tmp/`. A package is installed when its record's first line is
the manifest's; the record is renamed into place last. Each archive is
checked (size, sha256) before it is unpacked; files are renamed in one
by one, `.pc` last. A record of another build has its files removed
first. Fetches hold an exclusive file lock; a process that waited looks
again before it fetches.

What is fetched for a package: the map's libs and its tools whose
program is not on PATH, with their zig-* depends, less every package
another zig-libs directory rzig compiles against already has (every
file its `pc` and `lib` rows name is there: R's own environment's,
`R_ZIG_EXTRA_ENV`'s), less what the cache has.

Names: the conda subdir (win-arm64) names the manifest, the map and
the channel's directory only; the cache directory is named by the
zig-libs triple (aarch64-windows-gnu); R's own names (the user
library's `win-aarch64-zig`) are not used.

Switches (`environ.zig` register, README): `R_ZIG_LIBS_FETCH` (on when
unset; `0`: the cache and the environments only, and a package whose
libraries are missing stops naming them), `R_ZIG_LIBS_CHANNEL` (an
http(s) channel, or a directory with `<subdir>/<file>`). Set by r-zig:
`R_ZIG_LIBS_CACHE` (Rcmd_environ), `R_ZIG_PACKAGE_PATH` (rzig to
install.R).

## Decisions

All are this session's defaults (the user was away; decided on
evidence), open for the user to reverse.

| ID | decision | options | why | who, date |
|---|---|---|---|---|
| G36-D1 | where the manifest is made | (a) committed per subdir in `zigbuild/libs/`, written by a zig tool from pixi.lock after a relock, checked against the lock by rzig-test; (b) written inside the conda build from the channel's repodata | (a): a build stays offline and deterministic, the tables are reviewed in a PR, and a stale one fails rzig-test (RELEASE.md, Before 3). The peer's build-20 manifests are the reference output | session, 2026-12-24 |
| G36-D2 | the generator's language | (a) zig, std only, sharing rzig's `.conda` reader and table parser; (b) the prototype's python | (a): the check runs in rzig-test, whose env has no python; one reader for the format | session, 2026-12-24 |
| G36-D3 | where the fetch runs | (a) the install preflight (`--rzig-check=package`, patch 0009), after the groups pass; (b) a pkg-config hook (prototype) | (a), the user's direction: it also serves packages that never call pkg-config (gmp, units) | user 2026-12-18; session |
| G36-D4 | the switch(es) | (a) one, `R_ZIG_LIBS_FETCH=0` = cache and environments only (offline is that), plus `R_ZIG_LIBS_CHANNEL`; (b) separate off and offline switches | (a): "off" and "offline" behave the same (no network, the cache serves, a miss stops) | session, 2026-12-24 |
| G36-D5 | a failed fetch, or a miss with fetching off | (a) exit 1 after one line naming the zig-* packages: the install stops ("this package cannot be built"); (b) go on | (a): otherwise curl, openssl and stringi link other libraries in silence and gert downloads a binary (prototype NOTES 7) | brief; session |
| G36-D6 | a tool's PATH | (a) the cache's `bin/` first on PATH for that package's configure and build only, through a stdout line patch 0009 reads; (b) the cache's `bin/` on every R CMD's PATH | (a), as asked (cmake must not appear for other packages); the same line serves nc-config (ncdf4) | coordinator 2026-12-24; session |
| G36-D7 | what counts as present elsewhere | (a) every file of the package's `pc` and `lib` rows in another zig-libs directory; (b) conda-meta records; (c) the "own" lists | (a): works for a conda env, a standalone tree and `R_ZIG_EXTRA_ENV` alike; the own lists are not needed at run time | session, 2026-12-24 |
| G36-D8 | a tool fetched only when its program is not on PATH | (a) yes (the extras group's cmake, conda's cmake count); (b) always | (a) | session, 2026-12-24 |
| G36-D9 | a platform without a map (linux-aarch64, win-arm64) | (a) installs as before; (b) reuse linux-64's or win-64's | (a): no logs measured there; a map is evidence | coordinator 2026-12-24 |
| G36-D10 | downloads | (a) download.zig (a child process per try, three tries, the proxy rule), to `.rzlibs/dl/<file>`, where a file put by hand is taken when its sha256 matches; (b) the prototype's in-process std.http, in memory | (a): one download code; a panic in std.http ends a try, not the install | session, 2026-12-24 |
| G36-D11 | Windows: what `R_TOOLS_SOFT` names for a package whose libraries come from the cache | (a) the cache, for that package's configure and build only, through a third stdout line of the check that patch 0009 sets and restores (as `R_ZIG_PACKAGE_PATH`); (b) R's own zig-libs, as before; (c) a cache with the whole closure | (a): measured, just-works F117 (build 19, win2025, the cache played by `R_ZIG_EXTRA_ENV`): with (a) 13 of 13 install and load; with (b) sf and udunits2 stop at `cp: can't stat .../share/gdal` (`share/udunits`); (c) was not needed (at most 11.4 MB more) | peer's measurement and proposal, 2026-12-25; session |
| G36-D12 | when the line is printed | (a) when one of the map row's own libraries (not only a depend or a tool) comes from the cache, fetched now or before; (b) only after a download | (a): a second install found the cache full and failed otherwise (F117 point 2); a row of tools only (RcppParallel) or of libraries R brings needs no change | peer's proposal; session, 2026-12-25 |
| G36-D13 | a user's `R_TOOLS_SOFT` | (a) kept: replaced only when unset, empty or equal to `R_ZIG_LIBS` (`windows.samePath`: case, `/` or `\`, `.` and `..`), since R CMD has read Rcmd_environ, whose default is `${R_ZIG_LIBS}`, before the check runs; (b) always replaced | (a) | peer's proposal; session, 2026-12-25 |
| G36-D14 | the value's separators | (a) `/` (the cache root comes from `%LOCALAPPDATA%`, with `\`); (b) as cache.zig gives it | (a): udunits2's Makevars.ucrt has `cp -r $(R_TOOLS_SOFT)/share/udunits/*` unquoted, where sh drops a `\` | session, 2026-12-25 |
| G36-D15 | `LOCAL_SOFT` | (a) unchanged (R's own zig-libs); (b) also the cache | (a): F117 found no package that needs a fetched library through it (at most eight packages read it) | peer's proposal, 2026-12-25 |
| G36-D16 | the Windows map | (a) add the seven rows of `needs-win-64-more.tsv` (PROJ, gdalcubes, gdalraster, lwgeom, ncdf4, udunits2, vapour; its other six rows are the map's, unchanged); (b) keep 20 | (a): without a row nothing is fetched for them. lwgeom's row is by hand (`zig-gdal`): it links GEOS and PROJ but copies `share/gdal`, which link lines do not show, so a map made from logs must also read `cp .../zig-libs/<triple>/share/<x>` lines | peer, 2026-12-25; session |

## Deviations from the prototype, and why

1. **Mechanism**: the map before configure, not the pkg-config hook or
   the compiler retry (G36-D3).
2. **Cache place**: cache.zig's root, not a directory named by
   `R_ZIG_EXTRA_ENV`: that variable stays free for the user (NOTES 6).
   Search order: right after R's own zig-libs, so a bare `-l` takes the
   archive before R's environment's shared library (NOTES 6, "Search
   order").
3. **No double fetch**: packages another zig-libs directory has are not
   fetched (prototype: gert fetched zig-openssl and zig-zlib again).
4. **Link rules over two zig-libs directories**: `ziglibs.closure` and
   `missingArchives` read every zig-libs `-L` directory; an archive of the
   cache may require a module of R's own zig-libs (a unit test).
5. **Downloads** through download.zig (G36-D10); https through a proxy
   is refused as there (B16-D67); `R_ZIG_LIBS_CHANNEL` as a directory is
   the way around it.
6. **Tools** column and per-package PATH (G36-D6, G36-D8).
7. **Manifest made from the lock** by a zig tool, committed and checked
   (G36-D1, G36-D2); no `hdr` rows (a map needs none; the parser
   accepts and ignores them).
8. **Not changed**: unpacking in rzig's ReleaseSafe (zstd in std; the
   prototype measured it 2-3x slower than ReleaseFast for the largest
   archives); no prefix-placeholder rewrite (zig-libheif's
   `heif_version.h` and its cmake file hold one; nothing in the nine
   reads them).

## The needs maps and the own lists (build 20)

The maps are the peer's (`just-works/needs/hand/needs-linux-64.tsv`,
`needs-osx-64.tsv`, `needs-osx-arm64.tsv`, `needs-win-64.tsv`, from
the link lines of build logs), `ask` column kept, closure and note
dropped, and a tools column by hand. The macOS logs predate build 20's
xml2-config fix (xml2 showed only zig-zlib): xml2 is `zig-libxml2,
zig-zlib` there, as on linux. Tools:
RcppParallel, nloptr and s2 take `cmake:zig-cmake` on both (RcppParallel
does not install without cmake; Windows' row has no libs).

R's own zig-* packages for build 20, from `recipe/recipe.yaml`'s run
requirements and the manifests' depends (not the build-19 lists): base
19 packages (zig-brotli bzip2 icu libcurl libdeflate libiconv libidn2
libpng libpsl libssh2 libunistring libuv libxml2 nghttp2 openssl pcre2
xz zlib zstd), with r-zig-graphics 32 (+ cairo expat fontconfig
freetype fribidi glib harfbuzz libffi libjpeg libtiff libwebp pango
pixman); the same on linux-64 and win-64. The dev env (pixi default)
has those and zig-cmake, zig-ncurses, zig-readline, zig-openblas,
zig-font-ttf-liberation. Of each of the nine's closure, not in base and
graphics: arrow 10 of 14, gert 1 of 5, gmp 1, magick 10 of 33, ncdf4 4
of 18, pdftools 3 of 17, sf 14 of 37, terra 15 of 38, units 1 of 2.

stress/packages.tsv: igraph's zig column is `zig-libxml2
zig-glpk@windows zig-gmp@windows` (the peer's patch).

## Checks

omega, linux-64, worktree at refs/rz/b20c-d4 plus this series, lock
`ee35249643fc`, conda-forge zig 0.17.1 (pixi default env), shared host
(load 5 to 46). Logs on omega, in the run directory beside the worktree (`logs/`, `t9/<mode>/out/`,
`gen/`, `cross/`).

| check | result |
|---|---|
| `zig fmt --check`, `zig ast-check` on every changed .zig file | clean |
| rzig unit tests (`zig build test`, rzig's build.zig) | 975 of 1004 passed, 29 skipped, 0 failed; new: conda.zig (3), libs_tables.zig (3), libs.zig (4), environment.zig (1), ziglibs.zig (1) |
| `zig test zigbuild/tools/zig_libs_tables.zig` | 5 of 5; the committed manifests and maps match pixi.lock |
| `pixi run --locked rzig-test` (the whole test.sh: check-test, link-objects, environ, the tables) | rc 0, 514 s |
| generator from the lock: `zig run zigbuild/tools/zig_libs_tables.zig -- linux-64 win-64` (189 downloads from prefix.dev, 292 MB) | rc 0, 259 s; both manifests byte for byte the peer's build-20 manifests (checked against repodata there) |
| cross-compile rzig and test-bin (upstream zig 0.17.1) | x86_64-windows-gnu, aarch64-windows-gnu, aarch64-macos, x86_64-macos, aarch64-linux-gnu: all rc 0 (not run there) |
| `pixi run --locked build`, `verify-tree` | rc 0 (verify-tree after its new lines: the cache's sh lines, a run with XDG_CACHE_HOME, HOME, ZIG_GLOBAL_CACHE_DIR, the switch, PKG_CONFIG_LIBDIR, the two tables in etc/) |

End to end (`t9.sh`): the dist tree's R through `pixi run --locked`
(the default env: `R_ZIG_EXTRA_ENV`, its 36 zig-* packages and
zig-cmake, none of the nine's), CRAN sources and R dependencies of
the peer's `c250` set, each package by itself with
`R CMD INSTALL`, then `library()` and a computation.

**Empty cache** (fetch per package in install order; later packages
reuse what earlier ones fetched):

| package | rc | install s | fetched | result | NEEDED beyond R and glibc |
|---|---|---|---|---|---|
| arrow | 0 | 237 | 10 packages, 13,676,209 B, 7.7 s | `6` | none |
| gert | 0 | 7 | 1, 883,306 B, 0.7 s | libgit2 1.9.2 | none |
| gmp | 0 | 30 | 1, 408,093 B, 0.7 s | 2^100 | none |
| magick | 0 | 72 | 10, 21,335,705 B, 10.2 s | 6.9.13.63 | none |
| ncdf4 | 0 | 13 | 4, 2,872,517 B, 2.6 s (its configure ran the cache's `nc-config`, on its PATH by R_ZIG_PACKAGE_PATH) | netCDF 4.9.2 | none |
| pdftools | 0 | 12 | 1, 6,140,797 B, 1.1 s | poppler 26.01.0 | none |
| sf | 1 | 101 | 6, 22,381,005 B, 7.3 s | compiled and linked; lazy loading stopped: no package `class` in the harness's library (recommended packages added after; sf ok in the runs below) | - |
| terra | 0 | 338 | 1, 539,568 B, 1.2 s | GDAL 3.12.4 | none |
| units | 0 | 26 | 1, 106,723 B, 0.7 s | `1000` | none |

The cache after: 35 packages, 68,343,923 bytes fetched (get 22.8 s,
unpack 9.0 s in all, log.tsv), 454,891,751 bytes on disk unpacked
(the whole packages: share data, cmake files, programs).

**Offline from the warm cache** (`R_ZIG_LIBS_FETCH=0`,
`https_proxy=http://127.0.0.1:9`): 9 of 9 rc 0 and the same results
(sf GDAL 3.12.4 too), nothing fetched, 0 new log rows.

**Fetching off, empty cache** (`R_ZIG_LIBS_FETCH=0`): 9 of 9 stop at
once (0 to 1 s) with one line, e.g. `zig-cc: error: gmp needs zig-gmp
(zig-* libraries), which neither R's environment nor the cache <dir>
has, and R_ZIG_LIBS_FETCH is off: unset it to fetch them, or install
them into the environment`, then R's `ERROR: this package cannot be
built (see above)`; no cache directory made.

**Not in the map**: jsonlite (rc 0, `[1,2,3]`) and xml2 (in the map,
all of it in R's environment: rc 0, `ok`): nothing fetched, no cache
directory made.

**Three installs at once, one empty cache** (sf, terra, sf): terra
took the lock and fetched 15 packages (32,535,927 B, 14.3 s); both sf
waited 13.9 s and fetched nothing; 15 log rows, no package fetched
twice; all three rc 0 and load (GDAL 3.12.4). (That binary said
"fetched 0 zig-* packages" for the waiters; the series now says they
waited for another install's fetch.)

**The final series' tree** (rebuilt after the last rzig changes: the
cache only for an installed rzig, the waiter's line, `--get` only
under rzig's or a tool's name): `rzig-test` rc 0, `build` rc 0,
`verify-tree` rc 0; then a fresh cache (the peer's `c250` set had
left the host: sources from the CRAN snapshot of 2026-12-16, and
class, KernSmooth and MASS built here for sf): gmp rc 0 (1 package,
0.9 s), units rc 0 (1, 0.5 s), ncdf4 rc 0 (4, 2,872,517 B, 3.0 s),
sf rc 0 (10, 29,123,842 B, 10.1 s; GDAL 3.12.4); none needs a shared
library beyond R's and glibc's; `rzig libs list` lists the 16
packages; `rzig libs need sf`: libs zig-gdal, 14 packages from the
cache, nothing to fetch.

## Windows (build 21, b21k-win)

The peer session measured the question on win2025 with build 19
(just-works/feat-just-works PLAN.md F117, files `just-works/winsoft/`,
`just-works/rconda/win10/`): 45 CRAN packages name `R_TOOLS_SOFT` or
`LOCAL_SOFT` in a Windows build file; what is left after the
no-pkg-config branches are copies of data (`share/gdal`, `share/proj`,
`share/udunits`). This series implements its proposal (G36-D11 to
D16):

| piece | where | what |
|---|---|---|
| the rule | `libs.zig` `toolsSoft`, `forPackage` | Windows only: when one of the map row's own libraries comes from the cache (fetched now or before), the cache prefix with `/`, unless `R_TOOLS_SOFT` is set to something other than `R_ZIG_LIBS` |
| the line | `check.zig` `Result.tools_soft`, `main.zig` | a third stdout line of `--rzig-check=package`, `R_TOOLS_SOFT=<cache>` |
| R side | patch 0009 | reads the line, sets `R_TOOLS_SOFT` and restores the old value (or unsets it) by `on.exit` in `do_install_source` |
| map | `zigbuild/libs/needs-win-64.tsv` | 27 rows: PROJ, gdalcubes, gdalraster, lwgeom (by hand), ncdf4, udunits2, vapour added |
| fix | `zigbuild/toolchain/build.zig` `installRzigNames` | the toolchain tree's rzig (usr/bin's sh.exe, bash.exe, dlltool.exe) gets the `download` module; without it `pixi run toolchain` failed on Windows since G36 (`main.zig:210: no module named 'download'`, F-W1) |

Findings (each seen in the logs named):

- **F-W1** the toolchain build on Windows did not compile rzig after
  G36: zigbuild/toolchain/build.zig repeats rzig's module setup and
  lacked `download`. The linux checks above never ran `toolchain` on
  Windows. Run 1 on win2025: `toolchain rc=1` (152 s); runs 2 and 3
  with the fix: rc 0 (182 s, 196 s); linux `pixi run toolchain` rc 0.
- **F-W2** CRAN's Windows binary of Rcpp (installed from
  `type = "win.binary"`) makes units (Rcpp, built here with zig's
  libc++) end the R process at load: R CMD INSTALL's load test says
  only `ERROR: loading failed`, `library(units)` exits 139, while
  `dyn.load()` of units.dll works. With Rcpp installed from source the
  same units installs and loads (`1000 [m]`). Not a G36 matter; the
  test below builds Rcpp from source. Logs: `w21vm/out/vm-dbg*.log`.
  Cause, build 19, options and patch 0034: section "F-W2: CRAN's
  binary Rcpp under zig's libc++" below. The peer's build-19 run, where
  units loaded beside a binary Rcpp zip, is not the same case: that zip
  was built by r-zig (build 19's compat/binary.R, Rcpp 1.1.2, sha256
  a598203dc91f), not CRAN's. Together: units loads beside an Rcpp built
  by r-zig, from source or from r-zig's own binaries, and ends R beside
  CRAN's; a binary as such is not the problem, CRAN's gcc-built Rcpp.dll
  is (a channel of r-zig's Windows binaries avoids F-W2 when Rcpp comes
  from it too; just-works F117).
- **Makevars.site (downloads.zig `windowsSite`)**: those blocks read
  only pkg-config (`--exists`, `--cflags`, `--static --libs`), never
  `R_TOOLS_SOFT`, and Windows' Rcmd_environ already puts the cache's
  `lib/pkgconfig` on `PKG_CONFIG_PATH` and `PKG_CONFIG_LIBDIR`. They
  need no change for the cache, but their packages have no map row:
  gert (zig-libgit2), magick (zig-imagemagick), rsvg (zig-librsvg),
  ssh (zig-libssh), redux (zig-hiredis), tfevents (zig-protobuf) and
  gifski (zig-libgifski) are in the win-64 manifest and are fetched
  only with a row (curl's zig-libcurl is R's own). Until then they stop
  in that block's message, as before; `rzig libs want <zig-*>` first
  makes them install. Rows not added: not run on Windows (G36-D9's
  rule, a map is evidence).

### Checks

| check | result |
|---|---|
| `zig fmt --check`, `zig ast-check` (libs.zig, check.zig, main.zig, environ.zig, toolchain/build.zig) | clean |
| new unit tests (libs.zig): `forPackage on Windows: R_TOOLS_SOFT ...` (the line for a row the cache serves, again with nothing to fetch, none for a tools-only row, none for a user's value, none when R's own zig-libs has the row's package), `toolsSoft: ...` (unset, empty, R_ZIG_LIBS spelled with `\`, other case and `..` replaced, with `/`; a user's value and a value with no R_ZIG_LIBS kept; never on linux); the linux test asserts no line | pass |
| `zig test zigbuild/tools/zig_libs_tables.zig` (the 27-row map against the manifest and lock) | 5 of 5 |
| delta, linux-64, `pixi run --locked rzig-test` | rc 0, 432 s; rzig 983 of 1014 passed, 31 skipped, 0 failed |
| delta, `pixi run --locked build`, `verify-tree`, `toolchain` | rc 0 (302 s), rc 0 (52 s), rc 0 (23 s) |
| win2025 (delta's VM, golden reset before and after each take), CI layout, `pixi install --locked -e default`, `build -- --verbose`, `toolchain`, `compile-tree` | run 3: rc 0 (41 s), rc 0 (504 s), rc 0 (196 s), rc 0 (4 s) |

End to end on win2025, run 3: the compile tree's R in the default env
(`R_ZIG_EXTRA_ENV`: R's zig-* packages and zig-cmake, no zig-gdal,
zig-proj, zig-netcdf, zig-udunits2); R CMD's `R_TOOLS_SOFT` and
`LOCAL_SOFT` both equal `R_ZIG_LIBS` (the tree's
`Library/zig-libs/x86_64-windows-gnu`); the cache
`%LOCALAPPDATA%\r-zig\zig-libs\x86_64-windows-gnu`, absent at the
start; the R dependencies as CRAN Windows binaries (17), Rcpp from
source (F-W2); each package `R CMD INSTALL` from its CRAN source, then
`library()` and a computation. units and udunits2 had been compiled
once before in the same VM while F-W2 was looked into (zig's cache
warm for them; their fetch below is from an empty cache all the same).

**A, empty cache, one install after another:**

| package | rc | s | fetched | `cp` from R_TOOLS_SOFT | result |
|---|---|---|---|---|---|
| units | 0 | 23 | 1 package, 120,637 B, 659 ms | - | `1000` |
| udunits2 | 0 | 3 | nothing (units' zig-udunits2) | cache's `share/udunits/*` | `1000` |
| ncdf4 | 0 | 8 | 4, 3,394,361 B, 2,658 ms | - | write and read back a variable |
| sf | 0 | 133 | 10, 33,236,812 B, 10,368 ms | cache's `share/gdal`, `share/proj` | GDAL 3.12.4, PROJ 9.7.1, EPSG:4326 to 31983 x 615144; gdal/ and proj/ in the package |
| terra | 0 | 300 | 1 (zig-onetbb), 619,055 B, 730 ms | cache's `share/gdal`, `share/proj` | GDAL 3.12.4, x 615144, a raster's sum 5050 |
| gdalraster | 0 | 91 | nothing (sf's) | cache's `share/gdal`, `share/proj` | GDAL 3.12.4, x 615144 |

The cache after: 16 packages, 37,370,865 B fetched (get 10.6 s, unpack
3.7 s, log.tsv), 195 MB on disk. The check itself, run as
`R CMD <gcc.exe> --rzig-check=package` in sf's and terra's sources:
the `package ok` line, then
`R_TOOLS_SOFT=C:/Users/runneradmin/AppData/Local/r-zig/zig-libs/x86_64-windows-gnu`
(no `R_ZIG_PACKAGE_PATH`: the cache has no `bin/`); with
`R_TOOLS_SOFT=D:/a/t/mysoft` no such line; with `R_TOOLS_SOFT` spelled
as `R_ZIG_LIBS` with `\` and without `lib/R/../..`, the line.

**B, a second install, cache filled** (udunits2 through
`install.packages(<tarball>, repos = NULL, type = "source")`): rc 0,
2 s, nothing fetched, 0 new log rows, `cp` from the cache's
`share/udunits`, loads, `1000`.

**C, `R_ZIG_LIBS_FETCH=0`, empty cache** (`XDG_CACHE_HOME` at an empty
directory): units rc 1 in 1 s, one line, `zig-cc: error: units needs
zig-udunits2 (zig-* libraries), which neither R's environment nor the
cache D:/a/t/emptycache/r-zig/zig-libs/x86_64-windows-gnu has, and
R_ZIG_LIBS_FETCH is off: unset it to fetch them, or install them into
the environment`, then R's `ERROR: this package cannot be built (see
above)`; no cache directory made.

**D, a user's `R_TOOLS_SOFT`** (`D:/a/t/mysoft`, holding a copy of
`share/udunits`): udunits2 rc 0, 3 s, `cp -r
D:/a/t/mysoft/share/udunits/*`, loads, `1000`.

VM time: three takes, 13.7 min (run 1, F-W1), 15.8 min (run 2: the
test script ended at its first failed install under env.sh's `set -e`;
units' load failure, F-W2), 29.9 min (run 3: build, F-W2 isolated, the
test); every release golden reset, `check-golden` rc 0, lock removed.
Logs on gamma in the session's `w21vm/` (`out/`, `out1/`, `out2/`).

## Not done, not run

- **The maps of build 21** (G36-D9 done): the just-works lane's maps
  from its build 21 logs (tree 073bf34, lock d1fba87c): linux-64 67
  rows, linux-aarch64 67 and win-arm64 66 (their first maps), osx-64
  and osx-arm64 67, win-64 66 (win-arm64's rows are win-64's, made from
  its own logs). From an empty cache, with only R's own zig-* packages:
  linux-64 35 of 35 install and load (18 fail with build 20's rows
  alone), linux-aarch64 38 of 40 (gifski: no Rust there; RProtoBuf: its
  configure's C++11 probe), osx-arm64 34 of 35 and osx-64 35 of 37
  (gdalcubes stops at the Mach-O addend check with or without the map;
  pdftools before its zig-poppler-data), win-64 38 of 40 and win-arm64
  39 of 40 (RMariaDB wants Boost's headers, no zig-* package yet).
- **Windows, not run**: the conda package (an installed r-zig in a
  conda env, RELEASE.md Before 9) and the other F117 rows (PROJ,
  gdalcubes, lwgeom, vapour, s2, nloptr, igraph) with this build;
  the Makevars.site packages lack rows (above).
- **A cache path with a space** (a Windows user name with one): tested
  on delta's VM by the just-works lane (2027-01-01, build 21's 073bf34,
  LOCALAPPDATA under `C:\rz test\`, empty cache): units, sf, gert, ssh
  and gsl install and load; udunits2 failed, as its Makevars.ucrt copies
  `$(R_TOOLS_SOFT)/share/udunits/*` unquoted (as with an Rtools in such
  a directory). rzig now gives R_TOOLS_SOFT the cache's 8.3 short form
  when its path has a space (libs.shortIfSpaced; NTFS keeps short names
  on C: by default); where a volume keeps none, udunits2 fails as
  before. A user name with an accent and no space: all six ok.
- **No map for most of CRAN**: the maps hold the packages whose logs
  linked a zig-* library (40 on linux-64, 27 on win-64). A package that
  needs one and is not in the map fails as before.
- **Certificates**: download.zig loads the system's roots and
  `SSL_CERT_FILE`; a host without system roots needs `SSL_CERT_FILE`
  (R's `R_ZIG_CA_BUNDLE` file works); its child process gets the
  process environment, not rzig's map.
- **A user Makevars**: since build 21's third round the preflight then
  runs the fetch alone (`--rzig-check=libs`; a failed fetch is a message,
  no stop): pak builds every source package through pkgbuild, which
  always writes a Makevars of its own (R_MAKEVARS_USER), and before it
  pak::pkg_install("xml2") stopped with nothing fetched where
  install.packages("xml2") worked (the just-works lane, a bare
  debian:13). `R_ZIG_NO_PREFLIGHT=1` still skips both.
- **The cache only grows**: no removal of packages an older manifest
  named, no size limit; a newer release replaces a package's files
  while another process may compile against them (the lock covers
  writers only).
- **Unpack speed**: rzig's ReleaseSafe zstd (9.0 s for 35 packages
  here); ReleaseFast for that module not tried.
- **Prefix placeholders**: zig-libheif's two files keep conda's build
  prefix.
- **The cache in compile lines**: an R tree's rzig adds the cache's
  include/ and lib/ to every package compile once the directory exists,
  also for packages that need nothing from it (as R's own zig-libs).
- **Release wiring**: the manifests are committed and checked by
  rzig-test; regenerating them is a manual step after a relock
  (RELEASE.md, Before 3), not a workflow job.

## F-W2: CRAN's binary Rcpp under zig's libc++ (2026-12-25)

The question: why does units, built here, end R at load beside CRAN's
Windows binary of Rcpp; is it build 19 too; what does a user get by
default; what to do. Measured on delta's win2025 in two takes (35 min of
VM time): take 1 the published build 19 (r-zig and r-zig-toolchain
4.6.2 `_19` from universe, zig-udunits2 `zig_64e1c67_3`), take 2 the
build-21 tree with patch 0034 (refs/rz/fw2-rcpp-warning, b21k-win-2 plus
the patch). Each R call is a fresh `Rscript --vanilla`; scripts and logs
on gamma in `fw2/` (`probe.sh`, `out1/` build 19, `out2/` build 21).
CRAN's files: Rcpp 1.1.2 (zip built 2026-12-17 by gcc 14.3.0), units
1.1-2, plyr 1.8.9, RcppRoll 0.4.0, RcppArmadillo 15.8.1-1.

Findings (V: seen in the logs named; I: inferred):

- **F-W2.1 V cause.** The Rcpp headers a package compiles fetch Rcpp.dll's
  C callables with `R_GetCCallable("Rcpp", ...)`
  (inst/include/Rcpp/routines.h). One of them, `::demangle`, takes and
  returns a `std::string`; CRAN's Rcpp.dll exports it as
  `_Z8demangleRKNSt7__cxx1112basic_stringIcSt11char_traitsIcESaIcEEE`
  (libstdc++'s string, RVA 0x1b70), a package built here passes and
  expects libc++'s. `exception_to_condition_template`
  (Rcpp/exceptions.h:347) calls it for every C++ exception that reaches
  END_RCPP: Rcpp::stop, Rcpp's not_compatible, any std::exception. The
  tiny package `fw2tiny` (LinkingTo: Rcpp, one export per path), built
  here against the binary Rcpp (build 21; build 19's copy did not
  compile, see Tests): `ok()`, `catch_inside()`
  (an exception thrown and caught inside its own DLL) and `rcout()` work;
  `call_demangle("i")` alone, with no exception, ends R; `throw_std`,
  `throw_stop` and `not_compat(new.env())` end R. Against Rcpp built
  here all seven work (`demangle: int`, each error caught as an R
  error). So C++ exceptions themselves work in zig's libc++; the
  crossing of a std::string into the gcc-built DLL does not.
- **F-W2.2 V the crash.** An access violation: bash reports
  "Segmentation fault", status 139; R prints nothing (no "caught
  segfault", no traceback); the Application log has no usable event
  1000 for these processes. units' load: its .onLoad's
  `ud_is_parseable("B")` is `try(R_ut_parse("B"))`, an Rcpp::stop that
  units expects to catch as an R error (udunits 2.2.28's database has no
  "B": with Rcpp built here, `parse B: an R error`). Calling units.dll's
  routines by hand beside the binary Rcpp: `_units_ud_init` ok,
  `_units_R_ut_parse("m")` ok, `"B"` ends R.
- **F-W2.3 V scope, packages built here against the binary Rcpp** (both
  builds): units ends R at load (R CMD INSTALL: `ERROR: loading
  failed`), plyr loads and works (`split_indices`) and ends R at a
  failed conversion (`split_indices(new.env(), 2L)`), a cppFunction
  with `depends = "RcppArmadillo"` against CRAN's binary RcppArmadillo
  and Rcpp returns `f(1:2) = 3` and ends R at its `Rcpp::stop`. The same
  three against Rcpp built here: every error is an R error. RcppRoll
  0.4.0 no longer links to Rcpp (no `Rcpp/include` in its compile line)
  and works either way. So every package that links to Rcpp, built here
  against CRAN's binary, works until its first C++ error that reaches R,
  and that error ends R instead. CRAN today: 3,507 of 26,182 source
  packages have Rcpp in LinkingTo (1,413 of them also RcppArmadillo).
- **F-W2.4 V the reverse** (CRAN's binaries of units, plyr, RcppRoll on
  the Rcpp built here) is undefined as well: build 19, all of it worked;
  build 21, plyr's failed conversion printed its R error and then spun
  (459 s of CPU in 8 min, killed by hand). CRAN binaries on CRAN's Rcpp
  (the control) work on both builds, errors included.
- **F-W2.5 V build 19 has it.** Every result above is the same on the
  published build 19 and on the build-21 tree, except F-W2.4's plyr
  row (fw2tiny ran on build 21 only). Not a build 20 or 21 regression; it is F8 of b13-env-ci
  (cppFunction's exception against a binary Rcpp, 2026-11-24) at load
  time.
- **F-W2.6 V defaults.** Build 19 and build 21, Rscript without
  `--vanilla`: `.Platform$pkgType` "source", `getOption("pkgType")`
  "source", `R_PLATFORM_PKGTYPE` unset, install.packages' `type`
  default `getOption("pkgType")`, repos `@CRAN@`. `install.packages("Rcpp")`
  builds Rcpp here (152 s, no MD5 file). With `R_PLATFORM_PKGTYPE=
  win.binary`: "win.binary" / "both", and the same call installs CRAN's
  zip (2 s, MD5 file). So a user meets F-W2 only after choosing
  binaries: the opt-in, `type = "win.binary"`, or a zip file.
- **F-W2.7 V detection.** CRAN's Rcpp.dll holds 148 `GCC: (GNU) 14.3.0`
  idents; the Rcpp.dll built here (zig's clang) holds none.

| ID | decision | options | why | who, date |
|---|---|---|---|---|
| G36-D17 | what to do about F-W2 now | (a) a warning at R CMD INSTALL when the package's LinkingTo Rcpp has a gcc-built Rcpp.dll (patch 0034); (b) the same as an error; (c) rebuild that Rcpp from source first, automatically; (d) a Windows branch of patch 0022 at load (needs rzig's libc++ marker in Windows packages and an immediate warning, since the crash comes in the same top-level call); (e) record only | (a): it changes no behaviour, names the cause and the way out before the build, and is the narrow part that is clearly right; (b) and (c) are policy (they block or replace what the user chose), (d) is wider (rzig and R, every C++ DLL) and also covers the reverse, F-W2.4. Chosen: option 1 of the menu below (source stays the default, the warning, a README note); options 2 to 4 stay open for a later build | r-zig main session under the user's away mandate, 2026-12-25 |

Policy menu for the user (not implemented):

1. **(recommended) Keep "source" as the Windows default** (decision of
   2026-11-14 stands; F-W2.6 shows it holds) **plus patch 0034's
   warning**; document in the README that the binary opt-in needs Rcpp
   from source.
2. As 1, and make 0034's warning an error unless the user sets a
   variable (CRAN compatibility: blocks an install that Rtools' R
   allows, but whose result crashes at the first C++ error).
3. As 1, and make install.packages() with binaries on keep Rcpp (and
   packages that link to it) from source: a binary of Rcpp is never
   taken (narrow policy in utils, on Windows only).
4. As 1, plus option (d): a load-time check for gcc- and zig-built C++
   DLLs in one session (also catches F-W2.4 and sourceCpp).

Tests:

| where | what | result |
|---|---|---|
| win2025, build 19 (`fw2/out1/b19.log`) | probe.sh: defaults, 4 x units/plyr/RcppRoll combinations, RcppArmadillo cppFunction | as F-W2.2-F-W2.6; fw2tiny failed to compile (`Rcpp::demangle` is `::demangle`; fixed for take 2) |
| win2025, build-21 tree + patch 0034 (`fw2/out2/vm-b21.log`) | build, toolchain, probe.sh with fw2tiny | build rc 0 (495 s); results as above; the 0034 warning in the installs of fw2tiny, units (twice) and plyr against the binary Rcpp, none against Rcpp built here, none for RcppRoll |
| delta (linux), R 4.6.2 slim | `fw2-unit.R`: `.rzig_rcpp_runtime` from the patched install.R with CRAN's real Rcpp.dll, an Rcpp.dll without the ident, no DLL, another package | one warning, for CRAN's only; install.R parses |
| delta (linux) | 0001-0033 then 0034 on a fresh R-4.6.2 | applies |
