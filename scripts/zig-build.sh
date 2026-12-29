#!/usr/bin/env bash
# Milestone 5 entry point: build R entirely with zig build (no autoconf, no
# make). Wraps `zig build` so the zig cache lands in the workspace and R
# installs into env.sh's prefix, dist/<flavor>/R-<ver>-zig
# (feat-standalone-toolchain B36).
. "$(dirname "$0")/env.sh"
# conda-forge's macOS zig links a shared libc++ when ZIG_LIBCXX=shared,
# which its activation sets under CONDA_BUILD; R's links take zig's
# static one (build.zig stops while it is set; register M-16 c)
unset ZIG_LIBCXX

# (macOS fd ulimit for zig's linker opening ~300 libR objects at once is
# already raised unconditionally by env.sh, sourced above.)

# The zig that builds R: env.sh's $ZIG, ZIG_BIN or else the env's
# (conda-forge's or upstream, feat-no-host-paths F4), with the caches
# env.sh keeps for it. Printed, with its version and lib dir, as build.zig
# prints the Fortran compiler, so a build log always says which it was.
"$ZIG" version > /dev/null 2>&1 ||
  { echo "error: cannot run zig '$ZIG' (ZIG_BIN=${ZIG_BIN:-}, else zig on PATH)" >&2; exit 1; }
zig_lib="$("$ZIG" env | sed -n 's/^ *\.lib_dir = "\(.*\)",$/\1/p' | sed 's/\\\\/\\/g')"
echo "r-zig: zig = $ZIG ($("$ZIG" version); lib dir $zig_lib)"

# R's source (backlog M-20; b15-rzig RV5): `zig build fetch` makes
# build/R-<version> R's source with the patch series zigbuild/patches/
# R-<version>/ applied (zigbuild/tools/fetch.zig): CRAN's tarball, then
# its CDN, sha256 against scripts/checksums/, extracted when the tree is
# missing or carries another series, and the series applied in Zig to a
# pristine tree, in order, with no fuzz. The patches, one file per concern,
# each saying what it changes and why, change code the build compiles
# (libR, the internet module, base/tools/utils' .rdb files) and the bin/R
# and R CMD templates. -Dfetch-only: only the fetch step, so this costs no
# configure of the whole build. `zig-build.sh fetch` (pixi's fetch task)
# does only this. build.zig builds nothing from a tree whose stamp does
# not name the series (rsource.zig).
# `--fork=<dir>` or `--fork <dir>` among this script's arguments (a local
# zig-toolchain-core checkout in place of build.zig.zon's release): every
# zig build this script runs gets it, in the `=` form, the fetch step
# included (build.zig.zon names core eagerly, so even -Dfetch-only
# resolves it), and the toolchain builds below, whose manifest names core
# as well; the main build gets "$@" as it is
fork=()
prev=
for a in "$@"; do
  if [ "$prev" = --fork ]; then fork+=("--fork=$a"); prev=; continue; fi
  case "$a" in
    --fork=*) fork+=("$a") ;;
    --fork) prev=--fork ;;
  esac
done
[ "$prev" = --fork ] && { echo "error: --fork needs a directory" >&2; exit 1; }
"$ZIG" build fetch -Dfetch-only ${fork[@]+"${fork[@]}"} || exit 1
if [ "${1:-}" = fetch ]; then exit 0; fi

# libc++ is linked statically wherever zig links it (decided 2026-09-30):
# macOS, Windows, and zig's own builds. linux packages' C++ is gcc's
# libstdc++ instead (rzig's libstdcxx.zig; feat-linux-libstdcxx), and
# libR needs that runtime (build.zig's linkCxxRuntime). conda-forge's
# zig links a shared one only when ZIG_LIBCXX=shared reaches it: rzig
# removes that variable for every zig it runs (libcxx_guard.zig, M-16),
# and this script for R's own build (above; build.zig checks).

# The installed tree runs on its own, and is the tree that ships (F1.3,
# F1.7): the env's shared libraries it needs go into it, <prefix>/lib on
# unix (R's rpaths are relative, build.zig relRPaths), R_HOME/bin$RARCH on
# Windows. zig build does that itself (build.zig vendorSteps,
# zigbuild/tools/vendor.zig; b15-rzig RV7): what an earlier build copied
# comes out before the bootstrap runs R from the tree, what the tree needs
# now goes in after it. A no-op for the conda build, whose prefix is the
# env.
# -Dprefix repeats --prefix: zig 0.17's configure step never sees
# --prefix, and the build reads the tree and names R_HOME at configure.
"$ZIG" build --prefix "$PREFIX" "-Dprefix=$PREFIX" "$@"

# The tree's records (feat-standalone-toolchain B33 a, PHASE8): which
# conda package each file it has from the env comes from, and that
# package's licences, in <prefix>/share/licenses (Windows:
# <prefix>/Library/share/licenses), and r-zig's and zig's texts, what
# built the binaries (b15 W11): this zig's, so it runs with $ZIG too. The
# toolchain build's conda-meta reader and SOURCES writer write them
# (zigbuild/toolchain/build.zig, installBase), after the build's vendor
# step, on the tree as it ships. Nothing for the conda build, whose
# packages keep their own.
# the toolchain build gets the fork arguments collected before the fetch
# step (`fork`)
"$ZIG" build --build-file "$ROOT/zigbuild/toolchain/build.zig" --prefix "$PREFIX" "-Dprefix=$PREFIX" -Dbase ${fork[@]+"${fork[@]}"} || exit 1

# The conda build (conda-stage, zigbuild/conda/stage.zig, sets
# R_ZIG_LINKED_RECORDS_DIR; Windows
# too since wave 18, for winCairo.dll's archives):
# the records of the zig-libs archives R's binaries link (build.zig's
# share/licenses/zig-libs.linked, which this removes from the env): SOURCES'
# linked: lines and each package's licence texts, into that directory of
# the work dir, which recipe.yaml's license_file puts in r-zig-slim's
# info/licenses (wave 17, D4). The standalone tree has them in
# share/licenses already (the call above).
if [ -n "${R_ZIG_LINKED_RECORDS_DIR:-}" ]; then
  "$ZIG" build --build-file "$ROOT/zigbuild/toolchain/build.zig" --prefix "$R_ZIG_LINKED_RECORDS_DIR" "-Dprefix=$PREFIX" -Dbase -Dlinked-records ${fork[@]+"${fork[@]}"}
fi
