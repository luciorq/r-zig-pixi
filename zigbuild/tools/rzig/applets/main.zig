//! The applets as one program of their own, for their tests against the
//! reference tools and for trying one by hand: `applets <name> [arg]...`,
//! or the program under an applet's name (a copy or a link). rzig runs the
//! same table by `runNamed`, from its own dispatch (rzig's main.zig): this
//! file's `main` is not part of rzig.
//!
//!     applets --list      the names, one a line
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const table = @import("table.zig");

/// `PROGRAM --rzig-applet NAME [ARG]...`: the applet NAME whatever the
/// program is called. The shell starts itself again this way for a script
/// that is a command (`Ctx.self`): a copy of the program called `sh.exe`
/// would read `sh.exe sh SCRIPT` as the script `sh` (found in the Windows
/// acceptance run's preparation, 2026-12-20).
pub const flag = "--rzig-applet";

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args: []const []const u8 = try init.minimal.args.toSlice(arena);
    if (args.len == 0) return 2;
    if (try runNamed(init, args)) |status| return status;
    const rest = args[1..];
    if (rest.len == 1 and std.mem.eql(u8, rest[0], "--list")) {
        var buf: [4096]u8 = undefined;
        var w = applet.stdStream(.stdout()).writerStreaming(init.io, &buf);
        for (table.entries) |e| try w.interface.print("{s}\n", .{e.name});
        try w.interface.flush();
        return 0;
    }
    if (rest.len == 0) {
        std.debug.print("usage: applets <name> [arg]... | applets --list\n", .{});
        return 2;
    }
    const entry = table.find(rest[0]) orelse {
        std.debug.print("applets: {s}: no such applet\n", .{rest[0]});
        return 127;
    };
    return run(init, entry, rest[1..]);
}

/// The applet the program's command line names, run, and its exit status;
/// null when the line names none. `args` is the whole line, argv[0] first.
/// The applet is `flag`'s NAME (`PROGRAM --rzig-applet NAME [ARG]...`; a
/// NAME that is no applet is 127 after a message), else the name the
/// program was called by (applet.nameFor): on Windows without case and
/// `.exe`, and an 8.3 short name (`SHA512~1.EXE`, how R starts a tool) is
/// the program's own long file name (applet.longModuleName).
pub fn runNamed(init: std.process.Init, args: []const []const u8) !?u8 {
    if (args.len == 0) return null;
    if (args.len >= 2 and std.mem.eql(u8, args[1], flag)) {
        if (args.len < 3) {
            std.debug.print("{s}: {s} needs an applet's name\n", .{ applet.toolName(args[0]), flag });
            return 2;
        }
        const entry = table.find(args[2]) orelse {
            std.debug.print("{s}: {s}: no such applet\n", .{ applet.toolName(args[0]), args[2] });
            return 127;
        };
        return try run(init, entry, args[3..]);
    }
    const arena = init.arena.allocator();
    const windows = builtin.os.tag == .windows;
    const long = if (windows and std.mem.indexOfScalar(u8, args[0], '~') != null) applet.longModuleName(init.io, arena) else null;
    const entry = table.find(try applet.nameFor(arena, args[0], windows, long)) orelse return null;
    return try run(init, entry, args[1..]);
}

/// One applet on the process's streams and directory: its context
/// (applet.Ctx; `self` is this program and `flag`), on Windows a drive
/// path for a file tool started by its own name (winpath.appletArgs), and
/// the status rules: a reader that went away is 141 and quiet, any other
/// error `name: text` and 1.
fn run(init: std.process.Init, entry: applet.Entry, args: []const []const u8) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    var in_buf: [65536]u8 = undefined;
    var out_buf: [65536]u8 = undefined;
    var err_buf: [1024]u8 = undefined;
    // Windows: an asynchronous handle (an MSYS2 pipe) read and written as
    // one (applet.stdStream)
    var in = applet.stdStream(.stdin()).readerStreaming(io, &in_buf);
    var out = applet.stdStream(.stdout()).writerStreaming(io, &out_buf);
    var err = applet.stdStream(.stderr()).writerStreaming(io, &err_buf);
    const self_exe: ?[]const u8 = std.process.executablePathAlloc(io, arena) catch null;
    var ctx: applet.Ctx = .{
        .io = io,
        .arena = arena,
        .env = init.environ_map,
        .name = entry.name,
        .in = &in.interface,
        .out = &out.interface,
        .err = &err.interface,
        .cwd = Io.Dir.cwd(),
        .table = &table.entries,
        .self = if (self_exe) |p| try arena.dupe([]const u8, &.{ p, flag }) else null,
    };
    // Windows: a file tool started by its own name (make runs `cp /c/a b` without a
    // shell) reads a drive path as MSYS2's own tools do, as when the shell starts it
    const rest = if (builtin.os.tag == .windows) try @import("winpath.zig").appletArgs(arena, entry.name, args) else args;
    const status: u8 = entry.run(&ctx, rest) catch |e| switch (e) {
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
