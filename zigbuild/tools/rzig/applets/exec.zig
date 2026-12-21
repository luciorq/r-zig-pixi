//! Running a command from an applet (env, timeout, xargs, find -exec, the
//! shell): an applet of the table runs inside this process, on the
//! context's own streams and directory; any other name is a program,
//! found on PATH, started in `ctx.cwd` and waited for. A program gets
//! this process's stdin, stdout and stderr (what `ctx.out` holds is
//! written first), so only applets can be tested on buffers.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");

/// Windows: the file that `name` names, found like which does it, so that
/// the environment the command runs in decides (std's spawn would use this
/// process's own PATH): a name with a separator is tried as it is, a bare
/// name along PATH (`;`, an empty entry or a relative one is relative to
/// ctx.cwd, `"` around an entry are dropped). A file is tried as NAME when
/// NAME ends in an extension of PATHEXT (.COM;.EXE;.BAT;.CMD when unset),
/// then with each extension appended. Null when nothing is there. An
/// environment without PATH gives `name` back (std's own lookup then).
fn resolveWindows(ctx: *applet.Ctx, name: []const u8, env: *const std.process.Environ.Map) !?[]const u8 {
    const exts = env.get("PATHEXT") orelse ".COM;.EXE;.BAT;.CMD";
    const bare = std.mem.indexOfAny(u8, name, "/\\:") == null;
    const path = env.get("PATH");
    if (bare and path == null) return name;
    var dirs = std.mem.splitScalar(u8, if (bare) path.? else "", ';');
    while (dirs.next()) |entry| {
        const dir = std.mem.trim(u8, entry, "\"");
        const base = if (!bare) name else if (dir.len == 0)
            try std.mem.concat(ctx.arena, u8, &.{ ".\\", name })
        else if (dir[dir.len - 1] == '/' or dir[dir.len - 1] == '\\')
            try std.mem.concat(ctx.arena, u8, &.{ dir, name })
        else
            try std.mem.concat(ctx.arena, u8, &.{ dir, "\\", name });
        const ext = std.fs.path.extension(name);
        var listed = false;
        var it = std.mem.tokenizeScalar(u8, exts, ';');
        while (it.next()) |e| if (ext.len > 0 and std.ascii.eqlIgnoreCase(ext, e)) {
            listed = true;
        };
        if (listed and isFile(ctx, base)) return base;
        it = std.mem.tokenizeScalar(u8, exts, ';');
        while (it.next()) |e| {
            const cand = try std.mem.concat(ctx.arena, u8, &.{ base, e });
            if (isFile(ctx, cand)) return cand;
        }
        if (!bare) break;
    }
    return null;
}

fn isFile(ctx: *applet.Ctx, path: []const u8) bool {
    const st = ctx.cwd.statFile(ctx.io, path, .{}) catch return false;
    return st.kind == .file;
}

/// The exit status of `argv` run with `env` (the context's when null):
/// 127 when there is no such applet or program, 126 when the program
/// cannot be run, 128 + the signal's number when a signal ended it.
pub fn runCommand(ctx: *applet.Ctx, argv: []const []const u8, env: ?*const std.process.Environ.Map) anyerror!u8 {
    if (argv.len == 0) return 0;
    if (ctx.find(argv[0])) |e| {
        var sub = ctx.*;
        sub.name = argv[0];
        if (env) |m| sub.env = m;
        return e.run(&sub, argv[1..]);
    }
    ctx.out.flush() catch {};
    ctx.err.flush() catch {};
    var argv_found = argv;
    if (builtin.os.tag == .windows and argv[0].len > 0) {
        if (try resolveWindows(ctx, argv[0], env orelse ctx.env)) |full| {
            const copy = try ctx.arena.dupe([]const u8, argv);
            copy[0] = full;
            argv_found = copy;
        } else if (std.mem.indexOfAny(u8, argv[0], "/\\:") == null) {
            ctx.warn("{s}: not found", .{argv[0]});
            return 127;
        }
    }
    var child = std.process.spawn(ctx.io, .{
        .argv = argv_found,
        .environ_map = env orelse ctx.env,
        .cwd = .{ .dir = ctx.cwd },
    }) catch |err| switch (err) {
        error.FileNotFound => {
            ctx.warn("{s}: not found", .{argv[0]});
            return 127;
        },
        error.AccessDenied, error.PermissionDenied, error.InvalidExe, error.IsDir, error.NotDir => {
            ctx.warn("{s}: {s}", .{ argv[0], applet.errText(err) });
            return 126;
        },
        else => |e| return e,
    };
    return switch (try child.wait(ctx.io)) {
        .exited => |code| code,
        .signal => |sig| if (builtin.os.tag == .windows) 255 else @truncate(128 + @as(u32, @intCast(@backingInt(sig)))),
        .stopped, .unknown => 255,
    };
}

test "an applet of the table runs in process, on the context's streams" {
    const Io = std.Io;
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("from stdin\n");
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    const table = [_]applet.Entry{.{ .name = "cat", .run = &@import("cat.zig").run }};
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = &env, .name = "test", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir, .table = &table };
    try std.testing.expectEqual(@as(u8, 0), try runCommand(&ctx, &.{ "cat", "-" }, null));
    try std.testing.expectEqualStrings("from stdin\n", out.written());
    try std.testing.expectEqual(@as(u8, 127), try runCommand(&ctx, &.{"no-such-program-rzig-applets"}, null));
}
