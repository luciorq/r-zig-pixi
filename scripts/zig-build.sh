#!/usr/bin/env bash
# Milestone 5 entry point: build R entirely with zig build (no autoconf, no
# make). Wraps `zig build` so the zig cache lands in the workspace and R
# installs into env.sh's prefix, dist/<flavor>/R-<ver>-zig
# (feat-standalone-toolchain B36).
. "$(dirname "$0")/env.sh"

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
"$ZIG" build fetch -Dfetch-only || exit 1
if [ "${1:-}" = fetch ]; then exit 0; fi

# libc++ is linked statically wherever zig links it (decided 2026-09-30):
# macOS, Windows, and zig's own builds. linux packages' C++ is gcc's
# libstdc++ instead (rzig's libstdcxx.zig; feat-linux-libstdcxx), and
# libR needs that runtime (build.zig's linkCxxRuntime). Also with
# conda-forge's zig, which links a shared one when it finds one beside
# its lib dir: build.zig gives R's links a mirror of that lib dir
# (staticLibcxxLibDir), rzig does the same for packages, one
# implementation for both (zigbuild/tools/rzig/libcxx_mirror.zig; F4).

# The installed tree runs on its own, and is the tree that ships (F1.3,
# F1.7): the env's shared libraries it needs go into it, <prefix>/lib on
# unix (R's rpaths are relative, build.zig relRPaths), R_HOME/bin/x64 on
# Windows (vendor-libs.sh). After the build, for what it built; and
# before it on a tree an earlier build left, because the build runs R
# from the tree (the bootstrap, check) and a copy in the tree comes
# before the env's library (Windows: bin/x64 before PATH; macOS: the
# rpath before the fallback path): after a `pixi update` it would be the
# env's old one. A no-op for the conda build, whose prefix is the env.
R_INSTALL_PREFIX="$PREFIX" bash "$(dirname "$0")/vendor-libs.sh"
# -Dprefix repeats --prefix: zig 0.17's configure step never sees
# --prefix, and the build reads the tree and names R_HOME at configure.
"$ZIG" build --prefix "$PREFIX" "-Dprefix=$PREFIX" -Dvariant="$VARIANT" -Dblas="$BLAS" "$@"
R_INSTALL_PREFIX="$PREFIX" bash "$(dirname "$0")/vendor-libs.sh"

# The tree's records (feat-standalone-toolchain B33 a, PHASE8): which
# conda package each file it has from the env comes from, and that
# package's licences, in <prefix>/share/licenses (Windows:
# <prefix>/Library/share/licenses). The toolchain build's conda-meta
# reader and SOURCES writer write them (zigbuild/toolchain/build.zig,
# installBase), after vendor-libs.sh, on the tree as it ships. Nothing
# for the conda build, whose packages keep their own.
"$ZIG" build --build-file "$ROOT/zigbuild/toolchain/build.zig" --prefix "$PREFIX" "-Dprefix=$PREFIX" -Dbase
