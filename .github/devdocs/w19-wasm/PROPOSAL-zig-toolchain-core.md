# Proposal: Emscripten targets in zig-toolchain-core

Status: proposal (wave 19 S11-D18 a, step two), 2026-12-17. For the
libs-zig-pixi and flang-pixi sessions. Nothing changes in the core until
the user approves it, and the sessions agree on it.

Implemented 2026-12-17 (PLAN.md S11-D20 b, S11-F28): r-zig-pixi made the
core change itself as v0.4.0, with libs' answer 1 (src/targets.zig, no
import but std, re-exported); vendored here; rzig uses it.

Update 2026-12-17 (PLAN.md S11-F26, F27): libs-zig-pixi builds no wasm
libraries now (libs D288): emscripten-forge 6x's serve, and their
objects carry exactly our feature set. So libs is not step 1 below; who
is, is open (PLAN.md S11-D20). libs' answers to the open questions are at
the end.

## Why

r-zig-pixi now builds R for `emscripten-wasm32` and cross-builds R
packages for it (PLAN.md S11-F21 to F23). About half of that code is
not about R. It is how a zig-based compiler wrapper compiles and links
for Emscripten (S11-F24):

- libs-zig-pixi needs the same rules to build zlib, bzip2, xz, PCRE2,
  libiconv and the rest into `zig-libs/wasm32-emscripten`.
- flang-pixi needs them to build the wasm Fortran runtime (flang-rt) and
  its intrinsic modules.

If each repository keeps its own copy, the three copies drift apart. That
is the problem the core exists to prevent ("so that the three
repositories build with zig the same way on every OS", its README).

## What moves, and what stays

Today these are in r-zig-pixi `zigbuild/tools/rzig/emscripten.zig` and
`zigbuild/tools/rzig/targets.zig`.

| Part | Moves to the core | Stays in r-zig-pixi |
|---|---|---|
| CPU features: `generic+bulk_memory+exception_handling+multivalue+mutable_globals+reference_types+simd128+sign_ext+nontrapping_fptoint-extended_const` | yes | |
| Code-generation words: `-fno-stack-protector -fwasm-exceptions -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh -mllvm -combiner-global-alias-analysis=false -mllvm -disable-lsr` | yes | |
| Sysroot include order: `--sysroot`, `-I include/fakesdl`, `-I include/compat`, C++ `-nostdinc++ -I include/c++/v1`, `-isystem include` | yes | |
| Compile or link (`isLink`: not `-c`/`-S`/`-E`, not a probe such as `--version`, `-v`, `-###`, `-print-*`, `-fsyntax-only`) | yes | |
| Link through emcc or em++: `-fwasm-exceptions -sSUPPORT_LONGJMP=wasm`, `-shared`/`-dynamiclib` as `-sSIDE_MODULE=1`, `-m64` on wasm64, Emscripten's `bin` first on PATH for emcc only | yes | |
| Per-target facts not about R: zig triple, flang triple, zig-libs directory name, conda subdir, CPU features | yes, as a shared target table | |
| Finding Emscripten, flang and zig-libs in R's environments | | yes: rzig's environment rules. The core takes the Emscripten root as a fact. |
| R's facts: config set, R_HOME, R_ARCH, library suffix, channel names; empty LIBR/BLAS/LAPACK/FLIBS since R.wasm exports them; R_PLATFORM, Rconfig.h, the Built field, `--libs-only`, wasm-tree | | yes |
| Emscripten as a toolchain group and its missing-text (groups.zig) | | yes |

## API change

`rewrite(allocator, tool, target, env, facts, in)` returns words for zig
(`Result.out`, an `Out` of words and env) or a refusal (`Result.fail`). An
Emscripten link does not run zig, so the result needs a third case:

```zig
pub const Result = union(enum) {
    out: Out,
    /// run `program` (an absolute path) with `words` and `env` instead
    /// of zig: an Emscripten link (emcc or em++)
    run: Run,
    fail: []const u8,
};
pub const Run = struct { program: []const u8, words: []const []const u8, env: Env = &.{} };

pub const Facts = struct {
    debug_inputs: ?bool = null,
    /// an emscripten target's Emscripten root (the directory with
    /// bin/emcc; emscripten-forge: the environment). null: the target is
    /// not emscripten, or the caller did not find it (then rewrite
    /// fails with a message that says so)
    emscripten: ?[]const u8 = null,
};
```

The new union case is a breaking change on purpose. A caller that
switches on `Result` exhaustively stops compiling until it handles `.run`,
so no caller can pass emcc's words to zig by mistake. The core would go
to its next minor version, and each repository re-vendors it (the
vendored tree's hash is checked by `tools/tree-hash.zig`).

Targets: `wasm32-emscripten` now. `wasm64-emscripten` is in the table
from the start (S11-D17, S11-F20: `zig cc -target wasm64-emscripten`
plus `emcc -m64` works for C, C++, setjmp and side modules). Its rows in
the test table wait for a wasm64 flang-rt.

## Shared target table

The core gets `src/targets.zig`: one record per conda subdir, with the
fields every repository needs (subdir, zig query, zig triple, flang
triple, zig-libs directory name, OS, CPU). r-zig-pixi's
`zigbuild/tools/rzig/targets.zig` keeps R's fields and reads the rest
from the core. libs-zig-pixi's `toolchain/src/target.zig` does the same.
The zig-libs directory name (`wasm32-emscripten`), now a convention in
CONTRACT.md, becomes a value both sides read from one place.

## Tests

- New rows in the core's shared test table (`tests/table/`): a wasm32
  compile (C, C++), a probe (`--version`), a side-module link, an
  executable link, `-m64` on wasm64. Each row is checked against both
  zigs, as the other rows are.
- The values come from r-zig-pixi's checked runs: R.wasm builds and
  passes its smoke test, 22/22 packages give the same answers as native
  (S11-F10, F11), and route a builds 7 packages that give correct
  answers (S11-F23). Both zigs.

## Order

1. libs-zig-pixi: the core change (it is the first second user: it needs
   wasm libraries anyway). Its own wasm32 row, then the libraries into
   `zig-libs/wasm32-emscripten`.
2. r-zig-pixi: re-vendor the core. rzig's emscripten.zig keeps
   environment lookup and groups only; targets.zig reads the shared
   table. The 333 rzig tests and the S11 runs (s11c.sh, e5.sh) must give
   the same results.
3. flang-pixi: build the wasm32 flang-rt and modules with the core's
   rules, into `zig-libs/wasm32-emscripten` (asked separately,
   2026-12-17).

## Open questions for the sessions

1. Should the target table be part of `rewrite`'s module, or a separate
   module of the core that the build files can import without the
   wrapper?
2. libs-zig-pixi builds with CMake and meson as well as the wrapper.
   Should its cross files (CMake toolchain, meson cross file) for wasm be
   generated from the same table?
3. Who owns the Emscripten pin (6.0.8, emscripten-forge 6x)? Proposed:
   the core's table, as the zig version is the core's (0.17.1).

## libs-zig-pixi's answers (2026-12-17, PLAN.md S11-F27)

1. A separate module, `src/targets.zig`, with no dependency on
   `rewrite`, re-exported from root.zig, so build files and tests import
   it without the wrapper. libs keeps its own fields (wrapper GNU prefix,
   dlltool -m, rc target) in toolchain/src/target.zig and reads the rest
   from the core.
2. No generated cross files. libs' twelve CMake and meson files are
   short and commented; a wasm pair, if ever, is written by hand, and a
   unit test checks each file's system name, processor, wrapper prefix
   and zig-libs directory against the core's table.
3. The core's table records the Emscripten version its test rows passed
   with (6.0.8), as for zig 0.17.1. The conda pin stays in each
   repository's manifest or variants.yaml; a test there fails when it
   differs from the core's value.

