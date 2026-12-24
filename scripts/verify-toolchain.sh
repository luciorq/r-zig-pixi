#!/usr/bin/env bash
# Static checks of the toolchain tree (feat-standalone-toolchain B30,
# point 3, B21), dist/toolchain/R-<ver>-zig: zig-toolchain.sh installs it
# (zigbuild/toolchain/build.zig), package-standalone.sh's toolchain mode
# archives it, one archive per group. Every file in it is a third-party
# file copied unchanged from a conda package (flang/: flang-pixi's
# flang-zig and flang-rt-zig, from universe, B9 a, phase 6) or, in zig/,
# from PyPI's ziglang wheel (B4, phase 5), or that package's record
# (cmake/: libs-zig-pixi's zig-cmake, a conda package too; feat-extras-
# group, wave 19 W19-CM d), except
# what the toolchain build compiles from a source tarball, whose SOURCES
# block has the built file's sha256: usr/ (the build-tools group), GNU
# make (zigbuild/make/build.zig; backlog L7) and Info-ZIP zip
# (zigbuild/zip/build.zig), and on Windows busybox-w32
# (zigbuild/busybox/build.zig) and pkgconf.exe and pkg-config.exe
# (zigbuild/toolchain/pkgconf.zig) (b15 decision ND-D1 a: until build 14
# Windows' usr/ held conda-forge's m2 packages' files, with etc/fstab,
# r-zig's MSYS mount table, and native/):
#   - layout: group directories under R_HOME/bin/toolchain only (env.sh's
#     group_dirs), and no file directly in it;
#   - records: each directory has SOURCES, each package block of it with
#     a `source:` line or more and one `feedstock:` line (P3-C), and a
#     non-empty LICENSES/<package>/ for each package SOURCES names, and
#     no other;
#   - copies: every other file is the target of a `file:` line of
#     SOURCES, with the sha256 that line gives (the package's: conda-meta's
#     paths_data; the wheel's RECORD), and every such target is there;
#     cmake/'s SOURCES also has, in zig-cmake's block, a `linked:` line
#     per zig-* package cmake was linked from (zig-cmake's LINKED list),
#     each naming bin/cmake, and each has its licence texts in
#     LICENSES/zig-cmake/linked-licenses/<package>/;
#   - build paths: SOURCES and LICENSES name none of the checkout, the
#     tree's own place, zig's caches, the env or $HOME (verify-tree.sh's
#     list), and neither do make, zip, busybox and pkgconf, which r-zig
#     builds. A copy
#     that names one is listed, not failed: the copies are
#     third-party bytes as their packages ship them. Every OS's flang driver and
#     the darwin and Windows runtimes name flang-pixi's build paths, under
#     $HOME on omicron and kappa, its build hosts (PHASE6 Cg10);
#   - closures: a copy loads only the system's libraries or files beside
#     it (B21; none of today's needs the base's runtime): linux, glibc's
#     libraries, at most R's own GLIBC floor, floors.zig's 2.17 (zig,
#     flang, make, zip, busybox, pkgconf and cmake meet it: no exception
#     since zig-cmake, wave 19 W19-CM d; Kitware's aarch64 cmake needed
#     2.28), and rpaths relative to the file;
#     macOS, /usr/lib and /System, minos at most MACOS_MIN (zig/'s zig:
#     ZIG_MACOS_MIN, zig 0.17's own floor), rpaths
#     relative, thin or universal; Windows,
#     every DLL a PE file imports beside it or the
#     system's;
#   - OpenMP (the compilers group, B22): openmp/include/omp.h; Windows
#     also openmp/lib/libomp.lib;
#   - libstdc++'s headers (the compilers group, linux only;
#     feat-linux-libstdcxx): libstdcxx/lib/gcc/<triple>/<version>/
#     include/c++ with its <triple>/bits/c++config.h and vector, one
#     version; no libstdcxx/ on macOS and Windows (libc++);
#   - Windows' build tools (the build-tools group's usr/, B39; PHASE7
#     open point O a; b15 ND-D1 a): each name R's makefiles and configure
#     scripts run is an .exe in usr/bin that runs with PATH = System32
#     alone, sh and bash copies of busybox.exe, every other busybox name
#     a copy of r-zig's applet launcher (ND-D3 a, ND-D6 a); every exe
#     there is a PE file for this arch; make and zip say the versions
#     SOURCES records, busybox's sh says uname -s MINGW64_NT-* and -o
#     MS/Windows (no MSYS: MSYS2's says Msys; patch 0005, b17 ND-8) and
#     uname -m this arch (ND-19), cygpath (ND-D5 a) turns drive paths, zip
#     writes an archive busybox's unzip lists, dlltool.exe is rzig
#     (--version; backlog N15-17); no MSYS DLL;
#   - unix's build tools (the build-tools group, L7; zip WD11 a):
#     usr/bin/make and usr/bin/zip run with PATH=/usr/bin:/bin and say the
#     versions SOURCES records; zip writes an archive it lists back;
#     rcmd/pkgconf and rcmd/pkg-config (wave 19 G12) say the version
#     rcmd/SOURCES records, have no default search path, and leave
#     Libs.private out of --libs;
#   - zig (the compilers group, B4): zig/zig runs and prints the version
#     SOURCES records for ziglang;
#   - flang (the compilers group, B9 a): flang/bin/flang runs and says the
#     flang-zig version SOURCES records;
#   - cmake (the extras group, feat-extras-group): cmake/bin/cmake runs,
#     says the version SOURCES records, and finds its modules beside it.
# Nothing here asks a copy to be stripped or changed: they are conda's
# binaries as conda ships them (C24). A separate script from
# verify-tree.sh, which checks the R trees (the base).
#
# Usage: verify-toolchain.sh [TREE]   (default: env.sh's TOOLCHAIN_PREFIX)
# Shared helpers (needed_of, rpaths_of, minos_over_floor, win_system_dll,
# path_forms, path_re, cannot_check): verify-helpers.sh.
. "$(dirname "$0")/env.sh"
. "$(dirname "$0")/verify-helpers.sh"

TREE="${1:-$TOOLCHAIN_PREFIX}"
command -v cygpath > /dev/null 2>&1 && TREE="$(cygpath -u "$TREE")"
tc="$RH/bin/toolchain"
test -d "$TREE/$tc" || { echo "error: no toolchain tree at $TREE ($tc missing): run 'pixi run toolchain' first" >&2; exit 1; }
TREE="$(cd "$TREE" && pwd)"
echo "== verifying the toolchain tree $TREE ($OS)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Layout: every file in a group directory of R_HOME/bin/toolchain.
known=" "
for g in $TOOLCHAIN_GROUPS; do known="$known$(group_dirs "$g") "; done
find "$TREE" ! -type d > "$WORK/all.txt"
bad=""
while IFS= read -r f; do
  rel="${f#"$TREE"/}"
  d="${rel#"$tc"/}"; d="${d%%/*}"
  case "$rel" in
    "$tc"/*/*) case "$known" in *" $d "*) continue ;; esac ;;
  esac
  bad="$bad
  $rel"
done < "$WORK/all.txt"
if [ -n "$bad" ]; then
  echo "error: files outside the group directories ($(echo $known | tr ' ' ,) under $tc):$bad" >&2
  exit 1
fi
dirs=()
for d in $known; do
  if [ -d "$TREE/$tc/$d" ]; then dirs+=("$d"); fi
done
[ "${#dirs[@]}" -gt 0 ] || { echo "error: no group directory in $TREE/$tc" >&2; exit 1; }
echo "== layout verified: $(wc -l < "$WORK/all.txt" | tr -d ' ') files, all in $tc/{$(echo "${dirs[@]}" | tr ' ' ,)}"

# Records and copies, per directory.
bad=""
: > "$WORK/copies.txt"
n_pkgs=0
for d in "${dirs[@]}"; do
  D="$TREE/$tc/$d"
  if [ ! -f "$D/SOURCES" ]; then
    bad="$bad
  $d/SOURCES (missing)"
    continue
  fi
  pkgs="$(sed -n 's/^package: //p' "$D/SOURCES" | tr -d '\r')"
  for p in $pkgs; do
    n_pkgs=$((n_pkgs + 1))
    [ -n "$(find "$D/LICENSES/$p" ! -type d 2> /dev/null | head -1)" ] || bad="$bad
  $d/LICENSES/$p/ (missing or empty)"
  done
  for l in "$D"/LICENSES/*; do
    [ -e "$l" ] || continue
    grep -qxF -- "${l##*/}" <<< "$pkgs" || bad="$bad
  $d/LICENSES/${l##*/}/ (no package of SOURCES)"
  done
  while IFS= read -r p; do
    bad="$bad
  $d/SOURCES: $p"
  done < <(tr -d '\r' < "$D/SOURCES" | awk '
    function check() { if (p != "" && (s == 0 || f != 1)) print p " (" s " source: lines, " f " feedstock: lines; one or more and one)" }
    $1 == "package:" { check(); p = $2; s = 0; f = 0 }
    $1 == "source:" { s++ }
    $1 == "feedstock:" { f++ }
    END { check() }')
  # file: <path in the package> -> <path here> <sha256>, as "<path here>
  # <sha256>". Then the copies here (every file but SOURCES and LICENSES/)
  # and their sha256 in one hashing pass, and one awk joins the three
  # lists: zig/ has 19.5k files, where one sha256sum and one awk per file
  # took minutes (feat-standalone-toolchain phase 5, open point D).
  tr -d '\r' < "$D/SOURCES" | awk -v d="$d" '
    $1 != "file:" { next }
    NF != 5 || $3 != "->" || length($5) != 64 || $5 ~ /[^0-9a-f]/ { print "BAD " d "/SOURCES:" NR ": " $0; next }
    { print $4, $5 }' > "$WORK/files.txt"
  (cd "$D" && find . ! -type d ! -path ./SOURCES ! -path './LICENSES/*') | sed 's|^\./||' | LC_ALL=C sort > "$WORK/here.txt"
  # sha256sum's lines are "<sha256>  <name>", or "<sha256> *<name>" in
  # binary mode, and start with a \ when the name is escaped (MSYS, as
  # fetch-zig.sh reads them); the names go in as ./<path>, so none reads
  # as an option. A file it cannot read has no line: "in SOURCES,
  # missing", as today's -f test said. The [ -s ] guard: GNU xargs runs
  # its command once on no input, and sha256sum would hash stdin.
  : > "$WORK/sums.txt"
  if [ -s "$WORK/here.txt" ]; then
    (cd "$D" && sed 's|^|./|' "$WORK/here.txt" | tr '\n' '\0' | xargs -0 sha256sum || true) |
      awk '{ h = $1; sub(/^\\/, "", h); n = substr($0, length($1) + 2); sub(/^[ *]/, "", n); sub(/^\.\//, "", n); print h, n }' > "$WORK/sums.txt"
  fi
  # FILENAME, not FNR == NR: files.txt is empty when SOURCES has no file:
  # line, and every copy is then "no file line" (PHASE5 Cc6).
  while IFS= read -r line; do
    bad="$bad
  $line"
  done < <(awk -v d="$d" '
    FILENAME == ARGV[1] { if ($1 == "BAD") print substr($0, 5) " (not a file line)"; else want[$1] = $2; next }
    FILENAME == ARGV[2] { got[substr($0, 66)] = $1; next }
    { here[$0] = 1 }
    END {
      for (f in want)
        if (!(f in got)) print d "/" f " (in SOURCES, missing)"
        else if (got[f] != want[f]) print d "/" f " (sha256 " got[f] ", SOURCES says " want[f] ")"
      for (f in here) if (!(f in want)) print d "/" f " (no file line in SOURCES)"
    }' "$WORK/files.txt" "$WORK/sums.txt" "$WORK/here.txt" | LC_ALL=C sort)
  # The copies' full paths: awk takes $D from its environment, so a &, |
  # or \ in it stays itself (sed's replacement and awk -v would read them).
  D="$D" awk '{ print ENVIRON["D"] "/" $0 }' "$WORK/here.txt" >> "$WORK/copies.txt"
done
if [ -n "$bad" ]; then
  echo "error: the toolchain tree's records (SOURCES, LICENSES) and copies:$bad" >&2
  exit 1
fi
n_copies="$(wc -l < "$WORK/copies.txt" | tr -d ' ')"
echo "== records verified: $n_copies copies, each a file line of its directory's SOURCES with the package's sha256; $n_pkgs packages, each with its LICENSES/"

# Build paths, as verify-tree.sh looks for them: the checkout (zig's
# caches are in it, as env.sh keeps them), zig's caches wherever they are,
# the env, the tree's own place and $HOME, as set and resolved, with
# either separator (doubled too) and on Windows in any case.
conda_dir="${CONDA_PREFIX:?run through pixi: the env the tree was copied from is CONDA_PREFIX}"
command -v cygpath > /dev/null 2>&1 && conda_dir="$(cygpath -u "$conda_dir")"
build_dirs=("$ROOT" "${PIXI_PROJECT_ROOT:-}" "${ZIG_GLOBAL_CACHE_DIR:-}" "${ZIG_LOCAL_CACHE_DIR:-}" "$conda_dir" "$TREE")
home_dirs=()
case "${HOME:-}" in
  /*/[!/]*) home_dirs+=("$HOME") ;;
  *) echo "   note: \$HOME (${HOME:-unset}) is too short to look for" ;;
esac
if [ "$OS" = windows ] && [ -n "${USERPROFILE:-}" ]; then home_dirs+=("$(cygpath -u "$USERPROFILE")"); fi
re="$(path_forms "${build_dirs[@]}" "${home_dirs[@]}" | path_re)"
icase=()
[ "$OS" = windows ] && icase=(-i)
first_match() {
  LC_ALL=C grep -aoE "${icase[@]}" -e "($re)[^[:space:][:cntrl:]\"'<>]{0,72}" "$1" | head -1 || true
}
bad=""
while IFS= read -r f; do
  bad="$bad
  ${f#"$TREE"/}: $(first_match "$f")"
done < <(find "$TREE/$tc" -type f \( -name SOURCES -o -path '*/LICENSES/*' \) -exec grep -laE "${icase[@]}" -e "$re" {} +)
if [ -n "$bad" ]; then
  echo "error: SOURCES or LICENSES name the build machine (the checkout, zig's caches, the env, the tree or \$HOME), first match each:$bad" >&2
  exit 1
fi
# The copies, in one grep: those that name one are listed, never failed.
# Batched greps run only in a process substitution that ends in || true,
# behind a [ -s ] guard: grep finds nothing on a clean tree and exits 1,
# xargs then exits 1-125, and in a plain pipeline or $(...) set -e would
# end the script with no message (PHASE5 Cc2). LC_ALL=C: the paths are
# ASCII, -i then folds ASCII (drive letters, Users) without GNU grep's
# slow multibyte folding over zig's binaries on MSYS (PHASE5 Cc7).
named=""
n_named=0
while IFS= read -r f; do
  named="$named
     ${f#"$TREE"/}: $(first_match "$f")"
  n_named=$((n_named + 1))
done < <([ -s "$WORK/copies.txt" ] && tr '\n' '\0' < "$WORK/copies.txt" | LC_ALL=C xargs -0 grep -laE "${icase[@]}" -e "$re" || true)
# make, zip and Windows' busybox, pkgconf, cygpath, the applet launcher
# and rzig as dlltool.exe are r-zig's builds, not third-party copies: one
# that names one fails (pkgconf.zig and busybox's and zip's build.zig map
# the source directory away; make's build passes no build path in;
# cygpath and the launcher are std-only Zig, rzig stripped Zig). The
# launcher as gawk.exe: its other names are the same file (the Windows
# usr/ check below compares them).
bad=""
for f in "$TREE/$tc/usr/bin/make" "$TREE/$tc/usr/bin/make.exe" "$TREE/$tc/usr/bin/zip" \
         "$TREE/$tc/usr/bin/zip.exe" "$TREE/$tc/usr/bin/busybox.exe" "$TREE/$tc/usr/bin/pkgconf.exe" \
         "$TREE/$tc/usr/bin/pkg-config.exe" "$TREE/$tc/usr/bin/cygpath.exe" "$TREE/$tc/usr/bin/gawk.exe" \
         "$TREE/$tc/usr/bin/dlltool.exe" "$TREE/$tc/rcmd/pkgconf" "$TREE/$tc/rcmd/pkg-config"; do
  [ -f "$f" ] || continue
  if LC_ALL=C grep -qaE "${icase[@]}" -e "$re" "$f"; then
    bad="$bad
  ${f#"$TREE"/}: $(first_match "$f")"
  fi
done
if [ -n "$bad" ]; then
  echo "error: make, zip, busybox, pkgconf, cygpath, the applet launcher or dlltool.exe (rzig), which the toolchain build compiles, names the build machine:$bad" >&2
  exit 1
fi
echo "== build paths verified: SOURCES and LICENSES name none of the checkout, zig's caches, the env, the tree or \$HOME"
if [ "$n_named" -gt 0 ]; then
  echo "   third-party copies that name one of them, as their packages ship them: $n_named$named"
fi

# Closures and floors of the copies that are binaries. On linux and macOS
# the candidates come from one grep of the magic number at a line start
# (guarded as the scan above), and today's exact four-byte test runs on
# those only: a static archive of ELF objects matches the grep, not the
# test (PHASE5 open point D). Windows tells them by name. When zig/ or
# flang/ is in the tree (the compilers group, phases 5 and 6), its zig or
# flang must be among them, so a grep that misses on BSD or MSYS cannot
# skip the closures silently (PHASE5 Cg8). flang/'s runtime archive is
# not a binary to these checks.
bad=""
n_bin=0
zig_exe="$TREE/$tc/zig/zig"
flang_exe="$TREE/$tc/flang/bin/flang"
cmake_exe="$TREE/$tc/cmake/bin/cmake"
if [ "$OS" = windows ]; then zig_exe="$zig_exe.exe"; flang_exe="$flang_exe.exe"; cmake_exe="$cmake_exe.exe"; fi
zig_seen=""
flang_seen=""
cmake_seen=""
candidates() {
  [ -s "$WORK/copies.txt" ] && tr '\n' '\0' < "$WORK/copies.txt" | LC_ALL=C xargs -0 grep -l "$1" || true
}
# The reader needed_of and rpaths_of use (verify-helpers.sh): without it
# they read nothing, and every closure would pass unread.
case "$OS" in linux) reader=patchelf ;; macos) reader=otool ;; *) reader=llvm-objdump ;; esac
if ! command -v "$reader" > /dev/null 2>&1; then
  cannot_check "$reader unavailable; the copies' libraries and rpaths not checked"
fi
case "$OS" in
  linux)
    : > "$WORK/elf.txt"
    while IFS= read -r f; do
      head -c4 "$f" | od -An -tx1 | grep -q "7f 45 4c 46" || continue
      n_bin=$((n_bin + 1))
      printf '%s\n' "$f" >> "$WORK/elf.txt"
      [ "$f" != "$zig_exe" ] || zig_seen=1
      [ "$f" != "$flang_exe" ] || flang_seen=1
      [ "$f" != "$cmake_exe" ] || cmake_seen=1
      rel="${f#"$TREE"/}"
      for dep in $(needed_of "$f"); do
        case "$dep" in
          libc.so.6|libm.so.6|libdl.so.2|libpthread.so.0|librt.so.1|libutil.so.1|libresolv.so.2|ld-linux*.so.[12]) ;;
          *) bad="$bad
  $rel: needs $dep (not glibc's)" ;;
        esac
      done
      for rp in $(rpaths_of "$f"); do
        case "$rp" in '$ORIGIN'|'$ORIGIN/'*) ;; *) bad="$bad
  $rel: rpath $rp" ;; esac
      done
    done < <(candidates $'^\x7fELF')
    # the glibc floor R's own binaries meet, floors.zig's: each file's
    # version needs read by runtime_manifest --glibc-floor
    if [ -s "$WORK/elf.txt" ]; then
      [ -n "$ZIG" ] || { echo "error: no zig for zigbuild/tools/runtime_manifest.zig" >&2; exit 1; }
      (cd "$ROOT" && "$ZIG" run zigbuild/tools/runtime_manifest.zig -- --glibc-floor --list "$WORK/elf.txt") || bad="$bad
  the glibc floor: runtime_manifest's errors above"
    fi
    what="$n_bin ELF files: DT_NEEDED glibc's only, rpaths relative, GLIBC at most floors.zig's floor (runtime_manifest --glibc-floor)"
    ;;
  macos)
    # thin 64-bit Mach-O (cf fa ed fe) and universal (ca fe ba be: none
    # today; Kitware's cmake was, until build 18); otool reads both, each
    # slice in turn
    while IFS= read -r f; do
      case "$(head -c4 "$f" | od -An -tx1 | tr -d ' \n')" in cffaedfe|cafebabe) ;; *) continue ;; esac
      n_bin=$((n_bin + 1))
      [ "$f" != "$zig_exe" ] || zig_seen=1
      [ "$f" != "$flang_exe" ] || flang_seen=1
      [ "$f" != "$cmake_exe" ] || cmake_seen=1
      rel="${f#"$TREE"/}"
      # zig/'s files: zig's own floor (env.sh's ZIG_MACOS_MIN)
      floor="$MACOS_MIN"
      case "$f" in "$TREE/$tc/zig/"*) floor="$ZIG_MACOS_MIN" ;; esac
      if m="$(minos_over_floor "$f" "$floor")"; then bad="$bad
  $rel: minos $m > $floor"; fi
      id="$(otool -D "$f" 2>/dev/null | tail -n +2)" || true
      for dep in $(needed_of "$f"); do
        [ "$dep" = "$id" ] && continue
        case "$dep" in /usr/lib/*|/System/Library/*) ;; *) bad="$bad
  $rel: loads $dep (not the system's)" ;; esac
      done
      for rp in $(rpaths_of "$f"); do
        case "$rp" in @loader_path|@loader_path/*) ;; *) bad="$bad
  $rel: rpath $rp" ;; esac
      done
    done < <(candidates $'^\xcf\xfa\xed\xfe'; candidates $'^\xca\xfe\xba\xbe')
    what="$n_bin Mach-O files, thin or universal: dependencies the system's, minos <= $MACOS_MIN (zig/: <= $ZIG_MACOS_MIN, zig's own floor), rpaths relative"
    ;;
  windows)
    while IFS= read -r f; do
      case "$f" in *.[Ee][Xx][Ee]|*.[Dd][Ll][Ll]) ;; *) continue ;; esac
      n_bin=$((n_bin + 1))
      [ "$f" != "$zig_exe" ] || zig_seen=1
      [ "$f" != "$flang_exe" ] || flang_seen=1
      [ "$f" != "$cmake_exe" ] || cmake_seen=1
      for dep in $(needed_of "$f"); do
        [ -f "${f%/*}/$dep" ] || win_system_dll "$dep" || bad="$bad
  ${f#"$TREE"/}: imports $dep (neither beside it nor the system's)"
      done
    done < "$WORK/copies.txt"
    what="$n_bin PE files: every DLL they import beside them or the system's"
    ;;
esac
if [ -d "$TREE/$tc/zig" ] && [ -z "$zig_seen" ]; then bad="$bad
  the binary detection missed ${zig_exe#"$TREE"/} (zig/ is in the tree)"; fi
if [ -d "$TREE/$tc/flang" ] && [ -z "$flang_seen" ]; then bad="$bad
  the binary detection missed ${flang_exe#"$TREE"/} (flang/ is in the tree)"; fi
if [ -d "$TREE/$tc/cmake" ] && [ -z "$cmake_seen" ]; then bad="$bad
  the binary detection missed ${cmake_exe#"$TREE"/} (cmake/ is in the tree)"; fi
if [ -n "$bad" ]; then
  echo "error: the toolchain's binaries load or need what the tree does not hold:$bad" >&2
  exit 1
fi
echo "== closures verified: $what"

# OpenMP's compile files, where rzig looks for them (B22, B40).
omp="openmp/include/omp.h"
[ "$OS" = windows ] && omp="$omp openmp/lib/libomp.lib"
for f in $omp; do
  [ -s "$TREE/$tc/$f" ] || { echo "error: $tc/$f is missing (the compilers group's OpenMP)" >&2; exit 1; }
done
echo "== OpenMP verified: $omp (in $tc)"

# libstdc++'s headers, where rzig's libstdcxx.zig looks for them (linux
# C++; feat-linux-libstdcxx): libstdcxx/lib/gcc/<triple>/<version>/
# include/c++, from libstdcxx-devel_linux-*, one version. Their SOURCES
# and LICENSES are checked above, as every directory's. linux only:
# macOS and Windows keep libc++, so no libstdcxx/ there.
if [ "$OS" = linux ]; then
  case "$(uname -m)" in aarch64|arm64) triple=aarch64-conda-linux-gnu ;; *) triple=x86_64-conda-linux-gnu ;; esac
  # `|| true`: a missing directory fails cd, and under set -e the
  # assignment would end the script before the message below.
  vers="$(cd "$TREE/$tc/libstdcxx/lib/gcc/$triple" 2> /dev/null && ls -d */include/c++ 2> /dev/null | cut -d/ -f1)" || true
  [ "$(echo "$vers" | grep -c .)" = 1 ] ||
    { echo "error: $tc/libstdcxx/lib/gcc/$triple holds '$(echo $vers)', not one version's include/c++ (the compilers group's libstdc++ headers)" >&2; exit 1; }
  g="libstdcxx/lib/gcc/$triple/$vers/include/c++"
  for f in "$g/$triple/bits/c++config.h" "$g/vector" "$g/cmath"; do
    [ -s "$TREE/$tc/$f" ] || { echo "error: $tc/$f is missing (the compilers group's libstdc++ headers)" >&2; exit 1; }
  done
  [ -z "$(cd "$TREE/$tc/libstdcxx" && find . -type f ! -path "./lib/gcc/$triple/$vers/include/c++/*" ! -name SOURCES ! -path './LICENSES/*')" ] ||
    { echo "error: $tc/libstdcxx holds more than libstdc++'s headers (no runtime, no archives: packages link the base's lib/libstdc++.so.6)" >&2; exit 1; }
  echo "== libstdc++ headers verified: $g (in $tc)"
elif [ -e "$TREE/$tc/libstdcxx" ]; then
  echo "error: $tc/libstdcxx exists on $OS, whose C++ is libc++ (feat-linux-libstdcxx)" >&2
  exit 1
fi

# Windows' build tools (the build-tools group's usr/, b15 decision ND-D1
# a; B39's names, PHASE7 open point O a, amendment Am10): rzig's
# applets (build 20), GNU make, zip, pkgconf and busybox-w32's
# archivers, all built from source (b14-l4's native set),
# with r-zig's applet launcher and cygpath (zigbuild/busybox/; ND-D3 a,
# ND-D5 a), no MSYS2 file. Each name R's makefiles and configure scripts
# run is an .exe in usr/bin: sh and bash copies of rzig (as dlltool.exe),
# every other applet name and tar, gzip, unzip, xz and patch a copy of
# the launcher (ND-D6 a; as usr/SOURCES records them: `file: rzig.exe ->
# ...` and `file: applet.exe -> ...`), busybox.exe under its own name,
# each one
# answering as its applet (`--help`: not "applet not found", not exit 127),
# gawk computing as awk, and pkg-config and pkgconf (B43) running `--version`;
# make and zip say the versions SOURCES records, rzig's sh says uname -s
# MINGW64_NT-* and -o Msys (MSYS2's MINGW64 shell's answers; busybox's
# said MS/Windows, b17 ND-8) and uname -m this machine's arch (win-arm64: aarch64,
# where MSYS2's x64 tools said x86_64; ND-19), every exe there is a PE file
# for this arch, cygpath turns drive paths as zigbuild/busybox/cygpath.zig
# says, zip writes an archive busybox's unzip lists, dlltool.exe is rzig
# for rustc (installDlltool, backlog N15-17: its --version names rzig and
# the zig that built it), and no MSYS DLL is anywhere under the toolchain
# tree (etc/, MSYS's mount table, and native/, build 14's, are not group directories any more: the layout check above).
# Every one runs from cmd.exe with PATH = System32 in a scratch directory,
# as R starts them (a native parent), not as this script's child (its
# MSYS2 bash: on windows-11-arm every MSYS2 program it started exited
# non-zero with no output, CI 2026-11-11).
if [ "$OS" = windows ] && [ -d "$TREE/$tc/usr" ]; then
  ub="$TREE/$tc/usr/bin"
  names="sh bash make sed grep awk which find xargs patch tar gzip pkg-config pkgconf zip
    basename rm cp mv mkdir cat tr sort uname chmod ln ls expr touch head
    tail wc env printf mktemp test"
  mkdir -p "$WORK/run"
  run_cmd() {
    printf '@"%s" %s\r\n' "$(cygpath -w "$1")" "$2" > "$WORK/run/run.bat"
    (cd "$WORK/run" && PATH="$WIN_SYSTEM32" "$WIN_SYSTEM32/cmd.exe" //c run.bat 2>&1 < /dev/null)
  }
  sources_version() {
    awk -v pkg="$1" '{ sub(/\r$/, "") } $1 == "package:" { p = $2 } p == pkg && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/usr/SOURCES"
  }
  # the bin/ names SOURCES records as copies of the built file $1
  copies_of() {
    tr -d '\r' < "$TREE/$tc/usr/SOURCES" | awk -v f="$1" '$1 == "file:" && $2 == f && $4 ~ /^bin\// { print substr($4, 5) }'
  }
  # a PE file's machine (IMAGE_FILE_HEADER.Machine)
  pe_machine() {
    od -An -tx2 -j "$(( $(od -An -tu4 -j 60 -N4 "$1" | tr -d ' ') + 4 ))" -N2 "$1" | tr -d ' '
  }
  case "$PLAT" in win-arm64) arch=aarch64 machine=aa64 ;; *) arch=x86_64 machine=8664 ;; esac
  bad=""
  for x in busybox.exe make.exe zip.exe pkgconf.exe pkg-config.exe cygpath.exe gawk.exe dlltool.exe; do
    [ -f "$ub/$x" ] || bad="$bad
  usr/bin/$x (missing)"
  done
  msys="$(find "$TREE/$tc" -iname 'msys-*.dll' | head -1)"
  [ -z "$msys" ] || bad="$bad
  ${msys#"$TREE"/}: an MSYS DLL (no MSYS2 file ships since build 15)"
  if [ -z "$bad" ]; then
    # busybox.exe under its own name alone (build 20: the shell and the
    # tools are rzig's applets), rzig under sh, bash and dlltool, each
    # the same file
    [ "$(copies_of busybox.exe | tr '\n' ' ')" = "busybox.exe " ] || bad="$bad
  usr/SOURCES records busybox.exe as '$(copies_of busybox.exe | tr '\n' ' ')', not busybox.exe alone"
    n_copies=0
    while IFS= read -r x; do
      cmp -s "$ub/$x" "$ub/dlltool.exe" || bad="$bad
  usr/bin/$x is not rzig (usr/bin/dlltool.exe)"
      n_copies=$((n_copies + 1))
    done < <(copies_of rzig.exe)
    [ "$(copies_of rzig.exe | sort | tr '\n' ' ')" = "bash.exe dlltool.exe sh.exe " ] || bad="$bad
  usr/SOURCES records rzig.exe as '$(copies_of rzig.exe | tr '\n' ' ')', not bash.exe, dlltool.exe and sh.exe"
    launchers="$(copies_of applet.exe)"
    first="$(printf '%s\n' "$launchers" | head -1)"
    n_launch=0
    while IFS= read -r x; do
      [ -n "$x" ] || continue
      cmp -s "$ub/$x" "$ub/$first" && ! cmp -s "$ub/$x" "$ub/busybox.exe" && ! cmp -s "$ub/$x" "$ub/sh.exe" || bad="$bad
  usr/bin/$x is not the launcher (usr/bin/$first)"
      n_launch=$((n_launch + 1))
    done <<< "$launchers"
    [ "$n_launch" -gt 0 ] || bad="$bad
  usr/SOURCES records no launcher copy (file: applet.exe -> bin/...)"
    for f in "$ub"/*.exe; do
      m="$(pe_machine "$f")"
      [ "$m" = "$machine" ] || bad="$bad
  usr/bin/${f##*/}: PE machine 0x$m, not this $PLAT's 0x$machine"
    done
    n=0
    for x in $names $(printf '%s\n' "$launchers" | sed 's/\.exe$//'); do
      if [ ! -f "$ub/$x.exe" ]; then
        bad="$bad
  usr/bin/$x.exe (missing)"
        continue
      fi
      case "$x" in make|zip|pkgconf|pkg-config) args="--version" ;; *) args="--help" ;; esac
      rc=0
      out="$(run_cmd "$ub/$x.exe" "$args")" || rc=$?
      case "$x:$rc:$out" in
        make:0:*|zip:0:*|pkgconf:0:*|pkg-config:0:*) ;;
        make:*|zip:*|pkgconf:*|pkg-config:*|*:127:*|*"applet not found"*|*"applet launcher"*)
          bad="$bad
  usr/bin/$x.exe $args: exit $rc: $(printf '%s' "$out" | tr -d '\r' | head -3 | tr '\n' ' ')"
          continue ;;
      esac
      n=$((n + 1))
    done
    want="$(sources_version make)"
    got="$(run_cmd "$ub/make.exe" --version | tr -d '\r' | sed -n '1s/^GNU Make //p')" || true
    [ -n "$want" ] && [ "$got" = "$want" ] || bad="$bad
  usr/bin/make.exe says GNU Make '$got', SOURCES records make '${want:-(none)}'"
    uname="$(run_cmd "$ub/sh.exe" "-c \"uname -s; uname -o; uname -m\"" | tr -d '\r' | tr '\n' ' ')" || true
    case "$uname" in "MINGW64_NT-"*" Msys $arch ") ;; *) bad="$bad
  usr/bin/sh.exe -c 'uname -s; uname -o; uname -m' says '$uname', not 'MINGW64_NT-* Msys $arch'" ;; esac
    # gawk, a name packages' makefiles use (b15 ND-4), and sed through
    # the launcher (sh.exe --rzig-applet NAME), started by cmd as R does
    aw="$(run_cmd "$ub/gawk.exe" "\"BEGIN { print 6 * 7 }\"" | tr -d '\r')" || true
    [ "$aw" = 42 ] || bad="$bad
  usr/bin/gawk.exe 'BEGIN { print 6 * 7 }' says '$aw', not 42"
    # cygpath: an MSYS2 drive path and a Windows one, in the three forms
    cyg="$(run_cmd "$ub/cygpath.exe" "-m /c/r/x" | tr -d '\r'; run_cmd "$ub/cygpath.exe" "-w /c/r/x" | tr -d '\r'; run_cmd "$ub/cygpath.exe" "-u C:\\r\\x" | tr -d '\r')" || true
    [ "$(printf '%s\n' "$cyg" | tr '\n' ' ')" = 'C:/r/x C:\r\x C:/r/x ' ] || bad="$bad
  usr/bin/cygpath.exe -m/-w/-u say '$(printf '%s\n' "$cyg" | tr '\n' ' ')', not 'C:/r/x C:\r\x C:/r/x '"
    zwant="$(sources_version zip)"
    zgot="$(run_cmd "$ub/zip.exe" --version | tr -d '\r' | sed -n 's/^This is Zip \([0-9.]*\) .*/\1/p')" || true
    [ -n "$zwant" ] && [ "$zgot" = "$zwant" ] || bad="$bad
  usr/bin/zip.exe says Zip '$zgot', SOURCES records zip '${zwant:-(none)}'"
    # an archive as R CMD INSTALL --build writes one (zip -r9Xq), listed by
    # busybox's unzip
    mkdir -p "$WORK/run/zipme/d" && printf 'zip-ok\n' > "$WORK/run/zipme/d/f.txt"
    printf '@cd zipme && "%s" -r9Xq ..\\t.zip d && "%s" -l ..\\t.zip\r\n' "$(cygpath -w "$ub/zip.exe")" "$(cygpath -w "$ub/unzip.exe")" > "$WORK/run/zip.bat"
    zl="$(cd "$WORK/run" && PATH="$WIN_SYSTEM32" "$WIN_SYSTEM32/cmd.exe" //c zip.bat 2>&1 < /dev/null | tr -d '\r')" || true
    case "$zl" in *d/f.txt*) ;; *) bad="$bad
  usr/bin/zip.exe -r9Xq: busybox's unzip -l lists no d/f.txt: $(printf '%s' "$zl" | head -5 | tr '\n' ' ')" ;; esac
    # rzig as dlltool.exe, which SOURCES records under r-zig
    # (`file: rzig.exe -> bin/dlltool.exe`; checked with sh and bash above)
    dt="$(run_cmd "$ub/dlltool.exe" --version | tr -d '\r')" || true
    case "$dt" in "GNU-compatible dlltool (rzig, zig dlltool, zig "*) ;; *) bad="$bad
  usr/bin/dlltool.exe --version says '$dt', not rzig's 'GNU-compatible dlltool (rzig, zig dlltool, zig ...)'" ;; esac
  fi
  if [ -n "$bad" ]; then
    echo "error: the build-tools group's usr/ (Windows):$bad" >&2
    exit 1
  fi
  echo "== usr/ verified: $n tools run with PATH = System32; rzig as $n_copies names, $n_launch launcher names, busybox.exe alone; every exe $PLAT's; sh says MINGW64_NT, Msys, $arch; gawk computes; make $got; zip $zgot, an archive unzip lists; cygpath; pkgconf; dlltool.exe is rzig ($dt); no MSYS DLL"
fi

# unix's build tools (the build-tools group, backlog L7; zip since build
# 15, WD11 a): GNU make and Info-ZIP zip, built from their source tarballs
# by the toolchain build; each runs with the system's directories alone and
# says the version SOURCES records, and zip writes an archive it lists
# back (`zip -sf`: no host unzip needed).
if [ "$OS" != windows ] && [ -d "$TREE/$tc/usr" ]; then
  mk="$TREE/$tc/usr/bin/make"
  zp="$TREE/$tc/usr/bin/zip"
  for f in "$mk" "$zp"; do
    [ -x "$f" ] || { echo "error: ${f#"$TREE"/} is missing (the build-tools group's ${f##*/})" >&2; exit 1; }
  done
  want="$(awk '$1 == "package:" { p = $2 } p == "make" && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/usr/SOURCES")"
  got="$(PATH=/usr/bin:/bin "$mk" --version 2>&1 | sed -n '1s/^GNU Make //p')" || true
  [ -n "$want" ] && [ "$got" = "$want" ] ||
    { echo "error: ${mk#"$TREE"/} says GNU Make '$got', SOURCES records make '${want:-(none)}'" >&2; exit 1; }
  zwant="$(awk '$1 == "package:" { p = $2 } p == "zip" && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/usr/SOURCES")"
  zgot="$(PATH=/usr/bin:/bin "$zp" -v 2>&1 | sed -n 's/^This is Zip \([0-9.]*\) .*/\1/p')" || true
  [ -n "$zwant" ] && [ "$zgot" = "$zwant" ] ||
    { echo "error: ${zp#"$TREE"/} says Zip '$zgot', SOURCES records zip '${zwant:-(none)}'" >&2; exit 1; }
  mkdir -p "$WORK/zipme/d" && printf 'zip-ok\n' > "$WORK/zipme/d/f.txt"
  zl="$(cd "$WORK/zipme" && PATH=/usr/bin:/bin "$zp" -r9Xq ../t.zip d && PATH=/usr/bin:/bin "$zp" -sf ../t.zip 2>&1)" || true
  case "$zl" in *d/f.txt*) ;; *)
    echo "error: ${zp#"$TREE"/} -r9Xq: its -sf lists no d/f.txt: $(printf '%s' "$zl" | head -5 | tr '\n' ' ')" >&2; exit 1 ;;
  esac
  echo "== usr/ verified: ${mk#"$TREE"/} $got and ${zp#"$TREE"/} $zgot, the versions SOURCES records; zip writes an archive it lists"
fi

# unix's pkgconf (the build-tools group's rcmd/, R CMD's own tools; wave
# 19 G12, W18-MS-D5 a): pkgconf and pkg-config, one exe, run with the
# system's directories alone and say the version rcmd/SOURCES records; no
# default search path (pc_path empty: a host's /usr/lib/pkgconfig is
# never searched unless named); --libs leaves out Libs.private, which
# --static adds.
if [ "$OS" != windows ] && [ -d "$TREE/$tc/rcmd" ]; then
  pc="$TREE/$tc/rcmd/pkgconf"
  for f in "$pc" "$TREE/$tc/rcmd/pkg-config"; do
    [ -x "$f" ] || { echo "error: ${f#"$TREE"/} is missing (the build-tools group's ${f##*/})" >&2; exit 1; }
  done
  cmp -s "$pc" "$TREE/$tc/rcmd/pkg-config" ||
    { echo "error: $tc/rcmd/pkg-config is not $tc/rcmd/pkgconf (one exe under two names)" >&2; exit 1; }
  want="$(awk '$1 == "package:" { p = $2 } p == "pkgconf" && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/rcmd/SOURCES")"
  for f in "$pc" "$TREE/$tc/rcmd/pkg-config"; do
    got="$(env -i PATH=/usr/bin:/bin "$f" --version 2>&1)" || true
    [ -n "$want" ] && [ "$got" = "$want" ] ||
      { echo "error: ${f#"$TREE"/} --version says '$got', rcmd/SOURCES records pkgconf '${want:-(none)}'" >&2; exit 1; }
  done
  pp="$(env -i PATH=/usr/bin:/bin "$pc" --variable pc_path pkg-config 2>&1)" || true
  [ -z "$pp" ] || { echo "error: $tc/rcmd/pkgconf has a default search path: '$pp'" >&2; exit 1; }
  mkdir -p "$WORK/pc"
  printf 'prefix=/p\nName: t\nDescription: t\nVersion: 1\nLibs: -L${prefix}/lib -lt\nLibs.private: -lm\nCflags: -I${prefix}/include\n' > "$WORK/pc/t.pc"
  l="$(env -i PATH=/usr/bin:/bin PKG_CONFIG_LIBDIR="$WORK/pc" "$pc" --libs t 2>&1)" || true
  ls_="$(env -i PATH=/usr/bin:/bin PKG_CONFIG_LIBDIR="$WORK/pc" "$pc" --static --libs t 2>&1)" || true
  [ "$l" = "-L/p/lib -lt" ] && [ "$ls_" = "-L/p/lib -lt -lm" ] ||
    { echo "error: $tc/rcmd/pkgconf --libs gives '$l', --static --libs '$ls_' (want '-L/p/lib -lt' and '-L/p/lib -lt -lm')" >&2; exit 1; }
  echo "== rcmd/ verified: pkgconf and pkg-config $want, the version rcmd/SOURCES records; no default search path; --libs without Libs.private"
fi

# The compilers group's zig (B4, phase 5): upstream zig, PyPI's ziglang
# wheel; it runs, and says the version SOURCES records for it (SOURCES',
# not a literal: a new zig changes fetch-zig.sh only, B18). This runs only
# on the standalone tree, which always has zig/: the conda build's tree is
# its env, never checked here.
[ -x "$zig_exe" ] || { echo "error: ${zig_exe#"$TREE"/} is missing (the compilers group's zig)" >&2; exit 1; }
want="$(awk '{ sub(/\r$/, "") } $1 == "package:" { p = $2 } p == "ziglang" && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/zig/SOURCES")"
got="$("$zig_exe" version 2>&1 | tr -d '\r')" || true
[ -n "$want" ] && [ "$got" = "$want" ] ||
  { echo "error: ${zig_exe#"$TREE"/} says '$got', SOURCES records ziglang '${want:-(none)}'" >&2; exit 1; }
echo "== zig verified: ${zig_exe#"$TREE"/} $got, the ziglang version SOURCES records"

# The compilers group's flang (B9 a, phase 6): flang-zig's driver as
# flang/bin/flang; it runs, and says the version SOURCES records for
# flang-zig (PHASE6 open point I). Its modules and runtime are copies like
# any other, checked above. Standalone only, as zig/.
[ -x "$flang_exe" ] || { echo "error: ${flang_exe#"$TREE"/} is missing (the compilers group's flang)" >&2; exit 1; }
want="$(awk '{ sub(/\r$/, "") } $1 == "package:" { p = $2 } p == "flang-zig" && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/flang/SOURCES")"
got="$("$flang_exe" --version 2>&1 | tr -d '\r' | sed -n '1s/^flang version //p')" || true
[ -n "$want" ] && [ "$got" = "$want" ] ||
  { echo "error: ${flang_exe#"$TREE"/} says '$got', SOURCES records flang-zig '${want:-(none)}'" >&2; exit 1; }
echo "== flang verified: ${flang_exe#"$TREE"/} $got, the flang-zig version SOURCES records"

# The extras group's cmake (feat-extras-group): zig-cmake's program; it
# runs, says the version SOURCES records for it, and finds its modules at
# ../share/cmake-<major>.<minor> (--system-information would configure a
# project; this asks only where its root is). It is static: SOURCES has
# the packages it was linked from (zig-cmake's LINKED list, libs D317) as
# `linked: <package> <version> <build> -> bin/cmake` lines in zig-cmake's
# block, each with its licence texts in
# LICENSES/zig-cmake/linked-licenses/<package>/ (zig-cmake's own texts,
# which the records check above holds to its block). Standalone only, as
# zig/.
[ -x "$cmake_exe" ] || { echo "error: ${cmake_exe#"$TREE"/} is missing (the extras group's cmake)" >&2; exit 1; }
want="$(awk '{ sub(/\r$/, "") } $1 == "package:" { p = $2 } p == "zig-cmake" && $1 == "version:" && v == "" { v = $2 } END { print v }' "$TREE/$tc/cmake/SOURCES")"
got="$("$cmake_exe" --version 2>&1 | tr -d '\r' | sed -n '1s/^cmake version //p')" || true
[ -n "$want" ] && [ "$got" = "$want" ] ||
  { echo "error: ${cmake_exe#"$TREE"/} says '$got', SOURCES records zig-cmake '${want:-(none)}'" >&2; exit 1; }
cmake_rel="${cmake_exe#"$TREE/$tc/cmake/"}"
cmake_lic="$TREE/$tc/cmake/LICENSES/zig-cmake/linked-licenses"
n_linked="$(tr -d '\r' < "$TREE/$tc/cmake/SOURCES" | awk -v to="$cmake_rel" '
  $1 == "package:" { p = $2 }
  $1 != "linked:" { next }
  p != "zig-cmake" || NF != 6 || $5 != "->" || $6 != to || $2 ~ /[\/]/ { print "BAD " NR ": " $0; next }
  { print "PKG " $2; n++ }
  END { print n + 0 }')"
case "$n_linked" in
  *BAD*) echo "error: cmake/SOURCES' linked: lines (<package> <version> <build> -> $cmake_rel, in zig-cmake's block):" >&2; printf '%s\n' "$n_linked" | grep '^BAD' >&2; exit 1 ;;
esac
bad=""
while IFS= read -r p; do
  [ -n "$(find "$cmake_lic/$p" ! -type d 2> /dev/null | head -1)" ] || bad="$bad
  cmake/LICENSES/zig-cmake/linked-licenses/$p/ (missing or empty)"
done < <(printf '%s\n' "$n_linked" | sed -n 's/^PKG //p')
[ -z "$bad" ] || { echo "error: cmake/SOURCES' linked: packages with no licence texts:$bad" >&2; exit 1; }
n_linked="$(printf '%s\n' "$n_linked" | tail -1)"
[ "$n_linked" != 0 ] || { echo "error: cmake/SOURCES has no linked: line: $cmake_rel is static, and the packages it was linked from are not recorded" >&2; exit 1; }
printf 'message("${CMAKE_ROOT}")\n' > "$WORK/root.cmake"
root="$(cd "$WORK" && "$cmake_exe" -P root.cmake 2>&1 | tr -d '\r')" || true
[ -f "$root/Modules/CMakeDetermineCCompiler.cmake" ] ||
  { echo "error: ${cmake_exe#"$TREE"/}'s CMAKE_ROOT is '$root', which holds no Modules/CMakeDetermineCCompiler.cmake" >&2; exit 1; }
echo "== cmake verified: ${cmake_exe#"$TREE"/} $got, the zig-cmake version SOURCES records; its modules at ${root#"$TREE"/}; $n_linked packages linked in, each with its licence texts"
echo "== toolchain tree verified ($OS)"
