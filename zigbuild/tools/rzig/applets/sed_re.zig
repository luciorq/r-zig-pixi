//! sed's text escapes, shared by the sed applet's parser: the escapes
//! sed itself turns into bytes before a regular expression reaches
//! regex.zig (which knows none of them), in a replacement, in the text of
//! a, i and c, and in y's strings.
//!
//!   * `\a \f \r \t \v` the control characters; `\n` the newline (each
//!     caller decides about `\n`: it is a byte in a regular expression, in
//!     a replacement, in y and in a, i, c text);
//!   * `\cX` control-X, `\dNNN` decimal, `\oNNN` octal, `\xHH` hex (at
//!     most three, three and two digits; with no digit the escape is not
//!     one and the letter stands for itself).
//!
//! In a regular expression the byte made by `\xHH` or its kin is put into
//! the expression as it is, as GNU does: `\x2e` is a dot (any character),
//! `\x5e` a caret (a literal one in the middle of a BRE) and `\x2b` a plus
//! (a literal in a BRE, an operator in an ERE). Inside a bracket expression the same escapes work (`[\n]`, `[\t]`,
//! `[\x41]`), and every other backslash there is a plain backslash.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

/// A byte an escape stands for, and how many bytes of text it took, the
/// letter after the backslash included.
pub const Esc = struct { byte: u8, len: usize };

fn digitVal(c: u8, base: u8) ?u8 {
    const v: u8 = switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => return null,
    };
    return if (v < base) v else null;
}

fn number(s: []const u8, i: usize, base: u8, max_digits: usize) ?Esc {
    var v: u32 = 0;
    var n: usize = 0;
    while (n < max_digits and i + 1 + n < s.len) : (n += 1) {
        const d = digitVal(s[i + 1 + n], base) orelse break;
        v = v * base + d;
    }
    if (n == 0) return null;
    return .{ .byte = @truncate(v), .len = 1 + n };
}

/// The escape whose letter is `s[i]` (the byte after a backslash), or
/// null when it is none of `a f r t v c d o x` or is a malformed one.
/// `\n` is not here.
pub fn escape(s: []const u8, i: usize) ?Esc {
    switch (s[i]) {
        'a' => return .{ .byte = 7, .len = 1 },
        'f' => return .{ .byte = 12, .len = 1 },
        'r' => return .{ .byte = 13, .len = 1 },
        't' => return .{ .byte = 9, .len = 1 },
        'v' => return .{ .byte = 11, .len = 1 },
        'c' => {
            if (i + 1 >= s.len) return null;
            return .{ .byte = std.ascii.toUpper(s[i + 1]) ^ 0x40, .len = 2 };
        },
        'd' => return number(s, i, 10, 3),
        'o' => return number(s, i, 8, 3),
        'x' => return number(s, i, 16, 2),
        else => return null,
    }
}

/// The end of the bracket expression that opens at `s[i]` (`[`): the index
/// after its closing `]`, or `s.len` when it never closes. A `]` first
/// (after an optional `^`) is a member, and `[:...:]`, `[.x.]` and
/// `[=x=]` hold a `]` safely.
pub fn bracketEnd(s: []const u8, i: usize) usize {
    var j = i + 1;
    if (j < s.len and s[j] == '^') j += 1;
    if (j < s.len and s[j] == ']') j += 1;
    while (j < s.len) {
        if (s[j] == ']') return j + 1;
        if (s[j] == '[' and j + 1 < s.len and (s[j + 1] == ':' or s[j + 1] == '.' or s[j + 1] == '=')) {
            const kind = s[j + 1];
            var k = j + 2;
            while (k + 1 < s.len and !(s[k] == kind and s[k + 1] == ']')) k += 1;
            if (k + 1 >= s.len) return s.len;
            j = k + 2;
            continue;
        }
        j += 1;
    }
    return s.len;
}

/// A sed regular expression as regex.zig reads it: `\n` and the escapes
/// above made into the bytes they stand for (literal ones as such).
pub fn translate(arena: Allocator, pat: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < pat.len) {
        const c = pat[i];
        if (c == '\\') {
            if (i + 1 >= pat.len) {
                try out.append(arena, c);
                i += 1;
                continue;
            }
            const n = pat[i + 1];
            if (n == 'n') {
                try out.append(arena, '\n');
                i += 2;
            } else if (escape(pat, i + 1)) |e| {
                try out.append(arena, e.byte);
                i += 1 + e.len;
            } else {
                try out.appendSlice(arena, pat[i .. i + 2]);
                i += 2;
            }
        } else if (c == '[') {
            const end = bracketEnd(pat, i);
            var j = i;
            while (j < end) {
                if (pat[j] == '\\' and j + 1 < end) {
                    if (pat[j + 1] == 'n') {
                        try out.append(arena, '\n');
                        j += 2;
                        continue;
                    }
                    if (escape(pat, j + 1)) |e| {
                        try out.append(arena, e.byte);
                        j += 1 + e.len;
                        continue;
                    }
                }
                try out.append(arena, pat[j]);
                j += 1;
            }
            i = end;
        } else {
            try out.append(arena, c);
            i += 1;
        }
    }
    return out.items;
}

test "escape: letters, numbers, the malformed" {
    try std.testing.expectEqual(@as(u8, 9), escape("t", 0).?.byte);
    try std.testing.expectEqual(@as(u8, 0x41), escape("x41z", 0).?.byte);
    try std.testing.expectEqual(@as(usize, 3), escape("x41z", 0).?.len);
    try std.testing.expectEqual(@as(u8, 0x4), escape("x4g", 0).?.byte);
    try std.testing.expectEqual(@as(u8, 65), escape("d065", 0).?.byte);
    try std.testing.expectEqual(@as(u8, 'B'), escape("o102", 0).?.byte);
    try std.testing.expectEqual(@as(u8, 1), escape("cA", 0).?.byte);
    try std.testing.expectEqual(@as(?Esc, null), escape("xzz", 0));
    try std.testing.expectEqual(@as(?Esc, null), escape("d", 0));
    try std.testing.expectEqual(@as(?Esc, null), escape("q", 0));
    try std.testing.expectEqual(@as(?Esc, null), escape("c", 0));
}

test "bracketEnd" {
    try std.testing.expectEqual(@as(usize, 3), bracketEnd("[a]b", 0));
    try std.testing.expectEqual(@as(usize, 4), bracketEnd("[]a]", 0));
    try std.testing.expectEqual(@as(usize, 5), bracketEnd("[^]a]", 0));
    try std.testing.expectEqual(@as(usize, 8), bracketEnd("[[:a]:]]x", 0));
    try std.testing.expectEqual(@as(usize, 3), bracketEnd("[ab", 0));
    try std.testing.expectEqual(@as(usize, 4), bracketEnd("[\\n]]", 0));
}

test "translate: newline, escapes, brackets" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try std.testing.expectEqualStrings("a\nb", try translate(a, "a\\nb"));
    try std.testing.expectEqualStrings("a\\\\nb", try translate(a, "a\\\\nb"));
    try std.testing.expectEqualStrings("a\tb", try translate(a, "a\\tb"));
    try std.testing.expectEqualStrings("a^b", try translate(a, "a\\x5eb"));
    try std.testing.expectEqualStrings("a+b", try translate(a, "a\\x2bb"));
    try std.testing.expectEqualStrings("[\n]", try translate(a, "[\\n]"));
    try std.testing.expectEqualStrings("[A\\.]", try translate(a, "[\\x41\\.]"));
    try std.testing.expectEqualStrings("a\\xzz", try translate(a, "a\\xzz"));
    try std.testing.expectEqualStrings("\\(a\\)", try translate(a, "\\(a\\)"));
    try std.testing.expectEqualStrings("a\\", try translate(a, "a\\"));
}
