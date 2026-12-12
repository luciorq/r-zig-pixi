# The shared test table

One table of compiler-wrapper cases that all three repositories run in
CI (register M-1, M-2). A row says: these words given to this tool, for
this target, become these words for zig.

## What a row tests

The table tests the module's own entry point, a pure function applied
before any project defaults:

```zig
rewrite(allocator, tool, target, env, in) -> out   // or error with a message
```

Every repository's test runner calls this same function with the row's
fields and compares the result with `.out`. Project defaults (`-target`,
`-mcpu=baseline`, project flags) are not part of a row. Until a
repository has adopted the module, it may compare its own wrapper
instead, after removing its defaults; that is a stopgap only.

## Format

One ZON file per rule group (`linker.zon`, `debug.zon`, ...), each a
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
  `.message`, a substring of the error.
- `.why`: one line, with the register row, finding or older test id it
  comes from.

Optional fields:

- `.env`: environment the rule reads, as `.{ .{ "NAME", "value" } }`
  (for example `ZIG_LIBCXX` or `R_ZIG_ENV_LIBS`). Default: none set.
- `.zig`: `.any`, `.upstream` or `.conda_forge`, for a rule that holds
  for one zig only. Default: `.any`.

## Rules for rows

- One rule per row. A case that combines rules (for example
  `-Wl,-L,dir,--exclude-libs,ALL`) is split into one row per rule.
- One spelling per row. Give each spelling its own row: `-Wl` with one
  item, `-Wl` with two items, `-Xlinker` pairs, and the bare forms (such
  as `-z muldefs`, `--disable-auto-import`).
- Id ranges: `M2-001` to `M2-099` hold the linker rules taken over from
  r-zig-pixi's linker_args.zig, in its order.
