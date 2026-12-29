//! The fs1 group's applets (see g_model.zig for the pattern).
const applet = @import("applet.zig");

pub const entries = [_]applet.Entry{
    .{ .name = "cp", .run = &@import("cp.zig").run },
    .{ .name = "mv", .run = &@import("mv.zig").run },
    .{ .name = "rm", .run = &@import("rm.zig").run },
    .{ .name = "mkdir", .run = &@import("mkdir.zig").run },
    .{ .name = "rmdir", .run = &@import("rmdir.zig").run },
    .{ .name = "ln", .run = &@import("ln.zig").run },
    .{ .name = "link", .run = &@import("link.zig").run },
    .{ .name = "unlink", .run = &@import("unlink.zig").run },
    .{ .name = "touch", .run = &@import("touch.zig").run },
    .{ .name = "chmod", .run = &@import("chmod.zig").run },
    .{ .name = "install", .run = &@import("install.zig").run },
};

test {
    _ = @import("fsmode.zig");
    _ = @import("fscopy.zig");
    _ = @import("fsremove.zig");
    _ = @import("fsvec.zig");
    _ = @import("cp.zig");
    _ = @import("mv.zig");
    _ = @import("rm.zig");
    _ = @import("mkdir.zig");
    _ = @import("rmdir.zig");
    _ = @import("ln.zig");
    _ = @import("link.zig");
    _ = @import("unlink.zig");
    _ = @import("touch.zig");
    _ = @import("chmod.zig");
    _ = @import("install.zig");
    _ = @import("fswin.zig");
    _ = @import("exe_win.zig");
}

const std = @import("std");
const fstest = @import("fstest.zig");

test "no applet of the group fails on odd operands" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const odd = [_][]const []const u8{
        &.{},
        &.{""},
        &.{ "", "" },
        &.{ "", "", "" },
        &.{"."},
        &.{ ".", "." },
        &.{"-"},
        &.{"--"},
        &.{"-r"},
        &.{ "-r", "" },
        &.{ "-p", "" },
        &.{ "-t", "" },
        &.{"-t"},
        &.{ "-m", "" },
        &.{"-m"},
        &.{ "-d", "" },
        &.{ "-s", "", "" },
        &.{ "-sr", "", "" },
        &.{ "644", "" },
        &.{ "644", "", "" },
        &.{ "u+x", "." },
        &.{ "-R", "u+x", "." },
        &.{ "x/", "y/" },
        &.{ "x//", "y//", "z//" },
        &.{ "-p", "x/y/" },
        &.{ "-pv", "x/y/z" },
        &.{ "-d", "@0", "x" },
        &.{ "-t", "202401010000", "x" },
        &.{ "-t", "1", "x" },
        &.{ "-d", "", "x" },
        &.{ "-d", "@", "x" },
        &.{ "-d", "2024-", "x" },
        &.{ "-d", "2024-01-", "x" },
        &.{ "-d", "2024-01-01T", "x" },
        &.{ "-d", "+", "x" },
        &.{ "-d", "99999999999999999999999", "x" },
        &.{ "-d", "@99999999999999999999999", "x" },
        &.{ "-d", "99999999", "x" },
        &.{ "a", "a" },
        &.{ "a", "." },
        &.{ ".", "a" },
        &.{"d/."},
        &.{ "-r", "d/." },
        &.{ "d/.", "b" },
        &.{ "b", "d/." },
        &.{ "-r", "d/.", "b" },
        &.{ "-r", "d/..", "b" },
        &.{ "d/..", "b" },
        &.{ "b", "d/.." },
        &.{ "-p", "d/." },
        &.{ "-p", "d/.." },
        &.{ "-rf", "d/.." },
        &.{ "-s", "d/..", "b" },
        &.{ "-sr", "d/..", "b" },
        &.{ "-sr", "a", "d/." },
        &.{ "644", "d/.." },
        &.{ "-R", "644", "d/." },
        &.{ "-d", "@0", "d/." },
        &.{ "-d", "d/." },
        &.{ "-D", "a", "d/." },
        &.{ "-D", "a", "d/../zz" },
        &.{ "-t", "d/.", "a" },
        &.{ "-T", "a", "d/." },
        &.{ "./a", "./a" },
        &.{ "-r", "./d", "./d/." },
    };
    for (entries) |e| {
        for (odd) |args| {
            var tmp = std.testing.tmpDir(.{ .iterate = true });
            defer tmp.cleanup();
            try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "a", .data = "A" });
            try tmp.dir.createDirPath(std.testing.io, "d");
            // a chmod of `.` or `d/..` must not leave a directory that cannot be
            // cleaned up: the directory itself first (these run in reverse order)
            defer for ([_][]const u8{ "d", "a", "b" }) |p| {
                @import("fsmode.zig").setPermsAt(std.testing.io, tmp.dir, p, 0o755) catch {};
            };
            defer if (@import("builtin").os.tag != .windows) tmp.dir.setPermissions(std.testing.io, @import("fsmode.zig").perms(0o755)) catch {}; // (std's Windows version panics)
            const r = try fstest.run(arena, tmp.dir, e.run, e.name, args, "");
            std.testing.expect(r.status != 125) catch |err| {
                std.debug.print("{s}", .{e.name});
                for (args) |a| std.debug.print(" '{s}'", .{a});
                std.debug.print(": {s}\n", .{r.err});
                return err;
            };
        }
    }
}
