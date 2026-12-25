//! timeout: run a command, and stop it if it takes too long.
//! `timeout [OPTION] DURATION COMMAND [ARG]...`
//!
//!   -s SIGNAL, --signal=SIGNAL  the signal to send (default TERM): a name
//!                               with or without SIG, or a number; 0 sends none
//!   -k DURATION, --kill-after=DURATION  then KILL it this much later
//!   --preserve-status           exit with the command's own status
//!   -f, --foreground            signal only the command, not its group
//!   -v, --verbose               say which signal is sent
//!
//! DURATION is sleep's: a number with s, m, h or d; 0 means no limit. Status:
//! 124 when the time ran out (137 when -k had to KILL, the command's own
//! with --preserve-status), 125 for timeout's own failures (a bad DURATION
//! or SIGNAL), 126 and 127 when the command cannot be run or found, else
//! the command's status (128 + n for a signal n); 2 for an unknown option
//! or a missing operand.
//!
//! A program is started in its own process group (unless -f), and the
//! signal goes to the group, so what the command started is stopped too;
//! the check that the command is still running is not atomic with the
//! signal (a command that exits at the very moment of the timeout may
//! have its process id reused: a window of microseconds). An applet of the
//! table runs in a task of its own, and a timeout cancels the task: it stops
//! at its next Io call (sleep, reads, writes) with status 124, but one that
//! only computes cannot be stopped until it ends; the signal is not sent
//! to it, and with --preserve-status its status is 128 + the signal's number
//! (143 for TERM). Windows has no signals: a program is terminated whatever -s
//! says, with status 124 (137 for -k's second round); -s still names the
//! number that --preserve-status adds to 128 for an applet. Without concurrency in the Io (a
//! single-threaded build) the command runs without a limit.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const exec = @import("exec.zig");
const sleep_applet = @import("sleep.zig");

const win = builtin.os.tag == .windows;
/// Windows has no signals: the signal is only its number, which the status of a
/// timed-out applet under --preserve-status (128 + n) keeps as on unix.
const Sig = if (win) u8 else std.posix.SIG;
const win_signals = [_]struct { []const u8, u8 }{
    .{ "HUP", 1 },   .{ "INT", 2 },   .{ "QUIT", 3 },  .{ "KILL", 9 },  .{ "USR1", 10 },
    .{ "USR2", 12 }, .{ "ALRM", 14 }, .{ "TERM", 15 }, .{ "CONT", 18 }, .{ "STOP", 19 },
};

/// A signal named by `text`: null for none (0), else `error.Invalid`.
fn parseSignal(text: []const u8) error{Invalid}!?Sig {
    if (win) {
        // the same names and numbers are accepted; the number is all that is kept
        if (std.fmt.parseInt(u8, text, 10)) |n| {
            if (n > 64) return error.Invalid;
            return if (n == 0) null else n;
        } else |_| {}
        var name = text;
        if (name.len > 3 and std.ascii.eqlIgnoreCase(name[0..3], "SIG")) name = name[3..];
        for (win_signals) |k| if (std.ascii.eqlIgnoreCase(k[0], name)) return k[1];
        return error.Invalid;
    }
    if (std.fmt.parseInt(u8, text, 10)) |n| {
        if (n == 0) return null;
        return std.enums.fromInt(Sig, n) orelse error.Invalid;
    } else |_| {}
    var name = text;
    if (name.len > 3 and std.ascii.eqlIgnoreCase(name[0..3], "SIG")) name = name[3..];
    var buf: [16]u8 = undefined;
    if (name.len > buf.len) return error.Invalid;
    const upper = std.ascii.upperString(&buf, name);
    return std.meta.stringToEnum(Sig, upper) orelse error.Invalid;
}

fn signalName(sig: ?Sig) []const u8 {
    if (win) {
        for (win_signals) |k| if (sig != null and k[1] == sig.?) return k[0];
        return if (sig == null) "0" else "TERM";
    }
    return if (sig) |s| @tagName(s) else "0";
}

fn signalNumber(sig: ?Sig) u8 {
    if (win) return sig orelse 0;
    return if (sig) |s| @intCast(@backingInt(s)) else 0;
}

fn fail125(ctx: *applet.Ctx, comptime fmt: []const u8, args: anytype) u8 {
    ctx.warn(fmt, args);
    return 125;
}

const Settings = struct {
    limit_ns: u128,
    kill_ns: u128,
    sig: ?Sig,
    preserve: bool,
    foreground: bool,
    verbose: bool,
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "s:k:fv",
        .longs = &.{
            .{ .name = "signal", .short = 's', .arg = true },
            .{ .name = "kill-after", .short = 'k', .arg = true },
            .{ .name = "foreground", .short = 'f' },
            .{ .name = "verbose", .short = 'v' },
            .{ .name = "preserve-status" },
        },
    };
    var sig_text: []const u8 = "TERM";
    var kill_text: ?[]const u8 = null;
    var set: Settings = .{ .limit_ns = 0, .kill_ns = 0, .sig = null, .preserve = false, .foreground = false, .verbose = false };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        's' => sig_text = o.arg.?,
        'k' => kill_text = o.arg.?,
        'f' => set.foreground = true,
        'v' => set.verbose = true,
        else => set.preserve = true,
    };
    const ops = p.rest();
    if (ops.len == 0) return ctx.usage("missing operand", .{});
    if (ops.len == 1) return ctx.usage("missing command after '{s}'", .{ops[0]});
    set.limit_ns = sleep_applet.parseInterval(ops[0]) orelse return fail125(ctx, "invalid time interval '{s}'", .{ops[0]});
    if (kill_text) |k| set.kill_ns = sleep_applet.parseInterval(k) orelse return fail125(ctx, "invalid time interval '{s}'", .{k});
    set.sig = parseSignal(sig_text) catch return fail125(ctx, "'{s}': invalid signal", .{sig_text});
    const argv = ops[1..];
    if (set.limit_ns == 0) return exec.runCommand(ctx, argv, null);
    if (argv[0].len == 0) {
        ctx.warn("failed to execute process: No such file or directory", .{});
        return 127;
    }
    if (ctx.find(argv[0])) |entry| return runApplet(ctx, entry, argv, set);
    return runProgram(ctx, argv, set);
}

fn limitDuration(ns: u128) Io.Duration {
    // an endless wait is a day at a time
    const day: u128 = 86_400 * std.time.ns_per_s;
    return .fromNanoseconds(@intCast(@min(ns, day)));
}

fn sleepFor(io: Io, ns: u128) Io.Cancelable!void {
    var left = ns;
    while (left > 0) {
        const step = @min(left, @as(u128, 86_400 * std.time.ns_per_s));
        // a timer may wake early (Windows' tick is 15 ms): the clock decides
        const start = Io.Clock.awake.now(io);
        try io.sleep(.fromNanoseconds(@intCast(step)), .awake);
        const done: i128 = start.durationTo(Io.Clock.awake.now(io)).toNanoseconds();
        left -= @min(left, @as(u128, @intCast(@max(done, 0))));
    }
}

const AppEvent = union(enum) { app: anyerror!u8, timer: Io.Cancelable!void };

fn appTask(run_fn: applet.Run, sub: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return run_fn(sub, args);
}

fn runApplet(ctx: *applet.Ctx, entry: applet.Entry, argv: []const []const u8, set: Settings) anyerror!u8 {
    var sub = ctx.*;
    sub.name = argv[0];
    var buf: [2]AppEvent = undefined;
    var sel = Io.Select(AppEvent).init(ctx.io, &buf);
    sel.concurrent(.app, appTask, .{ entry.run, &sub, argv[1..] }) catch return entry.run(&sub, argv[1..]);
    sel.concurrent(.timer, sleepFor, .{ ctx.io, set.limit_ns }) catch {
        // no second task: wait for the command alone
        const ev = sel.await() catch return 130;
        return ev.app;
    };
    const first = sel.await() catch {
        sel.cancelDiscard();
        return 130;
    };
    switch (first) {
        .app => |r| {
            sel.cancelDiscard();
            return r;
        },
        .timer => {
            if (set.verbose) ctx.warn("sending signal {s} to command '{s}'", .{ signalName(set.sig), argv[0] });
            sel.cancelDiscard();
            return if (set.preserve) 128 + signalNumber(set.sig) else 124;
        },
    }
}

const ProgEvent = union(enum) {
    child: std.process.Child.WaitError!std.process.Child.Term,
    timer: Io.Cancelable!void,
    kill_timer: Io.Cancelable!void,
};

fn waitTask(child: *std.process.Child, io: Io) std.process.Child.WaitError!std.process.Child.Term {
    return child.wait(io);
}

fn signalChild(child: *std.process.Child, sig: ?Sig, group: bool, kill_it: bool) void {
    const id = child.id orelse return;
    if (win) {
        _ = std.os.windows.ntdll.NtTerminateProcess(id, @fromBackingInt(@as(u32, 1)));
        return;
    }
    const s: Sig = if (kill_it) .KILL else (sig orelse return);
    const target: std.posix.pid_t = if (group) -id else id;
    std.posix.kill(target, s) catch {
        // the group may be gone while the child is not: try the child itself
        if (group) std.posix.kill(id, s) catch {};
    };
}

fn statusOf(term: std.process.Child.Term) u8 {
    return switch (term) {
        .exited => |code| code,
        .signal => |s| if (win) 255 else @truncate(128 + @as(u32, @intCast(@backingInt(s)))),
        .stopped, .unknown => 255,
    };
}

fn runProgram(ctx: *applet.Ctx, argv: []const []const u8, set: Settings) anyerror!u8 {
    ctx.out.flush() catch {};
    ctx.err.flush() catch {};
    var child = std.process.spawn(ctx.io, .{
        .argv = argv,
        .environ_map = ctx.env,
        .cwd = .{ .dir = ctx.cwd },
        .pgid = if (win or set.foreground) null else 0,
    }) catch |err| switch (err) {
        error.FileNotFound => {
            ctx.warn("failed to execute process: No such file or directory", .{});
            return 127;
        },
        error.AccessDenied, error.PermissionDenied, error.InvalidExe, error.IsDir, error.NotDir => {
            ctx.warn("failed to execute process: {s}", .{applet.errText(err)});
            return 126;
        },
        else => |e| return e,
    };
    const group = !win and !set.foreground;
    var buf: [3]ProgEvent = undefined;
    var sel = Io.Select(ProgEvent).init(ctx.io, &buf);
    sel.concurrent(.child, waitTask, .{ &child, ctx.io }) catch return statusOf(try child.wait(ctx.io));
    sel.concurrent(.timer, sleepFor, .{ ctx.io, set.limit_ns }) catch {
        const ev = try sel.await();
        return statusOf(try ev.child);
    };
    var timed_out = false;
    var killed = false;
    var term: std.process.Child.Term = undefined;
    var ev = sel.await() catch {
        signalChild(&child, null, group, true);
        const c = try sel.await();
        sel.cancelDiscard();
        return statusOf(try c.child);
    };
    if (ev == .timer) {
        timed_out = true;
        if (set.verbose) ctx.warn("sending signal {s} to command '{s}'", .{ signalName(set.sig), argv[0] });
        signalChild(&child, set.sig, group, false);
        if (set.kill_ns > 0) {
            sel.concurrent(.kill_timer, sleepFor, .{ ctx.io, set.kill_ns }) catch {};
        }
        ev = try sel.await();
        if (ev == .kill_timer) {
            killed = true;
            if (set.verbose) ctx.warn("sending signal KILL to command '{s}'", .{argv[0]});
            signalChild(&child, null, group, true);
            ev = try sel.await();
        }
    }
    switch (ev) {
        .child => |r| term = r catch |e| {
            sel.cancelDiscard();
            return e;
        },
        else => unreachable,
    }
    sel.cancelDiscard();
    if (timed_out and !set.preserve) return if (killed) 137 else 124;
    return statusOf(term);
}

const misctest = @import("misctest.zig");

fn sleepEntry() applet.Entry {
    return .{ .name = "sleep", .run = &sleep_applet.run };
}

test "an applet that runs out of time: 124, soon" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    f.ctx.table = &.{sleepEntry()};
    const io = f.ctx.io;
    const start = Io.Clock.awake.now(io);
    try t.expectEqual(@as(u8, 124), try f.run(&run, &.{ "0.05", "sleep", "30" }));
    const took = start.durationTo(Io.Clock.awake.now(io)).toMilliseconds();
    try t.expect(took >= 45 and took < 10000);
}

test "an applet that is quick: its status" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    f.ctx.table = &.{ sleepEntry(), .{ .name = "false", .run = &@import("true.zig").runFalse } };
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "30", "sleep", "0" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "30", "false" }));
    try t.expectEqual(@as(u8, 143), try f.run(&run, &.{ "--preserve-status", "0.05", "sleep", "30" }));
}

test "signal names and numbers" {
    const t = std.testing;
    if (win) {
        try t.expectEqual(@as(?Sig, 15), try parseSignal("TERM"));
        try t.expectEqual(@as(?Sig, 9), try parseSignal("sigkill"));
        try t.expectEqual(@as(?Sig, 9), try parseSignal("9"));
        try t.expectEqual(@as(?Sig, null), try parseSignal("0"));
        try t.expectError(error.Invalid, parseSignal("FOO"));
        try t.expectError(error.Invalid, parseSignal("999"));
        return;
    }
    try t.expectEqual(@as(?Sig, .TERM), try parseSignal("TERM"));
    try t.expectEqual(@as(?Sig, .TERM), try parseSignal("SIGTERM"));
    try t.expectEqual(@as(?Sig, .KILL), try parseSignal("kill"));
    try t.expectEqual(@as(?Sig, .KILL), try parseSignal("9"));
    try t.expectEqual(@as(?Sig, null), try parseSignal("0"));
    try t.expectEqual(@as(?Sig, .HUP), try parseSignal("hup"));
    try t.expectError(error.Invalid, parseSignal("FOO"));
    try t.expectError(error.Invalid, parseSignal("999"));
    try t.expectError(error.Invalid, parseSignal(""));
    try t.expectError(error.Invalid, parseSignal("SIG"));
}

fn haveShell() bool {
    if (win) return false;
    std.Io.Dir.accessAbsolute(std.testing.io, "/bin/sh", .{ .execute = true }) catch return false;
    return true;
}

test "a program that runs out of time" {
    if (!haveShell()) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    const start = Io.Clock.awake.now(io);
    try t.expectEqual(@as(u8, 124), try f.run(&run, &.{ "0.1", "/bin/sh", "-c", "sleep 30" }));
    try t.expect(start.durationTo(Io.Clock.awake.now(io)).toMilliseconds() < 10000);
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "30", "/bin/sh", "-c", "exit 7" }));
    try t.expectEqual(@as(u8, 143), try f.run(&run, &.{ "--preserve-status", "0.1", "/bin/sh", "-c", "sleep 30" }));
}

test "a program that ignores TERM is killed after -k" {
    if (!haveShell()) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 137), try f.run(&run, &.{ "-k", "0.2", "0.1", "/bin/sh", "-c", "trap '' TERM; sleep 30" }));
    try t.expectEqual(@as(u8, 124), try f.run(&run, &.{ "-s", "KILL", "0.1", "/bin/sh", "-c", "sleep 30" }));
}

test "a program that dies of a signal of its own" {
    if (!haveShell()) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 137), try f.run(&run, &.{ "30", "/bin/sh", "-c", "kill -9 $$" }));
}

test "the group is stopped with the command: what it started ends too" {
    if (!haveShell()) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    // the shell starts a background sleep that would hold the group for 30 s
    const start = Io.Clock.awake.now(io);
    try t.expectEqual(@as(u8, 124), try f.run(&run, &.{ "0.1", "/bin/sh", "-c", "sleep 30 & wait" }));
    try t.expect(start.durationTo(Io.Clock.awake.now(io)).toMilliseconds() < 10000);
}

test "Windows: a real program is terminated at the limit (124), its own status passes, a missing one is 127" {
    if (!win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    const ping = "C:\\Windows\\System32\\ping.exe";
    const cmd = "C:\\Windows\\System32\\cmd.exe";
    Io.Dir.accessAbsolute(io, ping, .{}) catch return error.SkipZigTest;
    // the program inherits the test's standard output, which under `zig build
    // test` is the build runner's protocol pipe: ping's own lines there broke the
    // protocol and the run waited for ever (the first CI run of the applets on
    // Windows). So ping writes to NUL through cmd; ping -n 6 would take 5 s, and
    // the ping that cmd started ends by itself after that
    const slow = ping ++ " -n 6 127.0.0.1 >NUL"; // by its path: the fixture's PATH has no System32
    const start = Io.Clock.awake.now(io);
    try t.expectEqual(@as(u8, 124), try f.run(&run, &.{ "0.5", cmd, "/c", slow }));
    try t.expect(start.durationTo(Io.Clock.awake.now(io)).toMilliseconds() < 4000);
    // -s and -k change nothing: there are no signals, the program is ended
    try t.expectEqual(@as(u8, 124), try f.run(&run, &.{ "-k", "5", "-s", "HUP", "0.5", cmd, "/c", slow }));
    // a program that is quick: its own status
    try t.expectEqual(@as(u8, 7), try f.run(&run, &.{ "30", cmd, "/c", "exit 7" }));
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "30", cmd, "/c", "exit 0" }));
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "1", "C:\\no-such-dir-rzig\\prog.exe" }));
}

test "not found, not executable, bad arguments" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 127), try f.run(&run, &.{ "1", "no-such-program-rzig-timeout" }));
    try t.expectEqual(@as(u8, 125), try f.run(&run, &.{ "x", "true" }));
    try t.expectEqual(@as(u8, 125), try f.run(&run, &.{ "-s", "NOPE", "1", "true" }));
    try t.expectEqual(@as(u8, 125), try f.run(&run, &.{ "-k", "x", "1", "true" }));
    try t.expectEqual(@as(u8, 2), try f.run(&run, &.{"1"}));
    try t.expectEqual(@as(u8, 2), try f.run(&run, &.{}));
}

test "timeout's cases" {
    const table = [_]applet.Entry{
        .{ .name = "sleep", .run = &sleep_applet.run },
        .{ .name = "true", .run = &@import("true.zig").run },
        .{ .name = "false", .run = &@import("true.zig").runFalse },
        .{ .name = "echo", .run = &@import("echo.zig").run },
        .{ .name = "timeout", .run = &run },
    };
    try @import("casetest.zig").runTable(@embedFile("testdata/timeout.cases"), &run, &table);
}
