//! grep -P: Perl-compatible expressions, with their own matcher.
//!
//! regex.zig finds the leftmost-LONGEST match (POSIX); Perl finds the
//! leftmost-FIRST one: the first path in priority order (greedy
//! repetition tries more first, a lazy one fewer, the left alternative
//! before the right), `a|ab` on `ab` is `a`, and `a?(ab)?` on `ab` is `a`.
//! A translation onto regex.zig would give a wrong match for such a
//! pattern, so -P has a backtracking matcher of its own here: the pattern
//! is parsed to a tree, compiled to a small program and run with an
//! explicit stack of choice points (no recursion on the text's length).
//!
//! Read as PCRE2 reads them, in the C locale (a character is a byte):
//! - literals, `.` (not the newline, unless `(?s)`), `^` `$` `\A` `\z`
//!   `\Z` (`^` and `$` see the line as a whole and `$` is only the very
//!   end, as GNU grep sets PCRE2's DOLLAR_ENDONLY; `\Z` is also before a
//!   last newline; `(?m)` makes both match at the inner newlines, which
//!   only a -z record has), `\b` `\B`;
//! - `\d \D \w \W \s \S \h \H \v \V \N`, and the escapes `\t \n \r \f \e
//!   \a \cX \xHH \x{H..} \0NN`, any other escaped punctuation is itself;
//!   `\Q...\E`, a lone `\E` is nothing;
//! - classes `[...]` with ranges, the escapes above (also `\b` as the
//!   backspace and `\NNN` octal), `[:alpha:]` and `[:^alpha:]` (alpha
//!   digit alnum upper lower space blank punct print graph cntrl xdigit
//!   word ascii);
//! - groups `(...)`, `(?:...)`, named `(?<n>...)` `(?'n'...)` `(?P<n>...)`,
//!   back-references `\1`..`\9` `\g1` `\g{-1}` `\g{n}` `\k<n>` `\k'n'`
//!   `\k{n}` `(?P=n)` (a group that has not taken part fails the match);
//! - `*` `+` `?` `{n}` `{n,}` `{n,m}`, each followed by `?` for the lazy
//!   form; an iteration that matches nothing ends a loop;
//! - `|`; the flags `i`, `s`, `m` as `(?i)` (to the end of the group, also
//!   over a later `|`), `(?-i)`, `(?i-s)`, `(?i:...)`, and `(?#...)`;
//! - look-ahead `(?=...)` `(?!...)`, look-behind `(?<=...)` `(?<!...)`
//!   (any expression of a bounded length of at most 255 bytes: it is
//!   tried at each start that can end where the assertion is), both
//!   atomic as in PCRE; `\K`, which makes the match start there (-o prints
//!   from it, -b counts to it).
//! -w is `(?<!\w)(?:...)(?!\w)` and -x is `^(?:...)$` around the
//! expression, which is what GNU grep does; -i is `(?i)` at the start.
//!
//! Anything else exits 2 with "-P: not supported: WHAT", never a guess:
//! atomic groups `(?>`, possessive quantifiers, recursion and subroutine
//! calls `(?R)` `(?1)` `(?&n)` `\g<n>`, conditionals `(?(`, branch reset
//! `(?|`, callouts, verbs `(*...)`, Unicode properties `\p` `\P`, `\R`
//! `\X` `\C` `\G` `\o{}`, the flags `x` `n` `U` `J` `X`, a `{,m}` quantifier
//! (PCRE2 versions differ on it), spaces inside a quantifier's braces,
//! `\K` inside a look-around, a quantifier after an assertion or after
//! another quantifier, a back-reference of two digits that names a group
//! (`\101` with fewer groups is an octal escape, as PCRE2 reads it), POSIX `[.x.]`
//! `[=x=]`. A pattern PCRE2 itself refuses (unmatched parenthesis,
//! nothing to repeat, a bad range, a reference to a group that does not
//! exist, an unbounded look-behind) exits 2 with a message too.
//!
//! Two speed-ups that PCRE2 has as well and that change no result: a line
//! that lacks a byte every match must contain is rejected at once, and a
//! pattern that starts with `.*` is tried at one start only.
//!
//! The work of a search is limited (`step_limit` program steps; and a
//! stack of at most `max_frames` choice points), as PCRE2's match limit
//! is: a pattern that backtracks without end gives error.PerlLimit,
//! which grep reports as "exceeded PCRE's backtracking limit", exit 2.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const regex = @import("regex.zig");

pub const Span = regex.Span;
pub const MatchError = Allocator.Error || error{PerlLimit};
pub const CompileError = error{ BadPattern, OutOfMemory };

pub const Options = struct { icase: bool = false, word: bool = false, line: bool = false };

const none = std.math.maxInt(usize);
const inf = std.math.maxInt(u32);
const max_prog = 1 << 19;
const max_nest = 200;
const max_count = 65535;
const max_look = 255;
const step_limit: usize = 50_000_000;
const max_frames: usize = 1 << 23;

const Set = [256]bool;

// assertion kinds
const a_bos = 0; // \A, and ^ without (?m)
const a_bol = 1; // ^ with (?m)
const a_eos = 2; // \z, and $ without (?m): GNU grep asks PCRE2 for DOLLAR_ENDONLY
const a_eos_nl = 3; // \Z: the end, or before a last newline
const a_eol = 4; // $ with (?m)
const a_wordb = 5;
const a_nwordb = 6;

const Look = struct { ahead: bool, neg: bool, sub: u32, lo: u32 = 0, hi: u32 = 0 };
const Repeat = struct { sub: u32, min: u32, max: u32, lazy: bool };

const Node = union(enum) {
    empty,
    char: struct { c: u8, icase: bool },
    any: bool, // true: also the newline
    set: u32,
    cat: []const u32,
    alt: []const u32,
    repeat: Repeat,
    group: struct { idx: u32, sub: u32 },
    backref: struct { idx: u32, icase: bool },
    assert: u32,
    look: Look,
    keep,
};

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn isSpaceCh(c: u8) bool {
    return c == ' ' or (c >= 9 and c <= 13);
}

/// The members of `\d \w \s \h \v` (lower case letter) and of their
/// complements (upper case).
fn escSet(k: u8) Set {
    var set: Set = @splat(false);
    for (0..256) |i| {
        const c: u8 = @intCast(i);
        const in = switch (std.ascii.toLower(k)) {
            'd' => std.ascii.isDigit(c),
            'w' => isWord(c),
            's' => isSpaceCh(c),
            'h' => c == 9 or c == 32 or c == 0xa0,
            'v' => (c >= 10 and c <= 13) or c == 0x85,
            else => false,
        };
        set[i] = if (std.ascii.isUpper(k)) !in else in;
    }
    return set;
}

const posix_names = [_][]const u8{ "alpha", "digit", "alnum", "upper", "lower", "space", "blank", "punct", "print", "graph", "cntrl", "xdigit", "word", "ascii" };

fn posixHas(k: usize, c: u8) bool {
    return switch (k) {
        0 => std.ascii.isAlphabetic(c),
        1 => std.ascii.isDigit(c),
        2 => std.ascii.isAlphanumeric(c),
        3 => std.ascii.isUpper(c),
        4 => std.ascii.isLower(c),
        5 => isSpaceCh(c),
        6 => c == ' ' or c == '\t',
        7 => c > 32 and c < 127 and !std.ascii.isAlphanumeric(c),
        8 => c >= 32 and c < 127,
        9 => c > 32 and c < 127,
        10 => c < 32 or c == 127,
        11 => std.ascii.isHex(c),
        12 => isWord(c),
        13 => c < 128,
        else => false,
    };
}

// ---------------------------------------------------------------- parsing

const Flagset = struct { i: bool = false, s: bool = false, m: bool = false };
const Atom = struct { node: u32, repeatable: bool = true };
const Quant = struct { min: u32, max: u32, lazy: bool };
const Brace = struct { min: u32, max: u32, len: usize };
const Name = struct { name: []const u8, idx: u32 };

const Parser = struct {
    arena: Allocator,
    pat: []const u8,
    diag: *[]const u8,
    i: usize = 0,
    nodes: std.ArrayList(Node) = .empty,
    sets: std.ArrayList(Set) = .empty,
    names: std.ArrayList(Name) = .empty,
    ngroups: u32 = 0,
    max_ref: u32 = 0,
    flags: Flagset = .{},
    nest: u32 = 0,
    look_depth: u32 = 0,
    quote: bool = false,

    fn bad(p: *Parser, comptime fmt: []const u8, args: anytype) CompileError {
        p.diag.* = std.fmt.allocPrint(p.arena, fmt, args) catch return error.OutOfMemory;
        return error.BadPattern;
    }

    fn unsupported(p: *Parser, what: []const u8) CompileError {
        return p.bad("-P: not supported: {s}", .{what});
    }

    fn add(p: *Parser, n: Node) CompileError!u32 {
        try p.nodes.append(p.arena, n);
        return @intCast(p.nodes.items.len - 1);
    }

    fn addSet(p: *Parser, set: Set) CompileError!u32 {
        try p.sets.append(p.arena, set);
        return p.add(.{ .set = @intCast(p.sets.items.len - 1) });
    }

    fn lit(p: *Parser, c: u8) CompileError!Atom {
        return .{ .node = try p.add(.{ .char = .{ .c = c, .icase = p.flags.i and std.ascii.isAlphabetic(c) } }) };
    }

    fn atEnd(p: *Parser) bool {
        return p.i >= p.pat.len;
    }

    fn parseAlt(p: *Parser) CompileError!u32 {
        p.nest += 1;
        defer p.nest -= 1;
        if (p.nest > max_nest) return p.bad("parentheses are too deeply nested", .{});
        var branches: std.ArrayList(u32) = .empty;
        while (true) {
            try branches.append(p.arena, try p.parseBranch());
            if (!p.atEnd() and p.pat[p.i] == '|' and !p.quote) {
                p.i += 1;
                continue;
            }
            break;
        }
        if (branches.items.len == 1) return branches.items[0];
        return p.add(.{ .alt = branches.items });
    }

    fn parseBranch(p: *Parser) CompileError!u32 {
        var items: std.ArrayList(u32) = .empty;
        while (!p.atEnd()) {
            const c = p.pat[p.i];
            if (!p.quote) {
                if (c == '|' or c == ')') break;
                if (c == '\\' and p.i + 1 < p.pat.len) {
                    if (p.pat[p.i + 1] == 'Q') {
                        p.quote = true;
                        p.i += 2;
                        continue;
                    }
                    if (p.pat[p.i + 1] == 'E') {
                        p.i += 2;
                        continue;
                    }
                }
            } else if (c == '\\' and p.i + 1 < p.pat.len and p.pat[p.i + 1] == 'E') {
                p.quote = false;
                p.i += 2;
                continue;
            }
            const atom = (try p.parseAtom()) orelse continue;
            var node = atom.node;
            if (try p.quantifier()) |q| {
                if (!atom.repeatable) return p.unsupported("a quantifier after an assertion");
                node = try p.add(.{ .repeat = .{ .sub = node, .min = q.min, .max = q.max, .lazy = q.lazy } });
                try p.noMoreQuantifier();
            }
            try items.append(p.arena, node);
        }
        if (items.items.len == 0) return p.add(.empty);
        if (items.items.len == 1) return items.items[0];
        return p.add(.{ .cat = items.items });
    }

    /// The `{n}`, `{n,}` or `{n,m}` that starts at `at`; null where it is
    /// no quantifier and the brace an ordinary character.
    fn brace(p: *Parser, at: usize) CompileError!?Brace {
        const close = mem.indexOfScalarPos(u8, p.pat, at + 1, '}') orelse return null;
        const body = p.pat[at + 1 .. close];
        if (body.len == 0) return null;
        var has_space = false;
        for (body) |ch| {
            if (ch == ' ') {
                has_space = true;
            } else if ((ch < '0' or ch > '9') and ch != ',') return null;
        }
        if (has_space) return p.unsupported("a quantifier with spaces in its braces");
        var lo_text = body;
        var hi_text: []const u8 = body;
        var has_comma = false;
        if (mem.indexOfScalar(u8, body, ',')) |cm| {
            has_comma = true;
            lo_text = body[0..cm];
            hi_text = body[cm + 1 ..];
            if (mem.indexOfScalar(u8, hi_text, ',') != null) return null;
        }
        if (lo_text.len == 0) {
            if (hi_text.len == 0) return null;
            return p.unsupported("a {,n} quantifier");
        }
        const lo = std.fmt.parseInt(u32, lo_text, 10) catch return p.bad("number too big in {{}} quantifier", .{});
        var hi: u32 = lo;
        if (has_comma) {
            hi = if (hi_text.len == 0) inf else std.fmt.parseInt(u32, hi_text, 10) catch return p.bad("number too big in {{}} quantifier", .{});
        }
        if (lo > max_count or (hi != inf and hi > max_count)) return p.bad("number too big in {{}} quantifier", .{});
        if (hi != inf and hi < lo) return p.bad("numbers out of order in {{}} quantifier", .{});
        return .{ .min = lo, .max = hi, .len = close + 1 - at };
    }

    /// A quantifier at the cursor (an `\E` before it is skipped), taken;
    /// the possessive form is refused.
    fn quantifier(p: *Parser) CompileError!?Quant {
        while (p.i + 1 < p.pat.len and p.pat[p.i] == '\\' and p.pat[p.i + 1] == 'E') {
            p.quote = false;
            p.i += 2;
        }
        if (p.quote or p.atEnd()) return null;
        var q: Quant = undefined;
        switch (p.pat[p.i]) {
            '*' => {
                q = .{ .min = 0, .max = inf, .lazy = false };
                p.i += 1;
            },
            '+' => {
                q = .{ .min = 1, .max = inf, .lazy = false };
                p.i += 1;
            },
            '?' => {
                q = .{ .min = 0, .max = 1, .lazy = false };
                p.i += 1;
            },
            '{' => {
                const b = (try p.brace(p.i)) orelse return null;
                q = .{ .min = b.min, .max = b.max, .lazy = false };
                p.i += b.len;
            },
            else => return null,
        }
        if (!p.atEnd()) {
            if (p.pat[p.i] == '?') {
                q.lazy = true;
                p.i += 1;
            } else if (p.pat[p.i] == '+') return p.unsupported("a possessive quantifier");
        }
        return q;
    }

    /// After a quantifier another one is not an expression PCRE reads in
    /// the way a translation could promise: refused.
    fn noMoreQuantifier(p: *Parser) CompileError!void {
        if (p.atEnd() or p.quote) return;
        switch (p.pat[p.i]) {
            '*', '+', '?' => return p.unsupported("a repeated quantifier"),
            '{' => if ((try p.brace(p.i)) != null) return p.unsupported("a repeated quantifier"),
            else => {},
        }
    }

    fn parseAtom(p: *Parser) CompileError!?Atom {
        const c = p.pat[p.i];
        if (p.quote) {
            p.i += 1;
            return try p.lit(c);
        }
        switch (c) {
            '(' => return p.parseGroup(),
            '[' => return try p.parseClass(),
            '.' => {
                p.i += 1;
                return .{ .node = try p.add(.{ .any = p.flags.s }) };
            },
            '^' => {
                p.i += 1;
                return .{ .node = try p.add(.{ .assert = if (p.flags.m) a_bol else a_bos }), .repeatable = false };
            },
            '$' => {
                p.i += 1;
                return .{ .node = try p.add(.{ .assert = if (p.flags.m) a_eol else a_eos }), .repeatable = false };
            },
            '\\' => return p.parseEscape(),
            '*', '+', '?' => return p.bad("quantifier does not follow a repeatable item", .{}),
            '{' => {
                if ((try p.brace(p.i)) != null) return p.bad("quantifier does not follow a repeatable item", .{});
                p.i += 1;
                return try p.lit('{');
            },
            else => {
                p.i += 1;
                return try p.lit(c);
            },
        }
    }

    fn isNameChar(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_';
    }

    /// A group name up to `close`, taken with the closing character.
    fn parseName(p: *Parser, close: u8) CompileError![]const u8 {
        const from = p.i;
        while (!p.atEnd() and isNameChar(p.pat[p.i])) p.i += 1;
        const name = p.pat[from..p.i];
        if (name.len == 0 or std.ascii.isDigit(name[0])) return p.bad("subpattern name expected", .{});
        if (p.atEnd() or p.pat[p.i] != close) return p.bad("syntax error in subpattern name (missing terminator?)", .{});
        p.i += 1;
        return name;
    }

    fn findName(p: *Parser, name: []const u8) ?u32 {
        for (p.names.items) |n| {
            if (mem.eql(u8, n.name, name)) return n.idx;
        }
        return null;
    }

    fn newGroup(p: *Parser, name: ?[]const u8) CompileError!u32 {
        p.ngroups += 1;
        if (p.ngroups > max_count) return p.bad("too many capturing groups", .{});
        if (name) |nm| {
            if (p.findName(nm) != null) return p.bad("two named subpatterns have the same name", .{});
            try p.names.append(p.arena, .{ .name = nm, .idx = p.ngroups });
        }
        return p.ngroups;
    }

    fn backrefAtom(p: *Parser, idx: u32) CompileError!Atom {
        if (idx > p.max_ref) p.max_ref = idx;
        return .{ .node = try p.add(.{ .backref = .{ .idx = idx, .icase = p.flags.i } }) };
    }

    /// The body of a group and its `)`; the flags in force before it come back.
    fn groupBody(p: *Parser, saved: Flagset) CompileError!u32 {
        const sub = try p.parseAlt();
        if (p.atEnd() or p.pat[p.i] != ')') return p.bad("missing closing parenthesis", .{});
        p.i += 1;
        p.flags = saved;
        return sub;
    }

    fn parseGroup(p: *Parser) CompileError!?Atom {
        p.i += 1; // the (
        const saved = p.flags;
        if (p.atEnd()) return p.bad("missing closing parenthesis", .{});
        if (p.pat[p.i] == '*') return p.unsupported("a (*VERB)");
        if (p.pat[p.i] != '?') {
            const idx = try p.newGroup(null);
            const sub = try p.groupBody(saved);
            return .{ .node = try p.add(.{ .group = .{ .idx = idx, .sub = sub } }) };
        }
        p.i += 1; // the ?
        if (p.atEnd()) return p.bad("unrecognized character after (? or (?-", .{});
        const d = p.pat[p.i];
        if (d == '-' and p.i + 1 < p.pat.len and std.ascii.isDigit(p.pat[p.i + 1])) return p.unsupported("a recursion or subroutine call");
        switch (d) {
            ':' => {
                p.i += 1;
                return .{ .node = try p.groupBody(saved) };
            },
            '=', '!' => {
                p.i += 1;
                return try p.lookGroup(true, d == '!', saved);
            },
            '<' => {
                if (p.i + 1 < p.pat.len and (p.pat[p.i + 1] == '=' or p.pat[p.i + 1] == '!')) {
                    const neg = p.pat[p.i + 1] == '!';
                    p.i += 2;
                    return try p.lookGroup(false, neg, saved);
                }
                p.i += 1;
                return try p.namedGroup('>', saved);
            },
            '\'' => {
                p.i += 1;
                return try p.namedGroup('\'', saved);
            },
            'P' => {
                if (p.i + 1 < p.pat.len and p.pat[p.i + 1] == '<') {
                    p.i += 2;
                    return try p.namedGroup('>', saved);
                }
                if (p.i + 1 < p.pat.len and p.pat[p.i + 1] == '=') {
                    p.i += 2;
                    const name = try p.parseName(')');
                    const idx = p.findName(name) orelse return p.bad("reference to non-existent subpattern", .{});
                    return try p.backrefAtom(idx);
                }
                if (p.i + 1 < p.pat.len and p.pat[p.i + 1] == '>') return p.unsupported("a recursion or subroutine call (?P>)");
                return p.bad("unrecognized character after (?P", .{});
            },
            '#' => {
                const close = mem.indexOfScalarPos(u8, p.pat, p.i, ')') orelse return p.bad("missing ) after (?# comment", .{});
                p.i = close + 1;
                return null;
            },
            '>' => return p.unsupported("an atomic group (?>"),
            '|' => return p.unsupported("a branch reset group (?|"),
            '(' => return p.unsupported("a conditional group (?("),
            'R', '&', '0'...'9', '+' => return p.unsupported("a recursion or subroutine call"),
            'C' => return p.unsupported("a callout (?C"),
            else => {},
        }
        // flags: (?i) (?-i) (?i-s:...)
        var f = p.flags;
        var on = true;
        while (true) {
            if (p.atEnd()) return p.bad("missing closing parenthesis", .{});
            const ch = p.pat[p.i];
            p.i += 1;
            switch (ch) {
                'i' => f.i = on,
                's' => f.s = on,
                'm' => f.m = on,
                '-' => on = false,
                'x', 'n', 'J', 'U', 'X', '^' => return p.bad("-P: not supported: the inline option '{c}'", .{ch}),
                ')' => {
                    p.flags = f;
                    return null;
                },
                ':' => {
                    p.flags = f;
                    return .{ .node = try p.groupBody(saved) };
                },
                else => return p.bad("unrecognized character after (? or (?-", .{}),
            }
        }
    }

    fn namedGroup(p: *Parser, close: u8, saved: Flagset) CompileError!Atom {
        const name = try p.parseName(close);
        const idx = try p.newGroup(name);
        const sub = try p.groupBody(saved);
        return .{ .node = try p.add(.{ .group = .{ .idx = idx, .sub = sub } }) };
    }

    fn lookGroup(p: *Parser, ahead: bool, neg: bool, saved: Flagset) CompileError!Atom {
        p.look_depth += 1;
        defer p.look_depth -= 1;
        const sub = try p.groupBody(saved);
        var l: Look = .{ .ahead = ahead, .neg = neg, .sub = sub };
        if (!ahead) {
            const r = lenRange(p.nodes.items, sub);
            if (r.hi == inf or r.hi > max_look) return p.bad("length of lookbehind assertion is not limited", .{});
            l.lo = r.lo;
            l.hi = r.hi;
        }
        return .{ .node = try p.add(.{ .look = l }), .repeatable = false };
    }

    /// The value of `\xHH` and `\x{H..}` after the `x`.
    fn hexValue(p: *Parser) CompileError!u8 {
        if (!p.atEnd() and p.pat[p.i] == '{') {
            const close = mem.indexOfScalarPos(u8, p.pat, p.i, '}') orelse return p.bad("missing terminating }} for \\x{{", .{});
            const digits = p.pat[p.i + 1 .. close];
            if (digits.len == 0) return p.bad("digits missing in \\x{{}} or \\o{{}} or \\N{{U+}}", .{});
            var v: u32 = 0;
            for (digits) |ch| {
                if (!std.ascii.isHex(ch)) return p.bad("non-hex character in \\x{{}} (closing brace missing?)", .{});
                v = v * 16 + (std.fmt.charToDigit(ch, 16) catch unreachable);
                if (v > 255) return p.bad("character code point value in \\x{{}} or \\o{{}} is too large", .{});
            }
            p.i = close + 1;
            return @intCast(v);
        }
        var v: u32 = 0;
        var n: usize = 0;
        while (n < 2 and !p.atEnd() and std.ascii.isHex(p.pat[p.i])) : (n += 1) {
            v = v * 16 + (std.fmt.charToDigit(p.pat[p.i], 16) catch unreachable);
            p.i += 1;
        }
        return @intCast(v);
    }

    /// Octal digits after a `\0`, at most `max` of them.
    fn octalValue(p: *Parser, first: u32, max: usize) u8 {
        var v: u32 = first;
        var n: usize = 0;
        while (n < max and !p.atEnd() and p.pat[p.i] >= '0' and p.pat[p.i] <= '7') : (n += 1) {
            v = v * 8 + (p.pat[p.i] - '0');
            p.i += 1;
        }
        return @truncate(v);
    }

    fn controlValue(p: *Parser) CompileError!u8 {
        if (p.atEnd()) return p.bad("\\c at end of pattern", .{});
        const ch = p.pat[p.i];
        if (ch < 32 or ch > 126) return p.bad("\\c must be followed by a printable ASCII character", .{});
        p.i += 1;
        return std.ascii.toUpper(ch) ^ 0x40;
    }

    fn parseEscape(p: *Parser) CompileError!?Atom {
        if (p.i + 1 >= p.pat.len) return p.bad("\\ at end of pattern", .{});
        const d = p.pat[p.i + 1];
        p.i += 2;
        switch (d) {
            'd', 'D', 'w', 'W', 's', 'S', 'h', 'H', 'v', 'V' => return .{ .node = try p.addSet(escSet(d)) },
            'N' => {
                var s: Set = @splat(true);
                s['\n'] = false;
                return .{ .node = try p.addSet(s) };
            },
            'b' => return .{ .node = try p.add(.{ .assert = a_wordb }), .repeatable = false },
            'B' => return .{ .node = try p.add(.{ .assert = a_nwordb }), .repeatable = false },
            'A' => return .{ .node = try p.add(.{ .assert = a_bos }), .repeatable = false },
            'z' => return .{ .node = try p.add(.{ .assert = a_eos }), .repeatable = false },
            'Z' => return .{ .node = try p.add(.{ .assert = a_eos_nl }), .repeatable = false },
            'G' => return p.unsupported("\\G"),
            'K' => {
                if (p.look_depth > 0) return p.unsupported("\\K inside a look-around");
                return .{ .node = try p.add(.keep), .repeatable = false };
            },
            't' => return try p.lit('\t'),
            'n' => return try p.lit('\n'),
            'r' => return try p.lit('\r'),
            'f' => return try p.lit(12),
            'e' => return try p.lit(27),
            'a' => return try p.lit(7),
            'x' => return try p.lit(try p.hexValue()),
            'c' => return try p.lit(try p.controlValue()),
            '0' => return try p.lit(p.octalValue(0, 2)),
            '1'...'9' => {
                if (!p.atEnd() and std.ascii.isDigit(p.pat[p.i])) {
                    // PCRE2: a number of two digits or more is a back reference when it starts with 8 or 9 or
                    // names a group already opened; otherwise up to three octal digits are the character
                    var n: u64 = d - '0';
                    var k = p.i;
                    while (k < p.pat.len and std.ascii.isDigit(p.pat[k]) and n < 100000) : (k += 1) n = n * 10 + (p.pat[k] - '0');
                    if (d >= '8' or n <= p.ngroups) return p.unsupported("a back reference of two digits");
                    var v: u32 = d - '0';
                    var cnt: usize = 0;
                    while (cnt < 2 and !p.atEnd() and p.pat[p.i] >= '0' and p.pat[p.i] <= '7') : (cnt += 1) {
                        v = v * 8 + (p.pat[p.i] - '0');
                        p.i += 1;
                    }
                    if (v > 255) return p.bad("octal value is greater than \\377 in 8-bit non-UTF-8 mode", .{});
                    return try p.lit(@intCast(v));
                }
                return try p.backrefAtom(d - '0');
            },
            'g' => return try p.parseG(),
            'k' => {
                if (p.atEnd()) return p.bad("\\k is not followed by a braced, angle-bracketed, or quoted name", .{});
                const open = p.pat[p.i];
                const close: u8 = switch (open) {
                    '<' => '>',
                    '\'' => '\'',
                    '{' => '}',
                    else => return p.bad("\\k is not followed by a braced, angle-bracketed, or quoted name", .{}),
                };
                p.i += 1;
                const name = try p.parseName(close);
                const idx = p.findName(name) orelse return p.bad("reference to non-existent subpattern", .{});
                return try p.backrefAtom(idx);
            },
            'p', 'P' => return p.unsupported("a Unicode property \\p"),
            'R' => return p.unsupported("\\R"),
            'X' => return p.unsupported("\\X"),
            'C' => return p.unsupported("\\C"),
            'o' => return p.unsupported("\\o{}"),
            else => {
                if (std.ascii.isAlphanumeric(d)) return p.bad("unrecognized character follows \\", .{});
                return try p.lit(d);
            },
        }
    }

    /// `\g1`, `\g{1}`, `\g{-1}`, `\g{name}` after the `g`.
    fn parseG(p: *Parser) CompileError!Atom {
        if (p.atEnd()) return p.bad("a numbered reference must not be zero", .{});
        if (p.pat[p.i] == '<' or p.pat[p.i] == '\'') return p.unsupported("a subroutine call \\g<>");
        var text: []const u8 = undefined;
        if (p.pat[p.i] == '{') {
            const close = mem.indexOfScalarPos(u8, p.pat, p.i, '}') orelse return p.bad("\\g is not followed by a braced, angle-bracketed, or quoted name/number or by a plain number", .{});
            text = p.pat[p.i + 1 .. close];
            p.i = close + 1;
        } else {
            const from = p.i;
            if (p.pat[p.i] == '-') p.i += 1;
            while (!p.atEnd() and std.ascii.isDigit(p.pat[p.i])) p.i += 1;
            text = p.pat[from..p.i];
        }
        if (text.len == 0) return p.bad("\\g is not followed by a braced, angle-bracketed, or quoted name/number or by a plain number", .{});
        const numeric = text[0] == '-' or text[0] == '+' or std.ascii.isDigit(text[0]);
        if (!numeric) {
            const idx = p.findName(text) orelse return p.bad("reference to non-existent subpattern", .{});
            return p.backrefAtom(idx);
        }
        if (text[0] == '+') return p.unsupported("a relative forward reference");
        const v = std.fmt.parseInt(i64, text, 10) catch return p.bad("reference to non-existent subpattern", .{});
        const idx: i64 = if (v < 0) @as(i64, p.ngroups) + 1 + v else v;
        if (idx <= 0 or idx > max_count) return p.bad("reference to non-existent subpattern", .{});
        return p.backrefAtom(@intCast(idx));
    }

    /// `[:name:]` at the cursor (which is at the `[`): the class's number
    /// and whether it is negated, the cursor after it; null when the text
    /// is no such name and the bracket an ordinary member.
    fn posixClass(p: *Parser) CompileError!?struct { k: usize, neg: bool } {
        if (p.i + 1 >= p.pat.len or p.pat[p.i + 1] != ':') return null;
        const end = mem.indexOfPos(u8, p.pat, p.i + 2, ":]") orelse return null;
        var name = p.pat[p.i + 2 .. end];
        var neg = false;
        if (name.len > 0 and name[0] == '^') {
            neg = true;
            name = name[1..];
        }
        if (name.len == 0) return null;
        for (name) |ch| {
            if (!std.ascii.isAlphabetic(ch)) return null;
        }
        for (posix_names, 0..) |pn, k| {
            if (mem.eql(u8, pn, name)) {
                p.i = end + 2;
                return .{ .k = k, .neg = neg };
            }
        }
        return p.bad("unknown POSIX class name", .{});
    }

    const Elem = union(enum) { ch: u8, set: Set };

    /// One member of a class: a character, or a set (`\d`, `[:alpha:]`).
    fn classElem(p: *Parser) CompileError!?Elem {
        const c = p.pat[p.i];
        if (c == '[' and p.i + 1 < p.pat.len) {
            const n = p.pat[p.i + 1];
            if (n == ':') {
                if (try p.posixClass()) |pc| {
                    var s: Set = @splat(false);
                    for (0..256) |b| {
                        const has = posixHas(pc.k, @intCast(b));
                        s[b] = if (pc.neg) !has else has;
                    }
                    return .{ .set = s };
                }
            } else if (n == '.' or n == '=') {
                if (mem.indexOfPos(u8, p.pat, p.i + 2, &[_]u8{ n, ']' }) != null) return p.bad("POSIX collating elements are not supported", .{});
            }
        }
        if (c != '\\') {
            p.i += 1;
            return .{ .ch = c };
        }
        if (p.i + 1 >= p.pat.len) return p.bad("\\ at end of pattern", .{});
        const d = p.pat[p.i + 1];
        p.i += 2;
        switch (d) {
            'd', 'D', 'w', 'W', 's', 'S', 'h', 'H', 'v', 'V' => return .{ .set = escSet(d) },
            'b' => return .{ .ch = 8 },
            't' => return .{ .ch = '\t' },
            'n' => return .{ .ch = '\n' },
            'r' => return .{ .ch = '\r' },
            'f' => return .{ .ch = 12 },
            'e' => return .{ .ch = 27 },
            'a' => return .{ .ch = 7 },
            'x' => return .{ .ch = try p.hexValue() },
            'c' => return .{ .ch = try p.controlValue() },
            '0' => return .{ .ch = p.octalValue(0, 2) },
            '1'...'7' => return .{ .ch = p.octalValue(d - '0', 2) },
            'E' => return null,
            'Q' => return p.unsupported("\\Q inside a character class"),
            'p', 'P' => return p.unsupported("a Unicode property \\p"),
            '8', '9' => return p.unsupported("\\8 or \\9 inside a character class"),
            else => {
                if (std.ascii.isAlphanumeric(d)) return p.bad("escape sequence is invalid in character class", .{});
                return .{ .ch = d };
            },
        }
    }

    fn parseClass(p: *Parser) CompileError!Atom {
        p.i += 1; // the [
        var set: Set = @splat(false);
        var neg = false;
        if (!p.atEnd() and p.pat[p.i] == '^') {
            neg = true;
            p.i += 1;
        }
        // `[:alpha:]` outside a class
        if (!p.atEnd() and p.pat[p.i] == ':') {
            var j = p.i + 1;
            while (j < p.pat.len and std.ascii.isAlphabetic(p.pat[j])) j += 1;
            if (j > p.i + 1 and j + 1 < p.pat.len and p.pat[j] == ':' and p.pat[j + 1] == ']') return p.bad("POSIX named classes are supported only within a class", .{});
        }
        var first = true;
        while (true) {
            if (p.atEnd()) return p.bad("missing terminating ] for character class", .{});
            if (p.pat[p.i] == ']' and !first) {
                p.i += 1;
                break;
            }
            first = false;
            const e = (try p.classElem()) orelse continue;
            switch (e) {
                .set => |s| {
                    for (0..256) |b| {
                        if (s[b]) set[b] = true;
                    }
                    if (p.i + 1 < p.pat.len and p.pat[p.i] == '-' and p.pat[p.i + 1] != ']') return p.bad("invalid range in character class", .{});
                },
                .ch => |lo| {
                    if (p.i + 1 < p.pat.len and p.pat[p.i] == '-' and p.pat[p.i + 1] != ']') {
                        p.i += 1;
                        const he = (try p.classElem()) orelse return p.bad("invalid range in character class", .{});
                        const hi = switch (he) {
                            .ch => |h| h,
                            .set => return p.bad("invalid range in character class", .{}),
                        };
                        if (hi < lo) return p.bad("range out of order in character class", .{});
                        for (@as(usize, lo)..@as(usize, hi) + 1) |b| set[b] = true;
                    } else set[lo] = true;
                },
            }
        }
        if (p.flags.i) {
            for ('a'..'z' + 1) |l| {
                const u = l - 32;
                if (set[l] or set[u]) {
                    set[l] = true;
                    set[u] = true;
                }
            }
        }
        if (neg) {
            for (&set) |*b| b.* = !b.*;
        }
        return .{ .node = try p.addSet(set) };
    }
};

const Range = struct { lo: u32, hi: u32 };

fn satAdd(a: u32, b: u32) u32 {
    if (a == inf or b == inf) return inf;
    const s = @as(u64, a) + b;
    return if (s >= inf) inf else @intCast(s);
}

fn satMul(a: u32, b: u32) u32 {
    if (a == 0 or b == 0) return 0;
    if (a == inf or b == inf) return inf;
    const s = @as(u64, a) * b;
    return if (s >= inf) inf else @intCast(s);
}

/// The shortest and the longest length a node can match (inf: no limit).
fn lenRange(nodes: []const Node, n: u32) Range {
    switch (nodes[n]) {
        .empty, .assert, .look, .keep => return .{ .lo = 0, .hi = 0 },
        .char, .any, .set => return .{ .lo = 1, .hi = 1 },
        .backref => return .{ .lo = 0, .hi = inf },
        .cat => |items| {
            var r: Range = .{ .lo = 0, .hi = 0 };
            for (items) |x| {
                const s = lenRange(nodes, x);
                r = .{ .lo = satAdd(r.lo, s.lo), .hi = satAdd(r.hi, s.hi) };
            }
            return r;
        },
        .alt => |items| {
            var r: Range = .{ .lo = inf, .hi = 0 };
            for (items) |x| {
                const s = lenRange(nodes, x);
                r = .{ .lo = @min(r.lo, s.lo), .hi = @max(r.hi, s.hi) };
            }
            return r;
        },
        .repeat => |rp| {
            const s = lenRange(nodes, rp.sub);
            return .{ .lo = satMul(s.lo, rp.min), .hi = if (rp.max == 0) 0 else satMul(s.hi, rp.max) };
        },
        .group => |g| return lenRange(nodes, g.sub),
    }
}

fn nullable(nodes: []const Node, n: u32) bool {
    return switch (nodes[n]) {
        .empty, .backref, .assert, .look, .keep => true,
        .char, .any, .set => false,
        .cat => |items| for (items) |x| {
            if (!nullable(nodes, x)) break false;
        } else true,
        .alt => |items| for (items) |x| {
            if (nullable(nodes, x)) break true;
        } else false,
        .repeat => |r| r.min == 0 or nullable(nodes, r.sub),
        .group => |g| nullable(nodes, g.sub),
    };
}

// ------------------------------------------------------------- the program

const Op = enum(u8) { char, char2, any, dot, set, split, jmp, gopen, gclose, assert, backref, keep, look, lookend, mark, chk, match };

const Inst = struct { op: Op, a: u32 = 0, b: u32 = 0, c: u32 = 0, d: u32 = 0 };

const Frame = struct { restore: bool, a: u32, b: usize };

const Gen = struct {
    arena: Allocator,
    diag: *[]const u8,
    nodes: []const Node,
    insts: std.ArrayList(Inst) = .empty,
    nmarks: u32 = 0,
    base_marks: u32,
    rec: u32 = 0,

    fn pc(g: *const Gen) u32 {
        return @intCast(g.insts.items.len);
    }

    fn put(g: *Gen, in: Inst) CompileError!void {
        if (g.insts.items.len >= max_prog) {
            g.diag.* = "regular expression is too large";
            return error.BadPattern;
        }
        try g.insts.append(g.arena, in);
    }

    fn emit(g: *Gen, n: u32) CompileError!void {
        g.rec += 1;
        defer g.rec -= 1;
        if (g.rec > 4 * max_nest) {
            g.diag.* = "regular expression is too large";
            return error.BadPattern;
        }
        switch (g.nodes[n]) {
            .empty => {},
            .char => |ch| {
                if (ch.icase) {
                    try g.put(.{ .op = .char2, .a = std.ascii.toLower(ch.c), .b = std.ascii.toUpper(ch.c) });
                } else try g.put(.{ .op = .char, .a = ch.c });
            },
            .any => |dotall| try g.put(.{ .op = if (dotall) .any else .dot }),
            .set => |s| try g.put(.{ .op = .set, .a = s }),
            .cat => |items| for (items) |x| try g.emit(x),
            .alt => |bs| {
                var jumps: std.ArrayList(u32) = .empty;
                for (bs, 0..) |b, k| {
                    if (k + 1 < bs.len) {
                        const sp = g.pc();
                        try g.put(.{ .op = .split, .a = sp + 1 });
                        try g.emit(b);
                        try jumps.append(g.arena, g.pc());
                        try g.put(.{ .op = .jmp });
                        g.insts.items[sp].b = g.pc();
                    } else try g.emit(b);
                }
                for (jumps.items) |j| g.insts.items[j].a = g.pc();
            },
            .group => |gr| {
                try g.put(.{ .op = .gopen, .a = gr.idx });
                try g.emit(gr.sub);
                try g.put(.{ .op = .gclose, .a = gr.idx });
            },
            .backref => |b| try g.put(.{ .op = .backref, .a = b.idx, .b = @intFromBool(b.icase) }),
            .assert => |a| try g.put(.{ .op = .assert, .a = a }),
            .keep => try g.put(.{ .op = .keep }),
            .look => |l| {
                const at = g.pc();
                try g.put(.{ .op = .look, .a = @as(u32, if (l.ahead) 0 else 1) | @as(u32, if (l.neg) 2 else 0), .b = l.lo, .c = l.hi });
                try g.emit(l.sub);
                try g.put(.{ .op = .lookend });
                g.insts.items[at].d = g.pc();
            },
            .repeat => |r| try g.emitRepeat(r),
        }
    }

    fn emitRepeat(g: *Gen, r: Repeat) CompileError!void {
        if (r.max == 0) return;
        var k: u32 = 0;
        while (k < r.min) : (k += 1) try g.emit(r.sub);
        if (r.max == inf) {
            const guard = nullable(g.nodes, r.sub);
            const slot = g.base_marks + g.nmarks;
            if (guard) g.nmarks += 1;
            const l0 = g.pc();
            try g.put(.{ .op = .split });
            const l1 = g.pc();
            if (guard) try g.put(.{ .op = .mark, .a = slot });
            try g.emit(r.sub);
            var chk_at: u32 = 0;
            if (guard) {
                chk_at = g.pc();
                try g.put(.{ .op = .chk, .a = slot });
            }
            try g.put(.{ .op = .jmp, .a = l0 });
            const end = g.pc();
            if (guard) g.insts.items[chk_at].b = end;
            if (r.lazy) {
                g.insts.items[l0].a = end;
                g.insts.items[l0].b = l1;
            } else {
                g.insts.items[l0].a = l1;
                g.insts.items[l0].b = end;
            }
            return;
        }
        var splits: std.ArrayList(u32) = .empty;
        k = r.min;
        while (k < r.max) : (k += 1) {
            try splits.append(g.arena, g.pc());
            try g.put(.{ .op = .split });
            try g.emit(r.sub);
        }
        const end = g.pc();
        for (splits.items) |sp| {
            if (r.lazy) {
                g.insts.items[sp].a = end;
                g.insts.items[sp].b = sp + 1;
            } else {
                g.insts.items[sp].a = sp + 1;
                g.insts.items[sp].b = end;
            }
        }
    }
};

pub const Regex = struct {
    prog: []const Inst,
    sets: []const Set,
    /// Slots: 0 is where `\K` was, then three for each group (the start,
    /// the end, and the start of the iteration in progress), then one for
    /// each guarded loop.
    nslots: usize,
    first: Set,
    first_one: i16,
    can_empty: bool,
    /// The program starts with `\A`: no start but the first can match.
    anchored: bool,
    /// A byte every match contains (a literal that cannot be skipped), or
    /// -1: a line without it is rejected at once, as PCRE2 does, so the
    /// patterns that would backtrack for ever on such a line are fast.
    required: i16,
    /// The expression starts with `.*`: a start that fails fails every
    /// later start up to the next newline (1), or all of them (2: `(?s)`).
    dotstar: u8,
    arena: Allocator,
    w: []usize,
    stack: std.ArrayList(Frame) = .empty,
    text: []const u8 = "",
    steps: usize = 0,

    fn nextFirst(re: *const Regex, text: []const u8, i: usize) ?usize {
        if (re.first_one >= 0) return mem.indexOfScalarPos(u8, text, i, @intCast(re.first_one));
        var k = i;
        while (k < text.len) : (k += 1) {
            if (re.first[text[k]]) return k;
        }
        return null;
    }

    fn push(re: *Regex, f: Frame) MatchError!void {
        if (re.stack.items.len >= max_frames) return error.PerlLimit;
        try re.stack.append(re.arena, f);
    }

    fn save(re: *Regex, slot: u32, v: usize) MatchError!void {
        try re.push(.{ .restore = true, .a = slot, .b = re.w[slot] });
        re.w[slot] = v;
    }

    /// Undo and drop every frame above `mark`.
    fn unwind(re: *Regex, mark: usize) void {
        while (re.stack.items.len > mark) {
            const f = re.stack.pop().?;
            if (f.restore) re.w[f.a] = f.b;
        }
    }

    /// Drop the choice points above `mark` and keep the restores (a
    /// look-around is atomic, but the groups it set are undone when the
    /// match backtracks past it).
    fn compact(re: *Regex, mark: usize) void {
        var j = mark;
        var i = mark;
        while (i < re.stack.items.len) : (i += 1) {
            if (re.stack.items[i].restore) {
                re.stack.items[j] = re.stack.items[i];
                j += 1;
            }
        }
        re.stack.shrinkRetainingCapacity(j);
    }

    fn assertOk(re: *const Regex, kind: u32, pos: usize) bool {
        const text = re.text;
        return switch (kind) {
            a_bos => pos == 0,
            a_bol => pos == 0 or text[pos - 1] == '\n',
            a_eos => pos == text.len,
            a_eos_nl => pos == text.len or (pos + 1 == text.len and text[pos] == '\n'),
            a_eol => pos == text.len or text[pos] == '\n',
            a_wordb, a_nwordb => blk: {
                const wp = pos > 0 and isWord(text[pos - 1]);
                const wn = pos < text.len and isWord(text[pos]);
                break :blk (wp != wn) == (kind == a_wordb);
            },
            else => false,
        };
    }

    /// Run from `pc0` at `pos0` to a `match` or `lookend` (which must end
    /// at `end_at` unless that is `none`): the end, or null after every
    /// path failed (the frames it pushed are gone then).
    fn run(re: *Regex, pc0: u32, pos0: usize, end_at: usize) MatchError!?usize {
        const text = re.text;
        const w = re.w;
        const base = re.stack.items.len;
        var pc = pc0;
        var pos = pos0;
        while (true) {
            re.steps += 1;
            if (re.steps > step_limit) return error.PerlLimit;
            const in = re.prog[pc];
            var ok = true;
            switch (in.op) {
                .char => if (pos < text.len and text[pos] == in.a) {
                    pos += 1;
                    pc += 1;
                } else {
                    ok = false;
                },
                .char2 => if (pos < text.len and (text[pos] == in.a or text[pos] == in.b)) {
                    pos += 1;
                    pc += 1;
                } else {
                    ok = false;
                },
                .any => if (pos < text.len) {
                    pos += 1;
                    pc += 1;
                } else {
                    ok = false;
                },
                .dot => if (pos < text.len and text[pos] != '\n') {
                    pos += 1;
                    pc += 1;
                } else {
                    ok = false;
                },
                .set => if (pos < text.len and re.sets[in.a][text[pos]]) {
                    pos += 1;
                    pc += 1;
                } else {
                    ok = false;
                },
                .split => {
                    try re.push(.{ .restore = false, .a = in.b, .b = pos });
                    pc = in.a;
                },
                .jmp => pc = in.a,
                .gopen => {
                    try re.save(3 * in.a, pos);
                    pc += 1;
                },
                .gclose => {
                    const tmp = w[3 * in.a];
                    try re.save(3 * in.a - 2, tmp);
                    try re.save(3 * in.a - 1, pos);
                    pc += 1;
                },
                .keep => {
                    try re.save(0, pos);
                    pc += 1;
                },
                .mark => {
                    try re.save(in.a, pos);
                    pc += 1;
                },
                .chk => pc = if (pos == w[in.a]) in.b else pc + 1,
                .assert => {
                    if (re.assertOk(in.a, pos)) pc += 1 else ok = false;
                },
                .backref => {
                    const s = w[3 * in.a - 2];
                    const e = w[3 * in.a - 1];
                    if (s == none or e == none) {
                        ok = false;
                    } else {
                        const len = e - s;
                        if (text.len - pos < len) {
                            ok = false;
                        } else {
                            const same = if (in.b != 0)
                                std.ascii.eqlIgnoreCase(text[s..e], text[pos..][0..len])
                            else
                                mem.eql(u8, text[s..e], text[pos..][0..len]);
                            if (same) {
                                pos += len;
                                pc += 1;
                            } else ok = false;
                        }
                    }
                },
                .look => {
                    const neg = in.a & 2 != 0;
                    const behind = in.a & 1 != 0;
                    const mark = re.stack.items.len;
                    var matched = false;
                    if (!behind) {
                        matched = (try re.run(pc + 1, pos, none)) != null;
                    } else {
                        var l = in.b;
                        while (l <= in.c and l <= pos) : (l += 1) {
                            if ((try re.run(pc + 1, pos - l, pos)) != null) {
                                matched = true;
                                break;
                            }
                        }
                    }
                    if (matched) {
                        if (neg) {
                            re.unwind(mark);
                            ok = false;
                        } else {
                            re.compact(mark);
                            pc = in.d;
                        }
                    } else if (neg) {
                        pc = in.d;
                    } else ok = false;
                },
                .lookend => {
                    if (end_at != none and pos != end_at) {
                        ok = false;
                    } else return pos;
                },
                .match => return pos,
            }
            if (!ok) {
                while (true) {
                    if (re.stack.items.len == base) return null;
                    const f = re.stack.pop().?;
                    if (f.restore) {
                        w[f.a] = f.b;
                        continue;
                    }
                    pc = f.a;
                    pos = f.b;
                    break;
                }
            }
        }
    }

    /// The first match (leftmost, and at that start the first path in
    /// priority order) that starts at or after `from`. `text` is the
    /// whole line: `^`, `\b` and look-behind see what is before `from`.
    /// The span starts at `\K` when the pattern has one.
    pub fn find(re: *Regex, text: []const u8, from: usize) MatchError!?Span {
        if (from > text.len) return null;
        re.text = text;
        re.steps = 0;
        if (re.required >= 0 and mem.indexOfScalarPos(u8, text, from, @intCast(re.required)) == null) return null;
        var start = from;
        while (start <= text.len) : (start += 1) {
            if (!re.can_empty) start = re.nextFirst(text, start) orelse return null;
            @memset(re.w, none);
            re.stack.clearRetainingCapacity();
            if (try re.run(0, start, none)) |end| {
                var s = if (re.w[0] != none) re.w[0] else start;
                if (s > end) s = end;
                return .{ .start = s, .end = end };
            }
            if (re.anchored) return null;
            if (re.dotstar != 0) {
                if (re.dotstar == 2) return null;
                start = mem.indexOfScalarPos(u8, text, start, '\n') orelse return null;
            }
        }
        return null;
    }

    pub fn any(re: *Regex, text: []const u8) MatchError!bool {
        return (try re.find(text, 0)) != null;
    }
};

/// A byte that every match of `n` has: the last literal (not folded by
/// -i) of a sequence, looked for through groups and repetitions that
/// must happen at least once.
fn requiredByte(nodes: []const Node, n: u32) ?u8 {
    switch (nodes[n]) {
        .char => |ch| return if (ch.icase) null else ch.c,
        .cat => |items| {
            var k = items.len;
            while (k > 0) {
                k -= 1;
                if (requiredByte(nodes, items[k])) |c| return c;
            }
            return null;
        },
        .group => |g| return requiredByte(nodes, g.sub),
        .repeat => |r| return if (r.min >= 1) requiredByte(nodes, r.sub) else null,
        else => return null,
    }
}

fn computeFirst(arena: Allocator, prog: []const Inst, sets: []const Set, first: *Set, first_one: *i16, can_empty: *bool) Allocator.Error!void {
    first.* = @splat(false);
    can_empty.* = false;
    const visited = try arena.alloc(bool, prog.len);
    @memset(visited, false);
    var stack: std.ArrayList(u32) = .empty;
    try stack.append(arena, 0);
    while (stack.pop()) |pc| {
        if (visited[pc]) continue;
        visited[pc] = true;
        const in = prog[pc];
        switch (in.op) {
            .jmp => try stack.append(arena, in.a),
            .split => {
                try stack.append(arena, in.a);
                try stack.append(arena, in.b);
            },
            .chk => {
                try stack.append(arena, in.b);
                try stack.append(arena, pc + 1);
            },
            .gopen, .gclose, .assert, .keep, .mark => try stack.append(arena, pc + 1),
            // a look-around is nothing consumed: go on after it
            .look => try stack.append(arena, in.d),
            .char => first[in.a] = true,
            .char2 => {
                first[in.a] = true;
                first[in.b] = true;
            },
            .any => first.* = @splat(true),
            .dot => first.* = @splat(true),
            .set => for (0..256) |c| {
                if (sets[in.a][c]) first[c] = true;
            },
            .backref => {
                first.* = @splat(true);
                can_empty.* = true;
            },
            .match => can_empty.* = true,
            .lookend => unreachable,
        }
    }
    var count: usize = 0;
    var which: i16 = -1;
    for (first.*, 0..) |b, c| {
        if (b) {
            count += 1;
            which = @intCast(c);
        }
    }
    first_one.* = if (count == 1) which else -1;
}

/// Compile one pattern. On `error.BadPattern` `diag` says why (a message
/// for grep to print after its name).
pub fn compile(arena: Allocator, pattern: []const u8, o: Options, diag: *[]const u8) CompileError!Regex {
    var p: Parser = .{ .arena = arena, .pat = pattern, .diag = diag };
    p.flags.i = o.icase;
    var root = try p.parseAlt();
    if (!p.atEnd()) return p.bad("unmatched closing parenthesis", .{});
    if (p.max_ref > p.ngroups) return p.bad("reference to non-existent subpattern", .{});
    var dotstar: u8 = 0;
    if (!o.line and !o.word) {
        const head = switch (p.nodes.items[root]) {
            .cat => |items| items[0],
            else => root,
        };
        switch (p.nodes.items[head]) {
            .repeat => |r| if (r.min == 0 and r.max == inf) switch (p.nodes.items[r.sub]) {
                .any => |dotall| dotstar = if (dotall) 2 else 1,
                else => {},
            },
            else => {},
        }
    }
    // GNU grep's own wrappers for -x and -w
    if (o.line) {
        const a = try p.add(.{ .assert = a_bos });
        const z = try p.add(.{ .assert = a_eos });
        const items = try arena.dupe(u32, &.{ a, root, z });
        root = try p.add(.{ .cat = items });
    } else if (o.word) {
        var wset: Set = @splat(false);
        for (0..256) |c| wset[c] = isWord(@intCast(c));
        const ws1 = try p.addSet(wset);
        const ws2 = try p.addSet(wset);
        const before = try p.add(.{ .look = .{ .ahead = false, .neg = true, .sub = ws1, .lo = 1, .hi = 1 } });
        const after = try p.add(.{ .look = .{ .ahead = true, .neg = true, .sub = ws2 } });
        const items = try arena.dupe(u32, &.{ before, root, after });
        root = try p.add(.{ .cat = items });
    }
    var g: Gen = .{
        .arena = arena,
        .diag = diag,
        .nodes = p.nodes.items,
        .base_marks = 3 * p.ngroups + 1,
    };
    try g.emit(root);
    try g.put(.{ .op = .match });
    const nslots: usize = 3 * @as(usize, p.ngroups) + 1 + g.nmarks;
    var re: Regex = .{
        .prog = g.insts.items,
        .sets = p.sets.items,
        .nslots = nslots,
        .first = undefined,
        .first_one = -1,
        .can_empty = false,
        .anchored = false,
        .required = if (requiredByte(p.nodes.items, root)) |c| c else -1,
        .dotstar = dotstar,
        .arena = arena,
        .w = try arena.alloc(usize, nslots),
    };
    try computeFirst(arena, re.prog, re.sets, &re.first, &re.first_one, &re.can_empty);
    var k: usize = 0;
    while (k < re.prog.len and (re.prog[k].op == .gopen)) k += 1;
    re.anchored = re.prog[k].op == .assert and re.prog[k].a == a_bos;
    return re;
}

// ------------------------------------------------------------------ tests

const testing = std.testing;

fn spanText(line: []const u8, sp: ?Span) []const u8 {
    const s = sp orelse return "<none>";
    return line[s.start..s.end];
}

fn firstMatch(arena: Allocator, pat: []const u8, text: []const u8) ![]const u8 {
    var diag: []const u8 = "";
    var re = try compile(arena, pat, .{}, &diag);
    return spanText(text, try re.find(text, 0));
}

test "leftmost-first, not leftmost-longest" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    try testing.expectEqualStrings("a", try firstMatch(a, "a|ab", "ab"));
    try testing.expectEqualStrings("a", try firstMatch(a, "a?(ab)?", "ab"));
    try testing.expectEqualStrings("ab", try firstMatch(a, "(?:ab|a)", "ab"));
    try testing.expectEqualStrings("<a>", try firstMatch(a, "<.+?>", "<a><b>"));
    try testing.expectEqualStrings("<a><b>", try firstMatch(a, "<.+>", "<a><b>"));
}

test "look-around, \\K and back-references" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    try testing.expectEqualStrings("b", try firstMatch(a, "(?<=a)b", "ab"));
    try testing.expectEqualStrings("<none>", try firstMatch(a, "(?<!a)b", "ab"));
    try testing.expectEqualStrings("bar", try firstMatch(a, "foo\\Kbar", "foobar"));
    try testing.expectEqualStrings("aa", try firstMatch(a, "(a)\\1", "baa"));
    try testing.expectEqualStrings("foo", try firstMatch(a, "foo(?=bar)", "foobar"));
    try testing.expectEqualStrings("<none>", try firstMatch(a, "foo(?!bar)", "foobar"));
    try testing.expectEqualStrings("b", try firstMatch(a, "(?<=a{1,2})b", "aab"));
}

test "what is refused" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var diag: []const u8 = "";
    for ([_][]const u8{ "(?>a)", "a++", "a*+", "(?R)", "\\p{L}", "(?(1)a)", "(?1)", "a{2}{3}", "\\G", "(?x)a", "(*FAIL)" }) |pat| {
        try testing.expectError(error.BadPattern, compile(a, pat, .{}, &diag));
        try testing.expect(mem.startsWith(u8, diag, "-P: not supported: "));
    }
    for ([_][]const u8{ "(a", "a)", "*a", "[a", "a\\", "(?<=a+)b", "\\2(a)\\3", "[z-a]", "a{3,2}" }) |pat| {
        try testing.expectError(error.BadPattern, compile(a, pat, .{}, &diag));
    }
}

test "a pattern that backtracks without end hits the limit" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var diag: []const u8 = "";
    var re = try compile(a, "(a*)*b", .{}, &diag);
    // empty iterations end the loop, so this one is fast
    try testing.expect((try re.find("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac", 0)) == null);
    var re2 = try compile(a, "(a|aa)+$", .{}, &diag);
    try testing.expectError(error.PerlLimit, re2.find("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab", 0));
}
