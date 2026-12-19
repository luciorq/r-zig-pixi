#!/usr/bin/env bash
# two-openmp-windows.sh <work dir> <llvm-openmp build, e.g. zig_*_6> [channel directory]
# Git bash on Windows (x64 or ARM64), pixi on PATH. Installs the published r-zig-slim with the given
# llvm-openmp build (from the channel directory when given, else from universe), builds data.table and
# par.dll with it, and runs two-openmp-windows.R: 5 runs per second runtime and load order.
# RZ_UNIVERSE names another copy of the universe channel (a local mirror), when set.
# Second runtimes: conda-forge's libomp.dll as libomq.dll (omq), and on x64 MKL's libiomp5md.dll.
set -u; W=$(cygpath -m "$1"); B=$2; CH=${3:+\"file:///$(cygpath -m "$3")\", }; H=$(cd "$(dirname "$0")" && pwd)
# The platform is pixi's own answer: Git bash on Windows ARM is an x64 program and sees an x64 machine.
P=$(pixi info | sed -n 's/^ *Platform: *//p' | head -1 | tr -d '\r')
case "$P" in win-64 | win-arm64) ;; *) echo "not a Windows platform: '$P'" >&2; exit 1 ;; esac
mkdir -p "$W"/{rt,cf,mkl,omq,lib,logs}; cd "$W" || exit 1
printf '[workspace]\nname = "rt"\nchannels = [%s"%s", "conda-forge"]\nplatforms = ["%s"]\n[dependencies]\nr-zig-slim = "*"\nr-zig-compilers = "*"\nr-zig-build-tools = "*"\nllvm-openmp = { version = "23.1.5", build = "%s" }\n' "$CH" "${RZ_UNIVERSE:-https://prefix.dev/universe}" $P "$B" > rt/pixi.toml
printf '[workspace]\nname = "cf"\nchannels = ["conda-forge"]\nplatforms = ["%s"]\n[dependencies]\nllvm-openmp = "*"\n' $P > cf/pixi.toml
for e in rt cf; do pixi install -q --manifest-path $e/pixi.toml || exit 1; done
RB=rt/.pixi/envs/default/Library/lib/R/bin; [ -d $RB/x64 ] && RB=$RB/x64
RUN="pixi run --manifest-path rt/pixi.toml"; RS="$RB/Rscript.exe"; O=rt/.pixi/envs/default/Library/bin/libomp.dll
echo "platform: $P"
echo "R: $(ls rt/.pixi/envs/default/conda-meta | grep '^r-zig-slim')  llvm-openmp: $(ls rt/.pixi/envs/default/conda-meta | grep '^llvm-openmp')  second runtime: $(ls cf/.pixi/envs/default/conda-meta | grep '^llvm-openmp')"
[ -n "${RZ_RENAME_REG:-}" ] && { sed -b -i 's/__KMP_REGISTERED_LIB_/__RZP_REGISTERED_LIB_/g' $O; echo "dry run: registration name changed in $O"; }
# R's package can hold its own copy of libomp.dll beside R.dll, made when R was built (win-arm64 since
# build 18), and R loads that one. The test is of the given build, so it goes there too.
if [ -f $RB/libomp.dll ] && ! cmp -s $RB/libomp.dll $O; then cp $O $RB/libomp.dll; echo "R's own copy $RB/libomp.dll replaced with the tested libomp.dll"; fi
if [ ! -d lib/data.table ]; then $RUN $RS -e "install.packages('data.table', lib = '$W/lib', repos = 'https://cloud.r-project.org', type = 'source')" > logs/dt.log 2>&1 || { tail -5 logs/dt.log; exit 1; }; fi
if [ ! -f omq/par.dll ]; then
  cp "$H/par.c" omq/; printf 'PKG_CFLAGS = $(SHLIB_OPENMP_CFLAGS)\nPKG_LIBS = $(SHLIB_OPENMP_CFLAGS)\n' > omq/Makevars
  (cd omq && pixi run --manifest-path ../rt/pixi.toml "../$RB/R.exe" CMD SHLIB -o par.dll par.c) > logs/par.log 2>&1 || { tail -5 logs/par.log; exit 1; }
  # par.dll takes its OpenMP runtime from libomq.dll: conda-forge's libomp.dll, another build
  sed -b -i 's/libomp\.dll/libomq.dll/g' omq/par.dll; cp cf/.pixi/envs/default/Library/bin/libomp.dll omq/libomq.dll
fi
RTS=omq
if [ $P = win-64 ]; then RTS="omq mkl"; [ -f mkl/pixi.toml ] || printf '[workspace]\nname = "m"\nchannels = ["conda-forge"]\nplatforms = ["win-64"]\n[dependencies]\nmkl = "*"\nintel-openmp = "*"\n' > mkl/pixi.toml; pixi install -q --manifest-path mkl/pixi.toml || exit 1; fi
export RZ_T=$W
for rt in $RTS; do for o in other-first r-first; do for i in 1 2 3 4 5; do
  $RUN $RS "$(cygpath -m "$H/two-openmp-windows.R")" $rt $o > logs/two.log 2>&1; rc=$?
  echo "$rt $o rc=$rc $(grep -aoE 'Error #15[^.]*|RESULT ok|^Error.*' logs/two.log | head -1) | $(grep -a '^RUNTIMES' logs/two.log)"
done; done; done | sort | uniq -c
echo TWO-DONE
