//! Running the syntax tree (sh_parse.zig) on a shell state (sh_state.zig).
//!
//! Everything runs in this process. What a fork would give is made from
//! clones of the state: a subshell, a command substitution (`cmdSub`),
//! each stage of a pipeline and a background item run on a `Shell.clone`
//! and end with `finish`, which turns the control flow that left them
//! (`exit`, `return`, `break`) into a status and runs their EXIT trap.
//!
//! A pipeline's stages run one after the other, each stage's output
//! collected in memory as the next stage's input; the status is the last
//! stage's (any failing stage's with `set -o pipefail`).
//!
//! A command's name is looked up in this order: special built-ins,
//! functions, regular built-ins, an applet of the context's table (run in
//! this process on this shell's streams, directory and exported
//! variables), then a program along the shell's own PATH variable (on
//! Windows with the PATHEXT extensions, `;` separating). A name with a
//! slash is a path. A file that is not a program but a text file, or that
//! starts with `#!` and names sh, bash, dash or ash, runs in this
//! process, on a fresh state made from the exported variables, as a
//! program started by the shell would have its own environment. Other
//! `#!` interpreters are the system's business on unix; on Windows
//! the interpreter is looked up as a command and given the script.
//!
//! A program gets descriptors 0, 1 and 2 of the table: the shell's own
//! (inherited), an open file, `/dev/null`, or, for an in-memory buffer, a
//! temporary file in TMPDIR (TEMP on Windows): written with the buffer
//! first for input, read back into the buffer afterwards for output; two
//! descriptors that share a buffer share its file.
//!
//! Redirections edit the descriptor table for the duration of the command
//! (`exec` with no command: for good); duplications copy a table entry, so
//! `2>&1` shares the stream.
//!
//! bash's `[[ ]]` is sh_cond.zig; `(( ))` and `for (( ))` evaluate their text
//! with `expand.arithSoft` (an error is a message and status 1); `time` runs the
//! pipeline and prints what bash prints (real time measured, the other two 0);
//! `;&` and `;;&` are `runCase`; `select` is sh_select.zig and `coproc` is not implemented.
//! Process substitutions made while a command runs (sh_procsub.zig) are undone when `runCommand`
//! for that command ends; the ERR trap runs where `set -e` would stop (`runAndOr`), DEBUG before
//! each simple command and the compound commands that bash names (sh_trap.zig); with `shopt -s
//! lastpipe` the last stage of a pipeline runs in the shell.
//!
//! `cmd &`: an external program is started and not waited for (`wait`
//! does, `$!` is its pid, its stdin is /dev/null); anything else followed
//! by `&` runs to its end first, on a clone (its status goes to `wait`).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const vars = @import("sh_vars.zig");
const expand = @import("sh_expand.zig");
const bi = @import("sh_builtin.zig");
const shcond = @import("sh_cond.zig");
const strap = @import("sh_trap.zig");
const fnmatch = @import("fnmatch.zig");
const Shell = state.Shell;
const Stream = state.Stream;

const win = builtin.os.tag == .windows;
const winpath = @import("winpath.zig");
const fsmode = @import("fsmode.zig");

// ---------------------------------------------------------------------
// redirections

pub const Saved = struct {
    fds: [10]Stream,
    /// The descriptors the redirections of this command changed: only those
    /// go back (an `exec 3>f` run inside the command stays).
    touched: [10]bool = @splat(false),
    opened: std.ArrayList(*state.FileStream) = .empty,
    /// `exec` with no command: the new table stays.
    keep: bool = false,
};

pub fn restoreFds(sh: *Shell, saved: *Saved) void {
    sh.g.flushAll();
    if (saved.keep) return;
    for (saved.touched, 0..) |t, i| if (t) {
        sh.fds[i] = saved.fds[i];
    };
    for (saved.opened.items) |fs| sh.g.closeFile(fs);
}

/// The status of a redirection that fails: 1 under bash, 2 as dash has it.
fn redirStatus(sh: *const Shell) u8 {
    return if (sh.bash) 1 else 2;
}

noinline fn openFailed(sh: *Shell, verb: []const u8, path: []const u8, e: anyerror) u8 {
    // bash says the path and the reason, `cat < nofile`: `bash: line 1: nofile: No such file or directory`
    if (sh.bash) {
        sh.say("{s}: {s}", .{ path, applet.errText(e) });
        return redirStatus(sh);
    }
    // (dash's own words for a missing file)
    const text = if (e == error.FileNotFound) "No such file" else applet.errText(e);
    sh.say("{s} {s}: {s}", .{ verb, path, text });
    return redirStatus(sh);
}

/// A command that is nowhere: dash says `NAME: not found`; bash says `NAME: command not found`,
/// and for a name with a `/` that is no file, the reason (`./x: No such file or directory`).
/// (noinline: it is called on the path of every command, and a recursive shell function's frames must stay small)
pub noinline fn notFound(sh: *Shell, name: []const u8) void {
    if (!sh.bash) return sh.say("{s}: not found", .{name});
    if (hasSlash(name)) return sh.say("{s}: No such file or directory", .{name});
    sh.say("{s}: command not found", .{name});
}

fn openRedir(sh: *Shell, op: parse.RedirOp, path0: []const u8, saved: *Saved) anyerror!Stream {
    if (std.mem.eql(u8, path0, "/dev/null")) return .null_dev;
    // /dev/stdin, /dev/stdout and /dev/stderr are the shell's own descriptors
    // 0, 1 and 2 (they may be buffers here, not the process's).
    if (std.mem.startsWith(u8, path0, "/dev/std")) {
        const n: ?usize = if (std.mem.eql(u8, path0, "/dev/stdin")) 0 else if (std.mem.eql(u8, path0, "/dev/stdout")) 1 else if (std.mem.eql(u8, path0, "/dev/stderr")) 2 else null;
        if (n) |i| if (sh.fds[i] != .closed) return sh.fds[i];
    }
    const io = sh.g.io;
    const dir = sh.cwd.dir;
    // Windows: `> /c/x/y` is a drive path (winpath.zig), and `> prog` and `< prog` are
    // `prog.exe` when that is all there is, as under MSYS2 (fsmode.exeFile)
    const path = if (win) fsmode.exePath(io, sh.g.arena, dir, try winpath.drivePath(sh.g.arena, path0)) else path0;
    switch (op) {
        .in => {
            const f = try dir.openFile(io, path, .{});
            const fs = try sh.g.newFile(f, true, false);
            try saved.opened.append(sh.g.arena, fs);
            return .{ .file = fs };
        },
        .out, .clobber => {
            if (op == .out and sh.opts.get(.noclobber)) {
                if (dir.statFile(io, path, .{})) |st| {
                    if (st.kind == .file) return error.PathAlreadyExists;
                } else |_| {}
            }
            const f = try dir.createFile(io, path, .{ .truncate = true });
            const fs = try sh.g.newFile(f, false, true);
            try saved.opened.append(sh.g.arena, fs);
            return .{ .file = fs };
        },
        .append => {
            const f = try dir.createFile(io, path, .{ .truncate = false });
            const fs = try sh.g.newFile(f, false, true);
            try saved.opened.append(sh.g.arena, fs);
            const len = f.length(io) catch 0;
            fs.w.seekTo(len) catch {};
            return .{ .file = fs };
        },
        .rw => {
            const f = try dir.createFile(io, path, .{ .read = true, .truncate = false });
            const fs = try sh.g.newFile(f, true, true);
            try saved.opened.append(sh.g.arena, fs);
            return .{ .file = fs };
        },
        else => unreachable,
    }
}

/// Applies the redirections in order; null when all went well, else the
/// status (a message has been written).
pub fn redirect(sh: *Shell, redirs: []const parse.Redirect, saved: *Saved) anyerror!?u8 {
    for (redirs) |r| {
        if (r.line != 0) sh.lineno = r.line;
        const dflt: u32 = switch (r.op) {
            .in, .dup_in, .rw, .heredoc, .heredoc_strip, .here_string => 0,
            else => 1,
        };
        if (r.fd_var != null) {
            sh.say("not implemented yet: {{{s}}} redirection (a descriptor that is named by a variable)", .{r.fd_var.?});
            return 2;
        }
        const fd = r.fd orelse dflt;
        if (fd > 9) {
            sh.say("{d}: Bad fd number", .{fd});
            return redirStatus(sh);
        }
        saved.touched[fd] = true;
        switch (r.op) {
            .in, .out, .append, .clobber, .rw => {
                const path = expand.expandTarget(sh, r.target) catch |e| switch (e) {
                    error.AmbiguousRedirect => {
                        sh.say("redirection: ambiguous redirect", .{});
                        return 1;
                    },
                    else => return e,
                };
                const stream = openRedir(sh, r.op, path, saved) catch |e| switch (e) {
                    error.OutOfMemory => return e,
                    error.PathAlreadyExists => {
                        if (sh.opts.get(.noclobber) and r.op == .out) {
                            sh.say("cannot create {s}: File exists", .{path});
                            return redirStatus(sh);
                        }
                        return openFailed(sh, "cannot create", path, e);
                    },
                    else => return openFailed(sh, if (r.op == .in) "cannot open" else "cannot create", path, e),
                };
                sh.fds[fd] = stream;
                if (stream == .file) for (sh.g.procsubs.items) |*ps| {
                    if (ps.body != null and std.mem.eql(u8, ps.path, path)) ps.fs = stream.file;
                };
                if (r.both) {
                    // `&>file`: standard error goes where standard output went
                    sh.fds[2] = stream;
                    saved.touched[2] = true;
                }
            },
            .dup_in, .dup_out => {
                const t = try expand.expandString(sh, r.target);
                if (std.mem.eql(u8, t, "-")) {
                    if (sh.fds[fd] == .file) @import("sh_procsub.zig").closed(sh, sh.fds[fd].file);
                    sh.fds[fd] = .closed;
                    continue;
                }
                const n = std.fmt.parseInt(u32, t, 10) catch {
                    // dash ends the shell on this one
                    return state.fatal(sh, 2, "Syntax error: Bad fd number", .{});
                };
                if (n > 9) {
                    sh.say("{d}: Bad fd number", .{n});
                    return redirStatus(sh);
                }
                if (sh.fds[n] == .closed) {
                    sh.say("{d}: Bad file descriptor", .{n});
                    return redirStatus(sh);
                }
                sh.fds[fd] = sh.fds[n];
            },
            .heredoc, .heredoc_strip => {
                const data = expand.expandHeredoc(sh, r.doc.?) catch |e| {
                    // dash expands a here-document when it applies the redirection, in
                    // the child of an external command: `${x?}`, a bad substitution or
                    // an arithmetic error there is a failed redirection (status 2, the
                    // shell goes on; a special built-in's failure ends it, see the
                    // callers), not the end of the shell. Under bash the expansion error
                    // is the one of any other word.
                    if (e == error.Exit and !sh.bash and !sh.abort_line) return 2;
                    return e;
                };
                sh.fds[fd] = .{ .inbuf = try sh.g.newInBuf(data) };
            },
            .here_string => {
                const text = try expand.expandString(sh, r.target);
                const data = try std.mem.concat(sh.g.arena, u8, &.{ text, "\n" });
                sh.fds[fd] = .{ .inbuf = try sh.g.newInBuf(data) };
            },
        }
    }
    return null;
}

// ---------------------------------------------------------------------
// lists, and-or lists, pipelines

pub fn runList(sh: *Shell, list: parse.List) anyerror!u8 {
    var st: u8 = sh.status;
    for (list) |item| st = try runItem(sh, item);
    return st;
}

fn runItem(sh: *Shell, item: parse.Item) anyerror!u8 {
    if (sh.opts.get(.noexec)) return 0;
    if (!item.background) return runAndOr(sh, item.and_or);
    return runBackground(sh, item);
}

fn runBackground(sh: *Shell, item: parse.Item) anyerror!u8 {
    const g = sh.g;
    const sub = try sh.clone();
    defer sub.release();
    sub.fds[0] = .null_dev;
    const ao = item.and_or;
    if (ao.rest.len == 0 and ao.first.cmds.len == 1 and !ao.first.negate and ao.first.cmds[0].body == .simple) sub.bg_spawn = true;
    g.pending_job = null;
    const st = try finish(sub, runAndOr(sub, ao));
    const job = g.pending_job orelse blk: {
        const j = try g.arena.create(state.Job);
        g.next_pid += 1;
        j.* = .{ .pid = g.next_pid, .status = st };
        try g.jobs.append(g.arena, j);
        break :blk j;
    };
    g.pending_job = null;
    job.text = @import("sh_print.zig").andOrText(g.arena, ao) catch "";
    sh.last_bg = job.pid;
    sh.status = 0;
    return 0;
}

fn runAndOr(sh: *Shell, ao: parse.AndOr) anyerror!u8 {
    const n = ao.rest.len;
    if (n > 0) sh.no_errexit += 1;
    var st = runPipeline(sh, ao.first) catch |e| {
        if (n > 0) sh.no_errexit -= 1;
        return e;
    };
    if (n > 0) sh.no_errexit -= 1;
    var last: parse.Pipeline = ao.first;
    var ran_last = n == 0;
    for (ao.rest, 0..) |t, i| {
        const run = switch (t.op) {
            .and_if => st == 0,
            .or_if => st != 0,
        };
        if (!run) {
            ran_last = false;
            continue;
        }
        const is_last = i == n - 1;
        if (!is_last) sh.no_errexit += 1;
        const r = runPipeline(sh, t.pipeline) catch |e| {
            if (!is_last) sh.no_errexit -= 1;
            return e;
        };
        if (!is_last) sh.no_errexit -= 1;
        st = r;
        last = t.pipeline;
        ran_last = is_last;
    }
    sh.status = st;
    if (ran_last and st != 0 and sh.no_errexit == 0 and !last.negate and checksErrexit(sh, last)) {
        if (sh.ptraps[strap.ERR] != .default) try strap.runErr(sh, st);
        if (sh.opts.get(.errexit)) {
            sh.exit_status = st;
            return error.Exit;
        }
    }
    return st;
}

/// Whether a failing `pl` ends a shell with `set -e`: a pipeline of
/// several commands, a simple command (not a function call: what ran in
/// it has been looked at) or a subshell. The other compound commands
/// have had their inner commands looked at.
fn checksErrexit(sh: *Shell, pl: parse.Pipeline) bool {
    if (pl.cmds.len > 1) return true;
    return switch (pl.cmds[0].body) {
        .simple => !sh.last_was_func,
        .subshell, .dbracket, .arith_cmd => true,
        else => false,
    };
}

fn runPipeline(sh: *Shell, pl: parse.Pipeline) anyerror!u8 {
    sh.lineno = pl.line;
    if (pl.negate) sh.no_errexit += 1;
    defer if (pl.negate) {
        sh.no_errexit -= 1;
    };
    var st: u8 = undefined;
    if (pl.timed) {
        st = try runTimed(sh, pl);
    } else if (pl.cmds.len == 1) {
        st = try runCommand(sh, pl.cmds[0]);
    } else {
        st = try runStages(sh, pl);
    }
    if (pl.cmds.len == 1) sh.pipe_st = byte_values[st..][0..1];
    if (pl.negate) st = if (st == 0) 1 else 0;
    sh.status = st;
    return st;
}

/// Every byte value once: `byte_values[n..][0..1]` is the statuses of a pipeline of
/// one command (PIPESTATUS) with no allocation.
const byte_values: [256]u8 = blk: {
    var t: [256]u8 = undefined;
    for (&t, 0..) |*x, i| x.* = @intCast(i);
    break :blk t;
};

fn runStages(sh: *Shell, pl: parse.Pipeline) anyerror!u8 {
    var input: Stream = sh.fds[0];
    var st: u8 = 0;
    var worst: u8 = 0;
    const all = try sh.g.arena.alloc(u8, pl.cmds.len);
    for (pl.cmds, 0..) |cmd, i| {
        const last = i == pl.cmds.len - 1;
        try strap.debug(sh, cmd);
        // shopt -s lastpipe (bash): the last stage runs in the shell itself
        if (last and sh.shopt.lastpipe) {
            const saved_in = sh.fds[0];
            sh.fds[0] = input;
            defer sh.fds[0] = saved_in;
            st = try runCommand(sh, cmd);
            all[i] = st;
            if (st != 0) worst = st;
            break;
        }
        const sub = try sh.clone();
        defer sub.release();
        sub.ptraps[strap.DEBUG] = .default;
        sub.fds[0] = input;
        var ob: ?*state.OutBuf = null;
        if (!last) {
            ob = try sh.g.newOutBuf();
            sub.fds[1] = .{ .outbuf = ob.? };
        }
        st = try finish(sub, runCommand(sub, cmd));
        all[i] = st;
        if (st != 0) worst = st;
        if (ob) |o| {
            const ib = try sh.g.newInBuf(o.w.written());
            input = .{ .inbuf = ib };
        }
    }
    sh.pipe_st = all;
    if (sh.opts.get(.pipefail) and worst != 0) return worst;
    return st;
}

/// The end of a clone's life: the control flow that left it becomes its
/// status, and its EXIT trap runs.
pub fn finish(sub: *Shell, result: anyerror!u8) anyerror!u8 {
    const st: u8 = result catch |e| switch (e) {
        error.Exit => sub.exit_status,
        error.Return, error.Break, error.Continue => sub.status,
        else => return e,
    };
    sub.status = st;
    return runExitTrap(sub, st);
}

pub fn runExitTrap(sh: *Shell, st: u8) anyerror!u8 {
    if (sh.exit_trap_done) return st;
    sh.exit_trap_done = true;
    switch (sh.traps[0]) {
        .cmd => |c| {
            sh.status = st;
            sh.trap_status = st;
            defer sh.trap_status = null;
            // BASH_COMMAND keeps naming the last command while the trap runs
            const saved_in_ptrap = sh.in_ptrap;
            sh.in_ptrap = true;
            defer sh.in_ptrap = saved_in_ptrap;
            _ = runText(sh, c) catch |e| switch (e) {
                error.Exit => return sh.exit_status,
                error.Return, error.Break, error.Continue => return st,
                else => return e,
            };
            return st;
        },
        else => return st,
    }
}

/// The output of a command substitution, without its trailing newlines.
pub fn cmdSub(sh: *Shell, list: parse.List) anyerror![]const u8 {
    const sub = try sh.clone();
    defer sub.release();
    // bash: a command substitution does not inherit `set -e` unless `shopt -s inherit_errexit`
    if (sh.bash and !sh.shopt.inherit_errexit and !sh.opts.get(.posix)) sub.opts.set(.errexit, false);
    sub.ptraps[strap.ERR] = .default;
    const ob = try sh.g.newOutBuf();
    sub.fds[1] = .{ .outbuf = ob };
    const st = try finish(sub, runList(sub, list));
    sh.cmdsub_status = st;
    const out = ob.w.written();
    // A NUL cannot be part of a shell string: dash drops it.
    if (std.mem.indexOfScalar(u8, out, 0) != null) {
        var kept: std.ArrayList(u8) = .empty;
        for (out) |c| if (c != 0) try kept.append(sh.g.arena, c);
        return winpath.substEnd(kept.items);
    }
    // (Windows: the CR before a trailing newline goes with it, winpath.substEnd)
    return winpath.substEnd(out);
}

// ---------------------------------------------------------------------
// commands

/// Where the outermost shell's stack began, and how many shells are running
/// (nested ones: `sh` run by another command). Per thread: `timeout` runs
/// its command on a second thread, whose stack is elsewhere, and a shell
/// started there measured its depth from the first thread's origin (a
/// script under `timeout` stopped with "Maximum nesting depth reached" at
/// its first command; found in the container run of 2026-12-20).
pub threadlocal var stack_origin: usize = 0;
pub threadlocal var run_depth: u32 = 0;
/// How much stack the commands of the shell may use before it says so and
/// stops. Elsewhere than Windows a program has 8 MB (or what ulimit says). On
/// Windows the size is the program's own (1 MB by Windows' default; 16 MB as
/// zig links this one, and the same for a second thread), so the outermost
/// shell asks the system (`noteOrigin`) and takes 5/8 of what lies below it:
/// 640 KB of 1 MB, 10 MB of 16 MB. The rest is for the applets a command runs
/// in this process (awk has a budget of its own).
const stack_budget: usize = if (win) 640 * 1024 else 6 * 1024 * 1024;
pub threadlocal var stack_limit: usize = stack_budget;

/// The outermost shell of a thread notes where its stack starts (sh.zig).
pub fn noteOrigin(origin: usize) void {
    stack_origin = origin;
    stack_limit = stack_budget;
    if (win) {
        const k32 = struct {
            extern "kernel32" fn GetCurrentThreadStackLimits(low: *usize, high: *usize) callconv(.winapi) void;
        };
        var low: usize = 0;
        var high: usize = 0;
        k32.GetCurrentThreadStackLimits(&low, &high);
        if (low != 0 and origin > low) stack_limit = (origin - low) / 8 * 5;
    }
}

pub fn runCommand(sh: *Shell, cmd: *const parse.Command) anyerror!u8 {
    // process substitutions made while this command runs are undone when it ends (after its
    // redirections are: a `>( )` command then reads what was written and writes to the outer streams)
    const ps_mark = sh.g.procsubs.items.len;
    defer @import("sh_procsub.zig").finishAll(sh, ps_mark);
    var marker: u8 = 0;
    const here = @intFromPtr(&marker);
    if (stack_origin != 0 and stack_origin > here and stack_origin - here > stack_limit)
        return state.fatal(sh, 2, "Maximum nesting depth reached (out of stack)", .{});
    var saved: Saved = .{ .fds = sh.fds };
    // Only the descriptors this command's own redirections change go back.
    defer restoreFds(sh, &saved);
    switch (cmd.body) {
        .simple => |s| return runSimple(sh, cmd, s, &saved),
        else => {
            sh.lineno = cmd.line;
            if (try redirect(sh, cmd.redirs, &saved)) |st| return st;
            return runCompound(sh, cmd);
        },
    }
}

pub const LoopAct = enum { brk, cont };

pub fn loopFlow(sh: *Shell, e: anyerror) anyerror!LoopAct {
    switch (e) {
        error.Break => {
            sh.flow_n -= 1;
            if (sh.flow_n > 0) return error.Break;
            return .brk;
        },
        error.Continue => {
            sh.flow_n -= 1;
            if (sh.flow_n > 0) return error.Continue;
            return .cont;
        },
        else => return e,
    }
}

fn runCompound(sh: *Shell, cmd: *const parse.Command) anyerror!u8 {
    switch (cmd.body) {
        .simple => unreachable,
        .group => |l| return runList(sh, l),
        .subshell => |l| {
            const sub = try sh.clone();
            defer sub.release();
            return finish(sub, runList(sub, l));
        },
        .if_cmd => |c| {
            for (c.branches) |br| {
                sh.no_errexit += 1;
                const cond = runList(sh, br.cond) catch |e| {
                    sh.no_errexit -= 1;
                    return e;
                };
                sh.no_errexit -= 1;
                if (cond == 0) return runList(sh, br.body);
            }
            if (c.else_body) |eb| return runList(sh, eb);
            sh.status = 0;
            return 0;
        },
        .loop => |c| return runLoop(sh, c),
        .for_cmd => |c| return runFor(sh, c, cmd),
        .case_cmd => |c| {
            try strap.debug(sh, cmd);
            return runCase(sh, c);
        },
        .func => |f| {
            try sh.defineFunc(f.name, f.body);
            sh.status = 0;
            return 0;
        },
        .dbracket => |c| {
            try strap.debug(sh, cmd);
            const st = try shcond.run(sh, c);
            sh.status = st;
            return st;
        },
        .arith_cmd => |a| return runArithCmd(sh, cmd, a),
        .for_arith => |f| return runForArith(sh, f, cmd),
        .select_cmd => |f| return @import("sh_select.zig").run(sh, cmd, f),
        .coproc => return state.notYet(sh, "coproc"),
    }
}

fn runLoop(sh: *Shell, c: parse.Loop) anyerror!u8 {
    sh.loop_depth += 1;
    defer sh.loop_depth -= 1;
    var st: u8 = 0;
    while (true) {
        sh.no_errexit += 1;
        const cond = runList(sh, c.cond) catch |e| {
            sh.no_errexit -= 1;
            switch (try loopFlow(sh, e)) {
                .brk => return 0,
                .cont => continue,
            }
        };
        sh.no_errexit -= 1;
        if ((cond == 0) == c.until) break;
        st = runList(sh, c.body) catch |e| switch (try loopFlow(sh, e)) {
            .brk => return 0,
            .cont => continue,
        };
    }
    sh.status = st;
    return st;
}

fn runFor(sh: *Shell, c: parse.For, cmd: *const parse.Command) anyerror!u8 {
    const items: []const []const u8 = if (c.words) |ws| try expand.expandArgs(sh, ws) else sh.params;
    sh.loop_depth += 1;
    defer sh.loop_depth -= 1;
    var st: u8 = 0;
    for (items) |it| {
        try strap.debug(sh, cmd);
        sh.setVar(c.name, it) catch |e| switch (e) {
            error.ReadOnly => return state.fatal(sh, 2, "{s}: is read only", .{c.name}),
            else => |other| return other,
        };
        st = runList(sh, c.body) catch |e| switch (try loopFlow(sh, e)) {
            .brk => return 0,
            .cont => continue,
        };
    }
    sh.status = st;
    return st;
}

/// `case`, with bash's `;&` (run the next arm's commands) and `;;&` (go on
/// testing the next arms' patterns).
fn runCase(sh: *Shell, c: parse.Case) anyerror!u8 {
    const word = try expand.expandString(sh, c.word);
    var st: u8 = 0;
    var k: usize = 0;
    while (k < c.arms.len) {
        var hit = false;
        for (c.arms[k].patterns) |pw| {
            const pat = try expand.expandPattern(sh, pw);
            if (fnmatch.match(pat, word, expand.caseFlags(sh))) {
                hit = true;
                break;
            }
        }
        if (!hit) {
            k += 1;
            continue;
        }
        while (true) {
            sh.lineno = c.arms[k].line;
            st = try runList(sh, c.arms[k].body);
            switch (c.arms[k].end) {
                .stop => {
                    sh.status = st;
                    return st;
                },
                .fall => {
                    if (k + 1 >= c.arms.len) {
                        sh.status = st;
                        return st;
                    }
                    k += 1;
                },
                .test_next => {
                    k += 1;
                    break;
                },
            }
        }
    }
    sh.status = st;
    return st;
}

/// Whether dash would run the nested-subshell reading of `(( ... ))`: its
/// first command is an assignment, or a plain name that resolves.
fn dashRuns(sh: *Shell, alt: *const parse.Command) bool {
    var c: *const parse.Command = alt;
    while (true) switch (c.body) {
        .subshell, .group => |l| {
            if (l.len == 0) return true;
            c = l[0].and_or.first.cmds[0];
        },
        .simple => |s| {
            if (s.words.len == 0) return true;
            // a first word with an expansion in it is arithmetic's (`(( $x + 1 ))`)
            const name = s.words[0].plain() orelse return false;
            const r = resolve(sh, name, false) catch return true;
            return r != .none;
        },
        else => return true,
    };
}

/// `(( expression ))`: status 0 when the value is not 0, 1 when it is, and 1
/// with a message for an error. Under the name "sh" the same text may be
/// two nested subshells (the `alt`), which dash makes of it, when its
/// first command exists.
fn runArithCmd(sh: *Shell, cmd: *const parse.Command, a: parse.ArithCmd) anyerror!u8 {
    sh.lineno = cmd.line;
    try strap.debug(sh, cmd);
    if (a.alt) |alt| if (dashRuns(sh, alt)) return runCompound(sh, alt);
    const text = try expand.arithParts(sh, a.parts);
    const v = (try expand.arithSoft(sh, text, "((")) orelse {
        sh.status = 1;
        return 1;
    };
    const st: u8 = if (v != 0) 0 else 1;
    sh.status = st;
    return st;
}

/// One section of a `for (( ; ; ))`: its value, null when it is empty, and
/// `error.ArithFailed` after a message.
fn forSection(sh: *Shell, parts: []const parse.Part) anyerror!?i64 {
    const text = try expand.arithParts(sh, parts);
    if (std.mem.trim(u8, text, " \t\n").len == 0) return null;
    return (try expand.arithSoft(sh, text, "((")) orelse error.ArithFailed;
}

fn sectionDebug(sh: *Shell, parts: []const parse.Part) anyerror!void {
    if (sh.ptraps[strap.DEBUG] == .default) return;
    const pr = @import("sh_print.zig");
    const body = std.mem.trim(u8, try pr.partsText(sh.g.arena, parts), " \t\n");
    try strap.debugText(sh, try std.mem.concat(sh.g.arena, u8, &.{ "((", body, "))" }));
}

fn runForArith(sh: *Shell, f: parse.ForArith, cmd: *const parse.Command) anyerror!u8 {
    sh.lineno = f.line;
    _ = cmd;
    try sectionDebug(sh, f.init);
    _ = forSection(sh, f.init) catch |e| switch (e) {
        error.ArithFailed => {
            sh.status = 1;
            return 1;
        },
        else => return e,
    };
    sh.loop_depth += 1;
    defer sh.loop_depth -= 1;
    var st: u8 = 0;
    while (true) {
        try sectionDebug(sh, f.cond);
        const c = forSection(sh, f.cond) catch |e| switch (e) {
            error.ArithFailed => {
                sh.status = 1;
                return 1;
            },
            else => return e,
        };
        if (c != null and c.? == 0) break;
        st = runList(sh, f.body) catch |e| switch (try loopFlow(sh, e)) {
            .brk => return 0,
            .cont => st,
        };
        try sectionDebug(sh, f.step);
        _ = forSection(sh, f.step) catch |e| switch (e) {
            error.ArithFailed => {
                sh.status = 1;
                return 1;
            },
            else => return e,
        };
    }
    sh.status = st;
    return st;
}

/// A pipeline under `time`: it runs, and the time it took goes to standard
/// error as bash prints it (real time as measured; the user and system times
/// are 0: the shell has no way to ask for what a program it started used).
fn runTimed(sh: *Shell, pl: parse.Pipeline) anyerror!u8 {
    const io = sh.g.io;
    const start = Io.Clock.awake.now(io);
    const st = if (pl.cmds.len == 1) try runCommand(sh, pl.cmds[0]) else try runStages(sh, pl);
    const took = start.durationTo(Io.Clock.awake.now(io)).nanoseconds;
    const ns: u64 = if (took < 0) 0 else @intCast(took);
    sh.g.flushAll();
    const w = sh.writer(2);
    const fmt: []const u8 = if (pl.time_posix) "real %2R\nuser %2U\nsys %2S" else if (sh.getVar("TIMEFORMAT")) |f| f else "\nreal\t%3lR\nuser\t%3lU\nsys\t%3lS";
    if (fmt.len > 0) {
        writeTime(w, fmt, ns) catch {};
        w.writeByte('\n') catch {};
        sh.g.flushAll();
    }
    return st;
}

/// bash's TIMEFORMAT: `%R`, `%U`, `%S` (real, user, system seconds) with an
/// optional precision 0 to 3 (default 3) and `l` for minutes and seconds,
/// `%P` the CPU percentage, `%%`.
fn writeTime(w: *Io.Writer, fmt: []const u8, real_ns: u64) Io.Writer.Error!void {
    var i: usize = 0;
    while (i < fmt.len) : (i += 1) {
        if (fmt[i] != '%' or i + 1 >= fmt.len) {
            try w.writeByte(fmt[i]);
            continue;
        }
        i += 1;
        var prec: u32 = 3;
        if (std.ascii.isDigit(fmt[i])) {
            prec = @min(3, fmt[i] - '0');
            i += 1;
            if (i >= fmt.len) break;
        }
        var long = false;
        if (fmt[i] == 'l') {
            long = true;
            i += 1;
            if (i >= fmt.len) break;
        }
        const c = fmt[i];
        if (c == '%') {
            try w.writeByte('%');
            continue;
        }
        if (c == 'P') {
            try w.writeAll("0.00");
            continue;
        }
        if (c != 'R' and c != 'U' and c != 'S') {
            try w.writeByte('%');
            try w.writeByte(c);
            continue;
        }
        const ns: u64 = if (c == 'R') real_ns else 0;
        const ms: u64 = ns / 1_000_000;
        var secs = ms / 1000;
        const frac = ms % 1000;
        if (long) {
            const mins = secs / 60;
            secs %= 60;
            try w.print("{d}m{d}", .{ mins, secs });
        } else try w.print("{d}", .{secs});
        if (prec > 0) {
            var buf: [3]u8 = undefined;
            _ = std.fmt.bufPrint(&buf, "{d:0>3}", .{frac}) catch {};
            try w.writeByte('.');
            try w.writeAll(buf[0..prec]);
        }
        if (long) try w.writeByte('s');
    }
}

/// How deep functions may call each other: as dash's limit, so that a
/// script that recurses without end ends with a message and not with a
/// crash of the stack.
const max_depth = 1000;

pub fn callFunction(sh: *Shell, body: *const parse.Command, args: []const []const u8) anyerror!u8 {
    if (sh.in_function >= max_depth) return state.fatal(sh, 2, "Maximum function recursion depth ({d}) reached", .{max_depth});
    const saved_params = sh.params;
    const saved_depth = sh.loop_depth;
    const saved_locals = sh.locals;
    var frame: state.LocalFrame = .{ .prev = saved_locals };
    sh.params = args;
    sh.loop_depth = 0;
    sh.locals = &frame;
    sh.in_function += 1;
    // the call stack that FUNCNAME, BASH_SOURCE and BASH_LINENO show
    const saved_frames = sh.frames;
    var call: state.Frame = .{
        .name = sh.call_name,
        .is_func = true,
        .src = sh.g.func_src.get(body) orelse sh.name0,
        .call_line = sh.lineno,
        .prev = sh.frames,
    };
    const saved_ptraps = strap.enterFunction(sh, sh.call_name);
    sh.call_name = "";
    sh.frames = &call;
    defer {
        strap.leaveFunction(sh, saved_ptraps);
        sh.frames = saved_frames;
        sh.in_function -= 1;
        sh.restoreLocals(&frame);
        sh.locals = saved_locals;
        sh.loop_depth = saved_depth;
        sh.params = saved_params;
    }
    try strap.debugEntry(sh);
    const st = runCommand(sh, body) catch |e| switch (e) {
        error.Return => sh.status,
        else => return e,
    };
    sh.status = st;
    const trap_st = sh.ret_status orelse st;
    sh.ret_status = null;
    try strap.runReturn(sh, trap_st, true);
    return st;
}

// ---------------------------------------------------------------------
// simple commands

const Temp = struct { name: []const u8, old: ?state.Entry };

fn applyAssign(sh: *Shell, a: parse.Assign, temps: ?*std.ArrayList(Temp)) anyerror!void {
    if (a.line != 0) sh.lineno = a.line;
    const is_literal = a.value.parts.len == 1 and a.value.parts[0] == .array;
    if (a.index != null or is_literal) {
        if (temps != null) return state.notYet(sh, "an array element or literal assigned before a command");
        if (is_literal) return vars.assignLiteral(sh, a.name, a.value.parts[0].array, a.append, .auto);
        return vars.assignTree(sh, a.name, a.index, try expand.expandString(sh, a.value), a.append);
    }
    if (temps == null) if (sh.varEntry(a.name)) |e| if (e.v.arr != null or e.v.integer or e.v.lower or e.v.upper) {
        return vars.assignTree(sh, a.name, null, try expand.expandString(sh, a.value), a.append);
    };
    var v = try expand.expandString(sh, a.value);
    if (a.append) v = try std.mem.concat(sh.g.arena, u8, &.{ sh.getVar(a.name) orelse "", v });
    if (temps) |t| {
        // an array that is hidden for the command must never be changed in place
        if (sh.varEntry(a.name)) |e| if (e.v.arr) |ar| {
            ar.owner = null;
        };
        try t.append(sh.g.arena, .{ .name = a.name, .old = sh.varEntry(a.name) });
    }
    sh.setVar(a.name, v) catch |e| switch (e) {
        error.ReadOnly => {
            if (sh.bash) return state.abortLine(sh, 1, "{s}: readonly variable", .{a.name});
            return state.fatal(sh, 2, "{s}: is read only", .{a.name});
        },
        else => |other| return other,
    };
    if (temps != null) try sh.setExport(a.name, true);
}

fn restoreTemps(sh: *Shell, temps: []const Temp) void {
    var i = temps.len;
    while (i > 0) {
        i -= 1;
        const t = temps[i];
        sh.restoreEntry(t.name, t.old);
    }
}

fn trace(sh: *Shell, assigns: []const parse.Assign, argv: []const []const u8) void {
    if (!sh.opts.get(.xtrace)) return;
    const w = sh.writer(2);
    w.writeAll(sh.getVar("PS4") orelse "+ ") catch return;
    var first = true;
    for (assigns) |a| {
        if (!first) w.writeByte(' ') catch return;
        first = false;
        const v = sh.getVar(a.name) orelse "";
        w.print("{s}={s}", .{ a.name, v }) catch return;
    }
    for (argv) |a| {
        if (!first) w.writeByte(' ') catch return;
        first = false;
        w.writeAll(a) catch return;
    }
    w.writeByte('\n') catch {};
}

/// `$_`: the last argument of the command that ran last (bash), and not an exported variable.
fn setUnderscore(sh: *Shell, v: []const u8) void {
    if (sh.varEntry("_")) |e| if (e.v.exported) {
        sh.setExport("_", false) catch {};
    };
    sh.setVar("_", v) catch {};
}

fn runSimple(sh: *Shell, cmd: *const parse.Command, s: parse.Simple, saved: *Saved) anyerror!u8 {
    const bg = sh.bg_spawn;
    sh.bg_spawn = false;
    sh.lineno = cmd.line;
    sh.cmdsub_status = null;
    sh.last_was_func = false;
    try strap.debug(sh, cmd);
    const argv = try expand.expandCommand(sh, s.words);
    // `$_` is the last argument of the command, set when the command has ended
    defer if (sh.bash) setUnderscore(sh, if (argv.len > 0) argv[argv.len - 1] else "");
    if (argv.len == 0) {
        // the redirections first, as dash does: a message of an assignment
        // (a read-only variable) goes where `2>/dev/null` sends it; bash assigns
        // first, and its message stays on the shell's own standard error
        if (sh.bash) {
            for (s.assigns) |a| try applyAssign(sh, a, null);
            if (try redirect(sh, cmd.redirs, saved)) |st| return st;
            trace(sh, s.assigns, &.{});
            sh.status = sh.cmdsub_status orelse 0;
            return sh.status;
        }
        if (try redirect(sh, cmd.redirs, saved)) |st| return st;
        for (s.assigns) |a| try applyAssign(sh, a, null);
        trace(sh, s.assigns, &.{});
        sh.status = sh.cmdsub_status orelse 0;
        return sh.status;
    }
    sh.lineno = cmd.line;
    const name = argv[0];
    const is_special = if (bi.findFor(sh, name)) |d| d.special else false;
    var temps: std.ArrayList(Temp) = .empty;
    defer restoreTemps(sh, temps.items);
    for (s.assigns) |a| try applyAssign(sh, a, if (is_special) null else &temps);
    // looked up after the assignments: `PATH=dir cmd` finds cmd in dir
    const res = try resolve(sh, name, false);
    trace(sh, s.assigns, argv);
    if (is_special and std.mem.eql(u8, name, "exec") and argv.len == 1) {
        saved.keep = true;
        sh.g.keep_ps = true;
    }
    if (try redirect(sh, cmd.redirs, saved)) |st| {
        if (is_special and !sh.bash) {
            // a failed redirection of a special built-in ends a non-interactive dash (bash does not, outside posix mode)
            sh.exit_status = st;
            return error.Exit;
        }
        return st;
    }
    sh.lineno = cmd.line;
    const st = try dispatch(sh, res, argv, bg);
    sh.status = st;
    return st;
}

/// Runs a resolved command with its arguments (the redirections are in
/// place already).
pub fn dispatch(sh: *Shell, res: Resolved, argv: []const []const u8, bg: bool) anyerror!u8 {
    // a program (not a built-in or an applet, which open the name themselves)
    // gets the NUL device where the script said /dev/null
    const args = if (res == .program) try winArgs(sh, argv) else argv;
    switch (res) {
        .special, .builtin => |d| {
            const st = d.run(sh, args[1..], args[0]) catch |err| switch (err) {
                error.WriteFailed => blk: {
                    sh.say("{s}: I/O error", .{args[0]});
                    break :blk 1;
                },
                else => return err,
            };
            sh.g.flushAll();
            if (!sh.checkClosed() and st == 0) {
                sh.say("{s}: I/O error", .{args[0]});
                return 1;
            }
            return st;
        },
        .func => |f| {
            sh.last_was_func = true;
            sh.call_name = args[0];
            return callFunction(sh, f, args[1..]);
        },
        .applet => |e| return runApplet(sh, e, args),
        .program => |p| return runProgram(sh, p, args, bg),
        .none => {
            notFound(sh, argv[0]);
            return 127;
        },
    }
}

/// On Windows the operand `/dev/null` of a program is the NUL device (the
/// built-ins and applets know the name and open the device themselves).
fn winArgs(sh: *Shell, argv: []const []const u8) Allocator.Error![]const []const u8 {
    if (!win) return argv;
    var out = try sh.g.arena.dupe([]const u8, argv);
    for (out, 0..) |a, i| if (i > 0 and std.mem.eql(u8, a, "/dev/null")) {
        out[i] = "NUL";
    };
    return out;
}

pub fn makeCtx(sh: *Shell, name: []const u8, env: *const std.process.Environ.Map) applet.Ctx {
    return .{
        .io = sh.g.io,
        .arena = sh.g.arena,
        .env = env,
        .name = name,
        .in = sh.reader(0),
        .out = sh.writer(1),
        .err = sh.writer(2),
        .cwd = sh.cwd.dir,
        .table = sh.g.ctx.table,
        .self = sh.g.ctx.self,
    };
}

/// Applets that run other commands (through exec.runCommand), which would
/// start a program on the process's own streams: here they get a table
/// that has the shell's way of starting a program for each command word.
const launchers = [_][]const u8{ "env", "timeout", "xargs", "find", "nice", "nohup" };

/// The shell that runs the applet that is running (for `programEntry`).
var active_shell: ?*Shell = null;

/// A program started by an applet of `launchers`: the shell starts it, on
/// the applet's environment, directory and streams (a pipeline's buffers
/// included). The name is `ctx.name`.
fn programEntry(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const sh = active_shell orelse return 127;
    const arena = ctx.arena;
    var av = try arena.alloc([]const u8, args.len + 1);
    av[0] = ctx.name;
    @memcpy(av[1..], args);
    const found: ?[]const u8 = if (hasSlash(ctx.name)) blk: {
        if (!win) break :blk ctx.name;
        // `env t/prog` is t/prog.exe, as the shell's own `t/prog`
        const p = try winpath.drivePath(arena, ctx.name);
        if (isRegular(sh, p)) break :blk p;
        break :blk (try winWithExt(sh, p)) orelse p;
    } else try findInPath(sh, ctx.name);
    const path = found orelse {
        if (sh.bash) {
            notFound(sh, ctx.name);
        } else ctx.warn("{s}: not found", .{ctx.name});
        return 127;
    };
    const saved_cache = sh.env_cache;
    const saved_dir = sh.cwd.dir;
    sh.env_cache = @constCast(ctx.env);
    sh.cwd.dir = ctx.cwd;
    defer {
        sh.env_cache = saved_cache;
        sh.cwd.dir = saved_dir;
    }
    ctx.out.flush() catch {};
    ctx.err.flush() catch {};
    return runProgram(sh, path, av, false);
}

fn isLauncher(name: []const u8) bool {
    for (launchers) |l| if (std.mem.eql(u8, l, name)) return true;
    return false;
}

/// The table of the context plus a `programEntry` for each word of `argv`
/// that could name a program.
fn extendedTable(sh: *Shell, argv: []const []const u8) Allocator.Error![]const applet.Entry {
    const base = sh.g.ctx.table;
    var out: std.ArrayList(applet.Entry) = .empty;
    try out.appendSlice(sh.g.arena, base);
    for (argv[1..]) |w| {
        if (w.len == 0 or w[0] == '-' or std.mem.indexOfScalar(u8, w, '=') != null) continue;
        if (sh.g.ctx.find(w) != null) continue;
        try out.append(sh.g.arena, .{ .name = w, .run = &programEntry });
    }
    return out.items;
}

fn runApplet(sh: *Shell, e: applet.Entry, argv0: []const []const u8) anyerror!u8 {
    // Windows: the applets that take file names only get a drive path as one
    // (`cp /c/a x`, `ls /c/Users`); the others (echo, grep, sed ...) never do
    const argv = if (win) blk: {
        const rest = try winpath.appletArgs(sh.g.arena, applet.toolName(argv0[0]), argv0[1..]);
        if (rest.ptr == argv0[1..].ptr) break :blk argv0;
        const all = try sh.g.arena.alloc([]const u8, rest.len + 1);
        all[0] = argv0[0];
        @memcpy(all[1..], rest);
        break :blk @as([]const []const u8, all);
    } else argv0;
    const env = try sh.envMap();
    var ctx = makeCtx(sh, argv[0], env);
    const saved_active = active_shell;
    if (isLauncher(applet.toolName(argv[0]))) {
        ctx.table = try extendedTable(sh, argv);
        active_shell = sh;
    }
    defer active_shell = saved_active;
    // an applet's memory lives as long as its run: its own arena, freed here
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    ctx.arena = scratch.allocator();
    const st: u8 = e.run(&ctx, argv[1..]) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.WriteFailed => blk: {
            sh.say("{s}: write error", .{argv[0]});
            break :blk 1;
        },
        else => blk: {
            sh.writer(2).print("{s}: {s}\n", .{ argv[0], applet.errText(err) }) catch {};
            break :blk 1;
        },
    };
    sh.g.flushAll();
    if (!sh.checkClosed() and st == 0) {
        sh.say("{s}: write error", .{argv[0]});
        return 1;
    }
    return st;
}

// ---------------------------------------------------------------------
// finding commands

pub const Resolved = union(enum) {
    special: *const bi.Def,
    builtin: *const bi.Def,
    func: *const parse.Command,
    applet: applet.Entry,
    program: []const u8,
    none,
};

fn isSep(c: u8) bool {
    return c == '/' or (win and c == '\\');
}

pub fn hasSlash(name: []const u8) bool {
    for (name) |c| if (isSep(c)) return true;
    return false;
}

pub fn resolve(sh: *Shell, name0: []const u8, skip_funcs: bool) anyerror!Resolved {
    if (name0.len == 0) return .none;
    // Windows: a command named by a drive path (`/c/Windows/x.exe`) runs
    const name = if (win and hasSlash(name0)) try winpath.drivePath(sh.g.arena, name0) else name0;
    if (hasSlash(name)) {
        if (sh.cwd.dir.statFile(sh.g.io, name, .{})) |_| {
            return .{ .program = name };
        } else |_| {}
        if (win) if (try winWithExt(sh, name)) |cand| return .{ .program = cand };
        // Windows: `/usr/bin/find`, `/bin/sh` are the applets (applet.binName), when
        // the drive has no such file
        if (win) if (applet.binName(name0)) |_| if (sh.g.ctx.find(name0)) |e| return .{ .applet = e };
        return .none;
    }
    if (bi.findFor(sh, name)) |d| if (d.special) return .{ .special = d };
    if (!skip_funcs) if (sh.findFunc(name)) |f| return .{ .func = f };
    if (bi.findFor(sh, name)) |d| return .{ .builtin = d };
    if (sh.g.ctx.find(name)) |e| return .{ .applet = e };
    if (try findInPath(sh, name)) |p| return .{ .program = p };
    return .none;
}

/// Windows: `name` (a path) with the first extension of PATHEXT that makes it a
/// file (`t/prog` is `t/prog.exe`): written with `/` and the extension in lower
/// case, as busybox for Windows shows it (`command -v 't\prog'` says `t/prog.exe`).
pub fn winWithExt(sh: *Shell, name: []const u8) Allocator.Error!?[]const u8 {
    var ex = std.mem.tokenizeScalar(u8, pathExts(sh), ';');
    while (ex.next()) |x| {
        const cand = try std.mem.concat(sh.g.arena, u8, &.{ name, try std.ascii.allocLowerString(sh.g.arena, x) });
        if (isRegular(sh, cand)) {
            std.mem.replaceScalar(u8, cand, '\\', '/');
            return cand;
        }
    }
    return null;
}

fn pathExts(sh: *Shell) []const u8 {
    return sh.getVar("PATHEXT") orelse ".COM;.EXE;.BAT;.CMD";
}

/// Whether the name ends in an extension of PATHEXT (compared without case).
fn hasPathExt(sh: *Shell, path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    if (ext.len == 0) return false;
    var it = std.mem.tokenizeScalar(u8, pathExts(sh), ';');
    while (it.next()) |e| if (std.ascii.eqlIgnoreCase(e, ext)) return true;
    return false;
}

/// Windows: a regular file that starts with "#!" (the shell runs it through
/// its interpreter, so it needs no extension).
fn isShebangFile(sh: *Shell, path: []const u8) bool {
    if (!isRegular(sh, path)) return false;
    const f = sh.cwd.dir.openFile(sh.g.io, path, .{}) catch return false;
    defer f.close(sh.g.io);
    var buf: [2]u8 = undefined;
    const n = f.readPositionalAll(sh.g.io, &buf, 0) catch return false;
    return n == 2 and std.mem.eql(u8, &buf, "#!");
}

pub fn isExecFile(sh: *Shell, path: []const u8) bool {
    const st = sh.cwd.dir.statFile(sh.g.io, path, .{}) catch return false;
    if (st.kind != .file) return false;
    if (win) return true;
    fsmode.access(sh.g.io, sh.cwd.dir, path, .{ .execute = true }) catch return false;
    return true;
}

fn isRegular(sh: *Shell, path: []const u8) bool {
    const st = sh.cwd.dir.statFile(sh.g.io, path, .{}) catch return false;
    return st.kind == .file;
}

/// The first executable file `name` along PATH (a regular file that is not
/// executable is returned too when nothing better is found, so that the
/// caller says "Permission denied").
pub fn findInPath(sh: *Shell, name: []const u8) Allocator.Error!?[]const u8 {
    const path = sh.getVar("PATH") orelse return null;
    const arena = sh.g.arena;
    var fallback: ?[]const u8 = null;
    var it = std.mem.splitScalar(u8, path, if (win) ';' else ':');
    while (it.next()) |d0| {
        const d = pathEntry(d0);
        // an empty entry is the working directory, and the name as it is
        var base: []const u8 = name;
        if (d.len > 0) {
            const joined = if (isSep(d[d.len - 1])) try std.mem.concat(arena, u8, &.{ d, name }) else try std.mem.concat(arena, u8, &.{ d, "/", name });
            // Windows: the path is written with `/` (PATH's entries have `\`), as busybox
            // for Windows does: `command -v`, `type` and a script's $0 show it, and what
            // they show reaches a shell again (a Makefile's recipe), where `\` quotes
            if (win) std.mem.replaceScalar(u8, joined, '\\', '/');
            base = joined;
        }
        if (win) {
            if (try winInDir(sh, base, name)) |p| return p;
            continue;
        }
        if (isExecFile(sh, base)) return base;
        if (fallback == null and isRegular(sh, base)) fallback = base;
    }
    return fallback;
}

/// Windows: a PATH entry may be written in double quotes (`"C:\Program Files\x"`);
/// the quotes are not part of the name. Elsewhere the entry as it is.
pub fn pathEntry(d: []const u8) []const u8 {
    if (win and d.len >= 2 and d[0] == '"' and d[d.len - 1] == '"') return d[1 .. d.len - 1];
    return d;
}

/// Windows: the program `name` makes in one directory of PATH (`base` is the directory
/// and the name): the name itself when it has an extension of PATHEXT, else the name
/// with each extension in turn, else a script that starts with "#!" (its name needs
/// no extension, and it comes after the names that have one).
pub fn winInDir(sh: *Shell, base: []const u8, name: []const u8) Allocator.Error!?[]const u8 {
    const arena = sh.g.arena;
    const ext = std.fs.path.extension(name);
    var listed = false;
    var ex = std.mem.tokenizeScalar(u8, pathExts(sh), ';');
    while (ex.next()) |e| if (std.ascii.eqlIgnoreCase(e, ext)) {
        listed = true;
    };
    if (listed and isRegular(sh, base)) return base;
    var ex2 = std.mem.tokenizeScalar(u8, pathExts(sh), ';');
    while (ex2.next()) |e| {
        // the added extension in lower case (`cmd` is `C:/Windows/System32/cmd.exe`)
        const cand = try std.mem.concat(arena, u8, &.{ base, try std.ascii.allocLowerString(arena, e) });
        if (isRegular(sh, cand)) return cand;
    }
    if (!listed and isShebangFile(sh, base)) return base;
    return null;
}

// ---------------------------------------------------------------------
// programs and scripts

const Class = enum { missing, denied, dir, binary, script, shebang };

fn classify(sh: *Shell, path: []const u8, head: *[256]u8, n: *usize) Class {
    const io = sh.g.io;
    const st = sh.cwd.dir.statFile(io, path, .{}) catch return .missing;
    if (st.kind == .directory) return .dir;
    if (!win) sh.cwd.dir.access(io, path, .{ .execute = true }) catch return .denied;
    // Windows: a name with an extension of PATHEXT (.exe, .cmd, .bat ...) is
    // the system's to start, whatever its first bytes are
    if (win and hasPathExt(sh, path)) return .binary;
    const f = sh.cwd.dir.openFile(io, path, .{}) catch return .denied;
    defer f.close(io);
    var buf: [64]u8 = undefined;
    var r = f.readerStreaming(io, &buf);
    n.* = r.interface.readSliceShort(head) catch 0;
    const h = head[0..n.*];
    if (std.mem.startsWith(u8, h, "#!")) return .shebang;
    if (std.mem.startsWith(u8, h, "\x7fELF") or std.mem.startsWith(u8, h, "MZ") or
        (h.len >= 4 and (std.mem.readInt(u32, h[0..4], .big) == 0xcafebabe or
            std.mem.readInt(u32, h[0..4], .big) == 0xfeedface or std.mem.readInt(u32, h[0..4], .big) == 0xfeedfacf or
            std.mem.readInt(u32, h[0..4], .little) == 0xfeedface or std.mem.readInt(u32, h[0..4], .little) == 0xfeedfacf)))
        return .binary;
    if (std.mem.indexOfScalar(u8, h, 0) == null and h.len > 0) return .script;
    return .binary;
}

fn isShName(interp: []const u8) bool {
    const base = applet.toolName(interp);
    for ([_][]const u8{ "sh", "bash", "dash", "ash" }) |n| if (std.mem.eql(u8, base, n)) return true;
    return false;
}

/// A script run by this shell on a fresh state: only the exported
/// variables, no functions, `$0` is `path`.
fn runShellScript(sh: *Shell, path: []const u8, args: []const []const u8, opt: ?[]const u8) anyerror!u8 {
    const arena = sh.g.arena;
    const as_bash = sh.script_bash;
    sh.script_bash = false;
    const text = try state.scriptText(arena, sh.cwd.dir.readFileAlloc(sh.g.io, path, arena, .unlimited) catch |e| {
        sh.say("{s}: {s}", .{ path, applet.errText(e) });
        return 126;
    });
    const env = try sh.envMap();
    sh.cwd.refs += 1;
    const fresh = try state.newWith(sh.g, path, env, sh.cwd);
    defer fresh.release();
    fresh.fds = sh.fds;
    fresh.bash = as_bash;
    fresh.strict = fresh.strict and !as_bash;
    fresh.base_src = path;
    fresh.cur_src = path;
    if (as_bash) try state.setBashVars(fresh, sh.getVar("BASH") orelse (findInPath(sh, "bash") catch null) orelse "/bin/bash");
    if (as_bash) try @import("sh_misc.zig").importFunctions(fresh);
    fresh.params = if (args.len > 0) try arena.dupe([]const u8, args) else &.{};
    if (opt) |o| if (o.len > 1 and (o[0] == '-' or o[0] == '+')) {
        for (o[1..]) |c| if (state.fromLetter(c)) |op| fresh.opts.set(op, o[0] == '-');
    };
    var p = parse.Parser.initString(arena, text, 1);
    p.bash = as_bash;
    p.strict = fresh.strict;
    return finish(fresh, runStream(fresh, &p, false));
}

/// A shell script that is a command: a process of its own, this program
/// started again as `sh [OPT] PATH ARG...` (`ctx.self`), so that `script &`
/// does not wait for it, `exec script` and signals mean what they mean for
/// a program, and no /bin/sh of the host runs it. R starts its workers as
/// `Rscript ... &`, and Rscript is such a script: run inside this process,
/// the shell came back only when the worker had ended (container run of
/// 2026-12-20: "Cluster setup failed"). Without `ctx.self` (the tests, on
/// buffers) the script runs inside this process on a fresh state.
fn runScriptFile(sh: *Shell, path: []const u8, argv: []const []const u8, opt: ?[]const u8, bg: bool) anyerror!u8 {
    const self = sh.g.ctx.self orelse return runShellScript(sh, path, argv[1..], opt);
    if (self.len == 0) return runShellScript(sh, path, argv[1..], opt);
    var av: std.ArrayList([]const u8) = .empty;
    try av.appendSlice(sh.g.arena, self);
    try av.append(sh.g.arena, if (sh.script_bash) "bash" else "sh");
    sh.script_bash = false;
    if (opt) |o| try av.append(sh.g.arena, o);
    try av.append(sh.g.arena, path);
    try av.appendSlice(sh.g.arena, argv[1..]);
    return spawnProgram(sh, self[0], av.items, bg);
}

fn runProgram(sh: *Shell, path: []const u8, argv: []const []const u8, bg: bool) anyerror!u8 {
    var head: [256]u8 = undefined;
    var n: usize = 0;
    switch (classify(sh, path, &head, &n)) {
        .missing => {
            notFound(sh, argv[0]);
            return 127;
        },
        .denied => {
            sh.say("{s}: Permission denied", .{argv[0]});
            return 126;
        },
        .dir => {
            // dash says Permission denied for a directory too; bash names it
            sh.say("{s}: {s}", .{ argv[0], if (sh.bash) "Is a directory" else "Permission denied" });
            return 126;
        },
        .script => {
            sh.script_bash = sh.bash;
            return runScriptFile(sh, path, argv, null, bg);
        },
        .shebang => {
            const h = head[0..n];
            const eol = std.mem.indexOfScalar(u8, h, '\n') orelse h.len;
            const line = std.mem.trim(u8, h[2..eol], " \t\r");
            const sp = std.mem.indexOfAny(u8, line, " \t") orelse line.len;
            var interp = line[0..sp];
            var optarg = std.mem.trim(u8, line[sp..], " \t");
            // `#!/usr/bin/env bash` (or `env -S bash -e`) names the shell it finds
            if (std.mem.eql(u8, applet.toolName(interp), "env")) {
                var rest = optarg;
                while (rest.len > 0 and rest[0] == '-') {
                    const e = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
                    rest = std.mem.trimStart(u8, rest[e..], " \t");
                }
                const e = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
                if (e > 0 and isShName(rest[0..e])) {
                    interp = rest[0..e];
                    optarg = std.mem.trim(u8, rest[e..], " \t");
                }
            }
            if (isShName(interp)) {
                sh.script_bash = state.isBashName(interp);
                return runScriptFile(sh, path, argv, if (optarg.len > 0) optarg else null, bg);
            }
            if (win) {
                // the interpreter is a command of its own: found along PATH (or an applet)
                var av: std.ArrayList([]const u8) = .empty;
                try av.append(sh.g.arena, applet.toolName(interp));
                if (optarg.len > 0) try av.append(sh.g.arena, optarg);
                try av.append(sh.g.arena, path);
                try av.appendSlice(sh.g.arena, argv[1..]);
                const r = try resolve(sh, av.items[0], true);
                return dispatch(sh, r, av.items, bg);
            }
            return spawnProgram(sh, path, argv, bg);
        },
        .binary => return spawnProgram(sh, path, try nativeArgs(sh, path, argv), bg),
    }
}

/// Windows: the arguments of a native program (one that is not this program)
/// as MSYS2's runtime would hand them over: drive paths turned into `C:/...`
/// where winpath.zig says, and nothing when `MSYS_NO_PATHCONV` is set or
/// `MSYS2_ARG_CONV_EXCL` excludes the argument. The name (argv[0]) stays.
fn nativeArgs(sh: *Shell, path: []const u8, argv: []const []const u8) anyerror![]const []const u8 {
    if (!win) return argv;
    if (sh.g.ctx.self) |self| if (self.len > 0 and sameFile(self[0], path)) return argv;
    // the program's own name, when it is a path, is written the way Windows writes
    // one, `C:\Windows\System32\cmd.exe` (cmd.exe reads its command line from there:
    // it answers `C:/Windows/System32/cmd.exe /c echo` with a syntax error)
    var out: ?[][]const u8 = null;
    if (hasSlash(argv[0])) {
        const c = try sh.g.arena.dupe(u8, try winpath.drivePath(sh.g.arena, argv[0]));
        std.mem.replaceScalar(u8, c, '/', '\\');
        out = try sh.g.arena.dupe([]const u8, argv);
        out.?[0] = c;
    }
    if (argv.len < 2) return out orelse argv;
    const env = try sh.envMap();
    if (env.get("MSYS_NO_PATHCONV") != null) return out orelse argv;
    const excl = env.get("MSYS2_ARG_CONV_EXCL");
    for (argv[1..], 1..) |a, i| {
        if (excl) |e| if (winpath.excluded(a, e)) continue;
        const c = try winpath.nativeArg(sh.g.arena, a);
        if (c.ptr == a.ptr) continue;
        if (out == null) out = try sh.g.arena.dupe([]const u8, argv);
        out.?[i] = c;
    }
    return out orelse argv;
}

/// Whether two spellings of a path (`\` or `/`, any case) are the same text.
fn sameFile(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        const u = if (x == '\\') '/' else std.ascii.toLower(x);
        const v = if (y == '\\') '/' else std.ascii.toLower(y);
        if (u != v) return false;
    }
    return true;
}

const Plan = struct {
    mode: std.process.SpawnOptions.StdIo = .inherit,
    file: ?Io.File = null,
    path: ?[]const u8 = null,
    out: ?*state.OutBuf = null,
    /// This descriptor shares the temporary file of an earlier one.
    shares: bool = false,
    /// The writer of the context that gets what the program wrote (a
    /// standard descriptor that is not backed by a file).
    wr: ?*Io.Writer = null,
};

/// The file behind a context's writer, when it is a file's writer.
fn fileOfWriter(w: *Io.Writer) ?Io.File {
    if (w.vtable.drain != Io.File.Writer.initInterface(&.{}).vtable.drain) return null;
    const fw: *Io.File.Writer = @fieldParentPtr("interface", w);
    return fw.file;
}

fn fileOfReader(r: *Io.Reader) ?Io.File {
    if (r.vtable.stream != Io.File.Reader.initInterface(&.{}).vtable.stream) return null;
    const fr: *Io.File.Reader = @fieldParentPtr("interface", r);
    return fr.file;
}

const std_handle_ids = [3]u32{ 0xFFFFFFF6, 0xFFFFFFF5, 0xFFFFFFF4 }; // STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE

const win_k32 = if (win) struct {
    extern "kernel32" fn SetStdHandle(id: u32, h: std.os.windows.HANDLE) callconv(.winapi) i32;
    extern "kernel32" fn DuplicateHandle(from_process: std.os.windows.HANDLE, h: std.os.windows.HANDLE, to_process: std.os.windows.HANDLE, to: *std.os.windows.HANDLE, access: u32, inherit: i32, options: u32) callconv(.winapi) i32;
} else struct {};

/// Windows: the child's standard descriptor `i` is the process's own handle `f`
/// (a stream of the shell). std's `.file` opens a handle again by name, which a
/// pipe or a console does not allow, so a program would not start when R runs
/// the shell with pipes. The way std has to hand a handle over as it is, is
/// `.inherit`: the process's standard handle `i` is set to `f` for the spawn
/// (`2>&1` makes the standard error of a program the standard output's pipe)
/// and put back afterwards (`swapped`, see `unswap`).
fn winStd(swapped: *[3]?std.os.windows.HANDLE, i: usize, f: Io.File) std.process.SpawnOptions.StdIo {
    const own = switch (i) {
        0 => Io.File.stdin().handle,
        1 => Io.File.stdout().handle,
        else => Io.File.stderr().handle,
    };
    if (own == f.handle) return .inherit;
    if (win_k32.SetStdHandle(std_handle_ids[i], f.handle) == 0) return .{ .file = f };
    swapped[i] = own;
    return .inherit;
}

/// Windows: a file of the shell's (a redirection's, a temporary one's) for
/// the program's standard descriptor `i`, as a new inheritable handle on
/// the same file object, which winStd hands over as it is (`dups` keeps it
/// for closing after the spawn). std's `.file` opens the file again: a new
/// file object, its own position at 0, one for each descriptor, so with
/// `prog > f 2>&1` the program's standard output and error wrote over
/// each other (R CMD INSTALL's log for install.packages(Ncpus > 1) lost
/// its first lines and rzig build's own, build 20's VM run). One file
/// object shares one position, as a duplicated descriptor does on unix.
fn winFile(swapped: *[3]?std.os.windows.HANDLE, dups: *[3]?std.os.windows.HANDLE, i: usize, f: Io.File) std.process.SpawnOptions.StdIo {
    const w = std.os.windows;
    var dup: w.HANDLE = undefined;
    // 2: DUPLICATE_SAME_ACCESS
    if (win_k32.DuplicateHandle(w.current_process, f.handle, w.current_process, &dup, 0, 1, 2) == 0) return .{ .file = f };
    dups[i] = dup;
    return winStd(swapped, i, .{ .handle = dup, .flags = f.flags });
}

fn unswap(swapped: *const [3]?std.os.windows.HANDLE) void {
    for (swapped, 0..) |h, i| if (h) |old| {
        _ = win_k32.SetStdHandle(std_handle_ids[i], old);
    };
}

fn tmpDir(sh: *Shell) []const u8 {
    if (sh.getVar("TMPDIR")) |d| if (d.len > 0) return d;
    if (win) {
        if (sh.getVar("TEMP")) |d| if (d.len > 0) return d;
        if (sh.getVar("TMP")) |d| if (d.len > 0) return d;
        return "C:\\Windows\\Temp";
    }
    return "/tmp";
}

pub const Tmp = struct { file: Io.File, path: []const u8 };

/// A new empty file in the temporary directory (TMPDIR, else the system's;
/// a relative TMPDIR is relative to the shell's directory).
pub fn makeTemp(sh: *Shell) anyerror!Tmp {
    const fallback: []const u8 = if (win) "C:\\Windows\\Temp" else "/tmp";
    const dirs = [_][]const u8{ tmpDir(sh), fallback };
    var last: anyerror = error.PathAlreadyExists;
    for (dirs) |dir| {
        var attempt: u32 = 0;
        while (attempt < 20) : (attempt += 1) {
            var rnd: [8]u8 = undefined;
            sh.g.io.random(&rnd);
            sh.g.tmp_count += 1;
            const name = try std.fmt.allocPrint(sh.g.arena, "rzsh_{d}_{d}_{x}.tmp", .{ sh.g.pid, sh.g.tmp_count, std.mem.readInt(u64, &rnd, .little) });
            // the word a script sees is written with "/" on Windows, as `$PWD` is
            const path = try fsmode.joinPath(sh.g.arena, try state.slashes(sh.g.arena, dir), name);
            const f = sh.cwd.dir.createFile(sh.g.io, path, .{ .read = true, .exclusive = true }) catch |e| {
                last = e;
                if (e == error.PathAlreadyExists) continue;
                break;
            };
            return .{ .file = f, .path = path };
        }
    }
    return last;
}

/// Puts the file's own position back to the start: a positional write may
/// leave it at the end (Windows does), and the program reads from there.
fn rewind(io: Io, file: Io.File) void {
    var w = file.writerStreaming(io, &.{});
    w.seekToUnbuffered(0) catch {};
}

fn spawnProgram(sh: *Shell, path: []const u8, argv: []const []const u8, bg: bool) anyerror!u8 {
    const io = sh.g.io;
    const arena = sh.g.arena;
    const g = sh.g;
    // the standard descriptors of the program
    var plans: [3]Plan = .{ .{}, .{}, .{} };
    var tmps: std.ArrayList(Tmp) = .empty;
    defer for (tmps.items) |t| {
        t.file.close(io);
        sh.cwd.dir.deleteFile(io, t.path) catch {};
    };
    var any_buffer = false;
    var swapped: [3]?std.os.windows.HANDLE = .{ null, null, null };
    defer if (win) unswap(&swapped);
    for (0..3) |i| {
        switch (sh.fds[i]) {
            .base => |n| {
                // the context's streams are the process's own at the top; in a
                // shell run by another applet (a pipeline stage's `sh -c`) they
                // may be buffers: then a temporary file stands in for them
                const ctx = g.ctx;
                const back: ?Io.File = if (n == 0) fileOfReader(ctx.in) else fileOfWriter(if (n == 1) ctx.out else ctx.err);
                if (back) |f| {
                    // Windows: the process's own standard handle is inherited as it is (std's
                    // `.file` opens the handle again by name, which a pipe or a console
                    // does not allow: every program of an R session would fail to start)
                    plans[i].mode = if (win) winStd(&swapped, i, f) else .{ .file = f };
                } else if (n == 0) {
                    any_buffer = true;
                    const data = ctx.in.allocRemaining(arena, .unlimited) catch "";
                    const t = makeTemp(sh) catch |e| {
                        sh.say("{s}: cannot create a temporary file: {s}", .{ argv[0], applet.errText(e) });
                        return 126;
                    };
                    try tmps.append(arena, t);
                    t.file.writePositionalAll(io, data, 0) catch {};
                    rewind(io, t.file);
                    plans[i].mode = .{ .file = t.file };
                } else {
                    any_buffer = true;
                    const wr = if (n == 1) ctx.out else ctx.err;
                    var found: ?usize = null;
                    for (0..i) |j| if (plans[j].wr == wr) {
                        found = j;
                    };
                    if (found) |j| {
                        plans[i] = plans[j];
                        plans[i].shares = true;
                    } else {
                        const t = makeTemp(sh) catch |e| {
                            sh.say("{s}: cannot create a temporary file: {s}", .{ argv[0], applet.errText(e) });
                            return 126;
                        };
                        try tmps.append(arena, t);
                        plans[i].mode = .{ .file = t.file };
                        plans[i].file = t.file;
                        plans[i].path = t.path;
                        plans[i].wr = wr;
                    }
                }
            },
            .null_dev => plans[i].mode = .ignore,
            .closed => plans[i].mode = .close,
            .file => |fs| {
                fs.flush();
                plans[i].mode = .{ .file = fs.file };
            },
            .inbuf => |b| {
                any_buffer = true;
                const t = makeTemp(sh) catch |e| {
                    sh.say("{s}: cannot create a temporary file: {s}", .{ argv[0], applet.errText(e) });
                    return 126;
                };
                try tmps.append(arena, t);
                t.file.writePositionalAll(io, b.data, 0) catch {};
                rewind(io, t.file);
                plans[i].mode = .{ .file = t.file };
            },
            .outbuf => |ob| {
                any_buffer = true;
                // a descriptor that shares the buffer of an earlier one shares its file
                var found: ?usize = null;
                for (0..i) |j| if (plans[j].out == ob) {
                    found = j;
                };
                if (found) |j| {
                    plans[i] = plans[j];
                    plans[i].shares = true;
                } else {
                    const t = makeTemp(sh) catch |e| {
                        sh.say("{s}: cannot create a temporary file: {s}", .{ argv[0], applet.errText(e) });
                        return 126;
                    };
                    try tmps.append(arena, t);
                    plans[i].mode = .{ .file = t.file };
                    plans[i].file = t.file;
                    plans[i].path = t.path;
                    plans[i].out = ob;
                }
            },
        }
    }
    if (bg and any_buffer) {
        // cannot outlive the buffers: run it to its end
        return spawnProgram(sh, path, argv, false);
    }
    // Windows: each file as a handle on the shell's own file object (winFile)
    var dups: [3]?std.os.windows.HANDLE = .{ null, null, null };
    defer if (win) for (dups) |d| if (d) |h| std.os.windows.CloseHandle(h);
    if (win) for (&plans, 0..) |*p, i| switch (p.mode) {
        .file => |f| p.mode = winFile(&swapped, &dups, i, f),
        else => {},
    };
    g.ctx.out.flush() catch {};
    g.ctx.err.flush() catch {};
    g.flushAll();
    const env = try sh.envMap();
    // the program is the file `path` (relative to the shell's directory); its argv[0] stays the name it was called by
    var child = std.process.spawn(io, .{
        .exe = .{ .explicit = .{ .dir = sh.cwd.dir, .path = path } },
        .argv = argv,
        .environ_map = env,
        .cwd = .{ .dir = sh.cwd.dir },
        .stdin = plans[0].mode,
        .stdout = plans[1].mode,
        .stderr = plans[2].mode,
    }) catch |e| switch (e) {
        error.FileNotFound => {
            // Windows starts no program in a directory of MAX_PATH characters or more (the one limit
            // of long paths that is left: the shell itself and the applets work there)
            if (win and sh.pwd.len >= 248) {
                sh.say("{s}: cannot start a program in a directory of {d} characters: Windows' limit is 259, cd to a shorter one", .{ argv[0], sh.pwd.len });
                return 126;
            }
            notFound(sh, argv[0]);
            return 127;
        },
        error.OutOfMemory => return e,
        else => {
            sh.say("{s}: {s}", .{ argv[0], applet.errText(e) });
            return 126;
        },
    };
    if (bg) {
        const j = try arena.create(state.Job);
        const pid: i64 = if (win) blk: {
            g.next_pid += 1;
            break :blk g.next_pid;
        } else @intCast(child.id.?);
        j.* = .{ .pid = pid, .child = child };
        try g.jobs.append(arena, j);
        g.pending_job = j;
        return 0;
    }
    const st = waitChild(&child, io);
    // what the program wrote into a buffer
    for (plans) |p| {
        if (p.shares) continue;
        if (p.out == null and p.wr == null) continue;
        const f = p.file.?;
        var buf: [4096]u8 = undefined;
        var r = f.reader(io, &buf);
        const data = r.interface.allocRemaining(arena, .unlimited) catch continue;
        if (p.out) |ob| ob.w.writer.writeAll(data) catch {};
        if (p.wr) |w| w.writeAll(data) catch {};
    }
    return st;
}

pub fn waitChild(child: *std.process.Child, io: Io) u8 {
    const term = child.wait(io) catch return 255;
    return switch (term) {
        .exited => |code| code,
        .signal => |sig| if (win) 255 else @truncate(128 + @as(u32, @intCast(@backingInt(sig)))),
        .stopped, .unknown => 255,
    };
}

// ---------------------------------------------------------------------
// running text

fn reportSyntax(sh: *Shell, e: parse.SyntaxError) void {
    if (sh.bash) return parse.writeBash(sh.writer(2), sh.name0, sh.c_string, e);
    sh.writer(2).print("{s}: {d}: {s}\n", .{ sh.name0, e.line, e.msg }) catch {};
}

/// Parses and runs commands one complete command at a time; a syntax
/// error ends the shell (status 2) after the commands before it ran.
pub fn runStream(sh: *Shell, p: *parse.Parser, echo: bool) anyerror!u8 {
    var st: u8 = sh.status;
    var last: usize = 0;
    while (true) {
        p.extglob = sh.shopt.extglob;
        p.utf8 = state.shellUtf8(sh);
        p.time_func = sh.findFunc("time") != null;
        const list = p.next(sh.g.arena) catch |e| switch (e) {
            error.Syntax => {
                reportSyntax(sh, p.err.?);
                sh.exit_status = p.err.?.status;
                return error.Exit;
            },
            error.ReadFailed => return state.fatal(sh, 2, "read error", .{}),
            else => |other| return other,
        };
        const l = list orelse break;
        // set -v: the text of the command, as it was read
        if (echo and sh.opts.get(.verbose)) {
            const data = p.src.data();
            // (a reader's buffer is compacted between commands once it is long: positions start over)
            const from = if (p.src.pos < last) 0 else last;
            if (p.src.pos >= from and p.src.pos <= data.len) sh.writer(2).writeAll(data[from..p.src.pos]) catch {};
        }
        last = p.src.pos;
        st = runList(sh, l) catch |e| switch (e) {
            // bash: an error of an expansion ends this command line, not the shell
            error.Exit => if (sh.abort_line) blk: {
                sh.abort_line = false;
                break :blk sh.exit_status;
            } else return e,
            else => return e,
        };
        sh.status = st;
    }
    return st;
}

/// The same with the first line of the text numbered `first` (bash numbers the
/// lines of an `eval` from the line of the command).
pub fn runTextAt(sh: *Shell, text: []const u8, first: u32) anyerror!u8 {
    const saved_line = sh.lineno;
    defer sh.lineno = saved_line;
    var p = parse.Parser.initString(sh.g.arena, text, first);
    p.bash = sh.bash;
    p.strict = sh.strict;
    return runStream(sh, &p, false);
}

/// Runs a string of commands in this shell (eval, traps); the line
/// numbers are those of the string.
pub fn runText(sh: *Shell, text: []const u8) anyerror!u8 {
    const saved_line = sh.lineno;
    defer sh.lineno = saved_line;
    var p = parse.Parser.initString(sh.g.arena, text, 1);
    p.bash = sh.bash;
    p.strict = sh.strict;
    return runStream(sh, &p, false);
}

// ---------------------------------------------------------------------
// tests

const tu = @import("sh_testutil.zig");

test "a clone's changes stay in the clone" {
    try tu.expectOut("x=1; (x=2; y=3; unset x); echo \"$x [$y]\"", "1 []\n");
    try tu.expectOut("f() { echo f; }; (f() { echo g; }; f); f", "g\nf\n");
    try tu.expectOut("set -- a b; (shift; echo $#); echo $#", "1\n2\n");
    try tu.expectOut("x=$(x=in; echo $x); echo \"$x\"", "in\n");
}

test "pipelines: stages in order, the last one's status, negation" {
    try tu.expectStatus("echo a | cat | tr a b; true | false", "b\n", 1);
    try tu.expectStatus("! true | false", "", 0);
    try tu.expectStatus("echo x | { read v; echo $v; exit 3; }", "x\n", 3);
}

test "and-or lists and the status of lists" {
    try tu.expectStatus("false && echo a || echo b; true || echo c && echo d", "b\nd\n", 0);
    try tu.expectStatus("false; echo $?; ! false", "1\n", 0);
}

test "redirections edit the table for one command and are undone" {
    try tu.expectOut("echo a > f; echo b >> f; cat f; { echo c; } > g; cat g; echo d", "a\nb\nc\nd\n");
    try tu.expectOut("exec 3>f; echo x >&3; exec 3>&-; cat f", "x\n");
    try tu.expectOut("cat nonexist 2>&1 >/dev/null | wc -l", "1\n");
    try tu.expectOut("echo err >&2 2>/dev/null; echo ok", "ok\n");
}

test "loops and break/continue with levels" {
    try tu.expectOut("for i in 1 2 3; do for j in a b; do [ $j = b ] && continue 2; echo $i$j; done; done", "1a\n2a\n3a\n");
    try tu.expectOut("while true; do break; done; echo out", "out\n");
    try tu.expectOut("break; echo after", "after\n");
}

test "functions: arguments, return, locals, recursion" {
    try tu.expectOut("f() { echo $# $1; }; f a b; f", "2 a\n0\n");
    try tu.expectOut("f() { return 7; echo no; }; f; echo $?", "7\n");
    try tu.expectOut("x=g; f() { local x=l; echo $x; }; f; echo $x", "l\ng\n");
    try tu.expectOut("c() { [ $1 -le 0 ] && return 0; echo $1; c $(($1 - 1)); }; c 3", "3\n2\n1\n");
}

test "set -e and its exceptions" {
    try tu.expectStatus("set -e; echo a; false; echo b", "a\n", 1);
    try tu.expectStatus("set -e; false || echo r; ! false; if false; then :; fi; echo ok", "r\nok\n", 0);
    try tu.expectStatus("set -e; x=$(false); echo no", "", 1);
}

test "the EXIT trap runs once, at the end and on exit" {
    try tu.expectStatus("trap 'echo bye' EXIT; echo a", "a\nbye\n", 0);
    try tu.expectStatus("trap 'echo bye' EXIT; exit 4", "bye\n", 4);
    try tu.expectStatus("trap 'echo T' EXIT; (trap 'echo S' EXIT; exit 1); echo m", "S\nm\nT\n", 0);
}

test "command lookup: functions before built-ins before applets" {
    try tu.expectOut("echo() { printf 'fn\\n'; }; echo x; command echo y", "fn\ny\n");
    try tu.expectOut("cat() { echo shadow; }; cat; command cat < /dev/null", "shadow\n");
}

test "a script that is run by path uses a fresh state" {
    try tu.expectOut("echo 'echo \"[${x-unset}] $#\"' > s; chmod +x s; x=1; set -- a b; ./s", "[unset] 0\n");
}

test "background jobs: wait and $!" {
    try tu.expectOut("(exit 3) & wait $!; echo $?", "3\n");
}

test "syntax errors stop the script after the commands before them" {
    try tu.expectStatus("echo before\nfi\necho after", "before\n", 2);
}

test "an exec made inside a function or group stays; only redirected descriptors go back" {
    try tu.expectOut("f() { exec 3>fd3; }; f; echo hi >&3; exec 3>&-; cat fd3", "hi\n");
    try tu.expectOut("{ exec 4>g; } 5>h; echo x >&4; exec 4>&-; cat g", "x\n");
    try tu.expectOut("echo a > f; cat f > /dev/null; echo ok", "ok\n");
}

test "function recursion ends with a message at dash's depth" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const r = try tu.run(arena_state.allocator(), "f() { f; }; f; echo no", "");
    try std.testing.expectEqualStrings("", r.out);
    try std.testing.expectEqual(@as(u8, 2), r.status);
    // (a build with big frames may reach the stack's budget first: either message)
    try std.testing.expect(std.mem.indexOf(u8, r.err, "Maximum ") != null);
}

test "programs started by env or by a nested sh write into the stage's buffer" {
    if (win) return error.SkipZigTest;
    try tu.expectOut("env /bin/echo hi | tr h H", "Hi\n");
    try tu.expectOut("sh -c '/bin/echo viash' | tr v V", "Viash\n");
    try tu.expectOut("x=$(env /bin/echo sub); echo \"[$x]\"", "[sub]\n");
}

test "Windows: a program gets its arguments with spaces, quotes and backslashes as they are" {
    if (!win) return error.SkipZigTest;
    // PowerShell reads its command line by the rules of CommandLineToArgvW, as
    // std.process.spawn writes it, and shows each argument between brackets
    // with a plain LF; the shell must put the program's bytes through
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const script =
        \\PS='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
        \\[ -f "$PS" ] || { echo none; exit 0; }
        \\export SystemRoot='C:\Windows'
        \\T=$(printf '\t')
        \\cat > t.ps1 <<'EOF'
        \\foreach ($a in $args) { [Console]::Out.Write('[' + $a + ']' + "`n") }
        \\EOF
        \\"$PS" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File t.ps1 'a b' 'q"uote' 'back\slash\' 'two\\' "tab${T}x" '$HOME' 'a*b' 'x"y z"' | cat
        \\
    ;
    const r = try tu.run(arena_state.allocator(), script, "");
    if (std.mem.eql(u8, r.out, "none\n")) return error.SkipZigTest;
    try std.testing.expectEqualStrings("[a b]\n[q\"uote]\n[back\\slash\\]\n[two\\\\]\n[tab\tx]\n[$HOME]\n[a*b]\n[x\"y z\"]\n", r.out);
    try std.testing.expectEqual(@as(u8, 0), r.status);
}

test "Windows: a program's output and error into one file or buffer, none written over" {
    if (!win) return error.SkipZigTest;
    // cmd.exe writes out1, err1 (on its standard error), out2: in this order
    // into the file of `> f 2>&1`, and into a command substitution's buffer
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const script =
        \\C='C:\Windows\System32\cmd.exe'
        \\[ -f "$C" ] || { echo none; exit 0; }
        \\export SystemRoot='C:\Windows'
        \\"$C" /c "echo out1&(echo err1)1>&2&echo out2" > f 2>&1
        \\tr -d '\r ' < f
        \\x=$("$C" /c "echo out1&(echo err1)1>&2&echo out2" 2>&1)
        \\printf '%s\n' "$x" | tr -d '\r '
        \\
    ;
    const r = try tu.run(arena_state.allocator(), script, "");
    if (std.mem.eql(u8, r.out, "none\n")) return error.SkipZigTest;
    try std.testing.expectEqualStrings("out1\nerr1\nout2\nout1\nerr1\nout2\n", r.out);
    try std.testing.expectEqual(@as(u8, 0), r.status);
}

test "on unix a drive path is an ordinary path and nothing is turned" {
    if (win) return error.SkipZigTest;
    try tu.expectOut("echo /c/x /c; (cd /c/x) 2>/dev/null; echo st=$?; [ -e /c/x ]; echo st=$?; echo y > /c/x/y 2>/dev/null; echo st=$?", "/c/x /c\nst=2\nst=1\nst=2\n");
    // `cp /c/a b` looks for the directory /c: no such file, nothing converted
    try tu.expectOut("cp /c/a b 2>&1 | sed 's|.*cannot|cannot|;s|.*: No such|No such|' | head -1 | cut -c1-7", "No such\n");
}

test "on unix a program gets its arguments as they are, and uname is the system's" {
    if (win) return error.SkipZigTest;
    // no `/c/x` is turned into `C:/x`, no `//c` into `/c`, MSYS_NO_PATHCONV or not
    try tu.expectOut("/bin/echo /c/x -I/c/y a=/c/z //c /c -Wl,-rpath,/c/w", "/c/x -I/c/y a=/c/z //c /c -Wl,-rpath,/c/w\n");
    try tu.expectOut("env /bin/echo /d/x VAR=/c/y; env MSYS_NO_PATHCONV= /bin/echo /c/x", "/d/x VAR=/c/y\n/c/x\n");
    try tu.expectOut("uname -s | sed 's/^MINGW.*/WIN/;s/^MSYS.*/WIN/' | grep -c '^WIN'; echo st=$?", "0\nst=1\n");
}
