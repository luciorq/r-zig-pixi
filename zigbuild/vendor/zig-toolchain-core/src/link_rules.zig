//! Rules for links made by `zig cc` and `zig c++` (register M-6, D-10),
//! from r-zig-pixi's rzig. The target's OS (from the triple) picks them;
//! the words are the caller's, after the earlier steps of `rewrite`.
//!
//! Linux and macOS: strip debug info nobody asked for (M-6).
//!   A link gets `-Wl,--strip-debug` when nothing asks for debug info:
//!   - it is a link: no -c, -S, -E, -M or -MM word;
//!   - no word is a -g option (-g, -g0 to -g3, -ggdb, -gdwarf-5,
//!     -gline-tables-only, ...; -g0 counts, as the caller's choice);
//!   - the caller says that no input object has debug info
//!     (`Facts.debug_inputs` false; debug_info.zig computes it). When
//!     the caller did not look (null), the rule does nothing.
//!   zig builds its own libc++, libc++abi and libunwind with DWARF,
//!   whatever the caller asks: 4 to 6 MB in every linux C++ library
//!   (fstcore, Rcpp, mlpack, duckdb, arrow), which a -g0 on the compile
//!   lines cannot reach (stress round 2, Z10's residual). On macOS zig
//!   builds compiler_rt, libc++ and libc++abi with debug info, and its
//!   Mach-O linker writes a debug map for them into every library that
//!   pulls a member in (every C++ library; a C one through compiler_rt:
//!   a _Float16 conversion, __builtin_available): STABS entries that
//!   name zig's lib directory and the archives in zig's cache, build
//!   paths in an installed library.
//!   What zig makes of the flag, with both zigs: zig cc reads
//!   -Wl,--strip-debug (and -Wl,-S) as its own strip option, the same as
//!   -s, on both OSes. On linux it links what it builds (compiler_rt)
//!   without debug info (a second build in zig's cache) and strips
//!   fully: .symtab goes with the .debug_* sections. .dynsym stays, so
//!   loading, dlsym, R's registered routines and exceptions work as
//!   before. That is what `R CMD INSTALL --strip` does on linux. It is
//!   not binutils' --strip-debug, which keeps .symtab. On macOS (zig
//!   0.17.0 and 0.17.1, aarch64 and x86_64 dylibs, -dynamiclib -undefined
//!   dynamic_lookup) it is ld64's -S: the debug map goes, with the
//!   compiler_rt built without debug info (and its local ___anon_*
//!   symbols); the library's local symbols, the exports trie, the binds,
//!   the load commands and the dylibs stay, and arm64's ad hoc signature
//!   is written over the stripped file (its page hashes check).
//!   The flag is added whatever else the words say: a -s or a
//!   -Wl,--strip-debug of the caller's gets a second one, which changes
//!   nothing; on --version it changes nothing either. A partial link
//!   (-r) gets it too, as in rzig.
//!   Not on a query (query_words.zig, M-21: -dumpversion, -dumpmachine,
//!   -v, -###, -print-* with no input file). A caller that reads the
//!   inputs for debug info finds none there, so `debug_inputs` is false,
//!   but clang counts a -Wl, word as an input: with it, `zig cc -v` runs
//!   a link (crt1.o, "undefined reference to main", exit 1) and `-###`
//!   prints a link command, on linux and macOS, both zigs 0.17.1
//!   (libs-zig-pixi slice10 S10-F18, 2026-12-19).
//!
//! Windows: an image link (a `-o` word, no -c, -S, -E, -M or -MM word
//! and no -r word; a partial link makes no image) gets two rules.
//!
//! - lld's identical code folding (ICF) off (M-6, finding 35):
//!   `/OPT:NOICF` in _LINK_, which lld-link reads as words of its command
//!   line (as MSVC's link.exe does), before zig's own. zig cc turns ICF
//!   on for every Windows link with -s (R's DLLFLAGS): it gives lld no
//!   -DEBUG then, and lld's default without -DEBUG is /OPT:REF,ICF. ICF
//!   reads each object's .llvm_addrsig, and the r-windows clang-aarch64
//!   and clang-x86_64 freetype bundles' have a symbol index past the
//!   symbol table, so textshaping's and ragg's links stopped: "invalid
//!   symbol index in addrsig section" (finding 35; reproduced with a
//!   cross link from linux, both arches). zig cc takes no /OPT: from -Wl,
//!   or -Xlinker ("unsupported linker arg"), so the environment is the
//!   way in. Little is lost: in a png+zlib C DLL and in a small C++ DLL
//!   of templates (std::vector, std::map, std::sort), both arches, both
//!   zigs 0.17.1, ICF folded no function (lld's /VERBOSE), and the DLLs
//!   were the same size with and without it; on aarch64 it merged one
//!   string constant. Not checked on a large C++ library. Off, it also
//!   cannot fold two functions whose addresses a program compares. -s
//!   keeps lld's /OPT:REF, which -g would drop with ICF.
//!   The caller's own _LINK_ (from `env`) comes after, so its own
//!   /OPT:ICF still wins: the new value is "/OPT:NOICF <caller's>". When
//!   the caller's _LINK_ already has a /OPT:NOICF word (any case; a
//!   nested wrapper), nothing is set. An empty _LINK_ counts as unset.
//!   lld-link reads LINK too: it puts _LINK_'s words first, then LINK's,
//!   then zig's arguments, and the last /OPT: wins. So a LINK=/OPT:ICF
//!   of the caller's also turns ICF back on; the rule leaves LINK alone
//!   (checked with zig 0.17.1 and _LINK_="/OPT:NOICF /VERBOSE"
//!   LINK=/OPT:ICF: lld's "Command line: lld-link /OPT:NOICF /VERBOSE
//!   /OPT:ICF -lldmingw ...", and the addrsig error again).
//!
//! - A reproducible PE timestamp (D-10, ZT-112): `-Wl,-Brepro` at the
//!   end, so lld writes a hash of the image in the COFF header's
//!   TimeDateStamp, as zig already asks for in an optimized link. R's
//!   package links carry -s (DLLFLAGS) and no -O, and there zig 0.17
//!   writes SOURCE_DATE_EPOCH, or the time of the link when it is unset:
//!   two builds of one package gave DLLs that differed in those 4 bytes
//!   (ZT-112). With -Brepro the stamp is a hash whatever
//!   SOURCE_DATE_EPOCH says, and needs no release epoch (D-10). Checked
//!   with both zigs 0.17.1, x86_64 and aarch64 windows-gnu: two -s DLLs
//!   of one source, linked in two directories, are equal with
//!   -Wl,-Brepro and differ without it; with SOURCE_DATE_EPOCH set as
//!   well, the stamp is the same hash as without it. zig cc takes it
//!   through -Wl, (-Wl,-Brepro or -Wl,/Brepro); -Wl,--Brepro and GNU
//!   ld's -Wl,--no-insert-timestamp are "unsupported linker arg". A
//!   link with a word that names brepro itself (any case: -Wl,/BREPRO,
//!   -Xlinker /Brepro) gets nothing more. An unstripped image is not
//!   made reproducible by it: its CodeView record names a .pdb in zig's
//!   cache, which no timestamp choice changes.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Allocator = mem.Allocator;
const entry = @import("rewrite.zig");
const query_words = @import("query_words.zig");
const Env = entry.Env;
const Facts = entry.Facts;
const Out = entry.Out;

/// The word the strip rule adds.
pub const strip_flag = "-Wl,--strip-debug";
/// The word the timestamp rule adds.
pub const repro_flag = "-Wl,-Brepro";
/// The variable the ICF rule sets, and the word it puts first in it.
pub const link_env = "_LINK_";
pub const no_icf = "/OPT:NOICF";

/// `words` (for `zig cc` or `zig c++`) with the rules for `target`'s OS
/// applied, and the variables to set for zig. `env` is the caller's
/// environment, `facts` what it knows besides.
pub fn rewrite(a: Allocator, target: []const u8, env: Env, facts: Facts, words: []const []const u8) Allocator.Error!Out {
    switch (osOf(target)) {
        .linux, .macos => if (stripWanted(facts, words)) {
            return .{ .words = try mem.concat(a, []const u8, &.{ words, &.{strip_flag} }) };
        },
        .windows => if (imageLink(words)) {
            const set: Env = if (try noIcf(a, env)) |v| try a.dupe([2][]const u8, &.{.{ link_env, v }}) else &.{};
            return .{ .words = try brepro(a, words), .env = set };
        },
        else => {},
    }
    return .{ .words = words };
}

/// The OS of a zig target triple: its second part, before any version
/// (`x86_64-macos.13.0-none`: macos). `native`, or a triple with no OS
/// part, is the host's OS, as zig reads it.
pub fn osOf(target: []const u8) std.Target.Os.Tag {
    var parts = mem.splitScalar(u8, target, '-');
    _ = parts.next();
    const os = parts.next() orelse return builtin.os.tag;
    const name = os[0 .. mem.findScalar(u8, os, '.') orelse os.len];
    if (mem.eql(u8, name, "native")) return builtin.os.tag;
    return std.meta.stringToEnum(std.Target.Os.Tag, name) orelse .other;
}

/// Whether a linux or macOS command gets -Wl,--strip-debug: a link, with
/// no -g option, whose inputs the caller says have no debug info, and
/// not a query (query_words.isQuery).
pub fn stripWanted(facts: Facts, words: []const []const u8) bool {
    return facts.debug_inputs == false and !compileOnly(words) and !debugOption(words) and !query_words.isQuery(words);
}

/// Whether a Windows command links an image: a `-o` word, no
/// compile-only word and no `-r` word. A word counts also as one of the
/// space-separated words inside an argument (`anyWord`), as in rzig.
pub fn imageLink(words: []const []const u8) bool {
    return !compileOnly(words) and anyWord(words, "-o") and !anyWord(words, "-r");
}

/// The new value of _LINK_ for zig, or null when it stays as it is: the
/// caller's value with /OPT:NOICF first, or /OPT:NOICF alone.
pub fn noIcf(a: Allocator, env: Env) Allocator.Error!?[]const u8 {
    const old = entry.getEnv(env, link_env) orelse "";
    var it = mem.tokenizeAny(u8, old, " \t");
    while (it.next()) |w| if (std.ascii.eqlIgnoreCase(w, no_icf)) return null;
    if (old.len == 0) return no_icf;
    return try mem.concat(a, u8, &.{ no_icf, " ", old });
}

/// `words` with -Wl,-Brepro at the end, or as they are when a word
/// names brepro (any case).
pub fn brepro(a: Allocator, words: []const []const u8) Allocator.Error![]const []const u8 {
    for (words) |x| if (std.ascii.findIgnoreCase(x, "brepro") != null) return words;
    return mem.concat(a, []const u8, &.{ words, &.{repro_flag} });
}

/// `-c`, `-S`, `-E`, `-M` or `-MM`: no link happens.
fn compileOnly(words: []const []const u8) bool {
    for (words) |x| {
        for ([_][]const u8{ "-c", "-S", "-E", "-M", "-MM" }) |f| if (mem.eql(u8, x, f)) return true;
    }
    return false;
}

/// Any -g option (-g, -g0 to -g3, -ggdb, -gdwarf-5, -gline-tables-only,
/// ...): the caller's choice of debug info.
fn debugOption(words: []const []const u8) bool {
    for (words) |x| if (mem.startsWith(u8, x, "-g")) return true;
    return false;
}

/// Whether a word of `words`, or a space-separated word inside one, is
/// `word` (rzig's test, from its bash shims' `[[ " $* " == *" -o "* ]]`).
fn anyWord(words: []const []const u8, word: []const u8) bool {
    for (words) |x| {
        var it = mem.splitScalar(u8, x, ' ');
        while (it.next()) |w| if (mem.eql(u8, w, word)) return true;
    }
    return false;
}

// ---------------------------------------------------------------------------

const testing = std.testing;

fn expectWords(expected: []const []const u8, actual: []const []const u8) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, x| try testing.expectEqualStrings(e, x);
}

test osOf {
    try testing.expectEqual(.linux, osOf("x86_64-linux-gnu"));
    try testing.expectEqual(.macos, osOf("aarch64-macos.13.0-none"));
    try testing.expectEqual(.windows, osOf("aarch64-windows-gnu"));
    try testing.expectEqual(.freebsd, osOf("x86_64-freebsd"));
    try testing.expectEqual(.other, osOf("x86_64-nonesuch-gnu"));
    try testing.expectEqual(builtin.os.tag, osOf("native"));
    try testing.expectEqual(builtin.os.tag, osOf("x86_64-native-gnu"));
}

test stripWanted {
    const link: []const []const u8 = &.{ "-shared", "-o", "p.so", "a.o" };
    try testing.expect(stripWanted(.{ .debug_inputs = false }, link));
    // inputs with debug info, or not looked at
    try testing.expect(!stripWanted(.{ .debug_inputs = true }, link));
    try testing.expect(!stripWanted(.{}, link));
    // a -g option, -g0 included; compiles
    for ([_][]const u8{ "-g", "-g0", "-gline-tables-only", "-gdwarf-5" }) |opt| {
        try testing.expect(!stripWanted(.{ .debug_inputs = false }, &.{ "-shared", opt, "-o", "p.so", "a.o" }));
    }
    for ([_][]const u8{ "-c", "-S", "-E", "-M", "-MM" }) |f| {
        try testing.expect(!stripWanted(.{ .debug_inputs = false }, &.{ f, "a.c" }));
    }
    // queries (M-21): no input, so nothing to strip; a query word with an
    // input is a link again
    for ([_][]const []const u8{ &.{"-v"}, &.{"-###"}, &.{"-dumpversion"}, &.{"-print-search-dirs"}, &.{ "-O2", "-print-file-name=libc.so" } }) |q| {
        try testing.expect(!stripWanted(.{ .debug_inputs = false }, q));
    }
    try testing.expect(stripWanted(.{ .debug_inputs = false }, &.{ "-v", "-o", "a", "a.o" }));
}

test imageLink {
    try testing.expect(imageLink(&.{ "-shared", "-o", "p.dll", "a.o" }));
    try testing.expect(imageLink(&.{ "-o", "prog.exe", "a.o" }));
    for ([_][]const []const u8{
        &.{"--version"},
        &.{ "-E", "-xc", "-DRC_INVOKED", "r.rc" },
        &.{ "-c", "a.c", "-o", "a.o" },
        &.{ "-shared", "a.o" },
        &.{ "-r", "a.o", "-o", "part.o" },
    }) |words| try testing.expect(!imageLink(words));
}

test noIcf {
    const a = testing.allocator;
    try testing.expectEqualStrings(no_icf, (try noIcf(a, &.{})).?);
    try testing.expectEqualStrings(no_icf, (try noIcf(a, &.{.{ "_LINK_", "" }})).?);
    // already there (a nested wrapper): left as it is
    try testing.expectEqual(null, try noIcf(a, &.{.{ "_LINK_", "/verbose /opt:noicf" }}));
    // the caller's own, after ours
    const v = (try noIcf(a, &.{.{ "_LINK_", "/OPT:ICF" }})).?;
    defer a.free(v);
    try testing.expectEqualStrings("/OPT:NOICF /OPT:ICF", v);
}

test brepro {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectWords(&.{ "-shared", "-s", "-o", "p.dll", "a.o", "-Wl,-Brepro" }, try brepro(a, &.{ "-shared", "-s", "-o", "p.dll", "a.o" }));
    for ([_][]const []const u8{
        &.{ "-shared", "-o", "p.dll", "a.o", "-Wl,-Brepro" },
        &.{ "-shared", "-o", "p.dll", "a.o", "-Wl,/BREPRO" },
        &.{ "-shared", "-o", "p.dll", "a.o", "-Xlinker", "/Brepro" },
    }) |in| try testing.expectEqual(in.ptr, (try brepro(a, in)).ptr);
}

test rewrite {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const link: []const []const u8 = &.{ "-shared", "-s", "-o", "p", "a.o" };
    for ([_][]const u8{ "x86_64-linux-gnu", "aarch64-macos-none" }) |t| {
        const r = try rewrite(a, t, &.{}, .{ .debug_inputs = false }, link);
        try expectWords(&.{ "-shared", "-s", "-o", "p", "a.o", strip_flag }, r.words);
        try testing.expectEqual(0, r.env.len);
    }
    const w = try rewrite(a, "x86_64-windows-gnu", &.{}, .{ .debug_inputs = false }, link);
    try expectWords(&.{ "-shared", "-s", "-o", "p", "a.o", repro_flag }, w.words);
    try testing.expectEqual(1, w.env.len);
    try testing.expectEqualStrings(link_env, w.env[0][0]);
    try testing.expectEqualStrings(no_icf, w.env[0][1]);
    // another OS: nothing
    const f = try rewrite(a, "x86_64-freebsd-none", &.{}, .{ .debug_inputs = false }, link);
    try testing.expectEqual(link.ptr, f.words.ptr);
    try testing.expectEqual(0, f.env.len);
}
