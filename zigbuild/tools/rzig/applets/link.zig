//! link: make a hard link, `link FILE1 FILE2` (POSIX.1-2024 link). Exactly
//! two operands; no option. FILE2 must not exist; a directory as FILE1 is
//! an error (status 1); a symbolic link as FILE1 is linked itself, not
//! followed (on Windows it is). A wrong number of operands is status 2.
//! Windows: CreateHardLinkW (fsmode.hardLink), NTFS only.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): as `ln`: `link prog x`
//!   links `prog.exe`, a program's link is `x.exe`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsmode = @import("fsmode.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    const operands = p.rest();
    if (operands.len < 2) return ctx.usage("missing operand", .{});
    if (operands.len > 2) return ctx.usage("extra operand '{s}'", .{operands[2]});
    // Windows: `link prog x` links `prog.exe`, and a program's link is `x.exe` (fsmode.exeFile, programName)
    const target = ctx.exe(operands[0]);
    const new = fsmode.programName(ctx.io, ctx.arena, ctx.cwd, target, operands[1]);
    fsmode.hardLink(ctx, target, new, false) catch |e| {
        return ctx.fail("cannot create link '{s}' to '{s}': {s}", .{ operands[1], operands[0], applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
    };
    return 0;
}

test "link's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/link.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");

test "a hard link has the inode, and a link of a symbolic link is a symbolic link" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    var r = try fstest.run(arena, d, &run, "link", &.{ "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual((try d.statFile(testing.io, "a", .{})).inode, (try d.statFile(testing.io, "b", .{})).inode);
    try testing.expectEqual(@as(std.Io.File.NLink, 2), (try d.statFile(testing.io, "a", .{})).nlink);
    try d.symLink(testing.io, "a", "s", .{});
    r = try fstest.run(arena, d, &run, "link", &.{ "s", "t" }, "");
    var buf: [8]u8 = undefined;
    try testing.expectEqualStrings("a", buf[0..try d.readLink(testing.io, "t", &buf)]);
}
