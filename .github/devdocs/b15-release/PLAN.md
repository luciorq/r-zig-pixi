# b15-release: the standalone archives, the GitHub Release, PyPI and L5

Build 15, lane "release". Scope: b15/scope/standalone-release.md (SR1 to
SR14), W8 of b15/scope/wheel.md and RV12 of b15/scope/rzig-review.md,
with the critic's corrections (b15/scope/CRITIC.md) and the resolved
decisions (b15/DECISIONS.md, "Release"). Base: build14 head 73676a7,
lock 0b512c3435b4 (not changed here). 2026-11-29.

Nothing here publishes: every channel stays gated, and the first real
runs (the rehearsal, then the release) are the user's, in the order of
.github/devdocs/RELEASE.md. SR6 (the acceptance pass on the hosts) ran
in the Test stage (2026-11-30: "Test stage" below, R-D24 to R-D28, F25
to F41, two questions for the user); an independent review's findings
R1 to R10 were checked and fixed in the Fix stage (2026-11-30: R-D29 to
R-D38, F42 to F50); SR13 (the number bump) is the integration's.

Tags: **V** verified (command or file:line), **I** inferred, **A**
assumption.

## What is here

| file | what |
|---|---|
| `.github/workflows/release.yaml` | rewritten (SR3, SR8, W8, RV12): inputs `run_id`, `tag`, `github`, `draft`, `pypi` (none, testpypi, pypi); jobs `assemble` → `github-release` (draft, attestations) → `sources` (SR4) → `publish-release` (draft=false only); `pypi` (environment pypi or testpypi, pypa/gh-action-pypi-publish@v1.14.3) |
| `scripts/release-assets.py` | new: the release's file set checked before any upload (exact archive list per platform, each `.sha256`, one wheel per name and platform tag at `<R>.post<N>`, no build tag, at most 100 MiB, METADATA name, version and `==` pins, classifiers), and SHA256SUMS |
| `.github/workflows/release-check.yaml` | new (SR7): after a publish, on the six runners, as a user: github (curl, SHA256SUMS, `gh attestation verify`, the OS's extractors, relocate-check.R, moved), pypi or testpypi (a fresh venv, pip check, relocate-check.R `nofortran`, lane wheel's offline wheel_checks.py checks), conda (`pixi exec` from universe, relocate-check.R) |
| `scripts/relocate-check.R` | new (SR5): R's side of a relocation check, run by the R under test: R.home() under the root, `R CMD config CC`, rlA through rzig build's tier 1, rlB through a Makevars rule (make), a Fortran R CMD SHLIB, all loaded; after a move they load again and rlC builds |
| `scripts/verify-bundle.sh` | the recommended archive (SR1, SR2): its list, `.sha256`, in the two-archive check, extracted over the base alone in scenario 1 with recipe/test-recommended.R under the clean environment, removed after; scenario 5 (SR5): every archive by the OS's tools into a non-ASCII root, relocate-check.R, moved, again; Windows' member path budget |
| `.github/workflows/build-r.yaml` | the recommended step archives them (`package-recommended`); `full` is packaged, verified and uploaded too (UD6 a); base and recommended archives kept 30 days from a dispatch, 7 otherwise |
| `.github/workflows/build.yaml` | `build-full` passes `recommended: matrix.env == 'minimal' \|\| matrix.env == 'full'` (R-D29: the core `build` job's minimal leg is lane wheel's hunk) |
| `zigbuild/toolchain/mirror.zig` | new (SR4): the copyleft sources of every SOURCES file, fetched once per URL, checksummed, with SOURCES-MANIFEST.tsv |
| `zigbuild/toolchain/conda.zig` | `readSources`, the SOURCES writer's inverse, with tests on the writer's own output; the writer gives every git source its `rev:`, empty too (R-D30) |
| `zigbuild/toolchain/build.zig` | mirror.zig's tests in the `test` step (one line, and the header), and ziptime.zig's (SR11 follow-up); installBase records an env header beside R's (`lib/R/include`, the names the env's `include/` has: macOS full's libintl.h; Test stage, R-D25). Lane native owns this file (WD11): two hunks here, R-D38 |
| `build.zig` | macOS with NLS (full): the env's libintl.h into R_HOME/include, as the Windows tree carries R's own (Test stage, R-D25, F26) |
| `scripts/verify-tree.sh` | the records check lists that header among the env's files, and a macOS tree with ENABLE_NLS and no libintl.h fails (Test stage, R-D25) |
| `scripts/package-standalone.sh` | the Windows `.zip` reproducible (SR11); since the follow-up its times are set by ziptime, and the tree is never touched (CX-F5 d, R-D45) |
| `zigbuild/tools/ziptime.zig` | new (SR11 follow-up, CX-F5 d): every entry's DOS date and time in a `zip -X` archive set to one time, local headers and central directory; its tests in the toolchain build's `test` step (R-D45 to R-D48) |
| `.github/workflows/build-r.yaml`, `toolchain.yaml` | SOURCE_DATE_EPOCH, the commit's time, for every step after checkout (SR11 follow-up, R-D50); build.yaml's conda-package says why it has none (F55) |
| `.github/workflows/repo.yaml` | L5 on GitHub Pages (SR10, UD7 a): one deploy of both platforms, then `verify` from the published URL |
| `repo/README.md`, `repo/build-repo.R` | the Pages URL; repo/README.md's "Open (experimental)" |
| `.github/devdocs/RELEASE.md` | every channel: switches, rules, one-time setup, before, publish, rehearsal, after, failures, limits (SR9) |
| `.github/devdocs/README.md` | this record's row |
| `.github/devdocs/feat-standalone-toolchain/TODO.md` | dated notes on three boxes (SR9) |

README text (the standalone section, install from PyPI, the CI and L5
paragraphs) is the docs lane's to integrate: b15/lanes/release/DOCS-HANDOFF.md.

## Decisions

The user's (DECISIONS.md, implemented as defaults the user may still
override): UD1 a (conda, GitHub Release, PyPI after TestPyPI, L5
experimental), UD4/WD6 a (environments pypi and testpypi with the user
as reviewer, main only; input none/testpypi/pypi), UD5/WD7 a (mirror the
copyleft sources with a manifest), UD6 a (full bases and their
recommended archive), UD7 a (immutable releases; L5 on GitHub Pages;
Pages is the user's switch), UD8 a (no signing; document quarantine and
Mark of the Web), UD9 (measure; document R-admin's rule, no build-16
quoting item), WD1 (`<R>.post<build>`), D6 a (exact tag of
pypa/gh-action-pypi-publish).

Mine, by default (2026-11-29):

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D1 | where release.yaml's file checks live | **a stdlib Python script, scripts/release-assets.py**; inline bash in the workflow | one implementation run on real artifacts locally (F14-F16); bash cannot read wheel METADATA without unzip and a parser; the runner's python3 runs it |
| R-D2 | the PyPI jobs | **one `pypi` job, `environment: ${{ inputs.pypi }}`**; two jobs (W8) | one step list; a trusted publisher binds the environment's name, which is literally `pypi` or `testpypi` |
| R-D3 | PyPI and the GitHub Release in one dispatch | **pypi=pypi only with github=false, after the release is published, its SHA256SUMS equal to the run's**; both in one run | PyPI's files are the only irreversible upload: they go only once the release they mirror is public and checked (release-check github) |
| R-D4 | which runs may skip conda | **only a rehearsal: github=true, draft=true, pypi none or testpypi**; draft with pypi none only (SR3 point 4) | SR9's rehearsal uses TestPyPI; a rehearsal draft says so in its first line |
| R-D5 | publishing with immutable releases | **every file into a draft first; `publish-release` publishes after `sources` when draft=false** | an immutable release takes no file after it is published (UD7 a) |
| R-D6 | the sources' shape on the release | **one tar (`R-<ver>-<N>-sources.tar`) and SOURCES-MANIFEST.tsv, both attested**; one asset per source | 47 assets more on a page of 147 otherwise; one download; the manifest lists each file's URL and sha256 |
| R-D7 | how mirror.zig runs | **`zig run -OReleaseSafe zigbuild/toolchain/mirror.zig`, its tests in the toolchain build's `test` step**; a `mirror` step of that build (SR4's design) | a step would need an early return before that build's CONDA_PREFIX check, in lane native's file; `zig run` needs no env; one line in the test list |
| R-D8 | mirror.zig's downloader | **its own, fetch.zig's loop for one URL (about 40 lines), plus an http retry for checksummed URLs (F2)**; fetch.zig's `download` factored into a shared module (SR4) | lane rzig reshapes fetch.zig in this wave (RV2, RV5); factoring now would collide with it. Integration or build 16 can merge the two |
| R-D9 | what mirror.zig fetches | **every `source:` of a record whose licence names GPL, LGPL, AGPL or MPL (anywhere in the expression, a disjunction too), minus MSYS2's binary `.pkg.tar.*`; its feedstock at the recorded commit; R's tarball (one more SOURCES block, written by the workflow)**; also r-zig's own feedstock lines | the binary package is not source (its `.src.tar.*` beside it is); r-zig's own lines name this repository and a path: the release tag's source archive |
| R-D10 | relocation tests: where the archives are extracted | **verify-bundle.sh (bash) with the OS's tools, the R checks in relocate-check.R, shared with release-check.yaml**; extraction inside R (SR5) | the OS's extractors are what the README tells users (System32 tar.exe, macOS bsdtar, GNU tar), and R's untar only for Windows' `.tar.xz`, as the README says |
| R-D11 | the path CI relocates into | **non-ASCII without a space: `rzü` (Windows `rzü中`), then `movedü`**; with a space | R's own rule (critic 4, UD9): a space is not supported (F5) |
| R-D12 | the locale of the relocation runs on unix | **a UTF-8 locale (linux C.UTF-8, macOS en_US.UTF-8), the rest of `env -i` as before** | in the C locale R's own system2() stops on a non-ASCII command (F6); a shell that shows such a path has a UTF-8 locale |
| R-D13 | Windows' path budget | **150 characters under the top directory, checked per archive in scenario 5** | measured maximum 120 (F11); leaves 109 of MAX_PATH's 259 to the user's directory |
| R-D14 | release-check.yaml's channel inputs | **booleans `github`, `conda`, a choice `pypi` (none, testpypi, pypi)**; one text list | `testpypi` contains `pypi` as text |
| R-D15 | release-check's wheel leg | **relocate-check.R `install nofortran` with the venv's Rscript, then lane wheel's `scripts/wheel_checks.py` `user-library`, `finder` and `frontend` with the command line wheel-test.sh uses (a warning while the script is not in the tree)**; self-contained wheel checks; also its `rpy2` checks | the wheels have no flang (PyPI has none); the critic: reuse, do not duplicate; the offline checks only, so a third-party rpy2 release cannot fail a release check (wheel-test runs those on every commit) |
| R-D16 | which legs make a recommended archive | **every leg that builds the recommended packages (the build-r step); the release expects slim, minimal and full (release-assets.py's default)** | WD3 a builds them on every minimal leg; one rule for every flavor. The legs: build's default legs in the full tier (slim), build-full's `minimal \|\| full` (here, R-D29) and build's linux-64 minimal leg (lane wheel's hunk) |
| R-D17 | artifact retention of the bases | **30 days from a dispatch, 7 otherwise** | a release a week after its build run would find no bases (SR1); the groups keep 30 |
| R-D18 | L5's site | **one Pages deploy with both platforms, `site/linux/<key>/<x.y>/src/contrib` (binaries and PACKAGES* only), then `verify` from the published URL**; per-arch deploys | a deploy replaces the site, so both must be in it; a user's URL check closes b14-l5 F2's kind of doubt with the real host |
| R-D19 | SR11 | **reproducible now: the tree's mtimes set to the epoch (at least 1980) before zip, names sorted, `zip -X`, TZ=UTC0**; defer to build 16 (SR11's default) | six lines; tar's `--mtime` done the only way zip allows; the next `zig build` copies the touched files again (seconds) |
| R-D20 | SR14, one-line installers | **none in build 15** | two more scripts (sh and PowerShell) against the simplicity rule; `curl ... \| sh` would bypass the SHA256SUMS and attestation checks the release otherwise asks for; the archives need only tar, and pixi, conda and pip are the managed ways. Revisit if users ask |
| R-D21 | the release text | **release.yaml writes the fixed part (files, install, requirements, browser marks, verify, source) and includes `chore-release-<N>/NOTES.md` when it is on main** | the critic's split (DOC-14 writes NOTES.md) |
| R-D22 | the PyPI names release.yaml expects | **six: r-zig, r-zig-compilers, r-zig-build-tools, r-zig-extras, r-zig-recommended, r-zig-toolchain** (release-assets.py's default) | b15/lanes/wheel/PYPI-NAMES.md (lane wheel owns the list, WD1): the same six names, the same `<R>.post<N>` version and the same six platform tags as release-assets.py's table (checked 2026-11-29) |
| R-D23 | the other actions' pins | **as the repository's (major tags): attest-build-provenance@v4, upload-pages-artifact@v5, deploy-pages@v5, checkout@v7, upload/download-artifact@v7/@v8; pypa/gh-action-pypi-publish@v1.14.3 exact** | RV12/D6 a covers the publish action, the only one that was on a branch |

Test stage (2026-11-30), mine by default; R-D25 is also a menu for the
user below:

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D24 | release-assets.py's `--recommended` default | **`slim minimal full`**; `slim full` (the code before) | R-D16 and RELEASE.md's count (147) say three; with WD3 a the minimal legs run build-r's recommended step, which now archives them, so `slim full` would stop the release on "unexpected file R-<v>-minimal-<P>-recommended" (F25) |
| R-D25 | macOS full's packages with NLS cannot compile (F26), which SR2's full recommended step turns into a failing full-tier leg on both macOS runners | **(a) the env's libintl.h (libintl-devel) into R_HOME/include on macOS with NLS (build.zig), installBase records it, verify-tree checks it**; (b) full's recommended archive on linux and Windows only; (c) no full recommended archive in build 15 | (a) is what the Windows tree already does with R's own header (build.zig, the include step) and what CRAN's macOS toolchain provides; it fixes every user's NLS package on macOS full too, not only the recommended ones; measured on both macOS arches (F26). (b) and (c) ship a full macOS base on which Matrix and nlme cannot be installed from source |
| R-D26 | mirror.zig against a server zig's TLS cannot reach | **no retry after TlsInitializationFailed, six tries over http**; three over http (before); curl as a fallback | F27: the handshake fails the same way every time; over http savannah's redirector picks a mirror per request and one run met three timeouts in a row; curl would add a host tool to a Zig step |
| R-D27 | the notes' Linux requirements | **name `tar` and `xz`** (xz-utils) | F30: GNU tar runs xz for the compilers' `.tar.xz`, and minimal images lack it |
| R-D28 | base.rdx naming the builder's R user library (F28) | **recorded for the owner of the build's R runs (lanes recipe/rzig), not fixed here**; fixed here | not this lane's code (build.zig's R runs); the Test stage's own runs avoid it: an empty XDG_DATA_HOME on delta, and on omicron the user libraries the Test stage's wheel runs had made removed |

Fix stage (2026-11-30): an independent review of the lane's diff
reported R1 to R10 (one medium, nine low); each was checked against the
code (F42 to F49) and handled as below, mine by default. The review text
the lane received ends inside R10, so a finding after R10, if any, was
not seen here.

| id | review | question | options (chosen in bold) | reason |
|---|---|---|---|---|
| R-D29 | R1 | which legs of build.yaml build the recommended packages, with lane wheel's minimal (WD3 a) | **build-full here `matrix.env == 'minimal' \|\| matrix.env == 'full'`; the core `build` job's minimal leg stays lane wheel's hunk**; `full` only, the union left to integration; also copy lane wheel's core line here | the integrator takes this lane's build-full line and lane wheel's build line, no new text; either lane's build-full line alone loses one flavor's recommended archives on six platforms (assemble: `missing archive`); a copy of lane wheel's core line would be a second hunk on the same lines with other comments |
| R-D30 | R2 | a git source with no revision in SOURCES | **the writer gives every git source `rev:`, empty too; mirror.zig lists a git source with no revision as a problem**; mirror.zig guesses (a checksum-less URL ending `.git`); every checksum-less URL a problem | the round trip is then exact, with no guess (`https://github.com/o/r` has no `.git`); conda-build packages may have a URL with no checksum, which mirror.zig still takes (as feedstocks); no SOURCES of run 46319705915 has a git source, so no tree changes (F50) |
| R-D31 | R3 | archives whose SOURCES the sources job cannot read | **every archive but the recommended ones must extract (tar or unzip status 0) and hold at least one SOURCES; the recommended ones are skipped**; tolerate tar's "not found" only | the recommended archives have none by design (package-standalone.sh's recommended mode archives the packages' library alone), their source is R's tarball (`src/library/Recommended`), which the job mirrors; tar's "not found" and a damaged archive share exit status 2 |
| R-D32 | R4 | a re-run of `sources` after a partial upload | **`gh release upload --clobber`**; delete the two names first | the target is still a draft (publish-release needs sources), where replacing is allowed; one flag |
| R-D33 | R5 | URLs mirror.zig cannot name a file for | **a problem each (`names no file`; a file name two other URLs took), the run goes on and exits 1**; the error returns | the header's contract: everything not mirrored is listed, then status 1 |
| R-D34 | R6 | release-check's Windows paths in clean_r's PATH | **`T`, RUNNER_TEMP as bash's path (`cygpath -u` on Windows), written into clean.sh; the extract and PyPI steps root their trees and the venv there**; leave RUNNER_TEMP | GitHub's RUNNER_TEMP is `D:\a\_temp`, and its drive colon splits clean_r's `:`-separated PATH; verify-bundle.sh's scenario 5 uses MSYS paths for the same check (F47) |
| R-D35 | R7 | the PyPI leg's PATH on linux and macOS | **the comment corrected: PATH is /usr/bin:/bin alone (rzig finds zig through Renviron.site's ZIG_BIN), Windows the venv's Scripts first**; prepend the venv's bin on unix | the run the Test stage passed (F38) and the stricter case: with the venv's python3 on PATH, rzig's `python3 -m ziglang` fallback would hide a broken ZIG_BIN |
| R-D36 | R8 | attestation coverage in the notes and RELEASE.md | **the text says what is attested: each archive and wheel (the files SHA256SUMS lists), the sources tar and SOURCES-MANIFEST.tsv; the `.sha256` files and SHA256SUMS are checksums**; attest those too | SHA256SUMS's entries are attested one by one; attesting a checksum of attested files adds nothing |
| R-D37 | R9 | where RELEASE.md's one-time setup finds the PyPI names | **`scripts/release-assets.py`'s `--names` default (what release.yaml checks and uploads), the six named beside it**; the wheel lane's scratch file | the checklist must not point outside the repository |
| R-D38 | R10 | this lane's two hunks in zigbuild/toolchain/build.zig, lane native's file (WD11) | **keep both, recorded here and in INTEGRATION.md: mirror.zig's line in the test list (the critic's order for that file names SR4) and installBase's unix `lib/R/include` row (R-D25)**; move them to lane native | the row is part of R-D25: without it verify-tree fails on the copied libintl.h (`from the env, no file: line`, scripts/verify-tree.sh's records check); W11's reason below is corrected: it is not taken because no stage of this lane took new features, not because of the file's owner |

### Questions for the user from the Test stage (★ is implemented or proposed)

**Q1. macOS full and libintl.h (R-D25, F26).**
(a) ★ keep the fix: the env's libintl.h (libintl-devel, LGPL-2.1, the
header of the libintl.8.dylib the tree already ships) in R_HOME/include
on macOS with NLS, recorded in share/licenses/SOURCES and checked by
verify-tree; full's recommended archive on all six platforms.
(b) drop it: full's recommended archive on linux and Windows only
(build-full's `recommended`, release-assets.py and the notes get a
macOS exception); macOS full cannot compile Matrix, nlme, foreign, rpart
or cluster from source.
(c) drop it and full's recommended archive on every platform in build
15.

**Q2. An R user library on the build host ends up in base.rdx (F28, F40).**
(a) ★ in build 15: build.zig runs its R steps with `R_LIBS_USER=NULL`
(the lane that owns those runs, recipe or rzig), so a host where a
wheel's R created its user library builds the same tree.
(b) document "no r-zig user library on a build host" now; fix in build 16.
(c) leave it: CI runners start empty.

## SR10: L5's second design review

| # | question | answer | evidence |
|---|---|---|---|
| R1 | hosting | GitHub Pages (UD7 a): implemented in repo.yaml, never run; Pages is the user's switch | F17 (the layout served under a sub-path installs) |
| R2 | key | keep `linux-<arch>-rzig1` | F12: libR exports identical, build 13 against this tree; check build 15's final libR again before the first publish |
| R3 | list | the 14 rows (16 packages) for the first publish | unchanged (experimental) |
| R4 | cadence | a dispatch per release (RELEASE.md Publish 12) and by hand; no schedule | a schedule needs a gate that works without inputs |
| R5 | xml2 carries ICU | keep (U7) | unchanged |
| R6 | label | still experimental in build 15 | first publish |
| R7 | macOS and Windows binaries | not in build 15 | unchanged |
| R8 | a deploy holds one R x.y | open: a run for a new x.y drops the old x.y until the site is assembled from both | repo/README.md "Open (experimental)" |
| R9 | b14-l5's "Not verified" | listed in repo/README.md's "Open": another OpenMP runtime already loaded, Python `-S`, rpy2 3.5 and `pip install -e` | the critic, section 2.4 |

The first publish needs a published build of at least 14 on universe;
`_14` was not there on 2026-11-29 (F20).

## Findings

| id | tag | finding and evidence |
|---|---|---|
| F1 | V | **The Windows archives' `.sha256` files say `<hash> *<name>`** (sha256sum's binary mode, MSYS's on Windows): all twelve Windows ones of run 46319705915. `sha256sum -c` takes both; release-assets.py first rejected them (its harness run), now accepts the `*` |
| F2 | V | **zig 0.17.1's TLS client cannot reach download.savannah.gnu.org**: `TlsInitializationFailed`, three tries (the server: TLS 1.2, ECDHE-ECDSA-AES256-GCM-SHA384, P-384; curl succeeds); its http URL redirects to a mirror and works. mirror.zig retries a checksummed https URL over http (freetype-2.14.3.tar.gz, sha256 checked) |
| F3 | V | **zig 0.17.1's std.http.Client panics** (`client.now.?`, std/http/Client.zig:352) when an http URL redirects to https and no request had loaded the CA bundle. mirror.zig loads it before the first request |
| F4 | V | **The mirror on run 46319705915's six platforms**: 49 SOURCES files, 47 copyleft sources, 806,650,421 bytes, every checksum verified; largest gcc-16.2.0 (193 MB), gcc-15.3.0 (179 MB), msys2-runtime's source (129 MB), MSYS2 gcc's source (107 MB), R (40 MB). With ND-D1 a the m2 sources (about 300 MB) leave the archives. Licences: 15 GPL-3.0-or-later, 13 LGPL-2.1-or-later, 4 GPL-3.0-only WITH GCC-exception-3.1 and others (delta, ~/rz/b15-release-mirror2.log) |
| F5 | V | **A space in the install path (UD9)**: R starts and installs an R-only package; `R CMD config CC` and `R CMD INSTALL` of a C package fail at Makeconf line 10, `include $(R_SHARE_DIR)/make/vars.mk`, whose comment in R's own Makeconf is "This fails if it contains spaces, or if it is quoted". linux-64 (delta, `r z ü`) and osx-arm64 (omicron). R-admin's rule, documented; no build-16 item |
| F6 | V | **The C locale and a non-ASCII path**: R's system2() stops with "unable to translate ... to UTF-8" (delta, `env -i` without LANG). With LANG=C.UTF-8 it runs (scenario 5) |
| F7 | V | **Scenario 5 and relocate-check.R pass**: delta linux-64 slim, full and minimal through verify-package, both passes (`rzü` to `movedü`; GNU tar); omicron osx-arm64 on run 46319705915's archives (bsdtar, `rzü`, moved); kappa win-64 on its archives (System32 tar.exe for the zips, R's untar for the `.tar.xz`, `rzü中` then `movedü中`) |
| F8 | V | **kappa's C: makes 8.3 names**, so R's paths there are short ones (`R CMD config CC`: `C:/Users/admin/RZD899~1/RZ8B89~1/R-46~1.2-Z/.../gcc.exe`) and make never sees the non-ASCII name. A volume without 8.3 names is not verified (UD9's VHDX needs the user's yes) |
| F9 | V | **macOS quarantine** (omicron, macOS 26): `/usr/bin/tar` copies a quarantined archive's attribute to every file (`0283;...`); the quarantined R blocks at exec over ssh (no dialog possible; `spctl --assess`: rejected); `xattr -dr com.apple.quarantine R-4.6.2-zig` before the first run lets it run at once; after a blocked run, removing the attribute did not unblock it within 40 s |
| F10 | V | **Windows Mark of the Web** (kappa, Windows 11 22H2, 22621): a zip with Zone.Identifier ZoneId=3: neither System32's tar.exe nor PowerShell 5.1's Expand-Archive copies it to R.exe; Rscript runs from ssh; `Unblock-File` removes the zip's mark. Explorer's extractor (which copies it) not tested here: the Test stage |
| F11 | V | **The longest member path** under `R-4.6.2-zig/`: 120 characters (the extras zip's cmake module, the compilers `.tar.xz`'s mingw `.def`), bases 81, build tools 92 (run 46319705915) |
| F12 | V | **libR's exports did not change**: 1258 defined dynamic symbols in universe's `_13` libR.so and in this tree's (build 14 base), no difference (`readelf --dyn-syms`, delta) |
| F13 | V | **Wheels `.post14` to `.post15`** (fixtures of run 46319705915's linux-64 wheels): `pip install -U r-zig-toolchain` and `uv pip install --upgrade r-zig-toolchain` move all four together, `pip check` clean, R runs; `pip install -U r-zig` alone breaks the groups' `==` pins (pip says so; `pip check` exits 1): the README's rule is to upgrade r-zig-toolchain |
| F14 | V | **twine 7.0.0 `check --strict`** passes on the 24 fixture wheels; their classifiers are in trove-classifiers 2026.9.21.13 |
| F15 | V | **release-assets.py**, 17 cases on run 46319705915's files as a `v4.6.2-14` release: the real set passes (30 archives, 24 wheels, SHA256SUMS of 54 lines that `sha256sum -c` verifies); each of 16 doctored sets fails with its reason (archive missing, extra file, no or wrong `.sha256`, tag's R or build not the checkout's, a build-tagged wheel, two wheels of a name, a missing wheel, an old version, a wrong pin, an unknown classifier, a wheel over 100 MiB, an unknown name, the six names, the full flavor) |
| F16 | V | **release.yaml's assemble checks**, 22 cases against a fake gh (scratch harness): release, rehearsals, conda skipped, pypi ordering, docs-only commits since the run, code changed, not an ancestor, published or draft release, tag elsewhere, push run, branch, workflow, failed run, existing release, bad inputs: each as designed |
| F17 | V | **The Pages layout**: repo.yaml's site step on a two-platform artifact tree keeps only binaries and PACKAGES*; served under `/r-zig-pixi/linux/linux-x86_64-rzig1/4.6`, `install.packages()` of a binary from it with universe's `_13` R works |
| F18 | V | **The reproducible zip**: the same tree zipped after other mtimes and under another TZ gives identical bytes and the members of run 46319705915's zip (delta, conda-forge's zip). MSYS's zip on Windows: CI only |
| F19 | V | The critic's wrong claim 2 holds: release.yaml's old regex skipped a build-tagged wheel; release-assets.py reports it (F15) |
| F20 | V | `r-zig-slim ==4.6.2 *_14` is not on universe (2026-11-29, 22:3x): L5's first build and the conda leg of release-check wait for a published build |
| F21 | V | **SR1/SR2 on delta**: `package-recommended` for slim and full (24,977,249 and 24,981,659 bytes, 681 files), verify-package passes with them (test-recommended.R under `env -i`: 15 loaded), full's tcltk check passes (`tcltk OK`) |
| F22 | V | All twelve PyPI and TestPyPI names were free (404) on 2026-11-29 |
| F23 | V | actionlint with shellcheck: no finding on any workflow; `shellcheck -S warning` on verify-bundle.sh and package-standalone.sh: the same 2 and 1 findings as the base |
| F24 | V | `pixi run toolchain-test` passes with conda-forge zig and with upstream zig (`ZIG_BIN=$(pixi run fetch-zig)`), its `test` step now 10 runs (mirror.zig's added; `--summary all`); `zig fmt --check zigbuild/toolchain/` clean; relocate-check.R's `nofortran` mode and its usage error checked on delta |

Test stage (2026-11-30, lock 0b512c3435b4):

| id | tag | finding and evidence |
|---|---|---|
| F25 | V | **release-assets.py's `--recommended` default was `slim full`**, while R-D16, RELEASE.md's count (147) and INTEGRATION.md say slim, minimal and full. With WD3 a the minimal legs run build-r's recommended step, which archives them, and `slim full` then reports `unexpected file R-4.6.2-minimal-<P>-recommended.<ext>` (5 of 5 left in the harness's set): fixed (R-D24). The default set, 54 archives and 36 wheels (full, minimal's and full's recommended archives, r-zig-extras and r-zig-recommended fixtures), passes with SHA256SUMS of 90 lines that `sha256sum -c` verifies; one minimal recommended archive removed fails (delta, harness-assets.sh) |
| F26 | V | **macOS full: packages with NLS do not compile.** Rconfig.h has `#define ENABLE_NLS 1` and lib/ has libintl.8.dylib, but R_HOME/include has no libintl.h and Makeconf's CPPFLAGS is empty, so `pixi run -e full recommended` fails on osx-arm64: `./foreign.h:34:10: fatal error: 'libintl.h' file not found` (foreign, rpart, Matrix, nlme, cluster; 7 of 16 steps). linux has glibc's header; Windows' full has R's own in R_HOME/include (build.zig's include step). SR2's `recommended: matrix.env == 'full'` would fail both macOS full-tier legs, and users could not install Matrix or nlme from source on macOS full. Experiment: the env's libintl.h (libintl-devel 0.25.1, the libintl.8.dylib's) placed beside R's headers: 15 of 15 build, load and compute; foreign.so and rpart.so leave `libintl_dgettext` undefined with no libintl load command (`-undefined dynamic_lookup`), resolved from the libintl.8.dylib libR loads. The fix (R-D25) on osx-arm64 and osx-64: full builds, verify-tree passes (480 records, libintl-devel's licence texts; without the header the new check fails), recommended, verify-recommended, package-recommended and verify-package (both passes, the recommended archive, scenario 5, Tcl/Tk) pass. linux: the trees' SOURCES keep the same file, package and source lines (F37) |
| F27 | V | **mirror.zig and download.savannah.gnu.org**: zig 0.17.1's TLS fails there and on download-mirror.savannah.gnu.org (TlsInitializationFailed, every try); mirrors.kernel.org/nongnu has another layout (404). Over http savannah's redirector picks a mirror per request: in one harness run three http tries timed out (`error: 1 source(s) not mirrored`), in five probes the http fallback worked, once after two timeouts. curl from delta: https 1.3 s, http 15.5 s (other mirrors). With R-D26 (no retry after a failed handshake, six http tries) the sources step passes: 70 SOURCES files (the full and recommended archives added), 49 copyleft sources, 810,084,329 bytes, every checksum verified, the tar and SOURCES-MANIFEST.tsv; a re-run downloads nothing (delta) |
| F28 | V | **base.rdx stores the builder's R user library.** R's build serializes `.libPaths()`'s closure into base.rdx; with `~/.local/share/R/<platform>-zig/4.6` present at build time, `.lib.loc` there is that path and `"library"`, and verify-tree fails with `lib/R/library/base/R/base.rdx ... names the build machine` (delta: default, full, minimal; omicron osx-64). The r-zig wheel's R creates that directory at its first start (make-wheel.py's Rprofile addition, by design), so running a wheel on a host and then building R there leaks the path (delta's dated 22:46 on 2026-11-29; omicron's two were the Test stage's own wheel runs, removed). The same tree built with an empty XDG_DATA_HOME: verify-tree passes, `.lib.loc` is `"library"` (delta, all three flavors). Not this lane's code (R-D28); a candidate fix: the build's R runs with `R_LIBS_USER=NULL` |
| F29 | V | **SR6, docker on delta, this tree's linux-64 slim, its recommended archive and the groups**, extracted by the image's tar into `/w/rzü` under `env -i` with the image's UTF-8 locale: centos 7 (glibc 2.17, en_US.utf8), rocky 8.10, ubuntu 20.04, 22.04 and 24.04, debian 12, fedora 45, opensuse leap 15.6, arch: R starts, `capabilities()`, relocate-check.R (C through rzig build, a Makevars rule through make, Fortran), a C++ package (string, vector, an exception), test-recommended.R (15), the move: all pass, 18 to 31 s each. alpine 3.20 (musl): `.../bin/exec/R: not found` (no glibc loader), as documented. linux-aarch64 (run 46319705915's archives) under qemu: ubuntu 24.04, rocky 8.10, debian 12 pass |
| F30 | V | **xz and tar in minimal images**: debian 12, ubuntu 20.04 to 24.04 and rocky 8 have no `xz`, so GNU tar cannot unpack the compilers' `.tar.xz`; opensuse/leap has no tar. The notes and the docs handoff now name xz (R-D27) |
| F31 | V | Under qemu-user (arm64 on delta) the image's GNU tar failed some mkdirs with "Invalid argument"; the same archives extract natively. A qemu artifact; the arm64 runs used a host-extracted copy |
| F32 | V | `check-wheel-contents` on the 24 fixtures: warnings only, W002 (byte-identical copies: COPYING, Rscript, zoneinfo), W007/W008 (r-zig-toolchain; r-zig-compilers on macOS and Windows carry no files), W010 (data only); no error, exit 1 since warnings fail by default. `twine check --strict` (release.yaml's) passes on all 36 wheels of the default set |
| F33 | V | The GitHub API gives what assemble parses: `compare/18df265...e999d92` is `ahead` with 50 files, the reverse `behind`; run 45381914199's path, event, branch and conclusion; build.yaml's job is named `conda-publish` (:386). Every action ref of the changed workflows exists; attest-build-provenance@v4 takes `subject-checksums`; pypa/gh-action-pypi-publish v1.14.3 is the newest v1 release (2026-10-20) |
| F34 | V | **Explorer's extractor** (kappa, Shell.Application CopyHere, Windows 11 22H2): from a zip with ZoneId=3 every file gets the mark (R.exe and the DLLs: `ZoneId=3 ReferrerUrl=<the zip>`); after `Unblock-File` on the zip, none. Rscript runs from ssh either way (SmartScreen asks only for interactive starts). With F10: tar.exe and Expand-Archive copy no mark |
| F35 | V | **SR8 upgrade**, `.post14` to `.post15` fixtures of run 46319705915: win-64 (kappa), osx-arm64 and osx-64 (omicron, an x86_64 Python under Rosetta): `pip install -U r-zig-toolchain` and `uv pip install --upgrade r-zig-toolchain` move all four, pip check and uv pip check clean, R runs; `pip install -U r-zig` alone breaks the pins (pip check says so), as on linux (F13) |
| F36 | V | **SR11 on delta** (Info-ZIP 3.0, the zip branch's commands): the same tree zipped after every mtime changed and under TZ=Asia/Tokyo gives the same bytes; every member has one DOS time and no extra field; an epoch of 0 becomes 1980-01-01 |
| F37 | V | linux trees of the fixed build against the first: SOURCES differs only in `changed:` sha256 lines of files conda rewrote with each env's own prefix (the two checkouts' envs differ), the file, package and source lines are identical (slim 74, full 484, minimal 23 files), and include/ has no libintl.h |
| F38 | V | **release-check's legs on delta** from the workflow's own steps: github (curl shim for the release URLs, SHA256SUMS of the default set, `/usr/bin/tar`, relocate-check in `rzü`, moved), pypi (the linux-64 fixtures through PIP_FIND_LINKS: pip check, `R --version`, relocate-check nofortran; with the wheel lane's wheel_checks.py: user-library and finder pass, frontend fails on these pre-W1 wheels at `-lpcre2-8`, the LIBS that WD5 a removes), conda for real (universe's `_13`: relocate-check install in that env). `gh attestation verify`: CI only |
| F39 | V | **L5 into the standalone R (SR6's cross-channel case).** universe's `_13`: build-repo.R refuses every compiled binary (`rpath other than $ORIGIN ... rzig before build 14 ignores R_ZIG_ENV_RPATH`), as designed. With this tree's own conda packages (`pixi run -e pkg conda-package`, the fixed tree: 7 linux-64 packages `_14`, rattler-build's tests included, 898 s) as a local channel: build-repo.R builds 16 of 16; install-test.R passes 14 of 14 smokes with that `_14` R and with this tree's standalone slim R (the base archive alone, `env -i`), whose bundled libraries load from R's own lib/ (delta) |
| F40 | V | **F28 on Windows too**: kappa's default `verify-tree` names `C:/Users/admin/AppData/Local/R/win-64-zig/4.6` in base.rdx; that directory dates from 23:02 on 2026-11-29 (another lane's wheel test), before this stage's kappa runs. kappa's first `package-toolchain` failed on `cannot open file '...\zig\include\popcntintrin.h': permission denied` in the freshly installed env (busybox's compile); the retry passed (a transient lock on a new file, I) |
| F41 | V | **SR11 on Windows** (kappa, MSYS's zip through package-standalone.sh): the recommended, build-tools and extras zips packaged again, the toolchain tree installed afresh (new mtimes), have the same sha256; the base zip of one tree twice has the same sha256 (`bash scripts/package-standalone.sh` alone). The `package` task itself gives another base zip each time: on Windows every `pixi run build` runs R's base packages again (methods' "initializing class and method definitions" in each log, the first time before any zip had touched dist/slim), where linux and macOS reuse the cache, and 54 of 2,170 members differ (DESCRIPTION's `Built:`, Meta/package.rds, R.dll, R.exe, ...). The zip is reproducible; a rebuilt Windows base is not. The rebuild is the build's (I: pre-existing, not this lane's change) |

Fix stage (2026-11-30, lock 0b512c3435b4): the review's findings
checked against the code. All ten hold; the evidence is the base of
this stage's edits (line numbers before them).

| id | tag | finding and evidence |
|---|---|---|
| F42 | V | **R1, build.yaml's build-full `recommended`.** This tree passed `matrix.env == 'full'` (build.yaml:245), lane wheel's tree `matrix.env == 'minimal'` on the same line (wt/b15-wheel build.yaml:244), and release-assets.py's default expects a recommended archive for slim, minimal and full (:213). Either line alone stops assemble (`missing archive`). This tree's make-wheel.py makes four names (scripts/make-wheel.py:92-94), so this tree alone fails assemble anyway (12 wheels missing): the release needs both lanes. Fixed: R-D29 |
| F43 | V | **R2, a git source with no revision.** writeUpstream wrote ` rev:` only when non-empty (conda.zig:350-351), readSources read a one-word `source:` back as a URL with no checksum, and mirror.zig fetched it and took any content (mirror.zig:228-230). recipeSources gives an empty rev for a `git:` source pinned by a branch only. Fixed: R-D30; conda.zig's two writer tests cover it, mirror.zig's new test the problem |
| F44 | V | **R3, the sources job's extraction.** `tar ... 2> /dev/null \|\| true` (release.yaml:389-390) and `unzip ... \|\| [ $? = 11 ]` let a damaged archive, or one whose SOURCES moved, drop out of the mirror with no error. The real recommended archives have no SOURCES (package-standalone.sh's recommended mode archives R's library only; the Test stage's real linux-64 recommended archives gave none, logs/test-stage/delta/rel). Fixed: R-D31 |
| F45 | V | **R4, `gh release upload` without `--clobber`** (release.yaml:419): a re-run after a partial upload stops on the asset name the first attempt left, while RELEASE.md said to re-run. Fixed: R-D32 |
| F46 | V | **R5, mirror.zig's error returns.** plan() returned error.BadUrl (no `/`, or a URL ending in `/`; mirror.zig:146-147) and error.FileNameTaken (:167), ending the run with a Zig error trace instead of the header's list of problems and status 1. Fixed: R-D33. Side effect: a record whose only sources are listed problems no longer also gets `no source recorded` |
| F47 | V | **R6, release-check's Windows PATH.** GitHub gives RUNNER_TEMP in Windows form (`D:\a\_temp`), which Git Bash keeps; the extract step's root and the PyPI step's venv were built from it (release-check.yaml:135, :149, :160), so clean_r's `PATH="$bin:/c/Windows/System32"` held a drive colon in a `:`-separated list. On kappa (Git for Windows' bash 5.2.37, the shell of `shell: bash` there, RUNNER_TEMP `C:\Users\admin\rz-b15-release\tmp`) a native program started by clean_r with the old bin sees PATH `C` ; `C:\Users\...\movedü中\...\bin\x64` ; `C:\Windows\System32`: MSYS splits at the drive colon and the rest resolves against the current drive, so R's bin\x64 is there only because the current drive is the same (on a runner, `D`). With `T` (`/c/Users/...`): exactly R's bin\x64 and System32. Fixed: R-D34 |
| F48 | V | **R7, R8, R9: records that said more than the code.** release-check's PyPI leg said the venv's Rscript directory was first on PATH (release-check.yaml:168), but on unix clean_r sets PATH=/usr/bin:/bin (:101); the notes offered `gh attestation verify` for "any file" (release.yaml:336) and RELEASE.md said "attests each" (:126), but the `.sha256` files and SHA256SUMS are not attested (`subject-checksums: release/SHA256SUMS`, :248); RELEASE.md's one-time setup named a scratch file outside the repository (:63). Fixed: R-D35 to R-D37; DOCS-HANDOFF.md's attestation sentence too |
| F49 | V | **R10, file ownership.** zigbuild/toolchain/build.zig is lane native's (DECISIONS.md WD11); this lane has two hunks there (the test list, installBase's unix list), while this record gave that ownership as the reason for not taking W11. Kept, with the reason (R-D38); W11's note corrected |
| F50 | V | **The Fix stage on delta** (run 46319705915's set as v4.6.2-14, full and the recommended archives copies of slim's): the strict sources step extracts 36 archives (the 18 recommended skipped) into 55 SOURCES files, 577 `source:` lines, none a git source and none a one-word URL, so R-D30's writer change alters no tree; mirror.zig -n plans 47 sources with no problem, the Test stage's manifest less readline's two (full's real linux-64 SOURCES there); each negative case stops the step: a base without SOURCES (tar: Not found, status 2), a truncated tar.gz (Unexpected EOF), a zip without SOURCES (unzip status 11), a bad .tar.xz (status 2); a recommended archive alone is skipped; the fake gh records `release upload ... --clobber` |

## Tests (where and what)

Logs, the mirror's SOURCES-MANIFEST.tsv and the scratch harnesses:
b15/lanes/release/logs/ (the shared scratch on gamma).

| host | what | result |
|---|---|---|
| delta | unit tests: `zig test` mirror.zig (20) and conda.zig (17); `pixi run toolchain-test` | pass |
| delta | build default, full and minimal; `recommended`, `verify-recommended`, `package-recommended` (default, full); `verify-package` (both passes, scenario 5) for all three | pass (F21, F7) |
| delta | mirror dry run and full run on run 46319705915's 49 SOURCES | pass after F2, F3 (F4) |
| delta | release-assets.py cases, twine, SHA256SUMS | pass (F14, F15) |
| gamma | release.yaml assemble step with a fake gh; the notes rendered | pass (F16) |
| delta | actionlint + shellcheck | clean (F23) |
| delta | space measurement | F5 |
| delta | Pages prototype; libR exports; wheel upgrade with pip and uv; reproducible zip | F17, F12, F13, F18 |
| omicron | relocate-check.R on osx-arm64 archives; a space; quarantine | F7, F5, F9 |
| kappa | relocate-check.R on win-64 archives; 8.3; Mark of the Web | F7, F8, F10 |

## Test stage (2026-11-30): what ran where

Every run used lock 0b512c3435b4 (unchanged). delta, omicron and
kappa ran this worktree; kappa's copy predates the Test stage's edits
(R-D24 to R-D27) but for verify-tree.sh, copied before its full and
clean runs; none of the others reaches a Windows code path (build.zig's
edit is in installStaticTree, after `buildWindows`'s return;
installBase's is in its unix list). CI only: linux-aarch64 and
win-arm64 builds, and the first real runs of release.yaml (with
attestations, TestPyPI), release-check.yaml and repo.yaml (Pages).
Logs and harnesses: b15/lanes/release/logs/test-stage/.

| host | command | result |
|---|---|---|
| delta | `actionlint` (with shellcheck) on every workflow; `bash -n` and `shellcheck -S warning` on verify-bundle.sh, package-standalone.sh, verify-tree.sh; `py_compile` release-assets.py; `zig fmt --check` build.zig zigbuild/toolchain/ | clean; shellcheck's findings the base's (2, 1, 4 before and after) |
| delta | `pixi run toolchain-test`, conda-forge zig and upstream zig (`ZIG_BIN=$(pixi run fetch-zig)`), before and after R-D25/R-D26; `zig test mirror.zig` (20) | pass |
| delta | `package-toolchain`, `verify-toolchain` | pass |
| delta | default, full, minimal: `build`, `recommended-test`, `recommended`, `verify-recommended`, `package-recommended`, `verify-package` (both passes: the recommended archive over the base, scenario 5 in `rzü`, moved; full's Tcl/Tk) | pass |
| delta | `verify-tree`, default, full, minimal | fail: base.rdx names `~/.local/share/R/linux-64-zig/4.6` (F28, the host's); with an empty XDG_DATA_HOME (and R-D25's edits): pass, `.lib.loc` "library"; SOURCES as before (F37) |
| delta | release-assets.py: the 17 cases; the default set; twine 7.0.0 `check --strict`; check-wheel-contents | 17 as designed; default set passes (54 archives, 36 wheels, 90 SHA256SUMS lines, `sha256sum -c` OK) after R-D24 (F25); twine PASSED (24, 36); F32 |
| delta | release.yaml's assemble step against the fake gh (22 cases) | 22 as designed |
| delta | release.yaml's run blocks end to end with a fake gh: download (108 files, 36 wheels), the set check with the workflow's pins, SHA256SUMS against a published release's (equal, then doctored), the draft (145 files; notes, rehearsal line), sources (70 SOURCES files, mirror.zig, the tar), a re-run | pass after R-D26 (F27): 49 sources, 810,084,329 bytes, every checksum; the re-run downloads nothing |
| delta | release-check.yaml's steps: github (v4.6.2-14 set, curl shim), pypi (linux-64 fixtures; then with lane wheel's wheel_checks.py), conda (universe `_13`, for real) | pass (F38); wheel_checks.py's frontend fails on pre-W1 wheels (`-lpcre2-8`) |
| delta | SR10: repo.yaml's site step and a sub-path server, `install.packages()` with `_13`'s R; libR exports `_13` against this tree; `_14` on universe | install OK; 1258 = 1258, no difference; `_14` not there (2026-11-30T05:03Z) |
| delta | SR11: the zip branch's commands twice (mtimes changed, TZ=Asia/Tokyo), Info-ZIP 3.0 | identical bytes (F36) |
| delta | conda-package of the fixed tree; L5 with it into the conda R and into the standalone slim R | pass (F39) |
| delta (docker) | SR6: linux-64 slim + recommended + groups in nine glibc images and alpine | nine pass, alpine fails as documented (F29, F30) |
| delta (docker linux/arm64, qemu) | SR5/SR6: run 46319705915's linux-aarch64 slim and groups in ubuntu 24.04, rocky 8, debian 12: relocate-check, C++ package, the move | pass (F29, F31) |
| omicron (osx-arm64) | `toolchain-test` both zigs; `package-toolchain` (zig's lazy packages seeded from another lane's cache: LuLu holds this env's zig's fetch); `verify-toolchain` | pass |
| omicron (osx-arm64) | default, minimal: `build`, `verify-tree`, `recommended*`, `verify-package` (both passes, recommended archive, scenario 5 with bsdtar) | pass |
| omicron (osx-arm64) | full: `recommended` | fail (F26), then with R-D25: `build`, `verify-tree`, `recommended`, `verify-recommended`, `package-recommended`, `verify-package` pass; the guard fails a tree without the header |
| omicron (osx-arm64) | SR8 upgrade with pip and uv; SR6 quarantine on this tree's archive | pass (F35); F9 again: 2,226 marked entries, Gatekeeper rejects, `xattr -dr` first: R runs |
| omicron-rosetta (osx-64) | `package-toolchain`, `verify-toolchain`; default: `build`, `recommended*`, `verify-package` (scenario 5) | pass |
| omicron-rosetta (osx-64) | default `verify-tree` | fail F28 (the Test stage's own wheel run had made the user library); removed, a clean rebuild: pass |
| omicron-rosetta (osx-64) | full with R-D25: `build`, `verify-tree`, `recommended*`, `verify-package` | pass (verify-tree: the libintl.h record; verify-package: both passes, the recommended archive, scenario 5, Tcl/Tk) |
| omicron-rosetta (osx-64) | SR8 upgrade, an x86_64 Python | pass (F35) |
| kappa (win-64) | SR8 upgrade with pip and uv; SR6 Explorer's extractor and Unblock-File | pass (F35); F34 |
| kappa (win-64, heavy lock) | `toolchain-test` both zigs; `package-toolchain` (first try: a transient "permission denied" opening a header of the freshly installed env, retried: pass); `verify-toolchain` | pass |
| kappa (win-64, heavy lock) | default and full: `build`, `recommended-test`, `recommended`, `verify-recommended`, `package-recommended`, `verify-package` (both passes; the recommended archive over the base; scenario 5: System32 tar.exe for the zips, R's untar for the `.tar.xz`, `rzü中` then `movedü中`, 8.3 names enabled on C:, longest members 81, 82, 120, 92 and 120 characters; full's Tcl/Tk from R_HOME/Tcl) | pass |
| kappa (win-64, heavy lock) | `verify-tree`, default and full | fail F40 (the host's user library); rebuilt from a cleared zig local cache with `R_LIBS_USER` naming a missing directory: pass (default 29 records, 16 packages; full 1,059 records, 20 packages), with the edited verify-tree.sh |
| kappa (win-64, heavy lock) | SR11: the base, recommended and group zips packaged again | F41: the zips of one tree and the groups' are the same bytes; a rebuilt base is not |

## Fix stage (2026-11-30): what ran where

Lock 0b512c3435b4 (unchanged). Logs and harnesses:
b15/lanes/release/logs/fix-stage/ (delta/, kappa/, harness/,
kappa-bundle/ without its archives, kappa-probe.out).

| host | command | result |
|---|---|---|
| delta | `zig fmt --check build.zig zigbuild/toolchain/`; `zig test` mirror.zig and conda.zig; `pixi run toolchain-test` with conda-forge zig and upstream zig (`ZIG_BIN=$(pixi run fetch-zig)`) | clean; 21 and 17 tests pass; toolchain-test passes with both zigs (10 test runs) |
| delta | actionlint 1.7.12 with shellcheck 0.11.0 on every workflow (a probe file shows its shellcheck findings); `bash -n` and `shellcheck -S warning` on verify-bundle.sh, package-standalone.sh, verify-tree.sh; `py_compile` release-assets.py | no finding; shellcheck's counts the base's (2, 1, 4) |
| delta | release.yaml's run blocks with a fake gh: download (108 files, 36 wheels), the set check with twine (54 archives, 36 wheels, SHA256SUMS of 90), the strict sources step, mirror.zig `-n`, the upload | pass (F50); the upload is `gh release upload v4.6.2-14 ... --clobber out/...` |
| delta | the sources step on one doctored archive each: a base without SOURCES, a truncated tar.gz, a zip without SOURCES, a bad .tar.xz; a recommended archive alone; a base zip alone | the four doctored ones stop it (status 2, 2, 11, 2); the recommended one is skipped (only R's block is written); the base zip passes |
| delta | release-check.yaml's linux legs with `T`: the tag, the clean environment, github (curl shim, SHA256SUMS, `/usr/bin/tar`, relocate-check in `rzü`, moved), PyPI (.post14 fixtures through PIP_FIND_LINKS, ziglang 0.17.1) | pass: rlA, rlB, Fortran, moved, rlC; PyPI: pip check, `R --version`, relocate-check nofortran; the wheel_checks.py warning (not in this tree). A first PyPI try failed in the harness: its `pip download --platform manylinux_2_17_x86_64` finds no ziglang (its wheel is manylinux_2_12); downloaded natively, it passes |
| kappa (win-64) | release-check.yaml's Windows steps under Git for Windows' bash 5.2.37, RUNNER_TEMP and GITHUB_WORKSPACE in Windows form as on a runner: the clean environment, github (run 46319705915's slim zip and groups, a stand-in recommended zip, curl shim: SHA256SUMS), extract (System32 tar.exe, R's untar for the .tar.xz, `rzü中`), relocate-check install, moved to `movedü中`, moved; PyPI (win-64 .post14 fixtures, ziglang's win_amd64 wheel, a pixi python 3.13 venv) | pass (227 s, 74 s): rlA, rlB and Fortran built and loaded, after the move they load and rlC builds; PyPI: pip check, R 4.6.2 ucrt, relocate-check install nofortran in the venv. The first Windows runs of these two steps; no heavy lock (under 2 GB) |
| kappa (win-64) | the PATH probe: python started by clean_r with the new and the old bin | F47 |

Not run in the Fix stage: release-check's macOS legs (`T` is RUNNER_TEMP
there, no change); win-arm64 and linux-aarch64 (CI only); the full
mirror download (its download code is unchanged; `-n` plans the same
47 sources). Remote scratch removed: delta ~/rz/b15-release*, kappa
C:\Users\admin\rz-b15-release (omicron: nothing left from this lane).

## Integration (2026-11-30)

The build-15 integration (b15/integration, MERGE-LOG.md section
merge-release) put this lane sixth, after lanes rzig (series 002-013),
recipe (014-019), native (020-024), wheel (025-031) and blas (032-038).
Series 039 to 044 are this lane's six commits, in COMMITS.md's order and
with its messages.

- **V (gamma).** COMMITS.md's staging commands, run into a lane index
  from 73676a7 (no commit), give six trees; the last equals the
  worktree's files. No pixi.lock change (0b512c3435b4).
- **Conflicts, both lanes kept (V, gamma).** build-r.yaml's
  `recommended` description: one line with lane wheel's minimal legs
  ("Build, verify and archive R's recommended packages (build.yaml's
  full tier, and every minimal leg for the r-zig-recommended wheel)").
  build-r.yaml's standalone-archive comment: this lane's text; lane
  blas's clause on hermetic dropped, as lane blas asked (hermetic's own
  comment says it). build.yaml's build-full `recommended`: this lane's
  line and comment (`minimal || full`, R-D29) in place of lane wheel's
  `minimal`; lane wheel's line of the core `build` job stays, so the
  full tier makes the recommended archives of slim, minimal and full
  on all six platforms (R-D16; V: the matrix). .github/devdocs/README.md:
  one "Build 15 (in progress)" table, lane blas's row and this record's.
- **Lane rzig removed scripts/vendor-libs.sh** (series 011): build.zig's
  libintl comment and conda.zig's readSources test name build.zig's
  vendor step (zigbuild/tools/vendor.zig) instead.
- **release-check.yaml (R-D15, INTEGRATION.md coupling 4).** Lane
  wheel's scripts/wheel_checks.py is in the tree (series 029), and its
  command line is wheel-test.sh's (V: its argparse, wheel-test.sh:227,
  :230, :265; `r_zig.r_home()` exists). The PyPI leg runs the three
  offline checks directly; the "not in this tree" warning branch is
  gone.
- **RELEASE.md.** After 1 gains the build-15 count: r-zig-tcltk on
  win-arm64 (lane recipe), so seven outputs per unix subdir and eight
  on each Windows subdir, with no r-zig-msys2-tools (the user's ND-D1
  (e), done by the build-16 folds step). Publish 12 gains SR10 R2's
  check of libR's exports before L5's first publish (INTEGRATION.md
  coupling 8).
- **Kept as the lane decided.** R-D25 (Q1 a, macOS full's libintl.h):
  the three hunks together in series 040. F28 (Q2): closed by lane
  rzig's series 008 (the bootstrap's R sees only R's own library); V
  below, with the user library present on delta.
- **R-D30 meets lane native (I, from the writer; Windows only).** The
  build tools' r-zig record (the launcher and cygpath,
  zigbuild/toolchain/build.zig installBusybox) has a git source with no
  revision, so its SOURCES line is now `source:
  https://github.com/luciorq/r-zig-pixi rev:`. mirror.zig skips the
  record (MIT, not copyleft; V: plan()), and no check reads the words of
  a `source:` line (V: grep of scripts/, recipe/, the workflows).
- **Couplings (V, reading).** release-assets.py's six names and six
  platform tags are b15/lanes/wheel/PYPI-NAMES.md's; make-wheel.py's
  source link `releases/tag/v{r}-{n}` is release.yaml's tag format;
  release.yaml's old four-name loop is gone; every publishing job is
  gated (`R_ZIG_RELEASE`, `R_ZIG_REPO_PUBLISH`, `ENABLE_HOSTED_JOBS`, a
  dispatch on main), so nothing publishes without the user's variables
  and dispatch (user direction, 2026-11-30).
- **V (delta, linux-64, lock 0b512c3435b4 before and after, `pixi
  install --frozen`).** On the merged tree: `zig fmt --check` build.zig,
  mirror.zig, conda.zig and zigbuild/toolchain/build.zig (0.17.1);
  `bash -n` of verify-bundle.sh, verify-tree.sh and
  package-standalone.sh; shellcheck 0.11.0 `-S warning`: the same six
  findings as series 038; `py_compile` and pyflakes of
  release-assets.py, its `--help`; YAML parse and actionlint 1.7.12
  (with shellcheck) of build.yaml, build-r.yaml, release.yaml,
  release-check.yaml and repo.yaml: no finding; relocate-check.R and
  build-repo.R parse; `pixi run fetch`: "Applied the 18 patches";
  `zig build -l` for slim and for full (`-e full`, `-Dvariant=full`):
  8 steps each; `rzig-test`: 253/253, fetch 12/12, bootgate 5/5, vendor
  4/4, check-test.sh 68 passed; `toolchain-test --summary all` with
  conda-forge zig and with `fetch-zig`'s upstream 0.17.1: 30/30 steps,
  98/98 tests each (series 038: 28/28 and 73/73; mirror.zig's tests
  and conda.zig's new ones).
- **V (delta, linux-64 slim, `~/.local/share/R/linux-64-zig/4.6`
  present, `R_LIBS_USER` unset).** `build` (137 s), `verify-tree`
  ("installed tree verified (linux/slim)": F28 closed),
  `toolchain`, `verify-toolchain`, `package-toolchain`, `recommended`
  (128 s), `verify-recommended`, `package-recommended` (24,974,611
  bytes), `verify-package` (97 s): the recommended archive over the
  base alone (recipe/test-recommended.R), scenario 5 (GNU tar, `rzü`,
  rlA, rlB, Fortran, moved to `movedü`, rlC) with lane native's unix
  build-tools archive (make and zip, 5 files), both passes. Then
  mirror.zig `-n` over the SOURCES of the six archives made there (7
  files; the recommended archive has none, R-D31): 21 copyleft sources,
  0 problems, among them lane native's zig-built GNU make record
  (make-4.4.1.tar.gz with its sha256, no feedstock fetched: r-zig's
  own path); Info-ZIP zip is not copyleft and is not mirrored.
- Not run here: Windows and macOS (scenario 5 there, macOS full's
  libintl.h; this lane's Test and Fix stages ran them before the merge,
  and the merge changed only a comment in that build.zig hunk), the CI
  legs, the first runs of release.yaml, release-check.yaml and
  repo.yaml (the user's rehearsal, RELEASE.md). Open items with owners:
  MERGE-LOG.md, "Deferred to Fixups" (merge-release).
- **W11 not taken at integration either (fixups, by default).** Its tree
  part needs a non-conda block in share/licenses/SOURCES and in
  verify-tree.sh's records check (only SOURCES' packages may be there),
  and a choice of which zig's texts the base names (conda-forge's zig
  package's info/licenses or the ziglang texts the wheels carry): not a
  small change. The standalone base archive still ships rzig (MIT) and
  zig's runtime pieces without their texts; the wheels and the conda
  packages have them. On lane docs' next-wave list. Done in the final
  wave (below).
- **V (kappa, fixups, the merged tree with every fixup).** SR11: the
  Windows zips packaged twice from the same tree give the same sha256
  (R-4.6.2-win-64-build-tools.zip d83ead2be61e, 4,412,282 B;
  R-4.6.2-win-64-extras.zip 76403eb7b4a5). verify-package passes both
  passes, scenario 5 included (`rzü中`, then `movedü中`).
- **F41's cause, fixed (integration chainfix, 2026-12-01; MERGE-LOG.md,
  chain-windows CW-F3).** Every Windows `zig build` ran "win import
  library for R.dll" again, so R's DLLs and exes relinked (new COFF
  timestamps and build ids) and R's bootstrap ran again (new `Built:`
  times): a rebuilt base was another zip. winDlltool sets ZIG_BIN on its
  Run step; the step then holds a copy of the whole environment, and zig
  0.17.1 hashes each entry into its key (compiler/Maker/Step/Run.zig
  :61-66). `pixi run` exports PIXI_ENVIRONMENT_PLATFORMS in another order
  each time; cmd.exe's hidden =ExitCode (the exit code of the program
  cmd ran last) reaches the step too, through bash as !EXITCODE. Only
  Windows has the step. Fix: build.zig's dropVolatileEnv (the
  bootstrap's list, every SSH_* and terminal variable, every PIXI_*, and
  now every name that starts with "=" or "!") serves winDlltool too. V
  (delta, a minimal build.zig that configures again on every run, as
  R's does): a Run step that sets one variable ran on each of five `pixi
  run`s, the value's order different each time; with PIXI_* left out it
  was cached from the second. V (kappa, the same probe through the
  project's bash): with PIXI_* left out it still ran when the exit code
  before it changed (1, then 3); with the "=" and "!" names left out too
  it stayed cached for 1, 3 and 0. V (kappa, R's build with PIXI_* left
  out): two builds in a row and then `package` reused everything ("win
  import library for R.dll cached", "bootstrap inputs unchanged ...:
  not running it again"); verify-tree and smoke pass. Still open: `pixi
  run package` twice gives two zips (2e38bd4007b6, then 2f42d56efa48),
  because SR11's zip sets the tree's own mtimes to the epoch and
  bootgate keys on mtimes, so the next build runs R's bootstrap again
  (new `Built:` times; package-2's log). Options for the next wave:
  zip a copy of the members (the tree keeps its mtimes), or set
  SOURCE_DATE_EPOCH for Windows packaging; MERGE-LOG.md, chainfix.

## Final wave (2026-12-01): W11, r-zig's and zig's texts in the base; CX-F2

The user's decision 4 a (DECISIONS.md, "User answers, integration menu,
2026-12-01"): the standalone base archive carries the licence texts of
rzig and of the zig runtime pieces its binaries hold, written by
installBase, with a non-conda block in verify-tree's records check,
consistent with the wheels' texts (b15-wheel D6), for both zigs. Made on
the series' last tree 20e3cb2 (lock 1cf4c9cd521a) by the final wave's
agent w11; evidence in b15/final/w11/ (ev/, logs copied from delta and
kappa).

- **installBase** (zigbuild/toolchain/build.zig) writes, besides the
  env's records, share/licenses/r-zig/LICENSE (Windows:
  Library/share/licenses/), the repository's LICENSE, and
  share/licenses/zig/, the texts of the zig that runs it, which is the
  zig that built R (zig-build.sh runs both with $ZIG), at their path in
  zig's source tree (installZigTexts). SOURCES ends with two blocks with
  no `file:` line, r-zig's and zig's (conda.zig writeRecord, writeSources'
  block header). installZig and installZigTexts share readZiglang (the
  wheel's record), installLicenses and installZigTexts share installTexts,
  installBusybox and installBase share ownLicense.
- **conda.zig**: writeRecord, sourcesNamed (R-D42), and readSources reads
  `key:` with nothing after it as an empty value (R-D43, F52), with tests.
- **verify-tree.sh**'s records check: the blocks with no `file:` line are
  exactly r-zig's and zig's; r-zig/LICENSE is the repository's LICENSE;
  zig/ has LICENSE (compiler_rt), lib/libunwind/LICENSE.TXT,
  lib/libcxx/LICENSE.TXT, lib/libcxxabi/LICENSE.TXT and the libc start
  files' text (linux lib/libc/glibc/LICENSES, Windows
  lib/libc/mingw/COPYING); beside SOURCES only its packages and those
  two.
- make-wheel.py and zig-build.sh: comments only. The conda packages are
  unchanged: recipe/build.sh copies the zig package's info/licenses/ into
  licenses/zig/, the same files (R-D41).

Mine, by default (w11, 2026-12-01):

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D39 | which zig's texts the base names | **the zig that built R, from its own distribution: conda-forge's zig package's info/licenses/ (the env's zig record, in the package cache, as recipe/build.sh takes them) when the running zig is the env's, fetch-zig's ziglang wheel's dist-info licenses/ziglang/ when it is ziglang/zig in an unpacked wheel; any other zig stops installBase with both named**; (b) always the toolchain tree's zig/LICENSES/ziglang/; (c) the texts in zig's lib dir (conda-forge's env has no zig LICENSE) | each tree names the zig that made its binaries, with both zigs; the two sets are the same texts (F51) |
| R-D40 | which of zig's texts | **every text the distribution ships (zig's LICENSE, compiler_rt's; libunwind, libc++, libc++abi; the glibc, mingw-w64, musl, FreeBSD and wasi libcs'; ziglang also libtsan's, conda-forge also its mingw-defs' public domain note)**, as the wheels and the conda packages carry; (b) only what each OS's binaries link | one rule with the other channels and no per-OS list to keep; verify-tree checks that the linked pieces' texts are there |
| R-D41 | their paths | **zig/ plus the path in zig's source (zig/LICENSE, zig/lib/libc/glibc/LICENSES, ...): conda-forge's zig-source/ level left out, its building/ kept**; (b) the distribution's own layout (zig/zig-source/... for conda-forge) | the wheels' dist-info has the same paths (make-wheel's `zig/`), so write_wheel keeps one copy of each text; the conda packages keep recipe/build.sh's layout, the same files under zig-source/ |
| R-D42 | the two SOURCES blocks | **after writeSources' blocks, with no `file:` line: r-zig (version R_VERSION, build zig<v>_<arch>-<os>, url and source this repository, MIT, feedstock this repository and `build.zig zigbuild/`, as busybox's own block) and zig (conda-forge: its record, of its recipe's sources only zig-<v>.tar.xz, by sourcesNamed; ziglang: the wheel's record as the toolchain tree's zig/SOURCES has it, named zig)**; (b) conda-forge's record with every recipe source | the source named is what lib/'s runtime pieces are built from; conda-forge's recipe also fetches a bootstrap zig binary per platform, which mirror.zig would fetch as a source (the record's licence names LGPL-2.1-or-later) |
| R-D43 | readSources and an empty field | **`key:` with nothing after it is an empty value**; (b) r-zig's blocks get a made-up sha256 | the writer writes `sha256: ` for a record with none, and the reader must read the writer's output (F52) |

| id | tag | finding and evidence |
|---|---|---|
| F51 | V | **conda-forge's zig and PyPI's ziglang ship the same texts.** On the six platforms of the lock (zig-0.17.1 89c0722_0, 67d5fe1_0, 5874f75_0, 0ccaba2_0, bd21d8f_0, d7e684b_0; fetch-zig.sh's six wheels), the zig package's info/licenses/zig-source/ and the wheel's dist-info licenses/ziglang/ hold 15 files byte for byte the same: LICENSE and lib/'s libc (freebsd, glibc, mingw, musl, wasi), libcxx, libcxxabi and libunwind texts. Each has one more: conda-forge building/mingw-defs/DISCLAIMER.PD, ziglang lib/libtsan/LICENSE.TXT (ev/texts-6.log). conda-forge's zig_impl_<platform> package spells the LLVM texts LICENSE.txt; recipe/build.sh and installBase take the zig package's |
| F52 | V | **readSources refused its writer's empty field.** writeSources writes `sha256: ` for a record with none; readSources trims the blank and finds no `: ` in `sha256:`: BadSourcesLine (delta: the new writeRecord test against the old reader, ev/delta/logs/conda-test-oldreader.log). Before W11 this was Windows' usr/SOURCES: busybox's own block (r-zig's launcher and cygpath, ND-D3, ND-D5) has no sha256, so release.yaml's sources job, mirror.zig over every archive's SOURCES, would have stopped on the Windows build-tools archive (I: release.yaml runs only on main and has not run with it) |

- **V (delta, lock 1cf4c9cd521a; logs and lists in ev/delta/).** The
  scratch tree with W11: toolchain-test passes (conda.zig 19 tests, the
  two new among them; zig fmt clean). With conda-forge's zig: build
  ("the R tree's records ...: 74 files from the env (49 changed), 35
  packages; r-zig's and zig's texts (zig 0.17.1 89c0722_0)"),
  verify-tree ("r-zig's and zig's texts (16 of zig
  .../zig-0.17.1-89c0722_0.conda)"), package-toolchain, package,
  recommended, package-recommended, verify-package (both passes,
  scenario 5, the recommended archive's 15 packages). With fetch-zig's
  ziglang (ZIG_BIN): the same steps; verify-tree names 16 texts of the
  wheel, and verify-package runs the toolchain pass only (the build's zig
  is TC/zig's bytes). The base archive R-4.6.2-slim-linux-64.tar.gz holds
  share/licenses/r-zig/LICENSE, share/licenses/zig/ and SOURCES with
  the two blocks (ev/delta/ev/{conda,upstream}/list-*.txt).
- **V (delta), make-wheel.** The six wheels made from each run's trees,
  and from the same trees with r-zig/, zig/ and the two blocks taken out
  (the base before W11): no die, and the dist-info licences differ only
  in r_zig's: its SOURCES (the two blocks) and, with conda-forge's zig,
  zig/building/mingw-defs/DISCLAIMER.PD added; every other text of the
  six wheels the same bytes (ev/delta/ev/*/wheel-licenses.diff).
- **V (delta), mirror.zig -n** over the archives' SOURCES as
  release.yaml's sources job extracts them: conda-forge's zig, 23
  copyleft sources, zig-0.17.1.tar.xz and the zig-feedstock archive at
  096bd6b among them (the zig record's licence names
  LGPL-2.1-or-later), no bootstrap zig; ziglang (MIT), 21; no problem in
  either (ev/delta/logs/*/mirror-*.log).
- **V (delta), any other zig.** installBase run alone with the same
  upstream zig copied to another directory stops: "zig .../bin/zig is
  neither the env's (conda-forge's) nor fetch-zig's PyPI ziglang ...:
  the R tree's records cannot name its licence texts and source"
  (ev/delta/logs/probe/neg-base.log; the status line's rc=0 is the
  probe script's, which read $? after date).
- **V (delta), verify-tree's new check.** On copies of the conda run's
  tree: without r-zig/, zig/ and the two blocks (the tree before W11) it
  fails naming the blocks, r-zig/LICENSE, zig/LICENSE and
  zig/lib/libunwind/LICENSE.TXT; with only that libunwind text removed it
  fails naming it; the copy as built passes
  (ev/delta/logs/probe/negvt-*.log).
- **V (kappa, win-64, lock 1cf4c9cd521a; ev/kappa/logs/).** With
  conda-forge's zig: toolchain-test, build, verify-tree
  ("Library/share/licenses/SOURCES, 29 files from the env (0 changed),
  16 packages, each with its licence texts; r-zig's and zig's texts (16
  of zig .../win-64/zig-0.17.1-bd21d8f_0.conda)"), package:
  R-4.6.2-slim-win-64.zip holds Library/share/licenses/r-zig/LICENSE and
  zig/ (zig/LICENSE, zig/lib/libc/mingw/COPYING, ...: 37 entries,
  base-zip-list.txt), and verify-tree passes after it. Then installBase
  alone with fetch-zig's ziglang (ZIG_BIN=C:/.../ziglang/zig.exe): "r-zig's
  and zig's texts (zig 0.17.1 py3-none-win_amd64)", and verify-tree passes
  with the wheel's 16 texts (SOURCES-conda.txt, SOURCES-upstream.txt).
- Not run: macOS and the arm64 platforms (the CI legs; the code takes no
  per-OS branch but verify-tree's list of linked texts); the conda
  packages (unchanged files).

### CX-F2: GitHub's per-step variables out of the bootstrap's key

The user's decision 3 a (DECISIONS.md, the same menu): GITHUB_ACTION,
GITHUB_OUTPUT, GITHUB_ENV, GITHUB_PATH, GITHUB_STATE and
GITHUB_STEP_SUMMARY join build.zig's volatile_env (dropVolatileEnv,
series 061; F41's cause above), so that CI's check and verify-package
steps stop running R's bootstrap again (MERGE-LOG.md, chainfix, CX-F2).

- **build.zig**: the six names in volatile_env; dropVolatileEnv removes
  every volatile name with the map's orderedRemove instead of
  removeEnvironmentVariable (R-D44, F53).

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D44 | how dropVolatileEnv takes a name out | **orderedRemove: the other entries keep the order the process gave them**; (b) removeEnvironmentVariable, zig's swapRemove, as before; (c) orderedRemove and the map sorted by name | with (b) the key depends on which volatile names were set (F53): a build with GitHub's variables after one without runs the bootstrap again, and by the same order so would one over SSH after a local one (I); (c) would also cover a runner that orders a step's environment differently, which no run has shown: the CI wave's check step tells (open) |

| id | tag | finding and evidence |
|---|---|---|
| F53 | V | **The keys follow the environment's order, and swapRemove changes it.** Both bootgate's key (Boot.keyDigest) and zig's key of a Run step that sets a variable take the step's environment in the map's order; zig 0.17.1's Run.removeEnvironmentVariable is the map's swapRemove (lib/std/Build/Step/Run.zig:681-683), which moves the last entry into the gap. So with the six names in volatile_env alone, a build with them set after one without ran R's bootstrap again: delta, copy x of the scratch tree, R_ZIG_BOOTGATE_LIST=1 (ev/delta/ev/probe/, ev/delta/logs/probe/): plain p6 skips, p7 with the six set runs it ("initializing class and method definitions"), p8 with other values skips, plain p9 runs it, W11_PROBE=1 p10 runs it; bootgate's check lists differ in the key line alone, p6 and p9 have one key, p7 and p8 another, and the key lists hold the same variables with the same values in another order. The same in the w11 conda run (builds 2 and 3, ev/delta/logs/conda/). With orderedRemove (q0: build.zig 55aa225e7be7, zig fmt clean): q1 plain runs it (the code changed), q2 with the six set (absent before) skips, q3 with other values skips, q4 plain (set before) skips, all with one key; q5 with W11_PROBE=1 runs it (another key) |
- **V (kappa, win-64; ev/kappa/logs2/, build.zig 55aa225e7be7).** A
  fresh tree: build 1; build 2 with the six set: "win import library for
  R.dll cached", but R's bootstrap ran (F54); build 3 plain: the import
  library cached, "bootstrap inputs unchanged since 2026-12-01 19:33:49
  UTC: not running it again"; build 4 with W11_PROBE=1: both run again
  ("win import library for R.dll success", "initializing class and
  method definitions"); verify-tree passes. The first kappa session,
  with swapRemove (ev/kappa/logs/): build 2 with the six set ran both
  the import library step and the bootstrap.
- **V (kappa, a third session, build.zig 55aa225e7be7,
  R_ZIG_BOOTGATE_LIST=1; ev/kappa/logs3/).** A fresh tree: build 1 runs
  the bootstrap; build 2 plain, build 3 with the six set (absent before)
  and build 4 plain each print "bootstrap inputs unchanged since
  2026-12-01 20:32:06 UTC" and "win import library for R.dll cached";
  bootgate's key is one value in all four (f6842c4f), and the key lists
  of builds 2 and 3 are the same bytes.

| id | tag | finding and evidence |
|---|---|---|
| F54 | V | **One bootstrap run on kappa not explained.** In the second session (build 2 above, the six set) R's bootstrap ran while the import library step stayed cached; zig's summary shows the include/ headers' step (WriteFile R.h) run in that build alone (ev/kappa/logs2/build-2-gh.log), so the headers were installed again and bootgate's digest of R_HOME changed (I). The third session did not reproduce it (above). Cause not found: open |

- **CI round 1 of pull request #61 (2026-12-02): the six names were not
  enough.** GitHub's runner 2.336 and later give every step two more
  per-step names, so on every linux and macOS leg check and
  verify-package ran R's bootstrap again; series 110 leaves every
  GITHUB_* name out by prefix instead of by name (below, "CX-F2 in CI",
  F65 to F67, R-D53).

## SR11 follow-up (2026-12-01): the zip's times by a Zig step, SOURCE_DATE_EPOCH in CI

The user's answer 2 on the integration menu (b15/DECISIONS.md, CX-F5
d): Windows packaging no longer touches the installed tree. zip
archives the tree as it is; zigbuild/tools/ziptime.zig then sets every
entry's DOS date and time, in its local header and in the central
directory, to SOURCE_DATE_EPOCH (at least 1980-01-01, in UTC), as
strip-nondeterminism does. CI exports SOURCE_DATE_EPOCH, the commit's
time, in every build-r and toolchain job. This closes the chainfix
paragraph's "still open" item above (`pixi run package` twice, two
zips). Base: series tree 20e3cb2 (073), lock 1cf4c9cd521a. Logs:
b15/final/ziptime/ (the shared scratch on gamma). The ids follow W11's
(above): the agent's own notes call them R-D39 to R-D44 and F51 to F57.

Mine, by default (ziptime, 2026-12-01):

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D45 | where the Zig step lives | **a std-only tool, zigbuild/tools/ziptime.zig, run by package-standalone.sh with `zig run` (env.sh's $ZIG: either zig); its tests in the toolchain build's `test` step**; an fsops op (`@zip-time`) run through bootgate (`zig run zigbuild/tools/bootgate.zig -- op ...`); a tool that build.zig or the toolchain build installs | `zig run` needs nothing built first, and the zig is there wherever the script runs, as for openblas-zen-check and mirror.zig (R-D7). bootgate's binary is part of the bootstrap's key, so any change to a packaging op there would run R's bootstrap again, and fsops are the bootstrap's file ops. The build's bootgate is in zig's cache under a hash the script cannot name, and an installed tool would land in a tree that ships |
| R-D46 | an odd second | **rounded up, as Info-ZIP's zip rounds a file's time (unix2dostime)**; rounded down, as strip-nondeterminism's Archive::Zip does | the bytes then equal those of SR11's first form, the user's check (F61); either is deterministic |
| R-D47 | what ziptime takes | **only what `zip -X` writes: one disk, no ZIP64, no encryption, no data descriptor, no extra field, each local header as its central one says, the entries back to back from the first byte, then the central directory, then the end record (a comment may follow); anything else stops with the reason and the file stays as it was**; also rewrite the times of extra fields (UT, NTFS), as strip-nondeterminism does | the decision says stop rather than guess; `zip -qX` is the only producer; an extra field can hold a time ziptime would leave |
| R-D48 | how the file changes | **read whole, each header's 4 bytes set in memory, written to `<zip>.ziptime` and renamed over the zip**; patched in place | a refused or interrupted run leaves the zip whole; the base zip is 66 MB |
| R-D49 | `TZ=UTC0` on zip | **dropped**; kept | ziptime sets every entry's time, so zip's own conversion no longer reaches the bytes (the unit test's zip made under TZ=Asia/Tokyo gives the UTC0 zip's bytes) |
| R-D50 | where CI sets SOURCE_DATE_EPOCH | **one step after checkout in build-r.yaml and toolchain.yaml: `git log -1 --format=%ct` into GITHUB_ENV, so every later step of the job has it**; the build and package steps' own `env:`; also build.yaml's conda-package job | bootgate's key holds the bootstrap steps' environment and the staged payload holds the value (F57), so a value only some steps had would run R's bootstrap again in check and verify-package. rattler-build gives the recipe its own value (F55): conda-package gets a comment instead. build.yaml, upstream-zig.yaml and stress.yaml's toolchain legs get it through the two called workflows; release.yaml builds nothing (its sources tar is a set of downloads) |

| id | tag | finding and evidence |
|---|---|---|
| F55 | V | **rattler-build sets SOURCE_DATE_EPOCH itself.** rattler-build 0.80.1 (the pkg env's) gives the recipe's script SOURCE_DATE_EPOCH = the build's start time, whatever the caller exported: a one-line recipe built four times on delta, twice with SOURCE_DATE_EPOCH=1764000001 exported, saw 1796147016, 1796147028, 1796147041 and 1796147053; index.json's `timestamp` is the same time, and every member of the .conda has it as its mtime (sde-inspect-delta.log). So the conda packages' times are rattler-build's, run by run, and CI's export would change nothing there |
| F56 | V | **ziptime's tests, both zigs (delta).** `zig test zigbuild/tools/ziptime.zig` 4/4 with conda-forge zig 0.17.1 and with upstream zig 0.17.1 (PyPI ziglang); `zig fmt --check` clean. The fixtures are Info-ZIP zip 3.0's (conda-forge's) of one small tree: made as it is under TZ=Asia/Tokyo and rewritten to 1764000001, it equals byte for byte the zip of the tree touched to 1764000001 under TZ=UTC0 (16:00:01 becomes :02); to 0, the zip of the tree touched to 1980-01-01; zip's default output (UT and ux extra fields), a data descriptor, encryption, a local header unlike its central one, ZIP64 values or locator, a byte before or after the archive, a wrong signature and a gap are refused with the reason, and a refused file stays as it was. `zig run` on the fixtures: exit 0, 1 for zip's default output (unchanged), 2 for 4354819199 (after 2107) and for a time that is not a number (unit-delta-2.log) |
| F57 | V | **What SOURCE_DATE_EPOCH changes** (code read, build.zig and bootgate.zig of 20e3cb2). (1) build.zig's stagedBuiltTime (:5196): the `Built:` line of the staged base and tools DESCRIPTIONs (:4561), else the epoch; the staged payload's path is in bootgate's key (:5832-5838). (2) bootgate's builtTime (bootgate.zig:203): on a run, the decision's second line, which mkdesc writes as every base package's `Built:` (DESCRIPTION, Meta/package.rds), else now; a skip keeps the stamp's time. (3) the bootstrap's gated steps hold the whole environment, and keyDigest (build.zig:5372) hashes every variable: a new SOURCE_DATE_EPOCH runs the bootstrap once, and one that only some steps of a job had would run it again in the others (R-D50). (4) package-standalone.sh: tar's `--mtime` and ziptime's time (its fallback, HEAD's commit time, is the same value in CI). (5) make-wheel.py:1015-1017: the wheels' entry times (else now). Nothing else reads it: not the toolchain build (no reader), not R (Sys.time ignores it: F59), not the conda builds (F55) |
| F58 | V | **actionlint 1.7.12 (shellcheck 0.11.0)** on build-r.yaml, toolchain.yaml and build.yaml: no finding, as on 20e3cb2. `shellcheck -S warning` on package-standalone.sh: the base's one SC2046 (the group members' word splitting, on purpose), no new one (lint-delta.log) |
| F59 | V | **Two builds with one SOURCE_DATE_EPOCH (delta, linux-64, conda-forge zig).** The scratch tree in two directories, a and b, each `package`, `package-toolchain`, `recommended`, `package-recommended` with SOURCE_DATE_EPOCH=1764000001: compilers.tar.xz, build-tools.tar.gz and extras.tar.gz are the same bytes; the base and the recommended archive are not (xdiff-delta.log, why*-delta.log). The base's 13 files: 9 vendored env libraries (libcrypto, libcurl, libfontconfig, libgio, libglib, libgssapi_krb5, libkrb5, libpango, libX11) hold the env's own path, which conda writes into them at install (ENGINESDIR, the CA file, font and krb5 configuration, X11 locale), and share/licenses/SOURCES has their sha256; methods.rdb and .rdx hold the wall-clock time of methods' bootstrap (the `sourceEnvironment` class's prototype, in `.__C__sourceEnvironment` and `.classTable`: 1796147386.42 against 1796147988.59); tools.rdb holds Rd2HTML.Rd's `\Sexpr[stage=install]{Sys.time()}` ("2026-12-01 at 17:50:11" against 18:00:10). The recommended archive's 91 files, in each of the 15 packages: DESCRIPTION's `Built:` and Meta/package.rds are R CMD INSTALL's wall clock; help/paths.rds and the help databases name R CMD INSTALL's temporary directory (/tmp/Rtmp.../R.INSTALL...); the R database's `.__NAMESPACE__.$path` is the library's absolute path. The paths do not differ between two CI runs of one commit (one checkout path); the clocks and the temporary directories do (F60) |
| F60 | V | **Two runs in one directory (delta), as two CI runs of one commit.** Directory a again from nothing (build/ and dist/ removed, the env kept), the same SOURCE_DATE_EPOCH: the three toolchain group archives are the same bytes; the base differs in methods.rdb and tools.rdb only (the two clocks of F59), the recommended archive in 75 files (each package's DESCRIPTION, Meta/package.rds, help/paths.rds and help database). So with CI's SOURCE_DATE_EPOCH two runs of one commit give the same group archives, and the same Windows zips of one tree (F61), but not the same base or recommended archive: R takes those times from Sys.time(), which ignores SOURCE_DATE_EPOCH, and the recommended packages' install directory from tempdir() (xdiff2-delta.log). Open: below |
| F61 | V | **kappa (win-64, heavy lock, lock 1cf4c9cd521a, SOURCE_DATE_EPOCH=1764000001, conda-forge zig).** toolchain-test passes (ziptime.zig is the step's 15th test root; on delta 32/32 steps, 102 tests, with both zigs: tctest-delta.log); ziptime's tests 4/4 on Windows with conda-forge zig and upstream zig (kappa/logs/ut.log). package-standalone.sh with MSYS2's zip 3.0 (`/usr/bin/zip`, "by Cygwin. Original by Info-ZIP": kappa/whichzip.txt): every zip gets ziptime's line, "2025-11-24 16:00:02 (DOS time, UTC)" (build-tools 118 entries, extras 1,807, base 2,174, recommended 999). The base: `package` with the checkout's first build 6c169d3c399d, the next `package` f0dca615840c, verify-package's own `package` f0dca615840c ("bootstrap inputs unchanged ...: not running it again"). The second build of the new checkout ran R's bootstrap once more (methods' "initializing class and method definitions" in package-2.log), as chainfix's build-2 did with no zip in between (b15/integration/chainfix/logs/kappa/logs/build-2-summary.log): the two zips differ in methods.rdb, methods.rdx and tools.rdb, F59's clocks (oldzip.log's listing). From then on one sha: nothing touches the tree any more. The touch-based script of 20e3cb2 on a copy of the same tree: f0dca615840c, the same bytes (oldzip.log). The recommended zip twice: e5a12f900705 both times. verify-package passes both passes, scenario 5 included; `unzip -t` of a rewritten zip: no errors. The toolchain groups: the first `package-toolchain` lost Kitware's cmake download (HttpConnectionClosing, package-toolchain-1.log); the second and a third (T.bat, after the base's runs) both gave build-tools 750b8fe34b6a, extras 1c3a9829a5a8, compilers 91ade969f5bf. Then a new prefix (dist/slim removed, zig's caches kept) with R_ZIG_BOOTGATE_LIST on: the first build ran the bootstrap, the second build and two `package` runs did not, both zips 00654a1c7283 (kappa/logs/diag-*.log, kappa/logs/diag/): the extra bootstrap run follows the first build of a checkout, not of a prefix |

Open after the follow-up (owners: the next wave; nothing here decides
them):

- **The base and recommended archives between two builds (F59, F60).**
  CI's SOURCE_DATE_EPOCH makes the group archives and the Windows zips
  of one tree the same bytes, but two builds of one commit still differ
  in R's own clocks (methods' `sourceEnvironment` prototype, tools'
  Rd2HTML.Rd `\Sexpr[stage=install]`), the recommended packages'
  `Built:` (R CMD INSTALL's clock; its `--built-timestamp` option is
  there for this, I) and their help's temporary paths (R CMD INSTALL's
  tempdir()). Options: (a) patches and flags so that each takes
  SOURCE_DATE_EPOCH and a fixed path (R-level: build.zig's bootstrap,
  zigbuild/recommended); (b) say in RELEASE.md that those two archives
  are the bytes of one build, not of any build of the commit; (c) leave
  it. Two CI runs of one commit (the user's dispatches) would show the
  same on the runners.
  They did, and show more (V; PR #61, CI rounds 1 and 2: dispatches
  46824357029 and 46824361070 on 1f304a99, b15/ci1/archives/; A
  47035226617 and B 47035230332 on 65671a6, b15/ci2r/archives/). The
  toolchain group archives, the group wheels and the Windows
  build-tools and extras zips are the same bytes. The base and
  recommended archives, and the r_zig and r_zig_recommended wheels,
  differ in: (1) F59's clocks and tempdir() paths; (2) the derived .rdx
  indexes of the changed .rdb files (round 1: methods.rdx in 12 of 12
  base trees, tools.rdx in 4) and the wheels' RECORD, which holds the
  other files' hashes; (3) on Windows, lld's PE build ids: 182 members
  of the six base zips and the two r_zig Windows wheels, differing only
  inside 20 bytes (167 members in all 20, 8 in 19, 7 in 17): the
  /Brepro TimeDateStamp (COFF header, CODEVIEW and REPRO debug
  entries) and the first 8 bytes of the RSDS GUID
  (b15/ci2r/archives/analysis/pe-diff.tsv); (4) on windows-11-arm,
  methods' and tools' Meta/package.rds, whose DESCRIPTION text is
  folded at one place or another (3 members;
  analysis/standalone-default-windows-11-arm_R-4.6.2-slim-win-arm64.zip.txt:46-50;
  I: R's .vinstall_package_descriptions_as_RDS and a file_test("-nt")
  timing). (3) shows inside one checkout too: on delta's Windows VM the
  second build of a new flavor relinked 10 base-package DLLs, other
  bytes at equal sizes; for utils.dll and winCairo.dll only the PE
  TimeDateStamp and the build id differ, 20 bytes (V,
  b15/final/chain-vm-r2/logs/ra-dll-bytes.txt; I for the other eight;
  host chains C-3, N15-24). Across hosts at one SOURCE_DATE_EPOCH
  (host chains C-1, open): the group archives equal CI round 2's on
  linux-aarch64 and win-64, but not omega's linux-64 compilers,
  build-tools and extras (two linux wheels too, at equal sizes) nor
  omicron's build-tools on both arches. package-standalone.sh fixes tar's
  headers (scripts/package-standalone.sh:79-99), so a member's content
  differs (I). Option (a) for (3): no PDB, or a deterministic one.
  Backlog N15-4. CI round 3 (V; A 47158575322 and B 47158580169 on
  6db481e, b15/ci3r/read-build/archives/): the same classes and the
  same per-archive counts (158 PE members, plus the 24 of the full
  win-arm64 zip A did not make: 182), package.rds folding in 4 members
  (win-arm64's default zip, methods and tools; win-64's minimal zip and
  the win_amd64 r_zig wheel, methods), and macOS, compared for the
  first time, only (1) and (2); all 18 toolchain group archives the
  same bytes. C-1's cause was found later: tar and the wheels kept the
  host's umask modes, and macOS make and zip recorded the host's SDK
  version (F70, F71; fixed by the series' 116 and 117). The PE
  part of (3): R's Windows binaries are stripped since 115 (R-D55), so
  round 4's A and B should not show it (I).
- **The second build of a new Windows checkout runs R's bootstrap
  once more (F61).** Pre-existing (chainfix's build-2 too); a new
  prefix with warm caches does not. CX-F2's F54 (above, a fresh tree's
  second build on kappa) may be the same run (I); its third session
  did not show it. CI builds once from nothing and then runs check and
  verify-package, so each Windows leg runs the bootstrap twice. Its
  cause is for the owner of build.zig's bootstrap:
  R_ZIG_BOOTGATE_LIST's lists of a new checkout's first and second
  build show which entry changes. (2026-12-01, final review PKG-2:
  diagnosed, the lazy cairo fetch in the first build; F62 to F64 and
  the options below.)
- stress.yaml's own R build has no SOURCE_DATE_EPOCH (a report-only
  run; its toolchain legs get it through toolchain.yaml), and
  release.yaml's sources tar keeps the downloads' order and times (it
  builds nothing). Both left as they are.

## Final review (2026-12-01)

The final review of the build-15 series (b15/final/review-build,
review-packaging, rev-release; confirmed in b15/final/refute-rev,
refute-pkg7, refute-rel, V) found these in this lane's work and in the
final wave's (W11, CX-F2, SR11). Fixes in series 085 to 091 (the user
commits; scratch and evidence b15/final/rfix/).

### The bootstrap's key (series 085)

| id | what was wrong | fix |
|---|---|---|
| BLD-1 | pixi's INIT_CWD (the directory a task starts from) was in every gated step's environment and so in bootgate's key: `pixi run build` at the root, then `check` or `package` from a subdirectory, ran R's bootstrap again (on Windows the import library step too). V: refute-rev/logs/probe-boot.log 11-13, 64-65 (43 gated steps differ in INIT_CWD alone) | INIT_CWD joins volatile_env |
| BLD-2 | the key took each step's environment in the map's order, which depends on what the caller had set: r()'s removeEnvironmentVariable (R_LIBS, R_LIBS_SITE) is zig's swapRemove, and setEnvironmentVariable appends a name the caller had not set (TZ, LC_ALL, R_LIBS_USER, ...). A shell with R_LIBS, LC_ALL or TZ set and one without gave the same variables in another order and two keys. V: probe-boot.log 33, 43, 53 (boot-k4/k5/k6 lists) | Boot.keyDigest feeds each step's entries sorted by name (R-D44's option c, here for bootgate's key alone); dropVolatileEnv keeps orderedRemove for zig's own key of winDlltool's step |
| BLD-4 | R_ZIG_BOOTGATE_LIST, the switch that lists why the bootstrap ran, was itself in the key, so turning it on ran the bootstrap | it joins volatile_env: only build.zig's configure and bootgate's check read it, each from its own environment |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D51 | how bootgate's key stops depending on the environment's order (BLD-2) | **sort each gated step's entries by name in Boot.keyDigest**; (b) orderedRemove for R_LIBS and R_LIBS_SITE alone (the review's minimum); (c) leave it | (a) covers the removes, the appends and dropVolatileEnv in one place; the gated steps have side effects, so zig's own Run key plays no part for them. rfix, 2026-12-01, by default |

Checks: zig fmt with both zigs on delta (b15/final/rfix/logs/02-fmt.log);
kappa, two new checkouts built twice each (below, PKG-2).

### SOURCES' r-zig block (series 087)

PKG-8: the r-zig block W11 adds to every base archive (R-D42) named no
revision (`source: https://github.com/luciorq/r-zig-pixi rev:`), the
version R's (4.6.2) and no build number, so a reader of SOURCES could
not tell which r-zig build or commit made the binaries. installBase now
puts r-zig's build number at the end of the block's build
(`zig0.17.1_x86_64-linux_15`: recipe/recipe.yaml's one `  number: N`
line, as make-wheel.py reads it for `.postN`) and, in CI, the commit
built as its rev (GITHUB_SHA; a local build names none, as before).
mirror.zig skips this MIT block either way.

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D52 | R-D42's amendment: what names r-zig's build and commit | **build `zig<v>_<arch>-<os>_<N>`, rev GITHUB_SHA when set**; (b) rev `v<R>-<N>`, the release tag (it exists only after the release, and names a build, not the tree a dev build came from); (c) leave R-D42 as it was | the build number is in the tree (the recipe), so every build can name it; the commit is known only where a checkout is CI's (GITHUB_SHA is the same in two runs of one push or dispatch, so SOURCE_DATE_EPOCH's sameness holds). rfix, 2026-12-01, by default |

### release.yaml and RELEASE.md (series 088)

| id | what was wrong | fix |
|---|---|---|
| REL-1 | nothing checked that the tag v<R>-<N> did not already exist: `gh release create --target` names the commit only of a tag it creates, so a stray tag of that name on another commit would become the published (immutable) release's commit. assemble and github-release ran only `gh release view`, which sees releases, not bare tags (refute-rel/evidence.txt) | assemble (github=true) and github-release look the tag up (`gh api repos/<repo>/git/ref/tags/<tag>`) and stop unless it is at the run's commit; RELEASE.md Before 5 adds `git ls-remote --tags origin v4.6.2-N` |
| REL-2 | the notes and RELEASE.md called the attestations "build provenance" of each file, but release.yaml makes them at the dispatch's commit (GITHUB_SHA, refs/heads/main), which may be later than the run's (RUN_SHA, the tag's) by records and docs, and its builder is release.yaml, which only downloaded the files: `--source-ref refs/tags/v4.6.2-N` never matches, `--source-digest <tag commit>` only when nothing landed (refute-rel: provenance.ts) | reworded, not moved: the notes give `gh attestation verify <file> -R <repo> --signer-workflow <repo>/.github/workflows/release.yaml`, say which commit the attestation names and that the release's commit is the tag's (RUN_SHA, with build-r run R); RELEASE.md Publish 5 says the same. Attesting in build-r.yaml and toolchain.yaml, where the files are made, is for the user's next menu (R-D36 chose the files, not the workflow) |
| REL-3 | a second rehearsal at one build number tests no new wheel on TestPyPI: skip-existing passes over every file (Warehouse's 400 "File already exists", twine's skip), and release-check's testpypi leg installs the first rehearsal's wheels (refute-rel: twine_upload.py, warehouse_legacy.py) | said in RELEASE.md (Rehearsal, "When a step fails") and in the pypi job's comment: the github leg and the conda dispatch test a fix; its wheels are tested on PyPI's day (Publish 10) or by a rehearsal at the next number. A job that fails when TestPyPI's files differ from SHA256SUMS is for the next menu |
| REL-6 | the pypi job's comment and RELEASE.md said the action uploads r_zig- first because the groups "require it"; PyPI checks no dependency at upload, and nothing here pins the action's order | the claim dropped: the order is cosmetic, a few minutes in which a group's pin may not resolve |
| REC-14 | RELEASE.md's Before 6 needed the rehearsal "after the merge", while the merge was Publish 1 | Before 6 says the rehearsal runs after the merge (Publish 1) and before Publish 2; Publish 1 says to run it there unless one ran after this merge; the Rehearsal section says the same |

Checks: actionlint 1.7.12 with shellcheck on release.yaml (and the
other changed workflows), rc 0, no finding (b15/final/rfix/logs/).

### Workflow comments (series 089)

| id | what was wrong | fix |
|---|---|---|
| PKG-1, REL-4, REC-2 | build-r.yaml's SOURCE_DATE_EPOCH comment (series 079) said the step makes "two runs of one commit give the same archives", the base's `Built:` and the wheels included. F59 and F60 say otherwise: only the three group archives and a zip of one tree are the same bytes; the base and recommended archives, and the r-zig and r-zig-recommended wheels made from those trees (I), still carry R's clocks and tempdir() paths. On a pull request the checkout is the test merge commit, whose time changes when GitHub makes it again (I) | the comment says what holds and names F59, F60 as open. Options a/b/c ("Open after the follow-up", above) stay for the user's next menu, before the publish dispatch. RELEASE.md says nothing on it until the user picks (b would add its sentence) |
| PKG-9 | toolchain.yaml's header said the build-tools group is "unix usr/bin/make and Windows usr/ and etc/"; since build 15 Windows has no etc/, and unix usr/ holds zip too | "usr/ (build-tools: make and zip; Windows also busybox-w32, the applet launcher, cygpath and pkgconf)" |
| PKG-10 | build-r.yaml said CI pins "the pixi that wrote pixi.lock, bumped with it"; the relock 1cf4c9cd521a (series 057) was written by pixi 0.85.0, and every workflow pins v0.84.2 (which reads it: `lock --check` rc 0, review-packaging probe/lockcheck.log) | the comment now says a pixi that reads pixi.lock unchanged, bumped when the lock needs a newer one. Bumping setup-pixi to v0.85.0 in every workflow is a CI change for a later wave |
| REC-20 | build.yaml said each commit on main "can publish"; only a dispatch on main can (conda-publish's `if`). The windows-11-arm timeout comments said "its MSYS2 tools run under x64 emulation" | merge-release Deferred 8's sentence. The emulation comments stay true for the build (the dev env's and the recipe's m2 packages are noarch x64 binaries until decision 5 a's `zig build conda`); they now say they are the build scripts' tools, and that the build tools R ships there are aarch64 builds |

### PKG-2: why a new Windows checkout's second build runs R's bootstrap (series 091)

The review (V from the series' own logs, refute-pkg7) found CX-F2's aim
unmet on Windows: the second zig build of a new checkout runs R's
bootstrap again, and in CI that build is the check step, so the base is
re-bootstrapped after verify-tree, smoke, contract and pkg-parity
checked it (F54, F61). Diagnosed on kappa (win-64, heavy lock
2026-12-01 17:21-18:28, the series' code of 083-089, lock 1cf4c9cd521a,
SOURCE_DATE_EPOCH=1764000001; b15/final/rfix/kappa/logs/):

| id | tag | finding and evidence |
|---|---|---|
| F62 | V | **Not the environment.** Checkout a (R_ZIG_BOOTGATE_LIST on from its first build, which since series 085 is out of the key) and checkout b (off): build 1 runs the bootstrap, build 2 runs it again ("initializing class and method definitions" in a-build-2.log and b-build-2.log), a third build skips it (b-package.log: "bootstrap inputs unchanged ... not running it again"). Bootgate's key lists of a's builds 1 and 2 are the same bytes (a-1, a-2), so no environment entry, order or value changed |
| F63 | V | **What changed: the staged payload and the DLLs linked against R.dll.** Between a's stamp list (build 1) and its check list (build 2) the staged library payload's path (key line 2) is another one, and R.dll, Rblas.dll, Rlapack.dll, Rgraphapp.dll, the front ends, modules/x64's DLLs and include/'s headers have new times, same sizes. The two payload directories, both still in zig's cache, hold the same 798 files; ten differ in bytes, at the same sizes: every base package's DLL and winCairo.dll (kappa/cmpstage.out). These link against R.dll's import library (rzig dlltool), which F-RZ37 found to change bytes from run to run (I): so build 2 linked them again |
| F64 | V | **The trigger: the first build fetched zig's lazy `cairo` dependency.** a's and b's first builds print "fetching lazy dependency N-V-__8AAHq1o..." (build.zig.zon's cairo, buildCairo's dependencyLazy) and configure twice; that happens only in a checkout whose zig cache has no cairo yet, which is why a new prefix in an old checkout (F61's diag run) skipped. Checkout c, the same tree with `zig build --fetch=all` run first with env.sh's caches (kappa/prefetch.sh), configures once in build 1, and builds 2 and 3 skip the bootstrap ("not running it again" in both; build 2's summary: 235/235 steps, all R steps gated off; c-1's stamp list equals c-2's check list byte for byte). Which step of the double configure changes the import library's inputs is not found (I: a configure-time difference between the pass before and the pass after the fetch) |

Options for the user's next menu (not decided here; CI's Windows legs
cost about 3 minutes and an extra bootstrap until then):

- (a) ★ zig-build.sh fetches the lazy dependencies the build needs
  before its first configure: `"$ZIG" build --fetch` with the build's
  own options (needed mode: cairo on Windows without -Dcairo only;
  the conda build passes -Dcairo and fetches nothing). One line beside
  the `zig build fetch` line; to verify on kappa and in CI (C checked
  `--fetch=all`, which would also fetch cairo on linux and macOS).
- (b) build.zig.zon's cairo not lazy: every OS and the conda build
  fetch it.
- (c) find the configure difference in build.zig and remove it (cost
  unknown; the underlying F-RZ37 import library bytes stay).
- (d) leave it: each Windows CI leg bootstraps twice and ships the tree
  of its second bootstrap.

The review's other step, reading a CI Windows leg's check and
verify-package logs for "bootstrap inputs unchanged", needs a CI run
(the user's dispatch).

## CX-F2 in CI round 1: runner 2.336's per-step variables (PR #61, series 110, 2026-12-02)

CI round 1 of pull request #61 (head 1f304a99, tree 2a07bfb3, lock
1cf4c9cd521a; build.yaml runs 46824338663, 46824357029 and 46824361070,
upstream-zig run 46824338622) showed CX-F2's aim unmet on linux and
macOS as well: on all 52 of their build legs (48 in the three
build.yaml runs, 4 upstream-zig legs), R's bootstrap ran in the build
step, again in check ("initializing class and method definitions") and
again in verify-package (the openblas legs have no verify-package), and
no log has "bootstrap inputs unchanged" (b15/ci1/build-legs/
bootstrap-reruns.tsv: 48 build, 48 check, 36 verify-package, no skip
line; b15/ci1/build-pkg/cxf2-bootstrap.tsv: 3 runs on each upstream
leg; b15/cxf2/forensics/ci-legs-builds.tsv; for example
b15/ci1/build-legs/logs/143326159895.log, ubuntu-latest default:
check's bootstrap at L3885, verify-package's at L5328). On the four
legs measured (ubuntu-latest, ubuntu-24.04-arm, macos-latest and an
upstream-zig leg) each later zig build took 80 to 102 s
(forensics/rerun-durations.txt; macos-15-intel not measured), and the
base archive is the tree of verify-package's bootstrap, not the one
verify-tree, smoke, contract, pkg-parity and check tested (F59's clocks
differ). The Windows legs stopped at contract in that round, so there
is no Windows data. Diagnosed from the logs and the runner's and zig's
sources (b15/cxf2/forensics/) and by a replay on delta
(b15/cxf2/replay/); fixed and checked in b15/cxf2/impl/.

| id | tag | finding and evidence |
|---|---|---|
| F65 | V | **The cause: two per-step names of runner 2.336 and later.** Every leg ran on runner 2.338.2 ("Current runner version: '2.338.2'", 143326159895.log:1). Since 2.336.0 (actions/runner #4527) the runner has two more file commands, GITHUB_ARTIFACTS and GITHUB_ARTIFACTS_LIST (ExtensionManager.cs:65-66), whose paths get a new GUID in every step (FileCommandManager.cs:45, :71) and reach a `run:` step's environment through the `github` context (GitHubContext.cs:18-19, :52-67; ScriptHandler.cs:293-297; forensics/runner-src/v2.338.2/). volatile_env had CX-F2's six names, not these two, so every gated step kept them and bootgate's key (Boot.keyDigest) changed at every CI step. delta (replay/results.tsv, replay/delta/): E4, a fresh CI-like replay (pixi 0.84.2, the CI toolchain archives, fresh caches, CI's GITHUB_* and RUNNER_* names, the eight per-step names new in each step) ran the bootstrap in build, check and verify-package, as CI did (e4/logs/05-build.log:29, 10-check.log:13, 13-verify-package.log:13); the stamp list of one build and the check list of the next differ in key[0] alone, all 7542 tree entries the same, and the key lists differ only in these two names, in the 43 gated steps (diffs.txt:102-127). The same replay with only the six older names (main; E1 on 4 CPUs with umask 022; E2 in an ubuntu:26.04 container with the runner's paths) ran it once. E3: the same pair in two builds skips, a new pair runs, the pair taken out runs again with the first key (diffs.txt:26-78). The host chains (b15/integration/MERGE-LOG.md) set only the six older names (V), so they skipped (I). Not the cause: a step writing into R_HOME, <prefix>/bin or build/R-4.6.2 (V on linux x64 by the replay; I on macOS, where no host ran contract, pkg-parity or recommended), F64's lazy fetch (V: linux and macOS fetch nothing), SOURCE_DATE_EPOCH, PATH, ZIG_BIN, caches, the toolchain archives (V, forensics H3 to H9), pixi 0.84.2 against 0.85.0 (V, the replay ran 0.84.2), a re-run install step as in F54 (I, forensics H12) |
| F66 | V | **Nothing the gated steps run reads a GITHUB_* name.** In R 4.6.2's whole source tree, as the build extracts and patches it (5127 files, `grep -rI` and `grep -ra`), the only one is GITHUB_PAT, in tools' URL checks: `.check_url_db_personal_access_tokens()` and the curl handle for https://github.com/ URLs (src/library/tools/R/urltools.R:871, :1024), which R CMD check calls on a package's URLs and the bootstrap only defines (I: it calls no URL check); leaving it out of the bootstrap also keeps a token out of it. rzig, bootgate and fsops (zigbuild/tools), the other programs the gated steps and winDlltool's step start, name none (impl/delta/cf/logs/f66-grep.log, impl/logs/f66-urltools.txt). In runner 2.338.2 every name that changes from step to step is a GITHUB_<NAME>: GITHUB_ACTION and each file command's path come from its `github` context (FileCommandManager.cs:71), which it exports as GITHUB_<NAME> (GitHubContext.cs:52-67); a file command it adds later would be one too (I). Its ACTIONS_* and RUNNER_* names are the same in every step of a job (forensics H6) |
| F67 | V | **The fix in a CI replay on delta, with both zigs** (b15/cxf2/impl/delta/, its script impl/scripts/lane.sh: the replay's emulation of build-r.yaml's ubuntu-latest default leg, with all eight per-step names new in every step and a step's GITHUB_ENV passed to the later ones). A fresh clone of 1f304a99 with 108 and this build.zig (sha256 dc569583a79d) applied, pixi 0.84.2, lock 1cf4c9cd521a before and after, SOURCE_DATE_EPOCH 1796191889, R_ZIG_BOOTGATE_LIST=1, the CI toolchain archives of run 46824357029 (cf) and of upstream-zig run 46824338622 (up). cf runs the env's zig; up runs fetch-zig's ziglang through ZIG_BIN, which a step writes to GITHUB_ENV as build-r.yaml's upstream step does. In both, every step exits 0: rzig-test, build (the bootstrap runs: cf/logs/07-build.log:29, up/logs/08-build.log:31), verify-tree, smoke, contract, pkg-parity, check ("bootstrap inputs unchanged since 2026-12-02 06:11:29 UTC: not running it again": cf 12-check.log:10, up 13-check.log:10), recommended (cf only, as upstream-zig.yaml asks for none), hermetic, verify-package (skips: cf and up 15-verify-package.log:10). bootgate's stamp list of each zig build equals the next one's check list (3 keys, 7542 entries), and no key list has a GITHUB_* entry (cf/results.txt, up/results.txt). The replay differs from CI in `pixi run --locked` for plain `pixi run`, no Rscript-launcher step, and up's SOURCE_DATE_EPOCH (1796191889, CI's upstream run 1796191896); none of them changes between steps (I). Controls, each in a new step: a new GITHUB_PROBE_NEW=1 skips (23-n7-github-new-build.log:10); a new R_ZIG_PROBE=1 runs the bootstrap (24-n8:13; all 43 gated steps hold it, key[0] changes) and skips with it again (25-n9:10); without it the bootstrap runs once more, with the first key again (26-n10:13), and verify-package then skips (27-n11:10); touching build/R-4.6.2/src/library/base/R/zzz.R runs it (21-n5:13; the lists differ in that entry's mtime alone) and check then skips (22-n6:10). toolchain-test with a new local zig cache: 32/32 steps, 109/109 tests, both zigs (30-toolchain-test-fresh.log); `zig fmt --check build.zig zigbuild/tools/bootgate.zig` clean with both zigs (cf 05-fmt.log, up 06-fmt.log). The script's own retries are in the logs too: 04 (up 05) fmt before the array's alignment was fixed, n1 and n2 run without their variable (repeated as n7 and n8), 29 a cache flag zig 0.17 lacks. Not run: macOS, linux-aarch64 and Windows (CI) |
| F68 | V | **CI round 2 (head 65671a6; build-r runs 47035215638 (the pull request's), 47035226617 and 47035230332, upstream-zig 47035215660): 110 holds for verify-package, not always for check.** verify-package prints "bootstrap inputs unchanged ...: not running it again" on 54/54 legs, and check on the 17 macOS legs read, but check ran R's bootstrap again on 5 of 26 linux legs (47035215638's job 144025153373 ubuntu-latest/openblas, L3881; 47035226617's 144059298868 ubuntu-24.04-arm/minimal, L3530, and 144059298688 ubuntu-latest/openblas, L3870; 47035230332's 144084204435 ubuntu-24.04-arm/default, L3903; upstream-zig's 144021220249 ubuntu-latest/default, L3908) and on 11 of 26 Windows legs (144025153350, 144025152663, 144059298923, 144059298405, 144059298815, 144059298970, 144059299011, 144084204554, 144084205822, 144084205554, 144084205273). It varies across OS, variant and run (47035230332's ubuntu-latest/openblas skipped where the other two runs' ran it) and happens only in the first gated step after the build, never in verify-package; such a linux check took 168 to 233 s, against 85 to 122 s. F64's lazy cairo fetch does not explain the Windows ones: 144059298970 and 144084205822 fetched nothing and ran it (L4596, L4589), and 144025152728 fetched and skipped. The logs cannot say which key entry changed, as R_ZIG_BOOTGATE_LIST was off (b15/ci2r/critic/, build-linux/bootstrap.tsv, build-windows/bootstrap.tsv). Cause open (I: a step that writes into the gated tree, or changes another input of the key, unordered with the stamp, so that the stamp sometimes records a state the build then leaves). Round 3 keeps bootgate's lists (R-D54) |
| F69 | V | **F68's cause: zig 0.17.1's cache runs a step again after a racy input, and bootgate keyed on what that rewrites.** (1) zig 0.17.1's Cache (std/Build/Cache.zig, in the build runner and in the compiler) stores a declared input whose mtime is not older than the file system's clock at the step's cache check as mtime 0, inode 0 (setStat, isProblematicTimestamp); on the next build that input's stat differs, checkInputPath hashes it and compares the hash with the input's own digest, which addInputPath never fills, so the step misses with the same bytes (a discovered input keeps its old digest and hits: checkDiscoveredPath). On omega a WriteFile input given the same bytes and another mtime runs the step again (b15/n1524 zt.log E1). (2) Round 3's lists (build-r 47158556967, upstream-zig 47158557098, dispatches 47158575322 and 47158580169; b15/n1524/part1-table.tsv): check ran the bootstrap on linux 5 of 26 legs, Windows 8 of 22, macOS 0 of 26 (13 of 74; b15/ci3r/read-build/cxf2.tsv); in every one the key lists are equal and only tree entries changed, with new mtimes at equal sizes: on linux the same 71 files (installStaticTree's stage WriteFile), on Windows the 10 top-level headers (11 with full's libintl.h; the include WriteFile) in 7 legs, and in 47158575322's windows-11-arm/minimal key[1] (the staged payload's o/ dir) and the 10 binaries of bin/x64 and modules/x64 (its verify-package ran it too). Which input each CI leg found racy is I, from these shapes and the hosts' manifests in (3) and (5): no CI run kept zig's manifests. (3) The delta VM, round 3's tree, CI-shaped (b15/n1524/vm-ev/n1): after the build two manifests held a racy input, the include WriteFile's (geninc's Rconfig.h) and the R.dll import stub's dlltool step's (R_stub_lib.def); check's zig build ran both again (same digests), then the links that take R_stub_lib.dll.a (Rblas, Rlapack, Rgraphapp), and, as Rgraphapp's link landed in another o/ dir, R.dll and every DLL and EXE after it (19 new manifests); bootgate's check list differed from the stamp in key[1] and 20 entries, round 2's C-3. (4) The relinked binaries differ in 20 bytes: zig links with -DEBUG -PDB:<o dir>\<name>.pdb -PDBALTPATH:<name>.pdb -BUILD-ID:NO -BREPRO (the linker line kept in R.pdb); the .pdb holds the objects' random temporary names (zig-cache tmp\<random>-a.obj) and the o/ dirs, lld's GUID is a hash of it, -BREPRO's timestamp a hash of the binary with that GUID. Two builds of one DLL in fresh caches at one path differ in these 20 bytes, and stripped they are equal (b15/n1524/vm-ev/v2). (5) The same inputs touched (same bytes, new mtime) give the same reruns: omega's check ran it with CI's 71 paths (b15/n1524/omega-ev/C), the VM's with key[1] and the 20 entries (vm-ev/c1; its key[0] also changed, from the harness's own variables). Hosts write racy inputs at other rates: a WriteFile copying a file another WriteFile wrote just before ran again in the second build in 0 of 6 trials on omega (btrfs) and 17 of 20 on the VM (NTFS; b15/n1524/vm-ev/v3); omega's R build left no racy input, the VM's two; CI's check reran on windows-11-arm 7 of 9, windows-latest 1 of 13, ubuntu-24.04-arm 4 of 13, ubuntu-latest 1 of 13 (I: the file clock's tick) |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D53 | how GitHub's per-step names stay out of the bootstrap's key (F65) | (a) GITHUB_ARTIFACTS and GITHUB_ARTIFACTS_LIST added to volatile_env, the smallest change (the replay's E5 probe: three later builds skip); **(b) every GITHUB_* name left out by prefix, as PIXI_* already is, the six names leaving the list**; (c) the gated steps get an allowlist of variables instead of the caller's environment less a denylist; (d) CX-F2 recorded as open, no code change | (b) is as small as (a) and also covers the runner's next per-step name, which would be a GITHUB_* name too (I, F66); with (a) the runner's next file command breaks it again and nothing in CI fails, as in this round: it costs two bootstraps a leg and ships the tree of a bootstrap that verify-tree, smoke, contract, pkg-parity and check never saw. (c) would make the key independent of whatever starts the build, but needs a per-OS list (Windows' SystemRoot, TEMP, PATHEXT, ...) and a CI round on six platforms for what (b) already does. (d) keeps three bootstraps on every linux and macOS leg (two on the openblas legs). None weakens the gate: a name left out of the key is also left out of the environment the R steps (Boot.r) run with, so the key holds every variable they get; the file-op steps (Boot.cmd) keep the build's environment and are not in the key, as before 110, and read none (I). R's sources and any other variable still run the bootstrap (F67's controls); the staged payload and the tree's libraries are in the key by design (key[1], the tree digest; I). With (b) a caller's GITHUB_TOKEN also stays out of the R steps and of the key's list (R_ZIG_BOOTGATE_LIST). The user's choice (b), 2026-12-02 (b15/DECISIONS.md, R-D53) |
| R-D54 | round 3 and check's remaining reruns (F68) | (a) hold round 3 for a diagnosis and a fix (a commit 113 with 112, one sha); **(b) push round 3 with 112 and a diagnostic: build-r.yaml turns R_ZIG_BOOTGATE_LIST on for the job and uploads bootgate's lists after the build and after check, so that round 3's reruns name the entry that changed; the gate records the reruns as open; the fix in a later round (backlog N15-24)**; (c) push 112 alone and record the reruns as a known intermittent item | The user's choice (b), 2026-12-03 (b15/DECISIONS.md, CXF2-R2). The lists are in zig's local cache, outside R's tree, and the switch is not in the key (volatile_env, BLD-4), so they change no built byte and run nothing again (I: no CI run with them yet). A rerun costs about 1.5 to 2 minutes of check, and the base archive is then the tree of check's bootstrap, not the one verify-tree, smoke, contract and pkg-parity tested (as F65 says of round 1); verify-package skips on every leg |
| R-D55 | how the bootstrap stops running again after zig's cache reruns a step (F69) | **(a) bootgate keys on bytes: each tree file by its SHA-256 instead of its mtime, the staged payload and bootgate.exe by their contents instead of their o/ paths (its command line names keys, taken as text, and paths, taken by contents, apart), through a cache of each file's digest by path, size and mtime beside the stamp: a build hashes only the files whose size or mtime changed, and a file whose mtime is within 2 s of the cache's time (the file system's clock when the run that wrote the cache began) again on every run, as git treats a racy index entry; and R's binaries stripped on Windows too (newCMod), so a relink gives the same bytes**; (b) bootgate on bytes alone, Windows keeping its .pdb; (c) build.zig avoids the two racy edges seen (geninc's headers installed without the include WriteFile's copy, the import stub in one step); (d) zig upstream only (checkInputPath to compare with the previous digest, as checkDiscoveredPath does); (e) recorded as known | (a) covers every shape of F69 and any step zig's cache reruns, with no zig change. Hashing every file on every gated build, the first form of (a), took 0.68 to 0.97 s per bootgate run on omega and 3 to 4 s on the delta VM, against 21 to 39 ms and 132 to 163 ms keyed on mtimes (V: b15/n1524/omega-ev/P and vm-ev/t1, vm-ev/n1; zig build --summary all); with the cache a build that changed nothing spends 36 to 65 ms per run on omega and omicron and 189 to 271 ms on the VM (V: round 4's checks, below). A file whose bytes change while its size and mtime are set back as they were keeps its cached digest until its stat changes (I; zig's install step, updateFile, does not copy such a file either: compiler/Maker.zig:3963, std/Io/Dir.zig:710-712 of zig 0.17.1). Stripped, R's Windows DLLs and EXEs have no CodeView record (the .pdb was never installed) and a relink gives the same bytes (V on the VM, below); that this also removes the PE part of N15-4 (round 2: dispatches 47035226617 and 47035230332 gave Windows archives whose 182 PE members differed in these 20 bytes) is I until two dispatches' Windows archives are compared. (b) leaves the relink shape (1 of 13 CI reruns, 4 of 4 on the VM in round 2). (c) leaves any other producer and consumer one clock tick apart. (d) is still worth a report (N15-30), and both zigs would need the release. The user's choice (a) with the digest cache ("Content hash + cache"), 2026-12-04 (b15/DECISIONS.md) |

- **build.zig** (series 110): volatile_env loses the six GITHUB_* names;
  volatile_env_prefixes (`PIXI_`, `GITHUB_`) replaces
  volatile_env_prefix, and dropVolatileEnv leaves out every name with
  one of them (hasVolatilePrefix), in the gated R steps and winDlltool's
  step alike.
- Not checked here: macOS, linux-aarch64 and Windows, which take the
  same code path (the key holds the environment on every OS: I), and
  the next CI round is where check and verify-package should print
  "bootstrap inputs unchanged ... not running it again". On Windows, winDlltool's step
  held the two names too, so it ran again in every CI step (I); PKG-2's
  F64 (the lazy cairo fetch) still makes a new checkout's second build
  run the bootstrap there until its option (a) is taken.
- Round 2 (F68): verify-package skips on every leg, check on most;
  check still runs the bootstrap on some linux and Windows legs, at
  random. Round 3 keeps bootgate's lists to find why (R-D54, N15-24).
- The host chains on tree ef5f87c3 (65671a6 with 112; 2026-12-03,
  b15/final/chains-r2-consolidated/mergelog-r2.md C-2, C-3; V): linux
  and macOS replays with the eight per-step names, new in each step,
  ran it again in none of 32 gated steps (omega 12, linux-aarch64 7,
  omicron 13). On delta's Windows VM each new flavor's second build ran
  it again, 4 of 4. In RA's lists the build's and check's key lists are
  the same (0 GITHUB_ entries); check's list differs from the build's
  stamp in key[1] (the staged payload directory) and in 20 tree entries
  with new times at equal sizes (R.dll, Rblas.dll, Rlapack.dll,
  Rgraphapp.dll, the front ends R.exe, Rcmd.exe, Rscript.exe and
  Rterm.exe, 10 headers, two modules; mergelog-r2.md:112-114); 10
  base-package DLLs in the payload have other bytes at equal sizes
  (for utils.dll and winCairo.dll only the PE TimeDateStamp and build
  id: F60's open item (3)). kappa's B
  verify-package ran it again too. F63's shape, without F64's lazy
  fetch (minimal fetches nothing and ran it); one cause with CI's PE
  build-id difference is I. Round 3 found the cause: F69.
- Round 3's lists name the cause (F69); R-D55 (a) with the digest cache
  is commit 115 (round 4). Checked on round 3's tree with it, CI-shaped
  (a new GUID per step for GitHub's per-step names,
  R_ZIG_BOOTGATE_LIST=1, SOURCE_DATE_EPOCH 1796317582, dispatch
  47158575322's toolchain archives, `pixi --locked`, lock 3e8d3cdbbc30
  before and after), and against round 3's tree alone (6db481e) on the
  same hosts; evidence b15/fixround-r4/topics/n1524/ (ev/omega, ev/vm,
  ev/mac, ev/arm; zig build --summary all and bootgate's lists, with
  the new *.hashed.list):
  - A build that changed nothing: bootgate's check and stamp take 47
    to 65 ms each on omega (6db481e: 29 and 39), 36 to 54 ms on
    omicron osx-arm64 (30 and 26), 189 to 271 ms on the delta VM and
    291 to 400 ms on the win11-arm VM; the delta VM's first such build
    after the build found the 10 top-level headers written again by
    zig's include WriteFile, with new mtimes (F69's Windows shape):
    6db481e ran the bootstrap for them (113 s), 115 hashed them again
    and skipped (7.4 s). A first build hashes R_HOME, the launchers and
    R's sources (6210 files, 155 MB on omega; 6232, 191 MB on the VM)
    in 0.99 s on omega, 0.72 s on omicron, 3 s on the VM and 6 s on the
    ARM VM, and the stamp what the bootstrap wrote (0.42, 0.29, 1 and
    2 s), where 6db481e took 21 to 173 ms.
  - The racy inputs zig's cache had stored given a new mtime with the
    same bytes (geninc's headers, the R.dll import stub's
    R_stub_lib.def) and base's zzz.R: zig ran the stage WriteFile again
    (omega, omicron: 71 files installed again) or the include
    WriteFile, the stub, 10 links into new o/ dirs and the staged
    payload into another o/ dir (both Windows VMs: 819 files hashed in
    0.9 and 1 s); check skipped on all four hosts, and verify-package
    on omega and the delta VM, where 6db481e ran the bootstrap (a
    build: omega 111.5 s, omicron 63 s, the delta VM 114.5 s; with 115
    on omega 12.5 s). On both Windows VMs R.dll, Rgraphapp.dll and Rterm.exe
    have one SHA-256 in two o/ dirs and the tree, and the payload the
    same contents digest in both o/ dirs.
  - A one-byte change of R_ext/stats_stubs.h (same size; stats' rcont.c
    includes it) runs the bootstrap (omega, the delta VM, omicron); the
    next build skips.
  - rzig-test 277/277 (the delta VM 246, 31 skipped) with bootgate.zig's
    7 tests (fsops' and bootgate's 2: the cache's stat, racy and
    set-back cases; keys and paths),
    zig fmt, verify-tree, smoke, contract (333 cases on the VM),
    pkg-parity and R's make check pass.
  - The first form failed on Windows and was fixed before these runs:
    the cache's temporary file was opened write-only, so its stat was
    denied (AccessDenied); the tests set mtimes through
    Dir.setTimestamps, which zig 0.17.1 does not implement on Windows.
  - Not checked: linux-aarch64, macOS x86_64, upstream zig (CI round
    4). The bootgate-lists steps stay for round 4 (the main session's
    default).

## C-1: the same archive bytes on any host (round 4, 2026-12-04)

The host chains of round 2 made other group archive bytes than CI at
CI's SOURCE_DATE_EPOCH on two hosts: omega (linux-64: the three groups,
two wheels) and omicron (the macOS build-tools group)
(b15/final/chains-r2-consolidated/mergelog-r2.md, C-1). Diagnosed in
b15/c1/ (notes, omega-out/, omicron-out/) and reviewed in
b15/review-c1/: no CPU, path or time leak; on linux only the members'
modes (F70), on macOS the SDK version that make and zip record
(F71). The user chose "Fix both" (R-D56). Round 4's tests:
b15/fixround-r4/topics/c1/ (notes.md; ev/ below).

| id | tag | finding and evidence |
|---|---|---|
| F70 | V | **The members' modes followed the build host: its umask, and on Windows Python's stat.** zig build installs the toolchain tree's directories and many of its files with the mode the umask leaves: omega's tree under umask 0002 has 2596 files 0664, 11 files 0775 and 1407 directories 0775, where umask 0022 gives 0644, 0755 and 0755 (ev/logs/omega-tree-modes-u002.txt, -u022.txt). package-standalone.sh's tar had no --mode (6db481e's line 79), so omega's three linux-64 group archives under 0002 differ from CI's in members' modes alone (b15/c1/cmp-omega.txt), and make-wheel.py wrote each file's os.stat mode into its wheel member (lines 815, 838, 1030). On Windows os.stat gives 0666, or 0777 for an .exe, .bat, .cmd or .com: CI's win_amd64 and win_arm64 wheels r-zig, r-zig-build-tools and r-zig-recommended hold such members (1441, 113 and 681 on win_amd64; 1423, 113 and 681 on win_arm64). Every other CI member is 0644 or 0755, each directory 0755, with no symlink or hard link: dispatch A's (47158575322) 38 tar archives, 172,638 members (the toolchain groups of all six platforms, the two Windows compilers archives included, and the minimal, slim and full base and recommended archives of linux-64, linux-aarch64, osx-64 and osx-arm64), and its 24 linux and macOS wheels, 10,626 members (ev/logs/ci-modes-dispatchA.txt, ev/scripts/ci-modes.py). The Windows .zip archives are zip's, not tar's: their members are 0644, 0755 and directories 0755 as MSYS2 reads the tree, and this round does not change them. **Tested** (tree 65635a08: 6db481e with this commit's code and the next one's, the macOS make and zip target; lock 3e8d3cdbbc30 before and after every run): omega, toolchain.yaml's linux-64 job (toolchain-test, package-toolchain, verify-toolchain) at umask 0002 and at 0022, each in a new directory with its own caches, then the minimal base and recommended archives and the six wheels from CI's minimal trees (dispatch A), which under 0002 first got g+w (2638 entries, as a tree built under that umask): both give CI's bytes for the three groups (build-tools 89242ef50f00, compilers 955d79370e78, extras 307fbe8968f9), the base (63a45659644a), the recommended archive (1914c8286ca3) and all six wheels; 6db481e's two scripts on the 0002 trees give other bytes for the three groups (round 3's: 4b743c60a348, 48b8959a00ed, 0c165ac5ff88), the base and four wheels (ev/logs/omega-vs-ci.txt, ev/omega/run.log). conda-forge's GNU tar 1.35 with --mode=u=rwX,go=rX,a-s: a file with any execute bit (0501, 0555, 0611, 0655, 0700 to 0777, setuid and setgid ones) is 0755, any other file 0644, every directory 0755 (0500, 1777 and 2775 too), with no setuid, setgid or sticky bit left (ev/omega/run.log, "#### extras"). Delta's win2025 VM (win-64): package-standalone.sh runs MSYS2's GNU tar 1.35 (/usr/bin/tar, ahead of System32's bsdtar on PATH), which takes --mode; its compilers .tar.xz is CI's bytes and 6db481e's script's (f4bd00fabd30), the build-tools and extras zips are CI's (5146dc11231e, c1ca39f1c9d7). From CI's minimal trees 6db481e's make-wheel.py gives CI's six win_amd64 wheels; this round's gives the same bytes for r-zig-compilers, r-zig-extras and r-zig-toolchain, and for r-zig, r-zig-build-tools and r-zig-recommended bytes that differ only in the central directory's external attributes of 1441, 113 and 681 members, 0666 to 0644 and 0777 to 0755 (ev/logs/win-compare.txt, ev/logs/win-run.log). pip reads a wheel member's mode only to add +x when it has an execute bit, which is a no-op on Windows (pip 26.2.2, _internal/utils/unpacking.py:103-115, operations/install/wheel.py:371-372): so an install does not see the change (I: not run) |
| F71 | V | **macOS make and zip took the build machine's SDK.** zigbuild/make/build.zig:93-95 and zigbuild/zip/build.zig:71-73 (6db481e) gave a macOS host's query only os_version_min 13.0. zig 0.17.1 counts such a query's ABI as native (lib/std/Target/Query.zig:403-408, isNativeAbi: no os_tag and no abi), and for a native ABI LibCDirs.detect takes the system's libc, on macOS the SDK xcrun names, and falls back to zig's own darwin files only when there is none (lib/std/zig/LibCDirs.zig:38-60). So make and zip were compiled and linked against the build machine's SDK and record its version in LC_BUILD_VERSION: CI round 3's build-tools archives (dispatch A) have sdk 26.5 on macos-latest (osx-arm64) and 15.5 on macos-15-intel (osx-64), omicron's had 26.4, and the UUID and the code signature follow (ev/logs/ci-macho-buildtools.txt; b15/review-c1/machover.txt; b15/c1/omicron-out/). With os_tag .macos the ABI is not native: zig uses its own headers and libSystem.tbd (lib/libc/darwin, whose SDKSettings.json is {"Version":"27.0"}) on any host, as round 3 saw on omicron with no SDK at all (DEVELOPER_DIR invalid: b15/c1/results.tsv). **Tested** (tree 65635a08, lock 3e8d3cdbbc30): omicron (macOS 26.4.1, Command Line Tools SDK 26.4), toolchain -j2 and verify-toolchain in four new checkouts, each with its own zig caches: osx-arm64 native and osx-64 under Rosetta, each with the SDK and with DEVELOPER_DIR invalid (xcrun: "missing DEVELOPER_DIR path"). make and zip record minos 13.0 and sdk 27.0 in all four, and the SDK makes no byte of difference: osx-arm64 make 4c0af1935ea8 and zip e97fc9f4a121, osx-64 make 10aa30f64ab5 and zip ec676427c8e4, with and without it; the build-tools group archived with package-standalone.sh's tar flags, ed8f1492ae39 (osx-arm64) and 06ccc7ad72f0 (osx-64), likewise. make is also the bytes of omega's cross build from linux with the same build files (-Dtarget=aarch64-macos, x86_64-macos); zip differs from that cross build only in its compiler string, which conda-forge's linux zig gives as "Clang 22.1.8 (https://github.com/conda-forge/clangdev-feedstock ...)" and the macOS one as "Clang 22.1.8" (ev/logs/zip-mac-vs-cross.txt). verify-toolchain passes in all four (dependencies the system's, minos <= 13.0); make runs a makefile and zip writes and lists an archive on both arches; the osx-arm64 binaries keep their ad hoc signature (codesign -v), the osx-64 ones have none, as CI's (ev/mac/run.log, ev/logs/mac-macho.txt). The osx-64 copy's pixi.toml names only osx-64, which `pixi install --locked` refuses with the repository's lock ("lock file not up-to-date with the workspace"); it then ran --locked with a copy of the lock that keeps only osx-64's entries, verbatim (ev/scripts/prune-lock.py, be972129bd07; its osx-64 lists and package records equal the repository lock's) |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D56 | the archives' bytes on any host (C-1: F70, F71) | **(a) fix both: tar --mode=u=rwX,go=rX,a-s in package-standalone.sh and modes 0644/0755 in make-wheel.py; macOS make and zip built with zig's own SDK files, not the host's**; (b) one of the two; (c) neither, CI's bytes the only reference | The user's choice (a), 2026-12-04 (b15/DECISIONS.md, "C-1 fix"). A member's mode then comes from the rule, not from the host. CI's tar archives and its linux and macOS wheels keep their bytes (F70); the Windows wheels r-zig, r-zig-build-tools and r-zig-recommended change once, 0666 and 0777 to 0644 and 0755, which pip does not act on there (I); macOS make and zip change once, to zig's sdk 27.0 (F71) |

- **scripts/package-standalone.sh**: tar_repro gains
  `--mode=u=rwX,go=rX,a-s`; the comment says the rule, why, and that
  the Windows compilers archive goes through MSYS2's m2-tar (F70).
  The .zip path (Windows) is unchanged.
- **scripts/make-wheel.py**: write_wheel writes each member's mode as
  0755 when it has an execute bit, else 0644, and says why; the RECORD
  and the file data are unchanged.
- **zigbuild/make/build.zig, zigbuild/zip/build.zig**: a macOS
  host's query names the OS (os_tag = .macos) besides the 13.0 floor,
  and the comment says why (F71). R's own build (build.zig) keeps the
  SDK.
- Not checked here: win-arm64 (the same MSYS2 tar and make-wheel.py
  path: I), CI's macOS runners and CI itself (round 4).

## F-R3-1: an ERR trap on the windows-11-arm legs (PR #61 round 4, series 121, 2026-12-04)

In CI round 3 (head 6db481e) two windows-11-arm pixi tasks ended with
status 1 and no message: stress dispatch 2's tree leg (run 47158542943,
job 144449320260), `zig="$(pixi run -e stress fetch-zig)"` under Git
bash, 5.4 s after pixi's task line and before fetch-zig's "downloading"
line (b15/ci3r/logs/144449320260.log L480-489); and build dispatch A's
full leg (job 144474772498), `pixi run -e full verify-tree` under pwsh,
3.3 s after "== verifying the installed tree"
(b15/n1524/joblogs/144474772498.log L1987-2003). The omicron
win11-arm VM ran the first step 55 times and 3 x 1500 command
substitutions with no failure, with files for stdio, not pipes
(b15/final/chain-winarm-vm-r3/critic/mergelog-winarm-vm-r3.md). Two
hypotheses (b15/final/chain-winarm-vm-r3/static/): H1, m2 bash cannot
write to its stderr, so the first write ends the script under set -e
and its message is lost on that stderr; H2, the child of a command
substitution exits 1 with no message and set -e ends the script on the
assignment. Tests: b15/fixround-r4/topics/trap/ (omega: ev/omega/p1-sem.log,
p2-matrix.log, p3-volatile.log, p3b-keylist.log, p4-lint.log; delta's
Windows VM: logs/delta/, ev/delta/).

| id | tag | finding and evidence |
|---|---|---|
| F72 | V | **The trap records the command that ends a script, prints nothing and changes no exit status; a dead stderr pipe on Windows kills m2 bash with SIGPIPE before any ERR.** omega (the default env's bash 5.3.0, lock 3e8d3cdbbc30 before and after): 27 scenarios, each with 6db481e's env.sh, the new one with R_ZIG_ERRTRAP_DIR unset and set (ev/omega/p1-sem.log): the same exit codes, stdout and stderr in all three (only S01b, which prints `$-` and the ERR trap, differs when set); no file when unset, and when set none for the passing runs, `&&`, `\|\|`, `if`, `while`, `set +e`, a failure inside a command substitution or a process substitution, `local x="$(false)"` and `exit 3`; one record for `x="$(false)"` (at the script's line 2, rc=1), `x="$(exit 2)"` (rc=2), a failure two functions deep (chain g, f, main with their lines), a sourced file, a subshell, a pipeline (pipestatus "1 0"), `(exit 7)` (rc=7), a command not found (127), `(( n ))`, a nested script (two records), and a cygpath that exits 1 with no message, which ends 6db481e's env.sh silently: the record names `ROOT="$(cygpath -u "$ROOT")"` at env.sh:64, H2's shape. A closed stderr gives "printf '' >&2 failed, fd 2 none"; a stderr pipe whose reader is gone passes that probe, as `printf ''` makes no write(2) (strace), and the record names the failed `echo ... 1>&2` when SIGPIPE is ignored; with SIGPIPE's default bash dies of it (141) and no record is written. A missing or read-only directory: no record, no output, same status. Real tasks with the three env.sh (ev/omega/p2-matrix.log): fetch-zig, unpack-toolchain, verify-toolchain, build, verify-tree, smoke and rzig-test pass with the same exit codes and outputs (rzig-test's stderr differs in zig's step timings only) and no file; verify-tree on a missing tree exits 1 with its message and no record (an explicit exit); fetch-zig with a silent failing cygpath on PATH exits 1 with no message in all three, and the set run's record names env.sh:64 (chain source@scripts/env.sh:64 main@scripts/fetch-zig.sh:22). bootgate (ev/omega/p3-volatile.log, p3b-keylist.log): with 6db481e's build.zig a build with the variable set ran R's bootstrap again ("initializing class and method definitions"); with the new build.zig the builds with it set skip ("bootstrap inputs unchanged") and the key list (748 lines) has no R_ZIG_ERRTRAP_DIR. Cost of errtrace in command substitutions, which bash then no longer execs in place (one fork more each, strace: ev/omega/p5-fork.log): 4000 `$(...)` 6.9-7.0 s unset, 8.5-8.6 s set (omega). delta's Windows Server 2025 VM (win-64, m2 bash 5.3.20, Git bash 5.3.15, pwsh 7.6.10; round 3's toolchain groups and slim base archive of PR run 47158556967; launch.ps1 gives the shell pipes as Runner.Worker does, with the runner's pwsh and Git bash command lines; logs/delta/vm-tests.log): the workflow step itself exits 0 and writes `R_ZIG_ERRTRAP_DIR=D:\a\r4-trap\rt\errtrap` to GITHUB_ENV, and fsutil prints both volumes (NTFS there; a missing drive prints "Error 3" and the step still exits 0); fetch-zig under both parents and verify-tree under pwsh (twice) pass with no file, and the same rc and output as unset (verify-tree 82.9-86.5 s either way); an injected `x="$(exit 1)"` (fetch-zig.sh with it at line 23) exits 1 with no message in both parents, unset and set alike, and the set runs' record says "at: scripts/inj-fz.sh:23", "command: x="$(exit 1)"", "fd 2 pipe", pwd D:\a\r4-trap\src, for the directory as D:\..., D:/..., /d/..., d:\... and a path with a space. 100 `$(uname -s)`: 2.48 s unset, 3.30 s set. A stderr pipe whose reader is closed (at the start, or 1.5 s in): the step exits 1 with no stdout and no record in both parents (logs/delta/vm-tests2.log), F-R3-1's symptom; inside, m2 bash died of SIGPIPE (status 141 to a bash parent; the step's status was 1), and with SIGPIPE trapped or ignored the same write fails with status 1 and the record names it (logs/delta/vm-tests3.log). Not run: windows-11-arm (the omicron VM was in use by another topic); the trap in a CI run |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D57 | what round 4 does about F-R3-1 (cause open) | **(a) a diagnostic ERR trap in scripts/env.sh, on only when R_ZIG_ERRTRAP_DIR names a directory, set by the windows-11-arm legs of build-r.yaml and stress.yaml to $RUNNER_TEMP\errtrap and uploaded if the job fails, plus `fsutil fsinfo volumeinfo` of C: and D: once per job**; (b) the steps on the VM 100+ times under a launcher with pipes; (c) rerun and keep it open; (d) a retry wrapper on windows-11-arm steps | The user's choice (a), 2026-12-04 (b15/DECISIONS.md, "User answers (~00:20Z 2026-12-04)"). It rides the round's CI and costs nothing elsewhere: unset, no trap is set; set, it prints nothing and changes no status (F72). (d) would hide real failures; (b) may not reproduce on another host; (c) gives no evidence. What a failed windows-11-arm leg's errtrap-* artifact will say: a record with `x="$(...)"` or another assignment and rc 1 is H2, the line and the substitution named (a child that died of a signal shows its status, 141 for SIGPIPE); a record whose command writes to stderr is H1 with SIGPIPE ignored; a leg that failed with no record means bash ended without a failed command: a signal, as SIGPIPE on its own write to a dead stderr (F72: the F-R3-1 symptom on delta's VM), an explicit exit, or pixi itself. The fsutil lines say whether D: is ReFS (runner-images #15315). A SIGPIPE trap that writes a record and dies of SIGPIPE again would show H1 too, but in a signal trap bash's LINENO is 1, and a builtin's write to a broken stdout would then print "write error: Broken pipe" where bash now dies silently (V, bash 5.2: ev/gamma-sigpipe/README.txt): not taken here, a menu after round 4 |

- **scripts/env.sh**: the trap, set right after `set -euo pipefail`,
  before env.sh's own command substitutions (cygpath, uname, sed):
  `set -o errtrace` and an ERR trap whose handler writes only in the
  script's own shell with errexit on (`$-` has e, BASH_SUBSHELL 0),
  each record: time (UTC), rc, PIPESTATUS, file and line, command,
  call chain (FUNCNAME@BASH_SOURCE:BASH_LINENO) and the three arrays,
  PID, PPID, BASHPID, the stderr probe and fd 2's type, $0, PWD, bash's
  version, `$-` and EPOCHREALTIME. The directory through `cygpath -u`
  when cygpath is there (the raw value if it fails).
- **build.zig**: R_ZIG_ERRTRAP_DIR joins volatile_env (as
  R_ZIG_BOOTGATE_LIST, BLD-4).
- **build-r.yaml, stress.yaml**: a first step on windows-11-arm (pwsh:
  the directory, GITHUB_ENV, fsutil for C: and D:, `exit 0`) and a last
  step `if: failure()` on windows-11-arm that uploads
  $RUNNER_TEMP/errtrap as errtrap-<env>-<os>[-upstream]
  (stress: errtrap-<env>-<os>-<dist>[-upstream]), 7 days,
  if-no-files-found: ignore. actionlint 1.7.12 with shellcheck 0.11.0:
  no finding before or after; env.sh's shellcheck findings are
  6db481e's; `zig fmt --check build.zig` clean.
- After round 4: the trap and the steps go with F-R3-1's fix, or stay
  while it is open (a menu then).

## CI round 4 on 7701375: the read and the user's decisions (PR #61, 2026-12-04)

Round 4 ran series 114 to 121 on head 7701375 (tree 51c6f6e63c42):
the pull request's build-r 47328506373 and upstream-zig 47328506235,
build.yaml dispatches A 47328519835 and B 47328523619, stress
dispatches 47328497556 (conda-forge zig, tree and conda), 47328502384
(upstream zig), 47328506721 (full), 47328511154 (openblas, five
runners) and the Windows on ARM probe 47328515439. Each table was read
row by row, with a critic's second reading (b15/ci4r/synthesis.md;
read-build/, read-stress/, topics/, critic/). chore-release-15/PLAN.md
has the gate's table ("Gate on 7701375").

- V: 177 jobs, 171 ran, 5 failed. PR windows-11-arm / full: R's
  reg-tests-1c (R4-N1); upstream-zig windows-11-arm / default: F73;
  B windows-11-arm / default: pkg-parity (F74, F75); stress dispatch 2
  macos-latest / tree and dispatch 3 macos-15-intel / tree / full: DNS
  (R4-N2). No row set had a missing, extra or mismatched row on the 29
  full legs; no timeout; arrow on macos-15-intel ok 5 of 5.
- V, the series: 115 met (check skipped R's bootstrap on 74 of 74 legs,
  verify-package on 58 of 58; A against B 0 differing PE, ELF or
  Mach-O members); 116 and 117 met for the modes (178 archives and
  wheels: 0644, 0755 and d755 only) and the macOS SDK fields (minos
  13.0, sdk 27.0), C-1 itself needs a host chain (R4-N4); 118 met for
  the report written whole (the unfinished path did not run); 119 met
  (the cache's place not shown by the logs); 120 met (foldconst
  fail-package on 10 of 10 macOS legs, ok on 19 of 19 others, win-64
  for the first time), with R4-N5; 121 met (an errtrap artifact for each
  of the 3 failed windows-11-arm jobs, each naming its script line; no
  silent exit), with R4-N3.

| id | tag | finding and evidence |
|---|---|---|
| R4-N1 | V for the failure, I for the cause | **reg-tests-1c's `stopifnot(t2/t1 < 30)` (R's tests/reg-tests-1c.R:54-62) failed with 40 on windows-11-arm / full (job 145040911874).** Windows' process time comes from GetProcessTimes in 15.625 ms ticks, floored to 0.01 s (sys-win32.c:189-192), so with t1 at the floor three ticks of t2 fail it. 2 failures in 22 windows-11-arm runs (rounds 2 to 4 and an earlier one, 2026-11-23), both exactly 40, on two images; never on windows-latest |
| R4-N2 | V | **Stress macOS legs lose downloads to DNS outages.** Dispatch 2 macos-latest / tree: the dependencies Biobase and abind download-failed ("Could not resolve hostname"), so the targets DESeq2, scran and rstan (!) were skipped; dispatch 3 macos-15-intel / tree / full: 12 such lines over about 12 minutes, 3 targets and 9 dependencies download-failed, 6 targets (!) skipped. 3 tries do not outlast it. No row failed for a build reason |
| R4-N3 | V for the gap | **121's trap does not cover every windows-11-arm job:** the toolchain jobs (toolchain.yaml, in build-r, upstream-zig and stress runs) and build.yaml's conda-package win-arm64 job set no R_ZIG_ERRTRAP_DIR, so a silent exit there leaves no record |
| R4-N4 | I for CI, V for the hosts | **C-1 (archive bytes across hosts) cannot be shown by CI:** it needs a host chain at the CI's SOURCE_DATE_EPOCH 1796384902 (omega's linux-64 toolchain groups, omicron's macOS build-tools) compared with dispatch A's shas (b15/ci4r/critic/A-tc.txt). Done after round 5's isolation tests: 6 of 6 host archives the same bytes as A (b15/fixround-r5/c1-host/notes.md) |
| R4-N5 | V | **foldconst's fixed-form half (fold77.f) was never compiled on macOS:** fold.f90 stops the package's build first on 10 of 10 macOS legs |
| R4-N6 | V for the shas | osx-64 and osx-arm64 extras archives have one sha (conda 9af904cbd6d5, upstream f11b156a9437): the extras look platform-independent (I) |
| R4-N7 | V for the pick | B windows-latest's OpenBLAS picked Haswell on an EPYC 9V45 (job 145095219806:1045-1046); linux picked Cooperlake on that CPU in round 3. Speed, not correctness |
| R4-N8 | V for the rename, I for round 3 | On 3 windows-11-arm legs check's stamp saw one zig-cache `o/<hash>` directory renamed with the same content digest; 115's byte key absorbed it, and it may explain round 3's windows-11-arm bootstrap reruns |
| R4-N9 | V | The Windows wheels record create_system 0 but carry Unix mode bits (make-wheel.py sets the bits only); harmless (I) |
| R4-N10 | V for the times | Some legs ran longer than in round 3 (macos-15-intel / minimal 62.7 to 80.3 min, UP windows-11-arm / default 37.6 to 57.5 min; longest 97.5 min): runner variance (I) |
| R4-N11 | V | windows-11-arm build legs ran on image 20261127.230.1 (round 3: 20261123.225.2); its toolchain jobs stayed on 20261123.225.2 |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D64 | R4-N1, reg-tests-1c on windows-11-arm | **(a) accept it as a known timing flake and rerun the leg**; (b) patch the test in our R; (c) let reg-tests-1c fail on windows-11-arm only; (d) report it to R-core | The user's choice (a), 2026-12-04 (b15/DECISIONS.md). R's tests stay as R ships them (CRAN compatibility); (d) stays possible |
| R-D65 | R4-N2, stress downloads during DNS outages | **a backlog row: a CRAN and Bioconductor source cache keyed by the package list, next wave (N15-32)**; retries with backoff | The user, 2026-12-04. The legs are rerun meanwhile |
| R-D66 | R4-N3, the trap's coverage | **the trap on every windows-11-arm job in round 5: toolchain.yaml and build.yaml's conda-package win-arm64 job** | The user, 2026-12-04 |
| R-D67 | R4-N5, foldconst's two halves | **split them in round 5: foldconst keeps fold.f90, a new local package foldconst77 holds fold77.f, its own row** | The user, 2026-12-04. Each half is then compiled on its own on every OS |
| R-D68 | how the conda-package job's variable reaches the recipe's build script | **(a) a recipe secret (`secrets: [R_ZIG_ERRTRAP_DIR]`)**; (b) no recipe change, conda-consume only; (c) `env:` with env.get | The user's choice (a), 2026-12-04 (b15/r5/small/verdict.md). rattler-build 0.80.1 clears the script's environment; a secret reaches build.sh, records only its name and keeps every build string (render and two full linux-64 builds, set and unset); (c) records the runner's path |
| R-D69 | stress.R reads the repository index when every target is a local row, and so fails offline | (a) a finding for a later wave; **(b) fix it in round 5: no index when all targets are local** | The user, 2026-12-04 |
| R-D70 | where the platform parts of R-D66 to R-D68 are checked | **(a) round 5's full CI: the win-arm64 conda-package and toolchain traps, foldconst77 on both macOS arches (fail-package expected)**; (b) omicron by hand first | The user's choice (a), 2026-12-04 |

R4-N4's chain (the same answer of the user, no id of its own) ran
after round 5's isolation tests: omega's linux-64 toolchain groups
(umask 0002) and omicron's osx-arm64 groups (umask 0022) at
SOURCE_DATE_EPOCH 1796384902, against b15/ci4r/critic/A-tc.txt. All
six archives (compilers, build-tools and extras on each host) are the
same bytes as dispatch A 47328519835 (V,
b15/fixround-r5/c1-host/notes.md).

Round 5 (series 122 to 129 on 7701375): 122 is this record; 123 F73
(R-D58); 124 F74 and F75 (R-D59); 125 F76 to F80 (R-D60 to R-D63,
R-D71); 126 R4-N3 (R-D66, R-D68); 127 R4-N5 (R-D67); 128 R-D69; 129
the host checks' results that came after the series was assembled
(C-1, R-D71's case) and the bundled font set's backlog row (N15-33).
Landing them as 129, not folded into 122 and 125, is my default
(2026-12-04, the round 5 review's option a): the trees 122 to 128 stay
the ones the hosts tested, and the records still land before CI. R-D66
to R-D69 have no section of their own: this table and their commits'
messages are their record. What round 5 has to show, beyond round 4's
rows: upstream-zig green (a tree_retry note and the holders report if a
rename is refused), pkg-parity green on every leg (F75's evidence if
it recurs), reg-tests-1c counted on every windows-11-arm leg, the
fonts and TLS checks on every OS, the stress rows curl, openssl, gert,
systemfonts, Rsamtools and sf on linux, foldconst77 fail-package on
macOS and ok elsewhere, and an errtrap-* artifact for any failed
windows-11-arm job, toolchain and conda-package included.

## F73: a refused rename of scenario 5's tree on Windows (PR #61, after round 4, 2026-12-04)

In CI round 4 (head 7701375) upstream-zig run 47328506235's
windows-11-arm leg (job 145037642785) failed in verify-package's
scenario 5: right after "relocate-check: install OK",
`mv "$rl_root" "$rl_moved"` (scripts/verify-bundle.sh:3176) printed
"Permission denied" and the step ended with status 1. F72's trap wrote
one record (errtrap.613.log): rc=1, the mv at line 3176, stderr alive
(fd 2 a pipe), so not F-R3-1's silent shape. No earlier log in b15/ has
it. Tests: b15/r5/mvhold/ (vm-delta, vm-omicron, review: round 1;
vm2-delta, vm2-omicron, review2: round 2; vm3-delta: round 3; the
verdicts verdict.md and verdict2.md).

| id | tag | finding and evidence |
|---|---|---|
| F73 | V for the retry and the report, I for the cause | **Windows refused the rename of scenario 5's tree for a moment after R ran in it; what refuses one is a file of the tree held open without delete sharing, or a process whose current directory is in the tree, not a running exe or a loaded DLL.** delta's Windows Server 2025 VM (x64, Git bash 5.3.15, Windows PowerShell 5.1.26100.7462) and omicron's Windows 11 ARM64 VM (Git bash 5.3.20 under emulation, PowerShell 5.1.26100.9457), each reset to golden before and after: a plain mv of a directory fails with "Permission denied" and rm -rf with "Device or resource busy" (after deleting the rest) while a file in it is open without FILE_SHARE_DELETE (H3) or a process has its current directory in it (H4); an exe running from it (by its long or 8.3 path), a native DLL loaded from it (LoadLibraryW) and a .NET assembly loaded with LoadFile do not stop either. runner-images' Configure-WindowsDefender.ps1, which the windows-11-arm image runs too, turns real-time monitoring off and excludes C:\ and D:\; both VMs report RealTimeProtectionEnabled=False (I for the runner: Windows 11 may undo some of those settings). relocate_r has no cd: the places where a process of the check has its current directory in the tree are relocate-check.R's R CMD SHLIB in <root>/relocate-shlib (relocate-check.R:125-127) and the Rscript untar from <root> (verify-bundle.sh:3160). **tree_retry** (verify-bundle.sh): on Windows the command is tried 5 times with 1+2+3+4 s of sleeps; a mv is not tried again once its source is gone or its target exists; a refusal that outlasts the tries prints an error line and returns the command's status; elsewhere the command runs once. **scripts/tree-holders.ps1**, run once after the first refusal (Windows PowerShell 5.1, PSModulePath unset, RZ_TREE in its environment, not on a command line), prints: the processes holding a file of the tree open (Restart Manager, rstrtmgr.dll; paths of 260 or more characters left out and counted, as one of them makes RmRegisterResources fail with 29; RmGetList asked again on 234), the processes that run from the tree, load a module from it or name it, those started in the last 10 minutes with parent and command line (H4 shows only there), and Defender's state; to the log and, when the leg sets R_ZIG_ERRTRAP_DIR, a holders.*.log file there. Results (round 3, delta): no holder exit 0 in 3.8 s; H3 named (also a holder that lets go after 3 s, 3 of 3, which round 2's order missed); four holders, one started after the script, all named; the 234 path forced in a test copy: 9 of 9 named; 15,005 files with H3 deep: named, 5.7 s; a 265-character path: the "not asked" line and H3 named; tree_retry with H3 released after 3 s: try 2, the note line, the holders file, the tree moved. Round 2 (both VMs): H3 by its 8.3 path named; H4 in the recent list; omicron 15,010 files 14-16 s (5.4 s of it starting x64 PowerShell from emulated Git bash); `rzü中` correct in every line; PowerShell 5.1 started from pwsh 7 with pwsh's PSModulePath worked (the unset stays, as a precaution); tree_retry with H3 held 30 s: 5 tries, the error line, status 1, the source intact (13.6 s delta, 34.2 s omicron). Round 1's v1 report listed neither H3 nor H4; round 2's listed its own env.exe and gave a false 0 with a long path; both fixed (b15/r5/mvhold/verdict2.md B1, B2) |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D58 | what verify-bundle.sh does about F73 | **(a) retry the rename and the delete on Windows, and after the first refusal print what holds the tree (scripts/tree-holders.ps1)**; (b) retry only; (c) leave it, a rerun of the leg | The user's choice (a), 2026-12-04, and the user's yes to a .ps1 in scripts/ for it (b15/DECISIONS.md). A holder that lets go within 10 s no longer fails the leg, and one that does not is named, so the cause can be fixed rather than retried. The report runs only after a refusal and exits 0 |

- Not changed here, the same pattern: release-check.yaml:154 (`mv "$root"` right after relocate-check.R), and verify-bundle.sh's other `rm -rf` of directories R, zig or make used (lines 216, 883, 1374, 1765, 1786, 2184, 2218, 2822, 2952, 2956, 3226) and its two executables moved aside after they ran (214, 2997, 3022). tree_retry is defined in the toolchain-pass block; using it there means moving it to the top of the script. A backlog row if F73 is seen at one of them.

## F74, F75: pkg-parity's argv mismatch on windows-11-arm (PR #61, after round 4, 2026-12-04)

In CI round 4 (head 7701375) build dispatch run 47328523619's
windows-11-arm default leg (job 145095218956) failed in pkg-parity's
tier 1 for cli: the step printed `0a1` and one `zig-cc: ... -c ansi.c
...` line and nothing else. Studies: b15/r5/parity/investigate/notes.md
and b15/r5/parity/verify/notes.md (a second, skeptical reading).

| id | tag | finding and evidence |
|---|---|---|
| F74 | V | **pkg-parity's `{ diff ... \| head -20 >&2; fail ...; }` ended the script before `fail` named the check.** diff exits 1 on a difference, and under pipefail that status ends the script inside the group (it follows the last `\|\|`). F72's trap record of the job says so: `at: scripts/pkg-parity.sh:232`, `command: head -20 1>&2`, `pipestatus=1 0` (b15/ci4r/art/errtrap-47328523619/). Six such groups (the exports and argv checks of tier 1, R CMD SHLIB and H8, and the pkgload output). Now `\|\| true` after each `head`; a local run under `set -Eeuo pipefail` with an ERR trap reaches `fail` with no trap record |
| F75 | V for which side, I for the cause | **The zig path's install log lacked one of cli's 29 rzig trace lines; the builds were the same.** `diff zig make` printed `0a1 >` only, so the zig list is the make list less the ansi.c command (GNU diff 3.10: a line missing on the left gives `0a1`, a second ansi.c on the right `1a2`). Every other Windows cli comparison of rounds 3 and 4, 42 of them (17 windows-11-arm, two of them legs of the same run; 25 windows-latest), gives "185 exports and 29 rzig command lines identical"; linux and macOS give 27. The leg's other checks passed: 185 identical exports (ansi.o linked), the tier 1 line, no make recipe, no zig build runner. cli 3.6.6 has only src/Makevars (PKG_CPPFLAGS, PKG_CFLAGS, PKG_LIBS); ansi.c sorts first, so its compile is among the first four tier 1 starts together. rzig's child writes each trace line with one `writeAll` to the stderr it inherited from bash's `> log 2>&1` (main.zig, Ctx.warn) and drops a failed write (`catch {}`). One miss in about 3,000 traced command lines of rounds 2 to 4. Left open: whether the line was not written, written over, or glued to a line with no newline; the logs stayed on the runner |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D59 | what this wave does about F75 | **(a) keep the evidence: on any argv mismatch pkg-parity prints, per log, rzig's trace lines by kind and make's compile echoes, and the differing source's lines in both raw logs with their bytes (cat -A); build-r.yaml uploads build/pkg-parity-*/logs when that step or one before it fails (7 days); round 4's leg is a flake to rerun**; (b) (a) and a loop of cli's tier 1 on the windows-11-arm VM to find the cause now; (c) (a) and RZIG_TRACE=<file>, an append-only trace file per run, with a failed trace write reported | The user's choice (a), 2026-12-04 (b15/DECISIONS.md). The next occurrence shows which of the three it is, and the fix follows from that; (c) changes rzig with the cause unknown |

## F76 to F80: build-env paths in the vendored fontconfig and libcurl (PR #61, round 5, 2026-12-04)

The linux standalone tree's vendored libraries keep the CI env's
absolute paths (`strings`: libfontconfig's fonts.conf, conf.avail and
cache dir, libcurl's ssl/cacert.pem, libcrypto's OPENSSLDIR). The
runner has those paths, so CI passed what failed on other machines.
Records: b15/fonts-survey/, b15/r5/fonts/verdict.md,
b15/r5/curlca/verify.md, b15/r5/e2e/ (omega, review, verdict.md),
b15/r5/iso/ (verdict.md, design/notes.md, linux/, macos/: the isolation
prototype), b15/r5/isoimpl/ (the implementation).

| id | tag | finding and evidence |
|---|---|---|
| F76 | V | **fontconfig ignored etc/Renviron's FONTCONFIG_PATH on linux: libfontconfig 2.18.3 has the build env's fonts.conf as an absolute default file.** On omega R printed "Fontconfig error: Cannot load default config file" and sans, serif and mono gave one glyph set; macOS's default is the relative "fonts.conf", so it was fine there. Fix (R-D60): `FONTCONFIG_FILE=${FONTCONFIG_FILE-fonts.conf}` in finalRenviron, required by verify-tree.sh; verify-bundle.sh's fonts check reads fontconfig's FC_DEBUG=1024 trace (fc_loaded). Round 5 on omega with the build env moved aside: the tree's fonts.conf loaded first, nothing from outside the tree, sans/serif/mono three glyph sets (DejaVu Sans, Serif, Sans Mono), both launchers. **Fix superseded by R-D63: no fontconfig line in etc/Renviron; R's cairo module loads the tree's configuration (patch 0020); fc_loaded stays** |
| F77 | V | **After R's internet module loads, a package linked to libcurl.so.4 (the curl package built against the system libcurl) binds to the tree's libcurl by soname, whose compiled-in CA file is the build env's: "error adding trust anchors from file".** CURL_CA_BUNDLE fixes it, SSL_CERT_FILE does not. Fix (R-D61): patch 0011 exports its CA choice as CURL_CA_BUNDLE when the user has not set it. Round 5 on omega, env moved aside: download.file, then library(curl): 200 and curl_download OK; unsetting CURL_CA_BUNDLE brings the error back; a user's own value is kept. **Fix superseded by R-D62/R-D63 (round 5): no export; on linux the vendored TLS stack has private sonames, so the package binds the system's libcurl** |
| F78 | V | **Round 5's fc_loaded failed wherever the build env exists (every CI leg): after the tree's configuration fontconfig scans its compiled-in template dir `<env>/share/fontconfig/conf.avail` ("Scanning config dir", "Scanning config file from") without applying it.** omega's verify-package stopped in scenario 1; the F76 verdict's CI simulation had no conf.avail. Fix: fc_loaded checks only "Loading config file from" lines (each applied file has one); verify-package passed on omega with it |
| F79 | V | **Round 5's export ran only on a request (curlCommon), not at module load as R-D61 says: the help server (tools::startDynamicHelp) and a PSOCK cluster load internet.so, and with it the tree's libcurl, with no request, so a later library(curl) still failed.** gamma, round-4 tree, env -i: both map <tree>/lib/libcurl.so.4 with CURL_CA_BUNDLE unset. Fix: a constructor in libcurl.c runs the rule at the module's load; setenv only when the value changes (no setenv on every request); tls-check.R's step 0 loads the module with libcurlVersion() and requires the export before any request. **Superseded by R-D62/R-D63: the export, and with it the constructor, are gone (patch 0011 is a1609ac's body again, with a new header paragraph); step 0 now requires CURL_CA_BUNDLE unset once the module is loaded** |
| F80 | V | **On a linux whose OpenSSL is older than the vendored 3.6 (Ubuntu 22.04 and 24.04, RHEL 9 with OpenSSL 3.0), R's internet module cannot load once a library that needs the system's libssl.so.3 has loaded: the tree's libcurl.so.4 binds that libssl by soname and needs OPENSSL_3.2.0 ("version 'OPENSSL_3.2.0' not found"), and every download of the session fails.** gamma (Ubuntu 24.04, OpenSSL 3.0.13), round-4 linux-64 tree: dyn.load of a library linked to the system's libssl, then download.file, fails; the same tree with the TLS stack renamed (`lib*.so.N` -> `lib*.rz.N`) gives 866 bytes (b15/r5/iso/design/proto/r-order.log, bind.log). omega's OpenSSL 3.5.5 hid it. The reverse also held: a system libcurl loaded after R's module bound the tree's libcurl (F77), and one loaded before it was taken by R's module (omega, b15/r5/iso/linux/). R-D61's export fixes neither |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D60 | the Renviron line for F76 | **(a) `FONTCONFIG_FILE=${FONTCONFIG_FILE-fonts.conf}`, relative, looked up in FONTCONFIG_PATH**; (b) `R_ZIG_FONTCONFIG_FILE=${FONTCONFIG_PATH}/fonts.conf` and `FONTCONFIG_FILE=${FONTCONFIG_FILE-${R_ZIG_FONTCONFIG_FILE}}`; (c) `${FONTCONFIG_FILE-${FONTCONFIG_PATH}/fonts.conf}` | My default, 2026-12-04 (b15/DECISIONS.md). (c) stays literal: R's Renviron reader expands a default only when it is one whole ${...} term (b15/r5/fonts/verdict.md). (a) is one line with no new variable and passed on omega and omicron (arm64, x64); a user's FONTCONFIG_FILE or FONTCONFIG_PATH still wins. **Superseded by R-D63** |
| R-D61 | what round 5 does about F77 | **(a) patched libcurl.c sets CURL_CA_BUNDLE (when unset) to the CA file it already picks, at internet module load, and a traced CI check loads a libcurl-using package after a download, in round 5 (#61)** (the menu's other options are not in b15/DECISIONS.md) | The user's choice (a), 2026-12-04 (b15/DECISIONS.md). **Superseded by R-D62 and R-D63** (the export is gone; the traced check stays, D1) |
| R-D62 | F77's rule and its CI check | D1: **add the traced CI check in round 5**; D2 (the export's scope): **neither linux-only nor linux and macOS: one solution that works on every OS the same way** ("Find a single solution that work for all OS's in a uniform way"); D3: keep the fonts opt-out switch (D154, N15-33) | The user, 2026-12-04 (b15/DECISIONS.md). The rule, from b15/r5/iso/verdict.md: R's own modules use the tree's private libraries and configure them themselves; packages always use their own libraries with their own configuration; nothing is exported. It holds on linux with private sonames (omega, every case), on macOS with no change (two-level namespace; omicron, with a negative control), on Windows with no change (R's libcurl is Schannel, package libcurl and OpenSSL static; read, not run). No opt-out: a switch would bring F77 and F80 back as a second layout to test |
| R-D63 | the private set on linux, macOS, scope | private set: **(a) computed: the closure of lib/R/modules/internet.so minus the closure of every other tree binary (12 libraries today: curl, ssl, crypto, ssh2, nghttp2, psl, gssapi_krb5, krb5, k5crypto, krb5support, com_err, keyutils)**, (b) a fixed list, (c) curl, ssl and crypto only; macOS: **(a) no change for now** (depends on the redesign row), (b) install names too; scope: (a) the TLS stack only, **(b) also fontconfig now: a private libfontconfig, the FONTCONFIG_* lines dropped from etc/Renviron, and R's cairo module loading the tree's configuration itself, as patch 0011 does for curl**; glib and X11 to the backlog | The user, 2026-12-04 (b15/DECISIONS.md), with a backlog row to redesign the vendored dependencies (N15-31): r-zig/libs-built libraries with no baked paths on all six platforms, one mechanism everywhere |
| R-D71 | patch 0020 when the user set FONTCONFIG_PATH alone | **(a) the module loads the relative "fonts.conf", which fontconfig looks up in that path, and makes it current**; (b) the module does nothing, NOTES.md tells such users to set FONTCONFIG_FILE too | The user's choice (a), 2026-12-04 (b15/DECISIONS.md; b15/r5/isoimpl/verdict.md G2, verdict/fcpath.diff). linux's libfontconfig's default file is the build env's absolute fonts.conf, so without (a) a FONTCONFIG_PATH alone (HPC module files) would no longer be honoured, as round 4's relative Renviron line did. Its C compiles (zig cc -c on omega). Run on the union tree ceb7022 (V): omega, FONTCONFIG_PATH=/etc/fonts alone, FC_DEBUG=1024, both Rscript front ends: /etc/fonts/fonts.conf loaded first, 70 files from /etc/fonts, none from the tree, no "Fontconfig error"; omicron (osx-arm64), a user directory alone, fc and default backends: only its fonts.conf (b15/fixround-r5/check-omega/notes.md, check-omicron/notes.md) |

What round 5 does (R-D62, R-D63; b15/r5/isoimpl/impl/notes.md):

- zigbuild/tools/vendor.zig, linux: `privatize` computes the private set
  (R-D63 a) plus libfontconfig, renames each copy `.so.` -> `.rz.`
  (libcurl.so.4 -> libcurl.rz.4: same length, no `.so` for a link to
  find) and rewrites every ELF of the tree in place (`elfRename`:
  DT_NEEDED, DT_SONAME, Verneed vn_file and the base Verdef name with
  its vd_hash; refused when another reference into .dynstr points inside
  a name, or at a longer string whose tail is a name: a tail-merged
  string table; no patchelf). A copy is never renamed back, so a hand-run
  `vendor copy` starts with `remove`, as build.zig's vendor step does.
  `vendored`/`remove` and verify-helpers.sh's vendored_files map `.rz.`
  back to the env's name; installBase records the copies by
  it. Unit tests in vendor.zig.
- Patch 0011: a1609ac's body (no export, no constructor), its header
  saying why packages never bind this libcurl.
- Patch 0020 (new): R_init_cairo makes R_HOME/../../etc/fonts/fonts.conf,
  then its conf.d, fontconfig's current configuration, unless the user
  set FONTCONFIG_FILE or FONTCONFIG_PATH (a FONTCONFIG_PATH alone gets
  that path's fonts.conf loaded by the module: linux's libfontconfig
  would read the build env's absolute default; linux and macOS; build.zig
  defines R_ZIG_FONTCONFIG and links -lfontconfig where the tree ships
  the configuration). The tree's fonts.conf loses its relative include
  of conf.d, which fontconfig looks up in its compiled-in directory, the
  build env's. etc/Renviron sets no fontconfig variable. cairo.so is the
  tree's one user of fontconfig (no X11 module; the tree's Tk has no Xft).
- Checks: tls-check.R requires CURL_CA_BUNDLE unset at start, once the
  module is loaded, after requests (step 4: the user's own value wins
  and stays); verify-tree.sh: the private names (SONAME equals the file
  name, no ELF needs an original name, internet.so needs libcurl.rz.4),
  on every OS no curl or OpenSSL headers, .pc files or unversioned
  libraries, on Windows libcurl.dll imports no libssl/libcrypto, and no
  FONTCONFIG line in etc/Renviron; verify-bundle.sh: the fonts check with
  no fontconfig variable in R and fc_loaded as before, and R-D62 D1's
  probe (scripts/rzcurlprobe.c, scripts/tls-bind.R: the system's libcurl
  and R's in one process, both orders, linux under the strace guard
  failing on a build-env CA file or a tree library opened by an
  original private name; macOS by dyld's image list).
- Review fixes (b15/r5/isoimpl/verdict.md): rzcurlprobe.c declares
  dyld's two functions instead of including <mach-o/dyld.h>, whose enum
  DYLD_BOOL redefines R's TRUE and FALSE (verify-package failed on both
  macOS legs, omicron); the tls-bind strace guard traces with -ff (one
  file per thread), so no open is split into "unfinished" and "resumed"
  lines; elfRename also refuses a longer string whose tail is a name.
  Residuals for N15-31: libcrypto.rz.3 still tries the build env's
  ssl/openssl.cnf (its compiled-in OPENSSLDIR: missing on users'
  machines, trust unaffected); private sonames do not stop global symbol
  lookup, so a system libssl loaded RTLD_GLOBAL first gives
  libcurl.rz.4 its OPENSSL_3.0.0 symbols from the system's (gamma,
  dyn.load(local = FALSE); R's own loads are local).

## CI round 5 on 089d87e: F81, F82 (PR #61, round 6, 2026-12-05)

Round 5 (head 089d87e): build-r on the PR 47471318059 and the two
build-r dispatches 47471325438 and 47471328390; stress 47471312904
(distribution both), 47471315907 (upstream zig), 47471318912 (full),
47471321476 (openblas), 47471323478 (windows-11-arm conda, rustup and
cgo: success); upstream-zig 47471317930. Every linux and macOS build-r
leg that ran passed, save the one of F82; every Windows build-r leg
failed at F81, before R was built, so Windows' build and checks did not
run in this round.

| id | tag | finding and evidence |
|---|---|---|
| F81 | V | **vendor.zig's test of the private names failed on every Windows host, 23 legs.** "rzig tests" step, test "linux: internet.so's own closure and libfontconfig get private names ...": `expected error.FileNotFound, found void`; its summary line named libfontconfig.rz.1 only (3 names in 3 files). privatize found R's module by `endsWith(path, "/lib/R/modules/internet.so")`, and Dir.walk on a Windows host gives the directories of a path with `\`, so no binary was the module and its closure got no private names. The linux tree is built on linux, so the tree was not affected; the test runs on every host. Now isInternetModule accepts `\` for each `/`, with a test of its own. A Windows x86_64 build of vendor.zig's tests run on the Windows test host: 089d87e's fails with CI's message, the fix passes 10 of 10; linux rzig-test 70 of 70 |
| F82 | V | **tls-bind.R failed on a network error of the system's libcurl.** macos-15-intel / minimal (job 145530601722), verify-package: order A printed "offline, requests skipped" (code 28, a DNS timeout); in order B R's request succeeded and the probe's timed out (code 28), and tls-bind.R failed: only R's side had an offline branch. Now the checks that need no request (the probe's libcurl is not the tree's, the tree's libcurl is loaded, no tree library by an original name, no CURL_CA_BUNDLE) run first in either order; a certificate error of either request fails (codes 35, 58, 60, 77, 83, or the message); any other error of either makes the order a skip line; probe code -2 fails. verify-bundle.sh runs the strace open checks on an offline order too. Run on the linux build host against the slim tree: online A and B OK; an unresolvable host A and B skip (rc 0), also with the build env moved aside; an expired certificate fails in A and B (code 60 from either side) |
| R5-N1 | V | stress 47471312904 macos-15-intel / tree: 5 downloads "Could not resolve hostname" (RcppParallel, charport, fstcore, libgeos, filelock) within 6 s, so 7 rows (!) skipped or download-failed; every other row as expected (foldconst and foldconst77 fail-package, their macOS expect). The network (R4-N2's kind; the package cache is in the backlog) |
| R5-N2 | V for the rows, I for the cause | stress 47471315907 ubuntu-latest / tree (upstream zig): ps's download "SSL connect error" 3 times, so rstan (!) skipped; the other 123 dependencies downloaded with the same R. No certificate text: a connection error to the mirror. The same tree's TLS checks passed in build-r |

## CI round 6 on 079a4d2: R6-N1 to R6-N6, R-D72, R-D75 (PR #61, the gate, 2026-12-05)

Round 6 (head 079a4d2, series 130 to 132): build-r on the PR
47509675395, the build dispatches A 47509682996 and B 47509685817,
upstream-zig 47509675283; stress 47509665496 (distribution both),
47509669018 (upstream zig), 47509672454 (full), 47509675439 (openblas),
47509679455 (windows-11-arm conda, rustup and cgo); the user's reruns
47520673581 (windows-11-arm, tree, full) and 47509665496 attempt 2 (its
three macOS legs). Each table read row by row (b15/ci6r/).

- V: build-r on the PR 37 of 37 jobs; upstream-zig 12 of 12; the PR's
  checks 47 pass, 2 skipped. F81 fixed: every Windows leg passed "rzig
  tests" and went on to verify-package. Round 5's open items, from the
  job logs: "R's libcurl verified private: libcurl.dll imports no
  libssl/libcrypto (Schannel)" on windows-latest and windows-11-arm;
  private names verified on every unix leg (linux-aarch64 and osx-64
  included); fonts verified on the default and full legs; TLS trust
  and "packages' libcurl verified apart from R's ... either order" on
  the 12 unix default, full and minimal legs (no offline skip); the
  wheel test on all 6 minimal legs; conda-package 6 of 6, windows-11-arm
  with the ERR trap set.
- V: stress upstream zig, openblas and windows-11-arm conda:
  Unexpected 0 on every leg, dependencies 127 ok; the known non-ok rows
  as in round 5 (arrow fail-abi on windows-latest and fail-package on
  windows-11-arm, foldconst and foldconst77 fail-package on macOS,
  cxxmix ? on macos-latest, arrow ? on macos-15-intel, tok:rustup ?).

| id | tag | finding and evidence |
|---|---|---|
| R6-N1 | V for the shape, I for the cause | stress 47509672454 windows-11-arm / toolchain (job 145641876913), verify-toolchain: "== layout verified: 21451 files" and 7.4 s later status 1, no message; R_ZIG_ERRTRAP_DIR set and no record: the third F-R3-1 occurrence, the first with the trap on; per R-D57 bash ended without a failed command in its shell. Its tree job then found no toolchain groups. Rerun 47520673581 (the leg dispatched alone): toolchain and tree / full passed, Unexpected 0 |
| R6-N2 | V for the rows, I for the cause | stress 47509665496 macos-latest / tree: arrow (!) timeout at 60.04 min (17.6 to 18.9 min on this leg in rounds 4 and 5); its log ends inside libarrow's cmake at the bundled AWS SDK step, which fetches sources; runner speed normal (arrow:source ok, 19.67 min); the same job lost DNS twice later, so DESeq2, scran and mlpack (!) skipped. A dependency fetch with no timeout stalled (I); the stress source cache of build 16 covers arrow's third-party sources |
| R6-N3 | V | the same run's macos-15-intel / tree: its table Unexpected 0; the job failed only in "Upload the report and logs": "Failed to CreateArtifact: Unable to make request: ENOTFOUND" |
| R6-N4 | V | the same run's macos-15-intel / conda: bitops "Could not resolve hostname" 3 times, so Rsamtools (!) skipped; all else as expected |
| R6-N5 | V | stress 47509672454 macos-15-intel / tree / full: Unexpected 13, all DNS (hdf5r, gsl, nloptr, gmp, glue, charport, libgeos, filelock; one nloptr "Failure when receiving data from the peer"); no build or test failure |
| R6-N6 | V | archives, dispatch A against B (one commit): the 18 toolchain group archives the same bytes; every R base and recommended archive different. In the slim zips only R's databases differ: win-64 methods.rdb, methods.rdx and tools/help/tools.rdb; win-arm64 those and methods' and tools' Meta/package.rds; no .dll or .exe (R-D55's strip holds, as in round 4). The rest is N15-4 |

| id | question | options (chosen in bold) | reason |
|---|---|---|---|
| R-D72 | F-R3-1 after its third occurrence | **(a) merge with it as a known windows-11-arm flake under the rerun policy; the next diagnostic (a SIGPIPE trap and a watcher recording the child's status) in build 16**; (b) that trap now as a round 7; (c) a retry wrapper (hides real failures, R-D57) | The user's choice, 2026-12-05. A rerun passed each time; a round 7 for diagnostics only delays the merge |
| R-D75 | rerun R6-N5's leg | **(a) no rerun**: round 6 changes nothing a macOS stress row builds or loads (vendor.zig's linux match, tls-bind.R and its step, docs), and round 5's full run had that leg at Unexpected 0 with these rows ok; (b) rerun | The user's choice, 2026-12-05 |
| R-D76 | merge before the last macOS legs | **(a) the gate commit and the merge now**; the late legs (dispatch A's and B's macOS legs, the archive comparison's macOS part; stress 47509665496 attempt 2) read after the merge as a record; (b) wait | The user's choice, 2026-12-05: the PR run's macOS legs passed on the same commit, and the late legs cannot change a gate result |

## Not done here, and why

- SR6 ran in the Test stage (F29 to F31, F34, F35, F39, the tests
  section). Not run: a volume without 8.3 names on kappa (an elevated
  diskpart, the user's yes, UD9); linux-aarch64 R builds (qemu ran only
  run 46319705915's archives); win-arm64 (CI only).
- SR13 (the 14 to 15 bump): the integration.
- release.yaml, release-check.yaml and repo.yaml's Pages path never
  ran: they run only on main, so their first runs are the rehearsal
  (RELEASE.md). The one-time setup is the user's.
- Windows: the Test stage ran verify-package (scenario 5 included) and
  the zips twice on kappa (win-64, the tests section). linux-aarch64
  and win-arm64 builds: CI only.
- release-check.yaml's wheel leg calls lane wheel's scripts/wheel_checks.py
  (in that lane's worktree, not in this one): until integration it warns
  that they did not run (R-D15). Its command line was run once with that
  lane's file (F38).
- F28 (base.rdx and the builder's R user library): recorded for the
  lane that owns build.zig's R runs (R-D28).
- W11's tree part (installBase writes share/licenses/r-zig and zig; the
  critic's orphan table and lane wheel's HANDOFFS.md section 3 propose
  this lane): DECISIONS.md's release list does not name it, the
  implementers did not take it, and the Test and Fix stages added no
  features; left to the integrator. (This lane does edit
  zigbuild/toolchain/build.zig, lane native's: R-D38.) Done in the final
  wave (above).
- The review text this lane received ends inside R10 (Fix stage): a
  finding after R10, if the review had one, was not checked here.
- fetch.zig's downloader is not shared with mirror.zig (R-D8).
