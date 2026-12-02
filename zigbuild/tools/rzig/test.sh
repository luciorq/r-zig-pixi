#!/usr/bin/env bash
# rzig's tests (feat-no-host-paths F3): its unit tests on this machine
# (and those of zigbuild/tools/fetch.zig, `zig build fetch`'s tool, with
# rsource.zig's and the patch.zig it applies R's series with, and of
# bootgate.zig with its file ops, fsops.zig, and of vendor.zig), then,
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
(cd "$here/.." && "$ZIG" test --dep patch -Mroot=fetch.zig -Mpatch=../busybox/patch.zig)
# bootgate's, with the file ops of R's bootstrap and check (fsops.zig),
# and vendor's (the env's libraries copied into the tree)
(cd "$here/.." && "$ZIG" test bootgate.zig)
(cd "$here/.." && "$ZIG" test vendor.zig)
if [ "$OS" = linux ]; then
  ZIG="$ZIG" bash "$here/check-test.sh"
  ZIG="$ZIG" bash "$here/link-objects-test.sh"
  if [ $# -ge 1 ]; then
    ZIG="$ZIG" bash "$here/smoke-test.sh" "$1"
  fi
fi
