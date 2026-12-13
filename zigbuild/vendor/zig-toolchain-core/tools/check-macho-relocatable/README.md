# check-macho-relocatable

Fails when a Mach-O file in a built `.conda` package holds a path that
does not travel with the package (register M-13: no relink on osx,
relative rpaths, tripwire).

Status: reference implementation in Python, from flang-pixi
(`scripts/check-macho-relocatable.py` at commit 9d390648). The Zig port
belongs with the other M-13 tools.

## Why

With rattler-build's relinking turned off on osx
(`dynamic_linking: binary_relocation: false`), nothing rewrites an
absolute rpath or install name that a build step left behind. Relinking
re-signs every file, and neither signer it can use is reproducible and
valid on every host (flang-pixi docs/10, 2026-12-08).

## Rule

For every thin 64-bit Mach-O image in the payload (`pkg-*.tar.zst`),
fat files included:

- `LC_RPATH`, `LC_ID_DYLIB`, `LC_LOAD_DYLIB`, `LC_LOAD_WEAK_DYLIB`,
  `LC_REEXPORT_DYLIB`, `LC_LAZY_LOAD_DYLIB` and `LC_LOAD_UPWARD_DYLIB`
  must start with `@rpath/`, `@loader_path`, `@executable_path`,
  `/usr/lib/` or `/System/Library/`.
- Anything else is reported as `<member>: <command> <path>`. Exit 1.
- A package without Mach-O files passes, so the check can run for every
  target, on any host.

## Use

```sh
python3 check-macho-relocatable.py PKG.conda...
```

Needs Python >= 3.14 (`compression.zstd`).

## Where flang-pixi runs it

After every stage build, for every target: in CI
(`.github/actions/stage/action.yml`) and in the local stage scripts.
All of flang-pixi's osx-arm64 and osx-64 packages (llvm-zig, lld-zig,
flang-zig, flang-rt-zig, llvm-openmp) pass it.
