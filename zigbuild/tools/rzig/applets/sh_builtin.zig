//! The shell's built-in commands. Special (POSIX 2.14): `break : continue
//! . eval exec exit export readonly return set shift times trap unset`,
//! and dash's `local`. Regular: `cd pwd echo printf test [ true false
//! read getopts command type hash umask wait kill ulimit alias unalias
//! jobs fg bg`, and bash's `source` (as `.`) and `let`. `printf` and `test`
//! are the applets of that name (printf.zig, test.zig) run on the shell's
//! streams. Under the name "bash" `echo` is bash's (no escapes unless `-e`;
//! `-n -e -E`); under "sh" it is dash's.
//!
//! bash's own built-ins are in their files: sh_decl.zig (declare, local, export, readonly, mapfile),
//! sh_read.zig, sh_opts.zig (shopt), sh_printf.zig, sh_dirs.zig (pushd popd dirs), sh_trap.zig (trap,
//! kill -l) and sh_misc.zig (builtin enable caller help history fc bind complete compgen compopt
//! disown suspend logout jobs hash type command wait exec); the table `defs` has them all, and the
//! functions of this file that dash also has call the bash forms when the shell is called "bash".
//!
//! The special built-ins end the shell, as dash does when it is not
//! interactive, on a usage error: an illegal option, `shift` past the
//! end, a bad variable name, a read-only variable, a missing `.` file
//! (status 2 each).
//!
//! What differs from a system shell, on purpose:
//!
//! - `trap` stores every trap and lists it as `trap -- 'cmd' NAME`, but
//!   only `EXIT` (0) is ever delivered by itself: there are no signals to
//!   deliver here. Other traps are inert, except that `kill -SIG $$` runs
//!   the trap of that signal.
//! - `exit -1` and `return -1` are 255 (bash and busybox; dash refuses).
//! - `read -p PROMPT` is accepted and prints nothing (not interactive);
//!   `fg` and `bg` say there is no current job (status 2; bash: no job control, status 1).
//! - `kill` signals the programs this shell started in the background
//!   (it stops them; any signal number does) and, on unix, other
//!   processes by pid. `wait` waits for those and for finished jobs.
//! - `hash` accepts its arguments and stores nothing; `ulimit` prints
//!   `unlimited` and accepts a setting; `umask` changes the process's mask
//!   (so it is not private to a subshell); `jobs` lists nothing; `times`
//!   prints zeros; `command -p` uses the shell's PATH.
//! - Aliases are stored and listed by `alias` and never expanded.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const exec = @import("sh_exec.zig");
const decl = @import("sh_decl.zig");
const shread = @import("sh_read.zig");
const vars = @import("sh_vars.zig");
const sbo = @import("sh_opts.zig");
const strap = @import("sh_trap.zig");
const sprintf = @import("sh_printf.zig");
const misc = @import("sh_misc.zig");
const dirs = @import("sh_dirs.zig");
const expand = @import("sh_expand.zig");
const fsmode = @import("fsmode.zig");
const Shell = state.Shell;

pub const Fn = *const fn (sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8;
pub const Def = struct { name: []const u8, run: Fn, special: bool = false };

pub const defs = [_]Def{
    .{ .name = ":", .run = colon, .special = true },
    .{ .name = ".", .run = dot, .special = true },
    .{ .name = "break", .run = brk, .special = true },
    .{ .name = "continue", .run = brk, .special = true },
    .{ .name = "eval", .run = evalCmd, .special = true },
    .{ .name = "exec", .run = execCmd, .special = true },
    .{ .name = "exit", .run = exitCmd, .special = true },
    .{ .name = "export", .run = exportCmd, .special = true },
    .{ .name = "readonly", .run = exportCmd, .special = true },
    .{ .name = "return", .run = returnCmd, .special = true },
    .{ .name = "set", .run = setCmd, .special = true },
    .{ .name = "shift", .run = shiftCmd, .special = true },
    .{ .name = "times", .run = timesCmd, .special = true },
    .{ .name = "trap", .run = trapCmd, .special = true },
    .{ .name = "unset", .run = unsetCmd, .special = true },
    .{ .name = "local", .run = localCmd, .special = true },
    .{ .name = "source", .run = dot },
    .{ .name = "let", .run = letCmd },
    .{ .name = "declare", .run = decl.declareCmd },
    .{ .name = "typeset", .run = decl.declareCmd },
    .{ .name = "mapfile", .run = decl.mapfileCmd },
    .{ .name = "readarray", .run = decl.mapfileCmd },
    .{ .name = "shopt", .run = sbo.shoptCmd },
    .{ .name = "true", .run = colon },
    .{ .name = "false", .run = falseCmd },
    .{ .name = "cd", .run = cdCmd },
    .{ .name = "pwd", .run = pwdCmd },
    .{ .name = "echo", .run = echoCmd },
    .{ .name = "printf", .run = printfCmd },
    .{ .name = "test", .run = testCmd },
    .{ .name = "[", .run = testCmd },
    .{ .name = "read", .run = readCmd },
    .{ .name = "getopts", .run = getoptsCmd },
    .{ .name = "command", .run = commandCmd },
    .{ .name = "type", .run = typeCmd },
    .{ .name = "hash", .run = hashCmd },
    .{ .name = "umask", .run = umaskCmd },
    .{ .name = "wait", .run = waitCmd },
    .{ .name = "kill", .run = killCmd },
    .{ .name = "ulimit", .run = ulimitCmd },
    .{ .name = "alias", .run = aliasCmd },
    .{ .name = "unalias", .run = unaliasCmd },
    .{ .name = "jobs", .run = jobsCmd },
    .{ .name = "fg", .run = noJob },
    .{ .name = "bg", .run = noJob },
    // bash's, that dash has not (sh_misc.zig, sh_dirs.zig)
    .{ .name = "builtin", .run = misc.builtinCmd },
    .{ .name = "enable", .run = misc.enableCmd },
    .{ .name = "caller", .run = misc.callerCmd },
    .{ .name = "help", .run = misc.helpCmd },
    .{ .name = "history", .run = misc.historyCmd },
    .{ .name = "fc", .run = misc.fcCmd },
    .{ .name = "bind", .run = misc.bindCmd },
    .{ .name = "complete", .run = misc.completeCmd },
    .{ .name = "compgen", .run = misc.compgenCmd },
    .{ .name = "compopt", .run = misc.compoptCmd },
    .{ .name = "disown", .run = misc.disownCmd },
    .{ .name = "suspend", .run = misc.suspendCmd },
    .{ .name = "logout", .run = misc.logoutCmd },
    .{ .name = "pushd", .run = dirs.pushdCmd },
    .{ .name = "popd", .run = dirs.popdCmd },
    .{ .name = "dirs", .run = dirs.dirsCmd },
};

pub fn find(name: []const u8) ?*const Def {
    for (&defs) |*d| if (std.mem.eql(u8, d.name, name)) return d;
    return null;
}

/// The built-ins that dash has not (the strict switch hides them: "not found").
const bash_only = [_][]const u8{
    "source",  "let",    "declare", "typeset", "mapfile", "readarray", "shopt",    "builtin",
    "enable",  "caller", "help",    "history", "fc",      "bind",      "complete", "compgen",
    "compopt", "disown", "suspend", "logout",  "pushd",   "popd",      "dirs",
};

/// `find` as the shell sees it: under the strict switch only dash's built-ins exist.
pub fn findFor(sh: *const Shell, name: []const u8) ?*const Def {
    if (sh.strict) for (bash_only) |n| if (std.mem.eql(u8, n, name)) return null;
    return find(name);
}

const keywords = [_][]const u8{ "if", "then", "else", "elif", "fi", "case", "esac", "for", "while", "until", "do", "done", "{", "}", "!", "in", "[[", "]]", "function", "select", "time", "coproc" };

pub fn isKeyword(name: []const u8) bool {
    for (keywords) |k| if (std.mem.eql(u8, k, name)) return true;
    return false;
}

/// The reserved words of dash are the first 16 of the list; the strict switch has no others.
pub fn isKeywordFor(sh: *const Shell, name: []const u8) bool {
    const n: usize = if (sh.strict) 16 else keywords.len;
    for (keywords[0..n]) |k| if (std.mem.eql(u8, k, name)) return true;
    return false;
}

// ---------------------------------------------------------------------
// helpers

fn out(sh: *Shell) *Io.Writer {
    return sh.writer(1);
}

/// `sh: LINE: name: message` on stderr.
fn complain(sh: *Shell, name: []const u8, comptime fmt: []const u8, args: anytype) void {
    sh.say("{s}: " ++ fmt, .{name} ++ args);
}

/// A special built-in's error: message, and the shell ends with status.
fn die(sh: *Shell, name: []const u8, status: u8, comptime fmt: []const u8, args: anytype) error{Exit} {
    complain(sh, name, fmt, args);
    sh.exit_status = status;
    return error.Exit;
}

fn parseNum(sh: *Shell, name: []const u8, s: []const u8) !u32 {
    return std.fmt.parseInt(u32, s, 10) catch die(sh, name, 2, "Illegal number: {s}", .{s});
}

/// `s` quoted as dash lists values: single-quoted pieces, a run of quotes
/// as `"'"` (`it's` is `'it'"'"'s'`, a trailing quote has no `''` after it).
fn quote(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    var first = true;
    while (true) {
        var j = i;
        while (j < s.len and s[j] != '\'') j += 1;
        if (j > i or first) {
            try o.append(arena, '\'');
            try o.appendSlice(arena, s[i..j]);
            try o.append(arena, '\'');
        }
        first = false;
        if (j >= s.len) break;
        var k = j;
        while (k < s.len and s[k] == '\'') k += 1;
        try o.append(arena, '"');
        try o.appendSlice(arena, s[j..k]);
        try o.append(arena, '"');
        i = k;
        if (i >= s.len) break;
    }
    return o.items;
}

fn isNumber(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

// ---------------------------------------------------------------------
// the simplest

fn colon(_: *Shell, _: []const []const u8, _: []const u8) anyerror!u8 {
    return 0;
}

/// `jobs`: nothing to list under sh; bash's listing of the background jobs.
fn jobsCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash) return misc.jobsCmd(sh, args, name);
    return 0;
}

/// There is no job control: `fg` and `bg` have no job to take.
fn noJob(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash) return misc.noJobBash(sh, args, name);
    complain(sh, name, "No current job", .{});
    return 2;
}

fn falseCmd(_: *Shell, _: []const []const u8, _: []const u8) anyerror!u8 {
    return 1;
}

fn timesCmd(sh: *Shell, _: []const []const u8, _: []const u8) anyerror!u8 {
    try out(sh).writeAll("0m0.000000s 0m0.000000s\n0m0.000000s 0m0.000000s\n");
    return 0;
}

fn ulimitCmd(sh: *Shell, args: []const []const u8, _: []const u8) anyerror!u8 {
    // a setting is accepted; anything asked for is unlimited
    for (args) |a| if (isNumber(a) or std.mem.eql(u8, a, "unlimited")) return 0;
    try out(sh).writeAll("unlimited\n");
    return 0;
}

fn hashCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash) return misc.hashCmd(sh, args, name);
    var st: u8 = 0;
    // dash's hash has one option, -r
    if (sh.strict) for (args) |a| {
        if (std.mem.eql(u8, a, "--")) break;
        if (a.len < 2 or a[0] != '-') break;
        if (std.mem.indexOfNone(u8, a[1..], "r")) |k| {
            complain(sh, name, "Illegal option -{c}", .{a[1 + k]});
            return 2;
        }
    };
    for (args) |a| {
        if (a.len > 0 and a[0] == '-') continue;
        const r = try exec.resolve(sh, a, false);
        if (r != .program and r != .applet) {
            complain(sh, name, "{s}: not found", .{a});
            st = 1;
        }
    }
    return st;
}

// ---------------------------------------------------------------------
// control flow

fn brk(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var n: u32 = 1;
    if (args.len > 0) {
        n = try parseNum(sh, name, args[0]);
        if (n == 0) return die(sh, name, 2, "Illegal number: {s}", .{args[0]});
    }
    if (sh.loop_depth == 0) return 0;
    sh.flow_n = @min(n, sh.loop_depth);
    return if (name[0] == 'b') error.Break else error.Continue;
}

/// The status operand of `exit` and `return`. A negative number is
/// taken modulo 256 (`exit -1` is 255, as bash and busybox have it: dash
/// refuses it, and scripts that say it were written for those shells).
fn statusArg(sh: *Shell, name: []const u8, s: []const u8) !u8 {
    if (s.len > 1 and s[0] == '-') {
        if (std.fmt.parseInt(u32, s[1..], 10)) |n| return @truncate(0 -% n) else |_| {}
    }
    if (sh.bash) {
        // bash: `exit: abc: numeric argument required`, and the shell ends with 2
        const n = std.fmt.parseInt(u32, s, 10) catch {
            complain(sh, name, "{s}: numeric argument required", .{s});
            return 2;
        };
        return @truncate(n);
    }
    return @truncate(try parseNum(sh, name, s));
}

fn exitCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var st: u8 = sh.trap_status orelse sh.status;
    if (args.len > 0) st = try statusArg(sh, name, args[0]);
    sh.exit_status = st;
    return error.Exit;
}

fn returnCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var st: u8 = sh.trap_status orelse sh.status;
    if (args.len > 0) st = try statusArg(sh, name, args[0]);
    sh.ret_status = sh.status;
    sh.status = st;
    if (sh.in_function == 0 and sh.in_dot == 0) {
        // bash goes on after the message; dash's `return` ends the shell as `exit` does
        if (sh.bash) {
            complain(sh, name, "can only `return' from a function or sourced script", .{});
            return 2;
        }
        sh.exit_status = st;
        return error.Exit;
    }
    return error.Return;
}

fn evalCmd(sh: *Shell, args: []const []const u8, _: []const u8) anyerror!u8 {
    if (args.len == 0) return 0;
    const text = try std.mem.join(sh.g.arena, " ", args);
    // no command at all: status 0, whatever `$?` was
    if (std.mem.trim(u8, text, " \t\n").len == 0) return 0;
    const st = if (sh.bash) try exec.runTextAt(sh, text, sh.lineno) else try exec.runText(sh, text);
    return st;
}

fn dot(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (args.len == 0 and (sh.bash or std.mem.eql(u8, name, "source"))) {
        complain(sh, name, "filename argument required", .{});
        return 2;
    }
    if (args.len == 0) return die(sh, name, 2, "filename argument required", .{});
    const file = args[0];
    var path: []const u8 = file;
    if (!exec.hasSlash(file) and (!sh.bash or sh.shopt.sourcepath)) {
        var found: ?[]const u8 = null;
        if (sh.getVar("PATH")) |p| {
            var it = std.mem.splitScalar(u8, p, if (state.is_windows) ';' else ':');
            while (it.next()) |d0| {
                const dir = if (exec.pathEntry(d0).len == 0) "." else exec.pathEntry(d0);
                const cand = try @import("fsmode.zig").joinPath(sh.g.arena, dir, file);
                const st = sh.cwd.dir.statFile(sh.g.io, cand, .{}) catch continue;
                if (st.kind == .file) {
                    found = cand;
                    break;
                }
            }
        }
        path = found orelse file;
    }
    // Windows: `. /c/x/file` is a drive path
    // and `. script` is `script.exe` when that is all there is (fsmode.exeFile)
    if (state.is_windows) path = fsmode.exePath(sh.g.io, sh.g.arena, sh.cwd.dir, try @import("winpath.zig").drivePath(sh.g.arena, path));
    const text0 = (if (std.mem.eql(u8, path, "/dev/null")) @as(anyerror![]u8, try sh.g.arena.dupe(u8, "")) else sh.cwd.dir.readFileAlloc(sh.g.io, path, sh.g.arena, .unlimited)) catch |e| {
        // bash: status 1 and the shell goes on; dash's `.` ends the shell
        if (sh.bash or std.mem.eql(u8, name, "source")) {
            // bash: `nofile: No such file or directory`, without the built-in's name
            if (sh.bash) sh.say("{s}: {s}", .{ file, applet.errText(e) }) else complain(sh, name, "{s}: {s}", .{ file, applet.errText(e) });
            return 1;
        }
        return die(sh, name, 2, "cannot open {s}: {s}", .{ file, applet.errText(e) });
    };
    // Windows: CR LF line ends are line ends (state.scriptText)
    const text = try state.scriptText(sh.g.arena, text0);
    if (sh.in_dot >= 200) return die(sh, name, 2, "too many nested dot scripts", .{});
    sh.in_dot += 1;
    defer sh.in_dot -= 1;
    // a sourced file is a level of BASH_SOURCE and BASH_LINENO
    const saved_frames = sh.frames;
    const saved_src = sh.cur_src;
    var fr: state.Frame = .{ .name = "source", .is_func = false, .src = path, .call_line = sh.lineno, .prev = sh.frames };
    sh.frames = &fr;
    sh.cur_src = path;
    defer {
        sh.frames = saved_frames;
        sh.cur_src = saved_src;
    }
    const saved_line = sh.lineno;
    defer sh.lineno = saved_line;
    var p = parse.Parser.initString(sh.g.arena, text, 1);
    p.bash = sh.bash;
    p.strict = sh.strict;
    // bash's `source FILE ARGS` (and its `. FILE ARGS`) has ARGS as the
    // positional parameters while it runs; dash's `.` ignores them
    const saved_params = sh.params;
    const own_params = args.len > 1 and (sh.bash or std.mem.eql(u8, name, "source"));
    if (own_params) sh.params = args[1..];
    defer if (own_params) {
        sh.params = saved_params;
    };
    const st = exec.runStream(sh, &p, true) catch |e| switch (e) {
        error.Return => sh.status,
        else => return e,
    };
    // the file's own frame is gone when its RETURN trap runs
    sh.frames = saved_frames;
    sh.cur_src = saved_src;
    const trap_st = sh.ret_status orelse st;
    sh.ret_status = null;
    try strap.runReturn(sh, trap_st, false);
    return st;
}

fn execCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (args.len == 0) return 0;
    if (!sh.strict and args[0].len > 1 and args[0][0] == '-') if (try misc.execOptions(sh, args, name)) |st| return st;
    const r = try exec.resolve(sh, args[0], false);
    var st: u8 = undefined;
    switch (r) {
        .none => {
            complain(sh, name, "{s}: not found", .{args[0]});
            st = 127;
        },
        else => {
            // the command takes the shell's place: the EXIT trap does not run
            sh.exit_trap_done = true;
            st = try exec.dispatch(sh, r, args, false);
        },
    }
    sh.exit_status = st;
    return error.Exit;
}

fn localCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (decl.wantsBash(sh, args, "local")) return decl.localCmd(sh, args, name);
    if (sh.in_function == 0) return die(sh, name, 2, "not in a function", .{});
    for (args) |a| {
        if (std.mem.eql(u8, a, "-")) {
            try sh.makeLocalOptions();
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, a, '=');
        const n = if (eq) |i| a[0..i] else a;
        if (!state.isName(n)) return die(sh, name, 2, "{s}: bad variable name", .{n});
        try sh.makeLocal(n);
        if (eq) |i| sh.setVar(n, a[i + 1 ..]) catch |e| switch (e) {
            error.ReadOnly => return die(sh, name, 2, "{s}: is read only", .{n}),
            else => |other| return other,
        };
    }
    return 0;
}

// ---------------------------------------------------------------------
// variables

fn exportCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const is_export = name[0] == 'e';
    if (decl.wantsBash(sh, args, if (is_export) "export" else "readonly")) return if (is_export) decl.exportCmd(sh, args, name) else decl.readonlyCmd(sh, args, name);
    var list = args.len == 0;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        if (std.mem.eql(u8, args[i], "-p")) {
            list = true;
            continue;
        }
        return die(sh, name, 2, "Illegal option {s}", .{args[i]});
    }
    if (i == args.len and list) {
        for (try sh.allVars()) |e| {
            if (if (is_export) !e.v.exported else !e.v.readonly) continue;
            if (e.v.value) |v| {
                try out(sh).print("{s} {s}={s}\n", .{ name, e.name, try quote(sh.g.arena, v) });
            } else try out(sh).print("{s} {s}\n", .{ name, e.name });
        }
        return 0;
    }
    for (args[i..]) |a| {
        const eq = std.mem.indexOfScalar(u8, a, '=');
        const n = if (eq) |k| a[0..k] else a;
        if (!state.isName(n)) return die(sh, name, 2, "{s}: bad variable name", .{n});
        if (eq) |k| sh.setVar(n, a[k + 1 ..]) catch |e| switch (e) {
            error.ReadOnly => return die(sh, name, 2, "{s}: is read only", .{n}),
            else => |other| return other,
        };
        if (is_export) try sh.setExport(n, true) else try sh.setReadonly(n);
    }
    return 0;
}

fn unsetCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var funcs = false;
    var status: u8 = 0;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            'f' => funcs = true,
            'v' => funcs = false,
            else => return die(sh, name, 2, "Illegal option {s}", .{args[i]}),
        };
    }
    for (args[i..]) |n| {
        if (funcs) {
            try sh.defineFunc(n, null);
            // an exported function is no longer exported once it is gone
            if (sh.g.exported_funcs.remove(n)) sh.env_cache = null;
        } else if (!sh.strict and std.mem.indexOfScalar(u8, n, '[') != null) {
            // unset a[i]: an element (bash; dash has no such name)
            if (!(try vars.unsetRef(sh, n))) status = 1;
        } else if (!state.isName(n)) {
            if (sh.bash) {
                complain(sh, name, "`{s}': not a valid identifier", .{n});
                status = 1;
                continue;
            }
            return die(sh, name, 2, "{s}: bad variable name", .{n});
        } else sh.unsetVar(n) catch |e| switch (e) {
            error.ReadOnly => {
                if (!sh.bash) return die(sh, name, 2, "{s}: is read only", .{n});
                complain(sh, name, "{s}: cannot unset: readonly variable", .{n});
                status = 1;
            },
            else => |other| return other,
        };
    }
    return status;
}

fn shiftCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var n: u32 = 1;
    if (args.len > 0) n = try parseNum(sh, name, args[0]);
    if (n > sh.params.len) {
        if (sh.bash) {
            if (sh.shopt.shift_verbose) complain(sh, name, "{d}: shift count out of range", .{n});
            return 1; // (bash says nothing unless shopt -s shift_verbose)
        }
        return die(sh, name, 2, "can't shift that many", .{});
    }
    sh.params = sh.params[n..];
    return 0;
}

fn setCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (args.len == 0 and sh.bash) {
        try decl.setListing(sh);
        return 0;
    }
    if (args.len == 0) {
        for (try sh.allVars()) |e| {
            if (e.v.value) |v| try out(sh).print("{s}={s}\n", .{ e.name, try quote(sh.g.arena, v) });
        }
        return 0;
    }
    var i: usize = 0;
    var params: ?[]const []const u8 = null;
    while (i < args.len) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            params = args[i + 1 ..];
            break;
        }
        if (a.len == 1 and a[0] == '-') {
            sh.opts.set(.xtrace, false);
            sh.opts.set(.verbose, false);
            params = args[i + 1 ..];
            break;
        }
        if (a.len < 2 or (a[0] != '-' and a[0] != '+')) {
            params = args[i..];
            break;
        }
        const on = a[0] == '-';
        i += 1;
        for (a[1..]) |c| {
            if (c == 'o') {
                if (i >= args.len) {
                    if (sh.bash) {
                        if (on) try sbo.listPlain(sh, out(sh)) else try sbo.listCommands(sh, out(sh));
                    } else if (on) try sh.opts.listPlain(out(sh)) else try sh.opts.listCommands(out(sh));
                    continue;
                }
                // bash: its 27 names; sh: dash's names, and bash's where dash has none
                if (sh.bash or (!sh.strict and state.fromName(args[i]) == null)) {
                    const nm = args[i];
                    i += 1;
                    if (sbo.setByName(sh, nm, on)) continue;
                    if (sh.bash) {
                        complain(sh, name, "{s}: invalid option name", .{nm});
                        return 2;
                    }
                    return die(sh, name, 2, "Illegal option -o {s}", .{nm});
                }
                const found = if (sh.strict) state.fromNameDash(args[i]) else state.fromName(args[i]);
                const o = found orelse return die(sh, name, 2, "Illegal option -o {s}", .{args[i]});
                i += 1;
                if (o == .interactive and on) return die(sh, name, 2, "an interactive shell is not implemented", .{});
                sh.opts.set(o, on);
                continue;
            }
            if (sh.bash or (!sh.strict and state.fromLetter(c) == null)) {
                if (sbo.letterOpt(c)) |bo| {
                    sh.opts.set(bo, on);
                    continue;
                }
                if (sh.bash) {
                    complain(sh, name, "{c}{c}: invalid option", .{ a[0], c });
                    sh.writer(2).writeAll("set: usage: set [-abefhkmnptuvxBCEHPT] [-o option-name] [--] [-] [arg ...]\n") catch {};
                    return 2;
                }
            }
            const o = state.fromLetter(c) orelse return die(sh, name, 2, "Illegal option {c}{c}", .{ a[0], c });
            if (o == .interactive and on) return die(sh, name, 2, "an interactive shell is not implemented", .{});
            sh.opts.set(o, on);
        }
    }
    if (params) |p| sh.params = try sh.g.arena.dupe([]const u8, p);
    return 0;
}

// ---------------------------------------------------------------------
// trap, kill, wait

fn trapCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash or (!sh.strict and strap.mentionsPseudo(args))) return strap.trapCmd(sh, args, name);
    var rest = args;
    if (rest.len > 0 and std.mem.eql(u8, rest[0], "-p")) rest = rest[1..];
    if (rest.len > 0 and std.mem.eql(u8, rest[0], "--")) rest = rest[1..];
    if (rest.len == 0) {
        for (sh.traps.*, 0..) |t, i| switch (t) {
            .default => {},
            .ignore => try out(sh).print("trap -- '' {s}\n", .{state.sig_names[i]}),
            .cmd => |c| try out(sh).print("trap -- {s} {s}\n", .{ try quote(sh.g.arena, c), state.sig_names[i] }),
        };
        return 0;
    }
    var action: state.Trap = .default;
    var sigs = rest;
    if (isNumber(rest[0]) or std.mem.eql(u8, rest[0], "-")) {
        sigs = if (rest[0].len == 1 and rest[0][0] == '-') rest[1..] else rest;
    } else {
        action = if (rest[0].len == 0) .ignore else .{ .cmd = try sh.g.arena.dupe(u8, rest[0]) };
        sigs = rest[1..];
    }
    if (sigs.len == 0) {
        complain(sh, name, "{s}: bad trap", .{rest[0]});
        return 1;
    }
    for (sigs) |s| {
        const n = sigOf(sh, s) orelse {
            // (dash's own text: no shell name and line; it stops at the first one)
            sh.writer(2).print("trap: {s}: bad trap\n", .{s}) catch {};
            return 1;
        };
        try sh.setTrap(n, action);
    }
    return 0;
}

/// A signal name or number: dash does not know the `SIG` prefix (the strict switch).
fn sigOf(sh: *const Shell, name: []const u8) ?usize {
    return if (sh.strict) state.sigNumberDash(name) else state.sigNumber(name);
}

fn killCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash and args.len > 0 and (std.mem.eql(u8, args[0], "-l") or std.mem.eql(u8, args[0], "-L"))) return strap.killList(sh, args[1..], name);
    if (args.len == 0) {
        complain(sh, name, "Usage: kill [-s sigspec | -signum | -sigspec] [pid | job]... or\nkill -l [exitstatus]", .{});
        return 2;
    }
    var sig: usize = 15;
    var i: usize = 0;
    if (sh.strict and std.mem.eql(u8, args[0], "-n")) {
        complain(sh, name, "Illegal option -n", .{});
        return 2;
    }
    if (std.mem.eql(u8, args[0], "-l") and args.len > 1) {
        for (args[1..]) |a| {
            var n = std.fmt.parseInt(usize, a, 10) catch {
                if (sh.strict) {
                    complain(sh, name, "Illegal number: {s}", .{a});
                    return 2;
                }
                if (state.sigNumber(a)) |k| try out(sh).print("{d}\n", .{k}) else {
                    complain(sh, name, "invalid signal name {s}", .{a});
                    return 2;
                }
                continue;
            };
            if (n > 128) n -= 128;
            if (n == 0 or n >= state.nsig) {
                complain(sh, name, "invalid signal number {s}", .{a});
                return 2;
            }
            try out(sh).print("{s}\n", .{state.sig_names[n]});
        }
        return 0;
    }
    if (std.mem.eql(u8, args[0], "-l")) {
        for (state.sig_names[1..], 0..) |n, k| try out(sh).print("{s}{s}", .{ if (k > 0) " " else "", n });
        try out(sh).writeByte('\n');
        return 0;
    }
    if ((std.mem.eql(u8, args[0], "-s") or (!sh.strict and std.mem.eql(u8, args[0], "-n"))) and args.len > 1) {
        sig = sigOf(sh, args[1]) orelse {
            complain(sh, name, "invalid signal name {s}", .{args[1]});
            return 2;
        };
        i = 2;
    } else if (args[0].len > 1 and args[0][0] == '-' and args[0][1] != '-') {
        sig = sigOf(sh, args[0][1..]) orelse {
            complain(sh, name, "invalid signal name {s}", .{args[0][1..]});
            return 2;
        };
        i = 1;
    } else if (std.mem.eql(u8, args[0], "--")) i = 1;
    if (i >= args.len) {
        complain(sh, name, "Usage: kill [-s sigspec | -signum | -sigspec] [pid | job]... or\nkill -l [exitstatus]", .{});
        return 2;
    }
    var st: u8 = 0;
    for (args[i..]) |p| {
        const pid = std.fmt.parseInt(i64, p, 10) catch {
            complain(sh, name, "Illegal number: {s}", .{p});
            st = 2;
            continue;
        };
        // this very process: there is no process of the shell's own to signal, so the shell ends as a signal would end it
        if (pid == sh.g.pid and sig != 0) {
            // a trap on that signal runs now (as the signal would reach the
            // shell between two commands); an ignored signal and those that
            // are ignored by default do nothing; any other ends the shell
            // as the signal would, without its EXIT trap
            if (sig < state.nsig) switch (sh.traps[sig]) {
                .cmd => |c| {
                    const saved = sh.status;
                    _ = try exec.runText(sh, c);
                    sh.status = saved;
                    continue;
                },
                .ignore => continue,
                .default => {},
            };
            if (sig == 17 or sig == 18 or sig == 23 or sig == 28) continue;
            sh.exit_status = @truncate(128 + sig);
            sh.exit_trap_done = true;
            return error.Exit;
        }
        // signal 0 only asks whether the process exists: this one does (on Windows there is no call to ask with)
        if (pid == sh.g.pid and sig == 0) continue;
        var done = false;
        for (sh.g.jobs.items) |j| if (j.pid == pid) {
            if (j.child) |*c| {
                if (c.id != null and sig != 0) {
                    c.kill(sh.g.io);
                    j.status = 128 + @as(u8, @intCast(sig));
                }
            }
            done = true;
        };
        if (done) continue;
        if (comptime builtin.os.tag != .windows and builtin.os.tag != .wasi) {
            const s: std.posix.SIG = @fromBackingInt(@intCast(@as(u32, @intCast(sig))));
            std.posix.kill(@intCast(pid), s) catch |e| {
                complain(sh, name, "{s}", .{if (e == error.PermissionDenied) "Operation not permitted" else "No such process"});
                st = 1;
            };
        } else {
            complain(sh, name, "No such process", .{});
            st = 1;
        }
    }
    return st;
}

fn waitCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash or (!sh.strict and args.len > 0 and args[0].len > 1 and args[0][0] == '-')) return misc.waitCmd(sh, args, name);
    const g = sh.g;
    if (sh.strict and args.len > 0 and args[0].len > 1 and args[0][0] == '-') {
        complain(sh, name, "Illegal option -{c}", .{args[0][1]});
        return 2;
    }
    if (args.len == 0) {
        for (g.jobs.items) |j| _ = waitJob(sh, j);
        return 0;
    }
    var st: u8 = 0;
    for (args) |a| {
        const pid = std.fmt.parseInt(i64, a, 10) catch {
            complain(sh, name, "{s}: bad number", .{a});
            return 2;
        };
        var found = false;
        for (g.jobs.items) |j| if (j.pid == pid) {
            st = waitJob(sh, j);
            found = true;
        };
        if (!found) st = 127;
    }
    return st;
}

pub fn waitJob(sh: *Shell, j: *state.Job) u8 {
    if (j.child) |*c| {
        if (c.id != null) j.status = exec.waitChild(c, sh.g.io);
    }
    return j.status orelse 0;
}

// ---------------------------------------------------------------------
// traps are delivered at exit only; see the header

// ---------------------------------------------------------------------
// cd, pwd

fn cdCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var physical = sh.opts.get(.physical);
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            'L' => physical = false,
            'P' => physical = true,
            else => {
                if (sh.bash) {
                    complain(sh, name, "{s}: invalid option", .{args[i]});
                    complain(sh, name, "usage: cd [-L|[-P [-e]]] [-@] [dir]", .{});
                    return 2;
                }
                complain(sh, name, "Illegal option {s}", .{args[i]});
                return 2;
            },
        };
        i += 1;
    }
    var print_it = false;
    var dir: []const u8 = undefined;
    if (i < args.len) {
        dir = args[i];
        if (std.mem.eql(u8, dir, "-")) {
            dir = sh.getVar("OLDPWD") orelse {
                complain(sh, name, "OLDPWD not set", .{});
                return if (sh.bash) 1 else 2;
            };
            print_it = true;
        }
    } else {
        dir = sh.getVar("HOME") orelse return 0;
        if (dir.len == 0) return 0;
    }
    const arena = sh.g.arena;
    // CDPATH: a relative directory that does not start with . or ..
    var candidates: std.ArrayList([]const u8) = .empty;
    const rel = !std.fs.path.isAbsolute(dir) and !(std.mem.eql(u8, dir, ".") or std.mem.eql(u8, dir, "..") or
        std.mem.startsWith(u8, dir, "./") or std.mem.startsWith(u8, dir, "../"));
    if (rel) {
        if (sh.getVar("CDPATH")) |cp| {
            var it = std.mem.splitScalar(u8, cp, if (state.is_windows) ';' else ':');
            while (it.next()) |d| {
                if (d.len == 0) {
                    try candidates.append(arena, dir);
                } else {
                    try candidates.append(arena, try std.mem.concat(arena, u8, &.{ d, "/", dir }));
                    print_it = true;
                }
            }
        }
    }
    if (candidates.items.len == 0) try candidates.append(arena, dir);
    var why: anyerror = error.FileNotFound;
    for (candidates.items) |cand| {
        if (changeDir(sh, cand, physical)) |e| why = e else {
            if (print_it) try out(sh).print("{s}\n", .{sh.pwd});
            return 0;
        }
    }
    // bash names the reason and ends with 1; dash says it cannot and ends with 2
    if (sh.bash) {
        complain(sh, name, "{s}: {s}", .{ dir, applet.errText(why) });
        return 1;
    }
    complain(sh, name, "can't cd to {s}", .{dir});
    return 2;
}

/// Changes the shell's directory to `target`; the error when it cannot.
pub fn changeDir(sh: *Shell, target: []const u8, physical: bool) ?anyerror {
    return changeDirE(sh, target, physical) catch |e| e;
}

fn changeDirE(sh: *Shell, target0: []const u8, physical: bool) anyerror!?anyerror {
    const arena = sh.g.arena;
    // Windows: `cd /c/Windows` is `cd C:/Windows`
    const target = if (state.is_windows) try @import("winpath.zig").drivePath(arena, target0) else target0;
    const io = sh.g.io;
    var new_dir: Io.Dir = undefined;
    var new_pwd: []const u8 = undefined;
    if (physical) {
        new_dir = sh.cwd.dir.openDir(io, target, .{}) catch |e| return e;
        const buf = try arena.alloc(u8, Io.Dir.max_path_bytes);
        const n = new_dir.realPath(io, buf) catch 0;
        new_pwd = try state.slashes(arena, buf[0..n]);
    } else {
        const logical = try std.fs.path.resolve(arena, &.{ sh.pwd, target });
        new_dir = Io.Dir.openDirAbsolute(io, logical, .{}) catch |e| return e;
        new_pwd = try state.slashes(arena, logical);
    }
    const ref = try arena.create(state.DirRef);
    ref.* = .{ .dir = new_dir, .owned = true };
    sh.cwd.release(io);
    sh.cwd = ref;
    const old = sh.pwd;
    sh.pwd = new_pwd;
    sh.setVar("OLDPWD", old) catch {};
    sh.setVar("PWD", new_pwd) catch {};
    return null;
}

fn pwdCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var physical = sh.opts.get(.physical);
    for (args) |a| {
        if (std.mem.eql(u8, a, "-P")) physical = true else if (std.mem.eql(u8, a, "-L")) physical = false else if (state.is_windows and a.len > 1 and a[0] == '-' and std.mem.indexOfNone(u8, a[1..], "LPW") == null) {
            // Windows: MSYS2's `pwd -W` (the Windows form of the path) is what pwd prints here
            // anyway (`C:/dir`); the letters may share a word (`-LW`)
            for (a[1..]) |c| {
                if (c == 'P') physical = true else if (c == 'L') physical = false;
            }
        } else {
            complain(sh, name, "Illegal option {s}", .{a});
            return 2;
        }
    }
    if (physical) {
        const buf = try sh.g.arena.alloc(u8, Io.Dir.max_path_bytes);
        const n = sh.cwd.dir.realPath(sh.g.io, buf) catch {
            complain(sh, name, "getcwd() failed", .{});
            return 1;
        };
        try out(sh).print("{s}\n", .{try state.slashes(sh.g.arena, buf[0..n])});
    } else try out(sh).print("{s}\n", .{sh.pwd});
    return 0;
}

// ---------------------------------------------------------------------
// echo, printf, test

/// `let EXPR...`: each argument is an arithmetic expression; the status is 0
/// when the last value is not 0, 1 when it is (or when an expression is bad).
fn letCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (args.len == 0) {
        complain(sh, name, "expression expected", .{});
        return 1;
    }
    var last: i64 = 0;
    for (args) |a| {
        last = (try expand.arithSoft(sh, a, name)) orelse return 1;
    }
    return if (last != 0) 0 else 1;
}

/// bash's `echo`: options `-n`, `-e`, `-E` (clusters of them, as many as come
/// first), and with `-e` the escapes `\a \b \c \e \E \f \n \r \t \v \\ \0nnn \xHH \uHHHH
/// \UHHHHHHHH`.
fn echoBash(sh: *Shell, args: []const []const u8) anyerror!u8 {
    const w = out(sh);
    var newline = true;
    var esc = sh.shopt.xpg_echo;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (a.len < 2 or a[0] != '-') break;
        var ok = true;
        for (a[1..]) |c| if (c != 'n' and c != 'e' and c != 'E') {
            ok = false;
        };
        if (!ok) break;
        for (a[1..]) |c| switch (c) {
            'n' => newline = false,
            'e' => esc = true,
            else => esc = false,
        };
    }
    for (args[i..], 0..) |a, k| {
        if (k > 0) try w.writeByte(' ');
        if (!esc) {
            try w.writeAll(a);
            continue;
        }
        var j: usize = 0;
        while (j < a.len) : (j += 1) {
            const c = a[j];
            if (c != '\\' or j + 1 == a.len) {
                try w.writeByte(c);
                continue;
            }
            j += 1;
            switch (a[j]) {
                'a' => try w.writeByte(7),
                'b' => try w.writeByte(8),
                'c' => return 0,
                'e', 'E' => try w.writeByte(27),
                'f' => try w.writeByte(12),
                'n' => try w.writeByte('\n'),
                'r' => try w.writeByte('\r'),
                't' => try w.writeByte('\t'),
                'v' => try w.writeByte(11),
                '\\' => try w.writeByte('\\'),
                '0' => {
                    var v: u32 = 0;
                    var cnt: usize = 0;
                    while (cnt < 3 and j + 1 < a.len and a[j + 1] >= '0' and a[j + 1] <= '7') : (cnt += 1) {
                        j += 1;
                        v = v * 8 + (a[j] - '0');
                    }
                    try w.writeByte(@truncate(v));
                },
                'x', 'u', 'U' => {
                    const kind = a[j];
                    const max: usize = switch (kind) {
                        'x' => 2,
                        'u' => 4,
                        else => 8,
                    };
                    var v: u32 = 0;
                    var cnt: usize = 0;
                    while (cnt < max and j + 1 < a.len) : (cnt += 1) {
                        const d = std.fmt.charToDigit(a[j + 1], 16) catch break;
                        v = v *% 16 +% d;
                        j += 1;
                    }
                    if (cnt == 0) {
                        try w.writeByte('\\');
                        try w.writeByte(kind);
                    } else if (kind == 'x') {
                        try w.writeByte(@truncate(v));
                    } else if (v < 0x80) {
                        try w.writeByte(@truncate(v));
                    } else if (state.shellUtf8(sh) and v <= 0x10FFFF) {
                        var buf: [4]u8 = undefined;
                        const len = std.unicode.utf8Encode(@intCast(v), &buf) catch 0;
                        try w.writeAll(buf[0..len]);
                    } else if (kind == 'u') {
                        try w.print("\\u{X:0>4}", .{v});
                    } else try w.print("\\U{X:0>8}", .{v});
                },
                else => {
                    try w.writeByte('\\');
                    try w.writeByte(a[j]);
                },
            }
        }
    }
    if (newline) try w.writeByte('\n');
    return 0;
}

fn echoCmd(sh: *Shell, args: []const []const u8, _: []const u8) anyerror!u8 {
    // Windows: sh's echo is bash's too (-n -e -E, no escapes without -e), as the
    // sh of MSYS2 (bash) and of busybox for Windows: dash's echo would read the
    // backslashes of a Windows path as escapes (`echo C:\new\code` ends at `\c`)
    // (the strict switch keeps dash's echo there too: it is dash and nothing else)
    if (sh.bash or (state.is_windows and !sh.strict)) return echoBash(sh, args);
    const w = out(sh);
    var rest = args;
    var newline = true;
    if (rest.len > 0 and std.mem.eql(u8, rest[0], "-n")) {
        newline = false;
        rest = rest[1..];
    }
    for (rest, 0..) |a, k| {
        if (k > 0) try w.writeByte(' ');
        var i: usize = 0;
        while (i < a.len) : (i += 1) {
            const c = a[i];
            if (c != '\\' or i + 1 == a.len) {
                try w.writeByte(c);
                continue;
            }
            i += 1;
            switch (a[i]) {
                'a' => try w.writeByte(7),
                'b' => try w.writeByte(8),
                'c' => return 0,
                'e' => try w.writeByte(27),
                'f' => try w.writeByte(12),
                'n' => try w.writeByte('\n'),
                'r' => try w.writeByte('\r'),
                't' => try w.writeByte('\t'),
                'v' => try w.writeByte(11),
                '\\' => try w.writeByte('\\'),
                '0'...'7' => {
                    // \0 and up to three more digits, or this digit and up to two more
                    var v: u32 = a[i] - '0';
                    var cnt: usize = 0;
                    const max: usize = if (a[i] == '0') 3 else 2;
                    if (a[i] == '0') v = 0;
                    while (cnt < max and i + 1 < a.len and a[i + 1] >= '0' and a[i + 1] <= '7') : (cnt += 1) {
                        i += 1;
                        v = v * 8 + (a[i] - '0');
                    }
                    try w.writeByte(@truncate(v));
                },
                else => {
                    try w.writeByte('\\');
                    try w.writeByte(a[i]);
                },
            }
        }
    }
    if (newline) try w.writeByte('\n');
    return 0;
}

fn printfCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sprintf.wantsBash(sh, args)) return sprintf.run(sh, args, name);
    // dash's printf has options: all of them are illegal (`--` ends them)
    if (sh.strict and args.len > 0 and args[0].len >= 2 and args[0][0] == '-' and !std.mem.eql(u8, args[0], "--")) {
        // (printf is not a special built-in: the shell goes on)
        if (args[0][1] == '-') {
            complain(sh, name, "Illegal option --", .{});
            return 2;
        }
        complain(sh, name, "Illegal option -{c}", .{args[0][1]});
        return 2;
    }
    const env = try sh.envMap();
    var ctx = exec.makeCtx(sh, name, env);
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    ctx.arena = scratch.allocator();
    if (sh.strict) {
        ctx.name = try std.fmt.allocPrint(sh.g.arena, "{s}: {d}: {s}", .{ sh.name0, sh.lineno, name });
        return @import("printf.zig").runDash(&ctx, args);
    }
    return @import("printf.zig").run(&ctx, args);
}

fn testCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const env = try sh.envMap();
    var ctx = exec.makeCtx(sh, name, env);
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    ctx.arena = scratch.allocator();
    const t = @import("test.zig");
    if (sh.strict) {
        // dash's messages start with the shell's name and line
        ctx.name = try std.fmt.allocPrint(sh.g.arena, "{s}: {d}: {s}", .{ sh.name0, sh.lineno, name });
        return if (name[0] == '[') t.runBracketDash(&ctx, args) else t.runDash(&ctx, args);
    }
    if (name[0] == '[') return t.runBracket(&ctx, args);
    return t.run(&ctx, args);
}

// ---------------------------------------------------------------------
// read, getopts

fn isIfs(ifs: []const u8, c: u8) bool {
    return std.mem.indexOfScalar(u8, ifs, c) != null;
}

fn isIfsWs(ifs: []const u8, c: u8) bool {
    return (c == ' ' or c == '\t' or c == '\n') and isIfs(ifs, c);
}

fn readCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash or (!sh.strict and shread.needsBash(args))) return shread.run(sh, args, name);
    var raw = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        const cluster = args[i][1..];
        for (cluster, 0..) |c, k| switch (c) {
            'r' => raw = true,
            // the prompt is shown only by an interactive shell, which this is not
            'p' => {
                if (k + 1 == cluster.len) {
                    i += 1;
                    if (i >= args.len) {
                        complain(sh, name, "-p: option requires an argument", .{});
                        return 2;
                    }
                }
                break;
            },
            else => {
                complain(sh, name, "Illegal option -{c}", .{c});
                return 2;
            },
        };
    }
    const names = args[i..];
    if (names.len == 0) {
        complain(sh, name, "arg count", .{});
        return 2;
    }
    for (names) |n| if (!state.isName(n)) {
        complain(sh, name, "{s}: bad variable name", .{n});
        return 2;
    };
    const arena = sh.g.arena;
    const r = sh.reader(0);
    var bytes: std.ArrayList(u8) = .empty;
    var esc: std.ArrayList(u8) = .empty;
    var got_newline = false;
    while (true) {
        const c = r.takeByte() catch break;
        if (c == '\n') {
            got_newline = true;
            break;
        }
        if (c == '\\' and !raw) {
            const d = r.takeByte() catch break;
            if (d == '\n') continue;
            try bytes.append(arena, d);
            try esc.append(arena, 1);
            continue;
        }
        try bytes.append(arena, c);
        try esc.append(arena, 0);
    }
    const ifs = sh.getVar("IFS") orelse " \t\n";
    const line = bytes.items;
    const q = esc.items;
    var pos: usize = 0;
    // leading IFS white space
    while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
    for (names, 0..) |n, k| {
        var value: []const u8 = "";
        if (k == names.len - 1) {
            var end = line.len;
            while (end > pos and q[end - 1] == 0 and isIfsWs(ifs, line[end - 1])) end -= 1;
            value = line[pos..end];
            // one field and its delimiter, the delimiter ending the line: the delimiter goes
            var j = pos;
            while (j < line.len and !(q[j] == 0 and isIfs(ifs, line[j]))) j += 1;
            if (j < line.len) {
                var e = j;
                while (e < line.len and q[e] == 0 and isIfsWs(ifs, line[e])) e += 1;
                if (e < line.len and q[e] == 0 and isIfs(ifs, line[e])) {
                    e += 1;
                    while (e < line.len and q[e] == 0 and isIfsWs(ifs, line[e])) e += 1;
                }
                if (e == line.len) value = line[pos..j];
            }
            pos = line.len;
        } else if (pos < line.len) {
            var j = pos;
            while (j < line.len and !(q[j] == 0 and isIfs(ifs, line[j]))) j += 1;
            value = line[pos..j];
            pos = j;
            if (pos < line.len) {
                // the delimiter: white space, then perhaps one other IFS character and white space
                while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
                if (pos < line.len and q[pos] == 0 and isIfs(ifs, line[pos]) and !isIfsWs(ifs, line[pos])) {
                    pos += 1;
                    while (pos < line.len and q[pos] == 0 and isIfsWs(ifs, line[pos])) pos += 1;
                }
            }
        }
        sh.setVar(n, value) catch |e| switch (e) {
            error.ReadOnly => {
                complain(sh, name, "{s}: is read only", .{n});
                return 2;
            },
            else => |other| return other,
        };
    }
    return if (got_newline) 0 else 1;
}

fn getoptsCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (args.len < 2) {
        complain(sh, name, "usage: getopts optstring var [arg]", .{});
        return 2;
    }
    const optstring = args[0];
    const var_name = args[1];
    if (!state.isName(var_name)) {
        complain(sh, name, "{s}: bad variable name", .{var_name});
        return 2;
    }
    const list: []const []const u8 = if (args.len > 2) args[2..] else sh.params;
    const arena = sh.g.arena;
    const silent = optstring.len > 0 and optstring[0] == ':';
    const cur = sh.getVar("OPTIND") orelse "1";
    if (!std.mem.eql(u8, cur, sh.optind_set)) sh.optpos = 0;
    var optind: usize = std.fmt.parseInt(usize, cur, 10) catch 1;
    // Inside a cluster ("-ab") dash reports the index of the next argument
    // already; the true position is one less (see `reported` below). bash does not.
    if (sh.optpos != 0 and optind > 1 and !sh.bash) optind -= 1;
    if (optind < 1) optind = 1;
    var found = false;
    var optchar: u8 = '?';
    var optarg: ?[]const u8 = null;
    scan: {
        if (optind > list.len) break :scan;
        const arg = list[optind - 1];
        if (sh.optpos == 0) {
            if (arg.len < 2 or arg[0] != '-') break :scan;
            if (std.mem.eql(u8, arg, "--")) {
                optind += 1;
                break :scan;
            }
            sh.optpos = 1;
        }
        const c = arg[sh.optpos];
        sh.optpos += 1;
        const at_end = sh.optpos >= arg.len;
        found = true;
        const spec = if (c == ':') null else std.mem.indexOfScalar(u8, optstring, c);
        if (spec == null) {
            optchar = '?';
            if (silent) optarg = try arena.dupe(u8, &.{c}) else sh.writer(2).print("Illegal option -{c}\n", .{c}) catch {};
            if (at_end) {
                optind += 1;
                sh.optpos = 0;
            }
            break :scan;
        }
        const needs = spec.? + 1 < optstring.len and optstring[spec.? + 1] == ':';
        if (!needs) {
            optchar = c;
            optarg = "";
            if (at_end) {
                optind += 1;
                sh.optpos = 0;
            }
            break :scan;
        }
        if (!at_end) {
            optchar = c;
            optarg = arg[sh.optpos..];
            optind += 1;
            sh.optpos = 0;
        } else if (optind < list.len) {
            optchar = c;
            optarg = list[optind];
            optind += 2;
            sh.optpos = 0;
        } else {
            if (silent) {
                optchar = ':';
                optarg = try arena.dupe(u8, &.{c});
            } else {
                optchar = '?';
                sh.writer(2).print("No arg for -{c} option\n", .{c}) catch {};
            }
            optind += 1;
            sh.optpos = 0;
        }
    }
    if (!found) sh.optpos = 0;
    const reported = if (sh.optpos != 0 and !sh.bash) optind + 1 else optind;
    const ind = try std.fmt.allocPrint(arena, "{d}", .{reported});
    sh.setVar("OPTIND", ind) catch {};
    sh.optind_set = ind;
    sh.setVar(var_name, try arena.dupe(u8, &.{optchar})) catch {};
    if (optarg) |a| sh.setVar("OPTARG", a) catch {} else sh.unsetVar("OPTARG") catch {};
    return if (found) 0 else 1;
}

// ---------------------------------------------------------------------
// command, type

pub const Desc = union(enum) { keyword, alias: []const u8, special, func, builtin, program: []const u8, none };

pub fn describe(sh: *Shell, name: []const u8) anyerror!Desc {
    if (isKeywordFor(sh, name)) return .keyword;
    if (sh.g.aliases.get(name)) |v| return .{ .alias = v };
    const r = try exec.resolve(sh, name, false);
    return switch (r) {
        .special => .special,
        .func => .func,
        .builtin => .builtin,
        .applet => blk: {
            if (try exec.findInPath(sh, name)) |p| break :blk .{ .program = p };
            break :blk .builtin;
        },
        .program => |p| .{ .program = p },
        .none => .none,
    };
}

fn commandCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var mode: u8 = 0;
    var default_path = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            'v', 'V' => mode = c,
            'p' => default_path = true,
            else => {
                complain(sh, name, "Illegal option -{c}", .{c});
                return 2;
            },
        };
    }
    if (i >= args.len) return 0;
    if (mode != 0 and sh.bash) return misc.commandInfo(sh, mode, args[i..], default_path, name);
    const n = args[i];
    if (mode == 0) {
        const r = try exec.resolve(sh, n, true);
        switch (r) {
            .none => {
                exec.notFound(sh, n);
                return 127;
            },
            else => return exec.dispatch(sh, r, args[i..], false),
        }
    }
    const d = try describe(sh, n);
    const w = out(sh);
    if (mode == 'v') {
        switch (d) {
            .none => return 127,
            .alias => |v| try w.print("alias {s}={s}\n", .{ n, try quote(sh.g.arena, v) }),
            .program => |p| try w.print("{s}\n", .{p}),
            else => try w.print("{s}\n", .{n}),
        }
        return 0;
    }
    return printType(sh, n, d);
}

pub fn printType(sh: *Shell, n: []const u8, d: Desc) anyerror!u8 {
    const w = out(sh);
    switch (d) {
        .keyword => try w.print("{s} is a shell keyword\n", .{n}),
        .alias => |v| try w.print("{s} is an alias for {s}\n", .{ n, v }),
        .special => try w.print("{s} is a special shell builtin\n", .{n}),
        .func => try w.print("{s} is a shell function\n", .{n}),
        .builtin => try w.print("{s} is a shell builtin\n", .{n}),
        .program => |p| try w.print("{s} is {s}\n", .{ n, p }),
        .none => {
            // bash: the message is on standard error and the status 1
            if (sh.bash) {
                sh.say("type: {s}: not found", .{n});
                return 1;
            }
            try w.print("{s}: not found\n", .{n});
            return 127;
        },
    }
    return 0;
}

fn typeCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    if (sh.bash) return misc.typeCmd(sh, args, name);
    var st: u8 = 0;
    for (args) |n| {
        const r = try printType(sh, n, try describe(sh, n));
        if (r != 0) st = r;
    }
    return st;
}

// ---------------------------------------------------------------------
// umask, alias

fn umaskCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var symbolic = false;
    var as_command = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-' and (std.mem.eql(u8, args[i], "-S") or (!sh.strict and std.mem.indexOfNone(u8, args[i][1..], "pS") == null))) : (i += 1) {
        for (args[i][1..]) |c| if (c == 'S') {
            symbolic = true;
        } else {
            as_command = true;
        };
    }
    const mask = sh.umask_cur;
    if (i == args.len) {
        const w = out(sh);
        if (as_command) try w.writeAll(if (symbolic) "umask -S " else "umask ");
        if (symbolic) {
            const allowed = ~mask & 0o777;
            const sym = fsmode.symbolic(allowed);
            const a = sh.g.arena;
            try w.print("u={s},g={s},o={s}\n", .{ try triple(a, sym[0..3]), try triple(a, sym[3..6]), try triple(a, sym[6..9]) });
        } else try w.print("{o:0>4}\n", .{mask});
        return 0;
    }
    const text = args[i];
    if (sh.strict and text.len > 1 and text[0] == '-') {
        complain(sh, name, "Illegal option -{c}", .{text[1]});
        return 2;
    }
    var new_mask: u32 = undefined;
    if (isNumber(text)) {
        new_mask = std.fmt.parseInt(u32, text, 8) catch {
            if (sh.bash) {
                complain(sh, name, "{s}: octal number out of range", .{text});
                return 1;
            }
            complain(sh, name, "Illegal number: {s}", .{text});
            return 2;
        };
        if (new_mask > 0o777) {
            if (sh.bash) {
                complain(sh, name, "{s}: octal number out of range", .{text});
                return 1;
            }
            complain(sh, name, "Illegal number: {s}", .{text});
            return 2;
        }
    } else {
        const spec = fsmode.parse(sh.g.arena, text) catch {
            complain(sh, name, "Illegal mode: {s}", .{text});
            return 2;
        };
        const allowed = fsmode.apply(spec, ~mask & 0o777, false, 0);
        new_mask = ~allowed & 0o777;
    }
    _ = fsmode.setUmask(new_mask);
    sh.umask_cur = new_mask;
    return 0;
}

/// A triple of a symbolic mode without its dashes ("r-x" is "rx").
fn triple(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (s) |c| if (c != '-') try o.append(arena, c);
    return o.items;
}

/// An alias value as `alias` lists it: dash's quoting, bash's (`'\''`) under bash.
fn aliasQuote(sh: *Shell, v: []const u8, bash_form: bool) Allocator.Error![]const u8 {
    if (!bash_form) return quote(sh.g.arena, v);
    var o: std.ArrayList(u8) = .empty;
    try o.append(sh.g.arena, '\'');
    for (v) |c| {
        if (c == '\'') try o.appendSlice(sh.g.arena, "'\\''") else try o.append(sh.g.arena, c);
    }
    try o.append(sh.g.arena, '\'');
    return o.items;
}

fn aliasCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const g = sh.g;
    if (args.len == 0 or (!sh.strict and args.len == 1 and std.mem.eql(u8, args[0], "-p"))) {
        const keys = try g.arena.dupe([]const u8, g.aliases.keys());
        std.mem.sortUnstable([]const u8, keys, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        // `alias -p` is bash's (dash has no option): it lists the commands
        const bash_form = sh.bash or args.len > 0;
        for (keys) |k| try out(sh).print("{s}{s}={s}\n", .{ if (bash_form) "alias " else "", k, try aliasQuote(sh, g.aliases.get(k).?, bash_form) });
        return 0;
    }
    var st: u8 = 0;
    for (args) |a| {
        if (std.mem.indexOfScalar(u8, a, '=')) |eq| {
            try g.aliases.put(g.arena, try g.arena.dupe(u8, a[0..eq]), try g.arena.dupe(u8, a[eq + 1 ..]));
        } else if (g.aliases.get(a)) |v| {
            try out(sh).print("{s}{s}={s}\n", .{ if (sh.bash) "alias " else "", a, try aliasQuote(sh, v, sh.bash) });
        } else {
            complain(sh, name, "{s}: not found", .{a});
            st = 1;
        }
    }
    return st;
}

fn unaliasCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var st: u8 = 0;
    for (args) |a| {
        if (std.mem.eql(u8, a, "-a")) {
            sh.g.aliases.clearRetainingCapacity();
        } else if (!sh.g.aliases.orderedRemove(a)) {
            complain(sh, name, "{s}: not found", .{a});
            st = 1;
        }
    }
    return st;
}

// ---------------------------------------------------------------------
// tests (the bulk is testdata/sh_builtin.in, checked against dash)

const tu = @import("sh_testutil.zig");

test "echo: -n only first, escapes always" {
    if (state.is_windows) return error.SkipZigTest; // sh's echo is bash's there (echoCmd; sh_win.cases)
    try tu.expectOut("echo -n a; echo b; echo -n -n x; echo; echo -e a", "ab\n-n x\n-e a\n");
    try tu.expectOut("echo 'a\\tb\\\\c\\0101\\101\\12' | tr '\\001' X", "a\tb\\cAA\n\n");
    try tu.expectOut("echo 'x\\cy'; echo z", "xz\n");
}

test "read: IFS splitting and the last variable" {
    try tu.expectOut("echo 'a  b   c' | { read x y; echo \"[$x][$y]\"; }", "[a][b   c]\n");
    try tu.expectOut("echo 'a:b:' | { IFS=: read x y; echo \"[$x][$y]\"; }", "[a][b]\n");
    try tu.expectOut("echo 'a:b::' | { IFS=: read x y; echo \"[$x][$y]\"; }", "[a][b::]\n");
    try tu.expectOut("printf 'x\\\\\\ny\\n' | { read v; echo \"[$v]\"; }", "[xy]\n");
    try tu.expectOut("printf 'x\\\\\\ny\\n' | { read -r v; echo \"[$v]\"; }", "[x\\]\n");
    try tu.expectOut("printf 'abc' | { read v; echo \"$? $v\"; }", "1 abc\n");
}

test "getopts" {
    try tu.expectOut("set -- -a -b v rest; while getopts ab: o; do echo \"$o ${OPTARG-u} $OPTIND\"; done; shift $((OPTIND-1)); echo $@", "a  2\nb v 4\nrest\n");
    try tu.expectOut("set -- -z; getopts :a o; echo \"$o $OPTARG\"", "? z\n");
}

test "cd and pwd keep the logical path" {
    try tu.expectOut("mkdir -p a/b; cd a/b; pwd | wc -c | tr -d ' ' > /dev/null; cd ..; ls; cd -P b; cd /; cd - > /dev/null; echo ${PWD##*/}", "b\nb\n");
}

test "umask, export -p, readonly, unset" {
    try tu.expectOut("umask 022; umask; umask -S; umask u=rwx,g=,o=; umask", "0022\nu=rwx,g=rx,o=rx\n0077\n");
    try tu.expectOut("export a=1; readonly b=2; export -p | while read l; do case $l in 'export a='*) echo \"$l\";; esac; done; readonly -p | while read l; do case $l in 'readonly b='*) echo \"$l\";; esac; done", "export a='1'\nreadonly b='2'\n");
    try tu.expectStatus("readonly r=1; unset r; echo no", "", 2);
}

test "type, command -v and the lookup of a name" {
    try tu.expectOut("f() { :; }; type f echo break if", "f is a shell function\necho is a shell builtin\nbreak is a special shell builtin\nif is a shell keyword\n");
    try tu.expectOut("command -v echo; command -v nonesuch; echo $?", "echo\n127\n");
}

test "trap lists what is stored and only EXIT is delivered" {
    try tu.expectOut("trap 'echo x' INT; trap '' HUP; trap", "trap -- '' HUP\ntrap -- 'echo x' INT\n");
    try tu.expectOut("trap 'echo x' INT; trap - INT; trap", "");
}
