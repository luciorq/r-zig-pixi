//! awk's values: the memory pool that lets an awk program run for long
//! on the context's arena (which never frees), reference-counted
//! immutable strings, the four kinds of value (uninitialised, number,
//! string, and the "numeric string" that input gives), and the
//! conversions between them: string to number as C's strtod reads a
//! decimal prefix, number to string through CONVFMT, and the comparison
//! rules of POSIX.1-2024 (a number or numeric string against a number or
//! numeric string compares as numbers, anything else as strings).
//! Used by awk.zig and its siblings; std and numfmt.zig only.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const numfmt = @import("numfmt.zig");

/// A size-class allocator on top of an allocator that cannot free (the
/// context's arena): a freed block goes to the free list of its class
/// and is handed out again, so a loop that builds and drops a million
/// strings needs memory for one. Blocks are powers of two from 16 bytes.
pub const Pool = struct {
    backing: Allocator,
    lists: [64]?*Free = @splat(null),

    const Free = struct { next: ?*Free };

    pub fn init(backing: Allocator) Pool {
        return .{ .backing = backing };
    }

    pub fn allocator(p: *Pool) Allocator {
        return .{ .ptr = p, .vtable = &vtable };
    }

    const vtable: Allocator.VTable = .{ .alloc = alloc, .resize = resize, .remap = remap, .free = free };

    fn classOf(len: usize) u6 {
        if (len <= 16) return 4;
        return @intCast(std.math.log2_int_ceil(usize, len));
    }

    fn alloc(ptr: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const p: *Pool = @ptrCast(@alignCast(ptr));
        if (alignment.toByteUnits() > 16) return null;
        const c = classOf(len);
        if (p.lists[c]) |f| {
            p.lists[c] = f.next;
            return @ptrCast(f);
        }
        return p.backing.rawAlloc(@as(usize, 1) << c, .@"16", ra);
    }

    fn resize(_: *anyopaque, memory: []u8, _: std.mem.Alignment, new_len: usize, _: usize) bool {
        return classOf(memory.len) == classOf(new_len);
    }

    fn remap(_: *anyopaque, memory: []u8, _: std.mem.Alignment, new_len: usize, _: usize) ?[*]u8 {
        return if (classOf(memory.len) == classOf(new_len)) memory.ptr else null;
    }

    fn free(ptr: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
        const p: *Pool = @ptrCast(@alignCast(ptr));
        if (builtin.mode == .debug) @memset(memory, 0xAA);
        const c = classOf(memory.len);
        const f: *Free = @ptrCast(@alignCast(memory.ptr));
        f.next = p.lists[c];
        p.lists[c] = f;
    }
};

/// An immutable string with a reference count; the bytes follow the
/// header. A string with `rc >= immortal` (literals, the empty string) is
/// never freed.
pub const Str = struct {
    rc: u32,
    len: usize,
    /// Bytes of room after the header: `len` for a string made once,
    /// more for one that grows by appending (`appendTo`).
    cap: usize,

    const immortal: u32 = 1 << 30;
    const header = @sizeOf(Str);

    pub fn bytes(s: *const Str) []const u8 {
        const base: [*]const u8 = @ptrCast(s);
        return base[header .. header + s.len];
    }

    fn mutBytes(s: *Str) []u8 {
        const base: [*]u8 = @ptrCast(s);
        return base[header .. header + s.len];
    }
};

var empty_storage: Str = .{ .rc = Str.immortal, .len = 0, .cap = 0 };
pub const empty: *Str = &empty_storage;

/// A string of `len` bytes to be filled in by the caller (one reference).
pub fn newStrUninit(gpa: Allocator, len: usize) Allocator.Error!*Str {
    if (len == 0) return empty;
    const mem = try gpa.alignedAlloc(u8, .of(Str), Str.header + len);
    const s: *Str = @ptrCast(mem.ptr);
    s.* = .{ .rc = 1, .len = len, .cap = len };
    return s;
}

pub fn newStr(gpa: Allocator, text: []const u8) Allocator.Error!*Str {
    const s = try newStrUninit(gpa, text.len);
    @memcpy(s.mutBytes(), text);
    return s;
}

/// A string that is never freed (an awk literal), made in `arena`.
pub fn literalStr(arena: Allocator, text: []const u8) Allocator.Error!*Str {
    if (text.len == 0) return empty;
    const mem = try arena.alignedAlloc(u8, .of(Str), Str.header + text.len);
    const s: *Str = @ptrCast(mem.ptr);
    s.* = .{ .rc = Str.immortal, .len = text.len, .cap = text.len };
    @memcpy(s.mutBytes(), text);
    return s;
}

/// `s` followed by `add`: in place when `s` has no other owner and
/// room, else a new string with room to grow (the old reference is
/// given up). Takes and returns one reference.
pub fn appendTo(gpa: Allocator, s: *Str, add: []const u8) Allocator.Error!*Str {
    if (add.len == 0) return s;
    if (s.rc == 1 and s.len + add.len <= s.cap) {
        const dst = @as([*]u8, @ptrCast(s)) + Str.header;
        @memcpy(dst[s.len .. s.len + add.len], add);
        s.len += add.len;
        return s;
    }
    const need = s.len + add.len;
    const cap = @max(need, s.len * 2);
    const mem = try gpa.alignedAlloc(u8, .of(Str), Str.header + cap);
    const n: *Str = @ptrCast(mem.ptr);
    n.* = .{ .rc = 1, .len = need, .cap = cap };
    const dst = @as([*]u8, @ptrCast(n)) + Str.header;
    @memcpy(dst[0..s.len], s.bytes());
    @memcpy(dst[s.len..need], add);
    release(gpa, s);
    return n;
}

pub fn retain(s: *Str) void {
    if (s.rc >= Str.immortal) return;
    s.rc += 1;
}

pub fn release(gpa: Allocator, s: *Str) void {
    if (s.rc >= Str.immortal) return;
    s.rc -= 1;
    if (s.rc != 0) return;
    const base: [*]align(@alignOf(Str)) u8 = @ptrCast(@alignCast(s));
    gpa.free(base[0 .. Str.header + s.cap]);
}

pub const Tag = enum { uninit, num, str, strnum };

/// A value; it owns one reference of its string (`drop` gives it back,
/// `dup` takes another). Numbers and uninitialised values hold the
/// immortal empty string, so nothing special is needed for them.
pub const Val = struct {
    tag: Tag = .uninit,
    n: f64 = 0,
    s: *Str = empty,

    pub const uninit: Val = .{};

    pub fn num(n: f64) Val {
        return .{ .tag = .num, .n = n };
    }

    /// Takes the caller's reference.
    pub fn str(s: *Str) Val {
        return .{ .tag = .str, .s = s };
    }

    pub fn dup(v: Val) Val {
        retain(v.s);
        return v;
    }

    pub fn drop(v: Val, gpa: Allocator) void {
        release(gpa, v.s);
    }

    /// The text of a string or numeric string; "" for the others.
    pub fn text(v: Val) []const u8 {
        return v.s.bytes();
    }
};

/// A string value that is a numeric string when its text looks like a
/// number (what input, getline, split, ARGV and ENVIRON give); takes
/// the caller's reference.
pub fn strnum(s: *Str) Val {
    if (looksNumeric(s.bytes())) |n| return .{ .tag = .strnum, .n = n, .s = s };
    return .{ .tag = .str, .s = s };
}

pub fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c;
}

const NumPrefix = struct { val: f64, len: usize };

fn specialValue(t: []const u8) ?f64 {
    if (t.len < 4 or (t[0] != '+' and t[0] != '-')) return null;
    const neg = t[0] == '-';
    var word: [3]u8 = undefined;
    for (t[1..4], 0..) |c, i| word[i] = std.ascii.toLower(c);
    if (std.mem.eql(u8, &word, "inf")) return if (neg) -std.math.inf(f64) else std.math.inf(f64);
    if (std.mem.eql(u8, &word, "nan")) return if (neg) -std.math.nan(f64) else std.math.nan(f64);
    return null;
}

/// The decimal number a string starts with (after blanks), as strtod
/// reads it: sign, digits, a point, digits, an exponent. No hex, and
/// "inf" and "nan" only with a sign. `len` is how much was used (0 when
/// there is no number).
pub fn numPrefix(s: []const u8) NumPrefix {
    var i: usize = 0;
    while (i < s.len and isBlank(s[i])) i += 1;
    const start = i;
    if (specialValue(s[i..])) |v| {
        // only "+inf", "-nan" and the like by themselves, as gawk reads them
        var e = i + 4;
        while (e < s.len and isBlank(s[e])) e += 1;
        return if (e == s.len) .{ .val = v, .len = i + 4 } else .{ .val = 0, .len = 0 };
    }
    if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
    const digits_at = i;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') i += 1;
    var nd = i - digits_at;
    if (i < s.len and s[i] == '.') {
        const p = i + 1;
        var j = p;
        while (j < s.len and s[j] >= '0' and s[j] <= '9') j += 1;
        nd += j - p;
        if (nd > 0) i = j;
    }
    if (nd == 0) return .{ .val = 0, .len = 0 };
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        var j = i + 1;
        if (j < s.len and (s[j] == '+' or s[j] == '-')) j += 1;
        const e0 = j;
        while (j < s.len and s[j] >= '0' and s[j] <= '9') j += 1;
        if (j > e0) i = j;
    }
    const v = std.fmt.parseFloat(f64, s[start..i]) catch 0;
    return .{ .val = v, .len = i };
}

/// A string's number: its decimal prefix, or 0.
pub fn strToNum(s: []const u8) f64 {
    return numPrefix(s).val;
}

/// The number a string is when the whole of it (blanks around) is one,
/// else null.
pub fn looksNumeric(s: []const u8) ?f64 {
    const p = numPrefix(s);
    if (p.len == 0) return null;
    var i = p.len;
    while (i < s.len and isBlank(s[i])) i += 1;
    if (i != s.len) return null;
    return p.val;
}

pub fn toNum(v: Val) f64 {
    return switch (v.tag) {
        .uninit => 0,
        .num, .strnum => v.n,
        .str => strToNum(v.s.bytes()),
    };
}

/// A number as text: an integral value as an integer (exactly, however
/// large), "+inf" "-inf" "+nan" "-nan", anything else through `fmt`
/// (CONVFMT or OFMT).
pub fn appendNum(w: *Io.Writer, scratch: Allocator, fmt: []const u8, n: f64) !void {
    if (std.math.isNan(n)) return w.writeAll(if (std.math.signbit(n)) "-nan" else "+nan");
    if (std.math.isInf(n)) return w.writeAll(if (n < 0) "-inf" else "+inf");
    if (n == @trunc(n)) {
        if (@abs(n) < 1e18) return w.print("{d}", .{@as(i64, @intFromFloat(n))});
        return numfmt.formatFloat(scratch, w, .{ .conv = 'f', .precision = 0 }, n);
    }
    if (std.mem.eql(u8, fmt, "%.6g")) return numfmt.formatFloat(scratch, w, .{ .conv = 'g', .precision = 6 }, n);
    return @import("awk_fmt.zig").sprintfNum(w, scratch, fmt, n);
}

/// A value as a string (one new reference).
pub fn toStr(gpa: Allocator, scratch: Allocator, convfmt: []const u8, v: Val) !*Str {
    switch (v.tag) {
        .uninit => return empty,
        .str, .strnum => {
            retain(v.s);
            return v.s;
        },
        .num => {
            var buf: [32]u8 = undefined;
            if (v.n == @trunc(v.n) and @abs(v.n) < 1e15) {
                const t = std.fmt.bufPrint(&buf, "{d}", .{@as(i64, @intFromFloat(v.n))}) catch unreachable;
                return newStr(gpa, t);
            }
            var aw: Io.Writer.Allocating = .init(gpa);
            defer aw.deinit();
            try appendNum(&aw.writer, scratch, convfmt, v.n);
            return newStr(gpa, aw.written());
        },
    }
}

/// Byte-wise string order, the C locale's strcmp.
pub fn orderBytes(a: []const u8, b: []const u8) std.math.Order {
    return std.mem.order(u8, a, b);
}

/// Whether a value takes part in a numeric comparison.
fn numericKind(v: Val) bool {
    return v.tag != .str;
}

/// -1, 0, 1 as awk compares (`unordered` for a NaN in a numeric
/// comparison: every relation but != is false).
pub const Cmp = enum { lt, eq, gt, unordered };

pub fn compare(gpa: Allocator, scratch: Allocator, convfmt: []const u8, a: Val, b: Val) !Cmp {
    if (numericKind(a) and numericKind(b)) {
        const x = toNum(a);
        const y = toNum(b);
        if (std.math.isNan(x) or std.math.isNan(y)) return .unordered;
        return if (x < y) .lt else if (x > y) .gt else .eq;
    }
    const sa = try toStr(gpa, scratch, convfmt, a);
    defer release(gpa, sa);
    const sb = try toStr(gpa, scratch, convfmt, b);
    defer release(gpa, sb);
    return switch (orderBytes(sa.bytes(), sb.bytes())) {
        .lt => .lt,
        .eq => .eq,
        .gt => .gt,
    };
}

pub fn truthy(v: Val) bool {
    return switch (v.tag) {
        .uninit => false,
        .num => v.n != 0,
        .strnum => v.n != 0,
        .str => v.s.len != 0,
    };
}

const testing = std.testing;

test "numPrefix and looksNumeric" {
    try testing.expectEqual(@as(f64, 12), strToNum(" 12abc"));
    try testing.expectEqual(@as(f64, 0), strToNum("0x1A"));
    try testing.expectEqual(@as(f64, 100), strToNum("1e2x"));
    try testing.expectEqual(@as(f64, 5), strToNum("5."));
    try testing.expectEqual(@as(f64, 0.5), strToNum(".5"));
    try testing.expectEqual(@as(f64, 0), strToNum("."));
    try testing.expectEqual(@as(f64, 1), strToNum("1e"));
    try testing.expect(std.math.isInf(strToNum("+inf")));
    try testing.expect(std.math.isNan(strToNum("-nan")));
    try testing.expectEqual(@as(f64, 0), strToNum("inf"));
    try testing.expectEqual(@as(?f64, 10), looksNumeric(" 10 "));
    try testing.expectEqual(@as(?f64, null), looksNumeric("10x"));
    try testing.expectEqual(@as(?f64, null), looksNumeric(""));
    try testing.expectEqual(@as(?f64, null), looksNumeric("0x10"));
    try testing.expectEqual(@as(?f64, 0.5e1), looksNumeric(".5e1"));
}

test "pool reuses freed blocks, strings count references" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var pool: Pool = .init(arena.allocator());
    const gpa = pool.allocator();
    const a = try newStr(gpa, "hello");
    const p1 = @intFromPtr(a);
    retain(a);
    release(gpa, a);
    try testing.expectEqualStrings("hello", a.bytes());
    release(gpa, a);
    const b = try newStr(gpa, "world");
    try testing.expectEqual(p1, @intFromPtr(b));
    release(gpa, b);
    try testing.expectEqual(empty, try newStr(gpa, ""));
}

test "toStr and compare" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var pool: Pool = .init(arena.allocator());
    const gpa = pool.allocator();
    const sc = arena.allocator();
    const s1 = try toStr(gpa, sc, "%.6g", Val.num(0.1 + 0.2));
    try testing.expectEqualStrings("0.3", s1.bytes());
    const s2 = try toStr(gpa, sc, "%.6g", Val.num(1e30));
    try testing.expectEqualStrings("1000000000000000019884624838656", s2.bytes());
    const s3 = try toStr(gpa, sc, "%.6g", Val.num(-0.0));
    try testing.expectEqualStrings("0", s3.bytes());
    const ten = strnum(try newStr(gpa, "10"));
    const nine = Val.num(9);
    try testing.expectEqual(Cmp.gt, try compare(gpa, sc, "%.6g", ten, nine));
    const nine_s = Val.str(try newStr(gpa, "9"));
    try testing.expectEqual(Cmp.lt, try compare(gpa, sc, "%.6g", ten, nine_s));
}

/// x ^ y as awk computes it: an integer exponent by repeated squaring
/// (a negative one as the reciprocal of the positive power, so 2^-1074 is
/// 1/inf, 0), anything else by pow.
/// The NaN gawk's x86-64 build gives for an invalid operation: the sign
/// bit set, so it prints as "-nan". The processor decides that sign (an
/// ARM one gives a positive NaN), and the output must not depend on the
/// OS: a NaN made from numbers (none of them a NaN) is this one.
pub const default_nan: f64 = @bitCast(@as(u64, 0xFFF8000000000000));

pub fn madeNan(r: f64, a: f64, b: f64) f64 {
    return if (std.math.isNan(r) and !std.math.isNan(a) and !std.math.isNan(b)) default_nan else r;
}

pub fn power(x: f64, y: f64) f64 {
    if (y == @trunc(y) and @abs(y) < 9.0e15) {
        var n: u64 = @intFromFloat(@abs(y));
        var base = x;
        var acc: f64 = 1;
        while (n > 0) {
            if (n & 1 == 1) acc *= base;
            n >>= 1;
            if (n > 0) base *= base;
        }
        return if (y < 0) 1.0 / acc else acc;
    }
    if (x < 0 and std.math.isFinite(y) and y != @trunc(y)) return -std.math.nan(f64);
    if (x > 0 and std.math.isFinite(x) and std.math.isFinite(y) and y != @trunc(y)) return powWide(x, y);
    return std.math.pow(f64, x, y);
}

const ln2_wide: f128 = 0.693147180559945309417232121458176568;

/// ln x in 128-bit floats, for a positive finite x.
fn logWide(x: f64) f128 {
    var e: i32 = 0;
    var m: f128 = x;
    // bring m into [sqrt(1/2), sqrt(2)) so the series converges fast
    const fr = std.math.frexp(x);
    m = fr.significand; // [0.5, 1)
    e = fr.exponent;
    if (m < 0.70710678118654752440) {
        m *= 2;
        e -= 1;
    }
    const sv = (m - 1) / (m + 1);
    const s2 = sv * sv;
    var term = sv;
    var sum: f128 = 0;
    var k: u32 = 1;
    while (k < 80) : (k += 2) {
        const add = term / @as(f128, @floatFromInt(k));
        sum += add;
        term *= s2;
        if (@abs(add) < 1e-36 * @abs(sum)) break;
    }
    return 2 * sum + @as(f128, @floatFromInt(e)) * ln2_wide;
}

/// e^z in 128-bit floats.
fn expWide(z: f128) f128 {
    const kf = @round(z / ln2_wide);
    const r = z - kf * ln2_wide;
    var term: f128 = 1;
    var sum: f128 = 1;
    var n: u32 = 1;
    while (n < 60) : (n += 1) {
        term = term * r / @as(f128, @floatFromInt(n));
        sum += term;
        if (@abs(term) < 1e-36 * @abs(sum)) break;
    }
    return std.math.scalbn(sum, @as(i32, @intFromFloat(kf)));
}

/// e^x rounded once from a 128-bit result (the platform's exp is not
/// always the correctly rounded one: exp(1) is off by one in the last bit).
pub fn expAccurate(x: f64) f64 {
    if (!std.math.isFinite(x) or x > 710 or x < -746) return @exp(x);
    return @floatCast(expWide(x));
}

/// x^y for a positive finite x and a finite y, rounded once from a
/// result good to about 100 bits, so what a correctly rounded pow gives.
fn powWide(x: f64, y: f64) f64 {
    const z = @as(f128, y) * logWide(x);
    if (z > 800) return std.math.inf(f64);
    if (z < -800) return 0;
    return @floatCast(expWide(z));
}

test "power by repeated squaring" {
    try testing.expectEqual(@as(f64, 1024), power(2, 10));
    try testing.expectEqual(@as(f64, 0.125), power(2, -3));
    try testing.expectEqual(@as(f64, 0), power(2, -1074));
    try testing.expectEqual(@as(f64, 1), power(5, 0));
    try testing.expectEqual(@as(f64, 3), power(9, 0.5));
    try testing.expectEqual(@as(f64, 2.7182818284590451), expAccurate(1));
    try testing.expectEqual(@as(f64, 2), power(8, 1.0 / 3.0));
    try testing.expectEqual(@as(f64, 316.22776601683796), power(10, 2.5));
    try testing.expectEqual(@as(f64, 1.4142135623730951), power(2, 0.5));
    try testing.expect(std.math.isNan(power(-8, 1.0 / 3.0)));
    try testing.expectEqual(@as(f64, 0), power(2, -1e10 + 0.5));
    try testing.expect(std.math.isInf(power(2, 1e10 + 0.5)));
}
