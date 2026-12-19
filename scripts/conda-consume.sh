#!/usr/bin/env bash
# The conda packages as a user consumes them: a fresh pixi workspace from
# this checkout's dist/conda (then universe and conda-forge, as stress.R
# --conda orders them), one environment per group, and the recipe's tests
# run through pixi's activation by bare Rscript (win-64:
# Library/bin/Rscript.bat, which rattler-build's test phase cannot run).
# CI runs it on every conda-package leg before the publish; each host runs
# it after conda-package (feat-standalone-toolchain phase 4; PHASE4 Cg8).
# One manifest, one environment per package: the base alone, r-zig-base
# (test-base.R: what capabilities() says with no add-on; on Windows
# also test-win.R, as the recipe's own test of it), base +
# compilers, base + build tools, base + extras (cmake,
# feat-extras-group), r-zig-toolchain, the metapackage of the groups
# (test-toolchain.R through activation, as a user's `pixi add
# r-zig-toolchain` gets it; PHASE7 open point P a), base + R's
# recommended packages (feat-recommended-packages), and the add-ons
# (runtime-capabilities RC-D6): base + graphics, base + translations,
# base + tcltk (b13-recipe; win-arm64 too since build 15, b15-recipe
# T1), r-zig (the base and all three) and r-zig-slim (the old name:
# base + graphics). Then one environment gets the add-ons one at a
# time (`pixi add`), and capabilities() follows each.
# linux-64 (wave 19 stage 11): base + the cross R for emscripten-wasm32
# (r-zig-cross-emscripten-wasm32: test-cross.R, its recipe test, through
# activation; emscripten-forge's channel last, for Emscripten), and the
# emscripten-wasm32 r-zig-base in a workspace of that platform, run
# under the cross environment's node.
# Build 15's r-zig-native-tools (empty, ND-D2) is gone in build 16.
# Removing a group is the package manager's, and the files that move
# between packages are the upgrade test's.
. "$(dirname "$0")/env.sh"
ch="$ROOT/dist/conda"; rec="$ROOT/recipe"; cache="$ROOT/build/conda-test-zig-cache"
[ -d "$ch/$PLAT" ] || { echo "error: no $ch/$PLAT: run 'pixi run -e pkg conda-package' first" >&2; exit 1; }
# env.sh's PATH has the pkg env and /usr/bin only: pixi by the path pixi
# run gives its tasks
pixi="${PIXI_EXE:-pixi}"
# pixi.exe reads these as Windows paths (env.sh's ZIG_BIN does the same),
# and bash runs pixi.exe by its MSYS path
if command -v cygpath > /dev/null 2>&1; then
  ch="$(cygpath -m "$ch")"; rec="$(cygpath -m "$rec")"; cache="$(cygpath -m "$cache")"
  pixi="$(cygpath -u "$pixi")"
fi
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
# this checkout's pixi workspace must not leak in (as stress.R --conda)
unset PIXI_PROJECT_MANIFEST PIXI_PROJECT_ROOT PIXI_PROJECT_NAME PIXI_PROJECT_VERSION \
  PIXI_ENVIRONMENT_NAME PIXI_ENVIRONMENT_PLATFORMS PIXI_IN_SHELL PIXI_PROMPT R_ZIG_EXTRA_ENV
# emscripten-forge's channel last, on linux-64 alone (the cross R's
# Emscripten)
ef=https://prefix.dev/emscripten-forge/6x
extra_ch=""; [ "$PLAT" = linux-64 ] && extra_ch=", \"$ef\""
cat > "$T/pixi.toml" << EOF
[workspace]
name = "r-zig-consume"
channels = ["$ch", "https://prefix.dev/universe", "conda-forge"$extra_ch]
platforms = ["$PLAT"]

[dependencies]
r-zig-base = "*"

[feature.compilers.dependencies]
r-zig-compilers = "*"

[feature.build-tools.dependencies]
r-zig-build-tools = "*"

[feature.extras.dependencies]
r-zig-extras = "*"

[feature.toolchain.dependencies]
r-zig-toolchain = "*"

[feature.recommended.dependencies]
r-zig-recommended = "*"

[feature.tcltk.dependencies]
r-zig-tcltk = "*"

[feature.graphics.dependencies]
r-zig-graphics = "*"

[feature.translations.dependencies]
r-zig-translations = "*"

[feature.openblas.dependencies]
r-zig-openblas = "*"

[feature.all.dependencies]
r-zig = "*"

[feature.slim.dependencies]
r-zig-slim = "*"

[environments]
compilers = ["compilers"]
build-tools = ["build-tools"]
extras = ["extras"]
toolchain = ["toolchain"]
recommended = ["recommended"]
tcltk = ["tcltk"]
graphics = ["graphics"]
translations = ["translations"]
openblas = ["openblas"]
all = ["all"]
slim = ["slim"]
EOF
tests="default:test-base.R default:test-preflight.R graphics:test-graphics.R translations:test-translations.R tcltk:test-tcltk.R openblas:test-openblas.R all:test-all.R all:test-graphics.R all:test-translations.R all:test-tcltk.R slim:test-graphics.R compilers:test-compilers.R build-tools:test-build-tools.R extras:test-extras.R toolchain:test-toolchain.R recommended:test-recommended.R"
if [ "$PLAT" = linux-64 ]; then
  [ -d "$ch/emscripten-wasm32" ] || { echo "error: no $ch/emscripten-wasm32: conda-package builds recipe/emscripten-wasm32 on linux-64" >&2; exit 1; }
  cat >> "$T/pixi.toml" << EOF

[feature.cross.dependencies]
r-zig-cross-emscripten-wasm32 = "*"
nodejs = "26.*"

[environments.cross]
features = ["cross"]
EOF
  tests="$tests cross:test-cross.R"
fi
if [ "$OS" = windows ]; then
  # r-zig-base's Windows recipe test runs test-win.R too
  tests="default:test-win.R $tests"
fi
# the zig cache conda-package's recipe tests filled (pixi.toml)
export R_ZIG_TEST_ZIG_CACHE="$cache"
for t in $tests; do
  echo "== ${t%%:*}: ${t#*:}"
  "$pixi" run --manifest-path "$T/pixi.toml" -e "${t%%:*}" Rscript "$rec/${t#*:}"
done
# The add-ons arrive in an env that has only the base, one `pixi add` at
# a time, and capabilities() follows the files (patch 0028): the base
# alone says FALSE for cairo and tcltk, each add-on turns its own TRUE
# and no other's. A new manifest, so that the envs above stay as tested.
A="$T/addons"; mkdir -p "$A"
cat > "$A/pixi.toml" << EOF
[workspace]
name = "r-zig-addons"
channels = ["$ch", "https://prefix.dev/universe", "conda-forge"]
platforms = ["$PLAT"]

[dependencies]
r-zig-base = "*"
EOF
# caps <cairo> <tcltk> <translations>: TRUE or FALSE each. The R code is
# a file: win-64's Rscript is a .bat, which takes no argument of several
# lines.
cat > "$A/caps.R" << 'EOF'
want <- as.logical(commandArgs(trailingOnly = TRUE))
got <- c(cairo = capabilities("cairo")[[1L]], tcltk = capabilities("tcltk")[[1L]], translations = nzchar(system.file(package = "translations")))
stopifnot(length(want) == 3L, !anyNA(want))
if (!identical(unname(got), want))
  stop("have ", paste(names(got), got, collapse = ", "), "; expected ", paste(names(got), want, collapse = ", "))
cat("capabilities:", paste(names(got), got, collapse = ", "), "\n")
EOF
caps() { "$pixi" run --manifest-path "$A/pixi.toml" Rscript "$A/caps.R" "$@"; }
echo "== add-ons, one at a time: the base alone"
caps FALSE FALSE FALSE
echo "== + r-zig-graphics"
"$pixi" add -q --manifest-path "$A/pixi.toml" r-zig-graphics
caps TRUE FALSE FALSE
"$pixi" run --manifest-path "$A/pixi.toml" Rscript "$rec/test-graphics.R"
echo "== + r-zig-translations"
"$pixi" add -q --manifest-path "$A/pixi.toml" r-zig-translations
caps TRUE FALSE TRUE
echo "== + r-zig-tcltk"
"$pixi" add -q --manifest-path "$A/pixi.toml" r-zig-tcltk
caps TRUE TRUE TRUE
echo "== - r-zig-graphics"
"$pixi" remove -q --manifest-path "$A/pixi.toml" r-zig-graphics
caps FALSE TRUE TRUE
# The OpenBLAS add-on the same way (RC-D12): R's BLAS is the reference
# BLAS without it, zig-openblas' library with it and no variable, and the
# reference BLAS again when it is removed. R_ZIG_BLAS is taken out of
# the environment: this script may run in an env that sets it.
cat > "$A/blas.R" << 'EOF'
want <- commandArgs(trailingOnly = TRUE)
got <- extSoftVersion()[["BLAS"]]
x <- crossprod(matrix(as.numeric(1:6), 2))
stopifnot(length(want) == 1L, identical(sum(x), 225))
if (grepl("libopenblas_zig", got, fixed = TRUE) != identical(want, "openblas"))
  stop("the BLAS is ", got, "; expected ", if (identical(want, "openblas")) "the add-on's libopenblas_zig" else "R's reference BLAS")
cat("BLAS:", got, "\n")
EOF
blas() { env -u R_ZIG_BLAS "$pixi" run --manifest-path "$A/pixi.toml" Rscript "$A/blas.R" "$@"; }
echo "== the BLAS without r-zig-openblas"
blas ref
echo "== + r-zig-openblas"
"$pixi" add -q --manifest-path "$A/pixi.toml" r-zig-openblas
blas openblas
echo "== - r-zig-openblas"
"$pixi" remove -q --manifest-path "$A/pixi.toml" r-zig-openblas
blas ref

# unix (wave 17, D4): r-zig-base's info/licenses has the records of the
# zig-* archives linked into R's binaries (recipe.yaml's license_file
# licenses/zig-libs/**): SOURCES with linked: lines whose archives the
# default env's zig-* packages list in conda-meta with that sha256, and
# each such package's licence texts beside it
if [ "$OS" != windows ]; then
  envd="$T/.pixi/envs/default"
  m="$(ls "$envd"/conda-meta/r-zig-base-[0-9]*.json)"
  pkgd="$(sed -n 's/.*"extracted_package_dir": *"\([^"]*\)".*/\1/p' "$m")"
  src="$(find "$pkgd/info/licenses" -path '*zig-libs/SOURCES' | head -n 1)"
  [ -n "$src" ] || { echo "error: r-zig-base's info/licenses has no zig-libs/SOURCES ($pkgd)" >&2; exit 1; }
  bad=""; n=0
  while read -r a to sha pkg; do
    n=$((n + 1))
    mm="$(ls "$envd/conda-meta/$pkg"-[0-9]*.json 2> /dev/null | head -n 1 || true)"
    if [ -z "$mm" ] || ! grep -qF "\"$a\"" "$mm"; then bad="$bad $pkg:$a(not in the env's $pkg)"; continue; fi
    [ "$(sha256sum "$envd/$a" | cut -d' ' -f1)" = "$sha" ] || bad="$bad $pkg:$a(sha256)"
    [ -n "$(find "$(dirname "$src")/$pkg" -type f 2> /dev/null | head -n 1)" ] || bad="$bad $pkg(no licence text)"
  done < <(awk '/^package: / {p = $2} /^linked: / {print $2, $4, $5, p}' "$src")
  [ "$n" -gt 0 ] || bad="$bad (no linked: line)"
  [ -z "$bad" ] || { echo "error: r-zig-base's zig-libs records:$bad" >&2; exit 1; }
  echo "== r-zig-base's info/licenses: $n linked: lines in ${src#$pkgd/}, each archive the env's package's (sha256), each package's texts there"
fi

# linux-64: the emscripten-wasm32 r-zig-base as a user of that platform
# installs it (a workspace of emscripten-wasm32 alone, the local channel
# first, emscripten-forge's for its emscripten-abi), then R.js under the
# cross environment's node: its platform and a computation
if [ "$PLAT" = linux-64 ]; then
  W="$T/wasm"; mkdir -p "$W"
  cat > "$W/pixi.toml" << EOF
[workspace]
name = "r-zig-consume-wasm"
channels = ["$ch", "$ef", "conda-forge"]
platforms = ["emscripten-wasm32"]

[dependencies]
r-zig-base = "*"
EOF
  "$pixi" install --manifest-path "$W/pixi.toml" || exit 1
  wr="$W/.pixi/envs/default/lib/R"
  rec_wasm=("$W/.pixi/envs/default/conda-meta"/r-zig-base-[0-9]*.json)
  [ -f "${rec_wasm[0]}" ] || { echo "error: the emscripten-wasm32 environment has no r-zig-base" >&2; exit 1; }
  echo "== emscripten-wasm32: $(basename "${rec_wasm[0]}" .json)"
  # R_HOME after activation (env), which may set the env's own
  out="$("$pixi" run --manifest-path "$T/pixi.toml" -e cross env R_HOME="$wr" TZ=UTC node --stack-size=8000 "$wr/bin/exec/R.js" --vanilla --no-echo -e 'cat(R.version$platform, sum(1:10), "\n")')" ||
    { echo "error: the emscripten-wasm32 r-zig-base did not run under node: $out" >&2; exit 1; }
  [ "$out" = "wasm32-unknown-emscripten 55 " ] || { echo "error: the emscripten-wasm32 r-zig-base said '$out', not 'wasm32-unknown-emscripten 55 '" >&2; exit 1; }
  echo "== emscripten-wasm32: R.js under node says: $out"
fi
