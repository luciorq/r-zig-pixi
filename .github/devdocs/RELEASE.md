# Release checklist (conda, standalone, PyPI, binary repository)

The durable steps of a release on every channel. Derived from
chore-release-11/PLAN.md (build 11, run 44336177906), fix-icu-pin/PLAN.md
("a rebuilt `_8` is not universe's `_8`"), build.yaml's conda-publish
job, and b15-release (release.yaml, release-check.yaml and repo.yaml as
build 15 finished them; PLAN.md there has the decisions). Each release
still keeps its own record (a `chore-release-<N>/PLAN.md`) with the run
ids, and its user-facing notes (`chore-release-<N>/NOTES.md`, which
release.yaml puts into the GitHub Release's text when it is there).

## Channels and switches

| channel | workflow, job | switches (all unset or off between releases) | can it be undone |
|---|---|---|---|
| conda, prefix.dev `universe` | build.yaml `conda-publish` | `CONDA_PUBLISH=true`, a dispatch on main | a `_N` stays; never delete it before `_N+1` is out |
| conda, `universe`: the build tools' source packages (`r-zig-source-make`, `-zip`, `-busybox`, `-pkgconf`), only when a tool's version changes, before r-zig's lock names them | sources.yaml `publish` | `CONDA_PUBLISH=true`, a dispatch of sources.yaml on main | never delete one while a published r-zig lock names it |
| GitHub Release (standalone archives, wheels, sources) | release.yaml `github-release`, `sources`, `publish-release` | `R_ZIG_RELEASE=true`, a dispatch on main, `github=true`; `draft` | a draft can be deleted; a published release is immutable (repository setting): its tag and files never change |
| TestPyPI | release.yaml `pypi` with `pypi=testpypi` | `R_ZIG_RELEASE=true`, the `testpypi` environment's reviewer | a file name can never be uploaded again |
| PyPI | release.yaml `pypi` with `pypi=pypi`, `github=false` | `R_ZIG_RELEASE=true`, the `pypi` environment's reviewer, a published release of the tag | a file name can never be uploaded again; a release can only be yanked |
| linux binary repository (L5, experimental) | repo.yaml `publish`, `verify` | `R_ZIG_REPO_PUBLISH=true`, a dispatch on main, `publish=true` | each deploy replaces the whole GitHub Pages site |

The jobs of build.yaml, sources.yaml, release-check.yaml, repo.yaml,
stress.yaml, conda-zig.yaml, win-binary.yaml and gen-config.yaml also
run only while the repository
variable `ENABLE_HOSTED_JOBS` is `true` (the kill switch; build.yaml's
`build` job says how to toggle it). release.yaml's jobs do not read it.

One number names one content on every channel: conda `_N`, the tag
`v<R version>-N`, PyPI `<R version>.postN` (4.6.2.post15). release.yaml
checks that the tag's R version and number are the run's code's
(pixi.toml `R_VERSION`, recipe/recipe.yaml `number:`), that the run is
the dispatch whose `conda-publish` succeeded (a rehearsal draft
excepted), and that every wheel says the same version.

## Rules

- **Never delete a universe `_N` file before `_N+1` is published.** A
  `_N` rebuilt today differs from universe's (newer run-export floors, a
  different libR), and `--skip-existing` only keeps universe's copy
  while it exists: delete it first and the next publishing run uploads
  today's content under the old name.
- **One build number per publish.** Bump `build.number` in
  `recipe/recipe.yaml` once per release, never publish two contents
  under one number. Between releases `CONDA_PUBLISH`, `R_ZIG_RELEASE`
  and `R_ZIG_REPO_PUBLISH` stay unset, so a dispatch on main uploads
  nothing (a push never does).
- **All subdirs together.** One job uploads them (seven conda subdirs
  since build 19's WebAssembly: the six platforms and emscripten-wasm32,
  which the linux-64 leg builds), after every subdir's packages passed
  their tests. The same for the GitHub Release
  and PyPI: release.yaml stops unless all six platforms' files are
  there, exactly the expected set.
- **Both zigs.** conda-forge zig and upstream zig (PyPI ziglang) must
  both pass on the release code: build-r builds every leg with upstream
  zig, the zig of the standalone archives and wheels (B16-D58), and the
  `full-ci` label also runs conda-zig.yaml, conda-forge zig's gate, which
  is not optional (b16-ci/PLAN.md). conda-package builds R with upstream
  zig as well (register M-17): each package with zig-built files names
  it in `info/licenses/licenses/zig/PROVENANCE.txt` (zig's version, its
  wheel's url and sha256, zig-toolchain-core's url and hash as
  build.zig.zon names them).
- **One epoch per conda build.** scripts/conda-package.sh takes
  SOURCE_DATE_EPOCH, else the commit's time: rattler-build solves with
  `--exclude-newer` at that time, so the release dispatch solves as its
  commit did, and canonicalize-conda (zigbuild/conda/build.zig's finish
  step) writes it as every time in the packages, which are then the same
  bytes for the same payload on any host (register M-10). The same step
  fails a package whose Mach-O files name an absolute path (register
  M-13; macOS has no rattler-build relink). conda-publish refuses a
  package with zig-built files whose PROVENANCE.txt does not name
  upstream zig (M17-2).
- **The other channels take the run that published conda.** The GitHub
  Release and PyPI are made from that run's artifacts (nothing is
  rebuilt), and PyPI only from a published GitHub Release, whose
  `SHA256SUMS` must equal the run's.
- **Only records and docs between the run and the release.** release.yaml
  accepts a run whose commit is behind the dispatch's commit when only
  `.github/devdocs/` and `*.md` files changed since (the release record,
  NOTES.md, a README fix).
- **Fix forward.** Never re-tag, never replace a published release's
  file (immutable releases refuse it anyway), never delete a PyPI file:
  yank it and publish `N+1`.

## One-time setup (the user's accounts and repository settings)

1. **PyPI and TestPyPI pending trusted publishers**, on pypi.org and on
   test.pypi.org, for each name of `scripts/release-assets.py`'s
   `--names` default, the list release.yaml checks and uploads (six
   with build 15: r-zig, r-zig-compilers, r-zig-build-tools,
   r-zig-extras, r-zig-recommended, r-zig-toolchain): owner `luciorq`,
   repository `r-zig-pixi`, workflow `release.yaml`, environment `pypi`
   (pypi.org) or `testpypi` (test.pypi.org). A pending publisher does not
   reserve a name: check right before the first upload that each name is
   still free (`curl -s -o /dev/null -w '%{http_code}\n'
   https://pypi.org/pypi/<name>/json` prints 404; all twelve were free on
   2026-11-29, and on 2026-12-31). PyPI keeps one pending publisher per
   repository, owner, workflow and environment, whatever the project
   name, and at most three per account (pypi/warehouse, read
   2026-12-31: oidc/models/github.py, accounts/views.py): the six
   cannot be registered at once. Register them one at a time on
   each index: register `r-zig`, run the `pypi` job (Rehearsal 3 or
   Publish 9), which uploads r-zig's wheels and then stops at the next
   name ("Non-user identities cannot create new projects", expected);
   register that name, `gh run rerun <run id> --failed`, and so on for
   the six. Once a name has a project, its publisher is an ordinary one.
2. **GitHub environments `pypi` and `testpypi`** (Settings, Environments):
   the user as required reviewer, deployment branches `main` only. The
   `pypi` job waits for that approval on every run.
3. **Immutable releases** (Settings, General, Releases: enable release
   immutability) before the first standalone release: a published
   release's tag and files can then never change; drafts stay editable.
4. **GitHub Pages** for L5 (Settings, Pages: source "GitHub Actions"),
   before repo.yaml's first publish; its `github-pages` environment must
   allow `main`.
5. The default workflow token stays read-only: each job asks for what
   it needs.
6. **prefix.dev trusted publisher** for the `universe` channel (done):
   the channel's settings register this repository and the workflow
   build.yaml, so `conda-publish` uploads through OIDC with no stored
   token. The publisher names build.yaml: the job stays in that file.
   sources.yaml's `publish` also uploads through OIDC (b17-repro
   PLAN.md, run 48386282952).

## Before

1. The release code is on one sha: a release PR with the `full-ci`
   label (build-r full tier and the conda-zig gate; since build 16 the
   only label, b16-ci/PLAN.md), plus the
   stress gate's three dispatches on it (stress/README.md, "The release
   gate": strict legs for conda-forge's zig on both distributions,
   upstream zig, and the tree with OpenBLAS; four through build 18,
   which had a `full` variant) and the Windows on
   ARM probe (stress/README.md, "The Windows on ARM probe": R's Rust
   lines for aarch64-pc-windows-gnullvm have run on no host until it
   does, b15-langs Q3 A). Read every result table row by row, never just
   the job status. The gate's Windows legs are the full Windows stress
   every release needs since build 15: rzig's Windows link rules for
   Rust act on every package DLL (b15-langs M3).
2. The bump: `build.number` is the number after universe's newest on
   every subdir (`pixi run -e pkg conda-channel-list universe <subdir>`
   for linux-64, linux-aarch64, osx-64, osx-arm64, win-64, win-arm64,
   emscripten-wasm32). `recipe/emscripten-wasm32/recipe.yaml`'s
   `build_number` is the same number, and so is the one in r-zig-base's
   `run_constraints` line `- r-zig-slim ==${{ version }} *_N` in
   `recipe/recipe.yaml`: conda-package.sh stops otherwise.
3. `pixi lock --check` passes; the lock's sha is in the release record.
   The manifests of libraries on demand are the lock's: `pixi run
   rzig-test` fails otherwise (zigbuild/tools/zig_libs_tables.zig's
   check). After a relock that moves a zig-* package, write them again
   from the repository's root, `zig run zigbuild/tools/zig_libs_tables.zig`
   (it downloads the lock's zig-* packages into build/zig-libs-pkgs and
   reads their file lists), and commit `zigbuild/libs/manifest-*.tsv`:
   the release ships them as `R_HOME/etc/zig-libs-manifest.tsv`, so the
   libraries a user's R fetches are the ones this release was tested
   with (g36-libs-on-demand/PLAN.md).
4. The publish preflight: disk space,
   lockfile, no gitignored recipe inputs. Hosted CI publishes through
   OIDC trusted publishing, so no token is needed there; a host that
   uploads by hand needs a live prefix.dev token (401 means stop).
   Any no-go stops the release.
5. The tag is free: `gh release view v4.6.2-N` fails (no draft
   either) and `git ls-remote --tags origin v4.6.2-N` prints nothing (a
   tag with no release would become the release's commit when the draft
   is published; release.yaml stops at one that is not at the run's
   commit). The PyPI names are still free or ours (setup 1).
6. The rehearsal (below) is planned: it runs after the merge (Publish
   1) and before Publish 2.
7. In the release PR, before item 1's runs: move the CRAN snapshot date
   of the package tests (scripts/env.sh, `R_ZIG_CRAN`, a Posit Package
   Manager date) to a recent day, and run contract, pkg-parity and
   hermetic once with it (b15-rzig RV11; this line is the only record of
   when the date moves).
8. zig-toolchain-core is a release, by url and hash. The four
   `build.zig.zon` files (the root's, `zigbuild/toolchain`,
   `zigbuild/tools/rzig`, `zigbuild/conda`) name the same one, and
   the sources of it in `recipe/recipe.yaml` and
   `recipe/emscripten-wasm32/recipe.yaml` have that url, the tarball's
   sha256 and the directory `zig-pkg/<hash>`. `pixi run rzig-test`
   checks both recipes' url, hash, directory and `--system zig-pkg`.
   The recipes' builds take
   core from there (`zig build conda --cache-dir build/zig-cache/conda
   --system zig-pkg`) and never fetches it. `zig build --fork=<core
   checkout>` is for development only: no workflow, pixi task or recipe
   passes it.
9. One install through an installed R on win-64 (the delta VM): a
   conda env with the release's r-zig, r-zig-build-tools,
   r-zig-compilers and zig-cmake from the local channel (without
   r-zig-compilers zig-cc stops at once: "no zig"), then
   `install.packages("RcppParallel", type = "source")` and
   `Sys.which("cmake")` under `R CMD`. stress.R reaches zig-libs
   through `R_ZIG_EXTRA_ENV` and never sees an installed R's
   `<env>/lib/R/../../zig-libs/<triple>/bin` PATH entry; patch 0033's
   failure ("cmake was not found", build 19) showed only there
   (just-works F116, build 20).

## Publish

In this order, with nothing but records and docs landing on main in
between. R is the dispatch's run id, N the build number. A conda-only
release (builds 15 to 19 were: `.github/devdocs/README.md`, "Release
records") is steps 1 to 3, with Rehearsal 1 as its rehearsal.

1. Merge the release PR (the user). The merge's push run on main
   publishes nothing: only a dispatch does. Then the rehearsal (below),
   unless one ran for this build number after this merge; step 2 waits
   for it.
2. conda:
   `gh variable set CONDA_PUBLISH --body true`, then
   `gh workflow run build.yaml --ref main`. The job `conda-publish`
   uploads all seven subdirs, after all six `conda-package` jobs passed: it
   runs only for a dispatch on main with `CONDA_PUBLISH` set. If a
   `conda-package` job fails, nothing is uploaded: re-run the failed
   jobs. If only `conda-publish` fails, re-run it alone. When the run is
   done, `gh variable delete CONDA_PUBLISH`, success or not. The run
   also keeps the standalone archives and the toolchain groups 30 days
   and the wheels 90 (their upload sets no `retention-days`): the other
   channels take them from it. The `conda-<subdir>` artifacts last 7
   days: a re-run of `conda-publish` alone needs them.
3. `gh workflow run release-check.yaml --ref main -f tag=v4.6.2-N -f github=false -f conda=true`
   (universe on all six platforms).
4. `gh variable set R_ZIG_RELEASE --body true`
5. The draft: `gh workflow run release.yaml --ref main -f run_id=R -f tag=v4.6.2-N`
   (github=true, draft=true, pypi=none). It checks the run and the
   files, creates the draft with every archive and its `.sha256`, the
   wheels and `SHA256SUMS`, attests each archive and wheel (the files
   `SHA256SUMS` lists; not the `.sha256` files or `SHA256SUMS`), then
   adds the copyleft sources (`R-<ver>-N-sources.tar`,
   `SOURCES-MANIFEST.tsv`, both attested). The attestations are
   release.yaml's, made at this dispatch's commit, which is the run's
   (R's, the tag's) or a later one with only records and docs: verify
   with `gh attestation verify <file> -R luciorq/r-zig-pixi
   --signer-workflow luciorq/r-zig-pixi/.github/workflows/release.yaml`,
   not with `--source-ref` or the tag's `--source-digest`; the notes name
   run R and its commit (final review REL-2). The sources tar
   is written with fixed name order, owners, modes and mtimes (R's
   commit time), so the same sources give the same bytes (final review
   N15-29). Attestations made at build time (build.yaml, where the files
   are made) are to be revisited once stable releases have outside
   dependents (user, 2026-12-14; REL2-1).
6. Read the draft: `gh release view v4.6.2-N --json assets --jq '.assets | length'`
   is 6 platforms x (the base, the four add-on archives graphics,
   translations, tcltk and openblas, the recommended archive and the
   three groups, each with its `.sha256`) + 6 x the six wheels + 3
   (`SHA256SUMS`, the sources tar, `SOURCES-MANIFEST.tsv`): 147 =
   6 x 18 + 36 + 3 (also 147 through build 18, with 3 bases, 3 recommended
   archives and no add-on); the text (install,
   checksums, requirements, quarantine and Mark of the Web, source; the
   changes from NOTES.md when it was on main).
7. Publish it: `gh release edit v4.6.2-N --draft=false --latest`. This
   creates the tag at the run's commit, which starts conda-zig.yaml
   (`v*` tags) on that commit: an expected, redundant confirmation.
8. `gh workflow run release-check.yaml --ref main -f tag=v4.6.2-N` (github).
9. PyPI, once every wheel is within PyPI's file limit (Limits to
   watch): `gh workflow run release.yaml --ref main -f run_id=R -f tag=v4.6.2-N -f github=false -f pypi=pypi`,
   then approve the `pypi` environment's deployment. It uploads only the
   wheels the published release holds (SHA256SUMS compared). PyPI checks
   no dependency at upload: until r-zig's file is up, a group's pin may
   not resolve for a few minutes.
10. `gh workflow run release-check.yaml --ref main -f tag=v4.6.2-N -f github=false -f pypi=pypi`
11. `gh variable delete R_ZIG_RELEASE`
12. L5 (experimental, when in scope): `gh variable set R_ZIG_REPO_PUBLISH --body true`,
    `gh workflow run repo.yaml --ref main -f rzig_build=N -f publish=true`,
    its `verify` job (installs from the published URL on both
    platforms), then `gh variable delete R_ZIG_REPO_PUBLISH`. Before
    its first publish, libR's exports of build N against universe's
    `_13` (`readelf --dyn-syms` of lib/R/lib/libR.so, the defined
    names): the same set keeps the key `linux-<arch>-rzig1`
    (b15-release SR10 R2, F12).

A dispatch on main without `CONDA_PUBLISH` is a rehearsal of step 2:
the packages are built, tested and kept as the artifacts
`conda-<subdir>`, and `conda-publish` is skipped.

## Rehearsal

Once per build number, after the release PR merges (Publish 1) and
before the conda dispatch (Publish 2): release.yaml's publishing path
runs only on main, so this is its first real run.

1. `gh workflow run build.yaml --ref main` without `CONDA_PUBLISH`: run R0.
2. `gh variable set R_ZIG_RELEASE --body true`
3. `gh workflow run release.yaml --ref main -f run_id=R0 -f tag=v4.6.2-N -f pypi=testpypi`,
   then approve the `testpypi` environment. While a wheel is over
   PyPI's file limit (Limits to watch), `-f pypi=none` instead:
   release-assets.py then only warns about its size, the draft is made,
   and TestPyPI waits for the limit (with testpypi or pypi the size
   stops the run). A run that published nothing
   to conda is accepted only like this (a draft, pypi none or testpypi),
   and the draft's text starts with "A rehearsal, not a release".
4. Read the draft as in Publish 6;
   `gh workflow run release-check.yaml --ref main -f tag=v4.6.2-N -f github=false -f pypi=testpypi`.
5. `gh release delete v4.6.2-N --yes` (a draft has no tag), then
   `gh variable delete R_ZIG_RELEASE`.

TestPyPI keeps the rehearsal's `.postN` files (a name is never
uploaded twice, `skip-existing`), so release day goes to PyPI directly.
A second rehearsal at the same build number (after a fix) uploads
nothing new to TestPyPI: its pypi job passes over every file, and step
4's testpypi leg installs the first rehearsal's wheels, not the fixed
ones, and its `pypi-sums` job fails on each wheel whose bytes the fix
changed (TestPyPI keeps the first rehearsal's file, whose sha256
differs from the new draft's `SHA256SUMS`). The second release.yaml
run (assemble's checks and the draft) and the conda dispatch test the
fix; the fixed
wheels are tested on PyPI's day by Publish 10, or by a rehearsal at the
next build number (final review REL-3).

## After

1. universe has every package at `_N` on all seven subdirs, with
   `conda-channel-list` or the subdir's `repodata.json`. The packages
   are the outputs of `recipe/recipe.yaml`, less each output's
   `build.skip`; count them from the recipe, not from this list. Build
   13: r-zig-slim, -compilers, -build-tools, -extras, -toolchain,
   -recommended and -tcltk, seven per subdir, six on win-arm64 (no
   r-zig-tcltk there). Build 14 adds r-zig-native-tools on Windows: seven per unix subdir, eight on win-64, seven on win-arm64. Build 15
   adds r-zig-tcltk on win-arm64 (conda-forge's tk 8.6.13, b15-recipe):
   seven per unix subdir, eight on win-64 and on win-arm64. Build 16
   drops r-zig-native-tools (empty since build 15; ND-D2, B16-D78):
   seven per subdir on every platform (slim, compilers, build-tools,
   extras, toolchain, recommended, tcltk); an environment that has
   it keeps build 15's. Build 19 (one R, runtime-capabilities RC-D6):
   twelve per subdir on every platform: r-zig-base (the base, r-zig-slim's
   place), r-zig-graphics, r-zig-translations, r-zig-tcltk,
   r-zig-openblas (zig-openblas' library beside libRblas; RC-D12), r-zig
   (no file: the base and the graphics, translations and tcltk add-ons),
   r-zig-slim (no file: the base
   and graphics, the old name), compilers, build-tools, extras,
   toolchain and recommended; linux-64 has a thirteenth,
   r-zig-cross-emscripten-wasm32 (wave 19 stage 11), and the
   emscripten-wasm32 subdir has r-zig-base alone (its own recipe,
   `recipe/emscripten-wasm32/recipe.yaml`; RC-D30). The staging output
   r-zig-build is not published.
2. A fresh environment from universe only (no local channel, fresh
   caches), universe listed before conda-forge (README's `--prepend`):
   `pixi add r-zig r-zig-toolchain` (through build 18 `r-zig-slim`),
   R starts,
   `R CMD config CC` names zig-cc, a small C library builds with
   `R CMD SHLIB` and loads. release-check.yaml's `conda` leg does the
   same on all six platforms with scripts/relocate-check.R.
3. macOS packages: every Mach-O file's LC_BUILD_VERSION minos is 13.0
   (`llvm-otool -l`, or a Mach-O scan of the extracted `.conda`), as
   `__osx >=13.0` in index.json says (build 11: docs-backlog-hygiene
   PLAN.md, Q21).
4. release-check.yaml's results, row by row: per platform the github
   leg (SHA256SUMS, attestations, the OS's extractors, a non-ASCII path,
   packages built and loaded, then moved), the pypi leg and the conda
   leg; the `pypi-sums` job (each wheel `SHA256SUMS` lists is on the
   index with that sha256, and the index has no other file of those
   names at that version); the PyPI project pages list the six names at `<R>.postN`; L5:
   `available.packages(repos = "<Pages URL>/linux/linux-x86_64-rzig1/4.6")`
   from a fresh R.
5. The release record gets the run ids, the date and the build strings;
   the recipe comment on the published number is updated; open records
   that waited for "published as `_N`" are closed; README lines that
   said "not published yet" change. README's install section names the
   published build and its date (the one place that names it:
   stress/README.md and README's CI section point there), and the
   release table of `.github/devdocs/README.md` gets the row.
6. Only now may older `_N-1` files be deleted from universe, if at all.

## When a step fails

- A `conda-package` job: re-run the failed jobs; `conda-publish` alone:
  re-run it alone (`--skip-existing` passes over what a first attempt
  uploaded).
- release.yaml's `assemble`: it says why (a run that is not the
  dispatch, code changed since, a missing or extra file, a version that
  does not match); nothing was uploaded. Fix the cause and run it again.
- `github-release`: the draft may be half made. Delete it
  (`gh release delete v4.6.2-N --yes`) and run release.yaml again.
- `sources` with `not mirrored` (an upstream server down or slow, or one
  zig's TLS cannot reach; b15-release PLAN.md F27): the draft holds every
  other file; re-run the failed jobs (`sources`, and `publish-release`
  after it when draft=false). The re-run fetches every source again and
  replaces a tar or manifest a failed attempt uploaded (`--clobber`).
  Anything else: delete the draft and run release.yaml again.
- `publish-release` (draft=false): publish the draft by hand
  (`gh release edit v4.6.2-N --draft=false --latest`).
- `pypi` after some files went up: re-run that job alone; `skip-existing`
  resumes. A rehearsal run again at the same build number tests no new
  wheel on TestPyPI (Rehearsal, above). A file PyPI holds can never be replaced: if one is wrong,
  yank the release on PyPI and publish `N+1` on every channel.
- A published GitHub Release that is wrong: it cannot change (immutable);
  say so in a new release `N+1`.
- L5's `verify`: the site is live; fix and run repo.yaml again (each
  deploy replaces the whole site).

## Limits to watch

- PyPI's default file limit is 100 MiB (104,857,600 bytes): the two
  Windows `r-zig` wheels are over it since build 20 (win_amd64
  114,641,603, win_arm64 108,544,707 bytes; build 21's are larger), so
  PyPI and TestPyPI refuse them, and release-assets.py stops a run with
  `pypi=testpypi` or `pypi=pypi`. Either a smaller wheel (a build
  change) or a higher limit: PyPI raises it on request, and a project
  of a PyPI organization has 200 MiB per file. Until then the GitHub
  Release goes alone (`pypi=none`). make-wheel.py only warns above the
  limit.
- PyPI's default project size limit is 10 GiB: r-zig's six files were
  450,588,686 bytes for build 20, so about 23 builds; ask PyPI for more
  before that (no action yet).
- GitHub Release assets: 2 GiB per file; the sources tar was 810 MB on
  build 14's archives with full's (b15-release PLAN.md, F27).
- A GitHub Pages site may be at most 1 GB.
