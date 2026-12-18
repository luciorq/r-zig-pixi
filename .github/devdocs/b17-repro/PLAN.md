# Build 17: reproducible R trees, the build tools' sources as packages

Build 17's first changes (started 2026-12-08). The user's goal for
reproducible builds (the just-works lane's P54): the same bytes from two
builds at one path now, then independence from the build path and the
host in measured steps. Records: the lane's
`.github/devdocs/feat-just-works/REPRODUCIBLE_BUILDS.md` (R1 to R7, the
packages' own causes) and its F59, F60, F63 to F73.

## What changed

1. **R's code and help databases hold no build directory** (patch
   0023-path-free-install-records; the lane's R1 and R2, B16-D79).
   `tools:::makeLazyLoading` saves the package's name in the namespace
   information when no `set.install.dir` is given, which covers R's own
   packages, and `R CMD INSTALL` passes the name, staged or not; R never
   reads that saved path. `.install_package_Rd_objects` works in the
   package's source directory with relative names (`./man/x.Rd`) and
   sets each Rd srcfile's working directory to `.`, as build.zig
   already did for R's own help.
2. **R's own library carries no build time** (patch
   0024-source-date-epoch-times, and fetch.zig). methods' class
   `sourceEnvironment` and tools' `Rd2HTML` help take
   `SOURCE_DATE_EPOCH` when it is set (Guix patches the same places);
   fetch.zig gives a file it patches back its archive time, since an Rd
   file's srcfile record holds its file's time.
3. **rzig names every libstdc++ library a C++ link uses** on linux
   (`ziglibs.libstdcxxLibraries`): terra's link uses GDAL and TBB, and
   the warning named TBB alone (the lane's F73).
4. **The build tools' sources as noarch packages** (B16-D76;
   `recipe-sources/recipe.yaml`): `r-zig-source-make` 4.4.1, `-zip`
   3.0, `-busybox` 6354 (tag FRP-6354-g5f09fb446) and `-pkgconf` 3.0.11,
   each the upstream archive byte for byte under
   `share/r-zig/sources/` with its sha256. `scripts/zig-toolchain.sh`
   unpacks an archive the env has (sha256 checked) into
   `build/sources/<name>` and passes `-D<name>`; without the package,
   zig fetches the source as before. sources.yaml publishes them
   (B17-D1); the env gets them once they are on universe (below).

## Measured

| check | host | result |
|---|---|---|
| R built in two directories: R's own code and help databases (70) | omega linux-64, omicron osx-arm64, delta win2025 | 0023 alone: 66 / 66 / 67 identical, the rest times; with 0024 and fetch.zig: 70 of 70 (linux-64) |
| two builds at one path, the whole slim tree | omega / omicron / delta | 2020 of 2020 / 2000 of 2000 / 1955 of 1955 identical |
| two build paths, the whole slim tree | omega | 2010 of 2020: the 10 are vendored conda libraries holding the env's prefix (libcurl, OpenSSL, Kerberos, fontconfig, glib, pango, X11) and the licences' SOURCES |
| packages from two source directories into two libraries (glue, praise, jsonlite, R6) | all three | code and help databases identical; from a moved library each loads with the right namespace path, system.file() and help |
| R CMD check of praise | omega | every check but tests (testthat not installed) |
| 148 packages at two build paths (the lane, tree 271f75c) | omega | 147 built (terra does not load against conda-forge's GDAL, intended since build 16's libc++ switch); 142 of 147 binaries identical; the 5 are cli, vctrs (KeepSource), mvtnorm (flang's path), nloptr, RcppParallel's TBB; an unchanged R uses all 147 |
| the toolchain build with the source packages in the env (dev lock, delta's local channel) | omega, delta win2025 | the four sources from the env, zig fetched only cmake; busybox.exe, make.exe, pkgconf.exe, zip.exe built |
| the four source packages on universe (sources.yaml dispatch, run 48386282952, 2026-12-09) and the lock naming them, universe only | gamma, omega | the lock's sha256 equal the served files; on omega the env holds make's and zip's archives, the toolchain unpacks them into build/sources, zig's package cache has no make or zip; toolchain-test, verify-toolchain pass |
| rzig-test, zig fmt, verify-tree, smoke | omega (and the platforms above) | pass |

One Windows run had `library/methods/Meta/package.rds` differ between
the two builds; the rerun had none: intermittent, its cause not yet
known (the once-per-wave repro compare will catch it again).

## Decisions

| id | question | options | chosen | who |
|---|---|---|---|---|
| B16-D79 | when R's two path records become patches | a build 16 as a new top PR; b build 16 after full-ci; c build 17 | c | user, 2026-12-07 |
| B16-D76 | how the build tools' sources reach the build | a mirrors and a retry now, noarch source packages in build 17; b source packages in build 16; c fetch.zig mirror lists; d a cache of zig's packages | a | user, 2026-12-07 |
| B16-D77 | what lives where | a tools and their source packages in r-zig, linked libraries in libs; b source packages in libs; c tools in libs | a | user, 2026-12-07 |
| B17-D1 | how the source packages are published | a a small workflow, sources.yaml (dispatch on main with CONDA_PUBLISH, OIDC, as conda-publish); b a hand upload; c outputs of recipe/recipe.yaml | a | user, 2026-12-08 |
| B17-1 | where makeLazyLoading's path record is set | a makeLazyLoading's default (R's own packages too); b INSTALL only (the lane's prototype) | a: build.zig lazy-loads R's own packages without the argument | implementer default (pending the user's menu), 2026-12-08 |
| B17-2 | R's two build times | a SOURCE_DATE_EPOCH when set (patch 0024); b leave them | a | implementer default (pending the user's menu), 2026-12-08 |
| B17-3 | a patched file's time | a the archive's second plus a fraction from the patched bytes (fetch.zig; review: zig's cache keys on size, time and inode); b the archive's time exactly; c the build's | a | implementer default (pending the user's menu), 2026-12-08 |
| B17-4 | the source packages' form | a one recipe, noarch, the upstream archive and its sha256 under share/r-zig/sources, names r-zig-source-*, busybox's version its FRP number; b unpacked trees; c one package for all four | a | implementer default (pending the user's menu), 2026-12-08 |
| B17-5 | rzig's mixed-runtime warning | a every libstdc++ library the link uses, in order; b the first (build 16) | a | implementer default (pending the user's menu), 2026-12-08 |

## Not in this change, open

- **recipe/recipe.yaml takes the source packages** in place of its
  own url lists (the conda build still downloads the four archives).
- **Path independence:** the vendored conda libraries' env prefix (a
  fixed same-length placeholder, or wave 17's zig-* libraries, which
  remove the copies); Fortran objects (flang-zig's next build);
  rattler-build's .conda metadata (the build time, local paths,
  library_to_package's order).
- **Packages' own causes** (cli, vctrs, nloptr, RcppParallel): the
  lane's record, no change here (P57: nothing reported upstream now).

## Note, 2026-12-14: the user's menu

The user confirmed the implementer defaults B17-1 to B17-5 as recorded
above (wave18 W18-U5; B17-5 with the other mixed-runtime checks,
W18-E4).
