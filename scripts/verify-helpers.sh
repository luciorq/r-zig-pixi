# Helpers shared by verify-tree.sh, verify-toolchain.sh, verify-bundle.sh,
# verify-recommended.sh, hermetic-check.sh, contract-test.sh and
# unpack-toolchain.sh (vendored_files is the rule zigbuild/tools/vendor.zig's
# `vendored` has, the files verify-tree.sh counts as conda's; needed_of
# reads with the env's tools what vendor.zig's reader reads, its
# independent check), and by pkg-parity.sh and wheel-test.sh
# (make_recipes). Source
# this after env.sh (which sets OS and holds MACOS_MIN, macho_minos and
# version_gt); do not execute it.
# Each reads what a binary needs and where it looks for it from the file
# itself: patchelf on linux, otool on macOS, llvm-tools' llvm-objdump on
# Windows.

# Whether the on/off switch named $1 is on, by the rule of every R_ZIG_*
# and RZIG_* switch (b14-review B17; rzig's onoff.zig, R's
# tools:::.rzig_on): 1, true or yes, in any case. Unset, empty, 0, false
# and no are off; any other value is off, with a warning naming the
# variable on stderr. smoke-test.sh sources this file for it
# (RZIG_SMOKE_CRAN) and for the C++ runtime checks.
switch_on() {
  local v
  v="$(printenv "$1" || true)"
  case "$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes) return 0 ;;
    ""|0|false|no) return 1 ;;
    *) echo "warning: $1='$v' is neither on (1, true, yes) nor off (0, false, no, empty): taken as off" >&2; return 1 ;;
  esac
}

# An archive's members that are files or links, one per line, as stored
# (R-<ver>-zig/...): not its directories, which every archive of a tree
# repeats (zip stores them as members of their own). The lists of archives
# extracted into one directory compare on these (PHASE3 C6), in
# unpack-toolchain.sh and verify-bundle.sh. A .tar.xz (the compilers
# group's since phase 6, env.sh's group_ext) is read through the env's
# xz on every OS, so neither GNU tar's -J nor MSYS tar's lookup of an xz
# program plays a part (PHASE6 open point L).
archive_files() {
  case "$1" in
    *.zip) unzip -Z1 "$1" ;;
    *.tar.xz) xz -dc "$1" | tar -tf - ;;
    *) tar -tzf "$1" ;;
  esac | awk '!/\/$/'
}

# A tree's files and links as archive_files lists an archive made of it
# from its parent (package-standalone.sh): its own name, then the path in
# it (R-<ver>-zig/...), one per line, no directories. verify-bundle.sh
# holds the lists of the base archive and the add-ons' archives,
# together, to the R tree's.
tree_files() {
  (cd "$1/.." && find "$(basename "$1")" ! -type d)
}

# The names rzig is installed under in R_HOME/bin/toolchain (build.zig's
# installRzig) on this OS, one line: the names Makeconf runs it by, and
# nothing else is there (feat-standalone-toolchain B19, B30). Windows:
# gcc.exe and g++.exe (CC, CXX), zig-fc.exe (FC), zig-ar.exe and
# zig-ranlib.exe (AR, RANLIB) and the LTO block's gcc-ar.exe and
# gcc-ranlib.exe (B43), and ar.exe and ranlib.exe (what CMake finds
# beside CC), and the binutils Makeconf, Rcmd_environ and CMake run
# (nm.exe, objdump.exe, strip.exe, dlltool.exe, windres.exe, as.exe:
# binutils.zig, feat-win-zig-binutils); no extensionless zig-cc or zig-cxx, since the compile
# preflight runs gcc.exe's check mode (B26 a). rzig / rzig.exe: the name
# install.R's hook runs `rzig build` and `rzig def` by (patch 0013;
# feat-zig-pkg-build PLAN.md) and R CMD runs `rzig config` by (patch
# 0010, feat-config-rzig).
rzig_names() {
  if [ "$OS" = windows ]; then
    echo "gcc.exe g++.exe zig-fc.exe zig-ar.exe zig-ranlib.exe gcc-ar.exe gcc-ranlib.exe ar.exe ranlib.exe nm.exe objdump.exe strip.exe dlltool.exe windres.exe as.exe rzig.exe"
  else
    echo "zig-cc zig-cxx zig-fc zig-ar zig-ranlib rzig"
  fi
}

# The object installed beside rzig in R_HOME/bin/toolchain on this OS,
# which rzig adds to links (zigbuild/tools/rzig/build.zig's linkObject;
# feat-r-home-link-objects): linux's dso_fini.o, win-64's cfguard.o
# (x86_64 code, cfguard.zig), win-arm64's clear_cache.o (clear_cache.zig),
# none on macOS. The base's other file there.
link_object() {
  case "$PLAT" in linux-*) echo dso_fini.o ;; win-64) echo cfguard.o ;; win-arm64) echo clear_cache.o ;; esac
}

# The base's files in R_HOME/bin/toolchain besides rzig and its link
# object, as paths below it: on linux libstdc++'s two shim headers in
# libstdcxx-shim/, which every C++ compile under R_ZIG_ENV_LIBS takes
# (rzig's libstdcxx.zig; feat-linux-libstdcxx), and cxx_libcxx.o, the C++
# runtime marker rzig adds to C++ links with zig's libc++ (rzig's
# build.zig markerObject; b16 T9, B16-D54); none on Windows
# (Windows' usr/bin/dlltool.exe, rzig for rustc, is the build-tools
# group's since backlog N15-17: zigbuild/toolchain/build.zig's
# installDlltool). On linux and macOS rzig's copies rcmd/patch and
# rcmd/curl (no-downloads ND-D10), R CMD's own tools, first on R CMD's
# PATH only (build.zig's rcmd_tools_dir; wave 18 G7, decision D2 b). The
# checks that
# the base holds nothing more (verify-tree.sh, verify-bundle.sh,
# wheel-test.sh, the recipe's package_contents and test-preflight.R)
# allow these and no other.
base_extra_files() {
  case "$PLAT" in
    linux-*) echo "cxx_libcxx.o libstdcxx-shim/bits/c++config.h libstdcxx-shim/sys/single_threaded.h rcmd/curl rcmd/patch" ;;
    osx-*) echo "rcmd/curl rcmd/patch" ;;
  esac
}

# The top-level directories of base_extra_files: what the base may hold
# in R_HOME/bin/toolchain beside its files.
base_extra_dirs() {
  local f
  for f in $(base_extra_files); do case "$f" in */*) echo "${f%%/*}" ;; esac; done | sort -u | tr '\n' ' '
}

# base_extra_files directly in R_HOME/bin/toolchain (no directory):
# linux's cxx_libcxx.o.
base_extra_top() {
  local f
  for f in $(base_extra_files); do case "$f" in */*) ;; *) echo "$f" ;; esac; done | tr '\n' ' '
}

# A configure script in package directory $1 (unix configure, Windows
# configure.win) that leaves the file configure-ran there with a shell
# builtin, so that it starts no program: scenario 3 (verify-bundle.sh)
# tells from it whether the install preflight (patch 0009) stopped a
# package before its configure ran (B26, C26).
configure_marker() {
  local f
  for f in configure configure.win; do
    printf '#!/bin/sh\n: > configure-ran\n' > "$1/$f"
    chmod +x "$1/$f"
  done
}

# The compile and link commands make echoed into install log $1, one per
# line: R's Makeconf runs the compilers by their path in
# R_HOME/bin/toolchain (zig-cc, zig-cxx, zig-fc; Windows gcc.exe, g++.exe)
# and make echoes each recipe it runs, while rzig build runs no make: its
# traced lines start with `zig-cc: ` or `rzig build: `, and the command
# lines it echoes as make does (tier1.zig) write into its build root,
# `-o <dir>/.rzig[.<hex>]/...`, where make's write beside the sources.
# That word is in single quotes when the path needs them (a space, a `~`
# in an 8.3 name; shellwords.quote). A make build that succeeds prints no
# `make:` line, so this, not a `^make` grep, tells a make path's log from
# rzig build's [tests-T6]. CRs dropped (Windows).
make_recipes() {
  tr -d '\r' < "$1" | grep -E '^[^ ]*/bin/toolchain/(zig-cc|zig-cxx|zig-fc|gcc|g\+\+)' |
    grep -v -E -- " -o ('[^']*|[^ ']*)[\\\\/]\.rzig(\.[0-9a-f]{16})?[\\\\/]" || true
}

# The entries of rzig's cache $1 (cache.zig's root) that are not of its
# own kinds, one per line: the archive copies (archive-*). Tier 1 runs no zig build (tier1.zig), so a
# build-runner-* or an install's object there is one
# (feat-tier1-engine), and the link objects are R's, beside rzig, so a
# dso-fini-* or cfguard-* is one too (feat-r-home-link-objects). A link
# leaves nothing there, so an empty cache, or none, is the usual state,
# and says nothing when rzig's cache is elsewhere. So with a traced
# install log $2 (RZIG_TRACE=1), also the line `cache <dir>` for each
# cache rzig named there (main.zig) that is not $1, and `no cache line`
# when it named none. Windows: compared as cygpath -m forms, case
# ignored.
rzig_cache_odd() {
  local e c want
  for e in "$1"/*; do
    [ -e "$e" ] || continue
    case "${e##*/}" in
      archive-*) ;;
      *) printf '%s\n' "${e##*/}" ;;
    esac
  done
  [ -n "${2:-}" ] || return 0
  want="$1"
  if [ "$OS" = windows ]; then want="$(cygpath -m "$want" | tr '[:upper:]' '[:lower:]')"; fi
  e=""
  while IFS= read -r c; do
    e=1
    if [ "$OS" = windows ]; then
      [ "$(cygpath -m "$c" | tr '[:upper:]' '[:lower:]')" = "$want" ] && continue
    else
      [ "$c" = "$want" ] && continue
    fi
    printf 'cache %s\n' "$c"
  done < <(tr -d '\r' < "$2" | sed -n -E 's/^zig-(cc|cxx|fc): cache //p' | LC_ALL=C sort -u)
  [ -n "$e" ] || echo "no cache line"
}

# Whether a link line rzig traced into log $1 (RZIG_TRACE=1: `zig-cc: `,
# `zig-cxx: `, `zig-fc: `) names R_HOME/bin/toolchain/<link_object>, the
# word alone or quoted. True on macOS, which has none.
link_object_named() {
  local o
  o="$(link_object)"
  [ -n "$o" ] || return 0
  tr -d '\r' < "$1" | grep -E '^zig-(cc|cxx|fc): ' | grep -E -- "[\\/]bin[\\/]toolchain[\\/]${o//./\\.}'?( |\$)" > /dev/null
}

# Extract archive $1 into directory $2. unzip -n: an archive extracted
# beside another never overwrites its files, and never stops to ask
# (unzip's overwrite prompt waits on stdin, which hangs a CI leg; C6).
# A .tar.xz through the env's xz, as archive_files reads it.
extract_archive() {
  case "$1" in
    *.zip) unzip -q -n "$1" -d "$2" ;;
    *.tar.xz) xz -dc "$1" | tar -xf - -C "$2" ;;
    *) tar -xzf "$1" -C "$2" ;;
  esac
}

# Each directory named, as it is set and resolved (Windows: also C:/...,
# and with long and short, 8.3, names), one per line: what a build path in
# a file may look like (verify-tree.sh's and verify-toolchain.sh's scans).
path_forms() {
  local d
  for d in "$@"; do
    [ -n "$d" ] || continue
    printf '%s\n' "$d"
    if [ -d "$d" ]; then (cd "$d" && pwd -P); fi
    if [ "$OS" = windows ]; then
      cygpath -m "$d"
      if [ -d "$d" ]; then cygpath -m -l "$d"; cygpath -m -s "$d"; fi
    fi
  done
}

# One ERE for the paths on stdin: trailing separators dropped, each
# separator either one, once or more (a newline stands in while the regex
# characters are escaped), duplicates once. More than once: a Windows
# binary can hold a path with every backslash doubled (the conda package's
# R.dll built in CI on 2026-09-25 named its work dir 84 times as
# D:\\a\\..., and no other way).
path_re() {
  local f r re=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    r="$(printf '%s' "$f" | sed -e 's#[/\\]*$##' -e 's#[/\\]#\n#g' -e 's#[][*.^$+?(){}|]#\\&#g' -e 's#\n#[/\\\\]+#g')"
    if [ -n "$r" ]; then re="${re:+$re|}$r"; fi
  done < <(sort -u)
  printf '%s\n' "$re"
}

# The files the build's vendor step (zigbuild/tools/vendor.zig) vendored
# from the env $2 into the tree at prefix $1, one path per line,
# recognised by name, the rule vendor.zig's `vendored` has: unix, every file or link directly in <prefix>/lib (the
# build installs only directories there) whose name the env's lib/ has;
# Windows, every DLL in R_HOME/bin$RARCH (<prefix>/Library/lib/R/bin/x64
# on win-64, bin on win-arm64, beside R's own DLLs, none of which has a namesake in the env) whose name
# the env's Library/bin has. A library the env no longer has (a soname
# bump, after a `pixi update`) is not recognised, and stays in the tree
# until the tree is removed. linux: a copy with a private name
# (libcurl.rz.4, vendor.zig's privateName) by its env name
# (libcurl.so.4; b15-release F77, F80).
vendored_files() {
  local f n
  if [ "$OS" = windows ]; then
    for f in "$1"/Library/lib/R/bin"$RARCH"/*.dll; do
      [ -f "$f" ] && [ -f "$2/Library/bin/${f##*/}" ] && printf '%s\n' "$f"
    done
  else
    for f in "$1"/lib/*; do
      [ -d "$f" ] && continue
      n="${f##*/}"
      if [ "$OS" = linux ]; then
        case "$n" in *.rz.*) n="${n/.rz./.so.}" ;; *.rz) n="${n%.rz}.so" ;; esac
      fi
      { [ -e "$2/lib/$n" ] || [ -L "$2/lib/$n" ]; } && printf '%s\n' "$f"
    done
  fi
  return 0
}

# The libraries a binary names, one per line: DT_NEEDED on linux; on macOS
# its LC_*_DYLIB entries (a dylib's own install name first); on Windows the
# DLLs its import table names. Empty when the file cannot be read.
needed_of() {
  case "$OS" in
    linux) patchelf --print-needed "$1" 2>/dev/null || true ;;
    # every header line ends in ':', a universal file's one per slice
    macos) otool -L "$1" 2>/dev/null | awk '!/:$/ {print $1}' || true ;;
    windows) llvm-objdump -p "$1" 2>/dev/null | awk '/DLL Name:/ {print $3}' || true ;;
  esac
}

# Windows: succeeds when DLL $1 is the system's: an API set name
# (api-ms-win-*, ext-ms-*, resolved by the loader, no file of that name) or
# a file in System32. (MSYS file tests ignore case, as the loader does.)
# The VC++ runtime (vcruntime140*, msvcp140*, vcomp140, concrt140) never
# is, even where System32 has it: Windows does not ship it (the VC++
# redistributable does, as on GitHub's images and kappa), so a tree whose
# binary imports it must hold its own copy (b15-blas F32).
if [ "$OS" = windows ]; then
  WIN_SYSTEM32="$(cygpath -u "${SYSTEMROOT:-C:\Windows}")/System32"
fi
win_system_dll() {
  case "$1" in
    [Aa][Pp][Ii]-[Mm][Ss]-[Ww][Ii][Nn]-*|[Ee][Xx][Tt]-[Mm][Ss]-*) return 0 ;;
    [Vv][Cc][Rr][Uu][Nn][Tt][Ii][Mm][Ee]140*|[Mm][Ss][Vv][Cc][Pp]140*|[Vv][Cc][Oo][Mm][Pp]140.*|[Cc][Oo][Nn][Cc][Rr][Tt]140.*) return 1 ;;
  esac
  [ -f "$WIN_SYSTEM32/$1" ]
}

# Where it looks for them: its RUNPATH/RPATH entries (ELF) or LC_RPATH
# paths (Mach-O), one per line.
rpaths_of() {
  if [ "$OS" = linux ]; then
    patchelf --print-rpath "$1" 2>/dev/null | tr ':' '\n' | grep -v '^$' || true
  else
    otool -l "$1" | awk '/cmd LC_RPATH/ {r = 1} r && / path / {sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; r = 0}'
  fi
}

# A shared C++ runtime this OS must not need, among the libraries $1
# names; empty when there is none. linux: a shared libc++ (C++ there is
# zig's static libc++, or gcc's libstdc++.so.6 under R_ZIG_ENV_LIBS,
# feat-linux-libstdcxx; stdcxx_wrong tells them apart). macOS
# and Windows: any shared one, libc++ or libstdc++ (libc++ is static
# there, decided 2026-09-30, in R's own binaries and in packages compiled
# with rzig).
cxx_deps() {
  case "$OS" in
    linux) libcxx_deps "$1" ;;
    # an import table has the DLL's bare name, in any case
    windows) needed_of "$1" | grep -iE '^(libc\+\+|libstdc\+\+-6)\.dll$' || true ;;
    *) needed_of "$1" | grep -E '(^|/)lib(c\+\+|stdc\+\+)[.0-9]*\.dylib$' || true ;;
  esac
}

# linux: the libraries ELF file $1 names (DT_NEEDED), by readelf, which
# the wheel env has (binutils) where needed_of's patchelf may be missing.
elf_needed() {
  readelf -d "$1" 2> /dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'
}

# A shared libc++ among the libraries it names; empty when there is none.
# Wrong on every OS: static on macOS and Windows, never used on linux.
libcxx_deps() {
  case "$OS" in
    linux) elf_needed "$1" | grep -E '^libc\+\+(abi)?\.so' || true ;;
    windows) needed_of "$1" | grep -iE '^libc\+\+\.dll$' || true ;;
    *) needed_of "$1" | grep -E '(^|/)libc\+\+(abi)?[.0-9]*\.dylib$' || true ;;
  esac
}

# linux: the undefined dynamic symbols of ELF file $1, one per line, with
# their version (name@GLIBCXX_3.4) when they have one.
elf_undefined() {
  readelf -W --dyn-syms "$1" 2> /dev/null | awk '$7 == "UND" {print $8}'
}

# linux: what is wrong with $1, a shared object R's compilers built, one
# line, or nothing (feat-linux-libstdcxx): it needs no shared libc++,
# leaves no std::__1 symbol undefined (libc++'s namespace: an object
# compiled against zig's libc++ headers), and, when it calls into the C++
# runtime (an undefined std:: or C++ ABI symbol, or one versioned
# GLIBCXX_ or CXXABI_), needs libstdc++.so.6 (rzig links R's runtime by
# path; the DT_NEEDED is its soname). zig links with --as-needed, so C++
# code that never calls the runtime (extern "C" int k() { return 3; })
# needs nothing, and that is right.
stdcxx_wrong() {
  local h und
  [ "${LINUX_CXX:-libstdc++}" = libc++ ] && { libcxx_static_wrong "$1"; return 0; }
  h="$(libcxx_deps "$1")"
  [ -z "$h" ] || { echo "needs $(echo $h | tr ' ' ',')"; return 0; }
  und="$(elf_undefined "$1")"
  if printf '%s\n' "$und" | grep -q 'St3__1'; then
    echo "has undefined std::__1 (libc++) symbols"
    return 0
  fi
  # (glibc's own symbols are not the C++ runtime: anything versioned
  # GLIBC_, and __cxa_finalize, __cxa_atexit and __cxa_thread_atexit_impl,
  # which every shared object may name, C ones too; rzig's dso_fini.o
  # names __cxa_finalize weakly, with no version)
  if printf '%s\n' "$und" | grep -v '@GLIBC_' | grep -Ev '^__cxa_(finalize|atexit|thread_atexit_impl)(@|$)' | grep -Eq '^(_ZN?K?St|_ZTVN10__cxxabiv|__cxa_|__gxx_personality|_Zn[wa]|_Zd[la])|@(GLIBCXX|CXXABI)_'; then
    elf_needed "$1" | grep -qx 'libstdc++\.so\.6' || echo "calls into the C++ runtime but does not need libstdc++.so.6"
  fi
  return 0
}

# linux with zig's libc++ (R_ZIG_ENV_LIBS off; b16 T9, B16-X1): what is
# wrong with $1, one line, or
# nothing: libc++ is static, as on macOS and Windows, so no shared libc++
# or libstdc++.so.6 needed, and no std::__1 (libc++) or GLIBCXX_/CXXABI_
# (libstdc++) symbol left undefined.
libcxx_static_wrong() {
  local h und
  h="$( { libcxx_deps "$1"; elf_needed "$1" | grep -x 'libstdc++\.so\.6'; } || true)"
  [ -z "$h" ] || { echo "needs $(echo $h | tr ' ' ',')"; return 0; }
  und="$(elf_undefined "$1")"
  if printf '%s\n' "$und" | grep -Eq 'St3__1|@(GLIBCXX|CXXABI)_'; then
    echo "has undefined C++ runtime symbols: $(printf '%s\n' "$und" | grep -E 'St3__1|@(GLIBCXX|CXXABI)_' | head -3 | tr '\n' ' ')"
  fi
  return 0
}

# linux: the C++ runtime the rzig at $1 (a zig-cc) links packages with,
# libc++, or libstdc++ under R_ZIG_ENV_LIBS (b16 T9), as its dry run of
# a C shared link shows:
# with libc++ rzig adds -lc++ to it (libstdcxx.zig's toLibcxx), with
# libstdc++ nothing. The rest, when given: a command that takes NAME=value
# words and then a program, which runs it (`env -i NAME=value ...`,
# wheel-test.sh's `run`); none: the caller's environment, whose
# R_ZIG_ENV_LIBS counts, as for rzig. The scripts set LINUX_CXX from it.
linux_cxx_mode() {
  local cc="$1"
  shift
  [ $# -gt 0 ] || set -- env
  if "$@" RZIG_PRINT_ARGV=1 RZIG_OS=linux "$cc" -shared -o x.so x.o 2> /dev/null | grep -qx -- '-lc++'; then
    echo libc++
  else
    echo libstdc++
  fi
}

# What is wrong with $1, a C++ library R's compilers built, on this OS,
# one line, or nothing: linux, stdcxx_wrong (LINUX_CXX: libstdc++, or
# libcxx_static_wrong for libc++); macOS and Windows, a shared C++
# runtime it needs (libc++ is static there).
cxx_runtime_wrong() {
  local h
  if [ "$OS" = linux ]; then
    stdcxx_wrong "$1"
  else
    h="$(cxx_deps "$1")"
    [ -z "$h" ] || echo "needs a shared C++ runtime: $(echo $h | tr ' ' ',')"
  fi
}

# How a C++ library R's compilers built links its C++ runtime on this OS,
# for the scripts' "verified" lines.
cxx_runtime_word() {
  if [ "$OS" = linux ] && [ "${LINUX_CXX:-libstdc++}" = libstdc++ ]; then echo "libstdc++.so.6"; else echo "static libc++"; fi
}

# macOS: succeeds, printing the file's minos ("none" when it has none),
# when a Mach-O file is above the floor ($2, default MACOS_MIN) or
# carries no minos at all; fails when it is at or below the floor.
minos_over_floor() {
  local m
  m="$(macho_minos "$1")"
  if [ -z "$m" ] || version_gt "$m" "${2:-$MACOS_MIN}"; then
    echo "${m:-none}"
    return 0
  fi
  return 1
}

# A check this machine cannot run (its tool is missing or does not work):
# an error in CI, where every tool is there (GitHub Actions sets
# CI=true), a note locally, where the script goes on with what it can.
cannot_check() {
  if [ "${CI:-}" = true ]; then
    echo "error: $1 (CI: every check must run)" >&2
    exit 1
  fi
  echo "   note: $1 (an error in CI)"
}
