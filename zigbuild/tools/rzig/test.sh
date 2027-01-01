#!/usr/bin/env bash
# rzig's tests (feat-no-host-paths F3): its unit tests on this machine
# (and those of zigbuild/tools/fetch.zig, `zig build fetch`'s tool, with
# rsource.zig's and the patch.zig it applies R's series with, of
# zigbuild/patcher/gnu.zig and the patch applet's fixtures, and of
# bootgate.zig with its file ops, fsops.zig, of vendor.zig, and of
# runtime_manifest.zig and census.zig, and zigbuild/config/contract.zig:
# every config directory against its contract, and platforms.zig: the
# platform lists against one table, and environ.zig: R_ZIG_* names
# against the environment table, and zig_libs_tables.zig: the tables
# of libraries on demand against pixi.lock), then,
# on linux, check-test.sh: its check mode, `rzig build` and
# `rzig build --shlib` end to end, the real binary in a fake installed
# tree. Needs no R build: `pixi run rzig-test`. The repo's build.zig runs
# the same unit tests as `zig build rzig-test`.
#
# With an installed tree's prefix, `pixi run rzig-test dist/r/R-4.6.2-zig`,
# also smoke-test.sh against it, on linux: real compiles through rzig,
# then R packages (C, C++, OpenMP, Fortran with flang) installed through
# that tree's R CMD INSTALL, which builds them with rzig build, and loaded
# (tests-T12: its part 2 ran in no task). CI runs rzig-test before it
# builds R, so it passes none there.
#
# Also on linux, with or without a prefix: link-objects-test.sh, Windows
# links of Control Flow Guard code with rzig's link objects, cross-built
# for x86_64 and aarch64 (feat-winarm-gaps).
. "$(dirname "$0")/../../../scripts/env.sh"
here=$(cd "$(dirname "$0")" && pwd)

# zig as zig-build.sh runs it: env.sh's $ZIG (ZIG_BIN, else the env's)
echo "rzig-test: zig = $ZIG ($("$ZIG" version))"
"$ZIG" build --build-file "$here/build.zig" test --summary all
(cd "$here/.." && "$ZIG" test --dep patch -Mroot=fetch.zig -Mpatch=../patcher/patch.zig)
# the patcher's own: patch.zig (strict, R's series) and gnu.zig (GNU
# patch's rules, the patch applet's)
(cd "$here/../../patcher" && "$ZIG" test patch.zig && "$ZIG" test gnu.zig)
# the patch applet against its fixtures (testdata/patch-fixtures.txt,
# GNU patch 2.8's results; patch_fixtures.zig): rzig built here and run
# as `patch`, on linux and macOS, where R CMD has it (wave 18 G7); then
# the same rzig as `curl` (ND-D10)
if [ "$OS" != windows ]; then
  pw=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rzig-patch.XXXXXX")" && pwd -P)
  "$ZIG" build --build-file "$here/build.zig" --cache-dir "${ZIG_LOCAL_CACHE_DIR:-$pw/zig-cache}" --prefix "$pw/rzig"
  cp "$pw/rzig/bin/rzig" "$pw/patch"
  mkdir "$pw/work"
  "$ZIG" run --cache-dir "${ZIG_LOCAL_CACHE_DIR:-$pw/zig-cache}" "$here/testdata/patch_fixtures.zig" -- "$pw/patch" "$here/testdata/patch-fixtures.txt" "$pw/work"
  # rzig as curl (curl_applet.zig, no-downloads ND-D10) in a fake R_HOME:
  # during an install (R_PACKAGE_NAME) a listed prefix is refused with
  # download.file()'s message and status 1, by R_HOME's list or, without
  # R_HOME, by the list of the R it is in; R_ZIG_ALLOW_DOWNLOADS lets it
  # through, and every other call runs the next curl on PATH (a stand-in
  # here) with the same arguments, never another rcmd/ directory's
  rh="$pw/R"
  mkdir -p "$rh/bin/toolchain/rcmd" "$rh/etc" "$pw/other/lib/R/bin/toolchain/rcmd" "$pw/host"
  cp "$pw/rzig/bin/rzig" "$rh/bin/toolchain/rcmd/curl"
  printf '# comment\nhttps://autobrew.github.io/\n' > "$rh/etc/r-zig-downloads.txt"
  printf '#!/bin/sh\necho "wrong curl $*"\n' > "$pw/other/lib/R/bin/toolchain/rcmd/curl"
  printf '#!/bin/sh\necho "host curl $*"\n' > "$pw/host/curl"
  chmod +x "$pw/other/lib/R/bin/toolchain/rcmd/curl" "$pw/host/curl"
  cpath="$rh/bin/toolchain/rcmd:$pw/other/lib/R/bin/toolchain/rcmd/:$pw/host"
  u=https://autobrew.github.io/scripts/jq
  msg="r-zig: package 'jqr' wants a prebuilt library ($u); r-zig gives packages zig-* libraries and downloads no prebuilt ones (R_ZIG_ALLOW_DOWNLOADS=1 allows it)"
  for home in "$rh" ""; do
    st=0
    out=$(env -u R_ZIG_ALLOW_DOWNLOADS -u R_HOME PATH="$cpath" ${home:+R_HOME=$home} R_PACKAGE_NAME=jqr curl -sfL "$u" 2>&1) || st=$?
    [ "$st" = 1 ] && [ "$out" = "$msg" ] ||
      { echo "rzig-test: rzig as curl (R_HOME '$home') did not refuse $u (status $st): $out" >&2; exit 1; }
  done
  curl_through() { # want, then env assignments and curl's arguments
    local want="$1" out; shift
    out=$(env -u R_ZIG_ALLOW_DOWNLOADS -u R_PACKAGE_NAME PATH="$cpath" R_HOME="$rh" "$@" 2>&1)
    [ "$out" = "$want" ] || { echo "rzig-test: rzig as curl ($*) gave '$out', not '$want'" >&2; exit 1; }
  }
  curl_through "host curl -sfL $u" R_PACKAGE_NAME=jqr R_ZIG_ALLOW_DOWNLOADS=1 curl -sfL "$u"
  curl_through "host curl -sfL $u" curl -sfL "$u"
  curl_through "host curl -sfL https://cloud.r-project.org/" R_PACKAGE_NAME=jqr curl -sfL https://cloud.r-project.org/
  curl_through "host curl --version" R_PACKAGE_NAME=jqr curl --version
  # no other curl on PATH: the shell's status for a missing command
  st=0
  out=$(env PATH="$rh/bin/toolchain/rcmd" curl --version 2>&1) || st=$?
  [ "$st" = 127 ] && case "$out" in *"r-zig's curl"*) true ;; *) false ;; esac ||
    { echo "rzig-test: rzig as curl with no other curl gave status $st: $out" >&2; exit 1; }
  echo "rzig-test: rzig as curl: refuses during an install, passes the rest on: ok"
  rm -rf "$pw"
fi
# bootgate's, with the file ops of R's bootstrap and check (fsops.zig),
# and vendor's (the env's libraries copied into the tree)
(cd "$here/.." && "$ZIG" test bootgate.zig)
# the table of packages that download prebuilt libraries (downloads.zig):
# the Windows Makevars.site blocks, r-zig-packages.tsv, r-zig-downloads.txt
(cd "$here/.." && "$ZIG" test downloads.zig)
# zig-toolchain-core's release (register S-2): the four manifests that
# name it (the root, zigbuild/toolchain, zigbuild/tools/rzig and
# zigbuild/conda) give the same url and hash; zig checks the package
# against the hash when it fetches it. `zig build --fetch` puts it in
# the root's zig-pkg/ (or ZIG_LOCAL_PKG_DIR's), where the module tests
# below find its root.zig.
root="$here/../../.."
core_entry() { sed -n '/\.zig_toolchain_core = \.{/,/}/{s/^ *//;/^\.\(url\|hash\) = /p}' "$1"; }
want=$(core_entry "$root/build.zig.zon")
[ -n "$want" ] || { echo "rzig-test: build.zig.zon names no zig_toolchain_core url and hash" >&2; exit 1; }
for m in zigbuild/toolchain/build.zig.zon zigbuild/tools/rzig/build.zig.zon zigbuild/conda/build.zig.zon; do
  if [ "$(core_entry "$root/$m")" != "$want" ]; then
    echo "rzig-test: $m names another zig_toolchain_core than build.zig.zon" >&2
    exit 1
  fi
done
core_hash=$(printf '%s\n' "$want" | sed -n 's/^\.hash = "\(.*\)",$/\1/p')
# and the recipe's source of it, the same tarball in zig-pkg/<hash>
core_url=$(printf '%s\n' "$want" | sed -n 's/^\.url = "\(.*\)",$/\1/p')
for r in recipe/recipe.yaml recipe/emscripten-wasm32/recipe.yaml; do
  recipe=$(tr -d '\r' < "$root/$r")
  if ! grep -qxF "  - url: $core_url" <<< "$recipe" || ! grep -qxF "    target_directory: zig-pkg/$core_hash" <<< "$recipe" || ! grep -qE '^ *content: zig build conda .*--system zig-pkg( |$)' <<< "$recipe"; then
    echo "rzig-test: $r's zig-toolchain-core source is not build.zig.zon's url in zig-pkg/$core_hash, or its script lacks --system zig-pkg" >&2
    exit 1
  fi
done
(cd "$root" && "$ZIG" build --fetch) || { echo "rzig-test: zig build --fetch failed" >&2; exit 1; }
core_dir="${ZIG_LOCAL_PKG_DIR:-$root/zig-pkg}/$core_hash"
[ -f "$core_dir/src/root.zig" ] || { echo "rzig-test: no $core_dir/src/root.zig after zig build --fetch" >&2; exit 1; }
echo "rzig-test: zig-toolchain-core $core_hash"
(cd "$here/.." && "$ZIG" test vendor.zig)
# the tree's binary reader (runtime_manifest: verify-tree's closure
# check and the glibc floor) and the host census (w18 G1, G3); its glibc
# reader against ELF files zig builds here: a
# library and an executable for x86_64-linux-gnu.2.17, a library calling
# statx for .2.28, one for aarch64-linux-gnu.2.17, and an object it does
# not count
gw=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rzig-glibc.XXXXXX")" && pwd -P)
mkdir "$gw/src" "$gw/elf"
cat > "$gw/src/c217.c" << 'C'
#include <string.h>
#include <time.h>
int f(char *d, const char *s, unsigned long n) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  memcpy(d, s, n);
  return (int)t.tv_sec;
}
#ifdef MAIN
int main(int argc, char **argv) { return f(argv[0], argv[0], 0) + argc; }
#endif
C
cat > "$gw/src/c228.c" << 'C'
#define _GNU_SOURCE
#include <fcntl.h>
#include <sys/stat.h>
int g(void) {
  struct statx b;
  return statx(AT_FDCWD, ".", 0, STATX_ALL, &b);
}
C
"$ZIG" cc -target x86_64-linux-gnu.2.17 -O2 -fPIC -shared -o "$gw/elf/x86_64-2.17.so" "$gw/src/c217.c"
"$ZIG" cc -target x86_64-linux-gnu.2.17 -O2 -DMAIN -o "$gw/elf/x86_64-2.17.exe" "$gw/src/c217.c"
"$ZIG" cc -target x86_64-linux-gnu.2.28 -O2 -fPIC -shared -o "$gw/elf/x86_64-2.28.so" "$gw/src/c228.c"
"$ZIG" cc -target aarch64-linux-gnu.2.17 -O2 -fPIC -shared -o "$gw/elf/aarch64-2.17.so" "$gw/src/c217.c"
"$ZIG" cc -target x86_64-linux-gnu.2.17 -O2 -c -o "$gw/elf/x86_64.o" "$gw/src/c217.c"
# Windows: zig reads the variable, which MSYS does not convert
ge="$gw/elf"
if command -v cygpath > /dev/null 2>&1; then ge="$(cygpath -m "$ge")"; fi
(cd "$here/.." && RUNTIME_MANIFEST_GLIBC_FIXTURES="$ge" "$ZIG" test runtime_manifest.zig)
rm -rf "$gw"
(cd "$here/.." && "$ZIG" test census.zig)
# every vendored config directory against the contract a config directory
# meets, with build.zig's feature table and R version
# (zigbuild/config/contract.zig). These three read the target table
# (zigbuild/tools/rzig/targets.zig), which imports zig-toolchain-core
# as the module zig_toolchain_core (wave 19 S11-D20; in build.zig's
# build script build.zig.zon gives it, in rzig its build.zig): here the
# fetched release's root.zig, which exports the same `targets`
core="-Mzig_toolchain_core=$core_dir/src/root.zig"
(cd "$here/../../.." && "$ZIG" test --dep build -Mroot=zigbuild/config/contract.zig --dep zig_toolchain_core -Mbuild=build.zig "$core")
# every place that writes the platform list out against the platform
# table, with its recorded exceptions (zigbuild/tools/platforms.zig)
(cd "$here/../../.." && "$ZIG" test --dep zig_toolchain_core -Mroot=zigbuild/tools/platforms.zig "$core")
# the release's add-on archives (scripts/release-assets.py ADDONS) against
# the add-on table (zigbuild/tools/addon_places.zig)
(cd "$here/../../.." && "$ZIG" test zigbuild/tools/addon_places.zig)
# every R_ZIG_* name against the environment table's register, the
# emitted environment files and the README's list of variables
# (zigbuild/tools/environ.zig)
(cd "$here/../../.." && "$ZIG" test --dep zig_toolchain_core -Mroot=zigbuild/tools/environ.zig "$core")
# the tables of libraries on demand (G36, libs.zig): zigbuild/libs'
# manifests against pixi.lock's zig-* records, the needs maps against
# the manifests (zigbuild/tools/zig_libs_tables.zig; offline)
(cd "$here/../../.." && "$ZIG" test zigbuild/tools/zig_libs_tables.zig)
if [ "$OS" = linux ]; then
  ZIG="$ZIG" bash "$here/check-test.sh"
  ZIG="$ZIG" bash "$here/link-objects-test.sh"
  if [ $# -ge 1 ]; then
    ZIG="$ZIG" bash "$here/smoke-test.sh" "$1"
  fi
fi
