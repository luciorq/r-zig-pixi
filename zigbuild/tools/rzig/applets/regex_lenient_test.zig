//! Tests of `regex.Flags.lenient`, the reading of an expression that GNU
//! grep has: every row was checked against GNU grep 3.12 on the build host
//! (`grep -o`, `grep -c`, and the exit status for the errors; the grep
//! cases in testdata/grep.in hold the same behaviour end to end).
const std = @import("std");
const testing = std.testing;
const regex = @import("regex.zig");

const Row = struct { ere: bool, pat: []const u8, text: []const u8, want: ?[]const u8 };

const rows = [_]Row{
    // ERE: a { that starts no interval is an ordinary character
    .{ .ere = true, .pat = "a{1", .text = "xa{1y", .want = "a{1" },
    .{ .ere = true, .pat = "a{1,2", .text = "a{1,2", .want = "a{1,2" },
    .{ .ere = true, .pat = "a{x}", .text = "a{x}", .want = "a{x}" },
    .{ .ere = true, .pat = "a{1a}", .text = "a{1a}", .want = "a{1a}" },
    .{ .ere = true, .pat = "a{ 1}", .text = "a{ 1}", .want = "a{ 1}" },
    .{ .ere = true, .pat = "{", .text = "x{", .want = "{" },
    .{ .ere = true, .pat = "a{1", .text = "a", .want = null },
    // and one that does is an interval
    .{ .ere = true, .pat = "a{,2}", .text = "aaa", .want = "aa" },
    .{ .ere = true, .pat = "a{,}", .text = "aaa", .want = "aaa" },
    .{ .ere = true, .pat = "a{2}{2}", .text = "aaaaa", .want = "aaaa" },
    // an operator with nothing to repeat repeats nothing
    .{ .ere = true, .pat = "*x", .text = "a*x", .want = "x" },
    .{ .ere = true, .pat = "+y", .text = "ay", .want = "y" },
    .{ .ere = true, .pat = "?x", .text = "ax", .want = "x" },
    .{ .ere = true, .pat = "{1}x", .text = "ax", .want = "x" },
    .{ .ere = true, .pat = "a|*b", .text = "b", .want = "b" },
    .{ .ere = true, .pat = "(*a)", .text = "a", .want = "a" },
    .{ .ere = true, .pat = "^*x", .text = "x", .want = "x" },
    .{ .ere = true, .pat = "^*x", .text = "ax", .want = "x" },
    .{ .ere = true, .pat = "*", .text = "ab", .want = "" },
    .{ .ere = true, .pat = "a**", .text = "aaa", .want = "aaa" },
    .{ .ere = true, .pat = "a+*", .text = "aaa", .want = "aaa" },
    // an anchor or an assertion may be repeated
    .{ .ere = true, .pat = "a\\b?b", .text = "ab", .want = "ab" },
    .{ .ere = true, .pat = "a$*", .text = "ab", .want = "a" },
    // an unmatched ) is an ordinary character
    .{ .ere = true, .pat = "a)", .text = "xa)", .want = "a)" },
    .{ .ere = true, .pat = ")", .text = "(a)", .want = ")" },
    .{ .ere = true, .pat = "(a)b)", .text = "ab)", .want = "ab)" },
    // empty alternatives and groups
    .{ .ere = true, .pat = "a||b", .text = "b", .want = "b" },
    .{ .ere = true, .pat = "()", .text = "x", .want = "" },
    .{ .ere = true, .pat = "(|a)", .text = "a", .want = "a" },
    // BRE: a repetition may follow a repetition
    .{ .ere = false, .pat = "a**", .text = "aaa", .want = "aaa" },
    .{ .ere = false, .pat = "a\\{1\\}\\{2\\}", .text = "aaa", .want = "aa" },
    .{ .ere = false, .pat = "a\\{1\\}*", .text = "aaa", .want = "aaa" },
    .{ .ere = false, .pat = "a*\\{2\\}", .text = "aaa", .want = "aaa" },
    // BRE: \{ with nothing before it is an ordinary {
    .{ .ere = false, .pat = "\\{1\\}", .text = "x{1}", .want = "{1}" },
    .{ .ere = false, .pat = "\\(\\{1\\}\\)", .text = "x{1}", .want = "{1}" },
    .{ .ere = false, .pat = "a\\|\\{", .text = "{", .want = "{" },
    // BRE: the usual
    .{ .ere = false, .pat = "*a", .text = "x*a", .want = "*a" },
    .{ .ere = false, .pat = "\\(*a\\)", .text = "x*a", .want = "*a" },
    .{ .ere = false, .pat = "^*a", .text = "*a", .want = "*a" },
    .{ .ere = false, .pat = "a+", .text = "a+", .want = "a+" },
    .{ .ere = false, .pat = "\\+", .text = "a+", .want = "+" },
    // BRE: after an assertion at the start a * or \? is an ordinary character
    .{ .ere = false, .pat = "\\<\\?x", .text = "x?x", .want = null },
    .{ .ere = false, .pat = "x\\>*", .text = "x y", .want = "x" },
};

test "lenient rows" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    for (rows) |r| {
        const re = regex.compile(a, r.pat, .{ .extended = r.ere, .lenient = true }) catch |e| {
            std.debug.print("compile error {t} for {s}\n", .{ e, r.pat });
            return error.TestUnexpectedResult;
        };
        const m = try regex.search(&re, a, r.text, 0, .{});
        if (r.want) |w| {
            const got = m orelse {
                std.debug.print("no match for {s} on {s}\n", .{ r.pat, r.text });
                return error.TestUnexpectedResult;
            };
            try testing.expectEqualStrings(w, r.text[got.span.start..got.span.end]);
        } else try testing.expect(m == null);
    }
}

test "lenient errors, and what stays an error" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    const ere = regex.Flags{ .extended = true, .lenient = true };
    const bre = regex.Flags{ .lenient = true };
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(*)", ere));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(+)", ere));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(a|+)", ere));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(^*)", ere));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(a$+)", ere));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(a\\b?)", ere));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "(a", ere));
    try testing.expectError(error.BadBrace, regex.compile(a, "a{}", ere));
    try testing.expectError(error.BadBrace, regex.compile(a, "a{2,1}", ere));
    try testing.expectError(error.BadBrace, regex.compile(a, "a{1,2,3}", ere));
    try testing.expectError(error.BadBrace, regex.compile(a, "a{1,,}", ere));
    try testing.expectError(error.TooBig, regex.compile(a, "a{99999}", ere));
    try testing.expectError(error.TrailingBackslash, regex.compile(a, "a\\", ere));
    try testing.expectError(error.UnmatchedBracket, regex.compile(a, "[a", ere));
    try testing.expectError(error.BadBackref, regex.compile(a, "(a)\\2", ere));
    try testing.expectError(error.UnmatchedBrace, regex.compile(a, "a\\{1", bre));
    try testing.expectError(error.BadBrace, regex.compile(a, "a\\{x\\}", bre));
    try testing.expectError(error.BadBrace, regex.compile(a, "a\\{2,1\\}", bre));
    try testing.expectError(error.UnmatchedCloseParen, regex.compile(a, "a\\)", bre));
    try testing.expectError(error.UnmatchedParen, regex.compile(a, "\\(a", bre));
    // without lenient nothing changes
    try testing.expectError(error.BadRepeat, regex.compile(a, "*a", .{ .extended = true }));
    try testing.expectError(error.UnmatchedCloseParen, regex.compile(a, "a)", .{ .extended = true }));
    try testing.expectError(error.BadBrace, regex.compile(a, "a{x}", .{ .extended = true }));
    try testing.expectError(error.BadRepeat, regex.compile(a, "a**", .{}));
}

test "the dropped operators are reported" {
    var st: std.heap.ArenaAllocator = .init(testing.allocator);
    defer st.deinit();
    const a = st.allocator();
    const re = try regex.compile(a, "*{1}x", .{ .extended = true, .lenient = true });
    try testing.expectEqualStrings("*{", re.leading);
    const r2 = try regex.compile(a, "a|+b|^?c", .{ .extended = true, .lenient = true });
    try testing.expectEqualStrings("+?", r2.leading);
    const r3 = try regex.compile(a, "a*b+", .{ .extended = true, .lenient = true });
    try testing.expectEqualStrings("", r3.leading);
    // an operator after an anchor that is not at the start gives no warning
    const r4 = try regex.compile(a, "a^?b", .{ .extended = true, .lenient = true });
    try testing.expectEqualStrings("", r4.leading);
}
