#!/bin/bash
# compat/conda-install-test.sh: does this R install R packages from conda
# packages, refuse the files it must refuse, and name its user library by
# its build line? (R patches 0001 and 0030; feat-just-works P86, P87.)
#
#   compat/conda-install-test.sh RSCRIPT BIN SUBDIR [WORK]
#
#   RSCRIPT  the Rscript of the R under test (the R beside it runs R CMD INSTALL)
#   BIN      an output directory of compat/binary.R for this platform (a
#            few packages are enough; every dependency must be in it or
#            in the R's own library)
#   SUBDIR   this platform's conda subdir (linux-64, osx-arm64, win-64, ...)
#   WORK     a scratch directory (default: a new one under TMPDIR); it is
#            emptied first and left in place for reading
#
# PYTHON names the Python that runs compat/channel.py and the test's http
# server (3.14 or newer; default python3). Nothing else is needed: R unpacks
# and checks the files with its own code. The channels are made with
# --private-test, without notices, which are no matter for the installation.
# NOTICES (optional) names the --out of compat/notices.py for BIN: then they
# have them, and a check looks for them in R's library. What cannot be passed
# on is then left out.
# RECOMMENDED (optional) names a library that holds R's recommended
# packages, for an R without them; else the packages that need one are
# installed and counted, not loaded.
# One line per check, "ok ..." or "FAIL ..."; exit status 1 when one failed.
set -u
[ $# -ge 3 ] || { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
RS=$1; BIN=$2; SUB=$3
WORK=${4:-$(mktemp -d "${TMPDIR:-/tmp}/conda-install-test.XXXXXX")}
PY=${PYTHON:-python3}
RB=$(dirname "$RS")/R
case $SUB in win-*) OTHER=linux-64 ;; *) OTHER=win-64 ;; esac
rm -rf "$WORK"; mkdir -p "$WORK" || exit 2
WORK=$(cd "$WORK" && pwd)
case $(uname -s) in MINGW* | MSYS* | CYGWIN*) WORK=$(cygpath -m "$WORK"); here=$(cygpath -m "$here") ;; esac
fails=0
say() { echo "$1"; case $1 in FAIL*) fails=$((fails + 1)) ;; esac; }

# this R's build line (r46a1): the number after "a" is channel.py's --abi
line=$("$RS" --vanilla -e 'cat(tools:::.rzig_conda_line())' 2> /dev/null)
abi=${line##*a}
case $line in r[0-9]*a[0-9]*) ;; *) echo "FAIL setup: this R has no build line (tools:::.rzig_conda_line): '$line'"; exit 1 ;; esac

port=$("$PY" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])') || exit 2
url=http://127.0.0.1:$port
case ${NOTICES:-} in "") with=(--private-test) ;; *) with=("--notices=$NOTICES" --leave-out-refused) ;; esac
pack() { "$PY" -I "$here/channel.py" --bin="$BIN" "${with[@]}" "$@" > "$WORK/pack.log" 2>&1 || { echo "FAIL setup: channel.py $*"; tail -n 3 "$WORK/pack.log"; exit 1; }; }
pack --out="$WORK/chan1" --subdir="$SUB" --abi="$abi"                              # the good channel
pack --out="$WORK/chanU" --subdir="$SUB" --abi="$abi" --base-url="$url/chanU"      # File: full URLs
pack --out="$WORK/chan0" --subdir="$SUB"                                           # no build line
pack --out="$WORK/chanM" --subdir="$OTHER" --abi="$abi"                            # another platform
# the file of the package that conda-install-test.R takes for one: jsonlite, or the index's first
files=$(sed -n 's/^File: //p' "$WORK/chan1/$SUB/PACKAGES")
one=$(echo "$files" | grep -E '^rz-[a-z]+-jsonlite-' | head -n 1)
[ -n "$one" ] || one=$(echo "$files" | head -n 1)
cp -R "$WORK/chan1" "$WORK/chanT"                                                  # one changed byte
"$PY" -c 'import sys; p = sys.argv[1]; b = bytearray(open(p, "rb").read()); b[len(b) // 2] ^= 1; open(p, "wb").write(b)' "$WORK/chanT/$SUB/$one"
cp -R "$WORK/chan1" "$WORK/chanN"                                                  # an index without SHA256
grep -v '^SHA256:' "$WORK/chanN/$SUB/PACKAGES" > "$WORK/chanN/$SUB/PACKAGES.t" && mv "$WORK/chanN/$SUB/PACKAGES.t" "$WORK/chanN/$SUB/PACKAGES"
rm -f "$WORK/chanN/$SUB/PACKAGES.gz"

(cd "$WORK" && exec "$PY" -m http.server "$port" --bind 127.0.0.1 > "$WORK/http.log" 2>&1) &
srv=$!
trap 'kill $srv 2> /dev/null' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do
  "$PY" -c 'import sys, urllib.request; urllib.request.urlopen(sys.argv[1]).read()' "$url/chan1/$SUB/PACKAGES" 2> /dev/null && break
  "$PY" -c 'import time; time.sleep(1)'
done

unset R_INSTALL_TAR TAR R_LIBS R_LIBS_USER R_PROFILE R_PROFILE_USER R_ENVIRON R_ENVIRON_USER
checks="contriburl repos-file repos-http repos-url file-index-url sha256-file sha256-http no-sha256 build-line"
[ -n "${NOTICES:-}" ] && checks="$checks notices" || checks="$checks repos-old"   # --private-test writes the old place too
for c in $checks; do
  "$RS" --vanilla "$here/conda-install-test.R" "$c" "$WORK" "$url" "$SUB" > "$WORK/$c.out" 2> "$WORK/$c.log"
  grep -E '^    ' "$WORK/$c.out"   # the packages a FAIL is about, with their errors
  out=$(tr -d '\r' < "$WORK/$c.out" | grep -E '^(ok|FAIL) ' | tail -n 1)
  say "${out:-FAIL $c: no result (see $WORK/$c.log)}"
done

# R CMD INSTALL of single files: nothing may be left in the library on a refusal
single() { # NAME FILE WANT-STATUS MESSAGE
  local lib=$WORK/lib-$1 rc got
  rm -rf "$lib"; mkdir "$lib"
  "$RB" CMD INSTALL -l "$lib" "$2" > "$WORK/$1.log" 2>&1; rc=$?
  got=$(ls "$lib" | wc -l | tr -d ' ')
  if [ "$3" = 0 ]; then
    grep -qE '^extraneous file|^files? .*(is|are) missing|wrong (SHA256|MD5)' "$WORK/$1.log" && rc="$rc, not the files that <package>/SHA256 lists"
    [ "$rc" = 0 ] && [ "$got" = 1 ] && say "ok $1: installed" || say "FAIL $1: status $rc, $got installed (see $WORK/$1.log)"
  else
    [ "$rc" != 0 ] && [ "$got" = 0 ] && grep -q "$4" "$WORK/$1.log" && say "ok $1: refused, \"$4\"" ||
      say "FAIL $1: status $rc, $got installed, message \"$4\" $(grep -q "$4" "$WORK/$1.log" && echo found || echo missing) (see $WORK/$1.log)"
  fi
}
single file-good "$WORK/chan1/$SUB/$one" 0 ""
single file-build-line "$WORK/chan0/$SUB/$(cd "$WORK/chan0/$SUB" && ls | grep -F "${one%-*}" | head -n 1)" 1 "is of build line"
single file-platform "$WORK/chanM/$OTHER/$one" 1 "is for $OTHER, this R is $SUB"
single file-damaged "$WORK/chanT/$SUB/$one" 1 "error unpacking conda package"

# The build line and the user library (R patches 0001 and 0030): line 1 keeps
# the name R/<subdir>-zig/<x.y>; from line 2 on the name has the line, so an
# R never loads what a line before it installed. Nothing at run time sets
# the line, so the next line is tested by calling the functions with it.
xy=$("$RS" --vanilla -e 'cat(R.version$major, sub("[.].*$", "", R.version$minor), sep = ".")' 2> /dev/null)
own=$SUB; [ "$own" = win-arm64 ] && own=win-aarch64   # R's name for its library there
want=$WORK/xdg/R/$own-zig/$xy
[ "$abi" -gt 1 ] && want=$want-a$abi
mkdir -p "$want"
got=$(env XDG_DATA_HOME="$WORK/xdg" LOCALAPPDATA="$WORK/xdg" "$RS" --vanilla -e \
  'a <- commandArgs(TRUE); cat(identical(normalizePath(.libPaths()[1L]), normalizePath(a[1L])))' "$want" 2> "$WORK/userlib-built.log")
[ "$got" = TRUE ] && say "ok userlib-built: line $abi, the user library is R/$own-zig/${want##*/}" ||
  say "FAIL userlib-built: R's first library is not $want (got '$got', see $WORK/userlib-built.log)"
got=$("$RS" --vanilla -e 'cat(base:::.rzig_user_lib_name("4.6", 1L), base:::.rzig_user_lib_name("4.6", 2L), tools:::.rzig_conda_line(2L))' 2> "$WORK/userlib-next.log")
case $got in
  "4.6 4.6-a2 r"*"a2") say "ok userlib-next: line 1 gives 4.6, line 2 gives 4.6-a2 and ${got##* }" ;;
  *) say "FAIL userlib-next: wanted '4.6 4.6-a2 r<XY>a2', got '$got' (see $WORK/userlib-next.log)" ;;
esac
out=$("$RS" --vanilla "$here/conda-install-test.R" line-arg "$WORK" "$url" "$SUB" 2> "$WORK/line-arg.log" | grep -E '^(ok|FAIL) ' | tail -n 1)
say "${out:-FAIL line-arg: no result (see $WORK/line-arg.log)}"

[ "$fails" = 0 ] && echo "conda-install-test: all checks passed ($SUB, build line $line)" || echo "conda-install-test: $fails checks FAILED ($SUB, build line $line)"
[ "$fails" = 0 ]
