//! `[[ ... ]]` (bash): the conditional expression of sh_parse.zig's `Cond`
//! tree, run on a shell.
//!
//! Words are expanded with no field splitting and no pathname expansion.
//! `==` and `!=` (and `=`) compare with a pattern (the right side's quoted
//! parts are literal); `=~` matches a POSIX extended regular expression
//! (regex.zig) anywhere in the left side, quoted parts of the right side
//! being literal; `<` and `>` compare bytes; `-eq -ne -lt -le -gt -ge`
//! evaluate both sides as arithmetic expressions. `-v name` (set), `-o
//! option`, `-z`, `-n` are done here; the file tests are test.zig's. `-R`
//! is false (the shell has no namerefs); `-N`, `-O` and `-G` are not
//! implemented (a message and status 2). `=~` fills BASH_REMATCH (the match and
//! each group; empty after a failed match). Extended glob groups work in `==`
//! and `!=` whatever `shopt extglob` says, and `shopt nocasematch` is honoured.
//!
//! The status is 0 for true, 1 for false, 2 for an error (an invalid regular
//! expression, a bad number), after a message.
const std = @import("std");
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const expand = @import("sh_expand.zig");
const exec = @import("sh_exec.zig");
const vars = @import("sh_vars.zig");
const fnmatch = @import("fnmatch.zig");
const regex = @import("regex.zig");
const Shell = state.Shell;

pub fn run(sh: *Shell, c: *const parse.Cond) anyerror!u8 {
    const v = eval(sh, c) catch |e| switch (e) {
        error.CondFailed => return 2,
        // an error in an arithmetic operand is an error message and false
        error.CondArith => return 1,
        else => return e,
    };
    return if (v) 0 else 1;
}

fn eval(sh: *Shell, c: *const parse.Cond) anyerror!bool {
    switch (c.*) {
        .word => |w| return (try expand.expandString(sh, w)).len > 0,
        .not => |x| return !(try eval(sh, x)),
        .group => |x| return eval(sh, x),
        .both => |x| return (try eval(sh, x[0])) and (try eval(sh, x[1])),
        .either => |x| return (try eval(sh, x[0])) or (try eval(sh, x[1])),
        .unary => |u| return unary(sh, u.op, try expand.expandString(sh, u.arg)),
        .binary => |b| return binary(sh, b.op, b.lhs, b.rhs),
    }
}

/// The test applet on these arguments (true when it says so).
fn viaTest(sh: *Shell, args: []const []const u8) anyerror!bool {
    const env = try sh.envMap();
    var ctx = exec.makeCtx(sh, "test", env);
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    ctx.arena = scratch.allocator();
    return (try @import("test.zig").run(&ctx, args)) == 0;
}

fn unary(sh: *Shell, op: u8, arg: []const u8) anyerror!bool {
    switch (op) {
        'z' => return arg.len == 0,
        'n' => return arg.len > 0,
        'v' => {
            if (std.mem.indexOfScalar(u8, arg, '[') != null) {
                const r = vars.splitRef(arg) orelse return false;
                const sub = r.sub orelse return false;
                if (vars.isAtStar(sub)) return (try vars.allValues(sh, r.name)).len > 0;
                return (try vars.elem(sh, r.name, sub)) != null;
            }
            if (try sh.special(arg)) |_| return true;
            return sh.getVar(arg) != null;
        },
        'o' => {
            const o = state.fromName(arg) orelse return false;
            return sh.opts.get(o);
        },
        'R' => return false,
        'N', 'O', 'G' => {
            sh.say("[[: -{c}: not implemented yet", .{op});
            return error.CondFailed;
        },
        'a' => return viaTest(sh, &.{ "-e", arg }),
        else => {
            const flag = try std.fmt.allocPrint(sh.g.arena, "-{c}", .{op});
            return viaTest(sh, &.{ flag, arg });
        },
    }
}

fn number(sh: *Shell, w: parse.Word) anyerror!i64 {
    const text = try expand.expandString(sh, w);
    if (std.mem.trim(u8, text, " \t\n").len == 0) return 0;
    return (try expand.arithSoft(sh, text, "[[")) orelse error.CondArith;
}

fn binary(sh: *Shell, op: parse.CondBin, lhs_w: parse.Word, rhs_w: parse.Word) anyerror!bool {
    switch (op) {
        .int_eq, .int_ne, .int_lt, .int_le, .int_gt, .int_ge => {
            const a = try number(sh, lhs_w);
            const b = try number(sh, rhs_w);
            return switch (op) {
                .int_eq => a == b,
                .int_ne => a != b,
                .int_lt => a < b,
                .int_le => a <= b,
                .int_gt => a > b,
                else => a >= b,
            };
        },
        else => {},
    }
    const lhs = try expand.expandString(sh, lhs_w);
    switch (op) {
        .eq, .ne => {
            const pat = try expand.expandPattern(sh, rhs_w);
            // bash has extended groups on inside `[[ ]]` whatever `shopt` says
            const m = fnmatch.match(pat, lhs, .{ .extglob = true, .casefold = sh.shopt.nocasematch });
            return if (op == .eq) m else !m;
        },
        .lt => return std.mem.order(u8, lhs, try expand.expandString(sh, rhs_w)) == .lt,
        .gt => return std.mem.order(u8, lhs, try expand.expandString(sh, rhs_w)) == .gt,
        .nt, .ot, .ef => {
            const rhs = try expand.expandString(sh, rhs_w);
            const name = switch (op) {
                .nt => "-nt",
                .ot => "-ot",
                else => "-ef",
            };
            return viaTest(sh, &.{ lhs, name, rhs });
        },
        .match => return matchRegex(sh, lhs, rhs_w),
        else => unreachable,
    }
}

/// `lhs =~ rhs`: the right side's unquoted text is the expression; a quoted
/// byte is a literal one.
fn matchRegex(sh: *Shell, lhs: []const u8, rhs_w: parse.Word) anyerror!bool {
    const arena = sh.g.arena;
    const f = try expand.expandMarked(sh, rhs_w);
    var pat: std.ArrayList(u8) = .empty;
    for (f.bytes, 0..) |c, i| {
        if (f.q[i] != 0 and std.mem.indexOfScalar(u8, "\\^$.[]|()*+?{}", c) != null) try pat.append(arena, '\\');
        try pat.append(arena, c);
    }
    const re = regex.compile(arena, pat.items, .{ .extended = true, .icase = sh.shopt.nocasematch }) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => {
            sh.say("[[: invalid regular expression `{s}': {s}", .{ pat.items, regex.errorText(e) });
            return error.CondFailed;
        },
    };
    const m = (try regex.search(&re, arena, lhs, 0, .{})) orelse {
        // a failed match leaves BASH_REMATCH empty
        try vars.setList(sh, "BASH_REMATCH", &.{});
        return false;
    };
    // BASH_REMATCH: the match, then each group (an empty string for one that took no part)
    var list: std.ArrayList([]const u8) = .empty;
    try list.append(arena, lhs[m.span.start..m.span.end]);
    for (m.groups) |g| try list.append(arena, if (g) |sp| lhs[sp.start..sp.end] else "");
    try vars.setList(sh, "BASH_REMATCH", list.items);
    return true;
}
