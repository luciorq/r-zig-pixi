//! awk's regular expressions on top of regex.zig: awk's own spelling is
//! turned into the ERE regex.zig takes (`translate`), regular expressions
//! that come from strings are compiled once and kept (`Cache`). awk's
//! escapes: \/ \" \n \t \r \f \v \a \b, \ddd (octal), \xHH, and inside a
//! bracket expression a backslash escapes too (so `[\/]` and `[\]]` work
//! as scripts write them); \y is a word boundary; \< \> \w \W \s \S \B
//! are regex.zig's. A byte given as an escape is always literal.
const std = @import("std");
const Allocator = std.mem.Allocator;
const regex = @import("regex.zig");

pub const Regex = regex.Regex;

fn isMeta(c: u8) bool {
    return std.mem.indexOfScalar(u8, "\\^$.[]|()*+?{}", c) != null;
}

fn emitLit(out: *std.ArrayList(u8), arena: Allocator, c: u8) !void {
    if (isMeta(c)) try out.append(arena, '\\');
    try out.append(arena, c);
}

/// The byte an escape stands for, with how many source bytes it used
/// after the backslash; null when it is not a byte escape.
fn byteEscape(s: []const u8, i: usize) ?struct { b: u8, used: usize } {
    const c = s[i];
    switch (c) {
        'n' => return .{ .b = '\n', .used = 1 },
        't' => return .{ .b = '\t', .used = 1 },
        'r' => return .{ .b = '\r', .used = 1 },
        'f' => return .{ .b = 12, .used = 1 },
        'v' => return .{ .b = 11, .used = 1 },
        'a' => return .{ .b = 7, .used = 1 },
        'b' => return .{ .b = 8, .used = 1 },
        '/' => return .{ .b = '/', .used = 1 },
        '"' => return .{ .b = '"', .used = 1 },
        '0'...'7' => {
            var v: u32 = 0;
            var k: usize = 0;
            while (k < 3 and i + k < s.len and s[i + k] >= '0' and s[i + k] <= '7') : (k += 1) v = v * 8 + (s[i + k] - '0');
            return .{ .b = @truncate(v), .used = k };
        },
        'x' => {
            var v: u32 = 0;
            var k: usize = 0;
            while (k < 2 and i + 1 + k < s.len and std.ascii.isHex(s[i + 1 + k])) : (k += 1) v = v * 16 + (std.fmt.charToDigit(s[i + 1 + k], 16) catch 0);
            if (k == 0) return null;
            return .{ .b = @truncate(v), .used = 1 + k };
        },
        else => return null,
    }
}

const Item = union(enum) { byte: u8, range: [2]u8, raw: []const u8 };

/// One bracket expression starting at `s[i] == '['`: appended to `out`
/// in the form regex.zig reads; returns the index after it, or null when
/// it is not closed (the caller then copies the `[` as it is, and
/// regex.zig reports the error).
fn bracket(out: *std.ArrayList(u8), arena: Allocator, s: []const u8, start: usize) !?usize {
    var i = start + 1;
    var neg = false;
    if (i < s.len and s[i] == '^') {
        neg = true;
        i += 1;
    }
    var items: std.ArrayList(Item) = .empty;
    var first = true;
    while (true) {
        if (i >= s.len) return null;
        const c = s[i];
        if (c == ']' and !first) {
            i += 1;
            break;
        }
        first = false;
        var lo: u8 = undefined;
        if (c == '[' and i + 1 < s.len and (s[i + 1] == ':' or s[i + 1] == '.' or s[i + 1] == '=')) {
            const close = s[i + 1];
            var j = i + 2;
            while (j + 1 < s.len and !(s[j] == close and s[j + 1] == ']')) j += 1;
            if (j + 1 >= s.len) return null;
            try items.append(arena, .{ .raw = s[i .. j + 2] });
            i = j + 2;
            continue;
        } else if (c == '\\' and i + 1 < s.len) {
            if (byteEscape(s, i + 1)) |e| {
                lo = e.b;
                i += 1 + e.used;
            } else {
                lo = s[i + 1];
                i += 2;
            }
        } else {
            lo = c;
            i += 1;
        }
        if (i + 1 < s.len and s[i] == '-' and s[i + 1] != ']') {
            var hi: u8 = undefined;
            var j = i + 1;
            if (s[j] == '\\' and j + 1 < s.len) {
                if (byteEscape(s, j + 1)) |e| {
                    hi = e.b;
                    j += 1 + e.used;
                } else {
                    hi = s[j + 1];
                    j += 2;
                }
            } else if (s[j] == '[' and j + 1 < s.len and (s[j + 1] == '.' or s[j + 1] == '=')) {
                try items.append(arena, .{ .byte = lo });
                continue;
            } else {
                hi = s[j];
                j += 1;
            }
            try items.append(arena, .{ .range = .{ lo, hi } });
            i = j;
            continue;
        }
        try items.append(arena, .{ .byte = lo });
    }
    var has_rb = false;
    var has_dash = false;
    var has_caret = false;
    var n_other: usize = 0;
    for (items.items) |it| switch (it) {
        .byte => |b| switch (b) {
            ']' => has_rb = true,
            '-' => has_dash = true,
            '^' => has_caret = true,
            else => n_other += 1,
        },
        else => n_other += 1,
    };
    if (!neg and has_caret and n_other == 0 and !has_rb and !has_dash) {
        try out.appendSlice(arena, "\\^");
        return i;
    }
    try out.append(arena, '[');
    if (neg) try out.append(arena, '^');
    if (has_rb) try out.append(arena, ']');
    for (items.items) |it| switch (it) {
        .byte => |b| if (b != ']' and b != '-' and b != '^') try out.append(arena, b),
        .range => |r| {
            try out.append(arena, r[0]);
            try out.append(arena, '-');
            try out.append(arena, r[1]);
        },
        .raw => |r| try out.appendSlice(arena, r),
    };
    if (has_caret) try out.append(arena, '^');
    if (has_dash) try out.append(arena, '-');
    try out.append(arena, ']');
    return i;
}

/// regex.zig's ERE for awk regular expression text.
pub fn translate(arena: Allocator, src: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    var at_start = true;
    while (i < src.len) {
        const c = src[i];
        const was_start = at_start;
        at_start = c == '(' or c == '|';
        if (was_start and (c == '*' or c == '+' or c == '?')) {
            try out.append(arena, '\\');
            try out.append(arena, c);
            i += 1;
            continue;
        }
        if (c == '{') {
            // an interval {n} {n,} {n,m} {,m}; any other brace is a literal
            var j = i + 1;
            var digits: usize = 0;
            while (j < src.len and src[j] >= '0' and src[j] <= '9') : (j += 1) digits += 1;
            if (j < src.len and src[j] == ',') {
                j += 1;
                while (j < src.len and src[j] >= '0' and src[j] <= '9') : (j += 1) digits += 1;
            }
            if (was_start or digits == 0 or j >= src.len or src[j] != '}') try out.append(arena, '\\');
            try out.append(arena, '{');
            i += 1;
            continue;
        }
        if (c == '\\') {
            if (i + 1 >= src.len) {
                try out.appendSlice(arena, "\\\\");
                i += 1;
                continue;
            }
            const n = src[i + 1];
            if (n == 'y') {
                try out.appendSlice(arena, "\\b");
                i += 2;
            } else if (n == '\\') {
                try out.appendSlice(arena, "\\\\");
                i += 2;
            } else if (byteEscape(src, i + 1)) |e| {
                try emitLit(&out, arena, e.b);
                i += 1 + e.used;
            } else {
                try out.append(arena, '\\');
                try out.append(arena, n);
                i += 2;
            }
        } else if (c == '[') {
            if (try bracket(&out, arena, src, i)) |end| {
                i = end;
            } else {
                try out.append(arena, c);
                i += 1;
            }
        } else {
            try out.append(arena, c);
            i += 1;
        }
    }
    return out.items;
}

/// Compiles awk regular expression text; the result lives in `arena`.
pub fn compile(arena: Allocator, src: []const u8) regex.CompileError!Regex {
    const t = translate(arena, src) catch return error.OutOfMemory;
    return regex.compile(arena, t, .{ .extended = true });
}

/// The regular expressions made from strings at run time, by source.
/// Each lives in an arena of its own over `gpa`, so a full cache can
/// give them back.
pub const Cache = struct {
    gpa: Allocator,
    map: std.StringHashMapUnmanaged(*Entry) = .empty,
    last_src: []const u8 = "",
    last: ?*Entry = null,

    const Entry = struct { arena: std.heap.ArenaAllocator, re: Regex, key: []u8 };
    const limit = 200;

    pub fn init(gpa: Allocator) Cache {
        return .{ .gpa = gpa };
    }

    pub fn deinit(c: *Cache) void {
        c.clear();
        c.map.deinit(c.gpa);
    }

    fn clear(c: *Cache) void {
        var it = c.map.iterator();
        while (it.next()) |e| {
            const entry = e.value_ptr.*;
            c.gpa.free(entry.key);
            entry.arena.deinit();
            c.gpa.destroy(entry);
        }
        c.map.clearRetainingCapacity();
        c.last = null;
    }

    /// The regex for `src`. The pointer is good until the next call.
    pub fn get(c: *Cache, src: []const u8) regex.CompileError!*const Regex {
        if (c.last) |l| if (std.mem.eql(u8, c.last_src, src)) return &l.re;
        if (c.map.get(src)) |e| {
            c.last = e;
            c.last_src = e.key;
            return &e.re;
        }
        if (c.map.count() >= limit) c.clear();
        const entry = c.gpa.create(Entry) catch return error.OutOfMemory;
        entry.arena = .init(c.gpa);
        errdefer {
            entry.arena.deinit();
            c.gpa.destroy(entry);
        }
        entry.re = try compile(entry.arena.allocator(), src);
        const key = c.gpa.dupe(u8, src) catch return error.OutOfMemory;
        entry.key = key;
        c.map.put(c.gpa, key, entry) catch return error.OutOfMemory;
        c.last = entry;
        c.last_src = key;
        return &entry.re;
    }
};

const testing = std.testing;

fn tr(src: []const u8, want: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(want, try translate(arena.allocator(), src));
}

test "translate" {
    try tr("a\\/b", "a/b");
    try tr("a\\.b", "a\\.b");
    try tr("\\t\\n", "\t\n");
    try tr("\\052", "\\*");
    try tr("[\\/]", "[/]");
    try tr("[a\\]b]", "[]ab]");
    try tr("[]a]", "[]a]");
    try tr("[^]a]", "[^]a]");
    try tr("[a-z-]", "[a-z-]");
    try tr("[[:alpha:]_]", "[[:alpha:]_]");
    try tr("[\\\\]", "[\\]");
    try tr("\\yfoo\\y", "\\bfoo\\b");
    try tr("[^", "[^");
    try tr("[^]", "[^]");
}

test "compile and match" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const re = try compile(a, "a[\\/]b+");
    const m = (try regex.search(&re, a, "xa/bbc", 0, .{})).?;
    try testing.expectEqual(@as(usize, 1), m.span.start);
    try testing.expectEqual(@as(usize, 5), m.span.end);
    var cache: Cache = .init(testing.allocator);
    defer cache.deinit();
    const r1 = try cache.get("x+");
    try testing.expect((try regex.search(r1, a, "axxb", 0, .{})) != null);
    try testing.expectError(error.UnmatchedParen, cache.get("("));
}
