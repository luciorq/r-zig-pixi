#!/usr/bin/env bash
# R CMD config, rzig's config mode (patch 0010, zigbuild/tools/rzig/
# config.zig), against R's own src/scripts/config run with make: the same
# stdout, stderr and exit status for every case below
# (feat-config-rzig PLAN.md). R's script is the reference only; the tree
# does not ship it. Both run under R CMD, with R CMD's environment:
# `R CMD config ...` against `R CMD sh <R's script> ...`, so make and sh
# must be on the PATH R CMD gives: the build-tools group's in the compile
# tree (R_HOME/bin/toolchain/usr/bin; on unix the host's serve too). On
# Windows those are r-zig's own since build 15: busybox-w32's sh and GNU
# make built for Windows32 (zigbuild/make, with its patch 0001: MSYS2's
# make's shell lists), native programs; this script runs under the pixi
# env's MSYS2 bash (m2-bash, scripts/env.sh).
#
# Cases: no arguments, -h/--help, -v/--version, every variable the script
# accepts (and its Windows-only ones, unknown here), --all, --cppflags,
# --ldflags, an unknown, a defunct and a second variable, an empty
# argument, --no-user-files and --no-site-files, and the user's and
# site's files: ~/.R/Makevars, ~/.R/Makevars-$R_PLATFORM,
# R_MAKEVARS_USER, R_MAKEVARS_SITE (set to a file, set empty), with
# assignments that override, append, quote and refer to the environment;
# export, unexport, `export` alone, .EXPORT_ALL_VARIABLES and vpath, and
# the variables make sets itself (CURDIR, MAKELEVEL, SHELL, ...);
# backslash paths from the environment and from a Makevars, with SHELL
# exported and not (b15-native CX-J1); on Windows also R started from a
# Windows environment, with a recipe's view (b15-native ND-J6). HOME is
# a fresh directory. On unix also the Windows branch of both
# (R_OSTYPE=windows): its help text and variables. Then what only make
# can answer ($(shell), define, !=, MAKEFLAGS, MAKEFILE_LIST, a glob):
# rzig exits 2 and names the file and line (the user's decision of
# 2026-11-13), where make answers.
#
# Usage: config-parity.sh [TREE]   (default: env.sh's prefix, the tree
# zig-build.sh installed). Called by zig-contract.sh on the compile tree.
. "$(dirname "$0")/env.sh"

TREE="${1:-$PREFIX}"
if command -v cygpath > /dev/null 2>&1; then TREE="$(cygpath -u "$TREE")"; fi
if [ "$OS" = windows ]; then R="$TREE/$RH/bin/R.exe"; else R="$TREE/$RH/bin/R"; fi
test -x "$R" || { echo "error: no R at $R: run 'pixi run build' first" >&2; exit 1; }
script="$SRC_DIR/src/scripts/config"
test -f "$script" || { echo "error: no $script: run 'pixi run fetch' first" >&2; exit 1; }
if grep -q 'r-zig' "$script"; then
  echo "error: $script carries an r-zig change; the reference is R's own script" >&2; exit 1
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/config-parity.XXXXXX")"
work_sh="$work"   # as this script's bash spells it (Windows: /tmp/...)
trap 'rm -rf "$work"' EXIT
# Windows: one spelling (C:/...) for rzig and for R's script under
# busybox's sh and make, in the long form: GitHub's runners have
# TEMP=C:\Users\RUNNER~1\..., and make's CURDIR (the process's directory)
# comes back in the long form
if command -v cygpath > /dev/null 2>&1; then work="$(cygpath -m -l "$work")"; fi
export HOME="$work/home"
mkdir -p "$HOME/.R"
# the caller's settings, as the recipe tests reset them (test-env.R):
# a user Makevars, make's flags and, on Windows, R_CUSTOM_TOOLS_PATH
# (another userland's make and sh before the tree's under R CMD)
unset R_MAKEVARS_USER R_MAKEVARS_SITE MAKEFLAGS R_CUSTOM_TOOLS_PATH
cd "$work"

fail=0
n=0
skipped=""
# Windows: this script's MSYS2 bash spells the scratch directory /tmp/...
# (GitHub's runners: the Temp directory) or /c/...; rzig and R's script
# under busybox's sh and make, native programs, print the native
# spellings they get (C:\... from R, C:/... for CURDIR and sh's pwd). The
# values are the same directory, so each output has the scratch
# directory's spellings replaced by <work> (and a backslash after it by a
# slash) before the comparison.
norm_paths() {
  [ "$OS" = windows ] || return 0
  local f wm
  wm="$(cygpath -m "$work")"
  for f in "$@"; do
    WU="$work_sh" WU2="$(cygpath -u "$work")" WM="$wm" WW="$(cygpath -w "$work")" \
    WD="/$(printf '%s' "${wm%%:*}" | tr 'A-Z' 'a-z')${wm#?:}" awk '
      function rep(s, f,   o, i) { o = ""; while (f != "" && (i = index(s, f)) > 0) { o = o substr(s, 1, i - 1) "<work>"; s = substr(s, i + length(f)) } return o s }
      { $0 = rep($0, ENVIRON["WW"]); $0 = rep($0, ENVIRON["WM"]); $0 = rep($0, ENVIRON["WU"]); $0 = rep($0, ENVIRON["WU2"]); $0 = rep($0, ENVIRON["WD"]); gsub(/<work>\\/, "<work>/"); print }' "$f" > "$f.n" && mv "$f.n" "$f"
  done
}
# compare <label> <args...>: R CMD config <args> against R's script
compare() {
  local label="$1"; shift
  local rc_a=0 rc_b=0
  "$R" CMD config "$@" > a.out 2> a.err || rc_a=$?
  "$R" CMD sh "$script" "$@" > b.out 2> b.err || rc_b=$?
  norm_paths a.out b.out a.err b.err
  n=$((n + 1))
  if [ "$rc_a" != "$rc_b" ] || ! cmp -s a.out b.out || ! cmp -s a.err b.err; then
    fail=$((fail + 1))
    echo "MISMATCH [$label] R CMD config $*: exit $rc_a (rzig) vs $rc_b (make)" >&2
    diff b.out a.out >&2 || true
    diff b.err a.err >&2 || true
  fi
}

# the Windows branch, on unix: R_OSTYPE=windows for both (bin/R sets
# unix's, so it is set inside R CMD)
compare_win() {
  local label="$1"; shift
  local rc_a=0 rc_b=0
  "$R" CMD sh -c 'R_OSTYPE=windows exec "$R_HOME/bin/toolchain/rzig" config "$@"' rzig "$@" > a.out 2> a.err || rc_a=$?
  "$R" CMD sh -c 'R_OSTYPE=windows exec sh "$0" "$@"' "$script" "$@" > b.out 2> b.err || rc_b=$?
  n=$((n + 1))
  if [ "$rc_a" != "$rc_b" ] || ! cmp -s a.out b.out || ! cmp -s a.err b.err; then
    fail=$((fail + 1))
    echo "MISMATCH [$label] (R_OSTYPE=windows) config $*: exit $rc_a (rzig) vs $rc_b (make)" >&2
    diff b.out a.out >&2 || true
    diff b.err a.err >&2 || true
  fi
}

# every variable the script knows: the names --all prints, from R's script
vars="$("$R" CMD sh "$script" --all | sed -n 's/^\([A-Za-z0-9_]*\) =.*/\1/p')"
[ "$(echo "$vars" | wc -w)" -gt 60 ] || { echo "error: R's script printed too few variables: $vars" >&2; exit 1; }

cases() {
  local tag="$1"
  compare "$tag" --all
  for v in $vars COMPILED_BY LOCAL_SOFT R_TOOLS_SOFT OBJDUMP; do compare "$tag" "$v"; done
}

compare base
compare base --help
compare base -h
compare base --version
compare base -v
compare base --cppflags
compare base --ldflags
compare base CC --ldflags
compare base NOPE
compare base CXX11
compare base CPP
compare base CC CXX
compare base --no-user-files
compare base "" CC
compare base --no-site-files --no-user-files CC
cases base

# ~/.R/Makevars: override, append, quotes, the environment, a lazy $(shell)
cat > "$HOME/.R/Makevars" <<'EOF'
CFLAGS += -g "-DQ=a  b" $$HOME '-DS=x  y'
CXX17 = ccache g++ -std=gnu++17
LDFLAGS = -L/opt/x\ y/lib
FC := $(FC) -O0
NEVER = $(shell echo never printed)
ifeq ($(R_OSTYPE),unix)
LTO = -flto=thin
endif
EOF
cases home-Makevars
compare home-Makevars --no-user-files CFLAGS
compare home-Makevars --ldflags

# ~/.R/Makevars-$R_PLATFORM comes first
plat="$("$R" CMD sh -c 'echo "$R_PLATFORM"')"
printf 'CFLAGS = -O0 -platform\n' > "$HOME/.R/Makevars-$plat"
compare platform CFLAGS
compare platform CXX17

# R_MAKEVARS_USER beats both; R_MAKEVARS_SITE, set to a file or empty
printf 'CFLAGS = -O1 -user\nCC += -DUSER\n' > "$work/user.mk"
printf 'CFLAGS += -site\nCC = site-cc\nCXX = site-cxx\n' > "$work/site.mk"
export R_MAKEVARS_USER="$work/user.mk"
compare user CFLAGS
compare user CC
export R_MAKEVARS_SITE="$work/site.mk"
compare site CFLAGS
compare site CC
compare site CXX
compare site --no-site-files CC
compare site --no-user-files --no-site-files CC
cases site
export R_MAKEVARS_SITE=""
compare site-empty CXX
unset R_MAKEVARS_SITE

# what make exports to config.mk's echo, and the variables make sets
# itself (CURDIR, MAKELEVEL, SHELL, MAKECMDGOALS)
mk_case() {
  printf '%s\n' "$1" > "$work/user.mk"
  compare "make: $1" CFLAGS
}
mk_case 'export FOO = bar
CFLAGS = -D$$FOO'
mk_case 'FOO = bar
export FOO BAZ
BAZ = q
CFLAGS = -D$$FOO ${BAZ} $$BAZ'
mk_case 'FOO = bar
CFLAGS = -D$$FOO'
mk_case 'export
FOO = bar
CFLAGS = -D$$FOO $$CC $$OBJC $$CURDIR'
mk_case '.EXPORT_ALL_VARIABLES:
FOO = bar
CFLAGS = -D$$FOO'
mk_case 'export FOO = bar
unexport FOO
unexport HOME
CFLAGS = -D$$FOO $$HOME'
mk_case 'export
unexport
FOO = bar
CFLAGS = -D$$FOO'
mk_case 'HOME = /x
override R_HOME = /y
CFLAGS = $$HOME $$R_HOME $$VAR'
mk_case 'CFLAGS = $(MAKE) $(MAKELEVEL) $$MAKELEVEL $(CURDIR) $(origin MAKELEVEL) $(origin CURDIR) $(flavor CURDIR)'
# $(SHELL): make's default shell, /bin/sh on unix; GNU make for Windows
# (the build tools' since build 15) names the sh.exe it finds on PATH,
# C:/.../usr/bin/sh.exe, as rzig does (config.zig windowsShell; backlog
# N15-10). An unexported $$SHELL on Windows is left out: it is what R's
# caller exported, and busybox's sh sets /bin/sh when R's caller is a
# Windows environment without one (b15-native F40)
if [ "$OS" != windows ]; then
  mk_case 'CFLAGS = $(SHELL) $$SHELL $(.SHELLFLAGS) $(MAKECMDGOALS)'
else
  mk_case 'CFLAGS = $(SHELL) $(.SHELLFLAGS) $(MAKECMDGOALS)'
  skipped=1
fi
mk_case 'export SHELL
CFLAGS = $$SHELL'
mk_case 'vpath %.c src
CFLAGS = ok "*" '"'"'?'"'"' \['
printf 'CC = $(MAKECMDGOALS)\n' > "$work/user.mk"
compare "make: MAKECMDGOALS" --all
MAKELEVEL=3 mk_case 'CFLAGS = $(MAKELEVEL) $$MAKELEVEL'
# LOCAL_SOFT and R_TOOLS_SOFT written with backslashes (backlog N15-20):
# Makeconf.win's lines give make and rzig the value with `/`, and a
# recipe the exported one
if [ "$OS" = windows ]; then
  LOCAL_SOFT='C:\zl\x86_64-windows-gnu' compare "LOCAL_SOFT written with backslashes" LOCAL_SOFT
  LOCAL_SOFT='C:\zl\a' R_TOOLS_SOFT='D:\t\b' compare "R_TOOLS_SOFT written with backslashes" R_TOOLS_SOFT
  LOCAL_SOFT='C:\zl\a' R_TOOLS_SOFT='D:\t\b' mk_case 'CFLAGS = $$LOCAL_SOFT $$R_TOOLS_SOFT'
fi

# Backslash paths (b15-native CX-J1): JAVA_HOME, which make takes from
# the environment (GitHub's Windows runners set it; Makeconf.win does not),
# with and without a space, and in the 8.3 form with a `~`; Makevars
# values with a double quote, with a `~` (an 8.3 name, a `~` word), and
# with none, `\~` and `\!` escaped. On Windows the build tools' make, as
# MSYS2's (Rtools'), starts echo itself for a line with no shell
# metacharacter (`~` and `!` among them, make's patch 0001) and keeps a
# backslash before an ordinary character (rzig's shellwords.zig
# .msys_make); sh, which gets every other line, reads it as an escape, as
# make on unix does. A trailing backslash, which make for Windows drops
# and rzig on unix leaves to make (exit 2), on Windows only. Each with
# SHELL exported and not: make for Windows takes no SHELL from the
# environment (make 4.4.1's variable.c), nor do MSYS2's and unix make.
printf '%s\n' 'FFLAGS = -IC:\inc\x -DP=C:\p\q' 'CFLAGS = -I"C:\Program Files\inc" -LC:\lib\x $(FFLAGS)' \
  'FCFLAGS = -IC:\PROGRA~1\inc -DT=a\~b a\!b' 'CXXFLAGS = -DT=a\~b a\!b -IC:\inc\x' 'OBJCFLAGS = ~/inc -I~/x' > "$work/user.mk"
export R_MAKEVARS_USER="$work/user.mk"
shell_was="${SHELL-}" shell_exp="$(printenv SHELL || true)"
for sh_env in unset exported; do
  if [ "$sh_env" = unset ]; then unset SHELL; else export SHELL="${shell_was:-/bin/sh}"; fi
  for jh in 'C:\hostedtoolcache\windows\Java_Temurin-Hotspot_jdk\17.0.21-100000002\x64' \
            'C:\Program Files\Java\jdk 17\x64' 'C:\PROGRA~1\Java\jdk-17'; do
    JAVA_HOME="$jh" compare "backslash, SHELL $sh_env" JAVA_HOME
  done
  JAVA_HOME='C:\Program Files\Java\jdk 17\x64' compare "backslash, SHELL $sh_env" --all
  for v in FFLAGS CFLAGS FCFLAGS CXXFLAGS OBJCFLAGS; do compare "backslash, SHELL $sh_env" "$v"; done
  if [ "$OS" = windows ]; then
    JAVA_HOME='C:\jdk\17\' compare "backslash, SHELL $sh_env" JAVA_HOME
  fi
done
SHELL="$shell_was"
[ -n "$shell_exp" ] || export -n SHELL
unset R_MAKEVARS_USER
rm -f "$HOME/.R/Makevars-$plat" "$HOME/.R/Makevars"

# R started from a Windows environment (b15-native ND-J6, F77): from
# PowerShell, cmd, RStudio or Git for Windows' bash, whose Path, ComSpec
# or ProgramData is mixed case. Until build 19 the tree's sh was
# busybox-w32's, which took such an environment for a Windows one and
# upper-cased every name (windows_env). Since build 20 the sh that R CMD
# starts (for R's script and configure.win, and make for a recipe line)
# is rzig's, which keeps a Windows environment's names as they are
# (only PATH, PATHEXT, SYSTEMROOT, WINDIR, COMSPEC, PROGRAMFILES,
# COMMONPROGRAMFILES, SYSTEMDRIVE, TEMP and TMP are upper-cased; the
# applets' README, "On Windows"), and values keep their backslashes, so a
# value sh expands (`~`, `$$JAVA_HOME`) or passes on to make
# ($(JAVA_HOME) in R's script) is C:\... as R CMD config prints it. Here
# R runs with ProgramData mixed case, HOME a backslash path outside the
# scratch directory (as R sets it when unset), and a lower-case probe
# that must arrive under its own spelling. R CMD config against R's
# script and against a recipe (R CMD make).
if [ "$OS" = windows ]; then
  r_exe="$R" pd="${PROGRAMDATA:-C:\ProgramData}" winhome='C:\r-zig-parity\home'
  winparent() {
    ( unset PROGRAMDATA
      export ProgramData="$pd" HOME="$winhome" rzig_parity_winenv=1
      exec "$r_exe" "$@" )
  }
  # R CMD config OBJCFLAGS against a recipe's `@echo $(OBJCFLAGS)`; R
  # CMD config's answer is R's values, backslashes kept, or the
  # comparison would prove nothing
  compare_recipe() {
    local rc_a=0 rc_b=0
    "$R" CMD config OBJCFLAGS > a.out 2> a.err || rc_a=$?
    "$R" CMD make -s -f "$work/recipe.mk" > b.out 2> b.err || rc_b=$?
    n=$((n + 1))
    if [ "$(cat a.out)" != "$winhome/inc $JAVA_HOME" ]; then
      echo "error: R CMD config OBJCFLAGS printed '$(cat a.out)', not '$winhome/inc $JAVA_HOME'" >&2
      exit 1
    fi
    if [ "$rc_a" != "$rc_b" ] || ! cmp -s a.out b.out; then
      fail=$((fail + 1))
      echo "MISMATCH [$1] R CMD config OBJCFLAGS: exit $rc_a (rzig) vs $rc_b (a recipe under R CMD make)" >&2
      diff b.out a.out >&2 || true
      cat b.err >&2
    fi
  }
  R=winparent
  # two probes, each a plain word: R CMD's command line passes through
  # cmd.exe, where a | or & in the script would be cmd's
  probe="$("$R" CMD sh -c 'echo "$rzig_parity_winenv"' || true)"
  probe_uc="$("$R" CMD sh -c 'echo "${RZIG_PARITY_WINENV-unset}"' || true)"
  if [ "$probe" != 1 ] || [ "$probe_uc" != unset ]; then
    echo "error: R started with ProgramData mixed case: R CMD sh did not see the probe under its own spelling, so the tree's sh (rzig's) did not keep a Windows environment's names as they are (probe '$probe', expected 1; upper-cased '$probe_uc', expected unset)" >&2
    exit 1
  fi
  printf '%s\n' 'OBJCFLAGS = ~/inc $$JAVA_HOME' > "$work/user.mk"
  printf '%s\n' "include $work/user.mk" 'all: ; @echo $(OBJCFLAGS)' > "$work/recipe.mk"
  export R_MAKEVARS_USER="$work/user.mk"
  jh='C:\hostedtoolcache\windows\Java_Temurin-Hotspot_jdk\17.0.21-100000002\x64'
  for v in JAVA_HOME OBJCFLAGS --all; do JAVA_HOME="$jh" compare "Windows-environment parent" "$v"; done
  JAVA_HOME="$jh" compare_recipe "Windows-environment parent"
  unset R_MAKEVARS_USER
  R="$r_exe"
fi

if [ "$OS" != windows ]; then
  compare_win windows --help
  compare_win windows --all
  for v in COMPILED_BY LOCAL_SOFT R_TOOLS_SOFT OBJDUMP MAKE CC; do compare_win windows "$v"; done
fi

# What only make can answer: rzig exits 2 and names the construct, the
# file and the line; make answers (the user's decision, no fallback).
need_make() {
  local file="$1" line="$2" var="$3" rc=0
  "$R" CMD config "$var" > a.out 2> a.err || rc=$?
  n=$((n + 1))
  if [ "$rc" != 2 ] || [ -s a.out ] || ! grep -q "^R CMD config: $file:$line: " a.err; then
    fail=$((fail + 1))
    echo "MISMATCH [needs make] R CMD config $var with $file: exit $rc, not 2 with '$file:$line'" >&2
    cat a.out a.err >&2
  fi
}
export R_MAKEVARS_USER="$work/shell.mk"
printf 'X = 1\nCFLAGS := $(shell echo -O1)\n' > "$work/shell.mk"
need_make "$work/shell.mk" 2 CC
printf 'CC = $(shell echo cc)\n' > "$work/shell.mk"
need_make "$work/shell.mk" 1 CC
printf '\ndefine F\nx\nendef\n' > "$work/shell.mk"
need_make "$work/shell.mk" 2 CC
printf 'A != echo a\n' > "$work/shell.mk"
need_make "$work/shell.mk" 1 CC
printf 'CC = $(MAKEFLAGS)\n' > "$work/shell.mk"
need_make "$work/shell.mk" 1 CC
printf '\nCC = cc $$MAKEFLAGS\n' > "$work/shell.mk"
need_make "$work/shell.mk" 2 CC
printf 'CC = $(MAKEFILE_LIST)\n' > "$work/shell.mk"
need_make "$work/shell.mk" 1 CC
printf 'CC = cc *.c\n' > "$work/shell.mk"
need_make "$work/shell.mk" 1 CC
unset R_MAKEVARS_USER

if [ "$fail" != 0 ]; then
  echo "error: R CMD config differs from R's script in $fail of $n cases" >&2
  exit 1
fi
echo "== R CMD config (rzig) matches R's script with make in all $n cases, and exits 2 where only make can answer${skipped:+ (the unexported \$\$SHELL case left out on Windows)}"
