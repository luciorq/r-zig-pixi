#!/usr/bin/env python3
"""Assemble the r-zig wheels from the standalone tree.

One R per platform (runtime-capabilities RC-D4) and one r-zig wheel of
it: the base and the graphics add-on, with OpenMP, on every OS (RC-D8;
until build 19 the linux wheel wrapped the slim variant and the macOS
and Windows wheels the minimal one, without OpenMP, cairo and ICU:
WHEEL-1, user 2026-12-14).
Input is the tree `pixi run build` leaves in dist/r/R-<ver>-zig, the
same tree the standalone archives pack
(feat-no-host-paths F1.7): installed by zig build (location-independent
launchers, $ORIGIN/@loader_path rpaths, rzig in lib/R/bin/toolchain, a
Makeconf that names no build path, the env's CA bundle in ssl/ named in
etc/Renviron) with the conda libraries it needs vendored into lib/ by
zig build (zigbuild/tools/vendor.zig), and the records of those (share/licenses:
SOURCES and each package's licence texts, B33 a), which r-zig's
dist-info/licenses also holds beside R's COPYING (PHASE8 open point E a).
GNU make and Info-ZIP zip are not in it: they are the
build-tools group's, in the toolchain tree `pixi run toolchain` leaves
in dist/toolchain/R-<ver>-zig, in
lib/R/bin/toolchain/usr/bin with their SOURCES and LICENSES/
(feat-standalone-toolchain B23, B30; zip since build 15, b15-native
WD11), where etc/Renviron's PATH line finds them (B25).
The files of the translations and tcltk add-ons (zigbuild/addons.tsv:
R_HOME/library/translations, R_HOME/library/tcltk, Tcl/Tk's own files
and those packages' licence texts) are not r-zig's: the wheel is the
tree without them. The wheel env has only Python (no zig, and on
Windows no bash), so this script does not read the add-on table: it
reads the member lists of the two add-on archives `pixi run package`
wrote beside the tree (scripts/package-standalone.sh),
dist/R-<ver>-<platform>-translations.<ext> and
dist/R-<ver>-<platform>-tcltk.<ext> (<ext>: tar.gz, Windows zip; each
member R-<ver>-zig/<path in the tree>), and leaves those files out.
Every one of them must be a file of this tree, or the archives are
another build's. The graphics add-on's files (the cairo module, the
fonts and their configuration) stay, and so does libomp.
That tree already runs from anywhere, so a wheel is that tree under
`r_zig/R/` plus the small `r_zig` Python package (python/r_zig/) and the
console scripts `R`/`Rscript`. Six wheels come out of it, the base, a
package per toolchain group, the one that installs every group, and R's
recommended packages, as on conda (feat-standalone-toolchain B29 a;
phase 4; b15-wheel W4, W6):
- `r-zig`, the base and graphics: R, with rzig under each of its names
  in R_HOME/bin/toolchain, as in the base archive and r-zig-base (B19). It
  installs packages that need no compiling; a package that does stops in
  the preflight with rzig's text, which names the group's wheel (B35).
- `r-zig-compilers`: it requires PyPI `ziglang`, the C/C++ compiler rzig
  runs. On linux it holds libstdc++'s C++ headers, the toolchain tree's
  libstdcxx/ (with its SOURCES and LICENSES/), at the path rzig looks in
  (R_HOME/bin/toolchain/libstdcxx), for R_ZIG_ENV_LIBS=1's C++ with gcc's
  libstdc++ (feat-linux-libstdcxx); by default C++ links zig's libc++
  statically, on linux since build 16 as on macOS and Windows. On every
  OS it holds the
  toolchain tree's openmp/ (omp.h and the headers beside it, on Windows
  also libomp.lib; SOURCES, LICENSES/), where rzig looks; the runtime,
  libomp, is the R tree's (lib/libomp.*; Windows: libomp.dll beside
  R.dll). Until build 19 the macOS and Windows wheels held no files.
  PyPI has no Fortran compiler.
- `r-zig-build-tools`: the toolchain tree's usr/ (unix: GNU make and
  Info-ZIP zip, b15-native WD11; its SOURCES and LICENSES/) and on unix
  its rcmd/ (pkgconf, R CMD's own tool; wave 19), under the
  licences its SOURCES names (PHASE4 open point E a; b15-wheel W3: one
  rule on every OS).
- `r-zig-extras`: no files; it requires PyPI's `cmake` (b15-wheel W4,
  decision WD4 a: the pip channel keeps PyPI's cmake), which
  R_HOME/etc/Rprofile.site puts on PATH from the same site-packages.
- `r-zig-toolchain`: no files; it requires the three groups, as conda's
  r-zig-toolchain does.
- `r-zig-recommended`: R's 15 recommended packages, built by
  `pixi run recommended` into dist/recommended/R-<ver>-zig (b15-wheel
  W6, decision WD3 a), as R_HOME/library/<package>/, as conda's
  r-zig-recommended.
Each requires exactly this `r-zig` (PHASE4 open point A a), as conda's
exact pins do (B28): r-zig-build-tools writes into `r_zig/R/`, and
without its R would leave a partial tree. The wheels install into the
same `r_zig/` directory without sharing a file, so each one's RECORD owns
only its own. No build backend: a wheel is a zip with a .dist-info
directory (PEP 427), written here with the stdlib only; a wheel with no
files is its .dist-info alone.

The version is `<R version>.post<build>`, the recipe's build number
(recipe/recipe.yaml's one `  number: N` line): 4.6.2.post15 is build 15
of R 4.6.2, every wheel pinned `==` to it (b15-wheel W9, decision WD1),
so a rebuild of the same R reaches pip users as a normal upgrade, as
ziglang marks its repackagings. `--version` overrides it. This R's
earlier wheels for the same platform are removed from the out dir first.

The platform tag is computed from the binaries, not assumed: on Linux the
highest GLIBC_x.y symbol version any ELF file needs (manylinux_x_y; the
zig build targets 2.17, which is also manylinux2014), read by
runtime_manifest --glibc-max (zigbuild/tools/runtime_manifest.zig, the
glibc floor checks' reader; zig from ZIG_BIN, the toolchain tree, PATH or
PyPI's ziglang), on macOS the
highest LC_BUILD_VERSION/LC_VERSION_MIN_MACOSX minimum any Mach-O file
declares. One tag set, from r-zig's, r-zig-build-tools' and
r-zig-recommended's files together, for all six wheels (B29): make alone
would tag an older macOS than R. Python-independent (`py3-none`):
nothing here links libpython.

Each wheel's dist-info licences are those of what it holds (b15-wheel
W11, as conda's info/licenses): r-zig's MIT text (the repository's
LICENSE: rzig, and the build that made every binary) and zig's texts
(compiler_rt and the libc start files zig links into each binary, the
toolchain tree's zig/LICENSES/ziglang/) in every wheel that holds a
binary built with zig (r-zig, r-zig-build-tools, r-zig-recommended).
lib/pkgconfig/libR.pc is in r-zig: build.zig writes it relative to
itself (`${pcfiledir}`), so it works where pip puts it (b15-wheel W10).

Windows (win-64 and win-arm64; b13-env-ci L2): the tree is conda's
layout, everything under Library/ (Library/lib/R is R_HOME), and the
wheel takes Library/'s contents, so r_zig/R/lib/R is R_HOME on every OS
and Rcmd_environ's ${R_HOME}/../.. paths keep their meaning. The tag is
win_amd64 or win_arm64, from the machine field of the PE files of the R
tree and the build tools: one machine (since build 15 the build tools
are busybox-w32, GNU make, zip and pkgconf built with zig for the
platform, b15-native ND-10; MSYS2's x86_64 programs until then). The
tree is recognised by its R.dll, Library/lib/R/bin/x64/R.dll on win-64
and Library/lib/R/bin/R.dll on win-arm64 (R's R_ARCH: aarch64 R has no
sub-architecture, as CRAN's), not by the host, so a Windows tree (a CI
artifact) can be wrapped on linux too.
r-zig-build-tools takes the build-tools group's usr/, on Windows with
rzig as usr/bin/dlltool.exe (the toolchain build's installDlltool). The
Windows tree has no ssl/cacert.pem to check (wheel-test-windows.py makes
an HTTPS request through R's libcurl instead).

Usage (from the `wheel` pixi env, which sets R_VERSION; after `pixi run
build`, `toolchain`, `recommended` and `package`):
    pixi run -e wheel wheel [--prefix DIR] [--toolchain-prefix DIR]
                            [--recommended-prefix DIR]
                            [--addon-archives DIR] [--out-dir DIR]
                            [--version V] [--build-tag N]
"""

from __future__ import annotations

import argparse
import base64
import csv
import hashlib
import io
import os
import platform
import re
import shutil
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import zipfile

DIST_NAME = "r-zig"
IMPORT_NAME = "r_zig"
# the groups' wheels, and the one that installs them all (B29 a; extras:
# b15-wheel W4), and R's recommended packages (W6)
COMPILERS_DIST = "r-zig-compilers"
BUILD_TOOLS_DIST = "r-zig-build-tools"
EXTRAS_DIST = "r-zig-extras"
TOOLCHAIN_DIST = "r-zig-toolchain"
RECOMMENDED_DIST = "r-zig-recommended"
TOOLCHAIN_PREFIX = "lib/R/bin/toolchain/"  # inside both trees; rzig's names in the R tree's
# What r-zig-build-tools takes from the toolchain tree: the build-tools
# group's usr/ (GNU make and zip; on Windows also rzig as sh and bash,
# r-zig's applet launcher, busybox-w32 and cygpath, and pkgconf; its
# SOURCES and LICENSES/),
# on every OS (b15-native ND-10: Windows' etc/, MSYS2's fstab, is gone).
# On Windows usr/bin/dlltool.exe there is rzig, the dlltool rustc runs
# from PATH for a windows-gnu crate (b15-langs Q2 A), which the toolchain
# build compiles (installDlltool; backlog N15-17; until then the R tree
# had it): r-zig's MIT text covers it, as it covers the launcher and
# cygpath
TOOLCHAIN_USR = TOOLCHAIN_PREFIX + "usr/"
# and on linux and macOS the build-tools group's rcmd/ (pkgconf as
# pkgconf and pkg-config, its SOURCES and LICENSES/; wave 19, W18-MS-D5
# a): R CMD's own tools, beside the R tree's rcmd/patch and rcmd/curl
# (rzig, r-zig's)
TOOLCHAIN_RCMD = TOOLCHAIN_PREFIX + "rcmd/"
# rzig's names in the R tree's R_HOME/bin/toolchain on Windows
# (verify-helpers.sh's rzig_names) and the link object beside them
# (link_object: win-64's cfguard.o, win-arm64's clear_cache.o)
WINDOWS_RZIG_NAMES = ("gcc.exe", "g++.exe", "zig-fc.exe", "zig-ar.exe", "zig-ranlib.exe", "gcc-ar.exe",
                      "gcc-ranlib.exe", "ar.exe", "ranlib.exe", "nm.exe", "objdump.exe", "strip.exe",
                      "dlltool.exe", "windres.exe", "as.exe", "rzig.exe")
WINDOWS_LINK_OBJECTS = {"win_amd64": "cfguard.o", "win_arm64": "clear_cache.o"}
# What r-zig-compilers takes from it on linux: the compilers group's
# libstdcxx/ (libstdc++'s headers, their SOURCES and LICENSES/;
# feat-linux-libstdcxx). The base's own libstdc++ shims sit beside rzig
# in the R tree (TOOLCHAIN_SHIM).
TOOLCHAIN_CXX = TOOLCHAIN_PREFIX + "libstdcxx/"
TOOLCHAIN_SHIM = TOOLCHAIN_PREFIX + "libstdcxx-shim/"
# What r-zig-compilers also takes from it, on every OS (R has OpenMP on
# each, RC-D5; until build 19 on linux alone, WHEEL-1): the compilers
# group's openmp/ (llvm-openmp's omp.h and the headers beside it, on
# Windows also libomp.lib, its SOURCES and LICENSES/), where rzig looks,
# so a package's $(SHLIB_OPENMP_CFLAGS) compiles with ziglang alone; the
# runtime, lib/libomp.so (macOS: lib/libomp.dylib; Windows: libomp.dll
# beside R.dll), is the R tree's (r-zig's)
TOOLCHAIN_OMP = TOOLCHAIN_PREFIX + "openmp/"
# The add-ons r-zig leaves out (RC-D8: the wheel is the base and
# graphics): the files of their standalone archives, which
# package-standalone.sh cuts from the tree by zigbuild/addons.tsv.
# openblas too: zig-openblas' library is 22 to 26 MB a platform, and the
# win_amd64 wheel is near PyPI's 100 MiB without it; R's reference BLAS
# serves, or the BLAS R_ZIG_BLAS names
ADDONS_OUT = ("translations", "tcltk", "openblas")
# The licence each wheel states (PHASE4 open point E a): R's own, but for
# r-zig-build-tools the licences its usr/SOURCES names (GNU make's and
# Info-ZIP zip's on unix) and for r-zig-recommended the recipe's r-zig-recommended
# expression, which the recipe's own line must equal (recommended_license).
R_LICENSE = "GPL-2.0-only OR GPL-3.0-only"
# r-zig itself on linux and macOS: GNU readline (GPL-3.0-or-later) is
# linked into libR there, so the wheel that holds libR is GPL-3.0-only
# (RC-D7), as the recipe's r-zig-base says for unix. Windows' R has no
# readline and keeps R's own.
R_UNIX_LICENSE = "GPL-3.0-only"
MAKE_LICENSE = "GPL-3.0-or-later"
# r-zig-compilers: R's and the licences of the headers it holds (their
# SOURCES): llvm-openmp's on every OS (openmp/SOURCES' license line),
# and on linux libstdc++'s too
OMP_LICENSE = "Apache-2.0 WITH LLVM-exception"
R_OMP_LICENSE = f"({R_LICENSE}) AND {OMP_LICENSE}"  # (AND binds tighter than OR)
CXX_LICENSE = f"({R_LICENSE}) AND GPL-3.0-only WITH GCC-exception-3.1"
CXX_OMP_LICENSE = f"{CXX_LICENSE} AND {OMP_LICENSE}"
RECOMMENDED_LICENSE = ("GPL-2.0-or-later AND (GPL-2.0-only OR GPL-3.0-only) AND LGPL-2.0-or-later AND "
                       "LGPL-2.1-or-later AND BSD-3-Clause AND Apache-2.0 AND LicenseRef-Unlimited")
LICENSE_CLASSIFIERS = {
    R_LICENSE: ["GNU General Public License v2 (GPLv2)", "GNU General Public License v3 (GPLv3)"],
    R_UNIX_LICENSE: ["GNU General Public License v3 (GPLv3)"],
    MAKE_LICENSE: ["GNU General Public License v3 or later (GPLv3+)"],
    R_OMP_LICENSE: ["GNU General Public License v2 (GPLv2)", "GNU General Public License v3 (GPLv3)",
                    "Apache Software License"],
    CXX_OMP_LICENSE: ["GNU General Public License v2 (GPLv2)", "GNU General Public License v3 (GPLv3)",
                      "Apache Software License"],
    RECOMMENDED_LICENSE: ["GNU General Public License v2 or later (GPLv2+)",
                          "GNU Lesser General Public License v2 or later (LGPLv2+)",
                          "BSD License", "Apache Software License"],
}
# R's texts of the licences that expression names (R_HOME/share/licenses;
# the recipe's license_file list for r-zig-recommended)
RECOMMENDED_LICENSE_TEXTS = ("GPL-2", "GPL-3", "LGPL-2", "LGPL-2.1", "Apache-2.0")
# The runtime compiler. Keep in step with pixi.toml's `zig = "0.17.*"`:
# zig is pinned by exact version across this project family (consolidation
# PLAN.md, convention 2); `<0.17.2` still admits ziglang's `.postN`
# repackagings of the same zig release.
ZIGLANG_REQUIREMENT = "ziglang>=0.17.1,<0.17.2"
# r-zig-extras' cmake: PyPI's (the user's 2026-11-13 rule: a pip channel
# keeps PyPI's cmake), below 4.5 as conda's r-zig-extras (Boost <= 1.92's
# locale CMakeLists, chore-release-11 finding 33), from 4.4, the
# standalone extras' minor (zigbuild/toolchain/cmake.zig)
CMAKE_REQUIREMENT = "cmake>=4.4,<4.5"
# zig's licence texts in the toolchain tree's compilers group (PyPI's
# ziglang wheel's, installZiglang): the dist-info licences of every wheel
# that holds a binary zig built (b15-wheel W11)
TOOLCHAIN_ZIG_LICENSES = TOOLCHAIN_PREFIX + "zig/LICENSES/ziglang/"

ROOT = os.environ.get("PIXI_PROJECT_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def die(msg: str) -> None:
    sys.exit(f"make-wheel: error: {msg}")


# --------------------------------------------------------------------------
# platform tag
# --------------------------------------------------------------------------

MACHO_MAGIC_64 = b"\xcf\xfa\xed\xfe"  # MH_MAGIC_64, little-endian (arm64/x86_64)
LC_VERSION_MIN_MACOSX = 0x24
LC_BUILD_VERSION = 0x32


def glibc_max(paths: list[str], tc_prefix: str) -> tuple[tuple[int, int] | None, str | None]:
    """The highest GLIBC_x.y any of the ELF files `paths` needs, and that
    file: runtime_manifest's reader (zigbuild/tools/runtime_manifest.zig
    --glibc-max: each file's version needs, DT_VERNEED), the one the glibc
    floor checks use. zig: ZIG_BIN, else the toolchain tree's, else PATH's,
    else PyPI's ziglang."""
    tc_zig = os.path.join(tc_prefix, "lib", "R", "bin", "toolchain", "zig", "zig")
    if os.environ.get("ZIG_BIN"):
        zig = [os.environ["ZIG_BIN"]]
    elif os.path.isfile(tc_zig):
        zig = [tc_zig]
    elif shutil.which("zig"):
        zig = [shutil.which("zig")]
    else:
        zig = [sys.executable, "-m", "ziglang"]
    with tempfile.TemporaryDirectory() as tmp:
        lst = os.path.join(tmp, "elf.txt")
        with open(lst, "w", encoding="utf-8") as f:
            f.write("".join(p + "\n" for p in paths))
        r = subprocess.run(zig + ["run", os.path.join("zigbuild", "tools", "runtime_manifest.zig"), "--",
                                  "--glibc-max", "--list", lst], cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        die(f"runtime_manifest --glibc-max failed ({r.returncode}):\n{r.stderr}")
    m = re.search(r"^glibc max: (?:GLIBC_(\d+)\.(\d+) (.+)|none)$", r.stderr, re.M)
    if not m:
        die(f"no `glibc max:` line from runtime_manifest --glibc-max:\n{r.stderr}")
    if m.group(1) is None:
        return None, None
    return (int(m.group(1)), int(m.group(2))), m.group(3)


def macos_min_version(data: bytes) -> tuple[int, int] | None:
    """Deployment target of a thin 64-bit Mach-O file, from its load commands."""
    if len(data) < 32:
        return None
    ncmds = struct.unpack_from("<I", data, 16)[0]
    off = 32  # sizeof(mach_header_64)
    found = None
    for _ in range(ncmds):
        if off + 8 > len(data):
            break
        cmd, size = struct.unpack_from("<II", data, off)
        if cmd == LC_BUILD_VERSION:
            ver = struct.unpack_from("<I", data, off + 12)[0]  # platform, then minos
        elif cmd == LC_VERSION_MIN_MACOSX:
            ver = struct.unpack_from("<I", data, off + 8)[0]
        else:
            ver = None
        if ver is not None:
            v = (ver >> 16, (ver >> 8) & 0xFF)
            found = v if found is None else max(found, v)
        if size == 0:
            break
        off += size
    return found


PE_MACHINES = {0x8664: "win_amd64", 0xAA64: "win_arm64"}


def pe_machine(data: bytes) -> int | None:
    """IMAGE_FILE_HEADER.Machine of a PE file (an .exe or .dll), else None."""
    if data[:2] != b"MZ" or len(data) < 0x40:
        return None
    off = struct.unpack_from("<I", data, 0x3C)[0]
    if off + 6 > len(data) or data[off:off + 4] != b"PE\0\0":
        return None
    return struct.unpack_from("<H", data, off + 4)[0]


def windows_tags(files: list[tuple[str, bytes]]) -> list[str]:
    """win_amd64 or win_arm64, from every PE file of the R tree and the
    build tools: one machine, or the trees are not one platform's (an
    x86_64 build-tools group beside an arm64 R dies here)."""
    seen: dict[int, str] = {}
    for rel, data in files:
        m = pe_machine(data)
        if m is not None:
            seen.setdefault(m, rel)
    tags = {PE_MACHINES.get(m, hex(m)) for m in seen}
    if len(tags) != 1 or not tags <= set(PE_MACHINES.values()):
        die("the PE files of the R tree and the build tools are not one Windows platform's: "
            + ", ".join(f"{PE_MACHINES.get(m, hex(m))} ({rel})" for m, rel in sorted(seen.items())))
    tag = tags.pop()
    print(f"make-wheel: Windows platform {tag} (the PE files of the R tree and the build tools)")
    return [tag]


def platform_tags(files: list[tuple[str, bytes]], elf_paths: list[str], tc_prefix: str) -> list[str]:
    """`files` for macOS; on Linux `elf_paths`, the same files' paths on
    disk, which runtime_manifest reads."""
    system, machine = platform.system(), platform.machine()
    if system == "Linux":
        arch = {"amd64": "x86_64", "arm64": "aarch64"}.get(machine, machine)
        need, worst = (2, 5), None
        v, f = glibc_max(elf_paths, tc_prefix)
        if v and v > need:
            need, worst = v, f
        print(f"make-wheel: highest glibc requirement GLIBC_{need[0]}.{need[1]} ({worst})")
        tags = [f"manylinux_{need[0]}_{need[1]}_{arch}"]
        # PEP 600 aliases for the legacy names pip < 20.3 still looks for
        legacy = {(2, 17): "manylinux2014", (2, 12): "manylinux2010", (2, 5): "manylinux1"}
        if need in legacy:
            tags.append(f"{legacy[need]}_{arch}")
        return tags
    if system == "Darwin":
        arch = {"aarch64": "arm64"}.get(machine, machine)
        need, worst = (10, 9), None
        for rel, data in files:
            if data[:4] == MACHO_MAGIC_64:
                v = macos_min_version(data)
                if v and v > need:
                    need, worst = v, rel
        print(f"make-wheel: highest macOS deployment target {need[0]}.{need[1]} ({worst})")
        major, minor = need
        # pip only generates macosx_<N>_0 tags for macOS 11+: a 12.3 minimum
        # can't be expressed exactly, so round up to the next major rather
        # than claim 12.0 works.
        if major >= 11 and minor > 0:
            major, minor = major + 1, 0
        return [f"macosx_{major}_{minor}_{arch}"]
    die(f"no wheel platform tag for {system} (a Windows tree is recognised by its Library/lib/R/bin/x64/R.dll or Library/lib/R/bin/R.dll)")
    return []


# --------------------------------------------------------------------------
# wheel contents
# --------------------------------------------------------------------------


def collect_tree(prefix: str) -> list[tuple[str, str]]:
    """(relative path, absolute path) for every file under prefix, sorted."""
    out = []
    for dirpath, dirnames, filenames in os.walk(prefix):
        rel_dir = os.path.relpath(dirpath, prefix).replace(os.sep, "/")
        dirnames.sort()
        for name in filenames:
            rel = name if rel_dir == "." else f"{rel_dir}/{name}"
            out.append((rel, os.path.join(dirpath, name)))
    return sorted(out)


def leak_scan(files: list[tuple[str, bytes]], needles: list[bytes]) -> None:
    """Fail on build-machine paths in the files R reads at run time.

    etc/ (Makeconf, Renviron, ldpaths), the bin/ scripts and
    lib/pkgconfig/libR.pc are what R, R CMD INSTALL and pkg-config
    actually interpret: a build path there breaks the wheel on any other
    machine. Anything else (strings in binaries, such
    as the vendored conda libraries' compiled-in env paths) is reported,
    not fatal; verify-tree.sh checks R's own files byte for byte. The
    toolchain tree's files are scanned too: its SOURCES and LICENSES/ are
    text under lib/R/bin/, so a build path there is fatal, as in
    verify-toolchain.sh; make's strings are only reported (C18).
    """
    fatal, other = [], []
    for rel, data in files:
        if not any(n in data for n in needles):
            continue
        runtime = b"\0" not in data[:8192] and rel.startswith(("lib/R/etc/", "bin/", "lib/R/bin/", "lib/pkgconfig/"))
        # Comment lines count too: build.zig writes Makeconf's configure
        # line without build paths as well (feat-no-host-paths F1.5).
        if runtime:
            fatal.append(rel)
        else:
            other.append(rel)
    if other:
        shown = ", ".join(other[:8]) + (f", ... ({len(other)} total)" if len(other) > 8 else "")
        print(f"make-wheel: note: build paths only in comments, binaries' strings or non-run-time files: {shown}")
    if fatal:
        die("build-machine paths in run-time files (not a packaged tree?): " + ", ".join(fatal))


def renviron_site(existing: bytes | None, windows: bool = False) -> bytes:
    # R_HOME is <site-packages>/r_zig/R/lib/R; ziglang installs its binary
    # as <site-packages>/ziglang/zig (zig.exe on Windows, where R reads
    # this file as R_HOME/etc/Renviron.site too). Renviron expands a nested default
    # only when it is a whole ${...} term, hence the helper variable. When
    # ziglang lives elsewhere this names a missing file and rzig looks
    # further (zigbuild/tools/rzig/find_zig.zig): PATH, then
    # `python3 -m ziglang` (on Windows also `python -m ziglang`) when that
    # python has ziglang.
    add = (
        "## r-zig wheel: compile packages with the PyPI ziglang package\n"
        "## installed next to this one (see r_zig/__init__.py).\n"
        "R_ZIG_ZIGLANG=${R_HOME}/../../../../ziglang/zig" + (".exe" if windows else "") + "\n"
        "ZIG_BIN=${ZIG_BIN-${R_ZIG_ZIGLANG}}\n"
    ).encode()
    return (existing.rstrip(b"\n") + b"\n\n" + add) if existing else add


def rprofile_site(existing: bytes | None) -> bytes:
    # The per-user package library (b14-l5 U5, experimental): R_LIBS_USER,
    # by default <XDG data home>/R/<platform>-zig/<x.y> (patch 0001;
    # Windows %LOCALAPPDATA%), is created at the first start and put first
    # in .libPaths(), so install.packages() installs there and every later
    # session, the wheel's R from any venv and R embedded through rpy2,
    # finds what it installed. R itself adds that directory only once it
    # exists, and creates it only when an interactive install.packages()
    # asks; without it a pip-installed R installed into the base library
    # inside site-packages, or failed where that is read-only. An
    # R_LIBS_USER the user set is used as it is; NULL or empty: nothing.
    # The extras group's cmake, PyPI's cmake that r-zig-extras requires,
    # installs its programs as <site-packages>/cmake/data/bin/cmake
    # (cmake.exe), which goes first on PATH when it is there, as conda
    # puts the env's bin there, so a package's configure script, makefile
    # or R code (nloptr's tools/cmake_config.R: Sys.which) finds `cmake`
    # with no setup (b15-wheel W4, D7). Here and normalised, not in
    # Renviron.site: Windows' SearchPath, behind Sys.which() and
    # system2(), takes no `..` in a PATH entry (F23), and Renviron cannot
    # resolve one.
    add = (
        b"## r-zig wheel: create the per-user package library (R_LIBS_USER) at the\n"
        b"## first start, so install.packages() uses it and later sessions find it.\n"
        b"local({\n"
        b"  u <- strsplit(Sys.getenv(\"R_LIBS_USER\"), .Platform$path.sep, fixed = TRUE)[[1L]][1L]\n"
        b"  if (!is.na(u) && nzchar(u) && u != \"NULL\" && !dir.exists(u) &&\n"
        b"      dir.create(u, recursive = TRUE, showWarnings = FALSE))\n"
        b"    .libPaths(c(u, .libPaths()))\n"
        b"})\n"
        b"## r-zig wheel: the PyPI cmake package installed next to this one\n"
        b"## (r-zig-extras) first on PATH.\n"
        b"local({\n"
        b"  d <- file.path(R.home(), \"..\", \"..\", \"..\", \"..\", \"cmake\", \"data\", \"bin\")\n"
        b"  if (dir.exists(d))\n"
        b"    Sys.setenv(PATH = paste(normalizePath(d), Sys.getenv(\"PATH\"), sep = .Platform$path.sep))\n"
        b"})\n"
    )
    return (existing.rstrip(b"\n") + b"\n\n" + add) if existing else add


# The six wheels' descriptions. Each says the one recommendation the
# conda packages and the README give (PHASE4 Cg16), and that PyPI has no
# Fortran compiler (B29). {r_version} is R's version, {release} the
# GitHub Release of this build, where the sources of the GPL programs
# the wheels hold are kept (b15-wheel W7, decision WD7 a).
TOOLCHAIN_LINE = """\
To compile packages, add r-zig-toolchain (r-zig-compilers,
r-zig-build-tools and r-zig-extras):

```sh
pip install r-zig-toolchain
```
"""
SOURCES_LINE = """\
The sources of the programs here are kept with the release they came
from, {release}, and each directory's `SOURCES` names its upstream source.
"""
DESCRIPTIONS = {
    DIST_NAME: """\
# r-zig

R {r_version} as a Python wheel: a relocatable R built from source with
the [Zig](https://ziglang.org) toolchain by
[r-zig-pixi](https://github.com/luciorq/r-zig-pixi), with PNG, JPEG,
TIFF and cairo graphics, ICU, libcurl and OpenMP. Tcl/Tk and the
translations of R's messages are not in the wheel.

```sh
pip install r-zig
R --version
Rscript -e 'sessionInfo()'
python -c 'import r_zig; print(r_zig.r_home())'   # R_HOME
```

The version is R's with the r-zig build as `.postN` (4.6.2.post15 is
build 15 of R 4.6.2), and the other r-zig wheels require exactly the
same one: upgrade them together, `pip install -U r-zig-toolchain` (and
r-zig-recommended when installed), not r-zig alone.

`install.packages()` installs packages that need no compiling with this
wheel alone, into the per-user library (`R_LIBS_USER`), which R creates
at the first start and every later session finds. It carries rzig, the
compiler front R's Makeconf names; the compiler and the build tools come
in their own wheels. """ + TOOLCHAIN_LINE + """
r-zig-compilers brings the PyPI [`ziglang`](https://pypi.org/project/ziglang/)
package as the C/C++ compiler, so no system compiler is needed; alone, it
installs packages that have no configure script and no make rules, and
compiles such code at run time (`R CMD SHLIB`: Rcpp's `sourceCpp()`,
inline, TMB) with no make. r-zig-build-tools brings GNU make (and zip),
for the rest: configure scripts, Makevars rules, Objective-C, and installing
pkgbuild, pak or devtools from source once. r-zig-extras brings PyPI's
[`cmake`](https://pypi.org/project/cmake/), for packages that build a
bundled library with CMake. Without a group, an install that needs it
stops and names the wheel to add. PyPI has no Fortran compiler: packages
with Fortran sources need LLVM flang on PATH. R's 15 recommended packages
(MASS, Matrix, survival, mgcv, ...) are the r-zig-recommended wheel.

rpy2 (experimental): when rpy2 would find no other R (`R_HOME` unset and
no `R` on `PATH` other than this wheel's), the wheel's `r_zig.pth` points
rpy2 at this R when rpy2 is first imported, also from a venv that is not
activated. Install r-zig first, then `pip install rpy2` (two commands):
where PyPI has no rpy2-rinterface wheel for the Python (linux, and any
Python newer than its wheels) pip builds it from source, and `r_zig.pth`
makes that build use rpy2's ABI mode, which needs no R. With another R
on `PATH`, rpy2 builds and runs against that R as it does without r-zig;
activate the venv, or set `R_HOME`, to choose this one. uv builds
rpy2-rinterface in an isolated environment that `r_zig.pth` does not
reach: there, `RPY2_CFFI_MODE=ABI uv pip install rpy2`. rpy2's API mode
builds against this R too (linux and macOS, with a C compiler): install
rpy2 with `RPY2_CFFI_MODE=API` and `R_HOME` set to this R's (the output
of `python -c "import r_zig; print(r_zig.r_home())"`), as `r_zig.pth`
leaves a mode you chose alone and so does not point that build at this
R; `R CMD config --ldflags` names only libR and the C library's own
libraries.

Embedding R in a program: `R CMD config --cppflags` and `--ldflags`, or
`pkg-config --cflags --libs libR` with `PKG_CONFIG_PATH` at this wheel's
`r_zig/R/lib/pkgconfig` (linux, macOS).

What the wheel holds is the same on linux, macOS and Windows: the
`png()`, `jpeg()` and `tiff()` devices and the cairo ones (`svg()`,
`cairo_pdf()`), with the fonts they draw with; ICU collation; libcurl;
and OpenMP, whose runtime (LLVM's libomp) is in the wheel. Packages
compiled with `$(SHLIB_OPENMP_CFLAGS)` use it (r-zig-compilers holds its
headers). It registers no process-wide runtime, so it runs beside the
OpenMP runtime of torch, scikit-learn or MKL in one Python process.
`capabilities()` says what is there. Tcl/Tk (the tcltk package) and the
translations of R's messages are not in the wheel:
`capabilities("tcltk")` is FALSE and R's own messages are English. There
is no X11. On linux and macOS R has GNU readline, which makes this wheel
GPL-3.0-only there; on Windows it is GPL-2.0-only OR GPL-3.0-only. R's
BLAS and LAPACK are its internal reference ones. The linux wheels need
glibc 2.17 or newer.

""" + SOURCES_LINE,
    COMPILERS_DIST: """\
# r-zig-compilers

The compilers for the [`r-zig`](https://pypi.org/project/r-zig/) wheel
(R {r_version}): it requires the PyPI
[`ziglang`](https://pypi.org/project/ziglang/) package, which rzig, the
compiler front in r-zig's R_HOME/bin/toolchain, runs as the C/C++
compiler, and exactly the `r-zig` it was built with. Compiled C++
packages link zig's libc++ statically on every OS. On linux it also
holds gcc's libstdc++ C++ headers (conda-forge's libstdcxx-devel,
unchanged, in R_HOME/bin/toolchain/libstdcxx, with `SOURCES` and
`LICENSES/`, the GPL version 3 with the GCC Runtime Library Exception)
for `R_ZIG_ENV_LIBS=1`, where C++ compiles against libstdc++, as the C++
libraries of the distributions and conda-forge do. On every OS
it holds llvm-openmp's headers (omp.h, on Windows also libomp.lib; in
R_HOME/bin/toolchain/openmp, with `SOURCES` and `LICENSES/`, Apache-2.0
WITH LLVM-exception), so packages with OpenMP compile against the libomp
r-zig carries.

With it, `install.packages()` compiles packages that have no configure
script and no make rules, and `R CMD SHLIB` compiles such code at run
time (Rcpp's `sourceCpp()`, inline, TMB) with no make; once pkgbuild or
pak is installed, their compiler check passes too. """ + TOOLCHAIN_LINE + """
PyPI has no Fortran compiler: packages with Fortran sources need LLVM
flang on PATH.
""",
    BUILD_TOOLS_DIST: """\
# r-zig-build-tools

The build tools for the [`r-zig`](https://pypi.org/project/r-zig/) wheel
(R {r_version}): GNU make, which R runs for configure scripts, Makevars
rules and Objective-C, and Info-ZIP zip, which `R CMD INSTALL --build`
and `utils::zip()` run. Installing pkgbuild, pak or
devtools from source needs make once: processx has Makevars rules, and ps
and pak have configure scripts. It requires exactly the `r-zig` it was
built with. """ + TOOLCHAIN_LINE + """
GNU make and zip are built from their release sources with zig
(zigbuild/make, zigbuild/zip), in R_HOME/bin/toolchain/usr/bin, which
r-zig's etc/Renviron puts first on PATH: `usr/SOURCES` names each
package and where its source is, and `usr/LICENSES/` holds their
licences (make: the GPL version 3 or later, with r-zig's patch to it,
which with its release tarball is its complete source; zip: the
Info-ZIP licence).

""" + SOURCES_LINE,
    BUILD_TOOLS_DIST + "-windows": """\
# r-zig-build-tools

The build tools for the [`r-zig`](https://pypi.org/project/r-zig/) wheel
(R {r_version}) on Windows: sh, GNU make and the tools R's makefiles run
(rzig's sh, sed, awk, grep, find and coreutils, busybox-w32's tar, gzip,
unzip, xz and patch, GNU make, Info-ZIP zip, cygpath and pkgconf, and
r-zig's dlltool for Rust's windows-gnu
crates), for configure scripts, Makevars rules and
installing pkgbuild, pak or devtools from source. It requires exactly
the `r-zig` it was built with. To compile packages, add
r-zig-toolchain (r-zig-compilers, r-zig-build-tools and r-zig-extras):

```sh
pip install r-zig-toolchain
```

The programs are built from their release sources with zig, for this
platform (aarch64 on win_arm64), in R_HOME/bin/toolchain/usr/bin, which
r-zig's etc/Rcmd_environ puts first on PATH: `usr/SOURCES` names each
package and where its source is, and `usr/LICENSES/` holds their licence
files (busybox-w32: GPL-2.0-only, and GNU make: GPL-3.0-or-later, each
with r-zig's patches to it, which with its release tarball are its
complete source). No MSYS2 program is in
it; an MSYS2 userland (Rtools45's or Git for Windows' usr\bin) still
works through R's own `R_CUSTOM_TOOLS_PATH`, with
`CMAKE_GENERATOR=MSYS Makefiles`.

""" + SOURCES_LINE,
    EXTRAS_DIST: """\
# r-zig-extras

The extras for the [`r-zig`](https://pypi.org/project/r-zig/) wheel (R
{r_version}): it requires the PyPI [`cmake`](https://pypi.org/project/cmake/)
package (below 4.5, as conda's r-zig-extras), for packages that build a
bundled library with CMake (nloptr, s2, RcppParallel's TBB, ...), and
exactly the `r-zig` it was built with. It holds no files: r-zig's
R_HOME/etc/Rprofile.site puts the cmake installed next to it first on
PATH, so a package's configure script or makefile finds it with no
setup, also from a venv that is not activated. """ + TOOLCHAIN_LINE,
    TOOLCHAIN_DIST: """\
# r-zig-toolchain

Everything the [`r-zig`](https://pypi.org/project/r-zig/) wheel (R
{r_version}) needs to compile packages: r-zig-compilers (the PyPI
[`ziglang`](https://pypi.org/project/ziglang/) package as the C/C++
compiler), r-zig-build-tools (GNU make, zip and pkgconf; on Windows
also rzig's sh and applets) and r-zig-extras (the PyPI
[`cmake`](https://pypi.org/project/cmake/) package). It holds no files.

```sh
pip install r-zig-toolchain
```

The wheels pin each other exactly: upgrade with
`pip install -U r-zig-toolchain`. PyPI has no Fortran compiler: packages
with Fortran sources need LLVM flang on PATH.
""",
    RECOMMENDED_DIST: """\
# r-zig-recommended

R's 15 recommended packages (MASS, lattice, Matrix, nlme, survival, boot,
cluster, codetools, foreign, KernSmooth, rpart, class, nnet, spatial,
mgcv) for the [`r-zig`](https://pypi.org/project/r-zig/) wheel (R
{r_version}), built from the sources R {r_version} carries with the same
toolchain, in R_HOME/library, as R's own installers have them. It
requires exactly the `r-zig` it was built with; upgrade it with r-zig.

```sh
pip install r-zig-recommended
Rscript -e 'library(Matrix); library(mgcv)'
```

mgcv uses OpenMP, the libomp r-zig carries, on every OS. Each
package's licence is in its DESCRIPTION (and Matrix's bundled
SuiteSparse's in its LICENCE file).

""" + SOURCES_LINE,
}


def metadata(dist: str, version: str, r_version: str, release: str, cxx: bool = False, windows: bool = False,
             bt_license: str = MAKE_LICENSE) -> str:
    """A wheel's METADATA, from one table for the six (B29 a): its
    summary, licence (PHASE4 open point E a) and requirements, each on
    exactly this r-zig and r-zig-toolchain on exactly the three groups
    (PHASE4 open point A a). `cxx`: r-zig-compilers holds libstdc++'s
    headers (linux) beside llvm-openmp's, which it holds on every OS;
    `windows`: r-zig keeps R's own licence there, and is GPL-3.0-only
    on linux and macOS (GNU readline in libR, RC-D7); `release`: the
    GitHub Release the descriptions link."""
    summary, license_, requires = {
        DIST_NAME: (f"R {r_version} built with zig, relocatable: PNG, JPEG, TIFF and cairo graphics, ICU, libcurl, OpenMP",
                    R_LICENSE if windows else R_UNIX_LICENSE, []),
        COMPILERS_DIST: (f"The r-zig compilers for R {r_version}: zig, from the PyPI ziglang package, "
                         + ("libstdc++'s C++ headers and the OpenMP headers" if cxx else "and the OpenMP headers"),
                         CXX_OMP_LICENSE if cxx else R_OMP_LICENSE,
                         [f"{DIST_NAME}=={version}", ZIGLANG_REQUIREMENT]),
        BUILD_TOOLS_DIST: (f"The r-zig build tools for R {r_version}: "
                           + ("rzig's sh and applets, GNU make, zip and pkgconf" if windows else "GNU make and zip"),
                           bt_license, [f"{DIST_NAME}=={version}"]),
        EXTRAS_DIST: (f"The r-zig extras for R {r_version}: cmake, from the PyPI cmake package",
                      R_LICENSE, [f"{DIST_NAME}=={version}", CMAKE_REQUIREMENT]),
        TOOLCHAIN_DIST: (f"The r-zig toolchain for R {r_version}: r-zig-compilers, r-zig-build-tools and r-zig-extras",
                         R_LICENSE, [f"{COMPILERS_DIST}=={version}", f"{BUILD_TOOLS_DIST}=={version}",
                                     f"{EXTRAS_DIST}=={version}"]),
        RECOMMENDED_DIST: (f"R's 15 recommended packages (MASS, Matrix, mgcv, survival, ...) for r-zig, R {r_version}",
                           RECOMMENDED_LICENSE, [f"{DIST_NAME}=={version}"]),
    }[dist]
    text = DESCRIPTIONS.get(dist + "-windows" if windows else dist, DESCRIPTIONS[dist])
    return (
        "Metadata-Version: 2.1\n"
        f"Name: {dist}\n"
        f"Version: {version}\n"
        f"Summary: {summary}\n"
        "Home-page: https://github.com/luciorq/r-zig-pixi\n"
        f"License: {license_}\n"
        "Classifier: Programming Language :: R\n"
        + "".join(f"Classifier: License :: OSI Approved :: {c}\n" for c in LICENSE_CLASSIFIERS.get(license_, []))
        + ("Classifier: Operating System :: Microsoft :: Windows\n" if windows else
           "Classifier: Operating System :: POSIX :: Linux\n"
           "Classifier: Operating System :: MacOS\n")
        + "Requires-Python: >=3.8\n"
        + "".join(f"Requires-Dist: {r}\n" for r in requires)
        + "Description-Content-Type: text/markdown\n"
        "\n" + text.replace("{r_version}", r_version).replace("{release}", release)
    )


def record_hash(data: bytes) -> str:
    digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
    return f"sha256={digest}"


def recipe_build_number() -> int:
    """The conda build number, recipe/recipe.yaml's one `  number: N`
    line (b15-wheel W9): the wheels' `.postN`, the release tag's `-N`."""
    path = os.path.join(ROOT, "recipe", "recipe.yaml")
    with open(path, encoding="utf-8") as f:
        found = re.findall(r"^  number: (\d+)[ \t]*$", f.read(), re.M)
    if len(found) != 1:
        die(f"{path}: expected one `  number: N` line (the build number), found {len(found)}")
    return int(found[0])


def recommended_license() -> None:
    """RECOMMENDED_LICENSE is the recipe's r-zig-recommended `license:`
    line, so the wheel and the conda package cannot drift (b15-wheel W6)."""
    path = os.path.join(ROOT, "recipe", "recipe.yaml")
    with open(path, encoding="utf-8") as f:
        m = re.search(r"^      name: r-zig-recommended$.*?^      license: ([^\n]*)$", f.read(), re.M | re.S)
    if not m or m.group(1).strip() != RECOMMENDED_LICENSE:
        die(f"{path}: r-zig-recommended's license is {m.group(1).strip() if m else 'missing'!r}, "
            f"make-wheel.py's RECOMMENDED_LICENSE {RECOMMENDED_LICENSE!r}: make them one")


def remove_stale(out_dir: str, r_version: str, plat: str) -> None:
    """This R's earlier r-zig wheels for this platform, any `.postN` and
    build tag, so that the out dir holds one wheel of each name for it
    (the wheel tests' rule) after a build-number bump."""
    names = "|".join(re.escape(n.replace("-", "_")) for n in
                     (DIST_NAME, COMPILERS_DIST, BUILD_TOOLS_DIST, EXTRAS_DIST, TOOLCHAIN_DIST, RECOMMENDED_DIST))
    pat = re.compile(rf"(?:{names})-{re.escape(r_version)}(?:\.post\d+)?(?:-\d[^-]*)?-py3-none-{re.escape(plat)}\.whl")
    for f in sorted(os.listdir(out_dir)) if os.path.isdir(out_dir) else []:
        if pat.fullmatch(f):
            os.remove(os.path.join(out_dir, f))
            print(f"make-wheel: removed the earlier {f}")


def conda_platform(rbin: tuple[str, ...] | None) -> str:
    """The tree's platform as conda and the standalone archives name it
    (scripts/env.sh's PLAT): a Windows tree's from its R.dll (`rbin`,
    main()'s: bin/x64 is win-64, bin win-arm64), a unix tree's from this
    machine, which built it, as platform_tags takes the wheel's tag."""
    if rbin is not None:
        return "win-64" if rbin == ("bin", "x64") else "win-arm64"
    system, machine = platform.system(), platform.machine().lower()
    arch = {"amd64": "x86_64", "arm64": "aarch64"}.get(machine, machine)
    if system == "Linux":
        return "linux-64" if arch == "x86_64" else f"linux-{arch}"
    if system == "Darwin":
        return "osx-64" if arch == "x86_64" else "osx-arm64" if arch == "aarch64" else f"osx-{arch}"
    die(f"no conda platform name for {system} (a Windows tree is recognised by its Library/lib/R/bin/x64/R.dll or Library/lib/R/bin/R.dll)")
    return ""


def addon_files(archive: str, top: str, windows: bool) -> list[str]:
    """The files of a standalone add-on archive (package-standalone.sh),
    as paths inside the tree the wheel takes: each member is
    <top>/<path in the tree>, and a Windows tree's are under Library/,
    which is what the wheel takes (the module docstring). Directory
    members are not files. Read with the stdlib (tarfile, zipfile)."""
    if not os.path.isfile(archive):
        die(f"no {archive}: the r-zig wheel is the tree without the files of that add-on archive — "
            "run `pixi run package` first (--addon-archives names another directory than dist)")
    try:
        if archive.endswith(".zip"):
            with zipfile.ZipFile(archive) as z:
                names = [i.filename.replace("\\", "/") for i in z.infolist() if not i.is_dir()]
        else:
            with tarfile.open(archive, "r:*") as t:
                names = [m.name for m in t.getmembers() if not m.isdir()]
    except (tarfile.TarError, zipfile.BadZipFile, OSError) as e:
        die(f"{archive} cannot be read ({e}) — run `pixi run package` again")
    head = f"{top}/" + ("Library/" if windows else "")
    out = []
    for name in names:
        name = name[2:] if name.startswith("./") else name
        if not name.startswith(head) or name == head:
            die(f"{archive}: the member {name} is not under {head} — not an add-on archive of this R (run `pixi run package` again)")
        out.append(name[len(head):])
    if not out:
        die(f"{archive} holds no file — run `pixi run package` again")
    return out


def main() -> None:
    r_version = os.environ.get("R_VERSION") or die("R_VERSION not set — run through `pixi run -e wheel wheel`")

    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--prefix", default=os.path.join(ROOT, "dist", "r", f"R-{r_version}-zig"),
                    help="installed R tree, as zig-build.sh leaves it (default: %(default)s)")
    ap.add_argument("--toolchain-prefix", default=os.path.join(ROOT, "dist", "toolchain", f"R-{r_version}-zig"),
                    help="toolchain tree, as zig-toolchain.sh leaves it (default: %(default)s)")
    ap.add_argument("--recommended-prefix", default=os.path.join(ROOT, "dist", "recommended", f"R-{r_version}-zig"),
                    help="R's recommended packages, as zig-recommended.sh leaves them (default: %(default)s)")
    ap.add_argument("--addon-archives", default=os.path.join(ROOT, "dist"),
                    help="the directory of the tree's standalone archives, as package-standalone.sh leaves them: "
                         "the files of its translations and tcltk add-on archives are left out of r-zig (default: %(default)s)")
    ap.add_argument("--out-dir", default=os.path.join(ROOT, "dist", "wheel"))
    build_number = recipe_build_number()
    ap.add_argument("--version", default=f"{r_version}.post{build_number}",
                    help="wheel version (default: %(default)s, the R version and the recipe's build number)")
    ap.add_argument("--build-tag", default="", help="wheel build tag, e.g. 1 (PEP 427)")
    args = ap.parse_args()

    prefix = os.path.abspath(args.prefix)
    tc_prefix = os.path.abspath(args.toolchain_prefix)
    rec_prefix = os.path.abspath(args.recommended_prefix)
    # the GitHub Release of this build (release.yaml's tag v<R>-<build>)
    release = f"https://github.com/luciorq/r-zig-pixi/releases/tag/v{r_version}-{build_number}"
    # A Windows tree is conda's layout: its contents are under Library/,
    # which is what the wheel takes (the module docstring), in both trees.
    # R's bin directory under R_HOME: bin/x64 on win-64, bin on win-arm64
    rbin = next((d for d in (("bin", "x64"), ("bin",)) if os.path.isfile(os.path.join(prefix, "Library", "lib", "R", *d, "R.dll"))), None)
    windows = rbin is not None
    # the R tree as it was installed (Windows: above Library/), which the
    # add-on archives' members are relative to
    tree_root = prefix
    if windows:
        prefix, tc_prefix, rec_prefix = (os.path.join(p, "Library") for p in (prefix, tc_prefix, rec_prefix))
    exe = ".exe" if windows else ""
    if not os.path.isfile(os.path.join(prefix, "lib", "R", "bin", *((*rbin[1:], "R.dll") if windows else ("exec", "R")))):
        die(f"no R build at {prefix} — run `pixi run build` first")
    # rzig, under CC's name and under the name install.R's hook runs it by
    # (patch 0013): the base's (B19)
    for name in ("gcc.exe", "rzig.exe") if windows else ("zig-cc", "rzig"):
        if not os.path.isfile(os.path.join(prefix, "lib", "R", "bin", "toolchain", name)):
            die(f"{prefix} has no R_HOME/bin/toolchain/{name} — run `pixi run build` first")
    # the vendored conda libraries: lib/ on unix, beside R.dll on Windows
    # (zlib.dll, where the tree vendors any). One R (wave 17) links zig-libs'
    # archives on unix and may vendor nothing: then the records name the
    # zig-libs packages (share/licenses/SOURCES) instead
    # (one R on Windows, wave 18: the same, under Library/)
    if windows:
        vendored = os.path.isfile(os.path.join(prefix, "lib", "R", *rbin, "zlib.dll"))
    else:
        vendored = any(re.search(r"\.(so(\.\d+)*|dylib)$", f) for f in os.listdir(os.path.join(prefix, "lib")))
    sources = os.path.join(prefix, "share", "licenses", "SOURCES")
    if not vendored and os.path.isfile(sources):
        with open(sources, "rb") as f:
            vendored = b"\npackage: zig-zlib\n" in b"\n" + f.read()
    if not vendored:
        die(f"no vendored libraries in {prefix} — run `pixi run build` first")
    if not windows:
        with open(os.path.join(prefix, "lib", "R", "etc", "Renviron"), "rb") as f:
            has_ca = b"\nR_ZIG_CA_BUNDLE=" in b"\n" + f.read()
        if not (has_ca and os.path.isfile(os.path.join(prefix, "ssl", "cacert.pem"))):
            die(f"{prefix} has no CA bundle (ssl/cacert.pem, R_ZIG_CA_BUNDLE) — run `pixi run build` first")
    if not os.path.isfile(os.path.join(prefix, "share", "licenses", "SOURCES")):
        die(f"{prefix} has no records (share/licenses/SOURCES) — run `pixi run build` first")
    if not os.path.isfile(os.path.join(tc_prefix, "lib", "R", "bin", "toolchain", "usr", "bin", "make" + exe)):
        die(f"no GNU make in the toolchain tree {tc_prefix} — run `pixi run toolchain` first")
    linux = not windows and platform.system() == "Linux"
    if linux and not os.path.isfile(os.path.join(tc_prefix, TOOLCHAIN_CXX, "SOURCES")):
        die(f"no libstdc++ headers in the toolchain tree {tc_prefix} ({TOOLCHAIN_CXX}) — run `pixi run toolchain` first")
    if not os.path.isfile(os.path.join(tc_prefix, TOOLCHAIN_ZIG_LICENSES, "LICENSE")):
        die(f"no zig licences in the toolchain tree {tc_prefix} ({TOOLCHAIN_ZIG_LICENSES}) — run `pixi run toolchain` first")
    recommended_license()
    if args.build_tag and not args.build_tag[0].isdigit():
        die("--build-tag must start with a digit (PEP 427)")

    base = f"{IMPORT_NAME}/R/"
    tree = collect_tree(prefix)
    print(f"make-wheel: {len(tree)} files from {prefix}")
    # r-zig is the base and graphics (RC-D8): the tree without the files
    # of the translations and tcltk add-ons, which are the members of
    # their standalone archives (the wheel env has no zig to read
    # zigbuild/addons.tsv with). A member that is no file of this tree
    # says the archives are another build's. The licence texts of what
    # only an add-on holds are its members too (share/licenses/<package>/),
    # so r-zig's records below are those of what it holds. A directory
    # that this leaves empty is not in the wheel: a wheel has files only.
    plat = conda_platform(rbin)
    left_out: set[str] = set()
    for addon in ADDONS_OUT:
        archive = os.path.join(os.path.abspath(args.addon_archives),
                               f"R-{r_version}-{plat}-{addon}.{'zip' if windows else 'tar.gz'}")
        members = addon_files(archive, f"R-{r_version}-zig", windows)
        missing = sorted(m for m in members if not os.path.lexists(os.path.join(prefix, *m.split("/"))))
        if missing:
            die(f"{archive} is not this tree's: {tree_root} has no {missing[0]}"
                + (f" (and {len(missing) - 1} more)" if len(missing) > 1 else "")
                + " — run `pixi run package` again after `pixi run build`")
        left_out |= set(members)
        print(f"make-wheel: {len(members)} files of the {addon} add-on left out ({os.path.basename(archive)})")
    tree = [(rel, path) for rel, path in tree if rel not in left_out]
    # what the two add-ons are by name: a file of theirs still here says
    # the archives are older than the tree
    stale = [rel for rel, _ in tree if rel.startswith(("lib/R/library/translations/", "lib/R/library/tcltk/", "lib/R/Tcl/"))
             or re.match(r"lib/(lib)?(tcl|tk)8", rel) or "/libopenblas_zig." in rel]
    if stale:
        die(f"{tree_root} holds {stale[0]}" + (f" (and {len(stale) - 1} more)" if len(stale) > 1 else "")
            + f", a file of the translations, tcltk or openblas add-on that the archives in {args.addon_archives} do not have "
            "— run `pixi run package` again after `pixi run build`")
    print(f"make-wheel: {len(tree)} files for r-zig, the base and graphics")
    # the build-tools group's usr/, on every OS, and on unix its rcmd/
    bt_dirs = (TOOLCHAIN_USR,) if windows else (TOOLCHAIN_USR, TOOLCHAIN_RCMD)
    # OpenMP, on every OS (RC-D5): the runtime, libomp, vendored by zig
    # build (lib/libomp.* on unix, libomp.dll beside R.dll on Windows), is
    # the R tree's and r-zig's; the compilers wheel takes openmp/
    omp_rt = [rel for rel, _ in tree
              if (rel == f"lib/R/{'/'.join(rbin)}/libomp.dll" if windows else re.fullmatch(r"lib/libomp\.[^/]*", rel))]
    if not omp_rt:
        die(f"{prefix} has no libomp ({'libomp.dll beside R.dll' if windows else 'lib/libomp.*'}), R's OpenMP runtime "
            "— run `pixi run build` first")
    for f in ("SOURCES", "include/omp.h") + (("lib/libomp.lib",) if windows else ()):
        if not os.path.isfile(os.path.join(tc_prefix, TOOLCHAIN_OMP, f)):
            die(f"no {TOOLCHAIN_OMP}{f} in the toolchain tree {tc_prefix} — run `pixi run toolchain` first")
    with open(os.path.join(tc_prefix, TOOLCHAIN_OMP, "SOURCES"), encoding="utf-8") as f:
        if f"\nlicense: {OMP_LICENSE}\n" not in "\n" + f.read():
            die(f"{tc_prefix}'s {TOOLCHAIN_OMP}SOURCES names another licence than {OMP_LICENSE!r}: update OMP_LICENSE")
    cc_dirs = ((TOOLCHAIN_CXX,) if linux else ()) + (TOOLCHAIN_OMP,)
    tc_tree = [(rel, path) for rel, path in collect_tree(tc_prefix)
               if rel.startswith(bt_dirs) or (cc_dirs and rel.startswith(cc_dirs))]
    print(f"make-wheel: {len(tc_tree)} files from {tc_prefix}/{' and '.join(bt_dirs + cc_dirs)}")
    # rcmd/ is shared: the R tree's rzig as patch and curl, the toolchain
    # tree's pkgconf; a name in both is a leftover of an older build
    tc_rcmd = {rel for rel, _ in tc_tree if rel.startswith(TOOLCHAIN_RCMD)}
    both = sorted(tc_rcmd & {rel for rel, _ in tree})
    if both:
        die(f"{prefix}'s R_HOME/bin/toolchain has {both[0][len(TOOLCHAIN_PREFIX):]}, which is the toolchain tree's — remove {prefix} and run `pixi run build` again")
    files: list[tuple[str, bytes]] = []  # (path inside the trees, content)
    modes: dict[str, int] = {}
    for rel, path in tree + tc_tree:
        if os.path.islink(path):
            print(f"make-wheel: note: dereferencing symlink {rel} (wheels cannot hold symlinks)")
        with open(path, "rb") as f:
            files.append((rel, f.read()))
        modes[rel] = stat.S_IMODE(os.stat(path).st_mode)

    # r-zig-recommended's files: R_HOME/library/<package>/ of the
    # recommended tree for each package R's share/make/vars.mk names
    # (R_PKGS_RECOMMENDED), no other directory there; the R tree has none
    # of them (pixi.toml: never in the R tree), so no two RECORDs share a
    # file (b15-wheel W6)
    vars_mk = dict(files).get("lib/R/share/make/vars.mk", b"").decode("utf-8", "replace")
    m = re.search(r"^R_PKGS_RECOMMENDED *= *(.*)$", vars_mk, re.M)
    rec_names = set(m.group(1).split()) if m else set()
    if not rec_names:
        die(f"{prefix}'s R_HOME/share/make/vars.mk names no R_PKGS_RECOMMENDED — run `pixi run build` first")
    rec_lib = "lib/R/library/"
    rec_have = set(os.listdir(os.path.join(rec_prefix, rec_lib))) if os.path.isdir(os.path.join(rec_prefix, rec_lib)) else set()
    if rec_have != rec_names:
        die(f"the recommended tree {rec_prefix}'s R_HOME/library holds {' '.join(sorted(rec_have)) or 'nothing'}, "
            f"not R's {len(rec_names)} recommended packages — run `pixi run recommended` first")
    rec_files: list[tuple[str, bytes]] = []
    rec_tree = [(rel, path) for rel, path in collect_tree(rec_prefix) if rel.startswith(rec_lib)]
    for rel, path in rec_tree:
        with open(path, "rb") as f:
            rec_files.append((rel, f.read()))
        modes[rel] = stat.S_IMODE(os.stat(path).st_mode)
    print(f"make-wheel: {len(rec_files)} files from {rec_prefix}/{rec_lib} ({len(rec_names)} packages)")
    clash = sorted({r for r, _ in rec_files} & {r for r, _ in files})
    if clash:
        die(f"the R tree {prefix} holds recommended packages' files too: {', '.join(clash[:5])} — rebuild it (pixi run build)")

    # The R tree's R_HOME/bin/toolchain holds rzig only, under each of its
    # names (feat-standalone-toolchain B19, B30), and on linux rzig's link
    # object, dso_fini.o (rzig's build.zig, linkObject;
    # feat-r-home-link-objects), and libstdc++'s two shims in
    # libstdcxx-shim/ (feat-linux-libstdcxx; verify-helpers.sh's
    # base_extra_files): anything else there is a leftover of an
    # older build, since zig's install never removes a file, and would
    # ship in r-zig (a usr/ there, beside the toolchain tree's in
    # r-zig-build-tools). The R tree's files come first in `files`.
    rzig = dict(files)[TOOLCHAIN_PREFIX + ("gcc.exe" if windows else "zig-cc")]
    # the build tools' usr/ is the toolchain tree's alone: one in the R
    # tree is a leftover of a build before backlog N15-17, when R's build
    # installed rustc's dlltool.exe there
    old_usr = [r for r, _ in files[:len(tree)] if r.startswith(TOOLCHAIN_USR)]
    if old_usr:
        die(f"{prefix}'s R_HOME/bin/toolchain has {old_usr[0][len(TOOLCHAIN_PREFIX):]}, which is the toolchain tree's — remove {prefix} and run `pixi run build` again")
    if windows:
        # rustc's usr/bin/dlltool.exe is rzig, built by the toolchain build
        # from the same sources as R's: the --version text both carry
        # (binutils.zig) names rzig and the zig that built it
        def dlltool_text(data: bytes) -> bytes | None:
            i = data.find(b"GNU-compatible dlltool (rzig, zig dlltool, ")
            return data[i:data.find(b")", i) + 1] if i >= 0 else None
        dlltool = dict(files[len(tree):]).get(TOOLCHAIN_USR + "bin/dlltool.exe", b"")
        if dlltool_text(dlltool) is None or dlltool_text(dlltool) != dlltool_text(rzig):
            die(f"the toolchain tree {tc_prefix} has no {TOOLCHAIN_USR}bin/dlltool.exe that is rzig as {prefix}'s is — run `pixi run toolchain` first")
        win_tags = windows_tags(files[:len(tree)] + [f for f in files[len(tree):] if f[0].startswith(bt_dirs)])
        link_object = TOOLCHAIN_PREFIX + WINDOWS_LINK_OBJECTS[win_tags[0]]
        missing = [n for n in WINDOWS_RZIG_NAMES if dict(files[:len(tree)]).get(TOOLCHAIN_PREFIX + n) != rzig]
        if missing:
            die(f"{prefix}'s R_HOME/bin/toolchain lacks rzig as {', '.join(missing)} — run `pixi run build` first")
    else:
        link_object = TOOLCHAIN_PREFIX + "dso_fini.o" if linux else None
    if link_object and link_object not in dict(files[:len(tree)]):
        die(f"{prefix} has no R_HOME/bin/{link_object[len('lib/R/bin/'):]}, rzig's link object — run `pixi run build` first")
    shims = {TOOLCHAIN_SHIM + "bits/c++config.h", TOOLCHAIN_SHIM + "sys/single_threaded.h"} if linux else set()
    if not shims <= set(dict(files[:len(tree)])):
        die(f"{prefix} has no R_HOME/bin/toolchain/libstdcxx-shim/ headers — run `pixi run build` first")
    # linux: the C++ runtime marker rzig adds to libc++ C++ links (rzig's
    # build.zig markerObject; b16 T9, B16-D54)
    marker = TOOLCHAIN_PREFIX + "cxx_libcxx.o" if linux else None
    if marker and marker not in dict(files[:len(tree)]):
        die(f"{prefix} has no R_HOME/bin/toolchain/cxx_libcxx.o, rzig's C++ runtime marker — run `pixi run build` first")
    stray = [r for r, d in files[:len(tree)] if r.startswith(TOOLCHAIN_PREFIX) and d != rzig and r != link_object and r != marker and r not in shims]
    if stray:
        die(f"not rzig in {prefix}'s R_HOME/bin/toolchain: {', '.join(stray)} — remove {prefix} and run `pixi run build` again")

    needles = [ROOT.encode()]
    if os.environ.get("CONDA_PREFIX"):
        needles.append(os.environ["CONDA_PREFIX"].encode())
    # Windows paths are written with either slash
    needles += [n.replace(b"\\", b"/") for n in needles if b"\\" in n]
    leak_scan(files + rec_files, needles)

    renv = "lib/R/etc/Renviron.site"
    existing = dict(files).get(renv)
    files = [(r, d) for r, d in files if r != renv] + [(renv, renviron_site(existing, windows))]
    modes.setdefault(renv, 0o644)
    rprof = "lib/R/etc/Rprofile.site"
    existing = dict(files).get(rprof)
    files = [(r, d) for r, d in files if r != rprof] + [(rprof, rprofile_site(existing))]
    modes.setdefault(rprof, 0o644)

    # r-zig-build-tools' files: the toolchain tree's usr/ (on Windows with
    # rzig as dlltool.exe) and its rcmd/ (unix: pkgconf). Everything else,
    # rzig under its names in R_HOME/bin/toolchain and as rcmd/patch and
    # rcmd/curl, is r-zig's (B19, B29 a).
    def is_bt(r: str) -> bool:
        return r.startswith(TOOLCHAIN_USR) or r in tc_rcmd
    bt_files = [(r, d) for r, d in files if is_bt(r)]
    cc_files = [(r, d) for r, d in files if cc_dirs and r.startswith(cc_dirs)]
    files = [(r, d) for r, d in files if not is_bt(r) and not (cc_dirs and r.startswith(cc_dirs))]
    # r-zig-build-tools' licence, one rule on every OS (b15-wheel W3): every
    # package's that the group's SOURCES name (unix: GNU make's and
    # Info-ZIP zip's), and its dist-info licences the texts its
    # usr/LICENSES/ and rcmd/LICENSES/ hold, at their place there
    # (make/COPYING, pkgconf/COPYING)
    bt_licenses = sorted({line[len("license: "):].strip() for r, d in bt_files if r.endswith("/SOURCES")
                          for line in d.decode("utf-8", "replace").splitlines() if line.startswith("license: ")})
    if not bt_licenses:
        die(f"no license lines in {tc_prefix}'s {TOOLCHAIN_USR}SOURCES — run `pixi run toolchain` first")
    bt_license = " AND ".join(f"({x})" if " " in x else x for x in bt_licenses)
    bt_dist_licenses = [(r[len(top + "LICENSES/"):], d) for r, d in sorted(bt_files)
                        for top in (TOOLCHAIN_USR, TOOLCHAIN_RCMD) if r.startswith(top + "LICENSES/")]
    if not bt_dist_licenses:
        die(f"no licence texts in {tc_prefix}'s {TOOLCHAIN_USR}LICENSES/ — run `pixi run toolchain` first")

    # r-zig's MIT text and zig's texts (compiler_rt and the libc start
    # files zig links into each binary), for every wheel that holds a
    # binary zig built (b15-wheel W11), as conda's info/licenses
    # (recipe.yaml's licenses/r-zig/LICENSE and licenses/zig/**)
    with open(os.path.join(ROOT, "LICENSE"), "rb") as f:
        zig_built = [("r-zig/LICENSE", f.read())]
    zig_lic_dir = os.path.join(tc_prefix, TOOLCHAIN_ZIG_LICENSES)
    for rel, path in collect_tree(zig_lic_dir):
        with open(path, "rb") as f:
            zig_built.append((f"zig/{rel}", f.read()))

    # Windows: windows_tags' one machine, of the R tree and the build tools
    # Linux: the paths of those files that are ELF files, which
    # runtime_manifest reads (the tag set's files: the R tree, the build
    # tools' usr/, the recommended packages)
    elf_paths: list[str] = []
    if not windows and platform.system() == "Linux":
        tag_rels = {r for r, _ in files + bt_files + rec_files}
        for rel, path in tree + tc_tree + rec_tree:
            if rel in tag_rels:
                with open(path, "rb") as f:
                    if f.read(4) == b"\x7fELF":
                        elf_paths.append(path)
    tags = win_tags if windows else platform_tags(files + bt_files + rec_files, elf_paths, tc_prefix)
    build = f"-{args.build_tag}" if args.build_tag else ""
    remove_stale(args.out_dir, r_version, ".".join(tags))

    pkg_dir = os.path.join(ROOT, "python", IMPORT_NAME)
    entries: list[tuple[str, bytes, int]] = []
    for name in sorted(os.listdir(pkg_dir)):
        if name.endswith(".py"):
            with open(os.path.join(pkg_dir, name), "rb") as f:
                src = f.read().replace(b"@R_VERSION@", r_version.encode()).replace(b"@WHEEL_VERSION@", args.version.encode())
            entries.append((f"{IMPORT_NAME}/{name}", src, 0o644))
    # site-packages/r_zig.pth: at every start of this Python, a finder
    # that acts on two imports only, and only where rpy2 would find no R
    # or this wheel's R (R_HOME unset; no R on PATH, or an r-zig R):
    # rpy2's first import sets R_HOME and RPY2_CFFI_MODE=ABI (unless
    # set), so rpy2 finds this R from a venv that is not activated;
    # setuptools' first import in an rpy2 source tree sets
    # RPY2_CFFI_MODE=ABI, so pip builds rpy2-rinterface with no R and no
    # variable. With another R on PATH rpy2 builds and runs as without
    # r-zig (python/r_zig/_rpy2.py; b14-l5 D25-D27, experimental)
    entries.append((f"{IMPORT_NAME}.pth", f"import {IMPORT_NAME}._rpy2\n".encode(), 0o644))
    entries += [(base + rel, data, modes[rel]) for rel, data in sorted(files)]

    # R's GPL text: R_HOME/COPYING, on Windows R_HOME/doc/COPYING
    with open(os.path.join(prefix, "lib", "R", "doc" if windows else "", "COPYING"), "rb") as f:
        copying = f.read()
    # r-zig's licences: R's COPYING, and the tree's records, SOURCES and
    # each vendored package's texts, at their place under share/licenses
    # (B33 a; PHASE8 open point E a), r-zig's and zig's among them
    # (installBase, b15 W11), at the paths zig_built gives them: the same
    # texts, kept once (write_wheel). No License-File lines: METADATA is
    # version 2.1, and License-File is 2.4's.
    records = [(rel[len("share/licenses/"):], data) for rel, data in files if rel.startswith("share/licenses/")]
    entry_points = f"[console_scripts]\nR = {IMPORT_NAME}:main\nRscript = {IMPORT_NAME}:main_rscript\n"
    v = args.version
    write_wheel(args, DIST_NAME, tags, build, entries, metadata(DIST_NAME, v, r_version, release, windows=windows), entry_points,
                [("COPYING", copying)] + records + zig_built)

    # the build tools under their SOURCES' licences, and r-zig-extras and
    # r-zig-toolchain, wheels of requirements alone (E a; B29 a; W4)
    bt_entries = [(base + rel, data, modes[rel]) for rel, data in sorted(bt_files)]
    write_wheel(args, BUILD_TOOLS_DIST, tags, build, bt_entries,
                metadata(BUILD_TOOLS_DIST, v, r_version, release, windows=windows, bt_license=bt_license), None,
                bt_dist_licenses + zig_built)
    # r-zig-compilers: on linux libstdc++'s headers, with R's COPYING and
    # gcc's texts (their LICENSES/, also in the wheel at their place), and
    # on every OS llvm-openmp's headers with its texts, likewise
    cc_entries = [(base + rel, data, modes[rel]) for rel, data in sorted(cc_files)]
    cc_licenses = [(f"{d[len(TOOLCHAIN_PREFIX):]}{rel[len(d + 'LICENSES/'):]}", data)
                   for d in cc_dirs for rel, data in sorted(cc_files) if rel.startswith(d + "LICENSES/")]
    if not any(r.startswith("openmp/") for r, _ in cc_licenses):
        die(f"no licence texts in {tc_prefix}'s {TOOLCHAIN_OMP}LICENSES/ — run `pixi run toolchain` first")
    write_wheel(args, COMPILERS_DIST, tags, build, cc_entries,
                metadata(COMPILERS_DIST, v, r_version, release, any(r.startswith(TOOLCHAIN_CXX) for r, _ in cc_files),
                         windows), None, [("COPYING", copying)] + cc_licenses)
    write_wheel(args, EXTRAS_DIST, tags, build, [], metadata(EXTRAS_DIST, v, r_version, release, windows=windows), None,
                [("COPYING", copying)])
    write_wheel(args, TOOLCHAIN_DIST, tags, build, [], metadata(TOOLCHAIN_DIST, v, r_version, release, windows=windows), None,
                [("COPYING", copying)])

    # r-zig-recommended (W6): the recipe's licence texts, R's COPYING and
    # R's texts of the licences its expression names (R_HOME/share/licenses),
    # each package's own LICENCE file (Matrix's), and r-zig's and zig's
    r_texts = dict(files)
    rec_licenses = [("COPYING", copying)]
    for n in RECOMMENDED_LICENSE_TEXTS:
        t = r_texts.get(f"lib/R/share/licenses/{n}")
        if t is None:
            die(f"{prefix} has no R_HOME/share/licenses/{n} — run `pixi run build` first")
        rec_licenses.append((n, t))
    rec_licenses += [(f"recommended/{rel[len(rec_lib):]}", data) for rel, data in sorted(rec_files)
                     if re.fullmatch(r"[^/]+/LICEN[CS]E[^/]*", rel[len(rec_lib):])]
    rec_entries = [(base + rel, data, modes[rel]) for rel, data in sorted(rec_files)]
    write_wheel(args, RECOMMENDED_DIST, tags, build, rec_entries, metadata(RECOMMENDED_DIST, v, r_version, release, windows=windows),
                None, rec_licenses + zig_built)


def write_wheel(args: argparse.Namespace, dist: str, tags: list[str], build: str,
                entries: list[tuple[str, bytes, int]], meta: str,
                entry_points: str | None, licenses: list[tuple[str, bytes]]) -> None:
    """Write dist's wheel; `licenses` are its dist-info licences, (path
    under licenses/, content). No entries: a wheel of its .dist-info
    alone. A licence path given twice must have one content (the tree's
    records may hold a text the caller adds too)."""
    seen: dict[str, bytes] = {}
    for rel, data in licenses:
        if seen.setdefault(rel, data) != data:
            die(f"{dist}: two different licence texts for dist-info/licenses/{rel}")
    licenses = list(seen.items())
    name = dist.replace("-", "_")  # the wheel file's and the dist-info's name (PEP 427)
    plat = ".".join(tags)
    dist_info = f"{name}-{args.version}.dist-info"
    wheel_name = f"{name}-{args.version}{build}-py3-none-{plat}.whl"
    wheel_meta = "Wheel-Version: 1.0\nGenerator: r-zig-pixi scripts/make-wheel.py\nRoot-Is-Purelib: false\n"
    wheel_meta += "".join(f"Tag: py3-none-{t}\n" for t in tags)
    if args.build_tag:
        wheel_meta += f"Build: {args.build_tag}\n"
    entries = entries + [
        (f"{dist_info}/METADATA", meta.encode(), 0o644),
        (f"{dist_info}/WHEEL", wheel_meta.encode(), 0o644),
    ] + [(f"{dist_info}/licenses/{rel}", data, 0o644) for rel, data in licenses]
    if entry_points:
        entries.append((f"{dist_info}/entry_points.txt", entry_points.encode(), 0o644))

    # Reproducible when SOURCE_DATE_EPOCH is set (as build.zig honours it).
    epoch = int(os.environ.get("SOURCE_DATE_EPOCH", time.time()))
    date_time = time.gmtime(max(epoch, 315532800))[:6]  # zip can't go before 1980

    os.makedirs(args.out_dir, exist_ok=True)
    out = os.path.join(args.out_dir, wheel_name)
    record = io.StringIO()
    writer = csv.writer(record, lineterminator="\n")
    with zipfile.ZipFile(out + ".part", "w") as zf:
        for arcname, data, mode in entries:
            info = zipfile.ZipInfo(arcname, date_time)
            # 0755 for a file with an execute bit, else 0644, as
            # package-standalone.sh's tar --mode (b15-release F70): the
            # trees' modes are what the umask left (0664 and 0775 under
            # umask 0002), and on Windows os.stat gives 0666, or 0777 for
            # an .exe, .bat, .cmd or .com. The linux and macOS wheels made
            # under CI's umask 0022 kept their bytes; the Windows wheels'
            # modes changed in build 15, 0666 and 0777 to 0644 and 0755,
            # which pip ignores there (it only adds +x for an execute bit,
            # a no-op on Windows; I)
            info.external_attr = (stat.S_IFREG | (0o755 if mode & 0o111 else 0o644)) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            zf.writestr(info, data, compresslevel=9)
            writer.writerow([arcname, record_hash(data), len(data)])
        writer.writerow([f"{dist_info}/RECORD", "", ""])
        info = zipfile.ZipInfo(f"{dist_info}/RECORD", date_time)
        info.external_attr = (stat.S_IFREG | 0o644) << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        zf.writestr(info, record.getvalue())
    os.replace(out + ".part", out)

    size = os.path.getsize(out)
    raw = sum(len(d) for _, d, _ in entries)
    print(f"make-wheel: wrote {out}")
    print(f"make-wheel: {len(entries)} files, {raw / 2**20:.1f} MiB unpacked, {size / 2**20:.1f} MiB wheel")
    if size > 100 * 2**20:
        print("make-wheel: warning: over PyPI's default 100 MiB per-file limit")

if __name__ == "__main__":
    main()
