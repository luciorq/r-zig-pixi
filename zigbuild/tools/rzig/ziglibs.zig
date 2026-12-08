//! What a unix link takes from libraries, read cheaply (b16 T9): which
//! file an -l binds (the RZIG_TRACE lines), whether an input names a
//! symbol (zig-libs' iconv archive, compiler.zig), the version script that
//! keeps zig-libs archives' symbols out of a linux package's exports
//! (`hideScript`), and the library built with gcc's libstdc++ a link with
//! zig's libc++ takes (`libstdcxxLibrary`). Archives are read through
//! their symbol table and their members' string tables, never whole:
//! a package's own archive can be hundreds of MB (arrow's).
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Ctx = @import("Ctx.zig");
const cache = @import("cache.zig");
const cmdline = @import("cmdline.zig");
const response_file = @import("response.zig");
const target = @import("target.zig");
const Args = cmdline.Args;
const Sha256 = std.crypto.hash.sha2.Sha256;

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
        const exts: []const []const u8 = if (ctx.os == .macos) &.{ "tbd", "dylib", "a" } else &.{ "so", "a" };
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
    const triple = target.zigLibs(ctx.os, ctx.arch) orelse return null;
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

// --- archives --------------------------------------------------------------

const ar_magic = "!<arch>\n";
const thin_magic = "!<thin>\n";

/// The largest symbol table or string table read (bytes).
const max_table = 256 << 20;

pub const Table = struct {
    /// GNU's `/` (32-bit offsets), `/SYM64/`, or BSD's `__.SYMDEF*`
    /// (macOS); empty: the archive has none.
    kind: enum { gnu, gnu64, bsd, none },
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
        kind = .bsd;
    } else if (mem.startsWith(u8, name, "#1/")) {
        // BSD's long name, at the start of the member's data
        const nl = std.fmt.parseInt(u64, mem.trim(u8, name[3..], " "), 10) catch return none;
        if (nl > len or nl > 64) return none;
        var nb: [64]u8 = undefined;
        const got = file.readPositionalAll(ctx.io, nb[0..nl], off) catch return none;
        if (!mem.startsWith(u8, nb[0..got], "__.SYMDEF")) return none;
        kind = .bsd;
        off += nl;
        len -= nl;
    } else return none;
    if (len > max_table) return none;
    const buf = ctx.arena.alloc(u8, len) catch return none;
    const got = file.readPositionalAll(ctx.io, buf, off) catch return none;
    return .{ .kind = kind, .bytes = buf[0..got] };
}

/// The names a GNU symbol table lists (linux's archives); none for BSD's.
pub fn tableNames(ctx: *Ctx, t: Table) ![]const []const u8 {
    const w: usize = switch (t.kind) {
        .gnu => 4,
        .gnu64 => 8,
        .bsd, .none => return &.{},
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
    if (ctx.os != .linux) return null;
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
            if (mem.startsWith(u8, name, "_Z")) try out.append(ctx.arena, name);
        }
        return out.items;
    }
    return &.{};
}

fn isShared(f: []const u8) bool {
    const base = cmdline.baseName(f);
    return mem.endsWith(u8, base, ".so") or mem.find(u8, base, ".so.") != null;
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
    const zrel = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.linux, c.arch).?});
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
    c.os = .macos;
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
    const zl = f.fmt("env/zig-libs/{s}/lib", .{target.zigLibs(.linux, c.arch).?});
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

test underDir {
    try testing.expect(underDir("/e/zig-libs/x86_64-linux-gnu", "/zig-libs/x86_64-linux-gnu"));
    try testing.expect(underDir("/e/zig-libs/x86_64-linux-gnu/lib/libz.a", "/zig-libs/x86_64-linux-gnu"));
    try testing.expect(!underDir("/e/zig-libs/x86_64-linux-gnu-x/include", "/zig-libs/x86_64-linux-gnu"));
}
