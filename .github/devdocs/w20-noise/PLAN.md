# w20-noise

## Goal

Three hosted-CI noise sources that the build 20 noise table (the
just-works lane's measure/ci/noise-r-zig-pixi-status.tsv, 2026-12-24)
still lists as open, each with a change the user approved on
2026-12-24:

1. stress.R `--strict` fails on network rows only above a limit (runs
   46824336896, 47328502384, 47328506721, 47471312904, 47471315907,
   and the macOS part of 47158542943 and 47509672454).
2. scripts/env.sh's watcher reruns a script once when it ended from
   outside with no message, F-R3-1b (runs 47158575322, 47158542943,
   47509672454; RC-I33's 50417057726).
3. Patch 0031 makes reg-tests-1c's str() timing check robust to
   Windows' 15.625 ms process-time ticks (runs 47328506373,
   45219775112).

## Decisions

| # | question | chosen | reason |
|---|---|---|---|
| N-D1 | which rows are network rows | a target whose result differs from its expect with class `network` (download-failed after the 5 tries, install-failed classified network after the 3 install tries, a smoke classified network), or `skipped` when every failed dependency was a network row; not `unavailable` | the noise runs' rows were download failures and the targets skipped behind them (R6-N2, R6-N4, R6-N5); `unavailable` means the index lacks the package, which no retry changes |
| N-D2 | the limit | 2, or 5% of the run's targets rounded down when that is more; `--network-limit=N` sets it, 0 restores the old rule | one or two lost downloads in a full leg (68 to 75 targets) is runner noise (R6-N4: 1, 47158542943's macOS leg: 2); R6-N5's 13 DNS rows still fail |
| N-D3 | exit codes | unchanged: 1 for a strict failure of any kind (a `(!)` row, network rows above the limit, the libs smoke), 2 the harness; the reasons go to stderr as `strict:` lines | stress.yaml reads only zero or not; a new code would change no caller |
| N-D4 | report | `(net)` in the table where `(!)` was, "Unexpected (!)" counts the others, a "Network (net): N, --strict allows L" count on the Targets line, a table of its own under "Network failures after their tries", and report.json's `network` column | the brief (2026-12-24) asks for the network rows in a section of their own; the gate reads the table row by row |
| N-D5 | which silent end env.sh reruns | the watcher's child with a nonzero status and no child end line (its EXIT trap never ran), first run only, no signal forwarded by the watcher, not a death by HUP, INT, TERM or PIPE | set -e, `exit N` and any message a script prints run the EXIT trap, so a failure that printed its error is never rerun; RC-I33's record (`rc=1 how=killed ended=no`) is the shape left |
| N-D6 | rerun's stdio | the watcher keeps the caller's stdin, stdout and stderr on fds of its own (bash's `{var}`, 10 and up) and gives them to the rerun's child; a fd the caller had closed is closed again in the child | the watcher had sent its own to /dev/null; a rerun of `zig="$(pixi run fetch-zig)"` must write to the same pipe |
| N-D7 | reg-tests-1c: patch or rerun | a patch, 0031 (0030 is another session's) | the cause is the test's resolution, not the runner: a rerun only hides it; the patch changes a test file, nothing CRAN builds against |
| N-D8 | how the check gets robust | R doubles from 50 (to at most 6400) until t1 is 0.1 s, about 6 ticks, and the factor run uses that R | keeps the check's meaning (t2/t1 < 30, the 600-850 regression still fails); skipping it below a few ticks would drop it on every fast machine |

## Findings

- F1 (V) the strict tally before this change: `res$unexpected` was
  any target differing from its expect, network or not
  (stress/stress.R, write_report), so one lost download failed a
  strict leg (the noise table: 46824336896, 47328502384,
  47328506721, 47471312904, 47471315907).
- F2 (V) the watcher records that cover F-R3-1: only RC-I33 has one,
  `rc=1 how=killed ended=no` (runtime-capabilities IMPLEMENTATION.md),
  a child that never ran its EXIT trap; the earlier three
  (b15-release R6-N1, chore-release-15 F-R3-1, F-R3-1b) were before
  the watcher.
- F3 (V) with stderr closed, bash opens the script on fd 2 (`bash
  x.sh 2>&-`: /proc/self/fd/2 is the script, plain bash too); env.sh's
  child, before and after this change, the same.
- F4 (V) reg-tests-1c's str() runs: on omega (linux-64) replicate(50,
  str(u)) takes 26 ms of CPU, the factor's 20 ms (ratio 0.8, not the
  test comment's 5-10); 0.1 s is reached at R = 400 (t1 0.186 s).

## Tests

All on omega (linux-64), in a copy of this tree's tracked files.

- stress.R, a file:// CRAN-like repository of six tiny packages
  (rzOk; rzNetA, rzNetB, rzNetC whose configure prints R's "cannot
  open URL" and fails, so classified network after 3 tries;
  rzNetDep importing rzNetA; rzHard printing "configure: error"), all
  expect ok, run with the compile tree and stress env of a build of
  the same lock: `--strict rzOk rzNetA`: 1 network row, limit 2,
  exit 0; `--strict rzOk rzNetA rzHard`: rzHard (!), exit 1;
  `--strict rzOk rzNetA rzNetB rzNetC rzNetDep`: 4 network rows
  (rzNetDep skipped behind rzNetA counts), above 2, exit 1; the same
  with `--network-limit=4`: exit 0; `--strict --network-limit=0 rzOk
  rzNetA`: exit 1; without `--strict`: exit 0; `--network-limit=abc`:
  stops with its message. report.json of the 4-row run: 4 rows
  `"network":true`, 1 false. `--help` prints the two options.
- env.sh, fake tasks that source it with R_ZIG_ERRTRAP_DIR set (in
  `pixi run --locked`): killed by KILL once, then fine: one rerun
  line on stderr, exit 0; killed twice: the rerun line, exit 137,
  2 runs; `false` after printing an error: no rerun, exit 1; `exit
  3`: no rerun; TERM: no rerun, 143; its stdout reader gone: no
  rerun, 141; a success: one run; stdout captured by `$(...)`: only
  the second run's line in it; GITHUB_ACTIONS=true adds the
  ::warning:: line; R_ZIG_ERRTRAP_DIR unset: no watcher, no rerun,
  137. The records' end lines say runs=2 for the reruns.
  shellcheck 0.11.0: the same findings as before the change (11
  SC2034 for env.sh's exported names).
- Patch 0031: `pixi run --locked fetch` applied the 27 patches of the
  series (fetch.zig's patcher, no fuzz); `patch -p1 -F0` applies it to
  the pristine file; reg-tests-1c.R run as tests/Makefile.common runs
  it (`R --vanilla <`, LC_ALL=C, TZ=UTC) with a zig-built R 4.6.2 of
  the same lock: exit 0 three times (R reached 400, 400 and 200). The
  check under a simulated Windows timer (15.625 ms ticks floored to
  0.01 s), 20 times each: the patched lines measured t1 0.10 to 0.21
  s; the original lines 0.01 to 0.04 s. With 1/16 s ticks the
  original read t1 0 (0.001) all 20 times, so any tick of t2 fails
  it; the patched lines measured 0.12 to 0.18 s and passed.

## Not tested

- Windows: env.sh's MSYS shape (how=killed) and patch 0031 on
  windows-11-arm, where the failures were; no Windows host was used.
- stress.yaml: no CI run; the workflow passes `--strict` and takes the
  default limit.
- stress.R's `--conda` distribution: not run (the change is in the
  report and the exit status, which both distributions share).
