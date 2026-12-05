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
- etc/Renviron no longer sets FONTCONFIG_PATH or FONTCONFIG_FILE: R's
  cairo devices load the archive's fonts.conf themselves (unless you set
  either variable), and programs R starts keep their own fontconfig
  setup.
- On linux, R's own libcurl, OpenSSL (with libssh2, nghttp2, libpsl and
  krb5) and fontconfig have private names (`lib*.rz.N`). A package built
  against the system's libcurl, OpenSSL or fontconfig uses the system's,
  with its CA store, whichever loads first; on systems with OpenSSL 3.0
  (Ubuntu 22.04 and 24.04) R's downloads no longer fail after such a
  package loaded.

### Known issue: some Fortran packages do not compile on macOS

On macOS (arm64 and x86_64), the bundled flang 23.1.5 (flang-pixi's
flang-zig) cannot evaluate math intrinsics such as atan, acos, log or
exp, or a power with a real exponent (x**y with y real), at compile
time. Where Fortran needs a constant there (a PARAMETER, an initializer
in a type declaration, array bounds, KIND or LEN, DATA, CASE), the
compile stops, for example:

    error: Value of named constant 'pi' (4._8*atan(1._8)) cannot be
    computed as a constant value

Anywhere else flang only warns ("atan(real(kind=8)) cannot be folded on
host [-Wfolding-failure]") and the value is computed at run time. Those
warnings, R's own build among them, are harmless. Linux builds are not
affected. Earlier builds that use flang-zig on macOS have the same
defect. In December 2026 we compiled every CRAN and Bioconductor 3.23
package with Fortran sources (414 packages). 8 CRAN packages fail to
install on macOS for this reason: BTSR, Delaporte, dglars, fmri,
HMMextra0s, LMest, QTLRel and tweedie. 21 more packages cannot be
installed because they depend on these (Depends, Imports or LinkingTo):
17 on CRAN, among them cplm, mvabund and ChainLadder, and 4 on
Bioconductor (Chicago, Maaslin2, Macarron, benchdamic). No Bioconductor
package fails on its own. There is no supported workaround in this
release, because r-zig compiles Fortran only with its own flang. A
fixed flang build will come in a later r-zig build.

### Known issue: some pointers in macOS binaries load with a wrong offset

zig's macOS linker (zig 0.17.1, which every r-zig build so far uses)
drops part of the information dyld needs for some pointers it fills in
when a library loads: a pointer to an offset inside an exported weak
definition (C++ inline or template static data, C weak data, an
explicitly instantiated class with virtual bases), or several pointers
at different offsets into one symbol of another library. Such a
pointer can point at the start of the object, or at another pointer's
offset, without any error. This defect is the cause of the Fortran
issue above, inside flang. R itself is not affected (none of its
11,680 such pointers is wrong), nor are the 36 compiled CRAN packages
we checked, among them Rcpp, RcppEigen, RcppArmadillo, data.table,
Matrix, stringi, igraph and duckdb (their tests pass). Other packages
were not checked; code compiled with -fvisibility=hidden is not
affected. A later r-zig build adds a link-time check that stops a
package whose link has such a pointer; the defect is not fixed in zig
yet.
