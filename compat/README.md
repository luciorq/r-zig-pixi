# The compatibility table

How much of CRAN installs from source with r-zig, per platform. The
stress suite (`stress/`) answers that for a hand-picked set of hard
packages; this directory answers it for every CRAN package that needs
compilation, ranked by downloads, with the same runner.

Design and decisions: `.github/devdocs/feat-just-works/PLAN.md`.

## The files

| File | What it does |
|---|---|
| `make-list.R` | Ranks CRAN's compiled packages by downloads, adds the most-downloaded compiled Bioconductor packages, writes them as lists in `stress/packages.tsv`'s format |
| `lists/<date>/` | One dated set of lists: `rank.tsv` (every package, its rank, version and downloads), `core.tsv`, `rest-NN.tsv`, `INPUTS` (what was read, with checksums); with `--core-shards=N` also `core-NN.tsv`, the first list in N parts for a hosted runner |
| `run.R` | Runs the lists through `stress/stress.R`, several at once |
| `aggregate.R` | One table from many run directories: package by leg, pass rates, failures by class |
| `needed.sh`, `libs.R` | Which system libraries the installed packages link to (linux), ranked by packages and downloads: `libraries.tsv` |
| `cran-checks.R` | What CRAN's own check machines say about the packages that failed: `cran-checks.tsv` |
| `causes.R` | What each cause of failure costs, from the causes read by hand (`causes.tsv`): `roots.tsv`, `causes.md` |
| `binary.R` | Binary packages from source tarballs, built so that a second build at the same path gives the same bytes; `--check` builds twice and compares |
| `channel.py` | The binaries of `binary.R` as a conda channel directory: one `.conda` per package, with its notices, the conda index and R's `PACKAGES`; the same input gives the same bytes |
| `notices.py` | The notices: what is inside a binary, under which licences, with their texts and the addresses of the sources; whether the whole may be passed on |
| `licences.py`, `licences.tsv`, `licences/` | For `notices.py`: what licences say and which go into one binary; what was read by hand; the texts that R does not have |
| `sources.py` | Our own copies of the sources of everything in a channel, for others to download: the tarballs, the libraries' sources with their recipes and patches, r-zig's scripts; as files and as a few tar files |
| `publish.py` | From a channel directory to a public channel: checks it, says what an upload would add, writes the site with R's index, checks the result. It never uploads |
| `test_binary.R` | Tests of `binary.R` with small made-up packages, for linux and macOS, with an R that is in no home directory: `Rscript --vanilla compat/test_binary.R` |
| `test_notices.py`, `test_sources.py`, `test_publish.py` | Tests of these and of `channel.py` with small made-up packages, without network: `python3 compat/test_notices.py`. `test_publish.py --mutate` takes out each refusal of `publish.py` and says whether a test fails |
| `conda-install-test.sh`, `conda-install-test.R` | Does an R install R packages from that directory by itself, and refuse the files it must refuse (R patch 0030) |
| `results/<date>/` | A published table: `summary.md`, `table.tsv`, `failures.tsv`, `table.json`, `libraries.tsv`, `cran-checks.tsv`, `causes.tsv`, `roots.tsv`, `causes.md` |

The R scripts are base R, as `stress.R` is.

## The lists

```sh
Rscript compat/make-list.R                 # writes compat/lists/<today>/
Rscript compat/make-list.R --from=compat/lists/2026-12-04 --out=/tmp/again
```

- **What is ranked.** CRAN packages with `NeedsCompilation: yes` (CRAN's
  `web/packages/packages.rds`), by their downloads over cranlogs'
  `last-month`. cranlogs' "top" list stops at 100 packages, so the script
  asks for the totals of every compiled package, 400 names a request.
- **Bioconductor.** The 50 software packages with `NeedsCompilation: yes`
  that have the highest `Download_score`, from the release in
  Bioconductor's `config.yaml`. `stress.R` installs them from the
  Bioconductor version the R under test names (3.23 for R 4.6.2, while
  the list of 2026-12-04 was ranked from 3.24): the names are the
  list's, the versions that R's. `stress.R` reads CRAN and Bioconductor's
  software, annotation and experiment repositories, so an annotation or
  data package such as GO.db resolves. For the tables of 2026-12-04 and
  2026-12-06 it read CRAN and BioCsoft only: GO.db was not found, and
  GOSemSim was skipped.
- **`core.tsv`** has CRAN ranks 1 to 500 and the Bioconductor packages.
  **`rest-NN.tsv`** deal the other ranks round-robin into 16 lists, so
  every list has the same mix of ranks.
- **Rows.** A package with a row in `stress/packages.tsv` keeps that
  row's sysdeps, env, timeout, expect and smoke. Every other row has no
  sysdeps, `expect` `?` and the smoke `TRUE`: the package loads, unloads
  and R exits cleanly. One exception: a CRAN package whose
  `SystemRequirements` name cargo or rustc gets the sysdeps
  `rust@linux rust@macos` (97 packages in the lists of 2026-12-06), so
  the linux and macOS legs have a Rust; the Windows stress env has none.
  The group is the rank tier: `t0500`, `t1000`,
  `t2000`, `t9999`, or `bioc`.
  The row is the one of the day the list was written: after
  `stress/packages.tsv` changes, write the lists again (`--from`), or a
  package runs with settings that no longer fit (PLAN.md F83 (7): arrow
  and V8 on 2026-12-19 with the lists of 2026-12-06).
- **Reproducible.** The script keeps what it read in `lists/<date>/raw/`
  (not in git: 13 MB) and their checksums in `INPUTS`; `--from` writes
  the same lists from kept inputs. A fresh checkout has no `raw/`, so
  `--from` stops there until the directory is copied in. `rank.tsv` records each package's
  version on the day.

On 2026-12-04: 5,715 compiled CRAN packages; the first 500 carry 94.6%
of all downloads of compiled packages, the first 1,000 96.9%.

## A run

The R under test runs `run.R`, in the environment `stress.R` needs
(`stress/README.md`, "Run it locally"). For the tree, after `pixi run
build`, `pixi run toolchain` and `pixi run -e stress compile-tree`:

```sh
pixi run -e stress bash -c 'build/compile-tree/R-$R_VERSION-zig/bin/Rscript \
  compat/run.R --lists=compat/lists/2026-12-04 --out=/big/disk/compat-run --parallel=16 --jobs=4'
```

On Windows the compile tree's Rscript is
`build/compile-tree/R-$R_VERSION-zig/Library/lib/R/bin/x64/Rscript.exe`;
on win-arm64 it is in `Library/lib/R/bin/`, with no `x64`.

- `core` runs first, alone. Every `rest` list then starts from a copy of
  core's library with `stress.R --resume`, so what core installed is not
  built again: those rows say `resumed`, and `aggregate.R` takes core's
  result for them.
- `--no-seed`: every list builds its own dependencies, and core runs
  beside the others. Shorter on a machine with many cores (`stress.R`
  installs one package at a time, so core alone took 157 minutes for
  808 installs on 2026-12-04), at the price of building common
  dependencies once per list.
- `--only=core` runs the first tier alone; a later call with the same
  `--out` does the rest. A list with a finished report is left alone, an
  unfinished one continues.
- Each list's directory is a normal stress run directory (`report.md`,
  `report.json`, `logs/`); `stress.out` beside them is `stress.R`'s own
  output, and `run.log` the runner's.
- Every list has its own cache home (`XDG_CACHE_HOME=<list>/cache`):
  `stress.R` removes at its end what its run added to rzig's per-user
  cache, which with one cache for all lists is what the others added.
- Size: the full set is about 7,100 installs. Allow 2 GB per list for
  the library and as much again for zig's cache.
- `run.R` reads `core.tsv` and `rest-NN.tsv` only. A `core-NN.tsv` shard
  is one stress run, locally with `stress.R --tsv=<file>`
  (`stress/README.md`, "Run it locally") or as a leg of
  `.github/workflows/stress.yaml` (its `tsv` or `legs` input).
  `aggregate.R` reads its run directory like any other.

System libraries: a row without sysdeps compiles against whatever the
libraries env holds (the `stress` env for the tree). A package that
needs a library the env lacks fails with class `sysdep`; that list of
failures is one half of the demand list for the `zig-*` libraries, not
a defect of the run. The other half is what the installed packages link
to:

```sh
sh compat/needed.sh /big/disk/compat-run > needed.tsv        # on the run's machine (readelf)
Rscript compat/libs.R --needed=needed.tsv --rank=compat/lists/2026-12-04/rank.tsv \
  --out=compat/results/2026-12-04/libraries.tsv
```

## The table

```sh
Rscript compat/aggregate.R --out=compat/results/2026-12-04 \
  --rank=compat/lists/2026-12-04/rank.tsv /big/disk/compat-run
Rscript compat/aggregate.R --out=/tmp/cmp upstream=/runs/upstream-zig conda=/runs/conda-zig
```

- A leg is an OS, an architecture and a distribution (`linux-x86_64-tree`),
  plus the label of `label=DIR` when two legs share those.
- One result per package and leg: a target row wins over a dependency
  row, an installed row over a resumed one, and of two real results that
  disagree the worse one counts (they are listed under "One leg, two
  results").
- `summary.md` gives the pass rate of every package installed, of each
  rank tier, and the share of CRAN's compiled-package downloads that
  installs; then the packages whose result differs between legs, and
  the failures by class. Read `failures.tsv` row by row before quoting
  a rate: a class is the runner's guess from the log's first error.
- The error lines name `<run>`, `<R_HOME>`, `<env>`, `<prefix>` and
  `<zig>` where the log had the run directory, R's home, the libraries
  env, R's prefix and zig's directory, so a published table does not
  carry a machine's paths.

Checked against a comparison done by hand: over the four Windows reports
of build 14 (runs 46202784678 and 46202782519, x64 and ARM), the script
finds 172 packages per leg and one package whose result differs, arrow,
as the hand comparison of 2026-11-29 did.

## The causes

A class in `failures.tsv` is the runner's guess from one line of the
log. The cause is read from the log by a person and written down, one
row per package that failed itself, in `results/<date>/causes.tsv`
(package, leg, cause, detail; its header names the causes). Two scripts
help the reading and count the result:

```sh
Rscript compat/cran-checks.R --failures=compat/results/2026-12-04/failures.tsv \
  --checks=/dir/with/check_results.rds --out=compat/results/2026-12-04/cran-checks.tsv
Rscript compat/causes.R --dir=compat/results/2026-12-04
```

- `cran-checks.R` joins the failures with CRAN's check results
  (`check_results.rds` and `check_details.rds` from
  <https://cran.r-project.org/web/checks/>) on four linux flavors.
  CRAN's `r-devel-linux-x86_64-debian-clang` uses the clang and flang
  r-zig uses, with the system's libraries installed: a package that
  fails here and installs there fails for a reason of r-zig's own. CRAN
  checks a package against the versions of the day of the check, so a
  package broken by yesterday's update of another can still say OK.
- `causes.R` follows every skipped package down to the packages that
  failed below it, and gives per cause the roots, the packages blocked,
  and the packages that cause alone blocks: what repairing it gains. It
  fails when a root has no row in `causes.tsv`, so a new run cannot be
  counted before its new failures are read.

## Binary packages

`binary.R` builds a binary of every source tarball in a directory and
writes the binaries with their sha256 (`binaries.tsv`). A package starts
as soon as all it needs is installed and one of the `--jobs` workers is
free, the longest remaining chain of code first, so one large package
does not hold the others up. A package that fails leaves out those that
need it, and no other.

```sh
pixi run -e stress bash -c 'build/compile-tree/R-$R_VERSION-zig/bin/Rscript \
  compat/binary.R --src=<tarballs> --out=<dir> --check --allow-home'
```

(`--allow-home` because a checkout is usually in a home directory: for a
test. Binaries for others are built elsewhere; see "No private paths".)

| Written to `--out` | What |
|---|---|
| the binaries, `binaries.tsv` | one row a package: version, build time, state, file, size, sha256 |
| `sources.tsv` | one row a tarball: its address and sha256. The address is the one in `--sources=<table>` (or a `sources.tsv` in or beside `--src`), else CRAN's for a package that says `Repository: CRAN` |
| `environment.tsv` | the conda packages of the environment whose code can be in a binary (r-zig's, `zig-*`, flang, Rust), with their files' sha256 |
| `zig-libs-manifest.tsv` | R's own list of the `zig-*` packages and their libraries (from build 21 on) |
| `logs/` | the build logs; their link lines name the libraries |
| `build-info.txt` | R, its paths, the commit of these scripts (`none` when `compat/` has changes that are in no commit; `--commit=` for a copy that is no checkout), the compilers, the settings; the files of the packages that hold the path of R, of its environment or of the build all the same |

`notices.py` reads them (below, "Notices").

The promise is "same build path, same bytes": a second build of the same
sources with the same R, at the same build path (`--work`, by default
`/tmp/rz-bin`, on Windows `C:/rz-bin`), gives files with the same sha256.
`--check` tests it: everything is built twice and compared, the names of
the files that differ inside a binary are written to `check.tsv`, and the
exit status is 1 when one differs. When none differs, the status is 2
when a package fails in the first build, and 1 when one fails in the
second build only. The script empties the build path at the start and
removes it at the end; `--keep-work` leaves it in place.

What the script sets, and why (each measured, PLAN.md F64, F69):

| Setting | Without it |
|---|---|
| `R CMD INSTALL --built-timestamp=`, the package's own `Packaged:` time | `DESCRIPTION` and `Meta/package.rds` hold the time of the build |
| The source unpacked first, installed from that directory | INSTALL unpacks a tarball under a random name, which the help files and Fortran objects hold |
| The archive made again from the installed files: GNU tar in name order, one time, owner 0, compressed by R; on Windows zip in name order with one time | The archive holds each file's time of installation and its owner; macOS's gzip adds the time of day |
| One build path, the library below it, an own `TMPDIR`, no user profile, environment file or Makevars, `TZ=UTC` | The R code database holds the library's path, the help database the source's path |

It needs GNU tar on the `PATH` on linux and macOS (the `tar` package of
the stress environment), and r-zig's `zip` on Windows. A cmake older than
3.22 on the `PATH` stops it: such a one ignores two of the settings below
without a word. `r-zig` alone asks for any cmake, and pixi then takes 3.5.0
on linux-64 (2027-01-01): put `cmake = ">=3.22"` into the environment.

`--src` has to hold one version of each package. Two stop the run: both would
be unpacked into one directory, and the binary would be a mix of them.

`download.file()` fails while a package is built, in every R that reads the
user's profile, as `Rscript` does in a configure script. The binary of openssl
would otherwise hold the list of certificates that curl.se has on that day,
which is not in its tarball. Without it openssl uses the list of the system.
This does not stop `R --vanilla` (the `configure.win` of jpeg and Cairo call
it), curl or wget. A file that was fetched so and is installed is refused by
`notices.py`; one that was compiled in is not seen.

rzig's own fetch of `zig-*` libraries (from build 21 on) is off as well: R
skips it when there is a user Makevars, and the script sets an empty one. So
every `zig-*` library that a package needs has to be in the environment
(units: `zig-udunits2`), or the package fails here although `R CMD INSTALL`
builds it.

Measured on 2026-12-07 (PLAN.md F69): on linux 146 of 148 binaries are
the same bytes in a second build, on macOS and on Windows 24 of 26. The
two that are not, on all three: `cli`, which keeps the number of the
process that built it, and `vctrs`, which keeps its source references
(`KeepSource: true`) and with them the time of the build.

Not promised: the same bytes from another build path, or from an R
installed at another path. PLAN.md F70 has what was measured towards
that, and what would have to change in R, in the Fortran compiler and in
the compiler driver.

### No private paths

A binary can hold the build path, the path of R and that of its
environment, and everyone who installs it can read them. So `binary.R`
stops when one of these lies in a home directory, also by a symbolic link,
or has the user's name in it. Build for others with an environment such as `/tmp/rz-env` and the
default build path. `--allow-home` is for a test. rzig's cache of libraries
counts like an environment when it holds some, and by default it is in the home
directory: a header from there can leave its path in a binary. Set
`XDG_CACHE_HOME` to an empty directory elsewhere, such as `/tmp/rz-cache`.

Its settings keep the path of R and of the environment out:

| Setting | Without it |
|---|---|
| `R_ZIG_ENV_RPATH=0` | 180 of the 184 compiled files of 222 packages have a run path into the environment (linux-aarch64, 2026-12-31) |
| `NC_CONFIG`, a `nc-config` without `-L` (linux, macOS) | The configure scripts of ncdf4 and gdalcubes make a run path of it |
| `CMAKE_TOOLCHAIN_FILE`, r-zig's and `CMAKE_BUILD_WITH_INSTALL_RPATH` (linux, macOS; cmake 3.22 or newer) | A library of RcppParallel's TBB has a run path into its build directory |
| `CMAKE_BUILD_TYPE=Release` | RcppParallel's TBB has debug information, which names zig's directory |
| The compiler by its bare name, for data.table (linux, macOS) | `data.table/cc` names the compiler's directory |
| `AUTOBREW` for openssl (linux, macOS) | Its configure script links `libssl.so.3` by that name when the environment has it, as one with python does, and the binary needs a library that r-zig does not have |
| `-s` for the program of askpass (Windows) | zig writes its debug information beside it, `askpass/win-askpass.pdb`, which names the directories of the build |

A run path into `/tmp` is more than untidy: on a shared machine another
user can put a library there. So a file with one is named at the end, the
exit status is 2, and `publish.py check` refuses it.

The build path itself stays in two packages of the 222: in vctrs, which
keeps its source references (`KeepSource: true`, which no option of R
overrules), and in gifski, whose Rust code names its files in messages. On
macOS also in ps (the name of an object file), and as a run path in what is
linked with the flags that RcppParallel gives (qs2, rstan): they name its
directory in the build's library, and nothing turns that off. These two can
therefore not be published for macOS yet.

`build-info.txt` has the result of a search for these paths in the installed
files, in three lines. It does not see into compressed files, such as R code
(vctrs). Read it before a publication: the line on R and its environment and
the one on run paths have to end in `none`.

A package built so still finds what it needs in another R of the same
build: 28 packages with OpenMP, Fortran, C++ and static libraries were
built with the published build 20, the environment was moved away, and
all load in another one, where data.table, quantreg, httpuv, curl,
processx, RcppParallel, ncdf4, gdalcubes, s2 and others were used
(linux-64, 2027-01-01). macOS and Windows were not run with these settings;
what is said of them here is from binaries that were built before.

## The channel directory

`channel.py` turns an output directory of `binary.R` into the files a
channel serves. One file per package serves conda clients and R (PLAN.md
F22): a `.conda` with the package under `lib/R/library/`, on Windows
under `Library/lib/R/library/`, where r-zig's own conda packages keep R's
library.

```sh
python3 compat/channel.py --bin=<binary.R's out> --out=<dir> --subdir=linux-64 --abi=1 \
  --cache=<a directory for downloads> --sources-url=<where our copies of the sources will be> \
  [--only=<file of package names>] [--base-url=<the channel's URL>]
```

`--cache` is for the notices (next section). Without notices it writes
nothing, unless `--private-test` says that the channel is for your own
machines: then `channel-info-<subdir>.txt` says that there are none.

| Written | For |
|---|---|
| `<subdir>/rz-cran-<pkg>-<version>-r46a1_0.conda` | both |
| `<subdir>/repodata.json`, `noarch/repodata.json` | conda clients (pixi) |
| `<subdir>/PACKAGES`, `PACKAGES.gz` | R, with `contriburl` the channel's URL and the subdir: each `File:` names the `.conda` beside it |
| `r/<subdir>/r46a1/src/contrib/PACKAGES`, `PACKAGES.gz` | R, with `options(repos = "<channel>/r/<subdir>/r46a1")`: the same index where a repository has it; each `File:` is the path back to the file (`../../../../../<subdir>/<file>`), or with `--base-url` its full URL |
| `channel-<subdir>.tsv`, `channel-info-<subdir>.txt` | each file's sha256 and the binary it came from; the zstd version, the build line, where the copies of the sources are |
| `sources-<subdir>.tsv` | the address and sha256 of every source of what is in the files: what has to stay available as long as they are |
| `refused-<subdir>.tsv` | with `--leave-out-refused`: the packages that cannot be passed on, and why |

- **Names.** `rz-cran-<pkg>` in lower case; `rz-bioc-<pkg>` for the names
  in `--bioc=<file>`. The version is the package's with `-` written as
  `.`; the build string is the R series, the build line (`--abi`) and
  `--build-number`: `r46a1_0`.
- **Several builds.** `--bin=<dir>=<N>` can be given more than once: one
  channel from several output directories of `binary.R`, each with a build
  number of its own. No package may be in two of them.
- **The build line** (`--abi=<number>`) says which line of r-zig's R the
  binaries were built by. R checks it before it installs a file (below).
  It is `tools:::.rzig_conda_line()` of the R that ran `binary.R`, the
  number after the `a`. Without `--abi` the build string is `r46_0`,
  which no R with the check installs.
  The line is also in the path of R's index, so that an R of another line
  finds no packages there, and not files that it must refuse. Without
  `--abi`, and beside the new place with `--private-test`, the index is in
  `r/<subdir>/src/contrib/`, where it was before.
- **Dependencies** are the package's `Depends` and `Imports` with their
  version bounds, without base R's packages and without `LinkingTo`,
  which a binary does not need to run. `--r-dep=<spec>` adds one
  dependency to every package (the R it was built by); none by default,
  and then a conda client installs the binaries with no R, or beside any
  R. For a channel, name the series and the first build of the build
  line:
  `--r-dep='r-zig-base >=4.6.2,<4.7.0a0[build_number=">=16"]'` for line 1.
  pixi enforces both bounds; micromamba keeps the series and ignores the
  build number (PLAN.md F110).
- **Left out:** a row of `binaries.tsv` whose state is not `ok`, and R's
  15 recommended packages (Matrix, MASS, ...). r-zig's own conda package
  `r-zig-recommended` owns those; a dependency on one names
  `r-zig-recommended`, without a version bound.
- **`--only`** packs the named packages. It stops when a named package
  is not among the built ones, or when one of them depends on a package
  that is left out. Without `--only` a dependency that is not in the channel
  stops it too, but for `--private-test`.
- **`<out>/<subdir>`** must hold no `.conda` file at the start; the run
  stops otherwise.
- **The same input gives the same bytes.** Nothing is unpacked to disk,
  so no owner, time or file order of the machine gets in; every time is
  the package's own (the `Built:` field); zstd runs with four worker
  threads at level 19 (`--level`), the mode of zig-toolchain-core's
  `canonicalize-conda` (wave18 W18-U6). The thread count is fixed in the
  code. `--jobs` (default 4) is the number of packages packed at once
  and does not change the bytes. Measured with no worker thread, before
  that change (PLAN.md F79): 148 packages twice, on two machines and
  with zstd 1.5.7 and 1.6.0, every `.conda` and index the same. Not
  measured again with four workers.
  Another zstd version can still give other bytes: `channel-info-<subdir>.txt`
  names the one used.
- **Every index row has the file's `SHA256`**, which R checks (below).

### Notices

Every `.conda` says what is inside it. The same files are in the package,
`<Package>/rzig-notices/`, so that R's library has them, and in the
`.conda`'s `info/licenses/`:

- `INSIDE.tsv`: one row for each thing inside (the package, each static
  library and the parts of others in both, the R packages whose headers
  were compiled in, the runtime of the compilers with r-zig's own link
  objects, the C library's start files) with its version, its licence, the
  file it was taken from and the address of its source, each with its
  sha256. Its head says under which licence the whole can be passed on, and
  why.
- `LICENSES/`: the texts.

```r
read.delim(system.file("rzig-notices", "INSIDE.tsv", package = "curl"), comment.char = "#")
```

`notices.py` makes them from what `binary.R` leaves: the libraries are on
the link lines of the logs, and the addresses in `sources.tsv` and
`environment.tsv`. Which `zig-*` package has which library is in
`zig-libs-manifest.tsv`; for an R before build 21 give the repository's,
`--manifest=zigbuild/libs/manifest-<subdir>.tsv`. What rzig adds to a link
without a word in the log is found by its content. Libraries and sources
are downloaded into `--cache` (`src/` and `<subdir>/`), and each is checked
by its sha256. `<cache>/src` is no directory for `binary.R`'s `--src`: it keeps
the old versions. 222 packages take about four minutes, and 0.9 GB in the
cache. The head of `notices.py` has
the rest.

The log has to account for everything: each compiled file of a package by
the command that linked it, each library on that command as one of a
`zig-*` package, of another package of the build, of the system, or as made
by the package itself. The one exception is a copy of a program of r-zig's
build tools, known by its sha256: the Windows binary of `zip` has Info-ZIP's
`zip.exe`, where the package would download one.

**What is installed as it is** has to be accounted for too. Each file is, by
its content, one of the tarball's or of a `zig-*` package that is linked (on
Windows GDAL's and PROJ's data), or made by R; for any other there has to be
a `made` row. So a file that a configure script fetched is a refusal. The
licences that JavaScript, style sheets and the like name have their say, and
each font needs a row: `bslib` is MIT and has 142 of Google's web fonts, under
the SIL Open Font License and Ubuntu's. Fonts are listed, and have no say in
the licence of the whole. The notices of a package without compiled code are
read like those of the others: `DT` is MIT, and GPL-3 as a whole, as its
`LICENSE.note` says.

**The source files of a library** are read as well: those that its object
files have the names of, and what these include. The notices that stand only
there are one text, `in-source-files.txt`, and a licence that such a file
names is a part with its say: PROJ is MIT and has files under Apache-2.0,
MariaDB's library is LGPL and has a plugin under GPL-2 (only). A file that
leaves its terms to a licence file ("found in the LICENSE file") needs one of
that name in its directory or above, and the library, or a `part` row, has to
ship that one: Pango has a file of Chromium's and no such licence, libaom has
libyuv's and does not ship it. This holds for the files of R packages too.

**Code of others that only names its licence** ("MIT License", an SPDX line,
"BSD license") has no terms to collect, and MIT asks for the notice in every
copy all the same. The lines that name the licence and the holder go into
`in-source-files.txt`, the standard text goes beside it, and the thing gets a
row: httplib in duckdb, modp_numtoa in jsonlite. Not when the texts that are
shipped name each holder already, and not the lines for Boost's licence and
others that ask for nothing beside a binary: those have a row only (Boost and
SQLite in RSQLite). "BSD" without a number counts as the licence of three
clauses, which has all that the one of two asks for. In a library such code has
a row when it is under another licence than the library.

**Code of R itself** in a package counts as GPL 2 or later, as R's files say,
when a comment tells of it ("copied from src/main/summary.c", "taken directly
from base::loadNamespace()"): data.table and pkgload are under the GPL as a
whole for that, though their authors publish them under MPL 2.0 and MIT. Rows
in `licences.tsv` say so, and a person has to confirm or change them.

R code counts like compiled code. R keeps it without its comments, so the
notices that stand in an R file are collected, and the licence that it names
has its say: `dbscan` is GPL 3+, has one R file under the AGPL, and is AGPL
as a whole, as that file says.

**Where the sources are.** They have to stay available as long as the files
are, and CRAN moves a tarball when the next version comes. So every
`INSIDE.tsv` names the address of our own copies (`--sources-url`) and the
commit of r-zig whose scripts built the binary (from `build-info.txt`, or
`--commit`). `channel.py` makes no channel for others without them. What has to
be at that address, `sources.py` makes (below, "The sources").

**The licence of the whole** goes into the `license` field of the file and
of the index, in SPDX form. `magick` is MIT, and its binary GPL-3.0-or-later:
FFTW and x265 are GPL 2+, libheif is LGPL 3+. The table `TERMS` in
`licences.py` says for each licence what may stand over a whole with a part
under it. It is small and careful: what the Free Software Foundation does
not call compatible is not. Two parts that nothing can stand over are a
refusal (GPL-2-only code with OpenSSL, which is Apache-2.0: `websocket`).
The run then ends before anything is written, and names every such package.

- `--leave-out-refused` packs the others, without those that need a refused
  package.
- `--allow='websocket=<the reason>'` packs one all the same. The reason is
  in its `INSIDE.tsv` and in `channel-info-<subdir>.txt`. This is for a
  permission that the table cannot know; someone has to have it.

This is the project's reading of the licences, not legal advice.

**What nobody has read** is a refusal too, and `--allow` does not help: a
licence that is not in the table, a notice file whose text is not one of the
usual ones, a library without a text, a source without an address, a
compiled file that the log does not account for, an installed one that is from
nowhere, a font, a source file that leaves its terms to a licence file which
is not there or not shipped, a licence file that holds only the path of a link, a
licence by a name that the scan does not know ("under the terms of the Minpack
license"). The message
names the file and its key. Read the file, and write a row into `licences.tsv`; its head
explains the columns. A `text` row holds for that text in any package and no
longer when the text changes; a `file` row can be bound to the licence that
the file names, a `made` row (the package makes this file itself) to what
the log says. A `file` row can bring a text that the tarball lacks, from
`licences/` (RE2's, for duckdb). A licence that is new to `TERMS` needs a reading of the
licence itself, and a text that R does not have goes into
`licences/<SPDX name>.txt`.

**Binaries of several builds.** The notices belong to one build: its
libraries, its headers, its R. Make them right after it:

```sh
python3 compat/notices.py --bin=<binary.R's out> --subdir=linux-64 --cache=<a directory for downloads> \
  --sources-url=<where our copies of the sources will be>
```

They are then in `<binary.R's out>/notices/<Package>/`. Keep that directory
with the binary; `channel.py` without `--cache` takes them from `notices/` in
`--bin`. The address of the sources has to be given here: `channel.py` cannot
add it later, and packs no channel for others without it. Each names the sha256 of its binary; for another one, or without
notices for a package, the run stops.

**What it does not see.** A source file of a library whose object file has
another name (one that the build generates, OpenSSL's assembler in Perl) or
that is in a Rust crate, whose own licence files are shipped (a holder that only
the crate's source files name is not); a notice that is not a comment; a licence that is
told in other words than the scan knows; code without any notice; C, C++ or
Fortran that a package compiles from elsewhere than `src/`, `inst/include/`
and `tools/`; what is in `doc/`, where vignettes are, and in data files and
pictures. JavaScript under MIT or BSD that is installed as it is keeps its
notice, and has no row unless a licence file lies beside it. What lies beside
the program (a font, `zip.exe`) is listed, and has no say in the licence of
the whole.

### The sources

```sh
python3 compat/sources.py --channel=<channel.py's out> [--channel=...] --out=<dir> --cache=<the cache of notices.py>
```

reads the `INSIDE.tsv` of every file, of all platforms, and keeps each once:

| `kind` | what |
|---|---|
| `source` | each source that a row names, and every other one in the recipe of a `zig-*` library |
| `recipe` | `info/recipe/` of each `.conda` that a row names: patches and build commands |
| `scripts` | r-zig at the commit that the notices name, by `git archive` |

For the 1,447 packages of six platforms (2027-01-01) that is 1,397 files,
2.18 GB, in two tar files: 802 MB are Rust's own source in three versions, 647
MB the libraries' and R's, 360 MB 382 R packages, 278 MB LLVM's for
Fortran's runtime.

`sources.tsv` has a row for each: what an `INSIDE.tsv` calls it by (the
sha256 of the source or of the `.conda`, or the commit), the name of the file,
its size and sha256, and the tar file that has it. Put `sources.tsv` and
either `files/` or `tars/` at the address of `--sources-url`, the files
directly below it. The tar files are for GitHub Releases, which takes 1,000
files of less than 2 GiB; prefix.dev takes `.conda` files only.

Keep the directory. A later run adds what is new, in tar files of its own, and
takes nothing away. A source that cannot be had is named, the exit status is
1, and no table is written.

### To others

`publish.py` has four commands; its head describes them. None uploads.

| | |
|---|---|
| `check --dir=<channel> --sources=<sources.tsv>` | the files and indexes agree; each file has its notices, of this package and platform, the same in both places, with every text; its licence, worked out again, is the one it says, and no two exclude each other; `sources.tsv` has every source it names; R's index is below the build line; no private word or path is in it, and no run path to a directory of the build machine. Private words in the archives that go up with the sources (r-zig at the commit, the recipes: `files/` beside `sources.tsv`) are listed, to be read |
| `plan --dir= --files-url= --out=` | what an upload would add; refuses a used name with other bytes, and a file whose sources are not at their address yet |
| `site --dir= --files-url= --site-url= --out=` | R's indexes, `r/<subdir>/r46a1/src/contrib/`, and a page |
| `verify --files-url= --site-url=` | downloads the indexes and some files, compares them, and asks for the sources they name |

### What R does with it

r-zig's R installs these files by itself (R patch
`0030-install-conda-packages.patch`; PLAN.md P86, P87, F107, F108). It
needs no tar program, no `R_INSTALL_TAR` and nothing of the system: the
unpacking is R's own `unzip` and `untar`, the checksum R's own
`tools::sha256sum`, the same code on every platform.

```r
options(repos = c(rzig = "<channel>/r/linux-64/r46a1", CRAN = "https://cloud.r-project.org"))
install.packages("tibble")           # the binary from the channel
install.packages("somethingelse")    # not there, or newer on CRAN: from source
```

- A file whose sha256 is not the index's is not installed, and neither is
  a `.conda` whose index row has no `SHA256`.
- A file for another platform (its `subdir`) or of another build line
  (its build string) is refused, with a message that names both.
- `R CMD INSTALL <file>.conda` installs one file; the platform and build
  line are checked, the sha256 is not (there is no index).
- A `File:` field may be a bare name (the index beside the files), a
  path that leaves the index's directory, or a full URL (the index on one
  server, the files on another).

`conda-install-test.sh <Rscript> <binary.R's out> <subdir>` runs all of
this against an R and prints one `ok` or `FAIL` line a check; its exit
status is 1 when a check failed. It also checks the name of R's user
library against the build line. It makes its channels with `channel.py
--private-test` (`PYTHON` names the Python, default `python3`); with
`NOTICES=<the output of notices.py>` they have notices, and it looks for
them in R's library. An R built without its recommended packages installs
every binary but cannot load those that need one; `RECOMMENDED=<library>`
names a library that has them.

`channel.py` needs Python 3.14 or newer (`compression.zstd`) and nothing
else, and runs on any machine: Windows binaries (`.zip`) are packed the
same way (PLAN.md F80; macOS: F81).

Two things to know when using the result with pixi (F80): a package name
with a dot is quoted in `pixi.toml` (`"rz-cran-data.table" = "*"`), and
R's 15 recommended packages (Matrix for example) are not in the channel.
`r-zig-recommended` ships them, and a package that depends on one
depends on `r-zig-recommended`. F80 found that pixi installs two owners
of the same files without a word, so `channel.py` leaves them out.

## The result of 2026-12-04

linux-64, the compile tree of build 15's head (6db481e), every list,
once with conda-forge's zig and once with upstream zig
(`results/2026-12-04/`):

- 7,123 packages installed (targets and dependencies): 6,937 ok, 97.4%.
- CRAN's compiled packages: 5,556 of the 5,709 that run on linux, 97.3%
  (491 of the first 500); they carry 99.5% of the downloads.
- Both zigs agree on 7,122 of the 7,123.
- Of the 186 not ok, 76 failed themselves, and every one has a cause in
  `causes.tsv`: a system library the test environment lacks (38, which
  block 104 with their dependents), R's tcltk absent from the slim
  variant, that day's tree (16, 49; the one R since build 19 has
  Tcl/Tk), the test itself (7, 13), zig (6, 12), the package on
  any R (4), a conda header shadowing another (2), a glibc newer than
  2.17 (2, 3), r-zig's build step (1). None is a failure CRAN's own
  clang and flang machine has.

A rate here is for an R that finds its system libraries in a conda
environment: 413 of the packages that install link to one of its 70
libraries (`libraries.tsv`).

Later tables and runs. `results/2026-12-06-windows/` is the first tier
on win-64, in five shards: 808 packages, 781 ok, 96.7% (PLAN.md F54).
The first tier ran again on linux-64 on 2026-12-19, with the `zig-*`
libraries in the stress env (PLAN.md F83): 537 of the 550 targets ok,
and 5 of the installed packages link 7 library names. That run has no
directory in `results/`.
