# The stress suite

An on-demand test of r-zig's toolchain on hard-to-build CRAN and Bioconductor
packages. It installs each package from source, loads it, runs one small
call, unloads it, and reports per package, OS and distribution whether that
worked.

It is a diagnostic. It never runs on a push or a pull request, and a failing
package does not fail the run, unless the run is strict (`--strict`, the
workflow's `strict` input): then a target whose result differs from its
expect fails it. The release gate is strict dispatches ("The release
gate" below).

## The files

| file | what it is |
|---|---|
| `zig-libs.sh` | writes pixi.toml's zig-* lines for the stress env from what libs-zig-pixi publishes, every OS (B16-D62, W19-ZL; "Windows: zig-libs"). |
| `packages.tsv` | the data: one row per target, with its group, tags, OSes, system libraries, env vars, timeout, expected result, smoke call and a note. The header explains each column. |
| `stress.R` | the one entry script. Base R only. `--help` prints its options. |
| `smoke/<name>.R` | a smoke call longer than one line: a row whose smoke is `@<name>.R` runs this file (its last value is the result), copied into the run's smoke file. |
| `local/<name>/` | a `local` row's package source (rfront, autovars, foldconst, foldconst77, zigcmake, cgo, cxxmix, rxtpl, svtpl), copied into the run directory before each install. |
| `pixi.toml`, `[feature.stress]` | the `stress` environment: the system libraries the rows need, plus the default feature's zig and flang. All six platforms. Since wave 19 the rows' C libraries are libs-zig-pixi's `zig-*` packages on every OS (W19-ZL; "Windows: zig-libs"). On Windows the env has no conda-forge library (W19-WC, 2026-12-17): only libboost-headers (RPostgres) and the tools; magick takes zig-imagemagick (no-downloads). Since build 19 linux and macOS have no conda-forge library either: magick takes zig-imagemagick, RcppParallel:system-tbb zig-onetbb, the cmake rows zig-cmake; unix keeps rust (and every OS go). protolite and RProtoBuf take protoc and protobuf.pc from zig-protobuf on every OS (b14-rhtslib). |
| `.github/workflows/stress.yaml` | the manual CI workflow. |
| `../compat/lists/<date>/` | the just-works lane's lists in this file's format (`core.tsv`: CRAN's 500 most-downloaded compiled packages and 50 Bioconductor ones; `rest-NN.tsv`: the other compiled packages in 16 lists; groups `t0500`, `t1000`, `t2000`, `t9999`, `bioc`), for `--tsv` and the workflow's `tsv` input. `compat/make-list.R` writes them (`compat/README.md`, "The lists"). Each dated set's `INPUTS` file says how it was written and from what. A set written with `--core-shards=N` also has `core-NN.tsv`: `core.tsv` in N lists (`2026-12-06/` has five). Copied from that lane (feat-just-works at 6db481e, 2026-12-04) for build 16 (b16 T5, B16-D24); the lane's scripts are in `compat/` too. |

The groups follow the brief:

| group | what it tests | rows |
|---|---|---|
| g3 | C libraries from the env (rzig's `-I`/`-L` rule) | curl, openssl, xml2, gert, units, systemfonts, textshaping, ragg, jpeg, magick, hdf5r, ncdf4, gsl, Rmpfr, RPostgres, ssh, redux, tfevents, float, RDieHarder, RPostgreSQL, RMariaDB, RMySQL, RCurl, rsvg, av, odbc, opencv, redland, RQuantLib, jqr (macOS), cartogramR |
| g4 | own build systems and bundled code | nloptr, s2, igraph, stringi, stringi:bundled, qs2, fst, unrtf, geos, Rhdf5lib, Rsamtools, maps, zigcmake (Windows) |
| g5 | code from another language's toolchain, linked by rzig ("Rust and Go" below) | gifski, clarabel, polyglotSQL, tok (linux, macOS), cgo; with rustup's Rust (`--rust`, Windows on ARM, the b15-langs probe): rxtpl, svtpl, gifski:rustup, tok:rustup |
| g2 | C++ across a library boundary (the C++ ABI risk) | lwgeom, sf, terra, gdalraster, RcppParallel, RcppParallel:system-tbb, protolite, bigrquerystorage, RProtoBuf, arrow, arrow:source, V8, cxxmix (last) |
| g1 | heavy C++ | Rcpp, RcppArmadillo, lme4, DESeq2, scran, StanHeaders, rstan, duckdb, mlpack |
| g0 | rzig itself: many tiny jobs at a high `-j`, repeated; R's front ends from package scripts; a per-file flag (Windows); Fortran constants flang computes at compile time | tinyjobs, rfront, autovars (Windows), foldconst, foldconst77 |

The runner installs the rows in file order (cheap groups first), each after
its dependencies, and the `name:variant` rows last. The tag `heavy` marks
the longest builds (duckdb, mlpack, arrow:source), so `--skip=heavy`
leaves them out. arrow is not heavy since wave 19: it links zig-arrow by
pkg-config on every OS, about 1 min (W19-ZL). arrow's timeout is 60 min; its expect is `?` on
windows-aarch64 only, until a windows-11-arm run with zig-arrow (the row's
note); arrow:source runs on linux and macOS arm64 only (a row's
`oses` takes an os-arch, D-S1). A tag written `name@os` (for example `heavy@linux`) counts on that OS
only. A `name:variant` row installs the same package again with other
env vars, into a library of its own (for example `stringi:bundled` builds
stringi's own ICU). A row tagged `local` is no CRAN package: `stress.R`
writes it into the run directory (a copy of `stress/local/<name>/`, or for
tinyjobs files it writes itself) and installs it `STRESS_REPEAT` times (the
row's env; once without it), a fresh copy each time, until the first
failure. `tinyjobs` is 64 one-line C files, installed 20 times at `-j 32`:
`rzig build`'s tier-1 pool (tier1.zig) starts and ends many quick compiles,
which guards its lifetime rule (feat-tier1-engine). `zigcmake` (Windows) is
a CMake consumer of zig-libs: its `configure.win` runs cmake with R's
compilers and R's `etc/Rcmd_environ` defaults, and its probe project fails
unless the abseil, GEOS, oneTBB and expat CMake configs, `find_library(z)`
and `find_path(expat.h)` all resolve under zig-libs; it then links a
program against the four and runs it (chore-release-12 M-9).
`rfront` (b15-stress ST8) starts R's front ends from its configure
(configure.win) the ways CRAN packages do, from the shell R CMD INSTALL
runs it with (dash on ubuntu, bash on macOS, rzig's sh on Windows since
build 20, busybox-w32's before), and
runs Rscript through make's `$(shell)` in its Makevars; its smoke checks
the lines that name R_HOME and prints the others (R and Rscript by bare
name, which R CMD does not put on PATH on linux: delta, 2026-11-30).
`autovars` (Windows, b15-stress ST11) has a Makevars.win per-file flag,
`f1-CPPFLAGS`, which Makeconf.win adds through `$($*-CPPFLAGS)`: rzig
build sends a package with such a flag to make (b15-rzig RV9, D-RZ4),
which compiles f1.c with it (kappa, the b15-langs round 2 run: ok).
Before build 15 tier 1 read the automatic variable as "" and stopped at
f1.c's `#error` (chore-review-consistency N1). `cgo` is the Go row ("Rust and Go").
`foldconst` (b15-stress F37) sets Fortran PARAMETERs from atan, acos,
log, exp and a real power, in real(4) and real(8), in free form, which
flang must compute at compile time; its smoke compares them with R's
own values. `foldconst77` holds the fixed-form half (DATAN, DACOS, a
real power), as its own package so that it is compiled even where
foldconst's build stops (R4-N5). They guard flang-zig 23.1.5's macOS bug (F-flang-fold:
build 0's macOS builds computed no libm function (atan, acos, log,
exp, a real power) at compile time, so the compile stopped at "cannot
be computed as a constant value"; 8 CRAN packages failed to install on
macOS for that reason). flang-zig 23.1.5 build 1 fixes it. r-zig
pinned build 1 in build 16 (b16 T1) and pins build 5 now:
both rows expect ok on every OS,
as regression guards. A `--conda=universe` leg on macOS against r-zig
4.6.2 `_15` or older (flang-zig build 0) still fails them.
`cxxmix` (b15-stress ST7), the last row, has no code: its smoke loads
into one R process those of the C++, Rust and Go packages that
packages.tsv tags `cxx` (stress.R passes their names to the smoke as
STRESS_CXX_PKGS; backlog N15-12) that the run installed,
not every C++ package of the run (not DESeq2, StanHeaders or fst, for
example), takes an error path through each that has one (a C++ or Rust
exception turned into an R error in its own library) and two working
calls (ragg's text, duckdb),
then checks the process's C++ runtimes: on linux at most one libstdc++
and no libc++, on Windows no libc++, libstdc++, libgcc_s or libunwind
DLL, on macOS the libc++ dylibs printed. Alone (`stress cxxmix`) it
loads only what `--resume` kept in the run's library.

## Run it locally

The tree: the compile tree, build/compile-tree/R-<ver>-zig, with the
stress env's libraries. The stress task makes it on every run (it depends
on `compile-tree`) from the dev tree that `pixi run build` makes and the
toolchain tree's group directories but zig/ and flang/ (openmp/, linux's
libstdcxx/, usr/, cmake/ and, on linux and macOS, rcmd/;
`scripts/compile-tree.sh`), so both must
exist first:

```sh
pixi run build
pixi run toolchain                            # or unpack-toolchain
pixi run -e stress stress g3                  # a group
pixi run -e stress stress gsl units           # some packages
pixi run -e stress stress --skip=heavy        # all rows but the longest
pixi run -e stress stress --list g1           # the install plan only
pixi run -e stress stress --tsv=compat/lists/2026-12-04/core.tsv --list   # another list
pixi run -e stress stress --cran=2026-11-27 g3 # CRAN as Posit Package Manager had it that day
pixi run -e stress stress --build g3           # also keep the binary packages, in <run dir>/bin
pixi run -e stress stress --fetch --cache=build/stress/cache g0 g3   # fill a source cache
pixi run -e stress stress --cache=build/stress/cache g0 g3           # read it first
```

The conda distribution (r-zig, which is the base and every add-on, and
r-zig-toolchain, plus pkg-config and the selected rows' system libraries,
in a fresh pixi env; before build 19 the R package was r-zig-slim):

```sh
pixi run -e pkg conda-package                 # this checkout's packages, in dist/conda
pixi run -e stress stress --conda g3          # from dist/conda
pixi run -e stress stress --conda=universe g3 # the packages published on prefix.dev
```

`--conda` makes the env in `<run dir>/conda` with pixi, then runs `stress.R`
again with that env's R. The compile tree's R starts it, so `build` and
`toolchain` must have run first here too. The env's channels are
`dist/conda` (plain `--conda`), then universe, then conda-forge: universe
must come before conda-forge (the main README's install section says
why). `--conda=universe` tests what universe has published (the main
README's install section names its newest build).

Useful options (`--help` lists them all):

- `--out=DIR`: the run directory. The default is
  `build/stress/<os>-<arch>-<dist>-<time>`. Put it on a big disk: a full run
  may need about 10 GB (the library, zig's cache of every object, the build
  temp files, and with `--conda` the env, about 1 GB more). Delete the run
  directory once you have read the report.
- `--jobs=N`: `make -jN` and cmake's parallel level. The default is the
  number of cores, at most 8. rstan needs about 2 to 3 GB per job.
- `--resume`: with an existing `--out`, keep what is already installed.
- `--trace`: rzig prints the environments it chose and its zig command
  into the logs (`RZIG_TRACE=1`), as lines that start with `zig-cc:` and the
  like, and `rzig build` the tier it built a package with.
- `--keep-path`: keep your PATH and, on macOS, skip the runner's CMake
  toolchain file. By default the runner narrows PATH and, on macOS,
  leaves Homebrew out of CMake's searches. A tree that ships its own
  toolchain file (`etc/r-zig.cmake`, every tree since build 7) gets
  none from the runner
  and leaves Homebrew out either way.
- On Windows the rows build with the build tools built with zig: rzig's
  sh and applets (busybox-w32's shell and tools until build 19),
  busybox-w32 for the archivers, GNU make, zip and pkgconf
  (`R_HOME/bin/toolchain/usr/bin`, which R
  puts first on PATH under R CMD and in its sessions; the default since
  build 15). The runner's PATH leaves out the libraries env's
  `Library/usr/bin` and `Library/mingw-w64/bin` (its MSYS2 and MinGW
  programs), so a tool the build tools lack fails its row with "command
  not found" instead of being found in the env. The env keeps cmake and
  the libraries. report.md says "Build tools: r-zig". r-zig has no MSYS2
  path since build 15 (b15 decision ND-D1 e), so there is no MSYS2 leg;
  build 14's `--native-tools` and `--msys-from-tree` are gone too (the
  first is the default, the second is what the default does).
- `--strict`: exit 1 when a result differs from its `expect`, or when
  `--libs-smoke` was given and its line is not "pass" (FAIL, or not run).
  Since build 20 a target that failed for the network after its tries
  (class `network`: a source's 5 downloads, an install's 3 tries; or
  `skipped` because every failed dependency failed so) is a network
  row: marked `(net)` in the table, not `(!)`, and listed again under
  "Network failures after their tries". Network rows fail a strict run
  only when there are more of them than `--network-limit` allows; a
  `(!)` row fails it as before. An `unavailable` row (not in the index)
  is no network row. The hosted macOS runners lose DNS or SSL for
  longer than the 5 tries at times (runs 46824336896, 47328502384,
  47328506721, 47471312904, 47471315907): one such row no longer fails
  a strict leg that built everything else.
- `--network-limit=N`: the network rows `--strict` tolerates. The
  default is 2, or 5% of the run's targets rounded down when that is
  more (a full packages.tsv leg has 68 to 75 targets, so 3; 5 takes
  100 targets); 0 makes every
  network row fail the run, as before build 20. report.md's "Targets"
  line gives the count and the limit, and report.json a `network`
  column.
- `--deadline=T` (or `STRESS_DEADLINE`): start no row after T, a Unix
  time in seconds; the rows left are "not run" with class `deadline`,
  which `--strict` counts as differing from their expect. stress.yaml
  passes the job's start plus `STRESS_BUDGET_MIN` (300 minutes), so a
  leg near the job's 360-minute limit ends with a report of what ran
  (backlog N15-26).
- `--libs-smoke[=REF]`: after the rows, run libs-zig-pixi's own
  `tests/r/smoke.R` (REF: a git ref of github.com/luciorq/libs-zig-pixi,
  `main` by default, or a local file) for those of sf, terra, gdalraster
  and s2 that installed and passed in this run. Its log is
  `logs/libs-smoke.log`, the script is kept in `smoke/libs-smoke.R`, and
  report.md has one "libs smoke" line: pass or FAIL, the checks that
  failed. Opt-in. It was written for Windows, where those four linked
  zig-libs first; since wave 19 their rows take zig-* libraries on every
  OS, and it runs on any OS. stress.yaml passes it on Windows legs only.
- `--tsv=FILE` (or `STRESS_TSV`): another data file in this format, such
  as a list of `compat/lists/<date>/`. Its targets are its own groups
  (`t0500` ... `bioc`); none means all its rows. report.md names the file.
  Group names belong to their list: the workflow's `packages` input
  applies to every list of its `tsv` input, so a `g*` group (packages.tsv)
  with a compat list in `tsv`, or `t0500` with packages.tsv, names a
  target that list does not have, and the sources job and that leg stop
  ("not in ..."). Dispatch such lists separately, or leave `packages`
  empty (g0 g3 g4 for packages.tsv, all rows for another list).
- `--cran=X` (or `STRESS_CRAN`): empty, today's CRAN
  (`https://cloud.r-project.org`, the default: the suite measures what
  users meet); a date `YYYY-MM-DD`, Posit Package Manager's snapshot of
  that day (`https://packagemanager.posit.co/cran/<date>`, the form of
  `R_ZIG_CRAN` in `scripts/env.sh`, which `stress.R` does not read); or a
  URL. Bioconductor stays the release this R names on bioconductor.org
  (3.23 for R 4.6; Posit's Bioconductor snapshots are untried, B16-D19).
  A run with a binary repository in mind takes one date for its sources
  and its binaries (R installs the newest version it sees). report.md
  names a CRAN that is not today's; report.json always has `info.cran`,
  `info.bioc` and `info.repos`.
- `--build[=DIR]`: `R CMD INSTALL --build`, so each CRAN or Bioconductor
  package that installs, dependencies too, is also a binary package in
  DIR (default `<run dir>/bin`): `<p>_<v>_R_<platform>.tar.gz` on linux,
  `<p>_<v>.tgz` on macOS, `<p>_<v>.zip` on Windows (r-zig's zip). Local
  and `name:variant` rows are not packed (a variant's file would replace
  the plain row's). `bin/MANIFEST.tsv` has one line per file: package,
  version, file, size, sha256 (`tools::sha256sum`), R's version and
  platform, the conda subdir, the distribution, the commit, the
  r-zig conda packages (conda legs), CRAN, Bioconductor and zig. A failed
  packaging never changes a row's result: on linux and macOS R CMD
  INSTALL then removes the package, so the runner installs it again
  without `--build` (the first log is `logs/<p>-build.log`); on Windows a
  failed zip is a message only. The row's `binary` in report.json is the
  file, or `failed: <why>`. Tree runs' binaries link the libraries env by
  path: test builds, not for a channel (the just-works lane's P10).
- `--cache=DIR` (or `STRESS_CACHE`) and `--fetch`: "The source cache"
  below.

## Run it in CI

Actions, "stress", "Run workflow", or with `gh`:

```sh
gh workflow run stress.yaml -f oses='["ubuntu-26.04","macos-26"]' -f packages='g3 g4'
gh workflow run stress.yaml -f packages=g2 -f distribution=both -f channel=universe
gh workflow run stress.yaml -f packages=all -f skip=heavy -f jobs=2
gh workflow run stress.yaml -f packages='g3 g4' -f trace=true
gh workflow run stress.yaml -f oses='["windows-latest","windows-11-arm"]' -f packages='g2 g3 g4' \
  -f distribution=both -f trace=true
gh workflow run stress.yaml -f oses='["ubuntu-26.04","windows-latest"]' -f packages='RcppArmadillo igraph' -f openblas=true
# lists, a dated CRAN and the binary packages (tree legs)
gh workflow run stress.yaml -f oses='["ubuntu-26.04","macos-26"]' -f cran=2026-11-27 -f binaries=true \
  -f tsv="$(ls compat/lists/2026-12-04/rest-0[12].tsv | jq -Rsc 'split("\n")[:-1]')"
```

The inputs are the runners (a JSON list), the targets (empty, the
default: `g0 g3 g4` for `stress/packages.tsv`, all rows for another list;
B16-D20), rows to skip, the
distribution (tree, conda or both), the conda channel (local: this run's
`conda-package`; universe), the job count, the zig (upstream's from
`pixi run fetch-zig` by default since build 16, as build.yaml's legs; or
conda-forge's, the env's), `conda_zig` (a data file: one more tree leg
on ubuntu-26.04 with conda-forge's zig, for a dispatch on upstream zig;
empty by default), `legs` (a JSON object, runner -> list of data files:
each runner its own lists, e.g. 5 core shards on linux-64 and 10 on
win-64; empty by default: every file of `tsv` on every runner of
`oses`; b16 CI shape 4.3 c), `trace` (`--trace`), the builder
(`R_ZIG_PKG_BUILDER`: auto, R CMD INSTALL and R CMD SHLIB through rzig
build where the call qualifies, patch 0013; or make, the make path for
every package and shared object, a make reference),
`tsv` (a JSON list of data files, `["stress/packages.tsv"]` by default:
one leg per file, OS and distribution; a file other than
`stress/packages.tsv` runs on tree legs only, as a list's rows name no
sysdeps for the conda env, and each leg builds R; B16-D23 to D25),
`cran` (`--cran`, empty: today's CRAN), `binaries` (`--build`, false by
default: the artifact `stress-bin-<leg>` holds `bin/`, 14 days), `cache`
(true by default: "The source cache" below; false, every leg downloads
as before build 16),
`libs_smoke` (a libs-zig-pixi git ref, empty by
default; set, it passes `--libs-smoke=<ref>` on the Windows legs only:
it tests the zig-* libraries that sf, terra, gdalraster and s2 link,
which only the Windows rows named until wave 19, and its terra check is
Windows' TBB), `strict` (false by default; true passes `--strict`, so a
row that differs from its expect, `?` never does, more network rows
than `--network-limit`'s default, or an asked-for libs smoke that did
not pass fails the leg; the report is uploaded either way), `rustup`
(false by default; true installs rustup's Rust on the windows-11-arm
legs and passes `--rust`, so the rows tagged `rustup` run there: "The
Windows on ARM probe" below), and `openblas` (false by default): the
BLAS the tree legs' R runs with. There is one R per platform, which
every tree leg builds in the
default pixi env (`pixi run build`) and runs from its compile tree
(`build/compile-tree/R-<ver>-zig`, which the stress task makes), in
the stress env. With `openblas=true` the same tree is built in the
openblas env, with its compile tree (`pixi run -e openblas
compile-tree`; the `-Dblas=openblas` flavor went in build 16, B16-D35),
and run with `R_ZIG_BLAS=openblas`: libRblas, the dispatcher, then
serves the OpenBLAS add-on's file beside it (zig-openblas' library) to R
and every package (b16 T7). The conda legs test the conda packages, r-zig and
r-zig-toolchain, with R's own BLAS: a conda leg with `openblas=true`
fails at its "Check the inputs" step, before the checkout. windows-11-arm takes `openblas=true` since
build 19 (the add-on's file is zig-openblas', which reads the CPU id
there; before, pixi.toml's openblas env had no win-arm64: b16 menu
38 a; the blas lane's OB5-R2 c, backlog N15-21). Until build 19 the
input was `variant` (slim, full or openblas), when slim and full were
two builds of R.
Each OS, list and distribution is one job; a `legs` job (jq only, no
checkout) lists them, with one toolchain job per runner and zig, before
any runner starts, and fails at once on a malformed `oses`, `tsv` or
`legs`.
Jobs never stop each other (`fail-fast: false`) and may take up to 6 hours.
A job that reaches the 6 hours is cancelled, and the runner still runs
the steps after Stress that run always (the report of an unfinished run,
the upload), so the job summary and the artifact hold the report as last
written (actions/runner's source; not yet seen on a hosted runner;
b15-stress F35, D22). The Stress step has no limit of its own.

Every job builds the dev tree (one R build per list leg, B16-D25). The
conda job with the local channel also builds the conda packages. The
report goes to the job summary (its R_HOME names the compile tree). The
artifact `stress-<os>-<dist>` (`stress-<os>-<dist>-openblas`
with the `openblas` input, and `-upstream` after it for the upstream zig, as
the toolchain artifact's name; the default since build 16, and a
`conda_zig` leg's job name ends in ` / conda-forge zig`) holds `report.md`, `report.json`, the
logs, the smoke files and the conda env's `pixi.toml` and `pixi.lock`. A
leg of another list adds ` / <file>` to its job name, and the list's
path with `/` as `-` and no `.tsv` (`-compat-lists-2026-12-04-core`) to
its artifacts' names; `stress/packages.tsv`'s names stay as they were.
`stress-bin-<the same>` holds `bin/` when `binaries` is true.

### Once per wave

Build 16's CI shape (`.github/devdocs/b16-ci/PLAN.md`; B16-D59, D60):
one dispatch per wave, on the top pull request's head after its
`full-ci` run is green, never cancelled (no concurrency group). CRAN
scale on hosted runners is Linux only: the just-works lane's core
shards (`compat/make-list.R --core-shards=5`, about 110 targets each;
`compat/lists/2026-12-06/` has them) on ubuntu-26.04 with upstream zig,
plus one shard again with conda-forge's zig (both zigs compile packages
until cut 3):

```sh
d=compat/lists/2026-12-06   # or a newer dated set with core-01.tsv ... core-05.tsv
gh workflow run stress.yaml --ref <top branch> \
  -f legs="{\"ubuntu-26.04\":$(ls $d/core-0[1-5].tsv | jq -Rsc 'split("\n")[:-1]')}" \
  -f conda_zig=$d/core-01.tsv -f cran=<the wave's snapshot date>
```

Windows at that scale runs on our own VM (delta, the lane's shards,
`--core-shards=10`: about 55 targets each, not in this tree), not on
hosted runners;
hosted Windows, macOS, linux-aarch64 and win-arm64 are not checked at
CRAN scale until a release, which passes their lists in `legs`. The
first hosted run of the sources job is a linux-64 only dispatch, before
any with other runners (b16 CI shape 4.2 a). Read every leg's table row
by row.

### The release gate

Before a release (RELEASE.md, "Before"), on the release sha, after every
other lane's change is merged and with `ENABLE_HOSTED_JOBS=true`: these
dispatches, all six runners, `packages=all`, every
table read row by row
(a green leg is not enough). Strict legs must show 0 unexpected, or the
row's expect changes, with the run id, before the release (decision
U-S5 a, b15-stress ST6; critic gap 3, CI5). A network row `(net)` is
not unexpected: a green strict leg may have up to `--network-limit` of
them; read them, and rerun the leg when a row the release needs is one.

```sh
six='["ubuntu-26.04","ubuntu-26.04-arm","macos-26","macos-26-intel","windows-latest","windows-11-arm"]'
# 1. conda-forge's zig, both distributions (strict)
gh workflow run stress.yaml -f oses="$six" -f packages=all -f distribution=both -f channel=local \
  -f zig=conda -f trace=true -f libs_smoke=main -f strict=true
# 2. upstream zig (PyPI ziglang; the default since build 16), the tree (strict; ST1: linux and macOS had no upstream leg before)
gh workflow run stress.yaml -f oses="$six" -f packages=all -f distribution=tree -f zig=upstream \
  -f trace=true -f strict=true
# 3. the tree with OpenBLAS (strict; CI5), six runners: windows-11-arm
#    has an openblas env since build 19 (zig-openblas; the user's
#    decision 5a, 2026-12-19). Its first run here may need rows'
#    expects for windows-aarch64 with openblas. Until build 19 this was
#    dispatch 4, and dispatch 3 the full variant's tree: there is one R
#    now, which dispatches 1 and 2 test
gh workflow run stress.yaml -f oses="$six" -f packages=all -f distribution=tree -f openblas=true -f strict=true
```

The Windows legs build with the build tools built with zig, the only
Windows set since build 15: rzig as sh and bash with its POSIX applets
(since build 20), GNU make, zip, pkgconf, cygpath, and busybox-w32 for
tar, gzip, xz, unzip and patch. They are
also the full Windows stress that b15-langs M3 asks for before a release:
rzig's Windows link rules for Rust (`-Wl,-Bdynamic`, `-lstdc++` as zig's
libc++, `-lkernel32` and the synchronization API set on every package
DLL link) act on every package, so a release needs dispatches 1 to 3's
Windows legs read row by row. A strict leg can still fail on CRAN's
churn (a new arrow, rstan or StanHeaders) or the network: rerun it, or
change the expect with the run id. With the source cache (on by default)
a leg downloads no CRAN or Bioconductor source and no arrow third-party
source when the fetch job saved its set, so most network rows of builds
14 and 15 (R4-N2, R5-N1, R5-N2, R6-N2, R6-N4) should not recur; read the
report's "Sources" line.

### The source cache

R4-N2 to R6-N4 (build 15's gate): macOS runners lost downloads to DNS
failures for minutes, and arrow's libarrow build hung 60 minutes on its
own download (R6-N2). The source cache (b16 T6, B16-D26 to D30) downloads
once, on ubuntu-26.04:

- The workflow's `fetch` job ("sources") runs `stress.R --fetch=plan` for
  each list with conda-forge's `r-base` of the tree's R minor version
  (`pixi exec`; the same Bioconductor release, 3.23 for R 4.6) and the
  `cran` input. It writes `manifest.tsv`: every source the selected rows
  and their hard dependencies (Depends, Imports, LinkingTo) install on
  any of the six platforms (the `oses` column and R's `OS_type` not
  applied), with version and repository. Its sha256 is the key,
  `stress-src-v1-<sha256>`: the same list, targets, CRAN and Bioconductor
  give the same key, whatever `oses` says.
- On a miss, it restores the newest older set (`restore-keys`), and
  `stress.R --fetch=get` downloads what is missing, removes what the
  manifest no longer names, writes the index (`src/contrib/PACKAGES`, a
  CRAN-like repository) and, when arrow is in it, arrow's third-party
  sources (its
  `tools/cpp/thirdparty/download_dependencies.sh`, into
  `arrow-thirdparty/`). Only then is the set saved (actions/cache, one
  archive for all OSes). An incomplete set is not saved: a warning, and
  the legs use the network as before (B16-D29).
- Every leg waits for the fetch job, so it must end soon in an outage
  too (B16-D29: a dispatch is never worse than today; b16 review 2 #2):
  `--fetch` downloads with 2 tries 30 s apart (300 s per download), tries
  no more sources after 3 in a row failed, and runs arrow's script with
  wget's retries cut to 2 tries (60 s without data). An outage that
  refuses connections or fails DNS fails the job fast (the plan step
  at once: an empty index); one that drops packets fails nothing fast
  (each index file and download waits out its 300 s), and is bounded by
  the job's 35 minute timeout (b16 review 3 #2). The legs then use the
  network, with their 5 tries 15, 60, 180 and 300 s apart.
- Each leg restores that key into `build/stress/cache` and runs
  `stress.R --cache=build/stress/cache`. When the cache holds every source
  the run installs, the run reads the cache's index alone and makes no
  CRAN or Bioconductor request; otherwise it reads the cache's and the
  network's indexes (the newest version wins, the cache's of two equal
  ones), and a file the cache lacks is downloaded. arrow:source's row
  sets `ARROW_THIRDPARTY_DEPENDENCY_DIR={cache}/arrow-thirdparty`,
  which nixlibs.R reads for libarrow's source build; the entry is left
  out when the directory is not there. arrow's row builds no libarrow
  since wave 19: it links zig-arrow by pkg-config on every OS.
- report.md's "Sources" line says where the index came from (report.json's
  `info.index`: `cache`, `cache and network`, `network`, or `none` for a
  run of local rows only) and how many sources came from the cache, the
  network or the run directory; report.json's rows have `source`.
- Not cached: V8's libv8 and the Windows bundles (rwinlib, winlibs),
  which since no-downloads are not fetched (R refuses prebuilt
  libraries during R CMD INSTALL, patch 0029); and rustup's crates,
  `--libs-smoke`'s script and the conda envs, which a run that needs
  them still downloads. The restore itself is a network call; a failed
  restore is a miss.
- actions/cache drops an entry unused for 7 days; then the first
  dispatch fills it again. A dispatch on a new branch misses once (a
  branch reads its own caches and the default branch's).
- Locally: `--fetch --cache=DIR [targets]` makes the set for those
  targets (plain `--fetch` writes a new manifest; `--fetch=plan` adds to
  it, `--fetch=get` downloads), then `--cache=DIR` reads it. Without
  network, a run with a complete cache installs all its rows. arrow's
  third-party sources need bash and wget (arrow's script; macOS has no
  wget): without them the set has none, `--fetch` exits 1, and
  arrow:source's row downloads them as before. A set made on linux serves every OS.

## What a run does

For each package, dependencies first:

1. Download the source from CRAN (today's, or `--cran`'s) or
   Bioconductor's release for this R (base R's `setRepositories()`
   with CRAN and Bioconductor's software, annotation and experiment
   repositories, so data packages such as GO.db resolve, B16-D61; no
   BiocManager), with 5 tries 15, 60, 180 and 300 s apart
   (B16-D28), or take it from `--cache`.
2. Install it with `R CMD INSTALL` in a child process, with the row's env
   vars and timeout. A network failure gets two more tries. A failed
   install under the run's `make -jN` gets one more with `MAKEFLAGS`
   unset, serial ("Serial retry" below).
3. In a fresh R: load it, run the row's smoke call, unload it with
   `unloadNamespace()`, and let R exit. Dependencies run the same steps
   without a smoke call. Before the unload, `gc()` runs the finalizers of
   the smoke call's objects while the package's code is still loaded.
   The unload is R CMD check's "can be unloaded cleanly" check: a
   warning there (a failed `.onUnload`) counts as an error. A crash in
   the unload or at R's exit is how Z9 showed on linux in round 1
   (zig linked shared libraries without crtbeginS.o), until rzig's
   finalization object (`dso_fini.o`, build 7; fix-stress-round1 S9).
   The step has 10 minutes: rstan's smoke call compiles
   and samples a one-parameter Stan model.

A package whose dependency failed is skipped. A dependency counts as failed
when its install or its load failed. A package that loads but fails its
smoke call, its unload or R's exit does not skip its dependents (in round 1,
before this rule, stringi's smoke call skipped textshaping and ragg on
Windows). The report is rewritten after every package, whole (a new file
renamed over the old one), so a killed run still has one; until the end
its first line says `(running)` and a "Still to run" line names the items
not finished yet, in order (`info.not_run` in report.json).

What the runner sets for the children, so that the run tests r-zig and
nothing else on the machine:

- A fresh library in the run directory (`lib/`), and no other library:
  `R_LIBS`, `R_LIBS_USER` and `R_LIBS_SITE` all point to it. Each package is
  installed once per run, and later packages use it.
- An empty file for `R_MAKEVARS_USER`, `R_ENVIRON_USER` and `R_PROFILE_USER`.
- `TMPDIR` and zig's cache in the run directory: `ZIG_GLOBAL_CACHE_DIR`
  and `ZIG_LOCAL_CACHE_DIR` are its `zig-cache`. Without the local one,
  zig cc finds r-zig's `build.zig` above a run directory in the checkout
  and leaves a `.zig-cache` in the checkout root. Tier 1 runs no zig
  build; tier 2 takes `ZIG_LOCAL_CACHE_DIR` as its zig build cache, so in
  a stress run it is the run's, not one per build root. The temp files
  are deleted after each package. rzig's own cache is elsewhere:
  `$XDG_CACHE_HOME/r-zig`, by default `~/.cache/r-zig` (Windows: `%LOCALAPPDATA%\r-zig`).
  Since build 7 it keeps a copy of each archive that a link names
  without one of zig's extensions (V8 on macOS:
  `archive-<key>/v8_monolith.a`, 161 MB), and since build 11 of each
  object named that way (Rhtslib's `.pico` objects:
  `object-<key>/<name>.o`). It also holds small files rzig writes for
  zig-libs: zig-zlib's two headers under `R_ZIG_ENV_LIBS`
  (`zlib-include-<key>`) and, on linux, the version script that keeps
  the zig-libs archives' symbols out of a library's exports
  (`version-script-<key>`).
  linux's finalization object, win-64's CFG stub and win-arm64's
  instruction-cache flush are R's, in `R_HOME/bin/toolchain`, not in
  the cache (feat-r-home-link-objects). The runner lists the
  cache's entries when it starts, and at its end removes the ones the run
  added; report.md names them. It never removes an older
  entry, so what a killed run left stays.
  Another build that uses the cache during the run loses what it added
  there; rzig makes it again when it needs it.
- cargo's home in the run directory: `CARGO_HOME` is its `cargo-home`,
  so the crates the rows tagged `rustup` fetch from crates.io, and
  cargo's `.global-cache`, stay out of the user's `~/.cargo`. A package
  that sets its own `CARGO_HOME` (tok's Makevars) keeps it.
- A narrow PATH. On Linux and macOS: `<env>/bin:/usr/bin:/bin`, the rule
  `scripts/env.sh` uses for the build, then the env's zig-libs `bin`
  (zig-protobuf's protoc, for protolite). On Windows, where env.sh keeps
  PATH, the runner's own list: R's `bin/x64`, the env's directories
  (its zig-libs `bin` among them), System32 and the Windows directory.
  So Homebrew, Rtools or a MinGW gcc cannot step in. A tool the env
  lacks can still come from `/usr/bin` or `/bin`. The runner puts
  nothing of R's `bin/toolchain` on PATH. R adds its own entries before
  the runner's, as for a user: `R_HOME/bin/toolchain/usr/bin` (the build
  tools) and `R_HOME/bin/toolchain/cmake/bin`, under R CMD and in a
  session; on linux and macOS R CMD puts `R_HOME/bin/toolchain/rcmd`
  before them; on Windows R CMD puts `R_HOME/bin/toolchain` itself
  after them (its `gcc`, `g++` and `ar`, for a makefile that runs them
  by name; B16-D57). So a package's `pkg-config` is r-zig's pkgconf
  (`rcmd/` on linux and macOS, `usr/bin` on Windows), not the env's.
  Packages reach rzig through Makeconf.
- macOS only, for a tree without its own: a CMake toolchain file
  (`CMAKE_TOOLCHAIN_FILE`, in the run directory) that leaves
  `/opt/homebrew` and `/usr/local` out of CMake's searches. PATH alone
  does not: CMake's `Platform/Darwin.cmake` adds Homebrew's prefix before
  the env's whether `brew` is on PATH or not (round 2: arrow linked
  `/opt/homebrew/lib/libsnappy.a`). A package that passes its own
  `-DCMAKE_TOOLCHAIN_FILE` keeps it. `--keep-path` turns
  this file off. A tree from build 7 on ships its own, `etc/r-zig.cmake`
  (on every OS from build 11: it puts R's env and `R_ZIG_EXTRA_ENV`'s
  first in CMake's searches), which also leaves out Fink's `/sw` and
  MacPorts' `/opt/local`, and its
  `etc/Renviron` makes it `CMAKE_TOOLCHAIN_FILE`'s default. The runner
  then writes none, so a run tests the tree's file, as a user gets it.
- Windows only: `R_TOOLS_SOFT` is the env's zig-libs when it has one, else
  its `Library`, where packages built for Rtools look for libraries (sf, terra
  and gdalraster copy GDAL's and PROJ's data from there). Among the rows
  only these and Rhtslib (Rsamtools' dependency: `-lnghttp2`, `-lpsl`,
  `-lbrotlidec` when `$(R_TOOLS_SOFT)/lib` has their archives) read it;
  the sources of gert, stringi, qs2, fst, Rhdf5lib, V8, duckdb, mlpack,
  rstan, DESeq2, systemfonts, geos and their compiled dependencies do not
  (b13-stress Q26, CRAN and Bioconductor 3.23 sources of 2026-11-24).
  `LOCAL_SOFT` is the env's zig-libs when it has one (else Rcmd_environ's
  default, R's own env's zig-libs): Makeconf.win
  puts `-I"$(LOCAL_SOFT)/include"` on every compile, which rzig turns into
  `-idirafter` for zig-libs only. jpeg's `configure.win` reads it
  (b13-fixes).

The distribution comes from where R lives. An R inside a conda env (its root
has `conda-meta`) is "conda", and that env holds the libraries. Otherwise it
is "tree", and the libraries env is `R_ZIG_EXTRA_ENV`. The stress env sets it
(the `pipeline` feature), so rzig adds that env's `-I`, `-L` and rpath.
The libraries env must be R's platform: its conda-meta's `subdir` is
compared with R's (`R.version$arch`), and a mismatch stops the run before
anything is installed. pixi installs an env whose platforms lack the
runner's for another platform under emulation instead of refusing it (on
windows-11-arm, win-64 until 2026-11-15: the stress feature then listed five
platforms): its zig then compiled every package for x64, and every link
against the arm64 R.dll failed (`machine type arm64 conflicts with x64`,
stress run 43773932212). rzig now names R's platform to zig and flang
on every OS (`-target`, `--target=`; chore-release-11 finding 29), so a
zig of another arch compiles for R's, and the repo's scripts (env.sh)
stop when pixi installed an environment for another platform than the
machine's.

The timeout uses `system2(timeout=)`: on Linux and macOS R kills the child's
process group, on Windows its job object. Seen working on Linux (the
harness test) and on macOS: arrow on macos-15-intel timed out in stress
46202789484 (tree, 40 min) and 46280492506 (conda, 60 min), `make:
Interrupt` in its log and the row `timeout` (b14-review F-C10, F-C12).
No row has timed out on Windows yet.

### Serial retry

B16-D53: a target or dependency whose install fails (not a timeout)
under the run's own `MAKEFLAGS=-jN` (`--jobs`, N > 1) is installed once
more with `MAKEFLAGS` unset, so make runs one job at a time. Some
packages' Makevars build in a race under `make -jN` and work serially,
as CRAN and Rtools build them: FNN's Makevars.win has `all: $(SHLIB)
clean` with `clean` removing the objects, so under -jN `clean` can run
while the objects are compiled or linked. When the retry succeeds, the
row's status is `ok (serial)`: ok against an `ok` expect (no `(!)`),
its dependents install, its first error is the parallel install's
(`with -jN: ...`), and that log is `logs/<package>-parallel.log`. When
the retry fails too, the row keeps the first failure (status, class,
first error, `logs/<package>.log`); the retry's log is
`logs/<package>-serial.log`. A row that sets `MAKEFLAGS` itself
(`-j1` rows; tinyjobs' `-j32`, which tests `-j`) gets no retry, nor a
network failure (its three tries are behind it). With `--build`, the retry
packs too, unless packing failed before; a packing failure in the retry
falls back to a plain install as the first install does (b16 wave B
review lows).
An `ok (serial)` row is a package matter to fix upstream (its Makevars),
or a row to give `MAKEFLAGS=-j1`.

## Read the report

`report.md` starts with the run: date, R, commit, minutes, jobs, zig (its
version and the binary rzig runs, from rzig's dry run of `CC --version`:
both zigs are 0.17.1, so the path says which; b15-stress ST10), the
`CC` from Makeconf, the libraries env, the builder (`R_ZIG_PKG_BUILDER`,
auto when unset), and what the run removed from rzig's cache. The commit is `GITHUB_SHA` when it is set, else the
checkout's `git rev-parse HEAD`, plus "(modified)" when tracked files have
changes; a copy without `.git` says "unknown". A run with `--tsv`,
`--cran`, `--cache` or `--build` has one more line for each: the list,
the CRAN and Bioconductor, the sources ("The source cache"), the binary
packages and those not packed. Then one line per target:

| column | meaning |
|---|---|
| package | the row; `(!)` marks a result that differs from `expect` |
| group | the row's group |
| status | `ok`, `ok (serial)` (only the serial retry installed it: "Serial retry" above), `install-failed`, `smoke-failed` (the load or the smoke call), `unload-failed` (`unloadNamespace()` gave an error or a warning, or R crashed in it), `exit-failed` (R's exit after the unload did not return 0), `timeout`, `skipped` (a dependency failed), `download-failed`, `unavailable` (not on CRAN or Bioconductor), `not run` (the run's `--deadline` passed before the row started; class `deadline`), `error` (the harness) |
| class | the runner's guess at the cause, from the failing part of the log |
| expect | the row's expectation for this OS and arch (`windows-aarch64=` before `windows=`); `?` on Windows when the target's `zig-*` sysdeps are missing (see "Windows: zig-libs"); on linux and macOS a missing `zig-*` sysdep keeps the row's expect, and a `zig-* sysdeps` line above the table names it |
| min, MB | install minutes and installed size |
| zig-libs | the target's `zig-*` sysdeps (its row's and its dependencies' rows'), each with its version and build, or `missing` (`no record` when zig-libs holds files without conda-meta records); on every OS since build 16 (b16 T9). With `--trace`, the `-l` names that resolved into zig-libs and those rzig dropped on Windows (`dropped`: Rtools45's libcurl closure, "Windows on ARM: the Rtools45 fallback (retired in build 14)") (rzig's `lib -l<name> <file>` trace lines), and `copies`: the libraries the log's links took from more than one directory (a `-l` name's file, and a `lib<n>.a` a link names by path, counted as `<n>`), `none` when each came from one place. A name zig serves itself (`c++`, `m`, the MinGW system libraries such as `ws2_32`) shows `(zig)` when rzig finds zig's lib directory (else the file the first `-L` directory has, which zig does not read) |
| first error | the first error line of the log |

The summary line counts `ok (serial)` apart from `ok`. Dependencies that failed a step follow the table. Each package has
`logs/<package>.log` (the install) and `logs/<package>-smoke.log`.
`report.json` has the same data, plus the run's details.

The classes, and who acts on them:

| class | what it looks like | next step |
|---|---|---|
| network | `cannot open URL`, HTTP 4xx/5xx, `curl: (n)`; also a package missing from the repositories | rerun |
| resource | out of memory, no space left | fewer jobs, a bigger runner |
| abi | an undefined symbol with `St3__1`, `__cxx11` or an MSVC name: libc++ code against a libstdc++ (or MSVC) library. On linux rzig links zig's libc++ statically since build 16, as on macOS and Windows (b16 T9, B16-D54; since build 18 rzig has no build option for the old default, W18-E6), so there it means the package's libc++ code met a library built with gcc's libstdc++ (conda-forge's or the distribution's C++ libraries, any without a `zig-*` package). With `R_ZIG_ENV_LIBS=1` rzig compiles against the environment's libraries and gcc's libstdc++, as through build 15 | a design decision for the user |
| toolchain | rzig's own messages (`zig-cc: cannot run ...`, `rzig build: no zig ...`), `LLVM ERROR`, an unknown option, a missing compiler-rt helper; also the install preflight's stops (patch 0009: `needs the r-zig toolchain (...), which is incomplete` after rzig's 127, and `this package cannot be built` after any other status, such as a zig that is not R's; the row shows rzig's `zig-cc: ` line naming what is wrong; before phase 4 it also said `which is not installed` where R had no rzig, and build 8 said `r-zig toolchain is incomplete`). Not the line that follows every failed compile (tier 1's `rzig build: <source> failed (N): <command>`, tier 2's `rzig build: zig build failed (N)`): the compiler's lines decide, as under make | fix in rzig, after the user agrees; for the preflight's stop, add what it names |
| crash | R died from a signal or a Windows exception (exit status 128 or more, or below 0), or printed `*** caught segfault ***` | read the log (on linux, Z9's unload crash is fixed since build 7) |
| upstream | a packaging bug in a conda-forge library or in the channels: a Homebrew path in a conda library (`Library not loaded: /opt/homebrew/...`), CMake's `debug`/`optimized` keywords from a `.pc` file, an import library that lists what its DLL does not export (`The specified procedure could not be found`), a solver conflict when `--conda` makes its env (round 1's U1 to U4) | work around it in the env (a pin, a fixed file) and record it |
| sysdep | `configure: error`, a missing header, `-l` or pkg-config module, `command not found`; since no-downloads also `r-zig: package '<p>' wants a prebuilt library` (patch 0029 refuses the download during R CMD INSTALL) and `which zig-<lib> provides and this R does not find` (Windows' `Makevars.site`: its check for a missing `zig-*` module); from build 20 also `The 'rustc' compiler was not found on the PATH` (or `'cargo'`): on Windows a Rust comes from the host (`--rust`) | add it to the stress feature (or the extras for tools) |
| package | anything else: C23 keywords, gcc-only code, Rtools assumptions; also `src/build.zig cannot be built by make` (a zig package whose build a site Makevars or the Makeconf sends to make), the preflight's stop after it says the package cannot be built | record it |
| timeout | the row's timeout passed (step 3: its 10 minutes) | read the log: a hang, slowness, or memory |

Four more values appear: `dependency` on a `skipped` row, `harness` on an
`error` row, `deadline` on a `not run` row (`--deadline`), and `resumed`
on a package that `--resume` kept. An `expect`
of `fail-dependency` matches a `skipped` row: a target that waits behind an
expected failure (no row expects it today; lwgeom on linux did, behind
sf's A1, until 2026-11-23: sf is ok on linux since feat-linux-libstdcxx). When `--conda`
cannot make its env, report.md names the class of `logs/conda-env.log`, and
report.json has it as `info.class`.

The class is a guess. The final class is a person's call, written down with
the log.

## Results

- Round 1, 2026-10-08, the tree on linux-64, osx-arm64 and win-64:
  [results/2026-10-08.md](results/2026-10-08.md). The user answered its
  decisions the same day.
- Round 2, 2026-10-08, the tree of branch fix-stress-round1 (build
  number 7: rzig's and the tree's fixes for round 1) with the stress
  feature's new pins, on the same three:
  [results/2026-10-08-round2.md](results/2026-10-08-round2.md). The user
  answered its decisions on 2026-10-09; this branch applies decisions 5
  to 9.
- Later runs are read row by row in the branch records: build 12,
  feat-zig-libs-universe F4 to F7 and chore-release-12 (45219870330);
  build 13, b13-slice2 F12 and chore-release-13 (45714066676,
  45714071892, 45714077623); build 14, b14-review "Stress on 65ee6c1" and
  "Stress on 1565809" (46202782519, 46202784678, 46202787240,
  46202789484, 46280487370, 46280489810, 46280492506) and its final gate
  on 73676a7; build 15, the full Windows stress on kappa (win-64, both
  zigs, 0 unexpected; b15-langs, "Implementation (build 15)"). Build
  15's release gate is "The release gate" above. Build 18's gate on
  08f4d0a (read 2026-12-16, 31 legs): arrow:source unexpected on the
  five macos-latest legs, and two rows not run on the macos-15-intel
  conda leg after arrow's timeout and the run's deadline (wave19
  PLAN.md, W19-F4 and W19-F5). Build 18 was not released; wave 19 has
  the fixes.
- CRAN scale, the lists of `../compat/lists/`: `compat/aggregate.R`
  writes one table from the runs' `report.json`.
  [../compat/results/2026-12-04/summary.md](../compat/results/2026-12-04/summary.md)
  is linux-64, the tree with each zig, 34 reports (core.tsv and
  rest-01.tsv to rest-16.tsv);
  [../compat/results/2026-12-06-windows/summary.md](../compat/results/2026-12-06-windows/summary.md)
  is win-64, the tree, 5 reports (core-01.tsv to core-05.tsv).

## Rust and Go

Group g5 (b15-stress ST2, ST4, ST5; decisions U-S1 a to U-S4 a; since
b15-langs, decisions Q1 A to Q4 A, R's compilers for both on every OS;
the user's side is the README's "Rust and Go packages"). How the code
reaches a package's shared object:

- Rust: cargo builds the crate as a static library (`staticlib`); R's
  link (rzig) links it into the package's .so or .dll. Cargo itself
  links the crate's build scripts and proc-macros, and cc-rs, in a build
  script, compiles the crate's C and C++. R's environment names rzig for
  both (zigbuild/tools/environ.zig's `rust_triples` form): cargo's
  `CARGO_TARGET_<TRIPLE>_LINKER`
  and cc-rs's `CC_<triple>`, `CXX_<triple>` and `AR_<triple>` for each
  Rust host triple of R's platform, unconditionally (etc/Renviron;
  Windows etc/Rcmd_environ, both gnu and gnullvm on x64), with the
  `R_ZIG_CARGO_*` opt-outs; macOS also `MACOSX_DEPLOYMENT_TARGET=13.0`.
  rzig takes rustc's and cc-rs's words (rust.zig, with
  zig-toolchain-core's `rust_words` rules): it drops cc-rs's
  `--target=<LLVM triple>` of R's platform and stops on another, drops
  macOS' `-arch` of R's arch, rustc's linux-aarch64
  `-Wl,--fix-cortex-a53-843419` and `-Wl,-O<n>`, reads rustc's response
  file, and on Windows maps rustc's runtime libraries to UCRT and zig's
  libunwind. conda-forge's rust sets `CARGO_TARGET_*_LINKER` to conda's
  gcc in its activation (linux); R's line replaces it, so the rows test
  R's default with nothing unset by stress.R (b15-langs Q1 A replaced
  b15-stress D4; a `--conda` leg needs no unset either, F32 is moot).
  Checks: `RZIG_TRACE` shows rustc's links only for path crates (rustc
  prints its linker's output through a lint cargo caps for registry and
  vendored crates, b15-langs F14), so count links with strace, or read
  cargo's `-C linker=` word with `CARGO_TERM_VERBOSE=true`.
- The env: conda-forge's `rust` in the stress env on linux and macOS.
  Windows has none: conda-forge's Windows rustc is an MSVC host (it links
  build scripts with MSVC's link.exe). There gifski takes zig-libgifski
  since build 19: gifski's Rust library, built by libs-zig-pixi as a
  static C library, through R's `Makevars.site` (downloads.zig). Before,
  it took r-windows' clang bundle, a download R refuses since
  no-downloads. `FORCE_STATIC_GIFSKI=1` makes configure.ucrt skip the
  runners' rustup in `~/.cargo/bin`. A Rust static library's C link
  needs an unwinder: rzig adds zig's `-lunwind` to every C image link on
  Windows (windows.zig's unwinder, fix-rzig-quick D9; without it, the
  bundle's link had 9 undefined `_Unwind_*` and `_GCC_specific_handler`).
  tok is left out there (U-S1 a). Windows x64's from-source rows
  (b15-langs Q2 A, planned for build 16) are not in packages.tsv yet
  (chore-release-12 BACKLOG.md, N15-2).
- Rust from source on Windows on ARM, the probe below: the rows tagged
  `rustup` (rxtpl, rextendr's template; svtpl, savvy's template;
  gifski:rustup; tok:rustup), whose oses is `windows-aarch64`, run only
  with `stress.R --rust=<dir>`, a Rust toolchain's bin directory put
  first on the rows' PATH; stress.yaml's `rustup` input installs
  rustup's Rust 1.100.0 with the aarch64-pc-windows-gnullvm host in the
  runner's temp directory on windows-11-arm and passes it. They need
  crates.io.
- Rows: gifski (pure Rust, rayon threads; its smoke encodes two PNG
  frames and checks a Rust error comes back as an R error), tok (extendr
  over tokenizers, with oniguruma and esaxx through cc-rs; string2path,
  the first named Rust row, was archived on CRAN on 2026-05-15 and stays
  out, b15-langs L2), and since build 20 clarabel (extendr) and
  polyglotSQL. Both run `rustc --version` in `configure.win`, and the
  stress env has no Rust on Windows: there they stop and expect
  `fail-sysdep`, and `--rust=<dir>` puts a Rust on their PATH.
  polyglotSQL expects `fail-toolchain` on macOS.
- Go: no CRAN package names Go. The local row `cgo` builds a Go package
  as a C archive (`go build -buildmode=c-archive`) with cgo, whose C and
  C++ compilers are R's `CC` and `CXX`, offline, with Go's caches and
  its HOME, XDG_CONFIG_HOME and APPDATA in the build directory (Go writes
  telemetry counters to the user's config directory on every command;
  `GOTELEMETRY=off` does not stop it, b15-langs F35). Go asks `CC
  --print-prog-name=ar` for its archiver, and rzig names its own (zig-ar,
  ar.exe), so the row passes no `-extar` (b15-langs Q4 A); Go runs it as
  `-q -c -s <archive>`, which rzig's macOS archive rule reads since
  build 15. R's link links the archive.
  Its smoke starts goroutines inside R. The env has conda-forge's `go`
  nocgo builds (no dependencies, all six platforms; cgo is in every
  build, the Makevars sets `CGO_ENABLED=1`), and a `--conda` leg's env
  the same spec (an unpinned `go` takes the cgo builds on osx-arm64 and
  win-64, b15-stress F33).

### The Windows on ARM probe (b15-langs Q3 A)

R's Rust lines for aarch64-pc-windows-gnullvm were checked by cross
builds only (b15-langs F27, F28) until the probe ran on windows-11-arm
for build 15's release (below). The release checklist names it for
each release (`.github/devdocs/RELEASE.md`, "Before"). The probe is one
dispatch (the user's, with `ENABLE_HOSTED_JOBS=true`, as every stress
job): this branch's win-arm64 conda packages, built in the leg, then the
Rust rows with rustup's aarch64-pc-windows-gnullvm host and the Go row:

```sh
gh workflow run stress.yaml --ref <branch> -f oses='["windows-11-arm"]' -f distribution=conda \
  -f channel=local -f packages='rustup cgo' -f rustup=true -f trace=true
```

Its job summary (report.md) names R's arch, R_ARCH, WIN, R_COMPILED_BY,
`CC -dumpmachine` and the Rust it used, then a row per package. Build
15's release ran it (stress 47158566427; chore-release-15 PLAN.md):
rxtpl, svtpl, gifski:rustup and cgo ok; tok:rustup install-failed,
class package. tok:rustup asks for x86_64-pc-windows-gnu on ARM too (a
package bug, F29), so it cannot build there. Build 21's release ran it
on b1e0a46 (stress 53058254078): rxtpl, svtpl and cgo ok, tok:rustup
as before, gifski:rustup install-failed. With cargo on PATH gifski's
configure.ucrt keeps Makevars.ucrt, which builds its Rust code and links
`-lmyrustlib`; `Makevars.site`'s gifski block (no-downloads, build 20)
replaced that PKG_LIBS, and the link stopped on `gifski_new`. The block
now applies only with Makevars.win, the download path (`ifdef RWINLIB`,
downloads.zig). From these two runs the `rustup` rows expect rxtpl,
svtpl and gifski:rustup ok and tok:rustup fail-package; cgo expects ok
(ok on every leg of build 21's gate). Windows x64's rows from source
(b15-langs Q2 A, planned for build 16) are not in packages.tsv yet
(chore-release-12 BACKLOG.md, N15-2): the stress job runs none there
(the `rustup` input acts on windows-11-arm legs only), and Rust on
win-64 stands on the study's kappa runs (F17).

## Windows: zig-libs

What these packages promise, and what r-zig depends on, is libs-zig-pixi's
[CONTRACT.md](https://github.com/luciorq/libs-zig-pixi/blob/main/.github/devdocs/CONTRACT.md):
a change on either side that it does not allow starts there. New
libraries arrive in batches (libs-zig-pixi slice 2 replaced the Rtools45
tree below, retired in build 14); each publish ends with a handover note in that repository's
branch PLAN.md.
The first r-zig build that searches zig-libs is 12; build 11 on universe
predates PR #51 and ignores them.

libs-zig-pixi builds static C and C++ libraries with zig and libc++, as
zig builds packages, as conda packages `zig-*` for win-64 and win-arm64,
and for all six subdirs since wave 19 (below)
(zig-gdal, zig-proj, zig-geos, zig-abseil, zig-openssl, zig-onetbb, ...).
On Windows they install into `<env>/Library/zig-libs/<triple>`
(`x86_64-windows-gnu`, `aarch64-windows-gnu`), on linux and macOS into
`<env>/zig-libs/<triple>`: `include/`, `lib/` (`lib<name>.a` only) and
`lib/pkgconfig` (closed, relocatable `.pc` files). conda-forge's
GDAL, abseil and oneTBB for Windows are MSVC C++ builds, which a zig-built
package cannot link (the abi rows: s2, terra, gdalraster). With zig-libs:

- rzig searches each environment's zig-libs right before it (headers and
  `-L`, `environment.zig`), so `-lgdal` binds the zig-built archive. It
  also takes `-lz`, `-lssl`, `-lexpat` and `-lsqlite3` for every package
  of that env, hence a full Windows run, not only the GDAL rows.
- R's `etc/Rcmd_environ` puts zig-libs' `lib/pkgconfig` first on
  `PKG_CONFIG_PATH` (always), defaults `PKG_CONFIG_LIBDIR` to it and the
  env's `.pc` directories (s2's `Makevars.win` sets its own
  `PKG_CONFIG_PATH`), and defaults `R_TOOLS_SOFT` to zig-libs (sf, terra
  and gdalraster copy its `share/gdal` and `share/proj`).
- `etc/r-zig.cmake` puts each environment's zig-libs on
  `CMAKE_PREFIX_PATH`, which CMake searches before the prefixes PATH
  gives (a conda env's `Library/bin`) and before the environments
  themselves; a package's own `-DCMAKE_PREFIX_PATH` stays first.
- stress.R sets `R_TOOLS_SOFT` to the libraries env's zig-libs when it
  exists, and for the tree (whose `Rcmd_environ` knows only R's own env)
  puts that env's zig-libs `.pc` files first itself.

The rows name them as `zig-gdal@windows` and the like (since wave 19
`zig-gdal` on every OS, below). They are on universe
since 2026-11-23 (libs-zig-pixi M5; slice 2 since 2026-11-25, b13-slice2;
slice 3 since 2026-11-27, libs run 46079530353, b14-rhtslib), so the stress env has them on both
Windows platforms (pixi.toml), a tree run takes them from there and a
conda run's env gets them from universe with the rows' other sysdeps.
Since b16 (B16-D62) the stress env has every zig-* library libs
publishes for win-64 and win-arm64, not a hand-kept subset (core-02's
Cairo failed with zig-cairo published but not in the env):
`sh stress/zig-libs.sh` reads universe's repodata and rewrites pixi.toml's
zig-* lines (`--check` only compares, `--list` prints the names); run it
after each libs publish, then `pixi lock`.
Since wave 19 (W19-ZL) libs publishes the same libraries for all six
subdirs, and the stress env has all of them on every OS: a name
published everywhere goes into `[feature.stress.dependencies]`, one
published for some subdirs into their table (zig-libgnurx: Windows).
On linux and macOS the env no longer lists the conda-forge library a
zig-* package replaces (GDAL, GEOS, PROJ, protobuf, libxml2, OpenSSL,
libgit2, FreeType, FriBidi, HarfBuzz, fontconfig, the image libraries,
zstd, udunits2, MPFR, GMP, libpq, GLPK). The rows name the zig-*
package as their sysdep there too, and `arrow` takes zig-arrow by
pkg-config on every OS (no libarrow build: `LIBARROW_BINARY` and
`LIBARROW_BUILD` false on linux and macOS; `arrow:source` still builds
it). gsl, hdf5r and ncdf4 configure with gsl-config, h5cc and
nc-config only: zig-gsl 3, zig-hdf5 3 and zig-netcdf 5 ship them in
zig-libs/<triple>/bin, so conda-forge's gsl, hdf5 and libnetcdf left
the env in build 19, and with zig-imagemagick, zig-onetbb and zig-cmake
also imagemagick (magick; linux's fail-abi came from its libstdc++
Magick++), tbb-devel (RcppParallel:system-tbb takes zig-onetbb 6's
shared TBB, `TBB_LIB={zig_libs}/lib/shared`),
osx-arm64's libheif and cmake, which brought libexpat, libuv and rhash
into `<env>/lib`. Still conda-forge's on linux and macOS: rust.
On Windows the env has no conda-forge library since W19-WC
(2026-12-17): the old all-platform list (libxml2-devel, openssl,
libgit2, freetype, fribidi, libpng, libtiff, libjpeg-turbo, libwebp-base,
fontconfig, zstd) and win-64's imagemagick left after a win-64 and
win-arm64 run of g0 g3 g4 without them. magick took r-windows' static
bundle there then; since no-downloads (2026-12-19) it takes
zig-imagemagick through R's `Makevars.site` (downloads.zig). Only
libboost-headers (RPostgres) stays.

A target whose `zig-*` sysdeps (its own or its dependencies' rows', such
as s2's for sf) are missing gets the expect `?`:
the `windows=ok` expects assume them.

## Windows on ARM: the Rtools45 fallback (retired in build 14)

Through build 13 conda-forge had no win-arm64 build of gdal, hdf5,
netcdf, gsl, gmp, mpfr, glpk, nlopt, udunits2, harfbuzz or libpq
(chore-release-11 finding 26), so on Windows on ARM stress.R downloaded
CRAN's Rtools45 aarch64 "full" toolchain-libs tree (a pinned tarball,
6768), wrote closed `.pc` files for it and handed it to rzig as a
fallback tree (`-idirafter` and `-L` after every environment;
feat-winarm-gaps). libs-zig-pixi's `zig-*` packages now serve every
library the rows took from it (slice 2; b13-slice2 F2, F10) but one:
Rhtslib's `regex.h` and `-lregex`, which zig-libgnurx serves since
slice 3 (libs run 46079530353, 2026-11-27), in the stress env on both
Windows arches with zig-protobuf (protolite, RProtoBuf) and zig-libcurl
build 2 (b14-rhtslib). Build 14
removed the tree: stress.R's download and `--no-rtools-libs`, stress.yaml's
`rtools_libs` input and tarball cache, rzig's fallback tree and
`etc/r-zig.cmake`'s block for it (b14-rhtslib U3). The tree's rules,
expects and checks are recorded in feat-winarm-gaps PLAN.md (findings
83-88) and in this file's history.

What stays of Rtools' layout: a package that copies Rtools45's static
libcurl link list (Rhtslib's `Makevars.win` and `pkgconfig()`: `-lidn2
-lunistring -lssh2 -lgcrypt -lgpg-error`, and `-lnghttp2 -lpsl` when
`$(R_TOOLS_SOFT)/lib` has them) names libraries that zig-libcurl builds 0 and 1 do not
use; build 2 links all of them but `-lgcrypt -lgpg-error` (its libssh2
uses OpenSSL). rzig drops such an `-l` when no `-L` directory has it and
zig does not serve it (`windows.zig`, `rtools_curl`); the zig-libs
column lists them as `dropped`.

Runtime checks (b13-stress M-10): the smoke files of hdf5r (a dataset and
an attribute round trip), sf and terra (EPSG lookups through proj.db, a
failed read as an R error), fst (two OpenMP threads, and at most one
OpenMP DLL in the process, from `tasklist /m`) and magick (on Windows an
SVG read, checked by its size; through r-windows' bundle's librsvg, CFG
code, until no-downloads) check more than loading, on every OS.
zig links its own libc++ whatever `-L` holds (`-lc++` with a non-archive
`libc++.a` first on `-L` links, with conda-forge zig 0.17.1 and upstream
zig 0.16.0, gamma 2026-11-24; so do `-lm`, `-lws2_32`, `-lole32` and the
other MinGW names), so a package's DLL has one libc++, zig's.

## Notes and known issues

- The `expect` column is a guess until a run confirms it. Update it with
  each run's results. Each row's note dates its values and names the run
  they come from (`linux 2026-10-08:` is round 1, `linux round 2
  (2026-10-08):` round 2, later entries name their stress run or
  branch).
- The stress env is not in solve group "r": there its libraries changed the
  R envs' lock entries. So it can differ from the default env by a patch or
  build (libxml2, llvm-openmp, glib, python on 2026-10-08). Compare them
  after each re-lock: `pixi list -e default` and `pixi list -e stress`.
- 2026-10-08: the published r-zig-slim build 4 cannot share an env with
  conda-forge's libgdal-core. r-zig-slim needs `libdeflate >=1.26` (the
  version its build solved), and every libgdal-core needs `<1.26`. A conda run
  with sf, terra, lwgeom or gdalraster stops at `pixi install` and its report
  says so (class `upstream`). The tree is not affected: the lock holds
  libdeflate 1.25. Branch fix-stress-round1 pins `libdeflate <1.26` in the
  recipe's host (build 7). Since build 11 the recipe takes conda-forge's
  global pins (recipe/variants.yaml: libdeflate 1.26), the version
  conda-forge's libgdal-core is built against, and the cap is gone; the
  conda legs with sf, terra and gdalraster are ok (stress 46202789484;
  dated note, b15-docs).
- The conda env holds only the libraries of the rows the run installs: the
  selected rows and the rows among their dependencies (units and s2 for
  sf). A run's env can therefore change a package's build path: on macOS
  on 2026-10-08, s2 took abseil from the env when libprotobuf was there
  (no row names libprotobuf since the rows take zig-protobuf). The tree's
  stress env holds them all. A sysdep the stress env has no build of on
  this platform (win-arm64: pixi.toml's `[feature.stress]`) is left out of
  the conda env as well, so that it does not fail the whole solve; the
  report lists it under sysdeps missing from the env. This applies only
  when `R_ZIG_EXTRA_ENV` is the stress env (its directory is named
  `stress`); with any other libraries env every sysdep stays in. A
  `zig-*` sysdep always stays in: it comes from universe.
