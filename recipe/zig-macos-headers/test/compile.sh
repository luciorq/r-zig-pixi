#!/usr/bin/env bash
# The installed package with zig: compile.sh [DIR]   (default: $PREFIX/share/zig-macos)
# Works in the current directory; ZIG names another zig than PATH's.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
d=${1:-${PREFIX:-$CONDA_PREFIX}/share/zig-macos}
zig=${ZIG:-zig}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export ZIG_GLOBAL_CACHE_DIR=$work/cache ZIG_LOCAL_CACHE_DIR=$work/cache
bad() { echo "error: $*" >&2; exit 1; }

# every header that is its origin's file unchanged has its sha256 (two that
# one file system took for the same would not), and no file is missing
# (from standard input: for a path with a backslash sha256sum writes another line)
sum() { if command -v sha256sum > /dev/null; then sha256sum < "$1"; else shasum -a 256 < "$1"; fi | cut -d" " -f1; }
n=0
while IFS=$'\t' read -r file origin tag sha licence note; do
  [ "$file" = file ] && continue
  [ -f "$d/include/$file" ] || bad "no $d/include/$file"
  [ "$note" != - ] || [ "$(sum "$d/include/$file")" = "$sha" ] || bad "$file is not its origin's"
  n=$((n + 1))
done < "$d/SOURCES.tsv"
[ "$n" = "$(find "$d/include" -type f | wc -l | tr -d ' ')" ] || bad "SOURCES.tsv has $n rows, include/ another number of files"

for arch in aarch64 x86_64; do
  # a Mac's SDK, where there is one, is not looked for with this target
  flags=(-target "$arch-macos.13.0" -Wall -Werror -Wno-deprecated-declarations)
  last=("-F$d/Frameworks" "-L$d/lib" -idirafter "$d/include")
  "$zig" cc "${flags[@]}" -o "$work/$arch" "$here/program.c" -framework CoreServices -framework IOKit -framework Security -lresolv -lsasl2 "${last[@]}"
  "$zig" c++ "${flags[@]}" -x c++ -c -o "$work/$arch.o" "$here/program.c" "${last[@]:2}"
  "$zig" cc "${flags[@]}" -fobjc-arc -o "$work/$arch-apps" "$here/apps.m" -framework AppKit -lobjc "${last[@]}"
  for p in "$work/$arch" "$work/$arch-apps"; do
    [ "$(od -An -tx1 -N4 "$p" | tr -d ' \n')" = cffaedfe ] || bad "$p is no Mach-O file"
  done
  echo "compiled and linked for $arch"
done
if [ "$(uname -s)" = Darwin ]; then
  arch=$(uname -m); [ "$arch" = arm64 ] && arch=aarch64
  got=$("$work/$arch")
  [ "$got" = "9 1 1 1 0" ] || bad "the program says '$got'"
  "$work/$arch-apps" || bad "AppKit does not answer"
  echo "both run on this Mac ($arch)"
fi
