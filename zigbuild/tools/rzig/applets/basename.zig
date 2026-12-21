//! basename: the last component of each path, a trailing suffix removed.
//! `basename NAME [SUFFIX]` (POSIX), `basename -a NAME...`, `-s SUFFIX
//! NAME...` (which implies -a), `-z` (a NUL ends each result, not a
//! newline); long names --multiple, --suffix, --zero. Options may follow
//! operands (GNU). A suffix equal to the whole name, or empty, is not
//! removed. On Windows `\` also separates and a drive prefix (`C:`) is
//! not part of the name.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "as:z",
        .permute = true,
        .longs = &.{
            .{ .name = "multiple", .short = 'a' },
            .{ .name = "suffix", .short = 's', .arg = true },
            .{ .name = "zero", .short = 'z' },
        },
    };
    var multiple = false;
    var zero = false;
    var suffix: []const u8 = "";
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'a' => multiple = true,
        's' => {
            multiple = true;
            suffix = o.arg.?;
        },
        'z' => zero = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    var names = operands;
    if (!multiple) {
        if (operands.len > 2) return ctx.fail("extra operand '{s}'", .{operands[2]});
        if (operands.len == 2) suffix = operands[1];
        names = operands[0..1];
    }
    const end: u8 = if (zero) 0 else '\n';
    for (names) |name| {
        try ctx.out.writeAll(baseName(name, suffix, builtin.os.tag == .windows));
        try ctx.out.writeByte(end);
    }
    return 0;
}

fn isSep(c: u8, win: bool) bool {
    return c == '/' or (win and c == '\\');
}

/// The name part of `path`: no directory, no trailing separators ("/" for
/// a path of separators only), `suffix` removed when it is a proper tail.
pub fn baseName(path: []const u8, suffix: []const u8, win: bool) []const u8 {
    var rest = path;
    if (win and rest.len >= 2 and rest[1] == ':' and std.ascii.isAlphabetic(rest[0])) rest = rest[2..];
    var end = rest.len;
    while (end > 0 and isSep(rest[end - 1], win)) end -= 1;
    if (end == 0) return if (rest.len > 0) rest[rest.len - 1 ..] else "";
    var start = end;
    while (start > 0 and !isSep(rest[start - 1], win)) start -= 1;
    const name = rest[start..end];
    if (suffix.len > 0 and suffix.len < name.len and std.mem.endsWith(u8, name, suffix)) return name[0 .. name.len - suffix.len];
    return name;
}

test "baseName: POSIX cases" {
    const t = std.testing;
    try t.expectEqualStrings("b", baseName("a/b/", "", false));
    try t.expectEqualStrings("/", baseName("///", "", false));
    try t.expectEqualStrings("", baseName("", "", false));
    try t.expectEqualStrings("x", baseName("a/x.c", ".c", false));
    try t.expectEqualStrings("x.c", baseName("x.c", "x.c", false));
}

test "baseName: Windows separators and drives" {
    const t = std.testing;
    try t.expectEqualStrings("c.txt", baseName("C:\\a\\b/c.txt", "", true));
    try t.expectEqualStrings("c", baseName("a\\c.txt\\", ".txt", true));
    try t.expectEqualStrings("\\", baseName("\\\\", "", true));
    try t.expectEqualStrings("f", baseName("C:f", "", true));
    try t.expectEqualStrings("a\\b", baseName("a\\b", "", false));
}

test "basename's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/basename.cases"), &run);
}
