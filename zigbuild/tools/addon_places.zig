//! The check that scripts/release-assets.py's ADDONS names the add-ons
//! of zigbuild/addons.tsv, in its order. release.yaml's assemble job
//! stops on any difference (release-assets.py's checkout_addons), and it
//! runs only at a release: the openblas add-on (2026-12-19) went unseen
//! there until a dry run of release.yaml on build 21's files (just-works,
//! 2026-12-31).
//!
//! Run from the repository's root (rzig-test, every platform):
//!   zig test zigbuild/tools/addon_places.zig
const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const addons = @import("addons.zig");

/// The quoted names of `py`'s `ADDONS = (...)` line.
fn releaseAddons(arena: mem.Allocator, py: []const u8) ![]const []const u8 {
    const key = "\nADDONS = (";
    const s = (mem.indexOf(u8, py, key) orelse return error.NoAddons) + key.len;
    const e = mem.indexOfScalarPos(u8, py, s, ')') orelse return error.NoAddons;
    var out: std.ArrayList([]const u8) = .empty;
    var rest = py[s..e];
    while (mem.indexOfScalar(u8, rest, '"')) |a| {
        const b = mem.indexOfScalarPos(u8, rest, a + 1, '"') orelse return error.NoAddons;
        try out.append(arena, rest[a + 1 .. b]);
        rest = rest[b + 1 ..];
    }
    return out.items;
}

test releaseAddons {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const got = try releaseAddons(a, "x = 1\nADDONS = (\"graphics\", \"tcltk\")\nY = (\"no\")\n");
    try testing.expectEqual(@as(usize, 2), got.len);
    try testing.expectEqualStrings("graphics", got[0]);
    try testing.expectEqualStrings("tcltk", got[1]);
    try testing.expectError(error.NoAddons, releaseAddons(a, "ADDONS = ()\n"));
}

test "release-assets.py's ADDONS are addons.tsv's add-ons, in its order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const cwd = std.Io.Dir.cwd();
    const tsv = try cwd.readFileAlloc(testing.io, "zigbuild/addons.tsv", a, .limited(1 << 20));
    const py = try cwd.readFileAlloc(testing.io, "scripts/release-assets.py", a, .limited(1 << 20));
    const t = try addons.parseTable(a, tsv, .linux, "");
    const got = try releaseAddons(a, py);
    if (got.len != t.names.len) std.debug.print("addons.tsv: {d} add-ons, release-assets.py ADDONS: {d}\n", .{ t.names.len, got.len });
    try testing.expectEqual(t.names.len, got.len);
    for (t.names, got) |x, y| try testing.expectEqualStrings(x, y);
}
