#!/usr/bin/env bash
# Install the r-zig wheels the way a pip user would and use them with the
# pixi env out of the picture: fresh venv, no CONDA_PREFIX, and PATH
# scrubbed to the venv + /usr/bin:/bin (`run`), or to the venv alone
# (`run_venv`) where a host make or zig would stand in for a group the
# venv does not have (R itself needs no more: hermetic-check.sh). Six
# wheels, the base, a package per toolchain group, the one that installs
# every group and R's recommended packages, added one at a time
# (feat-standalone-toolchain B29 a; phase 4; b15-wheel W4, W6). The checks
# both wheel tests share are scripts/wheel_checks.py's (b15-wheel W2):
#   - r-zig alone (no ziglang, no make): the R/Rscript console scripts and
#     `python -m r_zig` run R, the one capability profile of every OS
#     (the base and graphics, RC-D8: png, jpeg, tiff, cairo, NLS, ICU and
#     libcurl, and png(), jpeg(), tiff() and svg() each draw a file; no
#     tcltk, no library/translations and no Tcl/Tk file; OpenMP: libomp
#     in r_zig/R/lib, which libR needs, and R's own regions right on four
#     threads; until build 19 macOS had none of cairo, ICU and OpenMP,
#     WHEEL-1), rzig in
#     R_HOME/bin/toolchain with no group's files (B19), TLS; then
#     recipe/test-preflight.R, r-zig-base's own test, with this R (PHASE4
#     Cg10): an R-only package installs, and a compiled one stops in the
#     preflight with `zig-cc: no zig (` and the compilers group's text,
#     whose pip line names r-zig-compilers, and R CMD SHLIB stops with that
#     text too, and of a Makevars rule with both groups' texts
#     (feat-shlib-rzig-build). It narrows PATH to R's bin itself, so no
#     host zig, and no python3 with ziglang, is reachable; lib/pkgconfig/
#     libR.pc is in the wheel (W10); the per-user library and the 15
#     checks of r_zig.pth's finder (wheel_checks.py user-library, finder)
#   - r-zig-recommended (no ziglang needed): recipe/test-recommended.R with
#     the venv's R, then uninstalled: R_HOME/library holds the base
#     packages alone again (W6)
#   - + r-zig-compilers (which brings ziglang, and no make): zig-fc with no
#     flang stops with exit 127 and the compilers group's text, whose pip
#     line says PyPI has no Fortran compiler (B35; PHASE4 Cg3); R CMD
#     INSTALL of a small package with C and C++ sources that calls BLAS
#     through CRAN's usual `$(BLAS_LIBS) $(FLIBS)`, compiled by the PyPI
#     ziglang package through `rzig build` (feat-zig-pkg-build's patch
#     0013; RZIG_TRACE=1, and the log must say `rzig build: tier 1`),
#     through the console script (ZIG_BIN from `import ziglang`) with no
#     make on PATH, and with ZIG_BIN pointing nowhere (python3 -m
#     ziglang); a package built with $(SHLIB_OPENMP_CFLAGS) runs 4
#     OpenMP threads (r-zig-compilers' omp.h, r-zig's libomp; RC-D5);
#     its C++ runtime is static (macOS) or libstdc++.so.6, R's
#     (linux, feat-linux-libstdcxx: the headers are r-zig-compilers',
#     the runtime r-zig's), and a C++ exception thrown in it is caught
#     and reaches R as an error; the compilers (rzig) ignore
#     CONDA_PREFIX and honour R_ZIG_EXTRA_ENV (an env's header, -L and
#     rpath), feat-no-host-paths F3b; a package whose Makevars has a rule
#     (a static library through $(AR)) needs make, and stops in the
#     preflight naming r-zig-build-tools; a front end that embeds R links
#     with `R CMD config` through rzig, the host's C compiler and
#     pkg-config's libR when the host has them (wheel_checks.py frontend;
#     W1, F46); R CMD SHLIB with no make
#     (feat-shlib-rzig-build, patch 0013's one hook): pkgbuild's probe
#     shape and a C++ file build through rzig build and load (no shared
#     C++ runtime), and a Makevars rule stops with rzig's reason, "no make
#     on PATH" and the build tools' pip line, building nothing
#   - + r-zig-build-tools: make is its R_HOME/bin/toolchain/usr/bin/make,
#     which etc/Renviron puts first on PATH, and MAKE is plain `make`
#     (B23, B25); zip is its usr/bin/zip, which utils::zip() runs with
#     PATH = the venv alone (b15-wheel W3, WD11; b15-native's zip in the
#     unix group); the Makevars-rule package builds with it, the
#     Makevars-rule R CMD SHLIB too (rzig build's reason, then make's
#     echoed compile), and so does
#     the C/C++ package through the bundled bin/R with ZIG_BIN unset (the
#     path an embedder such as rpy2 takes: Renviron.site finds ziglang
#     next door) and R_ZIG_PKG_BUILDER=make
#   - + r-zig-toolchain: it resolves from the installed groups and brings
#     r-zig-extras, which brings PyPI's cmake (W4): R started with
#     PATH=/usr/bin:/bin finds that cmake through Rprofile.site, rzig's
#     extras check passes, and a package whose configure runs cmake
#     installs; r-zig-toolchain and r-zig-extras hold no file outside
#     their .dist-info, and r-zig-compilers llvm-openmp's headers,
#     R_HOME/bin/toolchain/openmp/, on linux libstdc++'s too,
#     R_HOME/bin/toolchain/libstdcxx/, and nothing else
#     (feat-linux-libstdcxx); in a second venv, r-zig-toolchain from
#     dist/wheel with no index brings the other four, and that R's make
#     is its own (PHASE4 Cc5)
#   - rpy2 from PyPI beside a fresh r-zig, not activated (ABI on the
#     wheel's R), and in API mode against it where a C compiler works
#     (wheel_checks.py rpy2, rpy2-api; W5, W1)
#   - uninstalling the four groups leaves r-zig whole: rzig's names, its
#     link object and on linux the libstdc++ shims (base_extra_files) and
#     nothing else under R_HOME/bin/toolchain, and a C package still
#     builds, since ziglang stays; a C++ one on linux stops in the
#     preflight with the compilers group's text (libstdc++'s headers left
#     with r-zig-compilers; feat-linux-libstdcxx), on macOS it builds;
#     with ziglang uninstalled too, recipe/test-preflight.R again (PHASE4
#     Cc6)
# None of the six names is on PyPI before the first release (PHASE4
# Cc14): the wheels are installed by file, and pip asks no index for the
# r-zig they require, which is installed by then; the second venv uses
# --no-index. pip fetches ziglang (~100 MB), cmake and rpy2 from PyPI, so
# this needs network; point PIP_FIND_LINKS at a directory holding those
# wheels to avoid that.
. "$(dirname "$0")/env.sh"
. "$(dirname "$0")/verify-helpers.sh"

# One wheel of each name for this R (make-wheel.py), r-zig's first. The
# version is r-zig's, <R version>.post<build> (b15-wheel W9), from its
# file name; every other name has the same.
shopt -s nullglob
w=("$ROOT"/dist/wheel/r_zig-"$R_VERSION"[.-]*.whl)
[ "${#w[@]}" = 1 ] || { echo "error: expected exactly one r_zig-$R_VERSION wheel in dist/wheel, found ${#w[@]} — run 'pixi run -e wheel wheel'" >&2; exit 1; }
ver="$(basename "${w[0]}" | cut -d- -f2)"
wheels=()
for n in r_zig r_zig_compilers r_zig_build_tools r_zig_extras r_zig_toolchain r_zig_recommended; do
  w=("$ROOT"/dist/wheel/"$n"-"$ver"-*.whl)
  [ "${#w[@]}" = 1 ] || { echo "error: expected exactly one $n-$ver wheel in dist/wheel, found ${#w[@]} — run 'pixi run -e wheel wheel'" >&2; exit 1; }
  wheels+=("${w[0]}")
done
wheel="${wheels[0]}" cc_wheel="${wheels[1]}" bt_wheel="${wheels[2]}" ex_wheel="${wheels[3]}" tc_wheel="${wheels[4]}" rec_wheel="${wheels[5]}"
echo "== the wheels of $ver: $(for x in "${wheels[@]}"; do basename "$x"; done | tr '\n' ' ')"
checks() { python "$ROOT/scripts/wheel_checks.py" "$@"; }

T="$(mktemp -d "${TMPDIR:-/tmp}/wheel-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
# pip's cache in the test's directory, removed with it: pip writes
# nothing under the user's home (its default, ~/.cache/pip or
# ~/Library/Caches/pip; b15-wheel F44). A caller's PIP_CACHE_DIR is
# kept.
export PIP_CACHE_DIR="${PIP_CACHE_DIR:-$T/pip-cache}"
echo "== installing $(basename "$wheel") alone into a fresh venv"
python -m venv "$T/venv"
pip_() { "$T/venv/bin/python" -m pip --disable-pip-version-check "$@"; }
listed() { pip_ list 2>/dev/null | grep -iE '^(r-zig[a-z-]*|ziglang|cmake) ' || true; }
pip_ install --quiet "$wheel"
listed
if pip_ show ziglang > /dev/null 2>&1; then
  echo "error: r-zig alone pulled in ziglang" >&2; exit 1
fi

# The package: C (registration + a BLAS ddot call) and C++ (via .Call).
P="$T/src/rzigwheeltest"
mkdir -p "$P/R" "$P/src"
cat > "$P/DESCRIPTION" << 'EOF'
Package: rzigwheeltest
Version: 0.1
Title: r-zig Wheel Contract Test
Description: Compiled-code smoke test for the r-zig wheel.
License: GPL-2
Authors@R: person("r-zig-pixi", role = c("aut", "cre"), email = "noreply@example.com")
EOF
cat > "$P/NAMESPACE" << 'EOF'
useDynLib(rzigwheeltest, .registration = TRUE)
export(dot, cxx_sum, cxx_throw)
EOF
cat > "$P/R/fns.R" << 'EOF'
dot <- function(x, y) .Call(C_dot, as.double(x), as.double(y))
cxx_sum <- function(x) .Call(C_cxx_sum, as.double(x))
cxx_throw <- function(x) .Call(C_cxx_throw, as.character(x))
EOF
cat > "$P/src/dot.c" << 'EOF'
#include <R.h>
#include <Rinternals.h>
#include <R_ext/BLAS.h>
#include <R_ext/Rdynload.h>

SEXP cxx_sum(SEXP x);
SEXP cxx_throw(SEXP x);

static SEXP dot(SEXP x, SEXP y) {
    int n = LENGTH(x), one = 1;
    return ScalarReal(F77_CALL(ddot)(&n, REAL(x), &one, REAL(y), &one));
}

static const R_CallMethodDef calls[] = {
    {"C_dot", (DL_FUNC) &dot, 2},
    {"C_cxx_sum", (DL_FUNC) &cxx_sum, 1},
    {"C_cxx_throw", (DL_FUNC) &cxx_throw, 1},
    {NULL, NULL, 0}
};

void R_init_rzigwheeltest(DllInfo *dll) {
    R_registerRoutines(dll, NULL, calls, NULL, NULL);
    R_useDynamicSymbols(dll, FALSE);
}
EOF
cat > "$P/src/sum.cpp" << 'EOF'
#include <cstdio>
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>
#include <Rinternals.h>

extern "C" SEXP cxx_sum(SEXP x) {
    std::vector<double> v(REAL(x), REAL(x) + LENGTH(x));
    return Rf_ScalarReal(std::accumulate(v.begin(), v.end(), 0.0));
}

// a C++ exception thrown and caught (the C++ runtime's unwinder), its
// message an R error; Rf_error longjmps, so no C++ object is alive then
static void thrower(const std::string &s) { throw std::runtime_error("cxx: " + s); }
extern "C" SEXP cxx_throw(SEXP x) {
    char msg[256] = "";
    try {
        thrower(CHAR(STRING_ELT(x, 0)));
    } catch (const std::exception &e) {
        std::snprintf(msg, sizeof msg, "%s", e.what());
    }
    Rf_error("%s", msg);
    return R_NilValue;
}
EOF
echo 'PKG_LIBS = $(BLAS_LIBS) $(FLIBS)' > "$P/src/Makevars"

mkdir -p "$T/home" "$T/lib1" "$T/lib2" "$T/lib3" "$T/lib6" "$T/lib7"
run_with() {
  local path="$1"; shift
  env -i HOME="$T/home" PATH="$path" TMPDIR="${TMPDIR:-/tmp}" LANG=C.UTF-8 "$@"
}
run() { run_with "$T/venv/bin:/usr/bin:/bin" "$@"; }
run_venv() { run_with "$T/venv/bin" "$@"; }

echo "== console scripts"
run R --version | head -1
run python -m r_zig --version | head -1
run python -c 'import r_zig; print("r_home:", r_zig.r_home()); print("zig_bin:", r_zig.zig_bin())'
r_home="$(run python -c 'import r_zig; print(r_zig.r_home())')"
tc="$r_home/bin/toolchain"

echo "== capability profile, and rzig in the base (inside the installed wheel)"
# One profile on every OS: the wheel is the base and the graphics add-on
# (RC-D8; make-wheel.py leaves the translations and tcltk add-ons' files
# out). Until build 19 linux wrapped slim (cairo, ICU, OpenMP) and macOS
# minimal (none of them; WHEEL-1, user 2026-12-14). Each bitmap device
# and svg() draws a file that starts as its format does: the cairo
# module and the fonts are in the wheel. tcltk is not: capabilities()
# says so (patch 0028) and library(tcltk) fails. NLS stays TRUE without
# the catalogs (RC-D11). R's own OpenMP regions (colSums(), dist()) run
# on one thread unless R is told (R_num_math_threads, RC-F1): on four
# threads here, against the same numbers from BLAS.
run Rscript -e '
  caps <- capabilities()
  want <- c("png", "jpeg", "tiff", "cairo", "NLS", "ICU", "libcurl", "iconv")
  if (!all(caps[want])) stop("capabilities() FALSE: ", paste(want[!caps[want]], collapse = " "))
  stopifnot(!caps[["tcltk"]], inherits(try(suppressWarnings(library(tcltk)), silent = TRUE), "try-error"))
  stopifnot(!dir.exists(file.path(R.home(), "library", "translations")))
  stopifnot(grepl("/r_zig/R/lib/R$", R.home()))
  tc <- file.path(R.home(), "bin", "toolchain")
  stopifnot(file.exists(file.path(tc, c("zig-cc", "rzig"))), !dir.exists(file.path(tc, "usr")))
  set.seed(1); m <- matrix(rnorm(64), 8)
  stopifnot(max(abs(solve(m) %*% m - diag(8))) < 1e-9)
  d <- tempfile("dev"); dir.create(d)
  starts <- list(png = as.raw(c(0x89, 0x50, 0x4e, 0x47)), jpeg = as.raw(c(0xff, 0xd8, 0xff)),
                 tiff = list(as.raw(c(0x49, 0x49, 0x2a, 0x00)), as.raw(c(0x4d, 0x4d, 0x00, 0x2a))), svg = charToRaw("<?xml"))
  for (dev in names(starts)) {
    f <- file.path(d, paste0("plot.", dev))
    get(dev)(f); plot(1:10, main = "r-zig"); invisible(dev.off())
    if (!file.exists(f) || file.size(f) < 1000) stop(dev, "() drew no file")
    b <- readBin(f, "raw", 8L)
    if (!any(vapply(if (is.list(starts[[dev]])) starts[[dev]] else list(starts[[dev]]),
                    function(s) identical(b[seq_along(s)], s), NA)))
      stop(dev, "() wrote a file that does not start as its format does")
    cat(dev, "() drew ", file.size(f), " bytes\n", sep = "")
  }
  invisible(.Internal(setMaxNumMathThreads(4L))); invisible(.Internal(setNumMathThreads(4L)))
  stopifnot(.Internal(setNumMathThreads(4L)) == 4L)
  set.seed(2); x <- matrix(runif(600 * 40), 600)
  g <- tcrossprod(x); s <- diag(g)
  ref <- sqrt(outer(s, s, "+") - 2 * g)[lower.tri(g)]
  stopifnot(max(abs(as.vector(dist(x)) - ref)) < 1e-8, max(abs(colSums(x) - as.vector(rep(1, 600) %*% x))) < 1e-8)
  cat("profile OK (the OpenMP regions of R itself right on 4 threads)\n")
'

# No file of the add-ons the wheel leaves out (make-wheel.py's
# ADDONS_OUT): the tcltk package, Tcl/Tk's libraries and scripts in
# r_zig/R/lib, and R's message catalogs
addon_left=("$r_home"/library/tcltk* "$r_home"/library/translation* "$r_home"/../libtcl* "$r_home"/../libtk* "$r_home"/../tcl8* "$r_home"/../tk8* "$r_home"/lib/libopenblas_zig*)
[ "${#addon_left[@]}" = 0 ] || { echo "error: the wheel holds files of the tcltk, translations or openblas add-on: ${addon_left[*]}" >&2; exit 1; }
echo "ok: no tcltk, Tcl/Tk, translations or OpenBLAS file in the wheel"

# OpenMP's runtime, on every OS (RC-D5; until build 19 macOS had none,
# WHEEL-1): r-zig's own lib/libomp.so (macOS: libomp.dylib), which libR
# needs (and finds through its $ORIGIN/../.. or @loader_path rpath)
omp_rt=("$r_home"/../libomp.*)
[ "${#omp_rt[@]}" = 1 ] || { echo "error: the wheel has ${#omp_rt[@]} r_zig/R/lib/libomp.* files, not one (OpenMP on every OS, RC-D5)" >&2; exit 1; }
if [ "$OS" = linux ]; then
  if command -v readelf > /dev/null 2>&1; then
    readelf -d "$r_home/lib/libR.so" | grep -q 'NEEDED.*\[libomp\.so\]' || { echo "error: libR.so does not need libomp.so" >&2; exit 1; }
  fi
elif command -v otool > /dev/null 2>&1; then
  otool -L "$r_home/lib/libR.dylib" | grep -q '[/[:space:]]libomp\.dylib ' || { echo "error: libR.dylib does not need libomp.dylib" >&2; exit 1; }
fi
echo "ok: OpenMP on, $(cd "$r_home/.." && pwd)/$(basename "${omp_rt[0]}")"

echo "== lib/pkgconfig/libR.pc: in the wheel, relative to itself (b15-wheel W10)"
pc="$r_home/../../lib/pkgconfig/libR.pc"
grep -qx 'rhome=${pcfiledir}/../R' "$pc" || { cat "$pc" >&2; echo "error: no relocatable $pc in the r-zig wheel" >&2; exit 1; }
echo "ok: $(cd "$(dirname "$pc")" && pwd)/libR.pc"

echo "== the per-user library: created at the first start, used by install.packages() (b14-l5 U5; wheel_checks.py)"
checks user-library --python "$T/venv/bin/python" --work "$T/checks"

echo "== rpy2 finds this R when it would find no other (r_zig.pth; b14-l5 D25-D27; wheel_checks.py)"
checks finder --python "$T/venv/bin/python" --r-home "$r_home" --work "$T/finder"

echo "== TLS trust (CA bundle shipped in the wheel, also under --vanilla)"
# conda-forge's libcurl/OpenSSL in the wheel carry the build env's CA path
# compiled in; the wheel ships ssl/cacert.pem and R's libcurl.c picks
# the trust anchors itself (build.zig's installEnvRuntime,
# zigbuild/patches/). Same
# check as verify-bundle.sh: scripts/tls-check.R.
run Rscript --vanilla "$(cd "$(dirname "$0")" && pwd)/tls-check.R"

echo "== r-zig alone: r-zig-base's own test (recipe/test-preflight.R)"
run Rscript "$ROOT/recipe/test-preflight.R"

echo "== + $(basename "$rec_wheel"): r-zig-recommended's own test (recipe/test-recommended.R), then uninstalled (b15-wheel W6)"
# R's 15 recommended packages in R_HOME/library, which r-zig holds none
# of; they need no ziglang (prebuilt) and no make
# (pip may leave a package's empty directories, C32: a package is a
# directory with a file in it)
lib_pkgs() { (cd "$r_home/library" && for d in *; do [ -z "$(find "$d" -type f | head -1)" ] || echo "$d"; done | LC_ALL=C sort | tr '\n' ' '); }
base_pkgs="$(lib_pkgs)"
pip_ install --quiet "$rec_wheel"
listed
run Rscript "$ROOT/recipe/test-recommended.R"
pip_ uninstall --quiet -y r-zig-recommended
left="$(lib_pkgs)"
[ "$left" = "$base_pkgs" ] || { echo "error: R_HOME/library after uninstalling r-zig-recommended holds '$left', not the base's '$base_pkgs'" >&2; exit 1; }
echo "ok: r-zig-recommended installed, tested and uninstalled; R_HOME/library holds the base packages alone again"

echo "== + $(basename "$cc_wheel") (+ ziglang from PyPI)"
pip_ install --quiet "$cc_wheel"
listed
pip_ show ziglang > /dev/null 2>&1 || { echo "error: r-zig-compilers did not bring ziglang" >&2; exit 1; }
[ ! -e "$tc/usr" ] || { echo "error: r-zig-compilers brought $tc/usr" >&2; exit 1; }

echo "== a front end that embeds R, linked with R CMD config (b15-wheel W1, F46; wheel_checks.py)"
checks frontend --python "$T/venv/bin/python" --work "$T/frontend"

echo "== zig-fc: the base's, and with no flang it stops naming flang"
# FC is zig-fc (feat-no-host-paths F3c), rzig like zig-cc. No wheel brings
# a Fortran compiler, so a Fortran compile stops at once: exit 127, with
# rzig's text for the compilers group (feat-standalone-toolchain B35, the
# same on every channel): its pip line says PyPI has no Fortran compiler
# (PHASE4 Cg3; B29 a: pip still has none), and its standalone line names
# the compilers archive, which holds flang since phase 6 ("flang and the
# OpenMP files"). With the venv's bin alone on PATH no host flang is
# reachable. C packages build as before.
cmp -s "$tc/zig-fc" "$tc/zig-cc" || { echo "error: $tc/zig-fc is missing or not the same rzig as zig-cc" >&2; exit 1; }
printf '      end\n' > "$T/nofc.f"
rc=0
(cd "$T" && run_venv "$r_home/bin/R" CMD toolchain/zig-fc -c nofc.f -o nofc.o) > "$T/nofc.log" 2>&1 || rc=$?
# (linux: the pip line names libstdc++'s headers too, groups.zig)
if [ "$OS" = linux ]; then pip_cc="pip install r-zig-compilers (zig and libstdc++'s headers: PyPI has no Fortran compiler)"
else pip_cc="pip install r-zig-compilers (zig only: PyPI has no Fortran compiler)"; fi
if [ "$rc" != 127 ] || ! grep -q '^zig-fc: no flang (' "$T/nofc.log" || ! grep -qF "flang and the OpenMP files" "$T/nofc.log" ||
  ! grep -qF "$pip_cc" "$T/nofc.log"; then
  cat "$T/nofc.log" >&2; echo "error: zig-fc with no flang: exit $rc, or not the compilers group's text (flang and the OpenMP files; pip: no Fortran compiler)" >&2; exit 1
fi
echo "ok: exit 127: $(head -1 "$T/nofc.log")"

echo "== R CMD INSTALL via the console script (ZIG_BIN from import ziglang), no make on PATH: rzig build"
run_venv RZIG_TRACE=1 R CMD INSTALL --preclean -l "$T/lib1" "$P" > "$T/install1.log" 2>&1 || { cat "$T/install1.log" >&2; exit 1; }
grep -q 'rzig build: tier 1' "$T/install1.log" || { cat "$T/install1.log" >&2; echo "error: the console-script install did not build through rzig build (no 'rzig build: tier 1' in its log)" >&2; exit 1; }
# rzig's commands (the two compiles and the link), not its self and
# environment lines [tests-T10]
echo "ok: rzig build: tier 1 ($(grep -E '^zig-(cc|cxx|fc): ' "$T/install1.log" | grep -c -v -E '^zig-(cc|cxx|fc): (self |environment |cache |zig cache: )') rzig commands under PyPI ziglang)"
run Rscript -e "
  library(rzigwheeltest, lib.loc = '$T/lib1')
  stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55)
  e <- tryCatch(cxx_throw('boom'), error = conditionMessage)
  stopifnot(identical(e, 'cxx: boom'))
  cat('compiled package OK (console script; a C++ exception caught)\n')
"

# macOS: the wheel compiles with PyPI ziglang, an upstream zig build,
# which links its own libc++ statically, so C++ packages carry no C++
# runtime dependency. conda-forge's zig is patched to link a shared libc++
# when one sits beside its install (always the case in a macOS conda
# env), so a zig from a conda env on PATH would bring that dependency
# back. linux: gcc's libstdc++ (feat-linux-libstdcxx), r-zig-compilers'
# headers and R's runtime, r_zig/R/lib/libstdc++.so.6, which libR loads.
# (since b16 T9, B16-D54: zig's static libc++ there, libstdc++ only under
# R_ZIG_ENV_LIBS; verify-helpers.sh's linux_cxx_mode, in run's environment)
# OpenMP through R's own flags ($(SHLIB_OPENMP_CFLAGS), a Makevars that
# only sets variables: rzig build, no make): 4 threads in the wheel's
# libomp, with r-zig-compilers' omp.h, on every OS (RC-D5; until build 19
# macOS' flags were empty and the package built without OpenMP, WHEEL-1)
PO="$T/src/rzigwheelomp"
mkdir -p "$PO/src"
printf '%s\n' 'Package: rzigwheelomp' 'Version: 0.1' 'Title: r-zig Wheel OpenMP Test' \
  'Description: OpenMP smoke test for the r-zig wheel.' 'License: GPL-2' \
  'Authors@R: person("r-zig-pixi", role = c("aut", "cre"), email = "noreply@example.com")' > "$PO/DESCRIPTION"
printf '%s\n' 'useDynLib(rzigwheelomp, .registration = TRUE)' > "$PO/NAMESPACE"
cat > "$PO/src/omp.c" << 'EOF'
/* omp.h first: Rinternals.h's `match` macro breaks its declare variant */
#ifdef _OPENMP
#include <omp.h>
#endif
#include <R.h>
#include <Rinternals.h>
#include <R_ext/Rdynload.h>
/* c(threads in a 4-thread team (0: no OpenMP), sum of 0..n-1) */
static SEXP omp_probe(SEXP n) {
    int N = asInteger(n), threads = 0;
    double s = 0;
#ifdef _OPENMP
#pragma omp parallel num_threads(4)
    {
#pragma omp single
        threads = omp_get_num_threads();
    }
#pragma omp parallel for num_threads(4) reduction(+:s)
#endif
    for (int i = 0; i < N; i++) s += i;
    SEXP r = PROTECT(allocVector(REALSXP, 2));
    REAL(r)[0] = threads; REAL(r)[1] = s;
    UNPROTECT(1);
    return r;
}
static const R_CallMethodDef calls[] = {{"omp_probe", (DL_FUNC) &omp_probe, 1}, {NULL, NULL, 0}};
void R_init_rzigwheelomp(DllInfo *dll) { R_registerRoutines(dll, NULL, calls, NULL, NULL); R_useDynamicSymbols(dll, FALSE); }
EOF
printf '%s\n' 'PKG_CFLAGS = $(SHLIB_OPENMP_CFLAGS)' 'PKG_LIBS = $(SHLIB_OPENMP_CFLAGS)' > "$PO/src/Makevars"
run_venv R CMD INSTALL --preclean -l "$T/lib1" "$PO" > "$T/installomp.log" 2>&1 || { cat "$T/installomp.log" >&2; echo "error: the OpenMP package did not install" >&2; exit 1; }
run Rscript -e "
  invisible(loadNamespace('rzigwheelomp', lib.loc = '$T/lib1'))
  r <- .Call(getNativeSymbolInfo('omp_probe', 'rzigwheelomp'), 100000L)
  stopifnot(r[2] == 4999950000)
  if (r[1] != 4) stop('OpenMP threads: ', r[1], ', want 4')
  cat('ok: OpenMP package', r[1], 'threads\n')
"

so="$T/lib1/rzigwheeltest/libs/rzigwheeltest.so"
[ "$OS" != linux ] || LINUX_CXX="$(linux_cxx_mode "$r_home/bin/toolchain/zig-cc" run)"
cxx_wrong="$(cxx_runtime_wrong "$so")"
[ -z "$cxx_wrong" ] || { echo "error: the C++ test package: $cxx_wrong" >&2; exit 1; }
echo "== C++ runtime: $(cxx_runtime_word)"

echo "== CONDA_PREFIX ignored by the compilers (rzig, feat-no-host-paths F3b)"
# An activated env R is not installed in adds nothing: with a poisoned
# conda env as CONDA_PREFIX (#error in zlib.h and omp.h, junk libraries),
# rzig's command lines name only r_zig/R, and the package built that way
# records no rpath.
decoy="$T/decoy"
mkdir -p "$decoy/conda-meta" "$decoy/include" "$decoy/lib"
printf '#error decoy CONDA_PREFIX\n' > "$decoy/include/zlib.h"; cp "$decoy/include/zlib.h" "$decoy/include/omp.h"
printf 'junk' > "$decoy/lib/libz.so"; cp "$decoy/lib/libz.so" "$decoy/lib/libomp.so"
own="$(cd "$r_home/../.." && pwd -P)"
argv="$(run CONDA_PREFIX="$decoy" RZIG_PRINT_ARGV=1 "$r_home/bin/toolchain/zig-cc" -shared -fopenmp -o x.so x.o -lz)"
if printf '%s\n' "$argv" | grep -F "$decoy" || ! printf '%s\n' "$argv" | grep -qxF -- "-L$own/lib" || printf '%s\n' "$argv" | grep -q -- -rpath; then
  printf '%s\n' "$argv" >&2; echo "error: rzig's link line: CONDA_PREFIX named, -L$own/lib missing, or an rpath" >&2; exit 1
fi
mkdir -p "$T/lib4"
run CONDA_PREFIX="$decoy" R CMD INSTALL --preclean -l "$T/lib4" "$P" > "$T/decoy.log" 2>&1 || { cat "$T/decoy.log" >&2; exit 1; }
# The reader: readelf (linux, the wheel env's binutils) or otool (macOS).
# Without one rpath_of prints nothing, which the check below would take
# for "no rpath" (b14-review B9): a note here, an error in CI.
rpath_reader=""
if command -v readelf > /dev/null 2>&1; then rpath_reader=readelf
elif command -v otool > /dev/null 2>&1; then rpath_reader=otool
fi
rpath_of() {
  case "$rpath_reader" in
    readelf) readelf -d "$1" | sed -n 's/.*(R\(UN\)\{0,1\}PATH).*\[\(.*\)\]/\2/p' ;;
    otool) otool -l "$1" | awk '/cmd LC_RPATH/ {r = 1} r && / path / {print $2; r = 0}' ;;
  esac
}
if [ -z "$rpath_reader" ]; then
  cannot_check "neither readelf nor otool on PATH; the decoy package's rpath not checked"
  echo "ok: rzig names only $own (rpath not read)"
else
  rp="$(rpath_of "$T/lib4/rzigwheeltest/libs/rzigwheeltest.so")"
  [ -z "$rp" ] || { echo "error: a package built with CONDA_PREFIX set records an rpath: $rp" >&2; exit 1; }
  echo "ok: rzig names only $own; no rpath ($rpath_reader)"
fi

# R_ZIG_EXTRA_ENV: a standalone R compiling against an env of libraries.
# A package using an env header and library builds, links through the env's
# -L and loads through its rpath (the env is a conda env). The env R was
# built in (it has zlib's header), when there is one.
xenv=""
for e in "$ROOT/.pixi/envs/default"; do
  [ -f "$e/include/zlib.h" ] && [ -d "$e/conda-meta" ] && { xenv="$(cd "$e" && pwd -P)"; break; }
done
if [ -n "$xenv" ]; then
  Z="$T/src/rzigwheelz"
  mkdir -p "$Z/R" "$Z/src" "$T/lib5"
  printf 'Package: rzigwheelz\nVersion: 0.1\nTitle: Test\nDescription: Test package.\nLicense: MIT\nAuthor: r-zig\nMaintainer: r-zig <r-zig@example.org>\n' > "$Z/DESCRIPTION"
  printf 'useDynLib(rzigwheelz)\nexport(zv)\n' > "$Z/NAMESPACE"
  echo 'zv <- function() .Call("rzigwheelz_zv")' > "$Z/R/f.R"
  printf '#include <zlib.h>\n#include <Rinternals.h>\nSEXP rzigwheelz_zv(void) { return Rf_mkString(zlibVersion()); }\n' > "$Z/src/z.c"
  echo 'PKG_LIBS = -lz' > "$Z/src/Makevars"
  run R_ZIG_EXTRA_ENV="$xenv" CONDA_PREFIX="$decoy" R CMD INSTALL -l "$T/lib5" "$Z" > "$T/xenv.log" 2>&1 || { cat "$T/xenv.log" >&2; exit 1; }
  rp="$(rpath_of "$T/lib5/rzigwheelz/libs/rzigwheelz.so")"
  [ "$rp" = "$xenv/lib" ] || { echo "error: rzigwheelz.so's rpath is '$rp', not $xenv/lib" >&2; exit 1; }
  run Rscript -e "library(rzigwheelz, lib.loc = '$T/lib5'); cat('zlib', zv(), '\n')"
  echo "ok: R_ZIG_EXTRA_ENV=$xenv: header, -L and rpath from it"
else
  echo "note: no pixi env with zlib.h next to this checkout; R_ZIG_EXTRA_ENV not exercised"
fi

echo "== R CMD INSTALL with ZIG_BIN pointing nowhere and no zig on PATH (python3 -m ziglang): rzig build"
run_venv ZIG_BIN=/nonexistent/zig RZIG_TRACE=1 "$r_home/bin/R" CMD INSTALL --preclean -l "$T/lib3" "$P" > "$T/install3.log" 2>&1 || { cat "$T/install3.log" >&2; exit 1; }
grep -q 'rzig build: tier 1' "$T/install3.log" || { cat "$T/install3.log" >&2; echo "error: the python3 -m ziglang install did not build through rzig build (no 'rzig build: tier 1' in its log)" >&2; exit 1; }
run "$r_home/bin/Rscript" -e "
  library(rzigwheeltest, lib.loc = '$T/lib3')
  stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55)
  cat('compiled package OK (python3 -m ziglang fallback)\n')
"

echo "== a package that needs make (a Makevars rule: a static library through \$(AR)), with no build tools: the preflight stops"
A="$T/src/rzigwheelar"
mkdir -p "$A/R" "$A/src/foo" "$T/lib6"
printf 'Package: rzigwheelar\nVersion: 0.1\nTitle: Test\nDescription: Test package.\nLicense: MIT\nAuthor: r-zig\nMaintainer: r-zig <r-zig@example.org>\n' > "$A/DESCRIPTION"
printf 'useDynLib(rzigwheelar)\nexport(f)\n' > "$A/NAMESPACE"
echo 'f <- function() .Call("rzigwheelar_f")' > "$A/R/f.R"
printf '#include <Rinternals.h>\nint rzigwheelar_foo(void);\nSEXP rzigwheelar_f(void) { return ScalarInteger(rzigwheelar_foo()); }\n' > "$A/src/f.c"
echo 'int rzigwheelar_foo(void) { return 42; }' > "$A/src/foo/foo.c"
printf 'PKG_LIBS = foo/libfoo.a\n$(SHLIB): foo/libfoo.a\nfoo/libfoo.a: foo/foo.o\n\t$(AR) cr $@ foo/foo.o\n\t$(RANLIB) $@\n' > "$A/src/Makevars"
if run_venv R CMD INSTALL -l "$T/lib6" "$A" > "$T/install6.log" 2>&1; then
  cat "$T/install6.log" >&2; echo "error: the Makevars-rule package installed with no make" >&2; exit 1
fi
# rzig's reason, the build-tools group's text with its pip line, and
# 0009's stop [tests-T11]; nothing installed
if ! grep -qF 'rzigwheelar needs make: src/Makevars has a rule or target line' "$T/install6.log" ||
  ! grep -qF '  pip:         pip install r-zig-build-tools' "$T/install6.log" ||
  ! grep -qF 'which is incomplete (see above)' "$T/install6.log" || [ -e "$T/lib6/rzigwheelar" ]; then
  cat "$T/install6.log" >&2; echo "error: the Makevars-rule package did not stop in the preflight naming r-zig-build-tools" >&2; exit 1
fi
echo "ok: stops naming r-zig-build-tools"

# R CMD SHLIB with no make (feat-shlib-rzig-build): R builds the call
# through rzig build (patch 0013's one hook), compiled by the PyPI
# ziglang: pkgbuild's probe (foo.c beside an invalid junk.c) and a C++
# file, which loads with R's libstdc++.so.6 on linux and no shared C++
# runtime on macOS (cxx_runtime_wrong); a Makevars rule stops with
# rzig's reason, "no make on PATH" and the build tools' pip line, and
# builds nothing.
echo "== R CMD SHLIB with no make on PATH: rzig build"
S="$T/shlib"
mkdir -p "$S/probe" "$S/cx" "$S/rule"
printf 'void foo(int *bar) { *bar = 1; }\n' > "$S/probe/foo.c"
printf 'this is not C (\n' > "$S/probe/junk.c"
printf '%s\n' '#include <string>' '#include <R.h>' '#include <Rinternals.h>' \
  'extern "C" SEXP cx(void) { std::string s("r-zig"); return ScalarInteger((int) s.size()); }' > "$S/cx/cx.cpp"
(cd "$S/probe" && run_venv RZIG_TRACE=1 R CMD SHLIB foo.c) > "$S/probe.log" 2>&1 || { cat "$S/probe.log" >&2; echo "error: R CMD SHLIB foo.c failed with r-zig-compilers and no make" >&2; exit 1; }
(cd "$S/cx" && run_venv RZIG_TRACE=1 R CMD SHLIB -o cx.so cx.cpp) > "$S/cx.log" 2>&1 || { cat "$S/cx.log" >&2; echo "error: R CMD SHLIB -o cx.so cx.cpp failed with r-zig-compilers and no make" >&2; exit 1; }
for l in probe cx; do
  grep -q 'rzig build: R CMD SHLIB, tier 1' "$S/$l.log" || { cat "$S/$l.log" >&2; echo "error: R CMD SHLIB ($l) did not build through rzig build" >&2; exit 1; }
done
[ ! -e "$S/probe/foo.o" ] && [ ! -e "$S/cx/cx.o" ] || { echo "error: R CMD SHLIB through rzig build left an object beside its sources" >&2; exit 1; }
run Rscript -e "
  dyn.load('$S/probe/foo.so'); dyn.load('$S/cx/cx.so')
  stopifnot(.C('foo', 0L)[[1]] == 1L, .Call('cx') == 5L)
  cat('R CMD SHLIB libraries load\n')
"
cxx="$(cxx_runtime_wrong "$S/cx/cx.so")"
[ -z "$cxx" ] || { echo "error: cx.so (R CMD SHLIB through rzig build): $cxx" >&2; exit 1; }
printf 'void x(int *n) { *n = 1; }\n' > "$S/rule/x.c"
printf '%s\n' 'all: $(SHLIB) extra' 'extra:' '	@echo extra' > "$S/rule/Makevars"
if (cd "$S/rule" && run_venv R CMD SHLIB x.c) > "$S/rule.log" 2>&1; then
  cat "$S/rule.log" >&2; echo "error: R CMD SHLIB of a Makevars rule succeeded with no make" >&2; exit 1
fi
if ! grep -qF 'x.so needs make: Makevars has a rule or target line' "$S/rule.log" || ! grep -qF 'no make on PATH' "$S/rule.log" ||
  ! grep -qF '  pip:         pip install r-zig-build-tools; r-zig-toolchain installs every group' "$S/rule.log" ||
  [ -e "$S/rule/x.so" ] || [ -e "$S/rule/x.o" ]; then
  cat "$S/rule.log" >&2; echo "error: R CMD SHLIB of a Makevars rule did not stop with rzig's reason and the build tools' pip line, or built something" >&2; exit 1
fi
echo "ok: foo.c and a C++ file build through rzig build and load (C++ runtime: $(cxx_runtime_word)); a Makevars rule stops naming r-zig-build-tools"

echo "== + $(basename "$bt_wheel")"
pip_ install --quiet "$bt_wheel"
listed
# GNU make is the build-tools group's usr/bin/make, found on PATH: R reads
# etc/Renviron's PATH line, which puts R_HOME/bin/toolchain/usr/bin first
# (ahead of a host make, such as Apple's 3.81 in /usr/bin), and MAKE stays
# `make` (feat-standalone-toolchain B23, B25).
run Rscript -e '
  mk <- Sys.which("make")
  stopifnot(nzchar(mk), file.exists(mk), grepl("bin/toolchain/usr/bin/make$", mk),
            identical(Sys.getenv("MAKE"), "make"))
  cat("make =", mk, "\n")
'

echo "== zip: the build tools' usr/bin/zip, utils::zip() with PATH = the venv alone (b15-wheel W3, WD11)"
run_venv Rscript -e '
  z <- Sys.which("zip")
  stopifnot(nzchar(z), grepl("bin/toolchain/usr/bin/zip$", z))
  d <- tempfile(); dir.create(file.path(d, "zd"), recursive = TRUE); setwd(d)
  writeLines("x", "zd/a.txt")
  stopifnot(utils::zip("z.zip", "zd", flags = "-r9Xq") == 0L, "zd/a.txt" %in% utils::unzip("z.zip", list = TRUE)$Name)
  cat("ok: utils::zip() with", z, "\n")
'

echo "== the Makevars-rule package, built by the wheel's make"
run RZIG_TRACE=1 R CMD INSTALL -l "$T/lib6" "$A" > "$T/install6.log" 2>&1 || { cat "$T/install6.log" >&2; exit 1; }
grep -q 'rzig build: rzigwheelar needs make: src/Makevars has a rule or target line' "$T/install6.log" || { cat "$T/install6.log" >&2; echo "error: the Makevars-rule package did not go to make with rzig build's reason" >&2; exit 1; }
run Rscript -e "library(rzigwheelar, lib.loc = '$T/lib6'); stopifnot(f() == 42L); cat('needs-make package built by the wheel\'s make OK\n')"

echo "== R CMD SHLIB of the Makevars rule, built by the wheel's make"
# rzig build declines it (exit 3, its reason in the trace), and R runs
# make, which echoes its compile
(cd "$S/rule" && run RZIG_TRACE=1 R CMD SHLIB x.c) > "$S/rule-make.log" 2>&1 || { cat "$S/rule-make.log" >&2; exit 1; }
grep -q 'rzig build: x.so needs make: Makevars has a rule or target line' "$S/rule-make.log" &&
  [ -n "$(make_recipes "$S/rule-make.log")" ] && [ -f "$S/rule/x.so" ] ||
  { cat "$S/rule-make.log" >&2; echo "error: R CMD SHLIB of the Makevars rule did not go to the wheel's make with rzig build's reason" >&2; exit 1; }
echo "ok: rzig build's reason, then make built it"

echo "== R CMD INSTALL via bundled bin/R, ZIG_BIN unset (Renviron.site -> sibling ziglang), through the bundled make (R_ZIG_PKG_BUILDER=make)"
run R_ZIG_PKG_BUILDER=make RZIG_TRACE=1 "$r_home/bin/R" CMD INSTALL --preclean -l "$T/lib2" "$P" > "$T/install2.log" 2>&1 || { cat "$T/install2.log" >&2; exit 1; }
if grep -q 'rzig build:' "$T/install2.log"; then cat "$T/install2.log" >&2; echo "error: R_ZIG_PKG_BUILDER=make still ran rzig build" >&2; exit 1; fi
# make's echoed compiles: the toolchain's compilers by their path, which
# rzig's own trace lines (`zig-cc: self <path>`) do not start with [tests-T6]
[ -n "$(make_recipes "$T/install2.log")" ] || { cat "$T/install2.log" >&2; echo "error: no compile make echoed in the make path's log" >&2; exit 1; }
echo "ok: the make path built it"
run "$r_home/bin/Rscript" -e "
  stopifnot(nzchar(Sys.getenv('ZIG_BIN')), file.exists(Sys.getenv('ZIG_BIN')))
  cat('ZIG_BIN =', normalizePath(Sys.getenv('ZIG_BIN')), '\n')
  library(rzigwheeltest, lib.loc = '$T/lib2')
  stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55)
  cat('compiled package OK (bundled bin/R)\n')
"

echo "== + $(basename "$tc_wheel"): resolves from the installed groups and r-zig-extras (+ cmake from PyPI)"
# r-zig-extras is not installed yet: pip takes it from its file, the
# rest from the venv (cmake from PyPI)
pip_ install --quiet "$tc_wheel" "$ex_wheel"
listed
pip_ show cmake > /dev/null 2>&1 || { echo "error: r-zig-extras did not bring cmake" >&2; exit 1; }

echo "== the extras group: PyPI's cmake, found through Rprofile.site with no setup (b15-wheel W4)"
# R started with PATH=/usr/bin:/bin, a venv that is not activated
# (bin/Rscript, not the console script; the venv's bin has PyPI cmake's
# own cmake script): Rprofile.site puts <site-packages>/cmake/data/bin
# first on PATH, where a configure script and rzig's extras check (as
# test-extras.R runs it) find cmake
cm_dir="$(cd "$r_home/../../../../cmake/data/bin" && pwd -P)"
run_with /usr/bin:/bin "$r_home/bin/Rscript" -e "
  w <- Sys.which('cmake')
  stopifnot(nzchar(w), normalizePath(dirname(w)) == '$cm_dir')
  v <- system2('cmake', '--version', stdout = TRUE)[1]
  stopifnot(grepl('^cmake version 4[.]4[.]', v))
  out <- suppressWarnings(system2(file.path(R.home('bin'), 'toolchain', 'zig-cc'), '--rzig-check=extras', stdout = TRUE, stderr = TRUE))
  cat(out, sep = '\n')
  stopifnot(is.null(attr(out, 'status')), startsWith(out[1], 'zig-cc: extras ok: cmake at '),
            normalizePath(dirname(sub('^.*cmake at ', '', out[1]))) == '$cm_dir')
  cat('cmake:', v, 'at', w, '\n')
"
X="$T/src/rzigwheelcmake"
mkdir -p "$X/R" "$T/libx"
printf 'Package: rzigwheelcmake\nVersion: 0.1\nTitle: Test\nDescription: Test package.\nLicense: MIT\nAuthor: r-zig\nMaintainer: r-zig <r-zig@example.org>\n' > "$X/DESCRIPTION"
printf 'export(v)\n' > "$X/NAMESPACE"
printf '#!/bin/sh\nmkdir -p inst\ncmake --version > cmv || exit 1\nhead -1 cmv > inst/cmake_version\n' > "$X/configure"
chmod +x "$X/configure"
echo 'v <- function() readLines(system.file("cmake_version", package = "rzigwheelcmake"))' > "$X/R/v.R"
run_with /usr/bin:/bin "$r_home/bin/R" CMD INSTALL -l "$T/libx" "$X" > "$T/installx.log" 2>&1 || { cat "$T/installx.log" >&2; echo "error: a package whose configure runs cmake did not install" >&2; exit 1; }
run Rscript -e "library(rzigwheelcmake, lib.loc = '$T/libx'); stopifnot(grepl('^cmake version 4[.]4[.]', v())); cat('ok: its configure ran', v(), '\n')"

# The wheels of requirements alone hold no file outside their
# .dist-info. pip lists that directory's own files (METADATA, RECORD,
# INSTALLER, ...) under Files:, so "no file" cannot be the test (PHASE4
# Cc6). r-zig-compilers also holds llvm-openmp's headers, under
# r_zig/R/lib/R/bin/toolchain/openmp/ (make-wheel.py; the OpenMP package
# above; every OS since build 19, RC-D5), and on linux libstdc++'s, under
# .../toolchain/libstdcxx/, where rzig finds them (the C++ compiles
# above).
for d in r-zig-compilers r-zig-extras r-zig-toolchain; do
  di="$(printf '%s' "$d" | tr - _)-$ver.dist-info/"
  own="$di" omp="$di"
  [ "$d" = r-zig-compilers ] && omp="r_zig/R/lib/R/bin/toolchain/openmp/"
  [ "$OS" = linux ] && [ "$d" = r-zig-compilers ] && own="r_zig/R/lib/R/bin/toolchain/libstdcxx/"
  files="$(pip_ show -f "$d" | sed -n '/^Files:/,$p' | sed -e 1d -e 's/^ *//')"
  other="$(printf '%s\n' "$files" | awk -v p="$di" -v q="$own" -v o="$omp" 'index($0, p) != 1 && index($0, q) != 1 && index($0, o) != 1')"
  if ! printf '%s\n' "$files" | grep -qxF "${di}METADATA" || [ -n "$other" ]; then
    also=""
    [ "$omp" = "$di" ] || also=" and $omp"
    [ "$own" = "$di" ] || also="$also and $own"
    printf '%s\n' "$files" >&2; echo "error: $d's files are not its $di$also alone" >&2; exit 1
  fi
  if [ "$own" != "$di" ] && ! printf '%s\n' "$files" | grep -q "^${own}lib/gcc/.*/include/c++/vector\$"; then
    echo "error: $d holds no libstdc++ headers under $own" >&2; exit 1
  fi
  if [ "$omp" != "$di" ] && ! printf '%s\n' "$files" | grep -qxF "${omp}include/omp.h"; then
    echo "error: $d holds no ${omp}include/omp.h" >&2; exit 1
  fi
  if [ "$omp" != "$di" ] && ! printf '%s\n' "$files" | grep -q "^${di}licenses/openmp/"; then
    echo "error: $d's dist-info holds no llvm-openmp licence (licenses/openmp/)" >&2; exit 1
  fi
done
echo "ok: r-zig-extras and r-zig-toolchain hold their .dist-info alone, and r-zig-compilers llvm-openmp's headers$([ "$OS" = linux ] && echo " and libstdc++'s") too"

echo "== a second venv: r-zig-toolchain from dist/wheel, no index, brings the other four"
python -m venv "$T/venv2"
pip2_() { "$T/venv2/bin/python" -m pip --disable-pip-version-check "$@"; }
# ziglang and cmake first (PyPI or PIP_FIND_LINKS: the versions the first
# venv solved); then no index at all, so no r-zig name can come from PyPI
# (PHASE4 Cc14)
pip2_ install --quiet "ziglang==$(pip_ show ziglang | sed -n 's/^Version: //p')" "cmake==$(pip_ show cmake | sed -n 's/^Version: //p')"
pip2_ install --quiet --no-index --find-links "$ROOT/dist/wheel" "r-zig-toolchain==$ver"
for n in r-zig r-zig-compilers r-zig-build-tools r-zig-extras r-zig-toolchain ziglang cmake; do
  pip2_ show "$n" > /dev/null 2>&1 || { echo "error: the second venv has no $n" >&2; exit 1; }
done
# its R's make is its own usr/bin/make, not a host make (PHASE4 Cc5)
run_with "$T/venv2/bin:/usr/bin:/bin" Rscript -e '
  mk <- Sys.which("make")
  stopifnot(nzchar(mk), identical(normalizePath(mk), normalizePath(file.path(R.home("bin"), "toolchain", "usr", "bin", "make"))))
  cat("second venv: make =", mk, "\n")
'

echo "== rpy2 from PyPI beside a fresh r-zig, venv not activated, and its API mode (b15-wheel W5, W1; wheel_checks.py)"
checks rpy2 --wheel "$wheel" --work "$T/rpy2"
checks rpy2-api --wheel "$wheel" --work "$T/rpy2"

echo "== uninstalling the four group wheels leaves r-zig whole"
pip_ uninstall --quiet -y r-zig-toolchain r-zig-extras r-zig-build-tools r-zig-compilers
# R_HOME/bin/toolchain keeps the base's files, rzig under each of its
# names, its link object and on linux the libstdc++ shims
# (verify-helpers.sh; linux's dso_fini.o, base_extra_files), and nothing
# under usr/ or libstdcxx/; pip may leave the empty directories (C32).
left="$(cd "$tc" && find . ! -type d | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
want="$(printf '%s\n' $(rzig_names) $(link_object) $(base_extra_files) | LC_ALL=C sort | tr '\n' ' ')"
[ "$left" = "$want" ] || { echo "error: R_HOME/bin/toolchain after uninstalling the groups holds '$left', not rzig's names, its link object and the base's extra files '$want'" >&2; exit 1; }
# ziglang stays (pip removes no dependency), and Renviron.site's ZIG_BIN
# finds it next door: a package that needs no make still compiles, C and
# C++ (zig's libc++, the linux default since b16 T9, B16-D54, as macOS);
# only an rzig that links linux C++ with libstdc++ (LINUX_CXX) needs
# libstdc++'s headers, which left with r-zig-compilers, and the install
# preflight then says so with the compilers group's text
# (feat-linux-libstdcxx)
PC="$T/src/rzigwheelc"
mkdir -p "$PC/R" "$PC/src"
printf 'Package: rzigwheelc\nVersion: 0.1\nTitle: r-zig Wheel C Test\nDescription: C only.\nLicense: GPL-2\nAuthors@R: person("r-zig-pixi", role = c("aut", "cre"), email = "noreply@example.com")\n' > "$PC/DESCRIPTION"
printf 'useDynLib(rzigwheelc, .registration = TRUE)\nexport(twice)\n' > "$PC/NAMESPACE"
echo 'twice <- function(x) .Call(C_twice, as.double(x))' > "$PC/R/fns.R"
printf '%s\n' '#include <R.h>' '#include <Rinternals.h>' '#include <R_ext/Rdynload.h>' \
  'static SEXP twice(SEXP x) { return ScalarReal(2 * REAL(x)[0]); }' \
  'static const R_CallMethodDef calls[] = {{"C_twice", (DL_FUNC) &twice, 1}, {NULL, NULL, 0}};' \
  'void R_init_rzigwheelc(DllInfo *dll) { R_registerRoutines(dll, NULL, calls, NULL, NULL); R_useDynamicSymbols(dll, FALSE); }' > "$PC/src/twice.c"
run_venv RZIG_TRACE=1 "$r_home/bin/R" CMD INSTALL -l "$T/lib7" "$PC" > "$T/install7c.log" 2>&1 || { cat "$T/install7c.log" >&2; exit 1; }
grep -q 'rzig build: tier 1' "$T/install7c.log" || { cat "$T/install7c.log" >&2; echo "error: with the groups uninstalled, the C package did not build through rzig build" >&2; exit 1; }
if [ "$OS" = linux ] && [ "${LINUX_CXX:-}" = libstdc++ ]; then
  if run_venv RZIG_TRACE=1 "$r_home/bin/R" CMD INSTALL -l "$T/lib7" "$P" > "$T/install7.log" 2>&1; then
    cat "$T/install7.log" >&2; echo "error: with r-zig-compilers uninstalled, the C/C++ package installed on linux (no libstdc++ headers expected)" >&2; exit 1
  fi
  grep -qF 'no libstdc++ headers for C++ on linux' "$T/install7.log" && grep -q '^Compiling needs the r-zig compilers for R ' "$T/install7.log" ||
    { cat "$T/install7.log" >&2; echo "error: the C/C++ package without r-zig-compilers did not stop with the compilers group's text (libstdc++'s headers)" >&2; exit 1; }
  cxx_note="; the C/C++ package stops: no libstdc++ headers, the compilers group text"
else
  run_venv RZIG_TRACE=1 "$r_home/bin/R" CMD INSTALL -l "$T/lib7" "$P" > "$T/install7.log" 2>&1 || { cat "$T/install7.log" >&2; exit 1; }
  grep -q 'rzig build: tier 1' "$T/install7.log" || { cat "$T/install7.log" >&2; echo "error: with the groups uninstalled, the C/C++ package did not build through rzig build" >&2; exit 1; }
  cxx_note=""
fi
run Rscript -e "
  stopifnot(file.exists(file.path(R.home('etc'), 'Makeconf')))
  library(rzigwheelc, lib.loc = '$T/lib7')
  stopifnot(twice(21) == 42)
  if ('$OS' != 'linux' || '${LINUX_CXX:-}' == 'libc++') {
    library(rzigwheeltest, lib.loc = '$T/lib7')
    stopifnot(dot(1:3, 4:6) == 32, cxx_sum(1:10) == 55)
  }
  cat('r-zig without the groups OK; ziglang still compiles$cxx_note\n')
"

echo "== and with ziglang uninstalled too: r-zig alone again (recipe/test-preflight.R)"
pip_ uninstall --quiet -y ziglang
run Rscript "$ROOT/recipe/test-preflight.R"
echo "== wheel test passed ($(for x in "${wheels[@]}"; do basename "$x"; done | tr '\n' ' '))"
