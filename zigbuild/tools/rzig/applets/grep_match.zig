//! grep's pattern side: a list of patterns (BRE, ERE or fixed strings,
//! with -i, -w, -x) and the question "where is the next match in this
//! line".
//!
//! Strings. A fixed-string pattern, and a BRE or ERE with no special
//! character in it, is a literal and never reaches the regex engine: the
//! literals are searched together by their first byte (one `memmem` when
//! there is a single case-sensitive one), the regular expressions each by
//! regex.zig compiled with `Flags.lenient`, which is GNU grep's more
//! forgiving reading of an ERE or BRE. The match of the whole list is the
//! leftmost one, and of those starting there the longest.
//!
//! -x: a match must be the whole line. -w: a match must have no word
//! character (letter, digit, `_`) before it and none after it; when the
//! longest match at a place fails that, shorter matches at the same place
//! are tried (for a regular expression), then the places after it, which
//! is what GNU's grep does (`grep -w 'foo.*'` on `foobar` matches, `-w ''`
//! matches a line that has a place between two non-word characters).
//! Bytes in the C locale: a character is a byte, -i folds ASCII.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const regex = @import("regex.zig");
const gp = @import("grep_perl.zig");

pub const Span = regex.Span;

pub const Syntax = enum { basic, extended, fixed, perl };

pub const Config = struct {
    syntax: Syntax = .basic,
    icase: bool = false,
    word: bool = false,
    line: bool = false,
};

pub const CompileError = error{ BadPattern, OutOfMemory };
/// What a search can fail with: memory, and for -P the limit on its work.
pub const MatchError = Allocator.Error || error{PerlLimit};

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn wordOk(line: []const u8, s: usize, e: usize) bool {
    return (s == 0 or !isWord(line[s - 1])) and (e >= line.len or !isWord(line[e]));
}

/// Whether the pattern is only ordinary characters in `syntax`.
fn isPlain(pat: []const u8, syntax: Syntax) bool {
    const special: []const u8 = if (syntax == .extended) "\\[.*^$+?{|()" else "\\[.*^$";
    return mem.indexOfAny(u8, pat, special) == null;
}

/// GNU grep refuses `[:alpha:]` (a bracket expression that begins and ends
/// with a colon): the class needs its own brackets.
pub fn classSyntaxError(p: []const u8) bool {
    var i: usize = 0;
    while (i < p.len) : (i += 1) {
        switch (p[i]) {
            '\\' => i += 1,
            '[' => {
                var j = i + 1;
                if (j < p.len and p[j] == '^') j += 1;
                const body = j;
                if (j < p.len and p[j] == ']') j += 1;
                while (j < p.len and p[j] != ']') {
                    if (p[j] == '[' and j + 1 < p.len and (p[j + 1] == ':' or p[j + 1] == '.' or p[j + 1] == '=')) {
                        const d = p[j + 1];
                        var k = j + 2;
                        while (k + 1 < p.len and !(p[k] == d and p[k + 1] == ']')) k += 1;
                        if (k + 1 >= p.len) return false;
                        j = k + 2;
                        continue;
                    }
                    j += 1;
                }
                if (j >= p.len) return false;
                if (j - 1 > body and p[body] == ':' and p[j - 1] == ':') return true;
                i = j;
            },
            else => {},
        }
    }
    return false;
}

pub const Matcher = struct {
    cfg: Config,
    /// The literals, lower case when `icase`.
    lits: []const []const u8,
    has_empty: bool,
    /// The one literal when it is the only pattern and a plain search finds it.
    simple: ?[]const u8,
    min_len: usize,
    first_set: [256]bool,
    buckets: [256][]const []const u8,
    res: []regex.Regex,
    /// Messages for patterns GNU warns about (`* at start of expression`).
    warnings: []const []const u8,
    scratch: std.heap.ArenaAllocator,
    /// -P: the one Perl expression (grep_perl.zig); when set it does all the matching.
    perl: ?gp.Regex = null,

    /// Compile the patterns (already split at newlines). On `error.BadPattern`
    /// `diag` says why.
    pub fn compile(arena: Allocator, patterns: []const []const u8, cfg: Config, diag: *[]const u8) CompileError!Matcher {
        if (cfg.syntax == .perl) return compilePerl(arena, patterns, cfg, diag);
        var lits: std.ArrayList([]const u8) = .empty;
        var res: std.ArrayList(regex.Regex) = .empty;
        var warns: std.ArrayList([]const u8) = .empty;
        for (patterns) |pat| {
            if (cfg.syntax == .fixed or isPlain(pat, cfg.syntax)) {
                var t = pat;
                if (cfg.icase) {
                    const buf = try arena.dupe(u8, pat);
                    for (buf) |*c| c.* = std.ascii.toLower(c.*);
                    t = buf;
                }
                try lits.append(arena, t);
                continue;
            }
            if (classSyntaxError(pat)) {
                diag.* = "character class syntax is [[:space:]], not [:space:]";
                return error.BadPattern;
            }
            const re = regex.compile(arena, pat, .{
                .extended = cfg.syntax == .extended,
                .icase = cfg.icase,
                .lenient = true,
            }) catch |e| {
                diag.* = regex.errorText(e);
                return error.BadPattern;
            };
            for (re.leading) |c| {
                const w = if (c == '{') try arena.dupe(u8, "{...} at start of expression") else try std.fmt.allocPrint(arena, "{c} at start of expression", .{c});
                try warns.append(arena, w);
            }
            try res.append(arena, re);
        }
        var m: Matcher = .{
            .cfg = cfg,
            .lits = lits.items,
            .has_empty = false,
            .simple = null,
            .min_len = std.math.maxInt(usize),
            .first_set = @splat(false),
            .buckets = @splat(&.{}),
            .res = res.items,
            .warnings = warns.items,
            .scratch = .init(arena),
        };
        var counts: [256]usize = @splat(0);
        for (m.lits) |l| {
            if (l.len == 0) {
                m.has_empty = true;
                m.min_len = 0;
                continue;
            }
            m.min_len = @min(m.min_len, l.len);
            counts[l[0]] += 1;
        }
        var fill: [256]usize = @splat(0);
        for (0..256) |b| {
            if (counts[b] == 0) continue;
            m.first_set[b] = true;
            if (cfg.icase) m.first_set[std.ascii.toUpper(@intCast(b))] = true;
            const slot = try arena.alloc([]const u8, counts[b]);
            m.buckets[b] = slot;
        }
        for (m.lits) |l| {
            if (l.len == 0) continue;
            const b = l[0];
            const slot: [][]const u8 = @constCast(m.buckets[b]);
            slot[fill[b]] = l;
            fill[b] += 1;
        }
        if (m.res.len == 0 and m.lits.len == 1 and m.lits[0].len > 0 and !cfg.icase and !cfg.word and !cfg.line)
            m.simple = m.lits[0];
        return m;
    }

    /// -P: a matcher whose only pattern is the Perl expression (none for an
    /// empty list: it matches nothing). GNU's -P takes one pattern.
    fn compilePerl(arena: Allocator, patterns: []const []const u8, cfg: Config, diag: *[]const u8) CompileError!Matcher {
        if (patterns.len > 1) {
            diag.* = "the -P option only supports a single pattern";
            return error.BadPattern;
        }
        var m: Matcher = .{
            .cfg = cfg,
            .lits = &.{},
            .has_empty = false,
            .simple = null,
            .min_len = 0,
            .first_set = @splat(false),
            .buckets = @splat(&.{}),
            .res = &.{},
            .warnings = &.{},
            .scratch = .init(arena),
        };
        if (patterns.len == 1) {
            m.perl = try gp.compile(arena, patterns[0], .{ .icase = cfg.icase, .word = cfg.word, .line = cfg.line }, diag);
        }
        return m;
    }

    /// Whether the list has no pattern at all (matches nothing).
    pub fn isEmpty(m: *const Matcher) bool {
        return m.lits.len == 0 and m.res.len == 0 and m.perl == null;
    }

    fn eqAt(m: *const Matcher, line: []const u8, i: usize, lit: []const u8) bool {
        if (!m.cfg.icase) return mem.eql(u8, line[i..][0..lit.len], lit);
        for (lit, 0..) |c, k| {
            if (std.ascii.toLower(line[i + k]) != c) return false;
        }
        return true;
    }

    fn findLits(m: *const Matcher, line: []const u8, from: usize) ?Span {
        if (m.lits.len == 0 or from > line.len) return null;
        if (m.cfg.line) {
            if (from != 0) return null;
            var best: ?usize = null;
            for (m.lits) |l| {
                if (l.len == line.len and m.eqAt(line, 0, l)) best = line.len;
            }
            return if (best) |e| .{ .start = 0, .end = e } else null;
        }
        if (m.simple) |needle| {
            const at = mem.indexOfPos(u8, line, from, needle) orelse return null;
            return .{ .start = at, .end = at + needle.len };
        }
        if (line.len - from < m.min_len) return null;
        var i = from;
        while (i <= line.len) : (i += 1) {
            var best: ?usize = null;
            if (m.has_empty and (!m.cfg.word or wordOk(line, i, i))) best = i;
            if (i < line.len) {
                const c = if (m.cfg.icase) std.ascii.toLower(line[i]) else line[i];
                if (m.first_set[c] or m.first_set[line[i]]) {
                    for (m.buckets[c]) |lit| {
                        const e = i + lit.len;
                        if (e > line.len or !m.eqAt(line, i, lit)) continue;
                        if (m.cfg.word and !wordOk(line, i, e)) continue;
                        if (best == null or e > best.?) best = e;
                    }
                }
            }
            if (best) |e| return .{ .start = i, .end = e };
        }
        return null;
    }

    fn findRe(m: *Matcher, re: *const regex.Regex, line: []const u8, from: usize) Allocator.Error!?Span {
        const a = m.scratch.allocator();
        if (m.cfg.line) {
            if (from != 0) return null;
            const mt = (try regex.matchAt(re, a, line, 0, .{})) orelse return null;
            return if (mt.span.end == line.len) Span{ .start = 0, .end = line.len } else null;
        }
        if (!m.cfg.word) {
            const mt = (try regex.search(re, a, line, from, .{})) orelse return null;
            return mt.span;
        }
        var start = from;
        while (start <= line.len) {
            const mt = (try regex.search(re, a, line, start, .{})) orelse return null;
            const s = mt.span.start;
            const e = mt.span.end;
            if (wordOk(line, s, e)) return mt.span;
            // a shorter match at the same place
            var len = e - s;
            while (len > 0) {
                len -= 1;
                const sh = (try regex.matchAt(re, a, line[0 .. s + len], s, .{ .not_eol = true })) orelse break;
                const e2 = sh.span.end;
                if (wordOk(line, s, e2)) return Span{ .start = s, .end = e2 };
                if (e2 <= s) break;
                len = e2 - s;
            }
            start = s + 1;
        }
        return null;
    }

    /// The leftmost (then longest) match at or after `from`.
    pub fn find(m: *Matcher, line: []const u8, from: usize) MatchError!?Span {
        if (m.perl) |*pr| return pr.find(line, from);
        _ = m.scratch.reset(.retain_capacity);
        var best = m.findLits(line, from);
        for (m.res) |*re| {
            const sp = (try m.findRe(re, line, from)) orelse continue;
            if (best) |b| {
                if (sp.start < b.start or (sp.start == b.start and sp.end > b.end)) best = sp;
            } else best = sp;
        }
        return best;
    }

    /// Whether the line has any match.
    pub fn any(m: *Matcher, line: []const u8) MatchError!bool {
        if (m.perl) |*pr| return pr.any(line);
        _ = m.scratch.reset(.retain_capacity);
        if (m.findLits(line, 0) != null) return true;
        for (m.res) |*re| {
            if ((try m.findRe(re, line, 0)) != null) return true;
        }
        return false;
    }
};

const testing = std.testing;

fn mk(arena: Allocator, pats: []const []const u8, cfg: Config) !Matcher {
    var diag: []const u8 = "";
    return Matcher.compile(arena, pats, cfg, &diag);
}

fn spanText(line: []const u8, sp: ?Span) []const u8 {
    const s = sp orelse return "<none>";
    return line[s.start..s.end];
}

test "literals: leftmost, then longest across patterns; -i; empty pattern" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var m = try mk(a, &.{ "fo", "foo", "bar" }, .{ .syntax = .fixed });
    try testing.expectEqualStrings("foo", spanText("xx foo bar", try m.find("xx foo bar", 0)));
    try testing.expectEqualStrings("bar", spanText("xx foo bar", try m.find("xx foo bar", 5)));
    var i = try mk(a, &.{"FoO"}, .{ .syntax = .fixed, .icase = true });
    try testing.expectEqualStrings("fOO", spanText("a fOO", try i.find("a fOO", 0)));
    var e = try mk(a, &.{""}, .{});
    try testing.expect(try e.any("anything"));
    try testing.expect(try e.any(""));
    var none = try mk(a, &.{}, .{});
    try testing.expect(none.isEmpty());
    try testing.expect(!(try none.any("x")));
}

test "-w and -x on literals and regular expressions" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var w = try mk(a, &.{"foo"}, .{ .word = true });
    try testing.expectEqualStrings("foo", spanText("xfoo foo", try w.find("xfoo foo", 0)));
    try testing.expect(!(try w.any("foobar _foo foo_")));
    var wr = try mk(a, &.{"foo.*"}, .{ .word = true });
    try testing.expectEqualStrings("foobar", spanText("foobar", try wr.find("foobar", 0)));
    try testing.expectEqualStrings("foo.", spanText("bar foo.", try wr.find("bar foo.", 0)));
    var we = try mk(a, &.{""}, .{ .word = true });
    try testing.expect(try we.any(""));
    try testing.expect(try we.any("bar foo."));
    try testing.expect(!(try we.any("foo bar")));
    var x = try mk(a, &.{"foo|foo bar"}, .{ .syntax = .extended, .line = true });
    try testing.expect(try x.any("foo bar"));
    try testing.expect(!(try x.any("foo barx")));
    var xl = try mk(a, &.{ "ab", "cd" }, .{ .syntax = .fixed, .line = true });
    try testing.expect(try xl.any("cd"));
    try testing.expect(!(try xl.any("cdx")));
}

test "GNU's leniency: leading operators, a brace that is no interval, a lone )" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    var m = try mk(a, &.{"*x"}, .{ .syntax = .extended });
    try testing.expectEqual(@as(usize, 1), m.warnings.len);
    try testing.expect(try m.any("x"));
    var b = try mk(a, &.{"a{1"}, .{ .syntax = .extended });
    try testing.expect(try b.any("a{1"));
    try testing.expect(!(try b.any("a")));
    var c = try mk(a, &.{"a)"}, .{ .syntax = .extended });
    try testing.expect(try c.any("a)"));
    var d = try mk(a, &.{"a\\{1\\}\\{2\\}"}, .{});
    try testing.expect(try d.any("aa"));
    var e = try mk(a, &.{"\\{1\\}"}, .{});
    try testing.expect(try e.any("{1}"));
    var diag: []const u8 = "";
    try testing.expectError(error.BadPattern, Matcher.compile(a, &.{"(*)"}, .{ .syntax = .extended }, &diag));
    try testing.expectError(error.BadPattern, Matcher.compile(a, &.{"[:alpha:]"}, .{}, &diag));
    try testing.expectEqualStrings("character class syntax is [[:space:]], not [:space:]", diag);
    try testing.expectError(error.BadPattern, Matcher.compile(a, &.{"a{2,1}"}, .{ .syntax = .extended }, &diag));
}
