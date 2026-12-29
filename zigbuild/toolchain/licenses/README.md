# Licence texts of packages that ship none of their software's

Every directory of copied conda files carries its packages' licence
texts: each toolchain group directory in `LICENSES/<package>/`
(zigbuild/toolchain/build.zig), and the R tree in
`share/licenses/<package>/` (Windows: `Library/share/licenses/`; the same
build file's `-Dbase`, feat-standalone-toolchain B33 a, PHASE8). They come
from the package's `info/licenses/`. A few packages ship none of the
software's own. This directory holds the texts of five.
libstdcxx-devel_linux-64 and libstdcxx-devel_linux-aarch64 are in use:
the linux compilers group copies their C++ headers into
`R_HOME/bin/toolchain/libstdcxx` (feat-linux-libstdcxx).
libgcc and libstdcxx are for a linux R tree that vendors libgcc_s.so.1
and libstdc++.so.6. libR links both only in a build without zig-libs
(build.zig's linkCxxRuntime), and the vendor step then copies them into
the tree. Every environment in pixi.toml that builds R has zig-libs, so
its libR needs neither (scripts/verify-tree.sh checks it).
libfreetype6 is unused: no environment in pixi.lock has the package,
and R's cairo device links the static zig-freetype.
For a package whose `info/licenses/` is missing, empty or holds only
`recipe-scripts-license.txt` (conda-forge's BSD-3-Clause licence for a
feedstock's recipe scripts, which every m2 package carries: build 14 on;
chore-review-consistency B1), the build installs the files of this
directory's `<package>/` instead, after checking that its `VERSION`
equals the record's `<version> <build>` (a package whose release is in
the build) or `<version>` (the build differs per platform, the source
does not); SOURCES then says `licenses: from <the source archive>`
(PHASE7 open point E a, PHASE8 open point H a).

Until build 14 this directory also held the texts of the 20 m2 packages
(MSYS2's bash, make, coreutils and the rest, with the Cygwin runtime and
the libraries they import) whose files the Windows build-tools group
copied into `R_HOME/bin/toolchain/usr/bin`, and `take-m2.py`, which took
them from MSYS2's source archives. Build 15 builds every Windows build
tool from source with zig (busybox-w32, GNU make, Info-ZIP zip, pkgconf;
each directory's `LICENSES/` has its texts from its release tarball), so
no m2 file ships and both are gone (b15 decision ND-D1 a, item ND-14).
Since build 20 the shell and most tools in `usr/bin` are rzig's own
applets (sh, bash, sed, awk, grep, find, coreutils; MIT,
`LICENSES/r-zig/`). busybox-w32 stays for tar, gzip, gunzip, zcat,
uncompress, xz, unzip and patch.
The m2 packages' texts are in the repository's history (build 14).

Each `<package>/` holds:

- the licence files, at their path in the upstream source;
- `VERSION`: `<version> <build>` or `<version>` of the conda package the
  texts are for;
- `ORIGIN`: the package and conda-meta's licence, the source archive
  (`source:`, the recipe's URL and sha256; `mirror:`, conda-forge's copy),
  a `file:` line per text (its path here, its sha256, and where it is in
  the archive), and a `note:` where the texts name another licence than
  conda-meta's `license:` (SOURCES keeps conda-meta's), or where the
  package's own files hold one of them.

No build fetches these. They are taken by hand once per pin: a re-lock
that moves such a package's version stops the build until its directory
is taken again ("... does not hold its texts").

## How to take them

The gcc packages and libfreetype6: the source archive is the first `url:`
of the package's `info/recipe/meta.yaml` `source:` (gcc-<ver>.tar.gz;
freetype-<ver>.tar.gz), checked against the `sha256:` beside it; the files
come from its top directory.

| package | archive | files |
|---|---|---|
| libgcc, libstdcxx | gcc-16.2.0.tar.gz | COPYING3, COPYING.RUNTIME |
| libstdcxx-devel_linux-64, libstdcxx-devel_linux-aarch64 | gcc-15.3.0.tar.gz | COPYING3, COPYING.RUNTIME |
| libfreetype6 | freetype-2.14.3.tar.gz | LICENSE.TXT, docs/FTL.TXT, docs/GPLv2.TXT |

Taken on 2026-11-07 (pixi.lock fbb64b7b...), from ftp.gnu.org and
download.savannah.gnu.org; the libstdcxx-devel ones on 2026-11-18
(feat-linux-libstdcxx), from ftp.gnu.org, the tarball checked against
the recipe's sha256 (the same texts as gcc 16.2.0's).

