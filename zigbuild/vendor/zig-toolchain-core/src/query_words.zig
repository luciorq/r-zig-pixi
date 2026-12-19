//! The target of a query (register M-21): `zig cc` and `zig c++` asked
//! about the compiler, not to compile, on a linux target with a glibc
//! floor.
//!
//! A repository floors its linux builds at a glibc version with zig's
//! target syntax, `x86_64-linux-gnu.2.17`. zig compiles and links with
//! that target, but a command with no input file that only asks the
//! compiler something goes to clang's driver with the target as given,
//! and clang rejects the version: it prints its answer, then
//! "zig: error: version '.2.17' in target triple
//! 'x86_64-unknown-linux-gnu.2.17' is invalid", and exits 1. A configure
//! script that tests the exit status of `$CC -dumpversion` (or
//! `-print-file-name=`, `-dumpmachine`, ...) takes the compiler as broken.
//! Without the version every such query exits 0 with the same answer.
//! (r-zig-pixi W19-PROBE, omega 2026-12-18: conda-forge and upstream zig
//! 0.17.1 and 0.18.0-dev.1452, x86_64 and aarch64, .2.17 and .2.28, cc
//! and c++; libs-zig-pixi slice10 found it in OpenBLAS's
//! `$(CC) -dumpversion`.)
//!
//! The rule: for a query, the wrapper gives zig the target without the
//! glibc version. `target` returns it; a wrapper calls it on the target
//! it is about to give zig. It is not a step of `rewrite`: the floor is
//! each repository's own (targets.zig), added after the shared rules.
//!
//! A query is a command with one of `query_words` (or a word starting
//! with `-print-` or `--print-`) and no input file. An input file is a
//! word that is not an option and not another option's value
//! (lib_words.zig's `takes_value`), or `-` (standard input). With an
//! input, zig compiles and the floor stays: `-v a.c` is a verbose
//! compile. `--version` is not a query here: zig answers it with the
//! floor and exits 0. `-dumpfullversion` is not one either: clang has no
//! such option, with or without the floor ("no input files").
//!
//! Only the version on the ABI (`gnu.2.17`) of a linux target is taken
//! off; a target without one, or of another OS (`x86_64-macos.13.0`
//! exits 0), is returned as it is. An @file's contents are not read,
//! here or by any other rule.
const std = @import("std");
const mem = std.mem;
const lib_words = @import("lib_words.zig");

/// A command line, without the program's name.
pub const Args = []const []const u8;

/// The words that make a command without input a query, besides every
/// word starting with `-print-` or `--print-`.
pub const query_words = std.StaticStringMap(void).initComptime(.{
    .{"-dumpversion"},
    .{"-dumpmachine"},
    .{"-v"},
    .{"-###"},
});

/// Whether `args` (for `zig cc` or `zig c++`) only ask the compiler
/// something: a query word and no input file.
pub fn isQuery(args: Args) bool {
    var query = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (lib_words.takes_value.has(x)) {
            i += 1;
        } else if (mem.eql(u8, x, "-") or x.len == 0 or x[0] != '-') {
            return false;
        } else if (query_words.has(x) or mem.startsWith(u8, x, "-print-") or mem.startsWith(u8, x, "--print-")) {
            query = true;
        }
    }
    return query;
}

/// The target to give zig for `args`: `target` without its glibc version
/// when `args` are a query and `target` is a linux triple whose ABI has
/// one (`x86_64-linux-gnu.2.17` -> `x86_64-linux-gnu`); `target` itself
/// otherwise. The result is a slice of `target`.
pub fn target(t: []const u8, args: Args) []const u8 {
    if (!isQuery(args)) return t;
    return withoutGlibc(t);
}

/// `t` without the version on a linux triple's ABI, or `t`.
pub fn withoutGlibc(t: []const u8) []const u8 {
    var parts = mem.splitScalar(u8, t, '-');
    _ = parts.next() orelse return t; // the CPU
    const os = parts.next() orelse return t;
    const abi_start = parts.index orelse return t;
    const abi = parts.next() orelse return t;
    if (parts.next() != null) return t;
    if (!(mem.eql(u8, os, "linux") or mem.startsWith(u8, os, "linux."))) return t;
    if (!mem.startsWith(u8, abi, "gnu")) return t;
    const dot = mem.indexOfScalar(u8, abi, '.') orelse return t;
    return t[0 .. abi_start + dot];
}

// ---------------------------------------------------------------------------

const testing = std.testing;

test "a query on a floored linux target loses the glibc version" {
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{"-dumpversion"}));
    try testing.expectEqualStrings("aarch64-linux-gnu", target("aarch64-linux-gnu.2.28", &.{"-dumpmachine"}));
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{"-print-file-name=libc.so"}));
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{"--print-prog-name=ld"}));
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{"-###"}));
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{"-v"}));
    // options and their values around the query: still a query
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{ "-O2", "-I", "inc", "-dumpversion" }));
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu.2.17", &.{ "-target", "x", "-dumpversion" }));
    // the OS keeps its own version, the ABI loses its
    try testing.expectEqualStrings("x86_64-linux.5.10-gnu", target("x86_64-linux.5.10-gnu.2.17", &.{"-dumpversion"}));
    try testing.expectEqualStrings("arm-linux-gnueabihf", target("arm-linux-gnueabihf.2.17", &.{"-dumpversion"}));
}

test "a compile, a non-query or another target keeps the target" {
    const floored = "x86_64-linux-gnu.2.17";
    // an input: zig compiles, with the floor
    try testing.expectEqualStrings(floored, target(floored, &.{ "-v", "a.c" }));
    try testing.expectEqualStrings(floored, target(floored, &.{ "-dumpversion", "-" }));
    try testing.expectEqualStrings(floored, target(floored, &.{ "-c", "a.c", "-o", "a.o" }));
    // no query word
    try testing.expectEqualStrings(floored, target(floored, &.{"--version"}));
    try testing.expectEqualStrings(floored, target(floored, &.{"-dumpfullversion"}));
    try testing.expectEqualStrings(floored, target(floored, &.{}));
    // a query word as another option's value is not a query
    try testing.expectEqualStrings(floored, target(floored, &.{ "-o", "-v" }));
    // nothing to take off
    try testing.expectEqualStrings("x86_64-linux-gnu", target("x86_64-linux-gnu", &.{"-dumpversion"}));
    try testing.expectEqualStrings("x86_64-macos.13.0", target("x86_64-macos.13.0", &.{"-dumpversion"}));
    try testing.expectEqualStrings("x86_64-macos-none", target("x86_64-macos-none", &.{"-dumpversion"}));
    try testing.expectEqualStrings("x86_64-windows-gnu", target("x86_64-windows-gnu", &.{"-dumpversion"}));
    try testing.expectEqualStrings("x86_64-linux-musl", target("x86_64-linux-musl", &.{"-dumpversion"}));
    try testing.expectEqualStrings("native", target("native", &.{"-dumpversion"}));
    try testing.expectEqualStrings("wasm32-emscripten", target("wasm32-emscripten", &.{"-dumpversion"}));
}
