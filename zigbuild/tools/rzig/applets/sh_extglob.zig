//! bash's extended glob patterns on top of fnmatch.zig: the five groups
//! `?(a|b)` (zero or one), `*(a|b)` (zero or more), `+(a|b)` (one or more),
//! `@(a|b)` (exactly one) and `!(a|b)` (anything that none of the
//! alternatives matches), nested, mixed with the ordinary pattern characters.
//! `fnmatch.match` calls `match` here when its `Flags.extglob` is set and the
//! pattern has a group, so that no existing caller sees any change.
//!
//! The matching tries every way to cut the string between a group and the
//! rest of the pattern (backtracking); the time is polynomial for the
//! patterns scripts have and can grow quickly with deeply nested `*( )` of
//! alternatives that overlap, as in every backtracking glob.
//!
//! The leading-period rule (`Flags.period`) is applied once, to the whole
//! string: a name that starts with a dot is matched only by a pattern that
//! starts with a literal dot, never by a group or a wildcard. A `/` in the
//! string is not special here: pathname expansion matches one component
//! at a time.
const std = @import("std");
const fnmatch = @import("fnmatch.zig");

/// Whether the pattern has an extended group (`?(`, `*(`, `+(`, `@(`, `!(`
/// that a backslash does not quote).
pub fn hasGroup(pattern: []const u8) bool {
    var i: usize = 0;
    while (i < pattern.len) : (i += 1) {
        switch (pattern[i]) {
            '\\' => i += 1,
            '?', '*', '+', '@', '!' => if (i + 1 < pattern.len and pattern[i + 1] == '(') return true,
            else => {},
        }
    }
    return false;
}

/// The end (one past) of the pattern element that starts at `p`, which is
/// not a group and not `*`: a backslash pair, a bracket expression, or a byte.
fn elemEnd(pat: []const u8, p: usize) usize {
    switch (pat[p]) {
        '\\' => return @min(p + 2, pat.len),
        '[' => {
            var i = p + 1;
            if (i < pat.len and (pat[i] == '!' or pat[i] == '^')) i += 1;
            if (i < pat.len and pat[i] == ']') i += 1;
            while (i < pat.len and pat[i] != ']') {
                if (pat[i] == '[' and i + 1 < pat.len and (pat[i + 1] == ':' or pat[i + 1] == '.' or pat[i + 1] == '=')) {
                    const kind = pat[i + 1];
                    var j = i + 2;
                    while (j + 1 < pat.len and !(pat[j] == kind and pat[j + 1] == ']')) j += 1;
                    if (j + 1 < pat.len) {
                        i = j + 2;
                        continue;
                    }
                }
                i += 1;
            }
            return if (i < pat.len) i + 1 else p + 1;
        },
        else => return p + 1,
    }
}

/// The index of the `)` that closes the group whose `(` is at `open`, or null.
fn findClose(pat: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    var i = open;
    while (i < pat.len) {
        switch (pat[i]) {
            '\\' => i += 2,
            '[' => i = elemEnd(pat, i),
            '(' => {
                depth += 1;
                i += 1;
            },
            ')' => {
                depth -= 1;
                if (depth == 0) return i;
                i += 1;
            },
            else => i += 1,
        }
    }
    return null;
}

fn isGroupAt(pat: []const u8, p: usize) bool {
    if (p + 1 >= pat.len or pat[p + 1] != '(') return false;
    return switch (pat[p]) {
        '?', '*', '+', '@', '!' => findClose(pat, p + 1) != null,
        else => false,
    };
}

/// The alternatives of the group body `body` (the text between the parentheses).
fn alternatives(arena: std.mem.Allocator, body: []const u8) std.mem.Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var depth: usize = 0;
    var start: usize = 0;
    var i: usize = 0;
    while (i < body.len) {
        switch (body[i]) {
            '\\' => i += 2,
            '[' => i = elemEnd(body, i),
            '(' => {
                depth += 1;
                i += 1;
            },
            ')' => {
                if (depth > 0) depth -= 1;
                i += 1;
            },
            '|' => {
                if (depth == 0) {
                    try out.append(arena, body[start..i]);
                    start = i + 1;
                }
                i += 1;
            },
            else => i += 1,
        }
    }
    try out.append(arena, body[start..@min(body.len, i)]);
    return out.items;
}

const Matcher = struct {
    arena: std.mem.Allocator,
    flags: fnmatch.Flags,

    /// The whole of `str` against the whole of `pat` (an alternative or a rest).
    fn whole(m: *Matcher, pat: []const u8, str: []const u8) bool {
        return m.at(pat, 0, str, 0);
    }

    fn anyAlt(m: *Matcher, alts: []const []const u8, str: []const u8) bool {
        for (alts) |a| if (m.whole(a, str)) return true;
        return false;
    }

    /// `pat[p..]` against `str[s..]`.
    fn at(m: *Matcher, pat: []const u8, p0: usize, str: []const u8, s0: usize) bool {
        var p = p0;
        var s = s0;
        while (true) {
            if (p >= pat.len) return s == str.len;
            if (pat[p] == '*' and !isGroupAt(pat, p)) {
                while (p < pat.len and pat[p] == '*' and !isGroupAt(pat, p)) p += 1;
                if (p >= pat.len) return true;
                var e = str.len;
                while (true) {
                    if (m.at(pat, p, str, e)) return true;
                    if (e == s) return false;
                    e -= 1;
                }
            }
            if (isGroupAt(pat, p)) {
                const kind = pat[p];
                const close = findClose(pat, p + 1).?;
                const alts = alternatives(m.arena, pat[p + 2 .. close]) catch return false;
                const rest = close + 1;
                switch (kind) {
                    '@' => {
                        var e = s;
                        while (e <= str.len) : (e += 1) {
                            if (m.anyAlt(alts, str[s..e]) and m.at(pat, rest, str, e)) return true;
                        }
                        return false;
                    },
                    '?' => {
                        if (m.at(pat, rest, str, s)) return true;
                        var e = s;
                        while (e <= str.len) : (e += 1) {
                            if (m.anyAlt(alts, str[s..e]) and m.at(pat, rest, str, e)) return true;
                        }
                        return false;
                    },
                    '*' => return m.repeat(alts, pat, rest, str, s, 0),
                    '+' => return m.repeat(alts, pat, rest, str, s, 1),
                    else => {
                        // '!': any cut that no alternative matches
                        var e = s;
                        while (e <= str.len) : (e += 1) {
                            if (!m.anyAlt(alts, str[s..e]) and m.at(pat, rest, str, e)) return true;
                        }
                        return false;
                    },
                }
            }
            // one ordinary element against one byte
            if (s >= str.len) return false;
            const e = elemEnd(pat, p);
            var f = m.flags;
            f.period = false;
            f.pathname = false;
            f.extglob = false;
            if (!fnmatch.match(pat[p..e], str[s .. s + 1], f)) return false;
            p = e;
            s += 1;
        }
    }

    /// `min` or more repetitions of the alternatives, then the rest.
    fn repeat(m: *Matcher, alts: []const []const u8, pat: []const u8, rest: usize, str: []const u8, s: usize, min: usize) bool {
        if (min == 0 and m.at(pat, rest, str, s)) return true;
        var e = s + 1;
        while (e <= str.len) : (e += 1) {
            if (m.anyAlt(alts, str[s..e]) and m.repeat(alts, pat, rest, str, e, 0)) return true;
        }
        return false;
    }
};

/// Whether the whole of `string` matches `pattern`, groups included.
pub fn match(pattern: []const u8, string: []const u8, flags: fnmatch.Flags) bool {
    if (flags.period and string.len > 0 and string[0] == '.' and !(pattern.len > 0 and pattern[0] == '.')) return false;
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    var m: Matcher = .{ .arena = arena_state.allocator(), .flags = flags };
    return m.whole(pattern, string);
}

fn t(pattern: []const u8, string: []const u8, want: bool) !void {
    try std.testing.expectEqual(want, match(pattern, string, .{ .extglob = true }));
}

test "the five groups" {
    try t("@(a|b)", "a", true);
    try t("@(a|b)", "ab", false);
    try t("?(a|b)", "", true);
    try t("?(a|b)", "b", true);
    try t("?(a|b)", "ab", false);
    try t("*(a|b)", "", true);
    try t("*(a|b)", "abba", true);
    try t("*(a|b)", "abc", false);
    try t("+(a|b)", "", false);
    try t("+(ab)", "abab", true);
    try t("!(a*)", "xyz", true);
    try t("!(a*)", "abc", false);
    try t("!(a|b)", "", true);
}

test "mixed with ordinary pattern characters" {
    try t("x@(1|2)y", "x2y", true);
    try t("x@(1|2)y", "x3y", false);
    try t("+([a-z]).?([a-z])", "a.b", true);
    try t("+([a-z]).?([a-z])", "ab.", true);
    try t("*.@(txt|log)", "d.log", true);
    try t("!(*.txt)", "c.txt", false);
    try t("!(*.txt)", "c.log", true);
    try t("+(!(a))", "bc", true);
    try t("@(a\\|b)", "a|b", true);
    try t("a*(b)c", "ac", true);
    try t("a*(b)c", "abbc", true);
}

test "nested groups, empty alternatives, the period rule" {
    try t("@(a|@(b|c)d)", "cd", true);
    try t("@(|a)", "", true);
    try t("@(|a)", "a", true);
    try std.testing.expect(!match("!(a)", ".h", .{ .extglob = true, .period = true }));
    try std.testing.expect(match("!(a)", "h", .{ .extglob = true, .period = true }));
    try std.testing.expect(match(".@(h|i)", ".h", .{ .extglob = true, .period = true }));
}
