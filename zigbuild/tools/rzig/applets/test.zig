//! test and [: POSIX's conditional expressions, as the shell's `test`.
//! Status 0 for true, 1 for false, 2 for a bad expression or a missing
//! `]` (`[` wants `]` as its last argument).
//!
//! Zero to four arguments follow POSIX's table first (it decides the
//! ambiguous cases: `test ! = x` compares, `test -n -a -n` is an and of
//! two strings, `test ( a )` is the string a); five or more, and the
//! four-argument forms the table leaves open, are parsed with the usual
//! precedence: `-o`, then `-a`, then `!`, with parentheses.
//!
//! Primaries. Strings: STRING (not empty), -n, -z, = == != < > (bytes).
//! Integers: -eq -ne -lt -le -gt -ge, optional sign and blanks, any
//! length. Files: -e -f -d -s -r -w -x -L -h -b -c -p -S -g -u -k, and
//! FILE -nt, -ot, -ef. -t FD is always false: an applet's streams are
//! never terminals it knows of. -ef compares inode, size, time and kind
//! (std's Stat has no device number). An option of GNU's or bash's that
//! this does not have (-O, -G, -v) is an error, not false.
//! On Windows -x is true for a directory, for a file whose name ends in
//! an extension of PATHEXT (.COM;.EXE;.BAT;.CMD when unset) and for a file
//! that starts with "#!"; "/dev/null" is the NUL device (-e -c -r -w true);
//! the set-id and sticky tests are false. A file operand `/c/x` is `C:/x`
//! (MSYS2's drive path, winpath.zig; the text operands are not turned).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");
const winpath = @import("winpath.zig");

const Syntax = error{Syntax};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    return evaluate(ctx, args);
}

/// Whether the expression being evaluated is dash's: `==` is not an operator there (the
/// shell under the strict switch sets it for the call, see sh.zig).
threadlocal var dash_ops: bool = false;

/// `test` as dash has it: the same, but `==` is an unexpected operator.
pub fn runDash(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    dash_ops = true;
    defer dash_ops = false;
    return evaluate(ctx, args);
}

/// `[` as dash has it.
pub fn runBracketDash(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    dash_ops = true;
    defer dash_ops = false;
    return runBracket(ctx, args);
}

/// `[`: the last argument must be `]`.
pub fn runBracket(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    if (args.len == 0 or !std.mem.eql(u8, args[args.len - 1], "]")) return ctx.usage("missing ']'", .{});
    return evaluate(ctx, args[0 .. args.len - 1]);
}

fn evaluate(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var t: Tester = .{ .ctx = ctx, .a = args };
    const v = t.top(args) catch |e| switch (e) {
        error.Syntax => return 2,
        else => return e,
    };
    return if (v) 0 else 1;
}

fn isCompare(s: []const u8) bool {
    const ops = [_][]const u8{ "=", "==", "!=", "<", ">", "-eq", "-ne", "-lt", "-le", "-gt", "-ge", "-nt", "-ot", "-ef" };
    for (ops) |o| if (std.mem.eql(u8, s, o)) return !(dash_ops and std.mem.eql(u8, s, "=="));
    return false;
}

fn isBinary(s: []const u8) bool {
    return isCompare(s) or std.mem.eql(u8, s, "-a") or std.mem.eql(u8, s, "-o");
}

fn isUnary(s: []const u8) bool {
    if (s.len != 2 or s[0] != '-') return false;
    return std.mem.indexOfScalar(u8, "efdsrwxLhbcpSgukntz", s[1]) != null;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

const Tester = struct {
    ctx: *applet.Ctx,
    a: []const []const u8,
    pos: usize = 0,

    fn bad(t: *Tester, comptime fmt: []const u8, args: anytype) Syntax {
        t.ctx.warn(fmt, args);
        return error.Syntax;
    }

    /// POSIX's rules by argument count; the grammar for the rest.
    fn top(t: *Tester, a: []const []const u8) anyerror!bool {
        switch (a.len) {
            0 => return false,
            1 => return a[0].len > 0,
            2 => {
                if (eql(a[0], "!")) return a[1].len == 0;
                if (isUnary(a[0])) return t.unary(a[0], a[1]);
                if (dash_ops) return t.bad("{s}: unexpected operator", .{a[0]});
                return t.bad("{s}: unary operator expected", .{a[0]});
            },
            3 => {
                if (isBinary(a[1])) return t.binary(a[0], a[1], a[2]);
                if (eql(a[0], "!")) return !(try t.top(a[1..3]));
                if (eql(a[0], "(") and eql(a[2], ")")) return a[1].len > 0;
                if (dash_ops) return t.bad("{s}: unexpected operator", .{a[0]});
                return t.bad("{s}: binary operator expected", .{a[1]});
            },
            4 => {
                if (eql(a[0], "!")) return !(try t.top(a[1..4]));
                if (eql(a[0], "(") and eql(a[3], ")")) return t.top(a[1..3]);
            },
            else => {},
        }
        var p: Tester = .{ .ctx = t.ctx, .a = a };
        const v = try p.parseOr();
        if (p.pos < a.len) return t.bad("extra argument '{s}'", .{a[p.pos]});
        return v;
    }

    fn peek(t: *Tester) ?[]const u8 {
        return if (t.pos < t.a.len) t.a[t.pos] else null;
    }

    fn parseOr(t: *Tester) anyerror!bool {
        var v = try t.parseAnd();
        while (t.peek()) |tok| {
            if (!eql(tok, "-o")) break;
            t.pos += 1;
            const r = try t.parseAnd();
            v = v or r;
        }
        return v;
    }

    fn parseAnd(t: *Tester) anyerror!bool {
        var v = try t.parseNot();
        while (t.peek()) |tok| {
            if (!eql(tok, "-a")) break;
            t.pos += 1;
            const r = try t.parseNot();
            v = v and r;
        }
        return v;
    }

    fn parseNot(t: *Tester) anyerror!bool {
        const left = t.a.len - t.pos;
        if (left >= 2 and eql(t.a[t.pos], "!") and !(left >= 3 and isCompare(t.a[t.pos + 1]))) {
            t.pos += 1;
            return !(try t.parseNot());
        }
        return t.primary();
    }

    fn primary(t: *Tester) anyerror!bool {
        const left = t.a.len - t.pos;
        if (left == 0) return t.bad("argument expected", .{});
        const tok = t.a[t.pos];
        if (eql(tok, "(") and !(left >= 3 and isCompare(t.a[t.pos + 1]))) {
            t.pos += 1;
            const v = try t.parseOr();
            if (t.pos >= t.a.len or !eql(t.a[t.pos], ")")) return t.bad("')' expected", .{});
            t.pos += 1;
            return v;
        }
        if (left >= 3 and isCompare(t.a[t.pos + 1])) {
            t.pos += 3;
            return t.binary(tok, t.a[t.pos - 2], t.a[t.pos - 1]);
        }
        if (isUnary(tok) and left >= 2) {
            const next = t.a[t.pos + 1];
            // `-n -a x`: a connective, not an operand, follows
            const connective = (eql(next, "-a") or eql(next, "-o")) and left >= 3;
            if (!connective and !eql(next, ")")) {
                t.pos += 2;
                return t.unary(tok, next);
            }
        }
        t.pos += 1;
        return tok.len > 0;
    }

    fn binary(t: *Tester, l: []const u8, op: []const u8, r: []const u8) anyerror!bool {
        if (eql(op, "=") or (eql(op, "==") and !dash_ops)) return eql(l, r);
        if (eql(op, "!=")) return !eql(l, r);
        if (eql(op, "<")) return std.mem.order(u8, l, r) == .lt;
        if (eql(op, ">")) return std.mem.order(u8, l, r) == .gt;
        if (eql(op, "-a")) return l.len > 0 and r.len > 0;
        if (eql(op, "-o")) return l.len > 0 or r.len > 0;
        if (eql(op, "-nt") or eql(op, "-ot") or eql(op, "-ef")) return t.fileCompare(l, op, r);
        const x = parseInteger(l) orelse return t.bad("invalid integer '{s}'", .{l});
        const y = parseInteger(r) orelse return t.bad("invalid integer '{s}'", .{r});
        const o = compareIntegers(x, y);
        if (eql(op, "-eq")) return o == .eq;
        if (eql(op, "-ne")) return o != .eq;
        if (eql(op, "-lt")) return o == .lt;
        if (eql(op, "-le")) return o != .gt;
        if (eql(op, "-gt")) return o == .gt;
        return o != .lt;
    }

    fn stat(t: *Tester, path: []const u8, follow: bool) ?Io.File.Stat {
        if (path.len == 0) return null;
        return t.ctx.cwd.statFile(t.ctx.io, path, .{ .follow_symlinks = follow }) catch null;
    }

    /// Windows: a file operand may be an MSYS2 drive path (`/c/x`), which is
    /// `C:/x` there (winpath.zig); the text operands of `test` are never turned.
    /// `prog` is `prog.exe` when that is all there is (fsmode.exeFile), as `test -f prog` is
    /// under MSYS2.
    fn file(t: *Tester, path: []const u8) []const u8 {
        if (builtin.os.tag != .windows) return path;
        return t.ctx.exe(winpath.drivePath(t.ctx.arena, path) catch path);
    }

    fn fileCompare(t: *Tester, l0: []const u8, op: []const u8, r0: []const u8) bool {
        const l = t.file(l0);
        const r = t.file(r0);
        const a = t.stat(l, true);
        const b = t.stat(r, true);
        if (eql(op, "-nt")) {
            if (a == null) return false;
            if (b == null) return true;
            return a.?.mtime.nanoseconds > b.?.mtime.nanoseconds;
        }
        if (eql(op, "-ot")) {
            if (b == null) return false;
            if (a == null) return true;
            return a.?.mtime.nanoseconds < b.?.mtime.nanoseconds;
        }
        if (a == null or b == null) return false;
        return a.?.inode == b.?.inode and a.?.size == b.?.size and a.?.kind == b.?.kind and
            a.?.mtime.nanoseconds == b.?.mtime.nanoseconds;
    }

    fn access(t: *Tester, path: []const u8, o: Io.Dir.AccessOptions) bool {
        if (path.len == 0) return false;
        fsmode.access(t.ctx.io, t.ctx.cwd, path, o) catch return false;
        return true;
    }

    fn unary(t: *Tester, op: []const u8, arg0: []const u8) anyerror!bool {
        // Windows has no /dev/null: the name means the NUL device, a character device
        if (builtin.os.tag == .windows and std.mem.eql(u8, arg0, "/dev/null")) return switch (op[1]) {
            'e', 'c', 'r', 'w' => true,
            else => false,
        };
        switch (op[1]) {
            'n' => return arg0.len > 0,
            'z' => return arg0.len == 0,
            't' => return false,
            else => {},
        }
        const arg = t.file(arg0);
        switch (op[1]) {
            'L', 'h' => {
                const s = t.stat(arg, false) orelse return false;
                return s.kind == .sym_link;
            },
            'r' => return t.access(arg, .{ .read = true }),
            'w' => return fsmode.canWrite(t.ctx.io, t.ctx.arena, t.ctx.cwd, arg),
            'x' => {
                if (builtin.os.tag == .windows) return fsmode.winExecutable(t.ctx, arg);
                return t.access(arg, .{ .execute = true });
            },
            else => {},
        }
        const s = t.stat(arg, true) orelse return false;
        switch (op[1]) {
            'e' => return true,
            'f' => return s.kind == .file,
            'd' => return s.kind == .directory,
            's' => return s.size > 0,
            'b' => return s.kind == .block_device,
            'c' => return s.kind == .character_device,
            'p' => return s.kind == .named_pipe,
            'S' => return s.kind == .unix_domain_socket,
            'g', 'u', 'k' => {
                if (comptime !@hasDecl(Io.File.Permissions, "toMode")) return false;
                const mode: u32 = @intCast(s.permissions.toMode());
                const bit: u32 = switch (op[1]) {
                    'g' => 0o2000,
                    'u' => 0o4000,
                    else => 0o1000,
                };
                return mode & bit != 0;
            },
            else => unreachable,
        }
    }
};

/// An integer of any length: sign, digits without leading zeros.
const Integer = struct { neg: bool, digits: []const u8 };

fn parseInteger(s: []const u8) ?Integer {
    const t = std.mem.trim(u8, s, " \t\n\r\x0b\x0c");
    var i: usize = 0;
    var neg = false;
    if (i < t.len and (t[i] == '-' or t[i] == '+')) {
        neg = t[i] == '-';
        i += 1;
    }
    const digits = t[i..];
    if (digits.len == 0) return null;
    for (digits) |c| if (c < '0' or c > '9') return null;
    const z = std.mem.indexOfNone(u8, digits, "0") orelse return .{ .neg = false, .digits = "" };
    return .{ .neg = neg, .digits = digits[z..] };
}

fn compareIntegers(a: Integer, b: Integer) std.math.Order {
    if (a.neg != b.neg) return if (a.neg) .lt else .gt;
    const mag: std.math.Order = if (a.digits.len != b.digits.len)
        std.math.order(a.digits.len, b.digits.len)
    else
        std.mem.order(u8, a.digits, b.digits);
    return if (a.neg) mag.invert() else mag;
}

test "integers of any length" {
    const t = std.testing;
    try t.expectEqual(std.math.Order.lt, compareIntegers(parseInteger("-5").?, parseInteger("3").?));
    try t.expectEqual(std.math.Order.eq, compareIntegers(parseInteger("-0").?, parseInteger("+000").?));
    try t.expectEqual(std.math.Order.gt, compareIntegers(parseInteger("100000000000000000000").?, parseInteger("99999999999999999999").?));
    try t.expectEqual(std.math.Order.gt, compareIntegers(parseInteger("-100000000000000000000").?, parseInteger("-100000000000000000001").?));
    try t.expect(parseInteger("") == null);
    try t.expect(parseInteger("1 2") == null);
    try t.expect(parseInteger("0x1") == null);
}

const misctest = @import("misctest.zig");

fn status(args: []const []const u8) !u8 {
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    return f.run(&run, args);
}

test "strings compare as bytes: a high byte sorts after ASCII" {
    const t = std.testing;
    try t.expectEqual(@as(u8, 0), try status(&.{ "a", "<", "\xff" }));
    try t.expectEqual(@as(u8, 1), try status(&.{ "\xff", "<", "a" }));
    try t.expectEqual(@as(u8, 0), try status(&.{ "\xc3\xa9", ">", "z" }));
}

test "-nt and -ot compare modification times; -ef a hard-linked-like pair" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.write("old", "x");
    try f.write("new", "x");
    try fsmode.setTimes(&f.ctx, "old", .unchanged, .{ .new = .fromNanoseconds(1_000_000_000 * 1_000_000_000) }, true);
    try fsmode.setTimes(&f.ctx, "new", .unchanged, .{ .new = .fromNanoseconds(1_000_000_000 * 1_000_000_001 + 1) }, true);
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "new", "-nt", "old" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "old", "-nt", "new" }));
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "old", "-ot", "new" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "new", "-ot", "old" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "old", "-nt", "old" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "old", "-ef", "new" }));
}

test "set-id and sticky bits" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    for ([_]struct { []const u8, []const u8, u32 }{ .{ "-u", "u", 0o4755 }, .{ "-g", "g", 0o2755 }, .{ "-k", "k", 0o1755 } }) |c| {
        try f.write(c[1], "x");
        const fh = try f.tmp.dir.openFile(io, c[1], .{});
        defer fh.close(io);
        try fh.setPermissions(io, @import("fsmode.zig").perms(@intCast(c[2])));
        try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ c[0], c[1] }));
    }
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "-g", "u" }));
}

test "named pipes and sockets are not files" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    // the type tests are answered from Stat.kind; /dev/null is a character device
    const t = std.testing;
    try t.expectEqual(@as(u8, 0), try status(&.{ "-c", "/dev/null" }));
    try t.expectEqual(@as(u8, 1), try status(&.{ "-p", "/dev/null" }));
    try t.expectEqual(@as(u8, 1), try status(&.{ "-S", "/dev/null" }));
    try t.expectEqual(@as(u8, 1), try status(&.{ "-b", "/dev/null" }));
}

test "test's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/test.cases"), &run);
}

test "['s cases" {
    try @import("casetest.zig").run(@embedFile("testdata/bracket.cases"), &runBracket);
}

test "Windows: -x is a PATHEXT extension, a #! line or a directory; /dev/null is NUL" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.write("a.EXE", "x");
    try f.write("b.txt", "x");
    try f.write("script", "#!/bin/sh\n");
    try f.write("short", "#");
    try f.write("c.ps1", "x");
    try f.tmp.dir.createDirPath(f.ctx.io, "d");
    const yes = [_][]const u8{ "a.EXE", "script", "d", "/dev/null" };
    const no = [_][]const u8{ "b.txt", "short", "nope", "c.ps1" };
    for (yes) |n| try t.expectEqual(@as(u8, if (std.mem.eql(u8, n, "/dev/null")) 1 else 0), try f.run(&run, &.{ "-x", n }));
    for (no) |n| try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "-x", n }));
    try f.env.put("PATHEXT", ".PS1");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-x", "c.ps1" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "-x", "a.EXE" }));
    for ([_][]const u8{ "-e", "-c", "-r", "-w" }) |op| try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ op, "/dev/null" }));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "-f", "/dev/null" }));
}
