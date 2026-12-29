# Shared environment for build scripts. Source this; do not execute it.
# Every tool referenced here comes from the pixi environment (conda-forge).
set -euo pipefail

# A record of the command that ends a script (b15-release F72, R-D57):
# on windows-11-arm, pixi tasks ended with status 1 and no message
# (F-R3-1). Off unless R_ZIG_ERRTRAP_DIR names a directory, as the
# windows-11-arm legs of build-r.yaml and stress.yaml set it
# ($RUNNER_TEMP\errtrap, uploaded when the job fails; cygpath makes
# Windows' D:\... /d/...). When set -e then ends the script at a failed
# command, the ERR trap appends one record to <dir>/errtrap.<pid>.log:
# the time (UTC), the status, the file and line, the call chain, the
# command, the PIDs, and whether stderr was still open (`printf '' >&2`,
# which writes no byte: a pipe whose reader is gone passes it, and bash
# dies of SIGPIPE on a write to it, before any ERR). errtrace takes the
# trap into functions (else set -e ends a script inside one unrecorded).
# Command substitutions and subshells get it too and write nothing:
# errexit is off in a command substitution, and a failure there ends the
# script, if at all, through the command around it (`x="$(...)"`), which
# is recorded. The trap prints nothing and changes no exit status (bash
# restores $? after a trap; errexit is ignored in the handler, whose
# call ends in `|| :`, and its record's stderr is /dev/null). An
# explicit `exit N` is not a failed command and leaves no record.
# bootgate's key leaves the variable out (build.zig's volatile_env).
#
# Two more records when set (b16 T4, B16-D14; F-R3-1 round 6 had none:
# bash ended there with no failed command). A watcher: env.sh, sourced
# at the top level of the script that bash runs (not `bash -c`, not a
# subshell or function), starts the script again as its child with
# _RZ_WATCH_CHILD=1, waits and ends as the child ended: the same status,
# and a death by signal 1-15 raised again on itself. The script runs
# once, in the child; the lines before `. env.sh` run twice, in the
# watcher too (today only fetch-zig's `unset ZIG_BIN`): they must stay
# idempotent, with no output, `cd`, `shift` or other effect. The child
# has the stdio, the watcher /dev/null (and, since build 20, copies of
# the stdio for a rerun, below); INT and QUIT, which bash ignores
# in an async child, are reset; HUP, INT and TERM sent to the watcher go
# to the child. The child unsets _RZ_WATCH_CHILD, so a script it runs
# gets a watcher of its own. <dir>/watch.<watcher pid>.log: a start line
# (pids, time, script, args), the child's end line (its EXIT trap: a
# `trap` function keeps it ahead of the script's own EXIT action), the
# child's job line as bash reports it ("Done", "Exit N", or the signal:
# "Broken pipe", "Terminated", "Killed"), the forwarded signals, the end
# time, `times`. A start line with no end: the watcher died too (a
# process tree killed). On MSYS a child ended by TerminateProcess
# (taskkill /F) reads as "Done", status 0 (delta VM): with no end line
# the watcher ends with 1 there. Hence the rule: a script that sources
# env.sh must not end by exec of a program that is not an env.sh script
# (exec skips the EXIT trap, so success reads as killed: rc 1 on MSYS;
# zig-recommended.sh ran zig so, b16 review 1). exec in a subshell is
# fine; exec of an env.sh script ends with that script's watcher's end
# line. Known differences: one bash more per script (about 10 ms on
# Linux); a KILL of the watcher alone leaves the child running; `trap -p
# EXIT` shows the end line's call. And a SIGPIPE trap in the script's
# shell: a record (the signal, the command, the call chain, fd 0-2) in
# <dir>/errtrap.<pid>.log, then SIGPIPE raised again, so the status
# stays 141. A builtin's write to a dead stdout, silent when unset, then
# prints bash's own "write error: Broken pipe" on stderr. A SIGPIPE
# ignored at entry cannot be trapped: the write fails with status 1 and
# the ERR trap records it. Bash older than 4 (macOS /bin/bash 3.2) gets
# none of these records, the variable set or not: there the ERR trap's
# handler ended bash with status 1 and an empty record (build 15's too;
# omicron, b16 T4).
#
# And one rerun (build 20; F-R3-1b, runs 47158575322, 47158542943,
# 47509672454, 50417057726): when the child ended with a nonzero status
# and never reached its own end, the watcher starts the script once
# more. "Never reached its own end": no child end line, so its EXIT
# trap did not run; set -e, `exit N` and every message a script prints
# before them run it, so a failure that printed its error is not run
# again. What is left is a script ended from outside: on MSYS the "Done"
# with no end line above (how=killed, RC-I33), elsewhere a signal such
# as KILL. Not after a signal the watcher forwarded, nor a death by
# HUP, INT, TERM (someone stopped it) or PIPE (its reader is gone: a
# rerun would write to it again). The watcher keeps the caller's stdio
# on fds of its own (10 and up), and the rerun's child gets them again;
# on that stderr one line says that it is a rerun and why (on GitHub
# also a ::warning:: annotation), and the record gets a "== watch
# rerun" line. A second failure is the result, whatever it is. A
# rerun may repeat what the first run already wrote to stdout, so a
# caller that reads a script's stdout as data takes its last line
# (`zig="$(pixi run fetch-zig | tail -n 1)"`). Like
# the rest, on only with R_ZIG_ERRTRAP_DIR (the windows-11-arm legs).
if [ -n "${R_ZIG_ERRTRAP_DIR:-}" ] && [ "${BASH_VERSINFO[0]}" -ge 4 ]; then
  _rz_errtrap_dir="$R_ZIG_ERRTRAP_DIR"
  if command -v cygpath > /dev/null 2>&1; then
    _rz_errtrap_dir="$(cygpath -u "$R_ZIG_ERRTRAP_DIR" 2> /dev/null)" || _rz_errtrap_dir="$R_ZIG_ERRTRAP_DIR"
  fi
  # absolute: the child's end line is written after the script's cd
  case $_rz_errtrap_dir in /*) ;; *) _rz_errtrap_dir="$PWD/$_rz_errtrap_dir" ;; esac
  _rz_watch_child="${_RZ_WATCH_CHILD-}"
  unset _RZ_WATCH_CHILD
  if [ -d "$_rz_errtrap_dir" ]; then
    # The watcher: never returns. Its globals: _rz_wf (the record),
    # _rz_wchild (the child's pid), _rz_wsig (the forwarded signals),
    # _rz_win, _rz_wout, _rz_werr (the caller's stdio), _rz_wclosed
    # (those of fds 0-2 the caller had closed), _rz_wlc and _rz_wlcset
    # (the caller's LC_ALL), for a rerun's child.
    _rz_watch() {
      local x="" ts="" rc=0 n="" how=unknown line="" last="" ended=no try=1 msg=""
      local re='^\[[0-9]+\][-+ ]*[0-9]+ +(Done|Exit [0-9]+) '
      case $- in *x*) x=-x ;; esac
      # the child: the script again, with the caller's stdio (a closed fd
      # closed again; none of the watcher's own fds) and LC_ALL
      _rz_wstart() {
        # the copies closed inside, not on the subshell: bash 3.2 (macOS)
        # parses this file and rejects a {var} redirection after `)`
        # shellcheck disable=SC2030 # LC_ALL is the child's only
        (
          exec {_rz_win}<&- {_rz_wout}>&- {_rz_werr}>&-
          trap - INT QUIT
          for n in $_rz_wclosed; do exec {n}>&-; done
          if [ -n "$_rz_wlcset" ]; then LC_ALL="$_rz_wlc"; else unset LC_ALL; fi
          export _RZ_WATCH_CHILD=1
          exec "$BASH" ${x:+"$x"} "$0" "$@"
        ) 0<&"$_rz_win" 1>&"$_rz_wout" 2>&"$_rz_werr" &
        _rz_wchild=$!
      }
      # a closed fd (F72's closed stderr) cannot be copied: /dev/null in
      # its place, and the child gets it closed
      _rz_wclosed=""
      if [ -e /dev/fd/0 ]; then exec {_rz_win}<&0; else exec {_rz_win}< /dev/null; _rz_wclosed+=" 0"; fi
      if [ -e /dev/fd/1 ]; then exec {_rz_wout}>&1; else exec {_rz_wout}> /dev/null; _rz_wclosed+=" 1"; fi
      if [ -e /dev/fd/2 ]; then exec {_rz_werr}>&2; else exec {_rz_werr}> /dev/null; _rz_wclosed+=" 2"; fi
      exec 0< /dev/null 1> /dev/null 2> /dev/null
      set +eu
      # shellcheck disable=SC2031 # the watcher's LC_ALL, the caller's
      _rz_wlc="${LC_ALL-}" _rz_wlcset="${LC_ALL+set}"
      LC_ALL=C
      _rz_wf="$_rz_errtrap_dir/watch.$$.log"
      _rz_wsig=""
      TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
      # the start line before the first child, whose own end line must
      # come after it: a child that fails at once and writes its end line
      # first would read as ended from outside and be run again
      {
        printf '== watch start %s watcher=%s ppid=%s epoch=%s\n' "$ts" "$$" "$PPID" "${EPOCHREALTIME-}"
        printf 'script: %s args: %s\npwd: %s bash: %s\n' "$0" "$*" "$PWD" "$BASH_VERSION"
      } >> "$_rz_wf"
      _rz_wstart "$@"
      printf 'child: %s\n' "$_rz_wchild" >> "$_rz_wf"
      # shellcheck disable=SC2329 # run by the traps below
      _rz_wfwd() {
        _rz_wsig="${_rz_wsig:+$_rz_wsig,}$1"
        kill -s "$1" "$_rz_wchild"
      }
      trap '_rz_wfwd HUP' HUP
      trap '_rz_wfwd INT' INT
      trap '_rz_wfwd TERM' TERM
      trap 'jobs -l >> "$_rz_wf"' CHLD
      while :; do
        # wait returns early (status > 128) for a forwarded signal: again
        while :; do
          n="$_rz_wsig"
          wait "$_rz_wchild"
          rc=$?
          [ "$rc" -gt 128 ] && [ "$_rz_wsig" != "$n" ] || break
        done
        # from this watcher's start (or rerun) line only: a pid used again
        # (MSYS) appends to an earlier watcher's record
        how=unknown last="" ended=no
        while IFS= read -r line; do
          case $line in
            "== watch start "*" watcher=$$ "* | "== watch rerun "*" watcher=$$ "*) last="" ended=no ;;
            '['*) last="$line" ;;
            '== child end'*) ended=yes ;;
          esac
        done < "$_rz_wf"
        if [[ $last =~ $re ]]; then
          how="exit"
        elif [ -n "$last" ]; then
          how=signal
        fi
        # MSYS: a child ended by TerminateProcess reads as "Done", status 0
        # (b16 T4, delta VM); with no end line it did not end itself: 1
        case ${OSTYPE-} in
          msys* | cygwin*) [ "$how$rc$ended" != exit0no ] || { how=killed; rc=1; } ;;
        esac
        # the rerun (build 20, F-R3-1b): once, for a child that never
        # reached its own end, unless it was stopped or lost its reader
        [ "$try" = 1 ] && [ "$rc" != 0 ] && [ "$ended" = no ] && [ -z "$_rz_wsig" ] || break
        case $rc in 129 | 130 | 141 | 143) break ;; esac
        try=2
        TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
        msg="env.sh: running $0 once more: it ended with status $rc ($how) before its own end (no EXIT trap ran, no message: the silent end of F-R3-1b); this is the rerun, and its status is the result"
        # PIPE ignored here only: a dead stderr fails the write, not the watcher
        (
          trap '' PIPE
          printf '%s\n' "$msg" >&"$_rz_werr"
          [ "${GITHUB_ACTIONS-}" != true ] || printf '::warning title=env.sh rerun::%s\n' "$msg" >&"$_rz_werr"
        ) 2> /dev/null || :
        printf '== watch rerun %s watcher=%s after rc=%s how=%s epoch=%s\n' "$ts" "$$" "$rc" "$how" "${EPOCHREALTIME-}" >> "$_rz_wf"
        _rz_wstart "$@"
        printf 'child: %s\n' "$_rz_wchild" >> "$_rz_wf"
      done
      TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
      {
        printf '== watch end %s rc=%s how=%s ended=%s forwarded=%s runs=%s epoch=%s\n' "$ts" "$rc" "$how" "$ended" "${_rz_wsig:-none}" "$try" "${EPOCHREALTIME-}"
        times
      } >> "$_rz_wf"
      # the end line for a watcher above, as when a child execs a script
      [ ! -f "$_rz_errtrap_dir/watch.$PPID.log" ] ||
        printf '== child end rc=%s watcher=%s epoch=%s\n' "$rc" "$$" "${EPOCHREALTIME-}" >> "$_rz_errtrap_dir/watch.$PPID.log"
      if [ "$how" = signal ] && [ "$rc" -gt 128 ] && [ "$rc" -le 143 ]; then
        n=$((rc - 128))
        trap - "$n"
        kill -n "$n" "$$"
      fi
      exit "$rc"
    }
    # _rz_watch_done: env.sh sourced again in the same shell starts none
    if [ "$_rz_watch_child" != 1 ] && [ -z "${_rz_watch_done-}" ] && [ "${#BASH_SOURCE[@]}" = 2 ] &&
      [ "${BASH_SOURCE[1]}" = "$0" ] && [ "$BASH_SUBSHELL" = 0 ] && [ -f "$0" ]; then
      _rz_watch "$@"
    fi
    _rz_watch_done=1
    # The child's end line in its watcher's record, from the EXIT trap;
    # `trap ACTION EXIT` and `trap - EXIT` of the script keep it first.
    # $? stays the script's: `f && :` fails with no ERR and no errexit.
    if [ "$_rz_watch_child" = 1 ]; then
      _rz_endf="$_rz_errtrap_dir/watch.$PPID.log"
      _rz_end() {
        [ "${BASHPID:-$$}" != "$$" ] ||
          printf '== child end rc=%s epoch=%s\n' "$1" "${EPOCHREALTIME-}" 2> /dev/null >> "$_rz_endf" || :
        return "$1"
      }
      trap() {
        local dd="" a s
        if [ "${1-}" = -- ]; then dd=--; shift; fi
        # `trap EXIT` alone resets it, as `trap - EXIT`; names in any case
        if [ "$#" = 1 ] && [ "${BASHPID:-$$}" = "$$" ]; then
          case ${1^^} in EXIT | 0 | SIGEXIT)
            builtin trap -- '_rz_end "$?" && :' EXIT
            return
            ;;
          esac
        fi
        if [ "${BASHPID:-$$}" != "$$" ] || [ "$#" -lt 2 ] || { [ -z "$dd" ] && [[ $1 == -?* ]]; }; then
          builtin trap ${dd:+"$dd"} "$@"
          return
        fi
        a="$1"
        shift
        for s in "$@"; do
          case ${s^^} in
            EXIT | 0 | SIGEXIT)
              if [ "$a" = - ]; then
                builtin trap -- '_rz_end "$?" && :' EXIT
              else
                builtin trap -- '_rz_end "$?" && :'$'\n'"$a" EXIT
              fi
              ;;
            *) builtin trap -- "$a" "$s" || return ;;
          esac
        done
      }
      builtin trap '_rz_end "$?" && :' EXIT
    fi
    # Once: a second SIGPIPE (the write error message to a dead stderr)
    # ran it again inside the first on macOS, where that kill then ended
    # bash with exit 141, not the signal (omicron, bash 5.3.0).
    _rz_sigpipe() {
      [ -z "${_rz_sigpipe_on-}" ] || return 0
      _rz_sigpipe_on=1
      local chain="" ts="" fds="" i fd t
      for ((i = 1; i < ${#FUNCNAME[@]}; i++)); do
        chain="$chain ${FUNCNAME[i]-}@${BASH_SOURCE[i]-}:${BASH_LINENO[i - 1]-}"
      done
      # fd 0-2 as the script has them, before the record's redirections
      for fd in 0 1 2; do
        if [ -t "$fd" ]; then t="tty"; elif [ -p "/dev/fd/$fd" ]; then t="pipe"; elif [ -f "/dev/fd/$fd" ]; then t="file"; elif [ -e "/dev/fd/$fd" ]; then t="other"; else t="none"; fi
        if [ -e "/proc/$$/fd/$fd" ]; then t="$t:$(readlink "/proc/$$/fd/$fd" 2> /dev/null)" || :; fi
        fds="$fds $fd:$t"
      done
      {
        TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
        printf '== sigpipe %s sig=%s\n' "$ts" "${BASH_TRAPSIG-}"
        printf 'command: %s\n' "${BASH_COMMAND//$'\n'/\\n}"
        printf 'chain:%s\n' "$chain"
        printf 'pid: %s ppid: %s bashpid: %s\n' "$$" "$PPID" "${BASHPID-}"
        printf 'fd:%s\n' "$fds"
        printf 'script: %s pwd: %s bash: %s opts: %s epoch: %s\n' "$0" "$PWD" "$BASH_VERSION" "$-" "${EPOCHREALTIME-}"
      } 2> /dev/null >> "$_rz_errtrap_dir/errtrap.$$.log" || :
      builtin trap - PIPE
      kill -s PIPE "$$"
      exit 141
    }
    trap _rz_sigpipe PIPE
    # $1 status, $2 line, $3 command, $4 PIPESTATUS
    _rz_errtrap() {
      case $- in *e*) ;; *) return 0 ;; esac
      [ "$BASH_SUBSHELL" = 0 ] || return 0
      local probe=ok fd2=none chain="" ts="" i
      printf '' >&2 || probe=failed
      if [ -t 2 ]; then fd2="tty"; elif [ -p /dev/fd/2 ]; then fd2="pipe"; elif [ -f /dev/fd/2 ]; then fd2="file"; elif [ -e /dev/fd/2 ]; then fd2="other"; fi
      {
        for ((i = 1; i < ${#FUNCNAME[@]}; i++)); do
          chain="$chain ${FUNCNAME[i]-}@${BASH_SOURCE[i]-}:${BASH_LINENO[i - 1]-}"
        done
        TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
        printf '== errtrap %s rc=%s pipestatus=%s\n' "$ts" "$1" "$4"
        printf 'at: %s:%s\n' "${BASH_SOURCE[1]-}" "$2"
        printf 'command: %s\n' "${3//$'\n'/\\n}"
        printf 'chain:%s\n' "$chain"
        printf 'BASH_SOURCE: %s\nBASH_LINENO: %s\nFUNCNAME: %s\n' "${BASH_SOURCE[*]:1}" "${BASH_LINENO[*]}" "${FUNCNAME[*]:1}"
        printf 'pid: %s ppid: %s bashpid: %s\n' "$$" "$PPID" "${BASHPID-}"
        printf "stderr: printf '' >&2 %s, fd 2 %s\n" "$probe" "$fd2"
        printf 'script: %s pwd: %s bash: %s opts: %s epoch: %s\n' "$0" "$PWD" "$BASH_VERSION" "$-" "${EPOCHREALTIME-}"
      } 2> /dev/null >> "$_rz_errtrap_dir/errtrap.$$.log"
    }
    set -o errtrace
    trap '_rz_errtrap "$?" "$LINENO" "$BASH_COMMAND" "${PIPESTATUS[*]-}" || :' ERR
  fi
fi

ROOT="${PIXI_PROJECT_ROOT:?run scripts through 'pixi run <task>'}"
R_VERSION="${R_VERSION:?set in pixi.toml [activation.env]}"

# On Windows (msys bash) normalize C:\... to /c/... — GNU tar treats a
# colon in a path as a remote-host spec, and mixed separators confuse make.
if command -v cygpath >/dev/null 2>&1; then
  ROOT="$(cygpath -u "$ROOT")"
fi

# One R per platform (runtime-capabilities RC-D4): no variant and no
# flavor. Every target builds what it can (build.zig's targetFeatures),
# and what a user has is what is installed: the base, and the add-ons
# below (ADDONS). The BLAS is chosen when R runs (libRblas is a
# dispatcher, b16 T7).

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) OS=windows ;;
  Darwin) OS=macos ;;
  Linux) OS=linux ;;
  *) OS=unknown ;;
esac

# The platform, as conda names it (linux-64, linux-aarch64, osx-64,
# osx-arm64, win-64, win-arm64), and the archive format: the archives'
# names say both (feat-standalone-toolchain B17). On Windows not uname:
# the MSYS2 tools are x86_64 binaries, which Windows on ARM runs under
# emulation, so their uname says x86_64 there; PROCESSOR_IDENTIFIER is
# the machine's ("ARMv8 (64-bit) Family 8 ..." on ARM).
case "$OS-$(uname -m)" in
  linux-x86_64) PLAT=linux-64 ;;
  linux-*) PLAT="linux-$(uname -m)" ;;
  macos-x86_64) PLAT=osx-64 ;;
  macos-*) PLAT="osx-$(uname -m)" ;;
  windows-*) case "${PROCESSOR_IDENTIFIER:-}" in ARM*) PLAT=win-arm64 ;; *) PLAT=win-64 ;; esac ;;
  *) PLAT=unknown ;;
esac
# The platform pixi installed this environment for (conda-meta/pixi's
# resolved_platform) must be PLAT: pixi installs an environment that does
# not list the machine's platform for one the machine emulates, with a
# WARN only (win-arm64 -> win-64; stress run 43773932212, whose x64 zig
# then compiled for x64 against an arm64 R: chore-release-11 findings 26
# and 29), and R built there, its zig and its libraries are that other
# platform's. Not on macOS: an osx-64 environment under Rosetta on an
# arm64 Mac is a supported setup there (its zig, R and libraries are all
# osx-64, and rzig names osx-64 as the target), and the shell may run as
# either arch (the wheel env has no bash of its own). No pixi
# environment (rattler-build's, a plain conda env): nothing to compare.
# The subdir read is the one in the resolved_platform block.
pixi_meta="${CONDA_PREFIX:-}/conda-meta/pixi"
if [ -n "${CONDA_PREFIX:-}" ] && command -v cygpath > /dev/null 2>&1; then pixi_meta="$(cygpath -u "$CONDA_PREFIX")/conda-meta/pixi"; fi
if [ "$OS" != macos ] && [ -n "${CONDA_PREFIX:-}" ] && [ -f "$pixi_meta" ] && [ "$PLAT" != unknown ]; then
  env_plat="$(sed -n '/"resolved_platform"/,/}/s/^ *"subdir": *"\([^"]*\)".*/\1/p' "$pixi_meta" | sed -n 1p)"
  if [ -n "$env_plat" ] && [ "$env_plat" != "$PLAT" ]; then
    echo "error: pixi installed the environment ${PIXI_ENVIRONMENT_NAME:-$CONDA_PREFIX} for $env_plat on this $PLAT machine, under emulation (pixi falls back to it when the environment's features do not list $PLAT, or --platform asked for it): R, zig and the libraries there are $env_plat's" >&2
    exit 1
  fi
fi
if [ "$OS" = windows ]; then ARCHIVE_EXT=zip; else ARCHIVE_EXT=tar.gz; fi
# A group archive's extension (B17): the compilers group's is .tar.xz on
# every platform since phase 6, B13: with zig and flang it was over
# 150 MB in gzip (PHASE6 open point L); the base and build-tools keep
# ARCHIVE_EXT. rzig's groups.zig (archiveExt) is the reference, as its
# text is (B35); this follows it, and verify-bundle checks they agree.
group_ext() { if [ "$1" = compilers ]; then echo tar.xz; else echo "$ARCHIVE_EXT"; fi; }

# R_HOME in a prefix: lib/R on unix. On Windows this MUST NOT be "lib/R":
# NTFS is case-insensitive, and a real conda/pixi env already has a
# top-level "Lib" (capital L, Python's stdlib) by the time R installs —
# "mkdir -p $PREFIX/lib/R" silently resolves into that SAME directory,
# dumping R's entire tree inside Python's site-packages and leaving it
# nowhere PATH-visible (found via a real `pixi add`-installed env; never
# reproduced by this project's own dist/ test runs, which have no
# pre-existing Python Lib to collide with). "Library/" is the standard
# conda-forge convention for non-Python Windows packages and doesn't
# collide with anything.
if [ "$OS" = windows ]; then RH=Library/lib/R; else RH=lib/R; fi
# RARCH: R's R_ARCH, the sub-architecture directory under bin, etc,
# modules and each package's libs. gnuwin32's WIN=64 gives /x64 on
# x86_64; R for aarch64 Windows has no sub-architecture (WIN=, CRAN's
# layout), and unix has none.
case "$PLAT" in win-64) RARCH=/x64 ;; *) RARCH= ;; esac

BUILD_DIR="$ROOT/build"
SRC_DIR="$BUILD_DIR/R-$R_VERSION"
OBJ_DIR="$BUILD_DIR/obj-$R_VERSION"
# Every tree and every archive has one top directory, R-<ver>-zig
# (feat-standalone-toolchain B1, B36): the R tree is dist/r/R-<ver>-zig,
# the toolchain tree (the groups' directories, B30)
# dist/toolchain/R-<ver>-zig, the recommended packages' tree
# dist/recommended/R-<ver>-zig.
TOP="R-$R_VERSION-zig"
# R_INSTALL_PREFIX override: the conda recipe installs into rattler's $PREFIX
PREFIX="${R_INSTALL_PREFIX:-$ROOT/dist/r/$TOP}"
TOOLCHAIN_PREFIX="${R_TOOLCHAIN_PREFIX:-$ROOT/dist/toolchain/$TOP}"
# R's recommended packages (zig-recommended.sh): a tree of their own.
# The conda build (zigbuild/conda/stage.zig) passes its prefix, the env,
# to that build itself.
RECOMMENDED_PREFIX="${R_RECOMMENDED_PREFIX:-$ROOT/dist/recommended/$TOP}"
R_HOME_DIR="$PREFIX/$RH"
# The toolchain groups (feat-standalone-toolchain B38) and the directories
# under R_HOME/bin/toolchain each one holds (B20, B23, B24): compilers,
# zig/ (upstream zig, B4), flang/ (flang-zig, B9), openmp/ and on linux
# libstdcxx/ (libstdc++'s C++ headers, feat-linux-libstdcxx); build-tools,
# usr/ (make and zip, Windows also busybox-w32 and pkgconf, all built from
# source; b15 decision ND-D1 a: until build 14 Windows' usr/ was MSYS2's
# tools, with etc/, MSYS's mount table, and native/, the opt-in native
# set) and on linux and macOS rcmd/'s pkgconf (R CMD's own tools, beside
# the base's rcmd/patch and rcmd/curl; wave 19, W18-MS-D5 a); Windows'
# binutils are rzig's own names since feat-win-zig-binutils, the base's;
# extras, cmake/ (zig-cmake's files from the env: bin/cmake and
# share/cmake-<v>/, feat-extras-group; wave 19 W19-CM d). Only those that exist count: a group's
# archive holds its directories that the toolchain tree has
# (package-standalone.sh).
TOOLCHAIN_GROUPS="compilers build-tools extras"
group_dirs() {
  case "$1" in
    compilers) echo "zig flang openmp libstdcxx" ;;
    build-tools) echo "usr rcmd" ;;
    extras) echo "cmake" ;;
    *) echo "error: no toolchain group named '$1'" >&2; return 1 ;;
  esac
}
# The add-ons (runtime-capabilities RC-D4, RC-D6): the files of the one
# R tree that are not the base's, by the add-on table
# (zigbuild/addons.tsv): graphics (the cairo module, the fonts and their
# configuration), translations and tcltk. Each is a standalone archive of
# its own, unpacked over the base (package-standalone.sh), and a conda
# package (recipe/recipe.yaml); the names here are the table's, in its
# order.
ADDONS_TSV="$ROOT/zigbuild/addons.tsv"
# R's sub-architecture for zigbuild/tools/addons.zig, without the slash
# $RARCH starts with: MSYS turns an argument like /x64 into a Windows
# path before a Windows program (zig) gets it
ADDONS_RARCH="${RARCH#/}"; ADDONS_RARCH="${ADDONS_RARCH:-none}"
ADDONS="$(awk -F'\t' '!/^#/ && NF == 4 && $1 != "addon" && !seen[$1]++ { printf "%s%s", sep, $1; sep = " " }' "$ADDONS_TSV")"
# addon_files [--dirs] <tree> <name>: the files of an add-on, or of
# `base` (every file no add-on has), in the R tree <tree>, relative to
# it, sorted; with --dirs the directories above them too, an archive's
# members (zigbuild/tools/addons.zig, which reads the table).
addon_files() {
  local dirs=() tree
  if [ "$1" = --dirs ]; then dirs=(--dirs); shift; fi
  tree="$1"
  if command -v cygpath > /dev/null 2>&1; then tree="$(cygpath -m "$tree")"; fi
  [ -n "$ZIG" ] || { echo "error: no zig for zigbuild/tools/addons.zig, which lists an add-on's files" >&2; return 1; }
  (cd "$ROOT" && "$ZIG" run zigbuild/tools/addons.zig -- list zigbuild/addons.tsv "$tree" --os "$OS" --r-arch "$ADDONS_RARCH" ${dirs[@]+"${dirs[@]}"} "$2")
}
# addon_check [--conda] <tree>: the table against the tree; fails, with
# a line per fault, when a row of this OS names no file or two add-ons
# name one. --conda: a conda env, held to the table's `all` rows only
# (the `tree` rows name what a standalone tree has copies of).
addon_check() {
  local conda=() tree
  if [ "$1" = --conda ]; then conda=(--conda); shift; fi
  tree="$1"
  if command -v cygpath > /dev/null 2>&1; then tree="$(cygpath -m "$tree")"; fi
  [ -n "$ZIG" ] || { echo "error: no zig for zigbuild/tools/addons.zig" >&2; return 1; }
  (cd "$ROOT" && "$ZIG" run zigbuild/tools/addons.zig -- check zigbuild/addons.tsv "$tree" --os "$OS" --r-arch "$ADDONS_RARCH" ${conda[@]+"${conda[@]}"})
}
# Whether two directories are one, by real path: samePhysicalDir, which
# sets prefix_is_env in R's build.zig and zigbuild/toolchain/build.zig,
# for the scripts that must agree with them (zig-toolchain.sh; PHASE5
# Cc1). One that does not exist, such as a
# prefix not made yet, or an empty name is another. Windows: MSYS bash may
# be handed C:\..., C:/... or /c/..., with 8.3 short names, and NTFS
# ignores case, so the long Windows form (cygpath -m -l), lower-cased, is
# compared there.
same_dir() {
  local d r=()
  for d in "$1" "$2"; do
    [ -n "$d" ] && [ -d "$d" ] || return 1
    d="$(cd "$d" && pwd -P)" || return 1
    if [ "$OS" = windows ]; then d="$(cygpath -m -l "$d" | tr '[:upper:]' '[:lower:]')"; fi
    r+=("$d")
  done
  [ "${r[0]}" = "${r[1]}" ]
}
# The compile tree (PHASE3 open point B (a); scripts/compile-tree.sh): a
# copy of the R tree with the toolchain tree's group directories,
# but zig/ and flang/, in its R_HOME/bin/toolchain. contract, pkg-parity
# and stress compile packages with it [phase3-P3-5], since the R tree is
# the base alone (B19) and a package's configure and makefiles run the
# build-tools group's usr/bin (B25). Under build/, not dist/: it
# never ships.
COMPILE_TREE="$BUILD_DIR/compile-tree/$TOP"
# The compilers configure-only.sh's capture runs: rzig, built there on its
# own, as zig-cc, zig-cxx, zig-ar and zig-ranlib (backlog M-17). gen-subst.sh
# turns this path into @ZR_TOOLCHAIN@; it must not be below OBJ_DIR,
# SRC_DIR or PREFIX, which gen-subst.sh replaces first.
TOOLCHAIN="$BUILD_DIR/capture-rzig/bin"

# macOS defaults to 256 open files; zig's linker opens every object of
# libR at once (~300+) and fails with ProcessFdQuotaExceeded without this.
ulimit -n 4096 2>/dev/null || true

# Hermetic PATH: only the pixi environment, plus /usr/bin:/bin as last
# resort for kernel-level needs (#!/bin/sh shebangs inside generated
# scripts resolve absolutely anyway). Keeps host tools like a user TeX
# or ~/.local/bin out of configure's sight.
if [ "$OS" != windows ] && [ -n "${CONDA_PREFIX:-}" ]; then
  # BUILD_PREFIX: in a rattler-build/conda-build run the compilers live
  # in a separate build env — keep it on PATH there.
  export PATH="$CONDA_PREFIX/bin${BUILD_PREFIX:+:$BUILD_PREFIX/bin}:/usr/bin:/bin"
  # zig-libs' tools after the env's own bin and before the system's
  # (wave 17): zig-xz's xz, which package-standalone.sh's .tar.xz and
  # verify-helpers.sh's extraction run. conda-forge's xz left the unix
  # envs with one R (only Windows' env has it), and macOS has no xz of
  # its own; a runner's /usr/bin/xz is not this env's.
  for _zl_bin in "$CONDA_PREFIX"/zig-libs/*/bin; do
    if [ -x "$_zl_bin/xz" ]; then PATH="$CONDA_PREFIX/bin:$_zl_bin:${PATH#"$CONDA_PREFIX/bin:"}"; break; fi
  done
  unset _zl_bin
  export PATH
fi

# The zig the scripts run (zig-build.sh, rzig's test.sh, verify-bundle's
# compiles): ZIG_BIN, else zig on PATH, the env's (conda-forge's). rzig
# finds the same one in a dev tree (zigbuild/tools/rzig/find_zig.zig): it
# looks in the toolchain's zig/ and the tree's bin/ before PATH, and a dev
# tree has no zig in either (feat-standalone-toolchain B2, B34): the
# compile tree leaves zig/ out (C12). A standalone tree, with the
# compilers archive extracted, finds TC/zig/zig there (phase 5). R builds
# with conda-forge's zig and with upstream zig, the ziglang.org release,
# which PyPI's ziglang is (feat-no-host-paths F4): with ZIG_BIN=<its path>
# (`pixi run fetch-zig` prints one) the pipeline tasks that run zig
# (build, check, rzig-test, contract, verify-package, toolchain,
# toolchain-test) build, compile and test with it. Not conda-package,
# whose rattler-build gives the recipe a clean environment and so its
# build env's zig, nor wheel-test, which compiles with the venv's
# ziglang. On Windows conda-forge's real binary is <arch>-w64-mingw32-zig
# (x86_64 on win-64, aarch64 on win-arm64):
# its `zig` is a .bat, which MSYS bash cannot run.
# Empty with no zig at all (scripts that run none still work).
#
# Always an absolute path, so that it names the same zig from every
# directory: rzig resolves ZIG_BIN from its working directory, which R
# CMD and verify-bundle's compiles change, and quietly looks further
# (in a dev tree: PATH's zig, the env's) when it finds nothing there. So
# a bare name in ZIG_BIN is looked up on PATH, a relative path is taken
# from here (the project root, where pixi runs tasks), a ZIG_BIN that
# does not run stops here, and ZIG_BIN is exported as the result (C:/...
# on Windows, as fetch-zig prints it), the file that builds R and keys its
# caches below.
if [ -n "${ZIG_BIN:-}" ]; then
  case "$ZIG_BIN" in
    */*|*\\*) ZIG="$ZIG_BIN" ;;
    *) ZIG="$(command -v "$ZIG_BIN" || true)" ;;
  esac
else
  ZIG="$(command -v zig || command -v x86_64-w64-mingw32-zig || command -v aarch64-w64-mingw32-zig || true)"
fi
case "$ZIG" in
  ''|/*|[A-Za-z]:[/\\]*) ;;
  *) ZIG="$PWD/${ZIG#./}" ;;
esac
if [ -n "${ZIG_BIN:-}" ]; then
  if ! "$ZIG" version > /dev/null 2>&1; then
    echo "error: ZIG_BIN=$ZIG_BIN names no zig that runs (from $PWD)" >&2
    exit 1
  fi
  if command -v cygpath > /dev/null 2>&1; then ZIG="$(cygpath -m "$ZIG")"; fi
  export ZIG_BIN="$ZIG"
fi

# zig's caches: inside the workspace, not in $HOME, and one per zig. zig's
# cache knows zig's version, not which build of it, so conda-forge's
# 0.16.0 and upstream's 0.16.0 handed each other their objects (2026-10-04:
# one checkout gave a tree of upstream's LLD over conda clang's cached C
# objects). The key is the cksum (CRC and size) of the zig binary and of
# the LLVM libraries beside it, cheap and portable: another build of zig
# at the same path, as a pixi update installs, gets caches of its own
# too, and so does an update of only the libLLVM and libclang-cpp that
# conda-forge's zig loads from <env>/lib (libllvm21 and libclang-cpp21.1
# were rebuilt 2026-10-06). Upstream's zig and conda-forge's win-64 zig
# have LLVM linked in: no LLVM library is beside them, and their keys
# stay as before.
zig_key_files=("$ZIG")
for f in "$(dirname "$ZIG")"/../lib/libLLVM[.-]* "$(dirname "$ZIG")"/../lib/libclang-cpp[.-]*; do
  [ -f "$f" ] && [ ! -L "$f" ] && zig_key_files+=("$f")
done
zig_key="$({ cat "${zig_key_files[@]}" | cksum; } 2>/dev/null | tr ' ' -)" || zig_key=""
export ZIG_GLOBAL_CACHE_DIR="$BUILD_DIR/zig-cache/zig-${zig_key:-none}/global"
export ZIG_LOCAL_CACHE_DIR="$BUILD_DIR/zig-cache/zig-${zig_key:-none}/local"

njobs() {
  nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4
}

# The CRAN of the package tests (contract-test.sh, pkg-parity.sh,
# hermetic-check.sh): a dated Posit Package Manager snapshot, so that a
# CRAN release cannot turn them red with no change here (b15-rzig RV11,
# chore-review-consistency N5). It serves the sources and R 4.6's Windows
# binaries (hermetic-check's win.binary step) as CRAN had them that day.
# The date moves at each release; set R_ZIG_CRAN to test against another
# (https://cloud.r-project.org: today's CRAN). The stress suite does not
# read it: today's CRAN by default, as it measures what users meet;
# stress.R --cran (stress.yaml's cran input) takes a date (b16 T5).
export R_ZIG_CRAN="${R_ZIG_CRAN:-https://packagemanager.posit.co/cran/2026-12-23}"

# macOS deployment target: build.zig's macos_min, rzig's
# "<arch>-native.13.0". The checks assert every Mach-O is at or below it.
MACOS_MIN=13.0
# zig's own floor: zig 0.17 supports macOS 15 and later (std.Target's
# default range), and the zig binary of PyPI's ziglang 0.17.1 wheel, the
# compilers group's zig/, says minos 15.0. It still builds R and packages
# for MACOS_MIN; only compiling needs macOS 15 (feat-zig-017).
ZIG_MACOS_MIN=15.0
# A Mach-O file's minos (LC_BUILD_VERSION; LC_VERSION_MIN_MACOSX on old
# files), empty when it has neither. A universal file has one per slice
# (otool -l lists every slice); this prints the highest, so no slice
# escapes the floor checks.
macho_minos() {
  otool -l "$1" 2>/dev/null | awk '
    function gt(a, b,   x, y, i) { split(a, x, "."); split(b, y, ".")
      for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
      return 0 }
    /cmd LC_BUILD_VERSION/      { b = 1; next }
    /cmd LC_VERSION_MIN_MACOSX/ { v = 1; next }
    (b && $1 == "minos") || (v && $1 == "version") {
      if (m == "" || gt($2, m)) m = $2
      b = 0; v = 0 }
    END { if (m != "") print m }'
}
# True when version $1 is above $2 (MAJOR.MINOR[.PATCH]), without sort -V.
version_gt() {
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
    exit 1 }'
}

# R's Fortran compiler: flang, flang-pixi's flang-zig, on every platform
# (pixi.toml), as build.zig requires it. No other compiler is looked for.
fortran_compiler() {
  if command -v flang >/dev/null 2>&1; then echo flang
  elif command -v flang-new >/dev/null 2>&1; then echo flang-new
  else
    echo "error: no flang in the pixi environment: R's Fortran needs flang-pixi's flang-zig (pixi.toml)" >&2
    return 1
  fi
}
