//! The Mach-O bind check (b16 T2; F-macho-addend, N15-25; B16-D6 to D9):
//! zig 0.17.1's Mach-O linker writes the bind and weak-bind opcodes with
//! SET_ADDEND only when the symbol changes and restarts its own addend at
//! 0 per segment, while dyld keeps the last one (src/link/MachO/dyld_info/
//! bind.zig). A data pointer bound by dyld then loads as the symbol plus
//! another slot's addend: an exported weak definition (C++ inline or
//! template static members, C weak data, explicitly instantiated vtables)
//! or an import reached at several offsets (an `-undefined
//! dynamic_lookup` package .so). Both zigs, both arches; Apple ld is right.
//!
//! This replays an image's LC_DYLD_INFO bind, weak-bind and lazy-bind
//! streams as dyld does (BindOpcodes::forEachBind: symbol, type, ordinal
//! and addend persist across SET_SYMBOL and SET_SEGMENT_AND_OFFSET; DONE
//! ends a non-lazy stream; a lazy one goes on past it) and compares, per
//! bound pointer slot, the addend dyld applies with the one the linker
//! stored in the slot: for a symbol defined in the image (exports trie,
//! else an N_SECT symbol) the stored value less the symbol's address; for
//! an import the stored value (zig leaves the object's addend in an import
//! slot; its GOT slots hold 0); a __la_symbol_ptr slot wants 0. A port of
//! b15/macho-verify's bindcheck.py, with its verdicts for a mismatch:
//!   corrupt       the slot points into (or one past) the bound symbol, or
//!                 is an import's or a lazy pointer's: dyld writes another
//!                 pointer
//!   stub-ok       the slot holds a __stubs entry (zig points a slot at a
//!                 weak function defined in the image through its stub)
//!                 and the stream's addend is 0: dyld writes the function
//!   stub-corrupt  the same with another addend
//!   dup-ok        it points into another symbol of the same name at the
//!                 stream's offset; dup-corrupt at another offset
//!   unknown       none of the above
//! Images with LC_DYLD_CHAINED_FIXUPS (Apple ld's default; zig writes
//! none) have no opcode streams and are not checked.
//!
//! main.zig runs `afterLink` on every macOS link rzig does (zig-cc,
//! zig-cxx, zig-fc's links, rzig build's, rustc's): a corrupt slot fails
//! the link, the output is deleted and rzig exits 1 (B16-D6);
//! R_ZIG_MACHO_BINDCHECK=0 skips the check. A slot it cannot classify is
//! a warning (B16-D8). `rzig bindcheck <file|dir>...` checks images
//! already linked: R's own, from build.zig (B16-D7), or any.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const Ctx = @import("Ctx.zig");
const cmdline = @import("cmdline.zig");
const response = @import("response.zig");
const stdio = @import("stdio.zig");

/// Whether links are checked at all. Turned off by an explicit change
/// here when a zig that writes every addend is pinned (B16-D9), not by
/// the zig's version.
pub const links_checked = true;

/// The switch that skips the link check: on when unset, else onoff.zig's
/// rule (0, false, no or empty: off).
pub const switch_name = "R_ZIG_MACHO_BINDCHECK";

/// The record the messages name.
const record = "F-macho-addend";

const FAT_MAGIC: u32 = 0xCAFEBABE;
const FAT_MAGIC_64: u32 = 0xCAFEBABF;
const MH_MAGIC_64: u32 = 0xFEEDFACF;
const MH_EXECUTE: u32 = 2;
const MH_DYLIB: u32 = 6;
const MH_BUNDLE: u32 = 8;
const LC_SEGMENT_64: u32 = 0x19;
const LC_SYMTAB: u32 = 0x2;
const LC_DYLD_INFO: u32 = 0x22;
const LC_DYLD_INFO_ONLY: u32 = 0x80000022;
const LC_DYLD_EXPORTS_TRIE: u32 = 0x80000033;
const LC_DYLD_CHAINED_FIXUPS: u32 = 0x80000034;
const LC_BUILD_VERSION: u32 = 0x32;
const LC_LOAD_DYLIB: u32 = 0xC;
const LC_LOAD_WEAK_DYLIB: u32 = 0x80000018;
const LC_REEXPORT_DYLIB: u32 = 0x8000001F;
const LC_LAZY_LOAD_DYLIB: u32 = 0x20;
const LC_LOAD_UPWARD_DYLIB: u32 = 0x80000023;
const S_NON_LAZY_SYMBOL_POINTERS: u8 = 0x6;
const S_LAZY_SYMBOL_POINTERS: u8 = 0x7;
const S_SYMBOL_STUBS: u8 = 0x8;
const N_STAB: u8 = 0xE0;
const N_TYPE: u8 = 0x0E;
const N_EXT: u8 = 0x01;
const N_SECT: u8 = 0x0E;
const BIND_TYPE_POINTER: u8 = 1;

pub const Error = error{Malformed} || Allocator.Error;

/// Whether `d` starts as a Mach-O file this reads: a 64-bit image, or a
/// fat file.
pub fn isMachO(d: []const u8) bool {
    if (d.len < 4) return false;
    const be = mem.readInt(u32, d[0..4], .big);
    return be == FAT_MAGIC or be == FAT_MAGIC_64 or mem.readInt(u32, d[0..4], .little) == MH_MAGIC_64;
}

/// The 64-bit images of a thin or fat file: each from its header to the
/// end of the file. None for another file (0xCAFEBABE is also a Java
/// class file: more than 32 slices is one).
pub fn slices(a: Allocator, d: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (d.len < 8) return out.items;
    const be = mem.readInt(u32, d[0..4], .big);
    if (be == FAT_MAGIC or be == FAT_MAGIC_64) {
        const n = mem.readInt(u32, d[4..8], .big);
        if (n == 0 or n > 32) return out.items;
        for (0..n) |k| {
            const off: u64 = if (be == FAT_MAGIC)
                rd(u32, d, 8 + 20 * k + 8, .big) catch return out.items
            else
                rd(u64, d, 8 + 32 * k + 8, .big) catch return out.items;
            if (off + 32 <= d.len and (rd(u32, d, off, .little) catch 0) == MH_MAGIC_64) try out.append(a, d[@intCast(off)..]);
        }
        return out.items;
    }
    if (mem.readInt(u32, d[0..4], .little) == MH_MAGIC_64) try out.append(a, d);
    return out.items;
}

fn rd(comptime T: type, d: []const u8, at: u64, endian: std.builtin.Endian) error{Malformed}!T {
    const n = @sizeOf(T);
    const i = std.math.cast(usize, at) orelse return error.Malformed;
    if (i > d.len or d.len - i < n) return error.Malformed;
    return mem.readInt(T, d[i..][0..n], endian);
}

fn le(comptime T: type, d: []const u8, at: u64) error{Malformed}!T {
    return rd(T, d, at, .little);
}

/// A NUL-terminated string at `at`, or null when there is none.
fn cstr(d: []const u8, at: u64) ?struct { s: []const u8, next: u64 } {
    const i = std.math.cast(usize, at) orelse return null;
    if (i >= d.len) return null;
    const j = mem.findScalarPos(u8, d, i, 0) orelse return null;
    return .{ .s = d[i..j], .next = j + 1 };
}

/// A 16-byte name field, up to its first NUL.
fn name16(d: []const u8, at: u64) error{Malformed}![]const u8 {
    const i = std.math.cast(usize, at) orelse return error.Malformed;
    if (i > d.len or d.len - i < 16) return error.Malformed;
    const f = d[i..][0..16];
    return f[0 .. mem.findScalar(u8, f, 0) orelse 16];
}

const Leb = struct { v: u64, next: u64 };

fn uleb(d: []const u8, at: u64, end: u64) error{Malformed}!Leb {
    var r: u64 = 0;
    var s: u32 = 0;
    var i = at;
    while (true) {
        if (i >= end or i >= d.len) return error.Malformed;
        const c = d[@intCast(i)];
        i += 1;
        if (s < 64) r |= @as(u64, c & 0x7F) << @intCast(s);
        s += 7;
        if (c < 0x80) return .{ .v = r, .next = i };
    }
}

fn sleb(d: []const u8, at: u64, end: u64) error{Malformed}!struct { v: i64, next: u64 } {
    var r: u64 = 0;
    var s: u32 = 0;
    var i = at;
    while (true) {
        if (i >= end or i >= d.len) return error.Malformed;
        const c = d[@intCast(i)];
        i += 1;
        if (s < 64) r |= @as(u64, c & 0x7F) << @intCast(s);
        s += 7;
        if (c < 0x80) {
            if (c & 0x40 != 0 and s < 64) r |= ~@as(u64, 0) << @intCast(s);
            return .{ .v = @bitCast(r), .next = i };
        }
    }
}

const Seg = struct { name: []const u8, vmaddr: u64, fileoff: u64, filesize: u64 };
const Sect = struct { addr: u64, end: u64, seg: []const u8, name: []const u8, typ: u8 };
const Sym = struct { addr: u64, name: []const u8 };

pub const Image = struct {
    d: []const u8,
    cpu: u32,
    ftype: u32,
    /// load-command order: dyld's segment index
    segs: []const Seg,
    /// by address
    sects: []const Sect,
    dyld_info: ?[10]u32 = null,
    exports_trie: ?[2]u32 = null,
    chained: bool = false,
    symtab: ?[4]u32 = null,
    /// LC_BUILD_VERSION's tools, as `<tool>-<x.y.z>`
    tools: []const []const u8,
    /// the libraries it loads (LC_LOAD_DYLIB and its weak, reexport,
    /// lazy and upward forms), as named: libcxx_guard.zig's tripwire
    dylibs: []const []const u8 = &.{},
    base_addr: u64 = 0,
    /// name -> address: the exports trie's regular and weak exports
    exports: std.StringHashMapUnmanaged(u64) = .empty,
    /// name -> address of an N_SECT symbol: an external one, else the
    /// first local one
    defined: std.StringHashMapUnmanaged(u64) = .empty,
    /// every N_SECT symbol by (address, name): what an address is in
    syms: []const Sym = &.{},

    pub fn arch(img: *const Image, a: Allocator) Allocator.Error![]const u8 {
        return switch (img.cpu) {
            0x01000007 => "x86_64",
            0x0100000C => "arm64",
            else => std.fmt.allocPrint(a, "0x{x}", .{img.cpu}),
        };
    }

    pub fn linkable(img: *const Image) bool {
        return img.ftype == MH_EXECUTE or img.ftype == MH_DYLIB or img.ftype == MH_BUNDLE;
    }

    fn sectionOf(img: *const Image, addr: u64) ?Sect {
        // the last section starting at or before addr (bisect_right - 1)
        var lo: usize = 0;
        var hi: usize = img.sects.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (img.sects[mid].addr <= addr) lo = mid + 1 else hi = mid;
        }
        if (lo == 0) return null;
        const s = img.sects[lo - 1];
        return if (addr < s.end) s else null;
    }

    /// The index of the first symbol above `addr`.
    fn symsAbove(img: *const Image, addr: u64) usize {
        var lo: usize = 0;
        var hi: usize = img.syms.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (img.syms[mid].addr <= addr) lo = mid + 1 else hi = mid;
        }
        return lo;
    }

    /// The symbol `addr` is in (the last one at or below it), and the
    /// offset into it.
    fn container(img: *const Image, addr: u64) ?struct { sym: Sym, off: u64 } {
        const k = img.symsAbove(addr);
        if (k == 0) return null;
        const s = img.syms[k - 1];
        return .{ .sym = s, .off = addr - s.addr };
    }

    /// Bytes from `addr` to the next symbol above it: a size estimate.
    fn extent(img: *const Image, addr: u64) ?u64 {
        if (img.syms.len == 0) return null;
        const k = img.symsAbove(addr);
        return if (k < img.syms.len) img.syms[k].addr - addr else null;
    }

    fn readSlot(img: *const Image, seg: Seg, segoff: u64) error{Malformed}!?u64 {
        if (segoff +| 8 > seg.filesize) return null; // zero-fill
        return try le(u64, img.d, seg.fileoff +| segoff);
    }
};

/// The image whose header is at the start of `d` (a slice from `slices`).
pub fn parse(a: Allocator, d: []const u8) Error!Image {
    if ((try le(u32, d, 0)) != MH_MAGIC_64) return error.Malformed;
    var img: Image = .{ .d = d, .cpu = try le(u32, d, 4), .ftype = try le(u32, d, 12), .segs = &.{}, .sects = &.{}, .tools = &.{} };
    const ncmds = try le(u32, d, 16);
    var segs: std.ArrayList(Seg) = .empty;
    var sects: std.ArrayList(Sect) = .empty;
    var tools: std.ArrayList([]const u8) = .empty;
    var dylibs: std.ArrayList([]const u8) = .empty;
    var p: u64 = 32;
    for (0..ncmds) |_| {
        const cmd = try le(u32, d, p);
        const size = try le(u32, d, p + 4);
        if (size < 8) return error.Malformed;
        switch (cmd) {
            LC_SEGMENT_64 => {
                try segs.append(a, .{
                    .name = try name16(d, p + 8),
                    .vmaddr = try le(u64, d, p + 24),
                    .fileoff = try le(u64, d, p + 40),
                    .filesize = try le(u64, d, p + 48),
                });
                const nsects = try le(u32, d, p + 64);
                var q = p + 72;
                for (0..nsects) |_| {
                    const addr = try le(u64, d, q + 32);
                    try sects.append(a, .{
                        .addr = addr,
                        .end = addr +% try le(u64, d, q + 40),
                        .name = try name16(d, q),
                        .seg = try name16(d, q + 16),
                        .typ = @truncate(try le(u32, d, q + 64)),
                    });
                    q += 80;
                }
            },
            LC_DYLD_INFO, LC_DYLD_INFO_ONLY => {
                var v: [10]u32 = undefined;
                for (&v, 0..) |*x, k| x.* = try le(u32, d, p + 8 + 4 * k);
                img.dyld_info = v;
            },
            LC_DYLD_EXPORTS_TRIE => img.exports_trie = .{ try le(u32, d, p + 8), try le(u32, d, p + 12) },
            LC_DYLD_CHAINED_FIXUPS => img.chained = true,
            LC_SYMTAB => img.symtab = .{ try le(u32, d, p + 8), try le(u32, d, p + 12), try le(u32, d, p + 16), try le(u32, d, p + 20) },
            LC_BUILD_VERSION => {
                const ntools = try le(u32, d, p + 20);
                for (0..ntools) |t| {
                    const tool = try le(u32, d, p + 24 + 8 * t);
                    const ver = try le(u32, d, p + 28 + 8 * t);
                    try tools.append(a, try std.fmt.allocPrint(a, "{s}-{d}.{d}.{d}", .{ toolName(a, tool) catch "tool", ver >> 16, (ver >> 8) & 0xFF, ver & 0xFF }));
                }
            },
            LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_UPWARD_DYLIB => {
                // dylib_command: the name's offset in the command, the
                // name NUL-terminated within it
                const off = try le(u32, d, p + 8);
                if (off >= size or p + size > d.len) return error.Malformed;
                const cmd_bytes = d[@intCast(p)..@intCast(p + size)];
                const end = mem.findScalarPos(u8, cmd_bytes, off, 0) orelse return error.Malformed;
                try dylibs.append(a, cmd_bytes[off..end]);
            },
            else => {},
        }
        p += size;
    }
    mem.sort(Sect, sects.items, {}, sectLess);
    img.segs = segs.items;
    img.sects = sects.items;
    img.tools = tools.items;
    img.dylibs = dylibs.items;
    for (img.segs) |s| if (s.fileoff == 0 and s.filesize > 0) {
        img.base_addr = s.vmaddr;
        break;
    };
    try loadSymbols(a, &img);
    return img;
}

fn toolName(a: Allocator, tool: u32) Allocator.Error![]const u8 {
    return switch (tool) {
        1 => "clang",
        2 => "swift",
        3 => "ld",
        4 => "lld",
        5 => "zig",
        6 => "airlld",
        7 => "airnt",
        8 => "airnt-plugin",
        9 => "airpack",
        11 => "gpuarchiver",
        12 => "metal-framebuffer",
        else => std.fmt.allocPrint(a, "tool{d}", .{tool}),
    };
}

fn sectLess(_: void, x: Sect, y: Sect) bool {
    if (x.addr != y.addr) return x.addr < y.addr;
    if (x.end != y.end) return x.end < y.end;
    switch (mem.order(u8, x.seg, y.seg)) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    }
    switch (mem.order(u8, x.name, y.name)) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    }
    return x.typ < y.typ;
}

fn symLess(_: void, x: Sym, y: Sym) bool {
    if (x.addr != y.addr) return x.addr < y.addr;
    return mem.order(u8, x.name, y.name) == .lt;
}

fn loadSymbols(a: Allocator, img: *Image) Error!void {
    if (img.exports_trie) |t| {
        try walkTrie(a, img, t[0], t[1]);
    } else if (img.dyld_info) |di| {
        if (di[9] != 0) try walkTrie(a, img, di[8], di[9]);
    }
    const st = img.symtab orelse return;
    const symoff, const nsyms, const stroff, _ = st;
    var ext: std.StringHashMapUnmanaged(u64) = .empty;
    var syms: std.ArrayList(Sym) = .empty;
    for (0..nsyms) |k| {
        const at = @as(u64, symoff) + 16 * k;
        const strx = try le(u32, img.d, at);
        const ntype = try le(u8, img.d, at + 4);
        const value = try le(u64, img.d, at + 8);
        if (ntype & N_STAB != 0 or ntype & N_TYPE != N_SECT) continue;
        const name = (cstr(img.d, @as(u64, stroff) + strx) orelse continue).s;
        const r = try (if (ntype & N_EXT != 0) &ext else &img.defined).getOrPut(a, name);
        if (!r.found_existing) r.value_ptr.* = value;
        try syms.append(a, .{ .addr = value, .name = name });
    }
    // an external definition over a local one of the same name
    var it = ext.iterator();
    while (it.next()) |e| try img.defined.put(a, e.key_ptr.*, e.value_ptr.*);
    mem.sort(Sym, syms.items, {}, symLess);
    img.syms = syms.items;
}

fn walkTrie(a: Allocator, img: *Image, off: u32, size: u32) Error!void {
    const d = img.d;
    const start: u64 = off;
    const end: u64 = start + size;
    const Node = struct { at: u64, prefix: []const u8 };
    var stack: std.ArrayList(Node) = .empty;
    var seen: std.AutoHashMapUnmanaged(u64, void) = .empty;
    try stack.append(a, .{ .at = start, .prefix = "" });
    while (stack.pop()) |node| {
        if (node.at >= end) continue;
        if ((try seen.getOrPut(a, node.at)).found_existing) continue;
        const tsize = try uleb(d, node.at, end);
        var i = tsize.next;
        if (tsize.v != 0) {
            const flags = try uleb(d, i, end);
            if (flags.v & 0x08 == 0) { // not a re-export
                var addr = (try uleb(d, flags.next, end)).v;
                if (flags.v & 0x3 != 2) addr +%= img.base_addr; // not absolute
                try img.exports.put(a, node.prefix, addr);
            }
        }
        i +|= tsize.v;
        const nchild = try le(u8, d, i);
        i += 1;
        for (0..nchild) |_| {
            const edge = cstr(d, i) orelse return error.Malformed;
            const child = try uleb(d, edge.next, end);
            i = child.next;
            try stack.append(a, .{ .at = start +% child.v, .prefix = try mem.concat(a, u8, &.{ node.prefix, edge.s }) });
        }
    }
}

pub const Stream = enum {
    bind,
    weak,
    lazy,

    fn name(s: Stream) []const u8 {
        return @tagName(s);
    }
};

const Entry = struct {
    stream: Stream,
    seg_index: usize,
    segoff: u64,
    addr: u64,
    sym: ?[]const u8,
    ordinal: i64,
    typ: u8,
    addend: i64,
    /// the segment index current when SET_ADDEND last ran
    aseg: ?usize,
    /// SET_ADDEND opcodes run so far
    nset: u64,
    // what the file holds (`classify`)
    sect: ?Sect = null,
    stored: ?u64 = null,
    S: ?u64 = null,
    target: Target = .import,
    file_addend: ?i64 = null,
};

pub const Target = enum {
    def,
    import,
    lazyptr,

    fn name(t: Target) []const u8 {
        return @tagName(t);
    }
};

/// The bound slots of one stream, in dyld's order.
fn replay(a: Allocator, img: *const Image, stream: Stream) Error![]Entry {
    var out: std.ArrayList(Entry) = .empty;
    const di = img.dyld_info orelse return out.items;
    const off: u64, const size: u64 = switch (stream) {
        .bind => .{ di[2], di[3] },
        .weak => .{ di[4], di[5] },
        .lazy => .{ di[6], di[7] },
    };
    if (size == 0) return out.items;
    const d = img.d;
    var p = off;
    const end = off + size;
    const lazy = stream == .lazy;
    var st: Entry = .{
        .stream = stream,
        .seg_index = 0,
        .segoff = 0,
        .addr = 0,
        .sym = null,
        .ordinal = if (stream == .weak) -3 else 0,
        .typ = if (lazy) BIND_TYPE_POINTER else 0,
        .addend = 0,
        .aseg = null,
        .nset = 0,
    };
    const ptr: u64 = 8;
    while (p < end) {
        const byte = try le(u8, d, p);
        const imm = byte & 0x0F;
        p += 1;
        switch (byte & 0xF0) {
            0x00 => if (!lazy) break, // DONE
            0x10 => st.ordinal = imm, // SET_DYLIB_ORDINAL_IMM
            0x20 => { // SET_DYLIB_ORDINAL_ULEB
                const v = try uleb(d, p, end);
                st.ordinal = @bitCast(v.v);
                p = v.next;
            },
            0x30 => st.ordinal = if (imm == 0) 0 else @as(i64, imm | 0xF0) - 256, // SET_DYLIB_SPECIAL_IMM
            0x40 => { // SET_SYMBOL_TRAILING_FLAGS_IMM
                const s = cstr(d, p) orelse return error.Malformed;
                st.sym = s.s;
                p = s.next;
            },
            0x50 => st.typ = imm, // SET_TYPE_IMM
            0x60 => { // SET_ADDEND_SLEB
                const v = try sleb(d, p, end);
                st.addend = v.v;
                p = v.next;
                st.aseg = st.seg_index;
                st.nset += 1;
            },
            0x70 => { // SET_SEGMENT_AND_OFFSET_ULEB
                st.seg_index = imm;
                const v = try uleb(d, p, end);
                st.segoff = v.v;
                p = v.next;
            },
            0x80 => { // ADD_ADDR_ULEB
                const v = try uleb(d, p, end);
                st.segoff +%= v.v;
                p = v.next;
            },
            0x90 => { // DO_BIND
                try out.append(a, try entry(img, st));
                st.segoff +%= ptr;
            },
            0xA0 => { // DO_BIND_ADD_ADDR_ULEB
                try out.append(a, try entry(img, st));
                const v = try uleb(d, p, end);
                st.segoff +%= v.v +% ptr;
                p = v.next;
            },
            0xB0 => { // DO_BIND_ADD_ADDR_IMM_SCALED
                try out.append(a, try entry(img, st));
                st.segoff +%= @as(u64, imm) * ptr + ptr;
            },
            0xC0 => { // DO_BIND_ULEB_TIMES_SKIPPING_ULEB
                const count = try uleb(d, p, end);
                const skip = try uleb(d, count.next, end);
                p = skip.next;
                // a count past the stream's own slots is no image's
                if (count.v > img.d.len / 8 + 1) return error.Malformed;
                for (0..@intCast(count.v)) |_| {
                    try out.append(a, try entry(img, st));
                    st.segoff +%= skip.v +% ptr;
                }
            },
            else => return error.Malformed, // THREADED (arm64e) or unknown
        }
    }
    return out.items;
}

fn entry(img: *const Image, st: Entry) error{Malformed}!Entry {
    if (st.seg_index >= img.segs.len) return error.Malformed;
    var e = st;
    e.addr = img.segs[st.seg_index].vmaddr +% st.segoff;
    return e;
}

pub const Cause = enum {
    none,
    same_symbol,
    segment_carry,
    other,

    pub fn name(c: Cause) []const u8 {
        return switch (c) {
            .none => "-",
            .same_symbol => "same-symbol",
            .segment_carry => "segment-carry",
            .other => "other",
        };
    }
};

pub const Verdict = enum {
    none,
    corrupt,
    stub_ok,
    stub_corrupt,
    dup_ok,
    dup_corrupt,
    unknown,

    pub fn name(v: Verdict) []const u8 {
        return switch (v) {
            .none => "-",
            .corrupt => "corrupt",
            .stub_ok => "stub-ok",
            .stub_corrupt => "stub-corrupt",
            .dup_ok => "dup-ok",
            .dup_corrupt => "dup-corrupt",
            .unknown => "unknown",
        };
    }

    /// A slot dyld loads wrong: what fails a link.
    pub fn wrong(v: Verdict) bool {
        return v == .corrupt or v == .stub_corrupt or v == .dup_corrupt;
    }
};

pub const Stats = struct {
    bind: u64 = 0,
    weak: u64 = 0,
    lazy: u64 = 0,
    checked: u64 = 0,
    ok: u64 = 0,
    mismatch: u64 = 0,
    mm_bind: u64 = 0,
    mm_weak: u64 = 0,
    mm_lazy: u64 = 0,
    mm_got: u64 = 0,
    unchecked: u64 = 0,
    verdicts: std.EnumArray(Verdict, u64) = .initFill(0),

    /// Slots that fail a link.
    pub fn wrong(s: *const Stats) u64 {
        return s.verdicts.get(.corrupt) + s.verdicts.get(.stub_corrupt) + s.verdicts.get(.dup_corrupt);
    }
};

/// One checked slot: a mismatch, or any with `all`.
pub const Row = struct {
    stream: Stream,
    seg: []const u8,
    /// `<segment>,<section>`, or `?`
    sect: []const u8,
    addr: u64,
    sym: ?[]const u8,
    target: Target,
    ordinal: i64,
    S: ?u64,
    /// null: in zero-fill
    stored: ?u64,
    file_addend: i64,
    stream_addend: i64,
    bad: bool,
    cause: Cause,
    /// the slots of this symbol in this segment, and their file addends
    group_n: usize,
    pattern: []const u8,
    extent: ?u64,
    /// `<symbol>+<offset>` the slot is in
    container: []const u8,
    verdict: Verdict,
    true_addend: ?i64,
    /// what the stored value points into
    stored_container: []const u8,
};

pub const Result = struct {
    stats: Stats = .{},
    rows: []const Row = &.{},
};

/// Every bind of `img` replayed and checked; rows for the mismatches, or
/// for every checked slot with `all`. An image with chained fixups or
/// without LC_DYLD_INFO: nothing.
pub fn check(a: Allocator, img: *const Image, all: bool) Error!Result {
    var res: Result = .{};
    if (img.chained or img.dyld_info == null) return res;
    var rows: std.ArrayList(Row) = .empty;
    const st = &res.stats;
    for ([_]Stream{ .bind, .weak, .lazy }) |stream| {
        const entries = try replay(a, img, stream);
        switch (stream) {
            .bind => st.bind = entries.len,
            .weak => st.weak = entries.len,
            .lazy => st.lazy = entries.len,
        }
        // what the file stores, per slot
        for (entries) |*e| {
            e.sect = img.sectionOf(e.addr);
            e.stored = try img.readSlot(img.segs[e.seg_index], e.segoff);
            // a weak bind, and a SELF or FLAT_LOOKUP one, may target a
            // definition here; a dylib's ordinal or the executable's is an
            // import
            if (stream == .weak or e.ordinal == 0 or e.ordinal == -2) if (e.sym) |s| {
                e.S = img.exports.get(s) orelse img.defined.get(s);
            };
            const stype: ?u8 = if (e.sect) |s| s.typ else null;
            if (stype == S_LAZY_SYMBOL_POINTERS or stream == .lazy) {
                e.target = .lazyptr;
                e.file_addend = 0;
            } else if (e.S) |S| {
                e.target = .def;
                if (e.stored) |v| e.file_addend = @bitCast(v -% S);
            } else {
                e.target = .import;
                if (e.stored) |v| e.file_addend = @bitCast(v);
            }
        }
        var groups: ?std.StringHashMapUnmanaged(Group) = null;
        var run_key: ?Key = null;
        var run_nset_end: u64 = 0;
        var run_first_faddend: i64 = 0;
        var run_first_cause: Cause = .none;
        for (entries) |e| {
            if (e.typ != BIND_TYPE_POINTER) {
                st.unchecked += 1;
                continue;
            }
            const faddend = e.file_addend orelse {
                st.unchecked += 1;
                continue;
            };
            st.checked += 1;
            const bad = faddend != e.addend;
            // a run: consecutive slots of one (segment, symbol) under one
            // SET_ADDEND
            const key: Key = .{ .seg = e.seg_index, .sym = e.sym };
            const run_first = run_key == null or !run_key.?.eql(key) or e.nset != run_nset_end;
            if (run_first) {
                run_key = key;
                run_first_faddend = faddend;
                run_first_cause = .none;
            }
            run_nset_end = e.nset;
            var cause: Cause = .none;
            if (bad) {
                if (run_first) {
                    cause = if (e.aseg != null and e.aseg.? != e.seg_index) .segment_carry else .other;
                    run_first_cause = cause;
                } else if (e.addend == run_first_faddend) {
                    cause = .same_symbol;
                } else if (run_first_cause == .segment_carry) {
                    cause = .segment_carry;
                } else {
                    cause = .other;
                }
                st.mismatch += 1;
                switch (stream) {
                    .bind => st.mm_bind += 1,
                    .weak => st.mm_weak += 1,
                    .lazy => st.mm_lazy += 1,
                }
                if (e.sect) |s| if (s.typ == S_NON_LAZY_SYMBOL_POINTERS or mem.eql(u8, s.name, "__got")) {
                    st.mm_got += 1;
                };
            } else {
                st.ok += 1;
            }
            var verdict: Verdict = .none;
            var true_addend: ?i64 = null;
            var sc: []const u8 = "";
            if (bad) {
                if (e.target != .def) {
                    verdict = .corrupt;
                    true_addend = faddend;
                } else {
                    // a def's file addend is the stored value's
                    const S = e.S.?;
                    const stored = e.stored.?;
                    const ext = img.extent(S);
                    const cont = img.container(stored);
                    if (cont) |c| sc = try std.fmt.allocPrint(a, "{s}+{d}", .{ c.sym.name, c.off });
                    const vsec = img.sectionOf(stored);
                    if (ext != null and faddend >= 0 and @as(u64, @intCast(faddend)) <= ext.?) {
                        verdict = .corrupt;
                        true_addend = faddend;
                    } else if (vsec != null and vsec.?.typ == S_SYMBOL_STUBS) {
                        // dyld writes S + the stream's addend: the
                        // function when that is 0
                        true_addend = 0;
                        verdict = if (e.addend == 0) .stub_ok else .stub_corrupt;
                        sc = try std.fmt.allocPrint(a, "{s},{s}+{d}", .{ vsec.?.seg, vsec.?.name, stored - vsec.?.addr });
                    } else if (cont != null and e.sym != null and mem.eql(u8, cont.?.sym.name, e.sym.?)) {
                        true_addend = @bitCast(cont.?.off);
                        verdict = if (true_addend.? == e.addend) .dup_ok else .dup_corrupt;
                    } else {
                        verdict = .unknown;
                    }
                }
                st.verdicts.getPtr(verdict).* += 1;
            }
            if (bad or all) {
                if (groups == null) groups = try groupsOf(a, entries);
                const g = groups.?.get(try groupKey(a, e.seg_index, e.sym)).?;
                const cont = img.container(e.addr);
                try rows.append(a, .{
                    .stream = stream,
                    .seg = img.segs[e.seg_index].name,
                    .sect = if (e.sect) |s| try std.fmt.allocPrint(a, "{s},{s}", .{ s.seg, s.name }) else "?",
                    .addr = e.addr,
                    .sym = e.sym,
                    .target = e.target,
                    .ordinal = e.ordinal,
                    .S = e.S,
                    .stored = e.stored,
                    .file_addend = faddend,
                    .stream_addend = e.addend,
                    .bad = bad,
                    .cause = cause,
                    .group_n = g.n,
                    .pattern = g.pattern,
                    .extent = if (e.S) |S| img.extent(S) else null,
                    .container = if (cont) |c| try std.fmt.allocPrint(a, "{s}+{d}", .{ c.sym.name, c.off }) else "",
                    .verdict = verdict,
                    .true_addend = true_addend,
                    .stored_container = sc,
                });
            }
        }
    }
    res.rows = rows.items;
    return res;
}

/// The slots of one (segment, symbol) in a stream, and their distinct
/// file addends, the first 8 in order (bindcheck.py's pattern).
const Group = struct { n: usize, pattern: []const u8 };

fn groupKey(a: Allocator, seg: usize, sym: ?[]const u8) Allocator.Error![]const u8 {
    return if (sym) |s| std.fmt.allocPrint(a, "{d}\x00{s}", .{ seg, s }) else std.fmt.allocPrint(a, "{d}\x01", .{seg});
}

fn groupsOf(a: Allocator, entries: []const Entry) Allocator.Error!std.StringHashMapUnmanaged(Group) {
    const Acc = struct { n: usize = 0, addends: std.ArrayList(i64) = .empty };
    var acc: std.StringHashMapUnmanaged(Acc) = .empty;
    for (entries) |x| {
        const r = try acc.getOrPut(a, try groupKey(a, x.seg_index, x.sym));
        if (!r.found_existing) r.value_ptr.* = .{};
        r.value_ptr.n += 1;
        if (x.file_addend) |f| if (mem.findScalar(i64, r.value_ptr.addends.items, f) == null) try r.value_ptr.addends.append(a, f);
    }
    var out: std.StringHashMapUnmanaged(Group) = .empty;
    var it = acc.iterator();
    while (it.next()) |kv| {
        const xs = kv.value_ptr.addends.items;
        mem.sort(i64, xs, {}, std.sort.asc(i64));
        var pattern: std.ArrayList(u8) = .empty;
        for (xs[0..@min(8, xs.len)], 0..) |f, k| try pattern.print(a, "{s}{d}", .{ if (k == 0) "" else ",", f });
        if (xs.len > 8) try pattern.print(a, ",..({d})", .{xs.len});
        try out.put(a, kv.key_ptr.*, .{ .n = kv.value_ptr.n, .pattern = pattern.items });
    }
    return out;
}

const Key = struct {
    seg: usize,
    sym: ?[]const u8,

    fn eql(x: Key, y: Key) bool {
        return x.seg == y.seg and optEql(x.sym, y.sym);
    }
};

fn optEql(x: ?[]const u8, y: ?[]const u8) bool {
    if (x == null or y == null) return x == null and y == null;
    return mem.eql(u8, x.?, y.?);
}

/// The line `rzig bindcheck --tsv` prints per image: bindcheck.py's
/// summary columns (`summary_header`), so the two compare by diff.
pub fn summaryLine(a: Allocator, file: []const u8, img: *const Image, st: *const Stats) Allocator.Error![]const u8 {
    const linker = if (img.tools.len == 0) "-" else try mem.join(a, ",", img.tools);
    const ft = switch (img.ftype) {
        MH_EXECUTE => "exe",
        MH_DYLIB => "dylib",
        else => "bundle",
    };
    const fix = if (img.chained) "chained" else if (img.dyld_info != null) "opcodes" else "none";
    const v = &st.verdicts;
    return std.fmt.allocPrint(a, "{s}\t{s}\t{s}\t{s}\t{s}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}", .{
        file,            try img.arch(a), ft,                   linker,         fix,                 st.bind,         st.weak,   st.lazy,
        st.checked,      st.ok,           st.mismatch,          st.mm_bind,     st.mm_weak,          st.mm_lazy,      st.mm_got, st.unchecked,
        v.get(.corrupt), v.get(.stub_ok), v.get(.stub_corrupt), v.get(.dup_ok), v.get(.dup_corrupt), v.get(.unknown),
    });
}

pub const summary_header = "file\tarch\tftype\tlinker\tfixups\tbind\tweak_bind\tlazy_bind\tchecked\tok\tmismatch\tmm_bind\tmm_weak\tmm_lazy\tmm_got\tunchecked\tcorrupt\tstub_ok\tstub_corrupt\tdup_ok\tdup_corrupt\tunknown";

pub const rows_header = "file\tarch\tstream\tsegment\tsection\taddr\tsymbol\ttarget\tordinal\tS\tstored\tfile_addend\tstream_addend\tstatus\tcause\tslots_of_sym_in_seg\taddends_of_sym_in_seg\tS_extent\tcontainer\tverdict\ttrue_addend\tstored_points_into";

/// A row as bindcheck.py's --tsv writes it (`rows_header`).
pub fn rowLine(a: Allocator, file: []const u8, arch: []const u8, r: Row) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(a, "{s}\t{s}\t{s}\t{s}\t{s}\t0x{x}\t{s}\t{s}\t{d}\t{f}\t{f}\t{d}\t{d}\t{s}\t{s}\t{d}\t{s}\t{f}\t{s}\t{s}\t{f}\t{s}", .{
        file,                       arch,                                                         r.stream.name(),       r.seg,                           r.sect,
        r.addr,                     r.sym orelse "None",                                          r.target.name(),       r.ordinal,                       optHex(r.S),
        optHex(r.stored),           r.file_addend,                                                r.stream_addend,       if (r.bad) "MISMATCH" else "ok", r.cause.name(),
        r.group_n,                  r.pattern,                                                    optDec(u64, r.extent), r.container,                     r.verdict.name(),
        optDec(i64, r.true_addend), if (r.stored_container.len == 0) "-" else r.stored_container,
    });
}

fn optHex(v: ?u64) std.fmt.Alt(?u64, struct {
    fn f(x: ?u64, w: *Io.Writer) Io.Writer.Error!void {
        if (x) |y| try w.print("0x{x}", .{y}) else try w.writeAll("-");
    }
}.f) {
    return .{ .data = v };
}

/// `+4`, `-4`, or ` (unknown)` for none.
fn signed(v: ?i64) std.fmt.Alt(?i64, struct {
    fn f(x: ?i64, w: *Io.Writer) Io.Writer.Error!void {
        if (x) |y| try w.print("{s}{d}", .{ if (y < 0) "" else "+", y }) else try w.writeAll(" (unknown)");
    }
}.f) {
    return .{ .data = v };
}

fn optDec(comptime T: type, v: ?T) std.fmt.Alt(?T, struct {
    fn f(x: ?T, w: *Io.Writer) Io.Writer.Error!void {
        if (x) |y| try w.print("{d}", .{y}) else try w.writeAll("-");
    }
}.f) {
    return .{ .data = v };
}

// ---------------------------------------------------------------------------
// The link check (main.zig)

/// Whether macOS links are checked: `links_checked`, and the switch.
pub fn enabled(ctx: *Ctx) bool {
    if (!links_checked) return false;
    if (ctx.env.get(switch_name) == null) return true;
    return ctx.on(switch_name);
}

/// The file a zig cc/c++ command writes when it links (`words`: zig's
/// arguments after its own path, `cc` first; a response file's words read
/// in place): the first standalone `-o`'s value, a joined `-o<file>`, else
/// a.out. null when it does not link: a compile, a query, no input.
pub fn linkOutput(ctx: *Ctx, words: []const []const u8) !?[]const u8 {
    if (words.len < 2) return null;
    const args = try response.expand(ctx, words[1..]);
    if (cmdline.compileOnly(args)) return null;
    for (args) |x| for ([_][]const u8{ "-fsyntax-only", "--version", "-###", "-dumpversion", "-dumpmachine" }) |q| {
        if (mem.eql(u8, x, q)) return null;
    };
    var inputs = cmdline.inputs(args);
    if (inputs.next() == null) return null;
    if (cmdline.outputIndex(args)) |i| return if (i + 1 < args.len) args[i + 1] else null;
    for (args, 0..) |x, i| {
        if (i > 0 and cmdline.takesValue(args[i - 1])) continue;
        if (x.len > 2 and mem.startsWith(u8, x, "-o") and !mem.startsWith(u8, x, "-obj")) return x[2..];
    }
    return "a.out";
}

/// After a macOS link that exited 0: `out`'s binds checked. 1 when a slot
/// would load wrong (the output deleted, why on stderr: B16-D6); 0
/// otherwise, a warning for a slot it cannot classify (B16-D8) or an
/// image it cannot read (an output that is no Mach-O image, as a -r
/// object's, is not checked).
pub fn afterLink(ctx: *Ctx, out: []const u8, trace: bool) u8 {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const data = Io.Dir.cwd().readFileAlloc(ctx.io, out, a, .unlimited) catch |err| {
        if (err != error.FileNotFound) ctx.warn("warning: cannot read {s} to check its binds ({t}): not checked", .{ out, err });
        return 0;
    };
    const r = checkData(a, data) catch |err| {
        ctx.warn("warning: cannot check {s}'s binds ({t}): not checked", .{ out, err });
        return 0;
    };
    if (trace) ctx.warn("bindcheck {s}: {d} images, {d} slots checked, {d} wrong, {d} unknown", .{ out, r.images, r.checked, r.wrong.items.len, r.unknown.items.len });
    if (r.unknown.items.len > 0) {
        ctx.warn("warning: {s}: {d} bound slot(s) the bind check cannot classify ({s}); the link goes on:", .{ out, r.unknown.items.len, record });
        report(ctx, r.unknown.items);
    }
    if (r.wrong.items.len == 0) return 0;
    ctx.warn("error: {s}: {d} bound pointer slot(s) that dyld would load wrong: zig's Mach-O linker writes a bind without its addend ({s}):", .{ out, r.wrong.items.len, record });
    report(ctx, r.wrong.items);
    Io.Dir.cwd().deleteFile(ctx.io, out) catch |err| ctx.warn("cannot remove {s}: {t}", .{ out, err });
    ctx.warn("{s} removed. Weak definitions (C++ inline or template static members, C weak data) bind correctly when hidden (-fvisibility=hidden); {s}=0 skips this check.", .{ out, switch_name });
    return 1;
}

/// Slots of one image file that fail or warn, for `afterLink` and `run`.
const Found = struct {
    images: usize = 0,
    checked: u64 = 0,
    wrong: std.ArrayList(Slot) = .empty,
    unknown: std.ArrayList(Slot) = .empty,
};

const Slot = struct { arch: []const u8, row: Row };

/// Every linkable image of a Mach-O file's data checked; nothing for
/// other data.
fn checkData(a: Allocator, data: []const u8) Error!Found {
    var f: Found = .{};
    if (!isMachO(data)) return f;
    for (try slices(a, data)) |s| {
        const img = try parse(a, s);
        if (!img.linkable()) continue;
        const r = try check(a, &img, false);
        f.images += 1;
        f.checked += r.stats.checked;
        const arch = try img.arch(a);
        for (r.rows) |row| {
            if (row.verdict.wrong()) try f.wrong.append(a, .{ .arch = arch, .row = row });
            if (row.verdict == .unknown) try f.unknown.append(a, .{ .arch = arch, .row = row });
        }
    }
    return f;
}

/// At most `report_max` slots, one line each, then how many more.
const report_max = 20;

fn report(ctx: *Ctx, slots: []const Slot) void {
    for (slots[0..@min(slots.len, report_max)]) |s| {
        const r = s.row;
        const sym = r.sym orelse "?";
        ctx.warn("  {s} {s} {s} 0x{x} {s}: wants {s}{f}, dyld writes {s}{f} ({s}, {s})", .{
            s.arch, r.stream.name(), r.sect, r.addr, sym, sym, signed(r.true_addend), sym, signed(r.stream_addend), r.verdict.name(), r.cause.name(),
        });
    }
    if (slots.len > report_max) ctx.warn("  and {d} more", .{slots.len - report_max});
}

// ---------------------------------------------------------------------------
// rzig bindcheck

const usage =
    \\usage: rzig bindcheck [--tsv | --rows | --all] <file|dir>...
    \\  Checks the bound pointer slots of Mach-O images (executables, dylibs,
    \\  bundles; directories searched, symlinks skipped) as dyld will load
    \\  them. Prints the slots that would load wrong and those it cannot
    \\  classify; exit 1 when any would load wrong, 2 for a usage error or a
    \\  file it cannot read. --tsv: a summary line per image, --rows: a line
    \\  per mismatch, --all: a line per checked slot (bindcheck.py's columns).
    \\
;

const Mode = enum { report, tsv, rows, all };

/// `rzig bindcheck`.
pub fn run(ctx: *Ctx, args: []const []const u8) !u8 {
    var mode: Mode = .report;
    var paths: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (mem.eql(u8, x, "--tsv")) {
            mode = .tsv;
        } else if (mem.eql(u8, x, "--rows")) {
            mode = .rows;
        } else if (mem.eql(u8, x, "--all")) {
            mode = .all;
        } else if (mem.eql(u8, x, "--help") or mem.eql(u8, x, "-h")) {
            try writeOut(ctx, usage);
            return 0;
        } else if (x.len > 1 and x[0] == '-') {
            ctx.warn("unknown option {s}\n{s}", .{ x, usage });
            return 2;
        } else try paths.append(ctx.arena, x);
    }
    if (paths.items.len == 0) {
        ctx.warn("no file given\n{s}", .{usage});
        return 2;
    }
    var files: std.ArrayList([]const u8) = .empty;
    var code: u8 = 0;
    for (paths.items) |p| {
        if (ctx.isDir(p)) {
            try walk(ctx, p, &files);
        } else if (ctx.isFile(p)) {
            try files.append(ctx.arena, p);
        } else {
            ctx.warn("{s}: no such file", .{p});
            code = 2;
        }
    }
    var buf: [4096]u8 = undefined;
    var w: stdio.Writer = .init(ctx.io, .stdout(), &buf);
    const out = &w.interface;
    switch (mode) {
        .tsv => try out.print("{s}\n", .{summary_header}),
        .rows, .all => try out.print("{s}\n", .{rows_header}),
        .report => {},
    }
    for (files.items) |f| {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const data = Io.Dir.cwd().readFileAlloc(ctx.io, f, a, .unlimited) catch |err| {
            ctx.warn("{s}: cannot read: {t}", .{ f, err });
            code = 2;
            continue;
        };
        if (!isMachO(data)) continue;
        for (try slices(a, data)) |s| {
            const img = parse(a, s) catch |err| {
                ctx.warn("warning: {s}: cannot check ({t})", .{ f, err });
                if (mode == .tsv) try out.print("{s}\t?\t?\t?\terror:{t}\n", .{ f, err });
                continue;
            };
            if (!img.linkable()) continue;
            const arch = try img.arch(a);
            const r = check(a, &img, mode == .all) catch |err| {
                ctx.warn("warning: {s} ({s}): cannot check ({t})", .{ f, arch, err });
                if (mode == .tsv) try out.print("{s}\t{s}\t{d}\t-\terror:{t}\n", .{ f, arch, img.ftype, err });
                continue;
            };
            if (r.stats.wrong() > 0) code = @max(code, 1);
            switch (mode) {
                .tsv => try out.print("{s}\n", .{try summaryLine(a, f, &img, &r.stats)}),
                .rows, .all => for (r.rows) |row| try out.print("{s}\n", .{try rowLine(a, f, arch, row)}),
                .report => {
                    var wrong: std.ArrayList(Slot) = .empty;
                    var unknown: std.ArrayList(Slot) = .empty;
                    for (r.rows) |row| {
                        if (row.verdict.wrong()) try wrong.append(a, .{ .arch = arch, .row = row });
                        if (row.verdict == .unknown) try unknown.append(a, .{ .arch = arch, .row = row });
                    }
                    try out.flush();
                    if (wrong.items.len > 0) {
                        ctx.warn("{s} ({s}): {d} bound pointer slot(s) that dyld would load wrong ({s}):", .{ f, arch, wrong.items.len, record });
                        report(ctx, wrong.items);
                    }
                    if (unknown.items.len > 0) {
                        ctx.warn("warning: {s} ({s}): {d} bound slot(s) it cannot classify:", .{ f, arch, unknown.items.len });
                        report(ctx, unknown.items);
                    }
                },
            }
        }
    }
    try out.flush();
    return code;
}

fn writeOut(ctx: *Ctx, text: []const u8) !void {
    try stdio.writeAll(ctx.io, .stdout(), text);
}

/// The regular files under `dir`, as bindcheck.py's os.walk lists them:
/// a directory's files by name, then its subdirectories by name;
/// symlinks skipped.
fn walk(ctx: *Ctx, dir: []const u8, files: *std.ArrayList([]const u8)) !void {
    var d = Io.Dir.cwd().openDir(ctx.io, dir, .{ .iterate = true }) catch |err| {
        ctx.warn("{s}: cannot list: {t}", .{ dir, err });
        return;
    };
    defer d.close(ctx.io);
    var names: std.ArrayList([]const u8) = .empty;
    var dirs: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (try it.next(ctx.io)) |e| {
        const name = try ctx.arena.dupe(u8, e.name);
        switch (e.kind) {
            .file => try names.append(ctx.arena, name),
            .directory => try dirs.append(ctx.arena, name),
            else => {},
        }
    }
    const lt = struct {
        fn f(_: void, x: []const u8, y: []const u8) bool {
            return mem.order(u8, x, y) == .lt;
        }
    }.f;
    mem.sort([]const u8, names.items, {}, lt);
    mem.sort([]const u8, dirs.items, {}, lt);
    const sep = if (mem.endsWith(u8, dir, "/")) "" else "/";
    for (names.items) |n| try files.append(ctx.arena, try ctx.fmt("{s}{s}{s}", .{ dir, sep, n }));
    for (dirs.items) |n| try walk(ctx, try ctx.fmt("{s}{s}{s}", .{ dir, sep, n }), files);
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

// testdata/macho-{plain,carry,hidden}-{arm64,x64}.so, from
// testdata/macho-binds.c, cross-linked on linux by conda-forge's zig
// 0.17.1 (upstream 0.17.1's checked the same, b16 T2):
//   zig cc -target <aarch64|x86_64>-macos.13.0 -O2 -fPIC [-DCARRY|-DHIDE]
//     -Wl,-S -dynamiclib -Wl,-headerpad_max_install_names
//     -undefined dynamic_lookup macho-binds.c -o <file>
// (-Wl,-S: no debug stabs, which name the build machine's paths)
// The expectations are b15/macho-verify's bindcheck.py's output for them.
const fixtures = [_]struct { name: []const u8, data: []const u8 }{
    .{ .name = "macho-plain-arm64.so", .data = @embedFile("testdata/macho-plain-arm64.so") },
    .{ .name = "macho-plain-x64.so", .data = @embedFile("testdata/macho-plain-x64.so") },
    .{ .name = "macho-carry-arm64.so", .data = @embedFile("testdata/macho-carry-arm64.so") },
    .{ .name = "macho-carry-x64.so", .data = @embedFile("testdata/macho-carry-x64.so") },
    .{ .name = "macho-hidden-arm64.so", .data = @embedFile("testdata/macho-hidden-arm64.so") },
    .{ .name = "macho-hidden-x64.so", .data = @embedFile("testdata/macho-hidden-x64.so") },
};

fn fixture(name: []const u8) []const u8 {
    for (fixtures) |f| if (mem.eql(u8, f.name, name)) return f.data;
    unreachable;
}

test "summary lines: bindcheck.py's for every fixture" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const want = [_][]const u8{
        "macho-plain-arm64.so\tarm64\tdylib\tzig-0.0.0\topcodes\t4\t5\t0\t9\t4\t5\t2\t3\t0\t0\t0\t4\t1\t0\t0\t0\t0",
        "macho-plain-x64.so\tx86_64\tdylib\tzig-0.0.0\topcodes\t4\t5\t0\t9\t4\t5\t2\t3\t0\t0\t0\t4\t1\t0\t0\t0\t0",
        "macho-carry-arm64.so\tarm64\tdylib\tzig-0.0.0\topcodes\t4\t6\t0\t10\t3\t7\t2\t5\t0\t0\t0\t6\t0\t1\t0\t0\t0",
        "macho-carry-x64.so\tx86_64\tdylib\tzig-0.0.0\topcodes\t4\t6\t0\t10\t3\t7\t2\t5\t0\t0\t0\t6\t0\t1\t0\t0\t0",
        "macho-hidden-arm64.so\tarm64\tdylib\tzig-0.0.0\topcodes\t1\t0\t0\t1\t1\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0",
        "macho-hidden-x64.so\tx86_64\tdylib\tzig-0.0.0\topcodes\t1\t0\t0\t1\t1\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0",
    };
    for (fixtures, want) |f, line| {
        const ss = try slices(a, f.data);
        try testing.expectEqual(1, ss.len);
        const img = try parse(a, ss[0]);
        const r = try check(a, &img, false);
        try testing.expectEqualStrings(line, try summaryLine(a, f.name, &img, &r.stats));
    }
}

test "rows: bindcheck.py's mismatch rows (same-symbol, segment-carry, stub-ok, stub-corrupt, lazy)" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const plain_arm64 =
        "macho-plain-arm64.so\tarm64\tbind\t__DATA\t__DATA,__const\t0x8030\t_bimp\timport\t-2\t-\t0x4\t4\t0\tMISMATCH\tsame-symbol\t3\t0,4,16\t-\t_t_i+8\tcorrupt\t4\t-\n" ++
        "macho-plain-arm64.so\tarm64\tbind\t__DATA\t__DATA,__const\t0x8038\t_bimp\timport\t-2\t-\t0x10\t16\t0\tMISMATCH\tsame-symbol\t3\t0,4,16\t-\t_t_i+16\tcorrupt\t16\t-\n" ++
        "macho-plain-arm64.so\tarm64\tweak\t__DATA\t__DATA,__const\t0x8010\t_bw_a\tdef\t-3\t0x16bc\t0x16c0\t4\t0\tMISMATCH\tsame-symbol\t3\t0,4,16\t26956\t_t_a+8\tcorrupt\t4\t_bw_a+4\n" ++
        "macho-plain-arm64.so\tarm64\tweak\t__DATA\t__DATA,__const\t0x8018\t_bw_a\tdef\t-3\t0x16bc\t0x16cc\t16\t0\tMISMATCH\tsame-symbol\t3\t0,4,16\t26956\t_t_a+16\tcorrupt\t16\t_bw_a+16\n" ++
        "macho-plain-arm64.so\tarm64\tweak\t__DATA\t__DATA,__const\t0x8020\t_bw_f\tdef\t-3\t0x15f8\t0x1698\t160\t0\tMISMATCH\tsame-symbol\t2\t0,160\t8\t_t_f+0\tstub-ok\t0\t__TEXT,__stubs+0\n";
    const carry_x64 =
        "macho-carry-x64.so\tx86_64\tbind\t__DATA\t__DATA,__const\t0x3038\t_bimp\timport\t-2\t-\t0x4\t4\t0\tMISMATCH\tsame-symbol\t3\t0,4,16\t-\t_t_i+8\tcorrupt\t4\t-\n" ++
        "macho-carry-x64.so\tx86_64\tbind\t__DATA\t__DATA,__const\t0x3040\t_bimp\timport\t-2\t-\t0x10\t16\t0\tMISMATCH\tsame-symbol\t3\t0,4,16\t-\t_t_i+16\tcorrupt\t16\t-\n" ++
        "macho-carry-x64.so\tx86_64\tweak\t__DATA\t__DATA,__const\t0x3010\t_bw_a\tdef\t-3\t0x16f0\t0x16f0\t0\t12\tMISMATCH\tsegment-carry\t3\t0,4,16\t64\t_t_a+0\tcorrupt\t0\t_bw_a+0\n" ++
        "macho-carry-x64.so\tx86_64\tweak\t__DATA\t__DATA,__const\t0x3018\t_bw_a\tdef\t-3\t0x16f0\t0x16f4\t4\t12\tMISMATCH\tsegment-carry\t3\t0,4,16\t64\t_t_a+8\tcorrupt\t4\t_bw_a+4\n" ++
        "macho-carry-x64.so\tx86_64\tweak\t__DATA\t__DATA,__const\t0x3020\t_bw_a\tdef\t-3\t0x16f0\t0x1700\t16\t12\tMISMATCH\tsegment-carry\t3\t0,4,16\t64\t_t_a+16\tcorrupt\t16\t_bw_a+16\n" ++
        "macho-carry-x64.so\tx86_64\tweak\t__DATA\t__DATA,__la_symbol_ptr\t0x3000\t_bw_f\tlazyptr\t-3\t0x1640\t0x1640\t0\t12\tMISMATCH\tsegment-carry\t2\t0,144\t16\t_t_s1+4088\tcorrupt\t0\t-\n" ++
        "macho-carry-x64.so\tx86_64\tweak\t__DATA\t__DATA,__const\t0x3028\t_bw_f\tdef\t-3\t0x1640\t0x16d0\t144\t12\tMISMATCH\tsegment-carry\t2\t0,144\t16\t_t_f+0\tstub-corrupt\t0\t__TEXT,__stubs+0\n";
    const cases = [_]struct { name: []const u8, rows: []const u8 }{
        .{ .name = "macho-plain-arm64.so", .rows = plain_arm64 },
        .{ .name = "macho-carry-x64.so", .rows = carry_x64 },
    };
    for (cases) |c| {
        const img = try parse(a, (try slices(a, fixture(c.name)))[0]);
        const r = try check(a, &img, false);
        var got: std.ArrayList(u8) = .empty;
        for (r.rows) |row| try got.print(a, "{s}\n", .{try rowLine(a, c.name, try img.arch(a), row)});
        try testing.expectEqualStrings(c.rows, got.items);
    }
}

test "every checked slot with all: the mismatches among them, the rest ok" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (fixtures) |f| {
        const img = try parse(a, (try slices(a, f.data))[0]);
        const r = try check(a, &img, true);
        try testing.expectEqual(r.stats.checked, r.rows.len);
        var bad: u64 = 0;
        for (r.rows) |row| {
            if (row.bad) bad += 1 else try testing.expectEqual(Verdict.none, row.verdict);
        }
        try testing.expectEqual(r.stats.mismatch, bad);
    }
}

/// A fat file of `thin`'s images, as lipo writes one (32-bit fat_arch).
fn fat(a: Allocator, thin: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var hdr: [8]u8 = undefined;
    mem.writeInt(u32, hdr[0..4], FAT_MAGIC, .big);
    mem.writeInt(u32, hdr[4..8], @intCast(thin.len), .big);
    try out.appendSlice(a, &hdr);
    var off: u32 = 0x4000;
    for (thin) |t| {
        var e: [20]u8 = undefined;
        mem.writeInt(u32, e[0..4], mem.readInt(u32, t[4..8], .little), .big);
        mem.writeInt(u32, e[4..8], 0, .big);
        mem.writeInt(u32, e[8..12], off, .big);
        mem.writeInt(u32, e[12..16], @intCast(t.len), .big);
        mem.writeInt(u32, e[16..20], 14, .big);
        try out.appendSlice(a, &e);
        off += @intCast(mem.alignForward(usize, t.len, 0x4000));
    }
    for (thin) |t| {
        try out.appendNTimes(a, 0, mem.alignForward(usize, out.items.len, 0x4000) - out.items.len);
        try out.appendSlice(a, t);
    }
    return out.items;
}

test "a fat file: each image checked" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try fat(a, &.{ fixture("macho-plain-x64.so"), fixture("macho-plain-arm64.so") });
    try testing.expect(isMachO(f));
    const found = try checkData(a, f);
    try testing.expectEqual(2, found.images);
    try testing.expectEqual(8, found.wrong.items.len);
    try testing.expectEqualStrings("x86_64", found.wrong.items[0].arch);
    try testing.expectEqualStrings("arm64", found.wrong.items[7].arch);
    // a Java class file's magic, with a class version for a count
    const zeros: [64]u8 = @splat(0);
    var java = [_]u8{ 0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52 } ++ zeros;
    try testing.expectEqual(0, (try slices(a, &java)).len);
    java[7] = 0;
    try testing.expectEqual(0, (try slices(a, &java)).len);
}

test "not checked: chained fixups, no LC_DYLD_INFO, an object, other files" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const img = try parse(a, fixture("macho-plain-arm64.so"));
    var chained = img;
    chained.chained = true;
    try testing.expectEqual(0, (try check(a, &chained, true)).stats.checked);
    var no_info = img;
    no_info.dyld_info = null;
    try testing.expectEqual(0, (try check(a, &no_info, true)).stats.checked);
    // an object: MH_OBJECT
    const obj = try a.dupe(u8, fixture("macho-plain-arm64.so"));
    mem.writeInt(u32, obj[12..16], 1, .little);
    try testing.expectEqual(0, (try checkData(a, obj)).images);
    try testing.expectEqual(0, (try checkData(a, "#!/bin/sh\n")).images);
    try testing.expectEqual(0, (try checkData(a, "")).images);
    // the rest of the testdata: ELF, COFF and Mach-O objects
    try testing.expectEqual(0, (try checkData(a, @embedFile("testdata/f-g-macos.o"))).images);
    try testing.expectEqual(0, (try checkData(a, @embedFile("testdata/f-g.o"))).images);
}

test "malformed images: an error, never a crash" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const good = fixture("macho-carry-arm64.so");
    // every truncation of the header and load commands, and of the file
    var n: usize = 0;
    while (n < good.len) : (n += if (n < 4096) 1 else 997) {
        const r = checkData(a, good[0..n]);
        if (r) |found| {
            try testing.expect(found.wrong.items.len <= 7);
        } else |err| try testing.expectEqual(error.Malformed, err);
    }
    // a load command of size 0
    const zero = try a.dupe(u8, good);
    mem.writeInt(u32, zero[36..40], 0, .little);
    try testing.expectError(error.Malformed, checkData(a, zero));
    // every byte of the bind and weak-bind streams flipped in turn
    const img = try parse(a, good);
    const di = img.dyld_info.?;
    const mutated = try a.dupe(u8, good);
    for ([_][2]u32{ .{ di[2], di[3] }, .{ di[4], di[5] } }) |s| for (s[0]..s[0] + s[1]) |i| {
        const b = mutated[i];
        mutated[i] = ~b;
        if (checkData(a, mutated)) |_| {} else |err| try testing.expectEqual(error.Malformed, err);
        mutated[i] = b;
    };
}

test "a slot the check cannot classify: unknown, a warning; one into a copy of the symbol: dup" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const good = fixture("macho-plain-arm64.so");
    const img = try parse(a, good);
    const r = try check(a, &img, false);
    // _bw_a's +16 slot (0x8018) pointed at 0x10: no section, no symbol
    const row = r.rows[3];
    try testing.expectEqualStrings("_bw_a", row.sym.?);
    try testing.expectEqual(0x8018, row.addr);
    const seg = for (img.segs) |s| {
        if (mem.eql(u8, s.name, "__DATA")) break s;
    } else unreachable;
    const at: usize = @intCast(seg.fileoff + (row.addr - seg.vmaddr));
    const m = try a.dupe(u8, good);
    mem.writeInt(u64, m[at..][0..8], 0x10, .little);
    const mi = try parse(a, m);
    const mr = try check(a, &mi, false);
    try testing.expectEqual(1, mr.stats.verdicts.get(.unknown));
    try testing.expectEqual(3, mr.stats.wrong());
    // the same slot into the copy _bw_a would be if the symbol table held
    // a second one at bw_a's +32: past bw_a's extent, its own +4
    var copy = mi;
    var syms: std.ArrayList(Sym) = .empty;
    try syms.appendSlice(a, mi.syms);
    const S = mi.exports.get("_bw_a").?;
    const ext = mi.extent(S).?;
    try syms.append(a, .{ .addr = S + ext + 8, .name = "_bw_a" });
    mem.sort(Sym, syms.items, {}, symLess);
    copy.syms = syms.items;
    mem.writeInt(u64, m[at..][0..8], S + ext + 8 + 4, .little);
    copy.d = m;
    const cr = try check(a, &copy, false);
    try testing.expectEqual(1, cr.stats.verdicts.get(.dup_corrupt));
    mem.writeInt(u64, m[at..][0..8], S + ext + 8, .little);
    const cr0 = try check(a, &copy, false);
    try testing.expectEqual(1, cr0.stats.verdicts.get(.dup_ok));
}

test "afterLink: a wrong slot fails the link and removes the output; clean and unknown do not" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    const out = f.path("pkg.so");
    for ([_]struct { name: []const u8, code: u8 }{
        .{ .name = "macho-plain-arm64.so", .code = 1 },
        .{ .name = "macho-carry-x64.so", .code = 1 },
        .{ .name = "macho-hidden-arm64.so", .code = 0 },
        .{ .name = "macho-hidden-x64.so", .code = 0 },
    }) |case| {
        try f.write("pkg.so", fixture(case.name), .default_file);
        try testing.expectEqual(case.code, afterLink(c, out, false));
        try testing.expectEqual(case.code == 0, c.exists(out));
        const w = f.takeWarnings();
        if (case.code == 1) {
            try testing.expect(mem.find(u8, w, "error: ") != null);
            try testing.expect(mem.find(u8, w, record) != null);
            try testing.expect(mem.find(u8, w, switch_name ++ "=0") != null);
            try testing.expect(mem.find(u8, w, "removed") != null);
        } else try testing.expectEqualStrings("", w);
    }
    // the message names each slot: plain arm64's import at +4
    try f.write("pkg.so", fixture("macho-plain-arm64.so"), .default_file);
    _ = afterLink(c, out, false);
    const w = f.takeWarnings();
    try testing.expect(mem.find(u8, w, "  arm64 bind __DATA,__const 0x8030 _bimp: wants _bimp+4, dyld writes _bimp+0 (corrupt, same-symbol)") != null);
    // the stub-ok slot is not among them
    try testing.expect(mem.find(u8, w, "stub-ok") == null);
    // no output (a link that wrote none), an object, a text file: 0, quiet
    try testing.expectEqual(0, afterLink(c, f.path("none.so"), false));
    try f.write("pkg.so", @embedFile("testdata/f-g-macos.o"), .default_file);
    try testing.expectEqual(0, afterLink(c, out, false));
    try f.write("pkg.so", "not an image\n", .default_file);
    try testing.expectEqual(0, afterLink(c, out, false));
    try testing.expectEqualStrings("", f.takeWarnings());
    // a malformed image: a warning, kept
    try f.write("pkg.so", fixture("macho-plain-arm64.so")[0..200], .default_file);
    try testing.expectEqual(0, afterLink(c, out, false));
    try testing.expect(c.exists(out));
    try testing.expect(mem.find(u8, f.takeWarnings(), "warning: cannot check") != null);
    // RZIG_TRACE's line
    try f.write("pkg.so", fixture("macho-hidden-x64.so"), .default_file);
    try testing.expectEqual(0, afterLink(c, out, true));
    try testing.expect(mem.startsWith(u8, f.takeWarnings(), "rzig-test: bindcheck "));
}

test "enabled: on unless R_ZIG_MACHO_BINDCHECK is off (B16-D6)" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    try testing.expect(enabled(&f.ctx));
    for ([_][]const u8{ "1", "yes", "TRUE" }) |v| {
        try f.env.put(switch_name, v);
        try testing.expect(enabled(&f.ctx));
    }
    for ([_][]const u8{ "0", "no", "false", "" }) |v| {
        try f.env.put(switch_name, v);
        try testing.expect(!enabled(&f.ctx));
    }
    try testing.expectEqualStrings("", f.takeWarnings());
    // neither on nor off: off, with onoff.zig's warning
    try f.env.put(switch_name, "maybe");
    try testing.expect(!enabled(&f.ctx));
    try testing.expect(mem.find(u8, f.takeWarnings(), switch_name ++ "='maybe'") != null);
}

test linkOutput {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    const Case = struct { args: []const []const u8, out: ?[]const u8 };
    for ([_]Case{
        .{ .args = &.{ "cc", "-dynamiclib", "-undefined", "dynamic_lookup", "-o", "pkg.so", "a.o", "b.o" }, .out = "pkg.so" },
        .{ .args = &.{ "c++", "-shared", "a.o", "-o", "sub/x.so" }, .out = "sub/x.so" },
        .{ .args = &.{ "cc", "conftest.c" }, .out = "a.out" },
        .{ .args = &.{ "cc", "-oconftest", "conftest.c" }, .out = "conftest" },
        .{ .args = &.{ "cc", "-Xlinker", "-o", "-Xlinker", "x", "a.o" }, .out = "a.out" },
        .{ .args = &.{ "cc", "-c", "a.c", "-o", "a.o" }, .out = null },
        .{ .args = &.{ "cc", "-E", "a.c" }, .out = null },
        .{ .args = &.{ "cc", "--version" }, .out = null },
        .{ .args = &.{ "cc", "-fsyntax-only", "a.c" }, .out = null },
        .{ .args = &.{ "cc", "-print-file-name=libc.a" }, .out = null },
        .{ .args = &.{"cc"}, .out = null },
        .{ .args = &.{ "cc", "-objc_abi_version", "2", "a.o" }, .out = "a.out" },
    }) |case| {
        const got = try linkOutput(c, case.args);
        if (case.out) |want| try testing.expectEqualStrings(want, got.?) else try testing.expectEqual(null, got);
    }
    // a response file's words, as rzig build's links and rustc's name theirs
    try f.write("link.rsp", "-dynamiclib\n-o\nfrom-rsp.so\na.o\n", .default_file);
    try testing.expectEqualStrings("from-rsp.so", (try linkOutput(c, &.{ "cc", try c.fmt("@{s}", .{f.path("link.rsp")}) })).?);
}

test "rzig bindcheck: exit 1 on a wrong slot, 0 when clean, 2 for a missing file; directories walked" {
    var f: testutil.Fixture = undefined;
    try f.init(.macos);
    defer f.deinit();
    const c = &f.ctx;
    c.name = "rzig";
    try f.write("tree/clean.so", fixture("macho-hidden-arm64.so"), .default_file);
    try f.write("tree/notes.txt", "text\n", .default_file);
    try f.write("tree/sub/.keep", "", .default_file);
    try testing.expectEqual(0, try run(c, &.{f.path("tree")}));
    try testing.expectEqualStrings("", f.takeWarnings());
    try f.write("tree/sub/bad.so", fixture("macho-carry-arm64.so"), .default_file);
    try testing.expectEqual(1, try run(c, &.{f.path("tree")}));
    const w = f.takeWarnings();
    try testing.expect(mem.find(u8, w, "tree/sub/bad.so (arm64): 7 bound pointer slot(s)") != null);
    try testing.expectEqual(2, try run(c, &.{f.path("missing.so")}));
    try testing.expect(mem.find(u8, f.takeWarnings(), "no such file") != null);
    try testing.expectEqual(2, try run(c, &.{}));
    try testing.expectEqual(2, try run(c, &.{ "--bogus", f.path("tree") }));
    _ = f.takeWarnings();
    var files: std.ArrayList([]const u8) = .empty;
    try walk(c, f.path("tree"), &files);
    try testing.expectEqual(4, files.items.len);
    try testing.expect(mem.endsWith(u8, files.items[0], "tree/clean.so"));
    try testing.expect(mem.endsWith(u8, files.items[1], "tree/notes.txt"));
    try testing.expect(mem.endsWith(u8, files.items[2], "tree/sub/.keep"));
    try testing.expect(mem.endsWith(u8, files.items[3], "tree/sub/bad.so"));
}
