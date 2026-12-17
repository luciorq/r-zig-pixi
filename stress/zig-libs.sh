#!/bin/sh
# stress/zig-libs.sh: the stress env's zig-* list from what libs-zig-pixi
# publishes (b16, B16-D62; every OS since wave 19, W19-ZL). Every zig-*
# library on the universe channel for a subdir goes into the stress env
# for that subdir, so a package whose library libs publishes finds it
# (b16: zig-cairo was published but not in the env, and Cairo failed).
#
#   sh stress/zig-libs.sh [--list] [--check] [--repodata=DIR] [--manifest=FILE]
#
# Reads each subdir's repodata.json from https://repo.prefix.dev/universe
# (curl; --repodata=DIR reads DIR/<subdir>.json instead; --manifest=FILE
# reads libs' manifest TSV, columns subdir and package, instead), takes
# the zig-* names (less zig-toolchain, libs' build tool), and rewrites
# pixi.toml's zig-* lines: a name published for all six subdirs in
# [feature.stress.dependencies]; any other name in the tables that cover
# its subdirs, the widest first: unix (the four linux and osx subdirs),
# win (win-64 and win-arm64), linux, osx, then the subdir's own
# [feature.stress.target.<subdir>.dependencies] (each table must exist).
# In each table a zig-* line above the marker comment is kept as written
# (a pin, a comment naming its rows), when that table still gets the
# name, else dropped with a note; below the marker the script writes
# every other name, `"*"`, sorted. Other lines stay.
#   --list   print "<subdir> <name>" for each published name, change nothing
#   --check  change nothing, exit 1 when pixi.toml would change
# After a change: `pixi lock` (or `pixi update`), then the lock check.
# Run it after each libs publish. A conda-forge library that a zig-*
# package replaces leaves the env by hand (pixi.toml's comments: GDAL's
# and conda-forge's never in one env).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
toml="$here/../pixi.toml"
channel=https://repo.prefix.dev/universe
subdirs="linux-64 linux-aarch64 osx-64 osx-arm64 win-64 win-arm64"
skip="zig-toolchain"
list=0 check=0 repodata="" manifest=""
for a in "$@"; do
  case "$a" in
    --list) list=1 ;;
    --check) check=1 ;;
    --repodata=*) repodata=${a#--repodata=} ;;
    --manifest=*) manifest=${a#--manifest=} ;;
    *) sed -n '2,28s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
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
awk -v marker="$marker" '
  BEGIN {
    # the tables, widest first, and the subdirs each covers ("all": the
    # feature table, every subdir)
    nt = split("all unix win linux osx linux-64 linux-aarch64 osx-64 osx-arm64 win-64 win-arm64", order, " ")
    cov["all"] = "linux-64 linux-aarch64 osx-64 osx-arm64 win-64 win-arm64"
    cov["unix"] = "linux-64 linux-aarch64 osx-64 osx-arm64"
    cov["win"] = "win-64 win-arm64"; cov["linux"] = "linux-64 linux-aarch64"; cov["osx"] = "osx-64 osx-arm64"
    for (i = 6; i <= nt; i++) cov[order[i]] = order[i]
  }
  FNR == NR { pub[$2 " " $1] = 1; names[$2] = 1; next }
  FNR == 1 {
    # each name into the widest tables whose subdirs all have it and
    # are not covered yet
    for (nm in names) {
      delete done
      for (i = 1; i <= nt; i++) {
        t = order[i]; m = split(cov[t], ss, " "); ok = 1
        for (j = 1; j <= m; j++) if (!((nm " " ss[j]) in pub) || (ss[j] in done)) { ok = 0; break }
        if (!ok) continue
        goes[t " " nm] = 1; need[t] = 1
        for (j = 1; j <= m; j++) done[ss[j]] = 1
      }
    }
  }
  function want(t, name) { return (t " " name) in goes }
  function flush(   i, j, last, nm, k, out, cnt) {
    if (tab == "") return
    last = 0
    for (i = 1; i <= nb; i++) if (buf[i] !~ /^[ \t]*(#|$)/) last = i
    if (last == 0) last = nb
    for (i = 1; i <= last; i++) print buf[i]
    cnt = 0
    for (nm in names) if (want(tab, nm) && !(nm in kept)) out[++cnt] = nm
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
    t = ""
    if ($0 == "[feature.stress.dependencies]") t = "all"
    else if (match($0, /^\[feature\.stress\.target\.[a-z0-9-]+\.dependencies\]$/)) {
      t = $0; sub(/^\[feature\.stress\.target\./, "", t); sub(/\.dependencies\]$/, "", t)
      if (!(t in cov)) t = ""
    }
    if (t != "") { tab = t; seen[tab] = 1; buf[++nb] = $0; next }
  }
  tab != "" {
    if ($0 == marker) { below = 1; next }
    if ($0 ~ /^zig-[A-Za-z0-9._-]+[ \t]*=/) {
      nm = $0; sub(/[ \t]*=.*/, "", nm)
      if (below || !want(tab, nm)) {
        if (!below) printf "note: %s left the stress table %s: not published for exactly its subdirs\n", nm, tab > "/dev/stderr"
        next
      }
      kept[nm] = 1
    }
    buf[++nb] = $0; next
  }
  { print }
  END {
    flush()
    for (t in need) if (!(t in seen)) {
      printf "error: zig-* names go to the stress table %s, and pixi.toml has no %s\n", t,
        t == "all" ? "[feature.stress.dependencies]" : "[feature.stress.target." t ".dependencies]" > "/dev/stderr"; bad = 1
    }
    exit bad
  }
' "$tmp/pub" "$toml" > "$tmp/pixi.toml"
n=$(cut -d" " -f2 "$tmp/pub" | sort -u | wc -l | tr -d ' ')
if cmp -s "$toml" "$tmp/pixi.toml"; then echo "pixi.toml: the stress env's zig-* lines are current ($n names over $subdirs)"; exit 0; fi
if [ "$check" = 1 ]; then diff -u "$toml" "$tmp/pixi.toml" || true; echo "pixi.toml: the stress env's zig-* lines are not current (sh stress/zig-libs.sh)" >&2; exit 1; fi
cat "$tmp/pixi.toml" > "$toml"
echo "pixi.toml: the stress env's zig-* lines rewritten ($n names over $subdirs); now pixi lock"
