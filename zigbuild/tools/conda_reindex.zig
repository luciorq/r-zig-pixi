//! conda-reindex: brings a local channel subdir's repodata.json up to
//! date with its packages after they were rewritten in place:
//!
//!   conda-reindex <channel>/<subdir> [--timestamp=<milliseconds>]
//!
//! rattler-build indexes its --output-dir as it writes each package, so
//! after canonicalize-conda (zigbuild/conda/build.zig's finish step) the
//! records hold the old sha256, md5 and size, and an install from that
//! directory (scripts/conda-consume.sh, a package's test) refuses the
//! file. For each record of "packages" and "packages.conda" whose file is
//! there, this sets the three fields from the file, and with --timestamp
//! its `timestamp` and `indexed_timestamp` (rattler-build's index time,
//! where it wrote one): canonicalize-conda writes epoch * 1000 into each
//! package's info/index.json, and rattler's --exclude-newer refuses a
//! record whose indexed_timestamp is later ("uploaded after the cutoff
//! date"; recipe/emscripten-wasm32's build takes the linux-64 r-zig-base
//! from this channel; wave 19 S11-F34). Nothing else changes
//! but the JSON's layout (two-space indent). Exit 0; 1 with the reason.
//! std only.
const std = @import("std");
const Io = std.Io;
const json = std.json;

fn hex(gpa: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    return std.fmt.allocPrint(gpa, "{x}", .{bytes});
}

/// Sets sha256, md5 and size of each record of `records` from its file in
/// `dir`, and when given `timestamp`, and `indexed_timestamp` where the
/// record has one; returns the number of records updated.
fn update(gpa: std.mem.Allocator, io: Io, dir: Io.Dir, records: *json.ObjectMap, timestamp: ?i64) !usize {
    var n: usize = 0;
    var it = records.iterator();
    while (it.next()) |e| {
        if (e.value_ptr.* != .object) return error.BadRepodata;
        const data = dir.readFileAlloc(io, e.key_ptr.*, gpa, .limited(8 << 30)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => |x| return x,
        };
        defer gpa.free(data);
        var sha: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(data, &sha, .{});
        var md5: [16]u8 = undefined;
        std.crypto.hash.Md5.hash(data, &md5, .{});
        const rec = &e.value_ptr.object;
        try rec.put(gpa, "sha256", .{ .string = try hex(gpa, &sha) });
        try rec.put(gpa, "md5", .{ .string = try hex(gpa, &md5) });
        try rec.put(gpa, "size", .{ .integer = @intCast(data.len) });
        if (timestamp) |t| {
            try rec.put(gpa, "timestamp", .{ .integer = t });
            if (rec.getPtr("indexed_timestamp")) |idx| idx.* = .{ .integer = t };
        }
        n += 1;
    }
    return n;
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    const timestamp_flag = "--timestamp=";
    const timestamp: ?i64 = switch (args.len) {
        2 => null,
        3 => if (std.mem.startsWith(u8, args[2], timestamp_flag))
            std.fmt.parseInt(i64, args[2][timestamp_flag.len..], 10) catch null
        else
            null,
        else => null,
    };
    if (args.len < 2 or args.len > 3 or (args.len == 3 and timestamp == null)) {
        std.debug.print("usage: conda-reindex <channel>/<subdir> [--timestamp=<milliseconds>]\n", .{});
        return 1;
    }
    var dir = Io.Dir.cwd().openDir(io, args[1], .{}) catch |err| {
        std.debug.print("conda-reindex: cannot open {s} ({t})\n", .{ args[1], err });
        return 1;
    };
    defer dir.close(io);
    const text = dir.readFileAlloc(io, "repodata.json", arena, .limited(256 << 20)) catch |err| {
        std.debug.print("conda-reindex: {s}/repodata.json: cannot read ({t})\n", .{ args[1], err });
        return 1;
    };
    var root = json.parseFromSliceLeaky(json.Value, arena, text, .{}) catch |err| {
        std.debug.print("conda-reindex: {s}/repodata.json: not JSON ({t})\n", .{ args[1], err });
        return 1;
    };
    if (root != .object) {
        std.debug.print("conda-reindex: {s}/repodata.json: not a JSON object\n", .{args[1]});
        return 1;
    }
    var n: usize = 0;
    for ([_][]const u8{ "packages", "packages.conda" }) |key| {
        const records = root.object.getPtr(key) orelse continue;
        if (records.* != .object) {
            std.debug.print("conda-reindex: {s}/repodata.json: \"{s}\" is not an object\n", .{ args[1], key });
            return 1;
        }
        n += update(arena, io, dir, &records.object, timestamp) catch |err| {
            std.debug.print("conda-reindex: {s}: {t}\n", .{ args[1], err });
            return 1;
        };
    }
    var out: Io.Writer.Allocating = .init(arena);
    try json.Stringify.value(root, .{ .whitespace = .indent_2 }, &out.writer);
    try out.writer.writeByte('\n');
    dir.writeFile(io, .{ .sub_path = "repodata.json", .data = out.written() }) catch |err| {
        std.debug.print("conda-reindex: {s}/repodata.json: cannot write ({t})\n", .{ args[1], err });
        return 1;
    };
    std.debug.print("conda-reindex: {s}: {d} record(s)\n", .{ args[1], n });
    return 0;
}

test update {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a-1-0.conda", .data = "abc" });
    var v = try json.parseFromSliceLeaky(json.Value, arena, "{\"a-1-0.conda\": {\"timestamp\": 5, \"indexed_timestamp\": 7, \"size\": 1}, \"b-1-0.conda\": {}, \"gone-1-0.conda\": {\"timestamp\": 5}}", .{});
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "b-1-0.conda", .data = "" });
    try std.testing.expectEqual(@as(usize, 2), try update(arena, std.testing.io, tmp.dir, &v.object, null));
    const rec = v.object.get("a-1-0.conda").?.object;
    try std.testing.expectEqual(@as(i64, 3), rec.get("size").?.integer);
    try std.testing.expectEqualStrings("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", rec.get("sha256").?.string);
    try std.testing.expectEqual(@as(i64, 5), rec.get("timestamp").?.integer);
    try std.testing.expectEqual(@as(i64, 7), rec.get("indexed_timestamp").?.integer);
    _ = try update(arena, std.testing.io, tmp.dir, &v.object, 1797537677000);
    const a = v.object.get("a-1-0.conda").?.object;
    try std.testing.expectEqual(@as(i64, 1797537677000), a.get("timestamp").?.integer);
    try std.testing.expectEqual(@as(i64, 1797537677000), a.get("indexed_timestamp").?.integer);
    // no indexed_timestamp: none added
    try std.testing.expect(v.object.get("b-1-0.conda").?.object.get("indexed_timestamp") == null);
    // a record without its file stays as it was
    try std.testing.expectEqual(@as(i64, 5), v.object.get("gone-1-0.conda").?.object.get("timestamp").?.integer);
}
