//! The driver's -l words (register M-5), after linker_args.zig has
//! turned the linker's own -l items into driver -l words. Two rules, in
//! this order, for `zig cc` and `zig c++`.
//!
//! - One spelling: the two-word `-l <name>` becomes `-l<name>`, on every
//!   target. clang's driver reads both alike (-l takes its value joined
//!   or as the next word, whatever that word starts with), so zig links
//!   the same; the rules after this one, here and in each wrapper, then
//!   see one form. Without it a rule that reads `-l<name>` misses the
//!   other form, and the two zigs disagree: `-l synchronization` linked
//!   with conda-forge's zig 0.17.1 and stopped with upstream's ("unable
//!   to find dynamic system library"; omega, 2026-12-13, x86_64-windows-gnu
//!   -shared), while the rename below covered `-lsynchronization` only
//!   (r-zig-pixi's rzig; libs-zig-pixi renamed both, D255).
//!   Left as they are: a `-l` that is another option's value
//!   (`-Xlinker -l`, `-MF -l`: `takes_value`, as rzig's cmdline.zig),
//!   a `-l` with no next word or an empty one (zig says so), and the
//!   joined form.
//! - Windows targets: MinGW library names upstream zig has no import
//!   library for become the name it has one under (`mingw_names`). zig
//!   makes the import library for -l<name> from <name>.def in its
//!   lib/libc/mingw; upstream zig ships no .def under these names, and
//!   conda-forge's zig also ships prebuilt MinGW import libraries, so it
//!   links either name. The new name imports the same functions from the
//!   same DLL, with both zigs.
//!     synchronization: WaitOnAddress, WakeByAddressSingle and
//!     WakeByAddressAll, which Rust's standard library calls on
//!     windows-gnu (rustc's native-static-libs list -lsynchronization)
//!     and libuv on Windows (libuv.pc). They live in the API set
//!     api-ms-win-core-synch-l1-2-0; conda-forge's synchronization.def is
//!     that API set's .def (LIBRARY api-ms-win-core-synch-l1-2-0.dll, the
//!     same 17 exports). From r-zig-pixi's rzig (windows.zig mingw_names;
//!     kappa, 2026-10-08: the same import table) and libs-zig-pixi's
//!     zig-toolchain (D255, S8-F51: zig-libuv's Windows smoke link with
//!     upstream zig). A -l word that is another option's value is left.
//!   Inside -Wl, and after -Xlinker the name has already become a driver
//!   -l word (linker_args.zig), so those spellings are renamed too. An
//!   @file's contents are not read, here or by any other rule.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const link_rules = @import("link_rules.zig");

/// A command line, without the program's name.
pub const Args = []const []const u8;

/// MinGW library names upstream zig has no import library for, and the
/// name it has one under (see the file's doc).
pub const mingw_names = std.StaticStringMap([]const u8).initComptime(.{
    .{ "synchronization", "api-ms-win-core-synch-l1-2-0" },
});

/// Options that read the next word as their value, so that word is no
/// option of its own: clang's separate forms seen on compile and link
/// lines, and flang's (r-zig-pixi's rzig cmdline.zig `takes_value`,
/// plus -o). mode_words.zig reads it too.
pub const takes_value = std.StaticStringMap(void).initComptime(.{
    .{"-o"},
    .{"-Xlinker"},
    .{"-Xclang"},
    .{"-Xpreprocessor"},
    .{"-Xassembler"},
    .{"-Xanalyzer"},
    .{"-Xopenmp-target"},
    .{"-x"},
    .{"-MF"},
    .{"-MT"},
    .{"-MQ"},
    .{"-MJ"},
    .{"-include"},
    .{"-imacros"},
    .{"-include-pch"},
    .{"-isystem"},
    .{"-idirafter"},
    .{"-iquote"},
    .{"-iprefix"},
    .{"-iwithprefix"},
    .{"-iwithprefixbefore"},
    .{"-isysroot"},
    .{"-iframework"},
    .{"-cxx-isystem"},
    .{"-I"},
    .{"-L"},
    .{"-D"},
    .{"-U"},
    .{"-l"},
    .{"-F"},
    .{"-B"},
    .{"-framework"},
    .{"-weak_framework"},
    .{"-arch"},
    .{"-target"},
    .{"-z"},
    .{"-u"},
    .{"-T"},
    .{"-e"},
    .{"-rpath"},
    .{"-install_name"},
    .{"-current_version"},
    .{"-compatibility_version"},
    .{"-exported_symbols_list"},
    .{"-unexported_symbols_list"},
    .{"-bundle_loader"},
    .{"-mllvm"},
    .{"--param"},
    .{"--sysroot"},
    .{"-dependency-file"},
    .{"-undefined"},
    .{"-force_load"},
    .{"-multiply_defined"},
    .{"-Xflang"},
    .{"-J"},
    .{"-module-dir"},
    .{"-fintrinsic-modules-path"},
});

/// `args` (for `zig cc` or `zig c++`, for `target`, a zig target triple)
/// with the rules above applied. `a` is best an arena: the result and
/// its new words are allocated in it and nothing is freed; words that do
/// not change are `args`' own, and so is the slice when none does.
pub fn rewrite(a: Allocator, target: []const u8, args: Args) Allocator.Error!Args {
    const windows = link_rules.osOf(target) == .windows;
    var out: std.ArrayList([]const u8) = .empty;
    var changed = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (mem.eql(u8, x, "-l")) {
            if (i + 1 < args.len and args[i + 1].len > 0) {
                try out.append(a, try lib(a, windows, args[i + 1]));
                changed = true;
                i += 1;
            } else try out.append(a, x);
            continue;
        }
        if (takes_value.has(x)) {
            try out.append(a, x);
            if (i + 1 < args.len) {
                try out.append(a, args[i + 1]);
                i += 1;
            }
            continue;
        }
        if (windows and x.len > 2 and mem.startsWith(u8, x, "-l")) {
            if (mingw_names.get(x[2..])) |n| {
                try out.append(a, try std.fmt.allocPrint(a, "-l{s}", .{n}));
                changed = true;
                continue;
            }
        }
        try out.append(a, x);
    }
    return if (changed) out.items else args;
}

/// The joined -l word for `name`, under its Windows name on Windows.
fn lib(a: Allocator, windows: bool, name: []const u8) Allocator.Error![]const u8 {
    const n = if (windows) mingw_names.get(name) orelse name else name;
    return std.fmt.allocPrint(a, "-l{s}", .{n});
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

const win = "x86_64-windows-gnu";

test "the two-word -l becomes one word, on every target, in place" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "x86_64-linux-gnu", "aarch64-macos-none", win, "aarch64-windows-gnu" }) |t| {
        try expectArgs(&.{ "a.o", "-lm", "-lz", "b.o" }, try rewrite(a, t, &.{ "a.o", "-l", "m", "-lz", "b.o" }));
        // its value is the next word, whatever it starts with
        try expectArgs(&.{ "-l:libx.a", "-l-weird" }, try rewrite(a, t, &.{ "-l", ":libx.a", "-l", "-weird" }));
    }
}

test "a -l that is another option's value, or has none, stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "x86_64-linux-gnu", win }) |t| {
        const same: Args = &.{ "-Xlinker", "-l", "a.o", "-MF", "-l", "-o", "-l", "-l" };
        const r = try rewrite(a, t, same);
        try expectArgs(same, r);
        try testing.expectEqual(same.ptr, r.ptr);
        try expectArgs(&.{ "-l", "" }, try rewrite(a, t, &.{ "-l", "" }));
    }
}

test "Windows: -lsynchronization becomes the API set's name, in either form" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ win, "aarch64-windows-gnu", "x86_64-windows" }) |t| {
        try expectArgs(
            &.{ "-shared", "-o", "p.dll", "a.o", "-lws2_32", "-lapi-ms-win-core-synch-l1-2-0", "-lntdll" },
            try rewrite(a, t, &.{ "-shared", "-o", "p.dll", "a.o", "-lws2_32", "-lsynchronization", "-lntdll" }),
        );
        try expectArgs(&.{ "a.o", "-lapi-ms-win-core-synch-l1-2-0" }, try rewrite(a, t, &.{ "a.o", "-l", "synchronization" }));
        // only that name; and not as another option's value
        const same: Args = &.{ "-lsynchronizationx", "-lsynch", "-Xlinker", "-lsynchronization", "-MF", "-lsynchronization" };
        try expectArgs(same, try rewrite(a, t, same));
    }
}

test "elsewhere -lsynchronization stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "x86_64-linux-gnu", "aarch64-macos-none" }) |t| {
        const same: Args = &.{ "a.o", "-lsynchronization" };
        try expectArgs(same, try rewrite(a, t, same));
        try expectArgs(&.{ "a.o", "-lsynchronization" }, try rewrite(a, t, &.{ "a.o", "-l", "synchronization" }));
    }
}
