#!/usr/bin/env bash
# The add-ons on the built tree (pixi run verify-addons;
# runtime-capabilities RC-D4, RC-D6). One R is built, with everything;
# zigbuild/addons.tsv says which of its files are the graphics,
# translations and Tcl/Tk add-ons', and the base is the rest. This check
# cuts the tree by those lists and runs R on each piece, with the tests
# the conda packages run (recipe/test-*.R), so a tree, an archive and a
# package are held to one statement of what each add-on does:
#   1. the lists: the base's and the add-ons' files are the tree's
#      files, each once (env.sh's addon_check and addon_files);
#   2. the base alone (test-base.R): capabilities() says FALSE for what
#      is not installed, pdf() draws, a cairo device stops with an error
#      that names r-zig-graphics, R speaks English. On unix R runs with
#      an empty environment (env -i), so the base needs nothing of the
#      pixi env, and its lib/ holds no shared library but libomp;
#   3. the base and one add-on at a time (test-graphics.R,
#      test-translations.R, test-tcltk.R), each taken away again, after
#      which the tree is the base file for file and test-base.R passes;
#   4. one R session that starts on the base and gets each add-on's
#      files while it runs (verify-addons.R): capabilities() follows the
#      files without a restart;
#   5. everything (test-all.R): the tree is the built one file for file.
# The copy is build/verify-addons/t; the built tree is only read.
#   scripts/verify-addons.sh [<tree>]     (default: dist/r/R-<ver>-zig)
. "$(dirname "$0")/env.sh"

TREE="${1:-$PREFIX}"
[ -d "$TREE/$RH" ] || { echo "error: no R tree at $TREE: run 'pixi run build' first" >&2; exit 1; }
W="$BUILD_DIR/verify-addons"
rm -rf "$W"; mkdir -p "$W/lists" "$W/t" "$W/home" "$W/tmp"
T="$W/t"

# 1. the lists
addon_check "$TREE" || { echo "error: zigbuild/addons.tsv does not describe $TREE (lines above)" >&2; exit 1; }
files_of() { (cd "$1" && find . \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C sort); }
files_of "$TREE" > "$W/lists/tree"
for n in base $ADDONS; do
  addon_files "$TREE" "$n" | tr -d '\r' > "$W/lists/$n"
  [ -s "$W/lists/$n" ] || { echo "error: no file of $n in $TREE" >&2; exit 1; }
  # with the directories: an archive's members (package-standalone.sh)
  addon_files --dirs "$TREE" "$n" | tr -d '\r' > "$W/lists/$n.all"
done
(cd "$W/lists" && cat base $ADDONS | LC_ALL=C sort) > "$W/lists/union"
if ! cmp -s "$W/lists/union" "$W/lists/tree"; then
  echo "error: the base's and the add-ons' lists are not the tree's files; in two lists:" >&2
  LC_ALL=C uniq -d "$W/lists/union" | head -n 5 >&2
  echo "in one of the two only:" >&2
  LC_ALL=C comm -3 <(LC_ALL=C sort -u "$W/lists/union") "$W/lists/tree" | head -n 5 >&2
  exit 1
fi
count() { wc -l < "$W/lists/$1" | tr -d ' '; }
echo "== lists: $(count tree) files = base $(count base)$(for a in $ADDONS; do printf ' + %s %s' "$a" "$(count "$a")"; done)"

# unix: the base's lib/ has R's own directory, libR's pkg-config file and
# one shared library, libomp; every other library there is an add-on's
# (Tcl/Tk and what it needs), so a new one must be given a row
if [ "$OS" != windows ]; then
  extra="$(grep -E '^lib/[^/]*\.(so|dylib)' "$W/lists/base" | grep -Ev '^lib/libomp\.(so|dylib)$|^lib/libomp\.so\.[0-9]+$' || true)"
  [ -z "$extra" ] || { echo "error: shared libraries in the base's lib/ other than libomp (an add-on's? zigbuild/addons.tsv has no row):" >&2; echo "$extra" >&2; exit 1; }
fi

put() { # <name>: copy its files and directories from the tree into the copy
  tar -C "$TREE" --no-recursion -cf - -T "$W/lists/$1.all" | tar -C "$T" -xf -
}
take() { # <name>: remove its files from the copy, and the directories
  # that are its alone (not the base's), deepest first, as removing a
  # package does: an empty library/tcltk would still be a package to R
  (cd "$T" && tr '\n' '\0' < "$W/lists/$1" | xargs -0 rm -f)
  LC_ALL=C comm -23 "$W/lists/$1.all" "$W/lists/base.all" | LC_ALL=C comm -23 - "$W/lists/$1" | LC_ALL=C sort -r |
    while IFS= read -r d; do rmdir "$T/$d"; done
}
same() { # <list name> <what>: the copy's files are that list
  files_of "$T" > "$W/lists/now"
  cmp -s "$W/lists/now" "$W/lists/$1" ||
    { echo "error: $2: the copy's files are not the $1 list:" >&2; LC_ALL=C comm -3 "$W/lists/now" "$W/lists/$1" | head -n 5 >&2; exit 1; }
}
# R in the copy. unix: an empty environment, as a user's shell outside
# pixi (HOME and TMPDIR in the work directory; no R_LIBS, no LANG).
# Windows: the caller's environment (a Windows program needs SystemRoot
# and the rest), without the variables that would point R elsewhere.
if [ "$OS" = windows ]; then
  rs="$T/$RH/bin$RARCH/Rscript.exe"
  run() { (unset R_HOME R_LIBS R_LIBS_USER R_LIBS_SITE R_ENVIRON R_ENVIRON_USER R_PROFILE R_PROFILE_USER LANGUAGE R_ZIG_BLAS; "$rs" --vanilla "$@"); }
  arg() { cygpath -m "$1"; }
else
  rs="$T/bin/Rscript"
  run() { env -i HOME="$W/home" TMPDIR="$W/tmp" PATH=/usr/bin:/bin "$rs" --vanilla "$@"; }
  arg() { printf '%s\n' "$1"; }
fi
rec="$(arg "$ROOT/recipe")"

# 2. the base alone
put base
same base "the base alone"
echo "== the base alone"
run "$rec/test-base.R"
if [ "$OS" = windows ]; then run "$rec/test-win.R"; fi

# 3. one add-on at a time, and away again
for a in $ADDONS; do
  echo "== the base and $a"
  put "$a"
  run "$rec/test-$a.R"
  take "$a"
done
same base "after every add-on was taken away"
echo "== the base again, every add-on taken away"
run "$rec/test-base.R"

# 4. the add-ons arrive while R runs
echo "== one R session, the add-ons' files arriving while it runs"
run "$(arg "$ROOT/scripts/verify-addons.R")" "$(arg "$TREE")" "$(arg "$T")" "$(arg "$W/lists")" $ADDONS

# 5. everything
same tree "with every add-on"
echo "== the base and every add-on"
run "$rec/test-all.R"
echo "== add-ons verified: the base alone, each of $ADDONS added and taken away, added in a running session, and all together ($TREE)"
