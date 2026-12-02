What changes for a user from build 14 (published on 2026-11-30) to
build 15. The details are in the README and in the build-15 records
(`.github/devdocs/b15-*/`); recipe/recipe.yaml's `14 → 15` entry lists
every change to the conda packages.

### Windows: build tools built with zig, no MSYS2

- r-zig-build-tools on Windows is busybox-w32 (as `sh` and `bash`, and
  a small launcher under every other tool name), GNU make, Info-ZIP zip,
  pkgconf and cygpath, all built from their release sources with zig,
  for x64 and for ARM (native arm64 programs on Windows on ARM, no x64
  emulation). No package ships an MSYS2 program or depends on an m2
  package.
- r-zig-native-tools (build 14's opt-in) is now an empty package that
  brings r-zig-build-tools; `R_ZIG_NATIVE_TOOLS` has no effect. For an
  MSYS2 userland (Rtools45's or Git for Windows' `usr\bin`), set R's own
  `R_CUSTOM_TOOLS_PATH`, with `CMAKE_GENERATOR=MSYS Makefiles`.
- busybox takes paths longer than 260 characters, so a package that
  deletes a deep build directory (a cargo target directory) works.
- r-zig-tcltk is on win-arm64 too.
- `sessionInfo()` names the BLAS and LAPACK DLLs on Windows.

### Every OS

- Info-ZIP zip is in the build-tools group on linux and macOS too.
- With `R_ZIG_TOOLCHAIN_ENV`, R puts that environment's build tools on
  `PATH`, on every OS.
- Rust packages: R makes its own compiler cargo's linker and cc-rs's C
  and C++ compiler and archiver, so a Rust package needs no second C
  toolchain (conda-forge's or rustup's Rust on linux and macOS; rustup's
  gnu or gnullvm host on Windows). `R_ZIG_CARGO_LINKER`, `_CC`, `_CXX`
  and `_AR` name other tools. rustc's libraries go to zig as they are,
  with nothing copied into `~/.cache/r-zig`.
- Go packages: R's compilers answer Go's question for an archiver, so a
  cgo build needs no `-extar` and no host `ar`.
- On linux and macOS a package recipe's `$(TAR)` is `tar` when R's `TAR`
  is `internal` (Rust packages unpacking vendored crates).
- A package whose Makevars uses an automatic variable (`$@`), or on
  Windows a per-file `<file>-CPPFLAGS`, is built with make, which reads
  them, instead of failing.
- R's CMake toolchain file names R's C and C++ compilers when a build
  names none, so a bundled CMake build (nloptr's NLopt) needs no host
  `c++`.
- A front end that embeds R (littler, RInside, rpy2's API mode) links
  with `R CMD config --ldflags` alone: Makeconf's `LIBS` names only the
  C library's own libraries.

### Python wheels and standalone archives (not published yet)

- Six wheels, versioned `4.6.2.post15`: r-zig, r-zig-compilers,
  r-zig-build-tools, r-zig-extras (PyPI's cmake), r-zig-toolchain and
  r-zig-recommended; the r-zig wheel has `libR.pc`, and rpy2's API mode
  builds against it on linux and macOS.
- The standalone archives come in three flavors (slim, minimal and
  full), each with its recommended packages' archive; the Windows zips
  are reproducible, and the base carries rzig's and zig's licence texts.
- They are published only by the release workflow, after the conda
  packages (`.github/devdocs/RELEASE.md`); the linux binary package
  repository moves to GitHub Pages and is still unpublished.
