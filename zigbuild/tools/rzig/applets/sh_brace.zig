//! Brace expansion (bash's, for the shell called "bash"): `a{b,c}d` is `abd acd`,
//! `{1..5}` `{05..10}` `{a..e}` `{1..10..3}` are sequences, braces nest, and the
//! results of several expressions in a word are taken in order (`{a,b}{1,2}` is
//! `a1 a2 b1 b2`). It is done on the parts of a word before any other expansion:
//! only unquoted text of the word can make or close a brace expression; a quoted
//! part, an escaped byte or an expansion is one opaque piece of it.
//!
//! The rules, as bash has them: a `{` starts an expression when a `}` closes it
//! at the same depth and the text between has a comma at the top level, or is a
//! sequence `x..y` or `x..y..incr` (both ends integers, or both single letters);
//! anything else is left as it is (`{}` `{a}` `{a,b` `{1..a}` and `${x}` stay).
//! A sequence of integers is zero-padded to the width of the longer end when one
//! of the ends has a leading zero; the step's sign is ignored (the direction is
//! from the first end to the second) and a step of 0 is 1. The letters of a
//! sequence go by byte value (`{Z..a}` has `[ \ ] ^ _ ` between). A sequence that
//! would have more than ten million words is left as written.
const std = @import("std");
const Allocator = std.mem.Allocator;
const parse = @import("sh_parse.zig");

const Tok = union(enum) {
    /// An unquoted literal byte.
    ch: u8,
    /// Anything else of the word: one piece.
    atom: parse.Part,
};

fn tokens(arena: Allocator, parts: []const parse.Part) Allocator.Error![]const Tok {
    var out: std.ArrayList(Tok) = .empty;
    for (parts) |p| switch (p) {
        .lit => |t| for (t) |c| try out.append(arena, .{ .ch = c }),
        // `~{a,b}`: the tilde and its user name are text for the braces; `toParts` makes a tilde of it again
        .tilde => |name| {
            try out.append(arena, .{ .ch = '~' });
            for (name) |c| try out.append(arena, .{ .ch = c });
        },
        else => try out.append(arena, .{ .atom = p }),
    };
    return out.items;
}

fn isCh(t: Tok, c: u8) bool {
    return t == .ch and t.ch == c;
}

/// Whether the word's unquoted text has a brace expression (a quick test first,
/// then the full one).
pub fn has(parts: []const parse.Part) bool {
    var any = false;
    for (parts) |p| if ((p == .lit and std.mem.indexOfScalar(u8, p.lit, '{') != null) or (p == .tilde and std.mem.indexOfScalar(u8, p.tilde, '{') != null)) {
        any = true;
    };
    if (!any) return false;
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    const toks = tokens(arena_state.allocator(), parts) catch return true;
    const f = findExpr(arena_state.allocator(), toks, 0) catch return true;
    return f != null;
}

const Found = struct { open: usize, close: usize, alts: []const []const Tok };

/// The first brace expression that starts at or after `from`.
fn findExpr(arena: Allocator, toks: []const Tok, from: usize) Allocator.Error!?Found {
    var i = from;
    while (i < toks.len) : (i += 1) {
        if (!isCh(toks[i], '{')) continue;
        var depth: usize = 1;
        var j = i + 1;
        var commas: std.ArrayList(usize) = .empty;
        while (j < toks.len) : (j += 1) {
            if (isCh(toks[j], '{')) depth += 1;
            if (isCh(toks[j], '}')) {
                depth -= 1;
                if (depth == 0) break;
            }
            if (depth == 1 and isCh(toks[j], ',')) try commas.append(arena, j);
        }
        if (j >= toks.len) continue;
        if (commas.items.len > 0) {
            var alts: std.ArrayList([]const Tok) = .empty;
            var start = i + 1;
            for (commas.items) |c| {
                try alts.append(arena, toks[start..c]);
                start = c + 1;
            }
            try alts.append(arena, toks[start..j]);
            return .{ .open = i, .close = j, .alts = alts.items };
        }
        if (try sequence(arena, toks[i + 1 .. j])) |alts| return .{ .open = i, .close = j, .alts = alts };
    }
    return null;
}

fn plainText(arena: Allocator, toks: []const Tok) Allocator.Error!?[]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (toks) |t| switch (t) {
        .ch => |c| try o.append(arena, c),
        .atom => return null,
    };
    return o.items;
}

fn parseNum(s: []const u8) ?i64 {
    if (s.len == 0) return null;
    var body = s;
    if (body[0] == '-' or body[0] == '+') body = body[1..];
    if (body.len == 0) return null;
    for (body) |c| if (!std.ascii.isDigit(c)) return null;
    return std.fmt.parseInt(i64, if (s[0] == '+') s[1..] else s, 10) catch null;
}

/// The words of `x..y` or `x..y..incr`, each as tokens; null when the text is not a sequence.
fn sequence(arena: Allocator, toks: []const Tok) Allocator.Error!?[]const []const Tok {
    const text = (try plainText(arena, toks)) orelse return null;
    var it = std.mem.splitSequence(u8, text, "..");
    const first = it.next() orelse return null;
    const second = it.next() orelse return null;
    const third = it.next();
    if (it.next() != null) return null;
    var step: i64 = 1;
    if (third) |t| {
        step = parseNum(t) orelse return null;
        if (step < 0) step = -step;
        if (step == 0) step = 1;
    }
    var words: std.ArrayList([]const u8) = .empty;
    if (parseNum(first)) |a| {
        const z = parseNum(second) orelse return null;
        const width = padWidth(first, second);
        const span: u64 = if (z >= a) @intCast(z - a) else @intCast(a - z);
        if (span / @as(u64, @intCast(step)) >= 10_000_000) return null;
        var v = a;
        while (true) {
            try words.append(arena, try formatInt(arena, v, width));
            if (a <= z) {
                if (z - v < step) break;
                v += step;
            } else {
                if (v - z < step) break;
                v -= step;
            }
        }
    } else if (first.len == 1 and second.len == 1 and std.ascii.isAlphabetic(first[0]) and std.ascii.isAlphabetic(second[0])) {
        const a: i64 = first[0];
        const z: i64 = second[0];
        var v = a;
        while (true) {
            try words.append(arena, try arena.dupe(u8, &.{@as(u8, @intCast(v))}));
            if (a <= z) {
                if (z - v < step) break;
                v += step;
            } else {
                if (v - z < step) break;
                v -= step;
            }
        }
    } else return null;
    const out = try arena.alloc([]const Tok, words.items.len);
    for (words.items, 0..) |w, i| {
        if (std.mem.eql(u8, w, "\\")) {
            // a lone backslash (`{Z..a}`) is an escape that quote removal takes away: an empty word, still a word
            const ts = try arena.alloc(Tok, 1);
            ts[0] = .{ .atom = .{ .squote = "" } };
            out[i] = ts;
            continue;
        }
        const ts = try arena.alloc(Tok, w.len);
        for (w, 0..) |c, k| ts[k] = .{ .ch = c };
        out[i] = ts;
    }
    return out;
}

/// The zero-padding width of a sequence of integers: 0 for none.
fn padWidth(a: []const u8, b: []const u8) usize {
    const lead0 = struct {
        fn f(s: []const u8) bool {
            var t = s;
            if (t.len > 0 and (t[0] == '-' or t[0] == '+')) t = t[1..];
            return t.len > 1 and t[0] == '0';
        }
    }.f;
    if (!lead0(a) and !lead0(b)) return 0;
    const la = if (a.len > 0 and a[0] == '+') a.len - 1 else a.len;
    const lb = if (b.len > 0 and b[0] == '+') b.len - 1 else b.len;
    return @max(la, lb);
}

fn formatInt(arena: Allocator, v: i64, width: usize) Allocator.Error![]const u8 {
    if (width == 0) return std.fmt.allocPrint(arena, "{d}", .{v});
    const neg = v < 0;
    const mag: u64 = if (neg) @intCast(-v) else @intCast(v);
    const digits = try std.fmt.allocPrint(arena, "{d}", .{mag});
    const total = @max(width, digits.len + @intFromBool(neg));
    var o: std.ArrayList(u8) = .empty;
    if (neg) try o.append(arena, '-');
    try o.appendNTimes(arena, '0', total - digits.len - @intFromBool(neg));
    try o.appendSlice(arena, digits);
    return o.items;
}

fn expandToks(arena: Allocator, toks: []const Tok, out: *std.ArrayList([]const Tok)) Allocator.Error!void {
    const f = (try findExpr(arena, toks, 0)) orelse {
        try out.append(arena, toks);
        return;
    };
    const pre = toks[0..f.open];
    var post: std.ArrayList([]const Tok) = .empty;
    try expandToks(arena, toks[f.close + 1 ..], &post);
    for (f.alts) |alt| {
        var alt_results: std.ArrayList([]const Tok) = .empty;
        try expandToks(arena, alt, &alt_results);
        for (alt_results.items) |ar| for (post.items) |po| {
            const joined = try arena.alloc(Tok, pre.len + ar.len + po.len);
            @memcpy(joined[0..pre.len], pre);
            @memcpy(joined[pre.len .. pre.len + ar.len], ar);
            @memcpy(joined[pre.len + ar.len ..], po);
            try out.append(arena, joined);
        };
    }
}

fn isNameChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn toParts(arena: Allocator, toks: []const Tok) Allocator.Error![]const parse.Part {
    var parts: std.ArrayList(parse.Part) = .empty;
    var lit: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    // a word that starts with a tilde and has only text up to its first slash (or its end) has a tilde prefix
    if (toks.len > 0 and isCh(toks[0], '~')) {
        var j: usize = 1;
        while (j < toks.len and toks[j] == .ch and toks[j].ch != '/') j += 1;
        if (j == toks.len or isCh(toks[j], '/')) {
            const name = try arena.alloc(u8, j - 1);
            for (toks[1..j], 0..) |t, k| name[k] = t.ch;
            try parts.append(arena, .{ .tilde = name });
            i = j;
        }
    }
    while (i < toks.len) : (i += 1) switch (toks[i]) {
        .ch => |c| try lit.append(arena, c),
        .atom => |p| {
            if (lit.items.len > 0) {
                try parts.append(arena, .{ .lit = try arena.dupe(u8, lit.items) });
                lit.clearRetainingCapacity();
            }
            var part = p;
            // brace expansion is textual: `$v{1,2}` is `$v1 $v2`, the name goes on
            if (p == .param and p.param.bare and p.param.op == .plain and p.param.index == null and !std.ascii.isDigit(p.param.name[0]) and std.ascii.isAlphabetic(p.param.name[0]) or (p == .param and p.param.bare and p.param.name.len > 0 and p.param.name[0] == '_')) {
                var name: std.ArrayList(u8) = .empty;
                try name.appendSlice(arena, p.param.name);
                while (i + 1 < toks.len and toks[i + 1] == .ch and isNameChar(toks[i + 1].ch)) {
                    i += 1;
                    try name.append(arena, toks[i].ch);
                }
                part.param.name = name.items;
            }
            try parts.append(arena, part);
        },
    };
    if (lit.items.len > 0) try parts.append(arena, .{ .lit = try arena.dupe(u8, lit.items) });
    return parts.items;
}

/// The words (as lists of parts) a word with brace expressions stands for.
pub fn expand(arena: Allocator, parts: []const parse.Part) Allocator.Error![]const []const parse.Part {
    const toks = try tokens(arena, parts);
    var res: std.ArrayList([]const Tok) = .empty;
    try expandToks(arena, toks, &res);
    const out = try arena.alloc([]const parse.Part, res.items.len);
    for (res.items, 0..) |r, i| out[i] = try toParts(arena, r);
    return out;
}

fn testWords(text: []const u8, want: []const []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const parts = [_]parse.Part{.{ .lit = text }};
    const ws = try expand(a, &parts);
    try std.testing.expectEqual(want.len, ws.len);
    for (ws, want) |w, x| {
        var o: std.ArrayList(u8) = .empty;
        for (w) |p| try o.appendSlice(a, p.lit);
        try std.testing.expectEqualStrings(x, o.items);
    }
}

test "lists, nesting, products" {
    try testWords("a{b,c}d", &.{ "abd", "acd" });
    try testWords("{a,b}{1,2}", &.{ "a1", "a2", "b1", "b2" });
    try testWords("a{b,c{d,e}}f", &.{ "abf", "acdf", "acef" });
    try testWords("{,}", &.{ "", "" });
    try testWords("{a}", &.{"{a}"});
    try testWords("{}", &.{"{}"});
    try testWords("{a,b{c,d}", &.{ "{a,bc", "{a,bd" });
}

test "sequences" {
    try testWords("{1..4}", &.{ "1", "2", "3", "4" });
    try testWords("{4..1..2}", &.{ "4", "2" });
    try testWords("{01..03}", &.{ "01", "02", "03" });
    try testWords("{-1..1}", &.{ "-1", "0", "1" });
    try testWords("{a..c}", &.{ "a", "b", "c" });
    try testWords("{1..a}", &.{"{1..a}"});
    try testWords("{1..3..0}", &.{ "1", "2", "3" });
    try testWords("{-01..1}", &.{ "-01", "000", "001" });
}
