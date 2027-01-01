//! What a unix link takes from libraries, read cheaply (b16 T9): which
//! file an -l binds (the RZIG_TRACE lines), whether an input names a
//! symbol (zig-libs' iconv archive, compiler.zig), the version script that
//! keeps zig-libs archives' symbols out of a linux package's exports
//! (`hideScript`), and the library built with gcc's libstdc++ a link with
//! zig's libc++ takes (`libstdcxxLibrary`). Archives are read through
//! their symbol table and their members' string tables, never whole:
//! a package's own archive can be hundreds of MB (arrow's).
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cache = @import("cache.zig");
const cmdline = @import("cmdline.zig");
const response_file = @import("response.zig");
const target = @import("target.zig");
const environment = @import("environment.zig");
const stdio = @import("stdio.zig");
const Args = cmdline.Args;
const Sha256 = std.crypto.hash.sha2.Sha256;
const macho_exports = @import("macho_exports");

/// The libraries zig links itself on linux and macOS, whatever -L holds.
pub const unix_runtimes = std.StaticStringMap(void).initComptime(.{
    .{"c"},      .{"m"},   .{"pthread"}, .{"dl"},     .{"rt"},     .{"util"},
    .{"resolv"}, .{"c++"}, .{"c++abi"},  .{"unwind"}, .{"System"},
});

/// The file `-l<name>` binds in `dirs`, in order: linux's lib<n>.so then
/// lib<n>.a in each, macOS's lib<n>.tbd, .dylib, then .a (zig's
/// paths-first search); `-l:<file>` the file itself. null: none.
pub fn resolvedUnix(ctx: *Ctx, dirs: Args, name: []const u8) !?[]const u8 {
    for (dirs) |d| {
        if (name.len > 1 and name[0] == ':') {
            const p = try ctx.fmt("{s}/{s}", .{ d, name[1..] });
            if (ctx.isFile(p)) return p;
            continue;
        }
        const exts: []const []const u8 = if (ctx.target.os == .macos) &.{ "tbd", "dylib", "a" } else &.{ "so", "a" };
        for (exts) |ext| {
            const p = try ctx.fmt("{s}/lib{s}.{s}", .{ d, name, ext });
            if (ctx.isFile(p)) return p;
        }
    }
    return null;
}

/// `/zig-libs/<triple>` for rzig's target, which every zig-libs path
/// holds (target.zigLibs); null for another OS.
pub fn needle(ctx: *Ctx) !?[]const u8 {
    const triple = target.zigLibs(ctx.target.os, ctx.target.arch) orelse return null;
    return try ctx.fmt("/zig-libs/{s}", .{triple});
}

/// `path` names `<...>/zig-libs/<triple>` (`needle`) or something below it.
pub fn underDir(path: []const u8, n: []const u8) bool {
    var from: usize = 0;
    while (mem.findPos(u8, path, from, n)) |at| {
        const end = at + n.len;
        if (end == path.len or path[end] == '/') return true;
        from = at + 1;
    }
    return false;
}

/// The libraries an -l of `args` binds, with the input files, in order:
/// each once. -lR, -lRblas and -lRlapack (R's own) and zig's own names
/// are left out.
fn linked(ctx: *Ctx, given: Args) ![]const []const u8 {
    const args = response_file.expand(ctx, given) catch given;
    const dirs = try cmdline.libDirs(ctx.arena, args);
    var out: std.ArrayList([]const u8) = .empty;
    var it = cmdline.inputs(args);
    while (it.next()) |i| try out.append(ctx.arena, args[i]);
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const name = cmdline.flagValue(args[i], "-l") orelse if (mem.eql(u8, args[i], "-l") and i + 1 < args.len) blk: {
            i += 1;
            break :blk args[i];
        } else continue;
        if (unix_runtimes.has(name)) continue;
        if (mem.eql(u8, name, "R") or mem.eql(u8, name, "Rblas") or mem.eql(u8, name, "Rlapack")) continue;
        const f = (try resolvedUnix(ctx, dirs.items, name)) orelse continue;
        for (out.items) |o| {
            if (mem.eql(u8, o, f)) break;
        } else try out.append(ctx.arena, f);
    }
    return out.items;
}

// --- a bare -l of a zig-libs archive: its static closure --------------------

/// linux and macOS links (wave 17, decision B): an `-l<name>` that binds a
/// zig-libs archive (lib<name>.a under `needle`, in the link's -L order)
/// gets the libraries that archive needs, from the pkg-config file that
/// owns it: the .pc in that lib/pkgconfig whose own Libs start with
/// -l<name> (libcurl.pc for -lcurl, zlib.pc for -lz), with its Requires
/// followed (libs' .pc files are closed: Libs.private and
/// Requires.private are merged into Libs and Requires, CONTRACT 3). A
/// package that names a library without its closure (pak's bundled curl:
/// `PKG_LIBS=-lcurl` when its configure finds no libcurl.pc) linked the
/// env's shared libcurl.so before R's env carried zig-* archives; a
/// static libcurl.a alone leaves OpenSSL's, libssh2's, nghttp2's, ...
/// symbols undefined at load (X509_INFO_free). Each library of the
/// closure the line does not name yet is appended: an archive of that
/// lib/ by path (no search can bind a shared library of the same name),
/// zig's own runtimes (`unix_runtimes`) and -latomic (zig's compiler-rt)
/// not at all, any other name as -l<n>. lld takes archives in any order.
/// None on a compile, a -r or -nostdlib link, or when no -l binds a
/// zig-libs archive; the caller skips it under R_ZIG_ENV_LIBS.
pub fn closure(ctx: *Ctx, given: Args) !Args {
    if (ctx.target.os != .linux and ctx.target.os != .macos) return given;
    if (cmdline.compileOnly(given)) return given;
    for ([_][]const u8{ "-r", "-nostdlib", "-nodefaultlibs" }) |w| if (cmdline.anyWord(given, w)) return given;
    const n = (try needle(ctx)) orelse return given;
    const a = ctx.arena;
    // the words of @response files too (as missingArchives); the line
    // itself is kept as given
    const args = response_file.expand(ctx, given) catch given;
    const dirs = try cmdline.libDirs(a, args);
    // what the line names already: -l names and input files
    var named: std.StringHashMapUnmanaged(void) = .empty;
    var files: std.StringHashMapUnmanaged(void) = .empty;
    var it = cmdline.inputs(args);
    while (it.next()) |i| try files.put(a, args[i], {});
    for (args) |x| if (cmdline.flagValue(x, "-l")) |l| try named.put(a, l, {});
    var added: std.ArrayList([]const u8) = .empty;
    // the .pc files of every zig-libs lib/ the link searches, in its -L
    // order: an archive of the zig-libs cache (environment.zig item 6)
    // may require a module R's own zig-libs has (G36)
    var pcs: ?[]const Pc = null;
    for (args) |x| {
        const name = cmdline.flagValue(x, "-l") orelse continue;
        if (name[0] == ':' or unix_runtimes.has(name)) continue;
        if (mem.eql(u8, name, "R") or mem.eql(u8, name, "Rblas") or mem.eql(u8, name, "Rlapack")) continue;
        const f = (try resolvedUnix(ctx, dirs.items, name)) orelse continue;
        if (!mem.endsWith(u8, f, ".a") or !underDir(f, n)) continue;
        const lib_dir = f[0 .. mem.findScalarLast(u8, f, '/') orelse continue];
        if (pcs == null) pcs = try readPcDirs(ctx, dirs.items, n);
        const owner = pcOwnerIn(pcs.?, name, lib_dir) orelse continue;
        const what = try appendClosure(ctx, pcs.?, owner, lib_dir, &named, &files, &added);
        if (what.len > 0 and ctx.on("RZIG_TRACE")) ctx.warn("note: -l{s} binds {s}: added its closure ({s}/{s}.pc):{s}", .{ name, f, owner.dir, owner.module, what });
    }
    if (added.items.len == 0) return given;
    return mem.concat(a, []const u8, &.{ given, added.items });
}

/// `owner`'s libraries (pcLibs) the line does not name yet (`named`: -l
/// names, `files`: input words), appended to `added`: an archive of
/// `lib_dir` by path, zig's runtimes and -latomic not at all, any other
/// name as -l<n>. What was added, for a trace line.
fn appendClosure(ctx: *Ctx, pcs: []const Pc, owner: Pc, lib_dir: []const u8, named: *std.StringHashMapUnmanaged(void), files: *std.StringHashMapUnmanaged(void), added: *std.ArrayList([]const u8)) ![]const u8 {
    const a = ctx.arena;
    var libs: std.ArrayList([]const u8) = .empty;
    var visited: std.StringHashMapUnmanaged(void) = .empty;
    try pcLibs(ctx, pcs, owner, &libs, &visited);
    var what: std.ArrayList(u8) = .empty;
    for (libs.items) |l| {
        if ((try named.getOrPut(a, l)).found_existing) continue;
        if (unix_runtimes.has(l) and !mem.eql(u8, l, "c++")) continue;
        if (mem.eql(u8, l, "atomic")) continue;
        const archive = try ctx.fmt("{s}/lib{s}.a", .{ lib_dir, l });
        const word = if (ctx.isFile(archive)) archive else try ctx.fmt("-l{s}", .{l});
        if ((try files.getOrPut(a, word)).found_existing) continue;
        try added.append(a, word);
        try what.print(a, " {s}", .{word});
    }
    return what.items;
}

/// The zig-libs libraries R's libR exported until wave 17 (decision A:
/// libR now hides them) and that packages used through it without
/// linking them: httpuv's linux Makevars names no -lz (its gzip code
/// bound libR's zlib). iconv has its own rule (compiler.iconvArchive).
const hidden_by_libR = [_][]const u8{ "z", "bz2", "lzma", "zstd", "deflate", "pcre2-8" };

/// linux and macOS shared links (wave 17, decision A follow-up): a
/// library of `hidden_by_libR` whose zig-libs archive defines a name that
/// the link's own objects or archives on the line (also ones without .a,
/// httpuv's libuv.b) use undefined, while nothing on the line defines it
/// (those objects and archives, the libraries its -l bind, libR among
/// them), is added: its archive by path and the closure of its .pc
/// (appendClosure). Symbol tables only: linux archive members' and
/// objects' .symtab, shared libraries' .dynsym; macOS objects' and
/// members' LC_SYMTAB, a dylib's external definitions (LC_SYMTAB: what
/// `nm -gU` lists; libR's hidden copies are private extern there), a .tbd
/// stub's names, the BSD archive table (`tableNames`). On macOS a package
/// links `-undefined dynamic_lookup`, so such a name is no link error
/// but dyld's "symbol not found in flat namespace" at the call. None on
/// a compile, an executable, a -r or -nostdlib link, or when no
/// environment has zig-libs; the caller skips it under R_ZIG_ENV_LIBS.
pub fn missingArchives(ctx: *Ctx, given: Args) !Args {
    if (ctx.target.os != .linux and ctx.target.os != .macos) return given;
    if (cmdline.compileOnly(given) or !sharedLink(ctx, given)) return given;
    for ([_][]const u8{ "-r", "-nostdlib", "-nodefaultlibs" }) |w| if (cmdline.anyWord(given, w)) return given;
    const n = (try needle(ctx)) orelse return given;
    const a = ctx.arena;
    const args = response_file.expand(ctx, given) catch given;
    // the zig-libs lib/ directories the link searches (its -L order):
    // R's own environment's, the zig-libs cache's (G36), the extra
    // environment's; none: nothing to add
    const dirs = try cmdline.libDirs(a, args);
    var zls: std.ArrayList([]const u8) = .empty;
    for (dirs.items) |d| if (underDir(d, n)) try zls.append(a, d);
    if (zls.items.len == 0) return given;
    var used: std.StringHashMapUnmanaged(void) = .empty;
    var defined: std.StringHashMapUnmanaged(void) = .empty;
    var named: std.StringHashMapUnmanaged(void) = .empty;
    var files: std.StringHashMapUnmanaged(void) = .empty;
    var it = cmdline.inputs(args);
    while (it.next()) |i| {
        const f = args[i];
        try files.put(a, f, {});
        if (isShared(f)) {
            try addFileNames(ctx, f, &defined, null);
        } else if (underDir(f, n)) {
            const t = symbolTable(ctx, f) orelse continue;
            for (try tableNames(ctx, t)) |x| try defined.put(a, x, {});
        } else try addFileNames(ctx, f, &defined, &used);
    }
    for (args) |x| {
        const l = cmdline.flagValue(x, "-l") orelse continue;
        try named.put(a, l, {});
        if (unix_runtimes.has(l)) continue;
        const f = (try resolvedUnix(ctx, dirs.items, l)) orelse continue;
        if (isShared(f)) {
            try addFileNames(ctx, f, &defined, null);
        } else {
            const t = symbolTable(ctx, f) orelse continue;
            for (try tableNames(ctx, t)) |y| try defined.put(a, y, {});
        }
    }
    if (used.count() == 0) return given;
    var added: std.ArrayList([]const u8) = .empty;
    var pcs: ?[]const Pc = null;
    for (hidden_by_libR) |l| {
        if (named.contains(l)) continue;
        // the first of those directories with the archive
        const zl = for (zls.items) |d| {
            if (ctx.isFile(try ctx.fmt("{s}/lib{s}.a", .{ d, l }))) break d;
        } else continue;
        const archive = try ctx.fmt("{s}/lib{s}.a", .{ zl, l });
        if (files.contains(archive)) continue;
        const t = symbolTable(ctx, archive) orelse continue;
        const why = for (try tableNames(ctx, t)) |x| {
            if (used.contains(x) and !defined.contains(x)) break x;
        } else continue;
        try named.put(a, l, {});
        try files.put(a, archive, {});
        try added.append(a, archive);
        var what: []const u8 = "";
        if (pcs == null) pcs = try readPcDirs(ctx, zls.items, n);
        if (pcOwnerIn(pcs.?, l, zl)) |owner| what = try appendClosure(ctx, pcs.?, owner, zl, &named, &files, &added);
        if (ctx.on("RZIG_TRACE")) ctx.warn("note: {s} added: the link's code uses {s}, which nothing on the line defines{s}{s}", .{ archive, why, if (what.len > 0) "; its closure:" else "", what });
    }
    if (added.items.len == 0) return given;
    return mem.concat(a, []const u8, &.{ given, added.items });
}

/// R_ZIG_ENV_LIBS on (the opt-out), linux and macOS shared links: the
/// counterpart of missingArchives. A library of `hidden_by_libR` whose
/// shared library in one of the link's -L directories (the
/// environments', none of zig-libs) defines a name that the link's own
/// objects or archives use undefined, while nothing on the line defines
/// it, is added: `-l<name>`, or the versioned file by path when the
/// directory has only that (libz.so.1: conda-forge's libzlib), so that
/// a package that relied on libR's exports before wave 17 (httpuv's
/// linux zlib) loads. None when no such library is there (then a
/// warning names it), on a compile, an executable, a -r or -nostdlib
/// link.
pub fn missingEnvLibs(ctx: *Ctx, given: Args) !Args {
    if (ctx.target.os != .linux and ctx.target.os != .macos) return given;
    if (cmdline.compileOnly(given) or !sharedLink(ctx, given)) return given;
    for ([_][]const u8{ "-r", "-nostdlib", "-nodefaultlibs" }) |w| if (cmdline.anyWord(given, w)) return given;
    const a = ctx.arena;
    const n = try needle(ctx);
    const args = response_file.expand(ctx, given) catch given;
    const dirs = try cmdline.libDirs(a, args);
    var used: std.StringHashMapUnmanaged(void) = .empty;
    var defined: std.StringHashMapUnmanaged(void) = .empty;
    var named: std.StringHashMapUnmanaged(void) = .empty;
    var it = cmdline.inputs(args);
    while (it.next()) |i| {
        const f = args[i];
        if (isShared(f)) {
            try addFileNames(ctx, f, &defined, null);
        } else try addFileNames(ctx, f, &defined, &used);
    }
    for (args) |x| {
        const l = cmdline.flagValue(x, "-l") orelse continue;
        try named.put(a, l, {});
        if (unix_runtimes.has(l)) continue;
        const f = (try resolvedUnix(ctx, dirs.items, l)) orelse continue;
        if (isShared(f)) {
            try addFileNames(ctx, f, &defined, null);
        } else {
            const t = symbolTable(ctx, f) orelse continue;
            for (try tableNames(ctx, t)) |y| try defined.put(a, y, {});
        }
    }
    if (used.count() == 0) return given;
    var added: std.ArrayList([]const u8) = .empty;
    const zzl = try zigZlib(ctx);
    for (hidden_by_libR) |l| {
        if (named.contains(l)) continue;
        // zlib: zig-zlib's archive, under the switch too (D9)
        const zarchive: ?[]const u8 = if (mem.eql(u8, l, "z")) (if (zzl) |z| try ctx.fmt("{s}/lib/libz.a", .{z}) else null) else null;
        if (zarchive) |za| {
            const t = symbolTable(ctx, za) orelse continue;
            const why = for (try tableNames(ctx, t)) |x| {
                if (used.contains(x) and !defined.contains(x)) break x;
            } else continue;
            try named.put(a, l, {});
            try added.append(a, za);
            if (ctx.on("RZIG_TRACE")) ctx.warn("note: {s} added: the link's code uses {s}, which nothing on the line defines (zig-zlib under the switch too)", .{ za, why });
            continue;
        }
        const lib = (try envSharedLib(ctx, dirs.items, n, l)) orelse continue;
        var defs: std.StringHashMapUnmanaged(void) = .empty;
        try addFileNames(ctx, lib.path, &defs, null);
        var why: ?[]const u8 = null;
        var uit = used.keyIterator();
        while (uit.next()) |k| {
            if (!defined.contains(k.*) and defs.contains(k.*)) {
                why = k.*;
                break;
            }
        }
        const w = why orelse continue;
        try named.put(a, l, {});
        try added.append(a, if (lib.versioned) lib.path else try ctx.fmt("-l{s}", .{l}));
        if (ctx.on("RZIG_TRACE")) ctx.warn("note: {s} added: the link's code uses {s}, which nothing on the line defines (libR does not export it since wave 17)", .{ lib.path, w });
    }
    if (added.items.len == 0) return given;
    return mem.concat(a, []const u8, &.{ given, added.items });
}

/// R_ZIG_ENV_LIBS on (D9): zlib stays zig-zlib's under the switch, as
/// outside it: its zig-libs directory (R's environment's, then
/// R_ZIG_EXTRA_ENV's) when it has include/zlib.h, zconf.h and lib/libz.a, else
/// null (then zlib follows the switch: the environments').
pub fn zigZlib(ctx: *Ctx) !?[]const u8 {
    const triple = target.zigLibs(ctx.target.os, ctx.target.arch) orelse return null;
    if (ctx.target.os != .linux and ctx.target.os != .macos) return null;
    const envs = [_]?environment.Env{ try environment.own(ctx), try environment.extra(ctx) };
    for (envs) |e| {
        const env = e orelse continue;
        const z = try ctx.fmt("{s}/zig-libs/{s}", .{ env.dir, triple });
        if (ctx.isFile(try ctx.fmt("{s}/include/zlib.h", .{z})) and ctx.isFile(try ctx.fmt("{s}/include/zconf.h", .{z})) and
            ctx.isFile(try ctx.fmt("{s}/lib/libz.a", .{z}))) return z;
    }
    return null;
}

/// R_ZIG_ENV_LIBS on (D9): zig-zlib for zlib, as without the switch.
/// A command with an input gets -I of a directory in rzig's cache that
/// holds zig-zlib's zlib.h and zconf.h alone (zig-libs' other headers
/// stay out, as the switch wants), before the environments' -I; a link's
/// -lz binds zig-zlib's libz.a by path. `zl` is zigZlib's.
pub fn envZlib(ctx: *Ctx, args: Args, zl: []const u8) !Args {
    const a = ctx.arena;
    var out: std.ArrayList([]const u8) = .empty;
    const archive = try ctx.fmt("{s}/lib/libz.a", .{zl});
    for (args) |x| {
        if (!cmdline.compileOnly(args) and mem.eql(u8, x, "-lz")) {
            try out.append(a, archive);
            continue;
        }
        try out.append(a, x);
    }
    var it = cmdline.inputs(args);
    if (it.next() == null) return out.items;
    const inc = (try zlibInclude(ctx, zl)) orelse return out.items;
    try out.append(a, try ctx.fmt("-I{s}", .{inc}));
    return out.items;
}

/// `rzig zlib-pc` (D10), which etc/Rcmd_environ runs under
/// R_ZIG_ENV_LIBS: a pkg-config directory holding zig-zlib's zlib.pc
/// alone, so that a configure that asks pkg-config for zlib (data.table)
/// finds it under the switch too while every other zig-libs .pc stays
/// out. Its Cflags name zlibInclude's directory (the two headers alone),
/// its Libs `-lz`, which rzig binds to zig-zlib's libz.a (envZlib).
/// Prints the directory, or nothing when there is no zig-zlib; 0 always
/// (a warning when it cannot be written).
pub fn zlibPcRun(ctx: *Ctx) u8 {
    const dir = zlibPcDir(ctx) catch |err| {
        ctx.warn("warning: rzig zlib-pc: {t}", .{err});
        return 0;
    } orelse return 0;
    const line = ctx.fmt("{s}\n", .{dir}) catch return 0;
    stdio.writeAll(ctx.io, .stdout(), line) catch {};
    return 0;
}

/// zlibPcRun's directory: `<zlibInclude's directory>/pkgconfig`, made
/// once (zlib.pc written under a temporary name, then renamed).
pub fn zlibPcDir(ctx: *Ctx) !?[]const u8 {
    const zl = (try zigZlib(ctx)) orelse return null;
    const inc = (try zlibInclude(ctx, zl)) orelse return null;
    const dir = try ctx.fmt("{s}/pkgconfig", .{inc});
    const path = try ctx.fmt("{s}/zlib.pc", .{dir});
    if (ctx.isFile(path)) return dir;
    const cwd = Io.Dir.cwd();
    // zig-zlib's own version
    var version: []const u8 = "";
    if (cwd.readFileAlloc(ctx.io, try ctx.fmt("{s}/lib/pkgconfig/zlib.pc", .{zl}), ctx.arena, .limited(1 << 16))) |pc| {
        var lines = mem.splitScalar(u8, pc, '\n');
        while (lines.next()) |l| if (mem.startsWith(u8, l, "Version:")) {
            version = mem.trim(u8, l["Version:".len..], " \t\r");
        };
    } else |_| {}
    const text = try ctx.fmt(
        \\# rzig zlib-pc (D10): zig-zlib's zlib alone for R_ZIG_ENV_LIBS
        \\includedir={s}
        \\
        \\Name: zlib
        \\Description: zlib compression library (zig-zlib, {s})
        \\Version: {s}
        \\Libs: -lz
        \\Cflags: -I${{includedir}}
        \\
    , .{ inc, zl, version });
    try cwd.createDirPath(ctx.io, dir);
    const tmp = try cache.tempName(ctx, path, "");
    try cwd.writeFile(ctx.io, .{ .sub_path = tmp, .data = text });
    try Io.Dir.rename(cwd, tmp, cwd, path, ctx.io);
    return dir;
}

/// rzig's cache directory with zig-zlib's zlib.h and zconf.h (keyed by
/// their contents); null, with a warning, when it cannot be written.
fn zlibInclude(ctx: *Ctx, zl: []const u8) !?[]const u8 {
    const cwd = Io.Dir.cwd();
    var hs: [2][]const u8 = undefined;
    var h = Sha256.init(.{});
    for ([_][]const u8{ "zlib.h", "zconf.h" }, 0..) |n, i| {
        hs[i] = cwd.readFileAlloc(ctx.io, try ctx.fmt("{s}/include/{s}", .{ zl, n }), ctx.arena, .limited(1 << 20)) catch |err| {
            ctx.warn("warning: cannot read zig-zlib's {s} ({t})", .{ n, err });
            return null;
        };
        h.update(hs[i]);
    }
    var digest: [Sha256.digest_length]u8 = undefined;
    h.final(&digest);
    const key = cache.hexKey(digest);
    const root = cache.root(ctx) catch |err| {
        ctx.warn("warning: cannot write zig-zlib's headers into rzig's cache ({t})", .{err});
        return null;
    };
    const dir = try ctx.fmt("{s}/zlib-include-{s}", .{ root, &key });
    if (ctx.isFile(try ctx.fmt("{s}/zconf.h", .{dir}))) return dir;
    cwd.createDirPath(ctx.io, dir) catch |err| {
        ctx.warn("warning: cannot make {s} ({t})", .{ dir, err });
        return null;
    };
    // zconf.h last: its presence says the directory is complete
    for ([_][]const u8{ "zlib.h", "zconf.h" }, 0..) |n, i| {
        const path = try ctx.fmt("{s}/{s}", .{ dir, n });
        const tmp = try cache.tempName(ctx, path, "");
        cwd.writeFile(ctx.io, .{ .sub_path = tmp, .data = hs[i] }) catch |err| {
            ctx.warn("warning: cannot write {s} ({t})", .{ tmp, err });
            return null;
        };
        Io.Dir.rename(cwd, tmp, cwd, path, ctx.io) catch |err| {
            ctx.warn("warning: cannot write {s} ({t})", .{ path, err });
            return null;
        };
    }
    return dir;
}

/// The shared library lib<name> in `dirs` (none under zig-libs), linux
/// lib<name>.so or else a versioned lib<name>.so.N, macOS lib<name>.dylib
/// or else lib<name>.N.dylib; `versioned` when it is the latter (an -l
/// cannot name it).
fn envSharedLib(ctx: *Ctx, dirs: Args, zl: ?[]const u8, name: []const u8) !?struct { path: []const u8, versioned: bool } {
    for (dirs) |d| {
        if (zl) |z| if (underDir(d, z)) continue;
        const plain = try ctx.fmt("{s}/lib{s}.{s}", .{ d, name, if (ctx.target.os == .macos) "dylib" else "so" });
        if (ctx.isFile(plain)) return .{ .path = plain, .versioned = false };
        var dir = Io.Dir.cwd().openDir(ctx.io, d, .{ .iterate = true }) catch continue;
        defer dir.close(ctx.io);
        var dit = dir.iterate();
        const pre = try ctx.fmt("lib{s}.", .{name});
        while (dit.next(ctx.io) catch null) |e| {
            if (!mem.startsWith(u8, e.name, pre)) continue;
            const rest = e.name[pre.len..];
            const ok = if (ctx.target.os == .macos)
                mem.endsWith(u8, rest, ".dylib") and rest.len > 6 and std.ascii.isDigit(rest[0])
            else
                mem.startsWith(u8, rest, "so.") and rest.len > 3 and std.ascii.isDigit(rest[3]);
            if (!ok) continue;
            const p = try ctx.fmt("{s}/{s}", .{ d, e.name });
            if (ctx.isFile(p)) return .{ .path = p, .versioned = true };
        }
    }
    return null;
}

/// A shared link: -shared (linux), -dynamiclib or -bundle (macOS too).
fn sharedLink(ctx: *Ctx, args: Args) bool {
    if (cmdline.anyWord(args, "-shared")) return true;
    return ctx.target.os == .macos and (cmdline.anyWord(args, "-dynamiclib") or cmdline.anyWord(args, "-bundle"));
}

/// An object's, an archive's members' (any name: magic decides) or a
/// shared library's global names: defined ones into `defined`,
/// undefined ones into `used` when given (objects and archives only).
/// ELF or Mach-O, whichever the bytes are; a macOS .tbd stub its names.
fn addFileNames(ctx: *Ctx, path: []const u8, defined: *std.StringHashMapUnmanaged(void), used: ?*std.StringHashMapUnmanaged(void)) !void {
    if (mem.endsWith(u8, path, ".tbd")) {
        for (try tbdNames(ctx, path)) |x| try defined.put(ctx.arena, x, {});
        return;
    }
    var file = Io.Dir.cwd().openFile(ctx.io, path, .{}) catch return;
    defer file.close(ctx.io);
    var head: [8]u8 = undefined;
    const got = file.readPositionalAll(ctx.io, &head, 0) catch return;
    if (got < 4) return;
    if (used == null) {
        for (try elfNames(ctx, file, 0, sht_dynsym, true, false)) |x| try defined.put(ctx.arena, x, {});
        for (try machoNames(ctx, file, 0, true)) |x| try defined.put(ctx.arena, x, {});
        return;
    }
    if (got == 8 and mem.eql(u8, &head, ar_magic)) {
        var it: Members = .{ .file = file };
        while (it.next(ctx)) |m| try addObjectNames(ctx, file, m.off, defined, used.?);
        return;
    }
    try addObjectNames(ctx, file, 0, defined, used.?);
}

fn addObjectNames(ctx: *Ctx, file: Io.File, base: u64, defined: *std.StringHashMapUnmanaged(void), used: *std.StringHashMapUnmanaged(void)) !void {
    for (try elfNames(ctx, file, base, sht_symtab, true, false)) |x| try defined.put(ctx.arena, x, {});
    for (try elfNames(ctx, file, base, sht_symtab, false, false)) |x| try used.put(ctx.arena, x, {});
    for (try machoNames(ctx, file, base, true)) |x| try defined.put(ctx.arena, x, {});
    for (try machoNames(ctx, file, base, false)) |x| try used.put(ctx.arena, x, {});
}

const mh_magic_64 = 0xfeedfacf;
const lc_symtab = 0x2;
const n_stab = 0xe0;
const n_type = 0x0e;
const n_ext = 0x01;
const n_undf = 0x0;

/// The external names of a 64-bit Mach-O file's LC_SYMTAB at `base` (an
/// object, an archive member, a dylib): the ones it defines (`defined`:
/// N_EXT, not N_UNDF, or a common symbol: N_UNDF with a size; what
/// `nm -gU` lists, so a private extern is not one), else the ones it uses
/// undefined. Mach-O names (`_` and the C name), as a BSD archive table
/// lists them. None: another file, a table larger than `max_table`.
fn machoNames(ctx: *Ctx, file: Io.File, base: u64, defined: bool) ![]const []const u8 {
    var h: [32]u8 = undefined;
    if ((file.readPositionalAll(ctx.io, &h, base) catch return &.{}) < h.len) return &.{};
    if (mem.readInt(u32, h[0..4], .little) != mh_magic_64) return &.{};
    const ncmds = mem.readInt(u32, h[16..20], .little);
    const sizeofcmds = mem.readInt(u32, h[20..24], .little);
    if (sizeofcmds > max_table) return &.{};
    const cmds = try ctx.arena.alloc(u8, sizeofcmds);
    if ((file.readPositionalAll(ctx.io, cmds, base + 32) catch return &.{}) < cmds.len) return &.{};
    var p: usize = 0;
    for (0..ncmds) |_| {
        if (p + 8 > cmds.len) return &.{};
        const cmd = mem.readInt(u32, cmds[p..][0..4], .little);
        const size = mem.readInt(u32, cmds[p + 4 ..][0..4], .little);
        if (size < 8) return &.{};
        if (cmd == lc_symtab and p + 24 <= cmds.len) {
            const symoff = mem.readInt(u32, cmds[p + 8 ..][0..4], .little);
            const nsyms = mem.readInt(u32, cmds[p + 12 ..][0..4], .little);
            const stroff = mem.readInt(u32, cmds[p + 16 ..][0..4], .little);
            const strsize = mem.readInt(u32, cmds[p + 20 ..][0..4], .little);
            if (@as(u64, nsyms) * 16 > max_table or strsize > max_table) return &.{};
            const syms = try ctx.arena.alloc(u8, @as(usize, nsyms) * 16);
            const strs = try ctx.arena.alloc(u8, strsize);
            const gs = file.readPositionalAll(ctx.io, syms, base + symoff) catch return &.{};
            const gt = file.readPositionalAll(ctx.io, strs, base + stroff) catch return &.{};
            var out: std.ArrayList([]const u8) = .empty;
            // nlist_64: n_strx (u32), n_type, n_sect, n_desc (u16), n_value (u64)
            var at: usize = 0;
            while (at + 16 <= gs) : (at += 16) {
                const e = syms[at..][0..16];
                const ty = e[4];
                if (ty & n_stab != 0 or ty & n_ext == 0) continue;
                const undef = ty & n_type == n_undf and mem.readInt(u64, e[8..16], .little) == 0;
                if (undef == defined) continue;
                const off = mem.readInt(u32, e[0..4], .little);
                if (off >= gt) continue;
                const name = mem.sliceTo(strs[off..gt], 0);
                if (name.len > 0) try out.append(ctx.arena, name);
            }
            return out.items;
        }
        p += size;
    }
    return &.{};
}

/// A macOS text stub's (.tbd) names: every `_`-word of its symbol lists
/// (an over-count is harmless here: it only says "defined").
fn tbdNames(ctx: *Ctx, path: []const u8) ![]const []const u8 {
    const text = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.arena, .limited(16 << 20)) catch return &.{};
    var out: std.ArrayList([]const u8) = .empty;
    var t = mem.tokenizeAny(u8, text, " \t\r\n,[]'\"");
    while (t.next()) |w| if (w.len > 1 and w[0] == '_') try out.append(ctx.arena, w);
    return out.items;
}

/// One pkg-config file of a zig-libs lib/pkgconfig: its module name, its
/// Libs' -l names and its Requires' module names, variables expanded.
const Pc = struct {
    module: []const u8,
    libs: []const []const u8,
    requires: []const []const u8,
    /// the lib/pkgconfig directory it is in
    dir: []const u8 = "",
};

/// The .pc files of every zig-libs lib/ of `dirs` (an -L list; `n`:
/// `needle`), in that order, each directory's in byte order: a module
/// is the first directory's that has it.
fn readPcDirs(ctx: *Ctx, dirs: Args, n: []const u8) ![]const Pc {
    var out: std.ArrayList(Pc) = .empty;
    for (dirs) |d| if (underDir(d, n)) try out.appendSlice(ctx.arena, try readPcDir(ctx, try ctx.fmt("{s}/pkgconfig", .{d})));
    return out.items;
}

/// Every <dir>/*.pc, parsed (`parsePc`); none when the directory is not
/// there.
fn readPcDir(ctx: *Ctx, dir_path: []const u8) ![]const Pc {
    var out: std.ArrayList(Pc) = .empty;
    var dir = Io.Dir.cwd().openDir(ctx.io, dir_path, .{ .iterate = true }) catch return out.items;
    defer dir.close(ctx.io);
    var it = dir.iterate();
    while (it.next(ctx.io) catch null) |e| {
        if (!mem.endsWith(u8, e.name, ".pc") or e.name.len == 3) continue;
        const p = try ctx.fmt("{s}/{s}", .{ dir_path, e.name });
        const text = Io.Dir.cwd().readFileAlloc(ctx.io, p, ctx.arena, .limited(1 << 20)) catch continue;
        try out.append(ctx.arena, try parsePc(ctx, try ctx.arena.dupe(u8, e.name[0 .. e.name.len - 3]), dir_path, text));
    }
    // a stable choice among owners (pcOwnerIn): byte order of the names
    mem.sort(Pc, out.items, {}, struct {
        fn lt(_: void, x: Pc, y: Pc) bool {
            return mem.lessThan(u8, x.module, y.module);
        }
    }.lt);
    return out.items;
}

/// A .pc file's Libs -l names and Requires modules, pkg-config's syntax:
/// `name=value` variables (${pcfiledir} predefined), `Key: value`
/// fields, `#` comments, ${var} expanded (nested, to a depth of 16).
/// Libs.private and Requires.private count too: libs' files have merged
/// them already, and a file that has not needs them for a static link.
fn parsePc(ctx: *Ctx, module: []const u8, pc_dir: []const u8, text: []const u8) !Pc {
    const a = ctx.arena;
    var vars: std.StringHashMapUnmanaged([]const u8) = .empty;
    try vars.put(a, "pcfiledir", pc_dir);
    var libs: std.ArrayList([]const u8) = .empty;
    var requires: std.ArrayList([]const u8) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = mem.trim(u8, if (mem.findScalar(u8, raw, '#')) |h| raw[0..h] else raw, " \t\r");
        if (line.len == 0) continue;
        var k: usize = 0;
        while (k < line.len and (std.ascii.isAlphanumeric(line[k]) or line[k] == '_' or line[k] == '.')) k += 1;
        const key = line[0..k];
        const rest = mem.trimStart(u8, line[k..], " \t");
        if (key.len == 0 or rest.len == 0) continue;
        const value = try expandPc(ctx, &vars, mem.trim(u8, rest[1..], " \t"), 0);
        if (rest[0] == '=') {
            try vars.put(a, key, value);
        } else if (rest[0] == ':') {
            if (mem.eql(u8, key, "Libs") or mem.eql(u8, key, "Libs.private")) {
                var t = mem.tokenizeAny(u8, value, " \t");
                while (t.next()) |w| if (cmdline.flagValue(w, "-l")) |l| try libs.append(a, l);
            } else if (mem.eql(u8, key, "Requires") or mem.eql(u8, key, "Requires.private")) {
                var t = mem.tokenizeAny(u8, value, " \t,");
                var skip = false;
                while (t.next()) |w| {
                    if (skip) {
                        skip = false;
                        continue;
                    }
                    if (w[0] == '=' or w[0] == '<' or w[0] == '>' or w[0] == '!') {
                        // `>= 1.4.0`; `>=1.4.0` carries its version
                        skip = mem.trimStart(u8, w, "=<>!").len == 0;
                        continue;
                    }
                    try requires.append(a, w);
                }
            }
        }
    }
    return .{ .module = module, .libs = libs.items, .requires = requires.items, .dir = pc_dir };
}

fn expandPc(ctx: *Ctx, vars: *std.StringHashMapUnmanaged([]const u8), s: []const u8, depth: u8) ![]const u8 {
    if (depth > 16 or mem.find(u8, s, "${") == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (i + 1 < s.len and s[i] == '$' and s[i + 1] == '{') {
            if (mem.findScalarPos(u8, s, i + 2, '}')) |end| {
                const v = vars.get(s[i + 2 .. end]) orelse "";
                try out.appendSlice(ctx.arena, try expandPc(ctx, vars, v, depth + 1));
                i = end + 1;
                continue;
            }
        }
        try out.append(ctx.arena, s[i]);
        i += 1;
    }
    return out.items;
}

/// The .pc of `lib_dir`/pkgconfig (the archive's own directory's) whose
/// own Libs name -l<name> first (libcurl.pc: -lcurl -lssh2 ...;
/// libpng16.pc and libpng.pc both -lpng16: the first in byte order).
/// null: none owns it.
fn pcOwnerIn(pcs: []const Pc, name: []const u8, lib_dir: []const u8) ?Pc {
    // several may: zig-icu's icu-coll.pc (-licui18n -licuuc
    // -licudata-coll, R's collation-only variant) and icu-i18n.pc
    // (-licui18n, Requires icu-uc: the full data); the one with the
    // fewest own libraries is the library's own .pc, never a variant
    // that swaps a library of its closure for another
    var best: ?Pc = null;
    for (pcs) |p| {
        if (!mem.startsWith(u8, p.dir, lib_dir) or !mem.eql(u8, p.dir[lib_dir.len..], "/pkgconfig")) continue;
        if (p.libs.len == 0 or !mem.eql(u8, p.libs[0], name)) continue;
        if (best == null or p.libs.len < best.?.libs.len) best = p;
    }
    return best;
}

/// `p`'s -l names, then its Requires' (depth first), each once.
fn pcLibs(ctx: *Ctx, pcs: []const Pc, p: Pc, out: *std.ArrayList([]const u8), visited: *std.StringHashMapUnmanaged(void)) !void {
    if ((try visited.getOrPut(ctx.arena, p.module)).found_existing) return;
    outer: for (p.libs) |l| {
        for (out.items) |o| if (mem.eql(u8, o, l)) continue :outer;
        try out.append(ctx.arena, l);
    }
    for (p.requires) |r| {
        for (pcs) |q| if (mem.eql(u8, q.module, r)) {
            try pcLibs(ctx, pcs, q, out, visited);
            break;
        };
    }
}

// --- archives --------------------------------------------------------------

const ar_magic = "!<arch>\n";
const thin_magic = "!<thin>\n";

/// The largest symbol table or string table read (bytes).
const max_table = 256 << 20;

pub const Table = struct {
    /// GNU's `/` (32-bit offsets), `/SYM64/`, or BSD's `__.SYMDEF*`
    /// (macOS; `__.SYMDEF_64`: bsd64); empty: the archive has none.
    kind: enum { gnu, gnu64, bsd, bsd64, none },
    bytes: []const u8,
};

/// An archive's symbol table, its first member: the names its members
/// define (not the ones they use). null: not an archive (or unreadable).
pub fn symbolTable(ctx: *Ctx, path: []const u8) ?Table {
    var file = Io.Dir.cwd().openFile(ctx.io, path, .{}) catch return null;
    defer file.close(ctx.io);
    var head: [68]u8 = undefined;
    const n = file.readPositionalAll(ctx.io, &head, 0) catch return null;
    if (n < 8 or !(mem.startsWith(u8, head[0..n], ar_magic) or mem.startsWith(u8, head[0..n], thin_magic))) return null;
    const none: Table = .{ .kind = .none, .bytes = "" };
    if (n < head.len) return none;
    const h = head[8..];
    if (!mem.eql(u8, h[58..60], "`\n")) return none;
    var len = std.fmt.parseInt(u64, mem.trim(u8, h[48..58], " "), 10) catch return none;
    var off: u64 = head.len;
    const name = h[0..16];
    var kind: @FieldType(Table, "kind") = undefined;
    if (mem.startsWith(u8, name, "/SYM64/")) {
        kind = .gnu64;
    } else if (mem.startsWith(u8, name, "/ ")) {
        kind = .gnu;
    } else if (mem.startsWith(u8, name, "__.SYMDEF")) {
        kind = if (mem.startsWith(u8, name, "__.SYMDEF_64")) .bsd64 else .bsd;
    } else if (mem.startsWith(u8, name, "#1/")) {
        // BSD's long name, at the start of the member's data
        const nl = std.fmt.parseInt(u64, mem.trim(u8, name[3..], " "), 10) catch return none;
        if (nl > len or nl > 64) return none;
        var nb: [64]u8 = undefined;
        const got = file.readPositionalAll(ctx.io, nb[0..nl], off) catch return none;
        if (!mem.startsWith(u8, nb[0..got], "__.SYMDEF")) return none;
        kind = if (mem.startsWith(u8, nb[0..got], "__.SYMDEF_64")) .bsd64 else .bsd;
        off += nl;
        len -= nl;
    } else return none;
    if (len > max_table) return none;
    const buf = ctx.arena.alloc(u8, len) catch return none;
    const got = file.readPositionalAll(ctx.io, buf, off) catch return none;
    return .{ .kind = kind, .bytes = buf[0..got] };
}

/// The names a symbol table lists: GNU's (linux's archives), or BSD's
/// (macOS's: `__.SYMDEF`, `__.SYMDEF SORTED`, ranlib entries of two u32,
/// or `__.SYMDEF_64` of two u64, little-endian, then the string table;
/// Mach-O names, `_` and the C name).
pub fn tableNames(ctx: *Ctx, t: Table) ![]const []const u8 {
    const w: usize = switch (t.kind) {
        .gnu => 4,
        .gnu64 => 8,
        .bsd => return bsdTableNames(ctx, t.bytes, 4),
        .bsd64 => return bsdTableNames(ctx, t.bytes, 8),
        .none => return &.{},
    };
    if (t.bytes.len < w) return &.{};
    const count: u64 = if (w == 4) mem.readInt(u32, t.bytes[0..4], .big) else mem.readInt(u64, t.bytes[0..8], .big);
    const start = std.math.add(u64, w, std.math.mul(u64, count, w) catch return &.{}) catch return &.{};
    if (start > t.bytes.len) return &.{};
    var out: std.ArrayList([]const u8) = .empty;
    var it = mem.splitScalar(u8, t.bytes[start..], 0);
    while (it.next()) |s| {
        if (out.items.len == count) break;
        if (s.len > 0) try out.append(ctx.arena, s);
    }
    return out.items;
}

fn bsdTableNames(ctx: *Ctx, b: []const u8, w: usize) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (b.len < w) return out.items;
    const rsize: u64 = if (w == 8) mem.readInt(u64, b[0..8], .little) else mem.readInt(u32, b[0..4], .little);
    if (rsize > b.len or w + rsize + w > b.len) return out.items;
    const r: usize = @intCast(rsize);
    const ssize: u64 = if (w == 8) mem.readInt(u64, b[w + r ..][0..8], .little) else mem.readInt(u32, b[w + r ..][0..4], .little);
    const strs = b[w + r + w ..];
    if (ssize > strs.len) return out.items;
    const st = strs[0..@intCast(ssize)];
    var i: usize = 0;
    while (i + 2 * w <= r) : (i += 2 * w) {
        const e = b[w + i ..];
        const strx: u64 = if (w == 8) mem.readInt(u64, e[0..8], .little) else mem.readInt(u32, e[0..4], .little);
        if (strx >= st.len) continue;
        const name = mem.sliceTo(st[@intCast(strx)..], 0);
        if (name.len > 0) try out.append(ctx.arena, name);
    }
    return out.items;
}

/// Whether a symbol name holding `what` is defined or used by an object
/// or an archive's members: the string table of each is searched (its
/// symbols' names, defined and undefined), not its code; 64-bit
/// little-endian ELF and Mach-O, an object on the command line too
/// (review 2 finding 6: duckdb's objects were read whole on every link,
/// and a "libiconv" in an object's data added the archive). Another file
/// (a source): its bytes. An archive's symbol table alone lists the
/// defined names only, which misses an archive over iconv (libxml2.a).
pub fn mentions(ctx: *Ctx, path: []const u8, what: []const u8) bool {
    var file = Io.Dir.cwd().openFile(ctx.io, path, .{}) catch return false;
    defer file.close(ctx.io);
    var head: [8]u8 = undefined;
    const n = file.readPositionalAll(ctx.io, &head, 0) catch return false;
    if (n == 8 and mem.eql(u8, &head, ar_magic)) {
        var it: Members = .{ .file = file };
        // the symbol table and GNU's long-name table have no object's magic
        while (it.next(ctx)) |m| if (memberMentions(ctx, file, m.off, m.len, what)) return true;
        return false;
    }
    // a thin archive's members are files of their own
    if (n == 8 and mem.eql(u8, &head, thin_magic)) return false;
    if (n >= 4 and (mem.startsWith(u8, &head, "\x7fELF") or mem.readInt(u32, head[0..4], .little) == 0xfeedfacf))
        return memberMentions(ctx, file, 0, std.math.maxInt(u64), what);
    return search(ctx, file, 0, std.math.maxInt(u64), what);
}

/// An archive member's data: its offset and length.
const Member = struct { off: u64, len: u64 };

/// A (non-thin) archive's members, in order, from the first after
/// `ar_magic`: the symbol table and GNU's long-name table too. A BSD
/// long name (`#1/<n>`) is skipped. Stops at the end or at a bad header.
const Members = struct {
    file: Io.File,
    off: u64 = ar_magic.len,

    fn next(it: *Members, ctx: *Ctx) ?Member {
        var hdr: [60]u8 = undefined;
        const n = it.file.readPositionalAll(ctx.io, &hdr, it.off) catch return null;
        if (n < hdr.len or !mem.eql(u8, hdr[58..60], "`\n")) return null;
        const size = std.fmt.parseInt(u64, mem.trim(u8, hdr[48..58], " "), 10) catch return null;
        var m: Member = .{ .off = it.off + hdr.len, .len = size };
        if (mem.startsWith(u8, &hdr, "#1/")) {
            const nl = std.fmt.parseInt(u64, mem.trim(u8, hdr[3..16], " "), 10) catch return null;
            if (nl > size) return null;
            m.off += nl;
            m.len -= nl;
        }
        it.off += hdr.len + size;
        it.off += it.off & 1;
        return m;
    }
};

/// An ELF64 (little-endian) or Mach-O 64 object at `base`: its symbol
/// string table holds `what`.
fn memberMentions(ctx: *Ctx, file: Io.File, base: u64, len: u64, what: []const u8) bool {
    var h: [64]u8 = undefined;
    const n = file.readPositionalAll(ctx.io, &h, base) catch return false;
    if (n < 32 or len < 32) return false;
    if (mem.startsWith(u8, &h, "\x7fELF")) {
        if (n < 64 or h[4] != 2 or h[5] != 1) return false;
        const shoff = mem.readInt(u64, h[0x28..0x30], .little);
        if (mem.readInt(u16, h[0x3a..0x3c], .little) != 64) return false;
        var count: u64 = mem.readInt(u16, h[0x3c..0x3e], .little);
        if (count == 0) {
            // extended numbering: the count in section 0's sh_size
            var s0: [64]u8 = undefined;
            if ((file.readPositionalAll(ctx.io, &s0, base + shoff) catch return false) < 64) return false;
            count = mem.readInt(u64, s0[0x20..0x28], .little);
        }
        if (count == 0 or count > 1 << 20) return false;
        const sh = ctx.arena.alloc(u8, count * 64) catch return false;
        if ((file.readPositionalAll(ctx.io, sh, base + shoff) catch return false) < sh.len) return false;
        var i: u64 = 0;
        while (i < count) : (i += 1) {
            const s = sh[i * 64 ..][0..64];
            if (mem.readInt(u32, s[4..8], .little) != 2) continue; // SHT_SYMTAB
            const link = mem.readInt(u32, s[0x28..0x2c], .little);
            if (link >= count) return false;
            const t = sh[link * 64 ..][0..64];
            return search(ctx, file, base + mem.readInt(u64, t[0x18..0x20], .little), mem.readInt(u64, t[0x20..0x28], .little), what);
        }
        return false;
    }
    if (mem.readInt(u32, h[0..4], .little) == 0xfeedfacf) {
        const ncmds = mem.readInt(u32, h[16..20], .little);
        var p: u64 = 32;
        for (0..ncmds) |_| {
            var c: [24]u8 = undefined;
            if ((file.readPositionalAll(ctx.io, &c, base + p) catch return false) < c.len) return false;
            const size = mem.readInt(u32, c[4..8], .little);
            if (size < 8) return false;
            if (mem.readInt(u32, c[0..4], .little) == 2) // LC_SYMTAB
                return search(ctx, file, base + mem.readInt(u32, c[16..20], .little), mem.readInt(u32, c[20..24], .little), what);
            p += size;
        }
    }
    return false;
}

/// `len` bytes of `file` from `off` (to its end at most) hold `what`.
fn search(ctx: *Ctx, file: Io.File, off: u64, len: u64, what: []const u8) bool {
    var buf: [1 << 16]u8 = undefined;
    var keep: usize = 0;
    var at = off;
    var left = len;
    while (left > 0) {
        const want: usize = @intCast(@min(buf.len - keep, left));
        const n = file.readPositionalAll(ctx.io, buf[keep..][0..want], at) catch return false;
        const have = keep + n;
        if (mem.find(u8, buf[0..have], what) != null) return true;
        if (n < want) return false;
        at += n;
        left -= n;
        keep = @min(what.len -| 1, have);
        mem.copyForwards(u8, buf[0..keep], buf[have - keep .. have]);
    }
    return false;
}

// --- zig-libs' symbols kept out of a package's exports ---------------------

/// A linux shared link that takes zig-libs archives (an -l bound to one,
/// one by path, the iconv archive `extra`): a version script, in rzig's
/// cache, that makes every name their symbol tables define local, so the
/// package exports none of them and calls its own copies. lld's
/// --exclude-libs would say it, but zig takes no such argument (zig 0.17.1,
/// both builds: "unsupported linker arg"). Without it libiconv_* and the
/// rest were default-visibility exports of each package (b16 T9 review
/// finding 4), and on linux a package's call bound the first definition
/// in the global scope: conda's libiconv.so.2, which libR loads.
/// Names the script lists that the link does not take are allowed
/// (-Wl,--undefined-version, compiler.zig). None when the caller has a
/// version script of its own (zig keeps only the last one; the caller's
/// decides the exports, R packages' with `local: *`), on a compile or a
/// -r link, or when the cache cannot be written (a warning).
pub fn hideScript(ctx: *Ctx, args: Args, extra: ?[]const u8) !?[]const u8 {
    if (ctx.target.os != .linux) return null;
    if (cmdline.compileOnly(args) or !cmdline.anyWord(args, "-shared") or cmdline.anyWord(args, "-r")) return null;
    // the caller's, in a response file too (rustc's cdylib links)
    if (cmdline.anyContains(response_file.expand(ctx, args) catch args, "-version-script")) return null;
    const n = (try needle(ctx)) orelse return null;
    var archives: std.ArrayList([]const u8) = .empty;
    for (try linked(ctx, args)) |f| if (mem.endsWith(u8, f, ".a") and underDir(f, n)) try archives.append(ctx.arena, f);
    if (extra) |e| try archives.append(ctx.arena, e);
    if (archives.items.len == 0) return null;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    for (archives.items) |f| {
        const t = symbolTable(ctx, f) orelse continue;
        for (try tableNames(ctx, t)) |s| {
            if ((try seen.getOrPut(ctx.arena, s)).found_existing) continue;
            try names.append(ctx.arena, s);
        }
    }
    if (names.items.len == 0) return null;
    mem.sortUnstable([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return mem.order(u8, x, y) == .lt;
        }
    }.lt);
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(ctx.arena, "/* rzig: zig-libs archives' symbols, not exported (b16 T9) */\n{\n  local:\n");
    for (names.items) |s| {
        // quoted: an exact name, not a pattern
        try text.appendSlice(ctx.arena, try ctx.fmt("    \"{s}\";\n", .{s}));
    }
    try text.appendSlice(ctx.arena, "};\n");
    var digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(text.items, &digest, .{});
    const key = cache.hexKey(digest);
    const root = cache.root(ctx) catch |err| {
        ctx.warn("warning: cannot write the zig-libs version script ({t}): this library exports their symbols", .{err});
        return null;
    };
    const dir = try ctx.fmt("{s}/version-script-{s}", .{ root, &key });
    const path = try ctx.fmt("{s}/zig-libs.map", .{dir});
    if (ctx.isFile(path)) return path;
    const cwd = Io.Dir.cwd();
    const tmp = try cache.tempName(ctx, path, "");
    write: {
        cwd.createDirPath(ctx.io, dir) catch |err| break :write ctx.warn("warning: cannot make {s} ({t}): this library exports zig-libs' symbols", .{ dir, err });
        cwd.writeFile(ctx.io, .{ .sub_path = tmp, .data = text.items }) catch |err| break :write ctx.warn("warning: cannot write {s} ({t}): this library exports zig-libs' symbols", .{ tmp, err });
        Io.Dir.rename(cwd, tmp, cwd, path, ctx.io) catch |err| break :write ctx.warn("warning: cannot write {s} ({t}): this library exports zig-libs' symbols", .{ path, err });
        return path;
    }
    return null;
}

// --- macOS: a package's exports less zig-libs' -------------------------------

/// macOS shared links (wave 17, M3 b): the names to cut from the image's
/// exports after the link, as linux's hideScript keeps them local: the
/// names the symbol tables of the zig-libs archives on the line define
/// (by path, as rzig adds them, or bound by an -l; C names: a BSD table's
/// Mach-O names less their `_`), and zig's libc++ patterns
/// (macho_exports.libcxx_patterns). A package then exports only its own
/// names (R_init_<pkg>, its .Call/.C entry points: every name no zig-libs
/// archive defines). null: no zig-libs archive on the line, a compile,
/// no shared link (-dynamiclib, -bundle, -shared), another OS. The caller
/// skips it under R_ZIG_ENV_LIBS.
pub fn machoDropList(ctx: *Ctx, words: Args) !?[]const []const u8 {
    if (ctx.target.os != .macos) return null;
    const args = response_file.expand(ctx, words) catch words;
    if (cmdline.compileOnly(args) or !sharedLink(ctx, args)) return null;
    const n = (try needle(ctx)) orelse return null;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    var any = false;
    for (try linked(ctx, args)) |f| {
        if (!mem.endsWith(u8, f, ".a") or !underDir(f, n)) continue;
        any = true;
        const t = symbolTable(ctx, f) orelse continue;
        for (try tableNames(ctx, t)) |x| {
            const c = if (x.len > 1 and x[0] == '_') x[1..] else x;
            if ((try seen.getOrPut(ctx.arena, c)).found_existing) continue;
            try names.append(ctx.arena, c);
        }
    }
    if (!any) return null;
    try names.appendSlice(ctx.arena, &macho_exports.libcxx_patterns);
    return names.items;
}

/// After a macOS link that exited 0 (main.zig): `out`'s exports less
/// `drop` (machoDropList), by macho_exports.drop: the export trie and the
/// symbol table cut in place in a copy, an ad-hoc signature re-hashed,
/// the copy renamed over `out` (a new file: the kernel caches a signed
/// image's pages by file). 1 when the image cannot be cut (the output
/// removed, why on stderr), else 0; an output that is not there or no
/// 64-bit Mach-O dylib or bundle (a -r object) is left alone.
pub fn hideMachoExports(ctx: *Ctx, out: []const u8, drop: []const []const u8, trace: bool) u8 {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = Io.Dir.cwd();
    const data = cwd.readFileAlloc(ctx.io, out, a, .unlimited) catch return 0;
    const r = macho_exports.drop(a, data, drop) catch |err| switch (err) {
        error.NotMachO64, error.NotDylib => return 0,
        else => {
            ctx.warn("error: {s}: cannot cut the zig-libs archives' names from its exports ({t}); removed", .{ out, err });
            cwd.deleteFile(ctx.io, out) catch {};
            return 1;
        },
    };
    if (r.kept == r.exported) return 0;
    const tmp = cache.tempName(ctx, out, ".rzig-cut") catch return 1;
    write: {
        // rzig runs this on macOS only (an image it links there), but it
        // is compiled for every host: zig 0.17.1's Windows Permissions
        // has no fromMode (fsops.zig's userWritable)
        const written = if (builtin.os.tag == .windows)
            cwd.writeFile(ctx.io, .{ .sub_path = tmp, .data = data })
        else
            cwd.writeFile(ctx.io, .{ .sub_path = tmp, .data = data, .flags = .{ .permissions = .fromMode(0o755) } });
        written catch |err| break :write ctx.warn("error: cannot write {s} ({t})", .{ tmp, err });
        Io.Dir.rename(cwd, tmp, cwd, out, ctx.io) catch |err| break :write ctx.warn("error: cannot rename {s} to {s} ({t})", .{ tmp, out, err });
        if (trace) ctx.warn("note: {s}: {d} of {d} exports kept; the zig-libs archives' and libc++'s names are no longer exported", .{ out, r.kept, r.exported });
        return 0;
    }
    cwd.deleteFile(ctx.io, tmp) catch {};
    return 1;
}

// --- a library built with gcc's libstdc++ ----------------------------------

/// What `libstdcxxLibrary` found: the library, and the C++ namespace,
/// class or function of it the link's code uses (`cxxScope`, without its
/// length).
pub const CxxUse = struct { library: []const u8, scope: []const u8 };

/// linux, zig's libc++ (envlibs.libcxx), a shared link: the first library
/// it takes that was built with gcc's libstdc++ and whose C++ API the
/// link's own code uses. Built with libstdc++: a shared library whose
/// version needs name libstdc++.so (GLIBCXX_*, CXXABI_*), as every
/// conda-forge and distribution C++ library has, or an archive outside
/// zig-libs whose symbol table has libstdc++'s std::__cxx11 names (V8's
/// downloaded libv8_monolith.a). Its C++ API used: a C++ name its .dynsym
/// (an archive: its symbol table) defines and an undefined C++ name of
/// the link's objects and other archives (not shared libraries, not
/// zig-libs') have the same first component (`cxxScope`: icu_78,
/// OGRGeometryFactory, v8), as names of the two runtimes differ in their
/// std types (std::__1 against std:: or std::__cxx11). Such a link mixes
/// runtimes: the package fails at load (sf over GDAL, magick, protolite;
/// b16 T9 leg 3) or at the link (V8). A library used through its C API
/// alone (xml2 and igraph over the env's libicuuc.so, through libxml2's
/// .pc file) is no such link: review 2 finding 1, whose hint fired there
/// and on V8's configure executables. Headers, tables and string tables
/// only; null: none, an executable, a compile.
pub fn libstdcxxLibrary(ctx: *Ctx, given: Args) !?CxxUse {
    const all = try libstdcxxLibraries(ctx, given);
    return if (all.len == 0) null else all[0];
}

/// Every library `libstdcxxLibrary` would name, in the link's order, each
/// with the first scope of it the link's code uses: a link can use
/// several (terra: GDAL and TBB), and naming the first alone hid GDAL
/// behind TBB (b17; the just-works lane's F73).
pub fn libstdcxxLibraries(ctx: *Ctx, given: Args) ![]const CxxUse {
    const none: []const CxxUse = &.{};
    const args = response_file.expand(ctx, given) catch given;
    if (cmdline.compileOnly(args) or !cmdline.anyWord(args, "-shared")) return none;
    const n = try needle(ctx);
    const files = try linked(ctx, args);
    var built: std.ArrayList([]const u8) = .empty;
    each_file: for (files) |f| {
        // a library the link names twice is one library
        for (built.items) |b| if (mem.eql(u8, b, f)) continue :each_file;
        if (isShared(f)) {
            if (needsLibstdcxx(ctx, f)) try built.append(ctx.arena, f);
        } else if (mem.endsWith(u8, f, ".a") and !(if (n) |x| underDir(f, x) else false)) {
            const t = symbolTable(ctx, f) orelse continue;
            if (mem.find(u8, t.bytes, "B5cxx11") != null) try built.append(ctx.arena, f);
        }
    }
    if (built.items.len == 0) return none;
    // the C++ scopes the link's code uses: its objects' and its other
    // archives' undefined C++ names
    var used: std.StringHashMapUnmanaged(void) = .empty;
    each: for (files) |f| {
        if (isShared(f) or (if (n) |x| underDir(f, x) else false)) continue;
        for (built.items) |b| if (mem.eql(u8, b, f)) continue :each;
        var file = Io.Dir.cwd().openFile(ctx.io, f, .{}) catch continue;
        defer file.close(ctx.io);
        var head: [8]u8 = undefined;
        const got = file.readPositionalAll(ctx.io, &head, 0) catch continue;
        if (got == 8 and mem.eql(u8, &head, ar_magic)) {
            var it: Members = .{ .file = file };
            while (it.next(ctx)) |m| try addScopes(ctx, &used, try elfCxxNames(ctx, file, m.off, sht_symtab, false));
        } else try addScopes(ctx, &used, try elfCxxNames(ctx, file, 0, sht_symtab, false));
    }
    if (used.count() == 0) return none;
    var found: std.ArrayList(CxxUse) = .empty;
    each_built: for (built.items) |b| {
        const defined: []const []const u8 = if (isShared(b)) blk: {
            var file = Io.Dir.cwd().openFile(ctx.io, b, .{}) catch continue;
            defer file.close(ctx.io);
            break :blk try elfCxxNames(ctx, file, 0, sht_dynsym, true);
        } else try tableNames(ctx, symbolTable(ctx, b) orelse continue);
        for (defined) |d| {
            const sc = cxxScope(d) orelse continue;
            if (used.contains(sc)) {
                try found.append(ctx.arena, .{ .library = b, .scope = mem.trimStart(u8, sc, "0123456789") });
                continue :each_built;
            }
        }
    }
    return found.items;
}

fn addScopes(ctx: *Ctx, set: *std.StringHashMapUnmanaged(void), names: []const []const u8) !void {
    for (names) |x| if (cxxScope(x)) |sc| try set.put(ctx.arena, sc, {});
}

/// The first component of an Itanium-mangled C++ name, with its length:
/// the outermost namespace or class of a nested name (`_ZN6icu_7813Unicode
/// String8fromUTF8...`, `_ZNK2v85Value...`: "6icu_78", "2v8"), or a free
/// function's name (`_Z14CPLGetPathSafePKc...`: "14CPLGetPathSafe").
/// null for std's (St and the other substitutions, which differ between
/// libc++ and libstdc++ by design), the special names (vtables, typeinfo,
/// guard variables, thunks: _ZT, _ZGV) and operators (new, delete: _Znw,
/// _ZdlPv): none of them is a library's own API.
pub fn cxxScope(name: []const u8) ?[]const u8 {
    if (!mem.startsWith(u8, name, "_Z")) return null;
    var s = name[2..];
    if (s.len > 0 and s[0] == 'N') {
        s = s[1..];
        // the member function's qualifiers: restrict, volatile, const, & and &&
        while (s.len > 0 and mem.findScalar(u8, "rVKRO", s[0]) != null) s = s[1..];
    }
    var i: usize = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
    if (i == 0) return null;
    const len = std.fmt.parseInt(usize, s[0..i], 10) catch return null;
    if (len == 0 or len > s.len - i) return null;
    return s[0 .. i + len];
}

const sht_symtab = 2;
const sht_dynsym = 11;

/// The C++ (_Z) names of the symbol table of type `sh_type` (`sht_symtab`,
/// `sht_dynsym`) of a 64-bit little-endian ELF file at `base` (a file, an
/// archive member): the global and weak ones it defines (`defined`), else
/// the ones it uses and does not define. None: another file, no such
/// table, a table larger than `max_table`.
fn elfCxxNames(ctx: *Ctx, file: Io.File, base: u64, sh_type: u32, defined: bool) ![]const []const u8 {
    return elfNames(ctx, file, base, sh_type, defined, true);
}

/// The global (and weak) names of an ELF object's (or shared library's)
/// symbol table of type `sh_type`, defined or undefined ones; C++ names
/// only when `cxx_only`. 64-bit little-endian ELF only: none otherwise.
fn elfNames(ctx: *Ctx, file: Io.File, base: u64, sh_type: u32, defined: bool, cxx_only: bool) ![]const []const u8 {
    var h: [64]u8 = undefined;
    if ((file.readPositionalAll(ctx.io, &h, base) catch return &.{}) < h.len) return &.{};
    if (!mem.startsWith(u8, &h, "\x7fELF") or h[4] != 2 or h[5] != 1) return &.{};
    const shoff = mem.readInt(u64, h[0x28..0x30], .little);
    if (mem.readInt(u16, h[0x3a..0x3c], .little) != 64) return &.{};
    const count: u64 = mem.readInt(u16, h[0x3c..0x3e], .little);
    // extended numbering (count 0): none; such objects have no C++ API use
    // worth a hint that the others of the link would not show
    if (count == 0 or shoff == 0) return &.{};
    const sh = try ctx.arena.alloc(u8, count * 64);
    if ((file.readPositionalAll(ctx.io, sh, base + shoff) catch return &.{}) < sh.len) return &.{};
    var i: u64 = 0;
    while (i < count) : (i += 1) {
        const s = sh[i * 64 ..][0..64];
        if (mem.readInt(u32, s[4..8], .little) != sh_type) continue;
        const link = mem.readInt(u32, s[0x28..0x2c], .little);
        if (link >= count) return &.{};
        const t = sh[link * 64 ..][0..64];
        const sym_len = mem.readInt(u64, s[0x20..0x28], .little);
        const str_len = mem.readInt(u64, t[0x20..0x28], .little);
        if (sym_len > max_table or str_len > max_table) return &.{};
        const syms = try ctx.arena.alloc(u8, sym_len);
        const strs = try ctx.arena.alloc(u8, str_len);
        const gs = file.readPositionalAll(ctx.io, syms, base + mem.readInt(u64, s[0x18..0x20], .little)) catch return &.{};
        const gt = file.readPositionalAll(ctx.io, strs, base + mem.readInt(u64, t[0x18..0x20], .little)) catch return &.{};
        var out: std.ArrayList([]const u8) = .empty;
        // Elf64_Sym: st_name (u32), st_info, st_other, st_shndx (u16), ...
        var at: usize = 24;
        while (at + 24 <= gs) : (at += 24) {
            const e = syms[at..][0..24];
            if (e[4] >> 4 == 0) continue; // STB_LOCAL
            if ((mem.readInt(u16, e[6..8], .little) != 0) != defined) continue;
            const off = mem.readInt(u32, e[0..4], .little);
            if (off >= gt) continue;
            const name = mem.sliceTo(strs[off..gt], 0);
            if (name.len > 0 and (!cxx_only or mem.startsWith(u8, name, "_Z"))) try out.append(ctx.arena, name);
        }
        return out.items;
    }
    return &.{};
}

fn isShared(f: []const u8) bool {
    const base = cmdline.baseName(f);
    return mem.endsWith(u8, base, ".so") or mem.find(u8, base, ".so.") != null or
        mem.endsWith(u8, base, ".dylib") or mem.endsWith(u8, base, ".tbd");
}

/// A 64-bit little-endian ELF shared library whose SHT_GNU_verneed
/// section names a libstdc++.so file (a linker script, as libc.so is, or
/// an unreadable file: no).
pub fn needsLibstdcxx(ctx: *Ctx, path: []const u8) bool {
    var file = Io.Dir.cwd().openFile(ctx.io, path, .{}) catch return false;
    defer file.close(ctx.io);
    var h: [64]u8 = undefined;
    if ((file.readPositionalAll(ctx.io, &h, 0) catch return false) < h.len) return false;
    if (!mem.startsWith(u8, &h, "\x7fELF") or h[4] != 2 or h[5] != 1) return false;
    if (mem.readInt(u16, h[0x10..0x12], .little) != 3) return false; // ET_DYN
    const shoff = mem.readInt(u64, h[0x28..0x30], .little);
    if (mem.readInt(u16, h[0x3a..0x3c], .little) != 64) return false;
    const count: u64 = mem.readInt(u16, h[0x3c..0x3e], .little);
    if (count == 0 or shoff == 0) return false;
    const sh = ctx.arena.alloc(u8, count * 64) catch return false;
    if ((file.readPositionalAll(ctx.io, sh, shoff) catch return false) < sh.len) return false;
    var i: u64 = 0;
    while (i < count) : (i += 1) {
        const s = sh[i * 64 ..][0..64];
        if (mem.readInt(u32, s[4..8], .little) != 0x6ffffffe) continue; // SHT_GNU_verneed
        const link = mem.readInt(u32, s[0x28..0x2c], .little);
        if (link >= count) return false;
        const strtab = mem.readInt(u64, sh[link * 64 ..][0x18..0x20], .little);
        var at = mem.readInt(u64, s[0x18..0x20], .little);
        // Elf64_Verneed: vn_version, vn_cnt (u16), vn_file, vn_aux,
        // vn_next (u32): each needed file once
        for (0..@as(usize, mem.readInt(u32, s[0x2c..0x30], .little))) |_| {
            var vn: [16]u8 = undefined;
            if ((file.readPositionalAll(ctx.io, &vn, at) catch return false) < vn.len) return false;
            var name: [16]u8 = undefined;
            const got = file.readPositionalAll(ctx.io, &name, strtab + mem.readInt(u32, vn[4..8], .little)) catch return false;
            if (mem.startsWith(u8, name[0..got], "libstdc++.so")) return true;
            const next = mem.readInt(u32, vn[12..16], .little);
            if (next == 0) break;
            at += next;
        }
        return false;
    }
    return false;
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

/// A minimal ELF64 relocatable object: a symbol string table holding
/// `strings` (section 1, SHT_SYMTAB, links section 2, SHT_STRTAB).
pub fn testObject(a: mem.Allocator, strings: []const u8) ![]u8 {
    const shoff = 64;
    const strtab_off = shoff + 3 * 64;
    var b = try a.alloc(u8, strtab_off + strings.len);
    @memset(b, 0);
    @memcpy(b[0..4], "\x7fELF");
    b[4] = 2;
    b[5] = 1;
    mem.writeInt(u16, b[0x10..0x12], 1, .little);
    mem.writeInt(u64, b[0x28..0x30], shoff, .little);
    mem.writeInt(u16, b[0x3a..0x3c], 64, .little);
    mem.writeInt(u16, b[0x3c..0x3e], 3, .little);
    const sym = b[shoff + 64 ..][0..64];
    mem.writeInt(u32, sym[4..8], 2, .little);
    mem.writeInt(u32, sym[0x28..0x2c], 2, .little);
    const str = b[shoff + 128 ..][0..64];
    mem.writeInt(u32, str[4..8], 3, .little);
    mem.writeInt(u64, str[0x18..0x20], strtab_off, .little);
    mem.writeInt(u64, str[0x20..0x28], strings.len, .little);
    @memcpy(b[strtab_off..], strings);
    return b;
}

/// A symbol of `testElf`: global, a function; defined in a section, or
/// undefined.
pub const TestSym = struct { name: []const u8, defined: bool };

/// A minimal ELF64 file of type `e_type` (1 an object, 3 a shared
/// library): section 1 a symbol table of `sh_type` (`sht_symtab`,
/// `sht_dynsym`) holding `syms`, section 2 its string table (which starts
/// "\x00libc.so.6\x00libstdc++.so.6\x00"), and, unless `libstdcxx` is
/// null, section 3 the version needs (SHT_GNU_verneed): libc.so.6, then
/// libstdc++.so.6 when `libstdcxx`, else libc.so.6 again.
pub fn testElf(a: mem.Allocator, e_type: u16, sh_type: u32, syms: []const TestSym, libstdcxx: ?bool) ![]u8 {
    var strs: std.ArrayList(u8) = .empty;
    try strs.appendSlice(a, "\x00libc.so.6\x00libstdc++.so.6\x00");
    const offs = try a.alloc(u32, syms.len);
    for (syms, 0..) |x, i| {
        offs[i] = @intCast(strs.items.len);
        try strs.appendSlice(a, x.name);
        try strs.append(a, 0);
    }
    const nsec: u16 = if (libstdcxx != null) 4 else 3;
    const shoff: u64 = 64;
    const str_off = shoff + @as(u64, nsec) * 64;
    const sym_off = str_off + strs.items.len;
    const sym_len = (syms.len + 1) * 24;
    const vn_off = sym_off + sym_len;
    const b = try a.alloc(u8, vn_off + if (libstdcxx != null) @as(usize, 32) else 0);
    @memset(b, 0);
    @memcpy(b[0..4], "\x7fELF");
    b[4] = 2;
    b[5] = 1;
    mem.writeInt(u16, b[0x10..0x12], e_type, .little);
    mem.writeInt(u64, b[0x28..0x30], shoff, .little);
    mem.writeInt(u16, b[0x3a..0x3c], 64, .little);
    mem.writeInt(u16, b[0x3c..0x3e], nsec, .little);
    const sym = b[shoff + 64 ..][0..64];
    mem.writeInt(u32, sym[4..8], sh_type, .little);
    mem.writeInt(u64, sym[0x18..0x20], sym_off, .little);
    mem.writeInt(u64, sym[0x20..0x28], sym_len, .little);
    mem.writeInt(u32, sym[0x28..0x2c], 2, .little);
    mem.writeInt(u64, sym[0x38..0x40], 24, .little);
    const str = b[shoff + 128 ..][0..64];
    mem.writeInt(u32, str[4..8], 3, .little);
    mem.writeInt(u64, str[0x18..0x20], str_off, .little);
    mem.writeInt(u64, str[0x20..0x28], strs.items.len, .little);
    @memcpy(b[str_off..][0..strs.items.len], strs.items);
    for (syms, 0..) |x, i| {
        const e = b[sym_off + (i + 1) * 24 ..][0..24];
        mem.writeInt(u32, e[0..4], offs[i], .little);
        e[4] = 0x12; // STB_GLOBAL, STT_FUNC
        mem.writeInt(u16, e[6..8], if (x.defined) 1 else 0, .little);
    }
    if (libstdcxx) |l| {
        const v = b[shoff + 192 ..][0..64];
        mem.writeInt(u32, v[4..8], 0x6ffffffe, .little);
        mem.writeInt(u64, v[0x18..0x20], vn_off, .little);
        mem.writeInt(u32, v[0x28..0x2c], 2, .little);
        mem.writeInt(u32, v[0x2c..0x30], 2, .little);
        const vn = b[vn_off..][0..32];
        mem.writeInt(u32, vn[4..8], 1, .little); // libc.so.6
        mem.writeInt(u32, vn[12..16], 16, .little);
        mem.writeInt(u32, vn[16 + 4 ..][0..4], if (l) 11 else 1, .little);
    }
    return b;
}

/// A minimal ELF64 shared library with no symbols whose version needs
/// name libc.so.6 and, when `libstdcxx`, libstdc++.so.6 (`testElf`).
pub fn testShared(a: mem.Allocator, libstdcxx: bool) ![]u8 {
    return testElf(a, 3, sht_dynsym, &.{}, libstdcxx);
}

/// A GNU archive: a `/` symbol table listing `defined`, then `members`.
pub fn testArchive(a: mem.Allocator, defined: []const []const u8, members: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, ar_magic);
    var table: std.ArrayList(u8) = .empty;
    var cnt: [4]u8 = undefined;
    mem.writeInt(u32, &cnt, @intCast(defined.len), .big);
    try table.appendSlice(a, &cnt);
    for (defined) |_| try table.appendSlice(a, &[_]u8{ 0, 0, 0, 0 });
    for (defined) |d| {
        try table.appendSlice(a, d);
        try table.append(a, 0);
    }
    const parts = try mem.concat(a, []const u8, &[_][]const []const u8{ &[_][]const u8{table.items}, members });
    for (parts, 0..) |p, i| {
        const name = if (i == 0) "/" else "m.o/";
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s: <16}{s: <12}{s: <6}{s: <6}{s: <8}{d: <10}`\n", .{ name, "0", "0", "0", "644", p.len }));
        try out.appendSlice(a, p);
        if (p.len & 1 == 1) try out.append(a, '\n');
    }
    return out.items;
}

test "mentions: an object's string table, an archive's members' string tables (defined and undefined names), not its symbol table alone" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const a = f.ctx.arena;
    const uses = try testObject(a, "\x00xmlInit\x00libiconv_open\x00");
    const plain = try testObject(a, "\x00xmlInit\x00");
    try f.write("libxml2.a", try testArchive(a, &.{"xmlInit"}, &.{ plain, uses }), .default_file);
    try f.write("plain.a", try testArchive(a, &.{"xmlInit"}, &.{plain}), .default_file);
    try f.write("defines.a", try testArchive(a, &.{"libiconv_open"}, &.{try testObject(a, "\x00libiconv_open\x00")}), .default_file);
    // the needle in code bytes outside a string table: no
    var code = try a.dupe(u8, plain);
    code = try mem.concat(a, u8, &[_][]const u8{ code, "libiconv_open" });
    try f.write("code.a", try testArchive(a, &.{"x"}, &.{code}), .default_file);
    try f.write("a.o", uses, .default_file);
    // an object's code or data bytes: no (review 2 finding 6)
    try f.write("code.o", code, .default_file);
    try f.write("c.c", "#include <iconv.h>\n", .default_file);
    try testing.expect(mentions(&f.ctx, f.path("libxml2.a"), "libiconv"));
    try testing.expect(!mentions(&f.ctx, f.path("plain.a"), "libiconv"));
    try testing.expect(mentions(&f.ctx, f.path("defines.a"), "libiconv"));
    try testing.expect(!mentions(&f.ctx, f.path("code.a"), "libiconv"));
    try testing.expect(mentions(&f.ctx, f.path("a.o"), "libiconv"));
    try testing.expect(!mentions(&f.ctx, f.path("code.o"), "libiconv"));
    try testing.expect(mentions(&f.ctx, f.path("c.c"), "iconv"));
    try testing.expect(!mentions(&f.ctx, f.path("missing.a"), "iconv"));
    // the symbol table: defined names only
    const t = symbolTable(&f.ctx, f.path("libxml2.a")).?;
    try testing.expectEqual(.gnu, t.kind);
    const names = try tableNames(&f.ctx, t);
    try testing.expectEqual(1, names.len);
    try testing.expectEqualStrings("xmlInit", names[0]);
    try testing.expect(symbolTable(&f.ctx, f.path("a.o")) == null);
}

test "hideScript: zig-libs archives' defined names local, once, sorted, in the cache; not with the caller's version script, a compile, an executable" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const a = c.arena;
    try f.env.put("XDG_CACHE_HOME", f.path("cache"));
    const zrel = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.linux, c.target.arch).?});
    const zl = f.path(zrel);
    const z = try testObject(a, "\x00deflate\x00");
    try f.write(f.fmt("{s}/libz.a", .{zrel}), try testArchive(a, &.{ "inflate", "deflate", "_ZNSt3__14cout" }, &.{z}), .default_file);
    try f.write(f.fmt("{s}/libiconv.a", .{zrel}), try testArchive(a, &.{ "libiconv_open", "deflate" }, &.{z}), .default_file);
    try f.write("own/libz.a", try testArchive(a, &.{"own_fn"}, &.{z}), .default_file);
    const link: Args = &.{ "-shared", "-o", "p.so", "p.o", f.fmt("-L{s}", .{zl}), "-lz", "-lm" };
    const p = (try hideScript(c, link, f.fmt("{s}/libiconv.a", .{zl}))).?;
    const text = try Io.Dir.cwd().readFileAlloc(c.io, p, a, .limited(4096));
    try testing.expectEqualStrings(
        \\/* rzig: zig-libs archives' symbols, not exported (b16 T9) */
        \\{
        \\  local:
        \\    "_ZNSt3__14cout";
        \\    "deflate";
        \\    "inflate";
        \\    "libiconv_open";
        \\};
        \\
    , text);
    try testing.expect(mem.startsWith(u8, p, f.path("cache/r-zig/version-script-")));
    // the same names: the same file
    try testing.expectEqualStrings(p, (try hideScript(c, link, f.fmt("{s}/libiconv.a", .{zl}))).?);
    // an archive outside zig-libs: not hidden
    try testing.expect((try hideScript(c, &.{ "-shared", "-o", "p.so", "p.o", f.fmt("-L{s}", .{f.path("own")}), "-lz" }, null)) == null);
    // the caller's version script in a response file (rustc's)
    try f.write("link.rsp", "-Wl,--version-script=own.map\n", .default_file);
    for ([_]Args{
        &.{ "-shared", "-o", "p.so", "p.o", f.fmt("-L{s}", .{zl}), "-lz", "-Wl,--version-script=own.map" },
        &.{ "-shared", "-o", "p.so", "p.o", f.fmt("-L{s}", .{zl}), "-lz", f.fmt("@{s}", .{f.path("link.rsp")}) },
        &.{ "-c", "p.c", f.fmt("-L{s}", .{zl}), "-lz" },
        &.{ "-o", "prog", "p.o", f.fmt("-L{s}", .{zl}), "-lz" },
        &.{ "-r", "-shared", "-o", "x.o", "p.o", f.fmt("-L{s}", .{zl}), "-lz" },
    }) |x| try testing.expect((try hideScript(c, x, null)) == null);
    c.native(.macos);
    try testing.expect((try hideScript(c, link, null)) == null);
}

test "libstdcxxLibrary: a libstdc++ library (version needs; an archive with std::__cxx11 names outside zig-libs) whose C++ API the link's objects use; not a C API alone, not std's names, not an executable, not libR, not zig-libs (review 2 finding 1)" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const a = c.arena;
    const dyn = sht_dynsym;
    // GDAL's C++ API: its forceTo with libstdc++'s std::unique_ptr
    try f.write("env/lib/libgdal.so", try testElf(a, 3, dyn, &.{
        .{ .name = "GDALOpen", .defined = true },
        .{ .name = "_ZN18OGRGeometryFactory7forceToESt10unique_ptrI11OGRGeometrySt14default_deleteIS1_EE18OGRwkbGeometryTypePKPKcPKv", .defined = true },
        .{ .name = "_ZNSt6vectorIiSaIiEE9push_backERKi", .defined = true },
    }, true), .default_file);
    // a libstdc++ build used through its C API: ICU's u_* functions, a
    // std instantiation and operator new of its own
    try f.write("env/lib/libicuuc.so", try testElf(a, 3, dyn, &.{
        .{ .name = "u_isupper_78", .defined = true },
        .{ .name = "_ZNSt6vectorIiSaIiEE9push_backERKi", .defined = true },
        .{ .name = "_Znwm", .defined = true },
        .{ .name = "_ZN6icu_7813UnicodeString8fromUTF8ENS_11StringPieceE", .defined = true },
    }, true), .default_file);
    try f.write("env/lib/libcurl.so", try testShared(a, false), .default_file);
    try f.write("env/lib/libR.so", try testElf(a, 3, dyn, &.{.{ .name = "_ZN6icu_784Rtest", .defined = true }}, true), .default_file);
    try f.write("v8/libv8_monolith.a", try testArchive(a, &.{ "_ZN2v86String4NameB5cxx11Ev", "_ZN2v87Isolate3NewERKNS0_12CreateParamsE" }, &.{}), .default_file);
    const zl = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.linux, c.target.arch).?});
    try f.write(f.fmt("{s}/libicuuc.a", .{zl}), try testArchive(a, &.{"_ZN6icu_787UnicodeB5cxx11Ev"}, &.{}), .default_file);
    const obj = struct {
        fn of(fx: *testutil.Fixture, name: []const u8, used: []const []const u8) ![]const u8 {
            var syms: std.ArrayList(TestSym) = .empty;
            try syms.append(fx.ctx.arena, .{ .name = "R_init_p", .defined = true });
            for (used) |u| try syms.append(fx.ctx.arena, .{ .name = u, .defined = false });
            try fx.write(name, try testElf(fx.ctx.arena, 1, sht_symtab, syms.items, null), .default_file);
            return fx.path(name);
        }
    }.of;
    // libc++'s names: std::__1 in the signature, std's own, new, Rcpp's
    const cxx_c = try obj(&f, "capi.o", &.{
        "u_isupper_78",
        "GDALOpen",
        "_ZNSt3__16vectorIiNS_9allocatorIiEEE9push_backERKi",
        "_Znwm",
        "_ZN4Rcpp4stopERKNSt3__112basic_stringIcNS0_11char_traitsIcEENS0_9allocatorIcEEEE",
    });
    const cxx_gdal = try obj(&f, "ogr.o", &.{"_ZN18OGRGeometryFactory7forceToENSt3__110unique_ptrI11OGRGeometryNS0_14default_deleteIS2_EEEE18OGRwkbGeometryTypePKPKcPKv"});
    const cxx_v8 = try obj(&f, "v8.o", &.{"_ZN2v87Isolate3NewERKNS0_12CreateParamsE"});
    const cxx_icu = try obj(&f, "icu.o", &.{"_ZNK6icu_7813UnicodeString12toUTF8StringERNSt3__112basic_stringIcNS1_11char_traitsIcEENS1_9allocatorIcEEEE"});
    const l = f.fmt("-L{s}", .{f.path("env/lib")});
    // the C API alone (xml2, igraph over the env's libicuuc.so): none
    try testing.expect((try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_c, l, "-lcurl", "-licuuc", "-lgdal" })) == null);
    // the C++ API: the library and the scope
    const hit = (try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_c, cxx_gdal, l, "-lcurl", "-licuuc", "-lgdal" })).?;
    try testing.expectEqualStrings(f.path("env/lib/libgdal.so"), hit.library);
    try testing.expectEqualStrings("OGRGeometryFactory", hit.scope);
    try testing.expectEqualStrings(f.path("env/lib/libicuuc.so"), (try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_icu, l, "-licuuc" })).?.library);
    // two libraries' C++ APIs: both, in the link's order (b17; terra's
    // GDAL was hidden behind TBB)
    const two = try libstdcxxLibraries(c, &.{ "-shared", "-o", "p.so", cxx_gdal, cxx_icu, l, "-licuuc", "-lgdal" });
    try testing.expectEqual(@as(usize, 2), two.len);
    try testing.expectEqualStrings(f.path("env/lib/libicuuc.so"), two[0].library);
    try testing.expectEqualStrings(f.path("env/lib/libgdal.so"), two[1].library);
    try testing.expectEqualStrings("OGRGeometryFactory", two[1].scope);
    // the objects in a package's own archive count
    try f.write("own/libpkg.a", try testArchive(a, &.{"R_init_p"}, &.{try testElf(a, 1, sht_symtab, &.{.{ .name = "_ZN6icu_7813UnicodeString8fromUTF8ENS_11StringPieceE", .defined = false }}, null)}), .default_file);
    try testing.expectEqualStrings(f.path("env/lib/libicuuc.so"), (try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_c, f.path("own/libpkg.a"), l, "-licuuc" })).?.library);
    // an executable (a configure test), a compile: none
    try testing.expect((try libstdcxxLibrary(c, &.{ "-o", "conftest", cxx_gdal, l, "-lgdal" })) == null);
    try testing.expect((try libstdcxxLibrary(c, &.{ "-shared", "-c", "a.cpp", l, "-lgdal" })) == null);
    // libR: never (-lR is R's own)
    try testing.expect((try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_icu, l, "-lR" })) == null);
    // V8's archive by path: its v8 names; its own members do not count
    const v8a = f.path("v8/libv8_monolith.a");
    try testing.expectEqualStrings(v8a, (try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_v8, v8a })).?.library);
    try testing.expect((try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_c, v8a })) == null);
    // zig-libs' archives: built with zig's libc++, never
    try testing.expect((try libstdcxxLibrary(c, &.{ "-shared", "-o", "p.so", cxx_icu, f.fmt("-L{s}", .{f.path(zl)}), "-licuuc" })) == null);
    // an empty or text file (a linker script): no
    try f.write("env/lib/libc2.so", "/* GNU ld script */\nGROUP ( libc.so.6 )\n", .default_file);
    try testing.expect(!needsLibstdcxx(c, f.path("env/lib/libc2.so")));
    try testing.expect(needsLibstdcxx(c, f.path("env/lib/libgdal.so")));
    try testing.expect(!needsLibstdcxx(c, f.path("env/lib/libcurl.so")));
}

test cxxScope {
    try testing.expectEqualStrings("6icu_78", cxxScope("_ZN6icu_7813UnicodeString8fromUTF8ENS_11StringPieceE").?);
    try testing.expectEqualStrings("2v8", cxxScope("_ZNK2v85Value8IsStringEv").?);
    try testing.expectEqualStrings("14CPLGetPathSafe", cxxScope("_Z14CPLGetPathSafePKcS0_").?);
    for ([_][]const u8{ "_ZNSt3__16vectorIiNS_9allocatorIiEEE9push_backERKi", "_ZSt9terminatev", "_ZTVN6icu_7813UnicodeStringE", "_ZGVZN1a1bEvE1c", "_Znwm", "_ZdlPv", "u_isupper_78", "_Z", "_ZN99x" }) |x|
        try testing.expect(cxxScope(x) == null);
}

test "closure: an archive of the zig-libs cache whose .pc requires a module of R's own zig-libs (G36): that module's libraries too, by -l" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const triple = target.zigLibs(.linux, c.target.arch).?;
    const own_rel = f.fmt("env/zig-libs/{s}/lib", .{triple});
    const cache_rel = f.fmt("cache/r-zig/zig-libs/{s}/lib", .{triple});
    for ([_][]const u8{ "ssl", "crypto" }) |l| try f.touch(f.fmt("{s}/lib{s}.a", .{ own_rel, l }));
    try f.write(f.fmt("{s}/pkgconfig/openssl.pc", .{own_rel}), "Libs: -lssl -lcrypto\n", .default_file);
    try f.touch(f.fmt("{s}/libgit2.a", .{cache_rel}));
    try f.write(f.fmt("{s}/pkgconfig/libgit2.pc", .{cache_rel}), "Requires: openssl\nLibs: -lgit2\n", .default_file);
    const link: Args = &.{ "-shared", "-o", "g.so", "a.o", f.fmt("-L{s}", .{f.path(own_rel)}), f.fmt("-L{s}", .{f.path(cache_rel)}), "-lgit2" };
    // ssl and crypto are not archives of the cache's lib/: -l, which the
    // -L order binds to R's own zig-libs
    try testutil.expectArgs(&.{ "-shared", "-o", "g.so", "a.o", f.fmt("-L{s}", .{f.path(own_rel)}), f.fmt("-L{s}", .{f.path(cache_rel)}), "-lgit2", "-lssl", "-lcrypto" }, try closure(c, link));
}

test "closure: a bare -l of a zig-libs archive gets its .pc closure (Requires followed, closed Libs), archives by path, runtimes and named ones left out; not for an archive outside zig-libs, a compile, a -r link" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const zrel = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.linux, c.target.arch).?});
    const zl = f.path(zrel);
    for ([_][]const u8{ "curl", "ssl", "crypto", "nghttp2", "z", "zstd" }) |l| try f.touch(f.fmt("{s}/lib{s}.a", .{ zrel, l }));
    try f.write(f.fmt("{s}/pkgconfig/libcurl.pc", .{zrel}),
        \\prefix=${pcfiledir}/../..
        \\libdir=${prefix}/lib
        \\# a comment
        \\Name: libcurl
        \\Requires: libssl >= 3.0, libnghttp2,zlib
        \\Libs: -L${libdir} -lcurl -lzstd -pthread -lm
        \\
    , .default_file);
    try f.write(f.fmt("{s}/pkgconfig/libssl.pc", .{zrel}), "libdir=${pcfiledir}/..\nRequires.private: libcrypto\nLibs: -L${libdir} -lssl\n", .default_file);
    try f.write(f.fmt("{s}/pkgconfig/libcrypto.pc", .{zrel}), "libdir=${pcfiledir}/..\nLibs: -L${libdir} -lcrypto -ldl -latomic\nLibs.private: -lfoo\n", .default_file);
    try f.write(f.fmt("{s}/pkgconfig/libnghttp2.pc", .{zrel}), "Libs: -lnghttp2\n", .default_file);
    try f.write(f.fmt("{s}/pkgconfig/zlib.pc", .{zrel}), "Libs: -lz\n", .default_file);
    const link: Args = &.{ "-shared", "-o", "curl.so", "a.o", f.fmt("-L{s}", .{zl}), "-lcurl", "-lz" };
    try testutil.expectArgs(&.{
        "-shared",                     "-o",                         "curl.so",                       "a.o",   f.fmt("-L{s}", .{zl}),            "-lcurl", "-lz",
        f.fmt("{s}/libzstd.a", .{zl}), f.fmt("{s}/libssl.a", .{zl}), f.fmt("{s}/libcrypto.a", .{zl}), "-lfoo", f.fmt("{s}/libnghttp2.a", .{zl}),
    }, try closure(c, link));
    // -lz alone: zlib.pc adds nothing
    const z: Args = &.{ "-shared", "-o", "z.so", "a.o", f.fmt("-L{s}", .{zl}), "-lz" };
    try testutil.expectArgs(z, try closure(c, z));
    // the closure already on the line (a pkg-config answer): nothing added
    const full: Args = &.{ "-shared", "-o", "c.so", "a.o", f.fmt("-L{s}", .{zl}), "-lcurl", "-lzstd", "-lssl", "-lcrypto", "-lfoo", "-lnghttp2", "-lz" };
    try testutil.expectArgs(full, try closure(c, full));
    // an archive outside zig-libs first in the search: untouched
    try f.touch("own/libcurl.a");
    const own: Args = &.{ "-shared", "-o", "c.so", "a.o", f.fmt("-L{s}", .{f.path("own")}), f.fmt("-L{s}", .{zl}), "-lcurl" };
    try testutil.expectArgs(own, try closure(c, own));
    for ([_]Args{
        &.{ "-c", "a.c", f.fmt("-L{s}", .{zl}), "-lcurl" },
        &.{ "-r", "-o", "x.o", "a.o", f.fmt("-L{s}", .{zl}), "-lcurl" },
    }) |x| try testutil.expectArgs(x, try closure(c, x));
    // two .pc own -licui18n (zig-icu's icu-coll.pc first by name): the
    // library's own icu-i18n.pc, the full data, never the variant
    for ([_][]const u8{ "icui18n", "icuuc", "icudata", "icudata-coll" }) |l| try f.touch(f.fmt("{s}/lib{s}.a", .{ zrel, l }));
    try f.write(f.fmt("{s}/pkgconfig/icu-coll.pc", .{zrel}), "Libs: -L${libdir} -licui18n -licuuc -licudata-coll -lpthread -lm -lc++\n", .default_file);
    try f.write(f.fmt("{s}/pkgconfig/icu-i18n.pc", .{zrel}), "Requires: icu-uc\nLibs: -L${libdir} -licui18n\n", .default_file);
    try f.write(f.fmt("{s}/pkgconfig/icu-uc.pc", .{zrel}), "Libs: -L${libdir} -licuuc -licudata -lc++\n", .default_file);
    const icu: Args = &.{ "-shared", "-o", "s.so", "a.o", f.fmt("-L{s}", .{zl}), "-licui18n" };
    try testutil.expectArgs(&.{ "-shared", "-o", "s.so", "a.o", f.fmt("-L{s}", .{zl}), "-licui18n", f.fmt("{s}/libicuuc.a", .{zl}), f.fmt("{s}/libicudata.a", .{zl}), "-lc++" }, try closure(c, icu));
    c.native(.windows);
    try testutil.expectArgs(link, try closure(c, link));
}

test "missingEnvLibs: under R_ZIG_ENV_LIBS a shared link whose code uses zlib undefined gets the environment's shared libz (-lz, or libz.so.1 by path); not when the line defines it, names it, or is no shared link" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const a = c.arena;
    try f.write("p.o", try testElf(a, 1, sht_symtab, &.{ .{ .name = "deflateInit2_", .defined = false }, .{ .name = "own_fn", .defined = true } }, null), .default_file);
    // the environment's lib/ has the versioned libz.so.1 only (libzlib)
    try f.write("env/lib/libz.so.1", try testElf(a, 3, sht_dynsym, &.{.{ .name = "deflateInit2_", .defined = true }}, null), .default_file);
    const L = f.fmt("-L{s}", .{f.path("env/lib")});
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), L, f.path("env/lib/libz.so.1") }, try missingEnvLibs(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), L }));
    // with the link name libz.so: -lz
    try f.write("env/lib/libz.so", try testElf(a, 3, sht_dynsym, &.{.{ .name = "deflateInit2_", .defined = true }}, null), .default_file);
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), L, "-lz" }, try missingEnvLibs(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), L }));
    // the line names -lz, an object defines it, an executable, a compile
    for ([_]Args{
        &.{ "-shared", "-o", "p.so", f.path("p.o"), L, "-lz" },
        &.{ "-o", "prog", f.path("p.o"), L },
        &.{ "-c", "p.c", L },
    }) |x| try testutil.expectArgs(x, try missingEnvLibs(c, x));
    try f.write("z.o", try testElf(a, 1, sht_symtab, &.{.{ .name = "deflateInit2_", .defined = true }}, null), .default_file);
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), f.path("z.o"), L }, try missingEnvLibs(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), f.path("z.o"), L }));
}

test "missingArchives: a shared link whose objects (or an archive of any name) use zlib or lzma undefined gets zig-libs' archive and its closure; not when the line defines it, names the library, or is no shared link" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const c = &f.ctx;
    const a = c.arena;
    const zrel = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.linux, c.target.arch).?});
    const zl = f.path(zrel);
    const obj = try testElf(a, 1, sht_symtab, &.{ .{ .name = "deflateInit2_", .defined = false }, .{ .name = "own_fn", .defined = true }, .{ .name = "memcpy", .defined = false } }, null);
    try f.write("p.o", obj, .default_file);
    // httpuv's libuv.b: an archive by its magic, whose member uses lzma
    const uvobj = try testElf(a, 1, sht_symtab, &.{.{ .name = "lzma_crc64", .defined = false }}, null);
    try f.write("libuv.b", try testArchive(a, &.{}, &.{uvobj}), .default_file);
    try f.write(f.fmt("{s}/libz.a", .{zrel}), try testArchive(a, &.{ "deflateInit2_", "inflate" }, &.{}), .default_file);
    try f.write(f.fmt("{s}/liblzma.a", .{zrel}), try testArchive(a, &.{ "lzma_crc64", "lzma_code" }, &.{}), .default_file);
    try f.write(f.fmt("{s}/libzstd.a", .{zrel}), try testArchive(a, &.{"ZSTD_compress"}, &.{}), .default_file);
    try f.write(f.fmt("{s}/pkgconfig/liblzma.pc", .{zrel}), "Libs: -llzma -lpthread\nRequires: libzstd\n", .default_file);
    try f.write(f.fmt("{s}/pkgconfig/libzstd.pc", .{zrel}), "Libs: -lzstd\n", .default_file);
    const L = f.fmt("-L{s}", .{zl});
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), f.path("libuv.b"), L, f.fmt("{s}/libz.a", .{zl}), f.fmt("{s}/liblzma.a", .{zl}), f.fmt("{s}/libzstd.a", .{zl}) }, try missingArchives(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), f.path("libuv.b"), L }));
    // the line names -lz: zlib left alone (closure's business)
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), L, "-lz" }, try missingArchives(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), L, "-lz" }));
    // an object of the line defines it (a bundled zlib)
    try f.write("z.o", try testElf(a, 1, sht_symtab, &.{.{ .name = "deflateInit2_", .defined = true }}, null), .default_file);
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), f.path("z.o"), L }, try missingArchives(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), f.path("z.o"), L }));
    // a shared library an -l binds defines it
    try f.write("own/libmyz.so", try testElf(a, 3, sht_dynsym, &.{.{ .name = "deflateInit2_", .defined = true }}, null), .default_file);
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), f.fmt("-L{s}", .{f.path("own")}), "-lmyz", L }, try missingArchives(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), f.fmt("-L{s}", .{f.path("own")}), "-lmyz", L }));
    // an executable, a compile, no zig-libs -L, macOS (whose zig-libs
    // triple the linux -L does not name): untouched
    for ([_]Args{
        &.{ "-o", "prog", f.path("p.o"), L },
        &.{ "-c", "p.c", L },
        &.{ "-shared", "-o", "p.so", f.path("p.o") },
    }) |x| try testutil.expectArgs(x, try missingArchives(c, x));
    c.native(.macos);
    try testutil.expectArgs(&.{ "-shared", "-o", "p.so", f.path("p.o"), L }, try missingArchives(c, &.{ "-shared", "-o", "p.so", f.path("p.o"), L }));
}

/// A minimal 64-bit Mach-O file of type `ftype` (1 an object, 6 a
/// dylib) with one LC_SYMTAB: `syms`, defined ones N_SECT|N_EXT, the
/// others N_UNDF|N_EXT, and `hidden` ones N_SECT|N_PEXT (a dylib's
/// private extern: macho-exports --drop).
pub fn testMacho(a: mem.Allocator, ftype: u32, syms: []const TestSym, hidden: []const []const u8) ![]u8 {
    var strs: std.ArrayList(u8) = .empty;
    try strs.append(a, 0);
    const n = syms.len + hidden.len;
    const offs = try a.alloc(u32, n);
    for (0..n) |i| {
        offs[i] = @intCast(strs.items.len);
        try strs.appendSlice(a, if (i < syms.len) syms[i].name else hidden[i - syms.len]);
        try strs.append(a, 0);
    }
    const symoff: usize = 32 + 24;
    const stroff = symoff + n * 16;
    const b = try a.alloc(u8, stroff + strs.items.len);
    @memset(b, 0);
    mem.writeInt(u32, b[0..4], mh_magic_64, .little);
    mem.writeInt(u32, b[12..16], ftype, .little);
    mem.writeInt(u32, b[16..20], 1, .little);
    mem.writeInt(u32, b[20..24], 24, .little);
    const c = b[32..][0..24];
    mem.writeInt(u32, c[0..4], lc_symtab, .little);
    mem.writeInt(u32, c[4..8], 24, .little);
    mem.writeInt(u32, c[8..12], @intCast(symoff), .little);
    mem.writeInt(u32, c[12..16], @intCast(n), .little);
    mem.writeInt(u32, c[16..20], @intCast(stroff), .little);
    mem.writeInt(u32, c[20..24], @intCast(strs.items.len), .little);
    for (0..n) |i| {
        const e = b[symoff + i * 16 ..][0..16];
        mem.writeInt(u32, e[0..4], offs[i], .little);
        const def = i >= syms.len or syms[i].defined;
        e[4] = if (i >= syms.len) 0x0e | 0x10 else if (def) 0x0e | n_ext else n_ext;
        e[5] = if (def) 1 else 0;
        if (def) mem.writeInt(u64, e[8..16], 0x1000 + i * 16, .little);
    }
    @memcpy(b[stroff..], strs.items);
    return b;
}

/// A BSD archive (macOS's): a `#1/20` `__.SYMDEF SORTED` table listing
/// `defined` (all in member 1), then `members`, each by a `#1/<n>` name.
pub fn testBsdArchive(a: mem.Allocator, defined: []const []const u8, members: []const []const u8) ![]u8 {
    var strs: std.ArrayList(u8) = .empty;
    var ranlib: std.ArrayList(u8) = .empty;
    for (defined) |d| {
        var e: [8]u8 = undefined;
        mem.writeInt(u32, e[0..4], @intCast(strs.items.len), .little);
        mem.writeInt(u32, e[4..8], 0, .little);
        try ranlib.appendSlice(a, &e);
        try strs.appendSlice(a, d);
        try strs.append(a, 0);
    }
    while (strs.items.len % 8 != 0) try strs.append(a, 0);
    var table: std.ArrayList(u8) = .empty;
    var w: [4]u8 = undefined;
    mem.writeInt(u32, &w, @intCast(ranlib.items.len), .little);
    try table.appendSlice(a, &w);
    try table.appendSlice(a, ranlib.items);
    mem.writeInt(u32, &w, @intCast(strs.items.len), .little);
    try table.appendSlice(a, &w);
    try table.appendSlice(a, strs.items);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, ar_magic);
    const parts = try mem.concat(a, []const u8, &[_][]const []const u8{ &[_][]const u8{table.items}, members });
    for (parts, 0..) |part, i| {
        const name: []const u8 = if (i == 0) "__.SYMDEF SORTED\x00\x00\x00\x00" else "m.o\x00\x00\x00\x00\x00";
        try out.appendSlice(a, try std.fmt.allocPrint(a, "#1/{d: <13}{s: <12}{s: <6}{s: <6}{s: <8}{d: <10}`\n", .{ name.len, "0", "0", "0", "644", name.len + part.len }));
        try out.appendSlice(a, name);
        try out.appendSlice(a, part);
        if ((name.len + part.len) & 1 == 1) try out.append(a, '\n');
    }
    return out.items;
}

test "missingArchives, macOS: Mach-O objects and BSD archives read; libR's private extern copy defines nothing, an exported one does" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    const a = c.arena;
    const zrel = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.macos, c.target.arch).?});
    const zl = f.path(zrel);
    try f.write("p.o", try testMacho(a, 1, &.{ .{ .name = "_deflateInit2_", .defined = false }, .{ .name = "_own_fn", .defined = true } }, &.{}), .default_file);
    try f.write(f.fmt("{s}/libz.a", .{zrel}), try testBsdArchive(a, &.{ "_deflateInit2_", "_inflate" }, &.{try testMacho(a, 1, &.{.{ .name = "_deflateInit2_", .defined = true }}, &.{})}), .default_file);
    try f.write(f.fmt("{s}/liblzma.a", .{zrel}), try testBsdArchive(a, &.{"_lzma_crc64"}, &.{}), .default_file);
    // BSD table read
    try testing.expectEqual(@as(usize, 2), (try tableNames(c, symbolTable(c, f.path(f.fmt("{s}/libz.a", .{zrel}))).?)).len);
    // libR hides zlib (private extern): nothing defines it
    try f.write("R/lib/libR.dylib", try testMacho(a, 6, &.{.{ .name = "_Rf_error", .defined = true }}, &.{"_deflateInit2_"}), .default_file);
    const L = f.fmt("-L{s}", .{zl});
    const RL = f.fmt("-L{s}", .{f.path("R/lib")});
    try testutil.expectArgs(&.{ "-dynamiclib", "-undefined", "dynamic_lookup", "-o", "p.so", f.path("p.o"), RL, "-lR", L, f.fmt("{s}/libz.a", .{zl}) }, try missingArchives(c, &.{ "-dynamiclib", "-undefined", "dynamic_lookup", "-o", "p.so", f.path("p.o"), RL, "-lR", L }));
    // a libR that exports it (before wave 17): nothing added
    try f.write("R2/lib/libR.dylib", try testMacho(a, 6, &.{ .{ .name = "_Rf_error", .defined = true }, .{ .name = "_deflateInit2_", .defined = true } }, &.{}), .default_file);
    const RL2 = f.fmt("-L{s}", .{f.path("R2/lib")});
    const kept: Args = &.{ "-dynamiclib", "-o", "p.so", f.path("p.o"), RL2, "-lR", L };
    try testutil.expectArgs(kept, try missingArchives(c, kept));
    // a .tbd stub an -l binds defines it
    try f.write("sdk/libmyz.tbd", "--- !tapi-tbd\nexports:\n  - targets: [ arm64-macos ]\n    symbols: [ _deflateInit2_, _inflate ]\n...\n", .default_file);
    const tbd: Args = &.{ "-bundle", "-o", "p.so", f.path("p.o"), f.fmt("-L{s}", .{f.path("sdk")}), "-lmyz", L };
    try testutil.expectArgs(tbd, try missingArchives(c, tbd));
    // no shared link
    const exe: Args = &.{ "-o", "prog", f.path("p.o"), L };
    try testutil.expectArgs(exe, try missingArchives(c, exe));
}

test "machoDropList and hideMachoExports: a macOS package link with a zig-libs archive exports its own names only" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    const a = c.arena;
    const zrel = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.macos, c.target.arch).?});
    const zl = f.path(zrel);
    // a zig-linked bundle-like dylib exporting _bindcheck_sum and _bw_f
    // (macho_exports' fixture); the archive defines _bindcheck_sum
    try f.write(f.fmt("{s}/libz.a", .{zrel}), try testBsdArchive(a, &.{ "_bindcheck_sum", "_inflate" }, &.{}), .default_file);
    try f.write("pkg.so", @embedFile("testdata/macho-plain-arm64.so"), .default_file);
    const link: Args = &.{ "-dynamiclib", "-undefined", "dynamic_lookup", "-o", f.path("pkg.so"), "a.o", f.fmt("-L{s}", .{zl}), "-lz" };
    const drop = (try machoDropList(c, link)).?;
    try testing.expect(drop.len == 2 + macho_exports.libcxx_patterns.len);
    try testing.expectEqualStrings("bindcheck_sum", drop[0]);
    try testing.expectEqual(@as(u8, 0), hideMachoExports(c, f.path("pkg.so"), drop, false));
    const out = try Io.Dir.cwd().readFileAlloc(c.io, f.path("pkg.so"), a, .unlimited);
    var m = macho_exports.NameMap.empty;
    var off: usize = 32;
    for (0..mem.readInt(u32, out[16..20], .little)) |_| {
        const cmd = mem.readInt(u32, out[off..][0..4], .little);
        if (cmd == 0x80000033) try macho_exports.parseTrie(a, out[mem.readInt(u32, out[off + 8 ..][0..4], .little)..][0..mem.readInt(u32, out[off + 12 ..][0..4], .little)], &m);
        if (cmd == 0x80000022) try macho_exports.parseTrie(a, out[mem.readInt(u32, out[off + 40 ..][0..4], .little)..][0..mem.readInt(u32, out[off + 44 ..][0..4], .little)], &m);
        off += mem.readInt(u32, out[off + 4 ..][0..4], .little);
    }
    try testing.expect(!m.contains("_bindcheck_sum"));
    try testing.expect(m.contains("_bw_f"));
    // a second cut changes nothing; no zig-libs archive, a compile, an
    // executable, linux: no list
    try testing.expectEqual(@as(u8, 0), hideMachoExports(c, f.path("pkg.so"), drop, false));
    try testing.expect((try machoDropList(c, &.{ "-dynamiclib", "-o", "p.so", "a.o" })) == null);
    try testing.expect((try machoDropList(c, &.{ "-c", "a.c", f.fmt("-L{s}", .{zl}), "-lz" })) == null);
    try testing.expect((try machoDropList(c, &.{ "-o", "prog", "a.o", f.fmt("-L{s}", .{zl}), "-lz" })) == null);
    c.native(.linux);
    try testing.expect((try machoDropList(c, link)) == null);
}

test underDir {
    try testing.expect(underDir("/e/zig-libs/x86_64-linux-gnu", "/zig-libs/x86_64-linux-gnu"));
    try testing.expect(underDir("/e/zig-libs/x86_64-linux-gnu/lib/libz.a", "/zig-libs/x86_64-linux-gnu"));
    try testing.expect(!underDir("/e/zig-libs/x86_64-linux-gnu-x/include", "/zig-libs/x86_64-linux-gnu"));
}
