//! unlink: remove one file or symbolic link by name (POSIX.1-2024
//! unlink). Exactly one operand; no option. A directory is an error
//! (status 1). A wrong number of operands is status 2. Windows: a file with
//! the read-only attribute is not removed (the refusal is reported).
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `unlink prog` removes
//!   `prog.exe` when nothing is called `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    if (operands.len > 1) return ctx.usage("extra operand '{s}'", .{operands[1]});
    ctx.cwd.deleteFile(ctx.io, ctx.exe(operands[0])) catch |e| {
        return ctx.fail("cannot unlink '{s}': {s}", .{ operands[0], applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
    };
    return 0;
}

test "unlink's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/unlink.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");

test "a link is removed, what it points to is not" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    try tmp.dir.symLink(testing.io, "a", "s", .{});
    const r = try fstest.run(arena, tmp.dir, &run, "unlink", &.{"s"}, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, "s", .{ .follow_symlinks = false }));
    try testing.expectEqualStrings("A", try tmp.dir.readFileAlloc(testing.io, "a", arena, .unlimited));
}
