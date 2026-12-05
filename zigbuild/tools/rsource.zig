//! rsource: R's source tree against its patch series,
//! zigbuild/patches/R-<version>/*.patch (b15-rzig RV5). `zig build fetch`
//! (zigbuild/tools/fetch.zig) applies the series and writes the stamp;
//! build.zig reads the stamp and builds nothing from a tree that does not
//! carry the series. std only: build.zig imports it too.
//!
//! The stamp, <src-dir>/.r-zig-patches, says what the tree carries:
//! - empty: pristine (fetch writes it after extracting, recipe/build.sh
//!   after rattler-build's extraction);
//! - the series' text (`Series.stamp`): the series is applied;
//! - anything else, or no stamp: another series, a tree patched in place
//!   by something else, or a run that stopped half-way (fetch removes the
//!   stamp before the first patch and writes it after the last).
//!
//! The series' text is `sha256sum *.patch`'s output ("<sha256>  <name>"
//! per patch, names in byte order) and a newline, as scripts/zig-build.sh
//! wrote it before RV5, so a tree it stamped on linux or macOS stays
//! valid. On Windows MSYS's sha256sum marks each name with `*` (binary
//! mode), so a tree stamped there before RV5 is `.other`: fetch extracts
//! it again, once (b15-rzig F-RZ32).
const std = @import("std");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const stamp_name = ".r-zig-patches";

pub const State = enum { pristine, applied, other };

pub const Series = struct {
    /// the patch files' names, in byte order
    names: []const []const u8,
    /// their contents, in the same order
    texts: []const []const u8,
    /// the text an applied tree's stamp holds
    stamp: []const u8,
};

/// The `*.patch` files of `patch_dir`. A directory with none is an error:
/// its stamp would be the pristine one.
pub fn load(arena: std.mem.Allocator, io: Io, patch_dir: []const u8) !Series {
    var dir = try Io.Dir.cwd().openDir(io, patch_dir, .{ .iterate = true });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".patch")) continue;
        try names.append(arena, try arena.dupe(u8, e.name));
    }
    if (names.items.len == 0) return error.NoPatches;
    std.mem.sort([]const u8, names.items, {}, lessThan);
    var texts: std.ArrayList([]const u8) = .empty;
    var stamp: std.ArrayList(u8) = .empty;
    for (names.items) |n| {
        const text = try dir.readFileAlloc(io, n, arena, .limited(1 << 24));
        try texts.append(arena, text);
        var d: [Sha256.digest_length]u8 = undefined;
        Sha256.hash(text, &d, .{});
        try stamp.print(arena, "{s}  {s}\n", .{ &std.fmt.bytesToHex(d, .lower), n });
    }
    return .{ .names = names.items, .texts = texts.items, .stamp = stamp.items };
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// What the tree at `src_dir` carries, by its stamp, against `series`
/// (`Series.stamp`).
pub fn state(arena: std.mem.Allocator, io: Io, src_dir: []const u8, series: []const u8) !State {
    const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ src_dir, stamp_name });
    const text = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1 << 20)) catch |err| switch (err) {
        error.FileNotFound => return .other,
        error.StreamTooLong => return .other,
        else => |e| return e,
    };
    if (text.len == 0) return .pristine;
    return if (std.mem.eql(u8, text, series)) .applied else .other;
}

const testing = std.testing;

test "load: the series' stamp is sha256sum *.patch's text, in byte order; no patch is an error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "p");
    try testing.expectError(error.NoPatches, load(ar, io, try tmp.dir.realPathFileAlloc(io, "p", ar)));
    try tmp.dir.writeFile(io, .{ .sub_path = "p/0002-b.patch", .data = "abc" });
    try tmp.dir.writeFile(io, .{ .sub_path = "p/0001-a.patch", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "p/README", .data = "not a patch" });
    const s = try load(ar, io, try tmp.dir.realPathFileAlloc(io, "p", ar));
    try testing.expectEqual(@as(usize, 2), s.names.len);
    try testing.expectEqualStrings("0001-a.patch", s.names[0]);
    try testing.expectEqualStrings("abc", s.texts[1]);
    // `printf abc | sha256sum`, `printf '' | sha256sum`
    try testing.expectEqualStrings(
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  0001-a.patch\n" ++
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  0002-b.patch\n",
        s.stamp,
    );
}

test "state: empty stamp pristine, the series' text applied, anything else or none other" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const src = try tmp.dir.realPathFileAlloc(io, ".", ar);
    const series = "e3b0  0001-a.patch\n";
    try testing.expectEqual(State.other, try state(ar, io, src, series));
    try tmp.dir.writeFile(io, .{ .sub_path = stamp_name, .data = "" });
    try testing.expectEqual(State.pristine, try state(ar, io, src, series));
    try tmp.dir.writeFile(io, .{ .sub_path = stamp_name, .data = series });
    try testing.expectEqual(State.applied, try state(ar, io, src, series));
    try tmp.dir.writeFile(io, .{ .sub_path = stamp_name, .data = "e3b0  0001-a.patch\nffff  0002-b.patch\n" });
    try testing.expectEqual(State.other, try state(ar, io, src, series));
}

test "the R series' stamp is sha256sum's: each line a sha256 and a name, one per patch file" {
    // From zigbuild/tools (rzig/test.sh) or anywhere below the
    // repository's root: the committed series loads, every name ends in
    // .patch, and each line is "<64 hex>  <name>".
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var root: []const u8 = ".";
    var up: usize = 0;
    while (true) : (up += 1) {
        if (Io.Dir.cwd().access(io, try std.fmt.allocPrint(ar, "{s}/zigbuild/patches", .{root}), .{})) |_| break else |_| {}
        if (up == 4) return error.PatchesNotFound;
        root = try std.fmt.allocPrint(ar, "{s}/..", .{root});
    }
    var pdir = try Io.Dir.cwd().openDir(io, try std.fmt.allocPrint(ar, "{s}/zigbuild/patches", .{root}), .{ .iterate = true });
    defer pdir.close(io);
    var it = pdir.iterate();
    var n: usize = 0;
    while (try it.next(io)) |e| {
        if (e.kind != .directory) continue;
        const s = try load(ar, io, try std.fmt.allocPrint(ar, "{s}/zigbuild/patches/{s}", .{ root, e.name }));
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, s.stamp, "\n"), '\n');
        var i: usize = 0;
        while (lines.next()) |line| : (i += 1) {
            try testing.expect(line.len > 66 and std.mem.eql(u8, line[64..66], "  "));
            for (line[0..64]) |c| try testing.expect(std.ascii.isHex(c) and !std.ascii.isUpper(c));
            try testing.expectEqualStrings(s.names[i], line[66..]);
        }
        try testing.expectEqual(s.names.len, i);
        n += 1;
    }
    try testing.expect(n > 0);
}
