#!/bin/bash
# stock.sh R TARBALL [DIR]: three of R's own records, shown with any R and one
# pure-R source package (REPRODUCIBLE_BUILDS.md, R1 to R3). No compiler is
# needed. R: the R program; TARBALL: for example R6_2.6.1.tar.gz; DIR: an
# empty work directory (default: a new temporary one).
set -u
R=$1; T=$(readlink -f "$2"); O=${3:-$(mktemp -d)}; P=$(basename "$T" | sed 's/_.*//')
mkdir -p "$O" && cd "$O" || exit 1
"$R" --version | head -1; basename "$T"
one() { # one NAME SRCDIR LIBDIR [options]: unpack, install from the directory, with a fixed Built stamp
  n=$1; s=$2; l=$3; shift 3; rm -rf "$s" "$l"; mkdir -p "$s" "$l"; tar -xzf "$T" -C "$s"
  TZ=UTC R_LIBS_USER=NULL "$R" CMD INSTALL --library="$l" "--built-timestamp=2026-01-01 00:00:00 UTC" "$@" "$s/$P" > "$O/$n.log" 2>&1 < /dev/null || echo "FAILED $n"
  (cd "$l/$P" && find . -type f | sort | xargs sha256sum) > "$O/$n.sums"; }
cmp2() { echo "-- files that differ: $(diff "$O/$1.sums" "$O/$2.sums" | grep '^<' | awk '{print $3}' | tr '\n' ' ')"; }
echo "== same source path, same library path, twice"
one a1 "$O/s" "$O/l"; sleep 2; one a2 "$O/s" "$O/l"; cmp2 a1 a2
echo "== R1: another library path, same source path"
one b "$O/s" "$O/other-lib"; cmp2 a1 b
echo "== R2: another source path, same library path"
one c "$O/other-src" "$O/l"; cmp2 a1 c
echo "== R3: source references kept (--with-keep.source), same paths, twice"
one k1 "$O/s" "$O/l" --with-keep.source; sleep 2; one k2 "$O/s" "$O/l" --with-keep.source; cmp2 k1 k2
