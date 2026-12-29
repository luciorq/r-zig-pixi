//! yes: write the operands, joined by spaces, as a line, again and again
//! (`y` when there are none). It ends only when the output closes: the
//! write error then goes to the caller, which treats it as a reader that
//! went away (no message). The only option is `--`; any other word that
//! starts with a dash is an unknown option (status 2).
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    const words = p.rest();
    var line: std.ArrayList(u8) = .empty;
    if (words.len == 0) {
        try line.appendSlice(ctx.arena, "y");
    } else for (words, 0..) |w, i| {
        if (i > 0) try line.append(ctx.arena, ' ');
        try line.appendSlice(ctx.arena, w);
    }
    try line.append(ctx.arena, '\n');
    // many lines to a write: fewer calls
    var block: std.ArrayList(u8) = .empty;
    const target = 16 * 1024;
    var copies = @max(1, target / line.items.len);
    while (copies > 0) : (copies -= 1) try block.appendSlice(ctx.arena, line.items);
    while (true) try ctx.out.writeAll(block.items);
}

const misctest = @import("misctest.zig");

fn firstBytes(args: []const []const u8, n: usize) ![]const u8 {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const small = try std.testing.allocator.alloc(u8, n);
    defer std.testing.allocator.free(small);
    var w: std.Io.Writer = .fixed(small);
    f.ctx.out = &w;
    try std.testing.expectError(error.WriteFailed, f.run(&run, args));
    return std.testing.allocator.dupe(u8, w.buffered());
}

test "yes writes y lines, or its words, until the output closes" {
    const t = std.testing;
    const a = try firstBytes(&.{}, 7);
    defer t.allocator.free(a);
    try t.expectEqualStrings("y\ny\ny\ny", a);
    const b = try firstBytes(&.{ "a", "b c" }, 11);
    defer t.allocator.free(b);
    try t.expectEqualStrings("a b c\na b c", b);
    const c = try firstBytes(&.{""}, 3);
    defer t.allocator.free(c);
    try t.expectEqualStrings("\n\n\n", c);
    const d = try firstBytes(&.{ "--", "-n" }, 6);
    defer t.allocator.free(d);
    try t.expectEqualStrings("-n\n-n\n", d);
}

test "a long word is written whole" {
    const t = std.testing;
    const word: []const u8 = &@as([40000]u8, @splat('x'));
    const a = try firstBytes(&.{word}, 40002);
    defer t.allocator.free(a);
    try t.expectEqual(@as(usize, 40002), a.len);
    try t.expectEqual(@as(u8, '\n'), a[40000]);
}

test "yes: many command lines" {
    const t = std.testing;
    const Case = struct { args: []const []const u8, n: usize, want: []const u8 };
    const cases = [_]Case{
        .{ .args = &.{}, .n = 4, .want = "y\ny\n" },
        .{ .args = &.{"a"}, .n = 6, .want = "a\na\na\n" },
        .{ .args = &.{ "a", "b" }, .n = 8, .want = "a b\na b\n" },
        .{ .args = &.{ "a", "", "b" }, .n = 7, .want = "a  b\na  b\n"[0..7] },
        .{ .args = &.{ "--", "a" }, .n = 4, .want = "a\na\n" },
        .{ .args = &.{"--"}, .n = 4, .want = "y\ny\n" },
        .{ .args = &.{ "--", "--" }, .n = 6, .want = "--\n--\n" },
        .{ .args = &.{ "a", "--" }, .n = 6, .want = "a --\na --\n"[0..6] },
        .{ .args = &.{"-"}, .n = 4, .want = "-\n-\n" },
        .{ .args = &.{"é"}, .n = 6, .want = "é\né\n"[0..6] },
        .{ .args = &.{"a b"}, .n = 8, .want = "a b\na b\n" },
        .{ .args = &.{"\\n"}, .n = 6, .want = "\\n\n\\n\n"[0..6] },
        .{ .args = &.{"x"}, .n = 1, .want = "x" },
        .{ .args = &.{"x"}, .n = 2, .want = "x\n" },
        .{ .args = &.{ "1", "2", "3", "4" }, .n = 16, .want = "1 2 3 4\n1 2 3 4\n" },
        .{ .args = &.{"y"}, .n = 20000, .want = "" },
    };
    for (cases) |c| {
        const got = try firstBytes(c.args, c.n);
        defer t.allocator.free(got);
        try t.expectEqual(c.n, got.len);
        if (c.want.len > 0) try t.expectEqualStrings(c.want, got);
        // the output is the same line again and again
        try t.expect(std.mem.indexOfScalar(u8, got, '\n') != null or c.n < 3);
    }
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 2), try f.run(&run, &.{"-x"}));
    try t.expectEqual(@as(u8, 2), try f.run(&run, &.{"--help"}));
}

test "yes's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/yes.cases"), &run);
}
