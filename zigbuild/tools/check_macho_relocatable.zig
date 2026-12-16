//! check-macho-relocatable: fails when a Mach-O file in a built package
//! holds a path that does not travel with the package (register M-13: no
//! relink on macOS, relative rpaths, a tripwire). A Zig port of
//! zig-toolchain-core's reference, tools/check-macho-relocatable/
//! check-macho-relocatable.py (its README has the rule), plus a
//! directory mode for an installed tree:
//!
//!   check-macho-relocatable PKG.conda...   every pkg-*.tar.zst member
//!   check-macho-relocatable DIR...         every regular file below DIR
//!
//! For every thin 64-bit Mach-O image (fat files' slices included),
//! LC_RPATH, LC_ID_DYLIB, LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB,
//! LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB and LC_LOAD_UPWARD_DYLIB must
//! start with @rpath/, @loader_path, @executable_path, /usr/lib/ or
//! /System/Library/. One addition to the reference: an LC_ID_DYLIB with
//! no `/` at all passes, the bare file name R gives its package and module
//! objects (build.zig's macShlib), which names no directory. Each other
//! path is printed as `<member>: <command> <path>`. A package or tree
//! without Mach-O files passes, so the check runs on every subdir.
//! Exit 0; 1 when a path is reported; 2 for a usage or read error.
//! std only (std.compress.zstd, std.tar); `zig test` runs its tests.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;

const usage =
    \\usage: check-macho-relocatable PKG.conda|DIR...
    \\  fails when a Mach-O file's rpath or dylib path is not relative
    \\  (@rpath/, @loader_path, @executable_path) or a system path
    \\  (/usr/lib/, /System/Library/)
    \\
;

const MH_MAGIC_64: u32 = 0xfeedfacf;
const FAT_MAGIC: u32 = 0xcafebabe;
const FAT_MAGIC_64: u32 = 0xcafebabf;
const LC_ID_DYLIB: u32 = 0xd;
const LC_RPATH: u32 = 0x8000001c;

const ok_prefixes = [_][]const u8{ "@rpath/", "@loader_path", "@executable_path", "/usr/lib/", "/System/Library/" };

/// The name of a load command the rule reads, null for the others.
fn commandName(cmd: u32) ?[]const u8 {
    return switch (cmd) {
        0xc => "LC_LOAD_DYLIB",
        0x80000018 => "LC_LOAD_WEAK_DYLIB",
        0x8000001f => "LC_REEXPORT_DYLIB",
        0x20 => "LC_LAZY_LOAD_DYLIB",
        0x80000023 => "LC_LOAD_UPWARD_DYLIB",
        LC_ID_DYLIB => "LC_ID_DYLIB",
        LC_RPATH => "LC_RPATH",
        else => null,
    };
}

/// Whether `path`, the operand of load command `cmd`, travels with the
/// package.
pub fn relocatable(cmd: u32, path: []const u8) bool {
    for (ok_prefixes) |p| if (mem.startsWith(u8, path, p)) return true;
    return cmd == LC_ID_DYLIB and mem.indexOfScalar(u8, path, '/') == null;
}

/// What one file holds: its Mach-O images, and the paths that fail.
pub const Report = struct {
    images: usize = 0,
    bad: std.ArrayList([]const u8) = .empty,
};

fn rd32(b: []const u8, at: usize, endian: std.builtin.Endian) error{Truncated}!u32 {
    if (at > b.len or b.len - at < 4) return error.Truncated;
    return mem.readInt(u32, b[at..][0..4], endian);
}

fn rd64(b: []const u8, at: usize) error{Truncated}!u64 {
    if (at > b.len or b.len - at < 8) return error.Truncated;
    return mem.readInt(u64, b[at..][0..8], .big);
}

/// Adds the failing paths of one thin image to `r` (the reference's
/// macho_paths): nothing when it is not a 64-bit little-endian Mach-O.
fn checkImage(gpa: mem.Allocator, name: []const u8, img: []const u8, r: *Report) !void {
    if (img.len < 32 or mem.readInt(u32, img[0..4], .little) != MH_MAGIC_64) return;
    r.images += 1;
    const ncmds = try rd32(img, 16, .little);
    var off: usize = 32;
    var i: u32 = 0;
    while (i < ncmds) : (i += 1) {
        const cmd = try rd32(img, off, .little);
        const size = try rd32(img, off + 4, .little);
        if (size < 8 or size > img.len - off) return error.Truncated;
        if (commandName(cmd)) |cname| {
            const str_off = try rd32(img, off + 8, .little);
            if (str_off >= size) return error.Truncated;
            const s = img[off + str_off .. off + size];
            const path = s[0 .. mem.indexOfScalar(u8, s, 0) orelse s.len];
            if (!relocatable(cmd, path)) try r.bad.append(gpa, try std.fmt.allocPrint(gpa, "{s}: {s} {s}", .{ name, cname, path }));
        }
        off += size;
    }
}

/// Adds the failing paths of one file to `r`: each slice of a fat file,
/// or the file itself (the reference's thin_images).
pub fn checkFile(gpa: mem.Allocator, name: []const u8, data: []const u8, r: *Report) !void {
    const magic = if (data.len >= 4) mem.readInt(u32, data[0..4], .big) else 0;
    if (magic != FAT_MAGIC and magic != FAT_MAGIC_64) return checkImage(gpa, name, data, r);
    const wide = magic == FAT_MAGIC_64;
    const n = try rd32(data, 4, .big);
    const entry: usize = if (wide) 32 else 20;
    // a Java class file shares the fat magic: a slice table or a slice
    // outside the file is not a fat file's
    if (n > (data.len - 8) / entry) return;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const at: usize = 8 + @as(usize, i) * entry;
        const o: u64 = if (wide) try rd64(data, at + 8) else try rd32(data, at + 8, .big);
        const s: u64 = if (wide) try rd64(data, at + 16) else try rd32(data, at + 12, .big);
        if (o > data.len or s > data.len - o) return;
        try checkImage(gpa, name, data[@intCast(o)..@intCast(o + s)], r);
    }
}

fn le16(b: []const u8, at: usize) u16 {
    return mem.readInt(u16, b[at..][0..2], .little);
}

fn le32(b: []const u8, at: usize) u32 {
    return mem.readInt(u32, b[at..][0..4], .little);
}

/// A local header's compressed size: its own field, or the ZIP64 extra
/// field's (0x0001: the uncompressed size, then the compressed one) when
/// the field is 0xffffffff, as rattler-build and canonicalize-conda write
/// every entry.
fn compressedSize(zip: []const u8, at: usize, nlen: usize, xlen: usize) error{BadConda}!u64 {
    const csize = le32(zip, at + 18);
    if (csize != 0xffffffff) return csize;
    var x = at + 30 + nlen;
    const end = x + xlen;
    if (end > zip.len) return error.BadConda;
    while (x + 4 <= end) {
        const id = le16(zip, x);
        const len = le16(zip, x + 2);
        if (x + 4 + len > end) return error.BadConda;
        if (id == 0x0001) {
            // the uncompressed size is there only when its field is full
            const skip: usize = if (le32(zip, at + 22) == 0xffffffff) 8 else 0;
            if (len < skip + 8) return error.BadConda;
            return mem.readInt(u64, zip[x + 4 + skip ..][0..8], .little);
        }
        x += 4 + len;
    }
    return error.BadConda;
}

/// The stored members of a .conda (a zip) named <prefix>*.tar.zst
/// (pkg-, the payload; info-, the metadata), as slices of `zip`.
/// rattler-build stores every member; a compressed one, one with a data
/// descriptor or a truncated header is error.BadConda.
pub fn members(gpa: mem.Allocator, zip: []const u8, prefix: []const u8) !std.ArrayList([]const u8) {
    var out: std.ArrayList([]const u8) = .empty;
    var at: usize = 0;
    while (at + 30 <= zip.len and mem.eql(u8, zip[at..][0..4], "PK\x03\x04")) {
        const method = le16(zip, at + 8);
        const nlen = le16(zip, at + 26);
        const xlen = le16(zip, at + 28);
        if (le16(zip, at + 6) & (1 << 3) != 0) return error.BadConda;
        const csize: usize = @intCast(try compressedSize(zip, at, nlen, xlen));
        const data = at + 30 + nlen + xlen;
        if (data > zip.len or csize > zip.len - data) return error.BadConda;
        const name = zip[at + 30 .. at + 30 + nlen];
        if (mem.startsWith(u8, name, prefix) and mem.endsWith(u8, name, ".tar.zst")) {
            if (method != 0) return error.BadConda;
            try out.append(gpa, zip[data .. data + csize]);
        }
        at = data + csize;
    }
    return out;
}

/// Calls `visit(ctx, name, data)` for every regular file of one
/// zstd-compressed tar.
pub fn eachFile(gpa: mem.Allocator, tzst: []const u8, ctx: anytype, comptime visit: fn (@TypeOf(ctx), []const u8, []const u8) anyerror!void) !void {
    var in: Io.Reader = .fixed(tzst);
    // zstd's largest window without --long (level 22: windowLog 27)
    const window_len: u32 = 1 << 27;
    const zbuf = try gpa.alloc(u8, window_len + std.compress.zstd.block_size_max);
    defer gpa.free(zbuf);
    // no checksum check: zig 0.17's decompressor panics on a checksummed
    // frame when it verifies (canonicalize-conda writes the checksum);
    // the zip's size and the tar's framing still catch a short stream
    var z: std.compress.zstd.Decompress = .init(&in, zbuf, .{ .window_len = window_len });
    var name_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var link_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var it: std.tar.Iterator = .init(&z.reader, .{ .file_name_buffer = &name_buf, .link_name_buffer = &link_buf });
    var aw: Io.Writer.Allocating = .init(gpa);
    defer aw.deinit();
    while (try it.next()) |f| {
        if (f.kind != .file) continue;
        aw.clearRetainingCapacity();
        try it.streamRemaining(f, &aw.writer);
        try visit(ctx, f.name, aw.written());
    }
}

const CheckCtx = struct { gpa: mem.Allocator, r: *Report };

fn checkMember(c: CheckCtx, name: []const u8, data: []const u8) !void {
    try checkFile(c.gpa, try c.gpa.dupe(u8, name), data, c.r);
}

fn checkConda(gpa: mem.Allocator, io: Io, path: []const u8, r: *Report) !void {
    const zip = try Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 30));
    defer gpa.free(zip);
    const pkg = try members(gpa, zip, "pkg-");
    if (pkg.items.len == 0) return error.BadConda;
    for (pkg.items) |m| try eachFile(gpa, m, CheckCtx{ .gpa = gpa, .r = r }, checkMember);
}

fn checkDir(gpa: mem.Allocator, io: Io, path: []const u8, r: *Report) !void {
    var dir = try Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(gpa);
    defer walker.deinit();
    var head: [4]u8 = undefined;
    while (try walker.next(io)) |e| {
        if (e.kind != .file) continue;
        // read only the files that start like a Mach-O image
        const n = dir.readFile(io, e.path, &head) catch continue;
        if (n.len < 4) continue;
        const be = mem.readInt(u32, &head, .big);
        if (mem.readInt(u32, &head, .little) != MH_MAGIC_64 and be != FAT_MAGIC and be != FAT_MAGIC_64) continue;
        const data = try dir.readFileAlloc(io, e.path, gpa, .limited(4 << 30));
        defer gpa.free(data);
        try checkFile(gpa, try gpa.dupe(u8, e.path), data, r);
    }
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var rc: u8 = 0;
    for (args[1..]) |path| {
        var r: Report = .{};
        const is_dir = if (Io.Dir.cwd().statFile(io, path, .{})) |st| st.kind == .directory else |_| false;
        (if (is_dir) checkDir(arena, io, path, &r) else checkConda(arena, io, path, &r)) catch |err| {
            std.debug.print("check-macho-relocatable: {s}: cannot read ({t})\n", .{ path, err });
            return 2;
        };
        const name = std.fs.path.basename(path);
        if (r.bad.items.len > 0) {
            rc = 1;
            std.debug.print("check-macho-relocatable: {s}: {d} non-relocatable path(s):\n", .{ name, r.bad.items.len });
            for (r.bad.items[0..@min(r.bad.items.len, 50)]) |line| std.debug.print("  {s}\n", .{line});
        } else {
            std.debug.print("macho relocatable OK: {s} ({d} Mach-O images)\n", .{ name, r.images });
        }
    }
    return rc;
}

test relocatable {
    try std.testing.expect(relocatable(LC_RPATH, "@loader_path/../lib"));
    try std.testing.expect(relocatable(0xc, "@rpath/libR.dylib"));
    try std.testing.expect(relocatable(0xc, "/usr/lib/libSystem.B.dylib"));
    try std.testing.expect(relocatable(LC_ID_DYLIB, "stats.so"));
    try std.testing.expect(!relocatable(0xc, "libR.dylib"));
    try std.testing.expect(!relocatable(LC_RPATH, "/Users/runner/work/x/lib"));
    try std.testing.expect(!relocatable(LC_ID_DYLIB, "/opt/homebrew/lib/libx.dylib"));
}

/// A thin image with the given load commands (cmd, path).
fn testImage(gpa: mem.Allocator, cmds: []const struct { u32, []const u8 }) ![]u8 {
    var b: std.ArrayList(u8) = .empty;
    try b.appendNTimes(gpa, 0, 32);
    mem.writeInt(u32, b.items[0..4], MH_MAGIC_64, .little);
    mem.writeInt(u32, b.items[16..20], @intCast(cmds.len), .little);
    for (cmds) |c| {
        const size = mem.alignForward(usize, 12 + c[1].len + 1, 8);
        const at = b.items.len;
        try b.appendNTimes(gpa, 0, size);
        mem.writeInt(u32, b.items[at..][0..4], c[0], .little);
        mem.writeInt(u32, b.items[at + 4 ..][0..4], @intCast(size), .little);
        mem.writeInt(u32, b.items[at + 8 ..][0..4], 12, .little);
        @memcpy(b.items[at + 12 ..][0..c[1].len], c[1]);
    }
    return b.toOwnedSlice(gpa);
}

test checkFile {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const img = try testImage(a, &.{
        .{ LC_ID_DYLIB, "@rpath/libR.dylib" },
        .{ LC_RPATH, "@loader_path/../lib" },
        .{ LC_RPATH, "$SRC_DIR/build/lib" },
        .{ 0xc, "/usr/lib/libSystem.B.dylib" },
        .{ 0x80000018, "/opt/x/libomp.dylib" },
    });
    var r: Report = .{};
    try checkFile(a, "lib/libR.dylib", img, &r);
    try std.testing.expectEqual(1, r.images);
    try std.testing.expectEqual(2, r.bad.items.len);
    try std.testing.expectEqualStrings("lib/libR.dylib: LC_RPATH $SRC_DIR/build/lib", r.bad.items[0]);
    try std.testing.expectEqualStrings("lib/libR.dylib: LC_LOAD_WEAK_DYLIB /opt/x/libomp.dylib", r.bad.items[1]);

    // a fat file with that image as its one slice
    var fat: std.ArrayList(u8) = .empty;
    try fat.appendNTimes(a, 0, 4096);
    mem.writeInt(u32, fat.items[0..4], FAT_MAGIC, .big);
    mem.writeInt(u32, fat.items[4..8], 1, .big);
    mem.writeInt(u32, fat.items[16..20], 4096, .big);
    mem.writeInt(u32, fat.items[20..24], @intCast(img.len), .big);
    try fat.appendSlice(a, img);
    var rf: Report = .{};
    try checkFile(a, "bin/x", fat.items, &rf);
    try std.testing.expectEqual(1, rf.images);
    try std.testing.expectEqual(2, rf.bad.items.len);

    // not a Mach-O file, and a class file's magic with no slices in range
    var rn: Report = .{};
    try checkFile(a, "a.txt", "hello, world", &rn);
    var cls = [_]u8{ 0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 52, 0, 0, 0, 0, 0xff, 0xff, 0xff, 0xff, 0, 0, 0, 1, 0, 0, 0, 0 };
    try checkFile(a, "A.class", &cls, &rn);
    try std.testing.expectEqual(0, rn.images);
}
