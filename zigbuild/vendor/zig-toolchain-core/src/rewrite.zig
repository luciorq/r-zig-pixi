//! The module's entry point, the function every row of the shared test
//! table tests (tests/table/README.md): the shared rules, applied to the
//! words a build gives a compiler driver or linker, before any project
//! defaults (`-target`, `-mcpu=baseline`, project flags).
//!
//! Each rule group is its own file under src/ and one step here, in a
//! fixed order. The groups so far:
//!
//! 1. mode_words.zig (register D-23, ZT-015): `-E` with `-c`, every
//!    `-c` dropped, as gcc and clang let -E win; for `cc` and `cxx`, on
//!    every target.
//! 2. linker_args.zig (register M-2): linker options zig cc cannot
//!    take, out of -Wl, and -Xlinker; for `cc` and `cxx`, on every
//!    target.
//! 3. lib_words.zig (M-5): the two-word `-l <name>` as `-l<name>`, on
//!    every target, then on Windows targets the MinGW library names
//!    upstream zig has no import library for (-lsynchronization) under
//!    the name it has one under. For `cc` and `cxx`. After linker_args,
//!    whose -Wl, and -Xlinker -l items it sees as driver -l words.
//! 4. link_rules.zig (M-6, D-10): on linux and macOS links,
//!    -Wl,--strip-debug when nothing asks for debug info (it reads
//!    `facts.debug_inputs`); on Windows image links, /OPT:NOICF in
//!    _LINK_ (the one variable a rule sets so far; it reads the caller's
//!    _LINK_ from `env`) and -Wl,-Brepro. For `cc` and `cxx`. After
//!    linker_args, so it sees the words as zig will; the words it adds
//!    go at the end.
//!
//! query_words.zig (M-21), the target of a query on a glibc-floored
//! linux target, is not a step: it changes the target, which the caller
//! adds after these rules; the wrapper calls `query_words.target`.
//! rust_words.zig (M-22), rustc's, cargo's and cc-rs's words, is not a
//! step either: the wrapper calls it before `rewrite` (its file says
//! why).
//!
//! On an Emscripten target (emscripten.zig, rule group E-1) a compile
//! takes the four groups above, then emcc's code generation in front of
//! the words; a link takes mode_words and lib_words, then is emcc's, not
//! zig's: `Result.run`. linker_args is zig's and does not apply to emcc.
const std = @import("std");
const Allocator = std.mem.Allocator;
const mode_words = @import("mode_words.zig");
const linker_args = @import("linker_args.zig");
const lib_words = @import("lib_words.zig");
const link_rules = @import("link_rules.zig");
const emscripten = @import("emscripten.zig");

/// The program the words were given to.
pub const Tool = enum {
    /// `zig cc`
    cc,
    /// `zig c++`
    cxx,
    /// the linker itself (`zig ld.lld`, `zig ld64.lld`, `zig lld-link`)
    ld,
};

/// The environment the rules read, as name and value pairs; a name that
/// is not in it is unset.
pub const Env = []const [2][]const u8;

/// `name`'s value in `env`, or null when it is unset. The last pair for
/// a name wins.
pub fn getEnv(env: Env, name: []const u8) ?[]const u8 {
    var i = env.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, env[i][0], name)) return env[i][1];
    }
    return null;
}

/// What the caller knows about the command that its words do not say:
/// facts that take reading files, which `rewrite` does not do. A field
/// the caller leaves at its default is unknown, and no rule guesses it.
pub const Facts = struct {
    /// Whether an input object of the link has debug info. null: the
    /// caller did not look. `debug_info.anyInput` computes it.
    debug_inputs: ?bool = null,
    /// An Emscripten target's Emscripten: the root of emscripten-forge's
    /// emscripten package, the directory with bin/emcc and opt/emsdk
    /// (emscripten.zig). null: unknown; `rewrite` then refuses an
    /// Emscripten target's words.
    emscripten: ?[]const u8 = null,
};

/// The command for zig: its words, and the environment variables to set
/// for it, as name and value pairs. A name in `env` gets its new value;
/// every other variable stays as the caller has it.
pub const Out = struct {
    words: []const []const u8,
    env: Env = &.{},
};

/// A command that is not zig's: `program` (an absolute path) with
/// `words`, and the environment variables to set for it, as `Out`'s
/// (an Emscripten link: emcc or em++).
pub const Run = struct {
    program: []const u8,
    words: []const []const u8,
    env: Env = &.{},
};

/// What `rewrite` gives back: the command for zig, another program's
/// command, or the reason it refuses the words. A caller switches on all
/// three: `run`'s words are never zig's.
pub const Result = union(enum) {
    out: Out,
    run: Run,
    /// the error message, for the build's log
    fail: []const u8,
};

/// The words `in`, given to `tool` for `target` (a zig target triple),
/// with every shared rule applied. `env` is the caller's environment, as
/// zig would see it; `facts` what the caller knows besides. `allocator`
/// is best an arena: the result is allocated in it and nothing is freed;
/// words that do not change are `in`'s own.
pub fn rewrite(
    allocator: Allocator,
    tool: Tool,
    target: []const u8,
    env: Env,
    facts: Facts,
    in: []const []const u8,
) Allocator.Error!Result {
    switch (tool) {
        .cc, .cxx => {
            if (emscripten.is(target)) return emscriptenRewrite(allocator, tool, target, env, facts, in);
            const mode = try mode_words.rewrite(allocator, in);
            const words = try linker_args.rewrite(allocator, mode);
            const libs = try lib_words.rewrite(allocator, target, words);
            return .{ .out = try link_rules.rewrite(allocator, target, env, facts, libs) };
        },
        // linker words come without -Wl, and -Xlinker: no rule yet
        .ld => return .{ .out = .{ .words = in } },
    }
}

/// `rewrite` for an Emscripten target (emscripten.zig)
fn emscriptenRewrite(a: Allocator, tool: Tool, target: []const u8, env: Env, facts: Facts, in: []const []const u8) Allocator.Error!Result {
    const root = facts.emscripten orelse return .{ .fail = try std.fmt.allocPrint(a, "no Emscripten for {s}: the caller gives Facts.emscripten, the root of emscripten-forge's emscripten package (bin/emcc, opt/emsdk)", .{target}) };
    const cxx = tool == .cxx;
    const mode = try mode_words.rewrite(a, in);
    if (emscripten.isLink(mode)) {
        const libs = try lib_words.rewrite(a, target, mode);
        const pairs = try a.alloc([2][]const u8, 1);
        pairs[0] = .{ "PATH", try emscripten.pathValue(a, root, getEnv(env, "PATH")) };
        return .{ .run = .{ .program = try emscripten.program(a, root, cxx), .words = try emscripten.linkWords(a, target, libs), .env = pairs } };
    }
    const words = try linker_args.rewrite(a, mode);
    const libs = try lib_words.rewrite(a, target, words);
    const out = try link_rules.rewrite(a, target, env, facts, libs);
    return .{ .out = .{ .words = try std.mem.concat(a, []const u8, &.{ try emscripten.compileWords(a, target, root, cxx), out.words }), .env = out.env } };
}

test "an Emscripten target: a compile is zig's with emcc's words first, a link emcc's, no root a refusal" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const facts: Facts = .{ .emscripten = "/em" };
    const c = try rewrite(a, .cc, "wasm32-emscripten", &.{}, facts, &.{ "-c", "a.c", "-o", "a.o" });
    const pre = try emscripten.compileWords(a, "wasm32-emscripten", "/em", false);
    try std.testing.expectEqual(pre.len + 4, c.out.words.len);
    try std.testing.expectEqualStrings("-target", c.out.words[0]);
    try std.testing.expectEqualStrings("wasm32-emscripten", c.out.words[1]);
    try std.testing.expectEqualStrings("a.c", c.out.words[pre.len + 1]);
    const l = try rewrite(a, .cxx, "wasm32-emscripten", &.{.{ "PATH", "/usr/bin" }}, facts, &.{ "-shared", "-o", "p.so", "a.o", "-l", "z" });
    try std.testing.expectEqualStrings("/em/bin/em++", l.run.program);
    const want: []const []const u8 = &.{ "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm", "-sSIDE_MODULE=1", "-o", "p.so", "a.o", "-lz" };
    try std.testing.expectEqual(want.len, l.run.words.len);
    for (want, l.run.words) |w, x| try std.testing.expectEqualStrings(w, x);
    try std.testing.expectEqualStrings("/em/bin:/usr/bin", l.run.env[0][1]);
    // a probe is zig's
    try std.testing.expect(try rewrite(a, .cc, "wasm32-emscripten", &.{}, facts, &.{"--version"}) == .out);
    const f = try rewrite(a, .cc, "wasm32-emscripten", &.{}, .{}, &.{ "-c", "a.c" });
    try std.testing.expect(std.mem.indexOf(u8, f.fail, "no Emscripten") != null);
    // other targets: the root changes nothing
    const n = try rewrite(a, .cc, "x86_64-linux-gnu", &.{}, facts, &.{ "-c", "a.c" });
    try std.testing.expectEqual(@as(usize, 2), n.out.words.len);
}

test "linker words are rewritten for cc and c++, not for the linker" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in: []const []const u8 = &.{ "-Wl,-lm", "a.o" };
    for ([_]Tool{ .cc, .cxx }) |t| {
        const r = try rewrite(a, t, "x86_64-linux-gnu", &.{}, .{}, in);
        try std.testing.expectEqual(@as(usize, 2), r.out.words.len);
        try std.testing.expectEqualStrings("-lm", r.out.words[0]);
        try std.testing.expectEqual(@as(usize, 0), r.out.env.len);
    }
    const r = try rewrite(a, .ld, "x86_64-linux-gnu", &.{}, .{}, in);
    try std.testing.expectEqual(in.ptr, r.out.words.ptr);
}

test "link rules: after linker_args, for cc and c++, not for the linker" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in: []const []const u8 = &.{ "-shared", "-o", "p.dll", "a.o", "-Wl,-lm" };
    for ([_]Tool{ .cc, .cxx }) |t| {
        const r = try rewrite(a, t, "x86_64-windows-gnu", &.{.{ "_LINK_", "/VERBOSE" }}, .{}, in);
        const want: []const []const u8 = &.{ "-shared", "-o", "p.dll", "a.o", "-lm", "-Wl,-Brepro" };
        try std.testing.expectEqual(want.len, r.out.words.len);
        for (want, r.out.words) |w, x| try std.testing.expectEqualStrings(w, x);
        try std.testing.expectEqual(@as(usize, 1), r.out.env.len);
        try std.testing.expectEqualStrings("/OPT:NOICF /VERBOSE", r.out.env[0][1]);
    }
    const r = try rewrite(a, .ld, "x86_64-windows-gnu", &.{}, .{ .debug_inputs = false }, in);
    try std.testing.expectEqual(in.ptr, r.out.words.ptr);
    try std.testing.expectEqual(@as(usize, 0), r.out.env.len);
}

test "lib words: after linker_args, for cc and c++, not for the linker" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in: []const []const u8 = &.{ "a.o", "-Wl,-lsynchronization", "-l", "synchronization" };
    for ([_]Tool{ .cc, .cxx }) |t| {
        const r = try rewrite(a, t, "aarch64-windows-gnu", &.{}, .{}, in);
        const want: []const []const u8 = &.{ "a.o", "-lapi-ms-win-core-synch-l1-2-0", "-lapi-ms-win-core-synch-l1-2-0" };
        try std.testing.expectEqual(want.len, r.out.words.len);
        for (want, r.out.words) |w, x| try std.testing.expectEqualStrings(w, x);
    }
    const r = try rewrite(a, .ld, "aarch64-windows-gnu", &.{}, .{}, in);
    try std.testing.expectEqual(in.ptr, r.out.words.ptr);
}

test "mode words: first, for cc and c++, not for the linker; -E keeps the link rules off" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in: []const []const u8 = &.{ "-E", "-P", "-xc", "a.c", "-c", "-o", "a.i" };
    for ([_][]const u8{ "x86_64-linux-gnu", "x86_64-windows-gnu" }) |target| {
        for ([_]Tool{ .cc, .cxx }) |t| {
            const r = try rewrite(a, t, target, &.{}, .{}, in);
            const want: []const []const u8 = &.{ "-E", "-P", "-xc", "a.c", "-o", "a.i" };
            try std.testing.expectEqual(want.len, r.out.words.len);
            for (want, r.out.words) |w, x| try std.testing.expectEqualStrings(w, x);
            try std.testing.expectEqual(@as(usize, 0), r.out.env.len);
        }
    }
    const r = try rewrite(a, .ld, "x86_64-linux-gnu", &.{}, .{}, in);
    try std.testing.expectEqual(in.ptr, r.out.words.ptr);
}

test getEnv {
    const env: Env = &.{ .{ "A", "1" }, .{ "B", "2" }, .{ "A", "3" } };
    try std.testing.expectEqualStrings("3", getEnv(env, "A").?);
    try std.testing.expectEqualStrings("2", getEnv(env, "B").?);
    try std.testing.expectEqual(null, getEnv(env, "C"));
}
