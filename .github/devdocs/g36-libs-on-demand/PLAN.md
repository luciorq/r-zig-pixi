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
| needs map | `zigbuild/libs/needs-<subdir>.tsv` -> `R_HOME/etc/zig-libs-needs.tsv` | `package libs tools`: the zig-* packages an R package's build links, and tools as `<program>:<zig-* package>` (`cmake:zig-cmake`). linux-64 (40 rows), osx-64 and osx-arm64 (22 rows each, the same), win-64 (20 rows) |
| generator and check | `zigbuild/tools/zig_libs_tables.zig` | `zig run ... -- <subdir>...` writes the manifests from the lock (downloads the packages, reads `info/paths.json`); `zig test ...` (rzig-test) checks the committed tables against the lock, offline |
| build | `build.zig` (`zig_libs_tables`, `zigLibsTable`) | copies the subdir's two files into `R_HOME/etc` (unix stage, Windows install step), each only when the repository has it |
| `.conda` reader | `zigbuild/tools/rzig/conda.zig` | the prototype's zip member and zstd window reader; `extractPkg` (pkg member into a directory), `infoFile` (one info file) |
| tables parser | `zigbuild/tools/rzig/libs_tables.zig` | std only, shared by rzig and the generator |
| fetch and cache | `zigbuild/tools/rzig/libs.zig` | `forPackage` (the preflight's step), `plan`, `fetchAll`, the cache (`Cache`), `rzig libs want/need/list/dir` |
| preflight | `check.zig` `packageIn`, `main.zig` | after the toolchain groups pass: `libs.forPackage`; exit 1 on a failed fetch; a second stdout line `R_ZIG_PACKAGE_PATH=<cache>/bin` |
| R side | patch 0009 | the check's stdout to a file (not `intern`, where 127 is R's own error); `R_ZIG_PACKAGE_PATH` first on PATH for the package, restored by `on.exit` in `do_install_source` |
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

## Not done, not run

- **macOS, Windows, linux-aarch64 not run.** Their code paths are
  written (the triple and cache root per OS; Windows' Rcmd_environ
  lines; `Library/zig-libs/<triple>` inside a Windows package; patch
  0009's PATH line with `.Platform$path.sep`) and rzig with its unit
  tests cross-compiles for all of them. linux-aarch64 and win-arm64
  have no map and install as before (G36-D9); the macOS maps are not
  run.
- **Windows risks to check first**: `R_TOOLS_SOFT` and `LOCAL_SOFT`
  name R's own zig-libs only, so sf's and terra's `Makevars.ucrt`
  copying `$(R_TOOLS_SOFT)/share/gdal` and `share/proj` would miss a
  zig-gdal fetched into the cache; downloads.zig's Makevars.site blocks
  should now find a fetched module through `PKG_CONFIG_PATH` (not run).
- **No map for most of CRAN**: the maps hold the packages whose logs
  linked a zig-* library (40 on linux-64, 20 on win-64). A package that
  needs one and is not in the map fails as before.
- **Certificates**: download.zig loads the system's roots and
  `SSL_CERT_FILE`; a host without system roots needs `SSL_CERT_FILE`
  (R's `R_ZIG_CA_BUNDLE` file works); its child process gets the
  process environment, not rzig's map.
- **A user Makevars or `R_ZIG_NO_PREFLIGHT=1`** skips the preflight and
  the fetch with it (patch 0009 as before).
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
