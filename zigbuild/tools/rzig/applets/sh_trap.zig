//! `trap` as bash has it, and the traps ERR, DEBUG and RETURN. (The EXIT trap and the
//! traps on signals are those of sh_builtin.zig and sh_exec.zig, which this file
//! uses for the names and the table: `Shell.traps`.)
//!
//! The pseudo-signals are `Shell.ptraps` (ERR 0, DEBUG 1, RETURN 2).
//!
//! - ERR runs when a command fails in the way `set -e` would stop the shell for: a
//!   simple command, a pipeline, a subshell, `[[ ]]` or `(( ))` that gives a non-zero
//!   status and is not the condition of `if`/`while`, not in a `&&` or `||` list but
//!   the last, and not negated. `$?` in the trap is that status and LINENO the line
//!   of the command. A function, a subshell and a command substitution do not run
//!   it for their own commands unless `set -E` is on (a subshell; a command
//!   substitution never, as bash 5.3 gives it). With `set -e` the shell ends after
//!   the trap has run.
//! - DEBUG runs before a simple command, `[[ ]]`, `(( ))`, `case`, `select`, `for` (before
//!   each round) and `for ((`, with BASH_COMMAND the text of that command. A function
//!   runs it for its own commands only with `set -T` or `declare -ft`, and then once
//!   more when it starts, as bash does. In a pipeline it runs for each stage in the
//!   shell before the stages run (so its output comes first).
//! - RETURN runs when a function (with `set -T` or `declare -ft`) or a sourced file
//!   ends, with `$?` the status it returns and FUNCNAME still the function's.
//!
//! A trap does not trigger itself or another of these while its commands run, and
//! BASH_COMMAND keeps naming the command that was interrupted. What is not
//! there: the traps on real signals are stored and listed and are never delivered (see
//! sh.zig's header: no signals reach this shell, except `kill -SIG $$`), and DEBUG
//! cannot skip a command (`extdebug` is stored only).
//!
//! `trap` lists as bash does (`trap -- 'cmd' SIGINT`, EXIT first, then the signals by
//! number, then DEBUG, ERR, RETURN), `trap -l` lists the signals, a signal may be
//! named with or without `SIG`, by number or as EXIT, ERR, DEBUG, RETURN.
//! `kill -l` under bash lists the signals as bash does (the numbers of Linux).
const std = @import("std");
const Allocator = std.mem.Allocator;
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const exec = @import("sh_exec.zig");
const Shell = state.Shell;

pub const ERR = 0;
pub const DEBUG = 1;
pub const RETURN = 2;

const pseudo_names = [_][]const u8{ "ERR", "DEBUG", "RETURN" };

pub const Spec = union(enum) { sig: usize, pseudo: usize };

/// The signal or condition a trap operand names.
pub fn parseSpec(text: []const u8) ?Spec {
    for (pseudo_names, 0..) |n, i| if (std.mem.eql(u8, text, n)) return .{ .pseudo = i };
    if (state.sigNumber(text)) |n| return .{ .sig = n };
    return null;
}

/// Whether a `trap` command line mentions one of the three (so that "sh" takes bash's trap).
pub fn mentionsPseudo(args: []const []const u8) bool {
    for (args) |a| {
        if (parseSpecPseudo(a)) return true;
        // dash's trap has no options: `-p` and `-l` are bash's
        if (a.len > 1 and a[0] == '-' and a[1] != '-') return true;
    }
    return false;
}

fn parseSpecPseudo(text: []const u8) bool {
    for (pseudo_names) |n| if (std.mem.eql(u8, text, n)) return true;
    return false;
}

fn quoteTrap(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.append(arena, '\'');
    for (s) |c| {
        if (c == '\'') try o.appendSlice(arena, "'\\''") else try o.append(arena, c);
    }
    try o.append(arena, '\'');
    return o.items;
}

fn printOne(sh: *Shell, w: *std.Io.Writer, t: state.Trap, label: []const u8) !void {
    switch (t) {
        .default => {},
        .ignore => try w.print("trap -- '' {s}\n", .{label}),
        .cmd => |c| try w.print("trap -- {s} {s}\n", .{ try quoteTrap(sh.g.arena, c), label }),
    }
}

fn sigLabel(sh: *Shell, n: usize) Allocator.Error![]const u8 {
    if (n == 0) return "EXIT";
    return std.mem.concat(sh.g.arena, u8, &.{ "SIG", state.sig_names[n] });
}

fn listAll(sh: *Shell) !void {
    const w = sh.writer(1);
    for ((sh.shown_traps orelse sh.traps).*, 0..) |t, i| try printOne(sh, w, t, try sigLabel(sh, i));
    try printOne(sh, w, sh.ptraps[DEBUG], "DEBUG");
    try printOne(sh, w, sh.ptraps[ERR], "ERR");
    try printOne(sh, w, sh.ptraps[RETURN], "RETURN");
}

fn complain(sh: *Shell, comptime fmt: []const u8, args: anytype) void {
    sh.say("trap: " ++ fmt, args);
}

pub fn trapCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    _ = name;
    var rest = args;
    var print = false;
    while (rest.len > 0 and rest[0].len > 1 and rest[0][0] == '-') {
        const a = rest[0];
        if (std.mem.eql(u8, a, "--")) {
            rest = rest[1..];
            break;
        }
        if (std.mem.eql(u8, a, "-l") or std.mem.eql(u8, a, "-L")) {
            try signalTable(sh);
            return 0;
        }
        if (std.mem.eql(u8, a, "-p")) {
            print = true;
            rest = rest[1..];
            continue;
        }
        complain(sh, "{s}: invalid option", .{a});
        sh.writer(2).writeAll("trap: usage: trap [-lp] [[action] signal_spec ...]\n") catch {};
        return 2;
    }
    if (rest.len == 0) {
        try listAll(sh);
        return 0;
    }
    if (print) {
        var st: u8 = 0;
        const w = sh.writer(1);
        for (rest) |s| {
            const sp = parseSpec(s) orelse {
                complain(sh, "{s}: invalid signal specification", .{s});
                st = 1;
                continue;
            };
            switch (sp) {
                .sig => |n| try printOne(sh, w, (sh.shown_traps orelse sh.traps)[n], try sigLabel(sh, n)),
                .pseudo => |i| try printOne(sh, w, sh.ptraps[i], pseudo_names[i]),
            }
        }
        return st;
    }
    var action: state.Trap = .default;
    var sigs = rest;
    const first_numeric = rest[0].len > 0 and blk: {
        for (rest[0]) |c| if (!std.ascii.isDigit(c)) break :blk false;
        break :blk true;
    };
    if (rest.len == 1 or first_numeric or std.mem.eql(u8, rest[0], "-")) {
        // reset: the operands are signals ("-" first is the action that says so)
        if (rest.len > 1 and std.mem.eql(u8, rest[0], "-")) sigs = rest[1..];
    } else {
        action = if (rest[0].len == 0) .ignore else .{ .cmd = try sh.g.arena.dupe(u8, rest[0]) };
        sigs = rest[1..];
    }
    var st: u8 = 0;
    for (sigs) |s| {
        const sp = parseSpec(s) orelse {
            complain(sh, "{s}: invalid signal specification", .{s});
            // one operand that is no signal is a usage error; with an action it is a bad signal
            st = if (rest.len == 1) 2 else 1;
            continue;
        };
        switch (sp) {
            .sig => |n| try sh.setTrap(n, action),
            .pseudo => |i| sh.ptraps[i] = action,
        }
    }
    return st;
}

// ---------------------------------------------------------------------
// the signals of `kill -l` and `trap -l`

fn validSig(n: usize) bool {
    return (n >= 1 and n <= 31) or (n >= 34 and n <= 64);
}

/// The name of signal `n` without SIG (Linux numbers); null when there is none.
pub fn sigNameOf(arena: Allocator, n: usize) Allocator.Error!?[]const u8 {
    if (n >= 1 and n <= 31) return state.sig_names[n];
    if (n == 34) return "RTMIN";
    if (n >= 35 and n <= 49) return try std.fmt.allocPrint(arena, "RTMIN+{d}", .{n - 34});
    if (n >= 50 and n <= 63) return try std.fmt.allocPrint(arena, "RTMAX-{d}", .{64 - n});
    if (n == 64) return "RTMAX";
    return null;
}

fn sigByName(text: []const u8) ?usize {
    if (state.sigNumber(text)) |n| return n;
    var t = text;
    if (std.ascii.startsWithIgnoreCase(t, "SIG")) t = t[3..];
    if (std.ascii.eqlIgnoreCase(t, "RTMIN")) return 34;
    if (std.ascii.eqlIgnoreCase(t, "RTMAX")) return 64;
    if (std.ascii.startsWithIgnoreCase(t, "RTMIN+")) {
        const k = std.fmt.parseInt(usize, t[6..], 10) catch return null;
        return if (k >= 1 and k <= 15) 34 + k else null;
    }
    if (std.ascii.startsWithIgnoreCase(t, "RTMAX-")) {
        const k = std.fmt.parseInt(usize, t[6..], 10) catch return null;
        return if (k >= 1 and k <= 14) 64 - k else null;
    }
    return null;
}

fn signalTable(sh: *Shell) !void {
    const w = sh.writer(1);
    var count: usize = 0;
    var n: usize = 1;
    while (n <= 64) : (n += 1) {
        if (!validSig(n)) continue;
        count += 1;
        try w.print("{d:>2}) SIG{s}", .{ n, (try sigNameOf(sh.g.arena, n)).? });
        try w.writeByte(if (count % 5 == 0) '\n' else '\t');
    }
    if (count % 5 != 0) try w.writeByte('\n');
}

/// `kill -l [N | NAME]...` and `kill -L` under bash.
pub fn killList(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (args.len == 0) {
        try signalTable(sh);
        return 0;
    }
    var st: u8 = 0;
    const w = sh.writer(1);
    for (args) |a| {
        if (std.fmt.parseInt(usize, a, 10)) |v| {
            var n = v;
            if (n > 128) n -= 128;
            if (n == 0) {
                try w.writeAll("EXIT\n");
            } else if (try sigNameOf(sh.g.arena, n)) |nm| {
                try w.print("{s}\n", .{nm});
            } else {
                sh.say("{s}: {s}: invalid signal specification", .{ name, a });
                st = 1;
            }
        } else |_| {
            if (sigByName(a)) |n| {
                try w.print("{d}\n", .{n});
            } else {
                sh.say("{s}: {s}: invalid signal specification", .{ name, a });
                st = 1;
            }
        }
    }
    return st;
}

// ---------------------------------------------------------------------
// running ERR, DEBUG, RETURN

fn runText(sh: *Shell, text: []const u8) anyerror!void {
    const saved_line = sh.lineno;
    defer sh.lineno = saved_line;
    var p = parse.Parser.initString(sh.g.arena, text, sh.lineno);
    p.bash = sh.bash;
    p.strict = sh.strict;
    _ = exec.runStream(sh, &p, false) catch |e| switch (e) {
        error.Return, error.Break, error.Continue => return,
        else => return e,
    };
}

fn runPtrap(sh: *Shell, which: usize, st: u8) anyerror!void {
    const text = switch (sh.ptraps[which]) {
        .cmd => |c| c,
        else => return,
    };
    const saved = sh.status;
    sh.status = st;
    sh.in_ptrap = true;
    defer sh.in_ptrap = false;
    try runText(sh, text);
    sh.status = saved;
}

/// A function is called: ERR is inherited with `set -E`, DEBUG and RETURN with `set -T` or when
/// the function has the trace attribute; otherwise they are off in it (a trap the function sets
/// is its own, and stays after it, as bash has it). `saved` is what to put back at the end.
pub fn enterFunction(sh: *Shell, name: []const u8) [3]state.Trap {
    const saved = sh.ptraps;
    if (!sh.opts.get(.errtrace)) sh.ptraps[ERR] = .default;
    if (!(sh.opts.get(.functrace) or sh.g.traced.contains(name))) {
        sh.ptraps[DEBUG] = .default;
        sh.ptraps[RETURN] = .default;
    }
    return saved;
}

/// The function has returned: the traps it did not set itself come back.
pub fn leaveFunction(sh: *Shell, saved: [3]state.Trap) void {
    for (0..3) |i| if (sh.ptraps[i] == .default) {
        sh.ptraps[i] = saved[i];
    };
}

/// A command failed in a way `set -e` stops for (sh_exec.runAndOr checks the conditions).
pub fn runErr(sh: *Shell, st: u8) anyerror!void {
    if (sh.ptraps[ERR] != .cmd or sh.in_ptrap) return;
    try runPtrap(sh, ERR, st);
}

/// Before a command is run: the command becomes BASH_COMMAND, and DEBUG runs.
pub fn debug(sh: *Shell, cmd: *const parse.Command) anyerror!void {
    if (sh.in_ptrap) return;
    sh.cur_cmd = cmd;
    sh.cur_text = null;
    if (sh.ptraps[DEBUG] != .cmd) return;
    try runPtrap(sh, DEBUG, sh.status);
}

/// DEBUG before something that is not a command of its own (a section of `for ((;;))`).
pub fn debugText(sh: *Shell, text: []const u8) anyerror!void {
    if (sh.in_ptrap) return;
    sh.cur_text = text;
    if (sh.ptraps[DEBUG] != .cmd) return;
    try runPtrap(sh, DEBUG, sh.status);
}

/// A function that has the trace attribute starts: DEBUG runs once more, as bash does.
pub fn debugEntry(sh: *Shell) anyerror!void {
    if (sh.in_ptrap or sh.ptraps[DEBUG] != .cmd) return;
    try runPtrap(sh, DEBUG, sh.status);
}

/// A function or a sourced file ends with status `st`.
pub fn runReturn(sh: *Shell, st: u8, is_func: bool) anyerror!void {
    _ = is_func;
    if (sh.ptraps[RETURN] != .cmd or sh.in_ptrap) return;
    try runPtrap(sh, RETURN, st);
}
