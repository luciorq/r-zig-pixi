//! pwd: the working directory, `ctx.cwd`, as a path. Options: -L (the
//! default, as POSIX: the logical path) and -P (the physical one, no
//! symbolic link in it), the last of them winning; long names --logical
//! and --physical. -L prints the environment's PWD when it is an absolute
//! path with no `.` or `..` component that names the same directory as
//! `ctx.cwd`; otherwise the physical path, as POSIX says. Operands are
//! ignored with a warning, as GNU does. On Windows the path is printed
//! with `/` (`C:/Users/x`: std's real path of the directory, or PWD, with
//! each `\` as `/`), as the shell's own PWD and as busybox for Windows.
//! -W is accepted there (MSYS2's pwd: "the Windows form", which is this one).
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        // Windows: -W is MSYS2's "the Windows form": what is printed there anyway
        .shorts = if (builtin.os.tag == .windows) "LPW" else "LP",
        .longs = &.{
            .{ .name = "logical", .short = 'L' },
            .{ .name = "physical", .short = 'P' },
        },
    };
    var physical = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        if (o.short != 'W') physical = o.short == 'P';
    }
    if (p.rest().len > 0) ctx.warn("ignoring non-option arguments", .{});
    const real = try ctx.arena.alloc(u8, std.Io.Dir.max_path_bytes);
    const n = ctx.cwd.realPath(ctx.io, real) catch |err| return ctx.fail("{s}", .{applet.errText(err)});
    const phys = real[0..n];
    var out: []const u8 = phys;
    if (!physical) {
        if (ctx.env.get("PWD")) |logical| {
            if (isLogicalPath(ctx, logical, phys)) out = logical;
        }
    }
    // Windows: with `/`, as the shell's own PWD and as busybox for Windows print it
    // (`-I$(shell pwd)` in a Makevars reaches a shell again, where `\` would quote)
    if (builtin.os.tag == .windows) {
        const text = try ctx.arena.dupe(u8, out);
        std.mem.replaceScalar(u8, text, '\\', '/');
        out = text;
    }
    try ctx.out.writeAll(out);
    try ctx.out.writeByte('\n');
    return 0;
}

/// Whether `path` is an absolute path without `.` or `..` components that
/// is the same directory as `phys` (the cwd's real path).
fn isLogicalPath(ctx: *applet.Ctx, path: []const u8, phys: []const u8) bool {
    if (!std.fs.path.isAbsolute(path)) return false;
    var it = std.mem.tokenizeAny(u8, path, if (builtin.os.tag == .windows) "/\\" else "/");
    while (it.next()) |c| if (std.mem.eql(u8, c, ".") or std.mem.eql(u8, c, "..")) return false;
    const buf = ctx.arena.alloc(u8, std.Io.Dir.max_path_bytes) catch return false;
    const n = std.Io.Dir.realPathFileAbsolute(ctx.io, path, buf) catch return false;
    return std.mem.eql(u8, buf[0..n], phys);
}

const misctest = @import("misctest.zig");

test "pwd prints the real path, and PWD when it names the directory" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const n = try f.tmp.dir.realPath(io, &buf);
    const real = buf[0..n];
    if (builtin.os.tag == .windows) std.mem.replaceScalar(u8, real, '\\', '/'); // printed with `/` there

    // physical
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    const want = try std.fmt.allocPrint(f.ctx.arena, "{s}\n", .{real});
    try t.expectEqualStrings(want, f.stdout());

    if (builtin.os.tag == .windows) return;
    // a link to the directory, named by PWD
    var other = std.testing.tmpDir(.{});
    defer other.cleanup();
    try other.dir.symLink(io, real, "ln", .{});
    var obuf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const on = try other.dir.realPath(io, &obuf);
    const link = try std.fmt.allocPrint(f.ctx.arena, "{s}/ln", .{obuf[0..on]});
    try f.env.put("PWD", link);

    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    try t.expectEqualStrings(try std.fmt.allocPrint(f.ctx.arena, "{s}\n", .{link}), f.stdout());

    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-L"}));
    try t.expectEqualStrings(try std.fmt.allocPrint(f.ctx.arena, "{s}\n", .{link}), f.stdout());

    // -P wins when last, -L when last
    f.out.clearRetainingCapacity();
    _ = try f.run(&run, &.{ "-L", "-P" });
    try t.expectEqualStrings(want, f.stdout());
    f.out.clearRetainingCapacity();
    _ = try f.run(&run, &.{ "-P", "--logical" });
    try t.expectEqualStrings(try std.fmt.allocPrint(f.ctx.arena, "{s}\n", .{link}), f.stdout());

    // a PWD that is not this directory, has dots, or is relative is not used
    for ([_][]const u8{ "/", "/nonexistent-rzig", ".", "ln" }) |bad| {
        try f.env.put("PWD", bad);
        f.out.clearRetainingCapacity();
        try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
        try t.expectEqualStrings(want, f.stdout());
    }
    const dotted = try std.fmt.allocPrint(f.ctx.arena, "{s}/ln/.", .{obuf[0..on]});
    try f.env.put("PWD", dotted);
    f.out.clearRetainingCapacity();
    _ = try f.run(&run, &.{});
    try t.expectEqualStrings(want, f.stdout());
}

test "pwd with an operand warns and still prints" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"x"}));
    try t.expect(f.stdout().len > 1);
    try t.expect(f.stderr().len > 0);
}

test "pwd: options, in all their spellings" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const n = try f.tmp.dir.realPath(f.ctx.io, &buf);
    if (builtin.os.tag == .windows) std.mem.replaceScalar(u8, buf[0..n], '\\', '/'); // printed with `/` there
    const want = try std.fmt.allocPrint(f.ctx.arena, "{s}\n", .{buf[0..n]});
    // no PWD: every spelling gives the real path
    for ([_][]const []const u8{
        &.{},            &.{"-L"},         &.{"-P"},    &.{ "-L", "-P" }, &.{ "-P", "-L" }, &.{"-LP"}, &.{"-PL"}, &.{"-LL"},        &.{"-PP"},
        &.{"--logical"}, &.{"--physical"}, &.{"--log"}, &.{"--phys"},     &.{"--l"},        &.{"--p"}, &.{"--"},  &.{ "-P", "--" }, &.{ "--logical", "--physical" },
    }) |args| {
        f.out.clearRetainingCapacity();
        f.err.clearRetainingCapacity();
        try t.expectEqual(@as(u8, 0), try f.run(&run, args));
        try t.expectEqualStrings(want, f.stdout());
        try t.expectEqual(@as(usize, 0), f.stderr().len);
    }
    // errors: status 2 and nothing on stdout
    for ([_][]const []const u8{ &.{"-x"}, &.{"-Lx"}, &.{"--nope"}, &.{"--logical=1"}, &.{"--physical=x"}, &.{"-1"}, &.{ "-P", "-q" } }) |args| {
        f.out.clearRetainingCapacity();
        try t.expectEqual(@as(u8, 2), try f.run(&run, args));
        try t.expectEqual(@as(usize, 0), f.stdout().len);
    }
    // an operand warns, an option after it is an operand too
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "x", "-P" }));
    try t.expectEqualStrings(want, f.stdout());
}

test "pwd's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/pwd.cases"), &run);
}
