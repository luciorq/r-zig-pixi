#!/usr/bin/env bash
# The wasm R's browser page in a real browser (R8 of wave 19 stage 11;
# S11-D7: checked on omega, not in CI): `zig build wasm-page` wrote
# <prefix>/web; this serves it on 127.0.0.1 and opens it in a headless
# Firefox through Selenium (scripts/wasm-page.py), all from conda-forge
# by `pixi exec`, nothing installed. Each R snippet of the code file (lines
# of `---` between them) runs in a fresh page load; every page must end
# with rc=0 and the expected lines must be in the output.
#
#   scripts/wasm-page.sh <web dir> [<code file>]
#
# Without a code file: the platform, a computation, the BLAS dispatcher
# (solve), lm(), and what the page cannot do (system(), url()). With a
# page built with -Dpage-library=<rzig cross-install's library of the 22
# packages>: scripts/wasm-page-packages.txt, all 22 must load.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
web="${1:?usage: wasm-page.sh <web dir> [<code file>]}"
codes="${2:-}"
for f in index.html R.js R.wasm R.data; do [ -f "$web/$f" ] || { echo "error: wasm-page.sh: no $web/$f: zig build wasm-page" >&2; exit 2; }; done
pixi="${PIXI_EXE:-pixi}"
command -v "$pixi" > /dev/null || pixi="$HOME/.pixi/bin/pixi"
work="$(mktemp -d)"
server_pid=""
cleanup() { [ -n "$server_pid" ] && kill "$server_pid" 2> /dev/null; rm -rf "$work"; }
trap cleanup EXIT
if [ -z "$codes" ]; then
  codes="$work/codes.txt"
  cat > "$codes" << 'R'
cat("PLATFORM", R.version$platform, sum(1:10), "\n"); m <- matrix(c(2, 1, 1, 3), 2); print(round(solve(m) %*% m, 10)); cat("LM", round(summary(lm(dist ~ speed, cars))$r.squared, 7), "\n")
---
cat("SYSTEM", tryCatch(system("ls", intern = TRUE), error = function(e) "refused"), "\n"); cat("URL", tryCatch({ readLines(url("https://cloud.r-project.org/")); "read" }, error = function(e) "refused", warning = function(w) "refused"), "\n")
R
  expect=("PLATFORM wasm32-unknown-emscripten 55" "LM 0.6510794" "SYSTEM refused" "URL refused")
elif [ "$(basename "$codes")" = wasm-page-packages.txt ]; then
  # the 22 packages load, and three of them compute as natively
  expect=("STRINGI STRASSE" "MATRIX 1 2 3" "DIGEST fb1a678ef965ad4a66c712d2161f20319091cb4e7611e1925df671018c833f72")
  n_pkgs=22
else
  expect=()
fi
port=$((20000 + RANDOM % 20000))
(cd "$web" && exec python3 -m http.server "$port" --bind 127.0.0.1 > "$work/http.log" 2>&1) &
server_pid=$!
sleep 2
# Firefox's content sandbox needs user namespaces a container may lack
MOZ_DISABLE_CONTENT_SANDBOX=1 timeout 1800 "$pixi" exec -c conda-forge -s "python=3.13" -s firefox -s geckodriver -s selenium \
  -s gtk3 -s alsa-lib -s libxkbcommon -s xorg-libxt -- \
  bash -c 'LD_LIBRARY_PATH="$CONDA_PREFIX/lib" exec python -I -u "$0" "$1" "$2"' "$here/wasm-page.py" "http://127.0.0.1:$port/index.html" "$codes" 2>&1 |
  grep -Ev '^\[[0-9]{4,}\]' | tee "$work/out.txt"
rc=0
read -r _ n_ok n_run < <(grep '^RESULT ' "$work/out.txt") || { echo "FAIL: the browser run ended without a result"; exit 1; }
[ "$n_ok" = "$n_run" ] || { echo "FAIL: $n_ok of $n_run pages ended with rc=0"; rc=1; }
if [ -n "${n_pkgs:-}" ]; then
  n="$(grep -c '^PKG [^ ]* ok' "$work/out.txt")"
  [ "$n" = "$n_pkgs" ] || { echo "FAIL: $n of $n_pkgs packages loaded"; rc=1; }
fi
for e in "${expect[@]}"; do grep -qF -- "$e" "$work/out.txt" || { echo "FAIL: no '$e' in the pages"; rc=1; }; done
[ $rc = 0 ] && echo "wasm-page: $n_ok of $n_run pages ran in $(grep '^UA ' "$work/out.txt" | sed 's/.*\(Firefox\/[0-9.]*\).*/\1/')"
exit $rc
