//! regex.zig's tests. `testdata/regex.vec` holds the vectors: every line
//! was produced by GNU sed 4.9 on the build host (BRE, or -E for ERE;
//! `I` for icase; `M` with the whole input joined by N for newline mode;
//! `-z` for text that holds newlines but is matched as one line), which
//! is the reference the library follows. A line is tab separated:
//!
//!     flags  ngroups  pattern  text  kind  fields...
//!
//! flags: `b` or `e`, then `i` (icase), `m` (Flags.newline), `z` (text
//! with newlines, no newline mode), `g` (see G). The pattern is as given
//! to sed; the text and the fields use the escapes \\ \n \t \r \xHH.
//! kind: `-` no match; `M` a match: `start,end` and the text of each
//! group (an empty text for a group that took no part: sed cannot tell);
//! `E` a compile error: its message; `G` the output of `s/RE/[&]/g`,
//! which tests searching from the middle of the text and the way an empty
//! match next to the previous one is skipped.
//!
//! Beside the vectors: hand-written tests for what sed cannot show
//! (unset groups, `from`, the options, NUL bytes, limits and speed).
const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;
const regex = @import("regex.zig");

const vec = @embedFile("testdata/regex.vec");

fn unesc(arena: Allocator, s: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '\\' or i + 1 >= s.len) {
            try out.append(arena, s[i]);
            continue;
        }
        i += 1;
        switch (s[i]) {
            'n' => try out.append(arena, '\n'),
            't' => try out.append(arena, '\t'),
            'r' => try out.append(arena, '\r'),
            '\\' => try out.append(arena, '\\'),
            'x' => {
                try out.append(arena, try std.fmt.parseInt(u8, s[i + 1 .. i + 3], 16));
                i += 2;
            },
            else => return error.BadVector,
        }
    }
    return out.items;
}

fn flagsOf(f: []const u8) regex.Flags {
    return .{
        .extended = mem.indexOfScalar(u8, f, 'e') != null,
        .icase = mem.indexOfScalar(u8, f, 'i') != null,
        .newline = mem.indexOfScalar(u8, f, 'm') != null,
    };
}

/// What `s/RE/[&]/g` gives: matches found one after the other from where
/// the last ended; an empty match right after a match is not taken (the
/// character is copied instead).
fn gsub(arena: Allocator, re: *const regex.Regex, text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var copied: usize = 0;
    var from: usize = 0;
    var prev_end: ?usize = null;
    while (from <= text.len) {
        const m = (try regex.search(re, arena, text, from, .{})) orelse break;
        const s = m.span.start;
        const e = m.span.end;
        if (s == e and prev_end != null and prev_end.? == s) {
            if (s >= text.len) break;
            from = s + 1;
            continue;
        }
        try out.appendSlice(arena, text[copied..s]);
        try out.append(arena, '[');
        try out.appendSlice(arena, text[s..e]);
        try out.append(arena, ']');
        copied = e;
        prev_end = e;
        if (s == e) {
            if (e >= text.len) break;
            from = e + 1;
        } else from = e;
    }
    try out.appendSlice(arena, text[copied..]);
    return out.items;
}

test "vectors from GNU sed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var bad: usize = 0;
    var count: usize = 0;
    var lines = mem.splitScalar(u8, vec, '\n');
    var lineno: usize = 0;
    while (lines.next()) |line| {
        lineno += 1;
        if (line.len == 0) continue;
        count += 1;
        var f = mem.splitScalar(u8, line, '\t');
        const fl = f.next().?;
        const ng = try std.fmt.parseInt(usize, f.next().?, 10);
        const pat = f.next().?;
        const text = try unesc(arena, f.next().?);
        const kind = f.next().?;
        const flags = flagsOf(fl);
        const re = regex.compile(arena, pat, flags) catch |err| {
            if (kind[0] == 'E' and mem.eql(u8, f.next().?, regex.errorText(err))) continue;
            std.debug.print("line {d}: {s} /{s}/ compile: {s}\n", .{ lineno, fl, pat, regex.errorText(err) });
            bad += 1;
            continue;
        };
        switch (kind[0]) {
            'E' => {
                std.debug.print("line {d}: {s} /{s}/ compiled, sed says: {s}\n", .{ lineno, fl, pat, f.next().? });
                bad += 1;
            },
            '-' => {
                if (try regex.search(&re, arena, text, 0, .{})) |m| {
                    std.debug.print("line {d}: {s} /{s}/ on \"{s}\": matched {d},{d}, sed: none\n", .{ lineno, fl, pat, text, m.span.start, m.span.end });
                    bad += 1;
                }
            },
            'M' => {
                const span = f.next().?;
                const comma = mem.indexOfScalar(u8, span, ',').?;
                const ws = try std.fmt.parseInt(usize, span[0..comma], 10);
                const we = try std.fmt.parseInt(usize, span[comma + 1 ..], 10);
                if (re.nsub != ng) {
                    std.debug.print("line {d}: {s} /{s}/ nsub {d}, sed {d}\n", .{ lineno, fl, pat, re.nsub, ng });
                    bad += 1;
                    continue;
                }
                const want = try arena.alloc([]u8, ng);
                for (want) |*w| w.* = try unesc(arena, f.next() orelse "");
                const m = (try regex.search(&re, arena, text, 0, .{})) orelse {
                    std.debug.print("line {d}: {s} /{s}/ no match, sed: {d},{d}\n", .{ lineno, fl, pat, ws, we });
                    bad += 1;
                    continue;
                };
                var ok = m.span.start == ws and m.span.end == we and m.groups.len == ng;
                if (ok) for (m.groups, want) |g, w| {
                    const got = if (g) |s| text[s.start..s.end] else "";
                    if (!mem.eql(u8, got, w)) ok = false;
                };
                if (!ok) {
                    std.debug.print("line {d}: {s} /{s}/ got {d},{d}, sed {d},{d} (groups differ or span)\n", .{ lineno, fl, pat, m.span.start, m.span.end, ws, we });
                    for (m.groups, 0..) |g, k| {
                        if (g) |s| std.debug.print("    \\{d} = {d},{d} \"{s}\" sed \"{s}\"\n", .{ k + 1, s.start, s.end, text[s.start..s.end], want[k] }) else std.debug.print("    \\{d} unset, sed \"{s}\"\n", .{ k + 1, want[k] });
                    }
                    bad += 1;
                    continue;
                }
                // the same match from where it starts, and anchored there
                const m2 = (try regex.search(&re, arena, text, ws, .{})) orelse null;
                const m3 = try regex.matchAt(&re, arena, text, ws, .{});
                for ([_]?regex.Match{ m2, m3 }) |o| {
                    var same = o != null and o.?.span.start == ws and o.?.span.end == we;
                    if (same) for (o.?.groups, m.groups) |a, b| {
                        if (a == null and b == null) continue;
                        if (a == null or b == null or a.?.start != b.?.start or a.?.end != b.?.end) same = false;
                    };
                    if (!same) {
                        std.debug.print("line {d}: {s} /{s}/ search from the start or matchAt differ\n", .{ lineno, fl, pat });
                        bad += 1;
                    }
                }
            },
            'G' => {
                const want = try unesc(arena, f.next().?);
                const got = try gsub(arena, &re, text);
                if (!mem.eql(u8, got, want)) {
                    std.debug.print("line {d}: {s} /{s}/ global: got \"{s}\" sed \"{s}\"\n", .{ lineno, fl, pat, got, want });
                    bad += 1;
                }
            },
            else => return error.BadVector,
        }
    }
    std.debug.print("{d} vectors, {d} failed\n", .{ count, bad });
    try testing.expect(count >= 250);
    try testing.expectEqual(@as(usize, 0), bad);
}

// Repetitions of a group that can match the empty string, `(a?){2,3}` on
// "a": GNU keeps, for a count with one optional copy or no upper bound,
// the text of the last iteration that was not empty; for other counts it
// takes a trailing empty iteration like any other. This library takes the
// trailing empty iteration of a counted repetition always. The vectors in
// regex_known.vec are GNU's (generated like regex.vec); the test pins the
// parts that agree: the span, the number of groups, and the group text
// where it is the same.
test "known differences in the group of a trailing empty iteration" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var lines = mem.splitScalar(u8, @embedFile("testdata/regex_known.vec"), '\n');
    var differ: usize = 0;
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        count += 1;
        var f = mem.splitScalar(u8, line, '\t');
        const fl = f.next().?;
        const ng = try std.fmt.parseInt(usize, f.next().?, 10);
        const pat = f.next().?;
        const text = try unesc(arena, f.next().?);
        try testing.expectEqualStrings("M", f.next().?);
        const span = f.next().?;
        const comma = mem.indexOfScalar(u8, span, ',').?;
        const ws = try std.fmt.parseInt(usize, span[0..comma], 10);
        const we = try std.fmt.parseInt(usize, span[comma + 1 ..], 10);
        const want = try unesc(arena, f.next() orelse "");
        const re = try regex.compile(arena, pat, flagsOf(fl));
        try testing.expectEqual(ng, re.nsub);
        const m = (try regex.search(&re, arena, text, 0, .{})).?;
        try testing.expectEqual(ws, m.span.start);
        try testing.expectEqual(we, m.span.end);
        const got = if (m.groups[0]) |s| text[s.start..s.end] else "";
        if (!mem.eql(u8, got, want)) differ += 1;
    }
    // if this count drops, the library has come closer to GNU: update the header
    std.debug.print("{d} of {d} known-difference vectors differ in group text\n", .{ differ, count });
}

// ------------------------------------------------------------ hand tests

fn rep(arena: Allocator, s: []const u8, n: usize) ![]u8 {
    const out = try arena.alloc(u8, s.len * n);
    for (0..n) |i| @memcpy(out[i * s.len ..][0..s.len], s);
    return out;
}

fn find(arena: Allocator, pat: []const u8, flags: regex.Flags, text: []const u8, from: usize, opts: regex.SearchOpts) !?regex.Match {
    const re = try regex.compile(arena, pat, flags);
    return regex.search(&re, arena, text, from, opts);
}

fn expectSpan(m: ?regex.Match, start: usize, end: usize) !void {
    const got = m orelse return error.TestExpectedMatch;
    try testing.expectEqual(start, got.span.start);
    try testing.expectEqual(end, got.span.end);
}

test "groups that took no part are null, empty ones are not" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const m = (try find(arena, "(a)|(b)|(c*)", .{ .extended = true }, "b", 0, .{})).?;
    try testing.expect(m.groups[0] == null);
    try testing.expectEqual(@as(usize, 0), m.groups[1].?.start);
    try testing.expectEqual(@as(usize, 1), m.groups[1].?.end);
    try testing.expect(m.groups[2] == null);
    const e = (try find(arena, "(a*)", .{ .extended = true }, "b", 0, .{})).?;
    try testing.expectEqual(@as(usize, 0), e.groups[0].?.start);
    try testing.expectEqual(@as(usize, 0), e.groups[0].?.end);
    const z = (try find(arena, "(a){0}b", .{ .extended = true }, "b", 0, .{})).?;
    try testing.expect(z.groups[0] == null);
    // a group of an earlier iteration stays when a later iteration lacks it
    const k = (try find(arena, "((a)|b)*", .{ .extended = true }, "ab", 0, .{})).?;
    try testing.expectEqual(@as(usize, 1), k.groups[0].?.start);
    try testing.expectEqual(@as(usize, 0), k.groups[1].?.start);
    // a back-reference to a group that took no part fails
    try testing.expect((try find(arena, "(a)?b\\1", .{ .extended = true }, "b", 0, .{})) == null);
    try testing.expect((try find(arena, "(a)*b\\1", .{ .extended = true }, "b", 0, .{})) == null);
}

test "positions of groups, not only their text" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const m = (try find(arena, "(b)(a*)(b)", .{ .extended = true }, "abaabab", 0, .{})).?;
    try expectSpan(m, 1, 5);
    try testing.expectEqual(@as(usize, 3), m.groups.len);
    try testing.expectEqual(regex.Span{ .start = 1, .end = 2 }, m.groups[0].?);
    try testing.expectEqual(regex.Span{ .start = 2, .end = 4 }, m.groups[1].?);
    try testing.expectEqual(regex.Span{ .start = 4, .end = 5 }, m.groups[2].?);
    const w = (try find(arena, "(a)\\1", .{ .extended = true }, "xyaaz", 0, .{})).?;
    try expectSpan(w, 2, 4);
    try testing.expectEqual(regex.Span{ .start = 2, .end = 3 }, w.groups[0].?);
}

test "from, not_bol, not_eol and matchAt" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const nl: regex.Flags = .{ .newline = true };
    // ^ is the start of the text, not of `from`
    try testing.expect((try find(arena, "^a", .{}, "aa", 1, .{})) == null);
    try expectSpan(try find(arena, "^a", nl, "a\na", 1, .{}), 2, 3);
    try expectSpan(try find(arena, "a", .{}, "aa", 1, .{}), 1, 2);
    try testing.expect((try find(arena, "a", .{}, "aa", 3, .{})) == null);
    try expectSpan(try find(arena, "x*", .{}, "ab", 2, .{}), 2, 2);
    // \< and \b look at the byte before `from`
    try testing.expect((try find(arena, "\\<b", .{}, "ab", 1, .{})) == null);
    try expectSpan(try find(arena, "\\Bb", .{}, "ab", 1, .{}), 1, 2);
    // not_bol / not_eol
    try testing.expect((try find(arena, "^a", .{}, "a", 0, .{ .not_bol = true })) == null);
    try expectSpan(try find(arena, "^a", nl, "b\na", 0, .{ .not_bol = true }), 2, 3);
    try expectSpan(try find(arena, "a", .{}, "a", 0, .{ .not_bol = true }), 0, 1);
    try testing.expect((try find(arena, "a$", .{}, "a", 0, .{ .not_eol = true })) == null);
    try expectSpan(try find(arena, "a$", nl, "a\nb", 0, .{ .not_eol = true }), 0, 1);
    // \` and \' are the ends of the text whatever the options say
    try expectSpan(try find(arena, "\\`a", .{}, "a", 0, .{ .not_bol = true }), 0, 1);
    try expectSpan(try find(arena, "a\\'", .{}, "a", 0, .{ .not_eol = true }), 0, 1);
    // matchAt
    const re = try regex.compile(arena, "a*", .{});
    try expectSpan(try regex.matchAt(&re, arena, "baa", 1, .{}), 1, 3);
    try expectSpan(try regex.matchAt(&re, arena, "baa", 0, .{}), 0, 0);
    try expectSpan(try regex.matchAt(&re, arena, "baa", 3, .{}), 3, 3);
    try testing.expect((try regex.matchAt(&re, arena, "baa", 4, .{})) == null);
    const rb = try regex.compile(arena, "b", .{});
    try testing.expect((try regex.matchAt(&rb, arena, "ab", 0, .{})) == null);
    try expectSpan(try regex.matchAt(&rb, arena, "ab", 1, .{}), 1, 2);
    const rr = try regex.compile(arena, "(a)\\1", .{ .extended = true });
    try testing.expect((try regex.matchAt(&rr, arena, "baa", 0, .{})) == null);
    try expectSpan(try regex.matchAt(&rr, arena, "baa", 1, .{}), 1, 3);
}

test "NUL bytes, high bytes, empty patterns" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try expectSpan(try find(arena, "a\x00b", .{}, "xa\x00by", 0, .{}), 1, 4);
    try expectSpan(try find(arena, "a.b", .{}, "a\x00b", 0, .{}), 0, 3);
    try expectSpan(try find(arena, "[^a]", .{}, "a\x00", 0, .{}), 1, 2);
    try expectSpan(try find(arena, "[\x00-\x01]*", .{}, "\x00\x01\x02", 0, .{}), 0, 2);
    try expectSpan(try find(arena, "[\x80-\xff]*", .{}, "a\x80\xff\xfe", 0, .{}), 0, 0);
    try expectSpan(try find(arena, "[\x80-\xff]+", .{ .extended = true }, "a\x80\xff\xfe", 0, .{}), 1, 4);
    try expectSpan(try find(arena, "\xc3\xa9", .{}, "caf\xc3\xa9", 0, .{}), 3, 5);
    try expectSpan(try find(arena, "", .{}, "abc", 0, .{}), 0, 0);
    try expectSpan(try find(arena, "", .{}, "abc", 2, .{}), 2, 2);
    try expectSpan(try find(arena, "", .{}, "", 0, .{}), 0, 0);
    try expectSpan(try find(arena, ".*", .{}, "", 0, .{}), 0, 0);
    try expectSpan(try find(arena, "\\w+", .{ .extended = true }, "\xe9ab", 0, .{}), 1, 3);
}

test "newline flag" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const nl: regex.Flags = .{ .newline = true };
    try testing.expect((try find(arena, "a.b", nl, "a\nb", 0, .{})) == null);
    try expectSpan(try find(arena, "a.b", .{}, "a\nb", 0, .{}), 0, 3);
    try testing.expect((try find(arena, "a[^x]b", nl, "a\nb", 0, .{})) == null);
    try expectSpan(try find(arena, "a[^x\n]*", .{}, "abc\nd", 0, .{}), 0, 3);
    try expectSpan(try find(arena, "a[\n]b", nl, "a\nb", 0, .{}), 0, 3);
    try expectSpan(try find(arena, "^b$", nl, "a\nb\nc", 0, .{}), 2, 3);
    try expectSpan(try find(arena, "^$", nl, "a\n\nb", 0, .{}), 2, 2);
    // the end of a line holding a trailing newline
    try expectSpan(try find(arena, "$", nl, "a\n", 0, .{}), 1, 1);
    try expectSpan(try find(arena, "^", nl, "a\n", 1, .{}), 2, 2);
    try expectSpan(try find(arena, "^", nl, "a\n", 2, .{}), 2, 2);
    try testing.expect((try find(arena, "^", .{}, "a\n", 1, .{})) == null);
}

test "compile errors have their own messages" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const errs = [_]regex.CompileError{
        error.BadCollate,          error.BadClass,       error.TrailingBackslash, error.BadBackref, error.UnmatchedBracket, error.UnmatchedParen,
        error.UnmatchedCloseParen, error.UnmatchedBrace, error.BadBrace,          error.BadRange,   error.BadRepeat,        error.TooBig,
        error.OutOfMemory,
    };
    for (errs, 0..) |a, i| {
        try testing.expect(regex.errorText(a).len > 0);
        for (errs[i + 1 ..]) |b| try testing.expect(!mem.eql(u8, regex.errorText(a), regex.errorText(b)));
    }
    // what sed's own parse hides from the vectors: unfinished brackets and a trailing backslash
    const Case = struct { pat: []const u8, ext: bool, err: regex.CompileError };
    const cases = [_]Case{
        .{ .pat = "[a", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[", .ext = true, .err = error.UnmatchedBracket },
        .{ .pat = "[]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[^]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[]a", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[[:alpha:]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[[:alpha]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[[:]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[[.]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[[=]", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "[a-", .ext = false, .err = error.UnmatchedBracket },
        .{ .pat = "a\\", .ext = false, .err = error.TrailingBackslash },
        .{ .pat = "a\\", .ext = true, .err = error.TrailingBackslash },
        .{ .pat = "\\", .ext = true, .err = error.TrailingBackslash },
        .{ .pat = "x$\\", .ext = false, .err = error.TrailingBackslash },
        .{ .pat = "(", .ext = true, .err = error.UnmatchedParen },
        .{ .pat = "a{1,2", .ext = true, .err = error.UnmatchedBrace },
    };
    for (cases) |c| {
        try testing.expectError(c.err, regex.compile(arena, c.pat, .{ .extended = c.ext }));
    }
}

test "limits: counts, nesting, program size" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // the largest count GNU takes
    const big = try regex.compile(arena, "a{32767}", .{ .extended = true });
    try testing.expectEqual(@as(usize, 32768), big.prog.len);
    try testing.expect((try regex.search(&big, arena, "aaa", 0, .{})) == null);
    try expectSpan(try regex.matchAt(&big, arena, try rep(arena, "a", 32768), 0, .{}), 0, 32767);
    try testing.expectError(error.TooBig, regex.compile(arena, "a{32768}", .{ .extended = true }));
    const sq = try regex.compile(arena, "(a{200}){200}", .{ .extended = true });
    try expectSpan(try regex.matchAt(&sq, arena, try rep(arena, "a", 40001), 0, .{}), 0, 40000);
    try testing.expectError(error.TooBig, regex.compile(arena, "((a{1000}){1000}){1000}", .{ .extended = true }));
    try testing.expectError(error.TooBig, regex.compile(arena, "((a{1000}){1000})", .{ .extended = true }));
    // deep nesting is an error, not a crash
    const open = try rep(arena, "(", 5000);
    const close = try rep(arena, ")", 5000);
    try testing.expectError(error.TooBig, regex.compile(arena, try mem.concat(arena, u8, &.{ open, "a", close }), .{ .extended = true }));
    const star = try arena.alloc(u8, 5000);
    @memset(star, '*');
    try testing.expectError(error.TooBig, regex.compile(arena, try mem.concat(arena, u8, &.{ "(a)", star }), .{ .extended = true }));
    // moderate nesting works
    try expectSpan(try find(arena, "((((((((((a))))))))))", .{ .extended = true }, "xa", 0, .{}), 1, 2);
    const m = (try find(arena, "((((((((((a))))))))))", .{ .extended = true }, "xa", 0, .{})).?;
    try testing.expectEqual(@as(usize, 10), m.groups.len);
    // more than nine groups; back-references only to the first nine
    const m12 = (try find(arena, "(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)(l)\\9", .{ .extended = true }, "abcdefghijkli", 0, .{})).?;
    try testing.expectEqual(@as(usize, 12), m12.groups.len);
    try expectSpan(m12, 0, 13);
}

test "no exponential time without back-references" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const a40 = try rep(arena, "a", 40);
    try testing.expect((try find(arena, "\\(a*\\)*b", .{}, a40, 0, .{})) == null);
    try testing.expect((try find(arena, "(a*)*b", .{ .extended = true }, a40, 0, .{})) == null);
    try testing.expect((try find(arena, "(a+)+b", .{ .extended = true }, a40, 0, .{})) == null);
    try testing.expect((try find(arena, "(a|aa)+$b", .{ .extended = true }, a40, 0, .{})) == null);
    try testing.expect((try find(arena, "(a|a)*b", .{ .extended = true }, a40, 0, .{})) == null);
    try testing.expect((try find(arena, "(x+x+)+y", .{ .extended = true }, try rep(arena, "x", 5000), 0, .{})) == null);
    try expectSpan(try find(arena, "(a*)*b", .{ .extended = true }, try mem.concat(arena, u8, &.{ a40, "b" }), 0, .{}), 0, 41);
    try expectSpan(try find(arena, "(a|aa)+", .{ .extended = true }, try mem.concat(arena, u8, &.{ a40, "b" }), 0, .{}), 0, 40);
    try expectSpan(try find(arena, "(a?){40}a{40}", .{ .extended = true }, a40, 0, .{}), 0, 40);
    // a{n} with a group inside a repetition of itself
    try expectSpan(try find(arena, "((a*)*)*b", .{ .extended = true }, try mem.concat(arena, u8, &.{ a40, "b" }), 0, .{}), 0, 41);
}

fn bigText(arena: Allocator, n: usize) ![]u8 {
    // pseudo-random lower-case letters and spaces, a newline every 80 bytes
    const text = try arena.alloc(u8, n);
    var x: u32 = 12345;
    for (text, 0..) |*c, i| {
        x = x *% 1664525 +% 1013904223;
        c.* = if (i % 80 == 79) '\n' else if ((x >> 24) % 6 == 0) ' ' else 'a' + @as(u8, @intCast((x >> 16) % 26));
    }
    return text;
}

test "a megabyte" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const n = 1 << 20;
    const text = try bigText(arena, n);
    const io = testing.io;
    const t0 = std.Io.Timestamp.now(io, .real);
    // a word that is not there, a word that is, at the end
    try testing.expect((try find(arena, "qqqqqq", .{}, text, 0, .{})) == null);
    @memcpy(text[n - 6 ..], "qqqqqq");
    try expectSpan(try find(arena, "qqqqqq", .{}, text, 0, .{}), n - 6, n);
    // a class, a repetition that never ends the match, and a pattern that starts everywhere
    const ere: regex.Flags = .{ .extended = true };
    const slow = [_]struct { pat: []const u8, flags: regex.Flags }{
        .{ .pat = "[0-9]+", .flags = ere },
        .{ .pat = "[a-z ]*9", .flags = .{} },
        .{ .pat = "(a|b)*9", .flags = ere },
        .{ .pat = "\\(a*\\)*9", .flags = .{} },
        .{ .pat = "(a*)(b*)(c*)9", .flags = ere },
        .{ .pat = "\\<[a-z]+\\>9", .flags = .{} },
    };
    for (slow) |c| {
        const s0 = std.Io.Timestamp.now(io, .real);
        try testing.expect((try find(arena, c.pat, c.flags, text, 0, .{})) == null);
        const s1 = std.Io.Timestamp.now(io, .real);
        std.debug.print("  1 MB, no match for {s}: {d} ms\n", .{ c.pat, s0.durationTo(s1).toMilliseconds() });
    }
    const m = (try find(arena, "[a-z ]+qqqqqq$", .{ .extended = true }, text, 0, .{})).?;
    try testing.expectEqual(n, m.span.end);
    // the whole text, with groups
    const all = (try find(arena, "(.*)\n(.*)", .{ .extended = true }, text, 0, .{ .not_eol = true })).?;
    try testing.expectEqual(n, all.span.end);
    try testing.expectEqual(@as(usize, 1), all.groups[0].?.start + 1);
    // every match of a word, one search after the other
    const w = try regex.compile(arena, "[a-z]+", .{ .extended = true });
    var from: usize = 0;
    var words: usize = 0;
    while (try regex.search(&w, arena, text, from, .{})) |wm| {
        words += 1;
        from = wm.span.end;
    }
    try testing.expect(words > 10000);
    const t1 = std.Io.Timestamp.now(io, .real);
    std.debug.print("a megabyte: {d} ms ({d} words)\n", .{ t0.durationTo(t1).toMilliseconds(), words });
}

test "a megabyte with a back-reference" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = try bigText(arena, 1 << 16);
    text[1000] = '!';
    text[1001] = '!';
    // backtracking may be slow, but a literal start is skipped to quickly
    try expectSpan(try find(arena, "(!)\\1", .{ .extended = true }, text, 0, .{}), 1000, 1002);
    try testing.expect((try find(arena, "(!)\\1\\1", .{ .extended = true }, text, 0, .{})) == null);
}

test "searching again and again with one Regex" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const re = try regex.compile(arena, "([a-z]+)([0-9]*)", .{ .extended = true });
    const text = "ab1 cd22 e";
    var from: usize = 0;
    var got: std.ArrayList(u8) = .empty;
    while (try regex.search(&re, arena, text, from, .{})) |m| {
        try got.appendSlice(arena, text[m.groups[0].?.start..m.groups[0].?.end]);
        try got.append(arena, '/');
        try got.appendSlice(arena, text[m.groups[1].?.start..m.groups[1].?.end]);
        try got.append(arena, ';');
        from = m.span.end;
    }
    try testing.expectEqualStrings("ab/1;cd/22;e/;", got.items);
}

test "escapes the callers translate themselves, and a known difference" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // as in the C library, \n and \t are the letters n and t: sed and awk
    // turn their escapes into bytes before they compile
    try expectSpan(try find(arena, "a\\nb", .{}, "a\nb anb", 0, .{}), 4, 7);
    try expectSpan(try find(arena, "a\\tb", .{ .extended = true }, "atb", 0, .{}), 0, 3);
    // `\(a*\)*\1` on aaaa: GNU gives \1 = "aa"; here the first path in
    // priority order that ends at the longest end gives \1 = "a" (the
    // second iteration, 2..3). Only back-references with a nullable
    // repeated group show this; the span is the same.
    const m = (try find(arena, "\\(a*\\)*\\1", .{}, "aaaa", 0, .{})).?;
    try expectSpan(m, 0, 4);
    try testing.expectEqual(regex.Span{ .start = 2, .end = 3 }, m.groups[0].?);
}

test "second pass: long lines, group limits, odd arguments" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ere: regex.Flags = .{ .extended = true };
    // lines of more than 64 KiB, with and without groups and back-references
    const n = 150000;
    const a = try rep(arena, "a", n);
    const ab = try mem.concat(arena, u8, &.{ a, "b" });
    try expectSpan(try find(arena, "a*b", .{}, ab, 0, .{}), 0, n + 1);
    const g = (try find(arena, "(a*)(b)", ere, ab, 0, .{})).?;
    try testing.expectEqual(regex.Span{ .start = 0, .end = n }, g.groups[0].?);
    try testing.expectEqual(regex.Span{ .start = n, .end = n + 1 }, g.groups[1].?);
    try expectSpan(try find(arena, "(.)\\1", ere, ab, 0, .{}), 0, 2);
    try expectSpan(try find(arena, "b(.)\\1", ere, try mem.concat(arena, u8, &.{ a, "bcc" }), 0, .{}), n, n + 3);
    try expectSpan(try find(arena, "a$", ere, a, 0, .{}), n - 1, n);
    try expectSpan(try find(arena, "^a{3}", ere, a, 0, .{}), 0, 3);
    try testing.expect((try find(arena, "a*c", .{}, ab, 0, .{})) == null);
    // from past the end, at the end, and an empty text
    try testing.expect((try find(arena, "", .{}, "ab", 3, .{})) == null);
    try expectSpan(try find(arena, "", .{}, "ab", 2, .{}), 2, 2);
    try expectSpan(try find(arena, "$", .{}, "ab", 0, .{}), 2, 2);
    try testing.expect((try find(arena, "a", .{}, "", 0, .{})) == null);
    try testing.expect((try find(arena, "^$", .{}, "", 0, .{ .not_bol = true })) == null);
    try testing.expect((try find(arena, "^$", .{}, "", 0, .{ .not_eol = true })) == null);
    try expectSpan(try find(arena, "\\(^a\\)", .{}, "a", 0, .{}), 0, 1);
    try testing.expect((try find(arena, "\\(^a\\)", .{}, "a", 0, .{ .not_bol = true })) == null);
    // the interval limits, and that a huge program is refused, not allocated
    _ = try regex.compile(arena, "a{0,32767}", ere);
    _ = try regex.compile(arena, "a\\{0,32767\\}", .{});
    const many = try rep(arena, "()", 4000);
    const big = try mem.concat(arena, u8, &.{ "(", many, "){30}" });
    try testing.expectError(error.TooBig, regex.compile(arena, big, ere));
    // thousands of groups in a small program still work
    const g1000 = try rep(arena, "(a)", 1000);
    const mg = (try find(arena, g1000, ere, try rep(arena, "a", 1000), 0, .{})).?;
    try testing.expectEqual(@as(usize, 1000), mg.groups.len);
    try testing.expectEqual(regex.Span{ .start = 999, .end = 1000 }, mg.groups[999].?);
    // a pattern that is all alternatives, and a long literal
    const lit = try rep(arena, "abc", 5000);
    try expectSpan(try find(arena, lit, .{}, try mem.concat(arena, u8, &.{ "x", lit }), 0, .{}), 1, 15001);
    try expectSpan(try find(arena, "(a|b|c|d|e|f|g|h)+", ere, "zzabcdefghzz", 0, .{}), 2, 10);
    // case folding reaches brackets, ranges, classes and back-references
    try expectSpan(try find(arena, "[a-c]+x", .{ .extended = true, .icase = true }, "ABCX", 0, .{}), 0, 4);
    try expectSpan(try find(arena, "(ab)\\1", .{ .extended = true, .icase = true }, "abAB", 0, .{}), 0, 4);
    // every search repeats: the scratch of one Regex is reused for different texts
    const re = try regex.compile(arena, "(x*)y", ere);
    for (0..50) |k| {
        const t = try rep(arena, "x", k);
        const tt = try mem.concat(arena, u8, &.{ t, "y" });
        const m = (try regex.search(&re, arena, tt, 0, .{})).?;
        try testing.expectEqual(k + 1, m.span.end);
        try testing.expectEqual(k, m.groups[0].?.end);
    }
}
