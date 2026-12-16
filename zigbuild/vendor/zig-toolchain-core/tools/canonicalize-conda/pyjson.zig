//! info/index.json as the reference rewrites it: Python's json.loads,
//! `timestamp` set, then json.dumps(indent=2, sort_keys=True) and "\n".
//!
//! Strings are kept as code points (a lone surrogate escape survives, as
//! in Python) and written back with ensure_ascii: '"', '\\', \n \r \t \b
//! \f as two-character escapes, everything outside ' '..'~' as \uXXXX
//! (UTF-16, lowercase hex). An integer is written as Python's int()
//! prints it; a number with a fraction or exponent as Python's float
//! repr; NaN and +-Infinity as Python reads and writes them. Duplicate
//! keys: the last value wins. The input must be UTF-8 (an optional BOM
//! is dropped, as Python's detect_encoding does); UTF-16/32 JSON is
//! refused.
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

pub const Value = union(enum) {
    null,
    bool: bool,
    /// canonical decimal digits, with a '-' for negatives
    int: []const u8,
    float: f64,
    string: []const u21,
    array: []const Value,
    /// keys unique, in first-seen order
    object: []const Member,
};

pub const Member = struct { key: []const u21, value: Value };

pub const Error = error{ BadJson, OutOfMemory };

/// index.json's new bytes
pub fn rewriteIndex(a: Allocator, data: []const u8, timestamp: u64) Error![]u8 {
    var v = try parse(a, data);
    if (v != .object) {
        std.debug.print("canonicalize-conda: info/index.json is not a JSON object\n", .{});
        return error.BadJson;
    }
    const ts = try std.fmt.allocPrint(a, "{d}", .{timestamp});
    v = .{ .object = try setMember(a, v.object, try toCps(a, "timestamp"), .{ .int = ts }) };
    // dependency lists are sets, written by rattler-build in hash-map
    // order: `depends` and `constrains` sorted (code point order, as
    // Python's sorted), when every item is a string
    v = .{ .object = try sortStringLists(a, v.object, &.{ "depends", "constrains" }) };
    var out: std.ArrayList(u8) = .empty;
    try dump(a, &out, v, 0);
    try out.append(a, '\n');
    return out.items;
}

fn lessCps(_: void, x: Value, y: Value) bool {
    return mem.order(u21, x.string, y.string) == .lt;
}

fn sortStringLists(a: Allocator, ms: []const Member, keys: []const []const u8) ![]const Member {
    const copy = try a.dupe(Member, ms);
    for (copy) |*m| {
        const listed = for (keys) |k| {
            if (mem.eql(u21, m.key, try toCps(a, k))) break true;
        } else false;
        if (!listed or m.value != .array) continue;
        const all_strings = for (m.value.array) |x| {
            if (x != .string) break false;
        } else true;
        if (!all_strings) continue;
        const items = try a.dupe(Value, m.value.array);
        mem.sort(Value, items, {}, lessCps);
        m.value = .{ .array = items };
    }
    return copy;
}

fn setMember(a: Allocator, ms: []const Member, key: []const u21, value: Value) ![]const Member {
    for (ms, 0..) |m, i| if (mem.eql(u21, m.key, key)) {
        const copy = try a.dupe(Member, ms);
        copy[i].value = value;
        return copy;
    };
    const copy = try a.alloc(Member, ms.len + 1);
    @memcpy(copy[0..ms.len], ms);
    copy[ms.len] = .{ .key = key, .value = value };
    return copy;
}

fn toCps(a: Allocator, s: []const u8) ![]u21 {
    const out = try a.alloc(u21, s.len);
    for (s, out) |c, *o| o.* = c;
    return out;
}

// ---- parsing (Python's json.decoder, strict=True)

const Parser = struct {
    a: Allocator,
    s: []const u8,
    i: usize = 0,
    depth: usize = 0,

    fn fail(p: *Parser, what: []const u8) Error {
        std.debug.print("canonicalize-conda: info/index.json: {s} at byte {d}\n", .{ what, p.i });
        return error.BadJson;
    }

    fn ws(p: *Parser) void {
        while (p.i < p.s.len and switch (p.s[p.i]) {
            ' ', '\t', '\n', '\r' => true,
            else => false,
        }) p.i += 1;
    }

    fn lit(p: *Parser, word: []const u8) bool {
        if (mem.startsWith(u8, p.s[p.i..], word)) {
            p.i += word.len;
            return true;
        }
        return false;
    }

    fn value(p: *Parser) Error!Value {
        // Python stops deep nesting with RecursionError (its limit depends
        // on the stack, about 50000 levels on linux); refused past 10000
        if (p.depth >= 10000) return p.fail("nesting too deep");
        p.depth += 1;
        defer p.depth -= 1;
        p.ws();
        if (p.i >= p.s.len) return p.fail("expecting value");
        switch (p.s[p.i]) {
            '"' => return .{ .string = try p.string() },
            '{' => return p.object(),
            '[' => return p.array(),
            else => {},
        }
        if (p.lit("null")) return .null;
        if (p.lit("true")) return .{ .bool = true };
        if (p.lit("false")) return .{ .bool = false };
        if (p.lit("NaN")) return .{ .float = std.math.nan(f64) };
        if (p.lit("Infinity")) return .{ .float = std.math.inf(f64) };
        if (p.lit("-Infinity")) return .{ .float = -std.math.inf(f64) };
        return p.number();
    }

    fn digits(p: *Parser) usize {
        const st = p.i;
        while (p.i < p.s.len and p.s[p.i] >= '0' and p.s[p.i] <= '9') p.i += 1;
        return p.i - st;
    }

    /// `(-?(?:0|[1-9][0-9]*))(\.[0-9]+)?([eE][-+]?[0-9]+)?`
    fn number(p: *Parser) Error!Value {
        const st = p.i;
        if (p.i < p.s.len and p.s[p.i] == '-') p.i += 1;
        if (p.i >= p.s.len or p.s[p.i] < '0' or p.s[p.i] > '9') {
            p.i = st;
            return p.fail("expecting value");
        }
        if (p.s[p.i] == '0') p.i += 1 else _ = p.digits();
        const int_end = p.i;
        var is_float = false;
        if (p.i + 1 < p.s.len and p.s[p.i] == '.' and p.s[p.i + 1] >= '0' and p.s[p.i + 1] <= '9') {
            p.i += 1;
            _ = p.digits();
            is_float = true;
        }
        if (p.i < p.s.len and (p.s[p.i] == 'e' or p.s[p.i] == 'E')) {
            const save = p.i;
            p.i += 1;
            if (p.i < p.s.len and (p.s[p.i] == '+' or p.s[p.i] == '-')) p.i += 1;
            if (p.digits() == 0) p.i = save else is_float = true;
        }
        const text = p.s[st..p.i];
        if (is_float) {
            const f = std.fmt.parseFloat(f64, text) catch return p.fail("bad number");
            return .{ .float = f };
        }
        // int(): "-0" is 0
        const t = p.s[st..int_end];
        if (mem.eql(u8, t, "-0")) return .{ .int = "0" };
        // Python's int() refuses more than 4300 digits
        if (t.len - @intFromBool(t[0] == '-') > 4300) return p.fail("integer string too long");
        return .{ .int = t };
    }

    fn hex4(p: *Parser) Error!u16 {
        if (p.i + 4 > p.s.len) return p.fail("invalid \\uXXXX escape");
        const v = std.fmt.parseInt(u16, p.s[p.i..][0..4], 16) catch return p.fail("invalid \\uXXXX escape");
        // parseInt takes a sign or '_': Python takes hex digits only
        for (p.s[p.i..][0..4]) |c| if (!std.ascii.isHex(c)) return p.fail("invalid \\uXXXX escape");
        p.i += 4;
        return v;
    }

    fn string(p: *Parser) Error![]const u21 {
        p.i += 1; // the opening quote
        var out: std.ArrayList(u21) = .empty;
        while (true) {
            if (p.i >= p.s.len) return p.fail("unterminated string");
            const c = p.s[p.i];
            if (c == '"') {
                p.i += 1;
                return out.items;
            }
            if (c < 0x20) return p.fail("invalid control character");
            if (c == '\\') {
                p.i += 1;
                if (p.i >= p.s.len) return p.fail("unterminated string");
                const e = p.s[p.i];
                p.i += 1;
                const ch: u21 = switch (e) {
                    '"' => '"',
                    '\\' => '\\',
                    '/' => '/',
                    'b' => 8,
                    'f' => 12,
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    'u' => blk: {
                        const u = try p.hex4();
                        // a high surrogate followed by \u low surrogate is one
                        // code point (Python's py_scanstring)
                        if (u >= 0xd800 and u <= 0xdbff and p.i + 6 <= p.s.len and p.s[p.i] == '\\' and p.s[p.i + 1] == 'u') {
                            const save = p.i;
                            p.i += 2;
                            const lo = try p.hex4();
                            if (lo >= 0xdc00 and lo <= 0xdfff) break :blk 0x10000 + ((@as(u21, u) - 0xd800) << 10) + (lo - 0xdc00);
                            p.i = save;
                        }
                        break :blk u;
                    },
                    else => return p.fail("invalid escape"),
                };
                try out.append(p.a, ch);
                continue;
            }
            // Python decodes the bytes with "surrogatepass": a surrogate
            // in UTF-8's three-byte form is one code point too
            if (c == 0xed and p.i + 3 <= p.s.len and p.s[p.i + 1] >= 0xa0 and p.s[p.i + 1] <= 0xbf and p.s[p.i + 2] >= 0x80 and p.s[p.i + 2] <= 0xbf) {
                try out.append(p.a, 0xd000 | (@as(u21, p.s[p.i + 1] & 0x3f) << 6) | (p.s[p.i + 2] & 0x3f));
                p.i += 3;
                continue;
            }
            const n = std.unicode.utf8ByteSequenceLength(c) catch return p.fail("invalid UTF-8");
            if (p.i + n > p.s.len) return p.fail("invalid UTF-8");
            const cp = std.unicode.utf8Decode(p.s[p.i..][0..n]) catch return p.fail("invalid UTF-8");
            try out.append(p.a, cp);
            p.i += n;
        }
    }

    fn object(p: *Parser) Error!Value {
        p.i += 1;
        var ms: std.ArrayList(Member) = .empty;
        p.ws();
        if (p.i < p.s.len and p.s[p.i] == '}') {
            p.i += 1;
            return .{ .object = ms.items };
        }
        while (true) {
            p.ws();
            if (p.i >= p.s.len or p.s[p.i] != '"') return p.fail("expecting property name");
            const k = try p.string();
            p.ws();
            if (p.i >= p.s.len or p.s[p.i] != ':') return p.fail("expecting ':'");
            p.i += 1;
            const v = try p.value();
            var dup = false;
            for (ms.items) |*m| if (mem.eql(u21, m.key, k)) {
                m.value = v;
                dup = true;
            };
            if (!dup) try ms.append(p.a, .{ .key = k, .value = v });
            p.ws();
            if (p.i >= p.s.len) return p.fail("expecting ',' or '}'");
            if (p.s[p.i] == ',') {
                p.i += 1;
                continue;
            }
            if (p.s[p.i] == '}') {
                p.i += 1;
                return .{ .object = ms.items };
            }
            return p.fail("expecting ',' or '}'");
        }
    }

    fn array(p: *Parser) Error!Value {
        p.i += 1;
        var vs: std.ArrayList(Value) = .empty;
        p.ws();
        if (p.i < p.s.len and p.s[p.i] == ']') {
            p.i += 1;
            return .{ .array = vs.items };
        }
        while (true) {
            try vs.append(p.a, try p.value());
            p.ws();
            if (p.i >= p.s.len) return p.fail("expecting ',' or ']'");
            if (p.s[p.i] == ',') {
                p.i += 1;
                continue;
            }
            if (p.s[p.i] == ']') {
                p.i += 1;
                return .{ .array = vs.items };
            }
            return p.fail("expecting ',' or ']'");
        }
    }
};

pub fn parse(a: Allocator, data: []const u8) Error!Value {
    var s = data;
    if (s.len >= 2 and (s[0] == 0 or s[1] == 0 or mem.startsWith(u8, s, "\xff\xfe") or mem.startsWith(u8, s, "\xfe\xff"))) {
        std.debug.print("canonicalize-conda: info/index.json is not UTF-8\n", .{});
        return error.BadJson;
    }
    if (mem.startsWith(u8, s, "\xef\xbb\xbf")) s = s[3..];
    var p: Parser = .{ .a = a, .s = s };
    const v = try p.value();
    p.ws();
    if (p.i != s.len) return p.fail("extra data");
    return v;
}

// ---- writing (json.dumps(indent=2, sort_keys=True), ensure_ascii)

fn lessKey(_: void, x: Member, y: Member) bool {
    return mem.order(u21, x.key, y.key) == .lt;
}

fn indent(a: Allocator, out: *std.ArrayList(u8), level: usize) !void {
    try out.append(a, '\n');
    try out.appendNTimes(a, ' ', 2 * level);
}

pub fn dump(a: Allocator, out: *std.ArrayList(u8), v: Value, level: usize) Error!void {
    switch (v) {
        .null => try out.appendSlice(a, "null"),
        .bool => |b| try out.appendSlice(a, if (b) "true" else "false"),
        .int => |s| try out.appendSlice(a, s),
        .float => |f| try floatRepr(a, out, f),
        .string => |s| try dumpString(a, out, s),
        .array => |vs| {
            if (vs.len == 0) return out.appendSlice(a, "[]");
            try out.append(a, '[');
            for (vs, 0..) |x, i| {
                if (i > 0) try out.append(a, ',');
                try indent(a, out, level + 1);
                try dump(a, out, x, level + 1);
            }
            try indent(a, out, level);
            try out.append(a, ']');
        },
        .object => |ms| {
            if (ms.len == 0) return out.appendSlice(a, "{}");
            const sorted = try a.dupe(Member, ms);
            mem.sort(Member, sorted, {}, lessKey); // keys are unique
            try out.append(a, '{');
            for (sorted, 0..) |m, i| {
                if (i > 0) try out.append(a, ',');
                try indent(a, out, level + 1);
                try dumpString(a, out, m.key);
                try out.appendSlice(a, ": ");
                try dump(a, out, m.value, level + 1);
            }
            try indent(a, out, level);
            try out.append(a, '}');
        },
    }
}

fn dumpString(a: Allocator, out: *std.ArrayList(u8), s: []const u21) !void {
    try out.append(a, '"');
    for (s) |c| switch (c) {
        '"' => try out.appendSlice(a, "\\\""),
        '\\' => try out.appendSlice(a, "\\\\"),
        '\n' => try out.appendSlice(a, "\\n"),
        '\r' => try out.appendSlice(a, "\\r"),
        '\t' => try out.appendSlice(a, "\\t"),
        8 => try out.appendSlice(a, "\\b"),
        12 => try out.appendSlice(a, "\\f"),
        ' '...'!', '#'...'[', ']'...'~' => try out.append(a, @intCast(c)),
        else => if (c >= 0x10000) {
            const v = c - 0x10000;
            try out.print(a, "\\u{x:0>4}\\u{x:0>4}", .{ 0xd800 + (v >> 10), 0xdc00 + (v & 0x3ff) });
        } else try out.print(a, "\\u{x:0>4}", .{c}),
    };
    try out.append(a, '"');
}

/// Python's float.__repr__ (and json's NaN/Infinity)
pub fn floatRepr(a: Allocator, out: *std.ArrayList(u8), f: f64) !void {
    if (std.math.isNan(f)) return out.appendSlice(a, "NaN");
    if (std.math.isInf(f)) return out.appendSlice(a, if (f > 0) "Infinity" else "-Infinity");
    // shortest round-trip digits and exponent, from Zig's scientific form
    var buf: [64]u8 = undefined;
    const sci = std.fmt.bufPrint(&buf, "{e}", .{@abs(f)}) catch unreachable;
    const e_at = mem.indexOfScalar(u8, sci, 'e').?;
    var digs: [32]u8 = undefined;
    var nd: usize = 0;
    for (sci[0..e_at]) |c| if (c != '.') {
        digs[nd] = c;
        nd += 1;
    };
    // drop trailing zeros ("1.0e0" forms), keep one digit
    while (nd > 1 and digs[nd - 1] == '0') nd -= 1;
    const exp = std.fmt.parseInt(i32, sci[e_at + 1 ..], 10) catch unreachable;
    if (std.math.signbit(f)) try out.append(a, '-');
    const d = digs[0..nd];
    if (f == 0) return out.appendSlice(a, "0.0");
    // decpt: the decimal point after decpt digits
    const decpt = exp + 1;
    if (-4 < decpt and decpt <= 16) {
        if (decpt <= 0) {
            try out.appendSlice(a, "0.");
            try out.appendNTimes(a, '0', @intCast(-decpt));
            try out.appendSlice(a, d);
        } else if (decpt >= nd) {
            try out.appendSlice(a, d);
            try out.appendNTimes(a, '0', @as(usize, @intCast(decpt)) - nd);
            try out.appendSlice(a, ".0");
        } else {
            const dp: usize = @intCast(decpt);
            try out.appendSlice(a, d[0..dp]);
            try out.append(a, '.');
            try out.appendSlice(a, d[dp..]);
        }
    } else {
        try out.append(a, d[0]);
        if (nd > 1) {
            try out.append(a, '.');
            try out.appendSlice(a, d[1..]);
        }
        const e = decpt - 1;
        try out.print(a, "e{c}{d:0>2}", .{ @as(u8, if (e < 0) '-' else '+'), @abs(e) });
    }
}

const testing = std.testing;

fn reprOf(f: f64) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try floatRepr(testing.allocator, &out, f);
    return out.toOwnedSlice(testing.allocator);
}

test floatRepr {
    const cases = [_]struct { f64, []const u8 }{
        .{ 1.0, "1.0" },                               .{ 0.1, "0.1" },         .{ 1e16, "1e+16" },
        .{ 1e15, "1000000000000000.0" },               .{ 0.0001, "0.0001" },   .{ 1e-05, "1e-05" },
        .{ -2.5, "-2.5" },                             .{ 123.456, "123.456" }, .{ 1.5e300, "1.5e+300" },
        .{ -0.0, "-0.0" },                             .{ 0.0, "0.0" },         .{ 5e-324, "5e-324" },
        .{ 1234567890123456.7, "1234567890123456.8" },
    };
    for (cases) |c| {
        const r = try reprOf(c[0]);
        defer testing.allocator.free(r);
        try testing.expectEqualStrings(c[1], r);
    }
}

test rewriteIndex {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings(
        \\{
        \\  "a": [],
        \\  "b": {},
        \\  "depends": [
        \\    "libc"
        \\  ],
        \\  "n": -0.5,
        \\  "name": "x\u00e9\ud83d\ude00\u007f\"\\\n",
        \\  "timestamp": 1796688000000,
        \\  "z": 0
        \\}
        \\
    ,
        try rewriteIndex(a, "{\"z\": -0, \"name\": \"x\xc3\xa9\xf0\x9f\x98\x80\x7f\\\"\\\\\\n\", \"timestamp\": 5, \"depends\": [\"libc\"], \"a\": [], \"b\": {}, \"n\": -5e-1, \"z\": 0}", 1796688000000),
    );
    // depends and constrains sorted (code points: uppercase first); a
    // list with a non-string item and other keys' lists kept
    try testing.expectEqualStrings(
        \\{
        \\  "constrains": [
        \\    "B 1",
        \\    "a 1"
        \\  ],
        \\  "depends": [
        \\    "__glibc >=2.17",
        \\    "libc",
        \\    "zlib >=1.3"
        \\  ],
        \\  "other": [
        \\    "z",
        \\    "a"
        \\  ],
        \\  "timestamp": 0
        \\}
        \\
    ,
        try rewriteIndex(a, "{\"depends\": [\"zlib >=1.3\", \"libc\", \"__glibc >=2.17\"], \"constrains\": [\"a 1\", \"B 1\"], \"other\": [\"z\", \"a\"]}", 0),
    );
    try testing.expectEqualStrings("{\n  \"depends\": [\n    \"z\",\n    1\n  ],\n  \"timestamp\": 0\n}\n", try rewriteIndex(a, "{\"depends\": [\"z\", 1]}", 0));
    try testing.expectError(error.BadJson, rewriteIndex(a, "[1]", 0));
    try testing.expectError(error.BadJson, rewriteIndex(a, "{} x", 0));
}
