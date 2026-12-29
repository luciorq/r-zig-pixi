//! POSIX regular expressions (BRE and ERE, POSIX.1-2024 chapter 9) with
//! the GNU extensions that scripts use, for sed, grep, awk and expr.
//!
//! BRE: literals, `.`, `*`, `\(...\)`, `\{m,n\}`, bracket expressions
//! (ranges, negation, `[:class:]`, `[.x.]`, `[=x=]`), `^` and `$` by
//! POSIX's context rules (an anchor at the start of the expression, after
//! `\(` or `\|`; at the end, before `\)` or `\|`; a literal elsewhere), a
//! `*` that starts the expression, follows `\(`, `\|` or an anchor is
//! literal, back-references `\1`..`\9`, and the GNU operators `\+`, `\?`
//! and `\|`. ERE: `|`, `()`, `+`, `?`, `{m,n}` (also `{,n}`), `^` and `$`
//! always anchors, back-references as GNU allows. In both: `\<`, `\>`,
//! `\b`, `\B`, `\w`, `\W`, `\s`, `\S`, `` \` `` and `\'`. Any other
//! `\c` is the character c (so `\n` is the letter n, as in the C
//! library: sed and awk turn their own `\n` and `\t` into bytes before
//! they compile). The syntax rules, the error cases and their messages
//! follow what GNU sed gives, which is what every vector in
//! regex_test.zig was checked against.
//!
//! Bytes in the C locale: a character is a byte, classes are ASCII, and
//! `icase` folds ASCII letters. `.` matches any byte (NUL and, unless
//! `Flags.newline`, newline too).
//!
//! Matching: the leftmost match, and at that start the longest (POSIX).
//! Sub-matches are the ones the first path in priority order (greedy
//! repetition, the left alternative first) gives among the paths that end
//! at the longest end, which is what GNU's regex gives in the common
//! cases (`\(a\|ab\)\(b*\)` on abb is `a` and `bb`). A group inside a
//! repetition keeps the text of its last iteration, and a group that took
//! no part in the match is null. Without back-references the time is
//! O(text * pattern) however the pattern nests (`\(a*\)*b` on 40 a's
//! returns at once); a pattern with a back-reference is matched by
//! backtracking, which can take exponential time.
//!
//! Known differences from GNU in the text of a group (never in the
//! overall match): (1) a group inside a repetition that can match the
//! empty string, with back-references (`\(a*\)*\1` on aaaa: GNU gives
//! `aa`, here `a`); (2) a counted repetition of a group that can match
//! empty, `(a?){2,3}` on "a": GNU keeps the last non-empty iteration
//! (`a`) where the count has one optional copy or no upper bound, and
//! the empty last iteration otherwise; here the empty one is kept
//! (testdata/regex_known.vec has GNU's answers). Neither shows in
//! sed/grep/awk scripts that use `&` or `-o`.
//!
//! Memory: a compiled `Regex` and the scratch space its searches reuse
//! live in the arena given to `compile`, which must outlive the Regex.
//! A Regex is not safe to search from two threads at once.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

pub const Flags = struct {
    /// ERE instead of BRE.
    extended: bool = false,
    /// Fold ASCII letters.
    icase: bool = false,
    /// REG_NEWLINE: `.` and `[^x]` do not match a newline, and `^` and
    /// `$` also match after and before one.
    newline: bool = false,
    /// GNU grep's reading of an expression, which accepts what POSIX
    /// calls an error: in an ERE a `{` that does not start an interval
    /// is an ordinary character, an unmatched `)` too, a `*`, `+`, `?` or
    /// interval with nothing before it (at the start, after `(` or `|`)
    /// repeats the empty string (`Regex.leading` says which, for the
    /// warning grep gives), and `^` and `$` can be repeated; in a BRE
    /// `*`, `\{...\}` may follow a repetition (`a**`) and `\{` with nothing
    /// before it is an ordinary `{`. Everything else is as without it.
    lenient: bool = false,
};

pub const Span = struct { start: usize, end: usize };

pub const Match = struct {
    span: Span,
    /// `groups[0]` is group 1; null for a group that took no part.
    groups: []const ?Span,
};

pub const SearchOpts = struct {
    /// `^` does not match at the start of `text` (REG_NOTBOL).
    not_bol: bool = false,
    /// `$` does not match at the end of `text` (REG_NOTEOL).
    not_eol: bool = false,
};

pub const CompileError = error{
    BadCollate,
    BadClass,
    TrailingBackslash,
    BadBackref,
    UnmatchedBracket,
    UnmatchedParen,
    UnmatchedCloseParen,
    UnmatchedBrace,
    BadBrace,
    BadRange,
    BadRepeat,
    TooBig,
    OutOfMemory,
};

/// The C library's message for a compile error.
pub fn errorText(err: CompileError) []const u8 {
    return switch (err) {
        error.BadCollate => "Invalid collation character",
        error.BadClass => "Invalid character class name",
        error.TrailingBackslash => "Trailing backslash",
        error.BadBackref => "Invalid back reference",
        error.UnmatchedBracket => "Unmatched [, [^, [:, [., or [=",
        error.UnmatchedParen => "Unmatched ( or \\(",
        error.UnmatchedCloseParen => "Unmatched ) or \\)",
        error.UnmatchedBrace => "Unmatched \\{",
        error.BadBrace => "Invalid content of \\{\\}",
        error.BadRange => "Invalid range end",
        error.BadRepeat => "Invalid preceding regular expression",
        error.TooBig => "Regular expression too big",
        error.OutOfMemory => "Memory exhausted",
    };
}

// The largest count in an interval, and the limits that keep a pattern
// from taking all memory or all of the stack.
const dup_max = 32767;
const max_prog = 1 << 18;
const max_nest = 1000;
/// Program length times slots per thread, without back-references: 8M
/// entries of 8 bytes in each of the two thread lists.
const max_thread_slots = 1 << 23;

const none = std.math.maxInt(usize);
const inf = std.math.maxInt(u32);

const Set = [256]bool;

const Assert = enum(u8) { bol, eol, bufstart, bufend, word_boundary, not_word_boundary, word_start, word_end };

const Node = union(enum) {
    empty,
    char: u8,
    any,
    set: u32,
    cat: []const u32,
    alt: []const u32,
    repeat: Repeat,
    group: Group,
    backref: u8,
    assert: Assert,
};
const Repeat = struct { sub: u32, min: u32, max: u32 };
const Group = struct { idx: u32, sub: u32 };

// ---------------------------------------------------------------- parsing

const Tok = union(enum) {
    end,
    alt,
    open,
    close,
    star,
    plus,
    quest,
    brace,
    lit: u8,
    any,
    bracket,
    bol,
    eol,
    backref: u8,
    esc_class: u8,
    assertion: Assert,
};
const Peek = struct { tok: Tok, len: usize };

fn is(t: Tok, comptime k: std.meta.Tag(Tok)) bool {
    return std.meta.activeTag(t) == k;
}

const class_names = [_][]const u8{ "alpha", "digit", "alnum", "upper", "lower", "space", "blank", "punct", "print", "graph", "cntrl", "xdigit" };

fn classHas(k: usize, c: u8) bool {
    return switch (k) {
        0 => std.ascii.isAlphabetic(c),
        1 => std.ascii.isDigit(c),
        2 => std.ascii.isAlphanumeric(c),
        3 => std.ascii.isUpper(c),
        4 => std.ascii.isLower(c),
        5 => c == ' ' or (c >= 9 and c <= 13),
        6 => c == ' ' or c == '\t',
        7 => c > 32 and c < 127 and !std.ascii.isAlphanumeric(c),
        8 => c >= 32 and c < 127,
        9 => c > 32 and c < 127,
        10 => c < 32 or c == 127,
        11 => std.ascii.isHex(c),
        else => false,
    };
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

const Elem = union(enum) { ch: u8, class, equiv };

const Parser = struct {
    arena: Allocator,
    pat: []const u8,
    i: usize = 0,
    ere: bool,
    icase: bool,
    nl: bool,
    nodes: std.ArrayList(Node) = .empty,
    sets: std.ArrayList(Set) = .empty,
    nsub: u32 = 0,
    /// Bit g: group g (1..9) is complete, so `\g` may refer to it.
    completed: u16 = 0,
    nest: u32 = 0,
    parens: u32 = 0,
    has_backref: bool = false,
    lenient: bool = false,
    /// Lenient mode: the repetition operators that had nothing to repeat.
    leading: std.ArrayList(u8) = .empty,

    fn add(p: *Parser, n: Node) CompileError!u32 {
        try p.nodes.append(p.arena, n);
        return @intCast(p.nodes.items.len - 1);
    }

    fn peek(p: *Parser) CompileError!Peek {
        if (p.i >= p.pat.len) return .{ .tok = .end, .len = 0 };
        const c = p.pat[p.i];
        if (c == '\\') {
            if (p.i + 1 >= p.pat.len) return error.TrailingBackslash;
            const d = p.pat[p.i + 1];
            const ere = p.ere;
            const t: Tok = switch (d) {
                '1'...'9' => .{ .backref = d - '0' },
                'w', 'W', 's', 'S' => .{ .esc_class = d },
                'b' => .{ .assertion = .word_boundary },
                'B' => .{ .assertion = .not_word_boundary },
                '<' => .{ .assertion = .word_start },
                '>' => .{ .assertion = .word_end },
                '`' => .{ .assertion = .bufstart },
                '\'' => .{ .assertion = .bufend },
                '(' => if (ere) .{ .lit = d } else .open,
                ')' => if (ere) .{ .lit = d } else .close,
                '|' => if (ere) .{ .lit = d } else .alt,
                '{' => if (ere) .{ .lit = d } else .brace,
                '+' => if (ere) .{ .lit = d } else .plus,
                '?' => if (ere) .{ .lit = d } else .quest,
                else => .{ .lit = d },
            };
            return .{ .tok = t, .len = 2 };
        }
        const ere = p.ere;
        const t: Tok = switch (c) {
            '*' => .star,
            '.' => .any,
            '[' => .bracket,
            '^' => .bol,
            '$' => .eol,
            '|' => if (ere) .alt else .{ .lit = c },
            '(' => if (ere) .open else .{ .lit = c },
            ')' => if (ere) (if (p.lenient and p.parens == 0) .{ .lit = c } else .close) else .{ .lit = c },
            '+' => if (ere) .plus else .{ .lit = c },
            '?' => if (ere) .quest else .{ .lit = c },
            '{' => if (ere) (if (p.lenient and p.intervalRollsBack(p.i + 1)) .{ .lit = c } else .brace) else .{ .lit = c },
            else => .{ .lit = c },
        };
        return .{ .tok = t, .len = 1 };
    }

    fn parseAlt(p: *Parser) CompileError!u32 {
        p.nest += 1;
        defer p.nest -= 1;
        if (p.nest > max_nest) return error.TooBig;
        const initial = p.completed;
        var acc: u16 = 0;
        var branches: std.ArrayList(u32) = .empty;
        while (true) {
            const b = try p.parseBranch();
            acc |= p.completed;
            try branches.append(p.arena, b);
            const t = try p.peek();
            if (is(t.tok, .alt)) {
                p.i += t.len;
                // a back-reference in one alternative cannot name a group of another
                p.completed = initial;
                continue;
            }
            break;
        }
        p.completed = initial | acc;
        if (branches.items.len == 1) return branches.items[0];
        return p.add(.{ .alt = branches.items });
    }

    fn parseBranch(p: *Parser) CompileError!u32 {
        var items: std.ArrayList(u32) = .empty;
        var first = true;
        // GNU: still at the start of the expression after anchors, which is
        // where a repetition operator warns
        var at_start = true;
        while (true) {
            const t = try p.peek();
            var atom: u32 = undefined;
            var repeatable = true;
            var lead = false;
            var anchorlike = false;
            switch (t.tok) {
                .end, .alt => break,
                .close => {
                    if (p.parens == 0) return error.UnmatchedCloseParen;
                    break;
                },
                .star, .plus, .quest, .brace => {
                    // nothing before it to repeat
                    if (p.lenient and p.ere) {
                        // the operators repeat the empty string (parseRepeats takes them)
                        atom = try p.add(.empty);
                        lead = true;
                    } else if (p.lenient and is(t.tok, .brace)) {
                        p.i += t.len;
                        atom = try p.add(.{ .char = '{' });
                    } else if (p.ere or is(t.tok, .brace)) {
                        return error.BadRepeat;
                    } else {
                        p.i += t.len;
                        atom = try p.add(.{ .char = switch (t.tok) {
                            .star => '*',
                            .plus => '+',
                            else => '?',
                        } });
                    }
                },
                .lit => |c| {
                    p.i += t.len;
                    atom = try p.add(.{ .char = c });
                },
                .any => {
                    p.i += t.len;
                    atom = try p.add(.any);
                },
                .bracket => atom = try p.parseBracket(),
                .esc_class => |k| {
                    p.i += t.len;
                    atom = try p.escClass(k);
                },
                .backref => |n| {
                    p.i += t.len;
                    if (p.completed & (@as(u16, 1) << @intCast(n)) == 0) return error.BadBackref;
                    p.has_backref = true;
                    atom = try p.add(.{ .backref = n });
                },
                .open => {
                    p.i += t.len;
                    p.nsub += 1;
                    const idx = p.nsub;
                    p.parens += 1;
                    const sub = try p.parseAlt();
                    const close = try p.peek();
                    if (!is(close.tok, .close)) return error.UnmatchedParen;
                    p.i += close.len;
                    p.parens -= 1;
                    if (idx <= 9) p.completed |= @as(u16, 1) << @intCast(idx);
                    atom = try p.add(.{ .group = .{ .idx = idx, .sub = sub } });
                },
                .bol => {
                    p.i += t.len;
                    if (p.ere or first) {
                        atom = try p.add(.{ .assert = .bol });
                        repeatable = p.lenient and p.ere;
                        anchorlike = true;
                    } else atom = try p.add(.{ .char = '^' });
                },
                .eol => {
                    p.i += t.len;
                    var anchor = p.ere;
                    if (!anchor) {
                        // BRE: an anchor only before the end, `\)` or `\|`
                        const nx = try p.peek();
                        anchor = is(nx.tok, .end) or is(nx.tok, .alt) or is(nx.tok, .close);
                    }
                    if (anchor) {
                        atom = try p.add(.{ .assert = .eol });
                        repeatable = p.lenient and p.ere;
                        anchorlike = true;
                    } else atom = try p.add(.{ .char = '$' });
                },
                .assertion => |a| {
                    p.i += t.len;
                    atom = try p.add(.{ .assert = a });
                    repeatable = p.lenient and (p.ere or !at_start);
                    anchorlike = true;
                },
            }
            first = false;
            const rec = p.ere and (lead or (at_start and anchorlike));
            const ps = p.i;
            if (repeatable) atom = try p.parseRepeats(atom, rec);
            if (p.ere and p.i > ps and (lead or anchorlike)) {
                // glibc drops an operator that follows an anchor, and then reads
                // a `)` as an ordinary character: `(*)`, `(a|+)` and `(a$+)`
                // are errors, `a|*` is not
                const nx = try p.peek();
                if (is(nx.tok, .close) and p.parens > 0) return error.UnmatchedParen;
            }
            if (!anchorlike and !lead) at_start = false;
            try items.append(p.arena, atom);
        }
        if (items.items.len == 0) return p.add(.empty);
        if (items.items.len == 1) return items.items[0];
        return p.add(.{ .cat = items.items });
    }

    /// Whether the interval a `{` at `from - 1` starts is one glibc gives up
    /// on (no closing brace, or something that is no number): lenient
    /// mode then reads the `{` as an ordinary character.
    fn intervalRollsBack(p: *Parser, from: usize) bool {
        const save = p.i;
        defer p.i = save;
        p.i = from;
        var s = p.fetchNumber();
        if (s.stop == .end or s.n == -2) return true;
        if (s.n == -1) {
            if (s.stop != .comma) return false;
            s.n = 0;
        }
        if (s.stop == .comma) {
            const e = p.fetchNumber();
            if (e.stop == .end or e.n == -2) return true;
        }
        return false;
    }

    fn parseRepeats(p: *Parser, atom0: u32, lead: bool) CompileError!u32 {
        var atom = atom0;
        var count: u32 = 0;
        while (true) {
            const t = try p.peek();
            var min: u32 = undefined;
            var max: u32 = undefined;
            switch (t.tok) {
                .star => {
                    // BRE: no `*` or interval straight after a repetition
                    if (!p.ere and count > 0 and !p.lenient) return error.BadRepeat;
                    min = 0;
                    max = inf;
                    p.i += t.len;
                    if (lead) try p.leading.append(p.arena, '*');
                },
                .plus => {
                    min = 1;
                    max = inf;
                    p.i += t.len;
                    if (lead) try p.leading.append(p.arena, '+');
                },
                .quest => {
                    min = 0;
                    max = 1;
                    p.i += t.len;
                    if (lead) try p.leading.append(p.arena, '?');
                },
                .brace => {
                    if (!p.ere and count > 0 and !p.lenient) return error.BadRepeat;
                    p.i += t.len;
                    if (lead) try p.leading.append(p.arena, '{');
                    const iv = try p.parseInterval();
                    min = iv[0];
                    max = iv[1];
                },
                else => return atom,
            }
            count += 1;
            if (count > max_nest) return error.TooBig;
            atom = try p.add(.{ .repeat = .{ .sub = atom, .min = min, .max = max } });
        }
    }

    const Fetched = struct { n: i64, stop: enum { close, comma, end } };

    /// A number inside an interval, up to `,` or the closing brace:
    /// -1 when there are no digits, -2 when there is something else.
    fn fetchNumber(p: *Parser) Fetched {
        var num: i64 = -1;
        while (true) {
            if (p.i >= p.pat.len) return .{ .n = -2, .stop = .end };
            const c = p.pat[p.i];
            if (p.ere and c == '}') {
                p.i += 1;
                return .{ .n = num, .stop = .close };
            }
            if (!p.ere and c == '\\' and p.i + 1 < p.pat.len and p.pat[p.i + 1] == '}') {
                p.i += 2;
                return .{ .n = num, .stop = .close };
            }
            if (c == ',') {
                p.i += 1;
                return .{ .n = num, .stop = .comma };
            }
            if (c == '\\') {
                p.i += if (p.i + 1 < p.pat.len) 2 else 1;
                num = -2;
                continue;
            }
            p.i += 1;
            if (c < '0' or c > '9' or num == -2) {
                num = -2;
            } else if (num == -1) {
                num = c - '0';
            } else {
                num = @min(dup_max + 1, num * 10 + (c - '0'));
            }
        }
    }

    fn parseInterval(p: *Parser) CompileError![2]u32 {
        var s = p.fetchNumber();
        if (s.stop == .end) return error.UnmatchedBrace;
        if (s.n == -1) {
            if (s.stop != .comma) return error.BadBrace;
            s.n = 0;
        }
        var end: i64 = s.n;
        var last = s.stop;
        if (s.n != -2 and s.stop == .comma) {
            const e = p.fetchNumber();
            if (e.stop == .end) return error.UnmatchedBrace;
            end = e.n;
            last = e.stop;
        }
        if (s.n == -2 or end == -2 or last != .close) return error.BadBrace;
        if (end != -1 and s.n > end) return error.BadBrace;
        if ((if (end == -1) s.n else end) > dup_max) return error.TooBig;
        return .{ @intCast(s.n), if (end == -1) inf else @intCast(end) };
    }

    fn newSet(p: *Parser, set: Set) CompileError!u32 {
        try p.sets.append(p.arena, set);
        return @intCast(p.sets.items.len - 1);
    }

    fn escClass(p: *Parser, k: u8) CompileError!u32 {
        var set: Set = @splat(false);
        for (0..256) |c| {
            const b: u8 = @intCast(c);
            const in = if (k == 'w' or k == 'W') isWord(b) else classHas(5, b);
            set[c] = if (k == 'W' or k == 'S') !in else in;
        }
        return p.add(.{ .set = try p.newSet(set) });
    }

    /// `[:name:]`, `[.x.]` or `[=x=]` at `[`: the text between the
    /// delimiters, p.i after them.
    fn bracketName(p: *Parser, delim: u8) CompileError![]const u8 {
        const from = p.i + 2;
        var j = from;
        while (j + 1 < p.pat.len) : (j += 1) {
            if (p.pat[j] == delim and p.pat[j + 1] == ']') {
                p.i = j + 2;
                return p.pat[from..j];
            }
        }
        return error.UnmatchedBracket;
    }

    fn bracketElem(p: *Parser, set: *Set) CompileError!Elem {
        const c = p.pat[p.i];
        if (c == '[' and p.i + 1 < p.pat.len) {
            switch (p.pat[p.i + 1]) {
                ':' => {
                    const name = try p.bracketName(':');
                    for (class_names, 0..) |cn, k| {
                        if (mem.eql(u8, cn, name)) {
                            for (0..256) |b| {
                                if (classHas(k, @intCast(b))) set[b] = true;
                            }
                            return .class;
                        }
                    }
                    return error.BadClass;
                },
                '.', '=' => |d| {
                    const name = try p.bracketName(d);
                    if (name.len != 1) return error.BadCollate;
                    if (d == '=') {
                        set[name[0]] = true;
                        return .equiv;
                    }
                    return .{ .ch = name[0] };
                },
                else => {},
            }
        }
        p.i += 1;
        return .{ .ch = c };
    }

    fn parseBracket(p: *Parser) CompileError!u32 {
        p.i += 1;
        var set: Set = @splat(false);
        var neg = false;
        if (p.i < p.pat.len and p.pat[p.i] == '^') {
            neg = true;
            p.i += 1;
        }
        var first = true;
        while (true) {
            if (p.i >= p.pat.len) return error.UnmatchedBracket;
            const c = p.pat[p.i];
            if (c == ']' and !first) {
                p.i += 1;
                break;
            }
            // a `-` that is neither first, last nor a range's end has no meaning
            if (c == '-' and !first and p.i + 1 < p.pat.len and p.pat[p.i + 1] != ']') return error.BadRange;
            first = false;
            const e = try p.bracketElem(&set);
            const dash = p.i + 1 < p.pat.len and p.pat[p.i] == '-' and p.pat[p.i + 1] != ']';
            switch (e) {
                .ch => |lo| {
                    if (!dash) {
                        set[lo] = true;
                        continue;
                    }
                    p.i += 1;
                    if (p.i >= p.pat.len) return error.UnmatchedBracket;
                    const he = try p.bracketElem(&set);
                    const hi = switch (he) {
                        .ch => |h| h,
                        else => return error.BadRange,
                    };
                    if (hi < lo) return error.BadRange;
                    for (@as(usize, lo)..@as(usize, hi) + 1) |b| set[b] = true;
                },
                .class, .equiv => if (dash) return error.BadRange,
            }
        }
        if (p.icase) {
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
            if (p.nl) set['\n'] = false;
        }
        return p.add(.{ .set = try p.newSet(set) });
    }
};

// ------------------------------------------------------------- the program

const Op = enum(u8) { char, char2, any, set, split, jmp, save, assert, backref, enter, mark, loop, match };

const Inst = struct { op: Op, a: u32 = 0, b: u32 = 0, c: u32 = 0 };

/// A cell of the search space for the thread lists and the backtracker:
/// nothing about the Regex changes except this.
const Frame = struct { restore: bool, a: usize, b: usize };

const Scratch = struct {
    ready: bool = false,
    gen: usize = 0,
    mark: []usize = &.{},
    pcs: [2][]u32 = .{ &.{}, &.{} },
    caps: [2][]usize = .{ &.{}, &.{} },
    n: [2]usize = .{ 0, 0 },
    work: []usize = &.{},
    best: []usize = &.{},
    stack: std.ArrayList(Frame) = .empty,
};

pub const Regex = struct {
    /// The number of groups.
    nsub: usize,
    /// Flags.lenient: the repetition operators (`*`, `+`, `?`, `{`) that
    /// had nothing to repeat and were taken as repeating the empty string.
    leading: []const u8,
    flags: Flags,
    prog: []const Inst,
    sets: []const Set,
    /// Slots per thread: the start, two per group, one per guarded loop.
    nslots: usize,
    has_backref: bool,
    /// Bytes a non-empty match can start with, and whether the empty
    /// string (or a back-reference, which may be empty) can match.
    first: Set,
    first_one: i16,
    can_empty: bool,
    arena: Allocator,
    scratch: *Scratch,

    fn nextFirst(re: *const Regex, text: []const u8, i: usize) ?usize {
        if (re.first_one >= 0) return mem.indexOfScalarPos(u8, text, i, @intCast(re.first_one));
        var k = i;
        while (k < text.len) : (k += 1) {
            if (re.first[text[k]]) return k;
        }
        return null;
    }
};

fn isNullable(nodes: []const Node, n: u32) bool {
    return switch (nodes[n]) {
        .empty, .backref, .assert => true,
        .char, .any, .set => false,
        .cat => |items| for (items) |x| {
            if (!isNullable(nodes, x)) break false;
        } else true,
        .alt => |items| for (items) |x| {
            if (isNullable(nodes, x)) break true;
        } else false,
        .repeat => |r| r.min == 0 or isNullable(nodes, r.sub),
        .group => |g| isNullable(nodes, g.sub),
    };
}

const Gen = struct {
    arena: Allocator,
    nodes: []const Node,
    insts: std.ArrayList(Inst) = .empty,
    icase: bool,
    nl: bool,
    guards: bool,
    nsub: u32,
    nloops: u32 = 0,
    any_set: u32,
    rec: u32 = 0,

    fn pc(g: *const Gen) u32 {
        return @intCast(g.insts.items.len);
    }

    fn put(g: *Gen, in: Inst) CompileError!void {
        if (g.insts.items.len >= max_prog) return error.TooBig;
        try g.insts.append(g.arena, in);
    }

    fn emit(g: *Gen, n: u32) CompileError!void {
        g.rec += 1;
        defer g.rec -= 1;
        if (g.rec > 4 * max_nest) return error.TooBig;
        switch (g.nodes[n]) {
            .empty => {},
            .char => |c| {
                if (g.icase and std.ascii.isAlphabetic(c)) {
                    try g.put(.{ .op = .char2, .a = std.ascii.toLower(c), .b = std.ascii.toUpper(c) });
                } else try g.put(.{ .op = .char, .a = c });
            },
            .any => if (g.nl) try g.put(.{ .op = .set, .a = g.any_set }) else try g.put(.{ .op = .any }),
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
                try g.put(.{ .op = .save, .a = 2 * gr.idx - 1 });
                try g.emit(gr.sub);
                try g.put(.{ .op = .save, .a = 2 * gr.idx });
            },
            .backref => |k| try g.put(.{ .op = .backref, .a = k }),
            .assert => |a| try g.put(.{ .op = .assert, .a = @backingInt(a) }),
            .repeat => |r| try g.emitRepeat(r),
        }
    }

    /// The two slots of a guarded loop.
    fn loopSlot(g: *Gen) u32 {
        const slot: u32 = @intCast(1 + 2 * g.nsub + g.nloops);
        g.nloops += 2;
        return slot;
    }

    /// `x+`'s body and back edge: to the top, or past the loop. Where `x`
    /// can match the empty string and back-references force
    /// backtracking, the loop is guarded: slot holds where the iteration
    /// began and slot + 1 whether it is the first. An iteration that
    /// consumed nothing may end the loop only when it is the first (the
    /// thread lists get the same behaviour from their rule that a thread
    /// coming back to a state it has been in at this position is dropped).
    fn emitLoop(g: *Gen, sub: u32, slot: ?u32) CompileError!void {
        const top = g.pc();
        if (slot) |s| try g.put(.{ .op = .mark, .a = s });
        try g.emit(sub);
        if (slot) |s| {
            try g.put(.{ .op = .loop, .a = top, .b = g.pc() + 1, .c = s });
        } else try g.put(.{ .op = .split, .a = top, .b = g.pc() + 1 });
    }

    fn emitRepeat(g: *Gen, r: Repeat) CompileError!void {
        if (r.max == 0) return;
        const slot: ?u32 = if (g.guards and isNullable(g.nodes, r.sub)) g.loopSlot() else null;
        if (r.max == inf) {
            if (r.min == 0) {
                if (slot) |s| try g.put(.{ .op = .enter, .a = s });
                const sp = g.pc();
                try g.put(.{ .op = .split, .a = sp + 1 });
                try g.emitLoop(r.sub, slot);
                g.insts.items[sp].b = g.pc();
            } else {
                var k: u32 = 1;
                while (k < r.min) : (k += 1) try g.emit(r.sub);
                if (slot) |s| try g.put(.{ .op = .enter, .a = s });
                try g.emitLoop(r.sub, slot);
            }
            return;
        }
        var k: u32 = 0;
        while (k < r.min) : (k += 1) try g.emit(r.sub);
        var splits: std.ArrayList(u32) = .empty;
        k = 0;
        while (k < r.max - r.min) : (k += 1) {
            const sp = g.pc();
            try g.put(.{ .op = .split, .a = sp + 1 });
            try splits.append(g.arena, sp);
            try g.emit(r.sub);
        }
        for (splits.items) |sp| g.insts.items[sp].b = g.pc();
    }
};

fn computeFirst(re: *Regex, arena: Allocator) CompileError!void {
    re.first = @splat(false);
    re.can_empty = false;
    const visited = try arena.alloc(bool, re.prog.len);
    @memset(visited, false);
    var stack: std.ArrayList(u32) = .empty;
    try stack.append(arena, 0);
    while (stack.pop()) |pc| {
        if (visited[pc]) continue;
        visited[pc] = true;
        const in = re.prog[pc];
        switch (in.op) {
            .jmp => try stack.append(arena, in.a),
            .split => {
                try stack.append(arena, in.a);
                try stack.append(arena, in.b);
            },
            .loop => {
                try stack.append(arena, in.a);
                try stack.append(arena, in.b);
            },
            .save, .assert, .enter, .mark => try stack.append(arena, pc + 1),
            .char => re.first[in.a] = true,
            .char2 => {
                re.first[in.a] = true;
                re.first[in.b] = true;
            },
            .any => re.first = @splat(true),
            .set => for (0..256) |c| {
                if (re.sets[in.a][c]) re.first[c] = true;
            },
            .backref => {
                re.first = @splat(true);
                re.can_empty = true;
            },
            .match => re.can_empty = true,
        }
    }
    var count: usize = 0;
    var which: i16 = -1;
    for (re.first, 0..) |b, c| {
        if (b) {
            count += 1;
            which = @intCast(c);
        }
    }
    re.first_one = if (count == 1) which else -1;
}

/// Compile `pattern`. The result and its scratch space live in `arena`.
pub fn compile(arena: Allocator, pattern: []const u8, flags: Flags) CompileError!Regex {
    var p: Parser = .{ .arena = arena, .pat = pattern, .ere = flags.extended, .icase = flags.icase, .nl = flags.newline, .lenient = flags.lenient };
    const root = try p.parseAlt();
    // parseAlt stops at a `)` only when it has no `(` to close
    const t = try p.peek();
    if (is(t.tok, .close)) return error.UnmatchedCloseParen;
    var any_set: Set = @splat(true);
    any_set['\n'] = false;
    const any_idx = try p.newSet(any_set);
    var g: Gen = .{
        .arena = arena,
        .nodes = p.nodes.items,
        .icase = flags.icase,
        .nl = flags.newline,
        .guards = p.has_backref,
        .nsub = p.nsub,
        .any_set = any_idx,
    };
    try g.emit(root);
    try g.put(.{ .op = .match });
    const scratch = try arena.create(Scratch);
    scratch.* = .{};
    var re: Regex = .{
        .nsub = p.nsub,
        .leading = p.leading.items,
        .flags = flags,
        .prog = g.insts.items,
        .sets = p.sets.items,
        .nslots = 1 + 2 * @as(usize, p.nsub) + g.nloops,
        .has_backref = p.has_backref,
        .first = undefined,
        .first_one = -1,
        .can_empty = false,
        .arena = arena,
        .scratch = scratch,
    };
    // The thread lists hold the group slots of every instruction twice;
    // a pattern with thousands of groups and a long program would take
    // gigabytes for them, so it is refused here, not at the first search.
    if (!re.has_backref and re.prog.len * re.nslots > max_thread_slots) return error.TooBig;
    try computeFirst(&re, arena);
    return re;
}

// -------------------------------------------------------------- searching

fn assertOk(kind: Assert, text: []const u8, pos: usize, nl: bool, opts: SearchOpts) bool {
    const wp = pos > 0 and isWord(text[pos - 1]);
    const wn = pos < text.len and isWord(text[pos]);
    return switch (kind) {
        .bol => (pos == 0 and !opts.not_bol) or (nl and pos > 0 and text[pos - 1] == '\n'),
        .eol => (pos == text.len and !opts.not_eol) or (nl and pos < text.len and text[pos] == '\n'),
        .bufstart => pos == 0,
        .bufend => pos == text.len,
        .word_boundary => wp != wn,
        .not_word_boundary => wp == wn,
        .word_start => !wp and wn,
        .word_end => wp and !wn,
    };
}

fn consumes(re: *const Regex, in: Inst, c: u8) bool {
    return switch (in.op) {
        .char => c == in.a,
        .char2 => c == in.a or c == in.b,
        .any => true,
        .set => re.sets[in.a][c],
        else => false,
    };
}

fn prepare(re: *const Regex) Allocator.Error!void {
    const sc = re.scratch;
    if (sc.ready) return;
    const a = re.arena;
    const ns = re.nslots;
    sc.work = try a.alloc(usize, ns);
    sc.best = try a.alloc(usize, ns);
    if (!re.has_backref) {
        const np = re.prog.len;
        sc.mark = try a.alloc(usize, np);
        @memset(sc.mark, 0);
        for (0..2) |k| {
            sc.pcs[k] = try a.alloc(u32, np);
            sc.caps[k] = try a.alloc(usize, np * ns);
        }
    }
    sc.ready = true;
}

fn buildMatch(re: *const Regex, arena: Allocator, caps: []const usize, end: usize) Allocator.Error!Match {
    const groups = try arena.alloc(?Span, re.nsub);
    for (groups, 0..) |*g, k| {
        const s = caps[2 * k + 1];
        const e = caps[2 * k + 2];
        g.* = if (s != none and e != none and s <= e) .{ .start = s, .end = e } else null;
    }
    return .{ .span = .{ .start = caps[0], .end = end }, .groups = groups };
}

/// The closure of `pc0` at `pos` into list `list`: every consuming
/// instruction or match reachable without consuming, in priority order,
/// each with the group slots its path set.
fn addThread(re: *const Regex, list: usize, pc0: u32, pos: usize, text: []const u8, opts: SearchOpts, gen: usize) Allocator.Error!void {
    const sc = re.scratch;
    const w = sc.work;
    const ns = re.nslots;
    const nl = re.flags.newline;
    sc.stack.clearRetainingCapacity();
    try sc.stack.append(re.arena, .{ .restore = false, .a = pc0, .b = 0 });
    while (sc.stack.pop()) |f| {
        if (f.restore) {
            w[f.a] = f.b;
            continue;
        }
        var pc: u32 = @intCast(f.a);
        while (true) {
            if (sc.mark[pc] == gen) break;
            sc.mark[pc] = gen;
            const in = re.prog[pc];
            switch (in.op) {
                .jmp => pc = in.a,
                .split => {
                    try sc.stack.append(re.arena, .{ .restore = false, .a = in.b, .b = 0 });
                    pc = in.a;
                },
                .save => {
                    try sc.stack.append(re.arena, .{ .restore = true, .a = in.a, .b = w[in.a] });
                    w[in.a] = pos;
                    pc += 1;
                },
                .assert => {
                    if (!assertOk(@fromBackingInt(@intCast(in.a)), text, pos, nl, opts)) break;
                    pc += 1;
                },
                .char, .char2, .any, .set, .match => {
                    const n = sc.n[list];
                    sc.pcs[list][n] = pc;
                    @memcpy(sc.caps[list][n * ns ..][0..ns], w);
                    sc.n[list] = n + 1;
                    break;
                },
                .backref, .enter, .mark, .loop => unreachable,
            }
        }
    }
}

/// Thread-list search: the leftmost-longest match with the sub-matches
/// of the first path (in priority order) that ends at the longest end.
fn pike(re: *const Regex, arena: Allocator, text: []const u8, from: usize, opts: SearchOpts, anchored: bool) Allocator.Error!?Match {
    try prepare(re);
    const sc = re.scratch;
    const ns = re.nslots;
    const base = sc.gen;
    sc.gen += text.len + 2;
    sc.n = .{ 0, 0 };
    var cur: usize = 0;
    var have = false;
    var best_start: usize = 0;
    var best_end: usize = 0;
    var i = from;
    while (true) {
        if (!have and (!anchored or i == from)) {
            if (sc.n[cur] == 0 and !anchored and !re.can_empty) {
                i = re.nextFirst(text, i) orelse break;
            }
            @memset(sc.work, none);
            sc.work[0] = i;
            try addThread(re, cur, 0, i, text, opts, base + i + 1);
        }
        const n = sc.n[cur];
        if (n == 0) {
            if (have or anchored or i >= text.len) break;
            i += 1;
            continue;
        }
        const nx = 1 - cur;
        sc.n[nx] = 0;
        var t: usize = 0;
        while (t < n) : (t += 1) {
            const tc = sc.caps[cur][t * ns ..][0..ns];
            if (have and tc[0] > best_start) break;
            const pc = sc.pcs[cur][t];
            const in = re.prog[pc];
            if (in.op == .match) {
                if (!have or tc[0] < best_start or (tc[0] == best_start and i > best_end)) {
                    have = true;
                    best_start = tc[0];
                    best_end = i;
                    @memcpy(sc.best, tc);
                }
            } else if (i < text.len and consumes(re, in, text[i])) {
                @memcpy(sc.work, tc);
                try addThread(re, nx, pc + 1, i + 1, text, opts, base + i + 2);
            }
        }
        cur = nx;
        if (i >= text.len) break;
        i += 1;
    }
    if (!have) return null;
    return try buildMatch(re, arena, sc.best, best_end);
}

/// Backtracking search, for patterns with back-references: at each start
/// every path is tried, the longest end wins and, among equals, the
/// first path in priority order.
fn btAt(re: *const Regex, text: []const u8, start: usize, opts: SearchOpts) Allocator.Error!?usize {
    const sc = re.scratch;
    const w = sc.work;
    const nl = re.flags.newline;
    @memset(w, none);
    w[0] = start;
    sc.stack.clearRetainingCapacity();
    try sc.stack.append(re.arena, .{ .restore = false, .a = 0, .b = start });
    var best: ?usize = null;
    while (sc.stack.pop()) |f| {
        if (f.restore) {
            w[f.a] = f.b;
            continue;
        }
        var pc: u32 = @intCast(f.a);
        var pos = f.b;
        run: while (true) {
            const in = re.prog[pc];
            switch (in.op) {
                .char, .char2, .any, .set => {
                    if (pos < text.len and consumes(re, in, text[pos])) {
                        pos += 1;
                        pc += 1;
                    } else break :run;
                },
                .jmp => pc = in.a,
                .split => {
                    try sc.stack.append(re.arena, .{ .restore = false, .a = in.b, .b = pos });
                    pc = in.a;
                },
                .save, .mark => {
                    try sc.stack.append(re.arena, .{ .restore = true, .a = in.a, .b = w[in.a] });
                    w[in.a] = pos;
                    pc += 1;
                },
                .enter => {
                    try sc.stack.append(re.arena, .{ .restore = true, .a = in.a + 1, .b = w[in.a + 1] });
                    w[in.a + 1] = 0;
                    pc += 1;
                },
                .loop => {
                    if (pos == w[in.c]) {
                        // an empty iteration ends the loop only as its first
                        if (w[in.c + 1] != 0) break :run;
                        pc = in.b;
                    } else {
                        try sc.stack.append(re.arena, .{ .restore = true, .a = in.c + 1, .b = w[in.c + 1] });
                        w[in.c + 1] = 1;
                        try sc.stack.append(re.arena, .{ .restore = false, .a = in.b, .b = pos });
                        pc = in.a;
                    }
                },
                .assert => {
                    if (!assertOk(@fromBackingInt(@intCast(in.a)), text, pos, nl, opts)) break :run;
                    pc += 1;
                },
                .backref => {
                    const s = w[2 * in.a - 1];
                    const e = w[2 * in.a];
                    if (s == none or e == none) break :run;
                    const len = e - s;
                    if (text.len - pos < len) break :run;
                    const same = if (re.flags.icase)
                        std.ascii.eqlIgnoreCase(text[s..e], text[pos..][0..len])
                    else
                        mem.eql(u8, text[s..e], text[pos..][0..len]);
                    if (!same) break :run;
                    pos += len;
                    pc += 1;
                },
                .match => {
                    if (best == null or pos > best.?) {
                        best = pos;
                        @memcpy(sc.best, w);
                    }
                    // nothing is longer than the rest of the text
                    if (pos == text.len) return best;
                    break :run;
                },
            }
        }
    }
    return best;
}

fn backtrack(re: *const Regex, arena: Allocator, text: []const u8, from: usize, opts: SearchOpts, anchored: bool) Allocator.Error!?Match {
    try prepare(re);
    var start = from;
    while (start <= text.len) : (start += 1) {
        if (!anchored and !re.can_empty) start = re.nextFirst(text, start) orelse return null;
        if (try btAt(re, text, start, opts)) |end| return try buildMatch(re, arena, re.scratch.best, end);
        if (anchored) return null;
    }
    return null;
}

/// The leftmost match that starts at or after `from`, the longest at
/// that start. `^`, `\<` and the like see `text` as a whole: a match
/// that starts at `from > 0` is not at the beginning of the text. The
/// groups of the result are allocated in `arena`.
pub fn search(re: *const Regex, arena: Allocator, text: []const u8, from: usize, opts: SearchOpts) Allocator.Error!?Match {
    if (from > text.len) return null;
    if (re.has_backref) return backtrack(re, arena, text, from, opts, false);
    return pike(re, arena, text, from, opts, false);
}

/// The longest match that starts exactly at `pos`, if there is one.
pub fn matchAt(re: *const Regex, arena: Allocator, text: []const u8, pos: usize, opts: SearchOpts) Allocator.Error!?Match {
    if (pos > text.len) return null;
    if (re.has_backref) return backtrack(re, arena, text, pos, opts, true);
    return pike(re, arena, text, pos, opts, true);
}

test {
    _ = @import("regex_test.zig");
}
