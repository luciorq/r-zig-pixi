# b16-ci: build 16's CI tiers, the merge rule, the wave's dispatches

Supersedes chore-ci-tiers' CI1 (2026-10-08). The user's answers to the
CI-shape menu, 2026-12-06: B16-D58 (2.2 a), B16-D59 (4.4 c), B16-D60
(every other starred option). One stacked pull request on build 16's
stack (#66 wave B, #67 B2, #68 C, #69 T9), base b16-t9 40f64f4, ten
commits, one topic each, in the menu's order plus one fix (CI-D1). No
build number change here (a separate step). This changes when checks
run and with which zig; three checks, as the menu decided, no longer run
in any tier:

- the full, minimal and openblas legs on conda-forge zig (contract,
  verify-package, hermetic, rzig and BLAS tests with that zig): those
  legs run on upstream zig only, dispatch and release included
  (B16-D60 2a; conda-zig.yaml builds `default` only);
- conda-package on pushes to main (B16-D60 3b: the full tier ran it on
  the merged tree);
- gen-config after the merge (B16-D60 8a: the labelled pull request ran
  it).

## Why

The repository is public, so hosted minutes are free; what costs is
queue time and time to green, and macOS decides both: about 5 macOS jobs
run at once (GitHub's plan limit; the measured peak was 6) and the
macOS queue median was 69 to 95 minutes, its p90 about 6.5 hours.

Measured before this change (V: runs since 2026-11-21, 1,312 jobs; the
survey of 2026-12-05/06):

| event | jobs | macOS jobs | job-min | queue-min |
|---|---|---|---|---|
| pull request push with `full-ci` + `upstream-zig` (a docs-only push too) | 47 | 16 | ~1,400 | ~3,900 |
| pull request push, no label, code paths | 20 (14 when `packaging` said no) | 6 (4) | ~475 | ~390 |
| merge to main (+ gen-config when its paths changed) | 19 (+7) | 6 (+4) | ~475 | ~390 |
| one build 15 commit (pull request + 2 build dispatches + 6 stress dispatches) | 181 | ~62 | macOS alone 3,904 | macOS ~5 h median per full leg |

Also measured: a docs-only push (b5a8d4e, `.github/devdocs/` only) ran
47 jobs; run 47509685817's macos-15-intel / full "Build R" step hung
175 minutes and ended at the 180-minute job limit; upstream-zig.yaml's
group was the ref, so two dispatches on one branch cancelled each other;
R0 47713046879 lost its ubuntu-latest toolchain job to one ftp.gnu.org
timeout in zig's lazy fetch of GNU make, and the rerun of the failed
jobs reran 22.

## The tiers

Since build 19 (one R per platform, runtime-capabilities RC-D4) there is
no `full` or `minimal` leg, and the counts below read: push 12
(toolchain 6, default 6); full tier and dispatch of build.yaml 23 (push
12 + openblas 5 + conda-package 6), 35 with conda-zig's 12; repro 12 +
compare 1; gen-config 4 (one per unix platform). The table is build
16's, as decided then.

| tier | trigger | jobs (this branch's YAML) | macOS |
|---|---|---|---|
| push | every push to a pull request, every push to main | 13: toolchain 6, default 6, minimal linux-64; upstream zig. A `synchronize` adds the `changes` job: 14 | 4 |
| docs-only push | a `synchronize` whose own diff is docs only, after a green run of the same workflow | 1 `changes` job per pull request workflow that runs (build; with `full-ci` also conda-zig, and gen-config when the pull request touches its paths) | 0 |
| full | `full-ci` on the pull request: its `labeled` event, then every code push while the label stays | build.yaml 35 (push 13 + full 6 + openblas 5 + minimal 5 + conda-package 6) + conda-zig.yaml 12 (conda-forge zig: toolchain 6 + default 6) = 47; + gen-config 7 when the pull request touches its 4 paths; + 1 `changes` per workflow on a `synchronize` | 16 (+4) |
| dispatch of build.yaml | by hand (the release's publish run too) | 35 (+ conda-publish on main with `CONDA_PUBLISH`) | 12 |
| repro | `gh workflow run build.yaml --ref main -f repro=true`, once per wave at its merge commit | 13 + compare 1 | 4 |
| conda-zig dispatch, `v*` tag | by hand; the release's tag | 12 | 4 |
| gen-config dispatch | by hand | 7 | 4 |
| stress, once per wave | by hand (below) | legs 1 + sources 1 + toolchain 2 + 5 core shards + 1 conda-forge zig shard = 10 | 0 |

The counts come from the YAML itself: a small evaluator of the job
conditions and matrices over each event (the implementer's scratch
tool, not in the repository), every job that runs assumed to pass. The menu said 14 macOS jobs for a
labelled push; the YAML gives 16, as before (2 toolchain, 2 default, 6
build-full, 2 conda-package, 4 in conda-zig): the zigs swapped, the
count did not.

One wave, a stack of three pull requests (the two lower pushed once,
the top pushed once and labelled once, merged as one): 26 + 13 + 47 +
13 (main) + 14 (repro) = 113 build jobs, 36 on macOS, plus 10 stress
jobs, none on macOS. A fix push on the labelled top pull request adds
49 (16 macOS). Before: 181 jobs (about 62 macOS) for one build 15
commit with its dispatches, and 47 for every labelled push, docs
included.

## The merge rule

A pull request merges to main only with a green `full-ci` run on its
head: a wave's top pull request and a lone hotfix alike (B16-D60, 3b).
Stacked pull requests (B16-D45): the lower ones run the push tier (with
the docs skip); `full-ci` goes on the top one only, after the host runs
pass and after it is retargeted to main (CI-D15). The wave merges through
that top pull request once its `full-ci` run is green on its head;
GitHub then marks the lower ones merged. No push between that green run
and the merge.
No branches filter on pull_request, so every stacked pull request runs.
A push to main therefore runs the push tier only: conda-package, the
full legs and the conda-forge zig gate ran on that tree before the
merge. The wave's merge commit carries no `[skip ci]`: the repro
dispatch compares with its push run (CONVENTIONS.md, Skip tags).

## A wave, in order

1. Lower pull requests: pushes run the push tier.
2. Top pull request: host runs pass; retarget it to main (its diff is
   then the whole wave's, so the path filters see every lower pull
   request's change: gen-config's paths, and a top pull request that
   adds only the wave's record still starts the full tier; CI-D15);
   once its push-tier run has finished, the `full-ci` label (a label
   added while that run is going cancels it, and the next docs-only
   push then finds no green run to skip from; CI-D17). Every code push
   while the label stays runs the full tier again; push docs after a
   run ends (a docs push during a code run cancels that run, and its own
   run then has no green run to skip from).
3. Stress, one dispatch on the top pull request's head once its
   `full-ci` run is green (stress/README.md, "Once per wave"): Linux on
   hosted runners, the core shards on upstream zig plus one shard on
   conda-forge zig; Windows at CRAN scale on delta's VM (the just-works
   lane's shards). The first hosted run of the sources job is a linux-64
   only dispatch.
4. Merge (the rule above).
5. Repro: `gh workflow run build.yaml --ref main -f repro=true` after
   main's push run of the merge commit passed.
6. Read the labelled run, the stress legs and the repro compare row by
   row against the baseline above: the per-job and queue tables, never
   the run status alone.

## Decisions

| id | question | options | chosen | who |
|---|---|---|---|---|
| B16-D60 1a | what a pull request push starts; what `full-ci` adds | a push tier 13 on upstream zig, `full-ci` sticky with full legs, conda-forge zig gate, conda-package, `upstream-zig` label retired; b once on `labeled` + a stale check; c once on `labeled`; d Linux-only push tier | a | user, 2026-12-06 |
| B16-D60 1b | docs-only pushes | a `changes` job: the push's own diff docs only and every non-skipped run of the same workflow for event.before green; b a `docs` label; c docs in separate pull requests; d as before | a | user, 2026-12-06 |
| B16-D60 2a | which zig per tier | a build.yaml on upstream zig, upstream-zig.yaml becomes the conda-forge zig gate (conda-zig.yaml) under `full-ci`, the Rscript launcher test with the development zig; b both zigs every push; c conda-forge zig only through conda-package; d as before | a | user, 2026-12-06 |
| B16-D58 (2.2) | which zig builds the release's archives and wheels | a upstream zig, as every push; b a `zig` dispatch input defaulting to conda | a; conda packages stay on conda-forge zig (the recipe's) until cut 3 | user, 2026-12-06 |
| B16-D60 2.3 | stress zig | a upstream by default + one linux-64 shard on conda-forge zig per wave; b upstream only | a | user, 2026-12-06 |
| B16-D60 3 | conda-package | a as before; b the full tier and dispatch only, packaging job removed, the merge rule recorded; c publish dispatch only; d pull requests touching `recipe/` | b | user, 2026-12-06 |
| B16-D60 4.1 | stress trigger | a dispatch only, once per wave, on the top head after its green `full-ci` run, no concurrency group | a | user, 2026-12-06 |
| B16-D60 4.2 | the sources job | a cache on, non-failing, a lookup-only check first, linux-64 first; b as wave B wrote it; c cache opt-in | a | user, 2026-12-06 |
| B16-D60 4.3 | tsv shards | a 5 on every OS; b 10 on every OS; c per OS, 5 on linux-64 and 10 on win-64; d one tree job per OS (wave 17 experiment) | c | user, 2026-12-06 |
| B16-D59 (4.4) | which OSes per wave | a linux-64 and win-64 core shards + macos-latest g0 g3 g4; b core shards on every OS; c Linux on hosted runners, Windows on delta's VM, hosted Windows unchecked at scale until release | c (the starred a was not taken) | user, 2026-12-06 |
| B16-D60 5 | concurrency | a build.yaml's group rule in every pull request workflow, only pull request runs cancelled; b a + cancel on `closed`; c as before | a | user, 2026-12-06 |
| B16-D60 6 | macOS hangs | a job limits from measured maxima + a Build R step limit; b a + macos-15-intel off the push tier; c job limits only | a | user, 2026-12-06 |
| B16-D60 7 | archive reproducibility | a a push-tier dispatch on main at the merge commit + a compare with main's push run; b two dispatches before merge; c only before a release | a | user, 2026-12-06 |
| B16-D60 8 | gen-config | a pull requests with `full-ci` touching its paths, and dispatch; b main pushes + dispatch; c as before | a | user, 2026-12-06 |
| B16-D60 9 | stacked pull requests | a push tier on the lower ones, `full-ci` on the top one, merge through it, no push between green and merge, no branches filter; b `branches: [main]`; c as before | a | user, 2026-12-06 |
| CI-D1 | a failed lazy fetch in the toolchain job (R0's ftp.gnu.org timeout) | a zig-toolchain.sh tries the zig build 3 times, 30 s then 60 s apart, only when zig's error is at a build.zig.zon line (no hash mismatch), not at a terminal; b `zig build --fetch=all` first (every platform's cmake too); c a mirror of make-4.4.1.tar.gz; d nothing | a, and make's url moves to mirrors.kernel.org (the same bytes, sha256 dd16fb1d...; SOURCES keeps ftp.gnu.org's) (commit 9, `fix:`); build 17: noarch source packages for make, zip, busybox and pkgconf on universe from their own recipe, then the url lists go (B16-D76) | user, 2026-12-07 (B16-D76) |
| CI-D2 | how `changes` is built | a one reusable workflow (changes.yaml) reading the API (compare, the workflow's runs), no checkout; b a copy in each workflow; c a script in scripts/ with a checkout | a; renames count by their old path too, an empty push counts as docs, at least one non-skipped run must exist, 300 files or more read as code | implementer default (pending the user's menu), 2026-12-07 |
| CI-D3 | when `changes` runs | a only on `synchronize` (other events never skip), in conda-zig and gen-config only with `full-ci`; b on every event | a: a push to main runs exactly 13 jobs | implementer default (pending the user's menu), 2026-12-07 |
| CI-D4 | 4.2 a's "first step a lookup-only check" | a after the plan, whose sha256 is the key (no key exists before it); b a key without the plan | a | implementer default (pending the user's menu), 2026-12-07 |
| CI-D5 | how 4.3 c's per-OS lists reach the matrix | a a `legs` input (runner -> files) and a `conda_zig` input, a jq-only `legs` job that writes the include list, the toolchain list and the plan's files; b shard files generated in the workflow; c the shard files committed with fixed defaults | a: the 5 linux-64 shards are in the tree (`compat/lists/2026-12-06/core-01.tsv` to `core-05.tsv`, `compat/make-list.R --core-shards=5`, since 542bad7); the wave passes them (stress/README.md, "Once per wave"). The 10 win-64 shards (`--core-shards=10`) run on delta's VM, not through this workflow, so they are not in the tree; `legs` takes them for a release's hosted Windows legs | implementer default (pending the user's menu), 2026-12-07 |
| CI-D6 | 4.4 c and the macos-latest g0 g3 g4 leg of 4.4 a | settled by B16-D59 (c: Linux only on hosted runners): no macOS stress leg per wave, the stress default stays `["ubuntu-latest"]` | as B16-D59 decided (review B5: not a question for the user) | user (B16-D59), 2026-12-06; recorded 2026-12-07 |
| CI-D7 | the repro dispatch's shape | a a `repro` boolean input: the push tier without recommended on default, then a `compare` job with scripts/repro-compare.py; b a `tier` choice input | a: the toolchain group archives must be the same bytes, the file sets equal; base, recommended and wheel archives may differ only in F59/F60's members (methods' and tools' databases, the recommended packages' DESCRIPTION, Meta/package.rds, help and R databases, a wheel's RECORD); anything else fails | user, 2026-12-07 |
| CI-D8 | gen-config's pull request types | a opened, synchronize, reopened, labeled (all gated on `full-ci`); b synchronize and labeled only | a: a pull request reopened with the label runs it | implementer default (pending the user's menu), 2026-12-07 |
| CI-D9 | `[skip ci]` on a wave's merge commit | a not allowed (the repro compare needs main's push run of it; CONVENTIONS.md); b allowed, repro on the next commit | a | implementer default (pending the user's menu), 2026-12-07 |
| CI-D10 | where the macOS limits apply | a build.yaml's and conda-zig.yaml's build legs, from the runner name in `with:`; b include entries | a; toolchain (30), conda-package (90/120) and stress (360) unchanged | implementer default (pending the user's menu), 2026-12-07 |
| CI-D11 | the Build R step limit | a 30 min: twice the maximum, 14.5 min, of 148 step records from 10 runs (2026-12-05 to 12-07, read from the API: the saved survey had no step times) | a | implementer default (pending the user's menu), 2026-12-07 |
| CI-D12 | job names after the zig switch | a build-r's upstream legs keep "(upstream zig)", conda-zig's legs plain; stress names its conda-forge zig leg " / conda-forge zig"; b rename to mark conda-forge zig instead | a | implementer default (pending the user's menu), 2026-12-07 |
| CI-D13 | the release gate's stress dispatches (stress/README.md) | a dispatch 1 passes `zig=conda` (its meaning before), 3 and 4 (full, openblas) take the new default, upstream, the zig of the release's archives (B16-D58); b all four keep conda-forge zig; c 3 and 4 on both zigs (+2 dispatches) | a; it changes RELEASE.md's both-zigs gate (full and openblas no longer at CRAN scale on conda-forge zig), so it is asked below (Open 2) | user, 2026-12-07 |
| CI-D14 | wave C's openblas legs | a stay as wave C made them (provider checks, R_ZIG_BLAS=openblas) in the full tier; an openblas step on the default leg is a wave 17 experiment, measured first (the menu's "Not in this PR") | a | implementer default (pending the user's menu), 2026-12-07 |
| CI-D15 | path filters on a stacked top pull request (review B1, B2): its diff is against the lower branch, so gen-config's `paths` miss a lower pull request's capture change, and a top pull request with docs only starts no full tier; retargeting fires `edited`, which no workflow takes | a retarget the top pull request to main before the `full-ci` label (a wave step); b add `edited` to the types; c gen-config also on lower pull requests' diffs | a: no YAML change, one rule; the label's `labeled` run then reads the whole wave's diff | implementer default (pending the user's menu), 2026-12-07 |
| CI-D16 | a repro run given to release.yaml (review A2): it passed the event and branch checks and failed later, at the conda-publish or file-set check | a refuse it at the first check: a run whose `repro compare` job ran is the push tier; b leave it to the later checks | a (commit 8) | implementer default (pending the user's menu), 2026-12-07 |
| CI-D17 | a cancelled run of `event.before` (review B6: `full-ci` added while the push-tier run of the same head runs cancels it, and the next docs-only push reruns the full tier) | a keep 1b a's rule (every non-skipped run green), the wave step adds the label after the push-tier run finished; b ignore a cancelled run when a later run of the same head succeeded | a: the rule as the user decided it; it only costs a rerun | implementer default (pending the user's menu), 2026-12-07 |
| B16-D78 | r-zig-native-tools, empty since build 15 (b15-native ND-D2), still built by the build-16 recipe while README says build 16 drops it | a this stack drops it in the bump's second commit (the output, its test, conda-consume's environment, README's lines, RELEASE.md's counts; CI needed); b README says a later build drops it | a: ND-D2 planned the drop for build 16, an empty package has nothing left to ship, and no package depends on it (an environment that has it keeps build 15's) | user, 2026-12-07 |

## Static checks of this branch (gamma; no build)

- actionlint 1.7.12 (with shellcheck) on every workflow, at each of the
  ten snapshots: clean. Every workflow parses as YAML (PyYAML).
- shellcheck -x and bash -n on scripts/zig-toolchain.sh: clean.
  py_compile on scripts/repro-compare.py: clean.
- changes.yaml's step, extracted and run against a fake `gh` under
  Actions' `bash -eo pipefail`: 21 cases, each as expected (other
  events, force push, rebase, code paths, docs only after green, after a
  failed, cancelled, unfinished or skipped-only run, no run, renames,
  300 files, API errors, an empty push).
- stress.yaml's legs step against jq: the default dispatch, the wave
  (5 shards + the conda-forge zig shard: 6 legs, 2 toolchain jobs),
  per-OS lists with both distributions, zig=conda with conda_zig, and
  three malformed inputs, which fail.
- scripts/repro-compare.py on made-up archives: the same, known members
  only, an unknown member, a group archive, a file in one run, a member
  in one run (exit 0, 0, 1, 1, 1, 1).
- zig-toolchain.sh with a fake zig: fetch errors retried up to three
  times; a compile error, a hash mismatch and the third fetch failure
  end it with zig's status; `test` runs once.
- The tier table above and every concurrency group, evaluated from the
  YAML (the same scratch tool).

## Review round 1 (2026-12-07)

Two independent reviews of the ten commits, both "ready". Each finding,
checked again here:

- A1 (medium): the record said the tree has no core-NN shards;
  `git ls-tree 4aba1a5 compat/lists/2026-12-06/` lists core-01.tsv to
  core-05.tsv (542bad7). Fixed: CI-D5, stress/README.md's example names
  2026-12-06, the open question is gone.
- A2 (low): release.yaml took a repro run past its first check (it
  failed safe later). Fixed: CI-D16.
- B1 (medium), B2 (low): a stacked top pull request's path filters read
  its diff against the lower branch. Fixed: CI-D15.
- B3 (low): the record said every check still runs. Fixed: the three
  decided removals are listed at the top.
- B4 (low): CI-D13 changes the release gate without the user. Asked
  below (Open 2).
- B5 (low): CI-D6 re-asked B16-D59. Fixed: recorded as decided.
- B6 (low): a cancelled run reruns the full tier on the next docs push.
  Kept the rule, a wave step instead: CI-D17.

## Open (for the user)

1. CI-D1, the fetch retry: a) keep it (recommended); b) also mirror
   make-4.4.1.tar.gz (a second URL zig cannot take in one build.zig.zon
   entry: a fetch step of our own); c) drop it.
2. CI-D13, the release gate's full and openblas stress dispatches:
   a) upstream zig, the zig of the release's archives (recommended);
   b) conda-forge zig, as before; c) both zigs (+2 dispatches).
3. CI-D7, the compare's strictness on Windows: a base zip whose DLLs
   still differ in PE fields (N15-4 round 2: 182 members) fails it; a)
   keep that a failure until N15-4 closes (recommended: it is the
   question the compare asks); b) count PE TimeDateStamp-only
   differences as known.
4. Risk, not a choice: the full, minimal and openblas legs have never
   built R with upstream zig on hosted CI (upstream-zig.yaml built the
   six default legs only). The first labelled run is where that shows.

**Bump (2026-12-07).** The build number moves to 16 in the pull
request stacked on this one (base b16-ci), with build 15's publish line,
the `15 → 16` entry (CI-D1's make mirror among its "not this recipe"
items), README's next build and chore-release-15's publish record. That
pull request is the top of the stack: the merge rule above applies to
it, not to this one. Open (the user's call): README says build 16 drops
r-zig-native-tools (b15-native ND-D2), but the build-16 recipe still
builds it; either this stack drops the output, its test and README's
lines (CI needed), or README says a later build drops it. Decided
2026-12-07 (B16-D78, the user): this stack drops it, in the bump's
second commit (the output, recipe/test-native-tools.R, conda-consume's
native-tools environment, README's lines and RELEASE.md's After 1
counts: seven per subdir on every platform), as ND-D2 planned: the
package has been empty since build 15 (decisions table, B16-D78).

## Note, 2026-12-14: the user's menu

The user confirmed the implementer defaults CI-D2 to CI-D17 as recorded
above (wave18 W18-U5).
