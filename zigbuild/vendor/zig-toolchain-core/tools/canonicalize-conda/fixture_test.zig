//! Test 1 of README.md: fixture/in.conda canonicalized with the README's
//! epoch and maps gives fixture/expected.sha256. Needs libzstd (zig
//! build test -Dzig-libs=...).
const std = @import("std");
const main = @import("main.zig");
const text = @import("text.zig");

test "fixture: in.conda -> expected.sha256" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "out.conda", .data = @embedFile("fixture/in.conda") });
    const path = try std.fs.path.join(a, &.{ std.testing.TmpDir.parent_dir_path, &tmp.sub_path, "out.conda" });
    const maps = try text.parseMaps(a, &.{ "/home/runner/work/x/o=/o", "/home/runner/work/x/channel=/channel" });
    try main.canonicalize(a, io, path, 1796688000, maps);
    const got = try tmp.dir.readFileAlloc(io, "out.conda", a, .limited(1 << 20));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(got, &digest, .{});
    const want = @embedFile("fixture/expected.sha256")[0..64];
    try std.testing.expectEqualStrings(want, &std.fmt.bytesToHex(digest, .lower));
}
