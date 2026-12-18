//! The contract a vendored config directory meets, checked for every
//! directory under zigbuild/config (T9 of the feat-wasm review). A captured
//! set (gen-subst.sh replaying a configure run, linux and macOS) and a
//! hand-written one (Windows: R's src/gnuwin32/fixed/h files with the edits
//! their PROVENANCE lists) are held to the same rules, so a set written for
//! a new target is checked the same way as the six's.
//!
//! Names. A directory is `<platform>-<variant>`: platform `linux-x86_64`,
//! `linux-arm64`, `osx-x86_64`, `osx-arm64` (build.zig's `platform`, the
//! arch in conda-forge's spelling) or `win` (one set for win-64 and
//! win-arm64: gnuwin32's config.h picks R_CPU and R_PLATFORM by
//! `__aarch64__`), variant `slim`, `full` or `minimal`. `win-common` holds
//! Makeconf.win alone, the template of every Windows variant's
//! etc/x64/Makeconf. Every platform has all three variants.
//!
//! Files of a `<platform>-<variant>` directory:
//!   config.h        R's config.h; build.zig reads its defines
//!   Rconfig.h       R's Rconfig.h; installed as include/Rconfig.h
//!   subst.txt       the S-table, `S["KEY"]="VALUE"` lines (loadSubstFile),
//!                   machine paths as `@ZR_*@` placeholders
//!   GENERATED_FROM  the R version the set was made for, build.zig's
//!                   r_version (checkConfigFreshness)
//!   PROVENANCE      Windows only: what was edited, and why
//!
//! Compiler names (checkCompilerPlaceholders): config.h has
//! `#define CC_VER "@CC_VER@"` and `#define FC_VER "@FC_VER@"`; a subst.txt
//! that has CC_VER or FC_VER has the same placeholders. build.zig writes
//! the compilers of the build there.
//!
//! Keys of subst.txt that build.zig reads by name (`substKey`,
//! `ctx.subst.get`): `subst_keys` below, per OS. A unix set also feeds
//! R's Makefile.in templates through substitute(), which leaves an unknown
//! `@KEY@` as it is, so a unix set has the whole S-table: every unix
//! directory has the same key set (configure's, 410 keys for R 4.6.2).
//! The three variants of a platform have the same keys, only their values
//! differ.
//!
//! Variant flips (checkVariantConfig): each row of `flips` is a fact of
//! the set (a define, a key's value) that build.zig's variant table
//! (variantFeatures) decides. The set says what the table says, row by
//! row, for its variant and OS.
//!
//! build.zig runs checkConfigFreshness, checkVariantConfig and
//! checkCompilerPlaceholders for the one directory a build uses; this file
//! runs the same rules for every directory, with build.zig's variant table
//! and R version (imported as the module `build`), in rzig-test on every
//! platform: from the repository's root,
//!   zig test --dep build -Mroot=zigbuild/config/contract.zig -Mbuild=build.zig
const std = @import("std");
const build = @import("build");
const mem = std.mem;
const Io = std.Io;
const testing = std.testing;

const Variant = @typeInfo(@TypeOf(build.variantFeatures)).@"fn".param_types[0].?;
const Os = @typeInfo(@TypeOf(build.variantFeatures)).@"fn".param_types[1].?;

pub const platforms = [_]struct { name: []const u8, os: Os }{
    .{ .name = "linux-x86_64", .os = .linux },
    .{ .name = "linux-arm64", .os = .linux },
    .{ .name = "osx-x86_64", .os = .macos },
    .{ .name = "osx-arm64", .os = .macos },
    .{ .name = "win", .os = .windows },
};

pub const variants = [_][]const u8{ "slim", "full", "minimal" };

/// Sets of targets R is only cross-built for (targets.zig's `cross`): one
/// set each, no variant part (S11-D8), configure's capture edited by hand
/// (its PROVENANCE says how). build.zig reads them in
/// zigbuild/emscripten.zig, not through the keys below.
pub const cross_sets = [_][]const u8{"emscripten-wasm32"};

/// Keys build.zig reads by name, with the OSes whose build reads them.
pub const subst_keys = [_]struct { key: []const u8, unix: bool, windows: bool }{
    .{ .key = "BITMAP_LIBS", .unix = true, .windows = true },
    .{ .key = "BUILD_DEVCAIRO_TRUE", .unix = true, .windows = true },
    .{ .key = "CAIRO_LIBS", .unix = true, .windows = true },
    .{ .key = "R_OPENMP_CFLAGS", .unix = true, .windows = true },
    .{ .key = "SHLIB_OPENMP_CFLAGS", .unix = true, .windows = true },
    .{ .key = "TCLTK_LIBS", .unix = true, .windows = true },
    .{ .key = "C_VISIBILITY", .unix = true, .windows = false },
    .{ .key = "CAIRO_CPPFLAGS", .unix = true, .windows = false },
    .{ .key = "CC_VER", .unix = true, .windows = false },
    .{ .key = "CURL_LIBS", .unix = true, .windows = false },
    .{ .key = "FC_VER", .unix = true, .windows = false },
    .{ .key = "LIBINTL", .unix = true, .windows = false },
    .{ .key = "LIBM", .unix = true, .windows = false },
    .{ .key = "LIBS", .unix = true, .windows = false },
    .{ .key = "MAIN_LDFLAGS", .unix = true, .windows = false },
    .{ .key = "R_SYSTEM_ABI", .unix = true, .windows = false },
    .{ .key = "TCLTK_CPPFLAGS", .unix = true, .windows = false },
    .{ .key = "USE_NLS", .unix = true, .windows = false },
    .{ .key = "ICU_LIBS", .unix = false, .windows = true },
    .{ .key = "LIBDEFLATE_LIBS", .unix = false, .windows = true },
    .{ .key = "WIN_INTERNET_LIBS", .unix = false, .windows = true },
    .{ .key = "WIN_R_DLL_LIBS", .unix = false, .windows = true },
    .{ .key = "WIN_RGRAPHAPP_LIBS", .unix = false, .windows = true },
};

/// One set: its files' text.
pub const Set = struct {
    config_h: []const u8,
    rconfig_h: []const u8,
    subst: std.StringArrayHashMapUnmanaged([]const u8),
};

pub fn parseSubst(arena: mem.Allocator, text: []const u8) !std.StringArrayHashMapUnmanaged([]const u8) {
    var map: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (!mem.startsWith(u8, line, "S[\"")) continue;
        const key_end = mem.indexOf(u8, line, "\"]=\"") orelse continue;
        var v = line[key_end + 4 ..];
        if (v.len > 0 and v[v.len - 1] == '"') v = v[0 .. v.len - 1];
        try map.put(arena, line[3..key_end], v);
    }
    return map;
}

/// The value of a config.h's `#define <name> <value>` line, null without
/// one (build.zig's defineValue).
pub fn defineValue(text: []const u8, name: []const u8) ?[]const u8 {
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        const rest = if (mem.startsWith(u8, line, "#define ")) line["#define ".len..] else continue;
        const end = mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        if (mem.eql(u8, rest[0..end], name)) return mem.trim(u8, rest[end..], " \t");
    }
    return null;
}

fn hasToken(text: []const u8, tok: []const u8) bool {
    var it = mem.tokenizeAny(u8, text, " \t");
    while (it.next()) |t| if (mem.eql(u8, t, tok)) return true;
    return false;
}

fn nonEmpty(s: []const u8) bool {
    return mem.trim(u8, s, " ").len > 0;
}

/// A key's value, "" when the set has no such key.
fn val(s: Set, key: []const u8) []const u8 {
    return s.subst.get(key) orelse "";
}

/// A row of checkVariantConfig: the fact the set states, and the one the
/// variant table wants.
pub const Flip = struct { file: []const u8, what: []const u8, want: bool, have: bool };

/// checkVariantConfig's rows for one set, in its order.
pub fn flips(arena: mem.Allocator, s: Set, variant: Variant, os: Os) ![]Flip {
    const f = build.variantFeatures(variant, os);
    var rows: std.ArrayList(Flip) = .empty;
    const defines = [_]struct { []const u8, bool }{
        .{ "ENABLE_NLS", f.nls },
        .{ "HAVE_TCLTK", f.tcltk },
        .{ "HAVE_JPEG", f.jpeg },
        .{ "HAVE_TIFF", f.tiff },
        .{ "HAVE_PNG", f.png },
        .{ "USE_ICU", f.icu },
        .{ "USE_LIBDEFLATE", f.libdeflate },
        .{ "SUPPORT_OPENMP", f.openmp_r },
        .{ "HAVE_OPENMP_SIMDRED", f.openmp_r },
        .{ "HAVE_LIBREADLINE", f.readline },
        .{ "R_MEMORY_PROFILING", f.memory_profiling },
        .{ "HAVE_ICONVLIST", true },
    };
    for (defines) |d| try rows.append(arena, .{ .file = "config.h", .what = d[0], .want = d[1], .have = defineValue(s.config_h, d[0]) != null });
    if (os == .windows) try rows.append(arena, .{ .file = "config.h", .what = "HAVE_OPENMP", .want = f.openmp_r, .have = defineValue(s.config_h, "HAVE_OPENMP") != null });
    try rows.append(arena, .{ .file = "Rconfig.h", .what = "ENABLE_NLS", .want = f.nls, .have = defineValue(s.rconfig_h, "ENABLE_NLS") != null });
    const bitmap = val(s, "BITMAP_LIBS");
    const keys = [_]struct { []const u8, bool, bool }{
        .{ "R_OPENMP_CFLAGS non-empty", f.openmp_r, val(s, "R_OPENMP_CFLAGS").len > 0 },
        .{ "SHLIB_OPENMP_CFLAGS non-empty", f.openmp_pkgs, val(s, "SHLIB_OPENMP_CFLAGS").len > 0 },
        .{ "BUILD_DEVCAIRO_TRUE empty", f.cairo, s.subst.get("BUILD_DEVCAIRO_TRUE") != null and val(s, "BUILD_DEVCAIRO_TRUE").len == 0 },
        .{ "TCLTK_LIBS non-empty", f.tcltk, nonEmpty(val(s, "TCLTK_LIBS")) },
        .{ "BITMAP_LIBS non-empty", f.png or f.jpeg or f.tiff, nonEmpty(bitmap) },
        .{ "-ljpeg in BITMAP_LIBS", f.jpeg, hasToken(bitmap, "-ljpeg") },
        .{ "-ltiff in BITMAP_LIBS", f.tiff, hasToken(bitmap, "-ltiff") },
    };
    for (keys) |k| try rows.append(arena, .{ .file = "subst.txt", .what = k[0], .want = k[1], .have = k[2] });
    if (os == .windows) {
        try rows.append(arena, .{ .file = "subst.txt", .what = "ICU_LIBS non-empty", .want = f.icu, .have = val(s, "ICU_LIBS").len > 0 });
        try rows.append(arena, .{ .file = "subst.txt", .what = "LIBDEFLATE_LIBS non-empty", .want = f.libdeflate, .have = val(s, "LIBDEFLATE_LIBS").len > 0 });
    } else {
        try rows.append(arena, .{ .file = "subst.txt", .what = "USE_NLS yes", .want = f.nls, .have = mem.eql(u8, val(s, "USE_NLS"), "yes") });
    }
    return rows.items;
}

/// Every way one set breaks the contract, one line each; none when it
/// meets it. `generated_from` and `provenance` are the files' text, null
/// when the file is missing.
pub fn problems(arena: mem.Allocator, name: []const u8, s: Set, generated_from: ?[]const u8, provenance: ?[]const u8, variant: Variant, os: Os) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (generated_from) |g| {
        if (!mem.eql(u8, mem.trim(u8, g, " \r\n\t"), build.r_version))
            try out.append(arena, try std.fmt.allocPrint(arena, "{s}/GENERATED_FROM: R {s}, build.zig's r_version is {s}", .{ name, mem.trim(u8, g, " \r\n\t"), build.r_version }));
    } else try out.append(arena, try std.fmt.allocPrint(arena, "{s}: no GENERATED_FROM", .{name}));
    if (os == .windows and provenance == null) try out.append(arena, try std.fmt.allocPrint(arena, "{s}: no PROVENANCE (a hand-written set says what it edited)", .{name}));
    inline for (.{ "CC_VER", "FC_VER" }) |k| {
        const want = "\"@" ++ k ++ "@\"";
        const have = defineValue(s.config_h, k) orelse "(no such line)";
        if (!mem.eql(u8, have, want)) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/config.h: #define {s} {s}, not {s}", .{ name, k, have, want }));
        if (s.subst.get(k)) |v| if (!mem.eql(u8, v, "@" ++ k ++ "@"))
            try out.append(arena, try std.fmt.allocPrint(arena, "{s}/subst.txt: S[\"{s}\"]=\"{s}\", not \"@{s}@\"", .{ name, k, v, k }));
    }
    for (subst_keys) |k| {
        const needed = if (os == .windows) k.windows else k.unix;
        if (needed and s.subst.get(k.key) == null) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/subst.txt: no {s} (build.zig reads it)", .{ name, k.key }));
    }
    for (try flips(arena, s, variant, os)) |r| {
        if (r.want == r.have) continue;
        try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}: {s} is {}, the variant table ({t} on {t}) says {}", .{ name, r.file, r.what, r.have, variant, os, r.want }));
    }
    return out.items;
}

fn readOpt(arena: mem.Allocator, io: Io, path: []const u8) !?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(4 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => |e| return e,
    };
}

/// The contract over a config root (zigbuild/config): the problems of
/// every directory, and of the root's layout.
pub fn checkRoot(arena: mem.Allocator, io: Io, root: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    // the names: nothing but the platforms' sets and win-common
    var dir = try Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .directory) {
            if (!mem.endsWith(u8, e.name, ".zig")) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}: not a config directory", .{ root, e.name }));
            continue;
        }
        if (mem.eql(u8, e.name, "win-common")) continue;
        var known = false;
        for (cross_sets) |c| if (mem.eql(u8, e.name, c)) {
            known = true;
        };
        for (platforms) |p| for (variants) |v| {
            if (mem.eql(u8, e.name, try std.fmt.allocPrint(arena, "{s}-{s}", .{ p.name, v }))) known = true;
        };
        if (!known) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}: not <platform>-<variant> (contract.zig's platforms and variants)", .{ root, e.name }));
    }
    if (try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/win-common/Makeconf.win", .{root})) == null)
        try out.append(arena, try std.fmt.allocPrint(arena, "{s}/win-common: no Makeconf.win", .{root}));
    for (cross_sets) |c| for ([_][]const u8{ "config.h", "Rconfig.h", "subst.txt", "GENERATED_FROM", "PROVENANCE" }) |f| {
        if (try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/{s}/{s}", .{ root, c, f })) == null)
            try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}: no {s}", .{ root, c, f }));
    };

    var unix_keys: ?[]const []const u8 = null;
    var unix_ref: []const u8 = "";
    for (platforms) |p| {
        var platform_keys: ?[]const []const u8 = null;
        for (variants) |v| {
            const name = try std.fmt.allocPrint(arena, "{s}/{s}-{s}", .{ root, p.name, v });
            const config_h = try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/config.h", .{name}));
            const rconfig_h = try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/Rconfig.h", .{name}));
            const subst = try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/subst.txt", .{name}));
            if (config_h == null or rconfig_h == null or subst == null) {
                try out.append(arena, try std.fmt.allocPrint(arena, "{s}: missing{s}{s}{s}", .{
                    name,
                    if (config_h == null) " config.h" else "",
                    if (rconfig_h == null) " Rconfig.h" else "",
                    if (subst == null) " subst.txt" else "",
                }));
                continue;
            }
            const s: Set = .{ .config_h = config_h.?, .rconfig_h = rconfig_h.?, .subst = try parseSubst(arena, subst.?) };
            const gen = try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/GENERATED_FROM", .{name}));
            const prov = try readOpt(arena, io, try std.fmt.allocPrint(arena, "{s}/PROVENANCE", .{name}));
            try out.appendSlice(arena, try problems(arena, name, s, gen, prov, std.meta.stringToEnum(Variant, v).?, p.os));
            // key sets: one per platform; one for every unix set
            const keys = try sortedKeys(arena, s.subst);
            if (platform_keys) |pk| {
                if (!sameKeys(pk, keys)) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/subst.txt: not the keys of {s}-slim (variants differ in values only)", .{ name, p.name }));
            } else platform_keys = keys;
            if (p.os != .windows) {
                if (unix_keys) |uk| {
                    if (!sameKeys(uk, keys)) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/subst.txt: {d} keys, not the {d} of {s} (every unix set has configure's whole S-table)", .{ name, keys.len, uk.len, unix_ref }));
                } else {
                    unix_keys = keys;
                    unix_ref = name;
                }
            }
        }
    }
    return out.items;
}

fn sortedKeys(arena: mem.Allocator, map: std.StringArrayHashMapUnmanaged([]const u8)) ![]const []const u8 {
    const keys = try arena.dupe([]const u8, map.keys());
    mem.sort([]const u8, keys, {}, struct {
        fn lt(_: void, a: []const u8, b: []const u8) bool {
            return mem.lessThan(u8, a, b);
        }
    }.lt);
    return keys;
}

fn sameKeys(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!mem.eql(u8, x, y)) return false;
    return true;
}

test "every directory under zigbuild/config meets the contract" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = try checkRoot(arena.allocator(), testing.io, "zigbuild/config");
    for (found) |p| std.debug.print("config contract: {s}\n", .{p});
    try testing.expectEqual(@as(usize, 0), found.len);
}

test "a set that breaks the contract: each break is named" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // windows slim with NLS on in config.h, no PROVENANCE, a compiler name,
    // and no WIN_R_DLL_LIBS
    const config_h =
        \\#define CC_VER "gcc 14"
        \\#define FC_VER "@FC_VER@"
        \\#define ENABLE_NLS 1
        \\#define HAVE_PNG 1
        \\#define USE_ICU 1
        \\#define USE_LIBDEFLATE 1
        \\#define SUPPORT_OPENMP 1
        \\#define HAVE_OPENMP_SIMDRED 1
        \\#define HAVE_OPENMP 1
        \\#define R_MEMORY_PROFILING 1
        \\#define HAVE_ICONVLIST 1
        \\
    ;
    const subst =
        "S[\"BITMAP_LIBS\"]=\"-lpng16 -lz\"\r\nS[\"BUILD_DEVCAIRO_TRUE\"]=\"\"\nS[\"CAIRO_LIBS\"]=\"-lcairo\"\n" ++
        "S[\"R_OPENMP_CFLAGS\"]=\"-fopenmp\"\nS[\"SHLIB_OPENMP_CFLAGS\"]=\"-fopenmp\"\nS[\"TCLTK_LIBS\"]=\"\"\n" ++
        "S[\"ICU_LIBS\"]=\"-licuin\"\nS[\"LIBDEFLATE_LIBS\"]=\"-ldeflate\"\nS[\"WIN_INTERNET_LIBS\"]=\"-lcurl\"\nS[\"WIN_RGRAPHAPP_LIBS\"]=\"-lgdi32\"\n";
    const s: Set = .{ .config_h = config_h, .rconfig_h = "", .subst = try parseSubst(a, subst) };
    try testing.expectEqualStrings("-lpng16 -lz", s.subst.get("BITMAP_LIBS").?);
    const found = try problems(a, "win-slim", s, "4.6.2\n", null, .slim, .windows);
    const want = [_][]const u8{
        "win-slim: no PROVENANCE (a hand-written set says what it edited)",
        "win-slim/config.h: #define CC_VER \"gcc 14\", not \"@CC_VER@\"",
        "win-slim/subst.txt: no WIN_R_DLL_LIBS (build.zig reads it)",
        "win-slim/config.h: ENABLE_NLS is true, the variant table (slim on windows) says false",
    };
    try testing.expectEqual(want.len, found.len);
    for (want, found) |w, f| try testing.expectEqualStrings(w, f);
    // the same set with the edits made meets it
    const fixed: Set = .{
        .config_h = try mem.replaceOwned(u8, a, try mem.replaceOwned(u8, a, config_h, "\"gcc 14\"", "\"@CC_VER@\""), "#define ENABLE_NLS 1\n", ""),
        .rconfig_h = "",
        .subst = try parseSubst(a, subst ++ "S[\"WIN_R_DLL_LIBS\"]=\"-lgdi32\"\n"),
    };
    try testing.expectEqual(@as(usize, 0), (try problems(a, "win-slim", fixed, "4.6.2", "edits", .slim, .windows)).len);
    // a stale version
    try testing.expectEqualStrings("win-slim/GENERATED_FROM: R 4.5.1, build.zig's r_version is " ++ build.r_version, (try problems(a, "win-slim", fixed, "4.5.1", "edits", .slim, .windows))[0]);
}
