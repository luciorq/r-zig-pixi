//! fsops: the file operations of R's bootstrap and of `zig build check`,
//! in process (b15-rzig RV6, b15-hostleaks-small HL2). R's build ran
//! them as rm, cp, chmod, mkdir, unzip, gzip and, for the Windows check
//! tree, `sh -c`, by name from PATH: the env's coreutils, MSYS2's on
//! Windows, and there a shell from wherever PATH found one. bootgate
//! (bootgate.zig) runs them: a gated bootstrap step whose command starts
//! with an op, or `bootgate op <op> <arg>...` for the steps that always
//! run. std only.
//!
//!   @fresh-tree <dst> <src> [<sub>=<src>]...
//!       dst removed, then a copy of src's contents, and of each further
//!       src into dst/<sub>: files keep their mode, made user-writable
//!       (`cp -R` then `chmod -R u+w`; Windows: their attributes);
//!       symbolic links stay links (unix)
//!   @copy-file <src> <dst>    a file, made user-writable; into dst when dst
//!                             is a directory or ends in `/` (`cp`)
//!   @rm-file <file>...        a missing one too (`rm -f`)
//!   @mkdir <dir>...           with its parents (`mkdir -p`)
//!   @executable <file>...     +x (`chmod +x`); nothing on Windows
//!   @writable <path>...       u+w, directories recursively (`chmod -R u+w`);
//!                             nothing on Windows
//!   @unzip <zip> <dir>        every entry, replacing what is there, its
//!                             CRC-32 checked, with the unix mode the zip
//!                             records (`unzip -qo`)
//!   @gzip <file>...           <file>.gz in its place: deflate at level 9
//!                             in a gzip member with no name and time 0
//!                             (`gzip -9fn`), the file's mode kept
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Dir = Io.Dir;

pub const usage =
    \\  @fresh-tree <dst> <src> [<sub>=<src>]...
    \\  @copy-file <src> <dst>
    \\  @rm-file <file>...
    \\  @mkdir <dir>...
    \\  @executable <file>...
    \\  @writable <path>...
    \\  @unzip <zip> <dir>
    \\  @gzip <file>...
    \\
;

const Op = enum { @"fresh-tree", @"copy-file", @"rm-file", mkdir, executable, writable, unzip, gzip };

/// Whether `arg` names an op: an argument a real command never starts with.
pub fn isOp(arg: []const u8) bool {
    return arg.len > 1 and arg[0] == '@';
}

/// Runs the op `argv` names (`@<op> <arg>...`): 0, or 1 with the reason on
/// stderr; 2 for an unknown op or a wrong number of arguments.
pub fn run(arena: std.mem.Allocator, io: Io, argv: []const []const u8) u8 {
    const op = if (argv.len > 0 and isOp(argv[0])) std.meta.stringToEnum(Op, argv[0][1..]) else null;
    const args = if (argv.len > 0) argv[1..] else argv;
    const ok_count = if (op) |o| switch (o) {
        .@"fresh-tree" => args.len >= 2,
        .@"copy-file", .unzip => args.len == 2,
        else => true,
    } else false;
    if (!ok_count) {
        std.debug.print("error: not an op, or not its arguments: {s}\nops:\n{s}", .{ if (argv.len > 0) argv[0] else "(none)", usage });
        return 2;
    }
    runOp(arena, io, op.?, args) catch |err| {
        std.debug.print("error: {s}: {t}\n", .{ argv[0], err });
        return 1;
    };
    return 0;
}

fn runOp(arena: std.mem.Allocator, io: Io, op: Op, args: []const []const u8) !void {
    switch (op) {
        .@"fresh-tree" => try freshTree(arena, io, args[0], args[1], args[2..]),
        .@"copy-file" => try copyFile(arena, io, args[0], args[1]),
        .@"rm-file" => for (args) |f| try rmFile(io, f),
        .mkdir => for (args) |d| try Dir.cwd().createDirPath(io, d),
        .executable => for (args) |f| try executable(io, f),
        .writable => for (args) |p| try writable(arena, io, p),
        .unzip => try unzip(arena, io, args[0], args[1]),
        .gzip => for (args) |f| try gzip(arena, io, f),
    }
}

/// u+w. Windows: as it is (zig 0.17.1's Permissions.setReadOnly does not
/// compile there; nothing these steps copy is read-only: zig's cache and
/// fetch.zig's extraction write plain files).
fn userWritable(p: Io.File.Permissions) Io.File.Permissions {
    if (builtin.os.tag == .windows) return p;
    return .fromMode(p.toMode() | 0o200);
}

fn freshTree(arena: std.mem.Allocator, io: Io, dst: []const u8, src: []const u8, subs: []const []const u8) !void {
    const cwd = Dir.cwd();
    try cwd.deleteTree(io, dst);
    try copyTree(arena, io, src, dst);
    for (subs) |s| {
        const eq = std.mem.indexOfScalar(u8, s, '=') orelse {
            std.debug.print("error: @fresh-tree: {s} is not <sub>=<src>\n", .{s});
            return error.BadArgument;
        };
        try copyTree(arena, io, s[eq + 1 ..], try std.fmt.allocPrint(arena, "{s}/{s}", .{ dst, s[0..eq] }));
    }
}

/// src's contents into dst (created, with its parents).
fn copyTree(arena: std.mem.Allocator, io: Io, src: []const u8, dst: []const u8) !void {
    const cwd = Dir.cwd();
    var from = cwd.openDir(io, src, .{ .iterate = true }) catch |err| {
        std.debug.print("error: @fresh-tree: {s}: {t}\n", .{ src, err });
        return err;
    };
    defer from.close(io);
    try cwd.createDirPath(io, dst);
    var to = try cwd.openDir(io, dst, .{});
    defer to.close(io);
    var w = try from.walk(arena);
    defer w.deinit();
    while (try w.next(io)) |e| switch (e.kind) {
        .directory => try to.createDirPath(io, e.path),
        .sym_link => {
            if (builtin.os.tag == .windows) {
                std.debug.print("error: @fresh-tree: {s}/{s} is a symbolic link\n", .{ src, e.path });
                return error.SymLink;
            }
            var buf: [Dir.max_path_bytes]u8 = undefined;
            const n = try e.dir.readLink(io, e.basename, &buf);
            try to.symLink(io, buf[0..n], e.path, .{});
        },
        else => {
            const st = try e.dir.statFile(io, e.basename, .{ .follow_symlinks = false });
            try e.dir.copyFile(e.basename, to, e.path, io, .{ .permissions = userWritable(st.permissions), .make_path = true });
        },
    };
}

fn copyFile(arena: std.mem.Allocator, io: Io, src: []const u8, dst: []const u8) !void {
    const cwd = Dir.cwd();
    const into = std.mem.endsWith(u8, dst, "/") or if (cwd.statFile(io, dst, .{})) |st| st.kind == .directory else |_| false;
    const to = if (into) try std.fmt.allocPrint(arena, "{s}/{s}", .{ std.mem.trimEnd(u8, dst, "/"), std.fs.path.basename(src) }) else dst;
    const st = try cwd.statFile(io, src, .{});
    try cwd.copyFile(src, cwd, to, io, .{ .permissions = userWritable(st.permissions) });
}

fn rmFile(io: Io, f: []const u8) !void {
    Dir.cwd().deleteFile(io, f) catch |err| switch (err) {
        error.FileNotFound => {},
        else => |e| return e,
    };
}

fn executable(io: Io, f: []const u8) !void {
    if (builtin.os.tag == .windows) return;
    const st = try Dir.cwd().statFile(io, f, .{});
    try Dir.cwd().setFilePermissions(io, f, .fromMode(st.permissions.toMode() | 0o111), .{});
}

fn writable(arena: std.mem.Allocator, io: Io, path: []const u8) !void {
    if (builtin.os.tag == .windows) return; // userWritable
    const cwd = Dir.cwd();
    const st = try cwd.statFile(io, path, .{ .follow_symlinks = false });
    if (st.kind != .directory) {
        if (st.kind != .sym_link) try cwd.setFilePermissions(io, path, userWritable(st.permissions), .{});
        return;
    }
    try cwd.setFilePermissions(io, path, userWritable(st.permissions), .{});
    var dir = try cwd.openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    var w = try dir.walk(arena);
    defer w.deinit();
    while (try w.next(io)) |e| {
        if (e.kind == .sym_link) continue;
        const est = try e.dir.statFile(io, e.basename, .{ .follow_symlinks = false });
        try e.dir.setFilePermissions(io, e.basename, userWritable(est.permissions), .{});
    }
}

fn unzip(arena: std.mem.Allocator, io: Io, zip_path: []const u8, dst_path: []const u8) !void {
    const cwd = Dir.cwd();
    var file = try cwd.openFile(io, zip_path, .{});
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var fr = file.reader(io, &buf);
    try cwd.createDirPath(io, dst_path);
    var dst = try cwd.openDir(io, dst_path, .{});
    defer dst.close(io);
    var it = try std.zip.Iterator.init(&fr);
    var name_buf: [Dir.max_path_bytes]u8 = undefined;
    while (try it.next()) |entry| {
        const mode = try unixMode(&fr, entry);
        const name = try entry.getFilename(&fr, &name_buf, .{});
        if (name[name.len - 1] == '/') {
            const d = name[0 .. name.len - 1];
            try dst.createDirPath(io, d);
            try setMode(io, dst, d, mode);
            continue;
        }
        var out: Io.Writer.Allocating = .init(arena);
        try entry.extractTo(&fr, &out.writer);
        const data = out.written();
        if (std.hash.Crc32.hash(data) != entry.crc32) {
            std.debug.print("error: @unzip: {s}: {s}: CRC-32 mismatch\n", .{ zip_path, name });
            return error.Crc32Mismatch;
        }
        if (std.fs.path.dirname(name)) |d| try dst.createDirPath(io, d);
        try dst.writeFile(io, .{ .sub_path = name, .data = data });
        try setMode(io, dst, name, mode);
    }
}

fn setMode(io: Io, dir: Dir, path: []const u8, mode: ?u32) !void {
    if (builtin.os.tag != .windows) {
        if (mode) |m| try dir.setFilePermissions(io, path, .fromMode(@intCast(m)), .{});
    }
}

/// The permissions an entry made on unix records (its central directory
/// header's external attributes, high half), as unzip restores them;
/// null for another system's entry, an entry without them, or Windows.
fn unixMode(fr: *Io.File.Reader, entry: std.zip.Iterator.Entry) !?u32 {
    if (builtin.os.tag == .windows) return null;
    // version made by (offset 4, its high byte the system: 3 is unix) to
    // the external attributes (offset 38)
    var h: [38]u8 = undefined;
    try fr.seekTo(entry.header_zip_offset + 4);
    try fr.interface.readSliceAll(&h);
    if (h[1] != 3) return null;
    const m = (std.mem.readInt(u32, h[34..38], .little) >> 16) & 0o777;
    return if (m == 0) null else m;
}

fn gzip(arena: std.mem.Allocator, io: Io, path: []const u8) !void {
    const cwd = Dir.cwd();
    const st = try cwd.statFile(io, path, .{});
    const data = try cwd.readFileAlloc(io, path, arena, .limited(1 << 30));
    const gz = try std.fmt.allocPrint(arena, "{s}.gz", .{path});
    try cwd.writeFile(io, .{ .sub_path = gz, .data = try deflateGzip(arena, data), .flags = .{ .permissions = st.permissions } });
    try cwd.deleteFile(io, path);
}

/// `data` as one gzip member, deflate level 9, with gzip -9n's header (no
/// name, time 0, maximum compression, OS unix); the deflate stream is
/// std's, a little larger than zlib's.
fn deflateGzip(arena: std.mem.Allocator, data: []const u8) ![]u8 {
    // the compressor writes its header into the output's buffer at once
    var out: Io.Writer.Allocating = try .initCapacity(arena, 64 * 1024);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var c: std.compress.flate.Compress = try .init(&out.writer, &window, .gzip, .level_9);
    try c.writer.writeAll(data);
    try c.finish();
    const gz = try out.toOwnedSlice();
    // XFL 2, maximum compression, as gzip -9 says (std writes 0)
    gz[8] = 2;
    return gz;
}

// ---------------------------------------------------------------------------
// `zig test zigbuild/tools/bootgate.zig` (rzig's test.sh runs it)

const testing = std.testing;

fn testRoot(ar: std.mem.Allocator, tmp: *testing.TmpDir) ![]const u8 {
    return tmp.dir.realPathFileAlloc(testing.io, ".", ar);
}

test "@fresh-tree: dst replaced by src's contents and each <sub>=<src>; a read-only file comes out writable" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const r = try testRoot(ar, &tmp);
    try tmp.dir.createDirPath(io, "src/a/b");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/a/b/f", .data = "f" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/top", .data = "top" });
    // 0555 by chmod, which the umask does not mask (a create's mode it does)
    if (builtin.os.tag != .windows) try tmp.dir.setFilePermissions(io, "src/top", .fromMode(0o555), .{});
    try tmp.dir.createDirPath(io, "tests/x");
    try tmp.dir.writeFile(io, .{ .sub_path = "tests/x/t.R", .data = "t" });
    try tmp.dir.createDirPath(io, "dst/stale");
    try tmp.dir.writeFile(io, .{ .sub_path = "dst/stale/old", .data = "old" });
    const p = struct {
        fn f(a: std.mem.Allocator, root: []const u8, sub: []const u8) []const u8 {
            return std.fmt.allocPrint(a, "{s}/{s}", .{ root, sub }) catch unreachable;
        }
    }.f;
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@fresh-tree", p(ar, r, "dst"), p(ar, r, "src"), try std.fmt.allocPrint(ar, "tests={s}", .{p(ar, r, "tests")}) }));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "dst/stale", .{}));
    try testing.expectEqualStrings("f", try tmp.dir.readFileAlloc(io, "dst/a/b/f", ar, .limited(10)));
    try testing.expectEqualStrings("t", try tmp.dir.readFileAlloc(io, "dst/tests/x/t.R", ar, .limited(10)));
    // 0555 + u+w; the copy is created with that mode, so the umask masks
    // it as it masks cp's (0755 under umask 022, 0750 under 027): user
    // rwx, and no write bit for group or others
    if (builtin.os.tag != .windows) {
        const m: u32 = @intCast((try tmp.dir.statFile(io, "dst/top", .{})).permissions.toMode() & 0o777);
        try testing.expectEqual(@as(u32, 0o700), m & 0o700);
        try testing.expectEqual(@as(u32, 0), m & 0o022);
    }
    // a missing src fails
    try testing.expectEqual(@as(u8, 1), run(ar, io, &.{ "@fresh-tree", p(ar, r, "dst"), p(ar, r, "nowhere") }));
    // usage
    try testing.expectEqual(@as(u8, 2), run(ar, io, &.{ "@fresh-tree", p(ar, r, "dst") }));
    try testing.expectEqual(@as(u8, 2), run(ar, io, &.{ "@nope", "x" }));
}

test "@copy-file into a directory or to a file; @rm-file of a missing file; @mkdir; @executable" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const r = try testRoot(ar, &tmp);
    try tmp.dir.writeFile(io, .{ .sub_path = "f.tab", .data = "morley" });
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@mkdir", try std.fmt.allocPrint(ar, "{s}/d/e", .{r}) }));
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@copy-file", try std.fmt.allocPrint(ar, "{s}/f.tab", .{r}), try std.fmt.allocPrint(ar, "{s}/d/e/", .{r}) }));
    try testing.expectEqualStrings("morley", try tmp.dir.readFileAlloc(io, "d/e/f.tab", ar, .limited(10)));
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@copy-file", try std.fmt.allocPrint(ar, "{s}/f.tab", .{r}), try std.fmt.allocPrint(ar, "{s}/d", .{r}) }));
    try testing.expectEqualStrings("morley", try tmp.dir.readFileAlloc(io, "d/f.tab", ar, .limited(10)));
    try tmp.dir.writeFile(io, .{ .sub_path = "d/base", .data = "old" });
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@copy-file", try std.fmt.allocPrint(ar, "{s}/f.tab", .{r}), try std.fmt.allocPrint(ar, "{s}/d/base", .{r}) }));
    try testing.expectEqualStrings("morley", try tmp.dir.readFileAlloc(io, "d/base", ar, .limited(10)));
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@rm-file", try std.fmt.allocPrint(ar, "{s}/d/base", .{r}), try std.fmt.allocPrint(ar, "{s}/d/none", .{r}) }));
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "d/base", .{}));
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@executable", try std.fmt.allocPrint(ar, "{s}/f.tab", .{r}) }));
    if (builtin.os.tag != .windows) {
        try testing.expect((try tmp.dir.statFile(io, "f.tab", .{})).permissions.toMode() & 0o111 == 0o111);
        try tmp.dir.setFilePermissions(io, "d/f.tab", .fromMode(0o444), .{});
        try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@writable", try std.fmt.allocPrint(ar, "{s}/d", .{r}) }));
        try testing.expect((try tmp.dir.statFile(io, "d/f.tab", .{})).permissions.toMode() & 0o200 != 0);
    }
}

test "@gzip: level 9, no name, time 0; twice the same bytes; gunzips back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const r = try testRoot(ar, &tmp);
    var text_list: std.ArrayList(u8) = .empty;
    for (0..200) |_| try text_list.appendSlice(ar, "StartFontMetrics 4.1\nFontName Helvetica\n");
    const text = text_list.items;
    var outs: [2][]const u8 = undefined;
    for (&outs) |*o| {
        try tmp.dir.writeFile(io, .{ .sub_path = "Helvetica.afm", .data = text });
        try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@gzip", try std.fmt.allocPrint(ar, "{s}/Helvetica.afm", .{r}) }));
        try testing.expectError(error.FileNotFound, tmp.dir.access(io, "Helvetica.afm", .{}));
        o.* = try tmp.dir.readFileAlloc(io, "Helvetica.afm.gz", ar, .limited(1 << 20));
    }
    try testing.expectEqualSlices(u8, outs[0], outs[1]);
    // ID1 ID2 CM FLG, MTIME 0, XFL 2, OS 3 (unix): gzip -9n's header
    try testing.expectEqualSlices(u8, &.{ 0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 2, 3 }, outs[0][0..10]);
    try testing.expect(outs[0].len < text.len / 10);
    var in: Io.Reader = .fixed(outs[0]);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var d: std.compress.flate.Decompress = .init(&in, .gzip, &window);
    try testing.expectEqualStrings(text, try d.reader.allocRemaining(ar, .limited(1 << 20)));
}

test "@unzip: entries and directories, replacing what is there" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const r = try testRoot(ar, &tmp);
    // a stored zip: zoneinfo/ and zoneinfo/UTC ("TZif"), by hand
    var z: std.ArrayList(u8) = .empty;
    const Ent = struct { name: []const u8, data: []const u8 };
    const ents = [_]Ent{ .{ .name = "zoneinfo/", .data = "" }, .{ .name = "zoneinfo/UTC", .data = "TZif2" } };
    var offs: [ents.len]u32 = undefined;
    for (ents, 0..) |e, i| {
        offs[i] = @intCast(z.items.len);
        try z.appendSlice(ar, &.{ 'P', 'K', 3, 4 });
        try z.print(ar, "{f}", .{zipLe(&.{ 10, 0, 0, 0, 0 }, &.{ std.hash.Crc32.hash(e.data), @intCast(e.data.len), @intCast(e.data.len) }, &.{ @intCast(e.name.len), 0 })});
        try z.appendSlice(ar, e.name);
        try z.appendSlice(ar, e.data);
    }
    const cd: u32 = @intCast(z.items.len);
    for (ents, 0..) |e, i| {
        try z.appendSlice(ar, &.{ 'P', 'K', 1, 2 });
        // made by unix (3), with the modes unzip restores: 0755, 0644
        try z.print(ar, "{f}", .{zipLe(&.{ 0x0314, 10, 0, 0, 0, 0 }, &.{ std.hash.Crc32.hash(e.data), @intCast(e.data.len), @intCast(e.data.len) }, &.{ @intCast(e.name.len), 0, 0, 0, 0 })});
        var attr: [4]u8 = undefined;
        std.mem.writeInt(u32, &attr, @as(u32, if (e.data.len == 0) 0o40755 else 0o100644) << 16, .little);
        try z.appendSlice(ar, &attr); // external attributes
        var o: [4]u8 = undefined;
        std.mem.writeInt(u32, &o, offs[i], .little);
        try z.appendSlice(ar, &o);
        try z.appendSlice(ar, e.name);
    }
    const cd_size: u32 = @intCast(z.items.len - cd);
    try z.appendSlice(ar, &.{ 'P', 'K', 5, 6, 0, 0, 0, 0, ents.len, 0, ents.len, 0 });
    var w4: [4]u8 = undefined;
    std.mem.writeInt(u32, &w4, cd_size, .little);
    try z.appendSlice(ar, &w4);
    std.mem.writeInt(u32, &w4, cd, .little);
    try z.appendSlice(ar, &w4);
    try z.appendSlice(ar, &.{ 0, 0 });
    try tmp.dir.writeFile(io, .{ .sub_path = "z.zip", .data = z.items });
    try tmp.dir.createDirPath(io, "share/zoneinfo");
    try tmp.dir.writeFile(io, .{ .sub_path = "share/zoneinfo/UTC", .data = "an older one" });
    try testing.expectEqual(@as(u8, 0), run(ar, io, &.{ "@unzip", try std.fmt.allocPrint(ar, "{s}/z.zip", .{r}), try std.fmt.allocPrint(ar, "{s}/share", .{r}) }));
    try testing.expectEqualStrings("TZif2", try tmp.dir.readFileAlloc(io, "share/zoneinfo/UTC", ar, .limited(100)));
    if (builtin.os.tag != .windows) {
        try testing.expectEqual(@as(u32, 0o644), @as(u32, @intCast((try tmp.dir.statFile(io, "share/zoneinfo/UTC", .{})).permissions.toMode() & 0o777)));
        try testing.expectEqual(@as(u32, 0o755), @as(u32, @intCast((try tmp.dir.statFile(io, "share/zoneinfo", .{})).permissions.toMode() & 0o777)));
    }
}

/// A zip header's little-endian fields: u16s, then u32s, then u16s.
fn zipLe(a: []const u16, b: []const u32, c: []const u16) ZipLe {
    return .{ .a = a, .b = b, .c = c };
}
const ZipLe = struct {
    a: []const u16,
    b: []const u32,
    c: []const u16,
    pub fn format(self: ZipLe, w: *Io.Writer) Io.Writer.Error!void {
        for (self.a) |v| try w.writeInt(u16, v, .little);
        for (self.b) |v| try w.writeInt(u32, v, .little);
        for (self.c) |v| try w.writeInt(u16, v, .little);
    }
};
