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
# dist/conda) installed the old base package from the rattler cache
# (kappa, 2026-10-11). The cost: every build downloads R's sources.
# rattler-build's options: pixi.toml's conda-package task says why each.
# Arguments go to rattler-build (`pixi run -e pkg conda-package --
# --test skip`: untested). Not --up-to: with --error-unused-staging-files
# rattler-build stops on the staging files the outputs after it take
# (725 on linux-64), before this script's finish step.
. "$(dirname "$0")/env.sh"
cd "$ROOT" || exit 1

# recipe/emscripten-wasm32 (S11-D23) shares recipe/recipe.yaml's build
# number: one build of R makes the wasm r-zig-base and the cross R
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

zig_bin="$(bash scripts/fetch-zig.sh | tail -n 1)"

# r-zig-base's run_constraints hold r-zig-slim to this build by its number
# (recipe.yaml, RC-I27): it is build.number's, checked before the build
# and not by a test env that does not solve at its end.
number="$(sed -n 's/^  number: \([0-9][0-9]*\)[[:space:]]*$/\1/p' recipe/recipe.yaml)"
grep -q "^ *- r-zig-slim ==\${{ version }} \*_$number\$" recipe/recipe.yaml ||
  { echo "error: recipe/recipe.yaml: r-zig-base's run_constraints do not name r-zig-slim's build $number (build.number): '- r-zig-slim ==\${{ version }} *_$number'" >&2; exit 1; }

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

# Each package's pkg-*.tar.zst (its files, without info/) extracted with
# the env's unzip, zstd and tar, for the two checks below
px=build/conda-payload
rm -rf "$px"
for c in dist/conda/"$PLAT"/*.conda; do
  d="$px/$(basename "$c" .conda)"
  mkdir -p "$d"
  unzip -p "$c" 'pkg-*.tar.zst' | zstd -dc | tar -x -C "$d"
done

# The add-ons (runtime-capabilities RC-D6): the recipe's file lists
# cannot read zigbuild/addons.tsv, so the packages are held to it. Every
# file of r-zig-<addon> is that add-on's by the table's `all` rows, the
# package has one, and r-zig-base has no add-on's file; r-zig and
# r-zig-slim have no file at all.
addons() { "$ZIG" run zigbuild/tools/addons.zig -- "$@" --os "$OS" --r-arch "$ADDONS_RARCH" --conda; }
payload() { # <package name>: its extracted directory
  local d
  d="$(ls -d "$px/$1"-[0-9]*-*_* 2> /dev/null | head -n 1 || true)"
  [ -n "$d" ] || { echo "error: dist/conda/$PLAT has no $1 package" >&2; exit 1; }
  printf '%s\n' "$d"
}
# payload_files <directory>: the files a package installs for its user,
# without conda's own (info/, and the recipe's test files, which
# rattler-build packs under etc/conda/test-files)
payload_files() {
  (cd "$1" && find . \( -type f -o -type l \) ! -path './info/*' ! -path './etc/conda/test-files/*' | sed 's|^\./||' | LC_ALL=C sort)
}
bad=""
base="$(payload r-zig-base)"
for a in $ADDONS; do
  d="$(payload "r-zig-$a")"
  has="$(payload_files "$d")"
  own="$(addons list zigbuild/addons.tsv "$d" "$a" | tr -d '\r')"
  [ -n "$has" ] || bad="$bad r-zig-$a(no file)"
  [ "$has" = "$own" ] || bad="$bad r-zig-$a(files that are not $a's by zigbuild/addons.tsv: $(LC_ALL=C comm -23 <(printf '%s\n' "$has") <(printf '%s\n' "$own") | head -n 3 | tr '\n' ' '))"
  in_base="$(addons list zigbuild/addons.tsv "$base" "$a" | tr -d '\r')"
  [ -z "$in_base" ] || bad="$bad r-zig-base(has $a's: $(printf '%s\n' "$in_base" | head -n 3 | tr '\n' ' '))"
done
for m in r-zig r-zig-slim; do
  d="$(payload "$m")"
  [ -z "$(payload_files "$d")" ] || bad="$bad $m(has files; it is a package of dependencies only)"
done
[ -z "$bad" ] || { echo "error: the packages are not zigbuild/addons.tsv's split:$bad" >&2; exit 1; }
echo "conda-package: r-zig-base and the add-ons ($ADDONS) hold the files zigbuild/addons.tsv gives each"

# linux: the glibc floor (zigbuild/tools/rzig/floors.zig, which
# recipe.yaml's __glibc must state), over every ELF executable and shared
# library of the packages written, read by runtime_manifest --glibc-floor
if [ "$OS" = linux ]; then
  "$ZIG" run zigbuild/tools/runtime_manifest.zig -- --glibc-floor --recipe recipe/recipe.yaml "$px"/*
fi

# linux-64: R for emscripten-wasm32, recipe/emscripten-wasm32 (S11-D23 a:
# r-zig-base in that subdir), after the finish step above, so its host R,
# the linux-64 r-zig-base this run made, is in dist/conda with the run's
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

# linux-64: zig-macos-headers (recipe/zig-macos-headers), the open macOS
# headers and linker stubs, noarch: built once, on this leg, as the
# emscripten-wasm32 package is; its own output dir, the finish step, its
# noarch subdir into dist/conda. Its build string is the recipe's hash,
# so a release that does not change the recipe uploads nothing new
# (conda-publish's --skip-existing).
if [ "$PLAT" = linux-64 ]; then
  SOURCE_DATE_EPOCH="$epoch" \
    rattler-build build --recipe recipe/zig-macos-headers/recipe.yaml --output-dir dist/conda-noarch \
    --no-build-id --error-overlapping-files \
    --exclude-newer "$when" \
    -c https://prefix.dev/universe -c conda-forge "$@" || exit 1
  nout="$(cd dist/conda-noarch && pwd -P)"
  "$ZIG" build --build-file "$ROOT/zigbuild/conda/build.zig" finish \
    --cache-dir build/zig-cache/conda-finish \
    "-Dconda-dir=$nout" "-Depoch=$epoch" "-Dmap=$nout=/output" || exit 1
  rm -rf dist/conda/noarch
  mv dist/conda-noarch/noarch dist/conda/noarch
fi
