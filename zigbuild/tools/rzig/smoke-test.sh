#!/usr/bin/env bash
# Smoke test for rzig on linux (feat-no-host-paths phase F3): real compiles
# through the real zig.
#
#   zigbuild/tools/rzig/smoke-test.sh [R-prefix]
#   pixi run rzig-test <R-prefix>     (test.sh: the unit and check tests,
#                                      then this with that prefix)
#
# 1. Copies of rzig named zig-cc, zig-cxx, zig-ar and zig-ranlib build a C
#    and a C++ shared library, a static archive and a program using all
#    three, which must run. The libraries must carry their SONAME and need
#    glibc 2.17 at most; the C++ one links zig's libc++ statically and
#    exports rzig's C++ runtime marker (the linux default since b16 T9,
#    B16-D54; objects/cxx_libcxx.zig), the C one has no marker; under
#    R_ZIG_ENV_LIBS (or an rzig built with linux-libcxx=false) it needs
#    gcc's libstdc++.so.6 and no libc++ (libstdcxx.zig).
#    The shared libraries carry rzig's finalization object (dso_fini.zig,
#    beside the copies as R's build installs it beside rzig), which a C++
#    library with a static destructor needs to unload cleanly. The copies
#    sit in a small R-shaped tree,
#    <root>/lib/R/bin/toolchain, as R installs rzig: <root>/lib holds the
#    env's libstdc++.so.6 and libgcc_s.so.1 (the runtime, as a tree's
#    lib/ does), and beside the copies are libstdcxx-shim/ (rzig's build
#    installs it) and libstdcxx/, the env's libstdc++ headers (the
#    compilers group's place). That root has no include/ and no
#    conda-meta, so its only flag on a C command is -L<root>/lib on links
#    (no rpath), and R_ZIG_EXTRA_ENV is unset for this part: an extra
#    environment would add an rpath.
# 2. With an R prefix (an installed tree such as dist/slim/R-4.6.2-zig,
#    whose bin/toolchain is rzig since F3a): small C, C++, Fortran and
#    OpenMP packages install from source and load, and with
#    RZIG_SMOKE_CRAN=1 (verify-helpers.sh's switch_on: 1, true or yes)
#    also CRAN's Rcpp, data.table and quadprog.
#
# Needs zig on PATH (or ZIG); for 2. also flang and make: run it inside the
# pixi env the tree was built in.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# the C++ runtime checks (stdcxx_wrong, elf_needed): verify-helpers.sh,
# which reads OS (this test is linux only)
OS=linux
. "$here/../../../scripts/verify-helpers.sh"
ZIG=${ZIG:-$(command -v zig)}
T=$(mktemp -d "${TMPDIR:-/tmp}/rzig-smoke.XXXXXX")
trap 'rm -rf "$T"' EXIT

# (zig's local cache out of the source tree, which the recipe copies)
"$ZIG" build --build-file "$here/build.zig" --cache-dir "${ZIG_LOCAL_CACHE_DIR:-$T/zig-cache}" --prefix "$T/build"
# the R-shaped tree (above); its environment is <root>, so the copies go
# to <root>/lib/R/bin/toolchain, which $T/rzig names
root="$T/root"
rz="$root/lib/R/bin/toolchain"
mkdir -p "$rz" "$rz/libstdcxx/lib"
ln -s "$rz" "$T/rzig"
for n in zig-cc zig-cxx zig-ar zig-ranlib; do
  cp "$T/build/bin/rzig" "$rz/$n"
done
cp "$T/build/bin/dso_fini.o" "$T/build/bin/cxx_libcxx.o" "$rz/"
cp -R "$T/build/bin/libstdcxx-shim" "$rz/"
env_dir=${CONDA_PREFIX:?run it through pixi, for the libstdc++ headers and runtime of the env}
ln -s "$env_dir/lib/gcc" "$rz/libstdcxx/lib/gcc"
cp -L "$env_dir/lib/libstdc++.so.6" "$env_dir/lib/libgcc_s.so.1" "$root/lib/"

# --- 1. libraries and a program ---------------------------------------------------
mkdir -p "$T/src"
cat > "$T/src/hello.c" << 'EOF'
int hello(void) { return 42; }
EOF
cat > "$T/src/greet.cpp" << 'EOF'
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>
extern "C" int greet(int n) {
  try {
  if (n < 0) throw std::runtime_error("negative");
  std::vector<int> v(n);
  std::iota(v.begin(), v.end(), 1);
  return std::accumulate(v.begin(), v.end(), 0);
  } catch (const std::exception &e) {
  return -static_cast<int>(std::string(e.what()).size());
  }
}
EOF
cat > "$T/src/twice.c" << 'EOF'
int twice(int x) { return 2 * x; }
EOF
cat > "$T/src/main.c" << 'EOF'
#include <stdio.h>
int hello(void); int greet(int); int twice(int);
int main(void) { printf("%d %d %d %d\n", hello(), greet(10), greet(-1), twice(21)); return 0; }
EOF

mkdir "$T/out-rzig"
(
  cd "$T/out-rzig"
  export ZIG_BIN="$ZIG"
  unset R_ZIG_EXTRA_ENV
  t=$T/rzig
  "$t/zig-cc" -O2 -fpic -c ../src/hello.c -o hello.o
  "$t/zig-cc" -shared -o libhello.so hello.o
  "$t/zig-cxx" -O2 -fpic -c ../src/greet.cpp -o greet.o
  "$t/zig-cxx" -shared -o libgreet.so greet.o
  "$t/zig-cc" -O2 -c ../src/twice.c -o twice.o
  "$t/zig-ar" rcs libtwice.a twice.o
  "$t/zig-ranlib" libtwice.a
  "$t/zig-cc" -o main ../src/main.c -L. -lhello -lgreet -ltwice
  out=$(LD_LIBRARY_PATH=".:$root/lib" ./main)
  [ "$out" = "42 55 -8 42" ] || { echo "error: main printed '$out'" >&2; exit 1; }
)
echo "ok: C and C++ shared libraries, archive and program built through rzig; the program runs"

o=$T/out-rzig
readelf -d "$o/libhello.so" | grep -q 'SONAME.*\[libhello.so\]' || { echo "error: libhello.so has no SONAME" >&2; exit 1; }
readelf -d "$o/libgreet.so" | grep -q 'SONAME.*\[libgreet.so\]' || { echo "error: libgreet.so has no SONAME" >&2; exit 1; }
# greet() throws, so libgreet.so calls into the runtime: with libc++ it
# holds it (no shared C++ runtime, no undefined std::__1) and exports the
# marker; with libstdc++ it needs libstdc++.so.6 (verify-helpers.sh)
LINUX_CXX="$(linux_cxx_mode "$T/rzig/zig-cc")"
w="$(stdcxx_wrong "$o/libgreet.so")"
[ -z "$w" ] || { echo "error: libgreet.so ($LINUX_CXX) $w" >&2; exit 1; }
if [ "$LINUX_CXX" = libc++ ]; then
  nm -D --defined-only "$o/libgreet.so" | grep -q ' R_zig_cxx_stdlib$' || { echo "error: libgreet.so does not export rzig's C++ runtime marker R_zig_cxx_stdlib" >&2; exit 1; }
  ! nm -D --defined-only "$o/libhello.so" | grep -q ' R_zig_cxx_stdlib$' || { echo "error: libhello.so, C, has the C++ runtime marker" >&2; exit 1; }
  rt_word="links zig's libc++ statically and exports the C++ runtime marker (libhello.so none)"
else
  elf_needed "$o/libgreet.so" | grep -qx 'libstdc++\.so\.6' || { echo "error: libgreet.so does not need libstdc++.so.6" >&2; exit 1; }
  rt_word="needs libstdc++.so.6 and no libc++"
fi
glibc=$(objdump -T "$o/libgreet.so" "$o/main" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1 || :)
case "$glibc" in GLIBC_2.1[0-7]|GLIBC_2.[0-9]|GLIBC_2.[0-9].*|GLIBC_2.1[0-7].*|"") ;; *) echo "error: needs $glibc" >&2; exit 1 ;; esac
echo "ok: SONAMEs set, libgreet.so $rt_word, glibc floor ${glibc:-none} (<= 2.17)"
for f in libhello.so libgreet.so; do
  readelf -S "$o/$f" | grep -q '\.fini_array' || { echo "error: rzig's $f has no .fini_array (dso_fini.zig)" >&2; exit 1; }
done
echo "ok: the shared libraries carry rzig's finalization object"

# A C++ library with a static destructor, unloaded: the destructor runs at
# dlclose, and the program exits 0 (stress round 1, Z9: without the
# finalization object glibc ran it at exit, after dlclose, and crashed).
cat > "$T/src/dtor.cpp" << 'EOF'
#include <cstdio>
#include <string>
struct G { std::string s; G() : s(64, 'x') {} ~G() { std::puts("unloaded"); } };
static G g;
extern "C" int dtor_size() { return static_cast<int>(g.s.size()); }
EOF
cat > "$T/src/unload.c" << 'EOF'
#include <dlfcn.h>
#include <stdio.h>
int main(int argc, char **argv) {
  void *h = dlopen(argv[1], RTLD_NOW);
  if (!h) { puts(dlerror()); return 2; }
  int (*f)(void) = (int (*)(void))dlsym(h, "dtor_size");
  printf("%d\n", f());
  fflush(stdout);
  return dlclose(h);
}
EOF
(
  cd "$o"
  export ZIG_BIN="$ZIG"
  unset R_ZIG_EXTRA_ENV
  "$T/rzig/zig-cxx" -O2 -fpic -c ../src/dtor.cpp -o dtor.o
  "$T/rzig/zig-cxx" -shared -o libdtor.so dtor.o
  "$T/rzig/zig-cc" -o unload ../src/unload.c -ldl
  out=$(LD_LIBRARY_PATH="$root/lib" ./unload ./libdtor.so) || { echo "error: unloading libdtor.so failed (exit $?), printed '$out'" >&2; exit 1; }
  [ "$out" = "$(printf '64\nunloaded')" ] || { echo "error: unloading libdtor.so printed '$out'" >&2; exit 1; }
)
echo "ok: a C++ library unloads cleanly (its static destructor runs at dlclose, exit 0)"

# --- 2. R packages through an installed tree's own rzig -----------------------------
[ $# -ge 1 ] || exit 0
tc=$1/lib/R/bin/toolchain
for n in zig-cc zig-cxx zig-ar zig-ranlib; do
  [ "$(head -c4 "$tc/$n")" = $'\x7fELF' ] || { echo "error: $tc/$n is not rzig" >&2; exit 1; }
done
echo "== $tc: zig-cc zig-cxx zig-ar zig-ranlib are rzig"
R=$1/bin/R
# the tree's linux C++ runtime: libstdc++, or zig's static libc++ from an
# rzig built with linux-libcxx (b16 T9; verify-helpers.sh's linux_cxx_mode)
LINUX_CXX="$(linux_cxx_mode "$tc/zig-cc")"
echo "== linux C++ runtime: $LINUX_CXX"

mkpkg() { # mkpkg NAME: DESCRIPTION, NAMESPACE; sources added by the caller
  mkdir -p "$T/pkgs/$1/R" "$T/pkgs/$1/src"
  printf 'Package: %s\nVersion: 0.1\nTitle: rzig smoke\nDescription: rzig smoke test.\nLicense: MIT\nAuthor: r-zig\nMaintainer: r-zig <r-zig@example.org>\n' "$1" > "$T/pkgs/$1/DESCRIPTION"
  printf 'useDynLib(%s)\nexportPattern(".")\n' "$1" > "$T/pkgs/$1/NAMESPACE"
}
mkpkg rzc
cat > "$T/pkgs/rzc/src/c.c" << 'EOF'
#include <Rinternals.h>
SEXP rzc_hello(void) { return Rf_ScalarInteger(42); }
EOF
echo 'hello <- function() .Call("rzc_hello", PACKAGE = "rzc")' > "$T/pkgs/rzc/R/f.R"
mkpkg rzcxx
cat > "$T/pkgs/rzcxx/src/cxx.cpp" << 'EOF'
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>
#include <Rinternals.h>
extern "C" SEXP rzcxx_sum(SEXP x) {
  std::vector<double> v(REAL(x), REAL(x) + Rf_xlength(x));
  try {
    if (v.empty()) throw std::runtime_error("empty");
  } catch (const std::exception &e) {
    return Rf_mkString(e.what());
  }
  return Rf_ScalarReal(std::accumulate(v.begin(), v.end(), 0.0));
}
EOF
echo 'csum <- function(x) .Call("rzcxx_sum", as.double(x), PACKAGE = "rzcxx")' > "$T/pkgs/rzcxx/R/f.R"
mkpkg rzf
cat > "$T/pkgs/rzf/src/dbl.f90" << 'EOF'
subroutine dbl(n, x)
  integer, intent(in) :: n
  double precision, intent(inout) :: x(n)
  double precision, allocatable :: t(:)
  character(len=12) :: buf
  allocate(t(n))
  t = 2d0 * x
  x = t
  deallocate(t)
  write(buf, '(i0)') n  ! the flang runtime's formatted I/O
end subroutine
EOF
echo 'dbl <- function(x) .Fortran("dbl", length(x), x = as.double(x), PACKAGE = "rzf")$x' > "$T/pkgs/rzf/R/f.R"
mkpkg rzomp
cat > "$T/pkgs/rzomp/src/omp.c" << 'EOF'
#ifdef _OPENMP
#include <omp.h>  /* before R's headers, whose `match` macro breaks it */
#endif
#include <Rinternals.h>
SEXP rzomp_threads(void) {
  int n = 0;
#ifdef _OPENMP
#pragma omp parallel
  {
#pragma omp single
    n = omp_get_num_threads();
  }
#endif
  return Rf_ScalarInteger(n);
}
EOF
printf 'PKG_CFLAGS = $(SHLIB_OPENMP_CFLAGS)\nPKG_LIBS = $(SHLIB_OPENMP_CFLAGS)\n' > "$T/pkgs/rzomp/src/Makevars"
echo 'threads <- function() .Call("rzomp_threads", PACKAGE = "rzomp")' > "$T/pkgs/rzomp/R/f.R"

mkdir -p "$T/lib"
pkgs="rzc rzcxx rzomp"
grep -q '^FLIBS = .*flang_rt' "$1/lib/R/etc/Makeconf" && command -v flang > /dev/null && pkgs="$pkgs rzf"
# R CMD INSTALL builds these through rzig build (tier 1, patch 0013), so
# the compilers' lines appear only under RZIG_TRACE, which also names the
# tier: shown, not asserted (a zig line may start with the variables
# rzig set for it, ZIG_LIB_DIR= or Windows' _LINK_=). The first 8 lines
# by sed itself, which reads to the end: `| head -8` closed the pipe
# early and sed's SIGPIPE (141) stopped the script under pipefail, now
# and then (b16 T9 round 3: 2 of 4 runs on omega)
for p in $pkgs; do
  RZIG_TRACE=1 "$R" CMD INSTALL -l "$T/lib" "$T/pkgs/$p" > "$T/install-$p.log" 2>&1 || { cat "$T/install-$p.log"; exit 1; }
done
{ grep -hE "rzig build: tier|^zig-c[^:]*: ([A-Z_]+=('[^']*'|[^ ]*) )*[^ ]*zig" "$T"/install-*.log || true; } | sed -n '1,8s/^/   /p'
OMP_NUM_THREADS=2 R_SMOKE_LIB="$T/lib" R_SMOKE_PKGS="$pkgs" "$R" --vanilla -s -e '
  lib <- Sys.getenv("R_SMOKE_LIB")
  pkgs <- strsplit(Sys.getenv("R_SMOKE_PKGS"), " ")[[1]]
  for (p in pkgs) library(p, lib.loc = lib, character.only = TRUE)
  stopifnot(hello() == 42L, csum(1:4) == 10, identical(csum(numeric()), "empty"))
  if ("rzf" %in% pkgs) stopifnot(identical(dbl(c(1, 2.5)), c(2, 5)))
  mk <- readLines(file.path(R.home("etc"), "Makeconf"))
  omp <- any(grepl("^SHLIB_OPENMP_CFLAGS *=.*-fopenmp", mk))
  cat("OpenMP threads:", threads(), "\n")
  if (omp) stopifnot(threads() == 2L)
  cat("ok:", paste(pkgs, collapse = ", "), "built through rzig load and run\n")
' 2>&1 || { echo "error: R package checks failed" >&2; exit 1; }
# linux C++ is gcc's libstdc++ (feat-linux-libstdcxx): no package needs
# libc++ or a shared Fortran runtime (stdcxx_wrong), and the C++ one
# (rzcxx_sum throws) needs libstdc++.so.6, R's runtime
for so in "$T"/lib/*/libs/*.so; do
  w="$(stdcxx_wrong "$so")"
  [ -z "$w" ] || { echo "error: $so $w" >&2; exit 1; }
  if elf_needed "$so" | grep -E 'flang_rt'; then
    echo "error: $so links a shared Fortran runtime" >&2; exit 1
  fi
done
if [ "$LINUX_CXX" = libstdc++ ]; then
  elf_needed "$T/lib/rzcxx/libs/rzcxx.so" | grep -qx 'libstdc++\.so\.6' ||
    { echo "error: rzcxx.so does not need libstdc++.so.6" >&2; exit 1; }
  echo "ok: the C++ package needs libstdc++.so.6; no package links libc++ or a shared Fortran runtime"
else
  echo "ok: the C++ package has zig's libc++ statically (no libstdc++.so.6, no shared libc++); no shared Fortran runtime"
fi

if switch_on RZIG_SMOKE_CRAN; then
  R_SMOKE_LIB="$T/lib" "$R" --vanilla -s -e '
    lib <- Sys.getenv("R_SMOKE_LIB"); options(timeout = 300)
    pkgs <- c("Rcpp", "data.table", "quadprog")
    install.packages(pkgs, repos = "https://cloud.r-project.org", lib = lib, type = "source", Ncpus = 4, quiet = TRUE)
    stopifnot(all(pkgs %in% rownames(installed.packages(lib.loc = lib))))
    .libPaths(lib); library(Rcpp); library(data.table); library(quadprog)
    stopifnot(evalCpp("2 + 2") == 4)
    dt <- data.table(g = rep(1:3, 4), x = 1:12)
    stopifnot(identical(dt[, sum(x), by = g][[2]], c(22L, 26L, 30L)))
    sol <- solve.QP(diag(2), c(1, 1), matrix(0, 2, 0), numeric())$solution
    stopifnot(isTRUE(all.equal(sol, c(1, 1))))
    cat("ok: CRAN Rcpp, data.table, quadprog from source through rzig\n")
  ' 2>&1 | grep -v '^\(trying\|Content\|downloaded\|=\+$\)' || { echo "error: CRAN checks failed" >&2; exit 1; }
fi
