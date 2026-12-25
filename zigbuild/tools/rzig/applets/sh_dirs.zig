//! bash's directory stack: `pushd`, `popd` and `dirs`, and the array DIRSTACK.
//!
//! The stack is `Shell.dirstack` (the entries below the working directory, which
//! is always the first entry of what `dirs` shows, so `cd` changes it with no work
//! here). A clone copies it with the rest of the state, so a subshell's `pushd`
//! stays in the subshell.
//!
//! `dirs [-clpv] [+N | -N]`: the stack on one line (`~` for a leading $HOME unless
//! `-l`), one entry a line with `-p`, numbered with `-v` (`%2d  entry`), the Nth entry
//! counted from the left (`+N`) or the right (`-N`), `-c` empties the stack.
//! `pushd [-n] [DIR | +N | -N]` and `popd [-n] [+N | -N]` change it and then show
//! it as `dirs` does. `pushd` with no argument exchanges the top two entries, and
//! `pushd +N` rotates the stack until the Nth entry is on top. `-n` leaves the
//! working directory alone. A bad index or an empty stack is a message and status 1
//! (2 for a bad option).
const std = @import("std");
const Allocator = std.mem.Allocator;
const state = @import("sh_state.zig");
const Shell = state.Shell;

fn complain(sh: *Shell, name: []const u8, comptime fmt: []const u8, args: anytype) void {
    sh.say("{s}: " ++ fmt, .{name} ++ args);
}

/// The whole list: the working directory, then the stack.
pub fn fullList(sh: *Shell) Allocator.Error![]const []const u8 {
    const out = try sh.g.arena.alloc([]const u8, sh.dirstack.len + 1);
    out[0] = sh.pwd;
    @memcpy(out[1..], sh.dirstack);
    return out;
}

fn tilde(sh: *Shell, p: []const u8) Allocator.Error![]const u8 {
    const home = sh.getVar("HOME") orelse return p;
    if (home.len == 0) return p;
    if (std.mem.eql(u8, p, home)) return "~";
    if (std.mem.startsWith(u8, p, home) and p.len > home.len and (p[home.len] == '/' or (state.is_windows and p[home.len] == '\\'))) return std.mem.concat(sh.g.arena, u8, &.{ "~", p[home.len..] });
    return p;
}

/// The index `+N` or `-N` names in a list of `len` entries; null when out of range or not one.
fn indexArg(a: []const u8, len: usize) ?struct { idx: usize, ok: bool } {
    if (a.len < 2 or (a[0] != '+' and a[0] != '-')) return null;
    const n = std.fmt.parseInt(usize, a[1..], 10) catch return null;
    if (n >= len) return .{ .idx = 0, .ok = false };
    return .{ .idx = if (a[0] == '+') n else len - 1 - n, .ok = true };
}

fn show(sh: *Shell, long: bool, per_line: bool, numbered: bool) anyerror!void {
    const w = sh.writer(1);
    const list = try fullList(sh);
    for (list, 0..) |p, i| {
        const t = if (long) p else try tilde(sh, p);
        if (numbered) {
            try w.print("{d:>2}  {s}\n", .{ i, t });
        } else if (per_line) {
            try w.print("{s}\n", .{t});
        } else {
            if (i > 0) try w.writeByte(' ');
            try w.writeAll(t);
        }
    }
    if (!numbered and !per_line) try w.writeByte('\n');
}

pub fn dirsCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    var long = false;
    var per_line = false;
    var numbered = false;
    var clear = false;
    var which: ?[]const u8 = null;
    for (args) |a| {
        // bash takes one option to an argument (`-lp` is a bad number, not two options)
        if (std.mem.eql(u8, a, "--")) continue;
        if (std.mem.eql(u8, a, "-l")) {
            long = true;
        } else if (std.mem.eql(u8, a, "-p")) {
            per_line = true;
        } else if (std.mem.eql(u8, a, "-v")) {
            numbered = true;
        } else if (std.mem.eql(u8, a, "-c")) {
            clear = true;
        } else if (a.len > 1 and (a[0] == '-' or a[0] == '+') and blk: {
            for (a[1..]) |c| if (!std.ascii.isDigit(c)) break :blk false;
            break :blk true;
        }) {
            which = a;
        } else {
            complain(sh, name, "{s}: invalid number", .{a});
            sh.writer(2).print("{s}: usage: dirs [-clpv] [+N] [-N]\n", .{name}) catch {};
            return 2;
        }
    }
    if (clear) {
        sh.dirstack = &.{};
        return 0;
    }
    if (which) |w| {
        const list = try fullList(sh);
        const ix = indexArg(w, list.len) orelse {
            complain(sh, name, "{s}: invalid number", .{w});
            return 1;
        };
        if (!ix.ok) {
            complain(sh, name, "{s}: directory stack index out of range", .{w});
            return 1;
        }
        const t = if (long) list[ix.idx] else try tilde(sh, list[ix.idx]);
        if (numbered) try sh.writer(1).print("{d:>2}  {s}\n", .{ ix.idx, t }) else try sh.writer(1).print("{s}\n", .{t});
        return 0;
    }
    try show(sh, long, per_line, numbered);
    return 0;
}

fn setList(sh: *Shell, list: []const []const u8) void {
    sh.dirstack = if (list.len > 1) list[1..] else &.{};
}

pub fn pushdCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const bi = @import("sh_builtin.zig");
    var no_cd = false;
    var target: ?[]const u8 = null;
    for (args) |a| {
        if (std.mem.eql(u8, a, "-n")) {
            no_cd = true;
        } else if (std.mem.eql(u8, a, "--")) {
            continue;
        } else if (a.len > 1 and a[0] == '-' and !std.ascii.isDigit(a[1])) {
            complain(sh, name, "{s}: invalid option", .{a});
            sh.writer(2).print("{s}: usage: pushd [-n] [+N | -N | dir]\n", .{name}) catch {};
            return 2;
        } else target = a;
    }
    const arena = sh.g.arena;
    const list = try fullList(sh);
    if (target == null) {
        if (list.len < 2) {
            complain(sh, name, "no other directory", .{});
            return 1;
        }
        if (no_cd) {
            try show(sh, false, false, false);
            return 0;
        }
        const nl = try arena.dupe([]const u8, list);
        nl[0] = list[1];
        nl[1] = list[0];
        if (bi.changeDir(sh, nl[0], sh.opts.get(.physical))) |e| {
            complain(sh, name, "{s}: {s}", .{ nl[0], @import("applet.zig").errText(e) });
            return 1;
        }
        // the working directory may have been written another way by the system (a link)
        nl[0] = sh.pwd;
        setList(sh, nl);
        try show(sh, false, false, false);
        return 0;
    }
    const t = target.?;
    if (t.len > 1 and (t[0] == '+' or t[0] == '-') and std.ascii.isDigit(t[1])) {
        const ix = indexArg(t, list.len) orelse {
            complain(sh, name, "{s}: invalid number", .{t});
            return 1;
        };
        if (!ix.ok) {
            complain(sh, name, "{s}: directory stack index out of range", .{t});
            return 1;
        }
        // rotate: the Nth entry becomes the first
        const nl = try arena.alloc([]const u8, list.len);
        for (list, 0..) |_, i| nl[i] = list[(i + ix.idx) % list.len];
        if (no_cd) {
            try show(sh, false, false, false);
            return 0;
        }
        if (bi.changeDir(sh, nl[0], sh.opts.get(.physical))) |e| {
            complain(sh, name, "{s}: {s}", .{ nl[0], @import("applet.zig").errText(e) });
            return 1;
        }
        nl[0] = sh.pwd;
        setList(sh, nl);
        try show(sh, false, false, false);
        return 0;
    }
    if (no_cd) {
        // the directory goes in just below the working directory, which stays; it is kept as written
        const nl = try arena.alloc([]const u8, list.len + 1);
        nl[0] = list[0];
        nl[1] = t;
        @memcpy(nl[2..], list[1..]);
        setList(sh, nl);
        try show(sh, false, false, false);
        return 0;
    }
    const old = sh.pwd;
    if (bi.changeDir(sh, t, sh.opts.get(.physical))) |e| {
        complain(sh, name, "{s}: {s}", .{ t, @import("applet.zig").errText(e) });
        return 1;
    }
    const nl = try arena.alloc([]const u8, list.len + 1);
    nl[0] = sh.pwd;
    nl[1] = old;
    @memcpy(nl[2..], list[1..]);
    setList(sh, nl);
    try show(sh, false, false, false);
    return 0;
}

pub fn popdCmd(sh: *Shell, args: []const []const u8, name: []const u8) anyerror!u8 {
    const bi = @import("sh_builtin.zig");
    var no_cd = false;
    var which: ?[]const u8 = null;
    for (args) |a| {
        if (std.mem.eql(u8, a, "-n")) {
            no_cd = true;
        } else if (std.mem.eql(u8, a, "--")) {
            continue;
        } else if (a.len > 1 and a[0] == '-' and !std.ascii.isDigit(a[1])) {
            complain(sh, name, "{s}: invalid option", .{a});
            sh.writer(2).print("{s}: usage: popd [-n] [+N | -N]\n", .{name}) catch {};
            return 2;
        } else which = a;
    }
    const arena = sh.g.arena;
    const list = try fullList(sh);
    if (list.len < 2) {
        complain(sh, name, "directory stack empty", .{});
        return 1;
    }
    var idx: usize = 0;
    if (which) |w| {
        const ix = indexArg(w, list.len) orelse {
            complain(sh, name, "{s}: invalid number", .{w});
            return 1;
        };
        if (!ix.ok) {
            complain(sh, name, "{s}: directory stack index out of range", .{w});
            return 1;
        }
        idx = ix.idx;
    } else if (no_cd) idx = 1;
    // the entry that goes; the others keep their order
    const nl = try arena.alloc([]const u8, list.len - 1);
    var k: usize = 0;
    for (list, 0..) |p, i| {
        if (i == idx) continue;
        nl[k] = p;
        k += 1;
    }
    if (idx == 0 and !no_cd) {
        if (bi.changeDir(sh, nl[0], sh.opts.get(.physical))) |e| {
            complain(sh, name, "{s}: {s}", .{ nl[0], @import("applet.zig").errText(e) });
            return 1;
        }
        nl[0] = sh.pwd;
    } else if (idx == 0) {
        // -n with +0 or -N naming the first: the working directory stays and the entry below it goes
        nl[0] = sh.pwd;
    }
    setList(sh, nl);
    try show(sh, false, false, false);
    return 0;
}
