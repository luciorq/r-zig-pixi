# b17-winac: autoconf configure scripts on Windows (ND-8)

On Windows, R CMD INSTALL runs a package's `configure.win` or
`configure` through the toolchain's busybox-w32 sh. Two gaps stopped
the packages whose configure is autoconf's, or tests `uname`, unless
the user set things by hand (b15-native ND-8; the stress runs' F53,
F59, F61):

- busybox-w32 answers `uname -s` with `Windows_NT`, which
  config.guess does not know and hand-written scripts do not test for
  (they test `*MINGW*`, as MSYS2's uname answers);
- autoconf's own Windows defaults are not set: PATH_SEPARATOR stays
  `:`, the build triple is guessed, executables have no `.exe`, and
  libtool asks the linker what it is.

Of 808 packages, two run an autoconf configure on Windows (Rgraphviz,
Rmpfr); Rduckhts' hand-written configure.win tests uname (the lane's
F61, F59).

## Change

- busybox patch 0005 (`zigbuild/busybox/patches/`): `uname -s` answers
  `MINGW64_NT-<major>.<minor>-<build>`, as MSYS2's; `uname -o` stays
  `MS/Windows`, which tells busybox's sh from MSYS2's (`Msys`).
  Registered in zigbuild/busybox/build.zig and
  zigbuild/toolchain/busybox.zig, which test that the lists agree. The
  patches apply whichever way the source arrives (zig's fetch, the
  r-zig-source-busybox package, the conda recipe's -Dbusybox).
- `etc/config.site`, written by build.zig (`configSite`), for Windows
  trees: `ac_executable_extensions=.exe`, the build triple
  `<arch>-w64-mingw32` unless the script was given `--build`,
  `lt_cv_prog_gnu_ld=yes`, and `AR` the toolchain's ar unless set.
- `etc/Rcmd_environ` on Windows: `CONFIG_SITE` is that file unless the
  user set one, and `PATH_SEPARATOR` is `;` unless set.
- Tests expect `MINGW64_NT` and `MS/Windows`: recipe/test-build-tools.R,
  scripts/verify-toolchain.sh, scripts/verify-bundle.sh (btTools),
  scripts/wheel-test-windows.py. scripts/verify-tree.sh checks the new
  Rcmd_environ lines and config.site.

## Measured

| check | host | result |
|---|---|---|
| toolchain (busybox with patches 0001-0005), verify-toolchain, build, verify-tree, smoke, package-toolchain, unpack-toolchain, compile-tree | delta win2025 VM (main 1de5d01 plus this change) | pass; verify-toolchain: "sh says MINGW64_NT, MS/Windows, x86_64" |
| `R CMD sh`: uname -s, -o, -m and the environment | delta win2025 VM | `MINGW64_NT-10.0-26100`, `MS/Windows`, `x86_64`; CONFIG_SITE the tree's etc/config.site, PATH_SEPARATOR `;`; the toolchain's sh with PATH = System32 alone answers the same |
| install from source with no CONFIG_SITE or PATH_SEPARATOR set (stress.R, 6 jobs, Bioconductor dependencies resolved) | delta win2025 VM | Rgraphviz (the site file loaded 3 times; `agopen` lays out a 3-node graph), Rmpfr (`mpfr(1,120)/3`), Rduckhts (passes its shell check, which failed on 2026-12-06; attaches), data.table, Rcpp, jsonlite: install and load |
| fmt, ast-check, bash -n, py_compile, toolchain-test, rzig-test, build.zig compiles | omega (main aac8180 plus this change) | pass |

Rgraphviz also needs zig-libltdl's header (libs' package, from its
local channel in the run above); with conda-forge's libraries it is
the same as before.

Not run: recipe/test-build-tools.R (the conda package), the wheel test,
verify-bundle.sh's btTools part.

Rgraphviz's build triple came from config.site, so the run does not
show config.guess answering from the new uname alone.

## Findings

| id | tag | finding |
|---|---|---|
| W1 | V | The first build.zig of this change did not compile (a local constant named `build` shadowed the build function, and a string was joined at run time); `zig fmt` passed it. The fix is a switch on the architecture that calls a comptime function. zig ast-check catches both. |

## Decisions

| id | question | options | chosen | who |
|---|---|---|---|---|
| ND-8 | how autoconf configure scripts get their Windows settings | a an R-shipped site file and PATH_SEPARATOR by default, and uname answers MINGW64_NT as MSYS2's; b the settings only; c leave as is | a | user, 2026-12-08 |
| W-D1 | uname -o | a keep `MS/Windows` (tells busybox's sh from MSYS2's); b `Msys` | a | implementer default, 2026-12-08 |
| W-D2 | a user's own CONFIG_SITE or PATH_SEPARATOR | a it wins (`${VAR-default}`); b R's always | a | implementer default, 2026-12-08 |
