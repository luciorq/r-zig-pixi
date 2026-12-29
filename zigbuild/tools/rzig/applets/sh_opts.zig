//! bash's options: `set -o NAME` and the letters of `set` (`-E -T -B -H -P -k -t -h`
//! and the rest), the `$-` string, SHELLOPTS, and the `shopt` built-in with all the
//! options of bash 5.3.
//!
//! The options of `set` that dash has live in `state.Opt` as they always did; the ones
//! only bash has (`errtrace functrace posix braceexpand hashall histexpand history
//! keyword onecmd physical`) are further members of that enum, so a clone copies them
//! with the rest and `set` stores them in the same bit set. `interactive-comments`
//! is the `shopt` option of that name (bash has one flag for both). Under the name
//! "bash" `set -o` lists bash's 27 names, `$-` is bash's string (the letters in
//! alphabetical order, lower case first, then `c` or `s`), and the letters are
//! bash's (`-E` is errtrace there, emacs in dash). Under "sh" the listings and the
//! letters are dash's, and bash's names and letters work where dash has none.
//!
//! What the options do: errtrace and functrace decide whether a function, a
//! subshell and a command substitution inherit the ERR trap, and the DEBUG and
//! RETURN traps (sh_trap.zig); braceexpand off turns brace expansion off; physical
//! makes `cd` and `pwd` physical; posix, hashall, histexpand, history, keyword and
//! onecmd are stored and listed and change nothing (there is no history, no
//! hash-table lookup to turn on, and `-k` and `-t` would end a script that reads from
//! a terminal: this shell has none).
//!
//! `shopt` knows every option of bash 5.3. Honoured: extglob nullglob dotglob nocaseglob
//! nocasematch failglob globstar (pathname expansion, case, [[ ]]), lastpipe (the last
//! stage of a pipeline runs in the shell), inherit_errexit (a command substitution
//! keeps `set -e`), xpg_echo (echo's escapes), sourcepath (PATH search of `source`),
//! expand_aliases and huponexit are stored only (aliases are never expanded; there is no
//! job to hang up), as are all the others (checkwinsize, cmdhist, compat31 .. compat44,
//! globasciiranges, ...). The options bash sets read-only (login_shell, restricted_shell)
//! can be read and not changed (setting one is accepted and changes nothing).
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const state = @import("sh_state.zig");
const Shell = state.Shell;

pub const BName = struct { name: []const u8, opt: ?state.Opt };

/// The names `set -o` lists under bash, in the order it lists them.
pub const list = [_]BName{
    .{ .name = "allexport", .opt = .allexport },
    .{ .name = "braceexpand", .opt = .braceexpand },
    .{ .name = "emacs", .opt = .emacs },
    .{ .name = "errexit", .opt = .errexit },
    .{ .name = "errtrace", .opt = .errtrace },
    .{ .name = "functrace", .opt = .functrace },
    .{ .name = "hashall", .opt = .hashall },
    .{ .name = "histexpand", .opt = .histexpand },
    .{ .name = "history", .opt = .history },
    .{ .name = "ignoreeof", .opt = .ignoreeof },
    .{ .name = "interactive-comments", .opt = null },
    .{ .name = "keyword", .opt = .keyword },
    .{ .name = "monitor", .opt = .monitor },
    .{ .name = "noclobber", .opt = .noclobber },
    .{ .name = "noexec", .opt = .noexec },
    .{ .name = "noglob", .opt = .noglob },
    .{ .name = "nolog", .opt = .nolog },
    .{ .name = "notify", .opt = .notify },
    .{ .name = "nounset", .opt = .nounset },
    .{ .name = "onecmd", .opt = .onecmd },
    .{ .name = "physical", .opt = .physical },
    .{ .name = "pipefail", .opt = .pipefail },
    .{ .name = "posix", .opt = .posix },
    .{ .name = "privileged", .opt = .privileged },
    .{ .name = "verbose", .opt = .verbose },
    .{ .name = "vi", .opt = .vi },
    .{ .name = "xtrace", .opt = .xtrace },
};

pub fn lookup(name: []const u8) ?BName {
    for (list) |b| if (std.mem.eql(u8, b.name, name)) return b;
    return null;
}

pub fn get(sh: *const Shell, b: BName) bool {
    if (b.opt) |o| return sh.opts.get(o);
    return sh.shopt.interactive_comments;
}

pub fn put(sh: *Shell, b: BName, on: bool) void {
    if (b.opt) |o| sh.opts.set(o, on) else sh.shopt.interactive_comments = on;
}

/// The option of one of bash's letters (`set -E`), null for a letter bash has no option for.
pub fn letterOpt(c: u8) ?state.Opt {
    return switch (c) {
        'a' => .allexport,
        'b' => .notify,
        'e' => .errexit,
        'f' => .noglob,
        'h' => .hashall,
        'k' => .keyword,
        'm' => .monitor,
        'n' => .noexec,
        'p' => .privileged,
        't' => .onecmd,
        'u' => .nounset,
        'v' => .verbose,
        'x' => .xtrace,
        'B' => .braceexpand,
        'C' => .noclobber,
        'E' => .errtrace,
        'H' => .histexpand,
        'P' => .physical,
        'T' => .functrace,
        else => null,
    };
}

/// `$-` under bash.
pub fn bashFlags(sh: *const Shell) Allocator.Error![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    for ("abefhkmnptuvxBCEHPT") |c| {
        if (letterOpt(c)) |o| if (sh.opts.get(o)) try buf.append(sh.g.arena, c);
    }
    if (sh.c_string) try buf.append(sh.g.arena, 'c');
    if (sh.opts.get(.stdin)) try buf.append(sh.g.arena, 's');
    return buf.items;
}

/// `set -o` under bash: each name padded to 15 columns, a tab, on or off.
pub fn listPlain(sh: *const Shell, w: *Io.Writer) Io.Writer.Error!void {
    for (list) |b| try w.print("{s:<15}\t{s}\n", .{ b.name, if (get(sh, b)) "on" else "off" });
}

/// `set +o` under bash: the commands that restore the settings.
pub fn listCommands(sh: *const Shell, w: *Io.Writer) Io.Writer.Error!void {
    for (list) |b| try w.print("set {s}o {s}\n", .{ if (get(sh, b)) "-" else "+", b.name });
}

/// `set -o NAME` and `set +o NAME` by bash's rules: under "bash" only bash's names are
/// there; under "sh" dash's come first (the caller tries them) and bash's follow.
/// False: no such name.
pub fn setByName(sh: *Shell, name: []const u8, on: bool) bool {
    const b = lookup(name) orelse return false;
    put(sh, b, on);
    return true;
}

/// The name of the options for `SHELLOPTS`: those that are on, in `set -o`'s order.
pub fn shelloptsText(sh: *const Shell) Allocator.Error![]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (list) |b| if (get(sh, b)) try names.append(sh.g.arena, b.name);
    return std.mem.join(sh.g.arena, ":", names.items);
}

// ---------------------------------------------------------------------
// shopt

fn lessStr(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// The names of the `shopt` options, sorted.
pub fn shoptNames(arena: Allocator) Allocator.Error![]const []const u8 {
    const fields = comptime std.meta.fieldNames(state.Shopt);
    const out = try arena.alloc([]const u8, fields.len);
    inline for (fields, 0..) |f, i| out[i] = f;
    std.mem.sortUnstable([]const u8, out, {}, lessStr);
    return out;
}

pub fn shoptPtr(sh: *Shell, name: []const u8) ?*bool {
    inline for (comptime std.meta.fieldNames(state.Shopt)) |fname| {
        if (std.mem.eql(u8, name, fname)) return &@field(sh.shopt, fname);
    }
    return null;
}

/// BASHOPTS: the options that are on, sorted.
pub fn bashoptsText(sh: *Shell) Allocator.Error![]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (try shoptNames(sh.g.arena)) |n| if (shoptPtr(sh, n).?.*) try names.append(sh.g.arena, n);
    return std.mem.join(sh.g.arena, ":", names.items);
}

fn complain(sh: *Shell, comptime fmt: []const u8, args: anytype) void {
    sh.say("shopt: " ++ fmt, args);
}

/// `shopt [-pqsu] [-o] [NAME...]`.
pub fn shoptCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    _ = name;
    var set = false;
    var unset = false;
    var quiet = false;
    var print = false;
    var setopts = false;
    var i: usize = 0;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        for (args[i][1..]) |c| switch (c) {
            's' => set = true,
            'u' => unset = true,
            'q' => quiet = true,
            'p' => print = true,
            'o' => setopts = true,
            else => {
                complain(sh, "-{c}: invalid option", .{c});
                sh.writer(2).writeAll("shopt: usage: shopt [-pqsu] [-o] [optname ...]\n") catch {};
                return 2;
            },
        };
    }
    if (set and unset) {
        complain(sh, "cannot set and unset shell options simultaneously", .{});
        return 1;
    }
    const w = sh.writer(1);
    const names = args[i..];
    const arena = sh.g.arena;
    var st: u8 = 0;
    if (setopts) {
        if (names.len == 0) {
            for (list) |b| {
                const on = get(sh, b);
                if (set and !on) continue;
                if (unset and on) continue;
                if (quiet) continue;
                if (print) try w.print("set {s}o {s}\n", .{ if (on) "-" else "+", b.name }) else try w.print("{s:<20}\t{s}\n", .{ b.name, if (on) "on" else "off" });
            }
            return 0;
        }
        for (names) |n| {
            const b = lookup(n) orelse {
                complain(sh, "{s}: invalid option name", .{n});
                st = 1;
                continue;
            };
            if (set or unset) {
                put(sh, b, set);
                continue;
            }
            const on = get(sh, b);
            if (!on) st = 1;
            if (quiet) continue;
            if (print) try w.print("set {s}o {s}\n", .{ if (on) "-" else "+", b.name }) else try w.print("{s:<20}\t{s}\n", .{ b.name, if (on) "on" else "off" });
        }
        return st;
    }
    if (names.len == 0) {
        for (try shoptNames(arena)) |n| {
            const on = shoptPtr(sh, n).?.*;
            if (set and !on) continue;
            if (unset and on) continue;
            if (quiet) continue;
            if (print) try w.print("shopt {s} {s}\n", .{ if (on) "-s" else "-u", n }) else try w.print("{s:<20}\t{s}\n", .{ n, if (on) "on" else "off" });
        }
        return 0;
    }
    for (names) |n| {
        const p = shoptPtr(sh, n) orelse {
            complain(sh, "{s}: invalid shell option name", .{n});
            st = 1;
            continue;
        };
        if (set or unset) {
            // bash keeps these two as they are, and says nothing
            if (std.mem.eql(u8, n, "login_shell") or std.mem.eql(u8, n, "restricted_shell")) continue;
            // a compat level is one of them: setting one clears the others
            if (set and std.mem.startsWith(u8, n, "compat")) {
                for ([_][]const u8{ "compat31", "compat32", "compat40", "compat41", "compat42", "compat43", "compat44" }) |c| shoptPtr(sh, c).?.* = false;
            }
            p.* = set;
            continue;
        }
        if (!p.*) st = 1;
        if (quiet) continue;
        if (print) try w.print("shopt {s} {s}\n", .{ if (p.*) "-s" else "-u", n }) else try w.print("{s:<20}\t{s}\n", .{ n, if (p.*) "on" else "off" });
    }
    return st;
}
