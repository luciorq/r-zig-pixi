//! The shell's arithmetic, `$(( ... ))` (POSIX.1-2024 XCU 2.6.4): signed
//! 64-bit integers and the C operators of dash's evaluator: unary `+ - ~ !`,
//! `* / %`, `+ -`, `<< >>`, `< <= > >=`, `== !=`, `&`, `^`, `|`, `&&`, `||`,
//! `?:`, and the assignments `= *= /= %= += -= <<= >>= &= ^= |=` (right
//! associative, the left side a variable name). Not there, as in dash:
//! `++` and `--`, the comma operator and `**`.
//!
//! Numbers are decimal, `0x` hex or `0` octal; a number too big for 64
//! bits saturates (strtoimax). A variable's value is read with the same
//! rules after leading and trailing blanks and an optional sign: an unset
//! or empty variable is 0, anything that is not a number is an error
//! ("Illegal number"), and the value is not itself evaluated as an
//! expression. Arithmetic wraps on overflow. A shift count is taken modulo
//! 64. Division and remainder by zero are errors; `INT_MIN / -1` is
//! `INT_MIN` and `INT_MIN % -1` is 0. `&&`, `||` and `?:` evaluate only
//! the operand they need, so `0 && 1/0` is 0.
//!
//! A name may carry a subscript, `a[i+1]`, in bash's arithmetic: the whole text is
//! the name given to `Env` (sh_vars.zig splits it and evaluates the subscript).
//!
//! Bash's additions (`evalExt`; the shell uses it under both names, since dash
//! reports an error for each of them): `++` and `--` (before or after a
//! variable), `,` (the last value), `**` (right to left, a negative
//! exponent is an error) and `base#digits` numbers (2 to 64). Under the name
//! "bash" a variable whose value is not a number is evaluated as an
//! expression itself (`x='1+2'; $((x))` is 3; an unset name in it is 0), as
//! bash does; under "sh" it stays dash's error.
//!
//! The evaluator knows variables only through `Env`, so the shell's state
//! and this file stay apart.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Env = struct {
    ptr: *anyopaque,
    /// The value of a variable, null when it is unset.
    get: *const fn (ptr: *anyopaque, name: []const u8) ?[]const u8,
    /// Assigns a variable; false when the shell refuses (a read-only one).
    set: *const fn (ptr: *anyopaque, name: []const u8, value: i64) bool,
};

pub const Error = error{ Arith, OutOfMemory };

const Tok = enum {
    end,
    num,
    name,
    lparen,
    rparen,
    plus,
    minus,
    star,
    slash,
    percent,
    shl,
    shr,
    lt,
    le,
    gt,
    ge,
    eq,
    ne,
    amp,
    caret,
    pipe,
    land,
    lor,
    tilde,
    bang,
    quest,
    colon,
    assign,
    // bash's
    incr,
    decr,
    comma,
    pow,
    // compound assignments
    a_mul,
    a_div,
    a_mod,
    a_add,
    a_sub,
    a_shl,
    a_shr,
    a_and,
    a_xor,
    a_or,
    bad,
};

const Evaluator = struct {
    arena: Allocator,
    env: Env,
    text: []const u8,
    pos: usize = 0,
    tok: Tok = .end,
    tok_start: usize = 0,
    num: i64 = 0,
    name: []const u8 = "",
    msg: *[]const u8,
    /// Bash's additions (see the header).
    ext: bool = false,
    /// A variable's text is an expression (bash).
    recurse: bool = false,
    depth: u32 = 0,

    fn fail(e: *Evaluator, comptime fmt: []const u8, args: anytype) Error {
        e.msg.* = std.fmt.allocPrint(e.arena, "arithmetic expression: " ++ fmt ++ ": \"{s}\"", args ++ .{e.text}) catch "arithmetic expression: error";
        return error.Arith;
    }

    fn next(e: *Evaluator) Error!void {
        const t = e.text;
        while (e.pos < t.len and (t[e.pos] == ' ' or t[e.pos] == '\t' or t[e.pos] == '\n' or t[e.pos] == '\r')) e.pos += 1;
        e.tok_start = e.pos;
        if (e.pos >= t.len) {
            e.tok = .end;
            return;
        }
        const c = t[e.pos];
        if (std.ascii.isDigit(c)) {
            var end = e.pos;
            while (end < t.len and std.ascii.isAlphanumeric(t[end])) end += 1;
            if (e.ext and end < t.len and t[end] == '#') {
                var stop = end + 1;
                while (stop < t.len and (std.ascii.isAlphanumeric(t[stop]) or t[stop] == '@' or t[stop] == '_')) stop += 1;
                e.num = parseBased(t[e.pos..end], t[end + 1 .. stop]) orelse return e.fail("invalid number", .{});
                e.pos = stop;
                e.tok = .num;
                return;
            }
            e.num = (if (e.ext) parseNumberWrap(t[e.pos..end]) else parseNumber(t[e.pos..end])) orelse return e.fail("expecting EOF", .{});
            e.pos = end;
            e.tok = .num;
            return;
        }
        if (std.ascii.isAlphabetic(c) or c == '_') {
            var end = e.pos;
            while (end < t.len and (std.ascii.isAlphanumeric(t[end]) or t[end] == '_')) end += 1;
            if (e.ext and end < t.len and t[end] == '[') {
                // bash: `a[subscript]` is one operand; the subscript stays text for the shell
                var depth: usize = 0;
                var j = end;
                while (j < t.len) : (j += 1) {
                    if (t[j] == '[') depth += 1;
                    if (t[j] == ']') {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                if (j >= t.len) return e.fail("bad array subscript", .{});
                end = j + 1;
            }
            e.name = t[e.pos..end];
            e.pos = end;
            e.tok = .name;
            return;
        }
        const rest = t[e.pos..];
        if (e.ext) {
            const extra = [_]struct { s: []const u8, t: Tok }{
                .{ .s = "++", .t = .incr },
                .{ .s = "--", .t = .decr },
                .{ .s = "**", .t = .pow },
                .{ .s = ",", .t = .comma },
            };
            for (extra) |x| if (std.mem.startsWith(u8, rest, x.s)) {
                e.pos += x.s.len;
                e.tok = x.t;
                return;
            };
        }
        const Op = struct { s: []const u8, t: Tok };
        const ops = [_]Op{
            .{ .s = "<<=", .t = .a_shl },
            .{ .s = ">>=", .t = .a_shr },
            .{ .s = "<<", .t = .shl },
            .{ .s = ">>", .t = .shr },
            .{ .s = "<=", .t = .le },
            .{ .s = ">=", .t = .ge },
            .{ .s = "==", .t = .eq },
            .{ .s = "!=", .t = .ne },
            .{ .s = "&&", .t = .land },
            .{ .s = "||", .t = .lor },
            .{ .s = "*=", .t = .a_mul },
            .{ .s = "/=", .t = .a_div },
            .{ .s = "%=", .t = .a_mod },
            .{ .s = "+=", .t = .a_add },
            .{ .s = "-=", .t = .a_sub },
            .{ .s = "&=", .t = .a_and },
            .{ .s = "^=", .t = .a_xor },
            .{ .s = "|=", .t = .a_or },
            .{ .s = "(", .t = .lparen },
            .{ .s = ")", .t = .rparen },
            .{ .s = "+", .t = .plus },
            .{ .s = "-", .t = .minus },
            .{ .s = "*", .t = .star },
            .{ .s = "/", .t = .slash },
            .{ .s = "%", .t = .percent },
            .{ .s = "<", .t = .lt },
            .{ .s = ">", .t = .gt },
            .{ .s = "&", .t = .amp },
            .{ .s = "^", .t = .caret },
            .{ .s = "|", .t = .pipe },
            .{ .s = "~", .t = .tilde },
            .{ .s = "!", .t = .bang },
            .{ .s = "?", .t = .quest },
            .{ .s = ":", .t = .colon },
            .{ .s = "=", .t = .assign },
        };
        for (ops) |op| if (std.mem.startsWith(u8, rest, op.s)) {
            e.pos += op.s.len;
            e.tok = op.t;
            return;
        };
        e.tok = .bad;
        e.pos += 1;
    }

    fn primary(e: *Evaluator, skip: bool) Error!i64 {
        switch (e.tok) {
            .num => {
                const v = e.num;
                try e.next();
                return v;
            },
            .name => {
                const name = e.name;
                try e.next();
                if (e.ext and (e.tok == .incr or e.tok == .decr)) {
                    const up = e.tok == .incr;
                    try e.next();
                    if (skip) return 0;
                    const old = try e.varValue(name);
                    try e.store(name, if (up) old +% 1 else old -% 1);
                    return old;
                }
                if (skip) return 0;
                return e.varValue(name);
            },
            .lparen => {
                try e.next();
                const v = try e.expr(skip);
                if (e.tok != .rparen) return if (e.ext) e.fail("expecting )", .{}) else e.fail("expecting ')'", .{});
                try e.next();
                return v;
            },
            else => return e.fail("expecting primary", .{}),
        }
    }

    fn store(e: *Evaluator, name: []const u8, v: i64) Error!void {
        if (!e.env.set(e.env.ptr, name, v)) {
            e.msg.* = std.fmt.allocPrint(e.arena, "{s}: is read only", .{name}) catch "is read only";
            return error.Arith;
        }
    }

    /// An expression: assignments separated by commas (bash).
    fn expr(e: *Evaluator, skip: bool) Error!i64 {
        var v = try e.assignment(skip);
        while (e.ext and e.tok == .comma) {
            try e.next();
            v = try e.assignment(skip);
        }
        return v;
    }

    /// A variable's text as an expression (bash).
    fn varExpr(e: *Evaluator, raw: []const u8) Error!i64 {
        if (e.depth >= 20) return e.fail("expression recursion level exceeded", .{});
        var sub: Evaluator = .{ .arena = e.arena, .env = e.env, .text = raw, .msg = e.msg, .ext = e.ext, .recurse = true, .depth = e.depth + 1 };
        try sub.next();
        if (sub.tok == .end) return 0;
        const v = try sub.expr(false);
        if (sub.tok != .end) return sub.fail("expecting EOF", .{});
        return v;
    }

    fn varValue(e: *Evaluator, name: []const u8) Error!i64 {
        const raw = e.env.get(e.env.ptr, name) orelse return 0;
        const s = std.mem.trim(u8, raw, " \t\n\r");
        if (s.len == 0) return 0;
        var neg = false;
        var body = s;
        if (body[0] == '-' or body[0] == '+') {
            neg = body[0] == '-';
            body = body[1..];
        }
        const v = (if (e.ext) parseNumberWrap(body) else parseNumber(body)) orelse {
            if (e.recurse) return e.varExpr(s);
            e.msg.* = std.fmt.allocPrint(e.arena, "Illegal number: {s}", .{raw}) catch "Illegal number";
            return error.Arith;
        };
        return if (neg) 0 -% v else v;
    }

    fn unary(e: *Evaluator, skip: bool) Error!i64 {
        switch (e.tok) {
            .plus => {
                try e.next();
                return e.unary(skip);
            },
            .minus => {
                try e.next();
                return 0 -% try e.unary(skip);
            },
            .tilde => {
                try e.next();
                return ~(try e.unary(skip));
            },
            .bang => {
                try e.next();
                return @intFromBool((try e.unary(skip)) == 0);
            },
            .incr, .decr => {
                const up = e.tok == .incr;
                try e.next();
                if (e.tok != .name) return e.fail("expecting primary", .{});
                const name = e.name;
                try e.next();
                if (skip) return 0;
                const v = (try e.varValue(name)) +% (if (up) @as(i64, 1) else -1);
                try e.store(name, v);
                return v;
            },
            else => return e.primary(skip),
        }
    }

    /// `**` (bash), right to left, above `*`.
    fn powr(e: *Evaluator, skip: bool) Error!i64 {
        const l = try e.unary(skip);
        if (!e.ext or e.tok != .pow) return l;
        try e.next();
        const r = try e.powr(skip);
        if (skip) return 0;
        if (r < 0) return e.fail("exponent less than 0", .{});
        var result: i64 = 1;
        var base = l;
        var k: u64 = @intCast(r);
        while (k > 0) : (k >>= 1) {
            if (k & 1 == 1) result *%= base;
            base *%= base;
        }
        return result;
    }

    fn mul(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.powr(skip);
        while (e.tok == .star or e.tok == .slash or e.tok == .percent) {
            const op = e.tok;
            try e.next();
            const r = try e.powr(skip);
            l = try e.binop(op, l, r, skip);
        }
        return l;
    }

    fn add(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.mul(skip);
        while (e.tok == .plus or e.tok == .minus) {
            const op = e.tok;
            try e.next();
            const r = try e.mul(skip);
            l = try e.binop(op, l, r, skip);
        }
        return l;
    }

    fn shift(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.add(skip);
        while (e.tok == .shl or e.tok == .shr) {
            const op = e.tok;
            try e.next();
            const r = try e.add(skip);
            l = try e.binop(op, l, r, skip);
        }
        return l;
    }

    fn relational(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.shift(skip);
        while (e.tok == .lt or e.tok == .le or e.tok == .gt or e.tok == .ge) {
            const op = e.tok;
            try e.next();
            const r = try e.shift(skip);
            l = try e.binop(op, l, r, skip);
        }
        return l;
    }

    fn equality(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.relational(skip);
        while (e.tok == .eq or e.tok == .ne) {
            const op = e.tok;
            try e.next();
            const r = try e.relational(skip);
            l = try e.binop(op, l, r, skip);
        }
        return l;
    }

    fn band(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.equality(skip);
        while (e.tok == .amp) {
            try e.next();
            l &= try e.equality(skip);
        }
        return l;
    }

    fn bxor(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.band(skip);
        while (e.tok == .caret) {
            try e.next();
            l ^= try e.band(skip);
        }
        return l;
    }

    fn bor(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.bxor(skip);
        while (e.tok == .pipe) {
            try e.next();
            l |= try e.bxor(skip);
        }
        return l;
    }

    fn land(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.bor(skip);
        while (e.tok == .land) {
            try e.next();
            const r = try e.bor(skip or l == 0);
            l = @intFromBool(l != 0 and r != 0);
        }
        return l;
    }

    fn lor(e: *Evaluator, skip: bool) Error!i64 {
        var l = try e.land(skip);
        while (e.tok == .lor) {
            try e.next();
            const r = try e.land(skip or l != 0);
            l = @intFromBool(l != 0 or r != 0);
        }
        return l;
    }

    fn ternary(e: *Evaluator, skip: bool) Error!i64 {
        const c = try e.lor(skip);
        if (e.tok != .quest) return c;
        try e.next();
        const a = try e.assignment(skip or c == 0);
        if (e.tok != .colon) return e.fail("expecting :", .{});
        try e.next();
        const b = try e.assignment(skip or c != 0);
        return if (c != 0) a else b;
    }

    fn assignment(e: *Evaluator, skip: bool) Error!i64 {
        if (e.tok == .name) {
            // a name followed by an assignment operator
            const snap = e.*;
            const name = e.name;
            try e.next();
            const op = e.tok;
            const is_assign = switch (op) {
                .assign, .a_mul, .a_div, .a_mod, .a_add, .a_sub, .a_shl, .a_shr, .a_and, .a_xor, .a_or => true,
                else => false,
            };
            if (is_assign) {
                try e.next();
                const r = try e.assignment(skip);
                if (skip) return r;
                const v: i64 = if (op == .assign) r else blk: {
                    const cur = try e.varValue(name);
                    const bop: Tok = switch (op) {
                        .a_mul => .star,
                        .a_div => .slash,
                        .a_mod => .percent,
                        .a_add => .plus,
                        .a_sub => .minus,
                        .a_shl => .shl,
                        .a_shr => .shr,
                        .a_and => .amp,
                        .a_xor => .caret,
                        else => .pipe,
                    };
                    break :blk try e.binop(bop, cur, r, false);
                };
                if (!e.env.set(e.env.ptr, name, v)) {
                    e.msg.* = std.fmt.allocPrint(e.arena, "{s}: is read only", .{name}) catch "is read only";
                    return error.Arith;
                }
                return v;
            }
            // not an assignment: back to the name and parse as an expression
            e.* = snap;
        }
        return e.ternary(skip);
    }

    fn binop(e: *Evaluator, op: Tok, l: i64, r: i64, skip: bool) Error!i64 {
        return switch (op) {
            .star => l *% r,
            .slash, .percent => blk: {
                if (skip) break :blk 0;
                if (r == 0) return e.fail("division by zero", .{});
                if (r == -1) break :blk if (op == .slash) 0 -% l else 0;
                break :blk if (op == .slash) @divTrunc(l, r) else @rem(l, r);
            },
            .plus => l +% r,
            .minus => l -% r,
            .shl => l << @as(u6, @truncate(@as(u64, @bitCast(r)))),
            .shr => l >> @as(u6, @truncate(@as(u64, @bitCast(r)))),
            .lt => @intFromBool(l < r),
            .le => @intFromBool(l <= r),
            .gt => @intFromBool(l > r),
            .ge => @intFromBool(l >= r),
            .eq => @intFromBool(l == r),
            .ne => @intFromBool(l != r),
            .amp => l & r,
            .caret => l ^ r,
            .pipe => l | r,
            else => unreachable,
        };
    }
};

/// A decimal, `0x` hex or `0` octal number, saturating at the 64-bit
/// maximum; null when the text is not one.
pub fn parseNumber(s: []const u8) ?i64 {
    if (s.len == 0) return null;
    var base: u8 = 10;
    var digits = s;
    if (s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) {
        base = 16;
        digits = s[2..];
        if (digits.len == 0) return null;
    } else if (s[0] == '0' and s.len > 1) {
        base = 8;
        digits = s[1..];
    }
    var v: u64 = 0;
    var sat = false;
    for (digits) |c| {
        const d = std.fmt.charToDigit(c, base) catch return null;
        if (sat) continue;
        const m = @mulWithOverflow(v, base);
        const a = if (m[1] == 0) @addWithOverflow(m[0], d) else m;
        if (a[1] != 0 or a[0] > std.math.maxInt(i64)) {
            sat = true;
            continue;
        }
        v = a[0];
    }
    if (sat) return std.math.maxInt(i64);
    return @intCast(v);
}

/// The same as bash reads a number: one too big for 64 bits wraps around
/// (`18446744073709551615` is -1) instead of saturating.
pub fn parseNumberWrap(s: []const u8) ?i64 {
    if (s.len == 0) return null;
    var base: u8 = 10;
    var digits = s;
    if (s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) {
        base = 16;
        digits = s[2..];
        if (digits.len == 0) return null;
    } else if (s[0] == '0' and s.len > 1) {
        base = 8;
        digits = s[1..];
    }
    var v: u64 = 0;
    for (digits) |c| {
        const d = std.fmt.charToDigit(c, base) catch return null;
        v = v *% base +% d;
    }
    return @bitCast(v);
}

/// `base#digits`: digits are 0-9, a-z (10 to 35), A-Z (36 to 61 when the
/// base is above 36, else the same as a-z), `@` 62 and `_` 63.
fn parseBased(base_text: []const u8, digits: []const u8) ?i64 {
    const base = std.fmt.parseInt(u8, base_text, 10) catch return null;
    if (base < 2 or base > 64 or digits.len == 0) return null;
    var v: u64 = 0;
    for (digits) |c| {
        const d: u8 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'z' => c - 'a' + 10,
            'A'...'Z' => if (base <= 36) c - 'A' + 10 else c - 'A' + 36,
            '@' => 62,
            '_' => 63,
            else => return null,
        };
        if (d >= base) return null;
        v = v *% base +% d;
    }
    return @bitCast(v);
}

/// The value of the expression `text`. On `error.Arith`, `msg` says why
/// (without the shell's name and line).
pub fn eval(arena: Allocator, env: Env, text: []const u8, msg: *[]const u8) Error!i64 {
    var e: Evaluator = .{ .arena = arena, .env = env, .text = text, .msg = msg };
    try e.next();
    if (e.tok == .end) return e.fail("expecting primary", .{});
    const v = try e.assignment(false);
    if (e.tok != .end) return e.fail("expecting EOF", .{});
    return v;
}

/// Whether dash reads `text` as an expression (a parse that evaluates
/// nothing: no variable is read or set).
fn dashParses(arena: Allocator, env: Env, text: []const u8) bool {
    var scratch: []const u8 = "";
    var e: Evaluator = .{ .arena = arena, .env = env, .text = text, .msg = &scratch };
    e.next() catch return false;
    if (e.tok == .end) return false;
    _ = e.assignment(true) catch return false;
    return e.tok == .end;
}

/// `eval` with bash's additions (see the header); `bash` (the shell called
/// "bash", or a bash-only construct such as `(( ))`) makes them the rule and
/// also a variable's text an expression of its own. An empty expression is 0
/// (but not one that dash reads). Under "sh" an expression that dash
/// reads is dash's (`$((x--1))` is `x - -1`), any other is bash's.
pub fn evalExt(arena: Allocator, env: Env, text: []const u8, msg: *[]const u8, bash: bool) Error!i64 {
    if (!bash and dashParses(arena, env, text)) return eval(arena, env, text, msg);
    // (an expression that dash cannot read is bash's whole: a variable's text is an expression too)
    var e: Evaluator = .{ .arena = arena, .env = env, .text = text, .msg = msg, .ext = true, .recurse = true };
    try e.next();
    if (e.tok == .end) return 0;
    const v = try e.expr(false);
    if (e.tok != .end) return e.fail("expecting EOF", .{});
    return v;
}

// ---------------------------------------------------------------- tests

const TestEnv = struct {
    names: [8][]const u8 = undefined,
    bufs: [8][24]u8 = undefined,
    lens: [8]usize = undefined,
    n: usize = 0,

    fn get(p: *anyopaque, name: []const u8) ?[]const u8 {
        const t: *TestEnv = @ptrCast(@alignCast(p));
        for (0..t.n) |i| if (std.mem.eql(u8, t.names[i], name)) return t.bufs[i][0..t.lens[i]];
        return null;
    }
    fn set(p: *anyopaque, name: []const u8, v: i64) bool {
        const t: *TestEnv = @ptrCast(@alignCast(p));
        var i: usize = 0;
        while (i < t.n and !std.mem.eql(u8, t.names[i], name)) i += 1;
        if (i == t.n) {
            t.names[i] = name;
            t.n += 1;
        }
        const s = std.fmt.bufPrint(&t.bufs[i], "{d}", .{v}) catch return false;
        t.lens[i] = s.len;
        return true;
    }
    fn env(t: *TestEnv) Env {
        return .{ .ptr = t, .get = get, .set = set };
    }
};

fn ev(text: []const u8) !i64 {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var te: TestEnv = .{};
    var msg: []const u8 = "";
    return eval(arena_state.allocator(), te.env(), text, &msg);
}

fn evBad(text: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var te: TestEnv = .{};
    var msg: []const u8 = "";
    try std.testing.expectError(error.Arith, eval(arena_state.allocator(), te.env(), text, &msg));
}

test "numbers" {
    try std.testing.expectEqual(@as(i64, 10), try ev("010 + 2"));
    try std.testing.expectEqual(@as(i64, 31), try ev("0x1f"));
    try std.testing.expectEqual(@as(i64, 39), try ev(" 0x1F + 010 "));
    try std.testing.expectEqual(std.math.maxInt(i64), try ev("18446744073709551615"));
    try std.testing.expectEqual(std.math.maxInt(i64), try ev("99999999999999999999"));
    try evBad("09");
    try evBad("0x");
    try evBad("1 2");
    try evBad("");
    try evBad("  ");
}

test "operators" {
    try std.testing.expectEqual(@as(i64, -2), try ev("-5 / 2"));
    try std.testing.expectEqual(@as(i64, -2), try ev("-5 % 3"));
    try std.testing.expectEqual(@as(i64, 8), try ev("1<<3"));
    try std.testing.expectEqual(@as(i64, -6), try ev("~5"));
    try std.testing.expectEqual(@as(i64, 1), try ev("!0"));
    try std.testing.expectEqual(@as(i64, 10), try ev("3>2?10:20"));
    try std.testing.expectEqual(@as(i64, 1), try ev("1<<64"));
    try std.testing.expectEqual(@as(i64, 2), try ev("1<<65"));
    try std.testing.expectEqual(@as(i64, -4), try ev("-8>>1"));
    try std.testing.expectEqual(@as(i64, 1), try ev("1 && 0 || 1"));
    try std.testing.expectEqual(@as(i64, 7), try ev("2 | 4 ^ 1 & 3"));
    try std.testing.expectEqual(@as(i64, 0), try ev("3 > 2 > 1"));
    try std.testing.expectEqual(@as(i64, 1), try ev("1 == 1 == 1"));
    try std.testing.expectEqual(@as(i64, 8), try ev("5 - - 3"));
    try std.testing.expectEqual(@as(i64, 5), try ev("!!5 + ~~5 - 1"));
    try std.testing.expectEqual(@as(i64, 2), try ev("1 ? 2 : 3 ? 4 : 5"));
    try std.testing.expectEqual(@as(i64, 3), try ev("0?1:0?2:3"));
    try std.testing.expectEqual(std.math.minInt(i64), try ev("9223372036854775807+1"));
    try std.testing.expectEqual(@as(i64, 0), try ev("0 && 1/0"));
    try std.testing.expectEqual(@as(i64, 1), try ev("1 || 1/0"));
    try std.testing.expectEqual(@as(i64, 2), try ev("1?2:1/0"));
    try evBad("1/0");
    try evBad("7 % 0");
    try evBad("1 +");
    try evBad("2**3");
    try evBad("1,2");
    try evBad("i++");
    try evBad("1 = 2");
    try evBad("(1");
    try evBad("\"1\"");
}

test "variables and assignment" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var te: TestEnv = .{};
    var msg: []const u8 = "";
    const a = arena_state.allocator();
    try std.testing.expectEqual(@as(i64, 5), try eval(a, te.env(), " x = 5 ", &msg));
    try std.testing.expectEqual(@as(i64, 7), try eval(a, te.env(), "x+=2", &msg));
    try std.testing.expectEqual(@as(i64, 21), try eval(a, te.env(), "x*=3", &msg));
    try std.testing.expectEqual(@as(i64, 42), try eval(a, te.env(), "x<<=1", &msg));
    try std.testing.expectEqual(@as(i64, 43), try eval(a, te.env(), "x + 1", &msg));
    try std.testing.expectEqual(@as(i64, 1), try eval(a, te.env(), "y+1", &msg));
    try std.testing.expectEqual(@as(i64, 4), try eval(a, te.env(), "a = b = 4", &msg));
    try std.testing.expectEqual(@as(i64, 3), try eval(a, te.env(), "(z = 3)", &msg));
    try std.testing.expectEqual(@as(i64, 3), try eval(a, te.env(), "z", &msg));
}
