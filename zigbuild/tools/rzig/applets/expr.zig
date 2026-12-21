//! expr: evaluate an expression given as arguments (POSIX.1-2024 expr, with
//! GNU's `match`, `substr`, `index`, `length`, `+ TOKEN`, `==`, and the
//! short-circuit `|` and `&`).
//!
//! From the loosest to the tightest binding: `|` (the left operand unless
//! it is null or 0, else the right), `&` (the left unless either is null
//! or 0, else 0), `< <= = == != >= >` (numeric when both operands are
//! integers, else bytewise; the result is 1 or 0), `+ -`, `* / %`, `:`
//! (`STRING : REGEX`, the same as `match STRING REGEX`), and the primaries:
//! `( EXPR )`, `+ TOKEN` (TOKEN as a string, even if it is a keyword or an
//! operator), `substr STRING POS LENGTH` (1-based bytes; empty when POS or
//! LENGTH is below 1 or POS is past the end), `index STRING CHARS` (the
//! 1-based place of the first byte of STRING that is in CHARS, else 0),
//! `length STRING`, and any other argument as a string. Each operator is an
//! argument of its own, so the shell needs `\|`, `\&`, `\<`, `\*`, `\(`.
//!
//! `STRING : REGEX` is a BRE (with the GNU `\+ \? \|`) matched at the start
//! of STRING, whether or not it begins with `^`; its value is what the first
//! `\(...\)` matched (empty when it did not, or when nothing matched), or,
//! when REGEX has no group, the length of the match (0 for none).
//!
//! An integer is an optional `-` and digits; arithmetic on anything else
//! is an error, and the values are 64-bit: a result that does not fit is an
//! error (`+: Numerical result out of range`, status 3). `/` and `%` truncate
//! toward zero; dividing by zero is an error. The right operand of `|` and
//! `&` is not evaluated when the left one decides, so `1 | 1/0` is 1.
//!
//! The status is 0 for a result that is neither null (empty, or only zeros
//! with an optional `-`) nor 0, 1 for one that is, 2 for an expression that
//! is not valid (also a regex that does not compile, a non-integer where
//! one is needed, division by zero), 3 for an error (a number out of range).
//! `--help` and `--version` as the only argument print a few lines; `--` as
//! the first argument is skipped; any other word starting with `-` is an
//! operand, as in GNU.
const std = @import("std");
const mem = std.mem;
const applet = @import("applet.zig");
const regex = @import("regex.zig");

const Value = union(enum) { int: i64, str: []const u8 };

const Fail = error{ Fail, OutOfMemory };

const Ev = struct {
    ctx: *applet.Ctx,
    args: []const []const u8,
    i: usize = 0,
    msg: []const u8 = "",
    status: u8 = 2,

    fn fail(e: *Ev, status: u8, comptime fmt: []const u8, args: anytype) Fail {
        e.msg = std.fmt.allocPrint(e.ctx.arena, fmt, args) catch return error.OutOfMemory;
        e.status = status;
        return error.Fail;
    }

    fn peekIs(e: *const Ev, word: []const u8) bool {
        return e.i < e.args.len and mem.eql(u8, e.args[e.i], word);
    }

    fn missing(e: *Ev) Fail {
        if (e.i == 0) return e.fail(2, "missing operand", .{});
        return e.fail(2, "syntax error: missing argument after '{s}'", .{e.args[e.i - 1]});
    }

    fn text(e: *Ev, v: Value) Fail![]const u8 {
        return switch (v) {
            .str => |s| s,
            .int => |n| std.fmt.allocPrint(e.ctx.arena, "{d}", .{n}) catch return error.OutOfMemory,
        };
    }

    /// `-?[0-9]+`
    fn looksInteger(s: []const u8) bool {
        var k: usize = 0;
        if (k < s.len and s[k] == '-') k += 1;
        if (k == s.len) return false;
        while (k < s.len) : (k += 1) if (s[k] < '0' or s[k] > '9') return false;
        return true;
    }

    fn isNull(v: Value) bool {
        switch (v) {
            .int => |n| return n == 0,
            .str => |s| {
                if (s.len == 0) return true;
                var k: usize = if (s[0] == '-') 1 else 0;
                if (k == s.len) return false;
                while (k < s.len) : (k += 1) if (s[k] != '0') return false;
                return true;
            },
        }
    }

    /// The number a value stands for, for arithmetic.
    fn toInt(e: *Ev, v: Value) Fail!i64 {
        switch (v) {
            .int => |n| return n,
            .str => |s| {
                if (!looksInteger(s)) return e.fail(2, "non-integer argument", .{});
                return std.fmt.parseInt(i64, s, 10) catch return e.fail(3, "{s}: Numerical result out of range", .{s});
            },
        }
    }

    /// Compare two decimal strings (`-?[0-9]+`) by value, whatever their length.
    fn cmpDecimal(a: []const u8, b: []const u8) std.math.Order {
        const an = a[0] == '-';
        const bn = b[0] == '-';
        var x = if (an) a[1..] else a;
        var y = if (bn) b[1..] else b;
        while (x.len > 1 and x[0] == '0') x = x[1..];
        while (y.len > 1 and y[0] == '0') y = y[1..];
        const xz = x.len == 1 and x[0] == '0';
        const yz = y.len == 1 and y[0] == '0';
        const as: i2 = if (xz) 0 else if (an) -1 else 1;
        const bs: i2 = if (yz) 0 else if (bn) -1 else 1;
        if (as != bs) return std.math.order(as, bs);
        if (as == 0) return .eq;
        var o = std.math.order(x.len, y.len);
        if (o == .eq) o = mem.order(u8, x, y);
        return if (as < 0) o.invert() else o;
    }

    fn orExpr(e: *Ev, ev: bool) Fail!Value {
        var l = try e.andExpr(ev);
        while (e.peekIs("|")) {
            e.i += 1;
            const lnull = isNull(l);
            const r = try e.andExpr(ev and lnull);
            if (lnull) l = r;
        }
        return l;
    }

    fn andExpr(e: *Ev, ev: bool) Fail!Value {
        var l = try e.cmpExpr(ev);
        while (e.peekIs("&")) {
            e.i += 1;
            const lnull = isNull(l);
            const r = try e.cmpExpr(ev and !lnull);
            if (lnull or isNull(r)) l = .{ .int = 0 };
        }
        return l;
    }

    fn cmpExpr(e: *Ev, ev: bool) Fail!Value {
        var l = try e.addExpr(ev);
        while (e.i < e.args.len) {
            const op = e.args[e.i];
            const known = for ([_][]const u8{ "<", "<=", "=", "==", "!=", ">=", ">" }) |k| {
                if (mem.eql(u8, op, k)) break true;
            } else false;
            if (!known) break;
            e.i += 1;
            const r = try e.addExpr(ev);
            if (!ev) continue;
            const ls = try e.text(l);
            const rs = try e.text(r);
            const ord: std.math.Order = if (looksInteger(ls) and looksInteger(rs)) cmpDecimal(ls, rs) else mem.order(u8, ls, rs);
            const res = switch (op[0]) {
                '<' => if (op.len == 1) ord == .lt else ord != .gt,
                '>' => if (op.len == 1) ord == .gt else ord != .lt,
                '!' => ord != .eq,
                else => ord == .eq,
            };
            l = .{ .int = @intFromBool(res) };
        }
        return l;
    }

    fn addExpr(e: *Ev, ev: bool) Fail!Value {
        var l = try e.mulExpr(ev);
        while (e.peekIs("+") or e.peekIs("-")) {
            const op = e.args[e.i][0];
            e.i += 1;
            const r = try e.mulExpr(ev);
            if (!ev) continue;
            const a = try e.toInt(l);
            const b = try e.toInt(r);
            const res = if (op == '+') @addWithOverflow(a, b) else @subWithOverflow(a, b);
            if (res[1] != 0) return e.fail(3, "{c}: Numerical result out of range", .{op});
            l = .{ .int = res[0] };
        }
        return l;
    }

    fn mulExpr(e: *Ev, ev: bool) Fail!Value {
        var l = try e.colonExpr(ev);
        while (e.peekIs("*") or e.peekIs("/") or e.peekIs("%")) {
            const op = e.args[e.i][0];
            e.i += 1;
            const r = try e.colonExpr(ev);
            if (!ev) continue;
            const a = try e.toInt(l);
            const b = try e.toInt(r);
            if (op == '*') {
                const res = @mulWithOverflow(a, b);
                if (res[1] != 0) return e.fail(3, "*: Numerical result out of range", .{});
                l = .{ .int = res[0] };
                continue;
            }
            if (b == 0) return e.fail(2, "division by zero", .{});
            if (a == std.math.minInt(i64) and b == -1) {
                if (op == '%') {
                    l = .{ .int = 0 };
                    continue;
                }
                return e.fail(3, "/: Numerical result out of range", .{});
            }
            l = .{ .int = if (op == '/') @divTrunc(a, b) else @rem(a, b) };
        }
        return l;
    }

    fn colonExpr(e: *Ev, ev: bool) Fail!Value {
        var l = try e.primary(ev);
        while (e.peekIs(":")) {
            e.i += 1;
            const r = try e.primary(ev);
            if (ev) l = try e.match(l, r);
        }
        return l;
    }

    fn match(e: *Ev, l: Value, r: Value) Fail!Value {
        const s = try e.text(l);
        const pat = try e.text(r);
        const re = regex.compile(e.ctx.arena, pat, .{ .lenient = true }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |ce| return e.fail(2, "{s}", .{regex.errorText(ce)}),
        };
        const m = (try regex.matchAt(&re, e.ctx.arena, s, 0, .{}));
        if (re.nsub > 0) {
            const mm = m orelse return .{ .str = "" };
            const g = mm.groups[0] orelse return .{ .str = "" };
            return .{ .str = s[g.start..g.end] };
        }
        const mm = m orelse return .{ .int = 0 };
        return .{ .int = @intCast(mm.span.end) };
    }

    fn primary(e: *Ev, ev: bool) Fail!Value {
        if (e.i >= e.args.len) return e.missing();
        const t = e.args[e.i];
        e.i += 1;
        if (mem.eql(u8, t, "(")) {
            const v = try e.orExpr(ev);
            if (!e.peekIs(")")) {
                if (e.i >= e.args.len) return e.fail(2, "syntax error: expecting ')' after '{s}'", .{e.args[e.i - 1]});
                return e.fail(2, "syntax error: expecting ')' instead of '{s}'", .{e.args[e.i]});
            }
            e.i += 1;
            return v;
        }
        if (mem.eql(u8, t, "+")) {
            if (e.i >= e.args.len) return e.missing();
            const v: Value = .{ .str = e.args[e.i] };
            e.i += 1;
            return v;
        }
        if (mem.eql(u8, t, "match")) {
            const a = try e.primary(ev);
            const b = try e.primary(ev);
            return if (ev) e.match(a, b) else .{ .int = 0 };
        }
        if (mem.eql(u8, t, "length")) {
            const a = try e.primary(ev);
            if (!ev) return .{ .int = 0 };
            return .{ .int = @intCast((try e.text(a)).len) };
        }
        if (mem.eql(u8, t, "index")) {
            const a = try e.primary(ev);
            const b = try e.primary(ev);
            if (!ev) return .{ .int = 0 };
            const s = try e.text(a);
            const chars = try e.text(b);
            const at = mem.indexOfAny(u8, s, chars) orelse return .{ .int = 0 };
            return .{ .int = @intCast(at + 1) };
        }
        if (mem.eql(u8, t, "substr")) {
            const a = try e.primary(ev);
            const p = try e.primary(ev);
            const n = try e.primary(ev);
            if (!ev) return .{ .int = 0 };
            const s = try e.text(a);
            const pos = try e.toInt(p);
            const len = try e.toInt(n);
            if (pos < 1 or len < 1 or pos > s.len) return .{ .str = "" };
            const from: usize = @intCast(pos - 1);
            const upto: usize = if (len >= s.len - from) s.len else from + @as(usize, @intCast(len));
            return .{ .str = s[from..upto] };
        }
        return .{ .str = t };
    }
};

const usage_text =
    \\Usage: expr EXPRESSION
    \\  or:  expr OPTION
    \\Print the value of EXPRESSION to standard output.
    \\
    \\  ARG1 | ARG2       ARG1 if it is neither null nor 0, otherwise ARG2
    \\  ARG1 & ARG2       ARG1 if neither argument is null or 0, otherwise 0
    \\  ARG1 < <= = == != >= > ARG2   comparison (numeric when both are integers)
    \\  ARG1 + - * / % ARG2           arithmetic
    \\  STRING : REGEXP   anchored pattern match of REGEXP in STRING
    \\  match STRING REGEXP | substr STRING POS LENGTH | index STRING CHARS | length STRING
    \\  + TOKEN           TOKEN as a string       ( EXPRESSION )   grouping
    \\
    \\Exit status is 0 if EXPRESSION is neither null nor 0, 1 if it is, 2 if it is
    \\invalid, and 3 if an error occurred.
    \\
;

pub fn run(ctx: *applet.Ctx, args_in: []const []const u8) anyerror!u8 {
    var args = args_in;
    if (args.len == 1 and mem.eql(u8, args[0], "--help")) {
        try ctx.out.writeAll(usage_text);
        return 0;
    }
    if (args.len == 1 and mem.eql(u8, args[0], "--version")) {
        try ctx.out.writeAll("expr (rzig applets)\n");
        return 0;
    }
    if (args.len > 0 and mem.eql(u8, args[0], "--")) args = args[1..];
    var e: Ev = .{ .ctx = ctx, .args = args };
    if (args.len == 0) return ctx.usage("missing operand", .{});
    const v = e.orExpr(true) catch |err| switch (err) {
        error.Fail => {
            ctx.warn("{s}", .{e.msg});
            return e.status;
        },
        error.OutOfMemory => return err,
    };
    if (e.i < args.len) {
        ctx.warn("syntax error: unexpected argument '{s}'", .{args[e.i]});
        return 2;
    }
    switch (v) {
        .int => |n| try ctx.out.print("{d}\n", .{n}),
        .str => |s| {
            try ctx.out.writeAll(s);
            try ctx.out.writeByte('\n');
        },
    }
    return if (Ev.isNull(v)) 1 else 0;
}

const testing = std.testing;

fn evalText(args: []const []const u8, want: []const u8, status: u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "expr", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    const got = try run(&ctx, args);
    try testing.expectEqualStrings(want, out.written());
    try testing.expectEqual(status, got);
}

test "operators, precedence, the short circuit" {
    try evalText(&.{ "2", "+", "3", "*", "4" }, "14\n", 0);
    try evalText(&.{ "(", "2", "+", "3", ")", "*", "4" }, "20\n", 0);
    try evalText(&.{ "1", "|", "1", "/", "0" }, "1\n", 0);
    try evalText(&.{ "0", "&", "1", "/", "0" }, "0\n", 1);
    try evalText(&.{ "7", "/", "-2" }, "-3\n", 0);
    try evalText(&.{ "-7", "%", "3" }, "-1\n", 0);
    try evalText(&.{ "10", "<", "9" }, "0\n", 1);
    try evalText(&.{ "10", "<", "9a" }, "1\n", 0);
    try evalText(&.{ "99999999999999999999", "<", "100000000000000000000" }, "1\n", 0);
    try evalText(&.{ "-5", "<", "-40" }, "0\n", 1);
    try evalText(&.{ "007", "=", "7" }, "1\n", 0);
    try evalText(&.{ "-0", "=", "0" }, "1\n", 0);
    try evalText(&.{"00"}, "00\n", 1);
}

test "overflow and errors" {
    try evalText(&.{ "9223372036854775807", "+", "1" }, "", 3);
    try evalText(&.{ "-9223372036854775808", "-", "1" }, "", 3);
    try evalText(&.{ "9223372036854775807", "*", "2" }, "", 3);
    try evalText(&.{ "-9223372036854775808", "/", "-1" }, "", 3);
    try evalText(&.{ "99999999999999999999", "+", "1" }, "", 3);
    try evalText(&.{ "9223372036854775807", "-", "1" }, "9223372036854775806\n", 0);
    try evalText(&.{ "1", "/", "0" }, "", 2);
    try evalText(&.{ "a", "+", "1" }, "", 2);
    try evalText(&.{ "1", "+" }, "", 2);
    try evalText(&.{"("}, "", 2);
    try evalText(&.{ "1", "2" }, "", 2);
    try evalText(&.{}, "", 2);
}

test "keywords and the match operator" {
    try evalText(&.{ "substr", "hello", "2", "3" }, "ell\n", 0);
    try evalText(&.{ "substr", "hello", "4", "100" }, "lo\n", 0);
    try evalText(&.{ "substr", "hello", "0", "2" }, "\n", 1);
    try evalText(&.{ "index", "hello", "lo" }, "3\n", 0);
    try evalText(&.{ "length", "hello" }, "5\n", 0);
    try evalText(&.{ "+", "length" }, "length\n", 0);
    try evalText(&.{ "length", "abc", ">", "2" }, "1\n", 0);
    try evalText(&.{ "match", "abc", "a*" }, "1\n", 0);
    try evalText(&.{ "abc", ":", "\\(.\\)\\(.\\)" }, "a\n", 0);
    try evalText(&.{ "abc", ":", "b" }, "0\n", 1);
    try evalText(&.{ "abc", ":", "\\(b\\)" }, "\n", 1);
    try evalText(&.{ "X--prefix=/usr", ":", "X--prefix=\\(.*\\)" }, "/usr\n", 0);
    try evalText(&.{ "a\nb", ":", "a.b" }, "3\n", 0);
    try evalText(&.{ "abc", ":", "\\(" }, "", 2);
    try evalText(&.{ "-1", "+", "2" }, "1\n", 0);
    try evalText(&.{ "--", "-1", "+", "2" }, "1\n", 0);
}

test "expr's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/expr.cases"), &run);
}

test "expr's hand-written cases" {
    try @import("casetest.zig").run(@embedFile("testdata/expr_hand.cases"), &run);
}
