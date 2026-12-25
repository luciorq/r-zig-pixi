//! env: run a command in a changed environment, or print the environment.
//! `env [-i] [-u NAME]... [-0] [-C DIR] [NAME=VALUE]... [COMMAND [ARG]...]`
//!
//!   -i, --ignore-environment, a lone `-`   start from an empty environment
//!   -u NAME, --unset NAME                  remove NAME (an error when NAME is
//!                                          empty or has an `=`)
//!   -0, --null                             NUL ends each printed entry; with a
//!                                          command that is an error (125)
//!   -C DIR, --chdir DIR                    run the command in DIR (an error
//!                                          without a command)
//!
//! The operands up to the first one without an `=` are assignments (one
//! with an empty name is ignored with a warning); the rest is the command,
//! run by exec.runCommand: an applet in process or a program from PATH.
//! Without a command the resulting environment is printed, one NAME=VALUE
//! line each, in order (an assignment to a name that is there keeps its
//! place). A program is looked for along the new environment's PATH ("/bin:/usr/bin"
//! when it has none; on Windows as which does it, in exec.runCommand: PATH split at
//! ';', the PATHEXT extensions, and not found when there is no PATH). Status: the command's; 125 for env's own failures (as GNU env);
//! 127 and 126 as runCommand says; 2 for an unknown option. The GNU
//! options -S (split string), -v (debug), -a (argv0) and the signal ones
//! are not implemented and exit 2.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const exec = @import("exec.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "iu:0C:",
        .longs = &.{
            .{ .name = "ignore-environment", .short = 'i' },
            .{ .name = "unset", .short = 'u', .arg = true },
            .{ .name = "null", .short = '0' },
            .{ .name = "chdir", .short = 'C', .arg = true },
        },
    };
    var ignore = false;
    var nul = false;
    var chdir: ?[]const u8 = null;
    var unset: std.ArrayList([]const u8) = .empty;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'i' => ignore = true,
        '0' => nul = true,
        'C' => chdir = o.arg.?,
        'u' => try unset.append(ctx.arena, o.arg.?),
        else => unreachable,
    };
    var operands = p.rest();
    if (operands.len > 0 and std.mem.eql(u8, operands[0], "-")) {
        ignore = true;
        operands = operands[1..];
    }
    var env: std.process.Environ.Map = if (ignore) .init(ctx.arena) else try ctx.env.clone(ctx.arena);
    for (unset.items) |name| {
        if (!std.process.Environ.Map.validateKeyForPut(name)) return fail125(ctx, "cannot unset '{s}': Invalid argument", .{name});
        _ = env.orderedRemove(name);
    }
    var i: usize = 0;
    while (i < operands.len) : (i += 1) {
        const a = operands[i];
        const eq = std.mem.indexOfScalar(u8, a, '=') orelse break;
        if (eq == 0 or !std.process.Environ.Map.validateKeyForPut(a[0..eq])) {
            ctx.warn("warning: no name specified for value '{s}'", .{a[eq + 1 ..]});
            continue;
        }
        try env.put(a[0..eq], a[eq + 1 ..]);
    }
    const command = operands[i..];
    if (command.len == 0) {
        if (chdir != null) return fail125(ctx, "must specify command with --chdir (-C)", .{});
        const end: u8 = if (nul) 0 else '\n';
        var it = env.iterator();
        while (it.next()) |kv| {
            try ctx.out.writeAll(kv.key_ptr.*);
            try ctx.out.writeByte('=');
            try ctx.out.writeAll(kv.value_ptr.*);
            try ctx.out.writeByte(end);
        }
        return 0;
    }
    if (nul) return fail125(ctx, "cannot specify --null (-0) with command", .{});
    if (command[0].len == 0) {
        ctx.warn("'': No such file or directory", .{});
        return 127;
    }
    var sub = ctx.*;
    if (chdir) |dir| {
        sub.cwd = ctx.cwd.openDir(ctx.io, dir, .{}) catch |err|
            return fail125(ctx, "cannot change directory to '{s}': {s}", .{ dir, applet.errText(err) });
    }
    defer if (chdir != null) sub.cwd.close(ctx.io);
    // A program is searched for along the new environment's PATH (the
    // process's own PATH is what std's spawn would use); unix only, on Windows
    // runCommand does the lookup.
    var argv = command;
    if (builtin.os.tag != .windows and ctx.find(command[0]) == null and std.mem.indexOfScalar(u8, command[0], '/') == null) {
        const found = try searchPath(&sub, env.get("PATH") orelse "/bin:/usr/bin", command[0]) orelse {
            ctx.warn("'{s}': No such file or directory", .{command[0]});
            return 127;
        };
        const full = try ctx.arena.dupe([]const u8, command);
        full[0] = found;
        argv = full;
    }
    return exec.runCommand(&sub, argv, &env);
}

/// The first executable regular file `name` along `path` (an empty entry is
/// the working directory), or null.
fn searchPath(ctx: *applet.Ctx, path: []const u8, name: []const u8) !?[]const u8 {
    var it = std.mem.splitScalar(u8, path, ':');
    while (it.next()) |dir| {
        const cand = try std.mem.concat(ctx.arena, u8, &.{ if (dir.len == 0) "." else dir, "/", name });
        const st = ctx.cwd.statFile(ctx.io, cand, .{}) catch continue;
        if (st.kind != .file) continue;
        @import("fsmode.zig").access(ctx.io, ctx.cwd, cand, .{ .execute = true }) catch continue;
        return cand;
    }
    return null;
}

const misctest = @import("misctest.zig");

test "a program is searched for along the new environment's PATH" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    try f.tmp.dir.createDirPath(io, "bin");
    try f.write("bin/prog", "#!/bin/sh\nexit 7\n");
    {
        const fh = try f.tmp.dir.openFile(io, "bin/prog", .{});
        defer fh.close(io);
        try fh.setPermissions(io, @import("fsmode.zig").perms(0o755));
    }
    try f.env.put("PATH", "/nonexistent-rzig");
    // the environment env builds has the directory: found, and its status is the program's
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=bin", "prog" }));
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=nope:bin", "prog" }));
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=:bin:", "bin/prog" }));
    // the old PATH is not the one used, and a missing PATH is /bin:/usr/bin
    try f.env.put("PATH", "bin");
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "PATH=nope", "prog" }));
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "-u", "PATH", "prog" }));
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "-i", "prog" }));
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-i", "/bin/sh", "-c", "exit 0" }));
    try t.expectEqual(@as(u8, 3), try f.run(&run, &.{ "-u", "PATH", "sh", "-c", "exit 3" }));
}

test "Windows: a program is searched for along the new environment's PATH, with PATHEXT" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.tmp.dir.createDirPath(f.ctx.io, "bin");
    try f.write("bin\\prog.cmd", "@exit /b 7\r\n");
    // a batch file needs the command interpreter, which needs the system's variables
    var real = try std.testing.environ.createMap(f.arena_state.allocator());
    for ([_][]const u8{ "SystemRoot", "ComSpec" }) |k| if (real.get(k)) |v| try f.env.put(k, v);
    try f.env.put("PATH", "nowhere-rzig");
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=bin", "prog" }));
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=nope;bin", "prog.cmd" }));
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=;bin", "bin\\prog" }));
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "PATH=nope", "bin/prog" }));
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "PATH=nope", "prog" }));
    try f.env.put("PATH", "bin");
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "PATH=nope", "prog" }));
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "-u", "PATH", "prog" }));
}

test "env's cases" {
    const table = [_]applet.Entry{
        .{ .name = "env", .run = &run },
        .{ .name = "printenv", .run = &@import("printenv.zig").run },
        .{ .name = "echo", .run = &@import("echo.zig").run },
        .{ .name = "true", .run = &@import("true.zig").run },
        .{ .name = "false", .run = &@import("true.zig").runFalse },
        .{ .name = "test", .run = &@import("test.zig").run },
    };
    try @import("casetest.zig").runTable(@embedFile("testdata/env.cases"), &run, &table);
}

/// env's own failure: a message and status 125, as GNU env.
fn fail125(ctx: *applet.Ctx, comptime fmt: []const u8, args: anytype) u8 {
    ctx.warn(fmt, args);
    return 125;
}
