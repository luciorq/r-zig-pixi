//! The applets as one program of their own, for their tests against the
//! reference tools and for trying one by hand: `applets <name> [arg]...`,
//! or the program under an applet's name (a copy or a link). rzig runs the
//! same table by its own dispatch; this file is not part of rzig.
//!
//!     applets --list      the names, one a line
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const table = @import("table.zig");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    var args: []const []const u8 = try init.minimal.args.toSlice(arena);
    if (args.len == 0) return 2;
    // `PROGRAM --rzig-applet NAME [ARG]...`: the applet NAME whatever this program is
    // called. The shell starts itself again this way for a script that is a command
    // (`Ctx.self`): a copy of the program called `sh.exe` would read `sh.exe sh SCRIPT`
    // as the script `sh` (found in the Windows acceptance run's preparation, 2026-12-20).
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--rzig-applet")) args = args[2..];
    // the name the program was called by: on Windows without case, and a short name
    // (`SHA512~1.EXE`, how R starts a tool) is the program's own long name
    const self_name = try applet.nameFor(arena, args[0], builtin.os.tag == .windows, if (std.mem.indexOfScalar(u8, args[0], '~') != null) applet.longModuleName(io, arena) else null);
    var entry = table.find(self_name);
    if (entry == null) {
        args = args[1..];
        if (args.len == 1 and std.mem.eql(u8, args[0], "--list")) {
            var buf: [4096]u8 = undefined;
            var w = Io.File.stdout().writerStreaming(io, &buf);
            for (table.entries) |e| try w.interface.print("{s}\n", .{e.name});
            try w.interface.flush();
            return 0;
        }
        if (args.len == 0) {
            std.debug.print("usage: applets <name> [arg]... | applets --list\n", .{});
            return 2;
        }
        entry = table.find(args[0]) orelse {
            std.debug.print("applets: {s}: no such applet\n", .{args[0]});
            return 127;
        };
    }
    var in_buf: [65536]u8 = undefined;
    var out_buf: [65536]u8 = undefined;
    var err_buf: [1024]u8 = undefined;
    var in = Io.File.stdin().readerStreaming(io, &in_buf);
    var out = Io.File.stdout().writerStreaming(io, &out_buf);
    var err = Io.File.stderr().writerStreaming(io, &err_buf);
    const self_exe: ?[]const u8 = std.process.executablePathAlloc(io, arena) catch null;
    var ctx: applet.Ctx = .{
        .io = io,
        .arena = arena,
        .env = init.environ_map,
        .name = entry.?.name,
        .in = &in.interface,
        .out = &out.interface,
        .err = &err.interface,
        .cwd = Io.Dir.cwd(),
        .table = &table.entries,
        .self = if (self_exe) |p| try arena.dupe([]const u8, &.{ p, "--rzig-applet" }) else null,
    };
    // Windows: a file tool started by its own name (make runs `cp /c/a b` without a
    // shell) reads a drive path as MSYS2's own tools do, as when the shell starts it
    const rest = if (builtin.os.tag == .windows) try @import("winpath.zig").appletArgs(arena, entry.?.name, args[1..]) else args[1..];
    const status: u8 = entry.?.run(&ctx, rest) catch |e| switch (e) {
        // the reader of our output went away: quiet, as a tool killed by SIGPIPE
        error.WriteFailed => 141,
        else => blk: {
            ctx.warn("{s}", .{applet.errText(e)});
            break :blk 1;
        },
    };
    out.interface.flush() catch {};
    err.interface.flush() catch {};
    return status;
}
