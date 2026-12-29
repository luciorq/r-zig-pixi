//! The pattern matching notation of POSIX.1-2024 XCU 2.14 as a library, the
//! one a shell's `case`, pathname expansion and `find -name` all use. It
//! works as fnmatch(3) does, on bytes in the C locale.
//!
//! The notation: `*` matches any string, `?` any one byte, `[...]` one byte
//! of a set; a backslash makes the next byte ordinary. A bracket expression
//! has single bytes, ranges (`a-f`, compared by byte value), classes
//! (`[:alpha:]` and the other eleven of the C locale: alnum, alpha, blank,
//! cntrl, digit, graph, lower, print, punct, space, upper, xdigit), and the
//! one-byte collating symbols and equivalence classes (`[.a.]`, `[=a=]`);
//! a `!` or `^` first negates the set, a `]` first (after the negation) is
//! an ordinary member, a `-` first or last is ordinary. A `[` that has no
//! closing `]` is an ordinary byte. A class name this file does not know
//! matches nothing; a range whose end is below its start is empty. A
//! backslash that ends the pattern matches a backslash. With `casefold`,
//! a range is compared in lower case (`[A-z]` is `[a-z]`) and the classes
//! are not folded, as in glibc.
//!
//! With `Flags.extglob` the patterns of bash's `shopt -s extglob` also work: `?(a|b)`
//! `*(a|b)` `+(a|b)` `@(a|b)` and `!(a|b)`, nested, in sh_extglob.zig; a caller that
//! does not set the flag sees no change.
//!
//! The matching is by backtracking to the last `*` only, so the time is at
//! most the pattern's length times the string's: `a*a*a*a*b` on a long run
//! of `a` is not exponential.
const std = @import("std");
const ascii = std.ascii;

/// The flags of fnmatch(3), by the same names without the prefix.
pub const Flags = struct {
    /// FNM_PATHNAME: a `/` in the string is matched only by a `/` in the
    /// pattern, never by `*`, `?` or a bracket expression.
    pathname: bool = false,
    /// FNM_PERIOD: a `.` at the start of the string (and after a `/` when
    /// `pathname`) is matched only by a `.` in the pattern itself, not by
    /// `*`, `?` or a bracket expression.
    period: bool = false,
    /// FNM_NOESCAPE: a backslash is an ordinary byte.
    noescape: bool = false,
    /// FNM_CASEFOLD: ASCII letters match in either case.
    casefold: bool = false,
    /// bash's extended groups `@(a|b)`, `*( )`, `+( )`, `?( )`, `!( )` (sh_extglob.zig).
    extglob: bool = false,
};

/// Whether the pattern has an extended group (see `Flags.extglob`).
pub fn hasGroup(pattern: []const u8) bool {
    return @import("sh_extglob.zig").hasGroup(pattern);
}

/// Whether an unquoted `*`, `?` or `[` is in the pattern (a backslash
/// quotes the byte after it): when not, the pattern names only itself
/// (`unescape` gives its bytes) and need not be matched.
pub fn hasMeta(pattern: []const u8) bool {
    var i: usize = 0;
    while (i < pattern.len) : (i += 1) switch (pattern[i]) {
        '*', '?', '[' => return true,
        '\\' => i += 1,
        else => {},
    };
    return false;
}

/// The pattern's bytes as a string it matches, when `hasMeta` is false:
/// the backslashes taken out (the one that ends a pattern stays).
pub fn unescape(arena: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error![]u8 {
    var out = try std.ArrayList(u8).initCapacity(arena, pattern.len);
    var i: usize = 0;
    while (i < pattern.len) : (i += 1) {
        if (pattern[i] == '\\' and i + 1 < pattern.len) i += 1;
        out.appendAssumeCapacity(pattern[i]);
    }
    return out.items;
}

/// Whether the whole of `string` matches `pattern`.
pub fn match(pattern: []const u8, string: []const u8, flags: Flags) bool {
    if (flags.extglob and hasGroup(pattern)) return @import("sh_extglob.zig").match(pattern, string, flags);
    var p: usize = 0;
    var s: usize = 0;
    // The last `*`: the pattern after it, and where in the string it ends.
    var star_p: ?usize = null;
    var star_s: usize = 0;
    while (true) {
        if (p < pattern.len and pattern[p] == '*') {
            while (p < pattern.len and pattern[p] == '*') p += 1;
            // A wildcard cannot start at a leading period, not even to
            // match nothing and leave the period to a `.` after it.
            if (s < string.len and leadingPeriod(string, s, flags)) return false;
            star_p = p;
            star_s = s;
            continue;
        }
        if (s == string.len and p == pattern.len) return true;
        if (s < string.len and p < pattern.len) {
            if (one(pattern, p, string, s, flags)) |next| {
                p = next;
                s += 1;
                continue;
            }
        }
        // A mismatch: let the last `*` take one byte more.
        const sp = star_p orelse return false;
        if (star_s >= string.len or blocked(string, star_s, flags)) return false;
        star_s += 1;
        s = star_s;
        p = sp;
    }
}

/// Whether `*`, `?` and brackets must not match string[s].
fn blocked(string: []const u8, s: usize, flags: Flags) bool {
    return (flags.pathname and string[s] == '/') or leadingPeriod(string, s, flags);
}

fn leadingPeriod(string: []const u8, s: usize, flags: Flags) bool {
    if (!flags.period or string[s] != '.') return false;
    return s == 0 or (flags.pathname and string[s - 1] == '/');
}

fn fold(c: u8, flags: Flags) u8 {
    return if (flags.casefold) ascii.toLower(c) else c;
}

/// The pattern's position after its next element (not a `*`), when that
/// element matches the byte string[s]; null when it does not.
fn one(pattern: []const u8, p: usize, string: []const u8, s: usize, flags: Flags) ?usize {
    const c = string[s];
    switch (pattern[p]) {
        '?' => return if (blocked(string, s, flags)) null else p + 1,
        '[' => if (bracket(pattern, p, c, flags)) |b| {
            return if (b.matched and !blocked(string, s, flags)) b.next else null;
        },
        '\\' => if (!flags.noescape and p + 1 < pattern.len) {
            return if (fold(pattern[p + 1], flags) == fold(c, flags)) p + 2 else null;
        },
        else => {},
    }
    return if (fold(pattern[p], flags) == fold(c, flags)) p + 1 else null;
}

const Bracket = struct { matched: bool, next: usize };

/// A bracket expression at pattern[p] (a `[`) against the byte `c`; null
/// when it has no closing `]`, so that the `[` is an ordinary byte.
fn bracket(pattern: []const u8, p: usize, c: u8, flags: Flags) ?Bracket {
    var i = p + 1;
    var negate = false;
    if (i < pattern.len and (pattern[i] == '!' or pattern[i] == '^')) {
        negate = true;
        i += 1;
    }
    var any = false;
    var first = true;
    while (true) : (first = false) {
        if (i >= pattern.len) return null;
        if (pattern[i] == ']' and !first) {
            i += 1;
            break;
        }
        if (className(pattern, i)) |cl| {
            if (classHas(cl.name, c)) any = true;
            i = cl.next;
            continue;
        }
        const lo = endpoint(pattern, i, flags);
        i = lo.next;
        if (i + 1 < pattern.len and pattern[i] == '-' and pattern[i + 1] != ']') {
            const hi = endpoint(pattern, i + 1, flags);
            i = hi.next;
            if (inRange(lo.byte, hi.byte, c, flags)) any = true;
        } else if (inRange(lo.byte, lo.byte, c, flags)) any = true;
    }
    return .{ .matched = any != negate, .next = i };
}

fn inRange(lo: u8, hi: u8, c: u8, flags: Flags) bool {
    // With case folding all three are folded to lower case first, as
    // glibc's fnmatch(3) does: `[A-z]` is then `[a-z]`.
    if (flags.casefold) return ascii.toLower(lo) <= ascii.toLower(c) and ascii.toLower(c) <= ascii.toLower(hi);
    return lo <= c and c <= hi;
}

const End = struct { byte: u8, next: usize };

/// One byte of a bracket expression at pattern[i]: a plain byte, a
/// backslash's, or a one-byte `[.x.]` or `[=x=]`.
fn endpoint(pattern: []const u8, i: usize, flags: Flags) End {
    if (pattern[i] == '[' and i + 4 < pattern.len and (pattern[i + 1] == '.' or pattern[i + 1] == '=')) {
        const d = pattern[i + 1];
        if (pattern[i + 3] == d and pattern[i + 4] == ']') return .{ .byte = pattern[i + 2], .next = i + 5 };
    }
    if (pattern[i] == '\\' and !flags.noescape and i + 1 < pattern.len) return .{ .byte = pattern[i + 1], .next = i + 2 };
    return .{ .byte = pattern[i], .next = i + 1 };
}

const Class = struct { name: []const u8, next: usize };

/// A `[:name:]` at pattern[i], when the bytes there have that form.
fn className(pattern: []const u8, i: usize) ?Class {
    if (pattern[i] != '[' or i + 1 >= pattern.len or pattern[i + 1] != ':') return null;
    var j = i + 2;
    while (j < pattern.len and ascii.isAlphabetic(pattern[j])) j += 1;
    if (j + 1 < pattern.len and pattern[j] == ':' and pattern[j + 1] == ']') {
        return .{ .name = pattern[i + 2 .. j], .next = j + 2 };
    }
    return null;
}

const classes = [_]struct { []const u8, *const fn (u8) bool }{
    .{ "alpha", ascii.isAlphabetic },
    .{ "digit", ascii.isDigit },
    .{ "alnum", ascii.isAlphanumeric },
    .{ "upper", ascii.isUpper },
    .{ "lower", ascii.isLower },
    .{ "space", ascii.isWhitespace },
    .{ "blank", isBlank },
    .{ "punct", isPunct },
    .{ "print", ascii.isPrint },
    .{ "graph", isGraph },
    .{ "cntrl", ascii.isControl },
    .{ "xdigit", ascii.isHex },
};

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}
fn isGraph(c: u8) bool {
    return c > ' ' and c < 0x7f;
}
fn isPunct(c: u8) bool {
    return isGraph(c) and !ascii.isAlphanumeric(c);
}

/// A class is not folded under `casefold`: `[[:upper:]]` matches only
/// capitals (glibc's fnmatch(3) and bash's `nocasematch` agree).
fn classHas(name: []const u8, c: u8) bool {
    for (classes) |cl| if (std.mem.eql(u8, cl[0], name)) return cl[1](c);
    return false;
}

const testing = std.testing;

fn expectMatch(pattern: []const u8, string: []const u8, flags: Flags, want: bool) !void {
    if (match(pattern, string, flags) != want) {
        std.debug.print("match({s}, {s}, {any}) should be {}\n", .{ pattern, string, flags, want });
        return error.TestUnexpectedResult;
    }
}

// Each vector was run on the build host through bash's and dash's `case`
// ("y" or "n" is what they printed; they agree unless a comment says).
// `[^...]`, `[[.a.]]` and `[[=a=]]` are bash's and glibc's, not dash's.
const Vec = struct { []const u8, []const u8, bool };

const vectors = [_]Vec{
    .{ "a", "a", true },
    .{ "a", "b", false },
    .{ "a", "", false },
    .{ "", "", true },
    .{ "", "a", false },
    .{ "*", "", true },
    .{ "*", "abc", true },
    .{ "*", "a/b", true },
    .{ "*", ".hidden", true },
    .{ "?", "a", true },
    .{ "?", "", false },
    .{ "?", "ab", false },
    .{ "??", "ab", true },
    .{ "??", "a", false },
    .{ "a*", "a", true },
    .{ "a*", "abc", true },
    .{ "a*", "ba", false },
    .{ "*a", "ba", true },
    .{ "*a", "ab", false },
    .{ "*a*", "bab", true },
    .{ "*a*", "bbb", false },
    .{ "a*b", "ab", true },
    .{ "a*b", "axxb", true },
    .{ "a*b", "axxbx", false },
    .{ "a*b*c", "abc", true },
    .{ "a*b*c", "aXbYc", true },
    .{ "a*b*c", "acb", false },
    .{ "**", "abc", true },
    .{ "***a***", "xax", true },
    .{ "a**b", "ab", true },
    .{ "a**b", "axb", true },
    .{ "*?", "a", true },
    .{ "*?", "", false },
    .{ "?*", "a", true },
    .{ "?*?", "ab", true },
    .{ "?*?", "a", false },
    .{ "*.c", "foo.c", true },
    .{ "*.c", "foo.h", false },
    .{ "*.c", ".c", true },
    .{ "*.c", "foo.cc", false },
    .{ "*.[ch]", "foo.c", true },
    .{ "*.[ch]", "foo.h", true },
    .{ "*.[ch]", "foo.o", false },
    .{ "foo.*", "foo.", true },
    .{ "foo.*", "foo", false },
    .{ "[abc]", "a", true },
    .{ "[abc]", "d", false },
    .{ "[abc]", "", false },
    .{ "[abc]", "ab", false },
    .{ "[abc]*", "bcd", true },
    .{ "[a-c]", "b", true },
    .{ "[a-c]", "d", false },
    .{ "[a-c]", "-", false },
    .{ "[a-]", "-", true },
    .{ "[a-]", "a", true },
    .{ "[a-]", "b", false },
    .{ "[-a]", "-", true },
    .{ "[-a]", "a", true },
    .{ "[-a]", "b", false },
    .{ "[a-c-e]", "d", false },
    .{ "[a-c-e]", "-", true },
    .{ "[a-c-e]", "e", true },
    .{ "[!a]", "b", true },
    .{ "[!a]", "a", false },
    .{ "[!a-c]", "d", true },
    .{ "[!a-c]", "b", false },
    .{ "[^a]", "b", true }, // bash; dash differs
    .{ "[^a]", "a", false }, // bash; dash differs
    .{ "[^a-c]", "d", true }, // bash; dash differs
    .{ "[^a-c]", "c", false }, // bash; dash differs
    .{ "[!]", "]", false },
    .{ "[!]a]", "b", true },
    .{ "[!]a]", "]", false },
    .{ "[!]a]", "a", false },
    .{ "[]a]", "]", true },
    .{ "[]a]", "a", true },
    .{ "[]a]", "b", false },
    .{ "[]-a]", "^", true },
    .{ "[]-a]", "]", true },
    .{ "[]-a]", "_", true },
    .{ "[a]]", "a]", true },
    .{ "[a]]", "a", false },
    .{ "[^]]", "]", false },
    .{ "[^]]", "x", true }, // bash; dash differs
    .{ "[!!]", "!", false },
    .{ "[!!]", "a", true },
    .{ "[a!]", "!", true },
    .{ "[a^]", "^", true },
    .{ "[a^]", "b", false },
    .{ "[]", "]", false },
    .{ "[]", "", false },
    .{ "[]]", "]", true },
    .{ "[a", "[a", true },
    .{ "[a", "a", false },
    .{ "[a-", "[a-", true },
    .{ "[!", "[!", true },
    .{ "[", "[", true },
    .{ "[", "a", false },
    .{ "a[", "a[", true },
    .{ "[a-c", "b", false },
    .{ "x[a-c", "x[a-c", true },
    .{ "[[]", "[", true },
    .{ "[[]", "a", false },
    .{ "[[]]", "[]", true },
    .{ "[a[]", "[", true },
    .{ "[a[]", "a", true },
    .{ "[a[b]", "[", true },
    .{ "[[a]", "[", true },
    .{ "[[:alpha:]]", "a", true },
    .{ "[[:alpha:]]", "Z", true },
    .{ "[[:alpha:]]", "1", false },
    .{ "[[:alpha:]]", "_", false },
    .{ "[[:digit:]]", "5", true },
    .{ "[[:digit:]]", "a", false },
    .{ "[[:alnum:]]", "a", true },
    .{ "[[:alnum:]]", "7", true },
    .{ "[[:alnum:]]", "-", false },
    .{ "[[:upper:]]", "A", true },
    .{ "[[:upper:]]", "a", false },
    .{ "[[:lower:]]", "a", true },
    .{ "[[:lower:]]", "A", false },
    .{ "[[:space:]]", " ", true },
    .{ "[[:space:]]", "x", false },
    .{ "[[:blank:]]", " ", true },
    .{ "[[:blank:]]", "x", false },
    .{ "[[:punct:]]", "!", true },
    .{ "[[:punct:]]", "a", false },
    .{ "[[:punct:]]", "/", true },
    .{ "[[:print:]]", " ", true },
    .{ "[[:print:]]", "a", true },
    .{ "[[:graph:]]", "a", true },
    .{ "[[:graph:]]", " ", false },
    .{ "[[:cntrl:]]", "\x01", true },
    .{ "[[:xdigit:]]", "f", true },
    .{ "[[:xdigit:]]", "F", true },
    .{ "[[:xdigit:]]", "g", false },
    .{ "[[:xdigit:]]", "9", true },
    .{ "[![:digit:]]", "a", true },
    .{ "[![:digit:]]", "1", false },
    .{ "[^[:digit:]]", "a", true }, // bash; dash differs
    .{ "[^[:digit:]]", "1", false }, // bash; dash differs
    .{ "[[:digit:][:upper:]]", "A", true },
    .{ "[[:digit:][:upper:]]", "3", true },
    .{ "[[:digit:][:upper:]]", "a", false },
    .{ "[[:alpha:]-]", "-", true },
    .{ "[[:alpha:]_]", "_", true },
    .{ "[a[:digit:]]", "a", true },
    .{ "[a[:digit:]]", "1", true },
    .{ "[a[:digit:]]", "b", false },
    .{ "[[:alpha:]]*", "abc1", true },
    .{ "[[:alpha:]]*", "1abc", false },
    .{ "*[[:digit:]]", "abc1", true },
    .{ "*[[:digit:]]", "abc", false },
    .{ "[[:alpha:][:digit:]]", "_", false },
    .{ "[[:foo:]]", "a", false },
    .{ "[[:alpha:]", "[a", true },
    .{ "[[:alpha:]", ":", false },
    .{ "[[:alpha]]", "a", false },
    .{ "[[:alpha]]", ":]", true },
    .{ "[[.a.]]", "a", true }, // bash; dash differs
    .{ "[[.a.]-c]", "b", true }, // bash; dash differs
    .{ "[[=a=]]", "a", true }, // bash; dash differs
    .{ "[[=a=]]", "b", false },
    .{ "[a-[.c.]]", "b", true }, // bash; dash differs
    .{ "\\*", "*", true },
    .{ "\\*", "a", false },
    .{ "\\?", "?", true },
    .{ "\\?", "a", false },
    .{ "\\[a]", "[a]", true },
    .{ "\\[a]", "a", false },
    .{ "\\\\", "\\", true },
    .{ "\\\\", "\\\\", false },
    .{ "\\a", "a", true },
    .{ "a\\*b", "a*b", true },
    .{ "a\\*b", "axb", false },
    .{ "a\\?b", "a?b", true },
    .{ "a\\?b", "axb", false },
    .{ "\\a\\b\\c", "abc", true },
    .{ "[\\]]", "]", true },
    .{ "[\\]]", "\\", false },
    .{ "[\\a]", "a", true },
    .{ "[\\a]", "\\", false },
    .{ "[\\-a]", "-", true },
    .{ "[\\-a]", "b", false },
    .{ "[a\\-c]", "b", false },
    .{ "[a\\-c]", "-", true },
    .{ "[a\\-c]", "c", true },
    .{ "[\\!a]", "!", true },
    .{ "[\\!a]", "b", false },
    .{ "[\\^a]", "^", true },
    .{ "\\.", ".", true },
    .{ "\\/", "/", true },
    .{ "a\\/b", "a/b", true },
    .{ "a/b", "a/b", true },
    .{ "a/*", "a/b", true },
    .{ "a/*", "a/b/c", true },
    .{ "*/b", "a/b", true },
    .{ "*/*", "a/b/c", true },
    .{ "*", "a/b/c", true },
    .{ "?", "/", true },
    .{ "[/]", "/", true },
    .{ "[!a]", "/", true },
    .{ "a?b", "a/b", true },
    .{ "a*b", "a/b", true },
    .{ "a[/]b", "a/b", true },
    .{ ".*", ".hidden", true },
    .{ ".*", ".", true },
    .{ "*", ".", true },
    .{ "?", ".", true },
    .{ "[.]", ".", true },
    .{ "[a.]", ".", true },
    .{ ".?", ".a", true },
    .{ ".?", "a", false },
    .{ "\\.*", ".a", true },
    .{ "*.", "a.", true },
    .{ "*.*", "a.b", true },
    .{ "*.*", "ab", false },
    .{ "*.*", ".", true },
    .{ "a.b", "a.b", true },
    .{ "a.b", "axb", false },
    .{ "a.b*", "a.bc", true },
    .{ "[.]*", ".a", true },
    .{ "./*", "./a", true },
    .{ "*/.*", "a/.b", true },
    .{ "*/*", "a/.b", true },
    .{ "**/", "a/", true },
    .{ "*/", "a/", true },
    .{ "*/", "a", false },
    .{ "*[/]*", "a/b", true },
    .{ "a/**/b", "a/x/y/b", true },
    .{ "a/**/b", "a/b", false },
    .{ "a/*/*/b", "a/x/y/b", true },
    .{ "ab*cd", "abcd", true },
    .{ "ab*cd", "abxcd", true },
    .{ "ab*cd", "abcdx", false },
    .{ "ab*cd", "xabcd", false },
    .{ "*abc", "abcabc", true },
    .{ "*abc", "abcab", false },
    .{ "a*bc*d", "abcbcd", true },
    .{ "a*bc*d", "abcd", true },
    .{ "a*bc*d", "abbcxd", true },
    .{ "*aab", "aaab", true },
    .{ "*aab", "aab", true },
    .{ "*aab", "ab", false },
    .{ "a?c", "abc", true },
    .{ "a?c", "ac", false },
    .{ "a?c", "abbc", false },
    .{ "???", "abc", true },
    .{ "???", "ab", false },
    .{ "???", "abcd", false },
    .{ "?*?*?", "abc", true },
    .{ "?*?*?", "ab", false },
    .{ "[a-z]*[0-9]", "abc1", true },
    .{ "[a-z]*[0-9]", "Abc1", false },
    .{ "[a-z][a-z][a-z]", "abc", true },
    .{ "[A-Z]", "Q", true },
    .{ "[A-Z]", "q", false },
    .{ "[0-9]", "5", true },
    .{ "[0-9][0-9]", "42", true },
    .{ "[0-9][0-9]", "4", false },
    .{ "[z-a]", "m", false },
    .{ "[a-a]", "a", true },
    .{ "[a-a]", "b", false },
    .{ "[b-a]", "a", false },
    .{ "a[b-d]e", "ace", true },
    .{ "a[b-d]e", "aee", false },
    .{ "a[!b-d]e", "aee", true },
    .{ "a[!b-d]e", "ace", false },
    .{ "*[!a]", "ba", false },
    .{ "*[!a]", "aa", false },
    .{ "*[!a]", "b", true },
    .{ "[*]", "*", true },
    .{ "[*]", "a", false },
    .{ "[?]", "?", true },
    .{ "[?]", "a", false },
    .{ "[*?]", "?", true },
    .{ "[a*]", "*", true },
    .{ "[a*]", "b", false },
    .{ "*[*]", "a*", true },
    .{ "a[*]b", "a*b", true },
    .{ "a[?]b", "a?b", true },
    .{ "'a'", "a", false },
    .{ "\"a\"", "a", false },
    .{ "a*", "a b", true },
    .{ "a?b", "a b", true },
    .{ "*", "a b", true },
    .{ " ", " ", true },
    .{ "[ ]", " ", true },
    .{ "a b", "a b", true },
    .{ "a b", "ab", false },
    .{ "\\ a", " a", true },
    .{ "*.c", "a\x09b.c", true },
    .{ "?", "\x09", true },
    .{ "[[:space:]]", "\x09", true },
    .{ "[[:cntrl:]]", "\x09", true },
    .{ "[[:blank:]]", "\x09", true },
    .{ "*", "\x80", true },
    .{ "?", "\xc3\xa9", false },
    .{ "??", "\xc3\xa9", true },
    .{ "[\xc3\xa9]", "\xc3", true },
    .{ "[\xc3\xa9]", "\xa9", true },
    .{ "[\xc3\xa9]", "\xc3\xa9", false },
    .{ "\xc3\xa9", "\xc3\xa9", true },
    .{ "*\xa9", "\xc3\xa9", true },
    .{ "[a-\xff]", "\xe9", true }, // bash; dash differs
    .{ "[[:alpha:]]", "\xe9", false },
    .{ "[[:print:]]", "\x80", false },
    .{ "[[:graph:]]", "\x7f", false },
    .{ "[[:cntrl:]]", "\x7f", true },
    .{ "[[:punct:]]", "~", true },
    .{ "[[:punct:]]", "_", true },
    .{ "[[:alnum:]_]", "_", true },
    .{ "[[:alnum:]_]*", "ab_c", true },
    .{ "x*", "xyz", true },
    .{ "*z", "xyz", true },
    .{ "*y*", "xyz", true },
    .{ "xyz*", "xyz", true },
    .{ "*xyz", "xyz", true },
    .{ "*xyz*", "xyz", true },
    .{ "x*y*z", "xyz", true },
    .{ "x*y*z", "xz", false },
    .{ "*x*y*z*", "axbycz", true },
    .{ "*?*", "a", true },
    .{ "*?*", "", false },
    .{ "a*?", "a", false },
    .{ "a*?", "ab", true },
    .{ "*a?", "ab", true },
    .{ "*a?", "aab", true },
    .{ "*a?", "a", false },
    // Too slow for the shells themselves (they are exponential here), by reasoning:
    .{ "a*a*a*a*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", false },
    .{ "a*a*a*a*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab", true },
    .{ "a*a*a*a*a*a*a*a*a*a*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", false },
};

test "vectors the host's shells agree on" {
    for (vectors) |v| try expectMatch(v[0], v[1], .{}, v[2]);
    try testing.expect(vectors.len >= 200);
}

test "no exponential time" {
    var buf: [4001]u8 = @splat('a');
    const many = buf[0..4000];
    try expectMatch("a*a*a*a*b", many, .{}, false);
    buf[4000] = 'b';
    try expectMatch("a*a*a*a*b", &buf, .{}, true);
    try expectMatch("a*a*a*a*a*a*a*a*a*a*a*a*b", many, .{}, false);
    try expectMatch("*a*a*a*a*a*a*a*a*a*a*c", &buf, .{}, false);
    buf[4000] = 'c';
    try expectMatch("*a*a*a*a*a*a*a*a*a*a*c", &buf, .{}, true);
    try expectMatch("[a]*[a]*[a]*[a]*b", many, .{}, false);
    try expectMatch("a*a*a*a*b", many, .{ .pathname = true, .period = true }, false);
}

test "pathname: a slash is matched only by a slash" {
    const f: Flags = .{ .pathname = true };
    try expectMatch("*", "a/b", f, false);
    try expectMatch("*", "a", f, true);
    try expectMatch("*/*", "a/b", f, true);
    try expectMatch("*/*", "a/b/c", f, false);
    try expectMatch("a?b", "a/b", f, false);
    try expectMatch("a[/]b", "a/b", f, false);
    try expectMatch("a[!x]b", "a/b", f, false);
    try expectMatch("a/b", "a/b", f, true);
    try expectMatch("a\\/b", "a/b", f, true);
    try expectMatch("a*", "a/", f, false);
    try expectMatch("*/", "a/", f, true);
    try expectMatch("*/*/c", "a/b/c", f, true);
    try expectMatch("*/c", "a/b/c", f, false);
    try expectMatch("a/*/c", "a/x/y/c", f, false);
    try expectMatch("a/**/c", "a/x/y/c", f, false);
    try expectMatch("a/**/c", "a/x/c", f, true);
    try expectMatch("*b*/c", "ab/c", f, true);
    try expectMatch("*b*/c", "ab/x/c", f, false);
    try expectMatch("a*/b*c", "ax/y/bzc", f, false);
    try expectMatch("a*/b*c", "ax/bzzc", f, true);
    try expectMatch("*x*/b", "axx/c/b", f, false);
    // Without the flag all of these cross a slash.
    try expectMatch("*", "a/b", .{}, true);
    try expectMatch("a?b", "a/b", .{}, true);
    try expectMatch("a[/]b", "a/b", .{}, true);
}

test "period: a leading dot is matched only by a dot" {
    const f: Flags = .{ .period = true };
    try expectMatch("*", ".a", f, false);
    try expectMatch("*", ".", f, false);
    try expectMatch("?a", ".a", f, false);
    try expectMatch("[.]a", ".a", f, false);
    try expectMatch("[!a]a", ".a", f, false);
    try expectMatch(".*", ".a", f, true);
    try expectMatch(".a", ".a", f, true);
    try expectMatch("\\.a", ".a", f, true);
    try expectMatch("*", "a.b", f, true);
    try expectMatch("a*", "a.b", f, true);
    try expectMatch("*.b", "a.b", f, true);
    try expectMatch("*.*", ".b", f, false);
    try expectMatch("*", "", f, true);
    // Only the string's start is leading unless `pathname` is also set.
    try expectMatch("a/*", "a/.b", f, true);
    try expectMatch("*/*", "a/.b", f, true);
    try expectMatch("*", ".a", .{}, true);
    const fp: Flags = .{ .period = true, .pathname = true };
    try expectMatch("a/*", "a/.b", fp, false);
    try expectMatch("*/*", "a/.b", fp, false);
    try expectMatch("*/.*", "a/.b", fp, true);
    try expectMatch("a/.b", "a/.b", fp, true);
    try expectMatch("a/?b", "a/.b", fp, false);
    try expectMatch("a/[.]b", "a/.b", fp, false);
    try expectMatch("*/*", "a/b.c", fp, true);
    try expectMatch("*", "a.b", fp, true);
    try expectMatch("a*/b", "a.x/b", fp, true);
    try expectMatch("*/b", ".x/b", fp, false);
    try expectMatch("a/*/c", "a/.x/c", fp, false);
    try expectMatch("a/.*/c", "a/.x/c", fp, true);
}

test "noescape: a backslash is an ordinary byte" {
    const f: Flags = .{ .noescape = true };
    try expectMatch("\\*", "\\abc", f, true);
    try expectMatch("\\*", "*", f, false);
    try expectMatch("\\a", "\\a", f, true);
    try expectMatch("\\a", "a", f, false);
    try expectMatch("[\\]", "\\", f, true);
    try expectMatch("[\\]]", "\\]", f, true);
    try expectMatch("[\\]]", "]", f, false);
    try expectMatch("a\\", "a\\", f, true);
    try expectMatch("[a\\-c]", "b", f, true);
    try expectMatch("[a\\-c]", "\\", f, true);
    try expectMatch("\\*", "*", .{}, true);
    try expectMatch("\\*", "\\abc", .{}, false);
}

test "a backslash that ends the pattern" {
    try expectMatch("a\\", "a\\", .{}, true);
    try expectMatch("a\\", "a", .{}, false);
    try expectMatch("\\", "\\", .{}, true);
    try expectMatch("*\\", "a\\", .{}, true);
}

test "casefold" {
    const f: Flags = .{ .casefold = true };
    try expectMatch("abc", "ABC", f, true);
    try expectMatch("ABC", "abc", f, true);
    try expectMatch("aBc", "AbC", f, true);
    try expectMatch("abc", "abd", f, false);
    try expectMatch("a*C", "abbbc", f, true);
    try expectMatch("[a-c]", "B", f, true);
    try expectMatch("[A-C]", "b", f, true);
    try expectMatch("[!a-c]", "B", f, false);
    try expectMatch("[!a-c]", "D", f, true);
    try expectMatch("[abc]", "B", f, true);
    // The classes are not folded (glibc, bash's nocasematch).
    try expectMatch("[[:upper:]]", "a", f, false);
    try expectMatch("[[:lower:]]", "A", f, false);
    try expectMatch("[[:upper:]]", "A", f, true);
    try expectMatch("[[:digit:]]", "A", f, false);
    try expectMatch("\\A", "a", f, true);
    try expectMatch("[\\A]", "a", f, true);
    try expectMatch("1", "1", f, true);
    try expectMatch("[0-9]", "x", f, false);
    try expectMatch("abc", "ABC", .{}, false);
    try expectMatch("[a-c]", "B", .{}, false);
    try expectMatch("[[:upper:]]", "a", .{}, false);
    // Not ASCII letters: the bytes are compared as they are.
    try expectMatch("\xc3\xa9", "\xc3\x89", f, false);
    try expectMatch("[", "[", f, true);
    try expectMatch("@", "`", f, false);
    try expectMatch("[@]", "`", f, false);
}

test "bracket expressions that are not what they look like" {
    try expectMatch("[a-c", "[a-c", .{}, true);
    try expectMatch("[a-c", "b", .{}, false);
    try expectMatch("[!", "[!", .{}, true);
    try expectMatch("[^", "[^", .{}, true);
    try expectMatch("[[:alpha:", "[:alpha:", .{}, false);
    try expectMatch("[[:alpha:]", "[a", .{}, true);
    try expectMatch("[[:foo:]]", "f", .{}, false);
    try expectMatch("[![:foo:]]", "f", .{}, true);
    try expectMatch("[[.ab.]]", "a", .{}, false);
    try expectMatch("[a-[.c.]]", "b", .{}, true);
    try expectMatch("[[.-.]]", "-", .{}, true);
    try expectMatch("[%--]", ",", .{}, true);
    try expectMatch("[--0]", "/", .{}, true);
    try expectMatch("[--0]", "1", .{}, false);
    try expectMatch("[a-a-a]", "-", .{}, true);
    try expectMatch("[]-a]", "^", .{}, true);
    try expectMatch("[\\x]", "x", .{}, true);
    try expectMatch("[a-\\c]", "b", .{}, true);
    try expectMatch("[\\a-c]", "b", .{}, true);
}

test "bytes beyond ASCII and NUL" {
    try expectMatch("?", "\x00", .{}, true);
    try expectMatch("a?c", "a\x00c", .{}, true);
    try expectMatch("a\x00c", "a\x00c", .{}, true);
    try expectMatch("a\x00c", "a\x00d", .{}, false);
    try expectMatch("*\x00*", "ab\x00cd", .{}, true);
    try expectMatch("[\x00-\x05]", "\x03", .{}, true);
    try expectMatch("[\x00-\x05]", "\x06", .{}, false);
    try expectMatch("[\x80-\xff]", "\xe9", .{}, true);
    try expectMatch("[\x80-\xff]", "\x7f", .{}, false);
    try expectMatch("[[:alpha:]]", "\xc3", .{}, false);
    try expectMatch("[![:alpha:]]", "\xc3", .{}, true);
    try expectMatch("?", "\xc3\xa9", .{}, false);
    try expectMatch("??", "\xc3\xa9", .{}, true);
}

// A second pass: the same kind of vectors, run on the build host through
// bash's and dash's `case` (they agree unless a comment says).
const vectors2 = [_]Vec{
    .{ "*ab*ab", "aabab", true },
    .{ "*ab*ab", "abab", true },
    .{ "*ab*ab", "aba", false },
    .{ "a*ab", "aab", true },
    .{ "a*ab", "ab", false },
    .{ "*aa*ab", "aaab", true },
    .{ "*b*a", "bba", true },
    .{ "*b*a", "bb", false },
    .{ "a*a", "a", false },
    .{ "a*a", "aa", true },
    .{ "*a*b*c*d", "xaxbxcxd", true },
    .{ "*a*b*c*d", "xaxbxcx", false },
    .{ "*a*b*c*d", "dcba", false },
    .{ "*abc*abd", "abcabcabd", true },
    .{ "*abc*abd", "abcabab", false },
    .{ "a*b*", "ab", true },
    .{ "a*b*", "a", false },
    .{ "a*b?", "abc", true },
    .{ "a*b?", "ab", false },
    .{ "a*?b", "axb", true },
    .{ "a*?b", "ab", false },
    .{ "**a", "a", true },
    .{ "*?*?*?*", "abc", true },
    .{ "*?*?*?*", "ab", false },
    .{ "[a-z]*[0-9]*", "abc123", true },
    .{ "[a-z]*[0-9]*", "abc", false },
    .{ "[a-z]*[0-9]*", "1abc", false },
    .{ "*[0-9]", "x9", true },
    .{ "*[0-9]*", "xx", false },
    .{ "*.tar.gz", "a.tar.gz", true },
    .{ "*.tar.gz", "a.tar.g", false },
    .{ "*.tar.gz", ".tar.gz", true },
    .{ "*.tar.*", "a.tar.gz", true },
    .{ "*.t*z", "a.tar.gz", true },
    .{ "[+--]", ",", true },
    .{ "[+--]", ".", false },
    .{ "[!-a]", "b", true },
    .{ "[!-a]", "-", false },
    .{ "[!-a]", "a", false },
    .{ "[--a]", "b", false },
    .{ "[--a]", ",", false },
    .{ "[]-]", "-", true },
    .{ "[]-]", "]", true },
    .{ "[]-]", "a", false },
    .{ "[!]-]", "a", true },
    .{ "[!]-]", "-", false },
    .{ "[a-c-]", "-", true },
    .{ "[a-c-]", "d", false },
    .{ "[!a-c-]", "d", true },
    .{ "[!a-c-]", "-", false },
    .{ "[%-+]", ")", true },
    .{ "[%-+]", ",", false },
    .{ "[a-a]", "a", true },
    .{ "[c-a]", "b", false },
    .{ "[!c-a]", "b", true },
    .{ "[[:alpha:]-z]", "-", true },
    .{ "[[:alpha:]-z]", "z", true },
    .{ "[[:digit:]a-c]", "b", true },
    .{ "[[:digit:]a-c]", "5", true },
    .{ "[[:digit:]a-c]", "d", false },
    .{ "[[:alpha:][:space:]]", "", false },
    .{ "[[:alpha:][:space:]]", "1", false },
    .{ "[![:alpha:][:space:]]", "1", true },
    .{ "[![:alpha:][:space:]]", "", false },
    .{ "[[:lower:][:upper:]]", "Q", true },
    .{ "[[:lower:][:upper:]]", "3", false },
    .{ "[^[:space:]]", "a", true }, // bash; dash differs
    .{ "[^[:space:]]", "", false },
    .{ "[[:alnum:]]*[[:alnum:]]", "a-b", true },
    .{ "[[:alnum:]]*[[:alnum:]]", "a-", false },
    .{ "[[:alnum:]]*[[:alnum:]]", "a", false },
    .{ "[[:alnum:]]*[[:alnum:]]", "ab", true },
    .{ "[[:digit:]][[:digit:]]*", "12", true },
    .{ "[[:digit:]][[:digit:]]*", "1a", false },
    .{ "[[:punct:]][[:punct:]]", ".-", true },
    .{ "[[:punct:]][[:punct:]]", ".a", false },
    .{ "[[:xdigit:]][[:xdigit:]]", "Fa", true },
    .{ "[[:xdigit:]][[:xdigit:]]", "Fg", false },
    .{ "[[:space:]]", "\x0b", true },
    .{ "[[:space:]]", "\x0c", true },
    .{ "[[:space:]]", "\x0d", true },
    .{ "[[:cntrl:]]", "\x1f", true },
    .{ "[[:cntrl:]]", " ", false },
    .{ "[[:print:]]", "~", true },
    .{ "[[:print:]]", "\x7f", false },
    .{ "[[:graph:]]", "~", true },
    .{ "[[:punct:]]", "@", true },
    .{ "[[:punct:]]", "`", true },
    .{ "[[:punct:]]", "0", false },
    .{ "[[:upper:]-]", "-", true },
    .{ "[[:upper:]-]", "a", false },
    .{ "[a-c][a-c][a-c]", "cab", true },
    .{ "[a-c][a-c][a-c]", "cad", false },
    .{ "a[!a]*", "ab", true },
    .{ "a[!a]*", "aa", false },
    .{ "a[!a]*", "a", false },
    .{ "\\\\*", "\\\\x", true },
    .{ "\\\\*", "x", false },
    .{ "\\\\\\*", "\\\\*", false },
    .{ "\\\\\\*", "\\\\x", false },
    .{ "[\\\\]", "\\\\", false },
    .{ "[\\\\]", "x", false },
    .{ "[\\\\a]", "a", true },
    .{ "[\\\\a]", "b", false },
    .{ "[a\\\\]b", "\\\\b", false },
    .{ "a\\b", "ab", true },
    .{ "a\\b", "a\\\\b", false },
    .{ "a\\[b", "a[b", true },
    .{ "a\\[b", "ab", false },
    .{ "a\\]b", "a]b", true },
    .{ "a[\\]]b", "a]b", true },
    .{ "a[\\]]b", "a\\\\b", false },
    .{ "\\*\\*", "**", true },
    .{ "\\*\\*", "*a", false },
    .{ "\\?\\?", "??", true },
    .{ "\\?\\?", "ab", false },
    .{ "\\[\\]", "[]", true },
    .{ "\\[\\!", "[!", true },
    .{ "?[?]", "ab", false },
    .{ "?[?]", "a?", true },
    .{ "[a-z]?[a-z]", "a1b", true },
    .{ "[a-z]?[a-z]", "a11", false },
    .{ "[\x01-\x7f]", "a", true },
    .{ "[\x01-\x7f]", "\x80", false },
    .{ "[\x80-\xff]", "\x80", true },
    .{ "[\x80-\xff]", "a", false },
    .{ "[!\x80-\xff]", "a", true },
    .{ "[!\x80-\xff]", "\xff", false },
    .{ "\xc3\xa9", "\xc3\xa9", true },
    .{ "?", "\xc3\xa9", false },
    .{ "???", "\xc3\xa9a", true },
    .{ "*\xa9", "\xc3\xa9", true },
    .{ "[[:alpha:]]", "\xc3", false },
    .{ "[[:cntrl:]]", "\x80", false },
    .{ "[[:punct:]]", "\x80", false },
    .{ "a/b/c", "a/b/c", true },
    .{ "a/b/c", "a/b", false },
    .{ "a//b", "a//b", true },
    .{ "a//b", "a/b", false },
    .{ "*//*", "a//b", true },
    .{ "/*", "/abc", true },
    .{ "/*", "abc", false },
    .{ "/", "/", true },
    .{ "//", "/", false },
    .{ "/", "//", false },
    .{ "*/", "/", true },
    .{ "*/*", "/", true },
    .{ "?/?", "a/b", true },
    .{ "?/?", "ab", false },
    .{ "[a-z]/[a-z]", "a/b", true },
    .{ "[a-z]/[a-z]", "a/", false },
    .{ ".", ".", true },
    .{ ".", "..", false },
    .{ "..", "..", true },
    .{ "*..", "a..", true },
    .{ "..*", "..a", true },
    .{ ".*.", ".a.", true },
    .{ ".*", "..", true },
    .{ "*", "..", true },
    .{ "?.", "a.", true },
    .{ ".?", ".", false },
    .{ "[.][.]", "..", true },
    .{ "[.]*", ".a", true },
    .{ "a[.]b", "a.b", true },
    .{ "a[.]b", "axb", false },
    .{ "a[^.]b", "axb", true }, // bash; dash differs
    .{ "a[^.]b", "a.b", false }, // bash; dash differs
    .{ "a[!.]b", "axb", true },
    .{ "a[!.]b", "a.b", false },
    .{ "a*.*", "a.", true },
    .{ "a*.*", "a", false },
    .{ "a.*.b", "a.x.b", true },
    .{ "a.*.b", "a..b", true },
    .{ "a.*.b", "a.b", false },
    .{ "*x*x*x*", "axbxcxd", true },
    .{ "*x*x*x*", "axbxc", false },
    .{ "*xx*", "axbxc", false },
    .{ "*xx*", "axxc", true },
};

test "second pass: vectors the host's shells agree on" {
    for (vectors2) |v| try expectMatch(v[0], v[1], .{}, v[2]);
    try testing.expect(vectors2.len >= 80);
}

/// Bit i of the mask: the result of glibc's fnmatch(3) in the C locale
/// with FNM_PATHNAME if i & 1, FNM_NOESCAPE if i & 2, FNM_PERIOD if
/// i & 4 and FNM_CASEFOLD if i & 8 (python's ctypes on the build host).
const Mask = struct { []const u8, []const u8, u16 };

const glibc = [_]Mask{
    .{ "a", "a", 0xffff },
    .{ "a", "b", 0x0000 },
    .{ "a", "", 0x0000 },
    .{ "", "", 0xffff },
    .{ "", "a", 0x0000 },
    .{ "*", "", 0xffff },
    .{ "*", "abc", 0xffff },
    .{ "*", "a/b", 0x5555 },
    .{ "*", ".hidden", 0x0f0f },
    .{ "?", "a", 0xffff },
    .{ "?", "", 0x0000 },
    .{ "?", "ab", 0x0000 },
    .{ "??", "ab", 0xffff },
    .{ "??", "a", 0x0000 },
    .{ "a*", "a", 0xffff },
    .{ "a*", "abc", 0xffff },
    .{ "a*", "ba", 0x0000 },
    .{ "*a", "ba", 0xffff },
    .{ "*a", "ab", 0x0000 },
    .{ "*a*", "bab", 0xffff },
    .{ "*a*", "bbb", 0x0000 },
    .{ "a*b", "ab", 0xffff },
    .{ "a*b", "axxb", 0xffff },
    .{ "a*b", "axxbx", 0x0000 },
    .{ "a*b*c", "abc", 0xffff },
    .{ "a*b*c", "aXbYc", 0xffff },
    .{ "a*b*c", "acb", 0x0000 },
    .{ "**", "abc", 0xffff },
    .{ "***a***", "xax", 0xffff },
    .{ "a**b", "ab", 0xffff },
    .{ "a**b", "axb", 0xffff },
    .{ "*?", "a", 0xffff },
    .{ "*?", "", 0x0000 },
    .{ "?*", "a", 0xffff },
    .{ "?*?", "ab", 0xffff },
    .{ "?*?", "a", 0x0000 },
    .{ "*.c", "foo.c", 0xffff },
    .{ "*.c", "foo.h", 0x0000 },
    .{ "*.c", ".c", 0x0f0f },
    .{ "*.c", "foo.cc", 0x0000 },
    .{ "*.[ch]", "foo.c", 0xffff },
    .{ "*.[ch]", "foo.h", 0xffff },
    .{ "*.[ch]", "foo.o", 0x0000 },
    .{ "foo.*", "foo.", 0xffff },
    .{ "foo.*", "foo", 0x0000 },
    .{ "[abc]", "a", 0xffff },
    .{ "[abc]", "d", 0x0000 },
    .{ "[abc]", "", 0x0000 },
    .{ "[abc]", "ab", 0x0000 },
    .{ "[abc]*", "bcd", 0xffff },
    .{ "[a-c]", "b", 0xffff },
    .{ "[a-c]", "d", 0x0000 },
    .{ "[a-c]", "-", 0x0000 },
    .{ "[a-]", "-", 0xffff },
    .{ "[a-]", "a", 0xffff },
    .{ "[a-]", "b", 0x0000 },
    .{ "[-a]", "-", 0xffff },
    .{ "[-a]", "a", 0xffff },
    .{ "[-a]", "b", 0x0000 },
    .{ "[a-c-e]", "d", 0x0000 },
    .{ "[a-c-e]", "-", 0xffff },
    .{ "[a-c-e]", "e", 0xffff },
    .{ "[!a]", "b", 0xffff },
    .{ "[!a]", "a", 0x0000 },
    .{ "[!a-c]", "d", 0xffff },
    .{ "[!a-c]", "b", 0x0000 },
    .{ "[^a]", "b", 0xffff },
    .{ "[^a]", "a", 0x0000 },
    .{ "[^a-c]", "d", 0xffff },
    .{ "[^a-c]", "c", 0x0000 },
    .{ "[!]", "]", 0x0000 },
    .{ "[!]a]", "b", 0xffff },
    .{ "[!]a]", "]", 0x0000 },
    .{ "[!]a]", "a", 0x0000 },
    .{ "[]a]", "]", 0xffff },
    .{ "[]a]", "a", 0xffff },
    .{ "[]a]", "b", 0x0000 },
    .{ "[]-a]", "^", 0xffff },
    .{ "[]-a]", "]", 0xffff },
    .{ "[]-a]", "_", 0xffff },
    .{ "[a]]", "a]", 0xffff },
    .{ "[a]]", "a", 0x0000 },
    .{ "[^]]", "]", 0x0000 },
    .{ "[^]]", "x", 0xffff },
    .{ "[!!]", "!", 0x0000 },
    .{ "[!!]", "a", 0xffff },
    .{ "[a!]", "!", 0xffff },
    .{ "[a^]", "^", 0xffff },
    .{ "[a^]", "b", 0x0000 },
    .{ "[]", "]", 0x0000 },
    .{ "[]", "", 0x0000 },
    .{ "[]]", "]", 0xffff },
    .{ "[a", "[a", 0xffff },
    .{ "[a", "a", 0x0000 },
    .{ "[a-", "[a-", 0x0000 },
    .{ "[!", "[!", 0xffff },
    .{ "[", "[", 0xffff },
    .{ "[", "a", 0x0000 },
    .{ "a[", "a[", 0xffff },
    .{ "[a-c", "b", 0x0000 },
    .{ "x[a-c", "x[a-c", 0xffff },
    .{ "[[]", "[", 0xffff },
    .{ "[[]", "a", 0x0000 },
    .{ "[[]]", "[]", 0xffff },
    .{ "[a[]", "[", 0xffff },
    .{ "[a[]", "a", 0xffff },
    .{ "[a[b]", "[", 0xffff },
    .{ "[[a]", "[", 0xffff },
    .{ "[[:alpha:]]", "a", 0xffff },
    .{ "[[:alpha:]]", "Z", 0xffff },
    .{ "[[:alpha:]]", "1", 0x0000 },
    .{ "[[:alpha:]]", "_", 0x0000 },
    .{ "[[:digit:]]", "5", 0xffff },
    .{ "[[:digit:]]", "a", 0x0000 },
    .{ "[[:alnum:]]", "a", 0xffff },
    .{ "[[:alnum:]]", "7", 0xffff },
    .{ "[[:alnum:]]", "-", 0x0000 },
    .{ "[[:upper:]]", "A", 0xffff },
    .{ "[[:upper:]]", "a", 0x0000 },
    .{ "[[:lower:]]", "a", 0xffff },
    .{ "[[:lower:]]", "A", 0x0000 },
    .{ "[[:space:]]", " ", 0xffff },
    .{ "[[:space:]]", "x", 0x0000 },
    .{ "[[:blank:]]", " ", 0xffff },
    .{ "[[:blank:]]", "x", 0x0000 },
    .{ "[[:punct:]]", "!", 0xffff },
    .{ "[[:punct:]]", "a", 0x0000 },
    .{ "[[:punct:]]", "/", 0x5555 },
    .{ "[[:print:]]", " ", 0xffff },
    .{ "[[:print:]]", "a", 0xffff },
    .{ "[[:graph:]]", "a", 0xffff },
    .{ "[[:graph:]]", " ", 0x0000 },
    .{ "[[:cntrl:]]", "\x01", 0xffff },
    .{ "[[:xdigit:]]", "f", 0xffff },
    .{ "[[:xdigit:]]", "F", 0xffff },
    .{ "[[:xdigit:]]", "g", 0x0000 },
    .{ "[[:xdigit:]]", "9", 0xffff },
    .{ "[![:digit:]]", "a", 0xffff },
    .{ "[![:digit:]]", "1", 0x0000 },
    .{ "[^[:digit:]]", "a", 0xffff },
    .{ "[^[:digit:]]", "1", 0x0000 },
    .{ "[[:digit:][:upper:]]", "A", 0xffff },
    .{ "[[:digit:][:upper:]]", "3", 0xffff },
    .{ "[[:digit:][:upper:]]", "a", 0x0000 },
    .{ "[[:alpha:]-]", "-", 0xffff },
    .{ "[[:alpha:]_]", "_", 0xffff },
    .{ "[a[:digit:]]", "a", 0xffff },
    .{ "[a[:digit:]]", "1", 0xffff },
    .{ "[a[:digit:]]", "b", 0x0000 },
    .{ "[[:alpha:]]*", "abc1", 0xffff },
    .{ "[[:alpha:]]*", "1abc", 0x0000 },
    .{ "*[[:digit:]]", "abc1", 0xffff },
    .{ "*[[:digit:]]", "abc", 0x0000 },
    .{ "[[:alpha:][:digit:]]", "_", 0x0000 },
    .{ "[[:foo:]]", "a", 0x0000 },
    .{ "[[:alpha:]", "[a", 0xffff },
    .{ "[[:alpha:]", ":", 0x0000 },
    .{ "[[:alpha]]", "a", 0x0000 },
    .{ "[[:alpha]]", ":]", 0xffff },
    .{ "[[.a.]]", "a", 0xffff },
    .{ "[[.a.]-c]", "b", 0xffff },
    .{ "[[=a=]]", "a", 0xffff },
    .{ "[[=a=]]", "b", 0x0000 },
    .{ "[a-[.c.]]", "b", 0xffff },
    .{ "\\*", "*", 0x3333 },
    .{ "\\*", "a", 0x0000 },
    .{ "\\?", "?", 0x3333 },
    .{ "\\?", "a", 0x0000 },
    .{ "\\[a]", "[a]", 0x3333 },
    .{ "\\[a]", "a", 0x0000 },
    .{ "\\\\", "\\", 0x3333 },
    .{ "\\\\", "\\\\", 0xcccc },
    .{ "\\a", "a", 0x3333 },
    .{ "a\\*b", "a*b", 0x3333 },
    .{ "a\\*b", "axb", 0x0000 },
    .{ "a\\?b", "a?b", 0x3333 },
    .{ "a\\?b", "axb", 0x0000 },
    .{ "\\a\\b\\c", "abc", 0x3333 },
    .{ "[\\]]", "]", 0x3333 },
    .{ "[\\]]", "\\", 0x0000 },
    .{ "[\\a]", "a", 0xffff },
    .{ "[\\a]", "\\", 0xcccc },
    .{ "[\\-a]", "-", 0x3333 },
    .{ "[\\-a]", "b", 0x0000 },
    .{ "[a\\-c]", "b", 0xcccc },
    .{ "[a\\-c]", "-", 0x3333 },
    .{ "[a\\-c]", "c", 0xffff },
    .{ "[\\!a]", "!", 0xffff },
    .{ "[\\!a]", "b", 0x0000 },
    .{ "[\\^a]", "^", 0xffff },
    .{ "\\.", ".", 0x3333 },
    .{ "\\/", "/", 0x3333 },
    .{ "a\\/b", "a/b", 0x3333 },
    .{ "a/b", "a/b", 0xffff },
    .{ "a/*", "a/b", 0xffff },
    .{ "a/*", "a/b/c", 0x5555 },
    .{ "*/b", "a/b", 0xffff },
    .{ "*/*", "a/b/c", 0x5555 },
    .{ "*", "a/b/c", 0x5555 },
    .{ "?", "/", 0x5555 },
    .{ "[/]", "/", 0x5555 },
    .{ "[!a]", "/", 0x5555 },
    .{ "a?b", "a/b", 0x5555 },
    .{ "a*b", "a/b", 0x5555 },
    .{ "a[/]b", "a/b", 0x5555 },
    .{ ".*", ".hidden", 0xffff },
    .{ ".*", ".", 0xffff },
    .{ "*", ".", 0x0f0f },
    .{ "?", ".", 0x0f0f },
    .{ "[.]", ".", 0x0f0f },
    .{ "[a.]", ".", 0x0f0f },
    .{ ".?", ".a", 0xffff },
    .{ ".?", "a", 0x0000 },
    .{ "\\.*", ".a", 0x3333 },
    .{ "*.", "a.", 0xffff },
    .{ "*.*", "a.b", 0xffff },
    .{ "*.*", "ab", 0x0000 },
    .{ "*.*", ".", 0x0f0f },
    .{ "a.b", "a.b", 0xffff },
    .{ "a.b", "axb", 0x0000 },
    .{ "a.b*", "a.bc", 0xffff },
    .{ "[.]*", ".a", 0x0f0f },
    .{ "./*", "./a", 0xffff },
    .{ "*/.*", "a/.b", 0xffff },
    .{ "*/*", "a/.b", 0x5f5f },
    .{ "**/", "a/", 0xffff },
    .{ "*/", "a/", 0xffff },
    .{ "*/", "a", 0x0000 },
    .{ "*[/]*", "a/b", 0x5555 },
    .{ "a/**/b", "a/x/y/b", 0x5555 },
    .{ "a/**/b", "a/b", 0x0000 },
    .{ "a/*/*/b", "a/x/y/b", 0xffff },
    .{ "ab*cd", "abcd", 0xffff },
    .{ "ab*cd", "abxcd", 0xffff },
    .{ "ab*cd", "abcdx", 0x0000 },
    .{ "ab*cd", "xabcd", 0x0000 },
    .{ "*abc", "abcabc", 0xffff },
    .{ "*abc", "abcab", 0x0000 },
    .{ "a*bc*d", "abcbcd", 0xffff },
    .{ "a*bc*d", "abcd", 0xffff },
    .{ "a*bc*d", "abbcxd", 0xffff },
    .{ "*aab", "aaab", 0xffff },
    .{ "*aab", "aab", 0xffff },
    .{ "*aab", "ab", 0x0000 },
    .{ "a?c", "abc", 0xffff },
    .{ "a?c", "ac", 0x0000 },
    .{ "a?c", "abbc", 0x0000 },
    .{ "???", "abc", 0xffff },
    .{ "???", "ab", 0x0000 },
    .{ "???", "abcd", 0x0000 },
    .{ "?*?*?", "abc", 0xffff },
    .{ "?*?*?", "ab", 0x0000 },
    .{ "[a-z]*[0-9]", "abc1", 0xffff },
    .{ "[a-z]*[0-9]", "Abc1", 0xff00 },
    .{ "[a-z][a-z][a-z]", "abc", 0xffff },
    .{ "[A-Z]", "Q", 0xffff },
    .{ "[A-Z]", "q", 0xff00 },
    .{ "[0-9]", "5", 0xffff },
    .{ "[0-9][0-9]", "42", 0xffff },
    .{ "[0-9][0-9]", "4", 0x0000 },
    .{ "[z-a]", "m", 0x0000 },
    .{ "[a-a]", "a", 0xffff },
    .{ "[a-a]", "b", 0x0000 },
    .{ "[b-a]", "a", 0x0000 },
    .{ "a[b-d]e", "ace", 0xffff },
    .{ "a[b-d]e", "aee", 0x0000 },
    .{ "a[!b-d]e", "aee", 0xffff },
    .{ "a[!b-d]e", "ace", 0x0000 },
    .{ "*[!a]", "ba", 0x0000 },
    .{ "*[!a]", "aa", 0x0000 },
    .{ "*[!a]", "b", 0xffff },
    .{ "[*]", "*", 0xffff },
    .{ "[*]", "a", 0x0000 },
    .{ "[?]", "?", 0xffff },
    .{ "[?]", "a", 0x0000 },
    .{ "[*?]", "?", 0xffff },
    .{ "[a*]", "*", 0xffff },
    .{ "[a*]", "b", 0x0000 },
    .{ "*[*]", "a*", 0xffff },
    .{ "a[*]b", "a*b", 0xffff },
    .{ "a[?]b", "a?b", 0xffff },
    .{ "'a'", "a", 0x0000 },
    .{ "\"a\"", "a", 0x0000 },
    .{ "a*", "a b", 0xffff },
    .{ "a?b", "a b", 0xffff },
    .{ "*", "a b", 0xffff },
    .{ " ", " ", 0xffff },
    .{ "[ ]", " ", 0xffff },
    .{ "a b", "a b", 0xffff },
    .{ "a b", "ab", 0x0000 },
    .{ "\\ a", " a", 0x3333 },
    .{ "*.c", "a\x09b.c", 0xffff },
    .{ "?", "\x09", 0xffff },
    .{ "[[:space:]]", "\x09", 0xffff },
    .{ "[[:cntrl:]]", "\x09", 0xffff },
    .{ "[[:blank:]]", "\x09", 0xffff },
    .{ "*", "\x80", 0xffff },
    .{ "?", "\xc3\xa9", 0x0000 },
    .{ "??", "\xc3\xa9", 0xffff },
    .{ "[\xc3\xa9]", "\xc3", 0xffff },
    .{ "[\xc3\xa9]", "\xa9", 0xffff },
    .{ "[\xc3\xa9]", "\xc3\xa9", 0x0000 },
    .{ "\xc3\xa9", "\xc3\xa9", 0xffff },
    .{ "*\xa9", "\xc3\xa9", 0xffff },
    .{ "[a-\xff]", "\xe9", 0xffff },
    .{ "[[:alpha:]]", "\xe9", 0x0000 },
    .{ "[[:print:]]", "\x80", 0x0000 },
    .{ "[[:graph:]]", "\x7f", 0x0000 },
    .{ "[[:cntrl:]]", "\x7f", 0xffff },
    .{ "[[:punct:]]", "~", 0xffff },
    .{ "[[:punct:]]", "_", 0xffff },
    .{ "[[:alnum:]_]", "_", 0xffff },
    .{ "[[:alnum:]_]*", "ab_c", 0xffff },
    .{ "x*", "xyz", 0xffff },
    .{ "*z", "xyz", 0xffff },
    .{ "*y*", "xyz", 0xffff },
    .{ "xyz*", "xyz", 0xffff },
    .{ "*xyz", "xyz", 0xffff },
    .{ "*xyz*", "xyz", 0xffff },
    .{ "x*y*z", "xyz", 0xffff },
    .{ "x*y*z", "xz", 0x0000 },
    .{ "*x*y*z*", "axbycz", 0xffff },
    .{ "*?*", "a", 0xffff },
    .{ "*?*", "", 0x0000 },
    .{ "a*?", "a", 0x0000 },
    .{ "a*?", "ab", 0xffff },
    .{ "*a?", "ab", 0xffff },
    .{ "*a?", "aab", 0xffff },
    .{ "*a?", "a", 0x0000 },
    .{ "a*a*a*a*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", 0x0000 },
    .{ "a*a*a*a*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab", 0xffff },
    .{ "*ab*ab", "aabab", 0xffff },
    .{ "*ab*ab", "abab", 0xffff },
    .{ "*ab*ab", "aba", 0x0000 },
    .{ "a*ab", "aab", 0xffff },
    .{ "a*ab", "ab", 0x0000 },
    .{ "*aa*ab", "aaab", 0xffff },
    .{ "*b*a", "bba", 0xffff },
    .{ "*b*a", "bb", 0x0000 },
    .{ "a*a", "a", 0x0000 },
    .{ "a*a", "aa", 0xffff },
    .{ "*a*b*c*d", "xaxbxcxd", 0xffff },
    .{ "*a*b*c*d", "xaxbxcx", 0x0000 },
    .{ "*a*b*c*d", "dcba", 0x0000 },
    .{ "*abc*abd", "abcabcabd", 0xffff },
    .{ "*abc*abd", "abcabab", 0x0000 },
    .{ "a*b*", "ab", 0xffff },
    .{ "a*b*", "a", 0x0000 },
    .{ "a*b?", "abc", 0xffff },
    .{ "a*b?", "ab", 0x0000 },
    .{ "a*?b", "axb", 0xffff },
    .{ "a*?b", "ab", 0x0000 },
    .{ "**a", "a", 0xffff },
    .{ "*?*?*?*", "abc", 0xffff },
    .{ "*?*?*?*", "ab", 0x0000 },
    .{ "[a-z]*[0-9]*", "abc123", 0xffff },
    .{ "[a-z]*[0-9]*", "abc", 0x0000 },
    .{ "[a-z]*[0-9]*", "1abc", 0x0000 },
    .{ "*[0-9]", "x9", 0xffff },
    .{ "*[0-9]*", "xx", 0x0000 },
    .{ "*.tar.gz", "a.tar.gz", 0xffff },
    .{ "*.tar.gz", "a.tar.g", 0x0000 },
    .{ "*.tar.gz", ".tar.gz", 0x0f0f },
    .{ "*.tar.*", "a.tar.gz", 0xffff },
    .{ "*.t*z", "a.tar.gz", 0xffff },
    .{ "[+--]", ",", 0xffff },
    .{ "[+--]", ".", 0x0000 },
    .{ "[!-a]", "b", 0xffff },
    .{ "[!-a]", "-", 0x0000 },
    .{ "[!-a]", "a", 0x0000 },
    .{ "[--a]", "b", 0x0000 },
    .{ "[--a]", ",", 0x0000 },
    .{ "[]-]", "-", 0xffff },
    .{ "[]-]", "]", 0xffff },
    .{ "[]-]", "a", 0x0000 },
    .{ "[!]-]", "a", 0xffff },
    .{ "[!]-]", "-", 0x0000 },
    .{ "[a-c-]", "-", 0xffff },
    .{ "[a-c-]", "d", 0x0000 },
    .{ "[!a-c-]", "d", 0xffff },
    .{ "[!a-c-]", "-", 0x0000 },
    .{ "[%-+]", ")", 0xffff },
    .{ "[%-+]", ",", 0x0000 },
    .{ "[c-a]", "b", 0x0000 },
    .{ "[!c-a]", "b", 0xffff },
    .{ "[[:alpha:]-z]", "-", 0xffff },
    .{ "[[:alpha:]-z]", "z", 0xffff },
    .{ "[[:digit:]a-c]", "b", 0xffff },
    .{ "[[:digit:]a-c]", "5", 0xffff },
    .{ "[[:digit:]a-c]", "d", 0x0000 },
    .{ "[[:alpha:][:space:]]", "", 0x0000 },
    .{ "[[:alpha:][:space:]]", "1", 0x0000 },
    .{ "[![:alpha:][:space:]]", "1", 0xffff },
    .{ "[![:alpha:][:space:]]", "", 0x0000 },
    .{ "[[:lower:][:upper:]]", "Q", 0xffff },
    .{ "[[:lower:][:upper:]]", "3", 0x0000 },
    .{ "[^[:space:]]", "a", 0xffff },
    .{ "[^[:space:]]", "", 0x0000 },
    .{ "[[:alnum:]]*[[:alnum:]]", "a-b", 0xffff },
    .{ "[[:alnum:]]*[[:alnum:]]", "a-", 0x0000 },
    .{ "[[:alnum:]]*[[:alnum:]]", "a", 0x0000 },
    .{ "[[:alnum:]]*[[:alnum:]]", "ab", 0xffff },
    .{ "[[:digit:]][[:digit:]]*", "12", 0xffff },
    .{ "[[:digit:]][[:digit:]]*", "1a", 0x0000 },
    .{ "[[:punct:]][[:punct:]]", ".-", 0x0f0f },
    .{ "[[:punct:]][[:punct:]]", ".a", 0x0000 },
    .{ "[[:xdigit:]][[:xdigit:]]", "Fa", 0xffff },
    .{ "[[:xdigit:]][[:xdigit:]]", "Fg", 0x0000 },
    .{ "[[:space:]]", "\x0b", 0xffff },
    .{ "[[:space:]]", "\x0c", 0xffff },
    .{ "[[:space:]]", "\x0d", 0xffff },
    .{ "[[:cntrl:]]", "\x1f", 0xffff },
    .{ "[[:cntrl:]]", " ", 0x0000 },
    .{ "[[:print:]]", "~", 0xffff },
    .{ "[[:print:]]", "\x7f", 0x0000 },
    .{ "[[:graph:]]", "~", 0xffff },
    .{ "[[:punct:]]", "@", 0xffff },
    .{ "[[:punct:]]", "`", 0xffff },
    .{ "[[:punct:]]", "0", 0x0000 },
    .{ "[[:upper:]-]", "-", 0xffff },
    .{ "[[:upper:]-]", "a", 0x0000 },
    .{ "[a-c][a-c][a-c]", "cab", 0xffff },
    .{ "[a-c][a-c][a-c]", "cad", 0x0000 },
    .{ "a[!a]*", "ab", 0xffff },
    .{ "a[!a]*", "aa", 0x0000 },
    .{ "a[!a]*", "a", 0x0000 },
    .{ "\\\\*", "\\\\x", 0xffff },
    .{ "\\\\*", "x", 0x0000 },
    .{ "\\\\\\*", "\\\\*", 0x0000 },
    .{ "\\\\\\*", "\\\\x", 0x0000 },
    .{ "[\\\\]", "\\\\", 0x0000 },
    .{ "[\\\\]", "x", 0x0000 },
    .{ "[\\\\a]", "a", 0xffff },
    .{ "[\\\\a]", "b", 0x0000 },
    .{ "[a\\\\]b", "\\\\b", 0x0000 },
    .{ "a\\b", "ab", 0x3333 },
    .{ "a\\b", "a\\\\b", 0x0000 },
    .{ "a\\[b", "a[b", 0x3333 },
    .{ "a\\[b", "ab", 0x0000 },
    .{ "a\\]b", "a]b", 0x3333 },
    .{ "a[\\]]b", "a]b", 0x3333 },
    .{ "a[\\]]b", "a\\\\b", 0x0000 },
    .{ "\\*\\*", "**", 0x3333 },
    .{ "\\*\\*", "*a", 0x0000 },
    .{ "\\?\\?", "??", 0x3333 },
    .{ "\\?\\?", "ab", 0x0000 },
    .{ "\\[\\]", "[]", 0x3333 },
    .{ "\\[\\!", "[!", 0x3333 },
    .{ "?[?]", "ab", 0x0000 },
    .{ "?[?]", "a?", 0xffff },
    .{ "[a-z]?[a-z]", "a1b", 0xffff },
    .{ "[a-z]?[a-z]", "a11", 0x0000 },
    .{ "[\x01-\x7f]", "a", 0xffff },
    .{ "[\x01-\x7f]", "\x80", 0x0000 },
    .{ "[\x80-\xff]", "\x80", 0xffff },
    .{ "[\x80-\xff]", "a", 0x0000 },
    .{ "[!\x80-\xff]", "a", 0xffff },
    .{ "[!\x80-\xff]", "\xff", 0x0000 },
    .{ "???", "\xc3\xa9a", 0xffff },
    .{ "[[:alpha:]]", "\xc3", 0x0000 },
    .{ "[[:cntrl:]]", "\x80", 0x0000 },
    .{ "[[:punct:]]", "\x80", 0x0000 },
    .{ "a/b/c", "a/b/c", 0xffff },
    .{ "a/b/c", "a/b", 0x0000 },
    .{ "a//b", "a//b", 0xffff },
    .{ "a//b", "a/b", 0x0000 },
    .{ "*//*", "a//b", 0xffff },
    .{ "/*", "/abc", 0xffff },
    .{ "/*", "abc", 0x0000 },
    .{ "/", "/", 0xffff },
    .{ "//", "/", 0x0000 },
    .{ "/", "//", 0x0000 },
    .{ "*/", "/", 0xffff },
    .{ "*/*", "/", 0xffff },
    .{ "?/?", "a/b", 0xffff },
    .{ "?/?", "ab", 0x0000 },
    .{ "[a-z]/[a-z]", "a/b", 0xffff },
    .{ "[a-z]/[a-z]", "a/", 0x0000 },
    .{ ".", ".", 0xffff },
    .{ ".", "..", 0x0000 },
    .{ "..", "..", 0xffff },
    .{ "*..", "a..", 0xffff },
    .{ "..*", "..a", 0xffff },
    .{ ".*.", ".a.", 0xffff },
    .{ ".*", "..", 0xffff },
    .{ "*", "..", 0x0f0f },
    .{ "?.", "a.", 0xffff },
    .{ ".?", ".", 0x0000 },
    .{ "[.][.]", "..", 0x0f0f },
    .{ "a[.]b", "a.b", 0xffff },
    .{ "a[.]b", "axb", 0x0000 },
    .{ "a[^.]b", "axb", 0xffff },
    .{ "a[^.]b", "a.b", 0x0000 },
    .{ "a[!.]b", "axb", 0xffff },
    .{ "a[!.]b", "a.b", 0x0000 },
    .{ "a*.*", "a.", 0xffff },
    .{ "a*.*", "a", 0x0000 },
    .{ "a.*.b", "a.x.b", 0xffff },
    .{ "a.*.b", "a..b", 0xffff },
    .{ "a.*.b", "a.b", 0x0000 },
    .{ "*x*x*x*", "axbxcxd", 0xffff },
    .{ "*x*x*x*", "axbxc", 0x0000 },
    .{ "*xx*", "axbxc", 0x0000 },
    .{ "*xx*", "axxc", 0xffff },
    .{ "*", ".a", 0x0f0f },
    .{ "*", "a/.b", 0x5555 },
    .{ ".*", ".a", 0xffff },
    .{ ".*", "a", 0x0000 },
    .{ "?a", ".a", 0x0f0f },
    .{ "[.]a", ".a", 0x0f0f },
    .{ "[!x]a", ".a", 0x0f0f },
    .{ ".a", ".a", 0xffff },
    .{ "\\.a", ".a", 0x3333 },
    .{ "*a", ".a", 0x0f0f },
    .{ "*.a", ".a", 0x0f0f },
    .{ "*.", ".a.", 0x0f0f },
    .{ "a/*", "a/.b", 0x5f5f },
    .{ "a/.*", "a/.b", 0xffff },
    .{ "a/.?", "a/.b", 0xffff },
    .{ "a/[.]b", "a/.b", 0x5f5f },
    .{ "a/\\.b", "a/.b", 0x3333 },
    .{ "a/*/c", "a/.x/c", 0x5f5f },
    .{ "a/.*/c", "a/.x/c", 0xffff },
    .{ "a*/b", "a.x/b", 0xffff },
    .{ "*/b", ".x/b", 0x0f0f },
    .{ "**/.*", "a/.b", 0xffff },
    .{ "*/*/*", "a/b/.c", 0x5f5f },
    .{ "*/*/.*", "a/b/.c", 0xffff },
    .{ "a/b/*", "a/b/.", 0x5f5f },
    .{ "a/b/.*", "a/b/.", 0xffff },
    .{ "a[!x]b", "a/b", 0x5555 },
    .{ "*/*", "a/", 0xffff },
    .{ "a/*", "a/", 0xffff },
    .{ "a*", "a/", 0x5555 },
    .{ "/*", "/a", 0xffff },
    .{ "/*", "//", 0x5555 },
    .{ "*", "/", 0x5555 },
    .{ "*/*", "/a", 0xffff },
    .{ "a//*", "a//b", 0xffff },
    .{ "*/*", "", 0x0000 },
    .{ "a*/b*/c", "a/b/c", 0xffff },
    .{ "a*/b*/c", "ax/bx/c", 0xffff },
    .{ "a*/b*/c", "ax/x/bx/c", 0x5555 },
    .{ "a*b*/c", "ab/c", 0xffff },
    .{ "a*b*/c", "a/b/c", 0x5555 },
    .{ "\\*", "\\*", 0xcccc },
    .{ "\\*", "\\abc", 0xcccc },
    .{ "\\a", "\\a", 0xcccc },
    .{ "[\\]", "\\", 0xcccc },
    .{ "[\\]]", "\\]", 0xcccc },
    .{ "[a\\]", "\\", 0xcccc },
    .{ "[a\\]", "a", 0xcccc },
    .{ "[a\\-c]", "\\", 0xcccc },
    .{ "[\\!a]", "\\", 0xcccc },
    .{ "a\\", "a\\", 0xcccc },
    .{ "a\\", "a", 0x0000 },
    .{ "\\", "\\", 0xcccc },
    .{ "\\?", "\\x", 0xcccc },
    .{ "\\[a]", "\\a", 0xcccc },
    .{ "[\\[]", "[", 0xffff },
    .{ "[\\[]", "\\", 0xcccc },
    .{ "\\.", "\\.", 0xcccc },
    .{ "a\\.b", "a.b", 0x3333 },
    .{ "ABC", "abc", 0xff00 },
    .{ "abc", "ABC", 0xff00 },
    .{ "a*C", "abbbc", 0xff00 },
    .{ "a?C", "abc", 0xff00 },
    .{ "[a-c]", "B", 0xff00 },
    .{ "[A-C]", "b", 0xff00 },
    .{ "[!a-c]", "B", 0x00ff },
    .{ "[!A-C]", "b", 0x00ff },
    .{ "[b]", "B", 0xff00 },
    .{ "[B]", "b", 0xff00 },
    .{ "[[:alpha:]]", "Q", 0xffff },
    .{ "[[:digit:]]", "Q", 0x0000 },
    .{ "[^[:upper:]]", "a", 0xffff },
    .{ "[![:upper:]]", "a", 0xffff },
    .{ "[![:lower:]]", "A", 0xffff },
    .{ "[!a-z]", "A", 0x00ff },
    .{ "[!A-Z]", "a", 0x00ff },
    .{ "[a-z]", "_", 0x0000 },
    .{ "[A-z]", "_", 0x00ff },
    .{ "[A-z]", "[", 0x00ff },
    .{ "[A-z]", "a", 0xffff },
    .{ "[@-[]", "a", 0x0000 },
    .{ "[@-[]", "A", 0x00ff },
    .{ "[@-[]", "@", 0xffff },
    .{ "[@-[]", "`", 0x0000 },
    .{ "[`-a]", "A", 0xff00 },
    .{ "[`-a]", "@", 0x0000 },
    .{ "[`-a]", "[", 0x0000 },
    .{ "[Z-a]", "z", 0x0000 },
    .{ "[Z-a]", "A", 0x0000 },
    .{ "[a-Z]", "b", 0xff00 },
    .{ "[!z-a]", "m", 0xffff },
    .{ "*A*", "bab", 0xff00 },
    .{ "*A*", "bbb", 0x0000 },
    .{ "a*B*C", "AxbyC", 0xff00 },
    .{ "\\a", "A", 0x3300 },
    .{ "\\A", "a", 0x3300 },
    .{ "\\*A", "*a", 0x3300 },
    .{ "[\\a]", "A", 0xff00 },
    .{ "[\\A]", "a", 0xff00 },
    .{ "\xc3\xa9", "\xc3\x89", 0x0000 },
    .{ "\xce\xa3", "\xcf\x83", 0x0000 },
    .{ "[0-9]", "a", 0x0000 },
    .{ "[0-9a]", "A", 0xff00 },
    .{ "[0-9A]", "a", 0xff00 },
    .{ "?", "A", 0xffff },
    .{ "*", "A", 0xffff },
    .{ "a/B", "A/b", 0xff00 },
    .{ "A/*", "a/b", 0xff00 },
    .{ "a/*", "A/B", 0xff00 },
    .{ "*/B", "a/b", 0xff00 },
    .{ ".A", ".a", 0xff00 },
    .{ ".*", ".A", 0xffff },
    .{ "*.A", "b.a", 0xff00 },
    .{ "[.]a", ".A", 0x0f00 },
};

fn flagsOf(i: u5) Flags {
    return .{ .pathname = i & 1 != 0, .noescape = i & 2 != 0, .period = i & 4 != 0, .casefold = i & 8 != 0 };
}

// glibc rejects a pattern that ends in a lone backslash and `[a-` with no
// closing bracket; bash and dash match them as the bytes they are, and so
// does this file (a shell's `case` is what it serves first).
const glibc_differs = [_][]const u8{ "a\\", "\\", "[a-" };

test "every vector under every flag combination agrees with glibc's fnmatch" {
    var bad: usize = 0;
    for (glibc) |v| {
        if (for (glibc_differs) |d| {
            if (std.mem.eql(u8, d, v[0])) break true;
        } else false) continue;
        var i: u5 = 0;
        while (i < 16) : (i += 1) {
            const want = (v[2] >> @intCast(i)) & 1 != 0;
            if (match(v[0], v[1], flagsOf(i)) != want) {
                std.debug.print("fnmatch({s}, {s}, {any}) should be {}\n", .{ v[0], v[1], flagsOf(i), want });
                bad += 1;
            }
        }
    }
    try testing.expectEqual(@as(usize, 0), bad);
}

test "hasMeta" {
    try testing.expect(!hasMeta(""));
    try testing.expect(!hasMeta("abc"));
    try testing.expect(!hasMeta("a.b/c-d"));
    try testing.expect(!hasMeta("a]b"));
    try testing.expect(!hasMeta("!a^"));
    try testing.expect(hasMeta("*"));
    try testing.expect(hasMeta("a?"));
    try testing.expect(hasMeta("a[b]"));
    try testing.expect(hasMeta("["));
    try testing.expect(hasMeta("a/*"));
    try testing.expect(!hasMeta("\\*"));
    try testing.expect(!hasMeta("a\\?b\\["));
    try testing.expect(hasMeta("\\\\*"));
    try testing.expect(hasMeta("\\*\\*?"));
    try testing.expect(!hasMeta("\\"));
}

test "unescape" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("abc", try unescape(a, "abc"));
    try testing.expectEqualStrings("a*b", try unescape(a, "a\\*b"));
    try testing.expectEqualStrings("a\\b", try unescape(a, "a\\\\b"));
    try testing.expectEqualStrings("a\\", try unescape(a, "a\\"));
    try testing.expectEqualStrings("", try unescape(a, ""));
}
