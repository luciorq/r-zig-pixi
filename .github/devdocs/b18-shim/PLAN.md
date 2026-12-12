# b18-shim: the setjmp shim and reproducible PE timestamps

Build 17's first wave. Two rzig changes, both for links on Windows:

1. Every Windows image link gets `-Wl,-Brepro`, so lld writes a hash
   of the image as the PE timestamp, not the time of the link
   (register ZT-112, D-10).
2. x86_64 links get zig-toolchain-core's setjmp shim (register M-3,
   ZT-070), so r-zig links libs-zig-pixi's win-64 archives built with
   upstream zig (libs D250).

Base: main 310a203 (PR #77, `_16`'s release record). This branch must
merge after `_16` is published: the publish run builds from main.

Tags: **V** verified (a command, a log line or file:line), **I**
inferred, **A** assumption.

## Decisions

| id | question | options (chosen in bold) | who, when |
|---|---|---|---|
| B18-D1 | the PE timestamp of package DLLs (D-10) | **(a) rzig adds `-Wl,-Brepro` to every Windows image link: the stamp is a hash of the image, as zig gives an optimized link**; (b) rzig sets SOURCE_DATE_EPOCH to a release value when it is unset (D-10 as first written) | implementer default, 2026-12-12 (user may override) |
| B18-D2 | where the shim goes | **(a) into cfguard.o, the x86_64 object rzig already adds to every image link: no new file to package, ship or check**; (b) a separate setjmp-shim.o beside it | implementer default, 2026-12-12 |
| B18-D3 | the copy of zig-toolchain-core | **(a) the whole v0.1.0 tree in zigbuild/vendor/zig-toolchain-core, its tag and tree hash in zigbuild/vendor/zig-toolchain-core.txt, the hash checked by rzig-test on every CI leg** (S-2) | user (S-2), 2026-12-11 |
| B18-D4 | the number | **(a) 17, with its recipe entry, in this branch** (as b16-bump did for 16) | implementer default, 2026-12-12 |

B18-D1 (a) over (b): a hash needs no epoch to carry, stays the same
across releases, and does not follow rattler-build's
SOURCE_DATE_EPOCH (the build's start time). With -Brepro, lld ignores
SOURCE_DATE_EPOCH (F2).

## Findings

| id | tag | finding |
|---|---|---|
| F1 | V | zig 0.17's PE timestamp for a stripped (`-s`) DLL: with no -O, SOURCE_DATE_EPOCH, else the time of the link; with -O2, a hash of the image. Two links of one DLL in two directories: no -O differs, -O2 and `-Wl,-Brepro` give equal bytes. zig cc rejects `-Wl,--no-insert-timestamp` and `-Wl,--Brepro` ("unsupported linker arg"). R's DLLFLAGS is `-s` and its package links carry no -O, so every package DLL had a time stamp (T85). |
| F2 | V | Both zigs 0.17.1, x86_64 and aarch64-windows-gnu: `-Wl,-Brepro` gives equal DLLs (4 of 4); with SOURCE_DATE_EPOCH set too, the stamp is the same hash as without it (4 of 4). |
| F3 | V | An unstripped image still differs with -Brepro or SOURCE_DATE_EPOCH (8 bytes): its CodeView record names a .pdb in zig's cache (b15 F69). R's links strip. |
| F4 | V | rzig-test with -Brepro: 308 of 308 with each zig; 16 expected argument lists gained `-Wl,-Brepro` after rzig's import library. A dry run (RZIG_PRINT_ARGV, RZIG_OS) of winshlib.mk's link shows it on windows, not on linux. |
| F5 | V | The setjmp shim in cfguard.o, both zigs 0.17.1 (link-objects-test.sh): a DLL of one object calling `_setjmp` through the CRT import (`__imp__setjmp`, upstream zig's setjmp.h) and one calling `_setjmp` directly (conda-forge zig's) links with cfguard.o on both zigs. Without it conda-forge's zig stops: "__intrinsic_setjmp was replaced" (ZT-070); upstream zig links. |
| F6 | V | A DLL with no .def file that links cfguard.o exports no `__imp__setjmp` (lld's MinGW auto-export leaves `__imp_` names out). cfguard.o is the same bytes from both zigs. |
| F7 | V | The vendored tree's hash equals v0.1.0's (2624258c...); rzig-test checks it and passes with both zigs. |
| F8 | V | After the merge (b19-trace records it): on the delta Windows Server 2025 VM, core's shim test programs, compiled by either zig and linked by either zig with this branch's cfguard.o, `-Wl,-Brepro` and `-s`, print `lib_run=7 ok` (8 of 8); so does a program using a DLL built that way. The control without the shim does not link with conda-forge's zig. Earlier, before the VM was free, this row said the test had not run. |

## Not in this branch

Wave 18's other items: rzig's single-job cache keying (ZT-173), one R
on Windows, zig-openblas, WHEEL-1, Windows cairo. The pkg-parity
trace flake: b19-trace.
