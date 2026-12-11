//! macho-exports: a dylib's exports cut to a list, after zig's Mach-O
//! link (b16 T3, B16-D64). zig 0.17.1 accepts `-exported_symbols_list`
//! and ignores it, and its Compile step has no such field, so a dylib
//! exports every global: libRlapack.dylib 1,258 names for its 624
//! routines (flang's _QQcl literals and _QM module data), and every dylib
//! zig links the linker's own __mh_dylib_header and ___dso_handle, which
//! Apple's ld keeps local. build.zig (exportList) runs this on libRblas,
//! libRblas-ref and libRlapack and installs what it writes; linux and
//! Windows get the same lists from a version script and a .def file.
//!
//!   macho-exports [--verbose] [--drop] <in.dylib> <names.txt> <out.dylib>
//!
//! names.txt: one C name per line (dgemm_, not _dgemm_). With --drop
//! (wave 17, decision A: libR and R's modules hide the zig-libs archives
//! linked into them, as the linux version script's `local:` list does)
//! the list is what goes, every other export stays: a line may be a
//! pattern with `*` (any run of characters; zig's libc++: `*St3__1*`),
//! and a listed name the dylib does not export is no error (an archive
//! member the link did not pull in). Nothing moves:
//! every size and offset of the file stays, so the load commands (LC_ID,
//! the rpaths, the dependencies) and every other byte are the linker's.
//! What changes:
//!   - the export trie (LC_DYLD_INFO_ONLY's, or LC_DYLD_EXPORTS_TRIE's),
//!     which dyld's binds and dlsym() and a linker reading the dylib use:
//!     rebuilt from the listed names' own entries, zero-padded to its old
//!     size;
//!   - the symbol table, which nm reads: every other defined external
//!     symbol becomes private extern (N_PEXT without N_EXT), as ld64
//!     leaves a hidden one; the indices stay, so the indirect table does;
//!   - an ad-hoc code signature (zig's linker signs every arm64 image, and
//!     arm64 macOS kills a process that maps a page whose hash is wrong):
//!     the CodeDirectory's page hashes, recomputed over the new bytes. A
//!     signature with an identity (not ad-hoc) is an error: re-signing
//!     needs the identity.
//! A listed name the dylib does not export is an error (not with
//! --drop), as the version script and the .def file make it on linux and
//! Windows. Exit 0 when written (silent; --verbose prints the counts), 1
//! on such an error, 2 on a usage or file error.
const std = @import("std");
const mem = std.mem;

const usage =
    \\usage: macho-exports [--verbose] [--drop] <in.dylib> <names.txt> <out.dylib>
    \\  cuts the dylib's exports to the names (one C name per line), keeps
    \\  every offset, re-hashes an ad-hoc signature (b16 T3, B16-D64);
    \\  --drop: the names (or `*` patterns) go, every other export stays
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const all = try init.minimal.args.toSlice(arena);
    var verbose = false;
    var dropping = false;
    var args: std.ArrayList([]const u8) = .empty;
    for (all) |x| {
        if (mem.eql(u8, x, "--verbose")) verbose = true else if (mem.eql(u8, x, "--drop")) dropping = true else try args.append(arena, x);
    }
    if (args.items.len != 4) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    const cwd = std.Io.Dir.cwd();
    const argv = args.items;
    const bytes = cwd.readFileAlloc(io, argv[1], arena, .limited(1 << 30)) catch |err| {
        std.debug.print("macho-exports: cannot read {s} ({t})\n", .{ argv[1], err });
        return 2;
    };
    const list = cwd.readFileAlloc(io, argv[2], arena, .limited(16 << 20)) catch |err| {
        std.debug.print("macho-exports: cannot read {s} ({t})\n", .{ argv[2], err });
        return 2;
    };
    var keep: std.ArrayList([]const u8) = .empty;
    var lines = mem.tokenizeAny(u8, list, "\r\n");
    while (lines.next()) |line| {
        const n = mem.trim(u8, line, " \t");
        if (n.len > 0) try keep.append(arena, n);
    }
    var missing: std.ArrayList([]const u8) = .empty;
    const r = (if (dropping) drop(arena, bytes, keep.items) else restrict(arena, bytes, keep.items, &missing)) catch |err| {
        std.debug.print("macho-exports: {s}: {s}\n", .{ argv[1], describe(err) });
        for (missing.items) |n| std.debug.print("  not exported: {s}\n", .{n});
        return if (err == error.NotExported or err == error.SignedWithIdentity) 1 else 2;
    };
    cwd.writeFile(io, .{ .sub_path = argv[3], .data = bytes, .flags = .{ .permissions = .fromMode(0o755) } }) catch |err| {
        std.debug.print("macho-exports: cannot write {s} ({t})\n", .{ argv[3], err });
        return 2;
    };
    // Silent on success: zig's build runner shows a Run step's stderr
    // with a "failed command" line. --verbose prints the counts.
    if (verbose) std.debug.print("macho-exports: {s}: {d} exports kept of {d}; {d} symbols made private extern; {s}\n", .{
        std.fs.path.basename(argv[1]),
        r.kept,
        r.exported,
        r.hidden,
        if (r.pages > 0) "ad-hoc signature re-hashed" else "no code signature",
    });
    return 0;
}

fn describe(err: anyerror) []const u8 {
    return switch (err) {
        error.NotMachO64 => "not a 64-bit Mach-O file (a fat file or 32-bit one is not handled)",
        error.NotDylib => "not a dylib",
        error.Truncated => "truncated or malformed Mach-O",
        error.NoExportTrie => "no export trie (LC_DYLD_INFO_ONLY or LC_DYLD_EXPORTS_TRIE)",
        error.BadTrie => "malformed export trie",
        error.TrieGrew => "the cut trie does not fit in the old one's space",
        error.NotExported => "listed names the dylib does not export",
        error.SignedWithIdentity => "signed with an identity, not ad-hoc: cannot re-hash",
        error.BadSignature => "malformed code signature",
        else => @errorName(err),
    };
}

// ---------------------------------------------------------------------
// Mach-O
// ---------------------------------------------------------------------

const MH_MAGIC_64 = 0xfeedfacf;
const MH_DYLIB = 0x6;
const MH_BUNDLE = 0x8;
const LC_SYMTAB = 0x2;
const LC_CODE_SIGNATURE = 0x1d;
const LC_DYLD_INFO = 0x22;
const LC_DYLD_INFO_ONLY = 0x80000022;
const LC_DYLD_EXPORTS_TRIE = 0x80000033;
const N_STAB = 0xe0;
const N_PEXT = 0x10;
const N_TYPE = 0x0e;
const N_EXT = 0x01;
const N_UNDF = 0x0;

fn rd32(b: []const u8, off: usize) !u32 {
    if (off + 4 > b.len) return error.Truncated;
    return mem.readInt(u32, b[off..][0..4], .little);
}
fn be32(b: []const u8, off: usize) !u32 {
    if (off + 4 > b.len) return error.BadSignature;
    return mem.readInt(u32, b[off..][0..4], .big);
}
fn slice(b: []u8, off: usize, len: usize) ![]u8 {
    if (off > b.len or len > b.len - off) return error.Truncated;
    return b[off..][0..len];
}

pub const Result = struct { exported: usize, kept: usize, hidden: usize, pages: usize };

/// Cut `file`'s exports to `keep` (C names), in place; on
/// error.NotExported, `missing` holds the names the dylib lacks.
pub fn restrict(gpa: mem.Allocator, file: []u8, keep: []const []const u8, missing: *std.ArrayList([]const u8)) !Result {
    return cut(gpa, file, .{ .keep = .{ .names = keep, .missing = missing } });
}

/// `file`'s exports less the ones `drop` names (C names, or patterns
/// with `*`), in place (--drop). A name the dylib does not export is
/// left alone.
pub fn drop(gpa: mem.Allocator, file: []u8, names: []const []const u8) !Result {
    var exact = std.StringHashMap(void).init(gpa);
    var patterns: std.ArrayList([]const u8) = .empty;
    for (names) |n| {
        if (mem.findScalar(u8, n, '*') != null) try patterns.append(gpa, n) else try exact.put(n, {});
    }
    return cut(gpa, file, .{ .drop = .{ .exact = &exact, .patterns = patterns.items } });
}

/// zig's libc++ and libc++abi (std::__1, the C++ ABI, operator new and
/// delete), as C names or `*` patterns: what a library that links them
/// statically keeps to itself. build.zig's hideZigLibs (libR's version
/// script on linux, --drop on macOS) and rzig's package links on macOS
/// (ziglibs.machoDropList) take these.
pub const libcxx_patterns = [_][]const u8{
    "*St3__1*",           "_ZNKSt3__1*",          "__cxa_*", "__cxxabiv1*", "_ZTVN10__cxxabiv1*", "_ZTIN10__cxxabiv1*",
    "_ZTSN10__cxxabiv1*", "__gxx_personality_v0", "_Znwm*",  "_Znam*",      "_ZdlPv*",            "_ZdaPv*",
    "_ZSt*",              "_ZNSt*",               "_ZNKSt*", "_ZTISt*",     "_ZTSSt*",            "_ZTVSt*",
};

const Drop = struct {
    exact: *const std.StringHashMap(void),
    patterns: []const []const u8,

    /// A Mach-O name (`_` and the C name) the list drops.
    fn has(d: Drop, mname: []const u8) bool {
        const c = if (mname.len > 0 and mname[0] == '_') mname[1..] else mname;
        if (d.exact.contains(c)) return true;
        for (d.patterns) |p| if (glob(p, c)) return true;
        return false;
    }
};

/// `*` matches any run of characters; every other byte itself.
fn glob(p: []const u8, s: []const u8) bool {
    if (p.len == 0) return s.len == 0;
    if (p[0] == '*') {
        var i: usize = 0;
        while (i <= s.len) : (i += 1) if (glob(p[1..], s[i..])) return true;
        return false;
    }
    return s.len > 0 and s[0] == p[0] and glob(p[1..], s[1..]);
}

const Mode = union(enum) {
    keep: struct { names: []const []const u8, missing: *std.ArrayList([]const u8) },
    drop: Drop,
};

fn cut(gpa: mem.Allocator, file: []u8, mode: Mode) !Result {
    if (try rd32(file, 0) != MH_MAGIC_64) return error.NotMachO64;
    // a bundle (-bundle, a package .so) has an export trie too: --drop
    // takes it (rzig's package links); the keep list is for dylibs
    const ftype = try rd32(file, 12);
    if (ftype != MH_DYLIB and !(ftype == MH_BUNDLE and mode == .drop)) return error.NotDylib;
    const ncmds = try rd32(file, 16);
    var trie: ?[]u8 = null;
    var symtab: ?struct { symoff: u32, nsyms: u32, stroff: u32, strsize: u32 } = null;
    var sig: ?[]u8 = null;
    var off: usize = 32;
    for (0..ncmds) |_| {
        const cmd = try rd32(file, off);
        const size = try rd32(file, off + 4);
        if (size < 8) return error.Truncated;
        switch (cmd) {
            LC_DYLD_INFO, LC_DYLD_INFO_ONLY => {
                const eoff = try rd32(file, off + 40);
                const esize = try rd32(file, off + 44);
                if (esize > 0) trie = try slice(file, eoff, esize);
            },
            LC_DYLD_EXPORTS_TRIE => trie = try slice(file, try rd32(file, off + 8), try rd32(file, off + 12)),
            LC_SYMTAB => symtab = .{ .symoff = try rd32(file, off + 8), .nsyms = try rd32(file, off + 12), .stroff = try rd32(file, off + 16), .strsize = try rd32(file, off + 20) },
            LC_CODE_SIGNATURE => sig = try slice(file, try rd32(file, off + 8), try rd32(file, off + 12)),
            else => {},
        }
        off += size;
    }
    const t = trie orelse return error.NoExportTrie;

    // Mach-O names: C names with a leading underscore.
    var want = std.StringHashMap(void).init(gpa);
    var entries = NameMap.empty;
    try parseTrie(gpa, t, &entries);
    var kept: std.ArrayList(Entry) = .empty;
    switch (mode) {
        .keep => |k| {
            for (k.names) |n| {
                const mname = try std.fmt.allocPrint(gpa, "_{s}", .{n});
                try want.put(mname, {});
                if (entries.get(mname)) |info| try kept.append(gpa, .{ .name = mname, .info = info }) else try k.missing.append(gpa, n);
            }
            if (k.missing.items.len > 0) return error.NotExported;
        },
        .drop => |d| {
            // the trie's own names (copies: the trie's bytes change below)
            var it = entries.iterator();
            while (it.next()) |e| {
                if (d.has(e.key_ptr.*)) continue;
                const name = try gpa.dupe(u8, e.key_ptr.*);
                try want.put(name, {});
                try kept.append(gpa, .{ .name = name, .info = try gpa.dupe(u8, e.value_ptr.*) });
            }
        },
    }
    const new_trie = try buildTrie(gpa, kept.items);
    if (new_trie.len > t.len) return error.TrieGrew;
    @memcpy(t[0..new_trie.len], new_trie);
    @memset(t[new_trie.len..], 0);

    var hidden: usize = 0;
    if (symtab) |s| {
        const strtab = try slice(file, s.stroff, s.strsize);
        for (0..s.nsyms) |i| {
            const e = try slice(file, s.symoff + i * 16, 16);
            const ty = e[4];
            if (ty & N_STAB != 0 or ty & N_EXT == 0 or ty & N_TYPE == N_UNDF) continue;
            const strx = mem.readInt(u32, e[0..4], .little);
            if (strx >= strtab.len) return error.Truncated;
            const name = mem.sliceTo(strtab[strx..], 0);
            if (want.contains(name)) continue;
            // --drop: a defined external the trie does not have (none in
            // zig's dylibs) stays as it is unless the list drops it
            if (mode == .drop and !entries.contains(name) and !mode.drop.has(name)) continue;
            e[4] = (ty & ~@as(u8, N_EXT)) | N_PEXT;
            hidden += 1;
        }
    }

    const pages = if (sig) |s| try rehash(file, s) else 0;
    return .{ .exported = entries.count(), .kept = kept.items.len, .hidden = hidden, .pages = pages };
}

// ---------------------------------------------------------------------
// The export trie
// ---------------------------------------------------------------------

pub const Entry = struct { name: []const u8, info: []const u8 };
/// A trie's names and their terminal bytes, in trie order.
pub const NameMap = std.array_hash_map.String([]const u8);

fn readUleb(b: []const u8, pos: *usize) !u64 {
    var v: u64 = 0;
    var shift: u7 = 0;
    while (true) {
        if (pos.* >= b.len or shift > 63) return error.BadTrie;
        const c = b[pos.*];
        pos.* += 1;
        v |= @as(u64, c & 0x7f) << @intCast(shift);
        if (c & 0x80 == 0) return v;
        shift += 7;
    }
}
fn ulebLen(v: u64) usize {
    var n: usize = 1;
    var x = v >> 7;
    while (x != 0) : (x >>= 7) n += 1;
    return n;
}
fn writeUleb(out: []u8, v: u64) usize {
    var x = v;
    var n: usize = 0;
    while (true) {
        const c: u8 = @intCast(x & 0x7f);
        x >>= 7;
        out[n] = if (x != 0) c | 0x80 else c;
        n += 1;
        if (x == 0) return n;
    }
}

/// Every name of the trie with its terminal bytes (flags, address and
/// what follows them, verbatim).
pub fn parseTrie(gpa: mem.Allocator, trie: []const u8, out: *NameMap) !void {
    var prefix: std.ArrayList(u8) = .empty;
    try walk(gpa, trie, 0, &prefix, out, 0);
}

fn walk(gpa: mem.Allocator, trie: []const u8, node: usize, prefix: *std.ArrayList(u8), out: *NameMap, depth: usize) !void {
    if (depth > 4096 or node >= trie.len) return error.BadTrie;
    var p = node;
    const tsize = try readUleb(trie, &p);
    if (tsize > trie.len - p) return error.BadTrie;
    if (tsize > 0) try out.put(gpa, try gpa.dupe(u8, prefix.items), trie[p..][0..@intCast(tsize)]);
    p += @intCast(tsize);
    if (p >= trie.len) return error.BadTrie;
    const n = trie[p];
    p += 1;
    for (0..n) |_| {
        const end = mem.indexOfScalarPos(u8, trie, p, 0) orelse return error.BadTrie;
        const label = trie[p..end];
        p = end + 1;
        const child = try readUleb(trie, &p);
        if (child == 0 or child >= trie.len) return error.BadTrie;
        const len = prefix.items.len;
        try prefix.appendSlice(gpa, label);
        try walk(gpa, trie, @intCast(child), prefix, out, depth + 1);
        prefix.shrinkRetainingCapacity(len);
    }
}

const Node = struct {
    info: ?[]const u8 = null,
    edges: std.ArrayList(Edge) = .empty,
    off: usize = 0,
};
const Edge = struct { label: []const u8, node: *Node };

/// A trie of `entries` (Mach-O names), in the format dyld reads: each
/// node its terminal size and bytes, its child count, then per child the
/// edge's label (NUL-terminated) and the child's offset; offsets settle
/// by iteration, as ld64 lays them out.
pub fn buildTrie(gpa: mem.Allocator, entries: []const Entry) ![]u8 {
    const root = try gpa.create(Node);
    root.* = .{};
    for (entries) |e| try insert(gpa, root, e.name, e.info);
    var order: std.ArrayList(*Node) = .empty;
    try preorder(gpa, root, &order);
    var size: usize = 0;
    while (true) {
        var changed = false;
        size = 0;
        for (order.items) |n| {
            if (n.off != size) changed = true;
            n.off = size;
            size += nodeSize(n);
        }
        if (!changed) break;
    }
    const out = try gpa.alloc(u8, size);
    var p: usize = 0;
    for (order.items) |n| {
        const info = n.info orelse "";
        p += writeUleb(out[p..], info.len);
        @memcpy(out[p..][0..info.len], info);
        p += info.len;
        out[p] = @intCast(n.edges.items.len);
        p += 1;
        for (n.edges.items) |e| {
            @memcpy(out[p..][0..e.label.len], e.label);
            p += e.label.len;
            out[p] = 0;
            p += 1;
            p += writeUleb(out[p..], e.node.off);
        }
    }
    std.debug.assert(p == size);
    return out;
}

fn nodeSize(n: *const Node) usize {
    const t = if (n.info) |i| i.len else 0;
    var s = ulebLen(t) + t + 1;
    for (n.edges.items) |e| s += e.label.len + 1 + ulebLen(e.node.off);
    return s;
}

fn preorder(gpa: mem.Allocator, n: *Node, out: *std.ArrayList(*Node)) !void {
    try out.append(gpa, n);
    for (n.edges.items) |e| try preorder(gpa, e.node, out);
}

fn insert(gpa: mem.Allocator, root: *Node, name: []const u8, info: []const u8) !void {
    var node = root;
    var rest = name;
    outer: while (rest.len > 0) {
        for (node.edges.items) |*e| {
            if (e.label[0] != rest[0]) continue;
            const common = mem.indexOfDiff(u8, e.label, rest) orelse e.label.len;
            if (common < e.label.len) {
                // split the edge at the common prefix
                const mid = try gpa.create(Node);
                mid.* = .{};
                try mid.edges.append(gpa, .{ .label = e.label[common..], .node = e.node });
                e.* = .{ .label = e.label[0..common], .node = mid };
            }
            node = e.node;
            rest = rest[common..];
            continue :outer;
        }
        const leaf = try gpa.create(Node);
        leaf.* = .{ .info = info };
        try node.edges.append(gpa, .{ .label = rest, .node = leaf });
        return;
    }
    node.info = info;
}

// ---------------------------------------------------------------------
// The ad-hoc signature
// ---------------------------------------------------------------------

const CSMAGIC_EMBEDDED_SIGNATURE = 0xfade0cc0;
const CSMAGIC_CODEDIRECTORY = 0xfade0c02;
const CSMAGIC_BLOBWRAPPER = 0xfade0b01;
const CS_ADHOC = 0x2;

/// Recompute every CodeDirectory's page hashes over `file` (the bytes
/// before the signature); the number of pages hashed.
fn rehash(file: []u8, sig: []u8) !usize {
    if (try be32(sig, 0) != CSMAGIC_EMBEDDED_SIGNATURE) return error.BadSignature;
    const count = try be32(sig, 8);
    var pages: usize = 0;
    for (0..count) |k| {
        const boff = try be32(sig, 12 + k * 8 + 4);
        const magic = try be32(sig, boff);
        if (magic == CSMAGIC_BLOBWRAPPER) {
            // a CMS signature: empty for ad-hoc (its header only)
            if (try be32(sig, boff + 4) > 8) return error.SignedWithIdentity;
            continue;
        }
        if (magic != CSMAGIC_CODEDIRECTORY) continue;
        const cd = sig[boff..];
        if (try be32(cd, 12) & CS_ADHOC == 0) return error.SignedWithIdentity;
        const hash_off = try be32(cd, 16);
        const n_code = try be32(cd, 28);
        const limit = try be32(cd, 32);
        if (cd.len < 40) return error.BadSignature;
        const hash_size = cd[36];
        const hash_type = cd[37];
        const page_shift: u6 = @intCast(@min(cd[39], 32));
        const page: usize = @as(usize, 1) << page_shift;
        if (limit > file.len or (limit + page - 1) / page != n_code) return error.BadSignature;
        if (hash_off + @as(usize, n_code) * hash_size > cd.len) return error.BadSignature;
        for (0..n_code) |i| {
            const data = file[i * page .. @min(limit, (i + 1) * page)];
            const slot = cd[hash_off + i * hash_size ..][0..hash_size];
            switch (hash_type) {
                1, 3 => { // SHA-1, SHA-256 truncated to 20 bytes
                    if (hash_size != 20) return error.BadSignature;
                    if (hash_type == 1) {
                        std.crypto.hash.Sha1.hash(data, slot[0..20], .{});
                    } else {
                        var h: [32]u8 = undefined;
                        std.crypto.hash.sha2.Sha256.hash(data, &h, .{});
                        @memcpy(slot, h[0..20]);
                    }
                },
                2 => {
                    if (hash_size != 32) return error.BadSignature;
                    std.crypto.hash.sha2.Sha256.hash(data, slot[0..32], .{});
                },
                else => return error.BadSignature,
            }
        }
        pages += n_code;
    }
    return pages;
}

// ---------------------------------------------------------------------
// Tests (zig build rblas-test): rzig's Mach-O fixtures, linked by zig
// 0.17.1 (rzig/testdata/macho-binds.c), and a trie round trip
// ---------------------------------------------------------------------

const testing = std.testing;

fn exportsOf(gpa: mem.Allocator, file: []u8) !NameMap {
    var m = NameMap.empty;
    var off: usize = 32;
    for (0..try rd32(file, 16)) |_| {
        const cmd = try rd32(file, off);
        if (cmd == LC_DYLD_INFO_ONLY or cmd == LC_DYLD_INFO) try parseTrie(gpa, try slice(file, try rd32(file, off + 40), try rd32(file, off + 44)), &m);
        if (cmd == LC_DYLD_EXPORTS_TRIE) try parseTrie(gpa, try slice(file, try rd32(file, off + 8), try rd32(file, off + 12)), &m);
        off += try rd32(file, off + 4);
    }
    return m;
}

/// The external defined names of the symbol table (what `nm -gU` prints).
fn externsOf(gpa: mem.Allocator, file: []u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var off: usize = 32;
    for (0..try rd32(file, 16)) |_| {
        if (try rd32(file, off) == LC_SYMTAB) {
            const symoff = try rd32(file, off + 8);
            const strtab = file[try rd32(file, off + 16)..];
            for (0..try rd32(file, off + 12)) |i| {
                const e = file[symoff + i * 16 ..][0..16];
                if (e[4] & N_STAB != 0 or e[4] & N_EXT == 0 or e[4] & N_TYPE == N_UNDF) continue;
                try out.append(gpa, mem.sliceTo(strtab[mem.readInt(u32, e[0..4], .little)..], 0));
            }
        }
        off += try rd32(file, off + 4);
    }
    return out.items;
}

/// Whether every page hash of the signature matches the bytes.
fn signatureHolds(gpa: mem.Allocator, file: []u8) !bool {
    var off: usize = 32;
    for (0..try rd32(file, 16)) |_| {
        if (try rd32(file, off) == LC_CODE_SIGNATURE) {
            const s = file[try rd32(file, off + 8)..][0..try rd32(file, off + 12)];
            const copy = try gpa.dupe(u8, file);
            const scopy = copy[@intFromPtr(s.ptr) - @intFromPtr(file.ptr) ..][0..s.len];
            _ = try rehash(copy, scopy);
            return mem.eql(u8, copy, file);
        }
        off += try rd32(file, off + 4);
    }
    return error.NoSignature;
}

const fixtures = [_]struct { name: []const u8, data: []const u8 }{
    .{ .name = "arm64", .data = @embedFile("rzig/testdata/macho-plain-arm64.so") },
    .{ .name = "x86_64", .data = @embedFile("rzig/testdata/macho-plain-x64.so") },
};

test "a trie round trip: the names and their terminal bytes" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const es = [_]Entry{
        .{ .name = "_dgemm_", .info = "\x00\x80\x20" },
        .{ .name = "_dgemv_", .info = "\x00\x90\x20" },
        .{ .name = "_dgemmtr_", .info = "\x00\xa0\x20" },
        .{ .name = "_d", .info = "\x00\x10" },
        .{ .name = "_zdotc_", .info = "\x04\x10\x20" },
        .{ .name = "_r_zig_blas_provider", .info = "\x00\xff\xff\x7f" },
    };
    const t = try buildTrie(a, &es);
    var m = NameMap.empty;
    try parseTrie(a, t, &m);
    try testing.expectEqual(es.len, m.count());
    for (es) |e| try testing.expectEqualStrings(e.info, m.get(e.name).?);
    // offsets past 127 need two-byte ulebs: many names
    var many: std.ArrayList(Entry) = .empty;
    for (0..600) |i| try many.append(a, .{ .name = try std.fmt.allocPrint(a, "_name{d}_", .{i * 7919}), .info = "\x00\x84\x80\x01" });
    const t2 = try buildTrie(a, many.items);
    var m2 = NameMap.empty;
    try parseTrie(a, t2, &m2);
    try testing.expectEqual(@as(usize, 600), m2.count());
}

test "zig-linked dylibs: exports cut to the list, nm's view too, the signature holds" {
    for (fixtures) |fx| {
        var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const file = try a.dupe(u8, fx.data);
        const before = try exportsOf(a, file);
        var missing: std.ArrayList([]const u8) = .empty;
        // zig's linker exports these two in every dylib (b16 T7 notes)
        try testing.expect(before.contains("__mh_dylib_header"));
        try testing.expect(before.contains("___dso_handle"));
        // (the entries are slices of the file, which restrict() changes)
        const sum_info = try a.dupe(u8, before.get("_bindcheck_sum").?);
        const f_info = try a.dupe(u8, before.get("_bw_f").?);
        const old_size = file.len;
        const r = try restrict(a, file, &.{ "bindcheck_sum", "bw_f" }, &missing);
        try testing.expectEqual(old_size, file.len);
        try testing.expectEqual(@as(usize, 2), r.kept);
        const after = try exportsOf(a, file);
        try testing.expectEqual(@as(usize, 2), after.count());
        try testing.expectEqualStrings(sum_info, after.get("_bindcheck_sum").?);
        try testing.expectEqualStrings(f_info, after.get("_bw_f").?);
        const ext = try externsOf(a, file);
        try testing.expectEqual(@as(usize, 2), ext.len);
        for (ext) |n| try testing.expect(mem.eql(u8, n, "_bindcheck_sum") or mem.eql(u8, n, "_bw_f"));
        // only the trie, the symbol types and the hashes changed
        var diff: usize = 0;
        for (file, fx.data) |x, y| diff += @intFromBool(x != y);
        try testing.expect(diff > 0 and diff < 4096);
        if (r.pages > 0) try testing.expect(try signatureHolds(a, file));
        if (mem.eql(u8, fx.name, "arm64")) try testing.expect(r.pages > 0);
        // a second pass changes nothing
        const again = try a.dupe(u8, file);
        _ = try restrict(a, again, &.{ "bindcheck_sum", "bw_f" }, &missing);
        try testing.expectEqualSlices(u8, file, again);
    }
}

test "a listed name the dylib does not export fails" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const file = try a.dupe(u8, fixtures[0].data);
    var missing: std.ArrayList([]const u8) = .empty;
    try testing.expectError(error.NotExported, restrict(a, file, &.{ "bindcheck_sum", "dgemm_" }, &missing));
    try testing.expectEqual(@as(usize, 1), missing.items.len);
    try testing.expectEqualStrings("dgemm_", missing.items[0]);
}

test "--drop: the listed names and patterns go, every other export stays, an unknown name is no error" {
    for (fixtures) |fx| {
        var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const file = try a.dupe(u8, fx.data);
        const before = try exportsOf(a, file);
        const n_before = before.count();
        try testing.expect(before.contains("_bindcheck_sum") and before.contains("_bw_f"));
        const r = try drop(a, file, &.{ "bindcheck_sum", "not_in_the_dylib", "_*dso_hand*" });
        try testing.expectEqual(n_before, r.exported);
        try testing.expectEqual(n_before - 2, r.kept);
        const after = try exportsOf(a, file);
        try testing.expectEqual(n_before - 2, after.count());
        try testing.expect(!after.contains("_bindcheck_sum") and !after.contains("___dso_handle"));
        try testing.expect(after.contains("_bw_f") and after.contains("__mh_dylib_header"));
        for (try externsOf(a, file)) |n| try testing.expect(!mem.eql(u8, n, "_bindcheck_sum") and !mem.eql(u8, n, "___dso_handle"));
        if (r.pages > 0) try testing.expect(try signatureHolds(a, file));
    }
    try testing.expect(glob("*St3__1*", "_ZNSt3__16vectorIiE"));
    try testing.expect(glob("_Znwm*", "_Znwm"));
    try testing.expect(!glob("_Znwm*", "x_Znwm"));
}

test "not a dylib" {
    var buf: [64]u8 = @splat(0);
    var missing: std.ArrayList([]const u8) = .empty;
    try testing.expectError(error.NotMachO64, restrict(testing.allocator, &buf, &.{}, &missing));
}
