//! tree-hash: one sha256 for a directory tree, to check a vendored copy
//! of this repository against a release (D247 S-2).
//!
//!   zig run tools/tree-hash.zig -- <dir>
//!
//! Hashes, for every regular file under <dir> in byte order of its
//! relative path (UTF-8 bytes, '/' separators; empty directories do not
//! count): the path, a NUL, the content length as
//! 8 little-endian bytes, the content. Symbolic links and other
//! non-regular files are an error, so a copy that differs only in them
//! cannot pass. The executable bit does not count. Paths use '/' on every
//! OS. Prints the hex digest.
//!
//! The bytes are the working files, so a checkout must not convert line
//! ends: this repository's .gitattributes (`* -text`) travels with every
//! vendored copy and turns conversion off for it.
const std = @import("std");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) {
        std.debug.print("usage: tree-hash <dir>\n", .{});
        return 2;
    }
    const hex = treeHash(arena, io, args[1]) catch |err| {
        std.debug.print("tree-hash: {s}: {t}\n", .{ args[1], err });
        return 1;
    };
    try std.Io.File.stdout().writeStreamingAll(io, &hex);
    try std.Io.File.stdout().writeStreamingAll(io, "\n");
    return 0;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

pub fn treeHash(arena: std.mem.Allocator, io: std.Io, root: []const u8) ![64]u8 {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);

    var paths: std.ArrayList([]const u8) = .empty;
    var walker = try dir.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |entry| switch (entry.kind) {
        .directory => {},
        .file => {
            const p = try arena.dupe(u8, entry.path);
            std.mem.replaceScalar(u8, p, '\\', '/');
            try paths.append(arena, p);
        },
        else => {
            std.debug.print("tree-hash: {s} is not a regular file\n", .{entry.path});
            return error.NotRegularFile;
        },
    };
    std.mem.sort([]const u8, paths.items, {}, lessThan);

    var h = std.crypto.hash.sha2.Sha256.init(.{});
    for (paths.items) |p| {
        const data = try dir.readFileAlloc(io, p, arena, .limited(1 << 30));
        var len: [8]u8 = undefined;
        std.mem.writeInt(u64, &len, data.len, .little);
        h.update(p);
        h.update(&.{0});
        h.update(&len);
        h.update(data);
    }
    var digest: [32]u8 = undefined;
    h.final(&digest);
    return std.fmt.bytesToHex(digest, .lower);
}
