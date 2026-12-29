//! sort: sort, merge or check the lines of files (POSIX.1-2024 sort, with
//! GNU's -h, -V, -C, -z and long options). The C locale: bytes.
//!
//! Order options: -b (ignore leading blanks), -d (blanks and alphanumerics
//! only), -f (fold ASCII lower case to upper), -i (printable characters
//! only), -n (numbers: blanks, `-`, digits, `.`, digits; exact, any
//! length), -g (general numbers as C's strtod reads them: exponents,
//! hex, inf, nan; no number sorts before nan, before every number; `-nan`
//! after `nan`), -h
//! (human numbers: -n with a K M G T P E Z Y R Q suffix, which is
//! compared before the value), -M (month names, first three letters, no
//! month first), -V (version sort, GNU's rule: digit runs by value, `~`
//! before everything, letters before other characters, a file suffix such
//! as .tar.gz compared last), -r (reverse). Of -g -h -M -n -V only one,
//! and -d or -i not with -g -h -M -n (status 2).
//!
//! Keys: -k POS1[,POS2] (POS is F[.C][b dfgihMnrV letters]): POS1 the
//! C-th character of the F-th field (blanks lead a field, or with -t SEP
//! the field is between separators; -t '\0' is NUL), POS2 the end (the
//! C-th character of field F, or the end of the field when C is 0 or
//! absent, the end of the line when POS2 is absent); a key that ends
//! before it starts is empty. A key with letters uses only its own
//! options; one without inherits all of the global ones. Keys compare in
//! order, then (unless -s or -u) the whole line as bytes, reversed by a
//! global -r.
//!
//! Others: -s (stable: no last resort), -u (the first of each run of lines
//! that compare equal), -c / -C (check: status 1 at the first line out of
//! order, -c says which on stderr, -C is quiet), -m (merge files that are
//! sorted: ties from the earlier file first), -o FILE (may be an input),
//! -z (lines end in NUL), -S SIZE, -T DIR, --parallel=N, --batch-size=N
//! (accepted and ignored: everything is in memory). Long names:
//! --reverse --unique --stable --check[=diagnose-first|quiet|silent]
//! --merge --output --field-separator --key --zero-terminated --sort=WORD
//! and one for each order option. Not implemented, status 2: -R,
//! --random-source, --files0-from, --compress-program, --debug.
//! Unreadable input: a message, no output, status 2.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const Order = std.math.Order;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Flags = struct {
    skip_sb: bool = false,
    skip_eb: bool = false,
    dict: bool = false,
    fold: bool = false,
    nonprint: bool = false,
    numeric: bool = false,
    general: bool = false,
    human: bool = false,
    month: bool = false,
    version: bool = false,
    reverse: bool = false,

    fn ordering(f: Flags) bool {
        return f.skip_sb or f.skip_eb or f.dict or f.fold or f.nonprint or f.numeric or f.general or f.human or f.month or f.version;
    }
};

const Key = struct {
    sfield: usize = 0,
    schar: usize = 0,
    /// The end field, 1-based; 0 means to the end of the line.
    efield: usize = 0,
    echar: usize = 0,
    flags: Flags = .{},
};

const Span = struct { s: u32, e: u32 };

fn invert(o: Order) Order {
    return switch (o) {
        .lt => .gt,
        .gt => .lt,
        .eq => .eq,
    };
}

// ---- numbers

const Num = struct {
    neg: bool = false,
    int: []const u8 = "",
    frac: []const u8 = "",
    exp: u8 = 0,
};

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}

/// -n and -h: blanks, `-`, digits, `.`, digits, and for -h a unit letter.
fn parseNum(text: []const u8, human: bool) Num {
    var i: usize = 0;
    while (i < text.len and isBlank(text[i])) i += 1;
    var n: Num = .{};
    var neg = false;
    if (i < text.len and text[i] == '-') {
        neg = true;
        i += 1;
    }
    var s = i;
    while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
    var int = text[s..i];
    var frac: []const u8 = "";
    if (i < text.len and text[i] == '.') {
        i += 1;
        s = i;
        while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
        frac = text[s..i];
    }
    int = mem.trimStart(u8, int, "0");
    frac = mem.trimEnd(u8, frac, "0");
    if (int.len == 0 and frac.len == 0) return n;
    n.neg = neg;
    n.int = int;
    n.frac = frac;
    if (human and i < text.len) {
        if (mem.indexOfScalar(u8, "kKMGTPEZYRQ", text[i])) |k| n.exp = switch (k) {
            0, 1 => 1,
            else => @intCast(k),
        };
    }
    return n;
}

fn cmpMag(a: Num, b: Num) Order {
    if (a.exp != b.exp) return std.math.order(a.exp, b.exp);
    if (a.int.len != b.int.len) return std.math.order(a.int.len, b.int.len);
    const i = mem.order(u8, a.int, b.int);
    if (i != .eq) return i;
    return mem.order(u8, a.frac, b.frac);
}

fn cmpNum(a: Num, b: Num) Order {
    if (a.neg != b.neg) return if (a.neg) .lt else .gt;
    const m = cmpMag(a, b);
    return if (a.neg) invert(m) else m;
}

const Gen = struct {
    /// 0: no number, 1: nan, 2: a number.
    class: u8 = 0,
    v: f128 = 0,
    /// A nan read with a minus sign: strtod keeps the sign bit and the
    /// reference orders nans by their bytes, so `-nan` follows `nan`.
    nan_neg: bool = false,
};

fn hexVal(c: u8) ?u8 {
    return std.fmt.charToDigit(c, 16) catch null;
}

/// -g: a number as strtod reads it.
fn parseGen(text: []const u8) Gen {
    var i: usize = 0;
    while (i < text.len and std.ascii.isWhitespace(text[i])) i += 1;
    var neg = false;
    if (i < text.len and (text[i] == '-' or text[i] == '+')) {
        neg = text[i] == '-';
        i += 1;
    }
    const rest = text[i..];
    if (rest.len >= 3 and std.ascii.eqlIgnoreCase(rest[0..3], "inf")) {
        return .{ .class = 2, .v = if (neg) -std.math.inf(f128) else std.math.inf(f128) };
    }
    if (rest.len >= 3 and std.ascii.eqlIgnoreCase(rest[0..3], "nan")) return .{ .class = 1, .nan_neg = neg };
    if (rest.len >= 3 and rest[0] == '0' and (rest[1] == 'x' or rest[1] == 'X') and (hexVal(rest[2]) != null or (rest[2] == '.' and rest.len > 3 and hexVal(rest[3]) != null))) {
        var k: usize = 2;
        var v: f128 = 0;
        while (k < rest.len) : (k += 1) {
            const d = hexVal(rest[k]) orelse break;
            v = v * 16 + @as(f128, @floatFromInt(d));
        }
        var scale: f128 = 1;
        if (k < rest.len and rest[k] == '.') {
            k += 1;
            while (k < rest.len) : (k += 1) {
                const d = hexVal(rest[k]) orelse break;
                scale /= 16;
                v += @as(f128, @floatFromInt(d)) * scale;
            }
        }
        if (k < rest.len and (rest[k] == 'p' or rest[k] == 'P')) {
            var m = k + 1;
            var eneg = false;
            if (m < rest.len and (rest[m] == '-' or rest[m] == '+')) {
                eneg = rest[m] == '-';
                m += 1;
            }
            const ds = m;
            var e: i32 = 0;
            while (m < rest.len and rest[m] >= '0' and rest[m] <= '9') : (m += 1) {
                if (e < 100000) e = e * 10 + (rest[m] - '0');
            }
            if (m > ds) v = std.math.ldexp(v, if (eneg) -e else e);
        }
        return .{ .class = 2, .v = if (neg) -v else v };
    }
    var k: usize = 0;
    while (k < rest.len and rest[k] >= '0' and rest[k] <= '9') k += 1;
    var digits = k;
    if (k < rest.len and rest[k] == '.') {
        const f0 = k + 1;
        var f = f0;
        while (f < rest.len and rest[f] >= '0' and rest[f] <= '9') f += 1;
        digits += f - f0;
        k = f;
    }
    if (digits == 0) return .{};
    if (k < rest.len and (rest[k] == 'e' or rest[k] == 'E')) {
        var m = k + 1;
        if (m < rest.len and (rest[m] == '-' or rest[m] == '+')) m += 1;
        const ds = m;
        while (m < rest.len and rest[m] >= '0' and rest[m] <= '9') m += 1;
        if (m > ds) k = m;
    }
    var lit = rest[0..k];
    var buf: [400]u8 = undefined;
    if (lit.len >= buf.len) lit = lit[0 .. buf.len - 1];
    // "5." and ".5" are numbers; the float parser wants a digit each side
    var n: usize = 0;
    if (lit[0] == '.') {
        buf[0] = '0';
        n = 1;
    }
    @memcpy(buf[n .. n + lit.len], lit);
    n += lit.len;
    if (buf[n - 1] == '.') {
        buf[n] = '0';
        n += 1;
    }
    const dot_e = mem.indexOf(u8, buf[0..n], ".e") orelse mem.indexOf(u8, buf[0..n], ".E");
    var tmp: [420]u8 = undefined;
    var src: []const u8 = buf[0..n];
    if (dot_e) |p| {
        @memcpy(tmp[0 .. p + 1], buf[0 .. p + 1]);
        tmp[p + 1] = '0';
        @memcpy(tmp[p + 2 .. n + 1], buf[p + 1 .. n]);
        src = tmp[0 .. n + 1];
    }
    const v = std.fmt.parseFloat(f128, src) catch return .{};
    return .{ .class = 2, .v = if (neg) -v else v };
}

fn cmpGen(a: Gen, b: Gen) Order {
    if (a.class != b.class) return std.math.order(a.class, b.class);
    if (a.class == 1) return std.math.order(@intFromBool(a.nan_neg), @intFromBool(b.nan_neg));
    if (a.class != 2) return .eq;
    return std.math.order(a.v, b.v);
}

const months = [_][]const u8{ "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" };

fn monthOf(text: []const u8) u8 {
    var i: usize = 0;
    while (i < text.len and isBlank(text[i])) i += 1;
    const rest = text[i..];
    if (rest.len < 3) return 0;
    for (months, 1..) |m, k| {
        if (std.ascii.eqlIgnoreCase(rest[0..3], m)) return @intCast(k);
    }
    return 0;
}

// ---- version order

fn vOrder(c: u8) i32 {
    if (std.ascii.isDigit(c)) return 0;
    if (std.ascii.isAlphabetic(c)) return c;
    if (c == '~') return -1;
    return @as(i32, c) + 256;
}

fn verrevcmp(a: []const u8, b: []const u8) i32 {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len or j < b.len) {
        var first_diff: i32 = 0;
        while ((i < a.len and !std.ascii.isDigit(a[i])) or (j < b.len and !std.ascii.isDigit(b[j]))) {
            const ac: i32 = if (i == a.len) 0 else vOrder(a[i]);
            const bc: i32 = if (j == b.len) 0 else vOrder(b[j]);
            if (ac != bc) return ac - bc;
            i += 1;
            j += 1;
        }
        while (i < a.len and a[i] == '0') i += 1;
        while (j < b.len and b[j] == '0') j += 1;
        while (i < a.len and j < b.len and std.ascii.isDigit(a[i]) and std.ascii.isDigit(b[j])) {
            if (first_diff == 0) first_diff = @as(i32, a[i]) - @as(i32, b[j]);
            i += 1;
            j += 1;
        }
        if (i < a.len and std.ascii.isDigit(a[i])) return 1;
        if (j < b.len and std.ascii.isDigit(b[j])) return -1;
        if (first_diff != 0) return first_diff;
    }
    return 0;
}

/// The length of `s` without a file suffix: any number of `.` + a letter
/// or `~` + letters, digits and `~`.
fn prefixLen(s: []const u8) usize {
    var i: usize = 0;
    var pl: usize = 0;
    while (true) {
        if (i == s.len) return pl;
        i += 1;
        pl = i;
        while (i + 1 < s.len and s[i] == '.' and (std.ascii.isAlphabetic(s[i + 1]) or s[i + 1] == '~')) {
            i += 2;
            while (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '~')) i += 1;
        }
    }
}

fn versionCmp(a: []const u8, b: []const u8) Order {
    // the empty string is the smallest
    if (a.len == 0 or b.len == 0) return std.math.order(a.len, b.len);
    const a_dot = a.len > 0 and a[0] == '.';
    const b_dot = b.len > 0 and b[0] == '.';
    if (!a_dot and b_dot) return .gt;
    if (a_dot and !b_dot) return .lt;
    if (a_dot and b_dot) {
        if (mem.eql(u8, a, ".")) return if (mem.eql(u8, b, ".")) .eq else .lt;
        if (mem.eql(u8, b, ".")) return .gt;
        if (mem.eql(u8, a, "..")) return if (mem.eql(u8, b, "..")) .eq else .lt;
        if (mem.eql(u8, b, "..")) return .gt;
    }
    var r = verrevcmp(a[0..prefixLen(a)], b[0..prefixLen(b)]);
    if (r == 0) r = verrevcmp(a, b);
    return std.math.order(r, 0);
}

// ---- text

fn ignored(f: Flags, c: u8) bool {
    if (f.dict and !(std.ascii.isAlphanumeric(c) or isBlank(c))) return true;
    if (f.nonprint and !(c >= 0x20 and c < 0x7f)) return true;
    return false;
}

fn cmpText(f: Flags, a: []const u8, b: []const u8) Order {
    if (!(f.dict or f.nonprint or f.fold)) return mem.order(u8, a, b);
    var i: usize = 0;
    var j: usize = 0;
    while (true) {
        while (i < a.len and ignored(f, a[i])) i += 1;
        while (j < b.len and ignored(f, b[j])) j += 1;
        if (i == a.len and j == b.len) return .eq;
        if (i == a.len) return .lt;
        if (j == b.len) return .gt;
        var ca = a[i];
        var cb = b[j];
        if (f.fold) {
            ca = std.ascii.toUpper(ca);
            cb = std.ascii.toUpper(cb);
        }
        if (ca != cb) return std.math.order(ca, cb);
        i += 1;
        j += 1;
    }
}

fn cmpKey(f: Flags, a: []const u8, b: []const u8) Order {
    if (f.numeric) return cmpNum(parseNum(a, false), parseNum(b, false));
    if (f.human) return cmpNum(parseNum(a, true), parseNum(b, true));
    if (f.general) return cmpGen(parseGen(a), parseGen(b));
    if (f.month) return std.math.order(monthOf(a), monthOf(b));
    if (f.version) return versionCmp(a, b);
    return cmpText(f, a, b);
}

// ---- keys and lines

const Cfg = struct {
    keys: []const Key,
    tab: ?u8 = null,
    zero: bool = false,
    /// -s or -u: no last-resort comparison.
    no_last: bool = false,
    reverse: bool = false,
};

fn isFieldBlank(cfg: *const Cfg, c: u8) bool {
    return isBlank(c) or (cfg.zero and c == '\n');
}

fn keySpan(cfg: *const Cfg, key: Key, text: []const u8) Span {
    const lim = text.len;
    // the start
    var p: usize = 0;
    var w = key.sfield;
    if (cfg.tab) |t| {
        while (p < lim and w > 0) : (w -= 1) {
            while (p < lim and text[p] != t) p += 1;
            if (p < lim) p += 1;
        }
    } else {
        while (p < lim and w > 0) : (w -= 1) {
            while (p < lim and isFieldBlank(cfg, text[p])) p += 1;
            while (p < lim and !isFieldBlank(cfg, text[p])) p += 1;
        }
    }
    if (key.flags.skip_sb) while (p < lim and isFieldBlank(cfg, text[p])) {
        p += 1;
    };
    p = @min(lim, p +| key.schar);
    const start = p;
    // the end
    var end: usize = lim;
    if (key.efield != 0) {
        var q: usize = 0;
        var e = key.efield - 1;
        if (key.echar == 0) e += 1;
        if (cfg.tab) |t| {
            while (q < lim and e > 0) {
                e -= 1;
                while (q < lim and text[q] != t) q += 1;
                if (q < lim and (e > 0 or key.echar > 0)) q += 1;
            }
        } else {
            while (q < lim and e > 0) : (e -= 1) {
                while (q < lim and isFieldBlank(cfg, text[q])) q += 1;
                while (q < lim and !isFieldBlank(cfg, text[q])) q += 1;
            }
        }
        if (key.echar != 0) {
            if (key.flags.skip_eb) while (q < lim and isFieldBlank(cfg, text[q])) {
                q += 1;
            };
            q = @min(lim, q +| key.echar);
        }
        end = q;
    }
    if (end < start) end = start;
    return .{ .s = @intCast(start), .e = @intCast(end) };
}

const Line = struct { text: []const u8, idx: u32 };

const Sorter = struct {
    cfg: *const Cfg,
    spans: []const Span,

    fn compare(s: *const Sorter, a: Line, b: Line) Order {
        const nk = s.cfg.keys.len;
        for (s.cfg.keys, 0..) |key, k| {
            const ra = s.spans[a.idx * nk + k];
            const rb = s.spans[b.idx * nk + k];
            const r = cmpKey(key.flags, a.text[ra.s..ra.e], b.text[rb.s..rb.e]);
            if (r != .eq) return if (key.flags.reverse) invert(r) else r;
        }
        if (s.cfg.no_last) return .eq;
        const r = mem.order(u8, a.text, b.text);
        return if (s.cfg.reverse) invert(r) else r;
    }

    fn less(s: *const Sorter, a: Line, b: Line) bool {
        return s.compare(a, b) == .lt;
    }
};

// ---- option parsing

fn setOrder(f: *Flags, c: u8) bool {
    switch (c) {
        'b' => {
            f.skip_sb = true;
            f.skip_eb = true;
        },
        'd' => f.dict = true,
        'f' => f.fold = true,
        'i' => f.nonprint = true,
        'n' => f.numeric = true,
        'g' => f.general = true,
        'h' => f.human = true,
        'M' => f.month = true,
        'V' => f.version = true,
        'r' => f.reverse = true,
        else => return false,
    }
    return true;
}

/// The two letters that cannot be together, or null.
fn incompatible(f: Flags) ?[2]u8 {
    const letters = [_]struct { u8, bool }{
        .{ 'g', f.general }, .{ 'h', f.human }, .{ 'M', f.month }, .{ 'n', f.numeric }, .{ 'V', f.version },
    };
    var first: ?u8 = null;
    for (letters) |l| if (l[1]) {
        if (first) |x| return .{ x, l[0] };
        first = l[0];
    };
    if (f.dict or f.nonprint) {
        const d: u8 = if (f.dict) 'd' else 'i';
        if (f.general) return .{ d, 'g' };
        if (f.human) return .{ d, 'h' };
        if (f.month) return .{ d, 'M' };
        if (f.numeric) return .{ d, 'n' };
    }
    return null;
}

const KeyError = error{ Zero, CharZero, Stray, NotNumber, Random };

fn parseCount(text: []const u8, pos: *usize) ?usize {
    const s = pos.*;
    var i = s;
    var v: usize = 0;
    while (i < text.len and text[i] >= '0' and text[i] <= '9') : (i += 1) {
        v = std.math.mul(usize, v, 10) catch std.math.maxInt(usize);
        v = std.math.add(usize, v, text[i] - '0') catch std.math.maxInt(usize);
    }
    if (i == s) return null;
    pos.* = i;
    return v;
}

fn parseKey(text: []const u8) KeyError!Key {
    var key: Key = .{};
    var i: usize = 0;
    const f1 = parseCount(text, &i) orelse return error.NotNumber;
    if (f1 == 0) return error.Zero;
    key.sfield = f1 - 1;
    if (i < text.len and text[i] == '.') {
        i += 1;
        const c1 = parseCount(text, &i) orelse return error.NotNumber;
        if (c1 == 0) return error.CharZero;
        key.schar = c1 - 1;
    }
    while (i < text.len and text[i] != ',') : (i += 1) {
        if (text[i] == 'R') return error.Random;
        if (!setOrder(&key.flags, text[i])) return error.Stray;
        // b after the start belongs to the start alone
        if (text[i] == 'b') key.flags.skip_eb = false;
    }
    if (i < text.len) {
        i += 1;
        const f2 = parseCount(text, &i) orelse return error.NotNumber;
        if (f2 == 0) return error.Zero;
        key.efield = f2;
        if (i < text.len and text[i] == '.') {
            i += 1;
            key.echar = parseCount(text, &i) orelse return error.NotNumber;
        }
        while (i < text.len) : (i += 1) {
            if (text[i] == 'R') return error.Random;
            if (text[i] == 'b') {
                key.flags.skip_eb = true;
                continue;
            }
            if (!setOrder(&key.flags, text[i])) return error.Stray;
        }
    }
    return key;
}

const Check = enum { none, diagnose, quiet };

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var rewritten: std.ArrayList([]const u8) = .empty;
    for (args) |a| {
        if (mem.startsWith(u8, a, "--check=")) {
            const v = a["--check=".len..];
            if (mem.eql(u8, v, "diagnose-first")) {
                try rewritten.append(ctx.arena, "--check");
            } else if (mem.eql(u8, v, "quiet") or mem.eql(u8, v, "silent")) {
                try rewritten.append(ctx.arena, "--check-silent");
            } else return ctx.usage("invalid argument '{s}' for '--check'", .{v});
        } else try rewritten.append(ctx.arena, a);
    }
    const longs = [_]opts.Long{
        .{ .name = "ignore-leading-blanks", .short = 'b' },
        .{ .name = "dictionary-order", .short = 'd' },
        .{ .name = "ignore-case", .short = 'f' },
        .{ .name = "general-numeric-sort", .short = 'g' },
        .{ .name = "ignore-nonprinting", .short = 'i' },
        .{ .name = "month-sort", .short = 'M' },
        .{ .name = "human-numeric-sort", .short = 'h' },
        .{ .name = "numeric-sort", .short = 'n' },
        .{ .name = "random-sort", .short = 'R' },
        .{ .name = "reverse", .short = 'r' },
        .{ .name = "version-sort", .short = 'V' },
        .{ .name = "stable", .short = 's' },
        .{ .name = "unique", .short = 'u' },
        .{ .name = "zero-terminated", .short = 'z' },
        .{ .name = "check", .short = 'c' },
        .{ .name = "check-silent", .short = 'C' },
        .{ .name = "merge", .short = 'm' },
        .{ .name = "output", .arg = true, .short = 'o' },
        .{ .name = "field-separator", .arg = true, .short = 't' },
        .{ .name = "key", .arg = true, .short = 'k' },
        .{ .name = "sort", .arg = true, .short = 'W' },
        .{ .name = "buffer-size", .arg = true, .short = 'S' },
        .{ .name = "temporary-directory", .arg = true, .short = 'T' },
        .{ .name = "parallel", .arg = true, .short = 'P' },
        .{ .name = "batch-size", .arg = true, .short = 'P' },
    };
    var p: opts.Parser = .{ .args = rewritten.items, .shorts = "bdfgiMhnRrVsuzcCmo:t:k:S:T:", .longs = &longs, .permute = true };
    var gflags: Flags = .{};
    var stable = false;
    var unique = false;
    var zero = false;
    var merge = false;
    var check: Check = .none;
    var output: ?[]const u8 = null;
    var tab: ?u8 = null;
    var keys: std.ArrayList(Key) = .empty;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'b', 'd', 'f', 'g', 'i', 'M', 'h', 'n', 'r', 'V' => _ = setOrder(&gflags, o.short),
        'R' => return ctx.usage("random sort (-R) is not implemented", .{}),
        's' => stable = true,
        'u' => unique = true,
        'z' => zero = true,
        'c' => check = .diagnose,
        'C' => check = .quiet,
        'm' => merge = true,
        'o' => output = o.arg.?,
        'S', 'T', 'P' => {},
        'W' => {
            const w = o.arg.?;
            const l: u8 = if (mem.eql(u8, w, "general-numeric")) 'g' else if (mem.eql(u8, w, "human-numeric")) 'h' else if (mem.eql(u8, w, "month")) 'M' else if (mem.eql(u8, w, "numeric")) 'n' else if (mem.eql(u8, w, "version")) 'V' else if (mem.eql(u8, w, "random")) 'R' else return ctx.usage("invalid argument '{s}' for '--sort'", .{w});
            if (l == 'R') return ctx.usage("random sort (-R) is not implemented", .{});
            _ = setOrder(&gflags, l);
        },
        't' => {
            const a = o.arg.?;
            var t: u8 = undefined;
            if (a.len == 1) {
                t = a[0];
            } else if (mem.eql(u8, a, "\\0")) {
                t = 0;
            } else if (a.len == 0) return ctx.usage("empty tab", .{}) else return ctx.usage("multi-character tab '{s}'", .{a});
            if (tab != null and tab.? != t) return ctx.usage("incompatible tabs", .{});
            tab = t;
        },
        'k' => {
            const k = parseKey(o.arg.?) catch |e| return ctx.usage("invalid field specification '{s}' ({s})", .{ o.arg.?, switch (e) {
                error.Zero => "field number is zero",
                error.CharZero => "character offset is zero",
                error.Stray => "stray character in field spec",
                error.NotNumber => "invalid number",
                error.Random => "random sort (-R) is not implemented",
            } });
            if (incompatible(k.flags)) |pair| return ctx.usage("options '-{c}{c}' are incompatible", .{ pair[0], pair[1] });
            try keys.append(ctx.arena, k);
        },
        else => unreachable,
    };
    if (incompatible(gflags)) |pair| return ctx.usage("options '-{c}{c}' are incompatible", .{ pair[0], pair[1] });

    // Keys without options of their own take the global ones.
    if (keys.items.len == 0) {
        try keys.append(ctx.arena, .{ .flags = gflags });
    } else for (keys.items) |*k| {
        if (!k.flags.ordering() and !k.flags.reverse) k.flags = gflags;
    }
    const cfg: Cfg = .{ .keys = keys.items, .tab = tab, .zero = zero, .no_last = stable or unique, .reverse = gflags.reverse };
    const term: u8 = if (zero) 0 else '\n';

    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    if (check != .none and output != null) return ctx.usage("options '-co' are incompatible", .{});
    if (check != .none and operands.len > 1) return ctx.usage("extra operand '{s}' not allowed with -c", .{operands[1]});

    // Read everything first: an unreadable file means no output.
    var files: std.ArrayList([]const Line) = .empty;
    var all: std.ArrayList(Line) = .empty;
    var failed = false;
    for (operands) |name| {
        const data = ctx.readAll(name) catch |err| {
            ctx.warn("cannot read: {s}: {s}", .{ name, applet.errText(err) });
            failed = true;
            continue;
        };
        const first = all.items.len;
        var rest = data;
        while (rest.len > 0) {
            const nl = mem.indexOfScalar(u8, rest, term);
            const text = if (nl) |i| rest[0..i] else rest;
            try all.append(ctx.arena, .{ .text = text, .idx = @intCast(all.items.len) });
            rest = if (nl) |i| rest[i + 1 ..] else rest[rest.len..];
        }
        try files.append(ctx.arena, all.items[first..]);
    }
    if (failed) return 2;

    const nk = cfg.keys.len;
    const spans = try ctx.arena.alloc(Span, all.items.len * nk);
    for (all.items) |l| for (cfg.keys, 0..) |key, k| {
        spans[l.idx * nk + k] = keySpan(&cfg, key, l.text);
    };
    const sorter: Sorter = .{ .cfg = &cfg, .spans = spans };

    if (check != .none) {
        const lines = files.items[0];
        var i: usize = 1;
        while (i < lines.len) : (i += 1) {
            const r = sorter.compare(lines[i - 1], lines[i]);
            if (r == .gt or (unique and r == .eq)) {
                if (check == .diagnose) ctx.warn("{s}:{d}: disorder: {s}", .{ operands[0], i + 1, lines[i].text });
                return 1;
            }
        }
        return 0;
    }

    var result: std.ArrayList(Line) = .empty;
    if (merge) {
        const heads = try ctx.arena.alloc(usize, files.items.len);
        @memset(heads, 0);
        while (true) {
            var best: ?usize = null;
            for (files.items, 0..) |f, fi| {
                if (heads[fi] >= f.len) continue;
                if (best) |b| {
                    if (sorter.compare(f[heads[fi]], files.items[b][heads[b]]) == .lt) best = fi;
                } else best = fi;
            }
            const b = best orelse break;
            try result.append(ctx.arena, files.items[b][heads[b]]);
            heads[b] += 1;
        }
    } else {
        try result.appendSlice(ctx.arena, all.items);
        mem.sort(Line, result.items, &sorter, Sorter.less);
    }

    var buf: Io.Writer.Allocating = .init(ctx.arena);
    const w: *Io.Writer = if (output != null) &buf.writer else ctx.out;
    var last: ?Line = null;
    for (result.items) |l| {
        if (unique) {
            if (last) |pl| if (sorter.compare(pl, l) == .eq) continue;
            last = l;
        }
        try w.writeAll(l.text);
        try w.writeByte(term);
    }
    if (output) |name| {
        ctx.cwd.writeFile(ctx.io, .{ .sub_path = ctx.operand(name), .data = buf.written() }) catch |err|
            return ctx.usage("open failed: {s}: {s}", .{ name, applet.errText(err) });
    }
    return 0;
}

test "numbers, versions, general numbers" {
    const t = std.testing;
    try t.expectEqual(Order.lt, cmpNum(parseNum("-10", false), parseNum("-1", false)));
    try t.expectEqual(Order.eq, cmpNum(parseNum("1.50", false), parseNum("01.5", false)));
    try t.expectEqual(Order.eq, cmpNum(parseNum("-0", false), parseNum("0", false)));
    try t.expectEqual(Order.gt, cmpNum(parseNum("100000000000000000000", false), parseNum("99999999999999999999", false)));
    try t.expectEqual(Order.lt, cmpNum(parseNum("2000K", true), parseNum("1M", true)));
    try t.expectEqual(Order.eq, cmpNum(parseNum("0K", true), parseNum("0", true)));
    try t.expectEqual(Order.lt, versionCmp("1.2", "1.10"));
    try t.expectEqual(Order.lt, versionCmp("a~", "a"));
    try t.expectEqual(Order.lt, versionCmp("1.10a", "1.10.1"));
    try t.expectEqual(Order.eq, versionCmp("1.01", "1.1"));
    try t.expectEqual(@as(u8, 2), parseGen("0x1p3").class);
    try t.expectEqual(@as(f128, 8), parseGen("0x1p3").v);
    try t.expectEqual(@as(f128, 150), parseGen("1.5e2x").v);
    try t.expectEqual(@as(u8, 1), parseGen("nan").class);
    try t.expectEqual(@as(u8, 0), parseGen("x").class);
    try t.expectEqual(@as(f128, 5), parseGen("5.").v);
    try t.expectEqual(@as(f128, 0.5), parseGen(".5").v);
    try t.expectEqual(@as(f128, 1), parseGen("1e+").v);
}

test "keys" {
    const t = std.testing;
    const cfg: Cfg = .{ .keys = &.{} };
    const k = try parseKey("2,2");
    const s = keySpan(&cfg, k, "x  b c");
    try t.expectEqualStrings("  b", "x  b c"[s.s..s.e]);
    const k2 = try parseKey("2b,2b");
    const s2 = keySpan(&cfg, k2, "x  b c");
    try t.expectEqualStrings("b", "x  b c"[s2.s..s2.e]);
    const k3 = try parseKey("1.2,1.3");
    const s3 = keySpan(&cfg, k3, "abcd");
    try t.expectEqualStrings("bc", "abcd"[s3.s..s3.e]);
    const tcfg: Cfg = .{ .keys = &.{}, .tab = ':' };
    const k4 = try parseKey("2,2");
    const s4 = keySpan(&tcfg, k4, "a::c");
    try t.expectEqualStrings("", "a::c"[s4.s..s4.e]);
    try t.expectError(error.Zero, parseKey("0"));
    try t.expectError(error.CharZero, parseKey("1.0"));
    try t.expectError(error.Stray, parseKey("1x"));
}

test "sort's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sort.cases"), &run);
}
