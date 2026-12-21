//! readlink: the target of a symbolic link, or with -f, -e, -m the
//! canonical path of a file (GNU readlink; not in POSIX, which has
//! readlink(2) only). Output is the text and a newline.
//!
//! Options: -f (--canonicalize: every component but the last must
//! exist), -e (--canonicalize-existing: all must), -m
//! (--canonicalize-missing: none need), the last of the three given wins;
//! -n (--no-newline: nothing after the text, not even -z's NUL; ignored,
//! with a message, for several operands), -z (--zero: end with NUL), -q (--quiet), -s
//! (--silent) and -v (--verbose): without -v the tool says nothing of
//! files it fails on (the status is 1 all the same), with -v it does.
//! Without -f, -e, -m an operand that is not a symbolic link, or does not
//! exist, fails. No operand is exit status 2. The canonical paths are
//! those of realpath (pathres.zig). Status 1 when any operand failed;
//! the others are still printed.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): (see pathres.zig)
//!   `readlink -e prog` and `realpath -e prog` find `prog.exe` and say `prog`. Linux and macOS: `prog` is
//!   never `prog.exe`.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const pathres = @import("pathres.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "femnzqsv",
        .longs = &.{
            .{ .name = "canonicalize", .short = 'f' },
            .{ .name = "canonicalize-existing", .short = 'e' },
            .{ .name = "canonicalize-missing", .short = 'm' },
            .{ .name = "no-newline", .short = 'n' },
            .{ .name = "zero", .short = 'z' },
            .{ .name = "quiet", .short = 'q' },
            .{ .name = "silent", .short = 's' },
            .{ .name = "verbose", .short = 'v' },
        },
        .permute = true,
    };
    var mode: ?pathres.Mode = null;
    var no_newline = false;
    var zero = false;
    var verbose = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'f' => mode = .all_but_last,
        'e' => mode = .existing,
        'm' => mode = .missing,
        'n' => no_newline = true,
        'z' => zero = true,
        'q', 's' => verbose = false,
        'v' => verbose = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    if (no_newline and operands.len > 1) {
        ctx.warn("ignoring --no-newline with multiple arguments", .{});
        no_newline = false;
    }
    var status: u8 = 0;
    for (operands) |name| {
        const text: []const u8 = if (mode) |m|
            pathres.canonicalize(ctx, name, .{ .mode = m }) catch |err| {
                if (verbose) ctx.warn("{s}: {s}", .{ name, applet.errText(err) });
                status = 1;
                continue;
            }
        else blk: {
            var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
            const n = ctx.cwd.readLink(ctx.io, name, &buf) catch |err| {
                if (verbose) ctx.warn("{s}: {s}", .{ name, if (err == error.NotLink) "Invalid argument" else applet.errText(err) });
                status = 1;
                continue;
            };
            break :blk try ctx.arena.dupe(u8, buf[0..n]);
        };
        try ctx.out.writeAll(text);
        if (!no_newline) try ctx.out.writeByte(if (zero) 0 else '\n');
    }
    return status;
}

test "readlink on a real tree" {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "d");
    try tmp.dir.writeFile(io, .{ .sub_path = "d/file", .data = "" });
    try tmp.dir.symLink(io, "d/file", "lf", .{});
    try tmp.dir.symLink(io, "lf", "ll", .{});
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const base = try arena.dupe(u8, buf[0..try tmp.dir.realPath(io, &buf)]);
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = &env, .name = "readlink", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-f", "ll", "lf", "d/../d/nofile" }));
    const want = try std.fmt.allocPrint(arena, "{s}/d/file\n{s}/d/file\n{s}/d/nofile\n", .{ base, base, base });
    try std.testing.expectEqualStrings(want, out.written());
    out.writer.end = 0;
    try std.testing.expectEqual(@as(u8, 1), try run(&ctx, &.{ "-e", "d/nofile", "ll" }));
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}/d/file\n", .{base}), out.written());
    try std.testing.expectEqual(@as(usize, 0), err.written().len);
    out.writer.end = 0;
    try std.testing.expectEqual(@as(u8, 1), try run(&ctx, &.{ "-v", "-m", "", "d" }));
    try std.testing.expect(err.written().len != 0);
}

test "readlink's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/readlink.cases"), &run);
}
