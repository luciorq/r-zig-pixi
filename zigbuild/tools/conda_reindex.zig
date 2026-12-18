//! conda-reindex: brings a local channel subdir's repodata.json up to
//! date with its packages after they were rewritten in place:
//!
//!   conda-reindex <channel>/<subdir>
//!
//! rattler-build indexes its --output-dir as it writes each package, so
//! after canonicalize-conda (zigbuild/conda/build.zig's finish step) the
//! records hold the old sha256, md5 and size, and an install from that
//! directory (scripts/conda-consume.sh, a package's test) refuses the
//! file. For each record of "packages" and "packages.conda" whose file is
//! there, this sets the three fields from the file; nothing else changes
//! but the JSON's layout (two-space indent). Exit 0; 1 with the reason.
//! std only.
const std = @import("std");
const Io = std.Io;
const json = std.json;

fn hex(gpa: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    return std.fmt.allocPrint(gpa, "{x}", .{bytes});
}

/// Sets sha256, md5 and size of each record of `records` from its file in
/// `dir`; returns the number of records updated.
fn update(gpa: std.mem.Allocator, io: Io, dir: Io.Dir, records: *json.ObjectMap) !usize {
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
        n += 1;
    }
    return n;
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) {
        std.debug.print("usage: conda-reindex <channel>/<subdir>\n", .{});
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
        n += update(arena, io, dir, &records.object) catch |err| {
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
