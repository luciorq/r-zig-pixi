# The shared test table

One table of compiler-wrapper cases that all three repositories run in
CI (register M-1, M-2, M-5, M-6, D-10, D-23, M-21, M-22). A row says: these words given to this tool, for
this target, become these words for zig, with these environment
variables set for it.

## What a row tests

The table tests the module's own entry point, a pure function applied
before any project defaults:

```zig
rewrite(allocator, tool, target, env, facts, in) -> out { words, env }   // or error with a message
```

`facts` is what the caller knows about the command that its words do
not say, from reading files (for example, whether an input object has
debug info); `rewrite` itself reads no file. `out.env` holds the
environment variables to set for zig, as name and value pairs.

Every repository's test runner calls this same function with the row's
fields and compares the result's words with `.out` and its environment
with `.env_out`. Project defaults (`-target`, `-mcpu=baseline`, project
flags) are not part of a row. Until a repository has adopted the
module, it may compare its own wrapper instead, after removing its
defaults; that is a stopgap only.

## Format

One ZON file per rule group (`linker.zon`, `link.zon`, ...), each a
list of rows:

```zig
.{
    .{
        .id = "M2-001",
        .tool = .cc, // cc, cxx, ld
        .target = "x86_64-windows-gnu",
        .in = .{ "-Wl,--exclude-libs,ALL", "a.o" },
        .out = .{"a.o"},
        .rule = .drop, // keep, rewrite, drop, fail
        .why = "zig rejects --exclude-libs on every target (C-1)",
    },
}
```

Required fields:

- `.id`: the register menu the row implements (M-2, M-6, ...) and a
  number, such as `M2-001`. Ids are never reused.
- `.tool`: `cc`, `cxx` or `ld`.
- `.target`: a zig target triple, or `"any"` for a row that holds on
  every target.
- `.in`, `.out`: the words before and after the shared rules, in order.
  `.out` is empty for `.fail`.
- `.rule`: `keep`, `rewrite`, `drop` or `fail`. A `.fail` row also gives
  `.message`, a substring of the error. A row that sets an environment
  variable (a non-empty `.env_out`) is a `.rewrite` row, also when its
  words do not change.
- `.why`: one line, with the register row, finding or older test id it
  comes from.

Optional fields:

- `.env`: environment the rule reads, as `.{ .{ "NAME", "value" } }`
  (for example `ZIG_LIBCXX` or `R_ZIG_ENV_LIBS`). Default: none set.
- `.facts`: the facts the caller gives, as `.{ .debug_inputs = false }`.
  Default: `.{}`, every fact unknown.
- `.env_out`: the environment variables `rewrite` sets for zig, in its
  order, as `.{ .{ "NAME", "value" } }`. Default: none.
- `.zig`: `.any`, `.upstream` or `.conda_forge`, for a rule that holds
  for one zig only. Default: `.any`.
- `.program`: the program `rewrite` gives the words to instead of zig
  (its `.run` result: an Emscripten link's emcc or em++). `.out` and
  `.env_out` are then that program's words and environment. A row with
  `.program` is a `.rewrite` row. Default: none, the command is zig's.
- `.target_out`: the target `query_words.target` gives for the row's
  `.target` and `.in`, the target the wrapper gives zig (rule group
  M-21). The row then names its `.target` (not `"any"`). Default: none,
  not checked.
- `.entry`: the function the row checks instead of `rewrite`, for a
  rule group that is no step of `rewrite` (register M-22,
  `src/rust_words.zig`): `.rust_link` (`linkWords`), `.rust_cxx`
  (`libcxxWords`), `.rust_platform` (`platformWords` and `without`:
  every platform word removed) or `.rust_match` (`platformWords`,
  `matches`, `archOf` and `without`: the target words whose triple
  matches the row's target's OS and arch, and the -arch words of its
  arch, removed; every other word kept) or `.rust_native`
  (`nativeStaticLibs`: rustc's `--print native-static-libs` note as
  the words of a zig link's pkg-config Libs line). These rows test core's
  functions only, never a wrapper's policy: what a wrapper does with a
  word that names another platform (stop, accept, ...) is tested in
  that wrapper's repository. Such a row has `.tool = .cc`, is no
  `.fail` row (the functions have no error) and has no `.env`,
  `.facts`, `.env_out`, `.program` or `.target_out`; a `.rust_match`
  row names its `.target`. Default: `.rewrite`.

## Rules for rows

- One rule per row. A case that combines rules (for example
  `-Wl,-L,dir,--exclude-libs,ALL`) is split into one row per rule.
  When the words for one rule also start another, the row holds the
  other rule off with its other fields, so `.out` and `.env_out` show
  its own rule only. A Windows image link starts both Windows link
  rules: a row for another rule ends with `-Wl,-Brepro` (in `.in` and
  `.out`) and sets `_LINK_` to `/OPT:NOICF` in `.env`. The strip rule
  starts only on a row that gives `.facts = .{ .debug_inputs = false }`.
- One spelling per row. Give each spelling its own row: `-Wl` with one
  item, `-Wl` with two items, `-Xlinker` pairs, and the bare forms (such
  as `-z muldefs`, `--disable-auto-import`).
- Id ranges:
  - `M2-001` to `M2-099`: the linker rules taken over from r-zig-pixi's
    linker_args.zig, in its order (`linker.zon`).
  - `M6-001` to `M6-099`: the strip rule (linux, macOS) and the NOICF
    rule (Windows) of `src/link_rules.zig` (`link.zon`).
  - `D10-001` to `D10-099`: the -Brepro rule (Windows) of
    `src/link_rules.zig` (`link.zon`).
  - `M2-101` to `M2-199`: the --exclude-libs rule of
    `src/linker_args.zig`, from flang-pixi's build.sh (`exclude-libs.zon`).
  - `M5-001` to `M5-099`: the driver's -l words of `src/lib_words.zig`
    (one spelling; Windows library names) (`lib-words.zon`).
  - `D23-001` to `D23-099`: the mode words of `src/mode_words.zig`
    (`-E` with `-c`) (`mode-words.zon`).
  - `E1-001` to `E1-099`: an Emscripten target's compile and link words
    of `src/emscripten.zig` (`emscripten.zon`).
  - `M21-001` to `M21-099`: the target of a query of
    `src/query_words.zig` (`query-words.zon`); the words never change.
  - `M22-001` to `M22-099`: rustc's link words, `M22-101` to `M22-199`:
    the C++ runtime, `M22-201` to `M22-299`: target and -arch words,
    `M22-301` to `M22-399`: rustc's native-static-libs note, of
    `src/rust_words.zig` (`rust-words.zon`).

## Running

`zig build test` runs `runner.zig` on this directory: every row of
every `*.zon` file, against `rewrite` in `src/rewrite.zig`. A row for
`"any"` target runs for each OS and CPU the repositories build for.
Rows for one zig run only with `-Dzig=upstream` or `-Dzig=conda_forge`
and are skipped otherwise. The runner also checks each row's own
fields: unique ids over all files, a `.keep` row's `.out` equal to its
`.in` and its `.env_out` empty, a `.rewrite` or `.drop` row's not, and
a `.message` on `.fail` rows only (which have no `.out` or `.env_out`).
A new rule group needs a new `.zon` file here and a step in `rewrite`;
the runner needs no change. A group that is no step of `rewrite` (M-21,
M-22) needs a field or an `.entry` here, and the runner checks it.
