# b19-trace: rzig's trace lines on Windows, and pkg-parity's check

Wave 18's first item. pkg-parity compares rzig's command lines
(RZIG_TRACE) between the zig and the make path. On hosted Windows
runners, the zig path's log twice missed lines of one compile whose
object was built and linked: b15-release F75 (windows-11-arm, one of
cli's 29 lines) and the `_16` rehearsal (run 48952913810,
windows-latest / openblas, upstream zig). This branch makes a failed
write less likely to lose a line, and keeps such a loss from failing
the check.

Base: main be37986 (PR #78, build 17).

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| B19-D1 | the pkg-parity trace flake | **(a) rzig tries a failed write of its own output again, up to 3 times in a row (stdio.zig); pkg-parity runs the zig path once more when its command lines lack some of make's and add none, and fails if the second run differs too**; (b) only the pkg-parity rerun; (c) no change, rerun the job | user (a), 2026-12-12 |
| B19-D2 | which comparisons rerun | **(a) tier 1's packages only, where both losses were**; (b) also R CMD SHLIB's shapes and H8 | implementer default, 2026-12-12 |

## Findings

| id | tag | finding |
|---|---|---|
| F1 | V | The rehearsal's artifact (pkg-parity-logs-openblas-windows-latest-upstream), zig vs make path: self 27/28, environment 108/112, cache 26/28, zig commands 26/28 (with the link), tier1 echoes 27/27. One compile, keypress-win.c, has its self and four environment lines, but not its cache line or its zig command line. Those come from the next two `ctx.warn` calls (main.zig); `cache.root` between them only reads the environment. |
| F2 | V | A Windows Server 2025 VM, a test program: 32 children write 200 lines each to stderr while the parent writes 200 to stdout, all through one inherited `> log 2>&1` handle. Through Git Bash: 20 of 20 runs complete. Through Rscript's `system()`: 20 of 20 complete. Both handles are synchronous disk files (FILE_SYNCHRONOUS_IO_NONALERT), so the writes on the shared file object are atomic. |
| F3 | I | Not an interleaving race: the two lines were never written. One process's writes failed, and `Ctx.warn` drops a failed write without a word, so the status is unknown. What differs on hosted runners (Defender is on there, off on the VM) is a guess. |
| F4 | V | `stdio.writeAll` on Windows tries a failed NtWriteFile again, `tries` (3) times in a row at most (`writeTrying`, unit test "writeAll's tries"). rzig-test 309 of 309 with each zig 0.17.1; rzig.exe builds for x86_64- and aarch64-windows-gnu with each zig. |
| F5 | V | pkg-parity's `lost_only` on the rehearsal's lists: zig vs make → rerun; make vs zig → no rerun (the check fails as before); a list against itself → no rerun. |

## Not in this branch

Wave 18's other items: rzig's single-job cache keying (ZT-173), one R
on Windows, zig-openblas, WHEEL-1, Windows cairo.
