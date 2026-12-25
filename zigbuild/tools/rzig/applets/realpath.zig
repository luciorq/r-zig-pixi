//! realpath: the canonical absolute path of each operand (GNU realpath;
//! not in POSIX): symbolic links followed, `.` and `..` and repeated
//! separators gone, written one to a line. The work is pathres.zig's.
//!
//! By default every component but the last must exist. Options: -e
//! (--canonicalize-existing: all must), -m (--canonicalize-missing: none
//! need), -s (--strip, --no-symlinks: links are not followed), -L
//! (--logical: `..` is taken out before links are followed), -P
//! (--physical: the default), -q (--quiet: no messages; the status is
//! still 1), -z (--zero: end each path with NUL, not a newline),
//! --relative-to=DIR (print paths as seen from DIR), --relative-base=DIR
//! (print relative paths only for those at or below DIR, and relative to
//! DIR unless --relative-to says another; other paths stay absolute; when
//! DIR and --relative-to's directory are not both below the base, every
//! path stays absolute). A path that fails gets a message and status 1,
//! the others are still printed. No operand is exit status 2. On Windows
//! results are written with `/` and start with the drive (`C:/dir`).
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const pathres = @import("pathres.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "emsLPqz",
        .longs = &.{
            .{ .name = "canonicalize-existing", .short = 'e' },
            .{ .name = "canonicalize-missing", .short = 'm' },
            .{ .name = "no-symlinks", .short = 's' },
            .{ .name = "strip", .short = 's' },
            .{ .name = "logical", .short = 'L' },
            .{ .name = "physical", .short = 'P' },
            .{ .name = "quiet", .short = 'q' },
            .{ .name = "zero", .short = 'z' },
            .{ .name = "relative-to", .arg = true },
            .{ .name = "relative-base", .arg = true },
        },
        .permute = true,
    };
    var o: pathres.Options = .{};
    var quiet = false;
    var zero = false;
    var rel_to: ?[]const u8 = null;
    var rel_base: ?[]const u8 = null;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |opt| {
        switch (opt.short) {
            'e' => o.mode = .existing,
            'm' => o.mode = .missing,
            's' => o.symlinks = false,
            'L' => o.logical = true,
            'P' => o.logical = false,
            'q' => quiet = true,
            'z' => zero = true,
            0 => {
                if (std.mem.eql(u8, opt.long, "relative-to")) rel_to = opt.arg.? else rel_base = opt.arg.?;
            },
            else => unreachable,
        }
    }
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});

    var status: u8 = 0;
    var to_dir: ?[]const u8 = null;
    var base_dir: ?[]const u8 = null;
    if (rel_to) |d| to_dir = pathres.canonicalize(ctx, d, o) catch |err| return fail(ctx, quiet, d, err);
    if (rel_base) |d| base_dir = pathres.canonicalize(ctx, d, o) catch |err| return fail(ctx, quiet, d, err);
    // the directory paths are seen from, and the one they must be below to be shown relative
    var from: ?[]const u8 = to_dir orelse base_dir;
    var limit: ?[]const u8 = base_dir;
    if (to_dir != null and base_dir != null and !pathres.isWithin(to_dir.?, base_dir.?)) {
        from = null;
        limit = null;
    }
    for (operands) |name| {
        const abs = pathres.canonicalize(ctx, name, o) catch |err| {
            _ = fail(ctx, quiet, name, err);
            status = 1;
            continue;
        };
        var shown = abs;
        if (from) |f| {
            if (limit == null or pathres.isWithin(abs, limit.?)) shown = try pathres.relative(ctx.arena, abs, f);
        }
        try ctx.out.writeAll(shown);
        try ctx.out.writeByte(if (zero) 0 else '\n');
    }
    return status;
}

fn fail(ctx: *applet.Ctx, quiet: bool, name: []const u8, err: anyerror) u8 {
    if (quiet) return 1;
    return ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
}

test "realpath on a real tree" {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "d/sub");
    try tmp.dir.createDirPath(io, "e");
    try tmp.dir.writeFile(io, .{ .sub_path = "d/file", .data = "" });
    try tmp.dir.symLink(io, "d", "lnk", .{});
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const base = try arena.dupe(u8, buf[0..try tmp.dir.realPath(io, &buf)]);
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = &env, .name = "realpath", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    const T = struct {
        fn go(c: *applet.Ctx, o: *std.Io.Writer.Allocating, e: *std.Io.Writer.Allocating, a: []const u8, args: []const []const u8, want_status: u8, want: []const u8) !void {
            o.writer.end = 0;
            e.writer.end = 0;
            const st = try run(c, args);
            try std.testing.expectEqual(want_status, st);
            const text = try std.mem.replaceOwned(u8, c.arena, o.written(), a, "@");
            try std.testing.expectEqualStrings(want, text);
        }
    };
    try T.go(&ctx, &out, &err, base, &.{ "lnk/sub", "d/file", "e/../d" }, 0, "@/d/sub\n@/d/file\n@/d\n");
    try T.go(&ctx, &out, &err, base, &.{ "-s", "lnk/sub" }, 0, "@/lnk/sub\n");
    try T.go(&ctx, &out, &err, base, &.{ "-m", "nodir/x", "lnk" }, 0, "@/nodir/x\n@/d\n");
    try T.go(&ctx, &out, &err, base, &.{ "-e", "nodir", "lnk" }, 1, "@/d\n");
    try std.testing.expect(err.written().len != 0);
    try T.go(&ctx, &out, &err, base, &.{ "-q", "-e", "nodir", "lnk" }, 1, "@/d\n");
    try std.testing.expectEqual(@as(usize, 0), err.written().len);
    try T.go(&ctx, &out, &err, base, &.{ "--relative-to=d", "d/sub", "e", "d" }, 0, "sub\n../e\n.\n");
    try T.go(&ctx, &out, &err, base, &.{ "--relative-base=d", "d/sub", "e", "lnk" }, 0, "sub\n@/e\n.\n");
    try T.go(&ctx, &out, &err, base, &.{ "--relative-base=d", "--relative-to=e", "d/sub" }, 0, "@/d/sub\n");
    try T.go(&ctx, &out, &err, base, &.{ "--relative-base=d", "--relative-to=d/sub", "d/file", "d" }, 0, "../file\n..\n");
    try T.go(&ctx, &out, &err, base, &.{ "-z", "d" }, 0, "@/d\x00");
    try T.go(&ctx, &out, &err, base, &.{ "-L", "lnk/../e" }, 0, "@/e\n");
}

test "Windows: realpath prints C:/dir/file with / whatever separators it was given" {
    if (@import("builtin").os.tag != .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "d/sub");
    try tmp.dir.writeFile(io, .{ .sub_path = "d/file", .data = "" });
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const real = buf[0..try tmp.dir.realPath(io, &buf)];
    const base = try std.mem.replaceOwned(u8, arena, real, "\\", "/");
    try std.testing.expect(base.len > 3 and base[1] == ':' and base[2] == '/');
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = &env, .name = "realpath", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "d\\sub\\..\\file", "./d/sub/", ".\\d" }));
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{0s}/d/file\n{0s}/d/sub\n{0s}/d\n", .{base}), out.written());
    out.writer.end = 0;
    // relative to a directory named with a backslash; the result is written with /
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "--relative-to=d\\sub", "d\\file", "d" }));
    try std.testing.expectEqualStrings("../file\n..\n", out.written());
    out.writer.end = 0;
    // the drive's own root, and a name that is not there with -m
    try std.testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-m", "\\no\\such" }));
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}no/such\n", .{base[0..3]}), out.written());
}

test "realpath's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/realpath.cases"), &run);
}
