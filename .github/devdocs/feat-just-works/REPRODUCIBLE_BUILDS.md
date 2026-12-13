# What stands between r-zig and reproducible builds, by owner

Status on 2026-12-07: documented here, NOT reported to anyone (user
decision of 2026-12-07, P57: "no upstream reporting, but document it well
so we can get back to it in the future"). r-zig's own R gets R1 and R2 as
patches (P56, the main session's work in build 17). This file is the
material for a later report: what was seen, where it comes from in the
source, how to see it again, and what a change would look like. The
measurements and their evidence are in `PLAN.md`, F63 to F71.

The goal (P54): the same bytes for the same source at the same build path
now, and step by step the same bytes from any path and any host.

## Summary

| Id | Owner | What gets into a binary | Effect measured | State |
|---|---|---|---|---|
| R1 | R (tools) | The library's absolute path, in `R/<pkg>.rdb` | Every package differs between two library paths | Prototype works; a patch in r-zig's R is decided (P56) |
| R2 | R (tools) | The source's absolute path, in the help database and `help/paths.rds` | Every package differs between two source paths | The same |
| R3 | R (base, tools) | For a package that keeps source references: the time of the build and each R file's absolute path | 1 of 148 packages (vctrs) differs between two builds at one path | No prototype |
| R4 | R (tools) | The time of the build in `Built:`, unless `--built-timestamp` is given; `SOURCE_DATE_EPOCH` is not read | Every package | Worked around by the option (`compat/binary.R`) |
| R5 | R (tools) | A random directory name, when INSTALL is given a tarball | Every package with help pages, and Fortran objects | Worked around: install from an unpacked directory |
| R6 | R (utils) | Each file's time and owner in the archive that `--build` writes | Every binary | Worked around: `compat/binary.R` writes the archive |
| R7 | R (methods, tools) | The time of R's own build in `methods.rdb` and `tools.rdb` | R itself, not packages | The main session's (b15-release F59) |
| L1 | LLVM flang | A Fortran source's absolute path in the object | 1 of 12 Fortran packages (mvtnorm) | Fixed upstream in LLVM 24; backported by flang-pixi as a prototype (F71) |
| P1 | cli | The process id of the build | cli differs in every build | Nothing done |
| P2 | nloptr | The build path, through `__FILE__` in the bundled nlopt | Differs between two build paths | Nothing done |
| P3 | RcppParallel | The build path and the compiler's path, in the bundled TBB | Differs between two build paths and two R paths | Nothing done |
| P4 | data.table | The compiler's path and flags, in a text file | Differs between two R paths | Nothing done |
| T1 | Zig (clang's COFF output) | A random temporary name in every Windows object | Windows objects and static libraries | A flag cures it (F67); facts only, see "Zig" |
| T2 | rattler-build | The time of the build and an unordered list, in every conda package | No `.conda` has the same sha256 in two CI runs | Nothing done (F63, F66) |

Where it was measured: linux x86_64 (omega), the lane's tree at `6db481e`
(R 4.6.2, conda-forge zig 0.17.1, flang 23.1.5), 148 CRAN packages from
Posit's snapshot of 2026-12-05, built with `compat/binary.R`; macOS arm64
and Windows x64 with the published build 15 and 26 of the packages. R1 to
R3 were also seen with a stock R (conda-forge R 4.5.3, no r-zig):
`reproducible/stock.sh`, output in `reproducible/stock.out`.

## R

Line numbers are those of R 4.6.2's sources.

### R1. The library's path in the R code database

Seen: the same package installed into two libraries has a different
`R/<pkg>.rdb` and `.rdx`; everything else is the same (`stock.out`, R1).
The entry that differs is the namespace's saved information,
`.__NAMESPACE__.`, whose `path` is `<library>/<pkg>`.

Source: `tools:::makeLazyLoadDB` saves every variable of the namespace,
`.__NAMESPACE__.` among them (`src/library/tools/R/makeLazyLoad.R`). For a
staged install R already rewrites that path: `install.R:1883` passes
`set.install.dir = <final directory>` and `makeLazyLoad.R:263-269` puts it
in place of the temporary directory. The saved value is not read when a
package loads: `share/R/nspackloader.R` loads the database with
`filter = function(n) n != ".__NAMESPACE__."`, and `makeNamespace`
(`src/library/base/R/namespace.R:270`) sets the path from the library the
package is loaded from.

A change that worked (prototype, `reproducible/proto.R`, part 1): always
pass `set.install.dir`, and pass the package's name in place of a path.

### R2. The source's path in the help database

Seen: the same package installed from two source directories has a
different `help/paths.rds`, `help/<pkg>.rdb` and `.rdx` (`stock.out`, R2).
`paths.rds` holds each Rd file's absolute path; each Rd object's `Rdfile`
attribute holds it too, and the object's source-file record holds the
working directory.

Source: `tools:::.install_package_Rd_objects`
(`src/library/tools/R/admin.R:862`) starts with
`dir <- file_path_as_absolute(dir)`. `paths.rds` gets an attribute `first`,
the position where the file's own name starts, and `tools::Rd_db`
(`Rd.R:265`) uses only the part from there on. `srcfile()`
(`src/library/base/R/srcfile.R`) records `wd = getwd()`.

A change that worked (prototype, part 2): work in the package's source
directory with relative names (`./man/x.Rd`), and set the working
directory of the Rd objects' source-file records to `.`.

### What the two changes give, and what was checked

From two build paths, 0 of 148 binaries are the same bytes with the
unchanged R and 143 of 148 with the prototype (F70). The 148 binaries of
the prototype, unpacked into a new library and used by the unchanged R
(`reproducible/func.R`): all load, the namespace path and `system.file()`
name the new library, `tools::Rd_db()` has the same names as for an
unchanged build, and the text of the first and last help page is the same.

Not checked: the changes as patches in a built R (the prototype replaces
two functions when R starts); `R CMD check` on a package installed that
way; a package that reads `Rdfile` or the saved path itself; macOS and
Windows.

### R3. A package that keeps its source references

Seen: with `KeepSource: true` in DESCRIPTION (vctrs 0.7.3, the only one of
148) or `R CMD INSTALL --with-keep.source`, two builds at the same paths
differ in `R/<pkg>.rdb` (`stock.out`, R3). Two records: the time of the
build, and each R file's absolute source path.

Source: INSTALL writes the package's R files into one code file with a
line `#line 1 "<absolute path of the R file>"` before each
(`admin.R:351`); `sys.source` reads it with
`srcfilecopy(file, lines, file.mtime(file), isFile = TRUE)`
(`src/library/base/R/source.R:275`), so the time is that of a file written
during the build. The staged-install rewrite of R1 covers the code file's
own name, not the names of the `#line` records.

Tried without effect: `srcfilecopy()`'s default time taken from
`SOURCE_DATE_EPOCH` (prototype, part 3); the time is given explicitly.

### R4 to R7, worked around or owned elsewhere

- R4: `Built:` in `DESCRIPTION` and `Meta/package.rds` takes
  `Sys.time()` (`admin.R:66`) unless `--built-timestamp=` is given. R
  4.6.2 does not read `SOURCE_DATE_EPOCH` (no occurrence in its R
  sources).
- R5: given a tarball, INSTALL unpacks it to
  `TMPDIR/Rtmp<random>/R.INSTALL<random>/<pkg>`, and R2's records and
  flang's (L1) then hold that name. Installing from an unpacked directory
  avoids it (F64).
- R6: `R CMD INSTALL --build` writes the archive with R's own tar (each
  file's time and owner) or, with `R_INSTALL_TAR`, through the system's
  gzip, and macOS's gzip writes the time of day (F69). On Windows the zip
  holds each file's time of installation.
- R7: `methods.rdb` and `tools.rdb` of R itself hold the time of R's
  build (`methods/R/trace.R:475`, `dateCreated = Sys.time()`); see
  `.github/devdocs/b15-release/PLAN.md`, F59. Guix patches these (F66).

## LLVM flang

### L1. The source's absolute path in a Fortran object

Seen: `flang -c mvt.f` in two directories gives two different objects; the
object holds the absolute path though the command names the file
relatively. flang 23.1.5 has no option to map it (F64, F68). The string is
the file name the Fortran runtime prints for an error; it is only there
when the code has a statement that needs it: 1 of 12 Fortran packages in
the sample.

State: fixed upstream (llvm-project `2b36039c6d49`, pull 212669, in LLVM
24: the name is kept as given). flang-pixi backported it to 23.1.5 as a
prototype; with it mvtnorm's binary is the same from two build paths
(F71). Nothing to report. Not covered by the fix: a build system that
names the source absolutely, and `-g` (R's default Fortran flags have
none).

## Packages

### P1. cli: the process id of the build

Seen: `R/cli.rdb` differs in every build, on linux, macOS and Windows.
Two environments of the namespace hold `pid`, the number of the process
that built the package (2296574 and 2364704 in two builds).

Source (cli 3.6.6): `R/onload.R:13`, `clienv$pid <- Sys.getpid()`, and
`R/app.R:3`, `cliappenv$pid <- Sys.getpid()`, both at the top level of
the package's code, so the value of the build is saved in the lazy-load
database. Not read: whether cli sets them again when it loads.

No setting from outside changes a process's id.

### P2. nloptr: `__FILE__` of the bundled nlopt

Seen: `libs/nloptr.so` differs between two build paths; it holds
`DIRECT assertion failure at <package source>/src/nlopt-src/src/algs/direct/DIRsubrout.c:%d`.

Source (nloptr 2.2.1): `tools/cmake_call.sh` builds the bundled nlopt with
cmake, which compiles each file by its absolute path, so `__FILE__` is
absolute. With `-ffile-prefix-map=<build path>=.` in the C flags the
library is the same from two paths (F70 (4)).

### P3. RcppParallel: the bundled TBB

Seen: `lib/libtbb.so.2`, `libtbbmalloc.so.2` and
`libtbbmalloc_proxy.so.2` differ between two build paths, and between two
places of R itself.

Source (RcppParallel 6.2.1): `src/tbb/CMakeLists.txt:128-129` sets
`CMAKE_BUILD_TYPE` to `RelWithDebInfo` when none is given, so the
libraries hold debug information with the build path and the paths of the
compiler's headers; and cmake writes a run path that names the build
directory into `libtbbmalloc_proxy.so.2`
(`<package source>/src/tbb/build-tbb/...`). The prefix map cures
the first two libraries, not the run path.

### P4. data.table: the compiler and flags in a file

Seen: the installed file `cc` differs when R is at another path
(`CC=<R home>/bin/toolchain/zig-cc -std=gnu23`), and when a flag names the
build path.

Source (data.table 1.18.6.1): `configure` lines 4 to 8 write
`R CMD config CC` and `CFLAGS` into `inst/cc`. This is why a path map
given as a compiler flag is not a clean cure: the package records it.

### vctrs

`KeepSource: true` in its DESCRIPTION; what follows is R3.

## Tools

### Zig: a temporary name in Windows objects (T1)

Facts only. Zig's project does not accept contributions written with an
LLM (P49, `ZIG_STD_HTTP_FAULTS.md`): if this is reported one day, a person
writes it in their own words and checks the reproduction by hand.

Seen with zig 0.17.1 (F65, F67): `zig cc -target x86_64-windows-gnu -g0 -c a.c`
writes an object whose `.debug$S` section names zig's temporary output
file, `<cache>/tmp/<16 hex digits>-a.obj`; the name is new for each
compile that is not a cache hit, so two objects of one source differ, and
with them a static library. A linked DLL does not keep the section. With
`-Xclang -object-file-name=NAME` the object is the same from any
directory. libs-zig-pixi passes it for every Windows compile; r-zig's
driver does not.

### rattler-build (T2)

Seen with 0.80.1 (F63, F66): it sets `SOURCE_DATE_EPOCH` to the start of
the build whatever the caller exports, and writes it into `index.json` and
every file's time; `index.json`'s `depends` and the rendered recipe's run
exports come out in another order from one run to the next; and
`rattler-build rebuild` works only where the original build path can be
made. So no `.conda` of r-zig has the same sha256 in two CI runs, while
about 95% of the files inside are the same bytes.

flang-pixi sees the same with 0.81, and local paths in `info/about.json`
and the rendered recipe, and one more map written in hash order; it
normalises its packages after the build with a script of its own, and two
builds of its chain in two directories then give identical `.conda` files
(F72).

Between two hosts one more record differs: the rendered recipe holds the
resolved build dependencies, and conda-forge moves between two solves.
flang-pixi pins the solve with `--exclude-newer <time of the release>`,
and its `llvm-zig` is then byte-identical between a local host and CI on
three platforms (F77).

### macOS gzip

Not a fault: it writes the time of day into the header when it compresses
a pipe, and GNU gzip does not. `compat/binary.R` compresses with R itself.

## If a report is wanted later

- R1 and R2: `reproducible/stock.sh` shows both with any R and one
  pure-R package in a minute; `reproducible/proto.R` is the change as it
  was tested, and the patches of r-zig's own R (P56) will be the tested
  form. R's bug tracker and the R-devel list are the places.
- R3, P1 to P4: the "Seen" and "Source" lines above, with the package
  versions, are the material; each can be seen again with
  `compat/binary.R --check` (P1, R3) or with two runs of it at two
  `--work` paths (P2, P3).
- T1: for Zig, a person's own words.
- Anything posted is the user's decision, one upstream at a time.

## Not checked

- R1 to R3 on R-devel.
- Whether a newer cli, nloptr, RcppParallel or data.table differs from the
  versions named here.
- Packages beyond the 148 of the sample: other causes are to be expected.
