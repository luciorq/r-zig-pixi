//! Rule group E-1: a `*-emscripten` target (wasm32, wasm64), from
//! r-zig-pixi wave 19 stage 11 (its PLAN.md S11-F1, F2, F15, F20, F22,
//! F26). zig has no Emscripten libc and no JavaScript runtime, so:
//!
//! - A compile (and a question to the driver: `--version`, `-v`, `-###`,
//!   `-print-*`, ...) stays zig's, with emcc's own code generation in
//!   front of the caller's words (`compileWords`): the target, emcc's CPU
//!   features, its sysroot, wasm exceptions and setjmp/longjmp, and its
//!   sysroot's headers in emcc's order (fakesdl and compat first, C++'s
//!   libc++ headers instead of zig's). The objects are emcc's in every
//!   respect but the compiler: their target_features are byte for byte
//!   those of emscripten-forge's libraries (S11-F26).
//! - A link is emcc's (em++'s for C++): `Result.run`. Emscripten's libc,
//!   its JavaScript glue and dlopen are its. The words get emcc's error
//!   and exception flags (S11-F15), `-m64` on wasm64 (Emscripten 6.0.8
//!   deprecates `-sMEMORY64`), and `-shared` or `-dynamiclib` becomes a
//!   side module, `-sSIDE_MODULE=1`. emcc runs the python3 and finds the
//!   clang that PATH gives it, so the command's PATH has Emscripten's
//!   bin first (S11-F17); nothing else is needed.
//!
//! `Facts.emscripten` is the root of emscripten-forge's emscripten
//! package: the environment with bin/emcc and opt/emsdk (the caller finds
//! it; `rewrite` reads no file). Without it, `rewrite` refuses.
//! Emscripten builds run on linux and macOS hosts (emscripten-forge
//! publishes emscripten for linux-64, osx-64 and osx-arm64), so PATH's
//! separator is `:`.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

/// Emscripten below its package's root (emscripten-forge's layout)
pub const emsdk = "/opt/emsdk/upstream/emscripten";

/// emcc's CPU: generic wasm with the features Emscripten 6.0.8 turns on;
/// extended_const off, as emcc has it
pub const cpu = "-mcpu=generic+bulk_memory+exception_handling+multivalue+mutable_globals+reference_types+simd128+sign_ext+nontrapping_fptoint-extended_const";

/// emcc's code generation for wasm exceptions and setjmp/longjmp
/// (-fwasm-exceptions -sSUPPORT_LONGJMP=wasm), as it passes them to clang
pub const codegen = [_][]const u8{
    "-fno-stack-protector",
    "-fwasm-exceptions",
    "-mllvm",
    "-wasm-enable-sjlj",
    "-mllvm",
    "-wasm-use-legacy-eh",
    "-mllvm",
    "-combiner-global-alias-analysis=false",
    "-mllvm",
    "-disable-lsr",
};

/// emcc's link words for the same
pub const link_eh = [_][]const u8{ "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm" };

/// Whether `target` (a zig triple) is an Emscripten target
pub fn is(target: []const u8) bool {
    var it = mem.splitScalar(u8, target, '-');
    _ = it.next();
    const os = it.next() orelse return false;
    return mem.eql(u8, os, "emscripten") or mem.startsWith(u8, os, "emscripten.");
}

fn wasm64(target: []const u8) bool {
    return mem.startsWith(u8, target, "wasm64-");
}

/// Whether the words are a link (emcc's), not a compile or a question to
/// the driver (zig's)
pub fn isLink(words: []const []const u8) bool {
    for (words) |x| {
        for ([_][]const u8{ "-c", "-S", "-E", "-M", "-MM", "--version", "-v", "-###", "--help", "-dumpversion", "-dumpmachine", "-fsyntax-only" }) |p| if (mem.eql(u8, x, p)) return false;
        if (mem.startsWith(u8, x, "-print-")) return false;
    }
    return true;
}

/// The words before the caller's on a compile: the target, emcc's CPU,
/// its sysroot and code generation, the sysroot's headers in emcc's order
pub fn compileWords(a: Allocator, target: []const u8, root: []const u8, cxx: bool) Allocator.Error![]const []const u8 {
    const sr = try std.fmt.allocPrint(a, "{s}" ++ emsdk ++ "/cache/sysroot", .{root});
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(a, &.{ "-target", target, cpu, try std.fmt.allocPrint(a, "--sysroot={s}", .{sr}) });
    try out.appendSlice(a, &codegen);
    if (cxx) try out.append(a, "-nostdinc++");
    try out.appendSlice(a, &.{ try std.fmt.allocPrint(a, "-I{s}/include/fakesdl", .{sr}), try std.fmt.allocPrint(a, "-I{s}/include/compat", .{sr}) });
    if (cxx) try out.append(a, try std.fmt.allocPrint(a, "-I{s}/include/c++/v1", .{sr}));
    try out.appendSlice(a, &.{ "-isystem", try std.fmt.allocPrint(a, "{s}/include", .{sr}) });
    return out.items;
}

/// emcc's (em++'s) path below the root
pub fn program(a: Allocator, root: []const u8, cxx: bool) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(a, "{s}/bin/{s}", .{ root, if (cxx) "em++" else "emcc" });
}

/// A link's words for emcc: its error and exception flags, -m64 on
/// wasm64, then the caller's with -shared or -dynamiclib as a side module
pub fn linkWords(a: Allocator, target: []const u8, words: []const []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(a, &link_eh);
    if (wasm64(target)) try out.append(a, "-m64");
    for (words) |x| {
        try out.append(a, if (mem.eql(u8, x, "-shared") or mem.eql(u8, x, "-dynamiclib")) "-sSIDE_MODULE=1" else x);
    }
    return out.items;
}

/// PATH for emcc: the root's bin first, then the caller's PATH (`path`,
/// null when it is unset)
pub fn pathValue(a: Allocator, root: []const u8, path: ?[]const u8) Allocator.Error![]const u8 {
    const p = path orelse "";
    if (p.len == 0) return std.fmt.allocPrint(a, "{s}/bin", .{root});
    return std.fmt.allocPrint(a, "{s}/bin:{s}", .{ root, p });
}

const testing = std.testing;

test is {
    try testing.expect(is("wasm32-emscripten"));
    try testing.expect(is("wasm64-emscripten"));
    try testing.expect(is("wasm32-emscripten-musl"));
    try testing.expect(!is("x86_64-linux-gnu"));
    try testing.expect(!is("wasm32-wasi"));
    try testing.expect(!is("emscripten"));
}

test isLink {
    try testing.expect(isLink(&.{ "-shared", "-o", "p.so", "a.o" }));
    try testing.expect(isLink(&.{ "a.c", "-o", "a" }));
    for ([_][]const u8{ "-c", "-E", "-S", "-M", "-MM", "--version", "-v", "-###", "-fsyntax-only", "-print-resource-dir" }) |w|
        try testing.expect(!isLink(&.{ w, "a.c" }));
}

test linkWords {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const w32 = try linkWords(a, "wasm32-emscripten", &.{ "-shared", "-o", "p.so", "a.o" });
    const want32: []const []const u8 = &.{ "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm", "-sSIDE_MODULE=1", "-o", "p.so", "a.o" };
    try testing.expectEqual(want32.len, w32.len);
    for (want32, w32) |x, y| try testing.expectEqualStrings(x, y);
    const w64 = try linkWords(a, "wasm64-emscripten", &.{ "a.o", "-o", "a.js" });
    try testing.expectEqualStrings("-m64", w64[2]);
    try testing.expectEqualStrings("/em/bin:/usr/bin", try pathValue(a, "/em", "/usr/bin"));
    try testing.expectEqualStrings("/em/bin", try pathValue(a, "/em", null));
}
