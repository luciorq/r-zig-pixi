//! runtime_manifest: the libraries every shipped binary of an R tree
//! needs, each resolved the way the loader does, written as RUNTIME.json
//! and checked against the OS's expect file
//! (zigbuild/tools/runtime-expect/<os>.txt). One reader for the three
//! formats (vendor.zig's): ELF's DT_NEEDED, DT_SONAME and DT_RUNPATH
//! (DT_RPATH); Mach-O's dependent dylibs, LC_ID_DYLIB and LC_RPATH;
//! PE's import and delay-import tables. It runs on any host, for any
//! tree: a Windows tree can be read on linux.
//!
//!   runtime_manifest <tree> --os linux|macos|windows --expect <file>
//!                    [--scan <dir>] [--out <RUNTIME.json>]
//!
//! The binaries are the regular files under <tree>/<scan> (default: the
//! whole tree; a conda env: R_HOME) whose magic is the OS's format; links
//! are not followed. Every path is relative to <tree> with `/`.
//!
//! Each library a binary names is, in this order:
//! - `tree`: found in the tree where the loader looks. ELF: a bare name
//!   in a DT_RUNPATH directory, which must be `$ORIGIN`-relative. Mach-O:
//!   `@rpath/<name>` in an LC_RPATH directory, which must be
//!   `@loader_path`-relative; `@loader_path/<name>`. PE: the binary's own
//!   directory, without regard to case. Then each `search` directory of
//!   the expect file (the directories R puts on the loader's path:
//!   R_HOME/lib on unix through ldpaths, R_HOME/bin/x64 on Windows).
//! - `host`: a `host` line of the expect file names it (PE: in any case).
//! - else an error: the tree does not hold it and the OS does not either.
//!   So is an ELF name with a `/` (lld records the path it was given for
//!   a library with no DT_SONAME: a build machine's), an rpath not
//!   relative to the binary, and a Mach-O install name that is absolute.
//!   A Mach-O binary's own install name among its dependencies is skipped.
//!
//! Expect file, one rule per line, `#` comments:
//!   host <library> [<file>...]   a host library; `*` matches any run of
//!                                characters; <file> patterns (same
//!                                syntax, `!` negates) limit which
//!                                binaries may name it: any positive one
//!                                and no negative one
//!   search <dir>                 a directory the loader searches
//!   id <file> <install name>     a Mach-O binary's install name, exactly
//!
//! RUNTIME.json: the OS, the count of binaries, the host libraries and
//! the tree libraries with the number of binaries naming each, then each
//! binary with its format, id, rpaths and libraries (class, and the
//! resolved file for `tree`). Sorted, no time and no absolute path: two
//! builds of one source give the same file when their closures agree.
//! Exit 1 on any error (each printed), 2 on usage.
const std = @import("std");
const vendor = @import("vendor.zig");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;

pub const Os = vendor.Os;

const usage =
    \\usage: runtime_manifest <tree> --os linux|macos|windows --expect <file>
    \\                        [--scan <dir>] [--out <RUNTIME.json>]
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    var tree: ?[]const u8 = null;
    var os: ?Os = null;
    var expect_path: ?[]const u8 = null;
    var scan: []const u8 = "";
    var out_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        const takes = mem.eql(u8, a, "--os") or mem.eql(u8, a, "--expect") or
            mem.eql(u8, a, "--scan") or mem.eql(u8, a, "--out");
        if (takes) {
            if (i + 1 >= args.len) break;
            i += 1;
            const v = args[i];
            if (mem.eql(u8, a, "--os")) {
                os = std.meta.stringToEnum(Os, v) orelse break;
            } else if (mem.eql(u8, a, "--expect")) {
                expect_path = v;
            } else if (mem.eql(u8, a, "--scan")) {
                scan = v;
            } else out_path = v;
        } else if (tree == null and a.len > 0 and a[0] != '-') {
            tree = a;
        } else break;
    } else if (tree != null and os != null and expect_path != null) {
        const text = Dir.cwd().readFileAlloc(io, expect_path.?, arena, .limited(1 << 20)) catch |err| {
            std.debug.print("error: cannot read {s}: {t}\n", .{ expect_path.?, err });
            return 1;
        };
        const expect = parseExpect(arena, text) catch |err| {
            std.debug.print("error: {s}: {t}\n", .{ expect_path.?, err });
            return 1;
        };
        const m = try build(arena, io, tree.?, scan, os.?, expect);
        for (m.errors.items) |e| std.debug.print("error: {s}\n", .{e});
        for (expect.rules, m.used) |r, used| {
            if (!used and r.kind == .host)
                std.debug.print("note: {s} line {d} (host {s}) matched no library\n", .{ expect_path.?, r.line, r.a });
        }
        if (out_path) |p| {
            const json = try toJson(arena, m);
            if (std.fs.path.dirname(p)) |d| try Dir.cwd().createDirPath(io, d);
            try Dir.cwd().writeFile(io, .{ .sub_path = p, .data = json });
        }
        std.debug.print("== runtime manifest: {d} binaries; {d} libraries from the tree, {d} from the host ({s}){s}{s}\n", .{
            m.files.items.len,
            m.tree_libs.count(),
            m.host_libs.count(),
            try joinKeys(arena, &m.host_libs),
            if (out_path != null) "; written to " else "",
            out_path orelse "",
        });
        return if (m.errors.items.len == 0) 0 else 1;
    }
    std.debug.print("{s}", .{usage});
    return 2;
}

// ---------------------------------------------------------------------------
// The expect file

pub const Rule = struct {
    kind: enum { host, search, id },
    /// host: the library pattern; search: the directory; id: the file
    a: []const u8,
    /// host: the file patterns; id: one, the install name
    b: []const []const u8 = &.{},
    line: usize,
};

pub const Expect = struct { rules: []const Rule };

pub fn parseExpect(arena: mem.Allocator, text: []const u8) !Expect {
    var rules: std.ArrayList(Rule) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    var n: usize = 0;
    while (lines.next()) |raw| {
        n += 1;
        const line = mem.trim(u8, raw[0 .. mem.indexOfScalar(u8, raw, '#') orelse raw.len], " \t\r");
        if (line.len == 0) continue;
        var words: std.ArrayList([]const u8) = .empty;
        var it = mem.tokenizeAny(u8, line, " \t");
        while (it.next()) |w| try words.append(arena, w);
        const w = words.items;
        if (mem.eql(u8, w[0], "host") and w.len >= 2) {
            try rules.append(arena, .{ .kind = .host, .a = w[1], .b = w[2..], .line = n });
        } else if (mem.eql(u8, w[0], "search") and w.len == 2) {
            try rules.append(arena, .{ .kind = .search, .a = mem.trimEnd(u8, w[1], "/"), .line = n });
        } else if (mem.eql(u8, w[0], "id") and w.len == 3) {
            try rules.append(arena, .{ .kind = .id, .a = w[1], .b = w[2..], .line = n });
        } else {
            std.debug.print("error: expect file line {d}: {s}\n", .{ n, line });
            return error.BadExpectLine;
        }
    }
    return .{ .rules = rules.items };
}

/// `*` matches any run of characters, `/` included; the rest literally
/// (PE names: in any case).
pub fn glob(pat: []const u8, s: []const u8, ignore_case: bool) bool {
    var p: usize = 0;
    var i: usize = 0;
    var star: ?usize = null;
    var mark: usize = 0;
    while (i < s.len) {
        if (p < pat.len and pat[p] == '*') {
            star = p;
            p += 1;
            mark = i;
        } else if (p < pat.len and same(pat[p], s[i], ignore_case)) {
            p += 1;
            i += 1;
        } else if (star) |st| {
            p = st + 1;
            mark += 1;
            i = mark;
        } else return false;
    }
    while (p < pat.len and pat[p] == '*') p += 1;
    return p == pat.len;
}

fn same(a: u8, b: u8, ignore_case: bool) bool {
    return if (ignore_case) std.ascii.toLower(a) == std.ascii.toLower(b) else a == b;
}

/// Whether `file` may name a library a host rule with file patterns
/// `pats` allows: any positive pattern (or none given) and no negative.
fn fileAllowed(pats: []const []const u8, file: []const u8) bool {
    var positive = false;
    var hit = false;
    for (pats) |p| {
        if (p.len > 0 and p[0] == '!') {
            if (glob(p[1..], file, false)) return false;
        } else {
            positive = true;
            if (glob(p, file, false)) hit = true;
        }
    }
    return hit or !positive;
}

// ---------------------------------------------------------------------------
// The manifest

pub const Class = enum { tree, host, missing };

pub const Dep = struct {
    name: []const u8,
    class: Class,
    /// tree: the file it resolved to
    at: ?[]const u8 = null,
};

pub const File = struct {
    path: []const u8,
    format: vendor.Format,
    id: ?[]const u8,
    rpaths: []const []const u8,
    deps: []const Dep,
};

pub const Manifest = struct {
    os: Os,
    files: std.ArrayList(File) = .empty,
    host_libs: std.StringArrayHashMapUnmanaged(usize) = .empty,
    tree_libs: std.StringArrayHashMapUnmanaged(usize) = .empty,
    errors: std.ArrayList([]const u8) = .empty,
    /// per expect rule: whether it matched anything
    used: []bool,
};

pub fn build(arena: mem.Allocator, io: Io, tree: []const u8, scan: []const u8, os: Os, expect: Expect) !Manifest {
    var m: Manifest = .{ .os = os, .used = try arena.alloc(bool, expect.rules.len) };
    @memset(m.used, false);
    const root = if (scan.len == 0) tree else try std.fmt.allocPrint(arena, "{s}/{s}", .{ tree, scan });
    var paths: std.ArrayList([]const u8) = .empty;
    {
        var dir = Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| {
            try m.errors.append(arena, try std.fmt.allocPrint(arena, "cannot open {s}: {t}", .{ root, err }));
            return m;
        };
        defer dir.close(io);
        var w = try dir.walk(arena);
        defer w.deinit();
        while (try w.next(io)) |e| {
            if (e.kind != .file) continue;
            const rel = try slashes(arena, if (scan.len == 0) e.path else try std.fmt.allocPrint(arena, "{s}/{s}", .{ scan, e.path }));
            try paths.append(arena, rel);
        }
    }
    mem.sort([]const u8, paths.items, {}, lessThan);
    var cache: DirCache = .{ .arena = arena, .io = io, .tree = tree };
    for (paths.items) |rel| {
        const full = try std.fmt.allocPrint(arena, "{s}/{s}", .{ tree, rel });
        if (!try hasFormat(io, full, os)) continue;
        const f = readFile(arena, io, full, rel) catch |err| switch (err) {
            error.NotBinary => continue,
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                try m.errors.append(arena, try std.fmt.allocPrint(arena, "{s}: cannot read its libraries: {t}", .{ rel, err }));
                continue;
            },
        };
        try m.files.append(arena, try classify(arena, &cache, &m, expect, os, f));
    }
    if (m.files.items.len == 0) try m.errors.append(arena, try std.fmt.allocPrint(arena, "no {t} binary under {s}", .{ os, root }));
    sortMap(&m.host_libs);
    sortMap(&m.tree_libs);
    return m;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return mem.lessThan(u8, a, b);
}

fn sortMap(map: *std.StringArrayHashMapUnmanaged(usize)) void {
    const C = struct {
        keys: []const []const u8,
        pub fn lessThan(c: @This(), a: usize, b: usize) bool {
            return mem.lessThan(u8, c.keys[a], c.keys[b]);
        }
    };
    map.sort(C{ .keys = map.keys() });
}

fn slashes(arena: mem.Allocator, p: []const u8) ![]const u8 {
    const out = try arena.dupe(u8, p);
    mem.replaceScalar(u8, out, '\\', '/');
    return out;
}

fn hasFormat(io: Io, path: []const u8, os: Os) !bool {
    var f = Dir.cwd().openFile(io, path, .{}) catch return false;
    defer f.close(io);
    var buf: [0x40]u8 = undefined;
    var r = f.reader(io, &.{});
    const n = r.interface.readSliceShort(&buf) catch return false;
    // a PE header's offset can lie past the first 64 bytes: MZ alone here
    if (os == .windows) return n >= 2 and mem.eql(u8, buf[0..2], "MZ");
    const got = vendor.format(buf[0..n]) orelse return false;
    return switch (os) {
        .linux => got == .elf,
        .macos => got == .macho or got == .fat,
        .windows => unreachable,
    };
}

/// The file's format, id, rpaths and libraries; error.NotBinary for a
/// file with a DOS header and no PE header.
fn readFile(arena: mem.Allocator, io: Io, full: []const u8, rel: []const u8) !Raw {
    const gpa = std.heap.page_allocator;
    const bytes = try Dir.cwd().readFileAlloc(io, full, gpa, .limited(1 << 31));
    defer gpa.free(bytes);
    const fmt = vendor.format(bytes) orelse return error.NotBinary;
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    const names = try vendor.needed(s, bytes);
    const info = try loaderInfo(s, bytes, fmt);
    const out = try arena.alloc([]const u8, names.len);
    for (names, out) |n, *o| o.* = try arena.dupe(u8, n);
    const rp = try arena.alloc([]const u8, info.rpaths.len);
    for (info.rpaths, rp) |n, *o| o.* = try arena.dupe(u8, n);
    return .{
        .path = rel,
        .format = fmt,
        .id = if (info.id) |id| try arena.dupe(u8, id) else null,
        .rpaths = rp,
        .needed = out,
    };
}

const Raw = struct {
    path: []const u8,
    format: vendor.Format,
    id: ?[]const u8,
    rpaths: []const []const u8,
    needed: []const []const u8,
};

pub const LoaderInfo = struct {
    id: ?[]const u8 = null,
    rpaths: []const []const u8 = &.{},
};

/// ELF: DT_SONAME, and DT_RUNPATH's entries (DT_RPATH's when there is no
/// DT_RUNPATH: the loader ignores DT_RPATH then); Mach-O: LC_ID_DYLIB and
/// each LC_RPATH (a universal file: its slices', each once); PE: none.
pub fn loaderInfo(arena: mem.Allocator, b: []const u8, fmt: vendor.Format) vendor.Error!LoaderInfo {
    return switch (fmt) {
        .elf => elfInfo(arena, b),
        .macho => machoInfo(arena, b),
        .fat => fatInfo(arena, b),
        .pe => .{},
    };
}

fn elfInfo(arena: mem.Allocator, b: []const u8) vendor.Error!LoaderInfo {
    const int = vendor.int;
    if (b.len < 64 or b[4] != 2 or b[5] != 1) return error.Unsupported;
    const phoff = try int(u64, b, 0x20);
    const phentsize = try int(u16, b, 0x36);
    const phnum = try int(u16, b, 0x38);
    var dyn_off: ?u64 = null;
    var dyn_size: u64 = 0;
    var k: u64 = 0;
    while (k < phnum) : (k += 1) {
        const ph = phoff + k * phentsize;
        if (try int(u32, b, ph) == 2) { // PT_DYNAMIC
            dyn_off = try int(u64, b, ph + 8);
            dyn_size = try int(u64, b, ph + 32);
        }
    }
    const doff = dyn_off orelse return .{};
    var strtab: ?u64 = null;
    var soname: ?u64 = null;
    var rpath: ?u64 = null;
    var runpath: ?u64 = null;
    var e: u64 = 0;
    while (e + 16 <= dyn_size) : (e += 16) {
        const tag = try int(i64, b, doff + e);
        const val = try int(u64, b, doff + e + 8);
        switch (tag) {
            0 => break, // DT_NULL
            5 => strtab = val, // DT_STRTAB
            14 => soname = val, // DT_SONAME
            15 => rpath = val, // DT_RPATH
            29 => runpath = val, // DT_RUNPATH
            else => {},
        }
    }
    if (soname == null and rpath == null and runpath == null) return .{};
    const str_off = try vendor.elfFileOff(b, strtab orelse return error.Truncated);
    var info: LoaderInfo = .{};
    if (soname) |o| info.id = try vendor.cstr(b, str_off + o);
    if (runpath orelse rpath) |o| {
        var list: std.ArrayList([]const u8) = .empty;
        var it = mem.splitScalar(u8, try vendor.cstr(b, str_off + o), ':');
        while (it.next()) |p| try list.append(arena, p);
        info.rpaths = list.items;
    }
    return info;
}

fn machoInfo(arena: mem.Allocator, b: []const u8) vendor.Error!LoaderInfo {
    const int = vendor.int;
    const ncmds = try int(u32, b, 16);
    var off: u64 = 32;
    var info: LoaderInfo = .{};
    var list: std.ArrayList([]const u8) = .empty;
    var k: u32 = 0;
    while (k < ncmds) : (k += 1) {
        const cmd = try int(u32, b, off);
        const size = try int(u32, b, off + 4);
        if (size < 8) return error.Truncated;
        if (cmd == 0xd or cmd == 0x8000001c) { // LC_ID_DYLIB, LC_RPATH
            const name_off = try int(u32, b, off + 8);
            if (name_off >= size or off + size > b.len) return error.Truncated;
            const field = b[@intCast(off + name_off)..@intCast(off + size)];
            const s = field[0 .. mem.indexOfScalar(u8, field, 0) orelse field.len];
            if (cmd == 0xd) info.id = s else try list.append(arena, s);
        }
        off += size;
    }
    info.rpaths = list.items;
    return info;
}

fn fatInfo(arena: mem.Allocator, b: []const u8) vendor.Error!LoaderInfo {
    const is64 = b[3] == 0xbf;
    const n = mem.readInt(u32, b[4..8], .big);
    const es: u64 = if (is64) 32 else 20;
    var info: LoaderInfo = .{};
    var list: std.ArrayList([]const u8) = .empty;
    var i: u64 = 0;
    while (i < n) : (i += 1) {
        const e = 8 + i * es;
        if (e + es > b.len) return error.Truncated;
        const at = b[@intCast(e)..];
        const off: u64 = if (is64) mem.readInt(u64, at[8..16], .big) else mem.readInt(u32, at[8..12], .big);
        const size: u64 = if (is64) mem.readInt(u64, at[16..24], .big) else mem.readInt(u32, at[12..16], .big);
        const end = std.math.add(u64, off, size) catch return error.Truncated;
        if (end > b.len) return error.Truncated;
        const slice = b[@intCast(off)..@intCast(end)];
        if (vendor.format(slice) != .macho) continue;
        const s = try machoInfo(arena, slice);
        if (info.id == null) info.id = s.id;
        for (s.rpaths) |r| {
            for (list.items) |have| {
                if (mem.eql(u8, have, r)) break;
            } else try list.append(arena, r);
        }
    }
    info.rpaths = list.items;
    return info;
}

/// Directory listings of the tree, read once each; PE lookups ignore case.
const DirCache = struct {
    arena: mem.Allocator,
    io: Io,
    tree: []const u8,
    dirs: std.StringHashMapUnmanaged([]const []const u8) = .empty,

    fn names(c: *DirCache, dir: []const u8) ![]const []const u8 {
        if (c.dirs.get(dir)) |n| return n;
        var list: std.ArrayList([]const u8) = .empty;
        const full = if (dir.len == 0) c.tree else try std.fmt.allocPrint(c.arena, "{s}/{s}", .{ c.tree, dir });
        if (Dir.cwd().openDir(c.io, full, .{ .iterate = true })) |d| {
            var dd = d;
            defer dd.close(c.io);
            var it = dd.iterate();
            while (try it.next(c.io)) |e| {
                if (e.kind == .directory) continue;
                try list.append(c.arena, try c.arena.dupe(u8, e.name));
            }
        } else |_| {}
        try c.dirs.put(c.arena, dir, list.items);
        return list.items;
    }

    /// The tree-relative path of `name` in tree-relative `dir`, or null.
    fn find(c: *DirCache, dir: []const u8, name: []const u8, ignore_case: bool) !?[]const u8 {
        for (try c.names(dir)) |n| {
            const hit = if (ignore_case) std.ascii.eqlIgnoreCase(n, name) else mem.eql(u8, n, name);
            if (hit) return if (dir.len == 0) n else try std.fmt.allocPrint(c.arena, "{s}/{s}", .{ dir, n });
        }
        return null;
    }
};

/// `rel` joined to tree-relative directory `base`, `.` and `..` resolved;
/// null when it leaves the tree.
pub fn joinRel(arena: mem.Allocator, base: []const u8, rel: []const u8) !?[]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{ base, rel }) |s| {
        var it = mem.tokenizeScalar(u8, s, '/');
        while (it.next()) |p| {
            if (mem.eql(u8, p, ".")) continue;
            if (mem.eql(u8, p, "..")) {
                if (parts.items.len == 0) return null;
                _ = parts.pop();
            } else try parts.append(arena, p);
        }
    }
    return try mem.join(arena, "/", parts.items);
}

/// An rpath entry as a tree-relative directory; null when it is not
/// relative to the binary (the error) or leaves the tree.
fn rpathDir(arena: mem.Allocator, os: Os, file_dir: []const u8, rp: []const u8) !?[]const u8 {
    const prefixes: []const []const u8 = if (os == .linux) &.{ "$ORIGIN", "${ORIGIN}" } else &.{"@loader_path"};
    for (prefixes) |p| {
        if (!mem.startsWith(u8, rp, p)) continue;
        const rest = rp[p.len..];
        if (rest.len > 0 and rest[0] != '/') continue;
        return joinRel(arena, file_dir, rest);
    }
    return null;
}

fn classify(arena: mem.Allocator, cache: *DirCache, m: *Manifest, expect: Expect, os: Os, f: Raw) !File {
    const file_dir = std.fs.path.dirnamePosix(f.path) orelse "";
    const pe = os == .windows;
    var dirs: std.ArrayList([]const u8) = .empty;
    for (f.rpaths) |rp| {
        if (try rpathDir(arena, os, file_dir, rp)) |d| {
            try dirs.append(arena, d);
        } else try m.errors.append(arena, try std.fmt.allocPrint(arena, "{s}: rpath {s} is not relative to the binary ({s})", .{
            f.path, if (rp.len == 0) "(empty)" else rp, if (os == .linux) "$ORIGIN" else "@loader_path",
        }));
    }
    if (os == .macos) if (f.id) |id| {
        const rel_id = mem.startsWith(u8, id, "@rpath/") or mem.startsWith(u8, id, "@loader_path/") or
            mem.startsWith(u8, id, "@executable_path/") or (id.len > 0 and id[0] != '/');
        if (!rel_id) try m.errors.append(arena, try std.fmt.allocPrint(arena, "{s}: install name {s} is absolute", .{ f.path, id }));
    };
    for (expect.rules, 0..) |r, k| {
        if (r.kind != .id or !mem.eql(u8, r.a, f.path)) continue;
        m.used[k] = true;
        if (f.id == null or !mem.eql(u8, f.id.?, r.b[0]))
            try m.errors.append(arena, try std.fmt.allocPrint(arena, "{s}: install name {s}, expected {s}", .{ f.path, f.id orelse "(none)", r.b[0] }));
    }
    var deps: std.ArrayList(Dep) = .empty;
    for (f.needed) |name| {
        if (os == .macos and f.id != null and mem.eql(u8, name, f.id.?)) continue;
        var at: ?[]const u8 = null;
        if (os == .linux) {
            if (mem.indexOfScalar(u8, name, '/') != null) {
                try m.errors.append(arena, try std.fmt.allocPrint(arena, "{s}: library named by path in DT_NEEDED: {s}", .{ f.path, name }));
                try deps.append(arena, .{ .name = name, .class = .missing });
                continue;
            }
            for (dirs.items) |d| if (at == null) {
                at = try cache.find(d, name, false);
            };
        } else if (os == .macos) {
            if (mem.startsWith(u8, name, "@rpath/")) {
                const n = name["@rpath/".len..];
                for (dirs.items) |d| if (at == null) {
                    if (try joinRel(arena, d, n)) |p| at = try existing(cache, p);
                };
            } else if (mem.startsWith(u8, name, "@loader_path/")) {
                if (try joinRel(arena, file_dir, name["@loader_path/".len..])) |p| at = try existing(cache, p);
            }
        } else at = try cache.find(file_dir, name, true);
        const base = if (os == .macos and name.len > 0 and name[0] == '@') std.fs.path.basenamePosix(name) else name;
        if (at == null and !(os == .macos and name.len > 0 and name[0] == '/')) {
            for (expect.rules, 0..) |r, k| if (at == null and r.kind == .search) {
                if (try cache.find(r.a, base, pe)) |p| {
                    at = p;
                    m.used[k] = true;
                }
            };
        }
        if (at) |p| {
            try deps.append(arena, .{ .name = name, .class = .tree, .at = p });
            const g = try m.tree_libs.getOrPut(arena, p);
            g.value_ptr.* = if (g.found_existing) g.value_ptr.* + 1 else 1;
            continue;
        }
        var host = false;
        for (expect.rules, 0..) |r, k| {
            if (r.kind != .host or !glob(r.a, name, pe) or !fileAllowed(r.b, f.path)) continue;
            m.used[k] = true;
            host = true;
            break;
        }
        if (host) {
            const key = if (pe) try std.ascii.allocLowerString(arena, name) else name;
            const g = try m.host_libs.getOrPut(arena, key);
            g.value_ptr.* = if (g.found_existing) g.value_ptr.* + 1 else 1;
            try deps.append(arena, .{ .name = name, .class = .host });
        } else {
            try deps.append(arena, .{ .name = name, .class = .missing });
            try m.errors.append(arena, try std.fmt.allocPrint(arena, "{s}: {s} is neither in the tree where the loader looks nor a host library of the expect file", .{ f.path, name }));
        }
    }
    return .{ .path = f.path, .format = f.format, .id = f.id, .rpaths = f.rpaths, .deps = deps.items };
}

/// `p` when the tree has a file there.
fn existing(cache: *DirCache, p: []const u8) !?[]const u8 {
    const d = std.fs.path.dirnamePosix(p) orelse "";
    return cache.find(d, std.fs.path.basenamePosix(p), false);
}

fn joinKeys(arena: mem.Allocator, map: *const std.StringArrayHashMapUnmanaged(usize)) ![]const u8 {
    return mem.join(arena, " ", map.keys());
}

// ---------------------------------------------------------------------------
// RUNTIME.json

pub fn toJson(arena: mem.Allocator, m: Manifest) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.print(arena, "{{\n  \"format\": 1,\n  \"os\": \"{t}\",\n  \"binaries\": {d},\n", .{ m.os, m.files.items.len });
    for ([_]struct { []const u8, *const std.StringArrayHashMapUnmanaged(usize) }{ .{ "host", &m.host_libs }, .{ "tree", &m.tree_libs } }) |t| {
        try o.print(arena, "  \"{s}\": {{", .{t[0]});
        for (t[1].keys(), t[1].values(), 0..) |k, v, i| {
            try o.appendSlice(arena, if (i == 0) "\n    " else ",\n    ");
            try str(&o, arena, k);
            try o.print(arena, ": {d}", .{v});
        }
        try o.appendSlice(arena, if (t[1].count() == 0) "},\n" else "\n  },\n");
    }
    try o.appendSlice(arena, "  \"files\": [");
    for (m.files.items, 0..) |f, i| {
        try o.appendSlice(arena, if (i == 0) "\n    {\"path\": " else ",\n    {\"path\": ");
        try str(&o, arena, f.path);
        try o.print(arena, ", \"format\": \"{t}\", \"id\": ", .{f.format});
        if (f.id) |id| try str(&o, arena, id) else try o.appendSlice(arena, "null");
        try o.appendSlice(arena, ", \"rpaths\": [");
        for (f.rpaths, 0..) |r, j| {
            if (j > 0) try o.appendSlice(arena, ", ");
            try str(&o, arena, r);
        }
        try o.appendSlice(arena, "], \"needed\": [");
        for (f.deps, 0..) |d, j| {
            if (j > 0) try o.appendSlice(arena, ", ");
            try o.appendSlice(arena, "{\"name\": ");
            try str(&o, arena, d.name);
            try o.print(arena, ", \"class\": \"{t}\"", .{d.class});
            if (d.at) |p| {
                try o.appendSlice(arena, ", \"at\": ");
                try str(&o, arena, p);
            }
            try o.append(arena, '}');
        }
        try o.appendSlice(arena, "]}");
    }
    try o.appendSlice(arena, if (m.files.items.len == 0) "]\n}\n" else "\n  ]\n}\n");
    return o.items;
}

fn str(o: *std.ArrayList(u8), arena: mem.Allocator, s: []const u8) !void {
    try o.append(arena, '"');
    for (s) |c| switch (c) {
        '"' => try o.appendSlice(arena, "\\\""),
        '\\' => try o.appendSlice(arena, "\\\\"),
        0...0x1f => try o.print(arena, "\\u{x:0>4}", .{c}),
        else => try o.append(arena, c),
    };
    try o.append(arena, '"');
}

// ---------------------------------------------------------------------------
// `zig test zigbuild/tools/runtime_manifest.zig` (rzig's test.sh runs it):
// small trees of vendor.zig's test binaries, one per OS.

const testing = std.testing;

fn testTree(io: Io, dir: Dir, files: []const struct { []const u8, []const u8 }) !void {
    for (files) |f| {
        if (std.fs.path.dirnamePosix(f[0])) |d| try dir.createDirPath(io, d);
        try dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    }
}

fn expectErrors(m: Manifest, want: []const []const u8) !void {
    for (want) |w| {
        for (m.errors.items) |e| {
            if (mem.indexOf(u8, e, w) != null) break;
        } else {
            std.debug.print("no error containing \"{s}\" among:\n", .{w});
            for (m.errors.items) |e| std.debug.print("  {s}\n", .{e});
            return error.TestExpectedError;
        }
    }
    try testing.expectEqual(want.len, m.errors.items.len);
}

test "glob: * spans directories; PE names in any case; file patterns with !" {
    try testing.expect(glob("/usr/lib/*", "/usr/lib/libSystem.B.dylib", false));
    try testing.expect(glob("api-ms-win-*", "API-MS-WIN-crt-runtime-l1-1-0.dll", true));
    try testing.expect(!glob("api-ms-win-*", "API-MS-WIN-crt-runtime-l1-1-0.dll", false));
    try testing.expect(glob("lib*.so.*", "libc.so.6", false));
    try testing.expect(!glob("libc.so.6", "libc.so.66", false));
    try testing.expect(fileAllowed(&.{}, "lib/R/lib/libR.dylib"));
    try testing.expect(!fileAllowed(&.{"!lib/R/*"}, "lib/R/lib/libR.dylib"));
    try testing.expect(fileAllowed(&.{"!lib/R/*"}, "lib/libicu.dylib"));
    try testing.expect(fileAllowed(&.{"lib/R/bin/toolchain/*"}, "lib/R/bin/toolchain/rzig"));
    try testing.expect(!fileAllowed(&.{"lib/R/bin/toolchain/*"}, "lib/R/lib/libR.dylib"));
}

test "joinRel: . and .., out of the tree is null" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("lib/R/lib", (try joinRel(a, "lib/R/modules", "../lib")).?);
    try testing.expectEqualStrings("lib", (try joinRel(a, "lib/R/lib", "/../../")).?);
    try testing.expectEqual(null, try joinRel(a, "lib", "../.."));
}

test "linux: $ORIGIN rpaths and R's ldpaths directory resolve in the tree; host names from the expect file; path names, absolute rpaths and unknown libraries fail" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try testTree(io, tmp.dir, &.{
        .{ "lib/R/lib/libR.so", try vendor.testElfDyn(a, .{ .soname = "libR.so", .needed = &.{ "libomp.so", "libm.so.6", "libc.so.6" }, .runpath = "$ORIGIN/../../../lib" }) },
        .{ "lib/libomp.so", try vendor.testElfDyn(a, .{ .soname = "libomp.so", .needed = &.{"libc.so.6"} }) },
        .{ "lib/R/modules/internet.so", try vendor.testElfDyn(a, .{ .needed = &.{ "libR.so", "libc.so.6" } }) },
        .{ "lib/R/bin/R", "#!/bin/sh\n" },
    });
    const expect = try parseExpect(a,
        \\host libc.so.6   # glibc
        \\host libm.so.6
        \\host libdl.so.2
        \\search lib/R/lib
    );
    const tree = try tmp.dir.realPathFileAlloc(io, ".", a);
    const m = try build(a, io, tree, "", .linux, expect);
    try expectErrors(m, &.{});
    try testing.expectEqual(3, m.files.items.len);
    try testing.expectEqualStrings("lib/R/lib/libR.so", m.files.items[0].path);
    try testing.expectEqualStrings("lib/libomp.so", m.files.items[0].deps[0].at.?);
    try testing.expectEqualStrings("lib/R/lib/libR.so", m.files.items[1].deps[0].at.?);
    try testing.expectEqualDeep(&[_][]const u8{ "libc.so.6", "libm.so.6" }, m.host_libs.keys());
    try testing.expectEqualDeep(&[_]bool{ true, true, false, true }, m.used);
    const json = try toJson(a, m);
    try testing.expect(mem.indexOf(u8, json, "\"host\": {\n    \"libc.so.6\": 3,\n    \"libm.so.6\": 1\n  }") != null);
    try testing.expect(mem.indexOf(u8, json, "{\"name\": \"libomp.so\", \"class\": \"tree\", \"at\": \"lib/libomp.so\"}") != null);

    try testTree(io, tmp.dir, &.{
        .{ "lib/R/lib/libbad.so", try vendor.testElfDyn(a, .{ .needed = &.{ "/build/env/lib/libtcl8.6.so", "libX11.so.6", "libc.so.6" }, .runpath = "/build/env/lib:$ORIGIN" }) },
    });
    const bad = try build(a, io, tree, "", .linux, expect);
    try expectErrors(bad, &.{ "rpath /build/env/lib is not relative", "named by path in DT_NEEDED: /build/env/lib/libtcl8.6.so", "libX11.so.6 is neither" });
}

test "macOS: @rpath, @loader_path, the binary's own id skipped; SDK libraries limited by file patterns; absolute install names and ids by rule" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // testMacho adds LC_RPATH @loader_path/../lib to each
    try testTree(io, tmp.dir, &.{
        .{ "lib/R/lib/libR.dylib", try vendor.testMacho(a, "@rpath/libR.dylib", &.{
            .{ 0xc, "@rpath/libR.dylib" },
            .{ 0xc, "@rpath/libomp.dylib" },
            .{ 0xc, "/usr/lib/libSystem.B.dylib" },
            .{ 0xc, "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation" },
        }) },
        .{ "lib/R/lib/libomp.dylib", try vendor.testMacho(a, "@rpath/libomp.dylib", &.{.{ 0xc, "/usr/lib/libSystem.B.dylib" }}) },
        .{ "lib/libicu.dylib", try vendor.testMacho(a, "@rpath/libicu.dylib", &.{ .{ 0xc, "/usr/lib/libc++.1.dylib" }, .{ 0xc, "@loader_path/R/lib/libomp.dylib" } }) },
    });
    const expect = try parseExpect(a,
        \\host /usr/lib/libSystem.B.dylib
        \\host /System/Library/Frameworks/*
        \\host /usr/lib/* !lib/R/*
        \\id lib/R/lib/libR.dylib @rpath/libR.dylib
    );
    const tree = try tmp.dir.realPathFileAlloc(io, ".", a);
    const m = try build(a, io, tree, "", .macos, expect);
    try expectErrors(m, &.{});
    try testing.expectEqualStrings("lib/R/lib/libomp.dylib", m.files.items[0].deps[0].at.?);
    try testing.expectEqual(Class.host, m.files.items[0].deps[1].class);
    try testing.expectEqualStrings("lib/R/lib/libomp.dylib", m.files.items[2].deps[1].at.?);

    try testTree(io, tmp.dir, &.{
        .{ "lib/R/lib/libR.dylib", try vendor.testMacho(a, "/build/lib/libR.dylib", &.{ .{ 0xc, "/usr/lib/libc++.1.dylib" }, .{ 0xc, "/build/env/lib/libz.1.dylib" }, .{ 0xc, "@rpath/libnone.dylib" } }) },
    });
    const bad = try build(a, io, tree, "", .macos, expect);
    try expectErrors(bad, &.{ "install name /build/lib/libR.dylib is absolute", "install name /build/lib/libR.dylib, expected @rpath/libR.dylib", "/usr/lib/libc++.1.dylib is neither", "/build/env/lib/libz.1.dylib is neither", "@rpath/libnone.dylib is neither" });
}

test "Windows: the binary's directory and R_HOME/bin/x64 in any case, system DLLs from the expect file, the VC++ runtime not" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try testTree(io, tmp.dir, &.{
        .{ "Library/lib/R/bin/x64/R.dll", try vendor.testPe(a, &.{ "Rblas.dll", "KERNEL32.dll", "api-ms-win-crt-runtime-l1-1-0.dll" }, &.{"libomp.dll"}) },
        .{ "Library/lib/R/bin/x64/rblas.dll", try vendor.testPe(a, &.{"kernel32.dll"}, &.{}) },
        .{ "Library/lib/R/bin/x64/libomp.dll", try vendor.testPe(a, &.{"KERNEL32.dll"}, &.{}) },
        .{ "Library/lib/R/modules/x64/internet.dll", try vendor.testPe(a, &.{ "R.dll", "WINHTTP.dll" }, &.{}) },
        .{ "Library/lib/R/doc/stub.txt", "MZ but no PE header" },
    });
    const expect = try parseExpect(a,
        \\host KERNEL32.dll
        \\host WINHTTP.dll
        \\host api-ms-win-*
        \\search Library/lib/R/bin/x64
    );
    const tree = try tmp.dir.realPathFileAlloc(io, ".", a);
    const m = try build(a, io, tree, "", .windows, expect);
    try expectErrors(m, &.{});
    try testing.expectEqual(4, m.files.items.len);
    try testing.expectEqualStrings("Library/lib/R/bin/x64/rblas.dll", m.files.items[0].deps[0].at.?);
    try testing.expectEqualStrings("Library/lib/R/bin/x64/R.dll", m.files.items[3].deps[0].at.?);
    try testing.expectEqualDeep(&[_][]const u8{ "api-ms-win-crt-runtime-l1-1-0.dll", "kernel32.dll", "winhttp.dll" }, m.host_libs.keys());

    try testTree(io, tmp.dir, &.{
        .{ "Library/lib/R/bin/x64/bad.dll", try vendor.testPe(a, &.{ "VCRUNTIME140.dll", "KERNEL32.dll" }, &.{}) },
    });
    const bad = try build(a, io, tree, "", .windows, expect);
    try expectErrors(bad, &.{"VCRUNTIME140.dll is neither"});
}
