#!/usr/bin/env bash
# Remove build outputs: R's objects, R's source, the R tree, the
# compile tree (compile-tree.sh; PHASE3 C36) and the recommended packages
# (zig-recommended.sh), which were built against that R tree. Keeps the
# downloaded tarball, zig's cache and the toolchain tree; use
# 'rm -rf build dist' for a full scrub.
. "$(dirname "$0")/env.sh"

rm -rf "$OBJ_DIR" "$SRC_DIR" "$PREFIX" "$COMPILE_TREE" "$RECOMMENDED_PREFIX"
echo "Removed $OBJ_DIR, $SRC_DIR, $PREFIX, $COMPILE_TREE, $RECOMMENDED_PREFIX"

# The same outputs under the names they had until build 19, one set per
# variant (slim, full, minimal), which a checkout built before it still
# holds.
old=()
for v in slim full minimal; do
  for d in "$BUILD_DIR/obj-$R_VERSION-$v" "$ROOT/dist/$v/$TOP" "$BUILD_DIR/compile-tree/$v/$TOP" "$ROOT/dist/recommended/$v/$TOP"; do
    if [ -e "$d" ]; then old+=("$d"); fi
  done
done
if [ "${#old[@]}" -gt 0 ]; then
  rm -rf "${old[@]}"
  echo "Removed the variants' outputs of before build 19: ${old[*]}"
fi
