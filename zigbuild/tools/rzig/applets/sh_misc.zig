//! The built-ins of bash that a script meets and dash has not, or has differently:
//! `builtin`, `enable`, `caller`, `help`, `history`, `fc`, `bind`, `complete`,
//! `compgen`, `compopt`, `disown`, `suspend`, `logout`, `hash` and `type` and
//! `command -v/-V` in bash's forms, `wait -n`, and the options of `exec`. All of
//! them answer in a script as a bash that has no job control and no line editing
//! does (statuses and standard output were compared with bash 5.3), never with
//! "not found".
//!
//! What differs from bash, on purpose:
//!
//! - `help` prints a short text for a built-in (`NAME: NAME [arg ...]`) and not bash's
//!   manual page; the listing of all of them is one name to a line.
//! - `history`, `fc` and `bind` have nothing to show (no history, no line editing):
//!   `history` and `fc -l` print nothing and succeed, `fc` and `fc -s` say there is no
//!   command, `bind` says line editing is off (on standard error) and succeeds.
//! - `complete` stores the specifications and lists them (`complete -p`), `compgen`
//!   makes the lists of `-W -A -b -k -v -c -a -f -d -e` with `-P` and `-S`; nothing
//!   uses a specification (no completion); `compopt` fails as bash does outside a
//!   completion function.
//! - `jobs` lists nothing and `fg`, `bg` say there is no job control; `disown` takes
//!   a job off the list of `wait`; `suspend` says it cannot (with `-f` it does
//!   nothing); `logout` says this is not a login shell.
//! - `hash` keeps the table and lists it as bash does; commands are not looked up
//!   through it (the lookup is made every time) and a hit counts only
//!   what `hash NAME` found.
//! - `enable` lists the built-ins; `enable -n NAME` says it cannot disable one (status
//!   1); `enable NAME` of a built-in succeeds; loading files is not there.
//! - `type -a` lists every directory of PATH that has the name; an applet that is not
//!   a file of PATH is a built-in (as this shell has always said).
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const exec = @import("sh_exec.zig");
const bi = @import("sh_builtin.zig");
const vars = @import("sh_vars.zig");
const print = @import("sh_print.zig");
const decl = @import("sh_decl.zig");
const Shell = state.Shell;

fn complain(sh: *Shell, name: []const u8, comptime fmt: []const u8, args: anytype) void {
    sh.say("{s}: " ++ fmt, .{name} ++ args);
}

fn out(sh: *Shell) *Io.Writer {
    return sh.writer(1);
}

/// What bash lists as its built-ins.
pub const builtin_names = [_][]const u8{
    ".",       ":",       "[",         "alias",    "bg",       "bind",    "break",   "builtin", "caller",  "cd",
    "command", "compgen", "complete",  "compopt",  "continue", "declare", "dirs",    "disown",  "echo",    "enable",
    "eval",    "exec",    "exit",      "export",   "false",    "fc",      "fg",      "getopts", "hash",    "help",
    "history", "jobs",    "kill",      "let",      "local",    "logout",  "mapfile", "popd",    "printf",  "pushd",
    "pwd",     "read",    "readarray", "readonly", "return",   "set",     "shift",   "shopt",   "source",  "suspend",
    "test",    "times",   "trap",      "true",     "type",     "typeset", "ulimit",  "umask",   "unalias", "unset",
    "wait",
};

const special_names = [_][]const u8{ ".", ":", "break", "continue", "eval", "exec", "exit", "export", "readonly", "return", "set", "shift", "source", "times", "trap", "unset" };

/// bash's reserved words in the order `compgen -k` lists them.
const keyword_names = [_][]const u8{ "if", "then", "else", "elif", "fi", "case", "esac", "for", "select", "while", "until", "do", "done", "in", "function", "time", "{", "}", "!", "[[", "]]", "coproc" };

fn isBuiltinName(name: []const u8) bool {
    for (builtin_names) |b| if (std.mem.eql(u8, b, name)) return true;
    return false;
}

// ---------------------------------------------------------------------
// builtin, enable

pub fn builtinCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var a = args;
    if (a.len > 0 and std.mem.eql(u8, a[0], "--")) a = a[1..];
    if (a.len == 0) return 0;
    if (a[0].len > 1 and a[0][0] == '-') {
        complain(sh, name, "{s}: invalid option", .{a[0]});
        sh.writer(2).writeAll("builtin: usage: builtin [shell-builtin [arg ...]]\n") catch {};
        return 2;
    }
    const d = bi.find(a[0]) orelse {
        complain(sh, name, "{s}: not a shell builtin", .{a[0]});
        return 1;
    };
    if (sh.g.disabled.contains(a[0])) {
        complain(sh, name, "{s}: not a shell builtin", .{a[0]});
        return 1;
    }
    return exec.dispatch(sh, if (d.special) .{ .special = d } else .{ .builtin = d }, a, false);
}

pub fn enableCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var disable = false;
    var all = false;
    var special_only = false;
    var print_list = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            'n' => disable = true,
            'a' => all = true,
            's' => special_only = true,
            'p' => print_list = true,
            'd', 'f' => {
                if (c == 'd' and i + 1 >= args.len) {
                    complain(sh, name, "-d: option requires an argument", .{});
                    return 2;
                }
                // dynamically loaded built-ins: there are none here
                const nm = if (i + 1 < args.len) args[i + 1] else "";
                complain(sh, name, "{s}: {s}", .{ nm, if (c == 'd') "not dynamically loaded" else "cannot open shared object" });
                return 1;
            },
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("enable: usage: enable [-a] [-dnps] [-f filename] [name ...]\n") catch {};
                return 2;
            },
        };
    }
    const names = args[i..];
    const w = out(sh);
    if (names.len == 0) {
        const list: []const []const u8 = if (special_only) &special_names else &builtin_names;
        for (list) |b| {
            const off = sh.g.disabled.contains(b);
            if (disable and !off) continue;
            if (!disable and !all and off) continue;
            if (all) try w.print("enable {s}{s}\n", .{ if (off) "-n " else "", b }) else if (disable) try w.print("enable -n {s}\n", .{b}) else try w.print("enable {s}\n", .{b});
        }
        return 0;
    }
    var st: u8 = 0;
    for (names) |n| {
        if (!isBuiltinName(n)) {
            complain(sh, name, "{s}: not a shell builtin", .{n});
            st = 1;
            continue;
        }
        if (disable) {
            complain(sh, name, "{s}: disabling a built-in is not supported", .{n});
            st = 1;
        }
    }
    return st;
}

// ---------------------------------------------------------------------
// caller, help, history, fc, bind, jobs and friends

pub fn callerCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    // the call stack, whatever the name of the shell (the variables are bash's, the built-in is too)
    const lineno = (try vars.dynArray(sh, "BASH_LINENO")) orelse return 1;
    const source = try vars.dynArray(sh, "BASH_SOURCE");
    const funcs = try vars.dynArray(sh, "FUNCNAME");
    var n: i64 = 0;
    const has_expr = args.len > 0;
    if (has_expr) {
        n = std.fmt.parseInt(i64, args[0], 10) catch {
            complain(sh, name, "{s}: invalid number", .{args[0]});
            return 2;
        };
        if (n < 0) return 1;
    }
    const line = lineno.getIdx(n) orelse return 1;
    const file: []const u8 = if (source) |s| (s.getIdx(n + 1) orelse "NULL") else "NULL";
    const w = out(sh);
    if (!has_expr) {
        try w.print("{s} {s}\n", .{ line, if (file.len == 0) "NULL" else file });
        return 0;
    }
    const fname = (if (funcs) |f| f.getIdx(n + 1) else null) orelse return 1;
    try w.print("{s} {s} {s}\n", .{ line, fname, if (file.len == 0) "NULL" else file });
    return 0;
}

pub fn helpCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const w = out(sh);
    var rest = args;
    var short = false;
    var desc = false;
    while (rest.len > 0 and rest[0].len > 1 and rest[0][0] == '-') {
        if (std.mem.eql(u8, rest[0], "--")) {
            rest = rest[1..];
            break;
        }
        for (rest[0][1..]) |c| switch (c) {
            's' => short = true,
            'd', 'm' => desc = true,
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("help: usage: help [-dms] [pattern ...]\n") catch {};
                return 2;
            },
        };
        rest = rest[1..];
    }
    if (rest.len == 0) {
        try w.print("GNU bash, version {s} ({s})\n", .{ state.bash_version, state.bashMachine() });
        try w.writeAll("These shell commands are defined internally.  Type `help' to see this list.\nType `help name' to find out more about the function `name'.\nUse `info bash' to find out more about the shell in general.\nUse `man -k' or `info' to find out more about commands not in this list.\n\nA star (*) next to a name means that the command is disabled.\n\n");
        for (builtin_names) |b| try w.print("{s}\n", .{b});
        return 0;
    }
    var st: u8 = 0;
    for (rest) |pat| {
        var found = false;
        for (builtin_names) |b| {
            if (!std.mem.eql(u8, b, pat) and !(std.mem.indexOfAny(u8, pat, "*?[") != null and @import("fnmatch.zig").match(pat, b, .{}))) continue;
            found = true;
            if (desc) try w.print("{s} - Shell builtin\n", .{b}) else if (short) try w.print("{s}: {s} [arg ...]\n", .{ b, b }) else try w.print("{s}: {s} [arg ...]\n    Shell builtin.\n    \n", .{ b, b });
        }
        if (!found) {
            complain(sh, name, "no help topics match `{s}'.  Try `help help' or `man -k {s}' or `info {s}'.", .{ pat, pat, pat });
            st = 1;
        }
    }
    return st;
}

pub fn historyCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    for (args, 0..) |a, k| {
        if (std.mem.eql(u8, a, "-d")) {
            // there is no history: no position is in range
            complain(sh, name, "{s}: history position out of range", .{if (k + 1 < args.len) args[k + 1] else ""});
            return 1;
        }
        if (a.len > 0 and a[0] == '-') {
            for (a[1..]) |c| if (std.mem.indexOfScalar(u8, "cdanrwps", c) == null and !std.ascii.isDigit(c)) {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("history: usage: history [-c] [-d offset] [n] or history -anrw [filename] or history -ps arg [arg...]\n") catch {};
                return 2;
            };
            continue;
        }
        if (a.len > 0 and !std.ascii.isDigit(a[0])) {
            // history FILE and the like are arguments of an option; a bare word is not a count
            if (args.len == 1) {
                complain(sh, name, "{s}: numeric argument required", .{a});
                return 1;
            }
        }
    }
    return 0;
}

pub fn fcCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var list = false;
    for (args) |a| if (a.len > 1 and a[0] == '-') {
        for (a[1..]) |c| switch (c) {
            'l' => list = true,
            'n', 'r', 'e', 's' => {},
            else => if (!std.ascii.isDigit(c)) {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("fc: usage: fc [-e ename] [-lnr] [first] [last] or fc -s [pat=rep] [command]\n") catch {};
                return 2;
            },
        };
    };
    if (list) return 0;
    // `fc` alone has no history to edit and says nothing; `fc -s` has no command to run again
    var redo = false;
    for (args) |a| if (std.mem.eql(u8, a, "-s")) {
        redo = true;
    };
    if (!redo) return 0;
    complain(sh, name, "no command found", .{});
    return 1;
}

pub fn bindCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    _ = args;
    complain(sh, name, "warning: line editing not enabled", .{});
    return 0;
}

pub fn disownCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const g = sh.g;
    var all = false;
    var rest = args;
    while (rest.len > 0 and rest[0].len > 1 and rest[0][0] == '-') {
        if (std.mem.eql(u8, rest[0], "--")) {
            rest = rest[1..];
            break;
        }
        for (rest[0][1..]) |c| switch (c) {
            'a', 'r' => all = true,
            'h' => {},
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("disown: usage: disown [-h] [-ar] [jobspec ... | pid ...]\n") catch {};
                return 2;
            },
        };
        rest = rest[1..];
    }
    if (all) {
        g.jobs.clearRetainingCapacity();
        return 0;
    }
    if (rest.len == 0) {
        if (g.jobs.items.len == 0) {
            complain(sh, name, "current: no such job", .{});
            return 1;
        }
        _ = g.jobs.pop();
        return 0;
    }
    var st: u8 = 0;
    for (rest) |a| {
        var idx: ?usize = null;
        if (a.len > 1 and a[0] == '%') {
            const n = std.fmt.parseInt(usize, a[1..], 10) catch 0;
            if (n >= 1 and n <= g.jobs.items.len) idx = n - 1;
        } else if (std.fmt.parseInt(i64, a, 10)) |pid| {
            for (g.jobs.items, 0..) |j, k| if (j.pid == pid) {
                idx = k;
            };
        } else |_| {}
        if (idx) |k| {
            _ = g.jobs.orderedRemove(k);
        } else {
            complain(sh, name, "{s}: no such job", .{a});
            st = 1;
        }
    }
    return st;
}

pub fn suspendCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    for (args) |a| if (std.mem.eql(u8, a, "-f")) return 0;
    complain(sh, name, "cannot suspend: no job control", .{});
    return 1;
}

pub fn logoutCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    _ = args;
    complain(sh, name, "not login shell: use `exit'", .{});
    return 1;
}

pub fn noJobBash(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    _ = args;
    complain(sh, name, "no job control", .{});
    return 1;
}

// ---------------------------------------------------------------------
// complete, compgen, compopt

fn lessSpec(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

pub fn completeCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const g = sh.g;
    var list = args.len == 0;
    var remove = false;
    var i: usize = 0;
    var spec: std.ArrayList(u8) = .empty;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        if (std.mem.eql(u8, a, "-p")) {
            list = true;
            continue;
        }
        if (std.mem.eql(u8, a, "-r")) {
            remove = true;
            continue;
        }
        if (std.mem.eql(u8, a, "-D") or std.mem.eql(u8, a, "-E") or std.mem.eql(u8, a, "-I")) continue;
        // an option with an argument: -W list, -F func, -C cmd, -A action, -o opt, -G glob, -P -S -X
        if (a.len == 2 and std.mem.indexOfScalar(u8, "WFCAoGPSX", a[1]) != null) {
            if (i + 1 >= args.len) {
                complain(sh, name, "{s}: option requires an argument", .{a});
                return 2;
            }
            const v = args[i + 1];
            var plain = v.len > 0;
            for (v) |c| if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "_./:+@%=,-", c) != null)) {
                plain = false;
            };
            if (plain) try spec.print(g.arena, " {s} {s}", .{ a, v }) else try spec.print(g.arena, " {s} '{s}'", .{ a, v });
            i += 1;
            continue;
        }
        if (a.len == 2 and std.mem.indexOfScalar(u8, "abcdefgjksuv", a[1]) != null) {
            try spec.print(g.arena, " {s}", .{a});
            continue;
        }
        complain(sh, name, "{s}: invalid option", .{a});
        sh.writer(2).writeAll("complete: usage: complete [-abcdefgjksuv] [-pr] [-DEI] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [name ...]\n") catch {};
        return 2;
    }
    const names = args[i..];
    const w = out(sh);
    if (names.len == 0 and (list or args.len == 0)) {
        var keys: std.ArrayList([]const u8) = .empty;
        const spec_map = specMap(sh);
        for (spec_map.keys()) |k| try keys.append(g.arena, k);
        std.mem.sortUnstable([]const u8, keys.items, {}, lessSpec);
        for (keys.items) |k| try w.print("complete{s} {s}\n", .{ spec_map.get(k).?, k });
        return 0;
    }
    const spec_map = specMap(sh);
    if (remove) {
        if (names.len == 0) spec_map.clearRetainingCapacity();
        for (names) |n| _ = spec_map.orderedRemove(n);
        return 0;
    }
    if (list) {
        var st: u8 = 0;
        for (names) |n| {
            if (spec_map.get(n)) |s| try w.print("complete{s} {s}\n", .{ s, n }) else {
                complain(sh, name, "{s}: no completion specification", .{n});
                st = 1;
            }
        }
        return st;
    }
    for (names) |n| try spec_map.put(g.arena, try g.arena.dupe(u8, n), spec.items);
    return 0;
}

fn specMap(sh: *Shell) *std.StringArrayHashMapUnmanaged([]const u8) {
    return &sh.g.specs;
}

pub fn compoptCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (a.len > 1 and (a[0] == '-' or a[0] == '+')) {
            if (a.len == 2 and a[1] == 'o') i += 1;
            continue;
        }
        try names.append(sh.g.arena, a);
    }
    if (names.items.len == 0) {
        complain(sh, name, "not currently executing completion function", .{});
        return 1;
    }
    var st: u8 = 0;
    for (names.items) |n| if (!specMap(sh).contains(n)) {
        complain(sh, name, "{s}: no completion specification", .{n});
        st = 1;
    };
    return st;
}

fn emitMatches(sh: *Shell, w: *Io.Writer, words: []const []const u8, prefix_word: []const u8, pre: []const u8, suf: []const u8, found: *bool) !void {
    _ = sh;
    for (words) |x| {
        if (!std.mem.startsWith(u8, x, prefix_word)) continue;
        found.* = true;
        try w.print("{s}{s}{s}\n", .{ pre, x, suf });
    }
}

pub fn compgenCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const arena = sh.g.arena;
    var words: std.ArrayList([]const u8) = .empty;
    var pre: []const u8 = "";
    var suf: []const u8 = "";
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            i += 1;
            break;
        }
        if (a.len != 2) {
            complain(sh, name, "{s}: invalid option", .{a});
            return 2;
        }
        const c = a[1];
        if (std.mem.indexOfScalar(u8, "WAPSFGCoX", c) != null) {
            if (i + 1 >= args.len) {
                complain(sh, name, "{s}: option requires an argument", .{a});
                return 2;
            }
            const v = args[i + 1];
            i += 1;
            switch (c) {
                'W' => {
                    // the words of the list, split at IFS
                    var it = std.mem.tokenizeAny(u8, v, " \t\n");
                    while (it.next()) |t| try words.append(arena, t);
                },
                'P' => pre = v,
                'S' => suf = v,
                'A' => actionWords(sh, v, &words) catch |e| switch (e) {
                    error.BadAction => {
                        complain(sh, name, "{s}: invalid action name", .{v});
                        return 2;
                    },
                    else => return e,
                },
                else => {},
            }
            continue;
        }
        switch (c) {
            'b' => try actionWords(sh, "builtin", &words),
            'k' => try actionWords(sh, "keyword", &words),
            'v' => try actionWords(sh, "variable", &words),
            'c' => try actionWords(sh, "command", &words),
            'a' => try actionWords(sh, "alias", &words),
            'f' => try actionWords(sh, "file", &words),
            'd' => try actionWords(sh, "directory", &words),
            'e' => try actionWords(sh, "export", &words),
            'j', 'u', 'g', 's' => {},
            else => {
                complain(sh, name, "{s}: invalid option", .{a});
                sh.writer(2).writeAll("compgen: usage: compgen [-abcdefgjksuv] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [word]\n") catch {};
                return 2;
            },
        }
    }
    const prefix_word: []const u8 = if (i < args.len) args[i] else "";
    var found = false;
    try emitMatches(sh, out(sh), words.items, prefix_word, pre, suf, &found);
    return if (found) 0 else 1;
}

fn actionWords(sh: *Shell, action: []const u8, words: *std.ArrayList([]const u8)) anyerror!void {
    const known = [_][]const u8{ "alias", "arrayvar", "binding", "builtin", "command", "directory", "disabled", "enabled", "export", "file", "function", "group", "helptopic", "hostname", "job", "keyword", "running", "service", "setopt", "shopt", "signal", "stopped", "user", "variable" };
    var ok = false;
    for (known) |k| if (std.mem.eql(u8, k, action)) {
        ok = true;
    };
    if (!ok) return error.BadAction;
    const arena = sh.g.arena;
    var tmp: std.ArrayList([]const u8) = .empty;
    if (std.mem.eql(u8, action, "builtin")) {
        for (builtin_names) |b| try tmp.append(arena, b);
    } else if (std.mem.eql(u8, action, "keyword")) {
        for (keyword_names) |b| try tmp.append(arena, b);
    } else if (std.mem.eql(u8, action, "function")) {
        for (try decl.functionNames(sh)) |f| try tmp.append(arena, f);
    } else if (std.mem.eql(u8, action, "variable") or std.mem.eql(u8, action, "export")) {
        const want_export = std.mem.eql(u8, action, "export");
        for (try sh.allVars()) |e| {
            if (want_export and !e.v.exported) continue;
            try tmp.append(arena, e.name);
        }
        if (!want_export) {
            for (vars.dynamic_names) |dn| try tmp.append(arena, dn);
            std.mem.sortUnstable([]const u8, tmp.items, {}, lessSpec);
        }
    } else if (std.mem.eql(u8, action, "alias")) {
        for (sh.g.aliases.keys()) |k| try tmp.append(arena, k);
    } else if (std.mem.eql(u8, action, "command")) {
        for (sh.g.aliases.keys()) |k| try tmp.append(arena, k);
        for (keyword_names) |b| try tmp.append(arena, b);
        for (try decl.functionNames(sh)) |f| try tmp.append(arena, f);
        for (builtin_names) |b| try tmp.append(arena, b);
        for (sh.g.ctx.table) |e| try tmp.append(arena, e.name);
        if (sh.getVar("PATH")) |p| {
            var it = std.mem.splitScalar(u8, p, if (state.is_windows) ';' else ':');
            while (it.next()) |d| {
                var dir = sh.cwd.dir.openDir(sh.g.io, if (d.len == 0) "." else d, .{ .iterate = true }) catch continue;
                defer dir.close(sh.g.io);
                var iter = dir.iterate();
                while (iter.next(sh.g.io) catch null) |e| {
                    if (e.kind == .directory) continue;
                    try tmp.append(arena, try arena.dupe(u8, e.name));
                }
            }
        }
    } else if (std.mem.eql(u8, action, "arrayvar") or std.mem.eql(u8, action, "disabled") or std.mem.eql(u8, action, "enabled") or std.mem.eql(u8, action, "group") or std.mem.eql(u8, action, "hostname") or std.mem.eql(u8, action, "job") or std.mem.eql(u8, action, "running") or std.mem.eql(u8, action, "service") or std.mem.eql(u8, action, "setopt") or std.mem.eql(u8, action, "shopt") or std.mem.eql(u8, action, "signal") or std.mem.eql(u8, action, "stopped") or std.mem.eql(u8, action, "user") or std.mem.eql(u8, action, "helptopic")) {
        // actions that have no list here
    } else if (std.mem.eql(u8, action, "file") or std.mem.eql(u8, action, "directory")) {
        var dir = sh.cwd.dir.openDir(sh.g.io, ".", .{ .iterate = true }) catch return;
        defer dir.close(sh.g.io);
        var iter = dir.iterate();
        const dirs_only = action[0] == 'd';
        while (iter.next(sh.g.io) catch null) |e| {
            if (dirs_only and e.kind != .directory) continue;
            try tmp.append(arena, try arena.dupe(u8, e.name));
        }
        std.mem.sortUnstable([]const u8, tmp.items, {}, lessSpec);
    }
    try words.appendSlice(arena, tmp.items);
}

// ---------------------------------------------------------------------
// hash, type, command

pub fn hashCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const g = sh.g;
    var rest = args;
    var mode: u8 = 0;
    var path_arg: ?[]const u8 = null;
    var list_mode = false;
    while (rest.len > 0 and rest[0].len > 1 and rest[0][0] == '-') {
        const a = rest[0];
        if (std.mem.eql(u8, a, "--")) {
            rest = rest[1..];
            break;
        }
        rest = rest[1..];
        for (a[1..]) |c| switch (c) {
            'r' => mode = 'r',
            'd' => mode = 'd',
            't' => mode = 't',
            'l' => list_mode = true,
            'p' => {
                if (rest.len == 0) {
                    complain(sh, name, "-p: option requires an argument", .{});
                    return 2;
                }
                path_arg = rest[0];
                rest = rest[1..];
                mode = 'p';
            },
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("hash: usage: hash [-lr] [-p pathname] [-dt] [name ...]\n") catch {};
                return 2;
            },
        };
    }
    const w = out(sh);
    if (mode == 'r' and rest.len == 0) {
        g.hashed.clearRetainingCapacity();
        return 0;
    }
    if (rest.len == 0) {
        if (g.hashed.count() == 0) {
            if (!list_mode) try w.print("{s}: hash table empty\n", .{name});
            return 0;
        }
        if (!list_mode) try w.writeAll("hits\tcommand\n");
        var it = g.hashed.iterator();
        while (it.next()) |kv| {
            if (list_mode) try w.print("builtin hash -p {s} {s}\n", .{ kv.value_ptr.path, kv.key_ptr.* }) else try w.print("{d:>4}\t{s}\n", .{ kv.value_ptr.hits, kv.value_ptr.path });
        }
        return 0;
    }
    var st: u8 = 0;
    for (rest) |n| {
        switch (mode) {
            'd' => if (!g.hashed.orderedRemove(n)) {
                complain(sh, name, "{s}: not found", .{n});
                st = 1;
            },
            't' => if (g.hashed.get(n)) |h| try w.print("{s}\n", .{h.path}) else {
                complain(sh, name, "{s}: not found", .{n});
                st = 1;
            },
            'p' => try g.hashed.put(g.arena, try g.arena.dupe(u8, n), .{ .path = path_arg.?, .hits = 1 }),
            else => {
                if (std.mem.indexOfScalar(u8, n, '/') != null) {
                    try g.hashed.put(g.arena, try g.arena.dupe(u8, n), .{ .path = n });
                    continue;
                }
                const found = try exec.findInPath(sh, n);
                if (found == null and sh.g.ctx.find(n) != null) {
                    // an applet of the table is a command here: it is kept by its name
                    try g.hashed.put(g.arena, try g.arena.dupe(u8, n), .{ .path = n });
                    continue;
                }
                if (found) |p| {
                    if (!exec.isExecFile(sh, p)) {
                        complain(sh, name, "{s}: not found", .{n});
                        st = 1;
                        continue;
                    }
                    try g.hashed.put(g.arena, try g.arena.dupe(u8, n), .{ .path = p });
                } else {
                    complain(sh, name, "{s}: not found", .{n});
                    st = 1;
                }
            },
        }
    }
    return st;
}

const Cand = union(enum) { alias: []const u8, keyword, function, builtin, file: []const u8 };

fn pathMatches(sh: *Shell, name: []const u8, all: bool, path_override: ?[]const u8) Allocator.Error![]const []const u8 {
    const arena = sh.g.arena;
    var found: std.ArrayList([]const u8) = .empty;
    if (exec.hasSlash(name)) {
        if (exec.isExecFile(sh, name)) {
            try found.append(arena, name);
        } else if (state.is_windows) {
            // `type t/prog` is t/prog.exe
            if (try exec.winWithExt(sh, name)) |p| try found.append(arena, p);
        }
        return found.items;
    }
    const path = path_override orelse sh.getVar("PATH") orelse return found.items;
    var it = std.mem.splitScalar(u8, path, if (state.is_windows) ';' else ':');
    while (it.next()) |d0| {
        const d = exec.pathEntry(d0);
        const base = if (d.len == 0) name else try @import("fsmode.zig").joinPath(arena, d, name);
        if (state.is_windows) {
            // written with `/`, as exec.findInPath
            if (d.len > 0) std.mem.replaceScalar(u8, @constCast(base), '\\', '/');
            if (try exec.winInDir(sh, base, name)) |p| {
                try found.append(arena, p);
                if (!all) break;
            }
            continue;
        }
        if (exec.isExecFile(sh, base)) {
            try found.append(arena, base);
            if (!all) break;
        }
    }
    return found.items;
}

fn candidates(sh: *Shell, name: []const u8, all: bool, skip_funcs: bool, files_only: bool, path_override: ?[]const u8) Allocator.Error![]const Cand {
    const arena = sh.g.arena;
    var list: std.ArrayList(Cand) = .empty;
    if (!files_only) {
        // a script (not interactive) has aliases off: `type` and `command -v` do not see them
        if (sh.shopt.expand_aliases) if (sh.g.aliases.get(name)) |v| try list.append(arena, .{ .alias = v });
        if (bi.isKeyword(name)) try list.append(arena, .keyword);
        if (!skip_funcs and sh.findFunc(name) != null) try list.append(arena, .function);
        if (bi.find(name) != null and isBuiltinName(name)) try list.append(arena, .builtin);
    }
    if (all or list.items.len == 0) {
        const files = try pathMatches(sh, name, all, path_override);
        for (files) |f| try list.append(arena, .{ .file = f });
        // an applet of the table that no directory of PATH has is a built-in here
        if (files.len == 0 and !files_only and list.items.len == 0 and sh.g.ctx.find(name) != null) try list.append(arena, .builtin);
    }
    return list.items;
}

fn describeCand(sh: *Shell, w: *Io.Writer, name: []const u8, c: Cand) !void {
    switch (c) {
        .alias => |v| try w.print("{s} is aliased to `{s}'\n", .{ name, v }),
        .keyword => try w.print("{s} is a shell keyword\n", .{name}),
        .function => {
            try w.print("{s} is a function\n", .{name});
            if (sh.findFunc(name)) |body| try w.print("{s}\n", .{try print.funcText(sh.g.arena, name, body)});
        },
        .builtin => try w.print("{s} is a shell builtin\n", .{name}),
        .file => |p| try w.print("{s} is {s}\n", .{ name, p }),
    }
}

fn typeWord(c: Cand) []const u8 {
    return switch (c) {
        .alias => "alias",
        .keyword => "keyword",
        .function => "function",
        .builtin => "builtin",
        .file => "file",
    };
}

pub fn typeCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var all = false;
    var t_mode = false;
    var p_mode = false;
    var big_p = false;
    var skip_funcs = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            'a' => all = true,
            't' => t_mode = true,
            'p' => p_mode = true,
            'P' => big_p = true,
            'f' => skip_funcs = true,
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("type: usage: type [-afptP] name [name ...]\n") catch {};
                return 2;
            },
        };
    }
    const w = out(sh);
    var st: u8 = 0;
    for (args[i..]) |n| {
        const cands = try candidates(sh, n, all, skip_funcs, big_p, null);
        if (cands.len == 0) {
            if (!t_mode and !p_mode and !big_p) complain(sh, name, "{s}: not found", .{n});
            st = 1;
            continue;
        }
        for (cands) |c| {
            if (t_mode) {
                try w.print("{s}\n", .{typeWord(c)});
            } else if (p_mode or big_p) {
                if (c == .file) try w.print("{s}\n", .{c.file});
            } else try describeCand(sh, w, n, c);
            if (!all) break;
        }
    }
    return st;
}

/// `command -v NAME...` and `command -V NAME...` under bash; `p` searches the default PATH.
pub fn commandInfo(sh: *Shell, mode: u8, names: []const []const u8, default_path: bool, name: []const u8) anyerror!u8 {
    const w = out(sh);
    var any = false;
    const dp: ?[]const u8 = if (default_path) (if (state.is_windows) null else "/bin:/usr/bin") else null;
    for (names) |n| {
        const cands = try candidates(sh, n, false, false, false, dp);
        if (cands.len == 0) {
            if (mode == 'V') complain(sh, name, "{s}: not found", .{n});
            continue;
        }
        any = true;
        const c = cands[0];
        if (mode == 'V') {
            try describeCand(sh, w, n, c);
            continue;
        }
        switch (c) {
            .alias => |v| try w.print("alias {s}='{s}'\n", .{ n, v }),
            .file => |p| try w.print("{s}\n", .{p}),
            else => try w.print("{s}\n", .{n}),
        }
    }
    // bash: found when any of the names was found
    return if (any) 0 else 1;
}

// ---------------------------------------------------------------------
// wait -n and the other forms

pub fn waitCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const g = sh.g;
    var next = false;
    var var_name: ?[]const u8 = null;
    var rest = args;
    while (rest.len > 0 and rest[0].len > 1 and rest[0][0] == '-') {
        const a = rest[0];
        if (std.mem.eql(u8, a, "--")) {
            rest = rest[1..];
            break;
        }
        rest = rest[1..];
        for (a[1..]) |c| switch (c) {
            'n' => next = true,
            'f' => {},
            'p' => {
                if (rest.len == 0) {
                    complain(sh, name, "-p: option requires an argument", .{});
                    return 2;
                }
                var_name = rest[0];
                rest = rest[1..];
            },
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("wait: usage: wait [-fn] [-p var] [id ...]\n") catch {};
                return 2;
            },
        };
    }
    if (next) {
        // the first job not waited for yet that ends: they have all run to their end here
        for (g.jobs.items) |j| {
            if (j.reaped) continue;
            if (rest.len > 0) {
                var wanted = false;
                for (rest) |r| if ((std.fmt.parseInt(i64, r, 10) catch -1) == j.pid) {
                    wanted = true;
                };
                if (!wanted) continue;
            }
            const st = bi.waitJob(sh, j);
            j.reaped = true;
            if (var_name) |vn| try sh.setVar(vn, try std.fmt.allocPrint(g.arena, "{d}", .{j.pid}));
            return st;
        }
        return 127;
    }
    if (rest.len == 0) {
        for (g.jobs.items) |j| {
            _ = bi.waitJob(sh, j);
            j.reaped = true;
        }
        return 0;
    }
    var st: u8 = 0;
    for (rest) |a| {
        if (a.len > 1 and a[0] == '%') {
            const n = std.fmt.parseInt(usize, a[1..], 10) catch 0;
            if (n >= 1 and n <= g.jobs.items.len) {
                st = bi.waitJob(sh, g.jobs.items[n - 1]);
                g.jobs.items[n - 1].reaped = true;
            } else {
                complain(sh, name, "{s}: no such job", .{a});
                st = 127;
            }
            continue;
        }
        const pid = std.fmt.parseInt(i64, a, 10) catch {
            complain(sh, name, "`{s}': not a pid or valid job spec", .{a});
            st = 1;
            continue;
        };
        var found = false;
        for (g.jobs.items) |j| if (j.pid == pid) {
            st = bi.waitJob(sh, j);
            j.reaped = true;
            found = true;
            if (var_name) |vn| try sh.setVar(vn, a);
        };
        if (!found) {
            complain(sh, name, "pid {d} is not a child of this shell", .{pid});
            st = 127;
        }
    }
    return st;
}

// ---------------------------------------------------------------------
// exec with options

/// `exec [-cl] [-a NAME] COMMAND [ARG...]`: the options come off and the command
/// runs with the name they say. Returns null when `args` has no option.
pub fn execOptions(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!?u8 {
    if (args.len == 0 or args[0].len < 2 or args[0][0] != '-' or std.mem.eql(u8, args[0], "--")) return null;
    var clear_env = false;
    var login = false;
    var argv0: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            'c' => clear_env = true,
            'l' => login = true,
            'a' => {
                if (i + 1 >= args.len) {
                    complain(sh, name, "-a: option requires an argument", .{});
                    return 2;
                }
                i += 1;
                argv0 = args[i];
            },
            else => {
                complain(sh, name, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("exec: usage: exec [-cl] [-a name] [command [argument ...]] [redirection ...]\n") catch {};
                return 2;
            },
        };
    }
    if (i >= args.len) return 0;
    const cmd = args[i..];
    const r = try exec.resolve(sh, cmd[0], false);
    if (r == .none) {
        complain(sh, name, "{s}: not found", .{cmd[0]});
        sh.exit_status = 127;
        return error.Exit;
    }
    const av = try sh.g.arena.dupe([]const u8, cmd);
    if (argv0) |a| av[0] = a;
    if (login) av[0] = try std.mem.concat(sh.g.arena, u8, &.{ "-", av[0] });
    var saved_env = sh.env_cache;
    if (clear_env) {
        const m = try sh.g.arena.create(std.process.Environ.Map);
        m.* = .init(sh.g.arena);
        sh.env_cache = m;
    }
    defer if (clear_env) {
        sh.env_cache = saved_env;
    };
    _ = &saved_env;
    sh.exit_trap_done = true;
    const st = try exec.dispatch(sh, r, av, false);
    sh.exit_status = st;
    return error.Exit;
}

/// A bash that starts reads the functions its parent exported (`BASH_FUNC_name%%` in
/// the environment: `() { body }`), defines them, and does not keep the variables.
pub fn importFunctions(sh: *Shell) anyerror!void {
    for (try sh.allVars()) |e| {
        if (!std.mem.startsWith(u8, e.name, "BASH_FUNC_") or !std.mem.endsWith(u8, e.name, "%%")) continue;
        const fname = e.name["BASH_FUNC_".len .. e.name.len - 2];
        const value = e.v.value orelse continue;
        if (!state.isName(fname) or !std.mem.startsWith(u8, value, "() ")) continue;
        const text = try std.mem.concat(sh.g.arena, u8, &.{ fname, " ", value });
        sh.forceUnset(e.name);
        _ = exec.runText(sh, text) catch {};
    }
}

/// `jobs [-lp]` under bash: the background jobs that have not been waited for, as
/// `[1]+  Running                    cmd &` (a finished one as `Done` or `Exit N`, once).
pub fn jobsCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var long = false;
    var pids = false;
    for (args) |a| {
        if (a.len > 1 and a[0] == '-') {
            for (a[1..]) |c| switch (c) {
                'l' => long = true,
                'p' => pids = true,
                'n', 'r', 's' => {},
                else => {
                    complain(sh, name, "-{c}: invalid option", .{c});
                    sh.writer(2).writeAll("jobs: usage: jobs [-lnprs] [jobspec ...] or jobs -x command [args]\n") catch {};
                    return 2;
                },
            };
        }
    }
    const w = out(sh);
    const g = sh.g;
    var live: std.ArrayList(*state.Job) = .empty;
    for (g.jobs.items) |j| if (!j.reaped) try live.append(g.arena, j);
    for (live.items, 0..) |j, k| {
        if (pids) {
            try w.print("{d}\n", .{j.pid});
            continue;
        }
        const mark: u8 = if (k + 1 == live.items.len) '+' else if (k + 2 == live.items.len) '-' else ' ';
        const running = j.child != null and j.status == null;
        var status_text: []const u8 = "Running";
        if (!running) {
            const s = j.status orelse 0;
            status_text = if (s == 0) "Done" else try std.fmt.allocPrint(g.arena, "Exit {d}", .{s});
        }
        const idx = std.mem.indexOfScalar(*state.Job, g.jobs.items, j).? + 1;
        if (long) try w.print("[{d}]{c} {d} {s:<27}{s}{s}\n", .{ idx, mark, j.pid, status_text, j.text, if (running) " &" else "" }) else try w.print("[{d}]{c}  {s:<27}{s}{s}\n", .{ idx, mark, status_text, j.text, if (running) " &" else "" });
        if (!running) j.reaped = true;
    }
    return 0;
}
