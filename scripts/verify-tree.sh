#!/usr/bin/env bash
# Static checks of the installed R tree, the tree that ships
# (feat-no-host-paths PLAN.md, F1, F1.6 and F1.7). `zig build` installs
# it into dist/<flavor>/R-<ver>-zig (Windows: its Library/ layout) with
# the runtime data it needs from the env (build.zig's installEnvRuntime)
# and the env's shared libraries (zigbuild/tools/vendor.zig), and
# package-standalone.sh only archives it. CI runs
# this right after the build, before smoke, contract, check and hermetic,
# so a tree that names the build machine fails at once.
#
# Usage: verify-tree.sh [TREE]   (default: zig-build.sh's prefix)
#
# Everything here reads files, headers and load commands (the tree's own
# Rscript reads its compressed files), so the answer does not depend on
# where the tree sits:
#   - R_HOME/bin/toolchain holds rzig, under the names Makeconf and the
#     compile preflight use (one binary, no scripts; in a macOS conda env,
#     the same bytes once unsigned), and its link object (linux, Windows;
#     feat-r-home-link-objects), nothing else:
#     the groups' files are the toolchain tree's (feat-standalone-toolchain
#     B19, B30; verify-toolchain.sh), a conda env's Windows usr/
#     excepted (r-zig-build-tools'), whose usr/bin/dlltool.exe is rzig
#     (b15-langs Q2 A; the toolchain build's since backlog N15-17);
#   - Makeconf names no build path and has no rpath; CPPFLAGS and LDFLAGS
#     are empty; FLIBS is the bare -lflang_rt.runtime; FC is zig-fc;
#     LIBS names only -lm, -ldl, -lrt and -lpthread (b15-wheel W1); unix:
#     make's $(TAR) is tar when R's TAR is internal (b15-langs M1);
#   - Rust (every tree): R's lines make rzig cargo's linker and cc-rs's
#     compilers (unix etc/Renviron, macOS also MACOSX_DEPLOYMENT_TARGET;
#     Windows etc/Rcmd_environ and etc/x64/Makevars.site's CARGO_LINKER;
#     b15-langs Q1 A, Q2 A, Q3 A);
#   - Windows (every tree): CRAN's layout, Makeconf's R_ARCH is /x64 and
#     its NM_FILTER CRAN's, R_HOME/bin has R.exe and Rscript.exe, and
#     every front-end carries R's UTF-8 manifest; gnuwin32's doc/html/
#     index.html (and the CHANGES.html it links), etc/Rdevga, etc/rgb.txt;
#   - the build tools (every tree): R puts the build-tools group's usr/bin
#     first on PATH, then cmake/bin and R_ZIG_TOOLCHAIN_ENV's build tools
#     (unix: etc/Renviron, and MAKE is make; Windows: etc/Rcmd_environ,
#     with CMAKE_GENERATOR's and CONFIG_SHELL's defaults; B25, b15 ND-D1 a,
#     ND-D4 a), and Windows' Makeconf runs ar, ranlib and
#     the binutils as rzig, each $(BINPREF) name a file beside it, and
#     pkg-config bare (B43; feat-win-zig-binutils);
#   - every OS (a tree that is not a conda env): no file of R's own names
#     the build machine's checkout, the tree's own place, zig's caches,
#     the env or $HOME, R's lazy-load databases and .rds files read
#     uncompressed; the vendored conda libraries that name one are
#     listed, and so are build.zig's verbatim copies of env files that
#     name only $HOME's path (conda-forge's build path);
#   - OpenMP (a tree that is not a conda env): no compile-time file
#     (omp.h, libomp.lib), which is the compilers group's (B22); where
#     Makeconf offers OpenMP, the runtime where the loader finds it (unix
#     lib/libomp; Windows R_HOME/bin/x64/libomp.dll), which makes rzig
#     count the group's openmp/ (B40); where it does not (minimal), no
#     runtime, so rzig leaves openmp/ alone;
#   - OpenMP inside R (every tree): libR (Windows: R.dll) links libomp
#     in slim and full, and not in minimal (build.zig's variant table);
#   - Windows (every tree): grDevices.dll imports the bitmap libraries of
#     its variant (full png, jpeg, tiff; slim png; minimal none); without
#     tcltk (slim, minimal) there is no tcltk.dll, no R_HOME/Tcl and
#     Makeconf's TCLTK_LIBS is empty; Rblas.dll has real exports and no
#     import library (bin/x64/libRblas.dll.a);
#   - every OS (every tree): BLAS and LAPACK export their routines only
#     (b16 T3, T7): libRblas (Rblas.dll, the dispatcher) Rblas.def's
#     names, dsdot_ and r_zig_blas_provider; libRblas-ref (Rblas-ref.dll)
#     the same without r_zig_blas_provider; libRlapack (Rlapack.dll)
#     zigbuild/rspec.zig's rlapack_names; exactly, on macOS too (there
#     zigbuild/tools/macho_exports.zig cuts what zig's link exports,
#     B16-D64, the linker's __mh_dylib_header and ___dso_handle with it);
#   - Windows (a tree that is not a conda env): with tcltk (full), the
#     Tcl/Tk runtime is in R_HOME/Tcl (with Tcl's modules), Makeconf's
#     TCL_VERSION names its DLLs (tcl86t, tk86t), Tcl/Tk's headers (tcl.h,
#     tk.h) are in R_HOME/Tcl/include; and every DLL a PE file in the tree imports is
#     in the tree (its own directory, R_HOME/bin/x64, or R_HOME/Tcl/bin
#     for the Tcl/Tk DLLs) or the system's;
#   - every OS (every tree): etc/r-zig.cmake, a CMake toolchain file that
#     puts R's env and R_ZIG_EXTRA_ENV's first in CMake's searches (on
#     macOS it also leaves out Homebrew's, Fink's and MacPorts'
#     prefixes) and names R's C and C++ compilers for a build that names
#     none, and etc/Renviron (Windows: etc/Rcmd_environ) makes it
#     CMAKE_TOOLCHAIN_FILE's default;
#   - every OS (a tree that is not a conda env): share/licenses/SOURCES
#     (Windows: Library/share/licenses) records every file the tree has
#     from the env, with its package and sha256, and each package's
#     licence texts are beside it (feat-standalone-toolchain B33 a), and
#     so are r-zig's and zig's, what built the binaries (b15 W11);
#   - unix (a tree that is not a conda env): <prefix>/ssl/cacert.pem
#     holds certificates and etc/Renviron names it in R_ZIG_CA_BUNDLE;
#     with fonts (slim, full), <prefix>/etc/fonts holds fonts.conf (no
#     include of conf.d: R's cairo module loads it, patch 0020) and
#     conf.d, and etc/Renviron sets no fontconfig variable; with tcltk
#     (full), Tcl/Tk's script libraries
#     and Tcl's modules are in <prefix>/lib and etc/Renviron points
#     TCL_LIBRARY there; Windows: no fontconfig configuration;
#   - every OS, every variant but minimal: the bundled fonts in
#     <prefix>/fonts/liberation (patch 0021), and in a tree that is not a
#     conda env their licence and (unix) the alias snippet; minimal none;
#   - x86_64 (every OS): no binary of R's own has a VEX or EVEX
#     instruction (AVX, AVX2, FMA, AVX-512, on any register width) or one
#     of SSE3 to SSE4.2, POPCNT, LZCNT, MOVBE, BMI1/2 (macOS: its
#     baseline core2 has SSE3 and SSSE3): R is compiled for the baseline
#     CPU, not the build machine's;
#   - minimal: no binary of R's own links a library the profile excludes
#     (Windows: R's own PE files by name, as bin/x64 also holds conda's
#     DLLs; no winCairo.dll and no tcltk.dll);
#   - linux: no ELF needs a glibc above the floor, 2.17;
#   - unix: etc/ldpaths' LD_LIBRARY_PATH (macOS DYLD_FALLBACK_LIBRARY_PATH)
#     and etc/Renviron's PATH have no empty element, the current
#     directory, with the variable unset, empty or set (SEC-1);
#   - unix: every rpath is relative to its file; none of R's own binaries
#     needs a shared C++ runtime; linux: every DT_NEEDED is a bare name;
#   - macOS: every Mach-O at or below MACOS_MIN; install names relative,
#     dependencies relative or the system's, and only what conda has no
#     copy of from the SDK's /usr/lib;
#   - in a conda env, the binary checks (glibc, rpaths, DT_NEEDED, C++
#     runtime, macOS floor and load commands) read R_HOME's files: the
#     env's other packages are conda-forge's.
# verify-bundle.sh (pixi task verify-package, after package) keeps what
# only a moved, environment-free copy can show, with this tree's archive
# and the three group archives extracted into one directory, a scenario
# after each (the base alone, with the compilers, with the build tools,
# with the extras):
# R runs from the new place under env -i, TLS trust with the shipped CA
# bundle, the CPU its C compiler compiles for (the arch's baseline, every
# OS), and packages compiled with the relocated tree build and load
# under env -i (C++, Fortran, USE_FC_TO_LINK, FLIBS without flang,
# OpenMP, decoy CONDA_PREFIX runs, zig-fc with no flang; Windows: rzig's
# dry runs, the binutils Makeconf names, and OpenMP C and Fortran
# packages loaded with only bin\x64 and System32 on PATH). The archive is
# this tree as it is, so the checks here run once, here. (What runs in
# between leaves the tree as it was: smoke and check only run it,
# contract compiles with a copy, the compile tree (compile-tree.sh), and
# installs into build/testlib-*, pkg-parity runs the base's R in place
# for its no-make install, into its own library, writing nothing under
# $PREFIX [phase3-P3-5, coverage-3], hermetic works on a copy.)
# Shared helpers (rpaths_of, needed_of, cxx_deps, minos_over_floor,
# win_system_dll): verify-helpers.sh; MACOS_MIN, macho_minos, version_gt:
# env.sh.
. "$(dirname "$0")/env.sh"
. "$(dirname "$0")/verify-helpers.sh"

TREE="${1:-$PREFIX}"
command -v cygpath > /dev/null 2>&1 && TREE="$(cygpath -u "$TREE")"
rh="$RH"
test -d "$TREE/$rh" || { echo "error: no R tree at $TREE ($rh missing): run 'pixi run build' first" >&2; exit 1; }
TREE="$(cd "$TREE" && pwd)"
echo "== verifying the installed tree $TREE ($OS/$FLAVOR)"

# The reader needed_of and rpaths_of use (verify-helpers.sh), as
# verify-toolchain.sh checks it: without it they print nothing, and the
# rpath, DT_NEEDED and load command closures below would pass unread
# (b14-review B9); the libomp check would fail with the wrong cause.
case "$OS" in linux) tree_reader=patchelf ;; macos) tree_reader=otool ;; *) tree_reader=llvm-objdump ;; esac
tree_unread=""
if ! command -v "$tree_reader" > /dev/null 2>&1; then
  cannot_check "$tree_reader unavailable; the tree's libraries and rpaths not checked"
  tree_unread=" ($tree_reader unavailable: NOT read)"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# What a tree that is not a conda env carries from the env: the runtime
# data build.zig installs (installEnvRuntime) and the shared libraries
# the build's vendor step copies (vendor.zig). A conda env (<tree>/conda-meta, the conda build's
# prefix) has both from its own packages, and gets neither. On win-64 it
# also has the build-tools group's usr/ in R_HOME/bin/toolchain:
# r-zig-build-tools' pkgconf, which the toolchain build compiles
# (zigbuild/toolchain/pkgconf.zig).
conda_tree=""
if [ -d "$TREE/conda-meta" ]; then conda_tree=1; fi

# The compilers Makeconf names are rzig (feat-no-host-paths F3), one
# binary under every name: compiling runs no shell script of ours. FC is
# rzig's zig-fc (F3c). Windows: AR and RANLIB are rzig's zig-ar.exe and
# zig-ranlib.exe, the LTO block's gcc-ar and gcc-ranlib its gcc-ar.exe
# and gcc-ranlib.exe (B43), and CMake's ar and ranlib, which it looks for
# beside CC, its ar.exe and ranlib.exe; and the binutils, its nm.exe,
# objdump.exe, strip.exe, dlltool.exe, windres.exe and as.exe
# (binutils.zig). The names: rzig_names
# (verify-helpers.sh), which verify-bundle.sh holds the base archive to.
# In a macOS conda env the copies differ in their code signatures alone:
# rattler-build relinks every Mach-O it packages (rzig gets the rpath
# @loader_path/../../.., the same in each copy) and signs each copy ad
# hoc under its own file name, so they are compared unsigned there
# (phase 4's upgrade test on omicron; r-zig-toolchain _8's copies
# differed the same way). A copy codesign declines (unsigned) is
# compared as it is.
same_rzig() {
  if [ -n "$conda_tree" ] && [ "$OS" = macos ]; then
    cp "$1" "$WORK/rzig-a" && cp "$2" "$WORK/rzig-b" || return 1
    /usr/bin/codesign --remove-signature "$WORK/rzig-a" 2> /dev/null || true
    /usr/bin/codesign --remove-signature "$WORK/rzig-b" 2> /dev/null || true
    cmp -s "$WORK/rzig-a" "$WORK/rzig-b"
  else
    cmp -s "$1" "$2"
  fi
}
tc_dir="$rh/bin/toolchain"
tc_names="$(rzig_names)"
for t in $tc_names; do
  f="$TREE/$tc_dir/$t"
  if [ ! -f "$f" ] || [ "$(head -c2 "$f")" = '#!' ] || ! same_rzig "$f" "$TREE/$tc_dir/${tc_names%% *}"; then
    echo "error: $tc_dir/$t is missing, a script, or not the same rzig as the rest" >&2
    exit 1
  fi
done

# No utils/iconvlist on any OS: iconvlist() returns the linked converter's
# own list (HAVE_ICONVLIST, which build.zig requires of every config), and
# the file was the build machine's `iconv -l` (build.zig's
# installStaticTree; b15-hostleaks-small HL1).
if [ -e "$TREE/$rh/library/utils/iconvlist" ]; then
  echo "error: $rh/library/utils/iconvlist is there: R's build writes none (a tree from an older build: build into a clean prefix)" >&2
  exit 1
fi
# And nothing else is there (B19, B30): the toolchain groups' files
# (openmp/, usr/) are the toolchain tree's (zig-toolchain.sh,
# verify-toolchain.sh), whose archives a user extracts beside this tree's.
# A conda env is the exception: on Windows r-zig-build-tools carries usr/
# here (busybox-w32, make, zip and pkgconf; b15 ND-D1 a; build 14's
# r-zig-native-tools' native/ is gone, b14-l4 F27). zig's install never
# removes a file, so a tree built before phase 3 still has the files that
# left it (PHASE3 C25).
# The base's own extra files (base_extra_files: linux's libstdc++ shims
# in libstdcxx-shim/, feat-linux-libstdcxx) are checked by name below.
lo="$(link_object)"
extra_dirs=" $(base_extra_dirs) "
bad=""
while IFS= read -r f; do
  n="${f##*/}"
  if [ -d "$f" ]; then
    if [ -n "$conda_tree" ] && [ "$OS" = windows ]; then
      case "$n" in usr) continue ;; esac
    fi
    case "$extra_dirs" in *" $n "*) continue ;; esac
    bad="$bad $n/"
  else
    case " $tc_names $lo $(base_extra_top) " in *" $n "*) ;; *) bad="$bad $n" ;; esac
  fi
done < <(find "$TREE/$tc_dir" -mindepth 1 -maxdepth 1)
if [ -n "$bad" ]; then
  echo "error: $tc_dir holds more than rzig, its link object and $(base_extra_dirs):$bad (the toolchain groups' files are the toolchain tree's now, and zig's install removes no file, so a tree built before phase 3 keeps them): remove the tree and build again" >&2
  exit 1
fi
# the base's extra files: exactly these in their directories. `|| true`:
# a missing directory fails find, and under set -e and pipefail the
# assignment would end the script before the message below.
for d in $(base_extra_dirs); do
  got="$(cd "$TREE/$tc_dir" && find "$d" -type f 2> /dev/null | LC_ALL=C sort | tr '\n' ' ')" || true
  want="$(printf '%s\n' $(base_extra_files) | grep "^$d/" | LC_ALL=C sort | tr '\n' ' ')" || true
  if [ "$got" != "$want" ]; then
    echo "error: $tc_dir/$d holds '$got', not '$want' (base_extra_files: feat-linux-libstdcxx; b15-langs Q2 A)" >&2
    exit 1
  fi
done
# and the ones directly beside rzig (linux's C++ runtime marker,
# cxx_libcxx.o; b16 T9)
for f in $(base_extra_top); do
  [ -f "$TREE/$tc_dir/$f" ] || { echo "error: $tc_dir/$f is missing (base_extra_files; b16 T9)" >&2; exit 1; }
done
# rzig's link object (zigbuild/tools/rzig/build.zig's linkObject): a
# relocatable object for R's target, which rzig finds beside itself and
# adds to links. Without it rzig warns at each such link and links
# without it (dso_fini.zig, cfguard.zig, clear_cache.zig).
if [ -n "$lo" ]; then
  f="$TREE/$tc_dir/$lo"
  # its first bytes: ELF's magic, or a COFF object's machine for R's arch
  # (IMAGE_FILE_MACHINE_AMD64 or _ARM64, little-endian)
  case "$PLAT" in linux-*) magic=7f454c46 ;; win-64) magic=6486 ;; win-arm64) magic=64aa ;; esac
  if [ ! -f "$f" ] || [ "$(od -An -tx1 -N$((${#magic} / 2)) "$f" | tr -d ' \n')" != "$magic" ]; then
    echo "error: $tc_dir/$lo is missing or not an object for R's target (feat-r-home-link-objects)" >&2
    exit 1
  fi
fi
extra_files="$(base_extra_files)"
extra_what="the libstdc++ shims"
echo "== compilers verified: $tc_dir/{${tc_names// /,}} are rzig${lo:+, $tc_dir/$lo is its link object}${extra_files:+, $tc_dir/{${extra_files// /,}\} $extra_what}, and nothing else is there"

# R's target, named on every command rzig runs, every OS
# (zigbuild/tools/rzig/target.zig; chore-release-11 finding 29): rzig
# never leaves the target to the zig or the flang it finds, whose native
# one is the platform its binary was built for (an x64 zig from an
# emulated win-64 env compiled for x64 against an arm64 R). The dry runs
# (RZIG_PRINT_ARGV: nothing runs) of a C compile, a C++ link and, on
# Windows, as.exe give zig `-target <R's>`, and a Fortran compile gives
# flang `--target=<flang-zig's default triple for R's platform>`. Each
# runs the tree's own copy; zig-fc's needs a flang (the env's).
case "$PLAT" in
  linux-64) want_t=x86_64-linux-gnu.2.17; want_ft=x86_64-conda-linux-gnu ;;
  linux-aarch64) want_t=aarch64-linux-gnu.2.17; want_ft=aarch64-conda-linux-gnu ;;
  osx-64) want_t="x86_64-native.$MACOS_MIN"; want_ft=x86_64-apple-darwin13.4.0 ;;
  osx-arm64) want_t="aarch64-native.$MACOS_MIN"; want_ft=arm64-apple-darwin20.0.0 ;;
  win-64) want_t=x86_64-windows-gnu; want_ft=x86_64-w64-windows-gnu ;;
  win-arm64) want_t=aarch64-windows-gnu; want_ft=aarch64-w64-windows-gnu ;;
  *) echo "error: no target known for platform $PLAT" >&2; exit 1 ;;
esac
# dry_argv <tool> <args...>: the command's words, one per line
dry_argv() { (cd "$WORK" && RZIG_PRINT_ARGV=1 "$TREE/$tc_dir/$1" "${@:2}") | tr -d '\r'; }
# has_target <words>: `-target` then $want_t, once, before any other -target
has_target() { printf '%s\n' "$1" | awk -v t="$want_t" '$0 == "-target" { n++; if (n == 1) { getline v; ok = (v == t) } } END { exit !(ok && n == 1) }'; }
if [ "$OS" = windows ]; then
  t_fc=zig-fc.exe
  calls=("gcc.exe -O2 -c a.c -o a.o" "g++.exe -shared -o p.dll a.o" "as.exe -o a.o a.s")
else
  t_fc=zig-fc
  calls=("zig-cc -O2 -c a.c -o a.o" "zig-cxx -shared -o p.so a.o")
fi
for c in "${calls[@]}"; do
  # shellcheck disable=SC2086
  argv="$(dry_argv $c)" || { echo "error: the dry run of $c failed" >&2; exit 1; }
  has_target "$argv" || { printf '%s\n' "$argv" >&2; echo "error: $c does not give zig -target $want_t, R's target, once (target.zig; finding 29)" >&2; exit 1; }
done
argv="$(dry_argv "$t_fc" -O2 -c a.f90 -o a.o)" || { echo "error: the dry run of $t_fc -c a.f90 failed (no flang on PATH?)" >&2; exit 1; }
printf '%s\n' "$argv" | sed -n 2p | grep -qxF -- "--target=$want_ft" ||
  { printf '%s\n' "$argv" >&2; echo "error: $t_fc -c a.f90 does not give flang --target=$want_ft, R's target, first (target.zig; finding 29)" >&2; exit 1; }
echo "== R's target verified: zig -target $want_t (${calls[*]%% *}), flang --target=$want_ft ($t_fc)"

# rzig build's zig build roots for tier 2 (feat-zig-pkg-build; tier 1
# runs no zig build, feat-tier1-engine), beside the compilers
for f in build_t2.zig rpkg.zig; do
  if [ ! -f "$TREE/$rh/share/zig/rpkg/$f" ]; then
    echo "error: $rh/share/zig/rpkg/$f is missing" >&2
    exit 1
  fi
done
echo "== rzig build roots verified: $rh/share/zig/rpkg/{build_t2.zig,rpkg.zig}"

# Makeconf names no build path (feat-no-host-paths F1.5): build.zig writes
# the environment as $(R_HOME)/../.., FLIBS as -lflang_rt.runtime and no
# rpath, and nothing edits the file afterwards. Comment lines count.
# CPPFLAGS and LDFLAGS are empty (F3b): the compilers, rzig, add the
# environment's -I and -L (and a conda env's rpath) themselves. FC is
# rzig's zig-fc (F3c), which runs the flang rzig finds (the toolchain's
# flang/, the environment's bin, PATH).
if [ "$OS" = windows ]; then mk="$TREE/$rh/etc/x64/Makeconf"; else mk="$TREE/$rh/etc/Makeconf"; fi
bad=""
# Windows: ROOT and TREE are env.sh's /c/... form; PIXI_PROJECT_ROOT is the
# native one, and a leak is written C:\... or C:/... (any drive-letter
# case). The tree's own place counts too (it may sit outside ROOT).
own=("$TREE" "$(cd "$TREE" && pwd -P)")
[ "$OS" = windows ] && own+=("$(cygpath -w "$TREE")")
for p in "$ROOT" "${PIXI_PROJECT_ROOT:-}" "${CONDA_PREFIX:-}" "${own[@]}"; do
  [ -n "$p" ] || continue
  for q in "$p" "$(printf '%s' "$p" | tr '\\' /)"; do
    case "$bad " in *" $q "*) continue ;; esac   # (named once)
    if grep -qiF -- "$q" "$mk"; then bad="$bad $q"; fi
  done
done
if grep -q -- '-rpath' "$mk"; then bad="$bad -rpath"; fi
grep -q '^FLIBS = .*-lflang_rt\.runtime' "$mk" || bad="$bad FLIBS"
# (on Windows inside the template's USE_LLVM else branch, indented)
grep -Eq '^ *FC = \$\(R_HOME\)/bin/toolchain/zig-fc *'$'\r''?$' "$mk" || bad="$bad FC-not-zig-fc"
# unix: make's $(TAR) is tar when etc/Renviron's TAR is internal
# (build.zig's makeconf_tar; b15-langs M1)
if [ "$OS" != windows ]; then
  { grep -qxF 'ifeq ($(TAR),internal)' "$mk" && grep -qxF 'TAR = tar' "$mk"; } || bad="$bad TAR-rule"
fi
for v in CPPFLAGS LDFLAGS; do
  # (the x64 Makeconf has CRLF line ends)
  grep -Eq "^$v = *"$'\r'"?\$" "$mk" || bad="$bad $v-not-empty"
  if [ "$OS" != windows ] && grep -Eq "'$v=" "$mk"; then bad="$bad $v-in-configure-line"; fi
done
# LIBS (R CMD config --ldflags) names the C library's own libraries
# alone (b15-wheel W1, F46): a front end links -lR, and libR names the
# rest itself; the tree holds those under their soname only.
libs="$(sed -n 's/\r$//; s/^LIBS = *//p' "$mk")"
for w in $libs; do
  case "$w" in -lm | -ldl | -lrt | -lpthread) ;; *) bad="$bad LIBS:$w" ;; esac
done
if [ -n "$bad" ]; then
  echo "error: ${mk#$TREE/} names build paths or lacks the relative forms:$bad" >&2
  exit 1
fi
echo "== Makeconf verified: no build path, no rpath, CPPFLAGS and LDFLAGS empty, FLIBS = -lflang_rt.runtime, FC = zig-fc, LIBS = ${libs:-(empty)}"

# A file's line, compared whole with its CR dropped: R's Windows files
# have CRLF ends, and so does a checkout with autocrlf (C20). (Not grep
# -q, which may exit before tr has written everything, and tr's SIGPIPE
# would then fail the pipeline, pipefail.)
has_line() { tr -d '\r' < "$1" | grep -xF -- "$2" > /dev/null; }

# Windows: CRAN's layout, which packages build against (stress round 1).
# Makeconf's R_ARCH is /x64, so $(R_HOME)/bin$(R_ARCH)/Rterm.exe and
# lib$(R_ARCH) name the arch directories. R_HOME/bin has R.exe and
# Rscript.exe (build.zig's winRfe: they start bin/x64's), which packages
# run as ${R_HOME}/bin/R and ${R_HOME}/bin/Rscript. Makeconf's NM_FILTER
# is CRAN's, which gnuwin32's fixed/Makefile writes and build.zig
# substitutes: winshlib.mk's .def then leaves out the compiler's
# .refptr. and .weak. names, so a package DLL exports what CRAN's does
# (PR #25 review records-REC-3). Each front-end embeds R's manifest
# (build.zig's winManifest), whose activeCodePage UTF-8 lets R start
# under a path outside the system's code page; a manifest resource is
# its file's bytes, so a byte search finds it.
if [ "$OS" = windows ]; then
  bad=""
  grep -Eq '^R_ARCH = /x64 *'$'\r''?$' "$mk" || bad="$bad R_ARCH-not-/x64"
  has_line "$mk" "NM_FILTER = | \$(SED) -e '/[.]refptr[.]/d' -e '/[.]weak[.]/d'" || bad="$bad NM_FILTER-not-CRAN"
  for f in R.exe Rscript.exe; do
    [ "$(head -c2 "$TREE/$rh/bin/$f" 2>/dev/null)" = MZ ] || bad="$bad bin/$f(missing, or no PE file)"
  done
  for f in bin/R.exe bin/Rscript.exe bin/x64/R.exe bin/x64/Rcmd.exe bin/x64/Rscript.exe bin/x64/Rterm.exe; do
    grep -aq '<activeCodePage [^>]*>UTF-8</activeCodePage>' "$TREE/$rh/$f" 2>/dev/null || bad="$bad $f(no UTF-8 manifest)"
  done
  # gnuwin32's fixed/Makefile: html/rwin.html as doc/html/index.html
  # (help.start() opens it) and the html/CHANGES.html it links (doc/
  # Makefile.win), etc/'s Rdevga (the windows() device's fonts) and
  # rgb.txt (chore-review-consistency B3)
  for f in doc/html/index.html doc/html/CHANGES.html etc/Rdevga etc/rgb.txt; do
    [ -s "$TREE/$rh/$f" ] || bad="$bad $f(missing)"
  done
  if [ -n "$bad" ]; then
    echo "error: $rh lacks CRAN's layout:$bad" >&2
    exit 1
  fi
  echo "== CRAN's layout verified: Makeconf's R_ARCH = /x64 and NM_FILTER, $rh/bin/{R,Rscript}.exe, the front-ends' UTF-8 manifest, doc/html/{index,CHANGES}.html, etc/{Rdevga,rgb.txt}"
fi

# The build tools (feat-standalone-toolchain B24, B25, B43), every tree:
# the conda packages carry the same files (B41). R puts the build-tools
# group's usr/bin first on PATH, where a missing directory is harmless
# (B25 a): unix etc/Renviron prepends it (R reads the file at startup,
# and bin/Rcmd sources it and exports what it sets, patch 0008), and MAKE
# is make for every flavor; Windows etc/Rcmd_environ through R's own
# installer line, with that directory in Rtools' place by a helper
# variable (Renviron.c expands a default only when it is a whole ${...}
# term), bin/toolchain last (gcc and ar by name, as Rtools' compiler dir;
# b16, B16-D57) and BB_OVERRIDE_APPLETS's ";ar" (busybox's sh runs
# bin/toolchain's ar.exe, not its applet; B16-D57b). Windows' Makeconf runs ar and ranlib as rzig, in its LTO block
# too (gcc-ar, gcc-ranlib; its gcc-nm names a file that does not ship,
# B43-2), names the binutils through BINPREF, rzig's names beside it
# (binutils.zig; objdump without .exe, which R CMD check adds:
# sotools.R), every $(BINPREF) name a file there but the LTO block's
# gcc-nm, none through LLVMPREF, and pkg-config bare, found on PATH
# (B43-3); Rcmd_environ's RC and UserNM, for CMake and R CMD check, are
# the same windres and nm. The lines are the vendored
# Makeconf.win's and build.zig's (rcmdEnviron, finalRenviron), as PHASE3
# sections 5 and 6 give them, each compared whole with its CR dropped
# (has_line, above).
bad=""
if [ "$OS" = windows ]; then
  for l in 'AR = $(BINPREF)zig-ar.exe' 'RANLIB = $(BINPREF)zig-ranlib.exe' \
    'NM = $(BINPREF)nm.exe' 'DLLTOOL = $(BINPREF)dlltool.exe $(DT_ARCH)' \
    'RESCOMP = $(BINPREF)windres.exe $(RC_ARCH)' \
    'OBJDUMP = $(BINPREF)objdump' 'STRIP_SHARED_LIB = $(BINPREF)strip.exe --strip-unneeded' \
    'STRIP_STATIC_LIB = $(BINPREF)strip.exe --strip-debug' 'PKG_CONFIG = pkg-config' \
    '  AR = $(BINPREF)gcc-ar' '  NM = $(BINPREF)gcc-nm' '  RANLIB = $(BINPREF)gcc-ranlib'; do
    has_line "$mk" "$l" || bad="$bad
  ${mk#$TREE/} lacks: $l"
  done
  # every name through BINPREF is a file beside rzig (objdump and the LTO
  # block's names without .exe), but gcc-nm, which does not ship (B43-2),
  # and flang, upstream's FC in its USE_LLVM block, which R never takes
  # (FC is zig-fc); nothing through LLVMPREF
  while IFS= read -r t; do
    case "$t" in gcc-nm|gcc-nm.exe|flang) continue ;; esac
    f="$TREE/$rh/bin/toolchain/${t%.exe}.exe"
    [ -f "$f" ] || bad="$bad
  ${mk#$TREE/} names \$(BINPREF)$t, and $rh/bin/toolchain has no ${t%.exe}.exe"
  done < <(tr -d '\r' < "$mk" | grep -v '^ *#' | grep -oE '\$\(BINPREF\)[A-Za-z0-9_.+-]+' | sed 's/^\$(BINPREF)//' | sort -u)
  grep -n 'LLVMPREF)[a-z]' "$mk" | grep -v '^[0-9]*: *#' > "$WORK/llvmpref.txt" || true
  while IFS= read -r l; do
    bad="$bad
  ${mk#$TREE/} names a tool through LLVMPREF: $l"
  done < "$WORK/llvmpref.txt"
  # zig-libs (libs-zig-pixi's zig-* packages): R's triple's directory
  zl_triple=x86_64-windows-gnu
  [ "$PLAT" = win-arm64 ] && zl_triple=aarch64-windows-gnu
  for l in 'R_ZIG_ENV_ROOT=${R_HOME}/../../..' \
    'R_ZIG_TOOLCHAIN_ROOT="${R_ZIG_TOOLCHAIN_ENV:-${R_ZIG_ENV_ROOT}}"' \
    'R_ZIG_TOOLS_PATH="${R_HOME}/bin/toolchain/usr/bin;${R_HOME}/bin/toolchain/cmake/bin;${R_ZIG_TOOLCHAIN_ROOT}/Library/lib/R/bin/toolchain/usr/bin;${R_HOME}/bin/toolchain"' \
    'PATH="${R_CUSTOM_TOOLS_PATH:-${R_ZIG_TOOLS_PATH}};${R_ZIG_LIBS}/bin;${PATH}/"' \
    'BB_OVERRIDE_APPLETS="${BB_OVERRIDE_APPLETS};ar"' \
    'CMAKE_GENERATOR="${CMAKE_GENERATOR-Unix Makefiles}"' 'CONFIG_SHELL="${CONFIG_SHELL-sh}"' \
    'R_ZIG_RC=${R_HOME}/bin/toolchain/windres.exe' \
    'R_ZIG_NM=${R_HOME}/bin/toolchain/nm.exe' \
    'R_ZIG_PKG_CONFIG_PATH=${R_HOME}/../../lib/pkgconfig;${R_HOME}/../../share/pkgconfig' \
    "R_ZIG_LIBS=\${R_HOME}/../../zig-libs/$zl_triple" \
    'PKG_CONFIG_PATH="${R_ZIG_LIBS}/lib/pkgconfig;${PKG_CONFIG_PATH-${R_ZIG_PKG_CONFIG_PATH}}"' \
    'R_ZIG_PKG_CONFIG_LIBDIR=${R_ZIG_LIBS}/lib/pkgconfig;${R_ZIG_PKG_CONFIG_PATH}' \
    'PKG_CONFIG_LIBDIR="${PKG_CONFIG_LIBDIR-${R_ZIG_PKG_CONFIG_LIBDIR}}"' \
    'R_TOOLS_SOFT="${R_TOOLS_SOFT-${R_ZIG_LIBS}}"' \
    'LOCAL_SOFT="${LOCAL_SOFT-${R_ZIG_LIBS}}"' \
    'UserNM="${UserNM-${R_ZIG_NM}}"' 'RC="${RC-${R_ZIG_RC}}"' \
    'R_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake' \
    'CMAKE_TOOLCHAIN_FILE="${CMAKE_TOOLCHAIN_FILE-${R_ZIG_CMAKE_TOOLCHAIN_FILE}}"' \
    'R_ZIG_CONFIG_SITE=${R_HOME}/etc/config.site' \
    'CONFIG_SITE="${CONFIG_SITE-${R_ZIG_CONFIG_SITE}}"' 'PATH_SEPARATOR="${PATH_SEPARATOR-;}"'; do
    has_line "$TREE/$rh/etc/Rcmd_environ" "$l" || bad="$bad
  $rh/etc/Rcmd_environ lacks: $l"
  done
  # no variable of r-zig's whose unset value Renviron.c expands to "" in a
  # path (a bare ${R_ZIG_TOOLCHAIN_ENV} made /Library/usr/bin, a directory
  # at the drive's root; chore-review-consistency B2)
  if tr -d '\r' < "$TREE/$rh/etc/Rcmd_environ" | grep -E '^[^#]*[$][{]R_ZIG_TOOLCHAIN_ENV[}]' > /dev/null; then
    bad="$bad
  $rh/etc/Rcmd_environ names \${R_ZIG_TOOLCHAIN_ENV} without a default"
  fi
  # CMake's toolchain file (build.zig's cmakeToolchain, chore-release-11
  # finding 28): R_ZIG_EXTRA_ENV's Library first in CMake's searches
  has_line "$TREE/$rh/etc/r-zig.cmake" '  list(APPEND CMAKE_SYSTEM_PREFIX_PATH "${_r_zig_env}/Library")' ||
    bad="$bad
  $rh/etc/r-zig.cmake is missing or does not add R_ZIG_EXTRA_ENV's Library"
  # and each environment's zig-libs on CMAKE_PREFIX_PATH, before PATH's
  # prefixes (libs-zig-pixi DESIGN 7, item 3; feat-zig-libs finding 14)
  has_line "$TREE/$rh/etc/r-zig.cmake" "  list(APPEND CMAKE_PREFIX_PATH \"\${_r_zig_env}/zig-libs/$zl_triple\")" ||
    bad="$bad
  $rh/etc/r-zig.cmake does not add R's env's zig-libs/$zl_triple"
  # autoconf's site file (b17, ND-8): the build type for this arch, lld
  # as a GNU ld and the toolchain's ar unless set
  case "$PLAT" in win-arm64) sb=aarch64-w64-mingw32 ;; *) sb=x86_64-w64-mingw32 ;; esac
  for l in 'ac_executable_extensions=.exe' "test -n \"\$build_alias\" || ac_cv_build=$sb" \
    'lt_cv_prog_gnu_ld=yes' 'test -n "$AR" || AR="$R_HOME/bin/toolchain/ar.exe"'; do
    has_line "$TREE/$rh/etc/config.site" "$l" || bad="$bad
  $rh/etc/config.site lacks: $l"
  done
  has_line "$TREE/$rh/etc/r-zig.cmake" "    list(APPEND CMAKE_PREFIX_PATH \"\${_r_zig_env}/Library/zig-libs/$zl_triple\")" ||
    bad="$bad
  $rh/etc/r-zig.cmake does not add R_ZIG_EXTRA_ENV's zig-libs/$zl_triple"
  # R's own env's zig-libs first on that list, as rzig's -L
  zl_own=$(tr -d '\r' < "$TREE/$rh/etc/r-zig.cmake" | grep -nF -- "/zig-libs/$zl_triple\")" | head -1)
  case "$zl_own" in *'${_r_zig_env}/zig-libs/'*) ;; *) bad="$bad
  $rh/etc/r-zig.cmake adds R_ZIG_EXTRA_ENV's zig-libs before R's own env's" ;; esac
  # and R's compilers for a build that names none (b15-stress F25)
  { has_line "$TREE/$rh/etc/r-zig.cmake" '  set(CMAKE_C_COMPILER "${_r_zig_tc}/gcc.exe")' &&
    has_line "$TREE/$rh/etc/r-zig.cmake" '  set(CMAKE_CXX_COMPILER "${_r_zig_tc}/g++.exe")' &&
    [ -f "$TREE/$rh/bin/toolchain/gcc.exe" ] && [ -f "$TREE/$rh/bin/toolchain/g++.exe" ]; } || bad="$bad
  $rh/etc/r-zig.cmake does not name R's gcc.exe and g++.exe for a build that names no compiler"
else
  for l in 'R_ZIG_ENV_ROOT=${R_HOME}/../..' 'R_ZIG_TOOLCHAIN_ROOT=${R_ZIG_TOOLCHAIN_ENV:-${R_ZIG_ENV_ROOT}}' \
    'R_ZIG_TOOLS_BIN=${R_HOME}/bin/toolchain/usr/bin' \
    'PATH=${R_HOME}/bin/toolchain/usr/bin:${R_HOME}/bin/toolchain/cmake/bin:${R_ZIG_TOOLCHAIN_ROOT}/lib/R/bin/toolchain/usr/bin:${PATH:-${R_ZIG_TOOLS_BIN}}' \
    "MAKE=\${MAKE-'make'}"; do
    has_line "$TREE/$rh/etc/Renviron" "$l" || bad="$bad
  $rh/etc/Renviron lacks: $l"
  done
  # zig-libs (b16 T9, B16-D49, B16-D56): etc/Rcmd_environ, which bin/Rcmd
  # sources for every R CMD and plain R sessions never read, gives R CMD
  # R_ZIG_LIBS, zig-libs' .pc files first, unless R_ZIG_ENV_LIBS is on,
  # and its bin (tools: xz), then
  # R_ZIG_EXTRA_ENV's, after R's own tools (etc/Renviron's) and before the
  # rest of PATH, also under the switch (wave 17, M2 b, D2; as Windows'),
  # each only when the directory exists; the *-config shims last;
  # etc/Renviron sets none of it (R-D62/R-D63)
  case "$PLAT" in
    linux-64) zl_triple=x86_64-linux-gnu ;;
    linux-aarch64) zl_triple=aarch64-linux-gnu ;;
    osx-64) zl_triple=x86_64-macos ;;
    osx-arm64) zl_triple=aarch64-macos ;;
  esac
  rce="$TREE/$rh/etc/Rcmd_environ"
  rz_for='for _rz_v in "${R_ZIG_ENV_LIBS}"; do'
  for l in "R_ZIG_LIBS=\"\${R_HOME}/../../zig-libs/$zl_triple\"" '_rz_on=' "$rz_for" \
    '  case "${_rz_v}" in 1|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]) _rz_on=1 ;; esac' 'done' \
    'if test -z "${_rz_on}" && test -d "${R_ZIG_LIBS}/lib/pkgconfig"; then' \
    '  PKG_CONFIG_PATH="${R_ZIG_LIBS}/lib/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"' '  export PKG_CONFIG_PATH' \
    "_rz_x=\"\${R_ZIG_EXTRA_ENV:+\${R_ZIG_EXTRA_ENV}/zig-libs/$zl_triple/lib/pkgconfig}\"" \
    'if test -z "${_rz_on}" && test -n "${_rz_x}" && test -d "${_rz_x}"; then' \
    'if test -n "${_rz_on}" && test -x "${R_HOME}/bin/toolchain/rzig"; then' \
    '  _rz_x=$("${R_HOME}/bin/toolchain/rzig" zlib-pc 2>/dev/null)' \
    '    case ":${PKG_CONFIG_PATH}:" in *":${_rz_x}:"*) ;; *) PKG_CONFIG_PATH="${_rz_x}${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"; export PKG_CONFIG_PATH ;; esac' \
    "for _rz_x in \"\${R_ZIG_LIBS}/bin\" \"\${R_ZIG_EXTRA_ENV:+\${R_ZIG_EXTRA_ENV}/zig-libs/$zl_triple/bin}\"; do" \
    '_rz_t="${R_HOME}/bin/toolchain/usr/bin:${R_HOME}/bin/toolchain/cmake/bin:${R_ZIG_TOOLCHAIN_ROOT}/lib/R/bin/toolchain/usr/bin"' \
    '    "") PATH="${_rz_b%:}" ;;' '    "${_rz_t}") PATH="${_rz_t}:${_rz_b%:}" ;;' \
    '    "${_rz_t}:"*) PATH="${_rz_t}:${_rz_b}${PATH#"${_rz_t}:"}" ;;' '    *) PATH="${_rz_b}${PATH}" ;;' \
    'if test -z "${_rz_on}" && test -d "${R_HOME}/share/zig-config"; then' '  PATH="${PATH:+${PATH}:}${R_HOME}/share/zig-config"' \
    'unset _rz_on _rz_v _rz_x _rz_b _rz_t' 'export R_ZIG_LIBS'; do
    has_line "$rce" "$l" || bad="$bad
  $rh/etc/Rcmd_environ lacks: $l"
  done
  for sh_ in sh dash bash; do
    command -v "$sh_" > /dev/null 2>&1 || continue
    "$sh_" -n "$rce" 2> /dev/null || bad="$bad
  $rh/etc/Rcmd_environ is not valid $sh_"
  done
  grep -qxF '  . "${R_HOME}/etc${R_ARCH}/Rcmd_environ"' "$TREE/$rh/bin/Rcmd" || bad="$bad
  $rh/bin/Rcmd does not source etc/Rcmd_environ (patch 0008)"
  if grep -E '^(R_ZIG_LIBS|PKG_CONFIG_PATH|PKG_CONFIG_LIBDIR)=' "$TREE/$rh/etc/Renviron" > /dev/null; then
    bad="$bad
  $rh/etc/Renviron sets zig-libs' variables (R's sessions must not get them): $(grep -E '^(R_ZIG_LIBS|PKG_CONFIG_PATH|PKG_CONFIG_LIBDIR)=' "$TREE/$rh/etc/Renviron" | tr '\n' ' ')"
  fi
  # what it gives R CMD, the switch off and on (sh, as bin/Rcmd): with
  # zig-libs' directories (a scratch R_HOME beside them), and without
  # them, where R CMD's environment stays as it was (review finding 3)
  rz_sh="$(command -v sh)"
  rz_d="$(mktemp -d)"
  mkdir -p "$rz_d/lib/R" "$rz_d/zig-libs/$zl_triple/lib/pkgconfig" "$rz_d/zig-libs/$zl_triple/bin"
  rz_z="$rz_d/lib/R/../../zig-libs/$zl_triple"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p PKG_CONFIG_PATH=/pc "$rz_sh" -c '. "$1"; echo "$R_ZIG_LIBS|$PKG_CONFIG_PATH|$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_z|$rz_z/lib/pkgconfig:/pc|$rz_z/bin:/p" ] || bad="$bad
  $rh/etc/Rcmd_environ gives R CMD '$rz_got'"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p R_ZIG_ENV_LIBS=True "$rz_sh" -c '. "$1"; echo "$R_ZIG_LIBS|${PKG_CONFIG_PATH-unset}|$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_z|unset|/p" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_ENV_LIBS=True gives R CMD '$rz_got'"
  # R_ZIG_EXTRA_ENV's zig-libs .pc files after R's own (wave 17: the
  # compile tree, whose R_HOME has no zig-libs beside it), once
  mkdir -p "$rz_d/x/zig-libs/$zl_triple/lib/pkgconfig"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p PKG_CONFIG_PATH=/pc R_ZIG_EXTRA_ENV="$rz_d/x" "$rz_sh" -c '. "$1"; . "$1"; echo "$PKG_CONFIG_PATH"' sh "$rce")
  [ "$rz_got" = "$rz_z/lib/pkgconfig:$rz_z/lib/pkgconfig:/pc:$rz_d/x/zig-libs/$zl_triple/lib/pkgconfig" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_EXTRA_ENV gives R CMD '$rz_got'"
  rz_got=$(env -i R_HOME=/R PATH=/p R_ZIG_EXTRA_ENV="$rz_d/x" "$rz_sh" -c '. "$1"; echo "${PKG_CONFIG_PATH-unset}"' sh "$rce")
  [ "$rz_got" = "$rz_d/x/zig-libs/$zl_triple/lib/pkgconfig" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_EXTRA_ENV and no zig-libs of R's own gives R CMD '$rz_got'"
  rz_got=$(env -i R_HOME=/R PATH=/p R_ZIG_EXTRA_ENV="$rz_d/x" R_ZIG_ENV_LIBS=1 "$rz_sh" -c '. "$1"; echo "${PKG_CONFIG_PATH-unset}"' sh "$rce")
  [ "$rz_got" = unset ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_EXTRA_ENV and R_ZIG_ENV_LIBS=1 gives R CMD '$rz_got'"
  # and its tools, once, before the rest of PATH (M2 b, D2); not under
  # the switch, whose tools are the environments' (w18 M1 F3: protoc)
  mkdir -p "$rz_d/x/zig-libs/$zl_triple/bin"
  rz_got=$(env -i R_HOME=/R PATH=/p R_ZIG_EXTRA_ENV="$rz_d/x" "$rz_sh" -c '. "$1"; . "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_d/x/zig-libs/$zl_triple/bin:/p" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_EXTRA_ENV's zig-libs bin gives R CMD PATH '$rz_got'"
  rz_got=$(env -i R_HOME=/R PATH=/p R_ZIG_EXTRA_ENV="$rz_d/x" R_ZIG_ENV_LIBS=1 "$rz_sh" -c '. "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "/p" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_EXTRA_ENV's zig-libs bin and R_ZIG_ENV_LIBS=1 gives R CMD PATH '$rz_got'"
  # after etc/Renviron's tools: R's own tools, R's env's zig-libs bin,
  # R_ZIG_EXTRA_ENV's, the rest (as Windows' Rcmd_environ)
  rz_t="$rz_d/lib/R/bin/toolchain/usr/bin:$rz_d/lib/R/bin/toolchain/cmake/bin:/T/lib/R/bin/toolchain/usr/bin"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" R_ZIG_TOOLCHAIN_ROOT=/T PATH="$rz_t:/p" R_ZIG_EXTRA_ENV="$rz_d/x" "$rz_sh" -c '. "$1"; . "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_t:$rz_z/bin:$rz_d/x/zig-libs/$zl_triple/bin:/p" ] || bad="$bad
  $rh/etc/Rcmd_environ after etc/Renviron's tools gives R CMD PATH '$rz_got'"
  # PATH that is the tools alone, and an empty PATH: no empty element
  # (SEC-1)
  rz_got=$(env -i R_HOME="$rz_d/lib/R" R_ZIG_TOOLCHAIN_ROOT=/T PATH="$rz_t" R_ZIG_EXTRA_ENV="$rz_d/x" "$rz_sh" -c '. "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_t:$rz_z/bin:$rz_d/x/zig-libs/$zl_triple/bin" ] || bad="$bad
  $rh/etc/Rcmd_environ with PATH = etc/Renviron's tools alone gives R CMD PATH '$rz_got'"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH= "$rz_sh" -c '. "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_z/bin" ] || bad="$bad
  $rh/etc/Rcmd_environ with an empty PATH gives R CMD PATH '$rz_got'"
  rm -rf "$rz_d/x/zig-libs/$zl_triple/bin"
  # the *-config shims (B16-D69): last on R CMD's PATH, not under the switch
  mkdir -p "$rz_d/lib/R/share/zig-config"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p "$rz_sh" -c '. "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "$rz_z/bin:/p:$rz_d/lib/R/share/zig-config" ] || bad="$bad
  $rh/etc/Rcmd_environ with share/zig-config gives R CMD PATH '$rz_got'"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p R_ZIG_ENV_LIBS=yes "$rz_sh" -c '. "$1"; echo "$PATH"' sh "$rce")
  [ "$rz_got" = "/p" ] || bad="$bad
  $rh/etc/Rcmd_environ with share/zig-config and R_ZIG_ENV_LIBS=yes gives R CMD PATH '$rz_got'"
  # the switch on: `rzig zlib-pc`'s directory (zig-zlib's zlib.pc alone)
  # first on PKG_CONFIG_PATH, once; nothing with the switch off (D10)
  mkdir -p "$rz_d/lib/R/bin/toolchain" "$rz_d/zpc"
  printf '#!/bin/sh\n[ "$1" = zlib-pc ] && echo %s\n' "$rz_d/zpc" > "$rz_d/lib/R/bin/toolchain/rzig"
  chmod +x "$rz_d/lib/R/bin/toolchain/rzig"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p PKG_CONFIG_PATH=/pc R_ZIG_ENV_LIBS=1 "$rz_sh" -c '. "$1"; . "$1"; echo "$PKG_CONFIG_PATH"' sh "$rce")
  [ "$rz_got" = "$rz_d/zpc:/pc" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_ENV_LIBS=1 and rzig zlib-pc gives R CMD PKG_CONFIG_PATH '$rz_got'"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p PKG_CONFIG_PATH=/pc "$rz_sh" -c '. "$1"; echo "$PKG_CONFIG_PATH"' sh "$rce")
  case ":$rz_got:" in *":$rz_d/zpc:"*) bad="$bad
  $rh/etc/Rcmd_environ without the switch puts rzig zlib-pc's directory on PKG_CONFIG_PATH: '$rz_got'" ;; esac
  rm -rf "$rz_d/lib/R/bin/toolchain" "$rz_d/zpc"
  # PKG_CONFIG_LIBDIR (w18 M3 a): zig-libs', R's prefix's and
  # R_ZIG_EXTRA_ENV's .pc directories, never the host's; under the switch
  # the environments' alone; a user's own value wins; once
  rz_p="$rz_d/lib/R/../.."
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p "$rz_sh" -c '. "$1"; . "$1"; echo "$PKG_CONFIG_LIBDIR"' sh "$rce")
  [ "$rz_got" = "$rz_z/lib/pkgconfig:$rz_p/lib/pkgconfig:$rz_p/share/pkgconfig" ] || bad="$bad
  $rh/etc/Rcmd_environ gives R CMD PKG_CONFIG_LIBDIR '$rz_got'"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p R_ZIG_EXTRA_ENV=/x "$rz_sh" -c '. "$1"; echo "$PKG_CONFIG_LIBDIR"' sh "$rce")
  [ "$rz_got" = "$rz_z/lib/pkgconfig:/x/zig-libs/$zl_triple/lib/pkgconfig:$rz_p/lib/pkgconfig:$rz_p/share/pkgconfig:/x/lib/pkgconfig:/x/share/pkgconfig" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_EXTRA_ENV gives R CMD PKG_CONFIG_LIBDIR '$rz_got'"
  rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p R_ZIG_EXTRA_ENV=/x R_ZIG_ENV_LIBS=1 "$rz_sh" -c '. "$1"; echo "$PKG_CONFIG_LIBDIR"' sh "$rce")
  [ "$rz_got" = "$rz_p/lib/pkgconfig:$rz_p/share/pkgconfig:/x/lib/pkgconfig:/x/share/pkgconfig" ] || bad="$bad
  $rh/etc/Rcmd_environ with R_ZIG_ENV_LIBS=1 gives R CMD PKG_CONFIG_LIBDIR '$rz_got'"
  for v_ in /usr/lib/x86_64-linux-gnu/pkgconfig ""; do
    rz_got=$(env -i R_HOME="$rz_d/lib/R" PATH=/p PKG_CONFIG_LIBDIR="$v_" "$rz_sh" -c '. "$1"; echo "${PKG_CONFIG_LIBDIR-unset}"' sh "$rce")
    [ "$rz_got" = "$v_" ] || bad="$bad
  $rh/etc/Rcmd_environ replaces the user's PKG_CONFIG_LIBDIR '$v_' with '$rz_got'"
  done
  for n_ in libpng gdal geos xml2 freetype; do
    f_="$TREE/$rh/share/zig-config/$n_-config"
    [ -x "$f_" ] && sh -n "$f_" || bad="$bad
  $rh/share/zig-config/$n_-config missing, not executable or not valid sh"
  done
  # geos-config's GEOS options (w18 M1 F1: sf, terra and lwgeom link
  # --clibs; --static-clibs, --includes) and gdal-config's --dep-libs,
  # answered from pkg-config (a stand-in here)
  printf '#!/bin/sh\ncase "$1" in --exists) exit 0 ;; --libs) echo "-lgeos_c -lgeos" ;; --variable=includedir) echo /inc ;; *) echo other ;; esac\n' > "$rz_d/pc"
  chmod +x "$rz_d/pc"
  rz_got=$(PKG_CONFIG="$rz_d/pc" "$TREE/$rh/share/zig-config/geos-config" --clibs --static-clibs --includes 2>&1)
  [ "$rz_got" = "-lgeos_c -lgeos -lgeos_c -lgeos /inc" ] || bad="$bad
  $rh/share/zig-config/geos-config --clibs --static-clibs --includes gives '$rz_got'"
  rz_got=$(PKG_CONFIG="$rz_d/pc" "$TREE/$rh/share/zig-config/gdal-config" --dep-libs 2>&1)
  [ "$rz_got" = "-lgeos_c -lgeos" ] || bad="$bad
  $rh/share/zig-config/gdal-config --dep-libs gives '$rz_got'"
  rm -rf "$rz_d"
  rz_got=$(env -i R_HOME=/R PATH=/p PKG_CONFIG_PATH=/pc "$rz_sh" -c '. "$1"; echo "$R_ZIG_LIBS|$PKG_CONFIG_PATH|$PATH"' sh "$rce")
  [ "$rz_got" = "/R/../../zig-libs/$zl_triple|/pc|/p" ] || bad="$bad
  $rh/etc/Rcmd_environ without zig-libs changes R CMD's PKG_CONFIG_PATH or PATH: '$rz_got'"
  # r-zig.cmake: zig-libs on CMAKE_PREFIX_PATH, R's env's first, unless the switch
  has_line "$TREE/$rh/etc/r-zig.cmake" "  list(APPEND CMAKE_PREFIX_PATH \"\${_r_zig_env}/zig-libs/$zl_triple\")" &&
    has_line "$TREE/$rh/etc/r-zig.cmake" "    list(APPEND CMAKE_PREFIX_PATH \"\${_r_zig_env}/zig-libs/$zl_triple\")" &&
    grep -qF 'if(NOT "$ENV{R_ZIG_ENV_LIBS}" MATCHES "^(1|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss])$"' "$TREE/$rh/etc/r-zig.cmake" || bad="$bad
  $rh/etc/r-zig.cmake does not add the environments' zig-libs/$zl_triple under the R_ZIG_ENV_LIBS switch"
fi
if [ -n "$bad" ]; then
  echo "error: the build tools' lines are not build.zig's:$bad" >&2
  exit 1
fi

# Rust: rzig as cargo's linker and cc-rs's compilers and archiver for
# R's Rust host triples (build.zig's rustEnv; b15-langs Q1 A, Q2 A, Q3
# A), each value R's tool unless R_ZIG_CARGO_LINKER, _CC, _CXX or _AR
# names another: etc/Renviron's lines (Windows: etc/Rcmd_environ's,
# quoted), on macOS R's floor as MACOSX_DEPLOYMENT_TARGET; Windows also
# etc/x64/Makevars.site's CARGO_LINKER; and in a conda env with
# r-zig-build-tools, its usr/bin/dlltool.exe, which rustc runs from
# Rcmd_environ's PATH, is rzig: the toolchain build's (installDlltool;
# backlog N15-17), compiled apart from R's rzig, so the check is its
# --version text, the same as R_HOME/bin/toolchain/dlltool.exe's
# (binutils.zig: rzig and the zig it was built with). A standalone tree
# has none: it is the build-tools archive's (verify-toolchain.sh).
case "$PLAT" in
  linux-64) rts=x86_64_unknown_linux_gnu ;;
  linux-aarch64) rts=aarch64_unknown_linux_gnu ;;
  osx-64) rts=x86_64_apple_darwin ;;
  osx-arm64) rts=aarch64_apple_darwin ;;
  win-64) rts="x86_64_pc_windows_gnu x86_64_pc_windows_gnullvm" ;;
  win-arm64) rts=aarch64_pc_windows_gnullvm ;;
esac
rust_lines() {
  local q="" cc=zig-cc cxx=zig-cxx ar=zig-ar rt RT
  if [ "$OS" = windows ]; then q='"' cc=gcc.exe cxx=g++.exe ar=ar.exe; fi
  printf '%s\n' "R_ZIG_CC=\${R_HOME}/bin/toolchain/$cc" "R_ZIG_CXX=\${R_HOME}/bin/toolchain/$cxx" \
    "R_ZIG_AR=\${R_HOME}/bin/toolchain/$ar"
  for rt in $rts; do
    RT=$(printf '%s' "$rt" | tr '[:lower:]' '[:upper:]')
    printf '%s\n' "CARGO_TARGET_${RT}_LINKER=$q\${R_ZIG_CARGO_LINKER-\${R_ZIG_CC}}$q" \
      "CC_$rt=$q\${R_ZIG_CARGO_CC-\${R_ZIG_CC}}$q" "CXX_$rt=$q\${R_ZIG_CARGO_CXX-\${R_ZIG_CXX}}$q" \
      "AR_$rt=$q\${R_ZIG_CARGO_AR-\${R_ZIG_AR}}$q"
  done
  if [ "$OS" = macos ]; then echo "MACOSX_DEPLOYMENT_TARGET=13.0"; fi
}
file="$TREE/$rh/etc/Renviron"
[ "$OS" = windows ] && file="$TREE/$rh/etc/Rcmd_environ"
bad=$(rust_lines | while IFS= read -r l; do
  has_line "$file" "$l" || printf '\n  %s lacks: %s' "${file#"$TREE/"}" "$l"
done)
if [ "$OS" = windows ]; then
  site="$TREE/$rh/etc/x64/Makevars.site"
  site_line='CARGO_LINKER = $(or $(R_ZIG_CARGO_LINKER),$(R_HOME)/bin/toolchain/gcc.exe)'
  has_line "$site" "$site_line" ||
    bad="$bad
  $rh/etc/x64/Makevars.site lacks: $site_line"
  dlltool_note=""
  if [ -n "$conda_tree" ] && [ -e "$TREE/$tc_dir/usr/bin/dlltool.exe" ]; then
    dt_want="$("$TREE/$tc_dir/dlltool.exe" --version 2> /dev/null | tr -d '\r')" || true
    dt_got="$("$TREE/$tc_dir/usr/bin/dlltool.exe" --version 2> /dev/null | tr -d '\r')" || true
    case "$dt_got" in
      "GNU-compatible dlltool (rzig, "*) [ "$dt_got" = "$dt_want" ] ||
        bad="$bad
  $tc_dir/usr/bin/dlltool.exe --version says '$dt_got', R's rzig '$dt_want'" ;;
      *) bad="$bad
  $tc_dir/usr/bin/dlltool.exe is not rzig: --version says '$dt_got'" ;;
    esac
    dlltool_note=", and $tc_dir/usr/bin/dlltool.exe is rzig ($dt_got)"
  fi
fi
if [ -n "$bad" ]; then
  echo "error: the Rust lines are not build.zig's:$bad" >&2
  exit 1
fi
if [ "$OS" = windows ]; then
  echo "== Rust verified: ${file#"$TREE/"} makes R's C compiler cargo's linker and R's compilers cc-rs's for ${rts// /, } (R_ZIG_CARGO_* name others), etc/x64/Makevars.site sets CARGO_LINKER to gcc.exe (or R_ZIG_CARGO_LINKER)$dlltool_note"
else
  echo "== Rust verified: ${file#"$TREE/"} makes R's C compiler cargo's linker and R's compilers cc-rs's for $rts (R_ZIG_CARGO_* name others)$([ "$OS" = macos ] && echo ", MACOSX_DEPLOYMENT_TARGET=13.0")"
fi
if [ "$OS" = windows ]; then
  echo "== build tools verified: Makeconf's AR, RANLIB and binutils are rzig's names in \$(BINPREF), each a file there, PKG_CONFIG = pkg-config; etc/Rcmd_environ puts bin/toolchain/usr/bin, cmake/bin and R_ZIG_TOOLCHAIN_ENV's build tools first on PATH, bin/toolchain after them, busybox's ar applet yielding to its ar.exe, CMAKE_GENERATOR Unix Makefiles, CONFIG_SHELL sh, and gives PKG_CONFIG_PATH R's env's .pc directories as its default"
else
  echo "== build tools verified: etc/Renviron puts bin/toolchain/usr/bin, cmake/bin and R_ZIG_TOOLCHAIN_ENV's build tools first on PATH, MAKE=\${MAKE-'make'}; etc/Rcmd_environ (every R CMD's, not plain R sessions') puts zig-libs/$zl_triple's .pc files first when there, unless R_ZIG_ENV_LIBS, and its bin (tools) after R's own tools in both modes, the *-config shims last; r-zig.cmake the same"
fi

# unix: no empty element in a search path R sets (SEC-1). The loader
# (glibc's LD_LIBRARY_PATH, dyld's DYLD_FALLBACK_LIBRARY_PATH) and a
# command search (PATH) read one, first, last or "::", as the current
# directory: R started where a library R needs lies loaded it (linux
# since 182d313: "R_HOME/lib:" with LD_LIBRARY_PATH unset).
# etc/ldpaths, as bin/R sources it, with the variable unset, empty and
# set (in the shell: macOS's SIP drops DYLD_* on the way into /bin/sh),
# R_LD_LIBRARY_PATH unset, and set but empty; etc/Renviron, as bin/Rcmd sources it, with
# PATH empty and set (an R session's PATH: verify-bundle.sh).
no_empty_elem() { case ":$1:" in *::*) return 1 ;; esac; }
if [ "$OS" != windows ]; then
  bad=""
  case "$OS" in macos) ldv=DYLD_FALLBACK_LIBRARY_PATH ;; *) ldv=LD_LIBRARY_PATH ;; esac
  rhome="$TREE/$rh"
  for ld in unset empty /r-zig-sec1 rld-empty; do
    case "$ld" in
      unset) set_ld="" want="$rhome/lib" ;;
      empty) set_ld="$ldv=; export $ldv; " want="$rhome/lib" ;;
      # an empty R_LD_LIBRARY_PATH counts as unset (SEC-1, the user's
      # choice: guarded beyond upstream R)
      rld-empty) set_ld="R_LD_LIBRARY_PATH=; $ldv=/r-zig-sec1; export R_LD_LIBRARY_PATH $ldv; " want="$rhome/lib:/r-zig-sec1" ;;
      *) set_ld="$ldv=$ld; export $ldv; " want="$rhome/lib:$ld" ;;
    esac
    got="$(env -i R_HOME="$rhome" /bin/sh -c "$set_ld. \"\$R_HOME/etc/ldpaths\"; printf '%s' \"\${$ldv}\"")"
    { no_empty_elem "$got" && [ "$got" = "$want" ]; } || bad="$bad
  etc/ldpaths with $ldv $ld gives '$got' (want '$want')"
  done
  for p in empty /r-zig-sec1; do
    case "$p" in empty) pv="" want_tail="$rhome/bin/toolchain/usr/bin" ;; *) pv="$p" want_tail="$p" ;; esac
    got="$(env -i PATH="$pv" R_HOME="$rhome" /bin/sh -c '. "$R_HOME/etc/Renviron"; printf "%s" "$PATH"')"
    { no_empty_elem "$got" && [ "${got##*:}" = "$want_tail" ]; } || bad="$bad
  etc/Renviron with PATH $p gives PATH '$got' (want no empty element, last '$want_tail')"
  done
  if [ -n "$bad" ]; then
    echo "error: a search path R sets has an empty element, the current directory (SEC-1):$bad" >&2
    exit 1
  fi
  echo "== search paths verified: etc/ldpaths' $ldv and etc/Renviron's PATH have no empty element with the variable unset, empty or set (SEC-1)"
fi

# No path of the build machine in any file of R's own (feat-no-host-paths
# PLAN.md, Goal 1), in a tree that is not a conda env: the checkout (R's
# source, the build dir and, as env.sh keeps them, zig's caches are in
# it), the tree's own place (the install prefix, when it is not in the
# checkout), zig's caches wherever they are, the env R was built in
# (CONDA_PREFIX), and $HOME; each as it is set and resolved, matched with
# either separator (doubled too), and on Windows also in its drive form
# (C:/... or C:\..., beside MSYS' /c/...) and in any case. CI's paths
# (/home/runner/work/..., D:\a\...) are just more of these. build.zig
# keeps them out of R's files: -ffile-prefix-map for __FILE__ and the
# debug info (filePathFlags), no tools/misc/top.txt, fontconfig's
# configuration without the env's directories (installFontconfig),
# relative paths in the base packages' Rd objects and code databases
# (build.zig's bootstrap). Files are read as bytes, binaries' strings
# included; R's compressed ones (the lazy-load databases, .rds files) as
# the objects they hold, which the tree's R writes out uncompressed. Not
# R's own, and listed, not failed:
#   - what the build's vendor step vendored from the env, recognised as it
#     recognises it (vendored_files, verify-helpers.sh). conda's
#     libraries carry their env's path compiled in (conda's prefix
#     replacement: libcurl's CA file, OpenSSL's directory, fontconfig's
#     configuration, Tcl's script library, ...); they are conda's
#     binaries, not patched, and R overrides the defaults that matter
#     (R_ZIG_CA_BUNDLE, the cairo module's fontconfig configuration,
#     TCL_LIBRARY).
#   - a file build.zig copies from the env as it is (fontconfig's conf.d,
#     Tcl/Tk's script libraries; Windows' Tcl/Tk DLLs), recognised by its
#     bytes (an env file's, under any name), that names $HOME's path and
#     nothing else here: conda-forge's own build path, which is under
#     $HOME when the build machine's user has the name of conda-forge's
#     builder (GitHub's macOS runners run as runner, and conda-forge's
#     macOS make names /Users/runner/miniforge3/conda-bld/...). Such a
#     copy that names the checkout, zig's caches or the env fails: the
#     tree uses these files as they are, so the path would leave the
#     machine with them (fonts.conf's did, before installFontconfig
#     rewrote it). minimal's make and the OpenMP headers left the R tree
#     in phase 3: they are the toolchain tree's (feat-standalone-toolchain
#     B22, B23), and verify-toolchain.sh
#     lists its copies that name a build path the same way (C18).
# A library directly in <prefix>/lib that the env no longer has (unix;
# the build installs only directories there) was left by an earlier
# build's vendor step (a soname bump); it fails, named as such.
if [ -z "$conda_tree" ]; then
  conda_dir="${CONDA_PREFIX:?run through pixi: the env R was built in is CONDA_PREFIX}"
  command -v cygpath > /dev/null 2>&1 && conda_dir="$(cygpath -u "$conda_dir")"
  build_dirs=("$ROOT" "${PIXI_PROJECT_ROOT:-}" "$TREE" "${ZIG_GLOBAL_CACHE_DIR:-}" "${ZIG_LOCAL_CACHE_DIR:-}" "$conda_dir")
  # $HOME, when it names a directory of its own (/home/<user>,
  # /Users/<user>, /c/Users/<user>): "/" or "/root" would also match what
  # names no build machine.
  home_dirs=()
  case "${HOME:-}" in
    /*/[!/]*) home_dirs+=("$HOME") ;;
    *) echo "   note: \$HOME (${HOME:-unset}) is too short to look for" ;;
  esac
  # Windows: MSYS' HOME need not be the user's profile directory.
  if [ "$OS" = windows ] && [ -n "${USERPROFILE:-}" ]; then home_dirs+=("$(cygpath -u "$USERPROFILE")"); fi
  # Each directory in its forms, as one regex (path_forms, path_re:
  # verify-helpers.sh).
  re="$(path_forms "${build_dirs[@]}" "${home_dirs[@]}" | path_re)"
  re_build="$(path_forms "${build_dirs[@]}" | path_re)"
  n_paths="$(path_forms "${build_dirs[@]}" "${home_dirs[@]}" | sort -u | grep -c .)"
  icase=()
  [ "$OS" = windows ] && icase=(-i)
  # The first match in file $1 of ERE $2, with what follows it.
  first_match() {
    grep -aoE "${icase[@]}" -e "($2)[^[:space:][:cntrl:]\"'<>]{0,72}" "$1" | head -1 || true
  }
  # The env file (relative to the env) whose bytes file $1 has, among the
  # env's files of its size; fails when there is none.
  env_copy_of() {
    local size g
    size="$(wc -c < "$1" | tr -d ' ')"
    while IFS= read -r g; do
      if cmp -s "$1" "$g"; then
        printf '%s\n' "${g#"$conda_dir"/}"
        return 0
      fi
    done < <(find "$conda_dir" -type f -size "${size}c" 2> /dev/null)
    return 1
  }
  vendored_files "$TREE" "$conda_dir" > "$WORK/vendored.txt"
  n_vendored=0
  while IFS= read -r f; do
    [ -L "$f" ] || n_vendored=$((n_vendored + 1))
  done < "$WORK/vendored.txt"
  n_all="$(find "$TREE" -type f | wc -l | tr -d ' ')"
  grep -rlaE "${icase[@]}" -e "$re" "$TREE" > "$WORK/named.txt" || true
  # R's compressed files (the lazy-load databases, .rds files), as the
  # objects they hold: the tree's R writes each one out uncompressed
  # under $WORK/serialized (uncompress-r-objects.R), and the same search
  # reads those. (Windows: R takes C:/... paths.)
  r_path() { if [ "$OS" = windows ]; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
  if [ "$OS" = windows ]; then rscript="$TREE/$rh/bin/x64/Rscript.exe"; else rscript="$TREE/$rh/bin/Rscript"; fi
  ser="$WORK/serialized"
  R_DONT_USE_TK=1 "$rscript" --vanilla "$(r_path "$(cd "$(dirname "$0")" && pwd)/uncompress-r-objects.R")" "$(r_path "$TREE/$rh")" "$(r_path "$ser")" ||
    { echo "error: the tree's R could not read its lazy-load databases and .rds files" >&2; exit 1; }
  n_ser="$(find "$ser" -type f | wc -l | tr -d ' ')"
  grep -rlaE "${icase[@]}" -e "$re" "$ser" > "$WORK/named-serialized.txt" || true
  offenders=""; n_bad=0; vendored_named=""; copies_named=""; n_copies=0
  while IFS= read -r f; do
    rel="${f#"$TREE"/}"
    if grep -qxF -- "$f" "$WORK/vendored.txt"; then
      vendored_named="$vendored_named $rel"
      continue
    fi
    what=""
    if [ "$OS" != windows ] && [ "${f%/*}" = "$TREE/lib" ]; then
      what=" (not R's: a library an earlier build vendored, which the env no longer has; remove it, or build a fresh tree)"
    elif src="$(env_copy_of "$f")"; then
      if ! grep -qaE "${icase[@]}" -e "$re_build" "$f"; then
        copies_named="$copies_named
     $rel ($src): $(first_match "$f" "$re")"
        n_copies=$((n_copies + 1))
        continue
      fi
      what=" (build.zig's copy of the env's $src, as it is)"
    elif [ "$OS" = windows ] && [ "${f%/*}" = "$TREE/$rh/bin/x64" ]; then
      what=" (R's own DLL, or one an earlier build vendored that the env no longer has: then remove it)"
    fi
    offenders="$offenders
  $rel$what: $(first_match "$f" "$re")"
    n_bad=$((n_bad + 1))
  done < "$WORK/named.txt"
  while IFS= read -r f; do
    offenders="$offenders
  $rh/${f#"$ser"/} (its objects, uncompressed): $(first_match "$f" "$re")"
    n_bad=$((n_bad + 1))
  done < "$WORK/named-serialized.txt"
  if [ -n "$offenders" ]; then
    echo "error: $n_bad files name the build machine (the checkout, the tree's own place, zig's caches, the env or \$HOME), R's own unless marked, first match each:$offenders" >&2
    exit 1
  fi
  n_vendored_named="$(echo $vendored_named | wc -w | tr -d ' ')"
  echo "== build paths verified: no file of R's own names the checkout, the tree's own place, zig's caches, the env or \$HOME ($((n_all - n_vendored)) files besides the vendored ones, $n_ser of them read uncompressed; $n_paths distinct paths, either separator)"
  echo "   $n_vendored files vendored from the env, $n_vendored_named of them naming one of those paths, compiled in by conda:${vendored_named:- none}"
  if [ "$n_copies" -gt 0 ]; then
    echo "   build.zig's verbatim copies of env files that name only \$HOME's path, conda-forge's build path: $n_copies$copies_named"
  fi
fi

# The tree's records (feat-standalone-toolchain B33 a, PHASE8; written
# by zigbuild/toolchain/build.zig's installBase, which zig-build.sh runs
# after zig build), in a tree that is not a conda env:
# share/licenses/SOURCES (Windows: Library/share/licenses/SOURCES) has a
# `file:` line for every file the tree has from the env, and for no
# other, and each file's sha256 is its line's (the package's), or the
# `changed:` line's under it; every package named there has its licence
# texts in share/licenses/<package>/, and nothing else is there. The
# files, as installBase lists them: the vendored ones (vendored_files,
# links left out: they name a copy), and what build.zig's
# installEnvRuntime installs, unix ssl/ (the CA bundle), etc/fonts/ and
# full's lib/{tcl8.6,tk8.6,tcl8}/, Windows R_HOME/Tcl/{bin,lib,include}/,
# and the bundled fonts' fonts/ (b16 T8, review 1 #3).
# Besides them, what built the tree's binaries and is no file of it (b15
# W11, decision 4 a): SOURCES' blocks with no file: line are r-zig's and
# zig's, r-zig/LICENSE is this repository's LICENSE (rzig and the build),
# and zig/ holds the texts of the zig that built R at their path in zig's
# source: LICENSE (compiler_rt), and of what it links from its lib/,
# libunwind, libc++, libc++abi and the libc start files (glibc's on
# linux, mingw-w64's on Windows).
if [ -z "$conda_tree" ]; then
  if [ "$OS" = windows ]; then
    lic="Library/share/licenses"
    # etc/fonts: winCairo.dll's alias snippet; Library/zig-libs: the
    # env's zig-libs/<triple> for packages (one R on Windows, WIN-2 a)
    env_dirs=("$rh/Tcl/bin" "$rh/Tcl/lib" "$rh/Tcl/include" fonts etc/fonts Library/zig-libs)
  else
    lic="share/licenses"
    env_dirs=(ssl etc/fonts lib/tcl8.6 lib/tk8.6 lib/tcl8 fonts)
    # macOS with NLS (full): the env's libintl.h beside R's headers
    # (build.zig), which packages' `#ifdef ENABLE_NLS #include <libintl.h>`
    # need; linux has glibc's
    if [ "$OS" = macos ] && grep -q '^#define ENABLE_NLS 1' "$TREE/$rh/include/Rconfig.h"; then
      [ -f "$TREE/$rh/include/libintl.h" ] ||
        { echo "error: $rh/include/Rconfig.h has ENABLE_NLS and $rh/include has no libintl.h: a package's #include <libintl.h> fails (build.zig)" >&2; exit 1; }
      env_dirs+=("$rh/include/libintl.h")
    fi
  fi
  [ -f "$TREE/$lic/SOURCES" ] ||
    { echo "error: $lic/SOURCES is missing (zig-build.sh writes it after zig build)" >&2; exit 1; }
  {
    while IFS= read -r f; do
      [ -L "$f" ] || printf '%s\n' "${f#"$TREE"/}"
    done < "$WORK/vendored.txt"
    for d in "${env_dirs[@]}"; do
      if [ -e "$TREE/$d" ]; then (cd "$TREE" && find "$d" -type f); fi
    done
  } | { # r-zig's own fonts.conf (zig-fontconfig: the env has none; build.zig's
        # installWrittenFontconfig) is no file of the env
        if [ -n "${CONDA_PREFIX:-}" ] && [ ! -e "$CONDA_PREFIX/etc/fonts/fonts.conf" ]; then grep -vxF etc/fonts/fonts.conf; else cat; fi; } |
    LC_ALL=C sort > "$WORK/from-env.txt"
  # "<path here> <sha256> <package>" per file line, the changed: line's
  # sha256 when there is one.
  awk '/^package: / {p = $2}
       /^file: / {if (t != "") print t, s, q; t = $4; s = $5; q = p}
       /^changed: / {s = $NF}
       END {if (t != "") print t, s, q}' "$TREE/$lic/SOURCES" | LC_ALL=C sort > "$WORK/records.txt"
  bad=""
  while IFS= read -r f; do bad="$bad
  $f: from the env, no file: line"; done < <(cut -d' ' -f1 "$WORK/records.txt" | LC_ALL=C comm -23 "$WORK/from-env.txt" -)
  while IFS= read -r f; do bad="$bad
  $f: a file: line, not a file from the env here"; done < <(cut -d' ' -f1 "$WORK/records.txt" | LC_ALL=C comm -13 "$WORK/from-env.txt" -)
  while read -r f sha pkg; do
    [ -f "$TREE/$f" ] || continue
    got="$(sha256sum "$TREE/$f" | cut -d' ' -f1)"
    [ "$got" = "$sha" ] || bad="$bad
  $f: sha256 $got, its record says $sha ($pkg)"
  done < "$WORK/records.txt"
  cut -d' ' -f3 "$WORK/records.txt" | LC_ALL=C sort -u > "$WORK/record-pkgs.txt"
  # the zig-libs archives linked into R's binaries (wave 17 F8):
  # "<archive> <binary here> <sha256> <package>" per linked: line
  awk '/^package: / {p = $2}
       /^linked: / {print $2, $4, $5, p}' "$TREE/$lic/SOURCES" | LC_ALL=C sort > "$WORK/linked.txt"
  # what R's build links (build.zig: libR LIBS (LIBINTL is the env's
  # gettext, never a zig-libs archive), internet.so
  # CURL_LIBS, grDevices.so -lz, utils.so -llzma, cairo.so CAIRO_LIBS,
  # -lfontconfig and full's BITMAP_LIBS, tcltk.so TCLTK_LIBS), each -l
  # that names an archive of the env's zig-libs (-licudata: its
  # collation-only libicudata-coll.a when there), from the tree's
  # vendored configuration: every such archive must have its linked:
  # line, and no other may
  : > "$WORK/linked-want.txt"
  if [ "$OS" != windows ]; then
    case "$PLAT" in
      linux-64) zl_t=x86_64-linux-gnu; cfg=linux-x86_64 ;;
      linux-aarch64) zl_t=aarch64-linux-gnu; cfg=linux-arm64 ;;
      osx-64) zl_t=x86_64-macos; cfg=osx-x86_64 ;;
      *) zl_t=aarch64-macos; cfg=osx-arm64 ;;
    esac
    subst="$ROOT/zigbuild/config/$cfg-$VARIANT/subst.txt"
    zl_lib="${CONDA_PREFIX:-}/zig-libs/$zl_t/lib"
    if [ -d "$zl_lib" ] && [ -f "$subst" ]; then
      skey() { sed -n "s/^S\[\"$1\"\]=\"\(.*\)\"\$/\1/p" "$subst"; }
      want_libs() { # <binary here> <link words...>
        local to=$1 w a; shift
        [ -f "$TREE/$to" ] || return 0
        for w in "$@"; do
          case "$w" in -l*) ;; *) continue ;; esac
          a="lib${w#-l}.a"
          if [ "$w" = -licudata ] && [ -f "$zl_lib/libicudata-coll.a" ]; then a=libicudata-coll.a; fi
          if [ -f "$zl_lib/$a" ]; then echo "zig-libs/$zl_t/lib/$a $to"; fi
        done
      }
      ext=so; [ "$OS" = macos ] && ext=dylib
      {
        # shellcheck disable=SC2046
        want_libs "$rh/lib/libR.$ext" $(skey LIBS)
        # shellcheck disable=SC2046
        want_libs "$rh/modules/internet.so" $(skey CURL_LIBS)
        want_libs "$rh/library/grDevices/libs/grDevices.so" -lz
        want_libs "$rh/library/utils/libs/utils.so" -llzma
        # shellcheck disable=SC2046
        want_libs "$rh/library/grDevices/libs/cairo.so" $(skey CAIRO_LIBS) -lfontconfig $([ "$VARIANT" = full ] && skey BITMAP_LIBS)
        # shellcheck disable=SC2046
        want_libs "$rh/library/tcltk/libs/tcltk.so" $(skey TCLTK_LIBS)
      } | LC_ALL=C sort -u > "$WORK/linked-want.txt"
    fi
  else
    # Windows (one R, wave 18): R.dll (WIN_R_DLL_LIBS, ICU_LIBS,
    # LIBDEFLATE_LIBS), Riconv.dll (zig-libiconv), internet.dll
    # (WIN_INTERNET_LIBS), grDevices.dll (BITMAP_LIBS, -lz), utils.dll
    # (-llzma) and winCairo.dll (CAIRO_LIBS), from
    # <env>/Library/zig-libs/<triple>
    zl_t=x86_64-windows-gnu; [ "$PLAT" = win-arm64 ] && zl_t=aarch64-windows-gnu
    subst="$ROOT/zigbuild/config/win-$VARIANT/subst.txt"
    zl_lib="${CONDA_PREFIX:-}/Library/zig-libs/$zl_t/lib"
    if [ -d "$zl_lib" ] && [ -f "$subst" ]; then
      skey() { sed -n "s/^S\[\"$1\"\]=\"\(.*\)\"\$/\1/p" "$subst"; }
      want_libs() { # <binary here> <link words...>
        local to=$1 w a; shift
        [ -f "$TREE/$to" ] || return 0
        for w in "$@"; do
          case "$w" in -l*) ;; *) continue ;; esac
          a="lib${w#-l}.a"
          if [ -f "$zl_lib/$a" ]; then echo "Library/zig-libs/$zl_t/lib/$a $to"; fi
        done
      }
      {
        # shellcheck disable=SC2046
        want_libs "$rh/bin/x64/R.dll" $(skey WIN_R_DLL_LIBS) $(skey ICU_LIBS) $(skey LIBDEFLATE_LIBS)
        want_libs "$rh/bin/x64/Riconv.dll" -liconv
        # shellcheck disable=SC2046
        want_libs "$rh/modules/x64/internet.dll" $(skey WIN_INTERNET_LIBS)
        # shellcheck disable=SC2046
        want_libs "$rh/library/grDevices/libs/x64/grDevices.dll" $(skey BITMAP_LIBS) -lz
        want_libs "$rh/library/utils/libs/x64/utils.dll" -llzma
        # shellcheck disable=SC2046
        want_libs "$rh/library/grDevices/libs/x64/winCairo.dll" $(skey CAIRO_LIBS)
      } | LC_ALL=C sort -u > "$WORK/linked-want.txt"
    fi
  fi
  cut -d' ' -f1,2 "$WORK/linked.txt" > "$WORK/linked-have.txt"
  while IFS= read -r l; do bad="$bad
  ${l#* }: links the env's ${l%% *}, and SOURCES has no linked: line for it"; done < <(LC_ALL=C comm -23 "$WORK/linked-want.txt" "$WORK/linked-have.txt")
  while IFS= read -r l; do bad="$bad
  SOURCES: linked: ${l%% *} -> ${l#* }, which R's build does not link"; done < <(LC_ALL=C comm -13 "$WORK/linked-want.txt" "$WORK/linked-have.txt")
  # each linked: line: the env's archive is its package's (conda-meta
  # lists it, the sha256 is the line's)
  while read -r a to sha pkg; do
    m="$(ls "${CONDA_PREFIX:-/nonexistent}/conda-meta/$pkg"-[0-9]*.json 2>/dev/null | head -n 1 || true)"
    if [ -z "$m" ] || ! grep -qF "\"$a\"" "$m"; then bad="$bad
  SOURCES: linked: $a -> $to: no $pkg in the env's conda-meta lists it"; continue; fi
    # stdin: sha256sum escapes a name with a backslash (Windows' CONDA_PREFIX)
    got="$(sha256sum < "$CONDA_PREFIX/$a" 2>/dev/null | cut -d' ' -f1)"
    [ "$got" = "$sha" ] || bad="$bad
  SOURCES: linked: $a -> $to: the env's archive's sha256 is ${got:-<none>}, the line says $sha ($pkg)"
  done < "$WORK/linked.txt"
  cut -d' ' -f4 "$WORK/linked.txt" | LC_ALL=C sort -u > "$WORK/linked-pkgs.txt"
  LC_ALL=C sort -u "$WORK/record-pkgs.txt" "$WORK/linked-pkgs.txt" -o "$WORK/record-pkgs.txt"
  # the blocks with no file: or linked: line
  awk '/^package: / {if (p != "" && n == 0) print p; p = $2; n = 0}
       /^(file|linked): / {n++}
       END {if (p != "" && n == 0) print p}' "$TREE/$lic/SOURCES" | LC_ALL=C sort > "$WORK/built-by.txt"
  [ "$(tr '\n' ' ' < "$WORK/built-by.txt")" = "r-zig zig " ] || bad="$bad
  $lic/SOURCES: the blocks with no file: line are [$(tr '\n' ' ' < "$WORK/built-by.txt")], not r-zig's and zig's (installBase)"
  cmp -s "$TREE/$lic/r-zig/LICENSE" "$ROOT/LICENSE" || bad="$bad
  $lic/r-zig/LICENSE: missing, or not this repository's LICENSE"
  zig_texts=(LICENSE lib/libunwind/LICENSE.TXT lib/libcxx/LICENSE.TXT lib/libcxxabi/LICENSE.TXT)
  case "$OS" in
    linux) zig_texts+=(lib/libc/glibc/LICENSES) ;;
    windows) zig_texts+=(lib/libc/mingw/COPYING) ;;
  esac
  for t in "${zig_texts[@]}"; do
    [ -s "$TREE/$lic/zig/$t" ] || bad="$bad
  $lic/zig/$t: missing (the zig that built R, installBase)"
  done
  LC_ALL=C sort -u "$WORK/record-pkgs.txt" "$WORK/built-by.txt" > "$WORK/lic-pkgs.txt"
  while IFS= read -r pkg; do
    [ -n "$(find "$TREE/$lic/$pkg" -type f 2>/dev/null | head -1)" ] || bad="$bad
  $lic/$pkg/: no licence texts"
  done < "$WORK/lic-pkgs.txt"
  while IFS= read -r e; do
    grep -qxF -- "$e" "$WORK/lic-pkgs.txt" || bad="$bad
  $lic/$e: no package of SOURCES"
  done < <(cd "$TREE/$lic" && ls | grep -vx SOURCES)
  if [ -n "$bad" ]; then
    echo "error: the tree's records ($lic):$bad" >&2
    exit 1
  fi
  echo "== records verified: $lic/SOURCES, $(wc -l < "$WORK/records.txt" | tr -d ' ') files from the env ($(grep -c '^changed: ' "$TREE/$lic/SOURCES" || true) changed, each with its sha256), $(wc -l < "$WORK/linked.txt" | tr -d ' ') zig-libs archives linked into R's binaries ($(cut -d' ' -f1 "$WORK/linked.txt" | LC_ALL=C sort -u | wc -l | tr -d ' ') archives of $(wc -l < "$WORK/linked-pkgs.txt" | tr -d ' ') packages, as R's build links them), $(wc -l < "$WORK/record-pkgs.txt" | tr -d ' ') packages, each with its licence texts; r-zig's and zig's texts ($(find "$TREE/$lic/zig" -type f | wc -l | tr -d ' ') of zig $(awk '/^package: zig$/ {z = 1} z && /^url: / {print $2; exit}' "$TREE/$lic/SOURCES"))"
fi

# OpenMP for packages (feat-standalone-toolchain B22, B40), in a tree that
# is not a conda env (there conda-forge's llvm-openmp brings headers and
# runtime in one package, B41). The compile-time files, llvm-openmp's
# omp.h (Windows: and libomp.lib), are the compilers group's openmp/, and
# none is in the base: rzig looks for omp.h in its environment's include/
# and would turn OpenMP on without the group. Where Makeconf offers OpenMP
# (SHLIB_OPENMP_CFLAGS non-empty: every variant but minimal), the base has
# the libomp runtime where the loader finds it, which is also what makes
# rzig count the group's openmp/ (B40): unix, libR links libomp, which
# the build's vendor step copies into lib/; Windows, libomp.dll in
# R_HOME/bin/x64 beside R's executables, which it copies there because
# Makeconf offers OpenMP (and R.dll imports it: below). Where Makeconf offers none
# (minimal), the base has no runtime, so rzig leaves openmp/ alone and a
# configure script's flagless omp.h probe finds no header. (That a package
# builds with the base and the group, and loads: verify-bundle.sh.)
if [ -z "$conda_tree" ]; then
  case "$OS" in
    windows) omp_runtime="$rh/bin/x64/libomp.dll" ;;
    linux) omp_runtime="lib/libomp.so" ;;
    macos) omp_runtime="lib/libomp.dylib" ;;
  esac
  bad=""
  for f in "$TREE"/include/omp*.h "$TREE"/Library/include/omp*.h "$TREE"/Library/lib/libomp.lib; do
    if [ -e "$f" ]; then bad="$bad ${f#"$TREE"/}(the compilers group's)"; fi
  done
  if grep -Eq '^SHLIB_OPENMP_CFLAGS = *-' "$mk"; then
    [ -s "$TREE/$omp_runtime" ] || bad="$bad $omp_runtime(missing, and Makeconf offers OpenMP)"
    omp_ok="$omp_runtime, as Makeconf offers OpenMP"
  else
    [ ! -e "$TREE/$omp_runtime" ] || bad="$bad $omp_runtime(Makeconf offers no OpenMP, and rzig would count openmp/)"
    omp_ok="no runtime, as Makeconf offers no OpenMP"
  fi
  if [ -n "$bad" ]; then
    echo "error: OpenMP in the base:$bad" >&2
    exit 1
  fi
  echo "== OpenMP for packages verified: $omp_ok; no omp.h or libomp.lib (the compilers group's openmp/)"
fi

# OpenMP inside R (build.zig's variant table, openmp_r), every tree: on
# every OS, slim and full compile R's own C with -fopenmp and libR links
# libomp, so libR (Windows: R.dll) names it; minimal compiles none and
# names none. On Windows this differs from upstream R, which leaves it off
# (2026-11-14, chore-release-11 PLAN.md finding 23). The variant follows
# Makeconf's SHLIB_OPENMP_CFLAGS, which the table sets alike.
case "$OS" in
  windows) libr_file="$rh/bin/x64/R.dll"; omp_re='^libomp\.dll$' ;;
  linux) libr_file="$rh/lib/libR.so"; omp_re='^libomp\.so' ;;
  macos) libr_file="$rh/lib/libR.dylib"; omp_re='(^|/)libomp\.dylib$' ;;
esac
[ -f "$TREE/$libr_file" ] || { echo "error: $libr_file is missing" >&2; exit 1; }
libr_omp="$(needed_of "$TREE/$libr_file" | grep -iE "$omp_re" || true)"
if grep -Eq '^SHLIB_OPENMP_CFLAGS = *-' "$mk"; then
  [ -n "$libr_omp" ] || { echo "error: $libr_file does not link libomp, but this variant has OpenMP inside R (build.zig's Features.openmp_r)" >&2; exit 1; }
  echo "== OpenMP inside R verified: $libr_file links $(echo $libr_omp)"
else
  [ -z "$libr_omp" ] || { echo "error: $libr_file links $libr_omp, but this variant has no OpenMP (minimal)" >&2; exit 1; }
  echo "== OpenMP inside R verified: $libr_file links no libomp (no OpenMP in this variant)"
fi

# The baseline CPU (x86_64): R's own binaries are compiled for their
# arch's baseline (build.zig's cpu_model = .baseline), so they run on any
# CPU of the arch, not only on ones like the build machine's. The x86-64
# baseline (SSE2) has no VEX- or EVEX-encoded instruction, the encodings
# of AVX, AVX2, FMA, F16C and AVX-512 at every register width (FMA on
# %xmm included), whose mnemonics all start with v; the base ISA's only
# such mnemonics, verr and verw, are not counted. One in R's own code is
# the build machine's CPU leaking in (an object compiled with
# -mcpu=native, a -march in some flags). The extensions above the
# baseline that keep the legacy encoding, or are VEX-encoded without a v
# (SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, LZCNT, MOVBE, BMI1, BMI2), are
# caught by name (on macOS from SSE4.2 up: see below):
# legacy_mnemonics, matched against the whole mnemonic
# (AT&T's b/w/l/q suffix allowed where the instruction takes one), so a
# baseline name sharing a prefix (andnps, pextrw, pmaxsw) is not
# counted. tzcnt is left out: it is `rep bsf`, which LLVM emits for the
# baseline (an older CPU runs it as bsf) and objdump prints as tzcnt
# (fix-verify-scripts, M-8). What CPU
# the toolchain compiles for is verify-bundle.sh's check (the LLVM IR's
# target-cpu, every arch); this one is the backstop on what shipped.
# R's own: every binary under R_HOME but the conda libraries
# the build's vendor step copied there (vendored_files: Windows' bin/x64) and the
# env files build.zig copies as they are (Windows' Tcl/Tk in R_HOME/Tcl;
# in the toolchain directory only rzig is R's own binary, not a conda
# env's win-64 usr/; the loop below takes no other file from
# there, rzig's link object included). conda-forge's binaries are built
# for its own baseline, and some carry AVX2 code behind a run-time CPU
# check (libdeflate, libcrypto), so they are not counted. objdump: on
# Windows the env's llvm-objdump (llvm-tools, pixi.toml); on macOS
# /usr/bin/objdump, which is llvm-objdump, from the Command Line Tools
# the SDK needs anyway; on linux the env's, conda-forge's binutils
# (pixi.toml). Without one the check fails, everywhere, saying so.
# macOS: `objdump --macho -d`, which reads LC_DATA_IN_CODE and prints
# the jump tables clang keeps inside __text as `.long` data; plain -d
# decodes them as instructions (run 43437326154: one entry of
# _bcEval_loop's table, bytes c5 d1 fe ff, read as vpaddd). ELF and PE
# keep jump tables out of the code section.
# aarch64: the check does not apply. By PLAT (env.sh), not uname: on
# Windows on ARM the MSYS2 tools' uname says x86_64.
case "$PLAT" in
  linux-64|osx-64|win-64)
    if [ "$OS" = windows ]; then objdump_cmd=llvm-objdump; else objdump_cmd=objdump; fi
    objdump_d=(-d --no-show-raw-insn)
    if [ "$OS" = macos ]; then objdump_d=(--macho -d --no-show-raw-insn); fi
    if ! command -v "$objdump_cmd" > /dev/null 2>&1; then
      echo "error: no $objdump_cmd on PATH for the baseline CPU check" >&2
      exit 1
    fi
    rzig_file="$TREE/$tc_dir/${tc_names%% *}"
    : > "$WORK/vendored-r.txt"
    if [ -z "$conda_tree" ]; then cp "$WORK/vendored.txt" "$WORK/vendored-r.txt"; fi
    case "$OS" in
      windows) find "$TREE/$rh" -path "$TREE/$rh/Tcl" -prune -o -type f \( -iname '*.dll' -o -iname '*.exe' \) -print ;;
      linux) find "$TREE/$rh" -type f \( -name '*.so*' -o -perm -u+x \) \
        -exec sh -c 'head -c4 "$1" | od -An -tx1 | grep -q "7f 45 4c 46"' _ {} \; -print ;;
      macos) find "$TREE/$rh" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \) \
        -exec sh -c 'head -c4 "$1" | od -An -tx1 | grep -q "cf fa ed fe"' _ {} \; -print ;;
    esac > "$WORK/r-bins-all.txt"
    : > "$WORK/r-bins.txt"
    while IFS= read -r f; do
      case "$f" in "$TREE/$tc_dir"/*) same_rzig "$f" "$rzig_file" || continue ;; esac
      if grep -qxF -- "$f" "$WORK/vendored-r.txt"; then continue; fi
      printf '%s\n' "$f" >> "$WORK/r-bins.txt"
    done < "$WORK/r-bins-all.txt"
    n_rb="$(wc -l < "$WORK/r-bins.txt" | tr -d ' ')"
    [ "$n_rb" -gt 0 ] || { echo "error: no binaries of R's own found under $TREE/$rh" >&2; exit 1; }
    # The non-v mnemonics above the baseline (see above), one ERE for awk.
    # SSE3, SSSE3 and SSE4.1 only off macOS: zig's baseline for
    # x86_64-macos is core2 (lib/zig/std/Target.zig, Cpu.Model.baseline),
    # which has SSE3 and SSSE3, and verify-bundle.sh expects target-cpu
    # core2 for zig's code; flang, like Apple's clang, compiles for
    # LLVM's macOS default CPU, penryn (SSE4.1 too: clang's
    # Driver/ToolChains/Arch/X86.cpp, "macosx10.12 drops support for all
    # pre-Penryn Macs"), so R's Fortran code (libRlapack, libRblas,
    # stats) has SSE4.1 (blendvpd, pinsrd, pextrb; build-r 45275675601,
    # macos-15-intel). Every Mac macOS 13 runs on has SSE4.2 and AVX2.
    legacy_mnemonics='pabs[bwd]|palignr|ph(add|sub)(w|d|sw)|pmaddubsw|pmulhrsw|pshufb|psign[bwd]'
    legacy_mnemonics="addsubp[ds]|h(add|sub)p[ds]|lddqu|movddup|movs[hl]dup|fisttp(s|l|ll)?|monitor|mwait|$legacy_mnemonics"
    legacy_mnemonics="$legacy_mnemonics"'|blendv?p[ds]|dpp[ds]|extractps|insertps|movntdqa|mpsadbw|packusdw|pblendvb|pblendw|pcmpeqq'
    legacy_mnemonics="$legacy_mnemonics"'|pextr[bdq]|phminposuw|pinsr[bdq]|pmax(sb|sd|ud|uw)|pmin(sb|sd|ud|uw)|pmov[sz]x(bw|bd|bq|wd|wq|dq)'
    legacy_mnemonics="$legacy_mnemonics"'|pmuldq|pmulld|ptest|round[ps][ds]'
    if [ "$OS" = macos ]; then legacy_mnemonics=""; legacy_set="SSE4.2"; else legacy_set="SSE3 to SSE4.2"; fi
    legacy_mnemonics="$legacy_mnemonics${legacy_mnemonics:+|}"'crc32[bwlq]?|pcmp[ei]str[im]|pcmpgtq'
    legacy_mnemonics="^($legacy_mnemonics"'|(popcnt|lzcnt|movbe|andn|bextr|blsi|blsmsk|blsr|bzhi|mulx|pdep|pext|rorx|sarx|shlx|shrx)[wlq]?)$'
    legacy_set="$legacy_set, POPCNT, LZCNT, MOVBE, BMI1/2"
    # objdump -d --no-show-raw-insn's instruction lines, GNU's and llvm's:
    # "<hex address>:", blanks, the instruction (binutils may put a {vex}
    # or {evex} pseudo-prefix first). Counts: VEX/EVEX instructions,
    # instructions naming a %ymm, a %zmm register, and the legacy-encoded
    # (or v-less VEX) ones of legacy_mnemonics.
    # The code of the static zig-* libraries (libs-zig-pixi's archives in
    # <env>/zig-libs) is not R's own: libdeflate, zstd, xz's CRC, OpenSSL
    # and pixman pick AVX2/AVX-512/SSSE3 paths at run time by CPUID.
    # linux: build.zig links it into the output section .text.zig_libs
    # (hideZigLibs' linker script; R's binaries are stripped, so no
    # symbol says where it is); that section's instructions are counted
    # apart (x) and not judged. Every other executable section is.
    # macOS (wave 17, M1 a): Mach-O keeps the images' local symbols, so
    # objdump labels each function: the instructions under a label that a
    # zig-libs archive the image links defines (the records' linked:
    # lines for that image, share/licenses/SOURCES; nm over those
    # archives, their static helpers included: libdeflate's
    # deflate_decompress_bmi2 is one) and that the image does not export
    # (R's API names are R's own) are counted apart (x) and not judged;
    # every other function, R's own code, is. An image that links no
    # archive (a package, a planted library) has no such label. A conda
    # env (no records): the archives' external names alone.
    zl_names=""; zl_dir=""
    if [ "$OS" = macos ]; then
      case "$PLAT" in osx-64) zl_t=x86_64-macos ;; *) zl_t=aarch64-macos ;; esac
      for d in "${CONDA_PREFIX:-}/zig-libs/$zl_t/lib" "$TREE/zig-libs/$zl_t/lib"; do
        if [ -d "$d" ]; then zl_dir="$d"; break; fi
      done
    fi
    # img_names <image>: zl_names, the names exempt in that image
    img_names() {
      zl_names=""
      [ -n "$zl_dir" ] || return 0
      local rel="${1#"$TREE"/}" a
      if [ -f "$TREE/${lic:-share/licenses}/SOURCES" ]; then
        awk -v r="$rel" '/^linked: / && $4 == r {print $2}' "$TREE/${lic:-share/licenses}/SOURCES" |
          while read -r a; do nm -U -j "${CONDA_PREFIX:-}/$a" 2> /dev/null; done
      else
        for a in "$zl_dir"/*.a; do [ -e "$a" ] && nm -gU -j "$a" 2> /dev/null; done
      fi | { grep -vE ':$|^$' || true; } | LC_ALL=C sort -u > "$WORK/zl-names.txt"
      if [ -s "$WORK/zl-names.txt" ]; then zl_names="$WORK/zl-names.txt"; fi
      return 0
    }
    # Windows (wave 18): PE images are stripped, so no label says where an
    # archive's code is. R.dll, Riconv, internet, grDevices, utils and
    # winCairo link zig-libs archives (the records' linked: lines; one R
    # on Windows), whose run-time dispatched code (OpenSSL's AVX-512,
    # zstd's and xz's BMI2, pixman's SSSE3) is among them:
    # each above-baseline instruction of the image counts apart (x) when
    # the same instruction (its text; displacements dropped, addresses,
    # immediates and symbol names masked: an object's RIP-relative operand
    # is (%rip) before the link)
    # is one of those archives' own, as many times as the archives have
    # it; every other one is judged. img_pe_lib <image>: that list.
    zl_pe=""
    img_pe_lib() {
      zl_pe=""
      [ "$OS" = windows ] && [ -f "$TREE/${lic:-share/licenses}/SOURCES" ] || return 0
      local rel="${1#"$TREE"/}" a
      awk -v r="$rel" '/^linked: / && $4 == r {print $2}' "$TREE/${lic:-share/licenses}/SOURCES" |
        while read -r a; do "$objdump_cmd" "${objdump_d[@]}" "${CONDA_PREFIX:-}/$a" 2> /dev/null; done |
        awk -v L="$legacy_mnemonics" '
          !sub(/^[[:space:]]*[0-9a-f]+:[[:space:]]+/, "") { next }
          { sub(/^[{][a-z0-9]+[}][[:space:]]+/, ""); sub(/[[:space:]]*(#|<).*$/, ""); gsub(/-?(0x)?[0-9a-f]+\(/, "("); gsub(/\$?-?0x[0-9a-f]+/, "N") }
          (/^v[a-z]/ && !/^ver[rw][[:space:]]/) || /%[yz]mm/ || $1 ~ L { print }' > "$WORK/zl-pe.txt"
      if [ -s "$WORK/zl-pe.txt" ]; then zl_pe="$WORK/zl-pe.txt"; fi
      return 0
    }
    # the image's exports (macOS: never exempted)
    img_exports() { if [ -n "$zl_names" ]; then nm -gUj "$1" 2> /dev/null; fi > "$WORK/img-exports.txt"; }
    vex_counts() {
      img_names "$1"
      img_exports "$1"
      img_pe_lib "$1"
      "$objdump_cmd" "${objdump_d[@]}" "$1" | awk -v L="$legacy_mnemonics" -v N="$zl_names" -v E="$WORK/img-exports.txt" -v P="$zl_pe" '
        BEGIN { if (N != "") { while ((getline s < N) > 0) zn[s] = 1; while ((getline s < E) > 0) ex[s] = 1 }
                if (P != "") while ((getline s < P) > 0) pe[s]++ }
        /^Disassembly of section / { zl = ($4 == ".text.zig_libs:"); next }
        N != "" && /^[^[:space:]]+:$/ { f = substr($0, 1, length($0) - 1); zl = (f in zn) && !(f in ex); next }
        !sub(/^[[:space:]]*[0-9a-f]+:[[:space:]]+/, "") { next }
        { sub(/^[{][a-z0-9]+[}][[:space:]]+/, "") }
        zl { if ((/^v[a-z]/ && !/^ver[rw][[:space:]]/) || /%[yz]mm/ || $1 ~ L) x++; next }
        P != "" && ((/^v[a-z]/ && !/^ver[rw][[:space:]]/) || /%[yz]mm/ || $1 ~ L) {
          k = $0; sub(/[[:space:]]*(#|<).*$/, "", k); gsub(/-?(0x)?[0-9a-f]+\(/, "(", k); gsub(/\$?-?0x[0-9a-f]+/, "N", k)
          if (pe[k] > 0) { pe[k]--; x++; next } }
        /^v[a-z]/ && !/^ver[rw][[:space:]]/ { v++ }
        /%ymm/ { y++ }
        /%zmm/ { z++ }
        $1 ~ L { l++ }
        END { print v + 0, y + 0, z + 0, l + 0, x + 0 }'
    }
    bad=""; n_vex=0; n_ymm=0; n_zmm=0; n_leg=0; n_zl=0; zl_bins=""
    while IFS= read -r f; do
      vyz="$(vex_counts "$f")" || { echo "error: $objdump_cmd cannot disassemble ${f#$TREE/}" >&2; exit 1; }
      read -r v y z l x <<< "$vyz"
      n_vex=$((n_vex + v)); n_ymm=$((n_ymm + y)); n_zmm=$((n_zmm + z)); n_leg=$((n_leg + l)); n_zl=$((n_zl + x))
      [ "$x" -eq 0 ] || zl_bins="$zl_bins ${f#$TREE/$rh/}($x)"
      if [ "$v" -gt 0 ] || [ "$y" -gt 0 ] || [ "$z" -gt 0 ] || [ "$l" -gt 0 ]; then bad="$bad
  ${f#$TREE/}: $v VEX/EVEX instructions, $y on %ymm, $z on %zmm, $l of $legacy_set"; fi
    done < "$WORK/r-bins.txt"
    if [ -n "$bad" ]; then
      echo "error: R's own binaries use instructions beyond the x86-64 baseline (an object compiled for the build machine's CPU):$bad" >&2
      # name the functions: the first 10 offending instructions per binary
      while IFS= read -r f; do
        img_names "$f"
        img_exports "$f"
        "$objdump_cmd" "${objdump_d[@]}" "$f" | awk -v F="${f#$TREE/}" -v L="$legacy_mnemonics" -v N="$zl_names" -v E="$WORK/img-exports.txt" '
          BEGIN { if (N != "") { while ((getline s < N) > 0) zn[s] = 1; while ((getline s < E) > 0) ex[s] = 1 } }
          /^Disassembly of section / { zl = ($4 == ".text.zig_libs:"); next }
          N != "" && /^[^[:space:]]+:$/ { g = substr($0, 1, length($0) - 1); zl = (g in zn) && !(g in ex); if (!zl) fn = "<" g ">"; next }
          zl { next }
          /^[0-9a-f]+ <.*>:$/ { fn = $2; sub(/:$/, "", fn); next }
          /^[^[:space:]]+:$/ { fn = "<" $1; sub(/:$/, ">", fn); next }
          !sub(/^[[:space:]]*[0-9a-f]+:[[:space:]]+/, "") { next }
          { sub(/^[{][a-z0-9]+[}][[:space:]]+/, "") }
          ((/^v[a-z]/ && !/^ver[rw][[:space:]]/) || /%[yz]mm/ || $1 ~ L) && n++ < 10 { print "  " F " " fn ": " $0 }' >&2
      done < "$WORK/r-bins.txt"
      exit 1
    fi
    n_conda=$(($(wc -l < "$WORK/r-bins-all.txt") - n_rb))
    echo "== baseline CPU verified: $n_rb binaries of R's own under R_HOME, $n_vex VEX/EVEX instructions (AVX, FMA, AVX-512), $n_ymm on %ymm, $n_zmm on %zmm, $n_leg of $legacy_set ($objdump_cmd ${objdump_d[*]}; $n_conda conda binaries there not counted; $n_zl such instructions of the zig-libs archives' run-time dispatched code $(case "$OS" in macos) echo "in functions they define" ;; windows) echo "the archives' own instructions" ;; *) echo "in .text.zig_libs" ;; esac) not judged${zl_bins:+:$zl_bins})"
    ;;
  *) echo "== baseline CPU: the VEX/EVEX check is x86_64's; on $PLAT it does not apply" ;;
esac

# Packages never bind R's libcurl or OpenSSL, nor R's module the
# system's (b15-release F77, F80, R-D62, R-D63), a tree that is not a
# conda env:
#   - linux: the copies only lib/R/modules/internet.so needs, and
#     libfontconfig, have private names (vendor.zig's privatize:
#     lib/libcurl.rz.4, ...): each lib/*.rz.* file's DT_SONAME is its
#     name, no ELF of the tree names one of them by its original name
#     (DT_NEEDED), none of lib/lib{curl,ssl,crypto,fontconfig}.so.* is
#     left, and internet.so needs libcurl.rz.4;
#   - every OS, the rule's premise: nothing to compile or link a package
#     against the tree's libcurl or OpenSSL (include/curl,
#     include/openssl, libcurl.pc, openssl.pc, an unversioned
#     libcurl/libssl/libcrypto .so or .dylib);
#   - Windows: R's libcurl.dll imports no libssl or libcrypto (it uses
#     Schannel and the Windows store; with OpenSSL it would carry the
#     build env's CA file, as linux's and macOS's copies do).
# private_tls: run below for unix (after the binary list), in the
# Windows block for Windows (which ends before it).
private_tls() {
  local bad="" inv f n so priv="" dep ssl curl_dll inet n_inet_exp tls_how
  inv="$(find "$TREE" \( -path '*/include/curl' -o -path '*/include/openssl' -o -name libcurl.pc -o -name openssl.pc \
    -o -name libcurl.so -o -name libssl.so -o -name libcrypto.so -o -name libcurl.dylib -o -name libssl.dylib -o -name libcrypto.dylib \) -print 2>/dev/null || true)"
  for f in $inv; do
    # Windows: the tree's zig-libs/<triple> is the env's, for packages
    # (WIN-2 a): its libcurl is static, with Schannel and the Windows
    # store, so a package that builds against it carries no CA file path
    case "${f#$TREE/}" in Library/zig-libs/*) continue ;; esac
    bad="$bad ${f#$TREE/}(would let a package build against R's own)"
  done
  if [ "$OS" = linux ]; then
    priv=""
    for f in "$TREE"/lib/*.rz.* "$TREE"/lib/*.rz; do
      [ -f "$f" ] || continue
      n="${f##*/}"
      so="$(patchelf --print-soname "$f" 2>/dev/null || true)"
      [ "$so" = "$n" ] || bad="$bad lib/$n(DT_SONAME ${so:-none})"
      case "$n" in *.rz.*) priv="$priv ${n/.rz./.so.}" ;; *) priv="$priv ${n%.rz}.so" ;; esac
    done
    for n in libcurl libssl libcrypto libfontconfig; do
      for f in "$TREE"/lib/"$n".so.*; do [ -e "$f" ] && bad="$bad lib/${f##*/}(left with its original name)"; done
    done
    inet="$TREE/lib/R/modules/internet.so"
    n_inet_exp="$(exports_of "$inet" | wc -l | tr -d ' ')"
    if [ -d "${CONDA_PREFIX:-/nonexistent}/zig-libs/$(case "$PLAT" in linux-aarch64) echo aarch64 ;; *) echo x86_64 ;; esac)-linux-gnu/lib" ]; then
      # wave 17 (decision D): libcurl and OpenSSL are zig-libs' static
      # archives inside internet.so, which needs no TLS library and
      # exports none of their names (hideZigLibs); no private
      # libcurl.rz.4 copy (vendor.zig's privatize)
      tls_how="internet.so links libcurl and OpenSSL statically (needs no TLS library, exports $n_inet_exp names, none of theirs)"
      dep="$(needed_of "$inet" | grep -E '^lib(curl|ssl|crypto|nghttp2|ssh2|z|zstd)[.]' | tr '\n' ' ' || true)"
      [ -z "$dep" ] || bad="$bad lib/R/modules/internet.so(needs $dep: not the static libcurl)"
      dep="$(exports_of "$inet" | grep -E '^(curl_|Curl_|SSL_|ssl_|OPENSSL_|CRYPTO_|EVP_|X509_|nghttp2_|libssh2_|ZSTD_|deflate|inflate)' | head -5 | tr '\n' ' ' || true)"
      [ -z "$dep" ] || bad="$bad lib/R/modules/internet.so(exports $dep)"
    else
      # an env without zig-libs (conda-forge's shared libcurl): internet.so
      # needs the vendor step's private copy, libcurl.rz.4
      tls_how="internet.so needs libcurl.rz.4"
      needed_of "$inet" | grep -qxF libcurl.rz.4 ||
        bad="$bad lib/R/modules/internet.so(does not need libcurl.rz.4)"
    fi
    if [ -n "$priv" ]; then
      while IFS= read -r f; do
        for dep in $(needed_of "$f"); do
          case " $priv " in *" $dep "*) bad="$bad ${f#$TREE/}:$dep" ;; esac
        done
      done < "$bin_list"
    fi
  fi
  if [ "$OS" = windows ]; then
    # one R (wave 18): zig-libcurl (Schannel, the Windows store) is
    # static inside internet.dll, which imports no curl or TLS DLL and
    # exports none of their names (hideZigLibs); no libcurl.dll
    inet="$TREE/$rh/modules/x64/internet.dll"
    n_inet_exp="$(exports_of "$inet" | wc -l | tr -d ' ')"
    dep="$(needed_of "$inet" | grep -iE '^(lib)?(curl|ssl|crypto|ssh2|nghttp2|psl|z|zlib|zstd)[-0-9a-z]*[.]dll$' | tr '\n' ' ' || true)"
    [ -z "$dep" ] || bad="$bad $rh/modules/x64/internet.dll(imports $dep: not the static libcurl)"
    dep="$(exports_of "$inet" | grep -E '^(curl_|Curl_|SSL_|ssl_|OPENSSL_|CRYPTO_|EVP_|X509_|nghttp2_|libssh2_|ZSTD_|deflate|inflate)' | head -5 | tr '\n' ' ' || true)"
    [ -z "$dep" ] || bad="$bad $rh/modules/x64/internet.dll(exports $dep)"
    [ ! -e "$TREE/$rh/bin/x64/libcurl.dll" ] || bad="$bad $rh/bin/x64/libcurl.dll(vendored: R links libcurl statically)"
  fi
  if [ -n "$bad" ]; then
    echo "error: R's own TLS stack is not private to R (b15-release F77, F80):$bad" >&2
    exit 1
  fi
  case "$OS" in
    linux) echo "== R's TLS stack verified private: $tls_how;${priv:+$priv given .rz. names (DT_SONAME each), no ELF needs one by its original name;} no curl or OpenSSL headers, .pc files or unversioned libraries" ;;
    windows) echo "== R's libcurl verified private: internet.dll links zig-libcurl statically (Schannel; imports no curl or TLS DLL, exports $n_inet_exp names, none of theirs); no curl or OpenSSL headers or .pc files in the tree outside Library/zig-libs" ;;
    *) echo "== R's libcurl verified private: no curl or OpenSSL headers, .pc files or unversioned libraries in the tree (two-level namespace)" ;;
  esac
}

# The bundled fonts (patch 0021; b16 T8, N15-33): every variant but
# minimal (B16-D43) has zig-font-ttf-liberation's twelve files in
# <prefix>/fonts/liberation, on every OS (Windows too, not under
# Library/), where R's devices find them from R_HOME. A tree that is not
# a conda env has build.zig's copy (installBundledFonts), the licence in
# R_HOME/share/licenses/zig-font-ttf-liberation and, unix, the package's
# alias snippet in etc/fonts/conf.avail, which R's cairo module loads
# before conf.d (libs S6-F2); a conda env has the package. minimal has
# none. (Which fonts R draws with: verify-bundle.sh.)
fonts_dir="fonts/liberation"
if [ "$VARIANT" = minimal ]; then
  if [ -z "$conda_tree" ] && [ -e "$TREE/$fonts_dir" ]; then
    echo "error: $fonts_dir in a minimal tree (B16-D43: minimal ships no fonts)" >&2
    exit 1
  fi
  echo "== bundled fonts: none (minimal)"
else
  bad=""
  for fam in Sans Serif Mono; do
    for face in Regular Bold Italic BoldItalic; do
      [ -s "$TREE/$fonts_dir/Liberation$fam-$face.ttf" ] || bad="$bad $fonts_dir/Liberation$fam-$face.ttf(missing)"
    done
  done
  if [ -z "$conda_tree" ]; then
    [ -s "$TREE/$rh/share/licenses/zig-font-ttf-liberation/LICENSE" ] ||
      bad="$bad $rh/share/licenses/zig-font-ttf-liberation/LICENSE(missing)"
    [ "$OS" = windows ] || [ -s "$TREE/etc/fonts/conf.avail/30-zig-liberation-aliases.conf" ] ||
      bad="$bad etc/fonts/conf.avail/30-zig-liberation-aliases.conf(missing)"
  fi
  if [ -n "$bad" ]; then
    echo "error: the bundled fonts (zig-font-ttf-liberation):$bad" >&2
    exit 1
  fi
  echo "== bundled fonts verified: $fonts_dir has Liberation Sans, Serif and Mono, four faces each$([ -n "$conda_tree" ] || echo ", with the licence in $rh/share/licenses/zig-font-ttf-liberation")"
fi

# BLAS and LAPACK exports (b16 T3, T7; menu 10 a, 11 a): one list per
# library, read from the sources build.zig writes the export lists from
# (zigbuild/rblas/names.zig, zigbuild/rspec.zig). linux nm -D, macOS nm -gU,
# Windows llvm-objdump -p's export table.
blas_names="$WORK/rblas-names.txt"; lapack_names="$WORK/rlapack-names.txt"
sed -n 's/^ *\.{ \.name = "\([a-z0-9_]*\)", \.F = .*/\1/p' "$ROOT/zigbuild/rblas/names.zig" | sort > "$blas_names"
sed -n '/^pub const rlapack_names/,/^};/p' "$ROOT/zigbuild/rspec.zig" | grep -o '"[a-z0-9_]*"' | tr -d '"' | sort > "$lapack_names"
[ "$(wc -l < "$blas_names")" -eq 77 ] || { echo "error: zigbuild/rblas/names.zig: $(wc -l < "$blas_names") names read, 77 expected" >&2; exit 1; }
[ "$(wc -l < "$lapack_names")" -gt 600 ] || { echo "error: zigbuild/rspec.zig: rlapack_names not read" >&2; exit 1; }
exports_of() {
  case "$OS" in
    linux) nm -D --defined-only "$1" | awk 'NF == 3 { print $3 }' | sed 's/@.*//' ;;
    macos) nm -gUj "$1" | sed 's/^_//' ;;
    windows) llvm-objdump -p "$1" | tr -d '\r' | awk '/^Export Table:/ { e = 1; next } e && /^[^ ]/ { e = 0 } e && /^ +[0-9]+ +0x[0-9a-fA-F]+ +[^ ]+$/ { print $3 }' ;;
  esac | sort -u
}
case "$OS" in
  windows) blas_dir="$TREE/$rh/bin/x64"; lib_blas="$blas_dir/Rblas.dll"; lib_ref="$blas_dir/Rblas-ref.dll"; lib_lapack="$blas_dir/Rlapack.dll"; exp_tool=llvm-objdump ;;
  macos) blas_dir="$TREE/$rh/lib"; lib_blas="$blas_dir/libRblas.dylib"; lib_ref="$blas_dir/libRblas-ref.dylib"; lib_lapack="$blas_dir/libRlapack.dylib"; exp_tool=nm ;;
  *) blas_dir="$TREE/$rh/lib"; lib_blas="$blas_dir/libRblas.so"; lib_ref="$blas_dir/libRblas-ref.so"; lib_lapack="$blas_dir/libRlapack.so"; exp_tool=nm ;;
esac
if ! command -v "$exp_tool" > /dev/null 2>&1; then
  cannot_check "$exp_tool unavailable; BLAS and LAPACK exports not checked"
else
  { cat "$blas_names"; echo r_zig_blas_provider; } | sort > "$WORK/want-Rblas.txt"
  cp "$blas_names" "$WORK/want-Rblas-ref.txt"
  cp "$lapack_names" "$WORK/want-Rlapack.txt"
  summary=""
  for pair in "Rblas:$lib_blas" "Rblas-ref:$lib_ref" "Rlapack:$lib_lapack"; do
    lib="${pair%%:*}"; f="${pair#*:}"
    [ -f "$f" ] || { echo "error: ${f#$TREE/} is missing" >&2; exit 1; }
    exports_of "$f" > "$WORK/got-$lib.txt"
    missing="$(comm -23 "$WORK/want-$lib.txt" "$WORK/got-$lib.txt" | tr '\n' ' ')"
    extra="$(comm -13 "$WORK/want-$lib.txt" "$WORK/got-$lib.txt" | wc -l | tr -d ' ')"
    [ -z "$missing" ] || { echo "error: ${f#$TREE/} does not export: $missing" >&2; exit 1; }
    if [ "$extra" -gt 0 ]; then
      echo "error: ${f#$TREE/} exports $extra names beyond its list, e.g. $(comm -13 "$WORK/want-$lib.txt" "$WORK/got-$lib.txt" | head -5 | tr '\n' ' ')" >&2
      exit 1
    fi
    summary="$summary ${f##*/} $(wc -l < "$WORK/got-$lib.txt" | tr -d ' ');"
  done
  echo "== BLAS and LAPACK exports verified:$summary"
fi

# Windows has no rpaths, glibc or Mach-O: the binary checks further down
# are unix. Its own: the Tcl/Tk runtime and the DLL closure.
if [ "$OS" = windows ]; then
  # tcltk: the package's DLL where the variant has tcltk (full), and with
  # it the Tcl/Tk runtime (below); elsewhere the stub, no DLL, no R_HOME/Tcl,
  # and Makeconf's TCLTK_* empty (build.zig; unix's slim does the same).
  win_tcltk=""
  [ -f "$TREE/$rh/library/tcltk/libs/x64/tcltk.dll" ] && win_tcltk=1
  tcltk_libs="$(sed -n 's/^TCLTK_LIBS = *//p' "$mk" | tr -d '\r')"
  if [ -n "$win_tcltk" ] && [ -z "$tcltk_libs" ]; then
    echo "error: library/tcltk/libs/x64/tcltk.dll is there, but Makeconf's TCLTK_LIBS is empty" >&2
    exit 1
  fi
  if [ -z "$win_tcltk" ]; then
    bad=""
    [ -z "$tcltk_libs" ] || bad="$bad Makeconf's TCLTK_LIBS=$tcltk_libs"
    [ ! -e "$TREE/$rh/Tcl" ] || bad="$bad $rh/Tcl"
    grep -qs MY_TCLTK "$TREE/$rh/etc/Renviron.site" && bad="$bad etc/Renviron.site's MY_TCLTK"
    if [ -n "$bad" ]; then
      echo "error: no tcltk.dll (a variant without tcltk), yet:$bad (zig's install removes no file: build into a clean prefix)" >&2
      exit 1
    fi
    echo "== tcltk verified: none in this variant (no tcltk.dll, no R_HOME/Tcl, TCLTK_LIBS empty)"
  fi

  # R's own PE files, by name: the core DLLs, the front-ends, the modules
  # and the base packages' DLLs. bin/x64 also holds the conda DLLs
  # the build's vendor step copies, which are not R's.
  r_pe="$WORK/r-pe.txt"
  {
    for f in R Rblas Rblas-ref Rlapack Rgraphapp Riconv; do echo "$TREE/$rh/bin/x64/$f.dll"; done
    find "$TREE/$rh/bin" -maxdepth 2 -type f -name '*.exe' ! -path "$TREE/$tc_dir/*"
    find "$TREE/$rh/modules/x64" -type f -name '*.dll'
    find "$TREE/$rh/library" -type f -path '*/libs/x64/*.dll'
  } > "$r_pe"
  while IFS= read -r f; do
    [ -f "$f" ] || { echo "error: ${f#$TREE/} is missing" >&2; exit 1; }
  done < "$r_pe"

  # Rblas.dll (the dispatcher, b16 T7) has real exports: BLAS_LIBS'
  # -lRblas links it directly, with no import library (the openblas
  # flavor's libRblas.dll.a went with it, B16-D35).
  if [ -e "$TREE/$rh/bin/x64/libRblas.dll.a" ]; then
    echo "error: $rh/bin/x64/libRblas.dll.a: Rblas.dll has real exports and no import library (zig's install removes no file: build into a clean prefix)" >&2
    exit 1
  fi
  [ -f "$TREE/$rh/bin/x64/Rblas-ref.dll" ] || { echo "error: $rh/bin/x64/Rblas-ref.dll is missing (R's reference BLAS, which Rblas.dll loads)" >&2; exit 1; }

  # The bitmap formats grDevices.dll links (the variant table: full png,
  # jpeg, tiff; slim png; minimal none), by the DLLs it imports: the -D
  # flags build.zig passes winbitmap.c follow the table, not only
  # config.h's capabilities().
  gd="$rh/library/grDevices/libs/x64/grDevices.dll"
  gd_deps="$(needed_of "$TREE/$gd")"
  [ -n "$gd_deps" ] || { echo "error: cannot read the imports of $gd (llvm-objdump -p)" >&2; exit 1; }
  case "$VARIANT" in
    full) want_fmt="png jpeg tiff" ;;
    slim) want_fmt="png" ;;
    *) want_fmt="" ;;
  esac
  bad=""
  for fmt in png jpeg tiff; do
    case "$fmt" in
      png) re='^libpng[0-9]*\.dll$' ;;
      jpeg) re='^(lib)?jpeg[0-9]*\.dll$' ;;
      tiff) re='^(lib)?tiff[0-9]*\.dll$' ;;
    esac
    hit="$(printf '%s\n' "$gd_deps" | grep -iE "$re" || true)"
    # one R on Windows (wave 18): libpng is zig-libpng's archive inside
    # grDevices.dll, which the records' linked: line names
    if [ -z "$hit" ] && [ "$fmt" = png ] && [ -f "$TREE/${lic:-Library/share/licenses}/SOURCES" ]; then
      hit="$(awk -v r="$gd" '/^linked: / && $4 == r && $2 ~ /\/libpng[0-9]*[.]a$/ {print "static " $2}' "$TREE/${lic:-Library/share/licenses}/SOURCES")"
    fi
    case " $want_fmt " in
      *" $fmt "*) [ -n "$hit" ] || bad="$bad $fmt(not imported)" ;;
      *) [ -z "$hit" ] || bad="$bad $fmt($hit imported)" ;;
    esac
  done
  if [ -n "$bad" ]; then
    echo "error: $gd for variant $VARIANT (wants:${want_fmt:+ }${want_fmt:-none}):$bad" >&2
    exit 1
  fi
  echo "== grDevices.dll verified: imports or links the bitmap libraries of $VARIANT (${want_fmt:-none})"

  # minimal: none of R's own PE files imports a library the profile
  # excludes, and winCairo.dll and tcltk.dll are not built. The conda DLLs
  # in bin/x64 are reported, not failed: libcurl -> libpsl -> ICU brings
  # ICU in (as on unix).
  if [ "$VARIANT" = minimal ]; then
    win_excluded_re='^(lib)?(cairo|pango|harfbuzz|fontconfig|freetype|glib|gobject|gio|pixman|png|jpeg|tiff|tcl|tk|icu|omp|iomp|gomp|deflate)'
    bad=""
    for f in "$rh/library/grDevices/libs/x64/winCairo.dll" "$rh/library/tcltk/libs/x64/tcltk.dll"; do
      [ ! -e "$TREE/$f" ] || bad="$bad $f(built)"
    done
    while IFS= read -r f; do
      hit="$(needed_of "$f" | grep -iE "$win_excluded_re" || true)"
      [ -z "$hit" ] || bad="$bad ${f#$TREE/}->$(echo $hit | tr ' ' ',')"
    done < "$r_pe"
    # and no such zig-libs archive linked statically (one R on Windows)
    if [ -f "$TREE/${lic:-Library/share/licenses}/SOURCES" ]; then
      while read -r a to; do
        case "${a##*/}" in lib*) n="${a##*/lib}" ;; *) n="${a##*/}" ;; esac
        if printf '%s\n' "$n" | grep -qiE "$win_excluded_re"; then bad="$bad $to->${a##*/}(static)"; fi
      done < <(awk '/^linked: / {print $2, $4}' "$TREE/${lic:-Library/share/licenses}/SOURCES")
    fi
    if [ -n "$bad" ]; then
      echo "error: minimal R links libraries its profile excludes:$bad" >&2
      exit 1
    fi
    echo "== minimal profile verified: $(wc -l < "$r_pe" | tr -d ' ') PE files of R's own, none links graphics/ICU/OpenMP/libdeflate/Tcl; no winCairo.dll, no tcltk.dll"
    transitive="$(ls "$TREE/$rh/bin/x64" | grep -iE "$win_excluded_re" | tr '\n' ' ' || true)"
    [ -z "$transitive" ] || echo "   note: vendored as dependencies of third-party libs (not of R): $transitive"
  fi

  if [ -z "$conda_tree" ] && [ -n "$win_tcltk" ]; then
    # Tcl/Tk where tcltk's .onLoad loads it (CRAN's layout): the DLLs in
    # Tcl/bin, through library.dynam's DLLpath, and only there (a copy in
    # bin/x64 wins the search order, then looks for init.tcl relative to
    # itself and fails); the script libraries in Tcl/lib (TCLLIBPATH), and
    # Tcl's modules in Tcl/lib/tcl8 (msgcat, which `clock` needs).
    bad=""
    for f in Tcl/bin/tcl86t.dll Tcl/bin/tk86t.dll Tcl/lib/tcl8.6/init.tcl Tcl/lib/tk8.6/tk.tcl; do
      [ -s "$TREE/$rh/$f" ] || bad="$bad $f(missing)"
    done
    [ -n "$(find "$TREE/$rh/Tcl/lib/tcl8" -name 'msgcat-*.tm' 2>/dev/null)" ] || bad="$bad Tcl/lib/tcl8/*/msgcat-*.tm(missing)"
    for f in tcl86t.dll tk86t.dll; do
      [ ! -e "$TREE/$rh/bin/x64/$f" ] || bad="$bad bin/x64/$f(misplaced)"
    done
    # Makeconf's TCL_VERSION names those DLLs: packages that link Tcl/Tk
    # (tkrplot) take TCLTK_LIBS, -L$(TCL_HOME)/bin -ltcl$(TCL_VERSION)
    # -ltk$(TCL_VERSION).
    tclv="$(sed -n 's/^TCL_VERSION = *\([^[:space:]]*\).*/\1/p' "$mk")"
    for f in "tcl$tclv.dll" "tk$tclv.dll"; do
      [ -f "$TREE/$rh/Tcl/bin/$f" ] || bad="$bad TCL_VERSION=$tclv:Tcl/bin/$f(missing)"
    done
    # With Tcl/bin come the headers, in Tcl/include, where TCLTK_CPPFLAGS
    # (-I "$(TCL_HOME)/include") and packages' Makevars.win look: without
    # them a package that compiles against Tcl/Tk (tkrplot) stops at
    # tk.h (feat-standalone-toolchain PLAN.md, T1).
    for f in Tcl/include/tcl.h Tcl/include/tk.h; do
      [ -s "$TREE/$rh/$f" ] || bad="$bad $f(missing)"
    done
    if [ -n "$bad" ]; then
      echo "error: Tcl/Tk in $rh/Tcl:$bad" >&2
      exit 1
    fi
    echo "== Tcl/Tk verified: $rh/Tcl/bin/{tcl86t,tk86t}.dll (none in bin/x64), Makeconf's TCL_VERSION = $tclv, $(find "$TREE/$rh/Tcl/lib" -type f | wc -l | tr -d ' ') files in Tcl/lib, $(find "$TREE/$rh/Tcl/include" -type f | wc -l | tr -d ' ') headers in Tcl/include"
  fi
  if [ -z "$conda_tree" ]; then

    # No fontconfig configuration (PHASE8 open point D a): R on Windows
    # picks its fonts through Win32 and never loads one.
    if [ -e "$TREE/$rh/etc/fonts" ] || [ -e "$TREE/Library/etc/fonts" ] ||
      grep -qs FONTCONFIG_PATH "$TREE/$rh/etc/Renviron.site"; then
      echo "error: a fontconfig configuration or FONTCONFIG_PATH in the Windows tree (build.zig installs none)" >&2
      exit 1
    fi

    # R's libcurl is Schannel's, and nothing builds against it (private_tls)
    private_tls

    # The DLL closure: every DLL a PE file in the tree imports is found in
    # the tree, where the loader looks for it (the file's own directory;
    # R_HOME/bin/x64, the directory of R's executables, where the build's
    # vendor step copies conda's DLLs; R_HOME/Tcl/bin for the Tcl/Tk DLLs), or is the
    # system's (System32, or an API set). A conda DLL missing here would
    # load from the build machine's PATH in every check that has the env
    # on PATH, and fail only on a user's machine.
    pe_list="$WORK/pe-list.txt"
    find "$TREE" -type f \( -name '*.dll' -o -name '*.exe' \) > "$pe_list"
    n_pe="$(wc -l < "$pe_list" | tr -d ' ')"
    [ "$n_pe" -gt 0 ] || { echo "error: no DLL or EXE files found under $TREE" >&2; exit 1; }
    bad=""
    : > "$WORK/in-tree.txt"; : > "$WORK/system.txt"
    while IFS= read -r f; do
      pe_dir="${f%/*}"
      for dep in $(needed_of "$f"); do
        case "$dep" in
          tcl86t.dll|tk86t.dll) where="$TREE/$rh/Tcl/bin" ;;
          *) where="$TREE/$rh/bin/x64" ;;
        esac
        if [ -f "$pe_dir/$dep" ] || [ -f "$where/$dep" ]; then
          echo "$dep" >> "$WORK/in-tree.txt"
        elif win_system_dll "$dep"; then
          echo "$dep" >> "$WORK/system.txt"
        else
          bad="$bad
  ${f#$TREE/}: $dep"
        fi
      done
    done < "$pe_list"
    if [ -n "$bad" ]; then
      echo "error: DLLs imported but not in the tree (the build's vendor step copies conda's into $rh/bin/x64) nor the system's:$bad" >&2
      exit 1
    fi
    echo "== DLL closure verified: $n_pe PE files; $(sort -fu "$WORK/in-tree.txt" | wc -l | tr -d ' ') DLLs they import are in the tree, $(sort -fu "$WORK/system.txt" | wc -l | tr -d ' ') the system's"
  fi
  echo "== installed tree verified ($OS/$FLAVOR)"
  exit 0
fi

# unix, every tree (the conda build's too; Windows: the build tools'
# check above): CMake's toolchain file (build.zig's cmakeToolchain). It puts
# R's env and R_ZIG_EXTRA_ENV's first in CMake's searches: the extras
# group's cmake searches neither by itself (chore-release-11 finding 28).
# On macOS it also leaves out Homebrew's prefix, which CMake otherwise
# searches before the environment's whatever PATH says (stress round 2,
# H2). etc/Renviron makes it CMAKE_TOOLCHAIN_FILE's default.
if [ "$OS" != windows ]; then
  bad=""
  grep -qxF '  list(APPEND CMAKE_SYSTEM_PREFIX_PATH "${_r_zig_env}")' "$TREE/$rh/etc/r-zig.cmake" 2>/dev/null ||
    bad="$bad etc/r-zig.cmake(missing, or does not add R_ZIG_EXTRA_ENV)"
  if [ "$OS" = macos ]; then
    grep -q '^set(CMAKE_SYSTEM_IGNORE_PREFIX_PATH .*/opt/homebrew' "$TREE/$rh/etc/r-zig.cmake" 2>/dev/null ||
      bad="$bad etc/r-zig.cmake(no CMAKE_SYSTEM_IGNORE_PREFIX_PATH)"
  fi
  grep -qxF 'R_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake' "$TREE/$rh/etc/Renviron" &&
    grep -qxF 'CMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE-${R_ZIG_CMAKE_TOOLCHAIN_FILE}}' "$TREE/$rh/etc/Renviron" ||
    bad="$bad etc/Renviron(no CMAKE_TOOLCHAIN_FILE)"
  # R's compilers for a build that names none (b15-stress F25)
  grep -qxF '  set(CMAKE_C_COMPILER "${_r_zig_tc}/zig-cc")' "$TREE/$rh/etc/r-zig.cmake" 2>/dev/null &&
    grep -qxF '  set(CMAKE_CXX_COMPILER "${_r_zig_tc}/zig-cxx")' "$TREE/$rh/etc/r-zig.cmake" &&
    [ -f "$TREE/$rh/bin/toolchain/zig-cc" ] && [ -f "$TREE/$rh/bin/toolchain/zig-cxx" ] ||
    bad="$bad etc/r-zig.cmake(no zig-cc and zig-cxx for a build that names no compiler)"
  if [ -n "$bad" ]; then
    echo "error: CMake's toolchain file:$bad" >&2
    exit 1
  fi
  echo "== CMake's toolchain file verified: etc/r-zig.cmake (R's compilers where a build names none), CMAKE_TOOLCHAIN_FILE's default in etc/Renviron"
fi

# TLS trust (build.zig's installEnvRuntime): a tree that is not a conda env
# ships the env's Mozilla bundle as ssl/cacert.pem, conda's place for it
# (feat-standalone-toolchain B27 a), and etc/Renviron names it in
# R_ZIG_CA_BUNDLE, which the patched libcurl.c takes before the system's
# (zigbuild/patches/; b16 T9, B16-D50); without either, HTTPS fails on
# any other machine. A conda env's etc/Renviron names it too (its
# ca-certificates' file). (HTTPS with it: verify-bundle.sh, on the
# extracted archive.)
if [ "$OS" != windows ] && ! grep -qxF 'R_ZIG_CA_BUNDLE=${R_HOME}/../../ssl/cacert.pem' "$TREE/$rh/etc/Renviron"; then
  echo "error: $rh/etc/Renviron does not set R_ZIG_CA_BUNDLE=\${R_HOME}/../../ssl/cacert.pem" >&2
  exit 1
fi
if [ -z "$conda_tree" ]; then
  ca="ssl/cacert.pem"
  n_ca="$(grep -c 'BEGIN CERTIFICATE' "$TREE/$ca" 2>/dev/null || true)"
  if [ "${n_ca:-0}" -eq 0 ]; then
    echo "error: $ca is missing or holds no certificates" >&2
    exit 1
  fi
  if ! grep -qxF 'R_ZIG_CA_BUNDLE=${R_HOME}/../../ssl/cacert.pem' "$TREE/lib/R/etc/Renviron"; then
    echo "error: lib/R/etc/Renviron does not set R_ZIG_CA_BUNDLE=\${R_HOME}/../../ssl/cacert.pem" >&2
    exit 1
  fi
  echo "== CA bundle verified: $ca ($n_ca certificates), named by R_ZIG_CA_BUNDLE in etc/Renviron"

  # fontconfig (slim, full): the vendored libfontconfig names only the
  # build env's etc/fonts, so R's cairo module makes the tree's
  # etc/fonts/fonts.conf, then etc/fonts/conf.d, fontconfig's current
  # configuration when it loads (patch 0020): fonts.conf has no include
  # of conf.d (fontconfig would look it up in the build env's etc/fonts:
  # build.zig's fontsConfWithoutEnv), and etc/Renviron sets no fontconfig
  # variable, which every program R starts would inherit (b15-release
  # F76, R-D63; verify-bundle.sh checks which files fontconfig loads).
  if [ -d "$TREE/etc/fonts" ]; then
    bad=""
    [ -s "$TREE/etc/fonts/fonts.conf" ] || bad="$bad etc/fonts/fonts.conf(missing)"
    ! grep -q '<include[^>]*>conf\.d</include>' "$TREE/etc/fonts/fonts.conf" 2>/dev/null ||
      bad="$bad etc/fonts/fonts.conf(includes conf.d, which fontconfig looks up in the build env)"
    ! grep -q 'FONTCONFIG' "$TREE/lib/R/etc/Renviron" || bad="$bad etc/Renviron($(grep 'FONTCONFIG' "$TREE/lib/R/etc/Renviron" | tr '\n' ' '))"
    # zig-fontconfig (wave 17, decision D: no vendored libfontconfig in
    # lib/): build.zig's own fonts.conf (installWrittenFontconfig): the
    # bundled fonts relative to it, the system's font directories, the
    # alias rules in conf.d, no absolute path but the system's and ~
    if [ -z "$(find "$TREE/lib" -maxdepth 1 -name 'libfontconfig*' 2>/dev/null)" ]; then
      grep -qF '<dir prefix="relative">../../fonts/liberation</dir>' "$TREE/etc/fonts/fonts.conf" ||
        bad="$bad etc/fonts/fonts.conf(no <dir prefix=\"relative\">../../fonts/liberation</dir>)"
      case "$OS" in linux) fc_sys=/usr/share/fonts ;; *) fc_sys=/System/Library/Fonts ;; esac
      grep -qxF "  <dir>$fc_sys</dir>" "$TREE/etc/fonts/fonts.conf" || bad="$bad etc/fonts/fonts.conf(no <dir>$fc_sys</dir>)"
      [ -s "$TREE/etc/fonts/conf.avail/30-zig-liberation-aliases.conf" ] || bad="$bad etc/fonts/conf.avail/30-zig-liberation-aliases.conf(missing)"
      [ ! -e "$TREE/etc/fonts/conf.d" ] || bad="$bad etc/fonts/conf.d(there: conda-forge's rules, not with zig-fontconfig)"
      fc_abs="$(grep -oE '<(dir|cachedir)>/[^<]*' "$TREE/etc/fonts/fonts.conf" | sed 's/^<[a-z]*>//' | grep -vE '^/(usr|System|Library|Network)/' || true)"
      [ -z "$fc_abs" ] || bad="$bad etc/fonts/fonts.conf(names $(echo $fc_abs))"
      if command -v xmllint > /dev/null 2>&1; then
        xmllint --noout "$TREE/etc/fonts/fonts.conf" 2> /dev/null || bad="$bad etc/fonts/fonts.conf(not well-formed XML)"
      fi
      fc_kind="build.zig's fonts.conf (zig-fontconfig: bundled fonts relative, $fc_sys; the aliases in conf.avail, loaded by patch 0021)"
    else
      [ -n "$(find "$TREE/etc/fonts/conf.d" -name '*.conf' 2>/dev/null)" ] || bad="$bad etc/fonts/conf.d(no .conf files)"
      fc_kind="etc/fonts/fonts.conf and conf.d"
    fi
    if [ -n "$bad" ]; then
      echo "error: fontconfig's configuration:$bad" >&2
      exit 1
    fi
    echo "== fontconfig verified: $fc_kind (for R's cairo module), no fontconfig variable in etc/Renviron"
  fi

  # tcltk (full): the vendored libtcl names only the build env's script
  # library, so the tree carries Tcl's and Tk's, and Tcl's modules, in
  # lib/ (Tk's and the modules are found beside Tcl's), and etc/Renviron
  # points TCL_LIBRARY at it (build.zig's installEnvRuntime).
  if [ -n "$(find "$TREE/lib/R/library/tcltk/libs" -name 'tcltk.*' 2>/dev/null)" ]; then
    bad=""
    for f in lib/tcl8.6/init.tcl lib/tk8.6/tk.tcl; do
      [ -s "$TREE/$f" ] || bad="$bad $f(missing)"
    done
    [ -n "$(find "$TREE/lib/tcl8" -name 'msgcat-*.tm' 2>/dev/null)" ] || bad="$bad lib/tcl8/*/msgcat-*.tm(missing)"
    grep -qxF 'R_ZIG_TCL_LIBRARY=${R_HOME}/../tcl8.6' "$TREE/lib/R/etc/Renviron" &&
      grep -qxF 'TCL_LIBRARY=${TCL_LIBRARY-${R_ZIG_TCL_LIBRARY}}' "$TREE/lib/R/etc/Renviron" ||
      bad="$bad etc/Renviron(no TCL_LIBRARY)"
    if [ -n "$bad" ]; then
      echo "error: tcltk's Tcl/Tk scripts:$bad" >&2
      exit 1
    fi
    echo "== Tcl/Tk scripts verified: lib/{tcl8.6,tk8.6,tcl8}, TCL_LIBRARY in etc/Renviron"
  fi
fi

# minimal: the point of the profile is what R does NOT link. No binary
# of R's own (libR, modules, base-package .so, bin/exec/R) may name a
# library from the graphics/ICU/OpenMP/libdeflate stacks. That is the
# part the configure profile controls; what third-party libraries drag
# in is reported, not failed: conda-forge's libcurl >= 8.21 links
# libpsl, which links ICU (and so libstdc++), on every platform — see
# pixi.toml's [feature.minimal] for the size cost and the pin that would
# avoid it. libstdc++ itself is R's own dependency on linux in every
# variant, minimal included (libR needs it, feat-linux-libstdcxx), so
# the list does not name it.
if [ "$VARIANT" = minimal ]; then
  excluded_re='lib(cairo|pango|harfbuzz|fontconfig|freetype|glib|gobject|gio|pixman|png|jpeg|tiff|X11|xcb|icu|omp|iomp|gomp|deflate)'
  r_bins="$WORK/r-bins.txt"
  find "$TREE/lib/R" -path "$TREE/lib/R/bin/toolchain" -prune -o \
    -type f \( -name '*.so' -o -name '*.dylib' -o -path '*/bin/exec/R' \) -print > "$r_bins"
  bad=""
  while IFS= read -r f; do
    hit="$(needed_of "$f" | grep -E "(^|/)$excluded_re" || true)"
    [ -z "$hit" ] || bad="$bad ${f#$TREE/}->$(echo $hit | tr ' ' ',')"
  done < "$r_bins"
  if [ -n "$bad" ]; then
    echo "error: minimal R links libraries its profile excludes:$bad" >&2
    exit 1
  fi
  echo "== minimal profile verified: $(wc -l < "$r_bins" | tr -d ' ') R binaries, none links graphics/ICU/OpenMP/libdeflate"
  transitive="$(ls "$TREE/lib" | grep -E "^$excluded_re" | tr '\n' ' ' || true)"
  [ -z "$transitive" ] || echo "   note: vendored as dependencies of third-party libs (not of R): $transitive"
fi

# Every ELF (linux) or 64-bit Mach-O (macOS) file in the tree, by magic
# number: R's own binaries, the vendored libraries in lib/ and rzig in
# lib/R/bin/toolchain. The list is collected first, then checked: an
# `exit 1` inside a `while read < <(find ...)` loop fires the EXIT trap's
# rm -rf while find is still walking (the first CI failure of the glibc
# check was a screenful of that noise after the real error line).
# In a conda env, R_HOME's only: r-zig-slim has no binary outside it
# (bin/R and bin/Rscript are scripts), and the env's other packages are
# conda-forge's, with their own floors (their __glibc dependency) and
# install names: in phase 4's upgrade test conda-forge's zig wrappers
# needed glibc 2.34 (linux) and macOS 15.7, sysroot_linux-64's libc
# 2.39, and ncurses names libtinfo by its path.
bin_list="$WORK/bin-list.txt"
bin_root="$TREE"; bin_where="the tree"
if [ -n "$conda_tree" ]; then bin_root="$TREE/$rh"; bin_where="R_HOME ($rh)"; fi
if [ "$OS" = linux ]; then
  find "$bin_root" -type f \( -name '*.so*' -o -perm -u+x \) \
    -exec sh -c 'head -c4 "$1" | od -An -tx1 | grep -q "7f 45 4c 46"' _ {} \; -print > "$bin_list"
else
  find "$bin_root" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \) \
    -exec sh -c 'head -c4 "$1" | od -An -tx1 | grep -q "cf fa ed fe"' _ {} \; -print > "$bin_list"
fi
n_bins="$(wc -l < "$bin_list" | tr -d ' ')"
[ "$n_bins" -gt 0 ] || { echo "error: no binaries found under $bin_root" >&2; exit 1; }

# Old-server guarantee (Linux only): fail if any shipped ELF requires glibc
# newer than the floor build.zig's target pin promises, 2.17, anywhere in
# the tree. This is the check side of the floor — a zig update or stray
# flag that raises the requirement should die here, not on a customer's
# old box.
#
# Until phase 3, lib/R/bin/toolchain had a tier of its own, conda-forge's
# linux baseline 2.28, for the env's tools build.zig copied there, which
# run only to compile (minimal's GNU make, which needs 2.17; until phase
# A5, 5f23127, coreutils' `realpath` too, which needed 2.28). It holds
# rzig and its link object alone now, both built for R's own target and
# so at the floor (feat-standalone-toolchain B19;
# feat-r-home-link-objects); make is the toolchain tree's, and
# verify-toolchain.sh keeps the 2.28 tier for it.
# objdump: conda-forge's binutils (pixi.toml).
if [ "$OS" = linux ] && ! command -v objdump > /dev/null 2>&1; then
  cannot_check "objdump unavailable; glibc ceiling not checked"
elif [ "$OS" = linux ]; then
  GLIBC_FLOOR="2.17"
  worst=""; worst_file=""; failed=0
  while IFS= read -r f; do
    # `|| true`: an ELF with no versioned glibc imports makes grep exit 1,
    # and env.sh's pipefail + set -e would silently kill the whole script
    # on that assignment (latent in the first version of this check too).
    ceil=$(objdump -T "$f" 2>/dev/null | grep -oE 'GLIBC_[0-9]+\.[0-9]+(\.[0-9]+)?' | sed 's/^GLIBC_//' | sort -uV | tail -1 || true)
    [ -z "$ceil" ] && continue
    if [ "$(printf '%s\n' "$ceil" "$GLIBC_FLOOR" | sort -V | tail -1)" != "$GLIBC_FLOOR" ]; then
      echo "error: $f requires GLIBC_$ceil > $GLIBC_FLOOR" >&2
      failed=1
    fi
    if [ -z "$worst" ] || [ "$(printf '%s\n' "$ceil" "$worst" | sort -V | tail -1)" = "$ceil" ]; then
      worst="$ceil"; worst_file="${f#$TREE/}"
    fi
  done < "$bin_list"
  [ "$failed" = 0 ] || exit 1
  if [ -z "$worst" ]; then
    cannot_check "objdump -T read no glibc version from any ELF file; glibc ceiling not checked"
  else
    echo "== glibc ceiling verified: worst $worst ($worst_file) <= floor $GLIBC_FLOOR, every ELF file of $bin_where"
  fi
fi

# No build-machine rpaths. Every RUNPATH/LC_RPATH entry in the tree must be
# relative to the file ($ORIGIN, @loader_path): zig records the build
# env's lib dir and zig-cache dirs unless told not to, which build.zig
# does (relRPaths, linkSibling). (That a package compiled with the tree
# records none, and loads, is verify-bundle.sh's: it compiles with the
# relocated copy.) Without the reader ($tree_reader, checked at the top)
# rpaths_of reads nothing, and the line below says so.
bad=""
while IFS= read -r f; do
  for rp in $(rpaths_of "$f"); do
    case "$rp" in '$ORIGIN'|'$ORIGIN/'*|@loader_path|@loader_path/*) ;; *) bad="$bad
  ${f#$TREE/}: $rp" ;; esac
  done
done < "$bin_list"
if [ -n "$bad" ]; then
  echo "error: build-machine rpaths in the tree:$bad" >&2
  exit 1
fi
echo "== rpaths verified: $n_bins binaries, all relative$tree_unread"

# linux: every DT_NEEDED is a bare name, found through those rpaths. lld
# records the path it was given for a library with no DT_SONAME (zig gives
# it the env's absolute one): conda-forge's libtcl and libtk have none,
# which build.zig works around for tcltk.so. Such an entry names the build
# machine, and the build's vendor walk does not see it. (macOS: the load
# command check below.)
if [ "$OS" = linux ]; then
  bad=""
  while IFS= read -r f; do
    for dep in $(needed_of "$f"); do
      case "$dep" in */*) bad="$bad
  ${f#$TREE/}: $dep" ;; esac
    done
  done < "$bin_list"
  if [ -n "$bad" ]; then
    echo "error: libraries named by path in DT_NEEDED:$bad" >&2
    exit 1
  fi
  echo "== DT_NEEDED verified: $n_bins binaries, every entry a bare name$tree_unread"
fi

# R's TLS stack private to R (private_tls, above), a tree that is not a
# conda env
[ -n "$conda_tree" ] || private_tls


# macOS: static libc++ (decided 2026-09-30): none of R's own binaries
# may depend on a shared C++ runtime. The vendored conda libraries in
# lib/ may (ICU links libc++ on macOS); they are not ours to build.
# linux: C++ is gcc's libstdc++ (feat-linux-libstdcxx): libR needs
# libstdc++.so.6 and libgcc_s.so.1 (build.zig's linkCxxRuntime), so its
# RUNPATH loads the tree's runtime first in every variant, the tree's
# lib/ has both (the build's vendor step), its libstdc++ offers at least the
# newest GLIBCXX version of the libstdc++ headers packages compile with
# (a safe bound: what the 15 headers compile needs at most
# GLIBCXX_3.4.32, CXX-STDLIB.md), and no R binary needs libc++
# (cxx_deps). The headers are libstdcxx-devel_linux-*'s (contract-test.sh
# and the compilers group take them from the env), and that package also
# has the same gcc's lib/gcc/<triple>/<version>/libstdc++.so.6, whose
# newest GLIBCXX_ is the bound: found through its conda-meta record, the
# tree's own if it is a conda env that has one, else the env's. No table
# of gcc versions to keep (Q6).
# glibcxx_max <file>: the newest GLIBCXX_3.4.N its version strings name.
glibcxx_max() {
  grep -ao 'GLIBCXX_3\.4\.[0-9]*' "$1" | sed 's/^GLIBCXX_//' | LC_ALL=C sort -t. -k3,3n | tail -n 1 || true
}
# devel_libstdcxx: the libstdc++.so.6 libstdcxx-devel_linux-* installed,
# "<package version> <path>", or nothing.
devel_libstdcxx() {
  local d m rel
  for d in ${conda_tree:+"$TREE/conda-meta"} "${CONDA_PREFIX:-}/conda-meta"; do
    for m in "$d"/libstdcxx-devel_linux-*-*.json; do
      [ -f "$m" ] || continue
      rel="$(grep -o '"lib/gcc/[^"]*/libstdc++\.so\.6"' "$m" | head -n 1 | tr -d '"' || true)"
      [ -n "$rel" ] && [ -f "${d%/conda-meta}/$rel" ] || continue
      m="${m##*/libstdcxx-devel_linux-}"; m="${m#*-}"
      echo "${m%%-*} ${d%/conda-meta}/$rel"; return 0
    done
  done
}
bad=""
n_r=0
while IFS= read -r f; do
  case "$f" in "$TREE"/lib/R/bin/toolchain/*) continue ;; "$TREE"/lib/R/*) ;; *) continue ;; esac
  n_r=$((n_r + 1))
  hit="$(cxx_deps "$f")"
  [ -z "$hit" ] || bad="$bad ${f#$TREE/}->$(echo $hit | tr ' ' ',')"
done < "$bin_list"
if [ -n "$bad" ]; then
  echo "error: R binaries depend on a shared $([ "$OS" = linux ] && echo libc++ || echo C++ runtime):$bad" >&2
  exit 1
fi
# linux with zig-libs (wave 17, decision C; build.zig's linkCxxRuntime):
# libR's only C++ is ICU's, on zig's static libc++ and libc++abi, hidden;
# libR needs neither libstdc++.so.6 nor libgcc_s.so.1, binds no
# GLIBCXX_/CXXABI_ version and exports no C++ runtime name. Packages' C++
# is zig's static libc++ too (rzig's only linux build); gcc's libstdc++ only
# under R_ZIG_ENV_LIBS, which links it into those packages itself.
zl_cxx=""
case "$PLAT" in
  linux-64) [ -d "${CONDA_PREFIX:-/nonexistent}/zig-libs/x86_64-linux-gnu/lib" ] && zl_cxx=1 ;;
  linux-aarch64) [ -d "${CONDA_PREFIX:-/nonexistent}/zig-libs/aarch64-linux-gnu/lib" ] && zl_cxx=1 ;;
esac
if [ "$OS" = linux ] && [ -n "$zl_cxx" ]; then
  libr="$TREE/lib/R/lib/libR.so"
  for so in libstdc++.so.6 libgcc_s.so.1; do
    if needed_of "$libr" | grep -qxF "$so"; then
      echo "error: lib/R/lib/libR.so needs $so: with zig-libs its ICU's C++ runtime is zig's static libc++ (build.zig's linkCxxRuntime, wave 17 decision C)" >&2; exit 1
    fi
  done
  n_ver="$(readelf -V --wide "$libr" | grep -cE 'Name: (GLIBCXX|CXXABI)_' || true)"
  [ "$n_ver" -eq 0 ] ||
    { echo "error: lib/R/lib/libR.so binds $n_ver GLIBCXX_/CXXABI_ versions (a C++ runtime from a shared library)" >&2; exit 1; }
  n_cxx="$(nm -D --defined-only "$libr" | awk '{print $NF}' | grep -cE '^(_ZNSt3__1|_ZSt|__cxa_|_Unwind_|_Zn[wa]|_Zd[la])' || true)"
  [ "$n_cxx" -eq 0 ] ||
    { echo "error: lib/R/lib/libR.so exports $n_cxx C++ runtime names (zig's libc++ is R's own copy, hideZigLibs)" >&2; exit 1; }
  echo "== C++ runtime verified: libR needs no libstdc++.so.6 or libgcc_s.so.1, binds no GLIBCXX_/CXXABI_ version and exports no C++ runtime name (ICU on zig's static libc++, zig-libs), none of $n_r R binaries needs libc++"
elif [ "$OS" = linux ]; then
  libr="$TREE/lib/R/lib/libR.so"
  for so in libstdc++.so.6 libgcc_s.so.1; do
    needed_of "$libr" | grep -qxF "$so" ||
      { echo "error: lib/R/lib/libR.so does not need $so (build.zig's linkCxxRuntime; feat-linux-libstdcxx)" >&2; exit 1; }
    # the conda build's prefix is the env, whose lib/ has them too
    [ -f "$TREE/lib/$so" ] ||
      { echo "error: lib/$so is missing: libR needs it (the build's vendor step copies libR's closure)" >&2; exit 1; }
  done
  # the newest GLIBCXX version the libstdc++ headers reference
  read -r hdr hdr_so <<< "$(devel_libstdcxx)" || true
  [ -n "${hdr_so:-}" ] ||
    { echo "error: no libstdcxx-devel_linux-* with its libstdc++.so.6 in ${conda_tree:+$TREE/conda-meta or }${CONDA_PREFIX:-<no CONDA_PREFIX>}/conda-meta: the libstdc++ headers' GLIBCXX version, which lib/libstdc++.so.6 must cover, is unknown (run it through pixi)" >&2; exit 1; }
  want="$(glibcxx_max "$hdr_so")"
  [ -n "$want" ] || { echo "error: ${hdr_so} names no GLIBCXX_3.4.N version" >&2; exit 1; }
  have="$(glibcxx_max "$TREE/lib/libstdc++.so.6")"
  if [ -z "$have" ] || version_gt "$want" "$have"; then
    echo "error: lib/libstdc++.so.6's newest version is GLIBCXX_${have:-<none>}, older than GLIBCXX_$want of the libstdc++ $hdr headers packages compile with (libstdcxx-devel's $hdr_so)" >&2
    exit 1
  fi
  echo "== C++ runtime verified: libR needs libstdc++.so.6 and libgcc_s.so.1 (lib/ has both, GLIBCXX_$have >= GLIBCXX_$want of the libstdc++ $hdr headers), none of $n_r R binaries needs libc++"
else
  echo "== C++ runtime verified: $n_r R binaries, none needs a shared libc++/libstdc++"
fi

# macOS deployment target: every Mach-O in the tree at or below
# MACOS_MIN (build.zig's macos_min; conda's vendored libraries are
# lower). A native target would stamp the build machine's version.
# Then the load commands: install names relative (packages copy libR's
# into their own load commands), dependencies relative or the system's,
# and R's own binaries take from the SDK's /usr/lib only what conda has
# no copy of: build.zig adds the SDK's lib dir last, and ahead of
# conda's it would bind -lz/-liconv/-lcurl to the SDK's older stubs.
if [ "$OS" = macos ]; then
  bad=""
  while IFS= read -r f; do
    if m="$(minos_over_floor "$f")"; then bad="$bad ${f#$TREE/}=$m"; fi
  done < "$bin_list"
  if [ -n "$bad" ]; then
    echo "error: Mach-O files above the macOS $MACOS_MIN floor:$bad" >&2
    exit 1
  fi
  echo "== macOS floor verified: $n_bins Mach-O files, minos <= $MACOS_MIN"
  bad=""
  while IFS= read -r f; do
    id="$(otool -D "$f" 2>/dev/null | tail -n +2)" || true
    case "$id" in ""|@rpath/*|@loader_path/*|@executable_path/*|[!/]*) ;; *) bad="$bad ${f#$TREE/}:id=$id" ;; esac
    for dep in $(needed_of "$f"); do
      [ "$dep" = "$id" ] && continue
      case "$dep" in @rpath/*|@loader_path/*|@executable_path/*|/usr/lib/*|/System/Library/*) ;; *) bad="$bad ${f#$TREE/}:$dep" ;; esac
      case "$f" in "$TREE"/lib/R/bin/toolchain/*) ;; "$TREE"/lib/R/*)
        case "$dep" in /usr/lib/libSystem.B.dylib|/usr/lib/libresolv.9.dylib|/usr/lib/libobjc.A.dylib) ;; /usr/lib/*) bad="$bad ${f#$TREE/}:$dep(SDK)" ;; esac ;;
      esac
    done
  done < "$bin_list"
  [ "$(otool -D "$TREE/lib/R/lib/libR.dylib" | tail -n +2)" = "@rpath/libR.dylib" ] || bad="$bad lib/R/lib/libR.dylib:id"
  if [ -n "$bad" ]; then
    echo "error: install names or load commands:$bad" >&2
    exit 1
  fi
  echo "== load commands verified: relative install names, no build-machine or SDK-stub dependencies"
fi

echo "== installed tree verified ($OS/$FLAVOR)"
