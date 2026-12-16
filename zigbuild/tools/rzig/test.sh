#!/usr/bin/env bash
# rzig's tests (feat-no-host-paths F3): its unit tests on this machine
# (and those of zigbuild/tools/fetch.zig, `zig build fetch`'s tool, with
# rsource.zig's and the patch.zig it applies R's series with, of
# zigbuild/patcher/gnu.zig and the patch applet's fixtures, and of
# bootgate.zig with its file ops, fsops.zig, of vendor.zig, and of
# runtime_manifest.zig and census.zig, and zigbuild/config/contract.zig:
# every config directory against its contract, and platforms.zig: the
# platform lists against one table), then,
# on linux, check-test.sh: its check mode, `rzig build` and
# `rzig build --shlib` end to end, the real binary in a fake installed
# tree. Needs no R build: `pixi run rzig-test`. The repo's build.zig runs
# the same unit tests as `zig build rzig-test`.
#
# With an installed tree's prefix, `pixi run rzig-test dist/slim/R-4.6.2-zig`,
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
# as `patch`, on linux and macOS, where R CMD has it (wave 18 G7)
if [ "$OS" != windows ]; then
  pw=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rzig-patch.XXXXXX")" && pwd -P)
  "$ZIG" build --build-file "$here/build.zig" --cache-dir "${ZIG_LOCAL_CACHE_DIR:-$pw/zig-cache}" --prefix "$pw/rzig"
  cp "$pw/rzig/bin/rzig" "$pw/patch"
  mkdir "$pw/work"
  "$ZIG" run --cache-dir "${ZIG_LOCAL_CACHE_DIR:-$pw/zig-cache}" "$here/testdata/patch_fixtures.zig" -- "$pw/patch" "$here/testdata/patch-fixtures.txt" "$pw/work"
  rm -rf "$pw"
fi
# bootgate's, with the file ops of R's bootstrap and check (fsops.zig),
# and vendor's (the env's libraries copied into the tree)
(cd "$here/.." && "$ZIG" test bootgate.zig)
# the vendored zig-toolchain-core is its release unchanged (register
# S-2): its tree hash against the one recorded beside it
vendor="$here/../../vendor"
want=$(sed -n 's/^tree-hash: //p' "$vendor/zig-toolchain-core.txt")
got=$("$ZIG" run "$vendor/zig-toolchain-core/tools/tree-hash.zig" -- "$vendor/zig-toolchain-core")
if [ "$got" != "$want" ]; then
  echo "rzig-test: zigbuild/vendor/zig-toolchain-core differs from its release: tree hash $got, recorded $want" >&2
  exit 1
fi
echo "rzig-test: zig-toolchain-core $(sed -n 's/^tag: //p' "$vendor/zig-toolchain-core.txt") tree hash ok"
(cd "$here/.." && "$ZIG" test vendor.zig)
# the tree's binary reader (runtime_manifest, verify-tree's closure
# check) and the host census (w18 G1, G3)
(cd "$here/.." && "$ZIG" test runtime_manifest.zig)
(cd "$here/.." && "$ZIG" test census.zig)
# every vendored config directory against the contract a config directory
# meets, with build.zig's variant table and R version
# (zigbuild/config/contract.zig)
(cd "$here/../../.." && "$ZIG" test --dep build -Mroot=zigbuild/config/contract.zig -Mbuild=build.zig)
# every place that writes the platform list out against the platform
# table, with its recorded exceptions (zigbuild/tools/platforms.zig)
(cd "$here/../../.." && "$ZIG" test zigbuild/tools/platforms.zig)
if [ "$OS" = linux ]; then
  ZIG="$ZIG" bash "$here/check-test.sh"
  ZIG="$ZIG" bash "$here/link-objects-test.sh"
  if [ $# -ge 1 ]; then
    ZIG="$ZIG" bash "$here/smoke-test.sh" "$1"
  fi
fi
