#!/bin/sh
# compat/needed.sh RUNDIR: which shared libraries the installed packages of
# a run link to. One line per list, package and library (the NEEDED entries
# of every .so under <RUNDIR>/<list>/lib/<package>/libs), tab-separated,
# on stdout. linux only (readelf); reads, writes nothing. compat/libs.R
# ranks the result.
set -u
run=${1:?usage: needed.sh RUNDIR}
for lib in "$run"/*/lib; do
  [ -d "$lib" ] || continue
  list=$(basename "$(dirname "$lib")")
  for so in "$lib"/*/libs/*.so; do
    [ -f "$so" ] || continue
    pkg=$(basename "$(dirname "$(dirname "$so")")")
    readelf -d "$so" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' |
      while read -r n; do printf '%s\t%s\t%s\n' "$list" "$pkg" "$n"; done
  done
done | sort -u
