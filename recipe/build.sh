#!/usr/bin/env bash
# rattler-build entry point: drive the exact same scripts the pixi tasks
# use, pointed at rattler's work dir and host prefix.
set -euxo pipefail

export PIXI_PROJECT_ROOT="$PWD"
# set by the recipe (a staging output has no PKG_VERSION)
export R_VERSION="${R_VERSION:-${PKG_VERSION:?}}"
# internal tzcode needs zoneinfo; host tzdata provides it. TZ pinned for
# reproducible doc builds regardless of the build machine's zone.
export TZDIR="$PREFIX/share/zoneinfo"
export TZ=UTC
export R_INSTALL_PREFIX="$PREFIX"
# scripts resolve headers/libs and the Fortran runtime via CONDA_PREFIX;
# in a rattler build those live in the host prefix
export CONDA_PREFIX="$PREFIX"

mkdir -p build
mv R-src "build/R-$R_VERSION"
# rattler-build extracted a pristine source: mark it as such (empty patch
# stamp, as `zig build fetch` does after extracting), so zig-build.sh's
# `zig build fetch` applies zigbuild/patches/ to it instead of extracting
# it again from a tarball it doesn't have (zigbuild/tools/rsource.zig).
: > "build/R-$R_VERSION/.r-zig-patches"
chmod +x scripts/*.sh

# zig build alone (no autoconf, no make) — the default path since
# Milestone 5's F1-F6 (see .github/devdocs/feat-zig-build/). $R_INSTALL_
# PREFIX is already rattler's own $PREFIX (set above), so env.sh's PREFIX
# is that, not a dev tree's dist/<flavor>/R-<ver>-zig. zig build installs
# the final tree: relative rpaths, relocatable launchers, rzig as the
# compilers in lib/R/bin/toolchain (feat-no-host-paths PLAN.md, F1 and
# F3); nothing rewrites it after. What a standalone tree takes from the env
# (build.zig's installEnvRuntime: the CA bundle, fontconfig's
# configuration, Tcl/Tk; vendorSteps: the shared libraries) is left
# out here, since the prefix is the env: its own packages provide all of
# it. On Windows, etc/Renviron.site points tcltk at the tk package's DLLs
# instead (MY_TCLTK, installEnvRuntime).
# On Windows, winCairo.dll links cairo, which R's build compiles from the
# recipe's cairo source (-Dcairo; zigbuild/cairo.zig).
cairo=()
if [ -d cairo-src ]; then
  cairo=("-Dcairo=$(cygpath -m "$PWD/cairo-src")")
fi
# Tcl/Tk on top of slim (-Dtcltk: HAVE_TCLTK, the tcltk package's DLL and
# its R code, from the full config's Tcl/Tk keys) for the add-on
# r-zig-tcltk, against the host's tk 8.6, on every subdir (win-arm64 since
# build 15, b15-recipe T1)
# unix: the zig-libs archives' records for r-zig-slim's info/licenses
# (zig-build.sh; recipe.yaml's license_file licenses/zig-libs/**): SOURCES
# with a linked: line per archive and binary, and each package's texts
# (wave 17, D4)
export R_ZIG_LINKED_RECORDS_DIR="$PWD/licenses/zig-libs"
bash scripts/zig-build.sh "${cairo[@]}" -Dtcltk=true
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) ;;
  *)
    grep -q '^linked: ' licenses/zig-libs/SOURCES 2> /dev/null ||
      { echo "build.sh: licenses/zig-libs/SOURCES has no linked: line (zig-build.sh, -Dlinked-records)" >&2; exit 1; }
    for p in $(sed -n 's/^package: //p' licenses/zig-libs/SOURCES); do
      [ -n "$(find "licenses/zig-libs/$p" -type f 2> /dev/null | head -n 1)" ] ||
        { echo "build.sh: licenses/zig-libs/$p/ has no licence text" >&2; exit 1; }
    done
    [ ! -e "$PREFIX/share/licenses/zig-libs.linked" ] ||
      { echo "build.sh: R's build's list share/licenses/zig-libs.linked is still in the env (it must not ship)" >&2; exit 1; }
    ;;
esac
# The toolchain build (zigbuild/toolchain/build.zig), into the env itself,
# as the dev tree's groups are installed into dist/toolchain/R-<ver>-zig.
# Here too conda's own packages provide the groups' files where they are
# looked for (llvm-openmp's omp.h), so it installs only what it builds:
# usr/bin's make and zip, from the recipe's make and zip sources (-Dmake,
# -Dzip; zigbuild/make/build.zig, zigbuild/toolchain/zip.zig), and on
# Windows its busybox-w32 and pkgconf.exe/pkg-config.exe, from the busybox
# and pkgconf sources (-Dbusybox, -Dpkgconf; zigbuild/toolchain/busybox.zig,
# pkgconf.zig). r-zig-build-tools owns usr/ (b15 decision ND-D1 a), and
# r-zig-slim owns rzig, the rest of R_HOME/bin/toolchain (B28), the
# binutils' names included (feat-win-zig-binutils).
srcs=()
if [ -d pkgconf-src ]; then
  srcs+=("-Dpkgconf=$(cygpath -m "$PWD/pkgconf-src")")
fi
if [ -d make-src ]; then
  case "${target_platform:?}" in
    win-*) srcs+=("-Dmake=$(cygpath -m "$PWD/make-src")") ;;
    *) srcs+=("-Dmake=$PWD/make-src") ;;
  esac
fi
if [ -d busybox-src ]; then
  srcs+=("-Dbusybox=$(cygpath -m "$PWD/busybox-src")")
fi
if [ -d zip-src ]; then
  case "$target_platform" in
    win-*) srcs+=("-Dzip=$(cygpath -m "$PWD/zip-src")") ;;
    *) srcs+=("-Dzip=$PWD/zip-src") ;;
  esac
fi
R_TOOLCHAIN_PREFIX="$PREFIX" bash scripts/zig-toolchain.sh "${srcs[@]}"
# R's recommended packages (feat-recommended-packages PLAN.md), into the
# env with the env's R: r-zig-recommended's files (the recipe's globs;
# r-zig-slim leaves them out). Last: they need R and, for Matrix's
# makefile rules, make, which the build env has.
R_RECOMMENDED_PREFIX="$PREFIX" bash scripts/zig-recommended.sh
# Licence texts for the packages' info/licenses (recipe/recipe.yaml's
# license_file globs, which read the work dir, not $PREFIX). zig's: the
# build env's zig package's own info/licenses (zig's MIT text for
# compiler_rt, and the libc start files and libunwind zig links), from the
# package cache its conda-meta record names. The recommended packages':
# the LICENCE files R CMD INSTALL put in their directories (Matrix's).
# r-zig's own MIT LICENSE comes in as a recipe source.
bp="$BUILD_PREFIX" hp="$PREFIX"
if command -v cygpath >/dev/null; then bp="$(cygpath -u "$bp")" hp="$(cygpath -u "$hp")"; fi
zig_pkg="$(sed -n 's/.*"extracted_package_dir": *"\([^"]*\)".*/\1/p' "$bp"/conda-meta/zig-[0-9]*.json | sed 's|\\\\|/|g')"
[ -d "$zig_pkg/info/licenses" ] || { echo "build.sh: no zig licences in the package cache ('$zig_pkg')" >&2; exit 1; }
mkdir -p licenses/zig licenses/recommended
cp -R "$zig_pkg/info/licenses/." licenses/zig/
# The zig that built R (register M-17), beside zig's licences in the info/
# of each package with zig-built files: upstream zig with the wheel's url
# and sha256 from fetch-zig.sh's marker (scripts/conda-package.sh passes
# ZIG_BIN), else the build env's conda-forge zig. No path or time: the
# same text on every host. The zig-toolchain-core release that rzig
# vendors goes with it (its compile rules are in every package link).
zig="${ZIG_BIN:-$(command -v zig)}"
zig_sha="$(sha256sum "$zig" | cut -d' ' -f1)"
marker="$(dirname "$(dirname "$zig")")/.complete"
{
  echo "zig-version: $("$zig" version)"
  echo "zig-binary-sha256: ${zig_sha#\\}"
  if [ -n "${ZIG_BIN:-}" ] && [ -s "$marker" ]; then
    echo "zig-from: upstream (ziglang.org release, PyPI ziglang wheel)"
    sed 's/^/zig-/' "$marker"
  elif [ -n "${ZIG_BIN:-}" ]; then
    echo "zig-from: ZIG_BIN, with no fetch-zig.sh marker beside it"
  else
    echo "zig-from: conda-forge $(basename "$zig_pkg")"
  fi
  sed -n 's/^\(tag\|tree-hash\): /zig-toolchain-core-\1: /p' zigbuild/vendor/zig-toolchain-core.txt
} > licenses/zig/PROVENANCE.txt
cat licenses/zig/PROVENANCE.txt
for f in "$hp"/lib/R/library/*/LICEN[CS]E* "$hp"/Library/lib/R/library/*/LICEN[CS]E*; do
  [ -f "$f" ] || continue
  pkg="$(basename "$(dirname "$f")")"
  mkdir -p "licenses/recommended/$pkg"
  cp "$f" "licenses/recommended/$pkg/"
done
