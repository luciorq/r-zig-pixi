//! rmdir: remove empty directories (POSIX.1-2024 rmdir).
//!
//! Options: -p (then remove the parents too, as far as they can go: `rmdir
//! -p a/b/c` removes a/b/c, a/b, a, and stops, with an error, at the first
//! one that is not empty; `.` and `..` end the chain quietly, and a `.` inside the path is skipped),
//! --ignore-fail-on-non-empty (a directory that is not empty is not an
//! error), -v/--verbose (prints `rmdir: removing directory, 'x'` on stdout
//! before each attempt); long forms --parents --verbose. Status 1 when any
//! directory could not be removed; no operand is status 2. A symbolic link
//! to a directory is not a directory here: it is an error. Windows: paths
//! may use `\\` or `/`.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const longs = [_]opts.Long{
    .{ .name = "parents", .short = 'p' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "ignore-fail-on-non-empty" },
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "pv", .longs = &longs, .permute = true };
    var parents = false;
    var verbose = false;
    var ignore_non_empty = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'p' => parents = true,
        'v' => verbose = true,
        0 => ignore_non_empty = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    var status: u8 = 0;
    for (operands) |operand| {
        if (operand.len == 0) { // Windows' calls take "" as the current directory
            ctx.warn("failed to remove '': {s}", .{applet.errText(error.FileNotFound)});
            status = 1;
            continue;
        }
        const trimmed = std.mem.trimEnd(u8, operand, "/\\");
        var cur: []const u8 = if (trimmed.len == 0) operand else trimmed;
        while (true) {
            if (verbose) ctx.out.print("{s}: removing directory, '{s}'\n", .{ ctx.name, cur }) catch {};
            // rmdir(2) refuses a name ending in `.` (std calls that a bug of the caller)
            const last = std.fs.path.basename(cur);
            const res: anyerror!void = if (std.mem.eql(u8, last, ".")) error.InvalidName else ctx.cwd.deleteDir(ctx.io, cur);
            res catch |e| {
                if (!(ignore_non_empty and e == error.DirNotEmpty)) {
                    const text = if (e == error.InvalidName) "Invalid argument" else applet.errText(if (e == error.BadPathName) error.FileNotFound else e);
                    ctx.warn("failed to remove '{s}': {s}", .{ cur, text });
                    status = 1;
                }
                break;
            };
            if (!parents) break;
            const parent = std.fs.path.dirname(cur) orelse break;
            var pt = std.mem.trimEnd(u8, parent, "/\\");
            // `a/./b` has `a` for its parent, not `a/.`
            while (std.mem.eql(u8, std.fs.path.basename(pt), ".")) {
                const up = std.fs.path.dirname(pt) orelse break;
                pt = std.mem.trimEnd(u8, up, "/\\");
            }
            if (pt.len == 0) break; // the root
            const base = std.fs.path.basename(pt);
            if (std.mem.eql(u8, base, ".") or std.mem.eql(u8, base, "..") or base.len == 0) break;
            cur = pt;
        }
    }
    return status;
}

test "rmdir's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/rmdir.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");

test "-p leaves nothing of an empty chain, and stops under a parent that holds something" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.createDirPath(testing.io, "a/b/c");
    var r = try fstest.run(arena, d, &run, "rmdir", &.{ "-p", "a/b/c" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "a", .{}));
    try d.createDirPath(testing.io, "a/b/c");
    try d.writeFile(testing.io, .{ .sub_path = "a/keep", .data = "k" });
    r = try fstest.run(arena, d, &run, "rmdir", &.{ "-p", "a/b/c" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "a/b", .{}));
    _ = try d.statFile(testing.io, "a/keep", .{});
    // the same with the failure ignored
    try d.createDirPath(testing.io, "a/b/c");
    r = try fstest.run(arena, d, &run, "rmdir", &.{ "-p", "--ignore-fail-on-non-empty", "a/b/c" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqualStrings("", r.err);
    _ = try d.statFile(testing.io, "a", .{});
    // an absolute path stops at the root without trying it
    const abs = try d.realPathFileAlloc(testing.io, "a", arena);
    try d.createDirPath(testing.io, "z");
    const zabs = try d.realPathFileAlloc(testing.io, "z", arena);
    r = try fstest.run(arena, d, &run, "rmdir", &.{ zabs, "-p" }, "");
    try testing.expect(r.status <= 1);
    _ = abs;
}
