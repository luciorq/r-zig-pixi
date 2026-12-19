#!/usr/bin/env bash
# The toolchain tree (feat-standalone-toolchain B30): the toolchain
# groups' third-party files from this env, each directory with SOURCES and
# LICENSES/, installed by their own zig build
# (zigbuild/toolchain/build.zig, PHASE3 open point A (a)) into env.sh's
# TOOLCHAIN_PREFIX, dist/toolchain/R-<ver>-zig (B36). Needs no R source.
# One tree per platform; package-standalone.sh's
# toolchain mode archives its groups (B17). The compilers group's zig/ is
# upstream zig, PyPI's ziglang wheel as fetch-zig.sh pins and unpacks it
# (B4, phase 5), whose directory this passes to the build as
# -Dziglang=<dir>; the extras group's cmake/ is Kitware's release archive,
# which the build fetches itself (zigbuild/toolchain/build.zig.zon,
# feat-extras-group); the other directories come from the env.
#
# Arguments go to zig build: `test` runs the build's unit tests (pixi run
# toolchain-test) and installs nothing.
. "$(dirname "$0")/env.sh"

"$ZIG" version > /dev/null 2>&1 ||
  { echo "error: cannot run zig '$ZIG' (ZIG_BIN=${ZIG_BIN:-}, else zig on PATH)" >&2; exit 1; }
echo "r-zig: zig = $ZIG ($("$ZIG" version))"

# zig's install never removes a file it no longer installs, so a plain
# install starts from no tree. Only env.sh's own tree: R_TOOLCHAIN_PREFIX
# may name a conda env (until build 19 the conda build ran this script
# so, with its prefix), which is never removed.
if [ "${1:-}" != test ] && [ -z "${R_TOOLCHAIN_PREFIX:-}" ]; then
  rm -rf "$TOOLCHAIN_PREFIX"
fi

# The compilers group's zig/ (B4, phase 5): PyPI's ziglang wheel as
# fetch-zig pins and unpacks it, whose directory the build reads. Not for
# the unit tests, and not when the prefix is the env (as in the conda
# build, which runs this zig build itself, zigbuild/conda/stage.zig):
# conda keeps conda-forge's zig (B30) and its build
# reaches no PyPI. build.zig decides what is installed (prefix_is_env,
# the same test by real path as same_dir here, PHASE5 open point J); this
# only decides whether to download, so the two must agree.
ziglang=()
if [ "${1:-}" != test ] && ! same_dir "$TOOLCHAIN_PREFIX" "${CONDA_PREFIX:-}"; then
  zig_path="$(bash "$ROOT/scripts/fetch-zig.sh")"
  ziglang=("-Dziglang=$(dirname "$(dirname "$zig_path")")")
  echo "r-zig: the toolchain's zig/ from ${ziglang[0]#-Dziglang=}"
fi
# -Dprefix: the same directory as --prefix, which zig 0.17's configure step
# does not see (the maker installs there); the build reads the env's
# records for it and compares it with the env (prefix_is_env). Not for
# the unit tests: without it the configure step stops before the tree's
# copies, so `test` fetches none of the archives of
# zigbuild/toolchain/build.zig.zon (all lazy) and runs offline.
prefix=()
if [ "${1:-}" != test ]; then
  prefix=("-Dprefix=$TOOLCHAIN_PREFIX")
fi
# -Dr-version: R's version, which Windows' usr/bin/dlltool.exe (rzig,
# built by this build since backlog N15-17) names in its texts, as R's
# own rzig does
rversion=("-Dr-version=$R_VERSION")
# The build tools' sources from the env's r-zig-source-* packages (b17,
# B16-D76): each <env>/share/r-zig/sources/<archive> unpacked once into
# build/sources/<name> (its sha256 checked) and passed as -D<name>, as
# the conda build passes the recipe's sources (zigbuild/conda/stage.zig).
# A source the env lacks is
# zig's lazy fetch, as before (zigbuild/toolchain/build.zig.zon). Not
# for the unit tests, which fetch nothing.
srcs=()
if [ "${1:-}" != test ] && [ -n "${CONDA_PREFIX:-}" ]; then
  sdir="$CONDA_PREFIX/share/r-zig/sources"
  for spec in make:make-4.4.1.tar.gz zip:zip30.tar.gz busybox:busybox-w32-FRP-6354-g5f09fb446.tar.gz pkgconf:pkgconf-3.0.11.tar.xz; do
    name="${spec%%:*}" archive="${spec#*:}"
    [ -f "$sdir/$archive" ] || continue
    # the caller's own -D<name> wins
    case " $* " in *" -D$name="*) continue ;; esac
    out="$BUILD_DIR/sources/$name"
    if [ ! -f "$out/.r-zig-source" ] || [ "$(cat "$out/.r-zig-source")" != "$archive" ]; then
      (cd "$sdir" && sha256sum -c --quiet "$archive.sha256") ||
        { echo "error: $sdir/$archive does not match its sha256" >&2; exit 1; }
      rm -rf "$out" && mkdir -p "$out"
      # From inside $sdir, by its bare name: GNU tar reads the D: of a
      # Windows CONDA_PREFIX as a remote host (--force-local is GNU only).
      (cd "$sdir" && tar -xf "$archive" -C "$out" --strip-components=1) ||
        { echo "error: cannot unpack $sdir/$archive" >&2; exit 1; }
      printf '%s' "$archive" > "$out/.r-zig-source"
    fi
    if [ "$OS" = windows ]; then out="$(cygpath -m "$out")"; fi
    srcs+=("-D$name=$out")
    echo "r-zig: $name's source from the env ($archive)"
  done
fi
build=("$ZIG" build --build-file "$ROOT/zigbuild/toolchain/build.zig" --prefix "$TOOLCHAIN_PREFIX" "${prefix[@]}" "${rversion[@]}" "${ziglang[@]}" "${srcs[@]}" "$@")

# At a terminal, the build as it is: zig's progress display, and a
# person who sees a failed download and runs it again. Not exec: env.sh's
# F-R3-1 watcher would read the skipped EXIT trap as a kill.
if [ -t 2 ]; then
  "${build[@]}"
  exit 0
fi

# Elsewhere (CI), up to three tries when zig's fetch of a lazy dependency
# (build.zig.zon: GNU make, pkgconf, busybox-w32, zip, cmake) fails, 30 s
# then 60 s apart (b16-ci CI-D1, an implementer default): R0 47713046879
# lost its ubuntu-latest toolchain job, and with it a 22-job rerun, to
# one timeout of ftp.gnu.org's make-4.4.1.tar.gz, and build 15's round 2
# a macos-15-intel one the same way. zig fetches those before it builds anything and
# reports a failure at the build.zig.zon line of the url ("...zon:18:20:
# error: server connection failed: Timeout"); a dependency fetched
# before the failure stays in zig's global cache, so a try fetches only
# what is missing. Any other failure ends the script at once with zig's
# status, as does a hash mismatch, which no retry changes.
log="$(mktemp)"
try=1
while :; do
  rc=0
  "${build[@]}" 2>&1 | tee "$log" || rc=$?
  if [ "$rc" -eq 0 ]; then
    break
  fi
  if [ "$try" -ge 3 ] ||
    ! grep -q 'build\.zig\.zon:[0-9]*:[0-9]*: error:' "$log" ||
    grep -q 'hash mismatch' "$log"; then
    rm -f "$log"
    exit "$rc"
  fi
  echo "r-zig: zig's fetch of a build.zig.zon dependency failed (try $try of 3); trying again in $((30 * try)) s" >&2
  sleep $((30 * try))
  try=$((try + 1))
done
rm -f "$log"
