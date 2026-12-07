#!/bin/sh
# stress/zig-libs.sh: the stress env's zig-* list from what libs-zig-pixi
# publishes (b16, B16-D62). Every zig-* library on the universe channel
# for a subdir goes into the stress env for that subdir, so a package
# whose library libs publishes finds it (b16: zig-cairo was published but
# not in the env, and Cairo failed).
#
#   sh stress/zig-libs.sh [--list] [--check] [--repodata=DIR] [--manifest=FILE]
#
# Reads each subdir's repodata.json from https://repo.prefix.dev/universe
# (curl; --repodata=DIR reads DIR/<subdir>.json instead; --manifest=FILE
# reads libs' manifest TSV, columns subdir and package, instead), takes
# the zig-* names (less zig-toolchain, libs' build tool), and rewrites
# pixi.toml's zig-* lines: names published for both win-64 and win-arm64
# in [feature.stress.target.win.dependencies], a name published for one
# of them only in [feature.stress.target.<subdir>.dependencies] (the table
# must exist). In each table a zig-* line above the marker comment is
# kept as written (a pin, a comment naming its rows), when that table
# still gets the name, else dropped with a note; below the marker the
# script writes every other name, `"*"`, sorted. Other lines stay.
#   --list   print "<subdir> <name>" for each published name, change nothing
#   --check  change nothing, exit 1 when pixi.toml would change
# After a change: `pixi lock` (or `pixi update`), then the lock check.
# Run it after each libs publish. linux and macOS: libs publishes no
# zig-* library for them yet (2026-12-06: zig-toolchain only); their
# stress tables keep conda-forge's libraries, and this script does not
# touch them.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
toml="$here/../pixi.toml"
channel=https://repo.prefix.dev/universe
subdirs="win-64 win-arm64"
skip="zig-toolchain"
list=0 check=0 repodata="" manifest=""
for a in "$@"; do
  case "$a" in
    --list) list=1 ;;
    --check) check=1 ;;
    --repodata=*) repodata=${a#--repodata=} ;;
    --manifest=*) manifest=${a#--manifest=} ;;
    *) sed -n '2,27s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
  esac
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/pub"
for s in $subdirs; do
  if [ -n "$manifest" ]; then
    awk -F '\t' -v s="$s" 'NR > 1 && $1 == s && $2 ~ /^zig-/ { print $2 }' "$manifest" > "$tmp/names"
  else
    f="$tmp/$s.json"
    if [ -n "$repodata" ]; then cp "$repodata/$s.json" "$f"; else curl -fsSL --retry 3 -o "$f" "$channel/$s/repodata.json"; fi
    # each record's "name"; repodata.json is JSON, one value per key
    grep -o '"name": *"zig-[^"]*"' "$f" | sed 's/.*"\(zig-[^"]*\)"$/\1/' > "$tmp/names" || true
  fi
  sort -u "$tmp/names" | grep -vxF "$skip" | sed "s/^/$s /" >> "$tmp/pub" || true
  [ -s "$tmp/pub" ] && grep -q "^$s " "$tmp/pub" || { echo "error: no zig-* library published for $s" >&2; exit 1; }
done
if [ "$list" = 1 ]; then cat "$tmp/pub"; exit 0; fi

marker="# published by libs-zig-pixi, no row's note yet (stress/zig-libs.sh, B16-D62)"
awk -v marker="$marker" -v nsub="$(echo $subdirs | wc -w)" '
  FNR == NR { n[$2]++; sub_of[$2] = $1; next }
  function want(t, name) {
    if (!(name in n)) return 0
    return t == "win" ? n[name] == nsub : (n[name] < nsub && t == sub_of[name])
  }
  function flush(   i, j, last, nm, k, out, cnt) {
    if (tab == "") return
    last = 0
    for (i = 1; i <= nb; i++) if (buf[i] !~ /^[ \t]*(#|$)/) last = i
    if (last == 0) last = nb
    for (i = 1; i <= last; i++) print buf[i]
    cnt = 0
    for (nm in n) if (want(tab, nm) && !(nm in kept)) out[++cnt] = nm
    if (cnt) {
      # insertion sort: few names
      for (i = 2; i <= cnt; i++) { k = out[i]; j = i - 1; while (j > 0 && out[j] > k) { out[j + 1] = out[j]; j-- } out[j + 1] = k }
      print marker
      for (i = 1; i <= cnt; i++) printf "%s = \"*\"\n", out[i]
    }
    for (i = last + 1; i <= nb; i++) print buf[i]
    tab = ""; nb = 0; delete kept; below = 0
  }
  /^\[/ {
    flush()
    if (match($0, /^\[feature\.stress\.target\.(win|win-64|win-arm64)\.dependencies\]$/)) {
      tab = $0; sub(/^\[feature\.stress\.target\./, "", tab); sub(/\.dependencies\]$/, "", tab)
      seen[tab] = 1; buf[++nb] = $0; next
    }
  }
  tab != "" {
    if ($0 == marker) { below = 1; next }
    if ($0 ~ /^zig-[A-Za-z0-9._-]+[ \t]*=/) {
      nm = $0; sub(/[ \t]*=.*/, "", nm)
      if (below || !want(tab, nm)) {
        if (!below) printf "note: %s left [feature.stress.target.%s.dependencies]: not published there\n", nm, tab > "/dev/stderr"
        next
      }
      kept[nm] = 1
    }
    buf[++nb] = $0; next
  }
  { print }
  END {
    flush()
    for (nm in n) if (n[nm] < nsub && !(sub_of[nm] in seen)) {
      printf "error: %s is published for %s only, and pixi.toml has no [feature.stress.target.%s.dependencies]\n", nm, sub_of[nm], sub_of[nm] > "/dev/stderr"; bad = 1
    }
    if (!("win" in seen)) { print "error: pixi.toml has no [feature.stress.target.win.dependencies]" > "/dev/stderr"; bad = 1 }
    exit bad
  }
' "$tmp/pub" "$toml" > "$tmp/pixi.toml"
if cmp -s "$toml" "$tmp/pixi.toml"; then echo "pixi.toml: the stress env's zig-* lines are current ($(cut -d" " -f2 "$tmp/pub" | sort -u | wc -l) names over $subdirs)"; exit 0; fi
if [ "$check" = 1 ]; then diff -u "$toml" "$tmp/pixi.toml" || true; echo "pixi.toml: the stress env's zig-* lines are not current (sh stress/zig-libs.sh)" >&2; exit 1; fi
cat "$tmp/pixi.toml" > "$toml"
echo "pixi.toml: the stress env's zig-* lines rewritten ($(cut -d" " -f2 "$tmp/pub" | sort -u | wc -l) names over $subdirs); now pixi lock"
