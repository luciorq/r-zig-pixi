//! The driver's mode words (register D-23, ZT-015): `-E` with `-c`, for
//! `zig cc` and `zig c++`, on every target.
//!
//! gcc and clang preprocess when the words hold `-E`, whatever else
//! they hold and in either order; zig takes the later of `-E` and `-c`.
//! So meson's preprocess step (`cc.preprocess`: `-E -P -xc a.c -c -o
//! a.i`) gets an object where it wants the preprocessed text, with no
//! error (omega, 2026-12-13, upstream and conda-forge zig 0.17.1,
//! x86_64-linux-gnu: `-E -P -xc t.c -c -o out.i` writes an ELF object
//! to out.i; `-c -E t.c` preprocesses). The rule: when a word is `-E`,
//! every `-c` word is dropped, so zig does what gcc and clang do.
//!
//! A word that is another option's value is neither tested nor dropped
//! (`-MF -E`, `-o -c`: lib_words.zig's `takes_value`). An @file's
//! contents are not read, here or by any other rule.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const lib_words = @import("lib_words.zig");

/// A command line, without the program's name.
pub const Args = []const []const u8;

/// `args` (for `zig cc` or `zig c++`) with the rule above applied. `a`
/// is best an arena: the result is allocated in it and nothing is freed;
/// the words are `args`' own, and so is the slice when nothing is
/// dropped.
pub fn rewrite(a: Allocator, args: Args) Allocator.Error!Args {
    var preprocess = false;
    var compile = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (lib_words.takes_value.has(x)) {
            i += 1;
        } else if (mem.eql(u8, x, "-E")) {
            preprocess = true;
        } else if (mem.eql(u8, x, "-c")) {
            compile = true;
        }
    }
    if (!(preprocess and compile)) return args;
    var out: std.ArrayList([]const u8) = .empty;
    i = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (lib_words.takes_value.has(x)) {
            try out.append(a, x);
            if (i + 1 < args.len) {
                try out.append(a, args[i + 1]);
                i += 1;
            }
            continue;
        }
        if (mem.eql(u8, x, "-c")) continue;
        try out.append(a, x);
    }
    return out.items;
}

// ---------------------------------------------------------------------------

const testing = std.testing;

fn expectArgs(expected: Args, actual: Args) !void {
    errdefer {
        std.debug.print("expected:", .{});
        for (expected) |x| std.debug.print(" [{s}]", .{x});
        std.debug.print("\nactual:  ", .{});
        for (actual) |x| std.debug.print(" [{s}]", .{x});
        std.debug.print("\n", .{});
    }
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, x| try testing.expectEqualStrings(e, x);
}

test "-E drops -c, in either order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectArgs(&.{ "-E", "-P", "-xc", "a.c", "-o", "a.i" }, try rewrite(a, &.{ "-E", "-P", "-xc", "a.c", "-c", "-o", "a.i" }));
    try expectArgs(&.{ "-E", "a.c" }, try rewrite(a, &.{ "-c", "-E", "a.c" }));
    try expectArgs(&.{ "-E", "a.c" }, try rewrite(a, &.{ "-c", "-E", "-c", "a.c" }));
}

test "no -E, or -E as another option's value: the words stay" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]Args{
        &.{ "-c", "a.c", "-o", "a.o" },
        &.{ "-E", "a.c" },
        &.{ "-c", "a.c", "-MD", "-MF", "-E", "-o", "a.o" },
        &.{ "-E", "a.c", "-o", "-c" },
    }) |same| {
        const r = try rewrite(a, same);
        try expectArgs(same, r);
        try testing.expectEqual(same.ptr, r.ptr);
    }
}
