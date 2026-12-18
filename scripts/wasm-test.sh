#!/bin/bash
# The wasm target's tests (wave 19 stage 11, .github/devdocs/w19-wasm/PLAN.md;
# S11-D7): CI's wasm job runs them after `zig build wasm-smoke`, and so do
# the checks on omega. Plain arguments, no pixi needed; node is PATH's.
#
#   scripts/wasm-test.sh regress  --wasm=<wasm R prefix> --tests=<R source>/tests --work=<dir>
#   scripts/wasm-test.sh packages --wasm=<wasm R prefix> --cross=<prefix> --target-env=<env> --work=<dir>
#   scripts/wasm-test.sh cmake    --cross=<prefix> --target-env=<env> --work=<dir>
#
# regress: R's regression tests (tests/*.R) under the wasm R in node, each
#   in its own directory with the tests' data files linked, as feat-wasm's
#   W-F19 ran them. scripts/wasm-regress.tsv lists the tests that must fail
#   (or are skipped), with their cause; every other test must exit 0. A
#   listed test that passes fails the run too: the list is kept exact.
# packages: the 22 packages of the feat-wasm lane (W-F15), in dependency
#   order, from the CRAN of the package tests (scripts/env.sh's R_ZIG_CRAN,
#   or R_ZIG_CRAN when set), built for wasm by the cross R's
#   `rzig cross-install` (S11-D22) with --cross's native R (lib/R) and cross R
#   (lib/R-emscripten-wasm32), R_ZIG_EXTRA_ENV naming --target-env, the
#   emscripten-wasm32 libraries (S11-D19). Then scripts/wasm-packages.R
#   runs under the native R on the native library and under the wasm R on
#   the target library: the two outputs must be the same, line for line,
#   and have no ERROR.
# cmake: a CMake project as a package's configure or makefile runs one,
#   `R CMD cmake` under the cross R (bin/R-emscripten-wasm32), so etc/Renviron
#   gives it CMAKE_TOOLCHAIN_FILE (the cross R's etc/r-zig.cmake) and make:
#   a static library of C and C++ that finds zlib. It must find the target
#   env's zlib (--target-env, not --cross's), say EMSCRIPTEN, and build
#   WebAssembly objects. cmake 4.2 or later on PATH.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
what="${1:-}"; shift || true
wasm='' tests='' work='' cross='' target_env=''
for a in "$@"; do
  case "$a" in
    --wasm=*) wasm="${a#--wasm=}" ;;
    --tests=*) tests="${a#--tests=}" ;;
    --work=*) work="${a#--work=}" ;;
    --cross=*) cross="${a#--cross=}" ;;
    --target-env=*) target_env="${a#--target-env=}" ;;
    *) echo "error: wasm-test.sh: unknown argument $a" >&2; exit 2 ;;
  esac
done
need() { for v in "$@"; do [ -n "${!v}" ] || { echo "error: wasm-test.sh $what needs --${v//_/-}" >&2; exit 2; }; done; }
node_bin="$(command -v node)" || { echo "error: wasm-test.sh: no node on PATH" >&2; exit 2; }
# the wasm R in node: V8's baseline compiler only, a fifth of the start-up
# (feat-wasm W-F14)
wasm_r() { R_HOME="$wasm/lib/R" "$node_bin" --liftoff-only --stack-size=8000 "$wasm/lib/R/bin/exec/R.js" "$@"; }
export TZ=UTC LANGUAGE=en LC_ALL=C.UTF-8

case "$what" in
regress)
  need wasm tests work
  out="$work/regress"; rm -rf "$out"; mkdir -p "$out"
  expect="$here/wasm-regress.tsv"
  skip() { awk -F'\t' -v t="$1" '!/^#/ && $1 == t && $2 == "skip" { f = 1 } END { exit !f }' "$expect"; }
  for f in "$tests"/*.R; do t="$(basename "$f" .R)"; skip "$t" || echo "$t"; done > "$out/list.txt"
  one() {
    t="$1"; d="$out/$t"; mkdir -p "$d"; cd "$d" || return 1
    for f in "$tests"/*; do case "$f" in *.R) ;; *) ln -sf "$f" . ;; esac; done
    cp "$tests/$t.R" .
    s=$(date +%s)
    R_HOME="$wasm/lib/R" R_DEFAULT_PACKAGES='' SRCDIR="$tests" R_TESTS='' timeout 1800 \
      "$node_bin" --liftoff-only --stack-size=8000 "$wasm/lib/R/bin/exec/R.js" --vanilla --no-readline -f "$t.R" > "$t.Rout" 2>&1
    printf '%s\t%s\t%s\n' "$t" "$?" "$(( $(date +%s) - s ))"
  }
  export -f one; export out tests wasm node_bin
  xargs -P "$(nproc)" -I{} bash -c 'one {}' < "$out/list.txt" | sort > "$out/results.tsv"
  # the table: every test, its exit, what was expected, the verdict
  awk -F'\t' 'NR == FNR { if ($0 !~ /^#/ && $2 == "fail") { want[$1] = 1; cause[$1] = $3 } next }
    { t = $1; rc = $2; v = (rc == 0) ? (t in want ? "UNEXPECTED-PASS" : "ok") : (t in want ? "expected-fail" : "FAIL")
      n[v]++; printf "%-16s %-4s %-16s %s\n", t, rc, v, (t in want ? cause[t] : "") }
    END { printf "\nok %d, expected-fail %d, FAIL %d, UNEXPECTED-PASS %d\n", n["ok"], n["expected-fail"], n["FAIL"], n["UNEXPECTED-PASS"]
      exit (n["FAIL"] + n["UNEXPECTED-PASS"] > 0) }' "$expect" "$out/results.tsv" | tee "$out/summary.txt"
  rc=${PIPESTATUS[0]}
  # every listed test must have run (a test R dropped stays listed by mistake)
  for t in $(awk -F'\t' '!/^#/ && $2 == "fail" { print $1 }' "$expect"); do
    grep -q "^$t	" "$out/results.tsv" || { echo "FAIL: $t is listed in wasm-regress.tsv but R has no tests/$t.R"; rc=1; }
  done
  exit "$rc"
  ;;
packages)
  need wasm cross target_env work
  cran="${R_ZIG_CRAN:-$(sed -n 's/^export R_ZIG_CRAN="\${R_ZIG_CRAN:-\(.*\)}"$/\1/p' "$here/env.sh")}"
  [ -n "$cran" ] || { echo "error: wasm-test.sh: no R_ZIG_CRAN in scripts/env.sh" >&2; exit 2; }
  # dependencies first (each package's Imports and LinkingTo are before it)
  pkgs="R6 magrittr glue cli rlang jsonlite digest fansi utf8 data.table Rcpp stringi mvtnorm quadprog pkgconfig lattice lifecycle Matrix zoo vctrs pillar tibble"
  src="$work/src"; lib="$work/lib"; mkdir -p "$src"
  rm -rf "$lib" "$lib.native"
  native_rscript="$cross/bin/Rscript"
  rzig="$cross/lib/R-emscripten-wasm32/bin/toolchain/rzig"
  for f in "$native_rscript" "$rzig"; do [ -x "$f" ] || { echo "error: wasm-test.sh: no $f" >&2; exit 2; }; done
  # the sources: the snapshot's current version of each
  "$native_rscript" --vanilla -e "a <- commandArgs(TRUE); p <- strsplit(a[3], ' ')[[1]]; d <- download.packages(p, a[2], repos = a[1], type = 'source', quiet = TRUE); stopifnot(setequal(d[, 1], p)); writeLines(paste(d[, 1], basename(d[, 2])), file.path(a[2], 'order.txt'))" "$cran" "$src" "$pkgs" || exit 1
  tarballs=(); for p in $pkgs; do tarballs+=("$src/$(awk -v p="$p" '$1 == p { print $2 }' "$src/order.txt")"); done
  R_ZIG_EXTRA_ENV="$target_env" "$rzig" cross-install --library="$lib" "${tarballs[@]}" > "$work/cross-install.log" 2>&1
  rc=$?; grep -a '^\* rzig cross-install' "$work/cross-install.log"
  [ $rc = 0 ] || { echo "FAIL: rzig cross-install exited $rc (its log: $work/cross-install.log)"; tail -30 "$work/cross-install.log"; exit 1; }
  "$native_rscript" --vanilla "$here/wasm-packages.R" "$lib.native" > "$work/native.txt" 2>&1
  (cd "$work" && wasm_r --vanilla --no-echo -f "$here/wasm-packages.R" --args "$lib") > "$work/wasm.txt" 2>&1
  paste -d '\n' "$work/native.txt" "$work/wasm.txt" | awk 'NR % 2 { n = $0; next } { split(n, a, "\t"); printf "%-11s %s %s\n", a[1], (n == $0 ? "same:" : "DIFFERS:\n  native:"), (n == $0 ? substr(n, length(a[1]) + 2) : substr(n, length(a[1]) + 2) "\n  wasm:   " $0) }'
  rc=0
  cmp -s "$work/native.txt" "$work/wasm.txt" || { echo "FAIL: the wasm answers differ from the native ones"; diff "$work/native.txt" "$work/wasm.txt"; rc=1; }
  [ "$(wc -l < "$work/native.txt")" = 22 ] || { echo "FAIL: $(wc -l < "$work/native.txt") answers, not 22"; rc=1; }
  ! grep -q '	ERROR' "$work/native.txt" "$work/wasm.txt" || { echo "FAIL: an answer is an error"; rc=1; }
  exit $rc
  ;;
cmake)
  need cross target_env work
  command -v cmake > /dev/null || { echo "error: wasm-test.sh cmake: no cmake on PATH" >&2; exit 2; }
  d="$work/cmake"; rm -rf "$d"; mkdir -p "$d/proj"
  cat > "$d/proj/CMakeLists.txt" << 'EOF'
cmake_minimum_required(VERSION 3.16)
project(rzcm C CXX)
find_package(ZLIB REQUIRED)
message(STATUS "rzcm: EMSCRIPTEN=${EMSCRIPTEN} UNIX=${UNIX} CMAKE_SIZEOF_VOID_P=${CMAKE_SIZEOF_VOID_P} ZLIB_LIBRARIES=${ZLIB_LIBRARIES}")
add_library(rzcm STATIC a.c b.cpp)
target_link_libraries(rzcm PRIVATE ZLIB::ZLIB)
EOF
  printf '#include <zlib.h>\nconst char *rzcm_v(void) { return zlibVersion(); }\n' > "$d/proj/a.c"
  printf '#include <string>\nextern "C" int rzcm_n(void) { return (int)std::string("abc").size(); }\n' > "$d/proj/b.cpp"
  xr="$cross/bin/R-emscripten-wasm32"
  (cd "$d" && R_ZIG_EXTRA_ENV="$target_env" "$xr" CMD cmake -S proj -B b -G "Unix Makefiles" && R_ZIG_EXTRA_ENV="$target_env" "$xr" CMD cmake --build b) > "$d/log" 2>&1
  rc=$?; grep -a 'rzcm:' "$d/log"
  [ $rc = 0 ] || { echo "FAIL: cmake exited $rc (its log: $d/log)"; tail -30 "$d/log"; exit 1; }
  rc=0
  grep -aqF -- "-- rzcm: EMSCRIPTEN=1 UNIX=1 CMAKE_SIZEOF_VOID_P=4 ZLIB_LIBRARIES=$target_env/lib/libz.a" "$d/log" || { echo "FAIL: not the target's platform or zlib"; rc=1; }
  mkdir -p "$d/x"; (cd "$d/x" && "$cross/lib/R-emscripten-wasm32/bin/toolchain/zig-ar" x ../b/librzcm.a) || rc=1
  n=0; for o in "$d"/x/*.o; do [ "$(head -c 4 "$o" | od -An -tx1 | tr -d ' ')" = 0061736d ] || { echo "FAIL: $o is not WebAssembly"; rc=1; }; n=$((n + 1)); done
  [ $n = 2 ] || { echo "FAIL: librzcm.a has $n objects, not 2"; rc=1; }
  [ $rc = 0 ] && echo "cmake: the cross R's CMake toolchain builds WebAssembly against the target env's zlib"
  exit $rc
  ;;
*)
  sed -n '2,9p' "$0" >&2; exit 2 ;;
esac
