#!/usr/bin/env bash
# The WebAssembly target's build and tests from a checkout (wave 19 stage
# 11; .github/devdocs/w19-wasm/PLAN.md): CI's wasm job runs these steps in
# order, in the pixi `wasm` environment (linux-64), and so does a
# developer. Each step is a pixi task of the wasm feature.
#
#   wasm-target-env   the emscripten-wasm32 libraries: the locked workspace
#                     zigbuild/emscripten/target (S11-D19)
#   wasm-r            R for emscripten-wasm32 into build/wasm/R-<ver>-zig,
#                     the compile tree's R its host (-Dhost-r), then
#                     `zig build wasm-smoke` (R.js in node)
#   wasm-cross-r      the cross R (S11-D14, S11-D21) into the compile tree,
#                     beside its R: lib/R-emscripten-wasm32, launchers
#                     bin/R-emscripten-wasm32 and bin/Rscript-emscripten-wasm32
#   wasm-test         scripts/wasm-test.sh's regress, packages and cmake
#
# The host R is the compile tree (`pixi run -e wasm build`, then
# `compile-tree`, which needs the toolchain tree): this checkout's linux-64
# R with the build-tools group, whose make the cross R's package builds
# run, as a conda environment's r-zig-build-tools serves
# r-zig-cross-emscripten-wasm32. compile-tree makes a fresh copy, so
# wasm-cross-r runs after it. Emscripten, flang for wasm32 and node are the
# wasm environment's, on PATH.
. "$(dirname "$0")/env.sh"
cd "$ROOT" || exit 1

[ "$PLAT" = linux-64 ] || { echo "error: wasm-build.sh: the WebAssembly target is built on linux-64 only (S11-D2), not $PLAT" >&2; exit 1; }
subdir=emscripten-wasm32
target_env="$ROOT/zigbuild/emscripten/target/.pixi/envs/default"
wasm_prefix="$BUILD_DIR/wasm/$TOP"
host_r="$COMPILE_TREE/lib/R"
need_host() {
  [ -x "$host_r/bin/R" ] || { echo "error: wasm-build.sh: no compile tree's R ($host_r/bin/R): pixi run -e wasm build, then pixi run -e wasm compile-tree" >&2; exit 1; }
}
need_target() {
  [ -d "$target_env/conda-meta" ] || { echo "error: wasm-build.sh: no target environment ($target_env): pixi run -e wasm wasm-target-env" >&2; exit 1; }
}

case "${1:-}" in
target-env)
  "${PIXI_EXE:-pixi}" install --manifest-path "$ROOT/zigbuild/emscripten/target/pixi.toml" --locked
  ;;
r)
  need_host; need_target
  common=("-Dtarget-platform=$subdir" "-Dhost-r=$host_r" "-Dtarget-prefix=$target_env")
  rm -rf "$wasm_prefix"
  "$ZIG" build --prefix "$wasm_prefix" "-Dprefix=$wasm_prefix" "${common[@]}" || exit 1
  "$ZIG" build --prefix "$wasm_prefix" "-Dprefix=$wasm_prefix" "${common[@]}" wasm-smoke
  ;;
cross-r)
  need_host
  # the compile tree is the cross R's environment: its prefix is the
  # compile tree's top, its host R that tree's lib/R
  "$ZIG" build cross-r --prefix "$COMPILE_TREE" "-Dprefix=$COMPILE_TREE" "-Dtarget-platform=$subdir" "-Dhost-r=$host_r"
  ;;
test)
  need_host; need_target
  [ -x "$COMPILE_TREE/lib/R-$subdir/bin/toolchain/rzig" ] || { echo "error: wasm-build.sh: no cross R in the compile tree: pixi run -e wasm wasm-cross-r" >&2; exit 1; }
  [ -f "$wasm_prefix/lib/R/bin/exec/R.js" ] || { echo "error: wasm-build.sh: no wasm R ($wasm_prefix): pixi run -e wasm wasm-r" >&2; exit 1; }
  work="$BUILD_DIR/wasm-test"
  rc=0
  bash scripts/wasm-test.sh regress "--wasm=$wasm_prefix" "--tests=$SRC_DIR/tests" "--work=$work" || rc=1
  bash scripts/wasm-test.sh packages "--wasm=$wasm_prefix" "--cross=$COMPILE_TREE" "--target-env=$target_env" "--work=$work" || rc=1
  bash scripts/wasm-test.sh cmake "--cross=$COMPILE_TREE" "--target-env=$target_env" "--work=$work" || rc=1
  exit $rc
  ;;
*)
  sed -n '2,23p' "$0" >&2; exit 2 ;;
esac
