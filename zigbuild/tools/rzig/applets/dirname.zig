//! dirname: each path without its last component, as POSIX describes:
//! trailing separators ignored, "." when there is no directory part, "/"
//! for the root. Several operands are allowed; `-z` ends each result with
//! NUL instead of a newline (long name --zero). Options may follow
//! operands (GNU). A leading `//` followed by a name is kept as it is
//! (`//a//b` gives `//a`). On Windows `\` also separates and a drive
//! prefix stays (`C:\x\y` gives `C:\x`, `C:y` gives `C:.`).
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "z",
        .permute = true,
        .longs = &.{.{ .name = "zero", .short = 'z' }},
    };
    var zero = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| zero = true;
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    const end: u8 = if (zero) 0 else '\n';
    for (operands) |name| {
        try ctx.out.writeAll(try dirName(ctx.arena, name, builtin.os.tag == .windows));
        try ctx.out.writeByte(end);
    }
    return 0;
}

fn isSep(c: u8, win: bool) bool {
    return c == '/' or (win and c == '\\');
}

/// The directory part of `path`.
pub fn dirName(arena: std.mem.Allocator, path: []const u8, win: bool) ![]const u8 {
    var drive: []const u8 = "";
    var rest = path;
    if (win and rest.len >= 2 and rest[1] == ':' and std.ascii.isAlphabetic(rest[0])) {
        drive = rest[0..2];
        rest = rest[2..];
    }
    const dir = dirOf(rest, win);
    if (drive.len == 0) return dir;
    return std.mem.concat(arena, u8, &.{ drive, dir });
}

fn dirOf(path: []const u8, win: bool) []const u8 {
    var end = path.len;
    while (end > 0 and isSep(path[end - 1], win)) end -= 1;
    if (end == 0) return if (path.len > 0) path[0..1] else ".";
    // drop the last component, then the separators before it
    while (end > 0 and !isSep(path[end - 1], win)) end -= 1;
    if (end == 0) return ".";
    while (end > 0 and isSep(path[end - 1], win)) end -= 1;
    if (end == 0) return path[0..1];
    return path[0..end];
}

test "dirName: POSIX cases" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const t = std.testing;
    try t.expectEqualStrings("a", try dirName(a, "a/b/", false));
    try t.expectEqualStrings(".", try dirName(a, "a", false));
    try t.expectEqualStrings("/", try dirName(a, "//", false));
    try t.expectEqualStrings("//a", try dirName(a, "//a//b", false));
    try t.expectEqualStrings(".", try dirName(a, "", false));
    try t.expectEqualStrings("a\\b", try dirName(a, "a\\b/c", false));
}

test "dirName: Windows separators and drives" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const t = std.testing;
    try t.expectEqualStrings("C:\\x", try dirName(a, "C:\\x\\y", true));
    try t.expectEqualStrings("C:.", try dirName(a, "C:y", true));
    try t.expectEqualStrings("C:\\", try dirName(a, "C:\\y", true));
    try t.expectEqualStrings("a\\b", try dirName(a, "a\\b\\c\\", true));
    try t.expectEqualStrings("a\\b", try dirName(a, "a\\b/c", true));
}

test "dirname's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/dirname.cases"), &run);
}
