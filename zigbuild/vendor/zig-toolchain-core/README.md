# zig-toolchain-core

The compiler-wrapper rules, link shims and checks shared by
[libs-zig-pixi](https://github.com/luciorq/libs-zig-pixi),
[r-zig-pixi](https://github.com/luciorq/r-zig-pixi) and flang-pixi, so
that the three repositories build with zig the same way on every OS.

Upstream zig (the ziglang.org release) is the reference. conda-forge's
zig gets small, isolated workarounds that do nothing with upstream zig.
The zig version is 0.17.1.

## Contents

| path | what |
|---|---|
| `src/shim/setjmp.zig` | x86_64-windows-gnu link shim: objects from upstream zig and from conda-forge zig link together (register M-3) |
| `src/root.zig` | root of the shared Zig code; the wrapper core and the linker table land here (M-1, M-2) |
| `tests/table/` | the shared wrapper test table and its format |
| `tests/shim/` | setjmp/longjmp across two objects, linked with the shim |
| `tools/tree-hash.zig` | one sha256 for a directory tree, to check a vendored copy |

```sh
zig build        # zig-out/lib/x86_64-windows-gnu/setjmp-shim.o
zig build test   # unit tests; zig-out/bin/setjmp-shim-test.exe
```

`setjmp-shim-test.exe` prints `lib_run=7` and `ok` on Windows.

## The setjmp shim

conda-forge's zig patches MinGW's `setjmp.h` (`mingw-setjmp-no-crtimp`),
so on x86_64 Windows its objects call `_setjmp`, which its libmingw32
provides. Objects from upstream zig call the CRT import
`__imp__setjmp`. When conda-forge's zig links both kinds, lld fails
with `__intrinsic_setjmp was replaced`.

The shim defines `__imp__setjmp` and points it at
`__intrinsic_setjmp`. Each link then resolves setjmp the way that zig's
own programs do: upstream zig imports it from the CRT, conda-forge's
zig takes libmingw32's. It is safe in every x86_64-windows-gnu link with
either zig. Both zigs build it to the same bytes. Link it as an object,
or as an archive member, which is pulled in only when `__imp__setjmp`
is undefined. aarch64 needs nothing.

Tested: objects from either zig, linked by either zig (8 combinations),
run on Windows Server 2025.

## Vendoring

Each repository checks in a copy of a tagged release (decision S-2):

1. Copy the release's tree to the repository's vendor directory.
2. Record the tag and the tree hash beside it.
3. In CI, run `zig run tools/tree-hash.zig -- <vendor dir>` and compare
   with the recorded hash.

The tree hash of a release is in its release notes. Copy the whole
tree, including `.gitattributes`: it turns off end-of-line conversion
for the copy, so a Windows checkout with `core.autocrlf=true` gives the
same bytes as a Linux one. The executable bit and empty directories do not
count; paths use `/` on every OS and sort by their UTF-8 bytes.

## License

MIT, see [LICENSE](LICENSE).
