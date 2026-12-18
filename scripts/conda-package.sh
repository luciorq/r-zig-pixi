#!/usr/bin/env bash
# The conda packages (pixi run -e pkg conda-package; build.yaml's
# conda-package job runs the same task): rattler-build, then
# zigbuild/conda/build.zig's finish step on every package it wrote.
#
# One epoch for the whole run: SOURCE_DATE_EPOCH when set, else the
# checked-out commit's time (git log -1 --format=%ct), as build-r.yaml
# and package-standalone.sh take it. Two uses (register M-10):
#   - rattler-build's --exclude-newer: the solve takes no package
#     published after that time, so a release dispatched later solves as
#     its commit did;
#   - canonicalize-conda's --epoch: every time in the packages;
#   - R_ZIG_SOURCE_DATE_EPOCH in the recipe's script (a secret, as
#     ZIG_BIN): the times R writes into its library. conda-stage makes it
#     the builds' SOURCE_DATE_EPOCH; rattler-build replaces a
#     SOURCE_DATE_EPOCH of the caller's with the time it starts.
#
# The zig that builds R is upstream zig, the ziglang.org release (PyPI's
# ziglang wheel, sha256-pinned in scripts/fetch-zig.sh), as the standalone
# archives and wheels (register M-17): fetched here, outside the recipe,
# and passed to the recipe's script as ZIG_BIN (a secret: rattler-build
# keeps no caller variable but these, and records only the name).
# conda-stage (zig build conda) writes what it was into each package with zig-built
# files (info/licenses/licenses/zig/PROVENANCE.txt). The packages' tests,
# and users' package builds, compile with conda-forge's zig,
# r-zig-compilers'.
#
# rm: every build starts from an empty dist/conda, as CI's does. Two
# leftovers made a local rebuild silently test or ship old bits:
# rattler-build restores the staging output (the R build) from
# dist/conda/build_cache under a key that does not hash the recipe's
# `path:` sources (scripts/, zigbuild/, build.zig), so a rebuild after
# editing them reused the old build (2026-09-30; register ZT-165); and it
# indexes dist/conda as it starts and lists a package only under a file
# name the index lacks, so a rebuild with the same build string kept the
# old package's sha256, and a package's test (and any env made from
# dist/conda) installed the old r-zig-slim from the rattler cache
# (kappa, 2026-10-11). The cost: every build downloads R's sources.
# rattler-build's options: pixi.toml's conda-package task says why each.
# Arguments go to rattler-build (`pixi run -e pkg conda-package --
# --test skip`: untested). Not --up-to: with --error-unused-staging-files
# rattler-build stops on the staging files the outputs after it take
# (725 on linux-64), before this script's finish step.
. "$(dirname "$0")/env.sh"
cd "$ROOT" || exit 1

# recipe/emscripten-wasm32 (S11-D23) shares recipe/recipe.yaml's build
# number: one build of R makes the wasm r-zig-slim and the cross R
number="$(sed -n 's/^  number: \([0-9][0-9]*\)$/\1/p' recipe/recipe.yaml)"
wasm_number="$(sed -n 's/^  build_number: \([0-9][0-9]*\)$/\1/p' recipe/emscripten-wasm32/recipe.yaml)"
[ -n "$number" ] && [ "$number" = "$wasm_number" ] ||
  { echo "error: recipe/emscripten-wasm32/recipe.yaml's build_number ($wasm_number) is not recipe/recipe.yaml's number ($number)" >&2; exit 1; }

epoch="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2> /dev/null || true)}"
case "$epoch" in
  '' | *[!0-9]*) echo "error: no epoch: set SOURCE_DATE_EPOCH, or run in a git checkout (its commit's time)" >&2; exit 1 ;;
esac
# RFC 3339, as --exclude-newer takes it (GNU date, else BSD date)
when="$(date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -r "$epoch" +%Y-%m-%dT%H:%M:%SZ)"
echo "conda-package: epoch $epoch ($when): the solve's --exclude-newer and the packages' times"

zig_bin="$(bash scripts/fetch-zig.sh)"

# emscripten-forge's channel, last (the lowest priority, as pixi.toml's
# wasm feature): it serves only the names no other channel has, Emscripten
# (r-zig-cross-emscripten-wasm32's run dependency) and, for
# recipe/emscripten-wasm32, the emscripten-wasm32 libraries
emscripten_forge=https://prefix.dev/emscripten-forge/6x

rm -rf dist/conda dist/conda-target build/conda-test-zig-cache
SOURCE_DATE_EPOCH="$epoch" R_ZIG_SOURCE_DATE_EPOCH="$epoch" ZIG_BIN="$zig_bin" R_ZIG_TEST_ZIG_CACHE="$PIXI_PROJECT_ROOT/build/conda-test-zig-cache" \
  rattler-build build --recipe recipe/recipe.yaml --output-dir dist/conda \
  --no-build-id --error-overlapping-files --error-unused-staging-files \
  --exclude-newer "$when" \
  -c https://prefix.dev/universe -c conda-forge -c "$emscripten_forge" "$@"

# The finish step's map: rattler-build's --output-dir as it wrote it into
# about.json and the rendered recipe (the local channel and the build dir
# below it; its real path), the same name on every host. Windows: the
# map's OLD is the C:\... form, from which canonicalize-conda derives the
# C:/... and C:\\... spellings (a C:/... OLD gives no \ form, and the
# rendered recipe's host_prefix, build_prefix, work_dir and build_dir
# are written with \); the conda dir is the C:/... form.
out="$(cd dist/conda && pwd -P)"
map="$out"
if [ "$OS" = windows ]; then map="$(cygpath -w "$out")" out="$(cygpath -m "$out")"; fi
"$ZIG" build --build-file "$ROOT/zigbuild/conda/build.zig" finish \
  --cache-dir build/zig-cache/conda-finish \
  "-Dconda-dir=$out" "-Depoch=$epoch" "-Dmap=$map=/output"

# linux: the glibc floor (zigbuild/tools/rzig/floors.zig, which
# recipe.yaml's __glibc must state), over every ELF executable and shared
# library of the packages written: each package's pkg-*.tar.zst extracted
# with the env's unzip, zstd and tar, read by runtime_manifest
# --glibc-floor
if [ "$OS" = linux ]; then
  gf=build/glibc-floor
  rm -rf "$gf"
  for c in dist/conda/linux-*/*.conda; do
    d="$gf/$(basename "$c" .conda)"
    mkdir -p "$d"
    unzip -p "$c" 'pkg-*.tar.zst' | zstd -dc | tar -x -C "$d"
  done
  "$ZIG" run zigbuild/tools/runtime_manifest.zig -- --glibc-floor --recipe recipe/recipe.yaml "$gf"/*
fi

# linux-64: R for emscripten-wasm32, recipe/emscripten-wasm32 (S11-D23 a:
# r-zig-slim in that subdir), after the finish step above, so its host R,
# the linux-64 r-zig-slim this run made, is in dist/conda with the run's
# epoch as its time (--exclude-newer keeps it). Its own output dir, then
# the finish step there, then its subdir into dist/conda beside the six:
# finish never rewrites a package twice.
if [ "$PLAT" = linux-64 ]; then
  SOURCE_DATE_EPOCH="$epoch" R_ZIG_SOURCE_DATE_EPOCH="$epoch" ZIG_BIN="$zig_bin" \
    rattler-build build --recipe recipe/emscripten-wasm32/recipe.yaml --output-dir dist/conda-target \
    --target-platform emscripten-wasm32 \
    --no-build-id --error-overlapping-files \
    --exclude-newer "$when" \
    -c "$ROOT/dist/conda" -c https://prefix.dev/universe -c conda-forge -c "$emscripten_forge" "$@" || exit 1
  tout="$(cd dist/conda-target && pwd -P)"
  "$ZIG" build --build-file "$ROOT/zigbuild/conda/build.zig" finish \
    --cache-dir build/zig-cache/conda-finish \
    "-Dconda-dir=$tout" "-Depoch=$epoch" "-Dmap=$tout=/output" || exit 1
  rm -rf dist/conda/emscripten-wasm32
  mv dist/conda-target/emscripten-wasm32 dist/conda/emscripten-wasm32
fi
