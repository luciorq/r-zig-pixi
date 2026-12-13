# b21-core3: zig-toolchain-core v0.3.0

zig-toolchain-core v0.3.0 (tag on de1ab7b) adds to v0.2.0, for the
wrapper rules rzig calls (compiler.sharedRules):

- --exclude-libs dropped inside -Wl, and -Xlinker, and its `=` form
  on its own (flang-pixi's rows, M2-101..111);
- a new rule group, lib_words (register M-5): every `-l <name>` as
  `-l<name>`, on every target, so the -l rules after it (rzig's
  libstdcxx, flang_rt, windows.libs) see one spelling; and on Windows
  targets -lsynchronization as -lapi-ms-win-core-synch-l1-2-0.

It also carries tools rzig does not use (canonicalize-conda and its
Zig port, check-macho-relocatable). This branch vendors v0.3.0 and
drops rzig's own copy of the synchronization rename (windows.zig
mingw_names).

Base: relock-flang3 (478ee46, PR #82), on main a2af912.

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| B21-D1 | the two-word `-l synchronization` (rzig renamed only `-lsynchronization`; libs-zig-pixi both) | **(a) the core joins every two-word -l before any -l rule, skipping a -l that is another option's value, and renames -lsynchronization on Windows (one rule, both wrappers)**; (b) intercept `-l synchronization` alone; (c) leave it | user (a), 2026-12-13 |
| B21-D2 | where | **(a) in core v0.3.0 (folded in before the tag)**; (b) a later tag | user (a), 2026-12-13 |
| B21-D3 | rzig's mingw_names | **(a) dropped: windows.libs is called only from compiler.argv, after sharedRules, so every -lsynchronization arrives renamed** | implementer default, 2026-12-13 |
| B21-D4 | the copy | **(a) the whole v0.3.0 tree replaces v0.2.0's; zig-toolchain-core.txt gets its tag, commit and tree hash, which rzig-test checks** (S-2, as B20-D4) | user (S-2), 2026-12-11 |

## Findings

| id | tag | finding |
|---|---|---|
| F1 | V | Before: upstream zig 0.17.1 stops at `-lsynchronization` and `-l synchronization` ("unable to find dynamic system library"), conda-forge's links both; `-lapi-ms-win-core-synch-l1-2-0` links with both. rzig passed `-l synchronization` through unchanged, so that spelling linked with one zig only (omega, 2026-12-13, x86_64-windows-gnu -shared). |
| F2 | V | Other separate-value spellings: zig rejects `-Wl,-lsynchronization` and `-Xlinker -lsynchronization` on its own ("unsupported linker arg", both zigs); through the core (linker_args, then lib_words) they become the API set's -l. |
| F3 | V | zig-toolchain-core v0.3.0's tree hash (tools/tree-hash.zig over the vendored copy): d5f6c636...133145; rzig-test checks it ("v0.3.0 tree hash ok"). |
| F4 | V | rzig-test with conda-forge's and upstream zig 0.17.1: 298/298 (the new argv test included), 15, 7, 11 (omega). |
| F5 | V | rzig's Windows command for `-lsynchronization`, `-l synchronization`, `-Wl,-lsynchronization` and `-Xlinker -lsynchronization`: each the API set's -l twice (the caller's, renamed, and the DLL link's default), no `synchronization` left, and each links with upstream zig 0.17.1; rzig builds for x86_64- and aarch64-windows-gnu (omega). |
