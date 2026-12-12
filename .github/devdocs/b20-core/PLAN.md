# b20-core: rzig applies zig-toolchain-core's shared rules

Wave 18's second item. zig-toolchain-core v0.2.0 (tag on 00111aa) holds
the rules rzig and libs-zig-pixi's wrapper share: linker options zig
cc cannot take (M-2), the strip of debug info nobody asked for on
linux and macOS links, and lld's ICF off and a reproducible timestamp
on Windows image links (M-6, D-10). Until now rzig had its own copies
(linker_args.zig, strip.zig, windows.noIcf, windows.brepro). This
branch vendors v0.2.0 and has rzig call the core instead, so both
wrappers give zig the same words from one source.

Base: b19-trace (98c79b5).

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| B20-D1 | how rzig calls the core | **(a) one call of `rewrite(alloc, tool, target, env, facts, words)` where linker_args.rewrite was (compiler.sharedRules), the rule words at the end of the caller's, as the core places them**; (b) the core's predicates and flags at rzig's old places (no test changes, two sources of placement) | user Z-1 (one call, extended), 2026-12-11; placement: implementer default, 2026-12-12 |
| B20-D2 | the facts the core does not read | **(a) `debug_inputs` from debug_info.anyInput over the words with a response file's in its place, as zig reads them (rzig build's links name their objects in one); a -g inside a response file counts as debug info asked for (strip.wanted's behaviour)**; (b) the unexpanded words only | implementer default, 2026-12-12 |
| B20-D3 | the triple rzig gives the core | **(a) target.zigLibs (`<arch>-linux-gnu`, `<arch>-macos`, `<arch>-windows-gnu`): the core reads the OS from it, and rzig's macOS -target says `native`, which the core would read as the host's**; (b) rzig's -target | implementer default, 2026-12-12 |
| B20-D4 | the copy | **(a) the whole v0.2.0 tree replaces v0.1.0's; zig-toolchain-core.txt gets its tag, commit and tree hash, which rzig-test checks** (S-2, as B18-D3) | user (S-2), 2026-12-11 |
| B20-D5 | a panic in zig's HTTP client during `zig build fetch` (build 17's publish run: two upstream legs stopped on the first try with "attempt to use null value" in std.http, no second try or url) | **(a) each download try runs in a child process (`fetch --get <url> <part>`): a crash ends that try, the next try or url follows**; (b) leave it (the rerun passed); (c) find the null in std (needs the server answer that caused it) | user (a), 2026-12-12 |

## Findings

| id | tag | finding |
|---|---|---|
| F1 | V | The core's linker_args.zig is rzig's with Ctx replaced by an allocator: the same rules and tests (diff of the two, comments aside). |
| F2 | V | v0.2.0's tree hash with tools/tree-hash.zig: 03add42d...; libs-zig-pixi got the same from its own copy (libs S8-F47). |
| F3 | V | What changes on zig's command line: `-Wl,--strip-debug` (linux, macOS) and `-Wl,-Brepro` (Windows) move from before the caller's words to right after them, before the environments' -L, -rpath and -I, the C++ runtime and Windows' default libraries. zig cc reads both as switches, so their place changes nothing. _LINK_ is set as before. |
| F4 | V | rzig-test 297 of 297 with each zig 0.17.1 (309 before: the tests of linker_args.zig and strip.zig moved with the code to the core, which runs them in its CI and its shared table). Every expected argument list that changed (about 100 lines in compiler.zig and fortran.zig) only moves one of the two words of F3; no other word changed. |
| F5 | V | The macOS `--version` step (a `-c` so zig writes no a.o) now runs before the core, so a version query gets no strip flag, as before. |

| F6 | V | fetch with each try in a child, both zigs 0.17.1 (b20/omega-t2.txt, -t3.txt): 15 of 15 unit tests (outcomeOf: getOnce's exit codes, any other end a failed try); fetch builds for x86_64- and aarch64-windows-gnu and -macos. A dead url then CRAN: three "ConnectionRefused" tries, then CRAN's, checksum OK, the series applied. Try 1 killed by SIGABRT mid-transfer (as a panic ends it): "the try ended abnormally (.{ .signal = .ABRT })", try 2 downloads, rc 0. |

## Not in this branch

Wave 18's other items: rzig's single-job cache keying (ZT-173), one R
on Windows, zig-openblas, WHEEL-1, Windows cairo.
