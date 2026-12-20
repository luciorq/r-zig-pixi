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
| `src/shim/dso_fini.zig` | linux-gnu shared-library finalization object: crtbeginS.o's `__dso_handle` and `.fini_array` call of `__cxa_finalize`, which zig's shared links lack; without it a library's C++ static destructors run at exit after `dlclose` unmapped them, and the process crashes |
| `src/root.zig` | root of the shared Zig code; the wrapper core lands here (M-1) |
| `src/rewrite.zig` | `rewrite(allocator, tool, target, env, facts, in)`, the entry point the test table tests; one step per rule group |
| `src/targets.zig` | the targets the repositories build for, one record per conda subdir: OS, CPU, zig triple, zig-libs directory, flang triple; the Emscripten version the table's rows passed with. No dependency on `rewrite`: root.zig and build.zig both export it |
| `src/emscripten.zig` | rule group E-1: an Emscripten target (wasm32, wasm64). A compile is zig's with emcc's code generation first; a link is emcc's or em++'s (`Result.run`), a `-shared` link a side module |
| `src/mode_words.zig` | rule group D-23: `-E` with `-c`, every `-c` dropped, as gcc and clang let `-E` win |
| `src/linker_args.zig` | rule group M-2: linker options zig cc cannot take, out of `-Wl,` and `-Xlinker` |
| `src/lib_words.zig` | rule group M-5: the two-word `-l <name>` as `-l<name>`, and on Windows `-lsynchronization` as `-lapi-ms-win-core-synch-l1-2-0` |
| `src/link_rules.zig` | rule groups M-6 and D-10: `-Wl,--strip-debug` on linux and macOS links, `/OPT:NOICF` in `_LINK_` and `-Wl,-Brepro` on Windows image links |
| `src/debug_info.zig` | whether a link's input objects have debug info, for `Facts.debug_inputs` |
| `src/query_words.zig` | rule group M-21: the target of a query. A command with no input that only asks the compiler something (`-dumpversion`, `-dumpmachine`, `-v`, `-###`, `-print-*`) gets the linux target without its glibc version, which clang rejects there; a wrapper calls `query_words.target` on the target it gives zig (not a step of `rewrite`: the floor is each repository's) |
| `src/rust_words.zig` | rule group M-22: rustc's, cargo's and cc-rs's words. `classify` and `matches` read cc-rs's `--target=<LLVM triple>` and macOS' `-arch` (`platformWords`, `without`; what to drop or refuse is the wrapper's policy); `linkWords` rustc's link words zig cannot take (`-Wl,-O<n>`, the cortex-a53 word, the windows-gnu and gnullvm words); `libcxxWords` `-lstdc++` as zig's `-lc++`; `nativeStaticLibs` rustc's `--print native-static-libs` note as the words of a zig link's pkg-config Libs line (one `-lunwind` at the end, no `-lc`/`-lSystem`, M-5's `-lsynchronization`); `progName` the answer to `--print-prog-name=`; `responsePath` and `responseWords` rustc's response file. Not a step of `rewrite`: a wrapper calls it first |
| `src/address_space.zig` | ASLR off (personality `ADDR_NO_RANDOMIZE`, linux hosts) before the wrapper execs zig, when SOURCE_DATE_EPOCH is set: zig 0.17.1's register choice depends on addresses for some inputs (libs-zig-pixi S8-F59) |
| `tests/table/` | the shared wrapper test table, its format and its runner (`runner.zig`) |
| `tests/shim/` | setjmp/longjmp across two objects, linked with the shim |
| `tests/dso_fini/` | a C++ shared library's static destructor at `dlclose`, with and without the dso_fini object (`zig build test` on linux-gnu hosts) |
| `tools/tree-hash.zig` | one sha256 for a directory tree, to check a vendored copy |
| `tools/canonicalize-conda/` | makes a rattler-build `.conda` byte-for-byte reproducible (register M-10): the Python reference, its Zig port, the fixture and vectors |

```sh
zig build        # zig-out/lib/x86_64-windows-gnu/setjmp-shim.o,
                 # zig-out/lib/{x86_64,aarch64}-linux-gnu/dso_fini.o
zig build test   # unit tests, the test table, the dso_fini test (linux-gnu
                 # hosts); zig-out/bin/setjmp-shim-test.exe
zig build test -Dzig=upstream   # also the table rows for that zig (or conda_forge)
zig build test -Dzig-libs=<env>/zig-libs/<triple>   # also canonicalize-conda's
                 # fixture test, and zig-out/bin/canonicalize-conda (libzstd from zig-zstd)
```

`setjmp-shim-test.exe` prints `lib_run=7` and `ok` on Windows.

## The wrapper rules

A compiler wrapper calls one function on the words it gives zig, before
its own defaults:

```zig
const ztc = @import("ztc"); // src/root.zig
const facts: ztc.Facts = .{ .debug_inputs = ztc.debug_info.anyInput(io, words) };
const out = switch (try ztc.rewrite(arena, .cc, "x86_64-linux-gnu", env, facts, words)) {
    .out => |o| o,
    .fail => |msg| return fail(msg), // the caller's: stop the build with msg
};
// run `zig cc` with out.words, with each pair of out.env set
```

- `env` is the caller's environment as name and value pairs
  (`ztc.Env`); rules read it (the NOICF rule reads `_LINK_`).
- `facts` (`ztc.Facts`) is what the caller knows that the words do not
  say. `debug_inputs`: whether an input object has debug info; null
  (the default) when the caller did not look, and then the strip rule
  does nothing. `ztc.debug_info.anyInput(io, words)` computes it; it
  does not expand response files (`@file`).
- `out.words` are the words for zig; `out.env` the variables to set for
  it (name and value pairs; the value already includes the caller's,
  where a rule keeps it).

The rule groups and their order are in `src/rewrite.zig`; each group's
reasons are in its file. Changes since v0.1.0: `rewrite` takes `facts`
before `in`, and `Result.out` is `ztc.Out` (`words`, `env`) instead of
the words alone. Changes in v0.4.0: `Result` has a third case, `.run`
(`ztc.Run`: `program`, `words`, `env`), another program's command, an
Emscripten link's; a caller that switches on `Result` must handle it,
and never gives its words to zig. `Facts.emscripten` names an Emscripten
target's Emscripten (emscripten-forge's package root); without it
`rewrite` refuses that target's words. `ztc.targets` and
`ztc.emscripten` are new. Changes in v0.5.0: `ztc.query_words` is new
(rule group M-21). A wrapper that floors linux at a glibc version gives
zig `ztc.query_words.target(floored, words)` as its `-target`: for a
query with no input file (`-dumpversion`, `-dumpmachine`, `-v`, `-###`,
`-print-*`) that is the triple without the version, which clang rejects
there; for anything else it is the floored triple. `rewrite` is
unchanged. Changes in v0.5.1: the strip rule (M-6) adds no
`-Wl,--strip-debug` to a query (`query_words.isQuery`); clang counts
that word as an input, so `-v` ran a link and `-###` printed one. No
API change. Changes in v0.6.0: `ztc.rust_words` is new (rule group M-22),
for a wrapper that is cargo's linker and cc-rs's compiler, and for a
build that writes a Rust static library's pkg-config file
(`nativeStaticLibs`); it is no step of `rewrite`, which is unchanged.
The table rows gain an optional `.entry` field (tests/table/README.md),
so a repository's copy of the runner must come with this version.
`src/shim/dso_fini.zig` is new: the finalization object a wrapper
links first into every linux-gnu shared link (see "The dso_fini
object"); r-zig-pixi's copy moved here, so each repository builds it
from its vendored core.

## Emscripten targets

For a `wasm32-emscripten` or `wasm64-emscripten` target the caller
finds emscripten-forge's emscripten package (the environment with
`bin/emcc` and `opt/emsdk`) and gives its root as `Facts.emscripten`:

```zig
const facts: ztc.Facts = .{ .emscripten = em_root };
switch (try ztc.rewrite(arena, .cc, "wasm32-emscripten", env, facts, words)) {
    .out => |o| {}, // a compile or a driver query: run `zig cc` with o.words
    .run => |r| {}, // a link: run r.program (emcc, em++) with r.words, r.env set
    .fail => |msg| return fail(msg),
}
```

zig compiles, with emcc's code generation, so its objects match
emscripten-forge's libraries (the same wasm features); emcc links, as
zig has no Emscripten libc or JavaScript runtime. The values are
r-zig-pixi's, checked there by building R and R packages for
emscripten-wasm32 with both zigs (its `.github/devdocs/w19-wasm/PLAN.md`).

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

## The dso_fini object

zig links linux-gnu shared libraries for a named target (its own
glibc, what a wrapper passes; not the native target, which takes the
host's libc and crtbeginS.o) without gcc's crtbeginS.o, so a
library has no `.fini_array` entry that calls `__cxa_finalize`, and
lld's `__dso_handle` is the image base. Handlers the library registers
with `__cxa_atexit` (C++ static destructors) or `atexit` stay
registered after `dlclose`, and glibc calls them at exit, after the
library's code is unmapped: the process crashes (SIGSEGV). Seen with R
packages unloaded before R quits, and with a zig-built `libtbb.so`.

`src/shim/dso_fini.zig` is crtbeginS.o's part: a weak, hidden
`__dso_handle` and a `.fini_array` entry that calls glibc's weak
`__cxa_finalize` with it, so the handlers run when the library is
unloaded. Compile it for the target, position independent,
ReleaseSmall and stripped (`zig build` installs one per linux arch), and
link it as the first input of every linux-gnu shared link (`-shared`),
where gcc puts crtbeginS.o. Leave it out with `-nostartfiles` or
`-nostdlib`, and for executables, static archives, macOS and Windows.
A crtbeginS.o that a link names itself still wins: `__dso_handle` is
weak here.

Tested by `zig build test` on linux-gnu hosts (`tests/dso_fini/`): a
C++ static destructor in a zig-linked shared library runs at `dlclose`
with the object, and does not without it.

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
