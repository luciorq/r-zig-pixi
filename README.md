# r-zig-pixi

R, built with the [Zig](https://ziglang.org) toolchain
(`zig cc`/`zig c++` in place of a system compiler) and driven end-to-end
through [pixi](https://pixi.sh). The build makes conda packages, Python
wheels and standalone archives (Platforms). There is one dependency
graph, not a system compiler toolchain plus a separate build system.
pixi resolves the build's programs and libraries from conda-forge, Zig
included, and from prefix.dev's `universe` channel. `universe` has LLVM
flang and libomp ([flang-pixi](https://github.com/luciorq/flang-pixi)'s
zig-built LLVM 23.1.5) and the static `zig-*` libraries R links
(libs-zig-pixi's). `zig build` fetches R's source from CRAN and
zig-toolchain-core (the target table, and rzig's shared rules and
shims), which `build.zig.zon` names by url and hash. Each is checked
against a pinned hash. The standalone toolchain build also fetches
upstream zig (PyPI's `ziglang` wheel) and the source of a tool it
compiles when the env has no package of it.

## Goals

R and its packages built with one toolchain, Zig, on every platform,
installable without a system compiler or Rtools (on macOS, building R
itself needs the macOS SDK, and package builds use it when present), and packages with
C++, Fortran or system libraries building from source. The goals and
the working principles (simplicity first, no host leakage, a layered
toolchain, both zigs, evidence over job status, careful releases) are
in [.github/devdocs/CONVENTIONS.md](.github/devdocs/CONVENTIONS.md#goals-and-principles).

## Platforms

The same R on six platforms, through every channel:

| | linux-64 | linux-aarch64 | osx-64 | osx-arm64 | win-64 | win-arm64 |
|---|---|---|---|---|---|---|
| conda packages on prefix.dev `universe`: r-zig, r-zig-base, -graphics, -translations, -tcltk, -openblas, -compilers, -build-tools, -extras, -toolchain, -recommended (and r-zig-slim, an empty compatibility package) | yes | yes | yes | yes | yes | yes |
| Python wheels: r-zig, -compilers, -build-tools, -extras, -toolchain, -recommended (not on PyPI yet) | manylinux2014 | manylinux2014 | macOS 13 | macOS 13 | win_amd64 | win_arm64 |
| standalone archives: the base, the graphics, translations, tcltk and openblas add-ons, the recommended packages, the compilers, build-tools and extras groups (a GitHub Release; none published yet) | yes | yes | yes | yes | yes | yes |
| linux binary package repository (experimental; not published yet) | yes | yes | no | no | no | no |
| Rust for R packages ("Rust and Go packages") | conda-forge's or rustup's | conda-forge's or rustup's | conda-forge's or rustup's | conda-forge's or rustup's | rustup's gnu or gnullvm host | rustup's gnullvm host, checked by cross builds and one probe run |
| CI runner | ubuntu-26.04 | ubuntu-26.04-arm | macos-26-intel | macos-26 | windows-latest | windows-11-arm |

What differs, and why:

- readline is in R on linux and macOS only: Windows R has its own
  console line editing. Memory profiling (`Rprofmem()`) is on on Windows
  and off on unix, as in CRAN's R.
- On Windows `png()`, `jpeg()` and `tiff()` are in the base; on linux
  and macOS they come with the graphics add-on (Add-ons).
- No r-zig-tcltk, r-zig-translations or r-zig-openblas wheel: the
  r-zig wheel is the base and the graphics add-on. Tcl/Tk, the
  translations and OpenBLAS come with the conda packages and the
  standalone archives.
- OpenMP is on in every wheel, as in every R here: R's libomp runs
  beside another OpenMP runtime in one Python process (torch's and
  scikit-learn's own LLVM libomp, MKL's; Add-ons, "OpenMP beside another
  runtime"). Before build 19 the macOS and Windows wheels had no OpenMP.
- The binary package repository serves linux only (`repo/README.md`).
- macOS: R and compiled packages run on macOS 13 or newer; compiling
  packages needs macOS 15 or newer, zig 0.17's floor for its own
  binary. Building R itself needs the macOS SDK.
- linux: glibc 2.17 or newer.
- Rust on Windows on ARM: R's lines for rustup's
  `aarch64-pc-windows-gnullvm` host are checked by cross builds and by
  one run of the Windows on ARM probe, for build 15's release
  (`stress/README.md`).
- The per-user library's name on Windows on ARM is `win-aarch64-zig`
  (R's machine name), not the conda subdir's `win-arm64`.

A seventh target, WebAssembly (`emscripten-wasm32`), is cross-built on
linux-64 and ships as conda packages only: R for node and browser pages,
and on linux-64 the R that builds packages for it (R on WebAssembly).

## Use cases

### Install R from the built conda packages

The packages target `linux-64`, `linux-aarch64`, `osx-64`, `osx-arm64`,
`win-64` and `win-arm64` (Windows on ARM), and are published to the
`universe` channel on prefix.dev.
The channel is public: adding it is all it takes, with no login.
A release is published by hand, not on every merge: universe's newest
is build 20 (R 4.6.2, all six platforms and emscripten-wasm32,
published 2026-12-30). Build 19 was the first with `r-zig`, `r-zig-base`
and the add-on packages below; until build 18 the R package was
`r-zig-slim`. Build 21 is next and is not published yet: a line here
that says "build 21" describes this repository's tree, not universe's
packages. `win-arm64` is published since build
11: R and the groups go through the same CI steps as `win-64`, on
GitHub's `windows-11-arm` runner. Its build tools are aarch64 builds
since build 15 (until build 14 they were MSYS2's x64 binaries, run
under x64 emulation).

```bash
pixi init my-r-project
cd my-r-project
pixi workspace channel add --prepend https://prefix.dev/universe
pixi add r-zig
pixi run Rscript -e 'R.version.string'
```

`--prepend` matters: universe must come before conda-forge. r-zig-base
(which r-zig brings) and r-zig-compilers depend on `llvm-openmp`'s `zig_*` build,
flang-pixi's libomp (LLVM 23.1.5), which only universe has; conda-forge
has an `llvm-openmp` too. With pixi's default (strict) channel priority
the first channel that has a package name is the only one it takes that
package from, so with conda-forge first the solve finds no `zig_*` build
and fails. r-zig uses this
libomp on every platform: it is the one R is built and tested with, and
conda-forge's win-arm64 `libomp.dll` breaks parallel regions with more
than six shared variables (data.table crashed).

With conda, mamba or micromamba, list universe first the same way
(mamba and micromamba take the same arguments):

```bash
conda create -n r-zig --override-channels -c https://prefix.dev/universe -c conda-forge r-zig r-zig-toolchain
conda activate r-zig
Rscript -e 'R.version.string'
```

`--override-channels` keeps the channels a `.condarc` lists (such as
`defaults`) out of the solve.

There is one R per platform, built with everything (from build 19 on;
before it there were three variants, slim, full and minimal). What an
environment has installed decides what R can do there: the base, and
four add-ons, which are files R finds when they are there (Add-ons).

- `r-zig` is the R people expect: it holds no file and brings
  `r-zig-base` and three of the add-ons, `r-zig-graphics`, `r-zig-translations`
  and `r-zig-tcltk`, all of the same build.
- `r-zig-base` is the small one: R alone, with ICU, libdeflate,
  readline (linux and macOS) and OpenMP, and none of the add-ons' files.
  On linux and macOS it has no `png()`. Add the add-ons you need one by
  one.
- `r-zig-graphics` brings R's cairo graphics module and the fonts
  (`png()`, `jpeg()`, `tiff()`, `svg()`, `cairo_pdf()`),
  `r-zig-translations` R's messages in other languages, and
  `r-zig-tcltk` R's tcltk package with conda-forge's `tk`.
- `r-zig-openblas` makes OpenBLAS R's BLAS (BLAS, below). It is not in
  `r-zig`: results can differ from R's reference BLAS in the last bits,
  so it is asked for by name.
- `r-zig-slim`, the R package before build 19, stays as an empty
  package that brings `r-zig-base` and `r-zig-graphics`, so an
  environment that names it keeps working.

```bash
pixi add r-zig-base           # the small R
pixi add r-zig-graphics       # + png(), jpeg(), tiff(), svg(), cairo_pdf() and the fonts
pixi add r-zig-translations   # + R's messages in other languages
pixi add r-zig-tcltk          # + R's tcltk package
pixi add r-zig-openblas       # OpenBLAS as R's BLAS
```

An add-on installed into the environment of an R session that is
already running is there at once: `capabilities()` answers from the
installed files, and `png()` works after `pixi add r-zig-graphics` with
no restart. The translations are the exception: they take effect in a
new session.

R, with or without add-ons, runs R and installs packages that need no
compiling (R-only source packages and binary packages). `r-zig-base`
carries rzig, the compiler front end R's Makeconf names (a program in
`R_HOME/bin/toolchain`; CRAN's R package `rzig`, Zig bindings for R
packages, shares only its name); the compilers, the
build tools and cmake are three groups, each a package that pins the
exact `r-zig-base` build. To compile packages, add r-zig-toolchain
(r-zig-compilers, r-zig-build-tools and r-zig-extras):

```bash
pixi add r-zig-toolchain
pixi run Rscript -e 'install.packages("data.table", repos = "https://cloud.r-project.org")'
```

R sets no CRAN mirror, as upstream R: from the shell
`install.packages()` needs `repos` (or `options(repos = ...)` in an
`.Rprofile`).

On Windows `install.packages()` builds from source by default
(`getOption("pkgType")` is `"source"`). CRAN's Windows binaries are
built with gcc and libstdc++, r-zig's packages with zig and libc++: a
package compiled here against CRAN's binary Rcpp ends R at its first
C++ error (units does at load). If you opt into binaries
(`R_PLATFORM_PKGTYPE=win.binary`), install Rcpp from source first,
`install.packages("Rcpp", type = "source")`; `R CMD INSTALL` warns
when a package links to a gcc-built Rcpp (patch 0034; F-W2 in
`.github/devdocs/g36-libs-on-demand/PLAN.md`).

- `r-zig-compilers` (zig 0.17, LLVM flang 23.1.5, OpenMP; on linux also
  gcc's libstdc++ headers, from libstdcxx-devel_linux-*) alone installs
  packages that have no configure script and whose Makevars only sets
  variables. It also compiles such code at run time (`R CMD SHLIB`:
  Rcpp's `sourceCpp()`, inline, TMB, knitr's engines) with no make: R
  builds both with `rzig build`. Once pkgbuild or pak is installed,
  their compiler check passes too.
- `r-zig-build-tools` (GNU make, Info-ZIP zip and pkgconf; on linux
  and macOS pkgconf is on `R CMD`'s `PATH` only; on Windows also rzig's
  sh, sed, awk, grep, find and coreutils (its applets, MIT, since build
  20), busybox-w32's tar, gzip, unzip, xz and patch, r-zig's cygpath
  and rzig as rustc's dlltool; all built from
  source with zig, no MSYS2 since build 15; "The toolchain's programs"
  below lists them) is for configure
  scripts, Makevars rules and Objective-C. Installing pkgbuild, pak,
  devtools or the packages cpp11's `cpp_source()` requires from source
  needs it once: processx has Makevars rules, and ps and pak have
  configure scripts. On Windows CMake's default generator is Unix
  Makefiles and `CONFIG_SHELL` is `sh` under R CMD. From build 20 on
  `sh.exe` and `bash.exe` are rzig, with its applets inside: one shell
  (`sh` follows dash and takes bash's reading where dash reports an
  error; `bash` follows bash 5.3) and sed, awk, grep, find and
  coreutils, 82 names (`zigbuild/tools/rzig/applets/README.md`). Until
  build 19 the shell and these tools were busybox-w32's. The shell
  reads MSYS2-style `/c/...` paths, for packages that ask for CMake's
  MSYS Makefiles themselves (RcppParallel's TBB build). Such a path
  works as a program, as a `cd` target, as a redirection's target, as
  a file operand of `test` and `[`, and as a whole argument of the
  applets that take file names (cat, cp, rm, ls, ...). In the
  arguments of a native program the shell converts it as MSYS2 does
  (`/c/x`, `-I/c/x`, `VAR=/c/x`), with these limits: a bare `/c` stays
  a switch, as in `cmd /c`; an argument with a quote or a glob
  character is not converted; a path list `/c/a:/d/b` becomes
  `C:/a:/d/b`, not `C:\a;D:\b`. `MSYS_NO_PATHCONV` turns the
  conversion off and `MSYS2_ARG_CONV_EXCL` names arguments to leave
  alone, as in MSYS2. An environment value is not converted, and echo,
  printf, grep, sed and awk get the path unchanged. There is no mount
  table: `/usr/bin` and `/tmp/x` stay as written, and a command
  written `/bin/NAME` or `/usr/bin/NAME` runs the applet NAME when the
  drive has no such file. Every applet name but `sh` and `bash`
  (`seq`, `stat`, `nproc`, `realpath`, `[` and `gawk` among them) is
  r-zig's small launcher, which starts `sh.exe --rzig-applet NAME`, so
  R's `system2()` and CMake start them by name too. `tar`, `gzip`,
  `gunzip`, `zcat`, `uncompress`, `xz`, `unzip` and `patch` are the
  same launcher, which starts `busybox.exe` (busybox-w32). `cygpath`
  converts drive paths (`-u`, `-w`, `-m`, `-a`, `-p`) without a mount
  table; `-u` gives `C:/dir`, the form rzig's sh uses. `uname -s` says
  `MINGW64_NT-*`, as MSYS2's MINGW64 shell does, so configure scripts
  that ask uname take their Windows path (from build 16; `uname -o`
  says `Msys` from build 20, `MS/Windows` before), and R CMD gives
  autoconf a site file and `PATH_SEPARATOR=;` (`etc/config.site`,
  unless `CONFIG_SITE` is set). A script that needs MSYS2 itself (its
  mount table, MSYS2's own programs) needs an MSYS2 userland (below).
  The shell sees R's environment as R holds it, whatever started R:
  `HOME`, `TMPDIR` or `JAVA_HOME` keep their backslashes (`C:\...`),
  as `R CMD config` prints them (MSYS2's sh turns `HOME`, `TMP`,
  `TEMP` and `TMPDIR` into `/c/...`;
  `.github/devdocs/b15-native/PLAN.md`, ND-J6). In a glob
  (`ls $LOCAL_SOFT/lib/libjpeg.*`) or a `case` pattern, rzig's sh
  reads a backslash that comes from a variable as text, so such a
  value matches there (until build 19 busybox's sh read it as an
  escape; F84). In a sed or grep expression its backslashes are
  escapes and the path does not match, so set `LOCAL_SOFT` and other
  paths a package's scripts read with `/` (`C:/...`). GNU make decides as MSYS2's make (Rtools') does
  which lines go to the shell: r-zig's patch
  (`zigbuild/make/patches/`) gives make for Windows unix make's shell
  metacharacters and builtins (`.github/devdocs/b15-native/PLAN.md`,
  CX-J1). A recipe line or `$(shell ...)` command with no shell
  metacharacter (`~` and `!` among them) and no shell builtin first is
  started by make itself, `echo` included: its arguments are passed as
  written, a backslash path whole (a backslash before `\`, `'`, a blank
  or a metacharacter quotes it). Any other line goes to sh, which reads a
  backslash as an escape, as under Rtools: `echo C:\PROGRA~1\x` prints
  `C:PROGRA~1x`. make is built with `-DBATCH_MODE_ONLY_SHELL`
  (`zigbuild/make/build.zig`): a line for sh goes to it through a
  temporary file, not a command line, so a package DLL link with several
  hundred objects (igraph) stays under Windows' command-line limit
  (`.github/devdocs/b14-l4/PLAN.md`, F39, U6). A line make starts
  itself is a command line and meets that limit: an `echo` of more than
  32k characters with no metacharacter fails (`e=87`), where MSYS2's
  echo has no limit (CX-J1, F73).
- `r-zig-extras` (cmake, conda-forge's) is for packages that build a
  bundled library with CMake (nloptr, for example).
- No group holds MSYS2 since build 15 (until build 14 the build tools
  were MSYS2's, conda-forge's m2 packages). For a package whose Windows
  scripts need an MSYS2 userland, set R's own `R_CUSTOM_TOOLS_PATH` to
  Rtools45's or Git for Windows' `usr\bin`, then R's build tools'
  `usr\bin` (`R_HOME\bin\toolchain\usr\bin`; in a conda env
  `Library\lib\R\bin\toolchain\usr\bin`) for their pkg-config and
  zip, separated by `;`, and `CMAKE_GENERATOR=MSYS Makefiles` (with
  pixi, in `[activation.env]`). It replaces the build tools on R's
  `PATH`, the same with the conda packages, the standalone archives and
  the wheels.
- `r-zig-native-tools` (Windows): build 14's opt-in native set, which
  is `r-zig-build-tools` itself since build 15. Build 15 kept the name
  as an empty package that depends on `r-zig-build-tools`; build 16
  drops it. An environment that has it keeps build 15's empty package,
  which no package depends on, and which holds `r-zig-build-tools` (and
  so R) at build 15: `pixi remove r-zig-native-tools`, then
  `pixi add r-zig-build-tools` if the environment lacks it, moves on.

r-zig-toolchain has the three groups from the start.

`R CMD config` needs no group, on every OS: R CMD runs rzig, which reads
Makeconf and the site's and user's Makevars itself, with no make and no
sh (pkgbuild, pak and configure scripts call it first; rstan after each
`stan_model()` compile). A Makevars construct only make can evaluate
(`$(shell)` in a `:=`, `define`, `!=` and the like) makes it exit 2,
naming the construct, file and line.

R's 15 recommended packages (MASS, lattice, Matrix, nlme, survival,
mgcv, boot, cluster, codetools, foreign, KernSmooth, rpart, class, nnet,
spatial) are not in r-zig-base, and r-zig does not bring them. They are
the package `r-zig-recommended`, built with the same R and compilers and
pinned to the exact `r-zig-base` build; nothing depends on it, r-zig and
r-zig-toolchain included. It needs no group to use:

```bash
pixi add r-zig-recommended
```

R's tcltk package is the add-on `r-zig-tcltk` (a package of its own
since build 13; win-arm64 too from build 15), pinned the same way and
bringing conda-forge's `tk` 8.6. r-zig brings it; beside r-zig-base
alone:

```bash
pixi add r-zig-tcltk
```

Without it `capabilities("tcltk")` is `FALSE` (from build 19 on; before
it the answer was `TRUE` whatever was installed) and `library(tcltk)`
says the package is not installed.

Without a group, an install that needs it stops with a message naming the
package to add; without cmake it is only a note, since whether a
package's build runs cmake is not known before it runs (its configure
then decides). In an environment used without activation (an IDE
pointed at `<env>/bin/R`), the build tools are not on `PATH`: activate
the environment (`pixi shell`, `conda activate`) or start R with
`pixi run`.

- If pak or pkgbuild says it could not find the tools, run
  `pkgbuild::check_build_tools(debug = TRUE)`: rzig's text names what to
  install. A pak session that checked before r-zig-compilers was
  installed keeps its answer: restart R.
- pak checks for a compiler before every source package, R-only ones
  too, so with R alone (no r-zig-compilers) it installs no source
  package: `install.packages()` does.
- On Windows, Rtools is not needed: r-zig's build tools take its place.
  R puts the build tools first on `PATH`, in R and under `R CMD`,
  whatever `PATH` holds; set `R_CUSTOM_TOOLS_PATH` to use others (an
  MSYS2 userland, above). pkgbuild's
  "Rtools is required" warning, printed by `with_build_tools()` callers
  such as devtools, can be ignored. With the tools first, R code's `system()` and `Sys.which()`
  still find `find`, `sort`, `expand`, `hostname`, `timeout`, `whoami`,
  `tar` and `bash` (WSL's) in System32, as with R's own installer and
  Rtools; sh, make and configure scripts get the build tools'.
- On Windows, under `R CMD`, `R_HOME\bin\toolchain` (rzig's `gcc.exe`,
  `g++.exe`, `ar.exe`, ...) is on `PATH` too, after the build tools, as
  Rtools puts its compiler directory there: a package's own makefile
  that runs `gcc` or `ar` by name finds rzig's (b16, B16-D57). rzig's
  sh has no `ar` applet (build 20), so a script's `ar` is rzig's
  `ar.exe`. `R CMD` still sets `BB_OVERRIDE_APPLETS` to `;ar`, appended to
  a value you set: rzig's sh ignores it, and a busybox-w32 sh reads it
  (an applet after the `;` yields to a program of its name on `PATH`;
  busybox's own `ar` knows `x`, `p`, `t` and `r` only).
- On Windows, R's DLLs come from the environment's `Library\bin`.
  Without activation, start R as `<env>\Library\lib\R\bin\R.exe` or
  `Rscript.exe`, which put `Library\bin` on `PATH` first; `bin\x64\`'s
  programs (`R.exe`, `Rterm.exe`, `Rscript.exe`) and `Library\bin\R.bat`
  need activation or `Library\bin` on `PATH`. On Windows on ARM R has no
  sub-architecture, as CRAN's aarch64 R: `bin\` holds the programs
  themselves (no `bin\x64\`), and they need activation or `Library\bin`
  on `PATH` too.
- On Windows, a package DLL links Winsock (`ws2_32`) by default, after
  the package's own libraries: a package that calls `htons` without
  naming `-lws2_32` (ragg with a conda environment's libraries) links
  (whether Rtools' libraries bring it for CRAN is not verified). A DLL
  imports from it only what it calls.
- On linux and macOS, `R CMD` (and so `install.packages()` of a source
  package) finds r-zig's `patch` first on `PATH`
  (`R_HOME/bin/toolchain/rcmd`): rzig, which applies unified diffs by
  GNU patch 2.8's rules (offset, fuzz, `.orig` and `.rej` files, exit
  status 1 and 2). It knows GNU patch's common options; any other option
  (context or ed diffs, `-o`, `-D`, merging) stops with exit status 2
  and names the option. A plain R session's `system("patch ...")` gets
  the host's, as with CRAN's R. On Windows `patch` is busybox's.
- On linux and macOS, `R CMD` also finds rzig as `curl` first on `PATH`
  (`R_HOME/bin/toolchain/rcmd`). While a package installs, it refuses
  the URLs `download.file()` refuses (`etc/r-zig-downloads.txt`, "No
  prebuilt downloads" below) with the same message and exit status 1;
  every other call runs the next `curl` on `PATH` with the same
  arguments (none: exit status 127). There is no `wget`. A plain R
  session's `system("curl ...")` gets the host's curl. Windows has no
  rzig as `curl`.
- On Windows, `pkg-config` and `pkgconf` are pkgconf 3.0.11, built from
  source with zig into `R_HOME/bin/toolchain/usr/bin` (the build tools,
  on both channels). Under `R CMD`, R's `etc\Rcmd_environ` puts
  libs-zig-pixi's `.pc` files first on `PKG_CONFIG_PATH`, always
  (`Library\zig-libs\<triple>\lib\pkgconfig` of R's environment, when
  `zig-*` packages are installed there); after them comes the
  `PKG_CONFIG_PATH` the environment set, else R's own environment's
  `Library\lib\pkgconfig` and `Library\share\pkgconfig`, so a conda or
  pixi environment's libraries are found with or without activation.
  `PKG_CONFIG_LIBDIR`, unless set, is zig-libs' directory and R's
  environment's two, which a package that sets `PKG_CONFIG_PATH` itself
  still finds (s2's `Makevars.win`). For
  another libraries environment set
  `PKG_CONFIG_PATH=<env>\Library\lib\pkgconfig`. pkgconf
  also reads the registry key `Software\pkgconfig\PKG_CONFIG_PATH`, and
  drops from its output the `-I` directories named in `INCLUDE`,
  `CPATH`, `C_INCLUDE_PATH` and `CPLUS_INCLUDE_PATH` and the `-L` ones in
  `LIBRARY_PATH`. Neither R's install path nor that environment's path
  may contain spaces (pkg-config escapes them, and some packages'
  scripts then split), and keep R's install path and `TMPDIR` short:
  rzig's sh and applets, busybox, make and zip take paths past Windows'
  260 characters with Windows' long-path setting (`LongPathsEnabled`)
  off or on (r-zig's patches to busybox, make and zip; a package's deep
  cargo target directory needs them), but Windows starts no program in
  a current directory that long: rzig's sh can `cd` into one, a
  program it starts there fails (exit status 126), and with the
  setting off `make -C` into one fails. R itself takes such paths only
  with that setting on.
- From Git Bash on Windows (`MSYSTEM=MINGW64`), `R CMD` still puts the
  build tools first on `PATH`, and configure scripts run rzig's sh,
  not Git's bash; packages build either way. Run builds from R
  (`R CMD INSTALL`, `install.packages()`), not with the toolchain's make
  from Git's bash.
- A TMB installed by an earlier r-zig build (universe's build 8 or before)
  keeps make, as it keeps a copy of R's own SHLIB code: reinstall it.
  TMB's `precompile()` speeds up only the recompiles of one model name:
  each new name compiles the precompiled library again (about 45 s on
  linux-64) and keeps one more object (about 4 MB) in zig's cache. Where
  the build tools are installed, `R_ZIG_PKG_BUILDER=make` restores make's
  reuse. TMB 1.9.25's default `precompile()` does not compile, with GCC as
  with zig; `precompile(all = FALSE)` does.

`R_ZIG_PKG_BUILDER` chooses who builds a package's compiled code:
`auto` (unset) builds with `rzig build` where the call qualifies and
with make otherwise; `make` sends every `R CMD INSTALL` and `R CMD
SHLIB` to make (the build tools then are needed); `zig` never runs
make, and a package or call that needs it (a `src/Makefile`, a
Makevars rule, a Makevars value with an automatic variable such as
`$@`, or on Windows a per-file `<file>-CPPFLAGS`) stops with the
reason. `R_ZIG_JOBS=<n>` sets `rzig
build`'s parallel jobs; unset, it takes `MAKEFLAGS`' `-j<n>`. Details:
`.github/devdocs/feat-zig-pkg-build/PLAN.md`,
`.github/devdocs/feat-shlib-rzig-build/PLAN.md`.

Before compiling a package, `R CMD INSTALL` asks rzig whether the
groups it needs are there and whether the zig found is R's zig
version (the preflight, patch 0009); `rzig build` makes the same zig
check for `R CMD SHLIB`. `R_ZIG_NO_PREFLIGHT=1` skips the preflight
and the version comparison, as rzig's message says when the zig it
finds is another version; with a user Makevars (its own compiler) the
preflight only fetches the libraries a package needs.

r-zig's on/off variables (`R_ZIG_NO_PREFLIGHT`, `R_ZIG_ENV_LIBS`,
`RZIG_TRACE`, `RZIG_KEEP_ROOT`, ...) share one rule from build 14 on: on when set to `1`, `true` or `yes` (any case);
off when unset, empty, `0`, `false` or `no`; any other value is off,
with a warning naming the variable. Before build 14 rzig took any value
but `0` as on, and the preflight any value but an empty one.

`R_ZIG_EXTRA_ENV=<env root>` names one more environment to compile
against, after R's own: rzig adds its `include/` and `lib/`
(`Library\include` and `Library\lib` on Windows) and, for a conda
environment on unix, an rpath into its `lib/`. Use an absolute path.
It is for a standalone R compiling against an environment of
libraries; pixi.toml sets it to the pixi env for this repository's dev
and test runs.

`R_ZIG_TOOLCHAIN_ENV=<env root>` (build 13 on) names an environment
that holds the toolchain when it is not R's own: rzig takes zig and
flang from its `bin/` (`Library\bin` on Windows) before the compilers
group's, and on linux libstdc++'s headers from its `lib/gcc`. It gives
no headers or libraries to packages (that is `R_ZIG_EXTRA_ENV`). From
build 15 on R puts that environment's build tools (its
r-zig-build-tools' `lib/R/bin/toolchain/usr/bin`,
`Library\lib\R\bin\toolchain\usr\bin` on Windows: make, zip and on
Windows sh and the rest) on `PATH` after R's own, in R sessions and
under `R CMD`, on every OS; cmake stays `PATH`'s, so put that
environment's `bin/` (`Library\bin`) on `PATH` for packages that need
it.

From build 16 on, R's own devices draw the generic families `sans`,
`serif` and `mono` (and `sans-serif`, `monospace`) in the bundled
Liberation Sans, Serif and Mono (zig-font-ttf-liberation, in
`<prefix>/fonts/liberation`; they come with the graphics add-on), metric
twins of Arial, Times New Roman and Courier New, so a plot has the same
text on every OS: the cairo devices (`png()`, `svg()`, `cairo_pdf()`,
`type = "cairo"`), and on Windows `windowsFonts()` and the GDI devices
(`windows()`, `png(type = "windows")`, `win.metafile()`). Without the
graphics add-on, Windows' own devices draw with the system's fonts.
Packages that
choose fonts themselves (ragg, svglite, systemfonts) keep the system's.
`R_ZIG_SYSTEM_FONTS=1` (`true`, `yes`; any case) gives upstream R's
families back. It is live in a session: `Sys.setenv()` and
`Sys.unsetenv()` take effect at the next text on a cairo device, also
one already open, and on Windows' GDI devices at the next device
opened, when `windowsFonts()` and the default family `""` change
together, on the GDI devices already open too. Expected changes, while
the switch is off: on linux without Helvetica or Arial installed, an
explicit `family = "Helvetica"` or `"Arial"` resolves to Liberation
Sans through fontconfig's metric aliases; on macOS all of R's cairo
text, explicit families, plotmath's symbols and the fallback for
characters a font lacks (CJK, emoji) included, is found through
fontconfig, not CoreText (patch 0021).

On both Windows platforms libs-zig-pixi's `zig-*` packages serve the
libraries that CRAN's Rtools45 tree holds, `regex.h` and `-lregex` (Rhtslib, so also Rsamtools)
included: zig-libgnurx, and protobuf with its `protoc` (protolite,
RProtoBuf): zig-protobuf (both from libs-zig-pixi slice 3, 2026-11-27).
On Windows rzig drops an `-l` of Rtools45's static libcurl closure that
no `-L` directory has and zig does not provide (`-lidn2 -lunistring
-lssh2 -lgcrypt -lgpg-error -lnghttp2 -lpsl`). zig-libcurl build 2
links libidn2, libunistring, libssh2, nghttp2 and libpsl itself, so with
it only `-lgcrypt -lgpg-error` are dropped (its libssh2 uses OpenSSL),
and a package that copies Rtools' link line, such as Rhtslib, still
links. `RZIG_TRACE=1` prints each one as
`lib -l<name> (dropped: Rtools curl closure)`.

### The toolchain's programs

Every program r-zig's R runs or ships to build R, run R and build a
package is one row of the kit table, `zigbuild/toolchain/kit.tsv`,
which the toolchain build, R's build, `recipe/test-build-tools.R` and
the allowed-host table (`zigbuild/tools/census.zig`) read. The conda
recipe's file lists do not read it (rattler-build cannot): a test holds
them to it (`pixi run toolchain-test`). The table below is written from
it, and a test in the same run checks it.
Where is under `R_HOME`, except in the host rows. `R_HOME` is
`Library\lib\R` on Windows and `lib/R` elsewhere, in a conda
environment and in the standalone tree. A name
has `.exe` on Windows. The phases: build-r (R's
build and its recommended packages), run-r (an R session), build-pkg (a
package build). A group is the conda package and standalone archive of
that name (`r-zig-<group>`; base is `r-zig-base`). In the from column,
"a conda package" and "a PyPI wheel" say what the standalone tree
copies or unpacks; a conda environment installs that package itself, or
the one the row names after "conda:". The host rows are the
host programs allowed on linux and macOS (W18-MS-D1 a).

<!-- the kit table: zigbuild/toolchain/kit.tsv, written by `zig run zigbuild/toolchain/kit.zig -- readme`; not edited by hand -->
| tool | names | where | OS | phases | from | group | what it is |
|---|---|---|---|---|---|---|---|
| rzig | `zig-cc`, `zig-cxx`, `zig-fc`, `zig-ar`, `zig-ranlib`, `rzig` | `bin/toolchain` | linux, macOS | build-r, build-pkg | rzig | base | rzig, r-zig's compiler front end, under the names Makeconf gives the compilers and archivers |
| rzig | `gcc`, `g++`, `zig-fc`, `zig-ar`, `zig-ranlib`, `gcc-ar`, `gcc-ranlib`, `ar`, `ranlib`, `nm`, `objdump`, `strip`, `dlltool`, `windres`, `as`, `rzig` | `bin/toolchain` | Windows | build-r, build-pkg | rzig | base | rzig under Rtools' compiler and binutils names, which Makeconf.win and CMake find beside gcc.exe |
| patch | `patch` | `bin/toolchain/rcmd` | linux, macOS | build-pkg | rzig | base | rzig as patch (wave 18 G7), on R CMD's PATH only |
| curl | `curl` | `bin/toolchain/rcmd` | linux, macOS | build-pkg | rzig | base | rzig as curl (no-downloads ND-D10): refuses a prebuilt library's URL while R CMD INSTALL runs, else runs the next curl on PATH; on R CMD's PATH only |
| zig | `zig` | `bin/toolchain/zig` | all | build-pkg | a PyPI wheel | compilers | zig, PyPI's ziglang wheel; conda: conda-forge's zig, a dependency of r-zig-compilers |
| flang | `flang` | `bin/toolchain/flang/bin` | all | build-pkg | a conda package | compilers | flang-zig's driver and flang-rt-zig's modules and runtime; conda: the packages, dependencies of r-zig-compilers |
| openmp | - | `bin/toolchain/openmp` | all | build-pkg | a conda package | compilers | llvm-openmp's omp.h and the headers beside it (Windows also libomp.lib); conda: llvm-openmp |
| libstdcxx | - | `bin/toolchain/libstdcxx` | linux | build-pkg | a conda package | compilers | libstdcxx-devel's C++ headers; conda: libstdcxx-devel, a dependency of r-zig-compilers |
| make | `make` | `bin/toolchain/usr/bin` | all | build-r, build-pkg | built from its release source | build-tools | GNU make |
| zip | `zip` | `bin/toolchain/usr/bin` | all | run-r, build-pkg | built from its release source | build-tools | Info-ZIP zip, for utils::zip() and R CMD INSTALL --build |
| applets | `sh`, `bash` | `bin/toolchain/usr/bin` | Windows | build-r, build-pkg | rzig | build-tools | rzig as sh and bash: its POSIX applets (zigbuild/tools/rzig/applets), one shell with sed, awk, grep, find and coreutils inside, MIT |
| launcher | `cat`, `cp`, `mv`, `rm`, `mkdir`, `rmdir`, `ln`, `link`, `unlink`, `touch`, `chmod`, `install`, `dd`, `du`, `ls`, `mktemp`, `readlink`, `realpath`, `stat`, `truncate`, `head`, `tail`, `wc`, `tee`, `cut`, `tr`, `tac`, `nl`, `paste`, `expand`, `unexpand`, `fold`, `sort`, `uniq`, `comm`, `join`, `split`, `tsort`, `od`, `echo`, `true`, `false`, `basename`, `dirname`, `env`, `printenv`, `pwd`, `uname`, `sleep`, `seq`, `printf`, `which`, `nproc`, `getconf`, `yes`, `id`, `whoami`, `date`, `timeout`, `test`, `[`, `md5sum`, `sha1sum`, `sha256sum`, `sha384sum`, `sha512sum`, `cksum`, `sum`, `base64`, `cmp`, `diff`, `grep`, `egrep`, `fgrep`, `expr`, `sed`, `find`, `xargs`, `awk`, `gawk` | `bin/toolchain/usr/bin` | Windows | build-r, build-pkg | r-zig's, built from source | build-tools | r-zig's launcher under every other applet name, which starts sh.exe --rzig-applet NAME, for a program that starts the tool itself |
| archivers | `tar`, `gzip`, `gunzip`, `zcat`, `uncompress`, `xz`, `unzip`, `patch` | `bin/toolchain/usr/bin` | Windows | build-r, build-pkg | r-zig's, built from source | build-tools | r-zig's launcher under the names busybox-w32 keeps, which starts busybox NAME |
| busybox-w32 | `busybox` | `bin/toolchain/usr/bin` | Windows | build-r, build-pkg | built from its release source | build-tools | busybox-w32 for tar, gzip, unzip, xz and patch, which the archivers' launcher starts |
| cygpath | `cygpath` | `bin/toolchain/usr/bin` | Windows | build-pkg | r-zig's, built from source | build-tools | r-zig's cygpath, MSYS2's path converter |
| pkgconf | `pkgconf`, `pkg-config` | `bin/toolchain/usr/bin` | Windows | build-pkg | built from its release source | build-tools | pkgconf, as pkgconf and pkg-config |
| dlltool | `dlltool` | `bin/toolchain/usr/bin` | Windows | build-pkg | rzig | build-tools | rzig as the dlltool rustc runs for windows-gnu import libraries |
| pkgconf | `pkgconf`, `pkg-config` | `bin/toolchain/rcmd` | linux, macOS | build-pkg | built from its release source | build-tools | pkgconf, as pkgconf and pkg-config, on R CMD's PATH only |
| cmake | `cmake` | `bin/toolchain/cmake/bin` | all | build-pkg | a conda package | extras | cmake, libs-zig-pixi's zig-cmake (CMake's release built with zig, static); conda: conda-forge's cmake, a dependency of r-zig-extras |
| sh | `sh` | `/bin` | linux, macOS | build-r, run-r, build-pkg | the host | host | the host's /bin/sh |
| posix | `env`, `file`, `getconf`, `grep`, `ls`, `uname`, `wc`, `who` | `/usr/bin` | linux, macOS | build-pkg | the host | host | the host's POSIX utilities that configure scripts ran in census' traces (w18 G1) |
<!-- end of the kit table -->

### Rust and Go packages

R makes its own compilers those of a package's Rust and Go builds, so
these need no second C toolchain (build 15 on;
`.github/devdocs/b15-langs/PLAN.md`).

Rust: R names rzig cargo's linker and cc-rs's C compiler, C++ compiler
and archiver for each Rust host triple of R's platform
(`CARGO_TARGET_<TRIPLE>_LINKER`, `CC_<triple>`, `CXX_<triple>`,
`AR_<triple>`), whatever was set before R started (conda-forge rust's
activation sets conda's gcc), and on macOS `MACOSX_DEPLOYMENT_TARGET=13.0`:
in `etc/Renviron` (R sessions and `R CMD`), on Windows in
`etc\Rcmd_environ` (`R CMD` only). rzig takes the words rustc and cc-rs
pass (`zigbuild/tools/rzig/rust.zig`), so build scripts, proc-macros and a
crate's C and C++ are compiled and linked by zig for R's floor (glibc
2.17, macOS 13.0, UCRT). The Rust that works:

| OS | Rust | triples |
|---|---|---|
| linux, macOS | conda-forge's `rust`, or rustup's | `<arch>-unknown-linux-gnu`, `<arch>-apple-darwin` |
| Windows x64 | rustup's `x86_64-pc-windows-gnu` or `x86_64-pc-windows-gnullvm` host | both: packages ask for either |
| Windows on ARM | rustup's `aarch64-pc-windows-gnullvm` host | that one; checked by cross builds, and on the hardware by one probe run (build 15's release) |

conda-forge's Windows `rust` is an MSVC host, whose build scripts need
MSVC's `link.exe`: it builds no R package. On Windows R also ships
`etc\x64\Makevars.site` (Windows on ARM: `etc\Makevars.site`) with
`CARGO_LINKER = $(or $(R_ZIG_CARGO_LINKER),$(R_HOME)/bin/toolchain/gcc.exe)`
(savvy's template exports `$(CARGO_LINKER)`, Rtools' linker name in its
own Makevars.win, to cargo: R's site file sets it after the package's)
and the blocks of "No prebuilt downloads" below,
and rzig as `usr\bin\dlltool.exe` in `R_HOME\bin\toolchain`, the build
tools' directory (rustc runs it for windows-gnu import libraries; it is
in r-zig-build-tools: the conda package, the wheel and the standalone
archive). rzig's Windows rules for rustc's link lines act on every package
DLL: `-Wl,-Bdynamic` falls back to `lib<name>.a`, `-lstdc++` is zig's
libc++, and each DLL link names `-lkernel32
-lapi-ms-win-core-synch-l1-2-0` last, so a DLL that calls `WaitOnAddress`
or `WakeByAddress*` (Rust's std does) imports those from that API set,
and every other import stays where it was. An R session on Windows
does not read `Rcmd_environ`, so a cargo it starts keeps cargo's own
linker: with rustup's gnu host, rust-mingw's gcc, whose DLLs import
`msvcrt.dll`, not R's UCRT (as under `R CMD` with an empty
`R_ZIG_CARGO_LINKER`). Run such a build under `R CMD` (`R CMD Rscript
file.R`), or set `CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER` (the
triple's in use) to R's `bin\toolchain\gcc.exe` in the session first.
rextendr (0.5.0) is the exception: its `rust_source()` and
`rust_function()` set cargo's linker themselves, to Rtools45's gcc
(`x86_64-w64-mingw32.static.posix-gcc.exe`, which they look for through
`RTOOLS45_HOME`), in a session and under `R CMD` alike, over R's value
and the session's. With Rtools45 installed they build UCRT DLLs with
Rtools' gcc, not with R's zig; without it they stop before cargo runs,
and with `use_rtools = FALSE` every build script fails (that linker is
not found).

To use another tool, name it before R starts, one at a time:
`R_ZIG_CARGO_LINKER` (cargo's linker, on Windows also Makevars.site's
`CARGO_LINKER`), `R_ZIG_CARGO_CC`, `R_ZIG_CARGO_CXX`, `R_ZIG_CARGO_AR`
(cc-rs's); for conda's gcc,
`R_ZIG_CARGO_LINKER=$CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER`. Unset,
each is R's tool. Do not set one empty. Under `R CMD` on linux and macOS
the variable it feeds is then empty: cargo passes rustc an empty
`-C linker=` and every link stops (`couldn't extract file stem from
specified linker`), and cc-rs takes an empty `CC_`, `CXX_` or
`AR_<triple>` as unset and runs its own default (`cc`, `c++`, `ar`). On
Windows `R CMD` removes the variable, so cargo and cc-rs take their own
defaults. Under `R CMD` on no OS does the variable get back the value it
had before R started; in an R session on linux and macOS R skips the
line, so an earlier value stays. A
package that exports a linker of its own in its Makevars (not
`$(CARGO_LINKER)`, which R's site file sets on Windows), or passes
`-C linker=` in `RUSTFLAGS`, keeps it; a user Makevars or
`R_MAKEVARS_SITE` overrides the site file.
A crate built with `panic = "abort"` (savvy's template's release
profile) ends R when it panics; with unwinding (extendr's) the panic
comes back as an R error.

Go: no CRAN package uses Go. A package that does passes R's compilers to
go in its recipe, with Go's caches and user files in the build
directory (`stress/local/cgo` is a working example):

```make
$(GOARCHIVE):
	cd go && CGO_ENABLED=1 CC="$(CC)" CXX="$(CXX)" GOCACHE="$$PWD/.gocache" GOPATH="$$PWD/.gopath" \
	  HOME="$$PWD/.gohome" XDG_CONFIG_HOME="$$PWD/.gohome" APPDATA="$$PWD/.gohome" GOENV=off \
	  GOTOOLCHAIN=local GOPROXY=off go build -buildmode=c-archive -buildvcs=false -o libpkg.a .
```

Go asks `$(CC) --print-prog-name=ar` for its archiver and rzig answers
with its own, so no `-extar` and no host `ar` are needed; the three home
variables keep Go's telemetry files out of the user's home
(`GOTELEMETRY=off` does not).

On linux and macOS, a package recipe's `$(TAR)` (Rust packages unpacking
their vendored crates) is `tar` when R's `TAR` is `internal`; R's own
`untar()` stays internal.

### No prebuilt downloads

Some CRAN packages download a prebuilt library while they install: on
Windows curl, gert, magick, V8 and gifski fetch an r-windows bundle
from GitHub (`tools/winlibs.R`), and on linux and macOS V8 fetches a
static libv8 and arrow a libarrow. r-zig's R does not: a package gets
the zig-* library instead, the same way on every OS
(`zigbuild/tools/downloads.zig` is the one table):

- Windows: R's `Makevars.site` has a block per package (curl, gert,
  magick, rsvg, ssh, redux, tfevents, gifski) that turns the bundle's make
  target into an empty directory (or, for a phony `winlibs` target, a
  check of the module) and takes the flags from the zig-* module's
  pkg-config file (`libcurl`, `libgit2`, `Magick++-6.Q16`, `libssh`,
  `librsvg-2.0`, `hiredis`, `protobuf`, `gifski`). When the zig-* package is
  not installed, the install stops with one line that names it (add it
  to R's env, or name an env that has it in `R_ZIG_EXTRA_ENV`). The zip
  package's `tools/zip.exe`, a prebuilt program it downloads from
  rwinlib, is the build tools' own zip (Info-ZIP 3.0, built with zig).
  magick reads SVG with ImageMagick's own coder: zig-imagemagick has no
  librsvg.
- linux and macOS: `R CMD INSTALL` sets a package's own switches for its
  install only (`etc/r-zig-packages.tsv`): arrow's `LIBARROW_BINARY`
  and `LIBARROW_BUILD` (`false`; arrow takes zig-arrow by pkg-config),
  V8's `INCLUDE_DIR` and `LIB_DIR` (zig-libs). On Windows the file has
  no row: arrow's `configure.win` takes pkg-config's arrow already.
  A variable you set wins
  (`LIBARROW_BUILD=true` builds libarrow from source).
- Every OS: `download.file()` refuses the known prebuilt sources
  (`etc/r-zig-downloads.txt`) while `R CMD INSTALL` runs, with an error
  that says so. On linux and macOS so does `R CMD`'s own `curl`, which a
  package's `configure` runs from the shell (rzig as `curl`): the
  autobrew scripts and bundles of macOS packages. The curl package's
  download functions (`curl_download()`, `curl_fetch_*()`,
  `multi_download()`, `curl()`) refuse the same URLs then (patch 0032):
  gert's linux configure fetches its static libgit2 script with
  `curl::curl_download()`, and then takes zig-libgit2 by pkg-config, or
  stops with its own message when that is missing.
  `R_ZIG_ALLOW_DOWNLOADS=1` lets a download through.

V8 (libv8) has no zig-* package yet, so it does not install from source
with r-zig until libs-zig-pixi ships one; on Windows neither do
tesseract and sarsop. rsvg takes zig-librsvg.
gifski on Windows takes zig-libgifski, gifski's Rust
library built as a static C library. On macOS about 37
packages fetch an autobrew bundle with the shell's curl when pkg-config
finds nothing; `R CMD`'s curl refuses it, so such a package installs
when pkg-config finds its zig-* library. A package's own
`curl::curl_download()` call is refused by patch 0032
(`.github/devdocs/no-downloads/PLAN.md`, ND-D10).

### Install binary packages (linux)

Experimental: the repository's layout, its key and the way binaries
carry their libraries are to be reviewed again in a later build
(`.github/devdocs/b14-l5/PLAN.md`, decision U3).

On linux-64 and linux-aarch64, a curated set of CRAN packages (Rcpp,
data.table, xml2, cli, vctrs, ... and their dependencies) is built by
r-zig into a CRAN-like binary repository, served from this repository's
GitHub Pages site (from build 15; not published yet). With it first in
`repos`, `install.packages()` installs binaries with no compiler, then
falls back to CRAN's sources:

```r
options(repos = c(
  RZIG = sprintf("https://luciorq.github.io/r-zig-pixi/linux/linux-%s-rzig1/%s",
                 R.version$arch, sub("^([0-9]+\\.[0-9]+).*", "\\1", getRversion())),
  CRAN = "https://cloud.r-project.org"))
```

A binary needs nothing outside R: the libraries it links that R does
not load itself (xml2's libxml2 and ICU, data.table's libomp) are in the
package's `libs/`, found through its `$ORIGIN` rpath, with their
licences in `<pkg>/rzig-bundled/`. The same binaries load in R from a
conda env, in the r-zig wheel's R in a plain venv, and in R embedded in
a Python from outside any conda env (ctypes, as rpy2 does), with no
environment variable. Where a library of the same name is already
loaded (libomp, which R itself loads), that one is used. Every r-zig R
names its per-user library (`R_LIBS_USER`) after its platform:
`$XDG_DATA_HOME`, else `~/.local/share`, then `R/<platform>-zig/<x.y>`
(`linux-64-zig`, `linux-aarch64-zig`, `osx-64-zig`, `osx-arm64-zig`,
such as `R/linux-aarch64-zig/4.6`), and on Windows
`%LOCALAPPDATA%\R\win-64-zig\<x.y>` on x64 and `win-aarch64-zig` on
ARM. The wheel's R creates it at its first start, so
`install.packages()` installs there and later sessions find the
packages. Where rpy2 would
find no other R (no `R_HOME`, no other `R` on `PATH`), it installs and
finds the wheel's R with no setup, from a venv that is not activated
too: install the r-zig wheel (`pip install r-zig` once it is on PyPI;
until then from `dist/wheel`, "Build R as Python wheels"), then `pip
install rpy2` (the wheel's `r_zig.pth` makes rpy2's source build use its
ABI mode, and points rpy2 at the wheel's R; with another R on `PATH`
rpy2 uses that R as it does without r-zig; `repo/README.md`). uv
builds rpy2-rinterface in an isolated environment, which `r_zig.pth`
does not reach, so there say the mode yourself:
`RPY2_CFFI_MODE=ABI uv pip install rpy2`. This
works on linux (x86_64 and aarch64), macOS (both arches) and Windows
x64. rpy2's API mode builds against the wheel's R too, on linux and
macOS, with a C compiler: `R_HOME=$(python -c 'import r_zig;
print(r_zig.r_home())') RPY2_CFFI_MODE=API pip install --no-binary
rpy2-rinterface rpy2`, then run with `RPY2_CFFI_MODE=API` (the default
stays ABI). With pixi's `[pypi-dependencies]` add r-zig first and
install, then add rpy2: in one solve rpy2-rinterface's build finds no R,
as with one pip command (`.github/devdocs/b15-wheel/PLAN.md`, F5, F6,
F16 to F19, F24, F30).
`repo/README.md` has the details, the layout and its ABI key, and how
`.github/workflows/repo.yaml` builds and publishes it (behind a gate;
nothing is published until it runs).

`R_ZIG_ENV_RPATH` (build 14 on, experimental) sets what rpath rzig
gives links in place of the conda env's: `origin` gives only `$ORIGIN`
(the repository's builds), `0` none. Unset, rzig keeps the rpath into
R's conda env (or `R_ZIG_EXTRA_ENV`'s), which serves local installs and
R embedded in a program from outside the env. Linux only tested.

### R on WebAssembly (emscripten-wasm32)

R 4.6.2 for WebAssembly, built by the same build.zig from the same
source and patches (wave 19 stage 11, `.github/devdocs/w19-wasm/PLAN.md`).
zig compiles R's C and C++, flang-zig-wasm32 its Fortran, and
Emscripten 6.0.8 links: `R.js` and `R.wasm` are R's main module, the
packages' code side modules that it loads. It matches emscripten-forge's
ABI (its 6x channel, Emscripten 6.0.8), so emscripten-forge's libraries
and packages install beside it. Two conda packages:

- `r-zig-base` for the `emscripten-wasm32` subdir: R itself, to run under
  node or in a browser page. Its dependency `emscripten-abi` comes from
  emscripten-forge's channel.
- `r-zig-cross-emscripten-wasm32` for `linux-64`: the R that builds
  packages for it, installed beside r-zig-base's R in one environment
  (`lib/R-emscripten-wasm32`, launchers `bin/R-emscripten-wasm32` and
  `bin/Rscript-emscripten-wasm32`), with Emscripten and flang-zig-wasm32
  as dependencies.

Run R under node (a workspace of the emscripten-wasm32 platform alone;
node from conda-forge through `pixi exec`):

```bash
pixi init r-wasm --platform emscripten-wasm32 -c https://prefix.dev/universe \
  -c conda-forge -c https://prefix.dev/emscripten-forge/6x
cd r-wasm
pixi add r-zig-base
R_HOME=$PWD/.pixi/envs/default/lib/R TZ=UTC pixi exec -s nodejs -- node --stack-size=8000 \
  .pixi/envs/default/lib/R/bin/exec/R.js --vanilla -e 'sessionInfo()'
```

Build packages for it on linux-64 (packages in dependency order; a
package with native code is installed by the native R first, then its
code is compiled again by the cross R with `R CMD INSTALL --libs-only`,
and its Built field names wasm32-unknown-emscripten):

```bash
# a linux-64 workspace, universe before conda-forge (Install R from the built conda packages)
pixi workspace channel add https://prefix.dev/emscripten-forge/6x   # last: Emscripten
pixi add r-zig-cross-emscripten-wasm32
pixi run bash -c '"$CONDA_PREFIX/lib/R-emscripten-wasm32/bin/toolchain/rzig" \
  cross-install --library=wasm-lib mypkg_1.0.tar.gz'
```

`--library` gets the wasm build; the native one stays beside it in
`<library>.native` (`--native-library=DIR` names another), where the
next package's native install finds its dependencies. A package's
system libraries come from an emscripten-wasm32 environment named by
`R_ZIG_EXTRA_ENV` (emscripten-forge's packages, such as `libxml2` or
`libpng`); CMake packages get the cross R's `etc/r-zig.cmake` (CMake
4.2 or newer, its Emscripten platform). Not supported: Rust packages
(the cross R's cargo variables name the linux target), anything that
runs a program at run time (`system()`, `pipe()`), and libcurl
downloads (`url()`, `download.file()` with the libcurl method).

What is checked (CI's full-tier `wasm` job, linux-64): R's 67 regression
tests (54 pass; 13 fail for the cause `scripts/wasm-regress.tsv`
gives each: no process for 4, no network for 5, the harness for 4, which
fail natively too; reg-large is not run), 22 CRAN packages built by
`rzig cross-install`, whose answers under the wasm R must equal the
native R's (`scripts/wasm-packages.R`),
and a CMake project through the cross R. A browser page is
`zig build wasm-page` (R_HOME and a package library preloaded into
Emscripten's in-memory file system), checked by `scripts/wasm-page.sh`
in a headless Firefox on a test host, not in CI. The pixi environment
`wasm` has the tasks: `wasm-target-env`, `wasm-r`, `wasm-cross-r`,
`wasm-test` (`scripts/wasm-build.sh`). Run them in this order, after
`build` and `compile-tree` in the same environment (`compile-tree`
needs the toolchain tree: `toolchain` or `unpack-toolchain`).

### Build the conda packages yourself

```bash
pixi run -e pkg conda-package
pixi run -e pkg conda-consume
```

`conda-package` produces the packages in `dist/conda/<platform>/`,
from one build of R: `r-zig-base-*.conda`, the add-ons
`r-zig-graphics-*.conda`, `r-zig-translations-*.conda`,
`r-zig-tcltk-*.conda` and `r-zig-openblas-*.conda`,
`r-zig-<version>-*.conda` and `r-zig-slim-*.conda` (both without
files), `r-zig-compilers-*.conda`,
`r-zig-build-tools-*.conda`, `r-zig-extras-*.conda`,
`r-zig-toolchain-*.conda` and `r-zig-recommended-*.conda`, via
`rattler-build`, using this repo's own recipe (`recipe/recipe.yaml`), and
tests each one in a fresh environment of its own. On linux-64 it builds
`r-zig-cross-emscripten-wasm32` too, then the emscripten-wasm32
`r-zig-base` (`recipe/emscripten-wasm32/recipe.yaml`,
`dist/conda/emscripten-wasm32/`), whose host R is the linux-64
r-zig-base of the same run. Useful for testing a
change to the build before publishing, or for producing a package for a
platform not published upstream. Each run empties `dist/conda` first, so
the previous run's packages do not survive it. `conda-consume` then
installs them as a user does: a fresh pixi workspace from `dist/conda`,
with `r-zig-base` alone, with each add-on, with `r-zig`, with
`r-zig-slim`, with each group, with `r-zig-toolchain` and with
`r-zig-recommended`, each in an environment of its own, where it runs
the recipe's tests through pixi's activation; then one environment gets
the add-ons one at a time with `pixi add`. On linux-64 it also installs
`r-zig-cross-emscripten-wasm32` and runs its recipe test, and installs
the emscripten-wasm32 `r-zig-base` into a workspace of that platform
and runs it under node.
CI runs both on every `conda-package` leg, before the publish.

`conda-package` builds R with upstream zig: `scripts/fetch-zig.sh`
downloads the sha256-pinned `ziglang` wheel, and the recipe's script
gets its path as `ZIG_BIN`. The packages' tests compile with
conda-forge's zig, the one `r-zig-compilers` depends on.
`recipe/recipe.yaml` lists zig-toolchain-core's release as a source, by
the url `build.zig.zon` names and a sha256, unpacked under `zig-pkg/` in
the work directory. Its script runs `zig build conda` with
`--system zig-pkg`: zig takes the package from that directory and does
not fetch it. The recipe takes the release only. To build R with a
change to zig-toolchain-core, give the `build` task a local checkout:
`pixi run build -- --fork=<core checkout>` (see Run R from source without
packaging); `scripts/zig-build.sh` passes it to `zig build` and to the
toolchain build.

### Publish to your own channel

```bash
pixi run -e pkg conda-publish linux-64   # the subdir conda-package built
```

Uploads the just-built packages for the subdir it is given
(`dist/conda/<subdir>/*.conda`) to the `universe` channel via
`rattler-build upload prefix --skip-existing`. Before the upload it runs
the publish guard (the `guard` step of `zigbuild/conda/build.zig`): a
package with zig-built files whose
`info/licenses/licenses/zig/PROVENANCE.txt` does not name upstream zig
stops the upload. It takes no glob over
`dist/conda/`, so it never uploads another platform's packages. It is what CI's `conda-publish` job runs, once per subdir (see
CI), not run by hand for `universe`; for a channel of your own, change
`--channel` in that task or run `rattler-build upload` yourself. An
upload by hand needs a prefix.dev login first
(`rattler-build auth login prefix.dev`).

### Run R from source without packaging

For iterating on the build itself rather than consuming a package:

```bash
pixi run build         # zig build, no autoconf/make/gnuwin32 (first zig build fetch: R's sha256-pinned source, zigbuild/patches/ applied)
pixi run verify-tree   # static checks of the installed tree (Makeconf, rpaths, floors)
pixi run verify-addons # the add-ons: the table (zigbuild/addons.tsv) against the tree, then R on the base alone, with each add-on, and with add-ons added while it runs
pixi run smoke         # quick sanity check
pixi run check         # R's own regression suite
pixi run toolchain     # the toolchain tree: the groups' files (zig, flang, OpenMP headers, make, zip, pkgconf, cmake; linux also libstdc++'s headers; Windows also rzig as sh and bash with its applets, busybox-w32 for tar, gzip, xz, unzip and patch, cygpath, rzig as dlltool)
pixi run contract      # CRAN packages compiled with the tree and the groups (Rcpp, data.table, minqa, quadprog, pak, ps)
```

`contract`, `pkg-parity` and `hermetic` install from a dated CRAN
snapshot (`R_ZIG_CRAN` in `scripts/env.sh`, a Posit Package Manager
date, moved at each release); set
`R_ZIG_CRAN=https://cloud.r-project.org` to test against today's CRAN.
The stress suite uses today's unless its `--cran` option (stress.yaml's
`cran` input) names a date (stress/README.md).

R's build takes zig-toolchain-core from its release: the target table,
the rules rzig applies to every compile and link, and the shims. No
copy of it is in this repository. `build.zig.zon` names the release's
tarball by url and hash, as the three other manifests do
(`zigbuild/toolchain`, `zigbuild/tools/rzig`, `zigbuild/conda`);
`pixi run rzig-test` checks that the four agree. R's build fetches the
tarball into `zig-pkg/` at the checkout's root (ignored by git). To build with a local checkout of zig-toolchain-core instead,
pass `--fork`:

```bash
pixi run build -- --fork=/path/to/zig-toolchain-core
```

`scripts/zig-build.sh` passes the option to every zig build it runs: the
fetch step that runs first (`zig build fetch -Dfetch-only`), R's build,
and the build that writes the tree's source and licence records.
`pixi run toolchain` takes the option the same way:
its arguments go to `zig build`. The build of `recipe/recipe.yaml`
fetches nothing: the same tarball is one of the recipe's sources, checked by
sha256 and unpacked into `zig-pkg/<hash>/`, and the recipe's script
runs `zig build conda` with `--system zig-pkg`, so zig takes the
package from that directory and never fetches.

`build` installs `dist/r/R-<ver>-zig/`, the one R of the platform, built
with everything (the default environment). The base and the add-ons that ship are
cut from this tree by the add-on table, `zigbuild/addons.tsv`: its rows
name the files of the graphics, translations, tcltk and openblas add-ons, and
every other file is the base's. The tree has R
and its libraries, with only rzig, the compiler front Makeconf names, and
its link object (linux `dso_fini.o`, win-64 `cfguard.o`, win-arm64
`clear_cache.o`) in
`R_HOME/bin/toolchain`. On linux that directory also has
`libstdcxx-shim/`, rzig's two shim headers for libstdc++
(`.github/devdocs/CXX-STDLIB.md`), and `cxx_libcxx.o`, the marker rzig
adds to C++ links with zig's libc++. On linux and macOS it also has
`rcmd/patch` and `rcmd/curl`, rzig as patch and as curl, on `R CMD`'s
PATH only.

`toolchain` installs the toolchain groups' files into
`dist/toolchain/R-<ver>-zig/`. It copies flang, the OpenMP headers and
linux's libstdc++ headers from the environment. It compiles make, zip
and pkgconf (Windows also busybox-w32) from their release sources: the
environment's `r-zig-source-*` packages hold them, except pkgconf's on
linux and macOS, which zig fetches (`zigbuild/toolchain/build.zig.zon`).
On Windows it also compiles rzig under the names `sh`, `bash` and
`dlltool`, and r-zig's own applet launcher and cygpath. It unpacks
upstream zig from PyPI's `ziglang` wheel into its `zig/`. Each
directory has its
`SOURCES` (package, version, sha256, where its source is) and
`LICENSES/`; there is one toolchain tree per platform.
Its `cmake/` is copied from the environment too: `zig-cmake`,
libs-zig-pixi's build of CMake with zig, on prefix.dev's `universe`
channel.
For that `zig/`, `toolchain` downloads the wheel once per platform (about
100 MB, `pixi run fetch-zig`; kept unpacked in `build/zig-upstream/`),
even for the tasks that use only the compile tree, which leaves `zig/`
and `flang/` out; an offline machine needs that directory.
`contract` compiles packages in a copy of the installed tree with the
groups added, `build/compile-tree/R-<ver>-zig/`, as a user who
extracted the base, the add-ons and the three group archives has it (see
Standalone archives). The archives and their checks:

```bash
pixi run package             # the base archive and the four add-on archives
pixi run package-toolchain   # the three group archives (runs toolchain first)
pixi run verify-toolchain    # static checks of the toolchain tree (records, copies, closures)
pixi run verify-package      # the R archives, then the five scenarios with the group archives
```

R's recommended packages have a tree of their own,
`dist/recommended/R-<ver>-zig/`, never the R tree: `build`
leaves them out, and `recommended` installs them from the tarballs R's
source carries, in the order of R's own makefile, with the compile
tree's R (Matrix's makefile rules need the build-tools group's make).
The step is `zigbuild/recommended/build.zig`:

```bash
pixi run recommended           # the 15 packages (runs compile-tree first; `-- -Djobs=6` per package)
pixi run recommended-test      # that build's unit tests
pixi run verify-recommended    # static checks of the tree, then the packages' tests with the base's R
pixi run package-recommended   # their archive (see Standalone archives)
```

#### A local zig-toolchain-core

zig-toolchain-core gives build.zig the target table and the Emscripten
values, and rzig its shared rules and shims. Since build 20 it is a
release, not a copy in the repository (`zigbuild/vendor/` is gone). The
four `build.zig.zon` files (the root's, `zigbuild/toolchain`,
`zigbuild/tools/rzig`, `zigbuild/conda`) name the same tarball by url
and zig package hash. The first `zig build` fetches it into `zig-pkg/`
at the checkout's root (git ignores it), so an offline machine needs
that directory too. `pixi run rzig-test` checks that the four manifests
and the recipe's source of core agree, and runs the tests that import
core with the fetched release.

To build with a local checkout of core, pass zig's `--fork`.
`zig build --fork=<core checkout>` takes it for one build, with no
change to any file. `scripts/zig-build.sh --fork=<core checkout>` (the
script `pixi run build` runs; for example `pixi run bash
scripts/zig-build.sh --fork=<core checkout>`) passes the flag to R's
build and to the toolchain build. No workflow, pixi task or recipe
passes `--fork`: it is for development only.

The conda builds fetch nothing. `recipe/recipe.yaml` and
`recipe/emscripten-wasm32/recipe.yaml` take the same tarball, checked by
sha256, into `zig-pkg/<hash>` in the work directory, and both run
`zig build conda` with `--system zig-pkg`. A package missing there
stops the build instead of reaching the network. `pixi run rzig-test`
checks both recipes against `build.zig.zon`.

### Add-ons

One R is built per platform, with everything the target can have
(`targetFeatures` in build.zig; the build stops when a vendored config
disagrees with it): the cairo devices with PNG, JPEG and TIFF, Tcl/Tk,
translations (NLS), ICU, libdeflate, OpenMP inside R and for packages,
and readline on linux and macOS. Before build 19 three variants (slim,
full and minimal) were three builds, each with its own pixi environment.

What a user has is what is installed: the base, and four add-ons. An
add-on is a set of files of that same build, which R finds when they are
there; `capabilities()` answers from the installed files (r-zig's patch
0028). The conda packages and the standalone archives are split the
same way:

| | what it brings | conda package | standalone archive (`.zip` on Windows) | `capabilities()` without it |
|---|---|---|---|---|
| the base | R, with ICU, libdeflate, libcurl, the translation code, readline (linux, macOS) and OpenMP; `pdf()` and `postscript()`; on Windows also `png()`, `jpeg()` and `tiff()` | `r-zig-base` | `R-<ver>-<platform>.tar.gz` | |
| graphics | R's cairo module (`cairo.so`, Windows `winCairo.dll`): `svg()`, `cairo_pdf()`, `cairo_ps()` and `type = "cairo"`, on linux and macOS also `png()`, `jpeg()` and `tiff()`; the Liberation fonts and their fontconfig configuration | `r-zig-graphics` | `R-<ver>-<platform>-graphics.tar.gz` | linux, macOS: png, jpeg, tiff and cairo are `FALSE`. Windows: cairo is `FALSE`; png, jpeg and tiff stay `TRUE` |
| translations | R's own message catalogs, `library/translations` | `r-zig-translations` | `R-<ver>-<platform>-translations.tar.gz` | NLS stays `TRUE`; R's messages are English |
| tcltk | R's tcltk package, `library/tcltk`, and Tcl/Tk 8.6 (conda: conda-forge's `tk`; the archive holds Tcl/Tk's libraries and scripts) | `r-zig-tcltk` | `R-<ver>-<platform>-tcltk.tar.gz` | tcltk is `FALSE` |
| openblas | OpenBLAS 0.3.34 as R's BLAS: one library beside `libRblas` (`libopenblas_zig`, libs-zig-pixi's zig-openblas: pthreads, the kernels chosen by CPU at run time, system libraries only) | `r-zig-openblas` | `R-<ver>-<platform>-openblas.tar.gz` | unchanged; `extSoftVersion()[["BLAS"]]` names R's reference BLAS |

`r-zig` is the base with the graphics, translations and tcltk add-ons, `r-zig-slim` (kept for the
environments that name it) the base with graphics, and the `r-zig`
wheel the base with graphics too. R's recommended packages are no
add-on: `r-zig-recommended` stays a package of its own, which nothing
brings.

- A device that needs the missing module stops with an error that names
  the add-on: `png() needs R's cairo graphics module, which is not
  installed (r-zig-graphics)`. `pdf()` and `postscript()` always work.
- An add-on can be installed while R runs. After `pixi add
  r-zig-graphics` or `pixi add r-zig-tcltk` in the environment of a
  running session, `capabilities()` in that session says `TRUE`, and
  the devices and `library(tcltk)` work; after `pixi remove` they are
  gone again. R is not built a second time: the files are those of the
  one build.
- The translations take effect in a new session: a session that is
  already running keeps its English messages. Packages show their own
  translated messages with or without the add-on, since their catalogs
  are in the packages.
- A standalone add-on archive unpacks over the base, into the same
  directory (Standalone archives), and carries the licence texts of
  what it holds.
- On Windows `png()`, `jpeg()` and `tiff()` are code in `grDevices.dll`,
  so the base has them, and the graphics add-on brings the cairo devices
  and the fonts. Without the fonts Windows' devices draw with the
  system's font, so a plot's text looks different. R's cairo devices
  there link libs-zig-pixi's static cairo and pango into winCairo.dll,
  the same on x86_64 and ARM.
- `jpeg()` writes with IJG's libjpeg (zig-libjpeg). The full variant
  before build 19 used libjpeg-turbo, which is faster: a 3000 x 3000
  plot took 0.36 s against 0.07 s in the prototype.
- readline is unix only: Windows R has its own console line editing.
  With GNU readline inside libR, the base on linux and macOS is
  GPL-3.0-only (Licence). Memory profiling (`Rprofmem()`) is on on
  Windows and off on unix, as in CRAN's R.

Two checks hold this, on every platform the build runs on. `pixi run
verify-addons` cuts the built tree by the table (`zigbuild/addons.tsv`)
and runs R on the base alone, with each add-on put in and taken away
again, with the add-ons' files arriving while one R session runs, and
with all of them. `pixi run -e pkg conda-consume` does the same with the
conda packages: an environment that has only `r-zig-base` gets
`pixi add r-zig-graphics`, `r-zig-translations` and `r-zig-tcltk`, then
`pixi remove r-zig-graphics`, and `capabilities()` follows each step;
then `r-zig-openblas` comes and goes, and R's BLAS follows.
The record is `.github/devdocs/runtime-capabilities/IMPLEMENTATION.md`
(what was run where, and the decisions from RC-D12 on) and `PLAN.md`
there (the decisions RC-D4 to RC-D11).

Sizes of build 19's files as the development hosts built them, in MiB
(the archives are `.tar.gz`, `.zip` on Windows; Windows' base holds
`Library/zig-libs`, the static libraries packages compile against):

| | linux-64 | osx-arm64 | osx-64 | win-64 |
|---|---|---|---|---|
| the base archive | 39.5 | 39.3 | 39.9 | 91.5 |
| the graphics archive | 5.3 | 6.6 | 6.8 | 4.5 |
| the translations archive | 3.0 | 3.0 | 3.0 | 3.2 |
| the tcltk archive | 3.7 | 2.6 | 2.7 | 3.5 |
| the `r-zig` wheel (base and graphics) | 45.4 | 46.4 | 47.3 | 93.6 |

The conda packages on linux-64: `r-zig-base` 31.8, `r-zig-graphics`
2.7, `r-zig-translations` 1.5, `r-zig-tcltk` 0.3 (Tcl/Tk itself is
conda-forge's `tk`). Build 18's `r-zig-slim` was 34.8.

#### OpenMP beside another runtime

R links LLVM's libomp on every OS, inside R and for packages (CRAN's R
leaves OpenMP inside R off on Windows). It is in the base, so every
channel has it, the macOS and Windows wheels too from build 19 on.

R's libomp is flang-pixi's `llvm-openmp`, from build `zig_*_6` on (`pixi.toml` pins `zig_*_9`), which is built
to run beside another OpenMP runtime in the same process: on macOS it
exports no C++ symbol, and on every OS it does not register itself for
the process. A second LLVM libomp in one process aborted with
`OMP: Error #15` or crashed for those two reasons. So R embedded in a
Python process that also loads torch, scikit-learn or MKL runs its
OpenMP code, and packages such as data.table run threaded there; each
runtime keeps its own thread pool. What was tested (the prototype:
RC-F11, RC-F13, RC-F21; flang-pixi's `zig_*_6` packages: RC-I24,
RC-I26, RC-I28, RC-I30 in `.github/devdocs/runtime-capabilities/IMPLEMENTATION.md`;
"the wheel test" is `pixi run -e wheel wheel-omp-test`, R through rpy2
and the other runtime in one Python process, both load orders):

- osx-arm64: torch, scikit-learn and threaded data.table in one process,
  six load orders, and with `mclapply()` forks (the prototype); the
  wheel test beside torch.
- osx-64: the wheel test beside scikit-learn (PyPI has no torch there).
- linux-64: torch (which brings libgomp), MKL's libiomp5 and libgomp
  (the prototype); the wheel test beside MKL.
- win-64: MKL's libiomp5md.dll and conda-forge's libomp.dll beside the
  `zig_*_6` libomp.dll, both load orders, 20 of 20 runs; the wheel test
  beside MKL.
- win-arm64: conda-forge's libomp.dll beside the `zig_*_6` libomp.dll,
  both load orders, 10 of 10 runs (MKL has no build there).

On linux one case has a single runtime at work: when the other runtime
is already in the process's global symbol scope as R loads (MKL through
`mkl_rt` puts libiomp5 there), the dynamic linker binds R's OpenMP calls
to it, and R's regions run on that runtime's threads. That is ELF's
lookup order, and it ran correctly before `zig_*_6` too.

Not tested: two runtimes in one process on linux-aarch64 (pip installs
no second LLVM or Intel runtime there, and the wheel test skips, as on
win-arm64), and torch itself on Windows.

### BLAS: R's own, OpenBLAS, Accelerate or any other

Every R tree has one BLAS library, `libRblas` (`Rblas.dll` on Windows),
which is a dispatcher: each BLAS name it exports goes to the provider
that `R_ZIG_BLAS` names, or to R's own reference BLAS, `libRblas-ref`
(`Rblas-ref.dll`) beside it, for every name the provider lacks. With
the OpenBLAS add-on installed (`r-zig-openblas`, or the `-openblas`
archive extracted over the base) and no variable, the provider is the
add-on's library, on all six platforms. The dispatcher
chooses once, at the first BLAS call of the process, so the variable
works from the environment, `Renviron.site` (an administrator's
default), `~/.Renviron`, or `Sys.setenv()` before the first BLAS call.
LAPACK is R's own `Rlapack` on every OS, as CRAN's builds. Nothing is
rebuilt and no file is replaced (b16 T7).

| `R_ZIG_BLAS` | BLAS |
|---|---|
| unset | the OpenBLAS add-on when it is installed (`libopenblas_zig` beside `libRblas`); else R's reference BLAS |
| empty or `r` | R's reference BLAS, with the add-on installed too |
| `openblas` | OpenBLAS: the add-on's library first; else one beside R's libraries, in the prefix's `lib` (`Library\bin` on Windows: conda's), or in `$CONDA_PREFIX`; then on linux the system's `libopenblas.so.0` (the loader's search), on macOS Homebrew's (`/opt/homebrew/opt/openblas/lib`, `/usr/local/opt/openblas/lib`). On Windows ARM64 the add-on's only: conda-forge's OpenBLAS cannot tell the CPU there |
| `accelerate` | macOS, opt-in: Apple's Accelerate (vecLib); `zdotc` and `zdotu` stay R's own (their return convention differs), as R's own Accelerate build. Fails one test of R's `make check` (below) |
| a path | that library (MKL's `libmkl_rt`, BLIS, AOCL, ...). On linux a file name alone goes to the loader's search; on macOS a full path is required (dyld would search the current directory) |

```sh
pixi add r-zig-openblas              # conda, pixi: OpenBLAS is R's BLAS, no variable
Rscript -e 'extSoftVersion()[["BLAS"]]'
R_ZIG_BLAS=r Rscript -e 'extSoftVersion()[["BLAS"]]'   # R's reference BLAS again
pixi add libopenblas                 # or conda-forge's OpenBLAS, by the variable
R_ZIG_BLAS=openblas Rscript -e 'sessionInfo()'
echo 'R_ZIG_BLAS=openblas' >> "$(Rscript -e 'cat(R.home("etc"))')/Renviron.site"
pixi run -e openblas smoke           # this repo: the R tree with the add-on's OpenBLAS
```

`sessionInfo()` names the file that serves the BLAS and, when a
provider lacks names, how many came from R's own (Accelerate: `.../libBLAS.dylib;
4 of 77 names from R's own BLAS`), on every OS (r-zig's R patch 0019).
A provider that does not load prints one line and R uses its own; so
does `openblas` where none is found. `R_ZIG_BLAS_VERBOSE=1` prints the
choice.

Packages link `-lRblas -lRlapack` (Makeconf's `BLAS_LIBS` and
`LAPACK_LIBS`) as before, and load under every provider; package
binaries built with r-zig build 15 load unchanged (the same 77 names,
`dsdot_` included; tested on linux-64 and osx-arm64). CRAN's way,
replacing the `libRblas` file by another BLAS (R-admin, "Shared BLAS"),
still works (tested on linux-64 with a copy of `libRblas-ref` and of
OpenBLAS's `libopenblas.so.0`). R embedded in a program that loads
`libR` with `RTLD_LOCAL` (Python's `ctypes`, rpy2's ABI mode) works too:
`libRblas-ref` links `libR` for `xerbla_`. `libRblas`, `libRblas-ref`
and `libRlapack` export their routines only (Rblas.def's names, `dsdot_`
and `r_zig_blas_provider`; Rlapack's 624 LAPACK routines) on every OS;
on macOS a build step cuts what zig's link exports to the list (zig
0.17.1 ignores `-exported_symbols_list`).

Threads: OpenBLAS runs its own threads (`OPENBLAS_NUM_THREADS`, by
default one per core). A package that calls BLAS from inside its own
OpenMP or parallel code can oversubscribe the CPU; set
`OPENBLAS_NUM_THREADS=1` for it. Results can differ from R's reference
BLAS in the last bits, and on linux between CPUs too (OpenBLAS #6021):
that is optimized BLAS, not a build defect. `accelerate` is opt-in:
with it R's own `make check` fails one test, the `nlminb` block of
`reg-tests-1e.R` (R Bug 19086: for p = 22, "function evaluation limit
reached without convergence"), as with OpenBLAS's generic ARMV8 kernels
on Windows ARM64. CRAN's own macOS R (4.6.1, arm64) with its
`libRblas.vecLib.dylib` passes that block on the same Mac, so the cause
is not Accelerate alone but its pairing with r-zig's build of R's
optimizer code (`nlminb`'s PORT Fortran, flang here, gfortran in CRAN's
build; B16-D63). conda-forge's OpenBLAS 0.3.34 on win-64 crashes on
AMD Zen 4/5 CPUs with AVX-512 (OpenBLAS #6013); the add-on's library
carries upstream's fixes (#6014, #6027) and the fix for the AVX-512
DGEMM kernel on Windows (#6234). The records are
`.github/devdocs/b15-blas/PLAN.md`, `.github/devdocs/b16-blas/PLAN.md`
and `.github/devdocs/runtime-capabilities/IMPLEMENTATION.md`.

### Build with upstream zig

The environment's zig is conda-forge's build. R builds just as well with
upstream zig (the [ziglang.org](https://ziglang.org/download/) release,
which the PyPI [`ziglang`](https://pypi.org/project/ziglang/) package
is), and the project keeps both working; upstream zig is the reference.
`pixi run fetch-zig` downloads PyPI's `ziglang` 0.17.1 wheel for this
platform once (checksum-pinned; a wheel is a zip, so no Python is
involved), unpacks it under `build/zig-upstream/` and prints its zig's
path. The tasks that run zig, `build`, `check`, `rzig-test`, the
toolchain tree's `toolchain` and `toolchain-test`, and the ones that
compile packages with the built tree (`contract`, `verify-package`,
`recommended`), take it from `ZIG_BIN`; the other checks look at the
trees it built:

```bash
export ZIG_BIN="$(pixi run fetch-zig)"   # PowerShell: $env:ZIG_BIN = pixi run fetch-zig
pixi run build && pixi run package-toolchain && pixi run verify-tree && pixi run smoke && pixi run contract && pixi run verify-package
```

The build prints the zig it uses (`r-zig: zig = ...`); unset `ZIG_BIN`
to go back to the environment's. Each zig keeps its own cache in
`build/zig-cache/`, so switching between them never mixes their objects.
The conda package (`pixi run -e pkg conda-package`) always builds R
with upstream zig too, with or without `ZIG_BIN` set:
`scripts/conda-package.sh` runs `fetch-zig` itself and passes that zig
to the recipe as the secret `ZIG_BIN`, because rattler-build gives the
recipe a clean environment. Each package with zig-built files names
that zig in `info/licenses/licenses/zig/PROVENANCE.txt`. The packages'
tests compile with conda-forge's zig, a dependency of r-zig-compilers.
A bare `rattler-build build`, with no `ZIG_BIN` secret, builds R with
the build environment's conda-forge zig. `wheel-test` always compiles with the
`ziglang` it installs into its venv, which is upstream zig already.

Both zigs take zig-toolchain-core (the target table, and rzig's shared
rules and shims) the same way. `build.zig.zon` names its release by url
and hash, and `zig build` fetches it once into `zig-pkg/`. To build
with a local checkout of it, pass `--fork`:
`pixi run build -- --fork=<core checkout>`. `scripts/zig-build.sh` gives
the flag to the toolchain build it runs too. `recipe/recipe.yaml`
fetches nothing: it takes the same tarball as a sha256-checked source in
`zig-pkg/` and runs `zig build conda` with `--system zig-pkg`, which
takes packages from there only.

### Build R as Python wheels

One `r-zig` wheel per platform, the same on every OS: the base and the
graphics add-on, which is the one R tree without the files of the
translations, tcltk and openblas add-ons, with OpenMP on:

```bash
pixi run build                         # the installed tree, libraries vendored
pixi run verify-tree                   # its static checks
pixi run package-toolchain             # the toolchain tree and its three group archives
pixi run recommended                   # R's 15 recommended packages
pixi run verify-package                # archive the tree, check the archives relocated
pixi run -e wheel wheel                # -> dist/wheel/r_zig{,_compilers,_build_tools,_extras,_toolchain,_recommended}-4.6.2.post21-*.whl
pixi run -e wheel wheel-test           # pip-install them into fresh venvs, a group at a time, and use them
pixi run -e wheel wheel-omp-test       # R's OpenMP beside MKL's or torch's in one Python process
```

`wheel` takes the build tools for `r-zig-build-tools` from the toolchain
tree (`pixi run toolchain`, which `package-toolchain` runs)
and the recommended packages from `dist/recommended/R-<ver>-zig`
(`pixi run recommended`). It reads which files to leave out of `r-zig`
from the translations, tcltk and openblas archives in `dist/`
(`pixi run package`, which `verify-package` runs first). It stops,
naming the task, when any of these is missing.

Six wheels split as the conda packages do, for Linux, macOS and Windows
(win_amd64 and win_arm64; there `wheel-test` runs
`scripts/wheel-test-windows.py`):

| wheel | holds | requires | conda package |
|---|---|---|---|
| `r-zig` | the relocatable R tree, the base and the graphics add-on, with libomp; rzig, console scripts `R`/`Rscript`, `r_zig.r_home()`, `r_zig.pth` (rpy2), `lib/pkgconfig/libR.pc` | nothing | r-zig-base and r-zig-graphics (what r-zig-slim brings) |
| `r-zig-compilers` | llvm-openmp's headers (omp.h; Windows also libomp.lib), on linux also libstdc++'s C++ headers | `r-zig`, PyPI `ziglang>=0.17.1,<0.17.2` | r-zig-compilers |
| `r-zig-build-tools` | unix: GNU make and zip, and pkgconf for `R CMD`; Windows: the build tools of R's makefiles (rzig's sh and applets, busybox-w32's archivers, make, zip, cygpath, pkgconf, rzig as dlltool) | `r-zig` | r-zig-build-tools |
| `r-zig-extras` | nothing | `r-zig`, PyPI `cmake>=4.4,<4.5` | r-zig-extras |
| `r-zig-toolchain` | nothing | r-zig-compilers, r-zig-build-tools, r-zig-extras | r-zig-toolchain |
| `r-zig-recommended` | R's 15 recommended packages | `r-zig` | r-zig-recommended |

No wheel: r-zig-tcltk, r-zig-translations and r-zig-openblas. The
wheel's R says `FALSE` for `capabilities("tcltk")`, speaks English and
has R's reference BLAS (Add-ons); the conda packages and the standalone
archives have all three.

`r-zig` (import name `r_zig`) installs packages that need no compiling.
r-zig-compilers brings the PyPI [`ziglang`](https://pypi.org/project/ziglang/)
package as the C/C++ compiler, so no system compiler is needed; alone,
it installs packages that have no configure script and whose Makevars
only sets variables, and compiles such code at run time (`R CMD SHLIB`:
Rcpp's `sourceCpp()`, inline, TMB) with no make. r-zig-build-tools
brings make and the tools for the rest: configure scripts, Makevars
rules, Objective-C, and installing pkgbuild, pak or devtools from
source once. r-zig-extras holds no file: r-zig's `R_HOME/etc/Rprofile.site`
puts the PyPI cmake installed next to it first on `PATH` at every R
start (not with `--vanilla`), so a configure script or
`Sys.which("cmake")` finds it with no setup.

Every wheel of one build has the version `<R version>.post<build>`
(4.6.2.post21 is build 21 of R 4.6.2, the conda build number) and
requires the others exactly (`==`). Upgrade them together:
`pip install -U r-zig-toolchain` (and `r-zig-recommended` when
installed); `pip install -U r-zig` alone leaves the groups at the old
build, and `pip check` names their pins.

Not on PyPI yet: install from `dist/wheel` (your own build, or a CI
run's artifacts: `r-zig-wheel-<runner>` holds a platform's six wheels;
downloading an artifact needs a GitHub login), ziglang and cmake first,
so that pip needs no index for the rest. The wheels need Python 3.8 or
newer and a pip that knows `manylinux2014` (pip 19.3 or newer): Rocky
Linux 8's own python3 (3.6, pip 9) finds no distribution. Packages go
into R's user library (on linux `~/.local/share/R/<platform>-zig/<R
version>`), not into the venv: two venvs share it, and removing a venv
leaves it.

```bash
pip install 'ziglang>=0.17.1,<0.17.2' 'cmake>=4.4,<4.5'
pip install --no-index --find-links dist/wheel r-zig-toolchain r-zig-recommended
```

Once a release has put them on PyPI (`.github/devdocs/RELEASE.md`), the
same from the index, at the release's build (`4.6.2.post<N>`, the same
code as conda's `_N` and the GitHub Release `v4.6.2-<N>`):

```bash
pip install r-zig                 # R; packages that need no compiling
pip install r-zig-toolchain       # + the compilers, the build tools and cmake
pip install r-zig-recommended     # + MASS, Matrix, mgcv, survival, ...
R --version
```

A front end that embeds R (littler, RInside, Rserve's executable,
rpy2's API mode) links with `R CMD config --cppflags` and `--ldflags`,
on every channel: Makeconf's `LIBS` names only the C library's own
libraries (`-lm -ldl -lrt -lpthread` on linux, `-ldl -lm` on macOS,
`-lm` on Windows), since libR names its own (b15-wheel F46). The flags
hold no `-fopenmp` (build 19): libR links its OpenMP runtime itself, and
with the flag Apple's clang stops and a host gcc adds libgomp. With the
wheel, `pkg-config --cflags --libs libR` works too, with
`PKG_CONFIG_PATH=<site-packages>/r_zig/R/lib/pkgconfig` (linux,
macOS). R's headers need a C compiler that takes C23's enum base types
(R_ext/Boolean.h's `typedef enum :int {...} Rboolean`, which R's own
configure turns on for zig's clang): gcc 13 or newer, or clang; gcc 12
(Debian 12's) stops there with `expected '{' before ':' token`.

ziglang is an upstream zig build. Compiled C++ packages link its own
libc++ statically on every OS, so they need no C++ runtime (with
conda-forge's zig, which would link conda's shared libc++, rzig keeps
it static). On linux that holds since build 16; gcc's libstdc++ is only
`R_ZIG_ENV_LIBS=1`'s (the section "zig-* libraries first, linux C++
with libc++, and R_ZIG_ENV_LIBS"), and its headers are the ones
r-zig-compilers holds on linux (`.github/devdocs/CXX-STDLIB.md`). Linux
wheels are `manylinux2014` (glibc 2.17). OpenMP: every wheel has it
(`$(SHLIB_OPENMP_CFLAGS)` packages such as data.table run threaded with
the wheel's libomp), on macOS and Windows too from build 19 on: R's
libomp runs beside torch's or scikit-learn's own in one Python process
(Add-ons, "OpenMP beside another runtime"; before build 19 those wheels
had no OpenMP, `.github/devdocs/b18-wheel-blas/PLAN.md`, WHEEL-1). PyPI has no Fortran compiler:
packages with Fortran sources need LLVM
`flang` on PATH (the compilers archive's, below: extract it anywhere and
put its `R-<ver>-zig/lib/R/bin/toolchain/flang/bin` on PATH; sf, through
classInt, needs it), and R's FC, rzig's `zig-fc`, stops with a message when
there is none. pip leaves ziglang installed when the groups are
uninstalled, and rzig still finds it; uninstall ziglang too for R alone.
Details: `.github/devdocs/feat-wheel-minimal/PLAN.md` (the wheels' first
design) and `.github/devdocs/runtime-capabilities/PLAN.md` (RC-D8, one
wheel on every OS).

### Standalone archives

R also comes as plain archives that need nothing installed first: no
conda, pixi or Python (the compilers group's `.tar.xz` needs `xz`, which
minimal images such as Debian 11's, Rocky Linux 8's and Ubuntu 26.04's lack).
Until a release is published they are a CI run's artifacts,
`standalone-<runner>-upstream` and `toolchain-<OS>-<arch>-upstream`. Six kinds, `.tar.gz` (Windows `.zip`) but the
compilers group, `.tar.xz` on every platform, each with a `.sha256`
beside it:

- **The base**, one per platform: `R-<ver>-<platform>.tar.gz`, for
  example `R-4.6.2-linux-64.tar.gz`. R alone, with its libraries: it
  runs R, installs packages that need no compiling and answers
  `R CMD config`. It is the one R tree without the add-ons' files, what
  the conda package `r-zig-base` holds: with ICU, libdeflate, readline
  (linux, macOS) and OpenMP; on linux and macOS without `png()` (the
  Add-ons table). Its
  `R_HOME/bin/toolchain` holds only rzig, the compiler front R's
  Makeconf names, and the objects rzig adds to links (linux
  `dso_fini.o` and `cxx_libcxx.o`, win-64 `cfguard.o`, win-arm64
  `clear_cache.o`), plus on linux `libstdcxx-shim/` (two headers
  libstdc++ needs with zig) and on linux and macOS `rcmd/patch` and
  `rcmd/curl` (rzig as patch and as curl, on `R CMD`'s `PATH` only).
- **The add-ons**, four per platform:
  `R-<ver>-<platform>-graphics.tar.gz`, `-translations.tar.gz`,
  `-tcltk.tar.gz` and `-openblas.tar.gz` (`.zip` on Windows). Each
  holds the files of one add-on and unpacks over the base (the Add-ons table says what each
  brings). The graphics archive has the fonts and their fontconfig
  configuration beside the cairo module, and the tcltk archive Tcl/Tk's
  own libraries and scripts (on linux with the X11 libraries Tk needs),
  which a conda environment gets from the add-on package's dependencies.
  The base with graphics, translations and tcltk is the R that
  `pixi add r-zig` installs. The openblas archive holds one library,
  `libopenblas_zig`; with it, and `R_ZIG_BLAS` not set, OpenBLAS is R's
  BLAS ("BLAS: R's own, OpenBLAS, Accelerate or any other").
- **The compilers group**, one per platform:
  `R-<ver>-<platform>-compilers.tar.xz`, about 99 MB (linux-64). It
  holds zig 0.17 (PyPI's `ziglang` build, which is the ziglang.org
  release), flang 23.1.5 (flang-pixi's flang-zig and flang-rt-zig, the
  compiler R's own Fortran was built with: the driver, its runtime and
  the intrinsic modules), OpenMP's headers (Windows also
  `libomp.lib`) and on linux libstdc++'s C++ headers (`libstdcxx/`).
  `ZIG_BIN` still overrides the group's zig. Run Fortran through
  zig-fc (`R CMD config FC`): the bare `toolchain/flang/bin/flang` needs
  `-fintrinsic-modules-path` with the target's directory under
  `toolchain/flang/lib/clang/23/finclude/flang/` (Windows has two, with
  the same files).
- **The build-tools group**, one per platform:
  `R-<ver>-<platform>-build-tools.tar.gz` (`.zip` on Windows). GNU make and Info-ZIP's zip in `usr/bin` on every
  OS, and pkgconf, as `pkgconf` and `pkg-config`: in `rcmd/` on linux and
  macOS, on `R CMD`'s `PATH` only; on Windows in `usr/bin`, with sh and
  the tools R's makefiles and `configure.win` scripts run: rzig's
  applets (rzig as `sh.exe` and `bash.exe`, and r-zig's small applet
  launcher under every other tool's name, which starts `sh.exe
  --rzig-applet NAME`; build 20), busybox-w32 for tar, gzip, unzip, xz
  and patch (through the same launcher), cygpath, and rzig as
  `dlltool.exe`, the dlltool rustc runs ("Rust and Go packages"). All
  are built from source with zig ("The toolchain's programs" lists
  them); no MSYS2 program since build 15. R puts `usr/bin` first on
  `PATH`, in R and under `R CMD`. The binutils R's Makeconf names on
  Windows (nm, objdump, strip, dlltool, windres, as) come with R itself,
  in `R_HOME/bin/toolchain` beside gcc.exe: they are rzig, which reads
  and writes COFF itself and runs `zig dlltool`, `zig rc` and `zig cc`,
  on x86_64 and arm64 alike.
- **The extras group**, one per platform:
  `R-<ver>-<platform>-extras.tar.gz` (`.zip` on Windows, about 10 MB on
  linux-64): cmake 4.4.5, CMake's release built with zig
  (libs-zig-pixi's `zig-cmake`; held below 4.5, which breaks the Boost
  arrow fetches), `bin/cmake` and `share/cmake-4.4/` (Modules,
  Templates), under `cmake/`, for packages that build a bundled library
  with CMake. R puts `cmake/bin` on `PATH` after the build tools'
  directory, in R and under `R CMD`. It is one static program that loads
  only system libraries: glibc 2.17 or newer on linux, macOS 13 or newer,
  system DLLs on Windows. On macOS it is built without CoreFoundation,
  so `cmake --open` is not supported.
- **The recommended packages**, one per platform:
  `R-<ver>-<platform>-recommended.tar.gz` (`.zip` on Windows): R's 15
  recommended packages under `R_HOME/library/`, compiled with the
  platform's one R. Extracted over the base, they need no group and no
  add-on.

Every archive has the same top directory, `R-<ver>-zig/`; an add-on's
files sit where the one R tree has them, the
recommended packages' files under its `R_HOME/library/`, and a group
archive's under its `R_HOME/bin/toolchain/`, each directory
with `SOURCES` (the package each file comes from, a conda-forge package,
for `flang/` and `openmp/` flang-pixi's packages on prefix.dev's
`universe` channel, for `usr/` and `rcmd/` the release tarball each
built tool comes from, with its sha256, and r-zig for its own programs,
for `cmake/` libs-zig-pixi's `zig-cmake` and the zig-* packages linked
into it, on the same channel, or, for `zig/`, PyPI's `ziglang` wheel,
its sha256, and where its source is) and `LICENSES/`.
Extract the ones you need into one directory; no file is in two of
them:

```bash
for f in R-4.6.2-linux-64*.sha256; do sha256sum -c "$f"; done
tar -xzf R-4.6.2-linux-64.tar.gz                # R-4.6.2-zig/
tar -xzf R-4.6.2-linux-64-graphics.tar.gz       # + R-4.6.2-zig/lib/R/library/grDevices/libs/cairo.so, fonts/, etc/fonts/
tar -xzf R-4.6.2-linux-64-translations.tar.gz   # + R-4.6.2-zig/lib/R/library/translations/
tar -xzf R-4.6.2-linux-64-tcltk.tar.gz          # + R-4.6.2-zig/lib/R/library/tcltk/ and Tcl/Tk in R-4.6.2-zig/lib/
tar -xzf R-4.6.2-linux-64-openblas.tar.gz       # + R-4.6.2-zig/lib/R/lib/libopenblas_zig.so.0
tar -xJf R-4.6.2-linux-64-compilers.tar.xz      # + R-4.6.2-zig/lib/R/bin/toolchain/zig/, flang/, openmp/ and (linux) libstdcxx/
tar -xzf R-4.6.2-linux-64-build-tools.tar.gz    # + R-4.6.2-zig/lib/R/bin/toolchain/usr/bin/ (make, zip) and rcmd/ (pkgconf)
tar -xzf R-4.6.2-linux-64-extras.tar.gz         # + R-4.6.2-zig/lib/R/bin/toolchain/cmake/
tar -xzf R-4.6.2-linux-64-recommended.tar.gz    # + R-4.6.2-zig/lib/R/library/{MASS,Matrix,...}/
R-4.6.2-zig/bin/Rscript -e 'R.version.string'
# Windows: R-4.6.2-win-64-build-tools.zip + R-4.6.2-zig\Library\lib\R\bin\toolchain\usr\bin\ (sh, make, ...)
```

On macOS, `tar -xf` extracts every kind, the `.tar.xz` too. On Windows,
`tar -xf` extracts the `.zip` files the same way, and R is
`R-4.6.2-zig\Library\lib\R\bin\x64\Rscript.exe` (Windows on ARM:
`bin\Rscript.exe`, R has no sub-architecture there). Once the base is
extracted, R's own reader extracts the compilers `.tar.xz`; run it where
you extracted R:

```bat
R-4.6.2-zig\Library\lib\R\bin\x64\Rscript.exe -e "untar('R-4.6.2-win-64-compilers.tar.xz', exdir = '.', tar = 'internal')"
```

System32's `tar -xf` extracts it too where `tar --version` lists liblzma
(Windows 11's current builds; Windows 10's `tar.exe` has none).
When a compile misses a group,
rzig's message says which archive to extract or what to put on `PATH`.

`pixi run package` makes the base archive and the four add-on
archives, `pixi run package-toolchain` the group archives and `pixi run
package-recommended` the recommended packages' archive (after `pixi run
recommended`, which builds them), in `dist/`. CI
makes all of them: the base, add-on and recommended archives, which it
keeps 30 days from a dispatch (7 from other runs), and the group
archives (30 days).
Each release from build 15 on publishes them on the GitHub Release
`v<R version>-<build>` (for example `v4.6.2-15`), with `SHA256SUMS`, an
attestation of every archive and wheel, and the source of every GPL,
LGPL and MPL part (`R-<ver>-<build>-sources.tar` and its
`SOURCES-MANIFEST.tsv`); none is published yet.

#### Download and verify

Once a release is published (none is yet), with curl and the
[GitHub CLI](https://cli.github.com) for the attestation:

```bash
v=4.6.2; n=21; url=https://github.com/luciorq/r-zig-pixi/releases/download/v$v-$n
curl -LO $url/R-$v-linux-64.tar.gz -LO $url/SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS   # macOS: shasum -a 256 -c R-$v-osx-arm64.tar.gz.sha256
gh attestation verify R-$v-linux-64.tar.gz -R luciorq/r-zig-pixi \
  --signer-workflow luciorq/r-zig-pixi/.github/workflows/release.yaml
```

Windows (cmd): `curl -LO` the `.zip` and its `.sha256`, compare
`certutil -hashfile R-4.6.2-win-64.zip SHA256` with it, then
`tar -xf`. The `.sha256` files and `SHA256SUMS` are checksums; the
archives, wheels and sources are attested.

#### Requirements and limits

- Linux: glibc 2.17 or newer, x86_64 or aarch64; musl (Alpine) is not
  supported. `tar`, and `xz` for the compilers' `.tar.xz`: minimal
  container images often lack it (the debian 12, ubuntu 20.04 to 24.04
  and rocky 8 images; opensuse/leap's has no tar). Nothing else has to be
  installed to compile packages: where the host has no `ar`, `ranlib`,
  `which` or `find` (Debian's, Ubuntu's and Red Hat's images, Ubuntu
  24.04's desktop), `R CMD` has R's own, last on its `PATH`.
- macOS: 13 or newer to run R, 15 or newer to compile packages.
- Windows: 10 or 11 on x64, 11 on arm64.
- The path: R does not support a directory with spaces in it (R's own
  rule, R-admin, "Installing R under Unix-alikes" and "Installing R
  under Windows"): R starts and installs R-only packages there, but
  `R CMD config` and every compiled package stop at Makeconf's
  `include`. Non-ASCII characters work, on linux and macOS with a
  UTF-8 locale (in the C locale R's `system2()` stops on such a path).
  On Windows keep the directory you extract into within about 100
  characters: the longest file is 120 characters below `R-4.6.2-zig\`
  (MAX_PATH).
- Moving the extracted tree, with packages installed in it, keeps them
  working: CI builds packages there, renames the directory, and loads
  and builds them again (verify-package's scenario 5, every platform).

#### Downloads from a browser

The programs are not signed. curl, pip and conda set no quarantine
mark; a browser does.

- macOS: `tar` copies the archive's quarantine attribute to every file,
  and Gatekeeper then blocks R. Remove it after extracting and before R
  first runs: `xattr -dr com.apple.quarantine R-4.6.2-zig` (after a
  blocked first run, removing it was not enough).
- Windows: System32's `tar -xf` and PowerShell's `Expand-Archive` do
  not copy the Mark of the Web to the files; Explorer's "Extract all"
  does, so run `Unblock-File` on the zip first if you use Explorer.
  SmartScreen may ask before an unsigned program first runs from
  Explorer; Smart App Control blocks unsigned programs.

The facts behind these are in `.github/devdocs/b15-release/PLAN.md`
(F5, F6, F9 to F11, F29, F30, F34).

### Older Linux HPC servers

The Linux build targets glibc 2.17 (both the R build itself and the
package-compilation toolchain it ships: rzig compiles every package
for that floor), so the binaries, and any CRAN package compiled
against them, run on much older distributions than the build machine,
without a separate build.

### The platform packages are compiled for

rzig names R's own platform on every command it runs, on every OS:
`-target` to zig (`x86_64-linux-gnu.2.17`, `aarch64-native.13.0`,
`aarch64-windows-gnu`, ...) with `-mcpu=baseline`, and `--target=` to
flang, which compiles for its target's baseline CPU without that flag
(on x86_64 flang refuses `-mcpu=`). So a package is compiled for R's
architecture and that architecture's baseline CPU, whatever zig or
flang is found first on PATH. A package's own `-march` or `-mcpu`
comes after rzig's flag and wins; rzig drops `-mtune=` from zig's
commands, because zig reads it as the CPU to compile for. Windows left the target to zig until build 11, when an x64 zig
on Windows on ARM compiled for x64 against an arm64 R. On linux and
Windows the scripts stop when pixi installed the environment for
another platform than the machine's (an emulated one, such as win-64
on Windows on ARM). On macOS they do not: an osx-64 environment under
Rosetta on an arm64 Mac is supported, and rzig names osx-64 as the
target there.

### Libraries on demand

In a conda environment (and in Windows' wheel and archives) R brings the
zig-* libraries it links itself (zlib, curl, OpenSSL, libxml2, ICU, the
cairo stack, ...). On linux and macOS the wheel and the standalone
archives carry none to compile against: there zlib, libcurl and libxml2
are fetched as well, so building such a package needs prefix.dev to be
reachable. A package that needs another one (sf and terra: GDAL; arrow; magick; pdftools: poppler;
ncdf4: netCDF; gert: libgit2; gmp; units: udunits2) gets it fetched
before its `configure` runs, from a map that ships with R:

- `R_HOME/etc/zig-libs-needs.tsv`: which zig-* packages (and tools,
  such as cmake) an R package's build needs, made from build logs'
  link lines. Every platform but WebAssembly has one; a package that is
  not in the map installs as before.
- `R_HOME/etc/zig-libs-manifest.tsv`: every zig-* package of the
  release's lock with its file name, sha256 and dependencies, so each
  release fetches exactly the libraries it was tested with.

The install preflight (`R CMD INSTALL`, patch 0009, through rzig)
looks the package up in the map, takes the zig-* packages and their
dependencies that neither R's environment (nor `R_ZIG_EXTRA_ENV`'s) has,
downloads each from the channel (universe), checks its sha256 and unpacks it into
a per-user cache: `${XDG_CACHE_HOME:-~/.cache}/r-zig/zig-libs/<triple>`
(Windows `%LOCALAPPDATA%\r-zig\zig-libs\<triple>`). rzig searches that
directory right after R's own zig-libs, `R CMD` puts its `.pc` files
there on `PKG_CONFIG_PATH`, and its `bin/` (cmake, nc-config) is first
on `PATH` for that package's configure and build only. On Windows the
cache is also `R_TOOLS_SOFT` for such a package's build (sf, terra,
gdalraster and udunits2 copy their data from `$(R_TOOLS_SOFT)/share`),
unless you set `R_TOOLS_SOFT` yourself; `LOCAL_SOFT` stays. A second install
finds the libraries in the cache; two installs at once share it (one
fetches, the other waits). A fetch that fails stops the install with a
line that names the zig-* package, instead of letting the package fall
back to another library. With a user `Makevars`, whose compilers the
preflight does not judge, it is this fetch alone, and one that fails is a
message and no stop; `R_ZIG_NO_PREFLIGHT=1` skips both.

rzig is `R_HOME/bin/toolchain/rzig`, on no PATH with the wheel or the
archives: `"$(R RHOME)/bin/toolchain/rzig" libs need sf` there.

```sh
rzig libs need sf          # what the map says, and what would be fetched
rzig libs want gdal        # fetch by package, pkg-config module or library
rzig libs list             # what the cache holds; rzig libs dir: where
```

`R_ZIG_LIBS_FETCH=0` fetches nothing (the cache and the environments
only); `R_ZIG_LIBS_CHANNEL` names another channel, or a directory with
the channel's `<subdir>/<file>` layout (no network, or behind a proxy:
zig's HTTP client cannot tunnel https through one). rzig is
`R_HOME/bin/toolchain/rzig` (`rzig.exe` on Windows).

### zig-* libraries first, linux C++ with libc++, and R_ZIG_ENV_LIBS

libs-zig-pixi's `zig-*` conda packages hold static libraries built with
zig in `<env>/zig-libs/<triple>` (`x86_64-linux-gnu`, `aarch64-linux-gnu`,
`x86_64-macos`, `aarch64-macos`, `<arch>-windows-gnu`; on Windows
`<env>\Library\zig-libs\<triple>`). When one is
installed, rzig searches its headers and archives before the
environment's own on every OS, every `R CMD` puts its `.pc` files first
on `PKG_CONFIG_PATH` and its `bin/` on `PATH` after R's build tools (unix:
`etc/Rcmd_environ`, as Windows' `Rcmd_environ`: every `R CMD`
subcommand and what it starts, not plain R sessions; on unix, with no
zig-* package installed, neither is added, and `R_ZIG_LIBS`, the
directory's path, is still exported)
and CMake's toolchain file adds it to
`CMAKE_PREFIX_PATH`, which CMake searches before the environments (a
package's own `-DCMAKE_PREFIX_PATH` stays first). A linux or macOS link
whose code names libiconv also takes zig-libiconv's
`libiconv.a`, as packages compile `iconv_open` as `libiconv_open`. On
linux and macOS a package's shared library does not export the symbols
of the zig-libs archives it links (linux: a version script in rzig's
cache; macOS: rzig cuts their names from the library's exports after
the link), so it calls its own copies.

C++ on linux links zig's libc++ statically, as on macOS and Windows
(through build 15 it linked gcc's libstdc++). A package that uses the
C++ API of a conda-forge or distribution library, which are libstdc++
builds, then fails at load. sf, terra and gdalraster (GDAL), magick
(ImageMagick), and protolite and RProtoBuf (protobuf) fail this way
against conda-forge's libraries. With the `zig-*` packages installed in
their place (zig-gdal, zig-geos and zig-proj; zig-imagemagick;
zig-protobuf) they build and load. rzig warns at the link when a C++
package uses the C++ API of such a library (not its C API alone). When
the C++ library has no `zig-*` package, set `R_ZIG_ENV_LIBS=1` (unix; in
`etc/Renviron.site` or `~/.Renviron`, for the whole library) and
reinstall the library's C++ packages: it compiles as build 15 did, no
zig-libs (neither their `.pc` files nor their tools, such as `protoc`,
on `R CMD`'s paths), and on linux libstdc++ for C++. zlib alone stays
zig-zlib's under the switch, when it is installed (its two headers,
`libz.a` and `zlib.pc`). C++ packages of the two runtimes must not be
loaded in one session: R warns at load when they are, naming the
packages to reinstall (a library built with build 15 or earlier is all
libstdc++).

R's own HTTPS (its libcurl) on linux and macOS trusts a CA file and a
directory of certificates together:

- the file: `SSL_CERT_FILE`, else R's environment's `ssl/cacert.pem`
  (`R_ZIG_CA_BUNDLE`, set in `etc/Renviron`; in a conda env the
  `ca-certificates` package, a run dependency of r-zig-base), else the
  system bundle (`/etc/ssl/certs/ca-certificates.crt` and the other
  distributions' names);
- the directory: `SSL_CERT_DIR`, else the system's
  (`/etc/ssl/certs`, or `/etc/pki/ca-trust/extracted/pem/directory-hash`
  on Fedora and RHEL).

So a certificate added with `update-ca-certificates` or `update-ca-trust`
(a TLS-inspecting proxy's) is trusted through the system directory,
and R's bundle still serves a host whose own store is old or missing.
macOS has no such directory (its keychain is not read): there add the
certificate to a file named by `SSL_CERT_FILE`. `CURL_CA_BUNDLE` set, or
`R_ZIG_CA_BUNDLE` emptied: upstream R's rule (`CURL_CA_BUNDLE`, else
libcurl's own file). Windows uses its certificate store, as CRAN's R.
`R_ZIG_ENV_LIBS` does not change this. The standalone archive and the
wheel ship the bundle of their build day: update the system store, or
point `SSL_CERT_FILE` at a newer bundle.

### Environment variables

The variables r-zig reads, from build 18 on. On/off switches take `1`,
`true` or `yes` (any case) as on. `R_ZIG_ALLOW_DOWNLOADS` and
`R_ZIG_BLAS_VERBOSE` are on with any value that is not empty.

For users:

<!-- the list below is zigbuild/tools/environ.zig's register: zig run zigbuild/tools/environ.zig -- README.md -->

| variable | what it does |
|---|---|
| `R_ZIG_EXTRA_ENV=<env root>` | one more environment of headers and libraries (and its zig-libs), after R's own |
| `R_ZIG_TOOLCHAIN_ENV=<env root>` | the environment that holds zig and flang (and on linux libstdc++'s headers), when it is not R's own |
| `R_ZIG_ENV_LIBS=1` | unix: compile as build 15 did, no zig-libs; on linux C++ with gcc's libstdc++, for C++ libraries built with it (the section above) |
| `R_ZIG_PKG_BUILDER` | `auto` (unset), `make` or `zig`: who builds a package's compiled code |
| `R_ZIG_JOBS=<n>` | `rzig build`'s parallel jobs |
| `R_ZIG_ALLOW_DOWNLOADS=1` | let a package download a prebuilt library while it installs (patches 0029 and 0032, and on linux and macOS `R CMD`'s curl; r-zig gives it zig-* instead) |
| `R_ZIG_LIBS_FETCH=0` | fetch no zig-* library: a package the map says needs one that neither R's environment nor the cache has stops, naming it (libraries on demand, above) |
| `R_ZIG_LIBS_CHANNEL=<url or dir>` | where the zig-* packages are fetched from: another channel's url, or a directory with the channel's `<subdir>/<file>` layout (offline, or behind a proxy) |
| `R_ZIG_NO_PREFLIGHT=1` | skip the install preflight and the zig version check |
| `R_ZIG_BLAS` | the BLAS provider (BLAS section) |
| `R_ZIG_CA_BUNDLE` | the CA bundle R's libcurl trusts after the user's (set in `etc/Renviron`) |
| `R_ZIG_SYSTEM_FONTS=1` | upstream R's font families instead of the bundled Liberation fonts |
| `R_ZIG_CARGO_LINKER`, `R_ZIG_CARGO_CC`, `R_ZIG_CARGO_CXX`, `R_ZIG_CARGO_AR` | cargo's and cc-rs's tools, when they are not R's |
| `ZIG_BIN` | the zig to run |
| `R_ZIG_ENV_RPATH` | `0` or `origin`: the rpath into a conda environment (experimental, for `repo/`) |
| `PKG_CONFIG_LIBDIR` | your own replaces the list `R CMD` sets (below) |

For debugging:

| variable | what it does |
|---|---|
| `RZIG_TRACE=1` | print each command rzig runs, and where each `-l` resolves |
| `RZIG_KEEP_ROOT=1` | `rzig build` keeps its build root |
| `RZIG_PRINT_ARGV=1` (`RZIG_OS`, `RZIG_XCRUN`) | print what would run instead of running it (as that OS would) |
| `R_ZIG_BLAS_VERBOSE=1` | say which BLAS was loaded |
| `R_ZIG_MACHO_BINDCHECK=0` | macOS: skip the bind check after a link |

<!-- end of environ.zig's list -->

On linux and macOS `R CMD` sets `PKG_CONFIG_LIBDIR` (from build 18):
zig-libs' `.pc` files, those of R's own prefix (the environment R is
installed in, or the standalone or wheel tree) and those of
`R_ZIG_EXTRA_ENV`; under `R_ZIG_ENV_LIBS=1` the environments' alone. The
host's own `.pc` files (`/usr/lib/.../pkgconfig`) are not searched, so a
standalone or wheel R no longer links a distribution library by
accident. To build against a library that neither R's environment nor
a `zig-*` package has, install it from conda-forge into a conda
environment and name that environment in `R_ZIG_EXTRA_ENV` (its
`lib/pkgconfig` and `share/pkgconfig` are then searched, and rzig adds
its headers and libraries). A `PKG_CONFIG_LIBDIR` of your own replaces
R CMD's list, for example
`PKG_CONFIG_LIBDIR=/usr/lib/x86_64-linux-gnu/pkgconfig` for the
distribution's `.pc` files; that is unsupported: rzig compiles against
zig's glibc headers and searches no host directory, so a distribution
library works only where its `.pc` names include and library
directories outside `/usr/include` and `/usr/lib`, and the result is
bound to that host.

R itself sets `R_ZIG_LIBS` (`etc/Rcmd_environ`), `R_ZIG_CONFIGURE` and
`R_ZIG_C_STD` (`R CMD INSTALL`, for rzig) and the `R_ZIG_*` value
holders in R's `etc/` files (unix: `Renviron`; Windows: `Rcmd_environ`;
two in `Renviron.site`); they are not switches.

rzig's shell has one switch of its own, from build 20:
`RZIG_SH_STRICT=1`. Called `sh`, it then does only what dash does (no
`[[`, arrays or `${x:1}`), which tells whether a script is portable.
Only the value `1` counts, and a shell called `bash` ignores it
(`zigbuild/tools/rzig/applets/README.md`). The shell is `sh.exe` and
`bash.exe` in Windows' build tools.

Removed in build 18: `R_ZIG_SYSTEM_LIBS` (the distribution's libraries
in `/usr`, linux): set, rzig warns once per command that it has no
effect; install the library from conda-forge in R's environment or in
one named by `R_ZIG_EXTRA_ENV`, and on linux set `R_ZIG_ENV_LIBS=1` for
a C++ library built with libstdc++. `R_ZIG_TOOLCHAIN_HINT` is no longer
shown by the install preflight. rzig's build option `linux-libcxx` is
gone: linux C++ is zig's libc++, libstdc++ only under `R_ZIG_ENV_LIBS`.

## CI

Everything runs on GitHub-hosted runners: `toolchain` (the toolchain
groups, once per platform), `build` (ubuntu-26.04,
ubuntu-26.04-arm, macos-26, macos-26-intel, windows-latest,
windows-11-arm: the one R of each platform, the `default` environment,
plus openblas on all six;
the same steps in the same order on
every OS, on the installed tree, which is the tree the standalone base
and add-on archives are cut from), and `conda-package` for all six
subdirs (linux-64,
linux-aarch64, osx-arm64, osx-64, win-64, win-arm64; it builds
r-zig-recommended, and the linux-64 leg r-zig-cross-emscripten-wasm32
and the emscripten-wasm32 r-zig-base, a seventh subdir). In the full
tier the `default` legs of `build` also build and verify R's
recommended packages and make the wheels. Publishing `conda-package`'s
packages to the `universe`
channel on prefix.dev (OIDC trusted publishing) happens only in a
dispatch of `build.yaml` on `main`, once, in the `conda-publish` job
after all six `conda-package` legs passed (seven subdirs: the linux-64
leg's emscripten-wasm32 too), and only while the
repository variable `CONDA_PUBLISH` is `true`; a push never publishes.
That variable is a release switch: it is set only for a build-number
bump's publish and deleted after it (chore-review-consistency M3; the
install section names universe's newest build).
There is no self-hosted fleet: the former gamma/omicron/kappa runners
were decommissioned in September 2026 and fully removed on 2026-09-24.
Docs-only changes (`*.md`, `.github/devdocs/`, `LICENSE`) skip the
workflow; on a pull request that changed code, a push that adds only
docs since a green run of the workflow runs one small `changes` job and
skips the rest (`.github/workflows/changes.yaml`).

Two tiers (build 16, `.github/devdocs/b16-ci/PLAN.md`). Every pull
request push and every push to `main` runs the push tier: the
`toolchain` job and `default` on all six platforms (12 jobs), all built
with upstream zig, the ziglang.org release
(PyPI's `ziglang`, `pixi run fetch-zig`), which the toolchain groups and
the wheels ship. The full tier runs on a pull request labelled `full-ci`
(when the label is added, then on every push while it stays) and on a
manual dispatch (`pixi run ci-trigger` for main, `gh workflow run
build.yaml --ref <branch>` for a branch): all 12 legs (`default` and
`openblas`, the BLAS provider check, on all six), `conda-package` and `wasm` (linux-64: the
emscripten-wasm32 R, its cross R and their tests, `scripts/wasm-build.sh`);
on the same label the
`conda-zig` workflow builds `default` on all six with conda-forge's zig
(the zig conda users compile packages with, r-zig-compilers'; the conda
packages' R is built with upstream zig), and `gen-config` runs when
the pull request touches its paths. `full-ci` is the only label. A pull
request merges to `main` only with a green `full-ci` run on its head;
stacked pull requests merge through the top one.

The build legs of both tiers wait for the `toolchain` job
(`.github/workflows/toolchain.yaml`), six legs, one per platform. Each
runs the toolchain build's unit tests (`toolchain-test`), makes the
toolchain tree and its three group archives (`package-toolchain`), checks
the tree (`verify-toolchain`) and uploads the archives as the artifact
`toolchain-<OS>-<arch>-upstream` (for example `toolchain-Linux-X64-upstream`;
`conda-zig`'s without `-upstream`). Every build
leg downloads its platform's archives first and unpacks them
(`unpack-toolchain`), so `contract` compiles in the compile tree. The
`default` legs run `verify-package`: the base archive, then the five scenarios with the
downloaded group archives (the base alone, with the recommended
packages' archive over it when the leg made one; with the compilers
group; with the build-tools group; with the extras group; and the
archives extracted by the OS's own tools into a non-ASCII path, used,
then moved). They upload the base archive, the add-on archives and
the recommended packages' archive as `standalone-<runner>-upstream` (for example
`standalone-macos-26-upstream`). The base, add-on and recommended archives
are kept 30 days from a dispatch (a release takes them from that run)
and 7 days from other runs, the group archives 30; a release
(release.yaml) publishes them. A platform whose `toolchain` leg fails
fails only its own build legs.

The `build` and `toolchain` jobs set `SOURCE_DATE_EPOCH` to the
checked-out commit's time for every step, so the archives' member
times (the Windows `.zip` too: `zigbuild/tools/ziptime.zig` sets its
entries' times after zip, and the tree is never touched), the wheels'
and the `Built:` time of R's base packages come from the commit, not
the clock. Two runs of one commit give the same group archives, and
one tree zipped twice the same bytes. In the base, add-on and
recommended archives (and the r-zig and r-zig-recommended wheels made
from those trees) R no longer keeps the clock's time or the build
directory: methods' and tools' databases read `SOURCE_DATE_EPOCH`
(patch `0024-source-date-epoch-times`), a package's code and help
databases hold no build directory (patch
`0023-path-free-install-records`), and the recommended packages'
`Built:` is `SOURCE_DATE_EPOCH`'s time
(`zigbuild/recommended/build.zig`). On linux-64 two builds at different
paths and times gave the same standalone archives and wheel
(`.github/devdocs/wave18/PLAN.md`, F7). The repro compare still lets
the members that differed before these changes differ
(`scripts/repro-compare.py`; `.github/devdocs/b15-release/PLAN.md`,
F59, F60). The `conda-package` job does not set it:
`scripts/conda-package.sh` takes `SOURCE_DATE_EPOCH` when it is set,
else the commit's time, and gives it to the solve (`--exclude-newer`),
the packages' times and R's build. A local `pixi run package` takes
`SOURCE_DATE_EPOCH` when it is set, else the checkout's HEAD commit
time.

zig-toolchain-core (the target table, and the shared rules and the
shims rzig builds on) is not vendored. Four `build.zig.zon` files (the
root's and those of `zigbuild/toolchain`, `zigbuild/tools/rzig` and
`zigbuild/conda`) name one release of it by url and hash, and
`rzig-test` fails when they differ or when the recipe names another.
The `toolchain` and `build` legs let zig fetch it. The recipe's build
never fetches it: `recipe/recipe.yaml` lists the same tarball as a
source with its sha256, and its script runs `zig build conda` with
`--system zig-pkg`. To build against a local checkout of the core,
pass `--fork=<dir>` to `zig build`; `scripts/zig-build.sh` passes a
`--fork=<dir>` among its arguments to the toolchain build too.

`conda-zig` runs the same `build` steps (`.github/workflows/build-r.yaml`,
shared by both workflows) on `default` for all six runners with
conda-forge's zig, the env's, after a `toolchain` job of its own built
with it (`build`'s artifacts' names end in `-upstream`, its don't). It
is the once-per-wave gate of the zig conda users compile with: on pull
requests labelled `full-ci`, on demand (`gh workflow run
conda-zig.yaml`) and for `v*` tags. Until build 16 it was
`upstream-zig`, the same legs with upstream zig on an `upstream-zig`
label, while `build` used conda-forge's zig. A dispatch of `build.yaml`
on `main` with `-f repro=true`, once per wave, runs the push tier and
compares its archives with `main`'s push run of the same commit.

The build, conda-zig, stress, repo, release-check, win-binary,
gen-config and sources workflows are gated behind one repo variable, an emergency
kill switch rather than a cost control (hosted runners are free for
this public repo); release (its own switch, below) does not read it:

```bash
gh variable set ENABLE_HOSTED_JOBS --body false  # pause all CI jobs
gh variable set ENABLE_HOSTED_JOBS --body true   # resume
```

No commit or workflow edit needed either way. Publishing has a switch
of its own, `CONDA_PUBLISH`: without it a dispatch on main still builds
and tests every subdir and uploads nothing. Set it for a build-number
bump's release and delete it after the release's check
(`.github/devdocs/RELEASE.md`):

```bash
gh variable set CONDA_PUBLISH --body true   # after the bump merges
gh workflow run build.yaml --ref main        # conda-publish uploads all seven subdirs
gh variable delete CONDA_PUBLISH             # after universe and a fresh env check out
```

`sources.yaml` reads `CONDA_PUBLISH` too. It builds and tests the build
tools' source packages (`recipe-sources/recipe.yaml`: r-zig-source-make,
-zip, -busybox and -pkgconf, noarch) on a dispatch and on a pull
request that touches the recipe. It uploads them to `universe` only on
a dispatch on `main` while `CONDA_PUBLISH` is `true`.

Two more workflows publish, each only on a manual dispatch on `main`
with a switch of its own, unset by default and set for one release:
`release.yaml` (`R_ZIG_RELEASE=true`) puts the archives and wheels of
the dispatch that published conda on a GitHub Release, first as a
draft, with the copyleft sources and attestations, and, once that
release is published, the wheels on PyPI (a TestPyPI rehearsal first;
each index's upload waits for the owner's approval of its GitHub
environment); `repo.yaml` (`R_ZIG_REPO_PUBLISH=true` and its `publish`
input; experimental) deploys the linux binary package repository to
GitHub Pages and installs from it. `release-check.yaml` then checks a
release on all six platforms as a user gets it. The steps are
`.github/devdocs/RELEASE.md`'s. Neither `release.yaml` nor `repo.yaml`
has published anything yet.

## More detail

Build internals, platform-specific fixes, and the CI/publish pipeline are
tracked in `.github/devdocs/`, one directory per branch.
`.github/devdocs/README.md` maps them: the newest release's record, the
current build's tracks and the history. The steps every release follows
are `.github/devdocs/RELEASE.md`. The original build design that code
comments cite is `.github/devdocs/feat-zig-build/PLAN.md` (milestone 5,
2026-07).

## Licence

MIT for this repository's build scaffolding; R (GPL-2.0-only OR GPL-3.0-only),
the patches to R in `zigbuild/patches/`, r-zig's patches to busybox-w32 in
`zigbuild/busybox/patches/` (busybox-w32's GPL-2.0-only), r-zig's patches to
GNU make in `zigbuild/make/patches/` (make's GPL-3.0-or-later) and the bundled
third-party components keep their own licences. See the scope note in
`LICENSE`.

The R that ships for linux and macOS has GNU readline inside libR, so
the base there (`r-zig-base`, the base archive, the `r-zig` wheel) is
GPL-3.0-only. Windows' base has no readline and keeps R's
GPL-2.0-only OR GPL-3.0-only (`.github/devdocs/runtime-capabilities/PLAN.md`,
RC-D7).
